#Requires -Version 7.0
<#
.SYNOPSIS
    Standalone post-processor: renders the remediation proposal document
    (M365_RemediationProposal_<ts>.docx) from a completed audit's CSVs.
    Companion deliverable to M365-RemediationPlan.ps1 (HTML dashboard).
    Spec: docs/superpowers/specs/2026-06-12-remediation-plan-design.md, Deliverable 2.
.PARAMETER OutputFolder
    Folder containing the LOA output files. Defaults to the repository's output folder, from any working directory.
.PARAMETER ReportCsv
    Explicit user CSV; if omitted the newest M365_LicenseOptimization_*.csv is used.
.PARAMETER CustomerName
    Customer name for the cover page. Falls back to ExecutiveSummary CSV derivation.
.PARAMETER LogoPath
    Optional cover watermark image (jpg/jpeg/png): the first-page footer artwork, replacing
    assets\footer-frontpage.jpg. Validated before use.
.PARAMETER PayloadOnly
    Write the JSON payload and exit -- skips node entirely. Used by Pester tests.
#>
[CmdletBinding()]
param(
    [string]$OutputFolder = (Join-Path (Split-Path -Parent $PSScriptRoot) 'output'),
    [string]$ReportCsv,
    [string]$CustomerName = '',
    [string]$LogoPath,
    [switch]$PayloadOnly
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# ── Validate cover image path ─────────────────────────────────────────────────
# KEEP IN SYNC with LogoPath validation in M365-AssessmentDoc.ps1
# NOTE: Write-Error + return here is non-fatal BY DESIGN (matches AssessmentDoc):
# it exits this script without tripping the orchestrator's catch -- the audit run
# must never fail over an optional cover image. The node-failure path DOES throw.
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

# ── Resolve ReportCsv ─────────────────────────────────────────────────────────
# KEEP IN SYNC with M365-RemediationPlan.ps1 CSV discovery block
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

# ── Extract run timestamp from filename ──────────────────────────────────────
# KEEP IN SYNC with M365-RemediationPlan.ps1 run-stamp extraction block
$runStamp = $null
if ([System.IO.Path]::GetFileName($ReportCsv) -match '_(\d{8}_\d{6})\.csv$') {
    $runStamp = $Matches[1]
}
if (-not $runStamp) { $runStamp = (Get-Date).ToString('yyyyMMdd_HHmmss') }

# ── Pair same-run SKU Inventory CSV ──────────────────────────────────────────
# KEEP IN SYNC with M365-RemediationPlan.ps1 SkuInventory pairing block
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

# ── Load CSVs ─────────────────────────────────────────────────────────────────
$userRows = @(Import-Csv -Path $ReportCsv -Encoding UTF8)
$skuRows  = @()
if ($skuCsvPath -and (Test-Path -LiteralPath $skuCsvPath)) {
    $skuRows = @(Import-Csv -Path $skuCsvPath -Encoding UTF8)
}

# ── Tenant name derivation ────────────────────────────────────────────────────
# Priority: -CustomerName param -> same-run ExecutiveSummary CSV -> fallback
# KEEP IN SYNC with tenant-name derivation in M365-RemediationPlan.ps1
if (-not $CustomerName) {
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
        if ($tenantRow) { $CustomerName = [string]$tenantRow.'Users' }
    }
    if (-not $CustomerName) { $CustomerName = 'M365 Tenant' }
}

# ── Load RemediationEngine and build plan ─────────────────────────────────────
# This script lives in postprocess/; the repository resources it uses (modules, data, assets) are under the repository root.
$repoRoot = Split-Path -Parent $PSScriptRoot
# -DisableNameChecking: Helpers exports Download-GraphReport(NoPeriod), and "Download" is
# not an approved PowerShell verb -- without the switch this prints an "unapproved verbs"
# warning mid-run. See M365-RemediationPlan.ps1's fuller note; the flag is on every
# repo-module import so the rule needs no per-module list.
# Reuse the caller's Helpers instance so its initialized run logger remains active.
Import-Module "$repoRoot\modules\Helpers.psm1" -DisableNameChecking
Import-Module "$repoRoot\modules\RemediationEngine.psm1" -Force -DisableNameChecking
# After node writes the document, Word refreshes and re-saves it (Table of Contents filled,
# Word's own application/author properties) -- optional, watchdog-guarded, never fatal.
Import-Module "$repoRoot\modules\DocxFinalize.psm1" -Force -DisableNameChecking

