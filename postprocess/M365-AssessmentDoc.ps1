#Requires -PSEdition Core
<#
.SYNOPSIS
    Generates a branded Word document from M365 License Assessment summary data.
.DESCRIPTION
    Parses the M365_OptimizationSummary*.txt file produced by the LOA script,
    builds a structured JSON payload, and calls generate-report.js (Node.js + docx)
    to produce a professionally formatted .docx report with EASI branding.
.PARAMETER OutputFolder
    Folder containing the LOA output files (summary .txt, CSV).
.PARAMETER WordStyle
    Classic uses the July text cover and shaded tables. Current uses the artwork and contents page.
    An explicit LogoPath selects Current unless WordStyle is specified.
.PARAMETER CustomerName
    Customer name for the cover page.
.PARAMETER SummaryFile
    Specific summary file path. Defaults to the latest in OutputFolder. The dashboard and the SKU inventory are read only from
    the SAME run, beside this file (the same run stamp in the name); a run without one is reported without it.
.EXAMPLE
    .\postprocess\M365-AssessmentDoc.ps1 -OutputFolder .\output -CustomerName "Contoso"
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$OutputFolder,
    [Parameter(Mandatory)][string]$CustomerName,
    [string]$SummaryFile,
    [switch]$UseArchivedHeatmapGrouping,
    [string]$LogoPath,
    [hashtable]$ReportSnapshot,
    [ValidateSet('Classic','Current')][string]$WordStyle = 'Classic'
)

# PowerShell 7.7 or later only (README, Requirements). On .NET 11 a double converts to a decimal exactly, so a money figure
# that passes through a double reads differently below 7.7, and the suite runs on 7.7 alone. First, before anything runs.
if ($PSVersionTable.PSVersion -lt [version]'7.7') {
    throw "M365-AssessmentDoc.ps1 needs PowerShell 7.7 or later, and this is PowerShell $($PSVersionTable.PSVersion). Install PowerShell 7.7 from Microsoft (https://learn.microsoft.com/powershell/scripting/install/installing-powershell-on-windows) and start the script with pwsh, not powershell.exe."
}

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# ── Validate cover image path ────────────────────────────────────────────────
# $LogoPath is passed verbatim to node as --cover and embedded in the docx as the cover
# watermark (the first-page footer artwork, replacing assets\footer-frontpage.jpg) --
# without validation a path like ..\LOA-Connection.json would embed the tenant
# connection config (client ID, cert thumbprint) in a customer-facing document.
if ($LogoPath) {
    if (-not (Test-Path -LiteralPath $LogoPath -PathType Leaf)) {
        Write-Error "Cover image not found: $LogoPath"
        return
    }
    $_logoExt = [System.IO.Path]::GetExtension($LogoPath).ToLowerInvariant()
    if ($_logoExt -notin @('.jpg', '.jpeg', '.png')) {
        Write-Error "Cover image must be a .jpg, .jpeg, or .png file (got '$_logoExt'): $LogoPath"
        return
    }
}

# This script lives in postprocess/; the repository resources it uses (modules, data, assets) are under the repository root.
$repoRoot = Split-Path -Parent $PSScriptRoot
# After node writes the document, Word refreshes and re-saves it (Table of Contents filled,
# Word's own application/author properties) -- optional, watchdog-guarded, never fatal.
Import-Module "$repoRoot\modules\DocxFinalize.psm1" -Force -DisableNameChecking
# Helpers carries the run-identity readers (Resolve-LoaRunCompanion). A caller that already loaded it keeps its own
# instance (and its initialized run logger).
# ConvertTo-StableDecimal reads the dashboard's JSON amounts (doubles) as .NET 10 did, whatever the runtime.
if (-not (Get-Command Resolve-LoaRunCompanion -ErrorAction SilentlyContinue) -or
    -not (Get-Command ConvertTo-StableDecimal -ErrorAction SilentlyContinue)) {
    Import-Module "$repoRoot\modules\Helpers.psm1" -DisableNameChecking
}

# ── Resolve summary file ─────────────────────────────────────────────────────
if (-not $SummaryFile) {
    $candidates = @(Get-ChildItem -LiteralPath $OutputFolder -Filter 'M365_OptimizationSummary_*.txt' |
        Sort-Object LastWriteTime -Descending)
    if ($candidates.Count -eq 0) {
        Write-Error "No M365_OptimizationSummary_*.txt found in $OutputFolder"
        return
    }
    $SummaryFile = $candidates[0].FullName
}
if (-not (Test-Path -LiteralPath $SummaryFile -PathType Leaf)) {
    Write-Error "Summary file not found: $SummaryFile"
    return
}

# The other inputs belong to the SAME run as the chosen summary: an exact file name beside it, never the newest heatmap or
# SKU inventory of a folder that may hold other runs (or another customer's). A missing one leaves its section out.
$runStamp = Get-LoaRunStamp -Path $SummaryFile

Write-Host "Parsing: $SummaryFile" -ForegroundColor Cyan
if ($runStamp) { Write-Host "Run timestamp: $runStamp" -ForegroundColor DarkGray }
else { Write-Host "The summary name carries no run stamp: no dashboard or SKU inventory is paired with it" -ForegroundColor DarkGray }
$lines = Get-Content -LiteralPath $SummaryFile -Encoding UTF8

# ── Helper: extract value after colon ────────────────────────────────────────
function Get-LineValue([string]$line) {
    $idx = $line.IndexOf(':')
    if ($idx -ge 0) { return $line.Substring($idx + 1).Trim() }
    return $line.Trim()
}

# ── Helper: extract euro amount from a line ──────────────────────────────────
function Get-EuroAmount([string]$line) {
    if ($line -match '[^\d](\d{1,3}(?:\.\d{3})*(?:,\d+)?)\s*/yr') {
        return $Matches[1]
    }
    if ($line -match ':\s*[^€]*€([\d.,]+)') {
        return '€' + $Matches[1]
    }
    if ($line -match '€([\d.,]+)') {
        return '€' + $Matches[1]
    }
    return ''
}

# ── Helper: extract count in parentheses ─────────────────────────────────────
function Get-Count([string]$line) {
    # Prefer 'primary' count (matches heatmap tile logic) over 'flagged' count
    if ($line -match '(\d+)\s+primary') {
        return $Matches[1]
    }
    if ($line -match '\((\d+)\s+(?:flagged|users?)') {
        return $Matches[1]
    }
    if ($line -match '\((\d+)\s') {
        return $Matches[1]
    }
    return ''
}

# ── Helper: a money string of the summary or the heatmap as a decimal ────────
# Display rows PR 2: the reconciliation below adds the SERIALIZED item amounts, the strings the report prints, so it
# proves what a reader will add up. Both spellings the outputs use are read: '1.234,56' (nl-BE / de-DE, the .txt on
# the owner's machine and every heatmap-built item) and '1,234.56' (en-US); a euro sign and a '/yr' suffix are
# stripped. The amounts are two-decimal by construction (N2), so the decimal separator is never ambiguous. Anything
# else -- '--', an em dash, '' -- is $null: a count-only row, never zero money.
function ConvertTo-LoaWordAmount([string]$Text) {
    # Group separators of every culture the .txt may be written in are dropped first: '.' / ',' (nl-BE, en-US), a no-break
    # or narrow no-break space (fr-BE, fr-FR) and an apostrophe (de-CH); the last '.' or ',' followed by two digits is
    # then the decimal separator (Fable review of PR 2).
    # U+066B is the Arabic decimal separator; U+066C, U+2E41 and U+060C group digits in other cultures.
    $t = ("$Text" -replace '[\u20AC\s\u00A0\u202F''\u2019\u066C\u2E41\u060C]', '' -replace '\u066B', '.' -replace '/yr$', '').Trim()
    if ($t -match '^-?[\d.]+,\d{1,2}$') { $t = $t -replace '\.', '' -replace ',', '.' }
    elseif ($t -match '^-?[\d,]+\.\d{1,2}$') { $t = $t -replace ',', '' }
    # A culture that writes ',' both between groups and before the decimals: the last one is the decimal separator.
    elseif ($t -match '^-?\d{1,3}(?:,\d{3})*,\d{1,2}$') { $t = ($t -replace ',(?=\d{1,2}$)', '.') -replace ',', '' }
    elseif ($t -notmatch '^-?\d+$') { return $null }
    $v = [decimal]0
    if ([decimal]::TryParse($t, [System.Globalization.NumberStyles]::Number, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$v)) { return $v }
    return $null
}

