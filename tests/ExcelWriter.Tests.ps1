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
        )

        $script:outFolder = Join-Path $TestDrive 'xlsx-subtier-test'
        New-Item -Path $script:outFolder -ItemType Directory -Force | Out-Null
        $script:xlOut = Export-LicenseOptimizationXlsx -UserRows @($script:userRow) -SummaryRows $script:summaryRows `
            -OutputFolder $script:outFolder -Timestamp '20260703_000000'
    }

    It 'Produces the workbook without throwing' {
        $script:xlOut | Should -Not -BeNullOrEmpty
        Test-Path $script:xlOut | Should -BeTrue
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
