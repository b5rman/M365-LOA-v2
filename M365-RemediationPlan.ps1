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
    $json = ConvertTo-Json -InputObject $obj -Depth 12 -Compress
    # HTML-harden the serialized JSON: a literal '</script>' inside a string value
    # (e.g. a malicious display name) would otherwise terminate the inline <script>
    # block before escHtml() ever runs. \uXXXX escapes are valid JSON, round-trip
    # losslessly through JSON.parse/ConvertFrom-Json, and JS source containing
    # 'const X = {...}' treats them identically. Goes beyond the heatmap's
    # To-JsonString on purpose (deliberate hardening, not drift).
    $bs = [string][char]92   # backslash, built from its char code so no editor/tooling
                             # ever collapses a literal backslash-u escape in this source
    return $json.Replace('&', $bs + 'u0026').Replace('<', $bs + 'u003c').Replace('>', $bs + 'u003e')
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
Import-Module "$PSScriptRoot\modules\TagDisplay.psm1" -Force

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

# Tag label/style data shared with the heatmap (modules/TagDisplay.psm1 = single
# source of truth) -- feeds the formatRec() assessment renderer in the user modal.
$jsTagDisplayLabels = To-JsonString (Get-LoaTagDisplay).DisplayMap
$jsTagLabelStyleMap = To-JsonString (Get-LoaTagDisplay).StyleMap

# Static marker so a file-level grep can confirm the appendix decision even though
# the section itself is rendered by JS (which only runs in a browser, not in tests).
$unplannedMarker = ''
if (@($plan.Unplanned).Count -eq 0) { $unplannedMarker = '<!-- unplanned: none -->' }