# One complete amount as any producer culture .NET knows writes it: digits grouped in threes (or Indian style, twos before
# the last three) with '.', ',', an apostrophe, a (narrow) no-break space or an Arabic or Adlam separator, or not grouped
# at all, and at most two decimals. A reader matches the whole token or nothing: a pattern that stops at the first
# separator it does not know turns a six-figure amount into its first three digits. WordMoney.Tests.ps1 checks it
# against every culture on the machine, for amounts that are not negative: no figure read here is, and a culture that writes
# the minus sign as U+2212 would have such an amount rejected whole.
$loaGroup = '[.,''\u2019\u00A0\u202F\u066C\u2E41\u060C]'
$loaAmount = '-?(?:\d{1,3}(?:' + $loaGroup + '\d{3})+|\d{1,2}(?:' + $loaGroup + '\d{2})*' + $loaGroup + '\d{3}|\d+)(?:[.,\u066B]\d{1,2})?'

# ── Reconciliation of the three tier tables (display rows PR 2) ──────────────
# Owner decision 2026-11-09 and the PR 2 plan: "Category savings and savings from other findings on review-only
# accounts add up to each section's subtotal." Each section's item amounts (count-only rows aside; the residual item
# included once) must equal its subtotal to the cent: Tier 1 and Tier 2 their 'Tier N Subtotal' lines, Other the
# 'Other savings' line (absent = 0, the .txt omits it at zero). Returns the problems found; an empty list reconciles.
# The messages name sections and amounts, never an account.
function Test-LoaWordReconciliation {
    param([Parameter(Mandatory)][hashtable]$Result)
    $problems = [System.Collections.Generic.List[string]]::new()
    $sections = @(
        @{ Key = 'tier1'; Name = 'Tier 1'; Subtotal = "$($Result.tier1.subtotal)" }
        @{ Key = 'tier2'; Name = 'Tier 2'; Subtotal = "$($Result.tier2.subtotal)" }
        @{ Key = 'other'; Name = 'Other'; Subtotal = "$($Result.otherSavings)" }
    )
    foreach ($s in $sections) {
        [decimal]$sum = 0
        $residuals = 0
        foreach ($it in @($Result[$s.Key].items)) {
            if ($null -eq $it) { continue }
            # Items are hashtables whose optional flags may be absent (a .txt item carries none): read them by key, which
            # StrictMode allows on a missing key, instead of by member, which it refuses.
            $flag = { param($name) if ($it -is [System.Collections.IDictionary]) { $it[$name] } elseif ($it.PSObject.Properties[$name]) { $it.$name } else { $null } }
            if (& $flag 'residual') { $residuals++ }
            if (& $flag 'countOnly') { continue }
            $a = ConvertTo-LoaWordAmount "$(& $flag 'amount')"
            if ($null -eq $a) { $problems.Add("$($s.Name) has a row without an amount ('$(& $flag 'category')')"); continue }
            $sum += $a
        }
        if ($residuals -gt 1) { $problems.Add("$($s.Name) lists the residual $residuals times") }
        $sub = if ($s.Key -eq 'other' -and [string]::IsNullOrWhiteSpace($s.Subtotal)) { [decimal]0 } else { ConvertTo-LoaWordAmount $s.Subtotal }
        if ($null -eq $sub) { $problems.Add("$($s.Name) has no subtotal to reconcile against"); continue }
        if ($sum -ne $sub) { $problems.Add("$($s.Name) rows add up to $($sum.ToString('0.00', [System.Globalization.CultureInfo]::InvariantCulture)), its subtotal is $($sub.ToString('0.00', [System.Globalization.CultureInfo]::InvariantCulture))") }
    }
    return , $problems
}

# ── Parse structured sections ────────────────────────────────────────────────
$result = @{
    customerName         = $CustomerName
    reportDate           = ''
    tenantId             = ''
    totalAnnualSpend     = ''
    optimizationPotential = ''
    # Fix wave 1 (FIX 1): the .txt-parsed exact-cents value, kept separate from
    # optimizationPotential (below) which the heatmap KPI override (whole euros) overwrites
    # -- the reconciliation line's RHS must equal the sum of its four named parts exactly,
    # which only the .txt-parsed figure does.
    optimizationPotentialExact = ''
    optimizationPct      = ''
    complianceCost       = ''
    # The headline amounts as numbers, filled from this run's own files after the dashboard read below: $null = no
    # source states the figure exactly, 0 = a measured zero.
    totalAnnualSpendAmount      = $null
    optimizationPotentialAmount = $null
    complianceCostAmount        = $null
    complianceCostUnavailable   = $false
    tier1                = @{ items = @(); subtotal = '' }
    tier2                = @{ items = @(); subtotal = '' }
    # Display rows PR 2: the Tier 3 rows and their residual, with OTHER SAVINGS as the subtotal (never an item);
    # otherSavings keeps its own meaning for the reconciliation line. reconciled turns true only after all three
    # sections add up to their subtotals (Test-LoaWordReconciliation below), and switches the report's copy.
    other                = @{ items = @(); subtotal = '' }
    otherSavings         = ''
    reconciled           = $false
    poolWaste            = @{ items = @(); total = '' }
    # Teams Rooms Pro -> Basic (the TENANT RIGHT-SIZING block of the .txt): $null until that block is parsed, so a
    # tenant without it serialises to a JSON null and the report renders no section (an empty object would be truthy).
    tenantRightSizing    = $null
    # Spend counted, not assessed (the SPEND COUNTED, NOT ASSESSED block of the .txt): $null until a line of that
    # block is parsed, so a tenant without it serialises to a JSON null and the report renders no section.
    # Shape once parsed: items = @{ name; units; amount }, total, dynamics = @{ accounts; amount } or $null.
    spendNotAssessed     = $null
    accountFlags         = @()
    activityFlags        = @()
    quickWins            = @()
    rightSizing          = @()
    compliance           = @()
    copilot              = @{ totalHolders = 0; activeCount = 0; watchlistCount = 0; reclaimCount = 0; items = @() }
    cloudPc              = @()
    subscriptionAlerts   = @()
    departments          = @()
    recDistribution      = @()
}

$currentSection = ''
# Display rows PR 2: a .txt written since PR #402 always carries the detail-view heading after the Tier 2 subtotal
# (Get-LoaTierDisplayTable prints it whatever the views hold), and none written before it does. That heading, not the
# optional residual line (absent whenever the residual is zero), is what marks the .txt as one whose rows must add up.
$txtModern = $false
# Where the tier items come from: 'text' (this parse), 'heatmap-modern' (tiles with a kind) or 'heatmap-legacy'.
$wordItemsSource = 'text'
# A modern heatmap whose tiles lack a field: recorded inside the heatmap read and thrown after it, so the try/catch
# around that read can never downgrade it to a warning.
$heatmapTileError = $null
# The Tier 2 label expansion the amount rows below apply inline, for the count-only review rows (display rows PR 2).
# KEEP IN SYNC with the -replace chain in the 'TIER2' handler.
$expandTier2Label = {
    param([string]$Label)
    $Label -replace '\bBiz\b', 'Business' -replace '\bO365\b', 'Office 365' -replace '\bEXO\b', 'Exchange Online' -replace '\bPBI\b', 'Power BI' -replace '\bPPU\b', 'Premium Per User' -replace 'F-License', 'Frontline License' -replace 'No Audio Conf\.', 'No Audio Conferencing'
}

