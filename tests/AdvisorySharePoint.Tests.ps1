using module ../modules/Classes.psm1
BeforeAll {
    $project=Split-Path $PSScriptRoot
    foreach($module in 'Helpers','ScenarioEngine','AssessmentText','ConsultantReview') {
        Import-Module "$project/modules/$module.psm1" -DisableNameChecking -ErrorAction Stop
    }
    function Get-TestClause($Finding,$Answer,$Original,[switch]$Detail) {
        & (Get-Module ConsultantReview) {param($f,$a,$s,$d) Format-ReviewClause $f $a $s -Detail:$d} $Finding $Answer $Original $Detail.IsPresent
    }
}
Describe 'Plan 2 statement and captured evidence' -ForEach @($true,$false) {
    BeforeAll { $desktopMeasured=$_ }
    It 'keeps the usage uncertainty when optional presentation evidence is unavailable' {
        $seat=[UserContext]::new()
        $rec=[Recommendation]::new()
        $rec.Tag='SPO_PLAN_MISMATCH'
        $rec.Confidence='Review'
        $rec.Text='Holds Example Suite which includes SharePoint Plan 2, but shows zero SharePoint activity.'
        if(!$desktopMeasured){
            $rec.Text+=' Desktop Office app use could not be checked this run, so it is not known whether this user needs the suite for the desktop apps.'
        }
        $row=[pscustomobject]@{'All Tags'=$rec.Tag;Assessment=$rec.Text;'Assessment Confidence'='Review'}
        Add-LoaAssessmentPresentation $seat @($rec) $row D30 $null|Should -BeExactly Reviewed
        foreach($key in 'Assessment Summary','Assessment Details'){
            $row.$key|Should -Match 'SharePoint activity could not be verified'
            $row.$key.Contains('Desktop app use could not be verified.')|Should -Be (!$desktopMeasured)
        }
    }
    It 'distinguishes <condition> without changing the card, with desktop measured <desktopMeasured>' -ForEach @(
        @{condition='measured';valid=$true}
        @{condition='standalone license';valid=$true}
        @{condition='standalone license unloaded';valid=$false}
        @{condition='unloaded';valid=$false}
        @{condition='no signal';valid=$false}
        @{condition='no activity token';valid=$false}
        @{condition='missing user';valid=$false}
        @{condition='no product label';valid=$false}
        @{condition='absent counter';valid=$false}
        @{condition='blank counter';valid=$false}
        @{condition='nonnumeric counter';valid=$false}
        @{condition='negative counter';valid=$false}
    ) {
        $seat=[UserContext]::new()
        $seat.SharePoint=@{'Viewed Or Edited File Count'='0';'Shared Internally File Count'=0;'Shared Externally File Count'='0';'Visited Page Count'='0'}
        switch ($condition) {
            'missing user' { $seat.SharePoint=$null }
            'no product label' { $seat.SharePoint=$null }
            'absent counter' { $seat.SharePoint.Remove('Viewed Or Edited File Count') }
            'blank counter' { $seat.SharePoint['Shared Internally File Count']='' }
            'nonnumeric counter' { $seat.SharePoint['Shared Externally File Count']='N/A' }
            'negative counter' { $seat.SharePoint['Visited Page Count']='-1' }
        }
        $tenant=@{AvailableData=@(
            if($condition -ne 'no activity token'){'ActivityData'}
            if($desktopMeasured){'M365AppUsageData'}
        )}
        $opts=@{}
        if($condition -ne 'no signal'){ $opts.SharePointLoaded=$condition -notlike '*unloaded' }
        $evidence=New-LoaPresentationEvidence -Tenant $tenant -Inventory @{} @opts
        $evidence.ReviewLayout=@{Owners=@{}}
        $desktop=if(!$desktopMeasured){' Desktop app use could not be verified.'}
        $note=if(!$desktopMeasured){' Desktop Office app use could not be checked this run, so it is not known whether this user needs the suite for the desktop apps.'}
        $lead=if($condition -eq 'no product label'){'Holds  which includes SharePoint Plan 2'}elseif($condition -like 'standalone*'){'Holds SharePoint Online (Plan 2)'}else{'Holds Example Suite which includes SharePoint Plan 2'}
        # The desktop question is about a suite. The card, the texts and the consultant's question leave it out together.
        $open=!$desktopMeasured -and $condition -notlike 'standalone*'
        if(!$open){$note='';$desktop=''}
        $original="$lead, but shows zero SharePoint activity (no files viewed, edited, or shared) in the last 30 days. If SharePoint collaboration is not part of this user's workflow, a license with fewer collaboration features may be more cost-effective -- this observation may support a broader right-sizing review.$note"
        $rec=[Recommendation]::new()
        $rec.Tag='SPO_PLAN_MISMATCH'
        $rec.Text=$original
        $rec.Confidence='Review'
        $rec.Tier=2
        $rec.Priority=245
        $row=[pscustomobject]@{'User Principal Name'='Pilot';'All Tags'=$rec.Tag;Assessment=$original;'Assessment Confidence'='Review'}
        $trace=@(@{Producer='245-SharePointMismatch.ps1';Card=$rec;Position=1})
        $run=@{Index=@{};Producers=@($trace[0].Producer);Settings=@{Period='D30'}}
        $cardBefore=& (Get-Module ConsultantReview) {param($c) Get-ReviewCanonicalHash $c} $rec
        $status=Add-LoaAssessmentPresentation $seat @($rec) $row D30 $evidence
        $status|Should -BeExactly Reviewed
        Add-LoaReviewOccurrence $run $row @($rec) $trace $status $seat $tenant.AvailableData ([bool]$opts.SharePointLoaded) $evidence.ReviewLayout @{}
        $account=$run.Index.Pilot.Record
        $f=$account.Findings[0]
        $f.SourceComplete|Should -Be $valid
        $f.Facts.DesktopMeasured|Should -Be (!$open)
        $row.Assessment|Should -BeExactly $original
        $rec.Text|Should -BeExactly $original
        $f.Confidence|Should -BeExactly Review
        $f.CardHash|Should -BeExactly $cardBefore
        $f.Financial.Savings|Should -BeOfType ([decimal])
        $f.Financial.ComplianceCost|Should -BeOfType ([decimal])
        $f.Financial.Savings|Should -Be 0
        $f.Financial.ComplianceCost|Should -Be 0
        $history=if($valid){'No SharePoint file activity was recorded in 30 days.'}else{'SharePoint activity could not be verified for the last 30 days.'}
        $summary=$row.'Assessment Summary'
        $detail=$row.'Assessment Details'
        $summary|Should -BeExactly "$history$desktop A smaller plan depends on whether SharePoint Plan 2 features are needed."
        if ($condition -in 'no product label','standalone license unloaded') { $lead='SharePoint Plan 2 is included' }
        if ($valid) { $detail|Should -BeExactly $original }
        else { $detail|Should -BeExactly "$lead. $history Consider a smaller plan only if the user can work without Plan 2 features.$desktop" }
        $account.Slots.Clauses.Count|Should -Be 1
        $account.Slots.Clauses[0].Dependencies|Should -BeExactly @($f.OccurrenceKey)
        # The export fills these in before a question is asked.
        $account.Row=2
        foreach($hash in 'RowHash','SummaryHash'){$account.$hash='0'*64}
        $f.DetailHash='0'*64
        $gaps=[Collections.Generic.HashSet[string]]::new()
        $asked=& (Get-Module ConsultantReview) {param($x,$a,$g) Get-ReviewProposition $x $a D30 $g} $f $account $gaps
        $asked.Question|Should -BeExactly 'Does this account still require SharePoint Plan 2 features?'
        $gaps.Contains('M365AppUsageData')|Should -Be $open
        $asked.Known.Contains('Desktop app use could not be verified.')|Should -Be $open
        foreach ($answer in 'Yes','No') {
            $statement=if ($answer -eq 'Yes') {'The consultant confirmed that SharePoint Plan 2 features are still needed.'}
                       else {'The consultant confirmed that SharePoint Plan 2 features are no longer needed.'}
            $caution=if ($answer -eq 'Yes') {'Any change must preserve these features.'}
                     else {'A smaller plan still depends on other requirements.'}
            $tail=if ($valid) {$note}else{$desktop}
            Get-TestClause $f $answer $summary |Should -BeExactly "$statement $history$desktop $caution"
            Get-TestClause $f $answer $detail -Detail |Should -BeExactly "$statement $lead. $history$tail $caution"
        }
        if (!$valid) {
            {Get-TestClause $f No ($summary.Replace('verified','Verified'))}|Should -Throw '*Unsupported SharePoint clause.*'
            {Get-TestClause $f No ($detail.Replace('verified','Verified')) -Detail}|Should -Throw '*Unsupported SharePoint detail.*'
            $f.SourceComplete=$true
            {Get-TestClause $f No $summary}|Should -Throw '*Unsupported SharePoint clause.*'
            {Get-TestClause $f No $detail -Detail}|Should -Throw '*Unsupported SharePoint detail.*'
        }
    }
}
