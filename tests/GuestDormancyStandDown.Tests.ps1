# GuestDormancyStandDown.Tests.ps1 -- three cards stand down beside a booked whole-account route
# (2026-10-05).
#
# 125-GuestReview puts a licensed guest's whole stack forward for replacement and runs first; its
# Tier-2 increment arm stamps no FlaggedSkus, so a later card cannot net it. 175-PowerBIReview's
# Premium Per User overlap and 220-VisioSeeded's Visio reclaim booked beside it: on an active guest
# the row summed both cards and was capped at the licence cost, 42.00 above the guest review's own
# route (the Exchange Online (Plan 1) mailbox it keeps; more where it also keeps Entra ID P1 or
# Defender for Office 365 P1). 140-SecurityGap's Defender consolidation booked beside a booked
# full-account removal (040's dormancy cards, 030's never-signed-in card, 050's flat removal): the
# Tier-1 replace kept the row at the licence cost, but the Savings Breakdown summed past it and the
# two cards advised incompatible things. Now:
#   - 175 (its three Premium Per User paths) and 220 stand down beside a booked guest review, and so
#     does 178, the consumer 175's stand-down released (the PR #255 rule);
#   - 140's consolidation arm stands down beside a booked full removal (Helpers'
#     Test-AnyFullRemovalClaimed), scoped to that arm, and (2026-10-09, owner ruling C) beside a
#     booked 050 right-size whose target (Metadata.RightSizeTargetSku) is not an E3-family base --
#     the Office 365 E1 arm replaces the base the Defender Suite attaches to; the Cloud PC arm's E3
#     target and a right-size that books nothing leave it;
#   - found by the same-seat guard's new stacks and closed in the same round: the three cards beside
#     020's shared-mailbox removal, 220 beside 030/040's conversion to a shared mailbox, and 140
#     beside 025's whole-account downgrade of a retained shared mailbox;
#   - every term is savings-aware: beside a card that books nothing the later card stays live.
#
# Grid seats are built the way tools/SeatSweep.Worker.ps1 builds them, from tools/SeatSweep.Grid.psd1,
# and run through every scenario and Build-UserRow. Every fixture is synthetic (contoso.com).
using module ..\modules\Classes.psm1

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
    # The audit (and the seat-sweep worker) imports the Power BI collector before any scenario runs:
    # 176-178 call its helpers, and without it every Power BI verdict past "no events" throws.
    Import-Module "$PSScriptRoot\..\modules\PbiActivityCollection.psm1" -Force -DisableNameChecking
    # The SAME object Helpers holds (Initialize-SkuData returns its module-scope SkuData by
    # reference), so removing a price row from THIS map is what Get-SkuMonthlyPrice sees.
    $script:gdSkuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
    $script:gdGrid = Import-PowerShellDataFile -Path "$PSScriptRoot\..\tools\SeatSweep.Grid.psd1" -SkipLimitCheck
    $script:gdScenarios = @(Import-Scenarios -Path "$PSScriptRoot\..\scenarios")
    $script:gdInv = [System.Globalization.CultureInfo]::InvariantCulture

    $script:gdPbiStack      = @('SPE_E3', 'POWER_BI_PRO', 'PBI_PREMIUM_PER_USER')
    $script:gdVisioStack    = @('O365_BUSINESS_PREMIUM', 'VISIOONLINE_PLAN1')
    $script:gdDefenderStack = @('SPE_E3', 'MDATP_XPLAT', 'THREAT_INTELLIGENCE', 'ATA', 'ADALLOM_STANDALONE')

    # One grid value as the seat's own copy (the worker's Copy-SweepTenantValue): a map of maps
    # must not be shared between seats.
    function script:Copy-GdValue {
        param($Value)
        if ($Value -is [hashtable]) {
            $copy = $Value.Clone()
            foreach ($key in @($Value.Keys)) { $copy[$key] = Copy-GdValue -Value $Value[$key] }
            return $copy
        }
        if ($Value -is [array]) { return , @($Value | ForEach-Object { Copy-GdValue -Value $_ }) }
        return $Value
    }
    # A seat of the grid: the Base, the shape's traits, the stack, its prices, EffectiveSkuSet and
    # Capabilities as the worker derives them, on the Enterprise family without PSTN data. None of
    # the shapes used here switches a plan off, so no per-licence map entry is needed. -Override
    # sets [UserContext] properties after the traits; -TenantOverride sets tenant keys last.
    # -Traits builds a seat from grid TRAITS the shipped grid never combines into a shape (a guest
    # carrying a Power BI activity log), in place of -Shape.
    function script:New-GdSeat {
        param([string]$Shape, [string[]]$Skus, [hashtable]$Override = @{}, [hashtable]$TenantOverride = @{}, [string[]]$Traits)
        $traitList = if ($Traits) { $Traits } else {
            if (-not $script:gdGrid.Shapes.ContainsKey($Shape)) { throw "no grid shape '$Shape'" }
            @($script:gdGrid.Shapes[$Shape])
        }
        foreach ($tn in $traitList) { if (-not $script:gdGrid.Traits.ContainsKey($tn)) { throw "no grid trait '$tn'" } }
        $ctx = [UserContext]::new()
        $tenantData = @{}
        $tenantTokens = [System.Collections.Generic.List[string]]::new()
        foreach ($k in $script:gdGrid.Base.Keys) { $ctx.$k = $script:gdGrid.Base[$k] }
        foreach ($tn in $traitList) {
            $bag = $script:gdGrid.Traits[$tn]
            foreach ($k in $bag.Keys) {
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
        $ctx.EffectiveSkuSet = Get-LoaEffectiveSkuSet -SkuList $Skus -SuiteIncludes $script:gdSkuData.SuiteIncludes -DisabledPlans $null
        $ctx.Capabilities = Merge-UserCapabilities -SkuList $ctx.SkuList
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $tenant = @{}
        foreach ($k in $script:gdGrid.Tenant.Keys) { $tenant[$k] = Copy-GdValue -Value $script:gdGrid.Tenant[$k] }
        $tenant.SkuData = $script:gdSkuData; $tenant.TenantFamily = 'Enterprise'
        $tenant.ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }
        $tenant.Lookups = @{ Activations = @{} }; $tenant.UserLicenseOffTokensMap = @{}
        # Microsoft 365 E5 without a call log is held over its Phone System (finding 32). These seats test other rules, so that plan is off.
        if ($Skus -contains 'SPE_E5') { $tenant.UserLicenseOffTokensMap = @{ ($ctx.UPN) = @{ 'SPE_E5' = [string[]]@('MCOEV') } }; $tenant.UserDisabledPlansMap = @{} }
        foreach ($tk in $tenantData.Keys) { $tenant[$tk] = Copy-GdValue -Value $tenantData[$tk] }
        foreach ($tok in $tenantTokens) { if (@($tenant.AvailableData) -notcontains $tok) { $tenant.AvailableData = @($tenant.AvailableData) + $tok } }
        foreach ($tk in $TenantOverride.Keys) { $tenant[$tk] = $TenantOverride[$tk] }
        return @{ Ctx = $ctx; Tenant = $tenant }
    }
    # Every scenario on the seat, and the row Build-UserRow books from what they return.
    function script:Invoke-GdSeat {
        param([string]$Shape, [string[]]$Skus, [hashtable]$Override = @{}, [string[]]$Traits)
        $s = New-GdSeat -Shape $Shape -Skus $Skus -Override $Override -Traits $Traits
        # Invoke-Scenarios swallows an Evaluate that throws, which reads as "the card did not fire":
        # count the errors and fail loudly instead, so no absence assertion here can pass that way.
        Reset-ScenarioErrorTotal
        $recs = @(Invoke-Scenarios -Scenarios $script:gdScenarios -Context $s.Ctx -TenantContext $s.Tenant)
        if ((Get-ScenarioErrorTotal) -gt 0) { throw "a scenario threw on $Shape$($Traits -join '+') / $($Skus -join '+')" }
        $row = Build-UserRow -Context $s.Ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs)
        return @{ Recs = $recs; Row = $row; Annual = (ConvertTo-StableDecimal $s.Ctx.AnnualCost) }
    }
    function script:Get-GdRecs { param($Recs, [string]$Tag) return @($Recs | Where-Object { $_.Tag -eq $Tag }) }
    function script:Get-GdBooked { param($Recs, [string]$Tag) return @($Recs | Where-Object { $_.Tag -eq $Tag -and $_.Savings -gt 0 }) }
    function script:Get-GdRowSavings { param($Row) return (ConvertTo-StableDecimal $Row.'Estimated Annual Savings (EUR)') }
    function script:Format-GdSlice { param([string]$Tag, [decimal]$Value) return "$Tag=$($Value.ToString('0.00', $script:gdInv))" }
    # One scenario's Evaluate alone, its cards tagged the way Invoke-Scenarios tags them (a card that
    # leaves its Tag empty takes the definition's).
    function script:Invoke-GdDef {
        param([string]$DefTag, $Seat, [hashtable]$Prior)
        $def = @($script:gdScenarios | Where-Object { $_.Tag -eq $DefTag })[0]
        if (-not $def) { throw "no scenario definition tagged '$DefTag'" }
        $out = @(& $def.Evaluate $Seat.Ctx $Prior $Seat.Tenant | Where-Object { $_ })
        foreach ($rec in $out) { if (-not $rec.Tag) { $rec.Tag = $def.Tag } }
        return $out
    }
    function script:New-GdPrior {
        param([string]$Tag, [decimal]$Savings, [int]$Tier = 2, [hashtable]$Meta = @{})
        $r = [Recommendation]::new()
        $r.Tag = $Tag; $r.Savings = $Savings; $r.Tier = $Tier; $r.Confidence = 'Medium'; $r.Priority = 50
        $r.Text = 'Synthetic earlier card.'
        foreach ($k in $Meta.Keys) { $r.Metadata[$k] = $Meta[$k] }
        return $r
    }
    # Removes the named price rows for the duration of $Body and restores them in finally,
    # including the absent case (the symmetric-restore idiom of SummaryEngine.Tests' C3 Describe).
    # Its own variables carry a gdWp prefix: $Body runs in this function's scope chain, so a plain
    # name here would shadow the caller's variable of the same name inside the body.
    function script:Invoke-GdWithoutPrices {
        param([string[]]$Skus, [scriptblock]$Body)
        $gdWpSaved = @{}
        foreach ($gdWpSku in $Skus) { if ($script:gdSkuData.MonthlyPrices.ContainsKey($gdWpSku)) { $gdWpSaved[$gdWpSku] = $script:gdSkuData.MonthlyPrices[$gdWpSku] } }
        try {
            foreach ($gdWpSku in $Skus) { [void]$script:gdSkuData.MonthlyPrices.Remove($gdWpSku) }
            & $Body
        } finally {
            foreach ($gdWpSku in $Skus) {
                if ($gdWpSaved.ContainsKey($gdWpSku)) { $script:gdSkuData.MonthlyPrices[$gdWpSku] = $gdWpSaved[$gdWpSku] }
                else                                  { [void]$script:gdSkuData.MonthlyPrices.Remove($gdWpSku) }
            }
        }
    }
}