for ($i = 0; $i -lt $lines.Count; $i++) {
    $line = $lines[$i]
    $trimmed = $line.Trim()

    # Report date (line 2)
    if ($i -eq 1 -and $trimmed -match '^\d{4}-\d{2}-\d{2}$') {
        $result.reportDate = $trimmed
        continue
    }

    # Tenant ID
    if ($trimmed -match '^Tenant:\s*(.+)') {
        $result.tenantId = $Matches[1]
        continue
    }

    # Section headers (ALL CAPS followed by colon or specific patterns)
    if ($trimmed -match '^EXECUTIVE FINANCIAL SUMMARY') { $currentSection = 'EXEC'; continue }
    if ($trimmed -match '^COST ANALYSIS') { $currentSection = 'COST'; continue }
    if ($trimmed -match '^QUICK WINS:') { $currentSection = 'QUICKWINS'; continue }
    if ($trimmed -match '^ACCOUNT & ROLE FLAGS:') { $currentSection = 'ACCOUNT'; continue }
    if ($trimmed -match '^ACTIVITY-BASED FLAGS:') { $currentSection = 'ACTIVITY'; continue }
    if ($trimmed -match '^RIGHT-SIZING OPPORTUNITIES:') { $currentSection = 'RIGHTSIZE'; continue }
    if ($trimmed -match '^PRODUCT-SPECIFIC FLAGS:') { $currentSection = 'PRODUCT'; continue }
    if ($trimmed -match '^COPILOT RECLAIM PIPELINE:') { $currentSection = 'COPILOT'; continue }
    if ($trimmed -match '^CLOUD PC UTILIZATION:') { $currentSection = 'CLOUDPC'; continue }
    if ($trimmed -match '^LICENSING COMPLIANCE\s*\(') { $currentSection = 'COMPLIANCE'; continue }
    if ($trimmed -match '^DATA QUALITY:') { $currentSection = 'DATAQUALITY'; continue }
    if ($trimmed -match '^SUBSCRIPTION WARNINGS') { $currentSection = 'SUBALERTS'; continue }
    # accepts the pre-rename heading too -- AssessmentDoc can be re-run on old output folders
    if ($trimmed -match '^(RECOMMENDATION|ASSESSMENT) DISTRIBUTION:') { $currentSection = 'RECDIST'; continue }
    if ($trimmed -match '^GROUP-BASED LICENSING') { $currentSection = 'GROUPS'; continue }
    if ($trimmed -match '^RUNTIME MAPPING') { $currentSection = 'MAPPING'; continue }
    if ($trimmed -match '^SECURITY & COMPLIANCE UPSELL') { $currentSection = 'UPSELL'; continue }
    if ($trimmed -eq '================================================================') { continue }
    if ($trimmed -match '^─{4,}') { continue }
    if ($trimmed -eq '' -or $trimmed -match '^NOTE:') { continue }
    # The detail views (display rows PR 2): labelled, non-additive slices of money booked on other rows. Neither the
    # heading nor any '[view]' line is ever an item of any table; the heading marks the .txt as modern.
    if ($trimmed -match '^Detail views -- overlap with totals; do not add:?$') { $txtModern = $true; continue }
    if ($trimmed -match '^\[view\]') { continue }

    switch ($currentSection) {
        'EXEC' {
            if ($trimmed -match ('Total Annual M365 Spend\s*:\s*(\u20AC' + $loaAmount + ')(?:/yr)?\s*(?:\(.*)?$')) {
                $result.totalAnnualSpend = $Matches[1]
            }
            if ($trimmed -match ('^Estimated Annual Compliance Cost\s*:\s*(\u20AC' + $loaAmount + ')(?:/yr)?\s*(?:\(.*)?$')) {
                $result.complianceCost = $Matches[1] + '/yr'
            }
            if ($trimmed -match ('Estimated Optimization Potential\s*:\s*(\u20AC' + $loaAmount + ')\s*\((.+?)\)')) {
                $result.optimizationPotential = $Matches[1]
                # Fix wave 1 (FIX 1): seed the exact-cents twin from the same capture, before
                # the heatmap KPI override (below) can overwrite optimizationPotential with a
                # whole-euro figure -- this field is never touched by that override.
                $result.optimizationPotentialExact = $Matches[1]
                $result.optimizationPct = $Matches[2]
            }
            # "Other savings" (Task A5) is appended after the Tier 2 Subtotal line, which
            # already flips $currentSection to 'EXEC' on the line before this one is read --
            # so this line is genuinely processed here, not under 'TIER2'. Adding this check
            # to 'TIER2' instead would require the Subtotal handler to delay its own section
            # flip, and this exact line also matches 'TIER2''s generic ':\s*€' item capture,
            # which would swallow it as a bogus extra Tier 2 row. 'EXEC' has no such catch-all.
            if ($trimmed -match 'Other savings [^:]*:\s*(.+?)/yr') {
                $result.otherSavings = $Matches[1].Trim()
            }
            # Tenant-level Teams Rooms Pro -> Basic right-sizing: its block is emitted AFTER the pool block, so the
            # Pool-waste-total handler (or the Tier 2 subtotal, with no pool) has already flipped the section back to
            # 'EXEC' by this line; 'EXEC' has no ':\s*€' catch-all to swallow it as a bogus Tier row, and the
            # block's Note line is skipped at the top of the loop by its "Note:" prefix.
            if ($trimmed -match ('^Teams Rooms Pro to Basic:\s*(\d+) of (\d+) rooms -- \u20AC(' + $loaAmount + ')/yr')) {
                $result.tenantRightSizing = @{ rooms = $Matches[1]; proRooms = $Matches[2]; amount = '€' + $Matches[3] }
            }
            # Spend counted, not assessed: the block follows the Rooms block (or the pool block, or the Tier 2 lines)
            # in the EXEC section. Three line shapes, each matched on the whole trimmed line and each ending the
            # iteration so a subscription's own NAME can never reach the section switches below; the block's header
            # and its Note line carry no amount and are skipped (the Note by the top-of-loop "Note:" rule).
            if ($trimmed -match ('^(.+?):\s*(\d+) unit\(s\) -- \u20AC(' + $loaAmount + ')/yr')) {
                if ($null -eq $result.spendNotAssessed) { $result.spendNotAssessed = @{ items = @(); total = ''; dynamics = $null; dynamicsClaimed = $null } }
                $result.spendNotAssessed.items += @{ name = $Matches[1].Trim(); units = $Matches[2]; amount = '€' + $Matches[3] }
                continue
            }
            if ($trimmed -match ('^Tenant-level subscriptions total\s*:\s*\u20AC(' + $loaAmount + ')/yr')) {
                if ($null -eq $result.spendNotAssessed) { $result.spendNotAssessed = @{ items = @(); total = ''; dynamics = $null; dynamicsClaimed = $null } }
                $result.spendNotAssessed.total = '€' + $Matches[1]
                continue
            }
            if ($trimmed -match ('^Dynamics 365 user licences:\s*(\d+) account\(s\) -- \u20AC(' + $loaAmount + ')/yr')) {
                if ($null -eq $result.spendNotAssessed) { $result.spendNotAssessed = @{ items = @(); total = ''; dynamics = $null; dynamicsClaimed = $null } }
                $result.spendNotAssessed.dynamics = @{ accounts = $Matches[1]; amount = '€' + $Matches[2] }
                continue
            }
            # The part of that Dynamics spend a whole-account removal BOOKS (the second owner decision of 2026-10-12): a line of its own, read by its
            # own anchored pattern, so the line above keeps parsing the COUNTED amount and no pattern ever reads a wording tail. "licences booked for
            # removal:" can never match the pattern above, which needs the colon right after "licences". Absent when nothing is booked: the key
            # stays $null and the report renders the section as it always did.
            if ($trimmed -match ('^Dynamics 365 user licences booked for removal:\s*(\d+) account\(s\) -- \u20AC(' + $loaAmount + ')/yr')) {
                if ($null -eq $result.spendNotAssessed) { $result.spendNotAssessed = @{ items = @(); total = ''; dynamics = $null; dynamicsClaimed = $null } }
                $result.spendNotAssessed.dynamicsClaimed = @{ accounts = $Matches[1]; amount = ([string][char]0x20AC) + $Matches[2] }
                continue
            }
            # Tier 1 items
            if ($trimmed -match 'TIER 1') { $currentSection = 'TIER1'; continue }
            if ($trimmed -match 'TIER 2') { $currentSection = 'TIER2'; continue }
            if ($trimmed -match 'UNASSIGNED LICENSES') { $currentSection = 'UNASSIGNED'; continue }
            if ($trimmed -match 'TENANT POOL') { $currentSection = 'POOL'; continue }
        }
        'TIER1' {
            if ($trimmed -match 'Tier 1 Subtotal\s*:\s*(.+?)\s*\(') {
                $result.tier1.subtotal = $Matches[1]
                $currentSection = 'EXEC'
                continue
            }
            if ($trimmed -match 'TIER 2') { $currentSection = 'TIER2'; continue }
            if ($trimmed -match 'UNASSIGNED') { $currentSection = 'UNASSIGNED'; continue }
            # The residual line (owner decision 2026-11-09) adds to the subtotal: the money of this tier's review-only
            # accounts, counted once. Display rows PR 2 restores it as an additive item, marked so the report labels
            # its account count an overlapping subset.
            if ($trimmed -match '^Savings from other findings on review-only accounts\s*:\s*(\u20AC-?\d[\d.,''\u2019\u00A0\u202F\u066B\u066C\u2E41\u060C]*)') {
                $result.tier1.items += @{ category = 'Savings from other findings on review-only accounts'; amount = $Matches[1]; count = (Get-Count $trimmed); residual = $true }
                continue
            }
            # A review row with no amount ("<label> : N accounts (review -- ...)" or the review-and-carriers form) stays in
            # the table as a count, as the heatmap path keeps a review tile (display rows PR 2: review counts are kept,
            # zero-money reviews included). A row counting only carriers booked elsewhere is no item, as on the heatmap.
            if ($trimmed -match '^(.+?)\s+:\s+(\d+) accounts \((?:review --|review-only accounts and carriers)') {
                $result.tier1.items += @{ category = $Matches[1].Trim(); amount = '--'; count = $Matches[2]; countOnly = $true }
                continue
            }
            if ($trimmed -match ':\s*€' -and $trimmed -notmatch 'advisory') {
                $parts = $trimmed -split '\s*:\s*', 2
                $cat = $parts[0].Trim()
                $amt = ''
                $cnt = ''
                if ($parts.Count -gt 1) {
                    $amt = if ($parts[1] -match '(\u20AC-?\d[\d.,''\u2019\u00A0\u202F\u066B\u066C\u2E41\u060C]*)') { $Matches[1] } else { '' }
                    $cnt = Get-Count $parts[1]
                }
                # A zero row is dropped whatever culture wrote it ('0,00' and '0.00' alike).
                if ((ConvertTo-LoaWordAmount $amt) -ne 0) {
                    $result.tier1.items += @{ category = $cat; amount = $amt; count = $cnt }
                }
            }
        }
        'TIER2' {
            if ($trimmed -match 'Tier 2 Subtotal\s*:\s*(.+?)\s*\(') {
                $result.tier2.subtotal = $Matches[1]
                # Display rows PR 2: what follows the Tier 2 subtotal is the detail views (skipped at the top of the
                # loop), then the Other rows and their residual, then the Other savings total: the OTHER section.
                $currentSection = 'OTHER'
                continue
            }
            if ($trimmed -match 'TENANT POOL') { $currentSection = 'POOL'; continue }
            if ($trimmed -match '^Savings from other findings on review-only accounts\s*:\s*(\u20AC-?\d[\d.,''\u2019\u00A0\u202F\u066B\u066C\u2E41\u060C]*)') {
                $result.tier2.items += @{ category = 'Savings from other findings on review-only accounts'; amount = $Matches[1]; count = (Get-Count $trimmed); residual = $true }
                continue
            }
            if ($trimmed -match '^(.+?)\s+:\s+(\d+) accounts \((?:review --|review-only accounts and carriers)') {
                $result.tier2.items += @{ category = (& $expandTier2Label $Matches[1].Trim()); amount = '--'; count = $Matches[2]; countOnly = $true }
                continue
            }
            if ($trimmed -match ':\s*€') {
                $parts = $trimmed -split '\s*:\s*', 2
                $cat = $parts[0].Trim()
                # Expand abbreviations for customer-facing report
                $cat = $cat -replace '\bBiz\b', 'Business' `
                            -replace '\bO365\b', 'Office 365' `
                            -replace '\bEXO\b', 'Exchange Online' `
                            -replace '\bPBI\b', 'Power BI' `
                            -replace '\bPPU\b', 'Premium Per User' `
                            -replace 'F-License', 'Frontline License' `
                            -replace 'No Audio Conf\.', 'No Audio Conferencing'
                $amt = ''
                $cnt = ''
                if ($parts.Count -gt 1) {
                    $amt = if ($parts[1] -match '(\u20AC-?\d[\d.,''\u2019\u00A0\u202F\u066B\u066C\u2E41\u060C]*)') { $Matches[1] } else { '' }
                    $cnt = Get-Count $parts[1]
                }
                if ((ConvertTo-LoaWordAmount $amt) -ne 0) {
                    $result.tier2.items += @{ category = $cat; amount = $amt; count = $cnt }
                }
            }
        }
        'OTHER' {
            # Display rows PR 2: the Tier 3 rows (a category row with an amount, the residual line) become the Other
            # table's items; the Other savings line closes the section and is stored as its subtotal only, never as an
            # item. A count-only review line ("<category> : N accounts (review -- ...)") is no item, as in the tier
            # sections. Any other line (the pool block, the Rooms block, a spend line -- e.g. when Other savings is zero
            # and its line is omitted) ends the section and is handed back, unread, to the EXEC handler.
            if ($trimmed -match '^Other savings [^:]*:\s*(.+?)/yr') {
                $result.otherSavings = $Matches[1].Trim()
                $result.other.subtotal = $result.otherSavings
                $currentSection = 'EXEC'
                continue
            }
            if ($trimmed -match '^Savings from other findings on review-only accounts\s*:\s*(\u20AC-?\d[\d.,''\u2019\u00A0\u202F\u066B\u066C\u2E41\u060C]*)') {
                $result.other.items += @{ category = 'Savings from other findings on review-only accounts'; amount = $Matches[1]; count = (Get-Count $trimmed); residual = $true }
                continue
            }
            if ($trimmed -match '^(.+?)\s+:\s+(\u20AC-?\d[\d.,''\u2019\u00A0\u202F\u066B\u066C\u2E41\u060C]*)\s+\((\d+) accounts\)$') {
                $result.other.items += @{ category = $Matches[1].Trim(); amount = $Matches[2]; count = $Matches[3] }
                continue
            }
            if ($trimmed -match '^(.+?)\s+:\s+(\d+) accounts \((?:review --|review-only accounts and carriers)') {
                $result.other.items += @{ category = $Matches[1].Trim(); amount = '--'; count = $Matches[2]; countOnly = $true }
                continue
            }
            if ($trimmed -match '^.+?\s+:\s+\d+ accounts \(') { continue }
            $currentSection = 'EXEC'
            $i--
            continue
        }
        'UNASSIGNED' {
            if ($trimmed -match 'TIER 2') { $currentSection = 'TIER2'; continue }
            if ($trimmed -match 'TENANT POOL') { $currentSection = 'POOL'; continue }
        }
        'POOL' {
            if ($trimmed -match 'Pool waste total\s*:\s*(.+?)\s*\(') {
                $result.poolWaste.total = $Matches[1]
                $currentSection = 'EXEC'
                continue
            }
            if ($trimmed -match ('^(?<sku>.+?):\s*(?<paid>\d+)/(?<total>\d+)\s+unassigned(?:\s+paid,\s+(?<inAll>\d+)\s+unassigned\s+in\s+all)?.*?\u20AC(?<amount>' + $loaAmount + ')/yr')) {
                # A line that counts only the seats shown to be paid reads "3 paid of 8 / 25".
                $result.poolWaste.items += @{
                    sku   = $Matches['sku'].Trim()
                    seats = if ($Matches.ContainsKey('inAll')) { "$($Matches['paid']) paid of $($Matches['inAll']) / $($Matches['total'])" } else { "$($Matches['paid'])/$($Matches['total'])" }
                    amount = '€' + $Matches['amount']
                }
            }
        }
        'COST' {
            if ($trimmed -match 'Cost by Department') {
                $currentSection = 'DEPARTMENTS'
                continue
            }
        }
        'DEPARTMENTS' {
            if ($trimmed -match ('^(.+?):\s*(\d+)\s+users?,\s*\u20AC(' + $loaAmount + ')/yr')) {
                $result.departments += @{
                    name  = $Matches[1].Trim()
                    users = $Matches[2]
                    cost  = '€' + $Matches[3]
                }
            }
        }
        'QUICKWINS' {
            if ($trimmed -match ':\s*\d+') {
                $parts = $trimmed -split '\s*:\s*', 2
                if ($parts.Count -eq 2) {
                    $val = ($parts[1] -split '←')[0].Trim()
                    if ($val -ne '0') {
                        $result.quickWins += @(, @($parts[0].Trim(), $val))
                    }
                }
            }
        }
        'ACCOUNT' {
            if ($trimmed -match ':\s*\d+') {
                $parts = $trimmed -split '\s*:\s*', 2
                if ($parts.Count -eq 2) {
                    $val = ($parts[1] -split '←')[0].Trim()
                    if ($val -ne '0') {
                        $result.accountFlags += @(, @($parts[0].Trim(), $val))
                    }
                }
            }
        }
        'ACTIVITY' {
            if ($trimmed -match ':\s*\d+') {
                $parts = $trimmed -split '\s*:\s*', 2
                if ($parts.Count -eq 2) {
                    $val = ($parts[1] -split '←')[0].Trim()
                    if ($val -ne '0') {
                        $result.activityFlags += @(, @($parts[0].Trim(), $val))
                    }
                }
            }
        }
        'RIGHTSIZE' {
            if ($trimmed -match ':\s*\d+') {
                $parts = $trimmed -split '\s*:\s*', 2
                if ($parts.Count -eq 2) {
                    $val = ($parts[1] -split '←')[0].Trim()
                    if ($val -ne '0') {
                        $result.rightSizing += @(, @($parts[0].Trim(), $val))
                    }
                }
            }
        }
        'COMPLIANCE' {
            if ($trimmed -match ':\s*\d+') {
                $parts = $trimmed -split '\s*:\s*', 2
                if ($parts.Count -eq 2) {
                    $val = ($parts[1] -split '←')[0].Trim()
                    # Skip zero-count items
                    if ($val -ne '0') {
                        $result.compliance += @(, @($parts[0].Trim(), $val))
                    }
                }
            }
        }
        'COPILOT' {
            if ($trimmed -match 'Total Copilot license holders\s*:\s*(\d+)') {
                $result.copilot.totalHolders = [int]$Matches[1]
            }
            # The state line of the audit-log twin ("+-- Audit log : measured in the last 90 days" or "... : observed (period incomplete)") holds WORDS after
            # its colon, which the numeric tree pattern below can never match, so an explicit branch reads it first and keeps its value verbatim (PR 3, review
            # finding R6). The tree pattern accepts the box-drawing tree of older runs and the ASCII "+--" tree SummaryEngine writes; until PR 3 only the first
            # form matched, so every Copilot pipeline line was dropped from the Word table and the three counts came from the heatmap override alone.
            if ($trimmed -match '^(?:[├└─]+|\+--)\s*Audit log\s*:\s*(.+)$') {
                $result.copilot.items += @(, @('Audit log', $Matches[1].Trim()))
            } elseif ($trimmed -match '(?:[├└─]+|\+--)\s*(.+?)\s*:\s*(\d+)') {
                $label = $Matches[1].Trim()
                $count = $Matches[2]
                $note = ''
                if ($trimmed -match '(?:←|<-)\s*(.+)') { $note = $Matches[1].Trim() }
                $result.copilot.items += @(, @($label, "$count — $note".Trim(' — ')))
                # Extract numeric counts for metrics
                if ($label -match 'KEEP.*active') { $result.copilot.activeCount = [int]$count }
                if ($label -match 'WATCHLIST') { $result.copilot.watchlistCount = [int]$count }
                if ($label -match 'RECLAIM') { $result.copilot.reclaimCount = [int]$count }
            }
            # Dual pattern (PR #85 precedent): 'Watchlist at-risk' matches pre-v0.9.64
            # .txt outputs on re-runs of old folders; 'Watchlist \(at risk\)' matches the
            # current count-only wording (the euro figure was dropped from that line --
            # it was always another finding's money). Anchored at the line start (PR 3): the
            # tree line "+-- WATCHLIST (at risk)" holds the same words and, unanchored, was
            # read a second time with the whole "+-- WATCHLIST (at risk)" text as its label.
            if ($trimmed -match '^(Reclaim savings|Watchlist at-risk|Watchlist \(at risk\))') {
                $parts = $trimmed -split '\s*:\s*', 2
                if ($parts.Count -eq 2) {
                    $result.copilot.items += @(, @($parts[0].Trim(), ($parts[1] -split '←|<-')[0].Trim()))
                }
            }
        }
        'CLOUDPC' {
            # Only capture actual Cloud PC items — the summary groups other product flags here
            if ($trimmed -match 'Cloud PC' -and $trimmed -match ':\s*\d+') {
                $parts = $trimmed -split '\s*:\s*', 2
                if ($parts.Count -eq 2) {
                    $val = ($parts[1] -split '←')[0].Trim()
                    if ($val -ne '0') {
                        $result.cloudPc += @(, @($parts[0].Trim(), $val))
                    }
                }
            }
        }
        'SUBALERTS' {
            # LockedOut added alongside the existing statuses -- it was previously silently
            # dropped here (regex only matched Enabled|Warning|Suspended), which meant a
            # customer with a locked-out subscription and users still assigned never saw
            # that alert in the Word report at all. Optional '(Trial)' suffix so a trial sub's
            # line still matches (SummaryEngine now appends it to the .txt narrative too).
            if ($trimmed -match '^(.+?):\s*((?:Enabled|Warning|Suspended|LockedOut)(?:\s*\(Trial\))?),\s*(\d+)d\s+remaining') {
                $result.subscriptionAlerts += @{
                    sku    = $Matches[1].Trim()
                    status = $Matches[2]
                    days   = $Matches[3] + 'd'
                }
            } elseif ($trimmed -match '^(.+?):\s*((?:Enabled|Warning|Suspended|LockedOut)(?:\s*\(Trial\))?),\s*no renewal date \((\d+) users? assigned\)') {
                # No known lifecycle date (Suspended/LockedOut never carry one) but users are
                # still assigned -- surface the actionable fact instead of a fabricated countdown.
                $result.subscriptionAlerts += @{
                    sku    = $Matches[1].Trim()
                    status = $Matches[2]
                    days   = "$($Matches[3]) user$(if ($Matches[3] -ne '1') { 's' }) assigned"
                }
            } elseif ($trimmed -match '^(.+?):\s*((?:Enabled|Warning|Suspended|LockedOut)(?:\s*\(Trial\))?),\s*expired (\d+)d ago') {
                # A still-Enabled sub with a NextLifecycle already in the past (renewal
                # processing lag) -- without this branch the line matches neither of the two
                # above and is silently dropped from the Word report.
                $result.subscriptionAlerts += @{
                    sku    = $Matches[1].Trim()
                    status = $Matches[2]
                    days   = "expired $($Matches[3])d ago"
                }
            }
        }
        'RECDIST' {
            if ($trimmed -match '^(.+?):\s*(\d+)$') {
                $cat = $Matches[1].Trim()
                # Skip non-actionable categories (informational, not findings)
                if ($cat -notin @('No Findings', 'Unlicensed', 'Copilot Active')) {
                    $result.recDistribution += @{
                        category = $cat
                        count    = $Matches[2]
                    }
                }
            }
        }
    }
}

