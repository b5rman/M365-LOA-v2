# ExcelWriter.Tests.ps1 -- Pester tests for modules/ExcelWriter.psm1
# NOTE: this file did not exist before Batch 3 -- created to cover the two Batch 3
# ExcelWriter fixes. Follows the Describe/It/BeforeAll conventions used by the other
# test files in this suite (Helpers.Tests.ps1, OutputWriter.Tests.ps1).
using module ..\modules\Classes.psm1

# Evaluated at Pester DISCOVERY time (file scope, not inside BeforeAll) so the -Skip
# parameter on the Describe blocks below can actually see it -- Describe -Skip is
# resolved during discovery, before any BeforeAll block runs.
$script:hasImportExcel = [bool](Get-Module -ListAvailable ImportExcel)

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\ExcelWriter.psm1" -Force

    if ($script:hasImportExcel) {
        Import-Module ImportExcel -DisableNameChecking -Force
    }

    function New-MinimalUserContext {
        param(
            [string]$UPN = 'test@contoso.com',
            [decimal]$AnnualCost = 432.00,
            [decimal]$MonthlyCost = 36.00
        )
        $ctx = [UserContext]::new()
        $ctx.UPN = $UPN
        $ctx.DisplayName = 'Test User'
        $ctx.Department = 'IT'
        $ctx.UserType = 'Member'
        $ctx.IsAccountEnabled = $true
        $ctx.IsLicensed = $true
        $ctx.AssignedSkus = 'SPE_E3'
        $ctx.LicenseFriendly = 'Microsoft 365 E3'
        $ctx.SkuList = @('SPE_E3')
        $ctx.MonthlyCost = $MonthlyCost
        $ctx.AnnualCost = $AnnualCost
        $ctx.LicenseAssignmentPath = 'Direct'
        $ctx.OverlappingSkus = ''
        $ctx.LicenseGroups = ''
        $ctx.LicenseErrors = ''
        $ctx.AdminRoles = ''
        $ctx.AdminPrivilegeLevel = ''
        $ctx.PimEligibleRoles = ''
        $ctx.PimActiveRoles = ''
        $ctx.RiskPolicies = ''
        $ctx.MdoPolicyCoverage = ''
        $ctx.DesktopApps = @()
        $ctx.WebApps = @()
        $ctx.MobileApps = @()
        $ctx.ActivatedPlatforms = ''
        $ctx.ActivatedProducts = ''
        $ctx.EmailClientsStr = ''
        $ctx.TeamsPlatStr = ''
        $ctx.ArchiveStatus = ''
        $ctx.AutoExpandingArchive = $false
        $ctx.MissingDataSourcesStr = ''
        $ctx.CopilotActiveApps = ''
        $ctx.CpcStatus = ''
        $ctx.MailboxType = ''
        $ctx.HasUnknownSku = $false
        # Intensity fields feed the workbook's Intensity Analysis pivot -- leaving them
        # blank makes that pivot's grouped result $null, which throws under
        # Set-StrictMode when ExcelWriter.psm1 later reads .Count on it (a pre-existing,
        # unrelated edge case; giving the fixture real values avoids exercising it here).
        $ctx.EmailIntensity = 'Medium'
        $ctx.TeamsIntensity = 'Medium'
        return $ctx
    }

    function New-MinimalSkuInventoryData {
        @{
            LkpCloudPcType       = @{}
            LkpCloudPcLastActive = @{}
            LkpCloudPcDeviceName = @{}
            CloudLicensingData   = $null
            UserDisabledPlansMap = @{}
        }
    }
}

Describe 'Set-XlsCurrencyFormat (FIX 1: Savings (EUR) header now gets currency formatting)' -Skip:(-not $script:hasImportExcel) {
    BeforeEach {
        $script:xlPath = Join-Path $TestDrive "currencyfmt-$([guid]::NewGuid()).xlsx"
        $data = @(
            [PSCustomObject]@{
                'Annual License Cost (EUR)'      = 100.00
                'Monthly License Cost (EUR)'     = 8.33
                'Estimated Annual Savings (EUR)' = 50.00
                'Estimated Compliance Cost (EUR)' = 12.00
                'Department'                     = 'IT'
            }
        )
        $data | Export-Excel -Path $script:xlPath -WorksheetName 'Sheet1' -PassThru | ForEach-Object {
            $script:ws = $_.Workbook.Worksheets['Sheet1']
            InModuleScope ExcelWriter -Parameters @{ ws = $script:ws } {
                param($ws)
                Set-XlsCurrencyFormat $ws
            }
            $_.Save()
            $_.Dispose()
        }
    }

    It 'Applies euro currency format to a header matching "Savings (EUR)" (the fixed pattern)' {
        $pkg = Open-ExcelPackage -Path $script:xlPath
        $ws = $pkg.Workbook.Worksheets['Sheet1']
        $colIdx = 1..$ws.Dimension.End.Column | Where-Object { $ws.Cells[1, $_].Text -eq 'Estimated Annual Savings (EUR)' }
        $colIdx | Should -Not -BeNullOrEmpty
        $ws.Column($colIdx).Style.Numberformat.Format | Should -Be ([char]0x20AC + '#,##0.00')
        $pkg.Dispose()
    }

    It 'Still applies euro currency format to "Cost (EUR)" and "Price (EUR)"-style headers (no regression)' {
        $pkg = Open-ExcelPackage -Path $script:xlPath
        $ws = $pkg.Workbook.Worksheets['Sheet1']
        foreach ($hdr in @('Annual License Cost (EUR)', 'Monthly License Cost (EUR)', 'Estimated Compliance Cost (EUR)')) {
            $colIdx = 1..$ws.Dimension.End.Column | Where-Object { $ws.Cells[1, $_].Text -eq $hdr }
            $colIdx | Should -Not -BeNullOrEmpty -Because "$hdr should exist as a column"
            $ws.Column($colIdx).Style.Numberformat.Format | Should -Be ([char]0x20AC + '#,##0.00') -Because "$hdr should still get currency formatting"
        }
        $pkg.Dispose()
    }

    It 'Does NOT apply euro currency format to an unrelated header (negative case)' {
        $pkg = Open-ExcelPackage -Path $script:xlPath
        $ws = $pkg.Workbook.Worksheets['Sheet1']
        $colIdx = 1..$ws.Dimension.End.Column | Where-Object { $ws.Cells[1, $_].Text -eq 'Department' }
        $colIdx | Should -Not -BeNullOrEmpty
        $ws.Column($colIdx).Style.Numberformat.Format | Should -Not -Be ([char]0x20AC + '#,##0.00')
        $pkg.Dispose()
    }
}

