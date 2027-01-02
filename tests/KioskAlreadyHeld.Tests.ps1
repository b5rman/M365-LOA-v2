# KioskAlreadyHeld.Tests.ps1 -- 205-ExchangeKiosk on a seat whose other licence already provides Exchange
# Online Kiosk (owner decision, 2026-10-03).
#
# 205 proposed swapping a standalone Exchange Online (Plan 1) for Exchange Online Kiosk and booked Plan 1
# less Kiosk (EUR 3.50 - 1.73 = 1.77 a month, 21.24 a year) without asking whether another held licence
# already carried the Kiosk. Microsoft 365 F3, Office 365 F3, their EEA (no Teams) editions and a standalone
# Kiosk licence do, so on such a seat the card suggested buying a Kiosk the account already had, where
# removing the Plan 1 saves its whole price (42.00 a year). Test-SkuProvidesExchangeKiosk reads the held
# row's Kiosk token (the determined mailbox grant, never an assumed one); Get-SwitchedOffKioskLicenses reads
# which provider has its Kiosk plan switched off, and from WHICH map (the per-licence one is authoritative;
# the per-user set over-reads, so its evidence only asks the reader to verify). Microsoft does not let
# EXCHANGE_S_DESKLESS and EXCHANGE_S_STANDARD be assigned to one user together (Microsoft Learn, "Product
# names and service plan identifiers for licensing", "Service plans that cannot be assigned at the same
# time", read 2026-11-01), so an F3 + Plan 1 seat normally has F3's Kiosk plan off.
#
# Seats are built the way tests/RetainedArchiveAddOn.Tests.ps1 builds them (the per-user set and the
# per-licence map from Microsoft plan names through SkuInventory's own helpers, EffectiveSkuSet from
# Get-LoaEffectiveSkuSet) on the grid's own base and traits (tools/SeatSweep.Grid.psd1), the way
# tests/KioskClientWording.Tests.ps1 builds them. The purchase-path control texts are CAPTURED from a run
# of the code before this change, not typed. Every euro is rendered as the card writes it (invariant N2), so
# the pins read the same on every host. Every fixture is synthetic (contoso.com).
using module ..\modules\Classes.psm1
Set-StrictMode -Version Latest

# The cases are data built at DISCOVERY (Pester 5 reads -ForEach there); the seats and the captured texts they name are
# built in the BeforeAll below.
#
# The purchase-path control cases: a seat 205 writes a card for WITHOUT a held Kiosk (Plan 1 alone, or Plan 1 beside
# Microsoft 365 F1, which carries no mailbox and no Kiosk), one per text arm and per client wording. Their texts were
# captured from the code before this change; the Its compare them whole. Keys: Shape (a grid shape), Clients (the mail
# clients the email app report observed), Archive (a measured 1.5 GB archive), CaMdo (a Conditional Access policy and a
# Defender policy in scope), ExoUnverified (Exchange data not collected), DropToken (a data token removed from the
# tenant), RemovePrice / RemoveName (a price row or catalogue name removed for the run), ExtraSku (a third licence).
$khControlCases = @(
    @{ Name = 'booked-owa';                    Shape = 'exMeasuredWeb';         Clients = @('OWA');  Savings = 21.24; Confidence = 'Medium' }
    @{ Name = 'booked-noclient';               Shape = 'exMeasuredWeb';         Clients = @();       Savings = 21.24; Confidence = 'Medium' }
    @{ Name = 'booked-pop3';                   Shape = 'exMeasuredLegacy';      Clients = @();       Savings = 21.24; Confidence = 'Medium' }
    @{ Name = 'booked-owa-camdo';              Shape = 'exMeasuredWeb';         Clients = @('OWA');  Savings = 21.24; Confidence = 'Medium'; CaMdo = $true }
    @{ Name = 'booked-owa-archive-eoa-held';   Shape = 'exMeasuredArchiveWeb';  Clients = @('OWA');  Savings = 21.24; Confidence = 'Medium'; Archive = $true; ExtraSku = 'EXCHANGEARCHIVE_ADDON' }
    @{ Name = 'zero-delta-archive';            Shape = 'exMeasuredArchiveWeb';  Clients = @('OWA');  Savings = 0;     Confidence = 'Review'; Archive = $true }
    @{ Name = 'hold-demoted-owa';              Shape = 'exMeasuredWeb';         Clients = @('OWA');  Savings = 0;     Confidence = 'Review'; ExoUnverified = $true }
    @{ Name = 'hold-demoted-archive';          Shape = 'exMeasuredArchiveWeb';  Clients = @('OWA');  Savings = 0;     Confidence = 'Review'; Archive = $true; ExoUnverified = $true }
    @{ Name = 'hold-demoted-archive-eoa-held'; Shape = 'exMeasuredArchiveWeb';  Clients = @('OWA');  Savings = 0;     Confidence = 'Review'; Archive = $true; ExoUnverified = $true; ExtraSku = 'EXCHANGEARCHIVE_ADDON' }
    @{ Name = 'unmeasured-client';             Shape = 'exMeasuredWeb';         Clients = @();       Savings = 0;     Confidence = 'Review'; DropToken = @('EmailAppUsageData') }
    @{ Name = 'unmeasured-archive';            Shape = 'exMeasuredArchiveWeb';  Clients = @();       Savings = 0;     Confidence = 'Review'; Archive = $true; DropToken = @('EmailAppUsageData') }
    @{ Name = 'unmeasured-archive-eoa-held';   Shape = 'exMeasuredArchiveWeb';  Clients = @();       Savings = 0;     Confidence = 'Review'; Archive = $true; DropToken = @('EmailAppUsageData'); ExtraSku = 'EXCHANGEARCHIVE_ADDON' }
    @{ Name = 'missing-kiosk-price';           Shape = 'exMeasuredWeb';         Clients = @('OWA');  Savings = 0;     Confidence = 'Review'; RemovePrice = @('EXCHANGEDESKLESS') }
    @{ Name = 'missing-p1-price';              Shape = 'exMeasuredWeb';         Clients = @('OWA');  Savings = 0;     Confidence = 'Review'; RemovePrice = @('EXCHANGESTANDARD') }
    @{ Name = 'missing-both-prices';           Shape = 'exMeasuredWeb';         Clients = @('OWA');  Savings = 0;     Confidence = 'Review'; RemovePrice = @('EXCHANGESTANDARD', 'EXCHANGEDESKLESS') }
    @{ Name = 'missing-eoa-price';             Shape = 'exMeasuredArchiveWeb';  Clients = @('OWA');  Savings = 0;     Confidence = 'Review'; Archive = $true; RemovePrice = @('EXCHANGEARCHIVE_ADDON') }
    @{ Name = 'missing-catalogue-name';        Shape = 'exMeasuredWeb';         Clients = @('OWA');  Savings = 0;     Confidence = 'Review'; RemoveName = 'EXCHANGEDESKLESS' }
)
# The six seats whose other licence provides a Kiosk (Microsoft 365 F3 with its Kiosk plan live and switched off, Office 365 F3,
# a standalone Kiosk, and the two EEA spellings): the whole Plan 1 is booked on each.
$khHeldSeats = @(
    @{ Case = 'Microsoft 365 F3, Kiosk plan live';        Skus = @('SPE_F1', 'EXCHANGESTANDARD');                         Off = @{};                                                Licence = 'Microsoft 365 F3' }
    @{ Case = 'Microsoft 365 F3, Kiosk plan switched off'; Skus = @('SPE_F1', 'EXCHANGESTANDARD');                         Off = @{ 'SPE_F1' = @('EXCHANGE_S_DESKLESS') };           Licence = 'Microsoft 365 F3' }
    @{ Case = 'Office 365 F3';                            Skus = @('DESKLESSPACK', 'EXCHANGESTANDARD');                   Off = @{};                                                Licence = 'Office 365 F3' }
    @{ Case = 'a standalone Kiosk';                       Skus = @('EXCHANGEDESKLESS', 'EXCHANGESTANDARD');               Off = @{};                                                Licence = 'Exchange Online Kiosk' }
    @{ Case = 'Microsoft 365 F3 EEA (no Teams)';          Skus = @('Microsoft_365_F3_EEA_(no_Teams)', 'EXCHANGESTANDARD'); Off = @{};                                                Licence = 'Microsoft 365 F3 EEA (no Teams)' }
    @{ Case = 'Office 365 F3 EEA (no Teams)';             Skus = @('Office_365_F3_EEA_(no_Teams)', 'EXCHANGESTANDARD');   Off = @{};                                                Licence = 'Office 365 F3 EEA (no Teams)' }
)