# The summary text's own headline figures, kept before the dashboard's whole-euro ones replace the text fields.
$txtSpend = $result.totalAnnualSpend
$txtCompliance = $result.complianceCost

# ── Override financial data from HTML heatmap (single source of truth) ────────
# The HTML dashboard computes savings per-user with primary-category attribution.
# The Word report must show identical numbers. Text summary is kept only for
# qualitative/profile data (account flags, activity flags, detailed breakdowns).
$heatmapHtml = Resolve-LoaRunCompanion -AnchorPath $SummaryFile -Prefix 'M365_OptimizationHeatmap' -Extension 'html'
if (-not $heatmapHtml) { Write-Host "  No dashboard of this run beside the summary -- using the summary text alone" -ForegroundColor DarkGray }
if ($heatmapHtml) {
    try {
        $htmlContent = Get-Content -LiteralPath $heatmapHtml -Raw -Encoding UTF8
        Write-Host "  Heatmap source: $(Split-Path -Leaf $heatmapHtml)" -ForegroundColor DarkGray
        $deDE = [System.Globalization.CultureInfo]::GetCultureInfo('de-DE')

        # ── KPI hero numbers ─────────────────────────────────────────────────
        # One KPI value, whole: the tile's text without markup, euro sign and '/yr'. A text that is not one complete
        # amount gives nothing (the summary text's figure stays), never its leading digits.
        $kpiAmount = {
            param([string]$Inner)
            $t = (($Inner -replace '&euro;', [string][char]0x20AC -replace '<[^>]+>', '').Trim() -replace '/yr$', '').Trim()
            if ($t -match ('^\u20AC?(' + $loaAmount + ')$')) { return $Matches[1] }
            Write-Host "[WARN] A dashboard headline figure is not a complete amount and is not used" -ForegroundColor Yellow
            return $null
        }
        if ($htmlContent -match '(?s)Total Annual Spend</div>\s*<div[^>]*>(.*?)</div>') {
            $kpi = & $kpiAmount $Matches[1]
            if ($kpi) { $result.totalAnnualSpend = '€' + $kpi }
        }
        if ($htmlContent -match '(?s)Potential Annual Savings</div>\s*<div[^>]*>(.*?)</div>') {
            $kpi = & $kpiAmount $Matches[1]
            if ($kpi) { $result.optimizationPotential = '€' + $kpi }
        }
        if ($htmlContent -match '(?s)Potential Annual Savings</div>[\s\S]*?<div class="sub">(.*?)</div>') {
            $result.optimizationPct = $Matches[1] -replace '<[^>]+>', ''
        }
        if ($htmlContent -match '(?s)Potential Compliance Costs</div>\s*<div[^>]*>(.*?)</div>') {
            $kpi = & $kpiAmount $Matches[1]
            if ($kpi) { $result.complianceCost = '€' + $kpi + '/yr' }
        }
        Write-Host "  KPIs from heatmap — Spend: $($result.totalAnnualSpend), Savings: $($result.optimizationPotential) ($($result.optimizationPct)), Compliance: $($result.complianceCost)" -ForegroundColor DarkGray

        # ── TILES → Tier 1 / Tier 2 items + subtotals ────────────────────────
        # Greedy capture (not .*?): the heatmap emits each const as compressed single-line
        # JSON, so '.' never crosses the line and greedy stops at the LAST ']' on that line --
        # immune to a literal '];' inside a JSON string value (e.g. a rec text) that would
        # otherwise make a non-greedy match silently truncate the parsed array.
        if ($htmlContent -match 'const TILES\s*=\s*(\[.*\]);') {
            # Display rows PR 2 (owner decision 2026-11-09): a heatmap written since PR 2 gives every tile a kind --
            # 'category' (one category at one tier: savingsExact for its savings-route accounts, complianceSavings for
            # its compliance-route accounts, a review-only tile flagged countOnly), 'residual' (one per tier: the money
            # of that tier's review-only accounts, counted once) or 'tenant' (the pool and Teams Rooms amounts, in no
            # tier section). From those the three tier tables are built with EXACT amounts -- never the whole-euro
            # display figure, so a 0,37 row survives -- and the reconciliation after this block proves each table adds
            # up to its .txt subtotal. A heatmap whose tiles carry no kind is the historical shape and keeps the code
            # below unchanged; a kind on some tiles with a field missing is malformed, never historical.
            $tilesProbe = @($Matches[1] | ConvertFrom-Json)
            if ($PSBoundParameters['ReportSnapshot']) { $tilesProbe = $ReportSnapshot.Tiles }
            # A tile carrying ANY field the display rows PR 2 introduced is of the new schema; a new-schema set in which a
            # tile lacks its kind (or another field) is malformed, never historical (Fable review of PR 2).
            $pr2Fields = @('kind', 'base', 'savingsExact', 'complianceSavings', 'residual', 'home')
            $isNewSchema = @($tilesProbe | Where-Object { $t0 = $_; @($pr2Fields | Where-Object { $t0.PSObject.Properties[$_] }).Count -gt 0 }).Count -gt 0
            if ($isNewSchema) {
                $wordItemsSource = 'heatmap-modern'
                # Its own try: anything that goes wrong reading a new-schema tile set refuses the report (recorded here,
                # thrown after the outer try/catch, which would otherwise downgrade it to a warning).
                try {
                    $euroSign = [string][char]0x20AC
                    $tileNum = { param($v) if ($v -is [int] -or $v -is [long] -or $v -is [double] -or $v -is [decimal]) { [math]::Round([decimal]$v, 2) } else { $null } }
                    $tileField = { param($tile, $name) if ($tile.PSObject.Properties[$name]) { $tile.$name } else { $null } }
                    $malformed = [System.Collections.Generic.List[string]]::new()
                    $bySection = @{ 1 = [System.Collections.Generic.List[object]]::new(); 2 = [System.Collections.Generic.List[object]]::new(); 3 = [System.Collections.Generic.List[object]]::new() }
                    foreach ($t in $tilesProbe) {
                        $tileName = "$(& $tileField $t 'label')"
                        $kind = "$(& $tileField $t 'kind')"
                        if ($kind -eq 'tenant') { continue }
                        if ($kind -notin @('category', 'residual')) { $malformed.Add("'$tileName' has no known kind"); continue }
                        $missing = @('label', 'base', 'tier', 'users', 'savingsExact', 'complianceSavings', 'residual', 'countOnly' | Where-Object { -not $t.PSObject.Properties[$_] })
                        if ($missing.Count -gt 0) { $malformed.Add("'$tileName' lacks $($missing -join ', ')"); continue }
                        $tierNum = 0
                        if (-not [int]::TryParse("$($t.tier)", [ref]$tierNum) -or $tierNum -lt 1 -or $tierNum -gt 3) { $malformed.Add("'$tileName' has tier '$($t.tier)'"); continue }
                        $savX = & $tileNum $t.savingsExact
                        $compX = & $tileNum $t.complianceSavings
                        if ($null -eq $savX -or $null -eq $compX) { $malformed.Add("'$tileName' carries a non-numeric amount"); continue }
                        if ($kind -eq 'residual') {
                            if ($savX -eq 0) { continue }
                            $bySection[$tierNum].Add(@{ category = "$($t.base)"; amount = $euroSign + $savX.ToString('N2', $deDE); count = [string]$t.users; countOnly = $false; advisory = $false; residual = $true; coFired = $false })
                            continue
                        }
                        $visible = $savX + $compX
                        if ([bool]$t.countOnly) {
                            # A review-only tile: its accounts stay in the table as a count; whatever money they carry from
                            # other findings is this tier's residual item, counted there once.
                            $bySection[$tierNum].Add(@{ category = "$($t.base)"; amount = '--'; count = [string]$t.users; countOnly = $true; advisory = $false; residual = $false; coFired = $false })
                        } elseif ($visible -ne 0) {
                            # coFired: compliance-route money is other findings' money on these accounts, and the report says so.
                            $bySection[$tierNum].Add(@{ category = "$($t.base)"; amount = $euroSign + $visible.ToString('N2', $deDE); count = [string]$t.users; countOnly = $false; advisory = $false; residual = $false; coFired = ($compX -ne 0) })
                        }
                    }
                    if ($malformed.Count -gt 0) {
                        $heatmapTileError = "the heatmap's tiles are malformed (they carry the display-rows fields but $($malformed -join '; '))"
                    } else {
                        $result.tier1.items = @($bySection[1])
                        $result.tier2.items = @($bySection[2])
                        $result.other.items = @($bySection[3])
                        Write-Host "  Tier rows from heatmap tiles: Tier 1 $($bySection[1].Count), Tier 2 $($bySection[2].Count), Other $($bySection[3].Count)" -ForegroundColor DarkGray
                    }
                } catch {
                    $heatmapTileError = "the heatmap's tiles could not be read ($($_.Exception.Message))"
                }
            } else {
                $wordItemsSource = 'heatmap-legacy'
                $tiles = $tilesProbe
                $heatmapTier1 = @()
                $heatmapTier2 = @()
                [decimal]$tier1Sum = 0
                [decimal]$tier2Sum = 0
                foreach ($t in $tiles) {
                    # countOnly/advisory (Task A3): a countOnly tile books no savings of its
                    # own (its money is earned by another, co-fired finding) -- it must still
                    # surface here as a '--' row rather than silently vanishing. An advisory
                    # tile keeps its real amount (informational, e.g. Copilot At Risk) but must
                    # not be double-counted into the display sums below, which are diagnostics
                    # only now (see the "tile rows (display)" note after this loop).
                    $isCountOnly = [bool]($t.PSObject.Properties['countOnly'] -and $t.countOnly)
                    $isAdvisory  = [bool]($t.PSObject.Properties['advisory'] -and $t.advisory)
                    # The pool tile and the Teams Rooms Pro to Basic tile are tenant-level: neither is a Tier row here. The
                    # pool is rendered from POOL_SKUS below; the Rooms amount comes from the .txt's TENANT RIGHT-SIZING
                    # block (tenantRightSizing) and is NOT in the Tier 2 subtotal, so listing its tile among the Tier 2
                    # rows would show the saving twice and make that table exceed its own subtotal by the Rooms amount.
                    if (($t.savings -gt 0 -or $isCountOnly) -and $t.label -ne 'Unassigned Licenses' -and $t.label -ne 'Teams Rooms Pro to Basic') {
                        $item = @{
                            category  = $t.label
                            amount    = if ($isCountOnly) { '--' } else { '€' + (ConvertTo-StableDecimal $t.savings).ToString('N2', $deDE) }
                            count     = [string]$t.users
                            countOnly = $isCountOnly
                            advisory  = $isAdvisory
                        }
                        if ($t.tier -eq 1) {
                            $heatmapTier1 += $item
                            if (-not $isAdvisory) { $tier1Sum += ConvertTo-StableDecimal $t.savings }
                        } elseif ($t.tier -eq 2) {
                            $heatmapTier2 += $item
                            if (-not $isAdvisory) { $tier2Sum += ConvertTo-StableDecimal $t.savings }
                        }
                    }
                }
                if ($heatmapTier1.Count -gt 0) {
                    $result.tier1.items = $heatmapTier1
                }
                if ($heatmapTier2.Count -gt 0) {
                    $result.tier2.items = $heatmapTier2
                }
                # tile rows (display): the .txt-parsed partition subtotals (Tier N Subtotal,
                # matched above from the summary text) stay authoritative -- they are the real
                # per-user savings partition. These tile sums are primary-category-attributed
                # display totals only (a countOnly/advisory row structurally cannot sum to the
                # real subtotal by design) and are NEVER written back into $result.
                Write-Host "  Tier 1 tile rows (display): $($heatmapTier1.Count) tile(s), €$($tier1Sum.ToString('N2', $deDE))" -ForegroundColor DarkGray
                Write-Host "  Tier 2 tile rows (display): $($heatmapTier2.Count) tile(s), €$($tier2Sum.ToString('N2', $deDE))" -ForegroundColor DarkGray
            }
        }

        # ── POOL_SKUS → Pool waste ───────────────────────────────────────────
        if ($htmlContent -match 'const POOL_SKUS\s*=\s*(\[.*\]);') {
            # @(...) wrap (Fix wave 1, FIX 4): '[]' | ConvertFrom-Json returns $null (not an
            # empty array), and $null.Count throws PropertyNotFoundException under this
            # script's Set-StrictMode -Version Latest -- confirmed to fire on a real run (a
            # healthy tenant with zero unassigned-seat SKUs), which aborts the WHOLE try block
            # and silently strands SUB_ALERTS/COPILOT_ROI/USERS on stale .txt values below.
            $poolSkus = @($Matches[1] | ConvertFrom-Json)
            if ($PSBoundParameters['ReportSnapshot']) {
                $poolSkus = $ReportSnapshot.PoolRows
                if (!$poolSkus.Count) { $result.poolWaste.items=@(); $result.poolWaste.total='' }
            }
            if ($poolSkus.Count -gt 0) {
                $poolItems = @()
                [decimal]$poolTotal = 0
                foreach ($p in $poolSkus) {
                    $poolItems += @{
                        sku    = $p.sku
                        # inAll is set on a row that counts only the seats shown to be paid.
                        seats  = if ($p.PSObject.Properties['inAll']) { "$($p.unassigned) paid of $($p.inAll)" } else { [string]$p.unassigned }
                        amount = '€' + (ConvertTo-StableDecimal $p.waste).ToString('N2', $deDE)
                    }
                    $poolTotal += ConvertTo-StableDecimal $p.waste
                }
                $result.poolWaste.items = $poolItems
                $result.poolWaste.total = '€' + $poolTotal.ToString('N2', $deDE)
                Write-Host "  Pool waste: $($poolItems.Count) SKU(s), €$($poolTotal.ToString('N2', $deDE))" -ForegroundColor DarkGray
            }
        }

        # ── SUB_ALERTS → Subscription alerts ─────────────────────────────────
        if ($htmlContent -match 'const SUB_ALERTS\s*=\s*(\[.*\]);') {
            # @(...) wrap (Fix wave 1, FIX 4): same null-safety exposure as POOL_SKUS above --
            # this is the site that fired for real (reference-run preview heatmap carries
            # 'const SUB_ALERTS = []' for a healthy tenant), silently skipping COPILOT_ROI and
            # USERS/recDistribution.
            $subAlerts = @($Matches[1] | ConvertFrom-Json)
            if ($subAlerts.Count -gt 0) {
                $alertItems = @()
                foreach ($a in $subAlerts) {
                    # $a.days is JSON null for a sub with no known lifecycle date (LockedOut/
                    # Suspended never carry one) -- [string]$null + 'd' would silently produce
                    # a bare "d", discarding the actionable "no renewal date (N users assigned)"
                    # fact. Reconstruct the same wording SummaryEngine's .txt narrative uses.
                    $daysText = if ($null -ne $a.days) {
                        "$($a.days)d"
                    } else {
                        $consumed = if ($null -ne $a.consumed) { [int]$a.consumed } else { 0 }
                        $userWord = if ($consumed -eq 1) { 'user' } else { 'users' }
                        "no renewal date ($consumed $userWord assigned)"
                    }
                    $alertItems += @{
                        sku    = $a.sku
                        status = $a.status
                        days   = $daysText
                    }
                }
                $result.subscriptionAlerts = $alertItems
                Write-Host "  Sub alerts: $($alertItems.Count) alert(s)" -ForegroundColor DarkGray
            }
        }

        # ── COPILOT_ROI → Copilot metrics ────────────────────────────────────
        if ($htmlContent -match 'const COPILOT_ROI\s*=\s*(\{.*\});') {
            $cpRoi = $Matches[1] | ConvertFrom-Json
            $result.copilot.totalHolders = [int]$cpRoi.total
            $result.copilot.activeCount = [int]$cpRoi.active
            $result.copilot.watchlistCount = [int]$cpRoi.watchlist
            $result.copilot.reclaimCount = [int]$cpRoi.reclaim
            if ($null -ne $cpRoi.annualInvestment) { $result.copilot.annualInvestment = ConvertTo-StableDecimal $cpRoi.annualInvestment }
            Write-Host "  Copilot ROI: $($cpRoi.total) holders, $($cpRoi.active) active" -ForegroundColor DarkGray
        }

        # ── Rec distribution from USERS (primary category counts) ────────────
        # Greedy capture (not .*?), no (?s): matches the same convention as
        # TILES/POOL_SKUS/SUB_ALERTS/COPILOT_ROI above — immune to a literal '];'
        # inside a JSON string value, and no longer depends on 'const SKUS'
        # appearing immediately after (an inserted/renamed const would have
        # silently broken the old anchored version).
        if ($htmlContent -match 'const USERS\s*=\s*(\[.*\]);') {
            $users = $Matches[1] | ConvertFrom-Json
            $catCounts = @{}
            foreach ($u in $users) {
                $cat = $u.Category
                if ($cat -and $cat -notin @('No Findings', 'Unlicensed', 'Copilot Active')) {
                    if (-not $catCounts.ContainsKey($cat)) { $catCounts[$cat] = 0 }
                    $catCounts[$cat]++
                }
            }
            $result.recDistribution = @($catCounts.GetEnumerator() |
                ForEach-Object { @{ category = $_.Key; count = [string]$_.Value } })
            Write-Host "  Rec distribution: $($result.recDistribution.Count) categories from USERS" -ForegroundColor DarkGray
        }

    } catch {
        Write-Host "[WARN] Could not extract data from HTML heatmap: $_" -ForegroundColor Yellow
    }
} else {
    Write-Host "[WARN] No heatmap HTML found — Word report will use text summary data only" -ForegroundColor Yellow
}

