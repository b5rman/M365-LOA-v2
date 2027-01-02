#Requires -PSEdition Core
<#
.SYNOPSIS
    Post-processes the LOA Excel workbook into a customer-facing assessment report.

.DESCRIPTION
    Creates a copy of M365_LicenseOptimization_*.xlsx with customer-facing language:
    - Renames "Recommendations" tab to "Assessments" (legacy-workbook tolerance -- a
      post-rename workbook's source tab is already named "Assessments")
    - Renames column headers (Recommendation → Assessment; legacy-workbook tolerance --
      post-rename workbooks already carry Assessment* column headers)
    - Renames category values (OK → No Findings)
    - Removes "Copilot Active" and zero-cost rows from the Assessments summary tab
    - Rebuilds category tabs by primary Assessment Category (consistent with HTML)
    - Fixes conditional formatting (OK → No Findings)
    - Removes Executive Summary tab (HTML/Word serve as exec summary)
    - Leaves the audit-log evidence columns and the raw Savings Breakdown out of every sheet (one list, $customerHiddenColumns)
    - Builds the customer copy under a working name and renames it to its finished name only after the last pass, so a failed run leaves no customer workbook

    Zero changes to source LOA, heatmap, or Word report scripts.

.PARAMETER OutputFolder
    Path containing the LOA output files; the customer copy is written here. Without -SourceXlsx the latest XLSX in this
    folder, by LastWriteTime, is the source.

.PARAMETER SourceXlsx
    The workbook of the run to copy. When given it must exist: the script stops with its name and never falls back to another
    run's workbook. The audit passes the workbook of its own run.

.EXAMPLE
    pwsh -File postprocess/M365-SummaryXLS.ps1 -OutputFolder ./output
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$OutputFolder,
    [string]$SourceXlsx,
    [hashtable]$ReportSnapshot
)

