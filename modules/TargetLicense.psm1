Set-StrictMode -Version Latest

# -- Dependency guard (ExcelWriter PR #95 precedent): TargetLicense needs Get-SkuMonthlyPrice /
# Get-ComplianceNettingAddon / Get-TenantFamilyInfo from Helpers.psm1. The orchestrator imports
# Helpers before this module, but a standalone post-processor (M365-RemediationPlan.ps1 /
# M365-RemediationDoc.ps1) may import the engine chain alone -- without this guard the Helpers
# call sites would throw CommandNotFound. Deliberately NOT -Force (would reset Helpers'
# script-scope logging state) and NOT -Global (nested visibility is sufficient).
if (-not (Get-Command Get-SkuMonthlyPrice -ErrorAction SilentlyContinue)) {
    Import-Module "$PSScriptRoot\Helpers.psm1" -DisableNameChecking
}

# Section-3.4 locked copy (ASCII: '--' for dashes, 'EUR' currency word, no smart quotes).
# Defined ONCE here; Get-TargetLicenseAggregate (T2b) references this constant, never redeclares it.
$script:TargetLicenseDisclaimer = 'Base-license view only. Figures on this tab are the cost of each user''s primary base suite (or base Exchange), not the full license stack. Do not add these totals to the plan''s Optimization Potential -- that total already includes add-on reclaims, account removals, pool waste, and many of the same base moves under Committed. Committed = base moves this plan already packages; Additional = usage-based base candidates not yet in a package (review before acting).'

# Ladder tier map: canonical (alias-resolved) partnumber -> tier label. Add-ons/identity suites
# are deliberately absent -> classified NOT base (never chosen as current_base). O365_BUSINESS_PREMIUM
# is Learn "Business Standard" prepaid naming (section 2.2.3). No-Teams position is a SEPARATE axis
# (Test-TlNoTeams), never encoded here -- alias resolution collapses no-Teams spellings to the
# with-Teams canonical, so tier comes from the canonical and Teams from the held spelling.
$script:TlCanonicalTier = @{
    'ENTERPRISEPREMIUM'        = 'E5'
    'SPE_E5'                   = 'E5'
    'ENTERPRISEPACK'           = 'E3'
    'SPE_E3'                   = 'E3'
    'STANDARDPACK'             = 'E1'
    'SPB'                      = 'BusinessPremium'
    'O365_BUSINESS_PREMIUM'    = 'BusinessStandard'
    'O365_BUSINESS_ESSENTIALS' = 'BusinessBasic'
    'DESKLESSPACK'             = 'F3'
    'SPE_F1'                   = 'F3'
    'M365_F1'                  = 'F1'
    'EXCHANGESTANDARD'         = 'ExoOnly'
    'EXCHANGEENTERPRISE'       = 'ExoOnly'
    'EXCHANGEDESKLESS'         = 'ExoOnly'
}

# Ladder rank (higher wins the multi-base tie-break, section 2.0.1 step 6). E3/BusinessPremium share
# a rank; E1/BusinessStandard share a rank -- matching the spec's grouped ladder.
$script:TlTierRank = @{
    'E5' = 60; 'E3' = 50; 'BusinessPremium' = 50; 'E1' = 40; 'BusinessStandard' = 40
    'BusinessBasic' = 30; 'F3' = 20; 'F1' = 10; 'ExoOnly' = 5
}

# Tiers a litigation-hold / active-archive user must NOT be downgraded onto (section 2.6): E1 is
# EXO Plan 1 (no hold), F-series are kiosk, ExoOnly-kiosk. Business Standard/Premium keep full hold.
$script:TlHoldBlockedTiers = @('E1', 'BusinessBasic', 'F3', 'F1', 'ExoOnly')

# Resolves a held partnumber to its canonical base via SkuData.PlanCapabilityAliases
# (e.g. MICROSOFT365_E3 -> SPE_E3, Office_365_E3_(no_Teams) -> ENTERPRISEPACK), so every
# EEA / no-Teams / HUB / COMM spelling collapses onto the base this module reasons about.
# Same defensive ContainsKey idiom as Helpers' Get-TenantFamilyInfo: an absent SkuData or
# alias map returns the held partnumber unchanged rather than throwing.
function Resolve-SkuCanonical {
    param([string]$Held, $SkuData)
    if ($null -ne $SkuData -and $SkuData.ContainsKey('PlanCapabilityAliases') -and
        $SkuData.PlanCapabilityAliases.ContainsKey($Held)) {
        return [string]$SkuData.PlanCapabilityAliases[$Held]
    }
    return $Held
}

