using module ..\modules\Classes.psm1

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
    $script:arSkuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
    $script:arScenarios = Import-Scenarios -Path "$PSScriptRoot\..\scenarios"
    $script:ar275 = $script:arScenarios | Where-Object { $_.Tag -eq 'EXO_SHELFWARE' }
    $script:ar278 = $script:arScenarios | Where-Object { $_.Tag -eq 'BUNDLE_OPPORTUNITY' }

    function script:New-ArTenant {
        @{
            SkuData = $script:arSkuData
            AvailableData = @('SignInData', 'ActivityData', 'M365AppUsageData', 'EmailAppUsageData')
            ReportPeriod = 'D90'; InactiveSignInDays = 30; MdoCoverageChecked = $true
            ExoConnected = $true; ExoDataPopulated = $true
            TenantFamily = 'Business'; BusinessFamilyConsumed = 50
            BusinessFamilyProvisioned = 0; UserDisabledPlansMap = @{}; Lookups = @{ Activations = @{} }
        }
    }
    function script:New-ArCtx {
        param([switch]$CoHeld, [ValidateSet('None','Flag','Status')][string]$ArchiveEvidence = 'None')
        $ctx = [UserContext]::new()
        $ctx.UPN = 'archive@contoso.com'; $ctx.IsLicensed = $true; $ctx.IsAccountEnabled = $true
        $ctx.SkuList = @('EXCHANGEENTERPRISE')
        if ($CoHeld) { $ctx.SkuList += 'VISIOCLIENT' }
        $ctx.MonthlyCost = [decimal]0
        foreach ($sku in $ctx.SkuList) { $ctx.MonthlyCost += [decimal](Get-SkuMonthlyPrice $sku) }
        $ctx.AnnualCost = [math]::Round($ctx.MonthlyCost * 12, 2)
        $ctx.EmailTotal = 0; $ctx.EmailSend = 0; $ctx.EmailReceive = 0; $ctx.EmailRead = 0
        $ctx.MailboxType = 'UserMailbox'; $ctx.MailboxLocation = 'Cloud'; $ctx.MailboxSizeMB = 10000
        $ctx.HasArchiveMailbox = $false; $ctx.ArchiveStatus = 'None'; $ctx.IsLitigationHold = $false
        $ctx.CaPolicies = ''; $ctx.RiskPolicies = ''; $ctx.MdoPolicyCoverage = ''
        if ($ArchiveEvidence -eq 'Flag') { $ctx.HasArchiveMailbox = $true }
        if ($ArchiveEvidence -eq 'Status') { $ctx.ArchiveStatus = 'Active' }
        return $ctx
    }
    function script:Get-ArRow {
        param($Ctx, $Recommendations)
        Build-UserRow -Context $Ctx -Recommendations $Recommendations -PrimaryCategory 'Exchange Shelfware' -SkuInventoryData @{
            LkpCloudPcType = @{}; LkpCloudPcLastActive = @{}; LkpCloudPcDeviceName = @{}
            CloudLicensingData = $null; UserDisabledPlansMap = @{}
        }
    }
}

