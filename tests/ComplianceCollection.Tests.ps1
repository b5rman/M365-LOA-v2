# ComplianceCollection.Tests.ps1 — Pester tests for Get-CompliancePosture
# Focus: dispatcher logic only. Never makes a real S&C call — every external
# cmdlet is mocked.

# Pester 5: Discovery runs before any BeforeAll, so InModuleScope below needs the
# module loaded at file-evaluation time.
Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
Import-Module "$PSScriptRoot\..\modules\ComplianceCollection.psm1" -Force -DisableNameChecking

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\ComplianceCollection.psm1" -Force -DisableNameChecking
}

Describe 'Get-CompliancePosture' {

    Context 'Early-exit guards' {
        It 'Skips when -SkipCompliance is set' {
            $cs = @{ ClientId = 'c'; TenantId = 't'; CertificateThumbprint = 'x' }
            $result = Get-CompliancePosture -ConnectionState $cs -SkipCompliance
            $result.Loaded | Should -Be $false
            $result.DlpPolicyCount | Should -Be 0
        }

        It 'Empty result carries every DLP key the success path returns (no $null into scenarios)' {
            # 285/260/080 read these without ContainsKey guards; a short $emptyResult on
            # any early-return path made them assess tenants as zero-Purview.
            $cs = @{ ClientId = 'c'; TenantId = 't'; CertificateThumbprint = 'x' }
            $result = Get-CompliancePosture -ConnectionState $cs -SkipCompliance
            foreach ($k in @('DlpHasE3Coverage','DlpHasE5Coverage','DlpHasE3Any','DlpHasE5Any',
                             'DlpE3Workloads','DlpE5Workloads','DlpE3ScopedWorkloads','DlpE5ScopedWorkloads',
                             'DlpUserScope','DlpGroupScopeCount','DlpGroupsResolved')) {
                $result.ContainsKey($k) | Should -BeTrue -Because "$k must be present on the empty result"
            }
            $result.DlpHasE5Coverage | Should -Be $false
            $result.DlpUserScope     | Should -BeOfType [hashtable]
            $result.DlpE5Workloads   | Should -Be ''
        }

        # Connect-LOA always returns ClientId/TenantId/CertificateThumbprint keys,
        # but they may be $null when cert auth metadata wasn't supplied. The
        # function's "skip if any blank" guard must catch that.
        It 'Skips when ClientId is null' {
            $cs = @{ ClientId = $null; TenantId = 't'; CertificateThumbprint = 'x' }
            $result = Get-CompliancePosture -ConnectionState $cs -WarningAction SilentlyContinue
            $result.Loaded | Should -Be $false
        }

        It 'Skips when TenantId is null' {
            $cs = @{ ClientId = 'c'; TenantId = $null; CertificateThumbprint = 'x' }
            $result = Get-CompliancePosture -ConnectionState $cs -WarningAction SilentlyContinue
            $result.Loaded | Should -Be $false
        }

        It 'Skips when CertificateThumbprint is null' {
            $cs = @{ ClientId = 'c'; TenantId = 't'; CertificateThumbprint = $null }
            $result = Get-CompliancePosture -ConnectionState $cs -WarningAction SilentlyContinue
            $result.Loaded | Should -Be $false
        }
    }

    Context 'Connection paths (mocked)' {
        InModuleScope ComplianceCollection {

            BeforeAll {
                # Stub external cmdlets so Mock can target them inside the module scope.
                function Get-MgOrganization { }
                function Get-MgUser { }
                function Get-MgGroup { }
                function Get-MgGroupMember { }
                function Connect-IPPSSession { }
                function Get-DlpCompliancePolicy { }
                function Get-Label { }
                function Get-RetentionCompliancePolicy { }
            }

            BeforeEach {
                Mock Get-MgOrganization {
                    [PSCustomObject]@{
                        VerifiedDomains = @(
                            [PSCustomObject]@{ Name = 'contoso.onmicrosoft.com'; IsInitial = $true }
                        )
                    }
                }
                Mock Get-DlpCompliancePolicy { @() }
                Mock Get-Label { @() }
                Mock Get-RetentionCompliancePolicy { @() }
            }

            It 'Returns Loaded=true when Connect-IPPSSession succeeds' {
                Mock Connect-IPPSSession { }   # success

                $cs = @{ ClientId = 'c'; TenantId = 't'; CertificateThumbprint = 'x' }
                $result = Get-CompliancePosture -ConnectionState $cs -WarningAction SilentlyContinue

                $result.Loaded | Should -Be $true
                Should -Invoke Get-DlpCompliancePolicy -Times 1
            }

            It 'Returns Loaded=false when Connect-IPPSSession throws' {
                Mock Connect-IPPSSession { throw 'AADSTS70011: invalid scope' }

                $cs = @{ ClientId = 'c'; TenantId = 't'; CertificateThumbprint = 'x' }
                $result = Get-CompliancePosture -ConnectionState $cs -WarningAction SilentlyContinue

                $result.Loaded | Should -Be $false
                Should -Invoke Get-DlpCompliancePolicy -Times 0 -Exactly
            }
        }
    }
}
