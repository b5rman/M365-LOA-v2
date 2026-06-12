#Requires -Version 7.0
<#
.SYNOPSIS
    Standalone post-processor: renders the remediation plan dashboard
    (M365_RemediationPlan_<ts>.html) from a completed audit's CSVs.
    Separate deliverable from the assessment heatmap -- this is the
    proposal-conversation artifact (spec 2026-06-12-remediation-plan-design.md).
#>
[CmdletBinding()]
param(
    [string]$OutputFolder = (Join-Path $PSScriptRoot 'output'),
    [string]$ReportCsv,          # explicit user CSV; else newest M365_LicenseOptimization_*.csv in OutputFolder
    [string]$TenantName = ''     # optional display name; orchestrator passes it; else derived (see below)
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# ── HTML-escape helper (PS-side, for values interpolated into the HTML here-string) ──
# KEEP IN SYNC with ConvertTo-HtmlSafe in M365-Heatmap.ps1
function ConvertTo-HtmlSafe {
    param([string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    return ($Text -replace '&', '&amp;' -replace '<', '&lt;' -replace '>', '&gt;' -replace '"', '&quot;' -replace "'", '&#39;')
}

# ── Single-line JSON serializer ──────────────────────────────────────────────────
# KEEP IN SYNC with To-JsonString in M365-Heatmap.ps1
# NOTE: this copy deliberately uses -Depth 12, NOT the heatmap's -Depth 5.
# The remediation plan object nests Users[] inside Packages[] inside Phases[]
# (depth ~7 to leaf values). -Depth 5 would serialize inner hashtables as the
# literal string "System.Collections.Hashtable", silently breaking the Task-3
# user-detail modal. Do NOT reduce depth here to match the heatmap.
function To-JsonString([object]$obj) {
    return (ConvertTo-Json -InputObject $obj -Depth 12 -Compress)
}

# ── Resolve ReportCsv ────────────────────────────────────────────────────────────
if (-not $ReportCsv) {
    $candidates = @(Get-ChildItem -Path $OutputFolder -Filter 'M365_LicenseOptimization_*.csv' -ErrorAction SilentlyContinue |
                    Where-Object { $_.Name -notmatch 'SkuInventory|ServicePlan' } |
                    Sort-Object LastWriteTime -Descending)
    if (-not $candidates) {
        throw "No M365_LicenseOptimization_*.csv found in '$OutputFolder'. Use -ReportCsv to specify a file."
    }
    $ReportCsv = $candidates[0].FullName
}

if (-not (Test-Path -LiteralPath $ReportCsv)) {
    throw "Report CSV not found: $ReportCsv"
}

# ── Extract run timestamp from filename ─────────────────────────────────────────
$runStamp = $null
if ([System.IO.Path]::GetFileName($ReportCsv) -match '_(\d{8}_\d{6})\.csv$') {
    $runStamp = $Matches[1]
}
if (-not $runStamp) { $runStamp = (Get-Date).ToString('yyyyMMdd_HHmmss') }

# ── Pair same-run SKU Inventory CSV ─────────────────────────────────────────────
# Resolve-Path guards bare-filename relative paths passed via -ReportCsv
$reportFolder = Split-Path -Parent (Resolve-Path -LiteralPath $ReportCsv)
$skuCsvPath = $null
$skuCandidates = @(Get-ChildItem -Path $reportFolder -Filter "M365_SkuInventory_$runStamp.csv" -ErrorAction SilentlyContinue)
if ($skuCandidates) {
    $skuCsvPath = $skuCandidates[0].FullName
} else {
    $skuCandidates = @(Get-ChildItem -Path $reportFolder -Filter 'M365_SkuInventory_*.csv' -ErrorAction SilentlyContinue |
                       Sort-Object LastWriteTime -Descending)
    if ($skuCandidates) {
        $skuCsvPath = $skuCandidates[0].FullName
        Write-Host "  WARN: No same-run SkuInventory for stamp $runStamp -- using $($skuCandidates[0].Name)" -ForegroundColor Yellow
    }
}

# ── Load CSVs ────────────────────────────────────────────────────────────────────
$userRows = @(Import-Csv -Path $ReportCsv -Encoding UTF8)
$skuRows  = @()
if ($skuCsvPath -and (Test-Path -LiteralPath $skuCsvPath)) {
    $skuRows = @(Import-Csv -Path $skuCsvPath -Encoding UTF8)
}

# ── Tenant name derivation ──────────────────────────────────────────────────────
# Priority: -TenantName param -> same-run ExecutiveSummary CSV (Tier=Overview, Category=Tenant)
# -> fall back to 'M365 Tenant'.
# KEEP IN SYNC with tenant-name derivation in M365-Heatmap.ps1.
if (-not $TenantName) {
    $sumCsv = $null
    $sumCandidates = @(Get-ChildItem -Path $reportFolder -Filter "M365_ExecutiveSummary_$runStamp.csv" -ErrorAction SilentlyContinue)
    if ($sumCandidates) {
        $sumCsv = $sumCandidates[0].FullName
    } else {
        $sumCandidates = @(Get-ChildItem -Path $reportFolder -Filter 'M365_ExecutiveSummary_*.csv' -ErrorAction SilentlyContinue |
                           Sort-Object LastWriteTime -Descending)
        if ($sumCandidates) { $sumCsv = $sumCandidates[0].FullName }
    }
    if ($sumCsv -and (Test-Path -LiteralPath $sumCsv)) {
        $sumRows = @(Import-Csv -Path $sumCsv -Encoding UTF8)
        $tenantRow = $sumRows | Where-Object { $_.'Tier' -eq 'Overview' -and $_.'Category' -eq 'Tenant' } | Select-Object -First 1
        if ($tenantRow) { $TenantName = [string]$tenantRow.'Users' }
    }
    if (-not $TenantName) { $TenantName = 'M365 Tenant' }
}

# ── Load RemediationEngine and build plan ───────────────────────────────────────
Import-Module "$PSScriptRoot\modules\RemediationEngine.psm1" -Force

$actionsPath = Join-Path $PSScriptRoot 'remediation\RemediationActions.json'
$actionData  = Import-RemediationActions -Path $actionsPath
$config      = Get-EngagementConfig -ScriptRoot $PSScriptRoot
$plan        = Build-RemediationPlan -UserRows $userRows -SkuRows $skuRows -ActionData $actionData -Config $config

# ── Format report date from run timestamp ───────────────────────────────────────
$reportDate = $runStamp
if ($runStamp -match '^(\d{4})(\d{2})(\d{2})_') {
    $reportDate = "$($Matches[3])/$($Matches[2])/$($Matches[1])"
}

# ── Output path ─────────────────────────────────────────────────────────────────
if (-not (Test-Path -LiteralPath $OutputFolder)) {
    New-Item -ItemType Directory -Path $OutputFolder -Force | Out-Null
}
$htmlOutput = Join-Path $OutputFolder "M365_RemediationPlan_$runStamp.html"

# ── Serialize plan as single-line JSON ──────────────────────────────────────────
$jsRemPlan = To-JsonString $plan

# ── Escaped values for PS interpolation into HTML ────────────────────────────────
$safeTenantName = ConvertTo-HtmlSafe $TenantName
$safeReportDate = ConvertTo-HtmlSafe $reportDate

# ── Build HTML ───────────────────────────────────────────────────────────────────
# Structure: interpolated @"..."@ carries head + static HTML up to (but NOT including)
# the <script> tag. The REMPLAN const is then appended via plain string concatenation
# so that PS metacharacters ($( backtick) in $jsRemPlan can never be expanded by the
# interpolated here-string engine -- critical if RemediationActions.json ever gains
# Steps strings containing $( or backtick sequences.
# The literal @'...'@ section carries all JavaScript logic (no PS variable expansion).
# KEEP IN SYNC with M365-Heatmap.ps1 here-string split convention.
$html = @"
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<!-- Defense-in-depth CSP. Self-contained file://-opened report using inline scripts and
     inline event handlers, so script-src must allow 'unsafe-inline'. Real XSS mitigation
     is escHtml() (JS layer) + ConvertTo-HtmlSafe (PS layer). This header removes cheap
     escalation surfaces: no plugins, no remote/base-tag hijack, no outbound calls.
     KEEP IN SYNC with CSP block in M365-Heatmap.ps1 -->
<meta http-equiv="Content-Security-Policy" content="default-src 'self'; script-src 'unsafe-inline'; style-src 'unsafe-inline' https://fonts.googleapis.com data:; img-src 'self' data:; font-src 'self' data: https://fonts.gstatic.com; connect-src 'none'; object-src 'none'; base-uri 'none'; form-action 'none'">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>M365 Remediation Plan</title>
<link href="https://fonts.googleapis.com/css2?family=JetBrains+Mono:wght@400;500;600;700&family=Sora:wght@400;600;700;800&display=swap" rel="stylesheet">
<style>
/* Base CSS -- KEEP IN SYNC with :root / base styles in M365-Heatmap.ps1 */
:root{
  --p-dark-navy:#111125;--p-purple:#48349a;--p-teal:#3ddad7;--p-pink:#ef6ea7;--p-peach:#ff9f80;--p-steel:#5b89b6;
  --navy-surface:#181835;--navy-card:#1e1e42;--navy-border:#2a2a55;
  --purple-dim:#362878;--purple-glow:rgba(72,52,154,.35);
  --teal-dim:rgba(61,218,215,.12);--teal-glow:rgba(61,218,215,.25);
  --pink-dim:rgba(239,110,167,.12);--pink-glow:rgba(239,110,167,.25);
  --peach-dim:rgba(255,159,128,.12);--steel-dim:rgba(91,137,182,.12);
  --text-primary:#eeeef5;--text-secondary:#9898b8;--text-dim:#6a6a8e;
}
*{box-sizing:border-box;margin:0;padding:0}
*::-webkit-scrollbar{width:8px;height:8px}
*::-webkit-scrollbar-track{background:rgba(255,255,255,.03);border-radius:4px}
*::-webkit-scrollbar-thumb{background:rgba(61,218,215,.25);border-radius:4px}
*::-webkit-scrollbar-thumb:hover{background:rgba(61,218,215,.4)}
*{scrollbar-width:thin;scrollbar-color:rgba(61,218,215,.25) rgba(255,255,255,.03)}
body{font-family:'Sora',-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,sans-serif;background:var(--p-dark-navy);color:var(--text-primary);font-size:14px;line-height:1.6}
header{position:relative;background:var(--navy-surface);color:#fff;padding:32px 32px 24px;overflow:hidden}
header::before{content:'';position:absolute;inset:0;background:radial-gradient(ellipse 700px 500px at 25% 20%,var(--purple-glow) 0%,transparent 70%),radial-gradient(ellipse 500px 400px at 75% 70%,rgba(61,218,215,.08) 0%,transparent 70%);pointer-events:none}
header h1{font-family:'Sora',sans-serif;font-size:22px;font-weight:700;letter-spacing:.3px;position:relative}
header p{margin-top:4px;color:var(--text-secondary);font-size:13px;position:relative}
.card{background:var(--navy-card);border:1px solid var(--navy-border);border-radius:12px;padding:20px;margin-bottom:20px;box-shadow:0 4px 20px rgba(0,0,0,.2)}
.modal-overlay{display:none;position:fixed;inset:0;background:rgba(0,0,0,.65);z-index:1000;align-items:center;justify-content:center}
.modal-overlay.open{display:flex}
.modal-box{background:var(--navy-card);border:1px solid var(--navy-border);border-radius:14px;padding:28px 32px;max-width:860px;width:96%;max-height:92vh;overflow-y:auto;position:relative;box-shadow:0 24px 80px rgba(0,0,0,.5)}
.modal-close{position:absolute;top:14px;right:18px;border:none;background:none;font-size:22px;cursor:pointer;color:var(--text-dim);line-height:1;padding:2px 6px;border-radius:4px}
.modal-close:hover{background:rgba(255,255,255,.08);color:var(--text-primary)}
main{padding:24px 32px}
</style>
</head>
<body>

<!-- ── Modal root ──────────────────────────────────────────────────────────── -->
<div class="modal-overlay" id="modal-root">
  <div class="modal-box" id="modal-box">
    <button class="modal-close" id="modal-close-btn">&#215;</button>
    <div id="modal-content"></div>
  </div>
</div>

<header>
  <h1><span style="background:linear-gradient(135deg,#3ddad7,#8b7ed8);-webkit-background-clip:text;-webkit-text-fill-color:transparent;background-clip:text">M365 Remediation Plan</span></h1>
  <p>$safeTenantName &mdash; Remediation plan -- proposal companion to the License Optimization Assessment of $safeReportDate</p>
</header>

<main>
  <div id="phases"></div>
  <div id="compliance"></div>
  <div id="unplanned"></div>
</main>
"@

# REMPLAN const injected via plain concatenation -- NOT inside the interpolated here-string.
# This ensures PS metacharacters ($( backtick) inside $jsRemPlan are never expanded,
# regardless of what RemediationActions.json Steps strings may contain.
# The test regex `const REMPLAN\s*=\s*(\{.*\});` matches this concatenated form unchanged.
$html += "<script>`nconst REMPLAN = " + $jsRemPlan + ";`n"

# Literal JS section -- no PS variable expansion; escHtml and stub rendering logic.
# KEEP IN SYNC with escHtml() in M365-Heatmap.ps1 (JS layer XSS protection).
$html += @'

// escHtml -- KEEP IN SYNC with escHtml() usage convention in M365-Heatmap.ps1
function escHtml(s) {
  if (s == null) return '';
  return String(s)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

// Modal close wiring
(function() {
  var overlay = document.getElementById('modal-root');
  var closeBtn = document.getElementById('modal-close-btn');
  if (overlay) overlay.addEventListener('click', function(e) { if (e.target === overlay) overlay.classList.remove('open'); });
  if (closeBtn) closeBtn.addEventListener('click', function() { overlay.classList.remove('open'); });
  document.addEventListener('keydown', function(e) { if (e.key === 'Escape' && overlay) overlay.classList.remove('open'); });
})();
</script>
</body>
</html>
'@

# ── Write output ─────────────────────────────────────────────────────────────────
[System.IO.File]::WriteAllText($htmlOutput, $html, [System.Text.Encoding]::UTF8)
$size = [math]::Round((Get-Item -LiteralPath $htmlOutput).Length / 1KB, 1)
Write-Host ""
Write-Host "  Remediation plan written: $htmlOutput ($size KB)" -ForegroundColor Green
Write-Host ""
