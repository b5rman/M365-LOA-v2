# RetainedArchiveAddOn.Tests.ps1 -- a held frontline compliance add-on is an archive the
# retained-entitlement reader and the Kiosk downgrade count (2026-10-03).
#
# Microsoft 365 F5 Compliance, F5 Security + Compliance and Security and Compliance for Firstline
# Workers carry EXCHANGE_S_ARCHIVE_ADDON -- the plan the Exchange Online Archiving add-on carries --
# and no Exchange mailbox plan (Microsoft Learn, "Product names and service plan identifiers for
# licensing", read 2026-10-03); their catalogue rows carry EXCHANGE_ARCHIVE since that day.
# Helpers' Get-RetainedArchiveEntitlement and 205-ExchangeKiosk recognised the archive only through
# the add-on's part number, so beside one of these three a Kiosk downgrade priced a NEW archiving
# add-on and booked nothing, and 170 read a Plan 1 archive against the 50 GB native reference.
# Test-SkuIsArchiveAddOn is the one predicate both readers now ask.
#
# Seats are built as tests/FrontlineComplianceArchive.Tests.ps1 builds them: the per-user disabled
# set from Microsoft plan names through SkuInventory's own helpers, EffectiveSkuSet filtered against
# it the way UserContext.psm1 does, and the full scenario set through Invoke-Scenarios. Seat values
# follow tools/SeatSweep.Grid.psd1. Every fixture is synthetic (contoso.com).
using module ..\modules\Classes.psm1

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
    $script:raSku = Import-Module "$PSScriptRoot\..\modules\SkuInventory.psm1" -Force -DisableNameChecking -PassThru
    $script:raSkuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
    $script:raScenarios = @(Import-Scenarios -Path "$PSScriptRoot\..\scenarios")
    $script:raKioskDef = @($script:raScenarios | Where-Object { $_.Tag -eq 'EXO_KIOSK' })[0]
    $script:raUpn = 'retained-archive@contoso.com'
    # Microsoft's plan names on every licence these seats hold -- the plans that matter here only.
    $script:raCarried = @{
        'SPE_F5_COMP'                      = @('EXCHANGE_S_ARCHIVE_ADDON')
        'SPE_F5_SECCOMP'                   = @('EXCHANGE_S_ARCHIVE_ADDON')
        'M365_SECURITY_COMPLIANCE_FOR_FLW' = @('EXCHANGE_S_ARCHIVE_ADDON')
        'EXCHANGEARCHIVE_ADDON'            = @('EXCHANGE_S_ARCHIVE_ADDON')
        'EXCHANGESTANDARD'                 = @('EXCHANGE_S_STANDARD')
        'SPE_F1'                           = @('EXCHANGE_S_DESKLESS')
    }

    # The per-user disabled set, or with -PerLicense the same plans per held licence (SkuInventory's
    # UserLicenseOffTokensMap, PR #326).
    function script:Get-RaDisabledSet {
        param([string[]]$Skus, [hashtable]$Off, [switch]$PerLicense)
        $plans = @{}; $parts = @{}; $names = [System.Collections.Generic.List[string]]::new()
        foreach ($s in $Skus) {
            $plans[$s] = @(foreach ($n in @($script:raCarried[$s])) { if ($n) { [PSCustomObject]@{ ServicePlanId = $n; ServicePlanName = $n } } })
            $parts[$s] = $s
            foreach ($n in @($script:raCarried[$s])) { if ($n) { $names.Add($n) } }
        }
        $map = & $script:raSku { param($N, $S) Get-LoaPlanNameToStringIdMap -ServicePlanNames $N -SuiteIncludes $S } $names.ToArray() $script:raSkuData.SuiteIncludes
        $assigned = @(foreach ($s in $Skus) { @{ skuId = $s; disabledPlans = @(if ($Off.ContainsKey($s)) { $Off[$s] }) } })
        if ($PerLicense) {
            return (& $script:raSku { param($A, $P, $M, $I, $S) Get-LoaUserLicenseOffTokenMap -AssignedLicenses $A -SkuIdToServicePlans $P -PlanNameToStringId $M -SkuIdToPartNumber $I -SuiteIncludes $S } $assigned $plans $map $parts $script:raSkuData.SuiteIncludes)
        }
        $set = & $script:raSku { param($A, $P, $M, $I, $S) Get-LoaUserDisabledPlanSet -AssignedLicenses $A -SkuIdToServicePlans $P -PlanNameToStringId $M -SkuIdToPartNumber $I -SuiteIncludes $S } $assigned $plans $map $parts $script:raSkuData.SuiteIncludes
        return , $set
    }

    function script:New-RaSeat {
        param([string[]]$Skus, [hashtable]$Off = @{}, [hashtable]$Traits = @{})
        $set = Get-RaDisabledSet -Skus $Skus -Off $Off
        $byLicense = Get-RaDisabledSet -Skus $Skus -Off $Off -PerLicense
        $ctx = [UserContext]::new()
        $base = @{
            UPN = $script:raUpn; IsLicensed = $true; IsAccountEnabled = $true; SignInDataLoaded = $true
            LastSignIn = '2025-03-01'; DaysSinceSignIn = 10; CaPolicies = ''; RiskPolicies = ''; MdoPolicyCoverage = ''
            MailboxType = 'UserMailbox'; MailboxLocation = 'Cloud'; MailboxSizeMB = 1500
            HasExchangeEntitlement = $true; HasTeamsEntitlement = $true; ForwardingTarget = ''
        }
        foreach ($k in $base.Keys) { $ctx.$k = $base[$k] }
        foreach ($k in $Traits.Keys) { $ctx.$k = $Traits[$k] }
        $ctx.SkuList = [string[]]$Skus
        $monthly = [decimal]0
        foreach ($s in $Skus) { $monthly += [decimal](Get-SkuMonthlyPrice $s) }
        $ctx.MonthlyCost = [math]::Round($monthly, 2); $ctx.AnnualCost = [math]::Round($monthly * 12, 2)
        $ctx.LicenseFriendly = ($Skus -join '+')
        # UserContext.psm1's build (Get-LoaEffectiveSkuSet): per licence, as the audit hands it the
        # user's entry only when a plan is off.
        $offEntry = $null
        if ($byLicense.Count -gt 0) { $offEntry = $byLicense }
        $ctx.EffectiveSkuSet = Get-LoaEffectiveSkuSet -SkuList $Skus -SuiteIncludes $script:raSkuData.SuiteIncludes -DisabledPlans $set -LicenseOffTokens $offEntry
        $ctx.Capabilities = Merge-UserCapabilities -SkuList $ctx.SkuList
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $map = @{}
        if ($set.Count -gt 0) { $map[$script:raUpn] = $set }
        $tenant = @{
            SkuData = $script:raSkuData; TenantFamily = 'Enterprise'
            AvailableData = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
            ReportPeriod = 'D90'; InactiveSignInDays = 30; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 0
            UserDisabledPlansMap = $map; ExoConnected = $true; CaDataLoaded = $true; ManagedDevicesLoaded = $true
            ComplianceData = @{}; E1ToBasicEligible = $true; E3ToBpEligible = $true; AppsEntToBizEligible = $true
            BusinessFamilyConsumed = 0; Lookups = @{ Activations = @{} }; UserLicenseOffTokensMap = @{}
        }
        if ($byLicense.Count -gt 0) { $tenant.UserLicenseOffTokensMap[$script:raUpn] = $byLicense }
        return @{ Ctx = $ctx; Tenant = $tenant; Set = $set }
    }
    function script:Invoke-RaSeat {
        param([string[]]$Skus, [hashtable]$Off = @{}, [hashtable]$Traits = @{})
        $seat = New-RaSeat -Skus $Skus -Off $Off -Traits $Traits
        return @(Invoke-Scenarios -Scenarios $script:raScenarios -Context $seat.Ctx -TenantContext $seat.Tenant)
    }
    function script:Get-RaRec { param($Recs, [string]$Tag) return @($Recs | Where-Object { $_.Tag -eq $Tag }) }
    # 205 alone, with the earlier results a test hands it -- for the claim shapes a full run does not
    # produce on these stacks.
    function script:Invoke-RaKiosk {
        param([string[]]$Skus, [hashtable]$Traits, [object[]]$Prior = @(), [hashtable]$Off = @{})
        $seat = New-RaSeat -Skus $Skus -Off $Off -Traits $Traits
        # Not $prior: PowerShell names are case-insensitive, so it would overwrite -Prior.
        $priorMap = [System.Collections.Generic.Dictionary[string, System.Collections.Generic.List[Recommendation]]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($p in $Prior) {
            if (-not $priorMap.ContainsKey($p.Tag)) { $priorMap[$p.Tag] = [System.Collections.Generic.List[Recommendation]]::new() }
            $priorMap[$p.Tag].Add($p)
        }
        return (& $script:raKioskDef.Evaluate $seat.Ctx $priorMap $seat.Tenant)
    }
    function script:Join-RaTraits { $h = @{}; foreach ($t in $args) { foreach ($k in $t.Keys) { $h[$k] = $t[$k] } }; return $h }

    # Trait values, as tools/SeatSweep.Grid.psd1 spells them: exchangeRows + webOnly (+ archive).
    $script:raExchangeWeb = @{ Mailbox = @{ 'User Principal Name' = $script:raUpn }; Email = @{ 'User Principal Name' = $script:raUpn }; EmailIntensity = 'Low'
                               HasTeamsEntitlement = $false; UsesWeb = $true; M365App = $true; EmailSend = 20; EmailReceive = 80; EmailTotal = 100; HasAnyActivity = $true }
    $script:raEmailRowsOnly = @{ Mailbox = @{ 'User Principal Name' = $script:raUpn }; Email = @{ 'User Principal Name' = $script:raUpn }; EmailIntensity = 'Low'
                                 HasTeamsEntitlement = $false; EmailSend = 50; EmailReceive = 100; EmailTotal = 150; HasAnyActivity = $true }
    $script:raKioskArchive = Join-RaTraits $script:raExchangeWeb @{ HasArchiveMailbox = $true; ArchiveStatus = 'Active'; ArchiveSizeMB = 1536 }
    $script:raOff = @{ 'SPE_F5_COMP' = @('EXCHANGE_S_ARCHIVE_ADDON') }
    $script:raEntitlementTenant = { param([string[]]$Disabled = @()) @{ SkuData = $script:raSkuData; UserDisabledPlansMap = @{ $script:raUpn = [string[]]$Disabled } } }
    $script:raEntitlementCtx = [PSCustomObject]@{ UPN = $script:raUpn }
}