BeforeAll {
    Set-StrictMode -Version Latest
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
    $script:khSku = Import-Module "$PSScriptRoot\..\modules\SkuInventory.psm1" -Force -DisableNameChecking -PassThru
    $script:khRoot = (Resolve-Path "$PSScriptRoot\..").Path
    $script:khSkuData = Initialize-SkuData -ScriptRoot $script:khRoot -WarningAction SilentlyContinue
    $script:khGrid = Import-PowerShellDataFile -Path (Join-Path $script:khRoot 'tools\SeatSweep.Grid.psd1') -SkipLimitCheck
    $script:khScenarios = @(Import-Scenarios -Path (Join-Path $script:khRoot 'scenarios'))
    $script:khDef = @($script:khScenarios | Where-Object { $_.Tag -eq 'EXO_KIOSK' })[0]
    $script:khUpn = 'testuser@contoso.com'
    # Microsoft's plan names on the licences these seats switch plans off on (what Graph's subscribedSkus gives).
    $script:khCarried = @{
        'SPE_F1'                          = @('EXCHANGE_S_DESKLESS')
        'DESKLESSPACK'                    = @('EXCHANGE_S_DESKLESS')
        'Microsoft_365_F3_EEA_(no_Teams)' = @('EXCHANGE_S_DESKLESS')
        'Office_365_F3_EEA_(no_Teams)'    = @('EXCHANGE_S_DESKLESS')
        'EXCHANGEDESKLESS'                = @('EXCHANGE_S_DESKLESS')
        'EXCHANGESTANDARD'                = @('EXCHANGE_S_STANDARD')
        'EXCHANGEARCHIVE_ADDON'           = @('EXCHANGE_S_ARCHIVE_ADDON')
        'SPE_F5_COMP'                     = @('EXCHANGE_S_ARCHIVE_ADDON')
    }

    function script:Get-KhEur([decimal]$Value) { return "$([char]0x20AC)$($Value.ToString('N2', [cultureinfo]::InvariantCulture))" }

    # The user's disabled plans from SkuInventory's own helpers: the per-user set, or with -PerLicense the
    # per-licence map (part number -> that licence's own switched-off plan names and tokens, PR #326).
    function script:Get-KhDisabled {
        param([string[]]$Skus, [hashtable]$Off, [switch]$PerLicense)
        $plans = @{}; $parts = @{}; $names = [System.Collections.Generic.List[string]]::new()
        foreach ($s in $Skus) {
            $plans[$s] = @(foreach ($n in @($script:khCarried[$s])) { if ($n) { [PSCustomObject]@{ ServicePlanId = $n; ServicePlanName = $n } } })
            $parts[$s] = $s
            foreach ($n in @($script:khCarried[$s])) { if ($n) { $names.Add($n) } }
        }
        $map = & $script:khSku { param($N, $S) Get-LoaPlanNameToStringIdMap -ServicePlanNames $N -SuiteIncludes $S } $names.ToArray() $script:khSkuData.SuiteIncludes
        $assigned = @(foreach ($s in $Skus) { @{ skuId = $s; disabledPlans = @(if ($Off.ContainsKey($s)) { $Off[$s] }) } })
        if ($PerLicense) {
            return (& $script:khSku { param($A, $P, $M, $I, $S) Get-LoaUserLicenseOffTokenMap -AssignedLicenses $A -SkuIdToServicePlans $P -PlanNameToStringId $M -SkuIdToPartNumber $I -SuiteIncludes $S } $assigned $plans $map $parts $script:khSkuData.SuiteIncludes)
        }
        $set = & $script:khSku { param($A, $P, $M, $I, $S) Get-LoaUserDisabledPlanSet -AssignedLicenses $A -SkuIdToServicePlans $P -PlanNameToStringId $M -SkuIdToPartNumber $I -SuiteIncludes $S } $assigned $plans $map $parts $script:khSkuData.SuiteIncludes
        return , $set
    }

    # A seat of the grid (the Base, the shape's traits, the stack, its prices) with the inventory's own off maps
    # for what -Off switches off, EffectiveSkuSet and Capabilities as the audit derives them, Enterprise family.
    # -Override sets [UserContext] properties after the traits; -DropToken removes a data token from the tenant;
    # -TenantPatch sets tenant keys last.
    function script:New-KhSeat {
        param([string]$Shape = 'exMeasuredWeb', [string[]]$Skus, [hashtable]$Off = @{}, [hashtable]$Override = @{}, [string[]]$DropToken = @(), [hashtable]$TenantPatch = @{})
        if (-not $script:khGrid.Shapes.ContainsKey($Shape)) { throw "no grid shape '$Shape'" }
        $set = Get-KhDisabled -Skus $Skus -Off $Off
        $byLicence = Get-KhDisabled -Skus $Skus -Off $Off -PerLicense
        $ctx = [UserContext]::new()
        foreach ($k in $script:khGrid.Base.Keys) { $ctx.$k = $script:khGrid.Base[$k] }
        foreach ($tn in @($script:khGrid.Shapes[$Shape])) {
            $bag = $script:khGrid.Traits[$tn]
            foreach ($k in $bag.Keys) {
                if ($k.StartsWith('_')) { throw "the harness does not model $k ($tn)" }
                $ctx.$k = $bag[$k]
            }
        }
        foreach ($k in $Override.Keys) { $ctx.$k = $Override[$k] }
        $ctx.SkuList = [string[]]$Skus
        $monthly = [decimal]0
        foreach ($s in $Skus) { $monthly += (ConvertTo-StableDecimal (Get-SkuMonthlyPrice $s)) }
        $ctx.MonthlyCost = [math]::Round($monthly, 2); $ctx.AnnualCost = [math]::Round($monthly * 12, 2)
        $ctx.LicenseFriendly = ($Skus -join '+')
        # UserContext.psm1's build: per licence, as the audit hands it the user's entry only when a plan is off.
        $offEntry = $null
        if ($byLicence.Count -gt 0) { $offEntry = $byLicence }
        $ctx.EffectiveSkuSet = Get-LoaEffectiveSkuSet -SkuList $Skus -SuiteIncludes $script:khSkuData.SuiteIncludes -DisabledPlans $set -LicenseOffTokens $offEntry
        $ctx.Capabilities = Merge-UserCapabilities -SkuList $ctx.SkuList
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $tenant = @{}
        foreach ($k in $script:khGrid.Tenant.Keys) {
            $v = $script:khGrid.Tenant[$k]
            if ($v -is [System.Collections.IDictionary]) { $v = $v.Clone() } elseif ($v -is [array]) { $v = @($v) }
            $tenant[$k] = $v
        }
        $tenant.AvailableData = @($tenant.AvailableData | Where-Object { $_ -notin $DropToken })
        $tenant.SkuData = $script:khSkuData; $tenant.TenantFamily = 'Enterprise'
        # A complete, empty DLP read: without one a move that removes the Exchange DLP right is held (audit finding 37).
        $tenant.ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }
        $tenant.Lookups = @{ Activations = @{} }
        # Both maps are always present in the inventory's output (empty for a user with nothing switched off).
        $tenant.UserDisabledPlansMap = @{}; $tenant.UserLicenseOffTokensMap = @{}
        if ($set.Count -gt 0) { $tenant.UserDisabledPlansMap[$ctx.UPN] = $set }
        if ($byLicence.Count -gt 0) { $tenant.UserLicenseOffTokensMap[$ctx.UPN] = $byLicence }
        foreach ($k in $TenantPatch.Keys) { $tenant[$k] = $TenantPatch[$k] }
        return @{ Ctx = $ctx; Tenant = $tenant; Set = $set; ByLicence = $byLicence }
    }

    # The earlier results a test hands 205, in the engine's own container.
    function script:New-KhPriorMap {
        param([object[]]$Prior = @())
        $priorMap = [System.Collections.Generic.Dictionary[string, System.Collections.Generic.List[Recommendation]]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($p in $Prior) {
            if (-not $priorMap.ContainsKey($p.Tag)) { $priorMap[$p.Tag] = [System.Collections.Generic.List[Recommendation]]::new() }
            $priorMap[$p.Tag].Add($p)
        }
        return $priorMap
    }
    # 205 alone on a seat, with the earlier results a test hands it (the card, or $null).
    function script:Invoke-KhKiosk {
        param($Seat, [object[]]$Prior = @())
        return (& $script:khDef.Evaluate $Seat.Ctx (New-KhPriorMap $Prior) $Seat.Tenant)
    }
    # The FULL scenario set through the engine, in priority order.
    # (The leading comma keeps a one-card or empty result an array: under strict mode .Count on a bare card is an error.)
    function script:Invoke-KhSet {
        param($Seat)
        return , @(Invoke-Scenarios -Scenarios $script:khScenarios -Context $Seat.Ctx -TenantContext $Seat.Tenant)
    }
    function script:Get-KhRec { param($Recs, [string]$Tag) return , @($Recs | Where-Object { $_.Tag -eq $Tag }) }
    # An earlier card as a scenario leaves it: a tag, a figure, and the metadata a later card reads.
    function script:New-KhPrior {
        param([string]$Tag, [decimal]$Savings, [hashtable]$Metadata = @{})
        $r = [Recommendation]::new()
        $r.Tag = $Tag; $r.Savings = $Savings; $r.Tier = 2; $r.Confidence = 'High'; $r.Metadata = $Metadata
        return $r
    }
    function script:Join-KhTraits { $h = @{}; foreach ($t in $args) { foreach ($k in $t.Keys) { $h[$k] = $t[$k] } }; return $h }
    # The clients the email app report observed, as UserContext builds them from its per-client cells.
    function script:Get-KhClients([string[]]$Names) {
        $row = [ordered]@{}
        foreach ($n in $Names) {
            switch ($n) { 'OWA' { $row['Outlook For Web'] = 'True' } 'POP3' { $row['POP3 App'] = 'True' } 'SMTP' { $row['SMTP App'] = 'True' } }
        }
        return @{ EmailApp = [PSCustomObject]$row; EmailClientsStr = (($Names | Sort-Object) -join '; '); UsesOutlookWeb = ($Names -contains 'OWA') }
    }

    # The browser-only seat: OWA observed, 100 emails, 1,500 MB, no archive, enabled, recent sign-in.
    $script:khOwa = Get-KhClients @('OWA')
    $script:khArchive = @{ ArchiveSizeMB = 1536 }
    $script:khF3P1 = @('SPE_F1', 'EXCHANGESTANDARD')
    $script:khF1P1 = @('M365_F1', 'EXCHANGESTANDARD')
    $script:khF3Off = @{ 'SPE_F1' = @('EXCHANGE_S_DESKLESS') }
    # The sentences the card says about the Kiosk plan (the owner's wording), by what the inventory can say.
    $script:khOffSentence = ' Its Exchange Kiosk plan is switched off for this account, as Microsoft does not allow it beside Exchange Plan 1; switch it back on in the same change that removes Exchange Plan 1, or the mailbox has no Exchange plan.'
    $script:khVerifySentence = " Verify that this license's Exchange Kiosk plan is enabled as part of removing Exchange Plan 1."
    $script:khPlan = @{ off = $script:khOffSentence; verify = $script:khVerifySentence; none = '' }
    # The sentences that differ between the held card (Microsoft 365 F3 beside the Plan 1) and its purchase-path twin
    # (Microsoft 365 F1 in its place), with the card's own euro rendering.
    $script:khHas = 'This account already has Exchange Kiosk through its Microsoft 365 F3 license'
    $script:khMove = "$($script:khHas): moving the mailbox onto it and removing Exchange Plan 1"
    # The sentences of the card where a booked Teams-unbundling swap (090) moves the provider to a no-Teams edition that still
    # provides the Kiosk (the D-K3 follow-up of PR #392): the replacement is named, and its Kiosk plan is one to verify.
    $script:khSwapHas = 'This account would keep Exchange Kiosk through the Microsoft 365 F3 EEA (no Teams) license proposed in place of its Microsoft 365 F3'
    $script:khSwapMove = "$($script:khSwapHas): moving the mailbox onto it and removing Exchange Plan 1"
    $script:khSwapTarget = 'Microsoft_365_F3_EEA_(no_Teams)'
    $script:khPurchaseBooked = "Exchange Kiosk without the Exchange Online Archiving add-on costs $(Get-KhEur 1.73)/mo and may be a better fit. Savings: $(Get-KhEur 1.77)/mo ($(Get-KhEur 21.24)/yr)."
    $script:khHeldSavings = "Savings: $(Get-KhEur 3.50)/mo ($(Get-KhEur 42.00)/yr)."
    $script:khPurchaseFuture = "Exchange Kiosk without the Exchange Online Archiving add-on at $(Get-KhEur 1.73)/mo would free approximately $(Get-KhEur 1.77)/mo ($(Get-KhEur 21.24)/yr)."
    $script:khHeldFuture = "moving the mailbox onto the Exchange Kiosk included in its Microsoft 365 F3 license and removing Exchange Plan 1 would free approximately $(Get-KhEur 3.50)/mo ($(Get-KhEur 42.00)/yr)."
    $script:khSupplPurchase = 'Archive status also could not be verified this run. The action considered here is a plan downgrade rather than a license removal, but Exchange Online Kiosk without the Archiving add-on supports neither holds nor archives, so confirm both before switching plans.'
    $script:khSupplHeld = 'Archive status also could not be verified this run. Exchange Online Kiosk without the Archiving add-on supports neither holds nor archives, so confirm both before removing Exchange Plan 1.'
    $script:khCaMdo = @{ CaPolicies = 'Require MFA'; MatchedScopedCaPolicy = $true; MdoCoverageNonBuiltIn = $true; MdoPolicyCoverage = 'Standard Preset' }
    # The twin's text with each (from, to) pair applied once, in order; a pair whose 'from' the text lacks is an error, so a
    # held card is only ever EXPECTED to differ from its twin in the sentences the test names.
    function script:Convert-KhTwin {
        param([string]$Twin, [object[]]$Pairs)
        $out = $Twin
        foreach ($pair in $Pairs) {
            $from = [string]$pair[0]; $to = [string]$pair[1]
            $at = $out.IndexOf($from, [StringComparison]::Ordinal)
            if ($at -lt 0) { throw "the twin does not contain: $from" }
            $out = $out.Substring(0, $at) + $to + $out.Substring($at + $from.Length)
        }
        return $out
    }
    # Which sentence about the Kiosk plan a card carries: 'off', 'verify', 'none' (or 'both', which no card should).
    function script:Get-KhPlanKind {
        param([string]$Text)
        $off = $Text.Contains($script:khOffSentence); $verify = $Text.Contains($script:khVerifySentence)
        if ($off -and $verify) { return 'both' }
        if ($off) { return 'off' }
        if ($verify) { return 'verify' }
        return 'none'
    }

    # The PURCHASE-PATH texts of 205 as the code before this change wrote them, captured on 2026-11-01 from the base
    # (master 9e35adf3) on the seats the control cases above describe, every euro amount as {eur:N.NN} (expanded with the
    # card's own invariant N2). One entry per case for Plan 1 alone; "<case>/f1" only where the
    # Microsoft 365 F1 seat reads differently (F1 carries Entra ID P1, so no Conditional Access sentence is written for it).
    $script:khMasterText = @{
        'booked-owa' = 'Has Exchange Plan 1 ({eur:3.50}/mo) but uses OWA only, 1.5 GB storage (< 2 GB), 100 emails (20 sent, 80 received), web-only access -- no Outlook desktop client observed in the report period.  Exchange Kiosk without the Exchange Online Archiving add-on costs {eur:1.73}/mo and may be a better fit. Savings: {eur:1.77}/mo ({eur:21.24}/yr).'
        'booked-noclient' = 'Has Exchange Plan 1 ({eur:3.50}/mo), 1.5 GB storage (< 2 GB), 100 emails (20 sent, 80 received) -- no Outlook desktop client observed in the report period.  Exchange Kiosk without the Exchange Online Archiving add-on costs {eur:1.73}/mo and may be a better fit. Savings: {eur:1.77}/mo ({eur:21.24}/yr).'
        'booked-pop3' = 'Has Exchange Plan 1 ({eur:3.50}/mo) but uses POP3 only, 1.5 GB storage (< 2 GB), 150 emails (50 sent, 100 received) -- no Outlook desktop client observed in the report period. Exchange Kiosk supports POP, though not IMAP.  Exchange Kiosk without the Exchange Online Archiving add-on costs {eur:1.73}/mo and may be a better fit. Savings: {eur:1.77}/mo ({eur:21.24}/yr).'
        'booked-owa-camdo' = 'Has Exchange Plan 1 ({eur:3.50}/mo) but uses OWA only, 1.5 GB storage (< 2 GB), 100 emails (20 sent, 80 received), web-only access -- no Outlook desktop client observed in the report period.  Exchange Kiosk without the Exchange Online Archiving add-on costs {eur:1.73}/mo and may be a better fit. Savings: {eur:1.77}/mo ({eur:21.24}/yr). Neither Exchange Plan 1 nor Exchange Kiosk includes Entra P1 ({eur:6.41}/mo) for 1 CA policy and MDO P1 ({eur:1.73}/mo) for 1 Defender policy. This is a pre-existing gap the downgrade does not change -- consider adding the missing license(s) or excluding the account from that policy scope.'
        'booked-owa-camdo/f1' = 'Has Exchange Plan 1 ({eur:3.50}/mo) but uses OWA only, 1.5 GB storage (< 2 GB), 100 emails (20 sent, 80 received), web-only access -- no Outlook desktop client observed in the report period.  Exchange Kiosk without the Exchange Online Archiving add-on costs {eur:1.73}/mo and may be a better fit. Savings: {eur:1.77}/mo ({eur:21.24}/yr). Neither Exchange Plan 1 nor Exchange Kiosk includes MDO P1 ({eur:1.73}/mo) for 1 Defender policy. This is a pre-existing gap the downgrade does not change -- consider adding the missing license(s) or excluding the account from that policy scope.'
        'booked-owa-archive-eoa-held' = 'Has Exchange Plan 1 ({eur:3.50}/mo) but uses OWA only, 1.5 GB storage (< 2 GB), 100 emails (20 sent, 80 received), web-only access -- no Outlook desktop client observed in the report period. The archive is provisioned and measured at 1536 MB. Exchange Kiosk costs {eur:1.73}/mo as the replacement license and may be a better fit. The retained Exchange Online Archiving add-on remains separately licensed at {eur:2.60}/mo. Savings: {eur:1.77}/mo ({eur:21.24}/yr).'
        'zero-delta-archive' = 'Has Exchange Plan 1 ({eur:3.50}/mo) and uses OWA only, 1.5 GB storage (< 2 GB), 100 emails (20 sent, 80 received), web-only access -- no Outlook desktop client observed in the report period. The archive is provisioned and measured at 1536 MB. Exchange Kiosk paired with Exchange Online Archiving costs {eur:4.33}/mo as a complete archive-safe target. That combination produces no positive saving at current pricing, so no change is proposed.'
        'hold-demoted-owa' = 'Has Exchange Plan 1 ({eur:3.50}/mo) but uses OWA only, 1.5 GB storage (< 2 GB), 100 emails (20 sent, 80 received), web-only access -- no Outlook desktop client observed in the report period.  If hold state is clear, Exchange Kiosk without the Exchange Online Archiving add-on at {eur:1.73}/mo would free approximately {eur:1.77}/mo ({eur:21.24}/yr). NOTE: Exchange Online mailbox data is not available for this account, so hold status could not be verified -- confirm no hold or retention policy applies before removing the license. Archive status also could not be verified this run. The action considered here is a plan downgrade rather than a license removal, but Exchange Online Kiosk without the Archiving add-on supports neither holds nor archives, so confirm both before switching plans.'
        'hold-demoted-archive' = 'Has Exchange Plan 1 ({eur:3.50}/mo) and uses OWA only, 1.5 GB storage (< 2 GB), 100 emails (20 sent, 80 received), web-only access -- no Outlook desktop client observed in the report period. The archive is provisioned and measured at 1536 MB. Exchange Kiosk paired with Exchange Online Archiving costs {eur:4.33}/mo as a complete archive-safe target. That combination produces no positive saving at current pricing, so no change is proposed. NOTE: Exchange Online mailbox data is not available for this account, so hold status could not be verified -- confirm no hold or retention policy applies before removing the license. The proposed target includes Exchange Online Archiving, but confirm the mailbox hold state before switching plans.'
        'hold-demoted-archive-eoa-held' = 'Has Exchange Plan 1 ({eur:3.50}/mo) but uses OWA only, 1.5 GB storage (< 2 GB), 100 emails (20 sent, 80 received), web-only access -- no Outlook desktop client observed in the report period. The archive is provisioned and measured at 1536 MB. If hold state is clear, Exchange Kiosk at {eur:1.73}/mo as the replacement license would free approximately {eur:1.77}/mo ({eur:21.24}/yr). The retained Exchange Online Archiving add-on remains separately licensed at {eur:2.60}/mo. NOTE: Exchange Online mailbox data is not available for this account, so hold status could not be verified -- confirm no hold or retention policy applies before removing the license. The proposed target includes Exchange Online Archiving, but confirm the mailbox hold state before switching plans.'
        'unmeasured-archive-eoa-held' = 'Has Exchange Plan 1 ({eur:3.50}/mo), 1.5 GB storage (< 2 GB), 100 emails (20 sent, 80 received). Desktop/mobile client usage could not be measured this run (the email app usage report was unavailable) -- verify no Outlook desktop or mobile client is in use before downgrading. The archive is provisioned and measured at 1536 MB. If confirmed OWA-only, Exchange Kiosk at {eur:1.73}/mo as the replacement license would free approximately {eur:1.77}/mo ({eur:21.24}/yr). The retained Exchange Online Archiving add-on remains separately licensed at {eur:2.60}/mo.'
        'unmeasured-client' = 'Has Exchange Plan 1 ({eur:3.50}/mo), 1.5 GB storage (< 2 GB), 100 emails (20 sent, 80 received). Desktop/mobile client usage could not be measured this run (the email app usage report was unavailable) -- verify no Outlook desktop or mobile client is in use before downgrading.  If confirmed OWA-only, Exchange Kiosk without the Exchange Online Archiving add-on at {eur:1.73}/mo would free approximately {eur:1.77}/mo ({eur:21.24}/yr).'
        'unmeasured-archive' = 'Has Exchange Plan 1 ({eur:3.50}/mo) and has 1.5 GB storage (< 2 GB), 100 emails (20 sent, 80 received). Desktop/mobile client usage could not be measured this run (the email app usage report was unavailable) -- verify no Outlook desktop or mobile client is in use before downgrading. The archive is provisioned and measured at 1536 MB. Exchange Kiosk paired with Exchange Online Archiving costs {eur:4.33}/mo as a complete archive-safe target. That combination produces no positive saving at current pricing, so no change is proposed.'
        'missing-kiosk-price' = 'Has Exchange Plan 1 and uses OWA only, 1.5 GB storage (< 2 GB), 100 emails (20 sent, 80 received), web-only access -- no Outlook desktop client observed in the report period.  Exchange Kiosk without the Exchange Online Archiving add-on may be a suitable downgrade target. The Exchange Kiosk target price is not in the current price list. A savings figure cannot be calculated; review the missing price information and confirm hold/archive requirements before quantifying this opportunity.'
        'missing-p1-price' = 'Has Exchange Plan 1 and uses OWA only, 1.5 GB storage (< 2 GB), 100 emails (20 sent, 80 received), web-only access -- no Outlook desktop client observed in the report period.  Exchange Kiosk without the Exchange Online Archiving add-on may be a suitable downgrade target. The held Exchange Plan 1 price is not in the current price list. A savings figure cannot be calculated; review the missing price information and confirm hold/archive requirements before quantifying this opportunity.'
        'missing-both-prices' = 'Has Exchange Plan 1 and uses OWA only, 1.5 GB storage (< 2 GB), 100 emails (20 sent, 80 received), web-only access -- no Outlook desktop client observed in the report period.  Exchange Kiosk without the Exchange Online Archiving add-on may be a suitable downgrade target. Prices for the held Exchange Plan 1 and the Exchange Kiosk target are not in the current price list. A savings figure cannot be calculated; review the missing price information and confirm hold/archive requirements before quantifying this opportunity.'
        'missing-eoa-price' = 'Has Exchange Plan 1 and uses OWA only, 1.5 GB storage (< 2 GB), 100 emails (20 sent, 80 received), web-only access -- no Outlook desktop client observed in the report period. The archive is provisioned and measured at 1536 MB. Exchange Kiosk paired with Exchange Online Archiving may be a suitable downgrade target. The required Exchange Online Archiving price is not in the current price list. A savings figure cannot be calculated; review the missing price information and confirm hold/archive requirements before quantifying this opportunity.'
        'missing-catalogue-name' = 'Has Exchange Plan 1 and uses OWA only, 1.5 GB storage (< 2 GB), 100 emails (20 sent, 80 received), web-only access -- no Outlook desktop client observed in the report period.  Exchange Kiosk without the Exchange Online Archiving add-on may be a suitable downgrade target. The current catalogue does not establish Exchange Kiosk as an eligible mailbox target. A savings figure cannot be calculated; review the missing price information and confirm hold/archive requirements before quantifying this opportunity.'
    }
    function script:Expand-KhEur {
        param([string]$Template)
        return [regex]::Replace($Template, '\{eur:(?<n>\d[\d,]*\.\d{2})\}', [System.Text.RegularExpressions.MatchEvaluator] {
            param($m)
            Get-KhEur ([decimal]::Parse($m.Groups['n'].Value, [System.Globalization.CultureInfo]::InvariantCulture))
        })
    }

    # The browser-only seat (OWA observed), Plan 1 and whatever else $Skus holds.
    function script:New-KhOwaSeat {
        param([string[]]$Skus, [hashtable]$Off = @{}, [hashtable]$Override = @{}, [string]$Shape = 'exMeasuredWeb', [hashtable]$TenantPatch = @{}, [string[]]$DropToken = @())
        return (New-KhSeat -Shape $Shape -Skus $Skus -Off $Off -Override (Join-KhTraits $script:khOwa $Override) -TenantPatch $TenantPatch -DropToken $DropToken)
    }
    # 205 on the seat a control case describes, with its price rows or catalogue name removed for the call only.
    function script:Invoke-KhControl {
        param($Case, [string[]]$Skus)
        # The optional keys are read through the indexer: under strict mode a missing key read as a property is an error.
        $held = @($Skus)
        if ($Case['ExtraSku']) { $held += $Case['ExtraSku'] }
        $override = @{}
        if ($Case['Clients']) { $override = Get-KhClients @($Case['Clients']) }
        if ($Case['Archive']) { $override = Join-KhTraits $override $script:khArchive }
        if ($Case['CaMdo']) { $override = Join-KhTraits $override @{ CaPolicies = 'Require MFA'; MatchedScopedCaPolicy = $true; MdoCoverageNonBuiltIn = $true; MdoPolicyCoverage = 'Standard Preset' } }
        $patch = @{}
        if ($Case['ExoUnverified']) { $patch = @{ ExoConnected = $false } }
        $drop = [string[]]@()
        if ($Case['DropToken']) { $drop = [string[]]$Case['DropToken'] }
        $savedPrices = @{}
        $savedName = $null
        try {
            foreach ($price in @($Case['RemovePrice'])) {
                if ($price) { $savedPrices[$price] = $script:khSkuData.MonthlyPrices[$price]; [void]$script:khSkuData.MonthlyPrices.Remove($price) }
            }
            if ($Case['RemoveName']) { $savedName = $script:khSkuData.FriendlyNames[$Case['RemoveName']]; [void]$script:khSkuData.FriendlyNames.Remove($Case['RemoveName']) }
            $seat = New-KhSeat -Shape $Case['Shape'] -Skus $held -Override $override -DropToken $drop -TenantPatch $patch
            return (Invoke-KhKiosk -Seat $seat)
        } finally {
            foreach ($price in $savedPrices.Keys) { $script:khSkuData.MonthlyPrices[$price] = $savedPrices[$price] }
            if ($Case['RemoveName']) { $script:khSkuData.FriendlyNames[$Case['RemoveName']] = $savedName }
        }
    }
    # A price row (or a catalogue name) removed or replaced for ONE call; the catalogue is shared, so it is always put back.
    function script:Use-KhPrice {
        param([string]$Sku, $Value, [scriptblock]$Run)
        $prices = $script:khSkuData.MonthlyPrices
        $had = $prices.ContainsKey($Sku); $saved = if ($had) { $prices[$Sku] } else { $null }
        try {
            if ($null -eq $Value) { [void]$prices.Remove($Sku) } else { $prices[$Sku] = (ConvertTo-StableDecimal $Value) }
            return (& $Run)
        } finally {
            if ($had) { $prices[$Sku] = $saved } else { [void]$prices.Remove($Sku) }
        }
    }
    function script:Use-KhName {
        param([string]$Sku, [scriptblock]$Run)
        $names = $script:khSkuData.FriendlyNames
        $saved = $names[$Sku]
        try { [void]$names.Remove($Sku); return (& $Run) } finally { $names[$Sku] = $saved }
    }
    # The row Build-UserRow writes for a seat and the cards the full scenario set left on it.
    function script:Get-KhRow {
        param($Seat, $Recs)
        return (Build-UserRow -Context $Seat.Ctx -Recommendations $Recs -PrimaryCategory (Get-PrimaryCategory -Results $Recs) -SkuInventoryData @{})
    }
    # A money column of the row, asserted present and typed before it is read (a [decimal] cast of a blank reads 0).
    function script:Get-KhRowMoney {
        param($Row, [string]$Column)
        $p = $Row.PSObject.Properties[$Column]
        if ($null -eq $p) { throw "the row has no column '$Column'" }
        if ($p.Value -isnot [decimal]) { throw "the row's '$Column' is not a [decimal]: '$($p.Value)' ($($p.Value.GetType().Name))" }
        return (ConvertTo-StableDecimal $p.Value)
    }

    # -- the real dashboard chain (the way tests/CardWordingRender.Tests.ps1 runs it) --
    # The rows go to a CSV, M365-Heatmap.ps1 emits its page from it, and cleanBody / extractAmount / styleNotes /
    # formatRecBody / formatRec are lifted out of the EMITTED page and run in node, so the splitter, the advisory
    # partition and the chip extractor act on the card as they do for a reader.
    function script:Get-KhJsBlock {
        param([string]$Html, [string]$Start, [string]$End)
        $from = $Html.IndexOf($Start, [StringComparison]::Ordinal)
        if ($from -lt 0) { throw "Rendered heatmap did not contain: $Start" }
        $to = $Html.IndexOf($End, $from, [StringComparison]::Ordinal)
        if ($to -lt $from) { throw "Rendered heatmap did not contain, after '$Start': $End" }
        return $Html.Substring($from, $to - $from)
    }
    # (Callers wrap these in @(...): the result is unrolled on the way out, and under strict mode .Count of a bare string is an error.)
    function script:Get-KhBullets {
        param([string]$Card)
        return @([regex]::Matches($Card, '<li style="margin-bottom:4px;line-height:1.5">(?<text>.*?)</li>') |
            ForEach-Object { [System.Net.WebUtility]::HtmlDecode($_.Groups['text'].Value) })
    }
    function script:Get-KhChips {
        param([string]$Card)
        return @([regex]::Matches($Card, 'font-weight:600;padding:2px 8px;border-radius:3px">(?<text>[^<]*)</div>') |
            ForEach-Object { [System.Net.WebUtility]::HtmlDecode($_.Groups['text'].Value) })
    }
    # Every card of $Texts (name -> assessment text) rendered; name -> the card's HTML.
    function script:Invoke-KhRender {
        param([hashtable]$Rows, [hashtable]$Synthetic, [string]$Folder)
        New-Item -ItemType Directory -Force -Path $Folder | Out-Null
        $csv = @($Rows.Values)
        $csv | Export-Csv -LiteralPath (Join-Path $Folder 'M365_LicenseOptimization_20990101_000000.csv') -NoTypeInformation -Encoding UTF8
        & (Join-Path $script:khRoot 'postprocess\M365-Heatmap.ps1') -OutputFolder $Folder *> $null
        $htmlPath = Get-ChildItem -LiteralPath $Folder -Filter 'M365_OptimizationHeatmap_*.html' | Select-Object -First 1 -ExpandProperty FullName
        if (-not $htmlPath) { throw 'Heatmap emitted no HTML' }
        $html = Get-Content -Raw -LiteralPath $htmlPath
        $jobs = [System.Collections.Generic.List[object]]::new()
        foreach ($name in $Rows.Keys) {
            $row = $Rows[$name]
            $jobs.Add([ordered]@{ name = $name; text = [string]$row.Assessment; tags = @($row.'All Tags' -split ';\s*' | Where-Object { $_ }); category = [string]$row.'Assessment Category' })
        }
        foreach ($name in $Synthetic.Keys) { $jobs.Add([ordered]@{ name = $name; text = $Synthetic[$name]; tags = @('EXO_KIOSK'); category = 'Exchange Kiosk Candidate' }) }
        $inputPath = Join-Path $Folder 'cases.json'
        $outputPath = Join-Path $Folder 'cards.json'
        [System.IO.File]::WriteAllText($inputPath, ($jobs | ConvertTo-Json -Depth 5 -AsArray), [System.Text.UTF8Encoding]::new($false))
        $js = @(
            Get-KhJsBlock $html 'const TAG_DISPLAY_LABELS =' 'const TAG_ROUTE_MAP ='
            Get-KhJsBlock $html 'const TAG_LABEL_STYLE_MAP =' 'function showTab('
            Get-KhJsBlock $html 'function escHtml(s)' '// ---- Universal sortable'
            Get-KhJsBlock $html 'function cleanBody(s)' 'function renderSubAlerts('
            Get-KhJsBlock $html 'function extractAmount(body)' 'const REC_LABEL_COLORS'
            Get-KhJsBlock $html 'function styleNotes(html)' '// TAG_DISPLAY_LABELS is declared'
            Get-KhJsBlock $html 'function getTagLabelStyle(tag)' '// Render a segment body'
            Get-KhJsBlock $html 'function formatRecBody(body)' 'function formatRec(raw, tags, category)'
            Get-KhJsBlock $html 'function formatRec(raw, tags, category)' 'function renderDashboard('
            "const fs = require('fs');"
            "const jobs = JSON.parse(fs.readFileSync($($inputPath | ConvertTo-Json -Compress), 'utf8'));"
            'const out = {};'
            'for (const j of jobs) { out[j.name] = formatRec(j.text, j.tags, j.category); }'
            "fs.writeFileSync($($outputPath | ConvertTo-Json -Compress), JSON.stringify(out), 'utf8');"
        ) -join "`n"
        $scriptPath = Join-Path $Folder 'render-cards.js'
        [System.IO.File]::WriteAllText($scriptPath, $js, [System.Text.UTF8Encoding]::new($false))
        $raw = (& node $scriptPath 2>&1 | Out-String)
        if ($LASTEXITCODE -ne 0) { throw "formatRec failed in node: $raw" }
        $rendered = [System.IO.File]::ReadAllText($outputPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        $cards = @{}
        foreach ($card in $rendered.PSObject.Properties) { $cards[$card.Name] = [string]$card.Value }
        return $cards
    }
    # The row Build-UserRow writes for ONE scenario's card on a seat (205 alone, so no other tag interferes).
    function script:New-KhRenderRow {
        param([string]$Name, $Seat)
        $recs = @(Invoke-Scenarios -Scenarios @($script:khDef) -Context $Seat.Ctx -TenantContext $Seat.Tenant)
        if ($recs.Count -ne 1) { throw "case $Name : expected one EXO_KIOSK card, found $($recs.Count)" }
        $row = Build-UserRow -Context $Seat.Ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData @{}
        $row.'User Principal Name' = "$Name@contoso.com"
        return $row
    }
    # Whole bullets of at most 40 words; returns the longest bullet's word count.
    function script:Measure-KhBullets {
        param([string]$Card, [string]$Name)
        $bullets = @(Get-KhBullets $Card)
        if ($bullets.Count -lt 2) { throw "$Name : the card renders as a bullet list (found $($bullets.Count))" }
        $longest = 0
        foreach ($b in $bullets) {
            if ($b -cnotmatch '^[A-Z0-9]') { throw "$Name : a bullet does not open on a capital or a digit: $b" }
            if ($b -notmatch '[.!?]$') { throw "$Name : a bullet is not a whole sentence, it does not end in . ! or ?: $b" }
            $words = @($b -split '\s+' | Where-Object { $_ }).Count
            if ($words -gt 40) { throw "$Name : rendered bullet over 40 words ($words): $b" }
            if ($words -gt $longest) { $longest = $words }
        }
        return $longest
    }
}

Describe 'Kiosk already held -- Test-SkuProvidesExchangeKiosk names the licences that carry an Exchange Online Kiosk mailbox' {
    It 'is exported from Helpers' {
        (Get-Module Helpers).ExportedFunctions.ContainsKey('Test-SkuProvidesExchangeKiosk') | Should -BeTrue
    }

    It 'the Exchange Online Kiosk licence answers yes, with the catalogue and without one' {
        Test-SkuProvidesExchangeKiosk -Sku 'EXCHANGEDESKLESS' -SkuData $script:khSkuData | Should -BeTrue
        Test-SkuProvidesExchangeKiosk -Sku 'EXCHANGEDESKLESS' -SkuData @{} | Should -BeTrue -Because 'the Kiosk licence has no catalogue row; its part number is the statement'
        Test-SkuProvidesExchangeKiosk -Sku 'ExchangeDeskLess' -SkuData $script:khSkuData | Should -BeTrue -Because 'part numbers are compared without regard to case'
    }

    It '<_>: its own row carries the Kiosk plan and it grants a mailbox, so it answers yes' -ForEach @('SPE_F1', 'DESKLESSPACK', 'Microsoft_365_F3_EEA_(no_Teams)', 'Office_365_F3_EEA_(no_Teams)') {
        $script:khSkuData.SuiteIncludes[$_] | Should -Contain 'EXCHANGEDESKLESS' -Because 'non-vacuity: the catalogue row the answer rests on'
        (Get-SkuMailboxGrant -Sku $_ -SkuData $script:khSkuData) | Should -BeExactly 'Yes' -Because 'non-vacuity: the determined mailbox grant the answer rests on'
        Test-SkuProvidesExchangeKiosk -Sku $_ -SkuData $script:khSkuData | Should -BeTrue
    }

    It 'across the catalogue exactly five spellings answer yes: the Kiosk licence and the four F3 spellings' {
        $spellings = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($k in @($script:khSkuData.SuiteIncludes.Keys) + @($script:khSkuData.FriendlyNames.Keys) + @($script:khSkuData.MonthlyPrices.Keys)) { [void]$spellings.Add([string]$k) }
        $spellings.Count | Should -BeGreaterThan 500 -Because 'non-vacuity: the census walks the whole catalogue'
        $yes = @($spellings | Where-Object { Test-SkuProvidesExchangeKiosk -Sku $_ -SkuData $script:khSkuData })
        $yes | Should -HaveCount 5 -Because "a row that gains or loses the Kiosk token moves this set: $($yes -join ', ')"
        foreach ($expected in @('DESKLESSPACK', 'EXCHANGEDESKLESS', 'Microsoft_365_F3_EEA_(no_Teams)', 'Office_365_F3_EEA_(no_Teams)', 'SPE_F1')) {
            $yes | Should -Contain $expected
        }
    }

    It 'CONTROL: <_> is calendar-only, its row carries no Kiosk plan, and it answers no' -ForEach @('M365_F1', 'Microsoft_365_F1_EEA_(no_Teams)', 'M365_F1_COMM') {
        if ($script:khSkuData.SuiteIncludes.ContainsKey($_)) { $script:khSkuData.SuiteIncludes[$_] | Should -Not -Contain 'EXCHANGEDESKLESS' }
        (Get-SkuMailboxGrant -Sku $_ -SkuData $script:khSkuData) | Should -BeExactly 'No' -Because 'non-vacuity: a determined negative, not an unknown'
        Test-SkuProvidesExchangeKiosk -Sku $_ -SkuData $script:khSkuData | Should -BeFalse
    }

    It 'a capability profile that determines no mailbox overrides a Kiosk token in the row' {
        $data = @{ SuiteIncludes = @{ 'M365_F1' = @('EXCHANGEDESKLESS', 'TEAMS1'); 'ZZ_KIOSK_SUITE' = @('EXCHANGEDESKLESS', 'TEAMS1') } }
        (Get-SkuMailboxGrant -Sku 'M365_F1' -SkuData $data) | Should -BeExactly 'No' -Because 'non-vacuity: M365_F1''s profile is CalendarOnly (BF-047a), whatever its row says'
        Test-SkuProvidesExchangeKiosk -Sku 'M365_F1' -SkuData $data | Should -BeFalse
        Test-SkuProvidesExchangeKiosk -Sku 'ZZ_KIOSK_SUITE' -SkuData $data | Should -BeTrue -Because 'CONTROL: the same row with no profile is a Kiosk mailbox licence'
    }

    It 'any other Exchange part number answers no, even where a row lists the Kiosk plan' {
        $data = @{ SuiteIncludes = @{
            'EXCHANGESTANDARD' = @('EXCHANGEDESKLESS'); 'EXCHANGEENTERPRISE' = @('EXCHANGEDESKLESS', 'EXCHANGE_ARCHIVE')
            'EXCHANGEARCHIVE_ADDON' = @('EXCHANGEDESKLESS'); 'EXCHANGEARCHIVE' = @('EXCHANGEDESKLESS')
        } }
        foreach ($sku in @('EXCHANGESTANDARD', 'EXCHANGEENTERPRISE', 'EXCHANGEARCHIVE_ADDON', 'EXCHANGEARCHIVE')) {
            Test-SkuProvidesExchangeKiosk -Sku $sku -SkuData $data | Should -BeFalse -Because "$sku is another Exchange plan or an archive, never a Kiosk provider"
        }
    }

    It 'CONTROL: the other Exchange plans, the archive add-ons, a Plan 2 suite and the security-only F5 add-on are not Kiosk providers' {
        foreach ($sku in @('EXCHANGESTANDARD', 'EXCHANGEENTERPRISE', 'EXCHANGEARCHIVE_ADDON', 'EXCHANGEARCHIVE', 'SPE_E3', 'SPB', 'SPE_F5_COMP', 'SPE_F5_SEC')) {
            Test-SkuProvidesExchangeKiosk -Sku $sku -SkuData $script:khSkuData | Should -BeFalse -Because $sku
        }
    }

    It 'a spelling with no row of its own answers no, and a variant is read on its own row with no hop to the canonical one' {
        $script:khSkuData.SuiteIncludes.ContainsKey('Microsoft_Teams_EEA_New') | Should -BeFalse -Because 'non-vacuity: the licence has no catalogue row'
        Test-SkuProvidesExchangeKiosk -Sku 'Microsoft_Teams_EEA_New' -SkuData $script:khSkuData | Should -BeFalse
        $data = @{ SuiteIncludes = @{ 'SPE_F1' = @('EXCHANGEDESKLESS') }; PlanCapabilityAliases = @{ 'ZZ_F3_VARIANT' = 'SPE_F1' } }
        Test-SkuProvidesExchangeKiosk -Sku 'SPE_F1' -SkuData $data | Should -BeTrue -Because 'non-vacuity: the canonical spelling carries the Kiosk plan in this catalogue'
        Test-SkuProvidesExchangeKiosk -Sku 'ZZ_F3_VARIANT' -SkuData $data | Should -BeFalse -Because 'a variant with no row makes no statement about its plans'
    }

    It 'zero-width characters and spaces around a spelling do not change the answer' {
        Test-SkuProvidesExchangeKiosk -Sku ('SPE_F1' + [char]0x200B) -SkuData $script:khSkuData | Should -BeTrue
        Test-SkuProvidesExchangeKiosk -Sku ([string][char]0xFEFF + ' EXCHANGEDESKLESS ') -SkuData $script:khSkuData | Should -BeTrue
        Test-SkuProvidesExchangeKiosk -Sku ('M365_F1' + [char]0x200B) -SkuData $script:khSkuData | Should -BeFalse
    }

    It 'falls back to the module catalogue without -SkuData' {
        Test-SkuProvidesExchangeKiosk -Sku 'SPE_F1' | Should -BeTrue
        Test-SkuProvidesExchangeKiosk -Sku 'M365_F1' | Should -BeFalse
    }

    It 'fails closed: a blank or null spelling, a catalogue without rows or one that is no table, a spelling with no row' {
        Test-SkuProvidesExchangeKiosk -Sku '' -SkuData $script:khSkuData | Should -BeFalse
        Test-SkuProvidesExchangeKiosk -Sku '   ' -SkuData $script:khSkuData | Should -BeFalse
        Test-SkuProvidesExchangeKiosk -Sku $null -SkuData $script:khSkuData | Should -BeFalse
        Test-SkuProvidesExchangeKiosk -Sku 'SPE_F1' -SkuData @{ FriendlyNames = @{} } | Should -BeFalse
        Test-SkuProvidesExchangeKiosk -Sku 'SPE_F1' -SkuData @{ SuiteIncludes = 'not a table' } | Should -BeFalse
        Test-SkuProvidesExchangeKiosk -Sku 'SPE_F1' -SkuData 'not a catalogue' | Should -BeFalse
        Test-SkuProvidesExchangeKiosk -Sku 'ZZ_NO_ROW' -SkuData $script:khSkuData | Should -BeFalse
    }
}

Describe 'Kiosk already held -- Get-SwitchedOffKioskLicenses reads which held Kiosk provider has its plan switched off, and from which source' {
    It 'is exported from Helpers' {
        (Get-Module Helpers).ExportedFunctions.ContainsKey('Get-SwitchedOffKioskLicenses') | Should -BeTrue
    }

    It 'the inventory resolves Microsoft''s plan name switched off on F3 to the Kiosk token, on that licence alone (the inputs the reader gets)' {
        $seat = New-KhSeat -Skus $script:khF3P1 -Off $script:khF3Off
        @($seat.ByLicence.Keys) | Should -Be @('SPE_F1') -Because 'non-vacuity: only F3 has a plan switched off'
        @($seat.ByLicence['SPE_F1']) | Should -Contain 'EXCHANGEDESKLESS'
        @($seat.ByLicence['SPE_F1']) | Should -Contain 'EXCHANGE_S_DESKLESS'
        @($seat.Set) | Should -Contain 'EXCHANGEDESKLESS' -Because 'the per-user set carries the token too'
        $seat.Ctx.EffectiveSkuSet.Contains('EXCHANGEDESKLESS') | Should -BeFalse -Because 'the switched-off plan leaves the effective set'
    }

    It 'F3 with its Kiosk plan off beside Plan 1: SPE_F1, from the per-licence map' {
        $seat = New-KhSeat -Skus $script:khF3P1 -Off $script:khF3Off
        $r = Get-SwitchedOffKioskLicenses -Ctx $seat.Ctx -Tenant $seat.Tenant -SkuData $script:khSkuData
        $r.Evidence | Should -BeExactly 'PerLicence'
        ($r.Licenses -is [string[]]) | Should -BeTrue
        @($r.Licenses) | Should -Be @('SPE_F1')
    }

    It 'returns ONE object, whatever it finds' {
        $seat = New-KhSeat -Skus $script:khF3P1 -Off $script:khF3Off
        foreach ($t in @($seat.Tenant, @{}, @{ UserLicenseOffTokensMap = @{} })) {
            $r = @(Get-SwitchedOffKioskLicenses -Ctx $seat.Ctx -Tenant $t -SkuData $script:khSkuData)
            $r.Count | Should -Be 1
            $r[0].GetType().Name | Should -BeExactly 'PSCustomObject'
            @($r[0].PSObject.Properties.Name) | Should -Be @('Licenses', 'Evidence')
        }
    }

    It 'Office 365 F3 and the EEA spellings read the same way, each by its own part number' -ForEach @(
        @{ Sku = 'DESKLESSPACK' }
        @{ Sku = 'Microsoft_365_F3_EEA_(no_Teams)' }
        @{ Sku = 'Office_365_F3_EEA_(no_Teams)' }
        @{ Sku = 'EXCHANGEDESKLESS' }
    ) {
        $seat = New-KhSeat -Skus @($Sku, 'EXCHANGESTANDARD') -Off @{ $Sku = @('EXCHANGE_S_DESKLESS') }
        $r = Get-SwitchedOffKioskLicenses -Ctx $seat.Ctx -Tenant $seat.Tenant -SkuData $script:khSkuData
        $r.Evidence | Should -BeExactly 'PerLicence'
        @($r.Licenses) | Should -Be @($Sku)
    }

    It 'nothing switched off, both maps present: empty, and the evidence says the plan is on' {
        $seat = New-KhSeat -Skus $script:khF3P1
        $seat.Tenant.UserLicenseOffTokensMap.Count | Should -Be 0 -Because 'non-vacuity: the inventory builds an empty map for a user with nothing off'
        $r = Get-SwitchedOffKioskLicenses -Ctx $seat.Ctx -Tenant $seat.Tenant -SkuData $script:khSkuData
        $r.Evidence | Should -BeExactly 'None'
        ($r.Licenses -is [string[]]) | Should -BeTrue
        $r.Licenses.Count | Should -Be 0
    }

    It 'F3 off beside a LIVE standalone Kiosk: the per-licence map names F3 alone' {
        $seat = New-KhSeat -Skus @('SPE_F1', 'EXCHANGEDESKLESS', 'EXCHANGESTANDARD') -Off $script:khF3Off
        @($seat.Set) | Should -Contain 'EXCHANGEDESKLESS' -Because 'non-vacuity: the per-user set still carries the Kiosk token (it over-reads)'
        $r = Get-SwitchedOffKioskLicenses -Ctx $seat.Ctx -Tenant $seat.Tenant -SkuData $script:khSkuData
        $r.Evidence | Should -BeExactly 'PerLicence'
        @($r.Licenses) | Should -Be @('SPE_F1')
    }

    It 'the same seat WITHOUT the per-licence map: the per-user set names both providers, and the evidence says it over-reads' {
        $seat = New-KhSeat -Skus @('SPE_F1', 'EXCHANGEDESKLESS', 'EXCHANGESTANDARD') -Off $script:khF3Off
        $seat.Tenant.Remove('UserLicenseOffTokensMap')
        $r = Get-SwitchedOffKioskLicenses -Ctx $seat.Ctx -Tenant $seat.Tenant -SkuData $script:khSkuData
        $r.Evidence | Should -BeExactly 'PerUser'
        @($r.Licenses) | Should -Be @('SPE_F1', 'EXCHANGEDESKLESS') -Because 'the live standalone Kiosk reads as off: the documented over-read, which only wording follows'
    }

    It 'both providers off: the per-licence map names both' {
        $seat = New-KhSeat -Skus @('SPE_F1', 'EXCHANGEDESKLESS', 'EXCHANGESTANDARD') -Off @{ 'SPE_F1' = @('EXCHANGE_S_DESKLESS'); 'EXCHANGEDESKLESS' = @('EXCHANGE_S_DESKLESS') }
        $r = Get-SwitchedOffKioskLicenses -Ctx $seat.Ctx -Tenant $seat.Tenant -SkuData $script:khSkuData
        $r.Evidence | Should -BeExactly 'PerLicence'
        @($r.Licenses) | Should -Be @('SPE_F1', 'EXCHANGEDESKLESS')
    }

    It 'a user absent from a present per-licence map while the per-user set carries the token: the map wins, nothing is off' {
        $seat = New-KhSeat -Skus @('SPE_F1', 'EXCHANGEDESKLESS', 'EXCHANGESTANDARD') -Off $script:khF3Off
        $seat.Tenant.UserLicenseOffTokensMap.Clear()
        @($seat.Tenant.UserDisabledPlansMap[$seat.Ctx.UPN]) | Should -Contain 'EXCHANGEDESKLESS' -Because 'non-vacuity: the per-user set does carry the token'
        $r = Get-SwitchedOffKioskLicenses -Ctx $seat.Ctx -Tenant $seat.Tenant -SkuData $script:khSkuData
        $r.Evidence | Should -BeExactly 'None'
        $r.Licenses.Count | Should -Be 0
    }

    It 'a per-user set without a Kiosk spelling (the archive switched off) names nothing' {
        $seat = New-KhSeat -Skus @('SPE_F1', 'EXCHANGESTANDARD', 'SPE_F5_COMP') -Off @{ 'SPE_F5_COMP' = @('EXCHANGE_S_ARCHIVE_ADDON') }
        $seat.Tenant.Remove('UserLicenseOffTokensMap')
        @($seat.Tenant.UserDisabledPlansMap[$seat.Ctx.UPN]) | Should -Not -Contain 'EXCHANGEDESKLESS' -Because 'non-vacuity: a plan is off, but not the Kiosk one'
        $r = Get-SwitchedOffKioskLicenses -Ctx $seat.Ctx -Tenant $seat.Tenant -SkuData $script:khSkuData
        $r.Evidence | Should -BeExactly 'None'
        $r.Licenses.Count | Should -Be 0
    }

    It 'the per-user set reads Microsoft''s plan name as well as the token' -ForEach @(@{ Spelling = 'EXCHANGEDESKLESS' }, @{ Spelling = 'EXCHANGE_S_DESKLESS' }) {
        $set = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        [void]$set.Add($Spelling)
        $tenant = @{ SkuData = $script:khSkuData; UserDisabledPlansMap = @{ $script:khUpn = $set } }
        $ctx = [PSCustomObject]@{ UPN = $script:khUpn; SkuList = [string[]]@('SPE_F1', 'EXCHANGESTANDARD') }
        $r = Get-SwitchedOffKioskLicenses -Ctx $ctx -Tenant $tenant -SkuData $script:khSkuData
        $r.Evidence | Should -BeExactly 'PerUser'
        @($r.Licenses) | Should -Be @('SPE_F1')
    }

    It 'neither map a table: empty, and the evidence says it cannot tell' {
        $seat = New-KhSeat -Skus $script:khF3P1 -Off $script:khF3Off
        $seat.Tenant.Remove('UserLicenseOffTokensMap'); $seat.Tenant.Remove('UserDisabledPlansMap')
        $r = Get-SwitchedOffKioskLicenses -Ctx $seat.Ctx -Tenant $seat.Tenant -SkuData $script:khSkuData
        $r.Evidence | Should -BeExactly 'Unknown'
        ($r.Licenses -is [string[]]) | Should -BeTrue
        $r.Licenses.Count | Should -Be 0
        $text = Get-SwitchedOffKioskLicenses -Ctx $seat.Ctx -Tenant @{ UserLicenseOffTokensMap = 'not a table'; UserDisabledPlansMap = 'not a table' } -SkuData $script:khSkuData
        $text.Evidence | Should -BeExactly 'Unknown' -Because 'a map that is no table establishes neither state'
    }

    It 'reads the maps from an object as well as from a table' {
        $seat = New-KhSeat -Skus $script:khF3P1 -Off $script:khF3Off
        $asObject = [PSCustomObject]@{ SkuData = $script:khSkuData; UserLicenseOffTokensMap = $seat.Tenant.UserLicenseOffTokensMap; UserDisabledPlansMap = $seat.Tenant.UserDisabledPlansMap }
        $r = Get-SwitchedOffKioskLicenses -Ctx $seat.Ctx -Tenant $asObject
        $r.Evidence | Should -BeExactly 'PerLicence'
        @($r.Licenses) | Should -Be @('SPE_F1')
    }

    It 'answers without throwing on a null context or tenant, another user''s entry, a context with no UPN or no SkuList' {
        $seat = New-KhSeat -Skus $script:khF3P1 -Off $script:khF3Off
        { Get-SwitchedOffKioskLicenses -Ctx $null -Tenant $seat.Tenant -SkuData $script:khSkuData } | Should -Not -Throw
        { Get-SwitchedOffKioskLicenses -Ctx $seat.Ctx -Tenant $null -SkuData $script:khSkuData } | Should -Not -Throw
        $nullCtx = Get-SwitchedOffKioskLicenses -Ctx $null -Tenant $seat.Tenant -SkuData $script:khSkuData
        $nullCtx.Evidence | Should -BeExactly 'Unknown'
        $nullCtx.Licenses.Count | Should -Be 0
        $nullTenant = Get-SwitchedOffKioskLicenses -Ctx $seat.Ctx -Tenant $null -SkuData $script:khSkuData
        $nullTenant.Evidence | Should -BeExactly 'Unknown'
        $nullTenant.Licenses.Count | Should -Be 0
        $other = [PSCustomObject]@{ UPN = 'someone-else@contoso.com'; SkuList = [string[]]$script:khF3P1 }
        $otherUser = Get-SwitchedOffKioskLicenses -Ctx $other -Tenant $seat.Tenant -SkuData $script:khSkuData
        $otherUser.Evidence | Should -BeExactly 'None' -Because 'the maps are present and hold nothing for this user'
        $otherUser.Licenses.Count | Should -Be 0
        $noUpn = Get-SwitchedOffKioskLicenses -Ctx ([PSCustomObject]@{ SkuList = [string[]]$script:khF3P1 }) -Tenant $seat.Tenant -SkuData $script:khSkuData
        $noUpn.Evidence | Should -BeExactly 'Unknown' -Because 'a user who cannot be identified cannot be looked up'
        $noSkus = Get-SwitchedOffKioskLicenses -Ctx ([PSCustomObject]@{ UPN = $script:khUpn }) -Tenant $seat.Tenant -SkuData $script:khSkuData
        $noSkus.Licenses.Count | Should -Be 0
    }
}

Describe 'Kiosk already held -- 205 removes the Plan 1 where a surviving held licence provides Kiosk' {
    It '<Case>: the whole Plan 1 is booked (42.00), the card is the only booked one, and the row carries it' -ForEach $khHeldSeats {
        $seat = New-KhOwaSeat -Skus $Skus -Off $Off
        $recs = Invoke-KhSet -Seat $seat
        $kiosk = Get-KhRec $recs 'EXO_KIOSK'
        $kiosk.Count | Should -Be 1
        $kiosk[0].Savings | Should -Be ([decimal]42.00)
        $kiosk[0].Confidence | Should -BeExactly 'Medium'
        $kiosk[0].Tier | Should -Be 2
        @($recs | Where-Object { $_.Savings -gt 0 } | ForEach-Object { $_.Tag }) | Should -Be @('EXO_KIOSK') -Because 'the only booked card on the seat (070 makes no duplicate claim on a Plan 1 beside a Kiosk: an upgrade, not a copy)'
        $text = [string]$kiosk[0].Text
        $text | Should -Match ('This account already has Exchange Kiosk through its ' + [regex]::Escape($Licence) + ' license: moving the mailbox onto it and removing Exchange Plan 1 may be a better fit\.')
        $text | Should -Match ('Savings: ' + [regex]::Escape((Get-KhEur 3.50)) + '/mo \(' + [regex]::Escape((Get-KhEur 42.00)) + '/yr\)\.$')
        $text | Should -Not -Match 'Exchange Kiosk costs|without the Exchange Online Archiving add-on' -Because 'no Kiosk is priced where one is held'
        $text | Should -Not -Match ([regex]::Escape((Get-KhEur 1.73))) -Because 'the price of a Kiosk the account does not buy is not in the card'
        $row = Get-KhRow $seat $recs
        (Get-KhRowMoney $row 'Estimated Annual Savings (EUR)') | Should -Be ([decimal]42.00)
        (Get-KhRowMoney $row 'Estimated Annual Savings (EUR)') | Should -BeLessOrEqual ((ConvertTo-StableDecimal $seat.Ctx.AnnualCost)) -Because 'the row never books more than the seat costs'
    }

    It 'Microsoft 365 F3 + Plan 1 costs 151.08 a year, and the row books 42.00 of it' {
        $seat = New-KhOwaSeat -Skus $script:khF3P1
        $seat.Ctx.AnnualCost | Should -Be (151.08d) -Because 'non-vacuity: (9.09 + 3.50) x 12, the catalogue''s prices'
        $recs = Invoke-KhSet -Seat $seat
        $row = Get-KhRow $seat $recs
        (Get-KhRowMoney $row 'Estimated Annual Savings (EUR)') | Should -Be ([decimal]42.00)
        $row.'Assessment Category' | Should -BeExactly 'Exchange Kiosk Candidate'
    }

    It 'neither F3 seat is a duplicate: 070 makes no claim on a Plan 1 beside F3''s Kiosk, live or switched off' {
        foreach ($off in @(@{}, $script:khF3Off)) {
            $recs = Invoke-KhSet -Seat (New-KhOwaSeat -Skus $script:khF3P1 -Off $off)
            (Get-KhRec $recs 'DUPLICATE').Count | Should -Be 0
            (Get-KhRec $recs 'DUPLICATE_REVIEW').Count | Should -Be 0
        }
    }

    It 'CONTROL (the purchase path): Plan 1 alone and Plan 1 beside Microsoft 365 F1 keep the Kiosk purchase, 21.24, and master''s own text' {
        foreach ($skus in @(@('EXCHANGESTANDARD'), $script:khF1P1)) {
            $seat = New-KhOwaSeat -Skus $skus
            $recs = Invoke-KhSet -Seat $seat
            $kiosk = Get-KhRec $recs 'EXO_KIOSK'
            $kiosk.Count | Should -Be 1
            $kiosk[0].Savings | Should -Be (21.24d)
            $kiosk[0].Confidence | Should -BeExactly 'Medium'
            [string]$kiosk[0].Text | Should -BeExactly (Expand-KhEur $script:khMasterText['booked-owa']) -Because "the text before this change, captured: $($skus -join ' + ')"
            @($recs | Where-Object { $_.Savings -gt 0 } | ForEach-Object { $_.Tag }) | Should -Be @('EXO_KIOSK')
            (Get-KhRowMoney (Get-KhRow $seat $recs) 'Estimated Annual Savings (EUR)') | Should -Be (21.24d)
        }
    }

    It 'the purchase path <Name> reads exactly as before this change, alone and beside Microsoft 365 F1' -ForEach $khControlCases {
        $expected = Expand-KhEur $script:khMasterText[$Name]
        $expectedF1 = if ($script:khMasterText.ContainsKey("$Name/f1")) { Expand-KhEur $script:khMasterText["$Name/f1"] } else { $expected }
        $expected | Should -Not -BeNullOrEmpty -Because 'non-vacuity: a captured text'
        $expected | Should -Not -Match '\{eur:' -Because 'every euro token was expanded'
        $alone = Invoke-KhControl -Case $_ -Skus @('EXCHANGESTANDARD')
        $alone | Should -Not -BeNullOrEmpty
        [string]$alone.Text | Should -BeExactly $expected
        $alone.Savings | Should -Be ((ConvertTo-StableDecimal $Savings))
        $alone.Confidence | Should -BeExactly $Confidence
        $alone.Tier | Should -Be 2
        $beside = Invoke-KhControl -Case $_ -Skus $script:khF1P1
        $beside | Should -Not -BeNullOrEmpty
        [string]$beside.Text | Should -BeExactly $expectedF1
        $beside.Savings | Should -Be ((ConvertTo-StableDecimal $Savings))
    }
}

Describe 'Kiosk already held -- the provider must survive every earlier booked claim' {
    It 'an earlier card that books removing F3 takes its Kiosk away: a Kiosk is bought again, 21.24, and F3 is not named' {
        $claim = New-KhPrior -Tag 'DUPLICATE' -Savings 109.08 -Metadata @{ FlaggedSkus = [string[]]@('SPE_F1') }
        $rec = Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF3P1) -Prior @($claim)
        $rec.Savings | Should -Be (21.24d)
        $rec.Text | Should -Not -Match 'already has Exchange Kiosk'
        $rec.Text | Should -Match 'Exchange Kiosk without the Exchange Online Archiving add-on costs'
    }

    It 'CONTROL: the same card booking nothing is no claim, so F3''s Kiosk stays the target' {
        $claim = New-KhPrior -Tag 'DUPLICATE' -Savings 0 -Metadata @{ FlaggedSkus = [string[]]@('SPE_F1') }
        (Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF3P1) -Prior @($claim)).Savings | Should -Be ([decimal]42.00)
    }

    It 'a booked whole-stack replacement (130) that removes F3 takes its Kiosk away; one booking nothing does not' {
        $booked = New-KhPrior -Tag 'LEGACY_SERVICE' -Savings 109.08 -Metadata @{ WholeStackRemovedSkus = [string[]]$script:khF3P1; ExchangeTargetSkus = [string[]]@('EXCHANGESTANDARD') }
        $rec = Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF3P1) -Prior @($booked)
        $rec.Savings | Should -Be (21.24d)
        $rec.Text | Should -Not -Match 'already has Exchange Kiosk'
        $zero = New-KhPrior -Tag 'LEGACY_SERVICE' -Savings 0 -Metadata @{ WholeStackRemovedSkus = [string[]]$script:khF3P1 }
        (Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF3P1) -Prior @($zero)).Savings | Should -Be ([decimal]42.00)
    }

    It 'a 130 stamp that does not name the provider leaves it in place' {
        $booked = New-KhPrior -Tag 'LEGACY_SERVICE' -Savings 40.80 -Metadata @{ WholeStackRemovedSkus = [string[]]@('EXCHANGESTANDARD', 'O365_BUSINESS'); ExchangeTargetSkus = [string[]]@('EXCHANGEENTERPRISE') }
        (Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF3P1) -Prior @($booked)).Savings | Should -Be ([decimal]42.00)
    }

    It 'with two Kiosk licences a claim on one leaves the other the provider, and a claim on both returns the seat to the purchase path' {
        $skus = @('SPE_F1', 'EXCHANGEDESKLESS', 'EXCHANGESTANDARD')
        $f3Claim = New-KhPrior -Tag 'DUPLICATE' -Savings 109.08 -Metadata @{ FlaggedSkus = [string[]]@('SPE_F1') }
        $kioskClaim = New-KhPrior -Tag 'DUPLICATE' -Savings 20.76 -Metadata @{ FlaggedSkus = [string[]]@('EXCHANGEDESKLESS') }
        $one = Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $skus) -Prior @($f3Claim)
        $one.Savings | Should -Be ([decimal]42.00)
        $one.Text | Should -Match 'through its Exchange Online Kiosk license:'
        $other = Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $skus) -Prior @($kioskClaim)
        $other.Savings | Should -Be ([decimal]42.00)
        $other.Text | Should -Match 'through its Microsoft 365 F3 license:'
        $both = Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $skus) -Prior @($f3Claim, $kioskClaim)
        $both.Savings | Should -Be (21.24d)
        $both.Text | Should -Not -Match 'already has Exchange Kiosk'
    }

    It 'the real 130 on a POP3 F3 + Plan 1 account books F3''s price and 205 keeps the Kiosk purchase, so the row stays below its cost' {
        $seat = New-KhSeat -Shape 'exMeasuredLegacy' -Skus $script:khF3P1
        $recs = Invoke-KhSet -Seat $seat
        $legacy = Get-KhRec $recs 'LEGACY_SERVICE'
        $legacy.Count | Should -Be 1 -Because 'non-vacuity: 130 books its whole-stack replacement on this seat'
        $legacy[0].Savings | Should -Be (109.08d)
        @($legacy[0].Metadata.WholeStackRemovedSkus) | Should -Contain 'SPE_F1'
        $kiosk = Get-KhRec $recs 'EXO_KIOSK'
        $kiosk.Count | Should -Be 1
        $kiosk[0].Savings | Should -Be (21.24d)
        $kiosk[0].Text | Should -Not -Match 'already has Exchange Kiosk'
        $row = Get-KhRow $seat $recs
        (Get-KhRowMoney $row 'Estimated Annual Savings (EUR)') | Should -Be (130.32d) -Because 'F3 removed and the Plan 1 swapped for a Kiosk leave the Kiosk alone (20.76 of 151.08)'
        (Get-KhRowMoney $row 'Estimated Annual Savings (EUR)') | Should -BeLessThan ((ConvertTo-StableDecimal $seat.Ctx.AnnualCost))
    }

    It 'CONTROL: the real 130 on the same stack with web use books nothing, so F3''s Kiosk stays the target' {
        $seat = New-KhSeat -Shape 'exLegacyWeb' -Skus $script:khF3P1
        $recs = Invoke-KhSet -Seat $seat
        $legacy = Get-KhRec $recs 'LEGACY_SERVICE'
        $legacy.Count | Should -Be 1 -Because 'non-vacuity: 130 fires, at Review'
        $legacy[0].Savings | Should -Be 0
        $kiosk = Get-KhRec $recs 'EXO_KIOSK'
        $kiosk.Count | Should -Be 1
        $kiosk[0].Savings | Should -Be ([decimal]42.00)
        $kiosk[0].Text | Should -Match 'through its Microsoft 365 F3 license:'
    }

    It 'a booked 090 swap of the provider for a no-Teams edition that still provides the Kiosk keeps the held path: 42.00, and the card names the replacement' {
        # PR #392 disclosed this seat as a limit (21.24 where 42.00 is right). The D-K3 follow-up closes it: 090 stamps the
        # replacement it proposes (Metadata.SwapTargetSku) and 205 keeps a provider whose only booked claim is such a swap.
        $seat = New-KhOwaSeat -Skus $script:khF3P1 -Override @{ HasTeamsEntitlement = $true; TeamsTotal = 0 }
        $recs = Invoke-KhSet -Seat $seat
        $unbundling = Get-KhRec $recs 'TEAMS_UNBUNDLING'
        $unbundling.Count | Should -Be 1 -Because 'non-vacuity: 090 books its swap of F3 for its no-Teams twin, which still provides a Kiosk'
        $unbundling[0].Savings | Should -Be (11.64d) -Because 'derived: (9.09 - 8.12) x 12, the swap delta 090 books on its own licence'
        @($unbundling[0].Metadata.FlaggedSkus) | Should -Be @('SPE_F1')
        $unbundling[0].Metadata.ContainsKey('SwapTargetSku') | Should -BeTrue -Because '090 stamps the replacement it proposes; 205 reads it'
        $unbundling[0].Metadata.SwapTargetSku | Should -Be $script:khSwapTarget
        $kiosk = Get-KhRec $recs 'EXO_KIOSK'
        $kiosk.Count | Should -Be 1
        $kiosk[0].Savings | Should -Be ([decimal]42.00) -Because 'the Kiosk mailbox stays on the seat inside the replacement, so the whole Plan 1 goes'
        $kiosk[0].Confidence | Should -Be 'Medium'
        $kiosk[0].Text | Should -Match ([regex]::Escape($script:khSwapMove))
        $kiosk[0].Text | Should -Not -Match 'already has Exchange Kiosk'
        $kiosk[0].Text | Should -Match ([regex]::Escape($script:khHeldSavings))
        Get-KhPlanKind $kiosk[0].Text | Should -Be 'verify' -Because 'the replacement is not assigned yet, so its Kiosk plan cannot be read off the inventory: the card asks to verify it'
        @($kiosk[0].Metadata.FlaggedSkus) | Should -Be @('EXCHANGESTANDARD')
        @($kiosk[0].Metadata.ExchangeTargetSkus) | Should -Be @('EXCHANGEDESKLESS')
        $row = Get-KhRow $seat $recs
        (Get-KhRowMoney $row 'Estimated Annual Savings (EUR)') | Should -Be (53.64d) -Because 'two cards on two licences: the swap delta (11.64) and the whole Plan 1 (42.00)'
        (Get-KhRowMoney $row 'Estimated Annual Savings (EUR)') | Should -BeLessThan ((ConvertTo-StableDecimal $seat.Ctx.AnnualCost))
    }

    It 'CONTROL: a booked 090 swap to a replacement without the Kiosk claims the provider as before (21.24): <Why>' -ForEach @(
        @{ Target = 'Microsoft_365_F1_EEA_(no_Teams)'; Why = 'Microsoft 365 F1 EEA (no Teams) has no mailbox' }
        @{ Target = 'Microsoft_365_E3_(no_Teams)';     Why = 'Microsoft 365 E3 (no Teams) has a mailbox but not the Kiosk plan' }
        @{ Target = 'NOT_A_CATALOGUE_ROW';             Why = 'a spelling with no row has an Unknown grant, which never keeps a provider' }
    ) {
        $swap = New-KhPrior -Tag 'TEAMS_UNBUNDLING' -Savings 11.64 -Metadata @{ FlaggedSkus = [string[]]@('SPE_F1'); SwapTargetSku = $Target }
        $rec = Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF3P1) -Prior @($swap)
        $rec.Savings | Should -Be (21.24d) -Because $Why
        $rec.Text | Should -Not -Match 'Exchange Kiosk through'
        $rec.Text | Should -Match 'Exchange Kiosk without the Exchange Online Archiving add-on costs'
    }

    It 'CONTROL: a booked 090 rec without the replacement stamp, or with one that is not one string, claims the provider (fail closed)' {
        foreach ($meta in @(
            @{ FlaggedSkus = [string[]]@('SPE_F1') },
            @{ FlaggedSkus = [string[]]@('SPE_F1'); SwapTargetSku = '' },
            @{ FlaggedSkus = [string[]]@('SPE_F1'); SwapTargetSku = $null },
            @{ FlaggedSkus = [string[]]@('SPE_F1'); SwapTargetSku = [string[]]@($script:khSwapTarget) }
        )) {
            $swap = New-KhPrior -Tag 'TEAMS_UNBUNDLING' -Savings 11.64 -Metadata $meta
            $rec = Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF3P1) -Prior @($swap)
            $rec.Savings | Should -Be (21.24d) -Because "keys: $(@($meta.Keys | Sort-Object) -join ',')"
            $rec.Text | Should -Not -Match 'Exchange Kiosk through'
        }
    }

    It 'CONTROL: a second booked card naming the provider beside the swap takes the Kiosk away (21.24); the swap alone keeps it' {
        $swap = New-KhPrior -Tag 'TEAMS_UNBUNDLING' -Savings 11.64 -Metadata @{ FlaggedSkus = [string[]]@('SPE_F1'); SwapTargetSku = $script:khSwapTarget }
        $claim = New-KhPrior -Tag 'DUPLICATE' -Savings 109.08 -Metadata @{ FlaggedSkus = [string[]]@('SPE_F1') }
        $both = Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF3P1) -Prior @($swap, $claim)
        $both.Savings | Should -Be (21.24d)
        $both.Text | Should -Not -Match 'Exchange Kiosk through'
        $alone = Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF3P1) -Prior @($swap)
        $alone.Savings | Should -Be ([decimal]42.00)
        $alone.Text | Should -Match ([regex]::Escape($script:khSwapMove))
    }

    It 'CONTROL: a 090 rec booking nothing is no claim, stamp or not: F3 itself stays the provider (42.00) and is named as held' {
        $zero = New-KhPrior -Tag 'TEAMS_UNBUNDLING' -Savings 0 -Metadata @{ FlaggedSkus = [string[]]@('SPE_F1'); SwapTargetSku = $script:khSwapTarget }
        $rec = Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF3P1) -Prior @($zero)
        $rec.Savings | Should -Be ([decimal]42.00)
        $rec.Text | Should -Match ([regex]::Escape($script:khMove))
        $rec.Text | Should -Not -Match 'proposed in place of'
        Get-KhPlanKind $rec.Text | Should -Be 'none' -Because 'F3 stays, and its Kiosk plan reads live on this seat'
    }

    It 'the swap-named card asks to verify the replacement''s Kiosk plan even where the held F3''s plan reads switched off: the off reading is about the licence being swapped away' {
        $swap = New-KhPrior -Tag 'TEAMS_UNBUNDLING' -Savings 11.64 -Metadata @{ FlaggedSkus = [string[]]@('SPE_F1'); SwapTargetSku = $script:khSwapTarget }
        $rec = Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF3P1 -Off $script:khF3Off) -Prior @($swap)
        $rec.Savings | Should -Be ([decimal]42.00)
        Get-KhPlanKind $rec.Text | Should -Be 'verify'
        $rec.Text | Should -Not -Match 'switched off'
        # the control: without the swap, the same seat says the plan is off
        Get-KhPlanKind (Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF3P1 -Off $script:khF3Off)).Text | Should -Be 'off'
    }

    It 'with a second live provider the swapped F3 is not the one named: the standalone Kiosk is, as held, and the plan sentence follows that licence' {
        $swap = New-KhPrior -Tag 'TEAMS_UNBUNDLING' -Savings 11.64 -Metadata @{ FlaggedSkus = [string[]]@('SPE_F1'); SwapTargetSku = $script:khSwapTarget }
        $rec = Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus @('SPE_F1', 'EXCHANGEDESKLESS', 'EXCHANGESTANDARD') -Off $script:khF3Off) -Prior @($swap)
        $rec.Savings | Should -Be ([decimal]42.00)
        $rec.Text | Should -Match 'already has Exchange Kiosk through its Exchange Online Kiosk license:'
        $rec.Text | Should -Not -Match 'proposed in place of'
        Get-KhPlanKind $rec.Text | Should -Be 'none' -Because 'the standalone Kiosk plan reads live, and the swap of the other licence does not change what is said about it'
    }

    It 'the real chain on Office 365 F3 + Plan 1: 090 books nothing (its EEA edition is not priced lower), so the held F3 is named and its stamp is no claim' {
        $seat = New-KhOwaSeat -Skus @('DESKLESSPACK', 'EXCHANGESTANDARD') -Override @{ HasTeamsEntitlement = $true; TeamsTotal = 0 }
        $recs = Invoke-KhSet -Seat $seat
        $unbundling = Get-KhRec $recs 'TEAMS_UNBUNDLING'
        $unbundling.Count | Should -Be 1 -Because 'non-vacuity: 090 writes its zero card on this seat'
        $unbundling[0].Savings | Should -Be 0
        $unbundling[0].Metadata.ContainsKey('SwapTargetSku') | Should -BeTrue -Because 'the stamp rides on every arm that has a target; the reader is savings-aware'
        $unbundling[0].Metadata.SwapTargetSku | Should -Be 'Office_365_F3_EEA_(no_Teams)'
        $kiosk = Get-KhRec $recs 'EXO_KIOSK'
        $kiosk.Count | Should -Be 1
        $kiosk[0].Savings | Should -Be ([decimal]42.00)
        $kiosk[0].Text | Should -Match 'already has Exchange Kiosk through its Office 365 F3 license:'
        $kiosk[0].Text | Should -Not -Match 'proposed in place of'
    }

    It 'the real chain on E3 + Plan 1: 080 books the E3, the Plan 1 stays beside F3 (register item 74), and neither 090 nor 205 writes a card' {
        $seat = New-KhOwaSeat -Skus @('SPE_E3', 'EXCHANGESTANDARD') -Override @{ HasTeamsEntitlement = $true; TeamsTotal = 0 }
        $recs = Invoke-KhSet -Seat $seat
        (Get-KhRec $recs 'DUPLICATE').Count | Should -Be 0 -Because 'the Plan 1 was a duplicate of the E3 that moves, and F3 has no Exchange Online Plan 1'
        $note = Get-KhRec $recs 'DUPLICATE_NOTE'
        $note.Count | Should -Be 1 -Because 'non-vacuity: 070 did put the Plan 1 forward'
        @($note[0].Metadata.KeptWithMovedPlan) | Should -Be @('EXCHANGESTANDARD')
        $front = Get-KhRec $recs 'FRONTLINE'
        $front.Count | Should -Be 1 -Because 'non-vacuity: 080 books the E3 step-down on this web-only, zero-Teams seat'
        $front[0].Savings | Should -BeGreaterThan 0
        (Get-KhRec $recs 'TEAMS_UNBUNDLING').Count | Should -Be 0 -Because '090 stands down beside a booked 080'
        (Get-KhRec $recs 'EXO_KIOSK').Count | Should -Be 0 -Because 'a license that stays with the new plan is not stepped down by another card'
    }

    It 'chained: 070 puts the standalone Kiosk forward behind F3''s switched-off plan, and 205 names F3 and the same switch, so the two cards agree' {
        $seat = New-KhOwaSeat -Skus @('SPE_F1', 'EXCHANGEDESKLESS', 'EXCHANGESTANDARD') -Off $script:khF3Off
        $recs = Invoke-KhSet -Seat $seat
        $dup = Get-KhRec $recs 'DUPLICATE'
        $dup.Count | Should -Be 1 -Because 'non-vacuity: 070 claims the standalone Kiosk'
        @($dup[0].Metadata.FlaggedSkus) | Should -Be @('EXCHANGEDESKLESS')
        $dup[0].Savings | Should -Be (20.76d)
        $kiosk = Get-KhRec $recs 'EXO_KIOSK'
        $kiosk.Count | Should -Be 1
        $kiosk[0].Savings | Should -Be ([decimal]42.00)
        $kiosk[0].Text | Should -Match 'through its Microsoft 365 F3 license:'
        $kiosk[0].Text | Should -Match 'Its Exchange Kiosk plan is switched off for this account'
        ((ConvertTo-StableDecimal $dup[0].Savings) + (ConvertTo-StableDecimal $kiosk[0].Savings)) | Should -Be (62.76d) -Because 'F3 kept with its Kiosk plan on: the standalone Kiosk (20.76) and the Plan 1 (42.00) go'
        (Get-KhRowMoney (Get-KhRow $seat $recs) 'Estimated Annual Savings (EUR)') | Should -Be (62.76d)
    }
}