Describe '175 and 220 stand down beside a booked guest review -- grid seats through every scenario' {
    It 'the guest review''s route is booked once on an active guest: <Card> stands down and the row comes to <Guest>, not <Was>' -ForEach @(
        @{ Card = 'PBI_OVERLAP';  Stack = @('SPE_E3', 'POWER_BI_PRO', 'PBI_PREMIUM_PER_USER'); Guest = 828.84; Was = 870.84 }
        @{ Card = 'VISIO_SEEDED'; Stack = @('O365_BUSINESS_PREMIUM', 'VISIOONLINE_PLAN1');     Guest = 162.48; Was = 204.48 }
    ) {
        $r = Invoke-GdSeat -Shape 'gActive' -Skus $Stack
        # Not $guest: PowerShell names are case-insensitive, and that would overwrite $Guest above.
        $guestRecs = @(Get-GdRecs $r.Recs 'GUEST_REVIEW')
        $guestRecs.Count | Should -Be 1
        $guestRecs[0].Savings | Should -Be ((ConvertTo-StableDecimal $Guest))
        $guestRecs[0].Tier | Should -Be 2 -Because 'the increment arm is the unstamped one a later card cannot net'
        @(Get-GdRecs $r.Recs $Card).Count | Should -Be 0
        $r.Annual | Should -Be ((ConvertTo-StableDecimal $Was)) -Because 'the row used to sum both cards and stop at the licence cost'
        (Get-GdRowSavings $r.Row) | Should -Be ((ConvertTo-StableDecimal $Guest))
        [string]$r.Row.'Savings Breakdown' | Should -Be (Format-GdSlice 'GUEST_REVIEW' $Guest)
        ($r.Annual - (ConvertTo-StableDecimal $Guest)) | Should -Be ([decimal]42.00) -Because 'the guest review keeps an Exchange Online (Plan 1) mailbox, 3.50 a month'
    }

    It 'CONTROL (the member twin): with no guest review <Card> books its own <Fig> on the same stack' -ForEach @(
        @{ Card = 'PBI_OVERLAP';  Stack = @('SPE_E3', 'POWER_BI_PRO', 'PBI_PREMIUM_PER_USER'); Fig = 145.20 }
        @{ Card = 'VISIO_SEEDED'; Stack = @('O365_BUSINESS_PREMIUM', 'VISIOONLINE_PLAN1');     Fig = 51.60 }
    ) {
        $r = Invoke-GdSeat -Shape 'nonGuestActive' -Skus $Stack
        @(Get-GdRecs $r.Recs 'GUEST_REVIEW').Count | Should -Be 0
        $card = @(Get-GdBooked $r.Recs $Card)
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be ((ConvertTo-StableDecimal $Fig))
    }
}

