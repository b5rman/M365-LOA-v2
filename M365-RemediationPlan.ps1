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
# 'dd MMM yyyy' to match the assessment heatmap header subtitle (default culture,
# same as M365-Heatmap.ps1's $reportDate).
$reportDate = $runStamp
if ($runStamp -match '^(\d{8})_') {
    try { $reportDate = [datetime]::ParseExact($Matches[1], 'yyyyMMdd', $null).ToString('dd MMM yyyy') } catch { }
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
  /* Semantic tokens for what used to be hardcoded (values = original dark look) */
  --overlay-hover:rgba(255,255,255,.03);--overlay-2:rgba(255,255,255,.05);
  --overlay-soft:rgba(255,255,255,.06);--overlay-med:rgba(255,255,255,.08);
  --overlay-12:rgba(255,255,255,.12);--logo-filter:brightness(0) invert(1);
  --shadow-sm:rgba(0,0,0,.2);--shadow-md:rgba(0,0,0,.3);
}
/* Light theme: viewer toggles data-theme on <html>; overrides the dark tokens above */
:root[data-theme="light"]{
  --p-dark-navy:#eef0f7;--navy-surface:#ffffff;--navy-card:#ffffff;--navy-border:#e1e4ef;
  --text-primary:#1b1d2b;--text-secondary:#54586e;--text-dim:#8a8ea6;
  --p-teal:#0e9c99;--purple-glow:rgba(72,52,154,.12);--teal-dim:rgba(14,156,153,.10);
  --overlay-hover:rgba(20,22,45,.03);--overlay-2:rgba(20,22,45,.05);
  --overlay-soft:rgba(20,22,45,.06);--overlay-med:rgba(20,22,45,.10);
  --overlay-12:rgba(20,22,45,.12);--logo-filter:none;
  --shadow-sm:rgba(30,35,80,.08);--shadow-md:rgba(30,35,80,.12);
}
html{color-scheme:light dark}
*{box-sizing:border-box;margin:0;padding:0}
*::-webkit-scrollbar{width:8px;height:8px}
*::-webkit-scrollbar-track{background:var(--overlay-hover);border-radius:4px}
*::-webkit-scrollbar-thumb{background:rgba(61,218,215,.25);border-radius:4px}
*::-webkit-scrollbar-thumb:hover{background:rgba(61,218,215,.4)}
*{scrollbar-width:thin;scrollbar-color:rgba(61,218,215,.25) var(--overlay-hover)}
body{font-family:'Sora',-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,sans-serif;background:var(--p-dark-navy);color:var(--text-primary);font-size:14px;line-height:1.6;transition:background .2s ease,color .2s ease}
header{position:relative;background:var(--navy-surface);color:var(--text-primary);padding:32px 32px 24px;overflow:hidden}
header::before{content:'';position:absolute;inset:0;background:radial-gradient(ellipse 700px 500px at 25% 20%,var(--purple-glow) 0%,transparent 70%),radial-gradient(ellipse 500px 400px at 75% 70%,rgba(61,218,215,.08) 0%,transparent 70%);pointer-events:none}
header h1{font-family:'Sora',sans-serif;font-size:24px;font-weight:700;letter-spacing:.3px;position:relative}
header p{margin-top:4px;color:var(--text-secondary);font-size:13px;position:relative}
.card{background:var(--navy-card);border:1px solid var(--navy-border);border-radius:12px;padding:20px;margin-bottom:20px;box-shadow:0 4px 20px var(--shadow-sm)}
.modal-overlay{display:none;position:fixed;inset:0;background:rgba(0,0,0,.65);z-index:1000;align-items:center;justify-content:center}
.modal-overlay.open{display:flex}
.modal-box{background:var(--navy-card);border:1px solid var(--navy-border);border-radius:14px;padding:28px 32px;max-width:860px;width:96%;max-height:92vh;overflow-y:auto;position:relative;box-shadow:0 24px 80px rgba(0,0,0,.5)}
.modal-close{position:absolute;top:14px;right:18px;border:none;background:none;font-size:22px;cursor:pointer;color:var(--text-dim);line-height:1;padding:2px 6px;border-radius:4px}
.modal-close:hover{background:var(--overlay-med);color:var(--text-primary)}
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
.lic-list li{font-size:13px;color:var(--text-primary);padding:3px 0 3px 14px;position:relative;border-bottom:1px solid var(--overlay-2)}
.lic-list li:last-child{border-bottom:none}
.lic-list li::before{content:'';position:absolute;left:0;top:10px;width:5px;height:5px;border-radius:50%;background:var(--p-teal)}
.verify-box{background:var(--teal-dim);border:1px solid var(--teal-glow);border-left:4px solid var(--p-teal);border-radius:8px;padding:10px 14px;font-size:13px;margin-bottom:14px}
.modal-table{width:100%;border-collapse:collapse;font-size:13px;margin-top:6px}
.modal-table th{text-align:left;font-size:11px;color:var(--text-dim);text-transform:uppercase;letter-spacing:.5px;padding:6px 8px;border-bottom:1px solid var(--navy-border)}
.modal-table td{padding:5px 8px;border-bottom:1px solid var(--overlay-2)}
.modal-table td.num{font-family:'JetBrains Mono',monospace;text-align:right;white-space:nowrap}
.modal-table th.num{text-align:right}
.modal-table tr.u-row{cursor:pointer}
.modal-table tr.u-row:hover td{background:rgba(61,218,215,.07)}
.back-link{display:inline-block;font-size:12px;color:var(--p-teal);text-decoration:none;margin-top:4px}
.back-link:hover{text-decoration:underline}
.comp-card:hover{transform:translateY(-2px);box-shadow:0 6px 20px var(--shadow-md);border-color:var(--overlay-12)}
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
.kpi.comp .value{color:var(--p-peach)}
/* Phase columns */
.phase-grid{display:grid;grid-template-columns:repeat(4,1fr);gap:18px;align-items:start;margin-bottom:28px}
@media(max-width:1500px){.phase-grid{grid-template-columns:repeat(2,1fr)}}
@media(max-width:820px){.phase-grid{grid-template-columns:1fr}}
.phase-col{background:var(--navy-surface);border:1px solid var(--navy-border);border-radius:14px;padding:18px}
.phase-col h2{font-size:14px;margin-bottom:2px}
.phase-col.comp-col{border-color:rgba(255,159,128,.30)}
.phase-col.comp-col h2{color:var(--p-peach)}
.phase-sub{font-size:11px;color:var(--text-dim);font-family:'JetBrains Mono',monospace;margin-bottom:14px}
/* Package cards -- visual family of .tile-card/.dash-tile in M365-Heatmap.ps1 */
.pkg-card{background:var(--navy-card);border:1px solid var(--navy-border);border-radius:10px;padding:14px 16px;cursor:pointer;transition:all .18s;border-left:4px solid var(--p-purple);box-shadow:0 2px 8px var(--shadow-sm);margin-bottom:12px}
.pkg-card:hover{transform:translateY(-2px);box-shadow:0 6px 20px var(--shadow-md);border-color:var(--overlay-12)}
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
/* Compliance cards (rendered as the 4th column in .phase-grid) */
.comp-card{background:var(--navy-card);border:1px solid var(--navy-border);border-left:4px solid var(--p-peach);border-radius:10px;padding:14px 16px;margin-bottom:12px;cursor:pointer;transition:all .18s}
.comp-card .pkg-amount{color:var(--p-peach);font-size:16px}
/* Unplanned appendix (loud-lockstep surface) */
.unplanned-section{background:var(--pink-dim);border:1px solid var(--p-pink);border-radius:14px;padding:18px;margin-bottom:28px}
.unplanned-section h2{color:var(--p-pink)}
.unplanned-row{display:flex;gap:14px;padding:6px 0;border-bottom:1px solid var(--overlay-soft);font-size:12px;align-items:center;flex-wrap:wrap}
.unplanned-row .u-tag{font-family:'JetBrains Mono',monospace;font-weight:600;min-width:220px}
.methodology{font-size:11px;color:var(--text-dim);line-height:1.7;margin:8px 0 24px;max-width:980px}
/* ---- Progress tracking (client working tool: localStorage auto-save) -------- */
.progress-toolbar{display:flex;align-items:center;gap:14px;flex-wrap:wrap;background:var(--navy-surface);border:1px solid var(--navy-border);border-radius:12px;padding:12px 18px;margin-bottom:20px}
.progress-toolbar .pt-label{font-family:'Sora',sans-serif;font-weight:700;color:var(--text-primary);font-size:13px}
.progress-toolbar .pt-bar{flex:1;min-width:120px;height:7px;background:var(--overlay-med);border-radius:4px;overflow:hidden}
.progress-toolbar .pt-fill{height:100%;background:linear-gradient(90deg,var(--p-teal),var(--p-purple));transition:width .25s}
.progress-toolbar .pt-count{font-family:'JetBrains Mono',monospace;font-size:12px;color:var(--text-secondary);white-space:nowrap}
.progress-toolbar .pt-demo{color:var(--p-peach)}
.progress-toolbar .pt-actions{display:flex;gap:8px;flex-wrap:wrap}
.prog-btn{background:var(--navy-card);color:var(--text-primary);border:1px solid var(--navy-border);border-radius:6px;padding:6px 12px;font-size:12px;cursor:pointer;font-family:'Sora',sans-serif;transition:all .15s}
.prog-btn:hover{border-color:var(--p-teal);color:var(--text-primary)}
.prog-btn.ghost{background:transparent;color:var(--text-dim)}
.prog-btn.ghost:hover{color:var(--p-peach);border-color:var(--p-peach)}
.pkg-progress{margin-top:10px;display:flex;align-items:center;gap:8px}
.pkg-progress .pp-bar{flex:1;height:5px;background:var(--overlay-med);border-radius:3px;overflow:hidden}
.pkg-progress .pp-fill{height:100%;background:var(--p-teal);transition:width .2s}
.pkg-progress.complete .pp-fill{background:#5fdc8a}
.pkg-progress .pp-txt{font-family:'JetBrains Mono',monospace;font-size:10px;color:var(--text-secondary);white-space:nowrap}
#modal-progress{margin:2px 0 12px}
.modal-table th.chk-cell,.modal-table td.chk-cell{width:34px;text-align:center;padding-left:4px;padding-right:4px}
.row-chk{display:inline-block;width:16px;height:16px;border:1.5px solid var(--navy-border);border-radius:4px;cursor:pointer;vertical-align:middle;position:relative;transition:all .12s}
.row-chk:hover{border-color:var(--p-teal)}
.row-chk.done{background:var(--p-teal);border-color:var(--p-teal)}
.row-chk.done::after{content:'';position:absolute;left:4.5px;top:1px;width:4px;height:8px;border:solid var(--p-dark-navy);border-width:0 2px 2px 0;transform:rotate(45deg)}
.modal-table tr.done td:not(.xt-cell){opacity:.55}
.modal-table tr.done td:not(.chk-cell):not(.xt-cell){text-decoration:line-through}
.modal-table th.xt-cell,.modal-table td.xt-cell{text-align:center;width:92px;white-space:nowrap}
.xt-bub{display:inline-block;padding:2px 9px;border-radius:20px;font-size:10px;font-weight:600;font-family:'Sora',sans-serif;letter-spacing:.2px;cursor:help}
.xt-bub.done{background:rgba(95,220,138,.16);color:#5fdc8a}
.xt-bub.open{background:var(--overlay-soft);color:var(--text-dim)}
/* ---- Per-tile CSV export button (sits in the affected-users label row) ------- */
.csv-btn{text-transform:none;letter-spacing:0}
/* ---- Global user search ------------------------------------------------------- */
.user-search{margin-bottom:16px}
#user-search-input{width:100%;max-width:480px;padding:9px 14px;border-radius:8px;border:1px solid var(--navy-border);background:var(--navy-card);color:var(--text-primary);font-size:13px;font-family:'Sora',sans-serif}
#user-search-input:focus{outline:none;border-color:var(--p-teal)}
#user-search-input::placeholder{color:var(--text-dim)}
#user-search-results{max-width:860px}
.us-row{display:flex;gap:12px;align-items:center;flex-wrap:wrap;padding:7px 10px;border-bottom:1px solid var(--overlay-soft);font-size:13px}
.us-name{font-weight:600;color:var(--text-primary)}
.us-upn{font-family:'JetBrains Mono',monospace;font-size:11.5px;color:var(--text-dim)}
.us-tiles{display:flex;gap:6px;flex-wrap:wrap;margin-left:auto}
.us-tile{cursor:pointer;padding:3px 9px;border-radius:12px;font-size:11.5px;border:1px solid var(--navy-border);background:var(--navy-surface);color:var(--text-secondary);transition:all .12s}
.us-tile:hover{border-color:var(--p-teal);color:var(--text-primary)}
.us-tile .xt-bub{cursor:pointer;margin-left:4px}
.us-none{padding:8px 10px;color:var(--text-dim);font-size:12.5px}
/* "How it works" header button + guide modal (matches the heatmap info-btn look) */
.info-btn{background:none;border:1px solid var(--navy-border);border-radius:6px;padding:4px 10px;font-size:12px;color:var(--text-secondary);cursor:pointer;margin-left:8px;vertical-align:middle;font-family:'Sora',sans-serif}
.info-btn:hover{border-color:var(--p-teal);color:var(--p-teal)}
.guide-lead{font-size:13px;color:var(--text-secondary);line-height:1.6;margin-bottom:14px}
.guide-modal .m-label{color:var(--p-teal)}
.guide-modal ul.lic-list li strong{color:var(--text-primary)}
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

<!-- ── Modal root ──────────────────────────────────────────────────────────── -->
<div class="modal-overlay" id="modal-root">
  <div class="modal-box" id="modal-box">
    <button class="modal-close" id="modal-close-btn">&#215;</button>
    <div id="modal-content"></div>
  </div>
</div>

<header>
  <img src="data:image/png;base64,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" alt="EASI" style="position:absolute;top:34px;right:32px;height:22px;z-index:1;filter:var(--logo-filter);opacity:.8">
  <h1><span style="background:linear-gradient(135deg,var(--p-teal),#8b7ed8);-webkit-background-clip:text;-webkit-text-fill-color:transparent;background-clip:text">M365 Remediation Plan</span></h1>
  <p>$safeTenantName &mdash; $safeReportDate <button type="button" class="info-btn" id="howitworks-btn">&#x1F4A1; How it works</button> <button type="button" class="info-btn" id="theme-toggle" onclick="toggleTheme()" data-tip="Toggle light / dark theme">&#x1F319; Theme</button></p>
  <div class="kpis" id="kpis"></div>
</header>

<main>
  <div id="usersearch"></div>
  <div id="progresstoolbar"></div>
  <div id="phases"></div>
  $unplannedMarker
  <div id="unplanned"></div>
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
# Per-report progress namespace (tenant + run stamp). localStorage key for the
# client's "addressed" checkmarks -- unique per report so two customers' dashboards
# on the same machine never collide. Serialized via To-JsonString so a tenant name
# containing '</script>' or other markup is \uXXXX-hardened (S1 XSS contract) --
# raw ConvertTo-Json would let '<'/'>' through. Injected by concatenation like REMPLAN.
# PROGRESS_KEY itself stays `const` and holds the real value for non-demo use;
# ACTIVE_PROGRESS_KEY is the mutable key everything actually reads/writes --
# DEMO_Anonymize() repoints it at a redacted placeholder when ?demo=1 is active
# so the real tenant name never reaches localStorage, an exported progress
# file, or view-source in a shared demo dashboard.
$html += "const PROGRESS_KEY = " + (To-JsonString "loa-remplan::$TenantName::$runStamp") + ";`n"
$html += "var ACTIVE_PROGRESS_KEY = PROGRESS_KEY;`n"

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

// Theme toggle: flip data-theme on <html>, persist, sync button label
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

// Modal close wiring
(function() {
  var overlay = document.getElementById('modal-root');
  var closeBtn = document.getElementById('modal-close-btn');
  if (overlay) overlay.addEventListener('click', function(e) { if (e.target === overlay) overlay.classList.remove('open'); });
  if (closeBtn) closeBtn.addEventListener('click', function() { overlay.classList.remove('open'); });
  document.addEventListener('keydown', function(e) { if (e.key === 'Escape' && overlay) overlay.classList.remove('open'); });
})();

// True only while the detail modal is actually on screen. renderPackageModal()
// unconditionally opens the modal and _modalPkg is NOT cleared on close, so any
// post-action "refresh the open modal" call must gate on this -- otherwise Reset
// or Import would re-open a modal the user had already closed.
function isModalOpen() { var m = document.getElementById('modal-root'); return !!(m && m.classList.contains('open')); }

// ---- Progress tracking ---------------------------------------------------------
// The client works the dashboard like a checklist. Every tick auto-saves to
// localStorage immediately (no Save button) under PROGRESS_KEY (tenant+run stamp,
// injected above) so two customers' dashboards on one machine never collide.
// Honest limit: localStorage is browser+machine-local -- it survives reloads and
// the next day on the same machine, but not a fresh re-download or another PC;
// the Export/Import buttons cover those. Persistence is disabled in demo mode.
var PROGRESS = {};            // rowKey -> true (addressed)
function progLoad() {
  if (DEMO_applied) return;
  try {
    var raw = window.localStorage.getItem(ACTIVE_PROGRESS_KEY);
    if (raw) { var o = JSON.parse(raw); if (o && o.done && typeof o.done === 'object') PROGRESS = o.done; }
  } catch (e) { /* private mode / disabled storage -- stay in-memory */ }
}
function progSave() {
  if (DEMO_applied) return;
  try {
    window.localStorage.setItem(ACTIVE_PROGRESS_KEY, JSON.stringify({ v: 1, key: ACTIVE_PROGRESS_KEY, savedAt: new Date().toISOString(), done: PROGRESS }));
  } catch (e) { /* quota / private mode -- progress stays in-memory this session */ }
}
// Package identity = the engine's own grouping key (Phase|Action for savings,
// C|Action for compliance). The engine merges same-Phase-same-Action rows into one
// package and Action is always set from RemediationActions.json, so this is
// collision-free AND stable across re-renders. Do NOT substitute a render index --
// packages re-sort by savings, which would change the key and orphan saved progress.
function pkgKeyOf(p, isComp) { return (isComp ? 'C' : 'P' + (p.Phase || '')) + '|' + String(p.Action || ''); }
function userKeyOf(u) { return String((u && (u.UPN || u.Name)) || ''); }
function rowKey(p, isComp, u) { return pkgKeyOf(p, isComp) + '||' + userKeyOf(u); }
function pkgKeys(p, isComp) { return asArray(p.Users).map(function(u){ return rowKey(p, isComp, u); }); }
function progCount(keys) { var d = 0; for (var i = 0; i < keys.length; i++) { if (PROGRESS[keys[i]]) d++; } return d; }
function progIsDone(k) { return !!PROGRESS[k]; }
function progToggle(k) { if (PROGRESS[k]) { delete PROGRESS[k]; } else { PROGRESS[k] = true; } progSave(); }
// Cross-tile awareness: a user can sit in one savings tile AND one compliance tile
// (the engine adds to both lanes independently). Progress is tracked per tile (per
// task), but we surface a hint so the consultant knows the same person still has an
// open item elsewhere. USER_OCCUR maps UPN -> every tile it appears in; lazily built
// and invalidated (set null) when the data changes (demo rewrites UPNs).
var USER_OCCUR = null;
function buildUserOccur() {
  USER_OCCUR = {};
  function add(p, isComp) {
    if (asArray(p.Tags).indexOf('UNASSIGNED_POOL') >= 0) return;  // pool rows are SKUs, not users
    asArray(p.Users).forEach(function(u) {
      var id = userKeyOf(u);
      if (!id) return;
      (USER_OCCUR[id] = USER_OCCUR[id] || []).push({ key: rowKey(p, isComp, u), label: String(p.Action || ''), isComp: !!isComp });
    });
  }
  asArray(REMPLAN.Phases).forEach(function(ph) { asArray(ph.Packages).forEach(function(p) { add(p, false); }); });
  asArray(REMPLAN.ComplianceLane).forEach(function(p) { add(p, true); });
}
function crossTileHint(u, currentKey) {
  if (!USER_OCCUR) buildUserOccur();
  var occ = USER_OCCUR[userKeyOf(u)] || [];
  var out = '';
  for (var i = 0; i < occ.length; i++) {
    if (occ[i].key === currentKey) continue;   // skip the row we are rendering
    var done = !!PROGRESS[occ[i].key];
    var lane = occ[i].isComp ? 'Compliance' : 'Savings';
    // Colour-coded bubble (green = done, grey = open) in the 'Other track' column.
    // The word gives the status at a glance; the tooltip + aria-label name the
    // track and the exact action for detail / accessibility.
    var tip = 'Also in ' + lane + ' — ' + (done ? 'done' : 'not yet done') + ': ' + occ[i].label;
    out += '<span class="xt-bub ' + (done ? 'done' : 'open') + '" title="' + escHtml(tip) + '" aria-label="' + escHtml(tip) + '">' + (done ? 'done' : 'open') + '</span>';
  }
  return out;
}
function pkgProgressHtml(p, isComp) {
  var total = asArray(p.Users).length;
  if (total === 0) return '';
  var done = progCount(pkgKeys(p, isComp));
  var pct = Math.round(done / total * 100);
  return '<div class="pkg-progress' + (done === total ? ' complete' : '') + '">'
    + '<div class="pp-bar"><div class="pp-fill" style="width:' + pct + '%"></div></div>'
    + '<span class="pp-txt">' + done + ' / ' + total + ' done</span></div>';
}
function overallCounts() {
  var total = 0, done = 0;
  asArray(REMPLAN.Phases).forEach(function(ph) { asArray(ph.Packages).forEach(function(p) { var k = pkgKeys(p, false); total += k.length; done += progCount(k); }); });
  asArray(REMPLAN.ComplianceLane).forEach(function(p) { var k = pkgKeys(p, true); total += k.length; done += progCount(k); });
  return { total: total, done: done };
}
function renderProgressToolbar() {
  var el = document.getElementById('progresstoolbar');
  if (!el) return;
  var c = overallCounts();
  if (c.total === 0) { el.innerHTML = ''; return; }
  var pct = Math.round(c.done / c.total * 100);
  var demoNote = DEMO_applied ? ' <span class="pt-demo">&middot; demo: not saved</span>' : '';
  el.innerHTML = '<div class="progress-toolbar">'
    + '<span class="pt-label">Progress</span>'
    + '<div class="pt-bar"><div class="pt-fill" style="width:' + pct + '%"></div></div>'
    + '<span class="pt-count">' + c.done + ' / ' + c.total + ' addressed' + demoNote + '</span>'
    + '<span class="pt-actions">'
    +   '<button type="button" class="prog-btn" data-prog="export">Export progress</button>'
    +   '<button type="button" class="prog-btn" data-prog="import">Import progress</button>'
    +   '<button type="button" class="prog-btn ghost" data-prog="reset">Reset</button>'
    +   '<input type="file" id="prog-file" accept="application/json,.json" style="display:none">'
    + '</span></div>';
}
function progExport() {
  if (DEMO_applied) return;   // demo is throwaway -- never export progress under the anonymized view
  try {
    var data = JSON.stringify({ v: 1, key: ACTIVE_PROGRESS_KEY, savedAt: new Date().toISOString(), done: PROGRESS }, null, 2);
    var blob = new Blob([data], { type: 'application/json' });
    var url = URL.createObjectURL(blob);
    var a = document.createElement('a');
    a.href = url;
    a.download = 'M365_RemediationProgress_' + String(ACTIVE_PROGRESS_KEY).replace(/[^A-Za-z0-9_.-]+/g, '_') + '.json';
    document.body.appendChild(a); a.click();
    setTimeout(function() { URL.revokeObjectURL(url); if (a.parentNode) a.parentNode.removeChild(a); }, 0);
  } catch (e) { window.alert('Could not export progress in this browser.'); }
}
function progImportFile(file) {
  if (DEMO_applied) return;   // demo is throwaway -- never merge progress into the anonymized view
  if (!file) return;
  var reader = new FileReader();
  reader.onload = function() {
    try {
      var o = JSON.parse(String(reader.result || '{}'));
      var done = (o && o.done && typeof o.done === 'object') ? o.done : null;
      if (!done) { window.alert('No progress data found in that file.'); return; }
      Object.keys(done).forEach(function(k) { if (done[k]) PROGRESS[k] = true; });
      progSave();
      renderPhases(); renderProgressToolbar(); refreshUserSearch();
      if (_modalPkg && isModalOpen()) renderPackageModal(_modalPkg, _modalIsComp);
    } catch (e) { window.alert('That file is not a valid progress export.'); }
  };
  reader.readAsText(file);
}
function progReset() {
  if (!window.confirm('Clear all "addressed" marks for this report? This cannot be undone.')) return;
  PROGRESS = {}; progSave();
  renderPhases(); renderProgressToolbar(); refreshUserSearch();
  if (_modalPkg && isModalOpen()) renderPackageModal(_modalPkg, _modalIsComp);
}
function updateModalProgress() {
  var el = document.getElementById('modal-progress');
  if (!el || !_modalPkg) return;
  var keys = pkgKeys(_modalPkg, _modalIsComp);
  var total = keys.length, done = progCount(keys);
  var pct = total ? Math.round(done / total * 100) : 0;
  el.className = 'pkg-progress' + (total && done === total ? ' complete' : '');
  el.innerHTML = '<div class="pp-bar"><div class="pp-fill" style="width:' + pct + '%"></div></div>'
    + '<span class="pp-txt">' + done + ' / ' + total + ' done</span>';
}
// Delegated toolbar events (the toolbar innerHTML is re-rendered; delegate from
// the stable #progresstoolbar parent so handlers survive re-render).
(function() {
  var bar = document.getElementById('progresstoolbar');
  if (!bar) return;
  bar.addEventListener('click', function(e) {
    var btn = e.target.closest('[data-prog]');
    if (!btn) return;
    var act = btn.getAttribute('data-prog');
    if (act === 'export') { progExport(); }
    else if (act === 'reset') { progReset(); }
    else if (act === 'import') { var f = document.getElementById('prog-file'); if (f) f.click(); }
  });
  bar.addEventListener('change', function(e) {
    var inp = e.target.closest('#prog-file');
    if (inp && inp.files && inp.files[0]) { progImportFile(inp.files[0]); inp.value = ''; }
  });
})();

// ---- Per-tile CSV export ---------------------------------------------------------
// Exports the OPEN package's affected-user list (exactly what the modal shows,
// including the current addressed/open checkbox state) as a worklist snapshot the
// client can hand to whoever executes the changes. Semicolon delimiter + UTF-8 BOM:
// European Excel opens comma-CSVs as one column and mangles accents without the
// BOM. Money is exported as whole-euro plain integers (no locale grouping, no
// cents) -- sidesteps the dot-vs-comma decimal ambiguity entirely and matches the
// dashboard's own whole-euro fmtEur display convention.
function csvCell(v) {
  var s = v == null ? '' : String(v);
  // Formula-injection guard -- ConvertTo-CsvSafeValue (Helpers.psm1) parity:
  // a leading = or @ or control char is always neutralized with a leading quote;
  // a leading + or - only when the value does NOT parse as a number.
  if (/^[=@\x00-\x1F]/.test(s)) { s = "'" + s; }
  else if (/^[+-]/.test(s) && !isFinite(Number(s))) { s = "'" + s; }
  return '"' + s.replace(/"/g, '""') + '"';
}
function csvDownload(filename, rows) {
  try {
    var body = rows.map(function(r) { return r.map(csvCell).join(';'); }).join('\r\n');
    var blob = new Blob([String.fromCharCode(0xFEFF) + body], { type: 'text/csv;charset=utf-8' });
    var url = URL.createObjectURL(blob);
    var a = document.createElement('a');
    a.href = url;
    a.download = filename;
    document.body.appendChild(a); a.click();
    setTimeout(function() { URL.revokeObjectURL(url); if (a.parentNode) a.parentNode.removeChild(a); }, 0);
  } catch (e) { window.alert('Could not export a CSV in this browser.'); }
}
// The cross-tile bubble as plain text for the CSV's "other track" column.
function crossTileText(u, currentKey) {
  if (!USER_OCCUR) buildUserOccur();
  var occ = USER_OCCUR[userKeyOf(u)] || [];
  for (var i = 0; i < occ.length; i++) {
    if (occ[i].key !== currentKey) { return PROGRESS[occ[i].key] ? 'done' : 'open'; }
  }
  return '';
}
function pkgCsvExport() {
  if (DEMO_applied) return;   // demo is throwaway -- anonymized data must not leave the page as a file
  if (!_modalPkg) return;
  var p = _modalPkg, isComp = _modalIsComp;
  var isPool = asArray(p.Tags).indexOf('UNASSIGNED_POOL') >= 0;
  var rows = [];
  if (isPool) {
    rows.push(['SKU', 'Unassigned seats', 'Annual savings (EUR)', 'Addressed']);
    _modalUsers.forEach(function(u) {
      var rk = rowKey(p, isComp, u);
      rows.push([u.Name, u.Dept, Math.round(Number(u.SavingsEUR) || 0), progIsDone(rk) ? 'yes' : 'no']);
    });
  } else {
    var otherLane = isComp ? 'Savings track' : 'Compliance track';
    var head = ['Name', 'UPN', 'Department', 'Assigned licenses', 'Annual license cost (EUR)'];
    // Attributed savings only in the savings lane -- a compliance package must not
    // export a user's savings booked in a different package (single-claimant rule,
    // same gate the modal drill-down enforces via !_modalIsComp).
    if (!isComp) { head.push('Attributed savings (EUR)'); }
    head.push('Addressed', otherLane);
    rows.push(head);
    _modalUsers.forEach(function(u) {
      var rk = rowKey(p, isComp, u);
      var r = [u.Name, u.UPN, u.Dept, u.Licenses, Math.round(Number(u.AnnualCostEUR) || 0)];
      if (!isComp) { r.push(Math.round(Number(u.SavingsEUR) || 0)); }
      r.push(progIsDone(rk) ? 'yes' : 'no', crossTileText(u, rk));
      rows.push(r);
    });
  }
  // Filename: action slug + run stamp only -- never the tenant name (the file may
  // be forwarded outside the org; PROGRESS_KEY's run-stamp segment is not
  // tenant-identifying, mirroring the demo-key reasoning).
  var stamp = String(PROGRESS_KEY).split('::').pop();
  var slug = String(p.Action || 'package').replace(/[^A-Za-z0-9_.-]+/g, '_').replace(/^_+|_+$/g, '') || 'package';
  csvDownload('M365_Remediation_' + slug + '_' + stamp + '.csv', rows);
}

// ---- Formatting helpers --------------------------------------------------------
// This dashboard intentionally renders NO effort hours or payback bands. The engine
// still computes EffortHours/Band (they ride in REMPLAN, reversible) but the
// proposal presents findings, savings, risk, prerequisites and renewal deadlines
// only -- effort/pricing/timeline is a separate fixed-price quotation. Do not
// reintroduce hour or payback figures here.
function asArray(x) { return x == null ? [] : (Array.isArray(x) ? x : [x]); }

// Whole-euro, de-DE grouping -- matches remediation-doc.js's fmtEur and the
// heatmap's fmtEur (both round; cents-precision reads as false accuracy on a
// customer-facing deliverable). parseFloat + isNaN guard: a malformed field
// must render 0 -- not the string 'NaN'.
function fmtEur(n) {
  var v = parseFloat(n);
  return (isNaN(v) ? 0 : Math.round(v)).toLocaleString('de-DE', { maximumFractionDigits: 0 });
}

function riskChip(risk) {
  var r = String(risk || 'Low');
  var cls = r.toLowerCase() === 'high' ? 'chip-risk-high' : (r.toLowerCase() === 'medium' ? 'chip-risk-medium' : 'chip-risk-low');
  return '<span class="chip ' + cls + '">risk: ' + escHtml(r) + '</span>';
}

// ---- Header KPIs ------------------------------------------------------------
function renderKpis() {
  var t = REMPLAN.Totals || {};
  // Count every work package the dashboard presents -- savings-lane (incl. the
  // zero-savings review/hygiene actions, which are still real work) AND the
  // compliance lane. The KPI is a worklist count, so it covers all tracks.
  var pkgCount = 0;
  asArray(REMPLAN.Phases).forEach(function(ph) { pkgCount += asArray(ph.Packages).length; });
  pkgCount += asArray(REMPLAN.ComplianceLane).length;
  var comp = Number(t.ComplianceCostEUR) || 0;
  var h = '';
  h += '<div class="kpi good"><div class="label">Recoverable</div><div class="value">' + fmtEur(t.SavingsEUR) + ' &#8364;</div><div class="sub">annual licence savings</div></div>';
  h += '<div class="kpi"><div class="label">Remediation actions</div><div class="value">' + pkgCount + '</div><div class="sub">across savings &amp; compliance</div></div>';
  h += '<div class="kpi comp"><div class="label">Compliance</div><div class="value">' + fmtEur(comp) + ' &#8364;</div><div class="sub">annual cost to close gaps</div></div>';
  h += '<div class="kpi"><div class="label">Users in scope</div><div class="value">' + Number(t.UserCount || 0) + '</div><div class="sub">with at least one action</div></div>';
  document.getElementById('kpis').innerHTML = h;
}

// ---- Phase columns + package cards -------------------------------------------
var PHASE_TITLES = [
  'Phase 1',
  'Phase 2',
  'Phase 3'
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
    + pkgProgressHtml(p, false)
    + '</div>';
}

// Phases render as columns 1-3 of a 4-column grid; the compliance lane is the
// 4th column (peach) -- it fills the space the short Phase 3 leaves and reads as
// a parallel track (compliance items are all Phase-3 structural work anyway).
function renderPhases() {
  var phases = asArray(REMPLAN.Phases);
  var h = '<div class="phase-grid">';
  phases.forEach(function(ph, pi) {
    var pkgs = asArray(ph.Packages);
    var sav = 0, usr = 0;
    pkgs.forEach(function(p) {
      sav += Number(p.SavingsEUR) || 0;
      // Pool package rows are unassigned SKUs, not people -- exclude from the
      // phase's "N user(s)" subtotal (its own card already labels them "SKU(s)").
      if (asArray(p.Tags).indexOf('UNASSIGNED_POOL') < 0) { usr += Number(p.UserCount) || 0; }
    });
    h += '<div class="phase-col"><h2>' + escHtml(PHASE_TITLES[pi] || ('Phase ' + (pi + 1))) + '</h2>';
    h += '<div class="phase-sub">' + fmtEur(sav) + ' &#8364;/yr &middot; ' + usr + ' user(s)</div>';
    if (pkgs.length === 0) {
      h += '<div class="pkg-empty">Nothing found -- this area is already optimized.</div>';
    } else {
      pkgs.forEach(function(p, ki) { h += pkgCard(p, pi, ki); });
    }
    h += '</div>';
  });

  // 4th column -- Compliance (de-risk, not savings)
  var lane = asArray(REMPLAN.ComplianceLane);
  var comp = Number((REMPLAN.Totals || {}).ComplianceCostEUR) || 0;
  h += '<div class="phase-col comp-col"><h2>Compliance</h2>';
  h += '<div class="phase-sub">' + fmtEur(comp) + ' &#8364;/yr &middot; de-risk, not savings</div>';
  if (lane.length === 0) {
    h += '<div class="pkg-empty">Nothing found -- no compliance licensing gaps were detected.</div>';
  } else {
    lane.forEach(function(p, ci) {
      h += '<div class="comp-card" data-comp="' + ci + '">'
        + '<div class="pkg-title">' + escHtml(p.Action) + '</div>'
        + '<div class="pkg-amount">' + fmtEur(p.ComplianceCostEUR) + ' &#8364;/yr</div>'
        + '<div class="pkg-chips"><span class="chip chip-users">' + Number(p.UserCount || 0) + ' user(s)</span>' + riskChip(p.RiskClass) + '</div>'
        + pkgProgressHtml(p, true)
        + '</div>';
    });
  }
  h += '</div>';

  h += '</div>';
  document.getElementById('phases').innerHTML = h;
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
// by design: UPN=partnumber (identity only -- rowKey/sort/progress tracking,
// not rendered), Name=friendly name, Dept='N seat(s)' (table header carries
// "Unassigned" once instead of repeating it per row).
// State for the second-level user-detail view (back navigation re-renders the package).
var _modalPkg = null, _modalIsComp = false, _modalUsers = [];

function renderPackageModal(p, isCompliance) {
  if (!p) return;
  _modalPkg = p; _modalIsComp = !!isCompliance;
  var save = Number(p.SavingsEUR) || 0;
  var isPool = asArray(p.Tags).indexOf('UNASSIGNED_POOL') >= 0;
  var h = '<h3>' + escHtml(p.Action) + '</h3>';

  // Affected users sorted A->Z by display name (case-insensitive). Pool SKU rows
  // are not users -- they stay biggest-reclaim-first. Computed up front (rather
  // than down by the affected-users table) so the meta row below can place the
  // Export CSV button, which depends on it having rows.
  var users = asArray(p.Users).slice().sort(isPool
    ? function(a, b) { return (Number(b.SavingsEUR) || 0) - (Number(a.SavingsEUR) || 0); }
    : function(a, b) { return String(a.Name || a.UPN || '').localeCompare(String(b.Name || b.UPN || ''), undefined, { sensitivity: 'base' }); });
  _modalUsers = users;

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
  // Export CSV sits right next to the risk chip (Bruno ask, 2026-07-16 -- was
  // down by the affected-users label). Index-free data- attribute, delegated
  // handler (XSS posture). Hidden in demo mode -- anonymized data must not
  // leave the page as a file.
  if (users.length > 0 && !DEMO_applied) {
    h += '<button type="button" class="prog-btn csv-btn" data-csv="1" title="Download this list as a semicolon-delimited CSV for Excel">Export CSV</button>';
  }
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

  // Every affected row is checkable (auto-saved). Pool rows are SKUs -- still
  // checkable ("trued this SKU down") but no per-user detail drill-down.
  // chkTd: index-only data- attributes (no user data in the DOM -- XSS posture).
  function chkTd(ui, done) {
    return '<td class="chk-cell"><span class="row-chk' + (done ? ' done' : '') + '" data-chk="1" data-u="' + ui + '" role="checkbox" aria-checked="' + (done ? 'true' : 'false') + '" title="Mark addressed"></span></td>';
  }
  if (users.length > 0) {
    h += '<div class="modal-section"><div class="m-label">' + (isPool ? 'Affected SKUs' : 'Affected users') + ' (' + users.length + ')' + (isPool ? ' -- tick when trued down' : ' -- click a row for detail, tick the box when addressed') + '</div>';
    h += '<div id="modal-progress" class="pkg-progress"></div>';
    // Pool keeps Seats + per-SKU savings (meaningful, no drill-down); the user table
    // shows Name + UPN, plus a cross-tile hint when the user also appears elsewhere.
    // Part number dropped (2026-07-13, Bruno ask) -- SKU friendly Name is enough for
    // this audience; "unassigned" moves to the column header instead of every row.
    if (isPool) {
      h += '<table class="modal-table"><thead><tr><th class="chk-cell"></th><th>Name</th><th>Unassigned seats</th><th class="num">&#8364;/yr</th></tr></thead><tbody>';
      users.forEach(function(u, ui) {
        var rk = rowKey(p, isCompliance, u), done = progIsDone(rk);
        h += '<tr' + (done ? ' class="done"' : '') + '>' + chkTd(ui, done) + '<td>' + escHtml(u.Name) + '</td><td>' + escHtml(u.Dept) + '</td><td class="num">' + fmtEur(u.SavingsEUR) + '</td></tr>';
      });
    } else {
      // The cross-tile column is always the OPPOSITE lane (a user has at most one
      // savings + one compliance tile), so name it after that lane directly.
      var otherLane = isCompliance ? 'Savings' : 'Compliance';
      h += '<table class="modal-table"><thead><tr><th class="chk-cell"></th><th>Name</th><th>UPN</th><th class="xt-cell" title="Status in the ' + otherLane + ' track">' + otherLane + '</th></tr></thead><tbody>';
      users.forEach(function(u, ui) {
        var rk = rowKey(p, isCompliance, u), done = progIsDone(rk);
        h += '<tr class="u-row' + (done ? ' done' : '') + '" data-u="' + ui + '">' + chkTd(ui, done) + '<td>' + escHtml(u.Name) + '</td><td>' + escHtml(u.UPN) + '</td><td class="xt-cell">' + crossTileHint(u, rk) + '</td></tr>';
      });
    }
    h += '</tbody></table></div>';
  }

  document.getElementById('modal-content').innerHTML = h;
  document.getElementById('modal-root').classList.add('open');
  updateModalProgress();
}

// ---- Heatmap assessment renderer (formatRec pipeline) ---------------------------
// KEEP IN SYNC with M365-Heatmap.ps1: cleanBody, extractAmount, styleNotes,
// getTagLabelStyle are copied VERBATIM from the heatmap so the remediation user
// modal renders assessments identically (tag bubbles, amount badges, NOTE/
// SECURITY/CAUTION/IMPORTANT callouts). TAG_DISPLAY_LABELS and TAG_LABEL_STYLE_MAP
// are injected as consts above (from modules/TagDisplay.psm1).
// formatRecBody() (multi-sentence bodies -> bulleted list, NOTE/CAUTION callouts)
// is now byte-identical to the heatmap's copy -- KEEP IN SYNC.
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
  return TAG_LABEL_STYLE_MAP[tag] || { border:'#48349a', bg:'rgba(72,52,154,.15)', text:'var(--text-secondary)' };
}
// Render a segment body for readability. Single-sentence bodies render inline
// (verbatim). Multi-sentence bodies become a bulleted list -- each sentence is a
// <li>, except NOTE:/SECURITY:/CAUTION:/IMPORTANT: sentences which break out as
// their own styleNotes() callout block (order preserved). A sentinel avoids JS
// regex lookbehind for older-browser safety.
// KEEP-IN-SYNC with M365-Heatmap.ps1 formatRecBody().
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
  sentences.forEach(function(s){
    if (/\b(NOTE|SECURITY|CAUTION|IMPORTANT):/i.test(s)) {
      flush();
      out += styleNotes(escHtml(s));
    } else {
      bullets.push('<li style="margin-bottom:4px;line-height:1.5">' + escHtml(s) + '</li>');
    }
  });
  flush();
  return out;
}

// onlyTags (optional): when provided, render only segments whose tag is in the
// list -- used by the compliance user modal to show just the compliance-gap
// finding, not the user's unrelated savings findings. Falls back to all segments
// if the filter would leave nothing.
function formatRec(raw, tags, onlyTags) {
  if (!raw) return '<span style="color:var(--text-dim)">No assessment text available.</span>';
  const parts = raw.split(' | ').filter(p => p.trim());
  const tagArr = Array.isArray(tags) ? tags : (tags ? [tags] : []);
  if (parts.length === 0) return escHtml(raw);
  var filter = (onlyTags && onlyTags.length) ? onlyTags : null;
  if (filter && !parts.some(function(p, i){ return filter.indexOf(tagArr[i]) >= 0; })) {
    filter = null;  // nothing matched -- don't blank the assessment, show all
  }
  const items = parts.map((p, i) => {
    const tag = (i < tagArr.length) ? tagArr[i] : null;
    // COPILOT_ACTIVE renders like any other segment (KEEP-IN-SYNC with the heatmap's
    // formatRec: the old skip blanked the segment from the per-user assessment view).
    // Compliance modal: keep only the segments matching the package's tags
    if (filter && filter.indexOf(tag) < 0) return '';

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
  if (!_modalIsComp && Number(u.SavingsEUR) > 0) {
    h += '<div class="modal-section"><div class="m-label">Savings attributed to this package</div><p>' + fmtEur(u.SavingsEUR) + ' &#8364;/yr</p></div>';
  }
  if (DEMO_applied) {
    // Recommendation text can embed real UPNs/names the demo rewrite cannot reach.
    h += '<div class="modal-section"><div class="m-label">Assessment</div><p class="text-muted">Hidden in demo mode -- the assessment text may contain real identifiers.</p></div>';
  } else if (u.Rec) {
    // Heatmap formatRec pipeline: AllTags is semicolon-joined, 1:1 with ' | ' segments.
    // In a compliance package, show ONLY the compliance-gap segment(s) -- pass the
    // package's tags as the filter so unrelated savings findings are hidden.
    var recTags = String(u.AllTags || '').split(';').map(function(t){ return t.trim(); }).filter(function(t){ return t; });
    var onlyTags = (_modalIsComp && _modalPkg) ? asArray(_modalPkg.Tags) : null;
    h += '<div class="modal-section"><div class="m-label">Assessment</div>' + formatRec(u.Rec, recTags, onlyTags) + '</div>';
  }
  h += '<div class="modal-section"><a href="#" class="back-link" data-back="1">&#8592; Back to package</a></div>';
  document.getElementById('modal-content').innerHTML = h;
}

function showUserModal(ui) { renderUserModal(_modalUsers[ui]); }

// Delegated clicks INSIDE the modal: user-row drill-down + back navigation.
// Indices only in data- attributes (heatmap XSS posture).
document.getElementById('modal-content').addEventListener('click', function(e) {
  // Row checkmark toggle -- runs before the row drill-down so ticking the box
  // never opens the detail view. Auto-saves and refreshes card/modal/toolbar counts.
  var chk = e.target.closest('[data-chk]');
  if (chk) {
    var cu = _modalUsers[parseInt(chk.getAttribute('data-u'), 10)];
    if (cu && _modalPkg) {
      var k = rowKey(_modalPkg, _modalIsComp, cu);
      progToggle(k);
      var done = progIsDone(k);
      chk.classList.toggle('done', done);
      chk.setAttribute('aria-checked', done ? 'true' : 'false');
      var tr = chk.closest('tr'); if (tr) tr.classList.toggle('done', done);
      updateModalProgress();
      renderPhases();
      renderProgressToolbar();
      refreshUserSearch();
    }
    return;
  }
  var csv = e.target.closest('[data-csv]');
  if (csv) { pkgCsvExport(); return; }
  var back = e.target.closest('[data-back]');
  if (back) { e.preventDefault(); if (_modalPkg && isModalOpen()) renderPackageModal(_modalPkg, _modalIsComp); return; }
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

// ONE delegated click listener on the grid; indices travel via data- attributes
// so no user-derived data ever lands in an inline handler (heatmap XSS posture).
// Handles both phase package cards and the 4th-column compliance cards.
document.getElementById('phases').addEventListener('click', function(e) {
  var comp = e.target.closest('.comp-card');
  if (comp) { showComplianceModal(parseInt(comp.getAttribute('data-comp'), 10)); return; }
  var card = e.target.closest('.pkg-card');
  if (!card) return;
  showPackageModal(parseInt(card.getAttribute('data-phase'), 10), parseInt(card.getAttribute('data-pkg'), 10));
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
    // Once the 40-name pool has cycled, a bare modulo would hand the 41st distinct
    // user the SAME name (and, since UPN is derived from it, the same fake UPN) as
    // the 1st -- silently merging two real people into one demo identity everywhere
    // that identity is used as a key (user search, cross-tile tracking). A wrap
    // suffix keeps every returned identity unique while the base 40 names stay
    // exactly as before (cubic P2, PR #76 review).
    var base = DEMO_CHARACTER_NAMES[DEMO_nameIndex % DEMO_CHARACTER_NAMES.length];
    var wrap = Math.floor(DEMO_nameIndex / DEMO_CHARACTER_NAMES.length);
    DEMO_nameMap[key] = wrap > 0 ? (base + ' ' + (wrap + 1)) : base;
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
  // PROGRESS_KEY is baked in server-side from the REAL tenant name (see the
  // PS-side `const PROGRESS_KEY = ...` injection) so it survives view source
  // and any exported/localStorage-persisted progress file. Demo mode is meant
  // for external sharing (e.g. a sales deck) -- the real tenant name must not
  // leak through this channel. Repoint the mutable ACTIVE_PROGRESS_KEY (every
  // consumer -- progLoad/progSave/progExport/the toolbar -- reads that, never
  // the const) at a redacted placeholder BEFORE any of them run. Run stamp is
  // kept (harmless, not tenant-identifying) so demo keys stay unique per run.
  ACTIVE_PROGRESS_KEY = 'loa-remplan::demo-tenant::' + String(PROGRESS_KEY).split('::').pop();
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
  // Demo is throwaway: never show or persist real progress under fake names.
  PROGRESS = {};
  USER_OCCUR = null;   // UPNs were rewritten -- rebuild the cross-tile index on next render
  SEARCH_INDEX = null; // same invalidation for the user-search index (rebuilds anonymized)
  // Re-render after anonymization (renderUserSearch also resets the input +
  // results, so no pre-anonymization names can linger in a rendered result list)
  document.getElementById('modal-root').classList.remove('open');
  renderKpis();
  renderPhases();
  renderUnplanned();
  renderProgressToolbar();
  renderUserSearch();
}

// ---- Global user search ----------------------------------------------------------
// Type a name or UPN, see every tile that user sits in (with its done/open state),
// click a tile to open that package. The index is built lazily from REMPLAN -- so
// it reflects the demo-anonymized names under ?demo=1 -- and invalidated whenever
// the underlying data is rewritten (DEMO_Anonymize sets it null, like USER_OCCUR).
var SEARCH_INDEX = null;
var _searchMatches = [];
function buildSearchIndex() {
  SEARCH_INDEX = [];
  var byUser = {};
  function add(p, phaseIdx, pkgIdx, compIdx, isComp) {
    if (asArray(p.Tags).indexOf('UNASSIGNED_POOL') >= 0) return;   // pool rows are SKUs, not users
    asArray(p.Users).forEach(function(u) {
      var id = userKeyOf(u);
      if (!id) return;
      if (!byUser[id]) {
        byUser[id] = { name: String(u.Name || ''), upn: String(u.UPN || ''), tiles: [] };
        SEARCH_INDEX.push(byUser[id]);
      }
      byUser[id].tiles.push({ phaseIdx: phaseIdx, pkgIdx: pkgIdx, compIdx: compIdx, isComp: isComp, label: String(p.Action || ''), key: rowKey(p, isComp, u) });
    });
  }
  asArray(REMPLAN.Phases).forEach(function(ph, pi) { asArray(ph.Packages).forEach(function(p, ki) { add(p, pi, ki, -1, false); }); });
  asArray(REMPLAN.ComplianceLane).forEach(function(p, ci) { add(p, -1, -1, ci, true); });
}
function renderUserSearch() {
  var el = document.getElementById('usersearch');
  if (!el) return;
  el.innerHTML = '<div class="user-search">'
    + '<input type="text" id="user-search-input" placeholder="Find a user by name or UPN..." autocomplete="off" aria-label="Find a user by name or UPN">'
    + '<div id="user-search-results"></div></div>';
}
// Re-runs the CURRENT query so open search-result badges reflect PROGRESS after it
// changes elsewhere (checkbox toggle, import, reset) -- without this the panel kept
// showing a stale done/open state until the user re-typed the query (cubic P2, PR #76
// review). No-ops when the search box is empty/absent (nothing rendered to refresh).
function refreshUserSearch() {
  var input = document.getElementById('user-search-input');
  if (input && input.value) { runUserSearch(input.value); }
}
function runUserSearch(q) {
  var box = document.getElementById('user-search-results');
  if (!box) return;
  q = String(q || '').trim().toLowerCase();
  _searchMatches = [];
  if (q.length < 2) { box.innerHTML = ''; return; }
  if (!SEARCH_INDEX) buildSearchIndex();
  var MAX_RESULTS = 20;
  for (var i = 0; i < SEARCH_INDEX.length && _searchMatches.length < MAX_RESULTS; i++) {
    var u = SEARCH_INDEX[i];
    if (u.name.toLowerCase().indexOf(q) >= 0 || u.upn.toLowerCase().indexOf(q) >= 0) { _searchMatches.push(u); }
  }
  if (_searchMatches.length === 0) { box.innerHTML = '<div class="us-none">No user matches.</div>'; return; }
  // Result rows: names/UPNs through escHtml; tile chips carry index-only data-
  // attributes (heatmap XSS posture -- no user data in handlers or attributes).
  var h = '';
  _searchMatches.forEach(function(u, si) {
    var tiles = u.tiles.map(function(t, ti) {
      var done = !!PROGRESS[t.key];
      return '<span class="us-tile" data-si="' + si + '" data-ti="' + ti + '" role="button" tabindex="0" title="' + (t.isComp ? 'Compliance' : 'Savings') + ' -- open this package">'
        + escHtml(t.label) + '<span class="xt-bub ' + (done ? 'done' : 'open') + '">' + (done ? 'done' : 'open') + '</span></span>';
    }).join('');
    h += '<div class="us-row"><span class="us-name">' + escHtml(u.name) + '</span><span class="us-upn">' + escHtml(u.upn) + '</span><span class="us-tiles">' + tiles + '</span></div>';
  });
  box.innerHTML = h;
}
(function() {
  var root = document.getElementById('usersearch');
  if (!root) return;
  root.addEventListener('input', function(e) {
    if (e.target && e.target.id === 'user-search-input') { runUserSearch(e.target.value); }
  });
  root.addEventListener('keydown', function(e) {
    if (e.key === 'Escape' && e.target && e.target.id === 'user-search-input') { e.target.value = ''; runUserSearch(''); }
  });
  root.addEventListener('click', function(e) {
    var tile = e.target.closest('[data-si]');
    if (!tile) return;
    var u = _searchMatches[parseInt(tile.getAttribute('data-si'), 10)];
    if (!u) return;
    var t = u.tiles[parseInt(tile.getAttribute('data-ti'), 10)];
    if (!t) return;
    if (t.isComp) { showComplianceModal(t.compIdx); } else { showPackageModal(t.phaseIdx, t.pkgIdx); }
  });
})();

// ---- "How it works" guide (orientation; opens in the shared modal) -------------
function showHowItWorks() {
  _modalPkg = null; _modalIsComp = false;   // not a package view -- keeps Reset/Import from refreshing it
  var h = '<h3>How this remediation plan works</h3>'
    + '<p class="guide-lead">This dashboard turns the License Optimization Assessment into a phased, actionable worklist. Each card is a work package -- users or SKUs that share one remediation action. Click any card for its steps, prerequisites, the verification question to ask, and the affected users.</p>'
    + '<div class="guide-modal">'
    + '<div class="modal-section"><div class="m-label">The three phases</div><ul class="lic-list">'
    +   '<li><strong>Phase 1</strong> -- quick wins that need no end-user interaction (reclaim disabled / never-used licenses, true down unassigned seats).</li>'
    +   '<li><strong>Phase 2</strong> -- right-sizing that must be confirmed per user before any change; each package carries a verification question.</li>'
    +   '<li><strong>Phase 3</strong> -- structural changes (suite consolidations, mailbox conversions) planned alongside your broader roadmap.</li>'
    + '</ul></div>'
    + '<div class="modal-section"><div class="m-label">Compliance -- de-risk, not savings</div>'
    +   '<p>The peach <strong>Compliance</strong> column is separate from savings: it is an estimated annual <em>cost</em> to close licensing gaps (or the gaps can be excluded from policy scope to avoid it). These figures are never mixed into the recoverable-spend totals.</p></div>'
    + '<div class="modal-section"><div class="m-label">Tracking your progress</div><ul class="lic-list">'
    +   '<li>Tick the box next to a user or SKU as you address them -- each tick <strong>auto-saves to this browser instantly</strong> (no Save button).</li>'
    +   '<li>Progress survives a reload and the next day on the same machine. Use <strong>Export progress</strong> for a portable backup or to move to another PC; <strong>Import</strong> restores it.</li>'
    +   '<li>Each package shows an <strong>X / Y addressed</strong> bar; the header shows your overall progress.</li>'
    + '</ul></div>'
    + '<div class="modal-section"><div class="m-label">Cross-track status</div>'
    +   '<p>A user can have both a savings item and a compliance item. In each affected-user table the right-hand column is named after the <em>other</em> track -- <strong>Compliance</strong> in a savings package, <strong>Savings</strong> in a compliance package -- and a <span class="xt-bub done">done</span> or <span class="xt-bub open">open</span> bubble shows whether the counterpart item is already handled. The two tracks are tracked independently.</p></div>'
    + '<div class="modal-section"><div class="m-label">Good to know</div><ul class="lic-list">'
    +   '<li>Every package is <strong>advisory</strong>: it presents options based on observed usage; the decision for each user stays with your organization.</li>'
    +   '<li>Renewal <em>deadlines</em> on a card are hard dates -- act before them to true down at renewal.</li>'
    +   '<li>Remediation effort and pricing are scoped <strong>separately</strong> as a fixed-price quotation.</li>'
    + '</ul></div>'
    + '</div>';
  document.getElementById('modal-content').innerHTML = h;
  document.getElementById('modal-root').classList.add('open');
}
(function() {
  var b = document.getElementById('howitworks-btn');
  if (b) b.addEventListener('click', showHowItWorks);
})();

// Demo trigger: ?demo=1 URL param (works on file:// -- append it to the file URL).
// Must run BEFORE progLoad()/the first render -- DEMO_Anonymize() repoints
// ACTIVE_PROGRESS_KEY at a redacted placeholder, and progLoad() must never
// read real localStorage progress (under the real-tenant key) into a demo
// view, even for the very first paint.
var _isDemoView = false;
try {
  _isDemoView = /[?&]demo=1(&|$)/.test(window.location.search);
  if (_isDemoView) { DEMO_Anonymize(); }
} catch (demoErr) { /* location unavailable in exotic embeddings -- demo stays off */ }

progLoad();
renderKpis();
renderPhases();
renderUnplanned();
renderProgressToolbar();
renderUserSearch();

// Auto-open the guide on first visit (once per browser; skipped in demo mode so it
// never lands in a presentation screenshot). Mirrors the heatmap welcome behaviour:
// if localStorage is unavailable (private mode), show it rather than suppress it.
if (!_isDemoView) {
  try {
    if (!window.localStorage.getItem('loa_remplan_guide_seen')) {
      showHowItWorks();
      window.localStorage.setItem('loa_remplan_guide_seen', '1');
    }
  } catch (guideErr) { showHowItWorks(); }
}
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
