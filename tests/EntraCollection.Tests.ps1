# EntraCollection.Tests.ps1 -- ConvertTo-UtcDate (audit #11: UTC/Kind-correct date parsing)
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
        Mock Invoke-GraphWithRetry -ModuleName EntraCollection -ParameterFilter {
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
        Mock Invoke-GraphWithRetry -ModuleName EntraCollection -ParameterFilter {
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
        Mock Invoke-GraphWithRetry -ModuleName EntraCollection -ParameterFilter {
            $Uri -like '*conditionalAccess/policies*'
        } { throw 'Simulated CA fetch failure' }
        Mock Get-MgDirectoryRole -ModuleName EntraCollection { @() }
        $result = Get-EntraData -SkuInventoryData @{ IdToUpn = @{} }
        $result.CaPoliciesIncludeAll.Count | Should -Be 0
        $result.CaPoliciesScoped.Count | Should -Be 0
        $result.CaDataLoaded | Should -BeFalse
    }
}
