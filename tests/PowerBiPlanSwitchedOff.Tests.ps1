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
    Import-Module "$PSScriptRoot\..\modules\RemediationEngine.psm1" -Force -DisableNameChecking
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
        param([string[]]$Skus, [string[]]$Traits = @('active'), [hashtable]$Off = @{}, [switch]$NoLicenseMap, [string[]]$Without = @(),
              # Audit finding 34: tenant data and context fields a test builds itself (an activity log run through the
              # real reducer), laid over what the traits set. Both default to nothing, so every older call is unchanged.
              [hashtable]$TenantOver = @{}, [hashtable]$Props = @{})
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
        foreach ($k in $Props.Keys) { $ctx.$k = $Props[$k] }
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
        foreach ($tk in $TenantOver.Keys) { if ($tk -eq '_TenantData') { foreach ($t in @($TenantOver[$tk])) { if ($tokens -notcontains $t) { $tokens.Add([string]$t) } } } else { $tenant[$tk] = $TenantOver[$tk] } }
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
        return @{ Recs = $recs; Ctx = $ctx; Maps = $m; Tenant = $tenant }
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
                -EntraData @{ AdminRoles = @{}; PimEligibleRoles = $null; PimActiveRoles = $null; CaDataLoaded = $true } `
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

# Audit finding 34 (2026-12-18). 177 chose the Premium Per User licence from the workspace and then, on an account whose
# Microsoft 365 E5 had Power BI Pro switched off, zeroed the cost and offered the plan toggle alone: on a Premium Per User
# workspace that remedy leaves the account out of compliance, and the row booked 0.00 instead of the add-on's 102.00. The
# action and the price are now chosen together from the workspace the log confirmed, the Power BI Pro base the account
# owns and the prices the catalogue carries.
#
# Every seat is a grid seat run through EVERY scenario, with the disabled-plan maps built by SkuInventory's own helpers
# and the activity log reduced by the collector's own ConvertTo-PbiUserProfile from raw rows. The workspace entries
# carry the keys Get-PbiData writes. Each row is then built by Build-UserRow and handed to Build-RemediationPlan, so
# the card text, the row's compliance cost and the package that acts on it are read off the same run.
Describe 'Audit finding 34 -- 177 selects the Power BI remedy and its price from the observed workspace' {
    BeforeAll {
        $script:f34Actions = Import-RemediationActions -Path (Join-Path $PSScriptRoot '..' 'remediation' 'RemediationActions.json')
        $script:f34Ws = '00000000-0000-4000-8000-0000000000b1'
        $script:f34Ws2 = '00000000-0000-4000-8000-0000000000b2'
        $script:f34Ds = '00000000-0000-4000-8000-0000000000e1'
        $script:f34CostCol = 'Estimated Compliance Cost (EUR)'
        $script:f34Action = 'Power BI consumers (Pro / Premium Per User)'
        $script:f34ProAnnual = [math]::Round([decimal](Get-SkuMonthlyPrice 'POWER_BI_PRO') * 12, 2)
        $script:f34PpuAnnual = [math]::Round([decimal](Get-SkuMonthlyPrice 'PBI_PREMIUM_PER_USER') * 12, 2)
        $script:f34AddonAnnual = [math]::Round([decimal](Get-SkuMonthlyPrice 'PBI_PREMIUM_PER_USER_ADDON') * 12, 2)

        # A workspace entry as Get-PbiData writes it. Premium Per User: dedicated, the capacity's SKU 'PPU'. Ordinary:
        # shared capacity, so no capacity, no SKU and no state. The two differ by nothing else -- same id, same name.
        function script:New-F34Ws {
            param([ValidateSet('Ppu', 'Shared', 'F64')][string]$Kind, [string]$Name = 'Contoso Sales')
            $e = @{ Name = $Name; CapacityId = ''; Sku = ''; CapacityState = ''; AllowsFreeViewers = $false; IsPpu = $false; IsTrial = $false
                    IsUnresolvedCapacity = $false; Type = 'Workspace'; IsShared = $true }
            if ($Kind -eq 'Ppu') { $e.CapacityId = '00000000-0000-4000-8000-0000000000c2'; $e.Sku = 'PPU'; $e.CapacityState = 'Active'; $e.IsPpu = $true }
            if ($Kind -eq 'F64') { $e.CapacityId = '00000000-0000-4000-8000-0000000000c1'; $e.Sku = 'F64'; $e.CapacityState = 'Active'; $e.AllowsFreeViewers = $true }
            return $e
        }
        # One raw activity-log row. IsSuccess is stamped only when given: most operations return none.
        function script:New-F34Row {
            param([string]$WorkspaceId = $script:f34Ws, [string]$Activity = 'ViewReport', [object]$IsSuccess)
            $row = [PSCustomObject]@{ UserId = $script:pbUpn; Activity = $Activity; WorkspaceId = $WorkspaceId; DatasetId = $script:f34Ds; CreationTime = '2026-12-01T10:00:00Z' }
            if ($PSBoundParameters.ContainsKey('IsSuccess')) { $row | Add-Member -NotePropertyName 'IsSuccess' -NotePropertyValue $IsSuccess -Force }
            return $row
        }
        # The seat's tenant data and stamped fields from raw rows, through the real reducer. The log and the inventory
        # are read in full; the tenant owns no qualifying capacity unless a workspace says so.
        function script:New-F34Log {
            param([object[]]$Rows, [hashtable]$Workspaces)
            $log = ConvertTo-PbiUserProfile -Rows $Rows
            $datasets = @{}
            if ($Workspaces.ContainsKey($script:f34Ws)) { $datasets[$script:f34Ds] = $script:f34Ws }
            $capacity = @($Workspaces.Values | Where-Object { $_.AllowsFreeViewers }).Count -gt 0
            $props = @{ PbiRole = 'None'; PbiEventCount = 0 }
            if ($log.ContainsKey($script:pbUpn)) { $props = @{ PbiRole = [string]$log[$script:pbUpn].Role; PbiEventCount = [int]$log[$script:pbUpn].EventCount; PbiClients = 'Power BI Web' } }
            return @{
                Props = $props
                Tenant = @{ _TenantData = @('PbiActivityData'); PbiActivityLoaded = $true; PbiActivityComplete = $true; PbiActivityWindowDays = 27; PbiActivityDaysRead = 28
                            PbiActivityProfile = $log; PbiWorkspaceMap = $Workspaces; PbiDatasetMap = $datasets; PbiWorkspaceMapComplete = $true
                            HasQualifyingPbiCapacity = $capacity }
            }
        }
        # A seat with that log, run through every scenario; then the row and the plan built from its Power BI cards
        # ALONE (every PBI_* card the run produced, and no other), so a package the seat joins is one a Power BI card
        # put it in. The grid seat carries unrelated cards of its own, which would join packages of their own.
        function script:Invoke-F34 {
            param([string[]]$Skus, [hashtable]$Off = @{}, [object[]]$Rows, [hashtable]$Workspaces)
            $log = New-F34Log -Rows $Rows -Workspaces $Workspaces
            $seat = Invoke-PbSeat -Skus $Skus -Off $Off -TenantOver $log.Tenant -Props $log.Props
            $recs = [Recommendation[]]@($seat.Recs | Where-Object { $_.Tag -like 'PBI_*' })
            $row = Build-UserRow -Context $seat.Ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs)
            $plan = Build-RemediationPlan -UserRows @(@($row) | ConvertTo-Csv | ConvertFrom-Csv) -ActionData $script:f34Actions -Config @{ HourlyRateEUR = [decimal]125 } -SkuData $script:pbSkuData
            $packages = @(@($plan.Phases | ForEach-Object { $_.Packages }) + @($plan.ComplianceLane) | Where-Object { $_ })
            return @{
                Seat = $seat; Row = $row; Plan = $plan; Card = @(Get-PbTag $seat 'PBI_UNLICENSED_CONSUMER')
                RowCost = [decimal](ConvertTo-StableDecimal $row.$($script:f34CostCol))
                # Every package of the plan that this seat is a member of, by its Action.
                Actions = [string[]]@($packages | Where-Object { @($_.Users | ForEach-Object { $_.UPN }) -contains $script:pbUpn } | ForEach-Object { $_.Action })
                Compliance = @($plan.ComplianceLane | Where-Object { $_.Action -eq $script:f34Action })
            }
        }
        function script:Get-F34Money { param([decimal]$Amount) return "Estimated compliance cost: $($script:pbEur)$($Amount.ToString('N2', [cultureinfo]::InvariantCulture))/yr." }
        # A price list with rows removed or replaced for one call, restored whatever happens.
        function script:Invoke-F34Priced {
            param([hashtable]$Prices, [scriptblock]$Body)
            $saved = @{}
            foreach ($k in $Prices.Keys) { $saved[$k] = $script:pbSkuData.MonthlyPrices[$k] }
            try {
                foreach ($k in $Prices.Keys) { if ($null -eq $Prices[$k]) { $script:pbSkuData.MonthlyPrices.Remove($k) } else { $script:pbSkuData.MonthlyPrices[$k] = [decimal]$Prices[$k] } }
                return (& $Body)
            } finally { foreach ($k in $saved.Keys) { $script:pbSkuData.MonthlyPrices[$k] = $saved[$k] } }
        }
        $script:f34E5Off = @{ SPE_E5 = @('BI_AZURE_P2') }
        $script:f34Ppu = Invoke-F34 -Skus @('SPE_E5') -Off $script:f34E5Off -Rows @((New-F34Row), (New-F34Row)) -Workspaces @{ $script:f34Ws = (New-F34Ws Ppu) }
        $script:f34Shared = Invoke-F34 -Skus @('SPE_E5') -Off $script:f34E5Off -Rows @((New-F34Row), (New-F34Row)) -Workspaces @{ $script:f34Ws = (New-F34Ws Shared) }
    }

    It 'premise: the three prices are in the catalogue and the add-on is the cheapest step to Premium Per User' {
        $script:f34ProAnnual | Should -Be 145.20d
        $script:f34AddonAnnual | Should -Be 102.00d
        $script:f34PpuAnnual | Should -Be 249.60d
        @($script:pbRows['SPE_E5']) | Should -Contain 'POWER_BI_PRO'
        @($script:pbRows['SPE_E3']) | Should -Not -Contain 'POWER_BI_PRO'
    }
    It 'THE PAIR: Microsoft 365 E5 with Power BI Pro switched off books the add-on on a Premium Per User workspace and nothing on an ordinary one' {
        # MUTANT (named in the brief): zero the purchase whenever bundled Pro is off -> the first figure reads 0 and
        # the pair no longer differs.
        $script:f34Ppu.Card.Count | Should -Be 1; $script:f34Shared.Card.Count | Should -Be 1
        [decimal]$script:f34Ppu.Card[0].ComplianceCost | Should -Be $script:f34AddonAnnual
        [decimal]$script:f34Shared.Card[0].ComplianceCost | Should -Be 0
        [decimal]$script:f34Ppu.Card[0].ComplianceCost | Should -Not -Be ([decimal]$script:f34Shared.Card[0].ComplianceCost) -Because 'the two seats differ by the workspace alone'
        foreach ($s in @($script:f34Ppu, $script:f34Shared)) { [decimal]$s.Card[0].Savings | Should -Be 0 -Because 'a compliance cost is never a saving' }
        # Non-vacuity: the two seats are the same seat but for the workspace entry.
        ($script:f34Ppu.Seat.Ctx.SkuList -join ',') | Should -BeExactly ($script:f34Shared.Seat.Ctx.SkuList -join ',')
        Get-PbSorted $script:f34Ppu.Seat.Maps.Flat | Should -BeExactly (Get-PbSorted $script:f34Shared.Seat.Maps.Flat)
        Get-PbSorted $script:f34Ppu.Seat.Maps.Flat | Should -BeExactly 'BI_AZURE_P2;POWER_BI_PRO'
        $script:f34Ppu.Seat.Tenant.PbiWorkspaceMap[$script:f34Ws].IsPpu | Should -BeTrue
        $script:f34Shared.Seat.Tenant.PbiWorkspaceMap[$script:f34Ws].IsPpu | Should -BeFalse
        [int]$script:f34Ppu.Seat.Tenant.PbiActivityProfile[$script:pbUpn].ViewerEventCount | Should -Be 2 -Because 'the reducer counted both views'
    }
    It 'the Premium Per User card names the add-on, says the plan must be switched back on, and ends on the 102.00 it books' {
        $text = $script:f34Ppu.Card[0].Text
        $text | Should -Match ([regex]::Escape('Consuming content in a Premium Per User workspace requires a Premium Per User license, and this account holds none.'))
        $text | Should -Match ([regex]::Escape("Its $(Resolve-SkuFriendlyName 'SPE_E5') suite includes Power BI Pro, but that service plan is turned off for this account."))
        $text | Should -Match ([regex]::Escape('Consider turning that service plan back on for this account and assigning the Premium Per User add-on, or removing its access to that content.'))
        $text | Should -Match ([regex]::Escape('The add-on builds on Power BI Pro, so that service plan must be on before the add-on takes effect.'))
        $text | Should -Match ([regex]::Escape('The suite already covers Power BI Pro, so only the add-on is costed.'))
        $text | Should -Not -Match 'no compliance cost is booked'
        $text.Trim() | Should -Match ([regex]::Escape((Get-F34Money $script:f34AddonAnnual)) + '$') -Because 'the money sentence is last and ends on the amount (the chip contract)'
        $script:f34Ppu.Card[0].Confidence | Should -Be 'High'
    }
    It 'CONTROL: the ordinary workspace keeps the free plan toggle, word for word, and prints no amount' {
        $text = $script:f34Shared.Card[0].Text
        $text | Should -Match ([regex]::Escape('Viewing that content requires a Power BI Pro or Premium Per User license, and this account holds none.'))
        $text | Should -Match ([regex]::Escape('Consider turning that service plan back on for this account, or removing its access to that content.'))
        $text | Should -Match ([regex]::Escape('The suite already covers this license, so no compliance cost is booked here.'))
        $text | Should -Not -Match 'add-on'
        $text | Should -Not -Match 'Estimated compliance cost'
        $script:f34Shared.Card[0].Confidence | Should -Be 'High'
    }
    It 'the row and the package carry the same figure as the card, and the seat joins the Power BI compliance control alone' {
        $script:f34Ppu.RowCost | Should -Be $script:f34AddonAnnual
        $script:f34Shared.RowCost | Should -Be 0
        foreach ($s in @($script:f34Ppu, $script:f34Shared)) {
            [decimal](ConvertTo-StableDecimal $s.Row.'Estimated Annual Savings (EUR)') | Should -Be 0
            "$($s.Row.'Remediation Ineligible Tags')" | Should -BeNullOrEmpty -Because 'a verified purchase or plan toggle is a control a package acts on'
            ($s.Actions -join '|') | Should -BeExactly $script:f34Action
            $s.Compliance.Count | Should -Be 1
            (@($s.Compliance[0].Tags) -join ',') | Should -BeExactly 'PBI_UNLICENSED_CONSUMER'
            @($s.Plan.Unplanned).Count | Should -Be 0
        }
        [decimal]$script:f34Ppu.Compliance[0].ComplianceCostEUR | Should -Be $script:f34AddonAnnual
        [decimal]$script:f34Shared.Compliance[0].ComplianceCostEUR | Should -Be 0
        [decimal]$script:f34Ppu.Plan.Totals.ComplianceCostEUR | Should -Be $script:f34AddonAnnual
        [decimal]$script:f34Ppu.Plan.Totals.SavingsEUR | Should -Be 0
        # The action the package generates names the remedy the card chose.
        $steps = "$($script:f34Ppu.Compliance[0].Steps)"
        $steps | Should -Match 'Premium Per User add-on'
        $steps | Should -Match 'switch(ed)? .*back on'
    }
    It 'both switched-off bundles: <Suite> books <Owed> on the Premium Per User workspace and 0 on the ordinary one' -ForEach @(
        @{ Suite = 'SPE_E5'; Owed = 102.00 }
        @{ Suite = 'ENTERPRISEPREMIUM'; Owed = 102.00 }
    ) {
        $off = @{ $Suite = @('BI_AZURE_P2') }
        $ppu = Invoke-F34 -Skus @($Suite) -Off $off -Rows @((New-F34Row)) -Workspaces @{ $script:f34Ws = (New-F34Ws Ppu) }
        $shared = Invoke-F34 -Skus @($Suite) -Off $off -Rows @((New-F34Row)) -Workspaces @{ $script:f34Ws = (New-F34Ws Shared) }
        $ppu.Card.Count | Should -Be 1; $shared.Card.Count | Should -Be 1
        [decimal]$ppu.Card[0].ComplianceCost | Should -Be ([decimal]$Owed)
        $ppu.RowCost | Should -Be ([decimal]$Owed)
        [decimal]$shared.Card[0].ComplianceCost | Should -Be 0
        $ppu.Card[0].Text | Should -Match ([regex]::Escape("Its $(Resolve-SkuFriendlyName $Suite) suite includes Power BI Pro"))
    }
    It 'the flat set alone decides the base: the plan name without the token (an older inventory) books the same 102.00' {
        $log = New-F34Log -Rows @((New-F34Row)) -Workspaces @{ $script:f34Ws = (New-F34Ws Ppu) }
        $nameOnly = [System.Collections.Generic.HashSet[string]]::new([string[]]@('BI_AZURE_P2'), [StringComparer]::OrdinalIgnoreCase)
        $over = @{}; foreach ($k in $log.Tenant.Keys) { $over[$k] = $log.Tenant[$k] }
        $over.UserDisabledPlansMap = @{ $script:pbUpn = $nameOnly }
        $seat = Invoke-PbSeat -Skus @('SPE_E5') -TenantOver $over -Props $log.Props -NoLicenseMap
        $card = @(Get-PbTag $seat 'PBI_UNLICENSED_CONSUMER')
        $card.Count | Should -Be 1
        [decimal]$card[0].ComplianceCost | Should -Be $script:f34AddonAnnual
    }
    It 'two suites that both carry Power BI Pro stay silent on either workspace -- the flat set cannot say which one is off' {
        foreach ($kind in @('Ppu', 'Shared')) {
            $r = Invoke-F34 -Skus @('SPE_E5', 'ENTERPRISEPREMIUM') -Off $script:f34E5Off -Rows @((New-F34Row)) -Workspaces @{ $script:f34Ws = (New-F34Ws $kind) }
            $r.Card.Count | Should -Be 0 -Because "$kind : the other suite may still license the account"
            $r.RowCost | Should -Be 0
        }
    }
    It 'a FAILED view of the Premium Per User workspace is never Premium Per User evidence: <Name>' -ForEach @(
        @{ Name = 'IsSuccess false'; Value = $false }
        @{ Name = 'IsSuccess "False"'; Value = 'False' }
    ) {
        # The refused view of the Premium Per User workspace sits beside a real view of an ordinary one, so the card
        # still fires -- and must price the ordinary workspace, which the suite's own plan covers for nothing.
        $ws = @{ $script:f34Ws = (New-F34Ws Ppu -Name 'Contoso Premium'); $script:f34Ws2 = (New-F34Ws Shared) }
        $failed = Invoke-F34 -Skus @('SPE_E5') -Off $script:f34E5Off -Workspaces $ws -Rows @((New-F34Row -IsSuccess $Value), (New-F34Row -WorkspaceId $script:f34Ws2))
        $failed.Card.Count | Should -Be 1
        [decimal]$failed.Card[0].ComplianceCost | Should -Be 0
        $failed.Card[0].Text | Should -Not -Match 'Contoso Premium' -Because 'the refused workspace is not on the card'
        $failed.Card[0].Text | Should -Not -Match 'add-on'
        [int]$failed.Seat.Tenant.PbiActivityProfile[$script:pbUpn].FailedEventCount | Should -Be 1 -Because 'non-vacuity: the reducer saw the refused row'
        # CONTROL, and the half that fails before the fix: the same two rows with the view SUCCEEDING owe the add-on.
        $ok = Invoke-F34 -Skus @('SPE_E5') -Off $script:f34E5Off -Workspaces $ws -Rows @((New-F34Row -IsSuccess $true), (New-F34Row -WorkspaceId $script:f34Ws2))
        [decimal]$ok.Card[0].ComplianceCost | Should -Be $script:f34AddonAnnual
        $ok.Card[0].Text | Should -Match '2 workspaces on shared capacity'
        # And a seat whose ONLY row is the refused view has no card at all.
        $only = Invoke-F34 -Skus @('SPE_E5') -Off $script:f34E5Off -Workspaces $ws -Rows @((New-F34Row -IsSuccess $Value))
        $only.Card.Count | Should -Be 0
        $only.RowCost | Should -Be 0
    }
    It 'an unresolved or unlisted workspace is never Premium Per User evidence either' {
        $unresolved = New-F34Ws Ppu -Name 'Contoso Premium'; $unresolved.IsUnresolvedCapacity = $true
        $ws = @{ $script:f34Ws = $unresolved; $script:f34Ws2 = (New-F34Ws Shared) }
        $r = Invoke-F34 -Skus @('SPE_E5') -Off $script:f34E5Off -Workspaces $ws -Rows @((New-F34Row), (New-F34Row -WorkspaceId $script:f34Ws2))
        [decimal]$r.Card[0].ComplianceCost | Should -Be 0
        $gone = Invoke-F34 -Skus @('SPE_E5') -Off $script:f34E5Off -Workspaces @{ $script:f34Ws2 = (New-F34Ws Shared) } -Rows @((New-F34Row), (New-F34Row -WorkspaceId $script:f34Ws2))
        [decimal]$gone.Card[0].ComplianceCost | Should -Be 0
        # CONTROL: resolved, the same rows owe the add-on.
        $ws[$script:f34Ws] = (New-F34Ws Ppu -Name 'Contoso Premium')
        [decimal](Invoke-F34 -Skus @('SPE_E5') -Off $script:f34E5Off -Workspaces $ws -Rows @((New-F34Row), (New-F34Row -WorkspaceId $script:f34Ws2))).Card[0].ComplianceCost | Should -Be $script:f34AddonAnnual
    }
    It 'mixed ordinary and Premium Per User successes price the HIGHER requirement once, as a viewer or as an author' {
        $ws = @{ $script:f34Ws = (New-F34Ws Ppu -Name 'Contoso Premium'); $script:f34Ws2 = (New-F34Ws Shared) }
        foreach ($activity in @('ViewReport', 'EditReport')) {
            $r = Invoke-F34 -Skus @('SPE_E5') -Off $script:f34E5Off -Workspaces $ws -Rows @((New-F34Row -Activity $activity), (New-F34Row -WorkspaceId $script:f34Ws2))
            $r.Card.Count | Should -Be 1 -Because "$activity : one card for the seat"
            [decimal]$r.Card[0].ComplianceCost | Should -Be $script:f34AddonAnnual -Because "$activity : the add-on, once"
            $r.RowCost | Should -Be $script:f34AddonAnnual
            @([regex]::Matches($r.Card[0].Text, 'Estimated compliance cost')).Count | Should -Be 1
            $r.Card[0].Text | Should -Match 'Contoso Premium'
        }
    }
    It 'Microsoft 365 E3 with no Power BI Pro: the Premium Per User workspace books the cheaper of the pair and the full licence, the ordinary one Power BI Pro' {
        $ppu = Invoke-F34 -Skus @('SPE_E3') -Rows @((New-F34Row)) -Workspaces @{ $script:f34Ws = (New-F34Ws Ppu) }
        $shared = Invoke-F34 -Skus @('SPE_E3') -Rows @((New-F34Row)) -Workspaces @{ $script:f34Ws = (New-F34Ws Shared) }
        $pair = $script:f34ProAnnual + $script:f34AddonAnnual
        $pair | Should -Be 247.20d; $pair | Should -BeLessThan $script:f34PpuAnnual
        [decimal]$ppu.Card[0].ComplianceCost | Should -Be $pair -Because 'Power BI Pro plus the add-on, booked once, never beside the full licence'
        $ppu.RowCost | Should -Be $pair
        $ppu.Card[0].Text | Should -Match ([regex]::Escape('Consider assigning a Power BI Pro license and the Premium Per User add-on to this account.'))
        $ppu.Card[0].Text | Should -Match ([regex]::Escape('Together they cost less than a full Premium Per User license.'))
        $ppu.Card[0].Text.Trim() | Should -Match ([regex]::Escape((Get-F34Money $pair)) + '$')
        [decimal]$ppu.Compliance[0].ComplianceCostEUR | Should -Be $pair
        # CONTROL: on the ordinary workspace standalone Power BI Pro suffices, as before.
        [decimal]$shared.Card[0].ComplianceCost | Should -Be $script:f34ProAnnual
        $shared.Card[0].Text | Should -Match ([regex]::Escape('Consider assigning a Power BI Pro license to this account.'))
        $shared.Card[0].Text | Should -Not -Match 'add-on'
    }
    It 'the cheaper remedy wins whichever it is: a dearer add-on yields to the full licence, with or without an owned base' {
        # An add-on at 30.00 a month (360.00 a year) is dearer than the full licence (249.60) on its own.
        Invoke-F34Priced -Prices @{ PBI_PREMIUM_PER_USER_ADDON = 30 } -Body {
            $owned = Invoke-F34 -Skus @('SPE_E5') -Off $script:f34E5Off -Rows @((New-F34Row)) -Workspaces @{ $script:f34Ws = (New-F34Ws Ppu) }
            [decimal]$owned.Card[0].ComplianceCost | Should -Be $script:f34PpuAnnual -Because 'only the increment (360.00) is compared with the full licence'
            $owned.Card[0].Text | Should -Match ([regex]::Escape('Consider assigning a Premium Per User license to this account.'))
            $owned.Card[0].Text | Should -Not -Match 'add-on'
            $none = Invoke-F34 -Skus @('SPE_E3') -Rows @((New-F34Row)) -Workspaces @{ $script:f34Ws = (New-F34Ws Ppu) }
            [decimal]$none.Card[0].ComplianceCost | Should -Be $script:f34PpuAnnual
            $none.RowCost | Should -Be $script:f34PpuAnnual
        }
        # CONTROL: on the live list the owned base compares 102.00, not 247.20, with the full licence.
        [decimal]$script:f34Ppu.Card[0].ComplianceCost | Should -Be $script:f34AddonAnnual
    }
    It 'no price for the add-on: the full Premium Per User licence is the remedy, priced once, and the card says why' {
        Invoke-F34Priced -Prices @{ PBI_PREMIUM_PER_USER_ADDON = $null } -Body {
            $r = Invoke-F34 -Skus @('SPE_E5') -Off $script:f34E5Off -Rows @((New-F34Row)) -Workspaces @{ $script:f34Ws = (New-F34Ws Ppu) }
            [decimal]$r.Card[0].ComplianceCost | Should -Be $script:f34PpuAnnual
            $r.RowCost | Should -Be $script:f34PpuAnnual
            $r.Card[0].Text | Should -Match ([regex]::Escape('Consider assigning a Premium Per User license to this account.'))
            $r.Card[0].Text | Should -Match ([regex]::Escape('The Premium Per User add-on is not in the current price list, so the full license is quoted.'))
            $r.Card[0].Text.Trim() | Should -Match ([regex]::Escape((Get-F34Money $script:f34PpuAnnual)) + '$')
            ($r.Actions -join '|') | Should -BeExactly $script:f34Action
            "$($r.Row.'Remediation Ineligible Tags')" | Should -BeNullOrEmpty
        }
    }
    It 'CARD ALONE -- no price for any Premium Per User remedy: Review, cost unavailable, EUR 0 savings, and the seat enters no package (<Name>)' -ForEach @(
        @{ Name = 'Microsoft 365 E5, plan off'; Skus = @('SPE_E5'); Off = @{ SPE_E5 = @('BI_AZURE_P2') } }
        @{ Name = 'Microsoft 365 E3, no base'; Skus = @('SPE_E3'); Off = @{} }
    ) {
        Invoke-F34Priced -Prices @{ PBI_PREMIUM_PER_USER_ADDON = $null; PBI_PREMIUM_PER_USER = $null } -Body {
            $r = Invoke-F34 -Skus $Skus -Off $Off -Rows @((New-F34Row)) -Workspaces @{ $script:f34Ws = (New-F34Ws Ppu) }
            $r.Card.Count | Should -Be 1
            $r.Card[0].Confidence | Should -Be 'Review'
            [decimal]$r.Card[0].ComplianceCost | Should -Be 0
            [decimal]$r.Card[0].Savings | Should -Be 0
            $r.Card[0].Text | Should -Match ([regex]::Escape('Premium Per User is not in the current price list, so no compliance cost is quoted.'))
            $r.Card[0].Text | Should -Not -Match 'Estimated compliance cost'
            $r.Card[0].Text | Should -Not -Match 'no compliance cost is booked' -Because 'an unavailable cost is never worded as a free remedy'
            $r.RowCost | Should -Be 0
            # R1: the marker column names the tag, and the plan built from this one row has no package and no
            # Unplanned line carrying the seat.
            @("$($r.Row.'Remediation Ineligible Tags')" -split ';' | ForEach-Object { $_.Trim() } | Where-Object { $_ }) | Should -Contain 'PBI_UNLICENSED_CONSUMER'
            "$($r.Row.'All Tags')" | Should -Match 'PBI_UNLICENSED_CONSUMER' -Because 'non-vacuity: the card is on the row'
            $r.Actions.Count | Should -Be 0 -Because "the seat joins no package; it joined: $($r.Actions -join ' | ')"
            @($r.Plan.ComplianceLane).Count | Should -Be 0
            @($r.Plan.Unplanned | Where-Object { $_.Tag -eq 'PBI_UNLICENSED_CONSUMER' }).Count | Should -Be 0
            [decimal]$r.Plan.Totals.ComplianceCostEUR | Should -Be 0
        }
        # CONTROL: priced, the same seat is a member of the Power BI compliance control.
        $priced = Invoke-F34 -Skus $Skus -Off $Off -Rows @((New-F34Row)) -Workspaces @{ $script:f34Ws = (New-F34Ws Ppu) }
        ($priced.Actions -join '|') | Should -BeExactly $script:f34Action
        $priced.Card[0].Metadata['RemediationIneligible'] | Should -Not -BeTrue
    }
    It 'an account that already holds Premium Per User is silent in a Premium Per User workspace: <Name>' -ForEach @(
        @{ Name = 'the full licence beside Microsoft 365 E3'; Skus = @('SPE_E3', 'PBI_PREMIUM_PER_USER'); Off = @{} }
        @{ Name = 'the full licence beside Microsoft 365 E5 with the suite plan off'; Skus = @('SPE_E5', 'PBI_PREMIUM_PER_USER'); Off = @{ SPE_E5 = @('BI_AZURE_P2') } }
    ) {
        $r = Invoke-F34 -Skus $Skus -Off $Off -Rows @((New-F34Row)) -Workspaces @{ $script:f34Ws = (New-F34Ws Ppu) }
        $r.Card.Count | Should -Be 0
        $r.RowCost | Should -Be 0
        $r.Actions | Should -Not -Contain $script:f34Action
    }
    It 'an active standalone Power BI Pro on ORDINARY shared content is outside 177: 176 keeps its own blocked-viewer review at EUR 0, in the review-only action' {
        # Until the follow-up to audit finding 34 this case ran on a Premium Per User workspace and pinned the silence
        # there as designed. That silence was the gap: the Premium Per User seat is now the add-on Context at the end
        # of this Describe, and this test keeps what was right about it -- a live Power BI Pro covers ordinary shared
        # content, so 177 is silent and 176's review stands alone.
        $r = Invoke-F34 -Skus @('SPE_E3', 'POWER_BI_PRO') -Rows @((New-F34Row), (New-F34Row)) -Workspaces @{ $script:f34Ws = (New-F34Ws Shared) }
        $r.Card.Count | Should -Be 0 -Because 'a live Power BI Pro covers ordinary shared content'
        $blocked = @(Get-PbTag $r.Seat 'PBI_VIEWER_BLOCKED')
        $blocked.Count | Should -Be 1
        $blocked[0].Confidence | Should -Be 'Review'
        [decimal]$blocked[0].Savings | Should -Be 0
        [decimal]$blocked[0].ComplianceCost | Should -Be 0
        $r.RowCost | Should -Be 0
        [decimal](ConvertTo-StableDecimal $r.Row.'Estimated Annual Savings (EUR)') | Should -Be 0
        # CARD ALONE: the only package the seat joins is 176's named review-only (Hygiene) action.
        ($r.Actions -join '|') | Should -BeExactly 'Not Free-eligible until content is on F64+/P'
        $script:f34Actions.Actions['PBI_VIEWER_BLOCKED'].Hygiene | Should -BeTrue
        @($r.Plan.ComplianceLane).Count | Should -Be 0
        [decimal]$r.Plan.Totals.SavingsEUR | Should -Be 0
    }
    It 'whole-seat removal and an unlicensed account keep booking nothing on a Premium Per User workspace' {
        $def = @($script:pbScenarios | Where-Object { $_.Tag -eq 'PBI_UNLICENSED_CONSUMER' })[0]
        $log = New-F34Log -Rows @((New-F34Row)) -Workspaces @{ $script:f34Ws = (New-F34Ws Ppu) }
        # Unlicensed: no licence at all.
        $seat = Invoke-PbSeat -Skus @() -TenantOver $log.Tenant -Props (@{ IsLicensed = $false } + $log.Props)
        $card = @(Get-PbTag $seat 'PBI_UNLICENSED_CONSUMER')
        $card.Count | Should -Be 1
        [decimal]$card[0].ComplianceCost | Should -Be 0
        $card[0].Text | Should -Match ([regex]::Escape('This account holds no license at all, so no compliance cost is booked here.'))
        $card[0].Text | Should -Match ([regex]::Escape('Consider assigning a Premium Per User license to this account.'))
        $card[0].Metadata['RemediationIneligible'] | Should -Not -BeTrue
        # Whole-seat removal claimed by an earlier card, on the seat whose suite plan is off: the suite is on its way
        # out, so it is no base, nothing is booked and the add-on is not offered.
        $e5 = Invoke-PbSeat -Skus @('SPE_E5') -Off $script:f34E5Off -TenantOver $log.Tenant -Props $log.Props
        $claim = [Recommendation]::new(); $claim.Tag = 'DORMANT'; $claim.Tier = 1; $claim.Savings = [decimal]$e5.Ctx.AnnualCost
        $prior = [System.Collections.Generic.Dictionary[string, System.Collections.Generic.List[Recommendation]]]::new([StringComparer]::OrdinalIgnoreCase)
        $prior['DORMANT'] = [System.Collections.Generic.List[Recommendation]]::new(); $prior['DORMANT'].Add($claim)
        (Test-AnyFullRemovalClaimed $prior) | Should -BeTrue -Because 'non-vacuity: the stub is a full-removal claim'
        $claimed = @(& $def.Evaluate $e5.Ctx $prior $e5.Tenant | Where-Object { $null -ne $_ })
        $claimed.Count | Should -Be 1
        [decimal]$claimed[0].ComplianceCost | Should -Be 0
        $claimed[0].Text | Should -Match ([regex]::Escape('This account is also flagged for license removal elsewhere in this assessment, so no compliance cost is booked here.'))
        $claimed[0].Text | Should -Not -Match 'add-on'
        $claimed[0].Text | Should -Not -Match 'Estimated compliance cost'
        # CONTROL: unclaimed, the same seat and tenant owe the add-on.
        $free = @(& $def.Evaluate $e5.Ctx ([System.Collections.Generic.Dictionary[string, System.Collections.Generic.List[Recommendation]]]::new([StringComparer]::OrdinalIgnoreCase)) $e5.Tenant | Where-Object { $null -ne $_ })
        [decimal]$free[0].ComplianceCost | Should -Be $script:f34AddonAnnual
    }
    It 'finding 48 stays separate: a partly read log weakens the confidence and leaves the remedy and the figure alone' {
        $log = New-F34Log -Rows @((New-F34Row)) -Workspaces @{ $script:f34Ws = (New-F34Ws Ppu) }
        $log.Tenant.PbiActivityComplete = $false
        $seat = Invoke-PbSeat -Skus @('SPE_E5') -Off $script:f34E5Off -TenantOver $log.Tenant -Props $log.Props
        $card = @(Get-PbTag $seat 'PBI_UNLICENSED_CONSUMER')
        $card[0].Confidence | Should -Be 'Review'
        [decimal]$card[0].ComplianceCost | Should -Be $script:f34AddonAnnual
        $card[0].Metadata['RemediationIneligible'] | Should -Not -BeTrue -Because 'the cost is stated, so the control stays in its package'
    }

    # Owner decision on PR #475 (2026-12-18). The reducer keeps counting a row unless the log says it failed, but a
    # row whose IsSuccess is PRESENT and unreadable (null, blank or not a status) is activity, not affirmative
    # compliance evidence: alone it must never establish the Premium Per User charge. A row with NO IsSuccess
    # property is a different thing -- it is the documented shape of a view row (Learn, Admin - Get Activity Events:
    # every ViewReport and ViewDashboard sample omits it) -- and keeps confirming. Each case below runs the real
    # reducer, every scenario, Build-UserRow and Build-RemediationPlan, and reads the cost, the confidence, the
    # wording and the package.
    #   MUTANT u1: the reducer confirms every counted row            -> the null / blank / malformed cases book 102.00.
    #   MUTANT u2: the facts helper raises PPU on IsPpu alone        -> the same cases book 102.00.
    #   MUTANT u3: the reducer reads an absent property as uncertain -> the missing-property case books nothing.
    Context 'IsSuccess: activity evidence is not affirmative Premium Per User evidence' {
        BeforeAll {
            $script:f34Unsure = 'The log does not state whether these events succeeded, so a Premium Per User requirement is not confirmed.'
            $script:f34UnsurePart = 'The log does not state whether the events in Premium Per User content succeeded, so that content is not costed here.'
            $script:f34ConfirmFirst = 'Consider confirming that this account opened that content before assigning a license.'
            $script:f34NoCostYet = 'No compliance cost is booked until that is confirmed.'
            $script:f34PpuMap = @{ $script:f34Ws = (New-F34Ws Ppu) }
            $script:f34MixedMap = @{ $script:f34Ws = (New-F34Ws Ppu -Name 'Contoso PPU'); $script:f34Ws2 = (New-F34Ws Shared -Name 'Contoso Finance') }
        }

        It 'explicit success (<Name>) on the Premium Per User workspace books the add-on at High confidence, in its package' -ForEach @(
            @{ Name = 'boolean true'; Value = $true }
            @{ Name = 'the string True'; Value = 'True' }
            @{ Name = 'the number 1'; Value = 1 }
        ) {
            $r = Invoke-F34 -Skus @('SPE_E5') -Off $script:f34E5Off -Rows @((New-F34Row -IsSuccess $Value)) -Workspaces $script:f34PpuMap
            $r.Card.Count | Should -Be 1
            [decimal]$r.Card[0].ComplianceCost | Should -Be $script:f34AddonAnnual
            $r.RowCost | Should -Be $script:f34AddonAnnual
            $r.Card[0].Confidence | Should -Be 'High'
            $r.Card[0].Text | Should -Not -Match 'does not state'
            "$($r.Row.'Remediation Ineligible Tags')" | Should -BeNullOrEmpty
            ($r.Actions -join '|') | Should -BeExactly $script:f34Action
            [int]$r.Seat.Tenant.PbiActivityProfile[$script:pbUpn].UncertainEventCount | Should -Be 0
        }

        It 'explicit failure (<Name>) is dropped as before: no activity, no card, no cost' -ForEach @(
            @{ Name = 'boolean false'; Value = $false }
            @{ Name = 'the string false'; Value = 'false' }
        ) {
            $r = Invoke-F34 -Skus @('SPE_E5') -Off $script:f34E5Off -Rows @((New-F34Row -IsSuccess $Value)) -Workspaces $script:f34PpuMap
            $r.Card.Count | Should -Be 0
            $r.RowCost | Should -Be 0
            $entry = $r.Seat.Tenant.PbiActivityProfile[$script:pbUpn]
            [int]$entry.FailedEventCount | Should -Be 1
            [int]$entry.EventCount | Should -Be 0
            [int]$entry.UncertainEventCount | Should -Be 0 -Because 'a failed row is failed, not uncertain'
        }

        It 'a MISSING IsSuccess property keeps confirming: the documented view row books the add-on' {
            $row = New-F34Row
            $row.PSObject.Properties['IsSuccess'] | Should -BeNullOrEmpty -Because 'non-vacuity: the row carries no such property'
            $r = Invoke-F34 -Skus @('SPE_E5') -Off $script:f34E5Off -Rows @($row) -Workspaces $script:f34PpuMap
            [decimal]$r.Card[0].ComplianceCost | Should -Be $script:f34AddonAnnual
            $r.Card[0].Confidence | Should -Be 'High'
            $r.Card[0].Text | Should -Not -Match 'does not state'
            ($r.Actions -join '|') | Should -BeExactly $script:f34Action
            @($r.Seat.Tenant.PbiActivityProfile[$script:pbUpn].ConfirmedWorkspaceIds) | Should -Contain $script:f34Ws
        }

        It 'a present but unreadable IsSuccess (<Name>) is still activity and never the Premium Per User charge: <Suite>' -ForEach @(
            @{ Name = 'null'; Value = $null; Suite = 'SPE_E5' }
            @{ Name = 'an empty string'; Value = ''; Suite = 'SPE_E5' }
            @{ Name = 'whitespace'; Value = '   '; Suite = 'SPE_E5' }
            @{ Name = 'the ResultStatus word Succeeded'; Value = 'Succeeded'; Suite = 'SPE_E5' }
            @{ Name = 'the number 2'; Value = 2; Suite = 'SPE_E5' }
            @{ Name = 'an object'; Value = @{ Status = 'ok' }; Suite = 'SPE_E5' }
            @{ Name = 'null'; Value = $null; Suite = 'SPE_E3' }
            @{ Name = 'an empty string'; Value = ''; Suite = 'SPE_E3' }
            @{ Name = 'the word yes'; Value = 'yes'; Suite = 'SPE_E3' }
        ) {
            $off = if ($Suite -eq 'SPE_E5') { $script:f34E5Off } else { @{} }
            $row = New-F34Row -IsSuccess $Value
            $row.PSObject.Properties['IsSuccess'] | Should -Not -BeNullOrEmpty -Because 'non-vacuity: the property is present on the row'
            $r = Invoke-F34 -Skus @($Suite) -Off $off -Rows @($row, (New-F34Row -IsSuccess $Value)) -Workspaces $script:f34PpuMap
            # General activity counting is preserved.
            $entry = $r.Seat.Tenant.PbiActivityProfile[$script:pbUpn]
            [int]$entry.EventCount | Should -Be 2
            [int]$entry.ViewerEventCount | Should -Be 2
            [int]$entry.FailedEventCount | Should -Be 0
            [int]$entry.UncertainEventCount | Should -Be 2
            @($entry.ViewerWorkspaceIds) | Should -Contain $script:f34Ws
            @($entry.ConfirmedWorkspaceIds).Count | Should -Be 0
            # The card stays, as a review that books nothing and prices nothing.
            $r.Card.Count | Should -Be 1
            [decimal]$r.Card[0].ComplianceCost | Should -Be 0
            [decimal]$r.Card[0].Savings | Should -Be 0
            $r.RowCost | Should -Be 0
            $r.Card[0].Confidence | Should -Be 'Review'
            $text = $r.Card[0].Text
            $text | Should -Match ([regex]::Escape('This account recorded 2 Power BI events in the last 27 days.'))
            $text | Should -Match ([regex]::Escape($script:f34Unsure))
            $text | Should -Match ([regex]::Escape($script:f34ConfirmFirst))
            $text.Trim() | Should -Match ([regex]::Escape($script:f34NoCostYet) + '$')
            $text | Should -Not -Match 'Estimated compliance cost'
            $text | Should -Not -Match 'add-on'
            $text | Should -Not -Match 'Consider assigning'
            $text | Should -Not -Match 'Consider turning that service plan back on'
            $text | Should -Not -Match 'price list'
            # CARD ALONE: a review with no stated cost and no saving is in no package and is not Unplanned.
            $r.Card[0].Metadata['RemediationIneligible'] | Should -BeTrue
            "$($r.Row.'Remediation Ineligible Tags')" | Should -Match 'PBI_UNLICENSED_CONSUMER'
            $r.Actions | Should -Not -Contain $script:f34Action
            $r.Compliance.Count | Should -Be 0
            @($r.Plan.Unplanned | Where-Object { "$($_.Tags)" -match 'PBI_UNLICENSED_CONSUMER' -or "$($_.Tag)" -eq 'PBI_UNLICENSED_CONSUMER' }).Count | Should -Be 0
            [decimal]$r.Plan.Totals.ComplianceCostEUR | Should -Be 0
        }

        It 'mixed: CONFIRMED ordinary content beside UNCERTAIN Premium Per User content prices the ordinary remedy only (<Suite>, <Name>)' -ForEach @(
            @{ Suite = 'SPE_E5'; Name = 'null'; Value = $null; Owed = 0.00d; Remedy = 'Consider turning that service plan back on for this account, or removing its access to that content.' }
            @{ Suite = 'SPE_E5'; Name = 'malformed'; Value = 'n/a'; Owed = 0.00d; Remedy = 'Consider turning that service plan back on for this account, or removing its access to that content.' }
            @{ Suite = 'SPE_E3'; Name = 'blank'; Value = ''; Owed = 145.20d; Remedy = 'Consider assigning a Power BI Pro license to this account.' }
        ) {
            $off = if ($Suite -eq 'SPE_E5') { $script:f34E5Off } else { @{} }
            $rows = @((New-F34Row -WorkspaceId $script:f34Ws2 -IsSuccess $true), (New-F34Row -WorkspaceId $script:f34Ws -IsSuccess $Value))
            $r = Invoke-F34 -Skus @($Suite) -Off $off -Rows $rows -Workspaces $script:f34MixedMap
            $r.Card.Count | Should -Be 1
            [decimal]$r.Card[0].ComplianceCost | Should -Be ([decimal]$Owed)
            $r.RowCost | Should -Be ([decimal]$Owed)
            $r.Card[0].Confidence | Should -Be 'High' -Because 'the confidence rule is finding 48 and is not moved here'
            $text = $r.Card[0].Text
            $text | Should -Match ([regex]::Escape('That includes 2 workspaces on shared capacity'))
            $text | Should -Match ([regex]::Escape('Viewing that content requires a Power BI Pro or Premium Per User license, and this account holds none.'))
            $text | Should -Match ([regex]::Escape($script:f34UnsurePart))
            $text | Should -Match ([regex]::Escape($Remedy))
            $text | Should -Not -Match 'add-on'
            $text | Should -Not -Match ([regex]::Escape($script:f34ConfirmFirst))
            if ([decimal]$Owed -gt 0) { $text.Trim() | Should -Match ([regex]::Escape((Get-F34Money ([decimal]$Owed))) + '$') }
            else { $text | Should -Not -Match 'Estimated compliance cost' }
            # The verified ordinary remedy -- the free plan reactivation included -- keeps its package.
            $r.Card[0].Metadata['RemediationIneligible'] | Should -Not -BeTrue
            "$($r.Row.'Remediation Ineligible Tags')" | Should -BeNullOrEmpty
            ($r.Actions -join '|') | Should -BeExactly $script:f34Action
            [decimal]$r.Compliance[0].ComplianceCostEUR | Should -Be ([decimal]$Owed)
            # CONTROL: the same rows with the Premium Per User view CONFIRMED price the Premium Per User remedy.
            $ok = Invoke-F34 -Skus @($Suite) -Off $off -Workspaces $script:f34MixedMap -Rows @((New-F34Row -WorkspaceId $script:f34Ws2 -IsSuccess $true), (New-F34Row -WorkspaceId $script:f34Ws -IsSuccess $true))
            [decimal]$ok.Card[0].ComplianceCost | Should -BeGreaterThan ([decimal]$Owed)
            $ok.Card[0].Text | Should -Match 'add-on'
        }

        It 'independent CONFIRMED Premium Per User activity beside uncertain events still books the Premium Per User remedy (<Name>)' -ForEach @(
            @{ Name = 'uncertain rows in the same workspace'; Other = 'same' }
            @{ Name = 'uncertain rows in a second Premium Per User workspace'; Other = 'ppu2' }
            @{ Name = 'uncertain rows in an ordinary workspace'; Other = 'shared' }
        ) {
            $otherWs = if ($Other -eq 'same') { $script:f34Ws } else { $script:f34Ws2 }
            $map = @{ $script:f34Ws = (New-F34Ws Ppu -Name 'Contoso PPU') }
            if ($Other -eq 'ppu2') { $map[$script:f34Ws2] = (New-F34Ws Ppu -Name 'Contoso PPU Two') }
            if ($Other -eq 'shared') { $map[$script:f34Ws2] = (New-F34Ws Shared -Name 'Contoso Finance') }
            $rows = @((New-F34Row -WorkspaceId $otherWs -IsSuccess $null), (New-F34Row -WorkspaceId $script:f34Ws), (New-F34Row -WorkspaceId $otherWs -IsSuccess 'unknown'))
            foreach ($case in @(@{ Suite = 'SPE_E5'; Off = $script:f34E5Off; Owed = $script:f34AddonAnnual }, @{ Suite = 'SPE_E3'; Off = @{}; Owed = ($script:f34ProAnnual + $script:f34AddonAnnual) })) {
                $r = Invoke-F34 -Skus @($case.Suite) -Off $case.Off -Rows $rows -Workspaces $map
                $entry = $r.Seat.Tenant.PbiActivityProfile[$script:pbUpn]
                [int]$entry.EventCount | Should -Be 3
                [int]$entry.UncertainEventCount | Should -Be 2
                $r.Card.Count | Should -Be 1
                [decimal]$r.Card[0].ComplianceCost | Should -Be ([decimal]$case.Owed) -Because "$($case.Suite): one confirmed event in the Premium Per User workspace is affirmative evidence"
                $r.RowCost | Should -Be ([decimal]$case.Owed)
                $r.Card[0].Confidence | Should -Be 'High'
                $r.Card[0].Text | Should -Not -Match 'does not state'
                $r.Card[0].Text.Trim() | Should -Match ([regex]::Escape((Get-F34Money ([decimal]$case.Owed))) + '$')
                "$($r.Row.'Remediation Ineligible Tags')" | Should -BeNullOrEmpty
                ($r.Actions -join '|') | Should -BeExactly $script:f34Action
            }
        }

        It 'an unlicensed account and a seat claimed for removal are reviews too when the only content is unconfirmed Premium Per User' {
            $def = @($script:pbScenarios | Where-Object { $_.Tag -eq 'PBI_UNLICENSED_CONSUMER' })[0]
            $log = New-F34Log -Rows @((New-F34Row -IsSuccess $null)) -Workspaces $script:f34PpuMap
            $seat = Invoke-PbSeat -Skus @() -TenantOver $log.Tenant -Props (@{ IsLicensed = $false } + $log.Props)
            $card = @(Get-PbTag $seat 'PBI_UNLICENSED_CONSUMER')
            $card.Count | Should -Be 1
            [decimal]$card[0].ComplianceCost | Should -Be 0
            $card[0].Confidence | Should -Be 'Review'
            $card[0].Text | Should -Match ([regex]::Escape($script:f34Unsure))
            $card[0].Text | Should -Match ([regex]::Escape('This account holds no license at all, so no compliance cost is booked here.'))
            $card[0].Metadata['RemediationIneligible'] | Should -BeTrue -Because 'the consumption that would justify removing access is itself unconfirmed'
            $e5 = Invoke-PbSeat -Skus @('SPE_E5') -Off $script:f34E5Off -TenantOver $log.Tenant -Props $log.Props
            $claim = [Recommendation]::new(); $claim.Tag = 'DORMANT'; $claim.Tier = 1; $claim.Savings = [decimal]$e5.Ctx.AnnualCost
            $prior = [System.Collections.Generic.Dictionary[string, System.Collections.Generic.List[Recommendation]]]::new([StringComparer]::OrdinalIgnoreCase)
            $prior['DORMANT'] = [System.Collections.Generic.List[Recommendation]]::new(); $prior['DORMANT'].Add($claim)
            $claimed = @(& $def.Evaluate $e5.Ctx $prior $e5.Tenant | Where-Object { $null -ne $_ })
            $claimed.Count | Should -Be 1
            [decimal]$claimed[0].ComplianceCost | Should -Be 0
            $claimed[0].Text | Should -Match ([regex]::Escape($script:f34Unsure))
            $claimed[0].Metadata['RemediationIneligible'] | Should -BeTrue
        }

        It 'a licence change inside the window keeps its own rule sentence and still states the evidence gap' {
            $log = New-F34Log -Rows @((New-F34Row -IsSuccess '')) -Workspaces $script:f34PpuMap
            $seat = Invoke-PbSeat -Skus @('SPE_E5') -Off $script:f34E5Off -TenantOver $log.Tenant -Props (@{ LastLicenseChange = [datetime]::UtcNow.AddDays(-2).ToString('yyyy-MM-dd') } + $log.Props)
            $card = @(Get-PbTag $seat 'PBI_UNLICENSED_CONSUMER')
            $card.Count | Should -Be 1
            $card[0].Text | Should -Match ([regex]::Escape('This account currently holds no Power BI Pro or Premium Per User license, and its licenses changed during the period.'))
            $card[0].Text | Should -Match ([regex]::Escape($script:f34Unsure))
            [decimal]$card[0].ComplianceCost | Should -Be 0
        }
    }

    # Follow-up to audit finding 34: an account whose Power BI Pro is LIVE (standalone, or bundled with the plan on) and
    # which consumes Premium Per User content without a Premium Per User entitlement owes the step-up. Before this
    # change 177 cleared any live Pro, so these seats had no card. Every case runs the real reducer, every scenario,
    # Build-UserRow and Build-RemediationPlan.
    #   MUTANT a1: 177 clears any live Pro again                           -> every 102.00 below reads no card.
    #   MUTANT a2: the live arm fires on any shared content                -> the ordinary-workspace half of the pair gets a card.
    #   MUTANT a3: the live arm reads IsPpu instead of the confirmed flag  -> the unreadable-status cases book 102.00.
    #   MUTANT a4: the live base ignores a switched-off Power BI Pro plan  -> the standalone-plan-off and two-copy cases get a card.
    #   MUTANT a5: 176 keeps its card beside the new one                   -> the stand-down case shows two cards.
    Context 'Active Power BI Pro on Premium Per User content owes the add-on' {
        BeforeAll {
            $script:fuRule = 'Consuming content in a Premium Per User workspace requires a Premium Per User license, and this account holds Power BI Pro only.'
            $script:fuRemedy = 'Consider assigning the Premium Per User add-on to this account, or removing its access to that content.'
            $script:fuCosted = 'This account already holds Power BI Pro, so only the add-on is costed.'
            $script:fuTrial = 'A Premium Per User trial may be covering this access today, which this assessment cannot see.'
            $script:fuPpuMap = @{ $script:f34Ws = (New-F34Ws Ppu) }
            $script:fuSharedMap = @{ $script:f34Ws = (New-F34Ws Shared) }
            $script:fuDef = @($script:pbScenarios | Where-Object { $_.Tag -eq 'PBI_UNLICENSED_CONSUMER' })[0]
        }

        It 'THE PAIR on <Name>: the Premium Per User workspace books the add-on, the same seat on an ordinary workspace has no card' -ForEach @(
            @{ Name = 'Microsoft 365 E5'; Skus = @('SPE_E5') }
            @{ Name = 'Office 365 E5'; Skus = @('ENTERPRISEPREMIUM') }
            @{ Name = 'Microsoft 365 E3 + Power BI Pro'; Skus = @('SPE_E3', 'POWER_BI_PRO') }
            @{ Name = 'Power BI Pro alone'; Skus = @('POWER_BI_PRO') }
        ) {
            $ppu = Invoke-F34 -Skus $Skus -Rows @((New-F34Row), (New-F34Row)) -Workspaces $script:fuPpuMap
            $shared = Invoke-F34 -Skus $Skus -Rows @((New-F34Row), (New-F34Row)) -Workspaces $script:fuSharedMap
            $ppu.Card.Count | Should -Be 1
            $shared.Card.Count | Should -Be 0 -Because 'a live Power BI Pro covers ordinary shared content'
            [decimal]$ppu.Card[0].ComplianceCost | Should -Be $script:f34AddonAnnual
            [decimal]$ppu.Card[0].Savings | Should -Be 0 -Because 'a compliance cost is never a saving'
            $ppu.Card[0].Confidence | Should -Be 'High'
            $ppu.RowCost | Should -Be $script:f34AddonAnnual
            $shared.RowCost | Should -Be 0
            # Non-vacuity: the two seats are the same seat but for the workspace entry.
            ($ppu.Seat.Ctx.SkuList -join ',') | Should -BeExactly ($shared.Seat.Ctx.SkuList -join ',')
            Get-PbSorted $ppu.Seat.Maps.Flat | Should -BeExactly (Get-PbSorted $shared.Seat.Maps.Flat)
            $ppu.Seat.Tenant.PbiWorkspaceMap[$script:f34Ws].IsPpu | Should -BeTrue
            $shared.Seat.Tenant.PbiWorkspaceMap[$script:f34Ws].IsPpu | Should -BeFalse
            [int]$ppu.Seat.Tenant.PbiActivityProfile[$script:pbUpn].ViewerEventCount | Should -Be 2
            # Card, row and package agree, and nothing on the seat reclaims the Power BI Pro the add-on builds on.
            "$($ppu.Row.'Remediation Ineligible Tags')" | Should -BeNullOrEmpty
            ($ppu.Actions -join '|') | Should -BeExactly $script:f34Action
            $ppu.Compliance.Count | Should -Be 1
            [decimal]$ppu.Compliance[0].ComplianceCostEUR | Should -Be $script:f34AddonAnnual
            [decimal]$ppu.Plan.Totals.ComplianceCostEUR | Should -Be $script:f34AddonAnnual
            [decimal]$ppu.Plan.Totals.SavingsEUR | Should -Be 0
            @($ppu.Seat.Recs | Where-Object { $_.Tag -like 'PBI_*' -and $_.Tag -ne 'PBI_UNLICENSED_CONSUMER' }).Count | Should -Be 0 -Because 'one Power BI card on the seat'
        }

        It 'the card says what the account holds, names the add-on alone, mentions the trial and ends on the 102.00 it books' {
            $r = Invoke-F34 -Skus @('SPE_E5') -Rows @((New-F34Row), (New-F34Row)) -Workspaces $script:fuPpuMap
            $text = $r.Card[0].Text
            foreach ($s in @($script:fuRule, $script:fuRemedy, $script:fuCosted, $script:fuTrial)) { $text | Should -Match ([regex]::Escape($s)) }
            $text | Should -Not -Match 'holds none'
            $text | Should -Not -Match 'turned off|back on' -Because 'the plan is on: there is nothing to switch'
            $text | Should -Not -Match 'F64' -Because 'moving a Premium Per User workspace is not this card''s call'
            $text.Trim() | Should -Match ([regex]::Escape((Get-F34Money $script:f34AddonAnnual)) + '$') -Because 'the money sentence is last and ends on the amount (the chip contract)'
            "$($r.Compliance[0].Steps)" | Should -Match 'Premium Per User add-on'
        }

        It 'authoring in the Premium Per User workspace owes the same add-on (<Name>)' -ForEach @(
            @{ Name = 'Microsoft 365 E5'; Skus = @('SPE_E5') }
            @{ Name = 'Microsoft 365 E3 + Power BI Pro'; Skus = @('SPE_E3', 'POWER_BI_PRO') }
        ) {
            $r = Invoke-F34 -Skus $Skus -Rows @((New-F34Row -Activity 'EditReport')) -Workspaces $script:fuPpuMap
            $r.Seat.Ctx.PbiRole | Should -Be 'Author'
            $r.Card.Count | Should -Be 1
            [decimal]$r.Card[0].ComplianceCost | Should -Be $script:f34AddonAnnual
            $r.Card[0].Text | Should -Match ([regex]::Escape($script:fuRule))
        }

        It 'one confirmed Premium Per User event beside ordinary shared content still books the add-on once' {
            $ws = @{ $script:f34Ws = (New-F34Ws Ppu -Name 'Contoso PPU'); $script:f34Ws2 = (New-F34Ws Shared -Name 'Contoso Finance') }
            $r = Invoke-F34 -Skus @('SPE_E5') -Workspaces $ws -Rows @((New-F34Row), (New-F34Row -WorkspaceId $script:f34Ws2))
            $r.Card.Count | Should -Be 1
            [decimal]$r.Card[0].ComplianceCost | Should -Be $script:f34AddonAnnual
            $r.RowCost | Should -Be $script:f34AddonAnnual
        }

        It 'evidence that is not a confirmed Premium Per User view never charges an active Power BI Pro seat: <Name>' -ForEach @(
            @{ Name = 'IsSuccess false'; Rows = 'False'; Ws = 'Ppu' }
            @{ Name = 'IsSuccess null'; Rows = 'Null'; Ws = 'Ppu' }
            @{ Name = 'IsSuccess blank'; Rows = 'Blank'; Ws = 'Ppu' }
            @{ Name = 'IsSuccess not a status'; Rows = 'Word'; Ws = 'Ppu' }
            @{ Name = 'a workspace-administration operation'; Rows = 'Admin'; Ws = 'Ppu' }
            @{ Name = 'a workspace the inventory does not list'; Rows = 'Ok'; Ws = 'None' }
            @{ Name = 'a capacity the admin API did not return'; Rows = 'Ok'; Ws = 'Unresolved' }
        ) {
            $rows = switch ($Rows) {
                'False' { @((New-F34Row -IsSuccess $false)) }
                'Null'  { @((New-F34Row -IsSuccess $null)) }
                'Blank' { @((New-F34Row -IsSuccess '')) }
                'Word'  { @((New-F34Row -IsSuccess 'Succeeded')) }
                'Admin' { @((New-F34Row -Activity 'DeleteGroupMembers')) }
                default { @((New-F34Row)) }
            }
            $map = switch ($Ws) {
                'None' { @{} }
                'Unresolved' { $e = New-F34Ws Ppu; $e.IsUnresolvedCapacity = $true; @{ $script:f34Ws = $e } }
                default { $script:fuPpuMap }
            }
            foreach ($skus in @(@('SPE_E5'), @('SPE_E3', 'POWER_BI_PRO'))) {
                $r = Invoke-F34 -Skus $skus -Rows $rows -Workspaces $map
                $r.Card.Count | Should -Be 0 -Because ($skus -join '+')
                $r.RowCost | Should -Be 0
            }
            # CONTROL: the same seat with a clean view of a listed, resolved Premium Per User workspace is charged.
            [decimal](Invoke-F34 -Skus @('SPE_E5') -Rows @((New-F34Row)) -Workspaces $script:fuPpuMap).Card[0].ComplianceCost | Should -Be $script:f34AddonAnnual
        }

        It 'an account that already holds a Premium Per User entitlement, a trial licence or a licence the catalogue cannot answer for stays silent: <Name>' -ForEach @(
            @{ Name = 'Power BI Pro + the add-on'; Skus = @('SPE_E3', 'POWER_BI_PRO', 'PBI_PREMIUM_PER_USER_ADDON') }
            @{ Name = 'Microsoft 365 E5 + the add-on'; Skus = @('SPE_E5', 'PBI_PREMIUM_PER_USER_ADDON') }
            @{ Name = 'Microsoft 365 E5 + Premium Per User'; Skus = @('SPE_E5', 'PBI_PREMIUM_PER_USER') }
            @{ Name = 'the self-service trial'; Skus = @('SPE_E3', 'POWER_BI_INDIVIDUAL_USER') }
            @{ Name = 'the trial beside Power BI Pro'; Skus = @('SPE_E3', 'POWER_BI_PRO', 'POWER_BI_INDIVIDUAL_USER') }
            @{ Name = 'a paid licence with no catalogue row'; Skus = @('SPE_E5', 'ENTERPRISEPREMIUM_GOV') }
        ) {
            $r = Invoke-F34 -Skus $Skus -Rows @((New-F34Row), (New-F34Row)) -Workspaces $script:fuPpuMap
            $r.Card.Count | Should -Be 0
            $r.RowCost | Should -Be 0
        }

        It 'a switched-off Power BI Pro plan the flat set cannot attribute keeps the seat silent: <Name>' -ForEach @(
            @{ Name = 'the standalone licence with its own plan off'; Skus = @('SPE_E3', 'POWER_BI_PRO'); Off = @{ POWER_BI_PRO = @('BI_AZURE_P2') } }
            @{ Name = 'Microsoft 365 E5 with the plan off beside a standalone licence'; Skus = @('SPE_E5', 'POWER_BI_PRO'); Off = @{ SPE_E5 = @('BI_AZURE_P2') } }
            @{ Name = 'two suites, one with the plan off'; Skus = @('SPE_E5', 'ENTERPRISEPREMIUM'); Off = @{ SPE_E5 = @('BI_AZURE_P2') } }
        ) {
            $r = Invoke-F34 -Skus $Skus -Off $Off -Rows @((New-F34Row)) -Workspaces $script:fuPpuMap
            $r.Card.Count | Should -Be 0
            $r.RowCost | Should -Be 0
        }

        It 'two copies of Power BI Pro, both on, are a live base: the add-on is booked once and the base is never reclaimed twice (<Name>)' -ForEach @(
            @{ Name = 'two suites'; Skus = @('SPE_E5', 'ENTERPRISEPREMIUM') }
            @{ Name = 'a suite and the standalone licence'; Skus = @('SPE_E5', 'POWER_BI_PRO') }
        ) {
            $r = Invoke-F34 -Skus $Skus -Rows @((New-F34Row)) -Workspaces $script:fuPpuMap
            $r.Card.Count | Should -Be 1
            [decimal]$r.Card[0].ComplianceCost | Should -Be $script:f34AddonAnnual
            $r.Card[0].Text | Should -Match ([regex]::Escape($script:fuRule))
            $r.RowCost | Should -Be $script:f34AddonAnnual
        }

        It 'a suite and the standalone licence: the redundant copy is reclaimed exactly once, beside the add-on' {
            $r = Invoke-F34 -Skus @('SPE_E5', 'POWER_BI_PRO') -Rows @((New-F34Row)) -Workspaces $script:fuPpuMap
            $proClaims = @($r.Seat.Recs | Where-Object { $_.Savings -gt 0 -and $_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus') -and (@($_.Metadata.FlaggedSkus) -contains 'POWER_BI_PRO') })
            $proClaims.Count | Should -Be 1 -Because 'one copy is redundant and one is the base the add-on builds on'
            [decimal]$proClaims[0].Savings | Should -Be $script:f34ProAnnual
            [decimal]$r.Card[0].ComplianceCost | Should -Be $script:f34AddonAnnual
        }

        It 'names the Premium Per User workspaces and no workspace that Power BI Pro already covers' {
            $ids = @('00000000-0000-4000-8000-0000000000a1', '00000000-0000-4000-8000-0000000000a2', '00000000-0000-4000-8000-0000000000a3')
            $ws = @{ $script:f34Ws = (New-F34Ws Ppu -Name 'Zeta Premium'); $ids[0] = (New-F34Ws Shared -Name 'Alpha'); $ids[1] = (New-F34Ws Shared -Name 'Beta'); $ids[2] = (New-F34Ws Shared -Name 'Gamma') }
            $rows = @((New-F34Row)) + @($ids | ForEach-Object { New-F34Row -WorkspaceId $_ })
            $r = Invoke-F34 -Skus @('SPE_E5') -Workspaces $ws -Rows $rows
            $r.Card.Count | Should -Be 1
            $r.Card[0].Text | Should -Match ([regex]::Escape('That includes 1 Premium Per User workspace: Zeta Premium.'))
            $r.Card[0].Text | Should -Not -Match 'Alpha|Beta|Gamma|shared capacity|1 more'
            # Two Premium Per User workspaces: both named, the count theirs alone.
            $ws[$ids[0]] = (New-F34Ws Ppu -Name 'Alpha Premium')
            $two = Invoke-F34 -Skus @('SPE_E5') -Workspaces $ws -Rows $rows
            $two.Card[0].Text | Should -Match ([regex]::Escape('That includes 2 Premium Per User workspaces: Alpha Premium and Zeta Premium.'))
            # The switched-off arm keeps the sentence it shipped with.
            $older = Invoke-F34 -Skus @('SPE_E5') -Off $script:f34E5Off -Workspaces $ws -Rows $rows
            $older.Card[0].Text | Should -Match 'That includes 4 workspaces on shared capacity: '
        }

        It 'a booked suite right-size takes the suite-borne base away: the remedy is costed without it, and says why' {
            $log = New-F34Log -Rows @((New-F34Row)) -Workspaces $script:fuPpuMap
            $over = @{}
            foreach ($k in $script:pbGrid.TenantWithPstn.Keys) { $over[$k] = Copy-PbValue $script:pbGrid.TenantWithPstn[$k] }
            foreach ($k in $log.Tenant.Keys) { $over[$k] = $log.Tenant[$k] }
            $over['_TenantData'] = @('PbiActivityData', 'PstnData')
            $seat = Invoke-PbSeat -Skus @('SPE_E5') -Traits @('ca') -TenantOver $over -Props $log.Props
            $move = @(Get-PbTag $seat 'NO_ACTIVITY' | Where-Object { $_.Savings -gt 0 -and $_.Metadata.ContainsKey('RightSizeTargetSku') })
            $move.Count | Should -Be 1 -Because 'the premise: a right-size to a suite without Power BI Pro is booked on this seat'
            $card = @(Get-PbTag $seat 'PBI_UNLICENSED_CONSUMER')
            $card.Count | Should -Be 1
            $owed = [decimal]($script:f34ProAnnual + $script:f34AddonAnnual)
            [decimal]$card[0].ComplianceCost | Should -Be $owed
            $card[0].Text | Should -Match ([regex]::Escape('Another recommendation in this assessment moves this account to a suite without Power BI Pro, so the remedy is costed without it.'))
            $card[0].Text | Should -Match ([regex]::Escape('Consider assigning a Power BI Pro license and the Premium Per User add-on to this account.'))
            $card[0].Text | Should -Not -Match ([regex]::Escape($script:fuCosted))
            $card[0].Text.Trim() | Should -Match ([regex]::Escape((Get-F34Money $owed)) + '$')

            # The same seat against priors that leave the base where it is: the add-on alone.
            $live = Invoke-F34 -Skus @('SPE_E5') -Rows @((New-F34Row)) -Workspaces $script:fuPpuMap
            foreach ($case in @(
                    @{ Why = 'a right-size that books nothing'; Savings = 0; Target = $move[0].Metadata['RightSizeTargetSku'] }
                    @{ Why = 'a move to a suite that carries Power BI Pro'; Savings = 100; Target = 'ENTERPRISEPREMIUM' }
                    @{ Why = 'a card that names no target'; Savings = 100; Target = '' })) {
                $prior = [Recommendation]::new(); $prior.Tag = 'NO_ACTIVITY'; $prior.Savings = $case.Savings
                $prior.Metadata['NoActRightsizeSave'] = [decimal]$case.Savings
                if ($case.Target) { $prior.Metadata['RightSizeTargetSku'] = $case.Target }
                $kept = @(& $script:fuDef.Evaluate $live.Seat.Ctx @{ NO_ACTIVITY = @($prior) } $live.Seat.Tenant | Where-Object { $null -ne $_ })
                [decimal]$kept[0].ComplianceCost | Should -Be $script:f34AddonAnnual -Because $case.Why
                $kept[0].Text | Should -Not -Match 'Another recommendation'
            }
            $prior = [Recommendation]::new(); $prior.Tag = 'BACKGROUND_SYNC'; $prior.Savings = 100
            $prior.Metadata['NoActRightsizeSave'] = [decimal]100; $prior.Metadata['RightSizeTargetSku'] = [string]$move[0].Metadata['RightSizeTargetSku']
            $gone = @(& $script:fuDef.Evaluate $live.Seat.Ctx @{ BACKGROUND_SYNC = @($prior) } $live.Seat.Tenant | Where-Object { $null -ne $_ })
            [decimal]$gone[0].ComplianceCost | Should -Be $owed
            # A standalone Power BI Pro is not part of a suite move.
            $own = Invoke-F34 -Skus @('SPE_E3', 'POWER_BI_PRO') -Rows @((New-F34Row)) -Workspaces $script:fuPpuMap
            $stays = @(& $script:fuDef.Evaluate $own.Seat.Ctx @{ BACKGROUND_SYNC = @($prior) } $own.Seat.Tenant | Where-Object { $null -ne $_ })
            [decimal]$stays[0].ComplianceCost | Should -Be $script:f34AddonAnnual
            # Two Pro-bearing suites: the move replaces one of them and the other still supplies the base.
            $pair = Invoke-F34 -Skus @('SPE_E5', 'ENTERPRISEPREMIUM') -Rows @((New-F34Row)) -Workspaces $script:fuPpuMap
            $held = @(& $script:fuDef.Evaluate $pair.Seat.Ctx @{ BACKGROUND_SYNC = @($prior) } $pair.Seat.Tenant | Where-Object { $null -ne $_ })
            [decimal]$held[0].ComplianceCost | Should -Be $script:f34AddonAnnual
            $held[0].Text | Should -Not -Match 'Another recommendation'
        }

        It 'a booked suite right-size also takes the switched-off base away: no plan toggle is offered on a suite that is leaving' {
            $why = 'Another recommendation in this assessment moves this account to a suite without Power BI Pro, so the remedy is costed without it.'
            $log = New-F34Log -Rows @((New-F34Row)) -Workspaces $script:fuPpuMap
            $over = @{}
            foreach ($k in $script:pbGrid.TenantWithPstn.Keys) { $over[$k] = Copy-PbValue $script:pbGrid.TenantWithPstn[$k] }
            foreach ($k in $log.Tenant.Keys) { $over[$k] = $log.Tenant[$k] }
            $over['_TenantData'] = @('PbiActivityData', 'PstnData')
            $seat = Invoke-PbSeat -Skus @('SPE_E5') -Off $script:f34E5Off -Traits @('ca') -TenantOver $over -Props $log.Props
            $move = @(Get-PbTag $seat 'NO_ACTIVITY' | Where-Object { $_.Savings -gt 0 -and $_.Metadata.ContainsKey('RightSizeTargetSku') })
            $move.Count | Should -Be 1 -Because 'the premise: a right-size to a suite without Power BI Pro is booked on this seat'
            $card = @(Get-PbTag $seat 'PBI_UNLICENSED_CONSUMER')
            $card.Count | Should -Be 1
            $owed = [decimal]($script:f34ProAnnual + $script:f34AddonAnnual)
            [decimal]$card[0].ComplianceCost | Should -Be $owed
            $card[0].Text | Should -Match ([regex]::Escape($why))
            $card[0].Text | Should -Not -Match 'turning that service plan back on|only the add-on is costed'
            $card[0].Text.Trim() | Should -Match ([regex]::Escape((Get-F34Money $owed)) + '$')

            # Ordinary shared content on the same seat: Power BI Pro is bought, not switched on for nothing.
            $prior = [Recommendation]::new(); $prior.Tag = 'NO_ACTIVITY'; $prior.Savings = 100
            $prior.Metadata['NoActRightsizeSave'] = [decimal]100; $prior.Metadata['RightSizeTargetSku'] = [string]$move[0].Metadata['RightSizeTargetSku']
            $shared = Invoke-F34 -Skus @('SPE_E5') -Off $script:f34E5Off -Rows @((New-F34Row)) -Workspaces $script:fuSharedMap
            [decimal]$shared.Card[0].ComplianceCost | Should -Be 0 -Because 'the premise: with no move booked the plan toggle costs nothing'
            $gone = @(& $script:fuDef.Evaluate $shared.Seat.Ctx @{ NO_ACTIVITY = @($prior) } $shared.Seat.Tenant | Where-Object { $null -ne $_ })
            [decimal]$gone[0].ComplianceCost | Should -Be $script:f34ProAnnual
            $gone[0].Text | Should -Match ([regex]::Escape($why))
            $gone[0].Text | Should -Match ([regex]::Escape('Consider assigning a Power BI Pro license to this account.'))
            $gone[0].Text | Should -Not -Match 'turning that service plan back on|The suite already covers'
            # A move that books nothing leaves the toggle in place.
            $prior.Savings = 0
            $kept = @(& $script:fuDef.Evaluate $shared.Seat.Ctx @{ NO_ACTIVITY = @($prior) } $shared.Seat.Tenant | Where-Object { $null -ne $_ })
            [decimal]$kept[0].ComplianceCost | Should -Be 0
            $kept[0].Text | Should -Match 'turning that service plan back on'
            $kept[0].Text | Should -Not -Match 'Another recommendation'
        }

        It '176 keeps its card where 177 cannot answer: <Name>' -ForEach @(
            @{ Name = 'a licence the catalogue cannot place'; Skus = @('SPE_E3', 'POWER_BI_PRO', 'PBI_PREMIUM_PER_USER_DEPT') }
            @{ Name = 'the self-service trial'; Skus = @('SPE_E3', 'POWER_BI_PRO', 'POWER_BI_INDIVIDUAL_USER') }
        ) {
            $r = Invoke-F34 -Skus $Skus -Rows @((New-F34Row)) -Workspaces $script:fuPpuMap
            $r.Card.Count | Should -Be 0
            @(Get-PbTag $r.Seat 'PBI_VIEWER_BLOCKED').Count | Should -Be 1 -Because 'a stand-down with no card behind it would leave the seat unreported'
        }

        It '176 keeps its card on <Name>, which 177 never reports' -ForEach @(
            @{ Name = 'a guest'; Prop = 'IsGuest'; Value = $true }
            @{ Name = 'a disabled account'; Prop = 'IsAccountEnabled'; Value = $false }
        ) {
            $r = Invoke-F34 -Skus @('SPE_E3', 'POWER_BI_PRO') -Rows @((New-F34Row)) -Workspaces $script:fuPpuMap
            $def176 = @($script:pbScenarios | Where-Object { $_.Priority -eq 176 })[0]
            @(& $def176.Evaluate $r.Seat.Ctx @{} $r.Seat.Tenant | Where-Object { $null -ne $_ }).Count | Should -Be 0 -Because 'the premise: on the member seat the card stands down'
            $r.Seat.Ctx.$Prop = $Value
            $kept = @(& $def176.Evaluate $r.Seat.Ctx @{} $r.Seat.Tenant | Where-Object { $null -ne $_ })
            $kept.Count | Should -Be 1
            $kept[0].Tag | Should -Be 'PBI_VIEWER_BLOCKED'
            @(& $script:fuDef.Evaluate $r.Seat.Ctx @{} $r.Seat.Tenant | Where-Object { $null -ne $_ }).Count | Should -Be 0
        }

        It '176 stands down beside the add-on card, and keeps its own card wherever 177 does not fire' {
            $skus = @('SPE_E3', 'POWER_BI_PRO')
            $ppu = Invoke-F34 -Skus $skus -Rows @((New-F34Row)) -Workspaces $script:fuPpuMap
            @(Get-PbTag $ppu.Seat 'PBI_VIEWER_BLOCKED').Count | Should -Be 0 -Because 'its "the seat is in use" card would sit beside a card that says Pro does not cover this content'
            $ppu.Card.Count | Should -Be 1
            $shared = Invoke-F34 -Skus $skus -Rows @((New-F34Row)) -Workspaces $script:fuSharedMap
            @(Get-PbTag $shared.Seat 'PBI_VIEWER_BLOCKED').Count | Should -Be 1
            $shared.Card.Count | Should -Be 0
            $unsure = Invoke-F34 -Skus $skus -Rows @((New-F34Row -IsSuccess '')) -Workspaces $script:fuPpuMap
            @(Get-PbTag $unsure.Seat 'PBI_VIEWER_BLOCKED').Count | Should -Be 1 -Because 'an unconfirmed event charges nothing, so 176 keeps the seat'
            $unsure.Card.Count | Should -Be 0
            $off = Invoke-F34 -Skus $skus -Off @{ POWER_BI_PRO = @('BI_AZURE_P2') } -Rows @((New-F34Row)) -Workspaces $script:fuPpuMap
            (@(Get-PbTag $off.Seat 'PBI_VIEWER_BLOCKED').Count + $off.Card.Count) | Should -BeLessOrEqual 1 -Because 'never both cards'
            if ($off.Card.Count -eq 0) { @(Get-PbTag $off.Seat 'PBI_VIEWER_BLOCKED').Count | Should -Be 1 -Because '177 is silent there, so 176 keeps its card' }
        }

        It 'no card offers Fabric (Free) or reclaims Power BI Pro on a seat that views Premium Per User content beside F64 content' {
            $ws = @{ $script:f34Ws = (New-F34Ws Ppu -Name 'Contoso PPU'); $script:f34Ws2 = (New-F34Ws F64 -Name 'Contoso Finance') }
            $r = Invoke-F34 -Skus @('SPE_E3', 'POWER_BI_PRO') -Workspaces $ws -Rows @((New-F34Row), (New-F34Row -WorkspaceId $script:f34Ws2))
            $r.Card.Count | Should -Be 1
            [decimal]$r.Card[0].ComplianceCost | Should -Be $script:f34AddonAnnual
            @(Get-PbTag $r.Seat 'PBI_VIEWER_FREE').Count | Should -Be 0
            @($r.Seat.Recs | Where-Object { $_.Tag -like 'PBI_*' -and $_.Savings -gt 0 }).Count | Should -Be 0
            [decimal](ConvertTo-StableDecimal $r.Row.'Estimated Annual Savings (EUR)') | Should -Be 0
        }

        # Decimal literals throughout: on PowerShell 7.7 a double 249.60 cast to decimal is not 249.60 (the same class as
        # the mixed-evidence cases above).
        It 'the cheaper remedy that can be priced is booked once: <Name>' -ForEach @(
            @{ Name = 'the add-on has no price row -> the full licence'; Prices = @{ PBI_PREMIUM_PER_USER_ADDON = $null }; Owed = 249.60d }
            @{ Name = 'the add-on costs more than the full licence -> the full licence'; Prices = @{ PBI_PREMIUM_PER_USER_ADDON = 30.00d }; Owed = 249.60d }
            @{ Name = 'a tie -> the full licence'; Prices = @{ PBI_PREMIUM_PER_USER_ADDON = 20.80d }; Owed = 249.60d }
            @{ Name = 'the full licence has no price row -> the add-on'; Prices = @{ PBI_PREMIUM_PER_USER = $null }; Owed = 102.00d }
        ) {
            $r = Invoke-F34Priced -Prices $Prices -Body { Invoke-F34 -Skus @('SPE_E5') -Rows @((New-F34Row)) -Workspaces $script:fuPpuMap }
            $r.Card.Count | Should -Be 1
            [decimal]$r.Card[0].ComplianceCost | Should -Be ([decimal]$Owed)
            $r.RowCost | Should -Be ([decimal]$Owed)
            $r.Card[0].Text.Trim() | Should -Match ([regex]::Escape((Get-F34Money ([decimal]$Owed))) + '$')
            if ([decimal]$Owed -eq 249.60d) {
                $r.Card[0].Text | Should -Match ([regex]::Escape('Consider assigning a Premium Per User license to this account.'))
                $r.Card[0].Text | Should -Not -Match ([regex]::Escape($script:fuCosted))
            }
            if ($Prices.ContainsKey('PBI_PREMIUM_PER_USER_ADDON') -and $null -eq $Prices['PBI_PREMIUM_PER_USER_ADDON']) {
                $r.Card[0].Text | Should -Match ([regex]::Escape('The Premium Per User add-on is not in the current price list, so the full license is quoted.'))
            }
        }

        It 'with neither Premium Per User price in the catalogue the card is a Review with no cost and no package acts on it' {
            $r = Invoke-F34Priced -Prices @{ PBI_PREMIUM_PER_USER_ADDON = $null; PBI_PREMIUM_PER_USER = $null } -Body { Invoke-F34 -Skus @('SPE_E5') -Rows @((New-F34Row)) -Workspaces $script:fuPpuMap }
            $r.Card.Count | Should -Be 1
            [decimal]$r.Card[0].ComplianceCost | Should -Be 0
            $r.RowCost | Should -Be 0
            $r.Card[0].Confidence | Should -Be 'Review'
            $r.Card[0].Metadata['RemediationIneligible'] | Should -BeTrue
            $r.Card[0].Text | Should -Match 'is not in the current price list, so no compliance cost is quoted'
            $r.Card[0].Text | Should -Not -Match 'Estimated compliance cost'
            "$($r.Row.'Remediation Ineligible Tags')" | Should -Match 'PBI_UNLICENSED_CONSUMER'
            $r.Actions.Count | Should -Be 0
        }

        It 'a licence change inside the window states what the account holds now and keeps the figure at Review' {
            $log = New-F34Log -Rows @((New-F34Row)) -Workspaces $script:fuPpuMap
            $seat = Invoke-PbSeat -Skus @('SPE_E5') -TenantOver $log.Tenant -Props (@{ LastLicenseChange = [datetime]::UtcNow.AddDays(-2).ToString('yyyy-MM-dd') } + $log.Props)
            $card = @(Get-PbTag $seat 'PBI_UNLICENSED_CONSUMER')
            $card.Count | Should -Be 1
            $card[0].Text | Should -Match ([regex]::Escape('This account currently holds Power BI Pro but no Premium Per User license, and its licenses changed during the period.'))
            $card[0].Text | Should -Not -Match 'holds no Power BI Pro'
            $card[0].Confidence | Should -Be 'Review'
            [decimal]$card[0].ComplianceCost | Should -Be $script:f34AddonAnnual
        }

        It 'a truncated log keeps the card and the figure, at Review, and says the count may be low' {
            $log = New-F34Log -Rows @((New-F34Row)) -Workspaces $script:fuPpuMap
            $over = @{}; foreach ($k in $log.Tenant.Keys) { $over[$k] = $log.Tenant[$k] }
            $over.PbiActivityComplete = $false
            $seat = Invoke-PbSeat -Skus @('SPE_E5') -TenantOver $over -Props $log.Props
            $card = @(Get-PbTag $seat 'PBI_UNLICENSED_CONSUMER')
            $card.Count | Should -Be 1
            $card[0].Confidence | Should -Be 'Review'
            [decimal]$card[0].ComplianceCost | Should -Be $script:f34AddonAnnual
            $card[0].Text | Should -Match ([regex]::Escape('The activity log was only partly read; the events above are real, the count may be low.'))
        }

        It 'a seat already claimed for licence removal books nothing and is not told to build on a base that is leaving' {
            $log = New-F34Log -Rows @((New-F34Row)) -Workspaces $script:fuPpuMap
            $seat = Invoke-PbSeat -Skus @('SPE_E5') -TenantOver $log.Tenant -Props $log.Props
            $claim = [Recommendation]::new(); $claim.Tag = 'DORMANT'; $claim.Tier = 1; $claim.Savings = [decimal]$seat.Ctx.AnnualCost
            $prior = [System.Collections.Generic.Dictionary[string, System.Collections.Generic.List[Recommendation]]]::new([StringComparer]::OrdinalIgnoreCase)
            $prior['DORMANT'] = [System.Collections.Generic.List[Recommendation]]::new(); $prior['DORMANT'].Add($claim)
            $claimed = @(& $script:fuDef.Evaluate $seat.Ctx $prior $seat.Tenant | Where-Object { $null -ne $_ })
            $claimed.Count | Should -Be 1
            [decimal]$claimed[0].ComplianceCost | Should -Be 0
            $claimed[0].Text | Should -Match ([regex]::Escape('This account is also flagged for license removal elsewhere in this assessment, so no compliance cost is booked here.'))
            $claimed[0].Text | Should -Not -Match 'add-on'
            $claimed[0].Text | Should -Not -Match 'Estimated compliance cost'
        }

        It 'a disabled account and a guest stay out of the card, as before' {
            $log = New-F34Log -Rows @((New-F34Row)) -Workspaces $script:fuPpuMap
            foreach ($p in @(@{ IsAccountEnabled = $false }, @{ IsGuest = $true })) {
                $seat = Invoke-PbSeat -Skus @('SPE_E5') -TenantOver $log.Tenant -Props ($p + $log.Props)
                @(Get-PbTag $seat 'PBI_UNLICENSED_CONSUMER').Count | Should -Be 0
            }
        }
    }
}
