# PowerBiPlanSwitchedOff.Tests.ps1 -- a suite's switched-off Power BI Pro is read as switched off (2026-10-06).
#
# Microsoft names Power BI Pro's service plan BI_AZURE_P2 -- in Microsoft 365 E5, Office 365 E5, the
# Power BI Pro licence and Power BI Premium Per User (Learn, "Product names and service plan
# identifiers for licensing", read 2026-10-06) -- while the catalogue's token for it is POWER_BI_PRO.
# SkuInventory's plan-name rule folds BI_AZURE_P2 to BIAZUREP2, which matches no token, so a
# switched-off one reached neither the per-licence map nor the flat set as Power BI Pro: a user whose
# Microsoft 365 E5 had Power BI Pro switched off and who held a standalone Power BI Pro got "Power BI
# Pro (included in Microsoft 365 E5)" at High, and removing it took the account's only live Power BI
# Pro. An explicit entry beside the archive's ($script:LoaExplicitPlanAliases) now maps it: 070's held
# path puts the standalone forward at Review and says to switch the suite's plan back on first, at the
# same money; the flat set takes the token only while no other held licence provides Power BI Pro
# live; and EffectiveSkuSet no longer counts the suite's Power BI Pro, which 175's swap to the Premium
# Per User add-on and 178's "already holds" wording read.
#
# The maps come from SkuInventory's OWN module-private helpers, from Microsoft plan names. A seat is the
# seat-sweep grid's Base and traits (tools/SeatSweep.Grid.psd1) run through every scenario, the way
# tools/SeatSweep.Worker.ps1 builds one. Every fixture is synthetic (contoso.com).
using module ..\modules\Classes.psm1

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
    # The audit imports the Power BI collector before any scenario runs, and 176-178 call its helpers
    # past their no-events verdict (the sweep worker does the same).
    Import-Module "$PSScriptRoot\..\modules\PbiActivityCollection.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\GraphCollection.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\UserContext.psm1" -Force
    $script:pbSku = Import-Module "$PSScriptRoot\..\modules\SkuInventory.psm1" -Force -DisableNameChecking -PassThru
    $script:pbSkuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
    $script:pbRows = $script:pbSkuData.SuiteIncludes
    $script:pbScenarios = @(Import-Scenarios -Path "$PSScriptRoot\..\scenarios")
    $script:pbGrid = Import-PowerShellDataFile -Path "$PSScriptRoot\..\tools\SeatSweep.Grid.psd1" -SkipLimitCheck
    $script:pbUpn = $script:pbGrid.Base.UPN
    $script:pbEur = [char]0x20AC
    $script:pbProAnnual = [math]::Round([decimal](Get-SkuMonthlyPrice 'POWER_BI_PRO') * 12, 2)
    # The plans that matter on each licence, by Microsoft's names (Learn, read 2026-10-06): Power BI
    # Pro is BI_AZURE_P2 in every one of them, and Premium Per User carries BI_AZURE_P3 beside it.
    $script:pbPlans = @{
        'SPE_E5'               = @('EXCHANGE_S_ENTERPRISE', 'TEAMS1', 'BI_AZURE_P2')
        'ENTERPRISEPREMIUM'    = @('EXCHANGE_S_ENTERPRISE', 'TEAMS1', 'BI_AZURE_P2')
        'POWER_BI_PRO'         = @('BI_AZURE_P2')
        'PBI_PREMIUM_PER_USER' = @('BI_AZURE_P3', 'BI_AZURE_P2')
    }

    # One seat's flat set and per-licence map, as Get-TenantSkuInventory builds them: one assignment
    # per held licence (a plan GUID stands in as 'id-' + its name), the named plans switched off.
    function script:Get-PbMaps {
        param([string[]]$Skus, [hashtable]$Off = @{}, [System.Collections.IDictionary]$Rows = $script:pbRows)
        $plans = @{}; $parts = @{}; $names = [System.Collections.Generic.List[string]]::new()
        foreach ($s in $Skus) {
            $plans[$s] = @(foreach ($n in @($script:pbPlans[$s])) { if ($n) { [PSCustomObject]@{ ServicePlanId = "id-$n"; ServicePlanName = $n } } })
            $parts[$s] = $s
            foreach ($n in @($script:pbPlans[$s])) { if ($n) { $names.Add($n) } }
        }
        $map = & $script:pbSku { param($N, $S) Get-LoaPlanNameToStringIdMap -ServicePlanNames $N -SuiteIncludes $S } $names.ToArray() $Rows
        $assigned = @(foreach ($s in $Skus) { @{ skuId = $s; disabledPlans = @(foreach ($p in @($Off[$s])) { if ($p) { "id-$p" } }) } })
        $flat = & $script:pbSku { param($A, $P, $M, $I, $S) Get-LoaUserDisabledPlanSet -AssignedLicenses $A -SkuIdToServicePlans $P -PlanNameToStringId $M -SkuIdToPartNumber $I -SuiteIncludes $S } $assigned $plans $map $parts $Rows
        $byLicence = & $script:pbSku { param($A, $P, $M, $I, $S) Get-LoaUserLicenseOffTokenMap -AssignedLicenses $A -SkuIdToServicePlans $P -PlanNameToStringId $M -SkuIdToPartNumber $I -SuiteIncludes $S } $assigned $plans $map $parts $Rows
        return @{ Map = $map; Flat = $flat; ByLicence = $byLicence }
    }
    function script:Get-PbSorted { param($Set) return ((@($Set) | Sort-Object) -join ';') }
    # A deep copy of a grid value, so no seat can change what the next one reads.
    function script:Copy-PbValue {
        param($Value)
        if ($Value -is [System.Collections.IDictionary]) { $c = @{}; foreach ($k in $Value.Keys) { $c[$k] = Copy-PbValue $Value[$k] }; return $c }
        if ($Value -is [array]) { return , @(foreach ($v in $Value) { Copy-PbValue $v }) }
        return $Value
    }

    # A grid seat run through every scenario (or every scenario but -Without's tags), the way the
    # sweep worker builds it: the Base, then the traits (properties, _Tenant, _TenantData), the stack,
    # its two maps, EffectiveSkuSet from Helpers' Get-LoaEffectiveSkuSet -- per licence, or with
    # -NoLicenseMap the flat filter and no map, what a caller without the per-licence map reads --
    # and the entitlement flags read off it.
    function script:Invoke-PbSeat {
        param([string[]]$Skus, [string[]]$Traits = @('active'), [hashtable]$Off = @{}, [switch]$NoLicenseMap, [string[]]$Without = @())
        $ctx = [UserContext]::new()
        foreach ($k in $script:pbGrid.Base.Keys) { $ctx.$k = $script:pbGrid.Base[$k] }
        $tenantData = @{}; $tokens = [System.Collections.Generic.List[string]]::new()
        foreach ($tn in $Traits) {
            $bag = $script:pbGrid.Traits[$tn]
            if ($null -eq $bag) { throw "the grid has no trait '$tn'" }
            foreach ($k in $bag.Keys) {
                if ($k -eq '_Tenant') { foreach ($tk in $bag[$k].Keys) { $tenantData[$tk] = Copy-PbValue $bag[$k][$tk] } }
                elseif ($k -eq '_TenantData') { foreach ($t in @($bag[$k])) { if ($tokens -notcontains $t) { $tokens.Add([string]$t) } } }
                elseif ($k.StartsWith('_')) { throw "the harness does not model $k ($tn)" }
                else { $ctx.$k = Copy-PbValue $bag[$k] }
            }
        }
        $ctx.SkuList = [string[]]$Skus
        $monthly = [decimal]0
        foreach ($s in $Skus) { $monthly += [decimal](Get-SkuMonthlyPrice $s) }
        $ctx.MonthlyCost = [math]::Round($monthly, 2); $ctx.AnnualCost = [math]::Round($monthly * 12, 2)
        $ctx.LicenseFriendly = ($Skus -join '+')
        $m = Get-PbMaps -Skus $Skus -Off $Off
        $entry = $null
        if (-not $NoLicenseMap -and $m.ByLicence.Count -gt 0) { $entry = $m.ByLicence }
        $ctx.EffectiveSkuSet = Get-LoaEffectiveSkuSet -SkuList $Skus -SuiteIncludes $script:pbRows -DisabledPlans $m.Flat -LicenseOffTokens $entry
        if ($Off.Count -gt 0) {
            $exToken = @(@('EXCHANGESTANDARD', 'EXCHANGEENTERPRISE', 'EXCHANGEDESKLESS', 'EXCHANGE_S_DESKLESS') | Where-Object { $ctx.EffectiveSkuSet.Contains($_) }).Count -gt 0
            $ctx.HasExchangeEntitlement = [bool]($ctx.HasExchangeEntitlement -and $exToken -and @($Skus | Where-Object { Test-SkuGrantsMailbox -Sku $_ -SkuData $script:pbSkuData }).Count -gt 0)
            $ctx.HasTeamsEntitlement = [bool]($ctx.HasTeamsEntitlement -and $ctx.EffectiveSkuSet.Contains('TEAMS1'))
        }
        $ctx.Capabilities = Merge-UserCapabilities -SkuList $ctx.SkuList
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $tenant = @{}
        foreach ($k in $script:pbGrid.Tenant.Keys) { $tenant[$k] = Copy-PbValue $script:pbGrid.Tenant[$k] }
        $tenant.SkuData = $script:pbSkuData; $tenant.TenantFamily = 'Enterprise'; $tenant.Lookups = @{ Activations = @{} }
        foreach ($tk in $tenantData.Keys) { $tenant[$tk] = $tenantData[$tk] }
        foreach ($t in $tokens) { if (@($tenant.AvailableData) -notcontains $t) { $tenant.AvailableData = @($tenant.AvailableData) + $t } }
        if ($m.Flat.Count -gt 0) { $tenant.UserDisabledPlansMap[$ctx.UPN] = $m.Flat }
        if (-not $NoLicenseMap) {
            $tenant.UserLicenseOffTokensMap = @{}
            if ($m.ByLicence.Count -gt 0) { $tenant.UserLicenseOffTokensMap[$ctx.UPN] = $m.ByLicence }
        }
        $scenarios = @($script:pbScenarios | Where-Object { $_.Tag -notin $Without })
        # Invoke-Scenarios swallows a throw inside an Evaluate block, which would read as a card
        # withheld: a seat on which any scenario threw is refused, never returned.
        Reset-ScenarioErrorTotal
        $recs = @(Invoke-Scenarios -Scenarios $scenarios -Context $ctx -TenantContext $tenant)
        if ((Get-ScenarioErrorTotal) -gt 0) { throw "a scenario threw on $($Skus -join '+') ($($Traits -join ',')) -- the harness lacks something the audit loads" }
        return @{ Recs = $recs; Ctx = $ctx; Maps = $m }
    }
    function script:Get-PbTag { param($Seat, [string]$Tag) return @($Seat.Recs | Where-Object { $_.Tag -eq $Tag }) }
}

