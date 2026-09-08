using module ..\modules\Classes.psm1

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
    $script:o70SkuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
    $script:o70Scenario = Import-Scenarios -Path "$PSScriptRoot\..\scenarios" |
        Where-Object { $_.Tag -eq 'DUPLICATE' }
    $script:o70Tenant = @{ SkuData = $script:o70SkuData; UserDisabledPlansMap = @{} }
    $script:o70Inventory = @{
        LkpCloudPcType = @{}; LkpCloudPcLastActive = @{}; LkpCloudPcDeviceName = @{}
        CloudLicensingData = $null; UserDisabledPlansMap = @{}
    }
}

Describe 'Scenario 070 deterministic equivalent-provider selection' {
    It 'retains the cheaper provider and emits identical EUR 124.80 advice for permutation <Case>' -ForEach @(
        @{ Case = 1; Order = @('SPE_F1', 'SPE_F5_SEC', 'IDENTITY_THREAT_PROTECTION') }
        @{ Case = 2; Order = @('SPE_F1', 'IDENTITY_THREAT_PROTECTION', 'SPE_F5_SEC') }
        @{ Case = 3; Order = @('SPE_F5_SEC', 'SPE_F1', 'IDENTITY_THREAT_PROTECTION') }
        @{ Case = 4; Order = @('SPE_F5_SEC', 'IDENTITY_THREAT_PROTECTION', 'SPE_F1') }
        @{ Case = 5; Order = @('IDENTITY_THREAT_PROTECTION', 'SPE_F1', 'SPE_F5_SEC') }
        @{ Case = 6; Order = @('IDENTITY_THREAT_PROTECTION', 'SPE_F5_SEC', 'SPE_F1') }
    ) {
        $retained = 'SPE_F5_SEC'
        $removed = 'IDENTITY_THREAT_PROTECTION'
        (Get-SkuMonthlyPrice $retained) | Should -BeLessThan (Get-SkuMonthlyPrice $removed) -Because 'functionally equivalent providers retain the cheaper SKU'
        $annual = [math]::Round((Get-SkuMonthlyPrice $removed) * 12, 2)
        $annual | Should -Be ([decimal]124.80) -Because 'the expected amount comes from the live price map'

        $ctx = [UserContext]::new()
        $ctx.UPN = 'order@test.invalid'; $ctx.IsLicensed = $true; $ctx.IsAccountEnabled = $true
        $ctx.CaPolicies = ''; $ctx.RiskPolicies = ''; $ctx.MdoPolicyCoverage = ''
        $ctx.SkuList = $Order
        $ctx.MonthlyCost = [decimal](($Order | ForEach-Object { Get-SkuMonthlyPrice $_ } | Measure-Object -Sum).Sum)
        $ctx.AnnualCost = [math]::Round($ctx.MonthlyCost * 12, 2)

        $results = @(Invoke-Scenarios -Scenarios @($script:o70Scenario) -Context $ctx -TenantContext $script:o70Tenant)
        $dup = @($results | Where-Object { $_.Tag -in @('DUPLICATE', 'DUPLICATE_REVIEW') })

        $dup.Count | Should -Be 1
        @($dup[0].Metadata.FlaggedSkus) | Should -Be @($removed)
        @($dup[0].Metadata.FlaggedSkus) | Should -Not -Contain $retained
        $expectedText = "Redundant with suite: $(Resolve-SkuFriendlyName $removed) (fully covered by $(Resolve-SkuFriendlyName $retained)). The redundant SKU(s) may be candidates for removal. Annual overlap cost: $([char]0x20AC)$($annual.ToString('N2'))."
        $dup[0].Text | Should -BeExactly $expectedText
        $dup[0].Savings | Should -Be $annual

        $row = Build-UserRow -Context $ctx -Recommendations $results -PrimaryCategory 'Duplicate Coverage' -SkuInventoryData $script:o70Inventory
        [decimal]$row.'Estimated Annual Savings (EUR)' | Should -Be $annual
        $row.'Savings Breakdown' | Should -Be "DUPLICATE=$($annual.ToString('F2', [Globalization.CultureInfo]::InvariantCulture))"
    }

    It 'sorts an absent provider price after known prices while preserving an explicit zero as known' {
        $prices = $script:o70SkuData.MonthlyPrices
        $prices.ContainsKey('SPE_E5') | Should -BeTrue
        $prices.ContainsKey('SPE_E5_CALLINGMINUTES') | Should -BeFalse

        $ctx = [UserContext]::new()
        $ctx.UPN = 'price-order@test.invalid'; $ctx.IsLicensed = $true; $ctx.IsAccountEnabled = $true
        $ctx.CaPolicies = ''; $ctx.RiskPolicies = ''; $ctx.MdoPolicyCoverage = ''
        $ctx.SkuList = @('SPE_E5_CALLINGMINUTES', 'SPE_E5', 'AAD_PREMIUM')
        $absent = @(& $script:o70Scenario.Evaluate $ctx @{} $script:o70Tenant)[0]
        @($absent.Metadata.FlaggedSkus) | Should -Contain 'AAD_PREMIUM'
        @($absent.Metadata.FlaggedSkus) | Should -Contain 'SPE_E5'
        @($absent.Metadata.FlaggedSkus) | Should -Not -Contain 'SPE_E5_CALLINGMINUTES'
        $absent.Text | Should -Match 'Microsoft Entra ID P1 \(included in Microsoft 365 E5\)'
        $absent.Text | Should -Match 'Microsoft 365 E5 \(fully covered by Microsoft 365 E5 with Calling Minutes\)'
        $absent.Savings | Should -Be ([decimal]809.40)

        try {
            $prices['SPE_E5_CALLINGMINUTES'] = [decimal]0
            $zero = @(& $script:o70Scenario.Evaluate $ctx @{} $script:o70Tenant)[0]
            @($zero.Metadata.FlaggedSkus) | Should -Contain 'AAD_PREMIUM'
            @($zero.Metadata.FlaggedSkus) | Should -Contain 'SPE_E5'
            @($zero.Metadata.FlaggedSkus) | Should -Not -Contain 'SPE_E5_CALLINGMINUTES'
            $zero.Text | Should -Match 'Microsoft Entra ID P1 \(included in Microsoft 365 E5 with Calling Minutes\)'
            $zero.Text | Should -Match 'Microsoft 365 E5 \(fully covered by Microsoft 365 E5 with Calling Minutes\)'
            $zero.Savings | Should -Be ([decimal]809.40)
        } finally {
            [void]$prices.Remove('SPE_E5_CALLINGMINUTES')
        }
    }
}