Describe '175 and 220 read the guest review savings-aware -- the real Evaluate with hand-built earlier cards' {
    BeforeAll {
        $script:gdNone   = @{}
        $script:gdZero   = @{ 'GUEST_REVIEW' = @(New-GdPrior -Tag 'GUEST_REVIEW' -Savings 0) }
        $script:gdBooked = @{ 'GUEST_REVIEW' = @(New-GdPrior -Tag 'GUEST_REVIEW' -Savings 1.00) }
    }

    It '220: Visio Plan 1 books 51.60 with no guest review and beside one that books nothing, and nothing beside a booked one' {
        $s = New-GdSeat -Shape 'gActive' -Skus $script:gdVisioStack
        foreach ($prior in @($script:gdNone, $script:gdZero)) {
            $card = @(Invoke-GdDef -DefTag 'VISIO_SEEDED' -Seat $s -Prior $prior)
            $card.Count | Should -Be 1
            $card[0].Savings | Should -Be (51.6d)
        }
        @(Invoke-GdDef -DefTag 'VISIO_SEEDED' -Seat $s -Prior $script:gdBooked).Count | Should -Be 0
    }

    It '175 Path 3 (PPU beside a standalone Pro): the overlap books 145.20 with no guest review and beside one at 0, and nothing beside a booked one' {
        $s = New-GdSeat -Shape 'gActive' -Skus $script:gdPbiStack
        foreach ($prior in @($script:gdNone, $script:gdZero)) {
            $card = @(Invoke-GdDef -DefTag 'PBI_REVIEW' -Seat $s -Prior $prior | Where-Object { $_.Tag -eq 'PBI_OVERLAP' })
            $card.Count | Should -Be 1
            $card[0].Savings | Should -Be (145.2d)
            (@($card[0].Metadata['FlaggedSkus']) -join ',') | Should -Be 'POWER_BI_PRO'
        }
        @(Invoke-GdDef -DefTag 'PBI_REVIEW' -Seat $s -Prior $script:gdBooked).Count | Should -Be 0
    }

    It '175 Path 2 (PPU beside the Pro its suite includes): the add-on swap books 147.60 with no guest review and beside one at 0, and nothing beside a booked one' {
        $s = New-GdSeat -Shape 'gActive' -Skus @('SPE_E5', 'PBI_PREMIUM_PER_USER')
        $s.Ctx.EffectiveSkuSet.Contains('POWER_BI_PRO') | Should -BeTrue -Because 'non-vacuity: Path 2 needs the Pro from the suite'
        foreach ($prior in @($script:gdNone, $script:gdZero)) {
            $card = @(Invoke-GdDef -DefTag 'PBI_REVIEW' -Seat $s -Prior $prior | Where-Object { $_.Tag -eq 'PBI_OVERLAP' })
            $card.Count | Should -Be 1
            $card[0].Savings | Should -Be (147.6d)
            (@($card[0].Metadata['FlaggedSkus']) -join ',') | Should -Be 'PBI_PREMIUM_PER_USER'
        }
        @(Invoke-GdDef -DefTag 'PBI_REVIEW' -Seat $s -Prior $script:gdBooked).Count | Should -Be 0
    }

    It '175 Path 2''s unpriced leg (no list price for the PPU Add-On): its Savings-0 review goes with its path beside a booked guest review' {
        $seatUnpriced = New-GdSeat -Shape 'gActive' -Skus @('SPE_E5', 'PBI_PREMIUM_PER_USER')
        Invoke-GdWithoutPrices -Skus @('PBI_PREMIUM_PER_USER_ADDON') -Body {
            (Get-SkuMonthlyPrice 'PBI_PREMIUM_PER_USER_ADDON') | Should -Be ([decimal]0) -Because 'non-vacuity: the add-on must read unpriced for this leg'
            foreach ($prior in @($script:gdNone, $script:gdZero)) {
                $card = @(Invoke-GdDef -DefTag 'PBI_REVIEW' -Seat $seatUnpriced -Prior $prior)
                $card.Count | Should -Be 1
                $card[0].Tag | Should -Be 'PBI_REVIEW'
                $card[0].Savings | Should -Be ([decimal]0)
                [string]$card[0].Text | Should -BeLike '*No list price is on file for the PPU Add-On*'
            }
            @(Invoke-GdDef -DefTag 'PBI_REVIEW' -Seat $seatUnpriced -Prior $script:gdBooked).Count | Should -Be 0
        }
        (Get-SkuMonthlyPrice 'PBI_PREMIUM_PER_USER_ADDON') | Should -BeGreaterThan 0 -Because 'the price row is restored'
    }

    It '175 Path 4 (PPU on a tenant with Premium capacity): its Savings-0 review goes with its path beside a booked guest review' {
        $s = New-GdSeat -Shape 'gActive' -Skus @('SPE_E3', 'PBI_PREMIUM_PER_USER')
        $s.Tenant.HasPbiPremiumCapacity = $true
        @($s.Tenant.AvailableData) | Should -Not -Contain 'PbiActivityData' -Because 'non-vacuity: Path 4 stands down on the activity-log token'
        foreach ($prior in @($script:gdNone, $script:gdZero)) {
            $card = @(Invoke-GdDef -DefTag 'PBI_REVIEW' -Seat $s -Prior $prior)
            $card.Count | Should -Be 1
            $card[0].Savings | Should -Be ([decimal]0)
            [string]$card[0].Text | Should -BeLike 'Tenant subscriptions include Power BI Premium capacity, and this user holds Premium Per User*'
        }
        @(Invoke-GdDef -DefTag 'PBI_REVIEW' -Seat $s -Prior $script:gdBooked).Count | Should -Be 0
    }

    It 'CONTROL (BF-134): Path 1''s Savings-0 role review stays beside a booked guest review, while Path 3 beside it stands down' {
        $s = New-GdSeat -Shape 'gActive' -Skus $script:gdPbiStack
        $s.Tenant.HasPbiPremiumCapacity = $true
        $path1 = 'Tenant has Power BI Premium Capacity. Report consumers (viewers) can use the Free license*'
        $before = @(Invoke-GdDef -DefTag 'PBI_REVIEW' -Seat $s -Prior $script:gdNone)
        @($before | Where-Object { [string]$_.Text -like $path1 }).Count | Should -Be 1
        @($before | Where-Object { $_.Tag -eq 'PBI_OVERLAP' }).Count | Should -Be 1
        $beside = @(Invoke-GdDef -DefTag 'PBI_REVIEW' -Seat $s -Prior $script:gdBooked)
        $beside.Count | Should -Be 1 -Because 'only the role review is left'
        [string]$beside[0].Text | Should -BeLike $path1
        $beside[0].Savings | Should -Be ([decimal]0)
    }
}

