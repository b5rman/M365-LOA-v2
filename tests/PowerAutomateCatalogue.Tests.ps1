# PowerAutomateCatalogue.Tests.ps1 -- the Power Automate licences on Microsoft's part numbers (2026-10-25, the follow-up of PR #370).
#
# Before: the catalogue's suiteIncludes read Power Apps Premium (POWERAPPS_PER_USER) as INCLUDING the Power Automate per user plan
# (FLOW_PER_USER), so 070 booked a co-held Power Automate per user plan as a duplicate at High. Microsoft's "Product names and service
# plan identifiers for licensing" gives Power Apps Premium the plan Flow_PowerApps_PerUser ("Power Automate for Power Apps per User
# Plan"), not the FLOW_PER_USER plan, and the Power Automate licensing FAQ limits it to flows in an app's context: a co-held Power
# Automate licence is redundant only if every premium flow is in an app's context, which this audit cannot see. And 050's Power
# Platform note listed POWER_AUTOMATE_PER_USER and POWER_AUTOMATE_PREMIUM, which are on no Microsoft list, so a real Power Automate
# holder never got the note.
# Now: the row names the plan Microsoft gives Power Apps Premium, Flow_PowerApps_PerUser, and no per-user Power Automate licence. The row
# stays, because two readers need it: Get-SkuMailboxGrant reads a row with no Exchange plan as a DETERMINED 'no mailbox' (125's
# replacement leg), and SkuInventory's suite-mapping check warns about a seven-plan licence with no row; and it is not empty, because 070's
# Pass 2 reads a row with no live plan as 'every plan switched off' and flags the licence as likely redundant beside any suite. 050 lists
# Microsoft's part numbers, and the two spellings on no Microsoft list (POWER_AUTOMATE_PER_USER, POWER_AUTOMATE_PREMIUM) are gone from the
# catalogue's names and prices (owner decision 2026-10-25): an account holding one reads it as a paid licence at an unknown price.
# Every fixture is synthetic (contoso.com); grid seats are built the way tools/SeatSweep.Worker.ps1 builds them. A scenario that stands
# down returns $null, and @(... Evaluate ...) of a null is ONE element: results are counted NON-NULL.
using module ..\modules\Classes.psm1

Set-StrictMode -Version Latest

