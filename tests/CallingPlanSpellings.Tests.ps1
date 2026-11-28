# CallingPlanSpellings.Tests.ps1 -- the six calling-plan part numbers the catalogue names but the calling-plan set
# never held (licence expert rulings of 2026-10-11, filed from the review of PR #356), and the code each one forces.
#
# Before: $callingPlanSkus (Helpers.psm1, SkuData.CallingPlanSkus) was a seven-spelling literal. A Teams Phone holder
# beside the pay-as-you-go plan, the 240-minute or the 120-minute (US) domestic plan, the Telstra plan or the legacy
# PSTN Usage plan read as "no Microsoft Calling Plan detected" (105's TEAMS_PHONE card), and none of them was ever
# priced as shelfware. Now:
#   - the set holds all thirteen spellings; two SUBSETS beside it name the pair that is consumption billing
#     (Communications Credits, the PSTN Usage plan: never shelfware, never a target) and the pair that grants a
#     number and 0 minutes (the two pay-as-you-go spellings);
#   - 105's route check reads a pay-as-you-go plan as a route only beside Communications Credits; held without
#     them, the Teams Phone card gets its own sentence (no outbound calling route), never "no calling plan";
#   - 105's shelfware loop prices the fixed per-user fees (pay-as-you-go 1.73, the 120-minute plan 5.20), never
#     the consumption pair, and reports a plan with no price row at Review with no figure instead of dropping it;
#   - the unmeasured-call-data hedge (Test-HoldsTelephonyLicence) and the Teams-dependent add-on note see the
#     pay-as-you-go spellings, which share no MCOPSTN prefix with the rest;
#   - 060's admin-safe list and 274's free co-hold list carry the PSTN Usage plan beside Communications Credits.
# Every fixture is synthetic (contoso.com); seats are built the way tools/SeatSweep.Worker.ps1 builds them. A scenario
# that stands down returns $null, and @(... Evaluate ...) of a null is ONE element: results are counted NON-NULL.
using module ..\modules\Classes.psm1

Set-StrictMode -Version Latest

Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking

