# EntraCollection.Tests.ps1 -- ConvertTo-UtcDate (audit #11: UTC/Kind-correct date parsing), the Get-EntraData load flags, and the Intune app
# protection evidence (Lane B, B1): Get-IntuneAppProtectionEvidence, its place in Get-EntraData and the owner-run probe tools/Invoke-MamPolicyProbe.ps1.
BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\EntraCollection.psm1" -Force
}

Describe 'ConvertTo-UtcDate (audit #11)' {
    It 'Parses a Graph ISO-8601 Z timestamp to Kind=Utc' {
        $dt = ConvertTo-UtcDate '2024-06-01T12:00:00Z'
        $dt | Should -Not -BeNullOrEmpty
        $dt.Kind | Should -Be ([System.DateTimeKind]::Utc)
        $dt.Year | Should -Be 2024
        $dt.Month | Should -Be 6
        $dt.Day | Should -Be 1
        $dt.Hour | Should -Be 12
    }

    It 'Day-count against UtcNow is not skewed by the host UTC offset' {
        # The bug: a bare [datetime] cast yields Kind=Local, so (UtcNow - local).TotalDays
        # is off by the host offset. With Kind=Utc the subtraction is offset-correct.
        $past = [datetime]::UtcNow.AddDays(-90).ToString('o')   # round-trip 'o' format ends with Z/offset
        $parsed = ConvertTo-UtcDate $past
        $days = ([datetime]::UtcNow - $parsed).TotalDays
        # Tight tolerance (sub-second construction gap): a Kind=Local skew of one host-offset
        # hour (~0.0417 days) would fail this, so it genuinely discriminates the fix.
        [math]::Abs($days - 90) | Should -BeLessThan 0.001
    }

    It 'Normalizes a bare (no-offset) ISO timestamp to Kind=Utc (Graph times are UTC)' {
        $dt = ConvertTo-UtcDate '2024-06-01T12:00:00'
        $dt.Kind | Should -Be ([System.DateTimeKind]::Utc)
        $dt.Hour | Should -Be 12
    }

    It 'Returns $null for an unparseable value' {
        ConvertTo-UtcDate 'not-a-date' | Should -BeNullOrEmpty
    }

    It 'Returns $null for empty/null input' {
        ConvertTo-UtcDate '' | Should -BeNullOrEmpty
        ConvertTo-UtcDate $null | Should -BeNullOrEmpty
    }
}

Describe 'Get-EntraData -- PimDataLoaded/AdminRolesLoaded/CaDataLoaded (RC2 finding #69)' {
    <#
    A failed PIM/admin-role/CA fetch is caught and logged WARN/ERROR, leaving the
    corresponding lookup empty -- indistinguishable from "tenant genuinely has none of
    this." Before these flags, 200-EntraP2Downgrade asserted "is not an admin (no PIM) and
    not in scope for Risk-Based CA" as measured fact from these empty lookups with no
    availability gate. It now reads each flag: it states only the checks that loaded and
    moves to a Review card naming any check that could not be verified.
    These three flags let a consumer tell a real empty result apart from a failed one.
    Each of the three underlying fetches fails independently (different Graph
    endpoints/cmdlets), so each flag must flip independently of the other two.
    #>
    BeforeAll {
        function script:New-BenignGraphResponse { @{ value = @() } }
    }
    BeforeEach {
        # Get-EntraData ends with the Intune app protection evidence, whose list reads go through Helpers' Read-GraphListComplete: keep them
        # offline here (this mock is Helpers', the ones in each test are EntraCollection's).
        Mock Invoke-GraphWithRetry -ModuleName Helpers { @{ value = @() } }
    }

    It 'All three flags are true when every fetch succeeds' {
        Mock Invoke-GraphWithRetry -ModuleName EntraCollection { New-BenignGraphResponse }
        Mock Get-MgDirectoryRole -ModuleName EntraCollection { @() }
        $result = Get-EntraData -SkuInventoryData @{ IdToUpn = @{} }
        $result.PimDataLoaded | Should -BeTrue
        $result.AdminRolesLoaded | Should -BeTrue
        $result.CaDataLoaded | Should -BeTrue
    }

    It 'PimDataLoaded is false when the PIM schedule-instance fetch throws, others stay true' {
        Mock Invoke-GraphWithRetry -ModuleName EntraCollection { New-BenignGraphResponse }
        Mock Invoke-GraphWithRetry -ModuleName Helpers -ParameterFilter {
            $Uri -like '*roleEligibilityScheduleInstances*' -or $Uri -like '*roleAssignmentScheduleInstances*'
        } { throw 'Simulated PIM fetch failure' }
        Mock Get-MgDirectoryRole -ModuleName EntraCollection { @() }
        $result = Get-EntraData -SkuInventoryData @{ IdToUpn = @{} }
        $result.PimDataLoaded | Should -BeFalse
        $result.AdminRolesLoaded | Should -BeTrue
        $result.CaDataLoaded | Should -BeTrue
    }

    It 'CaDataLoaded is false when the CA policy fetch throws, others stay true' {
        Mock Invoke-GraphWithRetry -ModuleName EntraCollection { New-BenignGraphResponse }
        Mock Invoke-GraphWithRetry -ModuleName Helpers -ParameterFilter {
            $Uri -like '*conditionalAccess/policies*'
        } { throw 'Simulated CA fetch failure' }
        Mock Get-MgDirectoryRole -ModuleName EntraCollection { @() }
        $result = Get-EntraData -SkuInventoryData @{ IdToUpn = @{} }
        $result.PimDataLoaded | Should -BeTrue
        $result.AdminRolesLoaded | Should -BeTrue
        $result.CaDataLoaded | Should -BeFalse
    }

    It 'AdminRolesLoaded is false when the directory role fetch throws, others stay true' {
        Mock Invoke-GraphWithRetry -ModuleName EntraCollection { New-BenignGraphResponse }
        Mock Get-MgDirectoryRole -ModuleName EntraCollection { throw 'Simulated admin role fetch failure' }
        $result = Get-EntraData -SkuInventoryData @{ IdToUpn = @{} }
        $result.PimDataLoaded | Should -BeTrue
        $result.AdminRolesLoaded | Should -BeFalse
        $result.CaDataLoaded | Should -BeTrue
    }

    It 'A failed fetch leaves the flag false even though the lookup is also empty (distinguishes failure from genuine-empty)' {
        Mock Invoke-GraphWithRetry -ModuleName EntraCollection { New-BenignGraphResponse }
        Mock Invoke-GraphWithRetry -ModuleName Helpers -ParameterFilter {
            $Uri -like '*conditionalAccess/policies*'
        } { throw 'Simulated CA fetch failure' }
        Mock Get-MgDirectoryRole -ModuleName EntraCollection { @() }
        $result = Get-EntraData -SkuInventoryData @{ IdToUpn = @{} }
        $result.CaPoliciesIncludeAll.Count | Should -Be 0
        $result.CaPoliciesScoped.Count | Should -Be 0
        $result.CaDataLoaded | Should -BeFalse
    }
}

