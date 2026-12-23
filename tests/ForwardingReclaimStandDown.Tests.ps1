# ForwardingReclaimStandDown.Tests.ps1 -- the downgrades beside the forward-only reclaim (2026-10-05,
# the first known limit of the v0.9.230 release).
#
# 135-ForwardingMailbox puts a mailbox that forwards all its mail externally forward for conversion to a
# free Mail Contact, which frees the account's WHOLE licence. It booked that whole figure beside every
# other card on the row, so a Frontline, Kiosk, E1 or Business Standard downgrade, a duplicate or idle
# add-on reclaim and the conversion all booked the same licence: the row was capped at its cost, the
# Savings Breakdown over-summed it, and two cards advised incompatible changes. Now:
#   - 135 nets every card booked BEFORE it out of its whole figure and says so (the increment model the
#     owner chose for the legacy-protocol pair on 2026-10-03), at Review when nothing is left;
#   - every card that runs AFTER it stands down beside a booked one (Helpers' Test-ForwardingReclaimBooked),
#     savings-aware: an internal forward, activity beyond the forward, or earlier cards that already count
#     the whole licence leave 135 at 0, and there the later card is a live alternative.
#
# Grid seats are built the way tools/SeatSweep.Worker.ps1 builds them, from tools/SeatSweep.Grid.psd1,
# and run through every scenario and Build-UserRow. Every fixture is synthetic (contoso.com).
using module ..\modules\Classes.psm1

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
    $script:frSkuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
    $script:frGrid = Import-PowerShellDataFile -Path "$PSScriptRoot\..\tools\SeatSweep.Grid.psd1" -SkipLimitCheck
    $script:frScenarios = @(Import-Scenarios -Path "$PSScriptRoot\..\scenarios")
    $script:fr135 = @($script:frScenarios | Where-Object { $_.Tag -eq 'FORWARDING_MAILBOX' })[0]

    # The euro figure as the cards print it, with the invariant culture on every host.
    function script:Get-FrEur([decimal]$Value) { return "$([char]0x20AC)$($Value.ToString('N2', [cultureinfo]::InvariantCulture))" }
    # 135's netting sentences, with the figures where they quote one.
    function script:Get-FrAddUp([decimal]$Prior, [decimal]$Increment, [decimal]$Whole, [switch]$Plural) {
        $who = if ($Plural) { 'assessments before this one already count' } else { 'assessment before this one already counts' }
        return "The two routes add up: the $who $(Get-FrEur $Prior)/yr of the licence cost, and the conversion would also free the rest, so only that part ($(Get-FrEur $Increment)/yr of $(Get-FrEur $Whole)/yr) is counted here."
    }
    function script:Get-FrCounted([decimal]$Whole, [switch]$Plural) {
        $who = if ($Plural) { 'assessments before this one already count' } else { 'assessment before this one already counts' }
        return "The $who the whole licence cost the conversion would free ($(Get-FrEur $Whole)/yr), so nothing further is counted here."
    }

    # A seat of the grid: the Base, the shape's traits, the stack, its prices, EffectiveSkuSet and
    # Capabilities as the worker derives them, on the Enterprise family without PSTN data. None of the
    # shapes used here switches a plan off, so no per-licence map entry is needed. -Override sets
    # [UserContext] properties after the traits (an internal forward, for the controls).
    # One grid value as the seat's own copy (the worker's Copy-SweepTenantValue): the PSTN profile is a
    # map of maps, and a one-level Clone() would hand every seat the same inner map.
    function script:Copy-FrValue {
        param($Value)
        if ($Value -is [hashtable]) {
            $copy = $Value.Clone()
            foreach ($key in @($Value.Keys)) { $copy[$key] = Copy-FrValue -Value $Value[$key] }
            return $copy
        }
        if ($Value -is [array]) { return , @($Value | ForEach-Object { Copy-FrValue -Value $_ }) }
        return $Value
    }
    function script:New-FrSeat {
        param([string]$Shape, [string[]]$Skus, [hashtable]$Override = @{}, [string]$Family = 'Enterprise', [switch]$Pstn)
        if (-not $script:frGrid.Shapes.ContainsKey($Shape)) { throw "no grid shape '$Shape'" }
        $ctx = [UserContext]::new()
        $mac = $false
        $tenantData = @{}
        $tenantTokens = [System.Collections.Generic.List[string]]::new()
        foreach ($k in $script:frGrid.Base.Keys) { $ctx.$k = $script:frGrid.Base[$k] }
        foreach ($tn in @($script:frGrid.Shapes[$Shape])) {
            $bag = $script:frGrid.Traits[$tn]
            foreach ($k in $bag.Keys) {
                if ($k -eq '_MacActivation') { $mac = [bool]$bag[$k]; continue }
                if ($k -eq '_Tenant') { foreach ($tk in $bag[$k].Keys) { $tenantData[$tk] = $bag[$k][$tk] }; continue }
                if ($k -eq '_TenantData') { foreach ($tok in @($bag[$k])) { $tenantTokens.Add([string]$tok) }; continue }
                if ($k.StartsWith('_')) { throw "the harness does not model $k ($tn)" }
                $ctx.$k = $bag[$k]
            }
        }
        foreach ($k in $Override.Keys) { $ctx.$k = $Override[$k] }
        $ctx.SkuList = [string[]]$Skus
        $ctx.HasCpcEnterprise = @($Skus | Where-Object { Test-CpcEnterpriseSku $_ }).Count -gt 0
        $monthly = [decimal]0
        foreach ($s in $Skus) { $monthly += (ConvertTo-StableDecimal (Get-SkuMonthlyPrice $s)) }
        $ctx.MonthlyCost = [math]::Round($monthly, 2); $ctx.AnnualCost = [math]::Round($monthly * 12, 2)
        $ctx.LicenseFriendly = ($Skus -join '+')
        $ctx.EffectiveSkuSet = Get-LoaEffectiveSkuSet -SkuList $Skus -SuiteIncludes $script:frSkuData.SuiteIncludes -DisabledPlans $null
        $ctx.Capabilities = Merge-UserCapabilities -SkuList $ctx.SkuList
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $tenant = @{ AvdEvidence = @{ Loaded = $true; AppPresent = $false } }
        foreach ($k in $script:frGrid.Tenant.Keys) { $tenant[$k] = Copy-FrValue -Value $script:frGrid.Tenant[$k] }
        $tenant.SkuData = $script:frSkuData; $tenant.TenantFamily = $Family
        # A completed DLP read with no policy: unread, a suite or Plan 2 downgrade is held (Get-LoaExchangeDlpGate).
        $tenant.ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @(); DlpPolicyCount = 0; DlpUserScope = @{}; DlpSenderGroups = @{}; SensitivityLabelsLoaded = $false; RetentionPoliciesLoaded = $false }
        $tenant.Lookups = @{ Activations = @{} }; $tenant.UserLicenseOffTokensMap = @{}
        if ($mac) {
            $tenant.Lookups = @{ Activations = @{ ($ctx.UPN) = @([PSCustomObject]@{
                'Product Type' = 'Microsoft 365 Apps for enterprise'; Windows = 0; Mac = 1; iOS = 1; Android = 0 }) } }
        }
        if ($Pstn) {
            $tenant.AvailableData = @($tenant.AvailableData) + 'PstnData'
            foreach ($k in $script:frGrid.TenantWithPstn.Keys) { $tenant[$k] = Copy-FrValue -Value $script:frGrid.TenantWithPstn[$k] }
        }
        # The shape's own tenant data (the worker's _Tenant / _TenantData ops), deep-copied for this seat.
        foreach ($tk in $tenantData.Keys) { $tenant[$tk] = Copy-FrValue -Value $tenantData[$tk] }
        foreach ($tok in $tenantTokens) { if (@($tenant.AvailableData) -notcontains $tok) { $tenant.AvailableData = @($tenant.AvailableData) + $tok } }
        return @{ Ctx = $ctx; Tenant = $tenant }
    }
    # Every scenario on the seat, and the row Build-UserRow books from what they return.
    function script:Invoke-FrSeat {
        param([string]$Shape, [string[]]$Skus, [hashtable]$Override = @{}, [string]$Family = 'Enterprise', [switch]$Pstn)
        $s = New-FrSeat -Shape $Shape -Skus $Skus -Override $Override -Family $Family -Pstn:$Pstn
        $recs = @(Invoke-Scenarios -Scenarios $script:frScenarios -Context $s.Ctx -TenantContext $s.Tenant)
        $row = Build-UserRow -Context $s.Ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs)
        return @{ Recs = $recs; Row = $row; Annual = (ConvertTo-StableDecimal $s.Ctx.AnnualCost) }
    }
    function script:Get-FrRecs { param($Recs, [string]$Tag) return @($Recs | Where-Object { $_.Tag -eq $Tag }) }
    function script:Get-FrRowSavings { param($Row) return (ConvertTo-StableDecimal $Row.'Estimated Annual Savings (EUR)') }
    # The Savings Breakdown's slices summed: the row may be capped at the cost, the slices are not.
    function script:Get-FrSliceSum {
        param($Row)
        $sum = [decimal]0
        foreach ($part in @(([string]$Row.'Savings Breakdown') -split ';' | Where-Object { $_ })) {
            $sum += [decimal]::Parse(($part -split '=')[1], [System.Globalization.CultureInfo]::InvariantCulture)
        }
        return $sum
    }
    # 135 alone on a grid seat, with the earlier cards the caller hands it.
    function script:Invoke-Fr135 {
        param([string]$Shape, [string[]]$Skus, [hashtable]$Prior = @{}, [hashtable]$Override = @{})
        $s = New-FrSeat -Shape $Shape -Skus $Skus -Override $Override
        return @(& $script:fr135.Evaluate $s.Ctx $Prior $s.Tenant | Where-Object { $_ })
    }
    # One scenario's Evaluate alone, its cards tagged the way Invoke-Scenarios tags them (a card that
    # leaves its Tag empty takes the definition's).
    function script:Invoke-FrDef {
        param($Def, $Seat, [hashtable]$Prior)
        $out = @(& $Def.Evaluate $Seat.Ctx $Prior $Seat.Tenant | Where-Object { $_ })
        foreach ($rec in $out) { if (-not $rec.Tag) { $rec.Tag = $Def.Tag } }
        return $out
    }
    function script:New-FrPrior {
        param([string]$Tag, [decimal]$Savings, [int]$Tier = 2, [string[]]$Flagged)
        $r = [Recommendation]::new()
        $r.Tag = $Tag; $r.Savings = $Savings; $r.Tier = $Tier; $r.Confidence = 'Medium'; $r.Priority = 80
        $r.Text = 'Synthetic earlier card.'
        if ($Flagged) { $r.Metadata['FlaggedSkus'] = [string[]]$Flagged }
        return $r
    }
}

