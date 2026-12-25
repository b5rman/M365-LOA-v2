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
        $script:f34Ppu.Card[0].Confidence | Should -Be 'Medium' -Because 'a cost on confirmed Premium Per User content is never High (owner decision, December 2026)'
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
    It 'an active standalone Power BI Pro is outside 177: the Premium Per User access review (174) takes the seat with its own estimate and 176 stands down' {
        # Until the finding 34 follow-up this seat carried 176's blocked-viewer review alone. 174 now reports the
        # Premium Per User content, and 176 does not report the same content a second time.
        $r = Invoke-F34 -Skus @('SPE_E3', 'POWER_BI_PRO') -Rows @((New-F34Row), (New-F34Row)) -Workspaces @{ $script:f34Ws = (New-F34Ws Ppu) }
        $r.Card.Count | Should -Be 0 -Because 'by design: 177 is the account with no live Power BI licence'
        @(Get-PbTag $r.Seat 'PBI_VIEWER_BLOCKED').Count | Should -Be 0
        @(Get-PbTag $r.Seat 'PBI_VIEWER_FREE').Count | Should -Be 0
        $review = @(Get-PbTag $r.Seat 'PBI_PPU_ACCESS_REVIEW')
        $review.Count | Should -Be 1
        $review[0].Confidence | Should -Be 'Medium'
        [decimal]$review[0].Savings | Should -Be 0
        [decimal]$review[0].ComplianceCost | Should -Be $script:f34AddonAnnual
        $r.RowCost | Should -Be $script:f34AddonAnnual
        [decimal](ConvertTo-StableDecimal $r.Row.'Estimated Annual Savings (EUR)') | Should -Be 0
        # CARD ALONE: one compliance package, its own and never 177's.
        ($r.Actions -join '|') | Should -BeExactly 'Premium Per User access for Power BI Pro holders'
        $r.Actions | Should -Not -Contain $script:f34Action
        [decimal]$r.Plan.Totals.SavingsEUR | Should -Be 0
        # CONTROL: with 174 left out, 176 keeps its own blocked-viewer review, in the review-only action.
        $log = New-F34Log -Rows @((New-F34Row), (New-F34Row)) -Workspaces @{ $script:f34Ws = (New-F34Ws Ppu) }
        $without = Invoke-PbSeat -Skus @('SPE_E3', 'POWER_BI_PRO') -TenantOver $log.Tenant -Props $log.Props -Without @('PBI_PPU_ACCESS_REVIEW')
        @(Get-PbTag $without 'PBI_VIEWER_BLOCKED').Count | Should -Be 1
        $script:f34Actions.Actions['PBI_VIEWER_BLOCKED'].Hygiene | Should -BeTrue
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

        It 'explicit success (<Name>) on the Premium Per User workspace books the add-on at Medium confidence, in its package' -ForEach @(
            @{ Name = 'boolean true'; Value = $true }
            @{ Name = 'the string True'; Value = 'True' }
            @{ Name = 'the number 1'; Value = 1 }
        ) {
            $r = Invoke-F34 -Skus @('SPE_E5') -Off $script:f34E5Off -Rows @((New-F34Row -IsSuccess $Value)) -Workspaces $script:f34PpuMap
            $r.Card.Count | Should -Be 1
            [decimal]$r.Card[0].ComplianceCost | Should -Be $script:f34AddonAnnual
            $r.RowCost | Should -Be $script:f34AddonAnnual
            $r.Card[0].Confidence | Should -Be 'Medium' -Because 'a cost on confirmed Premium Per User content is never High (owner decision, December 2026)'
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
            $r.Card[0].Confidence | Should -Be 'Medium' -Because 'a cost on confirmed Premium Per User content is never High (owner decision, December 2026)'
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
            $r.Card[0].Confidence | Should -Be 'High' -Because 'the cost is on the ordinary content alone, so the Premium Per User rule does not lower it'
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
                $r.Card[0].Confidence | Should -Be 'Medium' -Because 'a cost on confirmed Premium Per User content is never High (owner decision, December 2026)'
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
}

Describe 'Finding 34 follow-up -- 174 reviews a Power BI Pro holder with confirmed use of Premium Per User content' {
    BeforeAll {
        $script:arActions = Import-RemediationActions -Path (Join-Path $PSScriptRoot '..' 'remediation' 'RemediationActions.json')
        $script:arTag = 'PBI_PPU_ACCESS_REVIEW'
        $script:arWsPpu = '00000000-0000-4000-8000-0000000000a1'
        $script:arWsOrd = '00000000-0000-4000-8000-0000000000a2'
        $script:arWsF64 = '00000000-0000-4000-8000-0000000000a3'
        $script:arDsA = '00000000-0000-4000-8000-0000000000d1'
        $script:arDsB = '00000000-0000-4000-8000-0000000000d2'
        $script:arAddonAnnual = [math]::Round([decimal](Get-SkuMonthlyPrice 'PBI_PREMIUM_PER_USER_ADDON') * 12, 2)
        $script:arDef = @($script:pbScenarios | Where-Object { $_.Tag -eq $script:arTag })[0]

        # A workspace entry as the collector writes it (the three kinds differ by capacity alone).
        function script:New-ArWs {
            param([ValidateSet('Ppu', 'Shared', 'F64', 'Unresolved')][string]$Kind, [string]$Name = 'Contoso Sales')
            $e = @{ Name = $Name; CapacityId = ''; Sku = ''; CapacityState = ''; AllowsFreeViewers = $false; IsPpu = $false; IsTrial = $false
                    IsUnresolvedCapacity = $false; Type = 'Workspace'; IsShared = $true }
            if ($Kind -eq 'Ppu') { $e.CapacityId = '00000000-0000-4000-8000-0000000000c2'; $e.Sku = 'PPU'; $e.CapacityState = 'Active'; $e.IsPpu = $true }
            if ($Kind -eq 'F64') { $e.CapacityId = '00000000-0000-4000-8000-0000000000c1'; $e.Sku = 'F64'; $e.CapacityState = 'Active'; $e.AllowsFreeViewers = $true }
            if ($Kind -eq 'Unresolved') { $e.CapacityId = '00000000-0000-4000-8000-0000000000c9'; $e.IsUnresolvedCapacity = $true }
            return $e
        }
        # One raw activity-log row. IsSuccess is stamped only when given; a blank DatasetId names no model.
        function script:New-ArRow {
            param([string]$WorkspaceId = $script:arWsPpu, [string]$DatasetId = '', [string]$Activity = 'ViewReport', [object]$IsSuccess)
            $row = [PSCustomObject]@{ UserId = $script:pbUpn; Activity = $Activity; WorkspaceId = $WorkspaceId; DatasetId = $DatasetId; CreationTime = '2026-12-01T10:00:00Z' }
            if ($PSBoundParameters.ContainsKey('IsSuccess')) { $row | Add-Member -NotePropertyName 'IsSuccess' -NotePropertyValue $IsSuccess -Force }
            return $row
        }
        # A seat with that log through every scenario (or all but -Without, plus -Later appended after the last
        # one), then the row and the plan from its Power BI cards alone, the row passed through CSV.
        function script:Invoke-Ar {
            param([string[]]$Skus, [hashtable]$Off = @{}, [object[]]$Rows, [hashtable]$Workspaces, [hashtable]$Datasets = @{},
                  [hashtable]$Props = @{}, [hashtable]$TenantOver = @{}, [string[]]$Without = @(), [hashtable[]]$Later = @())
            $log = ConvertTo-PbiUserProfile -Rows $Rows
            $p = @{ PbiRole = 'None'; PbiEventCount = 0 }
            if ($log.ContainsKey($script:pbUpn)) { $p = @{ PbiRole = [string]$log[$script:pbUpn].Role; PbiEventCount = [int]$log[$script:pbUpn].EventCount; PbiClients = 'Power BI Web' } }
            foreach ($k in $Props.Keys) { $p[$k] = $Props[$k] }
            $t = @{ _TenantData = @('PbiActivityData'); PbiActivityLoaded = $true; PbiActivityComplete = $true; PbiActivityWindowDays = 27; PbiActivityDaysRead = 28
                    PbiActivityProfile = $log; PbiWorkspaceMap = $Workspaces; PbiDatasetMap = $Datasets; PbiWorkspaceMapComplete = $true
                    HasQualifyingPbiCapacity = (@($Workspaces.Values | Where-Object { $_.AllowsFreeViewers }).Count -gt 0) }
            foreach ($k in $TenantOver.Keys) { $t[$k] = $TenantOver[$k] }
            $saved = $script:pbScenarios
            try {
                if ($Later.Count -gt 0) { $script:pbScenarios = @($saved) + @($Later) }
                $seat = Invoke-PbSeat -Skus $Skus -Off $Off -TenantOver $t -Props $p -Without $Without
            } finally { $script:pbScenarios = $saved }
            $recs = [Recommendation[]]@($seat.Recs | Where-Object { $_.Tag -like 'PBI_*' })
            $row = Build-UserRow -Context $seat.Ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs)
            $plan = Build-RemediationPlan -UserRows @(@($row) | ConvertTo-Csv | ConvertFrom-Csv) -ActionData $script:arActions -Config @{ HourlyRateEUR = [decimal]125 } -SkuData $script:pbSkuData
            $packages = @(@($plan.Phases | ForEach-Object { $_.Packages }) + @($plan.ComplianceLane) | Where-Object { $_ })
            return @{
                Seat = $seat; Row = $row; Plan = $plan
                Review = @(Get-PbTag $seat $script:arTag)
                Blocked = @(Get-PbTag $seat 'PBI_VIEWER_BLOCKED'); Free = @(Get-PbTag $seat 'PBI_VIEWER_FREE'); Gap = @(Get-PbTag $seat 'PBI_UNLICENSED_CONSUMER')
                Actions = [string[]]@($packages | Where-Object { @($_.Users | ForEach-Object { $_.UPN }) -contains $script:pbUpn } | ForEach-Object { $_.Action })
            }
        }
        function script:Invoke-ArPriced {
            param([hashtable]$Prices, [scriptblock]$Body)
            $saved = @{}
            foreach ($k in $Prices.Keys) { $saved[$k] = $script:pbSkuData.MonthlyPrices[$k] }
            try {
                foreach ($k in $Prices.Keys) { if ($null -eq $Prices[$k]) { $script:pbSkuData.MonthlyPrices.Remove($k) } else { $script:pbSkuData.MonthlyPrices[$k] = [decimal]$Prices[$k] } }
                return (& $Body)
            } finally { foreach ($k in $saved.Keys) { $script:pbSkuData.MonthlyPrices[$k] = $saved[$k] } }
        }
        function script:Get-ArEstimate { param([decimal]$Amount) return "Estimated compliance cost: $($script:pbEur)$($Amount.ToString('N2', [cultureinfo]::InvariantCulture))/yr." }
        # The one place that says what a card with its cost, and a withheld one, look like.
        function script:Assert-ArPriced {
            param($Card, [decimal]$Amount = $script:arAddonAnnual, [string]$Confidence = 'Medium')
            [decimal]$Card.ComplianceCost | Should -Be $Amount
            [decimal]$Card.Savings | Should -Be 0
            [int]$Card.Tier | Should -Be 3
            $Card.Confidence | Should -BeExactly $Confidence
            $Card.Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
            $Card.Metadata.ContainsKey('PpuReview') | Should -BeFalse
            $Card.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
            $Card.Text.EndsWith((Get-ArEstimate $Amount)) | Should -BeTrue -Because "both dashboards read the amount at the very end: $($Card.Text)"
            $Card.Text | Should -Match ([regex]::Escape('The estimate covers continued access with the Premium Per User add-on at the configured price and assumes Power BI Pro is retained.'))
            ([regex]::Matches($Card.Text, [regex]::Escape([string]$script:pbEur))).Count | Should -Be 1
            $Card.Text | Should -Not -Match ([regex]::Escape($script:arNoFigure))
        }
        function script:Assert-ArWithheld {
            param($Card, [string]$Reason = $script:arNoFigure)
            [decimal]$Card.ComplianceCost | Should -Be 0
            [decimal]$Card.Savings | Should -Be 0
            $Card.Confidence | Should -BeExactly 'Review'
            $Card.Metadata['RemediationIneligible'] | Should -BeTrue
            $Card.Metadata.ContainsKey('PpuReview') | Should -BeFalse
            $Card.Text | Should -Not -Match ([regex]::Escape([string]$script:pbEur))
            $Card.Text | Should -Not -Match '(?i)estimated|\bcost\b'
            $Card.Text.EndsWith($Reason) | Should -BeTrue
        }
        # A scenario that runs after every real one and books a removal of the named licences.
        function script:New-ArLaterClaim {
            param([string[]]$Flagged, [decimal]$Savings = 145.20d)
            $f = $Flagged; $s = $Savings
            return @{ Tag = 'ZZ_LATER_CLAIM'; Category = 'Test'; Tier = 2; Confidence = 'High'; Priority = 999; DependsOn = @()
                      Evaluate = { param($ctx, $prior, $tenant)
                          $r = [Recommendation]::new(); $r.Tag = 'ZZ_LATER_CLAIM'; $r.Category = 'Test'; $r.Text = 'A later claim.'; $r.Savings = $s
                          $r.Confidence = 'High'; $r.Tier = 2; $r.Priority = 999; $r.Metadata['FlaggedSkus'] = [string[]]$f; return $r }.GetNewClosure() }
        }
        function script:Get-SwapTenant([int]$Domestic, [bool]$Display) {
            $t = @{ _TenantData = @('PstnData'); IncludeAssessmentText = $Display }
            foreach ($k in $script:pbGrid.TenantWithPstn.Keys) {
                $t[$k] = Copy-PbValue $script:pbGrid.TenantWithPstn[$k]
            }
            $t.PstnCallProfile[$script:pbUpn].Domestic = $Domestic
            $t.PstnCallProfile[$script:pbUpn].Total = $Domestic
            return $t
        }
        $script:arNoFigure = 'The assessment could not confirm that a qualifying Power BI Pro license would remain after the proposed changes.'
        $script:arNoPrice = 'The current price list does not provide an add-on price.'
        $script:arAction = 'Premium Per User access for Power BI Pro holders'
        $script:arPpuMap = @{ $script:arWsPpu = (New-ArWs Ppu) }
        $script:arDirect = Invoke-Ar -Skus @('SPE_E3', 'POWER_BI_PRO') -Rows @((New-ArRow), (New-ArRow)) -Workspaces $script:arPpuMap
    }

    Context 'A19 booked E5 replacements' -Tag 'A19Swap' {

        It 'prices 174 once after <Producer> with standalone Pro <Dual> and presentation <Display>' -Tag A19Price -ForEach @(
            foreach ($domestic in 0, 1) {
                foreach ($dual in $false, $true) {
                    foreach ($display in $false, $true) {
                        @{ Domestic = $domestic; Producer = @('E5_VOICE','AUDIO_CONF_SHELFWARE')[$domestic]; Dual = $dual; Display = $display }
                    }
                }
            }
        ) {
            $skus = @('SPE_E5')
            if ($Dual) { $skus += 'POWER_BI_PRO' }
            $tenant = Get-SwapTenant $Domestic $Display
            $tenant._TenantData += 'PbiActivityData'
            $x = Invoke-Ar -Skus $skus -Rows @((New-ArRow), (New-ArRow)) -Workspaces $script:arPpuMap -TenantOver $tenant
            $x.Review.Count | Should -Be 1
            $swaps = @($x.Seat.Recs | Where-Object Tag -in 'E5_VOICE','AUDIO_CONF_SHELFWARE')
            $swaps.Count | Should -Be 1
            $swaps[0].Tag | Should -BeExactly $Producer
            $swaps[0].Savings | Should -Be 77.28d
            $swaps[0].Metadata.ContainsKey('Presentation') | Should -Be $Display
            $row = Build-UserRow -Context $x.Seat.Ctx -Recommendations $x.Seat.Recs -PrimaryCategory (Get-PrimaryCategory -Results $x.Seat.Recs)
            $row.'Estimated Annual Savings (EUR)' | Should -Be $(if ($Dual) { 222.48d } else { 77.28d })
            Assert-ArPriced $x.Review[0]
            $x.Review[0].Priority | Should -Be 9999
            $x.Review[0].Metadata.CoveredPpuWorkspaceIds | Should -Be @($script:arWsPpu)
            $row.'Estimated Compliance Cost (EUR)' | Should -Be 102d
            $x.Actions | Should -Contain $script:arAction
        }

        It 'checks list pricing and isolated cheaper targets for <Source> on both routes' -Tag A19Price -ForEach @(
            @{ Source = 'MICROSOFT365_E5'; Target = 'SPE_E5_NOPSTNCONF'; Difference = 77.28d }
            @{ Source = 'ENTERPRISEPREMIUM'; Target = 'ENTERPRISEPREMIUM_NOPSTNCONF'; Difference = 0d }
            @{ Source = 'Microsoft_365_E5_(no_Teams)'; Target = 'Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing'; Difference = 0d }
            @{ Source = 'O365_w/o_Teams_Bundle_M5'; Target = 'Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing'; Difference = 0d }
        ) {
            foreach ($domestic in 0,1) {
                $tenant = Get-SwapTenant $domestic $true
                $tenant._TenantData += 'PbiActivityData'
                $params = @{ Skus = @($Source); Rows = @((New-ArRow), (New-ArRow)); Workspaces = $script:arPpuMap; TenantOver = $tenant }
                $x = Invoke-Ar @params
                $paid = @($x.Seat.Recs | Where-Object { $_.Tag -in 'E5_VOICE','AUDIO_CONF_SHELFWARE' -and $_.Savings -gt 0 })
                if ($Difference -eq 0) {
                    $paid.Count | Should -Be 0
                    Assert-ArPriced $x.Review[0]
                    $prices = @{ $Target = (Get-SkuMonthlyPrice $Source) - 1d }
                    $x = Invoke-ArPriced -Prices $prices -Body { Invoke-Ar @params }
                    $paid = @($x.Seat.Recs | Where-Object { $_.Tag -in 'E5_VOICE','AUDIO_CONF_SHELFWARE' -and $_.Savings -gt 0 })
                }
                $paid.Count | Should -Be 1
                $paid[0].Tag | Should -BeExactly @('E5_VOICE','AUDIO_CONF_SHELFWARE')[$domestic]
                $paid[0].Savings | Should -Be $(if ($Difference) { $Difference } else { 12d })
                $paid[0].Metadata.PpuBaseSwap.Source | Should -BeExactly $Source
                $paid[0].Metadata.PpuBaseSwap.Target | Should -BeExactly $Target
                $x.Review.Count | Should -Be 1
                Assert-ArPriced $x.Review[0]
            }
        }

        It 'distinguishes the standalone duplicate, suite duplicate and forced 240 on <_>' -Tag A19Boundary -ForEach @(
            'DUPLICATE','DUPLICATE_REVIEW','forced 240'
        ) {
            $forced = $_ -eq 'forced 240'
            $tag = if ($forced) { 'PBI_PRO_WASTE' } else { $_ }
            foreach ($domestic in 0,1) {
                $tenant = Get-SwapTenant $domestic $true
                $tenant._TenantData += 'PbiActivityData'
                $params = @{
                    Rows = @((New-ArRow), (New-ArRow)); Workspaces = $script:arPpuMap; TenantOver = $tenant
                    Props = @{ HasUnknownSku = ($tag -eq 'DUPLICATE_REVIEW') }
                }
                if ($forced) { $params.Without = @('DUPLICATE') }
                $x = Invoke-Ar @params -Skus @('SPE_E5','POWER_BI_PRO')
                $owner = @(Get-PbTag $x.Seat $tag)
                $owner.Count | Should -Be 1
                $owner[0].Savings | Should -Be 145.20d
                $paid = @($x.Seat.Recs | Where-Object { $_.Savings -gt 0 })
                $paid.Count | Should -Be 2
                $swap = @($paid | Where-Object Tag -in 'E5_VOICE','AUDIO_CONF_SHELFWARE')
                $swap.Count | Should -Be 1
                $swap[0].Tag | Should -BeExactly @('E5_VOICE','AUDIO_CONF_SHELFWARE')[$domestic]
                $swap[0].Savings | Should -Be 77.28d
                $x.Review.Count | Should -Be 1
                if ($forced) {
                    $owner[0].Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
                    Assert-ArWithheld $x.Review[0]
                    continue
                }
                $owner[0].Metadata.FlaggedSkus | Should -Be @('POWER_BI_PRO')
                $owner[0].Metadata.CoveredBy.POWER_BI_PRO | Should -BeExactly 'SPE_E5'
                @(Get-PbTag $x.Seat 'PBI_PRO_WASTE').Count | Should -Be 0
                Assert-ArPriced $x.Review[0]

                $suite = Invoke-Ar @params -Skus @('SPE_E5','SPE_E5_CALLINGMINUTES')
                $claim = @(Get-PbTag $suite.Seat $tag)
                $claim.Count | Should -Be 1
                $claim[0].Metadata.FlaggedSkus | Should -Be @('SPE_E5')
                $claim[0].Metadata.CoveredBy.SPE_E5 | Should -BeExactly 'SPE_E5_CALLINGMINUTES'
                $claim[0].Savings | Should -Be 732.48d
                @($suite.Seat.Recs | Where-Object Tag -in 'E5_VOICE','AUDIO_CONF_SHELFWARE').Count | Should -Be 0
                # A second mapped E5 must not be re-picked even when its replacement is cheaper.
                $two = Invoke-PbSeat -Skus @('SPE_E5','ENTERPRISEPREMIUM') -TenantOver $tenant
                $prior = @{ $tag = $claim }
                $defs = @($script:pbScenarios | Where-Object Tag -in 'E5_VOICE','AUDIO_CONF_SHELFWARE')
                $defs.Count | Should -Be 2
                Invoke-ArPriced -Prices @{ ENTERPRISEPREMIUM_NOPSTNCONF = 40d } -Body {
                    foreach ($def in $defs) {
                        (& $def.Evaluate $two.Ctx $prior $two.Tenant) | Should -BeNullOrEmpty
                        if ($def.Tag -eq $swap[0].Tag) {
                            $control = & $def.Evaluate $two.Ctx @{} $two.Tenant
                            $control.Metadata.PpuBaseSwap.Source | Should -BeExactly 'SPE_E5'
                            $control.Savings | Should -Be 77.28d
                        }
                    }
                }
            }
        }

        It 'keeps the existing 174 pricing and evidence rules beside a paid swap for <_>' -Tag A19Boundary -ForEach @(
            'incomplete log','recent change','model only','ordinary workspace','add-on','full PPU','trial','unknown bundle',
            'disabled suite','ambiguous disabled','disabled standalone','unpriced','alternate price'
        ) {
            $tenant = Get-SwapTenant 0 $true
            $tenant._TenantData += 'PbiActivityData'
            $params = @{ Skus = @('SPE_E5'); Rows = @((New-ArRow), (New-ArRow)); Workspaces = $script:arPpuMap; TenantOver = $tenant; Off = @{} }
            $prices = @{}
            $amount = 102d
            $confidence = 'Medium'
            $expect = 'priced'
            switch ($_) {
                'incomplete log' { $tenant.PbiActivityComplete = $false; $confidence = 'Review' }
                'recent change' { $params.Props = @{ LastLicenseChange = [datetime]::UtcNow.AddDays(-2).ToString('yyyy-MM-dd') }; $confidence = 'Review' }
                'model only' {
                    $params.Workspaces = @{ $script:arWsPpu = (New-ArWs Ppu); $script:arWsOrd = (New-ArWs F64) }
                    $params.Datasets = @{ $script:arDsA = $script:arWsPpu }
                    $params.Rows = @((New-ArRow -WorkspaceId $script:arWsOrd -DatasetId $script:arDsA -IsSuccess $true))
                }
                'ordinary workspace' {
                    $params.Rows = @((New-ArRow -WorkspaceId $script:arWsOrd))
                    $params.Workspaces = @{ $script:arWsOrd = (New-ArWs Shared) }
                    $expect = 'absent'
                }
                'add-on' { $params.Skus += 'PBI_PREMIUM_PER_USER_ADDON'; $expect = 'absent' }
                'full PPU' { $params.Skus += 'PBI_PREMIUM_PER_USER'; $expect = 'absent' }
                'trial' { $params.Skus += 'POWER_BI_INDIVIDUAL_USER'; $expect = 'absent' }
                'unknown bundle' { $params.Skus += 'UNKNOWN_PAID_BUNDLE'; $prices.UNKNOWN_PAID_BUNDLE = 20d; $expect = 'absent' }
                'disabled suite' { $params.Off.SPE_E5 = @('BI_AZURE_P2'); $expect = '177' }
                'ambiguous disabled' { $params.Skus += 'POWER_BI_PRO'; $params.Off.SPE_E5 = @('BI_AZURE_P2'); $expect = 'absent' }
                'disabled standalone' { $params.Skus += 'POWER_BI_PRO'; $params.Off.POWER_BI_PRO = @('BI_AZURE_P2'); $expect = 'absent' }
                'unpriced' { $prices.PBI_PREMIUM_PER_USER_ADDON = $null; $expect = 'no price' }
                'alternate price' { $prices.PBI_PREMIUM_PER_USER_ADDON = 9.83d; $amount = 117.96d }
            }
            $x = Invoke-ArPriced -Prices $prices -Body { Invoke-Ar @params }
            $swap = @(Get-PbTag $x.Seat 'E5_VOICE')
            $swap.Count | Should -Be 1
            $swap[0].Savings | Should -Be 77.28d
            if ($params.Off.Count) {
                $x.Seat.Maps.Flat.Contains('BI_AZURE_P2') | Should -BeTrue
                $x.Seat.Maps.Flat.Contains('POWER_BI_PRO') | Should -Be ($params.Skus.Count -eq 1)
                $x.Seat.Maps.ByLicence[@($params.Off.Keys)[0]].Contains('POWER_BI_PRO') | Should -BeTrue
            }
            if ($expect -eq '177') {
                $x.Gap.Count | Should -Be 1
                $x.Gap[0].ComplianceCost | Should -Be 102d
                $x.Review.Count | Should -Be 0
            } elseif ($expect -eq 'absent') {
                $x.Review.Count | Should -Be 0
            } else {
                $x.Review.Count | Should -Be 1
                $x.Gap.Count | Should -Be 0
                if ($expect -eq 'no price') { Assert-ArWithheld $x.Review[0] -Reason $script:arNoPrice }
                else { Assert-ArPriced $x.Review[0] -Amount $amount -Confidence $confidence }
            }
        }

        It '<Producer> records the single booked source and target with display <Display>' -ForEach @(
            @{ Producer = 'E5_VOICE'; Domestic = 0; Display = $true }
            @{ Producer = 'E5_VOICE'; Domestic = 0; Display = $false }
            @{ Producer = 'AUDIO_CONF_SHELFWARE'; Domestic = 1; Display = $true }
            @{ Producer = 'AUDIO_CONF_SHELFWARE'; Domestic = 1; Display = $false }
        ) {
            $seat = Invoke-PbSeat -Skus @('SPE_E5', 'POWER_BI_PRO') -TenantOver (Get-SwapTenant $Domestic $Display)
            $swaps = @($seat.Recs | Where-Object { $_.Tag -in 'E5_VOICE', 'AUDIO_CONF_SHELFWARE' })
            $swaps.Count | Should -Be 1
            $swap = $swaps[0]
            $swap.Tag | Should -BeExactly $Producer
            $swap.Savings | Should -Be 77.28d
            $swap.Metadata.FlaggedSkus | Should -Be @('SPE_E5')
            $swap.Metadata.ContainsKey('Presentation') | Should -Be $Display
            $duplicate = @(Get-PbTag $seat 'DUPLICATE')
            $duplicate.Count | Should -Be 1
            $duplicate[0].Metadata.FlaggedSkus | Should -Be @('POWER_BI_PRO')
            $duplicate[0].Metadata.ContainsKey('PpuBaseSwap') | Should -BeFalse
            @(Get-PbTag $seat 'PBI_PRO_WASTE').Count | Should -Be 0
            $swap.Metadata.ContainsKey('PpuBaseSwap') | Should -BeTrue
            $swap.Metadata.PpuBaseSwap.Source | Should -BeExactly 'SPE_E5'
            $swap.Metadata.PpuBaseSwap.Target | Should -BeExactly 'SPE_E5_NOPSTNCONF'
        }

        It 'retains the booked alias verbatim on <Producer> in both text modes' -ForEach @(
            @{ Producer = 'E5_VOICE'; Domestic = 0 }
            @{ Producer = 'AUDIO_CONF_SHELFWARE'; Domestic = 1 }
        ) {
            $rows = foreach ($display in $false, $true) {
                $seat = Invoke-PbSeat -Skus @('MICROSOFT365_E5') -TenantOver (Get-SwapTenant $Domestic $display)
                $cards = @(Get-PbTag $seat $Producer)
                $cards.Count | Should -Be 1
                $cards[0].Savings | Should -Be 77.28d
                $meta = $cards[0].Metadata
                $meta.FlaggedSkus | Should -Be @('MICROSOFT365_E5')
                $meta.ContainsKey('Presentation') | Should -Be $display
                if ($display) { $meta.Presentation.Target = 'unrelated-display-value' }
                $meta.PpuBaseSwap.Source | Should -BeExactly 'MICROSOFT365_E5'
                $meta.PpuBaseSwap.Target | Should -BeExactly 'SPE_E5_NOPSTNCONF'
                Build-UserRow -Context $seat.Ctx -Recommendations $seat.Recs -PrimaryCategory (Get-PrimaryCategory -Results $seat.Recs)
            }
            foreach ($column in 'Estimated Annual Savings (EUR)', 'Estimated Compliance Cost (EUR)', 'Savings Breakdown', 'All Tags') {
                $rows[0].$column | Should -Be $rows[1].$column -Because $column
            }
        }

        It 'keeps both zero-value proxy cards free of claims and replacement evidence' {
            $seat = Invoke-PbSeat -Skus @('SPE_E5') -TenantOver @{ IncludeAssessmentText = $true }
            foreach ($tag in 'E5_VOICE', 'AUDIO_CONF_SHELFWARE') {
                $cards = @(Get-PbTag $seat $tag)
                $cards.Count | Should -Be 1
                $cards[0].Savings | Should -Be 0
                $cards[0].Metadata.Presentation.Proxy | Should -BeTrue
                $cards[0].Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
                $cards[0].Metadata.ContainsKey('PpuBaseSwap') | Should -BeFalse
            }
        }

        It 'does not stamp the informational card when the target price is <Price>' -ForEach @(
            @{ Price = $null }
            @{ Price = 61.04d }
            @{ Price = 62d }
        ) {
            $tenant = Get-SwapTenant 0 $true
            $seat = Invoke-ArPriced -Prices @{ SPE_E5_NOPSTNCONF = $Price } -Body {
                Invoke-PbSeat -Skus @('SPE_E5') -TenantOver $tenant
            }
            @(Get-PbTag $seat 'E5_VOICE').Count | Should -Be 0
            $cards = @(Get-PbTag $seat 'AUDIO_CONF_SHELFWARE')
            $cards.Count | Should -Be 1
            $cards[0].Savings | Should -Be 0
            $cards[0].Metadata.ContainsKey('PpuBaseSwap') | Should -BeFalse
        }

        It 'copies the selected variant rather than the first E5 for <Producer>' -ForEach @(
            @{ Producer = 'E5_VOICE'; Domestic = 0 }
            @{ Producer = 'AUDIO_CONF_SHELFWARE'; Domestic = 1 }
        ) {
            # Exercise the actual picker in isolation, with no prior removal of either suite.
            $tenant = Get-SwapTenant $Domestic $false
            $seat = Invoke-PbSeat -Skus @('SPE_E5', 'Microsoft_365_E5_(no_Teams)') -TenantOver $tenant
            $target = 'Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing'
            $def = $script:pbScenarios | Where-Object Tag -eq $Producer
            $swap = Invoke-ArPriced -Prices @{ SPE_E5_NOPSTNCONF = $null; $target = 50d } -Body {
                & $def.Evaluate $seat.Ctx @{} $seat.Tenant
            }
            $swap.Savings | Should -Be 39d
            $swap.Metadata.FlaggedSkus | Should -Be @('Microsoft_365_E5_(no_Teams)')
            $swap.Metadata.PpuBaseSwap.Source | Should -BeExactly 'Microsoft_365_E5_(no_Teams)'
            $swap.Metadata.PpuBaseSwap.Target | Should -BeExactly $target
        }
    }

    It 'premise: the add-on is priced in the catalogue, and 174 runs before 176 and 177' {
        $script:arAddonAnnual | Should -BeGreaterThan 0
        [int]$script:arDef.Priority | Should -Be 174
        $order = @($script:pbScenarios | ForEach-Object { $_.Tag })
        [array]::IndexOf($order, $script:arTag) | Should -BeLessThan ([array]::IndexOf($order, 'PBI_SHELFWARE'))
        [array]::IndexOf($order, $script:arTag) | Should -BeLessThan ([array]::IndexOf($order, 'PBI_UNLICENSED_CONSUMER'))
    }

    It 'a live Power BI Pro with a confirmed view of a Premium Per User workspace gets one card with the add-on cost: <Name>' -ForEach @(
        @{ Name = 'standalone Power BI Pro beside Microsoft 365 E3'; Skus = @('SPE_E3', 'POWER_BI_PRO') }
        @{ Name = 'Power BI Pro bundled in Microsoft 365 E5'; Skus = @('SPE_E5') }
        @{ Name = 'Power BI Pro bundled in Office 365 E5'; Skus = @('ENTERPRISEPREMIUM') }
    ) {
        $r = Invoke-Ar -Skus $Skus -Rows @((New-ArRow), (New-ArRow)) -Workspaces $script:arPpuMap
        $r.Review.Count | Should -Be 1
        $c = $r.Review[0]
        Assert-ArPriced $c
        $c.Category | Should -Be 'Power BI PPU Access Review'
        $c.Text | Should -Match ([regex]::Escape('This account recorded 2 Power BI events in the last 27 days.'))
        $c.Text | Should -Match ([regex]::Escape('The activity log records Power BI use in a workspace that currently requires Premium Per User: Contoso Sales.'))
        $c.Text | Should -Match ([regex]::Escape('This account has Power BI Pro and no Premium Per User license.'))
        $c.Text | Should -Match ([regex]::Escape('Consider checking whether continued access is needed and what entitlement covers it.'))
        $c.Text | Should -Match ([regex]::Escape('The assessment could not confirm ongoing Premium Per User access.'))
        $c.Text | Should -Match ([regex]::Escape('A trial or a change in licensing or workspace configuration may explain the activity.'))
        @($c.Text -split '(?<=[.!?])\s+(?=[A-Z0-9])' | Where-Object { @($_ -split '\s+').Count -gt 40 }).Count | Should -Be 0
        $c.Text | Should -Not -Match '(?i)unlicensed|breach|owed|must|ViewReport|[0-9a-f]{8}-[0-9a-f]{4}-'
        $r.Gap.Count | Should -Be 0 -Because '177 is the account with no live Power BI Pro'
        $r.Blocked.Count | Should -Be 0 -Because '176 does not report the same content a second time'
        $r.Free.Count | Should -Be 0 -Because 'Free never opens Premium Per User content'
    }

    It 'the row carries the cost once, and the seat joins one compliance package with it: <Name>' -ForEach @(
        @{ Name = 'complete log'; Tenant = @{}; Props = @{}; Confidence = 'Medium' }
        @{ Name = 'partly read log'; Tenant = @{ PbiActivityComplete = $false }; Props = @{}; Confidence = 'Review' }
        @{ Name = 'license change in the window'; Tenant = @{}; Props = @{ LastLicenseChange = [datetime]::UtcNow.AddDays(-2).ToString('yyyy-MM-dd') }; Confidence = 'Review' }
        @{ Name = 'both'; Tenant = @{ PbiActivityComplete = $false }; Props = @{ LastLicenseChange = [datetime]::UtcNow.AddDays(-2).ToString('yyyy-MM-dd') }; Confidence = 'Review' }
        @{ Name = 'an older license change'; Tenant = @{}; Props = @{ LastLicenseChange = [datetime]::UtcNow.AddDays(-90).ToString('yyyy-MM-dd') }; Confidence = 'Medium' }
    ) {
        $r = Invoke-Ar -Skus @('SPE_E3', 'POWER_BI_PRO') -Rows @((New-ArRow), (New-ArRow)) -Workspaces $script:arPpuMap -TenantOver $Tenant -Props $Props
        Assert-ArPriced $r.Review[0] -Confidence $Confidence
        [decimal](ConvertTo-StableDecimal $r.Row.'Estimated Compliance Cost (EUR)') | Should -Be $script:arAddonAnnual
        [decimal](ConvertTo-StableDecimal $r.Row.'Estimated Annual Savings (EUR)') | Should -Be 0
        "$($r.Row.'Remediation Ineligible Tags')" | Should -BeNullOrEmpty
        ($r.Actions -join '|') | Should -BeExactly $script:arAction
        @($r.Plan.ComplianceLane).Count | Should -Be 1
        [decimal]$r.Plan.ComplianceLane[0].ComplianceCostEUR | Should -Be $script:arAddonAnnual
        [decimal]$r.Plan.Totals.ComplianceCostEUR | Should -Be $script:arAddonAnnual
        [decimal]$r.Plan.Totals.SavingsEUR | Should -Be 0
        @($r.Plan.Unplanned).Count | Should -Be 0
    }
    It 'a withheld card joins no package and leaves no unplanned line, alone or beside a card that saves money' {
        $r = Invoke-Ar -Skus @('SPE_E3', 'POWER_BI_PRO') -Rows @((New-ArRow)) -Workspaces $script:arPpuMap -Later @((New-ArLaterClaim -Flagged @('POWER_BI_PRO')))
        Assert-ArWithheld $r.Review[0]
        "$($r.Row.'All Tags')" | Should -Match $script:arTag -Because 'non-vacuity: the card is on the row'
        @("$($r.Row.'Remediation Ineligible Tags')" -split ';' | ForEach-Object { $_.Trim() }) | Should -Contain $script:arTag
        $r.Actions.Count | Should -Be 0
        [decimal]$r.Plan.Totals.ComplianceCostEUR | Should -Be 0
        @($r.Plan.Unplanned | Where-Object { "$($_.Tag)" -match $script:arTag }).Count | Should -Be 0
        $saver = [Recommendation]::new(); $saver.Tag = 'VISIO_SEEDED'; $saver.Category = 'Visio Seeded'; $saver.Text = 'A saving.'; $saver.Savings = 60d; $saver.Tier = 2; $saver.Confidence = 'High'; $saver.Priority = 230
        foreach ($case in @(@{ Card = $r.Review[0]; Cost = 0d; Lane = 0 }, @{ Card = $script:arDirect.Review[0]; Cost = $script:arAddonAnnual; Lane = 1 })) {
            $recs = [Recommendation[]]@($saver, $case.Card)
            $row = Build-UserRow -Context $r.Seat.Ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs)
            $plan = Build-RemediationPlan -UserRows @(@($row) | ConvertTo-Csv | ConvertFrom-Csv) -ActionData $script:arActions -Config @{ HourlyRateEUR = [decimal]125 } -SkuData $script:pbSkuData
            [decimal]$plan.Totals.SavingsEUR | Should -Be 60
            [decimal]$plan.Totals.ComplianceCostEUR | Should -Be $case.Cost
            @($plan.ComplianceLane).Count | Should -Be $case.Lane
            @($plan.Unplanned).Count | Should -Be 0
        }
    }
    It 'beside a compliance finding that booked no cost, the cost files under this card (<Tag>)' -ForEach @(@{ Tag = 'FRONTLINE_COMPLIANCE' }, @{ Tag = 'UNATTENDED_HUMAN_USE' }, @{ Tag = 'CA_COMPLIANCE' }, @{ Tag = 'MDO_COMPLIANCE' }) {
        $gap = [Recommendation]::new(); $gap.Tag = $Tag; $gap.Category = 'Licensing Compliance Gap'; $gap.Text = 'A gap.'; $gap.Tier = 3; $gap.Confidence = 'High'; $gap.Priority = 82
        foreach ($case in @(@{ Recs = @($gap, $script:arDirect.Review[0]); Action = $script:arAction; Cost = $script:arAddonAnnual }, @{ Recs = @($gap); Action = $script:arActions.Actions[$Tag].Action; Cost = 0d })) {
            $recs = [Recommendation[]]@($case.Recs)
            $row = Build-UserRow -Context $script:arDirect.Seat.Ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs)
            $plan = Build-RemediationPlan -UserRows @(@($row) | ConvertTo-Csv | ConvertFrom-Csv) -ActionData $script:arActions -Config @{ HourlyRateEUR = [decimal]125 } -SkuData $script:pbSkuData
            @($plan.ComplianceLane | ForEach-Object { $_.Action }) -join '|' | Should -BeExactly $case.Action
            [decimal]$plan.Totals.ComplianceCostEUR | Should -Be $case.Cost
        }
        # Two real costs on one row: one package, the first finding's, with the whole amount once.
        $gap.ComplianceCost = 72d; $recs = [Recommendation[]]@($gap, $script:arDirect.Review[0])
        $row = Build-UserRow -Context $script:arDirect.Seat.Ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs)
        $plan = Build-RemediationPlan -UserRows @(@($row) | ConvertTo-Csv | ConvertFrom-Csv) -ActionData $script:arActions -Config @{ HourlyRateEUR = [decimal]125 } -SkuData $script:pbSkuData
        @($plan.ComplianceLane | ForEach-Object { $_.Action }) -join '|' | Should -BeExactly $script:arActions.Actions[$Tag].Action
        [decimal]$plan.Totals.ComplianceCostEUR | Should -Be (72 + $script:arAddonAnnual)
    }
    It 'beside a real duplicate removal of the standalone Power BI Pro, the row carries the saving and the cost once each, in two packages' {
        # No tag filter: every scenario in its real order. 070 reclaims the standalone, the suite keeps Power BI Pro.
        $r = Invoke-Ar -Skus @('SPE_E5', 'POWER_BI_PRO') -Rows @((New-ArRow)) -Workspaces $script:arPpuMap
        $all = [Recommendation[]]@($r.Seat.Recs)
        [decimal](@($all | Where-Object { $_.Tag -eq 'DUPLICATE' })[0].Savings) | Should -Be $script:pbProAnnual
        Assert-ArPriced $r.Review[0]
        $row = Build-UserRow -Context $r.Seat.Ctx -Recommendations $all -PrimaryCategory (Get-PrimaryCategory -Results $all)
        [decimal](ConvertTo-StableDecimal $row.'Estimated Annual Savings (EUR)') | Should -Be $script:pbProAnnual
        [decimal](ConvertTo-StableDecimal $row.'Estimated Compliance Cost (EUR)') | Should -Be $script:arAddonAnnual
        $plan = Build-RemediationPlan -UserRows @(@($row) | ConvertTo-Csv | ConvertFrom-Csv) -ActionData $script:arActions -Config @{ HourlyRateEUR = [decimal]125 } -SkuData $script:pbSkuData
        [decimal]$plan.Totals.SavingsEUR | Should -Be $script:pbProAnnual
        [decimal]$plan.Totals.ComplianceCostEUR | Should -Be $script:arAddonAnnual
        @($plan.ComplianceLane | ForEach-Object { $_.Action }) -join '|' | Should -BeExactly $script:arAction
        # 175 and 178 own the Premium Per User holder: neither ever sits beside this card.
        @($all | Where-Object { $_.Tag -in 'PBI_PPU_TO_ADDON', 'PBI_PPU_SHELFWARE', 'PBI_PPU_TO_PRO', 'PBI_PPU_UNRESOLVED', 'PBI_UNLICENSED_CONSUMER' }).Count | Should -Be 0
    }
    It 'the matched pair: Power BI Pro on is this card, Power BI Pro off is 177, each at the add-on price and the same confidence (log complete: <Complete>)' -ForEach @(
        @{ Complete = $true; Confidence = 'Medium' }, @{ Complete = $false; Confidence = 'Review' }
    ) {
        $on = Invoke-Ar -Skus @('SPE_E5') -Rows @((New-ArRow)) -Workspaces $script:arPpuMap -TenantOver @{ PbiActivityComplete = $Complete }
        $off = Invoke-Ar -Skus @('SPE_E5') -Off @{ SPE_E5 = @('BI_AZURE_P2') } -Rows @((New-ArRow)) -Workspaces $script:arPpuMap -TenantOver @{ PbiActivityComplete = $Complete }
        Assert-ArPriced $on.Review[0] -Confidence $Confidence
        $on.Gap.Count | Should -Be 0; $off.Review.Count | Should -Be 0; $off.Gap.Count | Should -Be 1
        $off.Gap[0].Confidence | Should -BeExactly $Confidence
        ([decimal]$on.Review[0].ComplianceCost + [decimal]$off.Gap[0].ComplianceCost) | Should -Be (2 * $script:arAddonAnnual)
    }

    Context 'the add-on estimate comes from the catalogue' {
        It 'follows the price list: a different add-on price books that price' {
            $r = Invoke-ArPriced -Prices @{ PBI_PREMIUM_PER_USER_ADDON = 9.00d } -Body { Invoke-Ar -Skus @('SPE_E5') -Rows @((New-ArRow)) -Workspaces $script:arPpuMap }
            Assert-ArPriced $r.Review[0] -Amount 108.00d
            [decimal](ConvertTo-StableDecimal $r.Row.'Estimated Compliance Cost (EUR)') | Should -Be 108
        }
        It 'no add-on price: the card says so, prints and books no amount, and stays ineligible -- the full license is no fallback' {
            $r = Invoke-ArPriced -Prices @{ PBI_PREMIUM_PER_USER_ADDON = $null } -Body { Invoke-Ar -Skus @('SPE_E3', 'POWER_BI_PRO') -Rows @((New-ArRow)) -Workspaces $script:arPpuMap }
            $r.Review.Count | Should -Be 1
            Assert-ArWithheld $r.Review[0] -Reason $script:arNoPrice
            $r.Actions.Count | Should -Be 0
            [decimal](ConvertTo-StableDecimal $r.Row.'Estimated Compliance Cost (EUR)') | Should -Be 0
        }
        It 'a card the final check never visits is safe: Review, both amounts 0, ineligible, no figure in the text' {
            $seat = $script:arDirect.Seat
            $prior = [System.Collections.Generic.Dictionary[string, System.Collections.Generic.List[Recommendation]]]::new([StringComparer]::OrdinalIgnoreCase)
            $born = @(& $script:arDef.Evaluate $seat.Ctx $prior $seat.Tenant | Where-Object { $null -ne $_ })
            $born.Count | Should -Be 1
            $in = $born[0].Metadata['PpuReview']
            $in.AnnualCost | Should -BeOfType [decimal]
            $in.AnnualCost | Should -Be $script:arAddonAnnual
            ($in.BaseSkus -join ';') | Should -BeExactly 'POWER_BI_PRO'
            $in.Complete | Should -BeTrue; $in.LicenseChanged | Should -BeFalse
            [void]$born[0].Metadata.Remove('PpuReview')
            Assert-ArWithheld $born[0]
        }
    }

    Context 'the final check books the cost only where a Power BI Pro base survives every assessment' {
        BeforeAll {
            function script:New-ArCard {
                param([string]$Tag, [decimal]$Savings = 0, [int]$Tier = 2, [hashtable]$Meta = @{})
                $r = [Recommendation]::new(); $r.Tag = $Tag; $r.Category = 'Test'; $r.Text = "text of $Tag"; $r.Savings = $Savings; $r.Tier = $Tier; $r.Confidence = 'High'
                foreach ($k in $Meta.Keys) { $r.Metadata[$k] = $Meta[$k] }
                return $r
            }
            function script:New-ArReviewCard {
                param([string[]]$Base = @('POWER_BI_PRO'))
                return (New-ArCard -Tag $script:arTag -Meta @{ RemediationIneligible = $true; CoveredPpuWorkspaceIds = [string[]]@('w1')
                        PpuReview = @{ AnnualCost = [decimal]$script:arAddonAnnual; BaseSkus = [string[]]$Base; Complete = $true; LicenseChanged = $false; Lead = 'The lead.' } })
            }
        }
        Context 'A19 final booked claims' -Tag A19Price {
            BeforeAll {
                function Get-WithheldReview([string[]]$Base = @('SPE_E5')) {
                    $card = New-ArReviewCard -Base $Base
                    $card.Text = $script:arNoFigure
                    $card.Confidence = 'Review'
                    return $card
                }
                function Get-ArSwap([string]$Source = 'SPE_E5', [string]$Target = 'SPE_E5_NOPSTNCONF', [string]$Producer = 'E5_VOICE') {
                    New-ArCard -Tag $Producer -Savings 10d -Meta @{
                        FlaggedSkus = [string[]]@($Source)
                        PpuBaseSwap = @{ Source = $Source; Target = $Target }
                    }
                }
            }

            It 'checks all owners in either order for <_>' -Tag A19Boundary -ForEach @(
                'source flagged','source removed','target flagged','target removed','two swaps','full removal',
                'unnamed 240','late unnamed','zero 240','neutral','held twin','held alone','independent base',
                'unrelated owner','independent veto','standalone duplicate','different live source'
            ) {
                $condition = $_
                foreach ($first in $true,$false) {
                    $swap = Get-ArSwap
                    $base = @('SPE_E5')
                    $other = New-ArCard -Tag DUPLICATE -Savings 10d -Meta @{ FlaggedSkus = @('SPE_E5') }
                    $price = $false
                    switch ($condition) {
                        'source flagged' { $other.Metadata.FlaggedSkus = @(" spe_$([char]0x200B)e5 ") }
                        'source removed' { $other.Metadata = @{ WholeStackRemovedSkus = @('SPE_E5') } }
                        'target flagged' { $other.Metadata.FlaggedSkus = @('spe_e5_nopstnconf') }
                        'target removed' { $other.Metadata = @{ WholeStackRemovedSkus = @('SPE_E5_NOPSTNCONF') } }
                        'two swaps' {
                            $base += 'ENTERPRISEPREMIUM'
                            $other = Get-ArSwap -Source 'ENTERPRISEPREMIUM' -Target 'ENTERPRISEPREMIUM_NOPSTNCONF' -Producer 'AUDIO_CONF_SHELFWARE'
                        }
                        'full removal' { $other = New-ArCard -Tag NO_ACTIVITY -Savings 500d -Meta @{ FlaggedSkus = @('VISIOCLIENT') } }
                        'unnamed 240' { $other = New-ArCard -Tag PBI_PRO_WASTE -Savings 145.20d }
                        'late unnamed' { $other = New-ArCard -Tag OTHER -Savings 5d }
                        'zero 240' { $other = New-ArCard -Tag PBI_PRO_WASTE; $price = $true }
                        'neutral' { $other = New-ArCard -Tag WINDOWS_WASTE -Savings 5d; $price = $true }
                        'held twin' {
                            # Retained proof and claim on a zeroed card must not compete with the paid swap.
                            $other = Get-ArSwap -Producer 'AUDIO_CONF_SHELFWARE'
                            $other.Savings = 0d
                            $price = $true
                        }
                        'held alone' { $swap.Savings = 0d; $swap.Metadata.Remove('FlaggedSkus'); $other.Savings = 0d; $price = $true }
                        'independent base' { $base += 'POWER_BI_PRO'; $swap.Metadata.Remove('PpuBaseSwap'); $price = $true }
                        'independent veto' { $base += 'POWER_BI_PRO'; $other = New-ArCard -Tag PBI_PRO_WASTE -Savings 1d }
                        'unrelated owner' { $other.Metadata.FlaggedSkus = @('VISIOCLIENT'); $price = $true }
                        'standalone duplicate' { $base += 'POWER_BI_PRO'; $other.Metadata.FlaggedSkus = @('POWER_BI_PRO'); $price = $true }
                        'different live source' { $base = @('MICROSOFT365_E5'); $other.Metadata.FlaggedSkus = $base }
                    }
                    $review = Get-WithheldReview -Base $base
                    $cards = if ($first) { @($swap,$review,$other) } else { @($other,$review,$swap) }
                    Complete-LoaPbiPpuAccessReview -Results $cards -SkuData $script:pbSkuData
                    if ($price) { Assert-ArPriced $review } else { Assert-ArWithheld $review }
                    $before = $review.Text
                    Complete-LoaPbiPpuAccessReview -Results @($review) -SkuData $script:pbSkuData
                    $review.Text | Should -BeExactly $before
                    $review.ComplianceCost | Should -Be $(if ($price) { 102d } else { 0d })
                }
            }

            It 'rejects unsafe swap evidence in either order for <_>' -Tag A19Boundary -ForEach @(
                'wrong source','different Pro suite','unknown target','HUB','stack','repeated flag','extra flag',
                'empty row','absent proof','wrong tag','blank target','missing catalogue','bad row','wrong shape'
            ) {
                $fault = $_
                foreach ($first in $true,$false) {
                    $swap = Get-ArSwap
                    $review = Get-WithheldReview
                    $data = $script:pbSkuData
                    switch ($fault) {
                        'wrong source' { $swap.Metadata.PpuBaseSwap.Source = 'MICROSOFT365_E5' }
                        'different Pro suite' { $swap.Metadata.PpuBaseSwap.Target = 'ENTERPRISEPREMIUM_NOPSTNCONF' }
                        'unknown target' { $swap.Metadata.PpuBaseSwap.Target = 'UNKNOWN' }
                        'HUB' {
                            $sku = 'O365_w/o_Teams_Bundle_M5_(500_seats_min)_HUB'
                            $target = 'Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing_(500_seats_min)_HUB'
                            $review = Get-WithheldReview -Base $sku
                            $swap = Get-ArSwap -Source $sku -Target $target
                            $data = @{ SuiteIncludes = @{ $target = @('POWER_BI_PRO') } }
                        }
                        'stack' { $swap.Metadata.WholeStackRemovedSkus = @('VISIOCLIENT') }
                        'repeated flag' { $swap.Metadata.FlaggedSkus += 'SPE_E5' }
                        'extra flag' { $swap.Metadata.FlaggedSkus += 'VISIOCLIENT' }
                        'empty row' { $data = @{ SuiteIncludes = @{ SPE_E5_NOPSTNCONF = @() } } }
                        'absent proof' { $swap.Metadata.Remove('PpuBaseSwap') }
                        'wrong tag' { $swap.Tag = 'DUPLICATE' }
                        'blank target' { $swap.Metadata.PpuBaseSwap.Target = ' ' }
                        'missing catalogue' { $data = $null }
                        'bad row' { $data = @{ SuiteIncludes = @{ SPE_E5_NOPSTNCONF = 'POWER_BI_PRO' } } }
                        'wrong shape' { $swap.Metadata.PpuBaseSwap = @('SPE_E5','SPE_E5_NOPSTNCONF') }
                        default { throw "Unknown fault $fault" }
                    }
                    $cards = if ($first) { @($review,$swap) } else { @($swap,$review) }
                    Complete-LoaPbiPpuAccessReview -Results $cards -SkuData $data
                    Assert-ArWithheld $review
                }
            }

            It 'matches normalized spellings without merging aliases' -Tag A19Boundary {
                $review = Get-WithheldReview
                $swap = Get-ArSwap
                $swap.Metadata.PpuBaseSwap.Source = " spe_$([char]0xFEFF)e5 "
                $swap.Metadata.PpuBaseSwap.Target = " spe_e5_$([char]0x200B)nopstnconf "
                Complete-LoaPbiPpuAccessReview -Results @($swap,$review) -SkuData $script:pbSkuData
                Assert-ArPriced $review
            }

            It 'accepts the exact <Source> pair in both maps on either producer' -ForEach @(
                @{ Source = 'SPE_E5'; Target = 'SPE_E5_NOPSTNCONF' }
                @{ Source = 'MICROSOFT365_E5'; Target = 'SPE_E5_NOPSTNCONF' }
                @{ Source = 'ENTERPRISEPREMIUM'; Target = 'ENTERPRISEPREMIUM_NOPSTNCONF' }
                @{ Source = 'Microsoft_365_E5_(no_Teams)'; Target = 'Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing' }
                @{ Source = 'O365_w/o_Teams_Bundle_M5'; Target = 'Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing' }
            ) {
                foreach ($producer in 'E5_VOICE','AUDIO_CONF_SHELFWARE') {
                    $def = $script:pbScenarios | Where-Object Tag -eq $producer
                    $map = $def.Evaluate.Ast.Find({
                        param($n)
                        $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
                            $n.Left.Extent.Text -in '$noVoiceMap','$noAudioMap'
                    }, $true)
                    $map.Right.Expression.SafeGetValue()[$Source] | Should -BeExactly $Target
                    $review = New-ArReviewCard -Base $Source
                    $swap = Get-ArSwap -Source $Source -Target $Target -Producer $producer
                    $swap.Metadata.Presentation = @{ Target = 'unrelated-display-value' }
                    $cards = @($review,$swap)
                    Complete-LoaPbiPpuAccessReview -Results $cards -SkuData $script:pbSkuData
                    Assert-ArPriced $review
                    $review.Metadata.CoveredPpuWorkspaceIds | Should -Be @('w1')
                    $text = $review.Text
                    Complete-LoaPbiPpuAccessReview -Results $cards -SkuData $script:pbSkuData
                    Assert-ArPriced $review
                    $review.Text | Should -BeExactly $text
                }
            }

            It 'requires the target row itself even when the general predicate can fall back to Pro' {
                $data = Copy-PbValue $script:pbSkuData
                $target = 'SPE_E5_NOPSTNCONF'
                $data.SuiteIncludes.Remove($target)
                $data.PlanCapabilityAliases[$target] = 'SPE_E5'
                Test-SkuGrantsPowerBiPro -Sku $target -SkuData $data | Should -BeExactly 'Yes'
                foreach ($present in $false,$true,$false) {
                    if ($present) { $data.SuiteIncludes[$target] = $script:pbRows[$target] }
                    else { $data.SuiteIncludes.Remove($target) }
                    $review = Get-WithheldReview
                    Complete-LoaPbiPpuAccessReview -Results @($review,(Get-ArSwap)) -SkuData $data
                    if ($present) { Assert-ArPriced $review } else { Assert-ArWithheld $review }
                }
            }

            It 'withholds after <_> when the original base is claimed' -ForEach @(
                'hold','cleared claim','no catalogue','empty catalogue','wrong capability','presentation only','malformed pair','conflicting claim'
            ) {
                $review = Get-WithheldReview
                $swap = Get-ArSwap
                $cards = @($review,$swap)
                $args174 = @{ SkuData = $script:pbSkuData }
                switch ($_) {
                    'hold' {
                        $swap.Savings = 0d
                        $cards += New-ArCard -Tag DUPLICATE -Savings 10d -Meta @{ FlaggedSkus = @('SPE_E5') }
                    }
                    'cleared claim' { $swap.Metadata.Remove('FlaggedSkus') }
                    'no catalogue' { $args174 = @{} }
                    'empty catalogue' { $args174.SkuData = @{} }
                    'wrong capability' { $args174.SkuData = @{ SuiteIncludes = @{ SPE_E5_NOPSTNCONF = @('EXCHANGEENTERPRISE') } } }
                    'presentation only' {
                        $swap.Metadata.Presentation = $swap.Metadata.PpuBaseSwap
                        $swap.Metadata.Remove('PpuBaseSwap')
                    }
                    'malformed pair' { $swap.Metadata.PpuBaseSwap.Source = @('SPE_E5') }
                    'conflicting claim' { $cards += New-ArCard -Tag DUPLICATE -Savings 10d -Meta @{ FlaggedSkus = @('SPE_E5') } }
                }
                Complete-LoaPbiPpuAccessReview -Results $cards @args174
                Assert-ArWithheld $review
            }
        }

        It '<Name> -> <Expect>' -ForEach @(
            @{ Name = 'no other assessment'; Base = @('POWER_BI_PRO'); Other = $null; First = $false; Expect = 'PRICED' }
            @{ Name = 'an EARLIER booked removal of the only base'; Base = @('POWER_BI_PRO'); Other = @{ Tag = 'DUPLICATE'; Savings = 145.20d; Meta = @{ FlaggedSkus = @('POWER_BI_PRO') } }; First = $true; Expect = 'PLAIN' }
            @{ Name = 'a LATER booked removal of the only base'; Base = @('POWER_BI_PRO'); Other = @{ Tag = 'PBI_PRO_WASTE'; Savings = 145.20d; Meta = @{ FlaggedSkus = @('POWER_BI_PRO') } }; First = $false; Expect = 'PLAIN' }
            @{ Name = 'a booked removal of one base while another Power BI Pro entitlement stays'; Base = @('POWER_BI_PRO', 'SPE_E5'); Other = @{ Tag = 'DUPLICATE'; Savings = 145.20d; Meta = @{ FlaggedSkus = @('POWER_BI_PRO') } }; First = $true; Expect = 'PRICED' }
            @{ Name = 'a booked removal of the suite while the standalone stays'; Base = @('POWER_BI_PRO', 'SPE_E5'); Other = @{ Tag = 'E5_DOWNGRADE'; Savings = 300d; Meta = @{ FlaggedSkus = @('SPE_E5') } }; First = $false; Expect = 'PRICED' }
            @{ Name = 'booked removals of every base'; Base = @('POWER_BI_PRO', 'SPE_E5'); Other = @{ Tag = 'E5_DOWNGRADE'; Savings = 300d; Meta = @{ FlaggedSkus = @('SPE_E5', 'POWER_BI_PRO') } }; First = $false; Expect = 'PLAIN' }
            @{ Name = 'a HELD removal of the only base (EUR 0)'; Base = @('POWER_BI_PRO'); Other = @{ Tag = 'DUPLICATE'; Savings = 0d; Meta = @{ FlaggedSkus = @('POWER_BI_PRO'); HoldBlocked = $true } }; First = $false; Expect = 'PRICED' }
            @{ Name = 'a whole-stack removal that names the base'; Base = @('SPE_E5'); Other = @{ Tag = 'SOME_STACK'; Savings = 500d; Meta = @{ WholeStackRemovedSkus = @('SPE_E5') } }; First = $false; Expect = 'PLAIN' }
            @{ Name = 'a booked whole-account assessment that names no licence'; Base = @('POWER_BI_PRO'); Other = @{ Tag = 'SOME_TIER1'; Savings = 500d; Tier = 1; Meta = @{} }; First = $false; Expect = 'PLAIN' }
            @{ Name = 'a booked move to another licence that names none it gives up'; Base = @('SPE_E5'); Other = @{ Tag = 'SOME_SWAP'; Savings = 200d; Meta = @{ RightSizeTargetSku = 'SPE_E3' } }; First = $false; Expect = 'PLAIN' }
            @{ Name = 'a booked full removal of the account that names other licences'; Base = @('POWER_BI_PRO'); Other = @{ Tag = 'NO_ACTIVITY'; Savings = 500d; Meta = @{ FlaggedSkus = @('VISIOCLIENT') } }; First = $true; Expect = 'PLAIN' }
            @{ Name = 'a booked removal of an unrelated licence'; Base = @('POWER_BI_PRO'); Other = @{ Tag = 'VISIO_SEEDED'; Savings = 150d; Meta = @{ FlaggedSkus = @('VISIOCLIENT') } }; First = $false; Expect = 'PRICED' }
            @{ Name = 'a booked Tier 2 card that names no licence, so its effect on the base is unknown'; Base = @('POWER_BI_PRO'); Other = @{ Tag = 'SOME_NOTE'; Savings = 10d; Meta = @{} }; First = $false; Expect = 'PLAIN' }
            @{ Name = 'an unnamed removal of the standalone Power BI Pro'; Base = @('POWER_BI_PRO'); Other = @{ Tag = 'PBI_PRO_WASTE'; Savings = 145.20d; Meta = @{} }; First = $false; Expect = 'PLAIN' }
            @{ Name = 'an unnamed whole-suite conversion'; Base = @('SPE_E5'); Other = @{ Tag = 'SHARED_MAILBOX'; Savings = 300d; Meta = @{} }; First = $true; Expect = 'PLAIN' }
            @{ Name = 'a card that flags another license and removes the base with the whole stack'; Base = @('POWER_BI_PRO'); Other = @{ Tag = 'SHARED_MAILBOX'; Savings = 300d; Meta = @{ FlaggedSkus = @('SPE_E3'); WholeStackRemovedSkus = @('SPE_E3', 'POWER_BI_PRO') } }; First = $true; Expect = 'PLAIN' }
            @{ Name = 'an unnamed Windows card'; Base = @('POWER_BI_PRO'); Other = @{ Tag = 'WINDOWS_WASTE'; Savings = 50d; Meta = @{} }; First = $false; Expect = 'PRICED' }
            @{ Name = 'an unnamed F3 to F1 move'; Base = @('POWER_BI_PRO'); Other = @{ Tag = 'F3_TO_F1'; Savings = 60d; Meta = @{} }; First = $false; Expect = 'PRICED' }
            @{ Name = 'a zero-width space in the claimed name'; Base = @('POWER_BI_PRO'); Other = @{ Tag = 'DUPLICATE'; Savings = 145.20d; Meta = @{ FlaggedSkus = @("POWER_BI_PRO$([char]0x200B)") } }; First = $true; Expect = 'PLAIN' }
        ) {
            $review = New-ArReviewCard -Base $Base
            $cards = [System.Collections.Generic.List[Recommendation]]::new()
            # NOT named $other: PowerShell variables are case-insensitive, and that would overwrite the case data.
            $claim = $null
            if ($null -ne $Other) {
                $tier = if ($Other.ContainsKey('Tier')) { [int]$Other.Tier } else { 2 }
                $claim = New-ArCard -Tag $Other.Tag -Savings $Other.Savings -Tier $tier -Meta $Other.Meta
            }
            if ($claim -and $First) { $cards.Add($claim) }
            $cards.Add($review)
            if ($claim -and -not $First) { $cards.Add($claim) }
            $cards.Count | Should -Be $(if ($null -ne $Other) { 2 } else { 1 }) -Because 'non-vacuity: the other assessment is in the list'
            Complete-LoaPbiPpuAccessReview -Results $cards
            if ($Expect -eq 'PRICED') { Assert-ArPriced $review }
            else {
                $review.Text | Should -BeExactly "text of $($script:arTag)"
                [decimal]$review.ComplianceCost | Should -Be 0
                [int]$review.Tier | Should -Be 2
                $review.Metadata['RemediationIneligible'] | Should -BeTrue
            }
            $review.Metadata.ContainsKey('PpuReview') | Should -BeFalse
            ($review.Metadata['CoveredPpuWorkspaceIds'] -join ';') | Should -BeExactly 'w1' -Because 'the covered evidence stays on the card'
            [decimal]$review.Savings | Should -Be 0
            if ($claim) {
                $claim.Text | Should -BeExactly "text of $($Other.Tag)"
                [decimal]$claim.Savings | Should -Be $Other.Savings
                $claim.Metadata.Count | Should -Be $Other.Meta.Count
            }
        }
        It 'the producer of each neutral tag books an amount that no license carrying Power BI Pro decides, and names none' {
            # Each producing scenario alone, on a seat that also holds Power BI Pro, at today's prices and with every
            # license that carries Power BI Pro at three times its price: a card that took one away would move.
            $list = [string[]](& (Get-Module Helpers) { $script:LoaPbiBaseNeutralTags })
            $cloudPc = @('SPE_E3', 'CPC_E_2C_8GB_128GB'); $hours = { param($H) @{ LkpCloudPcUsageHours = @{ $script:pbUpn = $H } } }
            $cases = @(
                @{ Tag = 'VISIO_SEEDED'; File = '220-VisioSeeded.ps1'; Skus = @('SPE_E3', 'VISIOONLINE_PLAN1') }
                @{ Tag = 'CPC_DORMANT'; File = '150-CloudPcUtilization.ps1'; Skus = $cloudPc; Traits = @('active', 'cpcIdle'); Tenant = (& $hours 0) }
                @{ Tag = 'CPC_NEVER_SIGNED_IN'; File = '150-CloudPcUtilization.ps1'; Skus = $cloudPc; Traits = @('active', 'cpcIdle'); Tenant = (& $hours 0); Props = @{ CpcNeverSignedIn = $true } }
                @{ Tag = 'CPC_LOW_USAGE'; File = '150-CloudPcUtilization.ps1'; Skus = $cloudPc; Traits = @('active', 'cpcIdle'); Tenant = (& $hours 5) }
                @{ Tag = 'INTUNE_DEVICE_STALE'; File = '226-IntuneDeviceStale.ps1'; Skus = @('SPE_E3', 'INTUNE_A_D'); Tenant = @{ ManagedDevicesLoaded = $true }; Props = @{ ManagedDeviceCount = 1; ManagedDeviceStaleCount = 1 } }
                @{ Tag = 'INTUNE_DEVICE_NEVER_SYNCED'; File = '226-IntuneDeviceStale.ps1'; Skus = @('SPE_E3', 'INTUNE_A_D'); Tenant = @{ ManagedDevicesLoaded = $true }; Props = @{ ManagedDeviceCount = 1; ManagedDeviceNeverSyncedCount = 1 } }
                @{ Tag = 'WINDOWS_WASTE'; File = '215-WindowsLicenseWaste.ps1'; Skus = @('ENTERPRISEPACK', 'WIN10_PRO_ENT_SUB'); Tenant = @{ Lookups = @{ Activations = @{ $script:pbUpn = @([pscustomobject]@{ Windows = '0'; Mac = '1'; iOS = '0'; Android = '0' }) } } } }
                @{ Tag = 'ENTRA_BUNDLE'; File = '232-EntraSuiteOverlap.ps1'; Skus = @('SPE_E3', 'AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE') }
                @{ Tag = 'DEFENDER_REVIEW'; File = '140-SecurityGap.ps1'; Skus = @('SPE_E3', 'MDATP_XPLAT', 'THREAT_INTELLIGENCE', 'ATA', 'ADALLOM_STANDALONE') }
                @{ Tag = 'F3_TO_F1'; File = '265-F3ToF1Downgrade.ps1'; Skus = @('DESKLESSPACK'); Traits = @('f1Fit') }
                @{ Tag = 'BIZ_PREMIUM_WASTE'; File = '260-BizPremiumSecurityWaste.ps1'; Skus = @('SPB') }
                @{ Tag = 'BIZ_PURVIEW_WASTE'; File = '260-BizPremiumSecurityWaste.ps1'; Skus = @('SPB', 'M365_PURVIEW_SUITE_BUSINESS'); Tenant = @{ ComplianceData = @{ Loaded = $true; HasAnyPurviewConfig = $false } } }
            )
            ((@($cases.Tag) | Sort-Object) -join ';') | Should -BeExactly ((@($list) | Sort-Object) -join ';') -Because 'a tag joins the list with a seat that proves it'
            # No other scenario file writes one of these tags.
            $writers = @{}
            foreach ($file in Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot '..' 'scenarios') -Filter '*.ps1') {
                $errs = $null
                $ast = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$null, [ref]$errs)
                @($errs).Count | Should -Be 0
                $sources = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -match '\.Tag$' }, $true) | ForEach-Object { $_.Right })
                $sources += @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.HashtableAst] }, $true) | ForEach-Object { $_.KeyValuePairs } | Where-Object { $_.Item1.Extent.Text -eq 'Tag' } | ForEach-Object { $_.Item2 })
                foreach ($text in @($sources | ForEach-Object { $_.FindAll({ param($n) $n -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true) } | ForEach-Object { $_.Value })) {
                    if ($list -contains $text) { $writers["$text|$($file.Name)"] = $true }
                }
            }
            ((@($writers.Keys) | Sort-Object) -join ';') | Should -BeExactly ((@($cases | ForEach-Object { "$($_.Tag)|$($_.File)" }) | Sort-Object) -join ';')
            $carriers = [string[]]@(@('POWER_BI_PRO', 'PBI_PREMIUM_PER_USER') + @($script:pbRows.Keys | Where-Object { @($script:pbRows[$_]) -contains 'POWER_BI_PRO' }) | Sort-Object -Unique)
            $carriers | Should -Contain 'SPE_E5'; $carriers | Should -Contain 'ENTERPRISEPREMIUM'
            $raised = @{}; foreach ($sku in $carriers) { if ($script:pbSkuData.MonthlyPrices.ContainsKey($sku)) { $raised[$sku] = [decimal]$script:pbSkuData.MonthlyPrices[$sku] * 3 } }
            foreach ($sku in 'POWER_BI_PRO', 'SPE_E5') { $raised.ContainsKey($sku) | Should -BeTrue -Because "$sku has a price to raise" }
            $saved = $script:pbScenarios
            try {
                foreach ($case in $cases) {
                    $script:pbScenarios = @(& (Join-Path $PSScriptRoot '..' 'scenarios' $case.File))
                    foreach ($beside in @(@('POWER_BI_PRO'), @('SPE_E5'))) {
                        $seatArgs = @{ Skus = [string[]]@($case.Skus + $beside); Traits = $(if ($case.Traits) { $case.Traits } else { @('active') }) }
                        if ($case.Tenant) { $seatArgs.TenantOver = $case.Tenant }
                        if ($case.Props) { $seatArgs.Props = $case.Props }
                        $why = "$($case.Tag) beside $($beside[0])"
                        $now = @(Get-PbTag (Invoke-PbSeat @seatArgs) $case.Tag | Where-Object { $_.Savings -gt 0 })
                        $now.Count | Should -Be 1 -Because "non-vacuity: $why books"
                        $then = @(Invoke-ArPriced -Prices $raised -Body { Get-PbTag (Invoke-PbSeat @seatArgs) $case.Tag | Where-Object { $_.Savings -gt 0 } })
                        ((@($then | ForEach-Object { [decimal]$_.Savings }) | Sort-Object) -join ';') | Should -BeExactly ((@($now | ForEach-Object { [decimal]$_.Savings }) | Sort-Object) -join ';') -Because $why
                        foreach ($card in $now) { @(@($card.Metadata['FlaggedSkus']) + @($card.Metadata['WholeStackRemovedSkus']) | Where-Object { $_ -and $carriers -contains $_ }).Count | Should -Be 0 -Because $why }
                    }
                }
            } finally { $script:pbScenarios = $saved }
        }
        It 'a booked card with a neutral tag that names no license keeps the cost' {
            $list = & (Get-Module Helpers) { $script:LoaPbiBaseNeutralTags }
            $list | Should -Not -Contain 'PBI_PRO_WASTE'
            $list.Count | Should -Be 12
            foreach ($tag in $list) {
                $review = New-ArReviewCard
                Complete-LoaPbiPpuAccessReview -Results ([System.Collections.Generic.List[Recommendation]]@($review, (New-ArCard -Tag $tag -Savings 10d)))
                [decimal]$review.ComplianceCost | Should -Be $script:arAddonAnnual -Because $tag
            }
        }
        It 'missing or unreadable inputs withhold, and a second call changes nothing' {
            foreach ($bad in @(@{ AnnualCost = 0d }, @{ BaseSkus = [string[]]@() }, @{ BaseSkus = [string[]]@('') })) {
                $review = New-ArReviewCard; foreach ($k in $bad.Keys) { $review.Metadata['PpuReview'][$k] = $bad[$k] }
                Complete-LoaPbiPpuAccessReview -Results ([System.Collections.Generic.List[Recommendation]]@($review))
                [decimal]$review.ComplianceCost | Should -Be 0; $review.Metadata['RemediationIneligible'] | Should -BeTrue
            }
            foreach ($gone in 'Complete', 'LicenseChanged') {
                $review = New-ArReviewCard; $review.Metadata['PpuReview'].Remove($gone)
                Complete-LoaPbiPpuAccessReview -Results ([System.Collections.Generic.List[Recommendation]]@($review))
                $review.Confidence | Should -BeExactly 'Review' -Because "an absent $gone is unknown"
            }
            $review = New-ArReviewCard; $cards = [System.Collections.Generic.List[Recommendation]]@($review)
            Complete-LoaPbiPpuAccessReview -Results $cards; $text = $review.Text
            Complete-LoaPbiPpuAccessReview -Results $cards
            $review.Text | Should -BeExactly $text; Assert-ArPriced $review
        }
        It 'leaves every card alone when the account has no review, and tolerates nothing at all' {
            $a = New-ArCard -Tag 'DUPLICATE' -Savings 145.20d -Meta @{ FlaggedSkus = @('POWER_BI_PRO') }
            { Complete-LoaPbiPpuAccessReview -Results ([System.Collections.Generic.List[Recommendation]]@($a)) } | Should -Not -Throw
            $a.Text | Should -BeExactly 'text of DUPLICATE'
            { Complete-LoaPbiPpuAccessReview -Results $null } | Should -Not -Throw
            { Complete-LoaPbiPpuAccessReview -Results ([System.Collections.Generic.List[Recommendation]]::new()) } | Should -Not -Throw
        }
        It 'through the engine -- an EARLIER claim on the standalone leaves the suite Power BI Pro, so the figure stays' {
            $r = Invoke-Ar -Skus @('SPE_E5', 'POWER_BI_PRO') -Rows @((New-ArRow)) -Workspaces $script:arPpuMap
            $dup = @($r.Seat.Recs | Where-Object { $_.Savings -gt 0 -and @($_.Metadata['FlaggedSkus']) -contains 'POWER_BI_PRO' })
            $dup.Count | Should -BeGreaterThan 0 -Because 'non-vacuity: an assessment books the removal of the standalone'
            [int]$dup[0].Priority | Should -BeLessThan 174
            $r.Review.Count | Should -Be 1
            Assert-ArPriced $r.Review[0]
        }
        It 'through the engine -- a LATER claim on the only base withdraws the figure and keeps the review' {
            $r = Invoke-Ar -Skus @('SPE_E3', 'POWER_BI_PRO') -Rows @((New-ArRow)) -Workspaces $script:arPpuMap -Later @((New-ArLaterClaim -Flagged @('POWER_BI_PRO')))
            @(Get-PbTag $r.Seat 'ZZ_LATER_CLAIM').Count | Should -Be 1 -Because 'non-vacuity: the later claim ran'
            $r.Review.Count | Should -Be 1
            Assert-ArWithheld $r.Review[0]
            $r.Review[0].Text | Should -Match ([regex]::Escape('Consider checking whether continued access is needed and what entitlement covers it.'))
        }
        It 'through the engine -- a LATER claim on the standalone leaves the suite Power BI Pro, and a later HELD claim leaves everything' {
            $r = Invoke-Ar -Skus @('SPE_E5', 'POWER_BI_PRO') -Rows @((New-ArRow)) -Workspaces $script:arPpuMap -Without @('DUPLICATE', 'PBI_PRO_WASTE') -Later @((New-ArLaterClaim -Flagged @('POWER_BI_PRO')))
            Assert-ArPriced $r.Review[0]
            $held = Invoke-Ar -Skus @('SPE_E3', 'POWER_BI_PRO') -Rows @((New-ArRow)) -Workspaces $script:arPpuMap -Later @((New-ArLaterClaim -Flagged @('POWER_BI_PRO') -Savings 0d))
            Assert-ArPriced $held.Review[0]
        }
    }

    Context 'event certainty: only a confirmed event is evidence' {
        It 'an unreadable IsSuccess (<Name>) raises no review and 176 keeps its Premium Per User blocker' -ForEach @(
            @{ Name = 'null'; Value = $null }
            @{ Name = 'an empty string'; Value = '' }
            @{ Name = 'whitespace'; Value = '   ' }
            @{ Name = 'the ResultStatus word Succeeded'; Value = 'Succeeded' }
            @{ Name = 'the number 2'; Value = 2 }
            @{ Name = 'an object'; Value = @{ Status = 'ok' } }
            @{ Name = 'the word yes'; Value = 'yes' }
        ) {
            $r = Invoke-Ar -Skus @('SPE_E3', 'POWER_BI_PRO') -Rows @((New-ArRow -IsSuccess $Value), (New-ArRow -IsSuccess $Value)) -Workspaces $script:arPpuMap
            [int]$r.Seat.Tenant.PbiActivityProfile[$script:pbUpn].UncertainEventCount | Should -Be 2 -Because 'non-vacuity: the events are counted'
            $r.Review.Count | Should -Be 0
            $r.Blocked.Count | Should -Be 1
            "$($r.Blocked[0].Metadata['PbiBlockerCode'])" | Should -Be 'Ppu'
            $r.Free.Count | Should -Be 0
        }
        It 'explicit success (<Name>) and an absent IsSuccess both confirm' -ForEach @(
            @{ Name = 'boolean true'; Value = $true }
            @{ Name = 'the string True'; Value = 'True' }
            @{ Name = 'the number 1'; Value = 1 }
        ) {
            (Invoke-Ar -Skus @('SPE_E5') -Rows @((New-ArRow -IsSuccess $Value)) -Workspaces $script:arPpuMap).Review.Count | Should -Be 1
            (Invoke-Ar -Skus @('SPE_E5') -Rows @((New-ArRow)) -Workspaces $script:arPpuMap).Review.Count | Should -Be 1
        }
        It 'a failed view is no evidence, and one confirmed view beside unreadable ones is' {
            (Invoke-Ar -Skus @('SPE_E5') -Rows @((New-ArRow -IsSuccess $false)) -Workspaces $script:arPpuMap).Review.Count | Should -Be 0
            (Invoke-Ar -Skus @('SPE_E5') -Rows @((New-ArRow -IsSuccess ''), (New-ArRow -IsSuccess $true)) -Workspaces $script:arPpuMap).Review.Count | Should -Be 1
        }
        It 'a workspace that is ordinary, on F64, unresolved or missing from the inventory is no evidence: <Name>' -ForEach @(
            @{ Name = 'ordinary'; Kind = 'Shared' }
            @{ Name = 'F64'; Kind = 'F64' }
            @{ Name = 'unresolved capacity'; Kind = 'Unresolved' }
            @{ Name = 'not in the inventory'; Kind = '' }
        ) {
            $map = if ($Kind) { @{ $script:arWsPpu = (New-ArWs $Kind) } } else { @{} }
            (Invoke-Ar -Skus @('SPE_E3', 'POWER_BI_PRO') -Rows @((New-ArRow)) -Workspaces $map).Review.Count | Should -Be 0
        }
        It 'a confirmed author event in a Premium Per User workspace is direct evidence too' {
            $r = Invoke-Ar -Skus @('SPE_E5') -Rows @((New-ArRow -Activity 'CreateReport')) -Workspaces $script:arPpuMap
            "$($r.Seat.Tenant.PbiActivityProfile[$script:pbUpn].Role)" | Should -Be 'Author' -Because 'non-vacuity'
            $r.Review.Count | Should -Be 1
        }
        It 'an author who worked in several workspaces keeps each of them as evidence (Premium Per User row first: <First>)' -ForEach @(@{ First = $true }, @{ First = $false }) {
            $second = '00000000-0000-4000-8000-0000000000a9'
            $ws = @{ $script:arWsPpu = (New-ArWs Ppu); $script:arWsOrd = (New-ArWs Shared -Name 'Contoso Finance'); $second = (New-ArWs Ppu -Name 'Contoso Lab') }
            $rows = @((New-ArRow -Activity 'CreateReport'), (New-ArRow -Activity 'CreateReport' -WorkspaceId $script:arWsOrd))
            if (-not $First) { [array]::Reverse($rows) }
            $r = Invoke-Ar -Skus @('SPE_E5') -Rows $rows -Workspaces $ws
            $entry = $r.Seat.Tenant.PbiActivityProfile[$script:pbUpn]
            @($entry.AuthorWorkspaceIds).Count | Should -Be 2 -Because 'non-vacuity: two author workspaces'
            @($entry.ViewerWorkspaceIds).Count | Should -Be 0 -Because 'non-vacuity: no view carries the evidence'
            $r.Review.Count | Should -Be 1
            Assert-ArPriced $r.Review[0]
            ($r.Review[0].Metadata['CoveredPpuWorkspaceIds'] -join ';') | Should -BeExactly $script:arWsPpu
            $both = ConvertTo-PbiUserProfile -Rows @($rows + (New-ArRow -Activity 'CreateReport' -WorkspaceId $second))
            $ev = Get-PbiPpuAccessEvidence -UserProfile $both[$script:pbUpn] -WorkspaceMap $ws -DatasetMap @{}
            ((@($ev.DirectWorkspaceIds) | Sort-Object) -join ';') | Should -BeExactly "$($script:arWsPpu);$second"
            $ev.DirectWorkspaceCount | Should -Be 2
        }
    }

    Context 'the data model behind a report (the A/B fixture)' {
        BeforeAll {
            # Report workspace W on F64. Model A in an ordinary workspace, model B in a Premium Per User workspace.
            $script:arAbWs = @{ $script:arWsF64 = (New-ArWs F64 -Name 'Contoso Reports'); $script:arWsOrd = (New-ArWs Shared -Name 'Contoso Finance'); $script:arWsPpu = (New-ArWs Ppu -Name 'Contoso Models') }
            $script:arAbDs = @{ $script:arDsA = $script:arWsOrd; $script:arDsB = $script:arWsPpu }
            function script:Invoke-ArAb {
                param([object]$StatusB, [switch]$Reverse, [hashtable]$Datasets = $script:arAbDs, [hashtable]$Workspaces = $script:arAbWs, [string]$ModelB = $script:arDsB)
                $a = New-ArRow -WorkspaceId $script:arWsF64 -DatasetId $script:arDsA -IsSuccess $true
                $b = New-ArRow -WorkspaceId $script:arWsF64 -DatasetId $ModelB -IsSuccess $StatusB
                $rows = if ($Reverse) { @($b, $a) } else { @($a, $b) }
                return (Invoke-Ar -Skus @('SPE_E3', 'POWER_BI_PRO') -Rows $rows -Workspaces $Workspaces -Datasets $Datasets)
            }
        }
        It 'event B unreadable: no review, and 176 keeps Power BI Pro behind its model blocker (order <Order>)' -ForEach @(
            @{ Order = 'A then B'; Reverse = $false }
            @{ Order = 'B then A'; Reverse = $true }
        ) {
            $r = Invoke-ArAb -StatusB '' -Reverse:$Reverse
            $entry = $r.Seat.Tenant.PbiActivityProfile[$script:pbUpn]
            @($entry.ViewedDatasetIds) | Should -Contain $script:arDsB -Because 'non-vacuity: the model is on the profile'
            @($entry.ConfirmedViewedDatasetIds) | Should -Not -Contain $script:arDsB
            @($entry.ConfirmedViewedDatasetIds) | Should -Contain $script:arDsA
            @($entry.ConfirmedWorkspaceIds) | Should -Contain $script:arWsF64 -Because 'the trap: event A confirms the report workspace'
            $r.Review.Count | Should -Be 0
            $r.Free.Count | Should -Be 0
            $r.Blocked.Count | Should -Be 1 -Because '176 keeps its retention safeguard'
        }
        It 'event B confirmed: exactly one review, worded for the data model, and 176 keeps its other model blocker (order <Order>)' -ForEach @(
            @{ Order = 'A then B'; Reverse = $false }
            @{ Order = 'B then A'; Reverse = $true }
        ) {
            $r = Invoke-ArAb -StatusB $true -Reverse:$Reverse
            $r.Review.Count | Should -Be 1
            $r.Review[0].Text | Should -Match ([regex]::Escape('The activity log records a report view whose underlying data model is currently in a Premium Per User workspace: Contoso Models.'))
            $r.Review[0].Text | Should -Not -Match 'records Power BI use in'
            Assert-ArPriced $r.Review[0]
            $r.Free.Count | Should -Be 0
            # Model A sits outside qualifying capacity: that blocker is not the review's, so 176 still reports it.
            $r.Blocked.Count | Should -Be 1
            "$($r.Blocked[0].Metadata['PbiBlockerCode'])" | Should -Not -BeIn @('Ppu', 'DatasetPpu', 'PpuCovered')
        }
        It 'nothing else in the way: the review stands alone, and 176 offers neither Free nor a second Premium Per User notice' {
            $r = Invoke-Ar -Skus @('SPE_E3', 'POWER_BI_PRO') -Rows @((New-ArRow -WorkspaceId $script:arWsF64 -DatasetId $script:arDsB -IsSuccess $true)) -Workspaces $script:arAbWs -Datasets $script:arAbDs
            $r.Review.Count | Should -Be 1
            $r.Blocked.Count | Should -Be 0
            $r.Free.Count | Should -Be 0 -Because 'Fabric (Free) does not open a Premium Per User data model'
            # CONTROL: without the review, 176 reports the model itself.
            $w = Invoke-Ar -Skus @('SPE_E3', 'POWER_BI_PRO') -Rows @((New-ArRow -WorkspaceId $script:arWsF64 -DatasetId $script:arDsB -IsSuccess $true)) -Workspaces $script:arAbWs -Datasets $script:arAbDs -Without @($script:arTag)
            $w.Blocked.Count | Should -Be 1
            "$($w.Blocked[0].Metadata['PbiBlockerCode'])" | Should -Be 'DatasetPpu'
        }
        It 'no model evidence without a positive resolution: <Name>' -ForEach @(
            @{ Name = 'the row names no model'; ModelB = ''; Datasets = $null; Kind = 'Ppu' }
            @{ Name = 'the model is not in the map'; ModelB = '00000000-0000-4000-8000-0000000000d2'; Datasets = @{}; Kind = 'Ppu' }
            @{ Name = 'the map names no workspace for it'; ModelB = '00000000-0000-4000-8000-0000000000d2'; Datasets = @{ '00000000-0000-4000-8000-0000000000d2' = '' }; Kind = 'Ppu' }
            @{ Name = 'the host workspace is unresolved'; ModelB = '00000000-0000-4000-8000-0000000000d2'; Datasets = $null; Kind = 'Unresolved' }
            @{ Name = 'the host workspace is ordinary'; ModelB = '00000000-0000-4000-8000-0000000000d2'; Datasets = $null; Kind = 'Shared' }
        ) {
            $ws = @{ $script:arWsF64 = (New-ArWs F64 -Name 'Contoso Reports'); $script:arWsOrd = (New-ArWs Shared -Name 'Contoso Finance'); $script:arWsPpu = (New-ArWs $Kind -Name 'Contoso Models') }
            $ds = if ($null -eq $Datasets) { $script:arAbDs } else { $Datasets }
            (Invoke-ArAb -StatusB $true -ModelB $ModelB -Datasets $ds -Workspaces $ws).Review.Count | Should -Be 0
        }
        It 'an older profile without the confirmed-model key gives no model evidence, and repeated views give one review' {
            $entry = @{ Role = 'Viewer'; ViewerWorkspaceIds = @($script:arWsF64); AuthorWorkspaceIds = @(); ConfirmedWorkspaceIds = @($script:arWsF64); ViewedDatasetIds = @($script:arDsB) }
            (Get-PbiPpuAccessEvidence -UserProfile $entry -WorkspaceMap $script:arAbWs -DatasetMap $script:arAbDs).HasEvidence | Should -BeFalse
            $entry['ConfirmedViewedDatasetIds'] = @($script:arDsB)
            (Get-PbiPpuAccessEvidence -UserProfile $entry -WorkspaceMap $script:arAbWs -DatasetMap $script:arAbDs).HasModel | Should -BeTrue -Because 'CONTROL: the key is what carries it'
            $rows = @(1..4 | ForEach-Object { New-ArRow -WorkspaceId $script:arWsF64 -DatasetId $script:arDsB -IsSuccess $true })
            (Invoke-Ar -Skus @('SPE_E5') -Rows $rows -Workspaces $script:arAbWs -Datasets $script:arAbDs).Review.Count | Should -Be 1
        }
        It 'direct and model evidence together still give one review, naming both' {
            $rows = @((New-ArRow -WorkspaceId $script:arWsPpu -DatasetId $script:arDsB -IsSuccess $true), (New-ArRow -WorkspaceId $script:arWsF64 -DatasetId $script:arDsB -IsSuccess $true))
            $r = Invoke-Ar -Skus @('SPE_E5') -Rows $rows -Workspaces $script:arAbWs -Datasets $script:arAbDs
            $r.Review.Count | Should -Be 1
            $r.Review[0].Text | Should -Match ([regex]::Escape('The activity log records Power BI use in a workspace that currently requires Premium Per User: Contoso Models.'))
            $r.Review[0].Text | Should -Match ([regex]::Escape('It also records a report view whose underlying data model is currently in a Premium Per User workspace: Contoso Models.'))
            ($r.Review[0].Metadata['CoveredPpuWorkspaceIds'] -join ';') | Should -BeExactly $script:arWsPpu
        }
    }

    Context 'the entitlement decides who is reviewed' {
        It 'no review for <Name>' -ForEach @(
            @{ Name = 'no Power BI Pro at all (177 has the seat)'; Skus = @('SPE_E3'); Off = @{}; Gap = 1 }
            @{ Name = 'the only bundled Power BI Pro switched off (177 has the seat)'; Skus = @('SPE_E5'); Off = @{ SPE_E5 = @('BI_AZURE_P2') }; Gap = 1 }
            @{ Name = 'a full Premium Per User licence'; Skus = @('SPE_E3', 'PBI_PREMIUM_PER_USER'); Off = @{}; Gap = 0 }
            @{ Name = 'the other Premium Per User spelling'; Skus = @('SPE_E3', 'POWER_BI_PREMIUM_PER_USER'); Off = @{}; Gap = 0 }
            @{ Name = 'the add-on on a Power BI Pro base'; Skus = @('SPE_E5', 'PBI_PREMIUM_PER_USER_ADDON'); Off = @{}; Gap = 0 }
            @{ Name = 'the add-on with no base'; Skus = @('SPE_E3', 'PBI_PREMIUM_PER_USER_ADDON'); Off = @{}; Gap = 0 }
            @{ Name = 'the trial partnumber beside Power BI Pro'; Skus = @('SPE_E3', 'POWER_BI_PRO', 'POWER_BI_INDIVIDUAL_USER'); Off = @{}; Gap = 0 }
            @{ Name = 'two Power BI Pro bundles with a plan switched off'; Skus = @('SPE_E5', 'ENTERPRISEPREMIUM'); Off = @{ SPE_E5 = @('BI_AZURE_P2') }; Gap = 0 }
        ) {
            $r = Invoke-Ar -Skus $Skus -Off $Off -Rows @((New-ArRow)) -Workspaces $script:arPpuMap
            $r.Review.Count | Should -Be 0
            $r.Gap.Count | Should -Be $Gap
        }
        It 'the base state reads <Skus> as <State>' -ForEach @(
            @{ Skus = @('SPE_E3', 'POWER_BI_PRO'); Plans = @(); State = 'LivePro'; Base = 'POWER_BI_PRO' }
            @{ Skus = @('SPE_E5', 'POWER_BI_PRO'); Plans = @(); State = 'LivePro'; Base = 'POWER_BI_PRO;SPE_E5' }
            @{ Skus = @('SPE_E5'); Plans = @('BI_AZURE_P2'); State = 'PlanOff'; Base = '' }
            @{ Skus = @('SPE_E5', 'POWER_BI_PRO'); Plans = @('POWER_BI_PRO'); State = 'Ambiguous'; Base = '' }
            @{ Skus = @('SPE_E3'); Plans = @(); State = 'None'; Base = '' }
            @{ Skus = @('SPE_E3', 'CONTOSO_UNLISTED_PAID_SKU'); Plans = @(); State = 'Unknown'; Base = '' }
            @{ Skus = @('POWER_BI_PRO', 'PBI_PREMIUM_PER_USER_ADDON'); Plans = @(); State = 'Ppu'; Base = '' }
            @{ Skus = @('PBI_PREMIUM_PER_USER_ADDON'); Plans = @(); State = 'Unknown'; Base = '' }
            @{ Skus = @('POWER_BI_PRO', 'POWER_BI_INDIVIDUAL_USER'); Plans = @(); State = 'Trial'; Base = '' }
        ) {
            $set = [System.Collections.Generic.HashSet[string]]::new([string[]]@($Plans), [StringComparer]::OrdinalIgnoreCase)
            $s = Get-LoaPbiProBaseState -SkuList $Skus -SkuData $script:pbSkuData -DisabledPlans $set
            $s.State | Should -BeExactly $State
            ($s.BaseSkus -join ';') | Should -BeExactly $Base
        }
        It 'no review for an account that is <Name>' -ForEach @(
            @{ Name = 'a guest'; Props = @{ IsGuest = $true } }
            @{ Name = 'disabled'; Props = @{ IsAccountEnabled = $false } }
            @{ Name = 'a room or equipment mailbox'; Props = @{ IsRoomOrEquipment = $true } }
            @{ Name = 'a phone resource'; Props = @{ IsPhoneResource = $true } }
            @{ Name = 'a shared mailbox'; Props = @{ IsSharedMailbox = $true } }
        ) {
            $seat = $script:arDirect.Seat
            $prior = [System.Collections.Generic.Dictionary[string, System.Collections.Generic.List[Recommendation]]]::new([StringComparer]::OrdinalIgnoreCase)
            @(& $script:arDef.Evaluate $seat.Ctx $prior $seat.Tenant | Where-Object { $null -ne $_ }).Count | Should -Be 1 -Because 'CONTROL: the seat as it is gets the review'
            $saved = @{}
            foreach ($k in $Props.Keys) { $saved[$k] = $seat.Ctx.$k; $seat.Ctx.$k = $Props[$k] }
            try { @(& $script:arDef.Evaluate $seat.Ctx $prior $seat.Tenant | Where-Object { $null -ne $_ }).Count | Should -Be 0 }
            finally { foreach ($k in $saved.Keys) { $seat.Ctx.$k = $saved[$k] } }
        }
        It 'no review where a whole-account removal is already booked, and one where that removal is held at EUR 0' {
            $seat = $script:arDirect.Seat
            foreach ($case in @(@{ Savings = [decimal]$seat.Ctx.AnnualCost; Want = 0 }, @{ Savings = 0d; Want = 1 })) {
                $claim = [Recommendation]::new(); $claim.Tag = 'DORMANT'; $claim.Tier = 1; $claim.Savings = $case.Savings
                $prior = [System.Collections.Generic.Dictionary[string, System.Collections.Generic.List[Recommendation]]]::new([StringComparer]::OrdinalIgnoreCase)
                $prior['DORMANT'] = [System.Collections.Generic.List[Recommendation]]::new(); $prior['DORMANT'].Add($claim)
                @(& $script:arDef.Evaluate $seat.Ctx $prior $seat.Tenant | Where-Object { $null -ne $_ }).Count | Should -Be $case.Want
            }
        }
    }

    Context 'timing, completeness and capacity are stated, never assumed' {
        It 'a licence change inside the window separates the current assignment from the event date' {
            $r = Invoke-Ar -Skus @('SPE_E5') -Rows @((New-ArRow)) -Workspaces $script:arPpuMap -Props @{ LastLicenseChange = [datetime]::UtcNow.AddDays(-2).ToString('yyyy-MM-dd') }
            $r.Review[0].Text | Should -Match ([regex]::Escape('This account currently has Power BI Pro and no Premium Per User license, and its licenses changed during the period.'))
            $r.Review[0].Text | Should -Not -Match ([regex]::Escape('This account has Power BI Pro and no Premium Per User license.'))
            $old = Invoke-Ar -Skus @('SPE_E5') -Rows @((New-ArRow)) -Workspaces $script:arPpuMap -Props @{ LastLicenseChange = [datetime]::UtcNow.AddDays(-90).ToString('yyyy-MM-dd') }
            $old.Review[0].Text | Should -Match ([regex]::Escape('This account has Power BI Pro and no Premium Per User license.'))
        }
        It 'a partly read log is disclosed, and the cost stays at Review' {
            $partial = 'The activity log was only partly read; the events above are real, the count may be low.'
            $r = Invoke-Ar -Skus @('SPE_E5') -Rows @((New-ArRow)) -Workspaces $script:arPpuMap -TenantOver @{ PbiActivityComplete = $false }
            $r.Review.Count | Should -Be 1
            $r.Review[0].Text | Should -Match ([regex]::Escape($partial))
            Assert-ArPriced $r.Review[0] -Confidence 'Review'
            $script:arDirect.Review[0].Text | Should -Not -Match ([regex]::Escape($partial))
        }
        It 'qualifying capacity elsewhere in the tenant keeps the review and names the move only as a conditional alternative' {
            $alt = 'Alternatively, moving that content together with its data model to F64+ or Premium capacity removes the per-user requirement; such a move has its own cost and refresh steps.'
            $ws = @{ $script:arWsPpu = (New-ArWs Ppu); $script:arWsF64 = (New-ArWs F64 -Name 'Contoso Reports') }
            $r = Invoke-Ar -Skus @('SPE_E5') -Rows @((New-ArRow)) -Workspaces $ws
            $r.Seat.Tenant.HasQualifyingPbiCapacity | Should -BeTrue -Because 'non-vacuity'
            $r.Review.Count | Should -Be 1
            $r.Review[0].Text | Should -Match ([regex]::Escape($alt))
            Assert-ArPriced $r.Review[0]
            $script:arDirect.Review[0].Text | Should -Not -Match 'Alternatively'
        }
        It 'names at most three workspaces and counts the rest' {
            $ws = @{}; $rows = @()
            foreach ($i in 1..5) { $id = "00000000-0000-4000-8000-00000000009$i"; $ws[$id] = (New-ArWs Ppu -Name "Contoso W$i"); $rows += (New-ArRow -WorkspaceId $id) }
            $r = Invoke-Ar -Skus @('SPE_E5') -Rows $rows -Workspaces $ws
            $r.Review[0].Text | Should -Match ([regex]::Escape('Power BI use in 5 workspaces that currently require Premium Per User: Contoso W1, Contoso W2, Contoso W3 and 2 more.'))
        }
    }

    Context '176 stands down only on the content the review covers' {
        BeforeAll {
            # The orchestrator's own count, lifted off its source: one user's cards in, 0 or 1 out.
            $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot '..' 'Invoke-M365LOA.ps1'), [ref]$null, [ref]$null)
            $node = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.IfStatementAst] -and $n.Clauses[0].Item1.Extent.Text -eq '$_pbiCapacityCandidates -ge 0' -and $n.Extent.Text -match 'PbiBlockerCode' }, $true))
            $node.Count | Should -Be 1
            $script:arCount = [scriptblock]::Create("param(`$recommendations) `$_pbiCapacityCandidates = 0`n$($node[0].Extent.Text)`n`$_pbiCapacityCandidates")
            function script:Test-ArCapacityCandidate { param($Recs) return [int](& $script:arCount $Recs) }
        }
        It 'another blocker beside the Premium Per User content keeps 176 on it, with no Fabric (Free) offer and no figure: <Name>' -ForEach @(
            @{ Name = 'an ordinary workspace, Premium Per User first'; Model = $false; Reverse = $false; Code = 'NotOnCapacity' }
            @{ Name = 'an ordinary workspace first'; Model = $false; Reverse = $true; Code = 'NotOnCapacity' }
            @{ Name = 'a report in an ordinary workspace on a Premium Per User model'; Model = $true; Reverse = $false; Code = 'NotOnCapacity' }
        ) {
            $ws = @{ $script:arWsPpu = (New-ArWs Ppu); $script:arWsOrd = (New-ArWs Shared -Name 'Contoso Finance') }
            $rows = if ($Model) { @((New-ArRow -WorkspaceId $script:arWsOrd -DatasetId $script:arDsB)) } else { @((New-ArRow), (New-ArRow -WorkspaceId $script:arWsOrd)) }
            if ($Reverse) { [array]::Reverse($rows) }
            $ds = if ($Model) { @{ $script:arDsB = $script:arWsPpu } } else { @{} }
            $r = Invoke-Ar -Skus @('SPE_E3', 'POWER_BI_PRO') -Rows $rows -Workspaces $ws -Datasets $ds
            Assert-ArPriced $r.Review[0]
            $r.Free.Count | Should -Be 0
            $r.Blocked.Count | Should -Be 1
            $c = $r.Blocked[0]
            "$($c.Metadata['PbiBlockerCode'])" | Should -Be $Code
            $c.Metadata['PbiPpuCovered'] | Should -BeTrue
            $c.Text | Should -Match 'Contoso Finance'
            $c.Text | Should -Match ([regex]::Escape('This account also uses Premium Per User content, which is assessed separately. Fabric (Free) would not cover that content.'))
            $c.Text | Should -Not -Match 'would free|could move|would settle|F64'
            [decimal]$c.Savings | Should -Be 0
            Test-ArCapacityCandidate $r.Seat.Recs | Should -Be 0 -Because 'moving the ordinary content frees no seat'
            # The plan: that package offers Fabric (Free), which would not cover this account, so only the access review takes it.
            $c.Metadata['RemediationIneligible'] | Should -BeTrue
            $r.Row.'Remediation Ineligible Tags' | Should -BeExactly 'PBI_VIEWER_BLOCKED'
            ($r.Actions -join '|') | Should -BeExactly $script:arAction
            # CONTROL: the ordinary content alone keeps the offer, its figure and its place in the count.
            $alone = Invoke-Ar -Skus @('SPE_E3', 'POWER_BI_PRO') -Rows @((New-ArRow -WorkspaceId $script:arWsOrd)) -Workspaces $ws
            $alone.Review.Count | Should -Be 0
            $alone.Blocked[0].Text | Should -Match 'would free about'
            $alone.Blocked[0].Metadata['PbiPpuCovered'] | Should -BeFalse
            $alone.Blocked[0].Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
            ($alone.Actions -join '|') | Should -BeExactly 'Not Free-eligible until content is on F64+/P'
            Test-ArCapacityCandidate $alone.Seat.Recs | Should -Be 1
        }
        It 'a second Premium Per User workspace reached only through unreadable events stays 176 business' {
            $other = '00000000-0000-4000-8000-0000000000a9'
            $ws = @{ $script:arWsPpu = (New-ArWs Ppu); $other = (New-ArWs Ppu -Name 'Contoso Lab') }
            $rows = @((New-ArRow -IsSuccess $true), (New-ArRow -WorkspaceId $other -IsSuccess ''))
            $r = Invoke-Ar -Skus @('SPE_E3', 'POWER_BI_PRO') -Rows $rows -Workspaces $ws
            $r.Review.Count | Should -Be 1
            ($r.Review[0].Metadata['CoveredPpuWorkspaceIds'] -join ';') | Should -BeExactly $script:arWsPpu
            $r.Blocked.Count | Should -Be 1
            "$($r.Blocked[0].Metadata['PbiBlockerCode'])" | Should -Be 'Ppu'
            $r.Blocked[0].Text | Should -Match 'Contoso Lab'
        }
        It 'the resolver: covered workspaces never qualify, never count as unblocked, and an empty list changes nothing' {
            $entry = $script:arDirect.Seat.Tenant.PbiActivityProfile[$script:pbUpn]
            $plain = Resolve-PbiViewerEligibility -UserProfile $entry -WorkspaceMap $script:arPpuMap -DatasetMap @{}
            $plain.BlockerCode | Should -Be 'Ppu'
            $cov = Resolve-PbiViewerEligibility -UserProfile $entry -WorkspaceMap $script:arPpuMap -DatasetMap @{} -CoveredPpuWorkspaceIds @($script:arWsPpu)
            $cov.BlockerCode | Should -Be 'PpuCovered'
            $cov.CanUseFree | Should -BeFalse
            $cov.SemanticModelConfirmed | Should -BeFalse
            $cov.CoveredPpuWorkspaceCount | Should -Be 1
            $cov.BlockedWorkspaceCount | Should -Be $plain.BlockedWorkspaceCount
            $cov.QualifyingWorkspaceCount | Should -Be 0
            foreach ($none in @($null, @(), @(''), @('00000000-0000-4000-8000-0000000000ff'))) {
                $same = Resolve-PbiViewerEligibility -UserProfile $entry -WorkspaceMap $script:arPpuMap -DatasetMap @{} -CoveredPpuWorkspaceIds $none
                $same.BlockerCode | Should -Be 'Ppu'
                $same.Blocker | Should -BeExactly $plain.Blocker
                $same.CoveredPpuWorkspaceCount | Should -Be 0
            }
        }
    }

    Context 'the other Power BI cards in the real order' {
        It '177 keeps its figures, reads Medium and carries the caveat on confirmed Premium Per User content only' {
            $caveat = 'The workspace requirement reflects its current configuration. A trial or a change in licensing or workspace configuration may explain the recorded activity.'
            $covers = 'The estimate covers continued access to the Premium Per User content. Estimated compliance cost:'
            $ppu = Invoke-Ar -Skus @('SPE_E5') -Off @{ SPE_E5 = @('BI_AZURE_P2') } -Rows @((New-ArRow)) -Workspaces $script:arPpuMap
            $ppu.Gap.Count | Should -Be 1
            [decimal]$ppu.Gap[0].ComplianceCost | Should -Be $script:arAddonAnnual
            $ppu.Gap[0].Confidence | Should -Be 'Medium'
            $ppu.Gap[0].Text | Should -Match ([regex]::Escape($covers))
            $ppu.Gap[0].Text | Should -Match ([regex]::Escape($caveat))
            $e3 = Invoke-Ar -Skus @('SPE_E3') -Rows @((New-ArRow)) -Workspaces $script:arPpuMap
            [decimal]$e3.Gap[0].ComplianceCost | Should -Be ([math]::Round(([decimal](Get-SkuMonthlyPrice 'POWER_BI_PRO') + [decimal](Get-SkuMonthlyPrice 'PBI_PREMIUM_PER_USER_ADDON')) * 12, 2))
            $e3.Gap[0].Text | Should -Match ([regex]::Escape($caveat))
            $e3.Gap[0].Confidence | Should -Be 'Medium'
            $ord = Invoke-Ar -Skus @('SPE_E3') -Rows @((New-ArRow)) -Workspaces @{ $script:arWsPpu = (New-ArWs Shared) }
            [decimal]$ord.Gap[0].ComplianceCost | Should -Be $script:pbProAnnual
            $ord.Gap[0].Text | Should -Not -Match ([regex]::Escape($caveat))
            $ord.Gap[0].Text | Should -Not -Match 'covers continued access'
            $ord.Gap[0].Confidence | Should -Be 'High' -Because 'only a cost on Premium Per User content is lowered'
            $free = Invoke-Ar -Skus @('SPE_E5') -Off @{ SPE_E5 = @('BI_AZURE_P2') } -Rows @((New-ArRow)) -Workspaces @{ $script:arWsPpu = (New-ArWs Shared) }
            [decimal]$free.Gap[0].ComplianceCost | Should -Be 0
            $free.Gap[0].Confidence | Should -Be 'High' -Because 'switching the plan back on costs nothing'
            $unsure = Invoke-Ar -Skus @('SPE_E3') -Rows @((New-ArRow -IsSuccess '')) -Workspaces $script:arPpuMap
            $unsure.Gap[0].Text | Should -Not -Match ([regex]::Escape($caveat)) -Because 'that card already says the requirement is not confirmed'
        }
        It 'the seat with the review carries no other Power BI activity card, and a Premium Per User holder is untouched' {
            @($script:arDirect.Seat.Recs | Where-Object { $_.Tag -like 'PBI_*' } | ForEach-Object { $_.Tag }) -join ';' | Should -BeExactly $script:arTag
            $holder = Invoke-Ar -Skus @('SPE_E3', 'PBI_PREMIUM_PER_USER') -Rows @((New-ArRow)) -Workspaces $script:arPpuMap
            @($holder.Seat.Recs | Where-Object { $_.Tag -in @($script:arTag, 'PBI_UNLICENSED_CONSUMER', 'PBI_VIEWER_BLOCKED') }).Count | Should -Be 0
        }
        It 'the card sits in the deferred priority group: it never takes the primary category from a co-fired finding, and keeps it alone' {
            $r = Invoke-Ar -Skus @('SPE_E5') -Rows @((New-ArRow)) -Workspaces $script:arPpuMap
            [int]$r.Review[0].Priority | Should -Be 9999
            [int]$script:arDef.Priority | Should -Be 174 -Because 'the scenario still runs ahead of 176'
            Get-PrimaryCategory -Results ([Recommendation[]]@($r.Review[0])) | Should -Be 'Power BI PPU Access Review'
            $all = [Recommendation[]]@($r.Seat.Recs)
            $peers = [Recommendation[]]@($all | Where-Object { $_.Tag -ne $script:arTag })
            @($peers | Where-Object { $_.Priority -gt 174 -and $_.Priority -lt 9999 }).Count | Should -BeGreaterThan 0 -Because 'non-vacuity: a peer the card would outrank at 174 is on the seat'
            Get-PrimaryCategory -Results $all | Should -Be (Get-PrimaryCategory -Results $peers)
            Get-PrimaryCategory -Results $all | Should -Not -Be 'Power BI PPU Access Review'
        }
        It 'an account with no Power BI events, or with no activity data, gets no review' {
            (Invoke-Ar -Skus @('SPE_E5') -Rows @() -Workspaces $script:arPpuMap).Review.Count | Should -Be 0
            $seat = Invoke-PbSeat -Skus @('SPE_E5')
            @(Get-PbTag $seat $script:arTag).Count | Should -Be 0
        }
    }

    Context 'A19 full report rows' -Tag A19Report {
        BeforeAll {
            Import-Module "$PSScriptRoot/../modules/AssessmentText.psm1" -DisableNameChecking
            Import-Module "$PSScriptRoot/../modules/TagDisplay.psm1" -DisableNameChecking
            Import-Module "$PSScriptRoot/../modules/SummaryEngine.psm1" -DisableNameChecking

            function Get-ArReportRow([bool]$Reviewed, [switch]$ZeroPeer) {
                foreach ($case in 'Voice','Existing','Withheld','Audio') {
                    $params = @{
                        Skus = @('SPE_E5')
                        Rows = @((New-ArRow), (New-ArRow))
                        Workspaces = $script:arPpuMap
                        TenantOver = @{ IncludeAssessmentText = $Reviewed }
                    }
                    if ($case -ne 'Existing') {
                        $tenant = Get-SwapTenant ([int]($case -eq 'Audio')) $Reviewed
                        $tenant._TenantData += 'PbiActivityData'
                        $params.TenantOver = $tenant
                    }
                    if ($case -eq 'Withheld') {
                        # Forced 240 control. Production 070 would otherwise claim standalone Pro.
                        $params.Skus += 'POWER_BI_PRO'
                        $params.Without = @('DUPLICATE')
                    }
                    $x = Invoke-Ar @params
                    if ($x.Review.Count -ne 1) { throw "Missing or duplicate 174 on $case" }
                    $ctx = $x.Seat.Ctx
                    $ctx.LicenseFriendly = (@($ctx.SkuList | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join '; ')
                    $cards = [Recommendation[]]@($x.Seat.Recs)
                    if ($case -eq 'Audio' -or ($ZeroPeer -and $case -eq 'Voice')) {
                        # Controlled second finding. Use the same priority and route as card 110.
                        $gap = [Recommendation]::new()
                        $gap.Tag = 'CA_COMPLIANCE'
                        $gap.Category = 'Compliance Gap'
                        $gap.Tier = 3
                        $gap.Confidence = 'High'
                        $gap.Priority = 110
                        $gap.Text = 'Consider whether the existing license covers Conditional Access.'
                        if ($case -eq 'Audio') { $gap.ComplianceCost = 72d }
                        $cards = [Recommendation[]]@($gap) + $cards
                    }
                    $row = Build-UserRow -Context $ctx -Recommendations $cards -PrimaryCategory (Get-PrimaryCategory -Results $cards)
                    if ($Reviewed) {
                        $evidence = New-LoaPresentationEvidence -Inventory @{} -Tenant $x.Seat.Tenant
                        $status = Add-LoaAssessmentPresentation -Context $ctx -Recommendations $cards -Evidence $evidence -Row $row -ReportPeriod D90
                        if ($status -ne 'Reviewed') { throw "Unexpected presentation on $case" }
                    }
                    $row.'User Principal Name' = "$case-$script:pbUpn"
                    $row.'Display Name' = $case
                    $row
                }
            }
        }

        It 'reconciles all four rows with the two summaries and both remediation lanes in <_> mode' -ForEach 'Reviewed','Legacy' {
            $reviewed = $_ -eq 'Reviewed'
            $rows = @(Get-ArReportRow -Reviewed $reviewed)
            $rows.Count | Should -Be 4
            $path = Export-LicenseOptimizationCsv -Rows $rows -OutputFolder $TestDrive -Timestamp $_
            $csv = @(Import-Csv -LiteralPath $path)
            $csv.Count | Should -Be 4
            $sum = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{} 6>$null
            $txt = Get-Content -Raw (Export-OptimizationSummaryText -UserRows $rows -SummaryRows $sum -OutputFolder $TestDrive -Timestamp $_ 6>$null)
            $plan = Build-RemediationPlan -UserRows $csv -ActionData $script:arActions -Config @{ HourlyRateEUR = 125d } -SkuData $script:pbSkuData -IncludePresentation:$reviewed
            $costs = @{ Voice = 102d; Existing = 102d; Withheld = 0d; Audio = 174d }
            $savings = @{ Voice = 77.28d; Existing = 0d; Withheld = 222.48d; Audio = 77.28d }
            foreach ($r in $csv) {
                $name = $r.'Display Name'
                $r.'All Tags' -split '; ' | Should -Contain $script:arTag
                (ConvertTo-StableDecimal $r.'Estimated Annual Savings (EUR)') | Should -Be $savings[$name]
                (ConvertTo-StableDecimal $r.'Estimated Compliance Cost (EUR)') | Should -Be $costs[$name]
                ($r.'Remediation Ineligible Tags' -split '; ' -contains $script:arTag) | Should -Be ($name -eq 'Withheld')
                ([regex]::Matches($r.Assessment, [regex]::Escape('assumes Power BI Pro is retained. ' + (Get-ArEstimate 102d)))).Count | Should -Be ([int]($name -ne 'Withheld'))
            }
            ($sum | Where-Object Category -match 'access to confirm, cost estimated').Users | Should -Be 3
            ($sum | Where-Object Category -match 'access to confirm, no cost stated').Users | Should -Be 1
            ($sum | Where-Object Category -like 'Licensing Compliance Gap (Total)*').Users | Should -Be 3
            $txt | Should -Match 'Licensing check flags\s+: 3 total'
            $txt | Should -Match 'Power BI PPU access\s+: 3 <-'
            $txt | Should -Match 'Power BI PPU access, no cost : 1 <-'
            $plan.Totals.SavingsEUR | Should -Be 377.04d
            $plan.Totals.ComplianceCostEUR | Should -Be 378d
            @($plan.Unplanned).Count | Should -Be 0
            $plan.ComplianceLane.Count | Should -Be 2
            $ppu = $plan.ComplianceLane | Where-Object Action -eq $script:arAction
            $ppu.UserCount | Should -Be 2
            $ppu.ComplianceCostEUR | Should -Be 204d
            $other = $plan.ComplianceLane | Where-Object Action -eq $script:arActions.Actions.CA_COMPLIANCE.Action
            $other.UserCount | Should -Be 1
            $other.ComplianceCostEUR | Should -Be 174d
        }

        It 'assigns the full restored estimate to 174 beside an earlier zero charge in <_> mode' -ForEach 'Reviewed','Legacy' {
            $reviewed = $_ -eq 'Reviewed'
            $row = Get-ArReportRow -Reviewed $reviewed -ZeroPeer | Where-Object 'Display Name' -eq Voice
            $row.'All Tags' | Should -Match 'CA_COMPLIANCE.*PBI_PPU_ACCESS_REVIEW'
            $csv = @($row | ConvertTo-Csv | ConvertFrom-Csv)
            $plan = Build-RemediationPlan -UserRows $csv -ActionData $script:arActions -Config @{ HourlyRateEUR = 125d } -SkuData $script:pbSkuData -IncludePresentation:$reviewed
            $plan.ComplianceLane.Count | Should -Be 1
            $plan.ComplianceLane[0].Action | Should -BeExactly $script:arAction
            $plan.ComplianceLane[0].ComplianceCostEUR | Should -Be 102d
        }
    }

    Context 'surfaces' {
        BeforeAll {
            Import-Module "$PSScriptRoot\..\modules\SummaryEngine.psm1" -Force -DisableNameChecking
            Import-Module "$PSScriptRoot\..\modules\TagDisplay.psm1" -Force -DisableNameChecking
            # Four accounts: a cost, a withheld cost, both this card and another costed gap, and 176's blocker beside the review.
            function script:Copy-ArRow { param([string]$Upn, [Recommendation[]]$Recs)
                $row = Build-UserRow -Context $script:arDirect.Seat.Ctx -Recommendations $Recs -PrimaryCategory (Get-PrimaryCategory -Results $Recs)
                $row.'User Principal Name' = $Upn; return $row }
            $withheld = (Invoke-Ar -Skus @('SPE_E3', 'POWER_BI_PRO') -Rows @((New-ArRow)) -Workspaces $script:arPpuMap -Later @((New-ArLaterClaim -Flagged @('POWER_BI_PRO')))).Review[0]
            $ca = [Recommendation]::new(); $ca.Tag = 'CA_COMPLIANCE'; $ca.Category = 'Compliance Gap'; $ca.Text = 'A gap.'; $ca.ComplianceCost = 72d; $ca.Tier = 3; $ca.Confidence = 'High'; $ca.Priority = 110
            $blk = [Recommendation]::new(); $blk.Tag = 'PBI_VIEWER_BLOCKED'; $blk.Category = 'Power BI Activity Review'; $blk.Text = 'Blocked.'; $blk.Tier = 2; $blk.Confidence = 'Review'; $blk.Priority = 176
            $script:arRows = @(
                (Copy-ArRow 'a@contoso.com' @($script:arDirect.Review[0])), (Copy-ArRow 'b@contoso.com' @($withheld))
                (Copy-ArRow 'c@contoso.com' @($ca, $script:arDirect.Review[0])), (Copy-ArRow 'd@contoso.com' @($blk, $script:arDirect.Review[0])), (Copy-ArRow 'e@contoso.com' @($blk)))
            $script:arSum = Build-ExecutiveSummary -UserRows $script:arRows -SkuInventoryData @{} 6>$null
            $script:arTxt = Get-Content -Raw (Export-OptimizationSummaryText -UserRows $script:arRows -SummaryRows $script:arSum -OutputFolder $TestDrive -Timestamp 'ARPPU01' 6>$null)
            function script:Get-ArSum { param([string]$Pattern) return @($script:arSum | Where-Object { $_.Category -match $Pattern }) }
        }
        It 'the tag has a label, the review colour, the compliance route and its category' {
            $td = Get-Content -Raw (Join-Path $PSScriptRoot '..' 'modules' 'TagDisplay.psm1')
            $td | Should -Match "'PBI_PPU_ACCESS_REVIEW' = 'Power BI PPU Access Review'"
            $td | Should -Match "'PBI_PPU_ACCESS_REVIEW'='gold'"
            $td | Should -Match "'PBI_PPU_ACCESS_REVIEW'='compliance'"
            $td | Should -Not -Match "'PBI_PPU_ACCESS_REVIEW'='info'"
            $td | Should -Match "'PBI_PPU_ACCESS_REVIEW'\s+= @\('Power BI PPU Access Review'\)"
            $script:arActions.Actions[$script:arTag].Lane | Should -Be 'Compliance'
        }
        It 'the summary counts an account with a cost once in the compliance total, and never a withheld one' {
            (Get-ArSum '^Licensing Compliance Gap \(Total\)')[0].Users | Should -Be 3 -Because 'a, c and d; c has two costs and counts once; b is withheld'
            (Get-ArSum 'access to confirm, cost estimated')[0].Users | Should -Be 3
            (Get-ArSum 'access to confirm, no cost stated')[0].Users | Should -Be 1
            $script:arTxt | Should -Match 'Licensing check flags\s+: 3 total'
            $script:arTxt | Should -Match 'Power BI PPU access\s+: 3 <-'
            $script:arTxt | Should -Match 'Power BI PPU access, no cost : 1 <-'
            [decimal]($script:arRows | ForEach-Object { [decimal](ConvertTo-StableDecimal $_.'Estimated Compliance Cost (EUR)') } | Measure-Object -Sum).Sum | Should -Be (3 * $script:arAddonAnnual + 72)
        }
        It 'the summary offers Fabric (Free) for no account that uses Premium Per User content' {
            (Get-ArSum '^Power BI viewers whose content is not confirmed')[0].Users | Should -Be 1 -Because 'e alone; d also uses Premium Per User content'
            (Get-ArSum '^Power BI Viewer not Free-eligible')[0].Users | Should -Be 2 -Because 'the finding itself is on d and e'
        }
        It 'a run without the card writes neither row' {
            $sum = Build-ExecutiveSummary -UserRows @($script:arRows[4]) -SkuInventoryData @{} 6>$null
            @($sum | Where-Object { $_.Category -match 'access to confirm' }).Count | Should -Be 0
            Get-Content -Raw (Export-OptimizationSummaryText -UserRows @($script:arRows[4]) -SummaryRows $sum -OutputFolder $TestDrive -Timestamp 'ARPPU02' 6>$null) | Should -Not -Match 'Power BI PPU access'
        }
        It 'the assessment text asks for the check, and names a missing cost instead of leaving it out' {
            Import-Module "$PSScriptRoot\..\modules\AssessmentText.psm1" -Force -DisableNameChecking
            $row = [pscustomobject]@{ Assessment = $script:arDirect.Review[0].Text; 'All Tags' = $script:arTag }
            $say = { param($Card) & (Get-Module AssessmentText) { param($c, $r, $w) Get-LoaFindingText -Context $c -Recommendation $r -Ordinal 1 -Row $w -ReportPeriod 'D90' -Evidence @{} } $script:arDirect.Seat.Ctx $Card $row }
            $priced = & $say $script:arDirect.Review[0]
            $priced.MoneyKind | Should -Be 'Cost'
            $priced.Summary | Should -Match 'Consider checking whether continued access is needed'
            $priced.Summary | Should -Not -Match 'No cost is stated'
            $none = & $say $withheld
            $none.MoneyKind | Should -Be 'None'
            $none.Summary | Should -Match 'No cost is stated, because the add-on has no price or Power BI Pro may not remain'
            $none.Summary | Should -Not -Match '\d+\.\d{2}'
        }
        It 'the short text of a covered 176 card keeps its own sentence although no package may act on it' {
            Import-Module "$PSScriptRoot\..\modules\AssessmentText.psm1" -Force -DisableNameChecking
            $ws = @{ $script:arWsPpu = (New-ArWs Ppu); $script:arWsOrd = (New-ArWs Shared -Name 'Contoso Finance') }
            $r = Invoke-Ar -Skus @('SPE_E3', 'POWER_BI_PRO') -Rows @((New-ArRow), (New-ArRow -WorkspaceId $script:arWsOrd)) -Workspaces $ws -TenantOver @{ IncludeAssessmentText = $true }
            $card = $r.Blocked[0]
            $card.Metadata['RemediationIneligible'] | Should -BeTrue -Because 'non-vacuity'
            $said = & (Get-Module AssessmentText) { param($c, $r, $w) Get-LoaFindingText -Context $c -Recommendation $r -Ordinal 1 -Row $w -ReportPeriod 'D90' -Evidence @{} } $r.Seat.Ctx $card ([pscustomobject]@{ Assessment = $card.Text; 'All Tags' = 'PBI_VIEWER_BLOCKED' })
            $said.Summary | Should -Match ([regex]::Escape('Keep Pro. The account also uses Premium Per User content, which is assessed separately.'))
            $said.Summary | Should -Not -Match 'Check the conditions in the'
        }
        It 'the dashboard guide says which events count, as the collector reads them' {
            $guide = @(Get-Content -LiteralPath (Join-Path $PSScriptRoot '..' 'postprocess' 'M365-Heatmap.ps1') | Where-Object { $_ -match "^\s*'Power BI PPU Access Review':'This account" })
            $guide.Count | Should -Be 1
            $guide[0] | Should -Match ([regex]::Escape('An event counts as evidence when the log marks it as successful or records no success status for it.'))
            $guide[0] | Should -Match ([regex]::Escape('It does not count when the log marks it as failed, or when the recorded status is blank or cannot be read.'))
            # Each case the two sentences name, as the only event of a seat.
            $ws = @{ $script:arWsPpu = (New-ArWs Ppu) }
            foreach ($counts in (New-ArRow), (New-ArRow -IsSuccess $true)) {
                (Invoke-Ar -Skus @('SPE_E3', 'POWER_BI_PRO') -Rows @($counts) -Workspaces $ws).Review.Count | Should -Be 1 -Because "$counts"
            }
            foreach ($left in (New-ArRow -IsSuccess $false), (New-ArRow -IsSuccess ''), (New-ArRow -IsSuccess 'maybe')) {
                (Invoke-Ar -Skus @('SPE_E3', 'POWER_BI_PRO') -Rows @($left) -Workspaces $ws).Review.Count | Should -Be 0 -Because "$left"
            }
        }
    }
}
