# Helpers.Tests.ps1 — Pester tests for Helpers.psm1
BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
}

Describe 'ConvertTo-NumericField' {
    It 'Parses clean integer' {
        ConvertTo-NumericField '42' | Should -Be 42
    }
    It 'Parses integer with comma separators' {
        ConvertTo-NumericField '1,234' | Should -Be 1234
    }
    It 'Returns 0 for empty string' {
        ConvertTo-NumericField '' | Should -Be 0
    }
    It 'Returns 0 for null' {
        ConvertTo-NumericField $null | Should -Be 0
    }
    It 'Strips non-numeric characters' {
        ConvertTo-NumericField 'abc123def' | Should -Be 123
    }
    It 'Returns 0 for all non-numeric' {
        ConvertTo-NumericField 'abc' | Should -Be 0
    }
}

Describe 'ConvertTo-DoubleField' {
    It 'Parses clean decimal (dot)' {
        ConvertTo-DoubleField '3.14' | Should -Be 3.14
    }
    It 'Parses European comma decimal' {
        ConvertTo-DoubleField '3,14' | Should -Be 3.14
    }
    It 'Returns 0 for empty string' {
        ConvertTo-DoubleField '' | Should -Be 0
    }
    It 'Returns 0 for null' {
        ConvertTo-DoubleField $null | Should -Be 0
    }
    It 'Handles large byte values' {
        ConvertTo-DoubleField '1073741824' | Should -Be 1073741824
    }
}

Describe 'Get-Intensity' {
    It 'Returns High for value >= high threshold' {
        Get-Intensity -Value 100 -Low 10 -High 50 | Should -Be 'High'
    }
    It 'Returns Low for value <= low threshold' {
        Get-Intensity -Value 5 -Low 10 -High 50 | Should -Be 'Low'
    }
    It 'Returns Medium for value between thresholds' {
        Get-Intensity -Value 25 -Low 10 -High 50 | Should -Be 'Medium'
    }
    It 'Returns High for value exactly at high threshold' {
        Get-Intensity -Value 50 -Low 10 -High 50 | Should -Be 'High'
    }
    It 'Returns Low for value exactly at low threshold' {
        Get-Intensity -Value 10 -Low 10 -High 50 | Should -Be 'Low'
    }
    It 'Returns Low for zero' {
        Get-Intensity -Value 0 -Low 10 -High 50 | Should -Be 'Low'
    }
}

Describe 'ConvertTo-CsvLine' {
    It 'Joins simple fields with commas' {
        $row = [PSCustomObject]@{ A = 'hello'; B = 'world' }
        ConvertTo-CsvLine -Row $row -Columns @('A','B') | Should -Be 'hello,world'
    }
    It 'Quotes fields containing commas' {
        $row = [PSCustomObject]@{ A = 'hello, world'; B = 'ok' }
        ConvertTo-CsvLine -Row $row -Columns @('A','B') | Should -Be '"hello, world",ok'
    }
    It 'Escapes double quotes' {
        $row = [PSCustomObject]@{ A = 'say "hi"'; B = 'ok' }
        ConvertTo-CsvLine -Row $row -Columns @('A','B') | Should -Be '"say ""hi""",ok'
    }
    It 'Handles null values' {
        $row = [PSCustomObject]@{ A = $null; B = 'ok' }
        ConvertTo-CsvLine -Row $row -Columns @('A','B') | Should -Be '"",ok'
    }
}

Describe 'Write-Log' {
    It 'Does not throw when logFile is not set' {
        { Write-Log 'test message' -Level INFO } | Should -Not -Throw
    }
    It 'Accepts all log levels' {
        { Write-Log 'info' -Level INFO }  | Should -Not -Throw
        { Write-Log 'warn' -Level WARN }  | Should -Not -Throw
        { Write-Log 'error' -Level ERROR } | Should -Not -Throw
    }
}
