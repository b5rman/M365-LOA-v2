# Expected text comes only from the frozen synthetic seat and declared 245 correction.
# The historical report, raw Assessment, recommendation and money are never rewritten.
function Get-Plan2Change([string]$Suite) {
    $old='No SharePoint file activity was recorded in 90 days.'
    $new='SharePoint activity could not be verified for the last 90 days.'
    $lead="Holds Office 365 $Suite which includes SharePoint Plan 2"
    @{
        Old=$old;New=$new
        Before="$lead, but shows zero SharePoint activity (no files viewed, edited, or shared) in the last 90 days. If SharePoint collaboration is not part of this user's workflow, a license with fewer collaboration features may be more cost-effective -- this observation may support a broader right-sizing review."
        After="$lead. $new Consider a smaller plan only if the user can work without Plan 2 features."
    }
}
function Convert-Plan2Fragment([string]$Text,[string]$From,[string]$To) {
    if($Text.Split($From,[StringSplitOptions]::None).Count -ne 2){throw 'Missing or repeated original Plan 2 fragment'}
    $Text.Replace($From,$To)
}
function Set-Plan2Member($Member,$Edit,$Pilot) {
    if ($Member.UPN -cne $Pilot) { throw 'Wrong Plan 2 account' }
    $Member.AssessmentSummary=Convert-Plan2Fragment $Member.AssessmentSummary $Edit.Old $Edit.New
    $Member.AssessmentDetails=Convert-Plan2Fragment $Member.AssessmentDetails $Edit.Before $Edit.After
}
function Set-Plan2Cell($Cell,$From,$To) {
    $Cell[0]=Convert-Plan2Fragment $Cell[0] $From $To
    if($Cell.Count -eq 5){$Cell[4]=Convert-Plan2Fragment $Cell[4] $From $To}
}
function Set-Plan2Sheet($Sheets,$Edit,$Pilot) {
    foreach ($s in $Sheets) {
        $cells=$s.Cells
        if($s.Sheet -eq 'Full Findings'){ $full=$cells;continue }
        foreach ($k in @($cells.Keys|Where-Object {$_ -cmatch '^CL\d+$' -and ([string]$cells[$_][0]).Contains($Edit.Old)})){
            if ($cells[$k.Replace('CL','A')][0] -cne $Pilot){throw 'Incorrect assessment row'}
            Set-Plan2Cell $cells[$k] $Edit.Old $Edit.New
            if ($cells[$k][0].Length -gt 240) {
                $lines=foreach($line in $cells[$k][0].Split([char]10)){
                    foreach($part in [regex]::Matches($line,'.{1,62}(?:\s|$)|.{1,62}')){$part.Value.TrimEnd()}
                }
                $cells[$k][2]=$lines -join [char]10
            }
        }
    }
    # Reflow only the exact old full detail. Shift every following cell intact.
    $summary=@($full.Keys|Where-Object {$_ -cmatch '^C\d+$' -and $full[$_][0].Contains($Edit.Old)})
    $detail=@($full.Keys|Where-Object {$_ -cmatch '^C\d+$' -and $full[$_][0].Contains('which includes SharePoint Plan 2,')})
    if($summary.Count -ne 1 -or $detail.Count -ne 1){throw 'Missing unique full finding'}
    Set-Plan2Cell $full[$summary[0]] $Edit.Old $Edit.New
    $start=[int]$detail[0].Substring(1)
    $prefix=if($full[$detail[0]][0].StartsWith('For review — ')){'For review — '}else{''}
    $before=[regex]::Matches($prefix+$Edit.Before.Replace(' -- ',' — '),'.{1,100}(?:\s|$)|.{1,100}').Value
    $after=[regex]::Matches($prefix+$Edit.After,'.{1,100}(?:\s|$)|.{1,100}').Value
    if($after.Count -ge $before.Count){throw 'Unexpected full finding length'}
    for($i=0;$i -lt $before.Count;$i++){
        $r=$start+$i
        if ($full["A$r"][0] -cne $Pilot -or $full["B$r"][0] -cne 'Supporting Findings' -or
            $full["C$r"][0] -cne $before[$i]) {throw 'Unexpected detail layout'}
        if ($i -lt $after.Count){ Set-Plan2Cell $full["C$r"] $before[$i] $after[$i] }
    }
    $last=($full.Keys|Where-Object {$_ -cmatch '^C\d+$'}|ForEach-Object {[int]$_.Substring(1)}|Measure-Object -Maximum).Maximum
    $shift=$before.Count-$after.Count
    for($r=$start+$after.Count;$r -le $last;$r++){
        foreach($col in 'A','B','C'){
            if($r+$shift -le $last){$full["$col$r"]=$full["$col$($r+$shift)"]}
            else{$full.Remove("$col$r")}
        }
    }
}
function Set-Plan2Plan($Plan,$Edit,$Pilot) {
    foreach ($package in @($Plan.Phases.Packages)+@($Plan.ComplianceLane)){
        foreach ($member in $package.Users) {
            if ($member.UPN -ceq $Pilot) {Set-Plan2Member $member $Edit $Pilot}
        }
    }
}
function Get-Plan2Expectation($Reference,$Projection) {
    $expected=$Reference|ConvertTo-Json -Depth 90 -WarningAction Stop -Compress|ConvertFrom-Json -Depth 95 -AsHashtable -DateKind String
    $edit=Get-Plan2Change E1
    $member=$expected.Rendered.'OptimizationHeatmap.USERS'[7]
    $pilot=(New-ReviewFixture).Users[7]
    Set-Plan2Member $member $edit $pilot
    Set-Plan2Plan $expected.Rendered.'RemediationPlan.REMPLAN' $edit $pilot
    Set-Plan2Sheet $expected.Rendered.LicenseAssessment $edit $pilot
    if(!$Projection.RowHash -or $Projection.OriginalRow -cne $expected.Ledger.Proof[7].RowHash){throw 'Missing frozen row'}
    $expected.Ledger.Proof[7].RowHash=$Projection.RowHash
    $expected.Ledger.SourceDigest=$Projection.SourceDigest
    $expected.Ledger.Digest=$Projection.Digest
    $expected.Recheck.Original=$Projection.PlanHash
    $expected
}
# Also adds the two export columns of register items 22 and 34, which the frozen tree does not write.
function Get-Plan2R0Expectation($Reference) {
    . "$PSScriptRoot/../B1Parity/AddedColumns.ps1"
    $copy=$Reference|ConvertTo-Json -Depth 90 -WarningAction Stop -Compress|ConvertFrom-Json -Depth 95 -AsHashtable -DateKind String
    $edit=Get-Plan2Change E3
    $row=$copy.Rows[1]
    $pilot=$row.'User Principal Name'
    Add-FrozenColumns $copy.Rows
    Add-FrozenColumns $copy.RawRows
    $row.'Assessment Summary'=Convert-Plan2Fragment $row.'Assessment Summary' $edit.Old $edit.New
    $row.'Assessment Details'=Convert-Plan2Fragment $row.'Assessment Details' $edit.Before $edit.After
    Set-Plan2Member $copy.Plan.ComplianceLane[0].Users[1] $edit $pilot
    foreach($render in $copy.Live,$copy.Reproduce) {
        Set-Plan2Member $render.'OptimizationHeatmap.USERS'[7] $edit $pilot
        Set-Plan2Member $render.'RemediationPlan.REMPLAN'.ComplianceLane[0].Users[1] $edit $pilot
        Set-Plan2Sheet $render.LicenseAssessment $edit $pilot
    }
    foreach($mode in 'live','archive/Reproduced'){
        Add-FrozenSheetColumns $copy.Workbooks["$mode.LicenseOptimization"]
        Set-Plan2Sheet $copy.Workbooks["$mode.LicenseAssessment"] $edit $pilot
        foreach($sheet in 1,3){
            $cells=$copy.Workbooks["$mode.LicenseOptimization"][$sheet].Cells
            Set-Plan2Cell $cells.CL3 $edit.Old $edit.New
            Set-Plan2Cell $cells.CM3 $edit.Before $edit.After
        }
    }
    $copy
}