# ── Escaped values for PS interpolation into HTML ────────────────────────────────
$safeTenantName = ConvertTo-HtmlSafe $TenantName
$safeReportDate = ConvertTo-HtmlSafe $reportDate
$safeRunStamp   = ConvertTo-HtmlSafe $runStamp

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
.modal-box h3{font-family:'Sora',sans-serif;font-size:17px;font-weight:700;color:var(--text-primary);margin-bottom:10px;padding-right:30px}
.modal-meta{display:flex;gap:10px;flex-wrap:wrap;align-items:center;font-family:'JetBrains Mono',monospace;font-size:12px;color:var(--text-secondary);margin-bottom:16px}
.modal-meta .m-save{color:var(--p-teal);font-size:16px;font-weight:700}
.modal-meta .m-invest{color:var(--p-peach);font-size:16px;font-weight:700}
.modal-section{margin-bottom:14px}
.modal-section .m-label{font-size:11px;color:var(--text-dim);text-transform:uppercase;letter-spacing:.5px;margin-bottom:4px}
.modal-section p{font-size:13px;color:var(--text-primary)}
.modal-section ul{margin-left:18px;font-size:13px}
.modal-section ul li{margin-bottom:3px}
.lic-list{list-style:none;margin:0;padding:0}
.lic-list li{font-size:13px;color:var(--text-primary);padding:3px 0 3px 14px;position:relative;border-bottom:1px solid rgba(255,255,255,.05)}
.lic-list li:last-child{border-bottom:none}
.lic-list li::before{content:'';position:absolute;left:0;top:10px;width:5px;height:5px;border-radius:50%;background:var(--p-teal)}
.verify-box{background:var(--teal-dim);border:1px solid var(--teal-glow);border-left:4px solid var(--p-teal);border-radius:8px;padding:10px 14px;font-size:13px;margin-bottom:14px}
.modal-table{width:100%;border-collapse:collapse;font-size:12px;margin-top:6px}
.modal-table th{text-align:left;font-size:10px;color:var(--text-dim);text-transform:uppercase;letter-spacing:.5px;padding:6px 8px;border-bottom:1px solid var(--navy-border)}
.modal-table td{padding:5px 8px;border-bottom:1px solid rgba(255,255,255,.05)}
.modal-table td.num{font-family:'JetBrains Mono',monospace;text-align:right;white-space:nowrap}
.modal-table th.num{text-align:right}
.modal-table tr.u-row{cursor:pointer}
.modal-table tr.u-row:hover td{background:rgba(61,218,215,.07)}
.back-link{display:inline-block;font-size:12px;color:var(--p-teal);text-decoration:none;margin-top:4px}
.back-link:hover{text-decoration:underline}
.comp-card{cursor:pointer;transition:all .18s}
.comp-card:hover{transform:translateY(-2px);box-shadow:0 6px 20px rgba(0,0,0,.3);border-color:rgba(255,255,255,.12)}
main{padding:24px 32px}
h2{font-family:'Sora',sans-serif;font-size:16px;font-weight:600;color:var(--p-teal);margin-bottom:4px}
.section-desc{font-size:12px;color:var(--text-dim);margin-bottom:20px}
.text-muted{color:var(--text-dim)}
/* KPI row -- KEEP IN SYNC with .kpis/.kpi in M365-Heatmap.ps1 */
.kpis{display:flex;gap:16px;margin-top:22px;flex-wrap:wrap;position:relative}
.kpi{background:var(--navy-card);border:1px solid var(--navy-border);border-radius:12px;padding:16px 22px;min-width:160px;flex:1}
.kpi .label{font-size:11px;color:var(--text-dim);text-transform:uppercase;letter-spacing:.5px}
.kpi .value{font-family:'JetBrains Mono',monospace;font-size:26px;font-weight:700;margin-top:4px}
.kpi .sub{font-size:11px;color:var(--text-dim);margin-top:2px}
.kpi.good .value{color:var(--p-teal)}
/* Phase columns */
.phase-grid{display:grid;grid-template-columns:repeat(3,1fr);gap:18px;align-items:start;margin-bottom:28px}
@media(max-width:1100px){.phase-grid{grid-template-columns:1fr}}
.phase-col{background:var(--navy-surface);border:1px solid var(--navy-border);border-radius:14px;padding:18px}
.phase-col h2{font-size:14px;margin-bottom:2px}
.phase-sub{font-size:11px;color:var(--text-dim);font-family:'JetBrains Mono',monospace;margin-bottom:14px}
/* Package cards -- visual family of .tile-card/.dash-tile in M365-Heatmap.ps1 */
.pkg-card{background:var(--navy-card);border:1px solid var(--navy-border);border-radius:10px;padding:14px 16px;cursor:pointer;transition:all .18s;border-left:4px solid var(--p-purple);box-shadow:0 2px 8px rgba(0,0,0,.2);margin-bottom:12px}
.pkg-card:hover{transform:translateY(-2px);box-shadow:0 6px 20px rgba(0,0,0,.3);border-color:rgba(255,255,255,.12)}
.pkg-title{font-size:13px;font-weight:600;color:var(--text-primary);margin-bottom:4px}
.pkg-amount{font-family:'JetBrains Mono',monospace;font-size:18px;font-weight:700;color:var(--p-teal)}
.pkg-amount.is-zero{color:var(--text-dim);font-size:13px;font-weight:500}
.pkg-meta{font-size:11px;color:var(--text-secondary);margin-top:6px;display:flex;align-items:center;gap:8px;flex-wrap:wrap;font-family:'JetBrains Mono',monospace}
.pkg-chips{margin-top:10px;display:flex;gap:6px;flex-wrap:wrap}
.chip{display:inline-block;padding:2px 8px;border-radius:20px;font-size:10px;font-weight:600;letter-spacing:.3px;font-family:'Sora',sans-serif}
.chip-users{background:var(--purple-dim);color:#d0d0e8}
.chip-risk-low{background:var(--teal-dim);color:var(--p-teal)}
.chip-risk-medium{background:var(--steel-dim);color:var(--p-steel)}
.chip-risk-high{background:var(--peach-dim);color:var(--p-peach)}
.chip-deadline{background:var(--peach-dim);color:var(--p-peach)}
.pkg-empty{background:var(--navy-card);border:1px dashed var(--navy-border);border-radius:10px;padding:18px;font-size:12px;color:var(--text-dim);text-align:center}
/* Compliance lane */
.comp-section{background:var(--navy-surface);border:1px solid var(--navy-border);border-radius:14px;padding:18px;margin-bottom:28px}
.comp-section h2{color:var(--p-peach)}
.comp-grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(250px,1fr));gap:12px}
.comp-card{background:var(--navy-card);border:1px solid var(--navy-border);border-left:4px solid var(--p-peach);border-radius:10px;padding:14px 16px}
.comp-card .pkg-amount{color:var(--p-peach);font-size:16px}
/* Unplanned appendix (loud-lockstep surface) */
.unplanned-section{background:var(--pink-dim);border:1px solid var(--p-pink);border-radius:14px;padding:18px;margin-bottom:28px}
.unplanned-section h2{color:var(--p-pink)}
.unplanned-row{display:flex;gap:14px;padding:6px 0;border-bottom:1px solid rgba(255,255,255,.06);font-size:12px;align-items:center;flex-wrap:wrap}
.unplanned-row .u-tag{font-family:'JetBrains Mono',monospace;font-weight:600;min-width:220px}
.methodology{font-size:11px;color:var(--text-dim);line-height:1.7;margin:8px 0 24px;max-width:980px}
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
  <div class="kpis" id="kpis"></div>