# ── Exact money for the headline figures ─────────────────────────────────────
# Numbers, from the chosen run only: the executive summary's Overview rows first, then the summary text's labelled
# figures, and for the compliance total also the sum of the account report (a run whose summaries predate that total).
# A figure that no source states exactly stays $null: the report then prints the text field, or says the total is not
# available. A measured zero is 0.
function ConvertFrom-LoaCsvAmount([string]$Text) {
    # A number as Export-Csv writes it: no grouping, the writer's culture's decimal separator.
    if ($Text -notmatch '^\s*-?\d+(?:[.,\u066B]\d+)?\s*$') { return $null }
    return [decimal]::Parse(($Text.Trim() -replace '[,\u066B]', '.'), [System.Globalization.CultureInfo]::InvariantCulture)
}

$overviewAmounts = @{}
$summaryCsvPath = Resolve-LoaRunCompanion -AnchorPath $SummaryFile -Prefix 'M365_ExecutiveSummary' -Extension 'csv'
if ($summaryCsvPath) {
    foreach ($row in @(Import-Csv -LiteralPath $summaryCsvPath)) {
        if (-not ($row.PSObject.Properties['Tier'] -and $row.PSObject.Properties['Category'] -and $row.PSObject.Properties['Annual Amount (EUR)'])) { continue }
        if ($row.Tier -ne 'Overview') { continue }
        $amount = ConvertFrom-LoaCsvAmount $row.'Annual Amount (EUR)'
        if ($null -ne $amount) { $overviewAmounts[$row.Category] = $amount }
    }
}

