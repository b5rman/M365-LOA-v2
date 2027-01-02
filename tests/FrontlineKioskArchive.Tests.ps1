using module ..\modules\Classes.psm1

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force

    $script:fkaSkuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
    $script:fkaScenarios = Import-Scenarios -Path "$PSScriptRoot\..\scenarios"
    $script:fka070 = $script:fkaScenarios | Where-Object { $_._SourceFile -like '*070-DuplicateDetection.ps1' }
    $script:fka080 = $script:fkaScenarios | Where-Object { $_._SourceFile -like '*080-FrontlinePipeline.ps1' }
    $script:fka130 = $script:fkaScenarios | Where-Object { $_._SourceFile -like '*130-LegacyServiceAccount.ps1' }
    $script:fka205 = $script:fkaScenarios | Where-Object { $_._SourceFile -like '*205-ExchangeKiosk.ps1' }
    $script:fka210 = $script:fkaScenarios | Where-Object { $_._SourceFile -like '*210-ArchiveWaste.ps1' }
    $script:fka278 = $script:fkaScenarios | Where-Object { $_._SourceFile -like '*278-BundleOpportunity.ps1' }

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
        $ctx.HoldEvidenceState = 'Affirmative'; $ctx.HoldEvidenceKinds = [string[]]@('LitigationHold')   # a set hold flag means a measured litigation hold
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
        $ctx.RiskPolicies = ''
        $ctx.MdoCoverageNonBuiltIn = [bool]$ComplianceScope
        $ctx.MdoPolicyCoverage = if ($ComplianceScope) { 'SafeLinks: policy' } else { '' }
        $ctx.MissingDataSources = @()
        $ctx.Capabilities = Merge-UserCapabilities -SkuList $Skus
        return (Set-FkaEffective -Ctx $ctx -Disabled $Disabled)
    }

    function script:New-FkaTenant {
        param([string[]]$Disabled = @(), [switch]$NoDisabledMap)
        $tenant = @{
            AvdEvidence = @{ Loaded = $true; AppPresent = $false }; SkuData = $script:fkaSkuData
            AvailableData = @('SignInData','ActivityData','ActivationsData','M365AppUsageData','EmailAppUsageData')
            ExoConnected = $true; ExoDataPopulated = $true; CaDataLoaded = $true; MdoCoverageChecked = $true
            TenantFamily = 'Enterprise'; CombinedArbitrageSeats = 100
            ArchiveSizeLoaded = $true
            Lookups = @{ Activations = @{} }
            # A complete, empty DLP read: without one a move that removes the Exchange DLP right is held (audit finding 37).
            ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }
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

    function script:New-Fka205Ctx {
        param(
            [string[]]$Skus = @('EXCHANGESTANDARD','EXCHANGEARCHIVE_ADDON'),
            [AllowNull()]$ArchiveSizeMB = [decimal]0,
            [bool]$HasArchiveMailbox = $true,
            [string]$ArchiveStatus = 'Active',
            [string]$MailboxHasArchive = 'True',
            [string[]]$Disabled = @()
        )
        $ctx = New-FkaCtx -Skus $Skus -ArchiveSizeMB $ArchiveSizeMB -MailboxSizeMB 500 `
            -OneDriveSizeMB 200 -HasArchiveMailbox $HasArchiveMailbox -ArchiveStatus $ArchiveStatus -Disabled $Disabled
        $ctx.MailboxHasArchive = $MailboxHasArchive
        $ctx.HasExchangeEntitlement = $true
        $ctx.UsesOutlookDesktop = $false
        $ctx.EmailClientsStr = 'Outlook on the web'
        $ctx.EmailApp = [PSCustomObject]@{ 'IMAP4 App' = $false; 'POP3 App' = $false; 'Outlook App' = $false }
        return $ctx
    }

    function script:New-Fka205Tenant {
        param([string[]]$Disabled = @(), [switch]$NoDisabledMap)
        $tenant = New-FkaTenant -Disabled $Disabled -NoDisabledMap:$NoDisabledMap
        $tenant.TenantFamily = 'Business'
        $tenant.CombinedArbitrageSeats = 100
        $tenant.BusinessFamilyConsumed = 100
        $tenant.BusinessFamilyProvisioned = 100
        return $tenant
    }
}

Describe 'Issue 278 Frontline archive target capacity and bounded fallbacks' {
    It 'discloses multi-device desktop Office evidence on every positive E1 archive rescue while preserving money and one-device behavior' {
        foreach ($case in @(
            @{ Skus=@('SPE_E3'); Family='Enterprise'; Mb=[decimal]51199; Windows=2; Mac=0; Saving=371.64d; Target='STANDARDPACK'; Capacity='MeasuredNative50'; Warn=$true; RequiresEoa=$false },
            @{ Skus=@('SPE_E3'); Family='Enterprise'; Mb=[decimal]60000; Windows=1; Mac=1; Saving=340.44d; Target='STANDARDPACK'; Capacity='PurchasedModernEoa'; Warn=$true; RequiresEoa=$true },
            @{ Skus=@('SPE_E3'); Family='Enterprise'; Mb=[decimal]51199; Windows=1; Mac=0; Saving=371.64d; Target='STANDARDPACK'; Capacity='MeasuredNative50'; Warn=$false; RequiresEoa=$false },
            @{ Skus=@('SPB'); Family='Business'; Mb=[decimal]51199; Windows=2; Mac=0; Saving=152.76d; Target='O365_BUSINESS_ESSENTIALS'; Capacity='MeasuredNative50'; Warn=$true; RequiresEoa=$false },
            @{ Skus=@('SPB'); Family='Business'; Mb=[decimal]60000; Windows=2; Mac=0; Saving=121.56d; Target='O365_BUSINESS_ESSENTIALS'; Capacity='PurchasedModernEoa'; Warn=$true; RequiresEoa=$true }
        )) {
            $ctx = New-FkaCtx -Skus $case.Skus -ArchiveSizeMB $case.Mb
            $tenant = New-FkaTenant
            $tenant.TenantFamily = $case.Family
            $tenant.Lookups.Activations = @{
                $ctx.UPN = @([PSCustomObject]@{
                    'Product Type'='Microsoft 365 Apps for enterprise'
                    Windows=$case.Windows; Mac=$case.Mac
                })
            }
            $rec = Get-Fka080 $ctx $tenant
            $row = Build-UserRow -Context $ctx -Recommendations @($rec) -PrimaryCategory $rec.Category

            $rec.Tag | Should -BeExactly 'FRONTLINE_RESCUE'
            $rec.Savings | Should -Be $case.Saving
            $rec.Confidence | Should -BeExactly 'Medium'
            $rec.Metadata.ArchiveCapacityBasis | Should -BeExactly $case.Capacity
            $rec.Metadata.ExchangeTargetSkus | Should -Contain $case.Target
            if ($case.RequiresEoa) {
                $rec.Metadata.RequiredArchiveSkus | Should -Be @('EXCHANGEARCHIVE_ADDON')
            } else {
                $rec.Metadata.ContainsKey('RequiredArchiveSkus') | Should -BeFalse
            }
            if ($case.Warn) {
                $row.Assessment | Should -Match 'Office is activated on 2 Windows/Mac devices'
                $row.Assessment | Should -Match 'confirm.*desktop Office needs before changing licen[cs]es'
            } else {
                $row.Assessment | Should -Not -Match 'desktop Office needs before changing licen[cs]es'
            }
        }
    }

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
        $rec.Text | Should -Match 'supports 2 GB mailbox'
        $rec.Text | Should -Match 'Exchange Online Archiving'
        $rec.Text | Should -Not -Match 'Entra P1.*factored|AAD_PREMIUM'
    }

    It 'formats archive measurements to two decimal places without changing the stored reading or capacity gate' {
        $ctx = New-FkaCtx -ArchiveSizeMB (1234.5678d)
        $rec = Get-Fka080 $ctx

        $rec.Tag | Should -BeExactly 'FRONTLINE_RESCUE'
        $rec.Metadata.ArchiveCapacityBasis | Should -BeExactly 'MeasuredNative50'
        $rec.Text | Should -Match '1234\.57 MB'
        $rec.Text | Should -Not -Match '1234\.5678 MB'
        $ctx.ArchiveSizeMB | Should -Be (1234.5678d)
    }

    It 'keeps tiny positive, exact zero, and near-boundary archive displays truthful' {
        $tinyCtx = New-FkaCtx -ArchiveSizeMB (0.004d)
        $zeroCtx = New-FkaCtx -ArchiveSizeMB ([decimal]0)
        $nearCtx = New-FkaCtx -ArchiveSizeMB (51199.999d)

        $tiny = Get-Fka080 $tinyCtx
        $zero = Get-Fka080 $zeroCtx
        $near = Get-Fka080 $nearCtx

        $tiny.Text | Should -Match '<0\.01 MB'
        $tiny.Text | Should -Not -Match 'measured at 0 MB'
        $zero.Text | Should -Match 'measured at 0 MB'
        $zero.Text | Should -Not -Match '<0\.01 MB'
        $near.Tag | Should -BeExactly 'FRONTLINE_RESCUE'
        $near.Metadata.ArchiveCapacityBasis | Should -BeExactly 'MeasuredNative50'
        $near.Text | Should -Match 'measured at <51200 MB'
        $near.Text | Should -Not -Match 'measured at 51200 MB'
        $nearCtx.ArchiveSizeMB | Should -Be (51199.999d)
    }

    It 'keeps explicit E1 and Business Basic mailbox quotas on native archive rescues' {
        $enterprise = Get-Fka080 (New-FkaCtx -ArchiveSizeMB 100)
        $businessTenant = New-FkaTenant
        $businessTenant.TenantFamily = 'Business'
        $business = Get-Fka080 (New-FkaCtx -Skus @('SPB') -ArchiveSizeMB 100) $businessTenant

        $enterprise.Text | Should -Match 'supports 50 GB mailbox'
        $business.Text | Should -Match 'supports 100 GB mailbox'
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

    It 'prices a replacement EOA when an earlier card claims the held add-on for a reason of its own' {
        $claim = @{ Tag = 'DUPLICATE'; Category = 'Stub'; Tier = 2; Confidence = 'High'; Priority = 60; DependsOn = @(); Evaluate = {
            param($ctx, $pr, $tenant)
            $r = [Recommendation]::new(); $r.Tag = 'DUPLICATE'; $r.Text = 'stub'; $r.Savings = 31.2; $r.Confidence = 'High'; $r.Tier = 2
            $r.Metadata = @{ FlaggedSkus = [string[]]@('EXCHANGEARCHIVE_ADDON') }
            return $r
        } }
        $ctx = New-FkaCtx -Skus @('SPE_E3','EXCHANGEARCHIVE_ADDON') -ArchiveSizeMB 60000
        $rec = @(Invoke-Scenarios -Scenarios @($claim,$script:fka080) -Context $ctx -TenantContext (New-FkaTenant) | Where-Object Tag -eq 'FRONTLINE_RESCUE')[0]
        $rec.Savings | Should -Be ([math]::Round(((Get-SkuMonthlyPrice 'SPE_E3') - (Get-SkuMonthlyPrice 'STANDARDPACK') - (Get-SkuMonthlyPrice 'EXCHANGEARCHIVE_ADDON')) * 12, 2))
        $rec.Metadata.ArchiveCapacityBasis | Should -BeExactly 'PurchasedModernEoa'
    }

    It 'keeps the held EOA and prices no second one when 070 claims it only because of the suite that moves (register item 74)' {
        $ctx = New-FkaCtx -Skus @('SPE_E3','EXCHANGEARCHIVE_ADDON') -ArchiveSizeMB 60000
        $all = @(Invoke-Scenarios -Scenarios @($script:fka070,$script:fka080) -Context $ctx -TenantContext (New-FkaTenant))
        @($all | Where-Object { $_.Tag -in @('DUPLICATE','DUPLICATE_REVIEW') }).Count | Should -Be 0
        @($all | Where-Object Tag -eq 'DUPLICATE_NOTE')[0].Metadata['KeptWithMovedPlan'] | Should -Be @('EXCHANGEARCHIVE_ADDON')
        $rec = @($all | Where-Object Tag -eq 'FRONTLINE_RESCUE')[0]
        $rec.Savings | Should -Be ([math]::Round(((Get-SkuMonthlyPrice 'SPE_E3') - (Get-SkuMonthlyPrice 'STANDARDPACK')) * 12, 2))
        $rec.Metadata.ArchiveCapacityBasis | Should -BeExactly 'RetainedModernEoa'
        $rec.Metadata.ExchangeTargetSkus | Should -Not -Contain 'EXCHANGEARCHIVE_ADDON' -Because 'a held license is not bought again'
    }

    It 'treats a trusted measured zero as a provisioned archive even when historical presence flags are stale' {
        $ctx = New-FkaCtx -ArchiveSizeMB 0 -HasArchiveMailbox $false -ArchiveStatus 'None'
        $rec = Get-Fka080 $ctx
        $rec.Tag | Should -BeExactly 'FRONTLINE_RESCUE'
        $rec.Text | Should -Match '0 MB'
        $rec.Metadata.ArchiveCapacityBasis | Should -BeExactly 'MeasuredNative50'
    }

    It 'preserves archive coverage for cross-premises evidence and unresolved failed size reads' {
        $crossPremises = New-FkaCtx -ArchiveSizeMB $null -HasArchiveMailbox $false -ArchiveStatus 'None'
        $crossPremises.HasCrossPremisesArchive = $true
        $crossPremises.MissingDataSources = @('ArchiveSize')
        $crossPremisesRec = Get-Fka080 $crossPremises
        $crossPremisesRec.Tag | Should -BeExactly 'FRONTLINE_RESCUE'
        $crossPremisesRec.Metadata.ExchangeTargetSkus | Should -Contain 'EXCHANGEARCHIVE_ADDON'

        $unresolved = New-FkaCtx -ArchiveSizeMB $null -HasArchiveMailbox $false -ArchiveStatus 'None'
        $unresolved.MissingDataSources = @('ArchiveSize')
        $unresolvedRec = Get-Fka080 $unresolved
        $unresolvedRec.Tag | Should -BeExactly 'FRONTLINE_RESCUE'
        $unresolvedRec.Metadata.ExchangeTargetSkus | Should -Contain 'EXCHANGEARCHIVE_ADDON'
        $unresolvedRec.Text | Should -Match 'Archive presence and size could not be measured this run'
        $unresolvedRec.Text | Should -Not -Match 'active archive'

        foreach ($badReading in @('bad', [decimal]-1)) {
            $malformed = New-FkaCtx -ArchiveSizeMB $badReading -HasArchiveMailbox $false -ArchiveStatus 'None'
            $malformed.MissingDataSources = @()
            $malformedRec = Get-Fka080 $malformed
            $malformedRec.Tag | Should -BeExactly 'FRONTLINE_RESCUE'
            $malformedRec.Metadata.ExchangeTargetSkus | Should -Contain 'EXCHANGEARCHIVE_ADDON'
            $malformedRec.Text | Should -Match 'Archive presence and size could not be measured this run'
        }

        $absent = New-FkaCtx -ArchiveSizeMB $null -HasArchiveMailbox $false -ArchiveStatus 'None'
        $absent.MissingDataSources = @()
        (Get-Fka080 $absent) | Should -BeNullOrEmpty -Because 'confirmed absence must remain on the ordinary Frontline path'
    }

    It 'requires expanded capacity for an auto-expanding archive even when its retained reading is below 50 GB' {
        $rec = Get-Fka080 (New-FkaCtx -ArchiveSizeMB 100 -AutoExpandingArchive $true)
        $rec.Tag | Should -BeExactly 'FRONTLINE_RESCUE'
        $rec.Metadata.ArchiveCapacityBasis | Should -BeExactly 'PurchasedModernEoa'
        $rec.Metadata.ExchangeTargetSkus | Should -Contain 'EXCHANGEARCHIVE_ADDON'
    }

    It 'reuses a verified authored-zero modern EOA that duplicate detection does not positively claim' {
        $prices = $script:fkaSkuData.MonthlyPrices
        $prices.ContainsKey('EXCHANGEARCHIVE_ADDON') | Should -BeTrue -Because 'this test restores an existing catalogue row'
        $saved = $prices['EXCHANGEARCHIVE_ADDON']
        try {
            $prices['EXCHANGEARCHIVE_ADDON'] = [decimal]0
            $ctx = New-FkaCtx -Skus @('SPE_E3','EXCHANGEARCHIVE_ADDON') -ArchiveSizeMB 60000
            $all = @(Invoke-Scenarios -Scenarios @($script:fka070,$script:fka080) -Context $ctx -TenantContext (New-FkaTenant))
            @($all | Where-Object { $_.Tag -in @('DUPLICATE','DUPLICATE_REVIEW') -and $_.Savings -gt 0 }).Count | Should -Be 0
            $rec = @($all | Where-Object Tag -eq 'FRONTLINE_RESCUE')[0]
            $rec.Savings | Should -Be ([math]::Round(((Get-SkuMonthlyPrice 'SPE_E3') - (Get-SkuMonthlyPrice 'STANDARDPACK')) * 12, 2))
            $rec.Metadata.ArchiveCapacityBasis | Should -BeExactly 'RetainedModernEoa'
            $rec.Metadata.RequiredArchiveSkus | Should -Be @('EXCHANGEARCHIVE_ADDON')
            $rec.Metadata.ExchangeTargetSkus | Should -Not -Contain 'EXCHANGEARCHIVE_ADDON'
            $rec.Text | Should -Match 'replacement license purchases cost'
            $rec.Text | Should -Match "retained Exchange Online Archiving add-on remains separately licensed at $([char]0x20AC)0[.,]00/mo"
            $rec.Text | Should -Not -Match 'complete target costs'
        } finally { $prices['EXCHANGEARCHIVE_ADDON'] = $saved }
    }

    It 'labels paid and unpriced retained EOA separately from Frontline replacement purchases' {
        $prices = $script:fkaSkuData.MonthlyPrices
        $prices.ContainsKey('EXCHANGEARCHIVE_ADDON') | Should -BeTrue -Because 'this test restores an existing catalogue row'
        $saved = $prices['EXCHANGEARCHIVE_ADDON']
        try {
            $ctx = New-FkaCtx -Skus @('SPE_E3','EXCHANGEARCHIVE_ADDON') -ArchiveSizeMB 60000
            $paid = Get-Fka080 $ctx
            $paid.Savings | Should -Be ([math]::Round(((Get-SkuMonthlyPrice 'SPE_E3') - (Get-SkuMonthlyPrice 'STANDARDPACK')) * 12, 2))
            $paid.Text | Should -Match "replacement license purchases cost $([char]0x20AC)$((Get-SkuMonthlyPrice 'STANDARDPACK').ToString('N2', [cultureinfo]::InvariantCulture))/mo"
            $paid.Text | Should -Match "retained Exchange Online Archiving add-on remains separately licensed at $([char]0x20AC)$($saved.ToString('N2', [cultureinfo]::InvariantCulture))/mo"
            $paid.Text | Should -Not -Match 'complete target costs'

            [void]$prices.Remove('EXCHANGEARCHIVE_ADDON')
            $unpriced = Get-Fka080 $ctx
            $unpriced.Savings | Should -Be $paid.Savings
            $unpriced.Text | Should -Match 'retained Exchange Online Archiving add-on remains separately licensed; its price is unavailable'
            $unpriced.Text | Should -Not -Match "retained Exchange Online Archiving.*$([char]0x20AC)0[.,]00"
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
            $missingRec.Text | Should -Not -Match "[$([char]0x20AC)`$]\s*0[.,]00/mo"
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
            $sourceMissing.Text | Should -Not -Match "[$([char]0x20AC)`$]\s*0[.,]00/mo"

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
        $rec.Text | Should -Match 'If no hold or retention policy applies, the price difference would be'
        $rec.Text | Should -Not -Match 'Potential savings:'
        $rec.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
    }
}

