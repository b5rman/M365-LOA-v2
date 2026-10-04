# DuplicatePerLicense.Tests.ps1 -- 070 reads WHICH held licence has a plan switched off (2026-10-02).
#
# The per-user disabled-plans set is flat, so a suite's own plan switched off beside a live
# standalone of that plan read exactly like the standalone's switched off beside the suite. 070 then
# put the live standalone -- the mailbox's or the archive's only live plan -- forward for removal at
# High: Office 365 E3 or Microsoft 365 E3 with its Exchange plan off beside a live Exchange Online
# (Plan 1) (the suite's row carries Plan 1 coverage only through that plan), and Business Premium
# with its archive off beside a live archiving add-on. And it missed a standalone switched off
# beside a suite that provides it live. SkuInventory now also hands the scenarios a per-licence map
# (Get-LoaUserLicenseOffTokenMap), and 070 reads it: a licence put forward against a plan its
# provider holds but has switched off keeps the card and the money at Review, and the card says to
# switch that plan back on first (owner decision, 2026-10-02); High stays for a removal that is
# already safe as the plans stand.
#
# Every seat's two maps are built by SkuInventory's OWN helpers from Microsoft plan names, its
# EffectiveSkuSet is filtered the way UserContext.psm1 builds it, and the full scenario set runs
# through Invoke-Scenarios, as the audit runs it. The CONTROL beside each case is the same seat with
# every plan on, and the same seat without the per-licence map -- what 070 read before (master).
# Every fixture is synthetic (contoso.com).
using module ..\modules\Classes.psm1

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
    $script:plSku = Import-Module "$PSScriptRoot\..\modules\SkuInventory.psm1" -Force -DisableNameChecking -PassThru
    $script:plSkuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
    $script:plScenarios = @(Import-Scenarios -Path "$PSScriptRoot\..\scenarios")
    $script:plUpn = 'per-licence@contoso.com'
    # Microsoft's plan names on the licences these seats hold (Learn, "Product names and service
    # plan identifiers for licensing") -- the plans that matter here, and every plan of these
    # licences that maps to a token their row would otherwise carry through another (Business
    # Premium's archive plan).
    $script:plCarried = @{
        'ENTERPRISEPACK'        = @('EXCHANGE_S_ENTERPRISE', 'SHAREPOINTENTERPRISE', 'TEAMS1')
        'Microsoft_Teams_Enterprise_New' = @('TEAMS1')
        'SPE_E3'                = @('EXCHANGE_S_ENTERPRISE')
        'SPE_E5'                = @('EXCHANGE_S_ENTERPRISE', 'AAD_PREMIUM_P2', 'WINDEFATP')
        'AAD_PREMIUM_P2'        = @('AAD_PREMIUM_P2')
        'MDE_SMB'               = @('MDE_SMB')
        'SPB'                   = @('EXCHANGE_S_STANDARD', 'EXCHANGE_S_ARCHIVE_ADDON')
        'EXCHANGEARCHIVE_ADDON' = @('EXCHANGE_S_ARCHIVE_ADDON')
        'EXCHANGESTANDARD'      = @('EXCHANGE_S_STANDARD')
        'EXCHANGEENTERPRISE'    = @('EXCHANGE_S_ENTERPRISE')
        'SHAREPOINTSTANDARD'    = @('SHAREPOINTSTANDARD')
        'Office_365_E3_(no_Teams)' = @('EXCHANGE_S_ENTERPRISE')
        'OFFICESUBSCRIPTION'    = @('OFFICESUBSCRIPTION')
    }
    # An active member who uses every workload, so no earlier scenario claims the seat.
    $script:plActive = @{ TeamsTotal = 80; TeamsChatMsg = 40; EmailSend = 100; EmailReceive = 400; EmailRead = 200; EmailTotal = 500; ODTotal = 50; SPTotal = 50
                          HasAnyActivity = $true; UsesDesktop = $true; UsesWeb = $true; TeamsUsesDesktop = $true }

    # One seat as the audit builds it: one assignment per held licence with the named plans
    # switched off, resolved by the inventory's own helpers into the flat set and the per-licence
    # map. -NoLicenseMap hands the scenarios the flat set alone, as before 2026-10-02;
    # -LicenseMapWithoutUser a per-licence map that has no entry for this user (an inconsistent caller);
    # -SkuData the tenant's catalogue in place of the shipped one.
    function script:Invoke-PlSeat {
        param([string[]]$Skus, [hashtable]$Off = @{}, [switch]$NoLicenseMap, [switch]$LicenseMapWithoutUser, [hashtable]$SkuData = $script:plSkuData)
        $plans = @{}; $parts = @{}; $names = [System.Collections.Generic.List[string]]::new()
        foreach ($s in $Skus) {
            $plans[$s] = @(foreach ($n in @($script:plCarried[$s])) { if ($n) { [PSCustomObject]@{ ServicePlanId = $n; ServicePlanName = $n } } })
            $parts[$s] = $s
            foreach ($n in @($script:plCarried[$s])) { if ($n) { $names.Add($n) } }
        }
        $map = & $script:plSku { param($N, $S) Get-LoaPlanNameToStringIdMap -ServicePlanNames $N -SuiteIncludes $S } $names.ToArray() $script:plSkuData.SuiteIncludes
        $assigned = @(foreach ($s in $Skus) { @{ skuId = $s; disabledPlans = @(if ($Off.ContainsKey($s)) { $Off[$s] }) } })
        $set = & $script:plSku { param($A, $P, $M, $I, $S) Get-LoaUserDisabledPlanSet -AssignedLicenses $A -SkuIdToServicePlans $P -PlanNameToStringId $M -SkuIdToPartNumber $I -SuiteIncludes $S } $assigned $plans $map $parts $script:plSkuData.SuiteIncludes
        $byLicense = & $script:plSku { param($A, $P, $M, $I, $S) Get-LoaUserLicenseOffTokenMap -AssignedLicenses $A -SkuIdToServicePlans $P -PlanNameToStringId $M -SkuIdToPartNumber $I -SuiteIncludes $S } $assigned $plans $map $parts $script:plSkuData.SuiteIncludes
        $ctx = [UserContext]::new()
        $base = @{
            UPN = $script:plUpn; IsLicensed = $true; IsAccountEnabled = $true; SignInDataLoaded = $true
            LastSignIn = '2025-03-01'; DaysSinceSignIn = 10; CaPolicies = ''; RiskPolicies = ''; MdoPolicyCoverage = ''
            MailboxType = 'UserMailbox'; MailboxLocation = 'Cloud'; MailboxSizeMB = 1500
            HasExchangeEntitlement = $true; HasTeamsEntitlement = $true; ForwardingTarget = ''
        }
        foreach ($k in $base.Keys) { $ctx.$k = $base[$k] }
        foreach ($k in $script:plActive.Keys) { $ctx.$k = $script:plActive[$k] }
        $ctx.SkuList = [string[]]$Skus
        $monthly = [decimal]0
        foreach ($s in $Skus) { $monthly += [decimal](Get-SkuMonthlyPrice $s) }
        $ctx.MonthlyCost = [math]::Round($monthly, 2); $ctx.AnnualCost = [math]::Round($monthly * 12, 2)
        $ctx.LicenseFriendly = ($Skus -join '+')
        # UserContext.psm1's build (Get-LoaEffectiveSkuSet): per licence when the seat's tenant hands
        # the scenarios this user's per-licence entry, else the flat filter -- -NoLicenseMap and
        # -LicenseMapWithoutUser are what master and an inconsistent caller would have built.
        $offEntry = $null
        if (-not $NoLicenseMap -and -not $LicenseMapWithoutUser -and $byLicense.Count -gt 0) { $offEntry = $byLicense }
        $ctx.EffectiveSkuSet = Get-LoaEffectiveSkuSet -SkuList $Skus -SuiteIncludes $script:plSkuData.SuiteIncludes -DisabledPlans $set -LicenseOffTokens $offEntry
        $ctx.Capabilities = Merge-UserCapabilities -SkuList $ctx.SkuList
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $flat = @{}
        if ($set.Count -gt 0) { $flat[$script:plUpn] = $set }
        $tenant = @{
            SkuData = $SkuData; TenantFamily = 'Enterprise'
            AvailableData = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
            ReportPeriod = 'D90'; InactiveSignInDays = 30; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 0
            UserDisabledPlansMap = $flat; ExoConnected = $true; CaDataLoaded = $true; ManagedDevicesLoaded = $true
            ComplianceData = @{}; E1ToBasicEligible = $true; E3ToBpEligible = $true; AppsEntToBizEligible = $true
            BusinessFamilyConsumed = 0; Lookups = @{ Activations = @{} }
        }
        if ($LicenseMapWithoutUser) {
            $tenant.UserLicenseOffTokensMap = @{ 'someone.else@contoso.com' = @{ SPB = [System.Collections.Generic.HashSet[string]]::new([string[]]@('EXCHANGE_S_STANDARD')) } }
        } elseif (-not $NoLicenseMap) {
            $tenant.UserLicenseOffTokensMap = @{}
            if ($byLicense.Count -gt 0) { $tenant.UserLicenseOffTokensMap[$script:plUpn] = $byLicense }
        }
        $recs = @(Invoke-Scenarios -Scenarios $script:plScenarios -Context $ctx -TenantContext $tenant)
        return @{ Recs = $recs; Dup = @($recs | Where-Object { $_.Tag -in @('DUPLICATE', 'DUPLICATE_REVIEW') }) }
    }
    # The 070 card that puts $Sku forward, at the given confidence (any when $Confidence is '').
    function script:Get-PlFlagged {
        param($Seat, [string]$Sku, [string]$Confidence = '')
        return @($Seat.Dup | Where-Object { @($_.Metadata.FlaggedSkus) -contains $Sku -and (-not $Confidence -or $_.Confidence -eq $Confidence) })
    }
}

