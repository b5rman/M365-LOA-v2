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
