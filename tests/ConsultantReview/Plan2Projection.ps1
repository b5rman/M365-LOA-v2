function Copy-Plan2Packages($Packages,$Pilot) {
    foreach ($package in $Packages) {
        if ($package.Users.UPN -cnotcontains $Pilot) { $package;continue }
        $copy=$package.PSObject.Copy()
        $copy.Users=@(foreach($member in $package.Users){
            if($member.UPN -ceq $Pilot){$member.Clone()}else{$member}
        })
        $copy
    }
}

# Child process only. Project the approved 245 change from the original audit, never the candidate.
# The same original hash is also checked after undoing just the two new fragments on a candidate.
function Get-Plan2Projection($Manifest,$Snapshot,$Rows,$ReportPlan,[int]$Position) {
    $i=$Position-1
    $pilot=$Manifest.Accounts[$i]
    $facts=@($pilot.Findings|Where-Object Reason -CEQ Plan2Need)
    if (!$facts.Count -or $facts[0].SourceComplete) {return}
    if ($facts.Count -ne 1 -or $i -ne 7) {throw 'Expected one unmeasured Plan 2 pilot'}
    $edit=Get-Plan2Change E1
    $review=Get-Module ConsultantReview
    $ordered=@($Rows)
    $columns=$ordered[0].PSObject.Properties.Name
    $cardHashes=@(foreach($a in $Manifest.Accounts){,@($a.Findings.CardHash)})
    $inputHash=Get-LoaReviewLedgerHash @{Rows=$ordered;Cards=$cardHashes;Plan=$Snapshot.Plan;Facts=$Snapshot.Facts}
    if($inputHash -cne $Manifest.Safety.SourceDigest){throw 'Source ledger drift'}
    $row=$ordered[$i].PSObject.Copy()
    $upn=$row.'User Principal Name'
    $back=$row.'Assessment Summary'.Contains($edit.New)
    if ($back) {
        # The original row does not have the two export columns of register items 22 and 34. They are blank here.
        . "$PSScriptRoot/../B1Parity/AddedColumns.ps1"
        foreach ($name in $addedColumns) { if ($columns -cnotcontains $name -or $row.$name -cne '') { throw "Unexpected $name" } }
        $columns=@($columns|Where-Object {$_ -cnotin $addedColumns})
        $edit.Old,$edit.New=$edit.New,$edit.Old
        $edit.Before,$edit.After=$edit.After,$edit.Before
    }
    $row.'Assessment Summary'=Convert-Plan2Fragment $row.'Assessment Summary' $edit.Old $edit.New
    $row.'Assessment Details'=Convert-Plan2Fragment $row.'Assessment Details' $edit.Before $edit.After
    $ordered[$i]=$row
    $hash=& $review {param($line) Get-ReviewDigest $line} (ConvertTo-CsvLine $row $columns)
    if ($back) {return @{OriginalRow=$hash}}
    # Do not round-trip the typed source through JSON. Decimal scale is significant.
    # Clone only the branches that carry this account and keep all numeric types.
    $source=$Snapshot.Plan.Clone()
    $source.Phases=@(foreach($phase in $Snapshot.Plan.Phases){
        $branch=$phase.PSObject.Copy()
        $branch.Packages=@(Copy-Plan2Packages $phase.Packages $upn)
        $branch
    })
    $source.ComplianceLane=@(Copy-Plan2Packages $Snapshot.Plan.ComplianceLane $upn)
    $published=ConvertTo-Json $ReportPlan -Depth 85 -WarningAction Stop -Compress|ConvertFrom-Json -AsHashtable -DateKind String -Depth 95
    Set-Plan2Plan $source $edit $upn
    Set-Plan2Plan $published $edit $upn
    $hashes=@($Manifest.Accounts.RowHash)
    $hashes[$i]=$hash
    @{
        OriginalRow=$pilot.RowHash
        RowHash=$hash
        SourceDigest=Get-LoaReviewLedgerHash @{Rows=$ordered;Cards=$cardHashes;Plan=$source;Facts=$Snapshot.Facts}
        Digest=Get-LoaReviewLedgerHash @{Rows=$hashes;Cards=$cardHashes;Plan=$published;Facts=$Manifest.Safety.Facts}
        PlanHash=& $review {param($p) Get-ReviewCanonicalHash $p} $published
    }
}
