Set-StrictMode -Version Latest

# -- Dependency guard (ExcelWriter PR #95 precedent): TargetLicense needs Get-SkuMonthlyPrice /
# Get-ComplianceNettingAddon / Get-TenantFamilyInfo from Helpers.psm1. The orchestrator imports
# Helpers before this module, but a standalone post-processor (M365-RemediationPlan.ps1 /
# M365-RemediationDoc.ps1) may import the engine chain alone -- without this guard the Helpers
# call sites would throw CommandNotFound. Deliberately NOT -Force (would reset Helpers'
# script-scope logging state) and NOT -Global (nested visibility is sufficient).
if (-not (Get-Command Get-SkuMonthlyPrice -ErrorAction SilentlyContinue)) {
    if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
        Import-LoaMemoryModule 'modules/Helpers.psm1'
    } else {
        Import-Module "$PSScriptRoot\Helpers.psm1" -DisableNameChecking
    }
}

# -- Realizing-tag sets (spec 3.2). A base slice can be realized by a ladder-down tag OR the
# off-ladder EXO tag; the Teams slice only by TEAMS_UNBUNDLING; a collapsed slice by their union.
#
# FRONTLINE_DOWNGRADE (081-BusinessToFrontline, shipped PR #111) LANDED IN TASK 21, both halves in
# one commit. Tasks 19 and 20 each refused to add it alone, and were right to: the realizer set and
# $script:TL_TagImpliedTier below have to arrive together. Do not split them again -- and note the
# failure mode INVERTED in fix wave 1. It used to be over-booking (a tag with no map entry realized
# a base slice Committed at the FULL model delta, with no comparison against what the package the
# plan actually booked is worth). Since the cap's unmapped fallback became "the rung the user
# already holds", such a tag now prices its package at 0 and books NOTHING -- it silently DROPS the
# money instead of overstating it. Conservative, still wrong, and now enforced rather than
# described: the 'every realizing tag has an implied rung' drift guard fails on a half-change.
# No other realization-map change is outstanding -- the ideas file's table is stale and would REGRESS
# E3_TO_BP and F3_TO_F1, both already live below. Do not copy it.
$script:TL_BaseTierTags = @('E3_TO_E1','E1_TO_BASIC','E3_TO_BP','BIZ_DOWNGRADE','F3_TO_F1','FRONTLINE','FRONTLINE_RESCUE','FRONTLINE_DOWNGRADE')
$script:TL_TeamsTags    = @('TEAMS_UNBUNDLING')
$script:TL_OffLadderTags= @('EXO_ONLY_DOWNGRADE')

# The PACKAGE-implied TARGET tier behind each realizing tag -- the second input to the divergence
# min-of-deltas (spec 3.3). When the plan's package implies a DIFFERENT rung than the usage model
# picked, Build books only the overlap of the two deltas; a tag absent from this map implies the
# rung the user already holds, i.e. a package delta of 0. 'ExoOnly' is off-ladder by design: 256
# moves the user to standalone Exchange, below every rung this module can price, so the base view
# books the conservative ladder E1 delta and says so.
# EVERY VALUE IS THE TARGET RUNG, NEVER THE SOURCE. The distinction is the whole point -- the delta
# is priced as (current - implied rung), so a value naming the rung the user already holds prices
# the package at 0 and drops its euros into Additional. BIZ_DOWNGRADE shipped that way (the plan's
# own Task 21 listing said 'BusinessStandard', which is 145-BusinessDowngrade's SOURCE); verified
# against 145-BusinessDowngrade.ps1:66, whose target is O365_BUSINESS_ESSENTIALS (or the EEA
# no-Teams Business Basic spelling) -- the BusinessBasic rung -- and corrected in fix wave 3.
# THREE OF THESE ENTRIES ARE ONE-TAG-TWO-TARGET COLLAPSES, and every one of them resolves to the
# DEARER rung ON PURPOSE, not by accident of whichever leg was written down first. The map is
# keyed by TAG, but a scenario may emit one tag for two different targets; the implied delta is
# (current - implied rung), so naming the dearer rung yields the SMALLER package delta, and the Min
# in Build then under-commits rather than overstates. Euros only ever move from Committed to
# Additional, which is the direction a reader can correct; the reverse is a claim they cannot.
#   * FRONTLINE_DOWNGRADE -- 081 emits it for both its F3 and its F1 leg; mapped F3 (the dearer).
#     An F1 entry would overstate the sellable number on every F3-booked row.
#   * FRONTLINE -- 080 carries the same tag on its F3 and its F1 target (080:212-224 picks between
#     them on usage, 080:302 tags the one rec); mapped F3. It carries the tag on a move to Microsoft 365
#     E3 for a Cloud PC as well, which is DEARER than F3: TL_BookedCapTags below closes that gap.
#   * FRONTLINE_RESCUE -- 080's rescue leg (080:94-97) targets Business Basic on a non-Enterprise
#     tenant under the 250-seat arbitrage gate and E1 otherwise. Mapped E1 (8.70 vs Business Basic
#     6.37), the dearer of the two, so a Business-family rescue row under-commits. A family-aware
#     lookup is the obvious refinement -- Build already knows the row's $family before it reads this
#     map -- if that under-commit ever matters on a real tenant. Conservative, not incorrect.
$script:TL_TagImpliedTier = @{
    'E3_TO_E1'           = 'E1'
    'E1_TO_BASIC'        = 'BusinessBasic'
    'E3_TO_BP'           = 'BusinessPremium'
    'BIZ_DOWNGRADE'      = 'BusinessBasic'
    'F3_TO_F1'           = 'F1'
    'FRONTLINE'          = 'F3'
    'FRONTLINE_RESCUE'   = 'E1'
    'FRONTLINE_DOWNGRADE'= 'F3'
    'EXO_ONLY_DOWNGRADE' = 'ExoOnly'
}

# Register item 9. The rung above is the tag's CHEAPEST target for the two tags of card 080, not its dearest: for a Windows 365 Cloud PC the
# card moves the account to Microsoft 365 E3 under the same tags (FRONTLINE from its GUARD 3, FRONTLINE_RESCUE from the archive rescue), and
# (current - F3) is then more than the card booked. The row says what the card booked ('Savings Breakdown'), so for these tags that amount is
# the ceiling of what the package captures of the base move. The rest stays Additional. Where the row names the plan ('Booked Move Plans'), the
# whole move is held to the booked amount instead (Build-TargetLicenseModel), and a rest stays where the row total leaves less than that.
$script:TL_BookedCapTags = @('FRONTLINE', 'FRONTLINE_RESCUE')
# What the view says where a Windows 365 Cloud PC decides the plan and the row names no booked plan ('Booked Move Plans', register item 22: a
# row that names one never gets here). An older export gives a finding's tag and amount ('Savings Breakdown') only, never the plan the
# finding names, so no sentence here says which plan the assessment books: each says what the row shows. Two cases such a row
# cannot tell apart: card 050 names Microsoft 365 E3 under NO_ACTIVITY for an account without activity, and card 080's archive rescue books
# Office 365 E1 under FRONTLINE_RESCUE where a second suite supplies the prerequisites.
# Code CLOUD_PC_PLAN: on Microsoft 365 E3 the plan held is kept, on what the license list shows; from Microsoft 365 E5 the plan shown is E3.
# Both speak of this account only: beside a Frontline Cloud PC the view can still show Microsoft 365 F3 from E3, and that row carries neither.
$script:TlCloudPcKeptFact = "the other licenses held are not shown to supply all of Intune, Entra ID P1 and Windows Enterprise for this account's Windows 365 Cloud PC, so this view keeps the plan held"
$script:TlCloudPcLiftFact = 'the Frontline Right-Sizing finding books a move for this account, which holds a Windows 365 Cloud PC, so this view considers no plan below Microsoft 365 E3'
# From Microsoft 365 E5 the view shows Microsoft 365 E3 only where card 080 booked on the row: an amount above zero under one of its two tags
# in 'Savings Breakdown' (owner, 2026-12-26). 'Frontline Right-Sizing' is the category of card 080's tags, the name the workbook gives the
# finding; its third tag, FRONTLINE_BLOCKED, is the held card and books EUR 0. On an export that does not name the plan, card 050's move to Microsoft 365 E3 is not followed: the plan held is kept. Why the
# plan held is kept, by block code: card 080 booked nothing (a mailbox hold stops it before its Cloud PC step, for one), or the export
# cannot say. Both sentences speak of the amount on the row, not of the finding: card 080 can name the move in its text and book EUR 0
# (mailbox data not read), and a row can have no card of that finding at all (a mail-only account, an account without activity). An
# export without the column still shows the finding, by its tag and its text: the sentence says which column is missing, not that the
# export hides the finding.
$script:TlCloudPcE3BookedPattern = '(^|;)\s*(' + (($script:TL_BookedCapTags | ForEach-Object { [regex]::Escape($_) }) -join '|') + ')=(?!0+([.,]0+)?\s*(;|$))'
$script:TlCloudPcE3Facts = @{
    'CLOUD_PC_E3_NOT_BOOKED' = 'this export shows no amount booked under a Frontline Right-Sizing finding for this account, which holds a Windows 365 Cloud PC, so this view keeps the plan held'
    'CLOUD_PC_E3_UNKNOWN'    = 'this export has no column with the amount booked per finding, so this view cannot read what a Frontline Right-Sizing finding booked for this account, which holds a Windows 365 Cloud PC, and keeps the plan held'
}
# The one row from Microsoft 365 E5 that is left to the other checks: card 256 booked its Exchange Online plan on the row (an amount above
# zero under its tag) and the other licenses held supply all three prerequisites, the condition on which that card books beside a Cloud PC.
$script:TL_CloudPcStandAsideTags = @('EXO_ONLY_DOWNGRADE')
$script:TlCloudPcStandAsidePattern = '(^|;)\s*(' + (($script:TL_CloudPcStandAsideTags | ForEach-Object { [regex]::Escape($_) }) -join '|') + ')=(?!0+([.,]0+)?\s*(;|$))'

# D2 = suite consolidation/upgrade tags. A user carrying one of these is being consolidated UP or
# sideways by a package while the usage model may still identify a base DOWNGRADE. These tags are
# NEVER in a slice's RealizingTags, so none of them commits a base slice (never double-added). On a row the
# plan files under a card, such a slice is Committed only for the base move's own card: where the row is filed
# under it, or (register item 39) where it booked behind another card and none of these tags booked. A row
# without a filing card falls back to Test-SliceRealized's own rule (the move's tag and booked savings). The
# aggregate's ConsolidationLine counts rows via the IsD2Consolidation flag Build sets from this set.
# Defined here (Build consumes it); Get-TargetLicenseAggregate references this constant, never
# redeclares it.
$script:TL_D2Tags = @('SUITE_INVERSION','E5_CONSOLIDATION','BUNDLE','BUNDLE_OPPORTUNITY','BIZ_PREMIUM_INVERSION')

# OutputWriter writes these two SENTINELS into 'Assigned Licenses' -- they are not partnumbers and
# not licences, and the cell is never left blank for such a user. So Build's empty-assigned guard
# ("no licences at all -> out of the population") could not fire for them, and on the reference run
# 2,335 of 3,392 rows shipped as NotAssessed records asserting 'no base suite detected', which is a
# false reason for an account that holds nothing to detect a base in. SummaryEngine.psm1's licensedRows
# filters exactly this pair before counting licensed users; this mirrors that rule rather than
# inventing a second one. Compared TRIMMED, since the split preserves whitespace at the cell's ends.
$script:TL_UnlicensedSentinels = @('[UNLICENSED]','[NOT IN DIRECTORY]')

# Accuracy-fold item D3: tags whose package proposes something a base DOWNGRADE contradicts. Feeds
# the EXISTING Divergence/DivergenceNote fields -- no second mechanism, and no money effect (a
# divergence demotes Confidence to Review, it never moves a euro).
# SHARED_MBX_CANDIDATE RE-VERIFIED AT IMPLEMENT TIME, as the brief required rather than assumed:
# Get-UserPopulation's shared-mailbox exclusion covers SHARED_MAILBOX / SHARED_MAILBOX_HOLD /
# SHARED_MAILBOX_RETAIN / DISABLED_SHARED_MAILBOX and does NOT cover SHARED_MBX_CANDIDATE, so such a
# row reaches this engine Assessed -- and a package proposing to convert the mailbox (removing the
# licence outright) contradicts a base downgrade exactly the way a security-stack addition does.
# If Task 17's exclusion list ever grows to include it, this entry becomes dead rather than wrong.
$script:TL_ContradictionTags = @('SECURITY_GAP','SHARED_MBX_CANDIDATE')

# Section-3.4 locked copy (ASCII: '--' for dashes, 'EUR' currency word, no smart quotes).
# Defined ONCE here; Get-TargetLicenseAggregate (T2b) references this constant, never redeclares it.
# "in this view", not "on this tab": the right-sizing tab was folded into a card inside the plan
# view (and one paragraph in the docx), so the copy named a control that no longer exists on
# either surface. Surface-neutral wording is what keeps this single constant renderable verbatim
# by every consumer -- which is the whole reason it is a constant. Nothing else in it changed.
$script:TargetLicenseDisclaimer = 'Base-license view only. Figures in this view are the cost of each user''s primary base suite (or base Exchange), not the full license stack. Do not add these totals to the plan''s Optimization Potential -- that total already includes add-on reclaims, account removals, pool waste, and many of the same base moves under Committed. Committed = base moves this plan already packages; Additional = usage-based base candidates not yet in a package (review before acting).'

# Register item 71: what the row says of the Teams edition. Whole sentences, added to the Evidence as they are.
$script:TlTeamsStaysNote = 'Teams stays with the separate Teams license on this account, so this view considers the plan without Teams.'
$script:TlTeamsCallNote  = 'No Teams activity was recorded, but a telephone call was, so this view counts Teams as used.'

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

# What the hold / archive block says, one fact per block code: the same words M365-RemediationPlan.ps1's rsBlockCodeProse
# prints for the code. A hold is named only where the evidence confirms it (hold-wording follow-up, owner 2026-11-28).
$script:TlHoldBlockFacts = @{
    LITIGATION_HOLD     = 'a litigation hold is set on the mailbox'
    EDISCOVERY_HOLD     = 'an eDiscovery hold is set on the mailbox'
    RETENTION_HOLD      = 'a retention policy hold is set on the mailbox'
    HOLD_EXCLUSION_ONLY = 'the mailbox carries a policy exclusion marker, which does not show that anything is preserved'
    HOLD_UNESTABLISHED  = 'the mailbox carries a hold or retention marker that does not establish what is preserved'
    ARCHIVE_PRESENT     = 'an archive mailbox is present'
}

# 'Missing Data Sources' vocabulary (UserContext.psm1:284-305). AvailableData tokens
# ('ActivityData', 'M365AppUsageData', 'PstnData') are IN-PROCESS ONLY and NEVER appear on the CSV --
# never test for them here or in Get-UserPopulation (R3). Measured, not assumed: 'ActivityData'
# occurs on ZERO rows of all twelve reference runs in output/ (3,362 to 3,392 rows each), which is
# precisely why Task 17's insufficient-data gate was dead code while filtering on it.
# NOT EXHAUSTIVE, deliberately: the CSV also carries 'EntraCA' (UserContext.psm1:311) and
# 'ComplianceDLP' (stamped by the orchestrator, not by Build-UserContext). ArchiveSize is a
# collector evidence token, not a population or rung blocker. All three are LEGAL tokens; none
# gates any rung this module selects, so they are out of $script:TlRungSources AND out of
# $script:TlPopulationBlockers below -- an unmeasured CA/DLP leg is netted conservatively
# (spec 2.4 / C2) instead of dropping the user out of the assessed population. Task 17 consumes
# this constant as its drift-guard anchor, NOT as the complete set of legal tokens.
$script:TlMissingSourceVocabulary = @(
    'ActiveUserDetail','M365AppPlatform','EmailActivity','TeamsActivity','OneDriveActivity',
    'SharePointActivity','MailboxUsage','EmailAppUsage','OneDriveUsage','TeamsDeviceUsage',
    'EXOConfig','CloudLicensing','ArchiveSize'
)

# Task 17 / R3: the ONLY tokens that drop a row out of the assessed population. Both name a
# WHOLE-ROW usage report -- without them there is no usage signal to reason from at all, so no rung
# can be chosen. Every finer-grained source (MailboxUsage, EmailActivity, OneDriveActivity,
# SharePointActivity, EXOConfig) is RUNG-relevant rather than row-fatal and is deliberately absent
# here: Task 13b's A1 blocker already keeps such a user Assessed with the target held at current and
# the cause disclosed, so double-blocking them would hide a user this view can still answer for.
# Co-located with the vocabulary above on purpose, and pinned as a subset of it by the R3 drift
# guard -- a comment cannot stop the regression from returning, but that test can.
$script:TlPopulationBlockers = @('ActiveUserDetail', 'M365AppPlatform')

# A1 (widened past EXOConfig): the sources each candidate rung's SELECTION actually depends on.
# A missing source is never a measured clear -- the target keeps current and discloses (design 2.0:42).
$script:TlRungSources = @{
    'E5'               = @('ActiveUserDetail')
    'E3'               = @('ActiveUserDetail','M365AppPlatform')
    'BusinessPremium'  = @('ActiveUserDetail')
    'BusinessStandard' = @('ActiveUserDetail','M365AppPlatform')
    'E1'               = @('ActiveUserDetail','M365AppPlatform','MailboxUsage','EmailActivity')
    'BusinessBasic'    = @('ActiveUserDetail','M365AppPlatform','MailboxUsage','EmailActivity')
    'F3'               = @('ActiveUserDetail','M365AppPlatform','MailboxUsage','EmailActivity','OneDriveActivity','SharePointActivity')
    'F1'               = @('ActiveUserDetail','M365AppPlatform','MailboxUsage','EmailActivity','OneDriveActivity','SharePointActivity')
}

# B4: canonical partnumber representing each rung for the quota lookup. Quota is a property of the
# RUNG, not of the Teams spelling, so the canonical is sufficient -- and it keeps this task free of a
# forward dependency on Task 14's Resolve-TargetBaseSku.
$script:TlTierQuotaSku = @{
    'E5'='SPE_E5'; 'E3'='SPE_E3'; 'E1'='STANDARDPACK'
    'BusinessPremium'='SPB'; 'BusinessStandard'='O365_BUSINESS_PREMIUM'; 'BusinessBasic'='O365_BUSINESS_ESSENTIALS'
}
$script:TlTierPlanSku        = @{ 'F3'='SPE_F1'; 'F1'='M365_F1' }   # F rungs for the A3/A4 strip test
$script:TlKioskTiers         = @('F3','F1')
$script:TlKioskMailboxCapMB  = 2048            # 080 GUARD 4 kiosk cap -- hard, no buffer
$script:TlQuotaBuffer        = 0.9d     # repo convention (190's E3_TO_BP gate)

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

# Teams POSITION of a licence, read off the HELD spelling (partnumber first, SkuData friendly name
# as the fallback). Feeding it a canonical is a contract violation, not a nicety: alias resolution
# collapses every no-Teams spelling onto its with-Teams canonical, so a genuine no-Teams holder would
# come back 'WithTeams'. Load-bearing on caller-supplied input since the Teams-position R1 migration
# made Get-UsageBaseTier fall back to this function's answer for the current base whenever the row's
# Teams counters are unmeasured.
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
    # Deterministic winner: highest rank, then highest resolved price, then lexicographic held (stable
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

# Audit finding 32. The tags whose package takes a license other than the base away from the account.
$script:TL_LicenseRemovalTags = @('DUPLICATE', 'DUPLICATE_REVIEW', 'TEAMS_STANDALONE_SHELFWARE', 'TEAMS_PHONE_RIGHTSIZE', 'SUITE_INVERSION')
$script:TlTelephoneFact = 'the licenses held include Teams Phone, a calling plan or calling minutes beside Phone System, or Phone System with calls recorded or not ruled out, and the target is not shown to keep both Teams and Phone System'

# Register item 8. From a Frontline F3 plan, Microsoft 365 F1 is card 265's move. Why the view does not show it, by block code.
$script:TlF1BlockFacts = @{
    'F3_TO_F1_HELD'         = 'the finding that proposes Microsoft 365 F1 for this account is held for review, so F1 is not offered -- target base kept as current'
    'F3_TO_F1_NOT_PROPOSED' = 'the assessment books no move to Microsoft 365 F1 for this account, and this view does not carry everything that finding checks -- target base kept as current'
    'F3_TO_F1_UNKNOWN'      = 'this export does not show whether the assessment proposes Microsoft 365 F1 for this account -- target base kept as current'
}