BeforeAll {
    Set-StrictMode -Version Latest
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
    $script:pcRoot = (Resolve-Path "$PSScriptRoot\..").Path
    $script:pcSku = Initialize-SkuData -ScriptRoot $script:pcRoot -WarningAction SilentlyContinue
    $script:pcGrid = Import-PowerShellDataFile -Path "$PSScriptRoot\..\tools\SeatSweep.Grid.psd1" -SkipLimitCheck
    $script:pcScenarios = @(Import-Scenarios -Path "$PSScriptRoot\..\scenarios")

    function script:Copy-PcValue {
        param($Value)
        if ($Value -is [hashtable]) {
            $copy = $Value.Clone()
            foreach ($key in @($Value.Keys)) { $copy[$key] = Copy-PcValue -Value $Value[$key] }
            return $copy
        }
        if ($Value -is [array]) { return , @($Value | ForEach-Object { Copy-PcValue -Value $_ }) }
        return $Value
    }
    # A grid seat on the given licences, priced and expanded through the catalogue it is given (the real one by default), the way the
    # sweep worker builds it.
    function script:New-PcSeat {
        param([string]$Shape, [string[]]$Skus, $SkuData = $script:pcSku)
        if (-not $script:pcGrid.Shapes.ContainsKey($Shape)) { throw "no grid shape '$Shape'" }
        $ctx = [UserContext]::new()
        foreach ($k in $script:pcGrid.Base.Keys) { $ctx.$k = $script:pcGrid.Base[$k] }
        foreach ($tn in @($script:pcGrid.Shapes[$Shape])) {
            $bag = $script:pcGrid.Traits[$tn]
            foreach ($k in $bag.Keys) {
                if ($k.StartsWith('_')) { throw "the harness does not model $k ($tn)" }
                $ctx.$k = $bag[$k]
            }
        }
        $ctx.SkuList = [string[]]$Skus
        $monthly = [decimal]0
        foreach ($s in $Skus) { $monthly += [decimal](Get-SkuMonthlyPrice $s) }
        $ctx.MonthlyCost = [math]::Round($monthly, 2); $ctx.AnnualCost = [math]::Round($monthly * 12, 2)
        $ctx.LicenseFriendly = ($Skus -join '+')
        $ctx.EffectiveSkuSet = Get-LoaEffectiveSkuSet -SkuList $Skus -SuiteIncludes $SkuData.SuiteIncludes -DisabledPlans $null
        $ctx.Capabilities = Merge-UserCapabilities -SkuList $ctx.SkuList
        $ctx.UnknownSkus = @(Get-LoaUnknownSkus -SkuList $Skus -SkuData $SkuData)
        $ctx.HasUnknownSku = $ctx.UnknownSkus.Count -gt 0
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $tenant = @{}
        foreach ($k in $script:pcGrid.Tenant.Keys) { $tenant[$k] = Copy-PcValue -Value $script:pcGrid.Tenant[$k] }
        $tenant.SkuData = $SkuData; $tenant.TenantFamily = 'Enterprise'
        $tenant.Lookups = @{ Activations = @{} }; $tenant.UserLicenseOffTokensMap = @{}
        return @{ Ctx = $ctx; Tenant = $tenant }
    }
    function script:Get-PcDefinition {
        param([string]$Tag)
        $found = @($script:pcScenarios | Where-Object { $_.Tag -eq $Tag })
        if ($found.Count -ne 1) { throw "expected one scenario definition tagged '$Tag', found $($found.Count)" }
        return $found[0]
    }
    # One scenario's REAL Evaluate on a fresh seat: its NON-NULL cards.
    function script:Invoke-PcEval {
        param([string]$Def, [string]$Shape, [string[]]$Skus, $SkuData = $script:pcSku)
        $definition = Get-PcDefinition -Tag $Def
        $seat = New-PcSeat -Shape $Shape -Skus $Skus -SkuData $SkuData
        $out = @(& $definition.Evaluate $seat.Ctx @{} $seat.Tenant | Where-Object { $null -ne $_ })
        foreach ($rec in $out) { if (-not $rec.Tag) { $rec.Tag = $definition.Tag } }
        return , $out
    }
    function script:Get-PcFlagged {
        param($Rec)
        if ($Rec.Metadata -and $Rec.Metadata.ContainsKey('FlaggedSkus')) { return @($Rec.Metadata['FlaggedSkus']) }
        return @()
    }
    # The real catalogue with the removed row put back: the catalogue as it stood before this change.
    function script:Get-PcCatalogueWithOldRow {
        $old = $script:pcSku.Clone()
        $si = $script:pcSku.SuiteIncludes.Clone()
        $si['POWERAPPS_PER_USER'] = @('FLOW_PER_USER')
        $old['SuiteIncludes'] = $si
        return $old
    }
    # The string literals of the array assigned to $<Name> in a scenario file, read off disk through the parser.
    function script:Get-PcAssignedStrings {
        param([string]$File, [string]$Name)
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:pcRoot "scenarios\$File"), [ref]$null, [ref]$null)
        $assigns = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
                    $n.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and $n.Left.VariablePath.UserPath -eq $Name }, $true))
        if ($assigns.Count -ne 1) { throw "expected one assignment to `$$Name in $File, found $($assigns.Count)" }
        return , @($assigns[0].Right.FindAll({ param($n) $n -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true) | ForEach-Object { $_.Value })
    }
}