# 140's consolidation arm reads Helpers' Test-AnyFullRemovalClaimed: the four dormancy tags and a booked
# shared-mailbox conversion (Test-FullCostRemovalClaimed) plus 050's FLAT removal, told apart from
# 050's right-size arms by Metadata.NoActRightsizeSave. It also reads 050's right-size arms itself
# (2026-10-09, owner ruling C): a BOOKED one stamps the licence it proposes in
# Metadata.RightSizeTargetSku, and the arm stands down unless that is an E3-family base. The seat is an
# active member, so every earlier card here is hand-built; the grid Describe below runs the real cards.
Describe '140''s Defender consolidation reads a booked full removal and a booked right-size that replaces its base -- the real Evaluate with hand-built earlier cards' {
    BeforeAll {
        $script:gd140Seat = New-GdSeat -Shape 'nonGuestActive' -Skus $script:gdDefenderStack
        function script:Get-Gd140Defender {
            param([hashtable]$Prior)
            return @(Invoke-GdDef -DefTag 'SECURITY_GAP' -Seat $script:gd140Seat -Prior $Prior | Where-Object { $_.Tag -eq 'DEFENDER_REVIEW' })
        }
    }

    It 'with no earlier card the consolidation books 72.60 (the stack 197.40 less the Defender Suite 124.80)' {
        $card = @(Get-Gd140Defender -Prior @{})
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be (72.6d)
        $card[0].Tier | Should -Be 2
    }

    It 'stands down beside a booked <Tag> (<Why>)' -ForEach @(
        @{ Tag = 'DORMANT';              Tier = 1; Meta = @{};                                  Why = '040, dormant' }
        @{ Tag = 'DORMANT_ADMIN';        Tier = 1; Meta = @{};                                  Why = '040, dormant admin' }
        @{ Tag = 'AUTOMATION_ACCOUNT';   Tier = 1; Meta = @{};                                  Why = '040, automation account' }
        @{ Tag = 'NEVER_SIGNED_IN';      Tier = 1; Meta = @{};                                  Why = '030, never signed in' }
        @{ Tag = 'SHARED_MBX_CANDIDATE'; Tier = 1; Meta = @{};                                  Why = '030/040, shared-mailbox conversion' }
        @{ Tag = 'NO_ACTIVITY';          Tier = 1; Meta = @{};                                  Why = '050, the flat removal' }
        @{ Tag = 'BACKGROUND_SYNC';      Tier = 1; Meta = @{};                                  Why = '050, an abandoned device' }
    ) {
        $prior = @{ $Tag = @(New-GdPrior -Tag $Tag -Savings 673.44 -Tier $Tier -Meta $Meta) }
        @(Get-Gd140Defender -Prior $prior).Count | Should -Be 0
    }

    It 'savings-aware: stays at 72.60 beside a <Tag> card that books nothing (<Why>)' -ForEach @(
        @{ Tag = 'DORMANT';              Tier = 2; Why = '040''s base card for an admin, whose money rides on DORMANT_ADMIN' }
        @{ Tag = 'AUTOMATION_ACCOUNT';   Tier = 2; Why = '040''s Savings-0 admin automation verdict' }
        @{ Tag = 'NEVER_SIGNED_IN';      Tier = 2; Why = 'a removal card at 0' }
        @{ Tag = 'SHARED_MBX_CANDIDATE'; Tier = 2; Why = 'the conversion hedged while the call log is unmeasured' }
        @{ Tag = 'BACKGROUND_SYNC';      Tier = 2; Why = 'the recent-sign-in review at 0' }
    ) {
        $prior = @{ $Tag = @(New-GdPrior -Tag $Tag -Savings 0 -Tier $Tier) }
        $card = @(Get-Gd140Defender -Prior $prior)
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be (72.6d)
    }

    # Ruling C. Test-AnyFullRemovalClaimed reads a NO_ACTIVITY card carrying Metadata.NoActRightsizeSave as a
    # right-size, not a removal (pinned in Helpers.Tests.ps1): a cheaper base stays and 050 excludes every add-on
    # from its figure, so none of the consolidation's euros are inside it. 140's own term then asks which base
    # stays: the Defender Suite attaches to an E3-family base only.
    It 'ruling C: beside 050''s BOOKED right-size to <Target> the consolidation stands down (<Why>)' -ForEach @(
        @{ Target = 'STANDARDPACK';             Why = 'M365 E3 to Office 365 E1, the add-ons carved out of its figure' }
        @{ Target = 'Office_365_E1_(no_Teams)'; Why = 'the same step on the no-Teams edition' }
        @{ Target = 'ENTERPRISEPACK';           Why = 'Office 365 E3 is no Defender Suite base: the match is an exact list, not a family or an alias hop' }
    ) {
        $prior = @{ 'NO_ACTIVITY' = @(New-GdPrior -Tag 'NO_ACTIVITY' -Savings 371.64 -Tier 1 -Meta @{ NoActRightsizeSave = 371.64d; RightSizeTargetSku = $Target }) }
        @(Get-Gd140Defender -Prior $prior).Count | Should -Be 0
    }

    It 'ruling C, fail closed: a booked right-size that stamps NO target reads as replacing the base, so the consolidation stands down' {
        $prior = @{ 'NO_ACTIVITY' = @(New-GdPrior -Tag 'NO_ACTIVITY' -Savings 371.64 -Tier 1 -Meta @{ NoActRightsizeSave = 371.64d }) }
        @(Get-Gd140Defender -Prior $prior).Count | Should -Be 0
    }

    It 'ruling C CONTROL: beside 050''s Cloud PC right-size (target <Target>) the consolidation stays at 72.60, the suite still fits an E3 base' -ForEach @(
        @{ Target = 'SPE_E3' }
        @{ Target = 'Microsoft_365_E3_(no_Teams)' }
    ) {
        $prior = @{ 'NO_ACTIVITY' = @(New-GdPrior -Tag 'NO_ACTIVITY' -Savings 100.00 -Tier 1 -Meta @{ NoActRightsizeSave = [decimal]100.00; RightSizeTargetSku = $Target }) }
        $card = @(Get-Gd140Defender -Prior $prior)
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be (72.6d)
    }

    It 'ruling C CONTROL (savings-aware): beside a right-size that books nothing (<Why>) the consolidation stays at 72.60' -ForEach @(
        @{ Target = 'STANDARDPACK'; Why = 'a right-size to Office 365 E1 blocked by an archive, exact-zero hatch' }
        @{ Target = 'SPE_E3';       Why = 'a Cloud PC seat with no cheaper suite to offer' }
        @{ Target = '';             Why = 'nothing stamped: the Savings test comes before the target is read' }
    ) {
        $meta = @{ NoActRightsizeSave = [decimal]0 }
        if ($Target) { $meta['RightSizeTargetSku'] = $Target }
        $prior = @{ 'NO_ACTIVITY' = @(New-GdPrior -Tag 'NO_ACTIVITY' -Savings 0 -Tier 1 -Meta $meta) }
        $card = @(Get-Gd140Defender -Prior $prior)
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be (72.6d)
    }

    It 'CONTROL (scoped to the arm): the security-gap card still renders beside a booked removal, with its retained-licence note' {
        $s = New-GdSeat -Shape 'nonGuestActive' -Skus @('EXCHANGESTANDARD', 'O365_BUSINESS')
        $note = '*A separate assessment already proposes removing or converting this account''s license -- the options below apply only if the account is retained with its own license.*'
        $plain = @(Invoke-GdDef -DefTag 'SECURITY_GAP' -Seat $s -Prior @{} | Where-Object { $_.Tag -eq 'SECURITY_GAP' })
        $plain.Count | Should -Be 1
        [string]$plain[0].Text | Should -Not -BeLike $note
        $beside = @(Invoke-GdDef -DefTag 'SECURITY_GAP' -Seat $s -Prior @{ 'DORMANT' = @(New-GdPrior -Tag 'DORMANT' -Savings 206.40 -Tier 1) } |
            Where-Object { $_.Tag -eq 'SECURITY_GAP' })
        $beside.Count | Should -Be 1 -Because 'the security gap books nothing, so the full-removal term must not reach it'
        [string]$beside[0].Text | Should -BeLike $note
    }
}

Describe '140''s Defender consolidation stands down beside a booked full removal and a booked right-size to Office 365 E1 -- grid seats through every scenario' {
    It 'beside <Claim> on <Shape> the row stays at 673.44 and the Savings Breakdown no longer lists the consolidation' -ForEach @(
        @{ Shape = 'dormantArchiveMeasured'; Claim = 'DORMANT' }
        @{ Shape = 'gDormant';               Claim = 'DORMANT' }
        @{ Shape = 'nonGuestDormantAdmin';   Claim = 'DORMANT_ADMIN' }
        @{ Shape = 'gNever';                 Claim = 'NEVER_SIGNED_IN' }
    ) {
        $r = Invoke-GdSeat -Shape $Shape -Skus $script:gdDefenderStack
        $claimRecs = @(Get-GdBooked $r.Recs $Claim)
        $claimRecs.Count | Should -Be 1 -Because 'the seat has to book the removal for this to prove anything'
        $claimRecs[0].Savings | Should -Be (673.44d)
        $claimRecs[0].Tier | Should -Be 1
        @(Get-GdRecs $r.Recs 'DEFENDER_REVIEW').Count | Should -Be 0
        (Get-GdRowSavings $r.Row) | Should -Be (673.44d) -Because 'the Tier-1 removal already replaced the sum; the row does not move'
        [string]$r.Row.'Savings Breakdown' | Should -Not -BeLike '*DEFENDER_REVIEW*'
        [string]$r.Row.'Savings Breakdown' | Should -BeLike "*$(Format-GdSlice $Claim 673.44)*"
    }

    It 'CONTROL (an active member): with no removal the consolidation books 72.60 on the same stack' {
        $r = Invoke-GdSeat -Shape 'nonGuestActive' -Skus $script:gdDefenderStack
        $card = @(Get-GdBooked $r.Recs 'DEFENDER_REVIEW')
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be (72.6d)
    }

    It 'PIN (ruling C): beside 050''s booked right-size to Office 365 E1 the consolidation stands down, and the row is the right-size''s exact figure' {
        $r = Invoke-GdSeat -Shape 'nonGuestNoAct' -Skus $script:gdDefenderStack
        $noAct = @(Get-GdRecs $r.Recs 'NO_ACTIVITY')
        $noAct.Count | Should -Be 1
        $noAct[0].Metadata.ContainsKey('NoActRightsizeSave') | Should -BeTrue -Because 'non-vacuity: this is the right-size arm, not the flat removal'
        $noAct[0].Savings | Should -Be (371.64d)
        $noAct[0].Metadata['RightSizeTargetSku'] | Should -Be 'STANDARDPACK' -Because 'the stamp is what 140 reads to tell a base the Defender Suite still sits on from one it cannot'
        @(Get-GdRecs $r.Recs 'DEFENDER_REVIEW').Count | Should -Be 0 -Because 'the Defender Suite attaches to the E3 base this right-size replaces; the card used to book 72.60 beside it'
        (Get-GdRowSavings $r.Row) | Should -Be (371.64d)
        [string]$r.Row.'Savings Breakdown' | Should -Not -BeLike '*DEFENDER_REVIEW*'
    }

    It 'CONTROL (a right-size that books nothing): with an archive blocking the Office 365 E1 step the consolidation stays at 72.60' {
        $r = Invoke-GdSeat -Shape 'nonGuestNoAct' -Skus $script:gdDefenderStack -Override @{ HasArchiveMailbox = $true; ArchiveStatus = 'Active' }
        $noAct = @(Get-GdRecs $r.Recs 'NO_ACTIVITY')
        $noAct.Count | Should -Be 1
        $noAct[0].Savings | Should -Be ([decimal]0) -Because 'non-vacuity: the archive blocks the step, so this right-size books nothing'
        (ConvertTo-StableDecimal $noAct[0].Metadata['NoActRightsizeSave']) | Should -Be ([decimal]0)
        $noAct[0].Metadata['RightSizeTargetSku'] | Should -Be 'STANDARDPACK' -Because 'it still names the licence it would have proposed, which the booked check comes before'
        $card = @(Get-GdBooked $r.Recs 'DEFENDER_REVIEW')
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be (72.6d)
    }
}

