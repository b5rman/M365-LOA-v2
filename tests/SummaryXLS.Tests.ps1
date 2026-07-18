# SummaryXLS.Tests.ps1 -- fixture-driven tests for M365-SummaryXLS.ps1's category-tab
# rebuild (2026-07-13 tag-based counting sweep). Tab membership was primary-category-only,
# so a finding whose primary slot went to a higher-priority scenario vanished from its
# tab -- a real run's Compliance Gap tab showed 36 of 46 compliance-gap holders.
# Follows ExcelWriter.Tests.ps1's ImportExcel self-skip idiom (optional dependency).

# Evaluated at Pester DISCOVERY time (file scope, not inside BeforeAll) so the -Skip
# parameter on the Describe block below can actually see it.
$script:hasImportExcel = [bool](Get-Module -ListAvailable ImportExcel)

BeforeAll {
    $script:scriptPath = "$PSScriptRoot\..\M365-SummaryXLS.ps1"
    if ($script:hasImportExcel) {
        Import-Module ImportExcel -DisableNameChecking -Force
    }

    # -CategoryHeader lets the legacy-workbook regression pin (below) reuse this exact
    # fixture shape with the pre-rename 'Recommendation Category' header -- the shim
    # (M365-SummaryXLS.ps1's $headerRenames + its pre-existing dual -eq catCol/urCatCol
    # detection) must produce byte-identical tab-membership behavior either way.
    function script:New-SummaryXlsFixture {
        param([string]$Folder, [string]$CategoryHeader = 'Assessment Category')
        New-Item -ItemType Directory -Path $Folder -Force | Out-Null
        $src = Join-Path $Folder 'M365_LicenseOptimization_20990101_000000.xlsx'
        $userRows = @(
            [PSCustomObject]@{
                'User Principal Name' = 'cg1@c.com'; 'Display Name' = 'Direct Member'
                $CategoryHeader = 'Compliance Gap'; 'All Tags' = 'RISK_CA_COMPLIANCE'
                'Annual License Cost (EUR)' = 96
            }
            [PSCustomObject]@{
                'User Principal Name' = 'cg2@c.com'; 'Display Name' = 'Demoted Member'
                $CategoryHeader = 'Security Gap'; 'All Tags' = 'SECURITY_GAP; RISK_CA_COMPLIANCE'
                'Annual License Cost (EUR)' = 96
            }
            [PSCustomObject]@{
                'User Principal Name' = 'ok@c.com'; 'Display Name' = 'Clean User'
                $CategoryHeader = 'No Findings'; 'All Tags' = ''
                'Annual License Cost (EUR)' = 400
            }
        )
        $userRows | Export-Excel -Path $src -WorksheetName 'User Report'
        # Pre-existing category tab holding only the old category-only membership (1 row):
        # the rebuild triggers when the recomputed member count differs.
        @($userRows[0]) | Export-Excel -Path $src -WorksheetName 'Compliance Gap'
        return $Folder
    }
}

Describe 'M365-SummaryXLS.ps1 -- tag-based tab membership' -Skip:(-not $script:hasImportExcel) {

    BeforeAll {
        $script:folder = New-SummaryXlsFixture -Folder (Join-Path $TestDrive 'sxls')
        & $script:scriptPath -OutputFolder $script:folder *> $null
        $script:outFile = (Get-ChildItem $script:folder -Filter 'M365_LicenseAssessment_*.xlsx' | Select-Object -First 1).FullName
    }

    It 'Produces the customer-facing assessment copy' {
        $script:outFile | Should -Not -BeNullOrEmpty
    }

    It 'Compliance Gap tab includes a demoted RISK_CA_COMPLIANCE carrier (union of category + tags)' {
        $tab = @(Import-Excel -Path $script:outFile -WorksheetName 'Compliance Gap')
        $tab.Count | Should -Be 2
        @($tab | Where-Object { $_.'User Principal Name' -eq 'cg2@c.com' }).Count | Should -Be 1 -Because 'the Security-Gap-primary user carries a compliance-gap tag'
    }

    It 'Category-only members stay in the tab (union never drops the old membership)' {
        $tab = @(Import-Excel -Path $script:outFile -WorksheetName 'Compliance Gap')
        @($tab | Where-Object { $_.'User Principal Name' -eq 'cg1@c.com' }).Count | Should -Be 1
    }

    It 'Users with no matching category or tag stay out' {
        $tab = @(Import-Excel -Path $script:outFile -WorksheetName 'Compliance Gap')
        @($tab | Where-Object { $_.'User Principal Name' -eq 'ok@c.com' }).Count | Should -Be 0
    }
}

# Legacy-workbook regression pin (2026-07-18): a source workbook produced before the
# Recommendation->Assessment rename still carries a 'Recommendation Category' header.
# $headerRenames renames it to 'Assessment Category' in Pass 1, and the tab-rebuild
# pass's own urCatCol detection (which runs AFTER the rename, so it only ever looks
# for 'Assessment Category') picks it up from there -- both mechanisms pre-date this
# task and are exercised here, not modified by it.
Describe 'M365-SummaryXLS.ps1 -- legacy pre-rename workbook tolerance' -Skip:(-not $script:hasImportExcel) {

    BeforeAll {
        $script:legacyFolder = New-SummaryXlsFixture -Folder (Join-Path $TestDrive 'sxls-legacy') -CategoryHeader 'Recommendation Category'
        & $script:scriptPath -OutputFolder $script:legacyFolder *> $null
        $script:legacyOutFile = (Get-ChildItem $script:legacyFolder -Filter 'M365_LicenseAssessment_*.xlsx' | Select-Object -First 1).FullName
    }

    It 'Renames the legacy Recommendation Category header to Assessment Category' {
        $rows = @(Import-Excel -Path $script:legacyOutFile -WorksheetName 'User Report')
        $rows[0].PSObject.Properties.Name | Should -Contain 'Assessment Category'
        $rows[0].PSObject.Properties.Name | Should -Not -Contain 'Recommendation Category'
    }

    It 'Still rebuilds the Compliance Gap tab correctly from a legacy-header workbook (union of category + tags)' {
        $tab = @(Import-Excel -Path $script:legacyOutFile -WorksheetName 'Compliance Gap')
        $tab.Count | Should -Be 2
        @($tab | Where-Object { $_.'User Principal Name' -eq 'cg2@c.com' }).Count | Should -Be 1 -Because 'the Security-Gap-primary user carries a compliance-gap tag'
    }
}