BeforeAll {
    Set-StrictMode -Version Latest
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
    $script:cpRoot = (Resolve-Path "$PSScriptRoot\..").Path
    $script:cpSku = Initialize-SkuData -ScriptRoot $script:cpRoot -WarningAction SilentlyContinue
    $script:cpGrid = Import-PowerShellDataFile -Path "$PSScriptRoot\..\tools\SeatSweep.Grid.psd1" -SkipLimitCheck
    $script:cpScenarios = @(Import-Scenarios -Path "$PSScriptRoot\..\scenarios")
    $script:cpEur = [string][char]0x20AC

    $script:cpPayg   = 'Microsoft_Teams_Calling_Plan_pay_as_you_go_(country_zone_1)'
    $script:cpPaygUs = 'Microsoft_Teams_Calling_Plan_pay_as_you_go_(country_zone_1_US)'
    # The six spellings outside the old set, with the ruling each carries.
    $script:cpFixedFee    = @('MCOPSTN_6', 'MCOPSTN5_US', 'MCOPSTNEAU2')          # (b) fixed per-user fee, zero calls = shelfware
    $script:cpConsumption = @('MCOPSTNC', 'MCOPSTNPP')                             # (d)/(e) consumption billing, never shelfware
    $script:cpZeroMinute  = @($script:cpPayg, $script:cpPaygUs)                    # (a) a number and 0 minutes
    $script:cpOldSet      = @('MCOPSTN1', 'MCOPSTN2', 'MCOPSTN5', 'MCOPSTN_5', 'MCOPSTNC', 'MCOPSTN_1_GOV', 'MCOPSTN_2_GOV')
    $script:cpNewSix      = @($script:cpPayg, $script:cpPaygUs, 'MCOPSTN_6', 'MCOPSTN5_US', 'MCOPSTNEAU2', 'MCOPSTNPP')

    function script:Copy-CpValue {
        param($Value)
        if ($Value -is [hashtable]) {
            $copy = $Value.Clone()
            foreach ($key in @($Value.Keys)) { $copy[$key] = Copy-CpValue -Value $Value[$key] }
            return $copy
        }
        if ($Value -is [array]) { return , @($Value | ForEach-Object { Copy-CpValue -Value $_ }) }
        return $Value
    }
    # A grid seat: the shape's traits on the grid's Base, the stack's cost from the catalogue, the tenant from the grid
    # (with the PSTN axis on when -Pstn), -Calls domestic calls in the seat's own profile.
    function script:New-CpSeat {
        param([string]$Shape, [string[]]$Skus, [hashtable]$Override = @{}, [switch]$Pstn, [int]$Calls = 0)
        if (-not $script:cpGrid.Shapes.ContainsKey($Shape)) { throw "no grid shape '$Shape'" }
        $ctx = [UserContext]::new()
        foreach ($k in $script:cpGrid.Base.Keys) { $ctx.$k = $script:cpGrid.Base[$k] }
        foreach ($tn in @($script:cpGrid.Shapes[$Shape])) {
            $bag = $script:cpGrid.Traits[$tn]
            foreach ($k in $bag.Keys) {
                if ($k.StartsWith('_')) { throw "the harness does not model $k ($tn)" }
                $ctx.$k = $bag[$k]
            }
        }
        foreach ($k in $Override.Keys) { $ctx.$k = $Override[$k] }
        $ctx.SkuList = [string[]]$Skus
        $monthly = [decimal]0
        foreach ($s in $Skus) {
            if (Test-SkuIsTenantLevel -Sku $s -SkuData $script:cpSku) { continue }
            if (Test-SkuIsUnassessedApp -Sku $s -SkuData $script:cpSku) { continue }
            $monthly += [decimal](Get-SkuMonthlyPrice $s)
        }
        $ctx.MonthlyCost = [math]::Round($monthly, 2); $ctx.AnnualCost = [math]::Round($monthly * 12, 2)
        $ctx.LicenseFriendly = ($Skus -join '+')
        $ctx.EffectiveSkuSet = Get-LoaEffectiveSkuSet -SkuList $Skus -SuiteIncludes $script:cpSku.SuiteIncludes -DisabledPlans $null
        $ctx.Capabilities = Merge-UserCapabilities -SkuList $ctx.SkuList
        $ctx.UnknownSkus = @(Get-LoaUnknownSkus -SkuList $Skus -SkuData $script:cpSku)
        $ctx.HasUnknownSku = $ctx.UnknownSkus.Count -gt 0
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $tenant = @{}
        foreach ($k in $script:cpGrid.Tenant.Keys) { $tenant[$k] = Copy-CpValue -Value $script:cpGrid.Tenant[$k] }
        $tenant.SkuData = $script:cpSku; $tenant.TenantFamily = 'Enterprise'
        $tenant.Lookups = @{ Activations = @{} }; $tenant.UserLicenseOffTokensMap = @{}
        if ($Pstn) {
            $tenant.AvailableData = @($tenant.AvailableData) + 'PstnData'
            foreach ($k in $script:cpGrid.TenantWithPstn.Keys) { $tenant[$k] = Copy-CpValue -Value $script:cpGrid.TenantWithPstn[$k] }
            if ($Calls -gt 0) {
                $tenant.PstnCallProfile[$ctx.UPN].Domestic = $Calls
                $tenant.PstnCallProfile[$ctx.UPN].Total = $Calls
            }
        }
        return @{ Ctx = $ctx; Tenant = $tenant }
    }
    function script:Get-CpDefinition {
        param([string]$Tag)
        $found = @($script:cpScenarios | Where-Object { $_.Tag -eq $Tag })
        if ($found.Count -ne 1) { throw "expected one scenario definition tagged '$Tag', found $($found.Count)" }
        return $found[0]
    }
    function script:Invoke-CpEval {
        param([string]$Def, [string]$Shape, [string[]]$Skus, [hashtable]$Override = @{}, [hashtable]$Prior = @{}, [switch]$Pstn, [int]$Calls = 0)
        $definition = Get-CpDefinition -Tag $Def
        $seat = New-CpSeat -Shape $Shape -Skus $Skus -Override $Override -Pstn:$Pstn -Calls $Calls
        $out = @(& $definition.Evaluate $seat.Ctx $Prior $seat.Tenant | Where-Object { $null -ne $_ })
        foreach ($rec in $out) { if (-not $rec.Tag) { $rec.Tag = $definition.Tag } }
        return , $out
    }
    function script:Get-CpFlagged {
        param($Rec)
        if ($Rec.Metadata -and $Rec.Metadata.ContainsKey('FlaggedSkus')) { return @($Rec.Metadata['FlaggedSkus']) }
        return @()
    }
    # 105 on the active Teams Phone holder: the TEAMS_PHONE cards and the CALLING_PLAN_SHELFWARE cards, apart.
    function script:Get-CpPhoneCards {
        param([string[]]$Skus, [hashtable]$Override = @{}, [hashtable]$Prior = @{}, [switch]$Pstn, [int]$Calls = 0)
        $all = Invoke-CpEval -Def 'TEAMS_PHONE' -Shape 'nonGuestActive' -Skus $Skus -Override $Override -Prior $Prior -Pstn:$Pstn -Calls $Calls
        return @{
            Route     = @($all | Where-Object { $_.Tag -eq 'TEAMS_PHONE' })
            Shelfware = @($all | Where-Object { $_.Tag -eq 'CALLING_PLAN_SHELFWARE' })
        }
    }
}