Describe 'Kiosk already held -- Get-KioskKeepingSwapTarget reads the replacement a booked Teams-unbundling swap moves a provider to' {
    # The one reader of 090's Metadata.SwapTargetSku (the D-K3 follow-up of PR #392). It answers the replacement only when EVERY
    # booked card naming the licence is a TEAMS_UNBUNDLING card whose replacement provides the Kiosk; everything else is $null,
    # which leaves the licence claimed -- the behaviour before the stamp existed.
    BeforeAll {
        function script:Get-KhSwap {
            param([object[]]$Prior, [string]$Sku = 'SPE_F1')
            return (Get-KioskKeepingSwapTarget -PriorResults (New-KhPriorMap $Prior) -Sku $Sku -SkuData $script:khSkuData)
        }
        function script:New-KhSwapRec {
            param([decimal]$Savings = 11.64, [hashtable]$Metadata = @{ FlaggedSkus = [string[]]@('SPE_F1'); SwapTargetSku = 'Microsoft_365_F3_EEA_(no_Teams)' })
            return (New-KhPrior -Tag 'TEAMS_UNBUNDLING' -Savings $Savings -Metadata $Metadata)
        }
    }

    It 'is exported by Helpers (205 imports Helpers as a module, so a private function would be invisible inside Evaluate)' {
        Get-Command -Module Helpers -Name Get-KioskKeepingSwapTarget -ErrorAction SilentlyContinue | Should -Not -BeNullOrEmpty
    }

    It 'answers the replacement, as one string, for a booked swap whose replacement provides the Kiosk' {
        $r = Get-KhSwap @((New-KhSwapRec))
        $r | Should -BeOfType ([string])
        $r | Should -Be $script:khSwapTarget
    }

    It 'matches the licence case-insensitively, as FlaggedSkus are read everywhere' {
        Get-KhSwap @((New-KhSwapRec)) -Sku 'spe_f1' | Should -Be $script:khSwapTarget
    }

    It 'answers nothing for a null or empty prior map, and for a blank licence' {
        Get-KioskKeepingSwapTarget -PriorResults $null -Sku 'SPE_F1' -SkuData $script:khSkuData | Should -BeNullOrEmpty
        Get-KhSwap @() | Should -BeNullOrEmpty
        Get-KhSwap @((New-KhSwapRec)) -Sku '' | Should -BeNullOrEmpty
        Get-KioskKeepingSwapTarget -PriorResults (New-KhPriorMap @((New-KhSwapRec))) -Sku $null -SkuData $script:khSkuData | Should -BeNullOrEmpty
    }

    It 'answers nothing where the swap books nothing: no claim, so nothing to keep (Savings -gt 0 is the claim test, as in Get-PriorClaimedSkus)' {
        Get-KhSwap @((New-KhSwapRec -Savings 0)) | Should -BeNullOrEmpty
    }

    It 'FAILS CLOSED on the rec: no Metadata, no FlaggedSkus, no key, a null, blank, array or numeric value' {
        $swapTarget = $script:khSwapTarget
        $bare = @{ TEAMS_UNBUNDLING = @([PSCustomObject]@{ Savings = 11.64d }) }
        Get-KioskKeepingSwapTarget -PriorResults $bare -Sku 'SPE_F1' -SkuData $script:khSkuData | Should -BeNullOrEmpty
        $nullMeta = @{ TEAMS_UNBUNDLING = @([PSCustomObject]@{ Savings = 11.64d; Metadata = $null }) }
        Get-KioskKeepingSwapTarget -PriorResults $nullMeta -Sku 'SPE_F1' -SkuData $script:khSkuData | Should -BeNullOrEmpty
        foreach ($meta in @(
            @{ SwapTargetSku = $swapTarget },
            @{ FlaggedSkus = [string[]]@('SPE_F1') },
            @{ FlaggedSkus = [string[]]@('SPE_F1'); SwapTargetSku = $null },
            @{ FlaggedSkus = [string[]]@('SPE_F1'); SwapTargetSku = '   ' },
            @{ FlaggedSkus = [string[]]@('SPE_F1'); SwapTargetSku = [string[]]@($swapTarget) },
            @{ FlaggedSkus = [string[]]@('SPE_F1'); SwapTargetSku = 42 }
        )) {
            Get-KhSwap @((New-KhSwapRec -Metadata $meta)) | Should -BeNullOrEmpty -Because "keys: $(@($meta.Keys | Sort-Object) -join ',')"
        }
    }

    It 'FAILS CLOSED on the replacement: a licence without the Kiosk plan, one without a mailbox, one with no catalogue row' {
        foreach ($target in @('Microsoft_365_E3_(no_Teams)', 'Microsoft_365_F1_EEA_(no_Teams)', 'NOT_A_CATALOGUE_ROW', 'EXCHANGESTANDARD')) {
            Get-KhSwap @((New-KhSwapRec -Metadata @{ FlaggedSkus = [string[]]@('SPE_F1'); SwapTargetSku = $target })) | Should -BeNullOrEmpty -Because $target
        }
    }

    It 'every provider spelling the replacement can be is answered, and nothing else is' {
        foreach ($target in @('Microsoft_365_F3_EEA_(no_Teams)', 'Office_365_F3_EEA_(no_Teams)', 'SPE_F1', 'DESKLESSPACK', 'EXCHANGEDESKLESS')) {
            Get-KhSwap @((New-KhSwapRec -Metadata @{ FlaggedSkus = [string[]]@('SPE_F1'); SwapTargetSku = $target })) | Should -Be $target
        }
    }

    It 'FAILS CLOSED on the tag: the stamp on any other card is not a swap' {
        $spoofed = New-KhPrior -Tag 'DUPLICATE' -Savings 109.08 -Metadata @{ FlaggedSkus = [string[]]@('SPE_F1'); SwapTargetSku = $script:khSwapTarget }
        Get-KhSwap @($spoofed) | Should -BeNullOrEmpty
    }

    It 'FAILS CLOSED on a second booked claim of any tag, in either order; one booking nothing does not count' {
        $swap = New-KhSwapRec
        $claim = New-KhPrior -Tag 'DUPLICATE' -Savings 109.08 -Metadata @{ FlaggedSkus = [string[]]@('SPE_F1') }
        Get-KhSwap @($swap, $claim) | Should -BeNullOrEmpty
        Get-KhSwap @($claim, $swap) | Should -BeNullOrEmpty
        $zeroClaim = New-KhPrior -Tag 'DUPLICATE' -Savings 0 -Metadata @{ FlaggedSkus = [string[]]@('SPE_F1') }
        Get-KhSwap @($swap, $zeroClaim) | Should -Be $script:khSwapTarget
    }

    It 'a booked card naming another licence does not touch the answer' {
        $other = New-KhPrior -Tag 'DUPLICATE' -Savings 20.76 -Metadata @{ FlaggedSkus = [string[]]@('EXCHANGEDESKLESS') }
        Get-KhSwap @((New-KhSwapRec), $other) | Should -Be $script:khSwapTarget
    }

    It 'two booked swaps naming the same licence with different replacements are not one route' {
        $a = New-KhSwapRec
        $b = New-KhSwapRec -Metadata @{ FlaggedSkus = [string[]]@('SPE_F1'); SwapTargetSku = 'Office_365_F3_EEA_(no_Teams)' }
        Get-KhSwap @($a, $b) | Should -BeNullOrEmpty
        Get-KhSwap @($a, (New-KhSwapRec)) | Should -Be $script:khSwapTarget -Because 'the same replacement twice is one route'
    }

    It 'a second booked swap naming the licence WITHOUT the stamp closes the answer, in either order (every claiming card must be a stamped swap)' {
        # 090 writes one card per seat, so this shape is the reader''s contract rather than a chain the engine produces:
        # a card that names the licence and does not say where it goes is a claim the reader cannot see through.
        $stamped = New-KhSwapRec
        $bare = New-KhSwapRec -Metadata @{ FlaggedSkus = [string[]]@('SPE_F1') }
        Get-KhSwap @($stamped, $bare) | Should -BeNullOrEmpty
        Get-KhSwap @($bare, $stamped) | Should -BeNullOrEmpty
    }
}