Describe 'Scenario 275 active archive retention books no removal savings' {
    It 'ACTIVE ARCHIVE: <Evidence> evidence on a <Holding> seat retains Tier 2 Review and books zero through Build-UserRow' -ForEach @(
        @{ Evidence = 'Flag';   Holding = 'sole-paid-SKU'; CoHeld = $false }
        @{ Evidence = 'Status'; Holding = 'sole-paid-SKU'; CoHeld = $false }
        @{ Evidence = 'Flag';   Holding = 'co-held paid SKU'; CoHeld = $true }
        @{ Evidence = 'Status'; Holding = 'co-held paid SKU'; CoHeld = $true }
    ) {
        $ctx = New-ArCtx -CoHeld:$CoHeld -ArchiveEvidence $Evidence
        $recs = @(Invoke-Scenarios -Scenarios @($script:ar275) -Context $ctx -TenantContext (New-ArTenant))
        $rec = @($recs | Where-Object { $_.Tag -eq 'EXO_SHELFWARE' })
        $rec.Count | Should -Be 1 -Because 'the archive is a retention assessment, not a reason to suppress the finding'
        $rec[0].Tier | Should -Be 2
        $rec[0].Confidence | Should -Be 'Review'
        $rec[0].Savings | Should -Be ([decimal]0)
        $rec[0].Text | Should -Match 'active archive mailbox requires the license to be retained'
        $rec[0].Text | Should -Not -Match 'Potential annual savings:'
        [decimal](Get-ArRow $ctx $recs).'Estimated Annual Savings (EUR)' | Should -Be ([decimal]0)
    }

    It 'CHAIN: a bounded active archive releases the real 278 Plan 1 plus Apps consolidation, while a no-archive removal claim defers it' {
        $archive = New-ArCtx -CoHeld -ArchiveEvidence Status
        $archive.SkuList = @('EXCHANGESTANDARD', 'O365_BUSINESS')
        $archive.MonthlyCost = [decimal](Get-SkuMonthlyPrice 'EXCHANGESTANDARD') + [decimal](Get-SkuMonthlyPrice 'O365_BUSINESS')
        $archive.AnnualCost = [math]::Round($archive.MonthlyCost * 12, 2)
        $archiveRecs = @(Invoke-Scenarios -Scenarios @($script:ar275, $script:ar278) -Context $archive -TenantContext (New-ArTenant))
        $archiveShelf = @($archiveRecs | Where-Object { $_.Tag -eq 'EXO_SHELFWARE' })
        $archiveBundle = @($archiveRecs | Where-Object { $_.Tag -eq 'BUNDLE_OPPORTUNITY' })
        $archiveShelf.Count | Should -Be 1
        $archiveShelf[0].Savings | Should -Be 0
        $archiveBundle.Count | Should -Be 1 -Because 'Business Standard preserves the same bounded 50 GB archive entitlement as Exchange Online Plan 1'
        $archiveBundle[0].Savings | Should -BeGreaterThan 0

        $plain = New-ArCtx -CoHeld
        $plain.SkuList = @('EXCHANGESTANDARD', 'O365_BUSINESS')
        $plain.MonthlyCost = $archive.MonthlyCost; $plain.AnnualCost = $archive.AnnualCost
        $plainRecs = @(Invoke-Scenarios -Scenarios @($script:ar275, $script:ar278) -Context $plain -TenantContext (New-ArTenant))
        @($plainRecs | Where-Object { $_.Tag -eq 'EXO_SHELFWARE' }).Count | Should -Be 1
        @($plainRecs | Where-Object { $_.Tag -eq 'BUNDLE_OPPORTUNITY' }).Count | Should -Be 0 -Because 'the ordinary savings-bearing 275 claim still owns the Plan 1 licence'
    }

    It 'CONTROL: a verified no-archive sole-paid-SKU seat keeps full removal savings and Tier 1' {
        $ctx = New-ArCtx
        $recs = @(Invoke-Scenarios -Scenarios @($script:ar275) -Context $ctx -TenantContext (New-ArTenant))
        $rec = @($recs | Where-Object { $_.Tag -eq 'EXO_SHELFWARE' })
        $expected = [math]::Round(([decimal](Get-SkuMonthlyPrice 'EXCHANGEENTERPRISE')) * 12, 2)
        $rec.Count | Should -Be 1
        $rec[0].Tier | Should -Be 1
        $rec[0].Confidence | Should -Be 'High'
        $rec[0].Savings | Should -Be $expected
        $rec[0].Text | Should -Match 'Potential annual savings:'
        [decimal](Get-ArRow $ctx $recs).'Estimated Annual Savings (EUR)' | Should -Be $expected
    }
}
