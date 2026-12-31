# modules/ExcelWriter.psm1
# Builds the M365_LicenseOptimization_*.xlsx workbook from LOA pipeline data.
#
# Exports: Export-LicenseOptimizationXlsx
#
# Called by Invoke-M365LOA.ps1 (Stage 6) with in-memory UserRows and SummaryRows.
# Also callable standalone via M365-MakeXLS.ps1 which reads CSVs and calls here.

Set-StrictMode -Version Latest

# -- Dependency guard (cubic PR #95 P1): the DR-008 sanitizer ConvertTo-XlsxSafeRows
# lives in Helpers.psm1. The orchestrator imports Helpers into the session before this
# module, but the standalone M365-MakeXLS.ps1 path imports ExcelWriter ALONE -- without
# this guard every sanitized Export-Excel call site would throw CommandNotFound there.
# Deliberately NOT -Force: a forced re-import mid-pipeline would reset Helpers'
# script-scope logging state (log path, VerboseLog).
if (-not (Get-Command ConvertTo-XlsxSafeRows -ErrorAction SilentlyContinue) -or
    -not (Get-Command ConvertTo-StableDecimal -ErrorAction SilentlyContinue)) {
    if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
        Import-LoaMemoryModule 'modules/Helpers.psm1'
    } else {
        Import-Module "$PSScriptRoot\Helpers.psm1" -DisableNameChecking
    }
}

# PR A item 23: same conditional-import guard idiom as the Helpers guard above (module
# scope, NOT -Global [would leak into the caller's session]) -- brings in
# Get-LoaTagDisplay's RouteMap, used by the Assessments pivot below to blank money for
# non-savings-route categories.
# Guard keys on Get-LoaPrimaryTag, not Get-LoaTagDisplay: an older TagDisplay already
# loaded in the caller's session would satisfy a Get-LoaTagDisplay probe while lacking
# the primary-tag helper the pivot below calls (CommandNotFound at Stage 6).
#
# -Force, and DELIBERATELY unlike the Helpers guard above (live LOA run 20260726_185131):
# the probe alone was necessary but not sufficient, because `Import-Module <path>` without
# -Force is a NO-OP against an already-loaded module of the same name -- so on a session
# holding an older TagDisplay the guard detected the miss and then silently failed to fix
# it, and Stage 6 aborted at the pivot's Get-LoaPrimaryTag call. That state is reached by
# ordinary use: M365-Heatmap.ps1 imports TagDisplay IN-PROCESS after Stage 6 and
# leaves it loaded, so a long-lived session carries it into the next run.
# -Force is safe HERE and not above because (a) this branch only runs once the function is
# already proven absent, so it either loads a module nothing has yet or replaces one proven
# stale, (b) TagDisplay.psm1 holds no script-scope state to reset (contrast Helpers'
# log path / VerboseLog, the reason that guard stays non-forced), and (c) -Force is already
# the established idiom for this module in M365-Heatmap.ps1 and M365-RemediationPlan.ps1.
# The probe keys on the CAPABILITY the pivot calls (-Category, display rows PR 2), not on the function's name alone: a
# long-lived session still holding a TagDisplay from before 2026-11-09 has Get-LoaPrimaryTag WITHOUT -Category, which a
# name probe keeps, and the pivot's call would then fail to bind and abort Stage 6 (the class cubic raised for
# SummaryEngine on PR #402; SummaryEngine's guard reads the same way).
$_loaPrimaryTagCmd = Get-Command Get-LoaPrimaryTag -ErrorAction SilentlyContinue
if (-not $_loaPrimaryTagCmd -or -not $_loaPrimaryTagCmd.Parameters.ContainsKey('Category')) {
    if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
        Import-LoaMemoryModule 'modules/TagDisplay.psm1'
    } else {
        Import-Module "$PSScriptRoot\TagDisplay.psm1" -Force -DisableNameChecking
    }
}

# ── Private helper: locale-robust decimal parse ─────────────────────────────────
# KEEP IN SYNC with the identical copy in M365-SummaryXLS.ps1 (that standalone
# post-processor cannot import this module, so the function is duplicated).
# CSV/cell amounts may arrive as a native number, or as a string in European
# ("1135,68" / "1.234,56") or US ("1,234.56") format depending on the writer's
# culture. The previous `-replace ',','.'` band-aid silently produced 0 (or a
# wrong value) on thousands separators and threw on EPPlus error cells (#REF!).
# This detects the decimal separator (the LAST of ',' or '.') and never throws.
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

# ── Private helper: currency number format on cost columns ──────────────────────
# Export-Excel parses strings with CurrentCulture. Convert monetary fields on
# the export copy only. Missing prices stay blank and genuine zero stays numeric.
function ConvertTo-LoaExcelMoney {
    param($Row)
    foreach ($field in $Row.PSObject.Properties) {
        if ($field.Name -notlike '* (EUR)' -or $field.Value -isnot [string]) { continue }
        $raw = $field.Value.Trim()
        if (!$raw -or $raw -in 'N/A','—','--','Unknown') { $field.Value = $null; continue }
        if ($raw -notmatch '^-?€?\s*(?:\d+(?:[.,]\d+)?|\d{1,3}(?:\.\d{3})+,\d+|\d{1,3}(?:,\d{3})+\.\d+|\d{1,3}(?:\s\d{3})+(?:[.,]\d+)?)$') {
            throw "Invalid amount in $($field.Name)."
        }
        # The CSV writer does not group integers. A lone separator is decimal,
        # including sub-cent unit prices. Grouped imports have both separators.
        $number = $raw -replace '[€\s]',''
        if ($number.LastIndexOf(',') -gt $number.LastIndexOf('.')) {
            $number = $number.Replace('.','').Replace(',','.')
        } else { $number = $number.Replace(',','') }
        $field.Value = [decimal]::Parse($number,[cultureinfo]::InvariantCulture)
    }
}