Describe 'Plan map -- BI_AZURE_P2 maps to POWER_BI_PRO by an explicit entry' {
    It 'maps the Power BI Pro plan to the token the catalogue rows carry, beside the archive entry and the folding rule' {
        @($script:pbRows['SPE_E5']) | Should -Contain 'POWER_BI_PRO' -Because 'the premise: Microsoft 365 E5''s row carries the token'
        $map = & $script:pbSku { param($S) Get-LoaPlanNameToStringIdMap -ServicePlanNames @('BI_AZURE_P2', 'EXCHANGE_S_ARCHIVE_ADDON', 'EXCHANGE_S_STANDARD', 'BI_AZURE_P3') -SuiteIncludes $S } $script:pbRows
        $map['BI_AZURE_P2'] | Should -BeExactly 'POWER_BI_PRO'
        $map['EXCHANGE_S_ARCHIVE_ADDON'] | Should -BeExactly 'EXCHANGE_ARCHIVE' -Because 'regression: the archive entry still maps'
        $map['EXCHANGE_S_STANDARD'] | Should -BeExactly 'EXCHANGESTANDARD' -Because 'the folding rule is untouched'
        $map.ContainsKey('BI_AZURE_P3') | Should -BeFalse -Because 'Premium Per User''s own plan is not Power BI Pro and has no entry'
    }
    It 'does not map it when the catalogue carries no POWER_BI_PRO token -- an explicit entry needs the token' {
        $noPro = @{}
        foreach ($k in $script:pbRows.Keys) { $noPro[$k] = @(@($script:pbRows[$k]) | Where-Object { $_ -ne 'POWER_BI_PRO' }) }
        $map = & $script:pbSku { param($S) Get-LoaPlanNameToStringIdMap -ServicePlanNames @('BI_AZURE_P2', 'EXCHANGE_S_ARCHIVE_ADDON') -SuiteIncludes $S } $noPro
        $map.ContainsKey('BI_AZURE_P2') | Should -BeFalse
        $map['EXCHANGE_S_ARCHIVE_ADDON'] | Should -BeExactly 'EXCHANGE_ARCHIVE' -Because 'non-vacuity: the same call still maps the archive'
    }
}

