#Requires -PSEdition Core
# ========================================================
# M365 License Optimization Assessment
# Version : 1.1.0
# Author  : Bruno Vijverman
# Reads the CSV output from M365-LOA.ps1
# and generates a standalone HTML heatmap dashboard.
# ========================================================

<#
.SYNOPSIS
    Generates an interactive HTML heatmap dashboard from M365 License Optimization report output.

.DESCRIPTION
    Reads the CSV files produced by M365-LOA.ps1 and creates a
    self-contained HTML file with three visual views:
      1. Potential Savings by User -- quick-win tiles + sortable user table with recommendation popup
      2. Potential Savings by SKU  -- horizontal bar chart of waste per license type
      3. Over/Under-Licensed -- per-user workload capability matrix

.PARAMETER OutputFolder
    Folder containing the M365_LicenseOptimization_*.csv files. Defaults to .\output

.PARAMETER ReportCsv
    Full path to a specific M365_LicenseOptimization_*.csv file. Defaults to the newest one in OutputFolder. Every other input
    (executive summary, licensing groups, Copilot trend, SKU inventory) is read only from the SAME run, beside this file: the
    file named with the same run stamp. A section whose file that run did not write is left out. A report whose name carries no
    run stamp reads only the files passed explicitly.

.PARAMETER SummaryCsv
    Full path to a specific M365_ExecutiveSummary_*.csv file. It must exist, and may not belong to another run than ReportCsv.

.PARAMETER HtmlOutput
    Path for the generated HTML file.

.PARAMETER ReportPeriod
    The audit's Graph report window token (e.g. D30/D90/D180), matching Invoke-M365LOA.ps1's own -ReportPeriod.
    Drives the Copilot Adoption tab's window labels (e.g. "Ever used (30d)") so they never claim 90d on a
    non-default run. Defaults to D90 (this script's historical implicit assumption).

.EXAMPLE
    .\postprocess\M365-Heatmap.ps1
    .\postprocess\M365-Heatmap.ps1 -OutputFolder "C:\Reports\Contoso"
#>

[CmdletBinding()]
param(
    [string]$OutputFolder = ".\output",
    [string]$ReportCsv   = "",
    [string]$SummaryCsv  = "",
    [string]$HtmlOutput  = "",
    [string]$ReportPeriod = "D90",
    [hashtable]$ReportSnapshot
)

# PowerShell 7.7 or later only (README, Requirements). On .NET 11 a double converts to a decimal exactly, so a money figure
# that passes through a double reads differently below 7.7, and the suite runs on 7.7 alone. First, before anything runs.
if ($PSVersionTable.PSVersion -lt [version]'7.7') {
    throw "M365-Heatmap.ps1 needs PowerShell 7.7 or later, and this is PowerShell $($PSVersionTable.PSVersion). Install PowerShell 7.7 from Microsoft (https://learn.microsoft.com/powershell/scripting/install/installing-powershell-on-windows) and start the script with pwsh, not powershell.exe."
}

Set-StrictMode -Version 2

# HTML-escape a value before it is interpolated into the report markup on the PowerShell
# side. The JS layer already escapes every dynamically rendered field via escHtml(), but
# values spliced into the here-string by PowerShell (e.g. the tenant display name) bypass
# that path -- without this an angle bracket or '&' in the tenant name would break the
# layout, and a crafted name could inject markup into a report that gets emailed onward.
function ConvertTo-HtmlSafe {
    param([string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    return ($Text -replace '&', '&amp;' -replace '<', '&lt;' -replace '>', '&gt;' -replace '"', '&quot;' -replace "'", '&#39;')
}

# ── Resolve input files ──────────────────────────────────────────────────────
# This script lives in postprocess/; the repository resources it uses (modules, data, assets) are under the repository root.
$repoRoot = Split-Path -Parent $PSScriptRoot
# Helpers carries the run-identity readers (Resolve-LoaRunCompanion). No -Force: in the orchestrator this reuses the caller's
# instance, so its initialized run logger stays active.
if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
    Import-LoaMemoryModule 'modules/Helpers.psm1'
} else {
    Import-Module "$repoRoot\modules\Helpers.psm1" -DisableNameChecking
}

if (-not $ReportCsv) {
    $candidates = @(Get-ChildItem -LiteralPath $OutputFolder -Filter "M365_LicenseOptimization_*.csv" -ErrorAction SilentlyContinue |
                    Where-Object { $_.Name -notmatch "SkuInventory|ServicePlan" } |
                    Sort-Object LastWriteTime -Descending)
    if (-not $candidates) {
        Write-Error "No M365_LicenseOptimization_*.csv found in '$OutputFolder'. Use -ReportCsv to specify a file."
        exit 1
    }
    $ReportCsv = $candidates[0].FullName
}

if (-not (Test-Path -LiteralPath $ReportCsv -PathType Leaf)) {
    Write-Error "Report CSV not found: $ReportCsv"
    exit 1
}
$ReportCsv = (Resolve-Path -LiteralPath $ReportCsv).ProviderPath

# Every other input belongs to the SAME run as the report: an exact file name beside it, never the newest file of a folder
# that may hold other runs (or another customer's). A missing optional file leaves its section out.
if ($SummaryCsv) {
    if (-not (Test-Path -LiteralPath $SummaryCsv -PathType Leaf)) { throw "Summary CSV not found: $SummaryCsv" }
    $reportStamp = Get-LoaRunStamp -Path $ReportCsv
    $summaryStamp = Get-LoaRunStamp -Path $SummaryCsv
    if ($reportStamp -and $summaryStamp -and $reportStamp -ne $summaryStamp) {
        throw "The summary CSV belongs to run $summaryStamp and the report CSV to run $reportStamp. Pass the summary of the same run, or leave -SummaryCsv out."
    }
} else {
    $SummaryCsv = Resolve-LoaRunCompanion -AnchorPath $ReportCsv -Prefix 'M365_ExecutiveSummary' -Extension 'csv'
}
if (-not (Get-LoaRunStamp -Path $ReportCsv) -and $env:LOA_OUTPUT_PROFILE -ne 'Secure') {
    Write-Host "  The report name carries no run stamp: only the files passed explicitly are read with it." -ForegroundColor DarkGray
}

if (-not $HtmlOutput) {
    $base = [System.IO.Path]::GetFileNameWithoutExtension($ReportCsv) -replace '^M365_LicenseOptimization_', ''
    $HtmlOutput = Join-Path (Split-Path $ReportCsv) "M365_OptimizationHeatmap_$base.html"
}

if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
    Write-Verbose -Message "Reading report : $ReportCsv"
    if ($SummaryCsv) { Write-Verbose -Message "Reading summary: $SummaryCsv" }
} else {
    Write-Host "Reading report : $ReportCsv" -ForegroundColor Cyan
    if ($SummaryCsv) { Write-Host "Reading summary: $SummaryCsv" -ForegroundColor Cyan }
}

# ── Load CSVs ────────────────────────────────────────────────────────────────
$rows = @(Import-Csv -LiteralPath $ReportCsv -Encoding UTF8)
if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
    Write-Verbose -Message "  Loaded $($rows.Count) user rows"
} else {
    Write-Host "  Loaded $($rows.Count) user rows" -ForegroundColor Gray
}

$summaryRows = @()
if ($SummaryCsv) {
    $summaryRows = @(Import-Csv -LiteralPath $SummaryCsv -Encoding UTF8)
}

# ── License Groups CSV of this run ───────────────────────────────────────────
$groupRows = @()
$groupsCsv = Resolve-LoaRunCompanion -AnchorPath $ReportCsv -Prefix 'M365_LicenseGroups' -Extension 'csv'
if ($groupsCsv) {
    $groupRows = @(Import-Csv -LiteralPath $groupsCsv -Encoding UTF8)
    if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
        Write-Verbose -Message "  Loaded $($groupRows.Count) licensing group(s)"
    } else {
        Write-Host "  Loaded $($groupRows.Count) licensing group(s)" -ForegroundColor Gray
    }
}

# ── Copilot Adoption Trend CSV of this run ───────────────────────────────────
$copilotTrendRows = @()
$copilotTrendCsv = Resolve-LoaRunCompanion -AnchorPath $ReportCsv -Prefix 'M365_CopilotTrend' -Extension 'csv'
if ($copilotTrendCsv) {
    $copilotTrendRows = @(Import-Csv -LiteralPath $copilotTrendCsv -Encoding UTF8)
    if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
        Write-Verbose -Message "  Loaded $($copilotTrendRows.Count) day(s) of Copilot adoption trend"
    } else {
        Write-Host "  Loaded $($copilotTrendRows.Count) day(s) of Copilot adoption trend" -ForegroundColor Gray
    }
}

# ── SKU Inventory CSV of this run (group table context + License Inventory tab) ──
# The same run as the selected $ReportCsv, never another run's: the License Inventory tab renders the whole estate and its
# headline cost figures, so a borrowed inventory would print another run's money (cubic PR #73 review).
$skuInvLookup = @{}
$skuInvRows = @()
$skuInvCsv = Resolve-LoaRunCompanion -AnchorPath $ReportCsv -Prefix 'M365_SkuInventory' -Extension 'csv'
if ($skuInvCsv) {
    $skuInvRows = @(Import-Csv -LiteralPath $skuInvCsv -Encoding UTF8)
    foreach ($si in $skuInvRows) {
        $skuInvLookup[$si.'SkuPartNumber'] = [PSCustomObject]@{
            Total    = [int]($si.'Total' -replace '\D','')
            Consumed = [int]($si.'ConsumedUnits' -replace '\D','')
        }
    }
    if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
        Write-Verbose -Message "  Loaded $($skuInvRows.Count) SKU inventory row(s)"
    } else {
        Write-Host "  Loaded $($skuInvRows.Count) SKU inventory row(s)" -ForegroundColor Gray
    }
}

# ── Report-period-derived window labels -- computed early (right after $ReportPeriod
# is available) so both the disclaimer ticker below and the later Copilot Adoption tab /
# Assessment Guide modal consumers share a single derivation (guide-content-refresh
# Task 4: moved up from just before $jsTopUsers so $disclaimer4 can reuse $usagePeriodDays
# instead of a third parallel derivation -- KEEP IN SYNC, do not re-derive elsewhere).
# Uses the repo's period-label idiom (a single day-count -match on the D-token, else
# fall back to 90) so "Ever used (Nd)" etc. never claims 90d on a non-default run.
# These labels cover the
# -ReportPeriod-scoped usage reports ONLY -- Cloud PC hours are deliberately window-less
# since BF-172 (the Cloud PC report follows no window this tool chooses).
$reportPeriodDays = if ($ReportPeriod -match '^[Dd](\d+)$') { $Matches[1] } else { "90" }
$copilotPeriodLabel = "${reportPeriodDays}d"
# Full prose fragment ("within the reporting window (N days)") for the Workload Usage
# Matrix legend and (Task 4) the usage-window disclaimer, which need a sentence fragment
# rather than a compact "Nd" label. Falls back to 90 days for an unrecognized token,
# matching the same idiom.
$usagePeriodDays = $reportPeriodDays
$usagePeriodText = "within the reporting window ($usagePeriodDays days)"

# ── Disclaimer text (hardcoded -- not tenant-specific) ────────────────────────
$disclaimer1 = 'All cost figures are indicative estimates based on public Microsoft list prices. -- Actual costs may differ due to EA/CSP/volume pricing.'
$disclaimer2 = 'Cloud PC analytics use a Microsoft Graph beta endpoint. -- Data may be incomplete or unavailable on some tenants.'
$disclaimer3 = 'All findings are advisory. -- Validate each assessment with the affected user or team before making license changes.'
$disclaimer4 = "Usage data is based on the last $usagePeriodDays days of Microsoft 365 activity reports. -- Users on leave or seasonal workers may appear as dormant or inactive in the assessment."

# ── Helper: parse EUR amount ─────────────────────────────────────────────────
# Handles both European (16560,0 / 1.234,56) and standard (1,234.56) formats
function Parse-Decimal([string]$s, [switch]$Strict) {
    $s = ($s -replace '[\u20AC ]','').Trim()
    if (-not $s) { return [decimal]0 }
    $v = [decimal]0
    # -Strict (a unit price): a cell that holds digits but is no amount throws. One without digits (blank, N/A) is 0, no price.
    if ($Strict -and $s -match '\d' -and $s -notmatch '^-?(?:\d+(?:[.,]\d+)?|\d{1,3}(?:,\d{3})+\.\d+|\d{1,3}(?:\.\d{3})+,\d+)$') {
        throw "The license inventory has a unit price that cannot be read. Check the 'Monthly Unit Price (EUR)' column of the M365_SkuInventory file."
    }
    # European format: a single comma is the decimal separator, whatever number of digits follows it (e.g. "16560,0",
    # "1.234,56" or the unit price "12,125": Export-Csv writes a decimal in the machine's culture and never groups its digits),
    # optional leading minus -- KEEP IN SYNC with ConvertTo-RemDecimal (RemediationEngine.psm1),
    # which is negative-aware; without -? a value like "-114,96" fell through and lost its
    # decimal comma (parsed as -11496, a 100x error). (audit #10)
    if ($s -match '^-?[\d.]+,\d+$') {
        $s2 = $s -replace '\.','' -replace ',','.'
        if ([decimal]::TryParse($s2,[System.Globalization.NumberStyles]::Any,
            [System.Globalization.CultureInfo]::InvariantCulture,[ref]$v)) { return $v }
    }
    # Standard format: commas are thousands separators
    $s = $s -replace ',',''
    if ([decimal]::TryParse($s,[System.Globalization.NumberStyles]::Any,
        [System.Globalization.CultureInfo]::InvariantCulture,[ref]$v)) { return $v }
    return [decimal]0
}

# ── Savings & compliance cost are now read directly from CSV columns ──────────
# 'Estimated Annual Savings (EUR)' and 'Estimated Compliance Cost (EUR)' are pre-computed
# by M365-LOA.ps1 per user. This eliminates fragile regex extraction from recommendation text.
# The deprecated functions below are retained only for backward compatibility with older CSVs
# that lack the new columns -- in that case, the heatmap falls back to €0 (safe default).

function _DEPRECATED_Get-EstimatedSavings([string]$category,[decimal]$annualCost,[string]$recommendation) {
    # Tier 1 categories normally return full annual cost (license removal).
    # Exception: right-sized NO ACTIVITY recs contain "Potential savings: €X.XX/yr"
    # instead of "Annual cost" -- use the net savings, not the full license cost.
    # IMPORTANT: Only check the PRIMARY recommendation segment (before the first pipe)
    # to avoid secondary recs (e.g. E5 VOICE REVIEW) overriding the full savings.
    # Also promote to Tier 1 when the rec contains a secondary Tier-1 tag (e.g. DORMANT)
    # that indicates the full license is reclaimable, even if the primary category is
    # more specific (e.g. "Dormant Cloud PC" with secondary "DORMANT -- ...").
    $isTier1 = $tier1.Contains($category) -or
               ($recommendation -match '(^|\| )(DORMANT|DISABLED ACCOUNT|DISABLED SHARED|NO ACTIVITY|NEVER SIGNED IN) -')
    if ($isTier1) {
        $primarySegment = ($recommendation -split '\|')[0]
        if ($primarySegment -match 'Potential savings:.*\u20AC([\d.,]+)/yr') {
            return Parse-Decimal $Matches[1]
        }
        return $annualCost
    }
    # Strip LICENSING CHECK segments -- those amounts are compliance costs (licenses
    # to ADD), not savings. Without this, a Room/Equipment or other non-cost category
    # with LICENSING CHECK findings would show compliance cost as "savings".
    $recForSavings = $recommendation -replace 'LICENSING CHECK[^|]*', ''
    [decimal]$total = 0
    # Pattern 1: explicit /yr amounts  (e.g. "Saves\u20AC3,20/mo (\u20AC38,40/yr)")
    foreach ($m in [regex]::Matches($recForSavings, '\u20AC([\d.,]+)/yr')) {
        $total += Parse-Decimal $m.Groups[1].Value
    }
    # Pattern 2: Annual waste / overlap cost / savings without /yr suffix
    # Covers: "Annual waste: €X.XX" (A La Carte), "Annual overlap cost: €X.XX" (Duplicate Coverage),
    #          "Annual savings: €X.XX" (AI Add-On Overlap, PBI Pro Review, Archive, etc.)
    foreach ($m in [regex]::Matches($recForSavings, 'Annual (?:waste|overlap cost|savings): \u20AC([\d.,]+)')) {
        $total += Parse-Decimal $m.Groups[1].Value
    }
    # Pattern 3: "Annual cost: €X.XX" (no /yr suffix) -- ONLY from item-specific tags.
    # Tags like DORMANT, AUTOMATION ACCOUNT, NEVER SIGNED IN cite the full user license
    # cost for context -- these are NOT independent savings. Only these tags cite a specific
    # add-on/subscription cost that represents genuine additional savings:
    $itemCostTags = 'INACTIVE ADD-ON|DORMANT CLOUD PC|CLOUD PC REVIEW|WINDOWS LICENSE REVIEW|FORWARDING MAILBOX REVIEW'
    foreach ($m in [regex]::Matches($recForSavings, "(?:^|\| )\s*(?:$itemCostTags)[^|]*Annual cost: \u20AC([\d.,]+)")) {
        $total += Parse-Decimal $m.Groups[1].Value
    }
    return $total
}

# ── Per-user compliance cost estimation (€ amounts inside LICENSING CHECK segments) ──
function Get-EstimatedComplianceCost([string]$recommendation) {
    [decimal]$total = 0
    foreach ($m in [regex]::Matches($recommendation, 'LICENSING CHECK[^|]*')) {
        foreach ($yr in [regex]::Matches($m.Value, '\u20AC([\d.,]+)/yr')) {
            $total += Parse-Decimal $yr.Groups[1].Value
        }
    }
    # Shared mailbox MDO compliance: when a shared mailbox is in scope of MDO policies,
    # the MDO P1 add-on cost is a compliance requirement (not optional savings).
    # The cost is embedded in SHARED MAILBOX / DISABLED SHARED MAILBOX segments.
    foreach ($m in [regex]::Matches($recommendation, '(?:DISABLED )?SHARED MAILBOX[^|]*Defender for Office[^|]*')) {
        foreach ($yr in [regex]::Matches($m.Value, '\u20AC([\d.,]+)/yr')) {
            $total += Parse-Decimal $yr.Groups[1].Value
        }
    }
    return $total
}

# ── Build per-user heatmap data ───────────────────────────────────────────────
if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
    Write-Verbose -Message "  Processing users..."
} else {
    Write-Host "  Processing users..." -ForegroundColor Gray
}
# ── Tag → display name mapping (for secondary tag bubbles) ───────────────────
# Maps rec.Tag values from the 'All Tags' CSV column to friendly display names.
if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
    Import-LoaMemoryModule 'modules/TagDisplay.psm1'
} else {
    Import-Module "$repoRoot\modules\TagDisplay.psm1" -Force -DisableNameChecking
}
$auditDate = Get-LoaReportAuditDate -ReportCsv $ReportCsv
$_tagDisplayMap = (Get-LoaTagDisplay).DisplayMap
# Route gate (PR A 2026-07-24, task A3, items 19a/23): bound here, ahead of the tile-build
# loop (its $route lookup) that consumes it, next to the existing DisplayMap binding. A second
# Get-LoaTagDisplay call exists later (the $_td block, feeds the JS route-choice badge) --
# that one runs AFTER the tile build and is left untouched.
$_tagRouteMap = (Get-LoaTagDisplay).RouteMap

# ── The assessable-row set: SINGLE SOURCE OF TRUTH for every assessment view ──
# One filtered set with FIVE consumers, all of which must read it and none of which may
# re-derive its own filter from the raw $rows:
#   1. $userData          -- the USERS embed, by-user table, dept/category filters, matrix
#   2. $liveCategories    -- which categories enter the tile grid at all
#   3. $_tagToRows        -- the tag index behind every tile's secondary membership
#   4. $_catToFirstTags   -- which tags each category auto-tile claims as its own (BF-141)
#   5. $primaryMatched    -- the tile-counting loop's primary (money-bearing) membership
# These previously filtered independently -- $userData here, tiles against the raw $rows --
# so a row dropped from one but not the other made a tile advertise N users and list fewer
# on click. Deriving them all from this set means badge and drill-down are structurally
# incapable of disagreeing.
#
# Excluded:
#   1. No Findings / blank / Unlicensed -- nothing to assess.
#   2. A PURE 'Copilot Active' row (its own savings are always 0, AND it carries no secondary
#      savings or compliance cost). Presentation decision 2026-07-28: that is adoption
#      telemetry, not an assessment, and it renders on the Copilot Adoption tab only. A
#      Copilot-Active row carrying secondary money STAYS (audit #4/gap6: those euros must
#      remain traceable in the assessment views).
#
# Deliberately NOT applied to the spend/pool KPIs or the Copilot tab -- those aggregate over
# all $rows by design (a pure row contributes 0 to both money KPIs anyway).
$assessableRows = @($rows | Where-Object {
    if ($ReportSnapshot -and $ReportSnapshot.ContainsKey('DisplayIds')) {
        return $ReportSnapshot.DisplayIds.ContainsKey(([string]$_.'User Principal Name').Trim())
    }
    $_cat = $_.'Assessment Category'
    if ($_cat -eq 'No Findings' -or $_cat -eq '' -or $_cat -eq 'Unlicensed') { return $false }
    if ($_cat -eq 'Copilot Active') {
        $_sav  = if ($_.'Estimated Annual Savings (EUR)')  { Parse-Decimal $_.'Estimated Annual Savings (EUR)' }  else { [decimal]0 }
        $_comp = if ($_.'Estimated Compliance Cost (EUR)') { Parse-Decimal $_.'Estimated Compliance Cost (EUR)' } else { [decimal]0 }
        if ($_sav -eq 0 -and $_comp -eq 0) { return $false }
    }
    return $true
})

$hasAssessmentDisplay = $rows.Count -gt 0 -and $rows[0].PSObject.Properties['Assessment Summary'] -and $rows[0].PSObject.Properties['Assessment Details']
$userData = foreach ($r in $assessableRows) {
    $cat  = $r.'Assessment Category'
    $cost = Parse-Decimal $r.'Annual License Cost (EUR)'
    $rec  = $r.'Assessment'
    $savings  = if ($r.'Estimated Annual Savings (EUR)') { Parse-Decimal $r.'Estimated Annual Savings (EUR)' } else { [decimal]0 }
    $compCost = if ($r.'Estimated Compliance Cost (EUR)') { Parse-Decimal $r.'Estimated Compliance Cost (EUR)' } else { [decimal]0 }

    # Extract secondary categories from 'All Tags' column (structured tag data)
    # 'Copilot Active' is excluded as a SECONDARY chip (presentation decision 2026-07-28):
    # adoption telemetry belongs on the Copilot Adoption tab, not as a bubble on someone
    # else's finding. It stays available as a PRIMARY category ($cat), which is why the
    # exclusion sits here and not in the tag map itself. RawTags below is untouched -- it
    # must stay 1:1 with the rec segments for formatRec's label rendering.
    # The excluded label is read back out of $_tagDisplayMap rather than written as a literal,
    # so it tracks TagDisplay.psm1's DisplayMap if that label is ever reworded.
    $secondaryCats = @()
    $allTagsRaw = $r.'All Tags'
    if ($allTagsRaw) {
        $tagList = @($allTagsRaw -split '\s*;\s*' | Where-Object { $_ })
        # Unlicensed CA Scope / Shared Mailbox Compliance already name the scope
        # finding. DisplayMap still maps CA/PIM/MDO/risk tags to 'Licensing
        # Compliance Gap', which would put a P1-buy chip on those rows.
        $gapLabel = $_tagDisplayMap['CA_COMPLIANCE']
        $scopeCats = @('Unlicensed CA Scope','Shared Mailbox Compliance')
        foreach ($tag in $tagList) {
            $mapped = if ($_tagDisplayMap.ContainsKey($tag)) { $_tagDisplayMap[$tag] } else { $null }
            if ($mapped -and $mapped -ne $cat -and $mapped -ne $_tagDisplayMap['COPILOT_ACTIVE'] -and -not ($scopeCats -contains $cat -and $mapped -eq $gapLabel) -and $mapped -notin $secondaryCats) {
                $secondaryCats += $mapped
            }
        }
    }

    # Raw tags for formatRec label rendering (1:1 with pipe-separated rec segments)
    $rawTagArr = if ($allTagsRaw) { @($allTagsRaw -split '\s*;\s*' | Where-Object { $_ }) } else { @() }

    # Register item 59 (owner decisions 102 and 107): how many of this account's findings booked a saving, read off the row's own
    # record. 'Savings Breakdown' holds one TAG=amount pair for each finding that booked above zero. $null where the export has
    # no such column (an older export): the popup then says nothing about overlap.
    $savingFindings = if ($r.PSObject.Properties['Savings Breakdown']) {
        @("$($r.'Savings Breakdown')" -split ';' | Where-Object {
            $pair = $_ -split '=', 2
            $booked = [decimal]0
            $pair.Count -eq 2 -and $pair[0].Trim() -and [decimal]::TryParse($pair[1].Trim(), [System.Globalization.NumberStyles]::Number, [cultureinfo]::InvariantCulture, [ref]$booked) -and $booked -gt 0
        }).Count
    } else { $null }

    # Display rows PR 2 (owner decision 2026-11-09): the account's own tier (CSV column 95, the winning card's Tier, '' when
    # absent) and its PRIMARY tag resolved against its own category -- the same Get-LoaPrimaryTag -Category reading
    # SummaryEngine's display rows use -- so the drill-down allocates each account exactly as the tiles and the executive
    # summary do instead of re-deriving a primary from tag order.
    $rowTier = if ($r.PSObject.Properties['Assessment Tier']) { "$($r.'Assessment Tier')".Trim() } else { '' }
    $rowPrimary = Get-LoaPrimaryTag -AllTags "$allTagsRaw" -Category "$cat"

    $account = [ordered]@{
        UPN      = $r.'User Principal Name'
        Name     = $r.'Display Name'
        Dept     = if ($r.'Department') { $r.'Department' } else { '(No Department)' }
        Cost     = [math]::Round($cost, 2)
        Savings  = [math]::Round($savings, 2)
        CompCost = [math]::Round($compCost, 2)
        Category = $cat
        Tier     = $rowTier
        Primary  = $rowPrimary
        Tags     = $secondaryCats
        RawTags  = $rawTagArr
        SavingFindings = $savingFindings
        Licenses = Format-LoaLicenseList $r.'Assigned Licenses' $r.PSObject.Properties['License Friendly Names']?.Value
        Unlicensed = ("$($r.'Assigned Licenses')" -eq '[UNLICENSED]' -or "$($r.'Assigned Licenses')" -eq '[NOT IN DIRECTORY]')
        Rec      = $rec
        AdminPriv = if ($r.'Admin Privilege Level') { $r.'Admin Privilege Level' } else { '' }
        CpApps   = if ($r.'Copilot Active Apps') { $r.'Copilot Active Apps' } else { '' }
        Conf     = if ($r.'Assessment Confidence') { $r.'Assessment Confidence' } else { '' }
        # CSV columns 100-103 (Power BI activity evidence). Property-guarded exactly like
        # MbxLoc below: a pre-PR-A CSV carries none of these columns and StrictMode 2 would
        # throw on a bare read. THREE states reach the modal and only one of them may render:
        # '' (the columns are absent) and 'Unmeasured' (the Power BI activity log was never
        # collected) are NOT the measured 'None'/0 verdict -- the modal section hides itself
        # on both, so an absent collection can never read as "no activity recorded".
        PbiRole    = if ($r.PSObject.Properties['Power BI Role'] -and $r.'Power BI Role') { $r.'Power BI Role' } else { '' }
        # IsNullOrWhiteSpace, not truthiness: this cell carries a MEASURED ZERO ('0') on an
        # account the log was read for and has no row in, and that zero is the evidence --
        # dropping it would leave the section stating a role with no count behind it.
        PbiEvents  = if ($r.PSObject.Properties['Power BI Events'] -and -not [string]::IsNullOrWhiteSpace([string]$r.'Power BI Events')) { "$($r.'Power BI Events')" } else { '' }
        PbiLast    = if ($r.PSObject.Properties['Power BI Last Activity'] -and $r.'Power BI Last Activity') { $r.'Power BI Last Activity' } else { '' }
        PbiClients = if ($r.PSObject.Properties['Power BI Clients'] -and $r.'Power BI Clients') { $r.'Power BI Clients' } else { '' }
        # CSV column 104 (spec D item D3): does the ACCOUNT hold Power BI Pro rights --
        # 'Yes' | 'No' | 'Unknown'. Property-guarded like the four above (a pre-D3 CSV has no
        # such column and StrictMode 2 would throw on a bare read). This is a LICENCE fact,
        # and it is the one that makes a measured absence mean something: 'None' with 0 events
        # is evidence about a Pro HOLDER and noise about an account holding no Power BI.
        PbiEntitlement = if ($r.PSObject.Properties['Power BI Entitlement'] -and $r.'Power BI Entitlement') { $r.'Power BI Entitlement' } else { '' }
    }
    if ($hasAssessmentDisplay) {
        $account.AssessmentSummary = $r.'Assessment Summary'
        $account.AssessmentDetails = $r.'Assessment Details'
    }
    if ($r.PSObject.Properties['License Errors']?.Value) {
        foreach ($field in 'Rec','AssessmentSummary','AssessmentDetails') {
            if ($account[$field]) { $account[$field] = Format-LoaLicenseErrorEvidence $account[$field] $r.'License Errors' }
        }
    }
    [pscustomobject]$account
}
$userData = @($userData)
if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
    Write-Verbose -Message "  $($userData.Count) users with savings opportunities"
} else {
    Write-Host "  $($userData.Count) users with savings opportunities" -ForegroundColor Gray
}

# ── SKU waste rollup ──────────────────────────────────────────────────────────
# Categories where savings are attributable to a specific SKU family, not the full portfolio.
# For these, attribute 100% to matching SKUs; fall back to equal split if no match.
$categorySkuPattern = @{
    # CPC-specific savings → Windows 365 / Cloud PC SKUs only
    'Dormant Cloud PC'       = '(?i)Windows 365|Cloud PC'
    'Cloud PC Review'        = '(?i)Windows 365|Cloud PC'
    # Copilot savings → Copilot SKU only
    'Copilot Reclaim'        = '(?i)Copilot'
    # Add-on savings → specific add-on SKU only
    'Inactive Add-On'        = '(?i)Visio|Project|Planner|Power BI|Teams Premium'
    'Inactive Add-On Review' = '(?i)Visio|Project|Planner|Power BI|Teams Premium'
    'Premium Add-On Review'  = '(?i)Visio|Project|Planner|Power BI|Teams Premium'
    # 026 flags an interactive add-on (Copilot/Visio/Power BI/Project) on a non-human account;
    # attribute the reclaim to that specific add-on SKU, not split across the account's licenses.
    'Non-Human Add-On'       = '(?i)Copilot|Visio|Project|Power BI'
    # Duplicate/overlap savings → M365/O365/standalone product SKUs (not CPC)
    'Duplicate Coverage'     = '(?i)Microsoft 365|Office 365|Business|Exchange|SharePoint|Visio|Project|Power BI|Entra|Intune|Defender|Teams Premium'
    'Duplicate Assignment'   = '(?i)Microsoft 365|Office 365|Business|Exchange|SharePoint|Visio|Project|Power BI|Entra|Intune|Defender|Teams Premium'
    # Suite-specific savings → M365/O365 suite SKUs only (not CPC, not add-ons)
    'Inactive Teams Entitlement' = '(?i)Microsoft 365|Office 365|Business'
    'Inactive Audio Conferencing' = '(?i)Microsoft 365 E5|Office 365 E5'
    'E5 Voice Review'             = '(?i)Microsoft 365 E5|Office 365 E5'
    'Frontline Candidate'    = '(?i)Microsoft 365|Office 365|Business'
    'Frontline Right-Sizing' = '(?i)Microsoft 365|Office 365|Business'
    'Frontline Downgrade'    = '(?i)Office 365 E1|Business Basic|Microsoft 365 F|Office 365 F'
    'Frontline Rescue'       = '(?i)Microsoft 365|Office 365|Business|Exchange'
    'Teams Unbundling'       = '(?i)Microsoft 365|Office 365|Business'
    'Shelfware'              = '(?i)Visio|Project|Planner|Power BI|Teams Premium'
    'EXO Plan 2 Downgrade'   = '(?i)Exchange'
    'Web-Only Mailbox'       = '(?i)Exchange'
}
$skuRollup = @{}
foreach ($u in $userData) {
    $allLicenses = @($u.Licenses -split ';' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    # Only attribute waste to paid SKUs -- free/zero-cost licenses don't contribute to savings
    $licenses = @($allLicenses | Where-Object { $_ -notmatch '(?i)\bFree\b|\bTrial\b|\bDeveloper\b|\bExploratory\b|\bAdhoc\b|\bCredits\b|\bResource Account\b|\bClipchamp\b|\bTeams Rooms Basic\b' })
    if (-not $licenses) { $licenses = $allLicenses }  # fallback if all are free
    if (-not $licenses) { $licenses = @('Unknown') }
    # Targeted SKU attribution: for categories with savings tied to a specific product,
    # attribute 100% to matching SKUs only; fall back to equal split if no match
    $targetLicenses = $licenses
    if ($categorySkuPattern.ContainsKey($u.Category)) {
        $matched = @($licenses | Where-Object { $_ -match $categorySkuPattern[$u.Category] })
        if ($matched) { $targetLicenses = $matched }
    }
    $share = [math]::Round($u.Savings / $targetLicenses.Count, 2)
    if ($share -le 0) { continue }
    foreach ($lic in $targetLicenses) {
        if (-not $skuRollup.ContainsKey($lic)) {
            $skuRollup[$lic] = @{ License=$lic; Waste=[decimal]0; Users=0; Categories=@{} }
        }
        $skuRollup[$lic].Waste += $share
        $skuRollup[$lic].Users++
        $c = $u.Category
        if (-not $skuRollup[$lic].Categories.ContainsKey($c)) { $skuRollup[$lic].Categories[$c] = [decimal]0 }
        $skuRollup[$lic].Categories[$c] += $share
    }
}
$skuData = @($skuRollup.Values | Sort-Object -Stable -Culture en-US -CaseSensitive @{Expression='Waste'; Descending=$true},License | Select-Object -First 20)

# ── Quick-win category tiles ──────────────────────────────────────────────────
# CatKey  : regex applied to per-user 'Assessment Category' field
# Tile count and savings are ALWAYS computed from per-row matching (same users shown on click)
# TagKey (2026-07-13 tag-based counting sweep): each tile lists the structured tags
# (from the 'All Tags' CSV column) whose carriers belong on it. Tile USER counts =
# primary-category matches + tag carriers whose primary went elsewhere (a demoted
# GUEST_REVIEW at priority 125 previously made this tile read 0 of 2 on a real run).
# SAVINGS stay primary-only (single-booking across tiles). TagKey replaces the old
# RecKey prose regexes -- 9 of 10 matched NOTHING after the advisory-tone rewrite
# removed the ALL-CAPS markers from rec text (same root cause as the Sprint 1 .txt
# fix); the 10th ('NEVER SIGNED IN') case-insensitively matched unrelated prose.
# Dead tiles removed: 'Add-On Usage Review' / 'Right-Sizing Opportunities' -- no
# scenario emits their categories and no tag maps to them.
$tileDefs = @(
    # ── Tier 1: License review (full license cost reclaimable) ───────────────
    [PSCustomObject]@{ Label='Dormant Accounts';       Desc='No sign-in >30 days';             CatKey='^dormant$';                        TagKey=@('DORMANT');                Color='#3ddad7'; Tier=1 }
    [PSCustomObject]@{ Label='Disabled Accounts';      Desc='Sign-in blocked';                  CatKey='^disabled';                        TagKey=@('DISABLED_ACCOUNT','DISABLED_ACCOUNT_REVIEW','DISABLED_SHARED_MAILBOX'); Color='#3ddad7'; Tier=1 }
    [PSCustomObject]@{ Label='Never Signed In';        Desc='No interactive sign-in on record'; CatKey='never.signed';                     TagKey=@('NEVER_SIGNED_IN');        Color='#3ddad7'; Tier=1 }
    [PSCustomObject]@{ Label='Onboarding Watch';       Desc='New account (30-59d), no sign-in yet'; CatKey='^onboarding.watch$';           TagKey=@('ONBOARDING_WATCH');       Color='#5b89b6'; Tier=2 }
    [PSCustomObject]@{ Label='Zero M365 Usage';        Desc='No app activity in period';        CatKey='no.activity|zero.*usage';          TagKey=@('NO_ACTIVITY');            Color='#3ddad7'; Tier=1 }
    [PSCustomObject]@{ Label='Admin Review';           Desc='Admin with productivity license';  CatKey='^admin review$';                   TagKey=@('ADMIN_REVIEW');           Color='#3ddad7'; Tier=1 }
    [PSCustomObject]@{ Label='Shared Mailbox';         Desc='Shared mailbox holding a license'; CatKey='^shared.mailbox$';              TagKey=@('SHARED_MAILBOX','SHARED_MAILBOX_HOLD','SHARED_MAILBOX_RETAIN'); Color='#3ddad7'; Tier=1 }
    [PSCustomObject]@{ Label='Shared Mailbox Candidate'; Desc='Distribution-style mailbox'; CatKey='^shared.mailbox.candidate$'; TagKey=@('SHARED_MBX_CANDIDATE'); Color='#3ddad7'; Tier=1 }
    # CatKey is anchored to 125's own category, 'Guest Account Review'. An unanchored 'guest' (the key this tile had) also matches 'Guest Room Classification Review', the Savings-0 card of a
    # guest-typed room or of a guest whose mailbox type the audit did not establish, and would list that account here as a guest holding a paid license, under this tile's generic guidance. That category auto-tiles with its own subtitle and guide entry.
    [PSCustomObject]@{ Label='Guest w/ Paid Licenses'; Desc='B2B guest holding a paid license'; CatKey='^guest.account.review$';       TagKey=@('GUEST_REVIEW');           Color='#3ddad7'; Tier=1 }
    [PSCustomObject]@{ Label='Automation Accounts';    Desc='Service or automation account';       CatKey='^automation.account$';             TagKey=@('AUTOMATION_ACCOUNT');     Color='#3ddad7'; Tier=1 }
    [PSCustomObject]@{ Label='Dormant Admin Accounts'; Desc='Admin with no recent sign-in';   CatKey='dormant.admin';                    TagKey=@('DORMANT_ADMIN');          Color='#3ddad7'; Tier=1 }
    # BF-142: 150-CloudPcUtilization's CPC_DORMANT / CPC_NEVER_SIGNED_IN arms now set their
    # own rec.Category ('Dormant Cloud PC'), so this tile owns those rows by CatKey AND by
    # tag -- exactly the Onboarding Watch tile's shape above. Before the scenario carried a
    # category the CatKey matched nothing and 'Cloud PC Review' below primary-matched the
    # dormant rows instead, booking a 0-hour full reclaim under "Under 10 connected hours
    # recorded" while this tile listed the same users with no money at all.
    [PSCustomObject]@{ Label='Dormant Cloud PC';       Desc='No connection hours recorded'; CatKey='^dormant.cloud.pc$';        TagKey=@('CPC_DORMANT','CPC_NEVER_SIGNED_IN'); Color='#ffd166'; Tier=2 }
    [PSCustomObject]@{ Label='Cloud PC Review';        Desc='Under 10 connected hours recorded';    CatKey='^cloud.pc.review$';           TagKey=@('CPC_LOW_USAGE');          Color='#ffd166'; Tier=2 }
    [PSCustomObject]@{ Label='Unused Add-Ons';           Desc='No activation detected';          CatKey='^shelfware$';                     TagKey=@('INACTIVE_ADDON');         Color='#3ddad7'; Tier=1 }
    [PSCustomObject]@{ Label='Copilot Reclaim';        Desc='No recorded Copilot use or readiness';      CatKey='^copilot.reclaim$';               TagKey=@('COPILOT_RECLAIM');        Color='#3ddad7'; Tier=1 }
    # COLD_STORAGE keeps 050's default category 'No Activity' -- tag-driven, and it lives in
    # the Tier-2 section below (see its own note there).
    # BF-142: BACKGROUND_SYNC no longer does. 050 now stamps 'Background Sync Only' on both
    # its sync arms, so this tile owns them by CatKey as well as by tag; before that, 'Zero
    # M365 Usage' primary-matched the abandoned-device reclaim and rendered it as "No app
    # activity in period", which is the one thing a syncing device demonstrably is not.
    [PSCustomObject]@{ Label='Background Sync Only';   Desc='Sync traffic, no user interaction';        CatKey='^background.sync.only$';   TagKey=@('BACKGROUND_SYNC');        Color='#3ddad7'; Tier=1 }

    # ── Tier 2: Right-sizing (partial savings via downgrade/swap) ────────────
    # BF-033 (2026-08-14): moved here from the Tier-1 section, Tier 1 -> 2 in lockstep with
    # 050-NoActivity's COLD_STORAGE rec, and recoloured to the Tier-2 gold. Tier drives the
    # scissors glyph in renderDashboard and which heading the Assessment Guide files the
    # category under; Color is what the tile card actually renders with, so leaving the
    # Tier-1 teal would have shown a Tier-1 card declaring Tier 2 (cubic review). The Tier-1
    # heading reads "findings where the full license cost may be reclaimable", which is
    # precisely what this savings-0 advisory card does NOT claim -- its money belongs to the
    # sibling No Activity card.
    [PSCustomObject]@{ Label='Expensive Cold Storage'; Desc='Inactive account, data-heavy';            CatKey='';                          TagKey=@('COLD_STORAGE');           Color='#ffd166'; Tier=2 }
    [PSCustomObject]@{ Label='Duplicate Coverage';     Desc='Standalone covered by suite';      CatKey='^duplicate.coverage$';             TagKey=@('DUPLICATE');              Color='#ffd166'; Tier=2 }
    # DUPLICATE_REVIEW keeps 070's default category 'Duplicate Coverage' -- tag-driven. The category key is for 070's Teams Rooms transition note alone, the one card that carries the
    # category 'Duplicate Review' (so a row holding only that note is listed here and not on the Duplicate Coverage tile).
    [PSCustomObject]@{ Label='Duplicate Review';       Desc='Possible duplicate assignment'; CatKey='^duplicate.review$';               TagKey=@('DUPLICATE_REVIEW','DUPLICATE_NOTE'); Color='#ffd166'; Tier=2 }
    [PSCustomObject]@{ Label='Duplicate Assignment';    Desc='Same license via multiple paths';  CatKey='^overlapping.license$';           TagKey=@('OVERLAPPING','LICENSE_ERROR'); Color='#ffd166'; Tier=2 }
    [PSCustomObject]@{ Label='Standalone Licenses';    Desc='Standalone included in suite';     CatKey='standalone';                       TagKey=@('STANDALONE_APPS');        Color='#ffd166'; Tier=2 }
    [PSCustomObject]@{ Label='Inactive Teams Entitlement';       Desc='Suite bundles Teams, no usage';    CatKey='^teams.unbundling$';      TagKey=@('TEAMS_UNBUNDLING');       Color='#ffd166'; Tier=2 }
    [PSCustomObject]@{ Label='Inactive Audio Conferencing';         Desc='E5 with no calling or dial-in';  CatKey='inactive.audio.conferencing';  TagKey=@('AUDIO_CONF_SHELFWARE'); Color='#ffd166'; Tier=2 }
    [PSCustomObject]@{ Label='Bundle Opportunity';      Desc='Standalone apps cheaper as suite'; CatKey='bundle.opportunity';               TagKey=@('BUNDLE_OPPORTUNITY');     Color='#ffd166'; Tier=2 }
    [PSCustomObject]@{ Label='Web-Only Mailbox'; Desc='Web-only usage, <2 GB mailbox';  CatKey='^exchange.kiosk.candidate$';         TagKey=@('EXO_KIOSK');              Color='#ffd166'; Tier=2 }
    [PSCustomObject]@{ Label='Forwarding Mailbox Review'; Desc='Mailbox forwarding configured';  CatKey='^forwarding.mailbox$';            TagKey=@('FORWARDING_MAILBOX');     Color='#ffd166'; Tier=2 }
    [PSCustomObject]@{ Label='Copilot At Risk';        Desc='Copilot adoption to review'; CatKey='^copilot.at.risk$';            TagKey=@('COPILOT_WATCHLIST');      Color='#ffd166'; Tier=2 }

    # ── Tier 3: Compliance & review (no direct savings) ──────────────────────
    [PSCustomObject]@{ Label='Licensing Compliance';      Desc='Possible licensing gap';        CatKey='licensing.compliance|compliance.gap'; TagKey=@('COMPLIANCE_GAP','PIM_COMPLIANCE','CA_COMPLIANCE','MDO_COMPLIANCE','CA_MDO_COMBINED','RISK_CA_COMPLIANCE'); Color='#ff9f80'; Tier=3; LicenseFilter='licensed'; LicenseFilterTags=@('CA_COMPLIANCE','CA_MDO_COMBINED','RISK_CA_COMPLIANCE') }
    [PSCustomObject]@{ Label='Unlicensed CA Scope'; Desc='No license assigned'; CatKey='^unlicensed.ca.scope$'; TagKey=@(); Color='#ff9f80'; Tier=3 }
    [PSCustomObject]@{ Label='Compliance Posture Review'; Desc='E5 Purview underutilized';         CatKey='^compliance.posture';               TagKey=@('PURVIEW_UNDERUTILIZED','PURVIEW_DLP_OVERLAP','PURVIEW_DLP_SCOPE','PURVIEW_DLP_EXCLUDED'); Color='#ff9f80'; Tier=3 }
    # Shares 110's tags with 'Licensing Compliance' -- category-only on purpose (the
    # category override is the only thing distinguishing the shared-mailbox variant).
    [PSCustomObject]@{ Label='Shared Mailbox Gap'; Desc='No license assigned to mailbox';      CatKey='^shared.mailbox.compliance$';       TagKey=@();                         Color='#ff9f80'; Tier=3 }
    [PSCustomObject]@{ Label='Data Gap';               Desc='Cloud PC usage not collected'; CatKey='data.gap';                         TagKey=@('DATA_GAP');               Color='#ff9f80'; Tier=3 }
    [PSCustomObject]@{ Label='Mailbox Storage Warning'; Desc='Mailbox near capacity limit';     CatKey='mailbox.storage';                  TagKey=@('MAILBOX_STORAGE');        Color='#ff9f80'; Tier=3 }
    [PSCustomObject]@{ Label='Archive Storage Warning'; Desc='Measured archive capacity and entitlement review'; CatKey='archive.storage'; TagKey=@('ARCHIVE_STORAGE'); Color='#ff9f80'; Tier=3 }
    [PSCustomObject]@{ Label='Unlicensed With Data';   Desc='No license but has mailbox data';  CatKey='^unlicensed.data.risk$|^inactive.mailbox$'; TagKey=@('UNLICENSED_DATA','UNLICENSED_OD_DATA','INACTIVE_MAILBOX_FREE'); Color='#ff9f80'; Tier=3 }
    [PSCustomObject]@{ Label='Workload Data Risk';     Desc='Licensed, data right absent or not established'; CatKey='^workload.data.risk$'; TagKey=@('WORKLOAD_DATA_RISK'); Color='#ffb899'; Tier=3 }
    [PSCustomObject]@{ Label='Free License Overlap';    Desc='Self-service trial or free license'; CatKey='^viral.cleanup$';                 TagKey=@('VIRAL_CLEANUP');          Color='#ff9f80'; Tier=3 }
    [PSCustomObject]@{ Label='Teams Trial Transition'; Desc='Teams trial, paid Teams absent or not established'; CatKey='^teams.trial.transition$'; TagKey=@('TEAMS_TRIAL_TRANSITION'); Color='#ffb899'; Tier=3 }
    [PSCustomObject]@{ Label='Windows License Review';  Desc='Windows E3/E5 with no activation';    CatKey='^windows.license.waste$';      TagKey=@('WINDOWS_WASTE');          Color='#ff9f80'; Tier=3 }
)

# ── Dynamic tile generation: catch any category not covered by a well-known tile ─
$_skipCats = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
# 'Copilot Active' is deliberately NOT listed here: a Copilot-active user can hold a secondary
# right-sizing saving / Tier-3 compliance cost that the headline KPI counts, so such a row must
# still reach the tile + per-user grid (audit #4/gap6 -- else the KPI euros are untraceable).
# The narrower pure-row exclusion (savings 0 AND compliance 0) is applied once, upstream, by
# $assessableRows -- see its comment at the top of this file. Do not duplicate it here.
@('No Findings','','Unlicensed') | ForEach-Object { [void]$_skipCats.Add($_) }

# Meaningful subtitles for categories that don't have a predefined tile
$_autoTileDesc = @{
    'Frontline Candidate'              = 'E3/E5 user, web/mobile only'
    'Frontline Review'                 = 'May qualify for F3 downgrade'
    'Frontline Blocked'                = 'Frontline profile, blocker detected'
    'Frontline Rescue'                 = 'Archive blocks F3, E1/Basic viable'
    'Frontline Add-On Stacking'        = 'F-series + add-ons exceed E3 cost'
    'Suite Inversion'                  = 'E3 + add-ons cost more than E5'
    'E5 Upgrade'                       = 'E3 + add-ons, E5 simplifies'
    'EXO Plan 2 Downgrade'             = 'Plan 2 user under 50 GB'
    'EXO Plan 2 Review'                = 'Plan 2, usage data missing'
    'Entra P2 Downgrade'               = 'Standalone P2, no PIM or risk-CA use'
    'Entra Suite Overlap'              = 'Entra add-ons covered by suite'
    'Intune Suite Overlap'             = 'Intune add-ons covered by suite'
    'Intune Review'                    = 'Intune assigned, 0 enrolled devices'
    'E1 to Business Basic'             = 'E1 eligible for cheaper Business Basic'
    'E3 to Business Premium'           = 'E3 eligible for Business Premium'
    'O365 E3 to E1'                    = 'O365 E3 with no desktop app usage'
    'Business Downgrade'               = 'Premium suite, low feature usage'
    'Business Review'                  = 'Downgrade candidate, amount unconfirmed'
    'Business Premium Inversion'       = 'Business Standard + add-ons exceed Premium'
    'Business Premium Security Review' = 'Premium security features unused'
    'Bundle Consolidation'             = 'Multiple SKUs replaceable by one suite'
    'App Arbitrage'                    = 'Standalone apps cheaper than suite'
    'F3 to F1 Downgrade'              = 'F3 with no email or OneDrive use'
    'Inactive Hold With License'       = 'Disabled + hold, license not needed'
    'Inactive Hold'                    = 'Disabled + hold, free SKU sufficient'
    'Inactive Mailbox'                 = 'Unlicensed inactive mailbox'
    'Litigation Hold'                  = 'Active hold on mailbox'
    'Room/Equipment'                   = 'Room or equipment mailbox'
    'Non-Human Account Review'         = 'Non-human account on a premium suite'
    'Non-Human Add-On'                 = 'Interactive add-on, non-human account'
    'Device Account Review'            = 'Only device-class SKUs assigned'
    'Legacy Service Account'           = 'Legacy service account pattern'
    'Teams Unbundling'                 = 'Zero Teams usage on suite'
    'Frontline Right-Sizing'           = 'Web/mobile only, F1/F3 viable'
    'E5 Voice Review'                  = 'E5 Voice, zero PSTN calling'
    'Shelfware'                        = 'Add-on assigned, no usage'
    'Compliance Posture Review'        = 'E5 Purview underutilized'
    'Never Activated'                  = 'Zero app activations'
    'Overlapping License'              = 'Redundant or duplicate SKU'
    'Viral Cleanup'                    = 'Viral or trial SKU beside a paid suite'
    'Teams Trial Transition'           = 'Teams trial, paid Teams absent or not established'
    'Shared Mailbox Gap'               = 'No license assigned to mailbox'
    'Stale Sign-In'                    = 'No sign-in but has M365 activity'
    'No Desktop'                       = 'Web-only Office usage detected'
    'Mobile Only'                      = 'Mobile-only Office usage detected'
    'Copilot'                          = 'Copilot license holder'
    'Copilot Watchlist'                = 'Copilot adoption to review'
    'Copilot Prerequisite'             = 'Missing prerequisite for Copilot'
    'Copilot Studio'                   = 'Copilot Studio license holder'
    'AI Add-On Overlap'                = 'AI add-on covered by existing suite'
    'AI Overlap Review'                = 'Possible AI add-on overlap'
    'Teams Phone Review'               = 'Phone license, no calling activity'
    'Teams Phone Right-Sizing'         = 'Phone plan exceeds actual usage'
    'Calling Plan Right-Sizing'        = 'International plan, domestic-only calls'
    'Calling Plan Review'              = 'Calling plan with low utilisation'
    'Power BI Pro Review'              = 'Power BI Pro with zero report views'
    # Task 6 (Power BI activity-log right-sizing, 176-PowerBiActivityRightsize): category +
    # the three tag labels for the author/viewer verdicts derived from the Power BI activity
    # log, distinct from 'Power BI Pro Review' above (175's SKU-only capacity review).
    'Power BI Activity Review'         = 'Power BI Pro right-sizing'
    'Power BI Pro Unused'              = 'Pro assigned, no activity recorded in the collected log'
    'Power BI Viewer on Capacity'      = 'View-only on F64+/P, Free if semantic model confirmed'
    'Power BI Viewer Not Free-Eligible' = 'View-only, content not confirmed on F64+/P capacity'
    # A4 (177-PowerBiUnlicensedConsumer): the inverse finding -- Power BI use with no Power
    # BI license at all, which is a licensing compliance gap rather than a right-sizing one.
    'Power BI Unlicensed Consumer'     = 'Shared-capacity Power BI use, no Pro license'
    'Power BI PPU Access Review'       = 'Power BI Pro holder using Premium Per User content'
    # B1 (178-PowerBiPpuActivityReview): the Premium Per User verdicts, distinct from the
    # Pro ones above and from 175's SKU-only 'PBI PPU Overlap'.
    'Power BI PPU Activity Review'     = 'Premium Per User right-sizing'
    'Power BI PPU Unused'              = 'Premium Per User assigned, no activity recorded'
    'Power BI PPU to Pro'              = 'Activity recorded, no Premium Per User workspace used'
    'Power BI PPU Unclassified'        = 'Premium Per User in use, workspace capacity mode unread'
    # 283-PowerAppsActivityReview (audit-log lane PR 4): the category and the tag label are the same text, so one entry serves both lookups.
    'Power Apps Review'                = 'No canvas launch, flow authoring or Copilot Studio use'
    # 125-GuestReview's classification card (a guest-typed room, or a guest whose mailbox type the audit did not establish): the category and the tag label are the same text, so one entry serves both lookups.
    'Guest Room Classification Review' = 'Guest with a Teams Rooms license, type to confirm'
    'OneDrive Plan 2 Review'           = 'OD Plan 2, under 1 TB usage'
    'OneDrive Storage Warning'         = 'OneDrive approaching capacity'
    'Over-Licensed Archive'            = 'Archive on plan exceeding needs'
    'Redundant Archive'                = 'Archive add-on covered by suite'
    'Seeded Visio Overlap'             = 'Seeded Visio in suite, standalone too'
    'PBI PPU Overlap'                  = 'PPU overlaps with existing license'
    'License Error'                    = 'License assignment error detected'
    'Cloud License Error'              = 'Cloud licensing sync failure'
    'License Capacity'                 = 'SKU approaching seat limit'
    'External Sharing Review'          = 'External sharing enabled, verify need'
    'Security Gap'                     = 'Missing security coverage detected'
    'Defender Coverage Review'         = 'Defender coverage incomplete'
    'Compliance Coverage Review'       = 'Compliance coverage incomplete'
    'Partial Optimization'             = 'Minor optimization opportunity'
    # Live scenario categories that previously fell through to 'Auto-detected category'
    # (audited 2026-05-10 -- keep this block in sync with scenarios/*.ps1 Recommendation.Category strings)
    'Archive Waste'                    = 'Archive add-on redundant or unused'
    'Business Premium Review'          = 'Business Premium, security features unused'
    'Copilot Adoption'                 = 'Copilot license holder'
    'Copilot Active'                   = 'Primary finding only · see adoption for all holders'
    'Copilot At Risk'                  = 'Copilot adoption to review'
    'Defender Overlap'                 = 'Defender add-on covered by E5 suite'
    'E3 to E1 Review'                  = 'E3, web-only with small mailbox'
    'Exchange Kiosk Candidate'         = 'EXO Plan 1 OWA-only, under 2 GB'
    'Exchange Shelfware'               = 'Standalone Exchange plan, zero email'
    'Exchange-Only Downgrade'          = 'Suite user with email-only activity'
    'EXO Right-Sizing'                 = 'Plan 2 user under 50 GB'
    'F3 to F1 Review'                  = 'F3, no email or OneDrive activity'
    'Frontline Downgrade'              = 'E1/Basic web+mobile only, F3/F1 viable'
    'Forwarding Mailbox'               = 'Mailbox forwards mail, low mail or no recent sign-in'
    'Frankenstein Suite'               = 'F-series + add-ons exceed E3 cost'
    'Intune Shelfware'                 = 'Intune assigned, no enrolled devices'
    # BF-025: 226-IntuneDeviceStale used to book under 'Intune Shelfware' above, whose
    # subtitle describes the OPPOSITE population -- 226 fires only when devices exist.
    # Both keys are needed: 225 still emits the old category.
    'Intune Device Reclaim'            = 'Enrolled devices, none still syncing'
    'License Arbitrage'                = 'Cheaper SKU available for same usage'
    'OneDrive Kiosk Risk'              = 'F1/F3 near 2 GB OneDrive ceiling'
    'Power BI Review'                  = 'Power BI PPU + Pro overlap'
    'SharePoint Underutilization'      = 'SharePoint activity zero or unknown'
    'Stale App Activation'             = 'App activated long ago, zero usage'
    'Unlicensed Data Risk'             = 'Unlicensed user with mailbox or OneDrive data'
    'Workload Data Risk'               = 'Licensed, data right absent or not established'
    'Usage Observation'                = 'Per-workload usage observation'
    'Teams Standalone Shelfware'       = 'Standalone Teams SKU, zero Teams usage'
    'Duplicate Person Review'          = 'Display name matches another licensed user'
    # EX-10 (274-UnattendedRpaReview): category keys + TagDisplay label keys -- an
    # uncovered tag auto-tiles under its DisplayMap label, so both spellings need entries.
    'Unattended License Review'        = 'Unattended RPA license on a named user account'
    'Unattended License Compliance'    = 'Interactive use on an unattended-only license'
    'Unattended License'               = 'Unattended RPA license on a named user account'
    'Unattended Compliance'            = 'Interactive use on an unattended-only license'
    # guide-refresh Task 3 (2026-07-20): 16 labels the GuideCoverage.Tests.ps1 drift-guard
    # flagged as auto-tiled (via category default or a tag not claimed by a predefined
    # tileDefs entry) with no subtitle -- each verified against its emitting scenario's
    # current Evaluate block, not assumed from the label name alone.
    # BF-142: both labels also exist as PREDEFINED tiles, and since their scenarios now
    # emit matching categories the predefined CatKey claims them -- so these entries are
    # never read at runtime. They are kept (and kept semantically aligned with the tile's
    # own Desc) for the same reason the guard requires them of every other label-matched
    # tag tile: coverage must stay complete if the runtime label-match path ever changes.
    'Background Sync Only'             = 'Sync traffic, no user interaction'
    'Cloud PC Prerequisite'            = 'Cloud PC missing base license'
    'Cloud PC Review'                  = 'Low Cloud PC connection activity'
    'Copilot Security'                 = 'Security Copilot license holder'
    'Dormant Cloud PC'                 = 'No connection hours recorded'
    # E5_CONSOLIDATION fires from TWO 085 branches: priced delta<=0 (non-exceeding
    # confirmed) AND the price-guard (unpriced -- comparison never computed), so the
    # subtitle must not assert the comparison's outcome.
    'E5 Consolidation'                 = 'Add-on stack vs E5 cost review'
    'Frontline Compliance'             = 'F-series desktop use, licensing violation'
    # Label matches the predefined 'Inactive Audio Conferencing' tileDefs entry, whose
    # Desc currently wins by label match at runtime -- keep this aligned with BOTH
    # emitters (180-E5VoiceShelfware and 250-AudioConfShelfware) so the two can never
    # disagree if the runtime path ever changes.
    'Inactive Audio Conferencing'      = 'E5 voice or conferencing unused'
    'Intune Compliance Gap'            = 'Enrolled device missing Intune license'
    'Never-Synced Intune Device'       = 'No enrolled device ever connected'
    'OneDrive Kiosk Warning'           = 'F1/F3 approaching 2 GB OneDrive cap'
    'Power BI Pro Overlap'             = 'Power BI Pro redundant with E5'
    'Purview Add-On Review'            = 'Purview add-on, features unused'
    'Room/Equipment Review'            = 'Non-room SKU on resource mailbox'
    'Stale Activation'                 = 'Activated but zero usage in period'
    'Stale Intune Device'              = 'All enrolled devices stopped syncing'
    'Storage Warning'                  = 'Substantial data on a barely-used account'
    'Visio Overlap'                    = 'Visio Plan 1, seeded app available'
}

# Derived from $assessableRows, not $rows: a tenant whose Copilot-Active rows are ALL pure
# (savings 0, compliance 0) has no assessable carrier, so the category must not enter the
# tile grid at all -- off the raw rows it would render an inert "Copilot Active -- 0" tile
# contradicting the Copilot Adoption tab that owns that population. For every other category
# the two sets are equivalent (the $_skipCats filter below already drops the skip categories),
# so no other tile moves.
$liveCategories = @($assessableRows | ForEach-Object { $_.'Assessment Category' } |
    Where-Object { $_ -and -not $_skipCats.Contains($_) } | Sort-Object -Unique)

# Auto-tile Tier was previously hardcoded to 2, mis-rendering Tier-1/Tier-3 categories
# without a predefined tile (e.g. 'External Sharing Review' is Tier 3) under the wrong tier
# column. Derive each auto-tile's Tier from the per-row 'Assessment Tier' column the
# CSV now carries (crit gap 2); fall back to 2 for older CSVs that lack the column.
$hasTierCol = ($rows.Count -gt 0 -and $null -ne $rows[0].PSObject.Properties['Assessment Tier'])
$_tierColor = @{ 1 = '#3ddad7'; 2 = '#ffd166'; 3 = '#ff9f80' }

# Per-row tag index (from the structured 'All Tags' column, same source as the tag
# bubbles): tag -> rows carrying it. Powers tile tag-membership below.
# Built over $assessableRows, not $rows: TagKey secondary matching would otherwise resurrect
# a pure Copilot-Active row into a tile's user count that the drill-down (which reads the
# USERS embed) cannot show. The $_skipCats guard below is kept as defence in depth -- it is
# currently redundant with $assessableRows, but keeps honouring the set if it ever widens.
$_tagToRows = @{}
foreach ($_r in $assessableRows) {
    $_at = $_r.'All Tags'
    if (-not $_at) { continue }
    if ($_skipCats.Contains($_r.'Assessment Category')) { continue }
    foreach ($_t in ($_at -split ';\s*')) {
        $_tt = $_t.Trim()
        if (-not $_tt) { continue }
        if (-not $_tagToRows.ContainsKey($_tt)) { $_tagToRows[$_tt] = [System.Collections.Generic.List[object]]::new() }
        $_tagToRows[$_tt].Add($_r)
    }
}

# Empirical primary-tag map: for rows whose PRIMARY tag is T, the row's primary category
# is T's category. Used to hand each category auto-tile the tags that belong to it.
#
# BF-141: this used to take the RAW first entry of 'All Tags'. OutputWriter emits tags in
# scenario FILE order, which is only a PROXY for rec-Priority order -- a deferred-group tag
# (ONBOARDING_WATCH or ARCHIVE_STORAGE at rec Priority 9999) can lead the cell while a later,
# lower-Priority finding owns the row's real primary category. One such row therefore put the
# deferred tag on the OTHER category's auto-tile TagKey, and secondary matching then pulled
# every carrier into that tile's badge and drill-down. Money stayed
# primary-only, so this was a user-count defect, not a money one. Get-LoaPrimaryTag
# (modules/TagDisplay.psm1) is the single source of truth for the derivation and was
# already used by the tile savings route gate below and by ExcelWriter's pivot.
#
# Built over $assessableRows, not $rows -- the same contract as $liveCategories and
# $_tagToRows. This map is the FIFTH consumer of that set (see its comment at the top of
# this file): off the raw rows, a row the assessment views deliberately exclude (a PURE
# Copilot-Active row) could still donate a tag to a tile's TagKey and widen its
# membership beyond anything the drill-down can list.
$_catToFirstTags = @{}
foreach ($_r in $assessableRows) {
    $_at = $_r.'All Tags'
    if (-not $_at) { continue }
    # -Category (display rows PR 2): the row's own category names its winning tag exactly, so a tag that merely leads
    # 'All Tags' (150's DATA_GAP before 176's PBI_SHELFWARE) is not handed to the other category's auto-tile TagKey.
    $_first = Get-LoaPrimaryTag -AllTags "$_at" -Category "$($_r.'Assessment Category')"
    if (-not $_first) { continue }
    $_c = $_r.'Assessment Category'
    if (-not $_c -or $_skipCats.Contains($_c)) { continue }
    if (-not $_catToFirstTags.ContainsKey($_c)) { $_catToFirstTags[$_c] = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase) }
    [void]$_catToFirstTags[$_c].Add($_first)
}

foreach ($cat in $liveCategories) {
    $covered = $false
    foreach ($def in $tileDefs) {
        if ($def.CatKey -and $cat -match $def.CatKey) { $covered = $true; break }
    }
    if (-not $covered) {
        $autoTier = 2
        if ($hasTierCol) {
            $tierRaw = @($rows | Where-Object { $_.'Assessment Category' -eq $cat } |
                ForEach-Object { $_.'Assessment Tier' } | Where-Object { $_ } | Select-Object -First 1)
            $tmpTier = 0
            if ($tierRaw -and [int]::TryParse([string]$tierRaw, [ref]$tmpTier) -and $tmpTier -ge 1 -and $tmpTier -le 3) {
                $autoTier = $tmpTier
            }
        }
        $tileDefs += [PSCustomObject]@{
            Label  = $cat
            Desc   = if ($_autoTileDesc.ContainsKey($cat)) { $_autoTileDesc[$cat] } else { 'Auto-detected category' }
            CatKey = '^' + [regex]::Escape($cat) + '$'
            # COPILOT_ACTIVE is withheld from every auto-tile's TagKey (in practice only the
            # 'Copilot Active' tile, the one category it can lead): secondary carriers render on
            # the Copilot Adoption tab, not here (presentation decision 2026-07-28), while the
            # money-carrying Copilot-Active-PRIMARY rows stay via CatKey for traceability
            # (audit #4/gap6). Empty TagKey => showTileModal's tag leg falls away => the
            # drill-down is primary-only too, so badge and drill-down cannot disagree.
            TagKey = @(if ($_catToFirstTags.ContainsKey($cat)) { $_catToFirstTags[$cat] | Where-Object { $_ -ne 'COPILOT_ACTIVE' } })
            Color  = $_tierColor[$autoTier]
            Tier   = $autoTier
        }
        if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
            Write-Verbose -Message "    + Auto-tile: $cat (Tier $autoTier)"
        } else {
            Write-Host "    + Auto-tile: $cat (Tier $autoTier)" -ForegroundColor DarkGray
        }
    }
}

# ── Tag tiles: findings whose tag NEVER wins the primary slot get no category
# auto-tile (liveCategories is primary-only), which made whole finding classes
# invisible in the grid (a real run had 40 BIZ_DOWNGRADE carriers, all demoted --
# no tile anywhere). For each live tag not claimed by any tile's TagKey: attach it
# to a tile whose label equals the tag's TagDisplay label when one exists, else
# create a tag-driven tile (users by tag, savings 0 -- no primary rows exist).
$_claimedTags = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
foreach ($def in $tileDefs) {
    if ($def.PSObject.Properties['TagKey']) { foreach ($_t in @($def.TagKey)) { [void]$_claimedTags.Add($_t) } }
}
# Pre-claimed so the loop below neither re-attaches COPILOT_ACTIVE to the 'Copilot Active' tile
# (its label matches the tag's display label, which would silently undo the primary-only rule
# above) nor spawns a standalone secondary-carrier tag-tile for it. With no primary carriers the
# tile is simply absent -- that population belongs to the Copilot Adoption tab.
[void]$_claimedTags.Add('COPILOT_ACTIVE')
foreach ($_tag in ($_tagToRows.Keys | Sort-Object)) {
    if ($_claimedTags.Contains($_tag)) { continue }
    $_lbl = if ($_tagDisplayMap.ContainsKey($_tag)) { $_tagDisplayMap[$_tag] } else { $_tag }
    $_attached = $false
    foreach ($def in $tileDefs) {
        if ($def.Label -ieq $_lbl) {
            $def.TagKey = @(@($def.TagKey) + $_tag)
            $_attached = $true; break
        }
    }
    if (-not $_attached) {
        $tileDefs += [PSCustomObject]@{
            Label  = $_lbl
            Desc   = if ($_autoTileDesc.ContainsKey($_lbl)) { $_autoTileDesc[$_lbl] } else { 'Secondary findings (another category won the primary slot)' }
            CatKey = ''
            TagKey = @($_tag)
            Color  = $_tierColor[2]
            Tier   = 2
        }
        if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
            Write-Verbose -Message "    + Tag-tile: $_lbl [$_tag]"
        } else {
            Write-Host "    + Tag-tile: $_lbl [$_tag]" -ForegroundColor DarkGray
        }
    }
    [void]$_claimedTags.Add($_tag)
}

# ── Display rows PR 2 (owner decision 2026-11-09): allocate each account by its OWN tier and PRIMARY route ──
# Owner, 2026-11-09: "Categories containing only one tier appear under that tier. Categories containing multiple tiers
# get separate rows under the relevant sections ... Each money-bearing account contributes exactly once: to its
# category-and-tier partition row when its primary route is savings or compliance, or to its tier's shared residual
# when its primary route is info." SummaryEngine's display rows have followed that since PR #402; the tiles below are
# the same reading for the dashboard and for the Word report (M365-AssessmentDoc.ps1 builds its tables from them).
#   - The primary tag is Get-LoaPrimaryTag -Category (the row's own category names its winner), the route TagDisplay's
#     RouteMap, a tag absent from the map routes 'savings' -- exactly Get-LoaCategoryTierPartition's reading.
#   - A tile definition is split by the tiers of its primary accounts: one tile per tier, labelled '<Label> (Tier N)'
#     when there is more than one, the ordinary label when there is one. Only a definition with no primary account
#     keeps its own Tier (a truly empty predefined tile, or a tag tile of carriers); an account's money never takes it.
#   - Money per tile, exact to the cent: savingsExact (savings-route primaries), complianceSavings (compliance-route
#     primaries: a compliance card's row carries other findings' money, captioned so on the page), and residual
#     (info-route primaries: bookkeeping only -- that money is shown once, on the tier's residual tile below).
#   - 'savings' is the whole-euro DISPLAY figure only; nothing that adds money reads it.
#   - Secondary carriers (tag carriers whose primary is another category) stay on ONE split, the 'home' one (the
#     definition's own tier when it has primaries there, else the lowest tier it has), and add no money -- the
#     existing home-tile convention, without leaking carriers or money across tiers.
#   - COPILOT_WATCHLIST has no monetary exception any more: it routes info like every other review.
# A money-bearing account with no valid tier is a validation failure (below), never the definition's tier.
$_validTiers = @('1', '2', '3')
$_rowTier = { param($r) if ($r.PSObject.Properties['Assessment Tier']) { "$($r.'Assessment Tier')".Trim() } else { '' } }
$_rowSav  = { param($r) if ($r.'Estimated Annual Savings (EUR)') { Parse-Decimal $r.'Estimated Annual Savings (EUR)' } else { [decimal]0 } }
# The route of every assessable row, computed once and keyed by the row object's REFERENCE, so it survives the
# Where-Object filters below. Not a hashtable: every [PSCustomObject] reports the same GetHashCode(), so a hashtable keyed
# by rows is one collision chain and each insert or lookup walks it (Fable review of PR 2: 15,000 rows doubled the
# heatmap's run time). A ConditionalWeakTable hashes by object identity.
$_routeByRow = [System.Runtime.CompilerServices.ConditionalWeakTable[object, string]]::new()
foreach ($_r in $assessableRows) {
    $_p = Get-LoaPrimaryTag -AllTags "$($_r.'All Tags')" -Category "$($_r.'Assessment Category')"
    $_routeByRow.Add($_r, $(if ($_p -and $_tagRouteMap.ContainsKey($_p)) { $_tagRouteMap[$_p] } else { 'savings' }))
}
$_rowRoute = { param($r) $v = $null; if ($_routeByRow.TryGetValue($r, [ref]$v)) { $v } else { $null } }

# Validation (the rule SummaryEngine's Get-LoaTierSubtotal has applied to the subtotals since 2026-11-08): every row
# with money must carry tier '1', '2' or '3', and must be an assessable row a tile can claim. The message names the
# count and the categories, never an account. No HTML is written.
$_unallocatable = [System.Collections.Generic.List[string]]::new()
foreach ($_r in $rows) {
    if ((& $_rowSav $_r) -eq 0) { continue }
    $_t = & $_rowTier $_r
    if ($_validTiers -notcontains $_t) {
        $_shown = if ($_t -eq '') { '(blank)' } else { $_t }
        $_unallocatable.Add("$($_r.'Assessment Category') [tier $_shown]")
    } elseif ($null -eq (& $_rowRoute $_r)) {
        $_unallocatable.Add("$($_r.'Assessment Category') [not an assessable row]")
    }
}
if ($_unallocatable.Count -gt 0) {
    $_byKind = @($_unallocatable | Group-Object | Sort-Object Count -Descending | ForEach-Object { "$($_.Name) x$($_.Count)" })
    throw "Heatmap: $($_unallocatable.Count) money-bearing row(s) cannot be allocated to a tile: each needs an 'Assessment Tier' of '1', '2' or '3' on an assessable row, and the tier is never taken from a tile definition (owner decisions 2026-11-08 and 2026-11-09). Rows by category and tier: $($_byKind -join '; '). No heatmap is written."
}

$tileData = @($tileDefs | ForEach-Object {
    $def = $_

    # Per-row matching: CatKey matches by primary category (drives savings); TagKey
    # adds carriers of the tile's tags whose primary went to another tile (display
    # membership only -- no savings). Replaces the retired RecKey prose matching.
    # Each user's savings appear in exactly one tile while secondary findings stay
    # visible in the grid and drill-down.
    # $assessableRows, not $rows: the JS drill-down (showTileModal) filters the USERS embed,
    # which is built from the same set -- counting a wider population here would let the badge
    # advertise users the modal cannot list.
    $licenseFilter = if ($def.PSObject.Properties['LicenseFilter']) { [string]$def.LicenseFilter } else { '' }
    $licenseFilterTags = @(if ($def.PSObject.Properties['LicenseFilterTags']) { $def.LicenseFilterTags })
    $rowIsUnlicensed = {
        param($r)
        $l = "$($r.'Assigned Licenses')"
        return ($l -eq '[UNLICENSED]' -or $l -eq '[NOT IN DIRECTORY]')
    }
    # LicenseFilter applies to TagKey (secondary) matches only. Primary category
    # already splits Unlicensed CA Scope off Compliance Gap; filtering primaries
    # too would hide unlicensed MDO (still Compliance Gap -- mail still flows)
    # from the Licensing Compliance tile. LicenseFilterTags narrows that filter
    # to CA-family tags so unlicensed PIM/MDO secondaries still surface.
    $primaryMatched = @($assessableRows | Where-Object {
        $cat = $_.'Assessment Category'
        if ($_skipCats.Contains($cat)) { return $false }
        if ($def.CatKey -and $cat -match $def.CatKey) { return $true }
        return $false
    })
    $secondaryMatched = @()
    $defTags = @(if ($def.PSObject.Properties['TagKey']) { $def.TagKey })
    if ($defTags.Count -gt 0) {
        $primaryUpns = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($pm in $primaryMatched) { [void]$primaryUpns.Add($pm.'User Principal Name') }
        $secondarySeen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $secondaryMatched = @(foreach ($_t in $defTags) {
            if (-not $_tagToRows.ContainsKey($_t)) { continue }
            foreach ($_r in $_tagToRows[$_t]) {
                $filterThisTag = ($licenseFilterTags.Count -eq 0) -or ($licenseFilterTags -contains $_t)
                if ($filterThisTag -and $licenseFilter -eq 'licensed' -and (& $rowIsUnlicensed $_r)) { continue }
                if ($filterThisTag -and $licenseFilter -eq 'unlicensed' -and -not (& $rowIsUnlicensed $_r)) { continue }
                $_u = $_r.'User Principal Name'
                if ($primaryUpns.Contains($_u)) { continue }
                if (-not $secondarySeen.Add($_u)) { continue }
                $_r
            }
        })
    }

    # The split: the primaries' own valid tiers. A primary without a valid tier carries no money (the validation above
    # refuses one that does) and is counted on the home split, as a carrier is.
    $defTier = if ($def.PSObject.Properties['Tier']) { [int]$def.Tier } else { 2 }
    $splitTiers = @($primaryMatched | ForEach-Object { & $_rowTier $_ } | Where-Object { $_validTiers -contains $_ } | Sort-Object -Unique | ForEach-Object { [int]$_ })
    $homeTier = if ($splitTiers.Count -eq 0) { $defTier } elseif ($splitTiers -contains $defTier) { $defTier } else { $splitTiers[0] }
    if ($splitTiers.Count -eq 0) { $splitTiers = @($defTier) }
    $isSplit = ($splitTiers.Count -gt 1)

    foreach ($tier in $splitTiers) {
        $isHome = ($tier -eq $homeTier)
        $tierPrimaries = @($primaryMatched | Where-Object {
            $rt = & $_rowTier $_
            if ($_validTiers -contains $rt) { [int]$rt -eq $tier } else { $isHome }
        })
        [decimal]$savExact = 0
        [decimal]$compExact = 0
        [decimal]$resExact = 0
        $infoPrimaries = 0
        foreach ($m in $tierPrimaries) {
            $rowSav = & $_rowSav $m
            switch (& $_rowRoute $m) {
                'info'       { $resExact += $rowSav; $infoPrimaries++ }
                'compliance' { $compExact += $rowSav }
                default      { $savExact += $rowSav }
            }
        }
        $carriers = @(if ($isHome) { $secondaryMatched })
        [PSCustomObject]@{
            label     = if ($isSplit) { "$($def.Label) (Tier $tier)" } else { $def.Label }
            desc      = $def.Desc
            base      = $def.Label
            color     = $def.Color
            key       = $def.CatKey
            # The tag leg (carriers) is the home split's alone; a non-home split lists its tier's primaries only.
            tags      = @(if ($isHome) { $defTags })
            licFilter = $licenseFilter
            licFilterTags = @($licenseFilterTags)
            users     = $tierPrimaries.Count + $carriers.Count
            savings   = [math]::Round($savExact + $compExact, 0)
            savingsExact      = [math]::Round($savExact, 2)
            complianceSavings = [math]::Round($compExact, 2)
            residual  = [math]::Round($resExact, 2)
            # Review-only: every primary of this split is an info-route review, so the tile books no money of its own
            # (whatever its accounts carry from other findings is the residual tile's) -- with or without such money.
            countOnly = [bool]($tierPrimaries.Count -gt 0 -and $infoPrimaries -eq $tierPrimaries.Count)
            tier      = $tier
            kind      = 'category'
            home      = $isHome
        }
    }
})

# The residual tiles: one per tier holding info-route money, built from the accounts themselves (not by adding the
# tiles' residual bookkeeping, so a category claimed by two definitions could never count it twice). Its amount IS the
# additive residual; its count is the money-bearing review-only accounts, an overlapping subset of the tiles' counts.
$residualTiles = @(foreach ($tier in 1, 2, 3) {
    [decimal]$res = 0
    $n = 0
    foreach ($_r in $assessableRows) {
        if ((& $_rowTier $_r) -ne "$tier") { continue }
        $sav = & $_rowSav $_r
        if ($sav -eq 0) { continue }
        if ((& $_rowRoute $_r) -ne 'info') { continue }
        $res += $sav
        $n++
    }
    if ($res -eq 0) { continue }
    [PSCustomObject]@{
        label     = "Savings from other findings on review-only accounts (Tier $tier)"
        desc      = "Accounts whose main finding is a review; an overlapping subset, each also counted on its own tile"
        base      = 'Savings from other findings on review-only accounts'
        color     = $_tierColor[$tier]
        key       = ''
        tags      = @()
        licFilter = ''
        licFilterTags = @()
        users     = $n
        savings   = [math]::Round($res, 0)
        savingsExact      = [math]::Round($res, 2)
        complianceSavings = [decimal]0
        residual  = [decimal]0
        countOnly = $false
        tier      = $tier
        kind      = 'residual'
        home      = $false
    }
})

# Each money-bearing account is claimed exactly once: an info-route primary by its tier's residual tile, any other by
# the ONE category tile whose key matches its category at its tier. A category two definitions both match would book
# its money twice; that is a validation failure too (the message names the category, never an account).
$_claimProblems = [System.Collections.Generic.List[string]]::new()
foreach ($_r in $assessableRows) {
    $sav = & $_rowSav $_r
    if ($sav -eq 0) { continue }
    if ((& $_rowRoute $_r) -eq 'info') { continue }
    $_t = [int](& $_rowTier $_r)
    $_c = "$($_r.'Assessment Category')"
    $_n = @($tileData | Where-Object { $_.tier -eq $_t -and $_.key -and $_c -match $_.key }).Count
    if ($_n -ne 1) { $_claimProblems.Add("$_c [tier $_t, $_n tiles]") }
}
if ($_claimProblems.Count -gt 0) {
    $_byKind = @($_claimProblems | Group-Object | Sort-Object Count -Descending | ForEach-Object { "$($_.Name) x$($_.Count)" })
    throw "Heatmap: $($_claimProblems.Count) money-bearing row(s) are not claimed by exactly one category tile, so their savings would be missing or shown twice. Rows by category, tier and claiming tiles: $($_byKind -join '; '). No heatmap is written."
}

# Sort: active finding tiles first (by display savings, then users), then the residual tiles by tier, zero tiles last.
$tileData = @($tileData |
    Sort-Object -Stable -Culture en-US -CaseSensitive @{Expression={if ($_.users -gt 0 -or $_.savings -gt 0) { 0 } else { 1 }}},
               @{Expression='savings'; Descending=$true},
               @{Expression='users'; Descending=$true},base,tier,key,label)
$_activeTiles = @($tileData | Where-Object { $_.users -gt 0 -or $_.savings -gt 0 })
$_zeroTiles = @($tileData | Where-Object { -not ($_.users -gt 0 -or $_.savings -gt 0) })
$tileData = @($_activeTiles) + @($residualTiles) + @($_zeroTiles)

# ── Unassigned Licenses tile (Pool waste -- no per-user rows) ─────────────────
$poolDataRows = @($summaryRows | Where-Object { $_.'Tier' -eq 'Pool' -and $_.'Category' -notmatch 'TOTAL' })
$unassignedWaste = [decimal]0
$unassignedSKUs  = 0
foreach ($pr in $poolDataRows) {
    $w = Parse-Decimal $pr.'Annual Amount (EUR)'
    if ($w -gt 0) { $unassignedWaste += $w; $unassignedSKUs++ }
}
# kind 'tenant' (display rows PR 2): a tenant-level amount no account row books, in Estimated Optimization Potential and
# in no tier section -- the Word report leaves it out of its tier tables by this kind, not by its label.
$poolTile = [PSCustomObject]@{
    label     = 'Unassigned Licenses'
    desc      = 'Licenses not assigned to any user'
    base      = 'Unassigned Licenses'
    color     = '#3ddad7'
    key       = ''
    tags      = @()
    users     = $unassignedSKUs
    savings   = [math]::Round($unassignedWaste, 0)
    savingsExact      = [math]::Round($unassignedWaste, 2)
    complianceSavings = [decimal]0
    residual  = [decimal]0
    countOnly = $false
    tier      = 1
    kind      = 'tenant'
    home      = $false
}

# Teams Rooms Pro to Basic tile (tenant-level, like the pool: it has no per-user rows) --------------------
# The exec summary's TENANT RIGHT-SIZING TOTAL row is the ONE Tenant row this dashboard reads: its amount is the
# Teams Rooms saving that joined Estimated Optimization Potential (owner decision 2026-10-11). Take the amount
# from that row alone -- never from the descriptive "Teams Rooms: N of M Pro ..." row, whose Users cell is a room
# count and whose amount is the same figure again -- and the room count from the descriptive row. No total row
# (no priced Pro room, or an older CSV) means no tile and no KPI term. Tier 2: it is a right-sizing opportunity.
[decimal]$roomsSavings = 0
$roomsTotalRow = @($summaryRows | Where-Object { $_.'Tier' -eq 'Tenant' -and $_.'Category' -eq 'TENANT RIGHT-SIZING TOTAL' }) | Select-Object -First 1
if ($roomsTotalRow) { $roomsSavings = Parse-Decimal ([string]$roomsTotalRow.'Annual Amount (EUR)') }
# Spend counted, not assessed (owner decision 2026-10-12): the Dynamics 365 app licences on the user rows and the
# tenant-level subscriptions are INSIDE Total Annual M365 Spend (SummaryEngine adds them to the Overview row this
# dashboard's spend KPI reads) and in no saving. The two exec rows below only name them in the KPI's tooltip, so
# "per-user assigned" does not quietly absorb money that no user row carries. Absent rows (an older CSV, or a tenant
# with neither term) leave both at 0 and the tooltip as it was.
[decimal]$spendDynamics = 0
[decimal]$spendDynamicsClaimed = 0
[decimal]$spendTenantLevel = 0
$spendDynamicsRow = @($summaryRows | Where-Object { $_.'Tier' -eq 'Spend' -and $_.'Category' -like 'Unassessed app licences (Dynamics 365):*' }) | Select-Object -First 1
if ($spendDynamicsRow) { $spendDynamics = Parse-Decimal ([string]$spendDynamicsRow.'Annual Amount (EUR)') }
# The part of that Dynamics spend a whole-account removal resting on sign-in evidence alone BOOKS (the second owner decision of 2026-10-12; a disabled,
# dormant or never-signed-in account is dead on every channel): its own Spend row, read by its own label, never taken out of the label of the row above.
# The headline already holds that part through the user rows, so it only changes what the tooltip SAYS about the Dynamics term, not any figure.
$spendDynamicsClaimedRow = @($summaryRows | Where-Object { $_.'Tier' -eq 'Spend' -and $_.'Category' -like 'Dynamics 365 app licences booked for removal:*' }) | Select-Object -First 1
if ($spendDynamicsClaimedRow) { $spendDynamicsClaimed = Parse-Decimal ([string]$spendDynamicsClaimedRow.'Annual Amount (EUR)') }
$spendTenantLevelRow = @($summaryRows | Where-Object { $_.'Tier' -eq 'Spend' -and $_.'Category' -eq 'TENANT-LEVEL SUBSCRIPTIONS TOTAL' }) | Select-Object -First 1
if ($spendTenantLevelRow) { $spendTenantLevel = Parse-Decimal ([string]$spendTenantLevelRow.'Annual Amount (EUR)') }
$roomsTiles = @()
if ($roomsSavings -gt 0) {
    $roomsDescRow = @($summaryRows | Where-Object { $_.'Tier' -eq 'Tenant' -and $_.'Category' -like 'Teams Rooms: *' }) | Select-Object -First 1
    [int]$roomsCount = 0
    if ($roomsDescRow) { [void][int]::TryParse(([string]$roomsDescRow.'Users' -replace '\D', ''), [ref]$roomsCount) }
    $roomsTiles = @([PSCustomObject]@{
        label     = 'Teams Rooms Pro to Basic'
        desc      = 'Pro rooms that can use the free Basic licence'
        base      = 'Teams Rooms Pro to Basic'
        color     = '#ffd166'
        key       = ''
        tags      = @()
        users     = $roomsCount
        savings   = [math]::Round($roomsSavings, 0)
        savingsExact      = [math]::Round($roomsSavings, 2)
        complianceSavings = [decimal]0
        residual  = [decimal]0
        countOnly = $false
        tier      = 2
        kind      = 'tenant'
        home      = $false
    })
}
$tileData = @($poolTile) + @($roomsTiles) + @($tileData)

# ── Per-user capability data (Tab 3) ─────────────────────────────────────────
$rowsByUpn = @{}
foreach ($r in $rows) {
    $upn = $r.'User Principal Name'
    if ($upn -and -not $rowsByUpn.ContainsKey($upn)) { $rowsByUpn[$upn] = $r }
}

# Audit finding 31: a Copilot At Risk card that shows Copilot use which does not establish the paid features, or which could not be placed
# in the report period. Scenario 100 ends that card, and no other, with this request.
function Test-CopilotReviewUse {
    param($Row)
    return ($Row.'All Tags' -match '(^|;)\s*COPILOT_WATCHLIST\s*(;|$)' -and $Row.'Assessment' -match 'Confirm how the account uses Copilot before any decision on the license')
}

# Both account views use the same order, including ties and missing display names.
$orderedUsers = @($userData | Sort-Object -Stable -Culture en-US -CaseSensitive @{Expression='Savings'; Descending=$true},
    { if ($_.Name) { $_.Name } else { $_.UPN } },UPN)
$capUsers = @($orderedUsers | ForEach-Object {
    $u = $_
    if ($rowsByUpn.ContainsKey($u.UPN)) {
        $r = $rowsByUpn[$u.UPN]
        # Copilot is USED in the Provisioned vs Used matrix when the usage report lists an app for the account OR the row carries
        # COPILOT_ACTIVE: the card reports the person at work and the column reports the usage report, and the two can differ (a prompt
        # the audit log verified is a person at work with this column blank). The tag is an exact token after the '; ' split, like every
        # tag read on this page. Audit finding 31: a holder at risk with use that does not establish the paid features, or that could not
        # be dated, is neither used nor unused. The cell says Review, and the executive summary and the Copilot tab do not count them active.
        $coReview = Test-CopilotReviewUse -Row $r
        $coUsed = -not $coReview -and [bool]($r.'Copilot Active Apps' -and $r.'Copilot Active Apps' -ne '')
        if (-not $coUsed) { $coUsed = @("$($r.'All Tags')" -split ';\s*' | ForEach-Object { $_.Trim() }) -contains 'COPILOT_ACTIVE' }
        [PSCustomObject]@{
            n   = $u.Name
            upn = $u.UPN
            cat  = $u.Category
            tags = $u.Tags
            sav  = $u.Savings
            comp = $u.CompCost
            ex   = ($r.'Has Exchange License'   -eq 'True')
            exU = ($r.'Exchange Intensity'     -and $r.'Exchange Intensity'   -notmatch '^(Low|None|)$')
            exI = if ($r.'Exchange Intensity') { $r.'Exchange Intensity' } else { '' }
            tm  = ($r.'Has Teams License'      -eq 'True')
            tmU = ($r.'Teams Intensity'        -and $r.'Teams Intensity'      -notmatch '^(Low|None|)$')
            tmI = if ($r.'Teams Intensity') { $r.'Teams Intensity' } else { '' }
            dt  = ($r.'No Desktop Apps'        -ne 'True' -and ($r.'Has Exchange License' -eq 'True' -or $r.'Has Teams License' -eq 'True' -or $r.'Has OneDrive License' -eq 'True' -or $r.'Has SharePoint License' -eq 'True'))
            dtU = ($r.'Uses Desktop Apps'      -eq 'True')
            od  = ($r.'Has OneDrive License'   -eq 'True')
            odU = ($r.'OneDrive Intensity'     -and $r.'OneDrive Intensity'   -notmatch '^(Low|None|)$')
            odI = if ($r.'OneDrive Intensity') { $r.'OneDrive Intensity' } else { '' }
            sp  = ($r.'Has SharePoint License' -eq 'True')
            spU = ($r.'SharePoint Intensity'   -and $r.'SharePoint Intensity' -notmatch '^(Low|None|)$')
            spI = if ($r.'SharePoint Intensity') { $r.'SharePoint Intensity' } else { '' }
            co  = [bool]($r.'License Friendly Names' -match 'Copilot')
            coU = $coUsed
            coI = if ($coReview) { 'Review' } else { '' }
            adm = if ($r.'Admin Privilege Level') { $r.'Admin Privilege Level' } else { '' }
        }
    }
})

# ── KPI extraction from executive summary ─────────────────────────────────────
$kpiTotalSpend  = [decimal]0
$kpiSavingsPot  = [decimal]0
$kpiTotalUsers  = $rows.Count
# Single source of truth: $userData already excludes No Findings / Unlicensed rows AND pure
# Copilot-Active rows (savings=0, compliance=0 -- Copilot tab only), which is exactly the
# "actionable findings" population. Deriving the KPI from it means the KPI and the by-user
# tab count structurally cannot diverge again (the PR #118 label split this retires).
# The `$userData = @($userData)` wrap upstream is load-bearing for this line: under
# Set-StrictMode -Version 2 a $null $userData (every row filtered out) would throw on .Count,
# so the wrap must not be "simplified" away.
$kpiWithRec     = $userData.Count

if ($summaryRows) {
    $ovTotalSpend = $summaryRows | Where-Object { $_.'Category' -match 'Total Annual M365 Spend' }
    if ($ovTotalSpend) { $kpiTotalSpend = Parse-Decimal ($ovTotalSpend | Select-Object -First 1).'Annual Amount (EUR)' }
}
# Tenant display name (from exec summary Overview/Tenant row, if present)
$tenantDisplayName = ""
if ($summaryRows) {
    $tenantRow = $summaryRows | Where-Object { $_.'Tier' -eq 'Overview' -and $_.'Category' -eq 'Tenant' } | Select-Object -First 1
    if ($tenantRow) { $tenantDisplayName = ConvertTo-HtmlSafe ([string]$tenantRow.'Users') }
}
if ($kpiTotalSpend -eq 0) {
    # No executive summary row to read (an output folder without one): the sum of the user rows. 'Annual License
    # Cost (EUR)' is the ASSESSABLE cost, so the Dynamics 365 app licences the audit counts in spend but does not
    # assess come from their own column, property-guarded because an older CSV has none. The tenant-level
    # subscriptions (storage, capacity, one plan) sit in NO user row: this fallback cannot see them, so a KPI built
    # from the rows alone reads short by that term. The executive summary row is the only source of it.
    $kpiTotalSpend = ConvertTo-StableDecimal (($rows | ForEach-Object { Parse-Decimal $_.'Annual License Cost (EUR)' } | Measure-Object -Sum).Sum)
    $kpiFallbackDynamics = ConvertTo-StableDecimal (($rows | ForEach-Object {
        if ($_.PSObject.Properties['Unassessed Licence Cost (EUR)']) { Parse-Decimal $_.'Unassessed Licence Cost (EUR)' } else { [decimal]0 }
    } | Measure-Object -Sum).Sum)
    $kpiTotalSpend += $kpiFallbackDynamics
    # The tooltip splits "per-user assigned" from the counted-not-assessed terms with the Spend rows, which this folder does not
    # have. The column the fallback just summed is the Dynamics term, so name it there too: left at 0 the tooltip would call
    # the Dynamics cost "per-user assigned". The tenant-level term has no source here and stays 0.
    if (-not $spendDynamicsRow) { $spendDynamics = $kpiFallbackDynamics }
    # ... and the booked part of it, from column 108 (property-guarded: an older CSV has none), so the tooltip does not call a Dynamics amount that a
    # removal books "not assessed" on a folder without an executive summary either.
    $kpiFallbackClaimed = ConvertTo-StableDecimal (($rows | ForEach-Object {
        if ($_.PSObject.Properties['Unassessed Licence Claimed (EUR)']) { Parse-Decimal $_.'Unassessed Licence Claimed (EUR)' } else { [decimal]0 }
    } | Measure-Object -Sum).Sum)
    if (-not $spendDynamicsClaimedRow) { $spendDynamicsClaimed = $kpiFallbackClaimed }
}
# Headline savings = per-user savings (each user counted once) + unassigned pool waste + the Teams Rooms Pro
# to Basic amount (the two tenant-level terms no user row books).
# Sum the UNFILTERED $rows (one row per user), NOT $userData: the money KPIs are whole-tenant
# aggregates by contract, independent of which rows qualify as assessment-view members. The
# two sets happen to yield the same figure today -- a row is only held back from $userData
# for being a PURE Copilot-Active row, which contributes 0 to savings and 0 to compliance by
# definition -- so $rows is kept precisely to preserve that independence: if the membership
# rule ever widens, the headline must not silently move with it. The exec summary (SummaryEngine)
# and the remediation plan both count those unfiltered, so the heatmap KPI MUST too,
# otherwise the three deliverables disagree on the headline figure (audit #4 / crit gap 6).
# Do NOT sum $tileData savings here -- tiles can overlap (a user with two findings appears
# in two tiles), inflating the figure. For the same reason the Rooms term is $roomsSavings (the exec
# summary's total row), never the Rooms tile: the exec summary, the remediation plan and this KPI must
# all agree on the headline, and the plan's Totals.SavingsEUR carries the same Rooms package.
$kpiSavingsPot = (ConvertTo-StableDecimal (($rows | ForEach-Object { Parse-Decimal $_.'Estimated Annual Savings (EUR)' } | Measure-Object -Sum).Sum)) + $unassignedWaste + $roomsSavings
# Exec summary Total Annual M365 Spend already includes unassigned pool waste - use as-is
$kpiTotalSpendWithPool = $kpiTotalSpend
$kpiSavingsPct = if ($kpiTotalSpendWithPool -gt 0) { [math]::Round($kpiSavingsPot / $kpiTotalSpendWithPool * 100, 1) } else { 0 }
$kpiCompCost  = ConvertTo-StableDecimal (($rows | ForEach-Object { Parse-Decimal $_.'Estimated Compliance Cost (EUR)' } | Measure-Object -Sum).Sum)
$kpiCompUsers = @($rows | Where-Object { (Parse-Decimal $_.'Estimated Compliance Cost (EUR)') -gt 0 }).Count

# The "Potential Annual Savings" breakdown prints two rounded parts (per-user savings +
# unassigned pool; a third, the Teams Rooms Pro to Basic amount, when the tenant has one)
# that must sum EXACTLY to the printed whole (kpiSavingsPot, also
# independently rounded) -- rounding each part on its own can be off by 1 from rounding the
# sum (a real run printed 24249 + 83412 = 107661 against a headline of 107660, since each
# part was N0-rounded independently). Deriving the per-user part from the rounded whole
# minus the rounded pool (and Rooms) terms guarantees the printed parts always reconcile to the headline.
# SOLE CONSUMER is now that tile's hover title= tooltip: the breakdown used to ALSO print as
# a second visible sub-line, removed 2026-07-26 as duplication of the tooltip it sits on.
# Keep the derivation anyway -- the tooltip formats the same pair and would drift back into
# the off-by-one above if either figure were re-rounded independently at the call site.
$_kpiPoolR    = [math]::Round($unassignedWaste, 0)
$_kpiRoomsR   = [math]::Round($roomsSavings, 0)
$_kpiPerUserR = [math]::Round($kpiSavingsPot, 0) - $_kpiPoolR - $_kpiRoomsR
# Named in the tooltip only when the tenant has a Rooms amount, so every other tenant's tooltip reads as before.
$_kpiRoomsTip = if ($roomsSavings -gt 0) { " + Teams Rooms Pro to Basic: &euro;$([string]::Format([cultureinfo]::InvariantCulture, '{0:N0}', $_kpiRoomsR))" } else { '' }
# The Total Annual Spend tile's tooltip: per-user assigned (the assessable cost), then the two counted-not-assessed terms
# when the tenant has them, then the pool. A tenant with neither term reads exactly as before.
$_kpiAssignedTip = [string]::Format([cultureinfo]::InvariantCulture, '{0:N0}', $kpiTotalSpend - $unassignedWaste - $spendDynamics - $spendTenantLevel)
$_kpiSpendTermsTip = ''
if ($spendDynamics -gt 0) {
    # Counted, and partly BOOKED when a sign-in-based removal claims some of it: the headline holds that part through the user rows, so the tooltip must
    # not call the whole amount unassessed. Neither the spend KPI's value nor the savings KPI moves; only this sentence.
    if ($spendDynamicsClaimed -gt 0) { $_kpiSpendTermsTip += " + Dynamics 365 licences (counted): &euro;$([string]::Format([cultureinfo]::InvariantCulture, '{0:N0}', $spendDynamics)), of which &euro;$([string]::Format([cultureinfo]::InvariantCulture, '{0:N0}', $spendDynamicsClaimed)) is booked for removal" }
    else { $_kpiSpendTermsTip += " + Dynamics 365 licences (counted, not assessed): &euro;$([string]::Format([cultureinfo]::InvariantCulture, '{0:N0}', $spendDynamics))" }
}
if ($spendTenantLevel -gt 0) { $_kpiSpendTermsTip += " + Tenant-level subscriptions: &euro;$([string]::Format([cultureinfo]::InvariantCulture, '{0:N0}', $spendTenantLevel))" }

# ── JSON helpers ──────────────────────────────────────────────────────────────
function To-JsonString([object]$obj) {
    $json = ConvertTo-Json -InputObject $obj -Depth 5 -Compress
    # HTML-harden the serialized JSON: a literal '</script>' inside a string value
    # (e.g. a tenant display name or SKU friendly name) would otherwise terminate the
    # inline <script> block before escHtml() ever runs. \uXXXX escapes are valid JSON,
    # round-trip losslessly through JS object-literal parsing, and are inert in markup.
    # KEEP IN SYNC with To-JsonString in M365-RemediationPlan.ps1 (which uses -Depth 12).
    $bs = [string][char]92   # backslash from its char code so no tooling collapses the escape
    return $json.Replace('&', $bs + 'u0026').Replace('<', $bs + 'u003c').Replace('>', $bs + 'u003e')
}

# ── Prepare JS data ───────────────────────────────────────────────────────────
# EXPLICIT field list, so a field added to the $userData projection above does NOT reach the
# USERS embed until it is named here as well -- which is why the four Power BI columns, and
# the entitlement verdict beside them, appear in both places. The modal reads only what this
# Select-Object emits.
$userProjection = @{}
if (-not $hasAssessmentDisplay) { $userProjection.ExcludeProperty = 'AssessmentSummary','AssessmentDetails' }
$topUsers = @($orderedUsers |
    Select-Object @userProjection Name, UPN, Dept, Cost, Savings, CompCost, Category, Tier, Primary, Tags, RawTags, SavingFindings, Licenses, Unlicensed, Rec, AdminPriv, CpApps, Conf,
                  AssessmentSummary, AssessmentDetails, PbiRole, PbiEvents, PbiLast, PbiClients, PbiEntitlement)

$skuJs = @($skuData | ForEach-Object {
    $catArr = @($_.Categories.GetEnumerator() | Sort-Object -Stable -Culture en-US -CaseSensitive @{Expression='Value'; Descending=$true},Key | Select-Object -First 5 |
        ForEach-Object { @{ cat=$_.Key; val=[math]::Round($_.Value,2) } })
    [PSCustomObject]@{
        lic   = $_.License
        waste = [math]::Round($_.Waste, 2)
        users = $_.Users
        cats  = $catArr
    }
})

# The seat suffix of a pool row. A row that counts only the seats shown to be paid also says how many are unassigned in
# all; that number travels as inAll, so the page can say "3 paid of 8" (a row counting every seat carries no inAll).
$poolSuffix = '\s*\(\d+/\d+\s+unassigned(?:\s+paid,\s+(\d+)\s+unassigned\s+in\s+all)?\)\s*$'
$poolSkuRows = @($summaryRows | Where-Object { $_.'Tier' -eq 'Pool' -and $_.'Category' -notmatch 'TOTAL' } | ForEach-Object {
    $suffix = [regex]::Match("$($_.'Category')", $poolSuffix)
    $poolRow = [ordered]@{
        sku        = ($_.'Category' -replace $poolSuffix, '').Trim()
        unassigned = [int](($_.'Users' -replace '\D','') -replace '^$','0')
        waste      = [math]::Round((Parse-Decimal $_.'Annual Amount (EUR)'), 2)
    }
    if ($suffix.Success -and $suffix.Groups[1].Success) { $poolRow.inAll = [int]$suffix.Groups[1].Value }
    [PSCustomObject]$poolRow
} | Sort-Object -Stable -Culture en-US -CaseSensitive @{Expression='waste'; Descending=$true},sku)

# Pre-compute per-SKU: total group members and overlaps (for direct-only calculation)
$_skuGroupTotals = @{}
foreach ($gr in $groupRows) {
    $sk = ($gr.'Assigned Licenses' -replace '\s*\(\d+ plans? disabled\)', '').Trim()
    if (-not $_skuGroupTotals.ContainsKey($sk)) { $_skuGroupTotals[$sk] = @{ Members = 0; Overlap = 0; Unknown = $false } }
    # Sign-aware parse: a failed member-count lookup is exported as -1, and the old
    # '\D' strip turned "-1" into 1 (inflated the per-SKU aggregate). A single unknown also invalidates the direct-only estimate.
    $_grMembers = [int]($gr.'Member Count' -replace '[^-\d]','')
    if ($_grMembers -lt 0) { $_skuGroupTotals[$sk].Unknown = $true }
    if ($_grMembers -gt 0) { $_skuGroupTotals[$sk].Members += $_grMembers }
    $_skuGroupTotals[$sk].Overlap += [int]($gr.'Also Direct' -replace '\D','')
}

$groupJs = @($groupRows | ForEach-Object {
    $rawSku   = $_.'Assigned Licenses'
    # Strip plan-disabled annotations like "SPE_E5 (1 plans disabled)" → "SPE_E5"
    $skuClean = ($rawSku -replace '\s*\(\d+ plans? disabled\)', '').Trim()
    $skuSeats = ''
    $directOnly = -1  # -1 = unknown
    if ($skuInvLookup.ContainsKey($skuClean)) {
        $inv = $skuInvLookup[$skuClean]
        $skuSeats = "$($inv.Consumed)/$($inv.Total)"
        # Direct-only = consumed - (group members across all groups for this SKU)
        # Member count already includes overlap users (they are group members who ALSO have direct)
        if ($_skuGroupTotals.ContainsKey($skuClean) -and -not $_skuGroupTotals[$skuClean].Unknown) {
            $directOnly = [Math]::Max(0, $inv.Consumed - $_skuGroupTotals[$skuClean].Members)
        }
    }
    [PSCustomObject]@{
        name      = $_.'Group Name'
        type      = $_.'Membership Type'
        members   = [int]($_.'Member Count' -replace '[^-\d]','')  # -1 = count unavailable, rendered as '?'
        direct    = [int]($_.'Also Direct' -replace '\D','')
        skus      = Format-LoaLicenseList $rawSku
        skuSeats  = $skuSeats
        directOnly = $directOnly
        count     = [int]($_.'License Count' -replace '\D','')
    }
} | Sort-Object -Stable -Culture en-US -CaseSensitive @{Expression='members';Descending=$true},name,skus,type,direct)

# ── Subscription lifecycle alerts from exec CSV ──────────────────────────────
$subAlerts = @($summaryRows | Where-Object { $_.'Tier' -eq 'Sub' } | ForEach-Object {
    $daysStr = $_.'Pct of Spend' -replace '[^-\d]',''
    $statusRaw = [string]$_.'Annual Amount (EUR)'    # "Suspended", "Warning", "Enabled", "Enabled (Trial)", "LockedOut"
    # $daysStr is empty when SummaryEngine emitted 'N/A' (no real lifecycle date -- e.g. a
    # Suspended/LockedOut sub never carries one). $days stays $null rather than defaulting
    # to 0, which would render as a fabricated "0d remaining" -- the same false-urgency bug
    # class as the 999-day sentinel this replaced.
    $days = if ($daysStr -ne '') { [int]$daysStr } else { $null }
    $seatsRaw = [string]$_.'Users'          # e.g. "22/0" (consumed/prepaid)
    $consumed = 0
    if ($seatsRaw -match '^(\d+)/') { $consumed = [int]$Matches[1] }
    [PSCustomObject]@{
        sku      = $_.'Category'
        seats    = $seatsRaw
        consumed = $consumed
        status   = ($statusRaw -replace '\s*\(Trial\)','')
        trial    = ($statusRaw -match '\(Trial\)')
        days     = $days
        # Renewal date as a planning cue for healthy auto-renewing subs (seat
        # reductions must land before this date) -- computed at report time;
        # $null when there is no known date (already-expired or unknown)
        renewDate = if ($null -ne $days -and $days -ge 0) { $auditDate.AddDays($days).ToString('dd/MM/yyyy') } else { $null }
    }
    # Rows with no known date are the most urgent (LockedOut/Suspended with users still
    # assigned -- access is already gone or going), so sort them ahead of any dated row.
    # Two-part key (group flag, then real days): a single "-1 sentinel" key would put a
    # genuinely-expired dated row (days e.g. -5) ahead of an unknown-date row, since
    # -5 < -1 -- the group flag guarantees unknown-date rows sort first regardless of how
    # negative a real day value goes.
} | Sort-Object -Stable -Culture en-US -CaseSensitive { if ($null -eq $_.days) { 0 } else { 1 } }, { if ($null -eq $_.days) { 0 } else { $_.days } },sku,status,seats,trial)

# ── Department list for filter ───────────────────────────────────────────────
$allDepts = @($userData | Where-Object { $_.Dept -and $_.Dept -ne '(No Department)' } | ForEach-Object { $_.Dept } | Sort-Object -Unique)

# ── Copilot ROI data from exec CSV ───────────────────────────────────────────
$copilotRoi = @{}
foreach ($cr in @($summaryRows | Where-Object { $_.'Tier' -eq 'Copilot' })) {
    $copilotRoi[$cr.'Category'] = $cr.'Users'
}
# -- Copilot audit-log state (audit-log PR 3, Task 6) ---------------------------------------------------------------------
# ONE tenant-wide state that every Copilot audit surface of this page follows: the per-holder fields embedded in CP_HOLDERS, the gap
# modals' audit columns, the holder detail, the hero's median KPI and its note. It is read from the executive summary's state row
# (Tier 'Copilot', Category 'Copilot audit log: ...'), the way the Teams Rooms total is read above, and SummaryEngine writes that row
# only OUTSIDE the Unread state:
#   Copilot audit log: measured <window>                      -> Measured (the window is the text after 'measured ')
#   Copilot audit log: observed (period incomplete)           -> Observed, reason 'period incomplete'
#   Copilot audit log: observed (coverage not confirmed)      -> Observed, reason 'coverage not confirmed'
# Anything else is Unread: an absent row (no family is confirmed yet, or an older run) AND a row this reader cannot parse. It fails
# CLOSED on purpose. The user CSV keeps an unconfirmed Copilot family's positives (audit-log PR 1's contract: a positive is always
# written, for a Copilot holder), so a page that guessed a state on doubt would show an unconfirmed count as evidence (review finding
# R1). Both patterns are exact and case-sensitive ([regex]::Match is), and the reason is the closed pair Get-AuditLogCopilotSummaryState
# writes (plan decision D3): a third reason, when one is added there, has to be added here too.
$cpAuditMeasuredPattern = '^Copilot audit log: measured (?<window>\S.*)$'
$cpAuditObservedPattern = '^Copilot audit log: observed \((?<reason>period incomplete|coverage not confirmed)\)$'
$copilotAuditState = 'Unread'
$copilotAuditReason = ''
$copilotAuditWindow = ''
$cpAuditRow = @($summaryRows | Where-Object { $_.'Tier' -eq 'Copilot' -and "$($_.'Category')" -like 'Copilot audit log:*' }) | Select-Object -First 1
if ($cpAuditRow) {
    $cpAuditText = "$($cpAuditRow.'Category')".Trim()
    $cpAuditMeasured = [regex]::Match($cpAuditText, $cpAuditMeasuredPattern)
    $cpAuditObserved = [regex]::Match($cpAuditText, $cpAuditObservedPattern)
    if ($cpAuditMeasured.Success) {
        $copilotAuditState = 'Measured'
        $copilotAuditWindow = $cpAuditMeasured.Groups['window'].Value.Trim()
    } elseif ($cpAuditObserved.Success) {
        $copilotAuditState = 'Observed'
        $copilotAuditReason = $cpAuditObserved.Groups['reason'].Value
    }
}
# One cell of the user CSV, property-guarded like Mailbox Location below (an older CSV has no such column and StrictMode would throw on
# a bare read): the trimmed text, '' when the column is missing or blank.
function Get-CpAuditText {
    param($Row, [string]$Column)
    $cell = $Row.PSObject.Properties[$Column]
    if ($null -eq $cell) { return '' }
    return "$($cell.Value)".Trim()
}
# A count cell: the whole number, or '' when the cell is blank, missing or no whole non-negative number. NEVER 0 for a blank: '' is "the
# audit log was not read", and a 0 is a measured zero (PR 1 stamps one only where its absence predicate holds), so the two stay apart
# all the way to the browser.
function Get-CpAuditCount {
    param($Row, [string]$Column)
    $text = Get-CpAuditText -Row $Row -Column $Column
    $number = 0
    if ([int]::TryParse($text, [System.Globalization.NumberStyles]::Integer, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$number) -and $number -ge 0) { return $number }
    return ''
}
# Copilot per-app adoption (from userData)
$copilotHolders = @($rows | Where-Object { $_.'Assigned Licenses' -match 'Microsoft_365_Copilot|Copilot' -and $_.'Assigned Licenses' -ne '[UNLICENSED]' })
$cpAppStats = @{ Teams=0; Word=0; Excel=0; PowerPoint=0; Outlook=0; OneNote=0; Loop=0; Chat=0 }
foreach ($ch in $copilotHolders) {
    $apps = $ch.'Copilot Active Apps'
    if ($apps) {
        if ($apps -match 'Teams')      { $cpAppStats.Teams++ }
        if ($apps -match 'Word')       { $cpAppStats.Word++ }
        if ($apps -match 'Excel')      { $cpAppStats.Excel++ }
        if ($apps -match 'PowerPoint') { $cpAppStats.PowerPoint++ }
        if ($apps -match 'Outlook')    { $cpAppStats.Outlook++ }
        if ($apps -match 'OneNote')    { $cpAppStats.OneNote++ }
        if ($apps -match 'Loop')       { $cpAppStats.Loop++ }
        if ($apps -match 'Chat')       { $cpAppStats.Chat++ }
    }
}
$cpHolderJs = @($copilotHolders | ForEach-Object {
    $cpHolder = [ordered]@{
        Name   = $_.'Display Name'
        UPN    = $_.'User Principal Name'
        Dept   = if ($_.'Department') { $_.'Department' } else { '' }
        CpApps = if ($_.'Copilot Active Apps') { $_.'Copilot Active Apps' } else { '' }
        AdminPriv = if ($_.'Admin Privilege Level') { $_.'Admin Privilege Level' } else { '' }
        # CSV column 99 (PR #126). Property-guarded: a pre-#126 CSV has no such column and
        # StrictMode would throw on a bare read. '' and 'Unknown' both mean "the recipient
        # sweep could not answer", and neither may render as a confirmed no-mailbox finding.
        MbxLoc = if ($_.PSObject.Properties['Mailbox Location'] -and $_.'Mailbox Location') { $_.'Mailbox Location' } else { '' }
    }
    # The audit-log fields (CSV columns 115-119 of audit-log PR 1; audit-log PR 3, Task 6): embedded ONLY in the Observed and Measured
    # states, so in the Unread state the keys are not emitted at all and CP_HOLDERS is byte for byte what it was. The reason is that
    # the CSV keeps an unconfirmed family's positives by PR 1's contract (a positive is always written, for a holder), and the state
    # is Unread until a commit confirms a family: a field embedded whatever the state would put an unconfirmed count in front of the
    # reader as evidence (review finding R1). A count is the whole number or '' (not read, never a 0 for a blank); '' and 0 stay
    # apart so the browser can say "not read" for the first and show the second.
    if ($copilotAuditState -ne 'Unread') {
        $cpHolder['CpInteractions'] = Get-CpAuditCount -Row $_ -Column 'Copilot Interactions'
        $cpHolder['CpDays']         = Get-CpAuditCount -Row $_ -Column 'Copilot Days Active'
        $cpHolder['CpHosts']        = Get-CpAuditText -Row $_ -Column 'Copilot Hosts'
        $cpHolder['CpGrounded']     = Get-CpAuditCount -Row $_ -Column 'Copilot Grounded Interactions'
        $cpHolder['CpPrompts']      = Get-CpAuditCount -Row $_ -Column 'Copilot Prompts'
    }
    [PSCustomObject]$cpHolder
})
$jsCpHolders = To-JsonString $cpHolderJs

# The median of interactions per active holder (spec 6.4, review findings N1 and R4), computed HERE and never in the browser. The
# population is the executive summary's: a holder is a row carrying COPILOT_ACTIVE, COPILOT_WATCHLIST or COPILOT_RECLAIM in All Tags
# (so a holder with a PREREQUISITE card alone is not in it), and only a holder with a day count of 1 or more counts. A holder whose
# interactions the audit log could not date (blank Copilot Days Active beside positive interactions) has activity the records could
# not place, so it is left out of the median and COUNTED, for the KPI's note. The median is asserted in the Measured state alone: over
# the positives of an Observed read it would be a lower bound presented as a figure. $null when nothing qualifies, and the KPI is then
# not drawn. A cell is read through Get-CpAuditCount and tested by TYPE (-is [int]): '' is no reading, and 0 -eq '' is true.
$cpMedianInteractions = $null
[int]$cpMedianExcluded = 0
if ($copilotAuditState -ne 'Unread') {
    $cpMedianValues = [System.Collections.Generic.List[int]]::new()
    $cpCardTags = @('COPILOT_ACTIVE', 'COPILOT_WATCHLIST', 'COPILOT_RECLAIM')
    foreach ($medianHolder in $copilotHolders) {
        $medianTags = @("$($medianHolder.'All Tags')" -split ';\s*' | ForEach-Object { $_.Trim() })
        if (@($medianTags | Where-Object { $_ -in $cpCardTags }).Count -eq 0) { continue }
        $medianInteractions = Get-CpAuditCount -Row $medianHolder -Column 'Copilot Interactions'
        $medianDays = Get-CpAuditCount -Row $medianHolder -Column 'Copilot Days Active'
        if ($medianDays -is [int]) {
            if ($medianDays -ge 1 -and $medianInteractions -is [int]) { $cpMedianValues.Add($medianInteractions) }
        } elseif ($medianInteractions -is [int] -and $medianInteractions -gt 0) {
            $cpMedianExcluded++
        }
    }
    if ($copilotAuditState -eq 'Measured' -and $cpMedianValues.Count -gt 0) {
        $cpMedianSorted = @($cpMedianValues | Sort-Object)
        $cpMedianMid = [int][math]::Floor($cpMedianSorted.Count / 2)
        $cpMedianInteractions = if ($cpMedianSorted.Count % 2 -eq 1) { $cpMedianSorted[$cpMedianMid] } else { ($cpMedianSorted[$cpMedianMid - 1] + $cpMedianSorted[$cpMedianMid]) / 2 }
    }
}

# ── Copilot adoption trend (tenant-wide daily enabled/active users) ─────────
# Per-app active series: embedded only when the CSV actually carries the per-app
# columns -- an older-schema CSV omits the keys entirely, so the JS per-app grid
# hides itself instead of rendering unmeasured data as confirmed zeros.
$_trendAppCols = [ordered]@{
    Teams      = 'Teams Active Users'
    Chat       = 'Copilot Chat Active Users'
    Outlook    = 'Outlook Active Users'
    Loop       = 'Loop Active Users'
    Word       = 'Word Active Users'
    Excel      = 'Excel Active Users'
    PowerPoint = 'PowerPoint Active Users'
    OneNote    = 'OneNote Active Users'
}
$_trendHasAppCols = $false
if (@($copilotTrendRows).Count -gt 0) {
    $_firstTrendProps = @($copilotTrendRows[0].PSObject.Properties.Name)
    $_trendHasAppCols = @($_trendAppCols.Values | Where-Object { $_ -notin $_firstTrendProps }).Count -eq 0
}
$copilotTrendJs = @($copilotTrendRows | ForEach-Object {
    $src = $_
    $trendRow = [ordered]@{
        Date    = $src.'Report Date'
        Enabled = [int]($src.'Any App Enabled Users' -replace '\D','')
        Active  = [int]($src.'Any App Active Users' -replace '\D','')
    }
    if ($_trendHasAppCols) {
        foreach ($appKey in $_trendAppCols.Keys) {
            $raw = "$($src.($_trendAppCols[$appKey]))" -replace '\D',''
            $trendRow[$appKey] = if ($raw -eq '') { 0 } else { [int]$raw }
        }
    }
    [PSCustomObject]$trendRow
})
$jsCopilotTrend = To-JsonString $copilotTrendJs

# ── Copilot annual investment (real cost, not a hardcoded per-seat guess) ────
# KEEP-IN-SYNC: canonical productivity/business Copilot SKU set mirrors
# Helpers.psm1's $copilotProductivitySkus/$copilotBusinessSkus. This script
# doesn't import Helpers.psm1 (standalone CSV-only post-processor), so the
# price lookup is a local, minimal read of M365SkuPricing.csv rather than a
# full Initialize-SkuData call. A listed spelling with no CSV price row is skipped
# by the ContainsKey/-gt 0 guard rather than treating $0 as real (M365_Copilot was
# such a spelling until v0.9.137 priced it). Lockstep with #168/BF-076 and
# BF-127/129: SPE_E3_RPA1 is an E3 suite, not Copilot; MICROSOFT_COPILOT is not a
# Microsoft String ID; M365_Copilot is.
# Exact-token match against the "; "-split Assigned Licenses list (not -match
# substring search): "Microsoft_365_Copilot" is a literal prefix of
# "Microsoft_365_Copilot_Business", so a substring match would misattribute
# Business-tier holders to the Enterprise-tier SKU.
$copilotPriceSkus = @('Microsoft_365_Copilot', 'M365_Copilot', 'Microsoft_365_Copilot_Business', 'MICROSOFT_365_COPILOT_FOR_BUSINESS')
$copilotPrices = @{}
if (Test-Path "$repoRoot\data\M365SkuPricing.csv") {
    foreach ($priceRow in Import-Csv "$repoRoot\data\M365SkuPricing.csv") {
        if ($priceRow.SkuPartNumber -in $copilotPriceSkus) {
            # A CSV cell is a string: PowerShell's [decimal] cast parses '30.00' through a double, so on .NET 11 it keeps the
            # double's binary error. ConvertTo-StableDecimal (Helpers.psm1) converts it as .NET 10 did.
            $copilotPrices[$priceRow.SkuPartNumber] = ConvertTo-StableDecimal $priceRow.MonthlyPriceEUR
        }
    }
}
if ($ReportSnapshot -and $ReportSnapshot['Prices']) { $copilotPrices=$ReportSnapshot.Prices }
$copilotAnnualInvestment = 0
foreach ($ch in $copilotHolders) {
    $licTokens = @($ch.'Assigned Licenses' -split '; ')
    foreach ($sku in $copilotPriceSkus) {
        if ($sku -in $licTokens -and $copilotPrices.ContainsKey($sku) -and $copilotPrices[$sku] -gt 0) {
            $copilotAnnualInvestment += [math]::Round($copilotPrices[$sku] * 12, 2)
            break
        }
    }
}

# -- Welcome overlay worked-example prices (guide-content-refresh Task 4, Decision D3) --
# Computed live from M365SkuPricing.csv rather than hardcoded stale figures -- this file
# is a standalone CSV post-processor (no Initialize-SkuData import), so read the pricing
# CSV directly, same idiom as $copilotPrices above. EXCHANGESTANDARD = Exchange Online
# Plan 1, AAD_PREMIUM = Entra ID P1, ATP_ENTERPRISE = Defender for Office 365 P1 -- the
# three SKUs the worked example is actually about. A missing/unpriced row must never
# render as a false EUR 0.00 (repo convention) -- $welcomeExPriced tracks whether all
# three resolved so the markup below can fall back to wording with no figure instead.
$welcomeExSkus = @('EXCHANGESTANDARD', 'AAD_PREMIUM', 'ATP_ENTERPRISE')
$welcomeExPrices = @{}
if (Test-Path "$repoRoot\data\M365SkuPricing.csv") {
    foreach ($priceRow in Import-Csv "$repoRoot\data\M365SkuPricing.csv") {
        if ($priceRow.SkuPartNumber -in $welcomeExSkus) {
            $_welcomeExPrice = [decimal]0
            if ([decimal]::TryParse($priceRow.MonthlyPriceEUR, [System.Globalization.NumberStyles]::Number,
                [System.Globalization.CultureInfo]::InvariantCulture, [ref]$_welcomeExPrice) -and $_welcomeExPrice -gt 0) {
                $welcomeExPrices[$priceRow.SkuPartNumber] = $_welcomeExPrice
            }
        }
    }
}
if ($ReportSnapshot -and $ReportSnapshot['Prices']) {
    $welcomeExPrices=@{}
    foreach ($k in $welcomeExSkus) { if ($ReportSnapshot.Prices[$k] -gt 0) { $welcomeExPrices[$k]=$ReportSnapshot.Prices[$k] } }
}
$welcomeExPriced = @($welcomeExSkus | Where-Object { $welcomeExPrices.ContainsKey($_) }).Count -eq $welcomeExSkus.Count
$_welcomeIc = [System.Globalization.CultureInfo]::InvariantCulture
if ($welcomeExPriced) {
    $welcomeExoAnnual    = [int][math]::Round($welcomeExPrices['EXCHANGESTANDARD'] * 12, 0)
    $welcomeEntraMonthly = $welcomeExPrices['AAD_PREMIUM'].ToString('0.00', $_welcomeIc)
    $welcomeMdoMonthly   = $welcomeExPrices['ATP_ENTERPRISE'].ToString('0.00', $_welcomeIc)
    $welcomeAddAnnual    = [int][math]::Round(($welcomeExPrices['AAD_PREMIUM'] + $welcomeExPrices['ATP_ENTERPRISE']) * 12, 0)
    $welcomeExoIntro     = " (&euro;$welcomeExoAnnual/yr)"
    $welcomeSaveResult   = "&rarr; &minus;&euro;$welcomeExoAnnual/yr saved"
    $welcomeEntraLine    = "&bull; Add Entra ID P1 (&euro;$welcomeEntraMonthly/mo) for CA<br>"
    $welcomeMdoLine      = "&bull; Add MDO P1 (&euro;$welcomeMdoMonthly/mo) for Defender<br>"
    $welcomeCostResult   = "&rarr; +&euro;$welcomeAddAnnual/yr additional cost"
} else {
    # Fall back to wording with no figure -- never render a false EUR 0.00 (repo convention).
    $welcomeExoIntro     = ""
    $welcomeSaveResult   = "&rarr; License cost saved"
    $welcomeEntraLine    = "&bull; Add Entra ID P1 for CA<br>"
    $welcomeMdoLine      = "&bull; Add MDO P1 for Defender<br>"
    $welcomeCostResult   = "&rarr; Additional compliance cost (exact figure depends on your CSP/EA pricing)"
}

# Was the Copilot usage report actually measured this run? A failed download makes
# every holder's per-user usage row absent, which reads identically to genuine zero
# usage (100-CopilotAdoption.ps1's own $copilotMeasured gate exists for exactly this
# -- audit #8). The heatmap is a standalone CSV-reading post-processor with no access
# to $tenant.AvailableData, so it detects the failure via the wording that scenario
# writes on every card of an unmeasured run: a false here must not let the hero verdict
# assert a confident "majority unused" finding on data that was never actually collected
# (cubic PR #74 catch). The phrase is the one EVERY unavailable-report card shares,
# 'Copilot usage report was unavailable': RECLAIM's unmeasured arm and the audit-only ACTIVE
# lead (audit-log PR 3) say "... was unavailable this run", but the unmeasured WATCHLIST arm
# says "(the Copilot usage report was unavailable)" and carries no "this run", so the
# literal this flag matched up to audit-log PR 3 never matched it and a run whose only
# unmeasured cards were watchlist cards read as MEASURED in the hero and the gap modals
# (review finding T1). The shorter phrase still matches every older CSV. The flag stays
# independent of the audit collection's state: the two sources are collected separately.
$copilotUsageMeasured = -not (@($copilotHolders) | Where-Object { $_.'Assessment' -match 'Copilot usage report was unavailable' } | Select-Object -First 1)

# The ROI constant AssessmentDoc re-reads (one line, see the CONTRACT comment at the const). The audit keys are present ONLY outside the
# Unread state, so on an Unread run the const is what it was: the same keys, values and order (the order of the nested apps table is
# the per-process one a hashtable always had). medianInteractions is $null unless the state is Measured and a holder qualifies (JSON null).
$copilotRoiFields = [ordered]@{
    total     = $copilotHolders.Count
    # Audit finding 31 renamed three categories. The new key first, then the ones an older executive-summary CSV still carries.
    active    = [int](@('Active Users (Copilot use confirmed)', 'Active Users (Copilot usage detected)' | Where-Object { $copilotRoi.ContainsKey($_) } | ForEach-Object { $copilotRoi[$_] })[0])
    # The Watchlist category was renamed in audit-log PR 3 (review findings R3 and Q1: the population holds holders whose usage report never
    # downloaded, so it asserts no non-use): the new key first, else the old one an older executive-summary CSV still carries.
    watchlist = [int](@('Watchlist (Copilot adoption to review)', 'Watchlist (Copilot adoption to review, active M365)', 'Watchlist (zero Copilot, active M365)' | Where-Object { $copilotRoi.ContainsKey($_) } | ForEach-Object { $copilotRoi[$_] })[0])
    reclaim   = [int](@('Reclaim (no use in the report period)', 'Reclaim (zero Copilot, zero M365)' | Where-Object { $copilotRoi.ContainsKey($_) } | ForEach-Object { $copilotRoi[$_] })[0])
    annualInvestment = $copilotAnnualInvestment
    apps      = $cpAppStats
    measured  = $copilotUsageMeasured
}
# Audit finding 31: written only when there are such holders, since "ever used it" and "no recorded use" would be false for them.
$copilotReviewUse = @($copilotHolders | Where-Object { Test-CopilotReviewUse -Row $_ }).Count
if ($copilotReviewUse -gt 0) { $copilotRoiFields['reviewUse'] = $copilotReviewUse }
if ($copilotAuditState -ne 'Unread') {
    $copilotRoiFields['auditState']         = $copilotAuditState
    $copilotRoiFields['auditReason']        = $copilotAuditReason
    $copilotRoiFields['auditWindow']        = $copilotAuditWindow
    $copilotRoiFields['medianInteractions'] = $cpMedianInteractions
    $copilotRoiFields['medianExcluded']     = $cpMedianExcluded
}
$copilotRoiData = [PSCustomObject]$copilotRoiFields

# -- Copilot Adoption tab visibility (owner rule, 2026-08-28) -----------------
# THREE STATES, and the discriminator is LICENSE data, never usage data:
#   1. zero Copilot-bearing SKUs held tenant-wide  -> hide the tab entirely;
#   2. holders exist, Copilot usage report failed  -> show (hiding would mask a data gap);
#   3. holders exist with zero usage               -> show (that is the reclaim story).
# $copilotHasHolders scans the 'Assigned Licenses' CSV column with the LOCKSTEP Copilot
# spelling list ($copilotPriceSkus above -- the same exact-token set that mirrors Helpers'
# CopilotProductivitySkus + CopilotBusinessSkus and prices the tab's own investment figure),
# NOT $copilotHolders' pinned '-match Copilot' substring filter. One source of truth for
# "does this tenant hold Copilot": a future canonical spelling that the pricing/ROI side
# recognizes would otherwise show Copilot money with the tab hidden, and the mirror -- a
# substring-only hit (COPILOT_STUDIO, Security Copilot, Copilot-for-Sales, COPILOT_*_VIRAL)
# -- would surface an adoption tab whose matrix/hero measure productivity Copilot only.
# ACCEPTED CONSEQUENCE of the lockstep source: a tenant whose only Copilot-substring holders
# are Studio/Security/viral SKUs no longer gets the (all-zero) adoption tab, while CP_HOLDERS
# and COPILOT_ROI still count them (PR #134 membership pin + the const emission contract).
# OutputWriter writes 'Assigned Licenses' from the tenant's license ASSIGNMENTS, so a failed
# Copilot usage report empties per-user USAGE and never the assignment column. State 2
# therefore cannot masquerade as state 1. ($copilotUsageMeasured is itself derived by
# scanning HOLDERS' assessment text, so state 2 structurally presupposes holders.) States 2
# and 3 are indistinguishable at this layer and both resolve to "show", which is exactly the
# rule's intent: HOLDERS => tab visible. Exact-token match against the "; "-split column,
# same idiom as the price lookup above -- never a substring -match (the gate must not
# re-derive its own spelling set, drift-guarded in tests/HeatmapHtml.Tests.ps1).
#
# The nav button and the panel are OMITTED from the markup rather than merely left hidden
# client-side, for two reasons: (a) the print stylesheet forces EVERY .panel visible
# (@media print { .panel{display:block!important} }), so a nav-only gate would still print a
# Copilot page for a tenant that holds none; (b) the client-side reveal in
# renderCopilotTrendChart() fires off TREND data, which is tenant-wide telemetry that can
# exist with zero holders -- with the button absent its existing `if (tabBtn)` guard makes
# that reveal a no-op, so the license-derived rule cannot be overridden by usage data.
# ACCEPTED CONSEQUENCE (supersedes the earlier CodeRabbit "historical trend must stay
# reachable" position): on a zero-holder tenant a leftover trend history is not rendered.
# Both are the LAST entries in the tab bar / panel list, so omitting them keeps showTab()'s
# index-based .panel <-> .tab-btn pairing aligned.
$copilotHasHolders = $false
foreach ($gateRow in $rows) {
    $gateTokens = @("$($gateRow.'Assigned Licenses')" -split '; ')
    foreach ($gateSku in $copilotPriceSkus) {
        if ($gateSku -in $gateTokens) { $copilotHasHolders = $true; break }
    }
    if ($copilotHasHolders) { break }
}
$copilotTabBtnHtml = if ($copilotHasHolders) {
    '  <button class="tab-btn"        onclick="showTab(7)" id="copilot-tab-btn" style="display:none">&#129302; Copilot Adoption</button>'
} else { '' }
$copilotPanelHtml = if ($copilotHasHolders) {
@'
<!-- TAB 7: COPILOT ADOPTION & ROI -->
<div class="panel" id="panel-7">
  <div id="copilot-hero-section"></div>
  <div id="copilot-matrix-section"></div>
  <div id="copilot-trend-section"></div>
</div>
'@
} else { '' }

# ── License Inventory rows (complete estate for the Licenses & Subscriptions tab) ──
# Unlike SUB_ALERTS (exceptions) and POOL_SKUS (waste>0 only), this carries EVERY
# SKU row so the dashboard can answer "what do we actually own". Seat parses are
# sign-aware ('[^-\d]', not '\D' -- PR #30 lesson: '\D' strips a leading minus and
# silently flips an oversubscribed SKU's negative Available count).
#
# A TENANT-LEVEL subscription (a GB of extra file storage, a Dataverse capacity, a plan bought for the whole tenant, a pool of
# shared Cloud PCs) is bought, not assigned: nobody consumes it, so the inventory CSV prices it on the units BOUGHT
# (Export-SkuInventoryCsv in OutputWriter.psm1: price x 12 x Total) where every other row is priced on the seats assigned, and
# this table must name the same rows or a badge and an annual figure could disagree. The reading is Helpers.psm1's
# Test-SkuIsTenantLevel: TRUE when the part number is in the catalogue's tenantLevelSkus list (M365SkuData.json, matched
# without case; an absent or unreadable catalogue leaves the list empty) or the row's AppliesTo is 'Company' (the flag Graph
# sets on a subscription the tenant owns as a whole; an inventory CSV from an older run has no such column, which reads
# $false). This script is a standalone CSV post-processor that does not import Helpers.psm1 (see the Copilot price lookup
# above), so Test-InventoryRowTenantLevel is the local copy of that reading, and the catalogue list is read here too.
# KEEP IN SYNC with Test-SkuIsTenantLevel: tests/HeatmapHtml.Tests.ps1 compares the two on a flagged row, a listed row, a
# plain row and the spellings the helper normalises.
$tenantLevelSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
$skuCatalogueFile = Join-Path $repoRoot 'data\M365SkuData.json'
if ($skuInvRows.Count -gt 0 -and (Test-Path -LiteralPath $skuCatalogueFile)) {
    try {
        $skuCatalogue = Get-Content -LiteralPath $skuCatalogueFile -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json
        if ($skuCatalogue.PSObject.Properties['tenantLevelSkus']) {
            foreach ($tenantLevelItem in @($skuCatalogue.tenantLevelSkus)) {
                if (-not [string]::IsNullOrWhiteSpace("$tenantLevelItem")) { [void]$tenantLevelSkuSet.Add("$tenantLevelItem".Trim()) }
            }
        }
    } catch {
        Write-Warning "M365SkuData.json could not be read ($($_.Exception.Message)); the License Inventory names a tenant subscription by its AppliesTo flag alone."
    }
}
function Test-InventoryRowTenantLevel([object]$Row, [System.Collections.Generic.HashSet[string]]$TenantLevelSkus) {
    $part = ("$($Row.'SkuPartNumber')" -replace '[\u200B\uFEFF]', '').Trim()
    if ([string]::IsNullOrEmpty($part)) { return $false }
    if ($TenantLevelSkus.Contains($part)) { return $true }
    $appliesTo = $Row.PSObject.Properties['AppliesTo']
    return ($null -ne $appliesTo -and "$($appliesTo.Value)" -eq 'Company')
}
# The month a licence stopped being sold, for the Retired chip: the inventory CSV's 'Retired' column (Export-SkuInventoryCsv writes the
# catalogue's date for the part number as yyyy-MM-dd and leaves the cell blank when the catalogue does not name it) written as MM/yyyy.
# An inventory CSV from an older run has no such column, which reads ''; a blank or unparsable cell reads '' too, so no chip is ever
# drawn on a guess. KEEP IN SYNC with Helpers.psm1's Get-SkuRetiredMonth (this script does not import Helpers.psm1): the same
# 'MM/yyyy' pattern in the invariant culture. tests/HeatmapHtml.Tests.ps1 compares the two on the same part numbers.
function Get-InventoryRowRetiredMonth([object]$Row) {
    $retiredCell = $Row.PSObject.Properties['Retired']
    if ($null -eq $retiredCell) { return '' }
    $retiredText = "$($retiredCell.Value)".Trim()
    if ([string]::IsNullOrEmpty($retiredText)) { return '' }
    try {
        return [datetime]::ParseExact($retiredText, 'yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture).ToString('MM/yyyy', [System.Globalization.CultureInfo]::InvariantCulture)
    } catch {
        return ''
    }
}
$skuInventoryJs = @($skuInvRows | ForEach-Object {
    $_totRaw = "$($_.'Total')" -replace '[^-\d]',''
    $_conRaw = "$($_.'ConsumedUnits')" -replace '[^-\d]',''
    $_avaRaw = "$($_.'Available')" -replace '[^-\d]',''
    [PSCustomObject]@{
        sku       = "$($_.'SkuPartNumber')"
        name      = Format-LoaLicenseList $_.'SkuPartNumber' $_.'Friendly Name'
        total     = if ($_totRaw -match '\d') { [int]$_totRaw } else { 0 }
        consumed  = if ($_conRaw -match '\d') { [int]$_conRaw } else { 0 }
        available = if ($_avaRaw -match '\d') { [int]$_avaRaw } else { 0 }
        price     = Parse-Decimal "$($_.'Monthly Unit Price (EUR)')" -Strict
        annual    = Parse-Decimal "$($_.'Annual Total Cost (EUR)')"
        status    = "$($_.'Subscription Status')"
        renew     = "$($_.'Next Lifecycle Date')"
        trial     = ("$($_.'Is Trial')" -eq 'True')
        capState  = "$($_.'CapabilityStatus')"
        retired   = Get-InventoryRowRetiredMonth -Row $_
        tenant    = Test-InventoryRowTenantLevel -Row $_ -TenantLevelSkus $tenantLevelSkuSet
    }
})
$jsSkuInventory = To-JsonString $skuInventoryJs

$jsTopUsers  = To-JsonString $topUsers
$jsSkuData   = To-JsonString $skuJs
$hasTrialEstimate=$ReportSnapshot -and $ReportSnapshot['Public'] -and $ReportSnapshot.Public['TrialNotice']
$hasTrialValue=$hasTrialEstimate -or ($ReportSnapshot -and $ReportSnapshot['Public'] -and $ReportSnapshot.Public['HasTrialValue'])
if ($ReportSnapshot) {
    $facts=$ReportSnapshot.Facts
    if ($kpiSavingsPot -ne $facts.Potential -or $unassignedWaste -ne $facts.Pool -or
        $kpiTotalSpend -ne $facts.Spend -or ($null -ne $facts.Compliance -and $kpiCompCost -ne $facts.Compliance)) {
        throw 'Dashboard amounts disagree with the report snapshot.'
    }
    $ReportSnapshot.Tiles=@($tileData)
    $ReportSnapshot.PoolRows=@($poolSkuRows)
}
$jsTileData  = To-JsonString $tileData
$jsCapUsers  = To-JsonString $capUsers
$jsPoolSkus  = To-JsonString $poolSkuRows
$jsAllCats   = To-JsonString @($userData | ForEach-Object { $_.Category } | Sort-Object -Unique)
$jsGroups    = To-JsonString $groupJs
$jsSubAlerts = To-JsonString $subAlerts
$jsDepts     = To-JsonString $allDepts
$jsCopilotRoi = To-JsonString $copilotRoiData

$reportDate = $auditDate.ToString('MMMM yyyy', [cultureinfo]::InvariantCulture)
$genDate    = (Get-Date).ToString("dd MMM yyyy HH:mm")

# ── Pre-build JS variables for HTML template ─────────────────────────────────
$_tagDisplayJs = @{}
foreach ($k in $_tagDisplayMap.Keys) { $_tagDisplayJs[$k] = $_tagDisplayMap[$k] }
$jsTagDisplayLabels = To-JsonString $_tagDisplayJs

# Build tag → colour style map (assigns colours by category group from our palette)
$_td = Get-LoaTagDisplay
$_colorPalette       = $_td.Palette
$_tagColorAssignment = $_td.ColorAssignment
$_tagStyleMap        = $_td.StyleMap
$jsTagLabelStyleMap = To-JsonString $_tagStyleMap
$jsTagRouteMap = To-JsonString $_td.RouteMap
# Tags that can only be a row's primary when they fire ALONE (TagDisplay's
# Get-LoaNeverPrimaryWithPeersTags -- deferred highest-priority group). Injected so the
# inline JS routeOf() below can mirror Get-LoaPrimaryTag's skip exactly, instead of
# taking RawTags[0] verbatim and blanking money the row's real primary finding earned.
$jsNeverPrimaryTags = To-JsonString @($_td.NeverPrimaryWithPeers)

# ── Self-hosted fonts (PR B): embed woff2 as data: URIs so client-site laptops with ──
# blocked/slow CDN access render identically offline. Falls back to the Google Fonts
# CDN link (today's shipped behavior) when assets/fonts is absent -- this ships dormant
# until approved font files are dropped into assets/fonts/, at which point embedding
# turns on automatically with no further code change.
# KEEP IN SYNC with the identical block in M365-RemediationPlan.ps1.
$_fontCss = ''
$_fontDir = Join-Path $repoRoot 'assets' 'fonts'
$_fontMap = @(
    @{File='sora-v*-latin-regular.woff2';           Family='Sora';           Weight=400},
    @{File='sora-v*-latin-600.woff2';                Family='Sora';           Weight=600},
    @{File='sora-v*-latin-700.woff2';                Family='Sora';           Weight=700},
    @{File='sora-v*-latin-800.woff2';                Family='Sora';           Weight=800},
    @{File='jetbrains-mono-v*-latin-regular.woff2';  Family='JetBrains Mono'; Weight=400},
    @{File='jetbrains-mono-v*-latin-500.woff2';      Family='JetBrains Mono'; Weight=500},
    @{File='jetbrains-mono-v*-latin-600.woff2';      Family='JetBrains Mono'; Weight=600},
    @{File='jetbrains-mono-v*-latin-700.woff2';      Family='JetBrains Mono'; Weight=700}
)
foreach ($_f in $_fontMap) {
    # Sort-Object Name makes the -First 1 pick deterministic if more than one file
    # ever matches the wildcard (e.g. two vendored versions left in assets/fonts).
    # -ErrorAction SilentlyContinue means a missing assets/fonts directory produces
    # no error output at all -- this is the shipped-today state, not an edge case.
    $_hit = @(Get-ChildItem -Path $_fontDir -Filter $_f.File -ErrorAction SilentlyContinue | Sort-Object Name) | Select-Object -First 1
    if ($_hit) {
        $_b64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes($_hit.FullName))
        $_fontCss += "@font-face{font-family:'$($_f.Family)';font-style:normal;font-weight:$($_f.Weight);font-display:swap;src:url(data:font/woff2;base64,$_b64) format('woff2')}`n"
    }
}
$_fontsEmbedded = [bool]$_fontCss
$_fontBlock = if ($_fontsEmbedded) {
    "<style>`n$_fontCss</style>"
} else {
    '<link href="https://fonts.googleapis.com/css2?family=JetBrains+Mono:wght@400;500;600;700&family=Sora:wght@400;600;700;800&display=swap" rel="stylesheet">'
}
# CSP is built from these pieces so the embed path can drop both font-CDN origins
# entirely (data: is already allowed for the base64 src on both directives); the
# CDN-fallback path keeps them, byte-identical to the CSP shipped before this change.
$_cspStyleSrc = if ($_fontsEmbedded) { "'unsafe-inline' data:" } else { "'unsafe-inline' https://fonts.googleapis.com data:" }
$_cspFontSrc  = if ($_fontsEmbedded) { "'self' data:" } else { "'self' data: https://fonts.gstatic.com" }
$_cspContent  = "default-src 'self'; script-src 'unsafe-inline'; style-src $_cspStyleSrc; img-src 'self' data:; font-src $_cspFontSrc; connect-src 'none'; object-src 'none'; base-uri 'none'; form-action 'none'"

# ── HTML generation ───────────────────────────────────────────────────────────
if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
    Write-Verbose -Message "  Building HTML..."
} else {
    Write-Host "  Building HTML..." -ForegroundColor Gray
}

$html = @"
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<!-- Defense-in-depth CSP. This is a self-contained, file://-opened report built on inline
     scripts + inline event handlers, so script-src must allow 'unsafe-inline' (a strict
     nonce/external-script CSP would require rewriting every handler). The real XSS mitigation
     is escHtml() (JS layer) + ConvertTo-HtmlSafe (PS layer); this header just removes the
     cheap escalation surface -- no plugins, no remote/base-tag hijack, no outbound calls. -->
<meta http-equiv="Content-Security-Policy" content="$_cspContent">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>M365 License Optimization Assessment</title>
$_fontBlock
<style>
:root{
  --p-dark-navy:#111125;--p-purple:#48349a;--p-teal:#3ddad7;--p-pink:#ef6ea7;--p-peach:#ff9f80;--p-steel:#5b89b6;
  --navy-surface:#181835;--navy-card:#1e1e42;--navy-border:#2a2a55;
  --purple-dim:#362878;--purple-glow:rgba(72,52,154,.35);
  --teal-dim:rgba(61,218,215,.12);--teal-glow:rgba(61,218,215,.25);
  --pink-dim:rgba(239,110,167,.12);--pink-glow:rgba(239,110,167,.25);
  --peach-dim:rgba(255,159,128,.12);--steel-dim:rgba(91,137,182,.12);
  --text-primary:#eeeef5;--text-secondary:#9898b8;--text-dim:#6a6a8e;
  /* Semantic tokens for what used to be hardcoded (values = original dark look) */
  --overlay-hover:rgba(255,255,255,.03);--overlay-row:rgba(255,255,255,.04);
  --overlay-soft:rgba(255,255,255,.06);--overlay-grid:rgba(255,255,255,.07);
  --overlay-med:rgba(255,255,255,.08);--overlay-strong:rgba(255,255,255,.25);
  --shadow-sm:rgba(0,0,0,.2);--shadow-md:rgba(0,0,0,.35);
  --teal-faint:rgba(61,218,215,.28);--logo-filter:brightness(0) invert(1);
  /* Sortable table headers are position:sticky over an OPAQUE resting fill, so their
     hover fill has to be opaque too -- a translucent --overlay-* token here would let
     rows scroll through the header while the pointer rests on it. That rules out the
     shared overlay tokens, so the hover carries its own value in each theme. Dark keeps
     the indigo this rule has always painted; light gets a tint of the same hue that
     --text-secondary clears WCAG AA against (5.4:1). */
  --th-hover:#362878;
  /* Renewal-urgency badges. These ALIAS the palette tokens, so the dark theme renders
     exactly as --p-peach / --p-steel do. They exist only so the LIGHT theme can carry a
     darker value of the SAME HUE: at 11px/600 the badge is body text, so it needs 4.5:1,
     and on white --p-peach manages 2.00:1 and --p-steel 3.69:1. The light values keep
     their hues (17deg and 210deg) so neither drifts toward the LockedOut red (355deg) or
     the Expired pink (333deg) -- a renewal must never read as a fault. Scoped to these
     two tokens rather than redefining --p-peach globally, which would restyle every
     other peach consumer in the file. */
  --renew-now:var(--p-peach);--renew-soon:var(--p-steel);
}
/* Light theme: viewer toggles data-theme on <html>; overrides the dark tokens above */
:root[data-theme="light"]{
  color-scheme:light;
  --p-dark-navy:#eef0f7;--navy-surface:#ffffff;--navy-card:#ffffff;--navy-border:#e1e4ef;
  --text-primary:#1b1d2b;--text-secondary:#54586e;--text-dim:#8a8ea6;
  /* 5.18:1 and 4.51:1 on the white card -- same hues as the dark-theme peach/steel. */
  --renew-now:#c2410c;--renew-soon:#4b7aa9;
  --p-teal:#0e9c99;--purple-glow:rgba(72,52,154,.12);--teal-dim:rgba(14,156,153,.10);
  --overlay-hover:rgba(20,22,45,.03);--overlay-row:rgba(20,22,45,.06);
  --overlay-soft:rgba(20,22,45,.05);--overlay-grid:rgba(20,22,45,.10);
  --overlay-med:rgba(20,22,45,.10);--overlay-strong:rgba(20,22,45,.30);
  --shadow-sm:rgba(30,35,80,.08);--shadow-md:rgba(30,35,80,.14);
  --teal-faint:rgba(14,156,153,.28);--logo-filter:none;
  --th-hover:#e4e0f4;
}
/* color-scheme must FOLLOW the chosen theme, not the OS. It governs everything the
   BROWSER paints rather than this stylesheet: the text-selection highlight, scrollbars,
   and form controls. Declared statically as "light dark" it meant "use the OS
   preference" -- so a viewer on a dark OS who toggled this page to light kept getting
   dark-mode UA colours, most visibly a dark purple selection block over light rows.
   The light override lives in the :root[data-theme="light"] block below. */
html{color-scheme:dark}
*{box-sizing:border-box;margin:0;padding:0}
/* Styled scrollbars */
*::-webkit-scrollbar{width:8px;height:8px}
*::-webkit-scrollbar-track{background:var(--overlay-hover);border-radius:4px}
*::-webkit-scrollbar-thumb{background:rgba(61,218,215,.25);border-radius:4px}
*::-webkit-scrollbar-thumb:hover{background:rgba(61,218,215,.4)}
*{scrollbar-width:thin;scrollbar-color:rgba(61,218,215,.25) var(--overlay-hover)}
body{font-family:'Sora',-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,sans-serif;background:var(--p-dark-navy);color:var(--text-primary);font-size:14px;line-height:1.6;transition:background .2s ease,color .2s ease}
body::after{content:'';position:fixed;inset:0;pointer-events:none;z-index:9999;opacity:.025;background-image:url("data:image/svg+xml,%3Csvg viewBox='0 0 256 256' xmlns='http://www.w3.org/2000/svg'%3E%3Cfilter id='n'%3E%3CfeTurbulence type='fractalNoise' baseFrequency='0.85' numOctaves='4' stitchTiles='stitch'/%3E%3C/filter%3E%3Crect width='100%25' height='100%25' filter='url(%23n)'/%3E%3C/svg%3E");background-size:128px 128px}
header{position:relative;background:var(--navy-surface);color:var(--text-primary);padding:32px 32px 24px;overflow:hidden}
header::before{content:'';position:absolute;inset:0;background:radial-gradient(ellipse 700px 500px at 25% 20%,var(--purple-glow) 0%,transparent 70%),radial-gradient(ellipse 500px 400px at 75% 70%,rgba(61,218,215,.08) 0%,transparent 70%),radial-gradient(ellipse 400px 300px at 50% 90%,rgba(239,110,167,.05) 0%,transparent 70%);pointer-events:none}
header h1{font-family:'Sora',sans-serif;font-size:24px;font-weight:700;letter-spacing:.3px;position:relative}
header p{margin-top:4px;color:var(--text-secondary);font-size:13px;position:relative}
.disclaimer{font-size:12px;color:var(--text-secondary);margin-top:14px;font-weight:500;position:relative;overflow:hidden;white-space:nowrap}
.disclaimer-track{display:inline-flex;animation:tickerScroll 100s linear infinite}
.disclaimer-track span{padding-right:20em;flex-shrink:0}
@keyframes tickerScroll{0%{transform:translateX(0)}100%{transform:translateX(-50%)}}
.kpis{display:flex;gap:16px;margin-top:22px;flex-wrap:wrap;position:relative}
.kpi{background:var(--navy-card);border:1px solid var(--navy-border);border-radius:12px;padding:16px 22px;min-width:160px;flex:1}
.kpi .label{font-size:11px;color:var(--text-dim);text-transform:uppercase;letter-spacing:.5px}
.kpi .value{font-family:'JetBrains Mono',monospace;font-size:26px;font-weight:700;margin-top:4px}
.kpi .sub{font-size:11px;color:var(--text-dim);margin-top:2px}
.kpi.alert .value{color:var(--p-pink)}
.kpi.good .value{color:var(--p-teal)}
.tabs{display:flex;gap:0;overflow-x:auto;padding:0 32px;background:var(--navy-surface);border-bottom:1px solid var(--navy-border);position:sticky;top:0;z-index:10;box-shadow:0 2px 12px rgba(0,0,0,.3)}
.tab-btn{padding:14px 24px;cursor:pointer;font-size:13px;font-weight:500;color:var(--text-dim);border:none;background:none;border-bottom:3px solid transparent;margin-bottom:-1px;transition:all .2s;font-family:'Sora',sans-serif}
.tab-btn:hover{color:var(--text-primary)}
.tab-btn.active{color:var(--p-teal);border-bottom-color:var(--p-teal);font-weight:600}
.panel{display:none;padding:24px 32px}
.panel.active{display:block}
h2{font-family:'Sora',sans-serif;font-size:16px;font-weight:600;color:var(--p-teal);margin-bottom:4px}
.section-desc{font-size:12px;color:var(--text-dim);margin-bottom:20px}
.card{background:var(--navy-card);border:1px solid var(--navy-border);border-radius:12px;padding:20px;margin-bottom:20px;box-shadow:0 4px 20px var(--shadow-sm)}
.card h3{font-size:14px;font-weight:600;margin-bottom:14px;color:var(--text-primary)}
/* Dashboard tiles */
.dash-section-title{font-family:'Sora',sans-serif;font-size:15px;font-weight:600;color:var(--p-teal);margin-bottom:16px;padding-top:4px}
.bd-row{display:flex;align-items:center;gap:10px;padding:6px 0;border-bottom:1px solid var(--navy-border)}
.bd-row:hover{background:var(--overlay-hover);border-radius:4px}
.bd-label{width:180px;font-size:13px;color:var(--text-secondary);flex-shrink:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.bd-track{flex:1;height:22px;background:var(--overlay-soft);border-radius:4px;overflow:hidden}
.bd-fill{height:100%;border-radius:4px;transition:width .3s ease}
.bd-amt{width:90px;text-align:right;font-size:13px;font-weight:600;color:var(--text-primary);font-family:'JetBrains Mono',monospace;flex-shrink:0}
.tier-legend{font-size:12px;font-weight:400;color:var(--text-secondary);margin-left:auto;display:flex;align-items:center;white-space:nowrap}
.tier-dot{display:inline-block;width:10px;height:10px;border-radius:50%;vertical-align:middle;margin-right:5px}
.dt-tier-dot{position:absolute;top:8px;right:14px;width:8px;height:8px;border-radius:50%;opacity:.85}
.dash-tiles-grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(220px,1fr));gap:14px;margin-bottom:24px}
.dash-tile{background:var(--navy-card);border:1px solid var(--navy-border);border-radius:12px;padding:20px 22px;cursor:pointer;transition:all .18s;border-top:4px solid transparent;box-shadow:0 2px 10px var(--shadow-sm);position:relative;overflow:hidden}
.dash-tile:hover{transform:translateY(-3px);box-shadow:0 8px 28px var(--shadow-md);border-color:var(--overlay-med)}
.dash-tile.dt-active{box-shadow:0 8px 32px rgba(0,0,0,.4)}
.dash-tile.dt-zero{opacity:.35}
.dash-tile.dt-residual{border-style:dashed}
.dash-tile .dt-note{font-size:10.5px;color:var(--text-dim);margin-top:4px;line-height:1.35}
.dash-tile .dt-label{font-size:13px;font-weight:600;margin-bottom:3px;color:var(--text-primary)}
.dash-tile .dt-desc{font-size:11px;color:var(--text-dim);margin-bottom:14px;line-height:1.4;min-height:2.8em}
.dash-tile .dt-count{font-family:'JetBrains Mono',monospace;font-size:32px;font-weight:700;line-height:1}
.dash-tile .dt-savings{font-family:'JetBrains Mono',monospace;font-size:13px;font-weight:600;margin-top:5px}
.dash-tile .dt-bar{height:3px;border-radius:2px;margin-top:14px;opacity:.35}
/* Small tile cards (legacy, kept for compat) */
.tiles-grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(200px,1fr));gap:12px;margin-bottom:24px}
.tile-card{background:var(--navy-card);border:1px solid var(--navy-border);border-radius:10px;padding:16px 18px;cursor:pointer;transition:all .18s;border-left:4px solid transparent;box-shadow:0 2px 8px var(--shadow-sm);position:relative}
.tile-card:hover{transform:translateY(-2px);box-shadow:0 6px 20px rgba(0,0,0,.3)}
.tile-card.t-active{box-shadow:0 6px 24px var(--shadow-md)}
.tile-card .t-label{font-size:12px;font-weight:600;margin-bottom:2px;color:var(--text-primary)}
.tile-card .t-desc{font-size:11px;color:var(--text-dim);margin-bottom:10px}
.tile-card .t-count{font-family:'JetBrains Mono',monospace;font-size:26px;font-weight:700;line-height:1.1}
.tile-card .t-savings{font-size:12px;font-weight:500;margin-top:3px;opacity:.85}
.tile-card .t-zero{opacity:.35}
/* Copilot Adoption tab: hero verdict band (Zone 1) reuses .kpi/.kpi.good/.kpi.alert;
   App Penetration & Daily Depth matrix (Zone 3) reuses .bd-track/.bd-fill inside its own .cp-mx-* grid rows */
.cp-eyebrow{font-size:11px;color:var(--text-dim);text-transform:uppercase;letter-spacing:.5px}
.cp-verdict{font-family:'Sora',sans-serif;font-size:21px;font-weight:700;margin:4px 0 3px;letter-spacing:-.2px}
.cp-verdict .cp-em{color:var(--p-teal)}
.cp-verdict-sub{font-size:13px;color:var(--text-secondary)}
.cp-pipefoot{display:flex;align-items:center;gap:18px;flex-wrap:wrap;margin-top:16px;padding-top:14px;border-top:1px solid var(--navy-border);font-size:12px;color:var(--text-secondary)}
.cp-seg{display:flex;align-items:center;gap:7px}
.cp-dot{width:11px;height:11px;border-radius:50%;flex-shrink:0}
.cp-euro{margin-left:auto}
.cp-euro b{font-family:'JetBrains Mono',monospace;color:var(--text-primary)}
.cp-idle-callout{font-size:12px;color:var(--text-secondary);margin-top:10px}
.cp-idle-callout b{font-family:'JetBrains Mono',monospace;color:var(--text-primary)}
.cp-idle-link{color:var(--p-teal);cursor:pointer;margin-left:6px}
.cp-idle-link:hover{text-decoration:underline}
.cp-mx-head{display:grid;grid-template-columns:140px 1fr 90px 130px;gap:16px;align-items:end;font-size:11px;text-transform:uppercase;letter-spacing:.4px;color:var(--text-dim);padding-bottom:8px;border-bottom:1px solid var(--navy-border)}
.cp-mx-row{display:grid;grid-template-columns:140px 1fr 90px 130px;gap:16px;align-items:center;padding:10px 0;border-bottom:1px solid var(--overlay-hover)}
.cp-mx-row:hover{background:var(--overlay-hover)}
.cp-mx-app{font-size:13px;color:var(--text-primary)}
.cp-mx-reach{display:flex;align-items:center;gap:10px}
.cp-mx-reach .bd-track{flex:1;height:11px}
.cp-mx-reachn{font-family:'JetBrains Mono',monospace;font-size:12px;color:var(--text-secondary);min-width:56px;text-align:right}
.cp-mx-depthn{font-family:'JetBrains Mono',monospace;font-size:16px;font-weight:700;color:var(--text-primary);text-align:right}
.cp-unit{font-size:11px;color:var(--text-dim);font-weight:400}
.cp-mx-spark{cursor:default}
.cp-mx-spark svg{width:100%;height:28px;display:block}
.cp-nodata{color:var(--text-dim);font-size:11px;font-style:italic}
/* User table */
.tbl-wrap{overflow-x:auto;overflow-y:auto;max-height:calc(100vh - 220px)}
table{width:100%;border-collapse:collapse;font-size:13px}
th{background:var(--navy-surface);color:var(--text-secondary);font-weight:600;padding:10px 12px;text-align:left;border-bottom:1px solid var(--navy-border);white-space:nowrap;cursor:pointer;user-select:none;position:sticky;top:0;z-index:2}
th:hover{background:var(--th-hover)}
th .sort-icon{font-size:10px;margin-left:4px;opacity:.4}
th.sorted .sort-icon{opacity:1}
/* Direction on the two data-driven sortable tables (the User Analysis table and the
   capability matrix): their glyph is a literal down-caret in the markup, so ascending
   flips it rather than swapping the character. */
th.sorted.sort-asc .sort-icon{display:inline-block;transform:rotate(180deg)}
/* Universal sortable headers -- every table carrying .lsort gets click-to-sort columns
   (see the lsort* helpers in the script below). The indicator deliberately reuses the
   caret vocabulary above: dim on every sortable column, opaque on the active one, and
   rotated when the sort is ascending. Rendered through ::after so no header markup has
   to carry an icon span. */
table.lsort th{cursor:pointer;user-select:none}
table.lsort th::after{content:'\25BC';font-size:10px;margin-left:4px;opacity:.4;display:inline-block}
table.lsort th.lsort-active::after{opacity:1}
table.lsort th.lsort-asc::after{transform:rotate(180deg)}
td{padding:9px 12px;border-bottom:1px solid var(--overlay-row);vertical-align:middle;color:var(--text-primary)}
tr.clickable-row{cursor:pointer}
tr.clickable-row:hover td{background:rgba(61,218,215,.06)}
.savings-cell{font-family:'JetBrains Mono',monospace;font-weight:600;border-radius:4px;padding:3px 8px;display:inline-block;font-size:12px}
.compcost-cell{font-family:'JetBrains Mono',monospace;font-weight:600;border-radius:4px;padding:3px 8px;display:inline-block;font-size:12px;background:var(--p-peach);color:#0a1628}
.cat-badge{display:inline-block;padding:2px 8px;border-radius:20px;font-size:11px;font-weight:500;background:var(--purple-dim);color:#d0d0e8}
/* Assessment confidence chip -- deliberately OUTLINE-ONLY (transparent/near-transparent
   fill, visible border, 4px near-square corners) so it can never be mistaken for a tag
   bubble (renderTags/renderCatBadge: solid tinted fill, fully-rounded 20px pill, no
   border). Prominence steps down High > Medium > Review through border weight and text
   weight; Review is deliberately the quietest of the three (dashed, no crisp border, its
   own neutral wash) so a hedged finding never reads as settled as High/Medium. */
.conf-chip{display:inline-block;margin-left:8px;padding:1px 7px;border-radius:4px;font-size:10px;letter-spacing:.4px;text-transform:uppercase;background:transparent}
.conf-high{border:2px solid var(--p-teal);color:var(--p-teal);font-weight:700}
.conf-medium{border:1px solid var(--p-steel);color:var(--p-steel);font-weight:600}
.conf-review{background:var(--overlay-soft);color:var(--text-dim);border:1px dashed var(--navy-border);font-weight:500}
/* SKU bars */
.sku-row{display:flex;align-items:center;gap:12px;margin-bottom:10px}
.sku-name{width:220px;font-size:12px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;flex-shrink:0;color:var(--text-secondary)}
.sku-bar-wrap{flex:1;background:var(--overlay-soft);border-radius:4px;height:22px;overflow:hidden;position:relative}
.sku-bar{height:100%;border-radius:4px;display:flex;align-items:center;padding-left:8px;font-size:11px;font-weight:600;color:#fff;transition:width .6s ease}
.sku-amount{width:90px;font-size:12px;font-weight:600;text-align:right;flex-shrink:0;font-family:'JetBrains Mono',monospace}
.sku-users{width:60px;font-size:11px;color:var(--text-dim);text-align:right;flex-shrink:0}
/* Capability matrix */
.cap-table{width:100%;border-collapse:collapse;font-size:13px}
.cap-table th{text-align:center}
.cap-table th.user-col{text-align:left;min-width:160px}
.cap-table td{text-align:center}
.cap-table td.user-name{text-align:left}
.cap-cell{border-radius:4px;padding:3px 4px;font-size:10px;font-weight:600;display:inline-block;min-width:42px}
/* Modal */
.modal-overlay{display:none;position:fixed;inset:0;background:rgba(0,0,0,.65);z-index:1000;align-items:center;justify-content:center}
.modal-overlay.open{display:flex}
.modal-box{background:var(--navy-card);border:1px solid var(--navy-border);border-radius:14px;padding:28px 32px;max-width:1800px;width:96%;max-height:92vh;overflow-y:auto;position:relative;box-shadow:0 24px 80px rgba(0,0,0,.5)}
.modal-close{position:absolute;top:14px;right:18px;border:none;background:none;font-size:22px;cursor:pointer;color:var(--text-dim);line-height:1;padding:2px 6px;border-radius:4px}
.modal-close:hover{background:var(--overlay-med);color:var(--text-primary)}
$(Get-LoaAssessmentStyles)
.modal-divider{border:none;border-top:1px solid var(--navy-border);margin:16px 0}
/* Utilities */
.text-muted{color:var(--text-dim)}
.filter-row{display:flex;gap:12px;margin-bottom:16px;align-items:center;flex-wrap:wrap}
.filter-row input,.filter-row select{padding:7px 12px;border:1px solid var(--navy-border);border-radius:6px;font-size:13px;outline:none;background:var(--navy-surface);color:var(--text-primary)}
.filter-row input:focus,.filter-row select:focus{border-color:var(--p-teal)}
.filter-row input::placeholder{color:var(--text-dim)}
.filter-row input[type=checkbox]{width:auto;padding:0;border:none;background:none;accent-color:var(--p-teal)}
.filter-toggle{display:flex;align-items:center;gap:6px;font-size:13px;color:var(--text-secondary);cursor:pointer;user-select:none;white-space:nowrap}
.badge-count{background:var(--p-purple);color:#fff;border-radius:10px;padding:1px 8px;font-size:11px;margin-left:6px}
/* Welcome overlay */
.welcome-overlay{display:none;position:fixed;inset:0;background:rgba(0,0,0,.72);z-index:2000;align-items:center;justify-content:center}
.welcome-overlay.open{display:flex}
.welcome-box{background:var(--navy-card);border:1px solid var(--navy-border);border-radius:14px;padding:36px 40px;max-width:820px;width:92%;max-height:88vh;overflow-y:auto;position:relative;box-shadow:0 24px 80px rgba(0,0,0,.5)}
.welcome-box h2{margin:0 0 6px;font-size:20px;color:var(--p-teal)}
.welcome-box h3{margin:18px 0 8px;font-size:15px;color:var(--text-primary)}
.welcome-box p,.welcome-box li{font-size:13px;line-height:1.7;color:var(--text-secondary)}
.welcome-box ul{margin:4px 0 0 18px;padding:0}
.welcome-box li{margin-bottom:2px}
.welcome-step{display:flex;gap:12px;align-items:flex-start;margin:10px 0}
.welcome-step .ws-n{flex:0 0 22px;height:22px;border-radius:50%;background:var(--p-teal);color:var(--p-dark-navy);font-weight:700;font-size:12px;display:flex;align-items:center;justify-content:center}
.welcome-step .ws-cap{display:block;font-size:12px;color:var(--text-dim);margin-top:2px}
.welcome-paths{display:flex;gap:16px;margin:14px 0}
.welcome-path{flex:1;background:var(--navy-surface);border:1px solid var(--navy-border);border-radius:10px;padding:16px}
.welcome-path h4{margin:0 0 8px;font-size:13px;font-weight:700}
.welcome-path.save h4{color:var(--p-teal)}
.welcome-path.cost h4{color:var(--p-peach)}
.welcome-path ul{margin:4px 0 0 14px}
.welcome-path li{font-size:12px;line-height:1.6}
.welcome-example{background:var(--navy-surface);border:1px solid var(--navy-border);border-radius:10px;padding:16px;margin:12px 0}
.welcome-example h4{margin:0 0 10px;font-size:13px;color:var(--text-primary)}
.welcome-example .ex-cols{display:flex;gap:14px}
.welcome-example .ex-col{flex:1;font-size:12px;line-height:1.6;color:var(--text-secondary)}
.welcome-example .ex-col strong{display:block;margin-bottom:4px;font-size:12px}
.welcome-example .ex-col.save strong{color:var(--p-teal)}
.welcome-example .ex-col.cost strong{color:var(--p-peach)}
.welcome-example .ex-result{font-weight:700;margin-top:6px}
.welcome-example .ex-result.save{color:var(--p-teal)}
.welcome-example .ex-result.cost{color:var(--p-peach)}
.welcome-footer{display:flex;align-items:center;justify-content:space-between;margin-top:20px;padding-top:16px;border-top:1px solid var(--navy-border)}
.welcome-footer label{font-size:12px;color:var(--text-dim);cursor:pointer;display:flex;align-items:center;gap:6px}
.welcome-footer input[type=checkbox]{accent-color:var(--p-teal)}
.welcome-btn{background:var(--p-teal);color:var(--p-dark-navy);border:none;border-radius:8px;padding:10px 28px;font-size:13px;font-weight:700;cursor:pointer;letter-spacing:.3px}
.welcome-btn:hover{filter:brightness(1.1)}
/* --text-secondary, not --text-dim: at 12px these header buttons are body text, so they
   need 4.5:1. --text-dim gave 3.60:1 on the dark background and 2.84:1 on the light one --
   both below WCAG AA, and dim enough that the theme toggle was genuinely easy to miss.
   --text-secondary is 6.65:1 / 6.15:1 and matches what M365-RemediationPlan.ps1 already
   uses for the identical control. */
.info-btn{background:none;border:1px solid var(--navy-border);border-radius:6px;padding:4px 10px;font-size:12px;color:var(--text-secondary);cursor:pointer;margin-left:8px;vertical-align:middle}
.info-btn:hover{border-color:var(--p-teal);color:var(--p-teal)}
@media(max-width:700px){.welcome-paths,.welcome-example .ex-cols{flex-direction:column}}
@media print{.tabs{position:static}.panel{display:block!important;page-break-before:always}.panel:first-of-type{page-break-before:auto}.modal-overlay{display:none!important}.welcome-overlay{display:none!important}}
.ctip{position:fixed;z-index:10000;max-width:360px;padding:10px 14px;background:rgba(20,20,40,.96);border:1px solid rgba(61,218,215,.25);border-radius:8px;color:#d0d0e4;font-size:12px;line-height:1.5;pointer-events:none;opacity:0;transition:opacity .15s;box-shadow:0 4px 20px rgba(0,0,0,.4);backdrop-filter:blur(8px);white-space:pre-line}
.ctip.show{opacity:1}
</style>
</head>
<body>
<!-- Pre-paint theme boot: apply saved choice, else follow OS, before first paint -->
<script>
(function(){try{
  var t=localStorage.getItem('loaTheme');
  if(!t){t=window.matchMedia&&window.matchMedia('(prefers-color-scheme: light)').matches?'light':'dark';}
  if(t==='light'){document.documentElement.setAttribute('data-theme','light');}
}catch(e){}})();
</script>

<!-- ── Modal ─────────────────────────────────────────────────────────────── -->
<div class="modal-overlay" id="modal-overlay" onclick="if(event.target===this)closeModal()">
  <div class="modal-box" id="modal-box">
    <button class="modal-close" onclick="event.stopPropagation();closeModal()">&#215;</button>
    <div id="modal-content"></div>
  </div>
</div>

<!-- ── Welcome overlay ──────────────────────────────────────────────────── -->
<div class="welcome-overlay" id="welcome-overlay" onclick="if(event.target===this)closeWelcome()">
  <div class="welcome-box">
    <h2>Understanding This Assessment</h2>
    <div class="welcome-step"><span class="ws-n">1</span><div><strong>Every finding is an option, not a decision.</strong>
    <span class="ws-cap">Some findings are purely informational -- no saving, no cost, just worth a closer look.</span></div></div>
    <div class="welcome-step"><span class="ws-n">2</span><div><strong>The two headline figures are not additive.</strong>
    <span class="ws-cap">They are the outer bounds of a decision matrix:</span></div></div>
    <div class="welcome-paths">
      <div class="welcome-path save">
        <h4>PATH A &mdash; Optimize &amp; Save</h4>
        <ul>
          <li>Remove or downgrade unused licenses</li>
          <li>Convert mailboxes, descope from policies</li>
          <li>Consolidate overlapping licenses</li>
          <li>Deprovision dormant resources</li>
        </ul>
      </div>
      <div class="welcome-path cost">
        <h4>PATH B &mdash; Remediate &amp; Comply</h4>
        <ul>
          <li>Add missing licenses to close compliance gaps</li>
          <li>Upgrade SKUs to match policy requirements</li>
          <li>Maintain full coverage for security posture</li>
          <li>Accept cost to preserve current architecture</li>
        </ul>
      </div>
    </div>
    <div class="welcome-step"><span class="ws-n">3</span><div><strong>Most organizations land in between.</strong>
    <span class="ws-cap">The real outcome emerges from your per-user decisions.</span></div></div>

    <div class="welcome-example">
      <h4>Worked example &mdash; one user, two outcomes</h4>
      <p style="font-size:12px;color:var(--text-dim);margin:0 0 10px">A user holds Exchange Online Plan 1$welcomeExoIntro and is in scope of Conditional Access and Defender for Office 365 policies, but has neither entitlement assigned.</p>
      <div class="ex-cols">
        <div class="ex-col save">
          <strong>Option A &mdash; Optimize &amp; Save</strong>
          &bull; Remove Exchange Online Plan 1<br>
          &bull; Convert mailbox to Shared Mailbox<br>
          &bull; Remove from MDO &amp; CA scope<br>
          &bull; Disable sign-in if no longer active<br>
          <div class="ex-result save">$welcomeSaveResult</div>
        </div>
        <div class="ex-col cost">
          <strong>Option B &mdash; Remediate &amp; Comply</strong>
          &bull; Keep Exchange Online Plan 1<br>
          $welcomeEntraLine
          $welcomeMdoLine
          &bull; User is now fully compliant<br>
          <div class="ex-result cost">$welcomeCostResult</div>
        </div>
      </div>
    </div>

    <div class="welcome-footer">
      <label><input type="checkbox" id="welcome-hide-cb"> Don't show this again</label>
      <button class="welcome-btn" onclick="closeWelcome()">View Assessment</button>
    </div>
  </div>
</div>

<header>
<img src="data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAIoAAAAyCAYAAACDHkN8AAAKNGlDQ1BJQ0MgUHJvZmlsZQAAeJydU2dUU+kWPffe9EJLiICU0HtVIIBICb1Ir6ISkwChhBgSsBdEVHBEEZGmCDIo4ICjIyBjRRQLg2LvAzKIqOPgKDYsb0XXGn2z5r03b/aPb+21v3Pu/c7Z5wDQAkJE4mxUBSBLLJNG+nuz4xMS2cR+QIEMBLAH4PFzJKFRftEAAIG+XHZOpL83fAEC8PKa4gS4bB0QzmbD/wdVvkQqA0DCAWCaQJjDB0AKACAzTyZR6OMAwJyfoeAoTsGl8QmJAKiGgqd+5lafYj5zTwUXZIkFAKjizRJBlkDBewBgXa5cKADAQgCgMFckzAPArgCAUaY8SwSAvVbkZgl5OQA4mkKXCflpADg7AKBJoyO5ALgZACRa6ld8/ldcJlwoUxTFzZYskopS02RsM745297FhcMOEOZlCmUy63AeP4MnFbC52VkSnngRwOeaP0FN0Vt2oC/Xyd7Fycnawcb+q0b918u/CYW3n9nziE+eIay+L9pfxWXXA3AmALBNX7T5lQAdawA0bn3RjHYCKBcAtF/4qh6WYl7SZDKJq61tXl6ejUjIt1E09A/8z4C/ga/+Z6P43B/tYfsIU3jyTBlb0Td+dma2XMrOkfD4Qrb1n4f4Hyf+9TusIoUpQqlQzBeyY0XCPJE4lc3NFgtEMlG2mC0S/ycT/2Han/B5rgGA0fABmPNsQOUCE7Bf+wDHoAKWtEPh+h++hZBjQbF5cXqjn+f+Ez5t878DLVEcOaLUT3ncyGg2Xy7N/XynWEvAAwWUgQmaoAuGYAbW4ADO4Aae4AtBEAbRkABzgQ9pkAVSyIOlsAoKoRg2wVaoglpogCZohf3QAYfhBJyG83ARrsJtGIQReAzj8BImEQQhInSEgWgieogxYok4IBxkJuKLhCCRSAKSjKQiYkSOLEVWI8VIKVKF1CFNyPfIIeQEchYZQG4iQ8gY8jvyFsVQGspEdVAT1BbloF5oMBqNzkFT0QXoYrQA3YhWoPXoXrQdPYGeR6+ig+hjdAIDjIqxMH3MGuNgXCwMS8RSMCm2HCvCyrF6rBXrwnqxy9gg9gR7gyPgGDg2zhrnhgvAxeD4uAW45bgNuCrcHlw7rgd3GTeEG8d9wNPx2nhLvCs+EB+PT8Xn4Qvx5fhG/EH8KfxV/Aj+JYFAYBFMCc6EAEICIZ2whLCBsJ3QRjhOGCAMEyaIRKIm0ZLoTgwj8ogyYiGxkriXeIx4iThCfE2ikvRIDiQ/UiJJTMonlZOaSUdJl0ijpEmyCtmY7EoOIwvIi8gl5AZyF/kCeYQ8SVGlmFLcKdGUdMoqSgWllXKKcofynEqlGlBdqBFUEXUltYK6j3qGOkR9Q1OjWdC4tCSanLaRtpt2nHaT9pxOp5vQPemJdBl9I72JfpJ+j/5aiaFkoxSoJFBaoVSt1K50SempMlnZWNlLea7yYuVy5QPKF5SfqJBVTFS4KjyV5SrVKodUrqtMqDJU7VXDVLNUN6g2q55VfahGVDNR81UTqBWo7VI7qTbMwBiGDC6Dz1jNaGCcYowwCUxTZiAznVnM/I7ZzxxXV1Ofrh6rvlC9Wv2I+iALY5mwAlmZrBLWftY11tspOlO8pginrJ/SOuXSlFcaUzU8NYQaRRptGlc13mqyNX01MzQ3a3Zo3tXCaVloRWjlae3QOqX1ZCpzqttU/tSiqfun3tJGtS20I7WXaO/S7tOe0NHV8deR6FTqnNR5osvS9dRN1y3TPao7psfQm6kn0ivTO6b3iK3O9mJnsivYPexxfW39AH25fp1+v/6kgalBjEG+QZvBXUOKIccwxbDMsNtw3EjPKNRoqVGL0S1jsjHHOM14m3Gv8SsTU5M4k7UmHSYPTTVMA00Xm7aY3jGjm3mYLTCrN7tiTjDnmGeYbze/aIFaOFqkWVRbXLBELZ0sRZbbLQes8FYuVmKreqvr1jRrL+tc6xbrIRuWTYhNvk2HzVNbI9tE2822vbYf7BztMu0a7G7bq9kH2efbd9n/7mDhwHeodrgyjT7Nb9qKaZ3Tnk23nC6cvmP6DUeGY6jjWsdux/dOzk5Sp1anMWcj52TnGufrHCYnnLOBc8YF7+LtssLlsMsbVydXmet+19/crN0y3JrdHs4wnSGc0TBj2N3Anede5z44kz0zeebOmYMe+h48j3qP+56GngLPRs9RL3OvdK+9Xk+97byl3ge9X3Fducu4x30wH3+fIp9+XzXfGN8q33t+Bn6pfi1+4/6O/kv8jwfgA4IDNgdcD9QJ5Ac2BY4HOQctC+oJpgVHBVcF3w+xCJGGdIWioUGhW0LvzDKeJZ7VEQZhgWFbwu6Gm4YvCP8xghARHlEd8SDSPnJpZG8UI2peVHPUy2jv6JLo2zFmMfKY7ljl2KTYpthXcT5xpXGD8bbxy+LPJ2gliBI6E4mJsYmNiROzfWdvnT2S5JhUmHRtjumchXPOztWamzn3yDzlebx5B5LxyXHJzcnveGG8et7E/MD5NfPH+Vz+Nv5jgaegTDAmdBeWCkdT3FNKUx6muqduSR1L80grT3si4oqqRM/SA9Jr019lhGXszviYGZfZlkXKSs46JFYTZ4h7snWzF2YPSCwlhZLBBa4Lti4YlwZLG3OQnDk5nTKmTCLrk5vJ18iHcmfmVue+zovNO7BQdaF4Yd8ii0XrF40u9lv87RLcEv6S7qX6S1ctHVrmtaxuObJ8/vLuFYYrClaMrPRfuWcVZVXGqp/y7fJL81+sjlvdVaBTsLJgeI3/mpZCpUJp4fW1bmtr1+HWidb1r5+2vnL9hyJB0bliu+Ly4ncb+BvOfWP/TcU3HzembOwvcSrZsYmwSbzp2maPzXtKVUsXlw5vCd3SXsYuKyp7sXXe1rPl08trt1G2ybcNVoRUdFYaVW6qfFeVVnW12ru6rUa7Zn3Nq+2C7Zd2eO5ordWpLa59u1O080adf117vUl9+S7CrtxdDxpiG3q/5Xzb1KjVWNz4frd49+CeyD09Tc5NTc3azSUtaIu8ZWxv0t6L3/l819lq3VrXxmor3gf75PsefZ/8/bX9wfu7D3AOtP5g/EPNQcbBonakfVH7eEdax2BnQufAoaBD3V1uXQd/tPlx92H9w9VH1I+UHKUcLTj68djiYxPHJcefnEg9Mdw9r/v2yfiTV3oievpPBZ86c9rv9Mler95jZ9zPHD7revbQOc65jvNO59v7HPsO/uT408F+p/72C84XOi+6XOwamDFw9JLHpROXfS6fvhJ45fzVWVcHrsVcu3E96frgDcGNhzczbz67lXtr8vbKO/g7RXdV7pbf075X/7P5z22DToNHhnyG+u5H3b89zB9+/EvOL+9GCh7QH5SP6o02PXR4eHjMb+zio9mPRh5LHk8+KfxV9deap2ZPf/jN87e+8fjxkWfSZx9/3/Bc8/nuF9NfdE+ET9x7mfVy8lXRa83Xe95w3vS+jXs7Opn3jviu4r35+64PwR/ufMz6+PFfA5jz/AwcAywAABt2SURBVHic7V1rdFXVtZ5rn0QrEKgOJQmPqkBIqEhQHlUMCFR5qEmo0osVBOpVido77gUVuWOUl9oxBBRoSyuI74qUW9DyUBAVKATaSpDwsCQkwVIJCQ/bQgIi5Ox1xzfnWnvvE5JzTkLQHzDHyAie7LP2WnPNNZ/fXCqtNV2kC5fKio7q1xb8ibasKyXluKRdRUmtLqGb+6fRpKezlX1OXRSUC5fWLN+lZ0x7nxzWFYpI1xDpEJFDpClMzVs2p7kLR1DH9BR1UVAuUNq19R/6fx5aTFAUSnmKg//bcRxyXZeUo6lFixa0fNN/Kedbne1F+tbotflb5B+qhoUjaFms8OB3dXU1vf5ivr4oKBcg7dt7RO/49HMi1yFFiSwUVjBA0CYsLBQiN0y09r3PYI0u0oVGleVV7LQqpdkXsWQFJmiKYIYOln95UVAuRDp48BCRgg8iwlGX2Ql+rijhoqBciJSW3k4EwSWjWc4WFpCnWfRFQbkgKbNne5YAV9WQE/IFIygc1sHFT8f0VpTw7U33IsWiwm37tKJLeLOaJyVQWnqq7zycIw256wZas3IHaxQi19MqQbNjfw+/r3fjEm5lxYf19q37qazkEFWWnyCHXH4Zv9NYs5TUVtQp4wrq3qMDdUxv3WQLbMxcd279B5UUV9ChiuPmU2SUQkTqDKW0aUUd0tvQPSNv/NbmaGnZ23/ROz45SDs/PUBVx7/iz+BsOjpBTrcTpk6dk+nGXh3p5gEdKLPn985pzj+5c74+VP5P/jciHERB4Al4oxVxpnZQdiY99fQdDUu4zZu1Vm/50+dUeeAIh1UsdU6YtDZSGLB3wd+t27airP7p9NiTA76xzXhjwUa9evkuOnKwmpkNh0zmGwj9XE2hBOIQUIc0dUxrzadnSO7136jQPDf5PY0Q1NU1FNJQ8qLyFae5NDueIPDXcTDvsOFrEg2/76ZzEvJxI17XpcWHiVQYtogcB/xQpBI0DbrzOpr4jKTx4xKUWZPX6DWrtosgONr7LacSXBYtgqHYxCl/M+xnskma7r7vpvMqMG/M36TfWVRAVce/NnN0AoJrbbBZMzYAc7e/zRo6dkmmidOGUlpG8nkVmPx1e/WMaaupuvokKWyOyX9qqhHeGQEXwbHhq+Q5vOypUpTS5nIanfcDGpyT2aj5rlmxWxd++jkdOnCShbVTRjL1HdiZuvfwNVZUQdm8vljPnLKGqqtOMbND3uQwcUUQBU8I8I8IAQmmhvE3PraktUvNWiXSL2b/+JxVZ5BKiiv0jMlraV9xJTkhTeRqcnE61RlvHlbrne284TOsC0ITlmccRU9NG0pDcrudF2H5YMVuPXPq8oAZDLNmCyUo/m3nYslqa86kuiFSKoE0nRbhcUPsmHbv3YFmv3TveZlvvYKCk/nmgvyIjSfYMXZ8fA0hC7B5Oz8VfLaQOKTpDME5w3MQuEnP3kWDc85dzed/XKpnPr2Kqo+dJAcMRGaR6jKDkd8L/s2eUMwX5gmbBxU/5pG+NPaRrCZl/qb1RXrq4ytI6TBvMvwBng+hKOd4h04+lMPlfQahsubI/Fs0D/5N1LzFpfTYxNtocE5Xdd4F5bkpK/Xa5Z8x08BATJSdKjDTF/KIBbGz5SoKhaxQ2cXLIoKbwskeXpic2kHDGi8sa5YX6llTP5AMo0Y62o18d8B3svMMzp+FV4VIw5HDZ449sbJuHIZHnxxAaZ2vIVd/LTbcRcZSNhAHBwfIhpzxUHa/X+uTVdWk3QRyVA2xWLMmSxRBteYbKXZT+rf+SnBNVhPyHhmnF4/VhImGDOvKTiidL0FhTTL/r+L9eqcOQoCAO5GcEJxXYzPNyfPNjIxlx7QLsAv2/ADeVHwmz02c3jjNgogGFdATx76KEFw4Y3i3fGh8KGsWlTbq3p8L+wHGNApZn8AXNqpVFrNsw9/C5NIvXx4Zl7C8MX+zfnN+vs+DCG0sPMX8Qwn4LSYJWhK+A+bnOIrC7hkKOZeIBuKvBtcS8taa2etamrPwJyrqXBZslO+y4BmLYYXT0TR2XBbdn9c3snoMn+R3C/5CWuNUGeaAeZBUBWmt4UnyKeTBEsxksUhfs9hYHFEFLw4ahJ1K34H0GKRDNO/5j6gx9N8Pvk0njp/gBcn7ZIEQZmsGrVDzO8EIhJquzIUFmj+3DrmsgxkOzYKNgxC5CgbU+8EfQg4+g4HTFGLhC6jaKLQWuQvPMcVBqvF8EXvwIAzNm19GQ3K60gN5/WnUwzdR3wFdKLXt5cYVSGCzyIeUC3tUy0UQvu7Y+jmNG/Fm9GiF91gOkmhjwxMTCIBfoIiE24zJqyX0cvzJ8L/hLPHJIpZuSJ52wzQoN4OyBmZQVv+0CKnN31CsN68ro/w/FVHV8VPksCrnWfk21jpoTphOHtf0+IOL9Asvj4xbq0wd/67+qvorZg72SStRwaKyIdiKHN5AnDC8UTReWIXphl7tSRvtgeeQE8ImOWC6qBFSOpG0qjHfVzZOEoJQGpXDn+sQle6tpMye18REk1WU/5tNnRVM0cRivsSJ1oheaNL0IVE1wR8W/ZW+qsLpR94DUwmRq8/I/rDTI3tYVlxB40a8qhcseSAqb62P45HRUnCSIwQFfsmJ6tPe6QzXhNnfwMtFHcGEhPjvWf070/Q5P6r3xVn90xXyJk/RHTR5/Lt6y4YiI+mGOZ7dlXoDTu/2rQdoR8HfdWbPa2IKy46CL/Sm9XvMAoUlfLKwx67DUQ9rhkD4fntOF8oa0JGyBny/zvFLiw7pZW9vow9XfsYCwtHdWdFb3YQ/Vxw4SbGosuJf/pgcCBgtZ5KUeE+3G6+OKiSgMXm3qDF5t9DrL27UbyzcxL4JuBBykNvCE6y6heeOS6V7D9FDI97UC5eMjhjX+ou1zWpd5D3xward5sthZlIoZEJhK2lQ2Y6iidOzowpJbXpmzo/UpGl3eb6MHG9remAmyNMAry/4c1xjvvriRj45nERjM+FG+BOsldnmakpJvZxmvzyC8Z/1CQmoU0aygvP34uLR1CG9Lbk2MRdDSEDwH3Zu/4JiUUnREaPigw62OKjWTN7YO7pWCtLYR/qphb8fSx0yksU3g5cN39KYEEkuio+ItAE0S/D77K/FCUnip34z62ONhA8Gd6DKkbXUNSYqMM6ccumxx/s3Kuy6Pfd6Nfz+HwQiKGgpOfWcBTQj7vhkf8yxyor+qXdsOyDOnbGnArSx6tNEVY6mDhlX0qL381Q8WsoSkmwLfz9WpaW34f+OJyGplKLSPbEFBZto8zhBIWHzCRazSfuaGkKdOrfl+fbpn2HM5qWeIyq8teG+S2XFR2jq+He8BVnzG7egrF2xmxM5SmOi4uiJihQH1TUe9PBRP2h0uPXoE/3VVW1aGlXnp/9Z6tkR1F7qPdo4q1d8Sg5CQZXoCXFQQEBKf4eaJTWjhb//z0bPl4Ulo7UXmUUjcfwTaNmigqgPp6ReweP5FVvr9Iv2An24QkxqQwmae1DudRyIyKSsv5VozDIO5hnavKGUfvvCRwKnrgVcikZO4ba/ay5AwbSw8weG48sildAw0ARNkfF74JF+3qaKjRanzoZ0oMKC8qhj7Nxe7ofiRqj9E2oiL3WKfjFn2LlOl56clh2nalb8/g9WFEZ9qk27y3njwmHhr43MvFCeiCoO/pMmT/BPfUPoqel3sbCwb8nJQwgCLAP+6pCjLqVw2KWli7YzAl9SBfGRg43ByZYMqqhsGcBkWbWi63tcTU1Bg7KvU36ILLUML+h0oSU0odIbjfbuqTBhm80AB9LwLvIhLmX2upq69bj6nAW7U5er1KCc62M+Z01n2d4j7GjX91y3Hu2UrdNYn0qiSJuaFYHP/6iYcm79lZ43c12DBQa+2G13XSeHHAJoal2wCmFkgsEvXUMvPr+OSpmX8Zkfp3DrfnLDDjkO8gsSPbB2sRlVcmlIznXUVHRj76sjCnVMCguAdpEiYn2ETYDaBnG0ZHwnKW8KE8LaoTEP3dpk840nu6mNM4p1rV6xPeqzQ3O7+Os3ERBOPYfyqMJzqOtQ9bFqWrr4LzQw8zkNDYMcV0PmDBSbvANRpV+Lk+x4mKqPn6DNG/ZH1JOiUcLnxUeMkynOqyUv2lGK3ln0Ca1d8Zl2A+lxNhksocrgUOonZYC8oIqDR02oLVELF+FsHUlhQS4LRF1ZzoryL4nze8qgs/B92GDPzipKaplI3Xu3a9I6R4eMK2lf0Ze8obbUb8NuJBW5CGk02trlf6NJT+fUOxbK9qtX7TEGDYcDfEfmFXUB8AKHVlJ5Dt6lNG1ZV0Kb1xVRatvv6rvv60n3jOwdc30LloxWw/rN1VXHT/tpZG7uspGsYE8Usr+soKNHeAlVVSfOTrbUInjLmvzQLlzj21XFlYrYdjyYCtcm22cdWMGGGGFixIyUD2rT4cqT3lhSU5Jai5xMiai692xPTU233NqF9hVtMg6iP2/xLyAg1u+CFDs0ecJS/czs4fVyfczDN9HvXtpM2rW+min6sQYXkw/BkdS9iQq1w8CreTPW0bzn1+uhuV1p4rQ7owrM41OH0rQn3mENAo0teSaTEeY8k0sh7gqMI48SS0gsQwzIknMUbGPlD8FUTP3fN7YY4ZqtoXi4XYwJwE7IpM6QX9GJ9YxT4wmojGWYyo6bEBBgTU1t2jczGJCQD6cweRCvRs6+hpjATev30o6Cf+ho+Y/BudebNHmiVxOTUFbWxLUcA7TCYXSAI+QaFsxTmNa8u4tuu/E5jQx1fe/p+8N0dfOtXRhkJjytBXkMJPtikRNkcv1PQc4Z4uE5XmFO7phqRwCIW9ePRZOJExf5PD7jqrRG/QibHqbKgwLPq03wnyBU/iZdUifGs6mpdfIVHrJMJuKvgznCm1vjmcAEupR+PevDqGNOnHaXGj2uH4VRUoRmsePZ1Ll5F/MJmsAcLqtN+Zmwovz1JVyNXrN8Z50Lf3buMNUiCdCOMCmjyYFjsfUm2dPY5ARDs/rIrwb7yTE/v+AXAaP9iLqWH+8zPpmCwbA/TsillDZX1DkPqd9IZCNmR0BGwXnGk0ltKKlajVG1hdEmuAR3isNzmj4vPso1mVip+FeWjPHMpZ9bAfxAk4P1sh8jpsJSTY04apxIU2E6cewEASmHyn9d7xmdd4toXsYDwYzggNn3xScpjgeQifqQX5UMagk5AbFfZBuebflbvgKNgOjKQP6M4ElF+nSd4+RvKGaNwprJqOigNrHjNzVVV50URzYAyjoLJWciGRQnbUnitfn5DIWINjZuCpj9yn1q9sJRlNm7rTj3Brnm8dqrjgvPUNM5S0h1mF5fsIXq0ixwfoFbZtyN8Rg8nzFOcuDoxCJBi5mQLpCplM2J/TLUiHDwwQKAmKGZvMQeGMMVT1P55fL92T7KlMeX6X3Fh5hRjAqrDUCCGVMJVFZymJqaSouPRiTGLFZVShxmjRytmGwozAn8LhRbp66K6x2I8uYsvF99vP1/1T2jelGzFpd5zhxMDHjjmMPB5ZUAoIl/owzgapo5fU2d4z/wSF8Zh/NlZzzgWDyKApSQmppMlRV1+wSWBuWmU3LKVYLCMgwDZlYonhdF5k3ONhEYw/F+18bSzpz2nt78cSm/U+rPNdLCEMwsclFMUUnRl9TUtL1gv1//4kx1JKgczibCTonc4PDihMv8yvYcpp+PX6afnXNP3Mf3sSduV489cTvjalevKKRd274QE4tcEQ4ZY4TkWQuTtKh9HXa5Yo+UfnDMQdld1RvzN+qKA2hZSZTaLB98gVXEooTW7Vpw2tgi0MShNLE2wmE3RB3Tk9EW8K30vcyYukqvXV5ksrlKhMOAogzCRIQO8ALHocPl/2J135S9RLsKpODnR4iRVVeYT2IwF0634G4lcyZ8/PP6UvrtjHX60acGNmhOKMAOzunqw1Pf+4wFwTEpBLzXExKOoMTH2byuuM7xRo3LohlT3je6BM53QiQmNwLrHElOZo9rvDid1RojwC0ekxE8tPTt6DWM80UP3fuqRhhoq64RkYYppqE4KP+N5JcIzR/e2tpkc6jPQQyS5CcksyxlEOOLGagDhHrZ4gJau3J3ox0opOYXvDWW0tJTuBGMN9kIrjU/di4QmtV/PNtXGZrTTaW2vYIPl6uBLfLRdbHIyeyZYlZrHE6DFwmah0Plx2jzhj3f2GVvyEHkZM3V+4qOGjPn+0biOEqCy4MtmA2xgrRm5W4gu5pkvn9YtC3mMxaSYRF8gH0GzyXKIxD2536+is1JY+eS1iVFAal2WZLkWOCzSJzrQ0E43aFDdOTwsTrHGJrzfYkuAQ43Rdl4yLmh57WqRdJ3JHtn0FEeSgopakyIXJo3axN9EzRj6nI94cHFdKIauAz/2gV7YuzcPDS6jXy43iJjsBM5LT4nMhoBnnmquu4ILEiY3+DsLuLQGvC5g9qV5yiakoVShF6eGVPePychHprd3WhQi973m9uEJy7t/duROr87elyWsu6FzC8+a8ji1GdgR05eweYJzlQwE142UkOrHG10+TsewvVPuX1/qT9csVc2HckrL5wWbed1InIUZnwpJxL8I6SoZM+X7N80dj7YTFTW44u2NQ3O7U53j7xB2mvBOyQQbQrB5n04dA4xwHr8Q4sbPTdJoJkmPGiwWkGC/NSfcb+5f2cxURbHE6+gAMfgMrAFSRkfTiibY8FADm3+uISmTGg88+siJKVy+87Rb720hYHYLBSMsjNahMG9tnvO5nFcLysruFP0Fct9ZBLGywhrV+yih0a81eD54kAImEvC91hk/aafTbxNoambU+0AVplKsA1jAaiyOSjAKbL7/VJvXl/S4Pl9unWfhMshREEWb+vnuMCvjp0vr/f7fQd0DqQXGqBRQIASSNjuo9OtagfqjTWp41L+x7tp5J2/0udia99Z/Fc9/sElGiV09LhUV53hNhABRRu8ihf/CXBYGq7Q0a8o67Z0CoeRS5DuP78L0DZtmRIzuVRWdIA3JB6nFEIL3wh3rnrOaBw2XAWcbJT4u/VK5ejMKyCaYipgjgJYl+TdyeOnaMqE/2PtsrPgYFz8/GD53/TubZXiR6JOZqIsK4DW9LRsdVm9Y0gPlc2phBveAJaTNVufqDaNX16DEpJlKETZdkfTYU9Eyakt6ZaBnaljRmtKTm1B8HfsWKV7KzQEoLrqK7QpMBIcXfOHy4/5dR9Wnzi1ftOSdVaDIZt1ZrFvYx7uQ2PzblXzZn6k3317m+fAyQm2zduR7aPBZu8OGVdR9x7XUvMk0URA95XuPUw7Pt1vGsVNf6+9ocFsQDQCBnjOy2MiGsDg3xRuExCWaEa/n8nLA9kinVljartmNCi7B2X2ah/RIA4q3Vuply0qoA/+KCB4BptxoS/QcG/ehUM1f/Eo6pRR/30qD//Ha7qspNJ0SNZf+hid14fG5PWNvPZi6Vtb9YvPrw9skkinV1fg+ZiCFPAg6PMNpPZ9IJLfrG6lNrKtU9hre5chiE7E96VcHxSYFi0TuQPglgF+D9HIO+fpyvJT5k4PQfV7/gx3J0K4pRDGwuSlQSSS4ldxcVGgErY8EIn6MlgT2xccvMUhbBrJVYheeOUnZ20ufCRsrC3rW/LaVQNN8f7NC6K5BeeqKDm1FR2q+Hdk52JEG4nlKQ6L9BvhMLy8JDpeOLJjUZrObIHY7gP2ZWzeTTRmXL/ITsHho3op9L94XXxI9Vr1zsg3xD8uQ+qk6Vwqn8G6AdcRbKHOOnGGwbbOY+XBosRDtkbjnQqDtjNCktU/g5ZvnKCCQgJ6evZw6dAz+Qu/X0a0h4C4g/iVYBO9nG4xCRKRWM0htSbjn9m5aVHrXg0Gawzh73g3KtpnbwZ8v8HDupqMagBGwDhWEb5gGh7E+BZjSvH+Q5Uma84C6ffgePPgSrBxmM17H8j7IcUiFCItiJ6RgWz67cGRbLPizkt5n1NXYqdDRmuzkdJvbKuMNk3sFeVYzRlcpimxCzNt+6bfOmrvSrECJLULCWthUxKAR4HQGXAQxklt14JeWHgvTZ+bq+orqD35zB0+8gw+DvAycPJMbUqHrHr3gVPWjvNVE/AXYNb0abNhuNguUZhlnGVC/y/Xp4xwcx9RoBDohrjFtC6CsKCvKSmplTlEwhuZjxwci7OxB8lvmLdJO7OhbD4lFLa8dlH7MhEMxuzWqx31GRC7PQVlEquhLP7FQ1Gwi2gPhkEO1NeqAFCxMEfyEz6oJmhW/FpDbZyJJT88lGKgd+ORh1ySC3G5dsR1EpdS2janJ6ffQYve+5nq3is6SHpI9vVq0jO53iYyw6FkjHCjUOb36BqzaRFlnBhDkRFRlNh79CFzE5xZQlrGVfTj+242fUT+fTB2bZHmtP6+pudfuoc6fb81uQxkN+bPlQ6HyMt+TPHR45nVctDeBhzNZ0ocYi7Km0uCOnVJpbkvj4q7TIArMqyZhbBaQwBHHD9cxDW1vHpdenjvjz55OztqcvJ9eCIWgpYD0Sx+lxvIr6riNVBnSOThrgjZIL9Z3DJHQnJsUaf0ZHpi2lAWkIZcjwV0/9xXR1LzVpdImT+AzhfnVBjsJZm8qzqMbWeE2Rl/450wayf8HyaQCW3RMojvFT8tCDYSrRk9eoBj+dLin6qfjhsgq2VsjQ+m9nqSAgAmAXwZPipzwzTfxoSyPzQfQm55Pi0jlTB+vDzjOXVpQ6S+NtoX12aY/eWaY5h1mNxnEwMHh7vB1hX+XEm7hkAUbVZPUGn2LpFIlS5+CV4DdWYwEI5FZvl1JHZSkxL5QrmXltxPC5aMVUOHNe6Go2492quVG8erPgPSPabzbQoGGReE/1k1DWGwNSMLv8Q3miW1pLwJt9Ozc++WANe1wmbGgywxoNrPNXnF9Bg0Ju9mtaFwEmtsFmpz0Pww3A/5/QSa7dPBS3B5gDGnmE/IpT4DIdCRfcXxEMwt6csEush+mrTBuDVIvZoGOzxT+zaD+mjuK/cqVGSXvv0J5a8v4/jfu0AvADMI+gJecZHjdNOmCh8k5FKnzqnUvUd7Qp0pa8B1TVqVfmb23Qq1oqWLttGmDXuMDRd4ADPHMBn1Fzfs52ukAK1pcHZX9iuCY+oQHHgjZGYsjtbgoHI2u+HzhMZ+6uk76Dez1us1KwupuvqUF557wC4WGJFM/5Yrk/l1Xere+3s05uG+DbrEJ0ipbb9LO7ceYOS0Rf9CeFkwbS1NiUZp1PWh2IjCgi+orKiScANCaXElVVdZHKYfHqNBHJNp3eZySmnTnD3thvQBNwWhI27Xtv0MPiopPuhpP2nzOE1oG702/UrkgKJe5lNYUK7RWuFfsme0kSkANnazLCFDu2PrftpXcpS2fVImVfFAWgH8RKdhh7QrucHtnpE9m4SP0rAm5p8Bj2yKE6UHWiV6If//A0XtTmxeIuzqAAAAAElFTkSuQmCC" alt="EASI" style="position:absolute;top:34px;right:32px;height:22px;z-index:1;filter:var(--logo-filter);opacity:.8">
  <h1><span style="background:linear-gradient(135deg,var(--p-teal),#8b7ed8);-webkit-background-clip:text;-webkit-text-fill-color:transparent;background-clip:text">M365 License Optimization Assessment</span></h1>
  <p>$(if ($tenantDisplayName) { "$tenantDisplayName &mdash; " })$reportDate <button class="info-btn" onclick="showWelcome()" data-tip="Understanding The Assessment" style="margin-left:12px">&#x1F4A1; How It Works</button> <button class="info-btn" onclick="showTileGuide()" data-tip="Assessment Guide">&#x1F4CB; Guide</button> <button type="button" class="info-btn" id="theme-toggle" onclick="toggleTheme()" data-tip="Toggle light / dark theme">&#x1F319; Theme</button></p>
  <div class="kpis">
    <div class="kpi" title="All users analyzed during the audit: licensed users, shared/room mailboxes, and unlicensed accounts targeted by security policies (CA, MDO, PIM).&#10;&#10;Assessment scope includes: license optimization, Conditional Access, Defender for Office 365, PIM, DLP policy coverage, Purview compliance posture, and Copilot adoption.">
      <div class="label">Users in Scope</div>
      <div class="value">$($kpiTotalUsers.ToString('N0', [cultureinfo]::InvariantCulture))</div>
      <div class="sub">licensed, mailbox, and policy-targeted accounts</div>
    </div>
    <div class="kpi alert" title="Users with at least one actionable finding. Excludes accounts with nothing to flag, whether licensed (No Findings) or unlicensed, and Copilot Active users with no additional savings or compliance cost attached (shown in the Copilot Adoption tab).">
      <div class="label">With Actionable Findings</div>
      <div class="value">$($kpiWithRec.ToString('N0', [cultureinfo]::InvariantCulture))</div>
      <div class="sub">$([math]::Round($kpiWithRec / [math]::Max($kpiTotalUsers,1) * 100, 0))% of users</div>
    </div>
    <div class="kpi" title="Per-user assigned: &euro;$_kpiAssignedTip$_kpiSpendTermsTip + Unassigned pool: &euro;$([string]::Format([cultureinfo]::InvariantCulture, '{0:N0}', $unassignedWaste))&#10;&#10;Combined annual license cost including unassigned seats shown to be paid, based on vendor CSP pricing (yearly commitment / 12 months, ex-VAT EUR).">
      <div class="label">$(if ($hasTrialValue) {'Annual License Value'} else {'Total Annual Spend'})</div>
      <div class="value">&euro;$([string]::Format([cultureinfo]::InvariantCulture, '{0:N0}', $kpiTotalSpendWithPool))/yr</div>
      <div class="sub">assigned + unassigned</div>
    </div>
    <div class="kpi good" title="Per-user savings: &euro;$([string]::Format([cultureinfo]::InvariantCulture, '{0:N0}', $_kpiPerUserR)) + Unassigned licenses: &euro;$([string]::Format([cultureinfo]::InvariantCulture, '{0:N0}', $_kpiPoolR))$_kpiRoomsTip&#10;&#10;Individual tiles may overlap (users can appear in multiple tiles), so tile totals do not sum to this figure.">
      <div class="label">$(if ($hasTrialEstimate) {'Annual Optimization Potential'} else {'Potential Annual Savings'})</div>
      <div class="value">&euro;$([string]::Format([cultureinfo]::InvariantCulture, '{0:N0}', $kpiSavingsPot))/yr</div>
      <div class="sub">$kpiSavingsPct% of annual $(if ($hasTrialValue) {'license value'} else {'spend'})</div>
    </div>
$(if ($kpiCompCost -gt 0) {
    "    <div class=`"kpi`" title=`"Cost to close compliance gaps (CA P1, MDO P1, PIM P2) for users covered by security policies but missing the required license entitlement.&#10;&#10;This figure is not additive with savings -- see the How It Works guide for details.`">
      <div class=`"label`">Potential Compliance Costs</div>
      <div class=`"value`" style=`"color:var(--p-peach)`">&euro;$([string]::Format([cultureinfo]::InvariantCulture, '{0:N0}', $kpiCompCost))/yr</div>
      <div class=`"sub`">across $($kpiCompUsers.ToString('N0', [cultureinfo]::InvariantCulture)) user$(if ($kpiCompUsers -ne 1) {'s'})</div>
    </div>"
})
  </div>
  $(if ($ReportSnapshot) { $ReportSnapshot.Html })
  <div class="disclaimer"><div class="disclaimer-track"><span>$disclaimer1</span><span>$disclaimer2</span><span>$disclaimer3</span><span>$disclaimer4</span><span>$disclaimer1</span><span>$disclaimer2</span><span>$disclaimer3</span><span>$disclaimer4</span></div></div>
</header>

<div class="tabs">
  <button class="tab-btn active" onclick="showTab(0)">&#9733; Overview</button>
  <button class="tab-btn"        onclick="showTab(1)">&#128202; Assessments by Category</button>
  <button class="tab-btn"        onclick="showTab(2)">&#128230; Assessments by SKU</button>
  <button class="tab-btn"        onclick="showTab(3)">&#128176; Assessments by User</button>
  <button class="tab-btn"        onclick="showTab(4)">&#128274; License Groups</button>
  <button class="tab-btn"        onclick="showTab(5)"><span style="color:inherit">&#9776;</span> Workload Usage Matrix</button>
  <button class="tab-btn"        onclick="showTab(6)" id="sub-alerts-tab-btn" style="display:none">&#128179; Licenses &amp; Subscriptions</button>
$copilotTabBtnHtml
</div>

<!-- TAB 0: DASHBOARD OVERVIEW -->
<div class="panel active" id="panel-0">
  <div class="dash-section-title" style="display:flex;align-items:center;flex-wrap:wrap;gap:8px">
    <span class="tier-legend">
      <span style="margin-right:2px">&#x2702;&#xFE0F;</span> Potential Savings
      <span style="margin-left:12px;margin-right:2px">&#x2696;&#xFE0F;</span> Right-Sizing
      <span style="margin-left:12px;margin-right:2px">&#x26A0;&#xFE0F;</span> Compliance &amp; Review
    </span>
  </div>
  <div id="dash-tiles" class="dash-tiles-grid"></div>
</div>

<!-- TAB 1: SAVINGS BY CATEGORY -->
<div class="panel" id="panel-1">
  <div class="card">
    <h3>Assessments by Category</h3>
    <div id="dash-breakdown" style="margin-top:12px"></div>
  </div>
</div>

<!-- TAB 2: SAVINGS BY SKU -->
<div class="panel" id="panel-2">
  <div class="card">
    <h3>License Optimization Opportunities by SKU</h3>
    <p class="section-desc">Estimated optimization potential attributed to each license type. Hover a bar for category breakdown.</p>
    <div id="sku-chart"></div>
  </div>
</div>

<!-- TAB 3: SAVINGS BY USER -->
<div class="panel" id="panel-3">
  <div class="card">
    <div style="display:flex;align-items:center;justify-content:space-between;flex-wrap:wrap;gap:8px;margin-bottom:8px">
      <h3 style="margin:0">Users with Actionable Findings <span class="badge-count" id="user-count"></span></h3>
      <div class="filter-row" style="margin-bottom:0;gap:8px">
        <input type="text" id="user-filter" placeholder="Filter by name / UPN" oninput="renderUserTable()" style="max-width:300px">
        <select id="dept-filter" onchange="renderUserTable()"><option value="">All departments</option></select>
        <select id="cat-filter" onchange="renderUserTable()"><option value="">All categories</option></select>
        <label class="filter-toggle"><input type="checkbox" id="flt-savings-only" onchange="renderUserTable()"> Only savings-bearing findings</label>
      </div>
    </div>
    <div class="tbl-wrap">
      <table id="user-table">
        <thead>
          <tr>
            <th onclick="sortTable('Name')"     data-col="Name">     Name <span class="sort-icon">&#9660;</span></th>
            <th onclick="sortTable('Dept')"     data-col="Dept">     Department <span class="sort-icon">&#9660;</span></th>
            <th onclick="sortTable('Savings')"  data-col="Savings">  Savings/yr <span class="sort-icon">&#9660;</span></th>
            <th onclick="sortTable('CompCost')" data-col="CompCost"> Cost/yr <span class="sort-icon">&#9660;</span></th>
            <th onclick="sortTable('Licenses')" data-col="Licenses"> Licenses <span class="sort-icon">&#9660;</span></th>
            <th onclick="sortTable('Category')" data-col="Category"> Category <span class="sort-icon">&#9660;</span></th>
          </tr>
        </thead>
        <tbody id="user-tbody"></tbody>
      </table>
    </div>
  </div>
</div>

<!-- TAB 4: LICENSE GROUPS -->
<div class="panel" id="panel-4">
  <div class="card">
    <div style="display:flex;align-items:center;justify-content:space-between;flex-wrap:wrap;gap:8px;margin-bottom:8px">
      <h3 style="margin:0">Entra ID Licensing Groups <span class="badge-count" id="group-count"></span></h3>
      <div class="filter-row" style="margin-bottom:0;gap:8px">
        <input type="text" id="group-filter" placeholder="Filter by group name or SKU" oninput="renderGroupTable()" style="max-width:300px">
      </div>
    </div>
    <div class="tbl-wrap">
      <table id="group-table" class="lsort">
        <thead>
          <tr>
            <th style="text-align:left">Group Name</th>
            <th>Type</th>
            <th>Members</th>
            <th>Direct Assigned</th>
            <th>Tenant Pool</th>
            <th style="text-align:left">Assigned Licenses</th>
          </tr>
        </thead>
        <tbody id="group-tbody"></tbody>
      </table>
    </div>
    <p style="font-size:11px;color:var(--text-dim);margin-top:10px" id="group-empty"></p>
  </div>
</div>

<!-- TAB 5: WORKLOAD USAGE MATRIX (per user) -->
<div class="panel" id="panel-5">
  <div class="card">
    <div style="display:flex;align-items:center;justify-content:space-between;flex-wrap:wrap;gap:8px;margin-bottom:8px">
      <h3 style="margin:0">Provisioned vs Used</h3>
      <div class="filter-row" style="margin-bottom:0;gap:8px">
        <input type="text" id="cap-filter" placeholder="Filter by name / UPN" oninput="renderCapMatrix()" style="max-width:300px">
      </div>
    </div>
    <div style="font-size:11px;color:var(--text-dim);margin-bottom:8px">
      <span style="display:inline-block;width:10px;height:10px;background:#ffd166;border-radius:3px;vertical-align:middle"></span> Low or Review &nbsp;
      <span style="display:inline-block;width:10px;height:10px;background:#ef6ea7;border-radius:3px;vertical-align:middle"></span> Unused &nbsp;
      <span style="display:inline-block;width:10px;height:10px;background:#5b89b6;border-radius:3px;vertical-align:middle"></span> No license &nbsp;
      <span style="display:inline-block;width:10px;height:10px;background:rgba(61,218,215,.20);border-radius:3px;vertical-align:middle"></span> Medium &nbsp;
      <span style="display:inline-block;width:10px;height:10px;background:rgba(61,218,215,.35);border-radius:3px;vertical-align:middle"></span> High &nbsp;
      <span style="display:inline-block;width:10px;height:10px;background:var(--overlay-soft);border-radius:3px;vertical-align:middle;border:1px solid var(--navy-border)"></span> N/A
    </div>
    <div class="tbl-wrap">
      <table class="cap-table" id="cap-table">
        <thead>
          <tr>
            <th class="user-col"  onclick="sortCapTable('n')"    data-capcol="n">User <span class="sort-icon">&#9660;</span></th>
            <th onclick="sortCapTable('sav')"  data-capcol="sav">Savings/yr <span class="sort-icon">&#9660;</span></th>
            <th onclick="sortCapTable('comp')" data-capcol="comp">Cost/yr <span class="sort-icon">&#9660;</span></th>
            <th onclick="sortCapTable('ex')" data-capcol="ex">Exchange <span class="sort-icon">&#9660;</span></th>
            <th onclick="sortCapTable('tm')" data-capcol="tm">Teams <span class="sort-icon">&#9660;</span></th>
            <th onclick="sortCapTable('dt')" data-capcol="dt">Desktop <span class="sort-icon">&#9660;</span></th>
            <th onclick="sortCapTable('od')" data-capcol="od">OneDrive <span class="sort-icon">&#9660;</span></th>
            <th onclick="sortCapTable('sp')" data-capcol="sp">SharePoint <span class="sort-icon">&#9660;</span></th>
            <th onclick="sortCapTable('co')" data-capcol="co">Copilot <span class="sort-icon">&#9660;</span></th>
            <th style="text-align:left" onclick="sortCapTable('cat')" data-capcol="cat">Category <span class="sort-icon">&#9660;</span></th>
          </tr>
        </thead>
        <tbody id="cap-tbody"></tbody>
      </table>
    </div>
    <p style="font-size:11px;color:var(--text-dim);margin-top:10px">Showing users with actionable findings by potential savings.</p>
  </div>
</div>

<!-- TAB 6: LICENSES & SUBSCRIPTIONS (alerts on top, complete inventory below) -->
<div class="panel" id="panel-6">
  <div id="sub-alerts-section"></div>
  <div id="sku-inventory-section"></div>
</div>

$copilotPanelHtml

<script>
// ── Theme toggle: flip data-theme on <html>, persist, sync button label ──
function toggleTheme(){
  var isLight = document.documentElement.getAttribute('data-theme') === 'light';
  var next = isLight ? 'dark' : 'light';
  if (next === 'light') { document.documentElement.setAttribute('data-theme','light'); }
  else { document.documentElement.removeAttribute('data-theme'); }
  try { localStorage.setItem('loaTheme', next); } catch (e) {}
  updateThemeLabel();
}
function updateThemeLabel(){
  var b = document.getElementById('theme-toggle'); if (!b) return;
  var isLight = document.documentElement.getAttribute('data-theme') === 'light';
  b.textContent = (isLight ? String.fromCodePoint(0x2600, 0xFE0F) : String.fromCodePoint(0x1F319)) + ' Theme';
}
document.addEventListener('DOMContentLoaded', updateThemeLabel);

// CONTRACT (do not gate these on tenant state): M365-AssessmentDoc.ps1 re-ingests the
// single-line const TILES / POOL_SKUS / SUB_ALERTS / COPILOT_ROI JSON straight out of the
// rendered HTML with a greedy regex, so every one of them MUST keep being emitted in EVERY
// state, on one line each. In particular COPILOT_ROI is emitted even when the Copilot
// Adoption tab is hidden for a tenant holding no Copilot licenses -- that hides UI (the nav
// button and the panel), never the data constants, or the Word report loses its Copilot
// figures and reports nothing rather than zero.
const USERS     = $jsTopUsers;
const SKUS      = $jsSkuData;
const TILES     = $jsTileData;
const CAP_USERS = $jsCapUsers;
const POOL_SKUS = $jsPoolSkus;
const GROUPS    = $jsGroups;
const ALL_CATS  = $jsAllCats;
const SUB_ALERTS = $jsSubAlerts;
const SKU_INVENTORY = $jsSkuInventory;
const COPILOT_PERIOD_LABEL = '$copilotPeriodLabel';
const USAGE_PERIOD_TEXT = '$usagePeriodText';
const DEPTS      = $jsDepts;
const COPILOT_ROI = $jsCopilotRoi;
const CP_HOLDERS  = $jsCpHolders;
const COPILOT_TREND = $jsCopilotTrend;
const TAG_DISPLAY_LABELS = $jsTagDisplayLabels;
const TAG_ROUTE_MAP = $jsTagRouteMap;
const TAG_NEVER_PRIMARY_WITH_PEERS = $jsNeverPrimaryTags;
const TAG_LABEL_STYLE_MAP = $jsTagLabelStyleMap;
$(Get-LoaAssessmentSummaryScript)
"@

$html += @'

// ── Tab switching ─────────────────────────────────────────────────────────────
function showTab(idx) {
  document.querySelectorAll('.panel').forEach((p,i) => p.classList.toggle('active', i===idx));
  document.querySelectorAll('.tab-btn').forEach((b,i) => b.classList.toggle('active', i===idx));
}

// ── Color helpers ─────────────────────────────────────────────────────────────
function savingsColor(val, max) {
  if (max === 0) return 'var(--overlay-soft)';
  return '#3ddad7';
}
function savingsTextColor(val, max) {
  if (max === 0) return 'var(--text-dim)';
  return '#0a1628';
}
function capCellUser(prov, used, intensity) {
  if (!prov && !used) return { bg:'var(--overlay-soft)', text:'var(--text-dim)', label:'N/A' };
  if (prov && used) {
    const lbl = intensity || 'Active';
    if (lbl === 'High')   return { bg:'rgba(61,218,215,.35)',  text:'#3ddad7', label:'High' };
    if (lbl === 'Medium') return { bg:'rgba(61,218,215,.20)',  text:'#3ddad7', label:'Medium' };
    return { bg:'rgba(61,218,215,.25)', text:'#3ddad7', label:lbl };
  }
  if (prov && !used) {
    if (intensity === 'Low' || intensity === 'Review') return { bg:'rgba(255,209,102,.25)', text:'#ffd166', label:intensity };
    return { bg:'rgba(239,110,167,.25)', text:'#ef6ea7', label:'Unused' };
  }
  return { bg:'rgba(91,137,182,.25)', text:'#5b89b6', label:'No license' };
}
function fmtEur(v) { return '\u20ac' + Number(v).toLocaleString('en-GB', {minimumFractionDigits:0,maximumFractionDigits:0}); }
function escHtml(s) {
  if (s == null) return '';
  return String(s).replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;').replace(/"/g,'&quot;').replace(/'/g,'&#39;');
}

// ---- Universal sortable table headers -------------------------------------------
// KEEP IN SYNC with the copy in the sibling dashboard -- this block is byte-identical in
// M365-Heatmap.ps1 and M365-RemediationPlan.ps1. The two files deliberately duplicate
// shared helpers instead of sharing a source file (cleanBody / extractAmount /
// formatRecBody follow the same rule), so the selectors below name widgets only one of
// the two dashboards renders; on the other side those branches simply never match.
//
// Any <table class="lsort"> gets click-to-sort column headers. NOTHING sorts until a
// header is clicked, so each table's deliberate initial order -- affected users A-Z,
// pool rows biggest-reclaim-first, right-sizing candidates delta-descending, the tile
// modal's savings-descending list -- is exactly what renders first.
//
// Rows move as DOM NODES within their own <tbody>. That is what keeps every per-row
// binding intact through a sort: an inline onclick, a data-u / data-tl index attribute,
// a checkbox's .done class and the rowKey it maps to all travel with the row they were
// rendered on, so re-ordering can never re-point a checkbox at a different user. Each
// <tbody> also sorts independently, which keeps a sectioned table (the License Inventory
// splits paid / trial / free) grouped -- rows sort inside their own section.
var LSORT_NOVALUE = /^[\s\u2013\u2014?-]+$/;
var LSORT_ISO  = /^(\d{4})-(\d{2})-(\d{2})$/;
var LSORT_DMY  = /^(\d{1,2})[\/.-](\d{1,2})[\/.-](\d{4})$/;

// The sort key of one rendered cell. '' means "no value", and those always sort last.
// A placeholder is a no-value cell, not the literal glyph: this report renders "-" for an
// unpriced SKU, "--" for a price-unconfirmed delta, a long dash where a user's savings are
// booked under another tile, and "?" for a group whose member count could not be read. The
// "?" matters as much as the dashes -- it sits in an otherwise numeric column, and without
// this it would drag the whole Members column onto the text compare, where 12 sorts before 9.
function lsortCellText(td) {
  if (!td) { return ''; }
  // An explicit key wins. A cell that renders its unit beside the number ("6 seat(s)") is
  // not readable as a number, and rewording the cell to suit the sorter would change what
  // the reader sees -- so the bare value travels in data-sort and the cell keeps its text.
  // Only the pool table's seat column needs this today: a sweep of every sortable column in
  // both dashboards, driven off really-rendered markup, found no other cell that prints a
  // unit inline (euro amounts, percentages and "5 / 10" ratios all read as numbers already).
  var explicit = td.getAttribute ? td.getAttribute('data-sort') : null;
  if (explicit !== null && explicit !== undefined) { return explicit; }
  // The progress column carries no text at all -- its value IS the checkbox state.
  var chk = td.querySelector ? td.querySelector('[data-chk],[data-rs-chk]') : null;
  if (chk) { return chk.classList.contains('done') ? 'done' : 'open'; }
  var s = (td.textContent || '').replace(/\s+/g, ' ').trim();
  return LSORT_NOVALUE.test(s) ? '' : s;
}

// Numeric reading of a rendered cell; NaN when the cell is not a number. Mirrors
// Parse-Decimal (M365-Heatmap.ps1) / ConvertTo-RemDecimal (RemediationEngine.psm1):
// negative-aware, and it reads both the en-GB "1,234.56" the heatmap prints and the
// de-DE "1.234,56" (and bare-thousands "1.234") the remediation plan prints. A group
// separator is only ever recognised in runs of exactly three digits behind a non-zero
// lead, so a genuine "0.123" stays a fraction instead of becoming one hundred and
// twenty-three. "1.234" IS read as 1234, which is right for every amount either dashboard
// prints today; a future column rendering exactly three decimal places would need its own
// rule rather than this one.
function lsortNum(s) {
  var t = String(s).replace(/[\u20AC\u00A3$%\s\u00A0]/g, '');
  if (t.indexOf('/') >= 0) { t = t.split('/')[0]; }   // "5 / 10" seats, "1.234 EUR/yr"
  if (!t) { return NaN; }
  var neg = t.charAt(0) === '-';
  if (neg) { t = t.substring(1); }
  var v = NaN;
  if (/^[1-9]\d{0,2}(\.\d{3})+$/.test(t))     { v = parseFloat(t.replace(/\./g, '')); }
  else if (/^[1-9]\d{0,2}(,\d{3})+$/.test(t)) { v = parseFloat(t.replace(/,/g, '')); }
  else if (/^[\d.]+,\d{1,2}$/.test(t))        { v = parseFloat(t.replace(/\./g, '').replace(',', '.')); }
  else if (/^[\d,]+\.\d{1,2}$/.test(t))       { v = parseFloat(t.replace(/,/g, '')); }
  else if (/^\d+(\.\d+)?$/.test(t))           { v = parseFloat(t); }
  if (isNaN(v)) { return NaN; }
  return neg ? -v : v;
}

// Date reading; NaN when the cell is not a date. Returns a comparable yyyymmdd integer.
// dd/MM/yyyy is the shape every date this report renders already uses (subscription
// renewal dates, the pool package's true-down deadline); the ISO form is accepted too.
function lsortDate(s) {
  var t = String(s).trim(), m = LSORT_ISO.exec(t);
  if (m) { return Number(m[1]) * 10000 + Number(m[2]) * 100 + Number(m[3]); }
  m = LSORT_DMY.exec(t);
  if (m) { return Number(m[3]) * 10000 + Number(m[2]) * 100 + Number(m[1]); }
  return NaN;
}

// The ordering itself, kept pure so it can be reasoned about -- and tested -- without a
// DOM: it takes the column's rendered cell strings and returns row indexes in sorted
// order. A column counts as dates or numbers only when EVERY value-carrying cell in it
// reads as one, so a single text cell keeps the whole column on the text compare. Dates
// are decided before numbers, because "01/02/2026" would otherwise read as the number 1.
function lsortOrder(vals, dir) {
  var filled = [], i;
  for (i = 0; i < vals.length; i++) { if (vals[i] !== '') { filled.push(vals[i]); } }
  var asDate = filled.length > 0 && filled.every(function(v) { return !isNaN(lsortDate(v)); });
  var asNum  = !asDate && filled.length > 0 && filled.every(function(v) { return !isNaN(lsortNum(v)); });
  var keyed = [];
  for (i = 0; i < vals.length; i++) {
    keyed.push({
      i: i,
      empty: vals[i] === '',
      n: asDate ? lsortDate(vals[i]) : (asNum ? lsortNum(vals[i]) : 0),
      s: String(vals[i]).toLowerCase()
    });
  }
  keyed.sort(function(a, b) {
    // An absent value is not a small one, so empty cells sit at the bottom in BOTH
    // directions rather than flipping to the top when the arrow turns over.
    if (a.empty !== b.empty) { return a.empty ? 1 : -1; }
    var c = 0;
    if (!a.empty) { c = (asDate || asNum) ? (a.n - b.n) : a.s.localeCompare(b.s); }
    if (dir < 0) { c = -c; }
    return c || (a.i - b.i);   // stable: equal keys keep the order they were rendered in
  });
  return keyed.map(function(k) { return k.i; });
}

function lsortApply(table, col, dir) {
  var bodies = table.tBodies, b, i;
  for (b = 0; b < bodies.length; b++) {
    var tb = bodies[b], rows = [], vals = [];
    for (i = 0; i < tb.rows.length; i++) {
      rows.push(tb.rows[i]);
      vals.push(lsortCellText(tb.rows[i].cells[col]));
    }
    if (rows.length < 2) { continue; }
    var order = lsortOrder(vals, dir), frag = document.createDocumentFragment();
    for (i = 0; i < order.length; i++) { frag.appendChild(rows[order[i]]); }
    tb.appendChild(frag);
  }
}

// Re-runs the active sort after a table rebuilt its rows in place -- the License Groups
// table replaces its own tbody every time its filter box changes, and without this the
// sort silently reverts while the header still shows an arrow. A table nobody has sorted
// yet carries no state, so it is left exactly as rendered.
function lsortReapply(table) {
  if (!table) { return; }
  var col = table.getAttribute('data-lsort-col');
  if (col === null || col === '') { return; }
  lsortApply(table, Number(col), table.getAttribute('data-lsort-dir') === '-1' ? -1 : 1);
}

function lsortHeaderClick(th, table) {
  var col = th.cellIndex;
  var same = table.getAttribute('data-lsort-col') === String(col);
  var dir = (same && table.getAttribute('data-lsort-dir') === '1') ? -1 : 1;
  table.setAttribute('data-lsort-col', String(col));
  table.setAttribute('data-lsort-dir', dir > 0 ? '1' : '-1');
  var hdr = th.parentNode, i;
  for (i = 0; i < hdr.cells.length; i++) {
    hdr.cells[i].classList.remove('lsort-active');
    hdr.cells[i].classList.remove('lsort-asc');
  }
  th.classList.add('lsort-active');
  if (dir > 0) { th.classList.add('lsort-asc'); }
  lsortApply(table, col, dir);
}

// ONE delegated listener covers every sortable table on the page, including the ones that
// only exist while a modal is open. A header cell that holds a real control (the
// select-all checkbox at the head of the progress column) stays sortable, but the control
// itself keeps its own click -- ticking select-all must never also re-order the table.
document.addEventListener('click', function(e) {
  var t = e.target;
  if (!t || !t.closest) { return; }
  if (t.closest('[data-chk-all],a,button,input,select,label')) { return; }
  var th = t.closest('th');
  if (!th) { return; }
  var table = th.closest('table.lsort');
  if (!table || !table.tHead || !th.parentNode || th.parentNode.parentNode !== table.tHead) { return; }
  lsortHeaderClick(th, table);
});
function admBadge(level) {
  if (!level) return '';
  const c = level === 'High' ? '#ff9f80' : 'var(--text-dim)';
  const t = level === 'High' ? 'High-privilege admin' : 'Low-privilege admin';
  return ' <span data-tip="'+escHtml(t)+'" style="display:inline-block;font-size:9px;font-weight:700;color:'+c+';border:1px solid '+c+';border-radius:3px;padding:0 3px;vertical-align:middle;margin-left:4px">admin</span>';
}
function routeBadge(rawTags, savings) {
  const tags = Array.isArray(rawTags) ? rawTags : (rawTags ? [rawTags] : []);
  // 2026-07-17: a savings-route tag (e.g. SHARED_MAILBOX) can still fire on a
  // zero-savings retention branch alongside a real-reclaim branch -- the badge must
  // reflect the user's actual attributed savings, not merely that a savings-route tag
  // is present, or a zero-savings user gets a false "route choice" badge.
  const hasSavings = tags.some(t => TAG_ROUTE_MAP[t] === 'savings') && (Number(savings) || 0) > 0;
  const hasCompliance = tags.some(t => TAG_ROUTE_MAP[t] === 'compliance');
  if (!hasSavings || !hasCompliance) return '';
  return ' <span data-tip="Savings route AND compliance route assessed -- a per-user decision is needed" style="display:inline-block;font-size:9px;font-weight:700;color:var(--p-purple);border:1px solid var(--p-purple);border-radius:3px;padding:0 3px;vertical-align:middle;margin-left:4px">route</span>';
}
function confChip(conf) {
  // Confidence chip: Review is visually demoted -- it flags hedged findings whose figures
  // are conditional, distinct from money-bearing High/Medium assessments.
  if (!conf) return '';
  var hedge = conf === 'Review' ? ' -- verify before acting; figures are conditional' : '';
  return '<span class="conf-chip conf-' + escHtml(conf.toLowerCase()) + '" title="Assessment confidence: ' + escHtml(conf) + hedge + '">' + escHtml(conf) + '</span>';
}
function renderCatBadge(category) {
  if (!category) return '';
  // Use the same colour lookup as renderTags for consistency
  if (!renderCatBadge._colorCache) {
    renderCatBadge._colorCache = {};
    for (const [tag, label] of Object.entries(TAG_DISPLAY_LABELS)) {
      if (!renderCatBadge._colorCache[label]) {
        renderCatBadge._colorCache[label] = getTagLabelStyle(tag);
      }
    }
  }
  const s = renderCatBadge._colorCache[category] || { bg:'rgba(72,52,154,.15)', text:'var(--text-secondary)' };
  return '<span style="display:inline-block;background:'+s.bg+';color:'+s.text+';font-size:10px;font-weight:700;padding:2px 8px;border-radius:20px;letter-spacing:0.3px;white-space:nowrap">'+escHtml(category)+'</span>';
}
function renderTags(tags, maxTags) {
  const arr = Array.isArray(tags) ? tags : (tags ? [tags] : []);
  if (!arr.length) return '';
  const limit = maxTags || 2;  // default: show max 2 secondary tags (3 total with primary)
  // Build reverse map: display name -> colour from TAG_DISPLAY_LABELS + getTagLabelStyle
  if (!renderTags._colorCache) {
    renderTags._colorCache = {};
    for (const [tag, label] of Object.entries(TAG_DISPLAY_LABELS)) {
      if (!renderTags._colorCache[label]) {
        renderTags._colorCache[label] = getTagLabelStyle(tag);
      }
    }
  }
  const visible = arr.slice(0, limit);
  const overflow = arr.length - limit;
  // Render with identical style to assessment card label badges
  let html = visible.map(t => {
    const s = renderTags._colorCache[t] || { bg:'rgba(72,52,154,.15)', text:'var(--text-secondary)', border:'#48349a' };
    return '<span style="display:inline-block;background:'+s.bg+';color:'+s.text+';font-size:10px;font-weight:700;padding:2px 8px;border-radius:20px;margin-left:4px;letter-spacing:0.3px;white-space:nowrap">'+escHtml(t)+'</span>';
  }).join('');
  // Overflow count hidden in tables for clean presentation; full tags visible in user detail modal
  return html;
}
function cleanBody(s) {
  // Replace em-dashes and double hyphens with commas
  s = s.replace(/\s*\u2014\s*/g, ', ');
  s = s.replace(/\s*--\s*/g, ', ');
  // Replace semicolons with commas
  s = s.replace(/;\s*/g, ', ');
  // Clean up double commas
  s = s.replace(/,\s*,/g, ',');
  // Trim leading comma after label extraction
  s = s.replace(/^,\s*/, '');
  return s;
}
// ── Subscription Alerts ──────────────────────────────────────────────────────
function renderSubAlerts() {
  const box = document.getElementById('sub-alerts-section');
  if (!box || !SUB_ALERTS || !SUB_ALERTS.length) return;
  // Show the Subscription Alerts tab button
  const tabBtn = document.getElementById('sub-alerts-tab-btn');
  if (tabBtn) tabBtn.style.display = '';
  // Two tiers: warning (trials, suspended/locked-out/warning/expired -- needs action) vs
  // informational (healthy Enabled auto-renewal -- a planning cue, not an alert).
  // Never hide data: every row still renders, only the urgency styling differs.
  const isInfoRow = s => s.status === 'Enabled' && !s.trial && s.days !== null && s.days >= 0;
  const warnAlerts = SUB_ALERTS.filter(s => !isInfoRow(s));
  const infoAlerts = SUB_ALERTS.filter(isInfoRow);
  const renderRow = s => {
    const hasDate  = s.days !== null && s.days !== undefined;
    const isLocked = s.status === 'LockedOut';
    const isExp    = s.status === 'Suspended' || (hasDate && s.days < 0);
    const isWarn   = s.status === 'Warning';
    const isTrial  = !!s.trial;
    const isInfo   = isInfoRow(s);
    // Renewal urgency, on the EXISTING palette only. A renewal is a DEADLINE, not a
    // fault, so red (#e63946 LockedOut) and pink (#ef6ea7 Expired) are deliberately not
    // reused here -- an auto-renewing healthy subscription must never read as broken.
    // Both bands use DECLARED palette tokens, not loose hexes: --p-peach is this file's
    // 'needs attention soon' colour and --p-steel is its review/planning colour, which is
    // exactly what the two bands mean. (#ffd166 was rejected here -- it appears throughout
    // this file but is NOT a declared token, and it measures 1.4:1 on the light theme.)
    // Over 30 days keeps the existing dim grey: still a planning cue, no urgency implied.
    // Bands follow the section's own advice to plan seat reductions BEFORE the date:
    // inside a week there is no planning room left; inside a month there is.
    const infoUrg  = !isInfo ? '' : (s.days <= 7 ? 'now' : s.days <= 30 ? 'soon' : 'later');
    const infoCol  = infoUrg === 'now' ? 'var(--renew-now)' : infoUrg === 'soon' ? 'var(--renew-soon)' : 'var(--text-dim)';
    const infoBg   = infoUrg === 'now' ? 'var(--peach-dim)' : infoUrg === 'soon' ? 'var(--steel-dim)' : 'rgba(106,106,142,.08)';
    const color    = isInfo ? infoCol : isLocked ? '#e63946' : isExp ? '#ef6ea7' : isWarn ? '#ff9f80' : '#3ddad7';
    const bgColor  = isInfo ? infoBg : isLocked ? 'rgba(230,57,70,.10)' : isExp ? 'rgba(239,110,167,.10)' : isWarn ? 'rgba(255,159,128,.10)' : 'rgba(61,218,215,.08)';
    const badge    = isInfo ? 'Renewal' : isLocked ? 'Locked Out' : isExp ? (hasDate && s.days < 0 ? 'Expired' : 'Suspended') : isWarn ? 'Warning' : isTrial ? 'Trial' : 'Expiring';
    const daysAbs  = Math.abs(s.days || 0);
    // No known lifecycle date (LockedOut/Suspended never carry one): show the actionable
    // fact instead of a countdown -- how many users are still on this dead subscription.
    const daysText = isInfo
      ? (s.renewDate ? `renews ${escHtml(s.renewDate)}` : `renews in ${daysAbs}d`)
      : !hasDate
        ? `${s.consumed || 0} user${s.consumed === 1 ? '' : 's'} still assigned`
        : (s.days < 0 ? `expired ${daysAbs}d ago` : `${daysAbs}d remaining`);
    return `<div style="display:flex;align-items:center;gap:12px;padding:8px 14px;background:${bgColor};border-left:3px solid ${color};border-radius:6px;margin-bottom:6px">
      <span style="font-weight:600;color:${color};font-size:11px;min-width:70px;text-transform:uppercase">${badge}</span>
      <span style="flex:1;font-size:13px">${escHtml(s.sku)}</span>
      <span style="font-size:12px;color:var(--text-secondary)">${escHtml(s.seats)} seats</span>
      <span style="font-size:12px;font-weight:600;color:${color}">${daysText}</span>
    </div>`;
  };
  const warnRows = warnAlerts.map(renderRow).join('');
  const infoRows = infoAlerts.map(renderRow).join('');
  const headerNote = warnAlerts.length
    ? `${warnAlerts.length} ${warnAlerts.length === 1 ? 'license product requires' : 'license products require'} attention`
    : 'no subscriptions require attention';
  const infoBlock = infoAlerts.length
    ? `<div style="margin-top:14px"><div style="font-size:11px;font-weight:600;color:var(--text-dim);text-transform:uppercase;letter-spacing:.05em;margin-bottom:6px">Upcoming auto-renewals (${infoAlerts.length}) -- consider planning seat reductions before these dates</div>${infoRows}</div>`
    : '';
  box.innerHTML = `<div class="card" style="margin-bottom:20px">
    <h3 style="color:var(--p-pink)">Subscription Alerts <span style="font-size:12px;font-weight:400;color:var(--text-dim);margin-left:8px">${headerNote}</span></h3>
    <div style="margin-top:12px">${warnRows || '<div style="font-size:13px;color:var(--text-secondary);padding:4px 14px">No expiring, trial, or suspended subscriptions detected.</div>'}</div>
    ${infoBlock}
  </div>`;
}

// ── License Inventory (complete estate -- unlike SUB_ALERTS/POOL_SKUS this shows
//    EVERY owned SKU, so the dashboard answers "what do we actually own", not just
//    "what needs attention"). Paid SKUs first by annual cost, free/unpriced below. ──
function renderSkuInventory() {
  const box = document.getElementById('sku-inventory-section');
  if (!box || !SKU_INVENTORY || !SKU_INVENTORY.length) return;
  // This tab hosts alerts + inventory; unhide it whenever inventory exists
  // (renderSubAlerts early-returns on zero alerts, so it can't be the only unhider).
  const tabBtn = document.getElementById('sub-alerts-tab-btn');
  if (tabBtn) tabBtn.style.display = '';
  // price>0 is a catalog list-price lookup, not evidence of real spend -- a trial
  // subscription (e.g. an E5 trial) can carry a real price without being billed
  // yet, so it gets its own bucket instead of inflating the paid-seat headline
  // and hypothetical annual-cost sum (cubic PR #73 review catch).
  // Stable sorts keep tied products in the same inventory order as Excel
  // and Word (which omits unconsumed products). Do not re-sort by alias.
  const paid = SKU_INVENTORY.filter(s => s.price > 0 && !s.trial).sort((a, b) => b.annual - a.annual);
  const trialPriced = SKU_INVENTORY.filter(s => s.price > 0 && s.trial).sort((a, b) => b.annual - a.annual);
  const free = SKU_INVENTORY.filter(s => !(s.price > 0)).sort((a, b) => b.consumed - a.consumed);
  // Unit price keeps 2 decimals (a per-seat rate, matching the pricing CSV);
  // annual totals use the dashboard-wide whole-euro fmtEur.
  const fmtEur2 = v => '€' + Number(v).toLocaleString('en-GB', {minimumFractionDigits:2, maximumFractionDigits:2});
  const rowHtml = s => {
    const utilPct = s.total > 0 ? Math.round(s.consumed / s.total * 100) : 0;
    const barW = Math.max(0, Math.min(100, utilPct));
    const availColor = s.available < 0 ? '#e63946' : s.available > 0 ? 'var(--p-teal)' : 'var(--text-dim)';
    const chips = [];
    // A tenant subscription is bought for the whole tenant and never assigned, so it has no seats to count: the chip comes FIRST
    // (ahead of Trial and the status chips) and the cells below show the units bought, with no availability and no bar. A
    // zero in Assigned or a 0% bar would read as a subscription nobody uses that still costs money -- the opposite of the truth.
    if (s.tenant) chips.push('<span style="color:var(--p-teal);font-weight:600;font-size:10px;text-transform:uppercase">Tenant subscription</span>');
    // A retired licence is one Microsoft stopped selling. The chip carries the month it stopped (MM/yyyy, from the catalogue) and
    // nothing else on the row; the footnote below says what the word means. s.retired is that text, or empty / undefined (an inventory CSV
    // or an embedding from an older run has none), which draws no chip. It follows the Tenant subscription chip and leads Trial.
    if (s.retired) chips.push('<span style="color:var(--text-dim);font-weight:600;font-size:10px;text-transform:uppercase">Retired ' + escHtml(s.retired) + '</span>');
    if (s.trial) chips.push('<span style="color:#ffd166;font-weight:600;font-size:10px;text-transform:uppercase">Trial</span>');
    if (s.status && s.status !== 'Enabled') chips.push('<span style="color:#ef6ea7;font-weight:600;font-size:10px;text-transform:uppercase">' + escHtml(s.status) + '</span>');
    if (s.capState && s.capState !== 'Enabled' && s.capState !== s.status) chips.push('<span style="color:#ff9f80;font-size:10px;text-transform:uppercase">' + escHtml(s.capState) + '</span>');
    if (s.renew) chips.push('<span style="color:var(--text-dim);font-size:11px">renews ' + escHtml(s.renew) + '</span>');
    // The tenant cell carries an empty data-sort so a click on this column keeps sorting the seat rows as numbers: "N units"
    // is not readable as one, and a single such cell would put the whole section on the text compare.
    const assignedCell = s.tenant
      ? '<td data-sort="" style="white-space:nowrap">' + s.total + ' unit' + (s.total === 1 ? '' : 's') + '</td>'
      : '<td style="white-space:nowrap">' + s.consumed + ' / ' + s.total + '</td>';
    const availableCell = s.tenant
      ? '<td style="color:var(--text-dim)">-</td>'
      : '<td style="color:' + availColor + ';font-weight:600">' + s.available + '</td>';
    const utilizationCell = s.tenant
      ? '<td style="color:var(--text-dim)">-</td>'
      : '<td><div class="bd-track" style="min-width:90px"><div class="bd-fill" style="width:' + barW + '%;background:linear-gradient(90deg,var(--p-purple),var(--p-teal))"></div></div><div style="font-size:10px;color:var(--text-dim)">' + utilPct + '%</div></td>';
    return '<tr>'
      + '<td style="text-align:left" data-sku="' + escHtml(s.sku) + '">' + escHtml(s.name) + '</td>'
      + assignedCell
      + availableCell
      + utilizationCell
      + '<td style="white-space:nowrap">' + (s.price > 0 ? fmtEur2(s.price) : '-') + '</td>'
      + '<td style="white-space:nowrap">' + (s.annual > 0 ? fmtEur(s.annual) : '-') + '</td>'
      + '<td style="text-align:left">' + (chips.join(' ') || '') + '</td>'
      + '</tr>';
  };
  // The headline counts SEATS. A tenant subscription's units are bought for the tenant, not seats, so they stay out of both
  // figures; the row itself stays in the paid bucket (a priced tenant subscription is paid) and is sorted by annual cost.
  const seatRows = paid.filter(s => !s.tenant);
  const paidConsumed = seatRows.reduce((a, s) => a + s.consumed, 0);
  const paidTotal = seatRows.reduce((a, s) => a + s.total, 0);
  const sectionHeader = (label, count) => '<tr><td colspan="7" style="text-align:left;font-size:11px;font-weight:600;color:var(--text-dim);text-transform:uppercase;letter-spacing:.05em;padding-top:14px">' + label + ' (' + count + ')</td></tr>';
  const trialHeader = trialPriced.length ? sectionHeader('Trial (not yet billed)', trialPriced.length) : '';
  const freeHeader = free.length ? sectionHeader('Free &amp; unpriced', free.length) : '';
  // One <tbody> per bucket, and each section heading in a tbody of its own. The headers are
  // sortable (lsort), and lsortApply orders rows WITHIN each tbody -- so a click on the euro
  // column re-orders the paid SKUs among themselves and leaves the trial and free sections
  // where they are, instead of scattering three deliberately separate populations into one
  // undifferentiated list. Row order inside every section is untouched until that click.
  const section = (header, items) => (items.length ? (header ? '<tbody>' + header + '</tbody>' : '')
    + '<tbody>' + items.map(rowHtml).join('') + '</tbody>' : '');
  // The last footnote sentence names the Retired chip, and only when a row carries one: with none the footnote is the text it always was.
  const retiredNote = SKU_INVENTORY.some(s => s.retired) ? ' Retired: a licence Microsoft stopped selling in the month shown.' : '';
  box.innerHTML = '<div class="card">'
    + '<h3>License Inventory <span style="font-size:12px;font-weight:400;color:var(--text-dim);margin-left:8px">' + SKU_INVENTORY.length + ' license type(s) -- ' + paidConsumed + ' of ' + paidTotal + ' paid seats in use</span></h3>'
    + '<div class="tbl-wrap" style="margin-top:12px"><table class="lsort">'
    + '<thead><tr><th style="text-align:left">License</th><th>Assigned / Total</th><th>Available</th><th>Utilization</th><th>&euro;/mo per seat</th><th>&euro;/yr</th><th style="text-align:left">Status</th></tr></thead>'
    + section('', paid) + section(trialHeader, trialPriced) + section(freeHeader, free)
    + '</table></div>'
    + '<p style="font-size:11px;color:var(--text-dim);margin-top:10px">A tenant subscription (storage, capacity or a plan bought for the whole tenant) has no assignable seats: its cost is the units bought at list price, it is counted in Total Annual M365 Spend and it is never listed in the Unassigned Licenses tile. Assigned-seat annual cost at list price. Unassigned paid seats also appear in the Pool Waste tile on the Overview tab -- except a licence counted per onboarded server, whose seats are not unassigned.' + retiredNote + '</p>'
    + '</div>';
}

// ── Copilot Adoption tab: shared trend-derived stats (consumed by all three zones) ──
// "Active" = distinct users with >=1 Copilot action that day; the raw daily series
// carries a strong weekday/weekend sawtooth, so callers use the windowed averages
// (avgLast/avgFirst) and the weekday/weekend split, not a single day's value.
function copilotTrendStats() {
  if (!COPILOT_TREND || COPILOT_TREND.length < 2) return null;
  const data = COPILOT_TREND;
  const n = data.length;
  const active = data.map(d => Number(d.Active) || 0);
  const enabled = data.map(d => Number(d.Enabled) || 0);
  const win = Math.max(1, Math.min(30, Math.floor(n / 2)));
  const avgLast = trendAvg(active.slice(-win));
  const avgFirst = trendAvg(active.slice(0, win));
  const enabledNow = enabled[n - 1], enabledFirst = enabled[0];
  // Same-window enabled-seat average, paired with avgLast for the "typical day"
  // percentage -- dividing a WINDOWED active average by a single day's enabled
  // count (enabledNow) silently mis-states the figure whenever seat count changed
  // across the window (same denominator-discipline bug class as the peakPct/
  // peakWeekPct fixes below; cubic PR #74 catch).
  const enabledAvgLast = trendAvg(enabled.slice(-win));
  let peakIdx = 0;
  active.forEach((v, i) => { if (v > active[peakIdx]) peakIdx = i; });
  const peak = active[peakIdx];
  // Percentage against the PEAK DAY's own enabled count, not the last day's --
  // on a tenant whose seat count changed over the window the two differ, and
  // dividing by enabledNow silently mis-states the figure (review fix).
  const enabledAtPeak = enabled[peakIdx];
  const peakPct = enabledAtPeak > 0 ? Math.round(peak / enabledAtPeak * 100) : 0;
  // Peak week: the tenant's own best FULL 7-day stretch -- an aspirational
  // "ceiling you've already proven you can hit" contrast to the "typical day"
  // baseline (replaces the old weekday/weekend collapse KPI, which was
  // structurally irrelevant/misleading for shift-work and non-Sat/Sun-weekend
  // tenants). Only i>=6 is eligible so a partial window at the very start can
  // never win. trendRolling7 is a hoisted function declaration (defined later
  // in this file), so calling it here is safe.
  const roll7 = trendRolling7(active);
  let peakWeekIdx = -1;
  for (let i = 6; i < n; i++) {
    // Skip a window with zero enabled seats -- a tenant that enabled Copilot
    // mid-window has a genuine "not yet provisioned" stretch at the start, and
    // every window ties at roll7=0 when there's no activity anywhere yet; without
    // this floor the pre-provisioning period wins by default and "Peak week"
    // renders a misleading 0%-of-seats figure for a week with no seats to measure
    // (cubic PR #73 follow-up catch).
    if (trendAvg(enabled.slice(i - 6, i + 1)) <= 0) continue;
    if (peakWeekIdx === -1 || roll7[i] > roll7[peakWeekIdx]) peakWeekIdx = i;
  }
  let peakWeekStartIdx = -1, peakWeekAvg = 0, peakWeekEnabledAvg = 0, peakWeekPct = 0;
  if (peakWeekIdx !== -1) {
    peakWeekStartIdx = peakWeekIdx - 6;
    peakWeekAvg = roll7[peakWeekIdx];
    // Same denominator discipline as peakPct above: average enabled seats over
    // THIS week, not enabledNow -- seat count can drift across a 7-day window
    // just as easily as across the whole trend.
    peakWeekEnabledAvg = trendAvg(enabled.slice(peakWeekStartIdx, peakWeekIdx + 1));
    peakWeekPct = peakWeekEnabledAvg > 0 ? Math.round(peakWeekAvg / peakWeekEnabledAvg * 100) : 0;
  }
  return {
    data, n, active, enabled, win, avgLast, avgFirst, enabledNow, enabledFirst, enabledAvgLast,
    peakIdx, peak, peakPct,
    peakWeekIdx, peakWeekStartIdx, peakWeekAvg, peakWeekEnabledAvg, peakWeekPct
  };
}

// ── Zone 1: hero verdict band ───────────────────────────────────────────────────────────────────────────────────
function renderCopilotHero() {
  const box = document.getElementById('copilot-hero-section');
  if (!box || !COPILOT_ROI || COPILOT_ROI.total === 0) return;
  const d = COPILOT_ROI;
  const everPct = Math.round(d.active / d.total * 100);
  const stats = copilotTrendStats();

  const tabBtn = document.getElementById('copilot-tab-btn');
  if (tabBtn) tabBtn.style.display = '';

  const kpi = (label, val, sub, mod) =>
    '<div class="kpi' + (mod ? ' ' + mod : '') + '">'
    + '<div class="label">' + label + '</div>'
    + '<div class="value">' + val + '</div>'
    + (sub ? '<div class="sub">' + sub + '</div>' : '')
    + '</div>';

  // D6: only assert a directional verdict with enough history (n>=14) and enough
  // holders (total>=5) that the underlying percentages aren't single-digit noise.
  const canVerdict = !!stats && stats.n >= 14 && d.total >= 5;
  // Divide by the SAME-window enabled-seat average (enabledAvgLast), not enabledNow
  // (a single day's count) -- avgLast is itself a windowed average, and mismatching
  // the two bases silently mis-states the percentage whenever seat count changed
  // across the window (same denominator-discipline bug class as peakPct/peakWeekPct
  // below; cubic PR #74 catch).
  const typicalPct = (stats && stats.enabledAvgLast > 0) ? Math.round(stats.avgLast / stats.enabledAvgLast * 100) : null;
  const isWideShallow = canVerdict && everPct >= 80 && typicalPct !== null && typicalPct < 30;

  // Ordered, mutually exclusive verdict buckets beyond the single wide-shallow
  // pattern above -- first match wins. Every threshold is a round, principled cutoff
  // (25%/30%/50%/80%), not tuned to one reference tenant, and every claim below is
  // something the available inputs literally support -- no per-app or per-day claims
  // (this function has no per-app data; see Zone 3 for that).
  //
  // Level (current state) is checked before trend (direction): the most actionable
  // fact on a snapshot dashboard is WHERE adoption stands today, not which way it's
  // moving. Healthy is checked before Low reach even though their gates read from
  // different sources (typicalPct from the trend report, everPct from the per-user
  // usage snapshot) -- a seat active today was necessarily active at some point in
  // the last window, so typicalPct>=50 implies everPct>=50 in essentially every real
  // case; this ordering only matters for the rare edge of heavy mid-window seat churn.
  //
  // Low reach is DELIBERATELY gated on d.total alone (not the full canVerdict floor):
  // everPct/d.active/d.total come entirely from the per-user usage snapshot, a
  // different, independently-collected report from the trend endpoint that backs
  // typicalPct/canVerdict -- the trend collector has its own failure history (PR #67:
  // silently 400ing for weeks) and requiring its 14-day history to unlock the single
  // most actionable Copilot finding (majority-unused licenses) would silently
  // suppress it on exactly the runs most likely to lack trend history, like a
  // tenant's first-ever audit.
  //
  // It ALSO requires d.measured: a failed Copilot usage download makes every
  // holder's own usage row absent, reading identically to genuine zero usage --
  // without this guard a totally unmeasured tenant would confidently render
  // "Fewer than half have ever used it" on data that was never actually collected
  // (the same RC2 discipline 100-CopilotAdoption.ps1 already applies to its own
  // COPILOT_RECLAIM text; cubic PR #74 catch).
  const canVerdictReach = d.total >= 5;
  const isHealthy = canVerdict && typicalPct !== null && typicalPct >= 50;
  const isLowReach = canVerdictReach && d.measured && everPct < 50;

  // Trend only fires in the remaining zone where level alone (Healthy/Wide-shallow/
  // Low-reach) doesn't already tell a clear story. 25% relative change between the
  // first and last "win"-day window average (win = min(30, floor(n/2)) -- up to 30
  // days, shorter on a report under 60 days, e.g. 15 days on a D30 run; capped at 30
  // regardless of how long the trend history is, so a long -ReportPeriod D180 run's
  // middle months are not reflected here) is large enough to read as a real move,
  // not day-to-day sawtooth noise. A magnitude floor (mirrors renderCopilotMatrix's
  // own SIGNAL_MIN convention) additionally guards against a 1-to-2-user blip reading as a
  // "meaningful" trend just because its RELATIVE change is large.
  const HERO_SIGNAL_MIN = 2.0; // mirrors renderCopilotMatrix's own SIGNAL_MIN convention (function-local there too)
  const trendBase = stats ? stats.avgFirst : 0;
  const trendMagnitudeOk = !!stats && Math.max(trendBase, stats.avgLast) >= HERO_SIGNAL_MIN;
  const trendChange = canVerdict && trendMagnitudeOk
    ? (trendBase > 0 ? (stats.avgLast - trendBase) / trendBase : (stats.avgLast > 0 ? Infinity : 0))
    : 0;
  const isGrowing = canVerdict && trendMagnitudeOk && trendChange >= 0.25;
  const isDeclining = canVerdict && trendMagnitudeOk && trendBase > 0 && trendChange <= -0.25;

  const reviewUse = Number(d.reviewUse) || 0;
  let kpiHtml = reviewUse > 0
    ? kpi('Confirmed use (' + COPILOT_PERIOD_LABEL + ')', everPct + '%', d.active + ' of ' + d.total + ' confirmed &middot; ' + reviewUse + ' more with other or uncertain use')
    : kpi('Ever used (' + COPILOT_PERIOD_LABEL + ')', everPct + '%', d.active + ' of ' + d.total + ' touched it once');
  if (stats && stats.enabledNow > 0) {
    const enabledDelta = stats.enabledNow - stats.enabledFirst;
    // Peak week renders only when a true 7-day window exists (n>=7) -- a window
    // shorter than that must not fabricate a "week" out of 2-6 samples (RC2
    // discipline, same idiom as the weekday/weekend KPI it replaces).
    let peakWeekKpi = '';
    if (stats.peakWeekIdx !== -1) {
      const startDate = escHtml(stats.data[stats.peakWeekStartIdx].Date || '');
      const endDate = escHtml(stats.data[stats.peakWeekIdx].Date || '');
      peakWeekKpi = kpi('Peak week', trendFmt1(stats.peakWeekAvg),
        stats.peakWeekPct + '% of seats avg &middot; ' + startDate + '&ndash;' + endDate, 'good');
    }
    kpiHtml = kpi('Active on a typical day', typicalPct + '%',
        Math.round(stats.avgLast) + ' of ' + Math.round(stats.enabledAvgLast) + ' seats &middot; ~' + stats.peakPct + '% on the peak day', 'good')
      + kpiHtml
      + kpi('Enabled seats', stats.enabledNow,
        (enabledDelta === 0 ? 'unchanged' : (enabledDelta > 0 ? '+' + enabledDelta : String(enabledDelta))) + ' since ' + escHtml(stats.data[0].Date || ''))
      + kpi('Peak day', stats.peak, stats.peakPct + '% of enabled &middot; ' + escHtml(stats.data[stats.peakIdx].Date || ''))
      + peakWeekKpi;
  }

  // Audit log (audit-log PR 3, Task 6): drawn ONLY outside the Unread state, so an Unread page's hero is the hero it was. The median is
  // computed in PowerShell, in the Measured state alone, over the holders with a Copilot card whose interactions the log could date
  // (review findings N1 and R4): d.medianInteractions is a number or null, and the KPI exists only for a number. The Observed state
  // draws a note of its own beside the blank, with the reason: the positives of a read that was not measured are a lower bound, and a
  // median over them would be a figure the data does not support. A KPI built here must also be CONCATENATED into the output below
  // (the PR #116 splice-site class: a value that is computed and never spliced in renders nothing), which a splice pin proves.
  let medianKpi = '';
  let auditNote = '';
  if (typeof d.medianInteractions === 'number') {
    const medianExcluded = Number(d.medianExcluded) || 0;
    // The window phrase is the one Get-AuditLogWindowPhrase wrote ("in the last 90 days", "in the 63 of the last 90 days the audit log
    // covered", "in the 1 day of the last 90 days the audit log covered", "in the collected audit log window"): each of them begins with
    // "in", so it closes the sentence as a clause of its own and the note never names the audit log twice in a row.
    const medianWindow = d.auditWindow ? ', ' + escHtml(d.auditWindow) : '';
    // A median of two middle values can end in .5: a whole number prints as it is, a fraction through the page's own one-decimal format.
    medianKpi = kpi('Median interactions per active holder',
      Number.isInteger(d.medianInteractions) ? String(d.medianInteractions) : trendFmt1(d.medianInteractions),
      'Holders with a Copilot card whose interactions the log could date' + medianWindow
        + (medianExcluded > 0 ? ' &middot; ' + medianExcluded + ' holder(s) with activity on undated records are not in the median' : ''));
  } else if (d.auditState === 'Observed') {
    auditNote = '<div class="cp-nodata" style="margin-top:12px">audit log: activity observed, ' + escHtml(d.auditReason || '') + ' -- no median asserted</div>';
  }

  let verdictTitle, verdictSub;
  if (isHealthy) {
    verdictTitle = 'Strong, <span class="cp-em">everyday adoption</span>';
    verdictSub = 'Most enabled seats are actively using Copilot on a typical day, not just trying it once.';
  } else if (isWideShallow) {
    verdictTitle = 'Wide reach, <span class="cp-em">shallow daily depth</span>';
    verdictSub = 'Almost every seat has tried Copilot at least once, but only a minority are still using it on a typical day.';
  } else if (isLowReach) {
    // Audit-log PR 3 (cubic, PR #367): outside the Unread state a holder the confirmed audit log shows using Copilot without a verified prompt is
    // counted on the watchlist, not as active, so "ever used it" and "no recorded use at all" would be false for that holder. There the verdict
    // names the two readings it rests on; an Unread page keeps the verdict it always had, byte for byte.
    if (reviewUse > 0) {
      verdictTitle = 'Fewer than half show <span class="cp-em">confirmed use</span>';
      verdictSub = 'Most Copilot licenses in this tenant show no confirmed use in the last ' + COPILOT_PERIOD_LABEL + '. ' + reviewUse + ' more holder(s) show other use, such as web Chat or Edge, or use that could not be dated.';
    } else if (d.auditState === 'Observed' || d.auditState === 'Measured') {
      verdictTitle = 'Fewer than half show <span class="cp-em">confirmed use</span>';
      verdictSub = 'Most Copilot licenses in this tenant show no Copilot activity in the usage report in the last ' + COPILOT_PERIOD_LABEL + ' and no verified prompt in the audit log.';
    } else {
      verdictTitle = 'Fewer than half have <span class="cp-em">ever used it</span>';
      verdictSub = 'Most Copilot licenses in this tenant show no recorded use at all in the last ' + COPILOT_PERIOD_LABEL + '.';
    }
  } else if (isGrowing) {
    verdictTitle = 'Adoption is <span class="cp-em">trending up</span>';
    verdictSub = 'Daily active use in the recent window is meaningfully higher than earlier in the period.';
  } else if (isDeclining) {
    verdictTitle = 'Adoption is <span class="cp-em">trending down</span>';
    verdictSub = 'Daily active use in the recent window is meaningfully lower than earlier in the period.';
  } else {
    verdictTitle = 'Copilot adoption at a glance';
    verdictSub = 'How Copilot license holders are using it, day to day.';
  }

  const segments = [
    { label: 'Active', count: d.active, color: 'var(--p-teal)' },
    { label: 'Watchlist', count: d.watchlist, color: 'var(--p-peach)' },
    { label: 'Reclaim', count: d.reclaim, color: 'var(--p-pink)' }
  ].filter(s => s.count > 0);
  const pipeHtml = segments.map(s =>
    '<div class="cp-seg"><span class="cp-dot" style="background:' + s.color + '"></span>' + s.label + ' <b style="font-family:\'JetBrains Mono\',monospace">' + s.count + '</b></div>'
  ).join('');
  // D5 guard: the line renders only for a REAL priced investment. annualInvestment
  // is 0 (not absent) when every holder sits on an unpriced Copilot SKU -- the
  // typeof-check alone would render a fake "EUR0" as if it were a measured price,
  // so an explicit > 0 gate hides the unpriced case (Codex review catch on PR #72).
  const euroHtml = (typeof d.annualInvestment === 'number' && d.annualInvestment > 0)
    ? '<div class="cp-euro">Annual investment <b>' + fmtEur(d.annualInvestment) + '</b>&nbsp;&middot;&nbsp;Cost per active user <b>' + (d.active > 0 ? fmtEur(Math.round(d.annualInvestment / d.active)) + '/yr' : '&mdash;') + '</b></div>'
    : '';

  box.innerHTML = '<div class="card">'
    + '<div class="cp-eyebrow">Copilot Adoption &mdash; the one-line verdict</div>'
    + '<div class="cp-verdict">' + verdictTitle + '</div>'
    + '<div class="cp-verdict-sub">' + verdictSub + '</div>'
    + '<div class="kpis" style="margin-top:14px">' + kpiHtml + medianKpi + '</div>'
    + auditNote
    + '<div class="cp-pipefoot">' + pipeHtml + euroHtml + '</div>'
    + '</div>';
}

function trendRolling7(vals) {
  return vals.map(function (_, i) {
    var slice = vals.slice(Math.max(0, i - 6), i + 1);
    return slice.reduce(function (a, b) { return a + b; }, 0) / slice.length;
  });
}
function trendAvg(vals) {
  if (!vals.length) return 0;
  return vals.reduce(function (a, b) { return a + b; }, 0) / vals.length;
}
function trendParseDate(s) {
  var m = /^(\d{2})\/(\d{2})\/(\d{4})$/.exec(s || '');
  return m ? new Date(+m[3], +m[2] - 1, +m[1]) : null;
}
function trendFmt1(v) {
  return (Math.round(v * 10) / 10).toLocaleString('de-DE', { minimumFractionDigits: 1, maximumFractionDigits: 1 });
}
function trendDirBadge(recent, earlier) {
  if (recent > earlier * 1.05) return { sym: '&#9650;', col: '#7bd88f' };
  if (recent < earlier * 0.95) return { sym: '&#9660;', col: '#ff8a65' };
  return { sym: '&#8594;', col: 'var(--text-secondary)' };
}
// Shared by the Zone 3 matrix and the deep-dive graph modal; 'ALL' is the pseudo-key
// for the tenant-wide Any App series (always present in the embed).
const TREND_APPS = [
  { key: 'Chat', label: 'Copilot Chat' }, { key: 'Teams', label: 'Teams' },
  { key: 'Outlook', label: 'Outlook' }, { key: 'Word', label: 'Word' },
  { key: 'Excel', label: 'Excel' }, { key: 'PowerPoint', label: 'PowerPoint' },
  { key: 'Loop', label: 'Loop' }, { key: 'OneNote', label: 'OneNote' }
];
function trendSeriesFor(appKey) {
  if (appKey === 'ALL') return COPILOT_TREND.map(d => Number(d.Active) || 0);
  return COPILOT_TREND.map(d => Number(d[appKey]) || 0);
}

// ── Zone 2: promoted daily-active trend, real -ReportPeriod window (always visible;
// the deep-dive modal below is opt-in detail, not the only way to see the chart --
// this reverses PR #69's "hide the chart behind a per-app tile click" decision per
// explicit request). Get-CopilotAdoptionTrend genuinely threads -ReportPeriod into
// the Graph call (period='$ReportPeriod'), so the heading uses COPILOT_PERIOD_LABEL,
// not a hardcoded "90-day" claim (guide-refresh Task 5 verification) ──
function renderCopilotTrendChart() {
  const box = document.getElementById('copilot-trend-section');
  if (!box) return;
  const stats = copilotTrendStats();
  if (!stats) { box.innerHTML = ''; return; }

  const tabBtn = document.getElementById('copilot-tab-btn');
  if (tabBtn) tabBtn.style.display = '';

  const { data, n, active, peak, peakIdx, peakPct, enabledNow, avgLast } = stats;
  const a7 = trendRolling7(active);
  const firstDate = escHtml(data[0].Date || '');
  const lastDate = escHtml(data[n - 1].Date || '');

  const W = 760, H = 260, padL = 44, padR = 16, padT = 16, padB = 26;
  const innerW = W - padL - padR, innerH = H - padT - padB;
  // D3: scaled to the active series only -- the enabled ceiling is stated as a KPI
  // in the hero band and as the idle-seats callout below, not drawn on this axis.
  const maxVal = Math.max(1, ...active) * 1.12;
  const xFor = i => padL + (n === 1 ? innerW / 2 : (i / (n - 1)) * innerW);
  const yFor = v => padT + innerH - ((Number(v) || 0) / maxVal) * innerH;
  const ptsOf = arr => arr.map((v, i) => xFor(i) + ',' + yFor(v)).join(' ');

  let bandsSvg = '';
  data.forEach((d, i) => {
    const dt = trendParseDate(d.Date);
    if (!dt || (dt.getDay() === 0 || dt.getDay() === 6) === false) return;
    const x0 = i > 0 ? xFor(i - 0.5) : padL;
    const x1 = i < n - 1 ? xFor(i + 0.5) : (W - padR);
    bandsSvg += '<rect x="' + x0.toFixed(1) + '" y="' + padT + '" width="' + Math.max(0, x1 - x0).toFixed(1) + '" height="' + innerH + '" style="fill:var(--overlay-soft)"/>';
  });

  let gridSvg = '';
  [0, 0.5, 1].forEach(frac => {
    const y = padT + innerH - frac * innerH;
    gridSvg += '<line x1="' + padL + '" y1="' + y + '" x2="' + (W - padR) + '" y2="' + y + '" style="stroke:var(--overlay-grid)" stroke-width="1"/>';
    gridSvg += '<text x="' + (padL - 8) + '" y="' + (y + 4) + '" text-anchor="end" font-size="10" style="fill:var(--text-dim)" font-family="JetBrains Mono, monospace">' + Math.round(maxVal * frac) + '</text>';
  });
  const tickIdx = [...new Set([0, Math.round((n - 1) / 3), Math.round((n - 1) * 2 / 3), n - 1])];
  tickIdx.forEach(i => {
    const anchor = i === 0 ? 'start' : (i === n - 1 ? 'end' : 'middle');
    gridSvg += '<text x="' + xFor(i) + '" y="' + (H - 8) + '" text-anchor="' + anchor + '" font-size="9" style="fill:var(--text-dim)" font-family="JetBrains Mono, monospace">' + escHtml(data[i].Date || '') + '</text>';
  });

  // Peak label flips anchor near the chart edges (same fix the x-axis date
  // ticks above already carry) so it can't clip outside the SVG viewBox when
  // the peak lands on the first/last day of the window.
  const peakNearLeft = xFor(peakIdx) < padL + 90;
  const peakAnchor = peakNearLeft ? 'start' : 'end';
  const peakLblX = peakNearLeft ? xFor(peakIdx) + 6 : xFor(peakIdx) - 6;
  const peakSvg = '<circle cx="' + xFor(peakIdx).toFixed(1) + '" cy="' + yFor(peak).toFixed(1) + '" r="4" style="fill:var(--p-teal);stroke:var(--navy-card)" stroke-width="2"/>'
    + '<text x="' + peakLblX.toFixed(1) + '" y="' + (yFor(peak) - 9).toFixed(1) + '" text-anchor="' + peakAnchor + '" font-size="10" style="fill:var(--text-primary)" font-family="JetBrains Mono, monospace">peak ' + peak + ' (' + peakPct + '%)</text>';

  // Inline-chart element ids are namespaced (cp-trend-inline-*) so they can never
  // collide with the untouched deep-dive modal's own cp-trend-* hover elements --
  // both can exist in the DOM at once when the modal has been opened.
  const chartSvg = '<svg id="cp-trend-inline-svg" viewBox="0 0 ' + W + ' ' + H + '" preserveAspectRatio="xMidYMid meet" style="width:100%;height:auto;display:block">'
    + bandsSvg + gridSvg
    + '<polyline points="' + ptsOf(active) + '" fill="none" style="stroke:var(--teal-faint)" stroke-width="1.5" vector-effect="non-scaling-stroke"/>'
    + '<polyline points="' + ptsOf(a7) + '" fill="none" style="stroke:var(--p-teal)" stroke-width="2.5" stroke-linejoin="round" vector-effect="non-scaling-stroke"/>'
    + peakSvg
    + '<line id="cp-trend-inline-guide" x1="0" y1="' + padT + '" x2="0" y2="' + (padT + innerH) + '" stroke-width="1" style="stroke:var(--overlay-strong);display:none"/>'
    + '<circle id="cp-trend-inline-dot" r="3.5" style="fill:var(--p-teal);display:none"/>'
    + '</svg>';

  const idle = Math.max(0, enabledNow - Math.round(avgLast));
  const idleCallout = '<div class="cp-idle-callout"><b>' + enabledNow + '</b> owned &middot; <b>' + Math.round(avgLast) + '</b> used on a typical day &middot; <b>~' + idle + '</b> idle'
    + '<span class="cp-idle-link" onclick="showCopilotTrendModal(\'ALL\')" data-tip="See the full ' + COPILOT_PERIOD_LABEL + ' history, including the enabled-seat ceiling drawn to scale">Full history &amp; per-app breakdown &rarr;</span></div>';

  box.innerHTML = '<div class="card">'
    + '<h3>Daily Active Users &mdash; ' + COPILOT_PERIOD_LABEL + ' trend'
    + '<span style="font-size:12px;font-weight:400;color:var(--text-dim);margin-left:8px">' + firstDate + ' &rarr; ' + lastDate + ' &bull; ' + n + ' day(s)</span></h3>'
    + '<div class="cp-eyebrow" style="margin:8px 0 4px">Bold line = 7-day average &middot; faint line = raw daily &middot; shaded columns = weekends</div>'
    + idleCallout
    + '<div style="position:relative">'
    + chartSvg
    + '<div id="cp-trend-inline-tip" style="display:none;position:absolute;top:6px;left:0;background:var(--navy-surface);border:1px solid var(--navy-border);border-radius:6px;padding:8px 10px;font-size:11px;color:var(--text-secondary);pointer-events:none;white-space:nowrap;z-index:5"></div>'
    + '</div>'
    + '</div>';

  const svgEl = document.getElementById('cp-trend-inline-svg');
  const tipEl = document.getElementById('cp-trend-inline-tip');
  const guideEl = document.getElementById('cp-trend-inline-guide');
  const dotEl = document.getElementById('cp-trend-inline-dot');
  svgEl.addEventListener('mousemove', ev => {
    const r = svgEl.getBoundingClientRect();
    if (!r.width) return;
    let i = Math.round(((ev.clientX - r.left) / r.width * W - padL) / innerW * (n - 1));
    i = Math.max(0, Math.min(n - 1, i));
    guideEl.setAttribute('x1', xFor(i)); guideEl.setAttribute('x2', xFor(i)); guideEl.style.display = '';
    dotEl.setAttribute('cx', xFor(i)); dotEl.setAttribute('cy', yFor(active[i])); dotEl.style.display = '';
    tipEl.innerHTML = '<b style="color:var(--text-primary)">' + escHtml(data[i].Date || '') + '</b>'
      + '<br>Active: ' + active[i]
      + '<br>7-day avg: ' + trendFmt1(a7[i]);
    tipEl.style.display = 'block';
    const px = xFor(i) / W * r.width;
    tipEl.style.left = Math.max(0, Math.min(r.width - tipEl.offsetWidth - 4, px + 12)) + 'px';
  });
  svgEl.addEventListener('mouseleave', () => {
    tipEl.style.display = 'none'; guideEl.style.display = 'none'; dotEl.style.display = 'none';
  });
}

// ── Zone 3: App Penetration & Daily Depth matrix ─────────────────────────────
// TREND_APPS (defined above) is the single source of truth for the 8-app list --
// reach comes from COPILOT_ROI.apps (always present when there are holders), depth
// from trendSeriesFor(key) (only meaningful once COPILOT_TREND carries per-app columns).
function renderCopilotMatrix() {
  const box = document.getElementById('copilot-matrix-section');
  if (!box || !COPILOT_ROI || COPILOT_ROI.total === 0) return;
  const d = COPILOT_ROI;
  // apps guard mirrors the retired renderCopilotRoi's own `d.apps || {}` --
  // unreachable today (the PS side always emits apps) but kept for parity.
  const apps = d.apps || {};
  const stats = copilotTrendStats();
  const hasDepth = !!stats && TREND_APPS.every(a => stats.data[0][a.key] !== undefined);
  const win = hasDepth ? stats.win : 0;
  // avg/day at/above which a depth sparkline carries real daily signal (D2/W4): below
  // this a bar still shows its reach and depth number, just no near-flat squiggle.
  const SIGNAL_MIN = 2.0;

  const rowsData = TREND_APPS.map(a => ({
    key: a.key,
    label: a.label,
    reach: apps[a.key] || 0,
    depthAvg: hasDepth ? trendAvg(trendSeriesFor(a.key).slice(-win)) : null
  })).sort((x, y) => y.reach - x.reach || (x.label||'').localeCompare(y.label||'', 'en-US') || (x.key||'').localeCompare(y.key||'', 'en-US'));

  let gradientDefs = '<svg width="0" height="0" style="position:absolute" aria-hidden="true"><defs>'
    + '<linearGradient id="cpt-spark-fill" x1="0" y1="0" x2="0" y2="1">'
    + '<stop offset="0%" style="stop-color:var(--p-teal)" stop-opacity=".25"/>'
    + '<stop offset="100%" style="stop-color:var(--p-teal)" stop-opacity="0"/>'
    + '</linearGradient></defs></svg>';

  // One shared y-scale across every rendered sparkline so a 3/day app doesn't
  // autoscale into looking as busy as the 8/day leader -- same principle the
  // retired tile grid documented for its own shared scale.
  const signalSeries = hasDepth ? rowsData.filter(r => r.depthAvg >= SIGNAL_MIN).map(r => trendRolling7(trendSeriesFor(r.key))) : [];
  const sharedSparkMax = Math.max(1, ...signalSeries.map(s7 => Math.max(...s7)));

  const microSparkline = (series) => {
    const s7 = trendRolling7(series);
    const SW = 100, SH = 28;
    const xy = s7.map((v, i) => [s7.length === 1 ? SW / 2 : (i / (s7.length - 1)) * SW, SH - 2 - (v / sharedSparkMax) * (SH - 4)]);
    const pts = xy.map(p => p[0].toFixed(1) + ',' + p[1].toFixed(1)).join(' ');
    return '<svg viewBox="0 0 ' + SW + ' ' + SH + '" preserveAspectRatio="none">'
      + '<polygon points="0,' + SH + ' ' + pts + ' ' + SW + ',' + SH + '" fill="url(#cpt-spark-fill)"/>'
      + '<polyline points="' + pts + '" fill="none" style="stroke:var(--p-teal)" stroke-width="2" stroke-linejoin="round" vector-effect="non-scaling-stroke"/>'
      + '</svg>';
  };

  const rowsHtml = rowsData.map(r => {
    const w = d.total > 0 ? Math.round(r.reach / d.total * 100) : 0;
    const notUsing = d.total - r.reach;
    const hasSignal = hasDepth && r.depthAvg >= SIGNAL_MIN;
    const depthCell = !hasDepth ? '<span class="cp-nodata">not measured</span>' : (trendFmt1(r.depthAvg) + '<span class="cp-unit">/day</span>');
    const sparkCell = !hasDepth ? '' : (hasSignal
      ? '<span onclick="event.stopPropagation();showCopilotTrendModal(' + escHtml(JSON.stringify(r.key)) + ')" data-tip="Click for the full ' + escHtml(r.label) + ' trend" style="cursor:pointer;display:block">' + microSparkline(trendSeriesFor(r.key)) + '</span>'
      : '<span class="cp-nodata">no daily signal</span>');
    const rowClick = notUsing > 0 ? ' onclick="showCopilotAppGap(' + escHtml(JSON.stringify(r.key)) + ')" style="cursor:pointer" data-tip="' + notUsing + ' holder(s) with no ' + escHtml(r.label) + ' activity &mdash; click to view"' : '';
    return '<div class="cp-mx-row"' + rowClick + '>'
      + '<div class="cp-mx-app">' + escHtml(r.label) + '</div>'
      + '<div class="cp-mx-reach"><div class="bd-track"><div class="bd-fill" style="width:' + w + '%;background:linear-gradient(90deg,var(--p-purple),var(--p-teal))"></div></div><div class="cp-mx-reachn">' + r.reach + '/' + d.total + '</div></div>'
      + '<div class="cp-mx-depthn">' + depthCell + '</div>'
      + '<div class="cp-mx-spark">' + sparkCell + '</div>'
      + '</div>';
  }).join('');

  // Why an Outlook bar can be structurally capped: a holder with no Exchange Online mailbox
  // (hybrid on-premises, or none provisioned) cannot use Copilot in Outlook at all, and
  // Copilot cannot ground on their mail or calendar anywhere else either. Only 'OnPremises'
  // and 'None' are answers -- 'Unknown' means the recipient sweep failed, and unmeasured
  // must never render as a finding.
  const noMbxHolders = (CP_HOLDERS || []).filter(u => u.MbxLoc === 'OnPremises' || u.MbxLoc === 'None');
  const noMbxNote = noMbxHolders.length > 0
    ? '<div style="margin-top:12px;padding:8px 10px;background:rgba(255,159,128,.08);border-left:3px solid var(--p-peach);font-size:12px;color:var(--text-secondary)">'
      + noMbxHolders.length + ' Copilot holder(s) have no Exchange Online mailbox -- Copilot in Outlook and mail/calendar grounding stay unavailable for them until a primary mailbox is provisioned or migrated to Exchange Online. Copilot still works on other cloud content for these users.</div>'
    : '';

  box.innerHTML = '<div class="card">'
    + '<h3>App Penetration &amp; Daily Depth<span style="font-size:12px;font-weight:400;color:var(--text-dim);margin-left:8px">across ' + d.total + ' holder(s)</span></h3>'
    + gradientDefs
    + '<div class="cp-mx-head"><div>App</div><div>Penetration &mdash; ever used, ' + COPILOT_PERIOD_LABEL + '</div><div style="text-align:right">Depth &mdash; avg/day</div><div>7-day trend</div></div>'
    + rowsHtml
    + noMbxNote
    + '</div>';
}

// Full trend graph for one tile in a modal: bold 7-day average + faint daily line,
// date ticks, hover tooltip. The tenant-wide ('ALL') graph keeps the enabled-seats
// ceiling as a dashed line; a per-app graph scales to its own series (a 55-seat
// ceiling would squash a 2-user app line flat) and states the seat count as text.
function showCopilotTrendModal(appKey) {
  if (!COPILOT_TREND || COPILOT_TREND.length < 2) return;
  const data = COPILOT_TREND;
  const n = data.length;
  const isAll = appKey === 'ALL';
  const appDef = isAll ? { label: 'All Copilot apps' } : TREND_APPS.find(a => a.key === appKey);
  if (!appDef || (!isAll && data[0][appKey] === undefined)) return;

  const series = trendSeriesFor(appKey);
  const enabled = data.map(d => Number(d.Enabled) || 0);
  const avg7 = trendRolling7(series);
  const win = Math.max(1, Math.min(30, Math.floor(n / 2)));
  const avgFirst = trendAvg(series.slice(0, win));
  const avgLast  = trendAvg(series.slice(-win));
  let peakIdx = 0;
  series.forEach((v, i) => { if (v > series[peakIdx]) peakIdx = i; });
  const dir = trendDirBadge(avgLast, avgFirst);
  const firstDate = escHtml(data[0].Date || '');
  const lastDate  = escHtml(data[n - 1].Date || '');

  const W = 760, H = 260, padL = 44, padR = 16, padT = 16, padB = 26;
  const innerW = W - padL - padR, innerH = H - padT - padB;
  const maxVal = isAll ? Math.max(1, ...enabled, ...series) : Math.max(1, ...series);
  const xFor = i => padL + (n === 1 ? innerW / 2 : (i / (n - 1)) * innerW);
  const yFor = v => padT + innerH - ((Number(v) || 0) / maxVal) * innerH;
  const ptsOf = arr => arr.map((v, i) => xFor(i) + ',' + yFor(v)).join(' ');

  let gridSvg = '';
  [0, 0.5, 1].forEach(frac => {
    const y = padT + innerH - frac * innerH;
    gridSvg += '<line x1="' + padL + '" y1="' + y + '" x2="' + (W - padR) + '" y2="' + y + '" style="stroke:var(--overlay-grid)" stroke-width="1"/>';
    gridSvg += '<text x="' + (padL - 8) + '" y="' + (y + 4) + '" text-anchor="end" font-size="10" style="fill:var(--text-dim)" font-family="JetBrains Mono, monospace">' + Math.round(maxVal * frac) + '</text>';
  });
  // X-axis date ticks (about four across the window, deduped for short windows)
  const tickIdx = [...new Set([0, Math.round((n - 1) / 3), Math.round((n - 1) * 2 / 3), n - 1])];
  tickIdx.forEach(i => {
    const anchor = i === 0 ? 'start' : (i === n - 1 ? 'end' : 'middle');
    gridSvg += '<text x="' + xFor(i) + '" y="' + (H - 8) + '" text-anchor="' + anchor + '" font-size="9" style="fill:var(--text-dim)" font-family="JetBrains Mono, monospace">' + escHtml(data[i].Date || '') + '</text>';
  });

  const statLine = 'Avg <b style="color:var(--text-primary)">' + trendFmt1(avgLast) + '</b>/day over the last ' + win + 'd'
    + ' (<span style="color:' + dir.col + '">' + dir.sym + '</span> from ' + trendFmt1(avgFirst) + ' in the first ' + win + 'd)'
    + ' &bull; peak <b style="color:var(--text-primary)">' + series[peakIdx] + '</b> on ' + escHtml(data[peakIdx].Date || '')
    + ' &bull; ' + enabled[n - 1] + (enabled[n - 1] === 1 ? ' enabled seat' : ' enabled seats');

  let legend = '<span><span style="display:inline-block;width:14px;height:3px;background:var(--p-teal);border-radius:2px;margin-right:6px;vertical-align:middle"></span>Active (7-day avg)</span>'
    + '<span><span style="display:inline-block;width:14px;height:3px;background:var(--teal-faint);border-radius:2px;margin-right:6px;vertical-align:middle"></span>Active (daily)</span>';
  if (isAll) {
    legend += '<span><span style="display:inline-block;width:14px;height:3px;background:var(--text-dim);border-radius:2px;margin-right:6px;vertical-align:middle"></span>Enabled users</span>';
  }

  clearBackState();
  document.getElementById('modal-content').innerHTML =
    '<h2 style="color:var(--p-teal);margin-bottom:4px">' + appDef.label + ' &mdash; Daily Active Users</h2>'
    + '<div style="color:var(--text-secondary);font-size:13px;margin-bottom:4px">' + firstDate + ' &rarr; ' + lastDate + ' &bull; ' + n + ' day(s)</div>'
    + '<div style="font-size:12px;color:var(--text-secondary);margin-bottom:12px">' + statLine + '</div>'
    + '<div style="position:relative">'
    + '<svg id="cp-trend-svg" viewBox="0 0 ' + W + ' ' + H + '" preserveAspectRatio="xMidYMid meet" style="width:100%;height:auto;display:block">'
    + gridSvg
    + (isAll ? '<polyline points="' + ptsOf(enabled) + '" fill="none" style="stroke:var(--text-dim)" stroke-width="2" stroke-dasharray="4 3"/>' : '')
    + '<polyline points="' + ptsOf(series) + '" fill="none" style="stroke:var(--teal-faint)" stroke-width="1.5"/>'
    + '<polyline points="' + ptsOf(avg7) + '" fill="none" style="stroke:var(--p-teal)" stroke-width="2.5"/>'
    + '<line id="cp-trend-guide" x1="0" y1="' + padT + '" x2="0" y2="' + (padT + innerH) + '" stroke-width="1" style="stroke:var(--overlay-strong);display:none"/>'
    + '<circle id="cp-trend-dot" r="3.5" style="fill:var(--p-teal);display:none"/>'
    + '</svg>'
    + '<div id="cp-trend-tip" style="display:none;position:absolute;top:6px;left:0;background:var(--navy-surface);border:1px solid var(--navy-border);border-radius:6px;padding:8px 10px;font-size:11px;color:var(--text-secondary);pointer-events:none;white-space:nowrap;z-index:5"></div>'
    + '</div>'
    + '<div style="display:flex;gap:20px;font-size:12px;margin-top:8px;flex-wrap:wrap">' + legend + '</div>';
  document.getElementById('modal-overlay').classList.add('open');

  // Hover: nearest-day tooltip with the exact values behind the smoothed line
  const svgEl = document.getElementById('cp-trend-svg');
  const tipEl = document.getElementById('cp-trend-tip');
  const guideEl = document.getElementById('cp-trend-guide');
  const dotEl = document.getElementById('cp-trend-dot');
  svgEl.addEventListener('mousemove', ev => {
    const r = svgEl.getBoundingClientRect();
    if (!r.width) return;
    let i = Math.round(((ev.clientX - r.left) / r.width * W - padL) / innerW * (n - 1));
    i = Math.max(0, Math.min(n - 1, i));
    guideEl.setAttribute('x1', xFor(i)); guideEl.setAttribute('x2', xFor(i)); guideEl.style.display = '';
    dotEl.setAttribute('cx', xFor(i)); dotEl.setAttribute('cy', yFor(series[i])); dotEl.style.display = '';
    tipEl.innerHTML = '<b style="color:var(--text-primary)">' + escHtml(data[i].Date || '') + '</b>'
      + '<br>Active: ' + series[i]
      + '<br>7-day avg: ' + trendFmt1(avg7[i])
      + '<br>Enabled seats: ' + enabled[i];
    tipEl.style.display = 'block';
    const px = xFor(i) / W * r.width;
    tipEl.style.left = Math.max(0, Math.min(r.width - tipEl.offsetWidth - 4, px + 12)) + 'px';
  });
  svgEl.addEventListener('mouseleave', () => {
    tipEl.style.display = 'none'; guideEl.style.display = 'none'; dotEl.style.display = 'none';
  });
}

// The audit-log fields of the Copilot holders are on the page only OUTSIDE the Unread state (audit-log PR 3, Task 6): the PowerShell side
// embeds CpInteractions / CpDays / CpHosts / CpGrounded / CpPrompts in CP_HOLDERS and writes COPILOT_ROI.auditState only then, and neither
// exists in the Unread state (the CSV keeps an unconfirmed family's positives, so a field shown on doubt would be shown as evidence). This is
// the ONE test every renderer below asks, so a page with no state renders no audit field at all.
function copilotAuditShown() {
  return !!COPILOT_ROI && (COPILOT_ROI.auditState === 'Observed' || COPILOT_ROI.auditState === 'Measured');
}
// One audit value as a table cell, escaped like every value here (host labels are data), or "not read" in the dim colour for a blank: the
// log was not read for it, which is not the same fact as a 0. An unread cell carries an EMPTY data-sort, so the column's numeric sort keeps
// its numbers together and puts the unread cells last in both directions (lsortCellText reads an explicit data-sort first).
function copilotAuditCell(v) {
  const unread = (v === '' || v === null || v === undefined);
  return '<td' + (unread ? ' data-sort=""' : '') + ' style="padding:10px 12px;font-size:11px;color:var(--text-secondary)">'
    + (unread ? '<span style="color:var(--text-dim)">not read</span>' : escHtml(String(v))) + '</td>';
}
// The Hosts value of one holder, by what the interactions count says. The stamper copies a host list only beside a POSITIVE interactions
// count, so an empty list is three different facts and "not read" is true of one of them only: a list that is there is shown in full; no
// list beside a measured 0 is "none" (the log was read for this holder and recorded no interaction, so no host); no list beside a positive
// count is "none recorded" (the log recorded interactions that carry no host label); no list beside a blank count is "not read" (the log was
// not read for this holder). The count is tested by TYPE: CpInteractions is the NUMBER 0, a positive number, or '' when unread, and a blank
// count is never turned into a 0. Returns the escaped markup and whether the value is unread (an unread cell carries the empty sort key).
function copilotAuditHostsView(h) {
  const hosts = h.CpHosts;
  if (hosts !== '' && hosts !== null && hosts !== undefined) return { html: escHtml(String(hosts)), unread: false };
  const interactions = h.CpInteractions;
  const dim = words => '<span style="color:var(--text-dim)">' + words + '</span>';
  if (interactions === 0) return { html: dim('none'), unread: false };
  if (typeof interactions === 'number' && interactions > 0) return { html: dim('none recorded'), unread: false };
  return { html: dim('not read'), unread: true };
}
// The Hosts cell of the gap modal: the view above in a table cell, with the empty sort key only when the value is unread.
function copilotAuditHostsCell(h) {
  const view = copilotAuditHostsView(h);
  return '<td' + (view.unread ? ' data-sort=""' : '') + ' style="padding:10px 12px;font-size:11px;color:var(--text-secondary)">' + view.html + '</td>';
}
// The "Audit log" block of one holder's detail: the five values and the host list in FULL (a card names three hosts at most), or '' when
// there is no such holder or the page has no audit state. A blank count is "not read", never a 0; the Hosts line follows the view above.
function copilotAuditDetailHtml(h) {
  if (!h || !copilotAuditShown()) return '';
  const item = (label, v) => '<li>' + escHtml(label) + ': ' + ((v === '' || v === null || v === undefined)
    ? '<span style="color:var(--text-dim)">not read</span>' : escHtml(String(v))) + '</li>';
  return '<hr class="modal-divider">'
    + '<div class="modal-field">'
    + '<div class="mf-label">Audit log</div>'
    + '<div class="mf-value" style="margin-top:4px"><ul style="padding-left:16px;margin:0">'
    + item('Interactions', h.CpInteractions) + item('Active days', h.CpDays) + item('Interactions with accessed resources', h.CpGrounded)
    + item('Prompts', h.CpPrompts) + '<li>Hosts: ' + copilotAuditHostsView(h).html + '</li>'
    + '</ul></div></div>';
}

function showCopilotAppGap(appName) {
  if (!CP_HOLDERS || CP_HOLDERS.length === 0) return;
  const notUsing = CP_HOLDERS.filter(u => !u.CpApps || !u.CpApps.match(new RegExp(appName, 'i')));
  if (notUsing.length === 0) return;
  clearBackState();
  const displayName = appName === 'Chat' ? 'Copilot Chat' : appName;
  // The wording follows whether the Copilot USAGE REPORT was read this run (COPILOT_ROI.measured, false when any holder's card says the
  // report was unavailable, whichever arm wrote it). Read, the claim is scoped to that report -- "in the usage report" -- because the audit
  // log and the other reports are separate sources and this modal reads the usage report alone (review finding R3). Not read, the report
  // measured nothing: the heading says "not reported" and the subtitle says why, never "no activity" (review finding Q1). The Chat key
  // already carries the product word, so it is not prefixed with "Copilot" a second time.
  const measured = !!(COPILOT_ROI && COPILOT_ROI.measured);
  const appPhrase = appName === 'Chat' ? displayName : 'Copilot ' + displayName;
  const auditOn = copilotAuditShown();
  let html = '<h2 style="color:var(--p-teal);margin-bottom:4px">' + escHtml(measured ? 'No ' + appPhrase + ' activity in the usage report' : appPhrase + ' activity not reported') + '</h2>';
  html += '<div style="color:var(--text-secondary);font-size:13px;margin-bottom:16px">' + (measured
    ? notUsing.length + ' of ' + CP_HOLDERS.length + ' Copilot holder(s) have no ' + escHtml(appPhrase) + ' activity in the usage report in ' + COPILOT_PERIOD_LABEL
    : 'The Copilot usage report was unavailable this run, so no ' + escHtml(displayName) + ' activity is reported for ' + notUsing.length + ' of ' + CP_HOLDERS.length + ' holder(s)') + '</div>';
  // Three more columns under "Audit log" outside the Unread state; one header row, so the sort helpers keep their column indexes.
  const auditHead = auditOn
    ? ['Interactions', 'Active days', 'Hosts'].map(label => '<th style="text-align:left;padding:10px 12px;font-weight:600;color:var(--text-secondary)">Audit log: ' + label + '</th>').join('')
    : '';
  html += '<table class="lsort" style="width:100%;border-collapse:collapse;font-size:13px"><thead><tr style="background:var(--navy-surface);border-bottom:1px solid var(--navy-border)"><th style="text-align:left;padding:10px 12px;font-weight:600;color:var(--text-secondary)">Name</th><th style="text-align:left;padding:10px 12px;font-weight:600;color:var(--text-secondary)">Department</th><th style="text-align:left;padding:10px 12px;font-weight:600;color:var(--text-secondary)">Active in (usage report)</th>' + auditHead + '</tr></thead><tbody>';
  notUsing.sort((a,b) => (a.Name||a.UPN||'').localeCompare(b.Name||b.UPN||'', 'en-US') || (a.UPN||'').localeCompare(b.UPN||'', 'en-US')).forEach(u => {
    const activeIn = u.CpApps ? escHtml(u.CpApps).replace(/;\s*/g, ' - ') : '<span style="color:var(--text-dim)">' + (measured ? 'None' : 'not reported') + '</span>';
    const auditCells = auditOn ? copilotAuditCell(u.CpInteractions) + copilotAuditCell(u.CpDays) + copilotAuditHostsCell(u) : '';
    const hasDetail = USERS.some(x => x.UPN === u.UPN);
    const click = hasDetail ? 'onclick="showCopilotUserDetail(' + escHtml(JSON.stringify(u.UPN||'')) + ')"' : '';
    const cursor = hasDetail ? 'cursor:pointer' : 'cursor:default';
    // The badge renders in EVERY gap modal, not just Outlook's: the mailbox fact is
    // account-level and true regardless of which app's gap list you are looking at, so it is
    // account context wherever it appears (the tooltip scopes its own claim to Copilot in
    // Outlook and mail/calendar grounding). In the Outlook list it additionally explains the
    // gap itself -- that holder is absent from the reach count because Copilot in Outlook is
    // unavailable to them, not because they declined to use it.
    // 'Unknown' is deliberately excluded -- see renderCopilotMatrix.
    // Second sentence is the counterweight the aggregate note also carries: PR #129 is explicit
    // that the licence is NOT wasted, so this badge must never state the limitation alone.
    const mbxBadge = (u.MbxLoc === 'OnPremises' || u.MbxLoc === 'None')
      ? ' <span data-tip="' + escHtml('No Exchange Online mailbox -- Copilot in Outlook and mail/calendar grounding unavailable until a primary mailbox is provisioned or migrated to Exchange Online. Copilot still works on other cloud content for this user.') + '" style="display:inline-block;font-size:9px;font-weight:700;color:var(--p-peach);border:1px solid var(--p-peach);border-radius:3px;padding:0 3px;vertical-align:middle;margin-left:4px">no cloud mailbox</span>'
      : '';
    html += '<tr style="border-bottom:1px solid var(--overlay-row);' + cursor + '" ' + (hasDetail ? 'data-tip="Click for full assessment"' : '') + ' ' + click + '>'
      + '<td style="padding:10px 12px">' + escHtml(u.Name||u.UPN) + admBadge(u.AdminPriv) + mbxBadge + '</td>'
      + '<td style="padding:10px 12px">' + escHtml(u.Dept||'') + '</td>'
      + '<td style="padding:10px 12px;font-size:11px;color:var(--text-secondary)">' + activeIn + '</td>'
      + auditCells
      + '</tr>';
  });
  html += '</tbody></table>';
  document.getElementById('modal-content').innerHTML = html;
  document.getElementById('modal-overlay').classList.add('open');
}

function showCopilotUserDetail(upn) {
  const u = USERS.find(x => x.UPN === upn);
  if (!u) return;
  showUserDetail(u);
  // The same holder's audit-log values (audit-log PR 3, Task 6), under an "Audit log" heading after the modal showUserDetail just drew:
  // the five values and the host list in full. Nothing outside the Audit-log states (copilotAuditDetailHtml answers ''). Appended with
  // insertAdjacentHTML, which leaves the modal's existing nodes alone (an innerHTML += would re-parse everything showUserDetail drew).
  const auditHtml = copilotAuditDetailHtml((CP_HOLDERS || []).find(h => h.UPN === upn));
  if (auditHtml) document.getElementById('modal-content').insertAdjacentHTML('beforeend', auditHtml);
}

function extractAmount(body) {
  // Pull out trailing cost/savings amounts into a styled badge
  // Patterns ordered from most specific to most general; first match wins
  const patterns = [
    /\.\s*((?:Potential |Estimated )?(?:savings|cost|waste):\s*\u20AC(?:[\d.,]|[\u00A0\u202F\u2019\u0027\u060C\u066B\u066C\u2E41](?=\d))+\/mo\s*\(\u20AC(?:[\d.,]|[\u00A0\u202F\u2019\u0027\u060C\u066B\u066C\u2E41](?=\d))+\/yr\))\.?$/i,
    /\.\s*(Annual (?:waste|cost|overlap cost|savings|compliance cost|licensing cost):\s*\u20AC(?:[\d.,]|[\u00A0\u202F\u2019\u0027\u060C\u066B\u066C\u2E41](?=\d))+(?:\/yr)?)\.?$/i,
    /\.\s*(Saves?\s*\u20AC(?:[\d.,]|[\u00A0\u202F\u2019\u0027\u060C\u066B\u066C\u2E41](?=\d))+\/mo\s*\(\u20AC(?:[\d.,]|[\u00A0\u202F\u2019\u0027\u060C\u066B\u066C\u2E41](?=\d))+\/yr\))\.?$/i,
    /\.\s*(Estimated compliance cost:\s*\u20AC(?:[\d.,]|[\u00A0\u202F\u2019\u0027\u060C\u066B\u066C\u2E41](?=\d))+(?:\/yr)?)\.?$/i,
    /\.\s*((?:Annual |Estimated )?(?:cost|savings):\s*\u20AC(?:[\d.,]|[\u00A0\u202F\u2019\u0027\u060C\u066B\u066C\u2E41](?=\d))+(?:\/yr)?)\.?$/i,
    // v0.9.159: the label 16 sites across 15 right-sizing scenario files share. Patterns 2 and 5 anchor the
    // capture immediately after a period, where "Potential " sits instead, so it never
    // chipped and those cards rendered their figure as an ordinary bullet. Added as its
    // own alternative rather than widened into pattern 2/5 so the exact accepted spelling
    // stays readable. The conditional-money exception is UNCHANGED: a label with words
    // between the keyword and the colon ("Potential savings if confirmed:") still cannot
    // match, which is what keeps a zeroed card's figure unbadged.
    /\.\s*(Potential annual savings:\s*\u20AC(?:[\d.,]|[\u00A0\u202F\u2019\u0027\u060C\u066B\u066C\u2E41](?=\d))*\d(?:\/yr)?)\.?$/i
  ];
  for (const rx of patterns) {
    const am = body.match(rx);
    if (am) {
      const cleaned = body.replace(rx, '.').replace(/\.\s*\.$/, '.').trim();
      return { body: cleaned, amount: am[1] };
    }
  }
  return { body: body, amount: null };
}
// Label → border + badge colors
const REC_LABEL_COLORS = {
  // Pink -- dormant / inactive / never signed in
  'DORMANT':              { border:'#ef6ea7', bg:'rgba(239,110,167,.12)', text:'#ef6ea7' },
  'DORMANT ADMIN REVIEW': { border:'#ef6ea7', bg:'rgba(239,110,167,.12)', text:'#ef6ea7' },
  'DORMANT CLOUD PC':     { border:'#ef6ea7', bg:'rgba(239,110,167,.12)', text:'#ef6ea7' },
  'STALE SIGN-IN':        { border:'#ef6ea7', bg:'rgba(239,110,167,.12)', text:'#ef6ea7' },
  'NEVER SIGNED IN':      { border:'#ef6ea7', bg:'rgba(239,110,167,.12)', text:'#ef6ea7' },
  'INACTIVE HOLD':        { border:'#ef6ea7', bg:'rgba(239,110,167,.12)', text:'#ef6ea7' },
  'INACTIVE MAILBOX':     { border:'#ef6ea7', bg:'rgba(239,110,167,.12)', text:'#ef6ea7' },
  // Peach -- disabled / compliance / licensing
  'DISABLED ACCOUNT':     { border:'#ff9f80', bg:'rgba(255,159,128,.12)', text:'#ff9f80' },
  'DISABLED SHARED MAILBOX': { border:'#ff9f80', bg:'rgba(255,159,128,.12)', text:'#ff9f80' },
  'LICENSING CHECK':      { border:'#ff9f80', bg:'rgba(255,159,128,.12)', text:'#ff9f80' },
  'LICENSING ERROR':      { border:'#ff9f80', bg:'rgba(255,159,128,.12)', text:'#ff9f80' },
  'CLOUD PC REVIEW':      { border:'#ff9f80', bg:'rgba(255,159,128,.12)', text:'#ff9f80' },
  'SECURITY GAP':         { border:'#ef6ea7', bg:'rgba(239,110,167,.12)', text:'#ef6ea7' },
  // Warm peach -- activity warnings
  'NO ACTIVITY':          { border:'#ff8a65', bg:'rgba(255,138,101,.12)', text:'#ff8a65' },
  'BACKGROUND SYNC ONLY': { border:'#ff8a65', bg:'rgba(255,138,101,.12)', text:'#ff8a65' },
  'EXPENSIVE COLD STORAGE': { border:'#ff8a65', bg:'rgba(255,138,101,.12)', text:'#ff8a65' },
  'FORWARDING MAILBOX':   { border:'#ff8a65', bg:'rgba(255,138,101,.12)', text:'#ff8a65' },
  // Teal -- shared mailbox
  'SHARED MAILBOX HOLD':  { border:'#3ddad7', bg:'rgba(61,218,215,.12)', text:'#3ddad7' },
  'SHARED MAILBOX':       { border:'#3ddad7', bg:'rgba(61,218,215,.12)', text:'#3ddad7' },
  'SHARED MAILBOX REVIEW': { border:'#3ddad7', bg:'rgba(61,218,215,.12)', text:'#3ddad7' },
  // Navy -- duplicates / overlaps / right-sizing
  'DUPLICATE COVERAGE':   { border:'#5b89b6', bg:'rgba(91,137,182,.12)', text:'#5b89b6' },
  'DUPLICATE REVIEW':     { border:'#5b89b6', bg:'rgba(91,137,182,.12)', text:'#5b89b6' },
  'OVERLAPPING LICENSE':  { border:'#5b89b6', bg:'rgba(91,137,182,.12)', text:'#5b89b6' },
  'SUITE INVERSION':      { border:'#5b89b6', bg:'rgba(91,137,182,.12)', text:'#5b89b6' },
  'BUNDLE CONSOLIDATION': { border:'#5b89b6', bg:'rgba(91,137,182,.12)', text:'#5b89b6' },
  'BUNDLE OPPORTUNITY':   { border:'#5b89b6', bg:'rgba(91,137,182,.12)', text:'#5b89b6' },
  // Steel blue -- admin / automation / service accounts
  'ADMIN':                { border:'#5b89b6', bg:'rgba(91,137,182,.12)', text:'#5b89b6' },
  'AUTOMATION ACCOUNT':   { border:'#5b89b6', bg:'rgba(91,137,182,.12)', text:'#5b89b6' },
  'NON-HUMAN ACCOUNT REVIEW': { border:'#5b89b6', bg:'rgba(91,137,182,.12)', text:'#5b89b6' },
  'LEGACY SERVICE ACCOUNT': { border:'#5b89b6', bg:'rgba(91,137,182,.12)', text:'#5b89b6' },
  'GUEST ACCOUNT':        { border:'#5b89b6', bg:'rgba(91,137,182,.12)', text:'#5b89b6' },
  // Deep teal -- Copilot
  'COPILOT RECLAIM':      { border:'#2ec4b6', bg:'rgba(46,196,182,.12)', text:'#2ec4b6' },
  'COPILOT WATCHLIST':    { border:'#2ec4b6', bg:'rgba(46,196,182,.12)', text:'#2ec4b6' },
  'COPILOT PREREQUISITE': { border:'#2ec4b6', bg:'rgba(46,196,182,.12)', text:'#2ec4b6' },
  'COPILOT STUDIO':       { border:'#3ddad7', bg:'rgba(61,218,215,.12)', text:'#3ddad7' },
  // Soft purple -- frontline / right-sizing
  'FRONTLINE CANDIDATE':  { border:'#8b7ed8', bg:'rgba(139,126,216,.12)', text:'#8b7ed8' },
  'FRONTLINE RESCUE':     { border:'#8b7ed8', bg:'rgba(139,126,216,.12)', text:'#8b7ed8' },
  'FRONTLINE ADD-ON STACKING': { border:'#8b7ed8', bg:'rgba(139,126,216,.12)', text:'#8b7ed8' },
  'INACTIVE ADD-ON':      { border:'#8b7ed8', bg:'rgba(139,126,216,.12)', text:'#8b7ed8' },
  'INACTIVE ADD-ON REVIEW': { border:'#8b7ed8', bg:'rgba(139,126,216,.12)', text:'#8b7ed8' },
  // Muted -- data / info
  'DATA GAP':             { border:'var(--text-dim)', bg:'rgba(106,106,142,.12)', text:'var(--text-dim)' },
};
function getLabelStyle(label) {
  const uc = label.toUpperCase();
  for (const [k,v] of Object.entries(REC_LABEL_COLORS)) { if (uc === k) return v; }
  // Partial match for compound labels like "DUPLICATE COVERAGE"
  for (const [k,v] of Object.entries(REC_LABEL_COLORS)) { if (uc.startsWith(k)) return v; }
  return { border:'#48349a', bg:'rgba(72,52,154,.15)', text:'var(--text-secondary)' };
}
function styleNotes(html) {
  // Style NOTE:, SECURITY:, CAUTION:, IMPORTANT: as colored callout blocks
  return html
    .replace(/\bNOTE:\s*/gi, '<div style="margin-top:6px;padding:5px 8px;background:rgba(91,137,182,.12);border-left:3px solid #5b89b6;border-radius:0 4px 4px 0;font-size:11.5px;color:#5b89b6;line-height:1.5"><strong>Note:</strong> ')
    .replace(/\bSECURITY:\s*/gi, '<div style="margin-top:6px;padding:5px 8px;background:rgba(239,110,167,.12);border-left:3px solid #ef6ea7;border-radius:0 4px 4px 0;font-size:11.5px;color:#ef6ea7;line-height:1.5"><strong>Security:</strong> ')
    .replace(/\bCAUTION:\s*/gi, '<div style="margin-top:6px;padding:5px 8px;background:rgba(255,159,128,.12);border-left:3px solid #ff9f80;border-radius:0 4px 4px 0;font-size:11.5px;color:#ff9f80;line-height:1.5"><strong>Caution:</strong> ')
    .replace(/\bIMPORTANT:\s*/gi, '<div style="margin-top:6px;padding:5px 8px;background:rgba(255,159,128,.12);border-left:3px solid #ff9f80;border-radius:0 4px 4px 0;font-size:11.5px;color:#ff9f80;line-height:1.5"><strong>Important:</strong> ')
    // Close the div: match from the callout open tag to end of string or next callout/pipe
    .replace(/(<div style="margin-top:6px[^>]*><strong>\w+:<\/strong>\s*)([\s\S]*?)(?=<div style="margin-top:6px|$)/g, '$1$2</div>');
}
// TAG_DISPLAY_LABELS is declared in the interpolated section above.
// TAG_LABEL_STYLE_MAP: maps every raw tag to a colour style object.
// Generated from PowerShell to cover all tags.
// TAG_LABEL_STYLE_MAP is declared in the interpolated section above
function getTagLabelStyle(tag) {
  return TAG_LABEL_STYLE_MAP[tag] || { border:'#48349a', bg:'rgba(72,52,154,.15)', text:'var(--text-secondary)' };
}
// Render a segment body for readability. Single-sentence bodies render inline
// (verbatim). Multi-sentence bodies become a bulleted list -- each sentence is a
// <li>, except NOTE:/SECURITY:/CAUTION:/IMPORTANT: sentences which break out as
// their own styleNotes() callout block (order preserved). A sentinel avoids JS
// regex lookbehind for older-browser safety.
// KEEP-IN-SYNC with M365-RemediationPlan.ps1 formatRecBody().
function formatRecBody(body) {
  var src = String(body || '');
  var SEP = String.fromCharCode(1);  // sentinel -- never appears in assessment text
  var marked = src.replace(/([.!?])\s+(?=[A-Z0-9])/g, '$1' + SEP);
  var sentences = marked.split(SEP).map(function(s){ return s.trim(); }).filter(function(s){ return s; });
  if (sentences.length <= 1) return styleNotes(escHtml(src));
  var out = '', bullets = [];
  var flush = function(){
    if (bullets.length) {
      out += '<ul style="margin:4px 0;padding-left:18px;list-style:disc">' + bullets.join('') + '</ul>';
      bullets = [];
    }
  };
  // Run-review item G (2026-07-24): the advisory sentence ("Consider ...", "Review ...")
  // is the assessment's conclusion and must close the card -- previously it rendered
  // wherever the scenario happened to place it, sandwiched between evidence bullets.
  // Conservative partition: only sentences STARTING with an advisory lead float (a
  // mid-sentence "review" or a NOTE referring to its neighbor is never torn out of
  // context); callout sentences (NOTE/SECURITY/CAUTION/IMPORTANT) pin after the floated
  // advice so the visual order stays bullets -> advice -> callout blocks.
  // Task C6 (2026-07-25, 51-card "may be a candidate" class from run 20260724_215811):
  // widened from the original Consider/Review pair to also recognize the report's own
  // fixed "may be a candidate" vocabulary. Still a closed set of literal action-leading
  // phrases, deliberately NOT a broad "contains" heuristic -- a sentence that merely
  // CONTAINS one of these words but does not START with one of these phrases stays put.
  // Deliberate exclusions: compound explanatory sentences that merely CONTAIN "may be a
  // candidate" mid-sentence (e.g. 095's Audio-Conferencing sentence -- starts "Audio
  // Conferencing lets participants...", already ends on its own advice) and 273's
  // conditional "If this represents the same person..."/"If the other account is
  // inactive..." -- both stay in place, unmatched by design.
  // Fix wave 1 (2026-07-25): 150-CloudPcUtilization.ps1's 0-hour branch emits "The Cloud
  // PC license may be a candidate for removal or reassignment." -- an inserted product
  // name kept it out of the Task C6 set even though it is the same suggested-action lead
  // as its sibling variants. Added as a seventh literal alternative (still closed-set).
  var isAdvisory = function(s){ return /^(Consider |Review |The license may be a candidate|The current license may|May be a candidate|Desktop app access may|The Cloud PC license may be a candidate)/.test(s); };
  var isCallout  = function(s){ return /\b(NOTE|SECURITY|CAUTION|IMPORTANT):/i.test(s); };
  var normals = sentences.filter(function(s){ return !isAdvisory(s) && !isCallout(s); });
  var advice  = sentences.filter(function(s){ return isAdvisory(s) && !isCallout(s); });
  var callouts = sentences.filter(isCallout);
  normals.concat(advice).forEach(function(s){
    bullets.push('<li style="margin-bottom:4px;line-height:1.5">' + escHtml(s) + '</li>');
  });
  flush();
  callouts.forEach(function(s){ out += styleNotes(escHtml(s)); });
  return out;
}
function formatRec(raw, tags, category) {
  if (!raw) return '<span style="color:var(--text-dim)">No assessment text available.</span>';
  const parts = raw.split(' | ').filter(p => p.trim());
  const tagArr = Array.isArray(tags) ? tags : (tags ? [tags] : []);
  if (parts.length === 0) return escHtml(raw);
  const gapLabel = TAG_DISPLAY_LABELS.CA_COMPLIANCE;
  const scopeCats = { 'Unlicensed CA Scope':1, 'Shared Mailbox Compliance':1 };
  const items = parts.map((p, i) => {
    const tag = (i < tagArr.length) ? tagArr[i] : null;
    // COPILOT_ACTIVE as a SECONDARY finding renders on the Copilot Adoption tab instead of the
    // assessment card (presentation decision 2026-07-28). The PRIMARY position (i === 0) still
    // renders: after the USERS filter, Copilot-Active-primary cards exist only for users listed
    // because of their secondary money, and dropping their lead segment would leave a category
    // chip with no matching body (the historical blank-pane class this skip was once reverted for).
    if (tag === 'COPILOT_ACTIVE' && i > 0 && parts.length > 1) return null;

    const cleaned = cleanBody(p.trim());
    const { body, amount } = extractAmount(cleaned);
    const bodyHtml = formatRecBody(body);
    const amountHtml = amount
      ? '<div style="margin-top:5px;display:inline-block;background:rgba(255,159,128,.15);color:#ff9f80;font-size:11px;font-weight:600;padding:2px 8px;border-radius:3px">' + escHtml(amount) + '</div>'
      : '';

    if (tag) {
      // Tag-based label rendering. Gap-map recs on Unlicensed CA Scope /
      // Shared Mailbox Compliance keep the primary name -- DisplayMap still
      // says Licensing Compliance Gap.
      const mapped = TAG_DISPLAY_LABELS[tag] || tag.replace(/_/g, ' ');
      const label = (scopeCats[category] && mapped === gapLabel) ? category : mapped;
      const ls = getTagLabelStyle(tag);
      return '<li style="margin-bottom:12px;padding:8px 10px;background:var(--navy-surface);border-radius:6px;border-left:3px solid ' + ls.border + '">'
        + '<span style="display:inline-block;background:' + ls.bg + ';color:' + ls.text + ';font-size:10px;font-weight:700;padding:2px 8px;border-radius:20px;margin-bottom:4px;letter-spacing:0.3px">' + escHtml(label) + '</span>'
        + '<br><span style="color:var(--text-secondary);line-height:1.6;font-size:12.5px">' + bodyHtml + '</span>'
        + amountHtml
        + '</li>';
    }

    // Fallback: no tag available, render as plain card
    return '<li style="margin-bottom:12px;padding:8px 10px;background:var(--navy-surface);border-radius:6px;border-left:3px solid #5b89b6">'
      + '<span style="color:var(--text-secondary);line-height:1.6;font-size:12.5px">' + bodyHtml + '</span>'
      + amountHtml
      + '</li>';
  }).filter(x => x);
  return '<ul style="list-style:none;padding:0;margin:0">' + items.join('') + '</ul>';
}

// ── Dashboard rendering ───────────────────────────────────────────────────────
function renderDashboard() {
  const grid = document.getElementById('dash-tiles');
  const tierSymbols = {1:'\u2702\uFE0F',2:'\u2696\uFE0F',3:'\u26A0\uFE0F'};
  grid.innerHTML = TILES.map((t,i) => {
    const hasData = t.users > 0 || t.savings > 0;
    const accent = '#5b89b6';
    const sym = tierSymbols[t.tier] || '';
    // Display rows PR 2: the residual tile of a tier holds the money of its review-only accounts once (dashed, so it never
    // reads as a finding tile, its count an overlapping subset); a compliance tile's money is other findings' money on
    // its accounts, and says so, so the card never implies the compliance finding generated it.
    const isResidual = t.kind === 'residual';
    const coFired = t.kind === 'category' && Number(t.complianceSavings) > 0;
    const note = isResidual
      ? '<div class="dt-note">An overlapping subset: each account is also counted on its own tile</div>'
      : (coFired ? '<div class="dt-note">Savings from other findings on these accounts</div>' : '');
    return `<div class="dash-tile${hasData ? '' : ' dt-zero'}${isResidual ? ' dt-residual' : ''}" style="border-top-color:${accent}" onclick="clickTile(${i})">
      <span class="dt-tier-dot" style="background:transparent;font-size:12px">${sym}</span>
      <div class="dt-label">${escHtml(t.base || t.label)}</div>
      <div class="dt-desc">${escHtml(t.desc)}</div>
      <div class="dt-count" style="color:${hasData ? '#3ddad7' : 'var(--text-dim)'}">${t.users}</div>
      <div class="dt-savings" style="color:${hasData ? '#3ddad7' : 'var(--text-dim)'}">${t.savings > 0
        ? fmtEur(t.savings)+'/yr'
        : (t.countOnly
            ? '<span title="Review -- this category books no savings of its own; any savings these accounts carry come from their other findings and are on the &#39;Savings from other findings on review-only accounts&#39; tile of their tier">\u2014</span>'
            : '\u2014')}</div>${note}
      <div class="dt-bar" style="background:${accent}"></div>
    </div>`;
  }).join('');

  const breakdown = document.getElementById('dash-breakdown');
  const tilesWithSavings = TILES.filter(t => t.savings > 0).sort((a,b) => b.savings - a.savings);
  if (!tilesWithSavings.length) { breakdown.innerHTML = '<p class="text-muted">No potential savings data available.</p>'; return; }
  const maxSav = tilesWithSavings[0].savings;
  // Display rows PR 2: no advisory money bucket exists any more (Copilot At Risk is a count-only review whose accounts'
  // money is its tier's residual tile), so every bar here is booked money: category tiles, residual tiles, tenant tiles.
  const bars = tilesWithSavings.map(t => {
    const pct = (t.savings / maxSav * 100).toFixed(1);
    const idx = TILES.indexOf(t);
    return `<div class="bd-row" onclick="clickTile(${idx})" style="cursor:pointer">
      <div class="bd-label">${escHtml(t.base || t.label)}</div>
      <div class="bd-track"><div class="bd-fill" style="width:${pct}%;background:#5b89b6"></div></div>
      <div class="bd-amt">${fmtEur(t.savings)}</div>
    </div>`;
  }).join('');
  breakdown.innerHTML = bars;
}

// ── Tile click → modal ──────────────────────────────────────────────────────
let tileModalUsers = [];
let activeTileIdx = -1;

function clickTile(idx) {
  const t = TILES[idx];
  if (!t.users && !t.savings) return;
  if (t.kind === 'residual') { showResidualModal(idx); return; }
  // Only the two tenant-level tiles (the pool and Teams Rooms Pro to Basic) have neither a category key nor
  // tags; tag-driven tiles have key=''. Neither has per-user rows to drill into: the pool opens its own
  // modal, the Rooms tile opens nothing (the pool modal would list the wrong thing under it).
  if (!t.key && !(t.tags && t.tags.length)) { activeTileIdx = -1; if (t.label === 'Unassigned Licenses') showPoolModal(); return; }
  showTileModal(idx);
}

function clearBackState() {
  const mb = document.getElementById('modal-box');
  mb.style.cursor = ''; delete mb.dataset.backTile; delete mb.dataset.backSku; delete mb.dataset.backSkuSeg;
}

function showTileModal(idx) {
  // A residual tile has neither a category key nor tags, so the matching below would list nobody: every caller --
  // clickTile and the modal-box back navigation from an account opened in its list -- gets its own renderer.
  if (TILES[idx] && TILES[idx].kind === 'residual') { showResidualModal(idx); return; }
  activeTileIdx = idx;
  clearBackState();
  const t = TILES[idx];
  const tileRx   = t.key ? new RegExp(t.key, 'i') : null;
  const tileTags = (t.tags && t.tags.length) ? t.tags : null;
  const licFilter = t.licFilter || '';
  const licFilterTags = (t.licFilterTags && t.licFilterTags.length) ? t.licFilterTags : null;
  // Tag-union only (mirrors PS $licenseFilter). Primary category already separates
  // Unlicensed CA Scope from Compliance Gap; filtering primaries would hide
  // unlicensed MDO rows that still belong on Licensing Compliance. licFilterTags
  // limits the filter to CA-family tags so unlicensed PIM/MDO secondaries remain.
  const licOk = u => {
    if (!licFilter) return true;
    if (licFilter === 'licensed') return !u.Unlicensed;
    if (licFilter === 'unlicensed') return !!u.Unlicensed;
    return true;
  };
  const tagLicOk = (u, tag) => {
    if (!licFilter) return true;
    if (licFilterTags && licFilterTags.indexOf(tag) < 0) return true;
    return licOk(u);
  };
  // Display rows PR 2: a category tile is ONE TIER of its category. Its primaries are the accounts of its category at
  // its tier (u.Tier, the account's own tier, embedded by the PS side); a zero-money account without a valid tier sits on
  // the home split, as the PS-side tile counts it. An older embed without Tier keeps the category-only match.
  const catMatch = u => !!(tileRx && tileRx.test(u.Category));
  const tierOk = u => {
    if (typeof u.Tier !== 'string') return true;
    if (u.Tier === '1' || u.Tier === '2' || u.Tier === '3') return u.Tier === String(t.tier);
    return t.home !== false;
  };
  const isPrimaryMatch = u => catMatch(u) && tierOk(u);
  // Carriers (the tag leg) are the home split's alone, and an account of this category at another tier is never a
  // carrier here: it is that tier's tile's primary.
  const carriesTags = !!tileTags && t.home !== false;
  // Category match (primary members) OR structured-tag match (carriers whose primary
  // went to another tile) -- mirrors the PS-side tile counting, replaces the retired
  // RecKey prose matching (dead since the advisory-tone rewrite).
  const matched = USERS.filter(u => {
    if (catMatch(u)) return tierOk(u);
    if (!carriesTags) return false;
    const uTags = Array.isArray(u.RawTags) ? u.RawTags : (u.RawTags ? [u.RawTags] : []);
    return uTags.some(x => {
      const tag = String(x).trim();
      return tileTags.indexOf(tag) >= 0 && tagLicOk(u, tag);
    });
  }).sort((a,b) => b.Savings - a.Savings);
  tileModalUsers = matched;
  // Savings: only sum from primary-category members (mirrors the PS-side tile card,
  // which books each user's savings under exactly one tile -- see the $tileAmount
  // comment in the tile-building loop above). A tag-only carrier's savings are already
  // counted under their OWN primary category's tile; summing every matched row here
  // silently double-booked the same euros across tiles (DR-006).
  const primaryMatched = matched.filter(isPrimaryMatch);
  // Route gate: mirrors the PS-side tile exactly (its savingsExact + complianceSavings over
  // the split's primaries) -- a primary whose PRIMARY tag routes 'info' in TAG_ROUTE_MAP books
  // no money of its own (its money is the residual tile's), so this modal total can never
  // contradict the card it was opened from (the Stale Sign-In total-vs-dash class). Since the
  // display rows PR 2 a 'compliance' primary books on its category tile, as the executive
  // summary books it, and no review has a monetary carve-out (COPILOT_WATCHLIST included).
  // Fix wave 2 FIX 1: TAG_ROUTE_MAP lookups here must be case-insensitive to match the
  // PS-side gate's $_tagRouteMap.ContainsKey($firstTag) (a plain PowerShell hashtable's ContainsKey/-eq are
  // case-insensitive by default) -- TAG_ROUTE_MAP is a plain JS object, so bracket lookup
  // and === are case-SENSITIVE, and a tag emitted in any casing other than the map's key
  // would gate on the card but not in this modal, reopening the card-vs-modal
  // contradiction fix wave 1 closed. Unreachable on today's SCREAMING_SNAKE tag data (this
  // is a standalone script that reads arbitrary CSVs). firstTag is normalized to upper
  // case up front, so every route lookup below is case-insensitive.
  const TAG_ROUTE_MAP_UC = {};
  Object.keys(TAG_ROUTE_MAP).forEach(k => { TAG_ROUTE_MAP_UC[k.toUpperCase()] = TAG_ROUTE_MAP[k]; });
  // cubic PR #114 P1: mirrors TagDisplay's Get-LoaPrimaryTag, which the PS-side tile gate
  // calls -- RawTags[0] is only a PROXY for the primary tag, and a tag emitted at a rec
  // deferred highest-priority group (TAG_NEVER_PRIMARY_WITH_PEERS, currently ONBOARDING_WATCH
  // and ARCHIVE_STORAGE at 9999) leads the list while a later, lower-Priority finding owns the
  // row's real primary category. Skipping it here keeps this modal total equal to the card it
  // was opened from; the fallback returns the first tag when EVERY tag is in the group (a lone
  // Onboarding Watch or Archive Storage row genuinely owns its category). Uppercased for the same
  // case-insensitivity
  // reason as TAG_ROUTE_MAP_UC above.
  const NEVER_PRIMARY_UC = (Array.isArray(TAG_NEVER_PRIMARY_WITH_PEERS) ? TAG_NEVER_PRIMARY_WITH_PEERS : [])
    .map(t => String(t).toUpperCase());
  // Display rows PR 2: a modern embed carries u.Primary, the primary tag the PS side resolved against the account's own
  // category (Get-LoaPrimaryTag -Category) -- read it; the tag-order proxy above serves an older embed only.
  const routeOf = u => {
    let firstTag;
    if (typeof u.Primary === 'string') {
      firstTag = u.Primary.trim().toUpperCase();
    } else {
      const uTags = Array.isArray(u.RawTags) ? u.RawTags : (u.RawTags ? [u.RawTags] : []);
      const norm = uTags.map(t => String(t).trim().toUpperCase()).filter(t => t);
      firstTag = norm.find(t => NEVER_PRIMARY_UC.indexOf(t) === -1) || (norm.length ? norm[0] : '');
    }
    const route = (firstTag && TAG_ROUTE_MAP_UC[firstTag]) ? TAG_ROUTE_MAP_UC[firstTag] : 'savings';
    return { firstTag, route };
  };
  // The money the tile books, in integer cents: its savings- and compliance-route primaries (a compliance card's row
  // carries other findings' money on its category row, as the executive summary books it). An info-route primary's
  // money is its tier's residual tile's -- counted there once, not here. No monetary exception for any review.
  let tileCents = 0;
  primaryMatched.forEach(u => {
    if (routeOf(u).route !== 'info') tileCents += Math.round((Number(u.Savings) || 0) * 100);
  });
  const totalSav = tileCents / 100;
  const totalComp = matched.reduce((s,u) => s + (u.CompCost||0), 0);
  // A listed user's savings can be missing from the total above for two different
  // reasons -- a tag-only carrier's money is booked under their OWN primary tile (dash
  // cell below), or an info-route primary's money belongs to a different, co-fired
  // finding on the same account and is booked on its tier's residual tile (real cell value,
  // just excluded from this sum). The footer below deliberately makes no claim about WHERE
  // the money lives -- only that it is not counted in the total shown here. On a countOnly
  // tile the top-of-table note already carries this fact, so the footer is gated off there
  // (`&& !t.countOnly`) rather than saying the same thing twice in one modal.
  const hasUnattributedSavings = matched.some(u => {
    if (!isPrimaryMatch(u)) return u.Savings > 0;
    return routeOf(u).route === 'info' && u.Savings > 0;
  });
  // Count-only tiles (the $tileData countOnly computation in the PS tile-building loop --
  // every primary of the split is an info-route review, so the tile books none of its own) show a dash
  // on the card while the rows below carry real euro figures earned by each user's OTHER
  // findings. The footer's disclosure below the table makes the same point, but only after
  // every row, so on a long list the reader meets the numbers before the explanation. This
  // says it up front, and the footer is suppressed for these tiles so the fact renders once.
  // The destination matches the tile-card dash tooltip: since the display rows PR 2 an
  // info-route primary's money is booked once, on its tier's residual tile, so the note
  // names that tile. Scoped to countOnly: on a savings-route tile the column IS the tile's own money.
  const countOnlyNote = t.countOnly
    ? `<div style="margin:4px 0 12px;padding:8px 10px;background:rgba(106,106,142,.10);border-left:3px solid var(--text-dim);font-size:12px;color:var(--text-secondary)">This category is a review and books no savings of its own -- the amounts in the Savings/yr column come from each account's other findings and are counted once, on the 'Savings from other findings on review-only accounts' tile of the account's tier.</div>`
    : '';
  // A compliance tile's total is other findings' money on its accounts (the approved caption, display rows PR 2).
  const coFiredNote = (Number(t.complianceSavings) > 0)
    ? `<div style="margin-top:2px;text-align:right;font-size:12px;color:var(--text-dim)">Savings from other findings on these accounts</div>`
    : '';
  const tableRows = matched.map((u, i) => {
    const savCell = isPrimaryMatch(u)
      ? fmtEur(u.Savings)
      : `<span data-tip="Savings attributed under this user's primary category tile">\u2014</span>`;
    return `<tr style="border-bottom:1px solid var(--overlay-row);cursor:pointer" onclick="showTileUserDetail(${i})" data-tip="Click for full assessment">
      <td style="padding:10px 12px"><div style="font-weight:500">${escHtml(u.Name||u.UPN)}${admBadge(u.AdminPriv)}${routeBadge(u.RawTags, u.Savings)}</div><div style="font-size:11px;color:var(--text-dim)">${escHtml(u.UPN||'')}</div></td>
      <td style="padding:10px 12px">${escHtml(u.Dept||'')}</td>
      <td style="padding:10px 12px">${renderCatBadge(u.Category)}${renderTags(u.Tags)}</td>
      <td style="padding:10px 12px;text-align:right">${fmtEur(u.Cost)}</td>
      <td style="padding:10px 12px;text-align:right;font-weight:600;color:var(--p-teal)">${savCell}</td>
      <td style="padding:10px 12px;text-align:right;color:var(--p-peach);font-weight:600">${u.CompCost > 0 ? fmtEur(u.CompCost) : ''}</td>
    </tr>`;
  }).join('');
  document.getElementById('modal-content').innerHTML = `
    <h2 style="font-size:17px;color:var(--p-teal);margin-bottom:16px">${escHtml(t.base || t.label)}</h2>
    ${countOnlyNote}
    <table class="lsort" style="width:100%;border-collapse:collapse;font-size:13px">
      <thead>
        <tr style="background:var(--navy-surface);border-bottom:1px solid var(--navy-border)">
          <th style="text-align:left;padding:10px 12px;font-weight:600;color:var(--text-secondary)">User</th>
          <th style="text-align:left;padding:10px 12px;font-weight:600;color:var(--text-secondary)">Department</th>
          <th style="text-align:left;padding:10px 12px;font-weight:600;color:var(--text-secondary)">Category</th>
          <th style="text-align:right;padding:10px 12px;font-weight:600;color:var(--text-secondary)">Annual Cost</th>
          <th style="text-align:right;padding:10px 12px;font-weight:600;color:var(--text-secondary)">Savings/yr</th>
          <th style="text-align:right;padding:10px 12px;font-weight:600;color:var(--p-peach)">Cost/yr</th>
        </tr>
      </thead>
      <tbody>${tableRows || '<tr><td colspan="6" style="padding:16px;text-align:center;color:var(--text-dim)">No matching users found</td></tr>'}</tbody>
    </table>
    ${totalSav > 0 ? `<div style="margin-top:12px;text-align:right;font-size:13px;font-weight:700;color:var(--p-teal)">Total potential savings: ${fmtEur(totalSav)}/yr</div>${coFiredNote}` : ''}
    ${hasUnattributedSavings && !t.countOnly ? `<div style="margin-top:12px;text-align:right;font-size:12px;color:var(--text-dim)">Some users listed above have savings not counted in the total shown here -- see each user's full assessment for the figure.</div>` : ''}
    ${totalComp > 0 ? `<div style="margin-top:4px;text-align:right;font-size:13px;font-weight:700;color:var(--p-peach)">Total potential compliance cost: ${fmtEur(totalComp)}/yr</div>` : ''}
    <div style="margin-top:8px;font-size:11px;color:var(--text-dim)">Click any row to view the full assessment.</div>`;
  document.getElementById('modal-overlay').classList.add('open');
}

// Display rows PR 2: the residual tile of a tier lists the accounts whose money it holds -- the money-bearing accounts of
// that tier whose primary finding is a review (route info, read from u.Primary) -- and totals that money exactly, in
// integer cents. Their review tiles count them too, so the count is an overlapping subset, never a population to add.
function showResidualModal(idx) {
  activeTileIdx = idx;
  clearBackState();
  const t = TILES[idx];
  const routeUc = {};
  Object.keys(TAG_ROUTE_MAP).forEach(k => { routeUc[k.toUpperCase()] = TAG_ROUTE_MAP[k]; });
  const listed = USERS.filter(u => String(u.Tier) === String(t.tier)
      && (Number(u.Savings) || 0) !== 0
      && typeof u.Primary === 'string'
      && routeUc[u.Primary.trim().toUpperCase()] === 'info')
    .sort((a,b) => b.Savings - a.Savings);
  tileModalUsers = listed;
  const cents = listed.reduce((s,u) => s + Math.round((Number(u.Savings) || 0) * 100), 0);
  const tableRows = listed.map((u, i) => `<tr style="border-bottom:1px solid var(--overlay-row);cursor:pointer" onclick="showTileUserDetail(${i})" data-tip="Click for full assessment">
      <td style="padding:10px 12px"><div style="font-weight:500">${escHtml(u.Name||u.UPN)}${admBadge(u.AdminPriv)}${routeBadge(u.RawTags, u.Savings)}</div><div style="font-size:11px;color:var(--text-dim)">${escHtml(u.UPN||'')}</div></td>
      <td style="padding:10px 12px">${escHtml(u.Dept||'')}</td>
      <td style="padding:10px 12px">${renderCatBadge(u.Category)}${renderTags(u.Tags)}</td>
      <td style="padding:10px 12px;text-align:right;font-weight:600;color:var(--p-teal)">${fmtEur(u.Savings)}</td>
    </tr>`).join('');
  document.getElementById('modal-content').innerHTML = `
    <h2 style="font-size:17px;color:var(--p-teal);margin-bottom:16px">${escHtml(t.base || t.label)}</h2>
    <div style="margin:4px 0 12px;padding:8px 10px;background:rgba(106,106,142,.10);border-left:3px solid var(--text-dim);font-size:12px;color:var(--text-secondary)">These accounts' main finding is a review that books no savings of its own. The amounts are savings from their other findings, counted here once so the category tiles and this tile add up to the tier's total. Each account is also counted on its own review tile: an overlapping subset, never a number to add to the other tiles' counts.</div>
    <table class="lsort" style="width:100%;border-collapse:collapse;font-size:13px">
      <thead>
        <tr style="background:var(--navy-surface);border-bottom:1px solid var(--navy-border)">
          <th style="text-align:left;padding:10px 12px;font-weight:600;color:var(--text-secondary)">User</th>
          <th style="text-align:left;padding:10px 12px;font-weight:600;color:var(--text-secondary)">Department</th>
          <th style="text-align:left;padding:10px 12px;font-weight:600;color:var(--text-secondary)">Category</th>
          <th style="text-align:right;padding:10px 12px;font-weight:600;color:var(--text-secondary)">Savings/yr</th>
        </tr>
      </thead>
      <tbody>${tableRows || '<tr><td colspan="4" style="padding:16px;text-align:center;color:var(--text-dim)">No matching users found</td></tr>'}</tbody>
    </table>
    ${cents !== 0 ? `<div style="margin-top:12px;text-align:right;font-size:13px;font-weight:700;color:var(--p-teal)">Total savings from other findings: ${fmtEur(cents / 100)}/yr</div>` : ''}
    <div style="margin-top:8px;font-size:11px;color:var(--text-dim)">Click any row to view the full assessment.</div>`;
  document.getElementById('modal-overlay').classList.add('open');
}

function showTileUserDetail(idx) {
  const u = tileModalUsers[idx];
  if (!u) return;
  showUserDetail(u);
}

// The seat count of a pool row: "3 paid of 8" when only part of the licence's unassigned seats is shown to be paid.
function poolSeats(s) {
  return s.inAll ? s.unassigned.toLocaleString() + ' paid of ' + s.inAll.toLocaleString() : s.unassigned.toLocaleString();
}

function showPoolModal() {
  clearBackState();
  const rows = POOL_SKUS.filter(s => s.waste > 0);
  const total = rows.reduce((s,r) => s + r.waste, 0);
  const tableRows = rows.map(s =>
    `<tr style="border-bottom:1px solid var(--overlay-row)">
      <td style="padding:10px 12px;font-weight:500">${escHtml(s.sku)}</td>
      <td data-sort="${s.unassigned}" style="padding:10px 12px;text-align:right;color:var(--text-secondary)">${poolSeats(s)}</td>
      <td style="padding:10px 12px;text-align:right;font-weight:600;color:#ef6ea7">${fmtEur(s.waste)}/yr</td>
    </tr>`
  ).join('');
  document.getElementById('modal-content').innerHTML = `
    <h2 style="font-size:17px;color:var(--text-secondary);margin-bottom:4px">Unassigned Licenses</h2>
    <div style="font-size:12px;color:var(--text-dim);margin-bottom:16px">Paid licenses in the tenant pool with unassigned seats generating waste. Tenant subscriptions (storage, capacity, plans bought for the whole tenant) have no assignable seats and are never listed here; they are counted in Total Annual M365 Spend.</div>
    <table class="lsort" style="width:100%;border-collapse:collapse;font-size:13px">
      <thead>
        <tr style="background:var(--navy-surface);border-bottom:1px solid var(--navy-border)">
          <th style="text-align:left;padding:10px 12px;font-weight:600;color:var(--text-secondary)">License SKU</th>
          <th style="text-align:right;padding:10px 12px;font-weight:600;color:var(--text-secondary)">Unassigned Seats</th>
          <th style="text-align:right;padding:10px 12px;font-weight:600;color:var(--text-secondary)">Annual Waste</th>
        </tr>
      </thead>
      <tbody>${tableRows || '<tr><td colspan="3" style="padding:16px;text-align:center;color:var(--text-dim)">No unassigned license waste found</td></tr>'}</tbody>
    </table>
    ${rows.length > 1 ? `<div style="margin-top:12px;text-align:right;font-size:13px;font-weight:700;color:#ef6ea7">Total: ${fmtEur(total)}/yr</div>` : ''}`;
  document.getElementById('modal-overlay').classList.add('open');
}

// ── TAB 1: User table ─────────────────────────────────────────────────────────
let sortCol = 'Savings', sortAsc = false;
let filteredData = [];
let capFilteredData = [];
let capSortCol = 'sav', capSortAsc = false;

(function() {
  const sel = document.getElementById('cat-filter');
  ALL_CATS.forEach(c => {
    const o = document.createElement('option');
    o.value = c;
    o.textContent = c;
    sel.appendChild(o);
  });
  // Populate department filter
  const dSel = document.getElementById('dept-filter');
  if (dSel) {
    DEPTS.forEach(d => {
      const o = document.createElement('option');
      o.value = d;
      o.textContent = d;
      dSel.appendChild(o);
    });
  }
  // Render subscription alerts + complete license inventory (same tab)
  renderSubAlerts();
  renderSkuInventory();
  // Render Copilot adoption hero (Zone 1)
  renderCopilotHero();
  // Render Copilot adoption trend chart (Zone 2)
  renderCopilotTrendChart();
  // Render Copilot App Penetration & Daily Depth matrix (Zone 3)
  renderCopilotMatrix();
})();

function sortTable(col) {
  if (sortCol === col) sortAsc = !sortAsc; else { sortCol = col; sortAsc = (col !== 'Savings' && col !== 'Cost'); }
  document.querySelectorAll('th[data-col]').forEach(th => {
    th.classList.toggle('sorted', th.dataset.col === col);
    // The caret glyph is a literal in the markup, so ascending flips it via CSS rather
    // than swapping the character -- the header showed the same arrow both ways before.
    th.classList.toggle('sort-asc', th.dataset.col === col && sortAsc);
  });
  renderUserTable();
}

function renderUserTable() {
  const q    = document.getElementById('user-filter').value.toLowerCase();
  const cat  = document.getElementById('cat-filter').value;
  const dept = document.getElementById('dept-filter') ? document.getElementById('dept-filter').value : '';
  const savOnly = document.getElementById('flt-savings-only') ? document.getElementById('flt-savings-only').checked : false;
  const isFiltered = q || cat || dept || savOnly;
  let data = USERS.filter(u => {
    // Every user in the actionable-findings population is shown -- zero-impact rows included
    if (q && !(u.Name||'').toLowerCase().includes(q) && !(u.UPN||'').toLowerCase().includes(q) && !(u.Dept||'').toLowerCase().includes(q)) return false;
    if (cat && u.Category !== cat) return false;
    if (dept && (u.Dept||'') !== dept) return false;
    // The row's OWN attributed money figure -- already the sum of every fired finding for
    // this user (Tier-1 supersede/cap-at-AnnualCost applied), the same value rendered in the
    // Savings/yr cell and used for row-color scaling and the default sort. Deliberately NOT a
    // Category-name check: a row's primary Category can be a zero-savings finding (e.g. a
    // Stale Sign-In review) while its Savings figure is honestly zero too, or -- on a
    // different user -- a co-fired tag can carry real money under a different-looking
    // Category; the numeric field is the only reliable "does this row carry money" signal.
    if (savOnly && !(u.Savings > 0)) return false;
    return true;
  });
  data.sort((a,b) => {
    let va = a[sortCol] != null ? a[sortCol] : '', vb = b[sortCol] != null ? b[sortCol] : '';
    if (typeof va === 'number') return sortAsc ? va-vb : vb-va;
    va = String(va).toLowerCase(); vb = String(vb).toLowerCase();
    return sortAsc ? va.localeCompare(vb) : vb.localeCompare(va);
  });
  filteredData = data;
  document.getElementById('user-count').textContent = data.length;
  const maxSav = data.length ? Math.max(...data.map(u => u.Savings||0), 1) : 1;
  document.getElementById('user-tbody').innerHTML = data.map((u,i) => {
    const bg = savingsColor(u.Savings, maxSav);
    const tc = savingsTextColor(u.Savings, maxSav);
    return `<tr class="clickable-row" onclick="showUserModal(${i})">
      <td><div style="font-weight:500">${escHtml(u.Name||u.UPN)}${admBadge(u.AdminPriv)}${routeBadge(u.RawTags, u.Savings)}</div><div style="font-size:11px;color:var(--text-dim)">${escHtml(u.UPN||'')}</div></td>
      <td>${escHtml(u.Dept||'')}</td>
      <td><span class="savings-cell" style="background:${bg};color:${tc}">${fmtEur(u.Savings)}</span></td>
      <td>${u.CompCost > 0 ? `<span class="compcost-cell">${fmtEur(u.CompCost)}</span>` : ''}</td>
      <td style="font-size:11px;color:var(--text-secondary);max-width:220px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap" data-tip="${escHtml(u.Licenses||'')}">${escHtml((u.Licenses||'').replace(/;/g,', '))}</td>
      <td>${renderCatBadge(u.Category)}${renderTags(u.Tags)}</td>
    </tr>`;
  }).join('') || '<tr><td colspan="6" style="text-align:center;padding:20px;color:var(--text-dim)">No matching users</td></tr>';
}

// ── Modal ─────────────────────────────────────────────────────────────────────
function showUserModal(idx) {
  const u = filteredData[idx];
  if (!u) return;
  activeTileIdx = -1;
  showUserDetail(u);
}

// Power BI activity evidence (CSV cols 100-103). Customer prose for the collector's own
// role vocabulary; an unrecognised value falls through verbatim (and is escaped at the
// splice site) rather than being renamed into a verdict nobody measured.
function pbiRoleLabel(role) {
  if (role === 'None')    return 'no activity recorded';
  if (role === 'Viewer')  return 'view-only';
  if (role === 'Author')  return 'author';
  if (role === 'Unknown') return 'activity recorded (role not classified)';
  return role;
}

// Returns '' unless this row is MEASURED. PbiRole is '' when the CSV predates the columns
// and 'Unmeasured' when the Power BI activity log was never collected (the Fabric admin
// setting off, -SkipPbiActivity, a token/rate-limit failure); neither is the measured
// 'None' this section states as a finding, so both hide the whole section. The date is
// SLICED out of the ISO string the CSV already carries -- no day arithmetic here, so the
// page never re-derives an age from the reader's own clock.
function pbiActivitySection(u) {
  const role = (u && u.PbiRole != null) ? String(u.PbiRole) : '';
  if (!role || role === 'Unmeasured') return '';
  const ev      = (u && u.PbiEvents != null) ? String(u.PbiEvents) : '';
  // Spec D item D3. A MEASURED ABSENCE ON AN ACCOUNT THAT HOLDS NO POWER BI ENTITLEMENT IS
  // NOT EVIDENCE FOR ANYTHING -- it is what every non-holder in the tenant looks like, and
  // printing "Role: no activity recorded / Events recorded: 0" under a Business Premium
  // shared mailbox is noise beside the assessment it sits next to. The block exists as
  // evidence for the Power BI scenarios, all of which are about Pro/PPU holders.
  //
  // ONLY the conjunction hides: a determined 'No' AND a measured zero. 'Unknown' (an
  // uncatalogued SKU the catalogue cannot answer for) and '' (a CSV predating column 104)
  // KEEP the block -- never hide on something unmeasured, the same rule the 'Unmeasured'
  // return above enforces on the activity axis. Any recorded event keeps it too, which is
  // what leaves 177's unlicensed-consumer population visible.
  const ent = (u && u.PbiEntitlement != null) ? String(u.PbiEntitlement) : '';
  if (role === 'None' && ev === '0' && ent === 'No') return '';
  const iso     = (u && u.PbiLast != null) ? String(u.PbiLast) : '';
  const clients = (u && u.PbiClients != null) ? String(u.PbiClients) : '';
  const dm = /^(\d{4}-\d{2}-\d{2})/.exec(iso);
  let items = `<li>Role: ${escHtml(pbiRoleLabel(role))}</li>`;
  if (ev !== '')  items += `<li>Events recorded: ${escHtml(ev)}</li>`;
  if (dm)         items += `<li>Last activity: ${escHtml(dm[1])}</li>`;
  if (clients)    items += `<li>Clients: ${escHtml(clients)}</li>`;
  return `<hr class="modal-divider">
    <div class="modal-field">
      <div class="mf-label">Power BI activity</div>
      <div class="mf-value" style="margin-top:4px"><ul style="padding-left:16px;margin:0">${items}</ul></div>
    </div>`;
}

// Register item 59 (owner, 2027-01-02): each finding of an account states its own saving, so the findings of ONE account can add up to
// more than the account's figure. Said only where that can happen: two or more findings that BOOKED a saving (u.SavingFindings, the
// count of the row's 'Savings Breakdown' pairs; decision 102) and a saving on the account. A finding without an amount does not count.
// The remediation plan's popup shows no account total and does not say it (decision 107).
function accountOverlapNote(findingCount, savings) {
  if (!(Number(findingCount) >= 2) || !(Number(savings) > 0)) return '';
  return '<p class="text-muted" style="margin-top:8px;font-size:12px">Savings of these findings can overlap. The account total counts each license once.</p>';
}

function formatAccountAssessment(u) {
  const legacy = () => formatRec(formatAssessmentAmounts(u.Rec || ''), u.RawTags, u.Category);
  if (typeof u.AssessmentSummary !== 'string' || typeof u.AssessmentDetails !== 'string'
      || new URLSearchParams(window.location?.search).get('demo') === '1') return legacy();
  const tags = Array.isArray(u.RawTags) ? u.RawTags : (u.RawTags ? [u.RawTags] : []);
  const parts = u.AssessmentDetails.split(' | ');
  if (parts.length !== tags.length || parts.some(p => !p.trim())) return legacy();

  const cards = formatRec(formatAssessmentAmounts(u.AssessmentDetails), tags, u.Category);
  const summary = u.AssessmentSummary.trim();
  if (!summary || summary.includes(' | ') || (parts.length === 1 && summary === parts[0].trim())) return cards;
  // Keep the warning in reading order. Only detail cards go through the callout formatter.
  return formatSupportingFindings(summary, tags, cards);
}

function showUserDetail(u) {
  const pbiHtml = pbiActivitySection(u);
  const licenses = (u.Licenses||'').split(';').map(l => l.trim()).filter(l => l);
  const licHtml = licenses.length
    ? '<ul style="padding-left:16px;margin:0">' + licenses.map(l => `<li>${escHtml(l)}</li>`).join('') + '</ul>'
    : '<span class="text-muted">-</span>';
  const mc = document.getElementById('modal-content');
  const mb = document.getElementById('modal-box');
  mc.innerHTML = `
    <h2 style="font-size:17px;color:var(--p-teal);margin-bottom:4px">${escHtml(u.Name||u.UPN)}${admBadge(u.AdminPriv)}${routeBadge(u.RawTags, u.Savings)}</h2>
    <div style="font-size:12px;color:var(--text-dim);margin-bottom:16px">${escHtml(u.UPN||'')}</div>
    <div style="display:grid;grid-template-columns:1fr 1fr;gap:10px;margin-bottom:16px">
      <div class="modal-field">
        <div class="mf-label">Department</div>
        <div class="mf-value">${escHtml(u.Dept||'-')}</div>
      </div>
      <div class="modal-field">
        <div class="mf-label">Category</div>
        <div class="mf-value">${renderCatBadge(u.Category)}${renderTags(u.Tags, 99)}</div>
      </div>
      ${u.Conf ? `<div class="modal-field">
        <div class="mf-label">Primary finding confidence</div>
        <div class="mf-value">${confChip(u.Conf)}</div>
      </div><div class="modal-field"></div>` : ''}
      <div class="modal-field">
        <div class="mf-label">Annual License Cost</div>
        <div class="mf-value" style="font-weight:600">${fmtEur(u.Cost)}</div>
      </div>
      <div class="modal-field">
        <div class="mf-label">Est. Potential Savings/yr</div>
        <div class="mf-value" style="font-weight:700;color:var(--p-teal)">${fmtEur(u.Savings)}</div>
      </div>
      ${u.CompCost > 0 ? `<div class="modal-field"></div><div class="modal-field">
        <div class="mf-label">Est. Potential Compliance Cost/yr</div>
        <div class="mf-value" style="font-weight:700;color:var(--p-peach)">${fmtEur(u.CompCost)}</div>
      </div>` : ''}
    </div>
    <hr class="modal-divider">
    <div class="modal-field">
      <div class="mf-label">Assigned Licenses</div>
      <div class="mf-value" style="margin-top:4px">${licHtml}</div>
    </div>
    ${pbiHtml}
    <hr class="modal-divider">
    ${formatAssessmentField(formatAccountAssessment(u))}${accountOverlapNote(u.SavingFindings, u.Savings)}`;
  if (activeTileIdx >= 0) {
    setTimeout(function() { mb.style.cursor = 'pointer'; mb.dataset.backTile = activeTileIdx; }, 0);
  } else if (mb.dataset.backSku !== undefined) {
    const skuBack = mb.dataset.backSku;
    const segBack = mb.dataset.backSkuSeg;
    setTimeout(function() { mb.style.cursor = 'pointer'; mb.dataset.backSku = skuBack; if (segBack !== undefined) mb.dataset.backSkuSeg = segBack; }, 0);
  } else {
    mb.style.cursor = '';
    delete mb.dataset.backTile;
    delete mb.dataset.backSku;
    delete mb.dataset.backSkuSeg;
  }
  document.getElementById('modal-overlay').classList.add('open');
}

function closeModal() {
  clearBackState();
  document.getElementById('modal-overlay').classList.remove('open');
}

document.addEventListener('keydown', function(e) { if (e.key === 'Escape') closeModal(); });
document.getElementById('modal-box').addEventListener('click', function(e) {
  if (e.target.closest('tr') || e.target.closest('a') || e.target.closest('details')) return;
  const bt = this.dataset.backTile;
  if (bt != null) { var ti = parseInt(bt, 10); if (!isNaN(ti)) { e.stopPropagation(); showTileModal(ti); return; } }
  const bs = this.dataset.backSku;
  const bsg = this.dataset.backSkuSeg;
  if (bs != null) { var si = parseInt(bs, 10); if (!isNaN(si)) { e.stopPropagation(); if (bsg !== undefined) { showSkuCatModal(si, parseInt(bsg, 10)); } else { showSkuModal(si); } } }
});

// ── TAB 2: SKU chart ──────────────────────────────────────────────────────────
const CAT_COLORS = {
  // Longer/more-specific keys MUST come before shorter ones
  // because catColor() uses .includes() which is a substring match.
  // Palette: teal #3ddad7, gold #ffd166, peach #ff9f80, pink #ef6ea7,
  //          navy #5b89b6, muted var(--text-dim), plus tinted variants per category.
  'dormant admin':        '#ef6ea7',       // pink
  'dormant cloud':        '#d94070',       // deep pink
  'stale sign-in':        '#ff9f80',       // peach
  'dormant':              '#ef6ea7',       // pink
  'disabled':             '#ff8a65',       // warm peach
  'no activity':          '#ffb380',       // light peach
  // BF-142: 050's BACKGROUND_SYNC recs used to arrive here as 'No Activity' and pick up the
  // light peach below. They now carry their own category, which matched no key at all and
  // fell through to the muted default -- the same rows, suddenly greyed out. Same colour as
  // its zero-usage sibling on purpose: the split changed which tile owns the euros, not
  // which family of finding this is. Substring-safe (it collides with no other key).
  'background sync':      '#ffb380',       // light peach
  'zero':                 '#ffb380',       // light peach
  'never signed':         '#f0a070',       // amber peach
  'inactive hold':        '#ff8a65',       // warm peach
  'inactive add-on review': '#5b89b6',     // soft blue
  'inactive add-on':      '#ffd166',       // gold
  'inactive mailbox':     '#ffd166',       // gold
  'inactive teams entitlement': '#2ec4b6', // deep teal
  'inactive audio conferencing': '#ffd166', // gold
  'inactive':             '#ffd166',       // gold
  'shared mailbox':       '#3ddad7',       // teal
  'duplicate assignment': '#5b89b6',       // navy
  'duplicate coverage':   '#ffd166',       // gold
  'duplicate review':     '#5b89b6',       // soft blue
  'duplicate':            '#ffd166',       // gold
  'standalone':           '#5b89b6',       // mid blue
  'e5 data':              '#5b89b6',       // navy
  'a la carte':           '#ff8a65',       // warm peach
  'frontline':            '#3ddad7',       // teal
  'data gap':             'var(--text-dim)',       // muted
  'mailbox storage':      '#ffb380',       // light peach
  // 170's other two storage arms and its scenario-level fallback category matched no key at
  // all and fell through to the muted default, the same miss BF-142 fixed for background
  // sync: one family of finding rendered in two colours. Same light peach as the mailbox
  // sibling above. Both specific keys stay AHEAD of 'storage warning', which is a substring
  // of all three, so each category keeps its own key rather than the parent's.
  'archive storage':      '#ffb380',       // light peach
  'onedrive storage':     '#ffb380',       // light peach
  'storage warning':      '#ffb380',       // light peach
  'viral license':        '#d94070',       // deep pink
  'windows license':      '#ffd166',       // soft purple
  'unlicensed ca':        '#d94070',       // deep pink (scope review, not a P1 buy)
  'unlicensed with data': '#ef6ea7',       // pink
  // 155's advisory on a licensed account (Savings 0): the tile's own colour. No earlier key is a substring of it.
  'workload data risk':   '#ffb899',       // soft peach
  // 165's review card for a Teams trial (Savings 0). No earlier key is a substring of it.
  'teams trial transition': '#ffb899',     // soft peach
  // EX-10 (274): 'Unattended License Review' matches no other key and would fall through
  // to the muted default; 'Unattended License Compliance' rides the 'compliance' key below.
  'unattended license review': '#5b89b6',  // navy (review family)
  // 283 (Power Apps Premium review, Savings 0): no earlier key is a substring of this one, so catColor() answers here.
  'power apps review':    '#5b89b6',       // navy (review family)
  // 174 (Power BI Pro holder on Premium Per User content, Savings 0, an estimated cost at most at Medium): access to check, so the review colour. No earlier key is a substring of it.
  'power bi ppu access review': '#5b89b6', // navy (review family)
  // 125 (a guest-typed room, Savings 0): a classification review, so the review colour -- not the 'guest' key's below, which is the removal family's. No earlier key is a substring of it.
  'guest room classification': '#5b89b6',  // navy (review family)
  'compliance':           '#d94070',       // deep pink
  'copilot reclaim':      '#5b89b6',       // navy
  'copilot at risk':      '#2ec4b6',       // deep teal
  'copilot':              '#5b89b6',       // navy
  'reclaim':              '#5b89b6',       // navy
  'at risk':              '#2ec4b6',       // deep teal
  'add-on':               '#ffd166',       // soft purple
  'visio':                '#ffd166',       // soft purple
  'project':              '#ffd166',       // soft purple
  'pbi':                  '#ffd166',       // soft purple
  'guest':                '#8b7ed8',       // purple
  'non-human':            '#8b7ed8',       // purple
  'automation':           '#2ec4b6',       // deep teal
  'admin review':         '#5b89b6',       // navy
  'admin':                '#5b89b6',       // navy
  'default':              'var(--text-dim)'        // muted
};

function catColor(catName) {
  const lower = (catName||'').toLowerCase();
  for (const key of Object.keys(CAT_COLORS)) {
    if (lower.includes(key)) return CAT_COLORS[key];
  }
  return CAT_COLORS['default'];
}

function showSkuCatModal(skuIdx, segIdx) {
  // Resolve category name from segment index (avoids JS string injection)
  const s0 = SKUS[skuIdx];
  const cats0 = Array.isArray(s0.cats) ? s0.cats : (s0.cats ? [s0.cats] : []);
  const assignedTotal0 = cats0.reduce((sum, c) => sum + (c.val || 0), 0);
  const allSegs0 = [...cats0];
  if (Math.max(0, Math.round((s0.waste - assignedTotal0) * 100) / 100) > 0.01) allSegs0.push({ cat: 'Unassigned', val: 0 });
  const catName = (allSegs0[segIdx] || {}).cat || 'Unknown';
  activeTileIdx = -1;
  clearBackState();
  const s = SKUS[skuIdx];
  const skuName = s.lic;
  // For "Unassigned" category, show pool data instead of user list
  if (catName === 'Unassigned') {
    const poolMatch = POOL_SKUS.filter(p => p.sku === skuName);
    if (poolMatch.length) {
      const p = poolMatch[0];
      document.getElementById('modal-content').innerHTML = `
        <h3 style="margin-bottom:4px">${escHtml(skuName)} \u2014 Unassigned Seats</h3>
        <p style="color:var(--text-dim);margin-bottom:16px">${poolSeats(p)} unassigned ${p.unassigned === 1 ? 'seat' : 'seats'} \u2022 Annual waste: ${fmtEur(p.waste)}/yr</p>
        <p style="font-size:13px;color:var(--text-secondary)">The paid seats counted here are in the tenant pool and not assigned to any user. Consider reducing the subscription quantity at renewal or assigning them to users who need them.</p>`;
    } else {
      document.getElementById('modal-content').innerHTML = `
        <h3 style="margin-bottom:4px">${escHtml(skuName)} \u2014 Unassigned Seats</h3>
        <p style="color:var(--text-dim)">No detailed pool data available for this SKU.</p>`;
    }
    const mb = document.getElementById('modal-box');
    mb.dataset.backSku = skuIdx;
    mb.style.cursor = 'pointer';
    document.getElementById('modal-overlay').classList.add('open');
    return;
  }
  // Filter users who have this SKU AND match this category (primary or secondary)
  const catLower = catName.toLowerCase();
  const matched = USERS.filter(u => {
    const hasLic = (u.Licenses||'').split(';').some(l => l.trim() === skuName);
    if (!hasLic) return false;
    if ((u.Category||'').toLowerCase() === catLower) return true;
    if (u.Tags && u.Tags.some(t => t.toLowerCase() === catLower)) return true;
    // Also check recommendation text for the category pattern
    if ((u.Rec||'').toLowerCase().includes(catLower)) return true;
    return false;
  }).sort((a,b) => b.Savings - a.Savings);
  tileModalUsers = matched;
  const totalSav = matched.reduce((sum,u) => sum + u.Savings, 0);
  const totalComp = matched.reduce((sum,u) => sum + (u.CompCost||0), 0);
  const tableRows = matched.map((u, i) =>
    `<tr style="border-bottom:1px solid var(--overlay-row);cursor:pointer" onclick="showTileUserDetail(${i})" data-tip="Click for full assessment">
      <td style="padding:10px 12px"><div style="font-weight:500">${escHtml(u.Name||u.UPN)}${admBadge(u.AdminPriv)}${routeBadge(u.RawTags, u.Savings)}</div><div style="font-size:11px;color:var(--text-dim)">${escHtml(u.UPN||'')}</div></td>
      <td style="padding:10px 12px">${escHtml(u.Dept||'')}</td>
      <td style="padding:10px 12px">${renderCatBadge(u.Category)}${renderTags(u.Tags)}</td>
      <td style="padding:10px 12px;text-align:right">${fmtEur(u.Cost)}</td>
      <td style="padding:10px 12px;text-align:right;font-weight:600;color:var(--p-teal)">${fmtEur(u.Savings)}</td>
      <td style="padding:10px 12px;text-align:right;color:var(--p-peach);font-weight:600">${u.CompCost > 0 ? fmtEur(u.CompCost) : ''}</td>
    </tr>`
  ).join('');
  const color = catColor(catName);
  document.getElementById('modal-content').innerHTML = `
    <h3 style="margin-bottom:4px">${escHtml(skuName)}</h3>
    <p style="color:var(--text-dim);margin-bottom:16px"><span style="display:inline-block;width:10px;height:10px;border-radius:2px;background:${color};vertical-align:middle;margin-right:4px"></span>${escHtml(catName)} \u2022 ${matched.length} user(s)</p>
    <table class="lsort" style="width:100%;border-collapse:collapse;font-size:13px">
      <thead><tr style="background:var(--navy-surface);font-size:12px;color:var(--text-secondary)">
        <th style="text-align:left;padding:8px 12px">User</th>
        <th style="text-align:left;padding:8px 12px">Department</th>
        <th style="text-align:left;padding:8px 12px">Category</th>
        <th style="text-align:right;padding:8px 12px">License Cost</th>
        <th style="text-align:right;padding:8px 12px">Potential Savings</th>
        <th style="text-align:right;padding:8px 12px;color:var(--p-peach)">Cost/yr</th>
      </tr></thead>
      <tbody>${tableRows || '<tr><td colspan="6" style="padding:16px;text-align:center;color:var(--text-dim)">No matching users found</td></tr>'}</tbody>
    </table>
    ${totalSav > 0 ? `<div style="margin-top:12px;text-align:right;font-size:13px;font-weight:700;color:var(--p-teal)">Combined savings across these holders (all findings, may overlap other views): ${fmtEur(totalSav)}/yr</div>` : ''}
    ${totalComp > 0 ? `<div style="margin-top:4px;text-align:right;font-size:13px;font-weight:700;color:var(--p-peach)">Total potential compliance cost: ${fmtEur(totalComp)}/yr</div>` : ''}`;
  const mb = document.getElementById('modal-box');
  mb.dataset.backSku = skuIdx;
  mb.dataset.backSkuSeg = segIdx;
  mb.style.cursor = 'pointer';
  document.getElementById('modal-overlay').classList.add('open');
}

function showSkuModal(skuIdx) {
  activeTileIdx = -1;
  clearBackState();
  const s = SKUS[skuIdx];
  const skuName = s.lic;
  // Match users who have this SKU in their license list
  const matched = USERS.filter(u => (u.Licenses||'').split(';').some(l => l.trim() === skuName))
    .sort((a,b) => b.Savings - a.Savings);
  tileModalUsers = matched;
  const totalSav = matched.reduce((sum,u) => sum + u.Savings, 0);
  const totalComp = matched.reduce((sum,u) => sum + (u.CompCost||0), 0);
  const tableRows = matched.map((u, i) =>
    `<tr style="border-bottom:1px solid var(--overlay-row);cursor:pointer" onclick="showTileUserDetail(${i})" data-tip="Click for full assessment">
      <td style="padding:10px 12px"><div style="font-weight:500">${escHtml(u.Name||u.UPN)}${admBadge(u.AdminPriv)}${routeBadge(u.RawTags, u.Savings)}</div><div style="font-size:11px;color:var(--text-dim)">${escHtml(u.UPN||'')}</div></td>
      <td style="padding:10px 12px">${escHtml(u.Dept||'')}</td>
      <td style="padding:10px 12px">${renderCatBadge(u.Category)}${renderTags(u.Tags)}</td>
      <td style="padding:10px 12px;text-align:right">${fmtEur(u.Cost)}</td>
      <td style="padding:10px 12px;text-align:right;font-weight:600;color:var(--p-teal)">${fmtEur(u.Savings)}</td>
      <td style="padding:10px 12px;text-align:right;color:var(--p-peach);font-weight:600">${u.CompCost > 0 ? fmtEur(u.CompCost) : ''}</td>
    </tr>`
  ).join('');
  const mc = document.getElementById('modal-content');
  mc.innerHTML = `
    <h3 style="margin-bottom:4px">${escHtml(skuName)}</h3>
    <p style="color:var(--text-dim);margin-bottom:16px">${matched.length} ${matched.length === 1 ? 'user' : 'users'} with assessments</p>
    <table class="lsort" style="width:100%;border-collapse:collapse">
      <thead><tr style="background:var(--navy-surface);font-size:12px;color:var(--text-secondary)">
        <th style="text-align:left;padding:8px 12px">User</th>
        <th style="text-align:left;padding:8px 12px">Department</th>
        <th style="text-align:left;padding:8px 12px">Category</th>
        <th style="text-align:right;padding:8px 12px">License Cost</th>
        <th style="text-align:right;padding:8px 12px">Potential Savings</th>
        <th style="text-align:right;padding:8px 12px;color:var(--p-peach)">Cost/yr</th>
      </tr></thead>
      <tbody>${tableRows}</tbody>
    </table>
    ${totalSav > 0 ? `<div style="margin-top:12px;text-align:right;font-size:13px;font-weight:700;color:var(--p-teal)">Combined savings across these holders (all findings, may overlap other views): ${fmtEur(totalSav)}/yr</div>` : ''}
    ${totalComp > 0 ? `<div style="margin-top:4px;text-align:right;font-size:13px;font-weight:700;color:var(--p-peach)">Total potential compliance cost: ${fmtEur(totalComp)}/yr</div>` : ''}`;
  // Set up back navigation from user detail
  const mb = document.getElementById('modal-box');
  mb.dataset.backSku = skuIdx;
  mb.style.cursor = 'pointer';
  document.getElementById('modal-overlay').classList.add('open');
}

function renderSkuChart() {
  const chart = document.getElementById('sku-chart');
  if (!Array.isArray(SKUS) || !SKUS.length) { chart.innerHTML = '<p class="text-muted">No SKU data available.</p>'; return; }
  const maxWaste = SKUS[0].waste;

  // Collect all category names for the legend
  const allCats = [];
  SKUS.forEach(s => {
    const cats = Array.isArray(s.cats) ? s.cats : (s.cats ? [s.cats] : []);
    cats.forEach(c => { if (c.cat && !allCats.includes(c.cat)) allCats.push(c.cat); });
  });

  // Add unassigned to legend if any SKU has it
  const hasUnassigned = SKUS.some(s => {
    const cats = Array.isArray(s.cats) ? s.cats : (s.cats ? [s.cats] : []);
    return Math.max(0, s.waste - cats.reduce((sum,c) => sum+(c.val||0), 0)) > 0.01;
  });
  const legendCats = hasUnassigned ? [...allCats, 'Unassigned'] : allCats;
  const legendHtml = '<div style="display:flex;flex-wrap:wrap;gap:10px;margin-bottom:18px">' +
    legendCats.map(c => {
      const color = c === 'Unassigned' ? '#ced4da' : catColor(c);
      return `<span style="display:inline-flex;align-items:center;gap:5px;font-size:11px;color:var(--text-secondary)"><span style="display:inline-block;width:10px;height:10px;border-radius:2px;background:${color}"></span>${escHtml(c)}</span>`;
    }).join('') +
    '</div>';

  const barsHtml = SKUS.map(s => {
    const cats = Array.isArray(s.cats) ? s.cats : (s.cats ? [s.cats] : []);
    const barPct = maxWaste > 0 ? (s.waste / maxWaste * 100) : 0;
    // Build stacked segments
    const assignedTotal = cats.reduce((sum, c) => sum + (c.val || 0), 0);
    const unassigned = Math.max(0, Math.round((s.waste - assignedTotal) * 100) / 100);
    const allSegs = [...cats];
    if (unassigned > 0.01) allSegs.push({ cat: 'Unassigned', val: unassigned });
    const segments = allSegs.map(c => {
      const segPct = s.waste > 0 ? (c.val / s.waste * 100).toFixed(2) : 0;
      const color = c.cat === 'Unassigned' ? '#ced4da' : catColor(c.cat);
      const tip = `${c.cat} \u2014 click to view users`;
      const skuI = SKUS.indexOf(s);
      const segI = allSegs.indexOf(c);
      return `<div data-tip="${escHtml(tip)}" onclick="event.stopPropagation();showSkuCatModal(${skuI},${segI})" style="width:${segPct}%;background:${color};height:100%;display:inline-block;vertical-align:top;cursor:pointer;transition:opacity .15s" onmouseenter="this.style.opacity='.75'" onmouseleave="this.style.opacity='1'"></div>`;
    }).join('');
    const skuIdx = SKUS.indexOf(s);
    return `<div class="sku-row" onclick="showSkuModal(${skuIdx})" style="cursor:pointer">
      <div class="sku-name" data-tip="${escHtml(s.lic)}">${escHtml(s.lic)}</div>
      <div class="sku-bar-wrap" style="position:relative">
        <div style="width:${barPct.toFixed(1)}%;height:100%;display:flex;overflow:hidden;border-radius:4px">${segments}</div>
      </div>
    </div>`;
  }).join('');

  chart.innerHTML = legendHtml + barsHtml;
}

// ── TAB 3: Per-user capability matrix ────────────────────────────────────────
const CAP_KEYS = [
  {k:'ex',kU:'exU',kI:'exI',label:'Exchange'},
  {k:'tm',kU:'tmU',kI:'tmI',label:'Teams'},
  {k:'dt',kU:'dtU',kI:null, label:'Desktop'},
  {k:'od',kU:'odU',kI:'odI',label:'OneDrive'},
  {k:'sp',kU:'spU',kI:'spI',label:'SharePoint'},
  {k:'co',kU:'coU',kI:'coI',label:'Copilot'}
];

function sortCapTable(col) {
  if (capSortCol === col) capSortAsc = !capSortAsc; else { capSortCol = col; capSortAsc = (col !== 'sav' && col !== 'comp'); }
  document.querySelectorAll('th[data-capcol]').forEach(th => {
    th.classList.toggle('sorted', th.dataset.capcol === col);
    th.classList.toggle('sort-asc', th.dataset.capcol === col && capSortAsc);
  });
  renderCapMatrix();
}

// Rank of a workload cell for the six capability columns. Sorting them alphabetically would
// read as noise -- "High" would land between "Active" and "Low", and "No license" between
// "Medium" and "N/A" -- because the rendered cell is a label whose meaning is ordinal. The
// rank therefore follows the legend printed above the table. capCellUser() is the single
// source of that label, so an unrecognised state ranks below every known one rather than
// silently taking some other state's place.
const CAP_RANK = { 'High': 6, 'Medium': 5, 'Active': 4, 'Low': 3, 'Review': 2.5, 'Unused': 2, 'No license': 1, 'N/A': 0 };
function capCellRank(u, key) {
  const ck = CAP_KEYS.filter(c => c.k === key)[0];
  if (!ck) return 0;
  const label = capCellUser(u[ck.k], u[ck.kU], ck.kI ? (u[ck.kI] || '') : '').label;
  return CAP_RANK[label] !== undefined ? CAP_RANK[label] : 0;
}

function renderCapMatrix() {
  const tbody = document.getElementById('cap-tbody');
  const capArr = Array.isArray(CAP_USERS) ? CAP_USERS : (CAP_USERS ? [CAP_USERS] : []);
  if (!capArr.length) {
    tbody.innerHTML = '<tr><td colspan="10" style="text-align:center;padding:20px;color:var(--text-dim)">No data</td></tr>';
    return;
  }
  const q = (document.getElementById('cap-filter').value || '').toLowerCase();
  let data = q ? capArr.filter(u => (u.n||'').toLowerCase().includes(q) || (u.upn||'').toLowerCase().includes(q)) : [...capArr];
  data.sort((a,b) => {
    // The six workload columns sort by usage rank, not by the raw provisioned flag: the
    // rendered cell is a label, and its meaning is ordinal.
    if (CAP_KEYS.some(c => c.k === capSortCol)) {
      const ra = capCellRank(a, capSortCol), rb = capCellRank(b, capSortCol);
      return capSortAsc ? ra-rb : rb-ra;
    }
    let va = a[capSortCol] != null ? a[capSortCol] : '', vb = b[capSortCol] != null ? b[capSortCol] : '';
    if (typeof va === 'number') return capSortAsc ? va-vb : vb-va;
    va = String(va).toLowerCase(); vb = String(vb).toLowerCase();
    return capSortAsc ? va.localeCompare(vb) : vb.localeCompare(va);
  });
  capFilteredData = data;
  const maxSav = data.length ? Math.max(...data.map(u => u.sav||0), 1) : 1;
  tbody.innerHTML = data.map((u, idx) => {
    const bg = savingsColor(u.sav||0, maxSav);
    const tc = savingsTextColor(u.sav||0, maxSav);
    const cells = CAP_KEYS.map(ck => {
      const intensity = ck.kI ? (u[ck.kI]||'') : '';
      const c = capCellUser(u[ck.k], u[ck.kU], intensity);
      return `<td><span class="cap-cell" style="background:${c.bg};color:${c.text}">${c.label}</span></td>`;
    }).join('');
    return `<tr class="clickable-row" onclick="showCapUserModal(${idx})">
      <td class="user-name"><div style="font-weight:500;white-space:nowrap">${escHtml(u.n||u.upn||'')}${admBadge(u.adm)}</div><div style="font-size:10px;color:var(--text-dim);white-space:nowrap">${escHtml(u.upn||'')}</div></td>
      <td><span class="savings-cell" style="background:${bg};color:${tc}">${fmtEur(u.sav||0)}</span></td>
      <td>${u.comp > 0 ? `<span class="compcost-cell">${fmtEur(u.comp)}</span>` : ''}</td>
      ${cells}
      <td style="text-align:left">${renderCatBadge(u.cat)}${renderTags(u.tags)}</td>
    </tr>`;
  }).join('') || '<tr><td colspan="10" style="text-align:center;padding:20px;color:var(--text-dim)">No matching users</td></tr>';
}

function showCapUserModal(idx) {
  const cu = capFilteredData[idx];
  if (!cu) return;
  const u = USERS.find(x => x.UPN === cu.upn);
  if (u) { activeTileIdx = -1; clearBackState(); showUserDetail(u); }
}

// ── License Groups tab ────────────────────────────────────────────────────────
function renderGroupTable() {
  const tbody = document.getElementById('group-tbody');
  const countEl = document.getElementById('group-count');
  const emptyEl = document.getElementById('group-empty');
  const filter = (document.getElementById('group-filter').value || '').toLowerCase();
  const filtered = GROUPS.filter(g => {
    if (!filter) return true;
    return (g.name||'').toLowerCase().includes(filter) || (g.skus||'').toLowerCase().includes(filter);
  });
  countEl.textContent = filtered.length;
  if (!filtered.length) {
    tbody.innerHTML = '';
    emptyEl.textContent = GROUPS.length ? 'No groups match the filter.' : 'No group-based licensing detected in this tenant.';
    return;
  }
  emptyEl.textContent = '';
  const typeBadge = t => {
    const isDyn = (t||'').toLowerCase() === 'dynamic';
    const bg  = isDyn ? 'rgba(239,110,167,.15)' : 'rgba(61,218,215,.15)';
    const col = isDyn ? '#ef6ea7' : '#3ddad7';
    return '<span style="display:inline-block;padding:2px 8px;border-radius:10px;font-size:11px;font-weight:500;background:'+bg+';color:'+col+'">'+escHtml(t)+'</span>';
  };
  const skuBadges = s => (s||'').split('; ').map(sku =>
    '<span style="display:inline-block;padding:1px 6px;border-radius:3px;font-size:11px;background:var(--overlay-soft);color:var(--text-secondary);margin:1px 2px">'+escHtml(sku.trim())+'</span>'
  ).join(' ');
  tbody.innerHTML = filtered.map(g =>
    '<tr><td style="text-align:left;font-weight:500">'+escHtml(g.name)+'</td>'
    +'<td>'+typeBadge(g.type)+'</td>'
    +'<td style="text-align:center;font-weight:600">'+(g.members < 0 ? '?' : g.members)+'</td>'
    +'<td style="text-align:center">'+(g.directOnly > 0 ? g.directOnly : g.directOnly === 0 ? '0' : '')+'</td>'
    +'<td style="text-align:center;color:var(--text-secondary)">'+escHtml(g.skuSeats||'')+'</td>'
    +'<td style="text-align:left">'+skuBadges(g.skus)+'</td></tr>'
  ).join('');
  // The rows were just replaced, so an active sort has to be re-run over the new set --
  // otherwise typing in the filter box silently reverts the order while the header keeps
  // showing its arrow. Untouched when nobody has sorted this table yet.
  lsortReapply(document.getElementById('group-table'));
}

// ── Welcome overlay ──────────────────────────────────────────────────────────
function showWelcome() {
  document.getElementById('welcome-overlay').classList.add('open');
}
function closeWelcome() {
  document.getElementById('welcome-overlay').classList.remove('open');
  if (document.getElementById('welcome-hide-cb').checked) {
    try { localStorage.setItem('m365loa_welcome_dismissed', '1'); } catch(e) {}
  }
}
(function() {
  try {
    if (!localStorage.getItem('m365loa_welcome_dismissed')) showWelcome();
  } catch(e) { showWelcome(); }
})();

// ── Assessment Guide ──────────────────────────────────────────────────────
function showTileGuide() {
  const tierLabel = {1:'Immediate optimization', 2:'Right-sizing', 3:'Compliance & review'};
  const tierColor = {1:'#3ddad7', 2:'#8b7ed8', 3:'#ff9f80'};
  const tierSymbol = {1:'\u2702\uFE0F', 2:'\u2696\uFE0F', 3:'\u26A0\uFE0F'};
  const tierAction = {
    1:'Review whether the license is still needed -- the full annual cost may be reclaimable',
    2:'Consider a downgrade, swap, or consolidation -- partial savings may apply',
    3:'Consider how to meet any outstanding licensing requirements without reducing protection'
  };
  const actionMap = {
    'Unassigned Licenses':'Purchased seats not assigned to any user. Review whether they cover planned onboarding or a seasonal buffer; otherwise consider reducing the seat count at the next renewal -- annual subscriptions can usually only be trued down at renewal, so check the renewal date of the paid subscription on the Your products page of the Microsoft 365 admin center: the Subscription Alerts panel shows the earliest date of all active subscriptions, which can be a trial\u0027s. Tenant subscriptions (storage, capacity, plans bought for the whole tenant) have no assignable seats and are never listed here; they are counted in Total Annual M365 Spend.',
    'Suite Inversion':'The user\'s E3 base plus standalone add-ons costs more than a single E5. Verify the add-ons are genuinely in use, then consider consolidating to E5 -- one SKU also simplifies assignment and removes duplicate-coverage risk. Confirm EA/CSP pricing before deciding; list-price deltas may not match your agreement.',
    'Dormant Accounts':'Review whether the license is still needed. Full annual cost may be reclaimable.',
    'Disabled Accounts':'If no hold or retention policy applies, the license can typically be removed to reduce costs. Warning: User mailboxes on litigation hold do NOT auto-convert to free Inactive Mailboxes when unlicensed. Shared mailboxes on litigation hold require an active Exchange Plan 2 (or Plan 1 + Archive add-on) license.',
    'Never Signed In':'Verify the account purpose. If no longer needed, the license can be reassigned.',
    'Onboarding Watch':'New account (30-59 days old) with no interactive sign-in on record. It is held back from reclaim by its age, not by being idle: some of these accounts do show mail, Teams or file activity reaching them through delegated, shared or non-interactive access, and the per-user card states how old the account is and whatever activity was measured, without naming an action for either shape. Where nothing was measured, confirm with the provisioning owner that these accounts are expected and the rollout is on track -- no license change is due before the 60-day mark, when the account is reassessed. Accounts under 30 days are not flagged at all; at 60+ days the account gets the full Never Signed In assessment.',
    'Zero M365 Usage':'Licensed but no workload activity detected. Review whether the account is still in use.',
    'Admin Review':'Admin accounts typically require only identity and security SKUs, not full productivity suites.',
    'Shared Mailbox':'Shared mailboxes under 50 GB typically do not need a paid license, unless Defender for Office 365 policy coverage is needed -- in that case a standalone Defender for Office 365 P1 add-on may keep the protection at a lower cost.',
    'Shared Mailbox Candidate':'Licensed mailbox showing the shape of a group/distribution endpoint (zero outbound, meaningful inbound, no interactive sign-in). Converting to a shared mailbox is free under 50 GB; when the mailbox has an active archive or is at/over the 50 GB unlicensed cap, conversion is blocked and the license must be retained instead -- and if the mailbox is in MDO policy scope, a standalone Defender for Office 365 P1 add-on keeps policies enforceable after conversion.',
    'Shared Mailbox (Retain)':'Shared mailbox must keep its license -- its size is unknown, it is over the 50 GB unlicensed cap, or it has an active in-place archive. An over-50 GB shared mailbox requires Exchange Online Plan 2 or an E3/E5 suite (Plan 1 plus Archiving does not raise the 50 GB primary cap); an archive-only case can be maintained with Plan 2 or Plan 1 plus the Archiving add-on. No savings are booked here; review size, hold, and archive status before assuming the license can be removed.',
    'Device Account Review':'Only device licenses are assigned. If the device has been retired, consider releasing unused licenses. Otherwise, consider closing any licensing gaps while keeping the device protected.',
    'Guest w/ Paid Licenses':'Guests are typically covered for basic access, but paid licenses or metered charges may be required depending on their activity. Guests accessing Power Platform services must be explicitly licensed.',
    'Automation Accounts':'Sign-in log evidence (steady non-interactive traffic, a narrow application set, no device-bound sign-ins) points to an automation or service account rather than a human user -- guarded against real Teams calls, private chats, or organized meetings, which override the automation reading. Review the account purpose and consider converting to a dedicated Workload Identity; when the sign-in log itself was unavailable this run, the finding falls back to a weaker UPN-pattern or activity-based signal instead.',
    'Dormant Admin Accounts':'Admin account has not signed in interactively beyond the inactivity threshold. Consider continued role ownership and emergency access. A free license carries no saving.',
    'Dormant Cloud PC':'Zero connected hours in the Cloud PC connection report\'s recent window (the report is not scoped to a fixed day count). Review whether the Cloud PC assignment is still needed, or whether reassigning it to an active user makes more sense.',
    'Cloud PC Review':'Some Cloud PC connection hours were recorded, but well under ten in the report window. Consider whether downsizing to a smaller configuration in the same Cloud PC family, or reassigning the license, fits the usage pattern. Machines with no recorded hours at all appear under Dormant Cloud PC instead.',
    'Unused Add-Ons':'No activation detected for this add-on. Review whether the license is still required.',
    'Add-On Usage Review':'Web-only activity detected. Verify whether the desktop-tier license is justified.',
    'Right-Sizing Opportunities':'User only uses web and mobile apps. A lighter SKU may provide the same functionality.',
    'Copilot Reclaim':'Zero Copilot activity and zero M365 workload activity detected -- the license may be worth reallocating to a more active user. When the Copilot usage report was unavailable this run, the finding demotes to Review since Copilot activity specifically could not be measured, even though workload activity was confirmed zero.',
    'Expensive Cold Storage':'License retained only for an archive or a hold or retention marker with no user activity. A lower-cost SKU may be sufficient for what has to be retained.',
    'Background Sync Only':'Zero interactive M365 activity (no emails, chats, or files viewed) but OneDrive sync is running in the background. Sync alone cannot establish abandonment. Consider whether a service or device still needs the account.',
    'Duplicate Coverage':'Standalone license already covered by a parent suite. The standalone may be redundant.',
    'Duplicate Review':'A potential license overlap was detected but requires manual verification to confirm whether both assignments are needed.',
    'Duplicate Assignment':'License is assigned in more than one way -- either the same SKU held both directly and via group, or a standalone SKU already covered by an assigned suite. Only one is consumed at cost, but simplifying the assignment reduces confusion when managing licenses.',
    'Standalone Licenses':'Individual product licenses (e.g., Exchange, SharePoint) that could be consolidated into a suite (e.g., M365 E3) for better value or simpler management.',
    'Inactive Teams Entitlement':'Suite bundles Teams but zero Teams activity detected. A "Without Teams" variant may reduce cost.',
    'Inactive Audio Conferencing':'No calling or conferencing usage detected. The "No Audio Conferencing" variant is typically lower cost.',
    'Calling Plan Right-Sizing':'User holds the Domestic and International Calling Plan but every PSTN call in the reporting window was confirmed domestic. The domestic-only plan may fit -- verify whether occasional international calling is required before downgrading. Note: Microsoft\'s PSTN call log does not include Telstra calling plans.',
    'Bundle Opportunity':'Multiple standalone licenses assigned separately. Combining them into a single suite (e.g., M365 E3 or Business Premium) may reduce overall cost.',
    'Web-Only Mailbox':'Web-only access with minimal mailbox usage. A lighter plan provides the same functionality at lower cost.',
    'Forwarding Mailbox Review':'The mailbox forwards its mail. Check whether anyone or any application still needs it. The amount covers all savings of the accounts on this tile, and part of it can come from other findings.',
    'Savings from other findings on review-only accounts':'An account whose main finding is a review that books no savings of its own (for example an admin, stale sign-in or Copilot adoption review) can still carry savings from another finding. Those savings are counted once, on this tile of the account\'s own tier, so the category tiles of a tier and this tile add up to that tier\'s total. The accounts are also counted on their own review tiles, so this count is an overlapping subset and is not added to theirs.',
    'Copilot At Risk':'Copilot adoption to review. For a user who is active in M365 workloads, either no Copilot activity was recorded in the usage report, Copilot usage could not be measured from the usage report, or the confirmed audit log shows Copilot activity the card describes. It also holds accounts whose recorded use, such as web Chat or Edge, does not show whether the paid features are used, or could not be dated: confirm how they use Copilot first. Enablement or training may drive adoption.',
    'Licensing Compliance':'A license required by a security policy may be missing. Consider closing any confirmed gap while keeping existing protections in place.',
    'Unlicensed CA Scope':'No license is assigned. If Conditional Access applies, consider how to meet its licensing requirements while preserving sign-in protection.',
    'Data Gap':'Incomplete data available for this user. Assessment findings may not reflect full usage.',
    'Mailbox Storage Warning':'Mailbox is approaching its plan ceiling (50 GB on Plan 1, 100 GB on Plan 2, 2 GB on Kiosk). Mail flow stops at the limit. Adding Exchange Online Archiving, upgrading to Plan 2, or content cleanup may apply.',
    'Archive Storage Warning':'Measured archive capacity and entitlement need review. The report does not collect the configured archive quota, so review settings and growth before changing the supporting license.',
    'OneDrive Storage Warning':'OneDrive is approaching the 1 TB ceiling for Business and E1 plans. Sync stops at capacity. OneDrive Plan 2 or an E3/E5 suite upgrade may apply.',
    'Unlicensed With Data':'No license assigned but mailbox or OneDrive data exists. Data retention is at risk.',
    'Free License Overlap':'Free or trial SKU already covered by a paid suite. Cleanup candidate with no cost impact.',
    'Windows License Review':'Windows subscription with no sign-in detected. Review whether it is still needed.',
    'Stale Sign-In':'Sign-in logs may have expired but workload activity was detected. Verify before taking action.',
    'Non-Human Account Review':'Shared or room mailbox holding a premium suite. A lighter SKU (e.g., Exchange Plan 2) may suffice.',
    'Non-Human Add-On':'A shared, room, or equipment account is holding a user-interactive add-on (Copilot, Visio, Power BI, or Project) it cannot launch. Removing the add-on is a near-certain clean reclaim.',
    'Frontline Rescue':'Qualifies for a lighter license but an active archive mailbox limits the options to E1 or Business Basic.',
    'Frontline Candidate':'E3/E5 user with web and mobile activity only. A Frontline license may provide equivalent access.',
    'AI Overlap Review':'AI add-on detected alongside a suite that may already include the same capability.',
    'Room/Equipment':'Resource accounts typically need only a Teams Rooms license. Review whether additional licenses are assigned.',
    'Guest Room Classification Review':'The account is a guest in the directory and holds a Teams Rooms license, and either its mailbox is a room or equipment mailbox or the audit did not establish its mailbox type (Exchange Online data was not collected, no mailbox was found for the account, the mailbox results left it out, or it is listed only as a mail user that is not hosted in Exchange Online). A Teams Rooms license belongs to a meeting-room device, so guest status alone is not treated as a reason to release it: the Teams Rooms license is kept out of the guest assessment, which counts no saving for it. Check the account sign-in activity and the Teams admin center device list to see whether a Teams Rooms device uses this account. If one does, consider correcting the account type; if none does, consider whether the license assignment is still intended. On a room or equipment mailbox any other paid license is assessed with the room accounts, on its own evidence; where the mailbox type was not established it is assessed as it would be on any guest account.',
    'Copilot Studio':'Copilot Studio license detected. Verify whether the user is actively building chatbots or automations, or if the license was self-service activated and can be removed.',
    'Teams Unbundling':'Suite includes Teams but zero Teams activity detected in the reporting period. A Teams-less variant of the suite may reduce cost in EEA tenants.',
    'Frontline Right-Sizing':'Premium suite (E3/E5) assigned but user activity is limited to web and mobile apps. A Frontline (F1/F3) license may provide equivalent access at lower cost.',
    'E5 Voice Review':'E5 with Voice (PSTN) entitlement but zero Teams calling activity. The non-PSTN E5 variant or a separate Calling Plan may be more cost-effective.',
    'Shelfware':'Premium add-on (Visio, Project, Power BI, Teams Premium) assigned but no usage detected in the reporting period. Consider reassigning to an active user.',
    'Compliance Posture Review':'E5 compliance entitlement (Purview DLP, eDiscovery, Insider Risk) is available but either not deployed, only covering E3-level workloads, or scoped to specific groups. A DLP policy in simulation mode enforces nothing. Users not found in any scoped DLP policy may not need the E5 compliance premium. Users who ARE in scope show which policies and workloads apply.',
    'Never Activated':'License was assigned but no app activations have been recorded on any platform (desktop, web, mobile). Verify the user has installed and signed into the required applications.',
    'Overlapping License':'Standalone license is redundant with an assigned suite, or the same SKU is assigned via both direct and group-based licensing. Review whether the overlap is intentional.',
    'Viral Cleanup':'Self-service or exploratory SKU (Teams Exploratory, Power Apps Viral, Flow Viral) assigned alongside a paid suite. These free SKUs can conflict with the paid service plans during provisioning -- consider whether removing the viral assignment is appropriate. There is no cost impact either way.',
    'Shared Mailbox Gap':'This shared mailbox has no assigned license. If Conditional Access, Defender for Office 365 or Privileged Identity Management applies, consider adding any missing coverage while preserving existing protections.',
    // Auto-tile categories (label = Recommendation.Category emitted by the scenario)
    'Archive Waste':'Exchange Online Archiving add-on either redundant (suite already provides a 50 GB archive), assigned without an archive mailbox provisioned, or over-licensed for the actual archive size. Review whether the add-on is still required.',
    'Business Premium Review':'Business Premium adds Intune device management, Entra ID P1, and Defender for Business over Business Standard. If no Intune enrollment or Conditional Access policy is in place, those premium features are unused. Verify before downgrading.',
    'Copilot Adoption':'Copilot license assigned. Review prerequisites (qualifying base license), actual usage signals (Word/Excel/Teams/Outlook), and any overlap with other AI add-ons (e.g., Teams Premium AI, Copilot Studio).',
    'Defender Overlap':'Standalone Defender add-on (MDO P1/P2, MDE, Cloud Apps, or Identity) assigned to a user who already holds an E5 suite. The suite already includes equivalent capability -- the standalone is redundant.',
    'E3 to E1 Review':'E3 user with web/mobile-only app activity and a small mailbox. Office 365 E1 may provide equivalent functionality at a lower price (no desktop apps, 50 GB mailbox).',
    'Exchange Kiosk Candidate':'User holds Exchange Online Plan 1 but only uses Outlook on the Web with a small mailbox. Exchange Online Kiosk (2 GB) may match the actual usage at a lower cost.',
    'Exchange Shelfware':'Standalone Exchange Online plan assigned but zero email activity in the reporting period. Verify whether the mailbox is still in use.',
    'Exchange-Only Downgrade':'Suite user whose entire measured activity is email -- zero Teams, desktop apps, SharePoint, or OneDrive. A standalone Exchange Online plan (Plan 1, or Plan 2 when a hold/archive or a 50 GB+ mailbox requires it) may match the actual usage at a lower cost. Verify no Power Platform or other invisible workload dependency before downgrading.',
    'EXO Right-Sizing':'User holds Exchange Online Plan 2 (100 GB mailbox) but actual mailbox use is well below the Plan 1 ceiling (50 GB) and there is no archive or litigation hold. Plan 1 may suffice.',
    'F3 to F1 Review':'F3 user with no recorded email or OneDrive activity. F1 (Teams + SharePoint read-only) may match the actual usage profile. F1 has no mailbox rights, so the move is held for review where the mailbox may still be needed. Microsoft 365 F3 also includes Azure Virtual Desktop access rights, so the move is held where no other license is shown to keep them.',
    'Frontline Downgrade':'Office 365 E1 or Microsoft 365 Business Basic user whose activity is limited to web and mobile apps, with a small mailbox and no archive or hold. A Frontline (F3/F1) plan may provide equivalent access at a lower cost. Frontline plans cap the mailbox and OneDrive at 2 GB and include no desktop Office apps, so confirm the user does not need those before any change.',
    'Forwarding Mailbox':'The mailbox forwards its mail and shows low mail activity or no recent sign-in. Where the email activity report shows nothing sent and nothing read, a free Mail Contact may be an option for an external address. Otherwise this is a review: check who or what still uses the mailbox.',
    'Frankenstein Suite':'F-series license stacked with enough add-ons that the combined cost exceeds an E3 (or Business Basic + Apps exceeds Business Standard) suite. Consolidating into the bundled suite may be cheaper.',
    'Intune Shelfware':'Intune entitlement is part of the user licensing but no enrolled devices were found. Either enroll the device(s), or move to a SKU without Intune.',
    'Intune Device Reclaim':'A per-device Intune license is assigned and devices ARE enrolled, but none of them are still checking in -- either they stopped syncing or they never connected after enrollment. Consider whether the devices are still in service; retiring dead enrollments frees the per-device license and keeps the compliance picture accurate. Verify with the device owner before retiring anything.',
    'Intune Suite Overlap':'Intune Suite add-on alongside a suite that now bundles most of its components (Microsoft summer 2026 packaging update: Plan 2, Remote Help, and Advanced Analytics in M365 E3/E5 and EMS; additionally EPM, Cloud PKI, and Enterprise App Management in M365 E5). Next to M365 E5 only Microsoft Tunnel for MAM stays unique -- verify Tunnel is not deployed before removing. Next to E3/EMS the add-on still provides real unique capabilities; review actual use.',
    'License Arbitrage':'User holds an Enterprise SKU (E1, E3, Apps Enterprise) at a tenant size where the Business-family equivalent is still available (combined eligible seats under 250). Switching family may reduce per-seat cost while delivering equivalent functionality.',
    'OneDrive Kiosk Risk':'F1/F3 user is approaching the 2 GB OneDrive Kiosk ceiling. Sync stops at the limit. Upgrading the user, or migrating files to a shared SharePoint location, may prevent data loss.',
    'Power BI Review':'User holds both Power BI Premium Per User (PPU) and Power BI Pro. PPU is a superset of Pro -- the Pro assignment is redundant unless intentionally retained for a specific licensing scenario.',
    'SharePoint Underutilization':'If SharePoint Plan 2 features are unnecessary, consider a smaller plan that covers the other services in use.',
    'Stale App Activation':'Office apps were activated long ago but no current usage was detected. Review whether the desktop entitlement is still needed, or whether the user has moved off the device.',
    'Unlicensed Data Risk':'Account is unlicensed but still has a mailbox and/or OneDrive with data. Microsoft purges unlicensed mailboxes after 30 days. Either re-license, convert to an Inactive Mailbox (requires Litigation Hold + qualifying license at the time of conversion), or accept the data loss timeline.',
    'Teams Trial Transition':'Teams Exploratory or Teams (Free) is assigned, and no paid license that stays is shown to provide Teams, or the audit could not establish that. If Teams is still needed, consider verifying or assigning a license with Teams before the trial is removed, and check which license provides OneDrive and SharePoint. No saving is counted.',
    'Workload Data Risk':'Account holds a license, but none of its licenses includes an enabled plan for a mailbox or a OneDrive that holds data, or the audit could not establish that. Verify the current state in the Microsoft 365 admin center, then assign a license that covers the store or move the data. No saving is counted.',
    'Usage Observation':'Per-workload observation on a user with standalone (non-suite) licensing. Examples: low Exchange or Teams volume, web/mobile-only, no app client detected. Informational -- no automated savings, but worth a manual sanity check.',
    'Teams Standalone Shelfware':'Standalone Microsoft Teams SKU with zero Teams activity in the reporting period. The SKU also bundles an Exchange Online Kiosk mailbox, Office for the Web, and OneDrive -- verify those are unused too before reclaiming; if any is active, only a partial (Review) finding applies.',
    'Duplicate Person Review':'Display name matches another licensed account in the tenant. Common names can coincidentally match, so verify before acting -- but this can also indicate a rehire, name change, or a leftover account from a role transition worth consolidating.',
    'Unattended License Review':'The account holds an unattended/RPA license (e.g. Microsoft 365 E3 Unattended). Microsoft\'s terms allow an unattended license on a regular user account, so this is an assignment-hygiene review rather than a compliance gap. The restriction is on use: each unattended license covers Microsoft 365 in a single device or virtual machine, for robotic process automation only. Consider moving it to a dedicated bot or service identity -- good practice rather than a requirement, and where the account also holds a standard user license the person stays covered by that license. Verify the assignment terms with your reseller.',
    'Unattended License Compliance':'An interactive sign-in inside the run\'s activity window, or Teams activity that needs a live participant, was recorded on an account whose only substantive license is an unattended/RPA license. That license covers Microsoft 365 in a single device or virtual machine, for robotic process automation only, so it does not cover a person\'s own use of Microsoft 365 -- review whether a standard user subscription is needed for the recorded use. Either signal can also be produced by the automation itself -- an unattended robot can authenticate with this account\'s own credentials, and an automated flow can post Teams messages or create meetings as the account -- so treat the assessment as a prompt to check rather than a settled finding. Microsoft\'s terms do allow an unattended license on a regular user account, so moving it to a dedicated bot or service identity is good practice beside that question, not a breach in itself. Verify the assignment terms with your reseller.',
    'Unattended License':'The account holds an unattended/RPA license (e.g. Microsoft 365 E3 Unattended). Microsoft\'s terms allow an unattended license on a regular user account, so this is an assignment-hygiene review rather than a compliance gap. The restriction is on use: each unattended license covers Microsoft 365 in a single device or virtual machine, for robotic process automation only. Consider moving it to a dedicated bot or service identity -- good practice rather than a requirement, and where the account also holds a standard user license the person stays covered by that license. Verify the assignment terms with your reseller.',
    'Unattended Compliance':'An interactive sign-in inside the run\'s activity window, or Teams activity that needs a live participant, was recorded on an account whose only substantive license is an unattended/RPA license. That license covers Microsoft 365 in a single device or virtual machine, for robotic process automation only, so it does not cover a person\'s own use of Microsoft 365 -- review whether a standard user subscription is needed for the recorded use. Either signal can also be produced by the automation itself -- an unattended robot can authenticate with this account\'s own credentials, and an automated flow can post Teams messages or create meetings as the account -- so treat the assessment as a prompt to check rather than a settled finding. Microsoft\'s terms do allow an unattended license on a regular user account, so moving it to a dedicated bot or service identity is good practice beside that question, not a breach in itself. Verify the assignment terms with your reseller.',
    // New entries added for coverage completion (guide-content-refresh, 2026-07)
    'AI Add-On Overlap':'Teams Premium and Microsoft 365 Copilot are both assigned, and the user organized zero meetings in the reporting period -- Copilot already includes Teams Intelligent Recap, and none of the Premium meeting-organizer features (webinar tools, custom branding) were used. Consider whether the Teams Premium add-on is still needed.',
    'App Arbitrage':'User holds Apps for Enterprise while the tenant still has spare Business-tier seat capacity. Apps for Business covers the same core desktop applications at a lower price, though Shared Computer Activation and a few advanced features differ -- review whether those are relied on before switching.',
    'Bundle Consolidation':'A la carte Office 365 or Microsoft 365, EMS, and Windows Enterprise licenses are assigned separately and together cost more than the equivalent unified E3 or E5 bundle. Consolidating into one suite may be worth considering -- any other paid license this user holds is priced separately and named in the assessment.',
    'Business Downgrade':'Business Standard user shows no desktop Office app usage in the reporting period (web and mobile only). A downgrade to Business Basic may be worth considering -- verify Teams desktop usage separately, since Office app usage alone does not cover it.',
    'Business Premium Inversion':'Business Standard plus standalone Intune, Entra ID P1, or Defender for Business add-ons together cost more than Microsoft 365 Business Premium, which bundles all three natively. Consolidating to Business Premium may reduce cost -- any higher-tier E5-grade security or compliance add-on held alongside remains separate and is not absorbed by this consolidation.',
    'Calling Plan Review':'User holds a Microsoft Calling Plan but recorded zero PSTN calls (or, when PSTN call data was unavailable, zero Teams VoIP/video calls as a fallback proxy) in the reporting window. Review whether the calling plan is still needed before removing it.',
    'Cloud PC Prerequisite':'Windows 365 Enterprise is assigned, but the license stack is missing one or more required prerequisites (Windows 10/11 Enterprise, Microsoft Intune, Entra ID P1). A qualifying bundle (M365 E3, E5, F3, or Business Premium) covers all three, or the missing standalone license(s) can be added individually.',
    'Compliance Coverage Review':'User has Defender for Office 365 or Defender for Endpoint coverage but no advanced Purview compliance capabilities (DLP, Information Protection, eDiscovery Premium, Insider Risk). Consider whether Purview add-ons, or an E5 upgrade for the E5-exclusive workloads, fit the data-handling requirements of this user.',
    'Copilot Active':'Microsoft 365 Copilot license shows activity in at least one app (Teams, Word, Excel, PowerPoint, Outlook, OneNote, Loop, or Chat) in the reporting period. Informational -- monitor adoption depth across more apps to gauge return on the license.',
    'Copilot Prerequisite':'Microsoft 365 Copilot is assigned but no qualifying base license (a paid M365 or O365 plan, Business tier, Education plan, Apps, or standalone Exchange/SharePoint/Teams license) was detected. Consider assigning a qualifying base license, or reallocating the Copilot license to a user who has one.',
    'Copilot Security':'Microsoft Security Copilot is assigned -- a SOC/security-analyst tool billed by Security Compute Units, not a per-user productivity license. Review whether this user actively uses Defender or Sentinel investigations; from August 2026 Microsoft 365 E5 includes Security Copilot natively, so a co-held E5 may make the standalone assignment worth reviewing.',
    'Defender Coverage Review':'User holds two or more standalone Defender add-ons (Endpoint, Office 365, Identity, or Cloud Apps) that a consolidated Defender Suite for the same base license (E3, Business Premium, or F1/F3) would cover at a lower combined cost. Consolidating may be worth considering -- only fires when there is a real, positive cost difference.',
    'E1 to Business Basic':'User holds Office 365 E1 while the tenant is under the 300-seat Business-family cap. Microsoft 365 Business Basic offers equivalent web and mobile capabilities at a lower price -- consider switching.',
    'E3 to Business Premium':'User holds Microsoft 365 E3, uses desktop apps, and the tenant has spare Business-tier seat capacity with a mailbox well within Business Premium capacity. Business Premium includes the same core desktop applications and adds Defender for Business at a lower price, though SharePoint drops from Plan 2 to Plan 1 and a few Intune capabilities added to E3 in 2026 are not included -- review before switching.',
    'E5 Consolidation':'Either the add-on stack was confirmed not to exceed the E5 price, or pricing for one side of the comparison was unavailable and the delta could not be computed. No savings are booked -- consider whether consolidating to a single E5 SKU is worth it for simpler assignment and reduced duplicate-coverage risk.',
    'Entra P2 Downgrade':'Standalone Entra ID P2 is assigned to a non-admin user with no PIM eligibility and no Risk-Based Conditional Access scope. A downgrade to Entra ID P1 may be worth considering -- verify no other admin or PIM dependency exists first.',
    'Entra Suite Overlap':'User holds a combination of Entra ID P2, Entra ID Governance, and/or Entra Suite that overlaps or could consolidate into a single Entra Suite license (or its Step-Up add-on when the current P2 is the only Entra ID P1 source). Review whether consolidating reduces the combined cost.',
    'EXO Plan 2 Review':'Exchange Online Plan 2 is assigned; either mailbox and activity data confirm it is well under the 50 GB Plan 1 limit with no hold or archive, or that data was unavailable this run and needs manual review. A downgrade to Plan 1 may be worth considering.',
    'External Sharing Review':'User shared more than 25 files externally (OneDrive and SharePoint combined) in the reporting period without any Purview compliance capability (DLP, Information Protection) detected. If this volume or data sensitivity warrants compliance controls, adding Purview add-ons may be appropriate.',
    'Frontline Add-On Stacking':'F-series base license plus add-ons together cost as much as or more than a full M365 E3 or Business Premium suite. Upgrading to the bundled suite -- which also removes F-series storage and screen-size restrictions -- may be worth considering; any add-on not covered by the target suite is named separately since it remains a cost on top of it.',
    'Frontline Compliance':'F-series (F1/F3) user shows desktop Office activations on Windows or Mac. F-series licenses only entitle web and mobile apps -- desktop use requires E3, E5, Business Standard/Premium, or a standalone Apps license. Review whether the F-series assignment is still appropriate for this user.',
    'Frontline Review':'Premium suite (E3/E5/Business Premium) user shows only web and mobile activity, with no active archive, multi-device Office activation, or Cloud PC dependency blocking the move. A Frontline (F1/F3) license may cover the same usage at a lower cost -- when a blocker is present instead, the assessment names it and no downgrade is proposed.',
    'Inactive Hold':'Disabled account is on a hold that preserves content. Removing the license alone is not safe -- it starts a 30-day grace period after which mailbox content is permanently deleted. On a qualifying Enterprise, Education, or Government subscription, deleting the account while the hold remains active converts the mailbox to a no-cost Inactive Mailbox; confirm the entitlement and obtain legal or records-owner approval before proceeding.',
    'Intune Compliance Gap':'Devices are enrolled in Intune for this user, but no assigned license carries an Intune entitlement. Consider adding an Intune-bearing license, or review whether the enrollment is still needed -- enrolled devices without entitlement are a licensing compliance exposure, not a savings opportunity.',
    'Intune Review':'Standalone Intune or EMS license is assigned but zero devices are enrolled for this user. If the license is a suite (EMS or EMS E5), removing it also drops its bundled identity and information-protection workloads -- review whether those are still needed before reclaiming; a per-device Intune license with no enrolled device is a more straightforward candidate.',
    'Legacy Service Account':'Account shows email activity via legacy POP3, IMAP4, or SMTP protocols only -- no Outlook Desktop, web, or mobile client in use. A lower-cost Exchange plan (Plan 1, or Kiosk when POP-only) may be a better fit; review holds and retention policies, the archive and the mailbox size first, since not every target supports a litigation hold, an archive or a large mailbox.',
    'Never-Synced Intune Device':'Every device enrolled to this account under a per-device Intune license was provisioned but has never connected since enrollment -- typically a failed delivery or a stuck enrollment. Consider reclaiming the per-device license or investigating why the device never checked in.',
    'OneDrive Kiosk Warning':'Frontline (F1/F3) user is approaching or has reached the 2 GB OneDrive Kiosk storage ceiling. Sync stops once the limit is reached, though existing data is preserved -- restoring a license with OneDrive Plan 1 (1 TB), or migrating files to a shared location, may be worth considering.',
    'Over-Licensed Archive':'Exchange Online Archiving add-on is assigned to a small mailbox with no archive actually provisioned. On a Plan 1-tier mailbox, this add-on is also what authorizes litigation or in-place hold -- confirm no hold applies before treating it as reclaimable; when Exchange Online data was not collected this run, hold status is unverified and the savings figure stays conditional.',
    'PBI PPU Overlap':'User holds the full Power BI Premium Per User SKU alongside Power BI Pro obtained separately or through a suite -- PPU is a superset of Pro. Swapping to the cheaper PPU Add-On (which layers Premium features on top of an included Pro), or removing the redundant Pro, may be worth considering; verify how the license was assigned before changing it.',
    'Power Apps Review':'Power Apps Premium is assigned to an account for which the audit log shows no canvas-app launch, no flow authoring and no Copilot Studio agent interaction or authoring over the audited window, and the customer confirmed that every relevant production environment logs to Purview. The audit does not read model-driven app use or flow runs, so the license may still be in use -- nothing is booked, and any price the card shows is for comparison only. In the Power Platform admin center, download the Power Apps Active users and All licensed users reports, match the account, and check its model-driven apps and the flows that depend on the license before changing it.',
    'Power BI Activity Review':'Author/viewer classification for Power BI Pro holders, based on the tenant\'s Power BI activity log -- available for the last 27 days (Microsoft retains 28 days of that log; the audit stays one day inside it), a much shorter window than the rest of this audit\'s reporting period. An author is never flagged here. A view-only user whose entire view set sits on Fabric F64+ or Premium P capacity may be a candidate for the free Fabric license; a view-only user touching any other content, or holding Premium Per User, cannot move to Fabric (Free) on that evidence.',
    'Power BI Pro Unused':'No Power BI activity was recorded for this account in the collected activity log, which covers the last 27 days (Microsoft retains 28 days of that log; the audit stays one day inside it) -- a shorter window than the rest of this audit, since Power BI activity events are only retained for about that long. Consider whether the license is still needed, or verify recent use in the Power BI admin usage metrics before treating it as unused.',
    'Power BI Viewer on Capacity':'In the collected activity log (the last 27 days; Microsoft retains 28 days of that log and the audit stays one day inside it) this account only viewed Power BI content, and every workspace it viewed sits on Fabric F64+ or Premium P capacity, where view-only users do not need Power BI Pro. This also requires each report\'s underlying semantic model to be hosted on that same capacity, which the activity log cannot show -- confirm that before changing the license. Consider whether this account could move to Fabric (Free).',
    'Power BI Viewer Not Free-Eligible':'This account only viewed Power BI content in the collected activity log (the last 27 days; Microsoft retains 28 days of that log and the audit stays one day inside it), but at least one viewed workspace could not be confirmed as Fabric F64+ or Premium P capacity, so the free license cannot be offered on this evidence. Which paid license the seat keeps depends on the cause, so the card names it per account rather than assuming Power BI Pro. A Premium Per User workspace requires a PPU license for every viewer, so the answer there is PPU rather than Pro and no capacity move changes it while the content stays on PPU. Shared, trial or inactive capacity means Fabric (Free) cannot consume the content at all, and moving that content to qualifying F64+ or Premium P capacity would settle it. The cause is sometimes an evidence gap instead -- the workspace is missing from the tenant workspace inventory, its capacity was not returned by the Power BI admin API, or the view events carried no workspace id at all. The card names the measured cause for this account. Where it is a capacity one, consider whether moving that content to qualifying capacity would let this account move to Fabric (Free). Where it is an evidence gap, the workspace or capacity is worth confirming in the Power BI admin portal before the license question can be settled.',
    'Power BI Pro Overlap':'Standalone Power BI Pro is assigned alongside an E5 suite that already includes Power BI Pro natively. The standalone license appears redundant and may be a candidate for removal.',
    'Power BI PPU Activity Review':'Premium Per User classification for accounts holding that license (or its add-on), based on the tenant\'s Power BI activity log -- available for the last 27 days (Microsoft retains 28 days of that log; the audit stays one day inside it), a much shorter window than the rest of this audit\'s reporting period. The test is a workspace mode, not a role: Premium Per User content requires a Premium Per User license from every consumer, so one successful event in such a workspace, or one the log records no status for, justifies the seat outright and no card is raised for it. An attempt the log records as failed is not use of the product, so it counts towards nothing on these cards. An account whose whole recorded footprint sits outside Premium Per User workspaces is paying the Premium Per User premium for capability it did not use, and the step down to Power BI Pro is the conservative option. An account\'s own personal workspace is the exception: it never sits on shared capacity, and the log records which workspace an operation touched but not which capability it used, so a footprint that never left one is reported as unchecked with no saving booked. Where the account also holds Power BI Pro or the Premium Per User add-on, the licenses it can release are priced together on one card. Workspace capacity mode is read as it stands today, while the events are up to 27 days old, so every such reading is offered for confirmation rather than as a settled fact.',
    'Power BI PPU Unused':'No successful Power BI activity was recorded for this account in the collected activity log, which covers the last 27 days (Microsoft retains 28 days of that log; the audit stays one day inside it) -- a shorter window than the rest of this audit. An attempt the log records as failed is not use, so a seat whose entries all failed reads as unused here. Premium Per User is the most expensive per-user Power BI license, so consider whether it is still needed, or whether a Power BI Pro license would cover occasional use of content on shared capacity. Recent use is worth verifying in the Power BI admin usage metrics before treating the seat as unused.',
    'Power BI PPU to Pro':'Successful Power BI activity was recorded for this account in the collected activity log (the last 27 days; Microsoft retains 28 days of that log and the audit stays one day inside it), but none of it in a Premium Per User workspace. Premium Per User is only required to work in Premium Per User workspaces; on shared capacity a Power BI Pro license is sufficient, and on Fabric F64+ or Premium P capacity an author needs only Pro while a view-only user needs only Fabric (Free). Two things are worth confirming before the seat moves: that no Premium Per User workspace is planned for this account, and that no Premium Per User feature such as a large semantic model or XMLA write access is in use elsewhere. Workspace capacity mode is read as it stands today while the events are up to 27 days old, which is why the reading is offered at Review confidence.',
    'Power BI PPU Unclassified':'Successful Power BI activity was recorded for this account, but at least one workspace it used could not be matched to the tenant workspace inventory, or sits on a capacity the Power BI admin API did not return -- and in one shape the activity events carried no workspace id at all. None of the workspaces that could be read is a Premium Per User workspace, but that is not the same as knowing none of them is: an unread workspace could be exactly the one that justifies the license. So no saving is booked and no verdict is stated. Confirming those workspaces and their capacity in the Power BI admin portal is what would settle the license question.',
    'Power BI PPU Access Review':'This account has an active Power BI Pro license and no Premium Per User license, and the collected activity log (the last 27 days) holds a confirmed event in a workspace that is a Premium Per User workspace today, or a confirmed report view whose data model sits in one. Premium Per User content requires a Premium Per User license from every user, and Power BI Pro alone does not open it. The service offers a trial when such content is opened. The license assignment and the workspace mode are read today while the event is from the period, so a trial or a change in licensing or workspace configuration can explain the activity. Consider checking whether continued access is needed and what entitlement covers it. The estimated compliance cost is the yearly price of the Premium Per User add-on from the price list, for an account that keeps Power BI Pro. It is an estimate for continued access, not proof of a gap, and nothing is counted as a saving. Where the add-on has no price, or another assessment may change the account\'s Power BI Pro license, no cost is stated and no remediation package acts on the finding. An event counts as evidence when the log marks it as successful or records no success status for it. It does not count when the log marks it as failed, or when the recorded status is blank or cannot be read.',
    'Power BI Unlicensed Consumer':'This account acted on Power BI content in one or more workspaces that sit on shared capacity, and it holds no Power BI Pro or Premium Per User license. Microsoft\'s rule is that a free license may consume shared content only from a workspace backed by Fabric F64 or higher, or Premium P capacity, so consuming it without a paid license is a licensing compliance gap rather than a savings opportunity. Authoring -- publishing, sharing or editing -- needs a paid license on any capacity, which is why an authoring account is named as such on its card. Workspaces the tenant inventory could not answer for, personal workspaces, and workspaces already on qualifying capacity are all excluded from the count, so the figure is a floor rather than an estimate. Consider assigning Power BI Pro to the accounts that keep the access, or moving that content to qualifying capacity so view-only users can consume it on Fabric (Free). Guest accounts are deliberately absent from this view and reported as a tenant-level count instead, because a guest\'s Power BI license can be assigned by their home organisation, which this audit cannot see.',
    'Power BI Pro Review':'User holds Power BI Pro (or Premium Per User) in a tenant with Power BI Premium capacity. Report viewers can use the Free license on capacity-backed workspaces, but creators, publishers, and PPU-type workspace users still need Pro or PPU -- review the role this user plays before deciding whether the license is required.',
    'Purview Add-On Review':'Purview Suite for Business (or a Business Premium security add-on) is assigned; whether it earns its cost depends on whether DLP, sensitivity labels, or retention policies are actually deployed tenant-wide -- confirmed-unused, partially measured, and unmeasured runs are each called out separately, since a failed data collection must not be read as a confirmed zero.',
    'Redundant Archive':'Mailbox has both Exchange Online Plan 2 and a standalone Exchange Online Archiving add-on. Plan 2 already includes an auto-expanding archive natively (1.5 TB for user mailboxes), so the standalone add-on may be removable.',
    'Room/Equipment Review':'Room or equipment resource account carries a license other than what a Teams Rooms device or PSTN calling add-on requires. Booking-only resources need no license at all; a Teams Rooms Basic/Pro license applies only when a Teams Rooms device signs in -- review whether the held license(s) match the actual resource type.',
    'Security Gap':'Business Basic or Standard user has no endpoint or email threat protection at all (no Defender for Business, no MDO P1). Options include upgrading to Business Premium, or adding standalone Defender for Business and MDO P1 separately -- Business Premium is the required base for the higher-tier Defender Suite for Business Premium add-on.',
    'Seeded Visio Overlap':'Visio Plan 1 is assigned alongside a Microsoft 365 or Office 365 suite that already seeds the Visio-in-Microsoft-365 web app. Low SharePoint activity suggests the standalone plan may be unused, though actual Visio usage (including diagrams saved to OneDrive) is not captured by the reports this tool collects -- confirm via the Visio activity report before removing.',
    'Stale Activation':'M365 Apps is activated on one or more devices, but shows zero app usage in the reporting period. The activations may be on devices no longer in active use -- when the user remains active elsewhere (email, Teams, OneDrive, SharePoint), that points to stale device activations rather than an unused account.',
    'Stale Intune Device':'No enrolled Intune device on this account has synced within the past 90 days -- some may never have connected at all. Consider whether the devices are still in service -- retiring stale enrollments can free per-device Intune licenses and keeps the compliance picture accurate. Verify with the device owner before retiring anything.',
    'Storage Warning':'The account holds a lot of data (over 10 GB of mail, or over 50 GB in OneDrive) while every measured workload sits below the Low-activity thresholds -- a lot stored, very little touched. This is a data-hygiene observation rather than a licensing finding: no savings are attached, and the card states only the activity that was actually measured. Where that activity is ordinary day-to-day use, confirming with the owner that the stored data is still required and that the storage profile is intentional may be worth doing. Where the only signal is OneDrive sync traffic, which a powered-on device produces without a person, the card says so instead, and points at establishing that someone is still using the account at all. Storage approaching an actual plan ceiling is a separate finding and appears under the Mailbox Storage Warning and OneDrive Storage Warning tiles.',
    'Teams Phone Review':'Teams Phone Standard is assigned but no Microsoft Calling Plan was detected. This is expected if the user relies on Direct Routing, Operator Connect, or Teams Phone Mobile -- when the tenant PSTN call log also shows no calls for this user, review with the Teams administrator whether a phone route is actually configured.',
    'Teams Phone Right-Sizing':'Shared mailbox or room/equipment account holds Teams Phone Standard. A shared mailbox can typically move to the lower-cost Teams Shared Devices license; a Teams Rooms device is not eligible for that swap (Teams Shared Devices is unsupported on Rooms hardware) and should instead be reviewed against Teams Rooms Basic or Pro licensing.',
    'Visio Overlap':'Visio Plan 1 assigned to a user on a suite that already provides the seeded Visio web app, with low measured SharePoint activity. Review whether the standalone desktop-capable plan is still needed, keeping in mind that Visio usage saved to OneDrive is not visible to the reports this tool collects.'
  };
  let html = '<div style="width:100%;text-align:left">';
  html += '<h2 style="color:var(--p-teal);margin-bottom:4px">Assessment Guide</h2>';
  html += '<p style="color:var(--text-dim);font-size:13px;margin-bottom:20px">Understanding tiles, categories, and visual indicators.</p>';
  html += '<div style="background:rgba(61,218,215,.06);border:1px solid rgba(61,218,215,.15);border-radius:8px;padding:12px 16px;margin-bottom:20px;font-size:13px;color:var(--text-secondary);line-height:1.6"><span style="margin-right:6px">\u2139\uFE0F</span>Each user is assigned one primary assessment category, but may appear in multiple tiles. Tiles represent assessment lenses \u2014 A single user can have overlapping findings (e.g., dormant AND holding a duplicate license). Tile counts may therefore overlap and will not sum to the total number of assessed users.</div>';
  html += '<div style="margin-bottom:24px">';
  html += '<h3 style="color:var(--text-dim);font-size:14px;margin-bottom:8px">\uD83D\uDD22 How Tiering Works</h3>';
  html += '<div style="font-size:13px;color:var(--text-secondary);line-height:1.7">';
  html += '<p style="margin:0 0 10px">Every assessment finding is assigned to one of three groups based on the type of action it represents:</p>';
  html += '<p style="margin:0 0 6px"><span style="color:var(--p-teal);font-weight:600">\u2702\uFE0F Immediate optimization:</span> Findings where the full license cost may be reclaimable. These typically involve disabled, dormant, or inactive accounts where the license appears to serve no current purpose.</p>';
  html += '<p style="margin:0 0 6px"><span style="color:#8b7ed8;font-weight:600">\u2696\uFE0F Right-sizing:</span> Findings where a cheaper license may provide equivalent functionality. The user is active but their usage pattern suggests a lighter license could meet their needs, resulting in partial savings.</p>';
  html += '<p style="margin:0 0 10px"><span style="color:#ff9f80;font-weight:600">\u26A0\uFE0F Compliance & review:</span> Findings related to security policy compliance, licensing gaps, or informational observations. These may require additional investment rather than producing savings.</p>';
  html += '<p style="margin:0 0 6px">Each user is assigned one <strong style="color:#ccc">primary category</strong> based on the highest-priority finding. However, a user may have multiple findings across different groups \u2014 for example, a dormant account that is also targeted by Conditional Access policies. All findings are visible when you click on a user, but the primary category determines which tile the user appears under first.</p>';
  html += '</div></div>';
  [1,2,3].forEach(tier => {
    const items = TILES.filter(t => t.tier === tier);
    if (!items.length) return;
    html += '<div style="margin-bottom:20px">';
    html += '<h3 style="color:'+tierColor[tier]+';font-size:15px;margin-bottom:2px"><span style="margin-right:6px">'+tierSymbol[tier]+'</span>'+tierLabel[tier]+'</h3>';
    html += '<p style="color:var(--text-dim);font-size:12px;margin:0 0 10px 16px">'+tierAction[tier]+'</p>';
    html += '<table style="width:100%;border-collapse:collapse;font-size:13px">';
    html += '<tr style="color:var(--text-dim);border-bottom:1px solid var(--overlay-med)"><th style="text-align:left;padding:6px 8px;font-weight:600;width:18%;position:static">Category</th><th style="text-align:left;padding:6px 8px;font-weight:600;width:20%;position:static">What it Detects</th><th style="text-align:left;padding:6px 8px;font-weight:600;width:62%;position:static">Considerations</th></tr>';
    html += '';
    items.forEach(t => {
      // Display rows PR 2: a tile split by tier ('Dormant Accounts (Tier 2)') keeps its guide row through its base label.
      const action = actionMap[t.base || t.label] || t.desc;
      html += '<tr style="border-bottom:1px solid var(--overlay-row)">';
      html += '<td style="padding:6px 8px;white-space:nowrap;color:var(--p-teal)">'+escHtml(t.base || t.label)+'</td>';
      html += '<td style="padding:6px 8px;color:#ccc">'+escHtml(t.desc)+'</td>';
      html += '<td style="padding:6px 8px;color:#999;font-size:12px">'+escHtml(action)+'</td>';
      html += '</tr>';
    });
    html += '</table></div>';
  });
  html += '</div>';
  // Confidence legend. The chips are rendered with the SAME .conf-chip classes the user
  // table and user modal use (confChip()), so the legend cannot drift from the real thing
  // the way a hand-styled swatch would. Wording matches each chip's own hover title.
  html += '<div style="margin-top:24px;padding-top:16px;border-top:1px solid var(--overlay-med)">';
  html += '<h3 style="color:var(--text-dim);font-size:14px;margin-bottom:8px">\uD83C\uDFAF Primary finding confidence</h3>';
  html += '<p style="color:var(--text-dim);font-size:12px;margin:0 0 10px">How firmly the evidence supports the primary category. Each additional finding has its own conditions. A rating does not approve any change. Confidence describes the strength of the evidence, not the size of the amount -- a High-confidence finding can be worth a few euros, and a Review finding can carry a large conditional figure.</p>';
  html += '<table style="width:100%;border-collapse:collapse;font-size:13px">';
  html += '<tr><td style="padding:4px 8px;width:120px"><span class="conf-chip conf-high">High</span></td><td style="padding:4px 8px;color:#999">The data needed to reach the conclusion was collected and agrees. The stated amount can be treated as the expected figure.</td></tr>';
  html += '<tr><td style="padding:4px 8px"><span class="conf-chip conf-medium">Medium</span></td><td style="padding:4px 8px;color:#999">The finding rests on a reasonable but indirect signal -- for example usage reports that cannot see every way a workload is used. Confirm the specific point named in the assessment text before acting.</td></tr>';
  html += '<tr><td style="padding:4px 8px"><span class="conf-chip conf-review">Review</span></td><td style="padding:4px 8px;color:#999">Deliberately hedged: something the assessment depends on could not be verified, or a blocker was found (a legal hold, an archive in use, a dependency). Any amount shown is conditional on clearing what the text names, so verify before acting.</td></tr>';
  html += '</table></div>';
  html += '<div style="margin-top:24px;padding-top:16px;border-top:1px solid var(--overlay-med)">';
  html += '<h3 style="color:var(--text-dim);font-size:14px;margin-bottom:8px">\uD83D\uDD12 Admin Badges</h3>';
  html += '<table style="width:100%;border-collapse:collapse;font-size:13px">';
  html += '<tr><td style="padding:4px 8px;width:120px"><span style="display:inline-block;font-size:9px;font-weight:700;border:1px solid #ff9f80;color:#ff9f80;border-radius:3px;padding:0 3px">admin</span></td><td style="padding:4px 8px;color:#999">High-privilege admin role (Global Admin, Security Admin, Exchange Admin, etc.)</td></tr>';
  html += '<tr><td style="padding:4px 8px"><span style="display:inline-block;font-size:9px;font-weight:700;border:1px solid var(--text-dim);color:var(--text-dim);border-radius:3px;padding:0 3px">admin</span></td><td style="padding:4px 8px;color:#999">Low-privilege admin role (read-only or limited scope).</td></tr>';
  html += '</table></div>';
  html += '<div style="margin-top:24px;padding-top:16px;border-top:1px solid var(--overlay-med)">';
  html += '<h3 style="color:var(--text-dim);font-size:14px;margin-bottom:8px">\uD83D\uDCCA Workload Usage Matrix</h3>';
  html += '<table style="width:100%;border-collapse:collapse;font-size:13px">';
  html += '<tr><td style="padding:4px 8px;width:120px"><span style="display:inline-block;background:rgba(61,218,215,.45);color:var(--p-teal);border-radius:4px;padding:2px 8px;font-size:10px;font-weight:600">High</span></td><td style="padding:4px 8px;color:#999">Provisioned and actively used with high intensity ' + USAGE_PERIOD_TEXT + '.</td></tr>';
  html += '<tr><td style="padding:4px 8px"><span style="display:inline-block;background:rgba(61,218,215,.22);color:var(--p-teal);border-radius:4px;padding:2px 8px;font-size:10px;font-weight:600">Medium</span></td><td style="padding:4px 8px;color:#999">Provisioned and used, but with moderate activity levels.</td></tr>';
  html += '<tr><td style="padding:4px 8px"><span style="display:inline-block;background:rgba(255,209,102,.25);color:#ffd166;border-radius:4px;padding:2px 8px;font-size:10px;font-weight:600">Low</span></td><td style="padding:4px 8px;color:#999">Provisioned with minimal activity detected. Review whether the workload is still needed.</td></tr>';
  html += '<tr><td style="padding:4px 8px"><span style="display:inline-block;background:rgba(255,209,102,.25);color:#ffd166;border-radius:4px;padding:2px 8px;font-size:10px;font-weight:600">Review</span></td><td style="padding:4px 8px;color:#999">Copilot only: use is recorded that does not show whether the paid features are used, or that could not be dated.</td></tr>';
  html += '<tr><td style="padding:4px 8px"><span style="display:inline-block;background:rgba(239,110,167,.25);color:#ef6ea7;border-radius:4px;padding:2px 8px;font-size:10px;font-weight:600">Unused</span></td><td style="padding:4px 8px;color:#999">Provisioned but zero activity ' + USAGE_PERIOD_TEXT + '. License cost with no usage.</td></tr>';
  html += '<tr><td style="padding:4px 8px"><span style="display:inline-block;background:var(--overlay-soft);color:var(--text-dim);border-radius:4px;padding:2px 8px;font-size:10px;font-weight:600">N/A</span></td><td style="padding:4px 8px;color:#999">Workload not provisioned for this user.</td></tr>';
  html += '</table></div>';
  html += '</div>';
  document.getElementById('modal-content').innerHTML = html;
  document.getElementById('modal-overlay').classList.add('open');
}

// ── Init ──────────────────────────────────────────────────────────────────────
renderDashboard();
renderUserTable();
renderSkuChart();
renderCapMatrix();
renderGroupTable();

/* ── Styled tooltips ─────────────────────────────────────────────────────── */
(function(){
  const tip = document.createElement('div');
  tip.className = 'ctip';
  document.body.appendChild(tip);
  let active = null;
  function show(e){
    const el = e.target.closest('[data-tip]');
    if (!el) { hide(); return; }
    if (el === active) return;
    active = el;
    tip.textContent = el.getAttribute('data-tip');
    tip.classList.add('show');
    position(e);
  }
  function position(e){
    const pad = 12;
    let x = e.clientX + pad, y = e.clientY + pad;
    tip.style.left = x + 'px';
    tip.style.top = y + 'px';
    const r = tip.getBoundingClientRect();
    if (r.right > window.innerWidth - pad) x = e.clientX - r.width - pad;
    if (r.bottom > window.innerHeight - pad) y = e.clientY - r.height - pad;
    tip.style.left = x + 'px';
    tip.style.top = y + 'px';
  }
  function hide(){ active = null; tip.classList.remove('show'); }
  document.addEventListener('mousemove', function(e){
    if (active) position(e);
    else show(e);
  });
  document.addEventListener('mouseover', show);
  document.addEventListener('mouseout', function(e){
    if (!e.relatedTarget || !e.relatedTarget.closest || !e.relatedTarget.closest('[data-tip]')) hide();
  });
  /* Convert title attrs to data-tip on KPI tiles (prevents native tooltip) */
  document.querySelectorAll('.kpi[title]').forEach(function(el){
    el.setAttribute('data-tip', el.getAttribute('title'));
    el.removeAttribute('title');
  });
})();
</script>
</body>
</html>
'@

# ── Write output ──────────────────────────────────────────────────────────────
[System.IO.File]::WriteAllText($HtmlOutput, $html, [System.Text.Encoding]::UTF8)
$size = [math]::Round((Get-Item $HtmlOutput).Length / 1KB, 1)
if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
    Write-Verbose -Message ""
    Write-Verbose -Message "  Heatmap dashboard written:"
    Write-Verbose -Message "  $HtmlOutput ($size KB)"
    Write-Verbose -Message ""
    Write-Verbose -Message "  Open in your browser to present to the customer."
} else {
    Write-Host ""
    Write-Host "  Heatmap dashboard written:" -ForegroundColor Green
    Write-Host "  $HtmlOutput ($size KB)" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "  Open in your browser to present to the customer." -ForegroundColor Gray
}
