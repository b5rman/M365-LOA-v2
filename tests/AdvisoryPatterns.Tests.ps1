# Fresh synthetic inputs resembling the nineteen decision patterns. No
# identity, tenant assignment, historic price or measured usage is replayed.
BeforeDiscovery {
    $patterns=@(
        @{N=1;Tags='DORMANT_ADMIN ADMIN_REVIEW';Context=@{AdminRoles='Global Reader; Compliance Administrator';DaysSinceSignIn=670;DaysSinceNonInteractive=650};Need='emergency';Recovery=$true}
        @{N=2;Tags='DORMANT GUEST_REVIEW';Context=@{IsGuest=$true;DaysSinceSignIn=688;MailboxLocation='None'};Need='sponsor';Recovery=$true}
        @{N=3;Tags='CA_COMPLIANCE';Context=@{CaPolicies='A; B';IsLicensed=$false};Need='Entra ID P1'}
        @{N=4;Tags='SHARED_MAILBOX';Context=@{IsSharedMailbox=$true;MailboxSizeMB=20};Need='Exchange data loss prevention'}
        @{N=5;Tags='DORMANT';Context=@{DaysSinceSignIn=159;ODFileCount=42};Need='OneDrive';Recovery=$true}
        @{N=6;Tags='DISABLED_ACCOUNT';Context=@{IsAccountEnabled=$false;MdoPolicyCoverage='A';MailboxSizeMB=20};Need='Defender';Recovery=$true}
        @{N=7;Tags='NEVER_SIGNED_IN ADMIN_REVIEW PURVIEW_DLP_OVERLAP';Context=@{IsAdmin=$true;EmailReceive=2};Need='alerts'}
        @{N=8;Tags='ONBOARDING_WATCH PURVIEW_DLP_OVERLAP';Context=@{DaysSinceAccountCreated=42;EmailReceive=7};Need='onboarding'}
        @{N=9;Tags='CA_MDO_COMBINED';Context=@{IsLicensed=$false;IsSharedMailbox=$true;CaPolicies='A; B';MdoPolicyCoverage='C; D';MdoCoverageNonBuiltIn=$true};Need='Defender'}
        @{N=10;Tags='NEVER_ACTIVATED ADMIN_REVIEW SPO_PLAN_MISMATCH PURVIEW_DLP_OVERLAP';Context=@{IsAdmin=$true;EmailReceive=32};Need='Copilot.*Exchange data loss prevention.*alerts.*SharePoint'}
        @{N=11;Tags='NEVER_SIGNED_IN';Context=@{DaysSinceAccountCreated=380;CaPolicies='A; B'};Need='onboarding';Recovery=$true}
        @{N=12;Tags='DORMANT_ADMIN ADMIN_REVIEW';Context=@{AdminRoles='Global Reader';DaysSinceSignIn=680;DaysSinceNonInteractive=680};Need='Global Reader';Recovery=$true}
        @{N=13;Tags='DORMANT';Context=@{DaysSinceSignIn=659;DaysSinceNonInteractive=15};Need='background';Recovery=$true}
        @{N=14;Tags='DORMANT';Context=@{DaysSinceSignIn=420;ODStorageMB=1024};Need='backup';Recovery=$true}
        @{N=15;Tags='DORMANT';Context=@{DaysSinceSignIn=687;DaysSinceNonInteractive=660};Need='background';Recovery=$true}
        @{N=16;Tags='DORMANT';Context=@{DaysSinceSignIn=661;LastWorkloadActivitySource='Teams';DaysSinceLastWorkloadActivity=630};Need='Teams';Recovery=$true}
        @{N=17;Tags='DISABLED_ACCOUNT';Context=@{IsAccountEnabled=$false};Need='size is unknown';Recovery=$true}
        @{N=18;Tags='ONBOARDING_WATCH PURVIEW_DLP_OVERLAP';Context=@{EmailReceive=1;DaysSinceAccountCreated=48};Need='1 message'}
        @{N=19;Tags='ONBOARDING_WATCH PURVIEW_DLP_OVERLAP';Context=@{EmailReceive=1;DaysSinceAccountCreated=47};Need='planned start'}
    )
}
BeforeAll {
    Import-Module "$PSScriptRoot/../modules/AssessmentText.psm1" -Force
    . "$PSScriptRoot/AssessmentPresentationFixtures.ps1"
    $note=' No PSTN or Direct Routing calls were recorded during the period checked, so before switching verify that no assigned telephone number or operational phone service depends on Teams.'
}
Describe 'Decision wording remains specific to the source evidence' {
    It 'does not assume E3 includes limited premium workloads for <_>' -ForEach 'basic','limited' {
        $p=New-WordingExample @{Tags=@('PURVIEW_DLP_OVERLAP');Context=@{};Facts=@{}}
        $raw=if($_ -eq 'basic'){'Tenant-wide DLP policies are active for Exchange, but these workloads are included in E3 licenses.'}
             else{'Enforcing Teams Chat or Endpoint DLP (E5-exclusive) tenant-wide is what would justify the E5 Compliance premium.'}
        $p.Row.Assessment=$p.Recommendations[0].Text=$raw
        $c=New-LoaAssessmentPresentation @p
        $c.Summary|Should -Match 'keeping E5 unless E3 covers all required controls'
        $c.Summary|Should -Not -Match 'E3 may cover'
        $c.Details|Should -BeExactly $raw
    }
    It 'limits the all-user statement to Conditional Access in a combined finding' {
        $p=New-WordingExample @{Tags=@('CA_MDO_COMBINED');Context=@{IsLicensed=$false;IsSharedMailbox=$true;CaPolicies='A; B';MdoPolicyCoverage='C; D';MdoCoverageNonBuiltIn=$true};Facts=@{}}
        $c=New-LoaAssessmentPresentation @p
        $c.Summary|Should -Match 'Defender.*Conditional Access policies cover all users'
        $c.Summary|Should -Not -Match '\. The policies cover all users'
    }
    It 'defers changing active coverage rather than deferring the license itself for <_>' -ForEach 'DORMANT_ADMIN','SHARED_MAILBOX','DISABLED_SHARED_MAILBOX' {
        $p=New-WordingExample @{Tags=@($_);Context=@{};Facts=@{}}
        $p.Recommendations[0].Metadata.TeamsPhoneBlockedSkus=@('SPE_E3')
        $c=New-LoaAssessmentPresentation @p
        foreach($line in $c.Summary,$c.Details){
            $line|Should -Match 'Defer changes to the (administrator license|mailbox assignment).*phone service and Teams access'
        }
    }
}
Describe 'Independent recommendations alongside the original recovery decision' {
    It '<N> <Tags> keeps evidence and scope in a paid, mixed and trial pool' -ForEach $patterns {
        $items=$Tags.Split(' ')
        foreach($kind in 'Trial','Mixed','Paid'){
            $amount=if($Recovery){100d}else{0d}
            $p=New-WordingExample @{Tags=$items;Context=$Context;Facts=@{};Savings=$amount}
            $p.Row|Add-Member NoteProperty 'Assigned Licenses' 'SPE_E5'
            $confidence=if($N -in 3,9){'High'}else{'Review'}
            $p.Row|Add-Member NoteProperty 'Assessment Confidence' $confidence
            foreach($card in $p.Recommendations){$card.Confidence=$confidence}
            $first=$p.Recommendations[0]
            if($Recovery){
                $first.Savings=$amount
                $first.Tier=1
                $first.Text="The license supports this account.$note"
                $p.Context.SkuList=@('SPE_E5')
                $p.Context.TelephoneActivityEvidence="No calls recorded $([char]0x2014) complete"
            }
            if($N -eq 7){
                $first.Metadata.RemediationIneligible=$true
                $first.Text='Verify the remaining Exchange DLP licence before removing the license.'
            }
            if($N -in 4,10){$first.Metadata.ExchangeDlpBlockedSkus=@('SPE_E5')}
            if($N -eq 10){$first.Metadata.CopilotUseHeld=$true}
            $p.Row.Assessment=$p.Recommendations.Text -join ' | '
            $raw=$p.Row.Assessment
            Add-LoaAssessmentPresentation @p -Evidence @{TrialProducts=@{SPE_E5=$kind}}|Should -Be Reviewed
            $summary=$p.Row.'Assessment Summary'
            $summary|Should -Match $Need
            $summary|Should -Not -Match 'Check the conditions in|No license saving is included|active line'
            $p.Row.Assessment|Should -BeExactly $raw
            ($p.Row.'Assessment Details' -split ' \| ').Count|Should -Be $items.Count
            $p.Row.'Estimated Annual Savings (EUR)'|Should -Be $amount
            $p.Row.'Assessment Confidence'|Should -BeExactly $confidence
            # Four separate decisions. Keep the conditions and receipt-bound
            # SharePoint sentence together even above the usual 70 words.
            if ($N -eq 10) {
                ($summary.Trim() -split '\s+').Count | Should -BeLessOrEqual 90
                $summary|Should -Match 'Copilot.*Exchange data loss prevention.*alerts.*SharePoint activity could not be verified.*smaller plan.*E5'
            }
            if ($N -ne 10) { ($summary.Trim() -split '\s+').Count | Should -BeLessOrEqual 70 }
            if ($Recovery) {
                $summary|Should -Match 'consider reassigning'
                ([regex]::Matches($summary,'phone number or calling service')).Count|Should -Be 1
                ([regex]::Matches($summary,'100\.00')).Count|Should -Be 1
                $p.Row.'Assessment Details'|Should -Match ([regex]::Escape($note))
                if ($kind -eq 'Trial') { $summary | Should -Match 'list-price.*future purchases' }
                if ($kind -eq 'Mixed') { $summary | Should -Match 'which seats are billed' }
                if ($kind -eq 'Paid') { $summary | Should -Not -Match 'trial' }
            } else {
                $summary|Should -Not -Match 'phone number or calling service|consider reassigning|future purchases'
            }
        }
    }
}