Describe 'Retained archive add-on -- Test-SkuIsArchiveAddOn names the licences that add the archive to another licence''s mailbox' {
    It 'is exported from Helpers' {
        (Get-Module Helpers).ExportedFunctions.ContainsKey('Test-SkuIsArchiveAddOn') | Should -BeTrue
    }

    It 'the archiving add-on''s part number answers yes, with the catalogue and without one' {
        Test-SkuIsArchiveAddOn -Sku 'EXCHANGEARCHIVE_ADDON' -SkuData $script:raSkuData | Should -BeTrue
        Test-SkuIsArchiveAddOn -Sku 'EXCHANGEARCHIVE_ADDON' -SkuData @{} | Should -BeTrue -Because 'the add-on has no catalogue row; its part number is the statement'
    }

    It '<_>: its row carries the archive and no mailbox plan, so it answers yes' -ForEach @('SPE_F5_COMP', 'SPE_F5_SECCOMP', 'M365_SECURITY_COMPLIANCE_FOR_FLW', 'PURVIEW_SUITE_FLW') {
        $script:raSkuData.SuiteIncludes[$_] | Should -Contain 'EXCHANGE_ARCHIVE' -Because 'non-vacuity: the catalogue row the answer rests on'
        Test-SkuIsArchiveAddOn -Sku $_ -SkuData $script:raSkuData | Should -BeTrue
    }

    It 'across the catalogue exactly five spellings answer yes: the add-on, the three frontline compliance add-ons and the Purview Suite FLW (F5 Compliance renamed, 2026-10-14)' {
        $spellings = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($k in @($script:raSkuData.SuiteIncludes.Keys) + @($script:raSkuData.FriendlyNames.Keys)) { [void]$spellings.Add([string]$k) }
        $spellings.Count | Should -BeGreaterThan 500 -Because 'non-vacuity: the census walks the whole catalogue'
        $yes = @($spellings | Where-Object { Test-SkuIsArchiveAddOn -Sku $_ -SkuData $script:raSkuData } | Sort-Object)
        $yes | Should -Be @('EXCHANGEARCHIVE_ADDON', 'M365_SECURITY_COMPLIANCE_FOR_FLW', 'PURVIEW_SUITE_FLW', 'SPE_F5_COMP', 'SPE_F5_SECCOMP')
    }

    It 'CONTROL: Exchange Online (Plan 2), whose row is the archive alone, is a mailbox plan, not an add-on' {
        @($script:raSkuData.SuiteIncludes['EXCHANGEENTERPRISE']) | Should -Be @('EXCHANGE_ARCHIVE') -Because 'non-vacuity: only the part-number rule can tell it apart'
        Test-SkuIsArchiveAddOn -Sku 'EXCHANGEENTERPRISE' -SkuData $script:raSkuData | Should -BeFalse
    }

    It 'CONTROL: the Exchange Server archive and a mailbox licence that carries the archive are not add-ons' {
        Test-SkuIsArchiveAddOn -Sku 'EXCHANGEARCHIVE' -SkuData $script:raSkuData | Should -BeFalse
        $script:raSkuData.SuiteIncludes['SPB'] | Should -Contain 'EXCHANGE_ARCHIVE'
        Test-SkuIsArchiveAddOn -Sku 'SPB' -SkuData $script:raSkuData | Should -BeFalse
        Test-SkuIsArchiveAddOn -Sku 'SPE_E3' -SkuData $script:raSkuData | Should -BeFalse
    }

    It 'CONTROL: the security-only F5 add-on and Microsoft 365 F3 carry no archive' {
        Test-SkuIsArchiveAddOn -Sku 'SPE_F5_SEC' -SkuData $script:raSkuData | Should -BeFalse
        Test-SkuIsArchiveAddOn -Sku 'SPE_F1' -SkuData $script:raSkuData | Should -BeFalse
    }

    It 'a row with the archive beside any other Exchange plan -- Kiosk included -- belongs to a mailbox licence' {
        $data = @{ SuiteIncludes = @{ 'ZZ_KIOSK_ARCHIVE' = @('EXCHANGEDESKLESS', 'EXCHANGE_ARCHIVE'); 'ZZ_ARCHIVE_ONLY' = @('ATP_ENTERPRISE', 'EXCHANGE_ARCHIVE') } }
        Test-SkuIsArchiveAddOn -Sku 'ZZ_KIOSK_ARCHIVE' -SkuData $data | Should -BeFalse
        Test-SkuIsArchiveAddOn -Sku 'ZZ_ARCHIVE_ONLY' -SkuData $data | Should -BeTrue -Because 'CONTROL: the same row without the Kiosk plan is an add-on'
    }

    It 'zero-width characters and spaces around a spelling do not change the answer' {
        Test-SkuIsArchiveAddOn -Sku ("SPE_F5_COMP" + [char]0x200B) -SkuData $script:raSkuData | Should -BeTrue
        Test-SkuIsArchiveAddOn -Sku ([char]0xFEFF + ' EXCHANGEARCHIVE_ADDON ') -SkuData $script:raSkuData | Should -BeTrue
    }

    It 'fails closed: a blank spelling, a catalogue without rows, a spelling with no row of its own' {
        Test-SkuIsArchiveAddOn -Sku '' -SkuData $script:raSkuData | Should -BeFalse
        Test-SkuIsArchiveAddOn -Sku $null -SkuData $script:raSkuData | Should -BeFalse
        Test-SkuIsArchiveAddOn -Sku 'SPE_F5_COMP' -SkuData @{ FriendlyNames = @{} } | Should -BeFalse
        Test-SkuIsArchiveAddOn -Sku 'ZZ_NO_ROW' -SkuData $script:raSkuData | Should -BeFalse
    }
}

