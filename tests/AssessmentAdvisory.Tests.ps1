BeforeAll {
    Import-Module "$PSScriptRoot/../modules/AssessmentText.psm1" -Force
    Import-Module "$PSScriptRoot/../modules/TagDisplay.psm1" -Force
    Import-Module "$PSScriptRoot/../modules/RemediationEngine.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot/../modules/RemediationText.psm1" -Force
    . "$PSScriptRoot/AssessmentPresentationFixtures.ps1"
    $catalog = Import-RemediationActions "$PSScriptRoot/../remediation/RemediationActions.json"
    function Show-Advisory($tags, $ctx=@{}, $facts=@{}, $evidence=@{}) {
        $params = New-WordingExample @{Tags=@($tags); Context=$ctx; Facts=$facts}
        New-LoaAssessmentPresentation @params -Evidence $evidence
    }
}
Describe 'Account advice from measured evidence' {
    It 'preserves the Copilot hold on <_> without offering a license change' -ForEach 'NO_ACTIVITY','DORMANT','FRONTLINE_BLOCKED','E3_TO_E1','NEVER_ACTIVATED' {
        $params=New-WordingExample @{Tags=@($_,'COPILOT_ACTIVE');Context=@{};Facts=@{}}
        $meta=$params.Recommendations[0].Metadata
        $meta.RemediationIneligible=$true
        if ($_ -eq 'NEVER_ACTIVATED') { $meta.Presentation.CopilotBlocked=$true } else { $meta.CopilotUseHeld=$true }
        $result=New-LoaAssessmentPresentation @params
        $result.Summary | Should -Match 'Defer .*Review Copilot use'
        $result.Summary | Should -Not -Match 'may fit|no Copilot activity|annual estimate'
        $result.Details | Should -Match 'preserve the access'
    }
    It 'distinguishes <state> evidence from zero usage' -ForEach @(
        @{state='Uncertain'; expected='review period'}
        @{state='Other'; expected='paid features'}
        @{state='NoRow'; expected='no entry'}
    ) {
        $result=Show-Advisory COPILOT_WATCHLIST @{} @{COPILOT_WATCHLIST=@{Measured=$true;UsageState=$state}}
        $result.Summary | Should -Match $expected
        $result.Summary | Should -Not -Match 'training|no Copilot activity'
    }
    It 'holds back the mailbox conversion when forwarding coexists with mail activity' {
        $p=New-WordingExample @{Tags=@('FORWARDING_MAILBOX');Context=@{EmailRead=1;ForwardingIsExternal=$true};Facts=@{}}
        $p.Recommendations[0].Metadata.RemediationIneligible=$true
        $result=New-LoaAssessmentPresentation @p
        $result.Summary | Should -Match 'read activity'
        $result.Summary | Should -Not -Match 'mail contact'
    }
    It 'does not assume deletion for an unverified mailbox type' {
        $result=Show-Advisory UNLICENSED_DATA @{MailboxSizeMB=45} @{UNLICENSED_DATA=@{TypeUnknown=$true;Mail=$true}}
        $result.Summary | Should -Match 'mailbox type is unknown'
        $result.Summary | Should -Not -Match 'permanent deletion'
    }
    It 'keeps unmeasured checks visible' {
        (Show-Advisory SPO_PLAN_MISMATCH @{} @{} @{Apps=$false}).Summary | Should -Match 'Desktop app use could not'
        (Show-Advisory DEVICE_ACCOUNT @{} @{} @{Devices=$false}).Summary | Should -Match 'could not verify Intune'
        (Show-Advisory NEVER_ACTIVATED @{} @{NEVER_ACTIVATED=@{Unchecked=@('Conditional Access policies')}}).Summary | Should -Match 'could not verify Conditional Access'
    }
    It 'supports every displayed finding on its own and keeps all details alongside another finding' {
        $keys = (Get-LoaTagDisplay).DisplayMap.Keys
        $keys.Count | Should -BeGreaterThan 130
        foreach ($key in $keys) {
            $solo = Show-Advisory $key
            $solo.Status | Should -Be Reviewed -Because $key
            $solo.Summary | Should -Not -BeNullOrEmpty -Because $key
            $both = Show-Advisory @($key,'ADMIN_REVIEW')
            $both.Status | Should -Be Reviewed -Because $key
            ($both.Details -split ' \| ').Count | Should -Be 2 -Because $key
        }
    }
    It 'distinguishes mail receipt from active work and explicit zero from missing data' {
        $ctx = @{EmailTotal=30; EmailReceive=30}
        (Show-Advisory ADMIN_REVIEW $ctx).Summary | Should -Match '30 messages received.*Receipt alone'
        $ctx.Email = @{'Receive Count'=30;'Send Count'=0;'Read Count'=0}
        (Show-Advisory ADMIN_REVIEW $ctx).Summary | Should -Match '30 messages received.*No sends or reads'
        $ctx.MissingDataSources = @('EmailActivity')
        (Show-Advisory ADMIN_REVIEW $ctx).Summary | Should -Match 'Email activity was unavailable'
    }
    It 'preserves mail direction for <expected>' -ForEach @(
        @{sent=2; read=0; expected='2 messages sent'}
        @{sent=0; read=1; expected='1 message read'}
        @{sent=1; read=3; expected='1 message sent, 3 messages read'}
        @{sent=0; read=0; expected='No messages were sent, received or read'}
    ) {
        $ctx = @{EmailSend=$sent; EmailRead=$read; Email=@{'Receive Count'=0;'Send Count'=$sent;'Read Count'=$read}}
        (Show-Advisory ADMIN_REVIEW $ctx).Summary | Should -Match $expected
    }
    It 'describes <price> compared with 42 without implying a booked saving' -ForEach @(
        @{price=42; match='same at €42.00'}
        @{price=73.2; match='€73.20.*more than.*€42.00'}
        @{price=20; match='€20.00.*less than.*€42.00'}
        @{price=42.001; match='displayed precision'}
    ) {
        $result = Show-Advisory GUEST_REVIEW @{AnnualCost=42} @{GUEST_REVIEW=@{GuestReplacement=$price}}
        $result.Summary | Should -Match $match
        $result.Summary | Should -Not -Match 'annual estimate'
    }
    It 'names the reason for a blocked option without assigning it the account estimate' {
        $r = Show-Advisory FRONTLINE_BLOCKED @{} @{FRONTLINE_BLOCKED=@{BlockReason='Desktop';Activations=3}}
        $r.Summary | Should -Match 'on hold.*3 Windows or Mac activations'
        (Show-Advisory OD_KIOSK_WASTE).Summary | Should -Match 'usage is unknown'
    }
    It 'preserves governance dependencies and distinguishes missing logs from zero activity' {
        (Show-Advisory ENTRA_P2_DOWNGRADE @{} @{ENTRA_P2_DOWNGRADE=@{Governance='Present'}}).Summary | Should -Match 'Retain Entra ID P2'
        (Show-Advisory ENTRA_P2_DOWNGRADE @{} @{ENTRA_P2_DOWNGRADE=@{Governance='Unknown'}}).Summary | Should -Match 'incomplete.*Defer'
        (Show-Advisory PBI_PPU_SHELFWARE @{} @{PBI_PPU_SHELFWARE=@{Complete=$false}}).Summary | Should -Match 'Incomplete logs'
        (Show-Advisory PBI_PPU_SHELFWARE @{} @{PBI_PPU_SHELFWARE=@{Complete=$true;WindowDays=28}}).Summary | Should -Match '28 days'
    }
    It 'distinguishes add-ons retained after consolidation and the alternate downgrade' {
        $r = Show-Advisory @('BIZ_PREMIUM_INVERSION','BIZ_DOWNGRADE') @{} @{BIZ_PREMIUM_INVERSION=@{Included='Intune';Separate='Entra ID P2'}}
        $r.Summary | Should -Match 'Intune.*Entra ID P2.*alternatives'
    }
    It 'recognizes comma-separated privileged roles and avoids attributing savings to a free license' {
        $r = Show-Advisory DORMANT_ADMIN @{AdminRoles='Global Administrator, Security Administrator'; SkuList=@('FLOW_FREE'); LicenseFriendly='Microsoft Power Automate Free'; DaysSinceSignIn=655}
        $r.Summary | Should -Match '655 days.*2 administrator roles.*Power Automate Free carries no saving'
    }
    It 'keeps the included and excluded amounts distinct in a seven-finding review' {
        $tags = 'ADMIN_REVIEW','DUPLICATE','SUITE_INVERSION','COPILOT_ACTIVE','AI_OVERLAP_REVIEW','TEAMS_PHONE','INTUNE_SUITE_OVERLAP'
        $params = New-WordingExample @{Tags=$tags; Savings=204.12; Context=@{EmailSend=333;EmailReceive=39289;EmailRead=21266}
            Facts=@{DUPLICATE=@{Savings=131.04}; SUITE_INVERSION=@{Savings=73.08}; AI_OVERLAP_REVIEW=@{Comparison=104.4}}}
        $params.Recommendations[1].Metadata.FlaggedSkus=@('EMS')
        $r = New-LoaAssessmentPresentation @params
        ($r.Details -split ' \| ').Count | Should -Be 7
        ($r.Summary -split ' ').Count | Should -BeLessOrEqual 90
        $r.Summary | Should -Match '104.40.*Teams Premium.*excluded'
        $r.Summary | Should -Match '204.12.*131.04.*73.08'
    }
    It 'leaves unpriced routes unpriced' {
        (Show-Advisory GUEST_REVIEW @{AnnualCost=42}).Summary | Should -Not -Match 'replacement costs'
    }
    It 'checks inventory only for the affected assignment and accounts for warning seats' {
        $sku = @{SkuPartNumber='POWER_BI_PRO';PrepaidUnits=@{Enabled=5;Warning=1};ConsumedUnits=5}
        $inventory = @{SubscribedSkus=@($sku);LkpSubscription=@{POWER_BI_PRO=@{Status='Enabled'}}}
        $ctx = @{LicenseErrors='POWER_BI_PRO: CountViolation; SPE_E5: DependencyViolation'}
        foreach ($used in 5,6,7) {
            $sku.ConsumedUnits=$used
            $ev = New-LoaPresentationEvidence -Inventory $inventory -Tenant @{}
            $text = (Show-Advisory LICENSE_ERROR $ctx @{} $ev).Summary
            $text | Should -Match @{'5'='1 seat available';'6'='No seats were available';'7'='could not be confirmed'}["$used"]
            $text | Should -Match 'conflicts'
            $text | Should -Not -Match 'POWER_BI_PRO|SPE_E5|purchase'
        }
        $inventory.SubscribedSkus = @($sku,$sku)
        (New-LoaPresentationEvidence $inventory @{}).Seats.POWER_BI_PRO | Should -BeNullOrEmpty
    }
    It 'keeps the coverage dependency in both affected details, including filtered views' {
        $r = Show-Advisory @('DUPLICATE','FRONTLINE','ADMIN_REVIEW')
        $r.Summary | Should -Match 'depends on the new suite'
        (($r.Details -split ' \| ') -match 'depends on the new suite').Count | Should -Be 2
    }
    It 'attaches a phone blocker only to the affected action' {
        $r = Show-Advisory @('FORWARDING_MAILBOX','FRONTLINE') @{} @{FORWARDING_MAILBOX=@{PhoneBlocked=$true}}
        $r.Summary | Should -Match 'Defer.*mail contact'
        ($r.Details -split ' \| ')[0] | Should -Match 'phone'
        ($r.Details -split ' \| ')[1] | Should -Not -Match 'phone'
    }
}
Describe 'Remediation evidence belongs to the package members' {
    It 'keeps measured zero, missing and on-premises separate in the selected package' {
        $rows = foreach ($i in 1..4) {
            $tag = if ($i -eq 4) { 'DUPLICATE' } else { 'E3_TO_E1' }
            [pscustomobject]@{
                'All Tags'=$tag; 'User Principal Name'="$i@example.invalid"; 'Display Name'="Example $i"
                'Savings Breakdown'="$tag=10"; 'Estimated Annual Savings (EUR)'=10
                'Estimated Compliance Cost (EUR)'=0; Assessment='Original'; 'Assessment Summary'='Summary'
                'Assessment Details'='Detail'; 'Uses Desktop Apps'='False'; 'Web Apps Used'='Word'
                'Mailbox Size (MB)'='0'; 'Mailbox Location'=$(if ($i -eq 3) {'OnPremises'} else {'Cloud'})
                'Missing Data Sources'=$(if ($i -eq 2) {'MailboxUsage; M365AppPlatform'})
            }
        }
        $plan = Build-RemediationPlan -UserRows $rows -ActionData $catalog -IncludePresentation
        $package = $plan.Phases.Packages | Where-Object { $_.Tags -contains 'E3_TO_E1' }
        $package.DisplayEvidence.Counts.Total | Should -Be 3
        $lead = (Get-LoaRemediationText $package Savings).Lead
        $lead | Should -Match '1 of 1 measured'
        $lead | Should -Match 'On-premises'
        $lead | Should -Match 'unresolved for 1'
        $lead | Should -Match 'unverified for 1'
        $lead | Should -Match '2 of 3'
        $rawQuestion = $package.VerificationQuestion
        $rawChecks = $package.Prerequisites -join '|'
        $view = ConvertTo-LoaRemediationDisplayPlan $plan
        ($view | ConvertTo-Json -Depth 20) | Should -Not -Match 'DisplayEvidence'
        $shown = $view.Phases.Packages | Where-Object { $_.Tags -contains 'E3_TO_E1' }
        $shown.VerificationQuestion | Should -BeExactly $shown.Display.Question
        $shown.Display.Question | Should -Match 'SharePoint'
        foreach ($check in $shown.Prerequisites) { $shown.Display.Checks | Should -Contain $check }
        $package.VerificationQuestion | Should -BeExactly $rawQuestion
        ($package.Prerequisites -join '|') | Should -BeExactly $rawChecks
        $package.VerificationQuestion = 'Has the department approved the migration?'
        $package.Prerequisites = @('Keep this additional condition')
        $custom = (ConvertTo-LoaRemediationDisplayPlan $plan).Phases.Packages | Where-Object { $_.Tags -contains 'E3_TO_E1' }
        $custom.Display.Question | Should -BeExactly $package.VerificationQuestion
        $custom.Display.Checks | Should -Contain 'Keep this additional condition'
    }
}
