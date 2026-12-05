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
            # Audit finding 37: the test tenant read every DLP policy and found none, so no Exchange DLP right is at stake.
            ComplianceData = @{ Loaded = $true; RetentionPoliciesLoaded = $false; SensitivityLabelsLoaded = $false; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @(); DlpUserScope = @{}; DlpSenderGroups = @{} }
        }
    }
    function script:New-ArCtx {
        param(
            [switch]$CoHeld,
            [ValidateSet('None','Flag','Status')][string]$ArchiveEvidence = 'None',
            [ValidateSet('EXCHANGEENTERPRISE','EXCHANGESTANDARD')][string]$ExchangeSku = 'EXCHANGEENTERPRISE'
        )
        $ctx = [UserContext]::new()
        $ctx.UPN = 'archive@contoso.com'; $ctx.IsLicensed = $true; $ctx.IsAccountEnabled = $true
        $ctx.SkuList = @($ExchangeSku)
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
    It 'ACTIVE ARCHIVE POLICY: <ExchangeSku> books zero now and states only the conditional <Annual> annual removal amount' -ForEach @(
        @{ ExchangeSku = 'EXCHANGEENTERPRISE'; Annual = 82.8d }
        @{ ExchangeSku = 'EXCHANGESTANDARD';   Annual = [decimal]42.00 }
    ) {
        $ctx = New-ArCtx -ArchiveEvidence Status -ExchangeSku $ExchangeSku
        $rec = @(Invoke-Scenarios -Scenarios @($script:ar275) -Context $ctx -TenantContext (New-ArTenant) |
            Where-Object { $_.Tag -eq 'EXO_SHELFWARE' })

        $rec.Count | Should -Be 1
        $rec[0].Tier | Should -Be 2
        $rec[0].Confidence | Should -Be 'Review'
        $rec[0].Savings | Should -Be ([decimal]0)
        $rec[0].Text | Should -Match ([regex]::Escape("$([char]0x20AC)$($Annual.ToString('N2', [cultureinfo]::InvariantCulture))/yr"))
        $rec[0].Text | Should -Match 'after the active archive is migrated'
        $rec[0].Text | Should -Match 'license is confirmed to be no longer required'
        $rec[0].Text | Should -Not -Match 'Potential annual savings:'
        ($null -eq $rec[0].Metadata -or -not $rec[0].Metadata.ContainsKey('FlaggedSkus')) | Should -BeTrue
        [decimal](Get-ArRow $ctx $rec).'Estimated Annual Savings (EUR)' | Should -Be ([decimal]0)
    }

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
        $rec[0].Text | Should -Match 'active archive mailbox requires continued licensed archive coverage'
        $rec[0].Text | Should -Match 'do not remove this license outright while the archive depends on it'
        $rec[0].Text | Should -Not -Match 'Potential annual savings:'
        ($null -eq $rec[0].Metadata -or -not $rec[0].Metadata.ContainsKey('FlaggedSkus')) | Should -BeTrue
        [decimal](Get-ArRow $ctx $recs).'Estimated Annual Savings (EUR)' | Should -Be ([decimal]0)
    }

    It 'CHAIN: active archive with AutoExpanding=<AutoExpanding> and ArchiveAddon=<ArchiveAddon> keeps 275 unbooked while 278 books its unchanged consolidation delta' -ForEach @(
        @{ AutoExpanding = $false; ArchiveAddon = $false }
        @{ AutoExpanding = $false; ArchiveAddon = $true  }
        @{ AutoExpanding = $true;  ArchiveAddon = $false }
        @{ AutoExpanding = $true;  ArchiveAddon = $true  }
    ) {
        $archive = New-ArCtx -CoHeld -ArchiveEvidence Status
        $archive.SkuList = @('EXCHANGESTANDARD', 'O365_BUSINESS')
        if ($ArchiveAddon) { $archive.SkuList += 'EXCHANGEARCHIVE_ADDON' }
        $archive.MonthlyCost = [decimal](Get-SkuMonthlyPrice 'EXCHANGESTANDARD') + [decimal](Get-SkuMonthlyPrice 'O365_BUSINESS')
        if ($ArchiveAddon) { $archive.MonthlyCost += [decimal](Get-SkuMonthlyPrice 'EXCHANGEARCHIVE_ADDON') }
        $archive.AnnualCost = [math]::Round($archive.MonthlyCost * 12, 2)
        $archive.AutoExpandingArchive = $AutoExpanding
        $archiveRecs = @(Invoke-Scenarios -Scenarios @($script:ar275, $script:ar278) -Context $archive -TenantContext (New-ArTenant))
        $archiveShelf = @($archiveRecs | Where-Object { $_.Tag -eq 'EXO_SHELFWARE' })
        $archiveBundle = @($archiveRecs | Where-Object { $_.Tag -eq 'BUNDLE_OPPORTUNITY' })
        $archiveShelf.Count | Should -Be 1
        $archiveShelf[0].Savings | Should -Be 0
        ($null -eq $archiveShelf[0].Metadata -or -not $archiveShelf[0].Metadata.ContainsKey('FlaggedSkus')) | Should -BeTrue
        $archiveBundle.Count | Should -Be 1
        $archiveBundle[0].Savings | Should -Be (27.72d)
        $archiveBundle[0].Tier | Should -Be 2
        $archiveBundle[0].Confidence | Should -Be 'High'
        $archiveBundle[0].Text | Should -Match 'M365 Business Standard'
        $archiveBundle[0].Text | Should -Match '\bsaves\b'
        $archiveBundle[0].Text | Should -Not -Match 'EXCHANGEARCHIVE_ADDON|remove.*archive'
        @($script:arSkuData.SuiteIncludes['M365_BUSINESS_STANDARD']) | Should -Contain 'EXCHANGESTANDARD'
        [decimal](Get-ArRow $archive $archiveRecs).'Estimated Annual Savings (EUR)' | Should -Be (27.72d)
    }

    It 'CHAIN CONTROL: a no-archive removal claim keeps scenario 278 deferred and retains its explicit Plan 1 claim' {
        $plain = New-ArCtx -CoHeld
        $plain.SkuList = @('EXCHANGESTANDARD', 'O365_BUSINESS')
        $plain.MonthlyCost = [decimal](Get-SkuMonthlyPrice 'EXCHANGESTANDARD') + [decimal](Get-SkuMonthlyPrice 'O365_BUSINESS')
        $plain.AnnualCost = [math]::Round($plain.MonthlyCost * 12, 2)
        $plainRecs = @(Invoke-Scenarios -Scenarios @($script:ar275, $script:ar278) -Context $plain -TenantContext (New-ArTenant))
        $plainShelf = @($plainRecs | Where-Object { $_.Tag -eq 'EXO_SHELFWARE' })
        $plainShelf.Count | Should -Be 1
        $plainShelf[0].Savings | Should -BeGreaterThan 0
        @($plainShelf[0].Metadata.FlaggedSkus) | Should -Contain 'EXCHANGESTANDARD'
        @($plainRecs | Where-Object { $_.Tag -eq 'BUNDLE_OPPORTUNITY' }).Count | Should -Be 0 -Because 'the ordinary savings-bearing 275 claim still owns the Plan 1 licence'
    }

    It '278 CONSOLIDATION: <Path> plus Apps retains the unchanged positive delta under <Evidence> archive evidence' -ForEach @(
        @{ Path = 'Plan 1'; ExchangeSku = 'EXCHANGESTANDARD'; Evidence = 'Flag';   ArchiveAddon = $false }
        @{ Path = 'Plan 1'; ExchangeSku = 'EXCHANGESTANDARD'; Evidence = 'Status'; ArchiveAddon = $true  }
        @{ Path = 'Plan 1'; ExchangeSku = 'EXCHANGESTANDARD'; Evidence = 'Auto';   ArchiveAddon = $false }
        @{ Path = 'Kiosk';  ExchangeSku = 'EXCHANGEDESKLESS'; Evidence = 'Flag';   ArchiveAddon = $false }
        @{ Path = 'Kiosk';  ExchangeSku = 'EXCHANGEDESKLESS'; Evidence = 'Status'; ArchiveAddon = $true  }
        @{ Path = 'Kiosk';  ExchangeSku = 'EXCHANGEDESKLESS'; Evidence = 'Auto';   ArchiveAddon = $false }
    ) {
        $ctx = New-ArCtx
        $ctx.SkuList = @($ExchangeSku, 'O365_BUSINESS')
        if ($ArchiveAddon) { $ctx.SkuList += 'EXCHANGEARCHIVE_ADDON' }
        $ctx.MonthlyCost = [decimal]0
        foreach ($sku in $ctx.SkuList) { $ctx.MonthlyCost += [decimal](Get-SkuMonthlyPrice $sku) }
        $ctx.AnnualCost = [math]::Round($ctx.MonthlyCost * 12, 2)
        if ($Evidence -eq 'Flag') { $ctx.HasArchiveMailbox = $true }
        if ($Evidence -eq 'Status') { $ctx.ArchiveStatus = 'Active' }
        if ($Evidence -eq 'Auto') { $ctx.AutoExpandingArchive = $true }

        $recs = @(Invoke-Scenarios -Scenarios @($script:ar275, $script:ar278) -Context $ctx -TenantContext (New-ArTenant))
        $bundle = @($recs | Where-Object { $_.Tag -eq 'BUNDLE_OPPORTUNITY' })
        $bundle.Count | Should -Be 1
        $expected = if ($Path -eq 'Plan 1') { 27.72d } else { 6.48d }
        $bundle[0].Savings | Should -Be $expected
        $bundle[0].Tier | Should -Be 2
        $bundle[0].Confidence | Should -Be 'High'
        $bundle[0].Text | Should -Match 'M365 Business Standard'
        $bundle[0].Text | Should -Match '\bsaves\b'
        $bundle[0].Text | Should -Not -Match 'EXCHANGEARCHIVE_ADDON|remove.*archive'
        @($script:arSkuData.SuiteIncludes['M365_BUSINESS_STANDARD']) | Should -Contain 'EXCHANGESTANDARD'
        [decimal](Get-ArRow $ctx $recs).'Estimated Annual Savings (EUR)' | Should -Be $expected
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
        @($rec[0].Metadata.FlaggedSkus) | Should -Contain 'EXCHANGEENTERPRISE'
        [decimal](Get-ArRow $ctx $recs).'Estimated Annual Savings (EUR)' | Should -Be $expected
    }

    It 'CONTROL: an unverified Exchange state does not render the archive-migration amount' {
        $ctx = New-ArCtx -ArchiveEvidence Status
        $tenant = New-ArTenant
        $tenant.ExoConnected = $false
        $tenant.ExoDataPopulated = $false
        $recs = @(Invoke-Scenarios -Scenarios @($script:ar275) -Context $ctx -TenantContext $tenant)
        $rec = @($recs | Where-Object { $_.Tag -eq 'EXO_SHELFWARE' })

        $rec.Count | Should -Be 1
        $rec[0].Text | Should -Not -Match 'after the active archive is migrated'
        $rec[0].Text | Should -Match 'Exchange Online mailbox data is not available'
    }

    It 'CROSS-PREMISES ARCHIVE: <Path> prevents outright removal while retaining the unchanged bundle consolidation' -ForEach @(
        @{ Path = 'Plan 1'; ExchangeSku = 'EXCHANGESTANDARD' }
        @{ Path = 'Kiosk';  ExchangeSku = 'EXCHANGEDESKLESS' }
    ) {
        $ctx = New-ArCtx
        $ctx.SkuList = @($ExchangeSku, 'O365_BUSINESS')
        $ctx.MonthlyCost = [decimal](Get-SkuMonthlyPrice $ExchangeSku) + [decimal](Get-SkuMonthlyPrice 'O365_BUSINESS')
        $ctx.AnnualCost = [math]::Round($ctx.MonthlyCost * 12, 2)
        $ctx.MailboxType = ''
        $ctx.MailboxLocation = 'OnPremises'
        $ctx.MailboxSizeMB = 0
        $ctx.HasExchangeEntitlement = $true
        $ctx.EffectiveSkuSet = [System.Collections.Generic.HashSet[string]]::new([string[]]@($ExchangeSku), [StringComparer]::OrdinalIgnoreCase)
        $ctx.HasCrossPremisesArchive = $true

        $recs = @(Invoke-Scenarios -Scenarios @($script:ar275, $script:ar278) -Context $ctx -TenantContext (New-ArTenant))
        $shelf = @($recs | Where-Object { $_.Tag -eq 'EXO_SHELFWARE' })
        $bundle = @($recs | Where-Object { $_.Tag -eq 'BUNDLE_OPPORTUNITY' })

        if ($Path -eq 'Plan 1') {
            $shelf.Count | Should -Be 1
            $shelf[0].Savings | Should -Be 0
            $shelf[0].Tier | Should -Be 2
            $shelf[0].Confidence | Should -Be 'Review'
            $shelf[0].Text | Should -Match 'active archive mailbox requires continued licensed archive coverage'
            $shelf[0].Text | Should -Match 'do not remove this license outright while the archive depends on it'
            $shelf[0].Text | Should -Match 'after the active archive is migrated'
            $shelf[0].Text | Should -Match 'cross-premises archive is known to be active'
            ($null -eq $shelf[0].Metadata -or -not $shelf[0].Metadata.ContainsKey('FlaggedSkus')) | Should -BeTrue
        } else {
            $shelf.Count | Should -Be 0 -Because 'scenario 275 only evaluates standalone Exchange Plans 1 and 2'
        }

        $bundle.Count | Should -Be 1
        $expected = if ($Path -eq 'Plan 1') { 27.72d } else { 6.48d }
        $bundle[0].Savings | Should -Be $expected
        $bundle[0].Tier | Should -Be 2
        $bundle[0].Confidence | Should -Be 'High'
        $bundle[0].Text | Should -Match 'M365 Business Standard'
        $bundle[0].Text | Should -Not -Match 'remove.*archive'
        @($script:arSkuData.SuiteIncludes['M365_BUSINESS_STANDARD']) | Should -Contain 'EXCHANGESTANDARD'
        [decimal](Get-ArRow $ctx $recs).'Estimated Annual Savings (EUR)' | Should -Be $expected
    }
}
