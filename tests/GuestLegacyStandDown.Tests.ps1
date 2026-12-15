# GuestLegacyStandDown.Tests.ps1 -- 130-LegacyServiceAccount stands down beside a booked guest review
# (2026-10-04, the third known limit of the v0.9.230 release).
#
# On a licensed guest whose only mail client is POP3, IMAP or SMTP, 125-GuestReview books replacing
# the whole stack with the Exchange plan the mailbox needs, and 130 proposes the same move. Both
# booked at Tier 2, so the row summed them: 288.96 + 288.96 capped at a 330.96 licence whose
# replacement saves 288.96 once. 130 now books nothing beside a booked guest review, stays on the
# row for the legacy-protocol exposure only it states, and says why in the same voice its other
# zero forks use. 135 keeps keying its POP3 caveat and its remainder on 130 having fired, so a
# forwarding guest's row still comes to the Mail Contact route once.
#
# Grid seats are built the way tools/SeatSweep.Worker.ps1 builds them, from tools/SeatSweep.Grid.psd1,
# and run through every scenario and Build-UserRow. Every fixture is synthetic (contoso.com).
using module ..\modules\Classes.psm1

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
    $script:glSkuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
    $script:glGrid = Import-PowerShellDataFile -Path "$PSScriptRoot\..\tools\SeatSweep.Grid.psd1" -SkipLimitCheck
    $script:glScenarios = @(Import-Scenarios -Path "$PSScriptRoot\..\scenarios")
    $script:gl130 = @($script:glScenarios | Where-Object { $_.Tag -eq 'LEGACY_SERVICE' })[0]

    # The euro figure as the cards print it, with the invariant culture on every host.
    function script:Get-GlEur([decimal]$Value) { return "$([char]0x20AC)$($Value.ToString('N2', [cultureinfo]::InvariantCulture))" }
    # The three sentences this change adds, with the figure where they quote one.
    function script:Get-GlVoice([string]$Plan, [decimal]$Value) {
        return "Moving to Exchange $Plan would otherwise save about $(Get-GlEur $Value)/yr -- shown for comparison only and not booked here: a separate guest account review already puts this account's licenses forward."
    }
    $script:glFact = "A separate guest account review already puts this account's licenses forward, so the two are alternatives rather than additions."
    $script:glGuestPhrase = 'separate guest account review'

    # A seat of the grid: the Base, the shape's traits, the stack, its prices, EffectiveSkuSet and
    # Capabilities as the worker derives them, on the Enterprise family without PSTN data. None of the
    # shapes used here switches a plan off, so no per-licence map entry is needed (the empty map is
    # what the audit hands a user with nothing off).
    function script:New-GlSeat {
        param([string]$Shape, [string[]]$Skus)
        if (-not $script:glGrid.Shapes.ContainsKey($Shape)) { throw "no grid shape '$Shape'" }
        $ctx = [UserContext]::new()
        foreach ($k in $script:glGrid.Base.Keys) { $ctx.$k = $script:glGrid.Base[$k] }
        foreach ($tn in @($script:glGrid.Shapes[$Shape])) {
            $bag = $script:glGrid.Traits[$tn]
            foreach ($k in $bag.Keys) {
                if ($k.StartsWith('_')) { throw "the harness does not model $k ($tn)" }
                $ctx.$k = $bag[$k]
            }
        }
        $ctx.SkuList = [string[]]$Skus
        $ctx.HasCpcEnterprise = @($Skus | Where-Object { Test-CpcEnterpriseSku $_ }).Count -gt 0
        $monthly = [decimal]0
        foreach ($s in $Skus) { $monthly += (ConvertTo-StableDecimal (Get-SkuMonthlyPrice $s)) }
        $ctx.MonthlyCost = [math]::Round($monthly, 2); $ctx.AnnualCost = [math]::Round($monthly * 12, 2)
        $ctx.LicenseFriendly = ($Skus -join '+')
        $ctx.EffectiveSkuSet = Get-LoaEffectiveSkuSet -SkuList $Skus -SuiteIncludes $script:glSkuData.SuiteIncludes -DisabledPlans $null
        $ctx.Capabilities = Merge-UserCapabilities -SkuList $ctx.SkuList
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $tenant = @{}
        foreach ($k in $script:glGrid.Tenant.Keys) {
            $v = $script:glGrid.Tenant[$k]
            if ($v -is [System.Collections.IDictionary]) { $v = $v.Clone() } elseif ($v -is [array]) { $v = @($v) }
            $tenant[$k] = $v
        }
        $tenant.SkuData = $script:glSkuData; $tenant.TenantFamily = 'Enterprise'
        $tenant.Lookups = @{ Activations = @{} }; $tenant.UserLicenseOffTokensMap = @{}
        # Audit finding 37: the test tenant read every DLP policy and found none, so no Exchange DLP right is at stake.
        $tenant.ComplianceData = @{ Loaded = $true; RetentionPoliciesLoaded = $false; SensitivityLabelsLoaded = $false; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @(); DlpUserScope = @{}; DlpSenderGroups = @{} }
        return @{ Ctx = $ctx; Tenant = $tenant }
    }
    # Every scenario on the seat, and the row Build-UserRow books from what they return.
    function script:Invoke-GlSeat {
        param([string]$Shape, [string[]]$Skus)
        $s = New-GlSeat -Shape $Shape -Skus $Skus
        $recs = @(Invoke-Scenarios -Scenarios $script:glScenarios -Context $s.Ctx -TenantContext $s.Tenant)
        $row = Build-UserRow -Context $s.Ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs)
        return @{ Recs = $recs; Row = $row; Annual = (ConvertTo-StableDecimal $s.Ctx.AnnualCost) }
    }
    function script:Get-GlRecs { param($Recs, [string]$Tag) return @($Recs | Where-Object { $_.Tag -eq $Tag }) }
    function script:Get-GlRowSavings { param($Row) return (ConvertTo-StableDecimal $Row.'Estimated Annual Savings (EUR)') }
    # 130 alone on a grid seat, with the earlier cards the caller hands it.
    function script:Invoke-Gl130 {
        param([string]$Shape, [string[]]$Skus, [hashtable]$Prior = @{})
        $s = New-GlSeat -Shape $Shape -Skus $Skus
        return @(& $script:gl130.Evaluate $s.Ctx $Prior $s.Tenant | Where-Object { $_ })
    }
    function script:New-GlPrior {
        param([string]$Tag, [decimal]$Savings, [int]$Tier = 2, [string[]]$Flagged, [hashtable]$Meta = @{})
        $r = [Recommendation]::new()
        $r.Tag = $Tag; $r.Savings = $Savings; $r.Tier = $Tier; $r.Confidence = 'Review'; $r.Priority = 125
        $r.Text = 'Synthetic earlier card.'
        foreach ($k in $Meta.Keys) { $r.Metadata[$k] = $Meta[$k] }
        if ($Flagged) { $r.Metadata['FlaggedSkus'] = [string[]]$Flagged }
        return $r
    }
}

