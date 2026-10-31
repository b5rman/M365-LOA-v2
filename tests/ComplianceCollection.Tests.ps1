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
                             'DlpUserScope','DlpGroupScopeCount','DlpGroupsResolved',
                             'DlpPoliciesLoaded','SensitivityLabelsLoaded','RetentionPoliciesLoaded')) {
                $result.ContainsKey($k) | Should -BeTrue -Because "$k must be present on the empty result"
            }
            $result.DlpHasE5Coverage | Should -Be $false
            $result.DlpUserScope     | Should -BeOfType [hashtable]
            $result.DlpE5Workloads   | Should -Be ''
            # -SkipCompliance genuinely never ran any of the three collections -- all three
            # sub-flags must read as not-loaded, not just the overall Loaded flag.
            $result.DlpPoliciesLoaded       | Should -Be $false
            $result.SensitivityLabelsLoaded | Should -Be $false
            $result.RetentionPoliciesLoaded | Should -Be $false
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

            It '2026-07-12 real-tenant audit finding: a failed Get-RetentionCompliancePolicy call (RBAC role gap) reports Loaded=true but RetentionPoliciesLoaded=false, distinct from the other two collections which succeeded' {
                Mock Connect-IPPSSession { }   # overall connection succeeds
                Mock Get-RetentionCompliancePolicy { throw "The term 'Get-RetentionCompliancePolicy' is not recognized as a name of a cmdlet, function, script file, or executable program." }

                $cs = @{ ClientId = 'c'; TenantId = 't'; CertificateThumbprint = 'x' }
                $result = Get-CompliancePosture -ConnectionState $cs -WarningAction SilentlyContinue

                $result.Loaded                   | Should -Be $true
                $result.DlpPoliciesLoaded        | Should -Be $true
                $result.SensitivityLabelsLoaded  | Should -Be $true
                $result.RetentionPoliciesLoaded  | Should -Be $false
                $result.RetentionPolicyCount     | Should -Be 0
            }

            It 'All three sub-flags read true when every collection succeeds' {
                Mock Connect-IPPSSession { }

                $cs = @{ ClientId = 'c'; TenantId = 't'; CertificateThumbprint = 'x' }
                $result = Get-CompliancePosture -ConnectionState $cs -WarningAction SilentlyContinue

                $result.DlpPoliciesLoaded       | Should -Be $true
                $result.SensitivityLabelsLoaded | Should -Be $true
                $result.RetentionPoliciesLoaded | Should -Be $true
            }

            It 'DR-024: a failed DLP collection records a warning in the -SkippedWarnings accumulator, even as the FIRST entry (empty-list falsy guard, PR #56 idiom)' {
                Mock Connect-IPPSSession { }
                Mock Get-DlpCompliancePolicy { throw 'UnauthorizedAccessException: missing Purview RBAC role' }

                $warns = [System.Collections.Generic.List[string]]::new()
                $cs = @{ ClientId = 'c'; TenantId = 't'; CertificateThumbprint = 'x' }
                $result = Get-CompliancePosture -ConnectionState $cs -SkippedWarnings $warns -WarningAction SilentlyContinue

                $result.DlpPoliciesLoaded | Should -Be $false
                $warns.Count | Should -Be 1
                $warns[0] | Should -BeLike '*DLP*'
            }

            It 'DR-024: all three per-collection failures each record their own warning entry' {
                Mock Connect-IPPSSession { }
                Mock Get-DlpCompliancePolicy { throw 'boom-dlp' }
                Mock Get-Label { throw 'boom-labels' }
                Mock Get-RetentionCompliancePolicy { throw 'boom-retention' }

                $warns = [System.Collections.Generic.List[string]]::new()
                $cs = @{ ClientId = 'c'; TenantId = 't'; CertificateThumbprint = 'x' }
                $result = Get-CompliancePosture -ConnectionState $cs -SkippedWarnings $warns -WarningAction SilentlyContinue

                $warns.Count | Should -Be 3
                ($warns -join ';') | Should -BeLike '*DLP*'
                ($warns -join ';') | Should -BeLike '*label*'
                ($warns -join ';') | Should -BeLike '*etention*'
            }

            It 'DR-024: omitting -SkippedWarnings stays safe (no throw, sub-flag still false)' {
                Mock Connect-IPPSSession { }
                Mock Get-Label { throw 'boom-labels' }

                $cs = @{ ClientId = 'c'; TenantId = 't'; CertificateThumbprint = 'x' }
                $result = Get-CompliancePosture -ConnectionState $cs -WarningAction SilentlyContinue
                $result.SensitivityLabelsLoaded | Should -Be $false
            }
        }
    }

    Context 'DR-023/024 wiring (source-shape, per SkippedWarningsGuard.Tests.ps1 convention)' {
        It 'Orchestrator passes the -SkippedWarnings accumulator to Get-CompliancePosture' {
            $orch = Get-Content "$PSScriptRoot\..\Invoke-M365LOA.ps1" -Raw
            $orch | Should -Match 'Get-CompliancePosture[^\r\n]*-SkippedWarnings \$SkippedWarnings'
        }

        It 'DR-023: SkuInventory [6/12] success path records a warning when the fetch succeeded but zero rows carried signInActivity' {
            $src = Get-Content "$PSScriptRoot\..\modules\SkuInventory.psm1" -Raw
            # The row-count semantics stay ($signInDataLoaded = rows>0, conservative by
            # design) -- but an empty-success must now also reach the end-of-run rollup,
            # with the $null-ne guard so a first entry is never dropped.
            $src | Should -Match '(?s)if \(-not \$signInDataLoaded\).{0,400}?\$null -ne \$SkippedWarnings.{0,400}?signInActivity'
        }
    }
}
