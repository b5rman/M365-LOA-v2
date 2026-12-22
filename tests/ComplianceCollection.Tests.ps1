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
                             'DlpUserScope','DlpGroupScopeCount','DlpUnresolvedEntries','DlpGroupsResolved',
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

    Context 'The DLP read the Exchange DLP right guard trusts (audit finding 37)' {
        InModuleScope ComplianceCollection {

            BeforeAll {
                # Advanced-function stubs, so -ErrorAction and -ErrorVariable reach the mocks.
                function Get-MgOrganization { [CmdletBinding()] param() }
                function Get-MgUser { [CmdletBinding()] param([switch]$All, $Property) }
                function Get-MgGroup { [CmdletBinding()] param($Filter, $Search, $Top, $Property, $ConsistencyLevel) }
                function Get-MgGroupMember { [CmdletBinding()] param($GroupId, [switch]$All, $Property) }
                function Get-MgGroupTransitiveMember { [CmdletBinding()] param($GroupId, [switch]$All) }
                function Connect-IPPSSession { [CmdletBinding()] param($AppId, $CertificateThumbPrint, $Organization, [switch]$ShowBanner) }
                function Get-DlpCompliancePolicy { [CmdletBinding()] param() }
                function Get-Label { [CmdletBinding()] param() }
                function Get-RetentionCompliancePolicy { [CmdletBinding()] param() }

                $script:cs = @{ ClientId = 'c'; TenantId = 't'; CertificateThumbprint = 'x' }
                $script:gid = 'cccccccc-0000-4000-8000-000000000003'
                function script:New-RawPolicy([string]$Mode = 'Enable', $MemberOf = @()) {
                    $all = [pscustomobject]@{ Name = 'All' }
                    $all | Add-Member -MemberType ScriptMethod -Name ToString -Value { 'All' } -Force
                    [pscustomobject]@{
                        Name = 'Synthetic policy'; Mode = $Mode; Priority = 0; Enabled = $true; Workload = 'Exchange'
                        ExchangeLocation = [System.Collections.ArrayList]@($all)
                        ExchangeSender = [System.Collections.ArrayList]@(); ExchangeSenderException = [System.Collections.ArrayList]@()
                        ExchangeSenderMemberOf = [System.Collections.ArrayList]@($MemberOf)
                        ExchangeSenderMemberOfException = [System.Collections.ArrayList]@()
                        ExchangeAdaptiveScopes = [System.Collections.ArrayList]@(); ExchangeAdaptiveScopesException = [System.Collections.ArrayList]@()
                    }
                }
                function script:New-RawGroupEntry {
                    @{ ExternalDirectoryObjectId = $script:gid; RecipientTypeDetails = 'MailUniversalDistributionGroup' } | ConvertTo-Json -Compress
                }
                function script:Get-Cover($Result, [string]$Upn) {
                    Get-LoaExchangeDlpCover -Ctx ([pscustomobject]@{ UPN = $Upn }) -Tenant @{ ComplianceData = $Result }
                }
            }

            BeforeEach {
                Mock Get-MgOrganization { [PSCustomObject]@{ VerifiedDomains = @([PSCustomObject]@{ Name = 'contoso.onmicrosoft.com'; IsInitial = $true }) } }
                Mock Connect-IPPSSession { }
                Mock Get-DlpCompliancePolicy { }
                Mock Get-Label { }
                Mock Get-RetentionCompliancePolicy { }
                Mock Get-MgUser {
                    [pscustomobject]@{ Id = 'u-1'; UserPrincipalName = 'One@test.invalid'; DisplayName = 'One' }
                    [pscustomobject]@{ Id = 'u-2'; UserPrincipalName = 'two@test.invalid'; DisplayName = 'Two' }
                    [pscustomobject]@{ Id = 'u-3'; UserPrincipalName = 'three@test.invalid'; DisplayName = 'Three' }
                }
                Reset-LoaGroupMembershipState -Access Granted
                Mock Get-MgGroupMember { [pscustomobject]@{ Id = 'u-1' } }
                Mock Get-MgGroupTransitiveMember { [pscustomobject]@{ Id = 'u-1' }; [pscustomobject]@{ Id = 'u-2' } }
            }

            It 'reads a successful empty result as a complete read with nothing covered' {
                $r = Get-CompliancePosture -ConnectionState $script:cs -WarningAction SilentlyContinue
                $r.DlpPoliciesLoaded | Should -BeTrue
                $r.DlpReadState | Should -Be 'Complete'
                (script:Get-Cover $r 'one@test.invalid').State | Should -Be 'NotCovered'
            }
            It 'keeps what a non-terminating error left and does not call the read complete' {
                Mock Get-DlpCompliancePolicy { script:New-RawPolicy; Write-Error 'the service returned part of the list' }
                $warns = [System.Collections.Generic.List[string]]::new()
                $r = Get-CompliancePosture -ConnectionState $script:cs -SkippedWarnings $warns -WarningAction SilentlyContinue
                $r.DlpPoliciesLoaded | Should -BeFalse
                $r.DlpReadState | Should -Be 'Failed'
                $r.DlpPolicyCount | Should -Be 1
                @($warns | Where-Object { $_ -like '*DLP*' }).Count | Should -Be 1
                (script:Get-Cover $r 'one@test.invalid').State | Should -Be 'Covered'
            }
            It 'keeps the policies emitted before a terminating error' {
                Mock Get-DlpCompliancePolicy { script:New-RawPolicy -Mode 'TestWithoutNotifications'; throw 'connection lost' }
                $r = Get-CompliancePosture -ConnectionState $script:cs -WarningAction SilentlyContinue
                $r.DlpPoliciesLoaded | Should -BeFalse
                $r.DlpPolicyCount | Should -Be 1
                ((script:Get-Cover $r 'one@test.invalid').Conditions -join ',') | Should -Be 'Unresolved,Simulation'
            }
            It 'records an observed access denial on the policy read' {
                Mock Get-DlpCompliancePolicy { throw 'Access is denied for this role' }
                $r = Get-CompliancePosture -ConnectionState $script:cs -WarningAction SilentlyContinue
                $r.DlpReadState | Should -Be 'AccessDenied'
            }
            It 'records a PermissionDenied category as an access denial' {
                Mock Get-DlpCompliancePolicy { Write-Error -Message 'no' -Category PermissionDenied }
                $r = Get-CompliancePosture -ConnectionState $script:cs -WarningAction SilentlyContinue
                $r.DlpPoliciesLoaded | Should -BeFalse
                $r.DlpReadState | Should -Be 'AccessDenied'
            }
            It 'does not call a cmdlet that the session does not expose an access denial' {
                Mock Get-DlpCompliancePolicy { throw "The term 'Get-DlpCompliancePolicy' is not recognized as a name of a cmdlet." }
                $r = Get-CompliancePosture -ConnectionState $script:cs -WarningAction SilentlyContinue
                $r.DlpReadState | Should -Be 'Failed'
            }
            It 'tells a skipped run from a failed and a denied connection' {
                (Get-CompliancePosture -ConnectionState $script:cs -SkipCompliance).DlpReadState | Should -Be 'NotRun'
                (Get-CompliancePosture -ConnectionState @{ ClientId = $null; TenantId = 't'; CertificateThumbprint = 'x' } -WarningAction SilentlyContinue).DlpReadState | Should -Be 'Failed'
                Mock Connect-IPPSSession { throw 'AADSTS70011: invalid scope' }
                (Get-CompliancePosture -ConnectionState $script:cs -WarningAction SilentlyContinue).DlpReadState | Should -Be 'Failed'
                Mock Connect-IPPSSession { throw 'The remote server returned an error: (403) Forbidden.' }
                (Get-CompliancePosture -ConnectionState $script:cs -WarningAction SilentlyContinue).DlpReadState | Should -Be 'AccessDenied'
                # The skipped result is not poisoned by an earlier failed one.
                (Get-CompliancePosture -ConnectionState $script:cs -SkipCompliance).DlpReadState | Should -Be 'NotRun'
            }
            It 'keeps every Exchange selector through the projection, and a policy without them stays unresolved' {
                Mock Get-DlpCompliancePolicy { script:New-RawPolicy }
                $r = Get-CompliancePosture -ConnectionState $script:cs -WarningAction SilentlyContinue
                foreach ($name in 'ExchangeSender','ExchangeSenderException','ExchangeSenderMemberOf','ExchangeSenderMemberOfException','ExchangeAdaptiveScopes','ExchangeAdaptiveScopesException') {
                    $r.DlpPolicies[0].PSObject.Properties[$name] | Should -Not -BeNullOrEmpty -Because "$name must survive the projection"
                    $null -eq $r.DlpPolicies[0].$name | Should -BeFalse -Because "$name must keep its empty list"
                }
                (script:Get-Cover $r 'one@test.invalid').State | Should -Be 'Covered'
                Mock Get-DlpCompliancePolicy { [pscustomobject]@{ Name = 'bare'; Mode = 'Enable'; Enabled = $true; ExchangeLocation = @('All') } }
                $bare = Get-CompliancePosture -ConnectionState $script:cs -WarningAction SilentlyContinue
                (script:Get-Cover $bare 'one@test.invalid').State | Should -Be 'Unknown'
            }
            It 'hidden membership retains sender positives but never settles a negative for <Reply>' -ForEach @(
                @{Reply='Empty';Consent='Missing'}
                @{Reply='Direct';Consent='Unverified'}
                @{Reply='Nested';Consent='Missing'}
            ) {
                Reset-LoaGroupMembershipState -Access $Consent
                Set-LoaGroupVisibility @{Id=$script:gid;Visibility='HiddenMembership'}
                Mock Get-DlpCompliancePolicy { script:New-RawPolicy -MemberOf @(script:New-RawGroupEntry) }
                if ($Reply -ne 'Direct') { Mock Get-MgGroupMember {} }
                if ($Reply -ne 'Nested') { Mock Get-MgGroupTransitiveMember {} }
                $r=Get-CompliancePosture -ConnectionState $script:cs -WarningAction SilentlyContinue
                $group=$r.DlpSenderGroups[$script:gid]
                $group.Complete | Should -BeFalse
                $group.DirectUpns.Count | Should -Be $(if ($Reply -eq 'Direct') { 1 } else { 0 })
                $group.AllUpns.Count | Should -Be $(if ($Reply -eq 'Nested') { 2 } elseif ($Reply -eq 'Direct') {1} else {0})
                (script:Get-Cover $r 'three@test.invalid').State | Should -Be 'Unknown'
                Should -Invoke Get-MgGroupTransitiveMember -Times 1 -Exactly
            }
            It 'hidden membership keeps an unread policy scope private and counts it once' {
                Reset-LoaGroupMembershipState -Access Missing
                Set-LoaGroupVisibility @{Id=$script:gid;Visibility='HiddenMembership'}
                Mock Get-DlpCompliancePolicy {
                    $policy=script:New-RawPolicy
                    $policy.ExchangeLocation=[Collections.ArrayList]@('ZZCANARY','ZZCANARY')
                    $policy
                }
                Mock Get-MgGroup { [pscustomobject]@{Id=$script:gid;DisplayName='ZZCANARY'} }
                Mock Get-MgGroupMember {}
                Mock Write-Log {}
                $r=Get-CompliancePosture -ConnectionState $script:cs -WarningAction SilentlyContinue
                $r.DlpGroupScopeCount | Should -Be 1
                $r.DlpGroupsResolved | Should -Be 0
                $r.DlpUnresolvedEntries | Should -Contain 'ZZCANARY'
                Should -Invoke Get-MgGroupMember -Times 1 -Exactly
                Should -Invoke Write-Log -Times 0 -Exactly -ParameterFilter { $Level -eq 'WARN' -and $Message -match 'ZZCANARY' }
            }
            It 'reads a sender group by its object ID and settles direct, nested and absent members' {
                Mock Get-DlpCompliancePolicy { script:New-RawPolicy -MemberOf @(script:New-RawGroupEntry) }
                $r = Get-CompliancePosture -ConnectionState $script:cs -WarningAction SilentlyContinue
                $r.DlpSenderGroups[$script:gid].Complete | Should -BeTrue
                (script:Get-Cover $r 'one@test.invalid').State | Should -Be 'Covered'
                (script:Get-Cover $r 'two@test.invalid').State | Should -Be 'Unknown'
                (script:Get-Cover $r 'three@test.invalid').State | Should -Be 'NotCovered'
                (script:Get-Cover $r 'unlisted@test.invalid').State | Should -Be 'Unknown'
                Should -Invoke Get-MgGroupMember -Times 1 -Exactly -ParameterFilter { $GroupId -eq $script:gid }
            }
            It 'proves no absence when <Read> ends in an error' -ForEach @(
                @{ Read = 'the direct member read' }
                @{ Read = 'the transitive member read' }
                @{ Read = 'the directory index' }
            ) {
                Mock Get-DlpCompliancePolicy { script:New-RawPolicy -MemberOf @(script:New-RawGroupEntry) }
                switch ($Read) {
                    'the direct member read' { Mock Get-MgGroupMember { [pscustomobject]@{ Id = 'u-1' }; Write-Error 'page two failed' } }
                    'the transitive member read' { Mock Get-MgGroupTransitiveMember { throw 'denied' } }
                    'the directory index' { Mock Get-MgUser { [pscustomobject]@{ Id = 'u-1'; UserPrincipalName = 'one@test.invalid' }; [pscustomobject]@{ Id = 'u-3'; UserPrincipalName = 'three@test.invalid' }; throw 'page two failed' } }
                }
                $r = Get-CompliancePosture -ConnectionState $script:cs -WarningAction SilentlyContinue
                $r.DlpSenderGroups[$script:gid].Complete | Should -BeFalse
                (script:Get-Cover $r 'three@test.invalid').State | Should -Be 'Unknown'
            }
            It 'reads no member list for a disabled policy' {
                Mock Get-DlpCompliancePolicy { script:New-RawPolicy -Mode 'Disable' -MemberOf @(script:New-RawGroupEntry) }
                $null = Get-CompliancePosture -ConnectionState $script:cs -WarningAction SilentlyContinue
                Should -Invoke Get-MgGroupMember -Times 0 -Exactly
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
