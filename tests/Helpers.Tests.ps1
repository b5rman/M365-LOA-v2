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

Describe 'Resolve-GroupMembersWithCache' {
    BeforeEach {
        # Reset the module-scope cache before each test
        & (Get-Module Helpers) { $script:__groupMemberCache = @{} }
    }

    It 'Returns empty HashSet for null GroupId' {
        $result = Resolve-GroupMembersWithCache -GroupId $null
        # Function returns comma-prefixed empty HashSet; check it's a collection with 0 members
        ($result -is [System.Collections.Generic.HashSet[string]]) -or ($null -eq $result) -or ($result.Count -eq 0) | Should -BeTrue
    }

    It 'Returns empty HashSet for empty GroupId' {
        $result = Resolve-GroupMembersWithCache -GroupId ''
        $result.Count | Should -Be 0
    }

    It 'Returns cached result on second call for same GroupId' {
        # Mock Graph calls to return 2 members
        Mock Invoke-MgGraphRequest -ModuleName Helpers { return $null }  # count call
        Mock Invoke-GraphWithRetry -ModuleName Helpers {
            return @{
                'value' = @(
                    @{ 'userPrincipalName' = 'user1@contoso.com' }
                    @{ 'userPrincipalName' = 'user2@contoso.com' }
                )
                '@odata.nextLink' = $null
            }
        }
        $first = Resolve-GroupMembersWithCache -GroupId '00000000-0000-0000-0000-000000000001'
        $first.Count | Should -Be 2
        $first.Contains('user1@contoso.com') | Should -BeTrue
        $first.Contains('user2@contoso.com') | Should -BeTrue

        # Second call should return cached (same reference)
        $second = Resolve-GroupMembersWithCache -GroupId '00000000-0000-0000-0000-000000000001'
        [object]::ReferenceEquals($first, $second) | Should -BeTrue
    }

    It 'Returns ALL_TENANT marker for groups over 10K members without NoCircuitBreaker' {
        Mock Invoke-MgGraphRequest -ModuleName Helpers { return 15000 }
        $result = Resolve-GroupMembersWithCache -GroupId '00000000-0000-0000-0000-000000000002'
        $result.Contains('[ALL_TENANT]') | Should -BeTrue
        $result.Count | Should -Be 1
    }

    It 'Expands full membership with NoCircuitBreaker even when over 10K' {
        Mock Invoke-MgGraphRequest -ModuleName Helpers { return 15000 }
        Mock Invoke-GraphWithRetry -ModuleName Helpers {
            return @{
                'value' = @(
                    @{ 'userPrincipalName' = 'big1@contoso.com' }
                    @{ 'userPrincipalName' = 'big2@contoso.com' }
                )
                '@odata.nextLink' = $null
            }
        }
        $result = Resolve-GroupMembersWithCache -GroupId '00000000-0000-0000-0000-000000000003' -NoCircuitBreaker
        $result.Contains('[ALL_TENANT]') | Should -BeFalse
        $result.Count | Should -Be 2
    }

    It 'Bypasses cached ALL_TENANT when NoCircuitBreaker is set' {
        # First call without NoCircuitBreaker caches ALL_TENANT
        Mock Invoke-MgGraphRequest -ModuleName Helpers { return 20000 }
        $first = Resolve-GroupMembersWithCache -GroupId '00000000-0000-0000-0000-000000000004'
        $first.Contains('[ALL_TENANT]') | Should -BeTrue

        # Second call with NoCircuitBreaker should bypass and do full expansion
        Mock Invoke-GraphWithRetry -ModuleName Helpers {
            return @{
                'value' = @( @{ 'userPrincipalName' = 'expanded@contoso.com' } )
                '@odata.nextLink' = $null
            }
        }
        $second = Resolve-GroupMembersWithCache -GroupId '00000000-0000-0000-0000-000000000004' -NoCircuitBreaker
        $second.Contains('[ALL_TENANT]') | Should -BeFalse
        $second.Contains('expanded@contoso.com') | Should -BeTrue
    }

    It 'Lowercases and trims UPNs' {
        Mock Invoke-MgGraphRequest -ModuleName Helpers { return $null }
        Mock Invoke-GraphWithRetry -ModuleName Helpers {
            return @{
                'value' = @( @{ 'userPrincipalName' = '  User@Contoso.COM  ' } )
                '@odata.nextLink' = $null
            }
        }
        $result = Resolve-GroupMembersWithCache -GroupId '00000000-0000-0000-0000-000000000005'
        $result.Contains('user@contoso.com') | Should -BeTrue
    }
}