Describe 'Power Automate catalogue 2026-10-25 -- Power Apps Premium does not include the Power Automate per user plan' {
    It 'the Power Apps Premium row names Microsoft''s in-app plan alone, and no row names a per-user Power Automate licence as included' {
        @($script:pcSku.SuiteIncludes['POWERAPPS_PER_USER']) | Should -Be @('Flow_PowerApps_PerUser') -Because 'Microsoft gives Power Apps Premium Flow_PowerApps_PerUser (in-app flows), not the FLOW_PER_USER plan'
        $script:pcSku.SuiteIncludes.Keys.Count | Should -BeGreaterThan 50 -Because 'non-vacuity: the catalogue loaded'
        foreach ($parent in @($script:pcSku.SuiteIncludes.Keys)) {
            foreach ($licence in @('FLOW_PER_USER', 'FLOW_PER_USER_DEPT', 'POWERAUTOMATE_ATTENDED_RPA')) {
                @($script:pcSku.SuiteIncludes[$parent]) | Should -Not -Contain $licence -Because "no Microsoft service-plan list makes $licence part of $parent"
            }
        }
    }
    It 'REPRODUCED on the catalogue as it stood: 070 booked the per user plan beside Power Apps Premium as a duplicate at High, at its annual price' {
        $recs = Invoke-PcEval -Def 'DUPLICATE' -Shape 'nonGuestActive' -Skus @('SPE_E3', 'POWERAPPS_PER_USER', 'FLOW_PER_USER') -SkuData (Get-PcCatalogueWithOldRow)
        $flow = @($recs | Where-Object { (Get-PcFlagged $_) -contains 'FLOW_PER_USER' })
        $flow.Count | Should -Be 1 -Because 'the old row made 070 read the per user plan as included in Power Apps Premium'
        $flow[0].Confidence | Should -BeExactly 'High'
        $flow[0].Savings | Should -Be ([decimal](Get-SkuMonthlyPrice 'FLOW_PER_USER') * 12)
        $flow[0].Savings | Should -BeGreaterThan 0
    }
    It 'on the real catalogue 070 writes nothing on that seat: Microsoft 365 E3, Power Apps Premium and the Power Automate per user plan' {
        $recs = Invoke-PcEval -Def 'DUPLICATE' -Shape 'nonGuestActive' -Skus @('SPE_E3', 'POWERAPPS_PER_USER', 'FLOW_PER_USER')
        @($recs | Where-Object { (Get-PcFlagged $_) -contains 'FLOW_PER_USER' }).Count | Should -Be 0
        $recs.Count | Should -Be 0 -Because 'neither licence is part of the other, nor of Microsoft 365 E3'
    }
    It 'CONTROL: 070 still books a real duplicate in this harness (Intune Plan 2 beside Microsoft 365 E3)' {
        $recs = Invoke-PcEval -Def 'DUPLICATE' -Shape 'nonGuestActive' -Skus @('SPE_E3', 'INTUNE_P2')
        $recs.Count | Should -Be 1
        (Get-PcFlagged $recs[0]) | Should -Be @('INTUNE_P2')
        $recs[0].Savings | Should -BeGreaterThan 0
    }
    It 'Power Apps Premium still reads as a DETERMINED "no mailbox": its row exists and carries no Exchange plan (125''s replacement leg drops on it, as on master)' {
        (Get-SkuMailboxGrant -Sku 'POWERAPPS_PER_USER' -SkuData $script:pcSku) | Should -BeExactly 'No'
        (Get-SkuMailboxGrant -Sku 'FLOW_PER_USER' -SkuData $script:pcSku) | Should -BeExactly 'Unknown' -Because 'CONTROL: a licence with no row and no profile stays undetermined'
    }
    It '070 writes nothing on Microsoft 365 E3 beside Power Apps Premium: the row is never read as "every service plan switched off"' {
        # An EMPTY row would send Power Apps Premium to Pass 2's all-plans-disabled arm and flag it as likely redundant beside any suite.
        $recs = Invoke-PcEval -Def 'DUPLICATE' -Shape 'nonGuestActive' -Skus @('SPE_E3', 'POWERAPPS_PER_USER')
        $recs.Count | Should -Be 0
    }
}