Describe '070 per licence -- a suite''s own plan switched off keeps the card at Review and says to switch it back on first' {
    # Flat: what master read for the same seat (the flat set alone). Plan: the provider's plan the
    # card names -- the plan that carries the capability, not the capability itself.
    BeforeAll {
        $script:plCases = @(
            @{ Name = 'Office 365 E3 with its Exchange plan off beside a live Exchange Online (Plan 1)'; Skus = @('ENTERPRISEPACK', 'EXCHANGESTANDARD'); Off = @{ ENTERPRISEPACK = @('EXCHANGE_S_ENTERPRISE') }; Flagged = 'EXCHANGESTANDARD'; Provider = 'ENTERPRISEPACK'; Plan = 'Exchange Online (Plan 2)'; Flat = 'High'; Kind = 'included in' }
            @{ Name = 'Microsoft 365 E3 with its Exchange plan off beside a live Exchange Online (Plan 1)'; Skus = @('SPE_E3', 'EXCHANGESTANDARD'); Off = @{ SPE_E3 = @('EXCHANGE_S_ENTERPRISE') }; Flagged = 'EXCHANGESTANDARD'; Provider = 'SPE_E3'; Plan = 'Exchange Online (Plan 2)'; Flat = 'High'; Kind = 'included in' }
            @{ Name = 'Business Premium with its archive off beside a live archiving add-on'; Skus = @('SPB', 'EXCHANGEARCHIVE_ADDON'); Off = @{ SPB = @('EXCHANGE_S_ARCHIVE_ADDON') }; Flagged = 'EXCHANGEARCHIVE_ADDON'; Provider = 'SPB'; Plan = 'Exchange Online Archiving'; Flat = 'High'; Kind = 'included in' }
            @{ Name = 'Office 365 E3 with its SharePoint plan off beside a live SharePoint (Plan 1)'; Skus = @('ENTERPRISEPACK', 'SHAREPOINTSTANDARD'); Off = @{ ENTERPRISEPACK = @('SHAREPOINTENTERPRISE') }; Flagged = 'SHAREPOINTSTANDARD'; Provider = 'ENTERPRISEPACK'; Plan = 'SharePoint Online (Plan 2)'; Flat = 'High'; Kind = 'included in' }
            @{ Name = 'Microsoft 365 E5 with its Exchange plan off beside a live Office 365 E3'; Skus = @('SPE_E5', 'ENTERPRISEPACK'); Off = @{ SPE_E5 = @('EXCHANGE_S_ENTERPRISE') }; Flagged = 'ENTERPRISEPACK'; Provider = 'SPE_E5'; Plan = 'Exchange Online (Plan 2)'; Flat = 'High'; Kind = 'fully covered by' }
            @{ Name = 'Business Premium with its archive off beside a live Exchange Online (Plan 2)'; Skus = @('SPB', 'EXCHANGEENTERPRISE'); Off = @{ SPB = @('EXCHANGE_S_ARCHIVE_ADDON') }; Flagged = 'EXCHANGEENTERPRISE'; Provider = 'SPB'; Plan = 'Exchange Online Archiving'; Flat = 'High'; Kind = 'covered by' }
            # Nothing of Plan 2's bundle row is live (its archive rides on the mailbox plan): it still
            # holds the archive the add-on duplicates.
            @{ Name = 'Exchange Online (Plan 2) with its own Exchange plan off beside a live archiving add-on'; Skus = @('EXCHANGEENTERPRISE', 'EXCHANGEARCHIVE_ADDON'); Off = @{ EXCHANGEENTERPRISE = @('EXCHANGE_S_ENTERPRISE') }; Flagged = 'EXCHANGEARCHIVE_ADDON'; Provider = 'EXCHANGEENTERPRISE'; Plan = 'Exchange Online (Plan 2)'; Flat = 'High'; Kind = 'included in' }
            # Master put no card here (#320's ruling): the shape three seats of the retained runs hold.
            @{ Name = 'Business Premium with its Exchange plan off beside a live Exchange Online (Plan 2)'; Skus = @('SPB', 'EXCHANGEENTERPRISE'); Off = @{ SPB = @('EXCHANGE_S_STANDARD') }; Flagged = 'EXCHANGEENTERPRISE'; Provider = 'SPB'; Plan = 'Exchange Online (Plan 1)'; Flat = 'None'; Kind = 'covered by' }
            @{ Name = 'Business Premium with its Exchange plan off beside a live Exchange Online (Plan 1)'; Skus = @('SPB', 'EXCHANGESTANDARD'); Off = @{ SPB = @('EXCHANGE_S_STANDARD') }; Flagged = 'EXCHANGESTANDARD'; Provider = 'SPB'; Plan = 'Exchange Online (Plan 1)'; Flat = 'None'; Kind = 'included in' }
        )
        foreach ($c in $script:plCases) {
            $c.On = Invoke-PlSeat -Skus $c.Skus
            $c.Seat = Invoke-PlSeat -Skus $c.Skus -Off $c.Off
            $c.FlatSeat = Invoke-PlSeat -Skus $c.Skus -Off $c.Off -NoLicenseMap
        }
    }
    It 'CONTROL: with every plan on, the licence is put forward at High' {
        foreach ($c in $script:plCases) { @(Get-PlFlagged $c.On $c.Flagged 'High').Count | Should -Be 1 -Because $c.Name }
    }
    It 'CONTROL: read through the flat set alone, as before, it was put forward at High -- or, where #320 ruled, not at all' {
        foreach ($c in $script:plCases) {
            if ($c.Flat -eq 'High') { @(Get-PlFlagged $c.FlatSeat $c.Flagged 'High').Count | Should -Be 1 -Because "$($c.Name) -- the High removal of the live licence" }
            else { @(Get-PlFlagged $c.FlatSeat $c.Flagged).Count | Should -Be 0 -Because "$($c.Name) -- master stood down" }
        }
    }
    It 'puts it forward at Review with its own annual cost, naming the provider''s plan to switch back on' {
        foreach ($c in $script:plCases) {
            $card = @(Get-PlFlagged $c.Seat $c.Flagged)
            $card.Count | Should -Be 1 -Because $c.Name
            $card[0].Confidence | Should -Be 'Review' -Because "$($c.Name): removing it before the plan is back on takes the only live copy"
            [decimal]$card[0].Savings | Should -Be ([math]::Round([decimal](Get-SkuMonthlyPrice $c.Flagged) * 12, 2)) -Because $c.Name
            $card[0].Text | Should -Match ([regex]::Escape("$(Resolve-SkuFriendlyName $c.Flagged) ($($c.Kind) $(Resolve-SkuFriendlyName $c.Provider)")) -Because $c.Name
            $card[0].Text | Should -Match ([regex]::Escape("whose $($c.Plan) plan is switched off for this user)")) -Because $c.Name
            if ($c.Kind -eq 'covered by') {
                # Plan 2 put forward against a suite's mailbox: the size that mailbox gives once back on.
                $card[0].Text | Should -Match ([regex]::Escape("(covered by $(Resolve-SkuFriendlyName $c.Provider), which provides a 100 GB mailbox and Exchange Online Archiving, but whose $($c.Plan) plan is switched off for this user)")) -Because $c.Name
            }
            $card[0].Text | Should -Match ([regex]::Escape("Switch that plan back on before removing $(Resolve-SkuFriendlyName $c.Flagged), which provides the service until then.")) -Because $c.Name
            $card[0].Text | Should -Not -Match 'verify which suite actually provides' -Because $c.Name
        }
    }
}
Describe '070 per licence -- a licence whose own plan is switched off is put forward beside one that provides it live' {
    BeforeAll {
        $script:plDeadCases = @(
            @{ Name = 'a standalone Plan 1 switched off beside a live Office 365 E3'; Skus = @('ENTERPRISEPACK', 'EXCHANGESTANDARD'); Off = @{ EXCHANGESTANDARD = @('EXCHANGE_S_STANDARD') }; Flagged = 'EXCHANGESTANDARD'; Suite = 'ENTERPRISEPACK' }
            @{ Name = 'a standalone Plan 1 switched off beside a live Business Premium'; Skus = @('SPB', 'EXCHANGESTANDARD'); Off = @{ EXCHANGESTANDARD = @('EXCHANGE_S_STANDARD') }; Flagged = 'EXCHANGESTANDARD'; Suite = 'SPB' }
            @{ Name = 'the archiving add-on switched off beside a live Business Premium'; Skus = @('SPB', 'EXCHANGEARCHIVE_ADDON'); Off = @{ EXCHANGEARCHIVE_ADDON = @('EXCHANGE_S_ARCHIVE_ADDON') }; Flagged = 'EXCHANGEARCHIVE_ADDON'; Suite = 'SPB' }
        )
        foreach ($c in $script:plDeadCases) {
            $c.Seat = Invoke-PlSeat -Skus $c.Skus -Off $c.Off
            $c.Flat = Invoke-PlSeat -Skus $c.Skus -Off $c.Off -NoLicenseMap
        }
        $script:plE3OffBelowE5 = Invoke-PlSeat -Skus @('SPE_E5', 'ENTERPRISEPACK') -Off @{ ENTERPRISEPACK = @('EXCHANGE_S_ENTERPRISE') }
        $script:plE3OffBelowE5Flat = Invoke-PlSeat -Skus @('SPE_E5', 'ENTERPRISEPACK') -Off @{ ENTERPRISEPACK = @('EXCHANGE_S_ENTERPRISE') } -NoLicenseMap
        $script:plP2OffBesideBp = Invoke-PlSeat -Skus @('SPB', 'EXCHANGEENTERPRISE') -Off @{ EXCHANGEENTERPRISE = @('EXCHANGE_S_ENTERPRISE') }
        $script:plP2OffBesideBpFlat = Invoke-PlSeat -Skus @('SPB', 'EXCHANGEENTERPRISE') -Off @{ EXCHANGEENTERPRISE = @('EXCHANGE_S_ENTERPRISE') } -NoLicenseMap
    }
    It 'puts the switched-off standalone forward at High, priced at its own annual cost, naming the suite that provides it' {
        foreach ($c in $script:plDeadCases) {
            $card = @(Get-PlFlagged $c.Seat $c.Flagged 'High')
            $card.Count | Should -Be 1 -Because $c.Name
            [decimal]$card[0].Savings | Should -Be ([math]::Round([decimal](Get-SkuMonthlyPrice $c.Flagged) * 12, 2)) -Because $c.Name
            $card[0].Text | Should -Match ([regex]::Escape("$(Resolve-SkuFriendlyName $c.Flagged) (included in $(Resolve-SkuFriendlyName $c.Suite))")) -Because $c.Name
        }
    }
    It 'CONTROL: the flat set hid the suite''s coverage of a switched-off standalone Plan 1 (a missed saving), and read the add-on right' {
        @(Get-PlFlagged $script:plDeadCases[0].Flat 'EXCHANGESTANDARD').Count | Should -Be 0
        @(Get-PlFlagged $script:plDeadCases[1].Flat 'EXCHANGESTANDARD').Count | Should -Be 0
        @(Get-PlFlagged $script:plDeadCases[2].Flat 'EXCHANGEARCHIVE_ADDON' 'High').Count | Should -Be 1 -Because 'the archive was attributed per licence already (2026-10-02, the archive alone)'
    }
    It 'puts a smaller suite with its own Exchange plan off forward at High under a bigger suite that provides Exchange live, without the which-suite caution' {
        $card = @(Get-PlFlagged $script:plE3OffBelowE5 'ENTERPRISEPACK' 'High')
        $card.Count | Should -Be 1
        $card[0].Text | Should -Not -Match 'verify which suite actually provides'
        $flat = @(Get-PlFlagged $script:plE3OffBelowE5Flat 'ENTERPRISEPACK' 'High')
        $flat.Count | Should -Be 1 -Because 'CONTROL: the flat set put it forward too, but could not say which suite was live'
        $flat[0].Text | Should -Match 'verify which suite actually provides'
    }
    It 'puts a standalone Plan 2 with its own Exchange plan off forward beside Business Premium''s live 100 GB mailbox, hedged at Review (every plan of its row is off)' {
        # Business Premium does not carry Plan 2 itself, so Pass 1 does not match; Plan 2's row is
        # its archive alone, which rides on its own Exchange plan -- switched off, nothing is left.
        $card = @(Get-PlFlagged $script:plP2OffBesideBp 'EXCHANGEENTERPRISE')
        $card.Count | Should -Be 1
        $card[0].Confidence | Should -Be 'Review'
        $card[0].Text | Should -Match ([regex]::Escape('Exchange Online (Plan 2) (likely redundant with Microsoft 365 Business Premium, which provides a 100 GB mailbox and includes Exchange Online Archiving)'))
        $card[0].Text | Should -Not -Match 'verify which suite actually provides'
        [decimal]$card[0].Savings | Should -Be ([math]::Round([decimal](Get-SkuMonthlyPrice 'EXCHANGEENTERPRISE') * 12, 2))
        # CONTROL: the flat set never saw the archive go with Plan 2's switched-off mailbox plan, so
        # it read the standalone as covered, at High -- the same money, without the hedge.
        $flat = @(Get-PlFlagged $script:plP2OffBesideBpFlat 'EXCHANGEENTERPRISE' 'High')
        $flat.Count | Should -Be 1
        $flat[0].Text | Should -Match ([regex]::Escape('Exchange Online (Plan 2) (covered by Microsoft 365 Business Premium, which already provides a 100 GB mailbox and Exchange Online Archiving)'))
    }
}