# ============================================================
# Lane B, B1 -- Get-IntuneAppProtectionEvidence (tenant evidence about Intune app management policies)
# ============================================================
Describe 'Get-IntuneAppProtectionEvidence -- tenant evidence about Intune app management policies' {
    BeforeAll {
        # Intune app protection works without device enrollment, so zero enrolled devices does not show Intune unused: this collector reads the
        # app management policies, who they reach and the app registrations that carry them. Everything below runs offline.
        #
        # The mocks run in module scope, where a $script: variable of this file is not what they see: their fixtures are GLOBAL variables with
        # a unique prefix, removed in AfterAll. Invoke-GraphWithRetry is mocked in Helpers because Read-GraphListComplete lives there, and it
        # makes every read the collector does: the policy lists, the registrations AND each group's members. A group read is recorded apart
        # from the other reads, so the order of the policy and registration reads stays a plain list.
        $script:mamUnion = 'v1.0/deviceAppManagement/managedAppPolicies'
        $script:mamWindows = 'beta/deviceAppManagement/windowsManagedAppProtections?$expand=assignments'
        $script:mamRegistrations = 'v1.0/deviceAppManagement/managedAppRegistrations?$expand=appliedPolicies'
        $script:mamTypeUri = @{
            iosManagedAppProtection               = 'beta/deviceAppManagement/iosManagedAppProtections?$expand=assignments'
            androidManagedAppProtection           = 'beta/deviceAppManagement/androidManagedAppProtections?$expand=assignments'
            targetedManagedAppConfiguration       = 'beta/deviceAppManagement/targetedManagedAppConfigurations?$expand=assignments'
            windowsInformationProtectionPolicy    = 'beta/deviceAppManagement/windowsInformationProtectionPolicies?$expand=assignments'
            mdmWindowsInformationProtectionPolicy = 'beta/deviceAppManagement/mdmWindowsInformationProtectionPolicies?$expand=assignments'
            defaultManagedAppProtection           = 'beta/deviceAppManagement/defaultManagedAppProtections'
            windowsManagedAppProtection           = $script:mamWindows
        }
        # The per-type lists read on EVERY run, in reading order (windowsInformationProtectionPolicies, read only when the union list returned that
        # type, sits between the targeted list and the MDM list).
        $script:mamAlwaysTypes = @('iosManagedAppProtection', 'androidManagedAppProtection', 'targetedManagedAppConfiguration', 'mdmWindowsInformationProtectionPolicy', 'defaultManagedAppProtection')
        $script:mamG = @{}
        foreach ($n in 1..9) { $script:mamG[$n] = "aaaaaaaa-aaaa-aaaa-aaaa-00000000000$n" }
        $script:mamUser = @{ judy = '11111111-1111-1111-1111-000000000001'; kevin = '11111111-1111-1111-1111-000000000002'; laura = '11111111-1111-1111-1111-000000000003'; nobody = '11111111-1111-1111-1111-0000000000ff' }
        $script:mamIdToUpn = @{ '11111111-1111-1111-1111-000000000001' = ' Judy@Contoso.com '; '11111111-1111-1111-1111-000000000002' = 'kevin@contoso.com'; '11111111-1111-1111-1111-000000000003' = 'laura@contoso.com' }

        function script:New-MamError {
            # What the Graph SDK throws: an exception whose Response carries the status (none when -Status is 0).
            param([int]$Status = 0, [string]$Message = 'ZZCANARY-error-message alice@contoso.com 99999999-9999-9999-9999-999999999999')
            $exception = [System.Exception]::new($Message)
            if ($Status -gt 0) { Add-Member -InputObject $exception -NotePropertyName Response -NotePropertyValue ([pscustomobject]@{ StatusCode = $Status }) }
            [System.Management.Automation.ErrorRecord]::new($exception, 'MamTest', [System.Management.Automation.ErrorCategory]::NotSpecified, $null)
        }
        function script:New-MamPolicy {
            # A policy as Graph returns it: names and a description that must never leave the collector.
            param([string]$Type = '', [string]$Id = '', $IsAssigned = $null, $Assignments = $null, [string]$TypeText = '')
            $policy = @{ displayName = "ZZCANARY-name-$Id"; description = "ZZCANARY-description-$Id" }
            if ($Id -ne '') { $policy['id'] = $Id }
            if ($TypeText -ne '') { $policy['@odata.type'] = $TypeText } elseif ($Type -ne '') { $policy['@odata.type'] = "#microsoft.graph.$Type" }
            if ($null -ne $IsAssigned) { $policy['isAssigned'] = $IsAssigned }
            if ($null -ne $Assignments) { $policy['assignments'] = @($Assignments) }
            $policy
        }
        function script:New-MamAssign {
            # One assignment. A null -FilterType leaves the filter type key out (what an assignment read without the filter properties looks like: it is
            # FILTERED to the collector); -FilterId is the filter id written beside a type (none by default).
            param([string]$Kind, [string]$GroupId = '', $FilterType = 'none', $FilterId = $null)
            $target = @{ '@odata.type' = "#microsoft.graph.$Kind" }
            if ($GroupId -ne '') { $target['groupId'] = $GroupId }
            if ($null -ne $FilterType) { $target['deviceAndAppManagementAssignmentFilterType'] = $FilterType; $target['deviceAndAppManagementAssignmentFilterId'] = $FilterId }
            @{ id = "ZZCANARY-assignment-$Kind"; target = $target }
        }
        function script:Get-MamGroupUri {
            # The address a group's members are first read from: the transitive USER members, only their principal name, 999 to a page.
            param([string]$Id)
            'v1.0/groups/' + $Id + '/transitiveMembers/microsoft.graph.user?$select=userPrincipalName&$top=999&$count=true'
        }
        function script:Get-MamGroupPageUri {
            # Page 1 is the group's own address; a later page is the next link the page before it carries.
            param([string]$Id, [int]$Page = 1)
            if ($Page -le 1) { return (Get-MamGroupUri -Id $Id) }
            'https://graph.microsoft.com/v1.0/groups/' + $Id + '/transitiveMembers/microsoft.graph.user?$select=userPrincipalName&$top=999&$skiptoken=p' + $Page
        }
        function script:Set-MamGroup {
            # The pages Graph answers with for one group: -Members spread over pages of -PageSize (all on one page by default). -FailAtPage N makes
            # page N throw instead of answering (a 500, or -FailStatus; 0 gives an error with no status at all): 1 reads nothing, 2 reads the first
            # page and then fails.
            param([string]$Id, [string[]]$Members = @(), [int]$PageSize = 0, [int]$FailAtPage = 0, [int]$FailStatus = 500)
            $chunks = [System.Collections.Generic.List[object]]::new()
            if ($PageSize -gt 0) {
                for ($start = 0; $start -lt $Members.Count; $start += $PageSize) { $chunks.Add(@($Members[$start..([math]::Min($start + $PageSize, $Members.Count) - 1)])) }
            } else {
                $chunks.Add(@($Members))
            }
            $pageCount = [math]::Max($chunks.Count, $FailAtPage)
            for ($page = 1; $page -le $pageCount; $page++) {
                if ($page -eq $FailAtPage) {
                    $route = New-MamError -Status $FailStatus
                } else {
                    $users = @()
                    if ($page -le $chunks.Count) { $users = @($chunks[$page - 1] | ForEach-Object { @{ userPrincipalName = [string]$_ } }) }
                    $route = @{ value = $users }
                    if ($page -lt $pageCount) { $route['@odata.nextLink'] = (Get-MamGroupPageUri -Id $Id -Page ($page + 1)) }
                }
                $global:LoaMamRoutes[(Get-MamGroupPageUri -Id $Id -Page $page)] = $route
            }
        }
        function script:Get-MamPolicyListUris {
            # The policy list reads in their contracted order: the union list, Windows app protection, then the per-type lists. The Windows
            # information protection list sits between the targeted and the MDM list and is read only when the union list returned that type.
            param([switch]$WithWip)
            $uris = @($script:mamUnion, $script:mamWindows, $script:mamTypeUri.iosManagedAppProtection, $script:mamTypeUri.androidManagedAppProtection, $script:mamTypeUri.targetedManagedAppConfiguration)
            if ($WithWip) { $uris += $script:mamTypeUri.windowsInformationProtectionPolicy }
            $uris + @($script:mamTypeUri.mdmWindowsInformationProtectionPolicy, $script:mamTypeUri.defaultManagedAppProtection)
        }
        function script:Initialize-MamWorld {
            Reset-LoaGroupMembershipState -Access Granted
            # Fresh fixture state with an empty tenant: the union list, Windows app protection and the five per-type lists read on every run answer
            # with an empty value. The Windows information protection list and the registrations are left unrouted: neither is read on an empty tenant.
            $global:LoaMamCalls = [System.Collections.Generic.List[string]]::new()
            $global:LoaMamGroupCalls = [System.Collections.Generic.List[string]]::new()
            $global:LoaMamLog = [System.Collections.Generic.List[object]]::new()
            $global:LoaMamRoutes = @{}
            $global:LoaMamRoutes[$script:mamUnion] = @{ value = @() }
            $global:LoaMamRoutes[$script:mamWindows] = @{ value = @() }
            foreach ($type in $script:mamAlwaysTypes) { $global:LoaMamRoutes[$script:mamTypeUri[$type]] = @{ value = @() } }
        }
        function script:Initialize-MamTypeWorld {
            # One policy of -Type whose full copy (the one the type's own list returns) carries -Assignments; the registrations list is empty.
            param([string]$Type = 'iosManagedAppProtection', $Assignments = $null, $IsAssigned = $true, [string]$Id = 'P-ONE-1')
            Initialize-MamWorld
            $global:LoaMamRoutes[$script:mamUnion] = @{ value = @(New-MamPolicy -Type $Type -Id $Id) }
            $global:LoaMamRoutes[$script:mamTypeUri[$Type]] = @{ value = @(New-MamPolicy -Type $Type -Id $Id -IsAssigned $IsAssigned -Assignments $Assignments) }
            $global:LoaMamRoutes[$script:mamRegistrations] = @{ value = @() }
        }
        function script:Invoke-Mam {
            # Runs the collector with every stream merged into the output; the evidence (the one hashtable) and the console text come back apart.
            param($IdToUpn = @{}, [switch]$NoWarningList)
            $warnings = [System.Collections.Generic.List[string]]::new()
            if ($NoWarningList) { $all = @(Get-IntuneAppProtectionEvidence -IdToUpn $IdToUpn *>&1) } else { $all = @(Get-IntuneAppProtectionEvidence -IdToUpn $IdToUpn -SkippedWarnings $warnings *>&1) }
            @{
                Evidence = @($all | Where-Object { $_ -is [hashtable] })[0]
                Warnings = $warnings
                Console  = @($all | Where-Object { $_ -isnot [hashtable] } | ForEach-Object { [string]$_ })
                Records  = $all
            }
        }
        function script:ConvertTo-MamText {
            # Every string a returned structure holds, keys included, joined: the haystack of the no-leak checks.
            param($Value)
            if ($null -eq $Value) { return '' }
            if ($Value -is [string]) { return $Value }
            if ($Value -is [System.Collections.IDictionary]) { return (@($Value.GetEnumerator() | ForEach-Object { "$($_.Key)=" + (ConvertTo-MamText $_.Value) }) -join ';') }
            if ($Value -is [System.Collections.IEnumerable]) { return (@($Value | ForEach-Object { ConvertTo-MamText $_ }) -join ';') }
            return [string]$Value
        }
        function script:Assert-MamShape {
            # The contract: every key always present, each of its declared type.
            param($Evidence)
            @($Evidence.Keys | Sort-Object) | Should -Be @(@('Family', 'Loaded', 'Complete', 'FailureReason', 'UnreadSources', 'PolicyCount', 'TypeCounts', 'UnsupportedTypes', 'ScopeComplete', 'AllUsersPolicyExclusions', 'PossibleAllUsersExclusions', 'CoveredUpns', 'PossiblyCoveredUpns', 'UnresolvedUpns', 'UnresolvedAllExcept', 'RegistrationsRead') | Sort-Object)
            ($Evidence.Family -is [string]) | Should -BeTrue
            ($Evidence.Loaded -is [bool]) | Should -BeTrue
            ($Evidence.Complete -is [bool]) | Should -BeTrue
            ($Evidence.FailureReason -is [string]) | Should -BeTrue
            ($Evidence.UnreadSources -is [string[]]) | Should -BeTrue
            ($Evidence.PolicyCount -is [int]) | Should -BeTrue
            ($Evidence.TypeCounts -is [hashtable]) | Should -BeTrue
            ($Evidence.UnsupportedTypes -is [string[]]) | Should -BeTrue
            ($Evidence.ScopeComplete -is [bool]) | Should -BeTrue
            ($Evidence.AllUsersPolicyExclusions -is [System.Collections.Generic.List[System.Collections.Generic.HashSet[string]]]) | Should -BeTrue
            ($Evidence.PossibleAllUsersExclusions -is [System.Collections.Generic.List[System.Collections.Generic.HashSet[string]]]) | Should -BeTrue
            ($Evidence.CoveredUpns -is [System.Collections.Generic.HashSet[string]]) | Should -BeTrue
            ($Evidence.PossiblyCoveredUpns -is [System.Collections.Generic.HashSet[string]]) | Should -BeTrue
            ($Evidence.UnresolvedUpns -is [System.Collections.Generic.HashSet[string]]) | Should -BeTrue
            ($Evidence.UnresolvedAllExcept -is [System.Collections.Generic.List[System.Collections.Generic.HashSet[string]]]) | Should -BeTrue
            ($Evidence.RegistrationsRead -is [bool]) | Should -BeTrue
            $Evidence.CoveredUpns.Comparer.Equals('JUDY@CONTOSO.COM', 'judy@contoso.com') | Should -BeTrue -Because 'UPN sets compare without regard to case'
            $Evidence.PossiblyCoveredUpns.Comparer.Equals('JUDY@CONTOSO.COM', 'judy@contoso.com') | Should -BeTrue
            $Evidence.UnresolvedUpns.Comparer.Equals('JUDY@CONTOSO.COM', 'judy@contoso.com') | Should -BeTrue
            foreach ($entry in $Evidence.UnresolvedAllExcept) { $entry.Comparer.Equals('JUDY@CONTOSO.COM', 'judy@contoso.com') | Should -BeTrue }
            foreach ($entry in $Evidence.PossibleAllUsersExclusions) { $entry.Comparer.Equals('JUDY@CONTOSO.COM', 'judy@contoso.com') | Should -BeTrue }
        }

        # The continuation origin is the session's Graph endpoint.
        & (Get-Module Helpers) {
            function script:Get-MgContext { @{ Environment='Fixture' } }
            function script:Get-MgEnvironment { param($Name) @{ Name=$Name; GraphEndpoint='https://graph.microsoft.com' } }
        }
        Mock Invoke-GraphWithRetry -ModuleName Helpers {
            if ([string]$Uri -like '*/groups/*') { $global:LoaMamGroupCalls.Add([string]$Uri) } else { $global:LoaMamCalls.Add([string]$Uri) }
            if (-not $global:LoaMamRoutes.ContainsKey([string]$Uri)) { throw "ZZ-mam-unrouted $Uri" }
            $route = $global:LoaMamRoutes[[string]$Uri]
            if ($route -is [System.Management.Automation.ErrorRecord]) { throw $route }
            , $route
        }
        Mock Write-Log -ModuleName EntraCollection { $global:LoaMamLog.Add(@{ Message = [string]$Message; Level = [string]$Level; HasErrorRecord = ($null -ne $ErrorRecord) }) }
    }
    AfterAll {
        foreach ($name in 'LoaMamCalls', 'LoaMamGroupCalls', 'LoaMamLog', 'LoaMamRoutes') { Remove-Variable -Name $name -Scope Global -ErrorAction SilentlyContinue }
    }

    Context 'the shape of the evidence and an empty tenant' {
        It 'an empty tenant is complete: the seven list reads and nothing else, every key typed, one console line, no warning' {
            Initialize-MamWorld
            $ran = Invoke-Mam
            $e = $ran.Evidence
            Assert-MamShape $e
            $e.Family | Should -BeExactly 'IntuneAppProtection'
            $e.Loaded | Should -BeTrue
            $e.Complete | Should -BeTrue
            $e.FailureReason | Should -BeExactly ''
            $e.UnreadSources.Count | Should -Be 0
            $e.PolicyCount | Should -Be 0
            $e.TypeCounts.Count | Should -Be 0
            $e.UnsupportedTypes.Count | Should -Be 0
            $e.ScopeComplete | Should -BeTrue -Because 'no policy, so no assignment scope is left unread'
            $e.AllUsersPolicyExclusions.Count | Should -Be 0
            $e.CoveredUpns.Count | Should -Be 0
            $e.PossiblyCoveredUpns.Count | Should -Be 0
            $e.RegistrationsRead | Should -BeFalse -Because 'read 4 was not attempted'
            @($global:LoaMamCalls) | Should -Be @(Get-MamPolicyListUris) -Because 'seven calls in all: the union list, Windows app protection and the five per-type lists; the Windows information protection list is not read (the union list returned no such policy) and neither are the registrations'
            $global:LoaMamCalls.Count | Should -Be 7
            $global:LoaMamGroupCalls.Count | Should -Be 0
            $ran.Console | Should -Be @('  0 Intune app management policies found (complete).')
            $ran.Warnings.Count | Should -Be 0 -Because 'a clean read adds nothing to the skipped-data list'
            (Test-EvidenceEnumerationComplete -Evidence $e) | Should -BeTrue
        }
        It 'reads windowsInformationProtectionPolicies only when the union list returned that type: on an empty tenant it answers with nothing at all, which would make every tenant Unknown' {
            Initialize-MamWorld
            $global:LoaMamRoutes[$script:mamTypeUri.windowsInformationProtectionPolicy] = $null
            $e = (Invoke-Mam).Evidence
            $e.Complete | Should -BeTrue
            $e.FailureReason | Should -BeExactly ''
            $global:LoaMamCalls | Should -Not -Contain $script:mamTypeUri.windowsInformationProtectionPolicy
            # Control: once the union list returns the type, the same answer is read and is a malformed page.
            Initialize-MamTypeWorld -Type windowsInformationProtectionPolicy -Assignments @()
            $global:LoaMamRoutes[$script:mamTypeUri.windowsInformationProtectionPolicy] = $null
            $withType = (Invoke-Mam).Evidence
            $global:LoaMamCalls | Should -Contain $script:mamTypeUri.windowsInformationProtectionPolicy
            $withType.Complete | Should -BeFalse -Because 'the union list returned the type, so its list was read, and it answered with a malformed page'
            $withType.FailureReason | Should -BeExactly 'MalformedPage'
            @($withType.UnreadSources) | Should -Be @('windowsInformationProtectionPolicies')
        }
        It 'words the console line in the singular for one policy and the plural otherwise' -ForEach @(@{ Count = 1; Line = '  1 Intune app management policy found (complete).' }, @{ Count = 3; Line = '  3 Intune app management policies found (complete).' }) {
            Initialize-MamWorld
            $global:LoaMamRoutes[$script:mamUnion] = @{ value = @(1..$Count | ForEach-Object { New-MamPolicy -Type defaultManagedAppProtection -Id "P-DEF-$_" }) }
            $global:LoaMamRoutes[$script:mamRegistrations] = @{ value = @() }
            $ran = Invoke-Mam
            $ran.Evidence.PolicyCount | Should -Be $Count
            $ran.Console | Should -Be @($Line)
        }
        It 'takes no skipped-warnings list and no user map: neither is required, and a null map reads as an empty one' {
            Initialize-MamWorld
            $global:LoaMamRoutes[$script:mamUnion] = @{ value = @(New-MamPolicy -Type defaultManagedAppProtection -Id 'P-DEF-1') }
            $global:LoaMamRoutes[$script:mamRegistrations] = @{ value = @(@{ userId = $script:mamUser.judy; appliedPolicies = @(@{ id = 'x' }) }) }
            $none = Invoke-Mam -IdToUpn $script:mamIdToUpn -NoWarningList
            $none.Evidence.Complete | Should -BeTrue
            $none.Evidence.CoveredUpns.Contains('judy@contoso.com') | Should -BeTrue -Because 'non-vacuity: with a map the same registration names its user'
            $withNull = Invoke-Mam -IdToUpn $null
            $withNull.Evidence.Complete | Should -BeTrue
            $withNull.Evidence.CoveredUpns.Count | Should -Be 0 -Because 'with no map a registration''s user cannot be named'
        }
        It 'reads a user map that is any kind of dictionary: <Name>' -ForEach @(
            @{ Name = 'an ordered one'; Map = ([ordered]@{ '11111111-1111-1111-1111-000000000001' = 'Judy@Contoso.com' }) }
            @{ Name = 'a typed one with ordinal keys'; Map = $null }
        ) {
            if ($null -eq $Map) {
                $Map = [System.Collections.Generic.Dictionary[string, string]]::new([StringComparer]::Ordinal)
                $Map['11111111-1111-1111-1111-000000000001'] = 'Judy@Contoso.com'
            }
            Initialize-MamWorld
            $global:LoaMamRoutes[$script:mamUnion] = @{ value = @(New-MamPolicy -Type defaultManagedAppProtection -Id 'P-DEF-1') }
            $global:LoaMamRoutes[$script:mamRegistrations] = @{ value = @(@{ userId = $script:mamUser.judy; appliedPolicies = @(@{ id = 'x' }) }) }
            $e = (Invoke-Mam -IdToUpn $Map).Evidence
            $e.Complete | Should -BeTrue
            @($e.CoveredUpns) | Should -BeExactly @('judy@contoso.com')
        }
        It 'puts the first warning on an EMPTY list (the list is falsy while empty: the guard compares with null)' {
            Initialize-MamWorld
            $global:LoaMamRoutes[$script:mamUnion] = New-MamError -Status 403
            $ran = Invoke-Mam
            $ran.Warnings.Count | Should -Be 1
        }
    }

    Context 'a list read that does not complete' {
        It 'both lists refused with 403: MissingScope, nothing found, both lists unread, one warning naming the scope and the fix' {
            Initialize-MamWorld
            $global:LoaMamRoutes[$script:mamUnion] = New-MamError -Status 403
            $global:LoaMamRoutes[$script:mamWindows] = New-MamError -Status 403
            $ran = Invoke-Mam
            $e = $ran.Evidence
            Assert-MamShape $e
            $e.Loaded | Should -BeTrue
            $e.Complete | Should -BeFalse
            $e.FailureReason | Should -BeExactly 'MissingScope'
            @($e.UnreadSources) | Should -Be @('managedAppPolicies', 'windowsManagedAppProtections')
            $e.PolicyCount | Should -Be 0
            $e.ScopeComplete | Should -BeFalse -Because 'a failed enumeration never reports a complete scope, however few policies it saw'
            $e.RegistrationsRead | Should -BeFalse
            $global:LoaMamCalls.Count | Should -Be 7 -Because 'the seven enumeration reads are made whatever the first two answer; nothing was observed, so no registrations read'
            $ran.Warnings.Count | Should -Be 1
            $ran.Warnings[0] | Should -Match 'DeviceManagementApps\.Read\.All'
            $ran.Warnings[0] | Should -Match 're-run the setup script'
            $ran.Warnings[0] | Should -Match 'admin consent'
            $ran.Console | Should -Be @('  Intune app protection policies not fully read: MissingScope.')
            ($ran.Console -join ' ') + ($ran.Warnings -join ' ') | Should -Not -Match 'ZZCANARY|contoso|99999999' -Because 'the exception message is neither printed nor stored'
            (Test-EvidenceEnumerationComplete -Evidence $e) | Should -BeFalse
        }
        It 'every list refused with 403, as a missing scope does it: MissingScope from the union list, all seven lists unread, one warning naming the scope' {
            Initialize-MamWorld
            foreach ($uri in @(Get-MamPolicyListUris)) { $global:LoaMamRoutes[$uri] = New-MamError -Status 403 }
            $ran = Invoke-Mam
            $e = $ran.Evidence
            $e.Complete | Should -BeFalse
            $e.FailureReason | Should -BeExactly 'MissingScope'
            @($e.UnreadSources) | Should -Be @('managedAppPolicies', 'windowsManagedAppProtections', 'iosManagedAppProtections', 'androidManagedAppProtections', 'targetedManagedAppConfigurations', 'mdmWindowsInformationProtectionPolicies', 'defaultManagedAppProtections')
            $ran.Warnings.Count | Should -Be 1
            $ran.Warnings[0] | Should -Match 'DeviceManagementApps\.Read\.All'
            $ran.Console | Should -Be @('  Intune app protection policies not fully read: MissingScope.')
        }
        It 'a 403 on <Collection>, read after the union list was, is Error: it is not a missing consent, and the warning does not blame the scope' -ForEach @(
            @{ Type = 'windowsManagedAppProtection'; Collection = 'windowsManagedAppProtections' }
            @{ Type = 'iosManagedAppProtection'; Collection = 'iosManagedAppProtections' }
            @{ Type = 'androidManagedAppProtection'; Collection = 'androidManagedAppProtections' }
            @{ Type = 'targetedManagedAppConfiguration'; Collection = 'targetedManagedAppConfigurations' }
            @{ Type = 'windowsInformationProtectionPolicy'; Collection = 'windowsInformationProtectionPolicies' }
            @{ Type = 'mdmWindowsInformationProtectionPolicy'; Collection = 'mdmWindowsInformationProtectionPolicies' }
            @{ Type = 'defaultManagedAppProtection'; Collection = 'defaultManagedAppProtections' }
        ) {
            Initialize-MamTypeWorld -Type $Type -Assignments @()
            $global:LoaMamRoutes[$script:mamTypeUri[$Type]] = New-MamError -Status 403
            $ran = Invoke-Mam
            $e = $ran.Evidence
            $e.Complete | Should -BeFalse -Because 'a refused per-type list is part of the enumeration'
            $e.FailureReason | Should -BeExactly 'Error' -Because 'the union list was read with the same scope, so this refusal is not a missing consent'
            @($e.UnreadSources) | Should -Be @($Collection)
            $ran.Warnings.Count | Should -Be 1
            $ran.Warnings[0] | Should -Not -Match 'DeviceManagementApps|setup script|consent'
            $ran.Warnings[0] | Should -Match '\(Error\)'
            $ran.Console | Should -Be @('  Intune app protection policies not fully read: Error.')
        }
        It 'read 1 refused while read 2 answers: only managedAppPolicies is unread' {
            Initialize-MamWorld
            $global:LoaMamRoutes[$script:mamUnion] = New-MamError -Status 403
            $e = (Invoke-Mam).Evidence
            $e.Complete | Should -BeFalse
            $e.FailureReason | Should -BeExactly 'MissingScope'
            @($e.UnreadSources) | Should -Be @('managedAppPolicies')
        }
        It 'read 2 failing alone (500): not complete, only windowsManagedAppProtections is unread, the reason is read 2''s' {
            Initialize-MamWorld
            $global:LoaMamRoutes[$script:mamWindows] = New-MamError -Status 500
            $ran = Invoke-Mam
            $e = $ran.Evidence
            $e.Complete | Should -BeFalse
            $e.FailureReason | Should -BeExactly 'Error'
            @($e.UnreadSources) | Should -Be @('windowsManagedAppProtections')
            $ran.Warnings.Count | Should -Be 1
            $ran.Console | Should -Be @('  Intune app protection policies not fully read: Error.')
        }
        It 'both reads failing: the reason is the first failing read''s, read 1 before read 2' {
            Initialize-MamWorld
            $global:LoaMamRoutes[$script:mamUnion] = $null
            $global:LoaMamRoutes[$script:mamWindows] = New-MamError -Status 403
            $e = (Invoke-Mam).Evidence
            $e.FailureReason | Should -BeExactly 'MalformedPage'
            @($e.UnreadSources) | Should -Be @('managedAppPolicies', 'windowsManagedAppProtections')
        }
        It 'a reader that reports an incomplete read without saying why still reads as Error, never as complete' {
            Initialize-MamWorld
            Mock Read-GraphListComplete -ModuleName EntraCollection {
                @{ Items = [System.Collections.Generic.List[object]]::new(); Complete = $false; FailureReason = ''; Status = $null; Pages = 0; FailedPage = 1 }
            }
            $e = (Invoke-Mam).Evidence
            $e.Complete | Should -BeFalse
            $e.FailureReason | Should -BeExactly 'Error'
            @($e.UnreadSources) | Should -Be @('managedAppPolicies', 'windowsManagedAppProtections', 'iosManagedAppProtections', 'androidManagedAppProtections', 'targetedManagedAppConfigurations', 'mdmWindowsInformationProtectionPolicies', 'defaultManagedAppProtections')
            (Test-EvidenceEnumerationComplete -Evidence $e) | Should -BeFalse
        }
        It 'a later page of read 1 failing is PagingFailure: the first page''s policies are counted and the reads that depend on them still run' {
            Initialize-MamWorld
            $next = 'https://graph.microsoft.com/v1.0/deviceAppManagement/managedAppPolicies?$skiptoken=p2'
            $global:LoaMamRoutes[$script:mamUnion] = @{ value = @(New-MamPolicy -Type iosManagedAppProtection -Id 'P-IOS-1'); '@odata.nextLink' = $next }
            $global:LoaMamRoutes[$next] = New-MamError -Status 500
            $global:LoaMamRoutes[$script:mamTypeUri.iosManagedAppProtection] = @{ value = @(New-MamPolicy -Type iosManagedAppProtection -Id 'P-IOS-1' -IsAssigned $true -Assignments @(New-MamAssign -Kind groupAssignmentTarget -GroupId $script:mamG[1])) }
            $global:LoaMamRoutes[$script:mamRegistrations] = @{ value = @() }
            Set-MamGroup -Id $script:mamG[1] -Members 'alice@contoso.com'
            $ran = Invoke-Mam
            $e = $ran.Evidence
            $e.Complete | Should -BeFalse
            $e.FailureReason | Should -BeExactly 'PagingFailure'
            @($e.UnreadSources) | Should -Be @('managedAppPolicies')
            $e.PolicyCount | Should -Be 1 -Because 'what page 1 returned is positive evidence'
            $e.TypeCounts['iosManagedAppProtection'] | Should -Be 1
            $e.CoveredUpns.Contains('alice@contoso.com') | Should -BeTrue
            $e.ScopeComplete | Should -BeFalse -Because 'the policy''s scope was read in full, but a failed enumeration never reports a complete scope'
            $e.RegistrationsRead | Should -BeTrue
            (Test-EvidenceEnumerationComplete -Evidence $e) | Should -BeFalse
            $ran.Warnings.Count | Should -Be 1
            $ran.Warnings[0] | Should -Match 'PagingFailure'
        }
        It 'a null page and a page without a value key are MalformedPage on either list, never an empty list' -ForEach @(
            @{ Name = 'a null page'; Page = $null }
            @{ Name = 'a page without a value key'; Page = @{ '@odata.context' = 'x' } }
        ) {
            Initialize-MamWorld
            $global:LoaMamRoutes[$script:mamUnion] = $Page
            $first = (Invoke-Mam).Evidence
            $first.Complete | Should -BeFalse
            $first.FailureReason | Should -BeExactly 'MalformedPage'
            @($first.UnreadSources) | Should -Be @('managedAppPolicies')
            Initialize-MamWorld
            $global:LoaMamRoutes[$script:mamWindows] = $Page
            $second = (Invoke-Mam).Evidence
            $second.Complete | Should -BeFalse
            $second.FailureReason | Should -BeExactly 'MalformedPage'
            @($second.UnreadSources) | Should -Be @('windowsManagedAppProtections')
        }
        It 'zero registrations never make the enumeration complete: a policy list that failed after one policy stays incomplete beside an empty registrations list' {
            Initialize-MamWorld
            $next = 'https://graph.microsoft.com/v1.0/deviceAppManagement/managedAppPolicies?$skiptoken=p2'
            $global:LoaMamRoutes[$script:mamUnion] = @{ value = @(New-MamPolicy -Type defaultManagedAppProtection -Id 'P-DEF-1'); '@odata.nextLink' = $next }
            $global:LoaMamRoutes[$next] = New-MamError -Status 500
            $global:LoaMamRoutes[$script:mamRegistrations] = @{ value = @() }
            $e = (Invoke-Mam).Evidence
            $e.RegistrationsRead | Should -BeTrue -Because 'the registrations list was read completely and held nothing'
            $e.Complete | Should -BeFalse
            $e.FailureReason | Should -BeExactly 'PagingFailure'
            $e.CoveredUpns.Count | Should -Be 0
            (Test-EvidenceEnumerationComplete -Evidence $e) | Should -BeFalse
        }
        It 'a registrations read that fails leaves the policies complete: RegistrationsRead false, one warning, the page already read still counts' {
            Initialize-MamWorld
            $next = 'https://graph.microsoft.com/v1.0/deviceAppManagement/managedAppRegistrations?$skiptoken=p2'
            $global:LoaMamRoutes[$script:mamUnion] = @{ value = @(New-MamPolicy -Type defaultManagedAppProtection -Id 'P-DEF-1') }
            $global:LoaMamRoutes[$script:mamRegistrations] = @{ value = @(@{ userId = $script:mamUser.judy; appliedPolicies = @(@{ id = 'x' }) }); '@odata.nextLink' = $next }
            $global:LoaMamRoutes[$next] = New-MamError -Status 500
            $ran = Invoke-Mam -IdToUpn $script:mamIdToUpn
            $e = $ran.Evidence
            $e.Complete | Should -BeTrue -Because 'the contract: reads 1 and 2 and no unsupported type'
            $e.FailureReason | Should -BeExactly ''
            $e.RegistrationsRead | Should -BeFalse
            $e.CoveredUpns.Contains('judy@contoso.com') | Should -BeTrue -Because 'a registration read before the failure is a positive'
            $ran.Warnings.Count | Should -Be 1
            $ran.Console.Count | Should -Be 1 -Because 'the enumeration itself was complete: one line'
        }
    }

    Context 'policy types' {
        It 'an unsupported type is counted under its own name and makes the read UnsupportedType, the supported positive still counted' {
            Initialize-MamWorld
            $global:LoaMamRoutes[$script:mamUnion] = @{ value = @(
                    (New-MamPolicy -Type iosManagedAppProtection -Id 'P-IOS-1'),
                    (New-MamPolicy -Type futureManagedAppPolicy -Id 'P-FUT-1')
                ) }
            $global:LoaMamRoutes[$script:mamTypeUri.iosManagedAppProtection] = @{ value = @(New-MamPolicy -Type iosManagedAppProtection -Id 'P-IOS-1' -IsAssigned $false -Assignments @()) }
            $global:LoaMamRoutes[$script:mamRegistrations] = @{ value = @() }
            $ran = Invoke-Mam
            $e = $ran.Evidence
            Assert-MamShape $e
            $e.Complete | Should -BeFalse
            $e.FailureReason | Should -BeExactly 'UnsupportedType'
            $e.UnreadSources.Count | Should -Be 0 -Because 'both lists were read completely'
            $e.PolicyCount | Should -Be 2
            $e.TypeCounts['iosManagedAppProtection'] | Should -Be 1
            $e.TypeCounts['futureManagedAppPolicy'] | Should -Be 1
            @($e.UnsupportedTypes) | Should -Be @('futureManagedAppPolicy')
            $e.ScopeComplete | Should -BeFalse -Because 'the assignments of a type this audit does not read were not read'
            $ran.Warnings.Count | Should -Be 1
            $ran.Warnings[0] | Should -Match 'UnsupportedType'
            (Test-EvidenceEnumerationComplete -Evidence $e) | Should -BeFalse
        }
        It 'a missing type is (none) and a type that is not a label is (not a label); neither leaks what it held' {
            Initialize-MamWorld
            $global:LoaMamRoutes[$script:mamUnion] = @{ value = @(
                    (New-MamPolicy -Id 'P-A'),
                    (New-MamPolicy -Id 'P-B' -TypeText 'alice@contoso.com'),
                    (New-MamPolicy -Id 'P-C' -TypeText ('#microsoft.graph.' + ('x' * 200))),
                    'not a policy'
                ) }
            $global:LoaMamRoutes[$script:mamRegistrations] = @{ value = @() }
            $ran = Invoke-Mam
            $e = $ran.Evidence
            $e.FailureReason | Should -BeExactly 'UnsupportedType'
            $e.PolicyCount | Should -Be 4
            $e.TypeCounts['(none)'] | Should -Be 2 -Because 'a policy without a type and an item that is not a policy'
            $e.TypeCounts['(not a label)'] | Should -Be 2
            @($e.UnsupportedTypes) | Should -Be @('(none)', '(not a label)')
            (ConvertTo-MamText $e) | Should -Not -Match 'alice|contoso|xxxxx'
        }
        It 'matches a type without regard to case and with or without the #microsoft.graph. prefix: <Text>' -ForEach @(
            @{ Text = '#microsoft.graph.iosManagedAppProtection' }, @{ Text = '#Microsoft.Graph.IOSMANAGEDAPPPROTECTION' }, @{ Text = 'iosmanagedappprotection' }
        ) {
            Initialize-MamWorld
            $global:LoaMamRoutes[$script:mamUnion] = @{ value = @(New-MamPolicy -Id 'P-IOS-1' -TypeText $Text) }
            $global:LoaMamRoutes[$script:mamTypeUri.iosManagedAppProtection] = @{ value = @(New-MamPolicy -Type iosManagedAppProtection -Id 'P-IOS-1' -IsAssigned $false -Assignments @()) }
            $global:LoaMamRoutes[$script:mamRegistrations] = @{ value = @() }
            $e = (Invoke-Mam).Evidence
            $e.Complete | Should -BeTrue
            $e.TypeCounts['iosManagedAppProtection'] | Should -Be 1
            $global:LoaMamCalls | Should -Contain $script:mamTypeUri.iosManagedAppProtection
        }
        It 'counts a policy seen in both lists once and reads its assignments from the Windows list' {
            Initialize-MamWorld
            $global:LoaMamRoutes[$script:mamUnion] = @{ value = @((New-MamPolicy -Type windowsManagedAppProtection -Id 'P-WIN-1'), (New-MamPolicy -Type defaultManagedAppProtection -Id 'P-DEF-1')) }
            $global:LoaMamRoutes[$script:mamWindows] = @{ value = @(New-MamPolicy -Type windowsManagedAppProtection -Id 'P-WIN-1' -IsAssigned $true -Assignments @(New-MamAssign -Kind groupAssignmentTarget -GroupId $script:mamG[1])) }
            $global:LoaMamRoutes[$script:mamRegistrations] = @{ value = @() }
            Set-MamGroup -Id $script:mamG[1] -Members 'ivan@contoso.com'
            $e = (Invoke-Mam).Evidence
            $e.PolicyCount | Should -Be 2 -Because 'P-WIN-1 is in both lists'
            $e.TypeCounts['windowsManagedAppProtection'] | Should -Be 1
            $e.TypeCounts['defaultManagedAppProtection'] | Should -Be 1
            $e.CoveredUpns.Contains('ivan@contoso.com') | Should -BeTrue
            $e.ScopeComplete | Should -BeTrue
            $e.Complete | Should -BeTrue
        }
        It 'a Windows app protection policy the Windows list does not return has no readable scope' {
            Initialize-MamWorld
            $global:LoaMamRoutes[$script:mamUnion] = @{ value = @(New-MamPolicy -Type windowsManagedAppProtection -Id 'P-WIN-1') }
            $global:LoaMamRoutes[$script:mamRegistrations] = @{ value = @() }
            $e = (Invoke-Mam).Evidence
            $e.Complete | Should -BeTrue
            $e.PolicyCount | Should -Be 1
            $e.ScopeComplete | Should -BeFalse
        }
        It 'a default managed app protection policy reaches every user with no exclusion and has no assignments to read: its list is read for the enumeration only' {
            Initialize-MamWorld
            $global:LoaMamRoutes[$script:mamUnion] = @{ value = @(New-MamPolicy -Type defaultManagedAppProtection -Id 'P-DEF-1' -IsAssigned $false) }
            $global:LoaMamRoutes[$script:mamTypeUri.defaultManagedAppProtection] = @{ value = @(New-MamPolicy -Type defaultManagedAppProtection -Id 'P-DEF-1' -IsAssigned $false) }
            $global:LoaMamRoutes[$script:mamRegistrations] = @{ value = @() }
            $e = (Invoke-Mam).Evidence
            $e.Complete | Should -BeTrue
            $e.ScopeComplete | Should -BeTrue
            $e.PolicyCount | Should -Be 1 -Because 'the union list and the default list both return it'
            $e.AllUsersPolicyExclusions.Count | Should -Be 1 -Because 'any default policy reaches every user, assigned or not'
            $e.AllUsersPolicyExclusions[0].Count | Should -Be 0
            @($global:LoaMamCalls) | Should -Be @(@(Get-MamPolicyListUris) + $script:mamRegistrations) -Because 'the default list is read without an expand: it has no assignments'
        }
        It 'reads the assignments of <Type> from its own list, the one the enumeration already read: no list is read twice' -ForEach @(
            @{ Type = 'iosManagedAppProtection'; Wip = $false }, @{ Type = 'androidManagedAppProtection'; Wip = $false }, @{ Type = 'targetedManagedAppConfiguration'; Wip = $false }
            @{ Type = 'windowsInformationProtectionPolicy'; Wip = $true }, @{ Type = 'mdmWindowsInformationProtectionPolicy'; Wip = $false }
        ) {
            Initialize-MamTypeWorld -Type $Type -Assignments @(New-MamAssign -Kind groupAssignmentTarget -GroupId $script:mamG[1])
            Set-MamGroup -Id $script:mamG[1] -Members 'alice@contoso.com'
            $e = (Invoke-Mam).Evidence
            $e.Complete | Should -BeTrue
            $e.ScopeComplete | Should -BeTrue
            $e.PolicyCount | Should -Be 1 -Because 'the union list and the type''s own list both return the policy'
            $e.CoveredUpns.Contains('alice@contoso.com') | Should -BeTrue
            @($global:LoaMamCalls) | Should -Be @(@(Get-MamPolicyListUris -WithWip:$Wip) + $script:mamRegistrations) -Because 'the lists in reading order, each once (the per-type list is the assignment carrier), the Windows information protection list only for its own type, then the registrations'
        }
        It 'a policy that only the <Type> list holds is counted and its scope is read: the union list is not trusted to return every type' -ForEach @(
            @{ Type = 'iosManagedAppProtection' }, @{ Type = 'androidManagedAppProtection' }, @{ Type = 'targetedManagedAppConfiguration' }, @{ Type = 'mdmWindowsInformationProtectionPolicy' }
        ) {
            Initialize-MamTypeWorld -Type $Type -Assignments @(New-MamAssign -Kind groupAssignmentTarget -GroupId $script:mamG[1])
            $global:LoaMamRoutes[$script:mamUnion] = @{ value = @() }
            Set-MamGroup -Id $script:mamG[1] -Members 'alice@contoso.com'
            $ran = Invoke-Mam
            $e = $ran.Evidence
            $e.Complete | Should -BeTrue
            $e.PolicyCount | Should -Be 1 -Because 'the union list returned nothing, the type''s own list returned the policy'
            $e.TypeCounts[$Type] | Should -Be 1
            $e.ScopeComplete | Should -BeTrue
            $e.CoveredUpns.Contains('alice@contoso.com') | Should -BeTrue
            $e.RegistrationsRead | Should -BeTrue -Because 'a policy was observed, so the registrations are read'
            $ran.Console | Should -Be @('  1 Intune app management policy found (complete).')
        }
        It 'a default policy that only the default list holds is counted and reaches every user' {
            Initialize-MamWorld
            $global:LoaMamRoutes[$script:mamTypeUri.defaultManagedAppProtection] = @{ value = @(New-MamPolicy -Type defaultManagedAppProtection -Id 'P-DEF-1') }
            $global:LoaMamRoutes[$script:mamRegistrations] = @{ value = @() }
            $e = (Invoke-Mam).Evidence
            $e.Complete | Should -BeTrue
            $e.PolicyCount | Should -Be 1
            $e.TypeCounts['defaultManagedAppProtection'] | Should -Be 1
            $e.AllUsersPolicyExclusions.Count | Should -Be 1
            $e.ScopeComplete | Should -BeTrue
        }
        It 'an item of an unsupported type that only a per-type list holds is counted under its own name and makes the read UnsupportedType' {
            Initialize-MamWorld
            $global:LoaMamRoutes[$script:mamTypeUri.iosManagedAppProtection] = @{ value = @(New-MamPolicy -Type futureManagedAppPolicy -Id 'P-FUT-1') }
            $global:LoaMamRoutes[$script:mamRegistrations] = @{ value = @() }
            $e = (Invoke-Mam).Evidence
            $e.PolicyCount | Should -Be 1
            $e.TypeCounts['futureManagedAppPolicy'] | Should -Be 1
            $e.Complete | Should -BeFalse
            $e.FailureReason | Should -BeExactly 'UnsupportedType'
            @($e.UnsupportedTypes) | Should -Be @('futureManagedAppPolicy')
        }
        It 'a failed <Collection> list is an incomplete enumeration, not just an unread scope: the list is named, the reason is Error, the policy already found still counts' -ForEach @(
            @{ Type = 'iosManagedAppProtection'; Collection = 'iosManagedAppProtections' }
            @{ Type = 'androidManagedAppProtection'; Collection = 'androidManagedAppProtections' }
            @{ Type = 'targetedManagedAppConfiguration'; Collection = 'targetedManagedAppConfigurations' }
            @{ Type = 'windowsInformationProtectionPolicy'; Collection = 'windowsInformationProtectionPolicies' }
            @{ Type = 'mdmWindowsInformationProtectionPolicy'; Collection = 'mdmWindowsInformationProtectionPolicies' }
            @{ Type = 'defaultManagedAppProtection'; Collection = 'defaultManagedAppProtections' }
        ) {
            Initialize-MamTypeWorld -Type $Type -Assignments @()
            $global:LoaMamRoutes[$script:mamTypeUri[$Type]] = New-MamError -Status 500
            $ran = Invoke-Mam
            $e = $ran.Evidence
            $e.Complete | Should -BeFalse -Because 'a per-type list is part of the enumeration'
            $e.FailureReason | Should -BeExactly 'Error'
            @($e.UnreadSources) | Should -Be @($Collection)
            $e.PolicyCount | Should -Be 1 -Because 'the union list returned the policy'
            $e.ScopeComplete | Should -BeFalse
            $ran.Warnings.Count | Should -Be 1
            $ran.Console | Should -Be @('  Intune app protection policies not fully read: Error.')
            (Test-EvidenceEnumerationComplete -Evidence $e) | Should -BeFalse
        }
        It 'a per-type list that answers with <Name> reads as <Reason>: that list alone is unread and the policy the union list gave still counts' -ForEach @(
            @{ Name = 'a null page'; Kind = 'null'; Reason = 'MalformedPage' }
            @{ Name = 'a page without a value key'; Kind = 'noValue'; Reason = 'MalformedPage' }
            @{ Name = 'a server error'; Kind = 'error500'; Reason = 'Error' }
            @{ Name = 'a failing second page'; Kind = 'secondPage'; Reason = 'PagingFailure' }
        ) {
            Initialize-MamTypeWorld -Type androidManagedAppProtection -Assignments @()
            $next = 'https://graph.microsoft.com/beta/deviceAppManagement/androidManagedAppProtections?$expand=assignments&$skiptoken=p2'
            if ($Kind -eq 'null') { $route = $null }
            elseif ($Kind -eq 'noValue') { $route = @{ '@odata.context' = 'x' } }
            elseif ($Kind -eq 'error500') { $route = New-MamError -Status 500 }
            else {
                $route = @{ value = @(New-MamPolicy -Type androidManagedAppProtection -Id 'P-ONE-1' -IsAssigned $false -Assignments @()); '@odata.nextLink' = $next }
                $global:LoaMamRoutes[$next] = New-MamError -Status 500
            }
            $global:LoaMamRoutes[$script:mamTypeUri.androidManagedAppProtection] = $route
            $e = (Invoke-Mam).Evidence
            $e.Complete | Should -BeFalse -Because 'a per-type list is part of the enumeration'
            $e.FailureReason | Should -BeExactly $Reason
            @($e.UnreadSources) | Should -Be @('androidManagedAppProtections')
            $e.PolicyCount | Should -Be 1
            $e.ScopeComplete | Should -BeFalse
        }
        It 'the first list that did not complete decides the reason, in reading order: the union list, Windows app protection, then the per-type lists' {
            Initialize-MamWorld
            $global:LoaMamRoutes[$script:mamTypeUri.iosManagedAppProtection] = $null
            $global:LoaMamRoutes[$script:mamTypeUri.androidManagedAppProtection] = New-MamError -Status 500
            $global:LoaMamRoutes[$script:mamTypeUri.mdmWindowsInformationProtectionPolicy] = New-MamError -Status 403
            $e = (Invoke-Mam).Evidence
            $e.FailureReason | Should -BeExactly 'MalformedPage' -Because 'the iOS list is the first of the three in reading order'
            @($e.UnreadSources) | Should -Be @('iosManagedAppProtections', 'androidManagedAppProtections', 'mdmWindowsInformationProtectionPolicies')
            Initialize-MamWorld
            $global:LoaMamRoutes[$script:mamUnion] = New-MamError -Status 500
            $global:LoaMamRoutes[$script:mamTypeUri.iosManagedAppProtection] = $null
            $first = (Invoke-Mam).Evidence
            $first.FailureReason | Should -BeExactly 'Error' -Because 'the union list is read before every per-type list'
            @($first.UnreadSources) | Should -Be @('managedAppPolicies', 'iosManagedAppProtections')
        }
    }

    Context 'who a policy reaches' {
        It 'an include group without a filter is covered, less the SAME policy''s exclusion group, and a member another policy includes stays covered' {
            Initialize-MamWorld
            $global:LoaMamRoutes[$script:mamUnion] = @{ value = @((New-MamPolicy -Type iosManagedAppProtection -Id 'P-1'), (New-MamPolicy -Type iosManagedAppProtection -Id 'P-2')) }
            $global:LoaMamRoutes[$script:mamTypeUri.iosManagedAppProtection] = @{ value = @(
                    (New-MamPolicy -Type iosManagedAppProtection -Id 'P-1' -IsAssigned $true -Assignments @((New-MamAssign -Kind groupAssignmentTarget -GroupId $script:mamG[1]), (New-MamAssign -Kind exclusionGroupAssignmentTarget -GroupId $script:mamG[2]))),
                    (New-MamPolicy -Type iosManagedAppProtection -Id 'P-2' -IsAssigned $true -Assignments @(New-MamAssign -Kind groupAssignmentTarget -GroupId $script:mamG[3]))
                ) }
            $global:LoaMamRoutes[$script:mamRegistrations] = @{ value = @() }
            Set-MamGroup -Id $script:mamG[1] -Members 'alice@contoso.com', 'bob@contoso.com', 'carol@contoso.com'
            Set-MamGroup -Id $script:mamG[2] -Members 'bob@contoso.com', 'zed@contoso.com'
            Set-MamGroup -Id $script:mamG[3] -Members 'carol@contoso.com', 'erin@contoso.com'
            $e = (Invoke-Mam).Evidence
            @($e.CoveredUpns | Sort-Object) | Should -Be @('alice@contoso.com', 'carol@contoso.com', 'erin@contoso.com') -Because 'bob is excluded by the only policy that includes him'
            $e.PossiblyCoveredUpns.Count | Should -Be 0
            $e.ScopeComplete | Should -BeTrue
        }
        It 'a member excluded by one policy and included by another is covered by the other' {
            Initialize-MamWorld
            $global:LoaMamRoutes[$script:mamUnion] = @{ value = @((New-MamPolicy -Type iosManagedAppProtection -Id 'P-1'), (New-MamPolicy -Type iosManagedAppProtection -Id 'P-2')) }
            $global:LoaMamRoutes[$script:mamTypeUri.iosManagedAppProtection] = @{ value = @(
                    (New-MamPolicy -Type iosManagedAppProtection -Id 'P-1' -IsAssigned $true -Assignments @((New-MamAssign -Kind groupAssignmentTarget -GroupId $script:mamG[1]), (New-MamAssign -Kind exclusionGroupAssignmentTarget -GroupId $script:mamG[2]))),
                    (New-MamPolicy -Type iosManagedAppProtection -Id 'P-2' -IsAssigned $true -Assignments @(New-MamAssign -Kind groupAssignmentTarget -GroupId $script:mamG[3]))
                ) }
            $global:LoaMamRoutes[$script:mamRegistrations] = @{ value = @() }
            Set-MamGroup -Id $script:mamG[1] -Members 'bob@contoso.com'
            Set-MamGroup -Id $script:mamG[2] -Members 'bob@contoso.com'
            Set-MamGroup -Id $script:mamG[3] -Members 'bob@contoso.com'
            $e = (Invoke-Mam).Evidence
            @($e.CoveredUpns) | Should -Be @('bob@contoso.com') -Because 'an exclusion belongs to its own policy'
        }
        It 'an include group is covered with filter type <Filter> and filter id <FilterId> only when the type key says none (or is empty) and no filter id is named; every other shape, an ABSENT type key included, makes it possibly covered' -ForEach @(
            @{ Filter = 'none'; FilterId = $null; Covered = $true }, @{ Filter = ''; FilterId = $null; Covered = $true }, @{ Filter = 'NONE'; FilterId = $null; Covered = $true }, @{ Filter = ' none '; FilterId = '  '; Covered = $true }
            @{ Filter = $null; FilterId = $null; Covered = $false }
            @{ Filter = 'none'; FilterId = '00000000-0000-0000-0000-000000000000'; Covered = $false }, @{ Filter = ''; FilterId = '00000000-0000-0000-0000-000000000000'; Covered = $false }
            @{ Filter = 'include'; FilterId = $null; Covered = $false }, @{ Filter = 'exclude'; FilterId = $null; Covered = $false }, @{ Filter = 'someFutureValue'; FilterId = $null; Covered = $false }
        ) {
            Initialize-MamTypeWorld -Type iosManagedAppProtection -Assignments @(New-MamAssign -Kind groupAssignmentTarget -GroupId $script:mamG[1] -FilterType $Filter -FilterId $FilterId)
            Set-MamGroup -Id $script:mamG[1] -Members 'dave@contoso.com'
            $e = (Invoke-Mam).Evidence
            $e.Complete | Should -BeTrue
            $e.CoveredUpns.Contains('dave@contoso.com') | Should -Be $Covered
            $e.PossiblyCoveredUpns.Contains('dave@contoso.com') | Should -Be (-not $Covered)
        }
        It 'a filter key of another shape (a number, a list) is filtered, never unfiltered' -ForEach @(
            @{ Shape = 'a number'; Value = 0 }, @{ Shape = 'a list'; Value = @('none') }
        ) {
            Initialize-MamTypeWorld -Type iosManagedAppProtection -Assignments @(New-MamAssign -Kind groupAssignmentTarget -GroupId $script:mamG[1] -FilterType $Value)
            Set-MamGroup -Id $script:mamG[1] -Members 'dave@contoso.com'
            $e = (Invoke-Mam).Evidence
            $e.CoveredUpns.Contains('dave@contoso.com') | Should -BeFalse -Because "a filter type that is $Shape is not the text none"
            $e.PossiblyCoveredUpns.Contains('dave@contoso.com') | Should -BeTrue
        }
        It 'a filter-type key that is PRESENT but null is filtered, never unfiltered: a value nobody can read is not the text none (review note N10)' {
            $assign = @{ id = 'ZZCANARY-assignment-null'; target = @{ '@odata.type' = '#microsoft.graph.groupAssignmentTarget'; groupId = $script:mamG[1]; deviceAndAppManagementAssignmentFilterType = $null } }
            Initialize-MamTypeWorld -Type iosManagedAppProtection -Assignments @($assign)
            Set-MamGroup -Id $script:mamG[1] -Members 'dave@contoso.com'
            $e = (Invoke-Mam).Evidence
            $e.CoveredUpns.Contains('dave@contoso.com') | Should -BeFalse
            $e.PossiblyCoveredUpns.Contains('dave@contoso.com') | Should -BeTrue
        }
        It 'reads the per-type lists from BETA (the union list and the registrations stay v1.0), because only the beta assignment target documents the filter properties' {
            Initialize-MamWorld
            $e = (Invoke-Mam).Evidence
            $e.Complete | Should -BeTrue
            @($global:LoaMamCalls) | Should -BeExactly @(
                'v1.0/deviceAppManagement/managedAppPolicies'
                'beta/deviceAppManagement/windowsManagedAppProtections?$expand=assignments'
                'beta/deviceAppManagement/iosManagedAppProtections?$expand=assignments'
                'beta/deviceAppManagement/androidManagedAppProtections?$expand=assignments'
                'beta/deviceAppManagement/targetedManagedAppConfigurations?$expand=assignments'
                'beta/deviceAppManagement/mdmWindowsInformationProtectionPolicies?$expand=assignments'
                'beta/deviceAppManagement/defaultManagedAppProtections'
            )
            Initialize-MamTypeWorld -Type windowsInformationProtectionPolicy -Assignments @()
            (Invoke-Mam).Evidence.Complete | Should -BeTrue
            @($global:LoaMamCalls) | Should -Contain 'beta/deviceAppManagement/windowsInformationProtectionPolicies?$expand=assignments'
            @($global:LoaMamCalls) | Should -Contain 'v1.0/deviceAppManagement/managedAppRegistrations?$expand=appliedPolicies'
            @($global:LoaMamCalls | Where-Object { $_ -like 'v1.0/*' }).Count | Should -Be 2 -Because 'only the union list and the registrations are read from v1.0'
        }
        It 'a FILTERED all-users or all-devices target is possible coverage: one PossibleAllUsersExclusions entry holding the exclusions, and no AllUsersPolicyExclusions entry' -ForEach @(
            @{ Kind = 'allLicensedUsersAssignmentTarget'; Filter = 'include'; FilterId = $null }
            @{ Kind = 'allDevicesAssignmentTarget'; Filter = 'exclude'; FilterId = $null }
            @{ Kind = 'allLicensedUsersAssignmentTarget'; Filter = $null; FilterId = $null }
            @{ Kind = 'allLicensedUsersAssignmentTarget'; Filter = 'none'; FilterId = '00000000-0000-0000-0000-000000000000' }
        ) {
            Initialize-MamTypeWorld -Type iosManagedAppProtection -Assignments @((New-MamAssign -Kind $Kind -FilterType $Filter -FilterId $FilterId), (New-MamAssign -Kind exclusionGroupAssignmentTarget -GroupId $script:mamG[1]))
            Set-MamGroup -Id $script:mamG[1] -Members 'frank@contoso.com'
            $e = (Invoke-Mam).Evidence
            $e.Complete | Should -BeTrue
            $e.ScopeComplete | Should -BeTrue
            $e.AllUsersPolicyExclusions.Count | Should -Be 0 -Because 'a filtered all-users policy is not certain for anybody'
            $e.PossibleAllUsersExclusions.Count | Should -Be 1
            @($e.PossibleAllUsersExclusions[0]) | Should -Be @('frank@contoso.com')
            $e.UnresolvedAllExcept.Count | Should -Be 0
            (Get-IntuneAppProtectionState -Ctx @{ UPN = 'zed@contoso.com' } -Tenant @{ IntuneAppProtection = $e }).Scope | Should -BeExactly 'PossiblyCovered'
            (Get-IntuneAppProtectionState -Ctx @{ UPN = 'frank@contoso.com' } -Tenant @{ IntuneAppProtection = $e }).Scope | Should -BeExactly 'NotCovered' -Because 'the exclusion names her'
        }
        It 'a short <_> retains only the original positives and leaves other accounts unresolved' -ForEach @('include','exclude') {
            $include = $_ -eq 'include'
            $assignments = if ($include) { New-MamAssign -Kind groupAssignmentTarget -GroupId $script:mamG[1] }
                           else {
                               New-MamAssign -Kind allLicensedUsersAssignmentTarget
                               New-MamAssign -Kind exclusionGroupAssignmentTarget -GroupId $script:mamG[1]
                           }
            Initialize-MamTypeWorld -Assignments @($assignments)
            $uri = Get-MamGroupUri $script:mamG[1]
            $global:LoaMamRoutes[$uri] = @{ value=@(@{userPrincipalName='positive'}); '@odata.count'=2 }
            $e = (Invoke-Mam).Evidence
            $e.ScopeComplete | Should -BeFalse
            $global:LoaMamGroupCalls.ToArray() | Should -Be @($uri,$uri)
            $tenant = @{ IntuneAppProtection=$e }
            (Get-IntuneAppProtectionState -Ctx @{ UPN='other' } -Tenant $tenant).Scope | Should -Be 'Unresolved'
            $known = (Get-IntuneAppProtectionState -Ctx @{ UPN='positive' } -Tenant $tenant).Scope
            $known | Should -Be $(if ($include) { 'Covered' } else { 'NotCovered' })
        }
        It 'a filtered all-users target whose exclusion group was not read to its end is an UnresolvedAllExcept entry (its known exclusions), with no PossibleAllUsersExclusions entry' {
            Initialize-MamTypeWorld -Type iosManagedAppProtection -Assignments @((New-MamAssign -Kind allLicensedUsersAssignmentTarget -FilterType 'include'), (New-MamAssign -Kind exclusionGroupAssignmentTarget -GroupId $script:mamG[1]), (New-MamAssign -Kind exclusionGroupAssignmentTarget -GroupId $script:mamG[2]))
            Set-MamGroup -Id $script:mamG[1] -Members 'frank@contoso.com', 'gina@contoso.com' -PageSize 1 -FailAtPage 2
            Set-MamGroup -Id $script:mamG[2] -Members 'hal@contoso.com'
            $e = (Invoke-Mam).Evidence
            $e.ScopeComplete | Should -BeFalse
            $e.PossibleAllUsersExclusions.Count | Should -Be 0
            $e.AllUsersPolicyExclusions.Count | Should -Be 0
            $e.UnresolvedAllExcept.Count | Should -Be 1
            @($e.UnresolvedAllExcept[0] | Sort-Object) | Should -Be @('frank@contoso.com', 'hal@contoso.com') -Because 'the exclusions that were read; her page never arrived'
            (Get-IntuneAppProtectionState -Ctx @{ UPN = 'zed@contoso.com' } -Tenant @{ IntuneAppProtection = $e }).Scope | Should -BeExactly 'Unresolved'
        }
        It 'a policy with a filtered AND an unfiltered all-users target is certain: the unfiltered one decides, in either order' -ForEach @(
            @{ Order = 'filtered first'; First = 'include'; Second = 'none' }, @{ Order = 'unfiltered first'; First = 'none'; Second = 'include' }
        ) {
            Initialize-MamTypeWorld -Type iosManagedAppProtection -Assignments @((New-MamAssign -Kind allLicensedUsersAssignmentTarget -FilterType $First), (New-MamAssign -Kind allDevicesAssignmentTarget -FilterType $Second), (New-MamAssign -Kind exclusionGroupAssignmentTarget -GroupId $script:mamG[1]))
            Set-MamGroup -Id $script:mamG[1] -Members 'frank@contoso.com'
            $e = (Invoke-Mam).Evidence
            $e.AllUsersPolicyExclusions.Count | Should -Be 1 -Because $Order
            $e.PossibleAllUsersExclusions.Count | Should -Be 0 -Because $Order
            (Get-IntuneAppProtectionState -Ctx @{ UPN = 'zed@contoso.com' } -Tenant @{ IntuneAppProtection = $e }).Scope | Should -BeExactly 'Covered'
        }
        It 'a filtered all-users policy beside an unfiltered all-users policy of ANOTHER one keeps both entries and the account Covered' {
            Initialize-MamWorld
            $global:LoaMamRoutes[$script:mamUnion] = @{ value = @((New-MamPolicy -Type iosManagedAppProtection -Id 'P-1'), (New-MamPolicy -Type androidManagedAppProtection -Id 'P-2')) }
            $global:LoaMamRoutes[$script:mamTypeUri.iosManagedAppProtection] = @{ value = @(New-MamPolicy -Type iosManagedAppProtection -Id 'P-1' -IsAssigned $true -Assignments @(New-MamAssign -Kind allLicensedUsersAssignmentTarget -FilterType 'include')) }
            $global:LoaMamRoutes[$script:mamTypeUri.androidManagedAppProtection] = @{ value = @(New-MamPolicy -Type androidManagedAppProtection -Id 'P-2' -IsAssigned $true -Assignments @(New-MamAssign -Kind allLicensedUsersAssignmentTarget)) }
            $global:LoaMamRoutes[$script:mamRegistrations] = @{ value = @() }
            $e = (Invoke-Mam).Evidence
            $e.AllUsersPolicyExclusions.Count | Should -Be 1
            $e.PossibleAllUsersExclusions.Count | Should -Be 1
            (Get-IntuneAppProtectionState -Ctx @{ UPN = 'zed@contoso.com' } -Tenant @{ IntuneAppProtection = $e }).Scope | Should -BeExactly 'Covered' -Because 'Covered wins over PossiblyCovered'
        }
        It 'a filter id the read returns is never stored or printed' {
            Initialize-MamTypeWorld -Type iosManagedAppProtection -Assignments @(New-MamAssign -Kind allLicensedUsersAssignmentTarget -FilterType 'include' -FilterId 'ZZCANARY-filter-id')
            $r = Invoke-Mam
            ((ConvertTo-MamText $r.Evidence) + ';' + ($r.Console -join ';') + ';' + ($r.Warnings -join ';')) | Should -Not -Match 'ZZCANARY'
        }
        It 'a filtered include loses the same policy''s exclusions and never lists a member that is covered for certain elsewhere' {
            Initialize-MamWorld
            $global:LoaMamRoutes[$script:mamUnion] = @{ value = @((New-MamPolicy -Type iosManagedAppProtection -Id 'P-1'), (New-MamPolicy -Type iosManagedAppProtection -Id 'P-2')) }
            $global:LoaMamRoutes[$script:mamTypeUri.iosManagedAppProtection] = @{ value = @(
                    (New-MamPolicy -Type iosManagedAppProtection -Id 'P-1' -IsAssigned $true -Assignments @((New-MamAssign -Kind groupAssignmentTarget -GroupId $script:mamG[1] -FilterType 'include'), (New-MamAssign -Kind exclusionGroupAssignmentTarget -GroupId $script:mamG[2]))),
                    (New-MamPolicy -Type iosManagedAppProtection -Id 'P-2' -IsAssigned $true -Assignments @(New-MamAssign -Kind groupAssignmentTarget -GroupId $script:mamG[3]))
                ) }
            $global:LoaMamRoutes[$script:mamRegistrations] = @{ value = @() }
            Set-MamGroup -Id $script:mamG[1] -Members 'carol@contoso.com', 'dave@contoso.com', 'erin@contoso.com'
            Set-MamGroup -Id $script:mamG[2] -Members 'dave@contoso.com'
            Set-MamGroup -Id $script:mamG[3] -Members 'carol@contoso.com'
            $e = (Invoke-Mam).Evidence
            @($e.CoveredUpns) | Should -Be @('carol@contoso.com')
            @($e.PossiblyCoveredUpns) | Should -Be @('erin@contoso.com') -Because 'dave is excluded, carol is covered for certain'
        }
        It 'an all-users target lists that policy''s exclusion members; an all-devices target does the same; without an exclusion the entry is empty' -ForEach @(
            @{ Kind = 'allLicensedUsersAssignmentTarget' }, @{ Kind = 'allDevicesAssignmentTarget' }
        ) {
            Initialize-MamTypeWorld -Type targetedManagedAppConfiguration -Assignments @((New-MamAssign -Kind $Kind), (New-MamAssign -Kind exclusionGroupAssignmentTarget -GroupId $script:mamG[1]))
            Set-MamGroup -Id $script:mamG[1] -Members 'Frank@Contoso.com', 'grace@contoso.com'
            $e = (Invoke-Mam).Evidence
            $e.AllUsersPolicyExclusions.Count | Should -Be 1
            @($e.AllUsersPolicyExclusions[0] | Sort-Object) | Should -BeExactly @('frank@contoso.com', 'grace@contoso.com') -Because 'lower-case UPNs, whatever case the group lookup returned'
            $e.CoveredUpns.Count | Should -Be 0 -Because 'an all-users target is listed as exclusions, not as members'
            Initialize-MamTypeWorld -Type targetedManagedAppConfiguration -Assignments @(New-MamAssign -Kind $Kind)
            $none = (Invoke-Mam).Evidence
            $none.AllUsersPolicyExclusions.Count | Should -Be 1
            $none.AllUsersPolicyExclusions[0].Count | Should -Be 0
        }
        It 'a group of thousands of members is read in full over its pages: no member count, no circuit breaker, and it never stands for everyone' {
            Initialize-MamTypeWorld -Type iosManagedAppProtection -Assignments @(New-MamAssign -Kind groupAssignmentTarget -GroupId $script:mamG[1])
            Set-MamGroup -Id $script:mamG[1] -Members @(1..2500 | ForEach-Object { 'user{0:D4}@contoso.com' -f $_ }) -PageSize 1000
            $e = (Invoke-Mam).Evidence
            $e.Complete | Should -BeTrue
            $e.ScopeComplete | Should -BeTrue -Because 'every page was read'
            $global:LoaMamGroupCalls.Count | Should -Be 3 -Because '2,500 members in pages of 1,000'
            $e.CoveredUpns.Count | Should -Be 2500
            $e.CoveredUpns.Contains('user0001@contoso.com') | Should -BeTrue
            $e.CoveredUpns.Contains('user2500@contoso.com') | Should -BeTrue -Because 'a member on the last page is read'
            $e.PossiblyCoveredUpns.Count | Should -Be 0
            $e.AllUsersPolicyExclusions.Count | Should -Be 0 -Because 'a big group is a group, not everyone'
        }
        It 'an assigned policy with an exclusion group only reaches nobody and an unassigned one reaches nobody either' {
            Initialize-MamTypeWorld -Type iosManagedAppProtection -Assignments @(New-MamAssign -Kind exclusionGroupAssignmentTarget -GroupId $script:mamG[1])
            Set-MamGroup -Id $script:mamG[1] -Members 'zed@contoso.com'
            $e = (Invoke-Mam).Evidence
            $e.AllUsersPolicyExclusions.Count | Should -Be 0
            $e.CoveredUpns.Count | Should -Be 0
            $e.ScopeComplete | Should -BeTrue
            $global:LoaMamGroupCalls.Count | Should -Be 0 -Because 'an exclusion that nothing includes is never looked up'
            Initialize-MamTypeWorld -Type windowsInformationProtectionPolicy -Assignments @() -IsAssigned $false
            $unassigned = (Invoke-Mam).Evidence
            $unassigned.AllUsersPolicyExclusions.Count | Should -Be 0
            $unassigned.CoveredUpns.Count | Should -Be 0
            $unassigned.PossiblyCoveredUpns.Count | Should -Be 0
            $unassigned.ScopeComplete | Should -BeTrue -Because 'no assignment is a read assignment scope'
            $unassigned.Complete | Should -BeTrue
            $unassigned.PolicyCount | Should -Be 1
            $global:LoaMamGroupCalls.Count | Should -Be 0 -Because 'a policy that reaches nobody needs no group lookup'
        }
        It 'reads every group through the shared list reader: the transitive user members, only the principal name, 999 a page, one request each' {
            Initialize-MamTypeWorld -Type iosManagedAppProtection -Assignments @((New-MamAssign -Kind groupAssignmentTarget -GroupId $script:mamG[1]), (New-MamAssign -Kind exclusionGroupAssignmentTarget -GroupId $script:mamG[2]))
            Set-MamGroup -Id $script:mamG[1] -Members 'alice@contoso.com'
            Set-MamGroup -Id $script:mamG[2] -Members 'bob@contoso.com'
            $e = (Invoke-Mam).Evidence
            $e.ScopeComplete | Should -BeTrue
            $global:LoaMamGroupCalls.Count | Should -Be 2
            foreach ($id in $script:mamG[1], $script:mamG[2]) {
                ($global:LoaMamGroupCalls -ccontains (Get-MamGroupUri -Id $id)) | Should -BeTrue -Because 'one request per group, to exactly this address'
            }
            (Get-MamGroupUri -Id $script:mamG[1]) | Should -BeExactly ('v1.0/groups/' + $script:mamG[1] + '/transitiveMembers/microsoft.graph.user?$select=userPrincipalName&$top=999&$count=true') -Because 'the address is spelled out once here, so the fixture cannot drift from the contract'
        }
        It 'a group id that is not a GUID is never looked up, and the policy that names it contributes nothing and leaves the scope unread' {
            Initialize-MamTypeWorld -Type iosManagedAppProtection -Assignments @((New-MamAssign -Kind groupAssignmentTarget -GroupId $script:mamG[1]), (New-MamAssign -Kind groupAssignmentTarget -GroupId 'not-a-guid'))
            Set-MamGroup -Id $script:mamG[1] -Members 'alice@contoso.com'
            $e = (Invoke-Mam).Evidence
            $global:LoaMamGroupCalls.Count | Should -Be 0 -Because 'an assignment this audit cannot read might be an exclusion, so nothing of the policy is taken as certain'
            $e.ScopeComplete | Should -BeFalse
            $e.CoveredUpns.Count | Should -Be 0
            $e.Complete | Should -BeTrue
        }
    }

    Context 'assignment scope that could not be read' {
        It 'a policy missing from its type''s list has no readable scope' {
            Initialize-MamTypeWorld -Type androidManagedAppProtection -Assignments @()
            $global:LoaMamRoutes[$script:mamTypeUri.androidManagedAppProtection] = @{ value = @() }
            $e = (Invoke-Mam).Evidence
            $e.Complete | Should -BeTrue
            $e.ScopeComplete | Should -BeFalse
        }
        It 'a type list that fails after its first page leaves the enumeration incomplete and the scope unread, though the policy was found on that page, and keeps what the page gave' {
            Initialize-MamTypeWorld -Type iosManagedAppProtection -Assignments @(New-MamAssign -Kind groupAssignmentTarget -GroupId $script:mamG[1])
            $next = 'https://graph.microsoft.com/beta/deviceAppManagement/iosManagedAppProtections?$skiptoken=p2'
            $global:LoaMamRoutes[$script:mamTypeUri.iosManagedAppProtection].'@odata.nextLink' = $next
            $global:LoaMamRoutes[$next] = New-MamError -Status 500
            Set-MamGroup -Id $script:mamG[1] -Members 'alice@contoso.com'
            $e = (Invoke-Mam).Evidence
            $e.Complete | Should -BeFalse -Because 'the type''s list is part of the enumeration and was not read to its end'
            $e.FailureReason | Should -BeExactly 'PagingFailure'
            @($e.UnreadSources) | Should -Be @('iosManagedAppProtections')
            $e.ScopeComplete | Should -BeFalse
            $e.CoveredUpns.Contains('alice@contoso.com') | Should -BeTrue -Because 'the policy was on the page that was read'
        }
        It 'a type list holding a policy the union list did not return adds it to the policies, and the scope of both is read from that list' {
            Initialize-MamTypeWorld -Type androidManagedAppProtection -Assignments @()
            $global:LoaMamRoutes[$script:mamTypeUri.androidManagedAppProtection] = @{ value = @(
                    (New-MamPolicy -Type androidManagedAppProtection -Id 'P-ONE-1' -IsAssigned $false -Assignments @()),
                    (New-MamPolicy -Type androidManagedAppProtection -Id 'P-EXTRA' -IsAssigned $true -Assignments @(New-MamAssign -Kind groupAssignmentTarget -GroupId $script:mamG[1]))
                ) }
            Set-MamGroup -Id $script:mamG[1] -Members 'alice@contoso.com'
            $e = (Invoke-Mam).Evidence
            $e.PolicyCount | Should -Be 2 -Because 'the union list returned one policy, the type''s own list returned both'
            $e.TypeCounts['androidManagedAppProtection'] | Should -Be 2
            $e.Complete | Should -BeTrue
            $e.ScopeComplete | Should -BeTrue
            $e.CoveredUpns.Contains('alice@contoso.com') | Should -BeTrue -Because 'the extra policy''s assignments come from the list that returned it'
        }
        It 'a policy whose item has no readable assignments (<Name>) has no readable scope' -ForEach @(
            @{ Name = 'no assignments key'; Mutate = { param($p) $p.Remove('assignments') } }
            @{ Name = 'assignments null'; Mutate = { param($p) $p['assignments'] = $null } }
            @{ Name = 'assignments text'; Mutate = { param($p) $p['assignments'] = 'x' } }
            @{ Name = 'assignments paged'; Mutate = { param($p) $p['assignments@odata.nextLink'] = 'https://graph.microsoft.com/v1.0/x' } }
        ) {
            Initialize-MamTypeWorld -Type iosManagedAppProtection -Assignments @(New-MamAssign -Kind allLicensedUsersAssignmentTarget)
            $item = $global:LoaMamRoutes[$script:mamTypeUri.iosManagedAppProtection].value[0]
            & $Mutate $item
            $e = (Invoke-Mam).Evidence
            $e.Complete | Should -BeTrue
            $e.ScopeComplete | Should -BeFalse
        }
        It 'a policy flagged assigned with an empty assignment list contradicts itself: scope unread' {
            Initialize-MamTypeWorld -Type iosManagedAppProtection -Assignments @() -IsAssigned $true
            (Invoke-Mam).Evidence.ScopeComplete | Should -BeFalse
        }
        It 'an assignment target of a kind this audit does not know, or no target at all, leaves the scope unread' -ForEach @(
            @{ Name = 'an unknown kind'; Assignment = @{ target = @{ '@odata.type' = '#microsoft.graph.futureAssignmentTarget' } } }
            @{ Name = 'a target without a type'; Assignment = @{ target = @{ groupId = 'aaaaaaaa-aaaa-aaaa-aaaa-000000000001' } } }
            @{ Name = 'no target'; Assignment = @{ id = 'x' } }
            @{ Name = 'a target that is text'; Assignment = @{ target = 'x' } }
            @{ Name = 'an include group without a group id'; Assignment = @{ target = @{ '@odata.type' = '#microsoft.graph.groupAssignmentTarget' } } }
        ) {
            Initialize-MamTypeWorld -Type iosManagedAppProtection -Assignments @($Assignment)
            $e = (Invoke-Mam).Evidence
            $e.ScopeComplete | Should -BeFalse
            $e.CoveredUpns.Count | Should -Be 0
        }
        It 'a group page <Name> is a failed read, never an empty group: the scope is unread and the group''s members are not covered' -ForEach @(
            @{ Name = 'that is null'; Page = $null }
            @{ Name = 'without a value key'; Page = @{ '@odata.context' = 'x' } }
            @{ Name = 'whose value is not a list'; Page = @{ value = 'x' } }
        ) {
            Initialize-MamTypeWorld -Type iosManagedAppProtection -Assignments @(New-MamAssign -Kind groupAssignmentTarget -GroupId $script:mamG[1])
            Set-MamGroup -Id $script:mamG[1] -Members 'alice@contoso.com'
            $global:LoaMamRoutes[(Get-MamGroupUri -Id $script:mamG[1])] = $Page
            $e = (Invoke-Mam).Evidence
            $e.Complete | Should -BeTrue -Because 'the policy lists were all read'
            $e.ScopeComplete | Should -BeFalse -Because 'an unreadable page is not a group with no members'
            $e.CoveredUpns.Contains('alice@contoso.com') | Should -BeFalse
            $e.CoveredUpns.Count | Should -Be 0
            $e.PossiblyCoveredUpns.Count | Should -Be 0
            # Control (non-vacuity): the same world with a group that answers properly is read in full.
            Set-MamGroup -Id $script:mamG[1] -Members 'alice@contoso.com'
            Reset-LoaGroupMembershipState -Access Granted
            $good = (Invoke-Mam).Evidence
            $good.ScopeComplete | Should -BeTrue
            $good.CoveredUpns.Contains('alice@contoso.com') | Should -BeTrue
        }
        It 'an include group whose second page fails leaves the scope unread and keeps the first page''s members as possibly covered, never as covered' {
            Initialize-MamTypeWorld -Type iosManagedAppProtection -Assignments @(New-MamAssign -Kind groupAssignmentTarget -GroupId $script:mamG[1])
            Set-MamGroup -Id $script:mamG[1] -Members 'alice@contoso.com', 'bob@contoso.com', 'carol@contoso.com' -PageSize 2 -FailAtPage 2
            $e = (Invoke-Mam).Evidence
            $e.Complete | Should -BeTrue -Because 'the policy lists were all read'
            $e.ScopeComplete | Should -BeFalse -Because 'the group was not read to its end'
            @($e.CoveredUpns | Sort-Object) | Should -Be @('alice@contoso.com', 'bob@contoso.com') -Because 'owner 2026-11-07: a member the group RETURNED is in it, so the policy reaches it for certain (no filter, every exclusion read) even though a later page failed'
            $e.CoveredUpns.Contains('carol@contoso.com') | Should -BeFalse -Because 'she is on the page that was never read'
            $e.PossiblyCoveredUpns.Count | Should -Be 0 -Because 'a returned member of an unfiltered policy is established, not possible'
            # Control (non-vacuity): the same group read to its end is covered and the scope is read.
            Set-MamGroup -Id $script:mamG[1] -Members 'alice@contoso.com', 'bob@contoso.com', 'carol@contoso.com' -PageSize 2
            Reset-LoaGroupMembershipState -Access Granted
            $whole = (Invoke-Mam).Evidence
            $whole.ScopeComplete | Should -BeTrue
            @($whole.CoveredUpns | Sort-Object) | Should -Be @('alice@contoso.com', 'bob@contoso.com', 'carol@contoso.com')
            $whole.PossiblyCoveredUpns.Count | Should -Be 0
        }
        It 'an include group whose first page answers with <What> reads nothing: the scope is unread and nobody is covered or possibly covered' -ForEach @(
            @{ What = 'a server error'; Status = 500 }, @{ What = 'a refusal'; Status = 403 }, @{ What = 'not found (a deleted group)'; Status = 404 }, @{ What = 'an error with no status'; Status = 0 }
        ) {
            Initialize-MamTypeWorld -Type iosManagedAppProtection -Assignments @(New-MamAssign -Kind groupAssignmentTarget -GroupId $script:mamG[1])
            Set-MamGroup -Id $script:mamG[1] -Members 'alice@contoso.com' -FailAtPage 1 -FailStatus $Status
            $e = (Invoke-Mam).Evidence
            $e.Complete | Should -BeTrue
            $e.ScopeComplete | Should -BeFalse
            $e.CoveredUpns.Count | Should -Be 0
            $e.PossiblyCoveredUpns.Count | Should -Be 0
        }
        It 'a group member whose principal name cannot be read leaves the scope unread: who it is stays unknown, the members that can be read are covered' -ForEach @(
            @{ Name = 'a member without a principal name'; Member = @{ id = 'x' } }
            @{ Name = 'a member whose principal name is blank'; Member = @{ userPrincipalName = '   ' } }
            @{ Name = 'a member that is text'; Member = 'x' }
        ) {
            Initialize-MamTypeWorld -Type iosManagedAppProtection -Assignments @(New-MamAssign -Kind groupAssignmentTarget -GroupId $script:mamG[1])
            $global:LoaMamRoutes[(Get-MamGroupUri -Id $script:mamG[1])] = @{ value = @(@{ userPrincipalName = 'alice@contoso.com' }, $Member) }
            $e = (Invoke-Mam).Evidence
            $e.ScopeComplete | Should -BeFalse -Because $Name
            @($e.CoveredUpns) | Should -Be @('alice@contoso.com') -Because 'owner 2026-11-07: the member that CAN be read is in the group, so it is established; who the unreadable member is stays unknown'
            $e.PossiblyCoveredUpns.Count | Should -Be 0
        }
        It 'an exclusion group whose second page fails leaves the scope unread: that policy''s members are unresolved, never covered or possibly covered' {
            Initialize-MamTypeWorld -Type iosManagedAppProtection -Assignments @((New-MamAssign -Kind groupAssignmentTarget -GroupId $script:mamG[1]), (New-MamAssign -Kind exclusionGroupAssignmentTarget -GroupId $script:mamG[2]))
            Set-MamGroup -Id $script:mamG[1] -Members 'alice@contoso.com', 'bob@contoso.com'
            Set-MamGroup -Id $script:mamG[2] -Members 'bob@contoso.com' -FailAtPage 2
            $e = (Invoke-Mam).Evidence
            $e.ScopeComplete | Should -BeFalse
            $e.CoveredUpns.Count | Should -Be 0 -Because 'who is excluded is not known, so nobody is covered for certain'
            $e.PossiblyCoveredUpns.Count | Should -Be 0 -Because 'owner 2026-11-07: an unfinished read establishes no reach, and a possible reach is one left open on a COMPLETE read'
            @($e.UnresolvedUpns) | Should -Be @('alice@contoso.com') -Because 'alice is named by the unfinished read; bob is known to be excluded, so his reach is resolved (this policy does not reach him)'
        }
        It 'an exclusion group that answers with a null page is an unresolved exclusion, never an empty one: the policy''s members are unresolved' {
            Initialize-MamTypeWorld -Type iosManagedAppProtection -Assignments @((New-MamAssign -Kind groupAssignmentTarget -GroupId $script:mamG[1]), (New-MamAssign -Kind exclusionGroupAssignmentTarget -GroupId $script:mamG[2]))
            Set-MamGroup -Id $script:mamG[1] -Members 'alice@contoso.com', 'bob@contoso.com'
            $global:LoaMamRoutes[(Get-MamGroupUri -Id $script:mamG[2])] = $null
            $e = (Invoke-Mam).Evidence
            $e.ScopeComplete | Should -BeFalse -Because 'a null page is not an exclusion group with no members'
            $e.CoveredUpns.Count | Should -Be 0 -Because 'who is excluded is not known'
            $e.PossiblyCoveredUpns.Count | Should -Be 0 -Because 'owner 2026-11-07: an unfinished read establishes no reach'
            @($e.UnresolvedUpns | Sort-Object) | Should -Be @('alice@contoso.com', 'bob@contoso.com') -Because 'both are named by a read whose exclusions were never read'
        }
        It 'an exclusion group that fails leaves the all-users policy''s exclusions unknown: no all-users entry, an UnresolvedAllExcept entry of the exclusions that were read, and the scope is unread' {
            Initialize-MamTypeWorld -Type targetedManagedAppConfiguration -Assignments @((New-MamAssign -Kind allLicensedUsersAssignmentTarget), (New-MamAssign -Kind exclusionGroupAssignmentTarget -GroupId $script:mamG[1]))
            Set-MamGroup -Id $script:mamG[1] -Members 'zed@contoso.com', 'yuri@contoso.com' -PageSize 1 -FailAtPage 2
            $e = (Invoke-Mam).Evidence
            $e.ScopeComplete | Should -BeFalse
            $e.AllUsersPolicyExclusions.Count | Should -Be 0 -Because 'the first page named zed but yuri is on the page that failed: a partial list would read yuri, and everyone else it never reached, as covered for certain, so it is certain for nobody (owner 2026-11-07, per account)'
            $e.UnresolvedAllExcept.Count | Should -Be 1
            @($e.UnresolvedAllExcept[0]) | Should -Be @('zed@contoso.com') -Because 'zed was read as excluded: this policy does not reach him, so his reach is resolved'
        }
        It 'through the state reader, a failed exclusion group of an all-users policy places nobody as covered: <Upn> -> <Scope>' -ForEach @(
            @{ Upn = 'yuri@contoso.com'; Scope = 'Unresolved' }
            @{ Upn = 'anybody@contoso.com'; Scope = 'Unresolved' }
            @{ Upn = 'zed@contoso.com'; Scope = 'NotCovered' }
        ) {
            Initialize-MamTypeWorld -Type targetedManagedAppConfiguration -Assignments @((New-MamAssign -Kind allLicensedUsersAssignmentTarget), (New-MamAssign -Kind exclusionGroupAssignmentTarget -GroupId $script:mamG[1]))
            Set-MamGroup -Id $script:mamG[1] -Members 'zed@contoso.com', 'yuri@contoso.com' -PageSize 1 -FailAtPage 2
            $e = (Invoke-Mam).Evidence
            $s = Get-IntuneAppProtectionState -Ctx @{ UPN = $Upn } -Tenant @{ IntuneAppProtection = $e }
            $s.State | Should -BeExactly 'Present'
            $s.Scope | Should -BeExactly $Scope -Because 'who the policy excludes was not read to its end; owner 2026-11-07, per account: yuri and everyone the read never reached stay Unresolved, zed was read as excluded and is resolved (NotCovered), never made Unknown by another account''s failed read'
        }
        It 'through the state reader, a second all-users policy whose exclusions WERE read still places an account it does not exclude as covered (control)' {
            Initialize-MamWorld
            $global:LoaMamRoutes[$script:mamUnion] = @{ value = @((New-MamPolicy -Type targetedManagedAppConfiguration -Id 'P-T-1'), (New-MamPolicy -Type iosManagedAppProtection -Id 'P-I-1')) }
            $global:LoaMamRoutes[$script:mamTypeUri.targetedManagedAppConfiguration] = @{ value = @(New-MamPolicy -Type targetedManagedAppConfiguration -Id 'P-T-1' -IsAssigned $true -Assignments @((New-MamAssign -Kind allLicensedUsersAssignmentTarget), (New-MamAssign -Kind exclusionGroupAssignmentTarget -GroupId $script:mamG[1]))) }
            $global:LoaMamRoutes[$script:mamTypeUri.iosManagedAppProtection] = @{ value = @(New-MamPolicy -Type iosManagedAppProtection -Id 'P-I-1' -IsAssigned $true -Assignments @((New-MamAssign -Kind allLicensedUsersAssignmentTarget), (New-MamAssign -Kind exclusionGroupAssignmentTarget -GroupId $script:mamG[2]))) }
            $global:LoaMamRoutes[$script:mamRegistrations] = @{ value = @() }
            Set-MamGroup -Id $script:mamG[1] -Members 'zed@contoso.com', 'yuri@contoso.com' -PageSize 1 -FailAtPage 2
            Set-MamGroup -Id $script:mamG[2] -Members 'yuri@contoso.com'
            $e = (Invoke-Mam).Evidence
            (Get-IntuneAppProtectionState -Ctx @{ UPN = 'anybody@contoso.com' } -Tenant @{ IntuneAppProtection = $e }).Scope | Should -BeExactly 'Covered' -Because 'the iOS policy reaches every user but yuri, and its exclusions were read to the end'
            (Get-IntuneAppProtectionState -Ctx @{ UPN = 'yuri@contoso.com' } -Tenant @{ IntuneAppProtection = $e }).Scope | Should -BeExactly 'Unresolved' -Because 'the iOS policy excludes yuri and the other policy''s exclusions are unknown'
        }
    }

    Context 'what an unfinished read leaves open, account by account (owner 2026-11-07: UnresolvedUpns and UnresolvedAllExcept)' {
        # Every site that leaves the scope unread records WHO it leaves open: UnresolvedUpns names accounts, one UnresolvedAllExcept entry per policy says "everybody but the accounts
        # in this entry" (the accounts that policy is KNOWN not to reach). The state reader (Helpers) turns that into a scope per account; each It below also runs the reader, so the
        # evidence and its reading are pinned together. An entry is shown as its UPNs joined with '+' ('' is a policy that knows nobody).
        It 'a policy with no readable carrier (missing from its type''s list) leaves everybody open: one entry that knows nobody' {
            Initialize-MamTypeWorld -Type androidManagedAppProtection -Assignments @()
            $global:LoaMamRoutes[$script:mamTypeUri.androidManagedAppProtection] = @{ value = @() }
            $e = (Invoke-Mam).Evidence
            $e.ScopeComplete | Should -BeFalse
            $e.UnresolvedAllExcept.Count | Should -Be 1
            $e.UnresolvedAllExcept[0].Count | Should -Be 0
            $e.UnresolvedUpns.Count | Should -Be 0
            (Get-IntuneAppProtectionState -Ctx @{ UPN = 'anybody@contoso.com' } -Tenant @{ IntuneAppProtection = $e }).Scope | Should -BeExactly 'Unresolved'
        }
        It 'assignments that are <Name> leave everybody open: one entry that knows nobody, nobody covered' -ForEach @(
            @{ Name = 'missing'; Mutate = { param($p) $p.Remove('assignments') } }
            @{ Name = 'null'; Mutate = { param($p) $p['assignments'] = $null } }
            @{ Name = 'text'; Mutate = { param($p) $p['assignments'] = 'x' } }
            @{ Name = 'paged'; Mutate = { param($p) $p['assignments@odata.nextLink'] = 'https://graph.microsoft.com/v1.0/x' } }
        ) {
            Initialize-MamTypeWorld -Type iosManagedAppProtection -Assignments @(New-MamAssign -Kind allLicensedUsersAssignmentTarget)
            & $Mutate $global:LoaMamRoutes[$script:mamTypeUri.iosManagedAppProtection].value[0]
            $e = (Invoke-Mam).Evidence
            $e.ScopeComplete | Should -BeFalse
            $e.UnresolvedAllExcept.Count | Should -Be 1 -Because $Name
            $e.UnresolvedAllExcept[0].Count | Should -Be 0 -Because $Name
            $e.UnresolvedUpns.Count | Should -Be 0
            $e.AllUsersPolicyExclusions.Count | Should -Be 0 -Because 'an unreadable policy is no all-users entry'
            $e.CoveredUpns.Count | Should -Be 0
        }
        It 'a policy flagged assigned with an empty assignment list leaves everybody open (nothing to read, though something should be there)' {
            Initialize-MamTypeWorld -Type iosManagedAppProtection -Assignments @() -IsAssigned $true
            $e = (Invoke-Mam).Evidence
            $e.ScopeComplete | Should -BeFalse
            $e.UnresolvedAllExcept.Count | Should -Be 1
            $e.UnresolvedAllExcept[0].Count | Should -Be 0
            # Control (non-vacuity): flagged NOT assigned with nothing to read reaches nobody and records nothing.
            Initialize-MamTypeWorld -Type iosManagedAppProtection -Assignments @() -IsAssigned $false
            $none = (Invoke-Mam).Evidence
            $none.ScopeComplete | Should -BeTrue
            $none.UnresolvedAllExcept.Count | Should -Be 0
        }
        It 'an assignment this audit cannot read (<Name>) leaves everybody open: it might be an exclusion, or an include of anyone' -ForEach @(
            @{ Name = 'an unknown kind'; Assignment = @{ target = @{ '@odata.type' = '#microsoft.graph.futureAssignmentTarget' } } }
            @{ Name = 'no target'; Assignment = @{ id = 'x' } }
            @{ Name = 'an include group without a group id'; Assignment = @{ target = @{ '@odata.type' = '#microsoft.graph.groupAssignmentTarget' } } }
        ) {
            Initialize-MamTypeWorld -Type iosManagedAppProtection -Assignments @((New-MamAssign -Kind groupAssignmentTarget -GroupId $script:mamG[1]), $Assignment)
            Set-MamGroup -Id $script:mamG[1] -Members 'alice@contoso.com'
            $e = (Invoke-Mam).Evidence
            $e.ScopeComplete | Should -BeFalse
            $e.UnresolvedAllExcept.Count | Should -Be 1
            $e.UnresolvedAllExcept[0].Count | Should -Be 0
            $e.CoveredUpns.Count | Should -Be 0 -Because 'nothing of a policy with an unreadable assignment is taken as certain'
            (Get-IntuneAppProtectionState -Ctx @{ UPN = 'alice@contoso.com' } -Tenant @{ IntuneAppProtection = $e }).Scope | Should -BeExactly 'Unresolved'
        }
        It 'an exclusion group that failed on a policy that is NOT all-users names the include group''s members it cannot place (UnresolvedUpns) and leaves the rest resolved' {
            Initialize-MamTypeWorld -Type iosManagedAppProtection -Assignments @((New-MamAssign -Kind groupAssignmentTarget -GroupId $script:mamG[1]), (New-MamAssign -Kind exclusionGroupAssignmentTarget -GroupId $script:mamG[2]))
            Set-MamGroup -Id $script:mamG[1] -Members 'alice@contoso.com', 'bob@contoso.com'
            Set-MamGroup -Id $script:mamG[2] -Members 'bob@contoso.com' -FailAtPage 2
            $e = (Invoke-Mam).Evidence
            @($e.UnresolvedUpns) | Should -Be @('alice@contoso.com') -Because 'bob was read as excluded: his reach is resolved'
            $e.UnresolvedAllExcept.Count | Should -Be 0 -Because 'every include group was read to its end: nobody else is open'
            $e.AllUsersPolicyExclusions.Count | Should -Be 0
            $e.CoveredUpns.Count | Should -Be 0
            $e.PossiblyCoveredUpns.Count | Should -Be 0
            $scope = { param($upn) (Get-IntuneAppProtectionState -Ctx @{ UPN = $upn } -Tenant @{ IntuneAppProtection = $e }).Scope }
            (& $scope 'alice@contoso.com') | Should -BeExactly 'Unresolved' -Because 'named by a read that did not finish'
            (& $scope 'bob@contoso.com') | Should -BeExactly 'NotCovered' -Because 'known excluded: resolved despite the partial read (rule 2)'
            (& $scope 'carol@contoso.com') | Should -BeExactly 'NotCovered' -Because 'in no group of this policy: one failed group read does not make every account Unknown'
        }
        It 'an exclusion group that failed on an all-users policy: no all-users entry, one open entry holding the exclusions that WERE read, and a known-excluded account resolved' {
            Initialize-MamTypeWorld -Type targetedManagedAppConfiguration -Assignments @((New-MamAssign -Kind allLicensedUsersAssignmentTarget), (New-MamAssign -Kind exclusionGroupAssignmentTarget -GroupId $script:mamG[1]))
            Set-MamGroup -Id $script:mamG[1] -Members 'zed@contoso.com', 'yuri@contoso.com' -PageSize 1 -FailAtPage 2
            $e = (Invoke-Mam).Evidence
            $e.AllUsersPolicyExclusions.Count | Should -Be 0 -Because 'a partial exclusion set is never an all-users entry'
            @($e.UnresolvedAllExcept | ForEach-Object { (@($_ | Sort-Object)) -join '+' }) | Should -Be @('zed@contoso.com')
            $e.UnresolvedUpns.Count | Should -Be 0
            $e.CoveredUpns.Count | Should -Be 0
            $scope = { param($upn) (Get-IntuneAppProtectionState -Ctx @{ UPN = $upn } -Tenant @{ IntuneAppProtection = $e }).Scope }
            (& $scope 'zed@contoso.com') | Should -BeExactly 'NotCovered' -Because 'the policy does not reach the account the read named as excluded'
            (& $scope 'yuri@contoso.com') | Should -BeExactly 'Unresolved' -Because 'missing from the fetched portion of the exclusion group: nobody can say'
        }
        It 'an include group that fails after page 1: its returned members are covered for certain, and every account it never listed is open except the policy''s known exclusions' {
            Initialize-MamTypeWorld -Type iosManagedAppProtection -Assignments @((New-MamAssign -Kind groupAssignmentTarget -GroupId $script:mamG[1]), (New-MamAssign -Kind exclusionGroupAssignmentTarget -GroupId $script:mamG[2]))
            Set-MamGroup -Id $script:mamG[1] -Members 'alice@contoso.com', 'bob@contoso.com', 'carol@contoso.com' -PageSize 2 -FailAtPage 2
            Set-MamGroup -Id $script:mamG[2] -Members 'bob@contoso.com'
            $e = (Invoke-Mam).Evidence
            $e.ScopeComplete | Should -BeFalse
            @($e.CoveredUpns) | Should -Be @('alice@contoso.com') -Because 'a returned member of an unfiltered policy is certain, less the exclusions that were read (bob)'
            @($e.UnresolvedAllExcept | ForEach-Object { (@($_ | Sort-Object)) -join '+' }) | Should -Be @('bob@contoso.com') -Because 'the accounts the group never listed are open, except the one the policy is known not to reach'
            $e.UnresolvedUpns.Count | Should -Be 0
            $scope = { param($upn) (Get-IntuneAppProtectionState -Ctx @{ UPN = $upn } -Tenant @{ IntuneAppProtection = $e }).Scope }
            (& $scope 'alice@contoso.com') | Should -BeExactly 'Covered' -Because 'established stays established'
            (& $scope 'bob@contoso.com') | Should -BeExactly 'NotCovered' -Because 'excluded by a group that was read'
            (& $scope 'carol@contoso.com') | Should -BeExactly 'Unresolved' -Because 'on the page that never arrived'
        }
        It 'an include group that fails and exclusions that are not all known: the returned members are named, the open entry holds the exclusions that were read' {
            Initialize-MamTypeWorld -Type iosManagedAppProtection -Assignments @((New-MamAssign -Kind groupAssignmentTarget -GroupId $script:mamG[1]), (New-MamAssign -Kind exclusionGroupAssignmentTarget -GroupId $script:mamG[2]))
            Set-MamGroup -Id $script:mamG[1] -Members 'alice@contoso.com', 'bob@contoso.com', 'carol@contoso.com' -PageSize 2 -FailAtPage 2
            Set-MamGroup -Id $script:mamG[2] -Members 'bob@contoso.com', 'dave@contoso.com' -PageSize 1 -FailAtPage 2
            $e = (Invoke-Mam).Evidence
            $e.CoveredUpns.Count | Should -Be 0 -Because 'the exclusions are not all known: nothing certain'
            $e.PossiblyCoveredUpns.Count | Should -Be 0
            @($e.UnresolvedUpns) | Should -Be @('alice@contoso.com') -Because 'returned and not known excluded (bob was read as excluded)'
            @($e.UnresolvedAllExcept | ForEach-Object { (@($_ | Sort-Object)) -join '+' }) | Should -Be @('bob@contoso.com') -Because 'one entry per policy: the exclusions that were read'
        }
        It 'a FILTERED include group that fails after page 1 keeps its returned members possibly covered, with the accounts it never listed open' {
            Initialize-MamTypeWorld -Type iosManagedAppProtection -Assignments @(New-MamAssign -Kind groupAssignmentTarget -GroupId $script:mamG[1] -FilterType 'include')
            Set-MamGroup -Id $script:mamG[1] -Members 'alice@contoso.com', 'carol@contoso.com' -PageSize 1 -FailAtPage 2
            $e = (Invoke-Mam).Evidence
            @($e.PossiblyCoveredUpns) | Should -Be @('alice@contoso.com')
            $e.CoveredUpns.Count | Should -Be 0
            $e.UnresolvedAllExcept.Count | Should -Be 1
            (Get-IntuneAppProtectionState -Ctx @{ UPN = 'alice@contoso.com' } -Tenant @{ IntuneAppProtection = $e }).Scope | Should -BeExactly 'PossiblyCovered'
            (Get-IntuneAppProtectionState -Ctx @{ UPN = 'carol@contoso.com' } -Tenant @{ IntuneAppProtection = $e }).Scope | Should -BeExactly 'Unresolved'
        }
        It 'RULE 1 before RULE 4 (review finding, two policies): a filtered assignment of another policy does not release an account an unfinished read left open' {
            # P1: unfiltered include {alice}, its exclusion group fails on page 1. P2: a FILTERED include of the same group, read to its end.
            Initialize-MamWorld
            $global:LoaMamRoutes[$script:mamUnion] = @{ value = @((New-MamPolicy -Type iosManagedAppProtection -Id 'P-I-1'), (New-MamPolicy -Type androidManagedAppProtection -Id 'P-A-1')) }
            $global:LoaMamRoutes[$script:mamTypeUri.iosManagedAppProtection] = @{ value = @(New-MamPolicy -Type iosManagedAppProtection -Id 'P-I-1' -IsAssigned $true -Assignments @((New-MamAssign -Kind groupAssignmentTarget -GroupId $script:mamG[1]), (New-MamAssign -Kind exclusionGroupAssignmentTarget -GroupId $script:mamG[2]))) }
            $global:LoaMamRoutes[$script:mamTypeUri.androidManagedAppProtection] = @{ value = @(New-MamPolicy -Type androidManagedAppProtection -Id 'P-A-1' -IsAssigned $true -Assignments @(New-MamAssign -Kind groupAssignmentTarget -GroupId $script:mamG[1] -FilterType 'include')) }
            $global:LoaMamRoutes[$script:mamRegistrations] = @{ value = @() }
            Set-MamGroup -Id $script:mamG[1] -Members 'alice@contoso.com'
            Set-MamGroup -Id $script:mamG[2] -Members @() -FailAtPage 1
            $e = (Invoke-Mam).Evidence
            @($e.UnresolvedUpns) | Should -Be @('alice@contoso.com')
            @($e.PossiblyCoveredUpns) | Should -Be @('alice@contoso.com') -Because 'P2 reaches her through a filter'
            (Get-IntuneAppProtectionState -Ctx @{ UPN = 'alice@contoso.com' } -Tenant @{ IntuneAppProtection = $e }).Scope | Should -BeExactly 'Unresolved' -Because 'P1 may reach her for certain once its exclusions are read: the filter of P2 must not let the full figure through'
            (Get-IntuneAppProtectionState -Ctx @{ UPN = 'carol@contoso.com' } -Tenant @{ IntuneAppProtection = $e }).Scope | Should -BeExactly 'NotCovered' -Because 'carol is in neither include group, both read to their end: the unfinished exclusion read cannot concern her'
        }
        It 'RULE 1 before RULE 4 (review finding): an all-users policy with an unread exclusion group beside another policy''s filtered include leaves both accounts open' {
            Initialize-MamWorld
            $global:LoaMamRoutes[$script:mamUnion] = @{ value = @((New-MamPolicy -Type targetedManagedAppConfiguration -Id 'P-T-1'), (New-MamPolicy -Type iosManagedAppProtection -Id 'P-I-2')) }
            $global:LoaMamRoutes[$script:mamTypeUri.targetedManagedAppConfiguration] = @{ value = @(New-MamPolicy -Type targetedManagedAppConfiguration -Id 'P-T-1' -IsAssigned $true -Assignments @((New-MamAssign -Kind allLicensedUsersAssignmentTarget), (New-MamAssign -Kind exclusionGroupAssignmentTarget -GroupId $script:mamG[2]))) }
            $global:LoaMamRoutes[$script:mamTypeUri.iosManagedAppProtection] = @{ value = @(New-MamPolicy -Type iosManagedAppProtection -Id 'P-I-2' -IsAssigned $true -Assignments @(New-MamAssign -Kind groupAssignmentTarget -GroupId $script:mamG[3] -FilterType 'include')) }
            $global:LoaMamRoutes[$script:mamRegistrations] = @{ value = @() }
            Set-MamGroup -Id $script:mamG[2] -Members @() -FailAtPage 1
            Set-MamGroup -Id $script:mamG[3] -Members 'alice@contoso.com'
            $e = (Invoke-Mam).Evidence
            (Get-IntuneAppProtectionState -Ctx @{ UPN = 'alice@contoso.com' } -Tenant @{ IntuneAppProtection = $e }).Scope | Should -BeExactly 'Unresolved' -Because 'the all-users policy may reach her for certain'
            (Get-IntuneAppProtectionState -Ctx @{ UPN = 'bob@contoso.com' } -Tenant @{ IntuneAppProtection = $e }).Scope | Should -BeExactly 'Unresolved'
        }
        It 'RULE 1 before RULE 4 (review finding, one policy): a filtered group read to its end beside an UNFILTERED group of the same policy that failed leaves its member open; a FILTERED failed group does not (control)' -ForEach @(
            @{ SecondFilter = 'none'; Alice = 'Unresolved'; Why = 'the unread page of the unfiltered group could make her covered for certain' }
            @{ SecondFilter = 'include'; Alice = 'PossiblyCovered'; Why = 'both groups are filtered: whatever the unread page holds, she is possibly covered' }
        ) {
            Initialize-MamTypeWorld -Type iosManagedAppProtection -Assignments @((New-MamAssign -Kind groupAssignmentTarget -GroupId $script:mamG[1] -FilterType 'include'), (New-MamAssign -Kind groupAssignmentTarget -GroupId $script:mamG[2] -FilterType $SecondFilter))
            Set-MamGroup -Id $script:mamG[1] -Members 'alice@contoso.com'
            Set-MamGroup -Id $script:mamG[2] -Members @() -FailAtPage 1
            $e = (Invoke-Mam).Evidence
            (Get-IntuneAppProtectionState -Ctx @{ UPN = 'alice@contoso.com' } -Tenant @{ IntuneAppProtection = $e }).Scope | Should -BeExactly $Alice -Because $Why
            (Get-IntuneAppProtectionState -Ctx @{ UPN = 'carol@contoso.com' } -Tenant @{ IntuneAppProtection = $e }).Scope | Should -BeExactly 'Unresolved' -Because 'carol may be on the unread page'
        }
        It 'registrations that carry an applied policy stay positive evidence whatever else failed: the user is covered beside a failed group' {
            Initialize-MamTypeWorld -Type iosManagedAppProtection -Assignments @(New-MamAssign -Kind groupAssignmentTarget -GroupId $script:mamG[1])
            Set-MamGroup -Id $script:mamG[1] -Members 'alice@contoso.com' -FailAtPage 1
            $global:LoaMamRoutes[$script:mamRegistrations] = @{ value = @(@{ userId = $script:mamUser.judy; appliedPolicies = @(@{ id = 'applied-1' }) }) }
            $e = (Invoke-Mam -IdToUpn $script:mamIdToUpn).Evidence
            $e.ScopeComplete | Should -BeFalse
            $e.CoveredUpns.Contains('judy@contoso.com') | Should -BeTrue -Because 'a registration that carries an applied policy puts its user in use'
            $e.UnresolvedAllExcept.Count | Should -Be 1 -Because 'the failed include group still leaves the unlisted accounts open'
            (Get-IntuneAppProtectionState -Ctx @{ UPN = 'judy@contoso.com' } -Tenant @{ IntuneAppProtection = $e }).Scope | Should -BeExactly 'Covered' -Because 'positive evidence wins beside an open entry (rule 3)'
            (Get-IntuneAppProtectionState -Ctx @{ UPN = 'nobody@contoso.com' } -Tenant @{ IntuneAppProtection = $e }).Scope | Should -BeExactly 'Unresolved'
        }
        It 'a complete enumeration records nothing as open, and what it holds is the evidence of the lists it read' {
            Initialize-MamTypeWorld -Type iosManagedAppProtection -Assignments @((New-MamAssign -Kind groupAssignmentTarget -GroupId $script:mamG[1]), (New-MamAssign -Kind exclusionGroupAssignmentTarget -GroupId $script:mamG[2]))
            Set-MamGroup -Id $script:mamG[1] -Members 'alice@contoso.com', 'bob@contoso.com'
            Set-MamGroup -Id $script:mamG[2] -Members 'bob@contoso.com'
            $e = (Invoke-Mam).Evidence
            $e.ScopeComplete | Should -BeTrue
            $e.UnresolvedUpns.Count | Should -Be 0
            $e.UnresolvedAllExcept.Count | Should -Be 0
        }
        It 'stores no name, id or message in either new key: only the lower-case UPNs of the accounts it names' {
            Initialize-MamTypeWorld -Type targetedManagedAppConfiguration -Assignments @((New-MamAssign -Kind allLicensedUsersAssignmentTarget), (New-MamAssign -Kind exclusionGroupAssignmentTarget -GroupId $script:mamG[1]))
            Set-MamGroup -Id $script:mamG[1] -Members 'Zed@Contoso.com' -PageSize 1 -FailAtPage 2
            $e = (Invoke-Mam).Evidence
            $text = ConvertTo-MamText @($e.UnresolvedUpns, $e.UnresolvedAllExcept)
            $text | Should -Not -Match 'ZZCANARY' -Because 'no policy name, description, assignment or error text'
            $text | Should -Not -Match '[0-9a-f]{8}-[0-9a-f]{4}-' -Because 'no group or policy id'
            @($e.UnresolvedAllExcept[0]) | Should -Be @('zed@contoso.com') -Because 'lower-cased, as every set of this evidence'
        }
    }

    Context 'a complete enumeration with every kind of policy' {
        BeforeAll {
            Initialize-MamWorld
            $g = $script:mamG
            $global:LoaMamRoutes[$script:mamUnion] = @{ value = @(
                    (New-MamPolicy -Type iosManagedAppProtection -Id 'P-IOS-1'),
                    (New-MamPolicy -Type androidManagedAppProtection -Id 'P-AND-1'),
                    (New-MamPolicy -Type targetedManagedAppConfiguration -Id 'P-TGT-1'),
                    (New-MamPolicy -Type defaultManagedAppProtection -Id 'P-DEF-1'),
                    (New-MamPolicy -Type windowsInformationProtectionPolicy -Id 'P-WIP-1'),
                    (New-MamPolicy -Type mdmWindowsInformationProtectionPolicy -Id 'P-MDM-1')
                ) }
            $global:LoaMamRoutes[$script:mamWindows] = @{ value = @(New-MamPolicy -Type windowsManagedAppProtection -Id 'P-WIN-1' -IsAssigned $true -Assignments @(New-MamAssign -Kind groupAssignmentTarget -GroupId $g[7])) }
            $global:LoaMamRoutes[$script:mamTypeUri.iosManagedAppProtection] = @{ value = @(New-MamPolicy -Type iosManagedAppProtection -Id 'P-IOS-1' -IsAssigned $true -Assignments @((New-MamAssign -Kind groupAssignmentTarget -GroupId $g[1]), (New-MamAssign -Kind exclusionGroupAssignmentTarget -GroupId $g[2]))) }
            $global:LoaMamRoutes[$script:mamTypeUri.androidManagedAppProtection] = @{ value = @(New-MamPolicy -Type androidManagedAppProtection -Id 'P-AND-1' -IsAssigned $true -Assignments @(New-MamAssign -Kind groupAssignmentTarget -GroupId $g[3] -FilterType 'include')) }
            $global:LoaMamRoutes[$script:mamTypeUri.targetedManagedAppConfiguration] = @{ value = @(New-MamPolicy -Type targetedManagedAppConfiguration -Id 'P-TGT-1' -IsAssigned $true -Assignments @((New-MamAssign -Kind allLicensedUsersAssignmentTarget), (New-MamAssign -Kind exclusionGroupAssignmentTarget -GroupId $g[4]))) }
            $global:LoaMamRoutes[$script:mamTypeUri.windowsInformationProtectionPolicy] = @{ value = @(New-MamPolicy -Type windowsInformationProtectionPolicy -Id 'P-WIP-1' -IsAssigned $false -Assignments @()) }
            $global:LoaMamRoutes[$script:mamTypeUri.mdmWindowsInformationProtectionPolicy] = @{ value = @(New-MamPolicy -Type mdmWindowsInformationProtectionPolicy -Id 'P-MDM-1' -IsAssigned $true -Assignments @((New-MamAssign -Kind groupAssignmentTarget -GroupId $g[5]), (New-MamAssign -Kind exclusionGroupAssignmentTarget -GroupId $g[6]))) }
            $global:LoaMamRoutes[$script:mamTypeUri.defaultManagedAppProtection] = @{ value = @(New-MamPolicy -Type defaultManagedAppProtection -Id 'P-DEF-1') }
            $applied = @{ '@odata.type' = '#microsoft.graph.iosManagedAppProtection'; id = 'P-IOS-1'; displayName = 'ZZCANARY-applied-name' }
            $global:LoaMamRoutes[$script:mamRegistrations] = @{ value = @(
                    @{ id = 'ZZCANARY-reg-1'; userId = $script:mamUser.judy; applicationId = 'ZZCANARY-app-1'; appIdentifier = 'ZZCANARY-bundle'; deviceName = 'ZZCANARY-device'; appliedPolicies = @($applied) },
                    @{ id = 'ZZCANARY-reg-2'; userId = $script:mamUser.nobody; appliedPolicies = @($applied) },
                    @{ id = 'ZZCANARY-reg-3'; userId = $script:mamUser.kevin; appliedPolicies = @() },
                    @{ id = 'ZZCANARY-reg-4'; userId = $script:mamUser.laura }
                ) }
            Set-MamGroup -Id $g[1] -Members 'Alice@Contoso.com', 'bob@contoso.com', 'carol@contoso.com'
            Set-MamGroup -Id $g[2] -Members 'bob@contoso.com'
            Set-MamGroup -Id $g[3] -Members 'DAVE@contoso.com', 'erin@contoso.com'
            Set-MamGroup -Id $g[4] -Members 'frank@contoso.com', 'grace@contoso.com'
            Set-MamGroup -Id $g[5] -Members 'ken@contoso.com', 'Heidi@Contoso.com'
            Set-MamGroup -Id $g[6] -Members 'heidi@contoso.com'
            Set-MamGroup -Id $g[7] -Members 'ivan@contoso.com'
            $script:rich = Invoke-Mam -IdToUpn $script:mamIdToUpn
            $script:richCalls = @($global:LoaMamCalls)
            $script:richGroupCalls = @($global:LoaMamGroupCalls)
        }
        It 'is complete, its scope read, the registrations read, and the shared predicate says so' {
            $e = $script:rich.Evidence
            Assert-MamShape $e
            $e.Loaded | Should -BeTrue
            $e.Complete | Should -BeTrue
            $e.FailureReason | Should -BeExactly ''
            $e.UnreadSources.Count | Should -Be 0
            $e.UnsupportedTypes.Count | Should -Be 0
            $e.ScopeComplete | Should -BeTrue
            $e.RegistrationsRead | Should -BeTrue
            (Test-EvidenceEnumerationComplete -Evidence $e) | Should -BeTrue
            $script:rich.Warnings.Count | Should -Be 0
            $script:rich.Console | Should -Be @('  7 Intune app management policies found (complete).')
        }
        It 'counts seven distinct policies by short type name' {
            $e = $script:rich.Evidence
            $e.PolicyCount | Should -Be 7
            @($e.TypeCounts.Keys | Sort-Object) | Should -Be @('androidManagedAppProtection', 'defaultManagedAppProtection', 'iosManagedAppProtection', 'mdmWindowsInformationProtectionPolicy', 'targetedManagedAppConfiguration', 'windowsInformationProtectionPolicy', 'windowsManagedAppProtection')
            foreach ($name in $e.TypeCounts.Keys) { $e.TypeCounts[$name] | Should -Be 1 }
        }
        It 'reads in the contracted order: the two policy lists, the per-type lists in a fixed order (the Windows information protection list only because the union returned it), then the registrations' {
            $script:richCalls | Should -Be @(
                $script:mamUnion, $script:mamWindows,
                $script:mamTypeUri.iosManagedAppProtection, $script:mamTypeUri.androidManagedAppProtection, $script:mamTypeUri.targetedManagedAppConfiguration,
                $script:mamTypeUri.windowsInformationProtectionPolicy, $script:mamTypeUri.mdmWindowsInformationProtectionPolicy, $script:mamTypeUri.defaultManagedAppProtection,
                $script:mamRegistrations
            )
        }
        It 'covers a member of an include group with no filter, less the same policy''s exclusion, plus the user of a registration with an applied policy' {
            @($script:rich.Evidence.CoveredUpns | Sort-Object) | Should -BeExactly @('alice@contoso.com', 'carol@contoso.com', 'ivan@contoso.com', 'judy@contoso.com', 'ken@contoso.com') -Because 'bob is excluded; heidi is excluded from the MDM policy that includes her; ivan comes from the Windows list with filter type none and no filter id; judy has a registration with an applied policy'
        }
        It 'a registration of an unmapped user adds nothing, and so do one with no applied policy and one that does not say' {
            $script:rich.Evidence.CoveredUpns.Contains('kevin@contoso.com') | Should -BeFalse
            $script:rich.Evidence.CoveredUpns.Contains('laura@contoso.com') | Should -BeFalse
            $script:rich.Evidence.CoveredUpns.Count | Should -Be 5
        }
        It 'lists the members of a filtered include as possibly covered' {
            @($script:rich.Evidence.PossiblyCoveredUpns | Sort-Object) | Should -BeExactly @('dave@contoso.com', 'erin@contoso.com')
        }
        It 'keeps one exclusion set per policy that reaches every user: the all-users target and the default policy' {
            $entries = $script:rich.Evidence.AllUsersPolicyExclusions
            $entries.Count | Should -Be 2
            @($entries[0] | Sort-Object) | Should -Be @('frank@contoso.com', 'grace@contoso.com') -Because 'P-TGT-1, an all-users target with an exclusion group'
            $entries[1].Count | Should -Be 0 -Because 'P-DEF-1, the default policy'
            foreach ($entry in $entries) { ($entry -is [System.Collections.Generic.HashSet[string]]) | Should -BeTrue }
        }
        It 'an unassigned policy reaches nobody and costs no lookup; every group of a reaching policy is looked up once' {
            $script:richGroupCalls.Count | Should -Be 7
            foreach ($n in 1..7) { ($script:richGroupCalls -ccontains (Get-MamGroupUri -Id $script:mamG[$n])) | Should -BeTrue -Because "group $n is looked up" }
        }
        It 'stores no policy name, description, policy id, group id, user id, app name or device name anywhere it returns or prints' {
            $haystack = (ConvertTo-MamText $script:rich.Evidence) + ';' + ($script:rich.Console -join ';') + ';' + ($script:rich.Warnings -join ';')
            $haystack | Should -Not -Match 'ZZCANARY' -Because 'display names, descriptions, app and device names carry the canary'
            foreach ($id in 'P-IOS-1', 'P-AND-1', 'P-TGT-1', 'P-DEF-1', 'P-WIP-1', 'P-MDM-1', 'P-WIN-1') { $haystack.Contains($id) | Should -BeFalse -Because "the policy id $id is used inside the collector only" }
            foreach ($n in 1..7) { $haystack.Contains($script:mamG[$n]) | Should -BeFalse -Because 'a group id is used inside the collector only' }
            foreach ($id in $script:mamUser.Values) { $haystack.Contains($id) | Should -BeFalse -Because 'a user id is mapped to a UPN and then dropped' }
            $haystack | Should -Match 'judy@contoso\.com' -Because 'non-vacuity: the haystack does hold what the evidence is allowed to hold'
        }
    }

    Context 'an unexpected failure inside the collector' {
        It 'a group read that throws gives Loaded true, Complete false, FailureReason Error, every key, one warning, and no message anywhere' {
            Initialize-MamTypeWorld -Type iosManagedAppProtection -Assignments @(New-MamAssign -Kind groupAssignmentTarget -GroupId $script:mamG[1])
            # Only the group reads throw: the filter lets every other read fall through to the real list reader.
            Mock Read-GraphListComplete -ModuleName EntraCollection -ParameterFilter { $Uri -like 'v1.0/groups/*' } { throw 'ZZCANARY-boom alice@contoso.com 99999999-9999-9999-9999-999999999999' }
            $ran = Invoke-Mam
            $e = $ran.Evidence
            Assert-MamShape $e
            $e.Loaded | Should -BeTrue -Because 'a collector that ran and failed is unknown, never "not run"'
            $e.Complete | Should -BeFalse -Because 'the throw came from a group read, which goes through the list reader'
            $e.FailureReason | Should -BeExactly 'Error'
            $e.ScopeComplete | Should -BeFalse
            $ran.Warnings.Count | Should -Be 1
            $ran.Console | Should -Be @('  Intune app protection policies not fully read: Error.')
            $everything = (ConvertTo-MamText $e) + ';' + ($ran.Console -join ';') + ';' + ($ran.Warnings -join ';') + ';' + (($global:LoaMamLog | ForEach-Object { $_.Message }) -join ';')
            $everything | Should -Not -Match 'ZZCANARY|alice|contoso|99999999' -Because 'the exception message is never printed or stored, the log included'
            @($global:LoaMamLog | Where-Object { $_.Level -eq 'ERROR' }).Count | Should -Be 1
            @($global:LoaMamLog | Where-Object { $_.HasErrorRecord }).Count | Should -Be 0 -Because 'the log line is handed no error record'
            (Test-EvidenceEnumerationComplete -Evidence $e) | Should -BeFalse
        }
        It 'a reader that throws before anything was read gives the same answer' {
            Initialize-MamWorld
            Mock Read-GraphListComplete -ModuleName EntraCollection { throw 'ZZCANARY-reader-boom alice@contoso.com' }
            $ran = Invoke-Mam
            $e = $ran.Evidence
            Assert-MamShape $e
            $e.Loaded | Should -BeTrue
            $e.Complete | Should -BeFalse
            $e.FailureReason | Should -BeExactly 'Error'
            @($e.UnreadSources) | Should -Be @('managedAppPolicies', 'windowsManagedAppProtections', 'iosManagedAppProtections', 'androidManagedAppProtections', 'targetedManagedAppConfigurations', 'mdmWindowsInformationProtectionPolicies', 'defaultManagedAppProtections') -Because 'no list is known to have been read'
            $e.PolicyCount | Should -Be 0
            $ran.Warnings.Count | Should -Be 1
            ((ConvertTo-MamText $e) + ($ran.Console -join ';') + ($ran.Warnings -join ';')) | Should -Not -Match 'ZZCANARY|alice|contoso'
        }
        It 'an error after a failed read keeps that read''s reason, the first failure' {
            Initialize-MamWorld
            $global:LoaMamRoutes[$script:mamUnion] = New-MamError -Status 403
            $global:LoaMamRoutes[$script:mamWindows] = @{ value = @(New-MamPolicy -Type windowsManagedAppProtection -Id 'P-WIN-1' -IsAssigned $true -Assignments @(New-MamAssign -Kind groupAssignmentTarget -GroupId $script:mamG[1])) }
            $global:LoaMamRoutes[$script:mamRegistrations] = @{ value = @() }
            Mock Read-GraphListComplete -ModuleName EntraCollection -ParameterFilter { $Uri -like 'v1.0/groups/*' } { throw 'ZZCANARY-boom' }
            $e = (Invoke-Mam).Evidence
            $e.Complete | Should -BeFalse
            $e.FailureReason | Should -BeExactly 'MissingScope'
            @($e.UnreadSources) | Should -Be @('managedAppPolicies')
        }
    }

    Context 'what the module exports' {
        It 'exports the collector' {
            (Get-Module EntraCollection).ExportedFunctions.ContainsKey('Get-IntuneAppProtectionEvidence') | Should -BeTrue
        }
        It 'reads every list, the groups'' members included, through the list reader: never the SDK directly, never the shared member cache, never the SDK request context' {
            $module = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot '..\modules\EntraCollection.psm1'), [ref]$null, [ref]$null)
            $allNames = @($module.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] }, $true) | ForEach-Object { $_.GetCommandName() } | Where-Object { $_ })
            $allNames | Should -Not -Contain 'Set-MgRequestContext'
            # The functions of the evidence collector (the PIM code in this module reads groups through the cache, on purpose).
            $byName = @{}
            foreach ($function in @($module.FindAll({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -match '^[A-Za-z]+-IntuneApp' }, $false))) {
                $byName[$function.Name] = @($function.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] }, $true) | ForEach-Object { $_.GetCommandName() } | Where-Object { $_ })
            }
            $byName.ContainsKey('Get-IntuneAppProtectionEvidence') | Should -BeTrue
            $byName.ContainsKey('Get-IntuneAppGroupMember') | Should -BeTrue
            $byName['Get-IntuneAppProtectionEvidence'] | Should -Contain 'Read-GraphListComplete'
            $byName['Get-IntuneAppGroupMember'] | Should -Contain 'Read-GraphListComplete' -Because 'a group is read like every other list'
            foreach ($name in $byName.Keys) {
                foreach ($forbidden in 'Invoke-MgGraphRequest', 'Invoke-GraphWithRetry', 'Resolve-GroupMembersWithCache') {
                    $byName[$name] | Should -Not -Contain $forbidden -Because "$name reads through Read-GraphListComplete only: $forbidden is the SDK, or a cache whose loop takes a null or empty page for the end of a good read"
                }
            }
        }
    }
}

