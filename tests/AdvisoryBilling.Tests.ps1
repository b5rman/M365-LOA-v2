BeforeAll {
    Import-Module "$PSScriptRoot/../modules/AssessmentText.psm1" -Force
    . "$PSScriptRoot/AssessmentPresentationFixtures.ps1"
}

Describe 'Reviewed guest recommendations and billing evidence' {
    It 'keeps the allowance and qualifies only an attributable estimate for <Pool>' -ForEach @(
        @{ Pool='Trial'; Products='SPE_E3'; Kind='Trial'; Note='list-price value' }
        @{ Pool='Trial and free'; Products='SPE_E3; FREE'; Kind='Trial'; Note='list-price value' }
        @{ Pool='Mixed'; Products='SPE_E3'; Kind='Mixed'; Note='which seats are billed' }
        @{ Pool='Paid'; Products='SPE_E3'; Kind=$null; Note='' }
        @{ Pool='Unknown price'; Products='UNKNOWN'; Kind=$null; Note='' }
        @{ Pool='Unrelated trial'; Products='SPE_E3; POWER_BI_PRO'; Kind='Trial'; Note='' }
    ) {
        $p=New-WordingExample @{Tags=@('GUEST_REVIEW');Context=@{IsGuest=$true;AnnualCost=662.40;MailboxType='None'};Facts=@{};Savings=585.48}
        $p.Row | Add-Member -NotePropertyName 'Assigned Licenses' -NotePropertyValue $Products
        $raw='External/guest user holding a paid license (€55.20/mo, €662.40/yr). The estimate includes €6.41/mo for a possible Entra ID P1 replacement.'
        $p.Recommendations[0].Text=$raw
        $p.Row.Assessment=$raw
        Add-LoaAssessmentPresentation @p -Evidence @{TrialProducts=@{SPE_E3=$Kind;FREE='Free'}} | Should -BeExactly Reviewed
        $p.Row.Assessment | Should -BeExactly $raw
        $p.Row.'Assessment Summary' | Should -Not -Match 'current annual cost|paid license'
        $p.Row.'Assessment Summary' | Should -Match '585\.48'
        if ($Note) { $p.Row.'Assessment Summary' | Should -Match $Note }
        else { $p.Row.'Assessment Summary' | Should -Not -Match 'trial|billed' }
        $p.Row.'Assessment Details' | Should -Not -Match 'paid license'
        $p.Row.'Assessment Details' | Should -Match '€55\.20/mo, €662\.40/yr.*€6\.41/mo for a possible Entra ID P1 replacement'
    }

    It 'retains a zero guest route beside a separately priced Kiosk move without asserting billing' {
        $p=New-WordingExample @{Tags=@('EXO_KIOSK','GUEST_REVIEW');Context=@{IsGuest=$true};Facts=@{EXO_KIOSK=@{Savings=21.24}};Savings=21.24}
        $p.Recommendations[1].Text='External/guest user holding a paid license (€42.00/yr). Consider whether this guest still needs paid services.'
        $p.Row.Assessment=$p.Recommendations.Text -join ' | '
        Add-LoaAssessmentPresentation @p | Should -BeExactly Reviewed
        $p.Row.'Assessment Details' | Should -Not -Match 'paid license|paid services'
        $p.Row.'Assessment Details' | Should -Match '42\.00/yr'
        $p.Row.'Assessment Summary' | Should -Match '21\.24.*Kiosk'
        $p.Recommendations[1].Savings | Should -Be 0
    }

    It 'neutralises the alternate guest lead even with no estimate' {
        $p=New-WordingExample @{Tags=@('GUEST_REVIEW');Context=@{IsGuest=$true};Facts=@{};Savings=0}
        $p.Row.Assessment=$p.Recommendations[0].Text='This guest account costs €42.00/yr. No saving is put forward.'
        Add-LoaAssessmentPresentation @p | Should -BeExactly Reviewed
        $p.Row.'Assessment Details' | Should -Not -Match 'account costs'
        $p.Row.'Assessment Details' | Should -Match '42\.00/yr\. No saving is put forward\.'
        $p.Row.'Assessment Summary' | Should -Not -Match 'trial|reassign'
    }

    It 'does not reword another finding containing the same phrase' {
        $p=New-WordingExample @{Tags=@('MDO_COMPLIANCE');Context=@{};Facts=@{}}
        $p.Row.Assessment=$p.Recommendations[0].Text='This guest account costs €42.00/yr.'
        Add-LoaAssessmentPresentation @p | Should -BeExactly Reviewed
        $p.Row.'Assessment Details' | Should -BeExactly $p.Row.Assessment
    }
}

