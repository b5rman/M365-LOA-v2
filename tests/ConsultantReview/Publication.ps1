# Reflow is allowed only on the synthetic pilot's answer rows.
function ConvertTo-IndividualLine($Text,[switch]$Expected) {
    if ($Expected) {
        $Text=$Text.Replace('Teams Phone SKU','Teams Phone license').Replace(' -- ',' — ').Replace('€102.00','€102')
    }
    ($Text -replace '•',' ' -replace '\s+',' ').Trim()
}

function Assert-IndividualExcel($Original,$Published,$Pilot,$Approved,$Pin,$Suffix) {
    $Published.Sheet|Should -BeExactly $Original.Sheet
    $Original[0].Sheet|Should -BeExactly 'User Report'
    $Original[7].Sheet|Should -BeExactly 'Full Findings'
    $Original[0].Cells.A9[0]|Should -BeExactly $Pilot
    $Published[0].Cells.A9[0]|Should -BeExactly $Pilot
    $summary=ConvertTo-IndividualLine $Approved.AssessmentSummary -Expected
    (ConvertTo-IndividualLine $Published[0].Cells.CL9[0])|Should -BeExactly $summary
    # Long summaries also have a wrapped Excel comment. Check it independently.
    if($Published[0].Cells.CL9[0].Length -gt 240){
        (ConvertTo-IndividualLine $Published[0].Cells.CL9[2])|Should -BeExactly $summary
    }
    if($Published[0].Cells.CL9[0].Length -le 240){ $Published[0].Cells.CL9[2]|Should -BeNullOrEmpty }
    $Original[0].Cells.CL9[0]=$Published[0].Cells.CL9[0]
    $Original[0].Cells.CL9[2]=$Published[0].Cells.CL9[2]
    $label=@($Original[4].Cells.Keys|Where-Object {$Original[4].Cells[$_][0] -ceq $Pin.Label})
    $label.Count|Should -Be 1
    $Original[4].Cells[$label[0]][0]+=$Suffix
    foreach($side in $Original,$Published) {
        $cells=$side[7].Cells
        $ids=@($cells.Keys|Where-Object {$_ -cmatch '^A[0-9]+$' -and $cells[$_][0] -ceq $Pilot}|ForEach-Object {[int]$_.Substring(1)}|Sort-Object)
        $ids.Count|Should -BeGreaterThan 1
        # This controlled layout places the pilot last. Never discard an intervening account.
        $last=($cells.Keys|Where-Object {$_ -cmatch '^A[0-9]+$'}|ForEach-Object {[int]$_.Substring(1)}|Measure-Object -Maximum).Maximum
        $ids|Should -BeExactly @($ids[0]..$last)
        $lines=@{'Assessment'=@();'Supporting Findings'=@()}
        foreach($row in $ids) {
            $kind=$cells["B$row"][0]
            $lines.ContainsKey($kind)|Should -BeTrue
            $lines[$kind]+=$cells["C$row"][0]
            foreach($col in 'A','B','C'){
                $cell=$cells["$col$row"]
                if($cell[0] -isnot [string] -or $cell[1] -or $cell[2]){throw 'Unexpected full finding cell'}
                $cells.Remove("$col$row")
            }
        }
        if ([object]::ReferenceEquals($side,$Published)) {
            (ConvertTo-IndividualLine ($lines.Assessment -join ' '))|Should -BeExactly $summary
            $detail=$Approved.AssessmentDetails
            if ($detail.Contains(' | ')) {
                $detail='Teams Phone Review '+$detail.Replace(' | ',' SharePoint Underutilization ')
            }
            (ConvertTo-IndividualLine ($lines.'Supporting Findings' -join ' '))|Should -BeExactly (ConvertTo-IndividualLine $detail -Expected)
        }
    }
    # Reproduction reads CSV strings. Permit only exact Boolean spellings and
    # genuinely empty cells where the live worksheet had no value.
    $boolean=($Pin.Excel.TrueValue+' '+$Pin.Excel.FalseValue).Split(' ')
    $empty=$Pin.Excel.Absent.Split(' ')+@('0.AJ3','0.AJ5','6.AJ4')
    for ($i=0;$i -lt $Original.Count;$i++){
        $x=$Original[$i].Cells
        $y=$Published[$i].Cells
        foreach($k in $y.Keys){
            if($x.Contains($k)){
                if ("$i.$k" -cin $boolean -and $x[$k][0] -is [bool] -and $y[$k][0] -is [string]){$x[$k][0]=$x[$k][0].ToString()}
            } elseif ("$i.$k" -cin $empty -and $y[$k][0] -is [string] -and $y[$k][0].Length -eq 0) {
                $x[$k]=@('','',$null)
            }
        }
    }
}

