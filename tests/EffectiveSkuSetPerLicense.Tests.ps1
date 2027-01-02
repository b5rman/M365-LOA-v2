# EffectiveSkuSetPerLicense.Tests.ps1 -- EffectiveSkuSet is built per licence (2026-10-03).
#
# The user's live entitlements were each held licence's catalogue row minus the FLAT per-user
# disabled set, which cannot say which licence has a plan off. Two errors followed. Office 365 E3,
# Microsoft 365 E3/E5 and A3/A5 list Exchange Online (Plan 1) coverage and the archive beside
# Plan 2, but carry both through their one Exchange plan, which maps to EXCHANGEENTERPRISE alone --
# so with that plan off the set still said "Plan 1 mailbox" and "archive" (SharePoint (Plan 1)
# coverage rides on SharePoint (Plan 2) the same way). And a plan off on one licence took the
# capability out of every held row, hiding another licence's live copy. Get-LoaEffectiveSkuSet now
# subtracts from each row only what THAT licence has off (SkuInventory's per-licence map, PR #326),
# and keeps the flat filter for an inventory without the map.
#
# Every seat's two maps come from SkuInventory's OWN helpers, from Microsoft plan names (Learn,
# "Product names and service plan identifiers for licensing"). Every fixture is synthetic
# (contoso.com).
using module ..\modules\Classes.psm1

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\GraphCollection.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\UserContext.psm1" -Force
    $script:esSku = Import-Module "$PSScriptRoot\..\modules\SkuInventory.psm1" -Force -DisableNameChecking -PassThru
    $script:esSkuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
    $script:esRows = $script:esSkuData.SuiteIncludes
    $script:esUpn = 'per-licence-set@contoso.com'
    # The plans that matter on each licence: the Exchange and SharePoint plans the carried tokens
    # ride on, and the Entra ID P1 and Teams plans two licences of a stack can both carry.
    $script:esPlans = @{
        'ENTERPRISEPACK'        = @('EXCHANGE_S_ENTERPRISE', 'SHAREPOINTENTERPRISE', 'TEAMS1')
        'SPE_E3'                = @('EXCHANGE_S_ENTERPRISE', 'AAD_PREMIUM')
        'SPE_E5'                = @('EXCHANGE_S_ENTERPRISE', 'TEAMS1')
        'M365EDU_A3_FACULTY'    = @('EXCHANGE_S_ENTERPRISE')
        'M365EDU_A5_FACULTY'    = @('EXCHANGE_S_ENTERPRISE')
        'EMS'                   = @('AAD_PREMIUM')
        'SPB'                   = @('EXCHANGE_S_STANDARD', 'EXCHANGE_S_ARCHIVE_ADDON')
        'EXCHANGEARCHIVE_ADDON' = @('EXCHANGE_S_ARCHIVE_ADDON')
        'EXCHANGESTANDARD'      = @('EXCHANGE_S_STANDARD')
        'EXCHANGEENTERPRISE'    = @('EXCHANGE_S_ENTERPRISE')
    }

    # The flat set and the per-licence map for one seat, as Get-TenantSkuInventory builds them.
    function script:Get-EsMaps {
        param([string[]]$Skus, [hashtable]$Off = @{}, [hashtable]$PlanTable = $script:esPlans)
        $plans = @{}; $parts = @{}; $names = [System.Collections.Generic.List[string]]::new()
        foreach ($s in $Skus) {
            $plans[$s] = @(foreach ($n in @($PlanTable[$s])) { if ($n) { [PSCustomObject]@{ ServicePlanId = $n; ServicePlanName = $n } } })
            $parts[$s] = $s
            foreach ($n in @($PlanTable[$s])) { if ($n) { $names.Add($n) } }
        }
        $map = & $script:esSku { param($N, $S) Get-LoaPlanNameToStringIdMap -ServicePlanNames $N -SuiteIncludes $S } $names.ToArray() $script:esRows
        $assigned = @(foreach ($s in $Skus) { @{ skuId = $s; disabledPlans = @(if ($Off.ContainsKey($s)) { $Off[$s] }) } })
        $flat = & $script:esSku { param($A, $P, $M, $I, $S) Get-LoaUserDisabledPlanSet -AssignedLicenses $A -SkuIdToServicePlans $P -PlanNameToStringId $M -SkuIdToPartNumber $I -SuiteIncludes $S } $assigned $plans $map $parts $script:esRows
        $byLicence = & $script:esSku { param($A, $P, $M, $I, $S) Get-LoaUserLicenseOffTokenMap -AssignedLicenses $A -SkuIdToServicePlans $P -PlanNameToStringId $M -SkuIdToPartNumber $I -SuiteIncludes $S } $assigned $plans $map $parts $script:esRows
        return @{ Flat = $flat; ByLicence = $byLicence }
    }
    # The set per licence, and the set the flat filter alone builds (an inventory from before the map).
    function script:Get-EsSets {
        param([string[]]$Skus, [hashtable]$Off = @{})
        $m = Get-EsMaps -Skus $Skus -Off $Off
        $entry = $null
        if ($m.ByLicence.Count -gt 0) { $entry = $m.ByLicence }
        return @{
            PerLicence = (Get-LoaEffectiveSkuSet -SkuList $Skus -SuiteIncludes $script:esRows -DisabledPlans $m.Flat -LicenseOffTokens $entry)
            Flat       = (Get-LoaEffectiveSkuSet -SkuList $Skus -SuiteIncludes $script:esRows -DisabledPlans $m.Flat)
        }
    }

    # A seat of the seat-sweep grid (tools/SeatSweep.Grid.psd1) run through every scenario, the way
    # tools/SeatSweep.Worker.ps1 builds one: the Base and the shape's traits, the stack, its two
    # maps from the grid's ServicePlans through SkuInventory's helpers, EffectiveSkuSet per licence
    # (or, with -NoLicenseMap, the flat filter and no map -- what master built), and the two
    # entitlement flags read off it as Build-UserContext reads them. Returns the recs.
    $script:esGrid = Import-PowerShellDataFile -Path "$PSScriptRoot\..\tools\SeatSweep.Grid.psd1" -SkipLimitCheck
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
    $script:esScenarios = @(Import-Scenarios -Path "$PSScriptRoot\..\scenarios")
    function script:Invoke-EsGridSeat {
        param([string]$Shape, [string[]]$Skus, [switch]$NoLicenseMap, [string[]]$Traits, [hashtable]$ExtraOff = @{}, [hashtable]$SkuData = $script:esSkuData)
        $ctx = [UserContext]::new()
        foreach ($k in $script:esGrid.Base.Keys) { $ctx.$k = $script:esGrid.Base[$k] }
        $off = @{}
        $traitNames = @($script:esGrid.Shapes[$Shape])
        if ($Traits) { $traitNames = $Traits }
        foreach ($tn in $traitNames) {
            $bag = $script:esGrid.Traits[$tn]
            foreach ($k in $bag.Keys) {
                if ($k -eq '_DisabledPlans') { foreach ($lic in $bag[$k].Keys) { $off[$lic] = @($bag[$k][$lic]) } }
                elseif ($k.StartsWith('_')) { throw "the harness does not model $k ($tn)" }
                else { $ctx.$k = $bag[$k] }
            }
        }
        foreach ($lic in $ExtraOff.Keys) { $off[$lic] = @($off[$lic]) + @($ExtraOff[$lic]) | Where-Object { $_ } }
        $ctx.SkuList = [string[]]$Skus
        $monthly = [decimal]0
        foreach ($s in $Skus) { $monthly += [decimal](Get-SkuMonthlyPrice $s) }
        $ctx.MonthlyCost = [math]::Round($monthly, 2); $ctx.AnnualCost = [math]::Round($monthly * 12, 2)
        $ctx.LicenseFriendly = ($Skus -join '+')
        $m = Get-EsMaps -Skus $Skus -Off $off -PlanTable $script:esGrid.ServicePlans
        $entry = $null
        if (-not $NoLicenseMap -and $m.ByLicence.Count -gt 0) { $entry = $m.ByLicence }
        $ctx.EffectiveSkuSet = Get-LoaEffectiveSkuSet -SkuList $Skus -SuiteIncludes $SkuData.SuiteIncludes -DisabledPlans $m.Flat -LicenseOffTokens $entry
        $exToken = @('EXCHANGESTANDARD', 'EXCHANGEENTERPRISE', 'EXCHANGEDESKLESS', 'EXCHANGE_S_DESKLESS' | Where-Object { $ctx.EffectiveSkuSet.Contains($_) }).Count -gt 0
        $ctx.HasExchangeEntitlement = [bool]($ctx.HasExchangeEntitlement -and $exToken -and @($Skus | Where-Object { Test-SkuGrantsMailbox -Sku $_ -SkuData $SkuData }).Count -gt 0)
        $ctx.HasTeamsEntitlement = [bool]($ctx.HasTeamsEntitlement -and $ctx.EffectiveSkuSet.Contains('TEAMS1'))
        $ctx.Capabilities = Merge-UserCapabilities -SkuList $ctx.SkuList
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $tenant = @{ AvdEvidence = @{ Loaded = $true; AppPresent = $false } }
        foreach ($k in $script:esGrid.Tenant.Keys) {
            $v = $script:esGrid.Tenant[$k]
            if ($v -is [System.Collections.IDictionary]) { $v = $v.Clone() } elseif ($v -is [array]) { $v = @($v) }
            $tenant[$k] = $v
        }
        $tenant.SkuData = $SkuData; $tenant.TenantFamily = 'Enterprise'; $tenant.Lookups = @{ Activations = @{} }
        # A complete, empty DLP read: without one a move that removes the Exchange DLP right is held (audit finding 37).
        $tenant.ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }
        # Two complete call logs without a call: Microsoft 365 E5 is held over its Phone System otherwise (audit finding 32).
        $tenant.AvailableData = [string[]]@(@($tenant.AvailableData) + 'PstnData'); $tenant.PstnCallProfile = @{}
        $tenant.PstnDataComplete = $true; $tenant.PstnDirectRoutingLoaded = $true; $tenant.PstnDirectRoutingComplete = $true
        if ($m.Flat.Count -gt 0) { $tenant.UserDisabledPlansMap[$ctx.UPN] = $m.Flat }
        if (-not $NoLicenseMap) {
            $tenant.UserLicenseOffTokensMap = @{}
            if ($m.ByLicence.Count -gt 0) { $tenant.UserLicenseOffTokensMap[$ctx.UPN] = $m.ByLicence }
        }
        return @(Invoke-Scenarios -Scenarios $script:esScenarios -Context $ctx -TenantContext $tenant)
    }
    function script:Get-EsTagSavings { param($Recs, [string]$Tag) return @($Recs | Where-Object { $_.Tag -eq $Tag } | ForEach-Object { [decimal]$_.Savings }) }
    # Build-UserContext over a mock inventory carrying both maps (or, with -NoLicenseMap, the flat
    # set alone; with -MapWithoutUser a per-licence map that has no entry for this user).
    function script:New-EsContext {
        param([string[]]$Skus, [hashtable]$Off = @{}, [switch]$NoLicenseMap, [switch]$MapWithoutUser)
        $m = Get-EsMaps -Skus $Skus -Off $Off
        $inv = @{
            LkpUserObj = @{ $script:esUpn = [PSCustomObject]@{ DisplayName = 'Per Licence'; Department = 'IT'; UserType = 'Member'; AccountEnabled = $true } }
            UserLicenseMap = @{ $script:esUpn = ($Skus -join ';') }
            UserDisabledPlansMap = @{}
            LkpSignIn = @{}; SignInDataLoaded = $true
            LkpMailboxType = @{}; LkpLitigationHold = @{}; LkpArchiveStatus = @{}
            LkpAutoExpandingArchive = @{}; LkpForwardingTarget = @{}; LkpDeliverAndForward = @{}
            LkpCloudPcUsageHours = @{}; LkpCloudPcDaysSinceSignIn = @{}; LkpCloudPcNeverSignedIn = @{}; LkpCloudPcStatus = @{}
            HighPrivRoles = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            LkpLicAssignment = @{}; SkuIdToPartNumber = @{}; GroupNameCache = @{}
        }
        if ($m.Flat.Count -gt 0) { $inv.UserDisabledPlansMap[$script:esUpn] = $m.Flat }
        if ($MapWithoutUser) {
            $inv.UserLicenseOffTokensMap = @{ 'someone.else@contoso.com' = $m.ByLicence }
        } elseif (-not $NoLicenseMap) {
            $inv.UserLicenseOffTokensMap = @{}
            if ($m.ByLicence.Count -gt 0) { $inv.UserLicenseOffTokensMap[$script:esUpn] = $m.ByLicence }
        }
        $lookups = @{
            ActiveUser = @{ $script:esUpn = [PSCustomObject]@{ 'User Principal Name' = $script:esUpn; 'Is Deleted' = 'False' } }
            M365App = @{}; Email = @{}; Teams = @{}; OneDrive = @{}; SharePoint = @{}; Mailbox = @{}; EmailApp = @{}; ODUsage = @{}
            TeamsDevice = @{}; Activations = @{}; CopilotUsage = @{}
        }
        $thresholds = @{ ExchangeLow = 5; ExchangeHigh = 50; TeamsLow = 5; TeamsHigh = 50; OneDriveLow = 3; OneDriveHigh = 30; SharePointLow = 3; SharePointHigh = 30; InactiveSignInDays = 90 }
        return Build-UserContext -UPN $script:esUpn -Lookups $lookups -SkuInventoryData $inv `
            -EntraData @{ AdminRoles = @{}; AdminRolesLoaded = $true; AdminRolesComplete = $true; PimEligibleRoles = $null; PimActiveRoles = $null; CaDataLoaded = $true } `
            -ExoData @{ MdoCoverageByUpn = @{}; MdoPolicyDomains = @{}; MdoAllTenantSources = @{} } `
            -SkuData $script:esSkuData -Thresholds $thresholds
    }
}

Describe 'Get-LoaEffectiveSkuSet -- a suite with its Exchange plan off no longer reads as a Plan 1 mailbox or an archive' {
    It 'takes Plan 1 coverage and the archive out with the Exchange plan, on every suite that carries them through it' {
        foreach ($suite in @('ENTERPRISEPACK', 'SPE_E3', 'SPE_E5', 'M365EDU_A3_FACULTY', 'M365EDU_A5_FACULTY')) {
            # The premise, read off the catalogue: the row lists both carried tokens beside Plan 2.
            foreach ($t in @('EXCHANGEENTERPRISE', 'EXCHANGESTANDARD', 'EXCHANGE_ARCHIVE')) { @($script:esRows[$suite]) | Should -Contain $t -Because "$suite's row" }
            $sets = Get-EsSets -Skus @($suite) -Off @{ $suite = @('EXCHANGE_S_ENTERPRISE') }
            foreach ($t in @('EXCHANGEENTERPRISE', 'EXCHANGESTANDARD', 'EXCHANGE_ARCHIVE')) {
                $sets.PerLicence.Contains($t) | Should -BeFalse -Because "$suite has its only Exchange plan switched off, so $t is not live"
            }
            $sets.PerLicence.Contains('OFFICESUBSCRIPTION') | Should -BeTrue -Because "non-vacuity: the rest of $suite's row is still live"
            $sets.PerLicence.Contains($suite) | Should -BeTrue -Because 'a held part number always enters'
            # CONTROL: the flat filter -- what every run built before -- kept both.
            $sets.Flat.Contains('EXCHANGESTANDARD') | Should -BeTrue -Because "the old reading of $suite"
            $sets.Flat.Contains('EXCHANGE_ARCHIVE') | Should -BeTrue -Because "the old reading of $suite"
            $sets.Flat.Contains('EXCHANGEENTERPRISE') | Should -BeFalse -Because 'the flat set did carry the mapped token itself'
        }
    }
    It 'takes SharePoint (Plan 1) coverage out with Office 365 E3''s SharePoint plan' {
        $sets = Get-EsSets -Skus @('ENTERPRISEPACK') -Off @{ ENTERPRISEPACK = @('SHAREPOINTENTERPRISE') }
        $sets.PerLicence.Contains('SHAREPOINTENTERPRISE') | Should -BeFalse
        $sets.PerLicence.Contains('SHAREPOINTSTANDARD') | Should -BeFalse -Because 'it rides on the SharePoint plan that is off'
        $sets.PerLicence.Contains('EXCHANGESTANDARD') | Should -BeTrue -Because 'non-vacuity: the Exchange plan is on'
        $sets.Flat.Contains('SHAREPOINTSTANDARD') | Should -BeTrue -Because 'CONTROL: the flat filter kept it'
    }
    It 'keeps a live standalone''s coverage beside the suite whose plan is off' {
        $sets = Get-EsSets -Skus @('ENTERPRISEPACK', 'EXCHANGESTANDARD') -Off @{ ENTERPRISEPACK = @('EXCHANGE_S_ENTERPRISE') }
        $sets.PerLicence.Contains('EXCHANGESTANDARD') | Should -BeTrue -Because 'the standalone Plan 1 is held and live'
        $sets.PerLicence.Contains('EXCHANGE_ARCHIVE') | Should -BeFalse -Because 'Plan 1 brings no archive, and the suite''s archive rides on its switched-off plan'
        $sets.PerLicence.Contains('EXCHANGEENTERPRISE') | Should -BeFalse
    }
}

Describe 'Get-LoaEffectiveSkuSet -- a plan off on one licence no longer hides another licence''s live copy' {
    It 'keeps Entra ID P1 from a live EMS beside Microsoft 365 E3 with its own P1 plan off -- and the reverse' {
        foreach ($c in @(
            @{ Off = @{ SPE_E3 = @('AAD_PREMIUM') }; Who = 'Microsoft 365 E3''s own plan off, EMS live' }
            @{ Off = @{ EMS = @('AAD_PREMIUM') }; Who = 'EMS''s own plan off, Microsoft 365 E3 live' }
        )) {
            $sets = Get-EsSets -Skus @('SPE_E3', 'EMS') -Off $c.Off
            $sets.PerLicence.Contains('AAD_PREMIUM') | Should -BeTrue -Because $c.Who
            $sets.Flat.Contains('AAD_PREMIUM') | Should -BeFalse -Because "CONTROL, $($c.Who): the flat set took it out of both rows"
        }
        $both = Get-EsSets -Skus @('SPE_E3', 'EMS') -Off @{ SPE_E3 = @('AAD_PREMIUM'); EMS = @('AAD_PREMIUM') }
        $both.PerLicence.Contains('AAD_PREMIUM') | Should -BeFalse -Because 'switched off on both, nothing provides it'
    }
    It 'keeps Teams from a live Office 365 E3 beside Microsoft 365 E5 with its Teams plan off' {
        $sets = Get-EsSets -Skus @('SPE_E5', 'ENTERPRISEPACK') -Off @{ SPE_E5 = @('TEAMS1') }
        $sets.PerLicence.Contains('TEAMS1') | Should -BeTrue
        $sets.Flat.Contains('TEAMS1') | Should -BeFalse -Because 'CONTROL'
        $alone = Get-EsSets -Skus @('SPE_E5') -Off @{ SPE_E5 = @('TEAMS1') }
        $alone.PerLicence.Contains('TEAMS1') | Should -BeFalse -Because 'non-vacuity: E5 alone with Teams off has none'
    }
}

Describe 'Get-LoaEffectiveSkuSet -- what does not change' {
    It 'enters a held part number even with its plan off, as before (070 reads that case from the map)' {
        $sets = Get-EsSets -Skus @('SPB', 'EXCHANGESTANDARD') -Off @{ EXCHANGESTANDARD = @('EXCHANGE_S_STANDARD') }
        $sets.PerLicence.Contains('EXCHANGESTANDARD') | Should -BeTrue
        $sets.Flat.Contains('EXCHANGESTANDARD') | Should -BeTrue
    }
    It 'reads the archiving add-on by its part number only -- it has no row -- so Business Premium''s own switched-off archive leaves no archive token' {
        # The add-on's live archive reaches a reader through the part number (170 reads SkuList for
        # it); the token says only that a licence's ROW provides the archive live.
        $script:esRows.Contains('EXCHANGEARCHIVE_ADDON') | Should -BeFalse -Because 'the premise: the add-on has no catalogue row'
        $sets = Get-EsSets -Skus @('SPB', 'EXCHANGEARCHIVE_ADDON') -Off @{ SPB = @('EXCHANGE_S_ARCHIVE_ADDON') }
        $sets.PerLicence.Contains('EXCHANGE_ARCHIVE') | Should -BeFalse
        $sets.PerLicence.Contains('EXCHANGEARCHIVE_ADDON') | Should -BeTrue
        $sets.Flat.Contains('EXCHANGE_ARCHIVE') | Should -BeTrue -Because 'CONTROL: the flat set withholds the archive token while the add-on is live'
        $on = Get-EsSets -Skus @('SPB', 'EXCHANGEARCHIVE_ADDON')
        $on.PerLicence.Contains('EXCHANGE_ARCHIVE') | Should -BeTrue -Because 'non-vacuity: with every plan on, Business Premium''s row provides it'
    }
    It 'builds the same set both ways when nothing is switched off' {
        foreach ($stack in @(@('SPE_E5'), @('SPE_E3', 'EMS'), @('SPB', 'EXCHANGEARCHIVE_ADDON'), @('ENTERPRISEPACK', 'EXCHANGESTANDARD'))) {
            $sets = Get-EsSets -Skus $stack
            ((@($sets.PerLicence) | Sort-Object) -join ',') | Should -BeExactly ((@($sets.Flat) | Sort-Object) -join ',') -Because ($stack -join '+')
            $sets.PerLicence.Count | Should -BeGreaterThan $stack.Count -Because 'non-vacuity: the rows expanded'
        }
    }
    It 'never fails on empty or missing input' {
        (Get-LoaEffectiveSkuSet -SkuList @() -SuiteIncludes $script:esRows).Count | Should -Be 0
        (Get-LoaEffectiveSkuSet -SkuList $null -SuiteIncludes $null).Count | Should -Be 0
        $partsOnly = Get-LoaEffectiveSkuSet -SkuList @('SPE_E3', ' ', '') -SuiteIncludes $null
        @($partsOnly) | Should -Be @('SPE_E3') -Because 'no catalogue: the part numbers alone, blanks skipped'
        $noEntry = Get-LoaEffectiveSkuSet -SkuList @('SPE_E3') -SuiteIncludes $script:esRows -DisabledPlans @('aad_premium') -LicenseOffTokens @{ EMS = @('AAD_PREMIUM') }
        $noEntry.Contains('AAD_PREMIUM') | Should -BeTrue -Because 'per licence, a licence with no entry has nothing off -- the flat set is not read'
        $flatOnly = Get-LoaEffectiveSkuSet -SkuList @('SPE_E3') -SuiteIncludes $script:esRows -DisabledPlans @('aad_premium')
        $flatOnly.Contains('AAD_PREMIUM') | Should -BeFalse -Because 'the flat filter compares ignoring case, as the inventory''s set does'
        ($flatOnly -is [System.Collections.Generic.HashSet[string]]) | Should -BeTrue
        $flatOnly.Contains('spe_e3') | Should -BeTrue -Because 'the set compares ignoring case'
    }
}

Describe 'Build-UserContext -- EffectiveSkuSet and the entitlement flags read the per-licence entry' {
    It 'Office 365 E3 alone with its Exchange plan off has no mailbox entitlement' {
        $ctx = New-EsContext -Skus @('ENTERPRISEPACK') -Off @{ ENTERPRISEPACK = @('EXCHANGE_S_ENTERPRISE') }
        $ctx.EffectiveSkuSet.Contains('EXCHANGESTANDARD') | Should -BeFalse
        $ctx.EffectiveSkuSet.Contains('EXCHANGE_ARCHIVE') | Should -BeFalse
        $ctx.HasExchangeEntitlement | Should -BeFalse -Because 'no live Exchange plan on any held licence'
        $ctx.HasTeamsEntitlement | Should -BeTrue -Because 'non-vacuity: the Teams plan is on'
        # CONTROL: the same inventory without the per-licence map -- the reading every run had.
        $old = New-EsContext -Skus @('ENTERPRISEPACK') -Off @{ ENTERPRISEPACK = @('EXCHANGE_S_ENTERPRISE') } -NoLicenseMap
        $old.EffectiveSkuSet.Contains('EXCHANGESTANDARD') | Should -BeTrue
        $old.HasExchangeEntitlement | Should -BeTrue -Because 'the carried Plan 1 token made the switched-off suite read as a mailbox'
    }
    It 'reads the flat set when the per-licence map has no entry for this user, as 070 does' {
        $ctx = New-EsContext -Skus @('SPE_E3', 'EMS') -Off @{ SPE_E3 = @('AAD_PREMIUM') } -MapWithoutUser
        $ctx.EffectiveSkuSet.Contains('AAD_PREMIUM') | Should -BeFalse -Because 'the flat filter takes it out of both rows'
        $per = New-EsContext -Skus @('SPE_E3', 'EMS') -Off @{ SPE_E3 = @('AAD_PREMIUM') }
        $per.EffectiveSkuSet.Contains('AAD_PREMIUM') | Should -BeTrue -Because 'CONTROL: with the entry, EMS''s live copy counts'
    }
    It 'keeps Teams from a live licence beside one with its Teams plan off' {
        $ctx = New-EsContext -Skus @('SPE_E5', 'ENTERPRISEPACK') -Off @{ SPE_E5 = @('TEAMS1') }
        $ctx.HasTeamsEntitlement | Should -BeTrue
        (New-EsContext -Skus @('SPE_E5', 'ENTERPRISEPACK') -Off @{ SPE_E5 = @('TEAMS1') } -NoLicenseMap).HasTeamsEntitlement | Should -BeFalse -Because 'CONTROL'
    }
}

Describe 'Get-LoaLicenseEffectiveSet -- one held licence''s own part of the set' {
    BeforeAll {
        function script:New-EsSliceArgs {
            param([string[]]$Skus, [hashtable]$Off = @{}, [switch]$NoMap, [switch]$MapWithoutUser)
            $m = Get-EsMaps -Skus $Skus -Off $Off
            $ctx = [UserContext]::new(); $ctx.UPN = $script:esUpn; $ctx.SkuList = [string[]]$Skus
            $tenant = @{ AvdEvidence = @{ Loaded = $true; AppPresent = $false }; SkuData = $script:esSkuData }
            if ($MapWithoutUser) { $tenant.UserLicenseOffTokensMap = @{ 'someone.else@contoso.com' = $m.ByLicence } }
            elseif (-not $NoMap) {
                $tenant.UserLicenseOffTokensMap = @{}
                if ($m.ByLicence.Count -gt 0) { $tenant.UserLicenseOffTokensMap[$script:esUpn] = $m.ByLicence }
            }
            return @{ Ctx = $ctx; Tenant = $tenant }
        }
    }
    It 'gives each licence only what it provides live, where the union cannot tell them apart' {
        $a = New-EsSliceArgs -Skus @('SPE_E3', 'EMS') -Off @{ SPE_E3 = @('AAD_PREMIUM') }
        $e3 = Get-LoaLicenseEffectiveSet -Ctx $a.Ctx -Tenant $a.Tenant -Sku 'SPE_E3'
        $ems = Get-LoaLicenseEffectiveSet -Ctx $a.Ctx -Tenant $a.Tenant -Sku 'EMS'
        ($e3 -is [System.Collections.Generic.HashSet[string]]) | Should -BeTrue
        $e3.Contains('AAD_PREMIUM') | Should -BeFalse -Because 'Microsoft 365 E3 has its own Entra ID P1 plan switched off'
        $e3.Contains('INTUNE_A') | Should -BeTrue -Because 'non-vacuity: the rest of its row is live'
        $e3.Contains('SPE_E3') | Should -BeTrue
        $ems.Contains('AAD_PREMIUM') | Should -BeTrue -Because 'EMS has nothing off, so its whole row counts'
        $ems.Contains('INTUNE_A') | Should -BeTrue
        $ems.Contains('EXCHANGESTANDARD') | Should -BeFalse -Because 'only EMS''s own row, never another licence''s'
        (Get-EsSets -Skus @('SPE_E3', 'EMS') -Off @{ SPE_E3 = @('AAD_PREMIUM') }).PerLicence.Contains('AAD_PREMIUM') | Should -BeTrue -Because 'the union still has it -- which is why a reader asking about Microsoft 365 E3 cannot read the union'
    }
    It 'takes the carried tokens out with the plan they ride on' {
        $a = New-EsSliceArgs -Skus @('ENTERPRISEPACK', 'EXCHANGESTANDARD') -Off @{ ENTERPRISEPACK = @('EXCHANGE_S_ENTERPRISE') }
        $e3 = Get-LoaLicenseEffectiveSet -Ctx $a.Ctx -Tenant $a.Tenant -Sku 'ENTERPRISEPACK'
        foreach ($t in @('EXCHANGEENTERPRISE', 'EXCHANGESTANDARD', 'EXCHANGE_ARCHIVE')) { $e3.Contains($t) | Should -BeFalse -Because $t }
        $e3.Contains('SHAREPOINTSTANDARD') | Should -BeTrue
        (Get-LoaLicenseEffectiveSet -Ctx $a.Ctx -Tenant $a.Tenant -Sku 'EXCHANGESTANDARD').Contains('EXCHANGESTANDARD') | Should -BeTrue
    }
    It 'reads a rowless spelling as its part number alone' {
        $a = New-EsSliceArgs -Skus @('SPE_E3', 'ZZ_ROWLESS_SUITE') -Off @{ SPE_E3 = @('AAD_PREMIUM') }
        $script:esRows.Contains('ZZ_ROWLESS_SUITE') | Should -BeFalse -Because 'the premise'
        @(Get-LoaLicenseEffectiveSet -Ctx $a.Ctx -Tenant $a.Tenant -Sku 'ZZ_ROWLESS_SUITE') | Should -Be @('ZZ_ROWLESS_SUITE')
    }
    It 'returns nothing when the inventory cannot say which licence has a plan off for this user -- the caller keeps its own reading' {
        foreach ($c in @(
            @{ Why = 'no per-licence map'; Args = (New-EsSliceArgs -Skus @('SPE_E3', 'EMS') -Off @{ SPE_E3 = @('AAD_PREMIUM') } -NoMap) }
            @{ Why = 'a map without this user'; Args = (New-EsSliceArgs -Skus @('SPE_E3', 'EMS') -Off @{ SPE_E3 = @('AAD_PREMIUM') } -MapWithoutUser) }
            @{ Why = 'a user with nothing off'; Args = (New-EsSliceArgs -Skus @('SPE_E3', 'EMS')) }
        )) {
            $null -eq (Get-LoaLicenseEffectiveSet -Ctx $c.Args.Ctx -Tenant $c.Args.Tenant -Sku 'SPE_E3') | Should -BeTrue -Because $c.Why
        }
        $a = New-EsSliceArgs -Skus @('SPE_E3', 'EMS') -Off @{ SPE_E3 = @('AAD_PREMIUM') }
        $null -eq (Get-LoaLicenseEffectiveSet -Ctx $a.Ctx -Tenant $a.Tenant -Sku ' ') | Should -BeTrue -Because 'a blank spelling'
        $null -eq (Get-LoaLicenseEffectiveSet -Ctx $a.Ctx -Tenant $a.Tenant -Sku 'SPE_E3') | Should -BeFalse -Because 'CONTROL: with the entry it answers'
    }
}

Describe 'Test-ComplianceTokenSurvives -LicenseOffTokens -- a remaining licence supplies the token unless its OWN plan is off' {
    It 'counts a live copy on another licence as a survivor, where the flat set counted nobody' {
        $m = Get-EsMaps -Skus @('SPE_E3', 'EMS') -Off @{ SPE_E3 = @('AAD_PREMIUM') }
        Test-ComplianceTokenSurvives -SkuList @('SPE_E3', 'EMS') -RemovedSku 'SPE_E3' -Token 'AAD_PREMIUM' -SkuData $script:esSkuData -DisabledPlans $m.Flat -LicenseOffTokens $m.ByLicence | Should -BeTrue -Because 'EMS has its own Entra ID P1 plan on'
        Test-ComplianceTokenSurvives -SkuList @('SPE_E3', 'EMS') -RemovedSku 'SPE_E3' -Token 'AAD_PREMIUM' -SkuData $script:esSkuData -DisabledPlans $m.Flat | Should -BeFalse -Because 'CONTROL: flat, a plan off anywhere is supplied by nobody'
    }
    It 'does not count a remaining licence whose own plan is off' {
        $m = Get-EsMaps -Skus @('SPE_E3', 'EMS') -Off @{ EMS = @('AAD_PREMIUM') }
        Test-ComplianceTokenSurvives -SkuList @('SPE_E3', 'EMS') -RemovedSku 'SPE_E3' -Token 'AAD_PREMIUM' -SkuData $script:esSkuData -DisabledPlans $m.Flat -LicenseOffTokens $m.ByLicence | Should -BeFalse
        $on = Get-EsMaps -Skus @('SPE_E3', 'EMS')
        Test-ComplianceTokenSurvives -SkuList @('SPE_E3', 'EMS') -RemovedSku 'SPE_E3' -Token 'AAD_PREMIUM' -SkuData $script:esSkuData -LicenseOffTokens @{} | Should -BeTrue -Because 'CONTROL: with its plan on, EMS survives'
        $on.ByLicence.Count | Should -Be 0 -Because 'the premise: nothing off, no entry'
    }
    It 'reads a standalone''s own plan on the part-number path too' {
        $plans = @{ 'ENTERPRISEPACK' = @('ATP_ENTERPRISE'); 'ATP_ENTERPRISE' = @('ATP_ENTERPRISE') }
        $off = Get-EsMaps -Skus @('ENTERPRISEPACK', 'ATP_ENTERPRISE') -Off @{ ATP_ENTERPRISE = @('ATP_ENTERPRISE') } -PlanTable $plans
        Test-ComplianceTokenSurvives -SkuList @('ENTERPRISEPACK', 'ATP_ENTERPRISE') -RemovedSku 'ENTERPRISEPACK' -Token 'ATP_ENTERPRISE' -SkuData $script:esSkuData -LicenseOffTokens $off.ByLicence | Should -BeFalse -Because 'the standalone Defender for Office 365 has its own plan off'
        $suiteOff = Get-EsMaps -Skus @('ENTERPRISEPACK', 'ATP_ENTERPRISE') -Off @{ ENTERPRISEPACK = @('ATP_ENTERPRISE') } -PlanTable $plans
        Test-ComplianceTokenSurvives -SkuList @('ENTERPRISEPACK', 'ATP_ENTERPRISE') -RemovedSku 'ENTERPRISEPACK' -Token 'ATP_ENTERPRISE' -SkuData $script:esSkuData -LicenseOffTokens $suiteOff.ByLicence | Should -BeTrue -Because 'the suite''s plan is the one off; the standalone''s is live'
    }
    It 'keeps every flat-mode answer when no entry is passed' {
        Test-ComplianceTokenSurvives -SkuList @('SPE_E3', 'EMS') -RemovedSku 'SPE_E3' -Token 'AAD_PREMIUM' -SkuData $script:esSkuData | Should -BeTrue
        Test-ComplianceTokenSurvives -SkuList @('SPE_E3', 'EMS') -RemovedSku 'SPE_E3' -Token 'AAD_PREMIUM' -SkuData $script:esSkuData -DisabledPlans @('AAD_PREMIUM') -LicenseOffTokens $null | Should -BeFalse
    }
}

Describe 'Compliance netting reads the union for what the user has and the per-licence survivor test for what stays' {
    # Grid seats (tools/SeatSweep.Grid.psd1), every scenario. The flat run is the same seat built as
    # master built it -- the flat filter and no per-licence map.
    It '260 withdraws the Business Premium downgrade when its Entra ID P1 is the only live copy -- EMS has its own switched off' {
        $twin = Get-EsTagSavings (Invoke-EsGridSeat -Shape 'nonGuestActiveCaWideMdo' -Skus @('SPB', 'EMS')) 'BIZ_PREMIUM_WASTE'
        $twin.Count | Should -Be 1; $twin[0] | Should -BeGreaterThan 0 -Because 'non-vacuity: with every plan on the card books'
        $per = Invoke-EsGridSeat -Shape 'nonGuestActiveCaWideMdoDisEmsEntraP1' -Skus @('SPB', 'EMS')
        (Get-EsTagSavings $per 'BIZ_PREMIUM_WASTE').Count | Should -Be 0 -Because 'the downgrade takes the only live Entra ID P1 away, and its replacement costs more than the delta'
        $flat = Get-EsTagSavings (Invoke-EsGridSeat -Shape 'nonGuestActiveCaWideMdoDisEmsEntraP1' -Skus @('SPB', 'EMS') -NoLicenseMap) 'BIZ_PREMIUM_WASTE'
        $flat | Should -Be $twin -Because 'CONTROL: the flat reading booked the full figure'
    }
    It '260 keeps the figure when Business Premium''s own Entra ID P1 is off and EMS''s is live' {
        $twin = Get-EsTagSavings (Invoke-EsGridSeat -Shape 'nonGuestActiveCaWideMdo' -Skus @('SPB', 'EMS')) 'BIZ_PREMIUM_WASTE'
        $per = Get-EsTagSavings (Invoke-EsGridSeat -Shape 'nonGuestActiveCaWideMdoDisBpEntraP1' -Skus @('SPB', 'EMS')) 'BIZ_PREMIUM_WASTE'
        $per | Should -Be $twin -Because 'EMS keeps the user''s Entra ID P1 after the downgrade'
    }
    It '080 nets the Entra ID P1 a frontline downgrade takes from Microsoft 365 E3 when EMS has its own switched off' {
        $twin = Get-EsTagSavings (Invoke-EsGridSeat -Shape 'exMeasuredArchiveWebCaMdo' -Skus @('SPE_E3', 'EMS')) 'FRONTLINE_RESCUE'
        $per = Get-EsTagSavings (Invoke-EsGridSeat -Shape 'exMeasuredArchiveWebCaMdoDisEmsEntraP1' -Skus @('SPE_E3', 'EMS')) 'FRONTLINE_RESCUE'
        $flat = Get-EsTagSavings (Invoke-EsGridSeat -Shape 'exMeasuredArchiveWebCaMdoDisEmsEntraP1' -Skus @('SPE_E3', 'EMS') -NoLicenseMap) 'FRONTLINE_RESCUE'
        $twin.Count | Should -Be 1
        # Register item 74: the EMS stays with Office 365 E1, so with its Entra ID P1 on no replacement is bought; switched off, it supplies none.
        ($twin[0] - $per[0]) | Should -Be ([decimal](Get-SkuMonthlyPrice 'AAD_PREMIUM') * 12) -Because 'only a live Entra ID P1 on the EMS that stays releases the replacement'
        ($flat[0] - $per[0]) | Should -Be ([decimal](Get-SkuMonthlyPrice 'AAD_PREMIUM') * 12) -Because 'CONTROL: the flat reading skipped the Entra ID P1 replacement'
    }
    It '080 keeps netting Defender beside a standalone an earlier card removes, with the suite''s own Defender plan off' {
        # Office 365 E3's own Defender plan off, its live copy the standalone 070 puts forward: after
        # both cards the seat has none, so the frontline downgrade still nets it.
        $twin = Get-EsTagSavings (Invoke-EsGridSeat -Shape 'exMeasuredCaMdo' -Skus @('ENTERPRISEPACK', 'ATP_ENTERPRISE')) 'FRONTLINE'
        $per = Get-EsTagSavings (Invoke-EsGridSeat -Shape 'exMeasuredCaMdoDisE3Defender' -Skus @('ENTERPRISEPACK', 'ATP_ENTERPRISE')) 'FRONTLINE'
        $twin.Count | Should -Be 1
        $per | Should -Be $twin
    }
    It '025 nets the Entra ID P1 the switch takes when it is live on only one of the licences it replaces' {
        $twin = Get-EsTagSavings (Invoke-EsGridSeat -Shape 'nonGuestSharedMbxBigCaMdo' -Skus @('SPE_E3', 'EMS')) 'NON_HUMAN_PREMIUM'
        foreach ($shape in @('nonGuestSharedMbxBigCaMdoDisE3EntraP1', 'nonGuestSharedMbxBigCaMdoDisEmsEntraP1')) {
            $per = Get-EsTagSavings (Invoke-EsGridSeat -Shape $shape -Skus @('SPE_E3', 'EMS')) 'NON_HUMAN_PREMIUM'
            $flat = Get-EsTagSavings (Invoke-EsGridSeat -Shape $shape -Skus @('SPE_E3', 'EMS') -NoLicenseMap) 'NON_HUMAN_PREMIUM'
            $per | Should -Be $twin -Because "$shape -- the live copy is replaced with the rest of the stack"
            ($flat[0] - $per[0]) | Should -Be ([decimal](Get-SkuMonthlyPrice 'AAD_PREMIUM') * 12) -Because "CONTROL, $shape"
        }
    }
    It '110 reports no Entra ID P1 or Defender gap when another licence has the plan live' {
        foreach ($c in @(
            @{ Shape = 'nonGuestActiveCaWideMdoDisBpEntraP1'; Skus = @('SPB', 'EMS'); Tag = 'CA_COMPLIANCE' }
            @{ Shape = 'nonGuestActiveCaWideMdoDisBpDefender'; Skus = @('SPB', 'ENTERPRISEPACK'); Tag = 'MDO_COMPLIANCE' }
        )) {
            @((Invoke-EsGridSeat -Shape $c.Shape -Skus $c.Skus) | Where-Object { $_.Tag -eq $c.Tag }).Count | Should -Be 0 -Because $c.Shape
            @((Invoke-EsGridSeat -Shape $c.Shape -Skus $c.Skus -NoLicenseMap) | Where-Object { $_.Tag -eq $c.Tag }).Count | Should -Be 1 -Because "CONTROL: the flat reading reported the gap, $($c.Shape)"
        }
    }
}

Describe 'The survivor test decides the netting when nothing claims the second licence first' {
    BeforeAll {
        # SYNTHETIC: an unpriced, non-premium licence whose row carries Entra ID P1 and Defender for
        # Office 365 (P1). No shipped licence is both -- 025's survivor pool is unpriced licences
        # only, and every licence that supplies these tokens has a price row (025's own measurement)
        # -- so the survivor read on the 025 switch, and on the Defender leg of 260 and of 080's
        # archive rescue, is pinned on a catalogue copy, as 025 pins its own rowless fallback.
        $script:esSynth = $script:esSkuData.Clone()
        $script:esSynth.SuiteIncludes = $script:esSkuData.SuiteIncludes.Clone()
        $script:esSynth.SuiteIncludes['ZZ_FREE_COMPLIANCE'] = @('AAD_PREMIUM', 'ATP_ENTERPRISE')
        (Get-SkuMonthlyPrice 'ZZ_FREE_COMPLIANCE') | Should -Be 0 -Because 'the premise: unpriced'
    }
    It '080''s archive rescue keeps the figure with Business Premium''s own Entra ID P1 off beside a live EMS' {
        $twin = Get-EsTagSavings (Invoke-EsGridSeat -Shape 'exMeasuredArchiveWebCaMdo' -Skus @('SPB', 'EMS')) 'FRONTLINE_RESCUE'
        $per = Get-EsTagSavings (Invoke-EsGridSeat -Shape 'exMeasuredArchiveWebCaMdoDisBpEntraP1' -Skus @('SPB', 'EMS')) 'FRONTLINE_RESCUE'
        $twin.Count | Should -Be 1; $twin[0] | Should -BeGreaterThan 0
        $per | Should -Be $twin -Because 'EMS keeps the Entra ID P1 after the downgrade'
    }
    It '080''s frontline downgrade keeps the figure with Business Premium''s own Defender off beside a live Office 365 E3' {
        $twin = Get-EsTagSavings (Invoke-EsGridSeat -Shape 'exMeasuredCaMdo' -Skus @('SPB', 'ENTERPRISEPACK')) 'FRONTLINE'
        $per = Get-EsTagSavings (Invoke-EsGridSeat -Shape 'exMeasuredCaMdoDisBpDefender' -Skus @('SPB', 'ENTERPRISEPACK')) 'FRONTLINE'
        $twin.Count | Should -Be 1; $twin[0] | Should -BeGreaterThan 0
        $per | Should -Be $twin -Because 'Office 365 E3 keeps Defender for Office 365 after the downgrade'
    }
    It '025 nets neither leg when the plans live on a licence that stays (synthetic catalogue)' {
        $skus = @('SPE_E3', 'ZZ_FREE_COMPLIANCE')
        $twin = Get-EsTagSavings (Invoke-EsGridSeat -Shape 'nonGuestSharedMbxBigCaMdo' -Skus $skus -SkuData $script:esSynth) 'NON_HUMAN_PREMIUM'
        $twin.Count | Should -Be 1; $twin[0] | Should -BeGreaterThan 0
        foreach ($leg in @('AAD_PREMIUM', 'ATP_ENTERPRISE')) {
            $per = Get-EsTagSavings (Invoke-EsGridSeat -Shape 'nonGuestSharedMbxBigCaMdo' -Skus $skus -SkuData $script:esSynth -ExtraOff @{ SPE_E3 = @($leg) }) 'NON_HUMAN_PREMIUM'
            $per | Should -Be $twin -Because "Microsoft 365 E3's own $leg plan off; the staying licence supplies it"
        }
    }
    It '260 and 080''s archive rescue net no Defender when it lives on a licence that stays (synthetic catalogue)' {
        foreach ($c in @(
            @{ Shape = 'nonGuestActiveCaWideMdo'; Tag = 'BIZ_PREMIUM_WASTE' }
            @{ Shape = 'exMeasuredArchiveWebCaMdo'; Tag = 'FRONTLINE_RESCUE' }
        )) {
            $skus = @('SPB', 'ZZ_FREE_COMPLIANCE')
            $twin = Get-EsTagSavings (Invoke-EsGridSeat -Shape $c.Shape -Skus $skus -SkuData $script:esSynth) $c.Tag
            $twin.Count | Should -Be 1 -Because $c.Tag; $twin[0] | Should -BeGreaterThan 0
            $per = Get-EsTagSavings (Invoke-EsGridSeat -Shape $c.Shape -Skus $skus -SkuData $script:esSynth -ExtraOff @{ SPB = @('ATP_ENTERPRISE') }) $c.Tag
            $per | Should -Be $twin -Because "$($c.Tag): Business Premium's own Defender off, the staying licence supplies it"
        }
    }
}

Describe 'A held licence whose Exchange Online (Plan 2) plan is switched off is named, never sold back' {
    # With EffectiveSkuSet built per licence, Office 365 E3 or Microsoft 365 E3/E5 with that plan off
    # no longer reads as holding a mailbox plan, a hold or an archive -- and the cards that then
    # advised upgrading to it name the held licence and the plan to switch back on instead.
    It 'Get-LicensesWithPlanSwitchedOff names the licences carrying the plan with it switched off, and only those' {
        $a = Get-EsMaps -Skus @('ENTERPRISEPACK', 'EXCHANGESTANDARD') -Off @{ ENTERPRISEPACK = @('EXCHANGE_S_ENTERPRISE') }
        $ctx = [UserContext]::new(); $ctx.UPN = $script:esUpn; $ctx.SkuList = [string[]]@('ENTERPRISEPACK', 'EXCHANGESTANDARD')
        $tenant = @{ AvdEvidence = @{ Loaded = $true; AppPresent = $false }; SkuData = $script:esSkuData; UserLicenseOffTokensMap = @{ $script:esUpn = $a.ByLicence } }
        @(Get-LicensesWithPlanSwitchedOff -Ctx $ctx -Tenant $tenant -Token 'EXCHANGEENTERPRISE') | Should -Be @('ENTERPRISEPACK')
        @(Get-LicensesWithPlanSwitchedOff -Ctx $ctx -Tenant $tenant -Token 'EXCHANGESTANDARD') | Should -Be @('ENTERPRISEPACK') -Because 'Plan 1 coverage rides on the same plan; the standalone Plan 1 is live'
        $standalone = Get-EsMaps -Skus @('EXCHANGEENTERPRISE') -Off @{ EXCHANGEENTERPRISE = @('EXCHANGE_S_ENTERPRISE') }
        $ctx2 = [UserContext]::new(); $ctx2.UPN = $script:esUpn; $ctx2.SkuList = [string[]]@('EXCHANGEENTERPRISE')
        @(Get-LicensesWithPlanSwitchedOff -Ctx $ctx2 -Tenant @{ SkuData = $script:esSkuData; UserLicenseOffTokensMap = @{ $script:esUpn = $standalone.ByLicence } } -Token 'EXCHANGEENTERPRISE') | Should -Be @('EXCHANGEENTERPRISE') -Because 'a standalone carries its plan as its part number'
        $live = Get-EsMaps -Skus @('SPE_E5', 'ENTERPRISEPACK') -Off @{ ENTERPRISEPACK = @('EXCHANGE_S_ENTERPRISE') }
        $ctx3 = [UserContext]::new(); $ctx3.UPN = $script:esUpn; $ctx3.SkuList = [string[]]@('SPE_E5', 'ENTERPRISEPACK')
        @(Get-LicensesWithPlanSwitchedOff -Ctx $ctx3 -Tenant @{ SkuData = $script:esSkuData; UserLicenseOffTokensMap = @{ $script:esUpn = $live.ByLicence } } -Token 'EXCHANGEENTERPRISE') | Should -Be @('ENTERPRISEPACK') -Because 'Microsoft 365 E5 carries the plan live'
        # Microsoft 365 E5 with ANOTHER plan off has an entry of its own; its Exchange plan is still live.
        $otherOff = Get-EsMaps -Skus @('SPE_E5', 'ENTERPRISEPACK') -Off @{ ENTERPRISEPACK = @('EXCHANGE_S_ENTERPRISE'); SPE_E5 = @('TEAMS1') }
        $otherOff.ByLicence.Contains('SPE_E5') | Should -BeTrue -Because 'the premise: an entry for the licence with the plan live'
        @(Get-LicensesWithPlanSwitchedOff -Ctx $ctx3 -Tenant @{ SkuData = $script:esSkuData; UserLicenseOffTokensMap = @{ $script:esUpn = $otherOff.ByLicence } } -Token 'EXCHANGEENTERPRISE') | Should -Be @('ENTERPRISEPACK') -Because 'Microsoft 365 E5 has Teams off, not its Exchange plan'
        @(Get-LicensesWithPlanSwitchedOff -Ctx $ctx -Tenant @{ SkuData = $script:esSkuData } -Token 'EXCHANGEENTERPRISE').Count | Should -Be 0 -Because 'no per-licence map: every caller keeps its wording'
    }
    It 'Get-SwitchedOffPlanClause names the licence and the plan, in the singular and the plural' {
        Get-SwitchedOffPlanClause -Skus @('ENTERPRISEPACK') -Token 'EXCHANGEENTERPRISE' | Should -BeExactly 'The held Office 365 E3 has its Exchange Online (Plan 2) plan switched off for this account'
        Get-SwitchedOffPlanClause -Skus @('ENTERPRISEPACK', 'SPE_E5') -Token 'EXCHANGEENTERPRISE' | Should -BeExactly 'The held Office 365 E3 and Microsoft 365 E5 have their Exchange Online (Plan 2) plans switched off for this account'
        Get-SwitchedOffPlanClause -Skus @() -Token 'EXCHANGEENTERPRISE' | Should -BeExactly ''
    }
    It '010 says to switch the plan back on before an inactive mailbox, instead of offering an upgrade to the suite held' {
        foreach ($c in @(@{ Shape = 'disabledHoldDisE3Exchange'; Sku = 'ENTERPRISEPACK'; Name = 'Office 365 E3' }, @{ Shape = 'disabledHoldDisE5Exchange'; Sku = 'SPE_E5'; Name = 'Microsoft 365 E5' })) {
            $rec = @((Invoke-EsGridSeat -Shape $c.Shape -Skus @($c.Sku)) | Where-Object { $_.Tag -eq 'INACTIVE_HOLD' })
            $rec.Count | Should -Be 1
            $rec[0].Text | Should -BeLike "Account is disabled and on litigation hold. The held $($c.Name) has its Exchange Online (Plan 2) plan switched off for this account. That plan provides Litigation Hold, *"
            $rec[0].Text | Should -BeLike '*Option 1: switching that plan back on restores eligibility*'
            $rec[0].Text | Should -Not -BeLike '*upgrading*'
            $rec[0].Confidence | Should -Be 'Review'
            $old = @((Invoke-EsGridSeat -Shape $c.Shape -Skus @($c.Sku) -NoLicenseMap) | Where-Object { $_.Tag -eq 'INACTIVE_HOLD' })
            $old[0].Text | Should -BeLike '*includes Exchange Online Plan 1 with Exchange Online Archiving*' -Because "CONTROL: master read the plans carried through the switched-off plan as live ($($c.Sku))"
            $old[0].Confidence | Should -Be $(if ($c.Sku -eq 'SPE_E5') { 'Review' } else { 'High' }) -Because 'a quiet E5 asks to verify the number first (finding 32)'
        }
    }
    It '010 keeps the inactive-mailbox path when another licence still has its Exchange Online (Plan 2) plan on' {
        # PR #335 review: the flat set read the suite's switched-off Plan 2 as off on every licence,
        # so a live standalone Plan 2 -- or a live Microsoft 365 E5 -- read as no hold-capable licence.
        foreach ($c in @(
            @{ Skus = @('ENTERPRISEPACK', 'EXCHANGEENTERPRISE'); Says = '*The account holds an Exchange Online Plan 2 entitlement, which supports Litigation Hold*' }
            @{ Skus = @('SPE_E5', 'ENTERPRISEPACK'); Says = '*qualifying Enterprise / Education / Government subscription*'; Off = @{ ENTERPRISEPACK = @('EXCHANGE_S_ENTERPRISE') } }
            # A suite with a DIFFERENT plan off has a per-licence entry of its own; its Plan 2 is still on.
            @{ Skus = @('SPE_E3'); Says = '*qualifying Enterprise / Education / Government subscription*'; Off = @{ SPE_E3 = @('AAD_PREMIUM') } }
        )) {
            $off = if ($c.ContainsKey('Off')) { $c.Off } else { @{ ENTERPRISEPACK = @('EXCHANGE_S_ENTERPRISE') } }
            $rec = @((Invoke-EsGridSeat -Traits @('disabled', 'hold') -Skus $c.Skus -ExtraOff $off) | Where-Object { $_.Tag -eq 'INACTIVE_HOLD' })
            $rec.Count | Should -Be 1
            $rec[0].Confidence | Should -Be $(if ($c.Skus -contains 'SPE_E5') { 'Review' } else { 'High' }) -Because ($c.Skus -join '+')
            $rec[0].Text | Should -BeLike $c.Says
            $rec[0].Text | Should -Not -BeLike '*switched off*'
        }
        $alone = @((Invoke-EsGridSeat -Traits @('disabled', 'hold') -Skus @('ENTERPRISEPACK') -ExtraOff @{ ENTERPRISEPACK = @('EXCHANGE_S_ENTERPRISE') }) | Where-Object { $_.Tag -eq 'INACTIVE_HOLD' })
        $alone[0].Confidence | Should -Be 'Review' -Because 'CONTROL: with nothing else providing Plan 2 the suite''s switched-off plan decides'
    }
    It 'Get-SwitchedOffPlanClause does not name a standalone twice' {
        Get-SwitchedOffPlanClause -Skus @('EXCHANGEENTERPRISE') -Token 'EXCHANGEENTERPRISE' | Should -BeExactly 'The held Exchange Online (Plan 2) has its plan switched off for this account'
    }
    It '010''s archive arm says why the suite no longer licenses the archive' {
        $rec = @((Invoke-EsGridSeat -Shape 'disabledSharedArchiveDisE3Exchange' -Skus @('ENTERPRISEPACK', 'EXCHANGEARCHIVE_ADDON')) | Where-Object { $_.Tag -eq 'DISABLED_SHARED_MAILBOX' })
        $rec.Count | Should -Be 1
        $rec[0].Text | Should -BeLike '*The held Office 365 E3 has its Exchange Online (Plan 2) plan switched off for this account, so it does not license the archive as assigned.'
        $rec[0].Text | Should -BeLike '*The Exchange Online Archiving for Exchange Online it holds licenses that archive.*' -Because 'the live add-on is the archive licence'
        $twin = @((Invoke-EsGridSeat -Shape 'disabledSharedArchive' -Skus @('ENTERPRISEPACK', 'EXCHANGEARCHIVE_ADDON')) | Where-Object { $_.Tag -eq 'DISABLED_SHARED_MAILBOX' })
        $twin[0].Text | Should -Not -BeLike '*switched off*' -Because 'CONTROL: with every plan on nothing is switched off'
    }
    It '010''s archive option compares only the mailbox licences that host the mailbox' {
        # 2026-10-04 (#333 with the per-licence set): beside archive add-ons alone, 010's option
        # adds the held mailbox licences to what it compares against -- only those whose own
        # mailbox plan is live. Office 365 E3 with its Exchange Online (Plan 2) plan off hosts
        # nothing the option would replace; the Microsoft 365 F3 beside it does.
        $rec = @((Invoke-EsGridSeat -Shape 'disabledSharedArchiveDisE3Exchange' -Skus @('SPE_F1', 'ENTERPRISEPACK', 'EXCHANGEARCHIVE_ADDON')) | Where-Object { $_.Tag -eq 'DISABLED_SHARED_MAILBOX' })
        $rec.Count | Should -Be 1
        $delta = ([decimal](Get-SkuMonthlyPrice 'SPE_F1') - [decimal](Get-SkuMonthlyPrice 'EXCHANGESTANDARD')).ToString('N2', [cultureinfo]::InvariantCulture)
        $rec[0].Text | Should -Match ([regex]::Escape("about $([char]0x20AC)$delta/mo less than the Microsoft 365 F3 and Exchange Online Archiving for Exchange Online it holds.") + '$')
        $rec[0].Text | Should -Not -Match 'less than the [^.]*Office 365 E3' -Because 'E3 with its mailbox plan off is not compared against'
        $rec[0].Savings | Should -Be 0
    }
    It '010''s archive option does not count a standalone Plan 1 or Plan 2 whose own plan is off' {
        # cubic P2 on #333 (2026-10-04): a licence's own part of the set keeps its part number even
        # with its plan off, and a standalone Exchange Online plan IS its token -- so the host check
        # also reads that licence's switched-off plans.
        $delta = ([decimal](Get-SkuMonthlyPrice 'SPE_F1') - [decimal](Get-SkuMonthlyPrice 'EXCHANGESTANDARD')).ToString('N2', [cultureinfo]::InvariantCulture)
        $f3Only = [regex]::Escape("about $([char]0x20AC)$delta/mo less than the Microsoft 365 F3 and Exchange Online Archiving for Exchange Online it holds.") + '$'
        foreach ($c in @(
            @{ Plan = 'EXCHANGEENTERPRISE'; Off = 'EXCHANGE_S_ENTERPRISE' },
            @{ Plan = 'EXCHANGESTANDARD'; Off = 'EXCHANGE_S_STANDARD' }
        )) {
            $rec = @((Invoke-EsGridSeat -Shape 'disabledSharedArchive' -Skus @('SPE_F1', $c.Plan, 'EXCHANGEARCHIVE_ADDON') -ExtraOff @{ $c.Plan = @($c.Off) }) | Where-Object { $_.Tag -eq 'DISABLED_SHARED_MAILBOX' })
            $rec.Count | Should -Be 1 -Because $c.Plan
            $rec[0].Text | Should -Match $f3Only -Because "$($c.Plan) with its own plan off hosts no mailbox"
        }
        $alone = @((Invoke-EsGridSeat -Shape 'disabledSharedArchive' -Skus @('EXCHANGEENTERPRISE', 'EXCHANGEARCHIVE_ADDON') -ExtraOff @{ EXCHANGEENTERPRISE = @('EXCHANGE_S_ENTERPRISE') }) | Where-Object { $_.Tag -eq 'DISABLED_SHARED_MAILBOX' })
        $alone[0].Text | Should -BeLike '*so it does not license the archive as assigned.' -Because 'with no live mailbox licence the add-on alone is compared, and no cheaper option exists'
    }
    It '170 names the switched-off plan instead of an upgrade to Plan 2' {
        $rec = @((Invoke-EsGridSeat -Shape 'exMeasuredNearQuotaDisE3Exchange' -Skus @('ENTERPRISEPACK', 'EXCHANGESTANDARD')) | Where-Object { $_.Tag -eq 'MAILBOX_STORAGE' })
        $rec.Count | Should -Be 1
        $rec[0].Text | Should -BeLike '*Mail flow stops at 50 GB. The held Office 365 E3 has its Exchange Online (Plan 2) plan switched off for this account. Adding Exchange Online Archiving or switching that plan back on may be worth considering.'
        $rec[0].Text | Should -Not -BeLike '*upgrading*'
        $p1 = @((Invoke-EsGridSeat -Shape 'exMeasuredNearQuota' -Skus @('EXCHANGESTANDARD')) | Where-Object { $_.Tag -eq 'MAILBOX_STORAGE' })
        $p1[0].Text | Should -BeLike '*or upgrading to Plan 2 may be worth considering.' -Because 'CONTROL: Plan 1 alone keeps the upgrade advice'
    }
}
