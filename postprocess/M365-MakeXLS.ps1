#Requires -PSEdition Core
<#
.SYNOPSIS
    Standalone wrapper: generates M365_LicenseOptimization_*.xlsx from existing LOA CSV outputs.

.DESCRIPTION
    Takes the newest M365_LicenseOptimization_<stamp>.csv in OutputFolder, reads the other CSVs of that SAME run only (the same
    stamp in the name), and calls Export-LicenseOptimizationXlsx (modules/ExcelWriter.psm1) to produce the XLSX. The executive
    summary of that run is required; a sheet whose CSV that run did not write is left out.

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

# PowerShell 7.7 or later only (README, Requirements). On .NET 11 a double converts to a decimal exactly, so a money figure
# that passes through a double reads differently below 7.7, and the suite runs on 7.7 alone. First, before anything runs.
if ($PSVersionTable.PSVersion -lt [version]'7.7') {
    throw "M365-MakeXLS.ps1 needs PowerShell 7.7 or later, and this is PowerShell $($PSVersionTable.PSVersion). Install PowerShell 7.7 from Microsoft (https://learn.microsoft.com/powershell/scripting/install/installing-powershell-on-windows) and start the script with pwsh, not powershell.exe."
}

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# This script lives in postprocess/; the repository resources it uses (modules, data, assets) are under the repository root.
$repoRoot = Split-Path -Parent $PSScriptRoot
# Helpers carries the run-identity readers (Resolve-LoaRunCompanion).
Import-Module "$repoRoot\modules\Helpers.psm1" -DisableNameChecking
Import-Module "$repoRoot\modules\ExcelWriter.psm1" -Force -DisableNameChecking

# -- Locate the run: the newest report CSV, then that run's own files -------------
# Only a canonical name carries a run identity, so a renamed or "_DEMO" copy is not taken as the report.
$reports = @(Get-ChildItem -LiteralPath $OutputFolder -Filter 'M365_LicenseOptimization_*.csv' -ErrorAction SilentlyContinue |
    Where-Object { Get-LoaRunStamp -Path $_.FullName } |
    Sort-Object LastWriteTime -Descending)
if ($reports.Count -eq 0) {
    Write-Error "No M365_LicenseOptimization_*.csv found in $OutputFolder"
    return
}
$mainCsv = $reports[0].FullName
$ts = Get-LoaRunStamp -Path $mainCsv

# Every other CSV is the same run's, never the newest of its kind: a run without group licensing has no groups CSV, and
# another run's would put its groups into this workbook.
$execCsv   = Resolve-LoaRunCompanion -AnchorPath $mainCsv -Prefix 'M365_ExecutiveSummary' -Extension 'csv'
$skuCsv    = Resolve-LoaRunCompanion -AnchorPath $mainCsv -Prefix 'M365_SkuInventory' -Extension 'csv'
$groupsCsv = Resolve-LoaRunCompanion -AnchorPath $mainCsv -Prefix 'M365_LicenseGroups' -Extension 'csv'
$plansCsv  = Resolve-LoaRunCompanion -AnchorPath $mainCsv -Prefix 'M365_ServicePlanDetail' -Extension 'csv'

if (-not $execCsv) {
    Write-Error "Executive summary of this run not found: M365_ExecutiveSummary_$ts.csv beside $([System.IO.Path]::GetFileName($mainCsv))"
    return
}

Write-Host "[INFO] Main CSV:    $([System.IO.Path]::GetFileName($mainCsv))" -ForegroundColor Cyan
Write-Host "[INFO] Exec CSV:    $([System.IO.Path]::GetFileName($execCsv))" -ForegroundColor Cyan

# Load in-memory data
$userRows    = @(Import-Csv -LiteralPath $mainCsv)
$summaryRows = @(Import-Csv -LiteralPath $execCsv)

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
    Write-Host "       Run postprocess/M365-SummaryXLS.ps1 -OutputFolder '$OutputFolder' -SourceXlsx '$xlPath' to generate customer-facing copy." -ForegroundColor DarkGray
}
