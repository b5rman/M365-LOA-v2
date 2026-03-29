# SummaryEngine.Tests.ps1 -- Pester tests for SummaryEngine.psm1
using module ..\modules\Classes.psm1

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\SummaryEngine.psm1" -Force

    # Initialize SKU data so Get-SkuMonthlyPrice / Resolve-SkuFriendlyName work
    $null = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."

    function New-MockUserRow {
        param(
            [string]$UPN = 'user@contoso.com',
            [string]$Category = 'No Findings',
            [decimal]$AnnualCost = 0,
            [decimal]$Savings = 0,
            [string]$Licenses = 'Microsoft 365 E3',
            [string]$Recommendation = '',
            [string]$SecurityCoverage = 'Basic',
            [string]$ComplianceCoverage = 'Basic',
            [string]$MailboxType = 'UserMailbox',
            [string]$UserType = 'Member',
            [string]$AdminRoles = '',
            [string]$LitigationHold = '',
            [string]$Department = '',
            [string]$MissingSources = ''
        )
        [PSCustomObject]@{
            'User Principal Name'            = $UPN
            'Recommendation Category'        = $Category
            'Annual License Cost (EUR)'      = $AnnualCost
            'Estimated Annual Savings (EUR)' = $Savings
            'Assigned Licenses'              = $Licenses
            'Recommendation'                 = $Recommendation
            'Security Coverage'              = $SecurityCoverage
            'Compliance Coverage'            = $ComplianceCoverage
            'Mailbox Type'                   = $MailboxType
            'User Type'                      = $UserType
            'Admin Roles'                    = $AdminRoles
            'Litigation Hold'                = $LitigationHold
            'Department'                     = $Department
            'Missing Data Sources'           = $MissingSources
        }
    }

    function New-MockSubscribedSku {
        param(
            [string]$SkuPartNumber = 'SPE_E3',
            [int]$Enabled = 100,
            [int]$Warning = 0,
            [int]$Consumed = 80,
            [string]$CapabilityStatus = 'Enabled',
            [string]$AppliesTo = 'User'
        )
        [PSCustomObject]@{
            SkuPartNumber    = $SkuPartNumber
            PrepaidUnits     = [PSCustomObject]@{ Enabled = $Enabled; Warning = $Warning }
            ConsumedUnits    = $Consumed
            CapabilityStatus = $CapabilityStatus
            AppliesTo        = $AppliesTo
        }
    }
}

# ════════════════════════════════════════════════════════════════
# Build-ExecutiveSummary
# ════════════════════════════════════════════════════════════════