$result.totalAnnualSpendAmount = if ($overviewAmounts.ContainsKey('Total Annual M365 Spend')) { $overviewAmounts['Total Annual M365 Spend'] }
                                 else { ConvertTo-LoaWordAmount $txtSpend }
$result.optimizationPotentialAmount = if ($overviewAmounts.ContainsKey('Estimated Optimization Potential')) { $overviewAmounts['Estimated Optimization Potential'] }
                                      else { ConvertTo-LoaWordAmount $result.optimizationPotentialExact }
$complianceAmount = if ($overviewAmounts.ContainsKey('Estimated Annual Compliance Cost')) { $overviewAmounts['Estimated Annual Compliance Cost'] }
                    else { ConvertTo-LoaWordAmount $txtCompliance }
if ($null -eq $complianceAmount) {
    $accountCsvPath = Resolve-LoaRunCompanion -AnchorPath $SummaryFile -Prefix 'M365_LicenseOptimization' -Extension 'csv'
    if ($accountCsvPath) {
        $accounts = @(Import-Csv -LiteralPath $accountCsvPath)
        $stated = @($accounts | ForEach-Object {
            if ($_.PSObject.Properties['Estimated Compliance Cost (EUR)']) { ConvertFrom-LoaCsvAmount $_.'Estimated Compliance Cost (EUR)' }
        } | Where-Object { $null -ne $_ })
        # Every account row must state its figure: a sum over the readable ones would be a smaller number printed as the total.
        if ($accounts.Count -gt 0 -and $stated.Count -eq $accounts.Count) {
            $sum = [decimal]0
            foreach ($value in $stated) { $sum += $value }
            $complianceAmount = [math]::Round($sum, 2)
        }
    }
}
$result.complianceCostAmount = $complianceAmount
$result.complianceCostUnavailable = ($null -eq $complianceAmount -and -not $result.complianceCost)