Describe 'Get-EntraData -- returns the Intune app protection evidence beside everything it returned before' {
    BeforeAll {
        # Get-EntraData's other blocks read through Invoke-GraphWithRetry in this module; the evidence collector's list reads go through
        # Read-GraphListComplete in Helpers. Both are answered offline here, and the mocks' fixtures are GLOBAL variables (module scope).
        $script:mamEntraKeysBefore = @('CaPolicyListComplete','CaPoliciesSkipped','GroupReadEvidence','RoleGroups','RoleReadFailures','PimGroups','MembershipGaps', 'AdminRoles', 'AdminRolesComplete', 'AdminRolesLoaded', 'CaDataLoaded', 'CaPoliciesIncludeAll', 'CaPoliciesScoped', 'IncompleteRoleNames', 'IncompleteRoleTemplates', 'ManagedDeviceCount', 'ManagedDevices', 'ManagedDevicesLoaded', 'PimActiveRoles', 'PimDataLoaded', 'PimEligibleRoles', 'RiskPoliciesIncludeAll', 'RiskPoliciesScoped', 'RoleDefName', 'RoleTemplateMembers')
    }
    BeforeEach {
        $global:LoaMamEntraArgs = $null
        Mock Invoke-GraphWithRetry -ModuleName EntraCollection { @{ value = @() } }
        Mock Invoke-GraphWithRetry -ModuleName Helpers { @{ value = @() } }
        Mock Get-MgDirectoryRole -ModuleName EntraCollection { @() }
    }
    AfterAll { Remove-Variable -Name 'LoaMamEntraArgs' -Scope Global -ErrorAction SilentlyContinue }

    It 'returns the collector''s answer under IntuneAppProtection and hands the collector the user map and the skipped-warnings list as they are' {
        Mock Get-IntuneAppProtectionEvidence -ModuleName EntraCollection {
            $global:LoaMamEntraArgs = @{ IdToUpn = $IdToUpn; SkippedWarnings = $SkippedWarnings }
            @{ Family = 'IntuneAppProtection'; Marker = 'ZZ-from-the-mock' }
        }
        $idToUpn = @{ '11111111-1111-1111-1111-000000000001' = 'judy@contoso.com' }
        $warnings = [System.Collections.Generic.List[string]]::new()
        $result = Get-EntraData -SkuInventoryData @{ IdToUpn = $idToUpn } -SkippedWarnings $warnings
        $result.ContainsKey('IntuneAppProtection') | Should -BeTrue
        $result.IntuneAppProtection.Marker | Should -BeExactly 'ZZ-from-the-mock'
        [object]::ReferenceEquals($global:LoaMamEntraArgs.IdToUpn, $idToUpn) | Should -BeTrue -Because 'the collector gets SkuInventoryData.IdToUpn itself'
        [object]::ReferenceEquals($global:LoaMamEntraArgs.SkippedWarnings, $warnings) | Should -BeTrue -Because 'and the run''s own skipped-data list, so a warning it adds reaches the end-of-run summary'
    }
    It 'with the real collector over empty lists returns a complete, empty evidence and the exact set of evidence fields' {
        $result = Get-EntraData -SkuInventoryData @{ IdToUpn = @{} }
        @($result.Keys | Sort-Object) | Should -Be @(@($script:mamEntraKeysBefore) + 'IntuneAppProtection' + 'EntraGovernance' | Sort-Object)
        $evidence = $result.IntuneAppProtection
        ($evidence -is [System.Collections.IDictionary]) | Should -BeTrue
        $evidence.Family | Should -BeExactly 'IntuneAppProtection'
        $evidence.Loaded | Should -BeTrue
        $evidence.Complete | Should -BeTrue
        $evidence.PolicyCount | Should -Be 0
        (Test-EvidenceEnumerationComplete -Evidence $evidence) | Should -BeTrue
        $result.ManagedDevicesLoaded | Should -BeTrue -Because 'the managed device block is unchanged'
    }
    It 'prints the [8d/12] header after the managed device block, then the evidence line' {
        $lines = @(Get-EntraData -SkuInventoryData @{ IdToUpn = @{} } 6>&1 | Where-Object { $_ -isnot [hashtable] } | ForEach-Object { ([string]$_).Trim() })
        $device = [array]::IndexOf($lines, '[8c/12] Fetching Intune managed device inventory ...')
        $header = [array]::IndexOf($lines, '[8d/12] Fetching Intune app protection policies ...')
        $device | Should -BeGreaterOrEqual 0
        $header | Should -BeGreaterThan ($device + 1) -Because 'the managed device block prints its result line first'
        $lines[$header + 1] | Should -BeExactly '0 Intune app management policies found (complete).'
    }
    It 'hands the governance collector the token''s permissions from Get-MgContext, and none when the context cannot be read (Lane C)' {
        Mock Get-EntraGovernanceEvidence -ModuleName EntraCollection { $global:LoaMamEntraArgs = @{ Scopes = $GrantedScopes; Bound = ($null -ne $GrantedScopes) }; @{ Family = 'EntraGovernance' } }
        Mock Get-MgContext -ModuleName EntraCollection { [pscustomobject]@{ AuthType = 'AppOnly'; Scopes = @('AccessReview.Read.All', 'Group.Read.All') } }
        $null = Get-EntraData -SkuInventoryData @{ IdToUpn = @{} }
        $global:LoaMamEntraArgs.Bound | Should -BeTrue
        @($global:LoaMamEntraArgs.Scopes) | Should -Be @('AccessReview.Read.All', 'Group.Read.All')
        Mock Get-MgContext -ModuleName EntraCollection { throw 'ZZCANARY-context alice@contoso.com' }
        $null = Get-EntraData -SkuInventoryData @{ IdToUpn = @{} }
        $global:LoaMamEntraArgs.Bound | Should -BeTrue
        @($global:LoaMamEntraArgs.Scopes).Count | Should -Be 0 -Because 'an unreadable token is no permission, never every permission'
    }
    It 'a collector that fails inside gives Loaded true, Complete false, FailureReason Error, with every other key and flag intact and the message nowhere' {
        Mock Get-MgContext -ModuleName EntraCollection { [pscustomobject]@{ AuthType='AppOnly'; Scopes=@() } }
        Mock Read-GraphListComplete -ModuleName EntraCollection -ParameterFilter { $Uri -like '*deviceAppManagement*' } { throw 'ZZCANARY-reader-boom alice@contoso.com' }
        $warnings = [System.Collections.Generic.List[string]]::new()
        $all = @(Get-EntraData -SkuInventoryData @{ IdToUpn = @{} } -SkippedWarnings $warnings *>&1)
        $result = @($all | Where-Object { $_ -is [hashtable] })[0]
        $evidence = $result.IntuneAppProtection
        $evidence.Loaded | Should -BeTrue
        $evidence.Complete | Should -BeFalse
        $evidence.FailureReason | Should -BeExactly 'Error'
        $result.PimDataLoaded | Should -BeTrue
        $result.AdminRolesLoaded | Should -BeTrue
        $result.CaDataLoaded | Should -BeTrue
        $result.ManagedDevicesLoaded | Should -BeTrue
        @($result.Keys | Sort-Object) | Should -Be @(@($script:mamEntraKeysBefore) + 'IntuneAppProtection' + 'EntraGovernance' | Sort-Object)
        # Governance reports missing consent independently of the Intune reader failure.
        $result.EntraGovernance.FailureReason | Should -BeExactly 'MissingScope'
        $result.EntraGovernance.Loaded | Should -BeTrue
        $result.EntraGovernance.Complete | Should -BeFalse
        $warnings.Count | Should -Be 2
        (@($all | Where-Object { $_ -isnot [hashtable] } | ForEach-Object { [string]$_ }) -join ';') + ($warnings -join ';') | Should -Not -Match 'ZZCANARY|alice|contoso'
    }
}

