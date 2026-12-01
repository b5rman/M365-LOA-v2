#Requires -Modules Pester

# Audit finding 23: the per-group name lookup interpolated "$gid?", which PowerShell reads as a variable named
# "gid?", so the request carried no group id. These tests drive the real collector and look at the wire argument;
# the later bulk group inventory can repair a bad name, so it is failed on purpose where it would hide the defect.

BeforeAll {
    $script:gnRoot = Split-Path -Parent $PSScriptRoot
    Import-Module "$script:gnRoot\modules\Helpers.psm1" -Force -DisableNameChecking
    $script:gnSkuData = Initialize-SkuData -ScriptRoot $script:gnRoot
    Import-Module "$script:gnRoot\modules\SkuInventory.psm1" -Force -DisableNameChecking

    # The Graph SDK cmdlets are stubbed inside the module so the test needs no Graph module and no connection.
    & (Get-Module SkuInventory) {
        function script:Get-MgSubscribedSku { param([switch]$All) }
        function script:Get-MgDeviceManagementVirtualEndpointCloudPc { param([switch]$All, $Property) }
        function script:Get-MgOrganization { param() }
        function script:Get-MgGroup { param([switch]$All, $Property) }
    }

    $script:gnNamed  = '11111111-1111-1111-1111-111111111111'
    $script:gnFailed = '22222222-2222-2222-2222-222222222222'
    $script:gnBlank  = '33333333-3333-3333-3333-333333333333'
    $script:gnName   = 'Synthetic Group, A&B (EU); #1'

    function Invoke-GroupNameCollection {
        $warnings = [System.Collections.Generic.List[string]]::new()
        Get-TenantSkuInventory -SkuData $script:gnSkuData -ConnectionState @{ ExoConnected = $false } `
            -SkippedWarnings $warnings -SkipArchiveSize 6>$null 3>$null
    }
}

AfterAll {
    # A forced re-import drops the stubs for whatever test file runs next in this process.
    Import-Module "$script:gnRoot\modules\SkuInventory.psm1" -Force -DisableNameChecking
}

Describe 'Get-TenantSkuInventory -- licensing group name lookup (audit finding 23)' {
    BeforeAll {
        Mock Write-Log {} -ModuleName SkuInventory
        Mock Invoke-GraphWithRetry -ModuleName SkuInventory {
            if ($Uri -like '*signInActivity,licenseAssignmentStates*') {
                return @{ value = @(
                        @{ userPrincipalName = 'one@contoso.com'; licenseAssignmentStates = @(@{ assignedByGroup = '11111111-1111-1111-1111-111111111111' }) }
                        @{ userPrincipalName = 'two@contoso.com'; licenseAssignmentStates = @(@{ assignedByGroup = '11111111-1111-1111-1111-111111111111' }, @{ assignedByGroup = '22222222-2222-2222-2222-222222222222' }) }
                        @{ userPrincipalName = 'three@contoso.com'; licenseAssignmentStates = @(@{ assignedByGroup = '33333333-3333-3333-3333-333333333333' }) }
                        @{ userPrincipalName = 'direct@contoso.com'; licenseAssignmentStates = @(@{ assignedByGroup = $null }) }
                    )
                }
            }
            if ($Uri -like '*/groups/*displayName') {
                if ($Uri -like '*33333333-*') { return @{ displayName = '   ' } }
                if ($Uri -like '*11111111-*') { return @{ displayName = 'Synthetic Group, A&B (EU); #1' } }
                # The second group, and any request that names no known group, fails as the service would.
                throw 'synthetic lookup failure'
            }
            return @{ value = @() }
        }
    }

    Context 'when the later bulk group inventory fails' {
        BeforeAll {
            Mock Get-MgGroup -ModuleName SkuInventory { throw 'synthetic bulk failure' }
            $script:gnResult = Invoke-GroupNameCollection
        }

        It 'asks for exactly the group that assigned the licence' {
            Should -Invoke Invoke-GraphWithRetry -ModuleName SkuInventory -Times 1 -Exactly -Scope Context -ParameterFilter {
                $Uri -ceq 'https://graph.microsoft.com/v1.0/groups/11111111-1111-1111-1111-111111111111?$select=displayName'
            }
        }

        It 'makes one request per distinct group and none for a direct assignment' {
            Should -Invoke Invoke-GraphWithRetry -ModuleName SkuInventory -Times 3 -Exactly -Scope Context -ParameterFilter {
                $Uri -like '*/groups/*displayName'
            }
        }

        It 'keeps the returned name exactly' {
            $script:gnResult.GroupNameCache[$script:gnNamed] | Should -BeExactly $script:gnName
        }

        It 'falls back to the group id when the request fails' {
            $script:gnResult.GroupNameCache[$script:gnFailed] | Should -BeExactly $script:gnFailed
        }

        It 'falls back to the group id when the returned name is blank' {
            $script:gnResult.GroupNameCache[$script:gnBlank] | Should -BeExactly $script:gnBlank
        }
    }

    Context 'when the later bulk group inventory succeeds' {
        BeforeAll {
            Mock Get-MgGroup -ModuleName SkuInventory {
                foreach ($pair in @(
                        @('11111111-1111-1111-1111-111111111111', 'Bulk name one'),
                        @('22222222-2222-2222-2222-222222222222', 'Bulk name two'),
                        @('33333333-3333-3333-3333-333333333333', 'Bulk name three'))) {
                    [pscustomobject]@{ Id = $pair[0]; DisplayName = $pair[1]; MembershipRule = $null
                        AssignedLicenses = @([pscustomobject]@{ SkuId = 'sku'; DisabledPlans = @() }) }
                }
            }
            $script:gnResult = Invoke-GroupNameCollection
        }

        It 'replaces both fallbacks with the bulk name' {
            $script:gnResult.GroupNameCache[$script:gnFailed] | Should -BeExactly 'Bulk name two'
            $script:gnResult.GroupNameCache[$script:gnBlank] | Should -BeExactly 'Bulk name three'
        }

        It 'keeps the name the direct lookup returned' {
            $script:gnResult.GroupNameCache[$script:gnNamed] | Should -BeExactly $script:gnName
        }
    }
}
