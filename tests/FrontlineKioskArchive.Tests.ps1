using module ..\modules\Classes.psm1

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force

    $script:fkaSkuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
    $script:fkaScenarios = Import-Scenarios -Path "$PSScriptRoot\..\scenarios"
    $script:fka070 = $script:fkaScenarios | Where-Object { $_._SourceFile -like '*070-DuplicateDetection.ps1' }
    $script:fka080 = $script:fkaScenarios | Where-Object { $_._SourceFile -like '*080-FrontlinePipeline.ps1' }

    function script:Set-FkaEffective {
        param([UserContext]$Ctx, [string[]]$Disabled = @())
        $Ctx.EffectiveSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($sku in $Ctx.SkuList) {
            [void]$Ctx.EffectiveSkuSet.Add($sku)
            if ($script:fkaSkuData.SuiteIncludes.ContainsKey($sku)) {
                foreach ($plan in $script:fkaSkuData.SuiteIncludes[$sku]) {
                    if ($Disabled -notcontains $plan) { [void]$Ctx.EffectiveSkuSet.Add($plan) }
                }
            }
        }
        return $Ctx
    }

    function script:New-FkaCtx {
        param(
            [string[]]$Skus = @('SPE_E3'),
            [AllowNull()]$ArchiveSizeMB = [decimal]51199,
            [AllowNull()]$MailboxSizeMB = [decimal]1000,
            [AllowNull()]$OneDriveSizeMB = [decimal]200,
            [string[]]$Disabled = @(),
            [bool]$HasArchiveMailbox = $true,
            [string]$ArchiveStatus = 'Active',
            [bool]$AutoExpandingArchive = $false,
            [switch]$ComplianceScope
        )
        $ctx = [UserContext]::new()
        $ctx.UPN = 'frontline.archive@example.com'
        $ctx.IsLicensed = $true; $ctx.IsAccountEnabled = $true
        $ctx.SkuList = [string[]]$Skus
        [decimal]$monthly = 0
        foreach ($sku in $Skus) { $monthly += [decimal](Get-SkuMonthlyPrice $sku) }
        $ctx.MonthlyCost = $monthly; $ctx.AnnualCost = [math]::Round($monthly * 12, 2)
        $ctx.LicenseFriendly = ($Skus -join '+')
        $ctx.HasAnyActivity = $true
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.TeamsUsesDesktop = $false; $ctx.TeamsUsesWeb = $true; $ctx.TeamsUsesMobile = $false
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $ctx.Mailbox = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $ctx.Email = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $ctx.OneDrive = [PSCustomObject]@{ 'Owner Principal Name' = $ctx.UPN }
        $ctx.MailboxType = 'UserMailbox'; $ctx.MailboxLocation = 'Cloud'
        $ctx.MailboxSizeMB = $MailboxSizeMB; $ctx.ODStorageMB = $OneDriveSizeMB
        $ctx.HasArchiveMailbox = $HasArchiveMailbox; $ctx.ArchiveStatus = $ArchiveStatus
        $ctx.ArchiveSizeMB = $ArchiveSizeMB; $ctx.AutoExpandingArchive = $AutoExpandingArchive
        $ctx.EmailTotal = 30; $ctx.EmailRead = 10; $ctx.EmailSend = 10; $ctx.EmailReceive = 20
        $ctx.ODTotal = 5; $ctx.SPTotal = 5; $ctx.TeamsTotal = 5
        $ctx.CaPolicies = if ($ComplianceScope) { 'CA: Require MFA' } else { '' }
        $ctx.MdoCoverageNonBuiltIn = [bool]$ComplianceScope
        $ctx.MdoPolicyCoverage = if ($ComplianceScope) { 'SafeLinks: policy' } else { '' }
        $ctx.MissingDataSources = @()
        $ctx.Capabilities = Merge-UserCapabilities -SkuList $Skus
        return (Set-FkaEffective -Ctx $ctx -Disabled $Disabled)
    }

    function script:New-FkaTenant {
        param([string[]]$Disabled = @(), [switch]$NoDisabledMap)
        $tenant = @{
            SkuData = $script:fkaSkuData
            AvailableData = @('SignInData','ActivityData','ActivationsData','M365AppUsageData','EmailAppUsageData')
            ExoConnected = $true; ExoDataPopulated = $true; CaDataLoaded = $true; MdoCoverageChecked = $true
            TenantFamily = 'Enterprise'; CombinedArbitrageSeats = 100
            ArchiveSizeLoaded = $true
            Lookups = @{ Activations = @{} }
        }
        if (-not $NoDisabledMap) { $tenant.UserDisabledPlansMap = @{ 'frontline.archive@example.com' = [string[]]$Disabled } }
        return $tenant
    }

    function script:Get-Fka080 {
        param([UserContext]$Ctx, $Tenant = $null, $Scenarios = $null)
        if ($null -eq $Tenant) { $Tenant = New-FkaTenant }
        if ($null -eq $Scenarios) { $Scenarios = @($script:fka080) }
        return @(@(Invoke-Scenarios -Scenarios $Scenarios -Context $Ctx -TenantContext $Tenant) |
            Where-Object { $_.Tag -in @('FRONTLINE_RESCUE','FRONTLINE_BLOCKED') })[0]
    }
}

