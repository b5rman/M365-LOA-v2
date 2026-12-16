using module ../modules/Classes.psm1
BeforeAll {
    Import-Module "$PSScriptRoot/../modules/AssessmentText.psm1" -Force
    . "$PSScriptRoot/AssessmentPresentationFixtures.ps1"
    $examples = Get-Content "$PSScriptRoot/fixtures/AssessmentExamples.json" -Raw | ConvertFrom-Json -AsHashtable
}
Describe 'Assessment text contract' {
    It 'keeps deferrals, coverage conditions and report gaps beside the estimate even in a long summary' {
        $summary=('Several independent findings apply to this account. ' * 10) +
            'Defer the move to Office 365 E1. Verify how phone service and Teams access would continue. Verify coverage first. The Copilot usage report was unavailable. The annual estimate is €153.'
        $row=[pscustomobject]@{'Assessment Summary'=$summary;'Assessment Details'='First. | Second.';'All Tags'='E3_TO_E1; COPILOT_WATCHLIST'}
        Set-LoaReviewedEvidence $row D90
        $row.'Assessment Summary' | Should -Match 'Defer the move.*Verify how phone.*Verify coverage first.*report was unavailable.*€153'
        $row.'Assessment Details' | Should -Be 'First. | Second.'
    }
    It 'limits the no-activity claim to measured workloads when the Apps report was unavailable' {
        $p=New-WordingExample @{Tags=@('NO_ACTIVITY');Context=@{};Facts=@{}}
        $p.Recommendations[0].Metadata=@{}
        $p.Evidence=New-LoaPresentationEvidence @{} @{AvailableData=@('ActivityData')}
        $summary=(New-LoaAssessmentPresentation @p).Summary
        $summary | Should -Match 'app usage.*(unavailable|unmeasured|not collected)'
        $summary | Should -Match 'email.*Teams.*OneDrive.*SharePoint'
        $summary | Should -Not -Match 'No Microsoft 365 workload activity'
        $p.Evidence.Apps=$true
        (New-LoaAssessmentPresentation @p).Summary | Should -Match 'No Microsoft 365 workload activity'
    }
    It 'keeps the explicit hold disclosure for <tag> even without a presentation flag' -ForEach @(
        @{tag='FRONTLINE_RESCUE';note='Hold status could not be verified this run.'}
        @{tag='LEGACY_SERVICE';note='Hold and auto-expanding archive state could not be verified this run.'}
        @{tag='DISABLED_ACCOUNT';note='Hold status could not be checked.'}
        @{tag='E3_TO_E1';note='Hold and archive state could not be verified this run.'}
        @{tag='EXO_ONLY_DOWNGRADE';note='Hold, retention and archive status could not be verified.'}
        @{tag='F3_TO_F1';note='Hold status and mailbox use could not be checked.'}
        @{tag='GUEST_REVIEW';note="The audit could not verify the mailbox's hold or archive state."}
        @{tag='EXO_SHELFWARE';note='Hold status and any additional archive state could not be verified.'}
        @{tag='NON_HUMAN_PREMIUM';note="The mailbox's hold state could not be verified."}
        @{tag='SHARED_MBX_CANDIDATE';note='Its hold state cannot be read from Microsoft 365.'}
    ) {
        $p=New-WordingExample @{Tags=@($tag);Context=@{};Facts=@{}}
        $p.Row.Assessment=$p.Recommendations[0].Text=$note
        $result=New-LoaAssessmentPresentation @p
        $result.Summary | Should -Match 'hold.*retention.*could not be verified'
        if ($tag -eq 'LEGACY_SERVICE') { $result.Summary | Should -Match 'auto-expanding archive' }
        $result.Details | Should -Match ([regex]::Escape($note))
        $p.Row.Assessment=$p.Recommendations[0].Text='No hold marker was detected.'
        (New-LoaAssessmentPresentation @p).Summary | Should -Not -Match 'hold.*could not be verified'
    }
    It 'keeps the guest replacement deferred alongside a live phone line' {
        $p=New-WordingExample @{Tags=@('GUEST_REVIEW','TEAMS_PHONE');Context=@{};Facts=@{GUEST_REVIEW=@{PhoneBlocked=$true};TEAMS_PHONE=@{Live=$true}}}
        $result=New-LoaAssessmentPresentation @p
        $result.Summary | Should -Match 'Defer the guest license replacement'
        $result.Summary | Should -Match 'active line|phone service is in use'
        ($result.Details -split ' \| ')[0] | Should -Match 'Defer the guest license replacement'
    }
    It 'distinguishes a selected <route> comparison from other account savings' -ForEach @(
        @{route='swap';swap=$true;amount=120}
        @{route='consolidation';swap=$false;amount=140}
    ) {
        $p=New-WordingExample @{Tags=@('SUITE_INVERSION','TEAMS_PHONE_RIGHTSIZE','INACTIVE_ADDON');Context=@{};Savings=265.20d
            Facts=@{TEAMS_PHONE_RIGHTSIZE=@{Swap=120;Consolidation=$(if ($swap) {100} else {140});SwapPreferred=$swap}}}
        $summary=(New-LoaAssessmentPresentation @p).Summary
        $summary | Should -Match "$route.*€$amount\.00"
        $summary | Should -Match 'account.*€265\.20'
        $summary | Should -Not -Match 'alternative could save €265'
    }
    It 'keeps unchecked policy evidence when never activated accompanies <_>' -ForEach 'E3_TO_E1','BIZ_DOWNGRADE','EXO_ONLY_DOWNGRADE' {
        $p=New-WordingExample @{Tags=@($_,'NEVER_ACTIVATED');Context=@{};Facts=@{NEVER_ACTIVATED=@{Unchecked=@('Conditional Access policies')}}}
        (New-LoaAssessmentPresentation @p).Summary | Should -Match 'could not verify Conditional Access policies'
    }
    It 'keeps unmeasured device evidence when a security finding accompanies a dormant administrator' {
        $p=New-WordingExample @{Tags=@('DORMANT_ADMIN','SECURITY_GAP');Context=@{};Facts=@{}}
        (New-LoaAssessmentPresentation @p -Evidence @{Devices=$false}).Summary | Should -Match 'Device enrollment is unverified'
    }
    It 'keeps the mailbox measurement gap alongside a conversion and a security finding' {
        $p=New-WordingExample @{Tags=@('SECURITY_GAP','SHARED_MBX_CANDIDATE');Context=@{MissingDataSources=@('MailboxUsage')};Facts=@{}}
        (New-LoaAssessmentPresentation @p).Summary | Should -Match 'mailbox size is (unknown|unverified)'
    }
    It 'keeps archive and storage conditions alongside the Defender conversion alternative' {
        $p=New-WordingExample @{Tags=@('SHARED_MBX_CANDIDATE','SECURITY_GAP');Context=@{MissingDataSources=@('EmailActivity');ODFileCount=4};Facts=@{SHARED_MBX_CANDIDATE=@{Alternative=77}}}
        $summary=(New-LoaAssessmentPresentation @p).Summary
        $summary | Should -Match 'Email activity is unverified'
        $summary | Should -Not -Match 'received 0'
        $summary | Should -Match 'Archive status is unknown'
        $summary | Should -Match '4 OneDrive files'
    }
    It 'preserves a desktop measurement gap in longer combinations' {
        $p=New-WordingExample @{Tags=@('SPO_PLAN_MISMATCH','E3_TO_E1','NEVER_ACTIVATED');Context=@{};Facts=@{}}
        (New-LoaAssessmentPresentation @p -Evidence @{Apps=$false}).Summary | Should -Match 'Desktop app use could not be verified'
    }
    It 'keeps an unavailable desktop measurement alongside a plan change' {
        $p=New-WordingExample @{Tags=@('SPO_PLAN_MISMATCH','E3_TO_E1');Context=@{};Facts=@{}}
        (New-LoaAssessmentPresentation @p -Evidence @{Apps=$false}).Summary | Should -Match 'Desktop app use could not be verified'
    }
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