# 050's right-size arms stamp the licence they propose (2026-10-09, owner ruling C), on EVERY arm that stamps the
# hatch -- the Office 365 E1 step (booked, blocked, apps report unread, hold unverifiable, target unpriced) and the
# Cloud PC step (booked, apps report unread, no cheaper suite to offer) -- and 140 reads the stamp. Each case is the
# real NO_ACTIVITY Evaluate on a grid shape; the Cloud PC stacks are not grid stacks (the grid holds one, whose
# step books nothing), so the case builds the seat from the shape and its own stack.
Describe '050''s right-size arms stamp the licence they propose, and 140 reads the real stamp -- grid shape, the real Evaluate' {
    It '<Arm>: the card stamps <Target> (books money: <Books>)' -ForEach @(
        @{ Arm = 'Office 365 E1 step, booked';                       Skus = @('SPE_E3');                           Archive = $false; NoApps = $false; NoExo = $false; Unpriced = @();               Target = 'STANDARDPACK';            Books = $true }
        @{ Arm = 'Office 365 E1 step, no-Teams edition, booked';     Skus = @('Microsoft_365_E3_(no_Teams)');      Archive = $false; NoApps = $false; NoExo = $false; Unpriced = @();               Target = 'Office_365_E1_(no_Teams)'; Books = $true }
        @{ Arm = 'Office 365 E1 step, blocked by an archive';        Skus = @('SPE_E3');                           Archive = $true;  NoApps = $false; NoExo = $false; Unpriced = @();               Target = 'STANDARDPACK';            Books = $false }
        @{ Arm = 'Office 365 E1 step, Microsoft 365 Apps report unread'; Skus = @('SPE_E3');                       Archive = $false; NoApps = $true;  NoExo = $false; Unpriced = @();               Target = 'STANDARDPACK';            Books = $false }
        @{ Arm = 'Office 365 E1 step, hold unverifiable';            Skus = @('SPE_E3');                           Archive = $false; NoApps = $false; NoExo = $true;  Unpriced = @();               Target = 'STANDARDPACK';            Books = $false }
        @{ Arm = 'Office 365 E1 step, target unpriced';              Skus = @('SPE_E3');                           Archive = $false; NoApps = $false; NoExo = $false; Unpriced = @('STANDARDPACK'); Target = 'STANDARDPACK';            Books = $false }
        @{ Arm = 'Cloud PC step, booked';                            Skus = @('SPE_E5', 'CPC_E_2C_8GB_128GB');     Archive = $false; NoApps = $false; NoExo = $false; Unpriced = @();               Target = 'SPE_E3';                  Books = $true }
        @{ Arm = 'Cloud PC step, Microsoft 365 Apps report unread';  Skus = @('SPE_E5', 'CPC_E_2C_8GB_128GB');     Archive = $false; NoApps = $true;  NoExo = $false; Unpriced = @();               Target = 'SPE_E3';                  Books = $false }
        @{ Arm = 'Cloud PC step, no cheaper suite to offer';         Skus = @('SPE_E3', 'CPC_E_2C_8GB_128GB');     Archive = $false; NoApps = $false; NoExo = $false; Unpriced = @();               Target = 'SPE_E3';                  Books = $false }
    ) {
        $override = @{}
        if ($Archive) { $override['HasArchiveMailbox'] = $true; $override['ArchiveStatus'] = 'Active' }
        $seat = New-GdSeat -Shape 'nonGuestNoAct' -Skus $Skus -Override $override
        if ($NoApps) { $seat.Tenant.AvailableData = @($seat.Tenant.AvailableData | Where-Object { $_ -ne 'M365AppUsageData' }) }
        if ($NoExo) { $seat.Tenant.ExoConnected = $false }
        $evaluate = { @(Invoke-GdDef -DefTag 'NO_ACTIVITY' -Seat $seat -Prior @{} | Where-Object { $_.Tag -eq 'NO_ACTIVITY' }) }
        $cards = if (@($Unpriced).Count -gt 0) { Invoke-GdWithoutPrices -Skus $Unpriced -Body $evaluate } else { & $evaluate }
        @($cards).Count | Should -Be 1
        $cards[0].Metadata.ContainsKey('NoActRightsizeSave') | Should -BeTrue -Because 'non-vacuity: this is a right-size arm, not the flat removal'
        $cards[0].Metadata['RightSizeTargetSku'] | Should -Be $Target
        if ($Books) {
            $cards[0].Savings | Should -BeGreaterThan 0
            (ConvertTo-StableDecimal $cards[0].Metadata['NoActRightsizeSave']) | Should -Be $cards[0].Savings
        } else {
            $cards[0].Savings | Should -Be 0
        }
    }

    It 'the stamp as the Cloud PC arm really writes it is one 140 reads as an E3 base: the consolidation stays beside the real card' {
        $cpcSeat = New-GdSeat -Shape 'nonGuestNoAct' -Skus @('SPE_E5', 'CPC_E_2C_8GB_128GB')
        $realCard = @(Invoke-GdDef -DefTag 'NO_ACTIVITY' -Seat $cpcSeat -Prior @{} | Where-Object { $_.Tag -eq 'NO_ACTIVITY' })
        $realCard.Count | Should -Be 1
        $realCard[0].Savings | Should -BeGreaterThan 0 -Because 'non-vacuity: the card has to be a booked right-size'
        $defenderSeat = New-GdSeat -Shape 'nonGuestActive' -Skus $script:gdDefenderStack
        $card = @(Invoke-GdDef -DefTag 'SECURITY_GAP' -Seat $defenderSeat -Prior @{ 'NO_ACTIVITY' = $realCard } | Where-Object { $_.Tag -eq 'DEFENDER_REVIEW' })
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be (72.6d)
    }
}