# PowerShell 7.7 or later only (README, Requirements). On .NET 11 a double converts to a decimal exactly, so a money figure
# that passes through a double reads differently below 7.7, and the suite runs on 7.7 alone. First, before anything runs.
if ($PSVersionTable.PSVersion -lt [version]'7.7') {
    throw "M365-SummaryXLS.ps1 needs PowerShell 7.7 or later, and this is PowerShell $($PSVersionTable.PSVersion). Install PowerShell 7.7 from Microsoft (https://learn.microsoft.com/powershell/scripting/install/installing-powershell-on-windows) and start the script with pwsh, not powershell.exe."
}

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# ── .NET-10 double-to-decimal conversion on every runtime ────────────────────
# KEEP IN SYNC with ConvertTo-StableDecimal in modules/Helpers.psm1, which carries the full
# comment-based help (this standalone post-processor cannot import Helpers.psm1).
# tests/StableDecimal.Tests.ps1 fails when the logic of the two copies differs.
$script:StableDecimalPowers10 = [double[]]@(0..80 | ForEach-Object { [double]::Parse("1e$_", [System.Globalization.CultureInfo]::InvariantCulture) })
function ConvertTo-StableDecimal {
    [OutputType([decimal])]
    param([Parameter(Mandatory)][AllowNull()][object]$Value)
    if ($Value -is [string]) {
        # PowerShell casts a string to [decimal] by parsing it as a number literal first: an integer literal stays exact
        # (int, long or decimal), a real literal ('8.70', '1e3') becomes a [double] and then takes the double route below.
        # 0 + $Value runs that same literal parse. A string that is no number throws from the plain cast, as before.
        $parsed = $null
        try { $parsed = 0 + $Value } catch { return [decimal]$Value }
        if ($parsed -isnot [double]) { return [decimal]$parsed }
        $Value = $parsed
    }
    if (-not ($Value -is [double] -or $Value -is [single])) { return [decimal]$Value }
    $isSingle = $Value -is [single]
    $dbl = [double]$Value
    if ([double]::IsNaN($dbl) -or [double]::IsInfinity($dbl)) { return [decimal]$Value }
    if ($isSingle) {
        $biased = [int](([System.BitConverter]::SingleToInt32Bits([single]$Value) -shr 23) -band 0xFF)
        $exp = $biased - 126; $digits = 7; $maxStrip = 6
    } else {
        $biased = [int](([System.BitConverter]::DoubleToInt64Bits($dbl) -shr 52) -band 0x7FF)
        $exp = $biased - 1022; $digits = 15; $maxStrip = 14
    }
    # 10^28 is just above 2^93: a binary exponent below -94 cannot reach 0.5 at the largest scale.
    if ($exp -lt -94) { return [decimal]0 }
    if ($exp -gt 96) { throw [System.OverflowException]::new('Value was either too large or too small for a Decimal.') }
    $negative = $dbl -lt 0
    if ($negative) { $dbl = -$dbl }
    $low = [math]::Pow(10, $digits - 1); $high = [math]::Pow(10, $digits)
    # log10(2) * 2^16 = 19728.3: the largest power of ten the value can carry, from its exponent.
    $power = ($digits - 1) - (($exp * 19728) -shr 16)
    if ($power -ge 0) {
        if ($power -gt 28) { $power = 28 }
        $dbl *= $script:StableDecimalPowers10[$power]
    } else {
        if ($power -ne -1 -or $dbl -ge $high) { $dbl /= $script:StableDecimalPowers10[-$power] } else { $power = 0 }
    }
    if ($dbl -lt $low -and $power -lt 28) { $dbl *= 10; $power++ }
    $mant = [uint64][math]::Round($dbl, [System.MidpointRounding]::ToEven)
    if ($mant -eq 0) { return [decimal]0 }
    if ($power -lt 0) {
        $result = [decimal]$mant * [decimal]::Parse("1e$(-$power)", [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture)
        $scale = 0
    } else {
        $lmax = [math]::Min($power, $maxStrip)
        # $mant is below 10^15 (< 2^53), so the division PowerShell does in double is exact.
        while ($lmax -gt 0 -and ($mant % 10) -eq 0) { $mant = [uint64]($mant / 10); $power--; $lmax-- }
        $result = [decimal]$mant
        $scale = $power
    }
    $bits = [decimal]::GetBits($result)
    return [decimal]::new($bits[0], $bits[1], $bits[2], $negative, [byte]$scale)
}

# ── Locale-robust, non-throwing decimal parse ───────────────────────────────
# KEEP IN SYNC with the identical copy in modules/ExcelWriter.psm1 (this standalone
# post-processor cannot import that module, so the function is duplicated).
# EPPlus cell .Value can be a native number, a culture-formatted string, $null,
# or an error token (#REF!/#VALUE!). With $ErrorActionPreference='Stop' a bare
# [decimal] cast on an error token would abort the whole post-processor.
function ConvertTo-LoaDecimal {
    param([object]$Value)
    if ($null -eq $Value) { return [decimal]0 }
    # A double or single (an EPPlus numeric cell is one) goes through ConvertTo-StableDecimal: a plain [decimal] cast
    # keeps the double's binary error on .NET 11 / PowerShell 7.7 (8.7 -> 8.699999999999999289457264240).
    if ($Value -is [double] -or $Value -is [single]) { return ConvertTo-StableDecimal $Value }
    if ($Value -is [decimal] -or $Value -is [int] -or $Value -is [long]) { return [decimal]$Value }
    $s = ([string]$Value -replace '[^\d,.\-]', '').Trim()
    if (-not $s) { return [decimal]0 }
    $lastComma = $s.LastIndexOf(','); $lastDot = $s.LastIndexOf('.')
    if ($lastComma -ge 0 -and $lastDot -ge 0) {
        if ($lastComma -gt $lastDot) { $s = ($s -replace '\.', '') -replace ',', '.' }  # European 1.234,56
        else                         { $s = $s -replace ',', '' }                        # US 1,234.56
    } elseif ($lastComma -ge 0) {
        # A comma groups digits only when it repeats (1,234,567). A single one is the decimal separator, whatever follows it.
        if ($s -match '^-?\d{1,3}(?:,\d{3}){2,}$') { $s = $s -replace ',', '' } else { $s = $s -replace ',', '.' }
    }
    $r = [decimal]0
    if ([decimal]::TryParse($s, [System.Globalization.NumberStyles]::Any,
        [System.Globalization.CultureInfo]::InvariantCulture, [ref]$r)) { return $r }
    return [decimal]0
}

# ── XLSX formula-injection guard (DR-008) ────────────────────────────────────
# KEEP IN SYNC with the identical copy in modules/Helpers.psm1 (ConvertTo-XlsxSafeRows --
# this standalone post-processor cannot import that module, so the function is
# duplicated, same reason ConvertTo-LoaDecimal above is duplicated). Neutralizes a
# leading-'=' string property before Export-Excel's row-object export path (PASS 2's
# category-tab rebuild below) can store it as a live formula -- see Helpers.psm1's
# ConvertTo-XlsxSafeRows for the verified ImportExcel 7.8.10 source citation, and for the
# reasoning behind the fullwidth =/+/-/@ additions below (L1, defense-in-depth).
function ConvertTo-XlsxSafeRows {
    param([Parameter(Mandatory)][AllowEmptyCollection()][array]$Rows)
    $safe = foreach ($r in $Rows) {
        $h = [ordered]@{}
        foreach ($p in $r.PSObject.Properties) {
            $v = $p.Value
            if ($v -is [string] -and $v.Length -gt 0 -and
                ($v[0] -eq '=' -or $v[0] -eq [char]0xFF1D -or $v[0] -eq [char]0xFF0B -or
                 $v[0] -eq [char]0xFF0D -or $v[0] -eq [char]0xFF20)) {
                $h[$p.Name] = "'" + $v
            } else {
                $h[$p.Name] = $v
            }
        }
        [PSCustomObject]$h
    }
    return , @($safe)
}

# ── Locate the source XLSX ───────────────────────────────────────────────────
if ($PSBoundParameters.ContainsKey('SourceXlsx')) {
    # An explicit workbook names the run the caller chose; a missing or empty one stops here, never falls back to the newest.
    if ([string]::IsNullOrWhiteSpace($SourceXlsx) -or -not (Test-Path -LiteralPath $SourceXlsx -PathType Leaf)) {
        throw "Source workbook not found: '$SourceXlsx'"
    }
    $SourceXlsx = (Resolve-Path -LiteralPath $SourceXlsx).ProviderPath
} else {
    $sourceFiles = @(Get-ChildItem -LiteralPath $OutputFolder -Filter 'M365_LicenseOptimization_*.xlsx' |
        Sort-Object LastWriteTime -Descending)

    if ($sourceFiles.Count -eq 0) {
        Write-Error "No M365_LicenseOptimization_*.xlsx found in $OutputFolder"
        return
    }
    $SourceXlsx = $sourceFiles[0].FullName
}
if ($env:LOA_OUTPUT_PROFILE -ne 'Secure') {
    Write-Host "[INFO] Source: $(Split-Path -Leaf $SourceXlsx)" -ForegroundColor Cyan
}

# ── Create customer-facing copy ──────────────────────────────────────────────
$ts = Get-Date -Format 'yyyyMMdd_HHmmss'
# The FINISHED name, M365_LicenseAssessment_<ts>.xlsx, is written by one rename, after the last pass has saved (the end of this script); every pass edits a
# WORKING copy under another name instead. It sits in the same folder, so that the rename stays on one volume and is atomic, and it still ends in .xlsx,
# because Import-Excel refuses any other extension; it starts with 'partial-', so no glob for a customer workbook (M365_LicenseAssessment_*.xlsx) matches it.
# A pass that throws therefore cannot leave a half-finished workbook under the finished name. Deleting the copy in a catch block would not promise that:
# the delete can fail on a locked file, and a run that is killed never reaches its catch block.
$customerXlsx = Join-Path $OutputFolder "M365_LicenseAssessment_$ts.xlsx"
$workXlsx = Join-Path $OutputFolder "partial-M365_LicenseAssessment_$ts.xlsx"

# ── Configuration ────────────────────────────────────────────────────────────
$headerRenames = @{
    'Recommendation'            = 'Assessment'
    'Recommendation Category'   = 'Assessment Category'
    'Recommendation Confidence' = 'Assessment Confidence'
    'Recommendation Tier'       = 'Assessment Tier'
}

# BF-142: the 'Dormant Cloud PC' -> 'Cloud PC Review' entry is GONE. It was a v0.7-monolith
# compatibility shim from a time when nothing in v0.8 emitted 'Dormant Cloud PC'. That
# changed: 150-CloudPcUtilization now stamps it deliberately, because a 0-hour dormant
# Cloud PC is a different finding from an under-10-hours right-size and the two must not
# share a lens. Keeping the shim would have folded the split back together in the customer
# workbook alone -- the merge pass below would have summed both pivot rows under the
# low-usage label, which is precisely the conflation the split exists to remove.
$categoryRenames = @{
    'OK' = 'No Findings'
}

$removeCategories = [System.Collections.Generic.HashSet[string]]::new(
    [System.StringComparer]::OrdinalIgnoreCase)
$removeCategories.Add('Copilot Active') | Out-Null
$removeCategories.Add('No Findings') | Out-Null

# Columns the customer-facing workbook never shows: ONE list, read twice. Pass 2 leaves them out of every category tab it rebuilds
# (Select-Object -ExcludeProperty), and Pass 3 removes them in place from every other sheet that still carries one -- 'User Report',
# the category tabs this script keeps as ExcelWriter wrote them, and the tabs it does not manage.
#  - 'Savings Breakdown' carries RAW per-assessment figures (pre-cap, pre-Tier-1-supersede) that do not reconcile with the
#    'Estimated Annual Savings (EUR)' next to it. modules/ExcelWriter.psm1 already leaves it out of its own sheets, so it can only
#    reach this script in a legacy or externally produced workbook.
#  - The fourteen audit-log evidence columns (thirteen from audit-log collector PR 1, owner decision 2026-10-19; the fourteenth, 'Microsoft
#    First-Party Agent Interactions', column 122, from the Copilot identity fix, 2026-10-24) stay in the CSV and in the INTERNAL
#    workbook, which keeps them (ExcelWriter.psm1 is not changed). The customer workbook leaves them out until a later PR explains
#    them on a card. Names exactly as OutputWriter.psm1 writes them, in the CSV order.
#  - 'Remediation Ineligible Tags' (column 123) is routing data the remediation post-processors read from the CSV; the cards
#    themselves say what the workbook's reader needs.
#  - 'Mailbox Hold Evidence' (column 124, after it) is deliberately NOT listed: it explains the 'Litigation Hold' cell, which
#    the customer workbook shows.
#  - 'Telephone Activity Evidence' (column 125) is NOT listed either: the owner approved it for the customer (2026-12-15).
#  - 'Azure Virtual Desktop Evidence' (column 127) feeds the right-sizing view; the cards tell the customer.
#  - 'Booked Move Plans' and 'Shared Computer Activation Evidence' (columns 128 and 129, the last two) feed it as well, on the same rule.
#  - 'Copilot Plan Evidence' (column 126) feeds the right-sizing view; 'Copilot Active Apps' and the cards tell the customer.
$customerHiddenColumns = @(
    'Savings Breakdown'
    'Power Apps Launches'
    'Power Apps Distinct'
    'Power Apps Last Launch'
    'Flow Authoring Events'
    'Agent Interactions'
    'Agent Authoring Events'
    'Copilot Interactions'
    'Copilot Prompts'
    'Copilot Days Active'
    'Copilot Hosts'
    'Copilot Grounded Interactions'
    'Copilot Plugins Enabled'
    'Copilot Other Interactions'
    'Microsoft First-Party Agent Interactions'
    'Remediation Ineligible Tags'
    'Copilot Plan Evidence'
    'Azure Virtual Desktop Evidence'
    'Booked Move Plans'
    'Shared Computer Activation Evidence'
)

$tabCategoryMap = [ordered]@{
    'Admin Review'       = @('Admin Review', 'Dormant Admin Review')
    # STALE_SIGNIN removed (PR A 2026-07-24): stale-sign-in users are workload-ACTIVE by
    # construction (040's hasInteractiveActivity branch) and have their own tab -- listing
    # them under Dormant misstated 23 active users as dormant on the 20260724 run.
    'Dormant'            = @('Dormant')
    'Disabled Account'   = @('Disabled Account', 'Disabled Shared Mailbox')
    # 'Shared Mailbox Candidate' included to match ExcelWriter's '^Shared Mailbox' prefix
    # intent -- the rebuild list omitting it silently dropped candidate rows from the tab
    # (pre-existing 2->1 shrink observed on the 20260713_162658 reference run).
    'Shared Mailbox'     = @('Shared Mailbox', 'Shared Mailbox Compliance', 'Shared Mailbox Candidate')
    'Automation Account' = @('Automation Account')
    'Never Signed In'    = @('Never Signed In')
    'Compliance Gap'     = @('Compliance Gap')
    'Unlicensed CA Scope' = @('Unlicensed CA Scope')
    'Stale Sign-In'      = @('Stale Sign-In')
}

# Tag-based tab membership (2026-07-13 tag-based counting sweep): the category column
# only holds each user's PRIMARY category, so a finding whose primary slot went to a
# higher-priority scenario vanished from its tab -- a real run's Compliance Gap tab
# showed 36 of 46 users carrying compliance-gap findings. A row joins a tab when its
# primary category matches (above) OR it carries any of the tab's structured tags from
# the 'All Tags' column (union -- current members never drop out).
$tabTagMap = @{
    'Admin Review'       = @('ADMIN_REVIEW', 'DORMANT_ADMIN')
    # STALE_SIGNIN removed (PR A 2026-07-24): stale-sign-in users are workload-ACTIVE by
    # construction (040's hasInteractiveActivity branch) and have their own tab -- listing
    # them under Dormant misstated 23 active users as dormant on the 20260724 run.
    'Dormant'            = @('DORMANT')
    'Disabled Account'   = @('DISABLED_ACCOUNT', 'DISABLED_ACCOUNT_REVIEW', 'DISABLED_SHARED_MAILBOX')
    # SHARED_MAILBOX_RETAIN (DR-016/D3, deep-review 2026-07-19 item 4): 020-SharedMailbox's
    # retain-only branches (mailbox size unknown / over 50 GB / active archive -- savings-0
    # Hygiene reviews) emit this dedicated tag instead of SHARED_MAILBOX so the remediation
    # engine can't book their euros as a claimable savings package; the tag-based tab union
    # must recognize it here too, or a retain-only carrier whose primary category went
    # elsewhere silently drops out of this tab (defense-in-depth, mirrors the heatmap fix).
    'Shared Mailbox'     = @('SHARED_MAILBOX', 'SHARED_MAILBOX_HOLD', 'SHARED_MAILBOX_RETAIN', 'SHARED_MBX_CANDIDATE')
    'Automation Account' = @('AUTOMATION_ACCOUNT')
    'Never Signed In'    = @('NEVER_SIGNED_IN')
    'Compliance Gap'     = @('COMPLIANCE_GAP', 'PIM_COMPLIANCE', 'RISK_CA_COMPLIANCE', 'CA_COMPLIANCE', 'MDO_COMPLIANCE', 'CA_MDO_COMBINED')
    'Unlicensed CA Scope' = @()
    'Stale Sign-In'      = @('STALE_SIGNIN')
}

# Shared row-membership test for both passes (Pass 1 reads cell text, Pass 2 reads
# Import-Excel PSObjects -- both hand this the category string + raw All Tags string).
function Test-LoaTabRowMatch {
    param(
        [string]$Category,
        [string]$AllTags,
        [System.Collections.Generic.HashSet[string]]$MatchCats,
        [string[]]$MatchTags,
        [string]$AssignedLicenses = ''
    )
    if ($MatchCats.Contains($Category)) { return $true }
    # CA-family tags must not join the Compliance Gap (P1-buy) tab unless the row
    # is measured licensed. Empty/missing Assigned Licenses is unmeasured, not licensed.
    $licenseKnown = -not [string]::IsNullOrWhiteSpace($AssignedLicenses)
    $unlicensed = ($AssignedLicenses -eq '[UNLICENSED]' -or $AssignedLicenses -eq '[NOT IN DIRECTORY]')
    $skipTags = if (-not $licenseKnown -or $unlicensed -or $Category -eq 'Unlicensed CA Scope') {
        @('CA_COMPLIANCE', 'CA_MDO_COMBINED', 'RISK_CA_COMPLIANCE')
    } else {
        @()
    }
    if (-not $AllTags -or -not $MatchTags -or $MatchTags.Count -eq 0) { return $false }
    foreach ($t in ($AllTags -split ';\s*')) {
        $tt = $t.Trim()
        if ($skipTags -contains $tt) { continue }
        if ($MatchTags -contains $tt) { return $true }
    }
    return $false
}

$tabColors = @{
    'Admin Review'       = [System.Drawing.Color]::FromArgb(180, 198, 231)
    'Dormant'            = [System.Drawing.Color]::FromArgb(255, 199, 206)
    'Disabled Account'   = [System.Drawing.Color]::FromArgb(255, 199, 206)
    'Shared Mailbox'     = [System.Drawing.Color]::FromArgb(198, 239, 206)
    'Automation Account' = [System.Drawing.Color]::FromArgb(217, 217, 217)
    'Never Signed In'    = [System.Drawing.Color]::FromArgb(255, 199, 206)
    'Compliance Gap'     = [System.Drawing.Color]::FromArgb(255, 220, 200)
    'Unlicensed CA Scope' = [System.Drawing.Color]::FromArgb(255, 220, 200)
    'Stale Sign-In'      = [System.Drawing.Color]::FromArgb(255, 230, 220)
}

# Category cell colors (matching HTML dashboard CAT_COLORS palette, lightened for Excel)
$catCellColors = @{
    'No Findings'              = [System.Drawing.Color]::FromArgb(220, 245, 220)  # light green
    # teal #3ddad7 — shared mailbox, frontline
    'Shared Mailbox'           = [System.Drawing.Color]::FromArgb(200, 245, 243)
    'Shared Mailbox Compliance' = [System.Drawing.Color]::FromArgb(200, 245, 243)
    'Frontline Candidate'      = [System.Drawing.Color]::FromArgb(200, 245, 243)
    'Frontline Downgrade'      = [System.Drawing.Color]::FromArgb(200, 245, 243)
    'Frontline Rescue'         = [System.Drawing.Color]::FromArgb(200, 245, 243)
    'Frontline Blocked'        = [System.Drawing.Color]::FromArgb(200, 245, 243)
    'Frontline Add-On Stacking' = [System.Drawing.Color]::FromArgb(200, 245, 243)
    # blue #5b8def — inactive products, duplicate, copilot
    'Inactive Add-On'          = [System.Drawing.Color]::FromArgb(214, 224, 247)
    'Duplicate Coverage'       = [System.Drawing.Color]::FromArgb(214, 224, 247)
    'Duplicate Review'         = [System.Drawing.Color]::FromArgb(214, 224, 247)
    'Power Apps Review'        = [System.Drawing.Color]::FromArgb(214, 224, 247)
    'Guest Room Classification Review' = [System.Drawing.Color]::FromArgb(214, 224, 247)
    # 174: access to check, the same review fill.
    'Power BI PPU Access Review' = [System.Drawing.Color]::FromArgb(214, 224, 247)
    'Workload Data Risk' = [System.Drawing.Color]::FromArgb(255, 228, 214)
    'Teams Trial Transition'   = [System.Drawing.Color]::FromArgb(255, 228, 214)
    'Copilot Watchlist'        = [System.Drawing.Color]::FromArgb(214, 224, 247)
    'AI Overlap Review'        = [System.Drawing.Color]::FromArgb(214, 224, 247)
    'AI Add-On Overlap'        = [System.Drawing.Color]::FromArgb(214, 224, 247)
    'Bundle Consolidation'     = [System.Drawing.Color]::FromArgb(214, 224, 247)
    'Bundle Opportunity'       = [System.Drawing.Color]::FromArgb(214, 224, 247)
    'Web-Only Mailbox'         = [System.Drawing.Color]::FromArgb(214, 224, 247)
    'E5 Upgrade'               = [System.Drawing.Color]::FromArgb(214, 224, 247)
    # peach #ff9f80 — stale sign-in
    'Stale Sign-In'            = [System.Drawing.Color]::FromArgb(255, 230, 220)
    # warm peach #ff8a65 — disabled, inactive hold
    'Disabled Account'         = [System.Drawing.Color]::FromArgb(255, 224, 210)
    'Disabled Shared Mailbox'  = [System.Drawing.Color]::FromArgb(255, 224, 210)
    'Inactive Hold With License' = [System.Drawing.Color]::FromArgb(255, 224, 210)
    'Inactive Hold'            = [System.Drawing.Color]::FromArgb(255, 224, 210)
    'Inactive Mailbox'         = [System.Drawing.Color]::FromArgb(255, 224, 210)
    # soft purple #8b7ed8 — add-on, visio, project, PBI, windows
    'Premium Add-On Review'    = [System.Drawing.Color]::FromArgb(225, 220, 240)
    'Duplicate Assignment'     = [System.Drawing.Color]::FromArgb(225, 220, 240)
    'Free License Overlap'     = [System.Drawing.Color]::FromArgb(225, 220, 240)
    'Suite Inversion'          = [System.Drawing.Color]::FromArgb(225, 220, 240)
    'Windows License Review'   = [System.Drawing.Color]::FromArgb(225, 220, 240)
    'Seeded Visio Overlap'     = [System.Drawing.Color]::FromArgb(225, 220, 240)
    'PBI PPU Overlap'          = [System.Drawing.Color]::FromArgb(225, 220, 240)
    # navy #5b89b6 — admin, copilot reclaim
    'Admin Review'             = [System.Drawing.Color]::FromArgb(210, 225, 240)
    'Dormant Admin Review'     = [System.Drawing.Color]::FromArgb(210, 225, 240)
    'Copilot Reclaim'          = [System.Drawing.Color]::FromArgb(210, 225, 240)
    # deep teal #2ec4b6 — teams unbundling, automation
    'Inactive Teams Entitlement' = [System.Drawing.Color]::FromArgb(200, 240, 235)
    'Automation Account'       = [System.Drawing.Color]::FromArgb(200, 240, 235)
    'Legacy Service Account'   = [System.Drawing.Color]::FromArgb(200, 240, 235)
    'Inactive Audio Conferencing' = [System.Drawing.Color]::FromArgb(200, 240, 235)
    'Forwarding Mailbox Review' = [System.Drawing.Color]::FromArgb(200, 240, 235)
    # pink #ef6ea7 — dormant, no activity, never signed in
    'Dormant'                  = [System.Drawing.Color]::FromArgb(248, 215, 230)
    'Never Signed In'          = [System.Drawing.Color]::FromArgb(248, 215, 230)
    'No Activity'              = [System.Drawing.Color]::FromArgb(248, 215, 230)
    'Unlicensed With Data'     = [System.Drawing.Color]::FromArgb(248, 215, 230)
    # deep pink #d94070 — cloud PC, compliance, trial, storage warnings
    'Cloud PC Review'          = [System.Drawing.Color]::FromArgb(245, 205, 220)
    # BF-142: 150's dormancy arms now emit this as their own category; same family colour as
    # its low-usage sibling above, so the two Cloud PC lenses still read as one product area.
    'Dormant Cloud PC'         = [System.Drawing.Color]::FromArgb(245, 205, 220)
    'Licensing Compliance Gap' = [System.Drawing.Color]::FromArgb(245, 205, 220)
    'Compliance Gap'           = [System.Drawing.Color]::FromArgb(245, 205, 220)
    'Unlicensed CA Scope'      = [System.Drawing.Color]::FromArgb(245, 205, 220)
    'Mailbox Storage Warning'  = [System.Drawing.Color]::FromArgb(245, 205, 220)
    'OneDrive Storage Warning' = [System.Drawing.Color]::FromArgb(245, 205, 220)
    # 170's ARCHIVE_STORAGE arm (PR #284); TagDisplay puts it in the same family as its two
    # storage-warning siblings, so it takes their fill rather than the uncoloured default.
    'Archive Storage Warning'  = [System.Drawing.Color]::FromArgb(245, 205, 220)
    # 170's scenario-level fallback category (BF-056 data-hygiene arm). This cell holds the
    # category of the row's WINNING rec -- lowest Priority, first-encountered on a tie
    # (Helpers' Get-WinningRecommendation, via OutputWriter's $PrimaryCategory) -- and 170's
    # bare branch carries the scenario's own Priority 170, so it lands here whenever it is the
    # row's only finding. Pinned by tests/Scenarios.Tests.ps1's 'Storage Warning' category
    # assertion. (TagDisplay's never-primary list governs the heatmap's tag badges, not this.)
    'Storage Warning'          = [System.Drawing.Color]::FromArgb(245, 205, 220)
    'License Error'            = [System.Drawing.Color]::FromArgb(245, 205, 220)
    'Expensive Cold Storage'   = [System.Drawing.Color]::FromArgb(245, 205, 220)
    'Background Sync Only'     = [System.Drawing.Color]::FromArgb(245, 205, 220)
    # muted #6a6a8e — data gap, default
    'Unlicensed'               = [System.Drawing.Color]::FromArgb(230, 230, 235)
    'Room/Equipment'           = [System.Drawing.Color]::FromArgb(230, 230, 235)
    'Guest User'               = [System.Drawing.Color]::FromArgb(230, 230, 235)
    'Non-Human Account Review' = [System.Drawing.Color]::FromArgb(230, 230, 235)
}

# Assessment Tier cell colors. The category column answers WHAT was found, and its map grew
# holes as scenarios were added (57 emitted categories still have no fill, held in the ratchet
# in tests/SummaryXLS.Tests.ps1). This column answers what to DO about it, in three values that
# cannot drift: 1 = remove, 2 = right-size, 3 = compliance (modules/Classes.psm1's [int]$Tier).
# Keys are strings because the lookup reads cell .Text, not the underlying number.
#
# All three fills come from the category palette rather than new colours, and they are told
# apart by LIGHTNESS and blue channel, not hue alone, so red-green colour blindness does not
# collapse them: cream, then pale cyan, then the only dark fill in the workbook. Tier 3 reuses
# the deep pink that already means compliance next door, deliberately.
$tierCellColors = @{
    '1' = [System.Drawing.Color]::FromArgb(255, 224, 210)  # warm peach -- removal, the money tier
    '2' = [System.Drawing.Color]::FromArgb(200, 245, 243)  # teal -- right-sizing, a move not a delete
    '3' = [System.Drawing.Color]::FromArgb(245, 205, 220)  # deep pink -- compliance, usually a cost
}

# Keep in sync with the standalone workbook pass. EPPlus AutoSize measures widths
# before wrapping and cannot fit multiline rows. Leave room for word wrapping.
# Customer presentation runs after filtering and tab reconstruction. Keep original
# headers and machine tags available to all preceding readers.
function Format-LoaOfficeText {
    param([string]$Text)
    $Text = $Text -replace '\bSKUs\b','licenses' -replace '\bSKU\(s\)','licenses' -replace '\bSKU\b','license' -replace ' -- ',' — '
    $Text -creplace '€(\d{1,3}(?:[.,\u00a0\u202f]\d{3})+|\d+)[.,](\d{2})(?!\d|[.,]\d)', {
        $m = $_
        if ($Text.Substring($m.Index+$m.Length) -match '^\s*(?:/\s*mo|(?:per|a|each) month|monthly)' -or
            $Text.Substring(0,$m.Index) -match '\bmonthly (?:cost|price|rate)(?: is|:)?\s*$') { return $m.Value }
        $amount = [decimal](($m.Groups[1].Value -replace '\D','') + '.' + $m.Groups[2].Value)
        '€' + [math]::Round($amount,0,[MidpointRounding]::AwayFromZero).ToString('N0',[cultureinfo]::InvariantCulture)
    }
}

function Format-LoaOfficeSummary {
    param([string]$Text)
    $paragraphs = foreach ($paragraph in ((Format-LoaOfficeText $Text) -split '\r?\n\s*\r?\n')) {
        $parts = @($paragraph.Trim() -csplit '(?<=[.!?])\s+(?=[A-Z0-9])')
        $parts[0]
        if ($parts.Count -gt 1) {
            $notes = [Collections.Generic.List[string]]::new()
            foreach ($part in $parts[1..($parts.Count-1)]) {
                if ($part -match '^(?:The (?:€|conditional annual|annual)|Potential annual savings|Estimated annual)') {
                    if ($notes.Count) { ($notes -join "`n"); $notes.Clear() }
                    $part
                } else { $notes.Add("• $part") }
            }
            if ($notes.Count) { $notes -join "`n" }
        }
    }
    $paragraphs -join "`n"
}

function Set-LoaCustomerHeaders {
    param($Sheet,$Column,[string]$Title)
    $Sheet.Cells[1,$Column].Value = $Title
    foreach ($table in $Sheet.Tables) {
        if ($table.Address.Start.Row -eq 1 -and $Column -ge $table.Address.Start.Column -and $Column -le $table.Address.End.Column) {
            $table.Columns[$Column-$table.Address.Start.Column].Name = $Title
        }
    }
}

function Set-LoaCustomerView {
    param($Sheet,$Labels,$Overflow)
    $headers = @{}
    $names = @{
        'Assessment Summary'='Assessment'; 'Assessment Details'='Supporting Findings'
        'Primary finding confidence'='Assessment Confidence'
        'Estimated Annual Savings (EUR)'='Potential Annual Savings (€)'
        'Estimated Compliance Cost (EUR)'='Potential Annual Compliance Cost (€)'
        'SkuFriendlyName'='License'; 'Friendly Name'='License'
    }
    $end = $Sheet.Dimension.End.Row
    for ($c=1; $c -le $Sheet.Dimension.End.Column; $c++) {
        $head = $Sheet.Cells[1,$c].Text
        $headers[$head]=$c
        if ($head -eq 'Next Lifecycle Date' -and $Sheet.Name -eq 'SKU Inventory') {
            $Sheet.Column($c).Width=26
            for ($n=2; $n -le $end; $n++) {
                $date=[datetime]::MinValue
                $cell=$Sheet.Cells[$n,$c]
                if ([datetime]::TryParseExact($cell.Text,[string[]]@('dd/MM/yyyy','yyyy-MM-dd'),[cultureinfo]::InvariantCulture,[Globalization.DateTimeStyles]::None,[ref]$date)) {
                    $cell.Value=$date
                    $cell.Style.Numberformat.Format='[$-809]dd mmm yyyy'
                }
            }
        }
        if ($head -in 'All Tags','Assessment Tier','SkuId','SkuPartNumber') { $Sheet.Column($c).Hidden=$true }
        if ($head -match ' \(EUR\)$') {
            $limit = if ($Sheet.Name -eq 'Assessments' -and $Sheet.Tables.Count) { $Sheet.Tables[0].Address.End.Row } else { $end }
            $format = if ($head -match 'Monthly|Unit Price') { '€#,##0.00' } else { '€#,##0' }
            $Sheet.Cells[1,$c,$limit,$c].Style.Numberformat.Format=$format
        }
        if ($names.ContainsKey($head)) {
            Set-LoaCustomerHeaders $Sheet $c $names[$head]
            $Sheet.Column($c).Width=[math]::Max($Sheet.Column($c).Width, $names[$head].Length+6)
        }
    }
    if ($headers['Assessment Category'] -and $headers['All Tags']) {
        $null = $Sheet.Cells[1,$headers['Assessment Category']].AddComment('Accounts can appear on several tabs. Use Assessments for consolidated totals.', 'EASI')
    }
    # Auto-sizing on an unusually long license list can consume several screens.
    for ($c=1; $c -le $Sheet.Dimension.End.Column; $c++) {
        if ($Sheet.Column($c).Width -gt 48) { $Sheet.Column($c).Width=48 }
    }
    if ($end -lt 2) { return }
    if (!$headers['Assessment Summary'] -or !$headers['Assessment Details']) {
        # Older and Legacy exports have only one assessment column.
        foreach ($field in 'Assessment','Recommendation') {
            if (!$headers[$field]) { continue }
            $column=$headers[$field]
            $Sheet.Cells[2,$column,$end,$column].Style.WrapText=$false
            for ($r=2; $r -le $end; $r++) { $Sheet.Row($r).Height=18 }
            break
        }
        return
    }
    $sumCol=$headers['Assessment Summary']; $detailCol=$headers['Assessment Details']
    # Rejoin only the workbook writer's numbered text columns. Full Findings
    # stores the result in short lines before this workbook is saved.
    $continuations=@(for ($part=2; $headers.ContainsKey("Assessment Details (part $part)"); $part++) {
        $headers["Assessment Details (part $part)"]
    })
    $Sheet.Column($sumCol).Width=48
    $Sheet.Column($detailCol).Width=32
    $Sheet.Cells[2,$sumCol,$end,$sumCol].Style.WrapText=$false
    $Sheet.Cells[2,$detailCol,$end,$detailCol].Style.WrapText=$false
    if ($headers['Primary finding confidence']) {
        $null=$Sheet.Cells[1,$headers['Primary finding confidence']].AddComment('Confidence applies to the primary finding.', 'EASI')
    }
    for ($r=2; $r -le $end; $r++) {
        $summary = $Sheet.Cells[$r,$sumCol]
        $detail = $Sheet.Cells[$r,$detailCol]
        foreach ($column in $continuations) {
            $chunk=[string]$Sheet.Cells[$r,$column].Value
            if (!$chunk) { continue }
            if (!$chunk.StartsWith('Continued: ',[StringComparison]::Ordinal)) { throw 'Invalid assessment continuation.' }
            $detail.Value+=$chunk.Substring('Continued: '.Length)
        }
        if ($summary.Value) { $summary.Value=Format-LoaOfficeSummary $summary.Value }
        if ($detail.Value) {
            $findings = @(($detail.Value -split '\r?\n\r?\n') | ForEach-Object { Format-LoaOfficeText $_ })
            if ($findings.Count -gt 1 -and $headers['All Tags']) {
                $tags = $Sheet.Cells[$r,$headers['All Tags']].Text -split '\s*;\s*'
                if ($tags.Count -eq $findings.Count) {
                    for ($i=0; $i -lt $tags.Count; $i++) {
                        $label=$Labels[$tags[$i]]
                        if ($label) { $findings[$i]="$label`n$($findings[$i])" }
                    }
                }
            }
            $detail.Value=$findings -join "`n`n"
        }
        if (!$summary.Value -and $detail.Text -eq 'No Findings - active user with matching license profile.') {
            $summary.Value='No license issues identified.'
            $detail.Value=$null
        }
        # Keep the whole summary beside the amount for copying and filtering.
        # All account tabs use one line, independent of the narrative length.
        $Sheet.Row($r).Height=18
        $upn=$Sheet.Cells[$r,$headers['User Principal Name']].Text
        foreach ($cell in $summary,$detail) {
            $isSummary=$cell.Start.Column -eq $sumCol
            $limit=if ($isSummary) { 38 } else { 28 }
            if (!$cell.Value -or ($cell.Text.Length -le $limit -and $cell.Text -notmatch '[\r\n]')) { continue }
            $section=if ($isSummary) { 'Assessment' } else { 'Supporting Findings' }
            $key="$section|$upn"
            if (!$Overflow.Index.ContainsKey($key)) {
                $Overflow.Index[$key]=$Overflow.Rows.Count+2
                foreach ($line in ($cell.Text -split '\r?\n')) {
                    foreach ($chunk in [regex]::Matches($line,'.{1,100}(?:\s|$)|.{1,100}')) {
                        $Overflow.Rows.Add(@($upn,$section,$chunk.Value))
                    }
                }
            }
            $first=$Overflow.Index[$key]
            if (!$isSummary) { $cell.Value='View supporting findings ↗' }
            # EPPlus sets the cell value from Display when assigning a link.
            # Clear just the duplicate XML attribute afterwards. A long Display
            # can prevent desktop Excel from opening the workbook.
            $cell.Hyperlink=[OfficeOpenXml.ExcelHyperLink]::new("'Full Findings'!A$first",$cell.Value)
            $cell.Hyperlink.Display=$null
            if ($isSummary) {
                # Excel limits hyperlink ScreenTips to 255 characters. Longer
                # summaries get a readable note, including the final conditions.
                if ($cell.Text.Length -le 240) {
                    $cell.Hyperlink.ToolTip=$cell.Text
                } else {
                    $cell.Hyperlink.ToolTip='Open the complete assessment in Full Findings'
                    $noteLines=foreach ($line in ($cell.Text -split '\r?\n')) {
                        foreach ($part in [regex]::Matches($line,'.{1,62}(?:\s|$)|.{1,62}')) { $part.Value.TrimEnd() }
                    }
                    $note=$cell.AddComment(($noteLines -join [Environment]::NewLine),'Assessment')
                    $note.AutoFit=$true
                }
            }
            $cell.Style.Font.UnderLine=$true
        }
    }
    if ($continuations.Count) {
        $names=@(foreach ($column in $continuations) { $Sheet.Cells[1,$column].Text })
        $null=Remove-LoaHiddenColumn -Worksheet $Sheet -Name $names
    }
}

function Add-LoaFullFindings {
    param($Workbook,$Rows)
    if (!$Rows.Count) { return }
    $ws=$Workbook.Worksheets.Add('Full Findings')
    $ws.View.FreezePanes(2,1)
    $ws.Column(1).Width=42; $ws.Column(2).Width=26; $ws.Column(3).Width=68
    $r=1
    foreach ($values in (@(,@('Account','Section','Full text')) + $Rows.ToArray())) {
        for ($c=1; $c -le 3; $c++) { $ws.Cells[$r,$c].Value=$values[$c-1] }
        if ($r -gt 1) { $ws.Row($r).Height=3+16*[math]::Ceiling($values[2].Length/46) }
        $r++
    }
    $range=$ws.Cells[1,1,($r-1),3]
    $range.Style.WrapText=$true
    $range.Style.VerticalAlignment='Top'
    $ws.Tables.Add($range,'FullFindings').TableStyle='Medium6'
}

function Set-LoaSavingsView {
    param($Sheet,$Accounts,$Source)
    if (!$Accounts -or !$Accounts.Dimension -or $Sheet.Cells[1,3].Text -ne 'Estimated Annual Savings (EUR)') { return }
    $fields=@{}
    for ($c=1; $c -le $Accounts.Dimension.End.Column; $c++) { $fields[$Accounts.Cells[1,$c].Text]=$c }
    $saving=$fields['Estimated Annual Savings (EUR)']; $cost=$fields['Estimated Compliance Cost (EUR)']
    if (!$saving) { return }
    [decimal]$assigned=0; [decimal]$coverage=0
    for ($r=2; $r -le $Accounts.Dimension.End.Row; $r++) {
        $assigned+=ConvertTo-LoaDecimal $Accounts.Cells[$r,$saving].Value
        if ($cost) { $coverage+=ConvertTo-LoaDecimal $Accounts.Cells[$r,$cost].Value }
    }
    $tiles=@()
    if ([IO.Path]::GetFileName($Source) -match '^M365_LicenseOptimization_(\d{8}_\d{6})\.xlsx$') {
        $path=Join-Path (Split-Path $Source) "M365_OptimizationHeatmap_$($Matches[1]).html"
        if ((Test-Path -LiteralPath $path) -and (Get-Content -Raw -LiteralPath $path) -match 'const TILES\s*=\s*(\[.*\]);') {
            $data=@($Matches[1] | ConvertFrom-Json)
            if ($data.Count -and $data[0].PSObject.Properties['savingsExact']) { $tiles=$data }
        }
    }
    if ($ReportSnapshot -and $ReportSnapshot.Tiles.Count) { $tiles=$ReportSnapshot.Tiles }
    $rows=[Collections.Generic.List[object]]::new()
    $totals=[ordered]@{'Savings on assigned licenses'=$assigned}
    [decimal]$shown=0
    if ($tiles.Count) {
        # Read the same exact amounts as Word. A count-only tile never claims
        # secondary savings. Tenant products stay out of the account chart.
        foreach ($tile in $tiles) {
            $amount=(ConvertTo-LoaDecimal $tile.savingsExact)+(ConvertTo-LoaDecimal $tile.complianceSavings)
            if ($tile.kind -eq 'tenant') { $totals[$tile.base]=$amount; continue }
            if ($tile.countOnly) { $amount=$null }
            if (!$tile.users -and !$amount) { continue }
            $rows.Add(@($tile.base,$tile.users,$amount))
            $shown+=$amount
        }
        if ($shown -ne $assigned) { throw 'Heatmap categories do not reconcile with account savings. Check the paired reports.' }
    } else {
        for ($r=2; $r -le $Sheet.Dimension.End.Row; $r++) {
            $amount=$Sheet.Cells[$r,3].Value
            $rows.Add(@($Sheet.Cells[$r,1].Text,$Sheet.Cells[$r,2].Value,$amount))
            $shown+=ConvertTo-LoaDecimal $amount
        }
        if ($assigned -gt $shown) { $rows.Add(@('Savings from other findings on review-only accounts',$null,($assigned-$shown))) }
        if ($shown -gt $assigned) { throw 'Category totals exceed the account savings in the source workbook.' }
    }
    if (!$rows.Count -and $Sheet.Cells[2,1].Text -eq 'No Findings') {
        $rows.Add(@('No Findings',($Accounts.Dimension.End.Row-1),0))
    }
    # The pivot can contain only Copilot Active accounts, filtered above.
    # Keep one blank table row so tenant totals stay outside the category chart.
    $lastCategoryRow=[math]::Max(2,$rows.Count+1)
    $oldEnd=$Sheet.Dimension.End.Row
    if ($Sheet.Tables.Count -and $oldEnd -gt 1) {
        $oldEnd=$Sheet.Tables[0].Address.End.Row
        if ($oldEnd -lt $lastCategoryRow) { $Sheet.InsertRow($oldEnd,($lastCategoryRow-$oldEnd)) }
        if ($oldEnd -gt $lastCategoryRow) { $Sheet.DeleteRow(($lastCategoryRow+1),($oldEnd-$lastCategoryRow)) }
    }
    if ($Sheet.Dimension.End.Row -ge 2) { $Sheet.Cells[2,1,$Sheet.Dimension.End.Row,3].Clear() }
    $r=2
    # Exact savings stay primary. Within a tie retain the paired heatmap's
    # order, including split and residual rows. Rebuild the same tie keys
    # from the account pivot if no heatmap was requested.
    $ranked = @(if ($tiles.Count) {
        # Only the sort key treats a count-only blank like a zero-value tile.
        # The value written to the worksheet must remain blank.
        $rows | Sort-Object -Stable { [decimal]$_[2] } -Descending
    } else {
        $rows | Sort-Object -Stable -Culture en-US -CaseSensitive @{Expression={ [decimal]$_[2] };Descending=$true},
            @{Expression={ [int]$_[1] };Descending=$true},{ $_[0] }
    })
    foreach ($row in $ranked) {
        for ($c=1; $c -le 3; $c++) { $Sheet.Cells[$r,$c].Value=$row[$c-1] }
        $r++
    }
    Set-LoaCustomerHeaders $Sheet 2 'Accounts'
    $trialNotice=if ($ReportSnapshot -and $ReportSnapshot['Public']) { $ReportSnapshot.Public['TrialNotice'] }
    if ($trialNotice) {
        Set-LoaCustomerHeaders $Sheet 3 'Annual Optimization Potential (€)'
        $Sheet.Cells[$r,1,$r,3].Merge=$true
        $Sheet.Cells[$r,1].Value=$trialNotice
        $Sheet.Cells[$r,1].Style.WrapText=$true
        $Sheet.Cells[$r,1].Style.Font.Bold=$true
        $Sheet.Row($r).Height=54
    }
    if (!$Sheet.Tables.Count) { $Sheet.Tables.Add($Sheet.Cells[1,1,$lastCategoryRow,3],'RecSummary').TableStyle='Medium6' }
    $Sheet.Column(1).Width=62; $Sheet.Column(2).Width=16; $Sheet.Column(3).Width=34
    $r+=2
    $Sheet.Cells[$r,1].Value='Annual amounts at full precision'
    $Sheet.Cells[$r,1].Style.Font.Bold=$true
    if ($ReportSnapshot -and !$tiles.Count) {
        $totals['Unassigned Licenses']=$ReportSnapshot.Facts.Pool
        # The plan is independent of the workbook. Never use an unexplained difference as a saving.
        [decimal]$rooms=0
        foreach ($phase in $ReportSnapshot.Plan.Phases) {
            foreach ($package in $phase.Packages) {
                if ($package.Tags -contains 'TEAMS_ROOMS_BASIC') { $rooms+=ConvertTo-LoaDecimal $package.SavingsEUR }
            }
        }
        if ($rooms) { $totals['Teams Rooms Pro to Basic']=$rooms }
    }
    [decimal]$total=0
    foreach ($value in $totals.Values) { $total+=$value }
    if ($ReportSnapshot -and $total -ne $ReportSnapshot.Facts.Potential) { throw 'Customer workbook and snapshot disagree.' }
    if ($tiles.Count -or $ReportSnapshot) { $totals['Potential Annual Savings']=$total }
    if ($cost) { $totals['Potential Compliance Costs']=$coverage }
    foreach ($entry in $totals.GetEnumerator()) {
        $r++
        $Sheet.Cells[$r,1].Value=if ($trialNotice -and $entry.Key -eq 'Potential Annual Savings') {
            'Annual Optimization Potential'
        } elseif ($trialNotice -and $entry.Key -eq 'Savings on assigned licenses') {
            'Optimization potential on assigned licenses'
        } else { $entry.Key }
        $Sheet.Cells[$r,3].Value=$entry.Value
        $Sheet.Cells[$r,3].Style.Numberformat.Format='€#,##0.00'
    }
    $r+=2
    foreach ($note in @('Accounts can appear in several categories. Each saving counts once.',
        'On review or compliance rows, savings come from other findings on the same accounts.',
        'Compliance costs are separate. Annual estimates above are rounded for display.',
        'Savings of the findings on one account can overlap. The account total counts each license once.')) {
        $Sheet.Cells[$r,1,$r,3].Merge=$true
        $Sheet.Cells[$r,1].Value=$note
        $r++
    }
}

# Applies the two assessment fills to one worksheet: the category cell by $catCellColors and
# the tier cell by $tierCellColors, each located by the same dual header names Pass 1 uses.
#
# BOTH passes call this, and that is the point. Pass 2 rebuilds a category tab by DELETING it
# and re-exporting the rows, which writes fresh cells carrying none of Pass 1's styling, so
# every rebuilt topic tab shipped with an uncoloured category cell -- and, once the tier column
# was coloured, an uncoloured tier cell beside it. Re-applying the fills there means writing
# this logic twice unless it lives in one place, and two copies of a colour rule are how the
# workbook map and the heatmap palette drifted apart in the first place.
#
# Idempotent by construction: it only reads cell text and sets a fill, so running it over a
# sheet Pass 1 already painted changes nothing. It deliberately does NOT rename or backfill
# anything -- by the time Pass 2 runs, those values have been renamed once already.
function Set-LoaAssessmentFills {
    param([Parameter(Mandatory)][object]$Worksheet)

    if (-not $Worksheet.Dimension) { return 0 }
    $lastFillRow = $Worksheet.Dimension.End.Row
    $lastFillCol = $Worksheet.Dimension.End.Column
    if ($lastFillRow -lt 2) { return 0 }

    $catColumn = -1; $tierColumn = -1
    for ($fc = 1; $fc -le $lastFillCol; $fc++) {
        $hdr = $Worksheet.Cells[1, $fc].Text
        if ($hdr -eq 'Recommendation Category' -or $hdr -eq 'Assessment Category') { $catColumn = $fc }
        # The Executive Summary's bare 'Tier' column is a different thing (it holds
        # 'Overview'/'Sub' as well as numbers) and is deliberately not matched here.
        if ($hdr -eq 'Recommendation Tier' -or $hdr -eq 'Assessment Tier') { $tierColumn = $fc }
    }
    if ($catColumn -lt 1 -and $tierColumn -lt 1) { return 0 }

    $filledCells = 0
    for ($fr = 2; $fr -le $lastFillRow; $fr++) {
        if ($catColumn -gt 0) {
            $catText = $Worksheet.Cells[$fr, $catColumn].Text
            if ($catCellColors.ContainsKey($catText)) {
                $Worksheet.Cells[$fr, $catColumn].Style.Fill.PatternType = [OfficeOpenXml.Style.ExcelFillStyle]::Solid
                $Worksheet.Cells[$fr, $catColumn].Style.Fill.BackgroundColor.SetColor($catCellColors[$catText])
                $filledCells++
            }
        }
        # An empty tier is a row with no finding -- by far the most common row in a healthy
        # tenant -- and stays unfilled on purpose: a fill means "there is something to act on",
        # so a fourth colour for "nothing" would read as a fourth tier. An unknown value is
        # left alone rather than guessed at.
        if ($tierColumn -gt 0) {
            $tierText = $Worksheet.Cells[$fr, $tierColumn].Text
            if ($tierCellColors.ContainsKey($tierText)) {
                $Worksheet.Cells[$fr, $tierColumn].Style.Fill.PatternType = [OfficeOpenXml.Style.ExcelFillStyle]::Solid
                $Worksheet.Cells[$fr, $tierColumn].Style.Fill.BackgroundColor.SetColor($tierCellColors[$tierText])
                $filledCells++
            }
        }
    }
    return $filledCells
}

# Removes every column whose header (row 1) is listed in $Name from ONE worksheet, in place, and returns how many it removed.
#
# The columns go right to left, one at a time, so that a removal never shifts a column still waiting for its turn. EPPlus 4.5
# (ImportExcel 7.8.10) shrinks a worksheet's Excel table with its columns -- the range and the table's column list both, a column in
# the middle of the table included -- but it leaves the table's declared column count (tableColumns/@count) at the OLD number while the
# part lists fewer columns. Measured with Excel 16: it opens such a file without a repair, so the stale count is not what Excel
# rejects; the part still contradicts itself, so the count is written back from the columns the part really lists. Deleting the table
# and adding it again does NOT work here: EPPlus 4.5 keeps the deleted table's part in the package beside the new one, so the sheet
# would end up with two overlapping tables.
# EPPlus 4.5's DeleteColumn also leaves a sheet's conditional formats where they were (measured: a format on column C still covers column C after
# column B is deleted), so one that sits to the right of a removed column would end up over the wrong column; no run reaches that today, because
# every conditionally formatted column that ExcelWriter writes lies to the left of the hidden ones.
function Remove-LoaHiddenColumn {
    param(
        [Parameter(Mandatory)][object]$Worksheet,
        [Parameter(Mandatory)][string[]]$Name
    )

    if (-not $Worksheet.Dimension) { return 0 }
    $hidden = [System.Collections.Generic.HashSet[string]]::new([string[]]$Name, [System.StringComparer]::OrdinalIgnoreCase)
    $columns = [System.Collections.Generic.List[int]]::new()
    for ($c = 1; $c -le $Worksheet.Dimension.End.Column; $c++) {
        if ($hidden.Contains($Worksheet.Cells[1, $c].Text)) { $columns.Add($c) }
    }
    if ($columns.Count -eq 0) { return 0 }

    for ($i = $columns.Count - 1; $i -ge 0; $i--) { $Worksheet.DeleteColumn($columns[$i]) }

    foreach ($table in $Worksheet.Tables) {
        $namespaces = [System.Xml.XmlNamespaceManager]::new($table.TableXml.NameTable)
        $namespaces.AddNamespace('d', 'http://schemas.openxmlformats.org/spreadsheetml/2006/main')
        $listed = $table.TableXml.SelectSingleNode('/d:table/d:tableColumns', $namespaces)
        if ($null -eq $listed) { continue }
        $listed.SetAttribute('count', [string]$listed.SelectNodes('d:tableColumn', $namespaces).Count)
    }
    return $columns.Count
}

$changesApplied = 0

# From here to the rename at the end, everything runs inside ONE try block, deliberately not re-indented (the orchestrator's Stage 3-6 wrap does the same):
# a failure anywhere in it -- the copy, a pass, the rename -- ends in the catch block, which says that no customer workbook was written, and in the finally
# block, which removes the working copy.
try {

Copy-Item -LiteralPath $SourceXlsx -Destination $workXlsx -Force
if ($env:LOA_OUTPUT_PROFILE -ne 'Secure') {
    Write-Host "[INFO] Working copy: partial-M365_LicenseAssessment_$ts.xlsx (it becomes M365_LicenseAssessment_$ts.xlsx once every pass has finished)" -ForegroundColor Cyan
}

# ══════════════════════════════════════════════════════════════════════════════
# PASS 1: EPPlus in-memory changes (renames, category values, chart, cleanup)
# ══════════════════════════════════════════════════════════════════════════════
$pkg = Open-ExcelPackage -Path $workXlsx

# ── Rename headers + category values across all tabs ─────────────────────────
foreach ($ws in $pkg.Workbook.Worksheets) {
    if (-not $ws.Dimension) { continue }
    $lastRow = $ws.Dimension.End.Row
    $lastCol = $ws.Dimension.End.Column

    $catCol = -1; $confCol = -1
    for ($c = 1; $c -le $lastCol; $c++) {
        $headerVal = $ws.Cells[1, $c].Text
        if ($headerRenames.ContainsKey($headerVal)) {
            $ws.Cells[1, $c].Value = $headerRenames[$headerVal]
            $changesApplied++
        }
        if ($headerVal -eq 'Recommendation Category' -or $headerVal -eq 'Assessment Category') {
            $catCol = $c
        }
        if ($headerVal -in 'Recommendation Confidence','Assessment Confidence','Primary finding confidence') {
            $confCol = $c
        }
        # No tier column is located here: the fills are Set-LoaAssessmentFills's job now, and it
        # does its own header scan. Only the rename and the confidence backfill are left.
    }

    # Renames first, fills after: the category fill is keyed on the RENAMED value ('OK' becomes
    # 'No Findings', which carries its own colour), so painting before the rename would miss it.
    if ($catCol -gt 0 -and $lastRow -ge 2) {
        for ($r = 2; $r -le $lastRow; $r++) {
            $cellVal = $ws.Cells[$r, $catCol].Text
            if ($categoryRenames.ContainsKey($cellVal)) {
                $ws.Cells[$r, $catCol].Value = $categoryRenames[$cellVal]
                $changesApplied++
            }
            # Fill empty confidence with "High" (No Findings / Unlicensed are factual)
            if ($confCol -gt 0) {
                $confVal = $ws.Cells[$r, $confCol].Text
                if (-not $confVal -or $confVal -eq '') {
                    $ws.Cells[$r, $confCol].Value = 'High'
                    $changesApplied++
                }
            }
        }
    }

    $null = Set-LoaAssessmentFills -Worksheet $ws
}

# ── Collect tab rebuild data from User Report BEFORE deleting tabs ───────────
# Pass 2 appends replacement tabs. Keep the order from the category map
# even when several tabs need rebuilding for the same run.
$tabRebuildData = [ordered]@{}
$userReport = $pkg.Workbook.Worksheets['User Report']
if ($userReport -and $userReport.Dimension) {
    $urLastRow = $userReport.Dimension.End.Row
    $urLastCol = $userReport.Dimension.End.Column
    $urCatCol = -1; $urTagsCol = -1; $urLicCol = -1
    for ($c = 1; $c -le $urLastCol; $c++) {
        $h = $userReport.Cells[1, $c].Text
        if ($h -eq 'Assessment Category') { $urCatCol = $c }
        if ($h -eq 'All Tags') { $urTagsCol = $c }
        if ($h -eq 'Assigned Licenses') { $urLicCol = $c }
    }

    if ($urCatCol -gt 0) {
        foreach ($tabName in $tabCategoryMap.Keys) {
            $existingTab = $pkg.Workbook.Worksheets[$tabName]
            if (-not $existingTab) { continue }

            $matchCats = [System.Collections.Generic.HashSet[string]]::new(
                [string[]]$tabCategoryMap[$tabName], [System.StringComparer]::OrdinalIgnoreCase)
            $matchTags = [string[]]$(if ($tabTagMap.Contains($tabName)) { $tabTagMap[$tabName] } else { @() })

            $matchCount = 0
            for ($r = 2; $r -le $urLastRow; $r++) {
                $rowTags = if ($urTagsCol -gt 0) { $userReport.Cells[$r, $urTagsCol].Text } else { '' }
                $rowLic = if ($urLicCol -gt 0) { $userReport.Cells[$r, $urLicCol].Text } else { '' }
                if (Test-LoaTabRowMatch -Category $userReport.Cells[$r, $urCatCol].Text -AllTags $rowTags -MatchCats $matchCats -MatchTags $matchTags -AssignedLicenses $rowLic) { $matchCount++ }
            }

            $oldCount = if ($existingTab.Dimension) { $existingTab.Dimension.End.Row - 1 } else { 0 }
            if ($matchCount -ne $oldCount) {
                $tabRebuildData[$tabName] = @{ OldCount = $oldCount; NewCount = $matchCount }
                # Delete the old tab (removes stale table definitions)
                $pkg.Workbook.Worksheets.Delete($existingTab)
            } else {
                if ($env:LOA_OUTPUT_PROFILE -ne 'Secure') {
                    Write-Host "[INFO] Tab '$tabName': $oldCount rows — already matches" -ForegroundColor DarkGray
                }
            }
        }
    }
}

# ── Clean Assessments summary tab (remove zero-cost + excluded categories) ───
$recTab = $pkg.Workbook.Worksheets['Recommendations']
if (-not $recTab) { $recTab = $pkg.Workbook.Worksheets['Assessments'] }

if ($recTab -and $recTab.Dimension) {
    $lastRow = $recTab.Dimension.End.Row
    $lastCol = $recTab.Dimension.End.Column

    $pivotCatCol = 1; $pivotCostCol = -1
    for ($c = 1; $c -le $lastCol; $c++) {
        $h = $recTab.Cells[1, $c].Text
        if ($h -match 'Category') { $pivotCatCol = $c }
        if ($h -match 'Cost') { $pivotCostCol = $c }
    }

    for ($r = $lastRow; $r -ge 2; $r--) {
        $cellVal = $recTab.Cells[$r, $pivotCatCol].Text
        $costVal = if ($pivotCostCol -gt 0) { $recTab.Cells[$r, $pivotCostCol].Value } else { $null }
        $isZeroCost = ($null -ne $costVal -and (ConvertTo-LoaDecimal $costVal) -eq 0)
        if ($removeCategories.Contains($cellVal) -or $isZeroCost) {
            $reason = if ($removeCategories.Contains($cellVal)) { $cellVal } else { "$cellVal (zero cost)" }
            $recTab.DeleteRow($r)
            $changesApplied++
            if ($env:LOA_OUTPUT_PROFILE -ne 'Secure') {
                Write-Host "[INFO] Removed '$reason' row from summary tab" -ForegroundColor Yellow
            }
        }
    }

    # ── Merge duplicate category rows (caused by category renames, e.g. OK → No Findings; the
    # old Dormant Cloud PC → Cloud PC Review shim was REMOVED in BF-142, which split those two
    # lenses on every surface -- re-adding a rename here would fold them back together in the
    # customer workbook alone, guarded by a source-invariant test) ──
    $mergeLastRow = $recTab.Dimension.End.Row
    # Find all numeric columns (Users count, Annual Amount) for summing
    $pivotUserCol = -1
    for ($c = 1; $c -le $lastCol; $c++) {
        $h = $recTab.Cells[1, $c].Text
        if ($h -match 'Users|Count') { $pivotUserCol = $c }
    }
    # Reverse scan: if category matches a later row, merge into the first occurrence and delete the duplicate
    $seenCats = @{}
    for ($r = 2; $r -le $mergeLastRow; $r++) {
        $cat = $recTab.Cells[$r, $pivotCatCol].Text
        if ($seenCats.ContainsKey($cat)) {
            $keepRow = $seenCats[$cat]
            # Sum numeric columns into the kept row
            if ($pivotUserCol -gt 0) {
                $existingUsers = $recTab.Cells[$keepRow, $pivotUserCol].Value
                $dupeUsers     = $recTab.Cells[$r, $pivotUserCol].Value
                if ($null -ne $existingUsers -and $null -ne $dupeUsers) {
                    $recTab.Cells[$keepRow, $pivotUserCol].Value = [int]$existingUsers + [int]$dupeUsers
                }
            }
            if ($pivotCostCol -gt 0) {
                $existingCost = $recTab.Cells[$keepRow, $pivotCostCol].Value
                $dupeCost     = $recTab.Cells[$r, $pivotCostCol].Value
                if ($null -ne $existingCost -and $null -ne $dupeCost) {
                    $recTab.Cells[$keepRow, $pivotCostCol].Value = (ConvertTo-LoaDecimal $existingCost) + (ConvertTo-LoaDecimal $dupeCost)
                }
            }
            if ($env:LOA_OUTPUT_PROFILE -ne 'Secure') {
                Write-Host "[INFO] Merged duplicate '$cat' summary row (row $r into row $keepRow)" -ForegroundColor Yellow
            }
            $recTab.DeleteRow($r)
            $r--; $mergeLastRow--
            $changesApplied++
        } else {
            $seenCats[$cat] = $r
        }
    }

    # Rename tab before chart rebuild (chart refs use current tab name)
    if ($recTab.Name -eq 'Recommendations') {
        $recTab.Name = 'Assessments'
        $changesApplied++
        if ($env:LOA_OUTPUT_PROFILE -ne 'Secure') {
            Write-Host "[INFO] Renamed tab: Recommendations → Assessments" -ForegroundColor Green
        }
    }

    # Delete old chart and rebuild
    $chartNames = @($recTab.Drawings | ForEach-Object { $_.Name })
    foreach ($name in $chartNames) {
        $recTab.Drawings.Remove($name)
        if ($env:LOA_OUTPUT_PROFILE -ne 'Secure') {
            Write-Host "[INFO] Removed old chart: $name" -ForegroundColor Yellow
        }
    }


}

# ── Fix conditional formatting on User Report ────────────────────────────────
$userReport = $pkg.Workbook.Worksheets['User Report']
if ($userReport) {
    foreach ($cf in $userReport.ConditionalFormatting) {
        if ($cf.Formula -and $cf.Formula -match '<>"OK"') {
            $cf.Formula = $cf.Formula -replace '<>"OK"', '<>"No Findings"'
            $changesApplied++
            if ($env:LOA_OUTPUT_PROFILE -ne 'Secure') {
                Write-Host "[INFO] Fixed conditional formatting: OK → No Findings" -ForegroundColor Green
            }
        }
    }
}

# ── Remove Executive Summary tab ─────────────────────────────────────────────
$execTab = $pkg.Workbook.Worksheets['Executive Summary']
if ($execTab) {
    $pkg.Workbook.Worksheets.Delete($execTab)
    $changesApplied++
    if ($env:LOA_OUTPUT_PROFILE -ne 'Secure') {
        Write-Host "[INFO] Removed Executive Summary tab (use HTML/Word for exec summary)" -ForegroundColor Yellow
    }
}

# ── Save Pass 1 ──────────────────────────────────────────────────────────────
Close-ExcelPackage $pkg

# ══════════════════════════════════════════════════════════════════════════════
# PASS 2: Rebuild category tabs using Export-Excel (consistent table formatting)
# ══════════════════════════════════════════════════════════════════════════════
# The category tabs Pass 2 re-exports, by name: they are written without the hidden columns, so Pass 3 leaves them alone.
$rebuiltTabs = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
if ($tabRebuildData.Count -gt 0) {
    # Import User Report data as PSObjects (headers already renamed in Pass 1)
    # FIX 1 (whole-branch review): column 98 'Savings Breakdown' carries RAW per-assessment
    # figures -- pre-cap, pre-Tier-1-supersede -- that do not reconcile with 'Estimated
    # Annual Savings (EUR)' shown next to it. ExcelWriter.psm1 already excludes it from its
    # own "User Report"/category-tab exports, but a legacy or externally-produced source
    # workbook could still carry it there -- exclude it again on this independent rebuild,
    # same belt-and-braces reasoning as the DR-008 sanitizer re-applied at this call site
    # below (a value could still start with '=' even after ExcelWriter.psm1's own fix).
    # The exclusion is the whole $customerHiddenColumns list now: ExcelWriter.psm1 KEEPS the audit-log evidence columns, and this
    # import still sees them on 'User Report' (Pass 3 has not run yet), so they must not reach the rebuilt tab.
    # Select-Object -ExcludeProperty on an absent property is a documented no-op, not a throw.
    $allUsers = @(Import-Excel -Path $workXlsx -WorksheetName 'User Report' | Select-Object -ExcludeProperty $customerHiddenColumns)

    foreach ($tabName in $tabRebuildData.Keys) {
        $info = $tabRebuildData[$tabName]
        $matchCats = [System.Collections.Generic.HashSet[string]]::new(
            [string[]]$tabCategoryMap[$tabName], [System.StringComparer]::OrdinalIgnoreCase)
        $matchTags = [string[]]$(if ($tabTagMap.Contains($tabName)) { $tabTagMap[$tabName] } else { @() })

        $filtered = @($allUsers | Where-Object {
            $rowLic = if ($_.PSObject.Properties['Assigned Licenses']) { "$($_.'Assigned Licenses')" } else { '' }
            Test-LoaTabRowMatch -Category "$($_.'Assessment Category')" -AllTags "$($_.'All Tags')" -MatchCats $matchCats -MatchTags $matchTags -AssignedLicenses $rowLic
        })

        if ($filtered.Count -eq 0) { continue }

        # Export-Excel creates proper table with Medium6 style, frozen row, autofilter
        # ConvertTo-XlsxSafeRows (DR-008): this rebuild is its own independent Export-Excel
        # call site, separate from the one ExcelWriter.psm1 already sanitizes -- a value
        # read back via Import-Excel above could still start with '=' (e.g. a legacy source
        # workbook produced before that fix), so this must sanitize again here too.
        (ConvertTo-XlsxSafeRows -Rows $filtered) | Export-Excel -Path $workXlsx -WorksheetName $tabName `
            -TableName ($tabName -replace '[^A-Za-z0-9]', '') -TableStyle Medium6 `
            -FreezeTopRow -AutoFilter -AutoSize -PassThru | ForEach-Object {
            $ws = $_.Workbook.Worksheets[$tabName]
            if ($tabColors.ContainsKey($tabName)) {
                $ws.TabColor = $tabColors[$tabName]
            }
            # Currency format on cost columns
            [int]$lCol = $ws.Dimension.End.Column
            for ($c = 1; $c -le $lCol; $c++) {
                $hdr = $ws.Cells[1, $c].Text
                if ($hdr -match 'Cost \(EUR\)' -or $hdr -match 'Price \(EUR\)') {
                    $ws.Column($c).Style.Numberformat.Format = '€#,##0.00'
                }
            }
            # Export-Excel wrote fresh cells, so Pass 1's fills are gone from this tab. Re-apply
            # them through the same helper Pass 1 uses, or every rebuilt topic tab ships with an
            # uncoloured category and tier column while User Report shows both.
            $null = Set-LoaAssessmentFills -Worksheet $ws
            $_.Save()
            $_.Dispose()
        }

        [void]$rebuiltTabs.Add($tabName)
        $changesApplied++
        if ($env:LOA_OUTPUT_PROFILE -ne 'Secure') {
            Write-Host "[INFO] Tab '$tabName': rebuilt $($info.OldCount) → $($filtered.Count) rows (Export-Excel)" -ForegroundColor Green
        }
    }
}

# ==============================================================================
# PASS 3: the hidden columns come off every sheet Pass 2 did not just build
# ==============================================================================
# 'User Report', the category tabs this script keeps as ExcelWriter wrote them and the tabs it does not manage (for example 'Guest
# Account Review') still carry the columns of $customerHiddenColumns; a tab Pass 2 rebuilt was exported without them. The pass runs AFTER
# Pass 2 on purpose: the rebuild reads 'User Report' back from disk, so the rebuilt tabs stay free of the columns through their own
# -ExcludeProperty and not through this removal.
$hidePkg = Open-ExcelPackage -Path $workXlsx
$hiddenColumnsRemoved = 0
foreach ($ws in $hidePkg.Workbook.Worksheets) {
    if ($rebuiltTabs.Contains($ws.Name)) { continue }
    $removed = Remove-LoaHiddenColumn -Worksheet $ws -Name $customerHiddenColumns
    if ($removed -gt 0) {
        $hiddenColumnsRemoved += $removed
        if ($env:LOA_OUTPUT_PROFILE -ne 'Secure') {
            Write-Host "[INFO] Tab '$($ws.Name)': removed $removed column(s) the customer workbook does not show" -ForegroundColor Green
        }
    }
}
$recTab=$hidePkg.Workbook.Worksheets['Assessments']
$userReport=$hidePkg.Workbook.Worksheets['User Report']
# The detailed exporter omits the pivot if every account has no findings.
# Keep the normal customer totals and read-back checks, including tenant savings.
if (!$recTab -and $ReportSnapshot -and $userReport -and $ReportSnapshot.Accounts.Count -and
    !($ReportSnapshot.Accounts.Values | Where-Object { $_.Category -ne 'No Findings' -or $_.Savings -or $_.Compliance } | Select-Object -First 1)) {
    $recTab=$hidePkg.Workbook.Worksheets.Add('Assessments')
    $recTab.Cells[1,1].Value='Assessment Category'
    $recTab.Cells[1,2].Value='User Count'
    $recTab.Cells[1,3].Value='Estimated Annual Savings (EUR)'
    $recTab.Cells[2,1].Value='No Findings'
    $recTab.Cells[2,2].Value=$ReportSnapshot.Accounts.Count
    $recTab.Cells[2,3].Value=0
}
if ($recTab) {
    Set-LoaSavingsView $recTab $userReport $SourceXlsx
    [int]$newLastRow = if ($recTab.Tables.Count) { $recTab.Tables[0].Address.End.Row } else { $recTab.Dimension.End.Row }
    while ($newLastRow -gt 1 -and !(ConvertTo-LoaDecimal $recTab.Cells[$newLastRow,3].Value)) { $newLastRow-- }
    [int]$chartRows = $newLastRow - 1
    if ($chartRows -gt 0) {
        $chart = $recTab.Drawings.AddChart("AssessmentPieChart",
            [OfficeOpenXml.Drawing.Chart.eChartType]::BarClustered)
        $chart.Title.Text = if ($ReportSnapshot -and $ReportSnapshot['Public'] -and $ReportSnapshot.Public['TrialNotice']) {
            'Annual Optimization Potential by Assessment Category'
        } else { 'Potential Annual Savings by Assessment Category' }
        $chart.SetPosition(1, 0, 4, 0)
        $chart.SetSize(800, [Math]::Max(400, 26*$chartRows))
        $series = $chart.Series.Add(
            [OfficeOpenXml.ExcelAddress]::new(2, 3, $newLastRow, 3).Address,
            [OfficeOpenXml.ExcelAddress]::new(2, 1, $newLastRow, 1).Address
        )
        $null=$chart.Legend.Remove()
        $chart.DataLabel.ShowValue=$true
        $changesApplied++
        if ($env:LOA_OUTPUT_PROFILE -ne 'Secure') {
            Write-Host "[INFO] Rebuilt chart: Potential Annual Savings by Assessment Category — $chartRows categories" -ForegroundColor Green
        }
    }
}
$labels=@{}
if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
    Import-LoaMemoryModule 'modules/TagDisplay.psm1'
} else {
    $repoRoot = Split-Path -Parent $PSScriptRoot
    if (Test-Path "$repoRoot\modules\TagDisplay.psm1") {
        Import-Module "$repoRoot\modules\TagDisplay.psm1" -DisableNameChecking
    }
}
if (Get-Command Get-LoaTagDisplay -ErrorAction Ignore) { $labels=(Get-LoaTagDisplay).DisplayMap }
$overflow=@{Index=@{}; Rows=[Collections.Generic.List[object]]::new()}
foreach ($ws in $hidePkg.Workbook.Worksheets) {
    if ($ws.Dimension) { Set-LoaCustomerView $ws $labels $overflow }
}
Add-LoaFullFindings $hidePkg.Workbook $overflow.Rows
$inventory=$hidePkg.Workbook.Worksheets['SKU Inventory']
if ($inventory -and !$hidePkg.Workbook.Worksheets['License Inventory']) { $inventory.Name='License Inventory' }
$changesApplied += $hiddenColumnsRemoved
if ($ReportSnapshot) { Add-LoaReportWorkbookView $hidePkg $ReportSnapshot }
Close-ExcelPackage $hidePkg

# The one moment the finished name comes into existence: the rename of a working copy that every pass has saved. A rename inside one folder is atomic,
# so a reader finds the complete workbook or nothing.
Move-Item -LiteralPath $workXlsx -Destination $customerXlsx -Force
} catch {
    Write-Warning "No customer workbook was written by this run: M365_LicenseAssessment_$ts.xlsx was not created, because a step of this post-processor failed."
    throw
} finally {
    if (Test-Path -LiteralPath $workXlsx) {
        try { Remove-Item -LiteralPath $workXlsx -Force -ErrorAction Stop }
        catch { Write-Warning "The unfinished working copy $(Split-Path -Leaf $workXlsx) could not be removed. It is no customer workbook; delete it." }
    }
}

if ($env:LOA_OUTPUT_PROFILE -ne 'Secure') {
    Write-Host "`n[DONE] Customer-facing XLSX created: $customerXlsx" -ForegroundColor Green
    Write-Host "[DONE] $changesApplied change(s) applied" -ForegroundColor Green
}