Describe '130 beside a booked guest review -- grid seats through every scenario (the third known limit of the last release)' {
    It 'a licensed guest on POP3 books its replacement ONCE: the guest review keeps its figure and 130 books nothing' {
        $r = Invoke-GlSeat -Shape 'gLegacy' -Skus @('ENTERPRISEPACK')
        $guest = @(Get-GlRecs $r.Recs 'GUEST_REVIEW')
        $legacy = @(Get-GlRecs $r.Recs 'LEGACY_SERVICE')
        $guest.Count | Should -Be 1
        $guest[0].Savings | Should -Be (288.96d)
        $guest[0].Tier | Should -Be 2 -Because 'the increment arm is the unstamped one the claim netting cannot see'
        $legacy.Count | Should -Be 1 -Because 'the card stays on the row; only its money stands down'
        $legacy[0].Savings | Should -Be ([decimal]0)
        $legacy[0].Confidence | Should -Be 'Review'
        (Get-GlRowSavings $r.Row) | Should -Be (288.96d) -Because 'the row counted 288.96 twice, capped at the 330.96 licence, before the stand-down'
        [string]$r.Row.'Savings Breakdown' | Should -Be 'GUEST_REVIEW=288.96'
    }

    It 'the legacy card keeps the protocol exposure and quotes its own figure for comparison only, naming the guest review as the reason' {
        $r = Invoke-GlSeat -Shape 'gLegacy' -Skus @('ENTERPRISEPACK')
        $text = [string](Get-GlRecs $r.Recs 'LEGACY_SERVICE')[0].Text
        $text | Should -BeLike "*$(Get-GlVoice -Plan 'Plan 1' -Value 288.96)*"
        $text | Should -BeLike '*verify this client authenticates via OAuth*'
        $text | Should -Not -BeLike '*Potential savings:*' -Because 'a card that books 0 must never speak in the booking voice'
        $text | Should -Not -BeLike "*$($script:glFact)*" -Because 'the voice already gives the reason; a second sentence would give it twice'
    }

    It 'the Plan 2 reroute carries the same voice, and the row keeps the guest review''s own route' {
        $r = Invoke-GlSeat -Shape 'gLegacyHold' -Skus @('ENTERPRISEPACK')
        $legacy = @(Get-GlRecs $r.Recs 'LEGACY_SERVICE')[0]
        $legacy.Savings | Should -Be ([decimal]0)
        [string]$legacy.Text | Should -BeLike "*$(Get-GlVoice -Plan 'Plan 2' -Value 248.16)*"
        @(Get-GlRecs $r.Recs 'GUEST_REVIEW')[0].Savings | Should -Be (257.76d)
        (Get-GlRowSavings $r.Row) | Should -Be (257.76d)
    }

    It 'an arm that quotes no figure of its own gets the guest review as a FACT, never as a second cause' {
        # An archive of unmeasured size: 130's hedge arm keeps the stack pending verification and
        # books 0 for that reason; the guest review is added as what it is, a fact.
        $r = Invoke-GlSeat -Shape 'gLegacyArchive' -Skus @('ENTERPRISEPACK')
        $legacy = @(Get-GlRecs $r.Recs 'LEGACY_SERVICE')[0]
        $legacy.Savings | Should -Be ([decimal]0)
        [string]$legacy.Text | Should -BeLike '*The active archive size was not measured*'
        [string]$legacy.Text | Should -BeLike "*$($script:glFact)*"
        [string]$legacy.Text | Should -Not -BeLike '*not booked here: a separate guest account review*'
    }

    It 'beside the activity contradiction the contradiction keeps the cause and the guest review is a fact' {
        $r = Invoke-GlSeat -Shape 'gLegacyWeb' -Skus @('EXCHANGESTANDARD', 'EXCHANGEARCHIVE_ADDON')
        $text = [string](Get-GlRecs $r.Recs 'LEGACY_SERVICE')[0].Text
        $text | Should -BeLike '*not booked here: the non-email activity named below contradicts the Exchange-only premise.*'
        $text | Should -BeLike "*$($script:glFact)*"
        $text | Should -Not -BeLike '*not booked here: a separate guest account review*'
    }

    It 'beside 120''s right-sizing the comparison figure keeps 120''s part, and the right-sizing sentence says exactly that' {
        $r = Invoke-GlSeat -Shape 'gLegacy' -Skus @('EXCHANGEENTERPRISE', 'EXCHANGEARCHIVE')
        $text = [string](Get-GlRecs $r.Recs 'LEGACY_SERVICE')[0].Text
        # 114.00 - Exchange Online (Plan 1) 42.00 = 72.00, of which 120's Plan 2 -> Plan 1 move is 40.80.
        $text | Should -BeLike "*$(Get-GlVoice -Plan 'Plan 1' -Value 72.00)*"
        $text | Should -BeLike "*A separate Exchange right-sizing assessment also carries this license's move to Exchange Online Plan 1, so part of the comparison figure above is already claimed there.*"
        $text | Should -Not -BeLike '*the two describe one change*' -Because 'that sentence gives a cause for the zero, and the guest review is the cause here'
        $text | Should -Not -BeLike '*so that move is not counted twice*'
        @(Get-GlRecs $r.Recs 'EXO_RIGHTSIZE')[0].Savings | Should -Be (40.8d)
        (Get-GlRowSavings $r.Row) | Should -Be ([decimal]72.00) -Because '120 (40.80) and the guest review (31.20) are the replacement route once; 130 added 31.20 more before'
    }

    It '135 books what the guest review leaves of the licence, keeping its POP3 caveat, so a forward comes to the licence cost once' {
        $r = Invoke-GlSeat -Shape 'gLegacyFwdInbound' -Skus @('ENTERPRISEPACK')
        $fwd = @(Get-GlRecs $r.Recs 'FORWARDING_MAILBOX')
        $fwd.Count | Should -Be 1
        $fwd[0].Savings | Should -Be ([decimal]42.00)
        $fwd[0].Confidence | Should -Be 'Review'
        $text = [string]$fwd[0].Text
        $text | Should -BeLike "*The two routes add up: the assessments before this one already count $(Get-GlEur 288.96)/yr of the licence cost, and the conversion would also free the rest, so only that part ($(Get-GlEur 42.00)/yr of $(Get-GlEur 330.96)/yr) is counted here.*"
        $text | Should -BeLike '*A separate assessment found it in use through POP3, IMAP or SMTP, which needs a licensed account to sign in.*' -Because '135 keys the caveat on 130 having FIRED, which it still does'
        $text | Should -Not -BeLike '*puts forward a single Exchange Online plan instead*' -Because '130 no longer books its replacement here'
        (Get-GlRowSavings $r.Row) | Should -Be $r.Annual -Because 'the Mail Contact route frees the whole licence, once'
        [string]$r.Row.'Savings Breakdown' | Should -Be 'GUEST_REVIEW=288.96;FORWARDING_MAILBOX=42.00' -Because 'the parts now add up to the row instead of over-running it'
    }

    It 'the smaller of two: where the guest review prices the replacement more cautiously, the row keeps the guest review''s figure' {
        # The guest review prices Exchange Online (Plan 2) beside the archiving add-on on a stack whose
        # mailbox tier it cannot place; 130 prices Plan 1. The row follows the guest review, as every
        # later card that stands down beside it does -- disclosed, not hidden.
        $r = Invoke-GlSeat -Shape 'gLegacy' -Skus @('MEETING_ROOM', 'EXCHANGEARCHIVE_ADDON')
        @(Get-GlRecs $r.Recs 'GUEST_REVIEW')[0].Savings | Should -Be (290.4d)
        $legacy = @(Get-GlRecs $r.Recs 'LEGACY_SERVICE')[0]
        $legacy.Savings | Should -Be ([decimal]0)
        [string]$legacy.Text | Should -BeLike "*$(Get-GlVoice -Plan 'Plan 1' -Value 331.20)*"
        (Get-GlRowSavings $r.Row) | Should -Be (290.4d)
    }
}