Describe 'Retained archive add-on -- Test-LicenseArchivePlanOff reads which held licence has its own archive plan off' {
    BeforeAll {
        $script:raOffSet = { param([string[]]$Spellings) $h = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase); foreach ($s in $Spellings) { [void]$h.Add($s) }; return , $h }
        $script:raOffTenant = { param([hashtable]$ByLicense) @{ UserLicenseOffTokensMap = @{ $script:raUpn = $ByLicense } } }
    }

    It 'is exported from Helpers' {
        (Get-Module Helpers).ExportedFunctions.ContainsKey('Test-LicenseArchivePlanOff') | Should -BeTrue
    }

    It 'the licence''s own off set carrying the archive -- as the token or as Microsoft''s plan name -- answers yes' {
        $token = & $script:raOffTenant @{ 'SPE_F5_COMP' = (& $script:raOffSet @('EXCHANGE_ARCHIVE')) }
        Test-LicenseArchivePlanOff -Ctx $script:raEntitlementCtx -Tenant $token -Sku 'SPE_F5_COMP' | Should -BeTrue
        $plan = & $script:raOffTenant @{ 'SPE_F5_COMP' = (& $script:raOffSet @('EXCHANGE_S_ARCHIVE_ADDON')) }
        Test-LicenseArchivePlanOff -Ctx $script:raEntitlementCtx -Tenant $plan -Sku 'SPE_F5_COMP' | Should -BeTrue
    }

    It 'another licence''s archive off, or this licence''s other plans off, answers no' {
        $other = & $script:raOffTenant @{ 'EXCHANGEARCHIVE_ADDON' = (& $script:raOffSet @('EXCHANGE_S_ARCHIVE_ADDON', 'EXCHANGE_ARCHIVE')) }
        Test-LicenseArchivePlanOff -Ctx $script:raEntitlementCtx -Tenant $other -Sku 'SPE_F5_COMP' | Should -BeFalse
        Test-LicenseArchivePlanOff -Ctx $script:raEntitlementCtx -Tenant $other -Sku 'EXCHANGEARCHIVE_ADDON' | Should -BeTrue -Because 'CONTROL: the same map answers yes for the licence it names'
        $mailbox = & $script:raOffTenant @{ 'SPE_F5_COMP' = (& $script:raOffSet @('INFORMATION_PROTECTION_COMPLIANCE')) }
        Test-LicenseArchivePlanOff -Ctx $script:raEntitlementCtx -Tenant $mailbox -Sku 'SPE_F5_COMP' | Should -BeFalse
    }

    It 'answers no without positive evidence: no map, no entry for the user, a blank spelling' {
        Test-LicenseArchivePlanOff -Ctx $script:raEntitlementCtx -Tenant @{} -Sku 'SPE_F5_COMP' | Should -BeFalse
        Test-LicenseArchivePlanOff -Ctx $script:raEntitlementCtx -Tenant @{ UserLicenseOffTokensMap = @{} } -Sku 'SPE_F5_COMP' | Should -BeFalse
        $someoneElse = @{ UserLicenseOffTokensMap = @{ 'other@contoso.com' = @{ 'SPE_F5_COMP' = (& $script:raOffSet @('EXCHANGE_ARCHIVE')) } } }
        Test-LicenseArchivePlanOff -Ctx $script:raEntitlementCtx -Tenant $someoneElse -Sku 'SPE_F5_COMP' | Should -BeFalse
        $token = & $script:raOffTenant @{ 'SPE_F5_COMP' = (& $script:raOffSet @('EXCHANGE_ARCHIVE')) }
        Test-LicenseArchivePlanOff -Ctx $script:raEntitlementCtx -Tenant $token -Sku '' | Should -BeFalse
    }
}

