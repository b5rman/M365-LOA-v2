using module ../modules/Classes.psm1
BeforeAll {
    Import-Module "$PSScriptRoot/../modules/AssessmentText.psm1" -Force
    . "$PSScriptRoot/AssessmentPresentationFixtures.ps1"
    $examples = Get-Content "$PSScriptRoot/fixtures/AssessmentExamples.json" -Raw | ConvertFrom-Json -AsHashtable
}
Describe 'Assessment text contract' {
    It 'names the actual products in an add-on summary without changing the claim' {
        $p = New-WordingExample @{Tags=@('INACTIVE_ADDON');Context=@{};Facts=@{}}
        $p.Recommendations[0].Metadata.FlaggedSkus = @('POWER_BI_PRO','VISIOCLIENT')
        $view = New-LoaAssessmentPresentation @p
        $view.Summary | Should -Match 'Power BI Pro, Visio Plan 2'
        $p.Recommendations[0].Metadata.FlaggedSkus | Should -Be @('POWER_BI_PRO','VISIOCLIENT')
    }
    It 'names an assignment error once and preserves the machine evidence' {
        $err = 'POWER_BI_PRO: CountViolation'
        $p = New-WordingExample @{Tags=@('LICENSE_ERROR');Context=@{LicenseErrors=$err};Facts=@{}}
        $p.Row.Assessment = $p.Recommendations[0].Text = "License assignment failed: $err."
        $view = New-LoaAssessmentPresentation @p
        $view.Details | Should -BeExactly 'License assignment failed: Power BI Pro: CountViolation.'
        $p.Context.LicenseErrors | Should -BeExactly $err
    }
    It 'does not treat an unavailable Copilot report as inactivity for <_>' -ForEach 'COPILOT_RECLAIM','COPILOT_WATCHLIST' {
        $p=New-WordingExample @{Tags=@($_);Context=@{};Facts=@{}}
        $p.Recommendations[0].Metadata.Presentation.Measured=$false
        $summary=(New-LoaAssessmentPresentation @p).Summary
        $summary | Should -Match 'unavailable'
        $summary | Should -Not -Match 'No Copilot|zero'
    }
    It 'retains audit evidence when the usage report is missing' {
        $p=New-WordingExample @{Tags=@('COPILOT_WATCHLIST');Context=@{};Facts=@{COPILOT_WATCHLIST=@{Measured=$false; AuditUse=$true}}}
        (New-LoaAssessmentPresentation @p).Summary | Should -Match 'audit log'
    }
    It 'keeps held room evidence and removes the unconditional option' {
        $p=New-WordingExample ($examples | Where-Object Id -eq C01)
        $p.Row.Assessment=$p.Recommendations[0].Text='Keep suite coverage. Booking-only resource mailboxes require no license at all. Option 1: remove the license entirely if this is a booking-only resource with no device. Option 2: replace it with Teams Rooms Basic/Pro if a Teams Rooms device is in use.'
        $result=New-LoaAssessmentPresentation @p
        $result.Details | Should -Match 'Keep suite coverage'
        $result.Details | Should -Not -Match 'remove the license entirely|require no license'
    }
    It 'retains concurrent blockers without offering the downgrade' {
        $p=New-WordingExample @{Tags=@('E3_TO_E1');Context=@{};Facts=@{E3_TO_E1=@{CloudPcBlocked=$true}}}
        $p.Recommendations[0].Metadata.ExchangeDlpBlockedSkus=@('E3')
        $p.Recommendations[0].Metadata.TeamsPhoneBlockedSkus=@('E3')
        $summary=(New-LoaAssessmentPresentation @p).Summary
        foreach ($risk in 'phone','data loss prevention','Cloud PC') { $summary | Should -Match $risk }
        $summary | Should -Not -Match 'E1 may fit'
    }
    It 'warns about unverified retention and active phone service even outside guest accounts' {
        $p=New-WordingExample @{Tags=@('DORMANT','TEAMS_PHONE');Context=@{};Savings=100;Facts=@{DORMANT=@{VerifyHold=$true};TEAMS_PHONE=@{Live=$true}}}
        $result=New-LoaAssessmentPresentation @p
        $result.Summary | Should -Match 'hold.*phone.*depends'
        $result.Details.Split('|')[0] | Should -Match 'phone'
    }
    It 'keeps unverified retention visible on <_>' -ForEach 'AUTOMATION_ACCOUNT','BACKGROUND_SYNC' {
        $p=New-WordingExample @{Tags=@($_);Context=@{};Savings=80;Facts=@{}}
        $p.Recommendations[0].Metadata.Presentation.VerifyHold=$true
        $result=New-LoaAssessmentPresentation @p
        $result.Summary | Should -Match 'hold.*depends'
        $result.Details | Should -Match 'hold'
    }
    It 'does not infer mailbox exposure from OneDrive-only evidence' {
        $p=New-WordingExample @{Tags=@('UNLICENSED_DATA');Context=@{MailboxSizeMB=20; ODFileCount=42};Facts=@{UNLICENSED_DATA=@{Mail=$false}}}
        (New-LoaAssessmentPresentation @p).Summary | Should -Not -Match 'mail'
    }
    It 'names the chosen Teams Phone route without adding the alternatives' {
        $p=New-WordingExample @{Tags=@('SUITE_INVERSION','TEAMS_PHONE_RIGHTSIZE');Context=@{};Savings=120;Facts=@{TEAMS_PHONE_RIGHTSIZE=@{Swap=120; Consolidation=100; SwapPreferred=$true}}}
        $summary=(New-LoaAssessmentPresentation @p).Summary
        $summary | Should -Match 'alternative.*swap.*120.00'
        $summary | Should -Not -Match '220'
    }
    It 'PreservesRepeatedTagsByOrdinal and leaves inputs untouched' {
        $p = New-WordingExample @{Tags=@('OVERLAPPING','OVERLAPPING'); Context=@{}; Facts=@{}}
        $p.Recommendations[1].Text='A different product.'
        $p.Row.Assessment='Supporting evidence for OVERLAPPING. | A different product.'
        $copy=ConvertTo-Json $p -Depth 10
        $result=New-LoaAssessmentPresentation @p
        $result.Details | Should -Match 'OVERLAPPING\. \| A different product'
        ConvertTo-Json $p -Depth 10 | Should -BeExactly $copy
    }
    It 'RejectsUnalignedDetails' {
        $p=New-WordingExample $examples[0]
        $p.Row.Assessment+=' | injected'
        (New-LoaAssessmentPresentation @p).Status | Should -Be Legacy
    }
    It 'AcceptsNullRecommendations' {
        $p=New-WordingExample $examples[-1]
        $p.Recommendations=$null
        (New-LoaAssessmentPresentation @p).Status | Should -Be NoFinding
    }
    It 'expands partial coverage without invented findings' {
        $p=New-WordingExample @{Tags=@('NEW_TAG','DORMANT');Context=@{};Facts=@{}}
        $r=New-LoaAssessmentPresentation @p
        $r.Status | Should -Be Partial
        $r.Summary | Should -BeNullOrEmpty
        $r.Details | Should -Match '^Supporting evidence for NEW_TAG'
    }
    It 'does not merge equal prices on unrelated targets' {
        $p=New-WordingExample ($examples | Where-Object Id -eq C04)
        $p.Recommendations[2].Metadata.Presentation.Target='Another plan'
        ([regex]::Matches((New-LoaAssessmentPresentation @p).Summary,'77\.28')).Count | Should -Be 2
    }
    It 'reports the supplied period <_>' -ForEach 'D7','D30','D90','D180' {
        $p=New-WordingExample ($examples | Where-Object Id -eq S60)
        $p.ReportPeriod=$_
        (New-LoaAssessmentPresentation @p).Summary | Should -Match "$($_.Substring(1)) days"
    }
}
