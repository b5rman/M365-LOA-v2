BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
    $script:garSkuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."

    function script:New-GarCtx {
        param(
            [AllowNull()]$ArchiveSizeMB,
            [decimal]$MailboxSizeMB = 1000,
            [switch]$Archive,
            [switch]$AutoExp,
            [switch]$Hold
        )
        [PSCustomObject]@{
            UPN = 'guest@contoso.com'; MailboxSizeMB = $MailboxSizeMB
            MissingDataSources = @(); IsLitigationHold = [bool]$Hold
            HasArchiveMailbox = [bool]$Archive; ArchiveStatus = if ($Archive) { 'Active' } else { 'None' }
            AutoExpandingArchive = [bool]$AutoExp; ArchiveSizeMB = $ArchiveSizeMB
        }
    }
    function script:New-GarTenant([string[]]$Disabled = @()) {
        @{ SkuData = $script:garSkuData; UserDisabledPlansMap = @{ 'guest@contoso.com' = [string[]]$Disabled } }
    }
    function script:Copy-GarSkuData([hashtable]$Prices) {
        @{
            FriendlyNames = $script:garSkuData.FriendlyNames
            SuiteIncludes = $script:garSkuData.SuiteIncludes
            MonthlyPrices = $Prices
        }
    }
}

Describe 'Get-MailboxReplacementPlan archive capacity and price selection' {
    It 'keeps native Plan 1 for measured zero and below 50 GB, then requires expanded rights at and above 50 GB' {
        foreach ($mb in @([decimal]0, [decimal]51199)) {
            $leg = Get-MailboxReplacementPlan -Ctx (New-GarCtx -Archive -ArchiveSizeMB $mb) -Skus @('SPE_E3') -SkuData $script:garSkuData
            $leg.Skus | Should -Be @('EXCHANGESTANDARD')
            $leg.MonthlyCost | Should -Be ([decimal]3.50)
            $leg.PriceKnown | Should -BeTrue
        }
        foreach ($mb in @([decimal]51200, [decimal]51201)) {
            $leg = Get-MailboxReplacementPlan -Ctx (New-GarCtx -Archive -ArchiveSizeMB $mb) -Skus @('SPE_E3') -SkuData $script:garSkuData
            $leg.Skus | Should -Be @('EXCHANGESTANDARD','EXCHANGEARCHIVE_ADDON')
            $leg.MonthlyCost | Should -Be ([decimal]6.10)
            $leg.Name | Should -BeExactly 'Exchange Online Plan 1 + Exchange Online Archiving'
        }
        $edge = Get-MailboxReplacementPlan -Ctx (New-GarCtx -Archive -ArchiveSizeMB 51200) -Skus @('SPE_E3') -SkuData $script:garSkuData
        $edge.Reason | Should -Match 'does not meet the under-50 GB native archive gate'
        $edge.Reason | Should -Not -Match 'does not fit'
        $above = Get-MailboxReplacementPlan -Ctx (New-GarCtx -Archive -ArchiveSizeMB 51201) -Skus @('SPE_E3') -SkuData $script:garSkuData
        $above.Reason | Should -Match 'does not fit'
    }

    It 'uses the cheaper eligible expanded combination for an unknown active archive, auto-expansion, and a confirmed hold' {
        $contexts = @(
            (New-GarCtx -Archive -ArchiveSizeMB $null),
            (New-GarCtx -Archive -AutoExp -ArchiveSizeMB 100),
            (New-GarCtx -Hold -ArchiveSizeMB $null)
        )
        foreach ($ctx in $contexts) {
            $leg = Get-MailboxReplacementPlan -Ctx $ctx -Skus @('SPE_E3') -SkuData $script:garSkuData
            $leg.Skus | Should -Be @('EXCHANGESTANDARD','EXCHANGEARCHIVE_ADDON')
            $leg.MonthlyCost | Should -Be ([decimal]6.10)
            $leg.PriceKnown | Should -BeTrue
        }
    }

    It 'preserves the 45 GB primary-mailbox gate separately from the strict 50 GB archive boundary' {
        $below = Get-MailboxReplacementPlan -Ctx (New-GarCtx -Archive -ArchiveSizeMB 100 -MailboxSizeMB 46079) -Skus @('SPE_E3') -SkuData $script:garSkuData
        $below.Skus | Should -Be @('EXCHANGESTANDARD')
        $below.MonthlyCost | Should -Be ([decimal]3.50)

        $edge = Get-MailboxReplacementPlan -Ctx (New-GarCtx -Archive -ArchiveSizeMB 100 -MailboxSizeMB 46080) -Skus @('SPE_E3') -SkuData $script:garSkuData
        $edge.Skus | Should -Be @('EXCHANGEENTERPRISE')
        $edge.MonthlyCost | Should -Be ([decimal]6.90)
        $edge.Reason | Should -Match 'mailbox'
    }

    It 'chooses only fully priced candidates, distinguishes missing from authored zero, and falls back without fabricating a price' {
        $comboMissing = Copy-GarSkuData @{ EXCHANGESTANDARD = [decimal]3.5; EXCHANGEENTERPRISE = [decimal]6.9 }
        $leg = Get-MailboxReplacementPlan -Ctx (New-GarCtx -Archive -ArchiveSizeMB 60000) -Skus @('SPE_E3') -SkuData $comboMissing
        $leg.Skus | Should -Be @('EXCHANGEENTERPRISE'); $leg.PriceKnown | Should -BeTrue; $leg.MonthlyCost | Should -Be ([decimal]6.9)

        $plan2Missing = Copy-GarSkuData @{ EXCHANGESTANDARD = [decimal]3.5; EXCHANGEARCHIVE_ADDON = [decimal]2.6 }
        $leg = Get-MailboxReplacementPlan -Ctx (New-GarCtx -Archive -ArchiveSizeMB 60000) -Skus @('SPE_E3') -SkuData $plan2Missing
        $leg.Skus | Should -Be @('EXCHANGESTANDARD','EXCHANGEARCHIVE_ADDON'); $leg.PriceKnown | Should -BeTrue

        $nonePriced = Copy-GarSkuData @{}
        $leg = Get-MailboxReplacementPlan -Ctx (New-GarCtx -Archive -ArchiveSizeMB 60000) -Skus @('SPE_E3') -SkuData $nonePriced
        $leg.Skus | Should -Be @('EXCHANGEENTERPRISE'); $leg.PriceKnown | Should -BeFalse; $leg.MonthlyCost | Should -Be 0

        $zeroPlan2 = Copy-GarSkuData @{ EXCHANGESTANDARD = [decimal]3.5; EXCHANGEARCHIVE_ADDON = [decimal]2.6; EXCHANGEENTERPRISE = [decimal]0 }
        $leg = Get-MailboxReplacementPlan -Ctx (New-GarCtx -Archive -ArchiveSizeMB 60000) -Skus @('SPE_E3') -SkuData $zeroPlan2
        $leg.Skus | Should -Be @('EXCHANGEENTERPRISE'); $leg.PriceKnown | Should -BeTrue; $leg.MonthlyCost | Should -Be 0
    }

    It 'deducts only enabled retained components and rejects disabled or unproven retained providers' {
        $skuData = Copy-GarSkuData $script:garSkuData.MonthlyPrices
        $skuData.FriendlyNames = @{} + $script:garSkuData.FriendlyNames
        $skuData.SuiteIncludes = @{} + $script:garSkuData.SuiteIncludes
        $skuData.FriendlyNames.FREE_P1 = 'Free Plan 1'
        $skuData.SuiteIncludes.FREE_P1 = @('EXCHANGESTANDARD')

        $ctx = New-GarCtx -Archive -ArchiveSizeMB 60000
        $p1 = Get-MailboxReplacementPlan -Ctx $ctx -Skus @('SPE_E3') -SkuData $skuData -Tenant (New-GarTenant) -RetainedSkus @('FREE_P1')
        $p1.Skus | Should -Be @('EXCHANGEARCHIVE_ADDON'); $p1.MonthlyCost | Should -Be ([decimal]2.6)

        $eoa = Get-MailboxReplacementPlan -Ctx $ctx -Skus @('SPE_E3') -SkuData $skuData -Tenant (New-GarTenant) -RetainedSkus @('EXCHANGEARCHIVE_ADDON')
        $eoa.Skus | Should -Be @('EXCHANGESTANDARD'); $eoa.MonthlyCost | Should -Be ([decimal]3.5)

        $disabled = Get-MailboxReplacementPlan -Ctx $ctx -Skus @('SPE_E3') -SkuData $skuData -Tenant (New-GarTenant -Disabled @('EXCHANGESTANDARD')) -RetainedSkus @('FREE_P1')
        $disabled.Skus | Should -Be @('EXCHANGESTANDARD','EXCHANGEARCHIVE_ADDON')

        $unproven = Get-MailboxReplacementPlan -Ctx $ctx -Skus @('SPE_E3') -SkuData $skuData -Tenant @{ SkuData = $skuData } -RetainedSkus @('FREE_P1')
        $unproven.Skus | Should -Be @('EXCHANGESTANDARD','EXCHANGEARCHIVE_ADDON')
    }

    It 'does not add a Kiosk plus Archiving optimization' {
        $leg = Get-MailboxReplacementPlan -Ctx (New-GarCtx -Archive -ArchiveSizeMB 60000) -Skus @('SPE_F1') -SkuData $script:garSkuData
        $leg.Skus | Should -Not -Contain 'EXCHANGEDESKLESS'
        $leg.Name | Should -Not -Match 'Kiosk.*Archiving'
    }

    It 'uses a retained real SPB archive without treating its primary mailbox as Plan 2' {
        $smallPrimary = Get-MailboxReplacementPlan -Ctx (New-GarCtx -Archive -ArchiveSizeMB 60000) -Skus @('SPE_E3') `
            -SkuData $script:garSkuData -Tenant (New-GarTenant) -RetainedSkus @('SPB')
        $smallPrimary.CoveredByRetained | Should -BeTrue
        $smallPrimary.Skus | Should -BeNullOrEmpty
        $smallPrimary.MonthlyCost | Should -Be 0

        $largePrimary = Get-MailboxReplacementPlan -Ctx (New-GarCtx -Archive -ArchiveSizeMB 60000 -MailboxSizeMB 46080) -Skus @('SPE_E3') `
            -SkuData $script:garSkuData -Tenant (New-GarTenant) -RetainedSkus @('SPB')
        $largePrimary.Skus | Should -Be @('EXCHANGEENTERPRISE')
        $largePrimary.MonthlyCost | Should -Be ([decimal]6.9)
        $largePrimary.CoveredByRetained | Should -BeFalse
    }

    It 'retains independently verified EOA beside unrelated known or unresolved co-holds and rejects a disabled EOA' {
        $ctx = New-GarCtx -Archive -ArchiveSizeMB 60000
        foreach ($other in @('FLOW_FREE','ZZ_UNKNOWN_RETAINED_SKU')) {
            $leg = Get-MailboxReplacementPlan -Ctx $ctx -Skus @('SPE_E3') -SkuData $script:garSkuData `
                -Tenant (New-GarTenant) -RetainedSkus @('EXCHANGEARCHIVE_ADDON', $other)
            $leg.Skus | Should -Be @('EXCHANGESTANDARD')
            $leg.MonthlyCost | Should -Be ([decimal]3.5)
            $leg.RetainedSkus | Should -Contain 'EXCHANGEARCHIVE_ADDON'
        }

        $disabled = Get-MailboxReplacementPlan -Ctx $ctx -Skus @('SPE_E3') -SkuData $script:garSkuData `
            -Tenant (New-GarTenant -Disabled @('EXCHANGE_ARCHIVE')) -RetainedSkus @('EXCHANGEARCHIVE_ADDON','FLOW_FREE')
        $disabled.Skus | Should -Be @('EXCHANGESTANDARD','EXCHANGEARCHIVE_ADDON')
        $disabled.MonthlyCost | Should -Be ([decimal]6.1)
    }

    It 'preserves retained Plan 2 primary proof without crediting its disabled archive component' {
        $archiveDisabled = New-GarTenant -Disabled @('EXCHANGE_ARCHIVE')
        foreach ($ctx in @(
            (New-GarCtx -ArchiveSizeMB $null),
            (New-GarCtx -Archive -ArchiveSizeMB 0),
            (New-GarCtx -Archive -ArchiveSizeMB 100),
            (New-GarCtx -Archive -ArchiveSizeMB 60000)
        )) {
            $leg = Get-MailboxReplacementPlan -Ctx $ctx -Skus @('SPE_E3') -SkuData $script:garSkuData `
                -Tenant $archiveDisabled -RetainedSkus @('EXCHANGE_S_ENTERPRISE')
            if (-not $ctx.HasArchiveMailbox) {
                $leg.CoveredByRetained | Should -BeTrue
                $leg.Skus | Should -BeNullOrEmpty
            } else {
                $leg.Skus | Should -Be @('EXCHANGEARCHIVE_ADDON') -Because 'an archive needs an enabled component, while the retained Plan 2 already supplies primary Exchange'
                $leg.MonthlyCost | Should -Be ([decimal]2.6)
            }
        }

        $largePrimary = Get-MailboxReplacementPlan -Ctx (New-GarCtx -ArchiveSizeMB $null -MailboxSizeMB 46080) -Skus @('SPE_E3') `
            -SkuData $script:garSkuData -Tenant $archiveDisabled -RetainedSkus @('EXCHANGE_S_ENTERPRISE')
        $largePrimary.CoveredByRetained | Should -BeTrue

        $largePrimaryArchive = Get-MailboxReplacementPlan -Ctx (New-GarCtx -Archive -ArchiveSizeMB 60000 -MailboxSizeMB 46080) -Skus @('SPE_E3') `
            -SkuData $script:garSkuData -Tenant $archiveDisabled -RetainedSkus @('EXCHANGE_S_ENTERPRISE')
        $largePrimaryArchive.Skus | Should -Be @('EXCHANGEARCHIVE_ADDON')
        $largePrimaryArchive.Reason | Should -Match 'Retained Plan 2 satisfies the primary mailbox requirement'
        $largePrimaryArchive.Reason | Should -Not -Match 'Plan 2 is priced'

        $primaryDisabled = New-GarTenant -Disabled @('EXCHANGE_S_ENTERPRISE')
        $negative = Get-MailboxReplacementPlan -Ctx (New-GarCtx -Archive -ArchiveSizeMB 60000) -Skus @('SPE_E3') `
            -SkuData $script:garSkuData -Tenant $primaryDisabled -RetainedSkus @('EXCHANGE_S_ENTERPRISE')
        $negative.Skus | Should -Be @('EXCHANGESTANDARD','EXCHANGEARCHIVE_ADDON')
        $negative.MonthlyCost | Should -Be ([decimal]6.1)
    }

    It 'keeps archive requirements on unmeasured primary paths and chooses the missing component when every price is absent' {
        $archiveDisabled = New-GarTenant -Disabled @('EXCHANGE_ARCHIVE')
        foreach ($badPrimary in @($null, 'not-a-size')) {
            $ctx = New-GarCtx -Archive -ArchiveSizeMB 60000
            $ctx.MailboxSizeMB = $badPrimary
            if ($null -eq $badPrimary) { $ctx.MissingDataSources = @('MailboxUsage') }
            $leg = Get-MailboxReplacementPlan -Ctx $ctx -Skus @('SPE_E3') -SkuData $script:garSkuData `
                -Tenant $archiveDisabled -RetainedSkus @('EXCHANGE_S_ENTERPRISE')
            $leg.Skus | Should -Be @('EXCHANGEARCHIVE_ADDON')
            $leg.CoveredByRetained | Should -BeFalse
            $leg.Reason | Should -Match 'Retained Plan 2 satisfies the primary mailbox requirement'
            $leg.Reason | Should -Not -Match 'Plan 2 is priced'
        }

        $unpriced = Copy-GarSkuData @{}
        $unpricedTenant = @{ SkuData = $unpriced; UserDisabledPlansMap = @{ 'guest@contoso.com' = @('EXCHANGE_ARCHIVE') } }
        $fallback = Get-MailboxReplacementPlan -Ctx (New-GarCtx -Archive -ArchiveSizeMB 100) -Skus @('SPE_E3') `
            -SkuData $unpriced -Tenant $unpricedTenant -RetainedSkus @('EXCHANGE_S_ENTERPRISE')
        $fallback.Skus | Should -Be @('EXCHANGEARCHIVE_ADDON') -Because 'an unavailable price must not change the missing component into a duplicate base purchase'
        $fallback.PriceKnown | Should -BeFalse
    }

    It 'preserves the established conservative Plan 2 target when hold state is unverified' {
        $leg = Get-MailboxReplacementPlan -Ctx (New-GarCtx -ArchiveSizeMB $null) -Skus @('SPE_E3') `
            -SkuData $script:garSkuData -HoldUnverified
        $leg.Skus | Should -Be @('EXCHANGEENTERPRISE')
        $leg.MonthlyCost | Should -Be ([decimal]6.9)
        $leg.Reason | Should -Match 'Exchange Online Plan 2 is priced'
    }
}