Describe 'Kiosk already held -- the archive rules stay: bare Kiosk has none' {
    It 'an archive with no archive licence held: an archiving add-on is priced beside F3''s Kiosk, 3.50 - 2.60 = 0.90 a month = 10.80 a year' {
        $seat = New-KhOwaSeat -Skus $script:khF3P1 -Shape 'exMeasuredArchiveWeb' -Override $script:khArchive
        $kiosk = Invoke-KhKiosk -Seat $seat
        $kiosk.Savings | Should -Be (10.8d)
        $kiosk.Confidence | Should -BeExactly 'Medium'
        $kiosk.Text | Should -Match ('The archive is provisioned and measured at 1536 MB\. This account already has Exchange Kiosk through its Microsoft 365 F3 license: moving the mailbox onto it with Exchange Online Archiving at ' + [regex]::Escape((Get-KhEur 2.60)) + '/mo and removing Exchange Plan 1 may be a better fit\. Savings: ' + [regex]::Escape((Get-KhEur 0.90)) + '/mo \(' + [regex]::Escape((Get-KhEur 10.80)) + '/yr\)\.$')
        @($kiosk.Metadata.RequiredArchiveSkus) | Should -Be @('EXCHANGEARCHIVE_ADDON')
        $kiosk.Metadata.ArchiveCapacityBasis | Should -BeExactly 'PurchasedModernEoa'
    }

    It 'CONTROL: the same archive on a standalone Plan 1 buys Kiosk and the add-on, which saves nothing -- master''s own text' {
        $alone = Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus @('EXCHANGESTANDARD') -Shape 'exMeasuredArchiveWeb' -Override $script:khArchive)
        $alone.Savings | Should -Be 0
        $alone.Confidence | Should -BeExactly 'Review'
        [string]$alone.Text | Should -BeExactly (Expand-KhEur $script:khMasterText['zero-delta-archive'])
        $alone.Text | Should -Match 'Exchange Kiosk paired with Exchange Online Archiving costs'
    }

    It 'a held archiving add-on keeps the archive: the whole Plan 1 is booked and the add-on''s own price is stated' {
        $kiosk = Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus @('SPE_F1', 'EXCHANGESTANDARD', 'EXCHANGEARCHIVE_ADDON') -Shape 'exMeasuredArchiveWeb' -Override $script:khArchive)
        $kiosk.Savings | Should -Be ([decimal]42.00)
        $kiosk.Text | Should -Match ('moving the mailbox onto it and removing Exchange Plan 1 may be a better fit\. The retained Exchange Online Archiving add-on remains separately licensed at ' + [regex]::Escape((Get-KhEur 2.60)) + '/mo\. Savings: ')
        $kiosk.Metadata.ArchiveCapacityBasis | Should -BeExactly 'RetainedModernEoa'
        @($kiosk.Metadata.RequiredArchiveSkus) | Should -Be @('EXCHANGEARCHIVE_ADDON')
    }

    It 'a frontline compliance add-on keeps the archive, live or switched off: the whole Plan 1 is booked with today''s retained wording' {
        $live = Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus @('SPE_F1', 'EXCHANGESTANDARD', 'SPE_F5_COMP') -Shape 'exMeasuredArchiveWeb' -Override $script:khArchive)
        $live.Savings | Should -Be ([decimal]42.00)
        $live.Text | Should -Match 'The retained Microsoft 365 F5 Compliance Add-on includes Exchange Online Archiving, so no separate archiving add-on is needed\. Savings: '
        @($live.Metadata.RequiredArchiveSkus) | Should -Be @('SPE_F5_COMP')
        $off = Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus @('SPE_F1', 'EXCHANGESTANDARD', 'SPE_F5_COMP') -Off @{ 'SPE_F5_COMP' = @('EXCHANGE_S_ARCHIVE_ADDON') } -Shape 'exMeasuredArchiveWeb' -Override $script:khArchive)
        $off.Savings | Should -Be ([decimal]42.00)
        $off.Text | Should -Match 'Its archive plan is switched off for this account, and switching it back on is what keeps the archive protected on Exchange Kiosk\.'
    }

    It 'an archiving add-on priced at or above the Plan 1 saves nothing: a Review at zero naming the add-on''s price' {
        $kiosk = Use-KhPrice -Sku 'EXCHANGEARCHIVE_ADDON' -Value 3.50 -Run {
            Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF3P1 -Shape 'exMeasuredArchiveWeb' -Override $script:khArchive)
        }
        $kiosk.Savings | Should -Be 0
        $kiosk.Confidence | Should -BeExactly 'Review'
        $kiosk.Text | Should -Match ('This account already has Exchange Kiosk through its Microsoft 365 F3 license, but keeping the archive on it needs Exchange Online Archiving at ' + [regex]::Escape((Get-KhEur 3.50)) + '/mo\. That combination produces no positive saving at current pricing, so no change is proposed\.')
        $kiosk.Text | Should -Not -Match 'Savings:|would free approximately'
        $kiosk.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse -Because 'a zero Review claims no source licence'
    }

    It 'an archive with no archive licence held and the add-on unpriced: a Review naming that price, not the Kiosk''s' {
        $kiosk = Use-KhPrice -Sku 'EXCHANGEARCHIVE_ADDON' -Value $null -Run {
            Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF3P1 -Shape 'exMeasuredArchiveWeb' -Override $script:khArchive)
        }
        $kiosk.Savings | Should -Be 0
        $kiosk.Confidence | Should -BeExactly 'Review'
        $kiosk.Text | Should -Match 'moving the mailbox onto it with Exchange Online Archiving and removing Exchange Plan 1 may be suitable\. '
        $kiosk.Text | Should -Match 'The required Exchange Online Archiving price is not in the current price list\.'
        $kiosk.Text | Should -Not -Match 'Kiosk target'
    }

    It 'CONTROL: with no archive the add-on is never priced, on F3 or beside Microsoft 365 F1' {
        (Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF3P1)).Text | Should -Not -Match 'Archiving'
        (Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF1P1)).Text | Should -Not -Match 'paired with'
    }
}