Describe '130''s guest-review reading -- the real Evaluate with hand-built earlier cards' {
    It 'with no earlier card the legacy card books its own figure, as before' {
        $recs = Invoke-Gl130 -Shape 'gLegacy' -Skus @('ENTERPRISEPACK')
        $recs.Count | Should -Be 1
        $recs[0].Savings | Should -Be (288.96d)
        [string]$recs[0].Text | Should -BeLike "*Potential savings: $(Get-GlEur 288.96)/yr.*"
        [string]$recs[0].Text | Should -Not -BeLike "*$($script:glGuestPhrase)*"
    }

    It 'a guest review that books nothing claims nothing: the legacy card books its own figure' {
        $prior = @{ 'GUEST_REVIEW' = @(New-GlPrior -Tag 'GUEST_REVIEW' -Savings 0) }
        $recs = Invoke-Gl130 -Shape 'gLegacy' -Skus @('ENTERPRISEPACK') -Prior $prior
        $recs[0].Savings | Should -Be (288.96d)
        $recs[0].Confidence | Should -Be 'Medium'
        [string]$recs[0].Text | Should -Not -BeLike "*$($script:glGuestPhrase)*"
    }

    It 'an UNSTAMPED booked guest review stands the money down, whatever its size' {
        $prior = @{ 'GUEST_REVIEW' = @(New-GlPrior -Tag 'GUEST_REVIEW' -Savings 1.00) }
        $recs = Invoke-Gl130 -Shape 'gLegacy' -Skus @('ENTERPRISEPACK') -Prior $prior
        $recs[0].Savings | Should -Be ([decimal]0)
        $recs[0].Confidence | Should -Be 'Review'
        [string]$recs[0].Text | Should -BeLike "*$(Get-GlVoice -Plan 'Plan 1' -Value 288.96)*"
        $recs[0].Metadata.ContainsKey('WholeStackRemovedSkus') | Should -BeFalse -Because 'a card that books nothing claims no licence for the later cards'
    }

    It 'a STAMPED guest review is the claim netting''s, not the stand-down''s: the claim sentence explains and no guest sentence renders' {
        # 125's Tier-1 arms stamp the paid stack, so 130's claim reading already takes those licences
        # out of its figure and says so; reading the same card a second time would explain one zero twice.
        $prior = @{ 'GUEST_REVIEW' = @(New-GlPrior -Tag 'GUEST_REVIEW' -Savings 330.96 -Tier 1 -Flagged @('ENTERPRISEPACK')) }
        $recs = Invoke-Gl130 -Shape 'gLegacy' -Skus @('ENTERPRISEPACK') -Prior $prior
        $recs[0].Savings | Should -Be ([decimal]0)
        [string]$recs[0].Text | Should -BeLike '*is already put forward by a separate assessment and covers the whole difference, so no savings are counted here.*'
        [string]$recs[0].Text | Should -Not -BeLike "*$($script:glGuestPhrase)*"
    }

    It 'beside 120 keeping the archiving add-on, the guest review gives the reason and the add-on note stays a fact' {
        # 120's RetainedEoa route (Plan 1 beside the held add-on) diverges from 130's whole-stack route.
        # Without the guest review that tail would say "so no additional savings are booked here"; with
        # it, the voice above already names the reason, so the tail must take its short factual form.
        $prior = @{
            'EXO_RIGHTSIZE' = @(New-GlPrior -Tag 'EXO_RIGHTSIZE' -Savings 9.60 -Flagged @('EXCHANGEENTERPRISE') -Meta @{
                ArchiveCapacityBasis = 'RetainedEoa'; ExchangeTargetSkus = [string[]]@('EXCHANGESTANDARD', 'EXCHANGEARCHIVE_ADDON') })
            'GUEST_REVIEW'  = @(New-GlPrior -Tag 'GUEST_REVIEW' -Savings 5.00)
        }
        $recs = Invoke-Gl130 -Shape 'gLegacy' -Skus @('EXCHANGEENTERPRISE', 'EXCHANGEARCHIVE_ADDON') -Prior $prior
        $recs[0].Savings | Should -Be ([decimal]0)
        $text = [string]$recs[0].Text
        $text | Should -BeLike '*not booked here: a separate guest account review already puts this account''s licenses forward.*'
        $text | Should -BeLike '*A separate assessment on this account already proposes Exchange Plan 1 while keeping the Exchange Online Archiving add-on.*'
        $text | Should -Not -BeLike '*so no additional savings are booked here*'
    }

    It 'CONTROL (the divergence): without a guest review the same 120 divergence keeps its cause sentence' {
        $prior = @{
            'EXO_RIGHTSIZE' = @(New-GlPrior -Tag 'EXO_RIGHTSIZE' -Savings 9.60 -Flagged @('EXCHANGEENTERPRISE') -Meta @{
                ArchiveCapacityBasis = 'RetainedEoa'; ExchangeTargetSkus = [string[]]@('EXCHANGESTANDARD', 'EXCHANGEARCHIVE_ADDON') })
        }
        $recs = Invoke-Gl130 -Shape 'gLegacy' -Skus @('EXCHANGEENTERPRISE', 'EXCHANGEARCHIVE_ADDON') -Prior $prior
        $recs[0].Savings | Should -Be ([decimal]0)
        [string]$recs[0].Text | Should -BeLike '*so no additional savings are booked here*'
        [string]$recs[0].Text | Should -Not -BeLike "*$($script:glGuestPhrase)*"
    }
}