Describe 'Power Automate catalogue 2026-10-25 -- 050''s Power Platform note names the licences Microsoft sells' {
    It 'the list holds exactly Microsoft''s part numbers, each named in the catalogue, and neither spelling that is on no Microsoft list' {
        $list = Get-PcAssignedStrings -File '050-NoActivity.ps1' -Name 'powerPlatSkus'
        @($list | Sort-Object) | Should -Be @(@('POWERAPPS_PER_USER', 'POWERAPPS_PER_USER_GCC', 'FLOW_PER_USER', 'FLOW_PER_USER_GCC', 'FLOW_PER_USER_DEPT',
                                                  'POWERAUTOMATE_ATTENDED_RPA', 'POWERAUTOMATE_ATTENDED_RPA_GCC', 'POWERAPPS_PER_APP', 'POWERAPPS_PER_APP_GCC') | Sort-Object) -Because 'each commercial spelling and its government edition, as Microsoft lists them'
        foreach ($sku in $list) { $script:pcSku.FriendlyNames.ContainsKey($sku) | Should -BeTrue -Because "$sku is a catalogue part number" }
        $list | Should -Not -Contain 'POWER_AUTOMATE_PER_USER'
        $list | Should -Not -Contain 'POWER_AUTOMATE_PREMIUM'
    }
    It '050''s card on an idle seat holding <Sku> beside Microsoft 365 E3 carries the note naming <Name>' -ForEach @(
        @{ Sku = 'FLOW_PER_USER'; Name = 'Power Automate per user plan' }
        @{ Sku = 'POWERAUTOMATE_ATTENDED_RPA'; Name = 'Power Automate Premium' }
    ) {
        (Resolve-SkuFriendlyName $Sku) | Should -BeExactly $Name
        $recs = Invoke-PcEval -Def 'NO_ACTIVITY' -Shape 'nonGuestNoAct' -Skus @('SPE_E3', $Sku)
        $recs.Count | Should -BeGreaterThan 0 -Because 'non-vacuity: 050 writes a card on the idle seat'
        @($recs | Where-Object { $_.Text -like "* Note: user holds $Name -- *" }).Count | Should -Be 1
    }
    It 'CONTROL: the same idle seat on Microsoft 365 E3 alone gets 050''s card without the note' {
        $recs = Invoke-PcEval -Def 'NO_ACTIVITY' -Shape 'nonGuestNoAct' -Skus @('SPE_E3')
        $recs.Count | Should -BeGreaterThan 0
        @($recs | Where-Object { $_.Text -like '* Note: user holds *' }).Count | Should -Be 0
    }
}