Describe '070 per licence -- the provider order reads each licence''s own switched-off plans' {
    # The biggest LIVE suite is processed first, so a standalone two suites both carry is named
    # against the one that provides it live (PR #47's rule). Office 365 E3 with its Exchange plan
    # off has fewer live plans of its own than Office 365 E3 (no Teams); read through the flat set,
    # both lose the same token and E3 still looks broader. E3 then puts the no-Teams suite forward
    # on the held path: switched back on, its Exchange plan makes the no-Teams suite redundant.
    BeforeAll {
        $script:plOrder = Invoke-PlSeat -Skus @('ENTERPRISEPACK', 'Office_365_E3_(no_Teams)', 'OFFICESUBSCRIPTION') -Off @{ ENTERPRISEPACK = @('EXCHANGE_S_ENTERPRISE') }
        $script:plOrderFlat = Invoke-PlSeat -Skus @('ENTERPRISEPACK', 'Office_365_E3_(no_Teams)', 'OFFICESUBSCRIPTION') -Off @{ ENTERPRISEPACK = @('EXCHANGE_S_ENTERPRISE') } -NoLicenseMap
    }
    It 'names the suite whose own plans are live as the provider of the standalone both carry' {
        $card = @(Get-PlFlagged $script:plOrder 'OFFICESUBSCRIPTION')
        $card.Count | Should -Be 1
        $card[0].Text | Should -Match ([regex]::Escape('Microsoft 365 Apps for Enterprise (included in Office 365 E3 (no Teams))'))
        $card[0].Text | Should -Match ([regex]::Escape('Office 365 E3 (no Teams) (fully covered by Office 365 E3, whose Exchange Online (Plan 2) plan is switched off for this user)'))
        $card[0].Text | Should -Match ([regex]::Escape('Switch that plan back on before removing Office 365 E3 (no Teams), which provides the service until then.'))
        $card[0].Confidence | Should -Be 'Review'
    }
    It 'CONTROL: read through the flat set, Office 365 E3 provided it -- and put the live mailbox suite forward at High' {
        $flat = @(Get-PlFlagged $script:plOrderFlat 'OFFICESUBSCRIPTION' 'High')
        $flat.Count | Should -Be 1
        $flat[0].Text | Should -Match ([regex]::Escape('Microsoft 365 Apps for Enterprise (included in Office 365 E3)'))
        @(Get-PlFlagged $script:plOrderFlat 'Office_365_E3_(no_Teams)' 'High').Count | Should -Be 1
    }
}

