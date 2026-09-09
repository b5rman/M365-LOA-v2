BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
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
}