Describe 'Per-licence map and flat set -- a switched-off BI_AZURE_P2 is Power BI Pro, attributed per licence' {
    It 'puts Power BI Pro in the entry of the licence that has the plan off, and only there' {
        $alone = Get-PbMaps -Skus @('SPE_E5') -Off @{ SPE_E5 = @('BI_AZURE_P2') }
        Get-PbSorted $alone.ByLicence['SPE_E5'] | Should -BeExactly 'BI_AZURE_P2;POWER_BI_PRO'
        $beside = Get-PbMaps -Skus @('SPE_E5', 'POWER_BI_PRO') -Off @{ SPE_E5 = @('BI_AZURE_P2') }
        Get-PbSorted $beside.ByLicence['SPE_E5'] | Should -BeExactly 'BI_AZURE_P2;POWER_BI_PRO'
        $beside.ByLicence.Contains('POWER_BI_PRO') | Should -BeFalse -Because 'the standalone has nothing switched off'
        $dead = Get-PbMaps -Skus @('SPE_E5', 'POWER_BI_PRO') -Off @{ POWER_BI_PRO = @('BI_AZURE_P2') }
        Get-PbSorted $dead.ByLicence['POWER_BI_PRO'] | Should -BeExactly 'BI_AZURE_P2;POWER_BI_PRO'
        $dead.ByLicence.Contains('SPE_E5') | Should -BeFalse -Because 'Microsoft 365 E5 has nothing switched off'
    }
    It 'adds Power BI Pro to the flat set only while no other held licence provides it live; the plan name enters either way -- <Name>' -ForEach @(
        @{ Name = 'Microsoft 365 E5 with the plan off, alone'; Skus = @('SPE_E5'); Off = @{ SPE_E5 = @('BI_AZURE_P2') }; Flat = 'BI_AZURE_P2;POWER_BI_PRO' }
        @{ Name = 'beside a standalone Power BI Pro whose own plan is live'; Skus = @('SPE_E5', 'POWER_BI_PRO'); Off = @{ SPE_E5 = @('BI_AZURE_P2') }; Flat = 'BI_AZURE_P2' }
        @{ Name = 'beside Premium Per User, which carries the plan live'; Skus = @('SPE_E5', 'PBI_PREMIUM_PER_USER'); Off = @{ SPE_E5 = @('BI_AZURE_P2') }; Flat = 'BI_AZURE_P2' }
        @{ Name = 'beside Office 365 E5, whose row carries the token'; Skus = @('SPE_E5', 'ENTERPRISEPREMIUM'); Off = @{ SPE_E5 = @('BI_AZURE_P2') }; Flat = 'BI_AZURE_P2' }
        @{ Name = 'the standalone with its own plan off beside a live suite'; Skus = @('SPE_E5', 'POWER_BI_PRO'); Off = @{ POWER_BI_PRO = @('BI_AZURE_P2') }; Flat = 'BI_AZURE_P2' }
        @{ Name = 'switched off on both the suite and the standalone'; Skus = @('SPE_E5', 'POWER_BI_PRO'); Off = @{ SPE_E5 = @('BI_AZURE_P2'); POWER_BI_PRO = @('BI_AZURE_P2') }; Flat = 'BI_AZURE_P2;POWER_BI_PRO' }
    ) {
        $m = Get-PbMaps -Skus $Skus -Off $Off
        Get-PbSorted $m.Flat | Should -BeExactly $Flat -Because $Name
    }
    It 'CONTROL: with nothing switched off there is no entry and the set is empty' {
        $m = Get-PbMaps -Skus @('SPE_E5', 'POWER_BI_PRO')
        $m.ByLicence.Count | Should -Be 0
        $m.Flat.Count | Should -Be 0
        $m.Map['BI_AZURE_P2'] | Should -BeExactly 'POWER_BI_PRO' -Because 'non-vacuity: the plan is mapped, it is just not off'
    }
}