Describe '135 nets the cards booked before it -- the real Evaluate with hand-built earlier cards' {
    It 'with nothing booked before, it books the whole licence and says nothing about other assessments' {
        $recs = Invoke-Fr135 -Shape 'exForwardEmailOnlyInbound' -Skus @('SPE_E3')
        $recs.Count | Should -Be 1
        $recs[0].Savings | Should -Be (476.04d)
        $recs[0].Confidence | Should -Be 'Medium'
        [string]$recs[0].Text | Should -BeLike '*Converting to a free Mail Contact is an option.*'
        [string]$recs[0].Text | Should -Not -BeLike '*before this one*'
    }

    It 'beside ONE booked earlier card it books only the rest of the licence, at its own confidence, and says so' {
        # A card at 0 beside it counts for nothing: the sentence stays singular.
        $prior = @{ 'FRONTLINE' = @(New-FrPrior -Tag 'FRONTLINE' -Savings 302.76d -Flagged @('SPE_E3'))
                    'FRONTLINE_BLOCKED' = @(New-FrPrior -Tag 'FRONTLINE_BLOCKED' -Savings 0) }
        $recs = Invoke-Fr135 -Shape 'exForwardEmailOnlyInbound' -Skus @('SPE_E3') -Prior $prior
        $recs[0].Savings | Should -Be (173.28d)
        $recs[0].Confidence | Should -Be 'Medium' -Because 'the netting is arithmetic, not a second doubt about the conversion'
        [string]$recs[0].Text | Should -BeLike "*Converting to a free Mail Contact is an option. $(Get-FrAddUp -Prior 302.76d -Increment 173.28d -Whole 476.04d)*"
    }

    It 'beside SEVERAL booked earlier cards it nets their sum and speaks in the plural' {
        $prior = @{
            'DUPLICATE'      = @(New-FrPrior -Tag 'DUPLICATE' -Savings 82.8d -Flagged @('EXCHANGEENTERPRISE'))
            'INACTIVE_ADDON' = @(New-FrPrior -Tag 'INACTIVE_ADDON' -Savings 50.00 -Flagged @('VISIOCLIENT'))
        }
        $recs = Invoke-Fr135 -Shape 'exForwardEmailOnlyInbound' -Skus @('SPE_E3') -Prior $prior
        $recs[0].Savings | Should -Be (343.24d)
        [string]$recs[0].Text | Should -BeLike "*$(Get-FrAddUp -Prior 132.8d -Increment 343.24d -Whole 476.04d -Plural)*"
    }

    It 'reads only cards that BOOK at Tier 2 or better: a Savings-0 card and a Tier-3 compliance card are not netted' {
        $zero = New-FrPrior -Tag 'FRONTLINE_BLOCKED' -Savings 0
        $comp = New-FrPrior -Tag 'CA_COMPLIANCE' -Savings 75.00 -Tier 3
        $recs = Invoke-Fr135 -Shape 'exForwardEmailOnlyInbound' -Skus @('SPE_E3') -Prior @{ 'FRONTLINE_BLOCKED' = @($zero); 'CA_COMPLIANCE' = @($comp) }
        $recs[0].Savings | Should -Be (476.04d)
        [string]$recs[0].Text | Should -Not -BeLike '*before this one*'
    }

    It 'when the earlier cards already count the whole licence it books nothing, at Review, and says why' {
        $prior = @{ 'DORMANT' = @(New-FrPrior -Tag 'DORMANT' -Savings 476.04 -Tier 1 -Flagged @('SPE_E3')) }
        $recs = Invoke-Fr135 -Shape 'exForwardEmailOnlyInbound' -Skus @('SPE_E3') -Prior $prior
        $recs[0].Savings | Should -Be ([decimal]0)
        $recs[0].Confidence | Should -Be 'Review'
        [string]$recs[0].Text | Should -BeLike "*$(Get-FrCounted -Whole 476.04)*"
    }

    It 'the dormant branch nets the same way (a dormancy removal books the whole licence first)' {
        $prior = @{ 'DORMANT' = @(New-FrPrior -Tag 'DORMANT' -Savings 476.04 -Tier 1 -Flagged @('SPE_E3')) }
        $recs = Invoke-Fr135 -Shape 'exForwardDormant' -Skus @('SPE_E3') -Prior $prior
        $recs[0].Savings | Should -Be ([decimal]0)
        $recs[0].Confidence | Should -Be 'Review'
        [string]$recs[0].Text | Should -BeLike '*with no interactive sign-in*'
        [string]$recs[0].Text | Should -BeLike "*Converting to a free Mail Contact or shared mailbox is an option. $(Get-FrCounted -Whole 476.04)*"
    }

    It 'CONTROL (internal forward): the conversion does not apply, so there is nothing to net and no netting sentence' {
        $prior = @{ 'FRONTLINE' = @(New-FrPrior -Tag 'FRONTLINE' -Savings 302.76 -Flagged @('SPE_E3')) }
        $recs = Invoke-Fr135 -Shape 'exForwardEmailOnlyInbound' -Skus @('SPE_E3') -Prior $prior -Override @{ ForwardingIsExternal = $false; ForwardingTarget = 'colleague@contoso.com' }
        $recs[0].Savings | Should -Be ([decimal]0)
        [string]$recs[0].Text | Should -BeLike '*the free Mail Contact conversion does not apply*'
        [string]$recs[0].Text | Should -Not -BeLike '*before this one*'
    }

    It 'CONTROL (the legacy fork): beside a fired legacy-protocol card the legacy wording carries the netting, not the plain one' {
        $legacy = New-FrPrior -Tag 'LEGACY_SERVICE' -Savings 434.04d
        $recs = Invoke-Fr135 -Shape 'exForwardEmailOnlyInbound' -Skus @('SPE_E3') -Prior @{ 'LEGACY_SERVICE' = @($legacy) }
        $recs[0].Savings | Should -Be ([decimal]42.00)
        $recs[0].Confidence | Should -Be 'Review'
        [string]$recs[0].Text | Should -BeLike '*is an option only if this account no longer needs to sign in through a legacy protocol.*'
        [string]$recs[0].Text | Should -BeLike "*$(Get-FrAddUp -Prior 434.04d -Increment 42.00 -Whole 476.04d)*"
        [string]$recs[0].Text | Should -Not -BeLike '*Converting to a free Mail Contact is an option. The two routes*'
    }
}