Describe 'Build-ExecutiveSummary' {

    It 'Returns array of PSCustomObjects with expected columns' {
        $rows = @(
            (New-MockUserRow -UPN 'a@contoso.com' -AnnualCost 400 -Category 'No Findings')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $result | Should -Not -BeNullOrEmpty
        $first = $result[0]
        $first.PSObject.Properties.Name | Should -Contain 'Tier'
        $first.PSObject.Properties.Name | Should -Contain 'Category'
        $first.PSObject.Properties.Name | Should -Contain 'Users'
        $first.PSObject.Properties.Name | Should -Contain 'Annual Amount (EUR)'
        $first.PSObject.Properties.Name | Should -Contain 'Pct of Spend'
    }

    It 'Tier 1 subtotal includes all Tier 1 categories' {
        $rows = @(
            (New-MockUserRow -UPN 'dormant@c.com' -AnnualCost 400 -Savings 400 -Category 'Dormant')
            (New-MockUserRow -UPN 'disabled@c.com' -AnnualCost 300 -Savings 300 -Category 'Disabled Account')
            (New-MockUserRow -UPN 'noact@c.com' -AnnualCost 200 -Savings 200 -Category 'No Activity')
            (New-MockUserRow -UPN 'shared@c.com' -AnnualCost 400 -Savings 400 -Category 'Shared Mailbox')
            (New-MockUserRow -UPN 'never@c.com' -AnnualCost 400 -Savings 400 -Category 'Never Signed In')
            (New-MockUserRow -UPN 'addon@c.com' -AnnualCost 120 -Savings 120 -Category 'Inactive Add-On')
            (New-MockUserRow -UPN 'dup@c.com' -AnnualCost 100 -Savings 100 -Category 'Duplicate Coverage')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $tier1Sub = $result | Where-Object { $_.Tier -eq 'Tier 1' -and $_.Category -eq 'TIER 1 SUBTOTAL' }
        $tier1Sub | Should -Not -BeNullOrEmpty
        # 400+300+200+400+400+120+100 = 1920
        $tier1Sub.'Annual Amount (EUR)' | Should -Be 1920
    }

    It 'Guest Account Review savings are included in Tier 1 subtotal' {
        $rows = @(
            (New-MockUserRow -UPN 'guest@c.com' -AnnualCost 400 -Savings 400 -Category 'Guest Account Review' -UserType 'Guest')
            (New-MockUserRow -UPN 'dormant@c.com' -AnnualCost 300 -Savings 300 -Category 'Dormant')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $tier1Sub = $result | Where-Object { $_.Tier -eq 'Tier 1' -and $_.Category -eq 'TIER 1 SUBTOTAL' }
        $tier1Sub | Should -Not -BeNullOrEmpty
        # Guest Account Review (400) + Dormant (300) = 700
        $tier1Sub.'Annual Amount (EUR)' | Should -Be 700
    }

    It 'Unassigned license pool waste is calculated correctly' {
        $rows = @(
            (New-MockUserRow -UPN 'a@c.com' -AnnualCost 400 -Category 'No Findings')
        )
        $sku = New-MockSubscribedSku -SkuPartNumber 'SPE_E3' -Enabled 100 -Consumed 80
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{} -SubscribedSkus @($sku)

        # SPE_E3 has 20 unassigned; price looked up via Get-SkuMonthlyPrice
        $price = Get-SkuMonthlyPrice 'SPE_E3'
        $expectedPoolWaste = [math]::Round($price * 12 * 20, 2)

        if ($price -gt 0) {
            $poolRow = $result | Where-Object { $_.Tier -eq 'Pool' -and $_.Category -match 'POOL WASTE TOTAL' }
            $poolRow | Should -Not -BeNullOrEmpty
            $poolRow.'Annual Amount (EUR)' | Should -Be $expectedPoolWaste
        }
    }

    It 'Total optimization potential = Tier 1 + Tier 2 + Pool waste' {
        $rows = @(
            (New-MockUserRow -UPN 'dormant@c.com' -AnnualCost 400 -Savings 400 -Category 'Dormant')
            (New-MockUserRow -UPN 'frontline@c.com' -AnnualCost 400 -Savings 200 -Category 'Frontline Right-Sizing')
        )
        $sku = New-MockSubscribedSku -SkuPartNumber 'SPE_E3' -Enabled 50 -Consumed 48
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{} -SubscribedSkus @($sku)

        $price = Get-SkuMonthlyPrice 'SPE_E3'
        $poolWaste = [math]::Round($price * 12 * 2, 2)
        $expectedTotal = [math]::Round(400 + 200 + $poolWaste, 2)

        $optRow = $result | Where-Object { $_.Category -eq 'Estimated Optimization Potential' }
        $optRow | Should -Not -BeNullOrEmpty
        $optRow.'Annual Amount (EUR)' | Should -Be $expectedTotal
    }

    It 'Handles empty UserRows gracefully' {
        $rows = @(
            (New-MockUserRow -UPN 'only@c.com' -AnnualCost 0 -Category 'No Findings' -Licenses '[UNLICENSED]')
        )
        $result = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $result | Should -Not -BeNullOrEmpty
        # Overview row should exist with zero spend
        $spendRow = $result | Where-Object { $_.Category -eq 'Total Annual M365 Spend' }
        $spendRow | Should -Not -BeNullOrEmpty
        $spendRow.'Annual Amount (EUR)' | Should -Be 0
    }
}

# ════════════════════════════════════════════════════════════════
# Export-OptimizationSummaryText
# ════════════════════════════════════════════════════════════════

Describe 'Export-OptimizationSummaryText' {

    BeforeAll {
        # Build minimal mock data used across multiple tests
        $script:mockUserRows = @(
            (New-MockUserRow -UPN 'dormant@c.com' -AnnualCost 400 -Savings 400 -Category 'Dormant' -Recommendation 'DORMANT (no sign-in >30d)')
            (New-MockUserRow -UPN 'frontline@c.com' -AnnualCost 400 -Savings 200 -Category 'Frontline Right-Sizing' -Recommendation 'FRONTLINE CANDIDATE | web-only')
            (New-MockUserRow -UPN 'guest@c.com' -AnnualCost 200 -Savings 200 -Category 'Guest Account Review' -UserType 'Guest' -Recommendation 'GUEST ACCOUNT waste')
            (New-MockUserRow -UPN 'clean@c.com' -AnnualCost 400 -Category 'No Findings')
        )
        $script:mockSummaryRows = Build-ExecutiveSummary -UserRows $script:mockUserRows -SkuInventoryData @{}
    }

    It 'Output file is created at expected path' {
        $outPath = Export-OptimizationSummaryText `
            -UserRows $script:mockUserRows `
            -SummaryRows $script:mockSummaryRows `
            -OutputFolder $TestDrive `
            -Timestamp 'TEST001'
        $outPath | Should -Not -BeNullOrEmpty
        Test-Path $outPath | Should -BeTrue
        $outPath | Should -BeLike "*M365_OptimizationSummary_TEST001.txt"
    }

    It 'Contains all required sections' {
        $outPath = Export-OptimizationSummaryText `
            -UserRows $script:mockUserRows `
            -SummaryRows $script:mockSummaryRows `
            -OutputFolder $TestDrive `
            -Timestamp 'TEST002'
        $content = Get-Content $outPath -Raw

        $content | Should -Match 'EXECUTIVE FINANCIAL SUMMARY'
        $content | Should -Match 'QUICK WINS'
        $content | Should -Match 'ACCOUNT & ROLE FLAGS'
        $content | Should -Match 'ACTIVITY-BASED FLAGS'
        $content | Should -Match 'RIGHT-SIZING OPPORTUNITIES'
        $content | Should -Match 'PRODUCT-SPECIFIC FLAGS'
        $content | Should -Match 'COPILOT RECLAIM PIPELINE'
        $content | Should -Match 'LICENSING COMPLIANCE'
        $content | Should -Match 'RECOMMENDATION DISTRIBUTION'
        $content | Should -Match 'FILES:'
        $content | Should -Match 'PRICING DISCLAIMER'
        $content | Should -Match 'NOTES:'
    }

    It 'Contains MANUAL AUDIT CHECKLIST when LOA_RulePack_M365.json exists' {
        $rulePackDir = Join-Path $TestDrive 'subdir'
        New-Item -Path $rulePackDir -ItemType Directory -Force | Out-Null
        $rulePackPath = Join-Path $TestDrive 'LOA_RulePack_M365.json'
        $rulePackContent = @{
            docs = @(
                @{ id = 'DOC001'; title = 'Test Doc'; url = 'https://example.com' }
            )
            rules = @(
                @{
                    id = 'R001'
                    title = 'Test Manual Rule'
                    category = 'Security'
                    confidence = @{ base = 'High' }
                    manualCheck = @('Step 1: Check portal', 'Step 2: Verify config')
                    references = @('DOC001')
                }
            )
        } | ConvertTo-Json -Depth 5
        $rulePackContent | Out-File -FilePath $rulePackPath -Encoding utf8NoBOM

        $outPath = Export-OptimizationSummaryText `
            -UserRows $script:mockUserRows `
            -SummaryRows $script:mockSummaryRows `
            -OutputFolder $rulePackDir `
            -Timestamp 'TEST003'
        $content = Get-Content $outPath -Raw

        $content | Should -Match 'MANUAL AUDIT CHECKLIST'
        $content | Should -Match 'Test Manual Rule'
        $content | Should -Match 'Step 1: Check portal'
    }

    It 'Tier 1 and Tier 2 subtotals appear in output' {
        $outPath = Export-OptimizationSummaryText `
            -UserRows $script:mockUserRows `
            -SummaryRows $script:mockSummaryRows `
            -OutputFolder $TestDrive `
            -Timestamp 'TEST004'
        $content = Get-Content $outPath -Raw

        $content | Should -Match 'Tier 1 Subtotal'
        $content | Should -Match 'Tier 2 Subtotal'
    }

    It 'Handles empty UserRows (no crash, produces header + zeros)' {
        $emptyRows = @(
            (New-MockUserRow -UPN 'only@c.com' -AnnualCost 0 -Category 'No Findings' -Licenses '[UNLICENSED]')
        )
        $emptySummary = Build-ExecutiveSummary -UserRows $emptyRows -SkuInventoryData @{}

        $outPath = Export-OptimizationSummaryText `
            -UserRows $emptyRows `
            -SummaryRows $emptySummary `
            -OutputFolder $TestDrive `
            -Timestamp 'TEST005'
        $outPath | Should -Not -BeNullOrEmpty
        Test-Path $outPath | Should -BeTrue

        $content = Get-Content $outPath -Raw
        $content | Should -Match 'M365 LICENSE ASSESSMENT SUMMARY'
        $content | Should -Match 'EXECUTIVE FINANCIAL SUMMARY'
        # Spend should be zero
        $content | Should -Match '0[,.]00'
    }

    It 'EUR formatting produces Euro sign and two-decimal numbers' {
        $outPath = Export-OptimizationSummaryText `
            -UserRows $script:mockUserRows `
            -SummaryRows $script:mockSummaryRows `
            -OutputFolder $TestDrive `
            -Timestamp 'TEST006'
        # Read with explicit UTF-8 encoding to preserve Euro sign
        $content = [System.IO.File]::ReadAllText($outPath, [System.Text.Encoding]::UTF8)

        # Verify the Euro sign (U+20AC) appears
        $content | Should -Match '\u20AC'
        # At least one formatted number like "400.00" or "400,00" should appear
        $content | Should -Match '\d+[.,]\d{2}'
    }

    It 'Forwarding waste regex matches "no interactive sign-in"' {
        $fwdRows = @(
            (New-MockUserRow -UPN 'fwd@c.com' -AnnualCost 200 -Savings 200 `
                -Category 'Forwarding Mailbox Review' `
                -Recommendation 'FORWARDING MAILBOX REVIEW -- no interactive sign-in, all mail forwarded to ext@other.com')
            (New-MockUserRow -UPN 'fwd2@c.com' -AnnualCost 200 -Savings 0 `
                -Category 'Forwarding Mailbox Review' `
                -Recommendation 'FORWARDING MAILBOX REVIEW -- active user, low exchange, forward configured')
        )
        $fwdSummary = Build-ExecutiveSummary -UserRows $fwdRows -SkuInventoryData @{}

        $outPath = Export-OptimizationSummaryText `
            -UserRows $fwdRows `
            -SummaryRows $fwdSummary `
            -OutputFolder $TestDrive `
            -Timestamp 'TEST007'
        $content = Get-Content $outPath -Raw

        # The forwarding waste line should show 1 (only the "no interactive sign-in" user)
        $content | Should -Match 'Forwarding mailbox waste\s*:\s*1'
        # The forwarding review line should show 1 (the active user)
        $content | Should -Match 'Forwarding mailbox review\s*:\s*1'
    }
}