Describe 'CallingPlanSpellings catalogue -- the calling-plan set holds the six spellings and names its two subsets' {
    It 'holds the seven old spellings and the six new ones, and nothing else' {
        $set = $script:cpSku.CallingPlanSkus
        $set | Should -Not -BeNullOrEmpty
        foreach ($s in ($script:cpOldSet + $script:cpNewSix)) { $set.Contains($s) | Should -BeTrue -Because "$s is a calling plan" }
        @($set).Count | Should -Be 13 -Because 'seven old spellings plus six new ones; a further spelling needs its own ruling'
    }

    It 'names the consumption pair and the zero-minute pair as subsets of the set, each exactly two spellings' {
        $consumption = $script:cpSku.CallingPlanConsumptionSkus
        $zero = $script:cpSku.CallingPlanZeroMinuteSkus
        @($consumption | Sort-Object) | Should -Be @($script:cpConsumption | Sort-Object)
        @($zero | Sort-Object) | Should -Be @($script:cpZeroMinute | Sort-Object)
        foreach ($s in @($consumption) + @($zero)) { $script:cpSku.CallingPlanSkus.Contains($s) | Should -BeTrue -Because "$s is a member of the set it subsets" }
        $consumption.Contains('mcopstnpp') | Should -BeTrue -Because 'the subsets compare case-insensitively like the set'
        $zero.Contains($script:cpPayg.ToLowerInvariant()) | Should -BeTrue
        foreach ($s in $script:cpFixedFee) {
            $consumption.Contains($s) | Should -BeFalse -Because "$s is a fixed per-user fee"
            $zero.Contains($s) | Should -BeFalse -Because "$s grants minutes"
        }
    }

    It 'resolves every new spelling to its catalogue name, and prices only the pay-as-you-go zone 1 plan' {
        foreach ($s in $script:cpNewSix) {
            (Resolve-SkuFriendlyName $s) | Should -Not -Be $s -Because "$s has a catalogue name"
        }
        [decimal](Get-SkuMonthlyPrice $script:cpPayg) | Should -Be ([decimal]1.73)
        # The owner's worklist: four of the six have no price row yet. When one is priced, its shelfware case below
        # moves from the no-figure arm to the booked arm -- this assertion is the reminder, not a rule.
        foreach ($s in @('MCOPSTN_6', 'MCOPSTN5_US', 'MCOPSTNEAU2', $script:cpPaygUs)) {
            $script:cpSku.MonthlyPrices.ContainsKey($s) | Should -BeFalse -Because "$s has no price row (owner worklist, PR body)"
        }
        $script:cpSku.MonthlyPrices.ContainsKey('MCOPSTNPP') | Should -BeFalse -Because 'the PSTN Usage plan is consumption billing; a 0.00 row is the owner''s call'
    }

    It 'the unmeasured-call-data hedge covers every spelling of the set, the pay-as-you-go ones included' {
        foreach ($s in $script:cpNewSix) {
            Test-HoldsTelephonyLicence -SkuList @($s) | Should -BeTrue -Because "$s is a calling plan, so unmeasured call data must hedge its holder"
        }
        Test-HoldsTelephonyLicence -SkuList @('SPB', $script:cpPayg) | Should -BeTrue
        Test-HoldsTelephonyLicence -SkuList @('Microsoft_Teams_Premium') | Should -BeFalse -Because 'a Teams add-on that is not a phone plan stays outside the hedge'
    }

    It 'the Teams-dependent add-on note names the pay-as-you-go plan beside a swap that removes Teams' {
        $note = Get-TeamsDependentAddonNote -SkuList @($script:cpPayg) -SkuData $script:cpSku
        $note | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName $script:cpPayg)))
        $note | Should -Match 'requires a Teams-capable base license'
        (Get-TeamsDependentAddonNote -SkuList @('VISIOCLIENT') -SkuData $script:cpSku) | Should -BeExactly '' -Because 'control: a licence outside every Teams family writes no note'
    }
}