Describe '070 -- Microsoft 365 E5 with Power BI Pro switched off keeps the standalone card at Review and says to switch the plan back on first' {
    BeforeAll {
        $script:pbStack = @('SPE_E5', 'POWER_BI_PRO')
        $script:pb070On   = Invoke-PbSeat -Skus $script:pbStack
        $script:pb070Held = Invoke-PbSeat -Skus $script:pbStack -Off @{ SPE_E5 = @('BI_AZURE_P2') }
        $script:pb070Both = Invoke-PbSeat -Skus $script:pbStack -Off @{ SPE_E5 = @('BI_AZURE_P2'); POWER_BI_PRO = @('BI_AZURE_P2') }
        $script:pb070Dead = Invoke-PbSeat -Skus $script:pbStack -Off @{ POWER_BI_PRO = @('BI_AZURE_P2') }
        $script:pb070Flat = Invoke-PbSeat -Skus $script:pbStack -Off @{ SPE_E5 = @('BI_AZURE_P2') } -NoLicenseMap
        $script:pbProName = Resolve-SkuFriendlyName 'POWER_BI_PRO'
        $script:pbE5Name = Resolve-SkuFriendlyName 'SPE_E5'
    }
    It 'puts the standalone forward at Review, priced as with every plan on, naming the switched-off plan and saying to switch it back on' {
        $on = @(Get-PbTag $script:pb070On 'DUPLICATE')
        $held = @(Get-PbTag $script:pb070Held 'DUPLICATE')
        $held.Count | Should -Be 1
        $held[0].Confidence | Should -Be 'Review' -Because 'removing the standalone before the suite plan is back on takes the only live Power BI Pro'
        [decimal]$held[0].Savings | Should -Be ([decimal]$on[0].Savings) -Because 'owner decision 2026-10-02: the money is the same once the plan is back on'
        [decimal]$held[0].Savings | Should -Be $script:pbProAnnual
        (@($held[0].Metadata.FlaggedSkus) -join ',') | Should -BeExactly 'POWER_BI_PRO'
        $held[0].Text | Should -Match ([regex]::Escape("$($script:pbProName) (included in $($script:pbE5Name), whose Power BI Pro plan is switched off for this user)"))
        $held[0].Text | Should -Match ([regex]::Escape("Switch that plan back on before removing $($script:pbProName), which provides the service until then."))
    }
    It 'CONTROL: with every plan on, the same card is High and plain' {
        $on = @(Get-PbTag $script:pb070On 'DUPLICATE')
        $on.Count | Should -Be 1
        $on[0].Confidence | Should -Be 'High'
        $on[0].Text | Should -Match ([regex]::Escape("$($script:pbProName) (included in $($script:pbE5Name))."))
        $on[0].Text | Should -Not -Match 'switched off'
        $on[0].Text | Should -Not -Match 'Switch th'
    }
    It 'puts it forward at Review, hedged, with nothing to switch on first, when the standalone has the plan switched off too' {
        $both = @(Get-PbTag $script:pb070Both 'DUPLICATE')
        $both.Count | Should -Be 1
        $both[0].Confidence | Should -Be 'Review'
        [decimal]$both[0].Savings | Should -Be $script:pbProAnnual
        $both[0].Text | Should -Match ([regex]::Escape("$($script:pbProName) (likely redundant with $($script:pbE5Name) -- the service is switched off on both for this user)."))
        $both[0].Text | Should -Not -Match 'Switch th'
    }
    It 'CONTROL: the standalone with its own plan off beside a live suite stays the High removal' {
        $dead = @(Get-PbTag $script:pb070Dead 'DUPLICATE')
        $dead.Count | Should -Be 1
        $dead[0].Confidence | Should -Be 'High' -Because 'Microsoft 365 E5 provides Power BI Pro live, so removing the dead standalone is safe as the plans stand'
        $dead[0].Text | Should -Match ([regex]::Escape("$($script:pbProName) (included in $($script:pbE5Name))."))
        $dead[0].Text | Should -Not -Match 'switched off'
    }
    It 'CONTROL: read through the flat set alone, the suite plan is not seen as off -- the per-licence map is what moves the card' {
        $script:pb070Flat.Maps.Flat.Contains('POWER_BI_PRO') | Should -BeFalse -Because 'the live standalone keeps the token out of the flat set'
        $flat = @(Get-PbTag $script:pb070Flat 'DUPLICATE')
        $flat.Count | Should -Be 1
        $flat[0].Confidence | Should -Be 'High'
        $flat[0].Text | Should -Not -Match 'switched off'
    }
}