function Set-XlsCurrencyFormat {
    param([OfficeOpenXml.ExcelWorksheet]$Worksheet)
    $lastCol = $Worksheet.Dimension.End.Column
    for ($c = 1; $c -le $lastCol; $c++) {
        $hdr = $Worksheet.Cells[1, $c].Text
        if ($hdr -match 'Cost \(EUR\)|Price \(EUR\)|Amount \(EUR\)|Savings \(EUR\)') {
            $Worksheet.Column($c).Style.Numberformat.Format = [char]0x20AC + '#,##0.00'
        }
    }
}

# Apply this after every AutoSize operation, including the category sheets.
# Preserve the complete cell values for the formula bar and downstream readers.
function Set-LoaDetailedWorkbookLayout {
    param($Workbook)
    foreach ($sheet in $Workbook.Worksheets) {
        if (!$sheet.Dimension) { continue }
        $last=$sheet.Dimension.End.Row
        $accountSheet=$false
        for ($c=1; $c -le $sheet.Dimension.End.Column; $c++) {
            if ($sheet.Column($c).Width -gt 48) { $sheet.Column($c).Width=48 }
            if ($last -ge 2 -and $sheet.Cells[1,$c].Text -in 'Assessment Summary','Assessment Details','Assessment','Recommendation') {
                $accountSheet=$true
                $sheet.Cells[2,$c,$last,$c].Style.WrapText=$false
            }
        }
        if ($accountSheet) {
            for ($r=2; $r -le $last; $r++) { $sheet.Row($r).Height=18 }
        }
    }
}

# A single projection feeds User Report and the category tabs. Keep the unmodified
# assessment on the source row for the CSV and every downstream machine reader.
function ConvertTo-LoaAssessmentRow {
    param($Row)
    $summary = [string]$Row.PSObject.Properties['Assessment Summary']?.Value
    $details = [string]$Row.PSObject.Properties['Assessment Details']?.Value
    $tags = [string]$Row.PSObject.Properties['All Tags']?.Value
    if ($summary.Contains(' | ')) { $summary = '' }
    $parts = $details.Split(' | ', [StringSplitOptions]::None)
    $noFinding = -not $tags.Trim() -and $Row.'Assessment Category' -in 'No Findings','Unlicensed'
    if ($noFinding -and $summary.Trim() -and -not $details.Trim()) {
        $details = ''
    } elseif (-not $tags.Trim() -or $parts.Count -ne $tags.Split(';').Count -or @($parts -match '^\s*$').Count) {
        $summary = ''
        $details = [string]$Row.Assessment
    } else {
        $details = $parts -join "`n`n"
    }
    $result = [ordered]@{}
    foreach ($p in $Row.PSObject.Properties) {
        if ($p.Name -eq 'Assessment') {
            $result['Assessment Summary'] = $summary
            $result['Assessment Details'] = $details
        } elseif ($p.Name -eq 'Assessment Confidence') {
            $result['Primary finding confidence'] = $p.Value
        } elseif ($p.Name -notin 'Savings Breakdown','Assessment Summary','Assessment Details','License Friendly Names') {
            $result[$p.Name] = $p.Value
        }
    }
    [pscustomobject]$result
}