Describe 'CallingPlanSpellings 105 route -- a pay-as-you-go plan without Communications Credits is no outbound route' {
    It 'Teams Phone beside the pay-as-you-go plan alone gets the zero-minute sentence, books nothing, at Review' {
        $cards = Get-CpPhoneCards -Skus @('SPE_E3', 'MCOEV', $script:cpPayg) -Pstn
        $cards.Route.Count | Should -Be 1
        $r = $cards.Route[0]
        $r.Savings | Should -Be 0
        $r.Confidence | Should -Be 'Review'
        $r.Tier | Should -Be 2
        $r.Text | Should -Match ([regex]::Escape("Teams Phone SKU assigned with $(Resolve-SkuFriendlyName $script:cpPayg) but no Communications Credits detected."))
        $r.Text | Should -Match 'grants a phone number and no calling minutes'
        $r.Text | Should -Match 'no outbound calling route'
        $r.Text | Should -Not -Match 'no Microsoft Calling Plan detected' -Because 'the plan is held; the sentence is about the missing credits, not a missing plan'
        $r.Text | Should -Match 'PSTN route check: 0 PSTN call records and 0 Direct Routing call records' -Because 'the authoritative route note still follows'
        $r.Text | Should -Not -Match 'If using Direct Routing' -Because 'the authoritative both-zero arm carries no hedge, as before'
    }

    It 'the US spelling of the pay-as-you-go plan reads the same way' {
        $cards = Get-CpPhoneCards -Skus @('SPE_E3', 'MCOEV', $script:cpPaygUs) -Pstn
        $cards.Route.Count | Should -Be 1
        $cards.Route[0].Text | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName $script:cpPaygUs)))
        $cards.Route[0].Text | Should -Match 'no outbound calling route'
    }

    It 'the same holder WITH Communications Credits reads as routed: no Teams Phone card' {
        $cards = Get-CpPhoneCards -Skus @('SPE_E3', 'MCOEV', $script:cpPayg, 'MCOPSTNC') -Pstn
        $cards.Route.Count | Should -Be 0 -Because 'the credits supply the minutes the plan lacks'
    }

    It 'the same holder beside a minute-granting plan reads as routed: no Teams Phone card' {
        $cards = Get-CpPhoneCards -Skus @('SPE_E3', 'MCOEV', $script:cpPayg, 'MCOPSTN1') -Pstn
        $cards.Route.Count | Should -Be 0
    }

    It 'each of the other four new spellings is a route on its own: no Teams Phone card beside Teams Phone' {
        foreach ($s in @('MCOPSTN_6', 'MCOPSTN5_US', 'MCOPSTNEAU2', 'MCOPSTNPP')) {
            $cards = Get-CpPhoneCards -Skus @('SPE_E3', 'MCOEV', $s) -Pstn
            $cards.Route.Count | Should -Be 0 -Because "$s is a calling plan (a minute tier, a carrier plan or pay-per-minute consumption), so the route is there"
        }
    }

    It 'CONTROL: Teams Phone alone keeps the "no Microsoft Calling Plan detected" sentence, and beside an old member keeps no card' {
        $alone = Get-CpPhoneCards -Skus @('SPE_E3', 'MCOEV') -Pstn
        $alone.Route.Count | Should -Be 1
        $alone.Route[0].Text | Should -Match '^Teams Phone SKU assigned but no Microsoft Calling Plan detected\.'
        $alone.Route[0].Text | Should -Not -Match 'Communications Credits'
        foreach ($s in @('MCOPSTN1', 'MCOPSTN2', 'MCOPSTN_5', 'MCOPSTNC')) {
            (Get-CpPhoneCards -Skus @('SPE_E3', 'MCOEV', $s) -Pstn).Route.Count | Should -Be 0 -Because "$s was always a route"
        }
    }

    It 'the pay-as-you-go plan without Teams Phone writes no Teams Phone card' {
        (Get-CpPhoneCards -Skus @('SPE_E3', $script:cpPayg) -Pstn).Route.Count | Should -Be 0
    }

    It 'without the PSTN call log the zero-minute card keeps the other-route hedge, asking about the credits' {
        $cards = Get-CpPhoneCards -Skus @('SPE_E3', 'MCOEV', $script:cpPayg)
        $cards.Route.Count | Should -Be 1
        $t = $cards.Route[0].Text
        $t | Should -Match 'no outbound calling route'
        $t | Should -Match ([regex]::Escape(' If using Direct Routing, Operator Connect, or Teams Phone Mobile, this is valid. If no other PSTN route is configured, review with the Teams administrator whether Communications Credits are needed.'))
        $t | Should -Not -Match 'If no PSTN route is configured, review with the Teams administrator\.' -Because 'that is the no-plan hedge; this holder has a plan'
        # CONTROL: the no-plan hedge is byte-identical to before on the same arm.
        $none = Get-CpPhoneCards -Skus @('SPE_E3', 'MCOEV')
        $none.Route[0].Text | Should -Match ([regex]::Escape('Teams Phone SKU assigned but no Microsoft Calling Plan detected. If using Direct Routing, Operator Connect, or Teams Phone Mobile, this is valid. If no PSTN route is configured, review with the Teams administrator.'))
    }

    It 'a proven live route on the zero-minute holder stands the card down exactly as it does without a plan' {
        $live = Get-CpPhoneCards -Skus @('SPE_E3', 'MCOEV', $script:cpPayg) -Pstn -Calls 5
        $live.Route.Count | Should -Be 0 -Because 'non-conference PSTN rows prove the line is in use; the card never contradicts the log'
        $control = Get-CpPhoneCards -Skus @('SPE_E3', 'MCOEV') -Pstn -Calls 5
        $control.Route.Count | Should -Be 0
    }

    It 'beside a dormancy finding the zero-minute card stays as the reclaim safety gate and carries the dormancy note' {
        $cards = Get-CpPhoneCards -Skus @('SPE_E3', 'MCOEV', $script:cpPayg) -Pstn -Calls 5 -Prior @{ DORMANT = @() }
        $cards.Route.Count | Should -Be 1
        $cards.Route[0].Text | Should -Match 'no outbound calling route'
        $cards.Route[0].Text | Should -Match 'also carries an activity-status finding'
    }

    It 'a shared mailbox or a room holding the zero-minute plan gets no Teams Phone card (the existing account-shape gate)' {
        (Get-CpPhoneCards -Skus @('SPE_E3', 'MCOEV', $script:cpPayg) -Pstn -Override @{ IsSharedMailbox = $true }).Route.Count | Should -Be 0
        (Get-CpPhoneCards -Skus @('SPE_E3', 'MCOEV', $script:cpPayg) -Pstn -Override @{ IsRoomOrEquipment = $true }).Route.Count | Should -Be 0
    }
}