Describe 'Retained archive add-on -- Get-RetainedArchiveEntitlement counts the add-on''s archive' {
    It '<_> alone: a verified modern archive provider that hosts no mailbox' -ForEach @('SPE_F5_COMP', 'SPE_F5_SECCOMP', 'M365_SECURITY_COMPLIANCE_FOR_FLW') {
        $e = Get-RetainedArchiveEntitlement -Ctx $script:raEntitlementCtx -Tenant (& $script:raEntitlementTenant) -RetainedSkus @($_) -SkuData $script:raSkuData
        $e.HasModernEoa | Should -BeTrue
        $e.Verified | Should -BeTrue
        $e.State | Should -BeExactly 'None' -Because 'an archive add-on cannot host the mailbox by itself, exactly like the archiving add-on'
        $e.ProviderSkus | Should -Be @($_)
    }

    It 'beside an enabled Exchange Online (Plan 1): the expanded archive, both providers named' {
        $e = Get-RetainedArchiveEntitlement -Ctx $script:raEntitlementCtx -Tenant (& $script:raEntitlementTenant) -RetainedSkus @('EXCHANGESTANDARD', 'SPE_F5_COMP') -SkuData $script:raSkuData
        $e.State | Should -BeExactly 'Expanded'
        $e.Verified | Should -BeTrue
        $e.HasPlan1 | Should -BeTrue
        $e.HasModernEoa | Should -BeTrue
        $e.HasExpandedArchive | Should -BeTrue
        $e.ProviderSkus | Should -Be @('EXCHANGESTANDARD', 'SPE_F5_COMP')
    }

    It 'beside Plan 1 and Microsoft 365 F3: the aggregate stays Unknown (F3 is unplaceable) while Plan 1 and the expanded archive stay proved' {
        $e = Get-RetainedArchiveEntitlement -Ctx $script:raEntitlementCtx -Tenant (& $script:raEntitlementTenant) -RetainedSkus @('SPE_F1', 'EXCHANGESTANDARD', 'SPE_F5_COMP') -SkuData $script:raSkuData
        $e.State | Should -BeExactly 'Unknown'
        $e.HasPlan1 | Should -BeTrue
        $e.HasModernEoa | Should -BeTrue
        $e.HasExpandedArchive | Should -BeTrue
    }

    It 'with its archive plan switched off it provides nothing, and the entitlement is unresolved' {
        $e = Get-RetainedArchiveEntitlement -Ctx $script:raEntitlementCtx -Tenant (& $script:raEntitlementTenant @('EXCHANGE_ARCHIVE')) -RetainedSkus @('EXCHANGESTANDARD', 'SPE_F5_COMP') -SkuData $script:raSkuData
        $e.HasModernEoa | Should -BeFalse
        $e.HasExpandedArchive | Should -BeFalse
        $e.HasPlan1 | Should -BeTrue
        $e.State | Should -BeExactly 'Unknown'
    }

    It 'its OWN archive plan off beside a live archiving add-on: the per-user set shows the archive on, the per-licence map withholds the credit' {
        # The archiving add-on keeps the archive live, so the per-user set carries the plan name only.
        $own = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($s in @('EXCHANGE_S_ARCHIVE_ADDON', 'EXCHANGE_ARCHIVE')) { [void]$own.Add($s) }
        $tenant = @{ SkuData = $script:raSkuData; UserDisabledPlansMap = @{ $script:raUpn = [string[]]@('EXCHANGE_S_ARCHIVE_ADDON') }
                     UserLicenseOffTokensMap = @{ $script:raUpn = @{ 'SPE_F5_COMP' = $own } } }
        $e = Get-RetainedArchiveEntitlement -Ctx $script:raEntitlementCtx -Tenant $tenant -RetainedSkus @('EXCHANGESTANDARD', 'SPE_F5_COMP') -SkuData $script:raSkuData
        $e.HasModernEoa | Should -BeFalse
        $e.HasExpandedArchive | Should -BeFalse
        $e.HasPlan1 | Should -BeTrue
        # CONTROL: without the per-licence map the per-user set alone credits it, as every caller read it before.
        $flat = @{ SkuData = $script:raSkuData; UserDisabledPlansMap = @{ $script:raUpn = [string[]]@('EXCHANGE_S_ARCHIVE_ADDON') } }
        (Get-RetainedArchiveEntitlement -Ctx $script:raEntitlementCtx -Tenant $flat -RetainedSkus @('EXCHANGESTANDARD', 'SPE_F5_COMP') -SkuData $script:raSkuData).HasModernEoa |
            Should -BeTrue
        # Deliberate: the archiving add-on keeps the per-user reading it always had.
        $addOnOff = @{ SkuData = $script:raSkuData; UserDisabledPlansMap = @{ $script:raUpn = [string[]]@('EXCHANGE_S_ARCHIVE_ADDON') }
                       UserLicenseOffTokensMap = @{ $script:raUpn = @{ 'EXCHANGEARCHIVE_ADDON' = $own } } }
        (Get-RetainedArchiveEntitlement -Ctx $script:raEntitlementCtx -Tenant $addOnOff -RetainedSkus @('EXCHANGESTANDARD', 'EXCHANGEARCHIVE_ADDON') -SkuData $script:raSkuData).HasModernEoa |
            Should -BeTrue
    }

    It 'CONTROL: the security-only F5 add-on beside Plan 1 provides no archive' {
        $e = Get-RetainedArchiveEntitlement -Ctx $script:raEntitlementCtx -Tenant (& $script:raEntitlementTenant) -RetainedSkus @('EXCHANGESTANDARD', 'SPE_F5_SEC') -SkuData $script:raSkuData
        $e.HasModernEoa | Should -BeFalse
        $e.HasExpandedArchive | Should -BeFalse
        $e.State | Should -BeExactly 'Unknown'
    }
}

