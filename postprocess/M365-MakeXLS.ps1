<#
.SYNOPSIS
    Standalone wrapper: generates M365_LicenseOptimization_*.xlsx from existing LOA CSV outputs.

.DESCRIPTION
    Discovers the latest CSV files in OutputFolder, loads them, and calls
    Export-LicenseOptimizationXlsx (modules/ExcelWriter.psm1) to produce the XLSX.

    Use this script to regenerate the XLSX post-hoc without re-running the full audit.
    During a live audit run, Invoke-M365LOA.ps1 calls ExcelWriter.psm1 directly.

.PARAMETER OutputFolder
    Path containing the LOA output CSV files. Defaults to the repository's output folder, from any working directory.

.EXAMPLE
    pwsh -File postprocess/M365-MakeXLS.ps1 -OutputFolder ./output
#>
[CmdletBinding()]
param(
    [string]$OutputFolder = (Join-Path (Split-Path -Parent $PSScriptRoot) 'output')
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# This script lives in postprocess/; the repository resources it uses (modules, data, assets) are under the repository root.
$repoRoot = Split-Path -Parent $PSScriptRoot
Import-Module "$repoRoot\modules\ExcelWriter.psm1" -Force -DisableNameChecking

# ── Locate latest CSVs ─────────────────────────────────────────────────────────
function Get-LatestCsv ([string]$folder, [string]$pattern) {
    $files = @(Get-ChildItem -Path $folder -Filter $pattern -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending)
    if ($files.Count -eq 0) { return $null }
    return $files[0].FullName
}

$mainCsv   = Get-LatestCsv $OutputFolder 'M365_LicenseOptimization_*.csv'
$execCsv   = Get-LatestCsv $OutputFolder 'M365_ExecutiveSummary_*.csv'
$skuCsv    = Get-LatestCsv $OutputFolder 'M365_SkuInventory_*.csv'
$groupsCsv = Get-LatestCsv $OutputFolder 'M365_LicenseGroups_*.csv'
$plansCsv  = Get-LatestCsv $OutputFolder 'M365_ServicePlanDetail_*.csv'

if (-not $mainCsv) {
    Write-Error "No M365_LicenseOptimization_*.csv found in $OutputFolder"
    return
}
if (-not $execCsv) {
    Write-Error "No M365_ExecutiveSummary_*.csv found in $OutputFolder"
    return
}

# Derive timestamp from main CSV filename
$ts = [System.IO.Path]::GetFileNameWithoutExtension($mainCsv) -replace 'M365_LicenseOptimization_',''

Write-Host "[INFO] Main CSV:    $([System.IO.Path]::GetFileName($mainCsv))" -ForegroundColor Cyan
Write-Host "[INFO] Exec CSV:    $([System.IO.Path]::GetFileName($execCsv))" -ForegroundColor Cyan

# Load in-memory data
$userRows    = @(Import-Csv $mainCsv)
$summaryRows = @(Import-Csv $execCsv)

# Delegate to module
$xlPath = Export-LicenseOptimizationXlsx `
    -UserRows    $userRows `
    -SummaryRows $summaryRows `
    -SkuInventoryCsvPath   $skuCsv `
    -GroupLicensingCsvPath $groupsCsv `
    -ServicePlanCsvPath    $plansCsv `
    -OutputFolder $OutputFolder `
    -Timestamp    $ts

if ($xlPath) {
    Write-Host "       Run postprocess/M365-SummaryXLS.ps1 -OutputFolder '$OutputFolder' to generate customer-facing copy." -ForegroundColor DarkGray
}
