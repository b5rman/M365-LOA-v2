# Rebuild one multi-account report per schedule and mode. Compare the
# ordered packages with the independent one-account assignments and ensure
# ranking keeps the same members and amounts when CSV order is reversed.
function Assert-GuestCaAggregate($Rows,$Individual,$Work,$Id,$Inventory,$Actions,$Catalog,$Reviewed) {
    $path=Export-LicenseOptimizationCsv -Rows $Rows -OutputFolder $Work -Timestamp $Id
    $csv=@(Import-Csv $path)
    if ($csv.Count -ne 15) { throw "$Id population" }
    $summary=@(Build-ExecutiveSummary -UserRows $Rows -SkuInventoryData $Inventory)
    foreach ($line in $summary) {
        if ($line.Category -ne 'Estimated Optimization Potential' -and $line.Tier -notin 'Tier 1','Tier 2','Tier 3') { continue }
        $amount=0d
        $contributors=0
        $residual=$line.Category -like 'Savings from other findings on review-only accounts (*'
        foreach ($single in $Individual) {
            foreach ($value in $single.Summary) {
                if ($value.Tier -ne $line.Tier) { continue }
                if ($residual -and $value.Category -like 'Savings from other findings on review-only accounts (*') {
                    $contributors+=[int]$value.Users
                } elseif ($value.Category -ne $line.Category) { continue }
                $amount+=[decimal]$value.'Annual Amount (EUR)'
            }
        }
        if ($residual -and ($contributors -ne $line.Users -or $line.Category -notlike "*($contributors accounts,*")) {
            throw "$Id residual population"
        }
        if ($amount -ne [decimal]$line.'Annual Amount (EUR)') { throw "$Id aggregate $($line.Category)" }
    }
    # Each batch has paying guest reviews. The remediation engine keeps
    # zero-only tags (here SHARED_MAILBOX_RETAIN) but excludes an unpaid
    # guest from the paid reclaim list. It stays in the CSV and summary.
    $earners=@($Individual.Packages | Where-Object Amount -gt 0 | ForEach-Object Tags)
    if ('GUEST_REVIEW' -notin $earners -or 'SHARED_MAILBOX_RETAIN' -in $earners) { throw "$Id attribution control" }
    $expected=@{}
    foreach ($v in $Individual) {
        foreach ($package in $v.Packages) {
            if ($package.Amount -eq 0 -and ($package.Tags -join ',') -ceq 'GUEST_REVIEW') { continue }
            $member=$package.Members[0]
            $expected.Add($member.Position,@($package.Phase,$package.Action,$member.Savings))
        }
    }
    $original=$null
    foreach ($reverse in $false,$true) {
        if ($reverse) { [array]::Reverse($csv) }
        $plan=Build-RemediationPlan -UserRows $csv -ActionData $Actions -Config @{HourlyRateEUR=125d} -SkuData $Catalog -IncludePresentation:$Reviewed
        $unseen=$expected.Clone()
        $order=foreach ($phase in $plan.Phases) {
            $last=[decimal]::MaxValue
            foreach ($pkg in $phase.Packages) {
                if ($pkg.SavingsEUR -gt $last) { throw "$Id unsorted phase" }
                $last=$pkg.SavingsEUR
                $sum=0d
                foreach ($member in $pkg.Users) {
                    $match=$unseen[$member.UPN]
                    if (!$match -or $match[0] -ne $phase.Number -or $match[1] -cne $pkg.Action -or $match[2] -ne $member.SavingsEUR) {
                        throw "$Id reassignment $($member.UPN)"
                    }
                    $unseen.Remove($member.UPN)
                    $sum+=$member.SavingsEUR
                }
                if ($sum -ne $last) { throw "$Id package amount" }
                "$($phase.Number)|$($pkg.Action)|$last"
            }
        }
        if ($unseen.Count) { throw "$Id missing members" }
        if ($reverse -and $original -cne ($order -join ';')) { throw "$Id rank change" }
        $original=$order -join ';'
        $model=$plan.TargetLicense
        $committed=$additional=0d
        foreach ($person in $model.Users) {
            if ($person.Population -ne 'Assessed') { continue }
            foreach ($slice in $person.Slices) {
                if ($slice.Bucket -eq 'Committed') { $committed+=12d*$slice.MonthlyEUR }
                else { $additional+=12d*$slice.MonthlyEUR }
            }
        }
        if ($committed -ne $model.CommittedAnnualEUR -or $additional -ne $model.AdditionalAnnualEUR) { throw "$Id alternatives" }
    }
}