# ── Public function ─────────────────────────────────────────────────────────────
function Export-LicenseOptimizationXlsx {
<#
.SYNOPSIS
    Generates M365_LicenseOptimization_<Timestamp>.xlsx from LOA pipeline data.

.DESCRIPTION
    Builds a multi-tab Excel workbook matching the golden image output format.
    Called by the orchestrator with in-memory data; also callable post-hoc from
    M365-MakeXLS.ps1 when reading from existing CSVs.

    Sheets produced:
      1. Executive Summary  - KPI overview from SummaryRows
      2. User Report        - Full per-user data (primary sheet)
      3. Category tabs      - Filtered subsets by Assessment Category
      4. Service Plans      - Per-user x SKU service plan breakdown
      5. SKU Inventory      - Tenant-level license inventory
      6. Group Licensing    - Group-based license assignments
      7. Cost by Department - Annual cost rollup per department
      8. Assessments        - Summary pivot by category
      9. Intensity Analysis - Exchange x Teams intensity cross-tab

.PARAMETER UserRows
    Array of per-user PSCustomObjects (output of Build-UserRow / Import-Csv of main CSV).

.PARAMETER SummaryRows
    Array of executive summary PSCustomObjects (output of Build-ExecutiveSummary).

.PARAMETER SkuInventoryCsvPath
    Path to M365_SkuInventory_*.csv. Optional; SKU Inventory sheet skipped if absent.

.PARAMETER GroupLicensingCsvPath
    Path to M365_LicenseGroups_*.csv. Optional; Group Licensing sheet skipped if absent.

.PARAMETER ServicePlanCsvPath
    Path to M365_ServicePlanDetail_*.csv. Optional; Service Plans sheet skipped if absent.

.PARAMETER OutputFolder
    Directory to write the XLSX into.

.PARAMETER Timestamp
    Timestamp string (yyyyMMdd_HHmmss) used in the output filename.

.OUTPUTS
    [string] Full path to the generated XLSX, or $null on failure.
#>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [object[]]$UserRows,
        [Parameter(Mandatory)] [object[]]$SummaryRows,
        [string]$SkuInventoryCsvPath   = $null,
        [string]$GroupLicensingCsvPath = $null,
        [string]$ServicePlanCsvPath    = $null,
        [Parameter(Mandatory)] [string]$OutputFolder,
        [Parameter(Mandatory)] [string]$Timestamp
    )

    # -- Require ImportExcel --
    if (-not (Get-Module -ListAvailable ImportExcel)) {
        Write-Warning "ImportExcel module not found - XLSX not generated. Install with: Install-Module ImportExcel -Scope CurrentUser"
        return $null
    }
    Import-Module ImportExcel -DisableNameChecking -Force

    # PR A item 23: bound once at function top, consumed by the Assessments pivot ([9/9]
    # below) to decide whether a category's primary tag books real money of its own.
    $_routeMap = (Get-LoaTagDisplay).RouteMap

    # FIX 1 (whole-branch review): column 98 'Savings Breakdown' (OutputWriter.psm1) carries
    # RAW per-assessment TAG=amount figures -- pre-cap (OutputWriter.psm1:142) and pre-Tier-1
    # supersede (a Tier-1 full removal REPLACES, never adds to, a co-fired Tier-2 delta) -- so
    # it does not reconcile with 'Estimated Annual Savings (EUR)' displayed right next to it
    # in this customer-facing workbook (e.g. DORMANT=104.40;INACTIVE_ADDON=27.72 sums to
    # 132.12 next to a displayed 104.40). It stays in the per-user CSV, where
    # RemediationEngine.psm1 is its intended consumer, but is excluded from every
    # Export-Excel row-object site below that exports $UserRows wholesale (the "User Report"
    # sheet and the category tabs) -- Select-Object -ExcludeProperty on an absent property is
    # a documented no-op, not a throw, and preserves every other column's order.
    $reviewed = $UserRows[0].PSObject.Properties['Assessment Summary'] -and $UserRows[0].PSObject.Properties['Assessment Details']
    if ($reviewed) {
        $xlsxUserRows = @(foreach ($row in $UserRows) { ConvertTo-LoaAssessmentRow $row })
    } else {
        $xlsxUserRows = @($UserRows | Select-Object -ExcludeProperty 'Savings Breakdown','Assessment Summary','Assessment Details','License Friendly Names')
    }
    # Project names only on workbook copies. The CSV and the original rows must
    # retain part numbers for entitlement checks, delta matching and pricing.
    for ($i = 0; $i -lt $xlsxUserRows.Count; $i++) {
        $copy = $xlsxUserRows[$i]
        ConvertTo-LoaExcelMoney $copy
        $source = $UserRows[$i]
        $names = $source.PSObject.Properties['License Friendly Names']?.Value
        if ($copy.PSObject.Properties['Assigned Licenses']) {
            $copy.'Assigned Licenses' = Format-LoaLicenseList $source.'Assigned Licenses' $names
        } elseif ($names) {
            $copy | Add-Member NoteProperty 'Assigned Licenses' $names
        }
        if ($copy.PSObject.Properties['License Errors'] -and $copy.'License Errors') {
            foreach ($field in 'Assessment','Assessment Summary','Assessment Details') {
                if ($copy.PSObject.Properties[$field]?.Value) {
                    $copy.$field = Format-LoaLicenseErrorEvidence $copy.$field $copy.'License Errors'
                }
            }
            $copy.'License Errors' = Format-LoaLicenseList $copy.'License Errors' -Errors
        }
    }

    # Excel cannot open a sheet with more than 32,767 characters in a cell.
    # Only oversized rows need continuations. Keep the same columns across
    # every row for Export-Excel, including filtered category sheets.
    if ($reviewed) {
        $part=2
        $field='Assessment Details'
        while (@($xlsxUserRows | Where-Object { $_.$field.Length -gt 32767 }).Count) {
            $next="Assessment Details (part $part)"
            foreach ($copy in $xlsxUserRows) {
                $text=[string]$copy.$field
                $rest=''
                if ($text.Length -gt 32767) {
                    $cut=$text.LastIndexOf([char]' ',30000,2000)+1
                    if (!$cut) {
                        $cut=30000
                        if ([char]::IsHighSurrogate($text[$cut-1]) -or $text[$cut-1] -eq [char]13) { $cut-- }
                    }
                    $copy.$field=$text.Substring(0,$cut)
                    # Keep a continuation beginning with '=' or digits literal.
                    $rest='Continued: '+$text.Substring($cut)
                }
                $copy|Add-Member NoteProperty $next $rest
            }
            $field=$next
            $part++
        }
    }

    $xlFile = Join-Path $OutputFolder "M365_LicenseOptimization_$Timestamp.xlsx"
    if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
        Write-Verbose -Message "[INFO] Output XLSX: $([System.IO.Path]::GetFileName($xlFile))"
    } else {
        Write-Host "[INFO] Output XLSX: $([System.IO.Path]::GetFileName($xlFile))" -ForegroundColor Cyan
    }

    if (Test-Path $xlFile) { Remove-Item $xlFile -Force }

    # ── [1/9] User Report count ────────────────────────────────────────────────
    if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
        Write-Verbose -Message "[1/9] User Report: $($UserRows.Count) rows"
    } else {
        Write-Host "[1/9] User Report: $($UserRows.Count) rows" -ForegroundColor Cyan
    }

    # ── [2/9] User Report sheet ────────────────────────────────────────────────
    if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
        Write-Verbose -Message "[3/9] Building User Report sheet..."
    } else {
        Write-Host "[3/9] Building User Report sheet..." -ForegroundColor Cyan
    }
    # ConvertTo-XlsxSafeRows (DR-008): neutralizes a leading-'=' string property before
    # Export-Excel's row-object path can store it as a live formula (Helpers.psm1).
    # $xlsxUserRows (FIX 1 above), not raw $UserRows -- excludes 'Savings Breakdown'.
    (ConvertTo-XlsxSafeRows -Rows $xlsxUserRows) | Export-Excel -Path $xlFile -WorksheetName "User Report" `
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
                $ci   = $colMap['Annual License Cost (EUR)']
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

            # Yellow highlight on non-"No Findings" category
            if ($colMap.ContainsKey('Assessment Category')) {
                $ci       = $colMap['Assessment Category']
                $addr     = [OfficeOpenXml.ExcelAddress]::new($dataStart, $ci, $lastRow, $ci)
                $cfNotOK  = $ws.ConditionalFormatting.AddExpression($addr)
                $colLetter = [OfficeOpenXml.ExcelCellAddress]::new($dataStart, $ci).Address -replace '\d+',''
                $cfNotOK.Formula = "${colLetter}${dataStart}<>`"No Findings`""
                $cfNotOK.Style.Fill.BackgroundColor.Color = [System.Drawing.Color]::FromArgb(255,235,156)
            }
        }

        # Currency format
        foreach ($cName in @('Monthly License Cost (EUR)','Annual License Cost (EUR)','Unassessed Licence Cost (EUR)','Unassessed Licence Claimed (EUR)',
                              'Estimated Annual Savings (EUR)','Estimated Compliance Cost (EUR)')) {
            if ($colMap.ContainsKey($cName)) {
                $ws.Column($colMap[$cName]).Style.Numberformat.Format = [char]0x20AC + '#,##0.00'
            }
        }

        $_.Save()
        $_.Dispose()
    }
    if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
        Write-Verbose -Message "  User Report: $($UserRows.Count) rows"
    } else {
        Write-Host "  User Report: $($UserRows.Count) rows" -ForegroundColor Green
    }

    # ── [4/9] Category tabs ────────────────────────────────────────────────────
    if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
        Write-Verbose -Message "[4/9] Building category tabs..."
    } else {
        Write-Host "[4/9] Building category tabs..." -ForegroundColor Cyan
    }
    $categoryTabs = @(
        @{ Name = "Admin Review";         Category = "Admin Review";         Color = [System.Drawing.Color]::FromArgb(180,198,231) }
        @{ Name = "Dormant";              Category = "Dormant";              Color = [System.Drawing.Color]::FromArgb(255,199,206) }
        @{ Name = "Stale Sign-In";        Category = "Stale Sign-In";       Color = [System.Drawing.Color]::FromArgb(255,230,220) }
        @{ Name = "Disabled Account";     Category = "Disabled Account";     Color = [System.Drawing.Color]::FromArgb(255,199,206) }
        @{ Name = "Guest Account Review"; Category = "Guest Account Review"; Color = [System.Drawing.Color]::FromArgb(255,235,156) }
        @{ Name = "Shared Mailbox";       Category = "Shared Mailbox";       CategoryMatch = '^Shared Mailbox'; Color = [System.Drawing.Color]::FromArgb(198,239,206) }
        @{ Name = "Automation Account";   Category = "Automation Account";   Color = [System.Drawing.Color]::FromArgb(217,217,217) }
        @{ Name = "Never Signed In";      Category = "Never Signed In";      Color = [System.Drawing.Color]::FromArgb(255,199,206) }
        @{ Name = "Compliance Gap";       Category = "Compliance Gap";       Color = [System.Drawing.Color]::FromArgb(255,220,200) }
        @{ Name = "Unlicensed CA Scope";  Category = "Unlicensed CA Scope";  Color = [System.Drawing.Color]::FromArgb(255,220,200) }
    )

    foreach ($catTab in $categoryTabs) {
        # $xlsxUserRows (FIX 1 above), not raw $UserRows -- these category tabs also export
        # the full row shape, so they need the same 'Savings Breakdown' exclusion.
        $filtered = @($xlsxUserRows | Where-Object {
            $cat = $_.'Assessment Category'
            if ($catTab.ContainsKey('CategoryMatch')) { $cat -match $catTab.CategoryMatch }
            else { $cat -eq $catTab.Category }
        })
        if ($filtered.Count -eq 0) { continue }
        try {
            $tblName = $catTab.Name -replace '[^A-Za-z0-9]',''
            # ConvertTo-XlsxSafeRows (DR-008): independent Export-Excel call site, sanitized
            # separately from the User Report sheet above (see its own comment).
            (ConvertTo-XlsxSafeRows -Rows $filtered) | Export-Excel -Path $xlFile -WorksheetName $catTab.Name `
                -TableName $tblName -TableStyle Medium6 `
                -FreezeTopRow -AutoFilter -AutoSize -PassThru | ForEach-Object {
                $ws = $_.Workbook.Worksheets[$catTab.Name]
                $ws.TabColor = $catTab.Color
                Set-XlsCurrencyFormat $ws
                $_.Save()
                $_.Dispose()
            }
            if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
                Write-Verbose -Message "  [$($catTab.Name)] $($filtered.Count) users"
            } else {
                Write-Host "  [$($catTab.Name)] $($filtered.Count) users" -ForegroundColor Green
            }
        } catch {
            Write-Warning "Category tab '$($catTab.Name)': $($_.Exception.Message)"
        }
    }

    # ── [5/9] Service Plans sheet ──────────────────────────────────────────────
    if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
        Write-Verbose -Message "[5/9] Building Service Plans sheet..."
    } else {
        Write-Host "[5/9] Building Service Plans sheet..." -ForegroundColor Cyan
    }
    if ($ServicePlanCsvPath -and (Test-Path $ServicePlanCsvPath)) {
        $planRows = @(Import-Csv $ServicePlanCsvPath)
        if ($planRows.Count -gt 0) {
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
                Select-Object UserPrincipalName, DisplayName, Department,
                    @{ N='SkuFriendlyName'; E={ Format-LoaLicenseList $_.SkuPartNumber } },
                    TotalPlans, EnabledCount, DisabledCount,
                    @{ N='DisabledPlans'; E={ $_.DisabledPlans -join '; ' } }

            # ConvertTo-XlsxSafeRows (DR-008)
            (ConvertTo-XlsxSafeRows -Rows $consolidatedRows) | Export-Excel -Path $xlFile -WorksheetName "Service Plans" `
                -TableName "ServicePlans" -TableStyle Medium6 -FreezeTopRow -AutoFilter -AutoSize
            if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
                Write-Verbose -Message "  Service Plans: $($consolidatedRows.Count) rows (aggregated from $($planRows.Count) plan rows)"
            } else {
                Write-Host "  Service Plans: $($consolidatedRows.Count) rows (aggregated from $($planRows.Count) plan rows)" -ForegroundColor Green
            }
        }
    } else {
        if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
            Write-Verbose -Message "  Service Plans: skipped (no CSV)"
        } else {
            Write-Host "  Service Plans: skipped (no CSV)" -ForegroundColor DarkGray
        }
    }

    # ── [6/9] SKU Inventory sheet ──────────────────────────────────────────────
    if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
        Write-Verbose -Message "[6/9] Building SKU Inventory sheet..."
    } else {
        Write-Host "[6/9] Building SKU Inventory sheet..." -ForegroundColor Cyan
    }
    if ($SkuInventoryCsvPath -and (Test-Path $SkuInventoryCsvPath)) {
        $skuRows = @(Import-Csv $SkuInventoryCsvPath)
        if ($skuRows.Count -gt 0) {
            foreach ($skuRow in $skuRows) { ConvertTo-LoaExcelMoney $skuRow }
            if ($skuRows[0].PSObject.Properties['SkuPartNumber']) {
                $skuRows = @($skuRows | Select-Object @{ N='Friendly Name'; E={
                    Format-LoaLicenseList $_.SkuPartNumber $_.PSObject.Properties['Friendly Name']?.Value
                } }, * -ExcludeProperty 'SkuPartNumber','Friendly Name')
            }
            # ConvertTo-XlsxSafeRows (DR-008)
            (ConvertTo-XlsxSafeRows -Rows $skuRows) | Export-Excel -Path $xlFile -WorksheetName "SKU Inventory" `
                -TableName "SkuInventory" -TableStyle Medium6 -FreezeTopRow -AutoFilter -AutoSize -PassThru | ForEach-Object {
                $ws = $_.Workbook.Worksheets["SKU Inventory"]
                $ws.TabColor = [System.Drawing.Color]::FromArgb(112,173,71)

                [int]$lastCol = $ws.Dimension.End.Column
                [int]$lastRow = $ws.Dimension.End.Row
                for ($c = 1; $c -le $lastCol; $c++) {
                    if ($ws.Cells[1, $c].Text -eq 'Days Until Expiry') {
                        $addr = [OfficeOpenXml.ExcelAddress]::new(2, $c, $lastRow, $c)
                        $cf   = $ws.ConditionalFormatting.AddExpression($addr)
                        $colLetter = [OfficeOpenXml.ExcelCellAddress]::new(2, $c).Address -replace '\d+',''
                        $cf.Formula = "AND(ISNUMBER(${colLetter}2),${colLetter}2<30)"
                        $cf.Style.Fill.BackgroundColor.Color = [System.Drawing.Color]::FromArgb(255,199,206)
                        break
                    }
                }
                Set-XlsCurrencyFormat $ws
                $_.Save()
                $_.Dispose()
            }
            if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
                Write-Verbose -Message "  SKU Inventory: $($skuRows.Count) SKUs"
            } else {
                Write-Host "  SKU Inventory: $($skuRows.Count) SKUs" -ForegroundColor Green
            }
        }
    } else {
        if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
            Write-Verbose -Message "  SKU Inventory: skipped (no CSV)"
        } else {
            Write-Host "  SKU Inventory: skipped (no CSV)" -ForegroundColor DarkGray
        }
    }

    # ── [7/9] Group Licensing sheet ────────────────────────────────────────────
    if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
        Write-Verbose -Message "[7/9] Building Group Licensing sheet..."
    } else {
        Write-Host "[7/9] Building Group Licensing sheet..." -ForegroundColor Cyan
    }
    if ($GroupLicensingCsvPath -and (Test-Path $GroupLicensingCsvPath)) {
        $groupRows = @(Import-Csv $GroupLicensingCsvPath)
        if ($groupRows.Count -gt 0) {
            foreach ($group in $groupRows) {
                if ($group.PSObject.Properties['Member Count'] -and $group.'Member Count' -eq '-1') {
                    $group.'Member Count' = 'Unknown'
                }
                if ($group.PSObject.Properties['Assigned Licenses']) {
                    $group.'Assigned Licenses' = Format-LoaLicenseList $group.'Assigned Licenses'
                }
            }
            # ConvertTo-XlsxSafeRows (DR-008)
            (ConvertTo-XlsxSafeRows -Rows $groupRows) | Export-Excel -Path $xlFile -WorksheetName "Group Licensing" `
                -TableName "GroupLicensing" -TableStyle Medium6 -FreezeTopRow -AutoFilter -AutoSize
            if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
                Write-Verbose -Message "  Group Licensing: $($groupRows.Count) groups"
            } else {
                Write-Host "  Group Licensing: $($groupRows.Count) groups" -ForegroundColor Green
            }
        }
    } else {
        if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
            Write-Verbose -Message "  Group Licensing: skipped (no CSV)"
        } else {
            Write-Host "  Group Licensing: skipped (no CSV)" -ForegroundColor DarkGray
        }
    }

    # ── [8/9] Cost by Department sheet ────────────────────────────────────────
    if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
        Write-Verbose -Message "[8/9] Building Cost by Department sheet..."
    } else {
        Write-Host "[8/9] Building Cost by Department sheet..." -ForegroundColor Cyan
    }
    $deptCost = $UserRows |
        Where-Object { $null -ne $_.'Annual License Cost (EUR)' -and $_.'Annual License Cost (EUR)' -ne '' } |
        Group-Object -Property 'Department' |
        ForEach-Object {
            $deptName  = if ($_.Name) { $_.Name } else { '(No Department)' }
            $annualCost = ($_.Group | ForEach-Object {
                ConvertTo-LoaDecimal $_.'Annual License Cost (EUR)'
            } | Measure-Object -Sum).Sum
            [PSCustomObject]@{
                Department                  = $deptName
                Users                       = $_.Count
                'Annual License Cost (EUR)' = [math]::Round($annualCost, 2)
            }
        } | Sort-Object -Stable -Culture en-US -CaseSensitive @{Expression='Annual License Cost (EUR)';Descending=$true},Department

    if ($deptCost.Count -gt 0) {
        # ConvertTo-XlsxSafeRows (DR-008)
        (ConvertTo-XlsxSafeRows -Rows $deptCost) | Export-Excel -Path $xlFile -WorksheetName "Cost by Department" `
            -TableName "CostByDept" -TableStyle Medium6 -AutoSize -PassThru | ForEach-Object {
            $ws = $_.Workbook.Worksheets["Cost by Department"]
            $ws.TabColor = [System.Drawing.Color]::FromArgb(91,155,213)
            Set-XlsCurrencyFormat $ws

            [int]$lastRow  = $ws.Dimension.End.Row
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
        if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
            Write-Verbose -Message "  Cost by Department: $($deptCost.Count) departments"
        } else {
            Write-Host "  Cost by Department: $($deptCost.Count) departments" -ForegroundColor Green
        }
    }

    # ── [9/9] Assessments pivot + Intensity Analysis ──────────────────────
    if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
        Write-Verbose -Message "[9/9] Building Assessments pivot and Intensity Analysis..."
    } else {
        Write-Host "[9/9] Building Assessments pivot and Intensity Analysis..." -ForegroundColor Cyan
    }
    # @() wrap (review 2026-07 fix -- same class as the codebase's other pipeline
    # zero-result collapse fixes): a fully-optimized tenant where every UserRow is
    # 'No Findings' makes this pipeline produce ZERO output objects, which PowerShell
    # assigns as $null rather than an empty array -- $recPivot.Count on $null then
    # throws below and crashes Stage 6 of a real audit run. @(...) forces array
    # context so a zero-result pipeline yields an empty array instead.
    $recPivot = @($UserRows |
        Where-Object { $_.'Assessment Category' -and $_.'Assessment Category' -ne 'No Findings' } |
        Group-Object -Property 'Assessment Category' |
        ForEach-Object {
            # PR A item 23: a category whose primary tag routes 'compliance' or 'info' books no
            # money of its own -- summing member rows' savings under the column "Estimated Annual
            # Savings (EUR)" presented other findings' money as this category's savings (the
            # Stale Sign-In 414,12 / Security Gap 2.609,76 class). Blank the cell instead
            # (exec-CSV count-only precedent, PR #113 item B). COPILOT_WATCHLIST keeps its figure
            # (advisory display precedent, PR #31).
            #
            # Fix wave 1 (CRITICAL): route is classified PER ROW, not once from $_.Group[0].
            # ScenarioEngine.psm1:154 gives a rec the scenario's static Category unless a branch
            # overrides it, so ONE Assessment Category can legitimately hold rows whose OWN first
            # tag routes DIFFERENTLY (verified on the real 20260724_215811 run: 'Suite Inversion'
            # has 8 E5_CONSOLIDATION/info rows + 1 SUITE_INVERSION/savings row worth EUR 86.40).
            # Deciding the whole group's route from Group[0] alone hid that EUR 86.40 whenever
            # the group's FIRST row happened to be an info row -- an order-dependent bug that
            # silently discarded real, earned savings. Mirrors M365-Heatmap.ps1's per-row tile
            # model (~:733-764) -- the CLASSIFICATION SHAPE (per row, keyed on that row's OWN
            # first tag) matches in both files, and the exact split/filter/trim expression that
            # derives a row's first tag is a documented KEEP-IN-SYNC copy between the two files
            # (Fix wave 2, see the derivation below), guarded by a drift-guard test in
            # tests/ExcelWriter.Tests.ps1. That is a guarantee the copies are KEPT in sync, not
            # a proof they cannot diverge -- "cannot disagree" overstated it; a future edit to
            # only one copy now fails that test instead of silently drifting.
            $sumSavings = [decimal]0
            $anyContributed = $false
            foreach ($row in $_.Group) {
                # Property-guarded (StrictMode-safe) read: a trimmed/legacy CSV missing the
                # 'All Tags' column must not throw -- PSObject.Properties[...] returns $null
                # for an absent property instead of the throw a bare .'All Tags' dot-access
                # would raise under this module's Set-StrictMode -Version Latest.
                $allTagsProp = $row.PSObject.Properties['All Tags']
                $rawAllTags = if ($allTagsProp) { "$($allTagsProp.Value)" } else { '' }
                # Primary-tag derivation lives in modules/TagDisplay.psm1's Get-LoaPrimaryTag --
                # the SINGLE implementation shared with M365-Heatmap.ps1's tile-savings gate
                # (~:758). This was previously a hand-maintained KEEP-IN-SYNC copy in both
                # files; the shared helper removes the duplication class outright, so the two
                # customer-facing surfaces cannot classify the same row's money differently.
                #
                # It also closes the FIX 3 hole this comment used to merely document (cubic
                # PR #114 P1): 'All Tags'[0] is only a PROXY for the primary (winning) tag, and
                # 030-NeverSignedIn's ONBOARDING_WATCH -- emitted at Priority 9999 from file
                # position 030, with no deference in 15 savings-booking scenarios -- appears
                # FIRST while a later, lower-Priority finding owns the row's real primary
                # category. Classifying on it applied ONBOARDING_WATCH's own 'info' route and
                # BLANKED savings the row genuinely earned (reproduced end-to-end through the
                # real scenario chain: 'ONBOARDING_WATCH; DUPLICATE', primary category
                # 'Duplicate Coverage', EUR 271.80 hidden). Get-LoaPrimaryTag skips tags that
                # provably cannot be primary alongside a peer; see its docstring for why the
                # 'Savings Breakdown' column is deliberately NOT the signal used here.
                #
                # -Category (display rows PR 2): the row's own category names its winning tag exactly, so a tag that only
                # LEADS 'All Tags' -- 150's DATA_GAP (Priority 282) before 176's PBI_SHELFWARE (176) -- no longer routes a
                # Power BI Activity Review row 'info' and blanks the Pro saving its own card earned. The reading
                # SummaryEngine's display rows (PR #402) and the heatmap tiles (PR 2) use.
                $firstTag = Get-LoaPrimaryTag -AllTags $rawAllTags -Category "$($row.'Assessment Category')"
                # A tag absent from RouteMap (never expected once TagDisplay.Tests.ps1's
                # lockstep guard is honored, but not this module's contract to enforce), or a
                # missing/empty primary tag, defaults to 'savings' -- fail-open FOR THAT CASE,
                # since a false positive there would wrongly hide a real, earned savings figure
                # from the customer.
                $rowRoute = if ($firstTag -and $_routeMap.ContainsKey($firstTag)) { $_routeMap[$firstTag] } else { 'savings' }
                if ($rowRoute -eq 'savings' -or $firstTag -eq 'COPILOT_WATCHLIST') {
                    $sumSavings += ConvertTo-LoaDecimal $row.'Estimated Annual Savings (EUR)'
                    $anyContributed = $true
                }
            }
            [PSCustomObject]@{
                'Assessment Category'            = $_.Name
                'User Count'                      = $_.Count
                # Header must say what the value IS: this sums Estimated Annual Savings,
                # not license cost -- the old 'Annual Cost (EUR)' label misled customers.
                # Blank (genuine $null, never 0) ONLY when the category has rows but NONE
                # of them contributed -- i.e. every row was route-suppressed. [math]::Round
                # on $null silently returns 0, which would render a false EUR 0,00, so the
                # null-aware assignment below is load-bearing and must not be simplified away.
                'Estimated Annual Savings (EUR)' = if ($anyContributed) { [math]::Round($sumSavings, 2) } else { $null }
            }
        } | Sort-Object -Stable -Culture en-US -CaseSensitive @{Expression={ [decimal]$_.'Estimated Annual Savings (EUR)' };Descending=$true},
            @{Expression='User Count';Descending=$true},'Assessment Category')

    if ($recPivot.Count -gt 0) {
        # ConvertTo-XlsxSafeRows (DR-008)
        (ConvertTo-XlsxSafeRows -Rows $recPivot) | Export-Excel -Path $xlFile -WorksheetName "Assessments" `
            -TableName "RecSummary" -TableStyle Medium6 -AutoSize -PassThru | ForEach-Object {
            $ws = $_.Workbook.Worksheets["Assessments"]
            $ws.TabColor = [System.Drawing.Color]::FromArgb(237,125,49)
            Set-XlsCurrencyFormat $ws

            [int]$lastRow = $ws.Dimension.End.Row
            if ($lastRow -gt 1) {
                $chart = $ws.Drawings.AddChart("RecPieChart", [OfficeOpenXml.Drawing.Chart.eChartType]::Pie3D)
                $chart.Title.Text = "Potential Annual Savings by Assessment Category"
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
        if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
            Write-Verbose -Message "  Assessments: $($recPivot.Count) categories"
        } else {
            Write-Host "  Assessments: $($recPivot.Count) categories" -ForegroundColor Green
        }
    }

    # @() wrap for the same zero-result collapse reason as $recPivot above -- a UserRows
    # set with no Exchange/Teams Intensity values populated would otherwise assign $null.
    $intensityData = @($UserRows |
        Where-Object { $_.'Exchange Intensity' -and $_.'Teams Intensity' } |
        Group-Object @{ Expression = { "$($_.'Exchange Intensity'),$($_.'Teams Intensity')" } } |
        ForEach-Object {
            $parts = $_.Name -split ','
            [PSCustomObject]@{
                'Exchange Intensity' = $parts[0]
                'Teams Intensity'    = $parts[1]
                'User Count'         = $_.Count
            }
        } | Sort-Object 'Exchange Intensity','Teams Intensity')

    if ($intensityData.Count -gt 0) {
        # ConvertTo-XlsxSafeRows (DR-008)
        (ConvertTo-XlsxSafeRows -Rows $intensityData) | Export-Excel -Path $xlFile -WorksheetName "Intensity Analysis" `
            -TableName "IntensityMatrix" -TableStyle Medium6 -AutoSize
        if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
            Write-Verbose -Message "  Intensity Analysis: $($intensityData.Count) combinations"
        } else {
            Write-Host "  Intensity Analysis: $($intensityData.Count) combinations" -ForegroundColor Green
        }
    }

    # ── Add Executive Summary as first tab (after all Export-Excel calls) ──────
    if ($SummaryRows -and $SummaryRows.Count -gt 0) {
        if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
            Write-Verbose -Message "Building Executive Summary sheet..."
        } else {
            Write-Host "Building Executive Summary sheet..." -ForegroundColor Cyan
        }
        $pkg2 = Open-ExcelPackage -Path $xlFile
        $execWs = $pkg2.Workbook.Worksheets.Add("Executive Summary")
        $pkg2.Workbook.Worksheets.MoveToStart("Executive Summary")

        # Title
        $execWs.Cells["A1"].Value = "M365 License Assessment - Executive Summary"
        $execWs.Cells["A1"].Style.Font.Size = 16
        $execWs.Cells["A1"].Style.Font.Bold = $true

        # Disclaimer
        $execWs.Cells["A2"].Value = "Pricing disclaimer: All cost figures are indicative estimates based on public Microsoft list prices (EUR). Actual costs may differ due to EA/CSP/volume pricing."
        $execWs.Cells["A2"].Style.Font.Color.SetColor([System.Drawing.Color]::Gray)
        $execWs.Cells["A2"].Style.Font.Italic = $true
        $execWs.Cells["A2"].Style.Font.Size = 9

        # KPI rows
        $tenantRow  = $SummaryRows | Where-Object { $_.Tier -eq 'Overview' -and $_.Category -eq 'Tenant' } | Select-Object -First 1
        $spendRow   = $SummaryRows | Where-Object { $_.Tier -eq 'Overview' -and $_.'Category' -match 'Total Annual' } | Select-Object -First 1
        $savingsRow = $SummaryRows | Where-Object { $_.Tier -eq 'Overview' -and $_.'Category' -match 'Optimization Potential' } | Select-Object -First 1

        $tenantName   = if ($tenantRow)  { $tenantRow.Users } else { "" }
        $totalSpend   = if ($spendRow)   { ConvertTo-LoaDecimal $spendRow.'Annual Amount (EUR)' }   else { 0 }
        $totalSavings = if ($savingsRow) { ConvertTo-LoaDecimal $savingsRow.'Annual Amount (EUR)' } else { 0 }

        $execWs.Cells["A3"].Value = if ($tenantName) { "Tenant: $tenantName  |  Report date: $(Get-Date -Format 'yyyy-MM-dd')" } else { "Report date: $(Get-Date -Format 'yyyy-MM-dd')" }
        $execWs.Cells["A3"].Style.Font.Color.SetColor([System.Drawing.Color]::Gray)

        $execWs.Cells["A5"].Value = "Total Annual M365 Spend"
        $execWs.Cells["A5"].Style.Font.Bold = $true
        $execWs.Cells["B5"].Value = $totalSpend
        $execWs.Cells["B5"].Style.Numberformat.Format = [char]0x20AC + '#,##0.00'
        $execWs.Cells["B5"].Style.Font.Size = 14

        $execWs.Cells["A6"].Value = "Estimated Optimization Potential"
        $execWs.Cells["A6"].Style.Font.Bold = $true
        $execWs.Cells["A6"].Style.Font.Size = 14
        $execWs.Cells["A6"].Style.Font.Color.SetColor([System.Drawing.Color]::DarkRed)
        $execWs.Cells["B6"].Value = $totalSavings
        $execWs.Cells["B6"].Style.Numberformat.Format = [char]0x20AC + '#,##0.00'
        $execWs.Cells["B6"].Style.Font.Size = 14
        $execWs.Cells["B6"].Style.Font.Bold = $true
        $execWs.Cells["B6"].Style.Font.Color.SetColor([System.Drawing.Color]::DarkRed)

        # Data table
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

        foreach ($r in $SummaryRows) {
            $execWs.Cells[$eRow, 1].Value = $r.Tier
            $category = $r.Category
            # Rebuilding from a legacy summary can carry this old product code in prose.
            if ($r.Tier -eq 'Tenant' -and $category -like 'Legacy Dynamics 365 Marketing user licences:*D365_MARKETING_USER*') {
                $category = $category.Replace('D365_MARKETING_USER', (Format-LoaLicenseList 'D365_MARKETING_USER'))
            }
            $execWs.Cells[$eRow, 2].Value = $category
            $execWs.Cells[$eRow, 3].Value = $r.Users
            $amtRaw = $r.'Annual Amount (EUR)'
            # Subscription Alert rows (Tier='Sub') repurpose these columns for
            # non-money data -- Users holds a seat-count string like "487/497"
            # and 'Annual Amount (EUR)' holds a lifecycle status like "Enabled"
            # or "Enabled (Trial)" (see SummaryEngine.psm1's Sub addRow call /
            # M365-Heatmap.ps1's $subAlerts parsing). A string such as "12/20"
            # still contains digits, so the numeric-conversion path below would
            # strip the "/" and misparse it as 1220 and stamp a garbled
            # currency value -- write it as plain text instead.
            $isSubAlertRow = ($r.Tier -eq 'Sub')
            if (-not $isSubAlertRow -and $null -ne $amtRaw -and "$amtRaw".Trim() -match '\d') {
                try { $execWs.Cells[$eRow, 4].Value = (ConvertTo-LoaDecimal $amtRaw); $execWs.Cells[$eRow, 4].Style.Numberformat.Format = [char]0x20AC + '#,##0.00' } catch {}
            } elseif ($isSubAlertRow -and $null -ne $amtRaw -and "$amtRaw".Trim() -ne '') {
                $execWs.Cells[$eRow, 4].Value = "$amtRaw"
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

        if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
            Write-Verbose -Message "  Executive Summary: $($SummaryRows.Count) rows"
        } else {
            Write-Host "  Executive Summary: $($SummaryRows.Count) rows" -ForegroundColor Green
        }
    } else {
        # No summary rows — just ensure tab order
        $pkg2 = Open-ExcelPackage -Path $xlFile
        if ($pkg2.Workbook.Worksheets["Executive Summary"]) {
            $pkg2.Workbook.Worksheets.MoveToStart("Executive Summary")
        }
    }
    try {
        Set-LoaDetailedWorkbookLayout $pkg2.Workbook
        $pkg2.Save()
    } finally {
        $pkg2.Dispose()
    }

    if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
        Write-Verbose -Message "`n[DONE] XLSX written: $([System.IO.Path]::GetFileName($xlFile))"
    } else {
        Write-Host "`n[DONE] XLSX written: $([System.IO.Path]::GetFileName($xlFile))" -ForegroundColor Green
    }
    return $xlFile
}

Export-ModuleMember -Function Export-LicenseOptimizationXlsx