function Test-TlNoTeams {
    param([string]$Held, $SkuData)
    $norm = (('' + $Held) -replace '[_ ]', '').ToLowerInvariant()
    if ($norm -match 'noteams' -or $norm -match 'w/oteams') { return $true }
    $fn = ''
    if ($null -ne $SkuData -and $SkuData.ContainsKey('FriendlyNames') -and
        $SkuData.FriendlyNames.ContainsKey($Held)) {
        $fn = [string]$SkuData.FriendlyNames[$Held]
    }
    $fnorm = (('' + $fn) -replace '[_ ]', '').ToLowerInvariant()
    return ($fnorm -match 'noteams' -or $fnorm -match 'w/oteams')
}

function Get-TlBaseClassification {
    param([string]$Held, [string]$Canonical, $SkuData)
    $tier = ''
    # Design decision A (256-ExoOnlyDowngrade precedent): the Unattended-License spelling
    # alias-resolves to a genuine E3 base canonical, but that SKU exists for unattended Office
    # Apps automation (RPA) whose usage is invisible to every activity report this tool collects
    # -- so it must never be picked as a user's current_base (Task 11) or retargeted. Gated on
    # the HELD spelling precisely because the canonical it resolves to IS a base.
    # Microsoft_365_E3_Extra_Features needs no gate: it alias-resolves to nothing and is absent
    # from $script:TlCanonicalTier, so the map lookup below already classifies it NOT base.
    $isExcludedHeldSpelling = ($Held -match '(?i)unattended')
    if (-not $isExcludedHeldSpelling -and $script:TlCanonicalTier.ContainsKey($Canonical)) {
        $tier = $script:TlCanonicalTier[$Canonical]
    }
    $isBase = [bool]$tier
    $rank = if ($tier -and $script:TlTierRank.ContainsKey($tier)) { $script:TlTierRank[$tier] } else { 0 }
    $teams = if (Test-TlNoTeams -Held $Held -SkuData $SkuData) { 'NoTeams' } else { 'WithTeams' }
    return [pscustomobject]@{ IsBase = $isBase; Tier = $tier; Teams = $teams; Rank = $rank }
}