# Each It builds the held seat (Microsoft 365 F3 beside the Plan 1) and its TWIN (the same seat with Microsoft 365 F1 in
# F3's place: F1 carries no Kiosk, so the twin is the purchase path), derives the held card's text FROM the twin's by
# replacing only the sentences the change names, and compares the two whole -- any other difference fails.
Describe 'Kiosk already held -- every text arm says what the action is, and reads like its purchase-path twin apart from the named sentences' {
    It 'the booked arm names the held Kiosk and books the whole Plan 1: <Kind>' -ForEach @(
        @{ Kind = 'none'; Off = @{} }
        @{ Kind = 'off';  Off = @{ 'SPE_F1' = @('EXCHANGE_S_DESKLESS') } }
    ) {
        $twin = Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF1P1)
        $held = Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF3P1 -Off $Off)
        $twin.Savings | Should -Be (21.24d)
        $held.Savings | Should -Be ([decimal]42.00)
        Get-KhPlanKind $held.Text | Should -BeExactly $Kind
        $expected = Convert-KhTwin $twin.Text @(, @($script:khPurchaseBooked, "$($script:khMove) may be a better fit.$($script:khPlan[$Kind]) $($script:khHeldSavings)"))
        [string]$held.Text | Should -BeExactly $expected
    }

    It 'the booked arm keeps the client lead of #344 -- <Case> -- and differs from its twin only in the Kiosk sentence' -ForEach @(
        @{ Case = 'no client observed'; Shape = 'exMeasuredWeb';    Clients = @();       Lead = ', 1.5 GB storage (< 2 GB), 100 emails (20 sent, 80 received) -- no Outlook desktop client observed in the report period.' }
        @{ Case = 'OWA alone';          Shape = 'exMeasuredWeb';    Clients = @('OWA');  Lead = ' but uses OWA only, 1.5 GB storage (< 2 GB), 100 emails (20 sent, 80 received), web-only access -- no Outlook desktop client observed in the report period.' }
        @{ Case = 'POP3 alone';         Shape = 'exMeasuredLegacy'; Clients = @();       Lead = ' but uses POP3 only, 1.5 GB storage (< 2 GB), 150 emails (50 sent, 100 received) -- no Outlook desktop client observed in the report period. Exchange Kiosk supports POP, though not IMAP.' }
    ) {
        $override = if ($Clients) { Get-KhClients @($Clients) } else { @{} }
        $twin = Invoke-KhKiosk -Seat (New-KhSeat -Shape $Shape -Skus $script:khF1P1 -Override $override)
        $held = Invoke-KhKiosk -Seat (New-KhSeat -Shape $Shape -Skus $script:khF3P1 -Override $override)
        [string]$twin.Text | Should -BeLike ("Has Exchange Plan 1 ($(Get-KhEur 3.50)/mo)$Lead*") -Because 'non-vacuity: the twin carries the lead'
        $expected = Convert-KhTwin $twin.Text @(, @($script:khPurchaseBooked, "$($script:khMove) may be a better fit. $($script:khHeldSavings)"))
        [string]$held.Text | Should -BeExactly $expected
    }

    It 'the Conditional Access and Defender note says that removing the Plan 1 does not change the gap, and the purchase path keeps saying the downgrade does not' {
        $twin = Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF1P1 -Override $script:khCaMdo)
        $held = Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF3P1 -Override $script:khCaMdo)
        [string]$twin.Text | Should -Match 'This is a pre-existing gap the downgrade does not change -- consider adding'
        [string]$held.Text | Should -Match 'This is a pre-existing gap removing Exchange Plan 1 does not change -- consider adding'
        $expected = Convert-KhTwin $twin.Text @(
            , @($script:khPurchaseBooked, "$($script:khMove) may be a better fit. $($script:khHeldSavings)")
            , @('This is a pre-existing gap the downgrade does not change', 'This is a pre-existing gap removing Exchange Plan 1 does not change')
        )
        [string]$held.Text | Should -BeExactly $expected
    }

    It 'the hold-demoted arm states the figure as conditional and books nothing, with no booking voice: <Kind>' -ForEach @(
        @{ Kind = 'none'; Off = @{} }
        @{ Kind = 'off';  Off = @{ 'SPE_F1' = @('EXCHANGE_S_DESKLESS') } }
    ) {
        $patch = @{ ExoConnected = $false }
        $twin = Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF1P1 -TenantPatch $patch)
        $held = Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF3P1 -Off $Off -TenantPatch $patch)
        $held.Savings | Should -Be 0
        $held.Confidence | Should -BeExactly 'Review'
        $held.Text | Should -Match 'would free approximately'
        $held.Text | Should -Not -Match 'Savings:'
        $held.Text | Should -Not -Match 'Potential'
        Get-KhPlanKind $held.Text | Should -BeExactly $Kind
        $expected = Convert-KhTwin $twin.Text @(
            , @($script:khPurchaseFuture, "$($script:khHeldFuture)$($script:khPlan[$Kind])")
            , @($script:khSupplPurchase, $script:khSupplHeld)
        )
        [string]$held.Text | Should -BeExactly $expected
    }

    It 'the hold-demoted arm with an archive to keep: the hold note names removing the Plan 1' {
        $patch = @{ ExoConnected = $false }
        $held = Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF3P1 -Off $script:khF3Off -Shape 'exMeasuredArchiveWeb' -Override $script:khArchive -TenantPatch $patch)
        $held.Savings | Should -Be 0
        $held.Confidence | Should -BeExactly 'Review'
        $held.Text | Should -Match ('If hold state is clear, moving the mailbox onto the Exchange Kiosk included in its Microsoft 365 F3 license with Exchange Online Archiving at ' + [regex]::Escape((Get-KhEur 2.60)) + '/mo and removing Exchange Plan 1 would free approximately ' + [regex]::Escape((Get-KhEur 0.90)) + '/mo')
        $held.Text | Should -Match 'The proposed target includes Exchange Online Archiving, but confirm the mailbox hold state before removing Exchange Plan 1\.$'
        $held.Text | Should -Not -Match 'before switching plans|Savings:'
    }

    It 'the client-unmeasured arm asks to verify before removing the Plan 1 and states the figure as conditional: <Kind>' -ForEach @(
        @{ Kind = 'none'; Off = @{} }
        @{ Kind = 'off';  Off = @{ 'SPE_F1' = @('EXCHANGE_S_DESKLESS') } }
    ) {
        $drop = [string[]]@('EmailAppUsageData')
        $twin = Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF1P1 -DropToken $drop)
        $held = Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF3P1 -Off $Off -DropToken $drop)
        $held.Savings | Should -Be 0
        $held.Confidence | Should -BeExactly 'Review'
        $held.Text | Should -Not -Match 'Savings:'
        Get-KhPlanKind $held.Text | Should -BeExactly $Kind
        $expected = Convert-KhTwin $twin.Text @(
            , @('is in use before downgrading.', 'is in use before removing Exchange Plan 1.')
            , @("If confirmed OWA-only, $($script:khPurchaseFuture)", "If confirmed OWA-only, $($script:khHeldFuture)$($script:khPlan[$Kind])")
        )
        [string]$held.Text | Should -BeExactly $expected
    }

    It 'the arm that books nothing beside an archive to buy names the add-on''s price and proposes no change, with no booking voice' {
        # The add-on priced at the Plan 1: Kiosk + add-on costs more than the Plan 1 where a Kiosk is bought, and the add-on alone saves nothing where one is held.
        $cards = Use-KhPrice -Sku 'EXCHANGEARCHIVE_ADDON' -Value 3.50 -Run {
            @{
                Twin = Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF1P1 -Shape 'exMeasuredArchiveWeb' -Override $script:khArchive)
                Held = Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF3P1 -Off $script:khF3Off -Shape 'exMeasuredArchiveWeb' -Override $script:khArchive)
            }
        }
        $cards.Twin.Savings | Should -Be 0
        $cards.Held.Savings | Should -Be 0
        $cards.Held.Confidence | Should -BeExactly 'Review'
        $expected = Convert-KhTwin $cards.Twin.Text @(, @(
            "Exchange Kiosk paired with Exchange Online Archiving costs $(Get-KhEur 5.23)/mo as a complete archive-safe target.",
            "$($script:khHas), but keeping the archive on it needs Exchange Online Archiving at $(Get-KhEur 3.50)/mo."
        ))
        [string]$cards.Held.Text | Should -BeExactly $expected
        $cards.Held.Text | Should -Not -Match 'Savings:|would free approximately|Its Exchange Kiosk plan' -Because 'no change is proposed, so there is nothing to switch back on'
    }

    It 'the missing-price arm: the Plan 1 price missing is a Review that names that price, and proposes the same move as a suitable one: <Kind>' -ForEach @(
        @{ Kind = 'none'; Off = @{} }
        @{ Kind = 'off';  Off = @{ 'SPE_F1' = @('EXCHANGE_S_DESKLESS') } }
    ) {
        $cards = Use-KhPrice -Sku 'EXCHANGESTANDARD' -Value $null -Run {
            @{
                Twin = Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF1P1)
                Held = Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF3P1 -Off $Off)
            }
        }
        $cards.Held.Savings | Should -Be 0
        $cards.Held.Confidence | Should -BeExactly 'Review'
        Get-KhPlanKind $cards.Held.Text | Should -BeExactly $Kind
        $expected = Convert-KhTwin $cards.Twin.Text @(, @(
            'Exchange Kiosk without the Exchange Online Archiving add-on may be a suitable downgrade target.',
            "$($script:khMove) may be suitable.$($script:khPlan[$Kind])"
        ))
        [string]$cards.Held.Text | Should -BeExactly $expected
        $cards.Held.Text | Should -Match 'The held Exchange Plan 1 price is not in the current price list\.'
        $cards.Held.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse -Because 'a zero Review claims no source licence'
    }

    It 'the Kiosk price row removed changes nothing where a Kiosk is held; on a standalone Plan 1 it is a Review' {
        $held = Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF3P1)
        $heldNoRow = Use-KhPrice -Sku 'EXCHANGEDESKLESS' -Value $null -Run { Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF3P1) }
        $bareNoRow = Use-KhPrice -Sku 'EXCHANGEDESKLESS' -Value $null -Run { Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus @('EXCHANGESTANDARD')) }
        $heldNoRow.Savings | Should -Be ([decimal]42.00)
        [string]$heldNoRow.Text | Should -BeExactly ([string]$held.Text)
        $bareNoRow.Savings | Should -Be 0
        $bareNoRow.Text | Should -Match 'The Exchange Kiosk target price is not in the current price list\.' -Because 'CONTROL: buying a Kiosk needs its price'
    }

    It 'a catalogue that does not name Exchange Kiosk as a purchasable target changes nothing where a Kiosk is held; on a standalone Plan 1 it is a Review' {
        $held = Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF3P1)
        $heldNoName = Use-KhName -Sku 'EXCHANGEDESKLESS' -Run { Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF3P1) }
        $bareNoName = Use-KhName -Sku 'EXCHANGEDESKLESS' -Run { Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus @('EXCHANGESTANDARD')) }
        $heldNoName.Savings | Should -Be ([decimal]42.00)
        [string]$heldNoName.Text | Should -BeExactly ([string]$held.Text)
        $bareNoName.Savings | Should -Be 0
        $bareNoName.Text | Should -Match 'The current catalogue does not establish Exchange Kiosk as an eligible mailbox target\.' -Because 'CONTROL: buying a Kiosk needs the catalogue to name it'
    }

    It 'the Plan 1 price missing beside a missing Kiosk price or Kiosk name: where a Kiosk is held only the Plan 1 price is named' {
        $bothPrices = Use-KhPrice -Sku 'EXCHANGESTANDARD' -Value $null -Run {
            Use-KhPrice -Sku 'EXCHANGEDESKLESS' -Value $null -Run {
                @{
                    Held = Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF3P1)
                    Bare = Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus @('EXCHANGESTANDARD'))
                }
            }
        }
        $bothPrices.Held.Savings | Should -Be 0
        $bothPrices.Held.Text | Should -Match 'The held Exchange Plan 1 price is not in the current price list\.'
        $bothPrices.Held.Text | Should -Not -Match 'Kiosk target|Prices for the'
        $bothPrices.Bare.Text | Should -Match 'Prices for the held Exchange Plan 1 and the Exchange Kiosk target are not in the current price list\.' -Because 'CONTROL: the downgrade names both'
        $noName = Use-KhPrice -Sku 'EXCHANGESTANDARD' -Value $null -Run {
            Use-KhName -Sku 'EXCHANGEDESKLESS' -Run {
                @{
                    Held = Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF3P1)
                    Bare = Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus @('EXCHANGESTANDARD'))
                }
            }
        }
        $noName.Held.Text | Should -Match 'The held Exchange Plan 1 price is not in the current price list\.'
        $noName.Held.Text | Should -Not -Match 'does not establish'
        $noName.Bare.Text | Should -Match 'The current catalogue does not establish Exchange Kiosk as an eligible mailbox target\.' -Because 'CONTROL: the downgrade says the catalogue does not name the Kiosk'
    }

    It 'the archiving add-on unpriced beside an archive to keep: a Review naming that price, with the same sentence about the Kiosk plan' {
        $held = Use-KhPrice -Sku 'EXCHANGEARCHIVE_ADDON' -Value $null -Run {
            Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF3P1 -Off $script:khF3Off -Shape 'exMeasuredArchiveWeb' -Override $script:khArchive)
        }
        $held.Savings | Should -Be 0
        $held.Text | Should -Match ('moving the mailbox onto it with Exchange Online Archiving and removing Exchange Plan 1 may be suitable\.' + [regex]::Escape($script:khOffSentence))
        $held.Text | Should -Match 'The required Exchange Online Archiving price is not in the current price list\.'
    }

    It 'the sentence about the Kiosk plan follows the evidence, and the figure never does: <Case>' -ForEach @(
        @{ Case = 'F3 off, both maps: the per-licence map names F3';                         Skus = @('SPE_F1', 'EXCHANGESTANDARD');                      Off = $true;  Maps = 'both';    Kind = 'off';    Licence = 'Microsoft 365 F3' }
        @{ Case = 'F3 off, the per-licence map missing: the per-user set over-reads';        Skus = @('SPE_F1', 'EXCHANGESTANDARD');                      Off = $true;  Maps = 'perUser'; Kind = 'verify'; Licence = 'Microsoft 365 F3' }
        @{ Case = 'F3 off, neither map';                                                     Skus = @('SPE_F1', 'EXCHANGESTANDARD');                      Off = $true;  Maps = 'neither'; Kind = 'verify'; Licence = 'Microsoft 365 F3' }
        @{ Case = 'nothing off, both maps present';                                          Skus = @('SPE_F1', 'EXCHANGESTANDARD');                      Off = $false; Maps = 'both';    Kind = 'none';   Licence = 'Microsoft 365 F3' }
        @{ Case = 'nothing off, neither map';                                                Skus = @('SPE_F1', 'EXCHANGESTANDARD');                      Off = $false; Maps = 'neither'; Kind = 'verify'; Licence = 'Microsoft 365 F3' }
        @{ Case = 'F3 off beside a LIVE standalone Kiosk, both maps: the live one is named'; Skus = @('EXCHANGEDESKLESS', 'SPE_F1', 'EXCHANGESTANDARD'); Off = $true;  Maps = 'both';    Kind = 'none';   Licence = 'Exchange Online Kiosk' }
        @{ Case = 'the same seat without the per-licence map: a live plan is not called off';  Skus = @('EXCHANGEDESKLESS', 'SPE_F1', 'EXCHANGESTANDARD'); Off = $true;  Maps = 'perUser'; Kind = 'verify'; Licence = 'Exchange Online Kiosk' }
        @{ Case = 'the same seat, neither map';                                              Skus = @('EXCHANGEDESKLESS', 'SPE_F1', 'EXCHANGESTANDARD'); Off = $true;  Maps = 'neither'; Kind = 'verify'; Licence = 'Exchange Online Kiosk' }
        @{ Case = 'F3 off and listed first, a LIVE standalone Kiosk second: the live one is named, in either order'; Skus = @('SPE_F1', 'EXCHANGEDESKLESS', 'EXCHANGESTANDARD'); Off = $true; Maps = 'both'; Kind = 'none'; Licence = 'Exchange Online Kiosk' }
        @{ Case = 'both Kiosk plans off, both maps: the first provider is named and its plan is to be switched back on'; Skus = @('SPE_F1', 'EXCHANGEDESKLESS', 'EXCHANGESTANDARD'); Off = $true; Both = $true; Maps = 'both'; Kind = 'off'; Licence = 'Microsoft 365 F3' }
    ) {
        # (Both is optional data: under strict mode a key a row lacks is read through the row's indexer.)
        $offMap = @{}
        if ($Off) { $offMap['SPE_F1'] = @('EXCHANGE_S_DESKLESS') }
        if ($_['Both']) { $offMap['EXCHANGEDESKLESS'] = @('EXCHANGE_S_DESKLESS') }
        $seat = New-KhOwaSeat -Skus $Skus -Off $offMap
        if ($Maps -ne 'both') { $seat.Tenant.Remove('UserLicenseOffTokensMap') }
        if ($Maps -eq 'neither') { $seat.Tenant.Remove('UserDisabledPlansMap') }
        $rec = Invoke-KhKiosk -Seat $seat
        $rec.Savings | Should -Be ([decimal]42.00) -Because 'the entitlement decides the figure; the evidence decides the wording'
        $rec.Text | Should -Match ('This account already has Exchange Kiosk through its ' + [regex]::Escape($Licence) + ' license:')
        Get-KhPlanKind $rec.Text | Should -BeExactly $Kind
        if ($Kind -ne 'off') { $rec.Text | Should -Not -Match 'is switched off for this account' }
    }
}