Describe 'tools/Invoke-MamPolicyProbe.ps1' {
    BeforeAll {
        # The owner runs this probe once against a real tenant before the collector's first live run. Here it runs in this process with its five
        # injected seams (-Connect -Context -Request -Versions -Disconnect), so nothing leaves the machine.
        $script:mamProbePath = Join-Path $PSScriptRoot '..\tools\Invoke-MamPolicyProbe.ps1'
        $script:mamProbeErrors = $null; $script:mamProbeTokens = $null
        $script:mamProbeAst = [System.Management.Automation.Language.Parser]::ParseFile($script:mamProbePath, [ref]$script:mamProbeTokens, [ref]$script:mamProbeErrors)
        $script:mamProbeBytes = [System.IO.File]::ReadAllBytes($script:mamProbePath)
        $script:mamProbeText = [System.IO.File]::ReadAllText($script:mamProbePath)

        # The seams run while the probe script is on the call stack, under its strict mode, and `$script:` in them would mean the PROBE's script
        # scope (measured by the audit-log probe's tests): their fixtures are GLOBAL variables with a unique prefix, removed in AfterAll.
        $script:mamProbeSeams = @{
            Connect    = {
                param($Params)
                $global:LoaMamProbeSteps.Add('connect'); $global:LoaMamProbeConnectParams = $Params
                # What Connect-LOA prints, warns and errors: names the tenant and the app; the probe must show none of it.
                Write-Host 'ZZCANARY connect noise alice@contoso.com'; Write-Warning 'ZZCANARY connect warning'; Write-Error 'ZZCANARY connect error' -ErrorAction Continue
                if ($global:LoaMamProbeThrowAt -eq 'connect') { throw 'ZZCANARY-connect-message alice@contoso.com 99999999-9999-9999-9999-999999999999' }
                @{ ExoConnected = $false }
            }
            Versions   = {
                $global:LoaMamProbeSteps.Add('versions')
                if ($global:LoaMamProbeThrowAt -eq 'versions') { throw 'ZZCANARY-versions-message alice@contoso.com' }
                @{ PowerShell = '7.5.4'; GraphAuthentication = '2.36.1' }
            }
            Context    = {
                $global:LoaMamProbeSteps.Add('context')
                if ($global:LoaMamProbeThrowAt -eq 'context') { throw 'ZZCANARY-context-message alice@contoso.com' }
                @{ AuthType = 'AppOnly'; Scopes = $global:LoaMamProbeScopes }
            }
            Request    = {
                param($Uri)
                $global:LoaMamProbeCalls.Add([string]$Uri)
                foreach ($route in $global:LoaMamProbeRoutes) {
                    if ([string]$Uri -match $route.Pattern) {
                        $response = $route.Response
                        if ($response -is [System.Management.Automation.ErrorRecord]) { throw $response }
                        if ($response -is [scriptblock]) { return (& $response $Uri) }
                        return $response
                    }
                }
                return @{ value = @() }
            }
            Disconnect = {
                $global:LoaMamProbeSteps.Add('disconnect')
                if ($global:LoaMamProbeDisconnectThrows) { throw 'ZZCANARY-disconnect-message alice@contoso.com' }
            }
        }
        function script:New-MamProbeError {
            # What a failed Graph read throws: an exception with a Response status (none when -Status is 0); the body, when given, is the SDK's ErrorDetails.
            param([int]$Status = 0, [string]$Body = '', [string]$Message = 'ZZCANARY message alice@contoso.com 11111111-2222-3333-4444-555555555555')
            $exception = [System.Exception]::new($Message)
            if ($Status -gt 0) { Add-Member -InputObject $exception -NotePropertyName Response -NotePropertyValue ([pscustomobject]@{ StatusCode = $Status }) }
            $record = [System.Management.Automation.ErrorRecord]::new($exception, 'MamProbeTest', [System.Management.Automation.ErrorCategory]::NotSpecified, $null)
            if ($Body) { $record.ErrorDetails = [System.Management.Automation.ErrorDetails]::new($Body) }
            $record
        }
        function script:Add-MamProbeRoute {
            # Routes are tried in order, first match wins; a read no route matches answers with an empty value.
            param([string]$Pattern, $Response)
            $global:LoaMamProbeRoutes.Add(@{ Pattern = $Pattern; Response = $Response })
        }
        function script:Reset-MamProbe {
            $global:LoaMamProbeSteps = [System.Collections.Generic.List[string]]::new()
            $global:LoaMamProbeCalls = [System.Collections.Generic.List[string]]::new()
            $global:LoaMamProbeRoutes = [System.Collections.Generic.List[object]]::new()
            $global:LoaMamProbeScopes = @('DeviceManagementApps.Read.All', 'User.Read.All')
            $global:LoaMamProbeThrowAt = ''
            $global:LoaMamProbeDisconnectThrows = $false
            $global:LoaMamProbeConnectParams = $null
        }
        function script:Invoke-MamProbeTool {
            # Runs the tool in this process with the five seams; every stream is merged into the output (the tool must write Write-Host lines only).
            param([hashtable]$Arguments = @{})
            $global:LASTEXITCODE = $null
            $seams = $script:mamProbeSeams
            $streams = @(& $script:mamProbePath @Arguments @seams *>&1)
            @{ Streams = $streams; Lines = @($streams | ForEach-Object { [string]$_ }); ExitCode = $global:LASTEXITCODE }
        }
        function script:Find-MamProbeLine {
            # The one line that starts with 'MAM probe: ' and the given text.
            param($Lines, [string]$Start)
            $found = @($Lines | Where-Object { $_.StartsWith('MAM probe: ' + $Start) })
            if ($found.Count -ne 1) { throw "expected one line starting 'MAM probe: $Start', found $($found.Count)" }
            $found[0]
        }
        function script:Add-MamProbePresentRoutes {
            # A tenant that has the scope: two pages in the v1.0 union list, a different shape in the beta one, an expand the Graph refuses (400)
            # on the Android collection and on the registrations, a page without a value key and a null page.
            $badExpand = '{"error":{"code":"BadRequest","message":"ZZCANARY expand not supported","innerError":{"request-id":"ZZCANARY"}}}'
            $policy = { param($type, $id) @{ '@odata.type' = $type; id = $id; displayName = 'ZZCANARY Policy alice@contoso.com'; isAssigned = $true } }
            Add-MamProbeRoute '^v1\.0/deviceAppManagement/managedAppPolicies$' @{ value = @((& $policy '#microsoft.graph.iosManagedAppProtection' 'ZZCANARY-p1')); '@odata.nextLink' = 'https://graph.microsoft.com/v1.0/deviceAppManagement/managedAppPolicies?$skiptoken=ZZCANARY' }
            Add-MamProbeRoute 'managedAppPolicies\?\$skiptoken' @{ value = @((& $policy '#microsoft.graph.androidManagedAppProtection' 'ZZCANARY-p2')) }
            Add-MamProbeRoute '^beta/deviceAppManagement/managedAppPolicies$' @{ value = @((& $policy '#microsoft.graph.iosManagedAppProtection' 'a'), (& $policy '#microsoft.graph.windowsManagedAppProtection' 'b'), (& $policy 'alice@contoso.com' 'c')) }
            $ios = & $policy '#microsoft.graph.iosManagedAppProtection' 'ZZCANARY-p1'
            $ios.assignments = @(
                @{ target = @{ '@odata.type' = '#microsoft.graph.groupAssignmentTarget'; groupId = 'ZZCANARY-g1'; deviceAndAppManagementAssignmentFilterType = 'none' } },
                @{ target = @{ '@odata.type' = '#microsoft.graph.exclusionGroupAssignmentTarget'; groupId = 'ZZCANARY-g2'; deviceAndAppManagementAssignmentFilterType = 'include' } }
            )
            Add-MamProbeRoute 'iosManagedAppProtections\?\$expand' @{ value = @($ios) }
            Add-MamProbeRoute 'androidManagedAppProtections\?\$expand' (New-MamProbeError -Status 400 -Body $badExpand)
            Add-MamProbeRoute 'androidManagedAppProtections$' @{ value = @((& $policy '#microsoft.graph.androidManagedAppProtection' 'ZZCANARY-p2')) }
            Add-MamProbeRoute 'androidManagedAppProtections/ZZCANARY-p2/assignments' @{ value = @(@{ target = @{ '@odata.type' = '#microsoft.graph.allLicensedUsersAssignmentTarget' } }) }
            Add-MamProbeRoute 'windowsManagedAppProtections' @{ value = @() }
            Add-MamProbeRoute 'defaultManagedAppProtections' @{ '@odata.context' = 'x' }
            Add-MamProbeRoute 'mdmWindowsInformationProtectionPolicies' $null
            Add-MamProbeRoute 'managedAppRegistrations\?\$expand' (New-MamProbeError -Status 400 -Body $badExpand)
            Add-MamProbeRoute 'managedAppRegistrations$' @{ value = @(
                    @{ '@odata.type' = '#microsoft.graph.iosManagedAppRegistration'; id = 'ZZCANARY-r1'; userId = 'ZZCANARY-u1' },
                    @{ '@odata.type' = '#microsoft.graph.androidManagedAppRegistration'; id = 'ZZCANARY-r2'; userId = '' }
                ) }
            Add-MamProbeRoute 'ZZCANARY-r1/appliedPolicies' @{ value = @((& $policy '#microsoft.graph.iosManagedAppProtection' 'x')) }
            Add-MamProbeRoute 'ZZCANARY-r2/appliedPolicies' @{ value = @() }
        }
        $script:mamForbiddenBody = 'Forbidden ZZCANARY prefix {"error":{"code":"Forbidden","message":"{\"ErrorCode\":\"Forbidden\",\"Message\":\"Application is not authorized to perform this operation. Application must have one of the following scopes: DeviceManagementApps.Read.All, DeviceManagementApps.ReadWrite.All - Operation ID ZZCANARY-op https://fef.example/x\"}","innerError":{"date":"2026-11-03T10:00:00","request-id":"ZZCANARY-req","client-request-id":"ZZCANARY-creq"}}}'
        $script:mamLeakPattern = 'ZZCANARY|contoso|alice|[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}|fef\.example|skiptoken|https?://'
    }
    BeforeEach { Reset-MamProbe }
    AfterAll {
        foreach ($name in 'LoaMamProbeSteps', 'LoaMamProbeCalls', 'LoaMamProbeRoutes', 'LoaMamProbeScopes', 'LoaMamProbeThrowAt', 'LoaMamProbeDisconnectThrows', 'LoaMamProbeConnectParams') {
            Remove-Variable -Name $name -Scope Global -ErrorAction SilentlyContinue
        }
        # The probe imports Helpers and Connection with -Force from inside its own scope, which replaces this file's imports: bring them back.
        Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
        Import-Module "$PSScriptRoot\..\modules\EntraCollection.psm1" -Force
    }

    It 'parses with ZERO parse errors, is ASCII text with CRLF line endings, and requires PowerShell 7' {
        $script:mamProbeTokens.Count | Should -BeGreaterThan 1000 -Because 'non-vacuity: the parser really read the file'
        @($script:mamProbeErrors).Count | Should -Be 0 -Because (($script:mamProbeErrors | ForEach-Object { "$($_.Extent.StartLineNumber): $($_.Message)" }) -join ' | ')
        $script:mamProbeText | Should -Match '^#Requires -Version 7\.0'
        @($script:mamProbeBytes | Where-Object { $_ -gt 127 }).Count | Should -Be 0 -Because 'string literals stay ASCII (Windows PowerShell 5.1 reads a BOM-less file as ANSI)'
        @($script:mamProbeBytes | Where-Object { $_ -eq 13 }).Count | Should -Be @($script:mamProbeBytes | Where-Object { $_ -eq 10 }).Count
    }

    Context 'a tenant that has the scope' {
        BeforeAll {
            Reset-MamProbe
            Add-MamProbePresentRoutes
            $script:present = Invoke-MamProbeTool
            $script:presentCalls = @($global:LoaMamProbeCalls)
            $script:presentSteps = @($global:LoaMamProbeSteps)
            $script:presentParams = $global:LoaMamProbeConnectParams
        }
        It 'runs to the end, exits with no code and ends the session once, last' {
            $script:present.ExitCode | Should -BeNullOrEmpty
            $script:present.Lines[0] | Should -BeExactly 'MAM probe: connecting to Microsoft Graph (the connection''s own output is not shown).'
            $script:present.Lines[-1] | Should -BeExactly 'MAM probe: finished.'
            $script:presentSteps | Should -Be @('connect', 'versions', 'context', 'disconnect')
        }
        It 'prints only Write-Host lines, each starting MAM probe:, and nothing the connect step wrote, warned or errored' {
            $script:present.Streams.Count | Should -BeGreaterThan 20
            foreach ($record in $script:present.Streams) { $record | Should -BeOfType ([System.Management.Automation.InformationRecord]) -Because 'no pipeline object, warning, error or verbose record' }
            foreach ($line in $script:present.Lines) { $line | Should -BeLike 'MAM probe: *' }
        }
        It 'prints the versions, the authentication type and which of the three roles the token carries, and no other role' {
            Find-MamProbeLine $script:present.Lines 'PowerShell' | Should -BeExactly 'MAM probe: PowerShell 7.5.4; Microsoft.Graph.Authentication 2.36.1.'
            Find-MamProbeLine $script:present.Lines 'connected' | Should -BeExactly 'MAM probe: connected; authentication type ''AppOnly''; the token carries 2 role(s); DeviceManagementApps.Read.All yes; DeviceManagementApps.ReadWrite.All no; DeviceManagementManagedDevices.Read.All no.'
        }
        It 'reads a union list to its last page: two pages, two items, counted by Microsoft''s own type label' {
            Find-MamProbeLine $script:present.Lines 'v1.0 managedAppPolicies' | Should -BeExactly 'MAM probe: v1.0 managedAppPolicies: read complete: 2 page(s), 2 item(s), 0 page(s) without a value key, 0 page(s) with an empty value; by type: ''#microsoft.graph.androidManagedAppProtection'' 1, ''#microsoft.graph.iosManagedAppProtection'' 1.'
            $script:presentCalls[0] | Should -BeExactly 'v1.0/deviceAppManagement/managedAppPolicies'
            $script:presentCalls[1] | Should -BeLike 'https://graph.microsoft.com/v1.0/deviceAppManagement/managedAppPolicies?$skiptoken=*' -Because 'the second page is the first page''s next link, as given'
        }
        It 'masks a type label that holds an @ as (not a label), never printing it' {
            Find-MamProbeLine $script:present.Lines 'beta managedAppPolicies' | Should -Match '\(not a label\) 1\.$'
        }
        It 'counts assignments expanded on the list: targets by type, distinct target groups and assignments with a filter' {
            Find-MamProbeLine $script:present.Lines 'beta iosManagedAppProtections:' | Should -BeExactly 'MAM probe: beta iosManagedAppProtections: read complete: 1 page(s), 1 item(s), 0 page(s) without a value key, 0 page(s) with an empty value; by type: ''#microsoft.graph.iosManagedAppProtection'' 1; isAssigned true 1, false 0, absent 0; assignments expanded on the list; targets by type: ''#microsoft.graph.exclusionGroupAssignmentTarget'' 1, ''#microsoft.graph.groupAssignmentTarget'' 1; distinct target groups 2; assignments with a filter 1; filter type key absent 0, none 1, include 1, exclude 0, (other) 0; filter id present yes 0, no 2.'
            Find-MamProbeLine $script:present.Lines 'beta iosManagedAppProtections holds' | Should -BeExactly 'MAM probe: beta iosManagedAppProtections holds 1; the beta union list holds 1 of type ''#microsoft.graph.iosManagedAppProtection''.'
        }
        It 'prints for every assignment target whether the filter type key is there, its value only when it is none, include or exclude, and whether a filter id is there, never the id or an unknown value' {
            Reset-MamProbe
            $targets = @(
                @{ '@odata.type' = '#microsoft.graph.allLicensedUsersAssignmentTarget' },
                @{ '@odata.type' = '#microsoft.graph.groupAssignmentTarget'; groupId = 'ZZCANARY-g1'; deviceAndAppManagementAssignmentFilterType = 'none'; deviceAndAppManagementAssignmentFilterId = $null },
                @{ '@odata.type' = '#microsoft.graph.groupAssignmentTarget'; groupId = 'ZZCANARY-g2'; deviceAndAppManagementAssignmentFilterType = 'Exclude'; deviceAndAppManagementAssignmentFilterId = 'ZZCANARY-filter-id-1' },
                @{ '@odata.type' = '#microsoft.graph.groupAssignmentTarget'; groupId = 'ZZCANARY-g3'; deviceAndAppManagementAssignmentFilterType = 'ZZCANARY-future-value'; deviceAndAppManagementAssignmentFilterId = '' },
                @{ '@odata.type' = '#microsoft.graph.groupAssignmentTarget'; groupId = 'ZZCANARY-g4'; deviceAndAppManagementAssignmentFilterType = 'include'; deviceAndAppManagementAssignmentFilterId = 'ZZCANARY-filter-id-2' }
            )
            $policy = @{ '@odata.type' = '#microsoft.graph.targetedManagedAppConfiguration'; id = 'ZZCANARY-t1'; isAssigned = $true; assignments = @($targets | ForEach-Object { @{ target = $_ } }) }
            Add-MamProbeRoute 'targetedManagedAppConfigurations\?\$expand' @{ value = @($policy) }
            $ran = Invoke-MamProbeTool
            $line = Find-MamProbeLine $ran.Lines 'beta targetedManagedAppConfigurations:'
            $line | Should -Match 'filter type key absent 1, none 1, include 1, exclude 1, \(other\) 1; filter id present yes 2, no 3\.$'
            ($ran.Lines -join "`n") | Should -Not -Match $script:mamLeakPattern
            ($ran.Lines -join "`n") | Should -Not -Match 'future-value'
        }
        It 'asks for the per-type lists from beta and the union list and the registrations from v1.0' {
            Reset-MamProbe
            $null = Invoke-MamProbeTool
            foreach ($name in 'iosManagedAppProtections', 'androidManagedAppProtections', 'targetedManagedAppConfigurations', 'windowsInformationProtectionPolicies', 'mdmWindowsInformationProtectionPolicies') {
                @($global:LoaMamProbeCalls) | Should -Contain "beta/deviceAppManagement/$name`?`$expand=assignments"
            }
            @($global:LoaMamProbeCalls) | Should -Contain 'beta/deviceAppManagement/defaultManagedAppProtections'
            @($global:LoaMamProbeCalls | Where-Object { $_ -like 'v1.0/*' }) | Should -Be @('v1.0/deviceAppManagement/managedAppPolicies', 'v1.0/deviceAppManagement/managedAppRegistrations?$expand=appliedPolicies')
        }
        It 'when an expand is refused with 400 it says so, reads the plain list, then each policy''s own assignments' {
            $refused = Find-MamProbeLine $script:present.Lines 'beta androidManagedAppProtections with expanded assignments'
            $refused | Should -Match 'NOT complete, failed at page 1 after 0 page\(s\) and 0 item\(s\): status 400, exception Exception, body read from error details, the whole body is JSON, error code ''BadRequest'', error keys \[code,innerError,message\], inner error keys \[request-id\]'
            $refused | Should -Match 'names the DeviceManagementApps scope: no; says not authorized: no; nests a JSON message: no; reading the plain list instead\.$'
            $plain = Find-MamProbeLine $script:present.Lines 'beta androidManagedAppProtections:'
            $plain | Should -Match 'read complete: 1 page\(s\), 1 item\(s\)'
            $plain | Should -Match 'assignments read per policy: 1 complete, 0 not complete, 0 beyond the limit; targets by type: ''#microsoft.graph.allLicensedUsersAssignmentTarget'' 1; distinct target groups 0; assignments with a filter 0; filter type key absent 1, none 0, include 0, exclude 0, \(other\) 0; filter id present yes 0, no 1\.$'
            $script:presentCalls | Should -Contain 'beta/deviceAppManagement/androidManagedAppProtections/ZZCANARY-p2/assignments'
        }
        It 'a page without a value key and a null page are counted as pages without a value key, never as empty lists, and their shape is named' {
            Find-MamProbeLine $script:present.Lines 'beta defaultManagedAppProtections:' | Should -Match 'read complete: 1 page\(s\), 0 item\(s\), 1 page\(s\) without a value key, 0 page\(s\) with an empty value \(pages without a value key came back as: Hashtable \[@odata\.context\]\); by type: none;'
            Find-MamProbeLine $script:present.Lines 'beta mdmWindowsInformationProtectionPolicies:' | Should -Match 'read complete: 1 page\(s\), 0 item\(s\), 1 page\(s\) without a value key, 0 page\(s\) with an empty value \(pages without a value key came back as: \(null\) \[\]\);'
            Find-MamProbeLine $script:present.Lines 'beta windowsInformationProtectionPolicies:' | Should -Match '0 page\(s\) without a value key, 1 page\(s\) with an empty value;' -Because 'a page whose value is an empty array is an empty page'
        }
        It 'reads the Windows app protection list from beta and the registrations with the applied policies, falling back to a sample when the expand is refused' {
            Find-MamProbeLine $script:present.Lines 'beta windowsManagedAppProtections:' | Should -Match 'read complete: 1 page\(s\), 0 item\(s\)'
            Find-MamProbeLine $script:present.Lines 'v1.0 managedAppRegistrations with expanded applied policies' | Should -Match 'NOT complete, failed at page 1 after 0 page\(s\) and 0 item\(s\): status 400.*reading the plain list instead\.$'
            $registrations = Find-MamProbeLine $script:present.Lines 'v1.0 managedAppRegistrations:'
            $registrations | Should -Match 'read complete: 1 page\(s\), 2 item\(s\)'
            $registrations | Should -Match 'distinct users 1; registrations without a user 1; applied policies read per registration for a sample: 1 of 2 sampled registration\(s\) carry at least one applied policy, 0 sample read\(s\) not complete; applied policies by type: ''#microsoft.graph.iosManagedAppProtection'' 1\.$'
        }
        It 'asks only for GET reads under /deviceAppManagement, through the Request seam and nothing else' {
            $script:presentCalls.Count | Should -Be 16
            foreach ($call in $script:presentCalls) { $call | Should -Match 'deviceAppManagement' }
            $script:presentSteps.Count | Should -Be 4 -Because 'the four other seams are called once each, in order'
        }
        It 'connects with the table that reads no report setting, changes nothing and installs nothing' {
            $params = $script:presentParams
            ($params -is [hashtable]) | Should -BeTrue
            @($params.Keys | Sort-Object) | Should -Be @('AutoInstallModules', 'CertificatePassword', 'CertificatePath', 'CertificateThumbprint', 'ClientId', 'KeepHashedUPNs', 'NoExcel', 'ScriptRoot', 'SkipEXO', 'TenantId')
            $params['KeepHashedUPNs'] | Should -BeTrue -Because 'Connect-LOA lowers the tenant''s displayConcealedNames setting unless this is true'
            $params['NoExcel'] | Should -BeTrue
            $params['SkipEXO'] | Should -BeTrue
            $params['AutoInstallModules'] | Should -BeFalse
            foreach ($name in 'ClientId', 'TenantId', 'CertificateThumbprint', 'CertificatePath', 'CertificatePassword') { $params[$name] | Should -BeNullOrEmpty }
            (Test-Path -LiteralPath (Join-Path $params['ScriptRoot'] 'Invoke-M365LOA.ps1')) | Should -BeTrue -Because 'LOA-Connection.json is found next to the orchestrator, one level above tools'
        }
        It 'never prints a policy, group, user, app or tenant name or id, a link or an error message' {
            ($script:present.Lines -join "`n") | Should -Not -Match $script:mamLeakPattern
        }
    }

    Context 'a tenant whose token lacks the scope: every read refused with 403 and an Intune-style body whose JSON follows a text prefix' {
        BeforeAll {
            Reset-MamProbe
            $global:LoaMamProbeScopes = @('User.Read.All')
            Add-MamProbeRoute '.' (New-MamProbeError -Status 403 -Body $script:mamForbiddenBody)
            $script:refused = Invoke-MamProbeTool
            $script:refusedCalls = @($global:LoaMamProbeCalls)
        }
        It 'finishes with no exit code and says the token lacks all three roles' {
            $script:refused.ExitCode | Should -BeNullOrEmpty
            $script:refused.Lines[-1] | Should -BeExactly 'MAM probe: finished.'
            Find-MamProbeLine $script:refused.Lines 'connected' | Should -BeExactly 'MAM probe: connected; authentication type ''AppOnly''; the token carries 1 role(s); DeviceManagementApps.Read.All no; DeviceManagementApps.ReadWrite.All no; DeviceManagementManagedDevices.Read.All no.'
        }
        It 'prints every read as refused at page 1, with the status, the error code, the key names and the three yes/no facts' {
            $reads = @($script:refused.Lines | Where-Object { $_ -match 'NOT complete, refused at page 1' })
            $reads.Count | Should -Be 10 -Because 'two union lists, six collections (one beta) and the registrations'
            foreach ($line in $reads) {
                $line | Should -Match 'refused at page 1 after 0 page\(s\) and 0 item\(s\): status 403, exception Exception, body read from error details, JSON found inside the text from character \d+ of \d+, error code ''Forbidden'', error keys \[code,innerError,message\], inner error keys \[client-request-id,date,request-id\]'
                $line | Should -Match 'names the DeviceManagementApps scope: yes; says not authorized: yes; nests a JSON message: yes'
            }
        }
        It 'never shows a refused read as an empty list: no line says a read completed' {
            @($script:refused.Lines | Where-Object { $_ -match 'read complete' }).Count | Should -Be 0
            @($script:refused.Lines | Where-Object { $_ -match 'item\(s\)' -and $_ -notmatch 'NOT complete' }).Count | Should -Be 0
        }
        It 'prints no text of the error: not the message, the body, an operation id, a request id, a link or an address' {
            ($script:refused.Lines -join "`n") | Should -Not -Match $script:mamLeakPattern
        }
        It 'does not fall back to a plain list when the first page was refused, and asks nothing beyond the ten reads' {
            $script:refusedCalls.Count | Should -Be 10
        }
    }

    Context 'the shapes a failed read can take' {
        It 'B1 isolates the response body and redacts diagnostics for <_>' -ForEach @('BadRequest','Request_UnsupportedQuery','ResourceTypeNotSupported') {
            $expected = $_
            $nl = if ($expected -eq 'BadRequest') { "`n" } else { "`r`n" }
            $sample = @('X-Diagnostic: {"trace":"ZZCANARYheader"}','X-Other: {"error":{"code":"Wrong"}}','',
                ('{"error":{"code":"' + $expected + '","message":"échec { } ZZCANARYbody","ZZCANARYkey":1,"innerError":{"ZZCANARYinner":1}}}')) -join $nl
            Add-MamProbeRoute '.' (New-MamProbeError -Status 400 -Body $sample)
            $output = (Invoke-MamProbeTool).Lines
            (Find-MamProbeLine $output 'v1.0 managedAppPolicies') | Should -Match "error code '$expected'"
            [bool](($output -join ' ') -match 'ZZCANARY') | Should -BeFalse
        }
        It 'a plain-text body with no JSON in it prints the lengths and what was read, never the text' {
            Add-MamProbeRoute '.' (New-MamProbeError -Status 403 -Body 'ZZCANARY plain text body without any json')
            $ran = Invoke-MamProbeTool
            $line = Find-MamProbeLine $ran.Lines 'v1.0 managedAppPolicies'
            $line | Should -Match 'body read from error details \(\d+ characters, first ''\{'' at -1\), no JSON found in it; names the DeviceManagementApps scope: no; says not authorized: no; nests a JSON message: no'
            ($ran.Lines -join "`n") | Should -Not -Match $script:mamLeakPattern
        }
        It 'a body that only the exception message carries is read from there and says so' {
            Add-MamProbeRoute '.' (New-MamProbeError -Status 403 -Message 'ZZCANARY text {"error":{"code":"Forbidden","message":"x"}} trailing')
            $ran = Invoke-MamProbeTool
            $line = Find-MamProbeLine $ran.Lines 'v1.0 managedAppPolicies'
            $line | Should -Match 'body read from exception message, JSON found inside the text from character \d+ of \d+, error code ''Forbidden'', error keys \[code,message\], inner error keys \[\]'
            ($ran.Lines -join "`n") | Should -Not -Match $script:mamLeakPattern
        }
        It 'a 401 is failed, not refused; a read with no HTTP status says so; a failed first page is never a zero' -ForEach @(
            @{ Status = 401; Wording = 'NOT complete, failed at page 1 after 0 page\(s\) and 0 item\(s\): status 401' }
            @{ Status = 500; Wording = 'NOT complete, failed at page 1 after 0 page\(s\) and 0 item\(s\): status 500' }
            @{ Status = 0; Wording = 'NOT complete, failed at page 1 after 0 page\(s\) and 0 item\(s\): no HTTP status' }
        ) {
            Add-MamProbeRoute '.' (New-MamProbeError -Status $Status)
            $ran = Invoke-MamProbeTool
            Find-MamProbeLine $ran.Lines 'v1.0 managedAppPolicies' | Should -Match $Wording
            @($ran.Lines | Where-Object { $_ -match 'read complete' }).Count | Should -Be 0
            $ran.ExitCode | Should -BeNullOrEmpty -Because 'a failed read is a finding, not a failed run'
        }
        It 'a later page that fails ends that read as failed at page 2 after the first page''s items' {
            Add-MamProbeRoute '^v1\.0/deviceAppManagement/managedAppPolicies$' @{ value = @(@{ '@odata.type' = '#microsoft.graph.iosManagedAppProtection'; id = 'ZZCANARY-1' }); '@odata.nextLink' = 'v1.0/deviceAppManagement/managedAppPolicies?p=2' }
            Add-MamProbeRoute 'managedAppPolicies\?p=2' (New-MamProbeError -Status 503)
            $ran = Invoke-MamProbeTool
            Find-MamProbeLine $ran.Lines 'v1.0 managedAppPolicies' | Should -Match 'NOT complete, failed at page 2 after 1 page\(s\) and 1 item\(s\): status 503.*by type: ''#microsoft.graph.iosManagedAppProtection'' 1\.$'
        }
        It 'a next link that repeats itself ends the read as not complete' {
            Add-MamProbeRoute '^v1\.0/deviceAppManagement/managedAppPolicies$' @{ value = @(); '@odata.nextLink' = 'v1.0/deviceAppManagement/managedAppPolicies' }
            $ran = Invoke-MamProbeTool
            Find-MamProbeLine $ran.Lines 'v1.0 managedAppPolicies' | Should -Match 'NOT complete, the next link repeated itself: 1 page\(s\), 0 item\(s\)'
        }
        It 'a runaway chain of next links stops at the page cap and is reported as not complete' {
            Add-MamProbeRoute '^v1\.0/deviceAppManagement/managedAppPolicies' {
                param($u)
                $n = 1
                if ($u -match 'p=(\d+)$') { $n = [int]$Matches[1] + 1 }
                @{ value = @(); '@odata.nextLink' = "v1.0/deviceAppManagement/managedAppPolicies?p=$n" }
            }
            $ran = Invoke-MamProbeTool
            Find-MamProbeLine $ran.Lines 'v1.0 managedAppPolicies' | Should -Match 'NOT complete, stopped at the page cap of 2000: 2000 page\(s\), 0 item\(s\)'
        }
        It 'reads at most -AssignmentPolicyLimit policies one by one when an expand is refused, and at most -RegistrationSample registrations' {
            Add-MamProbeRoute 'androidManagedAppProtections\?\$expand' (New-MamProbeError -Status 400 -Body '{"error":{"code":"BadRequest"}}')
            Add-MamProbeRoute 'androidManagedAppProtections$' @{ value = @(@{ '@odata.type' = '#microsoft.graph.androidManagedAppProtection'; id = 'A1' }, @{ '@odata.type' = '#microsoft.graph.androidManagedAppProtection'; id = 'A2' }) }
            Add-MamProbeRoute 'androidManagedAppProtections/A\d/assignments' @{ value = @(@{ target = @{ '@odata.type' = '#microsoft.graph.allLicensedUsersAssignmentTarget' } }) }
            Add-MamProbeRoute 'managedAppRegistrations\?\$expand' (New-MamProbeError -Status 400 -Body '{"error":{"code":"BadRequest"}}')
            Add-MamProbeRoute 'managedAppRegistrations$' @{ value = @(@{ id = 'R1'; userId = 'U1' }, @{ id = 'R2'; userId = 'U2' }) }
            Add-MamProbeRoute 'managedAppRegistrations/R\d/appliedPolicies' @{ value = @(@{ '@odata.type' = '#microsoft.graph.iosManagedAppProtection' }) }
            $ran = Invoke-MamProbeTool @{ AssignmentPolicyLimit = 1; RegistrationSample = 1 }
            Find-MamProbeLine $ran.Lines 'beta androidManagedAppProtections:' | Should -Match 'assignments read per policy: 1 complete, 0 not complete, 1 beyond the limit'
            Find-MamProbeLine $ran.Lines 'v1.0 managedAppRegistrations:' | Should -Match 'applied policies read per registration for a sample: 1 of 1 sampled registration\(s\) carry at least one applied policy'
            @($global:LoaMamProbeCalls | Where-Object { $_ -match '/A\d/assignments$' }).Count | Should -Be 1
            @($global:LoaMamProbeCalls | Where-Object { $_ -match '/R\d/appliedPolicies$' }).Count | Should -Be 1
        }
        It 'refuses -<Name> <Value> before it connects' -ForEach @(
            @{ Name = 'AssignmentPolicyLimit'; Value = 0 }, @{ Name = 'AssignmentPolicyLimit'; Value = 1001 }, @{ Name = 'RegistrationSample'; Value = 0 }, @{ Name = 'RegistrationSample'; Value = 501 }
        ) {
            { Invoke-MamProbeTool @{ $Name = $Value } } | Should -Throw -ExpectedMessage '*Cannot validate argument*'
            $global:LoaMamProbeSteps.Count | Should -Be 0 -Because 'a rejected parameter ends the run before any seam is called'
        }
    }

    Context 'a step that throws' {
        It 'a <Step> step that throws stops the run with one fixed line naming the step and the exception TYPE, exits 1 and never prints the message' -ForEach @(
            @{ Step = 'connect'; Steps = @('connect', 'disconnect') }
            @{ Step = 'versions'; Steps = @('connect', 'versions', 'disconnect') }
            @{ Step = 'context'; Steps = @('connect', 'versions', 'context', 'disconnect') }
        ) {
            $global:LoaMamProbeThrowAt = $Step
            $ran = Invoke-MamProbeTool
            $ran.ExitCode | Should -Be 1
            $ran.Lines | Should -Contain "MAM probe stopped at the $Step step (RuntimeException). Nothing more was run."
            $ran.Lines | Should -Contain 'The error message is not printed, because a message can name the environment or a person; run that step by hand to read it.'
            ($ran.Lines -join "`n") | Should -Not -Match $script:mamLeakPattern
            ($ran.Lines -join "`n") | Should -Not -Match 'finished'
            @($global:LoaMamProbeSteps) | Should -Be $Steps -Because 'nothing after the failed step runs, and the session is still ended, last'
            $global:LoaMamProbeCalls.Count | Should -Be 0 -Because 'no read was made'
        }
        It 'ends the session even when the disconnect itself throws: the exit code stays the run''s own and its message is not printed (<Name>)' -ForEach @(
            @{ Name = 'a run that finished'; ThrowAt = ''; Exit = $null }
            @{ Name = 'a run that stopped at connect'; ThrowAt = 'connect'; Exit = 1 }
        ) {
            $global:LoaMamProbeDisconnectThrows = $true
            $global:LoaMamProbeThrowAt = $ThrowAt
            $ran = Invoke-MamProbeTool
            if ($null -eq $Exit) { $ran.ExitCode | Should -BeNullOrEmpty } else { $ran.ExitCode | Should -Be $Exit }
            ($ran.Lines -join "`n") | Should -Not -Match 'ZZCANARY|alice|disconnect-message'
            @($global:LoaMamProbeSteps)[-1] | Should -Be 'disconnect'
        }
    }

    Context 'what the tool can do' {
        It 'creates, changes and removes nothing: the working folder and the tools folder list the same files after a run' {
            Add-MamProbePresentRoutes
            $list = { param([string]$Path) (@(Get-ChildItem -LiteralPath $Path -Force | ForEach-Object { $_.Name + ':' + $_.Length + ':' + $_.LastWriteTimeUtc.Ticks }) -join "`n") }
            $folder = Join-Path $TestDrive 'mam-cwd'
            New-Item -ItemType Directory -Path $folder -Force | Out-Null
            $tools = Split-Path -Parent $script:mamProbePath
            $beforeFolder = & $list $folder; $beforeTools = & $list $tools
            Push-Location -LiteralPath $folder
            try { $null = Invoke-MamProbeTool } finally { Pop-Location }
            $beforeFolder | Should -BeExactly '' -Because 'non-vacuity: the working folder started empty'
            $beforeTools.Length | Should -BeGreaterThan 50 -Because 'non-vacuity: the tools folder holds its files'
            (& $list $folder) | Should -BeExactly $beforeFolder
            (& $list $tools) | Should -BeExactly $beforeTools
        }
        It 'names no command that writes a file, calls the network, changes the Graph connection or starts a process, and only ever asks with GET' {
            $names = @($script:mamProbeAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] }, $true) | ForEach-Object { $_.GetCommandName() } | Where-Object { $_ })
            $names.Count | Should -BeGreaterThan 20 -Because 'a closed check over no commands proves nothing'
            $names | Should -Contain 'Invoke-GraphWithRetry' -Because 'non-vacuity: the default Request seam is the repository''s own reader'
            @($names | Where-Object { $_ -match '^(Set-MgRequestContext|Invoke-MgGraphRequest|Invoke-RestMethod|Invoke-WebRequest|Out-File|Set-Content|Add-Content|Export-.*|Tee-Object|New-Item|Remove-Item|Move-Item|Copy-Item|Start-Process|Install-Module|Invoke-Expression|Connect-MgGraph|Connect-ExchangeOnline)$' }).Count | Should -Be 0
            $methods = @([regex]::Matches($script:mamProbeText, '-Method\s+(\S+)') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
            $methods.Count | Should -Be 1 -Because 'one method is ever named'
            $methods[0] | Should -BeExactly 'GET'
            $script:mamProbeText | Should -Not -Match 'Set-MgRequestContext\s+-'
        }
        It 'calls the real functions only from the defaults of its own seams, and the seams only through &' {
            $direct = @($script:mamProbeAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -in @('Connect-LOA', 'Invoke-GraphWithRetry', 'Get-MgContext', 'Get-Module', 'Disconnect-MgGraph') }, $true))
            $direct.Count | Should -BeGreaterThan 3
            foreach ($call in $direct) {
                $node = $call
                while ($null -ne $node -and $node -isnot [System.Management.Automation.Language.ParameterAst]) { $node = $node.Parent }
                ($node -is [System.Management.Automation.Language.ParameterAst]) | Should -BeTrue -Because "$($call.GetCommandName()) is called only from a parameter default"
            }
            $called = @($script:mamProbeAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.InvocationOperator -eq [System.Management.Automation.Language.TokenKind]::Ampersand }, $true) | ForEach-Object { $_.CommandElements[0].Extent.Text } | Sort-Object -Unique)
            @($called | Where-Object { @('$Connect', '$Context', '$Disconnect', '$Request', '$Versions') -contains $_ }).Count | Should -Be 5 -Because 'each of the five seams is called through &'
        }
    }
}