</header>

<main>
  <div id="phases"></div>
  <div id="compliance"></div>
  $unplannedMarker
  <div id="unplanned"></div>
  <p class="methodology">Methodology -- savings and compliance figures derive from the License Optimization
  Assessment run of $safeReportDate (run $safeRunStamp) and reflect that point in time. Remediation effort and
  pricing are scoped separately as a fixed-price engagement quotation. Every item is presented for
  review and discussion -- consider whether each action fits your environment before acting on it.</p>
</main>
"@

# REMPLAN const injected via plain concatenation -- NOT inside the interpolated here-string.
# This ensures PS metacharacters ($( backtick) inside $jsRemPlan are never expanded,
# regardless of what RemediationActions.json Steps strings may contain.
# The test regex `const REMPLAN\s*=\s*(\{.*\});` matches this concatenated form unchanged.
$html += "<script>`nconst REMPLAN = " + $jsRemPlan + ";`n"
# Tag display consts injected the same concatenation-way as REMPLAN (never through
# the interpolated here-string) -- consumed by formatRec() in the literal JS below.
$html += "const TAG_DISPLAY_LABELS = " + $jsTagDisplayLabels + ";`n"
$html += "const TAG_LABEL_STYLE_MAP = " + $jsTagLabelStyleMap + ";`n"

# Literal JS section -- no PS variable expansion; escHtml and all rendering logic.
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

// ---- Formatting helpers --------------------------------------------------------
// This dashboard intentionally renders NO effort hours or payback bands. The engine
// still computes EffortHours/Band (they ride in REMPLAN, reversible) but the
// proposal presents findings, savings, risk, prerequisites and renewal deadlines
// only -- effort/pricing/timeline is a separate fixed-price quotation. Do not
// reintroduce hour or payback figures here.
function asArray(x) { return x == null ? [] : (Array.isArray(x) ? x : [x]); }