# ── Reconciliation gate (display rows PR 2) ──────────────────────────────────
# Deliberately OUTSIDE the heatmap try/catch above, which downgrades any error to a warning: a malformed modern
# heatmap or tier tables that do not add up must stop the report, not print it with a caveat. The modern inputs are a
# heatmap whose tiles carry a kind, or (no heatmap) a .txt carrying the detail-view heading PR #402 always prints; the
# absence of the optional residual line proves nothing (it is omitted whenever the residual is zero). Only an input
# identified as historical -- tiles without kinds, a .txt without that heading -- keeps the earlier caveat, because its
# rows follow the retired category convention and were never meant to add up. The messages carry sections and
# amounts, never an account.
if ($PSBoundParameters['ReportSnapshot']) {
    $result.reportView = $ReportSnapshot.Public
    $f=$ReportSnapshot.Facts
    if ($result.totalAnnualSpendAmount -ne $f.Spend -or $result.optimizationPotentialAmount -ne $f.Potential) {
        throw 'Assessment Word amounts disagree with the report snapshot.'
    }
    $result.optimizationPct = $f.Percent.ToString('N1',[cultureinfo]::InvariantCulture) + '% of annual spend'
}
if ($heatmapTileError) {
    throw "Word report: $heatmapTileError. The report is not written; regenerate the heatmap with the same version as this script."
}
# Historical summaries used a different primary-category partition. Opt in only
# for a replay and prove the newer grouping against independent source totals.
if ($PSBoundParameters['UseArchivedHeatmapGrouping'] -or ($PSBoundParameters['ReportSnapshot'] -and !$txtModern -and $wordItemsSource -eq 'heatmap-modern')) {
    if ($txtModern -or $wordItemsSource -ne 'heatmap-modern') {
        throw 'Archived grouping requires a historical text summary and a current heatmap.'
    }
    $sourceCsv = Resolve-LoaRunCompanion -AnchorPath $SummaryFile -Prefix 'M365_LicenseOptimization' -Extension 'csv'
    if (!$sourceCsv) { throw 'Archived grouping requires the account CSV.' }
    [decimal]$assigned = 0
    foreach ($row in (Import-Csv -LiteralPath $sourceCsv)) {
        $value = ConvertFrom-LoaCsvAmount $row.'Estimated Annual Savings (EUR)'
        if ($null -eq $value) { throw 'Missing account savings in the archive.' }
        $assigned += $value
    }
    $groups = @{}
    foreach ($key in 'tier1','tier2','other') {
        [decimal]$groupSum = 0
        foreach ($item in $result[$key].items) {
            if (!$item.countOnly) { $groupSum += ConvertTo-LoaWordAmount $item.amount }
        }
        $groups[$key] = $groupSum
    }
    $pool = ConvertTo-LoaWordAmount $result.poolWaste.total
    # An empty SKU table omits its display subtotal. Only a measured zero
    # from the matching snapshot can stand in for that missing value.
    if ($PSBoundParameters['ReportSnapshot']) {
        if (!$result.poolWaste.total -and !$ReportSnapshot.PoolRows.Count -and $f.Pool -eq 0) { $pool = 0d }
        if ($pool -ne $f.Pool) { throw 'Archived pool amounts do not reconcile with the report snapshot.' }
    }
    # The tenant Rooms figure comes from the archived text, outside both
    # the account groups and the unassigned pool. Never infer it by subtraction.
    $rooms = if ($result.tenantRightSizing) { ConvertTo-LoaWordAmount $result.tenantRightSizing.amount } else { 0d }
    if ($null -eq $pool -or $null -eq $rooms -or $assigned -ne ($groups.tier1 + $groups.tier2 + $groups.other) -or
        ($assigned + $pool + $rooms) -ne $result.optimizationPotentialAmount) {
        throw 'Archived account and pool amounts do not reconcile with the heatmap and executive summary.'
    }
    foreach ($key in 'tier1','tier2') { $result[$key].subtotal = '€' + $groups[$key].ToString('N2',$deDE) }
    $result.otherSavings = '€' + $groups.other.ToString('N2',$deDE)
}
if ($result.otherSavings) { $result.other.subtotal = $result.otherSavings }
# A modern .txt makes the input modern whatever tiles are beside it: a historical heatmap paired with it (a same-run
# dashboard regenerated by an older script) must add up or fail, never fall back to the earlier caveat (Fable review of PR 2).
$wordModern = $txtModern -or ($wordItemsSource -eq 'heatmap-modern')
if ($wordModern) {
    $wordProblems = Test-LoaWordReconciliation -Result $result
    if ($wordProblems.Count -gt 0) {
        throw "Word report: the tier tables do not add up to the summary's subtotals ($($wordProblems -join '; ')). Every booked euro must appear once, on a category row or its tier's residual row; the report is not written. Check that the heatmap and the summary text come from the same run."
    }
    $result.reconciled = $true
    Write-Host "  Tier tables reconciled to the subtotals (Tier 1, Tier 2, Other) from $wordItemsSource" -ForegroundColor DarkGray
} else {
    Write-Host "  Tier tables from a historical input ($wordItemsSource): shown with the earlier caveat, not reconciled" -ForegroundColor DarkGray
}