function Assert-IndividualReports($Capture,$Published,$Pilot,$Approved,$Answers,$Dates) {
    $expected=$Capture.Rendered|ConvertTo-Json -Depth 95 -Compress -WarningAction Stop|ConvertFrom-Json -Depth 95 -AsHashtable -DateKind String
    $pin=Get-Content "$PSScriptRoot/Expected.json" -Raw|ConvertFrom-Json -AsHashtable
    $heat=$Published.OptimizationHeatmap
    $day=[regex]::Match($heat,'Regenerated (\d{2} [A-Z][a-z]{2} \d{4}) &#183; Original results preserved').Groups[1].Value
    $Dates|Should -Contain $day
    $suffix=$pin.Suffix.Replace('23 Dec 2026',$day)
    foreach ($kind in $pin.Html.Keys) {
        foreach ($edit in $pin.Html[$kind]) {
            $expected[$kind].Split($edit.Before,[StringSplitOptions]::None).Count|Should -Be 2
            $expected[$kind]=$expected[$kind].Replace($edit.Before,$edit.After.Replace('Regenerated 23 Dec 2026',"Regenerated $day"))
        }
    }
    $user=@($expected.'OptimizationHeatmap.USERS'|Where-Object UPN -CEQ $Pilot)
    $user.Count|Should -Be 1
    $user[0].AssessmentSummary=$Approved.AssessmentSummary
    $user[0].AssessmentDetails=$Approved.AssessmentDetails
    $plan=$expected.'RemediationPlan.REMPLAN'
    foreach ($package in @($plan.Phases.Packages)+@($plan.ComplianceLane)) {
        foreach ($person in $package.Users) {
            if ($person.UPN -cne $Pilot) {continue}
            $person.AssessmentSummary=$Approved.AssessmentSummary
            $person.AssessmentDetails=$Approved.AssessmentDetails
        }
    }
    if ($Capture.Profile -eq 'Standard'){
        $charged=$Capture.Ledger.Proof[$Capture.PilotRow-1].Compliance -gt 0
        $facts=if($Answers.Count -eq 2){'2 facts'}else{'1 fact'}
        $open=if($Answers.Count -eq 2 -or $Answers.ContainsKey('PremiumAccess')){2}else{3}
        foreach($name in 'AssessmentReport','RemediationProposal'){
            $notice=if ($name -eq 'AssessmentReport'){
                "The consultant confirmed $facts across the assessment, and $open review checks remain open."
            } elseif ($charged) { 'The consultant confirmed 1 fact for accounts in the action plan, and 2 review checks remain open.' }
            $lines=$expected[$name]['word/document.xml']
            if($notice) {
                @($Published[$name]['word/document.xml']|Where-Object {$_ -ceq $notice}).Count|Should -Be 1
                $Published[$name]['word/document.xml']=@($Published[$name]['word/document.xml']|Where-Object {$_ -cne $notice})
            }
            for($i=0;$i -lt $lines.Count;$i++){
                if($lines[$i] -ceq $pin.Label){$lines[$i]+=$suffix}
                if($name -eq 'RemediationProposal' -and $lines[$i] -ceq 'Prepared on 23 Dec 2026'){$lines[$i]="Prepared on $day"}
            }
        }
    }
    Assert-IndividualExcel $expected.LicenseAssessment $Published.LicenseAssessment $Pilot $Approved $pin $suffix
    @(Compare-LoaReviewEvidence $expected $Published)|Should -BeNullOrEmpty
}