Describe 'Export-LicenseOptimizationXlsx Executive Summary (FIX 2: Sub-tier rows are not numeric-mangled)' -Skip:(-not $script:hasImportExcel) {
    BeforeAll {
        $script:ctx = New-MinimalUserContext
        $script:rec = [Recommendation]::new()
        $script:rec.Tag = 'DORMANT'
        $script:rec.Text = 'DORMANT - no sign-in beyond threshold'
        $script:rec.Category = 'Dormant'
        $script:rec.Savings = 100.00
        $script:rec.Tier = 1
        $script:rec.Priority = 40
        $script:rec.Confidence = 'High'
        # A real (non-"No Findings") recommendation category keeps the workbook's
        # Recommendations pivot sheet non-empty -- an all-"No Findings" UserRows input
        # would hit a pre-existing (unrelated) $recPivot.Count-on-$null edge case in
        # ExcelWriter.psm1's pivot-building step, which is out of scope for this fix.
        $script:userRow = Build-UserRow -Context $script:ctx -Recommendations @($script:rec) -PrimaryCategory 'Dormant' -SkuInventoryData (New-MinimalSkuInventoryData)

        # One Sub-tier row (repurposed columns: Users='seat count', Annual Amount='status
        # string', Pct of Spend='days-left string') and one normal Tier row with a real
        # numeric amount, matching SummaryEngine's & $addRow "Sub" ... contract.
        $script:summaryRows = @(
            [PSCustomObject]@{ Tier = 'Sub'; Category = 'Microsoft 365 E3'; Users = '487/497'; 'Annual Amount (EUR)' = 'Enabled'; 'Pct of Spend' = '45d' }
            [PSCustomObject]@{ Tier = 'Tier 1'; Category = 'Dormant'; Users = 3; 'Annual Amount (EUR)' = 1234.56; 'Pct of Spend' = '10%' }
            [PSCustomObject]@{ Tier = 'Overview'; Category = 'Total Annual M365 Spend'; Users = ''; 'Annual Amount (EUR)' = 5000; 'Pct of Spend' = '' }
            [PSCustomObject]@{ Tier = 'Overview'; Category = 'Estimated Optimization Potential'; Users = ''; 'Annual Amount (EUR)' = 1234.56; 'Pct of Spend' = '' }
            [PSCustomObject]@{ Tier = 'Tenant'; Category = 'Legacy Dynamics 365 Marketing user licences: 2 account(s) hold D365_MARKETING_USER (retired 09/2023)'; Users = 2; 'Annual Amount (EUR)' = ''; 'Pct of Spend' = '' }
        )

        $script:outFolder = Join-Path $TestDrive 'xlsx-subtier-test'
        New-Item -Path $script:outFolder -ItemType Directory -Force | Out-Null
        $script:xlOut = Export-LicenseOptimizationXlsx -UserRows @($script:userRow) -SummaryRows $script:summaryRows `
            -OutputFolder $script:outFolder -Timestamp '20260703_000000'
    }

    It 'keeps hidden membership unknown and verified zero numeric in the live and standalone workbook' {
        $folder=Join-Path $TestDrive 'group-counts'
        New-Item -ItemType Directory -Path $folder | Out-Null
        $stamp='20261201_000000'
        $groups=@(foreach ($value in -1,0,2) {
            [pscustomobject]@{'Group Name'="Test $value";'Member Count'=$value;'Also Direct'=0;'Assigned Licenses'='SPE_E3'}
        })
        Export-LicenseGroupsCsv -GroupInventory $groups -OutputFolder $folder -Timestamp $stamp | Out-Null
        $script:userRow | Export-Csv "$folder/M365_LicenseOptimization_$stamp.csv"
        $script:summaryRows | Export-Csv "$folder/M365_ExecutiveSummary_$stamp.csv"
        $path=Export-LicenseOptimizationXlsx -UserRows @($script:userRow) -SummaryRows $script:summaryRows -GroupLicensingCsvPath "$folder/M365_LicenseGroups_$stamp.csv" -OutputFolder $folder -Timestamp $stamp
        foreach ($mode in 'Live','Standalone') {
            if ($mode -eq 'Standalone') {
                Move-Item -LiteralPath $path -Destination "$folder/live.xlsx"
                & "$PSScriptRoot/../postprocess/M365-MakeXLS.ps1" -OutputFolder $folder
            }
            $rows=Import-Excel -Path $path -WorksheetName 'Group Licensing'
            $rows.'Member Count' | Should -Be @('Unknown',0,2)
            $rows.'Also Direct' | Should -Be @(0,0,0)
        }
    }

    It 'Produces the workbook without throwing' {
        $script:xlOut | Should -Not -BeNullOrEmpty
        Test-Path $script:xlOut | Should -BeTrue
    }

    It 'shows the product name in archived marketing notices without editing the source row' {
        $pkg = Open-ExcelPackage -Path $script:xlOut
        try {
            $ws = $pkg.Workbook.Worksheets['Executive Summary']
            $ws.Cells[$ws.Dimension.End.Row, 2].Text | Should -BeExactly 'Legacy Dynamics 365 Marketing user licences: 2 account(s) hold Dynamics 365 for Marketing USL (retired 09/2023)'
            $script:summaryRows[-1].Category | Should -Match 'D365_MARKETING_USER'
        } finally { $pkg.Dispose() }
    }

    It 'Writes the Sub-tier row''s status string as plain text with NO currency Numberformat and no digit-mangling' {
        $pkg = Open-ExcelPackage -Path $script:xlOut
        $execWs = $pkg.Workbook.Worksheets['Executive Summary']
        $subRow = 9..$execWs.Dimension.End.Row | Where-Object { $execWs.Cells[$_, 1].Text -eq 'Sub' } | Select-Object -First 1
        $subRow | Should -Not -BeNullOrEmpty
        $execWs.Cells[$subRow, 4].Text | Should -Be 'Enabled'
        # Must NOT have been coerced through ConvertTo-LoaDecimal into a mangled number
        # (e.g. a seat-count string like "487/497" would misparse to 48497 or similar).
        $execWs.Cells[$subRow, 4].Style.Numberformat.Format | Should -Not -Be ([char]0x20AC + '#,##0.00')
        $pkg.Dispose()
    }

    It 'Still writes a normal Tier row''s numeric amount as a parsed decimal with euro Numberformat (no regression)' {
        $pkg = Open-ExcelPackage -Path $script:xlOut
        $execWs = $pkg.Workbook.Worksheets['Executive Summary']
        $tier1Row = 9..$execWs.Dimension.End.Row | Where-Object { $execWs.Cells[$_, 1].Text -eq 'Tier 1' } | Select-Object -First 1
        $tier1Row | Should -Not -BeNullOrEmpty
        [double]$execWs.Cells[$tier1Row, 4].Value | Should -Be 1234.56
        $execWs.Cells[$tier1Row, 4].Style.Numberformat.Format | Should -Be ([char]0x20AC + '#,##0.00')
        $pkg.Dispose()
    }
}

Describe 'Sub-tier row guard condition (unit-level, no Excel I/O)' {
    It 'Identifies a Tier=Sub row with a digit-bearing seat-count string as the plain-text path' {
        $row = [PSCustomObject]@{ Tier = 'Sub'; 'Annual Amount (EUR)' = '487/497' }
        $isSubAlertRow = ($row.Tier -eq 'Sub')
        $isSubAlertRow | Should -BeTrue
        # Mirrors ExcelWriter.psm1's exact branch condition.
        $takesNumericPath = (-not $isSubAlertRow -and $null -ne $row.'Annual Amount (EUR)' -and "$($row.'Annual Amount (EUR)')".Trim() -match '\d')
        $takesNumericPath | Should -BeFalse
    }

    It 'Identifies a non-Sub row with a numeric amount as the numeric-conversion path' {
        $row = [PSCustomObject]@{ Tier = 'Tier 2'; 'Annual Amount (EUR)' = '1234.56' }
        $isSubAlertRow = ($row.Tier -eq 'Sub')
        $isSubAlertRow | Should -BeFalse
        $takesNumericPath = (-not $isSubAlertRow -and $null -ne $row.'Annual Amount (EUR)' -and "$($row.'Annual Amount (EUR)')".Trim() -match '\d')
        $takesNumericPath | Should -BeTrue
    }
}

Describe 'Export-LicenseOptimizationXlsx neutralizes leading-= formula injection (DR-008)' -Skip:(-not $script:hasImportExcel) {
    BeforeAll {
        $ctx = New-MinimalUserContext
        # A crafted Entra display name is exactly the injection vector DR-008 flags --
        # Export-Excel's row-object path stores any string cell starting with '=' as a
        # LIVE formula (unconditionally, no parameter gates it -- verified by reading
        # ImportExcel 7.8.10's Public/Export-Excel.ps1 source before writing this test).
        $ctx.DisplayName = '=2+2'
        $rec = [Recommendation]::new()
        $rec.Tag = 'DORMANT'
        $rec.Text = 'DORMANT - no sign-in beyond threshold'
        $rec.Category = 'Dormant'
        $rec.Savings = 100.00
        $rec.Tier = 1
        $rec.Priority = 40
        $rec.Confidence = 'High'
        $userRow = Build-UserRow -Context $ctx -Recommendations @($rec) -PrimaryCategory 'Dormant' -SkuInventoryData (New-MinimalSkuInventoryData)

        $summaryRows = @(
            [PSCustomObject]@{ Tier = 'Overview'; Category = 'Total Annual M365 Spend'; Users = ''; 'Annual Amount (EUR)' = 432; 'Pct of Spend' = '' }
            [PSCustomObject]@{ Tier = 'Overview'; Category = 'Estimated Optimization Potential'; Users = ''; 'Annual Amount (EUR)' = 100; 'Pct of Spend' = '' }
        )
        $outFolder = Join-Path $TestDrive 'xlsx-formula-injection-test'
        New-Item -Path $outFolder -ItemType Directory -Force | Out-Null
        $script:xlOut = Export-LicenseOptimizationXlsx -UserRows @($userRow) -SummaryRows $summaryRows `
            -OutputFolder $outFolder -Timestamp '20260719_000000'
    }

    It 'Stores the crafted Display Name as literal text on the User Report sheet, not an evaluated formula' {
        # Reopen via Import-Excel (not raw EPPlus) per the repo's own house convention for
        # this class of test (ExcelWriter.Tests.ps1's other Describe blocks) -- Import-Excel
        # would return the NUMBER 4 if '=2+2' had leaked into a live Excel formula and been
        # evaluated; it returns the literal string when the cell carries no Formula at all.
        $rows = @(Import-Excel -Path $script:xlOut -WorksheetName 'User Report')
        $rows[0].'Display Name' | Should -Be "'=2+2"
        $pkg = Open-ExcelPackage -Path $script:xlOut
        $ws = $pkg.Workbook.Worksheets['User Report']
        $colIdx = 1..$ws.Dimension.End.Column | Where-Object { $ws.Cells[1, $_].Text -eq 'Display Name' }
        $ws.Cells[2, $colIdx].Formula | Should -BeNullOrEmpty -Because 'the cell must carry no live Formula at all'
        $pkg.Dispose()
    }

    It 'Also neutralizes the same crafted Display Name on the Dormant category tab' {
        $rows = @(Import-Excel -Path $script:xlOut -WorksheetName 'Dormant')
        $rows | Should -Not -BeNullOrEmpty
        $rows[0].'Display Name' | Should -Be "'=2+2" -Because 'the category-tab export site is an independent Export-Excel call that must be sanitized too'
    }
}

Describe 'Review 2026-07 -- all-No-Findings tenant does not crash the workbook (fixed)' -Skip:(-not $script:hasImportExcel) {
    # Found during review 2026-07-06 test-writing: a tenant where EVERY UserRow is
    # 'No Findings' (a fully-optimized customer, or a small clean tenant with zero
    # recommendations across all users) crashed Export-LicenseOptimizationXlsx --
    # $recPivot collapsed to $null (zero-result pipeline assignment, the same collapse
    # class this codebase has fixed many times elsewhere) and `$recPivot.Count` on
    # $null threw. Fixed by wrapping both $recPivot and the sibling $intensityData
    # pipeline in @() (ExcelWriter.psm1 Stage [9/9]).
    It 'Produces a valid workbook without throwing when every user is No Findings' {
        $ctx = New-MinimalUserContext
        $noFindingsRow = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
        $noFindingsRow.'Assessment Category' | Should -Be 'No Findings' -Because 'Build-UserRow defaults a licensed user with no PrimaryCategory to No Findings -- the pivot filter excludes exactly this value'
        $summaryRows = @(
            [PSCustomObject]@{ Tier = 'Overview'; Category = 'Total Annual M365 Spend'; Users = ''; 'Annual Amount (EUR)' = 432; 'Pct of Spend' = '' }
            [PSCustomObject]@{ Tier = 'Overview'; Category = 'Estimated Optimization Potential'; Users = ''; 'Annual Amount (EUR)' = 0; 'Pct of Spend' = '' }
        )
        $outFolder = Join-Path $TestDrive 'xlsx-no-findings-test'
        New-Item -Path $outFolder -ItemType Directory -Force | Out-Null
        $out = Export-LicenseOptimizationXlsx -UserRows @($noFindingsRow) -SummaryRows $summaryRows -OutputFolder $outFolder -Timestamp '20260706_000000'
        $out | Should -Not -BeNullOrEmpty
        Test-Path $out | Should -BeTrue
        $pkg = Open-ExcelPackage -Path $out
        # No Assessments sheet is created at all when the pivot is empty (guarded by
        # `if ($recPivot.Count -gt 0)`) -- this asserts that guard is reached cleanly,
        # not skipped by a crash.
        $pkg.Workbook.Worksheets['Assessments'] | Should -BeNullOrEmpty
        $pkg.Dispose()
    }

    It 'Produces a valid workbook without throwing when no user has Exchange/Teams Intensity data (the sibling $intensityData collapse path)' {
        # New-MinimalUserContext always sets EmailIntensity/TeamsIntensity to 'Medium', so the
        # test above never exercises $intensityData's identical zero-result collapse fix
        # (ExcelWriter.psm1's `Where-Object { $_.'Exchange Intensity' -and $_.'Teams Intensity' }`
        # filter). This fixture blanks both fields so that filter excludes every row.
        $ctx = New-MinimalUserContext
        $ctx.EmailIntensity = ''
        $ctx.TeamsIntensity = ''
        $noIntensityRow = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
        $noIntensityRow.'Exchange Intensity' | Should -BeNullOrEmpty
        $noIntensityRow.'Teams Intensity'    | Should -BeNullOrEmpty
        $summaryRows = @(
            [PSCustomObject]@{ Tier = 'Overview'; Category = 'Total Annual M365 Spend'; Users = ''; 'Annual Amount (EUR)' = 432; 'Pct of Spend' = '' }
            [PSCustomObject]@{ Tier = 'Overview'; Category = 'Estimated Optimization Potential'; Users = ''; 'Annual Amount (EUR)' = 0; 'Pct of Spend' = '' }
        )
        $outFolder = Join-Path $TestDrive 'xlsx-no-intensity-test'
        New-Item -Path $outFolder -ItemType Directory -Force | Out-Null
        $out = Export-LicenseOptimizationXlsx -UserRows @($noIntensityRow) -SummaryRows $summaryRows -OutputFolder $outFolder -Timestamp '20260706_000001'
        $out | Should -Not -BeNullOrEmpty
        Test-Path $out | Should -BeTrue
        $pkg = Open-ExcelPackage -Path $out
        # No Intensity Analysis sheet is created at all when the cross-tab is empty
        # (guarded by `if ($intensityData.Count -gt 0)`) -- asserts that guard is reached
        # cleanly, not skipped by the same $null-collapse crash class as $recPivot.
        $pkg.Workbook.Worksheets['Intensity Analysis'] | Should -BeNullOrEmpty
        $pkg.Dispose()
    }
}