$actionsPath = Join-Path $repoRoot 'remediation\RemediationActions.json'
$actionData  = Import-RemediationActions -Path $actionsPath
$config      = Get-EngagementConfig -ScriptRoot $repoRoot
# ORDER IS LOAD-BEARING -- see the identical block in M365-RemediationPlan.ps1: Initialize-SkuData
# populates the Helpers module-scope price state the engine's target-license pass reads, and Helpers
# must be imported before RemediationEngine so TargetLicense's dependency guard binds to THIS
# initialized instance instead of nesting a fresh empty one (every price would read 0).
$skuData     = Initialize-SkuData -ScriptRoot $repoRoot -WarningAction SilentlyContinue
$plan        = Build-RemediationPlan -UserRows $userRows -SkuRows $skuRows -ActionData $actionData -Config $config -SkuData $skuData

# ── Format report date from run timestamp ─────────────────────────────────────
$reportDate = $runStamp
if ($runStamp -match '^(\d{4})(\d{2})(\d{2})_') {
    $reportDate = "$($Matches[3])/$($Matches[2])/$($Matches[1])"
}

# ── Ensure output folder exists ───────────────────────────────────────────────
if (-not (Test-Path -LiteralPath $OutputFolder)) {
    New-Item -ItemType Directory -Path $OutputFolder -Force | Out-Null
}

# ── Build payload -- strip Users[] from each package to keep the JSON lean ────
# The docx generator works at package level (Action, UserCount, savings, etc.).
# Users[] bloats the file and is not needed for the proposal document.
# IMPORTANT: do NOT mutate the engine's plan object -- build shallow copies.
function Remove-UsersFromPackages {
    param([array]$Packages)
    $result = @()
    foreach ($pkg in $Packages) {
        # Select-Object -ExcludeProperty Users returns a new PSCustomObject without Users
        $result += $pkg | Select-Object -ExcludeProperty Users
    }
    return $result
}

$strippedPhases = @()
foreach ($phase in @($plan.Phases)) {
    $strippedPhase = [PSCustomObject]@{
        Number   = $phase.Number
        Packages = @(Remove-UsersFromPackages -Packages @($phase.Packages))
    }
    $strippedPhases += $strippedPhase
}

$strippedCompliance = @(Remove-UsersFromPackages -Packages @($plan.ComplianceLane))

# TargetLicense (base-license-only cohort/mix view) is Build-RemediationPlan's 5th
# return key -- an empty aggregate when -SkuData is unavailable, never $null in that
# path (contract section 3c fail-closed). The docx renders the pre-aggregated rollup
# only, so drop the per-user drill-down array (TargetLicense.Users) the same way
# packages drop Users[]; this also keeps every per-user Name/UPN/Dept out of the
# proposal payload.
# The engine guarantees a non-null aggregate on every path (modules/RemediationEngine.psm1
# emits TargetLicense from Get-TargetLicenseAggregate real/catch/no-SkuData alike -- "a stub
# or a null would turn a data problem into a renderer crash"), so trust the contract here
# exactly as the four keys below do. NOTE: a bare $plan.TargetLicense probe would NOT be a
# safe guard anyway -- under Set-StrictMode -Version Latest a missing hashtable
# key THROWS PropertyNotFoundException rather than returning $null.
$strippedTargetLicense = $plan.TargetLicense | Select-Object -ExcludeProperty Users