Describe 'Reviewed compliance recommendations' {
    It 'explains the licensing path before any exception for <Tag> at <Amount>' -ForEach @(
        @{Tag='CA_COMPLIANCE';Licensed=$true;Amount=76.92;Service='Entra ID P1'}
        @{Tag='CA_COMPLIANCE';Licensed=$false;Amount=0;Service='Entra ID P1'}
        @{Tag='RISK_CA_COMPLIANCE';Licensed=$true;Amount=109.68;Service='Entra ID P2'}
        @{Tag='CA_MDO_COMBINED';Licensed=$true;Amount=97.68;Service='Defender for Office 365 Plan 1'}
    ) {
        $context=@{IsLicensed=$Licensed;CaPolicies='A';RiskPolicies='A';MdoPolicyCoverage='B';MdoCoverageNonBuiltIn=$true}
        $p=New-WordingExample @{Tags=@($Tag);Context=$context;Facts=@{};Cost=$Amount}
        Add-LoaAssessmentPresentation @p | Should -BeExactly Reviewed
        $summary=$p.Row.'Assessment Summary'
        $summary | Should -Match $Service
        $summary | Should -Match 'Consider .*coverage.*protection'
        $p.Row.'Estimated Compliance Cost (EUR)' | Should -Be $Amount
        if (!$Licensed) {
            $summary | Should -Match 'unlicensed.*Consider .*coverage.*approved exception'
            $summary | Should -Not -Match 'annual coverage cost'
        }
    }

    It 'keeps protection in place without prescribing a direct assignment to a shared mailbox' {
        $context=@{IsLicensed=$false;IsSharedMailbox=$true;IsAccountEnabled=$false;MdoPolicyCoverage='B';MdoCoverageNonBuiltIn=$true}
        $p=New-WordingExample @{Tags=@('MDO_COMPLIANCE');Context=$context;Facts=@{}}
        $p.Row.Assessment=$p.Recommendations[0].Text='Review whether assigning MDO P1 or excluding this mailbox from policy scope is the appropriate action.'
        Add-LoaAssessmentPresentation @p | Should -BeExactly Reviewed
        $p.Row.'Assessment Summary' | Should -Match 'shared mailbox.*incoming mail.*Consider .*coverage'
        $p.Row.'Assessment Details' | Should -Not -Match 'assigning|excluding'
        $p.Row.'Assessment Details' | Should -Match 'protection'
    }
}