Describe '070 per licence -- the held path''s edges' {
    BeforeAll {
        # Both licences have the plan switched off: the standalone provides nothing, and the suite
        # provides it once its plan is back on -- put forward at Review, hedged, nothing to switch on
        # first (owner decision 2026-10-03). Master put no card on the Plan 1 seat; it booked the
        # archive add-on at High as included in Office 365 E3, whose archive rides on the
        # switched-off Exchange plan.
        $script:plBothOff = Invoke-PlSeat -Skus @('ENTERPRISEPACK', 'EXCHANGESTANDARD') -Off @{ ENTERPRISEPACK = @('EXCHANGE_S_ENTERPRISE'); EXCHANGESTANDARD = @('EXCHANGE_S_STANDARD') }
        $script:plBothOffFlat = Invoke-PlSeat -Skus @('ENTERPRISEPACK', 'EXCHANGESTANDARD') -Off @{ ENTERPRISEPACK = @('EXCHANGE_S_ENTERPRISE'); EXCHANGESTANDARD = @('EXCHANGE_S_STANDARD') } -NoLicenseMap
        $script:plBothOffArchive = Invoke-PlSeat -Skus @('ENTERPRISEPACK', 'EXCHANGEARCHIVE_ADDON') -Off @{ ENTERPRISEPACK = @('EXCHANGE_S_ENTERPRISE'); EXCHANGEARCHIVE_ADDON = @('EXCHANGE_S_ARCHIVE_ADDON') }
        $script:plBothOffArchiveFlat = Invoke-PlSeat -Skus @('ENTERPRISEPACK', 'EXCHANGEARCHIVE_ADDON') -Off @{ ENTERPRISEPACK = @('EXCHANGE_S_ENTERPRISE'); EXCHANGEARCHIVE_ADDON = @('EXCHANGE_S_ARCHIVE_ADDON') } -NoLicenseMap
        # A standalone matched through an alias, its plan named like its own part number, not like
        # the token the provider's row carries: Defender for Business (plan MDE_SMB) beside Microsoft
        # 365 E5, whose row carries Defender for Endpoint, with E5's plan off -- the standalone's own
        # plan off too, or live (review of PR #326, round 3).
        $script:plBothOffAlias = Invoke-PlSeat -Skus @('SPE_E5', 'MDE_SMB') -Off @{ SPE_E5 = @('WINDEFATP'); MDE_SMB = @('MDE_SMB') }
        $script:plHeldAlias = Invoke-PlSeat -Skus @('SPE_E5', 'MDE_SMB') -Off @{ SPE_E5 = @('WINDEFATP') }
        # ... and a licence that provides it live claims it first, at High.
        $script:plBothOffLive = Invoke-PlSeat -Skus @('SPE_E5', 'SPB', 'EXCHANGESTANDARD') -Off @{ SPE_E5 = @('EXCHANGE_S_ENTERPRISE'); EXCHANGESTANDARD = @('EXCHANGE_S_STANDARD') }
        # The standalone Entra ID P2 and the suite's both switched off, beside Governance.
        $script:plP2GovBothOff = Invoke-PlSeat -Skus @('SPE_E5', 'AAD_PREMIUM_P2', 'Microsoft_Entra_ID_Governance') -Off @{ SPE_E5 = @('AAD_PREMIUM_P2'); AAD_PREMIUM_P2 = @('AAD_PREMIUM_P2') }
        # A smaller licence that provides a standalone's service live, beside a bigger suite with that
        # plan switched off (review of PR #326): covered by the bigger suite (Office 365 E3) or not
        # (Business Premium), it claims the standalone live, at High when nothing else is held.
        $script:plTwo = Invoke-PlSeat -Skus @('SPE_E5', 'ENTERPRISEPACK', 'EXCHANGESTANDARD') -Off @{ SPE_E5 = @('EXCHANGE_S_ENTERPRISE') }
        $script:plLiveFirst = Invoke-PlSeat -Skus @('SPE_E5', 'SPB', 'EXCHANGESTANDARD') -Off @{ SPE_E5 = @('EXCHANGE_S_ENTERPRISE') }
        # Two licences put forward against one switched-off plan.
        $script:plTwoHeld = Invoke-PlSeat -Skus @('SPE_E5', 'EXCHANGEARCHIVE_ADDON', 'EXCHANGESTANDARD') -Off @{ SPE_E5 = @('EXCHANGE_S_ENTERPRISE') }
        # The standalone Entra ID P2 put forward against the suite's switched-off P2 plan, beside a
        # Governance licence that needs P1 or P2 (review of PR #326); CONTROL: the suite's P2 live.
        $script:plP2Gov = Invoke-PlSeat -Skus @('SPE_E5', 'AAD_PREMIUM_P2', 'Microsoft_Entra_ID_Governance') -Off @{ SPE_E5 = @('AAD_PREMIUM_P2') }
        $script:plP2GovOn = Invoke-PlSeat -Skus @('SPE_E5', 'AAD_PREMIUM_P2', 'Microsoft_Entra_ID_Governance')
        # Business Premium's mailbox read at the 50 GB default, as a catalogue without the July 2026
        # 100 GB override reads it: switched back on, it would shrink Plan 2's 100 GB mailbox.
        $plSkuData50 = @{}
        foreach ($k in $script:plSkuData.Keys) { $plSkuData50[$k] = $script:plSkuData[$k] }
        $plSkuData50.MailboxQuotaOverrideGB = @{}
        $script:plHeld50 = Invoke-PlSeat -Skus @('SPB', 'EXCHANGEENTERPRISE') -Off @{ SPB = @('EXCHANGE_S_STANDARD') } -SkuData $plSkuData50
        # Exchange Online (Plan 2) beside Business Premium, both mailbox plans switched off: Business
        # Premium covers Plan 2 by its 100 GB mailbox, not by carrying Plan 2 -- the all-plans-off arm,
        # brought into line with the both-off hit (owner decision 2026-10-03). At the 50 GB default
        # the held mailbox is smaller than Plan 2's; beside a live Office 365 E3, E3 claims it first.
        $script:plBothOffP2Bp = Invoke-PlSeat -Skus @('SPB', 'EXCHANGEENTERPRISE') -Off @{ SPB = @('EXCHANGE_S_STANDARD'); EXCHANGEENTERPRISE = @('EXCHANGE_S_ENTERPRISE') }
        $script:plBothOffP2BpFlat = Invoke-PlSeat -Skus @('SPB', 'EXCHANGEENTERPRISE') -Off @{ SPB = @('EXCHANGE_S_STANDARD'); EXCHANGEENTERPRISE = @('EXCHANGE_S_ENTERPRISE') } -NoLicenseMap
        $script:plBothOffP2Bp50 = Invoke-PlSeat -Skus @('SPB', 'EXCHANGEENTERPRISE') -Off @{ SPB = @('EXCHANGE_S_STANDARD'); EXCHANGEENTERPRISE = @('EXCHANGE_S_ENTERPRISE') } -SkuData $plSkuData50
        $script:plBothOffP2Live = Invoke-PlSeat -Skus @('SPB', 'ENTERPRISEPACK', 'EXCHANGEENTERPRISE') -Off @{ SPB = @('EXCHANGE_S_STANDARD'); EXCHANGEENTERPRISE = @('EXCHANGE_S_ENTERPRISE') }
        # A plan the catalogue (a list of products) has no name for: Teams, TEAMS1.
        $script:plTeams = Invoke-PlSeat -Skus @('ENTERPRISEPACK', 'Microsoft_Teams_Enterprise_New') -Off @{ ENTERPRISEPACK = @('TEAMS1') }
        # A caller whose per-licence map has no entry for this user while its flat set has
        # Business Premium's own Exchange plan off (cubic, PR #326).
        $script:plMapWithoutUser = Invoke-PlSeat -Skus @('SPB', 'EXCHANGESTANDARD') -Off @{ SPB = @('EXCHANGE_S_STANDARD') } -LicenseMapWithoutUser
        $script:plMapWithoutUserOn = Invoke-PlSeat -Skus @('SPB', 'EXCHANGESTANDARD') -LicenseMapWithoutUser
    }
    It 'reads a user the per-licence map has no entry for through the flat set, never as a user with nothing switched off' {
        # Read as "nothing off", Business Premium would cover the live standalone Plan 1 -- the
        # mailbox's only live plan -- at High; through the flat set there is no card, as on master.
        @(Get-PlFlagged $script:plMapWithoutUser 'EXCHANGESTANDARD').Count | Should -Be 0
        @(Get-PlFlagged $script:plMapWithoutUserOn 'EXCHANGESTANDARD' 'High').Count | Should -Be 1 -Because 'CONTROL: with nothing switched off, the same caller puts the duplicate forward'
    }
    It 'names every plan a card can name -- every catalogue row token -- by a name, never the bare token' {
        $tokens = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($row in $script:plSkuData.SuiteIncludes.Values) { foreach ($t in $row) { [void]$tokens.Add($t) } }
        $tokens.Count | Should -BeGreaterThan 30 -Because 'non-vacuity: the catalogue rows carry dozens of tokens'
        foreach ($t in $tokens) { Resolve-LoaPlanTokenName $t | Should -Not -BeExactly $t -Because "a card would print '$t'" }
        Resolve-LoaPlanTokenName 'TEAMS1' | Should -BeExactly 'Microsoft Teams'
        Resolve-LoaPlanTokenName 'EXCHANGEENTERPRISE' | Should -BeExactly 'Exchange Online (Plan 2)' -Because 'the catalogue''s own name comes first'
    }
    It 'names Microsoft Teams when a suite''s Teams plan is switched off beside a live Teams licence' {
        $card = @(Get-PlFlagged $script:plTeams 'Microsoft_Teams_Enterprise_New')
        $card.Count | Should -Be 1
        $card[0].Confidence | Should -Be 'Review'
        $card[0].Text | Should -Match ([regex]::Escape('(included in Office 365 E3, whose Microsoft Teams plan is switched off for this user)'))
        $card[0].Text | Should -Not -Match 'TEAMS1'
    }
    It 'puts the standalone forward at Review, hedged, when it has the plan switched off too' {
        foreach ($c in @(@{ Seat = $script:plBothOff; Sku = 'EXCHANGESTANDARD' }, @{ Seat = $script:plBothOffArchive; Sku = 'EXCHANGEARCHIVE_ADDON' })) {
            $card = @(Get-PlFlagged $c.Seat $c.Sku)
            $card.Count | Should -Be 1 -Because $c.Sku
            $card[0].Confidence | Should -Be 'Review' -Because $c.Sku
            [decimal]$card[0].Savings | Should -Be ([math]::Round([decimal](Get-SkuMonthlyPrice $c.Sku) * 12, 2)) -Because $c.Sku
            $card[0].Text | Should -Match ([regex]::Escape("$(Resolve-SkuFriendlyName $c.Sku) (likely redundant with Office 365 E3 -- the service is switched off on both for this user).")) -Because $c.Sku
            $card[0].Text | Should -Not -Match 'Switch th' -Because "$($c.Sku): nothing to switch on before removing it"
        }
        @(Get-PlFlagged $script:plBothOffFlat 'EXCHANGESTANDARD').Count | Should -Be 0 -Because 'CONTROL: master put no card on the Plan 1 seat'
        $flat = @(Get-PlFlagged $script:plBothOffArchiveFlat 'EXCHANGEARCHIVE_ADDON' 'High')
        $flat.Count | Should -Be 1 -Because 'CONTROL: the flat set booked the add-on, at High'
        $flat[0].Text | Should -Match ([regex]::Escape('Exchange Online Archiving for Exchange Online (included in Office 365 E3).'))
        [decimal]$flat[0].Savings | Should -Be ([math]::Round([decimal](Get-SkuMonthlyPrice 'EXCHANGEARCHIVE_ADDON') * 12, 2))
        # Matched through the alias, the standalone's own plan is read on its own names (review of
        # PR #326, round 3): switched off, the hedged card; live, the switch-on card.
        $alias = @(Get-PlFlagged $script:plBothOffAlias 'MDE_SMB' 'Review')
        $alias.Count | Should -Be 1
        $alias[0].Text | Should -Match ([regex]::Escape('Microsoft Defender for Business (likely redundant with Microsoft 365 E5 -- the service is switched off on both for this user).'))
        $alias[0].Text | Should -Not -Match 'Switch th'
        [decimal]$alias[0].Savings | Should -Be ([math]::Round([decimal](Get-SkuMonthlyPrice 'MDE_SMB') * 12, 2))
        $held = @(Get-PlFlagged $script:plHeldAlias 'MDE_SMB' 'Review')
        $held.Count | Should -Be 1 -Because 'CONTROL: Defender for Business live provides the service until E5''s plan is back on'
        $held[0].Text | Should -Match ([regex]::Escape('Switch that plan back on before removing Microsoft Defender for Business, which provides the service until then.'))
        # A licence that provides the service live claims the switched-off standalone first, at High.
        $live = @(Get-PlFlagged $script:plBothOffLive 'EXCHANGESTANDARD' 'High')
        $live.Count | Should -Be 1
        $live[0].Text | Should -Match ([regex]::Escape('Exchange Online (Plan 1) (included in Microsoft 365 Business Premium).'))
        # The standalone P2 switched off too: Governance's sentence still waits for the suite's plan.
        $p2 = @(Get-PlFlagged $script:plP2GovBothOff 'AAD_PREMIUM_P2' 'Review')
        $p2.Count | Should -Be 1
        $p2[0].Text | Should -Match ([regex]::Escape('Microsoft Entra ID P2 (likely redundant with Microsoft 365 E5 -- the service is switched off on both for this user).'))
        $p2[0].Text | Should -Match ([regex]::Escape('Once Microsoft 365 E5''s Microsoft Entra ID P2 plan is back on, the Microsoft Entra ID Governance license on this account keeps its Entra ID P1/P2 prerequisite through that plan, so removing the standalone P2 does not affect it.'))
    }
    It 'lets a licence that provides the service live claim the standalone before a bigger suite with the plan switched off' {
        $card = @(Get-PlFlagged $script:plTwo 'EXCHANGESTANDARD')
        $card.Count | Should -Be 1
        @($card[0].Metadata.FlaggedSkus | Sort-Object) -join ',' | Should -BeExactly 'ENTERPRISEPACK,EXCHANGESTANDARD'
        $card[0].Confidence | Should -Be 'Review' -Because 'Office 365 E3 goes only once Microsoft 365 E5''s Exchange plan is back on'
        $card[0].Text | Should -Match ([regex]::Escape('Exchange Online (Plan 1) (included in Office 365 E3);'))
        $card[0].Text | Should -Match ([regex]::Escape('Office 365 E3 (fully covered by Microsoft 365 E5, whose Exchange Online (Plan 2) plan is switched off for this user)'))
        $card[0].Text | Should -Match ([regex]::Escape('Switch that plan back on before removing Office 365 E3, which provides the service until then.'))
        [decimal]$card[0].Savings | Should -Be ([math]::Round(([decimal](Get-SkuMonthlyPrice 'ENTERPRISEPACK') + [decimal](Get-SkuMonthlyPrice 'EXCHANGESTANDARD')) * 12, 2))
        # Business Premium is not covered by Microsoft 365 E5: it stays, and the standalone's removal
        # is safe as the plans stand.
        $live = @(Get-PlFlagged $script:plLiveFirst 'EXCHANGESTANDARD' 'High')
        $live.Count | Should -Be 1
        @($live[0].Metadata.FlaggedSkus) -join ',' | Should -BeExactly 'EXCHANGESTANDARD'
        $live[0].Text | Should -Match ([regex]::Escape('Exchange Online (Plan 1) (included in Microsoft 365 Business Premium).'))
        $live[0].Text | Should -Not -Match 'Switch th'
    }
    It 'says it once for every licence put forward against the plan, in the plural' {
        $card = @(Get-PlFlagged $script:plTwoHeld 'EXCHANGESTANDARD')
        $card.Count | Should -Be 1
        @($card[0].Metadata.FlaggedSkus | Sort-Object) -join ',' | Should -BeExactly 'EXCHANGEARCHIVE_ADDON,EXCHANGESTANDARD'
        $card[0].Confidence | Should -Be 'Review'
        $card[0].Text | Should -Match ([regex]::Escape('Switch that plan back on before removing Exchange Online Archiving for Exchange Online and Exchange Online (Plan 1), which provide the service until then.'))
        [decimal]$card[0].Savings | Should -Be ([math]::Round(([decimal](Get-SkuMonthlyPrice 'EXCHANGEARCHIVE_ADDON') + [decimal](Get-SkuMonthlyPrice 'EXCHANGESTANDARD')) * 12, 2))
    }
    It 'says Governance keeps its prerequisite once the suite''s P2 plan is back on, never that it keeps it now' {
        $card = @(Get-PlFlagged $script:plP2Gov 'AAD_PREMIUM_P2' 'Review')
        $card.Count | Should -Be 1
        $card[0].Text | Should -Match ([regex]::Escape('Once Microsoft 365 E5''s Microsoft Entra ID P2 plan is back on, the Microsoft Entra ID Governance license on this account keeps its Entra ID P1/P2 prerequisite through that plan, so removing the standalone P2 does not affect it.'))
        $card[0].Text | Should -Not -Match 'already bundles'
        $live = @(Get-PlFlagged $script:plP2GovOn 'AAD_PREMIUM_P2' 'High')
        $live.Count | Should -Be 1 -Because 'CONTROL: the suite''s P2 live'
        $live[0].Text | Should -Match ([regex]::Escape('The Microsoft Entra ID Governance license on this account keeps its Entra ID P1/P2 prerequisite through the Entra ID P2 that Microsoft 365 E5 already bundles, so removing the standalone P2 does not affect it.'))
    }
    It 'puts Plan 2 forward at Review, hedged, beside Business Premium when both have the mailbox switched off' {
        $card = @(Get-PlFlagged $script:plBothOffP2Bp 'EXCHANGEENTERPRISE' 'Review')
        $card.Count | Should -Be 1
        $card[0].Text | Should -Match ([regex]::Escape('Exchange Online (Plan 2) (likely redundant with Microsoft 365 Business Premium -- the service is switched off on both for this user).'))
        $card[0].Text | Should -Not -Match 'Switch th'
        [decimal]$card[0].Savings | Should -Be ([math]::Round([decimal](Get-SkuMonthlyPrice 'EXCHANGEENTERPRISE') * 12, 2))
        @(Get-PlFlagged $script:plBothOffP2BpFlat 'EXCHANGEENTERPRISE').Count | Should -Be 0 -Because 'CONTROL: the flat set put no card here'
        @(Get-PlFlagged $script:plBothOffP2Bp50 'EXCHANGEENTERPRISE').Count | Should -Be 0 -Because 'a 50 GB held mailbox would shrink Plan 2''s'
        # A licence that provides the mailbox live claims Plan 2 first, at High -- though Business
        # Premium comes before Office 365 E3 in the provider order.
        $live = @(Get-PlFlagged $script:plBothOffP2Live 'EXCHANGEENTERPRISE' 'High')
        $live.Count | Should -Be 1
        $live[0].Text | Should -Match ([regex]::Escape('Exchange Online (Plan 2) (included in Office 365 E3)'))
    }
    It 'never puts Plan 2 forward against a held mailbox smaller than its own' {
        # Case 8 above is the same seat with the shipped catalogue's 100 GB Business mailbox.
        @(Get-PlFlagged $script:plHeld50 'EXCHANGEENTERPRISE').Count | Should -Be 0
    }
}