# The block code of a row whose 'Litigation Hold' flag is set, from its 'Mailbox Hold Evidence' cell (Helpers
# Get-LoaHoldEvidenceLabel writes it). Exact strings only: a blank or unknown value, or an export without the column,
# is unestablished. The cell chooses the WORDS alone -- whether the row is blocked is the flag's question.
function Get-TlHoldBlockCode {
    param([string]$Evidence)
    if ($Evidence -ceq 'Policy exclusion only') { return 'HOLD_EXCLUSION_ONLY' }
    if ($Evidence -cmatch '^Confirmed: (.+)\z') {
        $kinds = @($Matches[1] -split ', ')
        $unknown = @($kinds | Where-Object { $_ -cnotin @('litigation hold', 'eDiscovery hold', 'retention policy hold') })
        if ($unknown.Count -eq 0) {
            if ($kinds -ccontains 'litigation hold') { return 'LITIGATION_HOLD' }
            if ($kinds -ccontains 'eDiscovery hold') { return 'EDISCOVERY_HOLD' }
            return 'RETENTION_HOLD'
        }
    }
    return 'HOLD_UNESTABLISHED'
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

# LOCALE-ROBUST MONEY reader -- KEEP IN SYNC with RemediationEngine.psm1's ConvertTo-RemDecimal
# (which is itself kept in sync with M365-Heatmap.ps1's Parse-Decimal). Get-TlNumber above is
# InvariantCulture-only, which is correct for the usage counters it was written for and WRONG for a
# money cell: the shared LicenseOptimization CSV carries European forms on real runs ('88,80',
# '1.234,56'), and the invariant parse rejects them and coalesces to 0. On the one money cell this
# module reads -- 'Estimated Annual Savings (EUR)', the booked-savings half of the realization test
# (spec 3.2 part 3) -- a silent 0 turns a genuinely Committed row into an Additional one, i.e. it
# quietly deletes sellable money from the view. European (a single comma is the decimal separator, optional dot thousands)
# first, then US/plain with commas stripped; leading minus preserved; never throws; empty -> 0.
function Get-TlMoney {
    param([string]$Value)
    $s = ("$Value" -replace "[$([char]0x20AC) ]", '').Trim()
    if (-not $s) { return [decimal]0 }
    $v = [decimal]0
    if ($s -match '^-?[\d.]+,\d+$') {
        $s2 = $s -replace '\.', '' -replace ',', '.'
        if ([decimal]::TryParse($s2, [System.Globalization.NumberStyles]::Any,
                [System.Globalization.CultureInfo]::InvariantCulture, [ref]$v)) { return $v }
    }
    $s = $s -replace ',', ''
    if ([decimal]::TryParse($s, [System.Globalization.NumberStyles]::Any,
            [System.Globalization.CultureInfo]::InvariantCulture, [ref]$v)) { return $v }
    return [decimal]0
}

# The ONE money formatter for customer-facing Evidence prose. InvariantCulture N2 so the rendered
# figure never follows the auditor's machine locale (the deliverables are written invariant
# everywhere else), and defined once because Build-TargetLicenseModel renders seven amounts across
# four branches -- seven inline [string]::Format copies is exactly how a stray locale-dependent one
# would get in unnoticed.
function Format-TlAmount {
    param([decimal]$Value)
    return [string]::Format([cultureinfo]::InvariantCulture, '{0:N2}', $Value)
}

# -- R1: measured-vs-unmeasured reader. Get-TlNumber COALESCES a blank cell to 0, which is right for
# Task 16's arithmetic and catastrophic for a tier gate: on the reference run 988 of 1,055 licensed
# rows carry a blank 'Mailbox Size (MB)' with the MailboxUsage token, and reading those as a measured
# zero routed 633 cap-surviving users to F1. Tier gates read THIS instead. Blank/unparseable ->
# $null (unmeasured); '0' -> a real measured zero.
function Get-TlMeasuredNumber {
    param([string]$Value)
    $v = ('' + $Value).Trim()
    if (-not $v) { return $null }
    $v = $v -replace '[^0-9,.\-]', ''
    if (-not $v) { return $null }
    $d = [decimal]0
    if ([decimal]::TryParse($v, [System.Globalization.NumberStyles]::Number,
            [System.Globalization.CultureInfo]::InvariantCulture, [ref]$d)) { return $d }
    return $null
}

# A total is a measured zero ONLY when every component was measured -- this is the CSV expression of
# 080:198's `$ctx.Email -and $ctx.OneDrive` presence guards.
function Get-TlMeasuredSum {
    param([object]$Row, [string[]]$Names)
    $sum = [decimal]0
    foreach ($n in $Names) {
        $v = Get-TlMeasuredNumber (Get-TlCell $Row $n)
        if ($null -eq $v) { return $null }
        $sum += $v
    }
    return $sum
}

# What each tag booked on this row, read off 'Savings Breakdown' (TAG=amount pairs, a year, invariant; OutputWriter writes one per booked
# card). $null = the export has no such column, and nothing is known.
function Get-TlBookedByTag {
    param([object]$UserRow)
    if (-not $UserRow.PSObject.Properties['Savings Breakdown']) { return $null }
    $booked = @{}
    foreach ($pair in ("$($UserRow.'Savings Breakdown')" -split ';')) {
        if ($pair -match '^\s*([^=\s]+)\s*=\s*([0-9]+(?:\.[0-9]+)?)\s*$') {
            $tag = $Matches[1]; $amount = [decimal]::Parse($Matches[2], [System.Globalization.CultureInfo]::InvariantCulture)
            $booked[$tag] = $(if ($booked.ContainsKey($tag)) { [decimal]$booked[$tag] } else { [decimal]0 }) + $amount
        }
    }
    return $booked
}

# Register item 22 (owner, 2027-01-01): the smaller plan a booked card names for this account, read off 'Booked Move Plans' (TAG=PARTNUMBER).
# $null, and the view answers on its own rules, where the export has no such column, no card that booked an amount names a plan, more than
# one does, the row lists the card as held, or the plan is not one this view places below the plan held.
function Get-TlBookedPlan {
    param([object]$UserRow, [string]$CurrentTier, $SkuData)
    $cell = Get-TlCell $UserRow 'Booked Move Plans'
    if ([string]::IsNullOrWhiteSpace($cell)) { return $null }
    $amounts = Get-TlBookedByTag -UserRow $UserRow
    if ($null -eq $amounts) { return $null }
    $held = @((Get-TlCell $UserRow 'Remediation Ineligible Tags') -split '\s*;\s*' | Where-Object { $_ })
    $plans = @(foreach ($pair in ($cell -split ';')) {
        $tag, $sku = @($pair -split '=', 2 | ForEach-Object { $_.Trim() })
        if ($tag -and $sku -and $held -notcontains $tag -and $amounts.ContainsKey($tag) -and $amounts[$tag] -gt 0) { @{ Tag = $tag; Sku = $sku } }
    })
    if ($plans.Count -ne 1) { return $null }
    $canonical = Resolve-SkuCanonical -Held $plans[0].Sku -SkuData $SkuData
    $tier = if ($script:TlCanonicalTier.ContainsKey($canonical)) { [string]$script:TlCanonicalTier[$canonical] } else { '' }
    if (-not $tier -or -not $script:TlTierRank.ContainsKey($CurrentTier) -or $script:TlTierRank[$tier] -ge $script:TlTierRank[$CurrentTier]) { return $null }
    return [pscustomobject]@{
        Tag = [string]$plans[0].Tag; Sku = [string]$plans[0].Sku; Canonical = $canonical; Tier = $tier
        NoTeams = [bool](Test-TlNoTeams -Held $plans[0].Sku -SkuData $SkuData); AnnualEUR = [decimal]$amounts[$plans[0].Tag]
    }
}

# The licenses beside the base that the row shows to stay with the plans asked for. None where a card on the row takes a license other than
# the base away, or where one of those plans is switched off: the row does not say which license either is about. None either on an export
# without one of the two columns that answer this: nothing is then shown to stay.
function Get-TlStayingLicense {
    param([object]$UserRow, [string]$CurrentBaseSku, [string[]]$Plans)
    if (-not $UserRow.PSObject.Properties['All Tags'] -or -not $UserRow.PSObject.Properties['Disabled Plans']) { return @() }
    $tags = @((Get-TlCell $UserRow 'All Tags') -split '\s*;\s*')
    if (@($tags | Where-Object { $script:TL_LicenseRemovalTags -contains $_ }).Count -gt 0) { return @() }
    $off = @((Get-TlCell $UserRow 'Disabled Plans') -split '\s*;\s*')
    if (@($off | Where-Object { $Plans -contains $_ }).Count -gt 0) { return @() }
    return @((Get-TlCell $UserRow 'Assigned Licenses') -split '\s*;\s*' | Where-Object { $_ -and $_ -ne $CurrentBaseSku })
}

# Sections 2.1 / 2.2 / 2.6 -- the usage-derived tier a user's measured behaviour supports, expressed
# in the SAME family as the licence they already hold. Three rules constrain the answer:
#   * family labelling -- a Business holder is answered on the Business ladder, an Enterprise holder
#     on the Enterprise one, so the caller never has to translate a rung across families;
#   * right-size-only -- the result is never at or above the current tier's rank. This view exists to
#     surface base-licence reductions, so heavier-than-current usage collapses back to current rather
#     than reading as an upsell the customer never asked to be sold;
#   * honesty guards -- the accuracy fold moved every one of these into Get-TargetLicenseBlockers
#     (hold/active archive, unmeasured source, target mailbox quota, Teams-dependent add-on, Cloud PC
#     prerequisite, Teams desktop client, Intune/P2 strip disclosure). A hard block floors the answer
#     at the current tier; a soft floor raises the candidate to the lowest rung that still works. The
#     facts travel with the answer in BlockCodes / BlockReason / FloorTier / Review.
# There is deliberately no Business-E5 rung: heavy usage on a Business holder caps at their current
# Business tier instead of crossing into Enterprise E5.
function Get-UsageBaseTier {
    # -IgnoreCopilot: the answer as if no recent Copilot use were recorded, to tell whether that use is what keeps the plan.
    param([object]$UserRow, [string]$CurrentTier, $SkuData, [string]$CurrentBaseSku = '', [switch]$IgnoreCopilot)

    $usesDesktop = Test-TlFlag (Get-TlCell $UserRow 'Uses Desktop Apps')
    $mailboxMB   = Get-TlMeasuredNumber (Get-TlCell $UserRow 'Mailbox Size (MB)')      # R1
    $emailTotal  = Get-TlMeasuredSum -Row $UserRow -Names @('Exchange: Sent','Exchange: Received')
    $emailRead   = Get-TlMeasuredNumber (Get-TlCell $UserRow 'Exchange: Read')
    $odTotal     = Get-TlMeasuredSum -Row $UserRow -Names @('OneDrive: Files','OneDrive: Synced','OneDrive: Shared')
    $spTotal     = Get-TlMeasuredSum -Row $UserRow -Names @('SharePoint: Files','SharePoint: Shared','SharePoint: Pages')
    # The Teams POSITION axis reads the measured sum too (R1). The brief scoped R1 to the tier gates
    # and left this axis on the coalescing reader; that leaves a row carrying NO Teams columns
    # reading as a measured zero -> 'NoTeams' -> a no-Teams target base, which strips a Teams
    # entitlement the audit never measured (the 090 / 081 failure class). Silence must never produce
    # NoTeams: when unmeasured, KEEP the position the user already holds, read off the current base's
    # own spelling. An unknown current base keeps Teams -- the conservative direction. A2's
    # entitlement floor still overrides this on top (ForceWithTeams, below).
    $teamsSum = Get-TlMeasuredSum -Row $UserRow -Names @('Teams: Team Chat','Teams: Private Chat',
                    'Teams: Calls','Teams: Meetings','Teams: Meetings Organized')

    $family = if ($CurrentTier -in @('BusinessPremium', 'BusinessStandard', 'BusinessBasic')) { 'Business' } else { 'Enterprise' }
    # Audit finding 31: Copilot use in Teams, or use that may have been there, says the same as no measurement: keep the position held.
    $copilot = ConvertFrom-LoaCopilotPlanEvidence -Text $(if ($IgnoreCopilot) { '' } else { Get-RowField $UserRow 'Copilot Plan Evidence' })
    $copilotTeams = $copilot.Apps -contains 'Teams' -or $copilot.Unreadable.Count -gt 0 -or $copilot.Unnamed -or ($copilot.AuditPrompt -and $copilot.Apps.Count -eq 0)
    # A recorded telephone call or conference dial-in is Teams in use, as cards 090 and 091 read it (owner, 2026-12-31): beside a measured
    # zero an account whose plan has Teams is not shown the edition without it. An account that already holds that edition keeps the
    # position where the first branch below decides (counts not measured, Copilot use in Teams), call or no call.
    # Compared with the exact text Get-LoaTelephoneActivityEvidence writes; anything else is no call.
    $callRecorded = (Get-RowField $UserRow 'Telephone Activity Evidence') -ceq 'Calls recorded'
    $teamsPos = if ($null -eq $teamsSum -or ($teamsSum -le 0 -and $copilotTeams)) {
        if (Test-TlNoTeams -Held $CurrentBaseSku -SkuData $SkuData) { 'NoTeams' } else { 'WithTeams' }
    } elseif ($teamsSum -gt 0 -or $callRecorded) { 'WithTeams' } else { 'NoTeams' }
    # Register item 71 (owner, 2027-01-01): an account on an edition without Teams keeps that edition where another license that stays
    # supplies Teams to a person (a Teams Rooms license does not), and the row says when a call alone is why Teams counts as used.
    $teamsNotes = @(if ($teamsPos -eq 'WithTeams' -and $null -ne $teamsSum -and $teamsSum -le 0 -and -not $copilotTeams) { $script:TlTeamsCallNote })
    if ($teamsPos -eq 'WithTeams' -and (Test-TlNoTeams -Held $CurrentBaseSku -SkuData $SkuData)) {
        $teamsOthers = @(Get-TlStayingLicense -UserRow $UserRow -CurrentBaseSku $CurrentBaseSku -Plans 'TEAMS1' | Where-Object { -not (Test-SkuIsTeamsRoomsLicense -Sku $_) })
        if ($teamsOthers.Count -gt 0 -and (Test-SkuListHasTeamsBase -SkuList $teamsOthers -SkuData $SkuData)) {
            $teamsPos = 'NoTeams'
            $teamsNotes += $script:TlTeamsStaysNote
        }
    }

    # B1 -- 080-FrontlinePipeline.ps1:198 parity. ALL FOUR conjuncts, every one measured: zero email
    # AND zero OneDrive AND zero SharePoint AND a measured mailbox under 5 MB. The pre-fold gate
    # (`-lt 50 -and $email -le 0`) was two conjuncts short and 10x looser -- that is what routed 633
    # cap-surviving users to F1 on the reference run while 080's own gate matched ~nobody.
    # A FIFTH conjunct since register item 8: a mail that was opened is use of the mailbox F1 does not have, as on cards 080, 081 and 265
    # ('Exchange: Sent' plus 'Received' does not include it). The count must be a measured zero: a blank cell is not one, which is stricter
    # than card 080 (it reads a blank as zero).
    $isF1 = ($null -ne $emailTotal -and $emailTotal -eq 0) -and
            ($null -ne $emailRead  -and $emailRead  -eq 0) -and
            ($null -ne $odTotal    -and $odTotal    -eq 0) -and
            ($null -ne $spTotal    -and $spTotal    -eq 0) -and
            ($null -ne $mailboxMB  -and $mailboxMB  -lt 5)

    if ($usesDesktop) {
        if ($CurrentTier -in @('E5', 'BusinessPremium')) {
            $tier = $CurrentTier   # ceiling: desktop alone never downsizes an E5/BP holder, and never upsells a Business holder to E5
        } else {
            $tier = if ($family -eq 'Business') { 'BusinessStandard' } else { 'E3' }
        }
    } elseif ($null -ne $mailboxMB -and $mailboxMB -ge 2048) {
        $tier = if ($family -eq 'Business') { 'BusinessBasic' } else { 'E1' }
    } elseif ($isF1) {
        $tier = 'F1'
    } else {
        $tier = 'F3'
    }
    # Register item 22 (owner, 2027-01-01): where a booked card names its plan, that plan is the candidate, whatever the usage alone points
    # to, and the Cloud PC rule and the Copilot lift below have nothing left to choose. The blockers are asked about that plan. The edition:
    # the one the card names, except that an account whose plan includes Teams can still be shown the separate step to the one without.
    $usageTier = $tier; $usageTeams = $teamsPos   # what the usage itself points to, or with Teams where an add-on needs it: the row says it beside the plan of the card
    $bookedPlan = Get-TlBookedPlan -UserRow $UserRow -CurrentTier $CurrentTier -SkuData $SkuData
    # Microsoft 365 F1 still needs a measured zero read count here (register item 8): card 080 reads a blank as zero, this view does not.
    if ($bookedPlan -and $bookedPlan.Tier -eq 'F1' -and ($null -eq $emailRead -or $emailRead -ne 0)) { $bookedPlan = $null }
    if ($bookedPlan) {
        $tier = $bookedPlan.Tier
        $bookedTeams = if ($bookedPlan.NoTeams) { 'NoTeams' } elseif (Test-TlNoTeams -Held $CurrentBaseSku -SkuData $SkuData) { 'WithTeams' } else { $teamsPos }
        # Where the card gives another edition, the reason for the edition shown falls away; the call as the reason for the usage answer stays.
        if ($bookedTeams -ne $teamsPos) { $teamsPos = $bookedTeams; $teamsNotes = @($teamsNotes | Where-Object { $_ -ceq $script:TlTeamsCallNote }) }
    }
    # Register item 9: an account with a Windows 365 Cloud PC whose prerequisites come with a suite is shown the plan card 080's Cloud PC
    # step names (its GUARD 3): Microsoft 365 E3 from a dearer suite, for Cloud PC Enterprise and Frontline alike. On Microsoft 365 E3 itself a Cloud PC
    # Enterprise keeps the plan; beside a Frontline Cloud PC only, Microsoft 365 F3 may still be shown (the floor in the blockers raises F1 to
    # F3), but not Office 365 E1, which has none of the prerequisites. This is the assessment's choice, not a licensing rule: F3 carries the
    # prerequisites too. On Microsoft 365 E3 the plan is NOT kept where the other licenses held supply all three prerequisites
    # (Get-CpcPrereqSurvivors over the held list, the question card 255 asks): card 255 may book Office 365 E1 on that row, and the view
    # is as it was before this rule.
    # Plans below Microsoft 365 E3 and the business plans keep the floor in Get-TargetLicenseBlockers. So does a suite that does not supply
    # the prerequisites itself (Office 365 E3 or E5): card 080 proposes Microsoft 365 E3 there as well, the view keeps its floor, and only
    # the captured amount is held to what the card booked (TL_BookedCapTags).
    # The lift comes BEFORE the blockers are asked, so an archive or the Azure Virtual Desktop question is judged for Microsoft 365 E3, the
    # plan that is shown. An account that keeps its plan is asked for the usage candidate, so every other reason is kept as well.
    # From Microsoft 365 E5 the move to E3 is shown only where the row says card 080 booked (TlCloudPcE3BookedPattern). An export without the
    # 'Booked Move Plans' column does not say which plan the card names: its archive rescue can book Office 365 E1 beside a second suite, and the view then still shows E3, the
    # dearer plan, and counts no more than the card booked. The card books nothing on a mailbox hold, for one, and the view does not offer a
    # plan the card withheld: the plan held is kept, with the reason the row gives (TlCloudPcE3Facts). An export without the
    # 'Savings Breakdown' column cannot say, and the plan is kept there too. The plan is kept beside other licenses that supply all three
    # prerequisites as well (a duplicate finding can remove one of them on the same row), unless card 256 booked on the row
    # (TlCloudPcStandAsidePattern): only then is the row left to the other checks.
    $cpcLifted = $false; $cpcKeepsPlan = $false; $cpcE3Code = ''
    $cpcHeldSkus = @((Get-TlCell $UserRow 'Assigned Licenses') -split '\s*;\s*' | Where-Object { $_ })
    if (-not $bookedPlan -and $family -eq 'Enterprise' -and $CurrentTier -in @('E5', 'E3') -and $script:TlTierRank[$tier] -lt $script:TlTierRank['E3'] -and
        @($cpcHeldSkus | Where-Object { Test-CpcRequiresSuitePrereq -Sku $_ }).Count -gt 0 -and
        (Test-SkuBundlesCpcPrereq -Sku $CurrentBaseSku -SkuData $SkuData)) {
        $cpcOthers = Get-CpcPrereqSurvivors -SkuList $cpcHeldSkus -RemovedSku $CurrentBaseSku -SkuData $SkuData
        $cpcKeptByOthers = $cpcOthers.Intune -and $cpcOthers.Entra -and $cpcOthers.Windows
        if ($CurrentTier -eq 'E5') {
            $cpcBreakdown = [string](Get-TlCell $UserRow 'Savings Breakdown')
            if ($cpcBreakdown -match $script:TlCloudPcE3BookedPattern) { $tier = 'E3'; $cpcLifted = $true }
            elseif (-not ($cpcKeptByOthers -and $cpcBreakdown -match $script:TlCloudPcStandAsidePattern)) {
                $cpcKeepsPlan = $true
                $cpcE3Code = if ($UserRow.PSObject.Properties['Savings Breakdown']) { 'CLOUD_PC_E3_NOT_BOOKED' } else { 'CLOUD_PC_E3_UNKNOWN' }
            }
        }
        else {
            $cpcFrontlineOnly = @($cpcHeldSkus | Where-Object { Test-CpcEnterpriseSku $_ }).Count -eq 0
            $cpcKeepsPlan = -not $cpcKeptByOthers -and -not ($cpcFrontlineOnly -and $tier -in $script:TlKioskTiers)
        }
    }
    # Audit finding 31: no move down to a Frontline plan fits recent Copilot use, so the next plan up is the candidate. Whether that one
    # fits is asked of the target itself (Build-TargetLicenseModel), as on the cards: 080 is held there, and 255 or 145 may still book.
    # An account that keeps its plan for the Cloud PC is not lifted: the blockers are asked for the usage candidate, with or without Copilot use.
    $copilotLift = $copilot.InUse -and $tier -in 'F1', 'F3' -and -not $cpcKeepsPlan -and -not $bookedPlan
    if ($copilotLift) { $tier = if ($family -eq 'Business') { 'BusinessBasic' } else { 'E1' } }

    # Accuracy-fold blockers -- MUST run BEFORE the right-size cap: a floor can RAISE a candidate,
    # and the cap below still has the final word (it can never let a floor push a target upward).
    $fl = Get-TargetLicenseBlockers -UserRow $UserRow -CandidateTier $tier -CurrentTier $CurrentTier `
              -Family $family -CurrentBaseSku $CurrentBaseSku -SkuData $SkuData -PlanBooked:($null -ne $bookedPlan)
    $flBlocked = [bool]$fl.Blocked; $flCodes = [string[]]@($fl.Codes); $flReason = [string]$fl.Reason
    $flFloor = [string]$fl.FloorTier; $flReview = [bool]$fl.Review
    if ($cpcLifted -or $cpcKeepsPlan) {
        # Register item 9: the Cloud PC decides the plan. Keeping the plan held is a block (never a validated plan); the move to E3 is a note.
        if ($cpcE3Code) { $flCodes = [string[]]@($flCodes + $cpcE3Code) } else { $flCodes = [string[]]@($flCodes + 'CLOUD_PC_PLAN') }
        $cpcFact = if ($cpcE3Code) { $script:TlCloudPcE3Facts[$cpcE3Code] } elseif ($cpcKeepsPlan) { $script:TlCloudPcKeptFact } else { $script:TlCloudPcLiftFact }
        $flReason = @($flReason, $cpcFact | Where-Object { $_ }) -join ' -- '
        $flReview = $true
        if ($cpcKeepsPlan) { $flBlocked = $true; $flFloor = $CurrentTier }
        elseif (-not $flBlocked) { $flFloor = 'E3' }
    }
    if ($flFloor) {
        $fRank = if ($script:TlTierRank.ContainsKey($flFloor)) { $script:TlTierRank[$flFloor] } else { 0 }
        $tRank = if ($script:TlTierRank.ContainsKey($tier)) { $script:TlTierRank[$tier] } else { 0 }
        if ($tRank -lt $fRank) { $tier = $flFloor }
    }
    # A2's entitlement floor overrides the usage-derived position. Whether it BOUND -- i.e. actually
    # lifted a no-Teams answer -- is a different fact from whether it fired, and it is the one Build
    # needs: ForceWithTeams is engaged on EVERY holder of a Teams-dependent add-on, including one whose
    # own Teams usage already put them at with-Teams, where the force changed nothing and the resulting
    # stay is genuine. Reporting that user as held by a licensing dependency would assert "usage
    # supports less" about someone whose usage supports exactly what they hold.
    $forceBound = ($fl.ForceWithTeams -and $teamsPos -eq 'NoTeams')
    if ($fl.ForceWithTeams) { $teamsPos = 'WithTeams'; $usageTeams = 'WithTeams' }

    # Right-size-only: never target a tier at or above the current tier's rank.
    $curRank = if ($script:TlTierRank.ContainsKey($CurrentTier)) { $script:TlTierRank[$CurrentTier] } else { 0 }
    $tgtRank = if ($script:TlTierRank.ContainsKey($tier)) { $script:TlTierRank[$tier] } else { 0 }
    if ($tgtRank -ge $curRank) { $tier = $CurrentTier }

    # The plan after a Frontline plan is no smaller than the one held, or lacks what a Cloud PC needs (the F3 floor above says nothing of
    # E1): nothing is left to propose. Where card 080 moves a Cloud PC user from E5 to E3 the candidate is E3 before this lift is asked
    # (register item 9), so that move is shown and the Copilot gate is asked for E3 itself.
    $copilotStay = $copilotLift -and ($tier -eq $CurrentTier -or @($fl.Codes) -contains 'VDI_OR_CLOUD_PC')

    return [pscustomobject]@{
        Tier = $tier; Teams = $teamsPos; CopilotStay = [bool]$copilotStay
        Blocked = $flBlocked; BlockCodes = $flCodes; BlockReason = $flReason
        FloorTier = $flFloor; Review = $flReview
        ForceWithTeamsBound = [bool]$forceBound
        BookedPlan = $bookedPlan; UsageTier = $usageTier; UsageTeams = $usageTeams; TeamsNotes = [string[]]@($teamsNotes)
        CloudPcLifted = [bool]$cpcLifted   # Microsoft 365 E3 is shown because card 080 booked beside the Cloud PC, not because the usage shows it
    }
}

function Test-CoHeldProvider {
    # Does any HELD sku other than the current base independently provide the capability plan?
    # Standalone plan (canonical == plan), a spelling whose coverage alias is the plan, or a surviving
    # suite whose SuiteIncludes carries it -- or carries a token whose coverage alias is it.
    # Defined HERE (Task 13b) and REUSED by Task 18 -- single source of truth, do not redeclare.
    #
    # The coverage alias (M365SkuData.json skuCoverageAliases, one hop, as 070's pass 1 reads it) is
    # what says the Purview Suite (FLW), the Purview Suite for Business and F5 Compliance provide
    # what the Purview Suite (INFORMATION_PROTECTION_COMPLIANCE) provides: since 2026-10-13 their rows
    # no longer carry the suite's part number (none of them includes the sellable suite, and the
    # token made 070 book the suite as included in them), and F5 Security + Compliance's row names
    # F5 Compliance, the product it includes. Without the alias read, the DLP disclosure would say
    # the target strips E5-tier DLP beside a held licence that provides it. The other plans this
    # helper is asked about (INTUNE_A, AAD_PREMIUM, AAD_PREMIUM_P2, ATP_ENTERPRISE) are the target of
    # no coverage alias, so they read exactly as before.
    #
    # A Teams Rooms licence is NEVER the co-held provider (owner ruling 2026-11-21, rooms follow-up 2).
    # It is a DEVICE licence: the rows of Teams Rooms Pro and Premium name Entra ID P1, Intune and Teams
    # Phone, and a person who keeps such a licence beside the base being replaced does not thereby keep
    # those plans. Every caller asks about a person: Build-TargetLicenseModel reaches these readers only
    # for a row Get-UserPopulation left Assessed, and that function leaves disabled, shared-mailbox and
    # room or equipment rows out. The licence is skipped before anything about it is read, through
    # Helpers' one set of the twelve part numbers (Test-SkuIsTeamsRoomsLicense), so a user licence held
    # beside it (EMS, a standalone Entra ID P1) still counts.
    param([string[]]$HeldOthers, [string]$Plan, $SkuData)
    $si = if ($SkuData -and $SkuData.ContainsKey('SuiteIncludes')) { $SkuData.SuiteIncludes } else { @{} }
    $cov = if ($SkuData -and $SkuData.ContainsKey('SkuCoverageAliases') -and $null -ne $SkuData.SkuCoverageAliases) { $SkuData.SkuCoverageAliases } else { @{} }
    $coverageOf = { param([string]$Token) if ($cov.ContainsKey($Token)) { [string]$cov[$Token] } else { $null } }
    foreach ($h in $HeldOthers) {
        if ([string]::IsNullOrWhiteSpace($h)) { continue }
        if (Test-SkuIsTeamsRoomsLicense -Sku $h) { continue }
        $canon = Resolve-SkuCanonical -Held $h -SkuData $SkuData
        if ($canon -eq $Plan -or $h -eq $Plan) { return $true }
        if ((& $coverageOf $h) -eq $Plan -or (& $coverageOf $canon) -eq $Plan) { return $true }
        if ($si.ContainsKey($canon)) {
            foreach ($tok in @($si[$canon])) {
                if ($tok -eq $Plan -or (& $coverageOf $tok) -eq $Plan) { return $true }
            }
        }
    }
    return $false
}

function Get-TargetLicenseBlockers {
    # Safety floors for a PROPOSED downgrade. Every branch is a refusal to advise: it books no money,
    # emits no tag, and reuses an existing repo primitive. Returns the most restrictive floor plus
    # ALL firing codes (E2 -- a single BlockReason string used to lose every reason but the last).
    param(
        [object]$UserRow,
        [string]$CandidateTier,
        [string]$CurrentTier,
        [string]$Family,
        # CONTRACT: the HELD spelling (e.g. 'Office_365_E3_(no_Teams)'), never the canonical it
        # alias-resolves to -- A3/A4 resolve the canonical themselves, and the Teams keep-current read
        # in Get-UsageBaseTier can only see a no-Teams position on the held row.
        # LOAD-BEARING in three places, and its default of '' is silent in all three: A2 passes it as
        # -ReplacedSku (the add-on floor cannot tell which base is being replaced); Get-UsageBaseTier
        # reads it for the unmeasured-Teams keep-current position; and A3/A4 derive $curCanon from it,
        # so an empty value makes "the current base provides X" unprovable and drops the disclosure
        # entirely. Omitting it therefore does not fail loudly -- it quietly disables disclosures,
        # which is the NON-conservative direction. Callers must always supply it. Pinned by the
        # '-CurrentBaseSku is load-bearing' test.
        [string]$CurrentBaseSku = '',
        $SkuData,
        # A booked card names the candidate (register item 22), and the view follows it: the archive, the Cloud PC and the shared computer
        # activation do not withhold that plan. Cards 050 and 080 ask the first two themselves. Card 081 asks the archive; the plans it
        # replaces carry none of the Cloud PC prerequisites. No card that names a plan asks the third (owner, 2027-01-01: follow the card;
        # a known limit of finding 36). Every other question is asked as before.
        [switch]$PlanBooked
    )
    $codes  = [System.Collections.Generic.List[string]]::new()
    $notes  = [System.Collections.Generic.List[string]]::new()
    $floors = [System.Collections.Generic.List[string]]::new()
    $blocked = $false; $review = $false; $forceWithTeams = $false

    $held = @((Get-TlCell $UserRow 'Assigned Licenses') -split '\s*;\s*' | Where-Object { $_ })

    # -- A2: Teams-dependent add-on ENTITLEMENT floor (not a call-usage axis: recorded calls are read
    # in Get-UsageBaseTier, and entitlement alone is sufficient by this rule). Reuses the shipped,
    # prefix-complete Get-TeamsDependentAddonNote, which already excludes PHONESYSTEM_VIRTUALUSER and
    # already suppresses itself when another held SKU still provides TEAMS1.
    # DELIBERATELY ABOVE the rank early return below. The fold rule is unconditional -- "held
    # Teams-dependent add-on -> never target a no-Teams base" -- and the Teams position is a SEPARATE
    # axis from the ladder rank. Below the return, a SAME-TIER Teams move (an E3 + MCOEV desktop user
    # with measured-zero Teams counters, retargeted at the no-Teams E3 twin for a real booked delta)
    # escaped this floor entirely, stripping the very entitlement the note below says is not offered.
    if ($held.Count -gt 0) {
        $tdNote = Get-TeamsDependentAddonNote -SkuList ([string[]]$held) -SkuData $SkuData -ReplacedSku $CurrentBaseSku
        if ($tdNote) {
            $forceWithTeams = $true; $review = $true
            [void]$codes.Add('TEAMS_ADDON_DEPENDENCY')
            [void]$notes.Add('a standalone Teams-dependent add-on is held, so a no-Teams target base is not offered')
        }
    }

    $curRank  = if ($script:TlTierRank.ContainsKey($CurrentTier))   { $script:TlTierRank[$CurrentTier] }   else { 0 }
    $candRank = if ($script:TlTierRank.ContainsKey($CandidateTier)) { $script:TlTierRank[$CandidateTier] } else { 0 }
    if ($candRank -ge $curRank) {
        # No LADDER downgrade proposed -- nothing to refuse on the tier axis, so Blocked stays false
        # and no floor is emitted. A2 above still travels out: the Teams axis moves independently of
        # the rank, which is why this return forwards the accumulated codes/reason rather than empty
        # ones. Everything BELOW this point reasons about a rung move and is correctly skipped.
        return [pscustomobject]@{
            Blocked = $false; Codes = [string[]]@($codes.ToArray()); Reason = ($notes -join ' -- ')
            FloorTier = ''; Review = [bool]$review; ForceWithTeams = [bool]$forceWithTeams
        }
    }

    $missing = @((Get-TlCell $UserRow 'Missing Data Sources').Trim() -split '\s*;\s*' | Where-Object { $_ })

    # -- Hold marker / active archive (spec 2.6). Moved here from Get-UsageBaseTier so every blocker emits a code:
    # one hold code, chosen by the evidence cell, and / or ARCHIVE_PRESENT, in one note that states the same facts.
    # The Archive Status test is ANCHORED: an unanchored '(?i)active' substring match also matches
    # 'Inactive' / 'NotActive', which would block a downgrade on the exact opposite fact.
    $hold = Test-TlFlag (Get-TlCell $UserRow 'Litigation Hold')
    $archive = (Test-TlFlag (Get-TlCell $UserRow 'Has Archive Mailbox')) -or
               ((Get-TlCell $UserRow 'Archive Status') -match '(?i)^\s*active\s*$')
    # Audit finding 11: for an Office 365 E1 or Business Basic base a measured archive size (0 MB included) or an auto-expanding archive
    # withholds a Frontline plan too, also where card 081 is silent. Other bases keep the two fields above.
    if (-not $archive -and $CurrentTier -in @('E1', 'BusinessBasic') -and ($script:TlKioskTiers -contains $CandidateTier)) {
        $archive = (Get-TlCell $UserRow 'Archive Size (MB)').Trim() -ne '' -or (Test-TlFlag (Get-TlCell $UserRow 'Auto-Expanding Archive'))
    }
    if ($PlanBooked) { $archive = $false }
    if (($hold -or $archive) -and ($script:TlHoldBlockedTiers -contains $CandidateTier)) {
        $blocked = $true
        $holdCodes = @(
            if ($hold) { Get-TlHoldBlockCode (Get-TlCell $UserRow 'Mailbox Hold Evidence') }
            if ($archive) { 'ARCHIVE_PRESENT' }
        )
        foreach ($code in $holdCodes) { [void]$codes.Add($code) }
        $facts = @($holdCodes | ForEach-Object { $script:TlHoldBlockFacts[$_] }) -join '; '
        [void]$notes.Add("$facts -- sub-E3 downgrade blocked, keep current and review")
    }

    # -- A1: never certify a rung-relevant signal whose source was not measured this run.
    $needed = if ($script:TlRungSources.ContainsKey($CandidateTier)) { @($script:TlRungSources[$CandidateTier]) } else { @('ActiveUserDetail') }
    if ($script:TlHoldBlockedTiers -contains $CandidateTier) { $needed = @($needed) + 'EXOConfig' }
    # Audit finding 11: the row marks ArchiveSize as missing where the run did not establish that there is no archive, a cross-premises archive of
    # unread size included. That withholds a Frontline plan for an Office 365 E1 or Business Basic base, unless card 081 booked the move: it has
    # then answered the question (an account without an Exchange Online mailbox always carries the mark).
    if ($CurrentTier -in @('E1', 'BusinessBasic') -and ($script:TlKioskTiers -contains $CandidateTier) -and
        (Get-TlCell $UserRow 'Savings Breakdown') -notmatch '(^|;)\s*FRONTLINE_DOWNGRADE=') { $needed = @($needed) + 'ArchiveSize' }
    $unmeasured = @($needed | Where-Object { $missing -contains $_ })
    if ($unmeasured.Count -gt 0) {
        $blocked = $true
        [void]$codes.Add('UNMEASURED_SOURCE')
        [void]$notes.Add("usage data this target depends on was not measured this run ($($unmeasured -join ', ')) -- target base kept as current")
    }

    # -- B4: the target rung must be able to hold the mailbox. The E1 / Business Basic rung had NO
    # upper bound at all, so a 300 GB mailbox could land on 50 GB E1. Quota via the exported
    # Get-MailboxQuotaGB on the rung's canonical partnumber -- never a hardcoded 50/100.
    # Register item 37: not asked where both rungs carry Exchange Online (Plan 2), as Microsoft 365 E5 and E3 do. The mailbox plan does not
    # change, and Get-MailboxQuotaGB answers 50 GB for an enterprise suite that has 100 GB.
    $mbx = Get-TlMeasuredNumber (Get-TlCell $UserRow 'Mailbox Size (MB)')
    $planRows = if ($SkuData -and $SkuData.ContainsKey('SuiteIncludes')) { $SkuData.SuiteIncludes } else { $null }
    $samePlan = @($CurrentTier, $CandidateTier | Where-Object {
        $planRows -and $script:TlTierQuotaSku.ContainsKey("$_") -and @($planRows[$script:TlTierQuotaSku["$_"]]) -contains 'EXCHANGEENTERPRISE'
    }).Count -eq 2
    if ($null -ne $mbx -and -not $samePlan) {
        $capMB = $null
        if ($script:TlKioskTiers -contains $CandidateTier) {
            $capMB = [decimal]$script:TlKioskMailboxCapMB
        } elseif ($script:TlTierQuotaSku.ContainsKey($CandidateTier)) {
            $quotaGB = Get-MailboxQuotaGB -SkuData $SkuData -Skus @($script:TlTierQuotaSku[$CandidateTier])
            $capMB = ([decimal]$quotaGB) * 1024 * $script:TlQuotaBuffer
        }
        if ($null -ne $capMB -and $mbx -gt $capMB) {
            $blocked = $true
            [void]$codes.Add('MAILBOX_QUOTA')
            [void]$notes.Add('the mailbox is larger than the identified target rung can hold -- target base kept as current')
        }
    }

    # -- A5: Windows 365 prerequisite FLOOR (never keep-current -- 080 GUARD 3's shipped
    # E5 -> E3 saving must survive). Intune + Entra ID P1 + Windows Enterprise (150:42-57): M365 F3
    # (SPE_F1) carries all three (150:57, 080:180) and SPB does on the Business ladder; E1 /
    # Business Basic / Business Standard / F1 do not.
    #
    # FU-18: the trigger is Test-CpcRequiresSuitePrereq, not the EDITION predicate
    # Test-CpcEnterpriseSku this floor used to call. The question a floor asks is "does the seat
    # hold a Cloud PC whose licensing prerequisites a lower rung would strip", and Windows 365
    # Frontline / Shared Use (Windows 365 Flex since May 2026) answers yes on Learn's own Flex
    # licensing page -- the same three licences, unchanged. Windows 365 BUSINESS stays out: it
    # has no licensing prerequisites at all, so flooring for it would push a seat off the rung
    # its usage supports. Widening a FLOOR's trigger set is conservative BY CONTRACT (floors
    # only ever RAISE), which is why this is safe to do here and not a money change.
    # Shared Helpers predicate, never a re-inlined pattern -- lockstep-guarded across six sites.
    if (@($held | Where-Object { Test-CpcRequiresSuitePrereq -Sku $_ }).Count -gt 0) {
        if (-not $PlanBooked) { [void]$floors.Add($(if ($Family -eq 'Business') { 'BusinessPremium' } else { 'F3' })) }
        $review = $true
        [void]$codes.Add('VDI_OR_CLOUD_PC')
        # FU-18: "Enterprise" dropped from the wording now that Frontline / Shared Use raises the
        # same floor -- naming an edition the seat does not hold would be a licensing claim the
        # customer's own portal contradicts (the PR #189 naming rule). Reads correctly for both.
        [void]$notes.Add('a Windows 365 Cloud PC license is held, which requires Intune, Entra ID P1 and Windows Enterprise -- the lowest rungs carry none of them')
    }

    # -- Audit finding 17: Microsoft 365 F3 gives access rights to Windows Enterprise on Azure Virtual Desktop, F1 does not, and the audit has
    # no record of that use. Where card 265 booked the move and named the license to keep, the question is answered. Otherwise F1 is withheld unless another held license
    # keeps the rights, and also where the card asks the question itself or any other card books: the row does not say which license that card
    # takes. The row names the switched-off plans without their license, so a Windows plan switched off anywhere counts against every license.
    # An export without that column verifies nothing; an empty cell is a measured "nothing off" (the inventory builds it with the license list).
    # An export without the 'Savings Breakdown' column cannot show that no other card books, so the question stays open there too (register item 8).
    $breakdown = Get-TlCell $UserRow 'Savings Breakdown'
    # The same question for every base that carries the rights and every lower rung that does not (Microsoft 365 E3, E5 or Business Premium to
    # Office 365 E1, Business Standard or Basic, a Frontline F1 or an Exchange plan alone): the cards ask it in Helpers' Set-LoaAvdRightsHold,
    # and a booked card has answered it only where its text says that a license which stays keeps the rights of this very base.
    $avdCandidateSku = if ($script:TlTierQuotaSku.ContainsKey($CandidateTier)) { $script:TlTierQuotaSku[$CandidateTier] }
                       elseif ($script:TlTierPlanSku.ContainsKey($CandidateTier)) { $script:TlTierPlanSku[$CandidateTier] } else { '' }
    $avdIsF3 = (Resolve-SkuCanonicalBase -Sku $CurrentBaseSku -SkuData $SkuData) -eq 'SPE_F1'
    $avdAnswered = $breakdown -match ('(^|;)\s*(' + ((@('F3_TO_F1') + @(Get-LoaAvdMoveCardTags) | ForEach-Object { [regex]::Escape($_) }) -join '|') + ')=(?!0+([.,]0+)?\s*(;|$))') -and
        (Get-TlCell $UserRow 'Assessment').Contains((Get-LoaAvdKeptClause -Sku $CurrentBaseSku))
    # The tenant answers first, as on the cards: where the run found Azure Virtual Desktop not set up, or no sign-in to it by an account
    # without a Cloud PC, the question is not asked. Card 265 does not ask the tenant, so neither does the step from Microsoft 365 F3.
    $avdTenantClear = -not $avdIsF3 -and (ConvertFrom-LoaAvdEvidenceLabel -Text (Get-TlCell $UserRow 'Azure Virtual Desktop Evidence')) -in @('NotSetUp', 'NoUse')
    if ($CandidateTier -and $CandidateTier -ne $CurrentTier -and -not $avdAnswered -and -not $avdTenantClear -and (Test-LoaSkuCarriesAvdRight -Sku $CurrentBaseSku -SkuData $SkuData) -and
        -not (Test-LoaSkuCarriesAvdRight -Sku $avdCandidateSku -SkuData $SkuData)) {
        $avdTenant = @{ SkuData = $SkuData }
        if ($UserRow.PSObject.Properties['Disabled Plans']) {
            $offPlans = @("$($UserRow.'Disabled Plans')" -split '\s*;\s*' | Where-Object { $_ })
            $offByLicense = @{}; foreach ($license in $held) { $offByLicense[$license] = $offPlans }
            $avdTenant.UserLicenseOffTokensMap = @{ row = $offByLicense }
        }
        $avdKeeper = Get-LoaAvdSurvivor -Ctx @{ UPN = 'row'; SkuList = [string[]]$held } -Tenant $avdTenant -PriorResults @{} -RemovedSku $CurrentBaseSku
        if (-not $avdKeeper -or -not [string]::IsNullOrWhiteSpace($breakdown) -or -not $UserRow.PSObject.Properties['Savings Breakdown'] -or
            (Get-TlCell $UserRow 'Assessment') -match 'The audit cannot see Azure Virtual Desktop use') {
            $blocked = $true
            [void]$codes.Add('AVD_RIGHTS')
            [void]$notes.Add($(if ($avdIsF3) { 'Microsoft 365 F1 does not include the Azure Virtual Desktop access rights of Microsoft 365 F3, and this view cannot confirm that another license keeps them -- target base kept as current' }
                else { 'the current base includes Azure Virtual Desktop access rights that the lower plan does not, and this view cannot confirm that another license keeps them -- target base kept as current' }))
        }
    }

    # -- Audit finding 11: card 081 holds the move to a Frontline plan for this account (an archive, an archive state the run could not read, or
    # IMAP use) and the row says no package may act on it, so this view does not offer the same move. Only that card's hold is read here.
    # Recent Copilot use holds the card as well, and Build-TargetLicenseModel withholds a Frontline plan over it with its own reason (finding 31).
    $ineligible = @((Get-TlCell $UserRow 'Remediation Ineligible Tags') -split '\s*;\s*')
    $copilotHolds = (ConvertFrom-LoaCopilotPlanEvidence -Text (Get-TlCell $UserRow 'Copilot Plan Evidence')).InUse
    if (($script:TlKioskTiers -contains $CandidateTier) -and ($ineligible -contains 'FRONTLINE_DOWNGRADE') -and -not $copilotHolds) {
        $blocked = $true
        [void]$codes.Add('FRONTLINE_HELD')
        [void]$notes.Add('the Frontline finding for this account is held for review, so a Frontline plan is not offered -- target base kept as current')
    }

    # -- Register item 8: from a Frontline F3 plan, Microsoft 365 F1 is card 265's move, and that card checks what this row does not carry
    # (forwarding, mail protocols, a service-style name, stored mail). So F1 is shown only where the card booked the move on this row.
    # Otherwise the plan held stays, with the reason the row gives: the card is held for review; the assessment does not propose the move; or
    # the export has no 'Savings Breakdown' column and cannot say. A listed hold outranks an amount. Recent Copilot use holds the card as well:
    # that hold stands aside here and gives its own reason, as for the Frontline hold above. The other two reasons do not come from it and stay.
    if ($CurrentTier -eq 'F3' -and $CandidateTier -eq 'F1') {
        $f1Booked = $breakdown -match '(^|;)\s*F3_TO_F1=(?!0+([.,]0+)?\s*(;|$))'
        $f1Held = $ineligible -contains 'F3_TO_F1'
        $f1Code = if ($f1Held -and $copilotHolds) { '' }
                  elseif ($f1Held) { 'F3_TO_F1_HELD' }
                  elseif (-not $UserRow.PSObject.Properties['Savings Breakdown']) { 'F3_TO_F1_UNKNOWN' }
                  elseif (-not $f1Booked) { 'F3_TO_F1_NOT_PROPOSED' }
                  else { '' }
        if ($f1Code) {
            $blocked = $true
            [void]$codes.Add($f1Code)
            [void]$notes.Add($script:TlF1BlockFacts[$f1Code])
        }
    }

    # -- Audit finding 36: card 260 holds the move off Business Premium for this account because no lower business plan has shared computer
    # activation (Set-LoaSharedActivationHold writes the sentence, which this reads), so this view does not offer that move either.
    # Register item 34 (owner, 2027-01-01): where the export has the reading itself, it is asked for every account on Business Premium, also
    # where no card speaks. 'Used' and 'Unreadable' keep the plan unless another license that stays keeps the right. A reading that was not
    # measured withholds nothing and is said. An export without the column has the card's sentence alone.
    $sharedAsked = $false
    if ($CurrentTier -eq 'BusinessPremium' -and $UserRow.PSObject.Properties['Shared Computer Activation Evidence']) {
        $sharedKeepers = @(Get-TlStayingLicense -UserRow $UserRow -CurrentBaseSku $CurrentBaseSku -Plans 'OFFICESUBSCRIPTION', 'OFFICE_BUSINESS', 'O365_BUSINESS' |
            Where-Object { Test-LoaSkuCarriesSharedActivation -Sku $_ -SkuData $SkuData })
        $sharedCell = (Get-TlCell $UserRow 'Shared Computer Activation Evidence').Trim()
        $sharedAsked = $sharedKeepers.Count -eq 0 -and $sharedCell -in 'Used', 'Unreadable'
        if (-not $PlanBooked -and $sharedKeepers.Count -eq 0 -and $sharedCell -notin 'Used', 'Unreadable', 'Not used') {
            $review = $true
            [void]$notes.Add('whether this account uses shared computer activation could not be checked, and no lower business plan includes it')
        }
    }
    if (-not $PlanBooked -and ($sharedAsked -or (Get-TlCell $UserRow 'Assessment') -match 'Business Premium[^.;]* includes shared computer activation;')) {
        $blocked = $true
        [void]$codes.Add('SHARED_ACTIVATION')
        [void]$notes.Add('Business Premium includes shared computer activation, which this account may use and no lower business plan includes -- target base kept as current')
    }

    # -- A6 (evidence half ONLY; the "floor at E1" rule is rejected -- F1 and F3 both include the
    # Teams desktop client). 'Uses Desktop Apps' covers the five OFFICE apps only, so a frontline
    # target must never be described as web-only/mobile-only while the Teams device report shows a
    # desktop client. An EMPTY 'Teams Platforms' is unmeasured -- assert nothing.
    $teamsPlat = Get-TlCell $UserRow 'Teams Platforms'
    if ($teamsPlat -and ($teamsPlat -match '(?i)windows|mac|linux') -and ($CandidateTier -in $script:TlKioskTiers)) {
        $review = $true
        [void]$codes.Add('TEAMS_DESKTOP_CLIENT')
        [void]$notes.Add('the Teams desktop client is in use, so this is not a web-only or mobile-only profile -- review before acting')
    }

    # -- A3 / A4: DISCLOSURE ONLY (money legs deferred to v1.1). Same three-conjunct shape as spec
    # 2.4: current provides X AND target strips X AND no surviving co-held provider. Delta unchanged,
    # EUR 0 booked, Confidence -> Review.
    $si = if ($SkuData -and $SkuData.ContainsKey('SuiteIncludes')) { $SkuData.SuiteIncludes } else { @{} }
    $curCanon = if ($CurrentBaseSku) { Resolve-SkuCanonical -Held $CurrentBaseSku -SkuData $SkuData } else { '' }
    $tgtCanon = if ($script:TlTierQuotaSku.ContainsKey($CandidateTier)) { $script:TlTierQuotaSku[$CandidateTier] }
                elseif ($script:TlTierPlanSku.ContainsKey($CandidateTier)) { $script:TlTierPlanSku[$CandidateTier] } else { '' }
    $others = @($held | Where-Object { $_ -ne $CurrentBaseSku })
    $riskConfirmed = [bool]((Get-TlCell $UserRow 'Risk-based CA Policies').Trim())
    $riskScope = if ($riskConfirmed) { 'risk-based Conditional Access is in scope' }
                 else { 'the risk-based Conditional Access scope of this account could not be confirmed this run' }
    $disclosures = @(
        @{ Plan='INTUNE_A'; Code='INTUNE_ENTITLEMENT'; Gate=$true
           Note='the identified target does not carry the Intune device management the current base provides -- enrollment coverage is not priced into this view' }
        @{ Plan='AAD_PREMIUM_P2'; Code='RISK_CA_P2'
           Gate=$riskConfirmed -or 'EntraRiskCARoles' -in $missing -or 'EntraCARisk' -in $missing
           Note="$riskScope and the identified target does not carry Entra ID P2 -- P2 coverage is not priced into this view" }
    )
    foreach ($d in $disclosures) {
        if (-not $d.Gate) { continue }
        $provides = ($si.ContainsKey($curCanon) -and (@($si[$curCanon]) -contains $d.Plan))
        $strips   = -not ($si.ContainsKey($tgtCanon) -and (@($si[$tgtCanon]) -contains $d.Plan))
        if ($provides -and $strips -and (-not (Test-CoHeldProvider -HeldOthers $others -Plan $d.Plan -SkuData $SkuData))) {
            $review = $true
            [void]$codes.Add([string]$d.Code)
            [void]$notes.Add([string]$d.Note)
        }
    }

    # A hard block is a floor at the current tier. The most RESTRICTIVE (highest-rank) floor wins.
    if ($blocked) { [void]$floors.Add($CurrentTier) }
    $floor = ''; $floorRank = -1
    foreach ($f in $floors) {
        $r = if ($script:TlTierRank.ContainsKey($f)) { $script:TlTierRank[$f] } else { 0 }
        if ($r -gt $floorRank) { $floorRank = $r; $floor = $f }
    }
    return [pscustomobject]@{
        Blocked        = [bool]$blocked
        Codes          = [string[]]@($codes.ToArray())
        Reason         = ($notes -join ' -- ')
        FloorTier      = $floor
        Review         = [bool]($review -or $blocked)
        ForceWithTeams = [bool]$forceWithTeams
    }
}

# Sections 2.2 / 2.2.3 / 2.3 -- turns the abstract rung Get-UsageBaseTier picked (tier x Teams
# position) into ONE concrete partnumber the customer can actually be quoted, then prices it.
# Three axes decide the spelling:
#   * FAMILY comes in already decided (Get-UsageBaseTier answers a Business holder on the Business
#     ladder), so it never has to be re-derived here;
#   * LINEAGE (M365 vs O365) is carried forward from the licence the user holds today -- an
#     Office 365 E3 holder right-sizing to E1 stays on the O365 row rather than being silently
#     moved onto a Microsoft 365 bundle that adds Intune/Entra they never bought;
#   * TEAMS position picks the no-Teams twin, and every no-Teams spelling emitted below is the
#     canonical priced one section 2.2.3 settled on for that rung -- e.g. O365_w/o_Teams_Bundle_E3
#     (19.79). The test suite pins each emitted spelling to its OWN M365SkuPricing.csv row, because
#     Get-ResolvedSkuPrice's alias fallback would otherwise quote the with-Teams price unnoticed.
# Pricing goes through the module's single Get-ResolvedSkuPrice path, so a target priced on NEITHER
# its own row NOR its canonical's surfaces as Priced=$false with MonthlyEUR 0 -- a price is never
# invented, and the caller still has the tier move to show. That flag is deliberately NOT a
# missing-row detector, which is the sentence above's whole point: ALL 11 no-Teams spellings
# alias-resolve to a PRICED with-Teams canonical (it was 10 of 11 until BF-159 corrected the E5
# O365-lineage typo onto the real, aliased String ID), so a dropped or renamed no-Teams row does not go
# Priced=$false -- the fallback quotes the with-Teams price at Priced=$true. Only the drift pin,
# which asserts each spelling's own row, can catch that.
# ExoOnly / anything unrecognised returns the current canonical: there is no rung below
# Exchange-only to move to, so the honest answer is "stay where you are".
function Resolve-TargetBaseSku {
    # -Family is accepted for the T2b Task 15/21 call contract and is deliberately UNUSED here:
    # Get-UsageBaseTier has already baked family into $Tier (a Business holder only ever gets
    # Business rungs), so re-reading it would be a second, drift-prone source of truth. Do not remove.
    param([string]$Tier, [string]$Teams, [string]$Family, [string]$CurrentCanonical, $SkuData)

    $noTeams = ($Teams -eq 'NoTeams')
    $m365Canon = @('SPE_E3', 'SPE_E5', 'SPE_F1', 'M365_F1', 'SPB', 'MICROSOFT365_E3', 'MICROSOFT365_E5')
    $lineage = if ($m365Canon -contains $CurrentCanonical) { 'M365' } else { 'O365' }

    switch ($Tier) {
        'E5' {
            $sku = if ($lineage -eq 'M365') { if ($noTeams) { 'Microsoft_365_E5_(no_Teams)' } else { 'SPE_E5' } }
                   # BF-159: 'Office_365_w/o_Teams_Bundle_E5' is the real Learn String ID; the
                   # former 'O365_w/o_Teams_Bundle_E5' spelling exists in NO section of
                   # M365SkuData.json (its E3 sibling, which IS real, is in all four -- which
                   # is what proves this was a typo rather than a naming convention). It
                   # survived because someone had priced the typo, so the 2.2.3 own-row drift
                   # pin below stayed green; that orphan CSV row is deleted with this fix.
                   # 090-TeamsUnbundling corrected the identical typo already.
                   else { if ($noTeams) { 'Office_365_w/o_Teams_Bundle_E5' } else { 'ENTERPRISEPREMIUM' } }
        }
        'E3' {
            $sku = if ($lineage -eq 'M365') { if ($noTeams) { 'Microsoft_365_E3_(no_Teams)' } else { 'SPE_E3' } }
                   else { if ($noTeams) { 'O365_w/o_Teams_Bundle_E3' } else { 'ENTERPRISEPACK' } }
        }
        'E1' { $sku = if ($noTeams) { 'Office_365_E1_(no_Teams)' } else { 'STANDARDPACK' } }   # E1 is O365-only
        'BusinessPremium' { $sku = if ($noTeams) { 'Microsoft_365_Business_Premium_(no_Teams)' } else { 'SPB' } }
        'BusinessStandard' {
            $sku = if ($noTeams) { 'MICROSOFT_365_BUSINESS_STANDARD_NO_TEAMS' }
                   elseif ($lineage -eq 'O365') { 'O365_BUSINESS_PREMIUM' } else { 'M365_BUSINESS_STANDARD' }
        }
        'BusinessBasic' {
            $sku = if ($noTeams) { 'Microsoft_365_Business_Basic_EEA_(no_Teams)' }
                   elseif ($lineage -eq 'O365') { 'O365_BUSINESS_ESSENTIALS' } else { 'M365_BUSINESS_BASIC' }
        }
        'F3' {
            $sku = if ($lineage -eq 'M365') { if ($noTeams) { 'Microsoft_365_F3_EEA_(no_Teams)' } else { 'SPE_F1' } }
                   else { if ($noTeams) { 'Office_365_F3_EEA_(no_Teams)' } else { 'DESKLESSPACK' } }
        }
        'F1' { $sku = if ($noTeams) { 'Microsoft_365_F1_EEA_(no_Teams)' } else { 'M365_F1' } }
        'ExoOnly' { $sku = $CurrentCanonical }
        default { $sku = $CurrentCanonical }
    }
    # NB: there is deliberately NO Business-E5 rung in this switch -- Get-UsageBaseTier never emits
    # E5 for a Business holder, so a Business-family user can never reach an Enterprise E5 target.

    $canon = Resolve-SkuCanonical -Held $sku -SkuData $SkuData
    $price = Get-ResolvedSkuPrice -Held $sku -Canonical $canon
    return [pscustomobject]@{ TargetSku = $sku; ListMonthlyEUR = [decimal]$price.MonthlyEUR; Priced = [bool]$price.Priced }
}

# Section 2.7 -- the stack the customer is left holding once the base move lands: the target base
# plus every held NON-base SKU (add-ons like Visio/Copilot, identity suites like EMS) they keep.
# Base-class SKUs are already represented by TargetBaseSku, so they are never re-listed -- listing
# both would read as two bases on one seat, exactly the double-base fiction Resolve-CurrentBaseSku
# exists to prevent. Classification is Get-TlBaseClassification's, so the held-spelling gates it
# carries hold here too: an Unattended-License E3 is NOT base-class and correctly surfaces as a
# retained entitlement rather than vanishing into the target base it happens to alias to.
# De-duplicated, order preserved. Element 0 is the target base WHENEVER THERE IS ONE -- not
# unconditionally: Resolve-TargetBaseSku's default arm passes $CurrentCanonical straight through, so
# a NoBase user yields an empty TargetBaseSku, the seeding guard below skips it, and the first
# retained add-on lands at element 0 instead. T2b must not treat element 0 as always the base.
# Partnumbers, not friendly names -- T2b resolves display naming at render time
# (Resolve-SkuFriendlyName), so this stays the raw list.
function Get-TargetStackDisplay {
    param([string]$TargetBaseSku, [string[]]$AssignedSkus, $SkuData)
    $stack = [System.Collections.Generic.List[string]]::new()
    if (-not [string]::IsNullOrWhiteSpace($TargetBaseSku)) { [void]$stack.Add($TargetBaseSku) }
    foreach ($held in $AssignedSkus) {
        $h = ([string]$held).Trim()
        if (-not $h) { continue }
        $canon = Resolve-SkuCanonical -Held $h -SkuData $SkuData
        $cls = Get-TlBaseClassification -Held $h -Canonical $canon -SkuData $SkuData
        if ($cls.IsBase) { continue }             # base classes are folded into TargetBaseSku
        if (-not $stack.Contains($h)) { [void]$stack.Add($h) }
    }
    # Leading comma: without it the pipeline unrolls a 1-element stack (the base-only user, the
    # commonest shape) to a bare [string] and a 0-element stack to $null. Repo idiom -- see
    # Helpers.psm1 Get-AvailableDataTokens, whose missing comma once string-concatenated the token
    # array and silently skipped 29 scenarios in a live run.
    return ,[string[]]$stack.ToArray()
}

# Section 2.5 / 2.2.3 -- tenant-level family + Business-target feasibility for the target-license
# model. Helpers' Get-TenantFamilyInfo is the SINGLE SOURCE OF TRUTH for both the family
# classification and the arbitrage seat count (PR #49 extracted it precisely so consumers stop
# re-deriving their own family regexes and silently disagreeing); this wrapper only projects the
# SkuInventory CSV rows into the {SkuPartNumber; ConsumedUnits} shape that helper reads, calls it
# ONCE per run, and derives the 250-seat eligibility gate from its answer.
# 250 vs 300 (Global Constraint 9, 190-Arbitrage's contract): 300 is Microsoft's hard Business-family
# seat cap; 250 is the ELIGIBILITY gate, deliberately lower so a tenant moving users onto Business
# targets keeps headroom under the real cap. This function encodes the 250 gate only -- it never
# re-states the 300 cap, which stays SummaryEngine's warning.
# Both the tight ('SkuPartNumber') and spaced ('Sku Part Number') column spellings are read: the
# shipped Export-SkuInventoryCsv writes the tight ones, the fallback covers a hand-built or
# re-exported sheet.
# EMPTY / FAILED INPUT IS GATE-OPEN BY DESIGN: an unreadable or missing SkuInventory CSV arrives here
# as zero rows, which reads as Seats=0 and therefore BusinessTargetsFeasible=$true. A pure transform
# cannot tell that apart from a genuine zero-seat tenant -- there is no load flag in the row shape --
# so the SkuRows-loaded precondition belongs to the T2b caller, which must not offer Business targets
# off an inventory it failed to read.
function Get-TargetTenantContext {
    param([object[]]$SkuRows, $SkuData)
    $subscribed = @()
    foreach ($r in @($SkuRows)) {
        if ($null -eq $r) { continue }
        $part = Get-TlCell $r 'SkuPartNumber'
        if (-not $part) { $part = Get-TlCell $r 'Sku Part Number' }
        if (-not $part) { continue }
        $consumedRaw = Get-TlCell $r 'ConsumedUnits'
        if (-not $consumedRaw) { $consumedRaw = Get-TlCell $r 'Consumed Units' }
        $consumed = [int](Get-TlNumber $consumedRaw)
        $subscribed += [pscustomobject]@{ SkuPartNumber = $part; ConsumedUnits = $consumed }
    }
    $fam = Get-TenantFamilyInfo -SubscribedSkus $subscribed -SkuData $SkuData
    $tenantFamily = [string]$fam.TenantFamily
    $family = switch ($tenantFamily) { 'Enterprise' { 'Enterprise' } 'Business' { 'Business' } default { 'Mixed' } }
    $seats = [int]$fam.CombinedArbitrageSeats
    return [pscustomobject]@{
        Family                  = $family
        CombinedArbitrageSeats  = $seats
        BusinessTargetsFeasible = ($seats -le 250)
    }
}

# StrictMode-safe CSV column read, shared by Tasks 17/18/21. Get-TlCell above answers the same
# question for the usage readers; this one adds the caller-chosen -Default that the population and
# compliance legs need, and keeps a single reader for the columns they share. Under
# Set-StrictMode -Version Latest a bare $Row.'Col' on a column Import-Csv never materialised throws,
# so the property bag is probed first -- absent property and null value both yield $Default.
function Get-RowField {
    param([object]$Row, [string]$Name, [string]$Default = '')
    if ($null -eq $Row) { return $Default }
    $p = $Row.PSObject.Properties[$Name]
    if ($null -eq $p -or $null -eq $p.Value) { return $Default }
    return [string]$p.Value
}

# Sections 2.0 / 2.5 -- which of the three populations a CSV row belongs to, and why.
#   Assessed    -- a target base may be identified for this user.
#   Excluded    -- the target is pinned to current by POLICY (the row is a shared mailbox, a room, an
#                  admin, a kiosk, disabled, or dormant). First match in the spec-2.0 table order
#                  wins, and an exclusion always outranks a would-be right-size, so one user is
#                  never reported under two headings.
#   NotAssessed -- the run collected no usage signal for this row at all, so no rung can be chosen.
# v1 ADMIN POLICY (spec 2.0): non-empty 'Admin Roles' OR the ADMIN_REVIEW tag excludes outright,
# target = current. Low-privilege-admin right-sizing is deferred to v2 -- only override on an
# explicit ask, since 060-AdminReview already owns the admin account's licence question.
function Get-UserPopulation {
    # -SkuData is accepted for the Task 21 call contract and is deliberately UNUSED: every bucket
    # above is decided from CSV columns alone, no SKU lookup is involved. Same convention as
    # Resolve-TargetBaseSku's -Family -- do not remove it to silence an unused-parameter warning.
    param([object]$UserRow, $SkuData)
    $tags = @((Get-RowField $UserRow 'All Tags') -split '\s*;\s*' | Where-Object { $_ })
    # [string[]] on BOTH the ctor collection and every Overlaps argument below: HashSet[string]
    # exposes only IEnumerable[string] overloads, and PowerShell will not bind a bare object[] to
    # them -- an uncast @('DORMANT','...') throws "Cannot find an overload for Overlaps", which is a
    # thrown exception rather than a wrong answer, but it would take the whole row down.
    $tagSet = [System.Collections.Generic.HashSet[string]]::new([string[]]$tags, [System.StringComparer]::OrdinalIgnoreCase)
    $enabled = Get-RowField $UserRow 'Account Enabled'
    $mbx     = Get-RowField $UserRow 'Mailbox Type'
    $admin   = Get-RowField $UserRow 'Admin Roles'

    # Exclusion buckets -- first match in spec-2.0 table order wins.
    if (($enabled -match '^(?i:false|no)$') -or $tagSet.Overlaps([string[]]@('DISABLED_ACCOUNT','DISABLED_ACCOUNT_REVIEW','DISABLED_SHARED_MAILBOX','INACTIVE_HOLD'))) {
        return [PSCustomObject]@{ Population = 'Excluded'; ExclusionReason = 'Disabled'; NotAssessedReason = '' }
    }
    if (($mbx -match '(?i:shared)') -or $tagSet.Overlaps([string[]]@('SHARED_MAILBOX','SHARED_MAILBOX_HOLD','SHARED_MAILBOX_RETAIN','DISABLED_SHARED_MAILBOX'))) {
        return [PSCustomObject]@{ Population = 'Excluded'; ExclusionReason = 'Shared mailbox'; NotAssessedReason = '' }
    }
    if (($mbx -match '(?i:room|equipment)') -or $tagSet.Contains('ROOM_EQUIPMENT')) {
        return [PSCustomObject]@{ Population = 'Excluded'; ExclusionReason = 'Room/equipment'; NotAssessedReason = '' }
    }
    if ($tagSet.Overlaps([string[]]@('DORMANT','DORMANT_ADMIN','AUTOMATION_ACCOUNT'))) {
        return [PSCustomObject]@{ Population = 'Excluded'; ExclusionReason = 'Dormant family'; NotAssessedReason = '' }
    }
    if ($tagSet.Contains('ADMIN_REVIEW') -or ($admin.Trim() -ne '')) {
        return [PSCustomObject]@{ Population = 'Excluded'; ExclusionReason = 'Admin productivity review'; NotAssessedReason = '' }
    }
    if ($tagSet.Contains('DEVICE_ACCOUNT')) {
        return [PSCustomObject]@{ Population = 'Excluded'; ExclusionReason = 'Device / kiosk'; NotAssessedReason = '' }
    }
    # Audit finding 07: the run could not confirm that this account holds no admin role (the 'AdminRoles' token Build-UserContext writes when a role
    # group, a role's member list or the role read itself was incomplete). An admin is excluded above, so an account that may be one gets no target.
    if (@((Get-RowField $UserRow 'Missing Data Sources').Trim() -split '\s*;\s*') -contains 'AdminRoles') {
        return [PSCustomObject]@{ Population = 'NotAssessed'; ExclusionReason = ''; NotAssessedReason = 'insufficient data: admin role membership was not read completely' }
    }

    # Insufficient data: only the two whole-row usage reports block here (see the
    # $script:TlPopulationBlockers note above for why every finer-grained source stays Assessed and
    # is handled per-rung by Task 13b's A1 blocker instead). The CA/DLP tokens EntraCA and
    # ComplianceDLP are legal column values but never block: the compliance leg is netted
    # conservatively (spec 2.4 / C2), so the user keeps a usable target.
    # R3 VOCABULARY RULE -- do not regress: 'Missing Data Sources' carries the
    # UserContext.psm1:284-305 vocabulary ($script:TlMissingSourceVocabulary), plus T0's EntraCA /
    # ComplianceDLP. ArchiveSize is included in the vocabulary. The AvailableData tokens
    # 'ActivityData', 'M365AppUsageData' and 'PstnData' are
    # IN-PROCESS ONLY (Get-AvailableDataTokens) and appear on ZERO CSV rows, so testing for them
    # here does not merely under-block, it makes this entire gate unreachable.
    $missing = @((Get-RowField $UserRow 'Missing Data Sources').Trim() -split '\s*;\s*' | Where-Object { $_ })
    $blockers = @($missing | Where-Object { $_ -in $script:TlPopulationBlockers })
    if ($blockers.Count -gt 0) {
        return [PSCustomObject]@{ Population = 'NotAssessed'; ExclusionReason = ''; NotAssessedReason = "insufficient data: $($blockers -join ',')" }
    }
    return [PSCustomObject]@{ Population = 'Assessed'; ExclusionReason = ''; NotAssessedReason = '' }
}

# Section 2.4 -- the compliance add-back a proposed base move would force the customer to re-buy.
#
# DIRECTIONAL BY CONSTRUCTION. Every leg -- the two money legs AND the disclosure-only DLP one --
# fires only when ALL THREE hold:
#   1. the CURRENT base actually provides the capability plan (an O365 E3 holder never had Entra P1,
#      so an E3 -> E1 move strips nothing and adds nothing back -- Get-StandaloneEntraP1Note's fact);
#   2. the TARGET base strips it (no add-back when the target still bundles it); and
#   3. NOTHING CO-HELD SURVIVES the move that independently provides it (Test-CoHeldProvider, defined
#      once at Task 13b). Conjunct 3 is the RC4/PR #38 bug class: an E3+EMS user keeps Entra P1 from
#      EMS through an E3 -> E1 move, and netting AAD_PREMIUM on top would bill them for a licence
#      they still hold. All three are pinned, including the EMS shape that actually shipped broken.
# What differs between the legs is the CONSEQUENCE, never the test: CA and MDO BOOK money through
# Get-ComplianceNettingAddon, while DLP books EUR 0 and only discloses. Conjunct 3 binds DLP for the
# same reason it binds the money legs -- 'the target strips E5-tier DLP the user is in scope of' is a
# customer-facing factual claim, and it is FALSE when a co-held Purview provider survives the move,
# which the audit's own licence data already disproves.
#
# TIER BUMP IS OUT OF SCOPE FOR v1. This nets only the two standalone legs (CA -> AAD_PREMIUM,
# MDO -> ATP_ENTERPRISE) through Get-ComplianceNettingAddon, the repo's single source of truth for
# those prices and labels -- it never bumps the target to an intermediate rung that re-bundles the
# stripped capability. Deferred to v2 with no money-safety hole: netting the add-on is the
# conservative side of that choice (it books MORE cost against the move, never less).
#
# RC2 -- unmeasured is not zero. An empty 'CA Policy Scope' WITHOUT the 'EntraCA' token is a measured
# zero and nets nothing; WITH the token the run never asked, so the add-on is retained conservatively
# and the row is flagged Review with the cause disclosed. MDO has no such token (it is collected with
# the mailbox data), so its empty cell is always a measured zero. A bare 'BuiltInProtection' is
# Microsoft's free preset and creates no MDO P1 licensing requirement (110's rule) -- the regex is
# ANCHORED so it excludes only that bare value, never a composite like
# 'BuiltInProtection; DomainScope:contoso.com', which does carry a real policy.
function Get-TargetComplianceAddon {
    param([object]$UserRow, [string]$CurrentCanonical, [string]$TargetCanonical, $SkuData)
    $si = if ($SkuData -and $SkuData.ContainsKey('SuiteIncludes')) { $SkuData.SuiteIncludes } else { @{} }
    # Conjuncts 1 and 2, read straight off SuiteIncludes so the JSON stays the single source of truth.
    $curProvides = { param($plan) $si.ContainsKey($CurrentCanonical) -and (@($si[$CurrentCanonical]) -contains $plan) }
    $tgtStrips   = { param($plan) -not ($si.ContainsKey($TargetCanonical) -and (@($si[$TargetCanonical]) -contains $plan)) }

    $held = @((Get-RowField $UserRow 'Assigned Licenses') -split '\s*;\s*' | Where-Object { $_ })
    # "Surviving" = everything held except the base being replaced. Compared on the CANONICAL so an
    # EEA / no-Teams / HUB spelling of the current base is recognised as the thing being removed
    # rather than mistaken for an independent provider that survives.
    $heldOthers = @($held | Where-Object { (Resolve-SkuCanonical -Held $_ -SkuData $SkuData) -ne $CurrentCanonical })

    $missing = @((Get-RowField $UserRow 'Missing Data Sources').Trim() -split '\s*;\s*' | Where-Object { $_ })
    # Audit finding 07: 'EntraCARoles' says a policy names a role whose holders are not all known and this account's place in its scope is unknown.
    # Unknown is unmeasured, so the same conservative leg applies.
    $caUnmeasured  = ($missing -contains 'EntraCA') -or ($missing -contains 'EntraCARoles') -or ($missing -contains 'EntraCAGeneral')
    $dlpUnmeasured = $missing -contains 'ComplianceDLP'

    $caScope  = (Get-RowField $UserRow 'CA Policy Scope').Trim()
    $mdoScope = (Get-RowField $UserRow 'MDO Policy Coverage').Trim()
    $dlpScope = (Get-RowField $UserRow 'DLP User Scope').Trim()

    $review = $false
    $notes  = [System.Collections.Generic.List[string]]::new()
    $extraParts = [System.Collections.Generic.List[string]]::new()

    # -- CA leg (Conditional Access == Entra ID P1 / AAD_PREMIUM) --
    $caCurrent = (& $curProvides 'AAD_PREMIUM')
    $caStrips  = (& $tgtStrips  'AAD_PREMIUM')
    $caSurvive = Test-CoHeldProvider -HeldOthers $heldOthers -Plan 'AAD_PREMIUM' -SkuData $SkuData
    $caNeed    = ($caScope -ne '') -or $caUnmeasured   # measured need OR unmeasured -> conservative
    $addCa     = ($caCurrent -and $caStrips -and $caNeed -and (-not $caSurvive))
    # Review only on the CONSERVATIVE path: a measured scope is a confirmed need, not a hedge. Gated
    # on $addCa so an unmeasured row whose leg was suppressed anyway is not flagged for a decision
    # that was never in question.
    if ($addCa -and $caUnmeasured -and ($caScope -eq '')) {
        $review = $true
        $scopeNote = if ('EntraCAGeneral' -in $missing -and 'EntraCA' -in $missing) {
            'The audit could not confirm Conditional Access coverage.'
        } elseif ('EntraCAGeneral' -in $missing) {
            'Conditional Access scope could not be fully confirmed.'
        } else {
            'Conditional Access scope was not measured for this account.'
        }
        [void]$notes.Add("$scopeNote The estimate retains the Entra ID P1 cost.")
    }

    # -- MDO leg (Defender for Office 365 P1 / ATP_ENTERPRISE). Measured on the CSV; no RC2 token. --
    $mdoCurrent = (& $curProvides 'ATP_ENTERPRISE')
    $mdoStrips  = (& $tgtStrips  'ATP_ENTERPRISE')
    $mdoSurvive = Test-CoHeldProvider -HeldOthers $heldOthers -Plan 'ATP_ENTERPRISE' -SkuData $SkuData
    $mdoNeed    = ($mdoScope -ne '') -and ($mdoScope -notmatch '^(?i:BuiltInProtection)$')
    $addMdo     = ($mdoCurrent -and $mdoStrips -and $mdoNeed -and (-not $mdoSurvive))

    $net = Get-ComplianceNettingAddon -AddCaLeg ([bool]$addCa) -AddMdoLeg ([bool]$addMdo)

    # -- DLP leg (INFORMATION_PROTECTION_COMPLIANCE) -- MONEY DELIBERATELY BLOCKED (section 10 row 7).
    # The SKU is priced on the shipping CSV, so this 0 is a decision and not an accident: the E5-tier
    # compliance add-back stays unbooked pending sign-off. The NEED is still surfaced in Notes and
    # Parts so the reader sees what the move would cost them in capability -- silence would be the
    # dishonest option. Do not fold this into the Get-ComplianceNettingAddon call above.
    $dlpCurrent = (& $curProvides 'INFORMATION_PROTECTION_COMPLIANCE')
    $dlpStrips  = (& $tgtStrips  'INFORMATION_PROTECTION_COMPLIANCE')
    # Same third conjunct as the money legs, and it matters MORE here rather than less: this block
    # books nothing, so its entire output is a factual claim about the customer's licences. The
    # Microsoft 365 E5 family rows name INFORMATION_PROTECTION_COMPLIANCE (14 rows, counted against
    # M365SkuData.json's suiteIncludes on 2026-10-13: E5, A5 and developer spellings). The Purview
    # Suite (FLW), the Purview Suite for Business and F5 Compliance reach Test-CoHeldProvider through
    # their coverage alias to the suite, F5 Security + Compliance through the F5 Compliance token its
    # row names (and that token's alias); since 2026-10-13 none of their rows carries the suite's
    # part number, because none of them includes the sellable suite. Security and Compliance for
    # Firstline Workers reaches it through nothing (its row names neither, it has no capability
    # profile), so beside it the disclosure stays -- by design, pinned by a control test. Any of the
    # others co-held survives an E5 -> E1 move, so printing 'the target strips E5-tier DLP' at such a
    # user would state something the audit's own 'Assigned Licenses' column disproves. The check
    # below is the SKU-data lookup, never this list.
    $dlpSurvive = Test-CoHeldProvider -HeldOthers $heldOthers -Plan 'INFORMATION_PROTECTION_COMPLIANCE' -SkuData $SkuData
    $dlpNeed    = ($dlpScope -ne '') -or $dlpUnmeasured
    if ($dlpCurrent -and $dlpStrips -and $dlpNeed -and (-not $dlpSurvive)) {
        $review = $true
        if ($dlpUnmeasured -and $dlpScope -eq '') {
            [void]$notes.Add('DLP scope was not measured this run -- E5-tier compliance may be required; verify before acting.')
        } else {
            [void]$notes.Add('Target strips E5-tier DLP the user is in scope of -- compliance add-on cost is under review and not booked here.')
        }
        [void]$extraParts.Add('E5-tier compliance (DLP -- under review, EUR 0 booked)')
    }

    # Parts order is CA-then-MDO (Get-ComplianceNettingAddon's own contract) then DLP.
    $parts = @()
    $parts += @($net.DepParts)
    $parts += @($extraParts.ToArray())
    return [PSCustomObject]@{
        MonthlyEUR = [decimal]$net.MonthlyAddon
        Parts      = [string[]]$parts
        Review     = [bool]$review
        Notes      = ($notes -join ' ')
    }
}

# One TargetLicenseSlice. Built UNREALIZED in the 'Additional' bucket by contract: Build (Task 21)
# stamps realization afterwards, so a slice born Realized would leave that pass nothing to overturn.
function New-TLSlice {
    param([string]$Kind, [string]$FromSku, [string]$ToSku, [decimal]$MonthlyEUR, [string[]]$RealizingTags)
    [PSCustomObject]@{
        Kind = $Kind; FromSku = $FromSku; ToSku = $ToSku
        MonthlyEUR = [decimal]$MonthlyEUR
        Realized = $false; RealizingTags = [string[]]$RealizingTags; Bucket = 'Additional'
    }
}

# Section 3.1 -- splits the post-clamp base delta into a base-tier slice plus, only on a
# WithTeams -> NoTeams move, a Teams-unbundle slice. The compliance add-back folds into the BASE
# slice only: it is the tier change that strips the bundled CA/MDO capability, never the Teams
# position, so charging it against the Teams slice would misattribute the cost and could drive that
# slice negative on its own.
#
# Global Constraints 6/7 hold here by construction, not by hope:
#   base + teams = (cur - inter - addon) + (inter - list) = cur - list - addon = the post-clamp total,
# so the surviving slices always sum to the amount they decompose, to the cent. Every emitted
# MonthlyEUR is >= 0 -- the two-slice path is gated on both raw slices being non-negative, and every
# other path emits the clamped total itself.
#
# RETURN FORM (measured, not assumed): plain `@()`, deliberately NOT the repo's leading-comma idiom.
# A `,$array` return NESTS under an `@()`-wrapping consumer (probed: @(f) where f returns ,@(a,b)
# yields Count 1 holding an Object[]) and, worse, turns the empty case into Count 1. Callers --
# including Tasks 20/21 -- must therefore `@()`-wrap, since a single-slice result unrolls to a bare
# object on assignment.
function Get-DeltaSlices {
    param([PSCustomObject]$Current, [PSCustomObject]$Target, [decimal]$AddOnMonthly)
    $rawTotal  = [decimal]$Current.MonthlyEUR - ([decimal]$Target.ListMonthlyEUR + [decimal]$AddOnMonthly)
    $postClamp = [Math]::Max([decimal]0, $rawTotal)
    if ($postClamp -le [decimal]0) { return @() }

    $baseRealizers = @($script:TL_BaseTierTags + $script:TL_OffLadderTags)
    $unbundle = ($Current.Teams -eq 'WithTeams' -and $Target.Teams -eq 'NoTeams')
    if (-not $unbundle) {
        return @( New-TLSlice -Kind 'BaseTier' -FromSku $Current.BaseSku -ToSku $Target.TargetSku -MonthlyEUR $postClamp -RealizingTags $baseRealizers )
    }

    $baseSliceRaw  = [decimal]$Current.MonthlyEUR - ([decimal]$Target.IntermediateWithTeamsMonthlyEUR + [decimal]$AddOnMonthly)
    $teamsSliceRaw = [decimal]$Target.IntermediateWithTeamsMonthlyEUR - [decimal]$Target.ListMonthlyEUR
    if ($baseSliceRaw -lt [decimal]0 -or $teamsSliceRaw -lt [decimal]0) {
        # Negative-slice collapse (spec 3.1): one un-decomposed slice, union realizing set.
        $union = @($script:TL_BaseTierTags + $script:TL_TeamsTags + $script:TL_OffLadderTags) | Select-Object -Unique
        return @( New-TLSlice -Kind 'Collapsed' -FromSku $Current.BaseSku -ToSku $Target.TargetSku -MonthlyEUR $postClamp -RealizingTags $union )
    }
    return @(
        New-TLSlice -Kind 'BaseTier'      -FromSku $Current.BaseSku -ToSku $Target.IntermediateWithTeamsSku -MonthlyEUR $baseSliceRaw  -RealizingTags $baseRealizers
        New-TLSlice -Kind 'TeamsUnbundle' -FromSku $Target.IntermediateWithTeamsSku -ToSku $Target.TargetSku -MonthlyEUR $teamsSliceRaw -RealizingTags $script:TL_TeamsTags
    )
}

# Section 3.2 -- the three-part realization test that decides a slice's bucket. Committed is the
# SELLABLE number, so this is the money-attribution gate for the whole view and Global Constraint 8
# is encoded here literally: a slice is realized only when the row's OWN single-claimant savings
# attribution names a tag that slice can be realized by, and that attribution actually booked money.
# The three parts, in order:
#   1. a realizing tag is present on the row at all (no tag -> nobody packaged this move);
#   2. the attribution tag (Task 21 feeds the SAME single-claimant tag the plan packaged under) is in
#      the slice's own RealizingTags -- an INACTIVE_ADDON claimant realizes an add-on reclaim, never
#      the base move, and crediting it would book base euros the plan never packaged;
#   3. that package booked Savings > 0 -- a Savings=0 Review action is a hedge, not a commitment, so
#      it leaves the base candidate in Additional where a reader still has to vet it.
# The CSV-only fallback (empty -RealizedSavingsTag) is the same rule with part 2 relaxed to "any
# realizing tag present", for the caller that has the CSV but not the plan's attribution: part 1 has
# already established the tag, so only the booked-savings half remains. Deliberately a plain [bool] --
# divergence min-of-deltas (spec 3.3) reads the tag itself and lives in Build (Task 21), so widening
# this return would give two functions a say in the same decision. $SkuData is accepted for the Task
# 21 call contract and is deliberately UNUSED (same convention as Resolve-TargetBaseSku's -Family).
function Test-SliceRealized {
    param([PSCustomObject]$Slice, [string[]]$Tags, [string]$RealizedSavingsTag, [decimal]$RealizedSavingsEUR, $SkuData)
    $rset = @($Slice.RealizingTags)
    $present = @($rset | Where-Object { $Tags -contains $_ })
    if ($present.Count -eq 0) { return $false }
    if (-not [string]::IsNullOrEmpty($RealizedSavingsTag)) {
        return (($rset -contains $RealizedSavingsTag) -and ([decimal]$RealizedSavingsEUR -gt [decimal]0))
    }
    # CSV-only fallback: a realizing tag is present AND the row booked savings.
    return ([decimal]$RealizedSavingsEUR -gt [decimal]0)
}

# Sections 2.x/3.x -- THE per-user assembly, and the ONLY place the whole physics lives: population
# -> base isolation -> usage rung -> target SKU + price -> compliance add-back -> the section-3.0
# clamp -> slice decomposition -> realization + divergence -> Evidence/Confidence. Every primitive
# above answers one question and nothing else; this function is where their answers compose, so the
# clamp exists here exactly once (there is deliberately no T2a Get-TargetLicenseBaseModel) and no
# helper re-derives any part of the sequence.
#
# THE MONEY IDENTITY, by construction on every path: X - Y = C + A with every term >= 0, where
# X = CurrentBaseMonthlyEUR, Y = TargetBaseMonthlyEUR, C = sum of Committed slice amounts and
# A = sum of Additional ones. The MONEY-TARGET REVERT is what makes that true on the branches that
# identify no move (or refuse to price one): Excluded / NotAssessed / NoBase / Blocked / clamped /
# price-guarded rows all set Y = X, so they contribute 0 to a total rather than a negative number.
# A price-guarded row keeps the identified move in the DISPLAY fields (TargetBaseSku / TargetTier)
# with TargetBaseListMonthlyEUR = 0, so the mix table can still show it under a footnote.
#
# CONFIDENCE LADDER: High is never emitted on a row proposing a base CHANGE -- structurally, not by
# convention, since every branch that keeps High also reverts TargetBaseSku to the current one. The
# blanket "no High in v1" alternative was rejected: it would print Confidence 'Review' next to the
# inversion clamp's own customer label ("already at or below the target rung cost -- validated") and
# next to an Excluded row that proposes nothing at all.
function Build-TargetLicenseModel {
    param(
        [Parameter(Mandatory)][object]$UserRow,
        [Parameter(Mandatory)]$SkuData,
        [Parameter()][hashtable]$PlanContext = @{},
        [switch]$IgnoreCopilot   # the row as if no recent Copilot use were recorded (audit finding 31); only this function passes it
    )
    $upn  = (Get-RowField $UserRow 'User Principal Name').ToLower()
    $name = Get-RowField $UserRow 'Display Name'
    $dept = Get-RowField $UserRow 'Department'
    $family = if ($PlanContext.ContainsKey('Family') -and $PlanContext.Family) { [string]$PlanContext.Family } else { 'Enterprise' }
    # D4 per-user family tie-break is below -- it needs $cur.Tier (see after Resolve-CurrentBaseSku).

    # Sentinels are dropped HERE, at the split, not at the empty-assigned guard below: doing it here
    # also keeps '[UNLICENSED]' from being rendered as a RETAINED ADD-ON on an Excluded row (that
    # branch returns before the guard). Real partnumbers keep their exact original spelling -- the
    # Trim() is only in the comparison. See $script:TL_UnlicensedSentinels.
    $assigned = @((Get-RowField $UserRow 'Assigned Licenses') -split '\s*;\s*' |
                  Where-Object { $_ -and ($script:TL_UnlicensedSentinels -notcontains $_.Trim()) })
    $tags     = @((Get-RowField $UserRow 'All Tags') -split '\s*;\s*' | Where-Object { $_ })
    # HYBRID QUALIFIER (engine-internal). CSV column 99 'Mailbox Location' (PR #126) is the only
    # place the model can learn that an account's mailbox lives on-premises -- where Graph's usage
    # reports structurally cannot see email activity, so an UNMEASURED_SOURCE hold on such a row is
    # PERMANENT rather than a collection failure a re-run would clear. Get-TargetLicenseAggregate
    # counts the blocked subset of these so both surfaces can say so, and then drops the flag from
    # the Users[] payload again (see its Users projection): the count is the only consumer.
    #
    # FAIL CLOSED, and 'OnPremises' is the ONLY positive: 'Unknown' means the recipient sweep did
    # not answer (or the column predates it), and an absent column means a pre-#126 export. Neither
    # is evidence of anything, and inventing a permanent cause from an unmeasured field is the exact
    # false-certainty class this module's readers are protected from everywhere else.
    $mbxOnPrem = ((Get-RowField $UserRow 'Mailbox Location') -match '(?i)^\s*onpremises\s*$')
    # Booked savings: the plan's own per-user attribution when the caller has it, else the row's own
    # money cell. Read through Get-TlMoney, NOT Get-TlNumber -- see that function's note.
    $savTag = if ($PlanContext.ContainsKey('RealizedSavingsTag')) { [string]$PlanContext.RealizedSavingsTag } else { '' }
    $savEur = if ($PlanContext.ContainsKey('RealizedSavingsEUR')) { [decimal]$PlanContext.RealizedSavingsEUR }
              else { Get-TlMoney (Get-RowField $UserRow 'Estimated Annual Savings (EUR)') }
    # gap#2 -- attribution/row coherence, and it is THIS function's contract to enforce.
    # Test-SliceRealized's part 2 trusts -RealizedSavingsTag without re-checking that the row carries
    # it (deliberately: it answers tag-membership x booked-savings and nothing else). So an
    # attribution naming a tag absent from this row's 'All Tags' -- a mis-wired or stale PlanContext
    # -- would let a package this user was never in realize this user's slice. Discard the whole
    # incoherent attribution, money included, and fall back to the row's own CSV evidence.
    if ($savTag -and ($tags -notcontains $savTag)) {
        $savTag = ''
        $savEur = Get-TlMoney (Get-RowField $UserRow 'Estimated Annual Savings (EUR)')
    }
    $isD2 = (@($tags | Where-Object { $script:TL_D2Tags -contains $_ }).Count -gt 0)
    $pop  = Get-UserPopulation -UserRow $UserRow -SkuData $SkuData
    $cur  = Resolve-CurrentBaseSku -AssignedSkus $assigned -SkuData $SkuData

    # D4: on a Mixed tenant, derive each user's family from their OWN base tier
    # (Business-lineage base -> Business ladder; Enterprise/Frontline -> Enterprise tie-break),
    # instead of flattening everyone to Enterprise (which would break FamilyLine + map Business
    # users onto the Enterprise ladder). Business tier labels per Task 10's $script:TlCanonicalTier.
    if ($family -eq 'Mixed' -or [string]::IsNullOrEmpty($family)) {
        $family = if ($cur.Tier -in @('BusinessBasic','BusinessStandard','BusinessPremium')) { 'Business' } else { 'Enterprise' }
    }

    # Base scaffold (all display fields; the money revert is filled per branch).
    $row = [ordered]@{
        UPN=$upn; Name=$name; Dept=$dept
        Population=$pop.Population; ExclusionReason=$pop.ExclusionReason; NotAssessedReason=$pop.NotAssessedReason
        Family=$family
        CurrentBaseSku=$cur.BaseSku; CurrentBaseCanonical=$cur.Canonical; CurrentBaseMonthlyEUR=[decimal]$cur.MonthlyEUR
        CurrentTier=$cur.Tier; CurrentTeams=$cur.Teams; SecondaryBaseSku=$cur.SecondaryBaseSku
        TargetBaseSku=$cur.BaseSku; TargetTier=$cur.Tier; TargetTeams=$cur.Teams
        TargetBaseListMonthlyEUR=[decimal]$cur.MonthlyEUR; ComplianceAddOnMonthlyEUR=[decimal]0; ComplianceAddOnParts=[string[]]@()
        TargetBaseMonthlyEUR=[decimal]$cur.MonthlyEUR
        DeltaBaseMonthlyEUR=[decimal]0; DeltaBaseAnnualEUR=[decimal]0
        Clamped=$false; ClampReason=''; CorrectlySized=$false; PriceGuarded=$false
        DependencyHeld=$false                                   # T3-26: a stay the A2 force caused
        Blocked=$false; BlockCodes=[string[]]@(); FloorTier=''   # accuracy fold (E1-narrow + E2)
        MailboxOnPrem=[bool]$mbxOnPrem                           # hybrid qualifier -- see its read above
        Realization='None'; Divergence=$false; DivergenceNote=''; IsD2Consolidation=$isD2
        Slices=@(); RetainedAddOns=[string[]]@(); TargetStack=[string[]]@()
        Evidence=''; Confidence='High'
    }

    # Get-TargetStackDisplay is consumed BARE -- its documented contract is the repo's leading-comma
    # return (',[string[]]'), which yields a real array on ASSIGNMENT even for the 1- and 0-element
    # cases. Wrapping that call in @() NESTS it -- measured against this exact call, not assumed:
    # bare -> Count 2 of [string], @()-wrapped -> Count 1 holding a [string[]], and the add-on filter
    # below then yields the whole inner array instead of 'VISIOCLIENT'. Contrast Get-DeltaSlices
    # below, which returns a plain @() and therefore MUST be @()-wrapped or a single slice unrolls to
    # a bare object. Two different return forms, two different consumption rules, both deliberate.
    $stackAll = Get-TargetStackDisplay -TargetBaseSku $cur.BaseSku -AssignedSkus $assigned -SkuData $SkuData
    $retained = [string[]]@($stackAll | Where-Object { $_ -ne $cur.BaseSku })

    # -- Excluded: target = current, delta 0 --
    if ($pop.Population -eq 'Excluded') {
        $row.RetainedAddOns = $retained
        $row.TargetStack = $stackAll
        $row.Evidence = "Excluded from right-sizing ($($pop.ExclusionReason)) -- target base kept as current."
        $row.Confidence = 'High'
        return [PSCustomObject]$row
    }
    # -- No base class --
    if ($cur.NoBase) {
        # Truly unlicensed -> out of the population entirely. Reached by a blank cell AND by an
        # '[UNLICENSED]' / '[NOT IN DIRECTORY]' sentinel, which the split above has already removed.
        if ($assigned.Count -eq 0) { return $null }
        $row.RetainedAddOns = $retained
        $row.TargetStack = $stackAll
        $row.Population='NotAssessed'; $row.NotAssessedReason='no base suite detected'
        $row.Evidence='No base suite detected -- add-on-only license stack; nothing to right-size at the base level.'
        $row.Confidence='Review'
        return [PSCustomObject]$row
    }
    # -- Not assessed: insufficient usage data --
    if ($pop.Population -eq 'NotAssessed') {
        $row.RetainedAddOns = $retained
        $row.TargetStack = $stackAll
        $row.Evidence="Not assessed -- $($pop.NotAssessedReason). Target base kept as current until data is available."
        $row.Confidence='Review'
        return [PSCustomObject]$row
    }

    # -- Assessed: usage tier -> target -> price -> compliance -> clamp -> slices -> realization --
    # -CurrentBaseSku feeds Task 13b's A2 entitlement floor (Get-TeamsDependentAddonNote -ReplacedSku)
    # and the unmeasured-Teams keep-current read; omitting it silently disables both.
    $usage = Get-UsageBaseTier -UserRow $UserRow -CurrentTier $cur.Tier -SkuData $SkuData -CurrentBaseSku $cur.BaseSku -IgnoreCopilot:$IgnoreCopilot
    $row.RetainedAddOns = $retained
    # Accuracy fold (E2): carry the machine-stable codes + floor onto the row for EVERY branch below,
    # because a DISCLOSURE-only code fires on rows that are not blocked at all (A6/A3/A4). BlockCodes
    # is model-internal and E1-narrow on purpose -- tests assert on it instead of string-matching
    # customer prose, and it is written to no CSV or JSON field.
    $row.BlockCodes = [string[]]@($usage.BlockCodes)
    $row.FloorTier  = [string]$usage.FloorTier

    if ($usage.Blocked) {
        $row.Blocked = $true
        $row.Evidence = "Usage-based downgrade withheld -- $($usage.BlockReason). Target base kept as current pending review."
        $row.Confidence='Review'; $row.CorrectlySized=$false
        $row.TargetStack = $stackAll
        return [PSCustomObject]$row
    }

    # Microsoft 365 or Office 365: the line of the plan a booked card names, else of the plan held.
    $lineOf = if ($usage.BookedPlan) { [string]$usage.BookedPlan.Canonical } else { [string]$cur.Canonical }
    $tgt = Resolve-TargetBaseSku -Tier $usage.Tier -Teams $usage.Teams -Family $family -CurrentCanonical $lineOf -SkuData $SkuData
    $teamsNote = if (@($usage.TeamsNotes).Count) { " $(@($usage.TeamsNotes) -join ' ')" } else { '' }

    # Audit finding 31: the zeros this view reads are not the whole story where the account recently used Copilot. Either an idle-account
    # card says so (Helpers' Set-LoaCopilotUseHold writes the sentence), or the same rule as the cards finds that this target lacks what
    # the use needs. An export without the 'Copilot Plan Evidence' column has the sentence alone.
    $idleHold = -not $IgnoreCopilot -and (Get-RowField $UserRow 'Assessment') -match 'This card proposes no license change until that use is reviewed\.'
    $copilotHeld = $idleHold -or $usage.CopilotStay
    if (-not $IgnoreCopilot -and -not $copilotHeld) {
        $copilotApps = @(((Get-RowField $UserRow 'Web Apps Used') + ',' + (Get-RowField $UserRow 'Mobile Apps Used')) -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
        $copilotHeld = (Get-LoaCopilotPlanGate -Evidence (ConvertFrom-LoaCopilotPlanEvidence -Text (Get-RowField $UserRow 'Copilot Plan Evidence')) -ClientApps $copilotApps -TargetSku "$($tgt.TargetSku)").Blocked
    }
    if ($copilotHeld) {
        # Copilot use withholds something only where the same row without it names a plan that takes something away: a lower plan, or the
        # edition without Teams. A hold, telephone service, missing data or a plan that costs no less leaves that row on the plan held, and
        # the same plan in its edition with Teams takes nothing away. That row's own answer is given then. Beside an idle-account card no
        # other license is named at all, not even that edition.
        $without = Build-TargetLicenseModel -UserRow $UserRow -SkuData $SkuData -PlanContext $PlanContext -IgnoreCopilot
        $losesNothing = $without.TargetTier -eq $cur.Tier -and ($without.TargetTeams -ne 'NoTeams' -or $cur.Teams -eq 'NoTeams')
        if ($losesNothing -and -not ($idleHold -and $without.TargetBaseSku -ne $cur.BaseSku)) { return $without }
        $row.Blocked = $true
        $row.BlockCodes = [string[]]@(@($row.BlockCodes) + 'RECENT_COPILOT_USE')
        $row.Evidence = 'Usage-based downgrade withheld -- recent Copilot use is recorded or cannot be ruled out, and the usage figures this view reads do not include it. Target base kept as current pending review.'
        $row.Confidence = 'Review'; $row.CorrectlySized = $false
        $row.TargetStack = $stackAll
        return [PSCustomObject]$row
    }

    # Audit finding 32: the target must keep the telephone service the account depends on. The same gate as the cards, fed from this
    # row: the evidence column, the licenses held and this exact target. A package that removes a license of its own leaves nothing to
    # rely on beside the base, so no license that stays counts then.
    if ($tgt.TargetSku -ne $cur.BaseSku) {
        $disabledCell = if ($UserRow.PSObject.Properties['Disabled Plans']) { "$($UserRow.'Disabled Plans')" } else { $null }
        $phone = Get-LoaTeamsPhoneExportGate -HeldSkus $assigned -BaseSku $cur.BaseSku -TargetSku $tgt.TargetSku -SkuData $SkuData `
            -Evidence (Get-RowField $UserRow 'Telephone Activity Evidence') -DisabledPlans $disabledCell `
            -OthersLeave:(@($tags | Where-Object { $script:TL_LicenseRemovalTags -contains $_ }).Count -gt 0)
        if ($phone.Blocked) {
            $row.Blocked = $true
            $row.BlockCodes = [string[]]@(@($row.BlockCodes) + 'TELEPHONE_SERVICE')
            $row.Evidence = "Usage-based downgrade withheld -- $($script:TlTelephoneFact). Target base kept as current pending review."
            $row.Confidence = 'Review'; $row.CorrectlySized = $false
            $row.TargetStack = $stackAll
            return [PSCustomObject]$row
        }
        if ($phone.State -eq 'Quiet') {
            $usage.Review = $true
            $usage.BlockReason = @($usage.BlockReason, 'no telephone call was recorded during the period checked; before switching, verify that no assigned telephone number or operational phone service depends on Teams' | Where-Object { $_ }) -join ' -- '
        }
    }

    $addon = Get-TargetComplianceAddon -UserRow $UserRow -CurrentCanonical $cur.Canonical -TargetCanonical (Resolve-SkuCanonical -Held $tgt.TargetSku -SkuData $SkuData) -SkuData $SkuData
    $row.ComplianceAddOnMonthlyEUR = [decimal]$addon.MonthlyEUR
    $row.ComplianceAddOnParts      = [string[]]$addon.Parts

    # Price guard: unpriced target -> delta 0, Review, mix footnote; identified move kept for display.
    if (-not $tgt.Priced) {
        $row.PriceGuarded=$true
        $row.TargetBaseSku=$tgt.TargetSku; $row.TargetTier=$usage.Tier; $row.TargetTeams=$usage.Teams
        $row.TargetBaseListMonthlyEUR=[decimal]0
        $row.TargetBaseMonthlyEUR=[decimal]$cur.MonthlyEUR   # money reverts -> X-Y contributes 0
        $row.Confidence='Review'
        $row.Evidence = "Target $(Format-LoaLicenseList $tgt.TargetSku) ($($usage.Tier)) identified from usage -- list price unconfirmed, review before acting."
        $row.TargetStack = [string[]]@(@($tgt.TargetSku) + $retained)
        return [PSCustomObject]$row
    }

    $targetList  = [decimal]$tgt.ListMonthlyEUR
    $targetTotal = $targetList + [decimal]$addon.MonthlyEUR
    $rawDelta    = [decimal]$cur.MonthlyEUR - $targetTotal

    # -- Clamp (spec 3.0). Never a negative contribution: a move that costs more than it saves is a
    # finding about the CURRENT licence, not a negative saving to net off someone else's. --
    if ($rawDelta -le [decimal]0) {
        $row.Clamped=$true
        $row.ClampReason = if ([decimal]$addon.MonthlyEUR -gt [decimal]0) { 'addback' } else { 'inversion' }
        # THREE outcomes share this arm, and only one of them is a validation (T3-26 ruling).
        # A2's entitlement force pins the Teams axis to with-Teams, which collapses the target back
        # onto the current base and lands the row here with ClampReason 'inversion'. Borrowing
        # CorrectlySized for that was a category error inherited from T2a's same-tier A2 hoist -- the
        # plan gained a way to FORCE a stay and never gained a name for one, so the forced stays fell
        # into the only no-change bucket that existed. Nothing about such an account was validated:
        # its usage supports less, and a licensing dependency (the held Teams-dependent add-on
        # requiring a with-Teams base) is what keeps it where it is. It gets its own flag, its own
        # aggregate count, and Review -- never High, which would certify a judgement nobody made.
        # ClampReason stays 'inversion' (the arithmetic really is a non-positive delta) and the money
        # is untouched, so the X - Y = C + A identity is unaffected either way.
        $row.DependencyHeld = ($row.ClampReason -eq 'inversion' -and $usage.ForceWithTeamsBound)
        $row.CorrectlySized = ($row.ClampReason -eq 'inversion' -and -not $row.DependencyHeld)   # addback = "not cost-effective once add-ons are retained" (Review), NOT validated
        # Revert BOTH display + money to current.
        $row.TargetBaseSku=$cur.BaseSku; $row.TargetTier=$cur.Tier; $row.TargetTeams=$cur.Teams
        $row.TargetBaseListMonthlyEUR=[decimal]$cur.MonthlyEUR
        $row.TargetBaseMonthlyEUR=[decimal]$cur.MonthlyEUR
        $row.Confidence = if ($row.CorrectlySized) { 'High' } else { 'Review' }
        if ($row.DependencyHeld) {
            # Its own sentence, not a $lbl variant: the fact is about the TEAMS axis, so the shared
            # "identified <tier> target prices at ..." framing (a rung comparison) would describe a
            # comparison that never decided anything here.
            $row.Evidence = "Current base $(Format-LoaLicenseList $cur.BaseSku) at EUR $(Format-TlAmount $cur.MonthlyEUR)/mo -- measured Teams activity would support a no-Teams base, but a held Teams-dependent add-on requires the Teams entitlement, so no no-Teams target is offered. Target base kept as current -- review the add-on before revisiting the base."
        } else {
            $lbl = if ($row.ClampReason -eq 'addback') { 'downgrade not cost-effective once required add-ons are retained -- review whether the lower base plus add-ons is worth pursuing' } else { 'already at or below the target rung cost -- validated' }
            $row.Evidence = "Current base $(Format-LoaLicenseList $cur.BaseSku) at EUR $(Format-TlAmount $cur.MonthlyEUR)/mo -- identified $($usage.Tier) target ($(Format-LoaLicenseList $tgt.TargetSku)) prices at EUR $(Format-TlAmount $targetTotal)/mo: $lbl.$teamsNote"
        }
        $row.TargetStack = $stackAll
        return [PSCustomObject]$row
    }

    # -- Real move --
    $delta = $rawDelta
    $row.TargetBaseSku=$tgt.TargetSku; $row.TargetTier=$usage.Tier; $row.TargetTeams=$usage.Teams
    $row.TargetBaseListMonthlyEUR=$targetList; $row.TargetBaseMonthlyEUR=$targetTotal
    $row.DeltaBaseMonthlyEUR=$delta; $row.DeltaBaseAnnualEUR=[decimal]($delta * 12)

    # Intermediate (target tier at the CURRENT Teams position) for the slice split.
    $interMonthly = $targetList; $interSku = $tgt.TargetSku
    if ($cur.Teams -eq 'WithTeams' -and $usage.Teams -eq 'NoTeams') {
        $inter = Resolve-TargetBaseSku -Tier $usage.Tier -Teams 'WithTeams' -Family $family -CurrentCanonical $lineOf -SkuData $SkuData
        if ($inter.Priced) { $interMonthly = [decimal]$inter.ListMonthlyEUR; $interSku = $inter.TargetSku }
    }
    $curObj = [PSCustomObject]@{ BaseSku=$cur.BaseSku; Tier=$cur.Tier; Teams=$cur.Teams; MonthlyEUR=[decimal]$cur.MonthlyEUR }
    $tgtObj = [PSCustomObject]@{ TargetSku=$tgt.TargetSku; Tier=$usage.Tier; Teams=$usage.Teams; ListMonthlyEUR=$targetList; IntermediateWithTeamsSku=$interSku; IntermediateWithTeamsMonthlyEUR=$interMonthly }
    # @()-wrapped BY CONTRACT (see the note at the Get-TargetStackDisplay call above): Get-DeltaSlices
    # returns a plain @(), so a single-slice result would unroll to a bare object on assignment.
    $slices = @(Get-DeltaSlices -Current $curObj -Target $tgtObj -AddOnMonthly ([decimal]$addon.MonthlyEUR))

    # Register item 22 (owner, 2027-01-01): the move a booked card names is worth no more here than the card booked. What the card left out
    # of the list-price difference (an archive add-on, for one) is a cost it counted, so it goes into the target figure and is no further
    # saving; current minus target still equals Committed plus Additional. The card's own tag realizes the slice.
    $cardCost = [decimal]0
    if ($usage.BookedPlan) {
        $bookedMonthly = [decimal]$usage.BookedPlan.AnnualEUR / 12
        foreach ($sl in @($slices | Where-Object { $_.Kind -in 'BaseTier', 'Collapsed' })) {
            $sl.RealizingTags = @(@($sl.RealizingTags) + [string]$usage.BookedPlan.Tag | Select-Object -Unique)
            $leftOut = [decimal]$sl.MonthlyEUR - $bookedMonthly
            if ($leftOut * 12 -ge 0.005d) { $cardCost += $leftOut; $sl.MonthlyEUR = $bookedMonthly }   # below half a cent a year is rounding
        }
        $targetTotal += $cardCost; $delta -= $cardCost
        $row.TargetBaseMonthlyEUR = $targetTotal; $row.DeltaBaseMonthlyEUR = $delta; $row.DeltaBaseAnnualEUR = [decimal]($delta * 12)
    }

    # -- Realization + divergence min-of-deltas (spec 3.2/3.3) --
    $finalSlices = [System.Collections.Generic.List[object]]::new()
    $anyRealized = $false
    $bookedByTag = Get-TlBookedByTag -UserRow $UserRow   # register item 9; $null = the export has no such column
    $bookedCapBound = $false   # the ceiling lowered what a slice commits: the row says so and goes to Review
    # Register item 39 (owner, 2026-12-30): the plan files a row under ONE card. Where that card realizes no base move (a duplicate license),
    # the move's own card can still have booked, and the package total holds its amount. A base slice that filing card cannot realize then
    # reads the move's own card (a collapsed slice filed under the Teams card stays with that card), up to what the row total
    # leaves for it once every other booked card is taken off ('Savings Breakdown' is raw, the row total is capped). Not where a
    # D2 card booked: a consolidation upward and this move are alternatives.
    $behindTag = ''; $behindEur = [decimal]0
    $behindByTotal = $false   # the row total, not the card's own amount, sets the ceiling: the row says so
    $moveTags = @(@(if ($usage.BookedPlan) { $usage.BookedPlan.Tag }) + $script:TL_BaseTierTags + $script:TL_OffLadderTags)
    if ($savTag -and $null -ne $bookedByTag -and $moveTags -notcontains $savTag -and
        @($script:TL_D2Tags | Where-Object { $bookedByTag.ContainsKey($_) -and $bookedByTag[$_] -gt 0 }).Count -eq 0) {
        $behindTag = "$($tags | Where-Object { $moveTags -contains $_ -and $bookedByTag.ContainsKey($_) -and $bookedByTag[$_] -gt 0 } | Select-Object -First 1)"
        if ($behindTag) {
            $othersEur = [decimal]0
            foreach ($key in $bookedByTag.Keys) { if ($key -ne $behindTag) { $othersEur += $bookedByTag[$key] } }
            $behindEur = [Math]::Max([decimal]0, [Math]::Min([decimal]$bookedByTag[$behindTag], [decimal]$savEur - $othersEur))
            $behindByTotal = $behindEur -lt [decimal]$bookedByTag[$behindTag]
        }
    }
    foreach ($sl in $slices) {
        $isBaseSlice = ($sl.Kind -eq 'BaseTier' -or $sl.Kind -eq 'Collapsed')
        $behind = $behindTag -and $isBaseSlice -and $sl.RealizingTags -notcontains $savTag
        $sliceTag = if ($behind) { $behindTag } else { $savTag }
        $sliceEur = if ($behind) { $behindEur } else { $savEur }
        $realized = Test-SliceRealized -Slice $sl -Tags $tags -RealizedSavingsTag $sliceTag -RealizedSavingsEUR $sliceEur -SkuData $SkuData
        if (-not $realized) { $sl.Realized=$false; $sl.Bucket='Additional'; $finalSlices.Add($sl); continue }

        # Which realizing tag actually fired (prefer the single-claimant attribution tag, which the
        # coherence guard above has already proven is on this row)?
        $rtag = if ($sliceTag -and ($sl.RealizingTags -contains $sliceTag)) { $sliceTag } else { @($sl.RealizingTags | Where-Object { $tags -contains $_ }) | Select-Object -First 1 }
        # The rung the PACKAGE implies. A realizing tag with NO entry in TL_TagImpliedTier is not a
        # base-ladder move at all -- TEAMS_UNBUNDLING moves the Teams axis and leaves the rung alone --
        # so the rung it implies is the one the user already holds, which prices its base move at
        # exactly 0 through the unchanged pkgDelta computation below. (On a 'BaseTier' slice this arm
        # is unreachable: that slice's realizer set is the base + off-ladder tags, all of them mapped.)
        # Where the export names the plan of the booked card, that plan is the rung, not the tag's entry in the map.
        $impliedTier = if ($usage.BookedPlan -and $rtag -eq $usage.BookedPlan.Tag) { $usage.Tier } elseif ($rtag -and $script:TL_TagImpliedTier.ContainsKey($rtag)) { $script:TL_TagImpliedTier[$rtag] } else { $cur.Tier }

        # BOTH kinds carry the base-rung move: 'BaseTier' when Task 19 could decompose the delta,
        # 'Collapsed' when it could not (spec 3.1). Scoping the cap to 'BaseTier' alone -- the brief's
        # literal wording -- left the collapsed path uncapped, and a collapsed slice carries the UNION
        # realizing set, so ANY realizing tag committed the ENTIRE delta no matter what rung its
        # package actually moves the user to (reachable: a zero-Teams STANDARDPACK user with an F3
        # target collapses, and a TEAMS_UNBUNDLING attribution then booked the whole base move nobody
        # packaged). The plan's single-claimant principle (Constraint 8) governs over the brief's
        # scoping, and extending the cap only ever moves euros from Committed to Additional -- the
        # same conservative direction as the FRONTLINE_DOWNGRADE 'F3' call above.
        # The ceiling for the two tags of card 080 (see TL_BookedCapTags), per month. $null = no ceiling: another tag, another kind of slice,
        # or an export without the column. A row that HAS the column and names no amount for the tag is a card that booked nothing (OutputWriter
        # writes a pair for every card that books), so its ceiling is 0: the plan can file a row under a tag whose own card booked nothing.
        $bookedCap = $null
        if ($isBaseSlice -and $rtag -in $script:TL_BookedCapTags -and $null -ne $bookedByTag) {
            $bookedCap = if ($bookedByTag.ContainsKey($rtag)) { [decimal]$bookedByTag[$rtag] / 12 } else { [decimal]0 }
        }
        if ($behind) { $bookedCap = $behindEur / 12 }   # register item 39: a card behind another one always has the ceiling

        # ORDER IS LOAD-BEARING: ExoOnly must be tested BEFORE the cap. Resolve-TargetBaseSku's
        # 'ExoOnly' arm returns the CURRENT canonical (there is no rung below Exchange-only to price),
        # so the cap would compute a package delta of 0 and refuse to book a move that in fact goes
        # FURTHER than the model's own.
        if ($isBaseSlice -and $impliedTier -eq 'ExoOnly') {
            # Off-ladder (256): book the model ladder delta; the package goes further, to standalone
            # Exchange. A Teams-unbundle remainder, when there is one, stays Additional on its own.
            # A collapsed slice keeps its own Kind -- 'Collapsed' records that the base and Teams
            # halves were not separable, which renaming it would erase.
            if ($sl.Kind -eq 'BaseTier') { $sl.Kind='OffLadderBase' }
            $row.Divergence=$true
            $wholeDelta = $null -eq $bookedCap -or $bookedCap -ge [decimal]$sl.MonthlyEUR
            $row.DivergenceNote="Plan package moves this user off-ladder to standalone Exchange; the base view books only $(if ($wholeDelta) { 'the conservative ladder E1 delta' } else { 'the amount captured for that move' })."
            if ($wholeDelta) { $sl.Realized=$true; $sl.Bucket='Committed'; $finalSlices.Add($sl); $anyRealized=$true; continue }
            $impliedTier = $usage.Tier   # booked less than the ladder delta: the ceiling below splits the slice
        }
        if ($isBaseSlice -and $impliedTier -ne $usage.Tier) {
            # Divergence: the model's target tier and the package-implied tier disagree -> book only
            # the overlap of the two deltas (min), never the larger one.
            $pkg = Resolve-TargetBaseSku -Tier $impliedTier -Teams $cur.Teams -Family $family -CurrentCanonical $cur.Canonical -SkuData $SkuData
            # An UNPRICED package rung books NOTHING, not everything. This fallback used to restore
            # the whole slice, which is the UN-conservative direction inside the one mechanism whose
            # entire purpose is conservatism -- and it got materially more reachable once the cap
            # started running on collapsed slices too. A price the pricing sheet does not carry is not
            # evidence that the package saves at least as much as the model claims; at 0 the euros
            # fall to Additional under the zero-overlap guard below and the honesty sentence says
            # plainly that nobody has vetted them. A price is never invented (repo convention).
            # GROSS vs NET, stated rather than left for a reader to rediscover: $pkgDelta is the raw
            # rung difference, while $sl.MonthlyEUR is already NET of the retained compliance add-on
            # (Task 19 subtracts it before slicing). So the cap is looser than a like-for-like
            # comparison would be, by AT MOST the add-on amount -- and only on rows that carry one,
            # which the add-back clamp has already survived. The direction is the safe one: a looser
            # cap can only fail to move euros OUT of Committed that a stricter one would have moved,
            # never book euros the package does not support, since the Min below is still taken
            # against the net slice. Netting $pkgDelta too was rejected as it would charge the same
            # add-on twice on the branch where the package rung retains it as well.
            $pkgDelta = if ($pkg.Priced) { [Math]::Max([decimal]0, [decimal]$cur.MonthlyEUR - [decimal]$pkg.ListMonthlyEUR) } else { [decimal]0 }
            $committed = [Math]::Min([decimal]$sl.MonthlyEUR, [decimal]$pkgDelta)
            if ($null -ne $bookedCap -and $bookedCap -lt $committed) { $committed = $bookedCap; $bookedCapBound = $true }
            $row.Divergence=$true
            $overlapNote = if ($committed -gt [decimal]0) { ' Committed books the conservative overlap only.' }
                           else { ' The package implies no base-rung move here, so nothing is booked as committed.' }
            $row.DivergenceNote="Plan package targets $impliedTier; the usage model targets $($usage.Tier) -- review which applies.$overlapNote"
            # Register item 9: on a row the Cloud PC lifted, the tag's rung says nothing of the plan card 080 names (it can name Microsoft 365 E3
            # under these tags), and the plan shown is the assessment's choice, not the usage model's.
            if ($usage.CloudPcLifted -and $rtag -in $script:TL_BookedCapTags) {
                $row.DivergenceNote="The plan package is filed under a Frontline move; for the Windows 365 Cloud PC this view considers $($usage.Tier) -- review which applies.$overlapNote"
            }
            if ($committed -le [decimal]0) {
                # Zero overlap -> the slice stays UNREALIZED. Booking a 0 while labelling the row
                # 'Committed' would claim the plan packages this move (Task 22 counts committed rows
                # off Realization) and would suppress the Additional-honesty sentence, on a row where
                # nothing at all is committed.
                $sl.Realized=$false; $sl.Bucket='Additional'; $finalSlices.Add($sl); continue
            }
            if ($committed -lt $sl.MonthlyEUR) {
                # SPLIT so X-Y=C+A still holds to the cent: the overlap is Committed, the rest is a
                # candidate nobody packaged.
                $cSl = $sl.PSObject.Copy(); $cSl.MonthlyEUR=[decimal]$committed; $cSl.Realized=$true; $cSl.Bucket='Committed'
                $aSl = $sl.PSObject.Copy(); $aSl.MonthlyEUR=[decimal]($sl.MonthlyEUR - $committed); $aSl.Realized=$false; $aSl.Bucket='Additional'
                $finalSlices.Add($cSl); $finalSlices.Add($aSl); $anyRealized=$true; continue
            }
            $sl.Realized=$true; $sl.Bucket='Committed'; $finalSlices.Add($sl); $anyRealized=$true; continue
        }
        if ($null -ne $bookedCap -and $bookedCap -lt [decimal]$sl.MonthlyEUR) {
            # The package and the view agree on the rung, and the card booked less than the rung's price difference: split as above, so
            # current minus target still equals Committed plus Additional to the cent.
            $bookedCapBound = $true
            if ($bookedCap -le [decimal]0) { $sl.Realized=$false; $sl.Bucket='Additional'; $finalSlices.Add($sl); continue }
            $cSl = $sl.PSObject.Copy(); $cSl.MonthlyEUR=[decimal]$bookedCap; $cSl.Realized=$true; $cSl.Bucket='Committed'
            $aSl = $sl.PSObject.Copy(); $aSl.MonthlyEUR=[decimal]($sl.MonthlyEUR - $bookedCap); $aSl.Realized=$false; $aSl.Bucket='Additional'
            $finalSlices.Add($cSl); $finalSlices.Add($aSl); $anyRealized=$true; continue
        }
        $sl.Realized=$true; $sl.Bucket='Committed'; $finalSlices.Add($sl); $anyRealized=$true
    }
    $row.Slices = @($finalSlices.ToArray())
    $row.Realization = if ($anyRealized) { 'Committed' } elseif (@($row.Slices).Count -gt 0) { 'Additional' } else { 'None' }
    $row.TargetStack = [string[]]@(@($tgt.TargetSku) + $retained)

    # D2 consolidation: the plan consolidates this user up/sideways while the usage model identified a
    # base downgrade (a D2 tag is in no slice's RealizingTags, so it commits nothing and nothing is
    # double-added). Flag it for the aggregate's ConsolidationLine, which counts IsD2Consolidation.
    if ($isD2 -and -not $row.Divergence) {
        $row.Divergence=$true
        $row.DivergenceNote='The plan consolidates this user upward or sideways; the usage model identifies a downgrade -- review which applies.'
    }

    # D3 (accuracy fold): a package proposing something a base DOWNGRADE contradicts -- reuse the
    # existing Divergence fields, never a second mechanism.
    $contra = @($tags | Where-Object { $script:TL_ContradictionTags -contains $_ })
    if ($contra.Count -gt 0 -and -not $row.Divergence) {
        $what = if ($contra -contains 'SECURITY_GAP') { 'adding security coverage' } else { 'converting this mailbox to a shared mailbox' }
        $row.Divergence=$true
        $row.DivergenceNote="A plan package proposes $what while the usage model identifies a lower base -- review which applies."
    }

    # Confidence + Evidence. Medium is the ceiling here BY CONSTRUCTION: this branch is the only one
    # that proposes a base change, so the E3 rule needs no separate check.
    # Register item 9: the package booked less than this base move, so it may name a dearer plan than the one shown (card 080 names Microsoft 365
    # E3 for a Cloud PC under the tag of its Frontline move). The existing Divergence fields carry it, and the Evidence says it in words.
    $behindNote = if (-not $behindTag) { '' }
                  elseif ($behindByTotal) { 'The booked savings on this account leave only part of this base move -- only that part counts as captured; review which plan applies.' }
                  else { 'The card for this move booked less than this base move and may name another plan -- only what it booked counts as captured; review which plan applies.' }
    if ($bookedCapBound -and -not $row.Divergence) {
        $row.Divergence=$true
        $row.DivergenceNote=if ($behindNote) { $behindNote } else { 'The plan package booked less than this base move and may name another plan -- Committed is what the package booked; review which applies.' }
    }
    $conf = 'Medium'
    if ($addon.Review -or $row.Divergence) { $conf='Review' }
    if ($usage.Review) { $conf='Review' }      # accuracy fold: A6 / A3 / A4 disclosures demote
    $row.Confidence = $conf
    # A disclosure that never reaches the card is not a disclosure -- so the blocker/disclosure prose
    # travels onto NON-blocked rows too.
    $blkNote = if ($usage.BlockReason) { " Note: $($usage.BlockReason)." } else { '' }
    $secNote = if ($cur.SecondaryBaseSku) { " The base figure excludes the second license, $(Format-LoaLicenseList $cur.SecondaryBaseSku)." } else { '' }
    $addNote = if ($addon.Notes) { " $($addon.Notes)" } else { '' }
    $altNote = ''
    if ($cur.Teams -eq 'WithTeams' -and $usage.Teams -eq 'NoTeams' -and $interMonthly -lt $targetList) {
        $altNote = " With-Teams $($usage.Tier) lists at EUR $(Format-TlAmount $interMonthly)/mo -- verify EEA new-seat availability before choosing it."
    }
    # Additional-honesty sentence (accuracy-fold item D2, Required): distinguish "a lower base
    # exists" from "a lower base exists and nobody has vetted it". ASCII '--', advisory tone.
    $unpackagedNote = if ($row.Realization -eq 'Additional') {
        ' Usage model identifies a lower base candidate that this plan does not yet package as a remediation action -- review before acting.'
    } else { '' }
    # Match the generated disclosure only on its own card. Never copy
    # free text or infer a policy failure from a missing package alone.
    # A committed row can still have an additional, uncommitted residual.
    if (@($row.Slices | Where-Object { $_.Bucket -eq 'Additional' -and $_.MonthlyEUR -gt 0 }).Count) {
        $tags = @((Get-TlCell $UserRow 'All Tags') -split '\s*;\s*')
        $cards = @((Get-TlCell $UserRow 'Assessment') -split ' \| ')
        if ($tags.Count -eq $cards.Count) {
            for ($i=0; $i -lt $tags.Count; $i++) {
                if (Test-LoaIntuneReachGap $tags[$i] $cards[$i]) {
                    $unpackagedNote += ' Intune app protection could not be confirmed because policy assignments or group membership were incomplete.'
                    break
                }
            }
        }
    }
    # Identifier-free by contract (SKU / tier / EUR only): the T3 leak test reads this field, and a
    # UPN or display name here would put a person's identity on a customer-facing card.
    $capNote = if (-not $bookedCapBound) { '' } elseif ($behindNote) { " $behindNote" }
               else { ' The package the plan files this account under booked less than this base move and may name another plan -- only what it booked counts as captured; review which plan applies.' }
    # Register item 9: Microsoft 365 E3 for a Cloud PC is the assessment's choice, so the row does not say the usage indicates it.
    # Register item 22: the row says where the plan comes from when the usage alone would have given another one (another rung, the other line, or another
    # edition). The edition it gives for the usage is the one before the card was read, or with Teams where an add-on needs it.
    $planFromCard = $usage.BookedPlan -and ($usage.BookedPlan.Tier -ne $usage.UsageTier -or
        $tgt.TargetSku -ne (Resolve-TargetBaseSku -Tier $usage.Tier -Teams $usage.UsageTeams -Family $family -CurrentCanonical $cur.Canonical -SkuData $SkuData).TargetSku)
    $usageLead = if ($usage.CloudPcLifted) { "usage indicates a plan below E3, and $($usage.Tier) ($($usage.Teams)) is considered for the Windows 365 Cloud PC" }
                 elseif ($planFromCard) { "usage alone indicates $($usage.UsageTier) ($($usage.UsageTeams)), and the assessment booked a move to $(Format-LoaLicenseList $usage.BookedPlan.Sku) for this account, so this view follows it$(if ($usage.Teams -eq 'NoTeams' -and -not $usage.BookedPlan.NoTeams) { ', in the edition without Teams' })" }
                 else { "usage indicates $($usage.Tier) ($($usage.Teams))" }
    $costNote = if ($cardCost -gt 0) { " The finding that names this plan booked EUR $(Format-TlAmount ([decimal]$usage.BookedPlan.AnnualEUR)) a year, less than the difference in list price, so the target figure includes the rest as a cost, not as a further saving." } else { '' }
    $row.Evidence = "Current base $(Format-LoaLicenseList $cur.BaseSku) ($($cur.Tier), $($cur.Teams)) at EUR $(Format-TlAmount $cur.MonthlyEUR)/mo -- $usageLead. Target $(Format-LoaLicenseList $tgt.TargetSku) at EUR $(Format-TlAmount $targetTotal)/mo -- base delta EUR $(Format-TlAmount $delta)/mo (EUR $(Format-TlAmount ($delta*12))/yr).$costNote$teamsNote$altNote$addNote$secNote$blkNote$capNote$unpackagedNote"
    return [PSCustomObject]$row
}

# Sections 2c / 3.0 / 3.5 -- THE tenant roll-up. Per-user records in, one aggregate out: the four
# money terms (X current base, Y target base, C committed, A additional), the population buckets,
# the ideal-mix table, the family + consolidation lines, and the locked section-3.4 disclaimer.
#
# THE IDENTITY IS INHERITED, NOT RE-ESTABLISHED. Build-TargetLicenseModel already guarantees
# X - Y == C + A on EVERY row with every term >= 0 (the money-target revert is what makes a
# non-move branch contribute 0 instead of a negative), so summing each term independently preserves
# it exactly: sum(X) - sum(Y) = sum(X - Y) = sum(C_row + A_row) = C + A. This function therefore
# never re-derives a row's money -- it only adds up what Build decided.
#
# EVERY MONEY ACCUMULATION IS AN EXPLICIT [decimal] LOOP, deliberately NOT Measure-Object -Sum:
# that cmdlet's Sum is not contractually decimal, and a silent double round-trip is precisely the
# sub-cent drift the ship gate forbids. The x12 happens ONCE, on the finished monthly sums, so no
# per-row rounding can accumulate either.
#
# Does NOT redeclare $script:TargetLicenseDisclaimer (T2a Task 8) or $script:TL_D2Tags (Task 21).
# Both are referenced -- the disclaimer as this function's -Disclaimer default, the D2 set only
# indirectly, through the IsD2Consolidation flag Build stamps from it.
function Get-TargetLicenseAggregate {
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Rows,
        [Parameter()][string]$Disclaimer = $script:TargetLicenseDisclaimer
    )
    # A $null entry is Build's "not in the population at all" answer (a truly unlicensed user), never
    # a record -- so it must never reach Users or any count. This filter is BELT-AND-BRACES, not the
    # primary guard, and the distinction is measured rather than assumed: PowerShell's
    # [Parameter(Mandatory)] applies its implicit not-null check to a collection's ELEMENTS too, so
    # an [object[]] carrying a $null is rejected at binding and never reaches this line. The CALLER
    # is therefore the one that has to filter -- `$rows = foreach (...) { Build-TargetLicenseModel }`
    # collects Build's nulls verbatim -- and a test pins that binder behaviour so the wiring finds
    # out here instead of mid-run.
    $all      = @($Rows | Where-Object { $_ })
    $assessed = @($all | Where-Object { $_.Population -eq 'Assessed' })

    $x = [decimal]0; $y = [decimal]0; $c = [decimal]0; $a = [decimal]0
    foreach ($r in $assessed) {
        # Y IS TargetBaseMonthlyEUR -- never (TargetBaseListMonthlyEUR + ComplianceAddOnMonthlyEUR).
        # On a price-guarded row those components DO NOT sum to it: the guard zeroes the list price
        # while reverting the authoritative figure to current, so a re-derived Y would read that
        # user's target as EUR 0/mo and book their entire licence as opportunity. The clamped
        # branches revert the same way. The components exist for DISPLAY; this is the money.
        $x += [decimal]$r.CurrentBaseMonthlyEUR
        $y += [decimal]$r.TargetBaseMonthlyEUR
        # C/A are SLICE-level, deliberately not row-level. A row whose Realization reads 'Committed'
        # can still carry an Additional residual -- the divergence split books only the OVERLAP of the
        # model delta and the package-implied delta, leaving the rest unpackaged on the same row -- so
        # bucketing euros by the row's verdict would quietly move that residual into the sellable
        # number. Realization is the right key for a row COUNT and the wrong one for money.
        # The else is a CATCH-ALL on purpose, and deliberately the opposite shape to the three
        # population filters below (which spell out 'Assessed'/'Excluded'/'NotAssessed' so a future
        # fourth value fails the reconciliation pin loudly). Here loudness would be the wrong
        # instinct: an unrecognised bucket falling into Additional understates the sellable number
        # and asks a human to vet those euros, which is the safe direction, whereas the explicit
        # shape would drop them from BOTH totals and silently break X-Y=C+A. Committed is the
        # narrow, opt-in side because it is the only side that claims money is already packaged.
        foreach ($sl in @($r.Slices)) {
            if ($sl.Bucket -eq 'Committed') { $c += [decimal]$sl.MonthlyEUR } else { $a += [decimal]$sl.MonthlyEUR }
        }
    }
    $X = [decimal]($x * 12); $Y = [decimal]($y * 12); $C = [decimal]($c * 12); $A = [decimal]($a * 12)
    $Opp = [decimal]($X - $Y)

    # The three population filters are explicit and mutually exclusive by Build's own contract
    # (Population is only ever 'Assessed' / 'Excluded' / 'NotAssessed'). Deliberately NOT written as
    # "everything that is not Assessed or Excluded is NotAssessed": that would absorb a future fourth
    # value silently, where this shape lets the reconciliation pin fail loudly instead.
    $excluded    = @($all | Where-Object { $_.Population -eq 'Excluded' })
    $notAssessed = @($all | Where-Object { $_.Population -eq 'NotAssessed' })
    # Bucket order is sorted (biggest first, name as tie-break) rather than left at Group-Object's
    # input order: these rows are rendered on a customer tab by T3/T4, and an input-ordered table
    # would reshuffle itself between two runs of the same tenant. Sort-Object is NOT stable without
    # -Stable (PR #47's lesson), and the tie-break makes the order total either way.
    $bucketSort = @(@{ Expression = 'Count'; Descending = $true }, @{ Expression = 'Reason'; Descending = $false })
    $exBuckets = @($excluded | Group-Object ExclusionReason |
        ForEach-Object { [PSCustomObject]@{ Reason = $_.Name; Count = [int]$_.Count } } |
        Sort-Object -Stable -Property $bucketSort)
    $naBuckets = @($notAssessed | Group-Object NotAssessedReason |
        ForEach-Object { [PSCustomObject]@{ Reason = $_.Name; Count = [int]$_.Count } } |
        Sort-Object -Stable -Property $bucketSort)

    # Ideal-mix table over assessed users, grouped by (display tier, Teams position, family, target
    # SKU). TargetAnnualEUR sums the SAME authoritative TargetBaseMonthlyEUR that feeds Y, so the mix
    # column totals to Y across all rows instead of telling a second story about the same money.
    # PriceUnconfirmed carries Global Constraint 4 onto the table: an unpriced target is SHOWN with a
    # footnote, never given an invented price and never dropped.
    #
    # MoverCount / DeltaAnnualEUR (T3 Task 25) exist because UserCount and TargetAnnualEUR answer a
    # DIFFERENT question than the tab's cohort tiles ask. A rung can hold a user who is moving onto it
    # and a user who is already sitting on it (an E3 holder targeted at E1 groups with an E1 holder the
    # model validated), so "N users at this rung" is not "N candidates", and the rung's COST is not the
    # saving of getting there. Both new fields are per-ROW reads, never rung arithmetic:
    #   * MoverCount -- the target differs from what the user holds on ANY of the three axes the model
    #     can move: partnumber, ladder tier, Teams position. All three are checked, not just the
    #     partnumber: a no-Teams unbundle keeps the tier and a same-tier spelling change keeps the
    #     partnumber comparison honest only if the others are tested too. Every clamped row (the
    #     CorrectlySized/inversion arm included) reverted all three to current above, so it is NOT a
    #     mover by construction -- exactly the intended answer. A PRICE-GUARDED row IS one: the model
    #     deliberately keeps the identified move in the display fields, and the tab shows it under a
    #     "price unconfirmed" marker with a 0 delta rather than inventing the unpriced rung's saving.
    #   * DeltaAnnualEUR -- the sum of the rows' OWN DeltaBaseAnnualEUR (the clamped X_row - Y_row the
    #     model already computed). NO NEW MONEY IS COMPUTED HERE; this only re-groups it, which is why
    #     the column reconciles to OpportunityAnnualEUR to the cent for free (clamped, price-guarded
    #     and blocked rows each carry 0 on both sides). Never re-derive it from TargetAnnualEUR or from
    #     UserCount -- either would bill a validated user for a change they are not making.
    $mix = @($assessed | Group-Object -Property { "$($_.TargetTier)|$($_.TargetTeams)|$($_.Family)|$($_.TargetBaseSku)" } | ForEach-Object {
        $first = $_.Group[0]
        $grpMonthly = [decimal]0
        $grpDelta   = [decimal]0
        $movers     = 0
        $unconfirmed = $false
        foreach ($g in $_.Group) {
            $grpMonthly += [decimal]$g.TargetBaseMonthlyEUR
            $grpDelta   += [decimal]$g.DeltaBaseAnnualEUR
            if ($g.PriceGuarded) { $unconfirmed = $true }
            if (($g.TargetBaseSku -ne $g.CurrentBaseSku) -or
                ($g.TargetTier    -ne $g.CurrentTier)    -or
                ($g.TargetTeams   -ne $g.CurrentTeams)) { $movers++ }
        }
        [PSCustomObject]@{
            Tier              = $first.TargetTier
            TeamsPosition     = $first.TargetTeams
            Family            = $first.Family
            TargetSku         = $first.TargetBaseSku
            TargetSkuFriendly = (Resolve-SkuFriendlyName $first.TargetBaseSku)
            UserCount         = [int]$_.Count
            MoverCount        = [int]$movers
            TargetAnnualEUR   = [decimal]($grpMonthly * 12)
            DeltaAnnualEUR    = [decimal]$grpDelta
            PriceUnconfirmed  = [bool]$unconfirmed
        }
    } | Sort-Object -Stable -Property @(@{ Expression = 'UserCount'; Descending = $true }, @{ Expression = 'TargetSku'; Descending = $false }))

    # Family line (D4 Mixed): fires ONLY when the assessed users actually span more than one family.
    # Build derives each user's family from their OWN base tier, so on a Mixed tenant a Business
    # holder is answered on the Business ladder and an Enterprise holder on the Enterprise one --
    # this line is what tells the reader that is what happened. Printing "Mixed tenant" over a
    # single-family cohort would be a false statement about the customer's estate, so it stays empty.
    # A blank Family is dropped BEFORE the count test, not after: an empty group would otherwise both
    # render as the bare fragment "2 , 1 Enterprise" and let a genuinely single-family cohort trip the
    # "more than one family" gate. 'user(s)' is the repo's own form (sibling line below).
    $famParts = @($assessed | Group-Object Family | Sort-Object -Stable -Property Name |
        Where-Object { $_.Name } | ForEach-Object { "$($_.Count) $($_.Name)" })
    $familyLine = ''
    if ($famParts.Count -gt 1) {
        $familyLine = 'Mixed tenant -- ' + ($famParts -join ', ') + ' user(s) targeted on their own within-family ladder.'
    }

    # Consolidation line (D2): assessed users a package consolidates up or sideways while the usage
    # model still identifies a base downgrade. Counted off the IsD2Consolidation flag Build stamps,
    # never off a phantom realization -- a D2 tag is in no slice's RealizingTags.
    #
    # SLICE-AWARE ON PURPOSE, and the rendered clause is why. The sentence tells the customer their
    # downgrade candidates "appear under Additional", which is FALSE for a D2 row whose euros all sit
    # in Committed -- reachable whenever a D2 tag CO-OCCURS with a realizing tag that the plan booked
    # (a D2 tag is not exclusive), e.g. E3_TO_E1 + SUITE_INVERSION on the same user: the base slice is
    # realized by E3_TO_E1 and buckets Committed while IsD2Consolidation is still true. Counting tag
    # presence alone would point the reader at a bucket their money is not in. Requiring at least one
    # non-Committed slice makes every counted user one the sentence is actually true about.
    #
    # AMOUNT-AWARE for the same reason it is slice-aware: a slice can sit in Additional carrying
    # EUR 0.00 (a Teams-unbundle remainder priced at parity -- the divergence split cannot produce
    # one, its gate is strictly $committed -lt the slice amount), and pointing a reader at an
    # Additional column that shows them nothing is the same false promise in a smaller font. Only a
    # slice with money in it makes the sentence true.
    $d2count = @($assessed | Where-Object {
        $_.IsD2Consolidation -and @($_.Slices | Where-Object { $_.Bucket -ne 'Committed' -and [decimal]$_.MonthlyEUR -gt [decimal]0 }).Count -gt 0
    }).Count
    $consolidationLine = ''
    if ($d2count -gt 0) {
        $consolidationLine = "$d2count user(s) are packaged for a suite consolidation/upgrade -- their usage-based base downgrade candidates appear under Additional (review which applies)."
    }

    [PSCustomObject]@{
        CurrentBaseAnnualEUR = $X
        TargetBaseAnnualEUR  = $Y
        OpportunityAnnualEUR = $Opp
        CommittedAnnualEUR   = $C
        AdditionalAnnualEUR  = $A
        AssessedCount        = [int]$assessed.Count
        # CorrectlySized, NOT "price inversions". A genuine no-change row reaches the clamp with
        # ClampReason 'inversion' BY CONSTRUCTION (raw delta 0, no add-back), so counting the reason
        # code would report every validated user as a pricing anomaly. CorrectlySized is the field
        # that means what this counter claims.
        CorrectlySizedCount  = [int](@($assessed | Where-Object { $_.CorrectlySized }).Count)
        # T3-26: the inversion clamp's OTHER outcome -- a stay the A2 Teams-dependency force caused,
        # which used to be folded in above and reported as validated. Its own count, so the tab can
        # name it; Build sets CorrectlySized false on these rows, so the two counts never overlap.
        DependencyHeldCount  = [int](@($assessed | Where-Object { $_.DependencyHeld }).Count)
        # The other clamp arm: the move exists but retaining the stripped compliance add-on eats it.
        OffsetByComplianceCount = [int](@($assessed | Where-Object { $_.ClampReason -eq 'addback' }).Count)
        PriceGuardedCount    = [int](@($assessed | Where-Object { $_.PriceGuarded }).Count)
        # Accuracy fold: rows a Task 13b safety floor held at current. Read off Blocked -- never off
        # BlockCodes being non-empty (a DISCLOSURE-only code fires on rows that are not blocked at
        # all), and never treat an EMPTY BlockCodes on a kept-current row as "no risks found".
        BlockedCount         = [int](@($assessed | Where-Object { $_.Blocked }).Count)
        # A QUALIFIER on BlockedCount, NOT a sixth partition state: every row counted here is
        # already counted above, so the five-way partition (movers + CorrectlySized +
        # DependencyHeld + Blocked + OffsetByCompliance == AssessedCount) is untouched. It exists
        # because "the usage was not measured this run" reads as a hiccup a re-run would clear, and
        # for an on-premises mailbox it is not one -- Graph's usage reports cannot see that mailbox
        # at all. Gated on Blocked as well as the flag: a mover who happens to hold an on-premises
        # mailbox is not part of the sentence this count feeds.
        BlockedOnPremMailboxCount = [int](@($assessed | Where-Object { $_.Blocked -and $_.MailboxOnPrem }).Count)
        ExcludedCount        = [int]$excluded.Count
        NotAssessedCount     = [int]$notAssessed.Count
        ExcludedBuckets      = $exBuckets
        NotAssessedBuckets   = $naBuckets
        MixRows              = $mix
        FamilyLine           = $familyLine
        ConsolidationLine    = $consolidationLine
        Disclaimer           = $Disclaimer
        MoneyBasis           = 'BaseLicenseOnly'
        # MailboxOnPrem is dropped HERE, the one place the cohort becomes payload. It is a
        # Build-internal read that BlockedOnPremMailboxCount above has already consumed, and Users[]
        # is serialized into both the real dashboard and the share-safe demo file -- where every
        # field name is reviewed by an allow-list (tests/RemediationPlanHtml.Tests.ps1) precisely so
        # a new per-user field cannot ship unnoticed. Nothing renders it, so nothing should carry it.
        # Select-Object -ExcludeProperty (the same idiom M365-RemediationDoc.ps1 uses to drop Users)
        # preserves property ORDER and value TYPES -- a hashtable rebuild would reorder and a JSON
        # round-trip would retype every decimal. The @() wrap keeps the empty-input contract: a real
        # empty array, never $null, because T3/T4 iterate this directly.
        # The projection is SHALLOW by design: each emitted record is a new object, but its nested
        # Slices are the SAME references the source record holds, so no consumer may mutate them in
        # place -- that would reach back into the caller's own -Rows records.
        Users                = @($all | Select-Object -ExcludeProperty MailboxOnPrem)
    }
}

Export-ModuleMember -Function @(
    'Build-TargetLicenseModel',
    'Get-TargetLicenseAggregate',
    # T2b Task 23: the engine calls this to classify the tenant ONCE per plan, before the per-user
    # loop. Exported rather than re-derived in RemediationEngine -- a second copy of the family +
    # 250-seat arbitrage logic is exactly the drift this module exists to prevent. Its own header
    # notes the SkuRows-loaded precondition it hands to that caller.
    'Get-TargetTenantContext'
)