Describe 'Kiosk already held -- the metadata of the held card, its Tier and its row' {
    It 'the booked card stamps the Plan 1 and the Kiosk it ends on, as it did, and names no provider' {
        $rec = Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF3P1 -Off $script:khF3Off)
        @($rec.Metadata.FlaggedSkus) | Should -Be @('EXCHANGESTANDARD')
        @($rec.Metadata.ExchangeTargetSkus) | Should -Be @('EXCHANGEDESKLESS')
        $rec.Metadata.ContainsKey('RequiredKioskSkus') | Should -BeFalse -Because 'no reader of a provider stamp exists; the stamp joins with its reader'
        $rec.Metadata.ContainsKey('RequiredArchiveSkus') | Should -BeFalse -Because 'no archive on this mailbox'
        @($rec.Metadata.Keys | Sort-Object) | Should -Be @('ExchangeTargetSkus', 'FlaggedSkus')
        $rec.Tier | Should -Be 2
    }

    It 'the stamps are the purchase path''s own: the twin''s metadata is the same' {
        $held = Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF3P1)
        $twin = Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF1P1)
        @($held.Metadata.Keys | Sort-Object) | Should -Be @($twin.Metadata.Keys | Sort-Object)
        @($held.Metadata.FlaggedSkus) | Should -Be @($twin.Metadata.FlaggedSkus)
        @($held.Metadata.ExchangeTargetSkus) | Should -Be @($twin.Metadata.ExchangeTargetSkus)
    }

    It 'with an archive to buy the archive stamps are the purchase path''s: the add-on to buy, on a purchased basis' {
        $rec = Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF3P1 -Shape 'exMeasuredArchiveWeb' -Override $script:khArchive)
        @($rec.Metadata.FlaggedSkus) | Should -Be @('EXCHANGESTANDARD')
        @($rec.Metadata.ExchangeTargetSkus) | Should -Be @('EXCHANGEDESKLESS')
        @($rec.Metadata.RequiredArchiveSkus) | Should -Be @('EXCHANGEARCHIVE_ADDON')
        $rec.Metadata.ArchiveCapacityBasis | Should -BeExactly 'PurchasedModernEoa'
        $rec.Metadata.ContainsKey('RequiredKioskSkus') | Should -BeFalse
    }

    It 'every card that books nothing stamps nothing and is Tier 2: <Case>' -ForEach @(
        @{ Case = 'hold unverified';          Patch = @{ ExoConnected = $false }; Drop = @();                      Shape = 'exMeasuredWeb';        Override = @{} }
        @{ Case = 'client use unmeasured';    Patch = @{};                        Drop = @('EmailAppUsageData');  Shape = 'exMeasuredWeb';        Override = @{} }
        @{ Case = 'hold unverified, archive'; Patch = @{ ExoConnected = $false }; Drop = @();                      Shape = 'exMeasuredArchiveWeb'; Override = @{ ArchiveSizeMB = 1536 } }
    ) {
        $rec = Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF3P1 -Off $script:khF3Off -TenantPatch $Patch -DropToken ([string[]]$Drop) -Shape $Shape -Override $Override)
        $rec.Savings | Should -Be 0
        $rec.Tier | Should -Be 2
        $rec.Metadata.Count | Should -Be 0 -Because 'a zero Review claims no licence and names no target'
    }

    It 'the arms that book nothing for want of a price or of a saving stamp nothing and are Tier 2 too' {
        $zeroDelta = Use-KhPrice -Sku 'EXCHANGEARCHIVE_ADDON' -Value 3.50 -Run {
            Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF3P1 -Shape 'exMeasuredArchiveWeb' -Override $script:khArchive)
        }
        $missingPrice = Use-KhPrice -Sku 'EXCHANGESTANDARD' -Value $null -Run { Invoke-KhKiosk -Seat (New-KhOwaSeat -Skus $script:khF3P1) }
        foreach ($rec in @($zeroDelta, $missingPrice)) {
            $rec | Should -Not -BeNullOrEmpty
            $rec.Savings | Should -Be 0
            $rec.Confidence | Should -BeExactly 'Review'
            $rec.Tier | Should -Be 2
            $rec.Metadata.Count | Should -Be 0
        }
    }

    It 'the row of a card that books nothing books nothing: a Tier 1 zero would be re-inflated to the full cost' -ForEach @(
        @{ Case = 'hold unverified';       Patch = @{ ExoConnected = $false }; Drop = @() }
        @{ Case = 'client use unmeasured'; Patch = @{};                        Drop = @('EmailAppUsageData') }
    ) {
        $seat = New-KhOwaSeat -Skus $script:khF3P1 -Off $script:khF3Off -TenantPatch $Patch -DropToken ([string[]]$Drop)
        $recs = Invoke-KhSet -Seat $seat
        $kiosk = Get-KhRec $recs 'EXO_KIOSK'
        $kiosk.Count | Should -Be 1 -Because 'non-vacuity: the full set fires the zero card'
        $kiosk[0].Savings | Should -Be 0
        $row = Get-KhRow $seat $recs
        (Get-KhRowMoney $row 'Estimated Annual Savings (EUR)') | Should -Be ([decimal]0) -Because "a Tier 1 zero books the seat's full cost ($($seat.Ctx.AnnualCost))"
    }
}