# The same-seat guard's new stacks found the three cards booking beside three more whole-account routes
# that run first and that none of them read: 020's shared-mailbox removal (all three), 030/040's
# conversion to a shared mailbox (220 only -- 175 and 140 read it through their full-removal helpers),
# and 025's whole-account downgrade of a retained shared mailbox (140 only -- 175 and 220 net its
# stamp per SKU already). Closed in the same round, savings-aware.
Describe 'The three cards stand down beside the other whole-account routes the same-seat guard found -- the real Evaluate with hand-built earlier cards' {
    BeforeAll {
        $script:gdSeatPbi      = New-GdSeat -Shape 'nonGuestActive' -Skus $script:gdPbiStack
        $script:gdSeatVisio    = New-GdSeat -Shape 'nonGuestActive' -Skus $script:gdVisioStack
        $script:gdSeatDefender = New-GdSeat -Shape 'nonGuestActive' -Skus $script:gdDefenderStack
        function script:Get-GdCardFig {
            param([string]$DefTag, [string]$Card, $Seat, [hashtable]$Prior)
            return @(Invoke-GdDef -DefTag $DefTag -Seat $Seat -Prior $Prior | Where-Object { $_.Tag -eq $Card -and $_.Savings -gt 0 })
        }
        $script:gdCards = @(
            @{ DefTag = 'PBI_REVIEW';   Card = 'PBI_OVERLAP';     Seat = $script:gdSeatPbi;      Fig = 145.20 }
            @{ DefTag = 'VISIO_SEEDED'; Card = 'VISIO_SEEDED';    Seat = $script:gdSeatVisio;    Fig = 51.60 }
            @{ DefTag = 'SECURITY_GAP'; Card = 'DEFENDER_REVIEW'; Seat = $script:gdSeatDefender; Fig = 72.60 }
        )
    }

    It 'SHARED_MAILBOX: each card stands down beside 020''s booked removal (either arm) and stays beside a SHARED_MAILBOX card at 0' {
        $script:gdCards.Count | Should -Be 3 -Because 'non-vacuity: the loop below must visit all three cards'
        foreach ($c in $script:gdCards) {
            $seat = $c.Seat
            @(Get-GdCardFig -DefTag $c.DefTag -Card $c.Card -Seat $seat -Prior @{})[0].Savings | Should -Be ((ConvertTo-StableDecimal $c.Fig)) -Because "$($c.Card) books with no earlier card"
            foreach ($arm in @(@{ Tier = 1; Savings = (ConvertTo-StableDecimal $seat.Ctx.AnnualCost) }, @{ Tier = 2; Savings = (ConvertTo-StableDecimal $seat.Ctx.AnnualCost) - 20.76 })) {
                $prior = @{ 'SHARED_MAILBOX' = @(New-GdPrior -Tag 'SHARED_MAILBOX' -Savings $arm.Savings -Tier $arm.Tier) }
                @(Get-GdCardFig -DefTag $c.DefTag -Card $c.Card -Seat $seat -Prior $prior).Count | Should -Be 0 -Because "$($c.Card) beside the Tier-$($arm.Tier) arm"
            }
            $zero = @{ 'SHARED_MAILBOX' = @(New-GdPrior -Tag 'SHARED_MAILBOX' -Savings 0 -Tier 2) }
            @(Get-GdCardFig -DefTag $c.DefTag -Card $c.Card -Seat $seat -Prior $zero)[0].Savings | Should -Be ((ConvertTo-StableDecimal $c.Fig)) -Because "$($c.Card) stays beside a card at 0"
        }
    }

    It 'SHARED_MAILBOX: 175''s Path 2 add-on swap and Path 4 capacity review go with their paths too, and stay beside a card at 0' {
        $p2 = New-GdSeat -Shape 'nonGuestActive' -Skus @('SPE_E5', 'PBI_PREMIUM_PER_USER')
        $p4 = New-GdSeat -Shape 'nonGuestActive' -Skus @('SPE_E3', 'PBI_PREMIUM_PER_USER')
        $p4.Tenant.HasPbiPremiumCapacity = $true
        $booked = @{ 'SHARED_MAILBOX' = @(New-GdPrior -Tag 'SHARED_MAILBOX' -Savings 100.00 -Tier 1) }
        $zero   = @{ 'SHARED_MAILBOX' = @(New-GdPrior -Tag 'SHARED_MAILBOX' -Savings 0 -Tier 2) }
        foreach ($prior in @(@{}, $zero)) {
            @(Invoke-GdDef -DefTag 'PBI_REVIEW' -Seat $p2 -Prior $prior | Where-Object { $_.Tag -eq 'PBI_OVERLAP' })[0].Savings | Should -Be (147.6d)
            $review = @(Invoke-GdDef -DefTag 'PBI_REVIEW' -Seat $p4 -Prior $prior)
            $review.Count | Should -Be 1
            [string]$review[0].Text | Should -BeLike 'Tenant subscriptions include Power BI Premium capacity*'
        }
        @(Invoke-GdDef -DefTag 'PBI_REVIEW' -Seat $p2 -Prior $booked).Count | Should -Be 0
        @(Invoke-GdDef -DefTag 'PBI_REVIEW' -Seat $p4 -Prior $booked).Count | Should -Be 0
    }

    It 'SHARED_MBX_CANDIDATE: 220 stands down beside a booked conversion and stays beside a hedged one at 0' {
        @(Get-GdCardFig -DefTag 'VISIO_SEEDED' -Card 'VISIO_SEEDED' -Seat $script:gdSeatVisio -Prior @{ 'SHARED_MBX_CANDIDATE' = @(New-GdPrior -Tag 'SHARED_MBX_CANDIDATE' -Savings 204.48 -Tier 1) }).Count |
            Should -Be 0
        @(Get-GdCardFig -DefTag 'VISIO_SEEDED' -Card 'VISIO_SEEDED' -Seat $script:gdSeatVisio -Prior @{ 'SHARED_MBX_CANDIDATE' = @(New-GdPrior -Tag 'SHARED_MBX_CANDIDATE' -Savings 0 -Tier 2) })[0].Savings |
            Should -Be (51.6d)
    }

    It 'NON_HUMAN_PREMIUM: 140 stands down where 025''s booked downgrade stamps the add-ons, SKU-precise' {
        $all = [string[]]$script:gdDefenderStack
        $stamped = @{ 'NON_HUMAN_PREMIUM' = @(New-GdPrior -Tag 'NON_HUMAN_PREMIUM' -Savings 590.64 -Meta @{ FlaggedSkus = $all }) }
        @(Get-GdCardFig -DefTag 'SECURITY_GAP' -Card 'DEFENDER_REVIEW' -Seat $script:gdSeatDefender -Prior $stamped).Count | Should -Be 0
        # CONTROL (SKU-precise): a claim naming only the suite leaves the add-ons, and the consolidation, live.
        $suiteOnly = @{ 'NON_HUMAN_PREMIUM' = @(New-GdPrior -Tag 'NON_HUMAN_PREMIUM' -Savings 393.24 -Meta @{ FlaggedSkus = [string[]]@('SPE_E3') }) }
        @(Get-GdCardFig -DefTag 'SECURITY_GAP' -Card 'DEFENDER_REVIEW' -Seat $script:gdSeatDefender -Prior $suiteOnly)[0].Savings | Should -Be (72.6d)
    }
}

