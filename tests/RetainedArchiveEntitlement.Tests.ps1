BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
    $script:raeRealSkuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
    $script:raeSkuData = @{
        FriendlyNames = @{
            FREE_P1 = 'Free Plan 1 provider'; FREE_P2 = 'Free Plan 2 provider'
            EXCHANGEARCHIVE_ADDON = 'Exchange Online Archiving'
            EXCHANGESTANDARD = 'Exchange Online Plan 1'; EXCHANGEENTERPRISE = 'Exchange Online Plan 2'
        }
        SuiteIncludes = @{
            FREE_P1 = @('EXCHANGESTANDARD')
            FREE_P2 = @('EXCHANGEENTERPRISE','EXCHANGE_ARCHIVE')
        }
    }
    function script:New-RaeTenant([string[]]$Disabled = @(), [switch]$NoProvenance) {
        $tenant = @{ SkuData = $script:raeSkuData }
        if (-not $NoProvenance) { $tenant.UserDisabledPlansMap = @{ 'guest@contoso.com' = [string[]]$Disabled } }
        return $tenant
    }
    $script:raeCtx = [PSCustomObject]@{ UPN = 'guest@contoso.com' }
}

Describe 'Get-RetainedArchiveEntitlement' {
    It 'is exported and proves native 50 GB rights from an enabled retained Plan 1 provider' {
        (Get-Command Get-RetainedArchiveEntitlement -Module Helpers) | Should -Not -BeNullOrEmpty
        $e = Get-RetainedArchiveEntitlement -Ctx $script:raeCtx -Tenant (New-RaeTenant) -RetainedSkus @('FREE_P1')
        $e.Verified | Should -BeTrue
        $e.State | Should -BeExactly 'Native50'
        $e.NativeLimitMB | Should -Be 51200
        $e.ProviderSkus | Should -Contain 'FREE_P1'
    }

    It 'proves expanded rights only when one enabled retained provider carries both mailbox and archive plans' {
        $e = Get-RetainedArchiveEntitlement -Ctx $script:raeCtx -Tenant (New-RaeTenant) -RetainedSkus @('FREE_P2')
        $e.Verified | Should -BeTrue
        $e.State | Should -BeExactly 'Expanded'
        $e.InitialLimitMB | Should -Be 102400

        $disabled = Get-RetainedArchiveEntitlement -Ctx $script:raeCtx -Tenant (New-RaeTenant -Disabled @('EXCHANGE_ARCHIVE')) -RetainedSkus @('FREE_P2')
        $disabled.State | Should -BeExactly 'Unknown'
        $disabled.Verified | Should -BeFalse
        $disabled.HasPlan2 | Should -BeTrue -Because 'the enabled Plan 2 primary remains independently proved'
        $disabled.HasExpandedArchive | Should -BeFalse -Because 'the disabled archive component must not be credited'
        $disabled.ProviderSkus | Should -Contain 'FREE_P2'

        $primaryDisabled = Get-RetainedArchiveEntitlement -Ctx $script:raeCtx -Tenant (New-RaeTenant -Disabled @('EXCHANGEENTERPRISE')) -RetainedSkus @('FREE_P2')
        $primaryDisabled.HasPlan2 | Should -BeFalse
        $primaryDisabled.HasExpandedArchive | Should -BeFalse
    }

    It 'combines enabled Plan 1 and modern EOA providers but does not accept the legacy Exchange Server archive SKU' {
        $e = Get-RetainedArchiveEntitlement -Ctx $script:raeCtx -Tenant (New-RaeTenant) -RetainedSkus @('FREE_P1','EXCHANGEARCHIVE_ADDON')
        $e.State | Should -BeExactly 'Expanded'
        $e.ProviderSkus | Should -Contain 'FREE_P1'
        $e.ProviderSkus | Should -Contain 'EXCHANGEARCHIVE_ADDON'

        (Get-RetainedArchiveEntitlement -Ctx $script:raeCtx -Tenant (New-RaeTenant) -RetainedSkus @('FREE_P1','EXCHANGEARCHIVE')).State |
            Should -BeExactly 'Native50'
    }

    It 'fails closed when disabled-plan provenance is missing or a required mailbox plan is disabled' {
        (Get-RetainedArchiveEntitlement -Ctx $script:raeCtx -Tenant (New-RaeTenant -NoProvenance) -RetainedSkus @('FREE_P1')).State |
            Should -BeExactly 'Unknown'
        (Get-RetainedArchiveEntitlement -Ctx $script:raeCtx -Tenant (New-RaeTenant -Disabled @('EXCHANGESTANDARD')) -RetainedSkus @('FREE_P1')).State |
            Should -BeExactly 'Unknown'
    }

    It 'returns None only when verified provenance shows no retained provider and Unknown for unplaceable retained SKUs' {
        $none = Get-RetainedArchiveEntitlement -Ctx $script:raeCtx -Tenant (New-RaeTenant) -RetainedSkus @()
        $none.Verified | Should -BeTrue
        $none.State | Should -BeExactly 'None'

        $unknown = Get-RetainedArchiveEntitlement -Ctx $script:raeCtx -Tenant (New-RaeTenant) -RetainedSkus @('MYSTERY')
        $unknown.Verified | Should -BeFalse
        $unknown.State | Should -BeExactly 'Unknown'
    }

    It 'proves the real SPB archive component as expanded without calling its Plan 1 mailbox a Plan 2 mailbox' {
        $script:raeRealSkuData.SuiteIncludes['SPB'] | Should -Contain 'EXCHANGESTANDARD'
        $script:raeRealSkuData.SuiteIncludes['SPB'] | Should -Contain 'EXCHANGE_ARCHIVE'
        $tenant = @{ SkuData = $script:raeRealSkuData; UserDisabledPlansMap = @{ 'guest@contoso.com' = @() } }

        $e = Get-RetainedArchiveEntitlement -Ctx $script:raeCtx -Tenant $tenant -RetainedSkus @('SPB') -SkuData $script:raeRealSkuData
        $e.Verified | Should -BeTrue
        $e.State | Should -BeExactly 'Expanded'
        $e.HasPlan1 | Should -BeTrue
        $e.HasPlan2 | Should -BeFalse
        $e.HasModernEoa | Should -BeFalse
        $e.HasExpandedArchive | Should -BeTrue
        $e.ProviderSkus | Should -Be @('SPB')
    }

    It 'uses only the real enabled catalogue tokens for SPB and its no-Teams variant' {
        $tenant = @{ SkuData = $script:raeRealSkuData; UserDisabledPlansMap = @{ 'guest@contoso.com' = @() } }
        $variant = 'Microsoft_365_Business_Premium_(no_Teams)'
        $script:raeRealSkuData.SuiteIncludes[$variant] | Should -Contain 'EXCHANGESTANDARD'
        # Microsoft's service plan reference lists Exchange Online Archiving in Business Premium
        # (no Teams) too; the catalogue row lacked it until 2026-10-01, which this It used to pin
        # (the variant then read as a 50 GB native archive). It now reads exactly like SPB.
        $script:raeRealSkuData.SuiteIncludes[$variant] | Should -Contain 'EXCHANGE_ARCHIVE'
        $spbState = (Get-RetainedArchiveEntitlement -Ctx $script:raeCtx -Tenant $tenant -RetainedSkus @('SPB') -SkuData $script:raeRealSkuData).State
        $spbState | Should -BeExactly 'Expanded' -Because 'non-vacuity: SPB bundles Exchange Online Archiving'
        (Get-RetainedArchiveEntitlement -Ctx $script:raeCtx -Tenant $tenant -RetainedSkus @($variant) -SkuData $script:raeRealSkuData).State |
            Should -BeExactly $spbState

        $archiveDisabled = @{ SkuData = $script:raeRealSkuData; UserDisabledPlansMap = @{ 'guest@contoso.com' = @('EXCHANGE_ARCHIVE') } }
        $ad = Get-RetainedArchiveEntitlement -Ctx $script:raeCtx -Tenant $archiveDisabled -RetainedSkus @('SPB') -SkuData $script:raeRealSkuData
        $ad.State | Should -BeExactly 'Native50'
        $ad.HasExpandedArchive | Should -BeFalse

        $mailboxDisabled = @{ SkuData = $script:raeRealSkuData; UserDisabledPlansMap = @{ 'guest@contoso.com' = @('EXCHANGESTANDARD') } }
        $md = Get-RetainedArchiveEntitlement -Ctx $script:raeCtx -Tenant $mailboxDisabled -RetainedSkus @('SPB') -SkuData $script:raeRealSkuData
        $md.State | Should -BeExactly 'Unknown'
        $md.HasPlan1 | Should -BeFalse
        $md.HasExpandedArchive | Should -BeFalse
    }

    It 'keeps independently proved modern EOA evidence beside known-unrelated and unresolved co-holds' {
        $tenant = @{ SkuData = $script:raeRealSkuData; UserDisabledPlansMap = @{ 'guest@contoso.com' = @() } }

        $known = Get-RetainedArchiveEntitlement -Ctx $script:raeCtx -Tenant $tenant -RetainedSkus @('EXCHANGEARCHIVE_ADDON','FLOW_FREE') -SkuData $script:raeRealSkuData
        $known.Verified | Should -BeTrue
        $known.State | Should -BeExactly 'None'
        $known.HasModernEoa | Should -BeTrue
        $known.ProviderSkus | Should -Be @('EXCHANGEARCHIVE_ADDON')

        $unknown = Get-RetainedArchiveEntitlement -Ctx $script:raeCtx -Tenant $tenant -RetainedSkus @('EXCHANGEARCHIVE_ADDON','ZZ_UNKNOWN_RETAINED_SKU') -SkuData $script:raeRealSkuData
        $unknown.Verified | Should -BeFalse
        $unknown.State | Should -BeExactly 'Unknown'
        $unknown.HasModernEoa | Should -BeTrue
        $unknown.ProviderSkus | Should -Be @('EXCHANGEARCHIVE_ADDON')

        $disabledTenant = @{ SkuData = $script:raeRealSkuData; UserDisabledPlansMap = @{ 'guest@contoso.com' = @('EXCHANGE_ARCHIVE') } }
        $disabled = Get-RetainedArchiveEntitlement -Ctx $script:raeCtx -Tenant $disabledTenant -RetainedSkus @('EXCHANGEARCHIVE_ADDON','FLOW_FREE') -SkuData $script:raeRealSkuData
        $disabled.HasModernEoa | Should -BeFalse
        $disabled.State | Should -BeExactly 'Unknown'
    }

    It 'a NAMED-only retained SKU leaves the entitlement unknown; a priced non-Exchange one is known-unrelated (a name is a label)' {
        $tenant = @{ SkuData = $script:raeRealSkuData; UserDisabledPlansMap = @{ 'guest@contoso.com' = @() } }
        # Non-vacuity, on the real catalogue: named, and neither priced, rowed nor profiled.
        foreach ($named in @('DYN365_BUSCENTRAL_TEAM_MEMBER', 'Microsoft_365_E3')) {
            $script:raeRealSkuData.FriendlyNames.ContainsKey($named) | Should -BeTrue
            $script:raeRealSkuData.MonthlyPrices.ContainsKey($named) | Should -BeFalse
            $script:raeRealSkuData.SuiteIncludes.ContainsKey($named) | Should -BeFalse
            $script:raeRealSkuData.PlanCapabilities.ContainsKey($named) | Should -BeFalse
            Test-SkuInCatalogue -Sku $named -SkuData $script:raeRealSkuData | Should -BeTrue -Because 'the OLD known-unrelated test read the name'

            $e = Get-RetainedArchiveEntitlement -Ctx $script:raeCtx -Tenant $tenant -RetainedSkus @('EXCHANGEARCHIVE_ADDON', $named) -SkuData $script:raeRealSkuData
            $e.Verified | Should -BeFalse -Because "$named is only a label: nothing says it provides no archive rights"
            $e.State | Should -BeExactly 'Unknown'
            $e.HasModernEoa | Should -BeTrue -Because 'the independently proved add-on evidence is kept'
        }
        # CONTROL: a priced standalone beside the same base keeps today's answer.
        $script:raeRealSkuData.MonthlyPrices.ContainsKey('POWER_BI_PRO') | Should -BeTrue
        $script:raeRealSkuData.SuiteIncludes.ContainsKey('POWER_BI_PRO') | Should -BeFalse
        $control = Get-RetainedArchiveEntitlement -Ctx $script:raeCtx -Tenant $tenant -RetainedSkus @('EXCHANGEARCHIVE_ADDON', 'POWER_BI_PRO') -SkuData $script:raeRealSkuData
        $control.Verified | Should -BeTrue
        $control.State | Should -BeExactly 'None'
        $control.ProviderSkus | Should -Be @('EXCHANGEARCHIVE_ADDON')
    }

    It 'keeps proved primary and expanded components while an unrelated retained SKU leaves aggregate state unknown' {
        $tenant = @{ SkuData = $script:raeRealSkuData; UserDisabledPlansMap = @{ 'guest@contoso.com' = @() } }

        foreach ($provider in @('SPB','EXCHANGE_S_ENTERPRISE')) {
            $e = Get-RetainedArchiveEntitlement -Ctx $script:raeCtx -Tenant $tenant `
                -RetainedSkus @($provider,'ZZ_UNKNOWN_RETAINED_SKU') -SkuData $script:raeRealSkuData
            $e.State | Should -BeExactly 'Unknown'
            $e.Verified | Should -BeFalse
            $e.HasExpandedArchive | Should -BeTrue
            $e.ProviderSkus | Should -Contain $provider
        }
    }
}