Describe 'CallingPlanSpellings 105 shelfware -- fixed fees book, the consumption pair never prices, an unpriced plan is reported without a figure' {
    It 'books the pay-as-you-go fee at its annual price on authoritative zero PSTN calls, High, stamped on the plan' {
        $annual = [math]::Round([decimal](Get-SkuMonthlyPrice $script:cpPayg) * 12, 2)
        $annual | Should -Be ([decimal]20.76)
        $cards = Get-CpPhoneCards -Skus @('SPE_E3', 'MCOEV', $script:cpPayg) -Pstn
        $cards.Shelfware.Count | Should -Be 1
        $s = $cards.Shelfware[0]
        $s.Savings | Should -Be $annual
        $s.Confidence | Should -Be 'High'
        (Get-CpFlagged $s) | Should -Be @($script:cpPayg)
        $s.Text | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName $script:cpPayg)))
        $s.Text | Should -Match ([regex]::Escape('Annual cost: ' + $script:cpEur + $annual.ToString('N2', [cultureinfo]::InvariantCulture) + '.'))
    }

    It 'beside Communications Credits the fee is still the shelfware, and the credits are never a card' {
        $cards = Get-CpPhoneCards -Skus @('SPE_E3', 'MCOEV', $script:cpPayg, 'MCOPSTNC') -Pstn
        $cards.Shelfware.Count | Should -Be 1
        (Get-CpFlagged $cards.Shelfware[0]) | Should -Be @($script:cpPayg)
        $cards.Shelfware[0].Text | Should -Not -Match 'Communications Credits'
    }

    It 'the consumption pair never prices: Communications Credits and the PSTN Usage plan write no shelfware card, alone or together' {
        foreach ($skus in @(@('SPE_E3', 'MCOEV', 'MCOPSTNC'), @('SPE_E3', 'MCOEV', 'MCOPSTNPP'), @('SPE_E3', 'MCOEV', 'MCOPSTNC', 'MCOPSTNPP'))) {
            (Get-CpPhoneCards -Skus $skus -Pstn).Shelfware.Count | Should -Be 0 -Because "$($skus -join '+') holds consumption billing only (USD 0 idle)"
        }
        # Without the call log too: the fallback basis prices the same list.
        (Get-CpPhoneCards -Skus @('SPE_E3', 'MCOEV', 'MCOPSTNPP') -Override @{ Teams = $true; TeamsCalls = 0 }).Shelfware.Count | Should -Be 0
    }

    It 'a fixed-fee plan with no price row is reported at Review with no figure, naming the plan and the missing price' {
        foreach ($s in @('MCOPSTN_6', 'MCOPSTN5_US', 'MCOPSTNEAU2', $script:cpPaygUs)) {
            [decimal](Get-SkuMonthlyPrice $s) | Should -Be 0 -Because "non-vacuity: $s is unpriced today; once priced, move it to the booked case"
            $cards = Get-CpPhoneCards -Skus @('SPE_E3', 'MCOEV', $s) -Pstn
            $cards.Shelfware.Count | Should -Be 1 -Because "$s with zero calls is shelfware the reader must see, not a silent drop"
            $c = $cards.Shelfware[0]
            $c.Savings | Should -Be 0
            $c.Confidence | Should -Be 'Review'
            $c.Tier | Should -Be 2
            (Get-CpFlagged $c) | Should -Be @($s)
            $c.Text | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName $s) + ' assigned but 0 PSTN calls in 90d.'))
            $c.Text | Should -Match 'A savings figure is unavailable because this calling plan is not in the current price list'
            $c.Text | Should -Not -Match 'Annual cost' -Because 'no price, no cost sentence'
            $c.Text | Should -Not -Match ([regex]::Escape($script:cpEur)) -Because 'no euro figure of any kind on the unpriced card'
        }
    }

    It 'the unpriced plan on the unmeasured basis carries both the proxy caveat and the missing-price sentence, at Review with no figure' {
        $cards = Get-CpPhoneCards -Skus @('SPE_E3', 'MCOEV', 'MCOPSTN_6') -Override @{ Teams = $true; TeamsCalls = 0 }
        $cards.Shelfware.Count | Should -Be 1
        $c = $cards.Shelfware[0]
        $c.Savings | Should -Be 0
        $c.Confidence | Should -Be 'Review'
        $c.Text | Should -Match 'assigned but 0 Teams calls in the last 90 days\.'
        $c.Text | Should -Match 'not confirmed PSTN inactivity'
        $c.Text | Should -Match 'not in the current price list'
    }

    It 'the unpriced card obeys the same gates as the priced one: calls recorded, or a removal already claimed, and it is gone' {
        (Get-CpPhoneCards -Skus @('SPE_E3', 'MCOEV', 'MCOPSTN_6') -Pstn -Calls 3).Shelfware.Count | Should -Be 0 -Because 'three PSTN calls: the plan is in use'
        (Get-CpPhoneCards -Skus @('SPE_E3', 'MCOEV', 'MCOPSTN_6') -Pstn -Prior @{ DORMANT = @() }).Shelfware.Count | Should -Be 0 -Because 'a dormancy removal already claims the whole licence'
    }

    It 'CONTROL: the priced 120-minute plan books 62.40 at High exactly as before, and an old member beside a new one gives two cards' {
        $cards = Get-CpPhoneCards -Skus @('SPE_E5', 'MCOEV', 'MCOPSTN_5') -Pstn
        $cards.Shelfware.Count | Should -Be 1
        $cards.Shelfware[0].Savings | Should -Be ([decimal]62.40)
        $cards.Shelfware[0].Confidence | Should -Be 'High'
        $two = Get-CpPhoneCards -Skus @('SPE_E3', 'MCOEV', 'MCOPSTN_5', $script:cpPayg) -Pstn
        $two.Shelfware.Count | Should -Be 2
        @($two.Shelfware | ForEach-Object { @(Get-CpFlagged $_)[0] } | Sort-Object) | Should -Be @(@('MCOPSTN_5', $script:cpPayg) | Sort-Object)
        ($two.Shelfware | Measure-Object -Property Savings -Sum).Sum | Should -Be ([decimal]83.16)
    }
}