Describe 'Power Automate catalogue 2026-10-25 -- the two spellings Microsoft does not list are unknown, unpriced licences that book nothing' {
    # POWER_AUTOMATE_PER_USER (13.00) and POWER_AUTOMATE_PREMIUM (14.00) came over from the v0.7.1 baseline; neither is on Microsoft's
    # "Product names and service plan identifiers for licensing". Owner decision 2026-10-25: remove both names and prices, add no alias, and
    # read either one, should it ever appear in imported or historical data, as a paid licence at an unknown price -- never free, never
    # covered, and never the source of a booked saving.
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
        function script:Invoke-PcRow {
            param([string]$Shape, [string[]]$Skus)
            $seat = New-PcSeat -Shape $Shape -Skus $Skus
            Reset-ScenarioErrorTotal
            $recs = @(Invoke-Scenarios -Scenarios $script:pcScenarios -Context $seat.Ctx -TenantContext $seat.Tenant)
            if ((Get-ScenarioErrorTotal) -gt 0) { throw "a scenario threw on $Shape / $($Skus -join '+')" }
            $row = Build-UserRow -Context $seat.Ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs)
            return @{ Seat = $seat; Recs = $recs; Row = $row }
        }
    }
    It 'neither spelling is named, priced or aliased in the catalogue, and the two Microsoft licences stay named and priced' {
        foreach ($fake in @('POWER_AUTOMATE_PER_USER', 'POWER_AUTOMATE_PREMIUM')) {
            $script:pcSku.FriendlyNames.ContainsKey($fake) | Should -BeFalse -Because "$fake is on no Microsoft list"
            $script:pcSku.MonthlyPrices.ContainsKey($fake) | Should -BeFalse -Because "$fake has no supported price"
            foreach ($mapName in @('PlanCapabilityAliases', 'SkuCoverageAliases')) {
                if (-not $script:pcSku.Contains($mapName)) { continue }
                $map = $script:pcSku[$mapName]
                @($map.Keys) | Should -Not -Contain $fake -Because "no alias is made of a name Microsoft does not use ($mapName)"
                @($map.Values | ForEach-Object { $_ }) | Should -Not -Contain $fake -Because "no alias points at it ($mapName)"
            }
        }
        foreach ($real in @('FLOW_PER_USER', 'POWERAUTOMATE_ATTENDED_RPA')) {
            $script:pcSku.FriendlyNames.ContainsKey($real) | Should -BeTrue -Because "$real is Microsoft's part number"
            [decimal]$script:pcSku.MonthlyPrices[$real] | Should -BeGreaterThan 0 -Because "$real keeps its verified price"
        }
    }
    It '<Sku>, held by an account, reads as a paid licence at an unknown price: no price, not understood, not recognised free, on the unknown list' -ForEach @(
        @{ Sku = 'POWER_AUTOMATE_PER_USER' }
        @{ Sku = 'POWER_AUTOMATE_PREMIUM' }
    ) {
        [decimal](Get-SkuMonthlyPrice $Sku) | Should -Be ([decimal]0)
        (Test-SkuUnderstood -Sku $Sku -SkuData $script:pcSku) | Should -BeFalse
        (Test-SkuRecognisedFree -Sku $Sku -SkuData $script:pcSku) | Should -BeFalse -Because 'an unpriced licence is paid at an unknown price, never free'
        @(Get-LoaUnknownSkus -SkuList @('SPE_E3', $Sku) -SkuData $script:pcSku) | Should -Contain $Sku
    }
    It 'no card books a saving on <Sku>, and the row books no more than the same seat without it (<Shape>, <Beside>)' -ForEach @(
        @{ Sku = 'POWER_AUTOMATE_PER_USER'; Shape = 'nonGuestNoAct'; Beside = @('SPE_E3') }
        @{ Sku = 'POWER_AUTOMATE_PER_USER'; Shape = 'nonGuestActive'; Beside = @('SPE_E3') }
        @{ Sku = 'POWER_AUTOMATE_PER_USER'; Shape = 'nonGuestNoAct'; Beside = @() }
        @{ Sku = 'POWER_AUTOMATE_PREMIUM'; Shape = 'nonGuestNoAct'; Beside = @('SPE_E3') }
        @{ Sku = 'POWER_AUTOMATE_PREMIUM'; Shape = 'nonGuestActive'; Beside = @('SPE_E3') }
        @{ Sku = 'POWER_AUTOMATE_PREMIUM'; Shape = 'nonGuestNoAct'; Beside = @() }
    ) {
        $with = Invoke-PcRow -Shape $Shape -Skus (@($Beside) + $Sku)
        $twin = Invoke-PcRow -Shape $Shape -Skus @($Beside)
        $with.Seat.Ctx.HasUnknownSku | Should -BeTrue -Because 'non-vacuity: the seat holds the unknown licence'
        $with.Seat.Ctx.AnnualCost | Should -Be $twin.Seat.Ctx.AnnualCost -Because 'the unknown licence adds nothing to the cost'
        foreach ($rec in @($with.Recs | Where-Object { [decimal]$_.Savings -gt 0 })) {
            (Get-PcFlagged $rec) | Should -Not -Contain $Sku -Because "$($rec.Tag) books $($rec.Savings) and must not claim the unknown licence"
        }
        [decimal]$with.Row.'Estimated Annual Savings (EUR)' | Should -BeLessOrEqual ([decimal]$twin.Row.'Estimated Annual Savings (EUR)') -Because 'an unsupported price never adds a booked saving'
    }
}