Describe 'cubic PR #95 P1 -- ExcelWriter resolves ConvertTo-XlsxSafeRows standalone' {
    It 'A fresh session importing ONLY ExcelWriter.psm1 (the M365-MakeXLS.ps1 shape) can resolve ConvertTo-XlsxSafeRows' {
        # M365-MakeXLS.ps1 imports ExcelWriter alone; the DR-008 sanitizer lives in
        # Helpers.psm1, so without a dependency guard every Export-Excel call site
        # would throw CommandNotFound in the standalone regeneration path. Spawn a
        # clean pwsh so the parent test session's Helpers import cannot mask it.
        # Probe resolution from INSIDE ExcelWriter's module scope -- that is where the
        # sanitized Export-Excel call sites execute, and where the nested Helpers
        # import (deliberately not -Global) makes the command visible.
        $modPath = (Resolve-Path "$PSScriptRoot\..\modules\ExcelWriter.psm1").Path
        $probe = pwsh -NoProfile -NonInteractive -Command "Import-Module '$modPath' -Force -DisableNameChecking -WarningAction SilentlyContinue; & (Get-Module ExcelWriter) { [bool](Get-Command ConvertTo-XlsxSafeRows -ErrorAction SilentlyContinue) }"
        $probe | Should -Contain 'True'
    }
}

