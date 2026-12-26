# Synthetic, prevalidated inputs for the private presentation boundary.
function New-DisplayFixture($Root,[switch]$Premium,[switch]$Incomplete) {
    $b=New-WorkbookWitness $Root -Premium:$Premium
    $m=Get-Content "$($b.Folder)/manifest.json" -Raw|ConvertFrom-Json -AsHashtable
    $a=$m.Accounts[0]
    $phone=$m.Accounts[1].Findings[0]
    $phone.AccountKey=$phone.Financial.AccountKey=$a.AccountKey
    $phone.Winner=$false
    $phone.Position=$phone.DisplayOrdinal=3
    $a.Findings+=@($phone)
    $m.Accounts=@($a)
    $lead='Check the separate service.'
    $plan2='No SharePoint file activity was recorded in 30 days. A smaller plan depends on whether SharePoint Plan 2 features are needed.'
    $detail="Holds Example Suite which includes SharePoint Plan 2, but shows zero SharePoint activity (no files viewed, edited, or shared) in the last 30 days. If SharePoint collaboration is not part of this user's workflow, a license with fewer collaboration features may be more cost-effective -- this observation may support a broader right-sizing review."
    if ($Incomplete) {
        foreach ($f in $a.Findings[0..1]) { $f.SourceComplete=$false;$f.Facts.FileActivity=$null;$f.Facts.ReportLoaded=$false }
    }
    $line='Teams Phone is a separate service. Ask the administrator whether another provider handles calls.'
    $last='Teams Phone SKU assigned but no Microsoft Calling Plan detected. If using Direct Routing, Operator Connect, or Teams Phone Mobile, this is valid. If no PSTN route is configured, review with the Teams administrator.'
    if ($Premium) {
        $line='The activity log is incomplete. Consider checking whether continued access is needed and what entitlement covers it.'
        $last="$line The estimate assumes Power BI Pro is retained."
    }
    $layout=@{Parts=@($lead,$plan2,$plan2,$line,'Some supporting findings need review.');Owners=@{1=1;2=2;3=3};Supporting=4;SupportingOrdinals=@(2,3)}
    $row=[pscustomobject]@{'User Principal Name'='Seat';'All Tags'=($a.Findings.Tag -join '; ');Assessment='Historical evidence'
        'Assessment Summary'=($layout.Parts -join ' ');'Assessment Details'="$detail | For review — $detail | For review — $last"
        'Assessment Confidence'='High';'Assessment Category'='Synthetic'}
    $a.SummaryHash=Get-FixtureHash $row.'Assessment Summary'
    foreach ($f in $a.Findings) { $f.DetailHash=Get-FixtureHash (($row.'Assessment Details' -split ' \| ')[$f.DisplayOrdinal-1]) }
    $a.Slots=& (Get-Module ConsultantReview) {param($a,$r,$l) New-ReviewSlots $a $r $l} $a $row $layout
    $m.Safety=@{Digest='A'*64}
    $q=Get-LoaReviewQuestions $m
    $member=[pscustomobject]@{UPN='Seat';AssessmentSummary='Original';AssessmentDetails='Original';Category='Synthetic'}
    $plan=@{AssessmentTextMode='Reviewed';Phases=@(@{Packages=@(@{Tags=@('Test');Users=@($member);SavingsEUR=0})})
        ComplianceLane=@(@{Tags=@('Test');Users=@($member.PSObject.Copy());ComplianceCostEUR=102})}
    @{Binding=$b;Run=$m;Rows=@($row);Plan=$plan;Questions=$q.Questions}
}
function New-DisplayResolution($Example,$Answers) {
    $changes=@(foreach($q in $Example.Questions) {
        if (!$Answers[$q.Rule]) { continue }
        foreach ($link in $q.Links) {
            @{AccountKey=$q.AccountKey;QuestionKey=$q.QuestionKey;OccurrenceKey=$link.OccurrenceKey
                DetailHash=$link.DetailHash;Code=$Answers[$q.Rule];Text='private-canary';Qualification='private-canary'}
        }
    })
    $result=@{Outcome=$(if($changes.Count){'Wording only'}else{'Unchanged'});LedgerHash=$Example.Run.Safety.Digest;Changes=$changes;Conflicts=@()}
    & (Get-Module ConsultantReview) {param($m,$r) Register-ReviewDisplay $m $r} $Example.Run $result
    $result
}
function New-DisplayArchive($Root) {
    $x=New-DisplayFixture $Root
    $run=$x.Binding
    $m=$x.Run
    $m.PopulationComplete=$true
    $m.Attempted=1
    $m.Skipped=0
    foreach ($f in $m.Accounts[0].Findings) { $f.CardHash=Get-FixtureHash $f.OccurrenceKey }
    $row=$x.Rows[0]
    $row|Add-Member -NotePropertyMembers @{'Display Name'='Example';'Estimated Annual Savings (EUR)'=0;'Estimated Compliance Cost (EUR)'=0}
    $target=@{UPN='Seat';CurrentBaseSku='E3';TargetBaseSku='E3';CorrectlySized=$true;Population='Assessed'
        SecondaryBaseSku='';TargetStack=@('E3');RetainedAddOns=@();Slices=@()
        CurrentBaseMonthlyEUR=10;TargetBaseMonthlyEUR=10;DeltaBaseAnnualEUR=0;DependencyHeld=$false;Blocked=$false;Divergence=$false;PriceGuarded=$false;IsD2Consolidation=$false}
    $plan=@{AssessmentTextMode='Reviewed';TargetLicense=@{Users=@($target)};Phases=@(@{Number=1;Packages=@()});ComplianceLane=@();Unplanned=@();Totals=@{SavingsEUR=0}}
    $snapshot=@{Plan=$plan;Facts=@{Accounts=1;Spend=120;Potential=0;Pool=0;Compliance=0}}
    $wire=ConvertTo-Json $plan -Depth 20 -Compress
    $csv="M365_LicenseOptimization_$($m.Stamp).csv"
    $html="M365_RemediationPlan_$($m.Stamp).html"
    $row|Export-Csv "$($run.Archive)/$csv"
    Set-Content "$($run.Archive)/$html" "const REMPLAN = $wire;"
    foreach ($name in $csv,$html) {
        Copy-Item "$($run.Archive)/$name" "$($run.Folder)/archive/$name" -Force
        $m.Files[$name]=(Get-FileHash "$($run.Archive)/$name").Hash
    }
    $m.Safety=& (Get-Module ConsultantReview) {param($s,$a,$r,$p) New-ReviewSafetyLedger $s $a $r $p} $snapshot $m.Accounts $x.Rows ($wire|ConvertFrom-Json -AsHashtable)
    $json=ConvertTo-Json $m -Depth 30
    [IO.File]::WriteAllText("$($run.Folder)/manifest.json",$json)
    [IO.File]::WriteAllText("$($run.Folder)/manifest.sha256",(Get-FixtureHash $json))
    $x.Plan=$plan
    $x.Path=Export-LoaReviewWorkbook $run 0
    $x
}
function Show-DisplayFixture($Example,$Resolved) {
    New-LoaReviewedDisplay -Run $Example.Run -Resolved $Resolved -Rows $Example.Rows -Plan $Example.Plan
}