# The cards that run AFTER 135 and booked beside its conversion on master (c67e74e), one seat each, from a
# census of every grid shape with an external low-mail forward added. Each now stands down beside a booked
# FORWARDING_MAILBOX. Def is the scenario definition's own Tag, Tag the card's; Fig the figure the card books
# when the conversion does not (an internal forward). The Cloud PC, Power BI activity and Intune device
# rows were found by the round-1 review, not by the census: the grid carried their data only on shapes
# whose other activity already zeroes 135, so "every shape with a forward added" could not reach them;
# a second census (the email-only forward with each grid trait added) did. 210's archive reclaim met the conversion only where
# no Exchange report row let 120 claim the Plan 2 first, so its seat is the grid's email-only member with
# the forward set on top. 250's Audio Conferencing card books nothing beside an internal forward either --
# there 180's booked voice-edition swap stands it down -- so it has no internal-forward control.
BeforeDiscovery {
    $fwdOnTop = @{ ForwardingTarget = 'ext@partner.example'; ForwardingIsExternal = $true; DeliverAndForward = $false; EmailIntensity = 'Low'
        Email = @{ 'Send Count' = 0; 'Receive Count' = 7; 'Read Count' = 0 }; EmailSend = 0; EmailReceive = 7; EmailTotal = 7 }
    $script:frConsumers = @(
        @{ Def = 'SECURITY_GAP';         Tag = 'DEFENDER_REVIEW';       Shape = 'exForwardArchiveWarningInbound'; Stack = @('SPE_E3', 'MDATP_XPLAT', 'THREAT_INTELLIGENCE', 'ATA', 'ADALLOM_STANDALONE'); Family = 'Enterprise'; Pstn = $false; Fig = 72.60 }
        @{ Def = 'BIZ_DOWNGRADE';        Tag = 'BIZ_DOWNGRADE';         Shape = 'exForwardMobileInbound';         Stack = @('O365_BUSINESS_PREMIUM'); Family = 'Enterprise'; Pstn = $false; Fig = 76.44 }
        @{ Def = 'PBI_REVIEW';           Tag = 'PBI_OVERLAP';           Shape = 'exForwardMobileInbound';         Stack = @('SPE_E3', 'POWER_BI_PRO', 'PBI_PREMIUM_PER_USER'); Family = 'Enterprise'; Pstn = $false; Fig = 145.20 }
        @{ Def = 'E5_VOICE';             Tag = 'E5_VOICE';              Shape = 'exForwardArchiveWarningInbound'; Stack = @('SPE_E5'); Family = 'Enterprise'; Pstn = $true; Fig = 77.28 }
        @{ Def = 'BUNDLE';               Tag = 'BUNDLE';                Shape = 'exForwardArchiveWarningInbound'; Stack = @('ENTERPRISEPACK', 'EMS', 'WIN10_PRO_ENT_SUB'); Family = 'Enterprise'; Pstn = $false; Fig = 69.12 }
        @{ Def = 'ARBITRAGE';            Tag = 'E1_TO_BASIC';           Shape = 'exForwardArchiveWarningInbound'; Stack = @('STANDARDPACK'); Family = 'Business'; Pstn = $false; Fig = 27.96 }
        @{ Def = 'ARBITRAGE';            Tag = 'APPS_ARBITRAGE';        Shape = 'exForwardArchiveWarningInbound'; Stack = @('OFFICESUBSCRIPTION'); Family = 'Business'; Pstn = $false; Fig = 55.44 }
        @{ Def = 'FRANKENSTEIN';         Tag = 'BIZ_PREMIUM_INVERSION'; Shape = 'exForwardArchiveWarningInbound'; Stack = @('O365_BUSINESS_PREMIUM', 'AAD_PREMIUM', 'INTUNE_A'); Family = 'Enterprise'; Pstn = $false; Fig = 83.40 }
        @{ Def = 'FRANKENSTEIN';         Tag = 'FRANKENSTEIN_BUNDLE';   Shape = 'exForwardArchiveWarningInbound'; Stack = @('O365_BUSINESS_ESSENTIALS', 'O365_BUSINESS'); Family = 'Enterprise'; Pstn = $false; Fig = 62.16 }
        @{ Def = 'ENTRA_P2_DOWNGRADE';   Tag = 'ENTRA_P2_DOWNGRADE';    Shape = 'exForwardArchiveWarningInbound'; Stack = @('SPE_E3', 'AAD_PREMIUM_P2'); Family = 'Enterprise'; Pstn = $false; Fig = 32.76 }
        @{ Def = 'EXO_KIOSK';            Tag = 'EXO_KIOSK';             Shape = 'exForwardEmailOnlyInbound';      Stack = @('EXCHANGESTANDARD'); Family = 'Enterprise'; Pstn = $false; Fig = 21.24 }
        @{ Def = 'ARCHIVE_WASTE';        Tag = 'REDUNDANT_ARCHIVE';     Shape = 'nonGuestEmailOnly';       Stack = @('EXCHANGEENTERPRISE', 'EXCHANGEARCHIVE'); Family = 'Enterprise'; Pstn = $true; Fig = 31.20; Override = $fwdOnTop }
        @{ Def = 'WINDOWS_WASTE';        Tag = 'WINDOWS_WASTE';         Shape = 'exForwardMacInbound';            Stack = @('STANDARDPACK', 'WIN10_PRO_ENT_SUB'); Family = 'Enterprise'; Pstn = $false; Fig = 83.16 }
        @{ Def = 'CLOUD_PC';             Tag = 'CPC_DORMANT';           Shape = 'exForwardCpcIdleInbound';        Stack = @('SPE_E3', 'CPC_E_2C_8GB_128GB'); Family = 'Enterprise'; Pstn = $false; Fig = 452.40 }
        @{ Def = 'PBI_SHELFWARE';        Tag = 'PBI_SHELFWARE';         Shape = 'exForwardPbiNoEventsInbound';    Stack = @('SPE_E3', 'POWER_BI_PRO'); Family = 'Enterprise'; Pstn = $false; Fig = 145.20 }
        @{ Def = 'PBI_PPU_SHELFWARE';    Tag = 'PBI_PPU_SHELFWARE';     Shape = 'exForwardPbiNoEventsInbound';    Stack = @('SPE_E3', 'PBI_PREMIUM_PER_USER'); Family = 'Enterprise'; Pstn = $false; Fig = 249.60 }
        @{ Def = 'INTUNE_DEVICE_STALE';  Tag = 'INTUNE_DEVICE_STALE';   Shape = 'exForwardStaleDeviceInbound';    Stack = @('SPE_E3', 'INTUNE_A_D'); Family = 'Enterprise'; Pstn = $false; Fig = 21.84 }
        @{ Def = 'VISIO_SEEDED';         Tag = 'VISIO_SEEDED';          Shape = 'exForwardMobileInbound';         Stack = @('O365_BUSINESS_PREMIUM', 'VISIOONLINE_PLAN1'); Family = 'Enterprise'; Pstn = $false; Fig = 51.60 }
        @{ Def = 'ENTRA_SUITE_OVERLAP';  Tag = 'INTUNE_SUITE_OVERLAP';  Shape = 'exForwardArchiveWarningInbound'; Stack = @('SPE_E5', 'INTUNE_SUITE'); Family = 'Enterprise'; Pstn = $true; Fig = 104.40 }
        @{ Def = 'AUDIO_CONF_SHELFWARE'; Tag = 'AUDIO_CONF_SHELFWARE';  Shape = 'exForwardArchiveWarningInbound'; Stack = @('SPE_E5'); Family = 'Enterprise'; Pstn = $true; Fig = 0; NoInternalControl = $true }
        @{ Def = 'E3_TO_E1';             Tag = 'E3_TO_E1';              Shape = 'exForwardEmailOnlyInbound';      Stack = @('SPE_E3'); Family = 'Enterprise'; Pstn = $false; Fig = 371.64 }
        @{ Def = 'BIZ_PREMIUM_WASTE';    Tag = 'BIZ_PREMIUM_WASTE';     Shape = 'exForwardArchiveWarningInbound'; Stack = @('SPB'); Family = 'Enterprise'; Pstn = $false; Fig = 76.32 }
        # Card 265 keeps the mailbox of a forwarding account on a standalone plan (owner, 2026-12-14), so the F3 downgrade books only beside one that can hold it.
        # A member with Teams use: beside the plan, the guest review or the no-activity card would take the account first.
        @{ Def = 'F3_TO_F1';             Tag = 'F3_TO_F1';              Shape = 'gMbxBigFwd';              Stack = @('DESKLESSPACK', 'EXCHANGESTANDARD'); Family = 'Enterprise'; Pstn = $false; Fig = 11.40
            Override = @{ IsGuest = $false; TeamsChatMsg = 5; HasAnyActivity = $true; MailboxSizeMB = 1; Mailbox = [pscustomobject]@{ 'Storage Used (Byte)' = '1048576' } } }
        @{ Def = 'EXO_SHELFWARE';        Tag = 'EXO_SHELFWARE';         Shape = 'gMbxBigFwd';              Stack = @('EXCHANGESTANDARD'); Family = 'Enterprise'; Pstn = $false; Fig = 42.00 }
        @{ Def = 'BUNDLE_OPPORTUNITY';   Tag = 'BUNDLE_OPPORTUNITY';    Shape = 'exForwardArchiveWarningInbound'; Stack = @('EXCHANGESTANDARD', 'O365_BUSINESS'); Family = 'Business'; Pstn = $false; Fig = 27.72 }
    )
    $script:frConsumersWithControl = @($script:frConsumers | Where-Object { -not $_.NoInternalControl })
}