Describe 'Assessments pivot blanks money for non-savings-route categories (PR A item 23)' -Skip:(-not $script:hasImportExcel) {
    # A category whose primary (first) tag routes 'compliance' or 'info' (TagDisplay.psm1
    # RouteMap) structurally books no money of its own -- the pivot previously summed member
    # rows' 'Estimated Annual Savings (EUR)' regardless, presenting OTHER findings' money as
    # this category's own (the real Stale Sign-In 414,12 / Security Gap 2.609,76 class on the
    # shipped reference run). This blanks the cell for those categories, except the deliberate
    # COPILOT_WATCHLIST carve-out (advisory display precedent, PR #31), which keeps its figure.
    BeforeAll {
        # Shared column/row lookup helper -- raw EPPlus (not Import-Excel) so a blank cell
        # can be distinguished from a coerced 0 (self-review requirement: genuinely null,
        # not "" or 0). Defined in BeforeAll (not directly in the Describe body) so it is
        # available in the Run phase inside every It block below -- Pester's Discovery
        # phase (where bare Describe-body code executes) does not carry function
        # definitions forward into Run-phase It blocks.
        function Get-XlCellForCategory {
            param($Worksheet, [string]$Category, [string]$Header)
            $headerColIdx = 1..$Worksheet.Dimension.End.Column | Where-Object { $Worksheet.Cells[1, $_].Text -eq $Header }
            $catColIdx    = 1..$Worksheet.Dimension.End.Column | Where-Object { $Worksheet.Cells[1, $_].Text -eq 'Assessment Category' }
            $rowIdx = 2..$Worksheet.Dimension.End.Row | Where-Object { $Worksheet.Cells[$_, $catColIdx].Text -eq $Category }
            if (-not $rowIdx) { return $null }
            $range = $Worksheet.Cells[$rowIdx, $headerColIdx]
            # Returns a plain wrapper object -- NEVER the raw EPPlus ExcelRange -- because
            # OfficeOpenXml.ExcelRange implements IEnumerable/ICollection and reports Count=0 /
            # enumerates to zero items for a genuinely blank cell (no stored value, exactly the
            # case this Describe block exists to test). That makes both PowerShell's own
            # pipeline unwrapping AND Pester's `Should -Not -BeNullOrEmpty` read a real, found
            # row as "empty" -- confirmed via a standalone probe: `$range | Should -Not
            # -BeNullOrEmpty` fails on a blank cell even though `$null -eq $range` is genuinely
            # False. A plain PSCustomObject has no Count/enumeration semantics, so it carries
            # only true null-vs-found ambiguity, which is what these tests actually assert on.
            return [PSCustomObject]@{ Value = $range.Value; Text = $range.Text }
        }

        $ctxStale = New-MinimalUserContext -UPN 'stale@contoso.com' -AnnualCost 1000.00 -MonthlyCost 83.33
        $recStale = [Recommendation]::new()
        $recStale.Tag = 'STALE_SIGNIN'
        $recStale.Text = 'STALE_SIGNIN - sign-in record is stale'
        $recStale.Category = 'Stale Sign-In'
        $recStale.Savings = 414.12d
        $recStale.Tier = 2
        $recStale.Priority = 45
        $recStale.Confidence = 'Review'
        $staleRow = Build-UserRow -Context $ctxStale -Recommendations @($recStale) -PrimaryCategory 'Stale Sign-In' -SkuInventoryData (New-MinimalSkuInventoryData)

        $ctxDormant = New-MinimalUserContext -UPN 'dormant@contoso.com' -AnnualCost 300.00 -MonthlyCost 25.00
        $recDormant = [Recommendation]::new()
        $recDormant.Tag = 'DORMANT'
        $recDormant.Text = 'DORMANT - no sign-in beyond threshold'
        $recDormant.Category = 'Dormant'
        $recDormant.Savings = 104.4d
        $recDormant.Tier = 1
        $recDormant.Priority = 40
        $recDormant.Confidence = 'High'
        $dormantRow = Build-UserRow -Context $ctxDormant -Recommendations @($recDormant) -PrimaryCategory 'Dormant' -SkuInventoryData (New-MinimalSkuInventoryData)

        $ctxWatch = New-MinimalUserContext -UPN 'watch@contoso.com' -AnnualCost 500.00 -MonthlyCost 41.67
        $recWatch = [Recommendation]::new()
        $recWatch.Tag = 'COPILOT_WATCHLIST'
        $recWatch.Text = 'COPILOT_WATCHLIST - active Copilot license, at-risk spend'
        $recWatch.Category = 'Copilot Watchlist'
        $recWatch.Savings = 250.00
        $recWatch.Tier = 2
        $recWatch.Priority = 100
        $recWatch.Confidence = 'Medium'
        $watchRow = Build-UserRow -Context $ctxWatch -Recommendations @($recWatch) -PrimaryCategory 'Copilot Watchlist' -SkuInventoryData (New-MinimalSkuInventoryData)

        $summaryRows = @(
            [PSCustomObject]@{ Tier = 'Overview'; Category = 'Total Annual M365 Spend'; Users = ''; 'Annual Amount (EUR)' = 1800; 'Pct of Spend' = '' }
            [PSCustomObject]@{ Tier = 'Overview'; Category = 'Estimated Optimization Potential'; Users = ''; 'Annual Amount (EUR)' = 768.52; 'Pct of Spend' = '' }
        )
        $outFolder = Join-Path $TestDrive 'xlsx-pivot-route-test'
        New-Item -Path $outFolder -ItemType Directory -Force | Out-Null
        $script:xlOut = Export-LicenseOptimizationXlsx -UserRows @($staleRow, $dormantRow, $watchRow) -SummaryRows $summaryRows `
            -OutputFolder $outFolder -Timestamp '20260725_000000'
    }

    It 'Blanks the savings cell for Stale Sign-In (STALE_SIGNIN routes info)' {
        $pkg = Open-ExcelPackage -Path $script:xlOut
        $ws = $pkg.Workbook.Worksheets['Assessments']
        $cell = Get-XlCellForCategory -Worksheet $ws -Category 'Stale Sign-In' -Header 'Estimated Annual Savings (EUR)'
        $cell | Should -Not -BeNullOrEmpty -Because 'the Stale Sign-In pivot row must exist'
        $cell.Value | Should -BeNullOrEmpty -Because 'a category routing info must not display another finding''s money as its own'
        $cell.Text | Should -BeNullOrEmpty -Because 'a blank cell must render as blank, not a coerced 0,00'
        $pkg.Dispose()
    }

    It 'Keeps the real figure for Dormant (a genuine savings-route category), unchanged' {
        $pkg = Open-ExcelPackage -Path $script:xlOut
        $ws = $pkg.Workbook.Worksheets['Assessments']
        $cell = Get-XlCellForCategory -Worksheet $ws -Category 'Dormant' -Header 'Estimated Annual Savings (EUR)'
        $cell | Should -Not -BeNullOrEmpty -Because 'the Dormant pivot row must exist'
        [double]$cell.Value | Should -Be 104.40
        $pkg.Dispose()
    }

    It 'Keeps the figure for Copilot Watchlist despite COPILOT_WATCHLIST routing info (advisory-display carve-out, PR #31)' {
        $pkg = Open-ExcelPackage -Path $script:xlOut
        $ws = $pkg.Workbook.Worksheets['Assessments']
        $cell = Get-XlCellForCategory -Worksheet $ws -Category 'Copilot Watchlist' -Header 'Estimated Annual Savings (EUR)'
        $cell | Should -Not -BeNullOrEmpty -Because 'the Copilot Watchlist pivot row must exist'
        [double]$cell.Value | Should -Be 250.00
        $pkg.Dispose()
    }

    # ── Fix wave 1: mixed-route category (CRITICAL finding) ────────────────────
    # ScenarioEngine.psm1:154 gives a rec the scenario's static Category unless a branch
    # overrides it, so ONE Assessment Category can legitimately hold rows whose OWN first
    # tag routes DIFFERENTLY -- 'Suite Inversion' mixes E5_CONSOLIDATION (info, Savings 0)
    # rows with a SUITE_INVERSION (savings) row. The old code read only $_.Group[0]'s first
    # tag to decide the WHOLE group's route -- when the group's first row happened to be an
    # info-route row, the group blanked even though another row in the SAME group genuinely
    # earned savings. Verified on the real 20260724_215811 reference run: 'Suite Inversion'
    # has 9 rows (8 E5_CONSOLIDATION + 1 SUITE_INVERSION/86.40) and Group[0] lands on an
    # info row, hiding EUR 86.40 of real, earned savings with no warning.
    It 'Sums the real earned savings when the savings-route row is ordered AFTER info-route rows in the same category' {
        $ctxInfo = New-MinimalUserContext -UPN 'e5consolidation@contoso.com' -AnnualCost 600.00 -MonthlyCost 50.00
        $recInfo = [Recommendation]::new()
        $recInfo.Tag = 'E5_CONSOLIDATION'
        $recInfo.Text = 'E5_CONSOLIDATION - add-ons do not exceed E5 cost, single-SKU consolidation possible'
        $recInfo.Category = 'Suite Inversion'
        $recInfo.Savings = 0
        $recInfo.Tier = 2
        $recInfo.Priority = 85
        $recInfo.Confidence = 'High'
        $infoRow = Build-UserRow -Context $ctxInfo -Recommendations @($recInfo) -PrimaryCategory 'Suite Inversion' -SkuInventoryData (New-MinimalSkuInventoryData)

        $ctxSavings = New-MinimalUserContext -UPN 'suiteinversion@contoso.com' -AnnualCost 700.00 -MonthlyCost 58.33
        $recSavings = [Recommendation]::new()
        $recSavings.Tag = 'SUITE_INVERSION'
        $recSavings.Text = 'SUITE_INVERSION - E3 + qualifying add-ons exceed E5 cost'
        $recSavings.Category = 'Suite Inversion'
        $recSavings.Savings = 86.4d
        $recSavings.Tier = 2
        $recSavings.Priority = 85
        $recSavings.Confidence = 'High'
        $savingsRow = Build-UserRow -Context $ctxSavings -Recommendations @($recSavings) -PrimaryCategory 'Suite Inversion' -SkuInventoryData (New-MinimalSkuInventoryData)

        $summaryRows = @(
            [PSCustomObject]@{ Tier = 'Overview'; Category = 'Total Annual M365 Spend'; Users = ''; 'Annual Amount (EUR)' = 1300; 'Pct of Spend' = '' }
            [PSCustomObject]@{ Tier = 'Overview'; Category = 'Estimated Optimization Potential'; Users = ''; 'Annual Amount (EUR)' = 86.40; 'Pct of Spend' = '' }
        )
        $outFolder = Join-Path $TestDrive 'xlsx-mixed-route-order1-test'
        New-Item -Path $outFolder -ItemType Directory -Force | Out-Null
        # Info-route row FIRST, savings-route row SECOND -- exactly the ordering that broke
        # the old $_.Group[0]-only code (Group[0] would be the info row).
        $xlOut = Export-LicenseOptimizationXlsx -UserRows @($infoRow, $savingsRow) -SummaryRows $summaryRows `
            -OutputFolder $outFolder -Timestamp '20260725_000002'

        $pkg = Open-ExcelPackage -Path $xlOut
        $ws = $pkg.Workbook.Worksheets['Assessments']
        $cell = Get-XlCellForCategory -Worksheet $ws -Category 'Suite Inversion' -Header 'Estimated Annual Savings (EUR)'
        $cell | Should -Not -BeNullOrEmpty -Because 'the Suite Inversion pivot row must exist'
        $cell.Value | Should -Not -BeNullOrEmpty -Because 'the group has ONE row that genuinely earns savings -- the cell must not go blank just because another row in the same group routes info'
        [double]$cell.Value | Should -Be 86.40
        $pkg.Dispose()
    }

    It 'Produces the identical 86.40 total when the savings-route row is ordered FIRST (order-independence proof)' {
        $ctxInfo = New-MinimalUserContext -UPN 'e5consolidation2@contoso.com' -AnnualCost 600.00 -MonthlyCost 50.00
        $recInfo = [Recommendation]::new()
        $recInfo.Tag = 'E5_CONSOLIDATION'
        $recInfo.Text = 'E5_CONSOLIDATION - add-ons do not exceed E5 cost, single-SKU consolidation possible'
        $recInfo.Category = 'Suite Inversion'
        $recInfo.Savings = 0
        $recInfo.Tier = 2
        $recInfo.Priority = 85
        $recInfo.Confidence = 'High'
        $infoRow = Build-UserRow -Context $ctxInfo -Recommendations @($recInfo) -PrimaryCategory 'Suite Inversion' -SkuInventoryData (New-MinimalSkuInventoryData)

        $ctxSavings = New-MinimalUserContext -UPN 'suiteinversion2@contoso.com' -AnnualCost 700.00 -MonthlyCost 58.33
        $recSavings = [Recommendation]::new()
        $recSavings.Tag = 'SUITE_INVERSION'
        $recSavings.Text = 'SUITE_INVERSION - E3 + qualifying add-ons exceed E5 cost'
        $recSavings.Category = 'Suite Inversion'
        $recSavings.Savings = 86.4d
        $recSavings.Tier = 2
        $recSavings.Priority = 85
        $recSavings.Confidence = 'High'
        $savingsRow = Build-UserRow -Context $ctxSavings -Recommendations @($recSavings) -PrimaryCategory 'Suite Inversion' -SkuInventoryData (New-MinimalSkuInventoryData)

        $summaryRows = @(
            [PSCustomObject]@{ Tier = 'Overview'; Category = 'Total Annual M365 Spend'; Users = ''; 'Annual Amount (EUR)' = 1300; 'Pct of Spend' = '' }
            [PSCustomObject]@{ Tier = 'Overview'; Category = 'Estimated Optimization Potential'; Users = ''; 'Annual Amount (EUR)' = 86.40; 'Pct of Spend' = '' }
        )
        $outFolder = Join-Path $TestDrive 'xlsx-mixed-route-order2-test'
        New-Item -Path $outFolder -ItemType Directory -Force | Out-Null
        # Savings-route row FIRST this time -- the result must not depend on row order.
        $xlOut = Export-LicenseOptimizationXlsx -UserRows @($savingsRow, $infoRow) -SummaryRows $summaryRows `
            -OutputFolder $outFolder -Timestamp '20260725_000003'

        $pkg = Open-ExcelPackage -Path $xlOut
        $ws = $pkg.Workbook.Worksheets['Assessments']
        $cell = Get-XlCellForCategory -Worksheet $ws -Category 'Suite Inversion' -Header 'Estimated Annual Savings (EUR)'
        $cell | Should -Not -BeNullOrEmpty -Because 'the Suite Inversion pivot row must exist'
        [double]$cell.Value | Should -Be 86.40
        $pkg.Dispose()
    }

    # ── Fix wave 2: fail-open regression tests (Finding 2) ──────────────────────
    # These three fail-open paths were verified only by an ad-hoc dev script during Fix
    # wave 2's development and never committed. Fail-open is the requirement here: when
    # the per-row first-tag read cannot classify a row (missing property / empty value /
    # a tag RouteMap doesn't know about), the category must still SHOW its real, earned
    # money -- a false positive on the route gate is worse than an occasional false
    # negative (over-broad display), since hiding real money from the customer is the
    # one outcome this whole pivot must never produce.
    It 'Shows the real savings figure when a row is entirely missing the All Tags property (fail-open)' {
        $ctx = New-MinimalUserContext -UPN 'notagsprop@contoso.com' -AnnualCost 900.00 -MonthlyCost 75.00
        $rec = [Recommendation]::new()
        $rec.Tag = 'DORMANT'
        $rec.Text = 'DORMANT - no sign-in beyond threshold'
        $rec.Category = 'Dormant'
        $rec.Savings = 900.00
        $rec.Tier = 1
        $rec.Priority = 40
        $rec.Confidence = 'High'
        $row = Build-UserRow -Context $ctx -Recommendations @($rec) -PrimaryCategory 'Dormant' -SkuInventoryData (New-MinimalSkuInventoryData)
        # Simulates a trimmed/legacy CSV that never had the column at all -- PSObject.Properties
        # is the only way to actually remove a NoteProperty, not just blank its value.
        $row.PSObject.Properties.Remove('All Tags')

        $summaryRows = @(
            [PSCustomObject]@{ Tier = 'Overview'; Category = 'Total Annual M365 Spend'; Users = ''; 'Annual Amount (EUR)' = 900; 'Pct of Spend' = '' }
            [PSCustomObject]@{ Tier = 'Overview'; Category = 'Estimated Optimization Potential'; Users = ''; 'Annual Amount (EUR)' = 900; 'Pct of Spend' = '' }
        )
        $outFolder = Join-Path $TestDrive 'xlsx-failopen-noprop-test'
        New-Item -Path $outFolder -ItemType Directory -Force | Out-Null
        $xlOut = Export-LicenseOptimizationXlsx -UserRows @($row) -SummaryRows $summaryRows `
            -OutputFolder $outFolder -Timestamp '20260725_000004'

        $pkg = Open-ExcelPackage -Path $xlOut
        $ws = $pkg.Workbook.Worksheets['Assessments']
        $cell = Get-XlCellForCategory -Worksheet $ws -Category 'Dormant' -Header 'Estimated Annual Savings (EUR)'
        $cell | Should -Not -BeNullOrEmpty -Because 'the Dormant pivot row must exist'
        [double]$cell.Value | Should -Be 900.00 -Because 'a row missing the All Tags property entirely must fail OPEN and still show its real money, never hide it'
        $pkg.Dispose()
    }

    It 'Shows the real savings figure when All Tags is present but empty (fail-open)' {
        $ctx = New-MinimalUserContext -UPN 'emptytags@contoso.com' -AnnualCost 725.00 -MonthlyCost 60.42
        $rec = [Recommendation]::new()
        $rec.Tag = 'DORMANT'
        $rec.Text = 'DORMANT - no sign-in beyond threshold'
        $rec.Category = 'Dormant'
        $rec.Savings = 725.00
        $rec.Tier = 1
        $rec.Priority = 40
        $rec.Confidence = 'High'
        $row = Build-UserRow -Context $ctx -Recommendations @($rec) -PrimaryCategory 'Dormant' -SkuInventoryData (New-MinimalSkuInventoryData)
        $row.'All Tags' = ''

        $summaryRows = @(
            [PSCustomObject]@{ Tier = 'Overview'; Category = 'Total Annual M365 Spend'; Users = ''; 'Annual Amount (EUR)' = 725; 'Pct of Spend' = '' }
            [PSCustomObject]@{ Tier = 'Overview'; Category = 'Estimated Optimization Potential'; Users = ''; 'Annual Amount (EUR)' = 725; 'Pct of Spend' = '' }
        )
        $outFolder = Join-Path $TestDrive 'xlsx-failopen-emptytags-test'
        New-Item -Path $outFolder -ItemType Directory -Force | Out-Null
        $xlOut = Export-LicenseOptimizationXlsx -UserRows @($row) -SummaryRows $summaryRows `
            -OutputFolder $outFolder -Timestamp '20260725_000005'

        $pkg = Open-ExcelPackage -Path $xlOut
        $ws = $pkg.Workbook.Worksheets['Assessments']
        $cell = Get-XlCellForCategory -Worksheet $ws -Category 'Dormant' -Header 'Estimated Annual Savings (EUR)'
        $cell | Should -Not -BeNullOrEmpty -Because 'the Dormant pivot row must exist'
        [double]$cell.Value | Should -Be 725.00 -Because 'an empty All Tags value must fail OPEN and still show its real money, never hide it'
        $pkg.Dispose()
    }

    It 'Shows the real savings figure when the first tag is not a RouteMap key (fail-open)' {
        $ctx = New-MinimalUserContext -UPN 'unknowntag@contoso.com' -AnnualCost 640.00 -MonthlyCost 53.33
        $rec = [Recommendation]::new()
        $rec.Tag = 'DORMANT'
        $rec.Text = 'DORMANT - no sign-in beyond threshold'
        $rec.Category = 'Dormant'
        $rec.Savings = 640.00
        $rec.Tier = 1
        $rec.Priority = 40
        $rec.Confidence = 'High'
        $row = Build-UserRow -Context $ctx -Recommendations @($rec) -PrimaryCategory 'Dormant' -SkuInventoryData (New-MinimalSkuInventoryData)
        # A tag deliberately absent from TagDisplay.psm1's RouteMap (never expected once
        # TagDisplay.Tests.ps1's own lockstep guard is honored, but not this module's contract
        # to enforce) -- the read must default to 'savings', not silently hide the money.
        $row.'All Tags' = 'NOT_A_REAL_ROUTEMAP_TAG'

        $summaryRows = @(
            [PSCustomObject]@{ Tier = 'Overview'; Category = 'Total Annual M365 Spend'; Users = ''; 'Annual Amount (EUR)' = 640; 'Pct of Spend' = '' }
            [PSCustomObject]@{ Tier = 'Overview'; Category = 'Estimated Optimization Potential'; Users = ''; 'Annual Amount (EUR)' = 640; 'Pct of Spend' = '' }
        )
        $outFolder = Join-Path $TestDrive 'xlsx-failopen-unknowntag-test'
        New-Item -Path $outFolder -ItemType Directory -Force | Out-Null
        $xlOut = Export-LicenseOptimizationXlsx -UserRows @($row) -SummaryRows $summaryRows `
            -OutputFolder $outFolder -Timestamp '20260725_000006'

        $pkg = Open-ExcelPackage -Path $xlOut
        $ws = $pkg.Workbook.Worksheets['Assessments']
        $cell = Get-XlCellForCategory -Worksheet $ws -Category 'Dormant' -Header 'Estimated Annual Savings (EUR)'
        $cell | Should -Not -BeNullOrEmpty -Because 'the Dormant pivot row must exist'
        [double]$cell.Value | Should -Be 640.00 -Because 'a first tag absent from RouteMap must fail OPEN and still show its real money, never hide it'
        $pkg.Dispose()
    }
}