Describe 'Issue 278 Frontline archive target capacity and bounded fallbacks' {
    It 'keeps the native E1 rescue below 50 GB but buys EOA at and above the strict boundary' {
        foreach ($case in @(
            @{ Mb=[decimal]51199; Addon=$false },
            @{ Mb=[decimal]51200; Addon=$true },
            @{ Mb=[decimal]51201; Addon=$true }
        )) {
            $rec = Get-Fka080 (New-FkaCtx -ArchiveSizeMB $case.Mb)
            $expectedTarget = (Get-SkuMonthlyPrice 'STANDARDPACK') + $(if ($case.Addon) { Get-SkuMonthlyPrice 'EXCHANGEARCHIVE_ADDON' } else { 0 })
            $rec.Tag | Should -BeExactly 'FRONTLINE_RESCUE'
            $rec.Savings | Should -Be ([math]::Round(((Get-SkuMonthlyPrice 'SPE_E3') - $expectedTarget) * 12, 2))
            $rec.Text | Should -Match "$($case.Mb) MB"
            if ($case.Addon) { $rec.Text | Should -Match 'Exchange Online Archiving' }
        }
    }

    It 'uses an expanded priced fallback when active archive size is unmeasured' {
        $rec = Get-Fka080 (New-FkaCtx -ArchiveSizeMB $null)
        $rec.Tag | Should -BeExactly 'FRONTLINE_RESCUE'
        $rec.Savings | Should -Be ([math]::Round(((Get-SkuMonthlyPrice 'SPE_E3') - (Get-SkuMonthlyPrice 'STANDARDPACK') - (Get-SkuMonthlyPrice 'EXCHANGEARCHIVE_ADDON')) * 12, 2))
        $rec.Text | Should -Match 'archive size.*could not be measured|archive size.*not measured'
        $rec.Text | Should -Match 'Exchange Online Archiving'
    }

    It 'prices compliance per candidate and chooses F3 plus EOA when it saves more than E1 plus all add-ons' {
        $rec = Get-Fka080 (New-FkaCtx -ArchiveSizeMB 60000 -ComplianceScope)
        $expected = [math]::Round(((Get-SkuMonthlyPrice 'SPE_E3') - (Get-SkuMonthlyPrice 'SPE_F1') -
                    (Get-SkuMonthlyPrice 'EXCHANGEARCHIVE_ADDON') - (Get-SkuMonthlyPrice 'ATP_ENTERPRISE')) * 12, 2)
        $rec.Tag | Should -BeExactly 'FRONTLINE_RESCUE'
        $rec.Savings | Should -Be $expected
        $rec.Text | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName 'SPE_F1')))
        $rec.Text | Should -Match 'Exchange Online Archiving'
        $rec.Text | Should -Not -Match 'Entra P1.*factored|AAD_PREMIUM'
    }

    It 'still chooses a fully priced F3 plus EOA target when the E1 row is missing' {
        $prices = $script:fkaSkuData.MonthlyPrices
        $saved = $prices['STANDARDPACK']
        try {
            [void]$prices.Remove('STANDARDPACK')
            $rec = Get-Fka080 (New-FkaCtx -ArchiveSizeMB 60000) (New-FkaTenant)
            $rec.Tag | Should -BeExactly 'FRONTLINE_RESCUE'
            $rec.Savings | Should -Be ([math]::Round(((Get-SkuMonthlyPrice 'SPE_E3') - (Get-SkuMonthlyPrice 'SPE_F1') - (Get-SkuMonthlyPrice 'EXCHANGEARCHIVE_ADDON')) * 12, 2))
            $rec.Text | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName 'SPE_F1')))
            $rec.Text | Should -Not -Match '0[.,]00/mo'
        } finally { $prices['STANDARDPACK'] = $saved }
    }

    It 'prices a replacement EOA when real duplicate detection positively claims the held add-on' {
        $ctx = New-FkaCtx -Skus @('SPE_E3','EXCHANGEARCHIVE_ADDON') -ArchiveSizeMB 60000
        $all = @(Invoke-Scenarios -Scenarios @($script:fka070,$script:fka080) -Context $ctx -TenantContext (New-FkaTenant))
        $dup = @($all | Where-Object { $_.Tag -in @('DUPLICATE','DUPLICATE_REVIEW') -and $_.Metadata.FlaggedSkus -contains 'EXCHANGEARCHIVE_ADDON' })[0]
        $dup.Savings | Should -Be ([decimal]31.20)
        $rec = @($all | Where-Object Tag -eq 'FRONTLINE_RESCUE')[0]
        $rec.Savings | Should -Be ([math]::Round(((Get-SkuMonthlyPrice 'SPE_E3') - (Get-SkuMonthlyPrice 'STANDARDPACK') - (Get-SkuMonthlyPrice 'EXCHANGEARCHIVE_ADDON')) * 12, 2))
        ($dup.Savings + $rec.Savings) | Should -Be ([math]::Round(((Get-SkuMonthlyPrice 'SPE_E3') - (Get-SkuMonthlyPrice 'STANDARDPACK')) * 12, 2))
    }

    It 'treats a trusted measured zero as a provisioned archive even when historical presence flags are stale' {
        $ctx = New-FkaCtx -ArchiveSizeMB 0 -HasArchiveMailbox $false -ArchiveStatus 'None'
        $rec = Get-Fka080 $ctx
        $rec.Tag | Should -BeExactly 'FRONTLINE_RESCUE'
        $rec.Text | Should -Match '0 MB'
        $rec.Metadata.ArchiveCapacityBasis | Should -BeExactly 'MeasuredNative50'
    }

    It 'requires expanded capacity for an auto-expanding archive even when its retained reading is below 50 GB' {
        $rec = Get-Fka080 (New-FkaCtx -ArchiveSizeMB 100 -AutoExpandingArchive $true)
        $rec.Tag | Should -BeExactly 'FRONTLINE_RESCUE'
        $rec.Metadata.ArchiveCapacityBasis | Should -BeExactly 'PurchasedModernEoa'
        $rec.Metadata.ExchangeTargetSkus | Should -Contain 'EXCHANGEARCHIVE_ADDON'
    }

    It 'reuses a verified authored-zero modern EOA that duplicate detection does not positively claim' {
        $prices = $script:fkaSkuData.MonthlyPrices
        $saved = $prices['EXCHANGEARCHIVE_ADDON']
        try {
            $prices['EXCHANGEARCHIVE_ADDON'] = [decimal]0
            $ctx = New-FkaCtx -Skus @('SPE_E3','EXCHANGEARCHIVE_ADDON') -ArchiveSizeMB 60000
            $all = @(Invoke-Scenarios -Scenarios @($script:fka070,$script:fka080) -Context $ctx -TenantContext (New-FkaTenant))
            @($all | Where-Object { $_.Tag -in @('DUPLICATE','DUPLICATE_REVIEW') -and $_.Savings -gt 0 }).Count | Should -Be 0
            $rec = @($all | Where-Object Tag -eq 'FRONTLINE_RESCUE')[0]
            $rec.Savings | Should -Be ([math]::Round(((Get-SkuMonthlyPrice 'SPE_E3') - (Get-SkuMonthlyPrice 'STANDARDPACK')) * 12, 2))
            $rec.Metadata.ArchiveCapacityBasis | Should -BeExactly 'RetainedModernEoa'
            $rec.Metadata.ExchangeTargetSkus | Should -Not -Contain 'EXCHANGEARCHIVE_ADDON'
        } finally { $prices['EXCHANGEARCHIVE_ADDON'] = $saved }
    }

    It 'does not credit a disabled or provenance-unknown held EOA as retained archive coverage' {
        foreach ($case in @(
            @{ Tenant = New-FkaTenant -Disabled @('EXCHANGE_ARCHIVE'); Disabled = @('EXCHANGE_ARCHIVE') },
            @{ Tenant = New-FkaTenant -NoDisabledMap; Disabled = @() }
        )) {
            $ctx = New-FkaCtx -Skus @('SPE_E3','EXCHANGEARCHIVE_ADDON') -ArchiveSizeMB 60000 -Disabled $case.Disabled
            $rec = Get-Fka080 $ctx $case.Tenant
            $rec.Tag | Should -BeExactly 'FRONTLINE_RESCUE'
            $rec.Metadata.ArchiveCapacityBasis | Should -BeExactly 'PurchasedModernEoa'
            $rec.Metadata.ExchangeTargetSkus | Should -Contain 'EXCHANGEARCHIVE_ADDON'
        }
    }

    It 'preserves an authored-zero target price as known and does not fabricate missing target prices' {
        $prices = $script:fkaSkuData.MonthlyPrices
        $savedRescue = $prices['STANDARDPACK']; $savedF3 = $prices['SPE_F1']
        try {
            $prices['STANDARDPACK'] = [decimal]0
            $zeroRec = Get-Fka080 (New-FkaCtx -ArchiveSizeMB 100)
            $zeroRec.Tag | Should -BeExactly 'FRONTLINE_RESCUE'
            $zeroRec.Savings | Should -Be ([math]::Round((Get-SkuMonthlyPrice 'SPE_E3') * 12, 2))

            [void]$prices.Remove('STANDARDPACK'); [void]$prices.Remove('SPE_F1')
            $missingRec = Get-Fka080 (New-FkaCtx -ArchiveSizeMB 60000)
            $missingRec.Tag | Should -BeExactly 'FRONTLINE_BLOCKED'
            $missingRec.Savings | Should -Be 0
            $missingRec.Text | Should -Match 'incomplete price|missing component prices'
            $missingRec.Text | Should -Not -Match '[€$]\s*0[.,]00/mo'
            $missingRec.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
        } finally {
            $prices['STANDARDPACK'] = $savedRescue; $prices['SPE_F1'] = $savedF3
        }
    }

    It 'keeps the existing primary-mailbox rescue boundary and leaves blocked cards unstamped' {
        $below = Get-Fka080 (New-FkaCtx -ArchiveSizeMB 100 -MailboxSizeMB 44999)
        $exact = Get-Fka080 (New-FkaCtx -ArchiveSizeMB 100 -MailboxSizeMB 45000)
        $below.Tag | Should -BeExactly 'FRONTLINE_RESCUE'
        $below.Savings | Should -BeGreaterThan 0
        $exact.Tag | Should -BeExactly 'FRONTLINE_BLOCKED'
        $exact.Savings | Should -Be 0
        $exact.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
    }

    It 'requires F3 storage and activation provenance before using it as a missing-rescue fallback' {
        $prices = $script:fkaSkuData.MonthlyPrices
        $saved = $prices['STANDARDPACK']
        try {
            [void]$prices.Remove('STANDARDPACK')
            $storageBlocked = Get-Fka080 (New-FkaCtx -ArchiveSizeMB 60000 -OneDriveSizeMB 2049)
            $storageBlocked.Tag | Should -BeExactly 'FRONTLINE_BLOCKED'
            $storageBlocked.Savings | Should -Be 0

            $tenant = New-FkaTenant
            $tenant.AvailableData = @($tenant.AvailableData | Where-Object { $_ -ne 'ActivationsData' })
            $provenanceBlocked = Get-Fka080 (New-FkaCtx -ArchiveSizeMB 60000) $tenant
            $provenanceBlocked.Tag | Should -BeExactly 'FRONTLINE_BLOCKED'
            $provenanceBlocked.Savings | Should -Be 0
        } finally { $prices['STANDARDPACK'] = $saved }
    }

    It 'preserves the litigation-hold block without a removal stamp' {
        $ctx = New-FkaCtx -ArchiveSizeMB 100
        $ctx.IsLitigationHold = $true
        $rec = Get-Fka080 $ctx
        $rec.Tag | Should -BeExactly 'FRONTLINE_BLOCKED'
        $rec.Savings | Should -Be 0
        $rec.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
        $rec.Text | Should -Match 'litigation hold'
    }

    It 'fails closed when the source bundle details cannot establish replacement dependencies' {
        $suiteMap = $script:fkaSkuData.SuiteIncludes
        $saved = @($suiteMap['SPE_E3'])
        try {
            [void]$suiteMap.Remove('SPE_E3')
            $rec = Get-Fka080 (New-FkaCtx -ArchiveSizeMB 60000)
            $rec.Tag | Should -BeExactly 'FRONTLINE_BLOCKED'
            $rec.Savings | Should -Be 0
            $rec.Text | Should -Match 'no bundle detail|could not be established'
            $rec.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
        } finally { $suiteMap['SPE_E3'] = $saved }
    }

    It 'keeps the Conditional Access collection warning independent of which candidate buys an add-on' {
        foreach ($mb in @([decimal]100,[decimal]60000)) {
            $ctx = New-FkaCtx -ArchiveSizeMB $mb
            $tenant = New-FkaTenant
            $tenant.CaDataLoaded = $false
            $rec = Get-Fka080 $ctx $tenant
            $rec.Tag | Should -BeExactly 'FRONTLINE_RESCUE'
            $rec.Text | Should -Match 'Conditional Access policies could not be collected this run'
        }
    }

    It 'preserves the positive native rescue before comparing expanded F3 economics' {
        $rec = Get-Fka080 (New-FkaCtx -ArchiveSizeMB 100 -ComplianceScope)
        $expected = [math]::Round(((Get-SkuMonthlyPrice 'SPE_E3') - (Get-SkuMonthlyPrice 'STANDARDPACK') -
                    (Get-SkuMonthlyPrice 'AAD_PREMIUM') - (Get-SkuMonthlyPrice 'ATP_ENTERPRISE')) * 12, 2)
        $rec.Tag | Should -BeExactly 'FRONTLINE_RESCUE'
        $rec.Savings | Should -Be $expected
        $rec.Text | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName 'STANDARDPACK')))
        $rec.Metadata.ArchiveCapacityBasis | Should -BeExactly 'MeasuredNative50'
    }

    It 'excludes F3 at one or more desktop activations while preserving the existing expanded E1 rescue' {
        foreach ($count in 1,2) {
            $ctx = New-FkaCtx -ArchiveSizeMB 60000 -ComplianceScope
            $tenant = New-FkaTenant
            $tenant.Lookups.Activations = @{
                $ctx.UPN = @([PSCustomObject]@{ 'Product Type'='Microsoft 365 Apps'; Windows=$count; Mac=0 })
            }
            $rec = Get-Fka080 $ctx $tenant
            $expected = [math]::Round(((Get-SkuMonthlyPrice 'SPE_E3') - (Get-SkuMonthlyPrice 'STANDARDPACK') -
                        (Get-SkuMonthlyPrice 'EXCHANGEARCHIVE_ADDON') - (Get-SkuMonthlyPrice 'AAD_PREMIUM') -
                        (Get-SkuMonthlyPrice 'ATP_ENTERPRISE')) * 12, 2)
            $rec.Tag | Should -BeExactly 'FRONTLINE_RESCUE'
            $rec.Savings | Should -Be $expected
            $rec.Text | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName 'STANDARDPACK')))
            $rec.Text | Should -Not -Match ([regex]::Escape((Resolve-SkuFriendlyName 'SPE_F1')))
        }
    }

    It 'uses the retained archive reading when the wider stage flag is false' {
        $tenant = New-FkaTenant
        $tenant.ArchiveSizeLoaded = $false
        $rec = Get-Fka080 (New-FkaCtx -ArchiveSizeMB 100) $tenant
        $rec.Tag | Should -BeExactly 'FRONTLINE_RESCUE'
        $rec.Metadata.ArchiveCapacityBasis | Should -BeExactly 'MeasuredNative50'
        $rec.Text | Should -Match '100 MB'
    }

    It 'does not accept the legacy Exchange archive SKU as a retained modern EOA component' {
        $ctx = New-FkaCtx -Skus @('SPE_E3','EXCHANGEARCHIVE') -ArchiveSizeMB 60000
        $rec = Get-Fka080 $ctx (New-FkaTenant)
        $rec.Tag | Should -BeExactly 'FRONTLINE_RESCUE'
        $rec.Metadata.ArchiveCapacityBasis | Should -BeExactly 'PurchasedModernEoa'
        $rec.Metadata.ExchangeTargetSkus | Should -Contain 'EXCHANGEARCHIVE_ADDON'
    }

    It 'keeps source and required-component price absence reviewable candidate by candidate' {
        $prices = $script:fkaSkuData.MonthlyPrices
        $savedSource = $prices['SPE_E3']; $savedEoa = $prices['EXCHANGEARCHIVE_ADDON']
        $savedAad = $prices['AAD_PREMIUM']; $savedMdo = $prices['ATP_ENTERPRISE']
        try {
            [void]$prices.Remove('SPE_E3')
            $sourceMissing = Get-Fka080 (New-FkaCtx -ArchiveSizeMB 60000)
            $sourceMissing.Tag | Should -BeExactly 'FRONTLINE_BLOCKED'
            $sourceMissing.Savings | Should -Be 0
            $sourceMissing.Text | Should -Match 'source license has no price'
            $sourceMissing.Text | Should -Not -Match '[€$]\s*0[.,]00/mo'

            $prices['SPE_E3'] = $savedSource
            [void]$prices.Remove('EXCHANGEARCHIVE_ADDON')
            $eoaMissing = Get-Fka080 (New-FkaCtx -ArchiveSizeMB 60000)
            $eoaMissing.Tag | Should -BeExactly 'FRONTLINE_BLOCKED'
            $eoaMissing.Savings | Should -Be 0

            $prices['EXCHANGEARCHIVE_ADDON'] = $savedEoa
            [void]$prices.Remove('ATP_ENTERPRISE')
            $mdoMissing = Get-Fka080 (New-FkaCtx -ArchiveSizeMB 60000 -ComplianceScope)
            $mdoMissing.Tag | Should -BeExactly 'FRONTLINE_BLOCKED'
            $mdoMissing.Savings | Should -Be 0

            $prices['ATP_ENTERPRISE'] = $savedMdo
            [void]$prices.Remove('AAD_PREMIUM')
            $aadMissing = Get-Fka080 (New-FkaCtx -ArchiveSizeMB 60000 -ComplianceScope)
            $aadMissing.Tag | Should -BeExactly 'FRONTLINE_RESCUE'
            $aadMissing.Text | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName 'SPE_F1')))
        } finally {
            $prices['SPE_E3'] = $savedSource; $prices['EXCHANGEARCHIVE_ADDON'] = $savedEoa
            $prices['AAD_PREMIUM'] = $savedAad; $prices['ATP_ENTERPRISE'] = $savedMdo
        }
    }

    It 'uses neutral MDO uncertainty wording when the source price prevents any quantified target' {
        $prices = $script:fkaSkuData.MonthlyPrices
        $saved = $prices['SPE_E3']
        try {
            [void]$prices.Remove('SPE_E3')
            $tenant = New-FkaTenant
            $tenant.MdoCoverageChecked = $false
            $rec = Get-Fka080 (New-FkaCtx -ArchiveSizeMB 60000) $tenant
            $rec.Tag | Should -BeExactly 'FRONTLINE_BLOCKED'
            $rec.Savings | Should -Be 0
            $rec.Text | Should -Match 'cannot be quantified'
            $rec.Text | Should -Match 'must allow for possible MDO P1 replacement'
            $rec.Text | Should -Not -Match 'netted out|target price includes'
        } finally { $prices['SPE_E3'] = $saved }
    }

    It 'uses only conditional money wording when hold status cannot be verified' {
        $tenant = New-FkaTenant
        $tenant.ExoConnected = $false; $tenant.ExoDataPopulated = $false
        $ctx = New-FkaCtx -ArchiveSizeMB $null
        $ctx.MailboxType = ''
        $rec = Get-Fka080 $ctx $tenant
        $rec.Tag | Should -BeExactly 'FRONTLINE_RESCUE'
        $rec.Savings | Should -Be 0
        $rec.Confidence | Should -BeExactly 'Review'
        $rec.Text | Should -Match 'If no litigation hold applies, the price difference would be'
        $rec.Text | Should -Not -Match 'Potential savings:'
        $rec.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
    }
}