Describe 'CallingPlanSpellings 060 and 274 -- the PSTN Usage plan is a billing vehicle beside an admin or an unattended licence' {
    It '060 stays silent on an admin whose only other licence is the PSTN Usage plan, as it does for Communications Credits' {
        foreach ($s in @('MCOPSTNPP', 'MCOPSTNC')) {
            $recs = Invoke-CpEval -Def 'ADMIN_REVIEW' -Shape 'nonGuestActive' -Skus @('AAD_PREMIUM_P2', $s) -Override @{ IsAdmin = $true; AdminRoles = 'Global Administrator'; AdminRolesDisplay = 'Global Administrator' }
            $recs.Count | Should -Be 0 -Because "$s bears no productivity app"
        }
        $control = Invoke-CpEval -Def 'ADMIN_REVIEW' -Shape 'nonGuestActive' -Skus @('AAD_PREMIUM_P2', 'MCOPSTN1') -Override @{ IsAdmin = $true; AdminRoles = 'Global Administrator'; AdminRolesDisplay = 'Global Administrator' }
        $control.Count | Should -Be 1 -Because 'control: a licence outside the admin-safe list keeps the review'
    }

    It '274 reads the PSTN Usage plan as a free co-hold once it carries a 0.00 row, like Communications Credits; without the row it stays paid' {
        $def = Get-CpDefinition -Tag 'UNATTENDED_COHOLD'
        # Communications Credits: the 0.00 row is on file, so the unattended licence beside it is unattended-only (no co-hold card).
        $seatC = New-CpSeat -Shape 'nonGuestActive' -Skus @('SPE_E3_RPA1', 'MCOPSTNC')
        $script:cpSku.FreeSkuSet.Contains('MCOPSTNC') | Should -BeTrue -Because 'non-vacuity: the credits carry their 0.00 row'
        @(& $def.Evaluate $seatC.Ctx @{} $seatC.Tenant | Where-Object { $null -ne $_ -and $_.Tag -eq 'UNATTENDED_COHOLD' }).Count | Should -Be 0
        # The PSTN Usage plan with a 0.00 row (a copy of the catalogue, the row the owner may add): the same reading.
        $withRow = $script:cpSku.Clone()
        $withRow.FreeSkuSet = [System.Collections.Generic.HashSet[string]]::new([string[]]@(@($script:cpSku.FreeSkuSet) + 'MCOPSTNPP'), [System.StringComparer]::OrdinalIgnoreCase)
        $seatP = New-CpSeat -Shape 'nonGuestActive' -Skus @('SPE_E3_RPA1', 'MCOPSTNPP')
        $seatP.Tenant.SkuData = $withRow
        @(& $def.Evaluate $seatP.Ctx @{} $seatP.Tenant | Where-Object { $null -ne $_ -and $_.Tag -eq 'UNATTENDED_COHOLD' }).Count | Should -Be 0 -Because 'the plan is on the free co-hold list and reads free'
        # CONTROL: the same seat on the real catalogue (no row) is a paid co-hold, and so is a plan outside the list even with a row.
        $seatNoRow = New-CpSeat -Shape 'nonGuestActive' -Skus @('SPE_E3_RPA1', 'MCOPSTNPP')
        @(& $def.Evaluate $seatNoRow.Ctx @{} $seatNoRow.Tenant | Where-Object { $null -ne $_ -and $_.Tag -eq 'UNATTENDED_COHOLD' }).Count | Should -Be 1 -Because 'no 0.00 row: paid at an unknown price'
        $withRow2 = $script:cpSku.Clone()
        $withRow2.FreeSkuSet = [System.Collections.Generic.HashSet[string]]::new([string[]]@(@($script:cpSku.FreeSkuSet) + 'MCOPSTN1'), [System.StringComparer]::OrdinalIgnoreCase)
        $seatOut = New-CpSeat -Shape 'nonGuestActive' -Skus @('SPE_E3_RPA1', 'MCOPSTN1')
        $seatOut.Tenant.SkuData = $withRow2
        @(& $def.Evaluate $seatOut.Ctx @{} $seatOut.Tenant | Where-Object { $null -ne $_ -and $_.Tag -eq 'UNATTENDED_COHOLD' }).Count | Should -Be 1 -Because 'control: a row alone does not put a plan on the co-hold list'
    }

    It '160 treats the pay-as-you-go plan on a room as room-permitted, never as a removable non-room licence' {
        $room = Invoke-CpEval -Def 'ROOM_EQUIPMENT' -Shape 'roomPlain' -Skus @('Microsoft_Teams_Rooms_Pro', $script:cpPayg)
        @($room | Where-Object { $_.Text -match [regex]::Escape((Resolve-SkuFriendlyName $script:cpPayg)) }).Count | Should -Be 0 -Because 'a calling plan is permitted beside Teams Rooms (Learn: rooms-licensing)'
        $control = Invoke-CpEval -Def 'ROOM_EQUIPMENT' -Shape 'roomPlain' -Skus @('Microsoft_Teams_Rooms_Pro', 'VISIOCLIENT')
        @($control | Where-Object { $_.Text -match [regex]::Escape((Resolve-SkuFriendlyName 'VISIOCLIENT')) }).Count | Should -BeGreaterThan 0 -Because 'control: a non-room licence on the same room IS named'
    }
}