Describe 'The three cards stand down beside the other whole-account routes -- grid seats through every scenario' {
    It 'SHARED_MAILBOX on <Shape> (<Arm>): <Card> stands down and the row is the shared-mailbox route, <Route>' -ForEach @(
        @{ Shape = 'gSharedMbx';    Arm = 'Tier 1, the whole licence'; Card = 'PBI_OVERLAP';     Stack = @('SPE_E3', 'POWER_BI_PRO', 'PBI_PREMIUM_PER_USER');                         Route = 870.84; Tier = 1 }
        @{ Shape = 'gSharedMbx';    Arm = 'Tier 1, the whole licence'; Card = 'VISIO_SEEDED';    Stack = @('O365_BUSINESS_PREMIUM', 'VISIOONLINE_PLAN1');                             Route = 204.48; Tier = 1 }
        @{ Shape = 'gSharedMbx';    Arm = 'Tier 1, the whole licence'; Card = 'DEFENDER_REVIEW'; Stack = @('SPE_E3', 'MDATP_XPLAT', 'THREAT_INTELLIGENCE', 'ATA', 'ADALLOM_STANDALONE'); Route = 673.44; Tier = 1 }
        @{ Shape = 'gSharedMbxMdo'; Arm = 'Tier 2, MDO P1 kept';       Card = 'PBI_OVERLAP';     Stack = @('SPE_E3', 'POWER_BI_PRO', 'PBI_PREMIUM_PER_USER');                         Route = 850.08; Tier = 2 }
        @{ Shape = 'gSharedMbxMdo'; Arm = 'Tier 2, MDO P1 kept';       Card = 'VISIO_SEEDED';    Stack = @('O365_BUSINESS_PREMIUM', 'VISIOONLINE_PLAN1');                             Route = 183.72; Tier = 2 }
        @{ Shape = 'gSharedMbxMdo'; Arm = 'Tier 2, MDO P1 kept';       Card = 'DEFENDER_REVIEW'; Stack = @('SPE_E3', 'MDATP_XPLAT', 'THREAT_INTELLIGENCE', 'ATA', 'ADALLOM_STANDALONE'); Route = 652.68; Tier = 2 }
    ) {
        $r = Invoke-GdSeat -Shape $Shape -Skus $Stack
        $shared = @(Get-GdBooked $r.Recs 'SHARED_MAILBOX')
        $shared.Count | Should -Be 1
        $shared[0].Savings | Should -Be ((ConvertTo-StableDecimal $Route))
        $shared[0].Tier | Should -Be $Tier
        @(Get-GdRecs $r.Recs $Card).Count | Should -Be 0
        (Get-GdRowSavings $r.Row) | Should -Be ((ConvertTo-StableDecimal $Route)) -Because 'on the Tier-2 arm the card summed past it to the licence cost before'
        [string]$r.Row.'Savings Breakdown' | Should -Be (Format-GdSlice 'SHARED_MAILBOX' $Route)
    }

    It 'NON_HUMAN_PREMIUM on <Shape>: the consolidation stands down and the row is 025''s downgrade, <Route> (was <Was>)' -ForEach @(
        @{ Shape = 'nonGuestSharedMbxBig';    Route = 590.64d; Was = 663.24d }
        @{ Shape = 'nonGuestSharedMbxBigMdo'; Route = 569.88d; Was = 642.48d }
    ) {
        $r = Invoke-GdSeat -Shape $Shape -Skus $script:gdDefenderStack
        $nhp = @(Get-GdBooked $r.Recs 'NON_HUMAN_PREMIUM')
        $nhp.Count | Should -Be 1
        $nhp[0].Savings | Should -Be ((ConvertTo-StableDecimal $Route))
        @($nhp[0].Metadata['FlaggedSkus']) | Should -Contain 'ATA' -Because 'non-vacuity: 025 stamps the add-ons it prices'
        @(Get-GdRecs $r.Recs 'DEFENDER_REVIEW').Count | Should -Be 0
        (Get-GdRowSavings $r.Row) | Should -Be ((ConvertTo-StableDecimal $Route))
        ((ConvertTo-StableDecimal $Route) + 72.6d) | Should -Be ((ConvertTo-StableDecimal $Was)) -Because 'the row used to add the consolidation on top of a figure that already contains the add-ons'
    }
}

# 175's overlap standing down beside a booked guest review RELEASED 178-PowerBiPpuActivityReview on
# the PPU-beside-a-suite-Pro shape (the PR #255 rule): 178 books its own figure less what 175 Path 2's
# swap already counts, so with Path 2 gone it booked its whole figure beside the guest review -- 104.40
# beside 940.08 on a 982.08 stack, measured on a probe of guest seats carrying a Power BI activity log
# (the shipped grid has none). It already booked beside the guest review wherever 175 had not fired.
# 178 now stands down beside a booked guest review, savings-aware, like its legacy-protocol and
# forwarding stand-downs.
Describe '178 -- the consumer 175''s stand-down released -- stands down beside a booked guest review' {
    It 'a guest Power BI viewer on <Stack>: no Premium Per User card beside the guest review, and the row is its route, <Guest>' -ForEach @(
        @{ Stack = @('SPE_E5', 'PBI_PREMIUM_PER_USER'); Guest = 940.08 }
        @{ Stack = @('SPE_E3', 'PBI_PREMIUM_PER_USER'); Guest = 683.64 }
    ) {
        $r = Invoke-GdSeat -Traits @('guest', 'active', 'pbiLogViewer') -Skus $Stack
        $guestRecs = @(Get-GdBooked $r.Recs 'GUEST_REVIEW')
        $guestRecs.Count | Should -Be 1
        $guestRecs[0].Savings | Should -Be ((ConvertTo-StableDecimal $Guest))
        @($r.Recs | Where-Object { $_.Tag -like 'PBI_PPU_*' }).Count | Should -Be 0
        @(Get-GdRecs $r.Recs 'PBI_OVERLAP').Count | Should -Be 0
        (Get-GdRowSavings $r.Row) | Should -Be ((ConvertTo-StableDecimal $Guest))
        [string]$r.Row.'Savings Breakdown' | Should -Be (Format-GdSlice 'GUEST_REVIEW' $Guest)
    }

    It 'CONTROL (the member twin): with no guest review 178 books its Premium Per User to Pro step, 104.40' {
        $r = Invoke-GdSeat -Traits @('active', 'pbiLogViewer') -Skus @('SPE_E3', 'PBI_PREMIUM_PER_USER')
        $card = @(Get-GdBooked $r.Recs 'PBI_PPU_TO_PRO')
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be (104.4d)
    }

    It 'savings-aware: the real Evaluate books 104.40 with no guest review and beside one at 0, and nothing beside a booked one' {
        $s = New-GdSeat -Traits @('guest', 'active', 'pbiLogViewer') -Skus @('SPE_E3', 'PBI_PREMIUM_PER_USER')
        foreach ($prior in @(@{}, @{ 'GUEST_REVIEW' = @(New-GdPrior -Tag 'GUEST_REVIEW' -Savings 0) })) {
            $card = @(Invoke-GdDef -DefTag 'PBI_PPU_SHELFWARE' -Seat $s -Prior $prior | Where-Object { $_.Savings -gt 0 })
            $card.Count | Should -Be 1
            $card[0].Tag | Should -Be 'PBI_PPU_TO_PRO'
            $card[0].Savings | Should -Be (104.4d)
        }
        @(Invoke-GdDef -DefTag 'PBI_PPU_SHELFWARE' -Seat $s -Prior @{ 'GUEST_REVIEW' = @(New-GdPrior -Tag 'GUEST_REVIEW' -Savings 1.00) }).Count | Should -Be 0
    }
}