Describe 'Kiosk already held -- the cards that read 205''s claim' {
    BeforeAll {
        $script:khBusiness = @{ TenantFamily = 'Business'; BusinessFamilyConsumed = 10; BusinessFamilyProvisioned = 10 }
    }

    It '278''s Plan 1 consolidation stands down beside the booked removal on a Business-family F3 + Plan 1 + Apps for business seat' {
        # Apps for business, not Apps for enterprise: 190's Apps arbitrage claims the latter first and stands 278 down on its
        # own, which would make this pass without 205.
        $stack = @('SPE_F1', 'EXCHANGESTANDARD', 'O365_BUSINESS')
        $recs = Invoke-KhSet -Seat (New-KhOwaSeat -Skus $stack -TenantPatch $script:khBusiness)
        $kiosk = Get-KhRec $recs 'EXO_KIOSK'
        $kiosk.Count | Should -Be 1
        $kiosk[0].Savings | Should -Be ([decimal]42.00)
        (Get-KhRec $recs 'APPS_ARBITRAGE').Count | Should -Be 0 -Because 'non-vacuity: nothing else stands 278 down here'
        $bundleBeside = Get-KhRec $recs 'BUNDLE_OPPORTUNITY'
        @($bundleBeside | Where-Object { $_.Savings -gt 0 }).Count | Should -Be 0 -Because '205 books the Plan 1; consolidating it again would count it twice'
        # CONTROL: an Outlook desktop user gets no 205 card, so the consolidation books (Plan 1 + Apps -> Business Standard).
        $recsDesktop = Invoke-KhSet -Seat (New-KhOwaSeat -Skus $stack -Override @{ UsesOutlookDesktop = $true } -TenantPatch $script:khBusiness)
        (Get-KhRec $recsDesktop 'EXO_KIOSK').Count | Should -Be 0
        $bundleDesktop = Get-KhRec $recsDesktop 'BUNDLE_OPPORTUNITY'
        $bundle = @($bundleDesktop | Where-Object { $_.Savings -gt 0 })
        $bundle.Count | Should -Be 1
        $bundle[0].Text | Should -Match '^Exchange Plan 1 '
    }

    It '278''s Kiosk + Apps consolidation composes with the removal of the Plan 1: the row is the whole stack less Business Standard, exactly' {
        $stack = @('EXCHANGEDESKLESS', 'EXCHANGESTANDARD', 'O365_BUSINESS')
        $seat = New-KhOwaSeat -Skus $stack -TenantPatch $script:khBusiness
        $recs = Invoke-KhSet -Seat $seat
        $kiosk = Get-KhRec $recs 'EXO_KIOSK'
        $kiosk.Count | Should -Be 1
        $kiosk[0].Savings | Should -Be ([decimal]42.00)
        $bundles = Get-KhRec $recs 'BUNDLE_OPPORTUNITY'
        $bundle = @($bundles | Where-Object { $_.Savings -gt 0 })
        $bundle.Count | Should -Be 1 -Because 'non-vacuity: the Kiosk + Apps consolidation books beside the Plan 1 removal'
        $bundle[0].Text | Should -Match '^Exchange Kiosk '
        $stackMonthly = (ConvertTo-StableDecimal (Get-SkuMonthlyPrice 'EXCHANGEDESKLESS')) + (ConvertTo-StableDecimal (Get-SkuMonthlyPrice 'EXCHANGESTANDARD')) + (ConvertTo-StableDecimal (Get-SkuMonthlyPrice 'O365_BUSINESS'))
        $businessStandard = (ConvertTo-StableDecimal (Get-SkuMonthlyPrice 'O365_BUSINESS_PREMIUM'))
        $expected = [math]::Round(($stackMonthly - $businessStandard) * 12, 2)
        $expected | Should -Be (48.48d) -Because 'non-vacuity: (1.73 + 3.50 + 11.55 - 12.74) x 12'
        ((ConvertTo-StableDecimal $kiosk[0].Savings) + (ConvertTo-StableDecimal $bundle[0].Savings)) | Should -Be $expected
        (Get-KhRowMoney (Get-KhRow $seat $recs) 'Estimated Annual Savings (EUR)') | Should -Be $expected
        $expected | Should -BeLessThan ((ConvertTo-StableDecimal $seat.Ctx.AnnualCost))
    }

    It '275 owns the zero-email F3 + Plan 1 mailbox: 205 stays silent, the Plan 1 is booked once by 275 beside the F3 to F1 card, and the row stays below the seat''s cost' {
        # A measured idle mailbox, so the downgrade itself removes the mailbox and both cards book (card 265, owner 2026-12-14).
        $silent = @{ EmailSend = 0; EmailReceive = 0; EmailTotal = 0; EmailRead = 0
                     Email = [PSCustomObject]@{ 'Send Count' = '0'; 'Receive Count' = '0'; 'Read Count' = '0' }
                     Mailbox = [PSCustomObject]@{ 'Storage Used (Byte)' = '1048576' } }
        # A Windows VDA license keeps the Azure Virtual Desktop rights, so the F3 to F1 card books (finding 17).
        $seat = New-KhOwaSeat -Skus (@($script:khF3P1) + 'E3_VDA_only') -Override $silent
        $recs = Invoke-KhSet -Seat $seat
        (Get-KhRec $recs 'EXO_KIOSK').Count | Should -Be 0
        $shelf = Get-KhRec $recs 'EXO_SHELFWARE'
        $shelf.Count | Should -Be 1 -Because 'non-vacuity: 275 fires on the zero-email seat'
        $shelf[0].Savings | Should -Be ([decimal]42.00)
        @($shelf[0].Metadata.FlaggedSkus) | Should -Be @('EXCHANGESTANDARD')
        $bookedTags = @($recs | Where-Object { $_.Savings -gt 0 } | ForEach-Object { $_.Tag } | Sort-Object -Unique) -join ','
        $bookedTags | Should -BeExactly 'EXO_SHELFWARE,F3_TO_F1' -Because '275 books the Plan 1 and 265 books the F3 to F1 move, each on its own license; a third booked card, 205 above all, would count the Plan 1 again'
        (Get-KhRowMoney (Get-KhRow $seat $recs) 'Estimated Annual Savings (EUR)') | Should -BeLessThan ((ConvertTo-StableDecimal $seat.Ctx.AnnualCost))
    }

    It '265 never fires beside 205: where the mailbox shows mail activity (sent, received or only read) 205 books and the F3 to F1 card is silent' -ForEach @(
        @{ Case = 'sent and received'; Override = @{} }
        @{ Case = 'only read';         Override = @{ EmailSend = 0; EmailReceive = 0; EmailTotal = 0; EmailRead = 20 } }
    ) {
        $recs = Invoke-KhSet -Seat (New-KhOwaSeat -Skus $script:khF3P1 -Override $Override)
        $kiosk = Get-KhRec $recs 'EXO_KIOSK'
        $kiosk.Count | Should -Be 1 -Because "non-vacuity: 205 fires on the $Case seat"
        $kiosk[0].Savings | Should -Be ([decimal]42.00)
        (Get-KhRec $recs 'F3_TO_F1').Count | Should -Be 0
    }
}