# Rebaselined 2026-11-01 (Kiosk already held, tests/KioskAlreadyHeld.Tests.ps1): Microsoft 365 F3 (SPE_F1) carries an
# Exchange Online Kiosk, so on every SPE_F1 + Plan 1 seat below 205 removes the Plan 1 and books its whole price (42.00)
# -- less an archiving add-on bought to keep an archive -- instead of pricing a second Kiosk (21.24). Microsoft 365 F1
# (M365_F1) carries no Kiosk, so its seats keep the purchase path and are the controls.
Describe 'Retained archive add-on -- 205 keeps the held add-on in the Kiosk target (a held Kiosk provider since 2026-11-01)' {
    BeforeAll {
        $script:ra205 = @{}
        foreach ($addOn in @('SPE_F5_COMP', 'SPE_F5_SECCOMP', 'M365_SECURITY_COMPLIANCE_FOR_FLW')) {
            $script:ra205[$addOn] = Get-RaRec (Invoke-RaSeat -Skus @('SPE_F1', 'EXCHANGESTANDARD', $addOn) -Traits $script:raKioskArchive) 'EXO_KIOSK'
        }
        # The purchase-path control: Microsoft 365 F1 carries no Kiosk (and no mailbox), so a Kiosk is still priced.
        $script:ra205F1 = Get-RaRec (Invoke-RaSeat -Skus @('M365_F1', 'EXCHANGESTANDARD', 'SPE_F5_COMP') -Traits $script:raKioskArchive) 'EXO_KIOSK'
        $script:ra205Off = Get-RaRec (Invoke-RaSeat -Skus @('SPE_F1', 'EXCHANGESTANDARD', 'SPE_F5_COMP') -Off $script:raOff -Traits $script:raKioskArchive) 'EXO_KIOSK'
        $script:ra205Sec = Get-RaRec (Invoke-RaSeat -Skus @('SPE_F1', 'EXCHANGESTANDARD', 'SPE_F5_SEC') -Traits $script:raKioskArchive) 'EXO_KIOSK'
        # The same security-only add-on beside Microsoft 365 F1: no Kiosk is held, so the old target stands.
        $script:ra205SecF1 = Get-RaRec (Invoke-RaSeat -Skus @('M365_F1', 'EXCHANGESTANDARD', 'SPE_F5_SEC') -Traits $script:raKioskArchive) 'EXO_KIOSK'
        # On Microsoft 365 F3, as the F5 add-on seats are: F3 provides the Kiosk on both, so the two read the same branch.
        $script:ra205AddOnStack = Get-RaRec (Invoke-RaSeat -Skus @('SPE_F1', 'EXCHANGESTANDARD', 'EXCHANGEARCHIVE_ADDON') -Traits $script:raKioskArchive) 'EXO_KIOSK'
        $script:ra205NoArchive = Get-RaRec (Invoke-RaSeat -Skus @('SPE_F1', 'EXCHANGESTANDARD', 'SPE_F5_COMP') -Traits $script:raExchangeWeb) 'EXO_KIOSK'
        # F5 Compliance's OWN archive plan off beside a live archiving add-on (the adversarial
        # review's shape): 070 puts the add-on forward, so F5 Compliance is the archive the Kiosk
        # target keeps -- once its plan is back on.
        $script:raOwnOffSkus = @('SPE_F1', 'EXCHANGESTANDARD', 'SPE_F5_COMP', 'EXCHANGEARCHIVE_ADDON')
        $script:ra205OwnOff = Invoke-RaSeat -Skus $script:raOwnOffSkus -Off $script:raOff -Traits $script:raKioskArchive
        # The mirror: the archiving add-on's own plan off beside a live F5 Compliance archive.
        $script:ra205AddOnOff = Invoke-RaSeat -Skus $script:raOwnOffSkus -Off @{ 'EXCHANGEARCHIVE_ADDON' = @('EXCHANGE_S_ARCHIVE_ADDON') } -Traits $script:raKioskArchive
    }

    It 'F5 Compliance''s own archive plan off beside a live archiving add-on that 070 puts forward: F5 Compliance is kept, and the card says to switch its plan back on' {
        $dup = Get-RaRec $script:ra205OwnOff 'DUPLICATE'
        $dup.Count | Should -Be 1 -Because 'non-vacuity: the archiving add-on is the copy an earlier card puts forward'
        @($dup[0].Metadata.FlaggedSkus) | Should -Be @('EXCHANGEARCHIVE_ADDON')
        $dup[0].Savings | Should -BeGreaterThan 0
        $kiosk = Get-RaRec $script:ra205OwnOff 'EXO_KIOSK'
        $kiosk.Count | Should -Be 1
        $kiosk[0].Savings | Should -Be ([decimal]42.00) -Because 'F3 provides the Kiosk, so the whole Plan 1 is booked (was 21.24 before 2026-11-01)'
        $kiosk[0].Text | Should -Match 'The retained Microsoft 365 F5 Compliance Add-on includes Exchange Online Archiving, so no separate archiving add-on is needed\. Its archive plan is switched off for this account, and switching it back on is what keeps the archive protected on Exchange Kiosk\.'
        $kiosk[0].Metadata.RequiredArchiveSkus | Should -Be @('SPE_F5_COMP')
    }

    It 'the mirror -- the archiving add-on''s own plan off beside a live F5 Compliance: F5 Compliance is kept, live, with nothing to switch on' {
        $kiosk = Get-RaRec $script:ra205AddOnOff 'EXO_KIOSK'
        $kiosk.Count | Should -Be 1
        $kiosk[0].Savings | Should -Be ([decimal]42.00) -Because 'was 21.24 before 2026-11-01'
        $kiosk[0].Text | Should -Match 'The retained Microsoft 365 F5 Compliance Add-on includes Exchange Online Archiving, so no separate archiving add-on is needed\. Savings: '
        $kiosk[0].Text | Should -Not -Match 'switched off'
    }

    It 'without the per-licence map, the per-user token alone still keeps a switched-off F5 Compliance and says to switch it on' {
        $seat = New-RaSeat -Skus @('SPE_F1', 'EXCHANGESTANDARD', 'SPE_F5_COMP') -Off $script:raOff -Traits $script:raKioskArchive
        @($seat.Set) | Should -Contain 'EXCHANGE_ARCHIVE' -Because 'non-vacuity: no other licence keeps the archive live, so the per-user set carries the token'
        $seat.Tenant.Remove('UserLicenseOffTokensMap')
        $prior = [System.Collections.Generic.Dictionary[string, System.Collections.Generic.List[Recommendation]]]::new([StringComparer]::OrdinalIgnoreCase)
        $rec = & $script:raKioskDef.Evaluate $seat.Ctx $prior $seat.Tenant
        $rec.Savings | Should -Be ([decimal]42.00) -Because 'was 21.24 before 2026-11-01: F3 provides the Kiosk'
        $rec.Text | Should -Match 'Its archive plan is switched off for this account, and switching it back on is what keeps the archive protected on Exchange Kiosk\.'
    }

    It 'the archiving add-on''s own plan off, the live F5 Compliance removed by an earlier card: the add-on is kept, and the card says to switch it on' {
        # No Microsoft 365 F3 on this stack, so the target still buys a Kiosk: EUR 21.24/yr.
        $claim = [Recommendation]::new()
        $claim.Tag = 'DUPLICATE'; $claim.Savings = 88.80; $claim.Tier = 2; $claim.Confidence = 'High'
        $claim.Metadata = @{ FlaggedSkus = [string[]]@('SPE_F5_COMP') }
        $rec = Invoke-RaKiosk -Skus @('EXCHANGESTANDARD', 'SPE_F5_COMP', 'EXCHANGEARCHIVE_ADDON') -Traits $script:raKioskArchive -Prior @($claim) `
            -Off @{ 'EXCHANGEARCHIVE_ADDON' = @('EXCHANGE_S_ARCHIVE_ADDON') }
        $rec.Savings | Should -Be ([decimal]21.24)
        $rec.Text | Should -Match 'The retained Exchange Online Archiving add-on remains separately licensed at .{1,12}/mo\. Its archive plan is switched off for this account, and switching it back on is what keeps the archive protected on Exchange Kiosk\.'
        $rec.Metadata.RequiredArchiveSkus | Should -Be @('EXCHANGEARCHIVE_ADDON')
    }

    It 'with both kept and no earlier claim, the live copy is the one named, whichever licence has its own plan off' {
        $f5Off = Invoke-RaKiosk -Skus $script:raOwnOffSkus -Traits $script:raKioskArchive -Off $script:raOff
        $f5Off.Text | Should -Match 'The retained Exchange Online Archiving add-on remains separately licensed at .{1,12}/mo\.'
        $f5Off.Text | Should -Not -Match 'switched off'
        $f5Off.Metadata.RequiredArchiveSkus | Should -Be @('EXCHANGEARCHIVE_ADDON')
        $addOnOff = Invoke-RaKiosk -Skus $script:raOwnOffSkus -Traits $script:raKioskArchive -Off @{ 'EXCHANGEARCHIVE_ADDON' = @('EXCHANGE_S_ARCHIVE_ADDON') }
        $addOnOff.Text | Should -Match 'The retained Microsoft 365 F5 Compliance Add-on includes Exchange Online Archiving, so no separate archiving add-on is needed\.'
        $addOnOff.Text | Should -Not -Match 'switched off'
        $addOnOff.Metadata.RequiredArchiveSkus | Should -Be @('SPE_F5_COMP')
    }

    It '<_> beside Plan 1 on Microsoft 365 F3, archive provisioned: F3''s own Kiosk is the target, no archiving add-on is bought and the whole Plan 1 is booked' -ForEach @('SPE_F5_COMP', 'SPE_F5_SECCOMP', 'M365_SECURITY_COMPLIANCE_FOR_FLW') {
        $r = $script:ra205[$_]
        $r.Count | Should -Be 1
        $r[0].Savings | Should -Be ([decimal]42.00) -Because 'was 21.24 (Plan 1 less a second Kiosk) before 2026-11-01'
        $r[0].Confidence | Should -BeExactly 'Medium'
        $r[0].Text | Should -Not -Match 'paired with Exchange Online Archiving'
        $r[0].Text | Should -Not -Match 'with Exchange Online Archiving at'
        $r[0].Text | Should -Not -Match 'Exchange Kiosk costs' -Because 'no Kiosk is priced where one is held'
        $r[0].Text | Should -Match 'This account already has Exchange Kiosk through its Microsoft 365 F3 license: moving the mailbox onto it and removing Exchange Plan 1 may be a better fit\.'
    }

    It 'the card names the held add-on and that it includes the archive -- not its price, not the archiving add-on' -ForEach @(
        @{ Sku = 'SPE_F5_COMP'; Name = 'Microsoft 365 F5 Compliance Add-on' }
        @{ Sku = 'SPE_F5_SECCOMP'; Name = 'Microsoft 365 F5 Security \+ Compliance Add-on' }
        @{ Sku = 'M365_SECURITY_COMPLIANCE_FOR_FLW'; Name = 'Microsoft 365 Security and Compliance for Firstline Workers' }
    ) {
        $text = $script:ra205[$Sku][0].Text
        $text | Should -Match "The retained $Name includes Exchange Online Archiving, so no separate archiving add-on is needed\. Savings: "
        $text | Should -Not -Match 'remains separately licensed'
        $text | Should -Not -Match 'Exchange Online Archiving add-on remains'
    }

    It 'the card''s metadata names the held add-on as the archive the target keeps' {
        $m = $script:ra205['SPE_F5_COMP'][0].Metadata
        $m.FlaggedSkus | Should -Be @('EXCHANGESTANDARD')
        $m.RequiredArchiveSkus | Should -Be @('SPE_F5_COMP')
        $m.ArchiveCapacityBasis | Should -BeExactly 'RetainedModernEoa'
    }

    It 'CONTROL (the purchase path): on Microsoft 365 F1, which carries no mailbox and no Kiosk, a Kiosk is still bought -- the Plan 1 to Kiosk saving' {
        $script:ra205F1.Count | Should -Be 1
        $script:ra205F1[0].Savings | Should -Be ([decimal]21.24)
        $script:ra205F1[0].Text | Should -Match 'Exchange Kiosk costs .{1,12}/mo as the replacement license'
        $script:ra205F1[0].Text | Should -Not -Match 'already has Exchange Kiosk'
        $script:ra205F1[0].Text | Should -Match 'The retained Microsoft 365 F5 Compliance Add-on includes Exchange Online Archiving'
    }

    It 'reads exactly like the archiving add-on stack, apart from the sentence naming the licence kept' {
        $script:ra205AddOnStack.Count | Should -Be 1
        $f5 = $script:ra205['SPE_F5_COMP'][0]
        $f5.Savings | Should -Be ([decimal]42.00)
        $f5.Savings | Should -Be $script:ra205AddOnStack[0].Savings
        $f5.Confidence | Should -Be $script:ra205AddOnStack[0].Confidence
        $script:ra205AddOnStack[0].Text | Should -Match 'The retained Exchange Online Archiving add-on remains separately licensed at .{1,12}/mo\.' -Because 'CONTROL: the add-on keeps its own wording and price'
    }

    It 'with the add-on''s archive plan switched off the saving stands, and the card says to switch it back on' {
        $script:ra205Off.Count | Should -Be 1
        $script:ra205Off[0].Savings | Should -Be ([decimal]42.00) -Because 'was 21.24 before 2026-11-01'
        $script:ra205Off[0].Text | Should -Match 'The retained Microsoft 365 F5 Compliance Add-on includes Exchange Online Archiving, so no separate archiving add-on is needed\. Its archive plan is switched off for this account, and switching it back on is what keeps the archive protected on Exchange Kiosk\.'
        $script:ra205Off[0].Metadata.RequiredArchiveSkus | Should -Be @('SPE_F5_COMP')
        $script:ra205['SPE_F5_COMP'][0].Text | Should -Not -Match 'switched off' -Because 'CONTROL: with the plan on, nothing is switched off'
    }

    It 'CONTROL: the security-only F5 add-on keeps no archive -- a new archiving add-on is priced beside F3''s Kiosk, and the Plan 1 less that add-on is booked' {
        # Plan 1 EUR 3.50/mo less Exchange Online Archiving EUR 2.60/mo = EUR 0.90/mo, 10.80/yr (was 0, a Review, before 2026-11-01).
        $script:ra205Sec.Count | Should -Be 1
        $script:ra205Sec[0].Savings | Should -Be ([decimal]10.80)
        $script:ra205Sec[0].Confidence | Should -BeExactly 'Medium'
        $script:ra205Sec[0].Text | Should -Match 'moving the mailbox onto it with Exchange Online Archiving at .{1,12}/mo and removing Exchange Plan 1 may be a better fit\.'
        $script:ra205Sec[0].Metadata.RequiredArchiveSkus | Should -Be @('EXCHANGEARCHIVE_ADDON')
        $script:ra205Sec[0].Metadata.ArchiveCapacityBasis | Should -BeExactly 'PurchasedModernEoa'
        # Without a held Kiosk (Microsoft 365 F1) Kiosk plus a new archiving add-on costs more than the Plan 1, so nothing is booked -- as before.
        $script:ra205SecF1.Count | Should -Be 1
        $script:ra205SecF1[0].Savings | Should -Be 0
        $script:ra205SecF1[0].Confidence | Should -BeExactly 'Review'
        $script:ra205SecF1[0].Text | Should -Match 'Exchange Kiosk paired with Exchange Online Archiving costs .{1,12}/mo as a complete archive-safe target'
    }

    It 'CONTROL: with no archive on the mailbox the add-on changes nothing -- F3''s Kiosk, the whole Plan 1 booked' {
        $script:ra205NoArchive.Count | Should -Be 1
        $script:ra205NoArchive[0].Savings | Should -Be ([decimal]42.00) -Because 'was 21.24 before 2026-11-01'
        $script:ra205NoArchive[0].Text | Should -Match 'moving the mailbox onto it and removing Exchange Plan 1 may be a better fit\. Savings: '
        $script:ra205NoArchive[0].Text | Should -Not -Match 'retained'
    }

    It 'an earlier card that books removing the add-on takes it out of the target: a new archiving add-on is priced beside F3''s Kiosk' {
        $claim = [Recommendation]::new()
        $claim.Tag = 'DUPLICATE'; $claim.Savings = 88.80; $claim.Tier = 2; $claim.Confidence = 'High'
        $claim.Metadata = @{ FlaggedSkus = [string[]]@('SPE_F5_COMP') }
        $claimed = Invoke-RaKiosk -Skus @('SPE_F1', 'EXCHANGESTANDARD', 'SPE_F5_COMP') -Traits $script:raKioskArchive -Prior @($claim)
        $claimed.Savings | Should -Be ([decimal]10.80) -Because 'was 0 (Kiosk plus a new add-on) before 2026-11-01'
        $claimed.Text | Should -Match 'with Exchange Online Archiving at .{1,12}/mo and removing Exchange Plan 1'
        # Without a held Kiosk the same claim leaves Kiosk plus a new add-on, which books nothing.
        $claimedF1 = Invoke-RaKiosk -Skus @('M365_F1', 'EXCHANGESTANDARD', 'SPE_F5_COMP') -Traits $script:raKioskArchive -Prior @($claim)
        $claimedF1.Savings | Should -Be 0
        $claimedF1.Text | Should -Match 'Exchange Kiosk paired with Exchange Online Archiving'
        # CONTROL: the same claim at zero is no claim, so the add-on stays the archive.
        $zero = [Recommendation]::new()
        $zero.Tag = 'DUPLICATE'; $zero.Savings = 0; $zero.Tier = 2; $zero.Confidence = 'Review'
        $zero.Metadata = @{ FlaggedSkus = [string[]]@('SPE_F5_COMP') }
        (Invoke-RaKiosk -Skus @('SPE_F1', 'EXCHANGESTANDARD', 'SPE_F5_COMP') -Traits $script:raKioskArchive -Prior @($zero)).Savings |
            Should -Be ([decimal]42.00)
    }

    It 'with both the archiving add-on and an F5 add-on kept, the archiving add-on is the one named, as before' {
        $both = Invoke-RaKiosk -Skus @('SPE_F1', 'EXCHANGESTANDARD', 'SPE_F5_COMP', 'EXCHANGEARCHIVE_ADDON') -Traits $script:raKioskArchive
        $both.Savings | Should -Be ([decimal]42.00) -Because 'was 21.24 before 2026-11-01'
        $both.Text | Should -Match 'The retained Exchange Online Archiving add-on remains separately licensed at .{1,12}/mo\.'
        $both.Text | Should -Not -Match 'F5 Compliance'
        $both.Metadata.RequiredArchiveSkus | Should -Be @('EXCHANGEARCHIVE_ADDON')
        # With the archiving add-on claimed, the F5 add-on is the archive kept.
        $claim = [Recommendation]::new()
        $claim.Tag = 'DUPLICATE'; $claim.Savings = 31.20; $claim.Tier = 2; $claim.Confidence = 'High'
        $claim.Metadata = @{ FlaggedSkus = [string[]]@('EXCHANGEARCHIVE_ADDON') }
        $f5Kept = Invoke-RaKiosk -Skus @('SPE_F1', 'EXCHANGESTANDARD', 'SPE_F5_COMP', 'EXCHANGEARCHIVE_ADDON') -Traits $script:raKioskArchive -Prior @($claim)
        $f5Kept.Savings | Should -Be ([decimal]42.00)
        $f5Kept.Metadata.RequiredArchiveSkus | Should -Be @('SPE_F5_COMP')
        $f5Kept.Text | Should -Match 'The retained Microsoft 365 F5 Compliance Add-on includes Exchange Online Archiving'
    }
}

Describe 'Retained archive add-on -- 170 reads the add-on''s archive beside Plan 1 against the expanded allocation' {
    BeforeAll {
        $native = Join-RaTraits $script:raEmailRowsOnly @{ HasArchiveMailbox = $true; ArchiveStatus = 'Active'; ArchiveSizeMB = 46080 }
        $expanded = Join-RaTraits $script:raEmailRowsOnly @{ HasArchiveMailbox = $true; ArchiveStatus = 'Active'; ArchiveSizeMB = 92160 }
        $script:ra170Native = Get-RaRec (Invoke-RaSeat -Skus @('SPE_F1', 'EXCHANGESTANDARD', 'SPE_F5_COMP') -Traits $native) 'ARCHIVE_STORAGE'
        $script:ra170Expanded = Get-RaRec (Invoke-RaSeat -Skus @('SPE_F1', 'EXCHANGESTANDARD', 'SPE_F5_COMP') -Traits $expanded) 'ARCHIVE_STORAGE'
        $script:ra170Off = Get-RaRec (Invoke-RaSeat -Skus @('SPE_F1', 'EXCHANGESTANDARD', 'SPE_F5_COMP') -Off $script:raOff -Traits $native) 'ARCHIVE_STORAGE'
        $script:ra170Sec = Get-RaRec (Invoke-RaSeat -Skus @('SPE_F1', 'EXCHANGESTANDARD', 'SPE_F5_SEC') -Traits $native) 'ARCHIVE_STORAGE'
        $script:ra170OwnOff = Invoke-RaSeat -Skus @('SPE_F1', 'EXCHANGESTANDARD', 'SPE_F5_COMP', 'EXCHANGEARCHIVE_ADDON') -Off $script:raOff -Traits $native
        $script:ra170OwnOff90 = Invoke-RaSeat -Skus @('SPE_F1', 'EXCHANGESTANDARD', 'SPE_F5_COMP', 'EXCHANGEARCHIVE_ADDON') -Off $script:raOff -Traits $expanded
        $script:ra170NativeTraits = $native
        $script:ra170Def = @($script:raScenarios | Where-Object { $_.Tag -eq 'STORAGE_WARNING' })[0]
        # 170 alone, with the earlier claims a test hands it -- for claim shapes a full run does not
        # produce on these stacks.
        function script:Invoke-Ra170 {
            param([string[]]$Skus, [hashtable]$Off, [string[]]$Claimed)
            $seat = New-RaSeat -Skus $Skus -Off $Off -Traits $script:ra170NativeTraits
            $priorMap = [System.Collections.Generic.Dictionary[string, System.Collections.Generic.List[Recommendation]]]::new([StringComparer]::OrdinalIgnoreCase)
            $claim = [Recommendation]::new()
            $claim.Tag = 'DUPLICATE'; $claim.Savings = 31.20; $claim.Tier = 2; $claim.Confidence = 'Review'
            $claim.Metadata = @{ FlaggedSkus = [string[]]$Claimed }
            $priorMap['DUPLICATE'] = [System.Collections.Generic.List[Recommendation]]::new()
            $priorMap['DUPLICATE'].Add($claim)
            return @(& $script:ra170Def.Evaluate $seat.Ctx $priorMap $seat.Tenant | Where-Object { $_.Tag -eq 'ARCHIVE_STORAGE' })
        }
    }

    It 'F5 Compliance''s own archive plan off beside the live archiving add-on 070 puts forward: what is kept is Plan 1''s 50 GB, so the warning stays, and names F5 Compliance as not counted' {
        @(Get-RaRec $script:ra170OwnOff 'DUPLICATE').Count | Should -Be 1 -Because 'non-vacuity: the live copy is put forward'
        $warn = Get-RaRec $script:ra170OwnOff 'ARCHIVE_STORAGE'
        $warn.Count | Should -Be 1
        $warn[0].Text | Should -Match '^Archive contains 45 GB, near the 50 GB native archive reference that applies once the license changes other assessments propose are made, as long as the archive plan switched off for this account stays off\. The licenses assigned today provide the expanded archive \(100 GB initial allocation\)\. The held Microsoft 365 F5 Compliance Add-on has its archive plan switched off for this account, so it is not counted toward the expanded archive\. Confirm archive capacity before applying those changes\.' -Because '070 advises switching that plan back on before the removal, which keeps the expanded archive'
        $warn[0].Text | Should -Not -Match 'the expanded archive does not apply' -Because 'the live archiving add-on still expands the archive until the removal 070 proposes is applied'
        $warn[0].Text | Should -Not -Match 'for the current assignment' -Because 'the licenses assigned today give the expanded archive; 50 GB applies only after the removal'
        $warn[0].Text | Should -Not -Match 'Other assessments may change the supporting license' -Because 'the first sentence already says the reference follows the proposed changes'
        $warn[0].Savings | Should -Be 0
    }

    It 'the same seat at 90 GB is at or above the 50 GB reference that follows the removal, and today''s expanded archive is named' {
        @(Get-RaRec $script:ra170OwnOff90 'DUPLICATE').Count | Should -Be 1 -Because 'non-vacuity: the live copy is put forward'
        $warn = Get-RaRec $script:ra170OwnOff90 'ARCHIVE_STORAGE'
        $warn.Count | Should -Be 1
        $warn[0].Text | Should -Match '^Archive contains 90 GB, at or above the 50 GB native archive reference that applies once the license changes other assessments propose are made, as long as the archive plan switched off for this account stays off\. The licenses assigned today provide the expanded archive \(100 GB initial allocation\)\.'
        $warn[0].Text | Should -Not -Match 'for the current assignment'
        $warn[0].Savings | Should -Be 0
    }

    It 'two kept add-ons with their own archive plans off are both named, in the plural' {
        # LOGIC-ONLY: in a full run 070 puts F5 Compliance forward as included in the Firstline
        # Workers add-on, so no known stack keeps two; this pins the plural wording itself.
        $off = @{ 'SPE_F5_COMP' = @('EXCHANGE_S_ARCHIVE_ADDON'); 'M365_SECURITY_COMPLIANCE_FOR_FLW' = @('EXCHANGE_S_ARCHIVE_ADDON') }
        $warn = Invoke-Ra170 -Skus @('SPE_F1', 'EXCHANGESTANDARD', 'SPE_F5_COMP', 'M365_SECURITY_COMPLIANCE_FOR_FLW', 'EXCHANGEARCHIVE_ADDON') -Off $off -Claimed @('EXCHANGEARCHIVE_ADDON')
        $warn.Count | Should -Be 1
        $warn[0].Text | Should -Match 'The held Microsoft 365 F5 Compliance Add-on and Microsoft 365 Security and Compliance for Firstline Workers have their archive plans switched off for this account, so they are not counted toward the expanded archive\.'
        $warn[0].Text | Should -Match 'propose are made, as long as the archive plans switched off for this account stay off\.'
    }

    It 'an add-on with its own archive plan off that an earlier card also removes is not named: only a kept licence is' {
        $warn = Invoke-Ra170 -Skus @('SPE_F1', 'EXCHANGESTANDARD', 'SPE_F5_COMP', 'EXCHANGEARCHIVE_ADDON') -Off $script:raOff -Claimed @('EXCHANGEARCHIVE_ADDON', 'SPE_F5_COMP')
        $warn.Count | Should -Be 1 -Because 'non-vacuity: Plan 1 alone is kept, so the 50 GB reference still applies'
        $warn[0].Text | Should -Match '^Archive contains 45 GB, near the 50 GB native archive reference that applies once the license changes other assessments propose are made\. The licenses assigned today provide the expanded archive \(100 GB initial allocation\)\. Confirm archive capacity before applying those changes\.' -Because 'no kept licence has its archive plan off, so the reference carries no condition'
        $warn[0].Text | Should -Not -Match 'switched off'
    }

    It 'CONTROL: a kept add-on the reader withholds for another reason is not said to have its archive plan off' {
        # Get-RetainedArchiveEntitlement also withholds credit from a licence whose part number the
        # per-user set carries. Nothing says its archive plan is off, so the card must not say so:
        # the clause rests on the per-licence map alone.
        $seat = New-RaSeat -Skus @('SPE_F1', 'EXCHANGESTANDARD', 'SPE_F5_COMP') -Traits $script:ra170NativeTraits
        $seat.Tenant.UserDisabledPlansMap[$script:raUpn] = [System.Collections.Generic.HashSet[string]]::new([string[]]@('SPE_F5_COMP'), [StringComparer]::OrdinalIgnoreCase)
        $prior = [System.Collections.Generic.Dictionary[string, System.Collections.Generic.List[Recommendation]]]::new([StringComparer]::OrdinalIgnoreCase)
        $warn = @(& $script:ra170Def.Evaluate $seat.Ctx $prior $seat.Tenant | Where-Object { $_.Tag -eq 'ARCHIVE_STORAGE' })
        $warn.Count | Should -Be 1 -Because 'non-vacuity: with the add-on withheld, Plan 1''s 50 GB reference applies'
        $warn[0].Text | Should -Match '^Archive contains 45 GB, near the 50 GB native archive reference'
        $warn[0].Text | Should -Not -Match 'switched off'
    }

    It 'a 45 GB archive on Plan 1 beside F5 Compliance raises no warning: the expanded archive starts at 100 GB' {
        $script:ra170Native.Count | Should -Be 0
    }

    It 'a 90 GB archive is read against the initial 100 GB allocation, not the 50 GB reference' {
        $script:ra170Expanded.Count | Should -Be 1
        $script:ra170Expanded[0].Text | Should -Match '^Archive contains 90 GB, approaching the initial 100 GB archive allocation\. The currently assigned licenses provide expanded archive capability\.'
        $script:ra170Expanded[0].Savings | Should -Be 0
    }

    It 'CONTROL: with the add-on''s archive switched off the 50 GB reference applies, and the card names it switched off' {
        $script:ra170Off.Count | Should -Be 1
        $script:ra170Off[0].Text | Should -Match 'Archive contains 45 GB, near the 50 GB native archive reference for the current assignment\. The held Microsoft 365 F5 Compliance Add-on has its archive plan switched off for this account, so the expanded archive does not apply\.'
        $script:ra170Off[0].Text | Should -Not -Match 'assigned today' -Because 'no licence is removed here: the licenses assigned today give 50 GB too, so the current-assignment wording is true'
    }

    It 'CONTROL: the security-only F5 add-on beside Plan 1 keeps the 50 GB warning' {
        $script:ra170Sec.Count | Should -Be 1
        $script:ra170Sec[0].Text | Should -Match 'Archive contains 45 GB, near the 50 GB native archive reference'
    }
}