Describe 'The cards that run after 135 stand down beside its booked conversion -- grid seats through every scenario' {
    It '<Tag> books nothing beside the booked conversion, and the row is the conversion once (<Shape> / <Family>)' -ForEach $script:frConsumers {
        $ov = if ($Override) { $Override } else { @{} }
        $r = Invoke-FrSeat -Shape $Shape -Skus $Stack -Family $Family -Pstn:$Pstn -Override $ov
        $fwd = @(Get-FrRecs $r.Recs 'FORWARDING_MAILBOX')
        $fwd.Count | Should -Be 1
        $fwd[0].Savings | Should -BeGreaterThan 0 -Because 'the seat has to put the conversion forward for this to prove anything'
        @(Get-FrRecs $r.Recs $Tag | Where-Object { $_.Savings -gt 0 }).Count | Should -Be 0
        (Get-FrRowSavings $r.Row) | Should -Be $r.Annual -Because 'the conversion frees the whole licence, once'
        (Get-FrSliceSum $r.Row) | Should -Be $r.Annual -Because 'the breakdown summed this card on top of the whole licence before'
    }

    It 'CONTROL (an internal forward): 135 books nothing, so <Tag> books its own figure as before (<Shape> / <Family>)' -ForEach $script:frConsumersWithControl {
        $ov = if ($Override) { $Override.Clone() } else { @{} }
        $ov['ForwardingIsExternal'] = $false; $ov['ForwardingTarget'] = 'colleague@contoso.com'
        $r = Invoke-FrSeat -Shape $Shape -Skus $Stack -Family $Family -Pstn:$Pstn -Override $ov
        @(Get-FrRecs $r.Recs 'FORWARDING_MAILBOX')[0].Savings | Should -Be ([decimal]0)
        @(Get-FrRecs $r.Recs $Tag | Where-Object { $_.Savings -gt 0 })[0].Savings | Should -Be ((ConvertTo-StableDecimal $Fig))
    }

    It 'the stand-down is savings-aware: <Tag> books with no forwarding card and beside one at 0, and nothing beside a booked one' -ForEach $script:frConsumers {
        $ov = if ($Override) { $Override } else { @{} }
        $def = @($script:frScenarios | Where-Object { $_.Tag -eq $Def })[0]
        $s = New-FrSeat -Shape $Shape -Skus $Stack -Family $Family -Pstn:$Pstn -Override $ov
        foreach ($prior in @(@{}, @{ 'FORWARDING_MAILBOX' = @(New-FrPrior -Tag 'FORWARDING_MAILBOX' -Savings 0) })) {
            $recs = Invoke-FrDef -Def $def -Seat $s -Prior $prior
            @($recs | Where-Object { $_.Tag -eq $Tag -and $_.Savings -gt 0 }).Count | Should -BeGreaterThan 0
        }
        $booked = @{ 'FORWARDING_MAILBOX' = @(New-FrPrior -Tag 'FORWARDING_MAILBOX' -Savings 1.00) }
        $recs = Invoke-FrDef -Def $def -Seat $s -Prior $booked
        @($recs | Where-Object { $_.Tag -eq $Tag -and $_.Savings -gt 0 }).Count | Should -Be 0
    }

    It '279''s standalone-apps review stands down too, beside the conversion that takes the Apps licence away (<Family>)' -ForEach @(
        @{ Family = 'Enterprise' }
        @{ Family = 'Business' }
    ) {
        $r = Invoke-FrSeat -Shape 'exForwardMobileInbound' -Skus @('EXCHANGESTANDARD', 'O365_BUSINESS') -Family $Family
        @(Get-FrRecs $r.Recs 'FORWARDING_MAILBOX')[0].Savings | Should -BeGreaterThan 0
        @(Get-FrRecs $r.Recs 'STANDALONE_APPS').Count | Should -Be 0
        @(Get-FrRecs $r.Recs 'BUNDLE_OPPORTUNITY' | Where-Object { $_.Savings -gt 0 }).Count | Should -Be 0 -Because '278 stands down beside the booked conversion as well'
        $control = Invoke-FrSeat -Shape 'exForwardMobileInbound' -Skus @('EXCHANGESTANDARD', 'O365_BUSINESS') -Family $Family -Override @{ ForwardingIsExternal = $false; ForwardingTarget = 'colleague@contoso.com' }
        @(Get-FrRecs $control.Recs 'STANDALONE_APPS').Count + @(Get-FrRecs $control.Recs 'BUNDLE_OPPORTUNITY').Count | Should -BeGreaterThan 0 -Because 'beside an internal forward the conversion is off the table, and the apps card or the consolidation it defers to stays'
    }

    It '271''s right-size closing stands down too, beside the conversion that takes the licence away (<Shape>)' -ForEach @(
        @{ Shape = 'exForwardEmailOnlyInbound'; Stack = @('SPE_E3') }
    ) {
        $r = Invoke-FrSeat -Shape $Shape -Skus $Stack
        @(Get-FrRecs $r.Recs 'FORWARDING_MAILBOX')[0].Savings | Should -BeGreaterThan 0
        @(Get-FrRecs $r.Recs 'NEVER_ACTIVATED').Count | Should -Be 0
        $control = Invoke-FrSeat -Shape $Shape -Skus $Stack -Override @{ ForwardingIsExternal = $false; ForwardingTarget = 'colleague@contoso.com' }
        @(Get-FrRecs $control.Recs 'NEVER_ACTIVATED').Count | Should -Be 1 -Because 'beside an internal forward the conversion is off the table and the evidence card stays'
    }
}