Describe 'Savings Breakdown column excluded from the customer workbook (FIX 1, whole-branch review)' -Skip:(-not $script:hasImportExcel) {
    # Column 98 'Savings Breakdown' (OutputWriter.psm1) carries RAW per-assessment TAG=amount
    # figures -- pre-cap, pre-Tier-1-supersede -- so it does not reconcile with 'Estimated
    # Annual Savings (EUR)' displayed next to it. Reproduces the exact concrete failure named
    # in the review: a DORMANT (Tier 1, 104.40) + INACTIVE_ADDON (Tier 2, 27.72) user shows
    # 'Estimated Annual Savings (EUR)' = 104.40 (Tier-1 MAX-supersede -- OutputWriter.psm1
    # :126-129, a full removal REPLACES a co-fired Tier-2 delta, never adds to it) while the
    # raw breakdown sums to 132.12 -- the exact divergence this column must not surface next
    # to in a customer-facing workbook.
    BeforeAll {
        $ctx = New-MinimalUserContext -UPN 'dual@contoso.com' -AnnualCost 200.00 -MonthlyCost 16.67

        $recDormant = [Recommendation]::new()
        $recDormant.Tag = 'DORMANT'
        $recDormant.Text = 'DORMANT - no sign-in beyond threshold'
        $recDormant.Category = 'Dormant'
        $recDormant.Savings = 104.4d
        $recDormant.Tier = 1
        $recDormant.Priority = 40
        $recDormant.Confidence = 'High'

        $recAddon = [Recommendation]::new()
        $recAddon.Tag = 'INACTIVE_ADDON'
        $recAddon.Text = 'INACTIVE_ADDON - Visio unused'
        $recAddon.Category = 'Shelfware'
        $recAddon.Savings = 27.72d
        $recAddon.Tier = 2
        $recAddon.Priority = 95
        $recAddon.Confidence = 'High'

        # This is the SAME row object OutputWriter.psm1's Build-UserRow contributes to the
        # per-user CSV (Export-LicenseOptimizationCsv streams these exact objects) -- asserting
        # against it directly is equivalent to asserting against the CSV, without needing a
        # separate CSV round-trip.
        $script:userRow = Build-UserRow -Context $ctx -Recommendations @($recDormant, $recAddon) -PrimaryCategory 'Dormant' -SkuInventoryData (New-MinimalSkuInventoryData)

        $summaryRows = @(
            [PSCustomObject]@{ Tier = 'Overview'; Category = 'Total Annual M365 Spend'; Users = ''; 'Annual Amount (EUR)' = 200; 'Pct of Spend' = '' }
            [PSCustomObject]@{ Tier = 'Overview'; Category = 'Estimated Optimization Potential'; Users = ''; 'Annual Amount (EUR)' = 104.40; 'Pct of Spend' = '' }
        )
        $outFolder = Join-Path $TestDrive 'xlsx-savings-breakdown-excluded-test'
        New-Item -Path $outFolder -ItemType Directory -Force | Out-Null
        $script:xlOut = Export-LicenseOptimizationXlsx -UserRows @($script:userRow) -SummaryRows $summaryRows `
            -OutputFolder $outFolder -Timestamp '20260725_000010'
    }

    It 'The per-user CSV row (Build-UserRow''s own output) still carries the raw, non-reconciling breakdown' {
        $script:userRow.PSObject.Properties.Name | Should -Contain 'Savings Breakdown'
        $script:userRow.'Savings Breakdown' | Should -Be 'DORMANT=104.40;INACTIVE_ADDON=27.72'
        $script:userRow.'Estimated Annual Savings (EUR)' | Should -Be 104.4d -Because 'Tier-1 supersede -- the displayed figure does not sum the breakdown (132.12)'
    }

    It 'Is absent from the User Report sheet, without disturbing any other column' {
        $pkg = Open-ExcelPackage -Path $script:xlOut
        $ws = $pkg.Workbook.Worksheets['User Report']
        $headers = 1..$ws.Dimension.End.Column | ForEach-Object { $ws.Cells[1, $_].Text }
        $headers | Should -Not -Contain 'Savings Breakdown'
        $headers | Should -Contain 'Estimated Annual Savings (EUR)'
        $headers | Should -Contain 'DLP User Scope' -Because 'the column immediately before it in OutputWriter.psm1 must be unaffected'
        $pkg.Dispose()
    }

    It 'Is absent from a rebuilt category tab (Dormant)' {
        $rows = @(Import-Excel -Path $script:xlOut -WorksheetName 'Dormant')
        $rows | Should -Not -BeNullOrEmpty
        $rows[0].PSObject.Properties.Name | Should -Not -Contain 'Savings Breakdown'
    }
}

Describe 'Primary-tag derivation is a SHARED helper, not a KEEP-IN-SYNC copy (cubic PR #114 P1)' {
    <#
    modules/ExcelWriter.psm1's Assessments-pivot gate and M365-Heatmap.ps1's tile-savings
    gate used to carry hand-maintained copies of the same split/filter/trim expression,
    guarded by a "the two literals must be textually identical" test. That guard was only
    ever as good as the copies staying in one shape (they had already drifted twice -- once
    on .Trim(), once on the empty-segment filter), and it could not police the third surface
    (the inline JS twin in showTileModal()).

    Both PowerShell surfaces now call TagDisplay's Get-LoaPrimaryTag, so the duplication
    class is gone by construction. These assertions are the stronger replacement: each file
    must CALL the shared helper, and neither may re-inline its own derivation. Source-presence
    guards, matching this suite's house convention (no JS harness).
    #>
    BeforeAll {
        $script:excelWriterText = Get-Content -Raw "$PSScriptRoot\..\modules\ExcelWriter.psm1"
        $script:heatmapText     = Get-Content -Raw "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1"
        # A re-inlined derivation would split 'All Tags' locally instead of delegating.
        $script:inlineDerivationRx = '(?m)^[ \t]*\$firstTag\s*=\s*"\$\(\$rawAllTags\s*-split'
    }

    It 'modules/ExcelWriter.psm1 derives the primary tag via the shared Get-LoaPrimaryTag helper' {
        $script:excelWriterText | Should -Match '\$firstTag\s*=\s*Get-LoaPrimaryTag\s+-AllTags\s+\$rawAllTags'
    }

    It 'M365-Heatmap.ps1 derives the primary tag via the shared Get-LoaPrimaryTag helper' {
        # Display rows PR 2: the tiles resolve each row's route once (the per-row cache), against the row's own category.
        $script:heatmapText | Should -Match '\$_p\s*=\s*Get-LoaPrimaryTag\s+-AllTags\s+"\$\(\$_r\.''All Tags''\)"\s+-Category\s+"\$\(\$_r\.''Assessment Category''\)"'
    }

    It 'Neither file re-inlines its own first-tag split (the drift class the shared helper removes)' {
        $script:excelWriterText | Should -Not -Match $script:inlineDerivationRx
        $script:heatmapText     | Should -Not -Match $script:inlineDerivationRx
    }

    It 'ExcelWriter.psm1 conditionally imports TagDisplay keyed on the helper it actually calls' {
        # Keying the guard on Get-LoaTagDisplay would be satisfied by an older TagDisplay
        # already in the caller's session, leaving Get-LoaPrimaryTag undefined at Stage 6.
        $script:excelWriterText | Should -Match 'Get-Command Get-LoaPrimaryTag -ErrorAction SilentlyContinue'
    }

    It 'A STALE TagDisplay already loaded in the session is reloaded, not silently reused' {
        # Regression, live LOA run 20260726_185131. The probe above is necessary but was not
        # sufficient: `Import-Module <path>` WITHOUT -Force is a NO-OP against an
        # already-loaded module of the same name, so on a session holding a pre-change
        # TagDisplay the guard correctly detected the miss and then silently failed to fix it.
        #
        # That session state is reached by ordinary use, not by misuse: M365-Heatmap.ps1
        # (Stage 6 post-processor) imports TagDisplay IN-PROCESS and leaves it loaded,
        # so any long-lived session that ran an audit before a TagDisplay change carries the
        # old module into the next run. Stage 6 then aborted at the Get-LoaPrimaryTag call --
        # taking the Assessments, Intensity Analysis and Executive Summary sheets plus every
        # downstream deliverable with it, since all of them are produced after that line.
        #
        # Clean pwsh: the parent test session imports the CURRENT TagDisplay, which would mask
        # the whole failure mode. Probe from inside ExcelWriter's module scope -- that is where
        # the pivot's call site executes.
        $modDir = (Resolve-Path "$PSScriptRoot\..\modules").Path
        $childPath = Join-Path ([System.IO.Path]::GetTempPath()) ("loa-stale-tagdisplay-{0}.ps1" -f [guid]::NewGuid().ToString('N').Substring(0, 8))
        $childBody = @'
$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('loa-stale-' + [guid]::NewGuid().ToString('N').Substring(0,8))
New-Item -ItemType Directory -Path $tmp | Out-Null
Copy-Item (Join-Path '__MODDIR__' '*.psm1') $tmp
# 1. the session already holds a TagDisplay predating Get-LoaPrimaryTag
Set-Content -Path (Join-Path $tmp 'TagDisplay.psm1') -Encoding UTF8 -Value @(
    'function Get-LoaTagDisplay { @{ DisplayMap = @{}; RouteMap = @{} } }'
    'Export-ModuleMember -Function Get-LoaTagDisplay'
)
Import-Module (Join-Path $tmp 'TagDisplay.psm1') -Force -WarningAction SilentlyContinue
# 2. the current TagDisplay lands on disk (git pull / edit between runs)
Copy-Item (Join-Path '__MODDIR__' 'TagDisplay.psm1') (Join-Path $tmp 'TagDisplay.psm1') -Force
# 3. the next run re-imports ExcelWriter and its dependency guard fires
Import-Module (Join-Path $tmp 'ExcelWriter.psm1') -Force -DisableNameChecking -WarningAction SilentlyContinue
& (Get-Module ExcelWriter) { [bool](Get-Command Get-LoaPrimaryTag -ErrorAction SilentlyContinue) }
Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
'@
        Set-Content -Path $childPath -Value $childBody.Replace('__MODDIR__', $modDir) -Encoding UTF8
        try {
            $probe = pwsh -NoProfile -NonInteractive -File $childPath
            $probe | Should -Contain 'True'
        } finally {
            Remove-Item $childPath -Force -ErrorAction SilentlyContinue
        }
    }

    It 'The heatmap JS twin mirrors the skip from the same injected never-primary set' {
        # showTileModal()'s routeOf() cannot call PowerShell, so it consumes the same set via
        # TAG_NEVER_PRIMARY_WITH_PEERS -- injected from TagDisplay's NeverPrimaryWithPeers.
        $script:heatmapText | Should -Match 'const TAG_NEVER_PRIMARY_WITH_PEERS\s*='
        $script:heatmapText | Should -Match '\$jsNeverPrimaryTags\s*=\s*To-JsonString\s+@\(\$_td\.NeverPrimaryWithPeers\)'
        $script:heatmapText | Should -Match 'NEVER_PRIMARY_UC\.indexOf\(t\)\s*===\s*-1'
    }
}

Describe 'Assessments pivot credits savings the row''s PRIMARY finding earned (cubic PR #114 P1)' -Skip:(-not $script:hasImportExcel) {
    <#
    'All Tags'[0] is only a PROXY for the primary (winning) tag. 030-NeverSignedIn emits
    ONBOARDING_WATCH at Priority 9999 from FILE position 030, so it leads 'All Tags' while a
    later, lower-Priority finding owns the row's actual primary category -- and 15
    savings-booking scenarios (070/230/240/210/100/125/135/150/160/175/215/232/025/026/080)
    carry no ONBOARDING_WATCH deference. Gating on the leading tag applied ONBOARDING_WATCH's
    'info' route and BLANKED real, earned savings.

    Reachability was proven end-to-end through the real scenario chain before this test was
    written: a 33-day-old never-signed-in account holding SPE_E3 + UNIVERSAL_PRINT (a
    suite-covered standalone) fires ONBOARDING_WATCH (9999) then DUPLICATE (70), yielding
    All Tags 'ONBOARDING_WATCH; DUPLICATE', Assessment Category 'Duplicate Coverage',
    Savings EUR 271.80 -- which the pivot blanked.
    #>
    BeforeAll {
        function Get-PivotSavingsCell {
            param($Worksheet, [string]$Category)
            $headerColIdx = 1..$Worksheet.Dimension.End.Column | Where-Object { $Worksheet.Cells[1, $_].Text -eq 'Estimated Annual Savings (EUR)' }
            $catColIdx    = 1..$Worksheet.Dimension.End.Column | Where-Object { $Worksheet.Cells[1, $_].Text -eq 'Assessment Category' }
            $rowIdx = 2..$Worksheet.Dimension.End.Row | Where-Object { $Worksheet.Cells[$_, $catColIdx].Text -eq $Category }
            if (-not $rowIdx) { return $null }
            $range = $Worksheet.Cells[$rowIdx, $headerColIdx]
            # Plain wrapper, never the raw EPPlus ExcelRange -- see the sibling Describe's note
            # (a blank cell's range reports Count=0 and reads as "empty" to Pester).
            return [PSCustomObject]@{ Value = $range.Value; Text = $range.Text }
        }

        # REQUIREMENT 1 -- primary finding earns the money: must contribute.
        $ctxOnb = New-MinimalUserContext -UPN 'newhire@contoso.com' -AnnualCost 703.80 -MonthlyCost 58.65
        $recWatch = [Recommendation]::new()
        $recWatch.Tag = 'ONBOARDING_WATCH'; $recWatch.Category = 'Onboarding Watch'
        $recWatch.Text = 'Account was created 33 days ago and has not signed in yet.'
        $recWatch.Savings = 0; $recWatch.Tier = 2; $recWatch.Priority = 9999; $recWatch.Confidence = 'Review'
        $recDup = [Recommendation]::new()
        $recDup.Tag = 'DUPLICATE'; $recDup.Category = 'Duplicate Coverage'
        $recDup.Text = 'Standalone Universal Print is already included in Microsoft 365 E3.'
        $recDup.Savings = 271.8d; $recDup.Tier = 2; $recDup.Priority = 70; $recDup.Confidence = 'High'
        # Emission order is scenario file order: 030 before 070.
        $onbRow = Build-UserRow -Context $ctxOnb -Recommendations @($recWatch, $recDup) -PrimaryCategory 'Duplicate Coverage' -SkuInventoryData (New-MinimalSkuInventoryData)

        # REQUIREMENT 2 -- primary books nothing, money is a co-fired finding's: must stay blank.
        # This is exactly what "use the earning tag from Savings Breakdown" would have broken.
        $ctxSt = New-MinimalUserContext -UPN 'stale2@contoso.com' -AnnualCost 900.00 -MonthlyCost 75.00
        $recSt = [Recommendation]::new()
        $recSt.Tag = 'STALE_SIGNIN'; $recSt.Category = 'Stale Sign-In'
        $recSt.Text = 'No interactive sign-in, however workload activity was detected.'
        $recSt.Savings = 0; $recSt.Tier = 2; $recSt.Priority = 45; $recSt.Confidence = 'Review'
        $recAddon = [Recommendation]::new()
        $recAddon.Tag = 'INACTIVE_ADDON'; $recAddon.Category = 'Shelfware'
        $recAddon.Text = 'Audio Conferencing add-on shows no dial-in activity.'
        $recAddon.Savings = 27.72d; $recAddon.Tier = 2; $recAddon.Priority = 95; $recAddon.Confidence = 'Medium'
        $staleRow = Build-UserRow -Context $ctxSt -Recommendations @($recSt, $recAddon) -PrimaryCategory 'Stale Sign-In' -SkuInventoryData (New-MinimalSkuInventoryData)

        # Control -- a lone ONBOARDING_WATCH row is genuinely an Onboarding Watch row.
        $ctxLone = New-MinimalUserContext -UPN 'lonewatch@contoso.com' -AnnualCost 400.00 -MonthlyCost 33.33
        $recLone = [Recommendation]::new()
        $recLone.Tag = 'ONBOARDING_WATCH'; $recLone.Category = 'Onboarding Watch'
        $recLone.Text = 'Account was created 41 days ago and has not signed in yet.'
        $recLone.Savings = 0; $recLone.Tier = 2; $recLone.Priority = 9999; $recLone.Confidence = 'Review'
        $loneRow = Build-UserRow -Context $ctxLone -Recommendations @($recLone) -PrimaryCategory 'Onboarding Watch' -SkuInventoryData (New-MinimalSkuInventoryData)

        $summaryRows = @(
            [PSCustomObject]@{ Tier = 'Overview'; Category = 'Total Annual M365 Spend'; Users = ''; 'Annual Amount (EUR)' = 2003.80; 'Pct of Spend' = '' }
        )
        $outFolder = Join-Path $TestDrive 'xlsx-primary-tag'
        New-Item -Path $outFolder -ItemType Directory -Force | Out-Null
        $script:xlPrimary = Export-LicenseOptimizationXlsx -UserRows @($onbRow, $staleRow, $loneRow) -SummaryRows $summaryRows -OutputFolder $outFolder -Timestamp '20260726_000000'

        # REQUIREMENT 3 -- a legacy CSV predating column 98 'Savings Breakdown'.
        $legacyOnb   = $onbRow.PSObject.Copy();   $legacyOnb.PSObject.Properties.Remove('Savings Breakdown')
        $legacyStale = $staleRow.PSObject.Copy(); $legacyStale.PSObject.Properties.Remove('Savings Breakdown')
        $legacyFolder = Join-Path $TestDrive 'xlsx-primary-tag-legacy'
        New-Item -Path $legacyFolder -ItemType Directory -Force | Out-Null
        $script:xlLegacy = Export-LicenseOptimizationXlsx -UserRows @($legacyOnb, $legacyStale) -SummaryRows $summaryRows -OutputFolder $legacyFolder -Timestamp '20260726_000001'
    }

    It 'REQUIREMENT 1: credits EUR 271.80 to Duplicate Coverage when ONBOARDING_WATCH merely leads All Tags' {
        $pkg = Open-ExcelPackage -Path $script:xlPrimary
        $ws = $pkg.Workbook.Worksheets['Assessments']
        $cell = Get-PivotSavingsCell -Worksheet $ws -Category 'Duplicate Coverage'
        $cell | Should -Not -BeNullOrEmpty -Because 'the Duplicate Coverage pivot row must exist'
        [double]$cell.Value | Should -Be 271.80 -Because 'DUPLICATE (Priority 70) is the row''s primary finding and genuinely earned this money'
        $pkg.Dispose()
    }

    It 'REQUIREMENT 2: still blanks Stale Sign-In whose money comes only from a co-fired INACTIVE_ADDON' {
        $pkg = Open-ExcelPackage -Path $script:xlPrimary
        $ws = $pkg.Workbook.Worksheets['Assessments']
        $cell = Get-PivotSavingsCell -Worksheet $ws -Category 'Stale Sign-In'
        $cell | Should -Not -BeNullOrEmpty -Because 'the Stale Sign-In pivot row must exist'
        $cell.Value | Should -BeNullOrEmpty -Because 'STALE_SIGNIN (45) outranks INACTIVE_ADDON (95), so this row''s primary books nothing -- crediting the earning tag here is the defect PR #114 removes'
        $cell.Text  | Should -BeNullOrEmpty -Because 'a blank cell must render as blank, not a coerced 0,00'
        $pkg.Dispose()
    }

    It 'A lone ONBOARDING_WATCH row still classifies under its own info route (blank, not a false figure)' {
        $pkg = Open-ExcelPackage -Path $script:xlPrimary
        $ws = $pkg.Workbook.Worksheets['Assessments']
        $cell = Get-PivotSavingsCell -Worksheet $ws -Category 'Onboarding Watch'
        $cell | Should -Not -BeNullOrEmpty
        $cell.Value | Should -BeNullOrEmpty
        $pkg.Dispose()
    }

    It 'REQUIREMENT 3: a legacy CSV with no ''Savings Breakdown'' column behaves identically' {
        # The fix reads only 'All Tags', so a pre-column-98 report gets the same answers.
        $pkg = Open-ExcelPackage -Path $script:xlLegacy
        $ws = $pkg.Workbook.Worksheets['Assessments']
        $dup   = Get-PivotSavingsCell -Worksheet $ws -Category 'Duplicate Coverage'
        $stale = Get-PivotSavingsCell -Worksheet $ws -Category 'Stale Sign-In'
        [double]$dup.Value  | Should -Be 271.80
        $stale.Value        | Should -BeNullOrEmpty
        $pkg.Dispose()
    }
}

Describe 'Export-LicenseOptimizationXlsx Executive Summary -- the headline cell carries the Teams Rooms amount (2026-10-11)' -Skip:(-not $script:hasImportExcel) {
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\SummaryEngine.psm1" -Force -DisableNameChecking
        $null = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue 6> $null

        $ctx = New-MinimalUserContext
        $rec = [Recommendation]::new()
        $rec.Tag = 'DORMANT'
        $rec.Text = 'DORMANT - no sign-in beyond threshold'
        $rec.Category = 'Dormant'
        $rec.Savings = 100.00
        $rec.Tier = 1
        $rec.Priority = 40
        $rec.Confidence = 'High'
        $script:rmUserRow = Build-UserRow -Context $ctx -Recommendations @($rec) -PrimaryCategory 'Dormant' -SkuInventoryData (New-MinimalSkuInventoryData)

        # Three Teams Rooms Pro rooms, fully assigned (no unassigned-seat pool of their own), no Basic room.
        $script:rmRoomsSku = [PSCustomObject]@{
            SkuPartNumber = 'Microsoft_Teams_Rooms_Pro'; ConsumedUnits = 3; CapabilityStatus = 'Enabled'; AppliesTo = 'User'
            PrepaidUnits = [PSCustomObject]@{ Enabled = 3; Warning = 0; Suspended = 0 }
        }

        # The workbook's B6 cell, read back after a real export of a summary built by the real Build-ExecutiveSummary.
        function script:Get-RmHeadlineCell {
            param([array]$SubscribedSkus, [string]$Folder)
            $summary = Build-ExecutiveSummary -UserRows @($script:rmUserRow) -SkuInventoryData @{} -SubscribedSkus $SubscribedSkus
            New-Item -Path $Folder -ItemType Directory -Force | Out-Null
            $xl = Export-LicenseOptimizationXlsx -UserRows @($script:rmUserRow) -SummaryRows $summary -OutputFolder $Folder -Timestamp '20261011_000000'
            $pkg = Open-ExcelPackage -Path $xl
            try {
                $ws = $pkg.Workbook.Worksheets['Executive Summary']
                return @{ Label = $ws.Cells['A6'].Text; Value = [math]::Round([decimal]$ws.Cells['B6'].Value, 2) }
            } finally { $pkg.Dispose() }
        }
    }

    It 'B6 (Estimated Optimization Potential) includes the Rooms figure: the user row plus 3 x 34.70 x 12' {
        $userSavings = [decimal]$script:rmUserRow.'Estimated Annual Savings (EUR)'
        $userSavings | Should -BeGreaterThan 0 -Because 'non-vacuity: the user row books money, so the cell is a sum of two terms'
        $cell = Get-RmHeadlineCell -SubscribedSkus @($script:rmRoomsSku) -Folder (Join-Path $TestDrive 'xlsx-rooms-with')
        $cell.Label | Should -Be 'Estimated Optimization Potential'
        $cell.Value | Should -Be ($userSavings + 1249.2d)
    }

    It 'CONTROL: the same user row with no Rooms subscription leaves B6 at the user savings alone' {
        $userSavings = [decimal]$script:rmUserRow.'Estimated Annual Savings (EUR)'
        $cell = Get-RmHeadlineCell -SubscribedSkus @() -Folder (Join-Path $TestDrive 'xlsx-rooms-without')
        $cell.Value | Should -Be $userSavings
    }
}

# Spend counted, not assessed (owner decision 2026-10-12): the executive summary carries a new Tier, 'Spend', and the user report a new
# column, 'Unassessed Licence Cost (EUR)'. The workbook copies exec rows as they are and formats cost columns by header name.
Describe 'Export-LicenseOptimizationXlsx -- the Spend tier and the Unassessed Licence Cost column (2026-10-12)' -Skip:(-not $script:hasImportExcel) {
    BeforeAll {
        $ctx = New-MinimalUserContext
        $ctx.AssignedSkus = 'SPE_E3; DYN365_ENTERPRISE_SALES'
        $ctx.SkuList = @('SPE_E3', 'DYN365_ENTERPRISE_SALES')
        $ctx.AnnualCost = 476.04d
        $ctx.UnassessedAnnualCost = [decimal]1092.00
        $rec = [Recommendation]::new()
        $rec.Tag = 'DORMANT'; $rec.Text = 'DORMANT - no sign-in beyond threshold'; $rec.Category = 'Dormant'
        $rec.Savings = 100.00; $rec.Tier = 1; $rec.Priority = 40; $rec.Confidence = 'High'
        $userRow = Build-UserRow -Context $ctx -Recommendations @($rec) -PrimaryCategory 'Dormant' -SkuInventoryData (New-MinimalSkuInventoryData)
        $summaryRows = @(
            [PSCustomObject]@{ Tier = 'Overview'; Category = 'Total Annual M365 Spend'; Users = 1; 'Annual Amount (EUR)' = 14100.12; 'Pct of Spend' = '100.0%' }
            [PSCustomObject]@{ Tier = 'Spend'; Category = 'Tenant-level subscription: Dataverse Database Capacity'; Users = 20; 'Annual Amount (EUR)' = 8328.00; 'Pct of Spend' = '59.1%' }
            [PSCustomObject]@{ Tier = 'Spend'; Category = 'Tenant-level subscription: Dataverse Log Capacity (no list price)'; Users = 5; 'Annual Amount (EUR)' = ''; 'Pct of Spend' = '' }
            [PSCustomObject]@{ Tier = 'Spend'; Category = 'TENANT-LEVEL SUBSCRIPTIONS TOTAL'; Users = ''; 'Annual Amount (EUR)' = 8328.00; 'Pct of Spend' = '59.1%' }
            [PSCustomObject]@{ Tier = 'Spend'; Category = 'Unassessed app licences (Dynamics 365): 1 account(s)'; Users = 1; 'Annual Amount (EUR)' = 1092.00; 'Pct of Spend' = '7.7%' }
        )
        $folder = Join-Path $TestDrive 'xlsx-spend-tier'
        New-Item -Path $folder -ItemType Directory -Force | Out-Null
        $script:xsRun = { Export-LicenseOptimizationXlsx -UserRows @($userRow) -SummaryRows $summaryRows -OutputFolder $folder -Timestamp '20261012_000000' }
        $script:xsPath = & $script:xsRun
    }

    It 'produces the workbook with an unknown Tier in the executive summary, without throwing' {
        $script:xsPath | Should -Not -BeNullOrEmpty
        Test-Path $script:xsPath | Should -BeTrue
    }

    It 'prints each Spend row as it is: the tier text, the label, the unit count, a numeric euro amount, and a blank amount for the count-only row' {
        $pkg = Open-ExcelPackage -Path $script:xsPath
        try {
            $ws = $pkg.Workbook.Worksheets['Executive Summary']
            $rows = @(9..$ws.Dimension.End.Row | Where-Object { $ws.Cells[$_, 1].Text -eq 'Spend' })
            $rows.Count | Should -Be 4
            $ws.Cells[$rows[0], 2].Text | Should -Be 'Tenant-level subscription: Dataverse Database Capacity'
            [double]$ws.Cells[$rows[0], 3].Value | Should -Be 20
            [double]$ws.Cells[$rows[0], 4].Value | Should -Be 8328.00
            $ws.Cells[$rows[0], 4].Style.Numberformat.Format | Should -Be ([char]0x20AC + '#,##0.00')
            $ws.Cells[$rows[1], 4].Text | Should -Be '' -Because 'the count-only row has no amount, and no digit-mangling invents one'
            [double]$ws.Cells[$rows[3], 4].Value | Should -Be 1092.00
            $ws.Cells[$rows[3], 5].Text | Should -Be '7.7%'
            # CONTROL: the Overview spend KPI cell is the exec row's figure.
            [double]$ws.Cells['B5'].Value | Should -Be 14100.12
        } finally { $pkg.Dispose() }
    }

    It 'the User Report carries Unassessed Licence Cost (EUR) as a euro-formatted column beside the assessable Annual License Cost' {
        $pkg = Open-ExcelPackage -Path $script:xsPath
        try {
            $ws = $pkg.Workbook.Worksheets['User Report']
            $cols = @{}
            for ($c = 1; $c -le $ws.Dimension.End.Column; $c++) { $cols[$ws.Cells[1, $c].Text] = $c }
            $cols.ContainsKey('Unassessed Licence Cost (EUR)') | Should -BeTrue
            [double]$ws.Cells[2, $cols['Unassessed Licence Cost (EUR)']].Value | Should -Be 1092.00
            $ws.Column($cols['Unassessed Licence Cost (EUR)']).Style.Numberformat.Format | Should -Be ([char]0x20AC + '#,##0.00')
            [double]$ws.Cells[2, $cols['Annual License Cost (EUR)']].Value | Should -Be 476.04 -Because 'the assessable cost is its own figure'
        } finally { $pkg.Dispose() }
    }

    It 'the User Report carries Unassessed Licence Claimed (EUR) as a euro-formatted column right after the counted Unassessed Licence Cost (EUR), and the claimed amount reaches the cell (the first fix round)' {
        $claimedRow = $userRow | Select-Object *
        $claimedRow.'Unassessed Licence Claimed (EUR)' = [decimal]1092.00
        $claimedFolder = Join-Path $TestDrive 'xlsx-claimed-column'
        New-Item -Path $claimedFolder -ItemType Directory -Force | Out-Null
        $claimedPath = Export-LicenseOptimizationXlsx -UserRows @($claimedRow) -SummaryRows $summaryRows -OutputFolder $claimedFolder -Timestamp '20261013_000000'
        $pkg = Open-ExcelPackage -Path $claimedPath
        try {
            $ws = $pkg.Workbook.Worksheets['User Report']
            $cols = @{}
            for ($c = 1; $c -le $ws.Dimension.End.Column; $c++) { $cols[$ws.Cells[1, $c].Text] = $c }
            $cols.ContainsKey('Unassessed Licence Claimed (EUR)') | Should -BeTrue
            $cols['Unassessed Licence Claimed (EUR)'] | Should -Be ($cols['Unassessed Licence Cost (EUR)'] + 1) -Because 'column 108 follows column 107'
            [double]$ws.Cells[2, $cols['Unassessed Licence Claimed (EUR)']].Value | Should -Be 1092.00
            $ws.Column($cols['Unassessed Licence Claimed (EUR)']).Style.Numberformat.Format | Should -Be ([char]0x20AC + '#,##0.00')
        } finally { $pkg.Dispose() }
        # CONTROL: the row that claimed nothing carries a 0 in the same column, in the same format
        $pkg = Open-ExcelPackage -Path $script:xsPath
        try {
            $ws = $pkg.Workbook.Worksheets['User Report']
            $cols = @{}
            for ($c = 1; $c -le $ws.Dimension.End.Column; $c++) { $cols[$ws.Cells[1, $c].Text] = $c }
            [double]$ws.Cells[2, $cols['Unassessed Licence Claimed (EUR)']].Value | Should -Be 0
            $ws.Column($cols['Unassessed Licence Claimed (EUR)']).Style.Numberformat.Format | Should -Be ([char]0x20AC + '#,##0.00')
        } finally { $pkg.Dispose() }
    }
}

# -- Display rows PR 2: the Assessments pivot resolves each row's primary against its own category --
# 150-CloudPcUtilization emits DATA_GAP at rec Priority 282 from file position 150, ahead of 176's PBI_SHELFWARE at
# Priority 176, so a Power BI Activity Review row can read 'DATA_GAP; PBI_SHELFWARE'. The tag-order proxy takes
# DATA_GAP (route info) as the primary and blanks the Pro saving the row's own card earned. The row's category names
# its winner exactly (Get-LoaPrimaryTag -Category), the reading SummaryEngine (PR #402) and the heatmap (PR 2) use.
# The pivot block is lifted from Export-LicenseOptimizationXlsx by AST and run in ExcelWriter's module scope, so this
# runs without ImportExcel; the workbook Describes above exercise the same block end to end where ImportExcel exists.
Describe 'Assessments pivot: the primary is resolved against the row''s own category (display rows PR 2)' {
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\ExcelWriter.psm1" -Force -DisableNameChecking -WarningAction SilentlyContinue
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path "$PSScriptRoot\..\modules\ExcelWriter.psm1").Path, [ref]$null, [ref]$null)
        $fn = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Export-LicenseOptimizationXlsx' }, $true)
        $assign = $fn.Body.Find({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$recPivot' }, $true)
        $script:pivotCode = $assign.Extent.Text
        function script:Invoke-PivotBlock {
            param([array]$Rows)
            & (Get-Module ExcelWriter) {
                param($UserRows, $Code)
                $_routeMap = (Get-LoaTagDisplay).RouteMap
                . ([scriptblock]::Create($Code))
                $recPivot
            } $Rows $script:pivotCode
        }
        function script:New-PivotRow {
            param([string]$Category, [string]$Tags, [decimal]$Savings, [string]$Tier = '2')
            [PSCustomObject]@{ 'User Principal Name' = "p$([guid]::NewGuid().ToString('N').Substring(0, 6))@example.invalid"; 'Assessment Category' = $Category; 'All Tags' = $Tags; 'Estimated Annual Savings (EUR)' = $Savings; 'Assessment Tier' = $Tier }
        }
    }

    It 'non-vacuity: the real pivot assignment was lifted from Export-LicenseOptimizationXlsx' {
        $script:pivotCode | Should -Match '^\$recPivot = @\(\$UserRows'
        $script:pivotCode | Should -Match 'Get-LoaPrimaryTag'
    }

    It 'books the Power BI Pro saving behind a leading DATA_GAP on Power BI Activity Review' {
        $pivot = @(Invoke-PivotBlock -Rows @(
            (New-PivotRow -Category 'Power BI Activity Review' -Tags 'DATA_GAP; PBI_SHELFWARE' -Savings 113.40)
            (New-PivotRow -Category 'Dormant' -Tags 'DORMANT' -Savings 50 -Tier '1')
        ))
        $pbi = @($pivot | Where-Object { $_.'Assessment Category' -eq 'Power BI Activity Review' })
        $pbi.Count | Should -Be 1
        $pbi[0].'Estimated Annual Savings (EUR)' | Should -Be (113.4d) -Because 'PBI_SHELFWARE, the row''s own category''s tag, routes savings'
    }

    It 'CONTROL: a Data Gap row led by DATA_GAP still classifies under its own info route (blank)' {
        $pivot = @(Invoke-PivotBlock -Rows @((New-PivotRow -Category 'Data Gap' -Tags 'DATA_GAP; INACTIVE_ADDON' -Savings 27.72 -Tier '3')))
        $dg = @($pivot | Where-Object { $_.'Assessment Category' -eq 'Data Gap' })
        $dg[0].'Estimated Annual Savings (EUR)' | Should -BeNullOrEmpty
    }

    It 'source: the pivot passes the row''s category to Get-LoaPrimaryTag' {
        $script:pivotCode | Should -Match '\$firstTag\s*=\s*Get-LoaPrimaryTag\s+-AllTags\s+\$rawAllTags\s+-Category\s+'
    }

    It 'a session holding a TagDisplay whose Get-LoaPrimaryTag lacks -Category is reloaded by the import guard (capability probe, not a name probe)' {
        # The name-only probe was satisfied by a TagDisplay from before 2026-11-09 (Get-LoaPrimaryTag without -Category),
        # so the pivot's -Category call failed to bind and aborted Stage 6 -- the class cubic raised on PR #402 for
        # SummaryEngine. Clean child pwsh, probe from ExcelWriter's module scope, where the pivot runs.
        $modDir = (Resolve-Path "$PSScriptRoot\..\modules").Path
        $childPath = Join-Path ([System.IO.Path]::GetTempPath()) ("loa-nocategory-tagdisplay-{0}.ps1" -f [guid]::NewGuid().ToString('N').Substring(0, 8))
        $childBody = @'
$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('loa-nocat-' + [guid]::NewGuid().ToString('N').Substring(0,8))
New-Item -ItemType Directory -Path $tmp | Out-Null
Copy-Item (Join-Path '__MODDIR__' '*.psm1') $tmp
Set-Content -Path (Join-Path $tmp 'TagDisplay.psm1') -Encoding UTF8 -Value @(
    'function Get-LoaTagDisplay { @{ DisplayMap = @{}; RouteMap = @{} } }'
    'function Get-LoaPrimaryTag { param([string]$AllTags) ($AllTags -split ";")[0].Trim() }'
    'Export-ModuleMember -Function Get-LoaTagDisplay, Get-LoaPrimaryTag'
)
Import-Module (Join-Path $tmp 'TagDisplay.psm1') -Force -WarningAction SilentlyContinue
Copy-Item (Join-Path '__MODDIR__' 'TagDisplay.psm1') (Join-Path $tmp 'TagDisplay.psm1') -Force
Import-Module (Join-Path $tmp 'ExcelWriter.psm1') -Force -DisableNameChecking -WarningAction SilentlyContinue
& (Get-Module ExcelWriter) { $c = Get-Command Get-LoaPrimaryTag -ErrorAction SilentlyContinue; [bool]($c -and $c.Parameters.ContainsKey('Category')) }
Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
'@
        Set-Content -Path $childPath -Value $childBody.Replace('__MODDIR__', $modDir) -Encoding UTF8
        try {
            $probe = pwsh -NoProfile -NonInteractive -File $childPath
            $probe | Should -Contain 'True'
        } finally { Remove-Item $childPath -Force -ErrorAction SilentlyContinue }
    }
}
