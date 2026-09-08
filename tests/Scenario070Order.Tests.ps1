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

Describe 'Scenario 070 deterministic equivalent-provider undercommit' {
    It 'retains the dearer provider and emits identical EUR 88.80 advice for permutation <Case>' -ForEach @(
        @{ Case = 1; Order = @('SPE_F1', 'SPE_F5_SEC', 'IDENTITY_THREAT_PROTECTION') }
        @{ Case = 2; Order = @('SPE_F1', 'IDENTITY_THREAT_PROTECTION', 'SPE_F5_SEC') }
        @{ Case = 3; Order = @('SPE_F5_SEC', 'SPE_F1', 'IDENTITY_THREAT_PROTECTION') }
        @{ Case = 4; Order = @('SPE_F5_SEC', 'IDENTITY_THREAT_PROTECTION', 'SPE_F1') }
        @{ Case = 5; Order = @('IDENTITY_THREAT_PROTECTION', 'SPE_F1', 'SPE_F5_SEC') }
        @{ Case = 6; Order = @('IDENTITY_THREAT_PROTECTION', 'SPE_F5_SEC', 'SPE_F1') }
    ) {
        $retained = 'IDENTITY_THREAT_PROTECTION'
        $removed = 'SPE_F5_SEC'
        (Get-SkuMonthlyPrice $retained) | Should -BeGreaterThan (Get-SkuMonthlyPrice $removed) -Because 'equivalent providers retain the dearer SKU to undercommit savings'
        $annual = [math]::Round((Get-SkuMonthlyPrice $removed) * 12, 2)
        $annual | Should -Be ([decimal]88.80) -Because 'the expected amount comes from the live price map'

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
}