# 130's stand-down RELEASED two cards that stood down beside its booked replacement: 195's
# consolidations and 140's Defender consolidation (the PR #255 rule: a stand-down releases every
# consumer of the withdrawn claim). Both booked beside a booked guest review on guest seats WITHOUT a
# legacy protocol already (the v0.9.230 release sweep: 280 and 228 seats), so the fix is the guest
# review's own stand-down, on every guest seat; and 140's retained-licence note, which 130's booked
# replacement used to carry on these seats, now reads the guest review too.
Describe 'The cards 130 released on guest seats stand down beside the booked guest review' {
    It '195: <Tag> books nothing beside a booked guest review, with or without POP3 (<Shape> / <Stack>)' -ForEach @(
        @{ Tag = 'BIZ_PREMIUM_INVERSION'; Shape = 'gLegacy'; Stack = @('O365_BUSINESS_PREMIUM', 'AAD_PREMIUM', 'INTUNE_A'); Guest = 270.60 }
        @{ Tag = 'BIZ_PREMIUM_INVERSION'; Shape = 'gActive'; Stack = @('O365_BUSINESS_PREMIUM', 'AAD_PREMIUM', 'INTUNE_A'); Guest = 270.60 }
        @{ Tag = 'FRANKENSTEIN_BUNDLE';   Shape = 'gLegacy'; Stack = @('O365_BUSINESS_ESSENTIALS', 'O365_BUSINESS'); Guest = 173.04 }
        @{ Tag = 'FRANKENSTEIN_BUNDLE';   Shape = 'gActive'; Stack = @('O365_BUSINESS_ESSENTIALS', 'O365_BUSINESS'); Guest = 173.04 }
    ) {
        $r = Invoke-GlSeat -Shape $Shape -Skus $Stack
        @(Get-GlRecs $r.Recs 'GUEST_REVIEW')[0].Savings | Should -Be ((ConvertTo-StableDecimal $Guest))
        @(Get-GlRecs $r.Recs $Tag).Count | Should -Be 0
        (Get-GlRowSavings $r.Row) | Should -Be ((ConvertTo-StableDecimal $Guest)) -Because 'the guest review''s route, once'
    }

    It '140: the Defender consolidation books nothing beside a booked guest review, with or without POP3 (<Shape>)' -ForEach @(
        @{ Shape = 'gLegacy' }
        @{ Shape = 'gActive' }
    ) {
        $r = Invoke-GlSeat -Shape $Shape -Skus @('SPE_E3', 'MDATP_XPLAT', 'THREAT_INTELLIGENCE', 'ATA', 'ADALLOM_STANDALONE')
        @(Get-GlRecs $r.Recs 'GUEST_REVIEW')[0].Savings | Should -Be (631.44d)
        @(Get-GlRecs $r.Recs 'DEFENDER_REVIEW' | Where-Object { $_.Savings -gt 0 }).Count | Should -Be 0
        (Get-GlRowSavings $r.Row) | Should -Be (631.44d)
    }

    It '140: the security-gap card keeps saying its options apply only if the licence is retained, beside a booked guest review (<Shape>)' -ForEach @(
        @{ Shape = 'gLegacy' }
        @{ Shape = 'gActive' }
    ) {
        $r = Invoke-GlSeat -Shape $Shape -Skus @('EXCHANGESTANDARD', 'O365_BUSINESS')
        @(Get-GlRecs $r.Recs 'GUEST_REVIEW' | Where-Object { $_.Savings -gt 0 }).Count | Should -Be 1
        [string](Get-GlRecs $r.Recs 'SECURITY_GAP')[0].Text |
            Should -BeLike "*A separate assessment already proposes removing or converting this account's license -- the options below apply only if the account is retained with its own license.*"
    }

    It 'CONTROL (195, 140): each card books its own figure with no guest review, and beside a guest review that books nothing' -ForEach @(
        @{ Def = 'FRANKENSTEIN'; Tag = 'BIZ_PREMIUM_INVERSION'; Stack = @('O365_BUSINESS_PREMIUM', 'AAD_PREMIUM', 'INTUNE_A'); Fig = 83.40 }
        @{ Def = 'FRANKENSTEIN'; Tag = 'FRANKENSTEIN_BUNDLE';   Stack = @('O365_BUSINESS_ESSENTIALS', 'O365_BUSINESS'); Fig = 62.16 }
        @{ Def = 'SECURITY_GAP'; Tag = 'DEFENDER_REVIEW';       Stack = @('SPE_E3', 'MDATP_XPLAT', 'THREAT_INTELLIGENCE', 'ATA', 'ADALLOM_STANDALONE'); Fig = 72.60 }
    ) {
        $def = @($script:glScenarios | Where-Object { $_.Tag -eq $Def })[0]
        $s = New-GlSeat -Shape 'gActive' -Skus $Stack
        foreach ($prior in @(@{}, @{ 'GUEST_REVIEW' = @(New-GlPrior -Tag 'GUEST_REVIEW' -Savings 0) })) {
            $recs = @(& $def.Evaluate $s.Ctx $prior $s.Tenant | Where-Object { $_ })
            @($recs | Where-Object { $_.Tag -eq $Tag })[0].Savings | Should -Be ((ConvertTo-StableDecimal $Fig))
        }
        $booked = @{ 'GUEST_REVIEW' = @(New-GlPrior -Tag 'GUEST_REVIEW' -Savings 1.00) }
        $recs = @(& $def.Evaluate $s.Ctx $booked $s.Tenant | Where-Object { $_ })
        @($recs | Where-Object { $_.Tag -eq $Tag -and $_.Savings -gt 0 }).Count | Should -Be 0
    }

    It 'CONTROL (140''s note): without a booked guest review or another removal, the security-gap card carries no retained-licence note' {
        $def = @($script:glScenarios | Where-Object { $_.Tag -eq 'SECURITY_GAP' })[0]
        $s = New-GlSeat -Shape 'gActive' -Skus @('EXCHANGESTANDARD', 'O365_BUSINESS')
        foreach ($prior in @(@{}, @{ 'GUEST_REVIEW' = @(New-GlPrior -Tag 'GUEST_REVIEW' -Savings 0) })) {
            $gap = @(& $def.Evaluate $s.Ctx $prior $s.Tenant | Where-Object { $_ -and $_.Tag -eq 'SECURITY_GAP' })
            $gap.Count | Should -Be 1
            [string]$gap[0].Text | Should -Not -BeLike '*already proposes removing or converting*'
        }
    }
}