Describe 'Issue 278 Exchange Kiosk archive target and downstream ownership' {
    It 'keeps measured-zero, positive, and unmeasured active archives on Kiosk plus a verified retained modern EOA' {
        foreach ($case in @(
            @{ Mb=[decimal]0; Has=$false; Status='None'; MailboxHas='False'; Needle='0 MB' },
            @{ Mb=[decimal]100; Has=$true; Status='Active'; MailboxHas='True'; Needle='100 MB' },
            @{ Mb=$null; Has=$true; Status='Active'; MailboxHas='True'; Needle='could not be measured' }
        )) {
            $ctx = New-Fka205Ctx -ArchiveSizeMB $case.Mb -HasArchiveMailbox $case.Has `
                -ArchiveStatus $case.Status -MailboxHasArchive $case.MailboxHas
            $rec = @(@(Invoke-Scenarios -Scenarios @($script:fka205) -Context $ctx -TenantContext (New-Fka205Tenant)) |
                Where-Object Tag -eq 'EXO_KIOSK')[0]
            $rec | Should -Not -BeNullOrEmpty
            $rec.Savings | Should -Be (21.24d)
            $rec.Text | Should -Match $case.Needle
            $rec.Text | Should -Match 'Exchange Online Archiving'
            $rec.Metadata.FlaggedSkus | Should -Be @('EXCHANGESTANDARD')
            $rec.Metadata.ExchangeTargetSkus | Should -Be @('EXCHANGEDESKLESS')
            $rec.Metadata.RequiredArchiveSkus | Should -Be @('EXCHANGEARCHIVE_ADDON')
            $rec.Text | Should -Match "Exchange Kiosk costs $([char]0x20AC)$((Get-SkuMonthlyPrice 'EXCHANGEDESKLESS').ToString('N2', [cultureinfo]::InvariantCulture))/mo as the replacement license"
            $rec.Text | Should -Match "retained Exchange Online Archiving add-on remains separately licensed at $([char]0x20AC)$((Get-SkuMonthlyPrice 'EXCHANGEARCHIVE_ADDON').ToString('N2', [cultureinfo]::InvariantCulture))/mo"
        }
    }

    It 'labels authored-zero and unpriced retained EOA separately from the Kiosk base' {
        $prices = $script:fkaSkuData.MonthlyPrices
        $prices.ContainsKey('EXCHANGEARCHIVE_ADDON') | Should -BeTrue -Because 'this test restores an existing catalogue row'
        $saved = $prices['EXCHANGEARCHIVE_ADDON']
        try {
            $prices['EXCHANGEARCHIVE_ADDON'] = [decimal]0
            $ctx = New-Fka205Ctx -ArchiveSizeMB 100
            $zero = @(@(Invoke-Scenarios -Scenarios @($script:fka205) -Context $ctx -TenantContext (New-Fka205Tenant)) |
                Where-Object Tag -eq 'EXO_KIOSK')[0]
            $zero.Savings | Should -Be (21.24d)
            $zero.Text | Should -Match "Exchange Kiosk costs $([char]0x20AC)1[.,]73/mo as the replacement license"
            $zero.Text | Should -Match "retained Exchange Online Archiving add-on remains separately licensed at $([char]0x20AC)0[.,]00/mo"

            [void]$prices.Remove('EXCHANGEARCHIVE_ADDON')
            $unpriced = @(@(Invoke-Scenarios -Scenarios @($script:fka205) -Context $ctx -TenantContext (New-Fka205Tenant)) |
                Where-Object Tag -eq 'EXO_KIOSK')[0]
            $unpriced.Savings | Should -Be (21.24d)
            $unpriced.Text | Should -Match 'retained Exchange Online Archiving add-on remains separately licensed; its price is unavailable'
            $unpriced.Text | Should -Not -Match "retained Exchange Online Archiving.*$([char]0x20AC)0[.,]00"

            $savedKiosk = $prices['EXCHANGEDESKLESS']
            try {
                [void]$prices.Remove('EXCHANGEDESKLESS')
                $missingKiosk = @(@(Invoke-Scenarios -Scenarios @($script:fka205) -Context $ctx -TenantContext (New-Fka205Tenant)) |
                    Where-Object Tag -eq 'EXO_KIOSK')[0]
                $missingKiosk.Savings | Should -Be 0
                $missingKiosk.Text | Should -Match 'Exchange Kiosk target price is not in the current price list'
                $missingKiosk.Text | Should -Match 'retained Exchange Online Archiving add-on remains separately licensed; its price is unavailable'
            } finally { $prices['EXCHANGEDESKLESS'] = $savedKiosk }
        } finally { $prices['EXCHANGEARCHIVE_ADDON'] = $saved }
    }

    It 'keeps a held archiving add-on whose archive plan is switched off as the retained half of the Kiosk target (2026-10-01)' {
        # It is held and paid for: pricing a NEW add-on beside it charged the holder twice and
        # wiped the saving. The card books the same Plan 1 -> Kiosk delta as with the plan on, and
        # says the archive needs switching back on to stay protected.
        $on = @(@(Invoke-Scenarios -Scenarios @($script:fka205) -Context (New-Fka205Ctx -ArchiveSizeMB 100) -TenantContext (New-Fka205Tenant)) | Where-Object Tag -eq 'EXO_KIOSK')[0]
        $off = @(@(Invoke-Scenarios -Scenarios @($script:fka205) -Context (New-Fka205Ctx -Disabled @('EXCHANGE_ARCHIVE') -ArchiveSizeMB 100) -TenantContext (New-Fka205Tenant -Disabled @('EXCHANGE_ARCHIVE'))) | Where-Object Tag -eq 'EXO_KIOSK')[0]
        $on | Should -Not -BeNullOrEmpty
        $off | Should -Not -BeNullOrEmpty
        [decimal]$on.Savings | Should -BeGreaterThan 0 -Because 'CONTROL: the add-on on is a retained archive license'
        $off.Savings | Should -Be $on.Savings
        $off.Confidence | Should -Be $on.Confidence
        $off.Text | Should -Match 'Its archive plan is switched off for this account, and switching it back on is what keeps the archive protected on Exchange Kiosk\.'
        $off.Text | Should -Not -Match 'paired with Exchange Online Archiving'
        $on.Text | Should -Not -Match 'switched off'
    }
    It 'prices a new EOA candidate without booking a negative result, and distinguishes unknown-provenance, legacy, missing, and authored-zero components' {
        $prices = $script:fkaSkuData.MonthlyPrices
        $savedEoa = $prices['EXCHANGEARCHIVE_ADDON']
        try {
            foreach ($case in @(
                @{ Ctx=New-Fka205Ctx -Skus @('EXCHANGESTANDARD') -ArchiveSizeMB 100; Tenant=New-Fka205Tenant },
                @{ Ctx=New-Fka205Ctx -ArchiveSizeMB 100; Tenant=New-Fka205Tenant -NoDisabledMap },
                @{ Ctx=New-Fka205Ctx -Skus @('EXCHANGESTANDARD','EXCHANGEARCHIVE') -ArchiveSizeMB 100; Tenant=New-Fka205Tenant }
            )) {
                $rec = @(@(Invoke-Scenarios -Scenarios @($script:fka205) -Context $case.Ctx -TenantContext $case.Tenant) |
                    Where-Object Tag -eq 'EXO_KIOSK')[0]
                $rec | Should -Not -BeNullOrEmpty
                $rec.Savings | Should -Be 0
                $rec.Confidence | Should -BeExactly 'Review'
                $rec.Text | Should -Match 'Exchange Online Archiving'
                $rec.Text | Should -Not -Match 'Savings:'
                $rec.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
            }

            [void]$prices.Remove('EXCHANGEARCHIVE_ADDON')
            $missingCtx = New-Fka205Ctx -Skus @('EXCHANGESTANDARD') -ArchiveSizeMB 100
            $missing = @(@(Invoke-Scenarios -Scenarios @($script:fka205) -Context $missingCtx -TenantContext (New-Fka205Tenant)) |
                Where-Object Tag -eq 'EXO_KIOSK')[0]
            $missing.Savings | Should -Be 0
            $missing.Text | Should -Match 'not in the current price list|missing price'
            $missing.Text | Should -Not -Match "[$([char]0x20AC)`$]\s*0[.,]00"

            $prices['EXCHANGEARCHIVE_ADDON'] = [decimal]0
            $freeCtx = New-Fka205Ctx -Skus @('EXCHANGESTANDARD') -ArchiveSizeMB 100
            $free = @(@(Invoke-Scenarios -Scenarios @($script:fka205) -Context $freeCtx -TenantContext (New-Fka205Tenant)) |
                Where-Object Tag -eq 'EXO_KIOSK')[0]
            $free.Savings | Should -Be (21.24d)
            $free.Metadata.RequiredArchiveSkus | Should -Be @('EXCHANGEARCHIVE_ADDON')
        } finally { $prices['EXCHANGEARCHIVE_ADDON'] = $savedEoa }
    }

    It 'names every missing price required to quantify an archive-safe Kiosk target' {
        $prices = $script:fkaSkuData.MonthlyPrices
        $savedP1 = $prices['EXCHANGESTANDARD']
        $savedKiosk = $prices['EXCHANGEDESKLESS']
        $savedEoa = $prices['EXCHANGEARCHIVE_ADDON']
        try {
            [void]$prices.Remove('EXCHANGESTANDARD')
            [void]$prices.Remove('EXCHANGEDESKLESS')
            [void]$prices.Remove('EXCHANGEARCHIVE_ADDON')
            $ctx = New-Fka205Ctx -Skus @('EXCHANGESTANDARD') -ArchiveSizeMB 100
            $rec = @(@(Invoke-Scenarios -Scenarios @($script:fka205) -Context $ctx -TenantContext (New-Fka205Tenant)) |
                Where-Object Tag -eq 'EXO_KIOSK')[0]
            $rec.Savings | Should -Be 0
            $rec.Confidence | Should -BeExactly 'Review'
            $rec.Text | Should -Match 'Missing prices: held Exchange Plan 1, Exchange Kiosk target, and required Exchange Online Archiving\.'
            $rec.Text | Should -Not -Match "[$([char]0x20AC)`$]\s*0[.,]00"
        } finally {
            $prices['EXCHANGESTANDARD'] = $savedP1
            $prices['EXCHANGEDESKLESS'] = $savedKiosk
            $prices['EXCHANGEARCHIVE_ADDON'] = $savedEoa
        }
    }

    It 'does not treat a failed archive-size read with stale negative flags as confirmed absence' {
        $retainedCtx = New-Fka205Ctx -ArchiveSizeMB $null -HasArchiveMailbox $false -ArchiveStatus 'None' -MailboxHasArchive 'False'
        $retainedCtx.MissingDataSources = @('ArchiveSize')
        $retained = @(@(Invoke-Scenarios -Scenarios @($script:fka205) -Context $retainedCtx -TenantContext (New-Fka205Tenant)) |
            Where-Object Tag -eq 'EXO_KIOSK')[0]
        $retained.Savings | Should -Be (21.24d)
        $retained.Metadata.RequiredArchiveSkus | Should -Be @('EXCHANGEARCHIVE_ADDON')
        $retained.Text | Should -Match 'presence and size could not be measured'

        $purchaseCtx = New-Fka205Ctx -Skus @('EXCHANGESTANDARD') -ArchiveSizeMB $null `
            -HasArchiveMailbox $false -ArchiveStatus 'None' -MailboxHasArchive 'False'
        $purchaseCtx.MissingDataSources = @('ArchiveSize')
        $purchase = @(@(Invoke-Scenarios -Scenarios @($script:fka205) -Context $purchaseCtx -TenantContext (New-Fka205Tenant)) |
            Where-Object Tag -eq 'EXO_KIOSK')[0]
        $purchase.Savings | Should -Be 0
        $purchase.Text | Should -Match 'Exchange Online Archiving'
        $purchase.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse

        foreach ($badReading in @('bad', [decimal]-1)) {
            $malformedCtx = New-Fka205Ctx -ArchiveSizeMB $badReading -HasArchiveMailbox $false `
                -ArchiveStatus 'None' -MailboxHasArchive 'False'
            $malformedCtx.MissingDataSources = @()
            $malformed = @(@(Invoke-Scenarios -Scenarios @($script:fka205) -Context $malformedCtx -TenantContext (New-Fka205Tenant)) |
                Where-Object Tag -eq 'EXO_KIOSK')[0]
            $malformed.Savings | Should -Be (21.24d)
            $malformed.Metadata.RequiredArchiveSkus | Should -Be @('EXCHANGEARCHIVE_ADDON')
            $malformed.Text | Should -Match 'presence and size could not be measured'
        }
    }

    It 'does not misrepresent a real 070 Plan2 overlap as an EOA-only surviving-provider case' {
        $ctx = New-Fka205Ctx -Skus @('SPE_E3','EXCHANGESTANDARD','EXCHANGEARCHIVE_ADDON') -ArchiveSizeMB 100
        $all = @(Invoke-Scenarios -Scenarios @($script:fka070,$script:fka205) -Context $ctx -TenantContext (New-Fka205Tenant))
        $claimed = @($all | Where-Object { $_.Tag -in @('DUPLICATE','DUPLICATE_REVIEW') -and $_.Savings -gt 0 } |
            ForEach-Object { $_.Metadata.FlaggedSkus })
        $claimed | Should -Contain 'EXCHANGEARCHIVE_ADDON'
        $claimed | Should -Contain 'EXCHANGESTANDARD'
        @($all | Where-Object Tag -eq 'EXO_KIOSK').Count | Should -Be 0 -Because 'the real producer owns Plan 1 as well as EOA; there is no EOA-only continuation to price'
    }

    It 'defers Kiosk when a positive legacy-service whole-stack route already removes Plan 1 and EOA' {
        foreach ($case in @(
            @{ Skus=@('EXCHANGESTANDARD','EXCHANGEARCHIVE_ADDON'); Mb=[decimal]0; Expected=31.2d },
            @{ Skus=@('EXCHANGESTANDARD','EXCHANGEARCHIVE_ADDON'); Mb=[decimal]100; Expected=31.2d },
            @{ Skus=@('EXCHANGESTANDARD','EXCHANGEARCHIVE_ADDON','AAD_PREMIUM'); Mb=[decimal]51200; Expected=67.32d }
        )) {
            $ctx = New-Fka205Ctx -Skus $case.Skus -ArchiveSizeMB $case.Mb
            $ctx.EmailApp = [PSCustomObject]@{ 'POP3 App'='True'; 'IMAP4 App'=$false; 'SMTP App'=$false }
            $ctx.EmailClientsStr = 'POP3'
            # POP3 and nothing else: no workload counters and no Office web use (the fixture's base is an
            # OWA user; 130 reads web Office use as a person at work since 2026-10-03).
            $ctx.TeamsTotal = 0; $ctx.ODTotal = 0; $ctx.SPTotal = 0; $ctx.UsesWeb = $false
            $all = @(Invoke-Scenarios -Scenarios @($script:fka070,$script:fka130,$script:fka205,$script:fka210,$script:fka278) `
                -Context $ctx -TenantContext (New-Fka205Tenant))
            $legacy = @($all | Where-Object Tag -eq 'LEGACY_SERVICE')[0]
            $legacy.Savings | Should -Be $case.Expected
            $legacy.Metadata.WholeStackRemovedSkus | Should -Contain 'EXCHANGESTANDARD'
            $legacy.Metadata.WholeStackRemovedSkus | Should -Contain 'EXCHANGEARCHIVE_ADDON'
            @($all | Where-Object Tag -eq 'EXO_KIOSK').Count | Should -Be 0
            ((ConvertTo-StableDecimal @($all | Measure-Object Savings -Sum).Sum)) | Should -Be $case.Expected
        }
    }

    It 'releases Kiosk when the legacy-service route is Review-only and owns no source SKU' {
        foreach ($mb in @([decimal]51200, $null)) {
            $ctx = New-Fka205Ctx -ArchiveSizeMB $mb
            $ctx.EmailApp = [PSCustomObject]@{ 'POP3 App'='True'; 'IMAP4 App'=$false; 'SMTP App'=$false }
            $ctx.EmailClientsStr = 'POP3'
            # No web use either, so 130's zero below is the unmeasured-archive Review, not a person at work.
            $ctx.TeamsTotal = 0; $ctx.ODTotal = 0; $ctx.SPTotal = 0; $ctx.UsesWeb = $false
            $all = @(Invoke-Scenarios -Scenarios @($script:fka070,$script:fka130,$script:fka205,$script:fka210,$script:fka278) `
                -Context $ctx -TenantContext (New-Fka205Tenant))
            $legacy = @($all | Where-Object Tag -eq 'LEGACY_SERVICE')[0]
            $legacy.Savings | Should -Be 0
            $legacy.Text | Should -Not -Match 'activity beyond email' -Because 'the zero must come from the archive reading this test is about'
            $legacy.Metadata.ContainsKey('WholeStackRemovedSkus') | Should -BeFalse
            $kiosk = @($all | Where-Object Tag -eq 'EXO_KIOSK')[0]
            $kiosk.Savings | Should -Be (21.24d)
            $kiosk.Metadata.RequiredArchiveSkus | Should -Be @('EXCHANGEARCHIVE_ADDON')
        }
    }

    It 'keeps the realizable legacy residual plus bare Kiosk move when archive absence is proven' {
        $ctx = New-Fka205Ctx -ArchiveSizeMB $null -HasArchiveMailbox $false -ArchiveStatus 'None' -MailboxHasArchive 'False'
        $ctx.EmailApp = [PSCustomObject]@{ 'POP3 App'='True'; 'IMAP4 App'=$false; 'SMTP App'=$false }
        $ctx.EmailClientsStr = 'POP3'
        $ctx.TeamsTotal = 0; $ctx.ODTotal = 0; $ctx.SPTotal = 0; $ctx.UsesWeb = $false
        $ctx.MissingDataSources = @()
        $all = @(Invoke-Scenarios -Scenarios @($script:fka070,$script:fka130,$script:fka205,$script:fka210,$script:fka278) `
            -Context $ctx -TenantContext (New-Fka205Tenant))
        $legacy = @($all | Where-Object Tag -eq 'LEGACY_SERVICE')[0]
        $kiosk = @($all | Where-Object Tag -eq 'EXO_KIOSK')[0]
        $legacy.Savings | Should -Be (31.2d)
        $kiosk.Savings | Should -Be (21.24d)
        $kiosk.Metadata.ContainsKey('RequiredArchiveSkus') | Should -BeFalse
        $kiosk.Text | Should -Not -Match 'retained Exchange Online Archiving add-on remains separately licensed'
        @($all | Where-Object Tag -eq 'OVER_LICENSED_ARCHIVE').Count | Should -Be 0
        ((ConvertTo-StableDecimal @($all | Measure-Object Savings -Sum).Sum)) | Should -Be (52.44d)
    }

    It 'does not assert OWA-only usage on a non-positive archive bundle when client evidence is unavailable' {
        $tenant = New-Fka205Tenant
        $tenant.AvailableData = @($tenant.AvailableData | Where-Object { $_ -ne 'EmailAppUsageData' })
        $ctx = New-Fka205Ctx -Skus @('EXCHANGESTANDARD') -ArchiveSizeMB 100
        $rec = @(@(Invoke-Scenarios -Scenarios @($script:fka205) -Context $ctx -TenantContext $tenant) |
            Where-Object Tag -eq 'EXO_KIOSK')[0]
        $rec.Savings | Should -Be 0
        $rec.Text | Should -Match 'client usage could not be measured'
        $rec.Text | Should -Not -Match 'uses OWA only'
    }

    It 'protects a required retained EOA from 210 and prevents 278 from re-pricing the claimed Plan 1' {
        $ctx = New-Fka205Ctx -Skus @('EXCHANGESTANDARD','O365_BUSINESS','EXCHANGEARCHIVE_ADDON') `
            -ArchiveSizeMB 0 -HasArchiveMailbox $false -ArchiveStatus 'None' -MailboxHasArchive 'False'
        $all = @(Invoke-Scenarios -Scenarios @($script:fka205,$script:fka210,$script:fka278) -Context $ctx -TenantContext (New-Fka205Tenant))
        $kiosk = @($all | Where-Object Tag -eq 'EXO_KIOSK')[0]
        $kiosk.Savings | Should -Be (21.24d)
        $kiosk.Metadata.RequiredArchiveSkus | Should -Be @('EXCHANGEARCHIVE_ADDON')
        @($all | Where-Object Tag -in @('OVER_LICENSED_ARCHIVE','REDUNDANT_ARCHIVE')).Count | Should -Be 0
        @($all | Where-Object Tag -eq 'BUNDLE_OPPORTUNITY').Count | Should -Be 0
    }

    It 'keeps the bare-Kiosk and independent archive-removal claims when archive absence is proven' {
        $ctx = New-Fka205Ctx -ArchiveSizeMB $null -HasArchiveMailbox $false -ArchiveStatus 'None' -MailboxHasArchive 'False'
        $all = @(Invoke-Scenarios -Scenarios @($script:fka205,$script:fka210) -Context $ctx -TenantContext (New-Fka205Tenant))
        $kiosk = @($all | Where-Object Tag -eq 'EXO_KIOSK')[0]
        $archive = @($all | Where-Object Tag -eq 'OVER_LICENSED_ARCHIVE')[0]
        $kiosk.Savings | Should -Be (21.24d)
        $kiosk.Metadata.ContainsKey('RequiredArchiveSkus') | Should -BeFalse
        $kiosk.Text | Should -Match 'Exchange Kiosk without the Exchange Online Archiving add-on'
        $archive.Savings | Should -Be (31.2d)
        ($kiosk.Savings + $archive.Savings) | Should -Be (52.44d)
    }

    It 'releases 210 and 278 when client provenance makes 205 Review-only' {
        $tenant = New-Fka205Tenant
        $tenant.AvailableData = @($tenant.AvailableData | Where-Object { $_ -ne 'EmailAppUsageData' })
        $ctx = New-Fka205Ctx -Skus @('EXCHANGESTANDARD','O365_BUSINESS','EXCHANGEARCHIVE_ADDON') `
            -ArchiveSizeMB 0 -HasArchiveMailbox $false -ArchiveStatus 'None' -MailboxHasArchive 'False'
        $all = @(Invoke-Scenarios -Scenarios @($script:fka205,$script:fka210,$script:fka278) -Context $ctx -TenantContext $tenant)
        $kiosk = @($all | Where-Object Tag -eq 'EXO_KIOSK')[0]
        $archive = @($all | Where-Object Tag -eq 'OVER_LICENSED_ARCHIVE')[0]
        $bundle = @($all | Where-Object Tag -eq 'BUNDLE_OPPORTUNITY')[0]
        $kiosk.Savings | Should -Be 0
        $kiosk.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
        $archive.Savings | Should -Be (31.2d)
        $bundle.Savings | Should -Be (27.72d)
        ($archive.Savings + $bundle.Savings) | Should -Be (58.92d)
    }
}
