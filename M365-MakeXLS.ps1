<#
.SYNOPSIS
    Generates M365_LicenseOptimization_*.xlsx from LOA CSV output files.

.DESCRIPTION
    Post-processor: reads the CSVs produced by M365-LOA-v08.ps1 and builds the
    multi-tab Excel workbook matching the golden image output format. Run this
    after M365-LOA-v08.ps1, then optionally run M365-SummaryXLS.ps1.

    Sheets produced (in order):
      1. Executive Summary  - KPI overview from ExecutiveSummary CSV
      2. User Report        - Full per-user data (primary sheet)
      3. Category tabs      - Filtered subsets by Recommendation Category
      4. Service Plans      - Per-user x SKU service plan breakdown
      5. SKU Inventory      - Tenant-level license inventory
      6. Group Licensing    - Group-based license assignments
      7. Cost by Department - Annual cost rollup per department
      8. Recommendations    - Summary pivot by category
      9. Intensity Analysis - Exchange x Teams intensity cross-tab

.PARAMETER OutputFolder
    Path containing the LOA output CSV files. The latest files by timestamp are used.
    Defaults to ./output.

.EXAMPLE
    pwsh -File M365-MakeXLS.ps1 -OutputFolder ./output
#>
[CmdletBinding()]
param(
    [string]$OutputFolder = (Join-Path $PSScriptRoot 'output')
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# ── Check ImportExcel ──────────────────────────────────────────────────────────
if (-not (Get-Module -ListAvailable ImportExcel)) {
    Write-Error "ImportExcel module not found. Install with: Install-Module ImportExcel -Scope CurrentUser"
    return
}
Import-Module ImportExcel -DisableNameChecking

# ── Locate latest CSVs ────────────────────────────────────────────────────────
function Get-LatestCsv ([string]$folder, [string]$pattern) {
    $files = @(Get-ChildItem -Path $folder -Filter $pattern -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending)
    if ($files.Count -eq 0) { return $null }
    return $files[0].FullName
}

$mainCsv    = Get-LatestCsv $OutputFolder 'M365_LicenseOptimization_*.csv'
$execCsv    = Get-LatestCsv $OutputFolder 'M365_ExecutiveSummary_*.csv'
$skuCsv     = Get-LatestCsv $OutputFolder 'M365_SkuInventory_*.csv'
$groupsCsv  = Get-LatestCsv $OutputFolder 'M365_LicenseGroups_*.csv'
$plansCsv   = Get-LatestCsv $OutputFolder 'M365_ServicePlanDetail_*.csv'

if (-not $mainCsv) {
    Write-Error "No M365_LicenseOptimization_*.csv found in $OutputFolder"
    return
}

# Derive timestamp from the main CSV filename
$ts = [System.IO.Path]::GetFileNameWithoutExtension($mainCsv) -replace 'M365_LicenseOptimization_', ''
$xlFile = Join-Path $OutputFolder "M365_LicenseOptimization_$ts.xlsx"

Write-Host "[INFO] Main CSV:    $([System.IO.Path]::GetFileName($mainCsv))" -ForegroundColor Cyan
Write-Host "[INFO] Output XLSX: $([System.IO.Path]::GetFileName($xlFile))" -ForegroundColor Cyan

# Remove existing XLSX if present
if (Test-Path $xlFile) { Remove-Item $xlFile -Force }

# ── Load data ─────────────────────────────────────────────────────────────────
Write-Host "[1/9] Loading CSV data..." -ForegroundColor Cyan
$allRows = @(Import-Csv $mainCsv)
Write-Host "  User Report: $($allRows.Count) rows"

# ── Helper: currency format on cost columns ────────────────────────────────────
function Set-CurrencyFormat ([OfficeOpenXml.ExcelWorksheet]$ws) {
    $lastCol = $ws.Dimension.End.Column
    for ($c = 1; $c -le $lastCol; $c++) {
        $hdr = $ws.Cells[1, $c].Text
        if ($hdr -match 'Cost \(EUR\)|Price \(EUR\)|Amount \(EUR\)') {
            $ws.Column($c).Style.Numberformat.Format = 'EUR #,##0.00'
        }
    }
}

# ── Sheet 1: Executive Summary ────────────────────────────────────────────────
Write-Host "[2/9] Building Executive Summary sheet..." -ForegroundColor Cyan
if ($execCsv) {
    $execRows = @(Import-Csv $execCsv)

    $pkg = [OfficeOpenXml.ExcelPackage]::new([System.IO.FileInfo]$xlFile)
    $execWs = $pkg.Workbook.Worksheets.Add("Executive Summary")

    # Title
    $execWs.Cells["A1"].Value = "M365 License Assessment - Executive Summary"
    $execWs.Cells["A1"].Style.Font.Size = 16
    $execWs.Cells["A1"].Style.Font.Bold = $true

    # Disclaimer
    $execWs.Cells["A2"].Value = "Pricing disclaimer: All cost figures are indicative estimates based on public Microsoft list prices (EUR). Actual costs may differ due to EA/CSP/volume pricing."
    $execWs.Cells["A2"].Style.Font.Color.SetColor([System.Drawing.Color]::Gray)
    $execWs.Cells["A2"].Style.Font.Italic = $true
    $execWs.Cells["A2"].Style.Font.Size = 9

    # Find KPI rows
    $tenantRow  = $execRows | Where-Object { $_.Tier -eq 'Overview' -and $_.Category -eq 'Tenant' } | Select-Object -First 1
    $spendRow   = $execRows | Where-Object { $_.Tier -eq 'Overview' -and $_.'Category' -match 'Total Annual' } | Select-Object -First 1
    $savingsRow = $execRows | Where-Object { $_.Tier -eq 'Overview' -and $_.'Category' -match 'Optimization Potential' } | Select-Object -First 1

    $tenantName  = if ($tenantRow) { $tenantRow.Users } else { "" }
    $totalSpend  = if ($spendRow)  { [decimal]($spendRow.'Annual Amount (EUR)' -replace ',','.') } else { 0 }
    $totalSavings = if ($savingsRow) { [decimal]($savingsRow.'Annual Amount (EUR)' -replace ',','.') } else { 0 }

    $execWs.Cells["A3"].Value = if ($tenantName) { "Tenant: $tenantName  |  Report date: $(Get-Date -Format 'yyyy-MM-dd')" } else { "Report date: $(Get-Date -Format 'yyyy-MM-dd')" }
    $execWs.Cells["A3"].Style.Font.Color.SetColor([System.Drawing.Color]::Gray)

    # KPI headline
    $execWs.Cells["A5"].Value = "Total Annual M365 Spend"
    $execWs.Cells["A5"].Style.Font.Bold = $true
    $execWs.Cells["B5"].Value = $totalSpend
    $execWs.Cells["B5"].Style.Numberformat.Format = 'EUR #,##0.00'
    $execWs.Cells["B5"].Style.Font.Size = 14

    $execWs.Cells["A6"].Value = "Estimated Optimization Potential"
    $execWs.Cells["A6"].Style.Font.Bold = $true
    $execWs.Cells["A6"].Style.Font.Size = 14
    $execWs.Cells["A6"].Style.Font.Color.SetColor([System.Drawing.Color]::DarkRed)
    $execWs.Cells["B6"].Value = $totalSavings
    $execWs.Cells["B6"].Style.Numberformat.Format = 'EUR #,##0.00'
    $execWs.Cells["B6"].Style.Font.Size = 14
    $execWs.Cells["B6"].Style.Font.Bold = $true
    $execWs.Cells["B6"].Style.Font.Color.SetColor([System.Drawing.Color]::DarkRed)

    # Data table (all rows from CSV)
    [int]$eRow = 8
    $execWs.Cells[$eRow, 1].Value = "Tier"
    $execWs.Cells[$eRow, 2].Value = "Category"
    $execWs.Cells[$eRow, 3].Value = "Users"
    $execWs.Cells[$eRow, 4].Value = "Annual Amount (EUR)"
    $execWs.Cells[$eRow, 5].Value = "Pct of Spend"
    for ($c = 1; $c -le 5; $c++) {
        $execWs.Cells[$eRow, $c].Style.Font.Bold = $true
        $execWs.Cells[$eRow, $c].Style.Fill.PatternType = [OfficeOpenXml.Style.ExcelFillStyle]::Solid
        $execWs.Cells[$eRow, $c].Style.Fill.BackgroundColor.SetColor([System.Drawing.Color]::FromArgb(68,114,196))
        $execWs.Cells[$eRow, $c].Style.Font.Color.SetColor([System.Drawing.Color]::White)
    }
    $eRow++

    $dataRows = $execRows | Where-Object { $_.Tier -notin @('Overview') -or ($_.Category -match 'Tier|Sub') }
    foreach ($r in $execRows) {
        $execWs.Cells[$eRow, 1].Value = $r.Tier
        $execWs.Cells[$eRow, 2].Value = $r.Category
        $execWs.Cells[$eRow, 3].Value = $r.Users
        $amtStr = $r.'Annual Amount (EUR)' -replace ',','.'
        if ($amtStr -match '^\d') {
            try { $execWs.Cells[$eRow, 4].Value = [decimal]$amtStr; $execWs.Cells[$eRow, 4].Style.Numberformat.Format = 'EUR #,##0.00' } catch {}
        }
        $execWs.Cells[$eRow, 5].Value = $r.'Pct of Spend'
        $eRow++
    }

    $execWs.Column(1).AutoFit()
    $execWs.Column(2).AutoFit()
    $execWs.Column(3).Width = 12
    $execWs.Column(4).Width = 22
    $execWs.Column(5).Width = 14
    $execWs.TabColor = [System.Drawing.Color]::FromArgb(68,114,196)

    $pkg.Save()
    $pkg.Dispose()
    Write-Host "  Executive Summary: $($execRows.Count) rows" -ForegroundColor Green
}

# ── Sheet 2: User Report ───────────────────────────────────────────────────────
Write-Host "[3/9] Building User Report sheet..." -ForegroundColor Cyan
$allRows | Export-Excel -Path $xlFile -WorksheetName "User Report" `
    -TableName "UserReport" -TableStyle Medium6 `
    -FreezeTopRow -AutoFilter -AutoSize -PassThru | ForEach-Object {
    $ws = $_.Workbook.Worksheets["User Report"]
    $ws.TabColor = [System.Drawing.Color]::FromArgb(68,114,196)

    [int]$headerRow = $ws.Dimension.Start.Row
    [int]$lastCol   = $ws.Dimension.End.Column
    [int]$lastRow   = $ws.Dimension.End.Row
    [int]$dataStart = $headerRow + 1

    $colMap = @{}
    for ($c = 1; $c -le $lastCol; $c++) {
        $n = $ws.Cells[$headerRow, $c].Text
        if ($n) { $colMap[$n] = $c }
    }

    if ($lastRow -ge $dataStart) {
        # Blue data bars on Annual License Cost
        if ($colMap.ContainsKey('Annual License Cost (EUR)')) {
            $ci = $colMap['Annual License Cost (EUR)']
            $addr = [OfficeOpenXml.ExcelAddress]::new($dataStart, $ci, $lastRow, $ci)
            [void]$ws.ConditionalFormatting.AddDatabar($addr, [System.Drawing.Color]::SteelBlue)
        }

        # Red fill on Dormant Account = TRUE
        if ($colMap.ContainsKey('Dormant Account')) {
            $ci   = $colMap['Dormant Account']
            $addr = [OfficeOpenXml.ExcelAddress]::new($dataStart, $ci, $lastRow, $ci)
            $cf   = $ws.ConditionalFormatting.AddEqual($addr)
            $cf.Formula = "TRUE"
            $cf.Style.Fill.BackgroundColor.Color = [System.Drawing.Color]::FromArgb(255,199,206)
        }

        # RAG on intensity columns
        foreach ($intCol in @('Exchange Intensity','Teams Intensity','OneDrive Intensity','SharePoint Intensity')) {
            if ($colMap.ContainsKey($intCol)) {
                $ci   = $colMap[$intCol]
                $addr = [OfficeOpenXml.ExcelAddress]::new($dataStart, $ci, $lastRow, $ci)
                $cfL  = $ws.ConditionalFormatting.AddEqual($addr)
                $cfL.Formula = '"Low"'
                $cfL.Style.Fill.BackgroundColor.Color = [System.Drawing.Color]::FromArgb(255,199,206)
                $cfM  = $ws.ConditionalFormatting.AddEqual($addr)
                $cfM.Formula = '"Medium"'
                $cfM.Style.Fill.BackgroundColor.Color = [System.Drawing.Color]::FromArgb(255,235,156)
                $cfH  = $ws.ConditionalFormatting.AddEqual($addr)
                $cfH.Formula = '"High"'
                $cfH.Style.Fill.BackgroundColor.Color = [System.Drawing.Color]::FromArgb(198,239,206)
            }
        }

        # Yellow highlight on non-No Findings category
        if ($colMap.ContainsKey('Recommendation Category')) {
            $ci    = $colMap['Recommendation Category']
            $addr  = [OfficeOpenXml.ExcelAddress]::new($dataStart, $ci, $lastRow, $ci)
            $cfNotOK = $ws.ConditionalFormatting.AddExpression($addr)
            $colLetter = [OfficeOpenXml.ExcelCellAddress]::new($dataStart, $ci).Address -replace '\d+',''
            $cfNotOK.Formula = "${colLetter}${dataStart}<>`"No Findings`""
            $cfNotOK.Style.Fill.BackgroundColor.Color = [System.Drawing.Color]::FromArgb(255,235,156)
        }
    }

    # Currency format
    foreach ($cName in @('Monthly License Cost (EUR)','Annual License Cost (EUR)',
                          'Estimated Annual Savings (EUR)','Estimated Compliance Cost (EUR)')) {
        if ($colMap.ContainsKey($cName)) {
            $ws.Column($colMap[$cName]).Style.Numberformat.Format = 'EUR #,##0.00'
        }
    }

    $_.Save()
    $_.Dispose()
}
Write-Host "  User Report: $($allRows.Count) rows" -ForegroundColor Green

# ── Sheets 3-N: Category tabs ─────────────────────────────────────────────────
Write-Host "[4/9] Building category tabs..." -ForegroundColor Cyan
$categoryTabs = @(
    @{ Name = "Admin Review";        Category = "Admin Review";        Color = [System.Drawing.Color]::FromArgb(180,198,231) }
    @{ Name = "Dormant";             Category = "Dormant";             Color = [System.Drawing.Color]::FromArgb(255,199,206) }
    @{ Name = "Disabled Account";    Category = "Disabled Account";    Color = [System.Drawing.Color]::FromArgb(255,199,206) }
    @{ Name = "Guest Account Review";Category = "Guest Account Review";Color = [System.Drawing.Color]::FromArgb(255,235,156) }
    @{ Name = "Shared Mailbox";      Category = "Shared Mailbox";      Color = [System.Drawing.Color]::FromArgb(198,239,206) }
    @{ Name = "Automation Account";  Category = "Automation Account";  Color = [System.Drawing.Color]::FromArgb(217,217,217) }
    @{ Name = "Never Signed In";     Category = "Never Signed In";     Color = [System.Drawing.Color]::FromArgb(255,199,206) }
)

foreach ($catTab in $categoryTabs) {
    $filtered = @($allRows | Where-Object { $_.'Recommendation Category' -eq $catTab.Category })
    if ($filtered.Count -eq 0) { continue }
    try {
        $tblName = $catTab.Name -replace '[^A-Za-z0-9]',''
        $filtered | Export-Excel -Path $xlFile -WorksheetName $catTab.Name `
            -TableName $tblName -TableStyle Medium6 `
            -FreezeTopRow -AutoFilter -AutoSize -PassThru | ForEach-Object {
            $ws = $_.Workbook.Worksheets[$catTab.Name]
            $ws.TabColor = $catTab.Color
            Set-CurrencyFormat $ws
            $_.Save()
            $_.Dispose()
        }
        Write-Host "  [$($catTab.Name)] $($filtered.Count) users" -ForegroundColor Green
    } catch {
        Write-Warning "Category tab '$($catTab.Name)': $($_.Exception.Message)"
    }
}

# ── Sheet: Service Plans ───────────────────────────────────────────────────────
Write-Host "[5/9] Building Service Plans sheet..." -ForegroundColor Cyan
if ($plansCsv) {
    $planRows = @(Import-Csv $plansCsv)
    if ($planRows.Count -gt 0) {
        # Aggregate by UPN + SKU (matching golden image consolidated format)
        $consolidated = @{}
        foreach ($row in $planRows) {
            $key = "$($row.UserPrincipalName)|$($row.SkuPartNumber)"
            if (-not $consolidated.ContainsKey($key)) {
                $consolidated[$key] = [PSCustomObject]@{
                    UserPrincipalName = $row.UserPrincipalName
                    DisplayName       = $row.DisplayName
                    Department        = $row.Department
                    SkuPartNumber     = $row.SkuPartNumber
                    TotalPlans        = 0
                    EnabledCount      = 0
                    DisabledCount     = 0
                    DisabledPlans     = [System.Collections.Generic.List[string]]::new()
                }
            }
            $consolidated[$key].TotalPlans++
            if ($row.ProvisioningStatus -eq 'Disabled') {
                $consolidated[$key].DisabledCount++
                [void]$consolidated[$key].DisabledPlans.Add($row.ServicePlanName)
            } else {
                $consolidated[$key].EnabledCount++
            }
        }
        $consolidatedRows = $consolidated.Values | Sort-Object UserPrincipalName, SkuPartNumber |
            Select-Object UserPrincipalName, DisplayName, Department, SkuPartNumber,
                TotalPlans, EnabledCount, DisabledCount,
                @{ N='DisabledPlans'; E={ $_.DisabledPlans -join '; ' } }

        $consolidatedRows | Export-Excel -Path $xlFile -WorksheetName "Service Plans" `
            -TableName "ServicePlans" -TableStyle Medium6 -FreezeTopRow -AutoFilter -AutoSize
        Write-Host "  Service Plans: $($consolidatedRows.Count) rows (aggregated from $($planRows.Count) plan rows)" -ForegroundColor Green
    }
}

# ── Sheet: SKU Inventory ───────────────────────────────────────────────────────
Write-Host "[6/9] Building SKU Inventory sheet..." -ForegroundColor Cyan
if ($skuCsv) {
    $skuRows = @(Import-Csv $skuCsv)
    if ($skuRows.Count -gt 0) {
        $skuRows | Export-Excel -Path $xlFile -WorksheetName "SKU Inventory" `
            -TableName "SkuInventory" -TableStyle Medium6 -FreezeTopRow -AutoFilter -AutoSize -PassThru | ForEach-Object {
            $ws = $_.Workbook.Worksheets["SKU Inventory"]
            $ws.TabColor = [System.Drawing.Color]::FromArgb(112,173,71)

            # Red highlight on Days Until Expiry < 30
            [int]$lastCol = $ws.Dimension.End.Column
            [int]$lastRow = $ws.Dimension.End.Row
            for ($c = 1; $c -le $lastCol; $c++) {
                if ($ws.Cells[1, $c].Text -eq 'Days Until Expiry') {
                    $addr = [OfficeOpenXml.ExcelAddress]::new(2, $c, $lastRow, $c)
                    $cf = $ws.ConditionalFormatting.AddExpression($addr)
                    $colLetter = [OfficeOpenXml.ExcelCellAddress]::new(2, $c).Address -replace '\d+',''
                    $cf.Formula = "AND(ISNUMBER(${colLetter}2),${colLetter}2<30)"
                    $cf.Style.Fill.BackgroundColor.Color = [System.Drawing.Color]::FromArgb(255,199,206)
                    break
                }
            }
            Set-CurrencyFormat $ws
            $_.Save()
            $_.Dispose()
        }
        Write-Host "  SKU Inventory: $($skuRows.Count) SKUs" -ForegroundColor Green
    }
}

# ── Sheet: Group Licensing ────────────────────────────────────────────────────
Write-Host "[7/9] Building Group Licensing sheet..." -ForegroundColor Cyan
if ($groupsCsv) {
    $groupRows = @(Import-Csv $groupsCsv)
    if ($groupRows.Count -gt 0) {
        $groupRows | Export-Excel -Path $xlFile -WorksheetName "Group Licensing" `
            -TableName "GroupLicensing" -TableStyle Medium6 -FreezeTopRow -AutoFilter -AutoSize
        Write-Host "  Group Licensing: $($groupRows.Count) groups" -ForegroundColor Green
    }
}

# ── Sheet: Cost by Department ─────────────────────────────────────────────────
Write-Host "[8/9] Building Cost by Department sheet..." -ForegroundColor Cyan
$deptCost = $allRows |
    Where-Object { $null -ne $_.'Annual License Cost (EUR)' -and $_.'Annual License Cost (EUR)' -ne '' } |
    Group-Object -Property 'Department' |
    ForEach-Object {
        $deptName = if ($_.Name) { $_.Name } else { '(No Department)' }
        $userCount = $_.Count
        $annualCost = ($_.Group | ForEach-Object {
            $v = $_.'Annual License Cost (EUR)' -replace ',','.'
            try { [decimal]$v } catch { 0 }
        } | Measure-Object -Sum).Sum
        [PSCustomObject]@{
            Department = $deptName
            Users      = $userCount
            'Annual License Cost (EUR)' = [math]::Round($annualCost, 2)
        }
    } | Sort-Object 'Annual License Cost (EUR)' -Descending

if ($deptCost.Count -gt 0) {
    $deptCost | Export-Excel -Path $xlFile -WorksheetName "Cost by Department" `
        -TableName "CostByDept" -TableStyle Medium6 -AutoSize -PassThru | ForEach-Object {
        $ws = $_.Workbook.Worksheets["Cost by Department"]
        $ws.TabColor = [System.Drawing.Color]::FromArgb(91,155,213)
        Set-CurrencyFormat $ws

        # Bar chart
        [int]$lastRow = $ws.Dimension.End.Row
        [int]$chartRows = [math]::Min($lastRow - 1, 20)
        if ($chartRows -gt 0) {
            [int]$chartEndRow = 1 + $chartRows
            $chart = $ws.Drawings.AddChart("DeptCostChart", [OfficeOpenXml.Drawing.Chart.eChartType]::BarClustered)
            $chart.Title.Text = "Annual License Cost by Department"
            $chart.SetPosition(1, 0, 4, 0)
            $chart.SetSize(700, 400)
            $series = $chart.Series.Add(
                [OfficeOpenXml.ExcelAddress]::new(2, 3, $chartEndRow, 3).Address,
                [OfficeOpenXml.ExcelAddress]::new(2, 1, $chartEndRow, 1).Address
            )
            $series.Header = "Annual Cost (EUR)"
        }
        $_.Save()
        $_.Dispose()
    }
    Write-Host "  Cost by Department: $($deptCost.Count) departments" -ForegroundColor Green
}

# ── Sheet: Recommendations (pivot) ────────────────────────────────────────────
Write-Host "[9/9] Building Recommendations pivot sheet..." -ForegroundColor Cyan
$recPivot = $allRows |
    Where-Object { $_.'Recommendation Category' -and $_.'Recommendation Category' -ne 'No Findings' } |
    Group-Object -Property 'Recommendation Category' |
    ForEach-Object {
        $annualCost = ($_.Group | ForEach-Object {
            $v = $_.'Estimated Annual Savings (EUR)' -replace ',','.'
            try { [decimal]$v } catch { 0 }
        } | Measure-Object -Sum).Sum
        [PSCustomObject]@{
            'Recommendation Category' = $_.Name
            'User Count'              = $_.Count
            'Annual Cost (EUR)'       = [math]::Round($annualCost, 2)
        }
    } | Sort-Object 'Annual Cost (EUR)' -Descending

if ($recPivot.Count -gt 0) {
    $recPivot | Export-Excel -Path $xlFile -WorksheetName "Recommendations" `
        -TableName "RecSummary" -TableStyle Medium6 -AutoSize -PassThru | ForEach-Object {
        $ws = $_.Workbook.Worksheets["Recommendations"]
        $ws.TabColor = [System.Drawing.Color]::FromArgb(237,125,49)
        Set-CurrencyFormat $ws

        # Pie chart
        [int]$lastRow = $ws.Dimension.End.Row
        if ($lastRow -gt 1) {
            $chart = $ws.Drawings.AddChart("RecPieChart", [OfficeOpenXml.Drawing.Chart.eChartType]::Pie3D)
            $chart.Title.Text = "Assessment Distribution (by Cost)"
            $chart.SetPosition(1, 0, 4, 0)
            $chart.SetSize(600, 400)
            $series = $chart.Series.Add(
                [OfficeOpenXml.ExcelAddress]::new(2, 3, $lastRow, 3).Address,
                [OfficeOpenXml.ExcelAddress]::new(2, 1, $lastRow, 1).Address
            )
            $chart.DataLabel.ShowPercent  = $true
            $chart.DataLabel.ShowCategory = $true
        }
        $_.Save()
        $_.Dispose()
    }
    Write-Host "  Recommendations: $($recPivot.Count) categories" -ForegroundColor Green
}

# ── Sheet: Intensity Analysis (cross-tab) ─────────────────────────────────────
$intensityData = $allRows |
    Where-Object { $_.'Exchange Intensity' -and $_.'Teams Intensity' } |
    Group-Object @{ Expression = { "$($_.'Exchange Intensity'),$($_.'Teams Intensity')" } } |
    ForEach-Object {
        $parts = $_.Name -split ','
        [PSCustomObject]@{
            'Exchange Intensity' = $parts[0]
            'Teams Intensity'    = $parts[1]
            'User Count'         = $_.Count
        }
    } | Sort-Object 'Exchange Intensity','Teams Intensity'

if ($intensityData.Count -gt 0) {
    $intensityData | Export-Excel -Path $xlFile -WorksheetName "Intensity Analysis" `
        -TableName "IntensityMatrix" -TableStyle Medium6 -AutoSize
    Write-Host "  Intensity Analysis: $($intensityData.Count) combinations" -ForegroundColor Green
}

# ── Move Executive Summary to first position ──────────────────────────────────
if ($execCsv) {
    $pkg2 = Open-ExcelPackage -Path $xlFile
    if ($pkg2.Workbook.Worksheets["Executive Summary"]) {
        $pkg2.Workbook.Worksheets.MoveToStart("Executive Summary")
    }
    $pkg2.Save()
    $pkg2.Dispose()
}

Write-Host "`n[DONE] XLSX written: $([System.IO.Path]::GetFileName($xlFile))" -ForegroundColor Green
Write-Host "       Run M365-SummaryXLS.ps1 -OutputFolder '$OutputFolder' to generate customer-facing copy." -ForegroundColor DarkGray