Describe 'Downstream -- EffectiveSkuSet no longer counts a switched-off suite Power BI Pro, and 175 and 178 follow it' {
    BeforeAll {
        # Build-UserContext over a mock inventory carrying both maps -- the audit's own builder.
        function script:New-PbContext {
            param([string[]]$Skus, [hashtable]$Off = @{})
            $m = Get-PbMaps -Skus $Skus -Off $Off
            $inv = @{
                LkpUserObj = @{ $script:pbUpn = [PSCustomObject]@{ DisplayName = 'Power BI User'; Department = 'IT'; UserType = 'Member'; AccountEnabled = $true } }
                UserLicenseMap = @{ $script:pbUpn = ($Skus -join ';') }
                UserDisabledPlansMap = @{}
                UserLicenseOffTokensMap = @{}
                LkpSignIn = @{}; SignInDataLoaded = $true
                LkpMailboxType = @{}; LkpLitigationHold = @{}; LkpArchiveStatus = @{}
                LkpAutoExpandingArchive = @{}; LkpForwardingTarget = @{}; LkpDeliverAndForward = @{}
                LkpCloudPcUsageHours = @{}; LkpCloudPcDaysSinceSignIn = @{}; LkpCloudPcNeverSignedIn = @{}; LkpCloudPcStatus = @{}
                HighPrivRoles = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                LkpLicAssignment = @{}; SkuIdToPartNumber = @{}; GroupNameCache = @{}
            }
            if ($m.Flat.Count -gt 0) { $inv.UserDisabledPlansMap[$script:pbUpn] = $m.Flat }
            if ($m.ByLicence.Count -gt 0) { $inv.UserLicenseOffTokensMap[$script:pbUpn] = $m.ByLicence }
            $lookups = @{
                ActiveUser = @{ $script:pbUpn = [PSCustomObject]@{ 'User Principal Name' = $script:pbUpn; 'Is Deleted' = 'False' } }
                M365App = @{}; Email = @{}; Teams = @{}; OneDrive = @{}; SharePoint = @{}; Mailbox = @{}; EmailApp = @{}; ODUsage = @{}
                TeamsDevice = @{}; Activations = @{}; CopilotUsage = @{}
            }
            $thresholds = @{ ExchangeLow = 5; ExchangeHigh = 50; TeamsLow = 5; TeamsHigh = 50; OneDriveLow = 3; OneDriveHigh = 30; SharePointLow = 3; SharePointHigh = 30; InactiveSignInDays = 90 }
            return Build-UserContext -UPN $script:pbUpn -Lookups $lookups -SkuInventoryData $inv `
                -EntraData @{ AdminRoles = @{}; AdminRolesLoaded = $true; AdminRolesComplete = $true; PimEligibleRoles = $null; PimActiveRoles = $null; CaDataLoaded = $true } `
                -ExoData @{ MdoCoverageByUpn = @{}; MdoPolicyDomains = @{}; MdoAllTenantSources = @{} } `
                -SkuData $script:pbSkuData -Thresholds $thresholds
        }
        $script:pbPpuStack = @('SPE_E5', 'PBI_PREMIUM_PER_USER')
        $script:pbPpuAnnual = [math]::Round([decimal](Get-SkuMonthlyPrice 'PBI_PREMIUM_PER_USER') * 12, 2)
        $script:pbAddonAnnual = [math]::Round([decimal](Get-SkuMonthlyPrice 'PBI_PREMIUM_PER_USER_ADDON') * 12, 2)
        $script:pbProMonthly = [decimal](Get-SkuMonthlyPrice 'POWER_BI_PRO')
    }
    It 'Get-LoaEffectiveSkuSet: Microsoft 365 E5 with the plan off has no Power BI Pro alone, and has it beside the standalone' {
        $on = Get-PbMaps -Skus @('SPE_E5')
        (Get-LoaEffectiveSkuSet -SkuList @('SPE_E5') -SuiteIncludes $script:pbRows -DisabledPlans $on.Flat -LicenseOffTokens $null).Contains('POWER_BI_PRO') | Should -BeTrue -Because 'CONTROL: with the plan on the row provides it'
        $off = Get-PbMaps -Skus @('SPE_E5') -Off @{ SPE_E5 = @('BI_AZURE_P2') }
        $alone = Get-LoaEffectiveSkuSet -SkuList @('SPE_E5') -SuiteIncludes $script:pbRows -DisabledPlans $off.Flat -LicenseOffTokens $off.ByLicence
        $alone.Contains('POWER_BI_PRO') | Should -BeFalse
        $alone.Contains('EXCHANGEENTERPRISE') | Should -BeTrue -Because 'non-vacuity: the rest of the row is live'
        $besideMaps = Get-PbMaps -Skus @('SPE_E5', 'POWER_BI_PRO') -Off @{ SPE_E5 = @('BI_AZURE_P2') }
        (Get-LoaEffectiveSkuSet -SkuList @('SPE_E5', 'POWER_BI_PRO') -SuiteIncludes $script:pbRows -DisabledPlans $besideMaps.Flat -LicenseOffTokens $besideMaps.ByLicence).Contains('POWER_BI_PRO') | Should -BeTrue -Because 'the standalone part number enters'
    }
    It 'Build-UserContext reads it the same way' {
        (New-PbContext -Skus @('SPE_E5') -Off @{ SPE_E5 = @('BI_AZURE_P2') }).EffectiveSkuSet.Contains('POWER_BI_PRO') | Should -BeFalse
        (New-PbContext -Skus @('SPE_E5')).EffectiveSkuSet.Contains('POWER_BI_PRO') | Should -BeTrue -Because 'CONTROL: with the plan on'
    }
    It '175 withholds the swap to the Premium Per User add-on while the suite Power BI Pro is switched off' {
        $on = Invoke-PbSeat -Skus $script:pbPpuStack
        $swap = @(Get-PbTag $on 'PBI_OVERLAP')
        $swap.Count | Should -Be 1 -Because 'CONTROL: with the suite plan on, Path 2 books the swap'
        [decimal]$swap[0].Savings | Should -Be ($script:pbPpuAnnual - $script:pbAddonAnnual)
        (@($swap[0].Metadata.FlaggedSkus) -join ',') | Should -BeExactly 'PBI_PREMIUM_PER_USER'
        $swap[0].Text | Should -Match 'already gets Power BI Pro from their base suite'
        $off = Invoke-PbSeat -Skus $script:pbPpuStack -Off @{ SPE_E5 = @('BI_AZURE_P2') }
        @($off.Recs | Where-Object { $_.Tag -in @('PBI_OVERLAP', 'PBI_REVIEW') }).Count | Should -Be 0 -Because 'the swap needs a live Power BI Pro, and no new wording replaces it'
        @($off.Recs | Where-Object { $_.Text -match 'already gets Power BI Pro' }).Count | Should -Be 0
    }
    It '178 on a complete log with no events books the whole Premium Per User licence and no longer says the account holds Power BI Pro' {
        $on = Invoke-PbSeat -Skus $script:pbPpuStack -Traits @('active', 'pbiNoEvents')
        $off = Invoke-PbSeat -Skus $script:pbPpuStack -Traits @('active', 'pbiNoEvents') -Off @{ SPE_E5 = @('BI_AZURE_P2') }
        $onCard = @(Get-PbTag $on 'PBI_PPU_SHELFWARE'); $offCard = @(Get-PbTag $off 'PBI_PPU_SHELFWARE')
        $onCard.Count | Should -Be 1; $offCard.Count | Should -Be 1
        # CONTROL: 175's swap claims part of the licence first, so 178 counts the rest.
        [decimal]$onCard[0].Savings | Should -Be $script:pbAddonAnnual
        $onCard[0].Text | Should -Match ([regex]::Escape('This account already holds a Power BI Pro license, which covers content on shared capacity.'))
        [decimal]$offCard[0].Savings | Should -Be $script:pbPpuAnnual -Because '175 books nothing beside a switched-off suite Power BI Pro'
        $offCard[0].Text | Should -Match ([regex]::Escape("If Power BI is still used occasionally, a Power BI Pro license ($($script:pbEur)$($script:pbProMonthly.ToString('N2', [cultureinfo]::InvariantCulture))/mo) covers content on shared capacity."))
        $offCard[0].Text | Should -Not -Match 'already holds'
        foreach ($s in @($on, $off)) {
            [decimal](ConvertTo-StableDecimal (@($s.Recs | Where-Object { [int]$_.Tier -le 2 -and $_.Savings -gt 0 }) | Measure-Object -Property Savings -Sum).Sum) | Should -Be $script:pbPpuAnnual -Because 'the row counts the Premium Per User licence once either way'
        }
    }
    It '178 on a complete log with view-only events books the step down to Power BI Pro and offers the move instead of the release' {
        $on = Invoke-PbSeat -Skus $script:pbPpuStack -Traits @('active', 'pbiLogViewer')
        $off = Invoke-PbSeat -Skus $script:pbPpuStack -Traits @('active', 'pbiLogViewer') -Off @{ SPE_E5 = @('BI_AZURE_P2') }
        $onCard = @(Get-PbTag $on 'PBI_PPU_TO_PRO'); $offCard = @(Get-PbTag $off 'PBI_PPU_TO_PRO')
        $onCard.Count | Should -Be 1; $offCard.Count | Should -Be 1
        # CONTROL: 175's swap claims more than the step down, so 178 counts nothing beside it.
        [decimal]$onCard[0].Savings | Should -Be 0
        $onCard[0].Text | Should -Match ([regex]::Escape('Consider whether the Premium Per User license can be released, leaving the Power BI Pro license this account already holds.'))
        [decimal]$offCard[0].Savings | Should -Be ([math]::Round(($script:pbPpuAnnual - $script:pbProAnnual), 2))
        $offCard[0].Text | Should -Match ([regex]::Escape('Consider whether this account could move to a Power BI Pro license.'))
        $offCard[0].Text | Should -Not -Match 'already holds'
    }
}

Describe '240 -- stands down beside the Review claim of 070, and its own switched-off hedge stays where nothing claims first' {
    BeforeAll {
        $script:pb240Stack = @('SPE_E5', 'POWER_BI_PRO')
        $script:pb240Held = Invoke-PbSeat -Skus $script:pb240Stack -Off @{ SPE_E5 = @('BI_AZURE_P2') }
        $script:pb240No070 = Invoke-PbSeat -Skus $script:pb240Stack -Off @{ SPE_E5 = @('BI_AZURE_P2') } -Without @('DUPLICATE')
        $script:pb240No070On = Invoke-PbSeat -Skus $script:pb240Stack -Without @('DUPLICATE')
    }
    It 'books no second Power BI Pro card beside the claim of 070 on the switched-off suite plan' {
        @(Get-PbTag $script:pb240Held 'PBI_PRO_WASTE').Count | Should -Be 0
        $claims = @($script:pb240Held.Recs | Where-Object { $_.Savings -gt 0 -and $_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus') -and @($_.Metadata.FlaggedSkus) -contains 'POWER_BI_PRO' })
        $claims.Count | Should -Be 1 -Because 'the standalone Power BI Pro is counted once'
        $claims[0].Tag | Should -Be 'DUPLICATE'
        $claims[0].Confidence | Should -Be 'Review'
    }
    It 'CONTROL: with 070 left out, 240 books the standalone at Review behind its hedge -- the flat set still carries the plan name' {
        $script:pb240No070.Maps.Flat.Contains('BI_AZURE_P2') | Should -BeTrue
        $script:pb240No070.Maps.Flat.Contains('POWER_BI_PRO') | Should -BeFalse -Because 'the live standalone keeps the token out, so only the plan name reaches 240'
        $card = @(Get-PbTag $script:pb240No070 'PBI_PRO_WASTE')
        $card.Count | Should -Be 1
        $card[0].Confidence | Should -Be 'Review'
        [decimal]$card[0].Savings | Should -Be $script:pbProAnnual
        $card[0].Text | Should -Match ([regex]::Escape('The Power BI Pro service plan is switched off on at least one of this account''s license assignments'))
    }
    It 'CONTROL: with every plan on and 070 left out, 240 books at High without the hedge' {
        $card = @(Get-PbTag $script:pb240No070On 'PBI_PRO_WASTE')
        $card.Count | Should -Be 1
        $card[0].Confidence | Should -Be 'High'
        $card[0].Text | Should -Not -Match 'switched off'
    }
}