function fmtEur(n) {
  // de-DE grouping to match generate-report.js euro formatting (1.234,56).
  // parseFloat + isNaN guard: a malformed field must render 0,00 -- not the string 'NaN'.
  var v = parseFloat(n);
  return (isNaN(v) ? 0 : v).toLocaleString('de-DE', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
}

function riskChip(risk) {
  var r = String(risk || 'Low');
  var cls = r.toLowerCase() === 'high' ? 'chip-risk-high' : (r.toLowerCase() === 'medium' ? 'chip-risk-medium' : 'chip-risk-low');
  return '<span class="chip ' + cls + '">risk: ' + escHtml(r) + '</span>';
}

// ---- Header KPIs ------------------------------------------------------------
function renderKpis() {
  var t = REMPLAN.Totals || {};
  var pkgCount = 0;
  asArray(REMPLAN.Phases).forEach(function(ph) { pkgCount += asArray(ph.Packages).length; });
  var comp = Number(t.ComplianceCostEUR) || 0;
  var h = '';
  h += '<div class="kpi good"><div class="label">Recoverable</div><div class="value">' + fmtEur(t.SavingsEUR) + ' &#8364;</div><div class="sub">per year, audit-derived</div></div>';
  h += '<div class="kpi"><div class="label">Remediation actions</div><div class="value">' + pkgCount + '</div><div class="sub">work packages across phases</div></div>';
  h += '<div class="kpi"><div class="label">Compliance investment</div><div class="value">' + fmtEur(comp) + ' &#8364;</div><div class="sub">per year, de-risk -- not savings</div></div>';
  h += '<div class="kpi"><div class="label">Users in scope</div><div class="value">' + Number(t.UserCount || 0) + '</div><div class="sub">across all phases</div></div>';
  document.getElementById('kpis').innerHTML = h;
}

// ---- Phase columns + package cards -------------------------------------------
var PHASE_TITLES = [
  'Phase 1 -- Quick wins (no user interaction)',
  'Phase 2 -- Verification-gated',
  'Phase 3 -- Structural projects'
];

function pkgCard(p, phaseIdx, pkgIdx) {
  var save = Number(p.SavingsEUR) || 0;
  var isPool = asArray(p.Tags).indexOf('UNASSIGNED_POOL') >= 0;
  var unit = isPool ? ' SKU(s)' : ' user(s)';
  var amount = save > 0
    ? '<div class="pkg-amount">' + fmtEur(save) + ' &#8364;/yr</div>'
    : '<div class="pkg-amount is-zero">no direct savings</div>';
  var chips = '<span class="chip chip-users">' + Number(p.UserCount || 0) + unit + '</span>' + riskChip(p.RiskClass);
  if (p.DeadlineDate) chips += '<span class="chip chip-deadline">true-down before ' + escHtml(p.DeadlineDate) + '</span>';
  return '<div class="pkg-card" data-phase="' + phaseIdx + '" data-pkg="' + pkgIdx + '">'
    + '<div class="pkg-title">' + escHtml(p.Action) + '</div>'
    + amount
    + '<div class="pkg-chips">' + chips + '</div>'
    + '</div>';
}

function renderPhases() {
  var phases = asArray(REMPLAN.Phases);
  var h = '<div class="phase-grid">';
  phases.forEach(function(ph, pi) {
    var pkgs = asArray(ph.Packages);
    var sav = 0, usr = 0;
    pkgs.forEach(function(p) { sav += Number(p.SavingsEUR) || 0; usr += Number(p.UserCount) || 0; });
    h += '<div class="phase-col"><h2>' + escHtml(PHASE_TITLES[pi] || ('Phase ' + (pi + 1))) + '</h2>';
    h += '<div class="phase-sub">' + fmtEur(sav) + ' &#8364;/yr &middot; ' + usr + ' user(s)</div>';
    if (pkgs.length === 0) {
      h += '<div class="pkg-empty">Nothing found -- this area is already optimized.</div>';
    } else {
      pkgs.forEach(function(p, ki) { h += pkgCard(p, pi, ki); });
    }
    h += '</div>';
  });
  h += '</div>';
  document.getElementById('phases').innerHTML = h;
}

// ---- Compliance lane (investment, never savings) ------------------------------
function renderCompliance() {
  var lane = asArray(REMPLAN.ComplianceLane);
  var h = '<div class="comp-section"><h2>Compliance investment -- de-risk, not savings</h2>'
        + '<div class="section-desc">Coverage gaps where features are in use without the matching entitlement. '
        + 'Figures are investments to consider (or scope changes to discuss), not recoverable savings.</div>';
  if (lane.length === 0) {
    h += '<div class="pkg-empty">Nothing found -- no compliance licensing gaps were detected.</div>';
  } else {
    h += '<div class="comp-grid">';
    lane.forEach(function(p, ci) {
      h += '<div class="comp-card" data-comp="' + ci + '">'
        + '<div class="pkg-title">' + escHtml(p.Action) + '</div>'
        + '<div class="pkg-amount">investment ' + fmtEur(p.ComplianceCostEUR) + ' &#8364;/yr</div>'
        + '<div class="pkg-chips"><span class="chip chip-users">' + Number(p.UserCount || 0) + ' user(s)</span>' + riskChip(p.RiskClass) + '</div>'
        + '</div>';
    });
    h += '</div>';
  }
  h += '</div>';
  document.getElementById('compliance').innerHTML = h;
}

// ---- Unplanned appendix (loud-lockstep: money figures never vanish silently) --
// When empty the PS layer already emitted a static <!-- unplanned: none --> marker.
function renderUnplanned() {
  var up = asArray(REMPLAN.Unplanned);
  var el = document.getElementById('unplanned');
  if (up.length === 0) { el.innerHTML = ''; return; }
  var h = '<div class="unplanned-section"><h2>Unplanned findings -- categories detected by the audit without a remediation mapping yet</h2>'
        + '<div class="section-desc">These findings carry money figures but no mapped remediation action. '
        + 'Review whether each needs a new action mapping -- they must not silently vanish from the proposal.</div>';
  up.forEach(function(u) {
    h += '<div class="unplanned-row">'
      + '<span class="u-tag">' + escHtml(u.Tag) + '</span>'
      + '<span>' + Number(u.Users || 0) + ' user(s)</span>'
      + '<span>' + fmtEur(u.SavingsEUR) + ' &#8364;/yr savings</span>'
      + '<span>' + fmtEur(u.ComplianceCostEUR) + ' &#8364;/yr compliance</span>'
      + '</div>';
  });
  h += '</div>';
  el.innerHTML = h;
}

// ---- Package detail modal ------------------------------------------------------
// Shared renderer: works for phase packages (savings) and compliance-lane
// packages (investment). The pool package reuses the user table as SKU rows
// by design: UPN=partnumber, Name=friendly name, Dept='N unassigned seat(s)'.
// State for the second-level user-detail view (back navigation re-renders the package).
var _modalPkg = null, _modalIsComp = false, _modalUsers = [];

function renderPackageModal(p, isCompliance) {
  if (!p) return;
  _modalPkg = p; _modalIsComp = !!isCompliance;
  var save = Number(p.SavingsEUR) || 0;
  var isPool = asArray(p.Tags).indexOf('UNASSIGNED_POOL') >= 0;
  var h = '<h3>' + escHtml(p.Action) + '</h3>';

  // Meta row -- savings/investment, risk (no effort/payback: scoped separately)
  h += '<div class="modal-meta">';
  if (isCompliance) {
    h += '<span class="m-invest">investment ' + fmtEur(p.ComplianceCostEUR) + ' &#8364;/yr</span>';
  } else if (save > 0) {
    h += '<span class="m-save">' + fmtEur(save) + ' &#8364;/yr</span>';
  } else {
    h += '<span class="text-muted">no direct savings</span>';
  }
  h += riskChip(p.RiskClass);
  if (p.DeadlineDate) h += '<span class="chip chip-deadline">true-down before ' + escHtml(p.DeadlineDate) + '</span>';
  h += '</div>';

  // Prerequisites -- bullet list (same .lic-list style as Steps/licenses); shown above Steps
  var prereqs = asArray(p.Prerequisites).map(function(q){ return String(q).trim(); }).filter(function(q){ return q; });
  if (prereqs.length > 0) {
    h += '<div class="modal-section"><div class="m-label">Prerequisites</div><ul class="lic-list">'
       + prereqs.map(function(q){ return '<li>' + escHtml(q) + '</li>'; }).join('')
       + '</ul></div>';
  }

  // Steps -- semicolon-joined; render as a bullet list (same style as licenses)
  if (p.Steps) {
    var stepList = String(p.Steps).split(';').map(function(s){ return s.trim(); }).filter(function(s){ return s; });
    var stepsHtml = stepList.length > 1
      ? '<ul class="lic-list">' + stepList.map(function(s){ return '<li>' + escHtml(s) + '</li>'; }).join('') + '</ul>'
      : '<p>' + escHtml(p.Steps) + '</p>';
    h += '<div class="modal-section"><div class="m-label">Steps</div>' + stepsHtml + '</div>';
  }

  // Verification question (only when the action is verification-gated)
  if (p.VerificationQuestion) {
    h += '<div class="verify-box"><strong>Verification</strong> -- Ask per user: ' + escHtml(p.VerificationQuestion) + '</div>';
  }

  // Affected users (or SKU pseudo-rows for the pool package), savings desc
  var users = asArray(p.Users).slice().sort(function(a, b) {
    return (Number(b.SavingsEUR) || 0) - (Number(a.SavingsEUR) || 0);
  });
  _modalUsers = isPool ? [] : users;  // pool rows are SKUs -- no per-user detail view
  if (users.length > 0) {
    h += '<div class="modal-section"><div class="m-label">' + (isPool ? 'Affected SKUs' : 'Affected users') + ' (' + users.length + ')' + (isPool ? '' : ' -- click a row for detail') + '</div>';
    // Pool keeps Seats + per-SKU savings (meaningful, no drill-down); the user table
    // shows Name + UPN only (per-user savings live in the row's detail view).
    if (isPool) {
      h += '<table class="modal-table"><thead><tr><th>Name</th><th>Part number</th><th>Seats</th><th class="num">&#8364;/yr</th></tr></thead><tbody>';
      users.forEach(function(u) {
        h += '<tr><td>' + escHtml(u.Name) + '</td><td>' + escHtml(u.UPN) + '</td><td>' + escHtml(u.Dept) + '</td><td class="num">' + fmtEur(u.SavingsEUR) + '</td></tr>';
      });
    } else {
      h += '<table class="modal-table"><thead><tr><th>Name</th><th>UPN</th></tr></thead><tbody>';
      users.forEach(function(u, ui) {
        h += '<tr class="u-row" data-u="' + ui + '"><td>' + escHtml(u.Name) + '</td><td>' + escHtml(u.UPN) + '</td></tr>';
      });
    }
    h += '</tbody></table></div>';
  }

  document.getElementById('modal-content').innerHTML = h;
  document.getElementById('modal-root').classList.add('open');
}

// ---- Heatmap assessment renderer (formatRec pipeline) ---------------------------
// KEEP IN SYNC with M365-Heatmap.ps1: cleanBody, extractAmount, styleNotes,
// getTagLabelStyle are copied VERBATIM from the heatmap so the remediation user
// modal renders assessments identically (tag bubbles, amount badges, NOTE/
// SECURITY/CAUTION/IMPORTANT callouts). TAG_DISPLAY_LABELS and TAG_LABEL_STYLE_MAP
// are injected as consts above (from modules/TagDisplay.psm1).
// ONE INTENTIONAL DIVERGENCE: formatRec here uses formatRecBody() to stack a
// multi-sentence segment body onto separate lines (the heatmap renders it as a
// single run). This is a remediation-modal readability improvement only.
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
function extractAmount(body) {
  // Pull out trailing cost/savings amounts into a styled badge
  // Patterns ordered from most specific to most general; first match wins
  const patterns = [
    /\.\s*((?:Potential |Estimated )?(?:savings|cost|waste):\s*\u20AC[\d.,]+\/mo\s*\(\u20AC[\d.,]+\/yr\))\.?$/i,
    /\.\s*(Annual (?:waste|cost|overlap cost|savings|compliance cost|licensing cost):\s*\u20AC[\d.,]+(?:\/yr)?)\.?$/i,
    /\.\s*(Saves?\s*\u20AC[\d.,]+\/mo\s*\(\u20AC[\d.,]+\/yr\))\.?$/i,
    /\.\s*(Estimated compliance cost:\s*\u20AC[\d.,]+(?:\/yr)?)\.?$/i,
    /\.\s*((?:Annual |Estimated )?(?:cost|savings):\s*\u20AC[\d.,]+(?:\/yr)?)\.?$/i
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
function getTagLabelStyle(tag) {
  return TAG_LABEL_STYLE_MAP[tag] || { border:'#48349a', bg:'rgba(72,52,154,.15)', text:'#9898b8' };
}
// Stack a segment body's sentences onto separate lines for readability. Split
// after a '.'/'!'/'?' followed by whitespace and a capital/digit (a sentinel
// avoids JS regex lookbehind for older-browser safety). styleNotes() runs per
// sentence so a 'Note:'/'Caution:' sentence still becomes its own callout.
// Single-sentence bodies render unchanged (verbatim heatmap behaviour).
function formatRecBody(body) {
  var src = String(body || '');
  var SEP = String.fromCharCode(1);  // sentinel -- never appears in assessment text
  var marked = src.replace(/([.!?])\s+(?=[A-Z0-9])/g, '$1' + SEP);
  var sentences = marked.split(SEP).map(function(s){ return s.trim(); }).filter(function(s){ return s; });
  if (sentences.length <= 1) return styleNotes(escHtml(src));
  return sentences.map(function(s){
    return '<div style="margin-bottom:5px">' + styleNotes(escHtml(s)) + '</div>';
  }).join('');
}

function formatRec(raw, tags) {
  if (!raw) return '<span style="color:#6a6a8e">No assessment text available.</span>';
  const parts = raw.split(' | ').filter(p => p.trim());
  const tagArr = Array.isArray(tags) ? tags : (tags ? [tags] : []);
  if (parts.length === 0) return escHtml(raw);
  const items = parts.map((p, i) => {
    const tag = (i < tagArr.length) ? tagArr[i] : null;
    // Skip COPILOT_ACTIVE segments (informational, no card needed)
    if (tag === 'COPILOT_ACTIVE') return '';

    const cleaned = cleanBody(p.trim());
    const { body, amount } = extractAmount(cleaned);
    const bodyHtml = formatRecBody(body);
    const amountHtml = amount
      ? '<div style="margin-top:5px;display:inline-block;background:rgba(255,159,128,.15);color:#ff9f80;font-size:11px;font-weight:600;padding:2px 8px;border-radius:3px">' + escHtml(amount) + '</div>'
      : '';

    if (tag) {
      // Tag-based label rendering
      const label = TAG_DISPLAY_LABELS[tag] || tag.replace(/_/g, ' ');
      const ls = getTagLabelStyle(tag);
      return '<li style="margin-bottom:12px;padding:8px 10px;background:#181835;border-radius:6px;border-left:3px solid ' + ls.border + '">'
        + '<span style="display:inline-block;background:' + ls.bg + ';color:' + ls.text + ';font-size:10px;font-weight:700;padding:2px 8px;border-radius:20px;margin-bottom:4px;letter-spacing:0.3px">' + escHtml(label) + '</span>'
        + '<br><span style="color:#9898b8;line-height:1.6;font-size:12.5px">' + bodyHtml + '</span>'
        + amountHtml
        + '</li>';
    }

    // Fallback: no tag available, render as plain card
    return '<li style="margin-bottom:12px;padding:8px 10px;background:#181835;border-radius:6px;border-left:3px solid #5b89b6">'
      + '<span style="color:#9898b8;line-height:1.6;font-size:12.5px">' + bodyHtml + '</span>'
      + amountHtml
      + '</li>';
  }).filter(x => x);
  return '<ul style="list-style:none;padding:0;margin:0">' + items.join('') + '</ul>';
}

// ---- Per-user detail view (second level inside the modal) -----------------------
// Mirrors the heatmap's user modal: licenses, costs, and the full assessment text.
function renderUserModal(u) {
  if (!u) return;
  var h = '<h3>' + escHtml(u.Name) + '</h3>';
  h += '<div class="modal-meta"><span>' + escHtml(u.UPN) + '</span></div>';
  // Licenses stacked one per line (split the semicolon-joined string) for readability.
  var licList = String(u.Licenses || '').split(';').map(function(s){ return s.trim(); }).filter(function(s){ return s; });
  var licHtml = licList.length
    ? '<ul class="lic-list">' + licList.map(function(s){ return '<li>' + escHtml(s) + '</li>'; }).join('') + '</ul>'
    : '<p><span class="text-muted">not recorded in this export</span></p>';
  h += '<div class="modal-section"><div class="m-label">Assigned licenses</div>' + licHtml + '</div>';
  h += '<div class="modal-section"><div class="m-label">Annual license cost</div><p>' + fmtEur(u.AnnualCostEUR) + ' &#8364;/yr</p></div>';
  if (Number(u.SavingsEUR) > 0) {
    h += '<div class="modal-section"><div class="m-label">Savings attributed to this package</div><p>' + fmtEur(u.SavingsEUR) + ' &#8364;/yr</p></div>';
  }
  if (DEMO_applied) {
    // Recommendation text can embed real UPNs/names the demo rewrite cannot reach.
    h += '<div class="modal-section"><div class="m-label">Assessment</div><p class="text-muted">Hidden in demo mode -- the assessment text may contain real identifiers.</p></div>';
  } else if (u.Rec) {
    // Heatmap formatRec pipeline: AllTags is semicolon-joined, 1:1 with ' | ' segments.
    h += '<div class="modal-section"><div class="m-label">Assessment</div>' + formatRec(u.Rec, String(u.AllTags || '').split(';').map(function(t){return t.trim();}).filter(function(t){return t;})) + '</div>';
  }
  h += '<div class="modal-section"><a href="#" class="back-link" data-back="1">&#8592; Back to package</a></div>';
  document.getElementById('modal-content').innerHTML = h;
}

function showUserModal(ui) { renderUserModal(_modalUsers[ui]); }

// Delegated clicks INSIDE the modal: user-row drill-down + back navigation.
// Indices only in data- attributes (heatmap XSS posture).
document.getElementById('modal-content').addEventListener('click', function(e) {
  var back = e.target.closest('[data-back]');
  if (back) { e.preventDefault(); if (_modalPkg) renderPackageModal(_modalPkg, _modalIsComp); return; }
  var row = e.target.closest('tr.u-row');
  if (row) { showUserModal(parseInt(row.getAttribute('data-u'), 10)); }
});

function showPackageModal(phaseIdx, pkgIdx) {
  var ph = asArray(REMPLAN.Phases)[phaseIdx];
  if (!ph) return;
  renderPackageModal(asArray(ph.Packages)[pkgIdx], false);
}

// Second lookup path: compliance-lane cards resolve via REMPLAN.ComplianceLane.
function showComplianceModal(compIdx) {
  renderPackageModal(asArray(REMPLAN.ComplianceLane)[compIdx], true);
}

// ONE delegated click listener; indices travel via data- attributes so no
// user-derived data ever lands in an inline handler (heatmap XSS posture).
document.getElementById('phases').addEventListener('click', function(e) {
  var card = e.target.closest('.pkg-card');
  if (!card) return;
  showPackageModal(parseInt(card.getAttribute('data-phase'), 10), parseInt(card.getAttribute('data-pkg'), 10));
});
document.getElementById('compliance').addEventListener('click', function(e) {
  var card = e.target.closest('.comp-card');
  if (!card) return;
  showComplianceModal(parseInt(card.getAttribute('data-comp'), 10));
});

// ---- Demo anonymization ---------------------------------------------------------
// Mirrors the heatmap demo-machinery contract (see anonymize_heatmap.py, which
// consumes exactly these conventions): a DEMO_CHARACTER_NAMES const pool,
// deterministic first-encounter index assignment per unique UPN via
// DEMO_GetCharacterName(), and '<character>@redacted.local' UPN rewriting.
// KEEP IN SYNC with anonymize_heatmap.py expectations.
var DEMO_CHARACTER_NAMES = ['Tony Stark', 'Steve Rogers', 'Natasha Romanoff', 'Bruce Banner', 'Peter Parker', 'Wanda Maximoff', 'Stephen Strange', 'Carol Danvers', 'Scott Lang', 'Hope Van Dyne', 'Sam Wilson', 'Bucky Barnes', 'Clint Barton', 'Nick Fury', 'Maria Hill', 'Pepper Potts', 'Happy Hogan', 'May Parker', 'Shuri Udaku', 'Okoye Milaje', 'Peter Quill', 'Gamora Zen', 'Drax Destroyer', 'Rocket Raccoon', 'Groot Flora', 'Nebula Luphomoid', 'Mantis Empath', 'Thor Odinson', 'Loki Laufeyson', 'Valkyrie Brunnhilde', 'Heimdall Watcher', 'Jane Foster', 'Darcy Lewis', 'Erik Selvig', 'Matt Murdock', 'Jessica Jones', 'Luke Cage', 'Danny Rand', 'Frank Castle', 'Wade Wilson'];
var DEMO_nameMap = {};
var DEMO_nameIndex = 0;
function DEMO_GetCharacterName(key) {
  key = String(key || '').trim();
  if (!Object.prototype.hasOwnProperty.call(DEMO_nameMap, key)) {
    DEMO_nameMap[key] = DEMO_CHARACTER_NAMES[DEMO_nameIndex % DEMO_CHARACTER_NAMES.length];
    DEMO_nameIndex++;
  }
  return DEMO_nameMap[key];
}

var DEMO_applied = false;
function DEMO_Anonymize() {
  // Idempotence guard: a second pass would read the already-rewritten
  // @redacted.local UPNs as new keys and hand every user a fresh character.
  if (DEMO_applied) { return; }
  DEMO_applied = true;
  function anonPackageUsers(p) {
    // Pool package rows are SKU names, not personal data -- never rewrite them.
    if (asArray(p.Tags).indexOf('UNASSIGNED_POOL') >= 0) return;
    asArray(p.Users).forEach(function(user) {
      var charName = DEMO_GetCharacterName(user.UPN || user.Name || '');
      user.Name = charName;
      user.UPN  = charName.toLowerCase().replace(/\s+/g, '.') + '@redacted.local';
    });
  }
  asArray(REMPLAN.Phases).forEach(function(ph) { asArray(ph.Packages).forEach(anonPackageUsers); });
  asArray(REMPLAN.ComplianceLane).forEach(anonPackageUsers);
  // Re-render after anonymization
  document.getElementById('modal-root').classList.remove('open');
  renderKpis();
  renderPhases();
  renderCompliance();
  renderUnplanned();
}

renderKpis();
renderPhases();
renderCompliance();
renderUnplanned();

// Demo trigger: ?demo=1 URL param (works on file:// -- append it to the file URL).
try {
  if (/[?&]demo=1(&|$)/.test(window.location.search)) { DEMO_Anonymize(); }
} catch (demoErr) { /* location unavailable in exotic embeddings -- demo stays off */ }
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
