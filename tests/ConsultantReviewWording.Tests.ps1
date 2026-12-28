BeforeAll {
    Import-Module "$PSScriptRoot/../modules/ConsultantReview.psm1" -DisableNameChecking -Force
    . "$PSScriptRoot/ConsultantReview/WorkbookFixture.ps1"
    . "$PSScriptRoot/ConsultantReview/DisplayFixture.ps1"
}
Describe 'R5 public display' {
    BeforeEach { $x=New-DisplayFixture $TestDrive }
    It 'projects a real resolved workbook decision from the archived presentation' {
        Import-Module ImportExcel -RequiredVersion 7.8.10
        Import-Module "$PSScriptRoot/../modules/ConsultantReviewWorkbook.psm1" -Force
        $case=New-DisplayArchive $TestDrive
        Edit-WitnessBook $case.Path {param($q) Set-WitnessAnswer $q 4 'No'}
        $batch=Read-LoaReviewDecisions $case.Path $case.Binding 0
        $resolved=Resolve-LoaReviewDecisions $case.Binding $batch -Preview
        $resolved.Outcome|Should -BeExactly 'Wording only'
        $case.Run=Get-Content "$($case.Binding.Folder)/manifest.json" -Raw|ConvertFrom-Json -AsHashtable -DateKind String
        $v=Show-DisplayFixture $case $resolved
        $v.Counts.Assessment.Confirmed|Should -Be 1
        $v.Counts.Assessment.Open|Should -Be 1
        $v.Rows[0].'Assessment Summary'|Should -Match 'no longer needed'
    }
    It 'keeps both duplicate Plan 2 details pending after a negative phone answer and a full row sort' {
        Import-Module ImportExcel -RequiredVersion 7.8.10
        Import-Module "$PSScriptRoot/../modules/ConsultantReviewWorkbook.psm1" -Force
        $case=New-DisplayArchive $TestDrive
        Edit-WitnessBook $case.Path {param($q)
            Set-WitnessAnswer $q 3 No
            $q.Cells['A3:R4'].Sort(1,$false)
        }
        $batch=Read-LoaReviewDecisions $case.Path $case.Binding 0
        $batch.Progress.Pending|Should -Be 1
        $resolved=Resolve-LoaReviewDecisions $case.Binding $batch -Preview
        $resolved.Outcome|Should -BeExactly 'Wording only'
        $resolved.Changes.Count|Should -Be 1
        $case.Run=Get-Content "$($case.Binding.Folder)/manifest.json" -Raw|ConvertFrom-Json -AsHashtable -DateKind String
        $resolved.Changes[0].OccurrenceKey|Should -BeExactly $case.Run.Accounts[0].Findings[2].OccurrenceKey
        $v=Show-DisplayFixture $case $resolved
        $v.Counts.Assessment.Confirmed|Should -Be 1
        $v.Counts.Assessment.Open|Should -Be 2
        $v.Rows[0].'Assessment Summary'|Should -Match '^Check the separate service\..*Plan 2 features are needed.*does not handle calls'
        ($v.Rows[0].'Assessment Details' -split ' \| ')[0..1]|Should -BeExactly (($case.Rows[0].'Assessment Details' -split ' \| ')[0..1])
    }
    It 'refuses a second owner on an answer-bound clause' {
        $a=$x.Run.Accounts[0]
        $a.Slots.Clauses[1].Dependencies+=@($a.Findings[2].OccurrenceKey)
        { Show-DisplayFixture $x (New-DisplayResolution $x @{Plan2Need='Yes'}) }|Should -Throw '*Ambiguous summary dependencies*'
    }
    It 'keeps the primary and open checks when a supporting phone fact is confirmed' {
        $before=$x|ConvertTo-Json -Depth 40
        $v=Show-DisplayFixture $x (New-DisplayResolution $x @{PhoneRoute='Yes'})
        $r=$v.Rows[0]
        $r.'Assessment Summary'|Should -Match '^Check the separate service\..*Plan 2 features are needed.*external provider handles calls'
        $r.'Assessment Summary'|Should -Not -Match 'Ask the administrator'
        $r.'Assessment Details'|Should -Match 'external provider handles calls'
        $r.'Assessment Details'|Should -Match 'number'
        $r.'Assessment Details'|Should -Not -Match 'If no PSTN route'
        $r.'Assessment Confidence'|Should -BeExactly High
        $r.Assessment|Should -BeExactly 'Historical evidence'
        $v.Plan.Phases[0].Packages[0].Users[0].AssessmentSummary|Should -BeExactly $r.'Assessment Summary'
        $v.Plan.ComplianceLane[0].Users[0].AssessmentDetails|Should -BeExactly $r.'Assessment Details'
        $v.Counts.Actions.Confirmed|Should -Be 1
        $v.Counts.Assessment.Open|Should -Be 2
        ($v|ConvertTo-Json -Depth 40)|Should -Not -Match 'private-canary|OccurrenceKey|QuestionKey|AccountKey|"(Verified|Operator|Note|Reference)"\s*:'
        ($x|ConvertTo-Json -Depth 40)|Should -BeExactly $before
    }
    It 'states a negative once in the summary, updates both matching details and leaves phone open' {
        $v=Show-DisplayFixture $x (New-DisplayResolution $x @{Plan2Need='No'})
        $r=$v.Rows[0]
        ([regex]::Matches($r.'Assessment Summary','no longer needed')).Count|Should -Be 1
        ([regex]::Matches($r.'Assessment Details','no longer needed')).Count|Should -Be 2
        $r.'Assessment Summary'|Should -Match 'Ask the administrator'
        $r.'Assessment Details'|Should -Not -Match 'more cost-effective'
        $v.Counts.Assessment.Confirmed|Should -Be 1
        $v.Counts.Assessment.Open|Should -Be 1
    }
}
Describe 'R5 slot and scope controls' {
    It 'does not present missing SharePoint evidence as zero' {
        $x=New-DisplayFixture $TestDrive -Incomplete
        $v=Show-DisplayFixture $x (New-DisplayResolution $x @{Plan2Need='Yes'})
        $v.Rows[0].'Assessment Summary'|Should -Match 'activity could not be verified'
        $v.Rows[0].'Assessment Details'|Should -Not -Match 'zero SharePoint'
        $v.Counts.Assessment.Open|Should -Be 2
    }
    It 'retains Premium qualifications and rejects a negative' {
        $x=New-DisplayFixture $TestDrive -Premium
        $v=Show-DisplayFixture $x (New-DisplayResolution $x @{PremiumAccess='Yes'})
        $v.Rows[0].'Assessment Details'|Should -Match 'coverage still needs checking.*Pro is retained'
        $v.Rows[0].'Assessment Summary'|Should -Match 'activity log is incomplete'
        {Show-DisplayFixture $x (New-DisplayResolution $x @{PremiumAccess='No'})}|Should -Throw '*Unsupported variant*'
    }
    It 'rejects <_> without altering originals' -ForEach 'unknown','negative conflict','slot','raw','confidence','account','drift','legacy','partial','overflow','revision','question','variant','hold','empty' {
        $x=New-DisplayFixture $TestDrive
        $d=New-DisplayResolution $x @{Plan2Need='No'}
        $caseName=$_
        switch($caseName) {
            'unknown' { $d.Changes+=@(@{OccurrenceKey='unknown'}) }
            'negative conflict' { $d.Changes[0].Code='Yes' }
            slot { $x.Run.Accounts[0].Slots.Clauses[1].Start=0 }
            raw { $x.Rows[0].Assessment='different' }
            confidence { $x.Rows[0].'Assessment Confidence'='Low' }
            account { $d.Changes[0].AccountKey='wrong' }
            drift { $x.Rows[0].'Assessment Details'+=' changed' }
            legacy { $x.Plan.AssessmentTextMode='Legacy' }
            partial { $d.Changes=@($d.Changes[0]) }
            overflow { $x.Run.Accounts[0].Slots.Clauses[1].Length=999999 }
            revision { $d.LedgerHash='0'*64 }
            question { $d.Changes[0].QuestionKey='other' }
            variant { $d.Changes[0].Code='private-canary' }
            hold { $d.Outcome='Reconcile' }
            empty { $d.Changes=@() }
        }
        # Rebind malformed synthetic inputs to exercise each inner guard separately.
        $d=$d.Clone()
        & (Get-Module ConsultantReview) {param($m,$r) Register-ReviewDisplay $m $r} $x.Run $d
        $expected=switch($caseName) {
            'unknown' {'*Unknown or duplicate occurrence*'}
            'partial' {'*Partial confirmation*'}
            {$_ -in 'negative conflict','account','question','variant'} {'*inconsistent fact*'}
            {$_ -in 'legacy','revision','hold','empty'} {'*No approved review projection*'}
            'slot' {'*Overlapping summary slots*'}
            'overflow' {'*Overlapping summary slots*'}
            'drift' {'*Archived detail drift*'}
            default {'*Archived display does not match*'}
        }
        $before=$x|ConvertTo-Json -Depth 40
        {Show-DisplayFixture $x $d}|Should -Throw -ExpectedMessage $expected
        ($x|ConvertTo-Json -Depth 40)|Should -BeExactly $before
    }
    It 'retains trial disclosures and unrelated long evidence, without adding unplanned people to action counts' {
        $x=New-DisplayFixture $TestDrive
        $x.Plan.Phases=@()
        $x.Plan.ComplianceLane=@()
        $r=$x.Rows[0]
        $r.'Assessment Summary'+=' The subscription includes trial seats.'
        $r.'Assessment Details'+=(' A&B <sample> '*1100)
        $a=$x.Run.Accounts[0]
        $a.Slots.SummaryHash=Get-FixtureHash $r.'Assessment Summary'
        $a.Slots.Details[2].Hash=Get-FixtureHash (($r.'Assessment Details' -split ' \| ')[2])
        $v=Show-DisplayFixture $x (New-DisplayResolution $x @{Plan2Need='No'})
        $v.Counts.Actions.Confirmed|Should -Be 0
        $v.Rows[0].'Assessment Summary'|Should -Match 'trial seats'
        $v.Rows[0].'Assessment Details'.EndsWith(' A&B <sample> ')|Should -BeTrue
    }
}
Describe 'Review safeguards' {
    It 'retains the unresolved PSTN route for a negative provider answer' {
        $x=New-DisplayFixture $TestDrive
        $v=Show-DisplayFixture $x (New-DisplayResolution $x @{PhoneRoute='No'})
        $v.Rows[0].'Assessment Details'|Should -Match 'If no PSTN route is configured'
        $v.Rows[0].'Assessment Summary'|Should -Match 'does not handle calls.*PSTN'
    }
    It 'requires every edited occurrence to own a summary clause' {
        $x=New-DisplayFixture $TestDrive
        $x.Run.Accounts[0].Slots.Clauses[1].Kind='Keep'
        {Show-DisplayFixture $x (New-DisplayResolution $x @{Plan2Need='Yes'})}|Should -Throw '*Missing corresponding summary slot*'
    }
    It 'rejects repeated facts when the two clauses carry different qualifications' {
        $x=New-DisplayFixture $TestDrive
        $a=$x.Run.Accounts[0]
        $r=$x.Rows[0]
        $r.'Assessment Summary'=$r.'Assessment Summary' -creplace '30 days\. A smaller plan depends on whether SharePoint Plan 2 features are needed\. Teams','30 days. Desktop app use could not be verified. A smaller plan depends on whether SharePoint Plan 2 features are needed. Teams'
        $s=$a.Slots
        $s.SummaryHash=Get-FixtureHash $r.'Assessment Summary'
        $slot=$s.Clauses[2]
        $slot.Length+=' Desktop app use could not be verified.'.Length
        $slot.Hash=Get-FixtureHash ($r.'Assessment Summary'.Substring($slot.Start,$slot.Length))
        {Show-DisplayFixture $x (New-DisplayResolution $x @{Plan2Need='Yes'})}|Should -Throw '*Repeated fact with different qualifications*'
    }
    It 'blocks changed separators and unfamiliar phone instructions' {
        $x=New-DisplayFixture $TestDrive
        $x.Rows[0].'Assessment Summary'=$x.Rows[0].'Assessment Summary'.Replace('service. No','service.!No')
        $x.Run.Accounts[0].Slots.SummaryHash=Get-FixtureHash $x.Rows[0].'Assessment Summary'
        {Show-DisplayFixture $x (New-DisplayResolution $x @{Plan2Need='Yes'})}|Should -Throw '*separator*'
        $f=$x.Run.Accounts[0].Findings[2]
        { & (Get-Module ConsultantReview) {param($f) Format-ReviewClause $f Yes 'Teams Phone SKU assigned with new rules.' -Detail} $f }|Should -Throw '*phone detail*'
    }
    It 'blocks a supporting clause with no dependencies' {
        $x=New-DisplayFixture $TestDrive
        $x.Run.Accounts[0].Slots.Clauses[-1].Dependencies=@()
        $d=New-DisplayResolution $x @{Plan2Need='Yes'}
        {Show-DisplayFixture $x $d}|Should -Throw '*Missing supporting dependencies*'
    }
    It 'serializes dictionary members with the reviewed summary and detail' {
        $x=New-DisplayFixture $TestDrive
        $x.Plan=$x.Plan|ConvertTo-Json -Depth 15|ConvertFrom-Json -AsHashtable
        $v=Show-DisplayFixture $x (New-DisplayResolution $x @{Plan2Need='No'})
        ($v.Plan.psbase.Keys -join ',')|Should -BeExactly ($x.Plan.psbase.Keys -join ',')
        $v.Plan.GetType().Name|Should -Not -Be 'Hashtable'
        $member=($v.Plan|ConvertTo-Json -Depth 15|ConvertFrom-Json).ComplianceLane[0].Users[0]
        $member.AssessmentSummary|Should -BeExactly $v.Rows[0].'Assessment Summary'
        $member.AssessmentDetails|Should -BeExactly $v.Rows[0].'Assessment Details'
    }
    It 'does not mutate list-backed membership' {
        $x=New-DisplayFixture $TestDrive
        $x.Plan.ComplianceLane[0].Users=[Collections.ArrayList]@($x.Plan.ComplianceLane[0].Users)
        $v=Show-DisplayFixture $x (New-DisplayResolution $x @{Plan2Need='Yes'})
        $x.Plan.ComplianceLane[0].Users[0].AssessmentSummary|Should -BeExactly Original
        $v.Rows[0].'Assessment Summary'|Should -Not -Match 'A smaller plan'
    }
    It 'rejects a post-resolution change to another otherwise valid answer' {
        $x=New-DisplayFixture $TestDrive
        $d=New-DisplayResolution $x @{PhoneRoute='Yes'}
        $d.Changes[0].Code='No'
        {Show-DisplayFixture $x $d}|Should -Throw '*Revalidate*'
    }
    It 'keeps unchanged presentations intact and has no positive counts' {
        $x=New-DisplayFixture $TestDrive
        $v=Show-DisplayFixture $x (New-DisplayResolution $x @{})
        $v.Counts.Assessment.Confirmed|Should -Be 0
        $v.Rows[0].'Assessment Summary'|Should -BeExactly $x.Rows[0].'Assessment Summary'
    }
}
