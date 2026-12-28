BeforeAll {
    Import-Module "$PSScriptRoot/../modules/AssessmentText.psm1" -Force
    . "$PSScriptRoot/AssessmentPresentationFixtures.ps1"
    $current=' No PSTN or Direct Routing calls were recorded during the period checked, so before switching verify that no assigned telephone number or operational phone service depends on Teams.'
    $historic=' No PSTN or Direct Routing calls were recorded during the period checked. Before switching, verify that no assigned telephone number or operational phone service depends on Teams.'
    $quiet="No calls recorded $([char]0x2014) complete"
    function Show-Decision($data) {
        $data.Row.Assessment=($data.Recommendations.Text -join ' | ')
        $original=$data.Row.Assessment
        Add-LoaAssessmentPresentation @data | Should -Be Reviewed
        $data.Row.Assessment | Should -BeExactly $original
        $data.Row.'Assessment Summary'
    }
}
Describe 'Recovery choices in final customer copy' {
    It 'keeps a conditional license action for <_> in summary and cleaned evidence' -ForEach 'DISABLED_ACCOUNT','DORMANT_ADMIN' {
        $p=New-WordingExample @{Tags=@($_);Context=@{DaysSinceSignIn=670;EmailReceive=2;AdminRoles='Global Reader'};Facts=@{};Savings=48}
        $p.Recommendations[0].Text=if($_ -eq 'DORMANT_ADMIN'){
            'Admin account has not signed in interactively for 670 days. This represents both unused license spend (48/yr) and an opportunity to tighten access controls. Consider removing the admin role or reassigning the license.'
        }else{'Account sign-in is blocked, no litigation hold detected. Review whether the license can be removed to reduce costs. Evidence.'}
        $summary=Show-Decision $p
        $summary | Should -Match 'consider reassigning the license'
        $summary | Should -Match 'incoming mail|alerts'
        $p.Row.'Assessment Details' | Should -Match 'reassigning the license'
        if($_ -eq 'DORMANT_ADMIN'){
            $summary | Should -Match 'emergency access'
            $summary | Should -Match '670 days'
            $p.Row.'Assessment Details' | Should -Not -Match 'unused license spend'
        }
    }
    It 'preserves a booked disabled account estimate without inventing a retention decision in archived detail' {
        $raw='Sign-in is blocked. Review whether the license can be removed to reduce costs.'
        $p=New-WordingExample @{Tags=@('DISABLED_ACCOUNT');Context=@{};Facts=@{};Savings=48}
        $p.Recommendations[0].Text=$raw
        $summary=Show-Decision $p
        $summary|Should -Match '48\.00'
        $p.Row.'Assessment Details'=$raw
        Set-LoaReviewedEvidence $p.Row D90 @{}
        $p.Row.'Assessment Summary'|Should -BeExactly $summary
        $p.Row.'Assessment Details'|Should -Match 'Reassignment depends on continued access'
        $p.Row.'Assessment Details'|Should -Not -Match 'keep coverage|consider reassigning'
    }
    It 'keeps the existing Dynamics amount beside its qualifier and preserves notification delivery for <_>' -ForEach 'included in this figure because the account is dormant','that this audit counts in spend and does not assess, so it is not in this figure' {
        $p=New-WordingExample @{Tags=@('DORMANT_ADMIN');Context=@{EmailReceive=3};Facts=@{};Savings=48}
        $raw="Admin account has not signed in interactively for 670 days. This represents both unused license spend (€48.00/yr) and an opportunity to tighten access controls. The account also holds 1 Dynamics 365 license (€24.00/yr), $_. Consider removing the admin role or reassigning the license once this mailbox, which received mail in the reporting period, is confirmed not to be an alert or notification address."
        $p.Recommendations[0].Text=$raw
        $summary=Show-Decision $p
        $summary|Should -Match 'alerts'
        $detail=$p.Row.'Assessment Details'
        $detail|Should -Match '€48\.00/yr.*Dynamics 365.*€24\.00/yr.*this figure.*Preserve alert delivery'
        $detail|Should -Match 'The estimate for this finding is €48\.00/yr'
        $detail|Should -Not -Match 'comparison only|original figure'
        $detail|Should -Match ([regex]::Escape($_))
        $detail|Should -Not -Match 'unused license spend'
        $p.Row.'Assessment Details'=$raw
        Set-LoaReviewedEvidence $p.Row D90 @{}
        $p.Row.'Assessment Details'|Should -Match 'The original figure for this finding is €48\.00/yr.*Dynamics 365.*this figure.*Preserve alert delivery'
        $p.Row.'Assessment Details'|Should -Not -Match 'comparison only|estimate for this finding'
        $p.Row.'Assessment Details'|Should -Not -Match 'consider reassigning'
    }
    It 'keeps both role eligibility and the DLP condition under <_>' -ForEach 'blocked','unverified' {
        $p=New-WordingExample @{Tags=@('DORMANT_ADMIN','ADMIN_REVIEW');Context=@{EmailReceive=2;AdminRoles='Global Reader, Reports Reader (PIM-eligible)'};Facts=@{}}
        $r=$p.Recommendations[0]
        $r.Metadata.RemediationIneligible=$true
        if ($_ -eq 'blocked') { $r.Metadata.ExchangeDlpBlockedSkus=@('SPE_E3') }
        else { $r.Text='Verify the remaining Exchange DLP licence before considering removal.' }
        $summary=Show-Decision $p
        $summary|Should -Match 'Exchange data loss prevention'
        $summary|Should -Match '2 administrator roles.*PIM-eligible'
        $summary|Should -Match 'alerts'
        $summary|Should -Not -Match 'consider reassigning|including Global Reader'
    }
    It 'retains a comparison without quoting a saving after the telephony safeguard, including on an archive' {
        $p=New-WordingExample @{Tags=@('DORMANT_ADMIN');Context=@{};Facts=@{};Savings=0}
        $raw='Admin account has not signed in interactively for 670 days. This represents both unused license spend (€48.00/yr) and an opportunity to tighten access controls. The account also holds 1 Dynamics 365 license (€24.00/yr) that this audit counts in spend and does not assess, so it is not in this figure. Consider removing the admin role or reassigning the license. NOTE: this account holds a telephony license and call history is unavailable, so whether the line is in active use could not be checked. No saving is claimed until that is confirmed, and any amounts above are shown for comparison only -- review the account''s call history before acting.'
        $p.Recommendations[0].Text=$raw
        $summary=Show-Decision $p
        $summary|Should -Not -Match 'consider reassigning|48\.00'
        $current=$p.Row.'Assessment Details'
        $p.Row.'Assessment Details'=$raw
        Set-LoaReviewedEvidence $p.Row D90 @{}
        foreach ($text in $current,$p.Row.'Assessment Details') {
            $text|Should -Match 'comparison only.*48\.00/yr.*not in this figure.*No saving is claimed'
            $text|Should -Not -Match 'estimate for this finding|unused license spend'
        }
    }
    It 'keeps the mailbox question when the mailbox location is unknown' {
        $p=New-WordingExample @{Tags=@('GUEST_REVIEW');Context=@{MailboxType='';MailboxLocation='Unknown'};Facts=@{};Savings=48}
        $p.Recommendations[0].Tier=1
        Show-Decision $p | Should -Match 'guest sponsor.*mailbox.*Mailbox coverage is unverified'
    }
    It 'keeps the scope of access broader than the two named guest services at tier <_>' -ForEach 1,2 {
        $p=New-WordingExample @{Tags=@('GUEST_REVIEW');Context=@{MailboxLocation='Cloud';MailboxType='UserMailbox';MailboxSizeMB=0};Facts=@{};Savings=48}
        $p.Recommendations[0].Tier=$_
        $summary=Show-Decision $p
        if ($_ -eq 1) { $summary | Should -Match 'guest sponsor confirms required services can continue, including mailbox and Power Platform' }
        else { $summary | Should -Match 'guest sponsor can confirm ongoing access needs, including mailbox and Power Platform' }
        $summary | Should -Match 'The mailbox contains 0 MB'
    }
    It 'keeps an unknown guest mailbox unverified with an empty usage row and type <_>' -ForEach '','None' {
        $p=New-WordingExample @{Tags=@('GUEST_REVIEW');Context=@{MailboxLocation='Unknown';MailboxType=$_;MailboxSizeMB=0};Facts=@{}}
        $summary=Show-Decision $p
        $summary | Should -Match 'Mailbox coverage is unverified'
        $summary | Should -Not -Match 'contains 0 MB'
    }
    It 'keeps the guest mailbox unverified beside <_>' -ForEach 'FRONTLINE','FRONTLINE_DOWNGRADE' {
        $p=New-WordingExample @{Tags=@('GUEST_REVIEW',$_);Context=@{MailboxLocation='Unknown';MailboxType='';MailboxSizeMB=0};Facts=@{}}
        $summary=Show-Decision $p
        $summary | Should -Match 'Mailbox coverage is unverified'
        $summary | Should -Match 'depends on eligibility'
        $summary | Should -Not -Match 'contains 0 MB'
    }
    It 'avoids a cloud size claim for guest location <Location> with <Tag>' -ForEach @(
        @{Location='None';Tag='FRONTLINE'}
        @{Location='None';Tag='FRONTLINE_DOWNGRADE'}
        @{Location='OnPremises';Tag='FRONTLINE'}
        @{Location='OnPremises';Tag='FRONTLINE_DOWNGRADE'}
    ) {
        foreach ($size in 0,$null) {
            $p=New-WordingExample @{Tags=@('GUEST_REVIEW',$Tag);Context=@{MailboxLocation=$Location;MailboxType='';MailboxSizeMB=$size};Facts=@{}}
            $p.Recommendations[1].Metadata.Presentation=@{Target='Microsoft 365 F1'}
            $summary=Show-Decision $p
            $summary | Should -Match 'F1 provides no mailbox rights'
            $summary | Should -Not -Match 'The mailbox contains|Mailbox coverage is unverified|No Exchange Online mailbox was found'
        }
    }
    It 'keeps a zero-value tier one guest at sponsor review' {
        $p=New-WordingExample @{Tags=@('GUEST_REVIEW');Context=@{IsGuest=$true};Facts=@{};Savings=0}
        $p.Recommendations[0].Tier=1
        $summary=Show-Decision $p
        $summary | Should -Match 'guest sponsor can confirm ongoing access needs'
        $summary | Should -Not -Match 'Consider reassigning'
    }
    It 'reports a measured size exactly once alongside <Tag> at <Storage> MB' -ForEach @(
        @{Tag='FRONTLINE';Storage=3000}
        @{Tag='FRONTLINE_DOWNGRADE';Storage=3000}
        @{Tag='FRONTLINE_DOWNGRADE';Storage=100}
    ) {
        $p=New-WordingExample @{Tags=@('GUEST_REVIEW',$Tag);Context=@{MailboxLocation='Cloud';MailboxType='';MailboxSizeMB=12;ODStorageMB=$Storage};Facts=@{}}
        $summary=Show-Decision $p
        ([regex]::Matches($summary,'The mailbox contains 12 MB')).Count | Should -Be 1
        if ($Tag -eq 'FRONTLINE_DOWNGRADE' -and $Storage -gt 2048) { $summary | Should -Match 'exceeds the proposed 2 GB limit' }
        else { $summary | Should -Match 'depends on eligibility' }
    }
    It 'keeps the sponsor question relevant when there is no recorded mailbox' {
        $p=New-WordingExample @{Tags=@('GUEST_REVIEW');Context=@{MailboxType='';MailboxLocation='None'};Facts=@{};Savings=48}
        $p.Recommendations[0].Tier=1
        $summary=Show-Decision $p
        $summary|Should -Match 'guest sponsor.*Power Platform'
        $summary|Should -Not -Match 'mailbox'
    }
    It 'does not generalize a missing admin saving to the whole account or attach an independent saving to the role' {
        $p=New-WordingExample @{Tags=@('DORMANT_ADMIN','INACTIVE_ADDON');Context=@{IsLitigationHold=$true};Facts=@{INACTIVE_ADDON=@{Savings=48;Products='Visio Plan 2'}};Savings=48}
        $summary=Show-Decision $p
        $summary|Should -Not -Match 'No license saving|eventually be released|reassigning the license'
        $summary|Should -Match '48\.00'
        $summary|Should -Match 'hold'
    }
    It 'names the outstanding policy decision on provisional coverage' {
        $p=New-WordingExample @{Tags=@('CA_COMPLIANCE');Context=@{CaScopeEvidence=@{Source='Mapped';General=@{Note='Exclusion could not be verified.'}}};Facts=@{};Cost=76.92}
        $p.Recommendations[0].ComplianceCost=76.92
        $p.Recommendations[0].Text='Conditional Access may require Entra ID P1. Exclusion could not be verified. The estimated cost is provisional.'
        Show-Decision $p | Should -Match 'provisional.*policy owner.*protection'
    }
    It 'keeps both role and retention safeguards on <_> without offering release on a blocked route' -ForEach 'DISABLED_ACCOUNT','DORMANT_ADMIN' {
        $p=New-WordingExample @{Tags=@($_);Context=@{IsLitigationHold=$true};Facts=@{};Savings=48}
        $p.Recommendations[0].Text=if($_ -eq 'DORMANT_ADMIN'){
            'Admin account has not signed in interactively for 670 days. This represents both unused license spend (48/yr) and an opportunity to tighten access controls. Consider removing the admin role or reassigning the license.'
        }else{'Sign-in is blocked. Review whether the license can be removed to reduce costs.'}
        $raw=$p.Recommendations[0].Text
        $summary=Show-Decision $p
        $summary|Should -Match 'hold'
        $summary|Should -Not -Match 'consider reassigning'
        $p.Row.'Assessment Details'|Should -Not -Match 'consider reassigning|consider removing'
        $p.Row.'Assessment Details'=$raw
        Set-LoaReviewedEvidence $p.Row D90 @{}
        $p.Row.'Assessment Details'|Should -Not -Match 'consider reassigning|consider removing'
    }
    It 'retains a second DLP requirement alongside the <_> hold' -ForEach 'CalendarUnreadHeld','AdminEvidenceHeld' {
        $p=New-WordingExample @{Tags=@('NEVER_SIGNED_IN');Context=@{};Facts=@{}}
        $r=$p.Recommendations[0]
        $r.Metadata.RemediationIneligible=$true
        $r.Metadata[$_]=$true
        $r.Text='A service needs this account. Verify the remaining Exchange DLP licence before removing the license.'
        $summary=Show-Decision $p
        $summary|Should -Match 'calendar|administrator'
        $summary|Should -Match 'Exchange data loss prevention'
        $summary|Should -Not -Match 'consider reassigning'
    }
    It 'names the outstanding DLP dependency also for <_>' -ForEach 'DISABLED_ACCOUNT_REVIEW','DORMANT','NO_ACTIVITY','AUTOMATION_ACCOUNT','SHARED_MAILBOX' {
        $p=New-WordingExample @{Tags=@($_);Context=@{};Facts=@{}}
        $p.Recommendations[0].Metadata.RemediationIneligible=$true
        $p.Recommendations[0].Text='Incoming mail. Verify the remaining Exchange DLP licence before removing the license.'
        $summary=Show-Decision $p
        $summary|Should -Match 'Exchange data loss prevention'
        $summary|Should -Not -Match 'Check the conditions'
    }
    It 'keeps the existing DLP question on a measured, held mailbox with administrator duties' {
        $p=New-WordingExample @{Tags=@('NEVER_SIGNED_IN','ADMIN_REVIEW','PURVIEW_DLP_OVERLAP');Context=@{EmailReceive=1;IsAdmin=$true};Facts=@{}}
        $p.Recommendations[0].Metadata.RemediationIneligible=$true
        $p.Recommendations[0].Text='Incoming mail was recorded. Verify the remaining Exchange DLP licence before removing the license.'
        $summary=Show-Decision $p
        $summary|Should -Match 'Never Signed In finding.*Exchange data loss prevention'
        $summary|Should -Match 'alerts'
        $summary|Should -Not -Match 'Check the conditions|reassigning'
        $p.Row.'Assessment Details'|Should -Match 'Verify the remaining Exchange DLP licence'
    }
    It 'has one short desktop decision alongside a smaller suite, with the original warning still present' {
        $p=New-WordingExample @{Tags=@('SPO_PLAN_MISMATCH','E3_TO_E1','NEVER_ACTIVATED');Context=@{};Facts=@{}}
        $p.Recommendations[2].Text='No desktop activation. A remote session might still need the current license.'
        $summary=Show-Decision $p
        ($summary -split '\s+').Count | Should -BeLessOrEqual 70
        $summary|Should -Match 'remote'
        $summary|Should -Match 'unknown|unverified'
        $p.Row.'Assessment Details'|Should -Match 'remote session'
    }
    It 'separates planned onboarding from a cancelled start' {
        $p=New-WordingExample @{Tags=@('NEVER_SIGNED_IN');Context=@{};Facts=@{};Savings=28}
        Show-Decision $p | Should -Match 'onboarding.*consider reassigning'
        $p=New-WordingExample @{Tags=@('NEVER_SIGNED_IN');Context=@{EmailSend=6};Facts=@{}}
        $p.Recommendations[0].Metadata.RemediationIneligible=$true
        Show-Decision $p | Should -Not -Match 'reassigning'
    }
    It 'has an explicit decision on <Tag>' -ForEach @(
        @{Tag='STALE_SIGNIN';Pattern='retain.*access'}
        @{Tag='ONBOARDING_WATCH';Pattern='allow.*onboarding'}
        @{Tag='ADMIN_REVIEW';Pattern='emergency|alerts'}
        @{Tag='NEVER_ACTIVATED';Pattern='consider.*desktop'}
        @{Tag='PURVIEW_UNDERUTILIZED';Pattern='planned'}
        @{Tag='SHARED_MAILBOX';Pattern='consider.*reassign'}
        @{Tag='DORMANT';Pattern='consider reassigning'}
    ) {
        $p=New-WordingExample @{Tags=@($Tag);Context=@{EmailReceive=3};Facts=@{};Savings=10}
        Show-Decision $p | Should -Match $Pattern
    }
    It 'names the decision behind the <Tag> hold even without a separate blocker' -ForEach @(
        @{Tag='EXO_ONLY_DOWNGRADE';Pattern='OneDrive'}
        @{Tag='F3_TO_F1';Pattern='F3.*mailbox.*Virtual Desktop'}
    ) {
        $p=New-WordingExample @{Tags=@($Tag);Context=@{ODStorageMB=100};Facts=@{EXO_ONLY_DOWNGRADE=@{Target='EXCHANGESTANDARD'}}}
        $p.Recommendations[0].Metadata.RemediationIneligible=$true
        $summary=Show-Decision $p
        $summary|Should -Match $Pattern
        $summary|Should -Not -Match 'Check the conditions'
    }
}
Describe 'Phone dependency belongs only to its original recovery finding' {
    It 'checks complete evidence, the source occurrence and the exact boundary for <_>' -ForEach 'DISABLED_ACCOUNT','NEVER_SIGNED_IN','DORMANT','DORMANT_ADMIN' {
        $route=$_
        foreach($sample in 'current','historic','moved','missing','off','blocked','repeated','wrong','zero','contradiction','other','high','teams','held','flag','verify'){
            $p=New-WordingExample @{Tags=@($route,'ADMIN_REVIEW');Context=@{TelephoneActivityEvidence=$quiet};Facts=@{};Savings=100}
            $rec=$p.Recommendations[0]
            $rec.Savings=100
            $rec.Confidence='Review'
            $rec.Text="Evidence.$current IMPORTANT: condition."
            switch($sample){
                historic { $rec.Text="Evidence.$historic" }
                moved { $rec.Text="Evidence.$current Extra text." }
                missing { $p.Context.TelephoneActivityEvidence='' }
                off { $p.Row|Add-Member NoteProperty 'Disabled Plans' 'OTHER; MCOEV' }
                blocked { $rec.Metadata.TeamsPhoneBlockedSkus=@('SPE_E5') }
                repeated { $rec.Text="Evidence.$current$current" }
                wrong { $rec.Text="Evidence.$($current.Trim())" }
                high { $rec.Confidence='High' }
                teams { $p.Row|Add-Member NoteProperty 'Disabled Plans' 'TEAMS1' }
                held { $rec.Metadata.RemediationIneligible=$true }
                flag { $rec.Metadata.Presentation.PhoneBlocked=$true }
                verify { $rec.Metadata.Presentation.VerifyHold=$true }
                zero { $rec.Savings=0 }
                contradiction { $p.Row|Add-Member NoteProperty 'Telephone Activity Evidence' 'Calls recorded' }
                other { $p.Recommendations[1].Text=$rec.Text; $rec.Text='Different finding.' }
            }
            $summary=Show-Decision $p
            $expected=if($sample -in 'current','historic','verify'){1}else{0}
            ([regex]::Matches($summary,'phone number or calling service')).Count|Should -Be $expected -Because $sample
            $summary | Should -Not -Match 'active line|separate phone license'
            if($sample -eq 'verify'){
                $summary|Should -Match 'hold and retention'
                $summary|Should -Not -Match 'consider reassigning'
            }
            if($expected){([regex]::Matches($p.Row.'Assessment Details','No PSTN')).Count|Should -Be 1}
        }
    }
}
