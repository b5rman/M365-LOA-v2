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

    function script:New-SummaryXlsFixture {
        param([string]$Folder)
        New-Item -ItemType Directory -Path $Folder -Force | Out-Null
        $src = Join-Path $Folder 'M365_LicenseOptimization_20990101_000000.xlsx'
        $userRows = @(
            [PSCustomObject]@{
                'User Principal Name' = 'cg1@c.com'; 'Display Name' = 'Direct Member'
                'Recommendation Category' = 'Compliance Gap'; 'All Tags' = 'RISK_CA_COMPLIANCE'
                'Annual License Cost (EUR)' = 96
            }
            [PSCustomObject]@{
                'User Principal Name' = 'cg2@c.com'; 'Display Name' = 'Demoted Member'
                'Recommendation Category' = 'Security Gap'; 'All Tags' = 'SECURITY_GAP; RISK_CA_COMPLIANCE'
                'Annual License Cost (EUR)' = 96
            }
            [PSCustomObject]@{
                'User Principal Name' = 'ok@c.com'; 'Display Name' = 'Clean User'
                'Recommendation Category' = 'No Findings'; 'All Tags' = ''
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