$khHasNode = [bool](Get-Command node -ErrorAction SilentlyContinue)
Describe 'Kiosk already held -- the longest held cards through the real dashboard chain (node, the emitted page)' {
    BeforeAll {
        $script:khHasNode = [bool](Get-Command node -ErrorAction SilentlyContinue)
        $script:khCards = @{}
        $script:khRendered = @{}
        if ($script:khHasNode) {
            $eea = @('Microsoft_365_F3_EEA_(no_Teams)', 'EXCHANGESTANDARD')
            $eeaOff = @{ 'Microsoft_365_F3_EEA_(no_Teams)' = @('EXCHANGE_S_DESKLESS') }
            $archive = Join-KhTraits $script:khArchive @{}
            $rows = [ordered]@{}
            # The longest shapes: the longest licence name (the EEA edition), an archiving add-on to buy, the Kiosk plan switched off,
            # the Conditional Access and Defender note, and the hold supplement.
            $rows['booked-f3-off']       = New-KhRenderRow 'booked-f3-off' (New-KhOwaSeat -Skus $script:khF3P1 -Off $script:khF3Off)
            $rows['booked-f3-verify']    = New-KhRenderRow 'booked-f3-verify' (& { $s = New-KhOwaSeat -Skus $script:khF3P1 -Off $script:khF3Off; $s.Tenant.Remove('UserLicenseOffTokensMap'); $s })
            $rows['booked-longest']      = New-KhRenderRow 'booked-longest' (New-KhOwaSeat -Skus $eea -Off $eeaOff -Shape 'exMeasuredArchiveWeb' -Override $archive)
            $rows['booked-longest-note'] = New-KhRenderRow 'booked-longest-note' (New-KhOwaSeat -Skus $eea -Off $eeaOff -Shape 'exMeasuredArchiveWeb' -Override (Join-KhTraits $archive $script:khCaMdo))
            $rows['hold-longest']        = New-KhRenderRow 'hold-longest' (New-KhOwaSeat -Skus $eea -Off $eeaOff -Shape 'exMeasuredArchiveWeb' -Override (Join-KhTraits $archive $script:khCaMdo) -TenantPatch @{ ExoConnected = $false })
            $rows['unmeasured-longest']  = New-KhRenderRow 'unmeasured-longest' (New-KhOwaSeat -Skus $eea -Off $eeaOff -Shape 'exMeasuredArchiveWeb' -Override (Join-KhTraits $archive $script:khCaMdo) -DropToken @('EmailAppUsageData'))
            $rows['twin-booked-note']    = New-KhRenderRow 'twin-booked-note' (New-KhOwaSeat -Skus $script:khF1P1 -Override $script:khCaMdo)
            # A card nobody has to write: eight words past the bar, so the checks below can be seen to fail.
            $synthetic = @{ 'syn-41' = ('Word ' * 40).Trim() + ' end. And a second short sentence stands here.' }
            $script:khRendered = $rows
            $script:khCards = Invoke-KhRender -Rows $rows -Synthetic $synthetic -Folder (Join-Path $TestDrive 'kiosk-held-render')
        }
    }

    It 'the harness runs: every case rendered a card, and the bullet check can FAIL (a 41-word bullet is refused)' -Skip:(-not $khHasNode) {
        foreach ($name in $script:khRendered.Keys) { $script:khCards[$name] | Should -Not -BeNullOrEmpty -Because "$name rendered" }
        @(Get-KhBullets $script:khCards['syn-41']).Count | Should -BeGreaterThan 1
        { Measure-KhBullets $script:khCards['syn-41'] 'syn-41' } | Should -Throw '*over 40 words*'
    }

    It '<Case>: every bullet is a whole sentence of at most 40 words, and the longest is <Longest> words' -Skip:(-not $khHasNode) -ForEach @(
        @{ Case = 'booked-f3-off';       Longest = 40 }
        @{ Case = 'booked-f3-verify';    Longest = 32 }
        @{ Case = 'booked-longest';      Longest = 40 }
        @{ Case = 'booked-longest-note'; Longest = 40 }
        @{ Case = 'hold-longest';        Longest = 40 }
        @{ Case = 'unmeasured-longest';  Longest = 40 }
        @{ Case = 'twin-booked-note';    Longest = 32 }
    ) {
        Measure-KhBullets $script:khCards[$Case] $Case | Should -Be $Longest -Because 'every row records the longest bullet it renders, so a change of length fails the row'
    }

    It 'the sentence about a Kiosk plan switched off is one bullet of its own, exactly the owner''s wording, at exactly the 40-word bar' -Skip:(-not $khHasNode) -ForEach @(
        @{ Case = 'booked-f3-off' }, @{ Case = 'booked-longest' }, @{ Case = 'booked-longest-note' }, @{ Case = 'hold-longest' }, @{ Case = 'unmeasured-longest' }
    ) {
        $own = @(Get-KhBullets $script:khCards[$Case] | Where-Object { $_ -like 'Its Exchange Kiosk plan is switched off*' })
        $own.Count | Should -Be 1
        # cleanBody turns "; " into ", " (the token stays attached to its neighbour), so the rendered sentence is the wording with that one change.
        $own[0] | Should -BeExactly ($script:khOffSentence.Trim() -replace ';\s*', ', ')
        @($own[0] -split '\s+' | Where-Object { $_ }).Count | Should -Be 40
    }

    It 'the verify sentence is one bullet of its own where the evidence cannot say the plan is off' -Skip:(-not $khHasNode) {
        $own = @(Get-KhBullets $script:khCards['booked-f3-verify'] | Where-Object { $_ -like 'Verify that this license*' })
        $own.Count | Should -Be 1
        $own[0] | Should -BeExactly $script:khVerifySentence.Trim()
        @(Get-KhBullets $script:khCards['booked-f3-verify'] | Where-Object { $_ -like '*switched off*' }).Count | Should -Be 0
    }

    It 'the chip is the card''s own figure where the money sentence ends the text, and the note after it takes the chip away exactly as on the purchase path' -Skip:(-not $khHasNode) {
        @(Get-KhChips $script:khCards['booked-f3-off']) | Should -Be @("Savings: $(Get-KhEur 3.50)/mo ($(Get-KhEur 42.00)/yr)")
        @(Get-KhChips $script:khCards['booked-f3-verify']) | Should -Be @("Savings: $(Get-KhEur 3.50)/mo ($(Get-KhEur 42.00)/yr)")
        @(Get-KhChips $script:khCards['booked-longest']) | Should -Be @("Savings: $(Get-KhEur 0.90)/mo ($(Get-KhEur 10.80)/yr)")
        @(Get-KhChips $script:khCards['booked-longest-note']).Count | Should -Be 0 -Because 'the CA and Defender note follows the money sentence, so extractAmount cannot anchor on it'
        @(Get-KhChips $script:khCards['twin-booked-note']).Count | Should -Be 0 -Because 'CONTROL: the purchase-path card does the same'
        @(Get-KhChips $script:khCards['hold-longest']).Count | Should -Be 0
        @(Get-KhChips $script:khCards['unmeasured-longest']).Count | Should -Be 0
    }

    It 'the cards that book nothing carry no money sentence: the figure is prose, never a chip' -Skip:(-not $khHasNode) {
        foreach ($name in @('hold-longest', 'unmeasured-longest')) {
            $script:khRendered[$name].Assessment | Should -Not -Match 'Savings:'
            $script:khRendered[$name].Assessment | Should -Match 'would free approximately'
        }
    }
}