# Section 2.0.1 -- deterministic base isolation. Reduces a user's whole assigned stack to the ONE
# base licence the target-licence view reasons about: add-ons (Visio/Copilot/Power BI) and identity
# suites (EMS) are dropped by the classifier, and when a user genuinely holds two bases the higher
# ladder rank wins outright while the loser is NAMED in SecondaryBaseSku. Base prices are never
# summed -- this view is the cost of the primary base only, exactly as the section-3.4 disclaimer
# states, so a double-base user must not read as one imaginary combined licence.
function Resolve-CurrentBaseSku {
    param([string[]]$AssignedSkus, $SkuData)
    $bases = @()
    foreach ($held in $AssignedSkus) {
        $h = ([string]$held).Trim()
        if (-not $h) { continue }
        $canon = Resolve-SkuCanonical -Held $h -SkuData $SkuData
        $cls = Get-TlBaseClassification -Held $h -Canonical $canon -SkuData $SkuData
        if (-not $cls.IsBase) { continue }
        # Final-review F2: current-base pricing goes through the module's ONE pricing path
        # (Get-ResolvedSkuPrice, below) rather than a second inline copy of held-first +
        # canonical-fallback -- no keep-in-sync burden, no drift by construction. An unpriced
        # base keeps 0 here; the Priced flag is what target-side callers price-guard on.
        $price = (Get-ResolvedSkuPrice -Held $h -Canonical $canon).MonthlyEUR
        $bases += [pscustomobject]@{ Held = $h; Canonical = $canon; Tier = $cls.Tier; Teams = $cls.Teams; Rank = $cls.Rank; Price = $price }
    }
    if ($bases.Count -eq 0) {
        return [pscustomobject]@{ BaseSku = ''; Canonical = ''; MonthlyEUR = [decimal]0; Tier = ''; Teams = ''; SecondaryBaseSku = ''; NoBase = $true }
    }
    # Deterministic winner: highest rank, then highest held price, then lexicographic held (stable
    # without needing Sort-Object -Stable because the final key is a total order). Never sum bases.
    $sorted = @($bases | Sort-Object -Property `
        @{ Expression = 'Rank'; Descending = $true }, `
        @{ Expression = 'Price'; Descending = $true }, `
        @{ Expression = 'Held'; Descending = $false })
    $winner = $sorted[0]
    $secondary = if ($sorted.Count -gt 1) { [string]$sorted[1].Held } else { '' }
    return [pscustomobject]@{
        BaseSku = $winner.Held; Canonical = $winner.Canonical; MonthlyEUR = [decimal]$winner.Price
        Tier = $winner.Tier; Teams = $winner.Teams; SecondaryBaseSku = $secondary; NoBase = $false
    }
}

# Section 2.2.1 step 3 -- the module's SINGLE pricing path. Held spelling first (an EEA / no-Teams /
# HUB variant is frequently priced on its own row at a DIFFERENT price than the canonical it aliases
# to, and the row the customer actually holds is the truthful one), canonical only as a fallback when
# the held row is absent from M365SkuPricing.csv. Both unpriced -> Priced=$false with MonthlyEUR 0:
# a price is NEVER invented, and callers price-guard off the flag rather than reading 0 as free.
# Get-SkuMonthlyPrice returns [decimal]0.00 for an absent SKU and never throws, so no guard is needed.
function Get-ResolvedSkuPrice {
    param([string]$Held, [string]$Canonical)
    $m = [decimal](Get-SkuMonthlyPrice $Held)
    if ($m -gt 0) { return [pscustomobject]@{ MonthlyEUR = $m; Priced = $true } }
    if ($Canonical -and $Canonical -ne $Held) {
        $m2 = [decimal](Get-SkuMonthlyPrice $Canonical)
        if ($m2 -gt 0) { return [pscustomobject]@{ MonthlyEUR = $m2; Priced = $true } }
    }
    return [pscustomobject]@{ MonthlyEUR = [decimal]0; Priced = $false }
}

# -- LicenseOptimization CSV cell readers --------------------------------------------------------
# Every usage signal this module reasons about arrives as a CSV string, so the readers below are the
# single place that turns a cell into a typed value. StrictMode-safe by construction: Import-Csv only
# materialises the columns present in the header, so an older run's CSV genuinely lacks properties a
# newer consumer asks for, and $Row.Missing would throw under Set-StrictMode -Version Latest.
function Get-TlCell {
    param([object]$Row, [string]$Name)
    if ($null -eq $Row) { return '' }
    $p = $Row.PSObject.Properties[$Name]
    if ($null -eq $p) { return '' }
    $v = $p.Value
    if ($null -eq $v) { return '' }
    return [string]$v
}

# Build-UserRow writes boolean-ish columns as 'Yes'/'No'; 'true'/'1'/'y' are accepted so a
# hand-built or re-exported row is read the same way. Anything else (including '') is false.
function Test-TlFlag {
    param([string]$Value)
    return ((('' + $Value).Trim().ToLowerInvariant()) -in @('yes', 'true', '1', 'y'))
}

# COALESCING numeric read: blank / absent / unparseable all return 0. That contract is correct ONLY
# where a blank genuinely means "nothing to add" (arithmetic accumulation). It must NEVER gate a
# tier decision -- a blank 'Mailbox Size (MB)' alongside the MailboxUsage token in 'Missing Data
# Sources' is UNMEASURED, not a measured zero, and reading it as 0 would certify a downgrade on data
# the audit never collected. Parsing is InvariantCulture and never throws (the CSV is written
# invariant; a stray currency/space character is stripped rather than aborting the row).
function Get-TlNumber {
    param([string]$Value)
    $v = ('' + $Value).Trim()
    if (-not $v) { return [decimal]0 }
    $v = $v -replace '[^0-9,.\-]', ''
    if (-not $v) { return [decimal]0 }
    $d = [decimal]0
    if ([decimal]::TryParse($v, [System.Globalization.NumberStyles]::Number,
            [System.Globalization.CultureInfo]::InvariantCulture, [ref]$d)) { return $d }
    return [decimal]0
}

# Sections 2.1 / 2.2 / 2.6 -- the usage-derived tier a user's measured behaviour supports, expressed
# in the SAME family as the licence they already hold. Three rules constrain the answer:
#   * family labelling -- a Business holder is answered on the Business ladder, an Enterprise holder
#     on the Enterprise one, so the caller never has to translate a rung across families;
#   * right-size-only -- the result is never at or above the current tier's rank. This view exists to
#     surface base-licence reductions, so heavier-than-current usage collapses back to current rather
#     than reading as an upsell the customer never asked to be sold;
#   * honesty guards -- a litigation hold or an active archive removes every sub-E3 rung from the
#     ladder ($script:TlHoldBlockedTiers), because those tiers carry no hold/archive entitlement.
#     The user keeps their current tier and the blocking fact travels with the answer in BlockReason.
# There is deliberately no Business-E5 rung: heavy usage on a Business holder caps at their current
# Business tier instead of crossing into Enterprise E5.
function Get-UsageBaseTier {
    param([object]$UserRow, [string]$CurrentTier, $SkuData)

    $usesDesktop = Test-TlFlag (Get-TlCell $UserRow 'Uses Desktop Apps')
    $mailboxMB = Get-TlNumber (Get-TlCell $UserRow 'Mailbox Size (MB)')
    $teams = (Get-TlNumber (Get-TlCell $UserRow 'Teams: Team Chat')) +
             (Get-TlNumber (Get-TlCell $UserRow 'Teams: Private Chat')) +
             (Get-TlNumber (Get-TlCell $UserRow 'Teams: Calls')) +
             (Get-TlNumber (Get-TlCell $UserRow 'Teams: Meetings')) +
             (Get-TlNumber (Get-TlCell $UserRow 'Teams: Meetings Organized'))
    $email = (Get-TlNumber (Get-TlCell $UserRow 'Exchange: Sent')) +
             (Get-TlNumber (Get-TlCell $UserRow 'Exchange: Received'))
    $hold = Test-TlFlag (Get-TlCell $UserRow 'Litigation Hold')
    $archive = (Test-TlFlag (Get-TlCell $UserRow 'Has Archive Mailbox')) -or
               ((Get-TlCell $UserRow 'Archive Status') -match '(?i)active')

    $family = if ($CurrentTier -in @('BusinessPremium', 'BusinessStandard', 'BusinessBasic')) { 'Business' } else { 'Enterprise' }
    $teamsPos = if ($teams -gt 0) { 'WithTeams' } else { 'NoTeams' }

    if ($usesDesktop) {
        if ($CurrentTier -in @('E5', 'BusinessPremium')) {
            $tier = $CurrentTier   # ceiling: desktop alone never downsizes an E5/BP holder, and never upsells a Business holder to E5
        } else {
            $tier = if ($family -eq 'Business') { 'BusinessStandard' } else { 'E3' }
        }
    } elseif ($mailboxMB -ge 2048) {
        $tier = if ($family -eq 'Business') { 'BusinessBasic' } else { 'E1' }
    } elseif ($mailboxMB -lt 50 -and $email -le 0) {
        # PRE-FOLD F1 GATE -- Task 13b REPLACES this line with 080:198 parity (B1).
        $tier = 'F1'
    } else {
        $tier = 'F3'
    }

    $blocked = $false; $reason = ''
    if (($hold -or $archive) -and ($script:TlHoldBlockedTiers -contains $tier)) {
        $blocked = $true
        $reason = 'litigation hold or active archive present -- sub-E3 downgrade blocked, keep current and review'
        $tier = $CurrentTier
    }

    # Right-size-only: never target a tier at or above the current tier's rank.
    $curRank = if ($script:TlTierRank.ContainsKey($CurrentTier)) { $script:TlTierRank[$CurrentTier] } else { 0 }
    $tgtRank = if ($script:TlTierRank.ContainsKey($tier)) { $script:TlTierRank[$tier] } else { 0 }
    if ($tgtRank -ge $curRank) { $tier = $CurrentTier }

    return [pscustomobject]@{ Tier = $tier; Teams = $teamsPos; Blocked = $blocked; BlockReason = $reason }
}

Export-ModuleMember -Function @()