# ── Load SKU Inventory from CSV ──────────────────────────────────────────────
$skuCsvPath = Resolve-LoaRunCompanion -AnchorPath $SummaryFile -Prefix 'M365_SkuInventory' -Extension 'csv'
if ($skuCsvPath) {
    $skuRows = @(Import-Csv -LiteralPath $skuCsvPath | Where-Object {
        $consumed = 0; [int]::TryParse(($_.ConsumedUnits -replace ',','.'), [ref]$consumed) | Out-Null
        $consumed -gt 0
    } | ForEach-Object {
        $total = $_.Total
        $consumed = $_.ConsumedUnits
        $available = $_.Available
        $cost = $_.'Annual Total Cost (EUR)'
        @{
            sku       = Format-LoaLicenseList $_.PSObject.Properties['SkuPartNumber']?.Value $_.'Friendly Name'
            consumed  = "$consumed / $total"
            available = $available
            cost      = if ($cost) { [char]0x20AC + $cost } else { '' }
            status    = $_.'Subscription Status'
        }
    })
    if ($skuRows.Count -gt 0) {
        $result.skuInventory = $skuRows
        Write-Host "  SKU Inventory: $($skuRows.Count) active SKUs" -ForegroundColor DarkGray
    }
}

# ── Write JSON and invoke Node.js ────────────────────────────────────────────
$timestamp = Get-Date -Format 'yyyyMMdd_HHmmss'
$jsonPath = Join-Path $OutputFolder "report_data_$timestamp.json"
$docxPath = Join-Path $OutputFolder "M365_AssessmentReport_$timestamp.docx"

# An older text summary may have emitted ties in its input order. Use the
# numeric rank here as well, without changing the amount strings in the payload.
$result.departments = @($result.departments | Sort-Object -Stable -Culture en-US -CaseSensitive @{Expression={ ConvertTo-LoaWordAmount $_.cost };Descending=$true},name)
if ($result.poolWaste.items.Count) {
    $result.poolWaste.items = @($result.poolWaste.items | Sort-Object -Stable -Culture en-US -CaseSensitive @{Expression={ ConvertTo-LoaWordAmount $_.amount };Descending=$true},sku)
}
# Apply the same rule to the text fallback and the heatmap distribution.
$result.recDistribution = @($result.recDistribution | Sort-Object -Stable -Culture en-US -CaseSensitive @{Expression={ [int]$_.count };Descending=$true},category)
if (!$PSBoundParameters.ContainsKey('WordStyle')) {
    if ($ReportSnapshot -and $ReportSnapshot.Public.WordStyle) { $WordStyle=$ReportSnapshot.Public.WordStyle }
    elseif ($LogoPath) { $WordStyle='Current' }
}
$result.wordStyle = $WordStyle
$result | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $jsonPath -Encoding UTF8

$generatorDir = Join-Path $repoRoot 'report'
$generatorPath = Join-Path $generatorDir 'generate-report.js'

# Make sure the docx package is installed (package.json is not distributed, so the shared helper installs the one pinned
# version by name; modules/DocxFinalize.psm1). The helper writes no error: this script's $ErrorActionPreference = 'Stop' is
# what makes the Write-Error below stop the run, and a module function does not see it.
$docxInstall = Install-LoaDocxPackage -RepositoryRoot $repoRoot
if (-not $docxInstall.Available) {
    Write-Error $docxInstall.Reason
    return
}

Write-Host "Generating Word document..." -ForegroundColor Cyan
$nodeArgs = @($generatorPath, $jsonPath, $docxPath)
if ($LogoPath) {
    $nodeArgs += '--cover'
    $nodeArgs += $LogoPath
}

& node @nodeArgs
# node's exit code, kept for the failure message below
$nodeExit = $LASTEXITCODE

if ($LASTEXITCODE -eq 0) {
    Write-Host "Report saved to: $docxPath" -ForegroundColor Green
    # Clean up temp JSON
    Remove-Item -Path $jsonPath -Force -ErrorAction SilentlyContinue
    if ($WordStyle -eq 'Current') {
        $wordRefresh = Complete-LoaWordDocument -Path $docxPath
        if ($wordRefresh.Finalized) {
            Write-Host "  Word refresh: table of contents filled, document properties set" -ForegroundColor DarkGreen
        } else {
            Write-Host "  Word refresh skipped ($($wordRefresh.Reason)) -- Word fills the table of contents when the document is first opened" -ForegroundColor DarkYellow
        }
    }
} else {
    Write-Host "Report generation failed. JSON data preserved at: $jsonPath" -ForegroundColor Red
    # Stop here: the orchestrator logs a script that throws nothing as generated. The payload stays on disk for diagnosis.
    throw "generate-report.js failed (exit $nodeExit). JSON data preserved at: $jsonPath"
}