# 176-PowerBiActivityRightsize books its Pro reclaim from the activity log (PBI_VIEWER_FREE for a view-only
# account on qualifying capacity, PBI_SHELFWARE for one with no events), and 125's guest review books
# replacing a licensed guest's whole stack, the standalone Power BI Pro included. The guest review's
# increment arm stamps no FlaggedSkus, so 176's SKU-precise defer never saw it: on Microsoft 365 E3 + Power BI
# Pro a guest with a mailbox read 579.24 beside 145.20 on a 621.24 stack (the row capped at the licence cost,
# 42.00 above the guest review's own route, the Exchange Online (Plan 1) mailbox it keeps), and the mailbox-less
# guest read the card beside the Tier-1 whole-account 621.24 (the Savings Breakdown summed past the row). The
# grid held no guest with an activity log, so no sweep saw it. 176 now stands down beside a booked guest review,
# savings-aware, like 175, 178 and 220. 177 needs no such term: it exits on a guest (the second Describe below).
Describe '176 -- the Power BI Pro reclaim -- stands down beside a booked guest review' {
    It '<Log> on Microsoft 365 E3 + Power BI Pro: the guest review is booked once, no 176 card, and the row is its route, <Row>' -ForEach @(
        @{ Log = 'a guest with a mailbox and a view-only log'; Traits = @('guest', 'active', 'pbiLogViewer'); Tier = 2; Guest = 579.24; Row = 579.24 }
        @{ Log = 'a guest with a mailbox and no events';       Traits = @('guest', 'active', 'pbiNoEvents');  Tier = 2; Guest = 579.24; Row = 579.24 }
        @{ Log = 'a mailbox-less guest with a view-only log';  Traits = @('guest', 'noMbx', 'pbiLogViewer');  Tier = 1; Guest = 621.24; Row = 621.24 }
    ) {
        $r = Invoke-GdSeat -Traits $Traits -Skus @('SPE_E3', 'POWER_BI_PRO')
        $guestRecs = @(Get-GdBooked $r.Recs 'GUEST_REVIEW')
        $guestRecs.Count | Should -Be 1
        $guestRecs[0].Tier | Should -Be $Tier
        $guestRecs[0].Savings | Should -Be ((ConvertTo-StableDecimal $Guest))
        @($r.Recs | Where-Object { $_.Tag -like 'PBI_*' }).Count | Should -Be 0
        $r.Annual | Should -Be (621.24d)
        (Get-GdRowSavings $r.Row) | Should -Be ((ConvertTo-StableDecimal $Row))
        [string]$r.Row.'Savings Breakdown' | Should -Not -BeLike '*PBI_*'
        [string]$r.Row.'Savings Breakdown' | Should -BeLike "*$(Format-GdSlice 'GUEST_REVIEW' $Guest)*"
    }

    It 'CONTROL (the member twin): with no guest review the same log books the card, <Card> at 145.20' -ForEach @(
        @{ Traits = @('active', 'pbiLogViewer'); Card = 'PBI_VIEWER_FREE' }
        @{ Traits = @('active', 'pbiNoEvents');  Card = 'PBI_SHELFWARE' }
    ) {
        $r = Invoke-GdSeat -Traits $Traits -Skus @('SPE_E3', 'POWER_BI_PRO')
        @(Get-GdRecs $r.Recs 'GUEST_REVIEW').Count | Should -Be 0
        # Not $card: PowerShell names are case-insensitive, and that would overwrite $Card above.
        $cardRecs = @(Get-GdBooked $r.Recs $Card)
        $cardRecs.Count | Should -Be 1
        $cardRecs[0].Savings | Should -Be (145.2d)
        (Get-GdRowSavings $r.Row) | Should -Be (145.2d)
    }

    It 'CONTROL (an author): 176 gives an author no card, so the guest review is the whole row with or without the stand-down' {
        $r = Invoke-GdSeat -Traits @('guest', 'active', 'pbiLogAuthor') -Skus @('SPE_E3', 'POWER_BI_PRO')
        $guestRecs = @(Get-GdBooked $r.Recs 'GUEST_REVIEW')
        $guestRecs.Count | Should -Be 1
        $guestRecs[0].Savings | Should -Be (579.24d)
        @($r.Recs | Where-Object { $_.Tag -like 'PBI_*' }).Count | Should -Be 0
        (Get-GdRowSavings $r.Row) | Should -Be (579.24d)
    }

    It 'savings-aware: every arm books with no guest review and beside one at 0, and stands down beside a booked one (<Arm>)' -ForEach @(
        @{ Arm = 'a view-only account on F64';        Traits = @('guest', 'active', 'pbiLogViewer'); Card = 'PBI_VIEWER_FREE';    Savings = 145.20; Truncate = $false; Shared = $false }
        @{ Arm = 'no events on a complete log';       Traits = @('guest', 'active', 'pbiNoEvents');  Card = 'PBI_SHELFWARE';      Savings = 145.20; Truncate = $false; Shared = $false }
        @{ Arm = 'no events on a truncated log';      Traits = @('guest', 'active', 'pbiNoEvents');  Card = 'PBI_SHELFWARE';      Savings = 0;      Truncate = $true;  Shared = $false }
        @{ Arm = 'a viewer of a shared workspace';    Traits = @('guest', 'active', 'pbiLogViewer'); Card = 'PBI_VIEWER_BLOCKED'; Savings = 0;      Truncate = $false; Shared = $true }
    ) {
        $s = New-GdSeat -Traits $Traits -Skus @('SPE_E3', 'POWER_BI_PRO')
        # The grid's workspace allows free viewers (qualifying capacity); the blocked arm needs the
        # viewer's workspace to be shared capacity instead, and the truncated arm an incomplete log.
        if ($Shared) { foreach ($ws in @($s.Tenant.PbiWorkspaceMap.Keys)) { $s.Tenant.PbiWorkspaceMap[$ws].AllowsFreeViewers = $false; $s.Tenant.PbiWorkspaceMap[$ws].Sku = 'Pro' } }
        if ($Truncate) { $s.Tenant.PbiActivityComplete = $false }
        $zero = @{ 'GUEST_REVIEW' = @(New-GdPrior -Tag 'GUEST_REVIEW' -Savings 0) }
        foreach ($prior in @(@{}, $zero)) {
            # Not $card: PowerShell names are case-insensitive, and that would overwrite $Card above.
            $armRecs = @(Invoke-GdDef -DefTag 'PBI_SHELFWARE' -Seat $s -Prior $prior)
            $armRecs.Count | Should -Be 1 -Because 'non-vacuity: the arm has to be live for the stand-down to mean anything'
            $armRecs[0].Tag | Should -Be $Card
            $armRecs[0].Savings | Should -Be ((ConvertTo-StableDecimal $Savings))
        }
        @(Invoke-GdDef -DefTag 'PBI_SHELFWARE' -Seat $s -Prior @{ 'GUEST_REVIEW' = @(New-GdPrior -Tag 'GUEST_REVIEW' -Savings 1.00) }).Count |
            Should -Be 0 -Because 'a booked guest review stands every arm down, the Savings-0 ones included'
    }
}

# 177-PowerBiUnlicensedConsumer accuses an enabled human account that consumed Power BI content without a
# Power BI licence, and books a compliance cost -- but it exits on a guest (a guest's Pro can come from its
# home tenant, which this audit cannot see; guests are counted in a tenant row instead), and 125 is the guest
# scenario (it exits on a non-guest), so the two never meet on one seat. These pins fail if the exit goes:
# the licence-gap card would then sit beside a guest review's removal of the very licence stack it asks the
# reader to add to.
Describe '177 -- the Power BI licence-gap card exits on a guest, so it never sits beside a guest review' {
    It 'a guest author holding no Power BI licence: the guest review books and the licence-gap card is not raised' {
        $r = Invoke-GdSeat -Traits @('guest', 'active', 'pbiLogAuthor') -Skus @('SPE_E3')
        $guestRecs = @(Get-GdBooked $r.Recs 'GUEST_REVIEW')
        $guestRecs.Count | Should -Be 1 -Because 'non-vacuity: the seat has to carry a booked guest review'
        @(Get-GdRecs $r.Recs 'PBI_UNLICENSED_CONSUMER').Count | Should -Be 0
        (ConvertTo-StableDecimal $r.Row.'Estimated Compliance Cost (EUR)') | Should -Be ([decimal]0) -Because 'no compliance cost is put forward beside the removal of the licence stack'
    }

    It 'CONTROL (the member twin): the same log raises the card, Tier 3, at the Pro price as a compliance cost' {
        $r = Invoke-GdSeat -Traits @('active', 'pbiLogAuthor') -Skus @('SPE_E3')
        $card = @(Get-GdRecs $r.Recs 'PBI_UNLICENSED_CONSUMER')
        $card.Count | Should -Be 1
        $card[0].Tier | Should -Be 3
        $card[0].Savings | Should -Be ([decimal]0)
        $card[0].ComplianceCost | Should -Be (145.2d)
    }

    It 'the real Evaluate: a guest is outside it whatever the earlier cards say, and the member is accused on the same fixture' {
        $guestSeat = New-GdSeat -Traits @('guest', 'active', 'pbiLogAuthor') -Skus @('SPE_E3')
        $memberSeat = New-GdSeat -Traits @('active', 'pbiLogAuthor') -Skus @('SPE_E3')
        $priors = @(
            @{}
            @{ 'GUEST_REVIEW' = @(New-GdPrior -Tag 'GUEST_REVIEW' -Savings 0) }
            @{ 'GUEST_REVIEW' = @(New-GdPrior -Tag 'GUEST_REVIEW' -Savings 579.24) }
        )
        foreach ($prior in $priors) {
            @(Invoke-GdDef -DefTag 'PBI_UNLICENSED_CONSUMER' -Seat $guestSeat -Prior $prior).Count | Should -Be 0
            @(Invoke-GdDef -DefTag 'PBI_UNLICENSED_CONSUMER' -Seat $memberSeat -Prior $prior).Count | Should -Be 1 -Because 'the exit is the guest field, not the log or the earlier cards'
        }
    }
}