Describe 'Route-specific advice in Reviewed findings' {
    It 'offers conditional reassignment only on the priced guest removal route' {
        $p=New-WordingExample @{Tags=@('GUEST_REVIEW');Context=@{IsGuest=$true;AnnualCost=42};Facts=@{};Savings=42}
        $p.Recommendations[0].Tier=1
        (New-LoaAssessmentPresentation @p).Summary | Should -Match 'Consider reassigning the license if the guest sponsor'
        $p.Recommendations[0].Tier=2
        (New-LoaAssessmentPresentation @p).Summary | Should -Not -Match 'Consider reassigning'
    }

    It 'does not describe the other licenses as billed on a guest room route' {
        $p=New-WordingExample @{Tags=@('GUEST_ROOM_REVIEW');Context=@{IsGuest=$true};Facts=@{}}
        $p.Row.Assessment=$p.Recommendations[0].Text='Other paid licenses on the account are assessed on their own evidence in the room assessment.'
        $copy=New-LoaAssessmentPresentation @p
        $copy.Status | Should -BeExactly Reviewed
        $copy.Details | Should -BeExactly 'Other licenses on the account are assessed on their own evidence in the room assessment.'
    }

    It 'retains the real unlicensed CA enforcement decision for enabled=<_>' -ForEach @($true,$false) {
        Import-Module "$PSScriptRoot/../modules/Helpers.psm1" -DisableNameChecking
        $catalog=Initialize-SkuData -ScriptRoot "$PSScriptRoot/.."
        $enabled=$_
        $p=New-WordingExample @{Tags=@('CA_COMPLIANCE');Context=@{IsLicensed=$false;IsAccountEnabled=$enabled;CaPolicies='A';SkuList=@()};Facts=@{}}
        $p.Context.EffectiveSkuSet=[Collections.Generic.HashSet[string]]::new()
        $def=& "$PSScriptRoot/../scenarios/110-ComplianceGaps.ps1"
        $cards=@(& $def.Evaluate $p.Context @{} @{SkuData=$catalog;IncludeAssessmentText=$true;UserDisabledPlansMap=@{}} | Where-Object { $_ })
        if (!$enabled) {
            # 110 suppresses new disabled CA-only rows. Exercise its older
            # wording separately as an archived presentation input.
            $cards.Count|Should -Be 0
            $cards=$p.Recommendations
            $cards[0].Text='Sign-in is blocked, so the Conditional Access policies are not enforced while this account stays disabled. Purchasing Entra ID P1 for a disabled, license-less account is rarely realistic -- review the CA policy scope.'
        }
        $cards.Count|Should -Be 1
        $cards[0].Tag|Should -Be CA_COMPLIANCE
        $cards[0].ComplianceCost|Should -Be 0
        $p.Recommendations=$cards
        $p.Row.Assessment=$cards[0].Text
        Add-LoaAssessmentPresentation @p|Should -Be Reviewed
        if ($enabled) {
            $p.Row.'Assessment Details'|Should -Match 'policies still apply'
        } else {
            $p.Row.'Assessment Details' | Should -Match 'not enforced.*policy scope'
            $p.Row.'Assessment Summary' | Should -Match 'blocked.*policy scope'
            $p.Row.'Assessment Details' | Should -Not -Match 'provide Entra|purchas|adding'
        }
    }
    It 'does not generalize non-enforcement to a risk policy or a licensed account' -ForEach 'CA_COMPLIANCE','RISK_CA_COMPLIANCE' {
        $p=New-WordingExample @{Tags=@($_);Context=@{CaPolicies='A';RiskPolicies='A';IsAccountEnabled=$false;IsLicensed=($_ -eq 'CA_COMPLIANCE')};Facts=@{}}
        (New-LoaAssessmentPresentation @p).Summary|Should -Not -Match 'before restoring access'
    }
    It 'keeps a held guest assignment conditional even with an estimate' -ForEach 'hold','unverified','ineligible' {
        $p=New-WordingExample @{Tags=@('GUEST_REVIEW');Context=@{IsGuest=$true;IsLitigationHold=($_ -eq 'hold')};Facts=@{GUEST_REVIEW=@{VerifyHold=($_ -eq 'unverified')}};Savings=12}
        $p.Recommendations[0].Tier=1
        $p.Recommendations[0].Metadata.RemediationIneligible=($_ -eq 'ineligible')
        $copy=New-LoaAssessmentPresentation @p
        $copy.Status | Should -BeExactly 'Reviewed'
        $copy.Summary | Should -Not -Match 'consider reassigning'
    }
    It 'preserves scope uncertainty and offers coverage without recommending exclusion' {
        $note='The audit could not confirm whether this account is excluded through its role.'
        $context=@{IsLicensed=$false;CaScopeEvidence=@{Source='Mapped';General=@{Note=$note}}}
        $p=New-WordingExample @{Tags=@('CA_COMPLIANCE');Context=$context;Facts=@{}}
        $p.Row.Assessment=$p.Recommendations[0].Text="Conditional Access may require Entra ID P1. $note This account is unlicensed. If the policy applies, consider whether licensing the account or excluding it from policy scope is appropriate."
        $copy=New-LoaAssessmentPresentation @p
        foreach ($text in $copy.Summary,$copy.Details) {
            $text | Should -Match 'may require Entra ID P1.*could not confirm.*unlicensed.*If the policy applies.*preserving protection'
            $text | Should -Not -Match 'excluding it'
        }
    }

    It 'keeps the decision in an archived compliance finding on the same footing as a fresh one' {
        $p=New-WordingExample @{Tags=@('CA_COMPLIANCE');Context=@{CaPolicies='A'};Facts=@{}}
        foreach($raw in @(
            'Review whether assigning Entra ID P1 or excluding this user from the CA policies is the appropriate action.'
            'The policies still apply to the account technically; however, purchasing Entra ID P1 for a license-less account is rarely realistic -- review whether excluding it from policy scope or licensing it is the appropriate action.'
        )){
            $p.Row.Assessment=$p.Recommendations[0].Text=$raw
            $fresh=New-LoaAssessmentPresentation @p
            $archive=[pscustomobject]@{'All Tags'='CA_COMPLIANCE';'Assessment Summary'='Archived.';'Assessment Details'=$raw}
            Set-LoaReviewedEvidence $archive D90 @{}
            $archive.'Assessment Details'|Should -BeExactly $fresh.Details
            $archive.'Assessment Details'|Should -Not -Match 'excluding this|approved policy exception'
        }
    }
    It 'keeps a historical exclusion question conditional without changing a support finding' {
        $raw='The policies still apply to the account technically; however, purchasing Entra ID P1 for a license-less account is rarely realistic -- review whether the account can be excluded.'
        $row=[pscustomobject]@{'All Tags'='CA_COMPLIANCE; ADMIN_REVIEW';'Assessment Summary'='Original.';'Assessment Details'="$raw | Access still matters."}
        Set-LoaReviewedEvidence $row D90 @{}
        $first=$row.'Assessment Details'
        $first|Should -Match 'still apply.*Consider licensing.*approved exception.*protection\. \| Access still matters\.$'
        $first|Should -Not -Match 'rarely realistic|can be excluded'
        Set-LoaReviewedEvidence $row D90 @{}
        $row.'Assessment Details'|Should -BeExactly $first
        $row.'Assessment Summary'|Should -BeExactly 'Original.'
    }
    It 'keeps a confirmed exclusion distinct from a missing license on a policy with an incomplete list' {
        $note='The account is excluded from a policy whose group list was incomplete.'
        $view=@{Source='Mapped';General=@{Note=$note;State='NotCovered';RetainedExclusion=$true}}
        $p=New-WordingExample @{Tags=@('CA_COMPLIANCE');Context=@{CaScopeEvidence=$view};Facts=@{};Cost=76.92}
        $p.Recommendations[0].ComplianceCost=76.92
        $p.Row.Assessment=$p.Recommendations[0].Text="Conditional Access may require Entra ID P1. $note The assessment retains a provisional compliance cost."
        $copy=New-LoaAssessmentPresentation @p
        $copy.Summary | Should -Match 'is excluded.*provisional.*76\.92'
        $copy.Summary | Should -Not -Match 'adding|confirm scope|without detected'
    }
    It 'keeps active devices protected on both fresh and archived copies of a potential removal' {
        $p=New-WordingExample @{Tags=@('INTUNE_ENROLLMENT_GAP');Context=@{};Facts=@{}}
        $raw='One enrolled device. This account is also flagged for license removal elsewhere in this assessment, so no compliance cost is booked here -- if the license is reclaimed, removing the enrollment is more realistic than purchasing an Intune entitlement for an unlicensed account.'
        $p.Row.Assessment=$p.Recommendations[0].Text=$raw
        $copy=New-LoaAssessmentPresentation @p
        $archive=[pscustomobject]@{'All Tags'='INTUNE_ENROLLMENT_GAP';'Assessment Summary'='Archived.';'Assessment Details'=$raw}
        Set-LoaReviewedEvidence $archive D90 @{}
        $copy.Details | Should -BeExactly $archive.'Assessment Details'
        $copy.Details | Should -Match 'no compliance cost.*active devices'
        $copy.Details | Should -Not -Match 'more realistic'
    }
    It 'keeps the coverage cost excluded on removal for <_> without recommending removal from a policy' -ForEach 'CA_COMPLIANCE','PIM_COMPLIANCE' {
        $p=New-WordingExample @{Tags=@($_);Context=@{CaPolicies='A'};Facts=@{$_=@{ExcludedCost=76.92}}}
        $p.Row.Assessment=$p.Recommendations[0].Text='This account is also flagged for license removal elsewhere in this assessment, so no compliance cost is booked here -- if the license is reclaimed, removing the account from the policy or role assignment that creates this requirement is more realistic than purchasing the entitlement for it.'
        $copy=New-LoaAssessmentPresentation @p
        $copy.Summary | Should -Match '76\.92.*excluded'
        $copy.Details | Should -Match 'no compliance cost is included'
        $copy.Details | Should -Not -Match 'removing the account from the policy|already includes license removal'
    }
}