# Build-RemediationPlan returns Phases/ComplianceLane/Unplanned/Totals PLUS the
# TargetLicense aggregate -- five keys. $strippedPlan is a literal, so every key must
# be listed here explicitly; any key omitted is silently dropped.
$strippedPlan = @{
    Phases         = $strippedPhases
    ComplianceLane = $strippedCompliance
    Unplanned      = $plan.Unplanned
    Totals         = $plan.Totals
    TargetLicense  = $strippedTargetLicense
}

$payload = @{
    customerName  = $CustomerName
    reportDate    = $reportDate
    runStamp      = $runStamp
    generatedOn   = (Get-Date -Format 'dd/MM/yyyy')
    plan          = $strippedPlan
}

# ── Write payload JSON ────────────────────────────────────────────────────────
$payloadPath = Join-Path $OutputFolder "M365_RemediationProposal_$runStamp.json"
$payload | ConvertTo-Json -Depth 12 | Set-Content -Path $payloadPath -Encoding UTF8

if ($PayloadOnly) {
    Write-Host "  Payload written: $payloadPath" -ForegroundColor Green
    return
}

# ── Node step: auto-install docx, invoke remediation-doc.js ──────────────────
# KEEP IN SYNC with docx auto-install mechanism in M365-AssessmentDoc.ps1
$generatorDir = Join-Path $repoRoot 'report'
$generatorPath = Join-Path $generatorDir 'remediation-doc.js'
$docxPath = Join-Path $OutputFolder "M365_RemediationProposal_$runStamp.docx"

# Pin to major 9 -- the remediation-doc.js API surface is verified against docx 9.x
$docxPin = 'docx@^9.6.1'
$docxModulePath = Join-Path $repoRoot 'node_modules' 'docx'
if (-not (Test-Path $docxModulePath)) {
    Write-Host "  Installing required Node package: $docxPin..." -ForegroundColor DarkYellow
    Push-Location $repoRoot
    # Capture install output so it can be surfaced on failure -- silencing npm's stderr with
    # Out-Null made install failures (proxy, registry, EACCES) undiagnosable in the field.
    # try/finally: a terminating npm error must not leave the caller (the orchestrator
    # session) stranded in this directory
    try { $npmOut = & npm install $docxPin --save 2>&1 }
    finally { Pop-Location }
    if (-not (Test-Path $docxModulePath)) {
        if ($npmOut) { Write-Host ($npmOut | Out-String) -ForegroundColor DarkRed }
        Write-Error "Failed to install '$docxPin' npm package. Run 'npm install $docxPin' manually in $repoRoot then retry."
        return
    }
}

Write-Host "  Generating remediation proposal document..." -ForegroundColor Cyan
$nodeArgs = @($generatorPath, $payloadPath, $docxPath)
if ($LogoPath) {
    $nodeArgs += '--cover'
    $nodeArgs += $LogoPath
}

$nodeStderr = $null
# Capture all output (stdout + merged stderr) for error reporting; also write to host
# so node progress/warnings are visible without requiring -Verbose.
& node @nodeArgs 2>&1 | Tee-Object -Variable nodeStderr | ForEach-Object { Write-Host $_ }

if ($LASTEXITCODE -ne 0) {
    $errMsg = if ($nodeStderr) { ($nodeStderr | Out-String).Trim() } else { 'node exited with code ' + $LASTEXITCODE }
    # Keep payload JSON on failure for diagnosis
    throw "remediation-doc.js failed (exit $LASTEXITCODE): $errMsg"
}

Write-Host "  Remediation proposal written: $docxPath" -ForegroundColor Green
# Clean up payload JSON after successful docx generation
Remove-Item -Path $payloadPath -Force -ErrorAction SilentlyContinue
$wordRefresh = Complete-LoaWordDocument -Path $docxPath
if ($wordRefresh.Finalized) {
    Write-Host "  Word refresh: table of contents filled, document properties set" -ForegroundColor DarkGreen
} else {
    Write-Host "  Word refresh skipped ($($wordRefresh.Reason)) -- Word fills the table of contents when the document is first opened" -ForegroundColor DarkYellow
}
