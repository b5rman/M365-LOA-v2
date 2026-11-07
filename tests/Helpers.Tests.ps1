# Helpers.Tests.ps1 -- Pester tests for Helpers.psm1
BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
}

Describe 'ConvertTo-CsvLine culture-invariant decimals (audit crit gap 3)' {
    It 'Renders typed [decimal] cells with a period separator regardless of host culture' {
        $orig = [System.Threading.Thread]::CurrentThread.CurrentCulture
        try {
            [System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::new('nl-NL')
            $row = [PSCustomObject]@{ Cost = [decimal]1234.56; Name = 'Test,User' }
            $line = ConvertTo-CsvLine -Row $row -Columns @('Cost', 'Name')
            $line | Should -BeLike '1234.56*'      # InvariantCulture period, NOT '1234,56'
            $line | Should -Not -BeLike '*1234,56*'
        } finally {
            [System.Threading.Thread]::CurrentThread.CurrentCulture = $orig
        }
    }
    It 'Leaves string cells untouched (no IFormattable coercion)' {
        $row = [PSCustomObject]@{ Name = 'Alice' }
        ConvertTo-CsvLine -Row $row -Columns @('Name') | Should -Be 'Alice'
    }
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
    It 'Preserves a leading minus sign (parity with ConvertTo-DoubleField)' {
        # Review 2026-07 S7: the digit strip silently flipped '-5' to 5; the sibling
        # ConvertTo-DoubleField has carried this guard (with rationale) all along.
        ConvertTo-NumericField '-5'      | Should -Be -5
        ConvertTo-NumericField ' -1,234' | Should -Be -1234
        ConvertTo-NumericField '5'       | Should -Be 5
    }
    It 'Returns 0 (does not throw) for a digit string too large for Int32 (CodeRabbit PR20)' {
        # A garbled/corrupted numeric cell that strips down to >10 digits threw an
        # uncaught OverflowException from a bare [int] cast; TryParse now returns the
        # safe default 0, matching ConvertTo-DoubleField's established rationale.
        { ConvertTo-NumericField '99999999999999999999' } | Should -Not -Throw
        ConvertTo-NumericField '99999999999999999999' | Should -Be 0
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
    It 'Preserves a leading minus sign (dot decimal)' {
        ConvertTo-DoubleField '-3.14' | Should -Be (-3.14)
    }
    It 'Preserves a leading minus sign (European comma decimal)' {
        ConvertTo-DoubleField '-3,14' | Should -Be (-3.14)
    }
    It 'Preserves a minus sign with currency prefix' {
        ConvertTo-DoubleField "-$([char]0x20AC)12.50" | Should -Be (-12.5)
    }
    It 'Returns 0 (does not throw) for a malformed multi-group comma string with no dot' {
        # Regression: "12,345,67" has no '.' and its last group is 2 digits, so the
        # comma-vs-thousands heuristic reads it as European-decimal and blanket-replaces
        # every comma with a dot, producing the unparseable "12.345.67". A bare [double]
        # cast threw uncaught here; TryParse now returns the safe default 0.
        { ConvertTo-DoubleField '12,345,67' } | Should -Not -Throw
        ConvertTo-DoubleField '12,345,67' | Should -Be 0
    }
    It 'Still parses valid dot-decimal, comma-decimal, negative, and thousands-grouped values' {
        ConvertTo-DoubleField '1234.56'   | Should -Be 1234.56
        ConvertTo-DoubleField '1234,56'   | Should -Be 1234.56
        ConvertTo-DoubleField '-1234,56'  | Should -Be (-1234.56)
        ConvertTo-DoubleField '1,234,567' | Should -Be 1234567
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

    It 'Preserves euro sign and Unicode characters without corruption' {
        $row = [PSCustomObject]@{ A = "$([char]0x20AC)12.50"; B = "Munoz" }
        $line = ConvertTo-CsvLine -Row $row -Columns @('A','B')
        $line | Should -Match ([regex]::Escape("$([char]0x20AC)12.50"))
        $line | Should -Match 'Munoz'
    }

    It 'Wraps display names containing commas in quotes' {
        $row = [PSCustomObject]@{ Name = 'Smith, John'; Dept = 'IT' }
        ConvertTo-CsvLine -Row $row -Columns @('Name','Dept') | Should -Be '"Smith, John",IT'
    }

    It 'Quotes fields containing embedded newlines' {
        $row = [PSCustomObject]@{ A = "line1`nline2"; B = 'ok' }
        $line = ConvertTo-CsvLine -Row $row -Columns @('A','B')
        $line | Should -BeLike '"line1*line2",ok'
    }

    It 'Quotes fields containing carriage return + newline' {
        $row = [PSCustomObject]@{ A = "line1`r`nline2"; B = 'ok' }
        $line = ConvertTo-CsvLine -Row $row -Columns @('A','B')
        $line | Should -BeLike '"line1*line2",ok'
    }
}

Describe 'Initialize-SkuData pricing CSV robustness' {
    It 'A malformed price row does not throw and the good rows still load' {
        # Regression: an unguarded [decimal] cast on a bad price cell ("N/A") threw and
        # aborted the entire run at startup. TryParse skips the bad row; good rows load.
        $tmpCsv = Join-Path $TestDrive 'bad-pricing.csv'
        @(
            'SkuPartNumber,MonthlyPriceEUR'
            'GOOD_SKU,8.70'
            'BAD_SKU,N/A'
            'EMPTY_SKU,'
        ) | Set-Content -Path $tmpCsv -Encoding utf8NoBOM
        $repoRoot = Split-Path $PSScriptRoot -Parent
        $sku = $null
        { $script:sku = Initialize-SkuData -ScriptRoot $repoRoot -PricingCsvPath $tmpCsv -WarningAction SilentlyContinue } | Should -Not -Throw
        $script:sku.MonthlyPrices['GOOD_SKU'] | Should -Be ([decimal]8.70)
        $script:sku.MonthlyPrices.ContainsKey('BAD_SKU')   | Should -BeFalse
        $script:sku.MonthlyPrices.ContainsKey('EMPTY_SKU') | Should -BeFalse
    }
}

Describe 'Packaging 2026 -- suite data flip (Microsoft December 2025 announcement, rollout completes 2026-08-01)' {
    # Microsoft's summer 2026 packaging update adds MDO P1 to the E3 family, the Intune
    # Plan 2 / Remote Help / Advanced Analytics trio to M365 E3/E5 + EMS E3/E5, and
    # EPM / Cloud PKI / Enterprise App Management to M365 E5 only. These tests pin the
    # M365SkuData.json data flip; downstream scenario behavior is covered in
    # Scenarios.Tests.ps1 ('Packaging 2026' Describe).
    BeforeAll {
        $repoRoot = Split-Path $PSScriptRoot -Parent
        $script:pkgSku = Initialize-SkuData -ScriptRoot $repoRoot -WarningAction SilentlyContinue
    }

    It 'Every E3-family suiteIncludes entry now carries ATP_ENTERPRISE (MDO P1)' {
        foreach ($suite in @('ENTERPRISEPACK', 'SPE_E3', 'MICROSOFT365_E3',
                             'Microsoft_365_E3_(no_Teams)', 'O365_w/o Teams Bundle_M3',
                             'O365_w/o_Teams_Bundle_E3', 'Office_365_E3_(no_Teams)')) {
            $script:pkgSku.SuiteIncludes[$suite] | Should -Contain 'ATP_ENTERPRISE' -Because $suite
        }
    }

    It 'E3-family planCapabilities now report MdoP1 and DefenderForO365 (no-Teams variants inherit via aliases)' {
        foreach ($sku in @('ENTERPRISEPACK', 'SPE_E3', 'MICROSOFT365_E3', 'Microsoft_365_E3_(no_Teams)')) {
            $caps = Get-PlanCapabilities $sku
            $caps | Should -Not -BeNullOrEmpty -Because $sku
            $caps.MdoP1 | Should -BeTrue -Because $sku
            $caps.DefenderForO365 | Should -BeTrue -Because $sku
        }
    }

    It 'Merge-UserCapabilities flips MdoP1 for an E3-only user but not for an E1-only user' {
        (Merge-UserCapabilities -SkuList @('ENTERPRISEPACK')).MdoP1 | Should -BeTrue
        (Merge-UserCapabilities -SkuList @('SPE_E3')).MdoP1        | Should -BeTrue
        # O365 E1 was NOT given MDO P1 by the announcement (only URL time-of-click
        # protection, a Safe Links subset that must not read as an MDO P1 entitlement).
        (Merge-UserCapabilities -SkuList @('STANDARDPACK')).MdoP1  | Should -BeFalse
    }

    It 'M365 E3/E5 + EMS families gain the Intune trio; O365 suites do not (they include no Intune)' {
        $trio = @('INTUNE_REMOTE_HELP', 'INTUNE_ADVANCED_ANALYTICS', 'INTUNE_P2')
        foreach ($suite in @('SPE_E3', 'MICROSOFT365_E3', 'Microsoft_365_E3_(no_Teams)', 'O365_w/o Teams Bundle_M3',
                             'EMS', 'EMSPREMIUM',
                             'SPE_E5', 'MICROSOFT365_E5', 'SPE_E5_CALLINGMINUTES', 'SPE_E5_NOPSTNCONF',
                             'Microsoft_365_E5_(no_Teams)', 'O365_w/o_Teams_Bundle_M5', 'DEVELOPERPACK_E5')) {
            foreach ($token in $trio) {
                $script:pkgSku.SuiteIncludes[$suite] | Should -Contain $token -Because "$suite / $token"
            }
        }
        foreach ($suite in @('ENTERPRISEPACK', 'ENTERPRISEPREMIUM', 'ENTERPRISEPREMIUM_NOPSTNCONF')) {
            foreach ($token in $trio) {
                $script:pkgSku.SuiteIncludes[$suite] | Should -Not -Contain $token -Because "$suite / $token"
            }
        }
    }

    It 'E5 family additionally gains EPM, Cloud PKI, and Enterprise App Management; E3 family does not' {
        $e5Only = @('INTUNE_EPM', 'INTUNE_CLOUD_PKI', 'INTUNE_EAM')
        foreach ($suite in @('SPE_E5', 'MICROSOFT365_E5', 'SPE_E5_CALLINGMINUTES', 'SPE_E5_NOPSTNCONF',
                             'Microsoft_365_E5_(no_Teams)', 'O365_w/o_Teams_Bundle_M5', 'DEVELOPERPACK_E5')) {
            foreach ($token in $e5Only) {
                $script:pkgSku.SuiteIncludes[$suite] | Should -Contain $token -Because "$suite / $token"
            }
        }
        foreach ($suite in @('SPE_E3', 'MICROSOFT365_E3', 'EMS', 'EMSPREMIUM')) {
            foreach ($token in $e5Only) {
                $script:pkgSku.SuiteIncludes[$suite] | Should -Not -Contain $token -Because "$suite / $token"
            }
        }
    }

    It 'INTUNE_SUITE keeps MAM Tunnel (and EAM) in its own component list so E5 never fully covers it' {
        # Anti-overreach guard: Microsoft Tunnel for MAM stays unique to the Intune Suite
        # add-on, so 070-DuplicateDetection Pass 2 must never declare the Suite "fully
        # covered by" M365 E5 -- the near-redundancy is 232's finding (with the MAM
        # caveat), not a High-confidence duplicate claim.
        $script:pkgSku.SuiteIncludes['INTUNE_SUITE'] | Should -Contain 'INTUNE_MAM_TUNNEL'
        $script:pkgSku.SuiteIncludes['INTUNE_SUITE'] | Should -Contain 'INTUNE_EAM'
        $script:pkgSku.SuiteIncludes['SPE_E5']       | Should -Not -Contain 'INTUNE_MAM_TUNNEL'
    }

    It 'mailboxQuotaOverrideGB loads for the Business family (100 GB) and nothing else' {
        $script:pkgSku.ContainsKey('MailboxQuotaOverrideGB') | Should -BeTrue
        foreach ($sku in @('M365_BUSINESS_BASIC', 'O365_BUSINESS_ESSENTIALS', 'SMB_BUSINESS_ESSENTIALS',
                           'M365_BUSINESS_STANDARD', 'O365_BUSINESS_PREMIUM', 'SMB_BUSINESS_PREMIUM', 'SPB',
                           'Microsoft_365_Business_Basic_EEA_(no_Teams)', 'MICROSOFT_365_BUSINESS_STANDARD_NO_TEAMS',
                           'Microsoft_365_Business_Premium_(no_Teams)')) {
            [int]$script:pkgSku.MailboxQuotaOverrideGB[$sku] | Should -Be 100 -Because $sku
        }
        # Standalone EXO Plan 1 and O365 E1 keep the 50 GB default -- no override rows.
        $script:pkgSku.MailboxQuotaOverrideGB.ContainsKey('EXCHANGESTANDARD') | Should -BeFalse
        $script:pkgSku.MailboxQuotaOverrideGB.ContainsKey('STANDARDPACK')     | Should -BeFalse
    }

    It 'Every M365 E5-family SKU (base + EEA/no-audio-conf variants) is present in M365E5FamilySkus' {
        # CodeRabbit PR23: 100-CopilotAdoption.ps1 and 232-EntraSuiteOverlap.ps1 each
        # hand-duplicated a 7-entry M365 E5 list that silently omitted the 4 EEA/
        # calling-minutes/no-audio-conf variants 230-DefenderOverlap.ps1's own list
        # already documents as carrying "identical security entitlements to SPE_E5".
        # A single canonical list closes that drift for all three scenarios at once.
        foreach ($sku in @('SPE_E5', 'MICROSOFT365_E5', 'SPE_E5_NOPSTNCONF', 'SPE_E5_CALLINGMINUTES',
                           'Microsoft_365_E5_(no_Teams)', 'O365_w/o_Teams_Bundle_M5', 'DEVELOPERPACK_E5',
                           'Microsoft_365_E5_EEA_(no_Teams)_with_Calling_Minutes',
                           'Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing',
                           'Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing_(500_seats_min)_HUB',
                           'O365_w/o_Teams_Bundle_M5_(500_seats_min)_HUB',
                           'Microsoft_365_E5_without_Audio_Conferencing')) {
            $script:pkgSku.M365E5FamilySkus | Should -Contain $sku -Because $sku
        }
        # O365 E5 (no Intune bundle) must NOT be in this list -- it's the M365-family list.
        $script:pkgSku.M365E5FamilySkus | Should -Not -Contain 'ENTERPRISEPREMIUM'
        # CAND-4 (batch C1): the HUB M5 spelling was present in $pbiProBearingSuites and
        # missing here, one file over. Pinning the two lists against each other for the HUB
        # spellings keeps that asymmetry from reappearing.
        foreach ($hub in @('O365_w/o_Teams_Bundle_M5_(500_seats_min)_HUB',
                           'Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing_(500_seats_min)_HUB')) {
            $script:pkgSku.PbiProBearingSuites | Should -Contain $hub -Because "$hub anchors the cross-list pin"
            $script:pkgSku.M365E5FamilySkus     | Should -Contain $hub -Because "$hub must not be present in only one of the two lists"
        }
    }
}

Describe 'Get-MailboxQuotaGB' {
    BeforeAll {
        $repoRoot = Split-Path $PSScriptRoot -Parent
        $script:quotaSku = Initialize-SkuData -ScriptRoot $repoRoot -WarningAction SilentlyContinue
    }

    It 'Returns the 50 GB default for a SKU list with no override' {
        Get-MailboxQuotaGB -SkuData $script:quotaSku -Skus @('EXCHANGESTANDARD') | Should -Be 50
    }

    It 'Returns 100 GB for a Business Basic/Standard/Premium holder' {
        Get-MailboxQuotaGB -SkuData $script:quotaSku -Skus @('M365_BUSINESS_STANDARD') | Should -Be 100
    }

    It 'Returns the highest override across multiple held SKUs' {
        Get-MailboxQuotaGB -SkuData $script:quotaSku -Skus @('EXCHANGESTANDARD', 'M365_BUSINESS_BASIC') | Should -Be 100
    }

    It 'Falls back to the default when SkuData is null or lacks the override key' {
        Get-MailboxQuotaGB -SkuData $null -Skus @('M365_BUSINESS_STANDARD') | Should -Be 50
        Get-MailboxQuotaGB -SkuData @{} -Skus @('M365_BUSINESS_STANDARD') | Should -Be 50
    }

    It 'Accepts a custom default GB' {
        Get-MailboxQuotaGB -SkuData $script:quotaSku -Skus @('EXCHANGEDESKLESS') -DefaultGB 2 | Should -Be 2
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

    It 'Falls back to [ALL_TENANT] sentinel (not an empty/partial set) when a cached-ALL_TENANT group''s NoCircuitBreaker re-expansion throws' {
        # First call (no -NoCircuitBreaker) caches [ALL_TENANT] for the group.
        Mock Invoke-MgGraphRequest -ModuleName Helpers { return 20000 }
        $first = Resolve-GroupMembersWithCache -GroupId '00000000-0000-0000-0000-000000000006'
        $first.Contains('[ALL_TENANT]') | Should -BeTrue

        # Second call with -NoCircuitBreaker bypasses the cache and attempts full
        # expansion, which now throws partway through pagination (transient Graph blip).
        Mock Invoke-GraphWithRetry -ModuleName Helpers { throw 'Simulated transient Graph failure' }
        { Resolve-GroupMembersWithCache -GroupId '00000000-0000-0000-0000-000000000006' -NoCircuitBreaker } | Should -Not -Throw
        $second = Resolve-GroupMembersWithCache -GroupId '00000000-0000-0000-0000-000000000006' -NoCircuitBreaker
        $second.Contains('[ALL_TENANT]') | Should -BeTrue
        $second.Count | Should -Be 1
    }

    It 'Leaves the shared cache holding [ALL_TENANT] (not corrupted) after a failed NoCircuitBreaker re-expansion' {
        Mock Invoke-MgGraphRequest -ModuleName Helpers { return 20000 }
        Resolve-GroupMembersWithCache -GroupId '00000000-0000-0000-0000-000000000007' | Out-Null

        Mock Invoke-GraphWithRetry -ModuleName Helpers { throw 'Simulated transient Graph failure' }
        Resolve-GroupMembersWithCache -GroupId '00000000-0000-0000-0000-000000000007' -NoCircuitBreaker | Out-Null

        # A subsequent NORMAL (non -NoCircuitBreaker) call must still see [ALL_TENANT] in
        # the cache -- proving the failed full-expansion attempt did not overwrite the
        # cache with an empty/partial set (which would silently undercount future callers
        # such as PIM role resolution).
        Mock Invoke-MgGraphRequest -ModuleName Helpers { return 20000 }
        $third = Resolve-GroupMembersWithCache -GroupId '00000000-0000-0000-0000-000000000007'
        $third.Contains('[ALL_TENANT]') | Should -BeTrue
    }

    # FU-11: the catch below returns the empty/partial $set with nothing but a WARN, so a
    # group-scoped MDO rule whose expansion failed read as "covers nobody" while the stage
    # flag still said "fully evaluated". The opt-in [ref] is the signal; it must stay a
    # strict no-op for every caller that omits it (EntraCollection's two PIM/CA call sites).
    It 'FU-11: omitting -ResolutionFailed leaves behavior unchanged -- a failed expansion still returns the empty set without throwing' {
        Mock Invoke-MgGraphRequest -ModuleName Helpers { return $null }
        Mock Invoke-GraphWithRetry -ModuleName Helpers { throw 'Simulated transient Graph failure' }

        $result = $null
        { $result = Resolve-GroupMembersWithCache -GroupId '00000000-0000-0000-0000-00000000000a' } | Should -Not -Throw
        $result.Count | Should -Be 0
        # The [ref] parameter's default is deliberately UNSET (never "= $null"): a [ref]
        # default expression goes through the same type transformation as a supplied
        # argument and $null cannot transform into [ref], throwing for every omitting
        # caller (PR #91 lesson).
    }

    It 'FU-11: -ResolutionFailed is set true when the member expansion throws' {
        Mock Invoke-MgGraphRequest -ModuleName Helpers { return $null }
        Mock Invoke-GraphWithRetry -ModuleName Helpers { throw 'Simulated transient Graph failure' }

        $failed = $false
        $result = Resolve-GroupMembersWithCache -GroupId '00000000-0000-0000-0000-00000000000b' -ResolutionFailed ([ref]$failed)
        $result.Count | Should -Be 0
        $failed | Should -BeTrue -Because 'an empty set from a FAILED expansion is not evidence that the group covers nobody'
    }

    It 'FU-11: -ResolutionFailed stays false on a successful expansion' {
        Mock Invoke-MgGraphRequest -ModuleName Helpers { return $null }
        Mock Invoke-GraphWithRetry -ModuleName Helpers {
            return @{
                'value' = @( @{ 'userPrincipalName' = 'ok@contoso.com' } )
                '@odata.nextLink' = $null
            }
        }

        $failed = $false
        $result = Resolve-GroupMembersWithCache -GroupId '00000000-0000-0000-0000-00000000000c' -ResolutionFailed ([ref]$failed)
        $result.Contains('ok@contoso.com') | Should -BeTrue
        $failed | Should -BeFalse
    }

    It 'FU-11: -ResolutionFailed stays false on the >10K circuit-breaker path' {
        # [ALL_TENANT] is a MEASURED, usable answer (covers everyone), not a failure.
        Mock Invoke-MgGraphRequest -ModuleName Helpers { return 15000 }

        $failed = $false
        $result = Resolve-GroupMembersWithCache -GroupId '00000000-0000-0000-0000-00000000000d' -ResolutionFailed ([ref]$failed)
        $result.Contains('[ALL_TENANT]') | Should -BeTrue
        $failed | Should -BeFalse
    }

    It 'FU-11: -ResolutionFailed is NOT set on the [ALL_TENANT] fallback after a failed re-expansion' {
        # That path returns a conservative, USABLE answer (over-inclusive is the safe
        # direction for MDO coverage), so it must not drive a stage into "unmeasured".
        Mock Invoke-MgGraphRequest -ModuleName Helpers { return 20000 }
        Resolve-GroupMembersWithCache -GroupId '00000000-0000-0000-0000-00000000000e' | Out-Null

        Mock Invoke-GraphWithRetry -ModuleName Helpers { throw 'Simulated transient Graph failure' }
        $failed = $false
        $result = Resolve-GroupMembersWithCache -GroupId '00000000-0000-0000-0000-00000000000e' -NoCircuitBreaker -ResolutionFailed ([ref]$failed)

        $result.Contains('[ALL_TENANT]') | Should -BeTrue
        $failed | Should -BeFalse -Because 'the fallback answers the question conservatively -- it is not an unmeasured scope'
    }

    It 'FU-11: -ResolutionFailed stays false on a cache hit' {
        Mock Invoke-MgGraphRequest -ModuleName Helpers { return $null }
        Mock Invoke-GraphWithRetry -ModuleName Helpers {
            return @{
                'value' = @( @{ 'userPrincipalName' = 'cached@contoso.com' } )
                '@odata.nextLink' = $null
            }
        }
        Resolve-GroupMembersWithCache -GroupId '00000000-0000-0000-0000-00000000000f' | Out-Null

        $failed = $false
        $result = Resolve-GroupMembersWithCache -GroupId '00000000-0000-0000-0000-00000000000f' -ResolutionFailed ([ref]$failed)
        $result.Contains('cached@contoso.com') | Should -BeTrue
        $failed | Should -BeFalse
        # Fable review (this branch): the title claims a CACHE HIT, so pin it -- without
        # this the second call could re-expand successfully and the assertion above would
        # still pass, proving nothing about the cached path.
        Should -Invoke Invoke-GraphWithRetry -ModuleName Helpers -Times 1 -Exactly
    }
}

# ============================================================
# T5 - CA/MDO Pre-Computation Equivalence Tests
# ============================================================
Describe 'CA/MDO pre-computation equivalence' {
    BeforeAll {
        # Known fixture: 3 users, 2 CA policies (1 include-all + 1 scoped), 1 risk policy, MDO coverage
        $script:allUPNs = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        [void]$script:allUPNs.Add('alice@contoso.com')
        [void]$script:allUPNs.Add('bob@contoso.com')
        [void]$script:allUPNs.Add('charlie@contoso.com')
        [void]$script:allUPNs.Add('guest@ext.com')

        # Guest-UPN set (UserType=Guest), mirrors the orchestrator's $_guestUpns
        $script:guestUpns = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        [void]$script:guestUpns.Add('guest@ext.com')

        # CA include-all: "Require MFA" applies to all except charlie, but EXCLUDES guests
        # (excludeGuestsOrExternalUsers) -- so the guest must NOT be credited with it.
        $charlieExclusion = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        [void]$charlieExclusion.Add('charlie@contoso.com')
        $caIncludeAll = @(
            @{ Name = 'Require MFA'; ExcludedUpns = $charlieExclusion; IncludesGuests = $false; ExcludesGuests = $true }
        )

        # CA scoped: "Block Legacy Auth" targets alice and bob only; "Guest MFA" is a
        # guest-TARGETED policy (includeGuestsOrExternalUsers, empty member include set) --
        # it must credit the guest, whom the member include-set never enumerates.
        $scopedInclude = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        [void]$scopedInclude.Add('alice@contoso.com')
        [void]$scopedInclude.Add('bob@contoso.com')
        $emptyExclude = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $guestOnlyInclude = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $caScoped = @(
            @{ Name = 'Block Legacy Auth'; IncludedUpns = $scopedInclude;    ExcludedUpns = $emptyExclude; IncludesGuests = $false; ExcludesGuests = $false }
            @{ Name = 'Guest MFA';         IncludedUpns = $guestOnlyInclude; ExcludedUpns = $emptyExclude; IncludesGuests = $true;  ExcludesGuests = $false }
        )

        # Risk policy include-all: "High Risk Sign-In Block" applies to all
        $riskIncludeAll = @(
            @{ Name = 'High Risk Sign-In Block'; ExcludedUpns = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase); IncludesGuests = $false; ExcludesGuests = $false }
        )

        # Risk scoped: "Medium Risk MFA" targets alice only, excludes bob
        $riskScopedInclude = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        [void]$riskScopedInclude.Add('alice@contoso.com')
        [void]$riskScopedInclude.Add('bob@contoso.com')
        $riskScopedExclude = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        [void]$riskScopedExclude.Add('bob@contoso.com')
        $riskScoped = @(
            @{ Name = 'Medium Risk MFA'; IncludedUpns = $riskScopedInclude; ExcludedUpns = $riskScopedExclude; IncludesGuests = $false; ExcludesGuests = $false }
        )

        # Run pre-computation (replicated from Invoke-M365LOA.ps1 CA/Risk batch, incl. guest scope)
        $_guestUpns = $script:guestUpns
        $script:_caPerUser = @{}; $script:_riskPerUser = @{}
        $script:_scopedCa = @{}; $script:_scopedRisk = @{}

        foreach ($cp in @($caIncludeAll)) {
            foreach ($u in $script:allUPNs) {
                if ($cp.ExcludedUpns.Contains($u)) { continue }
                if ($cp.ExcludesGuests -and $_guestUpns.Contains($u)) { continue }
                if (-not $script:_caPerUser.ContainsKey($u)) { $script:_caPerUser[$u] = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase) }
                [void]$script:_caPerUser[$u].Add($cp.Name)
            }
        }
        foreach ($cp in @($caScoped)) {
            foreach ($u in $cp.IncludedUpns) {
                if ($cp.ExcludesGuests -and $_guestUpns.Contains($u)) { continue }
                if ($script:allUPNs.Contains($u) -and -not $cp.ExcludedUpns.Contains($u)) {
                    if (-not $script:_caPerUser.ContainsKey($u)) { $script:_caPerUser[$u] = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase) }
                    [void]$script:_caPerUser[$u].Add($cp.Name)
                    $script:_scopedCa[$u] = $true
                }
            }
            if ($cp.IncludesGuests) {
                foreach ($u in $_guestUpns) {
                    if ($script:_caPerUser.ContainsKey($u) -and $script:_caPerUser[$u].Contains($cp.Name)) { continue }
                    if ($script:allUPNs.Contains($u) -and -not $cp.ExcludedUpns.Contains($u)) {
                        if (-not $script:_caPerUser.ContainsKey($u)) { $script:_caPerUser[$u] = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase) }
                        [void]$script:_caPerUser[$u].Add($cp.Name)
                        $script:_scopedCa[$u] = $true
                    }
                }
            }
        }
        foreach ($rp in @($riskIncludeAll)) {
            foreach ($u in $script:allUPNs) {
                if ($rp.ExcludedUpns.Contains($u)) { continue }
                if ($rp.ExcludesGuests -and $_guestUpns.Contains($u)) { continue }
                if (-not $script:_riskPerUser.ContainsKey($u)) { $script:_riskPerUser[$u] = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase) }
                [void]$script:_riskPerUser[$u].Add($rp.Name)
            }
        }
        foreach ($rp in @($riskScoped)) {
            foreach ($u in $rp.IncludedUpns) {
                if ($rp.ExcludesGuests -and $_guestUpns.Contains($u)) { continue }
                if ($script:allUPNs.Contains($u) -and -not $rp.ExcludedUpns.Contains($u)) {
                    if (-not $script:_riskPerUser.ContainsKey($u)) { $script:_riskPerUser[$u] = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase) }
                    [void]$script:_riskPerUser[$u].Add($rp.Name)
                    $script:_scopedRisk[$u] = $true
                }
            }
            if ($rp.IncludesGuests) {
                foreach ($u in $_guestUpns) {
                    if ($script:_riskPerUser.ContainsKey($u) -and $script:_riskPerUser[$u].Contains($rp.Name)) { continue }
                    if ($script:allUPNs.Contains($u) -and -not $rp.ExcludedUpns.Contains($u)) {
                        if (-not $script:_riskPerUser.ContainsKey($u)) { $script:_riskPerUser[$u] = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase) }
                        [void]$script:_riskPerUser[$u].Add($rp.Name)
                        $script:_scopedRisk[$u] = $true
                    }
                }
            }
        }
        $script:preCA = @{}; $script:preRisk = @{}
        foreach ($kv in $script:_caPerUser.GetEnumerator()) { $script:preCA[$kv.Key] = ($kv.Value | Sort-Object) -join "; " }
        foreach ($kv in $script:_riskPerUser.GetEnumerator()) { $script:preRisk[$kv.Key] = ($kv.Value | Sort-Object) -join "; " }
    }

    It 'Alice gets both CA policies (include-all + scoped)' {
        $script:preCA['alice@contoso.com'] | Should -Be 'Block Legacy Auth; Require MFA'
    }

    It 'Bob gets both CA policies (include-all + scoped)' {
        $script:preCA['bob@contoso.com'] | Should -Be 'Block Legacy Auth; Require MFA'
    }

    It 'Charlie gets no CA policies (excluded from include-all, not in scoped)' {
        $script:preCA.ContainsKey('charlie@contoso.com') | Should -BeFalse
    }

    It 'Guest is NOT credited with the All-users policy that excludes guests, only the guest-targeted one' {
        # C1: "Require MFA" has ExcludesGuests -> guest must not get it; "Guest MFA" has
        # IncludesGuests -> guest must get it even though it has no member include entry.
        $script:preCA['guest@ext.com'] | Should -Be 'Guest MFA'
    }

    It 'Guest-targeted scoped policy marks the guest as scoped-matched' {
        $script:_scopedCa['guest@ext.com'] | Should -BeTrue
    }

    It 'Member users are unaffected by guest-scope handling (ExcludesGuests on All does not drop members)' {
        $script:preCA['alice@contoso.com'] | Should -Be 'Block Legacy Auth; Require MFA'
        $script:preCA['bob@contoso.com']   | Should -Be 'Block Legacy Auth; Require MFA'
    }

    It 'Alice and Bob are marked as having a scoped CA policy' {
        $script:_scopedCa.ContainsKey('alice@contoso.com') | Should -BeTrue
        $script:_scopedCa.ContainsKey('bob@contoso.com') | Should -BeTrue
        $script:_scopedCa.ContainsKey('charlie@contoso.com') | Should -BeFalse
    }

    It 'All users get the include-all risk policy' {
        $script:preRisk['alice@contoso.com'] | Should -Match 'High Risk Sign-In Block'
        $script:preRisk['bob@contoso.com'] | Should -Be 'High Risk Sign-In Block'
        $script:preRisk['charlie@contoso.com'] | Should -Be 'High Risk Sign-In Block'
    }

    It 'Alice gets scoped risk policy (included and not excluded)' {
        $script:preRisk['alice@contoso.com'] | Should -Match 'Medium Risk MFA'
        $script:_scopedRisk.ContainsKey('alice@contoso.com') | Should -BeTrue
    }

    It 'Bob is excluded from scoped risk policy despite being in IncludedUpns' {
        $script:preRisk['bob@contoso.com'] | Should -Not -Match 'Medium Risk MFA'
        $script:_scopedRisk.ContainsKey('bob@contoso.com') | Should -BeFalse
    }
}

Describe 'MDO pre-computation equivalence' {
    It 'Merges per-UPN and tenant-wide MDO sources correctly' {
        $allUPNs = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        [void]$allUPNs.Add('alice@contoso.com')
        [void]$allUPNs.Add('bob@contoso.com')

        # alice has per-mailbox SafeLinks; bob has nothing per-mailbox
        $mdoCoverageByUpn = @{
            'alice@contoso.com' = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        }
        [void]$mdoCoverageByUpn['alice@contoso.com'].Add('SafeLinks:Custom Policy')

        # Tenant-wide: BuiltInProtection applies to all
        $mdoAllTenantSources = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        [void]$mdoAllTenantSources.Add('BuiltInProtection')

        $mdoPolicyDomains = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)

        # Run pre-computation (replicated from Invoke-M365LOA.ps1's $preMdo block)
        $preMdo = @{}
        $_allTenantSrcs = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($s in $mdoAllTenantSources) { [void]$_allTenantSrcs.Add($s) }

        foreach ($u in $allUPNs) {
            $mdoSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            if ($mdoCoverageByUpn.ContainsKey($u)) {
                foreach ($s in $mdoCoverageByUpn[$u]) { [void]$mdoSet.Add($s) }
            }
            foreach ($s in $_allTenantSrcs) { [void]$mdoSet.Add($s) }
            if ($mdoSet.Count -eq 0 -and $mdoPolicyDomains.Count -gt 0) {
                $uDomain = ($u -split '@')[-1]
                if ($mdoPolicyDomains.Contains($uDomain)) { [void]$mdoSet.Add("DomainScope:$uDomain") }
            }
            if ($mdoSet.Count -gt 0) {
                $srcs = @($mdoSet | Sort-Object)
                $nonBuiltIn = (@($srcs | Where-Object { $_ -ne "BuiltInProtection" }).Count -gt 0)
                $types = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                foreach ($src in $srcs) {
                    if ($src -match '^SafeLinks:')       { [void]$types.Add("Safe Links") }
                    elseif ($src -match '^SafeAttach:')   { [void]$types.Add("Safe Attachments") }
                    elseif ($src -match '^AntiPhish:')    { [void]$types.Add("Anti-Phishing") }
                    elseif ($src -eq 'BuiltInProtection') { [void]$types.Add("Built-in Protection") }
                    else                                  { [void]$types.Add($src) }
                }
                $preMdo[$u] = @{
                    Coverage   = $srcs -join "; "
                    NonBuiltIn = $nonBuiltIn
                    Summary    = ($types | Sort-Object) -join ", "
                }
            }
        }

        # Alice: SafeLinks:Custom Policy + BuiltInProtection
        $preMdo['alice@contoso.com'].NonBuiltIn | Should -BeTrue
        $preMdo['alice@contoso.com'].Coverage | Should -Match 'SafeLinks:Custom Policy'
        $preMdo['alice@contoso.com'].Summary | Should -Match 'Safe Links'
        $preMdo['alice@contoso.com'].Summary | Should -Match 'Built-in Protection'

        # Bob: BuiltInProtection only
        $preMdo['bob@contoso.com'].NonBuiltIn | Should -BeFalse
        $preMdo['bob@contoso.com'].Coverage | Should -Be 'BuiltInProtection'
        $preMdo['bob@contoso.com'].Summary | Should -Be 'Built-in Protection'
    }

    It 'Falls back to domain-based MDO when no per-UPN or tenant-wide sources exist' {
        $allUPNs = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        [void]$allUPNs.Add('user@fabrikam.com')

        $mdoCoverageByUpn = @{}
        $mdoAllTenantSources = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $mdoPolicyDomains = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        [void]$mdoPolicyDomains.Add('fabrikam.com')

        # Run pre-computation
        $preMdo = @{}
        $_allTenantSrcs = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)

        foreach ($u in $allUPNs) {
            $mdoSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            if ($mdoCoverageByUpn.ContainsKey($u)) {
                foreach ($s in $mdoCoverageByUpn[$u]) { [void]$mdoSet.Add($s) }
            }
            foreach ($s in $_allTenantSrcs) { [void]$mdoSet.Add($s) }
            if ($mdoSet.Count -eq 0 -and $mdoPolicyDomains.Count -gt 0) {
                $uDomain = ($u -split '@')[-1]
                if ($mdoPolicyDomains.Contains($uDomain)) { [void]$mdoSet.Add("DomainScope:$uDomain") }
            }
            if ($mdoSet.Count -gt 0) {
                $srcs = @($mdoSet | Sort-Object)
                $nonBuiltIn = (@($srcs | Where-Object { $_ -ne "BuiltInProtection" }).Count -gt 0)
                $types = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                foreach ($src in $srcs) {
                    if ($src -match '^SafeLinks:')       { [void]$types.Add("Safe Links") }
                    elseif ($src -match '^SafeAttach:')   { [void]$types.Add("Safe Attachments") }
                    elseif ($src -match '^AntiPhish:')    { [void]$types.Add("Anti-Phishing") }
                    elseif ($src -eq 'BuiltInProtection') { [void]$types.Add("Built-in Protection") }
                    else                                  { [void]$types.Add($src) }
                }
                $preMdo[$u] = @{
                    Coverage   = $srcs -join "; "
                    NonBuiltIn = $nonBuiltIn
                    Summary    = ($types | Sort-Object) -join ", "
                }
            }
        }

        $preMdo['user@fabrikam.com'].Coverage | Should -Be 'DomainScope:fabrikam.com'
        $preMdo['user@fabrikam.com'].NonBuiltIn | Should -BeTrue
    }
}

# ============================================================
# CSV formula / DDE injection neutralization (S3)
# ============================================================
Describe 'ConvertTo-CsvSafeValue (CSV formula injection)' {
    It 'Neutralizes a leading = (formula trigger)' {
        ConvertTo-CsvSafeValue '=cmd|''/c calc''!A1' | Should -Be "'=cmd|'/c calc'!A1"
    }
    It 'Neutralizes a leading @ (DDE/function trigger)' {
        ConvertTo-CsvSafeValue '@SUM(1+1)*cmd' | Should -Be "'@SUM(1+1)*cmd"
    }
    It 'Neutralizes a leading +/- that is NOT a number' {
        ConvertTo-CsvSafeValue '-2+3+cmd|calc' | Should -Be "'-2+3+cmd|calc"
        ConvertTo-CsvSafeValue '+cmd'          | Should -Be "'+cmd"
    }
    It 'Leaves a legitimate negative/positive NUMBER untouched (no numeric-column corruption)' {
        ConvertTo-CsvSafeValue '-50.00'   | Should -Be '-50.00'
        ConvertTo-CsvSafeValue '+1234.50' | Should -Be '+1234.50'
        ConvertTo-CsvSafeValue '-1234'    | Should -Be '-1234'
    }
    It 'Neutralizes a leading control char (tab)' {
        ConvertTo-CsvSafeValue "`tcmd" | Should -Be "'`tcmd"
    }
    It 'Leaves ordinary text and empty/null untouched' {
        ConvertTo-CsvSafeValue 'CONTOSO UNIT' | Should -Be 'CONTOSO UNIT'
        ConvertTo-CsvSafeValue 'john.doe@contoso.com' | Should -Be 'john.doe@contoso.com'
        ConvertTo-CsvSafeValue '' | Should -Be ''
    }

    Context 'Fullwidth Unicode formula-trigger characters (defense-in-depth, L1)' {
        # A crafted display name using the fullwidth forms of =/+/-/@ (U+FF1D/FF0B/FF0D/FF20)
        # renders near-identical to the ASCII trigger characters but bypassed the ASCII-only
        # checks above. [char] codepoint literals used throughout (never paste the fullwidth
        # glyphs into source -- house rule: ASCII-only PS strings).
        It 'Neutralizes a leading fullwidth = (U+FF1D)' {
            $v = [string]([char]0xFF1D) + 'cmd'
            ConvertTo-CsvSafeValue $v | Should -Be ("'" + $v)
        }
        It 'Neutralizes a leading fullwidth @ (U+FF20)' {
            $v = [string]([char]0xFF20) + 'SUM(1+1)'
            ConvertTo-CsvSafeValue $v | Should -Be ("'" + $v)
        }
        It 'Neutralizes a leading fullwidth + (U+FF0B) even though it is not a parseable number' {
            $v = [string]([char]0xFF0B) + 'cmd'
            ConvertTo-CsvSafeValue $v | Should -Be ("'" + $v)
        }
        It 'Neutralizes a leading fullwidth - (U+FF0D) even though it is not a parseable number' {
            $v = [string]([char]0xFF0D) + 'cmd'
            ConvertTo-CsvSafeValue $v | Should -Be ("'" + $v)
        }
        It 'Neutralizes a leading fullwidth + even when the REST of the value looks numeric (no numeric exemption for fullwidth)' {
            # Contrast with the ASCII case above ('+1234.50' is left untouched): fullwidth
            # digits are not recognized by [double]::TryParse under either culture, so this
            # can never be a legitimate parsed number and must always neutralize.
            $v = [string]([char]0xFF0B) + '1234.50'
            ConvertTo-CsvSafeValue $v | Should -Be ("'" + $v)
        }
        It 'Neutralizes a leading fullwidth - even when the REST of the value looks numeric' {
            $v = [string]([char]0xFF0D) + '50.00'
            ConvertTo-CsvSafeValue $v | Should -Be ("'" + $v)
        }
        It 'Still leaves a legitimate ASCII negative/positive NUMBER untouched (fullwidth additions do not disturb ASCII +/- semantics)' {
            ConvertTo-CsvSafeValue '-50.00'   | Should -Be '-50.00'
            ConvertTo-CsvSafeValue '+1234.50' | Should -Be '+1234.50'
        }
    }
}

Describe 'ConvertTo-CsvLine (formula neutralization + quoting)' {
    It 'Neutralizes an injected DisplayName and still quotes when needed' {
        $row = [PSCustomObject]@{ Name = '=HYPERLINK("http://evil","clickme")'; Cost = '-50.00' }
        $line = ConvertTo-CsvLine -Row $row -Columns @('Name','Cost')
        # leading = neutralized with a quote, comma inside forces CSV-quoting; numeric cost intact
        $line | Should -BeLike "*'=HYPERLINK*"
        $line | Should -BeLike '*-50.00*'
        # un-neutralized would render the quoted field as "=HYPERLINK... (formula-active)
        $line | Should -Not -BeLike '"=HYPERLINK*'
    }
}

Describe 'ConvertTo-CsvSafeRows (Export-Csv path sanitization)' {
    It 'Sanitizes string properties and leaves numeric properties as-is' {
        $rows = @([PSCustomObject]@{ Group = '=cmd'; Seats = 5 })
        $safe = ConvertTo-CsvSafeRows -Rows $rows
        $safe[0].Group | Should -Be "'=cmd"
        $safe[0].Seats | Should -Be 5
    }
    It 'Returns empty array for null input without throwing' {
        (ConvertTo-CsvSafeRows -Rows $null).Count | Should -Be 0
    }
    It 'Passes through a null-valued property unchanged' {
        $rows = @([PSCustomObject]@{ Group = $null; Seats = 5 })
        $safe = ConvertTo-CsvSafeRows -Rows $rows
        $safe[0].Group | Should -BeNullOrEmpty
        $safe[0].Seats | Should -Be 5
    }
}

Describe 'ConvertTo-XlsxSafeRows (XLSX Export-Excel formula-injection guard, DR-008)' {
    It 'Quote-prefixes a leading-= string property so Export-Excel cannot read it as a live formula' {
        $rows = @([PSCustomObject]@{ Name = '=SUM(A1)'; Seats = 5 })
        $safe = ConvertTo-XlsxSafeRows -Rows $rows
        $safe[0].Name  | Should -Be "'=SUM(A1)"
        $safe[0].Seats | Should -Be 5
    }
    It 'Leaves a leading-+ string untouched (XLSX Export-Excel only treats a leading = as a live formula)' {
        $rows = @([PSCustomObject]@{ Name = '+cmd' })
        (ConvertTo-XlsxSafeRows -Rows $rows)[0].Name | Should -Be '+cmd'
    }
    It 'Leaves a leading-- string untouched' {
        $rows = @([PSCustomObject]@{ Name = '-2+3' })
        (ConvertTo-XlsxSafeRows -Rows $rows)[0].Name | Should -Be '-2+3'
    }
    It 'Leaves a leading-@ string untouched' {
        $rows = @([PSCustomObject]@{ Name = '@SUM(1+1)' })
        (ConvertTo-XlsxSafeRows -Rows $rows)[0].Name | Should -Be '@SUM(1+1)'
    }
    It 'Leaves an ordinary string untouched' {
        $rows = @([PSCustomObject]@{ Name = 'john.doe@contoso.com' })
        (ConvertTo-XlsxSafeRows -Rows $rows)[0].Name | Should -Be 'john.doe@contoso.com'
    }
    It 'Returns new row objects rather than mutating the caller''s original rows (immutable copy)' {
        $original = [PSCustomObject]@{ Name = '=cmd' }
        $rows = @($original)
        $safe = ConvertTo-XlsxSafeRows -Rows $rows
        $safe[0].Name | Should -Be "'=cmd"
        $original.Name | Should -Be '=cmd' -Because 'the source row must not be mutated in place'
    }
    It 'Passes through a null-valued property unchanged' {
        $rows = @([PSCustomObject]@{ Name = $null; Seats = 5 })
        $safe = ConvertTo-XlsxSafeRows -Rows $rows
        $safe[0].Name  | Should -BeNullOrEmpty
        $safe[0].Seats | Should -Be 5
    }
    It 'Returns an empty array for an empty Rows array without throwing' {
        $safe = ConvertTo-XlsxSafeRows -Rows @()
        $safe.Count | Should -Be 0
    }
    It 'Always returns an array even for a single-row input (no single-element collapse)' {
        $rows = @([PSCustomObject]@{ Name = 'Alice' })
        $safe = ConvertTo-XlsxSafeRows -Rows $rows
        , $safe | Should -BeOfType [System.Array]
        $safe.Count | Should -Be 1
    }

    Context 'Fullwidth Unicode formula-trigger characters (defense-in-depth, L1)' {
        # Added alongside ASCII '=' even though only ASCII '=' is confirmed live against the
        # installed ImportExcel version -- see the function's own doc comment. [char]
        # codepoint literals throughout (house rule: never paste fullwidth glyphs into source).
        It 'Neutralizes a leading fullwidth = (U+FF1D)' {
            $v = [string]([char]0xFF1D) + 'SUM(A1)'
            $rows = @([PSCustomObject]@{ Name = $v })
            (ConvertTo-XlsxSafeRows -Rows $rows)[0].Name | Should -Be ("'" + $v)
        }
        It 'Neutralizes a leading fullwidth + (U+FF0B)' {
            $v = [string]([char]0xFF0B) + 'cmd'
            $rows = @([PSCustomObject]@{ Name = $v })
            (ConvertTo-XlsxSafeRows -Rows $rows)[0].Name | Should -Be ("'" + $v)
        }
        It 'Neutralizes a leading fullwidth - (U+FF0D)' {
            $v = [string]([char]0xFF0D) + 'cmd'
            $rows = @([PSCustomObject]@{ Name = $v })
            (ConvertTo-XlsxSafeRows -Rows $rows)[0].Name | Should -Be ("'" + $v)
        }
        It 'Neutralizes a leading fullwidth @ (U+FF20)' {
            $v = [string]([char]0xFF20) + 'SUM(1+1)'
            $rows = @([PSCustomObject]@{ Name = $v })
            (ConvertTo-XlsxSafeRows -Rows $rows)[0].Name | Should -Be ("'" + $v)
        }
        It 'Still leaves ASCII leading +/-/@ untouched (fullwidth additions do not widen the confirmed ASCII scope)' {
            (ConvertTo-XlsxSafeRows -Rows @([PSCustomObject]@{ Name = '+cmd' }))[0].Name       | Should -Be '+cmd'
            (ConvertTo-XlsxSafeRows -Rows @([PSCustomObject]@{ Name = '-2+3' }))[0].Name       | Should -Be '-2+3'
            (ConvertTo-XlsxSafeRows -Rows @([PSCustomObject]@{ Name = '@SUM(1+1)' }))[0].Name  | Should -Be '@SUM(1+1)'
        }
    }
}

Describe 'Get-AvailableDataTokens (AvailableData scenario gating)' {
    # Regression: the orchestrator once built AvailableData as $(if..)+$(if..), which
    # PowerShell collapsed to the concatenated STRING 'ActivityDataSignInData'.
    # ScenarioEngine then found neither token and silently skipped all 29
    # ActivityData-gated scenarios (June 11 2026 run: DORMANT 78 -> 0, etc.).
    It 'Returns BOTH tokens as distinct array elements when activity rows exist and sign-in loaded' {
        $lookups = @{ Email = @{ a = 1 }; Teams = @{}; OneDrive = @{}; SharePoint = @{} }
        $tokens = Get-AvailableDataTokens -Lookups $lookups -SignInDataLoaded $true
        $tokens -is [System.Array] | Should -BeTrue
        $tokens.Count | Should -Be 2
        $tokens | Should -Contain 'ActivityData'
        $tokens | Should -Contain 'SignInData'
        $tokens | Should -Not -Contain 'ActivityDataSignInData'
    }
    It 'Withholds ActivityData when all four activity lookups are empty' {
        $lookups = @{ Email = @{}; Teams = @{}; OneDrive = @{}; SharePoint = @{} }
        $tokens = Get-AvailableDataTokens -Lookups $lookups -SignInDataLoaded $true
        $tokens | Should -Not -Contain 'ActivityData'
        $tokens | Should -Contain 'SignInData'
    }
    It 'Logs the withheld WARN exactly once when activity lookups are empty' {
        Mock Write-Log {} -ModuleName Helpers
        $lookups = @{ Email = @{}; Teams = @{}; OneDrive = @{}; SharePoint = @{} }
        # -PbiActivityLoaded $true keeps this SUT-scoped to the ActivityData WARN: the
        # default-false PbiActivityData WARN text ends in "...ActivityData withheld..."
        # too (it's a substring of "PbiActivityData withheld"), which would otherwise
        # double the match count for the wildcard filter below.
        Get-AvailableDataTokens -Lookups $lookups -SignInDataLoaded $true -PbiActivityLoaded $true | Out-Null
        Should -Invoke Write-Log -ModuleName Helpers -Times 1 -Exactly -ParameterFilter {
            $Level -eq 'WARN' -and $Message -like '*ActivityData withheld*'
        }
    }
    It 'Does not log the WARN when activity data is present' {
        Mock Write-Log {} -ModuleName Helpers
        $lookups = @{ Email = @{ a = 1 }; Teams = @{}; OneDrive = @{}; SharePoint = @{}; Activations = @{ a = 1 } }
        # -PbiActivityLoaded $true suppresses the new default-false PbiActivityData WARN,
        # same idiom as the pre-existing -SignInLogLoaded $true on this call.
        Get-AvailableDataTokens -Lookups $lookups -SignInDataLoaded $true -SignInLogLoaded $true -PbiActivityLoaded $true | Out-Null
        Should -Invoke Write-Log -ModuleName Helpers -Times 0 -Exactly -ParameterFilter { $Level -eq 'WARN' }
    }
    It 'Advertises ActivityData when only one of the four reports has rows' {
        $lookups = @{ Email = @{}; Teams = @{ a = 1 }; OneDrive = @{}; SharePoint = @{} }
        $tokens = Get-AvailableDataTokens -Lookups $lookups -SignInDataLoaded $false
        $tokens | Should -Contain 'ActivityData'
        $tokens | Should -Not -Contain 'SignInData'
    }
    It 'Returns an empty array (not null) when nothing is available' {
        $lookups = @{ Email = @{}; Teams = @{}; OneDrive = @{}; SharePoint = @{} }
        $tokens = Get-AvailableDataTokens -Lookups $lookups -SignInDataLoaded $false
        @($tokens).Count | Should -Be 0
    }
    It 'Handles a null Lookups hashtable without throwing' {
        $tokens = Get-AvailableDataTokens -Lookups $null -SignInDataLoaded $true
        $tokens | Should -Not -Contain 'ActivityData'
        $tokens | Should -Contain 'SignInData'
    }
    It 'Single-token result still satisfies a -Contains check after array unwrap' {
        # Guards against PowerShell unrolling a 1-element return into a scalar
        $lookups = @{ Email = @{ a = 1 }; Teams = @{}; OneDrive = @{}; SharePoint = @{} }
        $tokens = Get-AvailableDataTokens -Lookups $lookups -SignInDataLoaded $false
        $set = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($d in $tokens) { [void]$set.Add($d) }
        $set.Contains('ActivityData') | Should -BeTrue
    }
    It 'Legacy fallback advertises ActivationsData when the Activations lookup has rows' {
        $lookups = @{ Email = @{ a = 1 }; Teams = @{}; OneDrive = @{}; SharePoint = @{}; Activations = @{ a = 1 } }
        $tokens = Get-AvailableDataTokens -Lookups $lookups -SignInDataLoaded $false
        $tokens | Should -Contain 'ActivationsData'
    }
    It 'Legacy fallback advertises CopilotData when the CopilotUsage lookup has rows (audit #8)' {
        $lookups = @{ Email = @{ a = 1 }; Teams = @{}; OneDrive = @{}; SharePoint = @{}; CopilotUsage = @{ a = 1 } }
        $tokens = Get-AvailableDataTokens -Lookups $lookups -SignInDataLoaded $false
        $tokens | Should -Contain 'CopilotData'
    }
    It 'Advertises PstnData when PstnDataLoaded is true (PR5)' {
        $lookups = @{ Email = @{ a = 1 }; Teams = @{}; OneDrive = @{}; SharePoint = @{} }
        $tokens = Get-AvailableDataTokens -Lookups $lookups -SignInDataLoaded $false -PstnDataLoaded $true
        $tokens | Should -Contain 'PstnData'
    }
    It 'Withholds PstnData when PstnDataLoaded is false or omitted (PR5)' {
        $lookups = @{ Email = @{ a = 1 }; Teams = @{}; OneDrive = @{}; SharePoint = @{} }
        (Get-AvailableDataTokens -Lookups $lookups -SignInDataLoaded $false -PstnDataLoaded $false) | Should -Not -Contain 'PstnData'
        (Get-AvailableDataTokens -Lookups $lookups -SignInDataLoaded $false) | Should -Not -Contain 'PstnData'
    }
    It 'Advertises SignInLogDetail when SignInLogLoaded is true' {
        $lookups = @{ Email = @{ a = 1 }; Teams = @{}; OneDrive = @{}; SharePoint = @{} }
        $tokens = Get-AvailableDataTokens -Lookups $lookups -SignInDataLoaded $false -SignInLogLoaded $true
        $tokens | Should -Contain 'SignInLogDetail'
    }
    It 'Withholds SignInLogDetail when SignInLogLoaded is false or omitted' {
        $lookups = @{ Email = @{ a = 1 }; Teams = @{}; OneDrive = @{}; SharePoint = @{} }
        (Get-AvailableDataTokens -Lookups $lookups -SignInDataLoaded $false -SignInLogLoaded $false) | Should -Not -Contain 'SignInLogDetail'
        (Get-AvailableDataTokens -Lookups $lookups -SignInDataLoaded $false) | Should -Not -Contain 'SignInLogDetail'
    }
}

Describe 'Get-AvailableDataTokens with ReportLoadStatus (T1 partial-report gate)' {
    # T1 fix: with per-report download status available, availability is decided per
    # DOWNLOAD, not per row count. A single failed core report (e.g. Email) withholds
    # ActivityData; a successfully downloaded but EMPTY report does not.
    BeforeAll {
        $script:allLoaded = @{
            emailActivity = $true; teamsActivity = $true
            oneDriveActivity = $true; sharePointActivity = $true
            activations = $true
        }
    }

    It 'Advertises ActivityData and ActivationsData when all reports downloaded' {
        $tokens = Get-AvailableDataTokens -Lookups @{} -SignInDataLoaded $true -ReportLoadStatus $script:allLoaded
        $tokens | Should -Contain 'ActivityData'
        $tokens | Should -Contain 'ActivationsData'
        $tokens | Should -Contain 'SignInData'
    }

    It 'Advertises ActivityData even when every lookup is EMPTY (quiet tenant is not missing data)' {
        $lookups = @{ Email = @{}; Teams = @{}; OneDrive = @{}; SharePoint = @{}; Activations = @{} }
        $tokens = Get-AvailableDataTokens -Lookups $lookups -SignInDataLoaded $false -ReportLoadStatus $script:allLoaded
        $tokens | Should -Contain 'ActivityData'
        $tokens | Should -Contain 'ActivationsData'
    }

    It 'Withholds ActivityData when one core report failed, even if other lookups have rows' {
        $status = $script:allLoaded.Clone(); $status['emailActivity'] = $false
        $lookups = @{ Email = @{}; Teams = @{ a = 1 }; OneDrive = @{ b = 1 }; SharePoint = @{} }
        $tokens = Get-AvailableDataTokens -Lookups $lookups -SignInDataLoaded $true -ReportLoadStatus $status
        $tokens | Should -Not -Contain 'ActivityData'
        $tokens | Should -Contain 'ActivationsData'
        $tokens | Should -Contain 'SignInData'
    }

    It 'Names the failed report in the withheld WARN' {
        Mock Write-Log {} -ModuleName Helpers
        $status = $script:allLoaded.Clone(); $status['emailActivity'] = $false
        Get-AvailableDataTokens -Lookups @{} -SignInDataLoaded $true -ReportLoadStatus $status | Out-Null
        Should -Invoke Write-Log -ModuleName Helpers -Times 1 -Exactly -ParameterFilter {
            $Level -eq 'WARN' -and $Message -like '*emailActivity*' -and $Message -like '*ActivityData withheld*'
        }
    }

    It 'Withholds only ActivationsData when the activations report failed' {
        $status = $script:allLoaded.Clone(); $status['activations'] = $false
        $tokens = Get-AvailableDataTokens -Lookups @{} -SignInDataLoaded $false -ReportLoadStatus $status
        $tokens | Should -Contain 'ActivityData'
        $tokens | Should -Not -Contain 'ActivationsData'
    }

    It 'Advertises PstnData alongside report-derived tokens when PstnDataLoaded is true (PR5)' {
        $tokens = Get-AvailableDataTokens -Lookups @{} -SignInDataLoaded $true -ReportLoadStatus $script:allLoaded -PstnDataLoaded $true
        $tokens | Should -Contain 'PstnData'
        $tokens | Should -Contain 'ActivityData'
    }

    It 'Advertises SignInLogDetail alongside report-derived tokens when SignInLogLoaded is true' {
        $tokens = Get-AvailableDataTokens -Lookups @{} -SignInDataLoaded $true -ReportLoadStatus $script:allLoaded -SignInLogLoaded $true
        $tokens | Should -Contain 'SignInLogDetail'
        $tokens | Should -Contain 'ActivityData'
    }

    It 'Withholds SignInLogDetail when SignInLogLoaded is false or omitted alongside ReportLoadStatus' {
        (Get-AvailableDataTokens -Lookups @{} -SignInDataLoaded $true -ReportLoadStatus $script:allLoaded -SignInLogLoaded $false) |
            Should -Not -Contain 'SignInLogDetail'
        (Get-AvailableDataTokens -Lookups @{} -SignInDataLoaded $true -ReportLoadStatus $script:allLoaded) |
            Should -Not -Contain 'SignInLogDetail'
    }

    It 'Logs a WARN when SignInLogDetail is withheld' {
        Mock Write-Log {} -ModuleName Helpers
        Get-AvailableDataTokens -Lookups @{} -SignInDataLoaded $true -ReportLoadStatus $script:allLoaded -SignInLogLoaded $false | Out-Null
        Should -Invoke Write-Log -ModuleName Helpers -Times 1 -Exactly -ParameterFilter {
            $Level -eq 'WARN' -and $Message -like '*SignInLogDetail withheld*'
        }
    }

    It 'Advertises CopilotData when the Copilot usage report downloaded (audit #8)' {
        $status = $script:allLoaded.Clone(); $status['copilotUsage'] = $true
        $tokens = Get-AvailableDataTokens -Lookups @{} -SignInDataLoaded $false -ReportLoadStatus $status
        $tokens | Should -Contain 'CopilotData'
    }

    It 'Withholds CopilotData when the Copilot usage report failed/absent (audit #8)' {
        $status = $script:allLoaded.Clone(); $status['copilotUsage'] = $false
        $tokens = Get-AvailableDataTokens -Lookups @{} -SignInDataLoaded $false -ReportLoadStatus $status
        $tokens | Should -Not -Contain 'CopilotData'
        # absent key is also treated as not-downloaded (allLoaded has no copilotUsage key)
        (Get-AvailableDataTokens -Lookups @{} -SignInDataLoaded $false -ReportLoadStatus $script:allLoaded) |
            Should -Not -Contain 'CopilotData'
    }

    It 'Treats a missing status key as a failed download (conservative)' {
        $status = @{ emailActivity = $true; teamsActivity = $true; oneDriveActivity = $true }
        # sharePointActivity and activations keys absent entirely
        $tokens = Get-AvailableDataTokens -Lookups @{} -SignInDataLoaded $false -ReportLoadStatus $status
        $tokens | Should -Not -Contain 'ActivityData'
        $tokens | Should -Not -Contain 'ActivationsData'
    }

    It 'Falls back to the legacy rows heuristic when status hashtable is empty' {
        $lookups = @{ Email = @{ a = 1 }; Teams = @{}; OneDrive = @{}; SharePoint = @{} }
        $tokens = Get-AvailableDataTokens -Lookups $lookups -SignInDataLoaded $false -ReportLoadStatus @{}
        $tokens | Should -Contain 'ActivityData'
    }

    It 'Returns a real [string[]] array round-trippable into the ScenarioEngine HashSet' {
        $tokens = Get-AvailableDataTokens -Lookups @{} -SignInDataLoaded $true -ReportLoadStatus $script:allLoaded
        $tokens -is [System.Array] | Should -BeTrue
        $tokens | Should -Not -Contain 'ActivityDataSignInData'
        $set = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($d in $tokens) { [void]$set.Add($d) }
        $set.Contains('ActivityData') | Should -BeTrue
        $set.Contains('ActivationsData') | Should -BeTrue
    }

    # RC2 (findings #71/#90): m365AppDetail and emailAppUsage are separately-downloaded
    # reports with their own ReportLoadStatus entries, but the 4-report ActivityData token
    # never covered them -- 205-ExchangeKiosk and 280-UsageObservations read
    # UsesDesktop/UsesWeb/UsesMobile/EmailClientsStr (sourced from these two reports) as if
    # ActivityData being present meant they were measured too. Two SEPARATE tokens (not one
    # combined flag) since they gate two independently-failing reports with non-overlapping
    # consumers -- a combined token would over-withhold one scenario whenever only the
    # other report failed. Neither is a DependsOn gate (mirrors CopilotData): the consuming
    # scenarios still fire, but hedge the specific claim that report backs.
    It 'Advertises M365AppUsageData when the m365AppDetail report downloaded' {
        $status = $script:allLoaded.Clone(); $status['m365AppDetail'] = $true
        $tokens = Get-AvailableDataTokens -Lookups @{} -SignInDataLoaded $false -ReportLoadStatus $status
        $tokens | Should -Contain 'M365AppUsageData'
    }

    It 'Withholds M365AppUsageData when the m365AppDetail report failed/absent' {
        $status = $script:allLoaded.Clone(); $status['m365AppDetail'] = $false
        $tokens = Get-AvailableDataTokens -Lookups @{} -SignInDataLoaded $false -ReportLoadStatus $status
        $tokens | Should -Not -Contain 'M365AppUsageData'
        (Get-AvailableDataTokens -Lookups @{} -SignInDataLoaded $false -ReportLoadStatus $script:allLoaded) |
            Should -Not -Contain 'M365AppUsageData'
    }

    It 'Advertises EmailAppUsageData when the emailAppUsage report downloaded' {
        $status = $script:allLoaded.Clone(); $status['emailAppUsage'] = $true
        $tokens = Get-AvailableDataTokens -Lookups @{} -SignInDataLoaded $false -ReportLoadStatus $status
        $tokens | Should -Contain 'EmailAppUsageData'
    }

    It 'Withholds EmailAppUsageData when the emailAppUsage report failed/absent' {
        $status = $script:allLoaded.Clone(); $status['emailAppUsage'] = $false
        $tokens = Get-AvailableDataTokens -Lookups @{} -SignInDataLoaded $false -ReportLoadStatus $status
        $tokens | Should -Not -Contain 'EmailAppUsageData'
        (Get-AvailableDataTokens -Lookups @{} -SignInDataLoaded $false -ReportLoadStatus $script:allLoaded) |
            Should -Not -Contain 'EmailAppUsageData'
    }

    It 'M365AppUsageData and EmailAppUsageData withhold independently (one failing does not withhold the other)' {
        $status = $script:allLoaded.Clone(); $status['m365AppDetail'] = $false; $status['emailAppUsage'] = $true
        $tokens = Get-AvailableDataTokens -Lookups @{} -SignInDataLoaded $false -ReportLoadStatus $status
        $tokens | Should -Not -Contain 'M365AppUsageData'
        $tokens | Should -Contain 'EmailAppUsageData'
    }

    It 'Legacy fallback (no ReportLoadStatus): infers M365AppUsageData/EmailAppUsageData from lookup row counts' {
        $lookups = @{ M365App = @{ a = 1 }; EmailApp = @{} }
        $tokens = Get-AvailableDataTokens -Lookups $lookups -SignInDataLoaded $false -ReportLoadStatus @{}
        $tokens | Should -Contain 'M365AppUsageData'
        $tokens | Should -Not -Contain 'EmailAppUsageData'
    }

    # BF-109: TeamsDeviceData is the third token of this shape (report-level, never a
    # DependsOn gate). It exists because UserContext's per-user 'TeamsDeviceUsage'
    # missing-data token answers a DIFFERENT question -- "does this user have a row" --
    # and 256-ExoOnlyDowngrade was suppressing on it, silencing ~60% of the reference
    # tenant. Only this token can tell a failed download from a user who is simply silent
    # in a report that was read. Consumed by 256 (hard suppression) and 090/091 (text hedge).
    It 'Advertises TeamsDeviceData when the teamsDeviceUsage report downloaded' {
        $status = $script:allLoaded.Clone(); $status['teamsDeviceUsage'] = $true
        $tokens = Get-AvailableDataTokens -Lookups @{} -SignInDataLoaded $false -ReportLoadStatus $status
        $tokens | Should -Contain 'TeamsDeviceData'
    }

    It 'Withholds TeamsDeviceData when the teamsDeviceUsage report failed/absent' {
        $status = $script:allLoaded.Clone(); $status['teamsDeviceUsage'] = $false
        $tokens = Get-AvailableDataTokens -Lookups @{} -SignInDataLoaded $false -ReportLoadStatus $status
        $tokens | Should -Not -Contain 'TeamsDeviceData'
        # absent key is also treated as not-downloaded (allLoaded has no teamsDeviceUsage key)
        (Get-AvailableDataTokens -Lookups @{} -SignInDataLoaded $false -ReportLoadStatus $script:allLoaded) |
            Should -Not -Contain 'TeamsDeviceData'
    }

    It 'Logs a WARN naming the consuming scenarios when TeamsDeviceData is withheld' {
        Mock Write-Log {} -ModuleName Helpers
        $status = $script:allLoaded.Clone(); $status['teamsDeviceUsage'] = $false
        Get-AvailableDataTokens -Lookups @{} -SignInDataLoaded $false -ReportLoadStatus $status | Out-Null
        Should -Invoke Write-Log -ModuleName Helpers -Times 1 -Exactly -ParameterFilter {
            $Level -eq 'WARN' -and $Message -like '*TeamsDeviceData withheld*' -and $Message -like '*256*' -and $Message -like '*090/091*'
        }
    }

    It 'TeamsDeviceData withholds independently of the other two report-level tokens' {
        $status = $script:allLoaded.Clone()
        $status['m365AppDetail'] = $true; $status['emailAppUsage'] = $true; $status['teamsDeviceUsage'] = $false
        $tokens = Get-AvailableDataTokens -Lookups @{} -SignInDataLoaded $false -ReportLoadStatus $status
        $tokens | Should -Contain 'M365AppUsageData'
        $tokens | Should -Contain 'EmailAppUsageData'
        $tokens | Should -Not -Contain 'TeamsDeviceData'
        # and the converse: only teamsDeviceUsage present
        $status2 = $script:allLoaded.Clone(); $status2['teamsDeviceUsage'] = $true
        $tokens2 = Get-AvailableDataTokens -Lookups @{} -SignInDataLoaded $false -ReportLoadStatus $status2
        $tokens2 | Should -Contain 'TeamsDeviceData'
        $tokens2 | Should -Not -Contain 'M365AppUsageData'
    }

    It 'Legacy fallback (no ReportLoadStatus): infers TeamsDeviceData from the TeamsDevice lookup row count' {
        # Build-ReportLookups keys the teamsDeviceUsage lookup 'TeamsDevice'
        # (GraphCollection.psm1) -- a wrong key here would make the legacy path silently
        # withhold the token for every caller that has no ReportLoadStatus.
        $tokens = Get-AvailableDataTokens -Lookups @{ TeamsDevice = @{ a = 1 } } -SignInDataLoaded $false -ReportLoadStatus @{}
        $tokens | Should -Contain 'TeamsDeviceData'
        (Get-AvailableDataTokens -Lookups @{ TeamsDevice = @{} } -SignInDataLoaded $false -ReportLoadStatus @{}) |
            Should -Not -Contain 'TeamsDeviceData'
    }
}

Describe 'Get-AvailableDataTokens -- PbiActivityData token (Task 3)' {
    # PbiActivityData comes from PbiActivityCollection.Get-PbiData (Power BI Admin
    # activity events + capacity/workspace inventory), NOT Get-GraphReports -- same
    # standalone-flag shape as PstnData/SignInLogDetail. Gates 176-PowerBiActivityRightsize;
    # 095/175 read its presence to stand down their SKU-only Power BI proxy paths.
    BeforeAll {
        $script:allLoaded = @{
            emailActivity = $true; teamsActivity = $true
            oneDriveActivity = $true; sharePointActivity = $true
            activations = $true
        }
    }

    It 'Advertises PbiActivityData when PbiActivityLoaded is true' {
        $tokens = Get-AvailableDataTokens -Lookups @{} -SignInDataLoaded $false -ReportLoadStatus $script:allLoaded -PbiActivityLoaded $true
        $tokens | Should -Contain 'PbiActivityData'
        # control: the new branch did not disturb the pre-existing report-derived token
        $tokens | Should -Contain 'ActivityData'
    }

    It 'Withholds PbiActivityData when PbiActivityLoaded is false' {
        $tokens = Get-AvailableDataTokens -Lookups @{} -SignInDataLoaded $false -ReportLoadStatus $script:allLoaded -PbiActivityLoaded $false
        $tokens | Should -Not -Contain 'PbiActivityData'
        $tokens | Should -Contain 'ActivityData'
    }

    It 'Withholds PbiActivityData when the parameter is omitted (default false)' {
        $tokens = Get-AvailableDataTokens -Lookups @{} -SignInDataLoaded $false -ReportLoadStatus $script:allLoaded
        $tokens | Should -Not -Contain 'PbiActivityData'
        $tokens | Should -Contain 'ActivityData'
    }

    It 'Logs a WARN naming PbiActivityData withheld when PbiActivityLoaded is false' {
        Mock Write-Log {} -ModuleName Helpers
        Get-AvailableDataTokens -Lookups @{} -SignInDataLoaded $false -ReportLoadStatus $script:allLoaded -PbiActivityLoaded $false | Out-Null
        Should -Invoke Write-Log -ModuleName Helpers -Times 1 -Exactly -ParameterFilter {
            $Level -eq 'WARN' -and $Message -like '*PbiActivityData withheld*'
        }
    }

    It 'Advertises PbiActivityData with NO report data at all -- the two tokens are independent' {
        # Every It above passes a fully-loaded ReportLoadStatus, so all of them would still
        # pass if PbiActivityData were (wrongly) gated on the report-derived ActivityData.
        # This is the positive half: the Power BI collector is a separate flag, and 176 must
        # be reachable on a tenant whose usage reports all failed.
        Mock Write-Log {} -ModuleName Helpers
        $tokens = Get-AvailableDataTokens -Lookups @{} -ReportLoadStatus @{} -PbiActivityLoaded $true
        $tokens | Should -Contain 'PbiActivityData'
        $tokens | Should -Not -Contain 'ActivityData' -Because 'no activity report downloaded -- the control that makes the line above non-vacuous'
    }

    It 'Does not log the PbiActivityData WARN when PbiActivityLoaded is true' {
        Mock Write-Log {} -ModuleName Helpers
        Get-AvailableDataTokens -Lookups @{} -SignInDataLoaded $false -ReportLoadStatus $script:allLoaded -PbiActivityLoaded $true | Out-Null
        Should -Invoke Write-Log -ModuleName Helpers -Times 0 -Exactly -ParameterFilter {
            $Level -eq 'WARN' -and $Message -like '*PbiActivityData*'
        }
    }
}

Describe 'Get-AvailableDataTokens -- AuditLogData' {
    # PR 1 of the audit-log collector. AuditLogData says that the Purview audit-log collection (AuditLogCollection.psm1) returned data. Like
    # PbiActivityData it comes from its own collector and not from Get-GraphReports, so it is a standalone flag; one scenario gates on it (283-PowerAppsActivityReview, since PR 4 of the lane).
    # UNLIKE its siblings, a caller that does not pass -AuditLogLoaded has said nothing about the audit log: it gets neither the token nor
    # a WARN, so its output is exactly what it was before the parameter existed. The Describes above call this function 55 times and none
    # passes the flag; 'Does not log the WARN when activity data is present' asserts zero WARNs for such a call.
    It 'emits AuditLogData when loaded and withholds it with one WARN when not' {
        $lookups = @{ Email = @{ a = 1 }; Teams = @{}; OneDrive = @{}; SharePoint = @{}; Activations = @{ a = 1 } }
        (Get-AvailableDataTokens -Lookups $lookups -SignInDataLoaded $true -SignInLogLoaded $true -PbiActivityLoaded $true -AuditLogLoaded $true) | Should -Contain 'AuditLogData'
        Mock Write-Log {} -ModuleName Helpers
        (Get-AvailableDataTokens -Lookups $lookups -SignInDataLoaded $true -SignInLogLoaded $true -PbiActivityLoaded $true -AuditLogLoaded $false) | Should -Not -Contain 'AuditLogData'
        Should -Invoke Write-Log -ModuleName Helpers -Times 1 -Exactly -ParameterFilter { $Level -eq 'WARN' -and $Message -like '*AuditLogData withheld*' }
    }
    It 'a caller that does not pass -AuditLogLoaded keeps its exact output on the legacy lookup path: the same tokens in the same order, no AuditLogData, no WARN' {
        Mock Write-Log {} -ModuleName Helpers
        $lookups = @{ Email = @{ a = 1 }; Teams = @{}; OneDrive = @{}; SharePoint = @{}; Activations = @{ a = 1 } }
        $tokens = Get-AvailableDataTokens -Lookups $lookups -SignInDataLoaded $true -SignInLogLoaded $true -PbiActivityLoaded $true
        @($tokens) | Should -Be @('ActivityData', 'ActivationsData', 'SignInData', 'PbiActivityData', 'SignInLogDetail')
        Should -Invoke Write-Log -ModuleName Helpers -Times 0 -Exactly -ParameterFilter { $Level -eq 'WARN' }
    }
    It 'a caller that does not pass -AuditLogLoaded keeps its exact output on the ReportLoadStatus path too' {
        Mock Write-Log {} -ModuleName Helpers
        $status = @{ emailActivity = $true; teamsActivity = $true; oneDriveActivity = $true; sharePointActivity = $true; activations = $true; copilotUsage = $true; m365AppDetail = $true; emailAppUsage = $true; teamsDeviceUsage = $true }
        $tokens = Get-AvailableDataTokens -Lookups @{} -SignInDataLoaded $true -ReportLoadStatus $status -PstnDataLoaded $true -SignInLogLoaded $true -PbiActivityLoaded $true
        @($tokens) | Should -Be @('ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData', 'SignInData', 'PstnData', 'PbiActivityData', 'SignInLogDetail')
        Should -Invoke Write-Log -ModuleName Helpers -Times 0 -Exactly -ParameterFilter { $Level -eq 'WARN' }
    }
    It 'the flag changes only its own token and its own WARN, beside seven other WARNs: <Name>' -ForEach @(
        @{ Name = 'omitted'; Pass = $null; ExpectToken = $false; ExpectWarns = 7; ExpectOwnWarns = 0 }
        @{ Name = 'passed true'; Pass = $true; ExpectToken = $true; ExpectWarns = 7; ExpectOwnWarns = 0 }
        @{ Name = 'passed false'; Pass = $false; ExpectToken = $false; ExpectWarns = 8; ExpectOwnWarns = 1 }
    ) {
        Mock Write-Log {} -ModuleName Helpers
        # One core report failed (1 WARN), the four report-level tokens are withheld (4), and neither -SignInLogLoaded nor
        # -PbiActivityLoaded is passed (2): seven WARNs that the audit-log flag must leave exactly as they are.
        $status = @{ emailActivity = $false; teamsActivity = $true; oneDriveActivity = $true; sharePointActivity = $true; activations = $true }
        $arguments = @{ Lookups = @{}; SignInDataLoaded = $true; ReportLoadStatus = $status }
        if ($null -ne $Pass) { $arguments['AuditLogLoaded'] = $Pass }
        # No @(...) around the call: the function returns ,[string[]] (the leading-comma idiom of its docstring) and a wrapper would nest it.
        $tokens = Get-AvailableDataTokens @arguments
        ($tokens -contains 'AuditLogData') | Should -Be $ExpectToken
        @($tokens | Where-Object { $_ -ne 'AuditLogData' }) | Should -Be @('ActivationsData', 'SignInData')
        Should -Invoke Write-Log -ModuleName Helpers -Times $ExpectWarns -Exactly -ParameterFilter { $Level -eq 'WARN' }
        Should -Invoke Write-Log -ModuleName Helpers -Times $ExpectOwnWarns -Exactly -ParameterFilter { $Level -eq 'WARN' -and $Message -like '*AuditLogData*' }
    }
    It 'AuditLogData as the only token is still a real string array, not a scalar' {
        $tokens = Get-AvailableDataTokens -Lookups @{} -SignInDataLoaded $false -ReportLoadStatus @{} -AuditLogLoaded $true
        $tokens -is [System.Array] | Should -BeTrue
        $tokens.Count | Should -Be 1
        $tokens[0] | Should -BeExactly 'AuditLogData'
    }
}

Describe 'Test-AuditLogAbsenceMeasurable' {
    # The fifth condition (PR 2, 2026-10-22) is the collector's confirmation list. The fixture confirms flow by default, so the four older conditions are each
    # falsified alone against a confirmed family; the fifth parameter falsifies the confirmation alone.
    BeforeAll { function script:New-AuditTenant([bool]$Ing, [bool]$Complete, [bool]$Observed, [bool]$Cov, [bool]$Confirmed = $true) { $tenant = @{ AuditLogLoaded = $true; AuditLogIngestionEnabled = $Ing; AuditLogCoverageConfirmed = $Cov; AuditLogWindowDays = 90; AuditLogFamilies = @{ flow = @{ Loaded = $true; Complete = $Complete; PipelineObserved = $Observed; DaysRead = 90; RecordCount = 5 } } }; if ($Confirmed) { $tenant['AuditLogConfirmedFamilies'] = [string[]]@('flow') }; $tenant } }
    It 'is true only when all five conditions hold' { Test-AuditLogAbsenceMeasurable -Family flow -Tenant (New-AuditTenant $true $true $true $true) | Should -BeTrue }
    It 'is false when <Which> is false alone' -ForEach @(@{ Which='ingestion'; T=@($false,$true,$true,$true,$true) }, @{ Which='complete'; T=@($true,$false,$true,$true,$true) }, @{ Which='observed'; T=@($true,$true,$false,$true,$true) }, @{ Which='coverage'; T=@($true,$true,$true,$false,$true) }, @{ Which='confirmation'; T=@($true,$true,$true,$true,$false) }) {
        Test-AuditLogAbsenceMeasurable -Family flow -Tenant (New-AuditTenant $T[0] $T[1] $T[2] $T[3] $T[4]) | Should -BeFalse
    }
    It 'a family that is not confirmed is never measurable, with every other condition met and the coverage switch on -- and its confirmed twin is (condition 5)' {
        Test-AuditLogAbsenceMeasurable -Family flow -Tenant (New-AuditTenant $true $true $true $true $true) | Should -BeTrue -Because 'CONTROL: the same tenant with flow confirmed'
        $cases = @(
            @{ Name = 'no list'; List = $null }, @{ Name = 'an empty list'; List = [string[]]@() }, @{ Name = 'another family only'; List = [string[]]@('powerapps', 'copilot') },
            @{ Name = 'a near miss'; List = [string[]]@('flo') }, @{ Name = 'the text flow'; List = 'flow' }, @{ Name = 'a table keyed by flow'; List = @{ flow = $true } },
            @{ Name = 'one entry that holds several names'; List = [string[]]@('flow, powerapps') })
        foreach ($case in $cases) {
            $tenant = New-AuditTenant $true $true $true $true $false
            if ($null -ne $case.List) { $tenant['AuditLogConfirmedFamilies'] = $case.List }
            $answer = Test-AuditLogAbsenceMeasurable -Family flow -Tenant $tenant
            $answer | Should -BeOfType ([bool])
            $answer | Should -BeFalse -Because "$($case.Name) does not confirm flow"
        }
    }
    It 'reads the confirmation case-insensitively and trimmed, like the helper it calls' {
        $tenant = New-AuditTenant $true $true $true $true $false
        $tenant['AuditLogConfirmedFamilies'] = [string[]]@(' FLOW ')
        Test-AuditLogAbsenceMeasurable -Family flow -Tenant $tenant | Should -BeTrue
    }
    It 'is false for a family the tenant does not carry and for a null tenant' {
        # Copilot is CONFIRMED here and absent from the family block, so the $false rests on the missing block alone. The fixture confirms flow only by default, and an
        # unconfirmed copilot would be refused by condition 5 BEFORE the block is read, so the not-carried path would never run. The CONTROL gives copilot its block.
        $notCarried = New-AuditTenant $true $true $true $true
        $notCarried['AuditLogConfirmedFamilies'] = [string[]]@('flow', 'copilot')
        $notCarried.AuditLogFamilies.ContainsKey('copilot') | Should -BeFalse -Because 'non-vacuity: the family block this It is about is missing'
        $answer = Test-AuditLogAbsenceMeasurable -Family copilot -Tenant $notCarried
        $answer | Should -BeOfType ([bool])
        $answer | Should -BeFalse -Because 'copilot is confirmed, so only the missing family block can make it false'
        $carried = New-AuditTenant $true $true $true $true
        $carried['AuditLogConfirmedFamilies'] = [string[]]@('flow', 'copilot')
        $carried.AuditLogFamilies['copilot'] = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90; RecordCount = 5 }
        Test-AuditLogAbsenceMeasurable -Family copilot -Tenant $carried | Should -BeTrue -Because 'CONTROL: the same tenant with the copilot block present measures copilot'
        Test-AuditLogAbsenceMeasurable -Family flow -Tenant $null | Should -BeFalse
    }
    It 'answers with a real [bool] on every path, so a falsy $null can never pass for false' {
        $whole = New-AuditTenant $true $true $true $true
        $confirmedNotCarried = New-AuditTenant $true $true $true $true
        $confirmedNotCarried['AuditLogConfirmedFamilies'] = [string[]]@('flow', 'copilot')
        foreach ($answer in @(
                (Test-AuditLogAbsenceMeasurable -Family flow -Tenant $whole),
                (Test-AuditLogAbsenceMeasurable -Family flow -Tenant (New-AuditTenant $false $true $true $true)),
                (Test-AuditLogAbsenceMeasurable -Family flow -Tenant (New-AuditTenant $true $false $true $true)),
                (Test-AuditLogAbsenceMeasurable -Family flow -Tenant (New-AuditTenant $true $true $false $true)),
                (Test-AuditLogAbsenceMeasurable -Family flow -Tenant (New-AuditTenant $true $true $true $false)),
                (Test-AuditLogAbsenceMeasurable -Family flow -Tenant (New-AuditTenant $true $true $true $true $false)),
                (Test-AuditLogAbsenceMeasurable -Family copilot -Tenant $whole),
                (Test-AuditLogAbsenceMeasurable -Family copilot -Tenant $confirmedNotCarried),
                (Test-AuditLogAbsenceMeasurable -Family '' -Tenant $whole),
                (Test-AuditLogAbsenceMeasurable -Family flow -Tenant $null),
                (Test-AuditLogAbsenceMeasurable -Family flow -Tenant @{}),
                (Test-AuditLogAbsenceMeasurable -Family flow -Tenant @{ AuditLogIngestionEnabled = $true; AuditLogCoverageConfirmed = $true }))) {
            $answer | Should -BeOfType ([bool])
        }
    }
    It 'reads each family on its own: one family can be measurable while another of the same tenant is not' {
        $tenant = @{ AuditLogLoaded = $true; AuditLogIngestionEnabled = $true; AuditLogCoverageConfirmed = $true; AuditLogConfirmedFamilies = [string[]]@('powerapps', 'flow', 'copilot'); AuditLogWindowDays = 90; AuditLogFamilies = @{
                powerapps = @{ Loaded = $true; Complete = $true; PipelineObserved = $false; DaysRead = 90 }
                flow      = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                copilot   = @{ Loaded = $true; Complete = $false; PipelineObserved = $true; DaysRead = 63 } } }
        Test-AuditLogAbsenceMeasurable -Family flow -Tenant $tenant | Should -BeTrue
        Test-AuditLogAbsenceMeasurable -Family powerapps -Tenant $tenant | Should -BeFalse -Because 'a family whose pipeline was never observed is not measurable, whatever the others read'
        Test-AuditLogAbsenceMeasurable -Family copilot -Tenant $tenant | Should -BeFalse -Because 'a family that was not read to its end is not measurable, whatever the others read'
    }
    It 'accepts only a real boolean true: <Field> = <Value> (the text True or False, the number 1 or nothing) confirms nothing' -ForEach @(
        @{ Field = 'AuditLogIngestionEnabled'; Value = 'True' }, @{ Field = 'AuditLogIngestionEnabled'; Value = 'False' }, @{ Field = 'AuditLogIngestionEnabled'; Value = 1 }, @{ Field = 'AuditLogIngestionEnabled'; Value = $null },
        @{ Field = 'AuditLogCoverageConfirmed'; Value = 'True' }, @{ Field = 'AuditLogCoverageConfirmed'; Value = 'False' }, @{ Field = 'AuditLogCoverageConfirmed'; Value = 1 }, @{ Field = 'AuditLogCoverageConfirmed'; Value = $null },
        @{ Field = 'Complete'; Value = 'False' }, @{ Field = 'Complete'; Value = 1 }, @{ Field = 'PipelineObserved'; Value = 'False' }, @{ Field = 'PipelineObserved'; Value = 1 }
    ) {
        $tenant = New-AuditTenant $true $true $true $true
        if ($Field -in @('Complete', 'PipelineObserved')) { $tenant.AuditLogFamilies.flow[$Field] = $Value } else { $tenant[$Field] = $Value }
        Test-AuditLogAbsenceMeasurable -Family flow -Tenant $tenant | Should -BeFalse -Because "$Field = '$Value' is not a boolean true"
    }
}

Describe 'Test-AuditLogFamilyConfirmed' {
    # Condition 5 of the absence predicate and the confirmation half of the eligibility rule (audit-log collector PR 2, 2026-10-22). The list is the TenantContext key
    # AuditLogConfirmedFamilies, the collector's confirmation list as the orchestrator threads it.
    It 'is true for a family on the list and false for a family that is not' {
        $tenant = @{ AuditLogConfirmedFamilies = [string[]]@('powerapps', 'flow') }
        Test-AuditLogFamilyConfirmed -Family powerapps -Tenant $tenant | Should -BeTrue
        Test-AuditLogFamilyConfirmed -Family flow -Tenant $tenant | Should -BeTrue
        Test-AuditLogFamilyConfirmed -Family copilot -Tenant $tenant | Should -BeFalse -Because 'another family on the list confirms nothing'
        Test-AuditLogFamilyConfirmed -Family flo -Tenant $tenant | Should -BeFalse -Because 'a prefix is not the family'
        Test-AuditLogFamilyConfirmed -Family sharepoint -Tenant $tenant | Should -BeFalse
    }
    It 'reads an entry of <Name> as flow, case-insensitively and after a Trim' -ForEach @(
        @{ Name = 'FLOW'; Entry = 'FLOW' }
        @{ Name = 'Flow'; Entry = 'Flow' }
        @{ Name = 'flow with leading blanks'; Entry = '   flow' }
        @{ Name = 'flow with trailing blanks'; Entry = 'flow   ' }
        @{ Name = 'flow between tabs'; Entry = "`tflow`t" }
        @{ Name = ' FLOW  (padded and upper case)'; Entry = ' FLOW  ' }
    ) {
        Test-AuditLogFamilyConfirmed -Family flow -Tenant @{ AuditLogConfirmedFamilies = [string[]]@($Entry) } | Should -BeTrue
    }
    It 'reads the family it is asked about without regard to case' {
        $tenant = @{ AuditLogConfirmedFamilies = [string[]]@('powerapps', 'flow') }
        Test-AuditLogFamilyConfirmed -Family 'PowerApps' -Tenant $tenant | Should -BeTrue
        Test-AuditLogFamilyConfirmed -Family 'FLOW' -Tenant $tenant | Should -BeTrue
        Test-AuditLogFamilyConfirmed -Family 'Copilot' -Tenant $tenant | Should -BeFalse
    }
    It 'is false when the list is <Name>: nothing is confirmed unless a list says so' -ForEach @(
        @{ Name = 'absent'; Tenant = @{ AuditLogLoaded = $true } }
        @{ Name = '$null'; Tenant = @{ AuditLogConfirmedFamilies = $null } }
        @{ Name = 'an empty array'; Tenant = @{ AuditLogConfirmedFamilies = [string[]]@() } }
        @{ Name = 'a text that names the family'; Tenant = @{ AuditLogConfirmedFamilies = 'flow' } }
        @{ Name = 'one text of several names'; Tenant = @{ AuditLogConfirmedFamilies = 'powerapps, flow, copilot' } }
        @{ Name = 'a table keyed by the family'; Tenant = @{ AuditLogConfirmedFamilies = @{ flow = $true } } }
        @{ Name = 'the boolean true'; Tenant = @{ AuditLogConfirmedFamilies = $true } }
        @{ Name = 'a number'; Tenant = @{ AuditLogConfirmedFamilies = 1 } }
        @{ Name = 'an array of numbers'; Tenant = @{ AuditLogConfirmedFamilies = @(1, 2, 3) } }
        @{ Name = 'a list of one entry that holds several names'; Tenant = @{ AuditLogConfirmedFamilies = [string[]]@('flow powerapps') } }
        @{ Name = 'a set (not a list)'; Tenant = @{ AuditLogConfirmedFamilies = [System.Collections.Generic.HashSet[string]]::new([string[]]@('flow')) } }
    ) {
        $answer = Test-AuditLogFamilyConfirmed -Family flow -Tenant $Tenant
        $answer | Should -BeOfType ([bool])
        $answer | Should -BeFalse
    }
    It 'skips an entry that is not text without losing a text entry beside it' {
        Test-AuditLogFamilyConfirmed -Family flow -Tenant @{ AuditLogConfirmedFamilies = @(1, $null, 'flow') } | Should -BeTrue
        Test-AuditLogFamilyConfirmed -Family flow -Tenant @{ AuditLogConfirmedFamilies = @(1, $null, @('flow')) } | Should -BeFalse -Because 'a list inside the list is not an entry'
    }
    It 'accepts the lists a run and a test can build: an array, a string array, a generic list and an ArrayList' {
        $generic = [System.Collections.Generic.List[string]]::new(); $generic.Add('flow')
        $arrayList = [System.Collections.ArrayList]::new(); [void]$arrayList.Add('flow')
        foreach ($list in @(@('flow'), [string[]]@('flow'), $generic, $arrayList, [object[]]@('powerapps', 'flow'))) {
            Test-AuditLogFamilyConfirmed -Family flow -Tenant @{ AuditLogConfirmedFamilies = $list } | Should -BeTrue -Because $list.GetType().Name
        }
    }
    It 'is false for a null tenant, a tenant that is not a table and a blank family -- never a throw' {
        $listed = @{ AuditLogConfirmedFamilies = [string[]]@('flow') }
        Test-AuditLogFamilyConfirmed -Family flow -Tenant $null | Should -BeFalse
        Test-AuditLogFamilyConfirmed -Family flow -Tenant 'AuditLogConfirmedFamilies' | Should -BeFalse
        Test-AuditLogFamilyConfirmed -Family flow -Tenant ([ordered]@{ AuditLogConfirmedFamilies = [string[]]@('flow') }) | Should -BeFalse -Because 'a tenant is a hashtable; anything else is read as no tenant'
        Test-AuditLogFamilyConfirmed -Family '' -Tenant $listed | Should -BeFalse
        Test-AuditLogFamilyConfirmed -Family '   ' -Tenant $listed | Should -BeFalse
        Test-AuditLogFamilyConfirmed -Family $null -Tenant $listed | Should -BeFalse
        Test-AuditLogFamilyConfirmed -Tenant $listed | Should -BeFalse
    }
    It 'answers with a real [bool] on every path, so a falsy $null can never pass for false' {
        $listed = @{ AuditLogConfirmedFamilies = [string[]]@('flow') }
        foreach ($answer in @(
                (Test-AuditLogFamilyConfirmed -Family flow -Tenant $listed),
                (Test-AuditLogFamilyConfirmed -Family copilot -Tenant $listed),
                (Test-AuditLogFamilyConfirmed -Family flow -Tenant @{}),
                (Test-AuditLogFamilyConfirmed -Family flow -Tenant $null),
                (Test-AuditLogFamilyConfirmed -Family '' -Tenant $listed),
                (Test-AuditLogFamilyConfirmed -Family flow -Tenant @{ AuditLogConfirmedFamilies = 'flow' }))) {
            $answer | Should -BeOfType ([bool])
        }
    }
    It 'is exported by Helpers together with the three consumers of the eligibility rule' {
        $exported = (Get-Module Helpers).ExportedFunctions.Keys
        foreach ($name in 'Test-AuditLogFamilyConfirmed', 'Test-AuditLogHumanUse', 'Get-AuditLogUseItem', 'Get-PowerPlatformUseClause') { $exported | Should -Contain $name }
        foreach ($name in 'Get-AuditLogEligiblePositives', 'Get-AuditLogPositiveCount', 'Get-AuditLogUsePhrase', 'Get-AuditLogFamilyFlag') { $exported | Should -Not -Contain $name -Because "$name is private" }
    }
}

Describe 'Set-AuditLogContextFields -- condition 5: a family that is not confirmed gets no measured zero, though the coverage switch is on' {
    BeforeAll {
        # The stamper writes into any object that has the fifteen properties (fourteen until the Copilot identity fix of 2026-10-24 added MicrosoftAgentInteractions, and the stamper THROWS on a
        # property its target lacks); a PSCustomObject stands in for the [UserContext] (this container has no using module).
        $script:c5Names = @('PpAppLaunches', 'PpAppsDistinct', 'PpAppLastLaunchUtc', 'PpFlowAuthoringEvents', 'PpAgentInteractions', 'PpAgentAuthoringEvents', 'MicrosoftAgentInteractions', 'CopilotInteractions', 'CopilotPrompts', 'CopilotDaysActive', 'CopilotLastInteractionUtc', 'CopilotHosts', 'CopilotGroundedInteractions', 'CopilotPluginsEnabled', 'CopilotOtherInteractions')
        $script:c5Counts = @('PpAppLaunches', 'PpAppsDistinct', 'PpFlowAuthoringEvents', 'PpAgentInteractions', 'PpAgentAuthoringEvents', 'MicrosoftAgentInteractions', 'CopilotInteractions', 'CopilotDaysActive', 'CopilotGroundedInteractions', 'CopilotPluginsEnabled', 'CopilotOtherInteractions')
        function script:New-C5Context { $context = [ordered]@{}; foreach ($name in $script:c5Names) { $context[$name] = '' }; [pscustomobject]$context }
        function script:New-C5Tenant($Confirmed, $AuditProfile = @{}) {
            $family = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90; RecordCount = 5 }
            $tenant = @{ AuditLogLoaded = $true; AuditLogIngestionEnabled = $true; AuditLogCoverageConfirmed = $true; AuditLogWindowDays = 90; AuditLogProfile = $AuditProfile; AuditLogFamilies = @{ powerapps = $family; flow = $family; copilot = $family } }
            if ($null -ne $Confirmed) { $tenant['AuditLogConfirmedFamilies'] = $Confirmed }
            $tenant
        }
        function script:Assert-C5Blank($Value, [string]$What) { $Value | Should -BeOfType ([string]) -Because "$What is unread, the empty text"; ([string]$Value).Length | Should -Be 0 -Because $What }
        function script:Assert-C5Zero($Value, [string]$What) { $Value | Should -BeOfType ([int]) -Because "$What is a measured zero, the number 0"; $Value | Should -Be 0 -Because $What }
    }
    It 'stamps no zero for an unconfirmed family even with the switch on and every family read completely: <Name>' -ForEach @(
        @{ Name = 'no list at all'; Case = 'absent' }
        @{ Name = 'an empty list'; Case = 'empty' }
        @{ Name = 'a list that names another product only'; Case = 'other' }
    ) {
        # Plain assignments: a switch or a function would unroll an empty array into nothing, and the empty list would read as no list at all.
        $confirmed = $null
        if ($Case -eq 'empty') { $confirmed = [string[]]@() }
        if ($Case -eq 'other') { $confirmed = [string[]]@('sharepoint') }
        $context = New-C5Context
        Set-AuditLogContextFields -Ctx $context -Upn 'u@contoso.com' -Tenant (New-C5Tenant $confirmed)
        foreach ($name in $script:c5Names) { Assert-C5Blank $context.$name "$name ($Name)" }
    }
    It 'CONTROL: the same tenant with all three families confirmed stamps the eleven measured zeros, and the prompt figure, the dates and the host list stay blank' {
        $context = New-C5Context
        Set-AuditLogContextFields -Ctx $context -Upn 'u@contoso.com' -Tenant (New-C5Tenant ([string[]]@('powerapps', 'flow', 'copilot')))
        foreach ($name in $script:c5Names) {
            if ($name -in $script:c5Counts) { Assert-C5Zero $context.$name $name } else { Assert-C5Blank $context.$name $name }
        }
    }
    It 'reads the list per family: with only <Only> confirmed, only its metrics are zeros' -ForEach @(
        @{ Only = 'powerapps'; Zeros = @('PpAppLaunches', 'PpAppsDistinct') }
        @{ Only = 'flow'; Zeros = @('PpFlowAuthoringEvents') }
        @{ Only = 'copilot'; Zeros = @('PpAgentInteractions', 'PpAgentAuthoringEvents', 'MicrosoftAgentInteractions', 'CopilotInteractions', 'CopilotDaysActive', 'CopilotGroundedInteractions', 'CopilotPluginsEnabled', 'CopilotOtherInteractions') }
    ) {
        $context = New-C5Context
        Set-AuditLogContextFields -Ctx $context -Upn 'u@contoso.com' -Tenant (New-C5Tenant ([string[]]@($Only)))
        foreach ($name in $script:c5Names) {
            if ($name -in $Zeros) { Assert-C5Zero $context.$name $name } else { Assert-C5Blank $context.$name $name }
        }
    }
    It 'still copies every positive of an unconfirmed family: the confirmation gates zeros, never observations (strict D1 keeps them on the context and in the CSV)' {
        $entry = @{ AppLaunches = 3; AppsDistinct = 1; AppLastLaunchUtc = '2026-10-10T08:30:15Z'; FlowAuthoringEvents = 2; AgentInteractions = 4; AgentAuthoringEvents = 1; CopilotInteractions = 5; CopilotDaysActive = 2; CopilotDaysVerified = $true }
        $context = New-C5Context
        Set-AuditLogContextFields -Ctx $context -Upn 'u@contoso.com' -Tenant (New-C5Tenant ([string[]]@()) @{ 'u@contoso.com' = $entry })
        foreach ($pair in @(@('PpAppLaunches', 3), @('PpAppsDistinct', 1), @('PpFlowAuthoringEvents', 2), @('PpAgentInteractions', 4), @('PpAgentAuthoringEvents', 1), @('CopilotInteractions', 5), @('CopilotDaysActive', 2))) {
            $context.($pair[0]) | Should -BeOfType ([int]) -Because $pair[0]
            $context.($pair[0]) | Should -Be $pair[1] -Because "$($pair[0]) is an observed positive and is copied whatever the list says"
        }
        $context.PpAppLastLaunchUtc | Should -BeExactly '2026-10-10T08:30:15Z'
        # The metrics the entry does not carry are zeros nobody may state: blank.
        Assert-C5Blank $context.CopilotGroundedInteractions 'CopilotGroundedInteractions (no entry value, family not confirmed)'
    }
}

Describe 'Get-AuditLogWindowPhrase' {
    BeforeAll { function script:New-AuditTenant([bool]$Ing, [bool]$Complete, [bool]$Observed, [bool]$Cov) { @{ AuditLogLoaded = $true; AuditLogIngestionEnabled = $Ing; AuditLogCoverageConfirmed = $Cov; AuditLogWindowDays = 90; AuditLogFamilies = @{ flow = @{ Loaded = $true; Complete = $Complete; PipelineObserved = $Observed; DaysRead = 90; RecordCount = 5 } } } } }
    It 'says "in the last 90 days" when the family read the whole window' { Get-AuditLogWindowPhrase -Family flow -Tenant (New-AuditTenant $true $true $true $true) | Should -Be 'in the last 90 days' }
    It 'says "in the 63 of the last 90 days the audit log covered" when it read less' { $t = New-AuditTenant $true $false $true $true; $t.AuditLogFamilies.flow.DaysRead = 63; Get-AuditLogWindowPhrase -Family flow -Tenant $t | Should -Be 'in the 63 of the last 90 days the audit log covered' }
    It 'says "observed in the collected portions of the last 90 days" for a partial positive' { $t = New-AuditTenant $true $false $true $true; $t.AuditLogFamilies.flow.DaysRead = 63; Get-AuditLogWindowPhrase -Family flow -Tenant $t -Partial | Should -Be 'observed in the collected portions of the last 90 days' }
    It 'reads the family it is asked for, not another one of the same tenant' {
        $tenant = New-AuditTenant $true $true $true $true
        $tenant.AuditLogFamilies['copilot'] = @{ Loaded = $true; Complete = $false; PipelineObserved = $true; DaysRead = 14; RecordCount = 3 }
        Get-AuditLogWindowPhrase -Family flow -Tenant $tenant | Should -BeExactly 'in the last 90 days'
        Get-AuditLogWindowPhrase -Family copilot -Tenant $tenant | Should -BeExactly 'in the 14 of the last 90 days the audit log covered'
    }
    It 'says "observed in ..." for a partial positive even when the family read the whole window, so a positive kept from a partial read is never worded as a full one' {
        Get-AuditLogWindowPhrase -Family flow -Tenant (New-AuditTenant $true $true $true $true) -Partial | Should -BeExactly 'observed in the collected portions of the last 90 days'
    }
    It 'counts a read at or above the window as the whole window' {
        $tenant = New-AuditTenant $true $true $true $true
        $tenant.AuditLogFamilies.flow.DaysRead = 120
        Get-AuditLogWindowPhrase -Family flow -Tenant $tenant | Should -BeExactly 'in the last 90 days'
    }
    It 'says "day" for a one-day window' {
        $tenant = New-AuditTenant $true $true $true $true
        $tenant.AuditLogWindowDays = 1; $tenant.AuditLogFamilies.flow.DaysRead = 1
        Get-AuditLogWindowPhrase -Family flow -Tenant $tenant | Should -BeExactly 'in the last 1 day'
    }
    It 'takes the generic phrase, never "in the 0 of the last ...", for a family that read no whole day: <Name>' -ForEach @(
        @{ Name = 'DaysRead 0'; DaysRead = 0 }
        @{ Name = 'DaysRead the text 0'; DaysRead = '0' }
        @{ Name = 'a negative DaysRead'; DaysRead = -3 }
    ) {
        # Nothing was read to its end, so there is no day count to quote: "in the 0 of the last 90 days the audit log covered" would say the log
        # covered nothing in the very sentence that quotes a figure from it. A positive kept from such a read still says what it is: observed in what was collected.
        $tenant = New-AuditTenant $true $false $true $true
        $tenant.AuditLogFamilies.flow.DaysRead = $DaysRead
        Get-AuditLogWindowPhrase -Family flow -Tenant $tenant | Should -BeExactly 'in the collected audit log window'
        Get-AuditLogWindowPhrase -Family flow -Tenant $tenant -Partial | Should -BeExactly 'observed in the collected audit log window'
    }
    It 'reads a family that read exactly one day of a longer window as a correct singular, whole read or partial' {
        $tenant = New-AuditTenant $true $false $true $true
        $tenant.AuditLogFamilies.flow.DaysRead = 1
        Get-AuditLogWindowPhrase -Family flow -Tenant $tenant | Should -BeExactly 'in the 1 day of the last 90 days the audit log covered'
        Get-AuditLogWindowPhrase -Family flow -Tenant $tenant -Partial | Should -BeExactly 'observed in the collected portions of the last 90 days'
        $tenant.AuditLogFamilies.flow.DaysRead = 2
        Get-AuditLogWindowPhrase -Family flow -Tenant $tenant | Should -BeExactly 'in the 2 of the last 90 days the audit log covered'
        $tenant.AuditLogWindowDays = 2; $tenant.AuditLogFamilies.flow.DaysRead = 1
        Get-AuditLogWindowPhrase -Family flow -Tenant $tenant | Should -BeExactly 'in the 1 day of the last 2 days the audit log covered'
    }
    It 'reads as plain English at every branch: no "0 of", no "1 days", no "the 1 of", no negative or doubled words' {
        # This text reaches customer cards. Every window x days-read x -Partial combination is rendered and held against the same few mistakes.
        $phrases = foreach ($window in 1, 2, 7, 90) {
            foreach ($daysRead in 0, 1, 2, ($window - 1), $window, ($window + 30), -1, $null, '', 'many') {
                foreach ($partial in $false, $true) {
                    $tenant = New-AuditTenant $true $false $true $true
                    $tenant.AuditLogWindowDays = $window; $tenant.AuditLogFamilies.flow.DaysRead = $daysRead
                    if ($partial) { Get-AuditLogWindowPhrase -Family flow -Tenant $tenant -Partial } else { Get-AuditLogWindowPhrase -Family flow -Tenant $tenant }
                }
            }
        }
        @($phrases).Count | Should -Be 80 -Because 'non-vacuity: 4 windows x 10 days-read values x 2 forms were rendered'
        foreach ($phrase in @($phrases | Sort-Object -Unique)) {
            $phrase | Should -Match '^(observed )?in the ' -Because $phrase
            $phrase | Should -Not -Match '\b0 of\b' -Because "$phrase names a count of nothing"
            $phrase | Should -Not -Match '\b1 days\b' -Because "$phrase pluralises one"
            $phrase | Should -Not -Match '\bthe 1 of\b' -Because "$phrase leaves the unit off a count of one"
            $phrase | Should -Not -Match '-\d' -Because "$phrase carries a negative number"
            $phrase | Should -Not -Match '\s{2,}|\bthe the\b|\bof of\b' -Because "$phrase doubles a word"
            $phrase | Should -Not -Match '\.\s*$' -Because "$phrase is a clause that the card's sentence continues, not a sentence of its own"
        }
    }
    It 'never invents a day count: an unknown family, a missing window or a missing read gives the generic phrase' {
        $generic = 'in the collected audit log window'
        Get-AuditLogWindowPhrase -Family copilot -Tenant (New-AuditTenant $true $true $true $true) | Should -BeExactly $generic
        Get-AuditLogWindowPhrase -Family flow -Tenant $null | Should -BeExactly $generic
        Get-AuditLogWindowPhrase -Family flow -Tenant @{} | Should -BeExactly $generic
        $noWindow = New-AuditTenant $true $true $true $true; $noWindow.AuditLogWindowDays = 0
        Get-AuditLogWindowPhrase -Family flow -Tenant $noWindow | Should -BeExactly $generic
        $textWindow = New-AuditTenant $true $true $true $true; $textWindow.AuditLogWindowDays = 'ninety'
        Get-AuditLogWindowPhrase -Family flow -Tenant $textWindow | Should -BeExactly $generic
        $noRead = New-AuditTenant $true $true $true $true; $noRead.AuditLogFamilies.flow.Remove('DaysRead')
        Get-AuditLogWindowPhrase -Family flow -Tenant $noRead | Should -BeExactly $generic
        Get-AuditLogWindowPhrase -Family copilot -Tenant (New-AuditTenant $true $true $true $true) -Partial | Should -BeExactly 'observed in the collected audit log window'
    }
    It 'writes the same text under another culture' {
        $saved = [System.Threading.Thread]::CurrentThread.CurrentCulture
        try {
            foreach ($cultureName in 'fa-IR', 'nl-NL', 'ar-SA') {
                [System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::new($cultureName)
                $tenant = New-AuditTenant $true $false $true $true; $tenant.AuditLogFamilies.flow.DaysRead = 63; $tenant.AuditLogWindowDays = 180
                Get-AuditLogWindowPhrase -Family flow -Tenant $tenant | Should -BeExactly 'in the 63 of the last 180 days the audit log covered' -Because $cultureName
            }
        } finally { [System.Threading.Thread]::CurrentThread.CurrentCulture = $saved }
    }
}

Describe 'Get-AuditLogDictionaryValue and Read-AuditLogEntryCount -- what a profile entry holds is read as it is (audit-log collector PR 1, 2026-10-19)' {
    BeforeAll {
        # Both functions are private to Helpers and are reached through the module. Each probe runs INSIDE the module and hands back plain facts: a value that crosses
        # a pipeline is unrolled again on the way out, which is the very thing under test.
        function script:Get-ReaderFacts {
            param($Dictionary, [string]$Key)
            & (Get-Module Helpers) {
                param($Dictionary, $Key)
                $value = Get-AuditLogDictionaryValue -Dictionary $Dictionary -Key $Key
                [pscustomobject]@{
                    IsNull = ($null -eq $value)
                    Type   = $(if ($null -eq $value) { '' } else { $value.GetType().Name })
                    Count  = $(if ($null -eq $value) { -1 } else { @($value).Count })
                }
            } $Dictionary $Key
        }
        function script:Get-CountFacts {
            param($Entry, [string]$Key)
            & (Get-Module Helpers) {
                param($Entry, $Key)
                $read = Read-AuditLogEntryCount -Entry $Entry -Key $Key
                [pscustomobject]@{ IsNull = ($null -eq $read.Number); Number = $read.Number; Unreadable = $read.Unreadable }
            } $Entry $Key
        }
    }
    It 'returns an empty list as an empty list, not as nothing: a key that holds a list is not a key that is missing' {
        $facts = Get-ReaderFacts @{ Launches = @() } 'Launches'
        $facts.IsNull | Should -BeFalse -Because 'the pipeline used to unroll @() into nothing, and the caller read that as a missing key'
        $facts.Type | Should -Be 'Object[]'
        $facts.Count | Should -Be 0
    }
    It 'returns a list of one value as a list, and every other value as the dictionary holds it: <Name>' -ForEach @(
        @{ Name = 'a list of one value'; Table = @{ Launches = @(5) }; IsNull = $false; Type = 'Object[]'; Count = 1 }
        @{ Name = 'zero'; Table = @{ Launches = 0 }; IsNull = $false; Type = 'Int32'; Count = 1 }
        @{ Name = 'the empty text'; Table = @{ Launches = '' }; IsNull = $false; Type = 'String'; Count = 1 }
        @{ Name = 'a table'; Table = @{ Launches = @{ a = 1 } }; IsNull = $false; Type = 'Hashtable'; Count = 1 }
    ) {
        $facts = Get-ReaderFacts $Table 'Launches'
        $facts.IsNull | Should -Be $IsNull
        $facts.Type | Should -Be $Type
        $facts.Count | Should -Be $Count
    }
    It 'returns nothing for a key that is not there, a key that holds $null, and anything that is not a dictionary: <Name>' -ForEach @(
        @{ Name = 'a missing key'; Table = @{ Other = 1 } }
        @{ Name = 'a key that holds $null'; Table = @{ Launches = $null } }
        @{ Name = 'text'; Table = 'Launches' }
        @{ Name = 'a list'; Table = @('Launches') }
    ) {
        $facts = Get-ReaderFacts $Table 'Launches'
        $facts.IsNull | Should -BeTrue
    }
    It 'reads a count entry: <Name>' -ForEach @(
        @{ Name = 'a missing key is nothing recorded'; Entry = @{}; Expect = $null; Unreadable = $false }
        @{ Name = 'a key that holds $null is nothing recorded'; Entry = @{ C = $null }; Expect = $null; Unreadable = $false }
        @{ Name = 'blank text is nothing recorded'; Entry = @{ C = '   ' }; Expect = $null; Unreadable = $false }
        @{ Name = 'zero'; Entry = @{ C = 0 }; Expect = 0; Unreadable = $false }
        @{ Name = 'a positive number'; Entry = @{ C = 7 }; Expect = 7; Unreadable = $false }
        @{ Name = 'a number as text'; Entry = @{ C = ' 7 ' }; Expect = 7; Unreadable = $false }
        @{ Name = 'a negative number is an unknown (counts are never negative)'; Entry = @{ C = -3 }; Expect = $null; Unreadable = $true }
        @{ Name = 'a negative number as text is an unknown'; Entry = @{ C = '-3' }; Expect = $null; Unreadable = $true }
        @{ Name = 'an empty list is there and cannot be read'; Entry = @{ C = @() }; Expect = $null; Unreadable = $true }
        @{ Name = 'a list of two values cannot be read'; Entry = @{ C = @(1, 2) }; Expect = $null; Unreadable = $true }
        @{ Name = 'text cannot be read'; Entry = @{ C = 'abc' }; Expect = $null; Unreadable = $true }
        @{ Name = 'a fraction cannot be read'; Entry = @{ C = 3.5 }; Expect = $null; Unreadable = $true }
    ) {
        $facts = Get-CountFacts $Entry 'C'
        $facts.Unreadable | Should -BeOfType ([bool])
        $facts.Unreadable | Should -Be $Unreadable
        if ($null -eq $Expect) { $facts.IsNull | Should -BeTrue -Because 'no number comes back' }
        else {
            $facts.Number | Should -BeOfType ([int])
            $facts.Number | Should -Be $Expect
        }
    }
}

Describe 'Test-HoldsCopilotLicence' {
    BeforeAll {
        $script:sd = @{ CopilotProductivitySkus = @('Microsoft_365_Copilot'); CopilotBusinessSkus = @('MICROSOFT_365_COPILOT_FOR_BUSINESS') }
        # The lists scenario 100 reads (its productivity and Business lists make a holder; its Studio and Security lists are excluded from the COPILOT residual).
        $script:sdAll = @{ CopilotProductivitySkus = @('Microsoft_365_Copilot', 'M365_Copilot'); CopilotBusinessSkus = @('Microsoft_365_Copilot_Business', 'MICROSOFT_365_COPILOT_FOR_BUSINESS'); CopilotStudioSkus = @('COPILOT_STUDIO'); CopilotSecuritySkus = @('MICROSOFT_SECURITY_COPILOT') }
        $script:scenario100Path = (Resolve-Path "$PSScriptRoot\..\scenarios\100-CopilotAdoption.ps1").Path
    }
    It 'is true for a productivity or business Copilot part number, zero-width stripped' {
        Test-HoldsCopilotLicence -SkuList @('SPE_E3','Microsoft_365_Copilot') -SkuData $script:sd | Should -BeTrue
        Test-HoldsCopilotLicence -SkuList @("MICROSOFT_365_COPILOT_FOR_BUSINESS$([char]0x200B)") -SkuData $script:sd | Should -BeTrue
    }
    It 'is false for a stack without one, for an empty list and for Copilot Studio alone' {
        Test-HoldsCopilotLicence -SkuList @('SPE_E3') -SkuData $script:sd | Should -BeFalse
        Test-HoldsCopilotLicence -SkuList @() -SkuData $script:sd | Should -BeFalse
        Test-HoldsCopilotLicence -SkuList @('COPILOT_STUDIO') -SkuData $script:sd | Should -BeFalse
    }
    It 'answers with a real [bool] on every path' {
        foreach ($answer in @(
                (Test-HoldsCopilotLicence -SkuList @('Microsoft_365_Copilot') -SkuData $script:sd),
                (Test-HoldsCopilotLicence -SkuList @('SPE_E3') -SkuData $script:sd),
                (Test-HoldsCopilotLicence -SkuList @() -SkuData $script:sd),
                (Test-HoldsCopilotLicence -SkuList $null -SkuData $script:sd),
                (Test-HoldsCopilotLicence -SkuList @('', $null, '  ') -SkuData $script:sd),
                (Test-HoldsCopilotLicence -SkuList @('Microsoft_365_Copilot') -SkuData @{}))) {
            $answer | Should -BeOfType ([bool])
        }
    }
    It 'matches without regard to case and when any one of several held part numbers is a Copilot licence' {
        Test-HoldsCopilotLicence -SkuList @('microsoft_365_copilot') -SkuData $script:sd | Should -BeTrue
        Test-HoldsCopilotLicence -SkuList @('SPE_E5', 'EXCHANGEENTERPRISE', 'microsoft_365_copilot_for_business') -SkuData $script:sd | Should -BeTrue
        Test-HoldsCopilotLicence -SkuList @("$([char]0xFEFF)Microsoft_365_Copilot ") -SkuData $script:sd | Should -BeTrue -Because 'a byte-order mark and padding are stripped like a zero-width space'
    }
    It 'counts a list member, and never the Studio, Security or Copilot for Sales licences: the exclusions of scenario 100''s COPILOT residual' {
        foreach ($spelling in 'Microsoft_365_Copilot', 'M365_Copilot', 'Microsoft_365_Copilot_Business', 'MICROSOFT_365_COPILOT_FOR_BUSINESS') {
            Test-HoldsCopilotLicence -SkuList @('SPE_E3', $spelling) -SkuData $script:sdAll | Should -BeTrue -Because "$spelling is on a list scenario 100 reads"
        }
        foreach ($spelling in 'COPILOT_STUDIO', 'MICROSOFT_SECURITY_COPILOT', 'Microsoft_Copilot_for_Sales') {
            Test-HoldsCopilotLicence -SkuList @('SPE_E3', $spelling) -SkuData $script:sdAll | Should -BeFalse -Because "$spelling is excluded from the residual"
            Test-HoldsCopilotLicence -SkuList @($spelling) -SkuData $script:sdAll | Should -BeFalse -Because "$spelling alone is no Microsoft 365 Copilot licence"
        }
    }
    It 'counts a Copilot-named part number on neither list, as scenario 100 does with its COPILOT residual: <Spelling>' -ForEach @(
        @{ Spelling = 'Microsoft_365_Copilot_EDU' }, @{ Spelling = 'microsoft_365_copilot_faculty' }, @{ Spelling = 'SOME_FUTURE_COPILOT_SPELLING' }, @{ Spelling = "Microsoft_365_Copilot_EDU$([char]0x200B)" }
    ) {
        Test-HoldsCopilotLicence -SkuList @('SPE_E3', $Spelling) -SkuData $script:sdAll | Should -BeTrue
        Test-HoldsCopilotLicence -SkuList @($Spelling) -SkuData @{} | Should -BeTrue -Because 'the residual needs no list at all'
    }
    It 'applies scenario 100''s own defaults for an exclusion list the catalogue lacks, and the catalogue''s list as it is when it has one' {
        foreach ($spelling in 'COPILOT_STUDIO', 'COPILOT_STUDIO_VIRAL', 'MICROSOFT_SECURITY_COPILOT', 'Microsoft_Copilot_for_Sales') {
            Test-HoldsCopilotLicence -SkuList @($spelling) -SkuData @{} | Should -BeFalse -Because "$spelling is excluded by default when the catalogue carries no list"
        }
        Test-HoldsCopilotLicence -SkuList @('COPILOT_STUDIO_VIRAL') -SkuData @{ CopilotStudioSkus = @('COPILOT_STUDIO') } | Should -BeTrue -Because 'a Studio list that is there is read as it is, and COPILOT_STUDIO_VIRAL is not on it'
        Test-HoldsCopilotLicence -SkuList @('MICROSOFT_SECURITY_COPILOT') -SkuData @{ CopilotSecuritySkus = @() } | Should -BeTrue -Because 'an empty Security list excludes nothing'
        Test-HoldsCopilotLicence -SkuList @('COPILOT_STUDIO') -SkuData @{ CopilotStudioSkus = $null } | Should -BeTrue -Because 'a Studio key that holds nothing excludes nothing'
        Test-HoldsCopilotLicence -SkuList @('SOMETHING_STUDIO_COPILOT') -SkuData @{ CopilotStudioSkus = @('something_studio_copilot') } | Should -BeFalse -Because 'the exclusion matches without regard to case'
        Test-HoldsCopilotLicence -SkuList @('Microsoft_Copilot_for_Sales') -SkuData @{ CopilotStudioSkus = @(); CopilotSecuritySkus = @() } | Should -BeFalse -Because 'Copilot for Sales is scenario-local in 100 and no catalogue key brings it back'
    }
    It 'does not count a COPILOT-named part number the audit does not assess (Test-SkuIsAssessable): a Dynamics 365 app licence or a tenant-level subscription' {
        Test-HoldsCopilotLicence -SkuList @('DYN365_COPILOT_TEST') -SkuData @{} | Should -BeFalse -Because 'a Dynamics 365 app part number is counted in spend and never assessed'
        Test-HoldsCopilotLicence -SkuList @('Dynamics_365_Copilot_Test') -SkuData @{} | Should -BeFalse
        Test-HoldsCopilotLicence -SkuList @('TENANT_COPILOT_CAPACITY') -SkuData @{ TenantLevelSkus = @('TENANT_COPILOT_CAPACITY') } | Should -BeFalse -Because 'a tenant-level subscription is never assigned to a person'
        # Controls: the same name is a holder where it is assessable, and an assessable Copilot beside a non-assessable one still counts.
        Test-HoldsCopilotLicence -SkuList @('TENANT_COPILOT_CAPACITY') -SkuData @{} | Should -BeTrue
        Test-HoldsCopilotLicence -SkuList @('DYN365_COPILOT_TEST', 'Microsoft_365_Copilot_EDU') -SkuData @{} | Should -BeTrue
    }
    It 'reads a list from any kind of dictionary, a key that is there as it is and a key that is not as the default (the private reader)' {
        # Test-HoldsCopilotLicence takes a [hashtable], so the other two kinds reach the reader only through the module-scope variable; it is exercised here
        # directly so that neither path is code nothing runs.
        $typed = [System.Collections.Generic.Dictionary[string, string[]]]::new(); $typed['K'] = [string[]]@('A', 'B'); $typed['EMPTY'] = $null
        $kinds = [ordered]@{
            'a hashtable'          = @{ K = @('A', 'B'); EMPTY = $null }
            'an ordered dictionary' = [ordered]@{ K = @('A', 'B'); EMPTY = $null }
            'a typed dictionary'   = $typed
        }
        foreach ($kind in $kinds.Keys) {
            $found = & (Get-Module Helpers) { param($catalogue) Get-CopilotCatalogueSet -Catalogue $catalogue -Key 'K' -Default @('D') } $kinds[$kind]
            @($found | Sort-Object) | Should -Be @('A', 'B') -Because "$kind holds the key"
            $absent = & (Get-Module Helpers) { param($catalogue) Get-CopilotCatalogueSet -Catalogue $catalogue -Key 'NOPE' -Default @('D') } $kinds[$kind]
            @($absent) | Should -Be @('D') -Because "$kind lacks the key, so the default applies"
            $empty = & (Get-Module Helpers) { param($catalogue) Get-CopilotCatalogueSet -Catalogue $catalogue -Key 'EMPTY' -Default @('D') } $kinds[$kind]
            @($empty).Count | Should -Be 0 -Because "$kind holds the key with nothing in it, which is read as it is and not as the default"
        }
    }
    It 'strips a zero-width space and a byte-order mark before every comparison: a listed spelling, an excluded spelling and the held part number alike' {
        # The COPILOT residual would count a Copilot-named spelling whether or not the strip worked, so the first group uses a listed spelling that does not
        # say Copilot: only the list, read through the strip, can make it a holder.
        $zwsp = [string][char]0x200B; $bom = [string][char]0xFEFF
        $custom = @{ CopilotProductivitySkus = @("LISTED_PRODUCT$zwsp"); CopilotBusinessSkus = @() }
        Test-HoldsCopilotLicence -SkuList @('LISTED_PRODUCT') -SkuData $custom | Should -BeTrue -Because 'a zero-width character in the CATALOGUE entry is stripped'
        Test-HoldsCopilotLicence -SkuList @("LISTED_PRODUCT$bom") -SkuData $custom | Should -BeTrue -Because 'a byte-order mark on the HELD spelling is stripped'
        Test-HoldsCopilotLicence -SkuList @("$zwsp LISTED_PRODUCT ") -SkuData $custom | Should -BeTrue -Because 'a zero-width character and padding together'
        # An excluded spelling that carries one is still excluded, and is not counted through the residual instead.
        foreach ($excluded in 'COPILOT_STUDIO', 'MICROSOFT_SECURITY_COPILOT', 'Microsoft_Copilot_for_Sales') {
            Test-HoldsCopilotLicence -SkuList @("$excluded$zwsp") -SkuData @{} | Should -BeFalse -Because "$excluded with a zero-width space is still excluded"
            Test-HoldsCopilotLicence -SkuList @("$bom$excluded") -SkuData @{} | Should -BeFalse -Because "$excluded behind a byte-order mark is still excluded"
        }
        # An exclusion entry of the catalogue that carries one still excludes.
        Test-HoldsCopilotLicence -SkuList @('SOME_COPILOT_X') -SkuData @{ CopilotStudioSkus = @("SOME_COPILOT_X$zwsp") } | Should -BeFalse -Because 'a zero-width character in a catalogue exclusion is stripped'
        Test-HoldsCopilotLicence -SkuList @('SOME_COPILOT_X') -SkuData @{ CopilotStudioSkus = @('SOME_OTHER') } | Should -BeTrue -Because 'control: without the exclusion it is a holder'
    }
    It 'keeps the residual''s exclusions in lockstep with scenario 100: the same lists, the same literals, the same test' {
        # The helper answers "does this account hold a Copilot licence" as scenario 100-CopilotAdoption does (100-CopilotAdoption.ps1, $hasCopilotAny).
        # Scenario 100 is not edited by this change and keeps its own copy of the exclusions, so this reads ITS text off disk and compares.
        $tokens = $null; $parseErrors = $null
        $scenarioAst = [System.Management.Automation.Language.Parser]::ParseFile($script:scenario100Path, [ref]$tokens, [ref]$parseErrors)
        @($parseErrors).Count | Should -Be 0
        $assignmentTo = {
            param([string]$VariableName)
            @($scenarioAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and $node.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and $node.Left.VariablePath.UserPath -eq $VariableName }, $true))
        }
        $stringsIn = { param($node) @($node.FindAll({ param($inner) $inner -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true) | ForEach-Object { [string]$_.Value }) }

        # The two lists the catalogue may carry: the key tested, and the default used when it is absent.
        $studio = & $assignmentTo 'copilotStudioSkus'; $security = & $assignmentTo 'copilotSecuritySkus'; $sales = & $assignmentTo 'dynamicsCopilotSkus'
        $studio.Count | Should -Be 1; $security.Count | Should -Be 1; $sales.Count | Should -Be 1
        $studio[0].Right | Should -BeOfType ([System.Management.Automation.Language.IfStatementAst]); $security[0].Right | Should -BeOfType ([System.Management.Automation.Language.IfStatementAst])
        $studio[0].Right.Clauses[0].Item1.Extent.Text | Should -Match "ContainsKey\('CopilotStudioSkus'\)"
        $security[0].Right.Clauses[0].Item1.Extent.Text | Should -Match "ContainsKey\('CopilotSecuritySkus'\)"
        $scenarioStudio = & $stringsIn $studio[0].Right.ElseClause
        $scenarioSecurity = & $stringsIn $security[0].Right.ElseClause
        $scenarioSales = & $stringsIn $sales[0].Right

        $helperDefaults = & (Get-Module Helpers) { $script:CopilotHolderDefaults }
        @($helperDefaults.Studio | Sort-Object) | Should -Be @($scenarioStudio | Sort-Object) -Because 'the Studio default'
        @($helperDefaults.Security | Sort-Object) | Should -Be @($scenarioSecurity | Sort-Object) -Because 'the Security default'
        @($helperDefaults.Sales | Sort-Object) | Should -Be @($scenarioSales | Sort-Object) -Because 'the Copilot for Sales list'
        @($scenarioStudio).Count | Should -BeGreaterThan 0; @($scenarioSecurity).Count | Should -BeGreaterThan 0; @($scenarioSales).Count | Should -BeGreaterThan 0

        # The holder lists: the same two catalogue keys, and a member of either is a holder.
        $normalised = { param([string]$text) ($text -replace '\s+', ' ').Trim() }
        & $normalised (& $assignmentTo 'copilotProductivitySkus')[0].Right.Extent.Text | Should -BeExactly '$tenant.SkuData.CopilotProductivitySkus'
        & $normalised (& $assignmentTo 'copilotBusinessSkus')[0].Right.Extent.Text | Should -BeExactly '$tenant.SkuData.CopilotBusinessSkus'
        & $normalised (& $assignmentTo 'hasCopilotProd')[0].Right.Extent.Text | Should -BeExactly '@($ctx.SkuList | Where-Object { $_ -in $copilotProductivitySkus }).Count -gt 0'
        & $normalised (& $assignmentTo 'hasCopilotBusiness')[0].Right.Extent.Text | Should -BeExactly '@($ctx.SkuList | Where-Object { $_ -in $copilotBusinessSkus }).Count -gt 0'

        # The residual itself, term by term: $hasCopilotAny is the two list tests or the residual, and the residual is a COPILOT match, assessable, and
        # in none of exactly these five lists. Any added, removed or changed term (an inline literal, another operator, another variable) is a difference.
        $flatten = {
            param($node, $operator)
            if ($node -is [System.Management.Automation.Language.BinaryExpressionAst] -and $node.Operator -eq $operator) { & $flatten $node.Left $operator; & $flatten $node.Right $operator }
            else { $node }
        }
        $any = & $assignmentTo 'hasCopilotAny'
        $any.Count | Should -Be 1
        $orNodes = @(& $flatten $any[0].Right.Expression ([System.Management.Automation.Language.TokenKind]::Or))
        $orNodes.Count | Should -Be 3 -Because 'hasCopilotProd, hasCopilotBusiness and the residual'
        & $normalised $orNodes[0].Extent.Text | Should -BeExactly '$hasCopilotProd'
        & $normalised $orNodes[1].Extent.Text | Should -BeExactly '$hasCopilotBusiness'
        $filters = @($orNodes[2].FindAll({ param($inner) $inner -is [System.Management.Automation.Language.ScriptBlockExpressionAst] }, $true))
        $filters.Count | Should -Be 1 -Because 'the residual is one Where-Object filter'
        $andNodes = @(& $flatten $filters[0].ScriptBlock.EndBlock.Statements[0].PipelineElements[0].Expression ([System.Management.Automation.Language.TokenKind]::And))
        $residualTerms = @($andNodes | ForEach-Object { & $normalised $_.Extent.Text } | Sort-Object)
        $expectedTerms = @('$_ -match ''COPILOT''', '(Test-SkuIsAssessable -Sku $_)', '$_ -notin $copilotStudioSkus', '$_ -notin $copilotSecuritySkus', '$_ -notin $dynamicsCopilotSkus', '$_ -notin $copilotBusinessSkus', '$_ -notin $copilotProductivitySkus' | Sort-Object)
        $residualTerms | Should -Be $expectedTerms -Because 'a term added to, removed from or changed in scenario 100''s residual must reach the helper, or the CSV and the scenario disagree about who holds Copilot'

        # Where scenario 100 USES $hasCopilotAny. Two decisions turn it into "scenario 100 assesses this account": the early return (an account that holds none of the five
        # kinds of Copilot licence is not assessed at all) and the gate that opens the productivity / Business Copilot pipeline. A term dropped from either leaves the helper,
        # and with it the CSV, counting a holder that scenario 100 never assesses, so both conditions are compared term by term. Each is FOUND by what it guards and not by
        # its own text, so a condition edited down is still found, and then fails the comparison (a locator that read the condition would find nothing and say only "0").
        $ifNodes = @($scenarioAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.IfStatementAst] }, $true))
        $gates = @($ifNodes | Where-Object {
                $firstStatement = @($_.Clauses[0].Item2.Statements)[0]
                $firstStatement -is [System.Management.Automation.Language.AssignmentStatementAst] -and $firstStatement.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and $firstStatement.Left.VariablePath.UserPath -eq 'copilotVariant'
            })
        $gates.Count | Should -Be 1 -Because 'one if opens the productivity / Business pipeline: the one whose body starts by choosing $copilotVariant'
        $gateTerms = @(& $flatten $gates[0].Clauses[0].Item1.PipelineElements[0].Expression ([System.Management.Automation.Language.TokenKind]::Or) | ForEach-Object { & $normalised $_.Extent.Text } | Sort-Object)
        $gateTerms | Should -Be @('$hasCopilotProd', '$hasCopilotBusiness', '$hasCopilotAny' | Sort-Object) -Because 'the gate admits a holder of the residual alone; one that drops $hasCopilotAny leaves the helper counting an account scenario 100 never assesses'
        $earlyReturns = @($ifNodes | Where-Object {
                $body = @($_.Clauses[0].Item2.Statements)
                $body.Count -eq 1 -and $body[0] -is [System.Management.Automation.Language.ReturnStatementAst] -and
                @($_.Clauses[0].Item1.FindAll({ param($inner) $inner -is [System.Management.Automation.Language.VariableExpressionAst] -and $inner.VariablePath.UserPath -eq 'hasCopilotProd' }, $true)).Count -gt 0
            })
        $earlyReturns.Count | Should -Be 1 -Because 'one if returns before anything is assessed: the lone return whose condition names $hasCopilotProd'
        $earlyTerms = @(& $flatten $earlyReturns[0].Clauses[0].Item1.PipelineElements[0].Expression ([System.Management.Automation.Language.TokenKind]::And) | ForEach-Object { & $normalised $_.Extent.Text } | Sort-Object)
        $earlyTerms | Should -Be @('-not $hasCopilotProd', '-not $hasCopilotBusiness', '-not $hasCopilotAny', '-not $hasCopilotSecurity', '-not $hasCopilotStudio' | Sort-Object) -Because 'the early return lets a holder of the residual alone through; one that drops -not $hasCopilotAny stops scenario 100 before it assesses an account the helper counts'

        # Behaviour, both ways: every literal scenario 100 excludes is not a holder here, and the same shape with a different name is.
        foreach ($literal in @($scenarioStudio) + @($scenarioSecurity) + @($scenarioSales)) {
            Test-HoldsCopilotLicence -SkuList @($literal) -SkuData @{} | Should -BeFalse -Because "$literal is excluded by scenario 100"
        }
        Test-HoldsCopilotLicence -SkuList @('Microsoft_365_Copilot_EDU') -SkuData @{} | Should -BeTrue -Because 'non-vacuity: a Copilot-named part number outside the exclusions is a holder'
    }
    It 'accepts the lists as a set or a list as well as an array' {
        # The first two answers are decided by the residual as well as the list (the name says Copilot); the last three use part numbers without the
        # word, so only list membership can make them holders.
        $asSet = @{ CopilotProductivitySkus = [System.Collections.Generic.HashSet[string]]::new([string[]]@('Microsoft_365_Copilot'), [StringComparer]::OrdinalIgnoreCase); CopilotBusinessSkus = [System.Collections.Generic.List[string]]::new() }
        Test-HoldsCopilotLicence -SkuList @('Microsoft_365_Copilot') -SkuData $asSet | Should -BeTrue
        Test-HoldsCopilotLicence -SkuList @('SPE_E3') -SkuData $asSet | Should -BeFalse
        $listed = @{ CopilotProductivitySkus = [System.Collections.Generic.HashSet[string]]::new([string[]]@('SOME_PRODUCT_WITHOUT_THE_WORD'), [StringComparer]::OrdinalIgnoreCase); CopilotBusinessSkus = [System.Collections.Generic.List[string]]@('ANOTHER_ONE') }
        Test-HoldsCopilotLicence -SkuList @('SOME_PRODUCT_WITHOUT_THE_WORD') -SkuData $listed | Should -BeTrue -Because 'a set is read as a list'
        Test-HoldsCopilotLicence -SkuList @('another_one') -SkuData $listed | Should -BeTrue -Because 'a list is read as a list, without regard to case'
        Test-HoldsCopilotLicence -SkuList @('SPE_E3') -SkuData $listed | Should -BeFalse
    }
    Context 'without -SkuData it reads the module-scope catalogue Initialize-SkuData loaded' {
        BeforeAll {
            $script:holderRepoRoot = (Resolve-Path "$PSScriptRoot\..").Path
            $script:holderSavedCatalogue = & (Get-Module Helpers) { $script:SkuData }
            Initialize-SkuData -ScriptRoot $script:holderRepoRoot -WarningAction SilentlyContinue | Out-Null
        }
        AfterAll {
            & (Get-Module Helpers) { param($saved) $script:SkuData = $saved } $script:holderSavedCatalogue
        }
        It 'is true for every spelling the real catalogue lists and false for the Studio and Security licences' {
            foreach ($spelling in 'Microsoft_365_Copilot', 'M365_Copilot', 'Microsoft_365_Copilot_Business', 'MICROSOFT_365_COPILOT_FOR_BUSINESS') {
                Test-HoldsCopilotLicence -SkuList @('SPE_E3', $spelling) | Should -BeTrue -Because $spelling
            }
            Test-HoldsCopilotLicence -SkuList @('SPE_E3', 'COPILOT_STUDIO') | Should -BeFalse
            Test-HoldsCopilotLicence -SkuList @('SPE_E3', 'MICROSOFT_SECURITY_COPILOT') | Should -BeFalse
            Test-HoldsCopilotLicence -SkuList @('SPE_E3', 'Microsoft_Copilot_for_Sales') | Should -BeFalse
            Test-HoldsCopilotLicence -SkuList @('SPE_E3') | Should -BeFalse
        }
        It 'counts a Copilot-named part number the real catalogue does not list, through the residual: Microsoft_365_Copilot_EDU' {
            Test-HoldsCopilotLicence -SkuList @('SPE_E3', 'Microsoft_365_Copilot_EDU') | Should -BeTrue
            Test-HoldsCopilotLicence -SkuList @('Microsoft_365_Copilot_EDU') | Should -BeTrue
        }
        It 'prefers a catalogue it is given to the module-scope one' {
            # SOMETHING_ELSE is on no list of the module-scope catalogue and matches no residual: only a catalogue that lists it can make it a holder.
            Test-HoldsCopilotLicence -SkuList @('SOMETHING_ELSE') | Should -BeFalse
            Test-HoldsCopilotLicence -SkuList @('SOMETHING_ELSE') -SkuData @{ CopilotProductivitySkus = @('SOMETHING_ELSE'); CopilotBusinessSkus = @() } | Should -BeTrue
            Test-HoldsCopilotLicence -SkuList @('SOMETHING_ELSE') -SkuData @{ CopilotProductivitySkus = @('Microsoft_365_Copilot'); CopilotBusinessSkus = @() } | Should -BeFalse
        }
        It 'reads a given catalogue as the whole truth: a list it lacks is empty (or scenario 100''s default), never the module-scope one just loaded' {
            # The BeforeAll above ran Initialize-SkuData, so the module-scope catalogue HOLDS the real lists whenever this Context runs, alone or not. A given
            # catalogue that lacked a list and fell back to it would answer from them. Preconditions first, so the probes below stay discriminating.
            $loaded = & (Get-Module Helpers) { $script:SkuData }
            @($loaded.CopilotProductivitySkus) | Should -Contain 'M365_Copilot' -Because 'precondition: the loaded catalogue lists M365_Copilot as a productivity licence'
            @($loaded.CopilotStudioSkus) | Should -Not -Contain 'COPILOT_STUDIO_VIRAL' -Because 'precondition: the loaded Studio list lacks the _VIRAL spelling scenario 100''s default names'
            # SPE_E3 is on no list anywhere and matches no residual.
            Test-HoldsCopilotLicence -SkuList @('SPE_E3') -SkuData @{} | Should -BeFalse
            Test-HoldsCopilotLicence -SkuList @('SPE_E3') -SkuData @{ CopilotProductivitySkus = $null; CopilotBusinessSkus = $null } | Should -BeFalse
            # Listed by the loaded catalogue, excluded as a Studio / Security licence by the given one (which lists nothing): a fall-back to the loaded lists says yes.
            Test-HoldsCopilotLicence -SkuList @('M365_Copilot') -SkuData @{ CopilotStudioSkus = @('M365_Copilot') } | Should -BeFalse
            Test-HoldsCopilotLicence -SkuList @('Microsoft_365_Copilot_Business') -SkuData @{ CopilotSecuritySkus = @('Microsoft_365_Copilot_Business') } | Should -BeFalse
            # The default for an absent Studio key names COPILOT_STUDIO_VIRAL; the loaded catalogue's own Studio list does not.
            Test-HoldsCopilotLicence -SkuList @('COPILOT_STUDIO_VIRAL') -SkuData @{} | Should -BeFalse
            # Control: the loaded catalogue itself answers the other way on the first probe. (The second one needs no control line: its precondition above
            # is the control, and pinning what the real catalogue does with the _VIRAL spelling would present scenario 100's reading of it as intended.)
            Test-HoldsCopilotLicence -SkuList @('M365_Copilot') | Should -BeTrue
        }
        It 'is false, not an error, when no catalogue was loaded at all' {
            & (Get-Module Helpers) { $script:SkuData = $null }
            try { Test-HoldsCopilotLicence -SkuList @('Microsoft_365_Copilot') | Should -BeFalse }
            finally { Initialize-SkuData -ScriptRoot $script:holderRepoRoot -WarningAction SilentlyContinue | Out-Null }
        }
    }
}

Describe 'Test-DisabledForRemoval' {
    It 'Returns true for each of 010''s license-removal tags' {
        foreach ($t in 'DISABLED_ACCOUNT', 'DISABLED_ACCOUNT_REVIEW', 'DISABLED_SHARED_MAILBOX', 'INACTIVE_HOLD') {
            Test-DisabledForRemoval @{ $t = @() } | Should -BeTrue -Because "$t removes the license"
        }
    }
    It 'Returns FALSE for SHARED_MAILBOX_HOLD (license retained for the hold -- add-on reclaims stay valid)' {
        Test-DisabledForRemoval @{ 'SHARED_MAILBOX_HOLD' = @() } | Should -BeFalse
    }
    It 'Returns false for empty or null priorResults' {
        Test-DisabledForRemoval @{} | Should -BeFalse
        Test-DisabledForRemoval $null | Should -BeFalse
    }
    It 'Returns false when only unrelated tags are present' {
        Test-DisabledForRemoval @{ 'DORMANT' = @(); 'PBI_PRO_WASTE' = @() } | Should -BeFalse
    }
}

Describe 'Test-ExoDataVerified (RC2 -- shared EXO-connection-state check)' {
    <#
    EXO-only fields (IsLitigationHold/ArchiveStatus/AutoExpandingArchive) are populated by
    SkuInventory.psm1 ONLY inside "if ($exoConnected)"; on a -SkipEXO run or a failed EXO
    connection they silently default to "not blocked" for every user. Multiple scenarios
    (120/190/255/130/050) independently read these fields without checking whether EXO was
    actually connected first. This helper is the single source of truth for that check,
    DRY'd from 010-DisabledAccount's own pre-existing inline idiom (back-compat default
    true when the key is absent, matching every existing $tenant fixture across the suite
    that predates this field).
    #>
    It 'Returns $true when ExoConnected key is absent (back-compat default for pre-existing fixtures)' {
        Test-ExoDataVerified -Tenant @{} | Should -BeTrue
    }
    It 'Returns $true when ExoConnected is explicitly $true' {
        Test-ExoDataVerified -Tenant @{ ExoConnected = $true } | Should -BeTrue
    }
    It 'Returns $false when ExoConnected is explicitly $false' {
        Test-ExoDataVerified -Tenant @{ ExoConnected = $false } | Should -BeFalse
    }
    It 'Returns $true for a null tenant (defensive default, matches other Helpers guards)' {
        Test-ExoDataVerified -Tenant $null | Should -BeTrue
    }

    <#
    B4a (cubic PR #93 follow-up): ExoConnected alone doesn't prove the mailbox sweep
    actually populated anything -- a run where EXO connected but the sweep returned
    nothing (partial failure) must not read as verified. ExoDataPopulated is stamped
    by the orchestrator from LkpMailboxType.Count -gt 0; same absent-key back-compat
    idiom as ExoConnected itself.
    #>
    It 'Returns $true when ExoConnected and ExoDataPopulated are both explicitly $true' {
        Test-ExoDataVerified -Tenant @{ ExoConnected = $true; ExoDataPopulated = $true } | Should -BeTrue
    }
    It 'Returns $false when ExoConnected is $true but ExoDataPopulated is explicitly $false (connected but the mailbox sweep returned nothing)' {
        Test-ExoDataVerified -Tenant @{ ExoConnected = $true; ExoDataPopulated = $false } | Should -BeFalse
    }
    It 'Returns $true when ExoConnected is $true and ExoDataPopulated key is absent (back-compat default for pre-existing fixtures)' {
        Test-ExoDataVerified -Tenant @{ ExoConnected = $true } | Should -BeTrue
    }
    It 'Returns $false when ExoConnected is $false regardless of ExoDataPopulated' {
        Test-ExoDataVerified -Tenant @{ ExoConnected = $false; ExoDataPopulated = $true } | Should -BeFalse
    }

    <#
    PER-USER DEPTH (Bruno decision 2026-07-26, from the SOA People hybrid run).
    ExoDataPopulated is a bare `LkpMailboxType.Count -gt 0` emptiness test, so a hybrid
    tenant whose sweep returned 69 mailboxes against 1,057 paying users was stamped
    "verified" for EVERY user -- including the 988 with no mailbox record at all, whose
    IsLitigationHold is a ContainsKey default of $false (UserContext.psm1:341), not an
    observation. 150 removal-class findings worth EUR 16,086.84 rested on that default.

    The tenant-level bool cannot express "non-empty but 6.5% covered", so the real gate is
    per user: this user had no mailbox record, AND we had reason to expect one. The second
    half reuses Test-HasMailboxEvidence so an identity-only account (no mailbox to hold
    anything) stays silent instead of collecting a meaningless caveat.
    #>
    It 'Returns $false for an Exchange-entitled user with NO mailbox record, even on a populated tenant' {
        $tenant = @{ ExoConnected = $true; ExoDataPopulated = $true }
        $ctx    = @{ MailboxType = ''; EffectiveSkuSet = @('EXCHANGE_S_STANDARD') }
        Test-ExoDataVerified -Tenant $tenant -Ctx $ctx | Should -BeFalse
    }
    It 'Returns $false for a user with mailbox USAGE evidence but no mailbox record' {
        $tenant = @{ ExoConnected = $true; ExoDataPopulated = $true }
        $ctx    = @{ MailboxType = ''; EmailTotal = 42 }
        Test-ExoDataVerified -Tenant $tenant -Ctx $ctx | Should -BeFalse
    }
    It 'Returns $true for a user who DOES have a mailbox record (genuinely swept)' {
        $tenant = @{ ExoConnected = $true; ExoDataPopulated = $true }
        $ctx    = @{ MailboxType = 'UserMailbox'; EffectiveSkuSet = @('EXCHANGE_S_STANDARD') }
        Test-ExoDataVerified -Tenant $tenant -Ctx $ctx | Should -BeTrue
    }
    It 'Returns $true for an identity-only user with no mailbox record and no mailbox evidence (nothing to verify)' {
        $tenant = @{ ExoConnected = $true; ExoDataPopulated = $true }
        $ctx    = @{ MailboxType = ''; EffectiveSkuSet = @('AAD_PREMIUM') }
        Test-ExoDataVerified -Tenant $tenant -Ctx $ctx | Should -BeTrue
    }
    It 'Still returns $false on a disconnected tenant regardless of the user having a mailbox record' {
        $tenant = @{ ExoConnected = $false; ExoDataPopulated = $true }
        $ctx    = @{ MailboxType = 'UserMailbox' }
        Test-ExoDataVerified -Tenant $tenant -Ctx $ctx | Should -BeFalse
    }
    It 'Is unchanged when -Ctx is omitted (every pre-existing call site and fixture)' {
        Test-ExoDataVerified -Tenant @{ ExoConnected = $true;  ExoDataPopulated = $true }  | Should -BeTrue
        Test-ExoDataVerified -Tenant @{ ExoConnected = $true;  ExoDataPopulated = $false } | Should -BeFalse
        Test-ExoDataVerified -Tenant @{ ExoConnected = $true }                             | Should -BeTrue
        Test-ExoDataVerified -Tenant @{ ExoConnected = $false }                            | Should -BeFalse
        Test-ExoDataVerified -Tenant $null                                                 | Should -BeTrue
    }
    It 'Treats a whitespace-only MailboxType as no record' {
        $tenant = @{ ExoConnected = $true; ExoDataPopulated = $true }
        $ctx    = @{ MailboxType = '   '; EffectiveSkuSet = @('EXCHANGE_S_STANDARD') }
        Test-ExoDataVerified -Tenant $tenant -Ctx $ctx | Should -BeFalse
    }
}

Describe 'Get-HoldDisclosure honours the per-user EXO depth gate (hybrid-tenant blind spot)' {
    <#
    The precise check was sitting behind the imprecise one: Get-HoldDisclosure already gates
    its unverified state on Test-HasMailboxEvidence, which WOULD have caught these accounts
    (132 of the 150 hold Office 365 E1 or Business Standard) -- but that state was
    unreachable, because the tenant-level Test-ExoDataVerified had already returned $true.
    #>
    It 'Fires the unverified NOTE for an Exchange-entitled user with no mailbox record on a populated tenant' {
        $tenant = @{ ExoConnected = $true; ExoDataPopulated = $true }
        $ctx    = @{ IsLitigationHold = $false; MailboxType = ''; EffectiveSkuSet = @('EXCHANGE_S_STANDARD') }
        $result = Get-HoldDisclosure -Ctx $ctx -Tenant $tenant
        $result.Demote | Should -BeTrue
        $result.Suffix | Should -BeLike '*could not be verified*'
    }
    It 'Does NOT claim Exchange Online went uncollected when it was collected but missed this mailbox' {
        # False-provenance class (cubic PR #108 P1 / PR #102's cause-neutral sweep): on a
        # hybrid tenant EXO IS connected and the sweep DOES return data -- just not for the
        # on-premises mailboxes. A note blaming "Exchange Online data was not collected this
        # run" is simply untrue there, and points the reader at the wrong thing to go fix.
        $tenant = @{ ExoConnected = $true; ExoDataPopulated = $true }
        $ctx    = @{ IsLitigationHold = $false; MailboxType = ''; EffectiveSkuSet = @('EXCHANGE_S_STANDARD') }
        $result = Get-HoldDisclosure -Ctx $ctx -Tenant $tenant
        $result.Suffix | Should -Not -BeLike '*was not collected*'
        $result.Suffix | Should -Not -BeLike '*was not connected*'
        $result.Suffix | Should -BeLike '*not available for this account*'
    }
    It 'Stays silent for an identity-only user with no mailbox record (no hold question to ask)' {
        $tenant = @{ ExoConnected = $true; ExoDataPopulated = $true }
        $ctx    = @{ IsLitigationHold = $false; MailboxType = ''; EffectiveSkuSet = @('AAD_PREMIUM') }
        $result = Get-HoldDisclosure -Ctx $ctx -Tenant $tenant
        $result.Demote | Should -BeFalse
        $result.Suffix | Should -Be ''
    }
    It 'Still reports a CONFIRMED hold as confirmed, not as unverified, when the user was swept' {
        $tenant = @{ ExoConnected = $true; ExoDataPopulated = $true }
        $ctx    = @{ IsLitigationHold = $true; MailboxType = 'UserMailbox' }
        $result = Get-HoldDisclosure -Ctx $ctx -Tenant $tenant
        $result.Demote | Should -BeTrue
        $result.Suffix | Should -BeLike '*CAUTION*litigation hold*'
    }
}

Describe 'Get-HoldDisclosure (deep-review Task 3 -- single source of truth for Tier-1 hold safety disclosure)' {
    <#
    Single shared helper for the hold-safety disclosure appended to Tier-1 full-removal
    recs (030-NeverSignedIn's flat branch, 040-Dormant's Tier-1 sub-tags, 050-NoActivity's
    flat-removal branch). Three states, checked in order: EXO never connected this run
    (litigation-hold status itself is unmeasured -- can't even ask the hold question) wins
    over a confirmed hold (both demote and warn, but the wording differs -- unmeasured vs.
    confirmed-positive) which wins over the clean case (no suffix, no demotion).
    #>
    It 'Returns no suffix and no demotion when EXO is verified and there is no hold (clean case)' {
        $ctx = @{ IsLitigationHold = $false }
        $tenant = @{ ExoConnected = $true }
        $result = Get-HoldDisclosure -Ctx $ctx -Tenant $tenant
        $result.Suffix | Should -Be ''
        $result.Demote | Should -BeFalse
    }
    It 'Returns the CAUTION suffix and demotes when EXO is verified and the mailbox IS on litigation hold' {
        $ctx = @{ IsLitigationHold = $true }
        $tenant = @{ ExoConnected = $true }
        $result = Get-HoldDisclosure -Ctx $ctx -Tenant $tenant
        $result.Suffix | Should -BeLike '*CAUTION*'
        $result.Suffix | Should -BeLike '*litigation hold*'
        $result.Suffix | Should -BeLike '*30-day grace period*'
        $result.Demote | Should -BeTrue
    }
    It 'Returns the NOTE suffix and demotes when Exchange Online was not connected this run and mailbox evidence exists' {
        # adversarial review item 3 (2026-07-19): the unverified-EXO NOTE is only meaningful
        # when there is Graph-sourced evidence a real mailbox exists -- MailboxSizeMB here.
        $ctx = @{ IsLitigationHold = $false; MailboxSizeMB = 500 }
        $tenant = @{ ExoConnected = $false }
        $result = Get-HoldDisclosure -Ctx $ctx -Tenant $tenant
        $result.Suffix | Should -BeLike '*NOTE*'
        $result.Suffix | Should -BeLike '*Exchange Online mailbox data is not available for this account*'
        $result.Suffix | Should -Not -BeLike '*CAUTION*'
        $result.Demote | Should -BeTrue
    }
    It 'The unverified-EXO NOTE takes precedence over a stale IsLitigationHold=true default when EXO was not connected (with mailbox evidence)' {
        # On a -SkipEXO run, UserContext defaults IsLitigationHold to false anyway, but this
        # pins the precedence explicitly: the unverified state must win regardless of what
        # the (unmeasured, so untrustworthy) field happens to hold.
        $ctx = @{ IsLitigationHold = $true; MailboxSizeMB = 500 }
        $tenant = @{ ExoConnected = $false }
        $result = Get-HoldDisclosure -Ctx $ctx -Tenant $tenant
        $result.Suffix | Should -BeLike '*NOTE*'
        $result.Suffix | Should -Not -BeLike '*CAUTION*'
        $result.Demote | Should -BeTrue
    }
    It 'Defaults to verified (clean-case eligible) when the tenant fixture predates ExoConnected (back-compat)' {
        $ctx = @{ IsLitigationHold = $false }
        $result = Get-HoldDisclosure -Ctx $ctx -Tenant @{}
        $result.Suffix | Should -Be ''
        $result.Demote | Should -BeFalse
    }

    # adversarial review item 3 (2026-07-19): a litigation-hold disclosure is meaningless for
    # an account with no mailbox at all (e.g. an identity-only Entra P1 holder) -- the
    # unverified-EXO NOTE must stay silent unless some Graph-sourced signal (independent of
    # Exchange Online connectivity) shows a real mailbox is in play.
    Context 'Mailbox-evidence gate on the EXO-unverified state' {
        It 'Returns the no-op state (no suffix, no demotion) when EXO is unverified and there is no mailbox evidence at all' {
            $ctx = @{ IsLitigationHold = $false }
            $tenant = @{ ExoConnected = $false }
            $result = Get-HoldDisclosure -Ctx $ctx -Tenant $tenant
            $result.Suffix | Should -Be ''
            $result.Demote | Should -BeFalse
        }
        It 'MailboxSizeMB alone is sufficient evidence to fire the NOTE' {
            $ctx = @{ IsLitigationHold = $false; MailboxSizeMB = 10 }
            $tenant = @{ ExoConnected = $false }
            (Get-HoldDisclosure -Ctx $ctx -Tenant $tenant).Suffix | Should -BeLike '*NOTE*'
        }
        It 'EmailTotal alone is sufficient evidence to fire the NOTE' {
            $ctx = @{ IsLitigationHold = $false; EmailTotal = 5 }
            $tenant = @{ ExoConnected = $false }
            (Get-HoldDisclosure -Ctx $ctx -Tenant $tenant).Suffix | Should -BeLike '*NOTE*'
        }
        It 'EmailRead alone is sufficient evidence to fire the NOTE' {
            $ctx = @{ IsLitigationHold = $false; EmailRead = 3 }
            $tenant = @{ ExoConnected = $false }
            (Get-HoldDisclosure -Ctx $ctx -Tenant $tenant).Suffix | Should -BeLike '*NOTE*'
        }
        It 'HasArchiveMailbox alone is sufficient evidence to fire the NOTE' {
            $ctx = @{ IsLitigationHold = $false; HasArchiveMailbox = $true }
            $tenant = @{ ExoConnected = $false }
            (Get-HoldDisclosure -Ctx $ctx -Tenant $tenant).Suffix | Should -BeLike '*NOTE*'
        }
        It 'IsSharedMailbox alone is sufficient evidence to fire the NOTE' {
            $ctx = @{ IsLitigationHold = $false; IsSharedMailbox = $true }
            $tenant = @{ ExoConnected = $false }
            (Get-HoldDisclosure -Ctx $ctx -Tenant $tenant).Suffix | Should -BeLike '*NOTE*'
        }
        It 'A confirmed litigation hold (EXO verified) is unaffected by the evidence gate -- CAUTION still fires with zero mailbox-evidence fields set' {
            $ctx = @{ IsLitigationHold = $true }
            $tenant = @{ ExoConnected = $true }
            $result = Get-HoldDisclosure -Ctx $ctx -Tenant $tenant
            $result.Suffix | Should -BeLike '*CAUTION*'
            $result.Demote | Should -BeTrue
        }
    }

    # Fix wave 2 (2026-07-25): formatRecBody (M365-Heatmap.ps1 / M365-RemediationPlan.ps1
    # KEEP-IN-SYNC twin) classifies a split SENTENCE as a NOTE/CAUTION/IMPORTANT callout
    # only when THAT sentence itself carries the token, and callouts always render AFTER
    # every plain bullet regardless of source order (deliberate, unchanged by this fix).
    # Both Suffix strings used to span more than one sentence -- only the token-carrying
    # first sentence became the callout, and every later sentence ("If either applies...",
    # "Removing the license starts...", "Resolve the hold question...") lost the token and
    # rendered as a dangling continuation bullet ABOVE its own callout. Fixed by removing
    # the internal `[.!?]\s+[A-Z0-9]` boundary from each Suffix so it renders as ONE
    # self-contained callout.
    Context 'Fix wave 2 -- Suffix renders as one self-contained callout (dangling-reference fix)' {
        It 'The CAUTION suffix has no internal sentence boundary' {
            $ctx = @{ IsLitigationHold = $true }
            $tenant = @{ ExoConnected = $true }
            $suffix = (Get-HoldDisclosure -Ctx $ctx -Tenant $tenant).Suffix
            $suffix | Should -Not -Match '[.!?]\s+[A-Z0-9]'
        }
        It 'The CAUTION suffix keeps every fact: litigation hold, 30-day grace period, permanent deletion, Inactive Mailbox conversion on a qualifying plan, resolve the hold question' {
            $ctx = @{ IsLitigationHold = $true }
            $tenant = @{ ExoConnected = $true }
            $suffix = (Get-HoldDisclosure -Ctx $ctx -Tenant $tenant).Suffix
            $suffix | Should -Match 'this mailbox is on litigation hold'
            $suffix | Should -Match '30-day grace period'
            $suffix | Should -Match 'permanent deletion'
            $suffix | Should -Match 'Inactive Mailbox conversion on a qualifying plan'
            $suffix | Should -Match 'resolve the hold question before reclaiming'
        }
        It 'The unverified-EXO NOTE suffix has no internal sentence boundary' {
            $ctx = @{ IsLitigationHold = $false; MailboxSizeMB = 500 }
            $tenant = @{ ExoConnected = $false }
            $suffix = (Get-HoldDisclosure -Ctx $ctx -Tenant $tenant).Suffix
            $suffix | Should -Not -Match '[.!?]\s+[A-Z0-9]'
        }
        It 'The unverified-EXO NOTE suffix keeps every fact: data unavailable, litigation hold status, confirm no hold applies' {
            $ctx = @{ IsLitigationHold = $false; MailboxSizeMB = 500 }
            $tenant = @{ ExoConnected = $false }
            $suffix = (Get-HoldDisclosure -Ctx $ctx -Tenant $tenant).Suffix
            $suffix | Should -Match 'Exchange Online mailbox data is not available for this account'
            # "for this account" moved to the opening clause when the wording went
            # cause-neutral -- repeating it on the hold clause read as a stutter.
            $suffix | Should -Match 'litigation hold status could not be verified'
            $suffix | Should -Match 'confirm no hold applies before removing the license'
        }
    }
}

Describe 'Test-HasMailboxEvidence (adversarial review item 3 -- Graph-sourced mailbox-evidence gate)' {
    <#
    Single source of truth for "does this account show any Graph-sourced signal that a real
    mailbox exists", independent of Exchange Online connectivity. Consumed by
    Get-HoldDisclosure's EXO-unverified state and by 050-NoActivity.ps1's inline
    flat-branch NOTE and COLD_STORAGE hedge, so the litigation-hold disclosure never fires
    for an account with no mailbox at all (e.g. an identity-only Entra P1 holder).
    #>
    It 'Returns $false when no evidence field is set' {
        Test-HasMailboxEvidence -Ctx @{} | Should -BeFalse
    }
    It 'Returns $false for a null Ctx (defensive default)' {
        Test-HasMailboxEvidence -Ctx $null | Should -BeFalse
    }
    It 'Returns $true when MailboxSizeMB is greater than 0' {
        Test-HasMailboxEvidence -Ctx @{ MailboxSizeMB = 1 } | Should -BeTrue
    }
    It 'Returns $false when MailboxSizeMB is 0 or $null' {
        Test-HasMailboxEvidence -Ctx @{ MailboxSizeMB = 0 } | Should -BeFalse
        Test-HasMailboxEvidence -Ctx @{ MailboxSizeMB = $null } | Should -BeFalse
    }
    It 'Returns $true when EmailTotal is greater than 0' {
        Test-HasMailboxEvidence -Ctx @{ EmailTotal = 1 } | Should -BeTrue
    }
    It 'Returns $true when EmailRead is greater than 0' {
        Test-HasMailboxEvidence -Ctx @{ EmailRead = 1 } | Should -BeTrue
    }
    It 'Returns $true when HasArchiveMailbox is $true' {
        Test-HasMailboxEvidence -Ctx @{ HasArchiveMailbox = $true } | Should -BeTrue
    }
    It 'Returns $true when IsSharedMailbox is $true' {
        Test-HasMailboxEvidence -Ctx @{ IsSharedMailbox = $true } | Should -BeTrue
    }
    It 'Returns $true when EffectiveSkuSet carries an Exchange entitlement even with zero other evidence (cubic round-2 item 1)' {
        $skuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        [void]$skuSet.Add('EXCHANGESTANDARD')
        $ctx = @{
            MailboxSizeMB    = 0
            EmailTotal       = 0
            EmailRead        = 0
            HasArchiveMailbox = $false
            IsSharedMailbox  = $false
            EffectiveSkuSet  = $skuSet
        }
        Test-HasMailboxEvidence -Ctx $ctx | Should -BeTrue
    }
    It 'Returns $false when EffectiveSkuSet has only non-Exchange tokens and zero other evidence' {
        $skuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        [void]$skuSet.Add('SHAREPOINTSTANDARD')
        [void]$skuSet.Add('TEAMS1')
        $ctx = @{
            MailboxSizeMB    = 0
            EmailTotal       = 0
            EmailRead        = 0
            HasArchiveMailbox = $false
            IsSharedMailbox  = $false
            EffectiveSkuSet  = $skuSet
        }
        Test-HasMailboxEvidence -Ctx $ctx | Should -BeFalse
    }
    It 'Returns $false (no throw) when EffectiveSkuSet is null/absent and zero other evidence' {
        Test-HasMailboxEvidence -Ctx @{ EffectiveSkuSet = $null } | Should -BeFalse
        Test-HasMailboxEvidence -Ctx @{} | Should -BeFalse
    }
}

Describe 'Test-SkuGrantsMailbox (BF-047a -- planCapabilities.ExchangeTier gets its first production consumer)' {
    <#
    OWNER DECISION, 2026-08-17: Microsoft 365 F1 is CALENDAR-ONLY. The Exchange plan inside
    its bundle (EXCHANGEDESKLESS) is there for calendar and free/busy, not for a mailbox, so
    an F1-only account has no mailbox to protect, to warn about, or to right-size.

    M365SkuData.json already said exactly that -- planCapabilities.M365_F1.ExchangeTier is
    'CalendarOnly' -- but the field had ZERO production consumers (it is absent from
    Merge-UserCapabilities' field list), so the authority sat inert while the two live reads
    (UserContext's HasExchangeEntitlement and Test-HasMailboxEvidence) both keyed on the
    EXCHANGEDESKLESS TOKEN and answered "yes, a mailbox". This helper is that field's first
    production consumer, and both token reads are now gated on it.

    DIRECTION OF THE DEFAULT -- deliberately NOT the usual fail-closed, because the question
    is not the usual one. The consumers ask "is there a mailbox to protect or warn about". A
    false POSITIVE costs a hedge or a quota card on a mailbox-less seat: noise. A false
    NEGATIVE silently drops a real mailbox's litigation-hold hedge -- the RC2 class, where
    unmeasured data reads as a measured zero. So an UNKNOWN sku that still carries Exchange
    token evidence reads $true (mailbox assumed), and only a DETERMINED negative (a capability
    profile that names the tier) or a total absence of evidence reads $false.

    ONE REFINEMENT ON THE BRIEF, and it is load-bearing: ExchangeTier 'None' is a determined
    negative too, not "some other non-empty tier". OFFICESUBSCRIPTION and O365_BUSINESS carry
    ExchangeTier 'None' -- Apps-only SKUs with no Exchange plan at all. Reading any non-empty
    tier as $true would have manufactured a mailbox for an Apps-only holder, which is the
    exact bug class this fix exists to remove, and would also have been a regression: neither
    SKU has an Exchange token today, so both already read $false.
    #>
    BeforeAll {
        Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue | Out-Null
        $script:mgSkuData = & (Get-Module Helpers) { $script:SkuData }
    }

    It 'ANCHOR -- the catalogue calls M365_F1 calendar-only, and the discriminating F3 twin really does carry both the token and a mailbox tier' {
        # Non-vacuity guard for the whole Describe. If any of this stops holding, every F1
        # expectation below becomes an accidental pass rather than a real discrimination.
        $script:mgSkuData.PlanCapabilities['M365_F1']['ExchangeTier'] | Should -Be 'CalendarOnly'
        # BF-047b (owner decision 2026-08-17): M365_F1's suiteIncludes USED to carry
        # EXCHANGEDESKLESS, and this line used to pin that -- the token/profile contradiction
        # was the whole reason Test-SkuGrantsMailbox reads the profile FIRST. That data
        # question has since been settled the other way: F1 is calendar-only, the token was
        # removed, and the two layers now agree. Pinned in the new (correct) direction so the
        # settled state stays documented rather than silently un-asserted.
        $script:mgSkuData.SuiteIncludes['M365_F1'] | Should -Not -Contain 'EXCHANGEDESKLESS'
        # The "token is present" half of the non-vacuity moves here, to the SKUs that genuinely
        # keep it. SPE_F1 IS Microsoft 365 F3 (the naming trap) and DESKLESSPACK is Office 365
        # F3; both really do include the 2 GB kiosk mailbox. Together with the F1 line above
        # they are the discriminating pair the tests below rely on -- same product family, same
        # token in play historically, opposite mailbox answers.
        $script:mgSkuData.SuiteIncludes['SPE_F1']       | Should -Contain 'EXCHANGEDESKLESS'
        $script:mgSkuData.SuiteIncludes['DESKLESSPACK'] | Should -Contain 'EXCHANGEDESKLESS'
        $script:mgSkuData.PlanCapabilities['SPE_F1']['ExchangeTier']       | Should -Be 'Kiosk'
        $script:mgSkuData.PlanCapabilities['DESKLESSPACK']['ExchangeTier'] | Should -Be 'Kiosk'
    }

    It 'M365_F1 grants NO mailbox -- the owner decision of 2026-08-17, sourced from ExchangeTier CalendarOnly' {
        Test-SkuGrantsMailbox -Sku 'M365_F1' -SkuData $script:mgSkuData | Should -BeFalse
    }

    It 'M365_F1_COMM reads $false through the capability ALIAS, not through a second literal' {
        # planCapabilityAliases maps M365_F1_COMM -> M365_F1, and Get-PlanCapabilities makes
        # that hop itself. The alias is still doing the real work: this spelling has no
        # capability profile of its own, so the CalendarOnly answer can ONLY come through the
        # hop. BF-047b (owner decision 2026-08-17): this line used to pin that its own
        # suiteIncludes ALSO carried EXCHANGEDESKLESS -- true when the token layer contradicted
        # the profile layer, and removed when F1 was settled as calendar-only. Pinned in the
        # new direction so a re-added token would fail here rather than pass silently.
        $script:mgSkuData.SuiteIncludes['M365_F1_COMM'] | Should -Not -Contain 'EXCHANGEDESKLESS'
        Test-SkuGrantsMailbox -Sku 'M365_F1_COMM' -SkuData $script:mgSkuData | Should -BeFalse
    }

    It 'The EEA no-Teams F1 spelling reads $false, and for the RIGHT reason rather than by accident' {
        # This spelling's own suiteIncludes carries no Exchange token at all, so the OLD token
        # read already answered $false for it. Pinned anyway: the alias makes the answer
        # principled (F1 is calendar-only) instead of an artefact of a thin catalogue entry,
        # and a future catalogue fill-in of that entry must not silently flip it.
        @($script:mgSkuData.SuiteIncludes['Microsoft_365_F1_EEA_(no_Teams)'] |
            Where-Object { $_ -like 'EXCHANGE*' }).Count | Should -Be 0
        Test-SkuGrantsMailbox -Sku 'Microsoft_365_F1_EEA_(no_Teams)' -SkuData $script:mgSkuData | Should -BeFalse
    }

    It 'EXCHANGEDESKLESS -- the real Exchange Online Kiosk SKU -- still grants a mailbox' {
        # THE discriminating pair with M365_F1. Both put the same token in play; only one of
        # them is a licence a person reads mail with. Kiosk has no capability profile of its
        # own, so this is the partnumber-is-an-Exchange-plan leg of the fallback.
        $script:mgSkuData.PlanCapabilities.ContainsKey('EXCHANGEDESKLESS') | Should -BeFalse
        Test-SkuGrantsMailbox -Sku 'EXCHANGEDESKLESS' -SkuData $script:mgSkuData | Should -BeTrue
    }

    It 'SPE_F1 (which is Microsoft 365 F3, not F1) grants a mailbox -- ExchangeTier Kiosk' {
        # The naming trap restated (PR #119): SPE_F1 IS Microsoft 365 F3 and genuinely carries
        # a 2 GB mailbox. Pairing the two F-spellings by label is how F1's own profile got
        # cloned from F3 in the first place.
        Test-SkuGrantsMailbox -Sku 'SPE_F1' -SkuData $script:mgSkuData | Should -BeTrue
    }

    It 'DESKLESSPACK (Office 365 F3) grants a mailbox -- ExchangeTier Kiosk' {
        Test-SkuGrantsMailbox -Sku 'DESKLESSPACK' -SkuData $script:mgSkuData | Should -BeTrue
    }

    It 'Every ordinary suite still grants a mailbox (E1 Plan1, M365 E3 Plan2, Business Basic Plan1)' {
        Test-SkuGrantsMailbox -Sku 'STANDARDPACK'             -SkuData $script:mgSkuData | Should -BeTrue
        Test-SkuGrantsMailbox -Sku 'SPE_E3'                   -SkuData $script:mgSkuData | Should -BeTrue
        Test-SkuGrantsMailbox -Sku 'O365_BUSINESS_ESSENTIALS' -SkuData $script:mgSkuData | Should -BeTrue
    }

    It 'ExchangeTier None is a determined negative too -- an Apps-only SKU grants no mailbox' {
        $script:mgSkuData.PlanCapabilities['OFFICESUBSCRIPTION']['ExchangeTier'] | Should -Be 'None'
        Test-SkuGrantsMailbox -Sku 'OFFICESUBSCRIPTION' -SkuData $script:mgSkuData | Should -BeFalse
        Test-SkuGrantsMailbox -Sku 'O365_BUSINESS'      -SkuData $script:mgSkuData | Should -BeFalse
    }

    It 'ORDERING PIN -- a determined-negative profile BEATS a present Exchange token, which is the whole point of reading the profile first' {
        # THE ONLY TEST IN THE REPO THAT FAILS IF THE RESOLUTION ORDER FLIPS TO TOKEN-FIRST.
        # Every other case here agrees under either ordering. That is a direct consequence of
        # BF-047b: a sweep of the whole catalogue (2026-08-17) found that NO remaining SKU
        # pairs an EXCHANGE* token with a non-mailbox ExchangeTier -- every token-bearing SKU
        # now resolves to Kiosk/Plan1/Plan2 or has no profile at all. M365_F1 and M365_F1_COMM
        # were the last two, and removing that contradiction is exactly what BF-047b did. So
        # the override still ships, but real data no longer exercises it, and without this pin
        # the ordering could be reversed with the entire suite staying green.
        #
        # WHY THIS SHAPE (real profile + synthetic token) rather than a wholly fake SKU:
        # Get-PlanCapabilities takes only a partnumber and reads the MODULE-SCOPE catalogue
        # ($script:SkuData) -- it never sees Test-SkuGrantsMailbox's -SkuData parameter, which
        # feeds only the step-2 token leg. A fake SKU carrying a synthetic profile in -SkuData
        # therefore MISSES step 1 entirely, falls through to the token, and returns $true both
        # today AND under a token-first flip: a silently vacuous test. Verified empirically
        # before writing this. So the profile comes from the real catalogue (the layer that
        # genuinely owns it) and only the TOKEN is synthetic -- which reconstructs the exact
        # pre-BF-047b contradiction on demand, without mocks, InModuleScope, or mutating
        # module state.
        $synthetic = @{ SuiteIncludes = @{
            # M365_F1 -> CalendarOnly, OFFICESUBSCRIPTION -> None: both determined negatives,
            # each handed a token that the pre-047b catalogue really did carry (or, for the
            # Apps-only SKU, the token whose presence would be the same bug class).
            'M365_F1'            = @('EXCHANGEDESKLESS', 'SHAREPOINTDESKLESS')
            'OFFICESUBSCRIPTION' = @('EXCHANGESTANDARD')
            'ZZZ_NOT_A_REAL_SKU' = @('EXCHANGESTANDARD')
        } }
        # Non-vacuity FIRST: prove the synthetic SuiteIncludes is actually being read. An
        # unknown partnumber has no profile, so it reaches step 2 and the token decides -- if
        # this ever stopped returning $true, the fixture would be inert and the two overrides
        # below would be passing for no reason.
        Test-SkuGrantsMailbox -Sku 'ZZZ_NOT_A_REAL_SKU' -SkuData $synthetic | Should -BeTrue -Because 'the synthetic token leg must be live for the overrides below to mean anything'
        # The override itself: same fixture, same token, but these two SKUs have a determined
        # negative profile -- so the profile must win.
        Test-SkuGrantsMailbox -Sku 'M365_F1'            -SkuData $synthetic | Should -BeFalse -Because 'ExchangeTier CalendarOnly must beat a present EXCHANGEDESKLESS token'
        Test-SkuGrantsMailbox -Sku 'OFFICESUBSCRIPTION' -SkuData $synthetic | Should -BeFalse -Because 'ExchangeTier None must beat a present EXCHANGESTANDARD token'
    }

    It 'A capability profile with NO ExchangeTier key falls through to the token read (EMS -- identity only)' {
        $script:mgSkuData.PlanCapabilities['EMS'].ContainsKey('ExchangeTier') | Should -BeFalse
        Test-SkuGrantsMailbox -Sku 'EMS' -SkuData $script:mgSkuData | Should -BeFalse
    }

    It 'Business Premium Donation has no capability profile and a non-Exchange NAME -- only the suiteIncludes leg can find its mailbox' {
        # THE discriminating case for the suiteIncludes fallback, and since 2026-10-03 the
        # catalogue's only one: the Donation spelling is not named EXCHANGE*, has no profile
        # (no planCapabilities entry and no alias), and its row -- Business Premium's, which
        # Microsoft Learn lists plan for plan -- carries Exchange Online (Plan 1). Deleting
        # that leg would silently strip a real mailbox out of the evidence set. (The Teams
        # Rooms rows used to be the case; Microsoft lists no Exchange plan in them.)
        $don = 'Microsoft_365_Business_Premium_Donation_(Non_Profit_Pricing)'
        $script:mgSkuData.PlanCapabilities.ContainsKey($don) | Should -BeFalse
        $null -eq (Get-PlanCapabilities $don) | Should -BeTrue -Because 'no alias hop may supply a profile either'
        $script:mgSkuData.SuiteIncludes[$don] | Should -Contain 'EXCHANGESTANDARD'
        Test-SkuGrantsMailbox -Sku $don -SkuData $script:mgSkuData | Should -BeTrue
    }

    It 'A Teams Rooms licence grants no mailbox -- its row carries no Exchange plan (Microsoft Learn)' {
        # The room's own resource mailbox needs no licence up to 50 GB; the Teams Rooms
        # licence gives it none of the Exchange rights a hold, an archive or a larger mailbox
        # need. All three rows exist, so their silence is a determination, not an unknown.
        foreach ($room in @('Microsoft_Teams_Rooms_Pro', 'MTR_PREM', 'MEETING_ROOM')) {
            $script:mgSkuData.SuiteIncludes.ContainsKey($room) | Should -BeTrue -Because "non-vacuity: $room must have a row for its silence to mean anything"
            Test-SkuGrantsMailbox -Sku $room -SkuData $script:mgSkuData | Should -BeFalse -Because "$room bundles no Exchange plan"
            Get-SkuMailboxGrant -Sku $room -SkuData $script:mgSkuData | Should -BeExactly 'No'
        }
    }

    It 'An unknown SKU with no evidence at all reads $false (absence of evidence, not a determined negative)' {
        Test-SkuGrantsMailbox -Sku 'NOT_A_REAL_SKU_BF047A' -SkuData $script:mgSkuData | Should -BeFalse
    }

    It 'An unknown SKU that is NAMED like an Exchange plan fails toward $true (mailbox assumed)' {
        # The documented direction: a mailbox we cannot classify must keep its hold hedge.
        Test-SkuGrantsMailbox -Sku 'EXCHANGE_SOMETHING_NEW_BF047A' -SkuData $script:mgSkuData | Should -BeTrue
    }

    It 'A zero-width-polluted M365_F1 still reads its CalendarOnly profile instead of falling through to the token' {
        # Real Graph partnumbers have arrived carrying U+200B (the reason Test-SkuKnown and
        # Test-CpcEnterpriseSku strip it). Get-PlanCapabilities does a raw ContainsKey, so an
        # unstripped spelling missed its profile and landed on the EXCHANGEDESKLESS token the
        # profile exists to override -- manufacturing exactly the mailbox BF-047a removes.
        Test-SkuGrantsMailbox -Sku ("M365_F1" + [char]0x200B) -SkuData $script:mgSkuData | Should -BeFalse
        Test-SkuGrantsMailbox -Sku ("M365_F1" + [char]0xFEFF) -SkuData $script:mgSkuData | Should -BeFalse
    }

    It 'DURABLE PAIR -- with a dirty spelling the token leg says mailbox and the profile leg overrides it, proven on synthetic catalogue entries' {
        # The M365_F1 case above depends on the catalogue keeping EXCHANGEDESKLESS in F1's
        # suiteIncludes: strip that token and BOTH legs answer $false, so the test passes
        # without discriminating. This pair carries the durability instead. Both synthetic
        # SKUs share one dirty spelling shape; only one of them also has a CalendarOnly
        # profile, so the difference in answer can only come from the profile leg.
        # $script:mgSkuData IS the module-scope catalogue object (same reference), which is
        # what Get-PlanCapabilities reads -- a -SkuData argument alone would be invisible to it.
        $profiled = 'ZWGUARD_PROFILED_SKU'
        $tokenOnly = 'ZWGUARD_TOKENONLY_SKU'
        try {
            $script:mgSkuData.PlanCapabilities[$profiled] = @{ ExchangeTier = 'CalendarOnly' }
            $script:mgSkuData.SuiteIncludes[$profiled]    = @('EXCHANGEDESKLESS')
            $script:mgSkuData.SuiteIncludes[$tokenOnly]   = @('EXCHANGEDESKLESS')

            Test-SkuGrantsMailbox -Sku ($tokenOnly + [char]0x200B) -SkuData $script:mgSkuData |
                Should -BeTrue -Because 'the token leg must still resolve a dirty spelling, or the pair below proves nothing'
            Test-SkuGrantsMailbox -Sku ($profiled + [char]0x200B) -SkuData $script:mgSkuData |
                Should -BeFalse -Because 'the capability profile must be found for the dirty spelling too and override the identical token evidence'
        } finally {
            $script:mgSkuData.PlanCapabilities.Remove($profiled)
            $script:mgSkuData.SuiteIncludes.Remove($profiled)
            $script:mgSkuData.SuiteIncludes.Remove($tokenOnly)
        }
    }

    It 'Falls back to the module-scope catalogue when -SkuData is omitted' {
        Test-SkuGrantsMailbox -Sku 'M365_F1'      | Should -BeFalse
        Test-SkuGrantsMailbox -Sku 'Microsoft_365_Business_Premium_Donation_(Non_Profit_Pricing)' | Should -BeTrue
    }

    It 'Null, empty and whitespace SKUs return $false without throwing' {
        { Test-SkuGrantsMailbox -Sku $null -SkuData $script:mgSkuData } | Should -Not -Throw
        Test-SkuGrantsMailbox -Sku $null -SkuData $script:mgSkuData | Should -BeFalse
        Test-SkuGrantsMailbox -Sku ''    -SkuData $script:mgSkuData | Should -BeFalse
        Test-SkuGrantsMailbox -Sku '   ' -SkuData $script:mgSkuData | Should -BeFalse
    }

    It 'PARAM METADATA -- $Sku is not a Mandatory [string], so a blank SkuList entry cannot kill an assessment' {
        # Same contract as Resolve-SkuCanonicalBase / Test-SkuBundlesCpcPrereq: a Mandatory
        # [string] rejects '' and $null at bind time, and ScenarioEngine SWALLOWS exceptions
        # thrown inside Evaluate, so one blank entry would silently delete a whole assessment.
        $p = (Get-Command Test-SkuGrantsMailbox).Parameters['Sku']
        @($p.Attributes | Where-Object { $_ -is [System.Management.Automation.ParameterAttribute] -and $_.Mandatory }).Count |
            Should -Be 0
        @($p.Attributes | Where-Object { $_ -is [System.Management.Automation.AllowEmptyStringAttribute] }).Count |
            Should -BeGreaterThan 0
        @($p.Attributes | Where-Object { $_ -is [System.Management.Automation.AllowNullAttribute] }).Count |
            Should -BeGreaterThan 0
    }

    Context 'Consumer -- Test-HasMailboxEvidence narrows on the held SKUs' {
        # The evidence gathering is unchanged (an EXCHANGE* token anywhere in EffectiveSkuSet);
        # what is new is that a token is no longer credited when NO held SKU actually grants a
        # mailbox. AND-shaped on purpose: it can only ever narrow, so the disabled-service-plan
        # filtering Build-UserContext applies when it expands suiteIncludes is preserved.
        BeforeAll {
            function script:New-MgEvidenceCtx {
                param([string[]]$SkuList, [string[]]$Tokens)
                $set = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                foreach ($t in $Tokens) { [void]$set.Add($t) }
                @{
                    MailboxSizeMB = 0; EmailTotal = 0; EmailRead = 0
                    HasArchiveMailbox = $false; IsSharedMailbox = $false
                    SkuList = $SkuList; EffectiveSkuSet = $set
                }
            }
        }

        It 'An M365 F1 only holder shows NO mailbox evidence, even though its bundle puts EXCHANGEDESKLESS in the set' {
            Test-HasMailboxEvidence -Ctx (New-MgEvidenceCtx -SkuList @('M365_F1') -Tokens @('M365_F1','EXCHANGEDESKLESS','SHAREPOINTDESKLESS')) |
                Should -BeFalse
        }

        It 'An E3 holder is unaffected' {
            Test-HasMailboxEvidence -Ctx (New-MgEvidenceCtx -SkuList @('SPE_E3') -Tokens @('SPE_E3','EXCHANGEENTERPRISE')) |
                Should -BeTrue
        }

        It 'A standalone Exchange Kiosk holder is unaffected' {
            Test-HasMailboxEvidence -Ctx (New-MgEvidenceCtx -SkuList @('EXCHANGEDESKLESS') -Tokens @('EXCHANGEDESKLESS')) |
                Should -BeTrue
        }

        It 'An F1 holder who ALSO holds a real mailbox SKU keeps its evidence' {
            Test-HasMailboxEvidence -Ctx (New-MgEvidenceCtx -SkuList @('M365_F1','EXCHANGESTANDARD') -Tokens @('M365_F1','EXCHANGEDESKLESS','EXCHANGESTANDARD')) |
                Should -BeTrue
        }

        It 'The narrowing never overrides a MEASURED mailbox signal -- an F1 account with a real mailbox size still counts' {
            $ctx = New-MgEvidenceCtx -SkuList @('M365_F1') -Tokens @('M365_F1','EXCHANGEDESKLESS')
            $ctx.MailboxSizeMB = 120
            Test-HasMailboxEvidence -Ctx $ctx | Should -BeTrue
        }
    }
}

Describe 'Get-SkuMailboxGrant (round-5 review -- the three-state twin the guest replacement plan needs)' {
    <#
    Test-SkuGrantsMailbox answers a different question ("is there a mailbox to protect") and
    fails toward $true for exactly that reason. 125-GuestReview asks the opposite one -- "would
    removing THESE licences leave the mailbox unlicensed" -- where the answer LOWERS a booked
    figure, so an undetermined spelling must keep the replacement leg. The boolean cannot carry
    that: 566 of the 668 spellings the catalogue names or prices read 'Unknown' here -- no
    ExchangeTier, no bundle row of their own, no EXCHANGE partnumber prefix and not a standalone
    Windows spelling (565 of the 667 it names -- the extra spelling is priced but unnamed; 584
    lack a tier and a row, and the 18 of those that still resolve are the 13 EXCHANGE-prefixed
    partnumbers and the 5 Windows spellings), and real mailbox-bearing products sit among them,
    so its $false conflates a determined "no mailbox" with "the catalogue does not say". Every
    It below is one rule.
    #>
    BeforeAll {
        Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue | Out-Null
        $script:gmgSkuData = & (Get-Module Helpers) { $script:SkuData }
    }

    It 'YES by capability profile -- and it is the SAME authority the boolean uses, not a second copy' {
        Get-SkuMailboxGrant -Sku 'ENTERPRISEPACK' -SkuData $script:gmgSkuData | Should -BeExactly 'Yes'
        (Get-PlanCapabilities 'ENTERPRISEPACK')['ExchangeTier'] |
            Should -BeExactly 'Plan2' -Because 'non-vacuity: the profile really is what answers here'
        Get-SkuMailboxGrant -Sku 'SPE_E3' -SkuData $script:gmgSkuData | Should -BeExactly 'Yes'
    }

    It 'YES by the partnumber being an Exchange plan itself' {
        Get-SkuMailboxGrant -Sku 'EXCHANGESTANDARD' -SkuData $script:gmgSkuData | Should -BeExactly 'Yes'
        $script:gmgSkuData.SuiteIncludes.ContainsKey('EXCHANGESTANDARD') |
            Should -BeFalse -Because 'non-vacuity: this spelling has no bundle row, so only the prefix leg can answer it'
    }

    It 'NO by an enumerated bundle row that carries no Exchange plan' {
        Get-SkuMailboxGrant -Sku 'EMS' -SkuData $script:gmgSkuData | Should -BeExactly 'No'
        $script:gmgSkuData.SuiteIncludes.ContainsKey('EMS') |
            Should -BeTrue -Because 'non-vacuity: the row must EXIST for its silence to be a determination'
        @($script:gmgSkuData.SuiteIncludes['EMS'] | Where-Object { $_ -like 'EXCHANGE*' }).Count | Should -Be 0
        $null -eq (Get-PlanCapabilities 'EMS') -or -not (Get-PlanCapabilities 'EMS').ContainsKey('ExchangeTier') |
            Should -BeTrue -Because 'and no profile tier, or the row leg would not be what answers'
    }

    It 'NO by ExchangeTier CalendarOnly (BF-047a: Microsoft 365 F1 is calendar-only)' {
        Get-SkuMailboxGrant -Sku 'M365_F1' -SkuData $script:gmgSkuData | Should -BeExactly 'No'
        (Get-PlanCapabilities 'M365_F1')['ExchangeTier'] | Should -BeExactly 'CalendarOnly'
    }

    It 'NO by ExchangeTier None (an Apps-only subscription)' {
        Get-SkuMailboxGrant -Sku 'OFFICESUBSCRIPTION' -SkuData $script:gmgSkuData | Should -BeExactly 'No'
        (Get-PlanCapabilities 'OFFICESUBSCRIPTION')['ExchangeTier'] | Should -BeExactly 'None'
        Get-SkuMailboxGrant -Sku 'O365_BUSINESS' -SkuData $script:gmgSkuData | Should -BeExactly 'No'
    }

    It 'NO by the Windows leg -- and that leg is the ONLY thing that determines it (killing mutant: drop the Get-WindowsStandaloneSkus term and this reads Unknown)' {
        Get-SkuMailboxGrant -Sku 'WIN10_PRO_ENT_SUB' -SkuData $script:gmgSkuData | Should -BeExactly 'No'
        # Non-vacuity, and the mutant that kills this It: an OS subscription has NEITHER a
        # capability profile NOR a bundle row, so without the Windows term the other two legs
        # answer nothing and the spelling reads 'Unknown' -- which keeps the replacement leg and
        # restores the 41.16-against-83.16 figure this whole round exists to remove.
        $null -eq (Get-PlanCapabilities 'WIN10_PRO_ENT_SUB') |
            Should -BeTrue -Because 'no capability profile'
        $script:gmgSkuData.SuiteIncludes.ContainsKey('WIN10_PRO_ENT_SUB') |
            Should -BeFalse -Because 'and no bundle row'
    }

    It 'DRIFT GUARD -- every member of Get-WindowsStandaloneSkus reads No, so the list stays the single source of truth' {
        $win = @(Get-WindowsStandaloneSkus)
        $win.Count | Should -BeGreaterThan 0 -Because 'non-vacuity: an empty list would make this It vacuous'
        foreach ($w in $win) {
            Get-SkuMailboxGrant -Sku $w -SkuData $script:gmgSkuData |
                Should -BeExactly 'No' -Because "$w is a Windows OS subscription and carries no mail plan"
        }
    }

    It 'UNKNOWN -- the named-but-rowless suites that really do bundle a mailbox (R5-1/R5-9: this is the class that must KEEP the leg)' {
        # Each of these is catalogued (so the round-4 Test-SkuKnown probe read it as known and
        # dropped the leg) and each really does carry a mailbox: Office 365 E2/E4, the small-
        # business packs, the Microsoft 365 E3 Unattended License, and both standalone Teams
        # SKUs, which bundle an Exchange Online Kiosk mailbox (091:2-3, Learn-verified).
        foreach ($s in @('STANDARDWOFFPACK', 'ENTERPRISEWITHSCAL', 'LITEPACK', 'LITEPACK_P2',
                         'MIDSIZEPACK', 'SPE_E3_RPA1', 'Microsoft_Teams_EEA_New',
                         'Microsoft_Teams_Enterprise_New')) {
            (Test-SkuKnown $s) | Should -BeTrue -Because "non-vacuity: $s must be catalogued, or the round-4 probe would have kept its leg anyway"
            Get-SkuMailboxGrant -Sku $s -SkuData $script:gmgSkuData |
                Should -BeExactly 'Unknown' -Because "$s bundles a mailbox the catalogue does not enumerate; unknown must keep the leg"
        }
    }

    It 'UNKNOWN -- the named-unpriced GOV/GCC/EDU/HUB spellings (paid, so inside AnnualCost, and equally undetermined)' {
        foreach ($s in @('ENTERPRISEPACK_GOV', 'M365_G3_GOV', 'STANDARDWOFFPACK_FACULTY',
                         'M365EDU_A3_STUUSEBNFT', 'Microsoft_365_E3', 'Microsoft_365_E5')) {
            (Test-SkuKnown $s) | Should -BeTrue -Because "non-vacuity: $s is catalogued"
            $script:gmgSkuData.FreeSkuSet.Contains($s) |
                Should -BeFalse -Because "$s has no 0.00 price row, so it is PAID and its answer matters"
            Get-SkuMailboxGrant -Sku $s -SkuData $script:gmgSkuData | Should -BeExactly 'Unknown'
        }
    }

    It 'UNKNOWN -- an add-on with no ExchangeTier, and a spelling the catalogue has never seen' {
        Get-SkuMailboxGrant -Sku 'AAD_PREMIUM'  -SkuData $script:gmgSkuData | Should -BeExactly 'Unknown'
        Get-SkuMailboxGrant -Sku 'ATP_ENTERPRISE' -SkuData $script:gmgSkuData | Should -BeExactly 'Unknown'
        (Test-SkuKnown 'ZZ_NOT_A_REAL_SKU_R5') | Should -BeFalse -Because 'non-vacuity: the synthetic spelling must be unknown to the catalogue'
        Get-SkuMailboxGrant -Sku 'ZZ_NOT_A_REAL_SKU_R5' -SkuData $script:gmgSkuData | Should -BeExactly 'Unknown'
    }

    It 'THE THREE STATES ARE ALL POPULATED on the live catalogue, so no rule below is dead' {
        $all = @($script:gmgSkuData.FriendlyNames.Keys) + @($script:gmgSkuData.MonthlyPrices.Keys) | Sort-Object -Unique
        $census = @{ Yes = 0; No = 0; Unknown = 0 }
        foreach ($s in $all) { $census[(Get-SkuMailboxGrant -Sku $s -SkuData $script:gmgSkuData)]++ }
        $census['Yes']     | Should -BeGreaterThan 0
        $census['No']      | Should -BeGreaterThan 0
        $census['Unknown'] | Should -BeGreaterThan 0
        ($census['Yes'] + $census['No'] + $census['Unknown']) | Should -Be $all.Count
        # The 'No' state is the one that LOWERS a figure, so its size is worth stating: it is a
        # small, determined set, not the 568-spelling silence the boolean returned.
        $census['No'] | Should -BeLessThan 100 -Because 'a determined negative must stay rare and evidenced'
    }

    It 'A zero-width-polluted spelling still finds its own profile and row' {
        Get-SkuMailboxGrant -Sku ("M365_F1" + [char]0x200B)  -SkuData $script:gmgSkuData | Should -BeExactly 'No'
        Get-SkuMailboxGrant -Sku ("EMS" + [char]0xFEFF)      -SkuData $script:gmgSkuData | Should -BeExactly 'No'
        Get-SkuMailboxGrant -Sku (" ENTERPRISEPACK ")        -SkuData $script:gmgSkuData | Should -BeExactly 'Yes'
    }

    It 'Falls back to the module-scope catalogue when -SkuData is omitted' {
        Get-SkuMailboxGrant -Sku 'ENTERPRISEPACK'    | Should -BeExactly 'Yes'
        Get-SkuMailboxGrant -Sku 'WIN10_PRO_ENT_SUB' | Should -BeExactly 'No'
        Get-SkuMailboxGrant -Sku 'STANDARDWOFFPACK'  | Should -BeExactly 'Unknown'
    }

    It 'Null, empty and whitespace read Unknown without throwing -- the fail direction keeps the leg' {
        { Get-SkuMailboxGrant -Sku $null -SkuData $script:gmgSkuData } | Should -Not -Throw
        Get-SkuMailboxGrant -Sku $null -SkuData $script:gmgSkuData | Should -BeExactly 'Unknown'
        Get-SkuMailboxGrant -Sku ''    -SkuData $script:gmgSkuData | Should -BeExactly 'Unknown'
        Get-SkuMailboxGrant -Sku '   ' -SkuData $script:gmgSkuData | Should -BeExactly 'Unknown'
    }

    It 'PARAM METADATA -- $Sku is not a Mandatory [string], so a blank SkuList entry cannot kill an assessment' {
        $p = (Get-Command Get-SkuMailboxGrant).Parameters['Sku']
        @($p.Attributes | Where-Object { $_ -is [System.Management.Automation.ParameterAttribute] -and $_.Mandatory }).Count | Should -Be 0
        @($p.Attributes | Where-Object { $_ -is [System.Management.Automation.AllowEmptyStringAttribute] }).Count | Should -BeGreaterThan 0
        @($p.Attributes | Where-Object { $_ -is [System.Management.Automation.AllowNullAttribute] }).Count | Should -BeGreaterThan 0
    }

    It 'EXPORTED -- 125 imports Helpers as a module, so an unexported helper would be invisible inside Evaluate' {
        (Get-Module Helpers).ExportedFunctions.Keys | Should -Contain 'Get-SkuMailboxGrant'
    }
}

Describe 'Test-FullCostRemovalClaimed' {
    # Savings-aware contract (Task D2 fix): a prior rec under one of the four tags only
    # counts as a full-cost removal claim when it actually books Savings -gt 0. Tag
    # presence alone is NOT enough -- several 040-Dormant admin branches (verdict-Automation
    # ADMIN, NI-recency ADMIN, base DORMANT-for-an-admin) emit these same tags at Savings=0.
    It 'Returns true for each of the full-cost Tier-1 removal tags when the prior rec books Savings -gt 0 (pin)' {
        foreach ($t in 'DORMANT', 'DORMANT_ADMIN', 'AUTOMATION_ACCOUNT', 'NEVER_SIGNED_IN') {
            $prior = @{ $t = @([PSCustomObject]@{ Savings = [decimal]100 }) }
            Test-FullCostRemovalClaimed $prior | Should -BeTrue -Because "$t with Savings>0 claims the whole AnnualCost"
        }
    }
    It 'Returns FALSE for AUTOMATION_ACCOUNT when the prior rec books Savings=0 (040''s admin branches -- the bug this fix closes)' {
        $prior = @{ 'AUTOMATION_ACCOUNT' = @([PSCustomObject]@{ Savings = [decimal]0 }) }
        Test-FullCostRemovalClaimed $prior | Should -BeFalse
    }
    It 'Returns false for ALL FOUR tags when every prior rec under them books Savings=0' {
        foreach ($t in 'DORMANT', 'DORMANT_ADMIN', 'AUTOMATION_ACCOUNT', 'NEVER_SIGNED_IN') {
            $prior = @{ $t = @([PSCustomObject]@{ Savings = [decimal]0 }) }
            Test-FullCostRemovalClaimed $prior | Should -BeFalse -Because "$t with Savings=0 books no money to defer to"
        }
    }
    It 'Returns true for an array-shaped prior where only ONE of several recs under the tag books Savings -gt 0' {
        $prior = @{ 'DORMANT' = @([PSCustomObject]@{ Savings = [decimal]0 }, [PSCustomObject]@{ Savings = [decimal]250 }) }
        Test-FullCostRemovalClaimed $prior | Should -BeTrue
    }
    It 'Returns FALSE for STALE_SIGNIN (savings-0 hygiene review on a workload-active user)' {
        Test-FullCostRemovalClaimed @{ 'STALE_SIGNIN' = @([PSCustomObject]@{ Savings = [decimal]100 }) } | Should -BeFalse
    }
    It 'Returns false for empty or null priorResults' {
        Test-FullCostRemovalClaimed @{} | Should -BeFalse
        Test-FullCostRemovalClaimed $null | Should -BeFalse
    }
    It 'Returns false when only unrelated tags are present' {
        Test-FullCostRemovalClaimed @{ 'NO_ACTIVITY' = @(); 'PBI_PRO_WASTE' = @() } | Should -BeFalse
    }

    # -HoldSafe (owner ruling 2026-10-09): a removal that WAITS ON A CONFIRMED LITIGATION HOLD is stamped
    # Metadata.HoldBlocked by its producer (030/040) and still books its figure. A card whose remedy keeps the
    # Exchange plan and archive passes -HoldSafe, and a stamped rec is then NOT a claim against it. The DEFAULT
    # is unchanged: without the switch the stamp is ignored, the fail-closed direction for a suppression guard.
    Context '-HoldSafe (2026-10-09 hold ruling)' {
        It 'a stamped rec is NOT a claim with the switch, for each of the four tags' {
            foreach ($t in 'DORMANT', 'DORMANT_ADMIN', 'AUTOMATION_ACCOUNT', 'NEVER_SIGNED_IN') {
                $prior = @{ $t = @([PSCustomObject]@{ Savings = [decimal]100; Metadata = @{ HoldBlocked = $true } }) }
                Test-FullCostRemovalClaimed $prior -HoldSafe | Should -BeFalse -Because "$t waits on the hold, and a card passing -HoldSafe keeps the Exchange plan and archive"
            }
        }
        It 'the DEFAULT is unchanged: the same stamped rec IS a claim without the switch' {
            foreach ($t in 'DORMANT', 'DORMANT_ADMIN', 'AUTOMATION_ACCOUNT', 'NEVER_SIGNED_IN') {
                $prior = @{ $t = @([PSCustomObject]@{ Savings = [decimal]100; Metadata = @{ HoldBlocked = $true } }) }
                Test-FullCostRemovalClaimed $prior | Should -BeTrue -Because "a consumer that has not declared its remedy hold-safe keeps standing down beside $t"
            }
        }
        It 'a stamp of $false is not a stamp: still a claim with the switch' {
            $prior = @{ 'DORMANT' = @([PSCustomObject]@{ Savings = [decimal]100; Metadata = @{ HoldBlocked = $false } }) }
            Test-FullCostRemovalClaimed $prior -HoldSafe | Should -BeTrue
        }
        It 'a booked rec with no stamp is a claim with the switch' {
            $prior = @{ 'DORMANT' = @([PSCustomObject]@{ Savings = [decimal]100; Metadata = @{} }) }
            Test-FullCostRemovalClaimed $prior -HoldSafe | Should -BeTrue
        }
        It 'a PSCustomObject prior with no Metadata property at all is a claim with the switch (property-guarded, fails closed)' {
            $prior = @{ 'DORMANT' = @([PSCustomObject]@{ Savings = [decimal]100 }) }
            Test-FullCostRemovalClaimed $prior -HoldSafe | Should -BeTrue
        }
        It 'two recs under one tag, one stamped and one not, are a claim with the switch' {
            $prior = @{ 'DORMANT' = @(
                [PSCustomObject]@{ Savings = [decimal]100; Metadata = @{ HoldBlocked = $true } },
                [PSCustomObject]@{ Savings = [decimal]100; Metadata = @{} }
            ) }
            Test-FullCostRemovalClaimed $prior -HoldSafe | Should -BeTrue
        }
        It 'a stamped rec that books nothing is no claim either way (the savings test still applies first)' {
            $prior = @{ 'DORMANT' = @([PSCustomObject]@{ Savings = [decimal]0; Metadata = @{ HoldBlocked = $true } }) }
            Test-FullCostRemovalClaimed $prior | Should -BeFalse
            Test-FullCostRemovalClaimed $prior -HoldSafe | Should -BeFalse
        }
        It 'the switch is scoped to the four tags: a booked shared-mailbox conversion stays a claim with it' {
            # 030/040 emit the conversion only off a hold, so the helper keeps asking Test-SharedMbxConversionClaimed
            # unchanged; a stamp on that tag is not read.
            $prior = @{ 'SHARED_MBX_CANDIDATE' = @([PSCustomObject]@{ Savings = [decimal]229.20; Metadata = @{ HoldBlocked = $true } }) }
            Test-FullCostRemovalClaimed $prior -HoldSafe | Should -BeTrue
        }
    }
}

Describe 'Test-AnyFullRemovalClaimed' {
    # Superset of Test-FullCostRemovalClaimed that ALSO recognises 050-NoActivity's
    # flat-removal card. The whole point of the helper is the discriminator: 050 tags
    # BOTH its flat removal and its E1/E3 RIGHT-SIZE card 'NO_ACTIVITY', and both are
    # Tier 1, so neither the tag nor the Tier separates them -- only the presence of
    # Metadata.NoActRightsizeSave does (050:230/234/271/335/344 stamp it; the
    # flat-removal branch at 050:391-397 deliberately does not).
    It 'Delegates: returns true for each of the four Test-FullCostRemovalClaimed tags at Savings -gt 0' {
        foreach ($t in 'DORMANT', 'DORMANT_ADMIN', 'AUTOMATION_ACCOUNT', 'NEVER_SIGNED_IN') {
            $prior = @{ $t = @([PSCustomObject]@{ Savings = [decimal]100 }) }
            Test-AnyFullRemovalClaimed $prior | Should -BeTrue -Because "$t at Savings>0 takes the whole licence away"
        }
    }
    It 'Returns true for 050''s FLAT-removal NO_ACTIVITY (Savings -gt 0, no NoActRightsizeSave stamp)' {
        $prior = @{ 'NO_ACTIVITY' = @([PSCustomObject]@{ Savings = [decimal]430.20; Metadata = @{} }) }
        Test-AnyFullRemovalClaimed $prior | Should -BeTrue
    }
    It 'Returns FALSE for 050''s RIGHT-SIZE NO_ACTIVITY (Savings -gt 0 WITH NoActRightsizeSave) -- the account keeps a cheaper licence that still needs the entitlement' {
        $prior = @{ 'NO_ACTIVITY' = @([PSCustomObject]@{ Savings = [decimal]280.00; Metadata = @{ 'NoActRightsizeSave' = [decimal]280.00 } }) }
        Test-AnyFullRemovalClaimed $prior | Should -BeFalse
    }
    It 'Returns FALSE for a Savings=0 NO_ACTIVITY (review-only card claims nothing)' {
        $prior = @{ 'NO_ACTIVITY' = @([PSCustomObject]@{ Savings = [decimal]0; Metadata = @{ 'NoActRightsizeSave' = [decimal]0 } }) }
        Test-AnyFullRemovalClaimed $prior | Should -BeFalse
    }
    It 'Returns true for BACKGROUND_SYNC at Savings -gt 0 (050:78 books the full AnnualCost)' {
        $prior = @{ 'BACKGROUND_SYNC' = @([PSCustomObject]@{ Savings = [decimal]199.00; Metadata = @{} }) }
        Test-AnyFullRemovalClaimed $prior | Should -BeTrue
    }
    It 'Treats a rec carrying NO Metadata property at all as a flat removal (property-guarded, fails OPEN to "claimed")' {
        $prior = @{ 'NO_ACTIVITY' = @([PSCustomObject]@{ Savings = [decimal]100 }) }
        Test-AnyFullRemovalClaimed $prior | Should -BeTrue
    }
    It 'Returns true when only ONE of several recs under the tag is a savings-bearing flat removal' {
        $prior = @{ 'NO_ACTIVITY' = @(
            [PSCustomObject]@{ Savings = [decimal]280; Metadata = @{ 'NoActRightsizeSave' = [decimal]280 } },
            [PSCustomObject]@{ Savings = [decimal]430; Metadata = @{} }
        ) }
        Test-AnyFullRemovalClaimed $prior | Should -BeTrue
    }
    It 'Inherits the STALE_SIGNIN exclusion' {
        Test-AnyFullRemovalClaimed @{ 'STALE_SIGNIN' = @([PSCustomObject]@{ Savings = [decimal]100 }) } | Should -BeFalse
    }
    It 'Returns false for empty or null priorResults' {
        Test-AnyFullRemovalClaimed @{} | Should -BeFalse
        Test-AnyFullRemovalClaimed $null | Should -BeFalse
    }

    # -HoldSafe (owner ruling 2026-10-09; see Test-FullCostRemovalClaimed): passed through to the four dormancy
    # tags and applied to 050's flat NO_ACTIVITY / BACKGROUND_SYNC loop. 050 stamps nothing today, so the flat
    # cases feed a SYNTHETIC stamped rec -- the helper is already right when 050 stamps.
    Context '-HoldSafe (2026-10-09 hold ruling)' {
        It 'passes the switch through: a stamped dormancy rec is NOT a claim with it and IS one without' {
            foreach ($t in 'DORMANT', 'DORMANT_ADMIN', 'AUTOMATION_ACCOUNT', 'NEVER_SIGNED_IN') {
                $prior = @{ $t = @([PSCustomObject]@{ Savings = [decimal]100; Metadata = @{ HoldBlocked = $true } }) }
                Test-AnyFullRemovalClaimed $prior -HoldSafe | Should -BeFalse -Because "$t is stamped as waiting on the hold"
                Test-AnyFullRemovalClaimed $prior | Should -BeTrue -Because "the default reads the stamp as nothing"
            }
        }
        It 'applies it to the flat NO_ACTIVITY and BACKGROUND_SYNC removals too (a synthetic stamped rec)' {
            foreach ($t in 'NO_ACTIVITY', 'BACKGROUND_SYNC') {
                $prior = @{ $t = @([PSCustomObject]@{ Savings = [decimal]430.20; Metadata = @{ HoldBlocked = $true } }) }
                Test-AnyFullRemovalClaimed $prior -HoldSafe | Should -BeFalse -Because "$t stamped as hold-blocked is no claim against a hold-safe card"
                Test-AnyFullRemovalClaimed $prior | Should -BeTrue -Because "and without the switch it is a flat removal like any other"
            }
        }
        It 'a flat NO_ACTIVITY with a stamp of $false, no stamp, or no Metadata property is still a claim with the switch' {
            Test-AnyFullRemovalClaimed @{ 'NO_ACTIVITY' = @([PSCustomObject]@{ Savings = [decimal]430.20; Metadata = @{ HoldBlocked = $false } }) } -HoldSafe | Should -BeTrue
            Test-AnyFullRemovalClaimed @{ 'NO_ACTIVITY' = @([PSCustomObject]@{ Savings = [decimal]430.20; Metadata = @{} }) } -HoldSafe | Should -BeTrue
            Test-AnyFullRemovalClaimed @{ 'NO_ACTIVITY' = @([PSCustomObject]@{ Savings = [decimal]430.20 }) } -HoldSafe | Should -BeTrue
        }
        It 'two NO_ACTIVITY recs, one stamped and one not, are a claim with the switch' {
            $prior = @{ 'NO_ACTIVITY' = @(
                [PSCustomObject]@{ Savings = [decimal]430.20; Metadata = @{ HoldBlocked = $true } },
                [PSCustomObject]@{ Savings = [decimal]430.20; Metadata = @{} }
            ) }
            Test-AnyFullRemovalClaimed $prior -HoldSafe | Should -BeTrue
        }
        It 'the RIGHT-SIZE reading is untouched: a NoActRightsizeSave card is no claim with or without the switch' {
            $prior = @{ 'NO_ACTIVITY' = @([PSCustomObject]@{ Savings = [decimal]280.00; Metadata = @{ 'NoActRightsizeSave' = [decimal]280.00 } }) }
            Test-AnyFullRemovalClaimed $prior | Should -BeFalse
            Test-AnyFullRemovalClaimed $prior -HoldSafe | Should -BeFalse
        }
    }
}

Describe 'Get-DuplicateNameLookup' {
    It 'Groups two members sharing a normalized display name' {
        $lkpUserObj = @{
            'jane.smith@contoso.com'  = [PSCustomObject]@{ DisplayName = 'Jane Smith'; UserType = 'Member' }
            'jane.smith2@contoso.com' = [PSCustomObject]@{ DisplayName = '  jane smith  '; UserType = 'Member' }
            'bob.jones@contoso.com'   = [PSCustomObject]@{ DisplayName = 'Bob Jones'; UserType = 'Member' }
        }
        $lkpMailboxType = @{}
        $userLicenseMap = @{
            'jane.smith@contoso.com'  = 'SPE_E3'
            'jane.smith2@contoso.com' = 'SPE_E3'
            'bob.jones@contoso.com'   = 'SPE_E3'
        }
        $result = Get-DuplicateNameLookup -LkpUserObj $lkpUserObj -LkpMailboxType $lkpMailboxType -UserLicenseMap $userLicenseMap
        $result.ContainsKey('jane smith') | Should -Be $true
        $result['jane smith'].Count | Should -Be 2
        $result.ContainsKey('bob jones') | Should -Be $false
    }
    It 'Excludes Guest users from grouping' {
        $lkpUserObj = @{
            'jane.smith@contoso.com'    = [PSCustomObject]@{ DisplayName = 'Jane Smith'; UserType = 'Member' }
            'jane.smith@partner.com'    = [PSCustomObject]@{ DisplayName = 'Jane Smith'; UserType = 'Guest' }
        }
        $userLicenseMap = @{
            'jane.smith@contoso.com' = 'SPE_E3'
            'jane.smith@partner.com' = 'SPE_E3'
        }
        $result = Get-DuplicateNameLookup -LkpUserObj $lkpUserObj -LkpMailboxType @{} -UserLicenseMap $userLicenseMap
        $result.ContainsKey('jane smith') | Should -Be $false
    }
    It 'Excludes room, equipment, and shared mailboxes from grouping' {
        $lkpUserObj = @{
            'jane.smith@contoso.com'   = [PSCustomObject]@{ DisplayName = 'Jane Smith'; UserType = 'Member' }
            'conf.room1@contoso.com'   = [PSCustomObject]@{ DisplayName = 'Jane Smith'; UserType = 'Member' }
        }
        $lkpMailboxType = @{ 'conf.room1@contoso.com' = 'RoomMailbox' }
        $userLicenseMap = @{
            'jane.smith@contoso.com' = 'SPE_E3'
            'conf.room1@contoso.com' = 'SPE_E3'
        }
        $result = Get-DuplicateNameLookup -LkpUserObj $lkpUserObj -LkpMailboxType $lkpMailboxType -UserLicenseMap $userLicenseMap
        $result.ContainsKey('jane smith') | Should -Be $false
    }
    It 'Returns an empty hashtable when no duplicates exist' {
        $lkpUserObj = @{ 'jane.smith@contoso.com' = [PSCustomObject]@{ DisplayName = 'Jane Smith'; UserType = 'Member' } }
        $userLicenseMap = @{ 'jane.smith@contoso.com' = 'SPE_E3' }
        $result = Get-DuplicateNameLookup -LkpUserObj $lkpUserObj -LkpMailboxType @{} -UserLicenseMap $userLicenseMap
        $result.Count | Should -Be 0
    }
    It 'Skips entries with a null or empty DisplayName' {
        $lkpUserObj = @{
            'jane.smith@contoso.com' = [PSCustomObject]@{ DisplayName = $null; UserType = 'Member' }
            'bob.jones@contoso.com'  = [PSCustomObject]@{ DisplayName = ''; UserType = 'Member' }
        }
        $userLicenseMap = @{
            'jane.smith@contoso.com' = 'SPE_E3'
            'bob.jones@contoso.com'  = 'SPE_E3'
        }
        { Get-DuplicateNameLookup -LkpUserObj $lkpUserObj -LkpMailboxType @{} -UserLicenseMap $userLicenseMap } | Should -Not -Throw
        (Get-DuplicateNameLookup -LkpUserObj $lkpUserObj -LkpMailboxType @{} -UserLicenseMap $userLicenseMap).Count | Should -Be 0
    }
    It 'Excludes an unlicensed user from the cluster, leaving the licensed remainder below the 2-member threshold' {
        # An unlicensed name-match isn't the signal 273-DuplicatePersonReview is for --
        # its rec text asserts the match is "another licensed account" in the tenant.
        $lkpUserObj = @{
            'jane.smith@contoso.com'  = [PSCustomObject]@{ DisplayName = 'Jane Smith'; UserType = 'Member' }
            'jane.smith2@contoso.com' = [PSCustomObject]@{ DisplayName = 'Jane Smith'; UserType = 'Member' }
        }
        $userLicenseMap = @{
            'jane.smith@contoso.com'  = 'SPE_E3'
            'jane.smith2@contoso.com' = '[UNLICENSED]'
        }
        $result = Get-DuplicateNameLookup -LkpUserObj $lkpUserObj -LkpMailboxType @{} -UserLicenseMap $userLicenseMap
        $result.ContainsKey('jane smith') | Should -Be $false
    }
    It 'Excludes admin accounts from clusters via -ExcludeAdminUpns (deliberate admin/productivity pairs are not duplicate-person evidence)' {
        $lkpUserObj = @{
            'admjdoe@c.com' = [PSCustomObject]@{ DisplayName = 'John Doe'; UserType = 'Member' }
            'jdoe@c.com'    = [PSCustomObject]@{ DisplayName = 'John Doe'; UserType = 'Member' }
            'asmith@c.com'  = [PSCustomObject]@{ DisplayName = 'Ann Smith'; UserType = 'Member' }
            'asmith2@c.com' = [PSCustomObject]@{ DisplayName = 'Ann Smith'; UserType = 'Member' }
        }
        $userLicenseMap = @{
            'admjdoe@c.com' = 'ENTERPRISEPACK'
            'jdoe@c.com'    = 'ENTERPRISEPACK'
            'asmith@c.com'  = 'ENTERPRISEPACK'
            'asmith2@c.com' = 'ENTERPRISEPACK'
        }
        $result = Get-DuplicateNameLookup -LkpUserObj $lkpUserObj -LkpMailboxType @{} -UserLicenseMap $userLicenseMap -ExcludeAdminUpns @('admjdoe@c.com')
        $result.ContainsKey('john doe') | Should -BeFalse -Because 'the admin twin is excluded, so the John Doe cluster falls below 2'
        $result.ContainsKey('ann smith') | Should -BeTrue -Because 'a genuine non-admin pair still fires'
        $result['ann smith'] | Should -HaveCount 2
    }
    It '-ExcludeAdminUpns matches case-insensitively and an empty list keeps the old behaviour' {
        $lkpUserObj = @{
            'ADMJDOE@C.COM' = [PSCustomObject]@{ DisplayName = 'John Doe'; UserType = 'Member' }
            'jdoe@c.com'    = [PSCustomObject]@{ DisplayName = 'John Doe'; UserType = 'Member' }
        }
        $userLicenseMap = @{
            'ADMJDOE@C.COM' = 'ENTERPRISEPACK'
            'jdoe@c.com'    = 'ENTERPRISEPACK'
        }
        (Get-DuplicateNameLookup -LkpUserObj $lkpUserObj -LkpMailboxType @{} -UserLicenseMap $userLicenseMap -ExcludeAdminUpns @('admjdoe@c.com')).Count | Should -Be 0
        (Get-DuplicateNameLookup -LkpUserObj $lkpUserObj -LkpMailboxType @{} -UserLicenseMap $userLicenseMap).ContainsKey('john doe') | Should -BeTrue
    }
    It '-ExcludeAdminUpns fails OPEN on an explicit null (an absent admin set excludes nobody, never throws)' {
        # The orchestrator builds the set from three independently-guarded Entra lookups; a
        # caller handing over a null must degrade to "exclude nobody", not abort the run.
        $lkpUserObj = @{
            'jane.smith@contoso.com'  = [PSCustomObject]@{ DisplayName = 'Jane Smith'; UserType = 'Member' }
            'jane.smith2@contoso.com' = [PSCustomObject]@{ DisplayName = 'Jane Smith'; UserType = 'Member' }
        }
        $userLicenseMap = @{ 'jane.smith@contoso.com' = 'SPE_E3'; 'jane.smith2@contoso.com' = 'SPE_E3' }
        { Get-DuplicateNameLookup -LkpUserObj $lkpUserObj -LkpMailboxType @{} -UserLicenseMap $userLicenseMap -ExcludeAdminUpns $null } | Should -Not -Throw
        $result = Get-DuplicateNameLookup -LkpUserObj $lkpUserObj -LkpMailboxType @{} -UserLicenseMap $userLicenseMap -ExcludeAdminUpns $null
        $result.ContainsKey('jane smith') | Should -BeTrue -Because 'a null admin set excludes nobody, so the genuine pair still clusters'
    }
}

Describe 'M365SkuPricing.csv -- July 2026 CSP price reconciliation' {
    # PR #21 (2026-07-06) applied Microsoft's announced USD percentage increases to the
    # prior EUR rows as PROVISIONAL prices, pending "the real CSP EUR list" (its own
    # tracked follow-up). Bruno supplied that real list on 2026-07-13
    # (xSP_pricelist_July_27512.xlsx); these pins now assert the real CSP List Price
    # (Corporate agreement, 1-Year term, billed per Month, qty 1 -- confirmed as our
    # basis by cross-checking two independently Bruno-confirmed prices, SPB and
    # VISIOCLIENT, both of which track List Price rather than the CSP's wholesale Buy
    # Price). SPE_E5_NOPSTNCONF has no matching offer in the CSP list under any
    # wording tried -- Bruno confirmed its PR #21 value directly instead (see its
    # dedicated test below). Microsoft_365_E3_(no_Teams)/Microsoft_365_E5_(no_Teams)
    # likewise had no standard catalog offer (only a bespoke-looking "... Custom"
    # variant) -- Bruno also confirmed those directly (2026-07-13).
    BeforeAll {
        $repoRoot = Split-Path $PSScriptRoot -Parent
        $script:prices = (Initialize-SkuData -ScriptRoot $repoRoot -WarningAction SilentlyContinue).MonthlyPrices
    }

    It 'Enterprise suites carry the real CSP List Price' {
        $script:prices['ENTERPRISEPACK']               | Should -Be ([decimal]27.58)
        $script:prices['ENTERPRISEPREMIUM']            | Should -Be ([decimal]43.49)
        $script:prices['ENTERPRISEPREMIUM_NOPSTNCONF'] | Should -Be ([decimal]43.49)
        $script:prices['SPE_E3']                       | Should -Be ([decimal]39.67)
        $script:prices['SPE_E5']                       | Should -Be ([decimal]61.04)
    }

    It 'Enterprise alias rows stay in lockstep with their canonical rows' {
        $script:prices['MICROSOFT365_E3'] | Should -Be $script:prices['SPE_E3']
        $script:prices['MICROSOFT365_E5'] | Should -Be $script:prices['SPE_E5']
    }

    It 'WIN_ENT_E5 carries the Bruno-confirmed CSP price (2026-07-21 -- closes the PR #101/D3 gap that kept 215 silent for its holders)' {
        $script:prices['WIN_ENT_E5'] | Should -Be ([decimal]14.59)
    }

    It 'No-Teams enterprise variants carry the real CSP List Price' {
        $script:prices['O365_w/o_Teams_Bundle_E3'] | Should -Be ([decimal]19.79)
        # BF-159: the 'O365_w/o_Teams_Bundle_E5' row was DELETED. Unlike its E3 sibling
        # above, that spelling exists in no Microsoft catalogue and in no part of
        # M365SkuData.json -- it was a typo whose only effect was to price a partnumber
        # nobody can hold, which is precisely what let TargetLicense emit it while the
        # 2.2.3 own-row drift pin stayed green. The real Learn String ID
        # 'Office_365_w/o_Teams_Bundle_E5' is pinned at the same 35.71 further down.
        # O365_w/o_Teams_Bundle_M5 ("Microsoft 365 E5 EEA (no Teams)") had no price row
        # at all before this reconciliation -- added new.
        $script:prices['O365_w/o_Teams_Bundle_M5'] | Should -Be ([decimal]53.25)
        # A new distinctly-priced SKU found during the sweep, not part of PR #21's
        # original scope: "Microsoft 365 E5 EEA (no Teams) without Audio Conferencing"
        # prices identically to its with-audio-conferencing sibling above -- the CSP
        # list shows no discount for dropping Audio Conferencing on either the O365 or
        # M365 no-Teams EEA bundles (see ENTERPRISEPREMIUM vs ENTERPRISEPREMIUM_NOPSTNCONF
        # above, which are likewise identical).
        $script:prices['Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing'] | Should -Be ([decimal]53.25)
    }

    It 'Item 6 -- Group-A EEA no-Teams base rows are priced at their Bruno/CSP-confirmed values (2026-07-21)' {
        # These six EEA-unbundled "no Teams" base partnumbers are the exact spellings the
        # forthcoming target-license right-sizing model reads (current-base isolation +
        # Resolve-TargetBaseSku). Get-SkuMonthlyPrice has NO alias fallback (held spelling
        # -> zero-width-stripped held -> [decimal]0.00; in Helpers.psm1), so until a row
        # exists under each spelling a holder of one of these SKUs reads as UNPRICED (EUR 0.00)
        # and surfaces in the pricing-gap warning. Pricing each spelling moves it from 0 to its
        # real rate (an INCREASE, e.g. Office_365_E3_(no_Teams) -> 19.79). Values are the
        # Bruno/CSP-confirmed 2026-07-21 CSP List Prices.
        $script:prices['Office_365_w/o_Teams_Bundle_E1']                 | Should -Be ([decimal]5.88)
        $script:prices['Office_365_w/o_Teams_Bundle_Business_Standard']  | Should -Be ([decimal]10.83)
        $script:prices['Office_365_w/o_Teams_Bundle_E5']                 | Should -Be ([decimal]35.71)
        $script:prices['Microsoft_365_Business_Standard_EEA_(no_Teams)'] | Should -Be ([decimal]10.83)
        $script:prices['Office_365_E3_(no_Teams)']                       | Should -Be ([decimal]19.79)
        # Note the literal SPACE (not underscore) in this legacy Business Basic spelling --
        # it is a real planCapabilityAliases key (in M365SkuData.json) and must be priced verbatim.
        $script:prices['Microsoft_365_Business_Basic_(no Teams)']        | Should -Be ([decimal]4.90)
        # Distinct-rate guard: each held no-Teams row is priced at its OWN rate, distinct from
        # its with-Teams sibling -- a data-entry sanity check (a copy-paste of the with-Teams
        # price would be wrong; the no-Teams variant is genuinely cheaper).
        $script:prices['Office_365_E3_(no_Teams)']       | Should -Not -Be $script:prices['ENTERPRISEPACK']  # 19.79 vs 27.58
        $script:prices['Office_365_w/o_Teams_Bundle_E1'] | Should -Not -Be $script:prices['STANDARDPACK']    # 5.88 vs 8.70
    }

    It 'Item 6 rows price identically to their already-priced sibling spellings (twin lockstep)' {
        # Every added row equals a sibling spelling of the SAME commercial product that was
        # already priced and pinned above, so the added value can never silently drift from
        # its confirmed twin.
        $script:prices['Office_365_w/o_Teams_Bundle_E1']                 | Should -Be $script:prices['Office_365_E1_(no_Teams)']                  # 5.88
        $script:prices['Office_365_w/o_Teams_Bundle_Business_Standard']  | Should -Be $script:prices['MICROSOFT_365_BUSINESS_STANDARD_NO_TEAMS']  # 10.83
        $script:prices['Microsoft_365_Business_Standard_EEA_(no_Teams)'] | Should -Be $script:prices['MICROSOFT_365_BUSINESS_STANDARD_NO_TEAMS']  # 10.83
        # BF-159: this row's former twin ('O365_w/o_Teams_Bundle_E5') was a typo with no
        # catalogue existence and has been deleted, so there is no sibling spelling of the
        # SAME product left to lock against. Its absolute value stays pinned above
        # (35.71); what remains worth asserting here is that it is NOT a copy of the
        # with-Teams Office 365 E5 rate -- the no-Teams variant is genuinely cheaper, and a
        # copy-paste of ENTERPRISEPREMIUM is the data-entry slip this block exists to catch.
        $script:prices['Office_365_w/o_Teams_Bundle_E5']                 | Should -Not -Be $script:prices['ENTERPRISEPREMIUM']                   # 35.71 vs 43.49
        $script:prices['Office_365_E3_(no_Teams)']                       | Should -Be $script:prices['O365_w/o_Teams_Bundle_E3']                  # 19.79
        $script:prices['Microsoft_365_Business_Basic_(no Teams)']        | Should -Be $script:prices['Microsoft_365_Business_Basic_EEA_(no_Teams)'] # 4.90
    }

    It 'Frontline suites carry the real CSP List Price' {
        $script:prices['M365_F1']                          | Should -Be ([decimal]2.73)
        $script:prices['SPE_F1']                           | Should -Be ([decimal]9.09)
        $script:prices['Microsoft_365_F1_EEA_(no_Teams)']  | Should -Be ([decimal]2.27)
        $script:prices['Microsoft_365_F3_EEA_(no_Teams)']  | Should -Be ([decimal]8.12)
        # M365_F1_COMM is the same product on a different channel partnumber
        # (planCapabilityAliases maps it to M365_F1) -- same List Price as M365_F1.
        $script:prices['M365_F1_COMM']                     | Should -Be ([decimal]2.73)
    }

    It 'Business suites carry the real CSP List Price (Premium/SPB untouched -- not part of the July 2026 announcement)' {
        $script:prices['M365_BUSINESS_BASIC']    | Should -Be ([decimal]6.37)
        $script:prices['M365_BUSINESS_STANDARD'] | Should -Be ([decimal]12.74)
        $script:prices['SPB']                    | Should -Be ([decimal]19.10)
        $script:prices['Microsoft_365_Business_Basic_EEA_(no_Teams)']  | Should -Be ([decimal]4.90)
        # Untouched by this reconciliation -- not one of the SKUs PR #21 originally priced.
        $script:prices['MICROSOFT_365_BUSINESS_STANDARD_NO_TEAMS']     | Should -Be ([decimal]10.83)
    }

    It 'Business legacy alias rows stay in lockstep with their modern rows' {
        $script:prices['O365_BUSINESS_ESSENTIALS'] | Should -Be $script:prices['M365_BUSINESS_BASIC']
        $script:prices['SMB_BUSINESS_ESSENTIALS']  | Should -Be $script:prices['M365_BUSINESS_BASIC']
        $script:prices['O365_BUSINESS_PREMIUM']    | Should -Be $script:prices['M365_BUSINESS_STANDARD']
        # SMB_BUSINESS_PREMIUM ("Microsoft 365 Business Standard - Prepaid Legacy" per
        # Microsoft's own licensing-service-plan-reference, despite the misleading
        # "PREMIUM" token in the partnumber -- confirmed against Learn, not SPB) has no
        # matching Corporate/1-Year/per-Month offer of its own (prepaid-legacy uses a
        # different billing structure) -- deliberately left aliased to Business
        # Standard's price, unchanged by this reconciliation.
        $script:prices['SMB_BUSINESS_PREMIUM'] | Should -Be ([decimal]12.10)
    }

    It 'Apps SKUs carry the real CSP List Price' {
        $script:prices['O365_BUSINESS']      | Should -Be ([decimal]11.55)
        $script:prices['SMB_BUSINESS']       | Should -Be ([decimal]11.55)
        $script:prices['OFFICESUBSCRIPTION'] | Should -Be ([decimal]16.17)
    }

    It 'Security and identity standalones carry the real CSP List Price' {
        $script:prices['EMS']               | Should -Be ([decimal]10.92)
        $script:prices['EMSPREMIUM']        | Should -Be ([decimal]16.38)
        $script:prices['AAD_PREMIUM']       | Should -Be ([decimal]6.41)
        $script:prices['AAD_PREMIUM_P2']    | Should -Be ([decimal]9.14)
        $script:prices['WIN10_PRO_ENT_SUB'] | Should -Be ([decimal]6.93)
    }

    It 'WIN10_VDA_E3 uses its OWN distinct CSP offer, not the per-user WIN10_PRO_ENT_SUB price' {
        # PR #21 assumed the per-device VDA row moved with the same announced
        # percentage as the per-user row (no VDA-specific offer was known at the time).
        # The real CSP list has a genuinely separate, more expensive offer for VDA
        # ("Windows 10/11 Enterprise E3 VDA", List 15.12) distinct from the per-user
        # "Windows 10/11 Enterprise E3" (List 6.93) -- confirms these were never meant
        # to track together.
        $script:prices['WIN10_VDA_E3'] | Should -Be ([decimal]15.12)
        $script:prices['WIN10_VDA_E5'] | Should -Be ([decimal]13.55)
        $script:prices['WIN10_VDA_E3'] | Should -Not -Be $script:prices['WIN10_PRO_ENT_SUB']
    }

    It 'SPE_E5_NOPSTNCONF -- no matching CSP offer found under any wording; Bruno confirmed the PR #21 %-derived value directly' {
        # Exhaustively searched the CSP list (exact product name, broad regex across
        # every Offer name, and a scan for the value itself) -- none turned up a
        # standalone, non-EEA "Microsoft 365 E5 without Audio Conferencing" catalog
        # offer. Bruno confirmed 54.60/mo is correct as-is (2026-07-13) even though no
        # CSP row backs it, so this stays a direct confirmation, not a CSP cross-check.
        $script:prices['SPE_E5_NOPSTNCONF'] | Should -Be ([decimal]54.60)
    }

    It 'Microsoft 365 E3/E5 (no Teams), non-EEA -- Bruno-confirmed prices (2026-07-13)' {
        # No standard catalog offer exists for either in the CSP export -- only a
        # "... Custom" variant, which reads as bespoke/negotiated pricing rather than a
        # comparable list rate. Bruno confirmed these directly instead:
        # Microsoft_365_E3_(no_Teams) = 36.43 (matches the Custom offer's Month-to-Month
        # term rate, not the 1-Year term rate used everywhere else in this file --
        # accepted as authoritative since it's a direct confirmation, not re-derived).
        # Microsoft_365_E5_(no_Teams) = same as its EEA sibling
        # (O365_w/o_Teams_Bundle_M5, 53.25) -- Bruno confirmed the two price identically.
        $script:prices['Microsoft_365_E3_(no_Teams)'] | Should -Be ([decimal]36.43)
        $script:prices['Microsoft_365_E5_(no_Teams)']  | Should -Be ([decimal]53.25)
        $script:prices['Microsoft_365_E5_(no_Teams)']  | Should -Be $script:prices['O365_w/o_Teams_Bundle_M5']
    }

    It 'SKUs outside the announcement are unchanged (guards against fat-fingering neighbors)' {
        $script:prices['STANDARDPACK']  | Should -Be ([decimal]8.70)   # O365 E1: announced "no change"
        $script:prices['DESKLESSPACK']  | Should -Be ([decimal]3.68)   # O365 F3: not in the announcement
        $script:prices['ATP_ENTERPRISE'] | Should -Be ([decimal]1.73)
        # Purview Suite / Defender Suite are RENAMES of these SKUs with no derivable
        # percentage ("new pricing", no prior listed) -- EUR rows deliberately kept.
        $script:prices['IDENTITY_THREAT_PROTECTION']        | Should -Be ([decimal]10.40)
        $script:prices['INFORMATION_PROTECTION_COMPLIANCE'] | Should -Be ([decimal]10.40)
    }
}

Describe 'Get-ComplianceNettingAddon (RC5 single source of truth for MDO/Entra-P1 netting legs)' {
    BeforeAll {
        # populate module-scoped $script:SkuData so Get-SkuMonthlyPrice returns real prices
        Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue | Out-Null
    }
    It 'MDO leg alone returns the ATP_ENTERPRISE price and the canonical MDO label (guards the historical wrong-product drift)' {
        $r = Get-ComplianceNettingAddon -AddCaLeg $false -AddMdoLeg $true
        (Get-SkuMonthlyPrice 'ATP_ENTERPRISE') | Should -BeGreaterThan 0   # not vacuously 0==0
        $r.MonthlyAddon | Should -Be (Get-SkuMonthlyPrice 'ATP_ENTERPRISE')
        $r.MonthlyAddon | Should -Not -Be (Get-SkuMonthlyPrice 'MDE_LITE') # must NOT price Defender for Endpoint
        $r.DepParts     | Should -Be @('Defender for Office 365 coverage (MDO P1)')
    }
    It 'CA leg alone returns the AAD_PREMIUM price and the Entra ID P1 label' {
        $r = Get-ComplianceNettingAddon -AddCaLeg $true -AddMdoLeg $false
        $r.MonthlyAddon | Should -Be (Get-SkuMonthlyPrice 'AAD_PREMIUM')
        $r.DepParts     | Should -Be @('Conditional Access (Entra ID P1)')
    }
    It 'Both legs sum the two prices and return both labels in CA-then-MDO order' {
        $r = Get-ComplianceNettingAddon -AddCaLeg $true -AddMdoLeg $true
        $r.MonthlyAddon | Should -Be ((Get-SkuMonthlyPrice 'AAD_PREMIUM') + (Get-SkuMonthlyPrice 'ATP_ENTERPRISE'))
        $r.DepParts     | Should -Be @('Conditional Access (Entra ID P1)', 'Defender for Office 365 coverage (MDO P1)')
    }
    It 'Neither leg returns a typed [decimal] 0 and an empty label set (so Math.Max([decimal]0,..) stays decimal)' {
        $r = Get-ComplianceNettingAddon -AddCaLeg $false -AddMdoLeg $false
        $r.MonthlyAddon | Should -Be ([decimal]0)
        $r.MonthlyAddon.GetType().Name | Should -Be 'Decimal'
        @($r.DepParts).Count | Should -Be 0
    }
}

Describe 'Initialize-SkuData exports BusinessStandardNoTeamsSkus (RC4)' {
    It 'Contains the three no-Teams Business Standard variants and excludes the with-Teams ones' {
        $repoRoot = Split-Path $PSScriptRoot -Parent
        $sku = Initialize-SkuData -ScriptRoot $repoRoot -WarningAction SilentlyContinue
        $sku.BusinessStandardNoTeamsSkus | Should -Contain 'MICROSOFT_365_BUSINESS_STANDARD_NO_TEAMS'
        $sku.BusinessStandardNoTeamsSkus | Should -Contain 'Microsoft_365_Business_Standard_EEA_(no_Teams)'
        $sku.BusinessStandardNoTeamsSkus | Should -Contain 'Office_365_w/o_Teams_Bundle_Business_Standard'
        # the with-Teams Standard SKUs must NOT be in the no-Teams list
        $sku.BusinessStandardNoTeamsSkus | Should -Not -Contain 'M365_BUSINESS_STANDARD'
        $sku.BusinessStandardNoTeamsSkus | Should -Not -Contain 'O365_BUSINESS_PREMIUM'
    }
}

Describe 'Get-StandaloneAppsSkus (CodeRabbit DRY finding, PR #46)' {
    It 'Returns the three standalone Apps SKU literals, shared by 080/082/279' {
        $skus = Get-StandaloneAppsSkus
        $skus | Should -Contain 'OFFICESUBSCRIPTION'
        $skus | Should -Contain 'O365_BUSINESS'
        $skus | Should -Contain 'SMB_BUSINESS'
        $skus.Count | Should -Be 3
    }
}

Describe 'Get-WindowsStandaloneSkus (Task D3 -- centralizes the 215-WindowsLicenseWaste inline list)' {
    It 'Returns the pre-existing 4 spellings plus the Learn-verified WIN_ENT_E5 addition' {
        $skus = Get-WindowsStandaloneSkus
        $skus | Should -Contain 'WIN10_PRO_ENT_SUB'
        $skus | Should -Contain 'WIN10_VDA_E5'
        $skus | Should -Contain 'WIN10_VDA_E3'
        $skus | Should -Contain 'E3_VDA_only'
        $skus | Should -Contain 'WIN_ENT_E5'
        $skus.Count | Should -Be 5
    }
}

Describe 'Get-IntuneStandaloneSkus (Task D3 -- centralizes the 225/227 duplicated inline list)' {
    It 'Returns the pre-existing 7 spellings plus the Learn-verified GOV/VL additions (verified finding #17)' {
        $skus = Get-IntuneStandaloneSkus
        $skus | Should -Contain 'INTUNE_A'
        $skus | Should -Contain 'INTUNE_A_D'
        $skus | Should -Contain 'EMS'
        $skus | Should -Contain 'EMSPREMIUM'
        $skus | Should -Contain 'INTUNE_SMB'
        $skus | Should -Contain 'INTUNE_P1'
        $skus | Should -Contain 'INTUNE_EDU'
        $skus | Should -Contain 'INTUNE_A_GOV'
        $skus | Should -Contain 'INTUNE_A_D_GOV'
        $skus | Should -Contain 'INTUNE_A_VL'
        $skus.Count | Should -Be 10
    }
}

Describe 'Windows/Intune standalone SKU drift-guard (Task D3)' {
    # Rationale: 215-WindowsLicenseWaste.ps1 / 225-IntuneShelfware.ps1 / 227-IntuneEnrollmentGap.ps1
    # used to carry independent inline copies of these lists with a "keep in sync" comment --
    # exactly the drift that caused verified finding #17 (227 silently missed the GOV/VL Intune
    # spellings and booked a false compliance cost against a correctly-licensed INTUNE_A_GOV
    # holder). Get-WindowsStandaloneSkus / Get-IntuneStandaloneSkus are now the single source of
    # truth, but a helper list is only as good as its own upkeep -- this test re-derives the same
    # drift risk one level up: a FUTURE M365SkuData.json addition for a standalone Windows/Intune
    # SKU that nobody remembers to also add to the helper.
    #
    # Pattern scoping (deliberately narrow, matched by FRIENDLY NAME text, not by partnumber
    # prefix -- INTUNE_ADVANCED_ANALYTICS / INTUNE_SUITE / INTUNE_P2 / INTUNE_REMOTE_HELP /
    # INTUNE_CLOUD_PKI / INTUNE_EAM / INTUNE_EPM all share the "INTUNE_" partnumber prefix with
    # the genuine standalone SKUs but are Intune Suite ADD-ON COMPONENTS, not a standalone base
    # Intune entitlement a user holds on its own -- catching those here would be a false-positive
    # drift alarm, not a real gap):
    #   - Windows: friendly name is exactly "Windows 10/11 Enterprise E3"/"E5", or that with a
    #     " VDA" or " (Original)" suffix (E3_VDA_only / WIN_ENT_E5's own spellings) -- EXCLUDES
    #     the education A3/A5-for-faculty/-students variants and any GCC/Government Windows
    #     Enterprise spelling (neither Learn-verified for this list; a future addition there
    #     needs its own verification pass, not silent inclusion via a broad regex).
    #   - Intune: friendly name is the bare "Intune"/"Intune for Education", or "Microsoft
    #     Intune" followed by Device/Device-for-Government/Government/SMB/Plan-1-A-VL --
    #     EXCLUDES Suite-level add-on components (Plan 2, Remote Help, Advanced Analytics,
    #     Cloud PKI, EAM, EPM, Suite itself, Tunnel) AND deliberately excludes the
    #     INTUNE_A_VL_USGOV_GCCHIGH sovereign-cloud variant of INTUNE_A_VL -- Learn-verified
    #     as real during Task D3 but out of the brief's scoped addition list (INTUNE_A_GOV /
    #     INTUNE_A_D_GOV / INTUNE_A_VL only); a future GCCHIGH/sovereign-cloud pass should
    #     verify and widen this deliberately, not be silently swept in by a broad regex.
    BeforeAll {
        $script:d3SkuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue
        $script:windowsNamePattern = '^Windows 10/11 Enterprise E[35]( VDA| \(Original\))?$'
        $script:intuneNamePattern  = '^(Intune|Intune for Education|Microsoft Intune( Device( for Government)?| Government| SMB| Plan 1 A VL))$'
    }

    It 'Every M365SkuData.json friendly name matching the standalone Windows pattern is in Get-WindowsStandaloneSkus' {
        $helperList = Get-WindowsStandaloneSkus
        $missing = @()
        foreach ($kv in $script:d3SkuData.FriendlyNames.GetEnumerator()) {
            if ($kv.Value -match $script:windowsNamePattern -and $kv.Key -notin $helperList) {
                $missing += $kv.Key
            }
        }
        $missing | Should -BeNullOrEmpty -Because "these SKUs match the standalone Windows Enterprise E3/E5 naming pattern but are missing from Get-WindowsStandaloneSkus: $($missing -join ', ')"
    }

    It 'Every M365SkuData.json friendly name matching the standalone Intune pattern is in Get-IntuneStandaloneSkus' {
        $helperList = Get-IntuneStandaloneSkus
        $missing = @()
        foreach ($kv in $script:d3SkuData.FriendlyNames.GetEnumerator()) {
            if ($kv.Value -match $script:intuneNamePattern -and $kv.Key -notin $helperList) {
                $missing += $kv.Key
            }
        }
        $missing | Should -BeNullOrEmpty -Because "these SKUs match the standalone Intune naming pattern but are missing from Get-IntuneStandaloneSkus: $($missing -join ', ')"
    }

    It 'Sanity: the Windows pattern does not match education A3/A5 variants (documents the intentional exclusion)' {
        $script:d3SkuData.FriendlyNames['WIN10_ENT_A3_FAC'] | Should -Not -Match $script:windowsNamePattern
    }

    It 'Sanity: the Windows pattern does not match the GCC-compatible variant (documents the intentional exclusion -- WINE5_GCC_COMPAT is VDA-channel per Learn, out of 215''s standalone scope)' {
        $script:d3SkuData.FriendlyNames['WINE5_GCC_COMPAT'] | Should -Not -BeNullOrEmpty
        $script:d3SkuData.FriendlyNames['WINE5_GCC_COMPAT'] | Should -Not -Match $script:windowsNamePattern
    }

    It 'Sanity: the Intune pattern does not match Intune Suite add-on components (documents the intentional exclusion)' {
        $script:d3SkuData.FriendlyNames['INTUNE_SUITE'] | Should -Not -Match $script:intuneNamePattern
        $script:d3SkuData.FriendlyNames['INTUNE_P2'] | Should -Not -Match $script:intuneNamePattern
    }

    It 'Sanity: the Intune pattern does not match the INTUNE_A_VL_USGOV_GCCHIGH sovereign-cloud variant (documents the intentional exclusion)' {
        $script:d3SkuData.FriendlyNames['INTUNE_A_VL_USGOV_GCCHIGH'] | Should -Not -Match $script:intuneNamePattern
    }
}

Describe 'Get-StandaloneEntraP1Note (CodeRabbit DRY finding, PR #54)' {
    It 'Returns the disclosure sentence when AAD_PREMIUM is held' {
        $note = Get-StandaloneEntraP1Note -SkuList @('ENTERPRISEPACK', 'AAD_PREMIUM')
        $note | Should -Match 'separate Microsoft Entra ID P1'
        $note | Should -Match 'independent of Office 365 E3'
    }

    It 'Returns an empty string when AAD_PREMIUM is not held' {
        Get-StandaloneEntraP1Note -SkuList @('ENTERPRISEPACK') | Should -Be ''
    }
}

Describe 'Get-CopilotCoHeldNote (task C8, twin of Get-StandaloneEntraP1Note; fix wave 1, 2026-07-25)' {
    BeforeAll {
        # Real SkuData needed for FIX 2 (Business-family target membership) and FIX 3
        # (canonical Copilot-SKU lists) -- mirrors Get-TeamsDependentAddonNote's own
        # Describe block idiom (Helpers.Tests.ps1, $script:tdaSkuData).
        $script:cpSkuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
    }

    It 'Returns the disclosure when Microsoft_365_Copilot is co-held (full edition, no -TargetSku needed)' {
        $n = Get-CopilotCoHeldNote -SkuList @('SPE_E3', 'Microsoft_365_Copilot') -TargetName 'Office 365 E1'
        $n | Should -Match 'Microsoft 365 Copilot'
        $n | Should -Match 'remains supported on Office 365 E1'
        $n | Should -Match 'desktop'
    }

    It 'Returns the disclosure when the Business-flavored Microsoft_365_Copilot_Business is co-held on a Business-family target' {
        # FIX 2: the Business edition's reassurance now requires -TargetSku to confirm
        # target-family eligibility -- O365_BUSINESS_ESSENTIALS (Microsoft 365 Business
        # Basic) is genuinely on Learn's Copilot-Business eligible-base list.
        $n = Get-CopilotCoHeldNote -SkuList @('SPB', 'Microsoft_365_Copilot_Business') -TargetSku 'O365_BUSINESS_ESSENTIALS' -TargetName 'Business Basic' -SkuData $script:cpSkuData
        $n | Should -Match 'Microsoft 365 Copilot'
        $n | Should -Match 'remains supported on Business Basic'
    }

    It 'Returns empty when no Copilot SKU is held' {
        Get-CopilotCoHeldNote -SkuList @('SPE_E3') -TargetName 'Office 365 E1' | Should -Be ''
    }

    It 'Does NOT fire on SPE_E3_RPA1 -- a full E3 Unattended-RPA suite, not an interactive Copilot add-on (026-NonHumanAddon precedent)' {
        # SPE_E3_RPA1 is a full E3 Unattended-RPA suite, not an add-on -- 026 excludes it
        # via its own $notAddOns set for the same reason. BF-076 removed it from Helpers'
        # CopilotProductivitySkus map outright, so the -SkuData call below now also never
        # sees it as a candidate; this function's local exclusion is KEPT as belt-and-
        # braces because its no-SkuData fallback list still names the literal (exercised by
        # the first assertion). Both forms stay locked so a future "helpful" widening --
        # of either the shared list or this fallback -- cannot reintroduce it.
        Get-CopilotCoHeldNote -SkuList @('SPE_E3_RPA1') -TargetName 'Office 365 E1' | Should -Be ''
        Get-CopilotCoHeldNote -SkuList @('SPE_E3_RPA1') -TargetName 'Office 365 E1' -SkuData $script:cpSkuData | Should -Be ''
    }

    It 'Does NOT fire on MICROSOFT_COPILOT -- the free/legacy Copilot, not the paid Microsoft 365 Copilot add-on this note is about (FIX 3)' {
        # MICROSOFT_COPILOT rides along in SkuData.CopilotProductivitySkus (consumed by
        # other callers) but carries no price row and no skuFriendlyNames entry anywhere
        # in M365SkuData.json/M365SkuPricing.csv -- it is a genuinely different, free
        # product, not an edition of the paid add-on this note discloses. Undocumented/
        # untested before fix wave 1; now excluded and locked with AND without -SkuData.
        Get-CopilotCoHeldNote -SkuList @('MICROSOFT_COPILOT') -TargetName 'Office 365 E1' | Should -Be ''
        Get-CopilotCoHeldNote -SkuList @('MICROSOFT_COPILOT') -TargetName 'Office 365 E1' -SkuData $script:cpSkuData | Should -Be ''
    }

    It 'Empty SkuList returns empty (no throw)' {
        Get-CopilotCoHeldNote -SkuList @() -TargetName 'Office 365 E1' | Should -Be ''
    }

    It 'Does not claim a desktop-app loss when -TargetHasDesktopApps is set (090 no-Teams E3/E5 targets keep desktop Office apps)' {
        # 090-TeamsUnbundling only strips Teams -- several of its no-Teams targets (e.g.
        # Microsoft_365_E3_(no_Teams)) still carry OFFICESUBSCRIPTION and would render a
        # false claim under the default (E1/Business-Basic-shaped) wording.
        $n = Get-CopilotCoHeldNote -SkuList @('SPE_E3', 'Microsoft_365_Copilot') -TargetName 'Microsoft 365 E3 (no Teams)' -TargetHasDesktopApps $true
        $n | Should -Match 'Microsoft 365 Copilot'
        $n | Should -Match 'remains supported on Microsoft 365 E3 \(no Teams\)'
        $n | Should -Match 'desktop'
        $n | Should -Not -Match 'are not included' -Because 'fix wave 2, FIX 4: shortened from "...are not part of this plan"'
    }

    Context 'FIX 1 -- Teams-continuity claim is tri-state and never guessed' {
        It 'States Teams Copilot surfaces continue ONLY when -TargetKeepsTeams is $true' {
            $n = Get-CopilotCoHeldNote -SkuList @('SPE_E3', 'Microsoft_365_Copilot') -TargetName 'Office 365 E1' -TargetKeepsTeams $true
            $n | Should -Match 'Teams Copilot surfaces continue'
        }

        It 'States Teams surfaces are LOST -- never "continue" -- when -TargetKeepsTeams is $false (090''s entire trigger population)' {
            # This is the CRITICAL finding: 090-TeamsUnbundling's whole action is removing
            # the Teams entitlement, so the old unconditional "web and Teams Copilot
            # surfaces continue" claim was false for every one of its targets. This test
            # is written to fail against that old wording -- it must never claim continuity
            # on a Teams-removing target.
            $n = Get-CopilotCoHeldNote -SkuList @('STANDARDPACK', 'Microsoft_365_Copilot') -TargetName 'Office 365 E1 (no Teams)' -TargetKeepsTeams $false
            $n | Should -Match 'Teams Copilot surfaces end with this switch' -Because 'fix wave 2, FIX 4: shortened from "...would no longer be available after this switch"'
            $n | Should -Not -Match 'surfaces continue'
            $n | Should -Not -Match 'web and Teams Copilot surfaces continue' -Because 'this exact phrase was the pre-fix-wave-1 false claim on every no-Teams target'
        }

        It 'Makes NO Teams claim at all when -TargetKeepsTeams is omitted (unknown) -- never asserts a guess either way' {
            $n = Get-CopilotCoHeldNote -SkuList @('SPE_E3', 'Microsoft_365_Copilot') -TargetName 'Office 365 E1'
            $n | Should -Not -Match 'Teams'
        }

        It 'Also states Teams surfaces are lost on the desktop-app-retaining (090 M365 E3-family) variant -- the desktop clause alone previously omitted the Teams consequence entirely' {
            $n = Get-CopilotCoHeldNote -SkuList @('SPE_E3', 'Microsoft_365_Copilot') -TargetName 'Microsoft 365 E3 (no Teams)' -TargetHasDesktopApps $true -TargetKeepsTeams $false
            $n | Should -Match 'desktop'
            $n | Should -Match 'Teams Copilot surfaces end with this switch'
            $n | Should -Not -Match 'surfaces continue'
        }
    }

    Context 'FIX 2 -- Microsoft 365 Copilot Business is eligible on a narrower base list than the full edition' {
        It 'Suppresses the reassurance when the Business edition is held and the target is OUTSIDE the Business family (e.g. Office 365 E1, 255''s target)' {
            # Learn ("License options for Microsoft 365 Copilot", verified 2026-07-25):
            # Microsoft 365 Copilot Business is eligible ONLY on Business Basic/Standard/
            # Premium/Apps for Business -- Office 365 E1 is not on that list (though it IS
            # on the much broader full-edition list). The pre-fix-wave-1 helper rendered a
            # reassurance here unconditionally; this test fails against that old behavior.
            $n = Get-CopilotCoHeldNote -SkuList @('SPE_E3', 'Microsoft_365_Copilot_Business') -TargetSku 'STANDARDPACK' -TargetName 'Office 365 E1' -SkuData $script:cpSkuData
            $n | Should -Be ''
        }

        It 'Suppresses the reassurance for a held Business-edition seat when -TargetSku is not supplied (cannot confirm eligibility)' {
            $n = Get-CopilotCoHeldNote -SkuList @('SPE_E3', 'Microsoft_365_Copilot_Business') -TargetName 'Office 365 E1' -SkuData $script:cpSkuData
            $n | Should -Be ''
        }

        It 'Renders for the Business edition on a no-Teams Business-family target too (090''s Business Premium/Standard/Basic no-Teams targets)' {
            $n = Get-CopilotCoHeldNote -SkuList @('SPB', 'Microsoft_365_Copilot_Business') -TargetSku 'Microsoft_365_Business_Premium_(no_Teams)' -TargetName 'Microsoft 365 Business Premium (no Teams)' -TargetKeepsTeams $false -SkuData $script:cpSkuData
            $n | Should -Match 'remains supported on Microsoft 365 Business Premium \(no Teams\)'
        }

        It 'Still renders for the FULL Microsoft_365_Copilot edition on a non-Business target with no -TargetSku (broadly eligible, no target-family check needed)' {
            $n = Get-CopilotCoHeldNote -SkuList @('SPE_E3', 'Microsoft_365_Copilot') -TargetName 'Office 365 E1'
            $n | Should -Not -Be ''
            $n | Should -Match 'remains supported on Office 365 E1'
        }

        It 'Renders for the tenant spelling MICROSOFT_365_COPILOT_FOR_BUSINESS on a Business-family target, word for word like Microsoft_365_Copilot_Business (2026-10-01)' {
            $old = Get-CopilotCoHeldNote -SkuList @('SPB', 'Microsoft_365_Copilot_Business') -TargetSku 'O365_BUSINESS_ESSENTIALS' -TargetName 'Business Basic' -SkuData $script:cpSkuData
            $new = Get-CopilotCoHeldNote -SkuList @('SPB', 'MICROSOFT_365_COPILOT_FOR_BUSINESS') -TargetSku 'O365_BUSINESS_ESSENTIALS' -TargetName 'Business Basic' -SkuData $script:cpSkuData
            $old | Should -Not -Be '' -Because 'non-vacuity: the older spelling renders here'
            $new | Should -Be $old
        }

        It 'Suppresses for the tenant spelling off the Business family, like the older spelling -- it is the Business edition, not the full one' {
            # Guards the classification: on the FULL-edition list this spelling would render
            # here (Office 365 E1 is on the full edition's broad list) and claim an entitlement
            # the Business edition does not have.
            $n = Get-CopilotCoHeldNote -SkuList @('SPE_E3', 'MICROSOFT_365_COPILOT_FOR_BUSINESS') -TargetSku 'STANDARDPACK' -TargetName 'Office 365 E1' -SkuData $script:cpSkuData
            $n | Should -Be ''
        }

        It 'The fallback Business list (no -SkuData) names every spelling Initialize-SkuData puts on CopilotBusinessSkus' {
            $tokens = $null; $errs = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile("$PSScriptRoot\..\modules\Helpers.psm1", [ref]$tokens, [ref]$errs)
            $errs.Count | Should -Be 0 -Because 'an AST pin on a file that does not parse proves nothing'
            $fn = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-CopilotCoHeldNote' }, $true)
            $fn | Should -Not -BeNullOrEmpty
            $assign = $fn.Body.Find({
                param($n)
                $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
                $n.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and
                (($n.Left.VariablePath.UserPath -replace '^(?i:script|global|local|private|variable):', '') -eq 'cpBizSourceSkus')
            }, $true)
            $assign | Should -Not -BeNullOrEmpty
            $ifAst = $assign.Right.Find({ param($n) $n -is [System.Management.Automation.Language.IfStatementAst] }, $true)
            $ifAst.ElseClause | Should -Not -BeNullOrEmpty
            $fallback = @($ifAst.ElseClause.FindAll({ param($n) $n -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true) | ForEach-Object { $_.Value })
            $fallback.Count | Should -BeGreaterThan 1
            (@($fallback | Sort-Object) -join ',') | Should -Be ((@($script:cpSkuData.CopilotBusinessSkus) | Sort-Object) -join ',')
        }
    }

    Context 'FIX 3 -- Copilot add-on identification is derived from SkuData''s canonical lists (drift guard)' {
        It 'Recognizes a Copilot SKU added to SkuData.CopilotProductivitySkus that is not one of the two hardcoded literals -- proves the list is read, not hand-picked' {
            $fakeSkuData = @{ CopilotProductivitySkus = @('SOME_FUTURE_COPILOT_SKU'); CopilotBusinessSkus = @() }
            $n = Get-CopilotCoHeldNote -SkuList @('SPE_E3', 'SOME_FUTURE_COPILOT_SKU') -TargetName 'Office 365 E1' -SkuData $fakeSkuData
            $n | Should -Not -Be '' -Because 'a future addition to the canonical CopilotProductivitySkus list must be picked up automatically'
        }

        It 'Recognizes a Copilot SKU added to SkuData.CopilotBusinessSkus that is not the hardcoded literal' {
            $fakeSkuData = @{
                CopilotProductivitySkus = @()
                CopilotBusinessSkus     = @('SOME_FUTURE_COPILOT_BUSINESS_SKU')
                BusinessStandardSkus    = @('FAKE_BIZ_TARGET')
            }
            $n = Get-CopilotCoHeldNote -SkuList @('SPB', 'SOME_FUTURE_COPILOT_BUSINESS_SKU') -TargetSku 'FAKE_BIZ_TARGET' -TargetName 'Fake Business Target' -SkuData $fakeSkuData
            $n | Should -Not -Be ''
        }

        It 'A missing -SkuData falls back to the original two-literal list (pre-existing bare-call callers keep working)' {
            $n = Get-CopilotCoHeldNote -SkuList @('Microsoft_365_Copilot') -TargetName 'Office 365 E1'
            $n | Should -Not -Be ''
        }
    }

    It 'Leading-space + terminated-sentence boundary: begins " Note:" and ends with a period, no internal unterminated sentence' {
        $n = Get-CopilotCoHeldNote -SkuList @('Microsoft_365_Copilot') -TargetName 'Office 365 E1'
        $n | Should -Match '^ Note:'
        $n | Should -Match '\.$'
        # Only the trailing period should exist before end-of-string -- no earlier
        # [.!?] followed by whitespace+capital/digit (the shipped splitter,
        # ([.!?])\s+(?=[A-Z0-9]) -- pr-c-constraints.md resolution #5), which would
        # fragment this into more than one bullet.
        $splitter = [regex]'([.!?])\s+(?=[A-Z0-9])'
        $splitter.Matches($n.Trim()).Count | Should -Be 0
    }

    It 'Boundary check holds across every -TargetHasDesktopApps x -TargetKeepsTeams combination (fix wave 1, all 6 rendered variants)' {
        $splitter = [regex]'([.!?])\s+(?=[A-Z0-9])'
        $combos = @(
            @{ Desktop = $false; Teams = $true }
            @{ Desktop = $false; Teams = $false }
            @{ Desktop = $false; Teams = $null }
            @{ Desktop = $true;  Teams = $true }
            @{ Desktop = $true;  Teams = $false }
            @{ Desktop = $true;  Teams = $null }
        )
        foreach ($c in $combos) {
            $params = @{ SkuList = @('SPE_E3', 'Microsoft_365_Copilot'); TargetName = 'Office 365 E1'; TargetHasDesktopApps = $c.Desktop }
            if ($null -ne $c.Teams) { $params.TargetKeepsTeams = $c.Teams }
            $n = Get-CopilotCoHeldNote @params
            $n | Should -Match '^ Note:' -Because "Desktop=$($c.Desktop) Teams=$($c.Teams)"
            $n | Should -Match '\.$' -Because "Desktop=$($c.Desktop) Teams=$($c.Teams)"
            $n | Should -Not -Match '  ' -Because "Desktop=$($c.Desktop) Teams=$($c.Teams) -- no double space"
            $n | Should -Not -Match '\.\.' -Because "Desktop=$($c.Desktop) Teams=$($c.Teams) -- no double period"
            $splitter.Matches($n.Trim()).Count | Should -Be 0 -Because "Desktop=$($c.Desktop) Teams=$($c.Teams)"
        }
    }

    # Fix wave 2, FIX 4: the note is one sentence -> one rendered bullet (heatmap/
    # remediation-plan formatRecBody splitter). Longest real -TargetName across all
    # three call sites is 090's "Microsoft 365 E5 EEA (no Teams) without Audio
    # Conferencing" (SPE_E5_NOPSTNCONF's target) -- pins the true worst case, not a
    # synthetic name, against the 40-word budget for every Desktop x Teams combo.
    It 'Stays under 40 words for every Desktop x Teams combination on the longest real -TargetName in production use (FIX 4)' {
        $longestRealTarget = 'Microsoft 365 E5 EEA (no Teams) without Audio Conferencing'
        $combos = @(
            @{ Desktop = $false; Teams = $true }
            @{ Desktop = $false; Teams = $false }
            @{ Desktop = $false; Teams = $null }
            @{ Desktop = $true;  Teams = $true }
            @{ Desktop = $true;  Teams = $false }
            @{ Desktop = $true;  Teams = $null }
        )
        foreach ($c in $combos) {
            $params = @{ SkuList = @('SPE_E5_NOPSTNCONF', 'Microsoft_365_Copilot'); TargetName = $longestRealTarget; TargetHasDesktopApps = $c.Desktop }
            if ($null -ne $c.Teams) { $params.TargetKeepsTeams = $c.Teams }
            $n = Get-CopilotCoHeldNote @params
            $wordCount = ($n.Trim() -split '\s+').Count
            $wordCount | Should -BeLessThan 40 -Because "Desktop=$($c.Desktop) Teams=$($c.Teams): '$n'"
        }
    }
}

Describe 'Get-CpcFamilyFloorPrice (RC1 ord 54)' {
    BeforeAll {
        # Prime the module-scoped price table -- this Describe runs standalone.
        $null = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue
    }

    It 'Returns the Enterprise family floor for a CPC_E SKU' {
        Get-CpcFamilyFloorPrice -Sku 'CPC_E_2C_8GB_128GB' | Should -Be ([decimal]23.00)
    }

    It 'Returns the Business family floor for a CPC_B SKU (never crosses into the Enterprise ladder)' {
        Get-CpcFamilyFloorPrice -Sku 'CPC_B_4C_16RAM_128GB' | Should -Be ([decimal]29.90)
    }

    It 'Returns the Frontline/Shared family floor for a Windows_365_S SKU' {
        Get-CpcFamilyFloorPrice -Sku 'Windows_365_S_4vCPU_16GB_256GB' | Should -Be ([decimal]49.80)
    }

    It 'Returns $null for a SKU outside the known Cloud PC families' {
        Get-CpcFamilyFloorPrice -Sku 'SPE_E3' | Should -BeNullOrEmpty
        Get-CpcFamilyFloorPrice -Sku 'CPC_E_2C8GB128GB' | Should -Not -BeNullOrEmpty -Because 'the zero-width-safe clean still leaves a valid CPC_E_ prefix here'
    }

    It 'Floor equals the held price for the smallest configuration in a family (delta 0 at the caller)' {
        Get-CpcFamilyFloorPrice -Sku 'CPC_E_1C_2GB_64GB' | Should -Be (Get-SkuMonthlyPrice 'CPC_E_1C_2GB_64GB')
    }
}

Describe 'Test-CpcEnterpriseSku (PR #135 final review M-1/M-2)' {
    # Single source of truth for "is this partnumber a Windows 365 ENTERPRISE Cloud PC?".
    # Catalogue basis (Learn licensing-service-plan-reference, verified 2026-07-30):
    # Enterprise = CPC_E_* plus the level-based CPC_LVL_1/2/3 "(Preview)" spellings;
    # Business = CPC_B_* / Windows_365_Business_*; Shared/Frontline = Windows_365_S_*.
    It 'Matches the canonical CPC_E_ Enterprise partnumbers' {
        foreach ($sku in @('CPC_E_1C_2GB_64GB', 'CPC_E_2C_8GB_128GB', 'CPC_E_8C_32GB_512GB')) {
            Test-CpcEnterpriseSku $sku | Should -BeTrue -Because "$sku is a catalogue Enterprise partnumber"
        }
    }

    It 'Matches the level-based CPC_LVL Enterprise (Preview) partnumbers the old pattern missed (M-1)' {
        foreach ($sku in @('CPC_LVL_1', 'CPC_LVL_2', 'CPC_LVL_3')) {
            Test-CpcEnterpriseSku $sku | Should -BeTrue -Because "$sku is 'Windows 365 Enterprise ... (Preview)' in the Learn catalogue and carries the same CPC_n Enterprise service plans as its CPC_E_ size twin"
        }
    }

    It 'Does not match Business or Shared Use Cloud PCs (different ladders, different prerequisites)' {
        foreach ($sku in @('CPC_B_2C_4GB_64GB', 'CPC_B_16C_64GB_1TB',
                           'Windows_365_S_2vCPU_4GB_64GB', 'Windows_365_Business_16_vCPU,_64_GB,_512_GB')) {
            Test-CpcEnterpriseSku $sku | Should -BeFalse -Because "$sku is not an Enterprise Cloud PC"
        }
    }

    It 'Does not match the dropped Windows_365_E_ alternation -- no catalogue edition ever used that spelling (M-2)' {
        Test-CpcEnterpriseSku 'Windows_365_E_2C_8GB_128GB' | Should -BeFalse -Because 'Enterprise partnumbers have only ever been CPC_E_* / CPC_LVL_*; the alternation was speculative and Microsoft went CPC_LVL_ instead'
    }

    It 'Does not match non-CPC SKUs, empty, or null input' {
        Test-CpcEnterpriseSku 'SPE_E3' | Should -BeFalse
        Test-CpcEnterpriseSku '' | Should -BeFalse
        Test-CpcEnterpriseSku $null | Should -BeFalse
    }

    It 'Strips zero-width characters before matching (same defence as Get-CpcFamilyFloorPrice)' {
        Test-CpcEnterpriseSku "$([char]0xFEFF)CPC_LVL_2" | Should -BeTrue
        Test-CpcEnterpriseSku "CPC_$([char]0x200B)E_2C_8GB_128GB" | Should -BeTrue
    }

    Context 'Three-site lockstep (the drift that motivated the consolidation)' {
        BeforeAll {
            # FU-18: TargetLicense.psm1 LEFT this list rather than being dropped from a guard.
            # Its A5 floor asked the EDITION question ("is this Windows 365 Enterprise") when the
            # question a floor actually asks is the PREREQUISITE one, so it now calls
            # Test-CpcRequiresSuitePrereq and appears in that predicate's own lockstep Context
            # below instead. It holds no Enterprise-detector call any more, and asserting a
            # match on a file that no longer has one would be a guard pinned to a comment.
            # 080-FrontlinePipeline.ps1 stays here: GUARD 3 widened to the prerequisite predicate
            # but still uses the edition predicate to NAME the held Enterprise Cloud PC, so it is
            # legitimately in both lists.
            $script:cpcDetectorSites = @(
                "$PSScriptRoot\..\modules\UserContext.psm1"
                "$PSScriptRoot\..\scenarios\080-FrontlinePipeline.ps1"
                "$PSScriptRoot\..\scenarios\150-CloudPcUtilization.ps1"
            )
        }

        It 'Every historical detector site calls the shared predicate' {
            foreach ($site in $script:cpcDetectorSites) {
                (Get-Content -LiteralPath $site -Raw) | Should -Match 'Test-CpcEnterpriseSku' -Because "$(Split-Path $site -Leaf) must use the shared predicate, not an inline pattern copy"
            }
        }

        It 'No module or scenario re-inlines an Enterprise Cloud PC alternation (Helpers.psm1 owns the only copy)' {
            $sources = @(Get-ChildItem "$PSScriptRoot\..\modules\*.psm1") + @(Get-ChildItem "$PSScriptRoot\..\scenarios\*.ps1")
            foreach ($f in $sources) {
                if ($f.Name -eq 'Helpers.psm1') { continue }
                $raw = Get-Content -LiteralPath $f.FullName -Raw
                $raw | Should -Not -Match 'CPC_E_?\|' -Because "$($f.Name) must not carry its own Enterprise-detector alternation -- extend Test-CpcEnterpriseSku instead"
                $raw | Should -Not -Match 'CPC_LVL_?\|' -Because "$($f.Name) must not carry its own Enterprise-detector alternation -- extend Test-CpcEnterpriseSku instead"
                $raw | Should -Not -Match '\|CPC_LVL' -Because "$($f.Name) must not carry its own Enterprise-detector alternation -- extend Test-CpcEnterpriseSku instead"
            }
        }
    }
}

Describe 'Test-CpcRequiresSuitePrereq (BF-163)' {
    # "Does this HELD Cloud PC partnumber require the suite-supplied prerequisites
    # (Windows 10/11 Enterprise + Intune + Entra ID P1)?" -- deliberately WIDER than
    # Test-CpcEnterpriseSku, which answers the edition question instead.
    #
    # SYNTHETIC BY NECESSITY: Microsoft Learn describes Windows 365 Flex (the May-2026
    # rename of Windows 365 Frontline) licences as pooled at the TENANT level and never
    # assigned to individual users, and the reference tenant holds no Windows_365_S_*
    # assignment, so no fixture in this suite can be drawn from live data. Every
    # Windows_365_S_* case below is constructed, and the fix is defensive class-closure
    # across the four consumers rather than a repair of an observed customer figure.
    It 'Matches the Enterprise partnumbers (the prerequisites are the same three licences)' {
        foreach ($sku in @('CPC_E_1C_2GB_64GB', 'CPC_E_2C_8GB_128GB', 'CPC_LVL_1', 'CPC_LVL_3')) {
            Test-CpcRequiresSuitePrereq -Sku $sku | Should -BeTrue -Because "$sku is a Windows 365 Enterprise partnumber and Enterprise requires Windows Enterprise + Intune + Entra ID P1"
        }
    }

    It 'Matches Windows 365 Frontline / Shared Use (Windows_365_S_*) -- the spelling Test-CpcEnterpriseSku deliberately does not' {
        foreach ($sku in @('Windows_365_S_2vCPU_4GB_64GB', 'Windows_365_S_8vCPU_32GB_512GB')) {
            Test-CpcRequiresSuitePrereq -Sku $sku | Should -BeTrue -Because "$sku is Windows 365 Frontline/Flex, whose Learn licensing page lists the SAME three prerequisites (qualifying bundles: M365 E3/E5/F3/A3/A5/Business Premium -- Office 365 E1 is absent)"
            Test-CpcEnterpriseSku $sku | Should -BeFalse -Because 'the two predicates answer different questions and must not be merged'
        }
    }

    It 'Does NOT match Windows 365 Business -- Learn states it has no licensing prerequisites at all' {
        foreach ($sku in @('CPC_B_2C_4RAM_128GB', 'CPC_B_1C_2RAM_64GB', 'Windows_365_Business_16_vCPU,_64_GB,_512_GB')) {
            Test-CpcRequiresSuitePrereq -Sku $sku | Should -BeFalse -Because "$sku is Windows 365 Business: 'There are no licensing prerequisites to set up Windows 365 Business' -- blocking a downgrade for it would delete a valid finding"
        }
    }

    It 'Does not match non-Cloud-PC SKUs, empty, or null input' {
        Test-CpcRequiresSuitePrereq -Sku 'SPE_E3' | Should -BeFalse
        Test-CpcRequiresSuitePrereq -Sku 'STANDARDPACK' | Should -BeFalse
        Test-CpcRequiresSuitePrereq -Sku '' | Should -BeFalse
        Test-CpcRequiresSuitePrereq -Sku $null | Should -BeFalse
    }

    It 'Strips zero-width characters before matching (same defence as Test-CpcEnterpriseSku)' {
        Test-CpcRequiresSuitePrereq -Sku "$([char]0xFEFF)Windows_365_S_2vCPU_4GB_64GB" | Should -BeTrue
        Test-CpcRequiresSuitePrereq -Sku "Windows_365_$([char]0x200B)S_2vCPU_4GB_64GB" | Should -BeTrue
    }

    It 'Is a strict superset of Test-CpcEnterpriseSku over the catalogue Cloud PC spellings' {
        # Superset, never a replacement: every Enterprise partnumber must still answer true
        # here, or the four consumers' pre-existing Enterprise blocking silently regresses.
        $repoRoot = Split-Path $PSScriptRoot -Parent
        $names = (Get-Content -LiteralPath "$repoRoot\data\M365SkuData.json" -Raw | ConvertFrom-Json).skuFriendlyNames
        $cpcSkus = @($names.PSObject.Properties.Name | Where-Object { $_ -match '^(CPC_|Windows_365_)' })
        $cpcSkus.Count | Should -BeGreaterThan 20 -Because 'a broken derivation would leave the loop below asserting nothing'
        foreach ($s in $cpcSkus) {
            if (Test-CpcEnterpriseSku $s) {
                Test-CpcRequiresSuitePrereq -Sku $s | Should -BeTrue -Because "$s is Enterprise, so the prerequisite predicate must not be narrower than the edition predicate"
            }
        }
        # Non-vacuity in the other direction: at least one catalogue spelling is matched by
        # the new predicate and NOT by the Enterprise one (that gap IS the bug).
        @($cpcSkus | Where-Object { (Test-CpcRequiresSuitePrereq -Sku $_) -and -not (Test-CpcEnterpriseSku $_) }).Count |
            Should -BeGreaterThan 0 -Because 'the Windows_365_S_ spellings are exactly the population BF-163 closes'
    }

    Context 'Six-site lockstep (the same drift class the Enterprise predicate already guards)' {
        # ONE BeforeAll: Pester 5.7.1 runs only the last of two in a block (measured 2026-10-25), which
        # left the site list unset and the sweep below asserting nothing.
        BeforeAll {
            # FU-18 grew this from four to six: 080-FrontlinePipeline's GUARD 3 (which routes a
            # prerequisite-bearing Cloud PC to the E3 target instead of F3) and TargetLicense's
            # A5 floor were the last two sites still keyed to the EDITION predicate.
            $script:cpcPrereqSites = @(
                "$PSScriptRoot\..\scenarios\050-NoActivity.ps1"
                "$PSScriptRoot\..\scenarios\080-FrontlinePipeline.ps1"
                "$PSScriptRoot\..\scenarios\255-E3ToE1Downgrade.ps1"
                "$PSScriptRoot\..\scenarios\256-ExoOnlyDowngrade.ps1"
                "$PSScriptRoot\..\scenarios\265-F3ToF1Downgrade.ps1"
                "$PSScriptRoot\..\modules\TargetLicense.psm1"
            )

            # ONE declaration consumed by BOTH the live sweep and the guard-the-guard It
            # below (PR C verify finding 4: a re-declared copy keeps passing against stale
            # patterns when the real assertions are edited).
            $script:cpcPrereqBanPatterns = @('Windows_365_S_?\|', '\|Windows_365_S', '\^\(?Windows_365_S')
        }

        It 'Every consumer whose swap strips the prerequisites calls the shared predicate' {
            @($script:cpcPrereqSites).Count | Should -Be 6 -Because 'non-vacuity: the sweep must cover all six sites'
            foreach ($site in $script:cpcPrereqSites) {
                Test-Path -LiteralPath $site | Should -BeTrue -Because 'a renamed scenario file would make this guard scan nothing'
                (Get-Content -LiteralPath $site -Raw) | Should -Match 'Test-CpcRequiresSuitePrereq' -Because "$(Split-Path $site -Leaf) must use the shared predicate, not an inline Frontline/Shared-Use pattern copy"
            }
        }

        It 'No module or scenario re-inlines the Frontline/Shared-Use detector (Helpers.psm1 owns the only copy)' {
            # FU-19: the ban used to require an alternation pipe AND a trailing underscore, so
            # a lone `-match '^Windows_365_S'` -- the simplest way to re-inline this detector,
            # and the one a single-family copy would actually take -- walked straight through
            # it. The three forms below cover a copy whether it is anchored, alternated, or
            # both, with the trailing underscore optional in every position.
            #
            # Deliberately NOT a bare `Windows_365_S` ban: four scenario files name the family
            # as `Windows_365_S_*` in PROSE (050:600, 255:266, 256:819, 265:124), and those
            # comments are what tell the next reader why the shared predicate exists. Every
            # pattern below requires a REGEX metacharacter adjacent to the token, which prose
            # never has.
            $sources = @(Get-ChildItem "$PSScriptRoot\..\modules\*.psm1") + @(Get-ChildItem "$PSScriptRoot\..\scenarios\*.ps1")
            $sources.Count | Should -BeGreaterThan 50 -Because 'a broken glob would make this sweep vacuous'
            $script:cpcPrereqBanPatterns.Count | Should -Be 3 -Because 'non-vacuity: the shared ban set must be the full three-form tightened set'
            foreach ($f in $sources) {
                if ($f.Name -eq 'Helpers.psm1') { continue }
                $raw = Get-Content -LiteralPath $f.FullName -Raw
                foreach ($pat in $script:cpcPrereqBanPatterns) {
                    $raw | Should -Not -Match $pat -Because "$($f.Name) must not carry its own prerequisite-detector copy (pattern: $pat) -- extend Test-CpcRequiresSuitePrereq instead"
                }
            }
        }

        It 'GUARD-THE-GUARD: the tightened ban actually rejects each re-inlined form, and still accepts the prose comments' {
            # Mutation coverage expressed as data rather than as a temporary source edit,
            # over the SAME $script:cpcPrereqBanPatterns the live sweep consumes -- a
            # re-declared copy here would keep passing against stale patterns when the real
            # assertions change (PR C verify finding 4).
            $banned = @(
                "if (`$sku -match '^Windows_365_S') { }"            # FU-19's named escape
                "if (`$sku -match '^Windows_365_S_') { }"           # ... and its underscored twin
                "if (`$sku -match '^(CPC_E_|Windows_365_S_)') { }"  # the alternation the old ban caught
                "if (`$sku -match '^(CPC_E_|Windows_365_S)') { }"   # ... without the underscore
                "if (`$sku -match '^(Windows_365_S_|CPC_E_)') { }"  # ... leading the alternation
            )
            $allowed = @(
                '# Frontline / Shared Use (Windows_365_S_*, renamed Windows 365 Flex in May 2026)'
                '# the reference tenant carries no Windows_365_S_* assignment'
            )
            foreach ($body in $banned) {
                $hit = [bool]($script:cpcPrereqBanPatterns | Where-Object { $body -match $_ })
                $hit | Should -BeTrue -Because "the ban must reject: $body"
            }
            foreach ($body in $allowed) {
                $hit = [bool]($script:cpcPrereqBanPatterns | Where-Object { $body -match $_ })
                $hit | Should -BeFalse -Because "the ban must not fire on prose: $body"
            }
        }
    }
}

Describe 'Test-PbiPremiumCapacitySku (RC6 ord 4, CRITICAL)' {
    It 'Returns false for PBI_PREMIUM_PER_USER (matches the capacity prefix but is per-user)' {
        Test-PbiPremiumCapacitySku -SkuPartNumber 'PBI_PREMIUM_PER_USER' | Should -BeFalse
    }

    It 'Returns false for PBI_PREMIUM_PER_USER_ADDON and the legacy POWER_BI_PREMIUM_PER_USER literal' {
        Test-PbiPremiumCapacitySku -SkuPartNumber 'PBI_PREMIUM_PER_USER_ADDON' | Should -BeFalse
        Test-PbiPremiumCapacitySku -SkuPartNumber 'POWER_BI_PREMIUM_PER_USER' | Should -BeFalse
    }

    It 'Returns true for genuine Power BI Premium/Fabric capacity SKUs' {
        Test-PbiPremiumCapacitySku -SkuPartNumber 'PBI_PREMIUM_P1_ADDON' | Should -BeTrue
        Test-PbiPremiumCapacitySku -SkuPartNumber 'PBI_PREMIUM_EM1_ADDON' | Should -BeTrue
        Test-PbiPremiumCapacitySku -SkuPartNumber 'PBI_PREMIUM_EM2_ADDON' | Should -BeTrue
        Test-PbiPremiumCapacitySku -SkuPartNumber 'POWER_BI_PREMIUM_P' | Should -BeTrue
    }

    It 'Returns false for an unrelated SKU' {
        Test-PbiPremiumCapacitySku -SkuPartNumber 'SPE_E3' | Should -BeFalse
    }
}

Describe 'Test-HasPstnEvidence (RC6 ords 30/62/63/92/93)' {
    It 'Uses the authoritative PstnCallProfile when PstnData is available and the profile shows usage' {
        $ctx = [PSCustomObject]@{ UPN = 'alice@contoso.com'; TeamsCalls = 0 }
        $tenant = @{
            AvailableData   = @('PstnData')
            PstnCallProfile = @{ 'alice@contoso.com' = @{ Total = 5; Conference = 0 } }
        }
        $result = Test-HasPstnEvidence -Ctx $ctx -Tenant $tenant
        $result.Authoritative | Should -BeTrue
        $result.HasUsage | Should -BeTrue
        $result.CallCount | Should -Be 5
    }

    It 'Uses the authoritative PstnCallProfile when PstnData is available and shows confirmed zero usage, even if TeamsCalls (VoIP) is nonzero' {
        $ctx = [PSCustomObject]@{ UPN = 'bob@contoso.com'; TeamsCalls = 12 }
        $tenant = @{
            AvailableData   = @('PstnData')
            PstnCallProfile = @{ 'bob@contoso.com' = @{ Total = 0; Conference = 0 } }
        }
        $result = Test-HasPstnEvidence -Ctx $ctx -Tenant $tenant
        $result.Authoritative | Should -BeTrue
        $result.HasUsage | Should -BeFalse
        $result.CallCount | Should -Be 0
    }

    It 'Treats a user absent from PstnCallProfile as confirmed zero when PstnData is available' {
        $ctx = [PSCustomObject]@{ UPN = 'nobody@contoso.com'; TeamsCalls = 3 }
        $tenant = @{
            AvailableData   = @('PstnData')
            PstnCallProfile = @{}
        }
        $result = Test-HasPstnEvidence -Ctx $ctx -Tenant $tenant
        $result.Authoritative | Should -BeTrue
        $result.HasUsage | Should -BeFalse
    }

    It 'Falls back to the TeamsCalls (VoIP) proxy when PstnData is unavailable' {
        $ctx = [PSCustomObject]@{ UPN = 'carol@contoso.com'; TeamsCalls = 4 }
        $tenant = @{ AvailableData = @('ActivityData') }
        $result = Test-HasPstnEvidence -Ctx $ctx -Tenant $tenant
        $result.Authoritative | Should -BeFalse
        $result.HasUsage | Should -BeTrue
        $result.CallCount | Should -Be 4
    }

    It 'Falls back to a zero proxy result when PstnData is unavailable and TeamsCalls is 0' {
        $ctx = [PSCustomObject]@{ UPN = 'dave@contoso.com'; TeamsCalls = 0 }
        $tenant = @{ AvailableData = @('ActivityData') }
        $result = Test-HasPstnEvidence -Ctx $ctx -Tenant $tenant
        $result.Authoritative | Should -BeFalse
        $result.HasUsage | Should -BeFalse
    }

    Context 'PstnDataComplete asymmetry (PR #84 deferred cubic finding -- partial data proves presence, never absence)' {
        It 'Presence claim stays authoritative on a truncated (PstnDataComplete=false) tenant when the user has rows' {
            $ctx = [PSCustomObject]@{ UPN = 'alice@contoso.com'; TeamsCalls = 0 }
            $tenant = @{
                AvailableData     = @('PstnData')
                PstnCallProfile   = @{ 'alice@contoso.com' = @{ Total = 5; Conference = 0 } }
                PstnDataComplete  = $false
            }
            $result = Test-HasPstnEvidence -Ctx $ctx -Tenant $tenant
            $result.Authoritative | Should -BeTrue
            $result.HasUsage | Should -BeTrue
            $result.CallCount | Should -Be 5
        }

        It 'Falls through to the TeamsCalls proxy (Authoritative=false) when the same truncated tenant shows zero rows for the user' {
            $ctx = [PSCustomObject]@{ UPN = 'bob@contoso.com'; TeamsCalls = 9 }
            $tenant = @{
                AvailableData     = @('PstnData')
                PstnCallProfile   = @{ 'bob@contoso.com' = @{ Total = 0; Conference = 0 } }
                PstnDataComplete  = $false
            }
            $result = Test-HasPstnEvidence -Ctx $ctx -Tenant $tenant
            $result.Authoritative | Should -BeFalse
            $result.HasUsage | Should -BeTrue
            $result.CallCount | Should -Be 9
        }

        It 'Falls through to the TeamsCalls proxy when the user is absent from a truncated profile map' {
            $ctx = [PSCustomObject]@{ UPN = 'nobody@contoso.com'; TeamsCalls = 0 }
            $tenant = @{
                AvailableData     = @('PstnData')
                PstnCallProfile   = @{}
                PstnDataComplete  = $false
            }
            $result = Test-HasPstnEvidence -Ctx $ctx -Tenant $tenant
            $result.Authoritative | Should -BeFalse
            $result.HasUsage | Should -BeFalse
            $result.CallCount | Should -Be 0
        }

        It 'Legacy pin: a tenant WITHOUT the PstnDataComplete key behaves exactly as before (confirmed zero, Authoritative=true)' {
            $ctx = [PSCustomObject]@{ UPN = 'carol@contoso.com'; TeamsCalls = 7 }
            $tenant = @{
                AvailableData   = @('PstnData')
                PstnCallProfile = @{ 'carol@contoso.com' = @{ Total = 0; Conference = 0 } }
            }
            $result = Test-HasPstnEvidence -Ctx $ctx -Tenant $tenant
            $result.Authoritative | Should -BeTrue
            $result.HasUsage | Should -BeFalse
            $result.CallCount | Should -Be 0
        }

        It 'Explicit PstnDataComplete=true behaves identically to the legacy (key-absent) tenant on a zero profile' {
            $ctx = [PSCustomObject]@{ UPN = 'erin@contoso.com'; TeamsCalls = 0 }
            $tenant = @{
                AvailableData    = @('PstnData')
                PstnCallProfile  = @{ 'erin@contoso.com' = @{ Total = 0; Conference = 0 } }
                PstnDataComplete = $true
            }
            $result = Test-HasPstnEvidence -Ctx $ctx -Tenant $tenant
            $result.Authoritative | Should -BeTrue
            $result.HasUsage | Should -BeFalse
        }

        It 'Adds a Complete key to the authoritative-branch result reflecting the tenant flag' {
            $ctx = [PSCustomObject]@{ UPN = 'alice@contoso.com'; TeamsCalls = 0 }
            $tenant = @{
                AvailableData    = @('PstnData')
                PstnCallProfile  = @{ 'alice@contoso.com' = @{ Total = 5; Conference = 0 } }
                PstnDataComplete = $false
            }
            $result = Test-HasPstnEvidence -Ctx $ctx -Tenant $tenant
            $result.ContainsKey('Complete') | Should -BeTrue
            $result.Complete | Should -BeFalse
        }

        It 'Adds a Complete key that is always true on the proxy branch (paging never affects the proxy)' {
            $ctx = [PSCustomObject]@{ UPN = 'carol@contoso.com'; TeamsCalls = 4 }
            $tenant = @{ AvailableData = @('ActivityData') }
            $result = Test-HasPstnEvidence -Ctx $ctx -Tenant $tenant
            $result.ContainsKey('Complete') | Should -BeTrue
            $result.Complete | Should -BeTrue
        }
    }

    Context 'T1 (PR8) -- Direct Routing folded into the combined presence signal' {
        It 'A Direct-Routing-only user (Total=0, DirectRouting>0) reads as authoritative usage present' {
            # The exact false-confirmed-zero the DR collection closes: getPstnCalls has zero
            # rows for this user, but their phone calls exist in getDirectRoutingCalls.
            $ctx = [PSCustomObject]@{ UPN = 'dr@contoso.com'; TeamsCalls = 0 }
            $tenant = @{
                AvailableData    = @('PstnData')
                PstnCallProfile  = @{ 'dr@contoso.com' = @{ Total = 0; Conference = 0; DirectRouting = 4 } }
                PstnDataComplete = $true
            }
            $result = Test-HasPstnEvidence -Ctx $ctx -Tenant $tenant
            $result.Authoritative | Should -BeTrue
            $result.HasUsage      | Should -BeTrue
            $result.CallCount     | Should -Be 4   # combined figure reflects DR
        }

        It 'CallCount combines getPstnCalls Total and Direct Routing counts' {
            $ctx = [PSCustomObject]@{ UPN = 'both@contoso.com'; TeamsCalls = 0 }
            $tenant = @{
                AvailableData   = @('PstnData')
                PstnCallProfile = @{ 'both@contoso.com' = @{ Total = 2; Conference = 0; DirectRouting = 3 } }
            }
            $result = Test-HasPstnEvidence -Ctx $ctx -Tenant $tenant
            $result.Authoritative | Should -BeTrue
            $result.HasUsage      | Should -BeTrue
            $result.CallCount     | Should -Be 5
        }

        It 'Legacy pin: a profile entry WITHOUT the DirectRouting key behaves exactly as before (absent = 0)' {
            $ctx = [PSCustomObject]@{ UPN = 'legacy@contoso.com'; TeamsCalls = 0 }
            $tenant = @{
                AvailableData   = @('PstnData')
                PstnCallProfile = @{ 'legacy@contoso.com' = @{ Total = 4; Conference = 0 } }
            }
            $result = Test-HasPstnEvidence -Ctx $ctx -Tenant $tenant
            $result.HasUsage  | Should -BeTrue
            $result.CallCount | Should -Be 4
        }

        It 'A DR-only presence stays authoritative even on a truncated (PstnDataComplete=false) tenant (presence proves presence)' {
            $ctx = [PSCustomObject]@{ UPN = 'dr2@contoso.com'; TeamsCalls = 0 }
            $tenant = @{
                AvailableData    = @('PstnData')
                PstnCallProfile  = @{ 'dr2@contoso.com' = @{ Total = 0; Conference = 0; DirectRouting = 2 } }
                PstnDataComplete = $false
            }
            $result = Test-HasPstnEvidence -Ctx $ctx -Tenant $tenant
            $result.Authoritative | Should -BeTrue
            $result.HasUsage      | Should -BeTrue
            $result.CallCount     | Should -Be 2
        }
    }

    Context 'Finding 1 (cubic PR #108) -- authoritative ABSENCE additionally requires the Direct Routing log loaded AND complete' {
        # A CP-zero user is "confirmed PSTN-silent" only when the FULL PSTN picture was
        # collected. A DR fetch that failed (not loaded) or truncated (incomplete) means a
        # Direct Routing call could sit unseen, so the RC2 discipline (unmeasured != measured
        # zero) forces a fall-through to the VoIP proxy for zero-CP users. Presence is never
        # affected. Back-compat: a tenant omitting the DR flags (legacy fixtures) reads as
        # loaded+complete, so every pre-existing pin above stays green unchanged.
        It 'Falls to the VoIP proxy on a CP-zero user when the Direct Routing log was NOT loaded (PstnDirectRoutingLoaded=false)' {
            $ctx = [PSCustomObject]@{ UPN = 'nodr@contoso.com'; TeamsCalls = 8 }
            $tenant = @{
                AvailableData           = @('PstnData')
                PstnCallProfile         = @{ 'nodr@contoso.com' = @{ Total = 0; Conference = 0 } }
                PstnDataComplete        = $true
                PstnDirectRoutingLoaded = $false
            }
            $result = Test-HasPstnEvidence -Ctx $ctx -Tenant $tenant
            $result.Authoritative | Should -BeFalse
            $result.HasUsage      | Should -BeTrue
            $result.CallCount     | Should -Be 8
        }

        It 'A CP-positive user stays authoritative-present even when the Direct Routing log was not loaded (presence proves presence)' {
            $ctx = [PSCustomObject]@{ UPN = 'cp@contoso.com'; TeamsCalls = 0 }
            $tenant = @{
                AvailableData           = @('PstnData')
                PstnCallProfile         = @{ 'cp@contoso.com' = @{ Total = 5; Conference = 0 } }
                PstnDataComplete        = $true
                PstnDirectRoutingLoaded = $false
            }
            $result = Test-HasPstnEvidence -Ctx $ctx -Tenant $tenant
            $result.Authoritative | Should -BeTrue
            $result.HasUsage      | Should -BeTrue
            $result.CallCount     | Should -Be 5
        }

        It 'Falls to the VoIP proxy on a CP-zero user when the Direct Routing log was TRUNCATED (PstnDirectRoutingComplete=false)' {
            $ctx = [PSCustomObject]@{ UPN = 'drtrunc@contoso.com'; TeamsCalls = 2 }
            $tenant = @{
                AvailableData             = @('PstnData')
                PstnCallProfile           = @{ 'drtrunc@contoso.com' = @{ Total = 0; Conference = 0; DirectRouting = 0 } }
                PstnDataComplete          = $true
                PstnDirectRoutingLoaded   = $true
                PstnDirectRoutingComplete = $false
            }
            $result = Test-HasPstnEvidence -Ctx $ctx -Tenant $tenant
            $result.Authoritative | Should -BeFalse
            $result.HasUsage      | Should -BeTrue
            $result.CallCount     | Should -Be 2
        }

        It 'A CP-zero user stays authoritative-absent when the Direct Routing log was loaded AND complete' {
            $ctx = [PSCustomObject]@{ UPN = 'clear@contoso.com'; TeamsCalls = 9 }
            $tenant = @{
                AvailableData             = @('PstnData')
                PstnCallProfile           = @{ 'clear@contoso.com' = @{ Total = 0; Conference = 0; DirectRouting = 0 } }
                PstnDataComplete          = $true
                PstnDirectRoutingLoaded   = $true
                PstnDirectRoutingComplete = $true
            }
            $result = Test-HasPstnEvidence -Ctx $ctx -Tenant $tenant
            $result.Authoritative | Should -BeTrue
            $result.HasUsage      | Should -BeFalse
            $result.CallCount     | Should -Be 0
        }

        It 'Back-compat: a tenant omitting the DR flags keeps the pre-existing confirmed-zero (Authoritative=true) on a CP-zero user' {
            $ctx = [PSCustomObject]@{ UPN = 'legacy2@contoso.com'; TeamsCalls = 7 }
            $tenant = @{
                AvailableData    = @('PstnData')
                PstnCallProfile  = @{ 'legacy2@contoso.com' = @{ Total = 0; Conference = 0 } }
                PstnDataComplete = $true
                # PstnDirectRoutingLoaded / PstnDirectRoutingComplete intentionally absent
            }
            $result = Test-HasPstnEvidence -Ctx $ctx -Tenant $tenant
            $result.Authoritative | Should -BeTrue
            $result.HasUsage      | Should -BeFalse
            $result.CallCount     | Should -Be 0
        }
    }
}

Describe 'Test-PstnDataComplete (Task B1 -- PR #87 follow-up, consolidates 5 duplicated inline sites)' {
    # Pure extraction of the completeness expression duplicated across Test-HasPstnEvidence
    # (this file), 105-TeamsPhone.ps1 (x2), 106-PstnCallingPlanRightsize.ps1, and
    # 250-AudioConfShelfware.ps1. Zero behavior change from the original inline semantics:
    # an ABSENT PstnDataComplete key is treated as complete (legacy contract).
    It 'Returns true when PstnData is available and PstnDataComplete is explicitly true' {
        $tenant = @{ AvailableData = @('PstnData'); PstnCallProfile = @{}; PstnDataComplete = $true }
        Test-PstnDataComplete -Tenant $tenant | Should -BeTrue
    }

    It 'Returns false when PstnData is available and PstnDataComplete is explicitly false (truncated)' {
        $tenant = @{ AvailableData = @('PstnData'); PstnCallProfile = @{}; PstnDataComplete = $false }
        Test-PstnDataComplete -Tenant $tenant | Should -BeFalse
    }

    It 'Returns true (legacy contract) when PstnData is available and the PstnDataComplete key is absent entirely' {
        $tenant = @{ AvailableData = @('PstnData') }
        Test-PstnDataComplete -Tenant $tenant | Should -BeTrue
    }

    It 'Returns false when the PstnData AvailableData token itself is absent, even if PstnDataComplete is true' {
        $tenant = @{ AvailableData = @('ActivityData'); PstnDataComplete = $true }
        Test-PstnDataComplete -Tenant $tenant | Should -BeFalse
    }

    It 'Returns false when AvailableData itself is entirely absent from the tenant' {
        $tenant = @{ PstnDataComplete = $true }
        Test-PstnDataComplete -Tenant $tenant | Should -BeFalse
    }
}

Describe 'Get-TenantFamilyInfo (external-review money batch 2026-07-12, finding 1.4)' {
    # The orchestrator's inline tenant-family/arbitrage-seat regexes missed the modern
    # MICROSOFT365_E3/E5 partnumbers, modern M365_BUSINESS_*, and every EEA no-Teams
    # variant -- misclassifying fully-unbundled EEA tenants as 'Mixed' (wrong 080 rescue
    # target) and undercounting arbitrage seats (an 800-seat MICROSOFT365_E3 tenant read
    # as 0 E3 seats, leaving E3ToBpEligible open on a tenant that can never fit the
    # 300-seat Business cap). Extracted into this exported helper so it is testable.
    BeforeAll {
        $repoRoot = "$PSScriptRoot\.."
        $script:tfSkuData = Initialize-SkuData -ScriptRoot $repoRoot -WarningAction SilentlyContinue
        function script:New-SubSku {
            param([string]$Part, [int]$Consumed)
            [PSCustomObject]@{ SkuPartNumber = $Part; ConsumedUnits = $Consumed }
        }
    }

    It 'Classifies a pure modern MICROSOFT365_E3 tenant as Enterprise (old regex missed it -> Mixed)' {
        $subs = @((New-SubSku 'MICROSOFT365_E3' 800))
        $info = Get-TenantFamilyInfo -SubscribedSkus $subs -SkuData $script:tfSkuData
        $info.TenantFamily | Should -Be 'Enterprise'
    }

    It 'Classifies a fully Teams-unbundled EEA enterprise tenant as Enterprise, not Mixed' {
        $subs = @((New-SubSku 'Microsoft_365_E3_(no_Teams)' 300), (New-SubSku 'O365_w/o_Teams_Bundle_E3' 50))
        $info = Get-TenantFamilyInfo -SubscribedSkus $subs -SkuData $script:tfSkuData
        $info.TenantFamily | Should -Be 'Enterprise'
    }

    It 'Classifies a modern M365_BUSINESS_STANDARD tenant as Business (old family regex missed ^M365_BUSINESS)' {
        $subs = @((New-SubSku 'M365_BUSINESS_STANDARD' 40))
        $info = Get-TenantFamilyInfo -SubscribedSkus $subs -SkuData $script:tfSkuData
        $info.TenantFamily | Should -Be 'Business'
    }

    It 'Classifies an EEA no-Teams Business tenant as Business' {
        $subs = @((New-SubSku 'Microsoft_365_Business_Standard_EEA_(no_Teams)' 25))
        $info = Get-TenantFamilyInfo -SubscribedSkus $subs -SkuData $script:tfSkuData
        $info.TenantFamily | Should -Be 'Business'
    }

    It 'Classifies enterprise + business co-tenancy as Mixed' {
        $subs = @((New-SubSku 'SPE_E3' 100), (New-SubSku 'SPB' 20))
        $info = Get-TenantFamilyInfo -SubscribedSkus $subs -SkuData $script:tfSkuData
        $info.TenantFamily | Should -Be 'Mixed'
    }

    It 'Legacy behavior preserved: ENTERPRISEPACK -> Enterprise, O365_BUSINESS_PREMIUM -> Business' {
        (Get-TenantFamilyInfo -SubscribedSkus @((New-SubSku 'ENTERPRISEPACK' 10)) -SkuData $script:tfSkuData).TenantFamily | Should -Be 'Enterprise'
        (Get-TenantFamilyInfo -SubscribedSkus @((New-SubSku 'O365_BUSINESS_PREMIUM' 10)) -SkuData $script:tfSkuData).TenantFamily | Should -Be 'Business'
    }

    It 'Counts MICROSOFT365_E3 and no-Teams M365 E3 seats into the E3 arbitrage total (the 800-seat undercount)' {
        # 30 SPE_E3 + 800 MICROSOFT365_E3: the old literal-only sum read 30 seats and left
        # the 250-seat gate open on a tenant with 830 E3-family seats.
        $subs = @((New-SubSku 'SPE_E3' 30), (New-SubSku 'MICROSOFT365_E3' 800), (New-SubSku 'SPB' 10))
        $info = Get-TenantFamilyInfo -SubscribedSkus $subs -SkuData $script:tfSkuData
        $info.SpeE3Consumed | Should -Be 830
        $info.CombinedArbitrageSeats | Should -Be 840
        $info.CombinedArbitrageSeats | Should -BeGreaterThan 250 -Because 'the E3->BP gate must close on this tenant'
    }

    It 'Counts no-Teams Business variant seats into the Business-family 300-cap total' {
        $subs = @((New-SubSku 'M365_BUSINESS_STANDARD' 100), (New-SubSku 'Microsoft_365_Business_Standard_EEA_(no_Teams)' 60))
        $info = Get-TenantFamilyInfo -SubscribedSkus $subs -SkuData $script:tfSkuData
        $info.BizFamilyConsumed | Should -Be 160
    }

    It 'Ignores zero-consumed subscriptions' {
        $subs = @((New-SubSku 'SPE_E3' 0), (New-SubSku 'SPB' 5))
        $info = Get-TenantFamilyInfo -SubscribedSkus $subs -SkuData $script:tfSkuData
        $info.TenantFamily | Should -Be 'Business'
        $info.SpeE3Consumed | Should -Be 0
    }

    It 'Works without SkuData (regex-only fallback keeps legacy classification)' {
        $subs = @((New-SubSku 'SPE_E3' 10))
        $info = Get-TenantFamilyInfo -SubscribedSkus $subs -SkuData $null
        $info.TenantFamily | Should -Be 'Enterprise'
    }

    It 'Counts STANDARDPACK/OFFICESUBSCRIPTION seats correctly when no variant partnumber is present' {
        $subs = @((New-SubSku 'STANDARDPACK' 12), (New-SubSku 'OFFICESUBSCRIPTION' 7), (New-SubSku 'SPB' 1))
        $info = Get-TenantFamilyInfo -SubscribedSkus $subs -SkuData $script:tfSkuData
        $info.StdpackConsumed | Should -Be 12
        $info.AppsEntConsumed | Should -Be 7
        $info.CombinedArbitrageSeats | Should -Be 20
    }

    It 'Classifies a >=500-seat HUB no-Teams M3 tenant as Enterprise via alias resolution (self-review correctness finding)' {
        # A first draft that only widened the entPattern/premiumSuites literal list still
        # missed this and several other EEA/HUB/unattended-license variants -- resolving
        # through the canonical PlanCapabilityAliases map (M365SkuData.json) closes the
        # whole class at once instead of an ever-growing literal list.
        $subs = @((New-SubSku 'O365_w/o Teams Bundle_M3_(500_seats_min)_HUB' 600))
        $info = Get-TenantFamilyInfo -SubscribedSkus $subs -SkuData $script:tfSkuData
        $info.TenantFamily | Should -Be 'Enterprise'
        $info.SpeE3Consumed | Should -Be 600
    }

    It 'Counts the M5 HUB and EEA no-Teams-E5-without-Audio-Conferencing variants as Enterprise' {
        $subs = @((New-SubSku 'O365_w/o_Teams_Bundle_M5_(500_seats_min)_HUB' 500),
                  (New-SubSku 'Microsoft_365_E5_without_Audio_Conferencing' 20))
        $info = Get-TenantFamilyInfo -SubscribedSkus $subs -SkuData $script:tfSkuData
        $info.TenantFamily | Should -Be 'Enterprise'
    }

    It 'Classifies the EEA F1/F3 and no-Teams-E1 variants as Enterprise via their F-series/E1 alias' {
        $subs = @((New-SubSku 'Microsoft_365_F1_EEA_(no_Teams)' 50),
                  (New-SubSku 'Office_365_E1_(no_Teams)' 30))
        $info = Get-TenantFamilyInfo -SubscribedSkus $subs -SkuData $script:tfSkuData
        $info.TenantFamily | Should -Be 'Enterprise'
    }

    It 'Exposes the matched Business-family partnumbers (CodeRabbit finding: single source of truth for SummaryEngine)' {
        # SummaryEngine.psm1 needs the per-SKU friendly-name breakdown for its "N/300"
        # warning, which this helper's aggregate count alone can't provide -- exposing the
        # matched-SKU list lets it consume this as the single source of truth instead of
        # re-deriving a second copy of $bizPattern (the exact drift class this PR fixes).
        # The zero-consumed probe is deliberately a TRIO member (O365_BUSINESS_ESSENTIALS =
        # Business Basic), not O365_BUSINESS: after the EX-06 split, Apps for Business is
        # excluded from MatchedBusinessSkus at ANY seat count, so probing with it would pass
        # for a second reason and stop discriminating the zero-consumed skip it names.
        $subs = @((New-SubSku 'M365_BUSINESS_STANDARD' 100), (New-SubSku 'SPE_E3' 50), (New-SubSku 'O365_BUSINESS_ESSENTIALS' 0))
        $info = Get-TenantFamilyInfo -SubscribedSkus $subs -SkuData $script:tfSkuData
        $info.MatchedBusinessSkus | Should -Contain 'M365_BUSINESS_STANDARD'
        $info.MatchedBusinessSkus | Should -Not -Contain 'SPE_E3'
        $info.MatchedBusinessSkus | Should -Not -Contain 'O365_BUSINESS_ESSENTIALS' -Because 'zero-consumed subscriptions are skipped entirely -- a trio SKU is kept out by the seat count alone'
    }

    It 'Tolerates a malformed (non-numeric) ConsumedUnits value instead of throwing (self-review finding)' {
        # Old orchestrator code's bare "-gt 0" comparison silently skipped a non-numeric
        # value; the naive [int] cast in an early draft threw and aborted the whole run.
        $subs = @([PSCustomObject]@{ SkuPartNumber = 'SPE_E3'; ConsumedUnits = 'not-a-number' },
                  (New-SubSku 'SPE_E3' 10))
        { $script:mfInfo = Get-TenantFamilyInfo -SubscribedSkus $subs -SkuData $script:tfSkuData } | Should -Not -Throw
        $script:mfInfo.SpeE3Consumed | Should -Be 10
    }

    Context 'CombinedArbitrageSeats covers the full Enterprise-family population (seat-cap protection sweep, 2026-07-12, adversarial review finding)' {
        # Before this fix, CombinedArbitrageSeats = BizFamilyConsumed + StdpackConsumed +
        # SpeE3Consumed + AppsEntConsumed -- Business seats plus ONLY the three literal
        # SKUs 190-Arbitrage's per-SKU paths key off of. 080-FrontlinePipeline's
        # premium-suite rescue (SPE_E5/ENTERPRISEPACK/ENTERPRISEPREMIUM included) and
        # 195-FrankensteinSuite's F-series leg (SPE_F1/DESKLESSPACK/M365_F1 -- NONE of
        # which the narrow sum ever counted) reused that same total, so a tenant whose
        # Enterprise-family seats sat entirely outside those three SKUs sailed through the
        # 250-seat gate at a near-zero count.
        It 'Counts SPE_E5 seats into CombinedArbitrageSeats (previously invisible to it -- 080''s actual trigger population)' {
            $subs = @((New-SubSku 'SPE_E5' 5000), (New-SubSku 'SPB' 10))
            $info = Get-TenantFamilyInfo -SubscribedSkus $subs -SkuData $script:tfSkuData
            $info.TenantFamily | Should -Be 'Mixed'
            # Old formula would have read 10 (just the SPB seats) -- the exact gap that let
            # 080 steer every archive-bearing user on this tenant onto Business Basic.
            $info.CombinedArbitrageSeats | Should -Be 5010
            $info.CombinedArbitrageSeats | Should -BeGreaterThan 250 -Because 'the 080 FRONTLINE_RESCUE Business Basic path must close on this tenant'
        }

        It 'Counts ENTERPRISEPACK/ENTERPRISEPREMIUM seats into CombinedArbitrageSeats' {
            $subs = @((New-SubSku 'ENTERPRISEPACK' 3000), (New-SubSku 'ENTERPRISEPREMIUM' 2000), (New-SubSku 'SPB' 10))
            $info = Get-TenantFamilyInfo -SubscribedSkus $subs -SkuData $script:tfSkuData
            $info.CombinedArbitrageSeats | Should -Be 5010
        }

        It 'Counts F-series (SPE_F1/DESKLESSPACK/M365_F1) seats into CombinedArbitrageSeats (previously counted ZERO -- 195''s entire trigger population)' {
            $subs = @((New-SubSku 'SPE_F1' 5000), (New-SubSku 'SPB' 10))
            $info = Get-TenantFamilyInfo -SubscribedSkus $subs -SkuData $script:tfSkuData
            # Old formula counted F-series in none of Stdpack/SpeE3/AppsEnt -- would have
            # read 10 (just SPB), the exact gap that let 195 offer Business Premium
            # consolidation to every F-series+add-on user on this tenant.
            $info.CombinedArbitrageSeats | Should -Be 5010
            $info.CombinedArbitrageSeats | Should -BeGreaterThan 250 -Because 'the 195 FRANKENSTEIN_FRONTLINE Business Premium leg must close on this tenant'
        }

        It 'Exposes EntFamilyConsumed as the full Enterprise-family sum, independent of the three narrow per-SKU counters' {
            $subs = @((New-SubSku 'SPE_E5' 100), (New-SubSku 'SPE_F1' 50), (New-SubSku 'SPE_E3' 20))
            $info = Get-TenantFamilyInfo -SubscribedSkus $subs -SkuData $script:tfSkuData
            $info.EntFamilyConsumed | Should -Be 170
            $info.SpeE3Consumed | Should -Be 20   # unchanged: still SPE_E3-literal only
        }

        It 'Excludes F5 Security/Compliance add-on bundles (SPE_F5_SEC/SECCOMP/COMP) from the seat sum -- they ride on the same base F-series seats, not their own trigger population (CodeRabbit finding, PR #53)' {
            # A user holds SPE_F1 (base) PLUS SPE_F5_SEC (add-on, layered on top) -- the
            # SAME 40 real users, not 80. entPattern's 'SPE_F' alternative matches both
            # partnumbers, so a naive sum would double-count every one of them.
            $subs = @((New-SubSku 'SPE_F1' 40), (New-SubSku 'SPE_F5_SEC' 40), (New-SubSku 'SPB' 10))
            $info = Get-TenantFamilyInfo -SubscribedSkus $subs -SkuData $script:tfSkuData
            $info.EntFamilyConsumed | Should -Be 40
            $info.CombinedArbitrageSeats | Should -Be 50

            # Same exclusion for the other two F5 add-on variants -- the test above only
            # exercised SEC; extending to SECCOMP/COMP proves the exclusion is data-driven
            # (reads $SkuData.AddOnBundles, which merges all three from M365SkuData.json's
            # own addOnBundles array) rather than accidentally correct for one literal.
            $subsSeccomp = @((New-SubSku 'SPE_F1' 40), (New-SubSku 'SPE_F5_SECCOMP' 40), (New-SubSku 'SPB' 10))
            (Get-TenantFamilyInfo -SubscribedSkus $subsSeccomp -SkuData $script:tfSkuData).EntFamilyConsumed | Should -Be 40

            $subsComp = @((New-SubSku 'SPE_F1' 40), (New-SubSku 'SPE_F5_COMP' 40), (New-SubSku 'SPB' 10))
            (Get-TenantFamilyInfo -SubscribedSkus $subsComp -SkuData $script:tfSkuData).EntFamilyConsumed | Should -Be 40
        }

        It 'Does not double-count: EntFamilyConsumed for an SPE_E3-only tenant equals the old narrow sum exactly (regression parity)' {
            # Reproduces the pre-existing 'Counts MICROSOFT365_E3...' fixture's total via
            # the new formula to prove no behavior drift when only the narrow three SKUs
            # are present (byte-identical CombinedArbitrageSeats to before this fix).
            $subs = @((New-SubSku 'SPE_E3' 30), (New-SubSku 'MICROSOFT365_E3' 800), (New-SubSku 'SPB' 10))
            $info = Get-TenantFamilyInfo -SubscribedSkus $subs -SkuData $script:tfSkuData
            $info.CombinedArbitrageSeats | Should -Be 840
        }
    }
}

Describe 'Get-TenantFamilyInfo EX-06 Apps-for-Business split (expert answer A3, rulings F6/F10)' {
    # EX-06 (BUGS/expert-answers-2026-08-29.md): Microsoft's aggregate 300-seat cap names
    # ONLY the Business Basic/Standard/Premium trio; Apps for Business has its OWN separate
    # 300 cap. $bizPattern's bare ^O365_BUSINESS/^SMB_BUSINESS prefixes matched the exact
    # Apps-for-Business partnumbers into the trio count, inflating the exec 300-cap warning
    # and closing 278-BundleOpportunity's <250 gate early. The split moves them into
    # AppsForBusinessConsumed / MatchedAppsForBusinessSkus while keeping TenantFamily and
    # CombinedArbitrageSeats byte-identical.
    BeforeAll {
        $repoRoot = "$PSScriptRoot\.."
        $script:ex06SkuData = Initialize-SkuData -ScriptRoot $repoRoot -WarningAction SilentlyContinue
        function script:New-Ex06Sub {
            param([string]$Part, [int]$Consumed)
            [PSCustomObject]@{ SkuPartNumber = $Part; ConsumedUnits = $Consumed }
        }
    }

    It 'Drift matrix: TenantFamily and CombinedArbitrageSeats byte-identical to master 3d8c8a6 on every fixture (spec-lane-E-bizcap 4.1; kills mutant M3)' {
        # Expected values measured FIRST-HAND against modules/Helpers.psm1 at master
        # 3d8c8a6 (drift harness run 2026-08-29), hardcoded per the spec-naming rule --
        # NOT re-derived from the new code, so a formula regression cannot self-certify.
        $matrix = @(
            @{ Name = 'pure-Enterprise';      Subs = @((New-Ex06Sub 'SPE_E3' 100)); Family = 'Enterprise'; Combined = 100 }
            @{ Name = 'pure-trio-Business';   Subs = @((New-Ex06Sub 'O365_BUSINESS_PREMIUM' 40), (New-Ex06Sub 'SMB_BUSINESS_ESSENTIALS' 10)); Family = 'Business'; Combined = 50 }
            @{ Name = 'Mixed';                Subs = @((New-Ex06Sub 'SPE_E3' 100), (New-Ex06Sub 'SPB' 20)); Family = 'Mixed'; Combined = 120 }
            @{ Name = 'AppsForBusiness-only'; Subs = @((New-Ex06Sub 'O365_BUSINESS' 30)); Family = 'Business'; Combined = 30 }
            @{ Name = 'trio+Apps';            Subs = @((New-Ex06Sub 'M365_BUSINESS_STANDARD' 200), (New-Ex06Sub 'O365_BUSINESS' 60), (New-Ex06Sub 'SMB_BUSINESS' 15)); Family = 'Business'; Combined = 275 }
            @{ Name = 'EEA-noTeams-Business'; Subs = @((New-Ex06Sub 'M365_BUSINESS_STANDARD' 100), (New-Ex06Sub 'Microsoft_365_Business_Standard_EEA_(no_Teams)' 60)); Family = 'Business'; Combined = 160 }
        )
        foreach ($f in $matrix) {
            $info = Get-TenantFamilyInfo -SubscribedSkus $f.Subs -SkuData $script:ex06SkuData
            $info.TenantFamily | Should -Be $f.Family -Because "fixture $($f.Name): classification must not move"
            $info.CombinedArbitrageSeats | Should -Be $f.Combined -Because "fixture $($f.Name): every arbitrage-gate consumer reads this and it must not move"
        }
    }

    It 'Splits trio-only BizFamilyConsumed from AppsForBusinessConsumed on a trio+Apps tenant (spec 4.2; kills mutant M1)' {
        $subs = @((New-Ex06Sub 'M365_BUSINESS_STANDARD' 200), (New-Ex06Sub 'O365_BUSINESS' 60), (New-Ex06Sub 'SMB_BUSINESS' 15))
        $info = Get-TenantFamilyInfo -SubscribedSkus $subs -SkuData $script:ex06SkuData
        $info.BizFamilyConsumed | Should -Be 200 -Because 'the trio count must hold only Basic/Standard/Premium seats'
        $info.AppsForBusinessConsumed | Should -Be 75
        $info.MatchedBusinessSkus | Should -Contain 'M365_BUSINESS_STANDARD'
        $info.MatchedBusinessSkus | Should -Not -Contain 'O365_BUSINESS'
        $info.MatchedBusinessSkus | Should -Not -Contain 'SMB_BUSINESS'
        $info.MatchedAppsForBusinessSkus | Should -Contain 'O365_BUSINESS'
        $info.MatchedAppsForBusinessSkus | Should -Contain 'SMB_BUSINESS' -Because 'SMB_BUSINESS is caught by the exact set (and via its O365_BUSINESS canonical)'
    }

    It 'Suffix protection: the suffixed trio spellings still count into the TRIO (spec 4.3, the mutation-magnet; kills mutant M2)' {
        # The exact-match Apps set must NOT swallow the trio partnumbers the same bare
        # prefixes also match -- a prefix rewrite here silently deletes real trio seats
        # from the 300-cap count.
        $subs = @((New-Ex06Sub 'O365_BUSINESS_ESSENTIALS' 10), (New-Ex06Sub 'O365_BUSINESS_PREMIUM' 20), (New-Ex06Sub 'SMB_BUSINESS_ESSENTIALS' 5))
        $info = Get-TenantFamilyInfo -SubscribedSkus $subs -SkuData $script:ex06SkuData
        $info.BizFamilyConsumed | Should -Be 35
        $info.AppsForBusinessConsumed | Should -Be 0
        $info.MatchedBusinessSkus | Should -Contain 'O365_BUSINESS_ESSENTIALS'
        $info.MatchedBusinessSkus | Should -Contain 'O365_BUSINESS_PREMIUM'
        $info.MatchedBusinessSkus | Should -Contain 'SMB_BUSINESS_ESSENTIALS'
        $info.MatchedAppsForBusinessSkus | Should -BeNullOrEmpty
    }

    It '278 release: trio-only BizFamilyConsumed passes the <250 gate where the old trio+Apps sum blocked it (intended release per F10; spec 4.4)' {
        # 278-BundleOpportunity gates on TenantContext.BusinessFamilyConsumed -lt 250 (the
        # orchestrator threads BizFamilyConsumed straight into it). Apps-for-Business seats
        # do not consume trio headroom (F10), so this tenant's consolidation path opens.
        # The gate reads the VALUE -- asserting the value crosses the threshold is the test.
        $subs = @((New-Ex06Sub 'M365_BUSINESS_STANDARD' 240), (New-Ex06Sub 'O365_BUSINESS' 60))
        $info = Get-TenantFamilyInfo -SubscribedSkus $subs -SkuData $script:ex06SkuData
        $info.BizFamilyConsumed | Should -Be 240
        $info.BizFamilyConsumed | Should -BeLessThan 250 -Because 'the trio-only count opens the 278 gate on this tenant'
        ($info.BizFamilyConsumed + $info.AppsForBusinessConsumed) | Should -BeGreaterOrEqual 250 -Because 'the pre-split sum would have closed it -- this pins the release as real'
        $info.CombinedArbitrageSeats | Should -Be 300 -Because 'master 3d8c8a6 value: the arbitrage gate input still sees every seat'
    }
}

Describe 'Get-PremiumSuiteSet / Test-IsPremiumSuite (deep-review bonus 4, decision D1)' {
    # D1: M365SkuData.json's premiumSuites array must stay Enterprise-only -- it feeds
    # Get-TenantFamilyInfo's Enterprise/Business/Mixed classification, and a Business
    # partnumber landing in it would misclassify every Business-family tenant as
    # Enterprise. 025-NonHumanPremium and 080-FrontlinePipeline each hardcoded their own
    # literal SPE_E3/SPE_E5/.../SPB/O365_BUSINESS_PREMIUM list (drifting from each other
    # and from the JSON, and never resolving no-Teams/EEA/HUB alias spellings). This
    # helper pair is the single source of truth: the canonical Enterprise set always
    # comes from SkuData.PremiumSuites; Business Premium (SPB) / Business Standard
    # (O365_BUSINESS_PREMIUM -- confusingly named String ID, verified against Microsoft
    # Learn's licensing-service-plan-reference 2026-07-19: SPB = "Microsoft 365 Business
    # Premium", O365_BUSINESS_PREMIUM = "Microsoft 365 Business Standard") are added ONLY
    # via the -IncludeBusinessFamily switch, never the JSON list itself.
    BeforeAll {
        $repoRoot = Split-Path $PSScriptRoot -Parent
        $script:psSkuData = Initialize-SkuData -ScriptRoot $repoRoot -WarningAction SilentlyContinue
    }

    It 'Drift guard: M365SkuData.json premiumSuites never gains a Business-family partnumber (D1)' {
        $script:psSkuData.PremiumSuites | Should -Not -Contain 'SPB'
        $script:psSkuData.PremiumSuites | Should -Not -Contain 'O365_BUSINESS_PREMIUM'
    }

    It 'Returns a HashSet[string] containing the JSON premiumSuites entries by default' {
        $set = Get-PremiumSuiteSet -SkuData $script:psSkuData
        ($set -is [System.Collections.Generic.HashSet[string]]) | Should -BeTrue
        $set.Contains('SPE_E3') | Should -BeTrue
        $set.Contains('ENTERPRISEPACK') | Should -BeTrue
    }

    It 'Excludes Business-family SKUs without -IncludeBusinessFamily' {
        $set = Get-PremiumSuiteSet -SkuData $script:psSkuData
        $set.Contains('SPB') | Should -BeFalse
        $set.Contains('O365_BUSINESS_PREMIUM') | Should -BeFalse
    }

    It 'Adds SPB and O365_BUSINESS_PREMIUM only when -IncludeBusinessFamily is passed' {
        $set = Get-PremiumSuiteSet -SkuData $script:psSkuData -IncludeBusinessFamily
        $set.Contains('SPB') | Should -BeTrue
        $set.Contains('O365_BUSINESS_PREMIUM') | Should -BeTrue
    }

    It 'Still contains the Enterprise entries when -IncludeBusinessFamily is passed (additive, not a replacement)' {
        $set = Get-PremiumSuiteSet -SkuData $script:psSkuData -IncludeBusinessFamily
        $set.Contains('SPE_E5') | Should -BeTrue
    }

    It 'Test-IsPremiumSuite matches a canonical Enterprise SKU directly' {
        $set = Get-PremiumSuiteSet -SkuData $script:psSkuData
        Test-IsPremiumSuite -Sku 'SPE_E3' -Set $set -SkuData $script:psSkuData | Should -BeTrue
    }

    It 'Test-IsPremiumSuite resolves a no-Teams alias spelling to its canonical Enterprise base (Microsoft_365_E3_(no_Teams) -> SPE_E3)' {
        $set = Get-PremiumSuiteSet -SkuData $script:psSkuData
        Test-IsPremiumSuite -Sku 'Microsoft_365_E3_(no_Teams)' -Set $set -SkuData $script:psSkuData | Should -BeTrue
    }

    It 'Test-IsPremiumSuite resolves the >=500-seat HUB no-Teams M3 spelling to its Enterprise canonical base' {
        $set = Get-PremiumSuiteSet -SkuData $script:psSkuData
        Test-IsPremiumSuite -Sku 'O365_w/o Teams Bundle_M3_(500_seats_min)_HUB' -Set $set -SkuData $script:psSkuData | Should -BeTrue
    }

    It 'Test-IsPremiumSuite resolves the no-Teams Business Premium alias spelling only when the set includes the Business family' {
        $bizSet = Get-PremiumSuiteSet -SkuData $script:psSkuData -IncludeBusinessFamily
        Test-IsPremiumSuite -Sku 'Microsoft_365_Business_Premium_(no_Teams)' -Set $bizSet -SkuData $script:psSkuData | Should -BeTrue

        $entOnlySet = Get-PremiumSuiteSet -SkuData $script:psSkuData
        Test-IsPremiumSuite -Sku 'Microsoft_365_Business_Premium_(no_Teams)' -Set $entOnlySet -SkuData $script:psSkuData | Should -BeFalse
    }

    It 'Test-IsPremiumSuite returns false for an unrelated SKU with no alias entry' {
        $set = Get-PremiumSuiteSet -SkuData $script:psSkuData -IncludeBusinessFamily
        Test-IsPremiumSuite -Sku 'FLOW_FREE' -Set $set -SkuData $script:psSkuData | Should -BeFalse
    }

    It 'Test-IsPremiumSuite tolerates a null/empty Sku or a null Set without throwing' {
        $set = Get-PremiumSuiteSet -SkuData $script:psSkuData
        { Test-IsPremiumSuite -Sku $null -Set $set -SkuData $script:psSkuData } | Should -Not -Throw
        Test-IsPremiumSuite -Sku $null -Set $set -SkuData $script:psSkuData | Should -BeFalse
        Test-IsPremiumSuite -Sku '' -Set $set -SkuData $script:psSkuData | Should -BeFalse
        { Test-IsPremiumSuite -Sku 'SPE_E3' -Set $null -SkuData $script:psSkuData } | Should -Not -Throw
        Test-IsPremiumSuite -Sku 'SPE_E3' -Set $null -SkuData $script:psSkuData | Should -BeFalse
    }
}

Describe 'Get-CombinedArbitrageSeats (CodeRabbit DRY finding, PR #53 -- single source of truth for 080/195/279)' {
    It 'Returns the tenant value when present and non-null' {
        Get-CombinedArbitrageSeats -Tenant @{ CombinedArbitrageSeats = 50 } | Should -Be 50
    }

    It 'Returns the over-cap sentinel (999) when the key is absent' {
        Get-CombinedArbitrageSeats -Tenant @{} | Should -Be 999
    }

    It 'Returns the over-cap sentinel (999) when the key is present but $null (null-safety hardening)' {
        # ContainsKey alone is $true here -- PowerShell's -le/-gt treat $null as
        # satisfying most comparisons, so a naive ContainsKey-only default would have let
        # this open the risky branch instead of closing it.
        Get-CombinedArbitrageSeats -Tenant @{ CombinedArbitrageSeats = $null } | Should -Be 999
    }

    It 'Returns 0 correctly (falsy-but-valid value is not mistaken for missing)' {
        Get-CombinedArbitrageSeats -Tenant @{ CombinedArbitrageSeats = 0 } | Should -Be 0
    }

    It 'Returns the over-cap sentinel (999) when Tenant itself is $null (CodeRabbit round-2 finding)' {
        # A naive $Tenant.ContainsKey(...) call throws "method invocation on a null-valued
        # expression" instead of degrading to the documented safe default.
        Get-CombinedArbitrageSeats -Tenant $null | Should -Be 999
    }
}

Describe 'Get-CopilotActiveApps (Copilot Adoption tab click-fix follow-up, 2026-07-12)' {
    It 'Returns an empty array when CopilotUsage is null' {
        Get-CopilotActiveApps -CopilotUsage $null | Should -BeNullOrEmpty
    }

    It 'Returns clean app names in report-column order for the apps with activity' {
        $cu = [PSCustomObject]@{
            'Microsoft Teams Copilot Last Activity Date' = '2025-03-20'
            'Word Copilot Last Activity Date'            = ''
            'Excel Copilot Last Activity Date'           = '2025-03-21'
            'PowerPoint Copilot Last Activity Date'       = ''
            'Outlook Copilot Last Activity Date'          = ''
            'OneNote Copilot Last Activity Date'          = ''
            'Loop Copilot Last Activity Date'             = ''
            'Copilot Chat Last Activity Date'             = '2025-03-22'
        }
        $apps = Get-CopilotActiveApps -CopilotUsage $cu
        $apps | Should -Be @('Teams', 'Excel', 'Chat')
    }

    It 'Names Copilot Chat as "Chat", not the raw column name' {
        # This is the exact bug: the scenario's old regex-based extraction
        # (-replace ' Copilot Last Activity Date','') never matched
        # 'Copilot Chat Last Activity Date' because 'Copilot' sits at the START of that
        # column name, not immediately before 'Last Activity Date'.
        $cu = [PSCustomObject]@{ 'Copilot Chat Last Activity Date' = '2025-03-22' }
        $apps = Get-CopilotActiveApps -CopilotUsage $cu
        $apps | Should -Be @('Chat')
        $apps | Should -Not -Contain 'Copilot Chat Last Activity Date'
    }

    It '-WithRecency returns App + DaysAgo objects in report-column order (injectable -Now)' {
        $cu = [PSCustomObject]@{
            'Microsoft Teams Copilot Last Activity Date' = '2026-07-12'
            'Excel Copilot Last Activity Date'           = '2026-06-01'
            'Copilot Chat Last Activity Date'            = '2026-07-15'
        }
        $now = [datetime]::new(2026, 7, 15, 10, 0, 0, [System.DateTimeKind]::Utc)
        $detail = @(Get-CopilotActiveApps -CopilotUsage $cu -WithRecency -Now $now)
        $detail.Count | Should -Be 3
        # Report-column order preserved (sorting is the caller's presentation choice)
        $detail[0].App | Should -Be 'Teams';  $detail[0].DaysAgo | Should -Be 3
        $detail[1].App | Should -Be 'Excel';  $detail[1].DaysAgo | Should -Be 44
        $detail[2].App | Should -Be 'Chat';   $detail[2].DaysAgo | Should -Be 0
    }

    It '-WithRecency returns DaysAgo $null (not a fake 0) for an unparseable activity date' {
        $cu = [PSCustomObject]@{ 'Word Copilot Last Activity Date' = 'not-a-date' }
        $now = [datetime]::new(2026, 7, 15, 0, 0, 0, [System.DateTimeKind]::Utc)
        $detail = @(Get-CopilotActiveApps -CopilotUsage $cu -WithRecency -Now $now)
        $detail.Count | Should -Be 1
        $detail[0].App | Should -Be 'Word'
        $detail[0].DaysAgo | Should -BeNullOrEmpty -Because 'an unreadable date must not masquerade as "today"'
    }

    It '-WithRecency clamps a future-dated activity (clock skew) to 0, never negative' {
        $cu = [PSCustomObject]@{ 'Loop Copilot Last Activity Date' = '2026-07-16' }
        $now = [datetime]::new(2026, 7, 15, 0, 0, 0, [System.DateTimeKind]::Utc)
        $detail = @(Get-CopilotActiveApps -CopilotUsage $cu -WithRecency -Now $now)
        $detail[0].DaysAgo | Should -Be 0
    }

    It 'Without -WithRecency the plain string[] contract is unchanged (CSV column consumers)' {
        $cu = [PSCustomObject]@{
            'Microsoft Teams Copilot Last Activity Date' = '2026-07-12'
            'Copilot Chat Last Activity Date'            = '2026-07-15'
        }
        $apps = Get-CopilotActiveApps -CopilotUsage $cu
        $apps | Should -Be @('Teams', 'Chat')
        $apps[0] | Should -BeOfType [string] -Because 'OutputWriter joins these directly into the CSV column'
    }
}

Describe 'Get-TeamsDependentAddonNote (Batch 2 co-held disclosure)' {
    BeforeAll {
        $script:tdaSkuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
    }

    It 'Names a held standalone Teams Phone SKU (MCOEV) via the SkuData canonical set' {
        $note = Get-TeamsDependentAddonNote -SkuList @('STANDARDPACK', 'MCOEV') -SkuData $script:tdaSkuData
        $note | Should -Match 'Teams-capable base license'
        $note | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName 'MCOEV')))
    }

    It 'Names calling plans, Audio Conferencing and Teams Premium together -- Oxford-joined at three' {
        # IMPORTANT 3 (PR-A final wave). THE OLD VERSION OF THIS TEST IS WHY THE REGRESSION
        # SHIPPED: it asserted only that each NAME appears, never the separator, so it passed
        # unchanged when the join became ' and ' and the note started rendering
        # "X and Y and Z". $dependent is unbounded (every MCOEV*/MCOPSTN*/MCOMEETADV*
        # spelling plus the TeamsPremiumSkus set) and 101 users on the reference run hold two
        # or more, so the separator is the thing that needed pinning. Names are derived from
        # the catalogue rather than typed, so this cannot drift from Resolve-SkuFriendlyName.
        $note = Get-TeamsDependentAddonNote -SkuList @('MCOPSTN1', 'MCOMEETADV', 'Microsoft_Teams_Premium') -SkuData $script:tdaSkuData
        $n1 = Resolve-SkuFriendlyName 'MCOPSTN1'
        $n2 = Resolve-SkuFriendlyName 'MCOMEETADV'
        $n3 = Resolve-SkuFriendlyName 'Microsoft_Teams_Premium'
        $note | Should -Match ([regex]::Escape($n1))
        $note | Should -Match ([regex]::Escape($n2))
        $note | Should -Match ([regex]::Escape($n3))
        $note | Should -BeExactly " Note: this account also holds $n1, $n2, and $n3 -- these standalone add-ons require a Teams-capable base license, which the proposed target does not provide; verify how they would be re-based (or whether they should be reviewed separately) before any change."
        $note | Should -Not -Match ([regex]::Escape("$n1 and $n2")) -Because 'three add-ons must never chain plain conjunctions'
    }

    It 'Joins exactly two add-ons with a plain conjunction -- no Oxford comma at two' {
        $note = Get-TeamsDependentAddonNote -SkuList @('MCOPSTN1', 'MCOMEETADV') -SkuData $script:tdaSkuData
        $n1 = Resolve-SkuFriendlyName 'MCOPSTN1'
        $n2 = Resolve-SkuFriendlyName 'MCOMEETADV'
        $note | Should -Match ([regex]::Escape("holds $n1 and $n2 --"))
        $note | Should -Not -Match ([regex]::Escape("$n1, and")) -Because 'a two-item list takes no serial comma'
    }

    It 'A single add-on is named on its own -- no separator of either kind' {
        $note = Get-TeamsDependentAddonNote -SkuList @('STANDARDPACK', 'MCOEV') -SkuData $script:tdaSkuData
        $n1 = Resolve-SkuFriendlyName 'MCOEV'
        $note | Should -Match ([regex]::Escape("holds $n1 --"))
        $note | Should -Match 'this standalone add-on requires'
    }

    It 'Returns an empty string when no Teams-dependent add-on is held' {
        Get-TeamsDependentAddonNote -SkuList @('STANDARDPACK', 'POWER_BI_PRO') -SkuData $script:tdaSkuData | Should -Be ''
    }

    It 'Degrades to the static add-on list and the family-prefix catch-all when SkuData lacks the canonical sets' {
        # MCOMEETADV is on the static list (found even without SkuData sets).
        # MCOEV lives in SkuData.TeamsPhoneSkus, but (Finding 6, round 2) also now
        # matches unconditionally via the MCOEV* family-prefix catch-all, so it is found
        # even without SkuData -- that is the intended, more-robust behavior. TEAMS_PHONE_STANDARD
        # lives ONLY in SkuData.TeamsPhoneSkus and matches no static entry or family
        # prefix, so it still genuinely degrades to not-found without SkuData.
        (Get-TeamsDependentAddonNote -SkuList @('MCOMEETADV') -SkuData @{}) | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName 'MCOMEETADV')))
        (Get-TeamsDependentAddonNote -SkuList @('MCOEV') -SkuData @{}) | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName 'MCOEV'))) -Because 'MCOEV now also matches via the Finding 6 MCOEV* family-prefix catch-all, independent of SkuData'
        Get-TeamsDependentAddonNote -SkuList @('TEAMS_PHONE_STANDARD') -SkuData @{} | Should -Be ''
    }

    Context 'Cubic (PR #83, Finding 1+2) -- -ReplacedSku base-remains suppression + full Teams Premium set' {
        It 'Suppresses the note when a co-held standalone Teams alias (Microsoft_Teams_EEA_New) resolves to TEAMS1' {
            $note = Get-TeamsDependentAddonNote -SkuList @('STANDARDPACK', 'MCOEV', 'Microsoft_Teams_EEA_New') -SkuData $script:tdaSkuData -ReplacedSku 'STANDARDPACK'
            $note | Should -Be ''
        }

        It 'Suppresses the note when a second Teams-bundling suite (SPE_E3) is co-held' {
            $note = Get-TeamsDependentAddonNote -SkuList @('STANDARDPACK', 'MCOEV', 'SPE_E3') -SkuData $script:tdaSkuData -ReplacedSku 'STANDARDPACK'
            $note | Should -Be ''
        }

        It 'Still fires when no other Teams base is held (ReplacedSku supplied, but nothing else provides TEAMS1)' {
            $note = Get-TeamsDependentAddonNote -SkuList @('STANDARDPACK', 'MCOEV') -SkuData $script:tdaSkuData -ReplacedSku 'STANDARDPACK'
            $note | Should -Match 'Teams-capable base license'
            $note | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName 'MCOEV')))
        }

        It 'Names a held Teams Premium variant beyond the legacy literal (Teams_Premium_(for_Departments)) via the canonical set' {
            $note = Get-TeamsDependentAddonNote -SkuList @('STANDARDPACK', 'Teams_Premium_(for_Departments)') -SkuData $script:tdaSkuData
            $note | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName 'Teams_Premium_(for_Departments)')))
        }

        # 2026-10-08 catalogue refresh: Microsoft's licensing list names M365_TEAMS_PREMIUM
        # "Microsoft Teams Premium" (the current part number); Microsoft_Teams_Premium is now the
        # "Introductory Pricing" SKU. The set lacked the current one, so a tenant on it was never
        # named here, and 090 kept Medium confidence on a swap that strips its Teams base.
        It 'SkuData.TeamsPremiumSkus carries all four real Teams Premium partnumbers, M365_TEAMS_PREMIUM included' {
            $tp = @($script:tdaSkuData.TeamsPremiumSkus)
            $tp | Should -HaveCount 4
            foreach ($sku in @('Microsoft_Teams_Premium', 'M365_TEAMS_PREMIUM', 'Teams_Premium_(for_Departments)', 'Teams_Premium_for_Faculty')) {
                $tp | Should -Contain $sku
            }
        }

        It 'Names a held M365_TEAMS_PREMIUM (the current Teams Premium part number) via the canonical set' {
            $note = Get-TeamsDependentAddonNote -SkuList @('STANDARDPACK', 'M365_TEAMS_PREMIUM') -SkuData $script:tdaSkuData
            $note | Should -Match 'Teams-capable base license'
            $note | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName 'M365_TEAMS_PREMIUM')))
        }

        It 'Suppresses the M365_TEAMS_PREMIUM note when a second Teams-bundling suite (SPE_E3) keeps the base' {
            # Non-vacuity: without the suite the same add-on IS named, so the empty string below is the suppression, not a miss.
            Get-TeamsDependentAddonNote -SkuList @('STANDARDPACK', 'M365_TEAMS_PREMIUM') -SkuData $script:tdaSkuData -ReplacedSku 'STANDARDPACK' | Should -Match 'Teams-capable base license'
            $note = Get-TeamsDependentAddonNote -SkuList @('STANDARDPACK', 'M365_TEAMS_PREMIUM', 'SPE_E3') -SkuData $script:tdaSkuData -ReplacedSku 'STANDARDPACK'
            $note | Should -Be ''
        }
    }

    Context 'Cubic (PR #83 round 2, Findings 5+6) -- family-prefix catch-all + resource-account exclusion' {
        It 'Finding 6: names MCOEV_FACULTY via the MCOEV* family-prefix match (not in any canonical set)' {
            $note = Get-TeamsDependentAddonNote -SkuList @('STANDARDPACK', 'MCOEV_FACULTY') -SkuData $script:tdaSkuData
            $note | Should -Match 'Teams-capable base license'
            $note | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName 'MCOEV_FACULTY')))
        }

        It 'Finding 6: names MCOMEETADV_GOV via the MCOMEETADV* family-prefix match (not in any canonical set)' {
            $note = Get-TeamsDependentAddonNote -SkuList @('STANDARDPACK', 'MCOMEETADV_GOV') -SkuData $script:tdaSkuData
            $note | Should -Match 'Teams-capable base license'
            $note | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName 'MCOMEETADV_GOV')))
        }

        It 'Finding 6: MCOEVSMB_1 still matches (regression -- now via the prefix catch-all as well as the static list)' {
            $note = Get-TeamsDependentAddonNote -SkuList @('STANDARDPACK', 'MCOEVSMB_1') -SkuData $script:tdaSkuData
            $note | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName 'MCOEVSMB_1')))
        }

        It 'Finding 5: PHONESYSTEM_VIRTUALUSER alone returns an empty string (zero-cost resource account license, not a user add-on)' {
            Get-TeamsDependentAddonNote -SkuList @('STANDARDPACK', 'PHONESYSTEM_VIRTUALUSER') -SkuData $script:tdaSkuData | Should -Be ''
        }

        It 'Finding 5: PHONESYSTEM_VIRTUALUSER is excluded even when a genuine dependent add-on is co-held (only the real add-on is named)' {
            $note = Get-TeamsDependentAddonNote -SkuList @('STANDARDPACK', 'MCOEV', 'PHONESYSTEM_VIRTUALUSER') -SkuData $script:tdaSkuData
            $note | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName 'MCOEV')))
            $note | Should -Not -Match ([regex]::Escape((Resolve-SkuFriendlyName 'PHONESYSTEM_VIRTUALUSER')))
        }
    }
}

Describe 'Test-SkuListHasTeamsBase (fix wave 2, task C8 -- extracted from Get-TeamsDependentAddonNote''s -ReplacedSku walk)' {
    BeforeAll {
        $script:tbSkuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
    }

    It 'True on a direct TEAMS1 entry' {
        Test-SkuListHasTeamsBase -SkuList @('TEAMS1') -SkuData $script:tbSkuData | Should -BeTrue
    }

    It 'True via SkuCoverageAliases (Microsoft_Teams_EEA_New resolves to TEAMS1)' {
        Test-SkuListHasTeamsBase -SkuList @('Microsoft_Teams_EEA_New') -SkuData $script:tbSkuData | Should -BeTrue
    }

    It 'True via SkuCoverageAliases (Microsoft_Teams_Enterprise_New resolves to TEAMS1)' {
        Test-SkuListHasTeamsBase -SkuList @('Microsoft_Teams_Enterprise_New') -SkuData $script:tbSkuData | Should -BeTrue
    }

    It 'True via SuiteIncludes bundle membership (a Teams-bundling suite, e.g. STANDARDPACK)' {
        Test-SkuListHasTeamsBase -SkuList @('STANDARDPACK') -SkuData $script:tbSkuData | Should -BeTrue
    }

    It 'False when nothing in the list provides Teams' {
        Test-SkuListHasTeamsBase -SkuList @('MCOEV', 'POWER_BI_PRO') -SkuData $script:tbSkuData | Should -BeFalse
    }

    It 'False on an empty list (no throw)' {
        Test-SkuListHasTeamsBase -SkuList @() -SkuData $script:tbSkuData | Should -BeFalse
    }

    It '-ExcludeSkus skips a match that would otherwise be found' {
        Test-SkuListHasTeamsBase -SkuList @('STANDARDPACK') -SkuData $script:tbSkuData -ExcludeSkus @('STANDARDPACK') | Should -BeFalse
    }

    It '-ExcludeSkus does not suppress a DIFFERENT held Teams-providing SKU' {
        Test-SkuListHasTeamsBase -SkuList @('STANDARDPACK', 'SPE_E3') -SkuData $script:tbSkuData -ExcludeSkus @('STANDARDPACK') | Should -BeTrue
    }

    It 'A missing -SkuData degrades to false rather than throwing' {
        Test-SkuListHasTeamsBase -SkuList @('STANDARDPACK') -SkuData $null | Should -BeFalse
    }
}

Describe 'Get-TeamsContinuityForSwap (fix wave 2, CRITICAL -- Get-CopilotCoHeldNote''s -TargetKeepsTeams derivation)' {
    BeforeAll {
        $script:tcSkuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
    }

    It 'True when the proposed target itself carries TEAMS1 (e.g. with-Teams Business Basic)' {
        Get-TeamsContinuityForSwap -SkuList @('M365_BUSINESS_STANDARD') -ReplacedSku 'M365_BUSINESS_STANDARD' -TargetSku 'O365_BUSINESS_ESSENTIALS' -SkuData $script:tcSkuData | Should -BeTrue
    }

    # Shape 1 (task report): a no-Teams swap when a co-held STANDALONE Teams SKU
    # survives untouched. This is exactly Get-TeamsDependentAddonNote's own
    # real-tenant reference case (STANDARDPACK + MCOEV + standalone
    # Microsoft_Teams_EEA_New) -- the pre-fix-wave-2 wording read this as a loss.
    It 'True when the target has no Teams but a co-held standalone Teams SKU survives (shape 1)' {
        $r = Get-TeamsContinuityForSwap -SkuList @('STANDARDPACK', 'Microsoft_Teams_EEA_New') -ReplacedSku 'STANDARDPACK' -TargetSku 'Office_365_E1_(no_Teams)' -SkuData $script:tcSkuData
        $r | Should -BeTrue
    }

    # Shape 2: a no-Teams swap when a SECOND, untouched Teams-bundling suite is held.
    It 'True when the target has no Teams but a second Teams-bundling suite survives (shape 2)' {
        $r = Get-TeamsContinuityForSwap -SkuList @('SPE_E3', 'STANDARDPACK') -ReplacedSku 'SPE_E3' -TargetSku 'Microsoft_365_E3_(no_Teams)' -SkuData $script:tcSkuData
        $r | Should -BeTrue
    }

    It 'False when neither the target nor any other held SKU provides Teams (-RequireSourceHadTeams omitted)' {
        $r = Get-TeamsContinuityForSwap -SkuList @('STANDARDPACK') -ReplacedSku 'STANDARDPACK' -TargetSku 'Office_365_E1_(no_Teams)' -SkuData $script:tcSkuData
        $r | Should -BeFalse
    }

    # Shape 3: -RequireSourceHadTeams withholds the loss claim when the SOURCE never
    # had Teams to begin with (a no-Teams source -> no-Teams target downgrade, 145's
    # own trigger shape) -- the switch cannot be blamed for a loss that predates it.
    It 'Null (no claim) when -RequireSourceHadTeams is set and the source SKU never carried TEAMS1 (shape 3)' {
        $r = Get-TeamsContinuityForSwap -SkuList @('MICROSOFT_365_BUSINESS_STANDARD_NO_TEAMS') -ReplacedSku 'MICROSOFT_365_BUSINESS_STANDARD_NO_TEAMS' -TargetSku 'Microsoft_365_Business_Basic_EEA_(no_Teams)' -SkuData $script:tcSkuData -RequireSourceHadTeams
        $r | Should -BeNullOrEmpty
        $r | Should -Not -Be $false -Because 'must be $null, not $false -- $false and $null are both "falsy" in Pester -BeNullOrEmpty so this asserts the exact type/value distinction explicitly'
    }

    It 'False (genuine loss) when -RequireSourceHadTeams is set and the source SKU DID carry TEAMS1' {
        $r = Get-TeamsContinuityForSwap -SkuList @('STANDARDPACK') -ReplacedSku 'STANDARDPACK' -TargetSku 'Office_365_E1_(no_Teams)' -SkuData $script:tcSkuData -RequireSourceHadTeams
        $r | Should -Be $false
    }

    It 'RequireSourceHadTeams is irrelevant once the surviving-Teams check already returns true' {
        $r = Get-TeamsContinuityForSwap -SkuList @('MICROSOFT_365_BUSINESS_STANDARD_NO_TEAMS', 'Microsoft_Teams_EEA_New') -ReplacedSku 'MICROSOFT_365_BUSINESS_STANDARD_NO_TEAMS' -TargetSku 'Microsoft_365_Business_Basic_EEA_(no_Teams)' -SkuData $script:tcSkuData -RequireSourceHadTeams
        $r | Should -BeTrue
    }

    It 'Missing -TargetSku does not throw and still runs the other-held-SKU check' {
        $r = Get-TeamsContinuityForSwap -SkuList @('STANDARDPACK', 'SPE_E3') -ReplacedSku 'STANDARDPACK' -SkuData $script:tcSkuData
        $r | Should -BeTrue
    }
}

Describe 'Get-AppsForBusinessScaNote (Batch 2 DRY extraction from 190-Arbitrage)' {
    It 'Returns the exact Learn-verified SCA caveat clause, byte-identical to the pre-extraction 190 text' {
        Get-AppsForBusinessScaNote | Should -Be 'Apps for Business lacks Shared Computer Activation and a few advanced Excel/virtualization features -- verify no RDS/VDI/shared-computer deployment depends on this before downgrading.'
    }
}

Describe 'Invoke-GraphWithRetry -- MinRetryDelaySeconds floor (cubic finding, PR #90)' {
    BeforeAll {
        # SignInLogCollection.psm1's outer per-request pacing can't see INSIDE a single
        # Invoke-GraphWithRetry call, so its own internal 429/5xx retries (governed only
        # by this function's exponential/Retry-After backoff) were a gap in that outer
        # floor. MinRetryDelaySeconds closes it: a caller opts in by passing it, every
        # other existing call site leaves it at the 0 default (no-op, byte-identical).
        function New-FakeGraphThrottleException {
            param([int]$StatusCode, [int]$RetryAfterSeconds = 0)
            $headers = [System.Collections.Generic.List[object]]::new()
            if ($RetryAfterSeconds -gt 0) {
                $headers.Add([PSCustomObject]@{ Key = 'Retry-After'; Value = @("$RetryAfterSeconds") })
            }
            $response = [PSCustomObject]@{ StatusCode = $StatusCode; Headers = $headers }
            $ex = [System.Exception]::new("Simulated $StatusCode")
            $ex | Add-Member -MemberType NoteProperty -Name Response -Value $response -Force
            return $ex
        }
    }

    BeforeEach {
        Mock Start-Sleep -ModuleName Helpers {}
        Mock Write-Log   -ModuleName Helpers {}
        Mock Write-Host  -ModuleName Helpers {}
    }

    It 'Floors a short exponential-backoff retry wait (no Retry-After header) up to MinRetryDelaySeconds' {
        $script:mgCall = 0
        Mock Invoke-MgGraphRequest -ModuleName Helpers {
            $script:mgCall++
            if ($script:mgCall -eq 1) { throw (New-FakeGraphThrottleException -StatusCode 503) }
            return @{ value = @() }
        }
        Invoke-GraphWithRetry -Method GET -Uri 'https://graph.microsoft.com/v1.0/x' -MinRetryDelaySeconds 2.2 | Out-Null
        # Default BaseDelaySeconds=2 computes a 2s first-retry wait with no Retry-After
        # header; the floor raises it to 2.2s instead of shortening it.
        Should -Invoke Start-Sleep -ModuleName Helpers -ParameterFilter { $Seconds -ge 2.2 } -Times 1 -Exactly
    }

    It 'Does not shorten a longer server-directed Retry-After wait' {
        $script:mgCall = 0
        Mock Invoke-MgGraphRequest -ModuleName Helpers {
            $script:mgCall++
            if ($script:mgCall -eq 1) { throw (New-FakeGraphThrottleException -StatusCode 429 -RetryAfterSeconds 10) }
            return @{ value = @() }
        }
        Invoke-GraphWithRetry -Method GET -Uri 'https://graph.microsoft.com/v1.0/x' -MinRetryDelaySeconds 2.2 | Out-Null
        Should -Invoke Start-Sleep -ModuleName Helpers -ParameterFilter { $Seconds -eq 10 } -Times 1 -Exactly
    }

    It 'Defaults to 0 (no floor) -- an existing caller that omits the parameter sees unchanged behavior' {
        $script:mgCall = 0
        Mock Invoke-MgGraphRequest -ModuleName Helpers {
            $script:mgCall++
            if ($script:mgCall -eq 1) { throw (New-FakeGraphThrottleException -StatusCode 503) }
            return @{ value = @() }
        }
        Invoke-GraphWithRetry -Method GET -Uri 'https://graph.microsoft.com/v1.0/x' | Out-Null
        Should -Invoke Start-Sleep -ModuleName Helpers -ParameterFilter { $Seconds -eq 2 } -Times 1 -Exactly
    }
}

Describe 'Invoke-GraphWithRetry -- LastAttemptStopwatch tracks the MOST RECENT attempt (cubic finding, PR #91)' {
    BeforeAll {
        # A caller pacing its own OUTER request cadence marks its clock once before
        # calling this function and expects to read back "when did the real HTTP work
        # actually last happen" -- if this function retries internally, that's the
        # LAST attempt, not the first. This mock lets a fake exception carry a
        # StatusCode/Headers shape without depending on another Describe block's
        # BeforeAll (kept self-contained rather than relying on execution order).
        function New-FakeGraphThrottleException2 {
            param([int]$StatusCode, [int]$RetryAfterSeconds = 0)
            $headers = [System.Collections.Generic.List[object]]::new()
            if ($RetryAfterSeconds -gt 0) {
                $headers.Add([PSCustomObject]@{ Key = 'Retry-After'; Value = @("$RetryAfterSeconds") })
            }
            $response = [PSCustomObject]@{ StatusCode = $StatusCode; Headers = $headers }
            $ex = [System.Exception]::new("Simulated $StatusCode")
            $ex | Add-Member -MemberType NoteProperty -Name Response -Value $response -Force
            return $ex
        }
    }

    BeforeEach {
        Mock Start-Sleep -ModuleName Helpers {}
        Mock Write-Log   -ModuleName Helpers {}
        Mock Write-Host  -ModuleName Helpers {}
    }

    It 'Ends on the LAST internal attempt''s marker, not the first, when a retry occurs' {
        $script:swCall = 0
        Mock New-RetryAttemptStopwatch -ModuleName Helpers {
            $script:swCall++
            [PSCustomObject]@{ AttemptNumber = $script:swCall }
        }
        $script:mgCall = 0
        Mock Invoke-MgGraphRequest -ModuleName Helpers {
            $script:mgCall++
            if ($script:mgCall -eq 1) { throw (New-FakeGraphThrottleException2 -StatusCode 503) }
            return @{ value = @() }
        }
        $ref = [ref]$null
        Invoke-GraphWithRetry -Method GET -Uri 'https://graph.microsoft.com/v1.0/x' -LastAttemptStopwatch $ref | Out-Null
        Should -Invoke New-RetryAttemptStopwatch -ModuleName Helpers -Times 2 -Exactly
        $ref.Value.AttemptNumber | Should -Be 2
    }

    It 'Marks the ref even on the single, first attempt when nothing fails' {
        Mock Invoke-MgGraphRequest -ModuleName Helpers { @{ value = @() } }
        $ref = [ref]$null
        Invoke-GraphWithRetry -Method GET -Uri 'https://graph.microsoft.com/v1.0/x' -LastAttemptStopwatch $ref | Out-Null
        $ref.Value | Should -Not -BeNullOrEmpty
    }

    It 'Marks the ref before the FINAL attempt too, even when that attempt ultimately throws (retries exhausted)' {
        Mock Invoke-MgGraphRequest -ModuleName Helpers { throw (New-FakeGraphThrottleException2 -StatusCode 503) }
        $ref = [ref]$null
        { Invoke-GraphWithRetry -Method GET -Uri 'https://graph.microsoft.com/v1.0/x' -MaxRetries 1 -LastAttemptStopwatch $ref } | Should -Throw
        $ref.Value | Should -Not -BeNullOrEmpty
    }

    It 'Leaves LastAttemptStopwatch as a no-op when the caller omits it (default $null, every other call site unaffected)' {
        Mock Invoke-MgGraphRequest -ModuleName Helpers { @{ value = @() } }
        { Invoke-GraphWithRetry -Method GET -Uri 'https://graph.microsoft.com/v1.0/x' } | Should -Not -Throw
    }
}

Describe 'PR-2 Task 18 -- Initialize-SkuData E3Suites completions (DR-020a)' {
    BeforeAll {
        $repoRoot = Split-Path $PSScriptRoot -Parent
        $script:t18Sku = Initialize-SkuData -ScriptRoot $repoRoot -WarningAction SilentlyContinue
    }

    It 'E3Suites contains the EEA Unattended and HUB M3 spellings' {
        foreach ($spelling in @('Microsoft_365_E3_EEA_(no_Teams)_Unattended_License',
                                'O365_w/o Teams Bundle_M3_(500_seats_min)_HUB')) {
            $script:t18Sku.E3Suites | Should -Contain $spelling
        }
    }

    It 'E3Suites does NOT contain Microsoft_365_E3_Extra_Features (adversarial-review HIGH: Learn shows it is an add-on with no Office/Exchange/Teams service plan, not an E3 base)' {
        # 082 unions E3Suites into its desktop-entitling exclusion set and 085 picks
        # $hasE3 from it order-dependently -- listing this unpriced add-on as an E3 base
        # created a compliance false-negative and a savings-suppression risk.
        $script:t18Sku.E3Suites | Should -Not -Contain 'Microsoft_365_E3_Extra_Features'
    }
}

Describe 'ConvertTo-XlsxSafeRows KEEP-IN-SYNC drift-guard (PR #101 final-review follow-up)' {
    <#
    Helpers.psm1's ConvertTo-XlsxSafeRows has a documented KEEP-IN-SYNC duplicate in
    M365-SummaryXLS.ps1 (that standalone post-processor cannot import Helpers.psm1, same
    reason ConvertTo-LoaDecimal is duplicated there too). Byte-diffed identical during
    PR #101's review, but nothing guarded the sync going forward -- a future edit to one
    copy alone would drift silently. This extracts both function bodies via brace-counting
    (same idiom as RemediationPlanHtml.Tests.ps1's Get-JsFunction, adapted for PowerShell
    syntax: single/double-quoted strings and both comment forms are tracked so a brace
    inside a string or comment is never miscounted; NOTE a limitation, harmless today:
    here-strings are treated as plain double-quote boundaries, so an unbalanced brace
    inside a here-string containing an internal quote could miscount -- neither tracked
    copy uses here-strings; revisit if this extractor is ever reused for one that does),
    strips comment-only lines and
    normalizes whitespace (the two copies deliberately carry different comment verbosity --
    Helpers.psm1 has the full docstring, M365-SummaryXLS.ps1 references it instead), and
    asserts the remaining logic lines are identical.
    #>
    BeforeAll {
        function script:Get-PsFunctionBody {
            param([string]$Text, [string]$Name)
            $start = $Text.IndexOf("function $Name")
            if ($start -lt 0) { return $null }
            $braceStart = $Text.IndexOf('{', $start)
            if ($braceStart -lt 0) { return $null }
            $depth = 0; $inSingle = $false; $inDouble = $false
            $inLineComment = $false; $inBlockComment = $false
            for ($j = $braceStart; $j -lt $Text.Length; $j++) {
                $c = $Text[$j]
                $n = if ($j + 1 -lt $Text.Length) { $Text[$j + 1] } else { '' }
                if ($inLineComment) { if ($c -eq "`n") { $inLineComment = $false }; continue }
                if ($inBlockComment) { if ($c -eq '#' -and $n -eq '>') { $inBlockComment = $false; $j++ }; continue }
                if ($inSingle) {
                    if ($c -eq "'" -and $n -eq "'") { $j++; continue }   # escaped '' in a single-quoted string
                    if ($c -eq "'") { $inSingle = $false }
                    continue
                }
                if ($inDouble) {
                    if ($c -eq '`') { $j++; continue }                  # backtick escape in a double-quoted string
                    if ($c -eq '"') { $inDouble = $false }
                    continue
                }
                if ($c -eq '<' -and $n -eq '#') { $inBlockComment = $true; $j++; continue }
                if ($c -eq '#') { $inLineComment = $true; continue }
                if ($c -eq "'") { $inSingle = $true; continue }
                if ($c -eq '"') { $inDouble = $true; continue }
                if ($c -eq '{') { $depth++ }
                elseif ($c -eq '}') {
                    $depth--
                    if ($depth -eq 0) { return $Text.Substring($braceStart, $j - $braceStart + 1) }
                }
            }
            return $null
        }
        function script:Get-NormalizedPsBody {
            param([string]$Body)
            $lines = $Body -split "`r?`n" |
                ForEach-Object { $_.Trim() } |
                Where-Object { $_ -and -not $_.StartsWith('#') }
            return ($lines -join "`n")
        }
        $script:helpersXlsxText = Get-Content -Raw "$PSScriptRoot\..\modules\Helpers.psm1"
        $script:summaryXlsxText = Get-Content -Raw "$PSScriptRoot\..\postprocess\M365-SummaryXLS.ps1"
    }

    It 'ConvertTo-XlsxSafeRows is extractable from both files' {
        $a = Get-PsFunctionBody -Text $script:helpersXlsxText -Name 'ConvertTo-XlsxSafeRows'
        $b = Get-PsFunctionBody -Text $script:summaryXlsxText -Name 'ConvertTo-XlsxSafeRows'
        $a | Should -Not -BeNullOrEmpty -Because 'ConvertTo-XlsxSafeRows must be extractable from Helpers.psm1'
        $b | Should -Not -BeNullOrEmpty -Because 'ConvertTo-XlsxSafeRows must be extractable from M365-SummaryXLS.ps1'
    }

    It 'ConvertTo-XlsxSafeRows logic (comments stripped, whitespace normalized) is identical between Helpers.psm1 and M365-SummaryXLS.ps1' {
        $a = Get-PsFunctionBody -Text $script:helpersXlsxText -Name 'ConvertTo-XlsxSafeRows'
        $b = Get-PsFunctionBody -Text $script:summaryXlsxText -Name 'ConvertTo-XlsxSafeRows'
        $normA = Get-NormalizedPsBody -Body $a
        $normB = Get-NormalizedPsBody -Body $b
        $normA | Should -Not -BeNullOrEmpty
        $normA | Should -BeExactly $normB -Because 'ConvertTo-XlsxSafeRows is a documented KEEP-IN-SYNC copy (PR #101) between Helpers.psm1 and M365-SummaryXLS.ps1 and has drifted'
    }
}

Describe 'Get-UnlicensedOneDriveRetentionFact' {
    It 'Returns the canonical retention fact (lifecycle deadlines + deletion fallback, no rates)' {
        # 2026-07-27 deliverable review (Bruno): the USD rates are DELIBERATELY dropped from
        # this fragment -- on a removal card the callout's job is "back up first, these are
        # the deadlines", and USD list prices inside an otherwise all-EUR report read as a
        # glitch. The rates live on in 155-UnlicensedData's own inline prose (the card that
        # is actually about orphaned-data economics), pinned by its own tests.
        $s = Get-UnlicensedOneDriveRetentionFact
        $s | Should -Match 'read-only after 60 days'
        $s | Should -Match 'archived at 93'
        $s | Should -Match 'eventually deleted'
        $s | Should -Match 'pay-as-you-go retention billing'
        $s | Should -Not -Match 'USD'      # rates deliberately omitted here (155 keeps them)
        $s | Should -Not -Match '^\s'      # composable: no leading space
        $s | Should -Not -Match '\.$'      # composable: no trailing period
    }

    It 'Fix wave 1: renders as ONE self-contained callout -- no internal sentence boundary' {
        # Run-review defect (fix wave 1): formatRecBody's splitter is the literal
        # /([.!?])\s+(?=[A-Z0-9])/g used by both M365-Heatmap.ps1 and
        # M365-RemediationPlan.ps1 -- a '.'/'!'/'?' followed by whitespace and a capital
        # letter or digit anywhere inside this fragment lets the dashboards tear it into
        # two bullets. isCallout() only classifies a sentence as a styled callout when
        # THAT sentence itself carries an IMPORTANT:/NOTE:/CAUTION:/SECURITY: token, and
        # callouts are always appended AFTER every plain bullet regardless of source
        # order -- so a mid-fragment split puts the second half (no token) above the
        # first half's callout, and the reader hits "Retaining the archive..."/"the
        # content is eventually deleted" before ever reading what "the archive"/"the
        # content" refers to. The fragment must stay one sentence so it renders as
        # exactly one callout, in order, at every one of its five call sites.
        $s = Get-UnlicensedOneDriveRetentionFact
        $s | Should -Not -Match '[.!?]\s+[A-Z0-9]' -Because 'a mid-fragment sentence boundary would let formatRecBody split this into a dangling-reference pair of bullets'
    }

    It 'Pins both Learn-verified deadlines plus the conditional-deletion consequence' {
        $s = Get-UnlicensedOneDriveRetentionFact
        $s | Should -Match 'read-only after 60 days'
        $s | Should -Match 'archived at 93'
        $s | Should -Match 'eventually deleted unless pay-as-you-go retention billing is enabled'
    }

    It 'Fragment word count stays a summary, not a run-on (<= 25 words)' {
        # Was <= 50 after the PR #115 reshape; the 2026-07-27 review compressed it again
        # (rates dropped, see above), so the guard tightens with it.
        $s = Get-UnlicensedOneDriveRetentionFact
        $wordCount = @($s -split '\s+' | Where-Object { $_ }).Count
        $wordCount | Should -BeLessOrEqual 25 -Because "word count was $wordCount"
    }
}

Describe 'Test-IdentityOnlyLicenseStack (Task C10, PR C item 29 -- extracted from 050-NoActivity''s identity-only guard)' {
    It 'true when every paid SKU is identity-class' {
        (Test-IdentityOnlyLicenseStack -SkuList @('AAD_PREMIUM','FLOW_FREE') -FreeSkuSet ([System.Collections.Generic.HashSet[string]]::new([string[]]@('FLOW_FREE'),[StringComparer]::OrdinalIgnoreCase))) | Should -BeTrue
    }
    It 'false when any paid non-identity SKU is held' {
        (Test-IdentityOnlyLicenseStack -SkuList @('AAD_PREMIUM','STANDARDPACK') -FreeSkuSet ([System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase))) | Should -BeFalse
    }
    It 'false for an empty/free-only stack (no paid identity license to speak about)' {
        (Test-IdentityOnlyLicenseStack -SkuList @('FLOW_FREE') -FreeSkuSet ([System.Collections.Generic.HashSet[string]]::new([string[]]@('FLOW_FREE'),[StringComparer]::OrdinalIgnoreCase))) | Should -BeFalse
    }
    It 'true for a single standalone identity SKU with no FreeSkuSet supplied (null-tolerant)' {
        (Test-IdentityOnlyLicenseStack -SkuList @('AAD_PREMIUM_P2') -FreeSkuSet $null) | Should -BeTrue
    }
    It 'false for a completely empty SkuList' {
        (Test-IdentityOnlyLicenseStack -SkuList @() -FreeSkuSet ([System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase))) | Should -BeFalse
    }
}

Describe 'Get-MdoDependencyFinding' {
    # These two helpers exist to stop the E3->E1 cards asking the reader to establish a fact
    # the audit already collected. The property under test is therefore not just wording: it
    # is that a POSITIVE claim is only ever made when the underlying signal was actually
    # collected, and that no claim is ever quantified with a number the data did not supply.
    # Pester 5: a Describe-scope variable is NOT visible inside It blocks -- it must go
    # through BeforeAll with $script: scope, or every It binds $null and the whole
    # Describe fails on parameter binding rather than on the property under test.
    BeforeAll { $script:verified = @{ ExoConnected = $true; ExoDataPopulated = $true } }

    It 'States the confirmed scope, naming the policies, when the user IS in non-built-in MDO scope' {
        $ctx = [PSCustomObject]@{ MdoCoverageNonBuiltIn = $true; MdoPolicyCoverage = 'SafeLinks-Custom; AntiPhish-Strict' }
        $t = Get-MdoDependencyFinding -Ctx $ctx -Tenant $script:verified
        $t | Should -Match 'dependency is confirmed, not assumed'
        $t | Should -Match 'in scope of 2 Defender for Office 365 policies'
        $t | Should -Match 'SafeLinks-Custom, AntiPhish-Strict'
        $t | Should -Not -Match 'Review whether'
    }

    It 'Excludes BuiltInProtection from the policy count (Microsoft''s free preset creates no licensing dependency)' {
        $ctx = [PSCustomObject]@{ MdoCoverageNonBuiltIn = $true; MdoPolicyCoverage = 'SafeLinks-Custom; BuiltInProtection' }
        $t = Get-MdoDependencyFinding -Ctx $ctx -Tenant $script:verified
        $t | Should -Match 'in scope of 1 Defender for Office 365 policy\b'
        $t | Should -Not -Match 'BuiltInProtection'
    }

    It 'Never prints a fabricated zero count when the flag is set but no policy is nameable' {
        # Asserting a confirmation while showing zero evidence for it is the exact failure
        # this change exists to remove, so the count is dropped rather than printed as 0.
        $ctx = [PSCustomObject]@{ MdoCoverageNonBuiltIn = $true; MdoPolicyCoverage = 'BuiltInProtection' }
        $t = Get-MdoDependencyFinding -Ctx $ctx -Tenant $script:verified
        $t | Should -Match 'is in Defender for Office 365 scope'
        $t | Should -Not -Match 'in scope of 0'
        $t | Should -Not -Match '\b0 Defender'
    }

    It 'States that no policy was found -- and that E1 keeps the built-in mailbox protection -- when not in scope' {
        $ctx = [PSCustomObject]@{ MdoCoverageNonBuiltIn = $false; MdoPolicyCoverage = 'BuiltInProtection' }
        $t = Get-MdoDependencyFinding -Ctx $ctx -Tenant $script:verified
        $t | Should -Match 'no Defender for Office 365 dependency was detected'
        # Without this half the reader is left assuming email protection disappears on E1.
        $t | Should -Match 'built-in mailbox protection'
        $t | Should -Not -Match 'Review whether'
    }

    It 'Keeps the ask and names the cause when EXO was not collected (a false flag is indistinguishable from not-covered)' {
        $ctx = [PSCustomObject]@{ MdoCoverageNonBuiltIn = $false; MdoPolicyCoverage = '' }
        $t = Get-MdoDependencyFinding -Ctx $ctx -Tenant @{ ExoConnected = $false }
        # Deliberately NOT rebaselined to the cause-neutral wording the scenario cards now use:
        # this helper's gate is still tenant-only (no -Ctx), so it fires only when EXO was
        # genuinely not connected or the sweep came back globally empty -- "was not collected"
        # is accurate for both. Whether Defender policy scope degrades per user on a hybrid
        # tenant (tenant-wide MDO rules seed from swept mailboxes, but a domain-scope fallback
        # can still cover a non-swept account) is unverified, so the per-user gate was NOT
        # extended here on a guess. Tracked as a follow-up.
        $t | Should -Match 'Exchange Online data was not collected this run'
        $t | Should -Match 'review whether'
        # Must NOT claim a negative finding it cannot support.
        $t | Should -Not -Match 'no Defender for Office 365 dependency was detected'
    }
}

Describe 'Get-IntuneDependencyFinding' {
    It 'Names the blocker, with agreement, when enrolled devices exist (Office 365 E1 has no Intune)' {
        $many = Get-IntuneDependencyFinding -Ctx ([PSCustomObject]@{ ManagedDeviceCount = 3 }) -Tenant @{ ManagedDevicesLoaded = $true }
        $many | Should -Match '3 Intune-enrolled devices were found'
        $many | Should -Match 'Office 365 E1 includes no Intune'
        $one = Get-IntuneDependencyFinding -Ctx ([PSCustomObject]@{ ManagedDeviceCount = 1 }) -Tenant @{ ManagedDevicesLoaded = $true }
        $one | Should -Match '1 Intune-enrolled device was found'
        $one | Should -Not -Match 'device were found'
    }

    It 'States the negative finding when no devices are enrolled' {
        $t = Get-IntuneDependencyFinding -Ctx ([PSCustomObject]@{ ManagedDeviceCount = 0 }) -Tenant @{ ManagedDevicesLoaded = $true }
        $t | Should -Match 'No Intune-enrolled devices were found'
        $t | Should -Not -Match 'review whether'
    }

    It 'Keeps the ask when the device inventory failed to collect (0 for everyone is indistinguishable from none)' {
        $t = Get-IntuneDependencyFinding -Ctx ([PSCustomObject]@{ ManagedDeviceCount = 0 }) -Tenant @{ ManagedDevicesLoaded = $false }
        $t | Should -Match 'could not be collected this run'
        $t | Should -Match 'review whether'
        $t | Should -Not -Match 'No Intune-enrolled devices were found'
    }

    It 'Treats an absent ManagedDevicesLoaded key as loaded (back-compat with pre-flag fixtures)' {
        $t = Get-IntuneDependencyFinding -Ctx ([PSCustomObject]@{ ManagedDeviceCount = 2 }) -Tenant @{}
        $t | Should -Match '2 Intune-enrolled devices were found'
    }

    It 'Handles a null device count without throwing' {
        { Get-IntuneDependencyFinding -Ctx ([PSCustomObject]@{ ManagedDeviceCount = $null }) -Tenant @{ ManagedDevicesLoaded = $true } } | Should -Not -Throw
        (Get-IntuneDependencyFinding -Ctx ([PSCustomObject]@{ ManagedDeviceCount = $null }) -Tenant @{ ManagedDevicesLoaded = $true }) | Should -Match 'No Intune-enrolled devices were found'
    }

    # Lane A (2026-11-02): "0 enrolled devices" is a statement about device management (MDM) only. The audit reads Intune ENROLLED
    # devices (Graph managedDevices); Intune app protection without enrollment (MAM-WE) is never collected (the app has no
    # DeviceManagementApps.Read.All), so a zero count proves that no MDM dependency exists and says nothing about app protection.
    # The sentence says both, and stays ONE sentence ON PURPOSE: scenario 255 appends it to a card that already renders 7, 8 or 9
    # bullets, so a second sentence would add a bullet to a card with none to spare. The wording is pinned whole, and the sentence
    # count and the 40-word bar are asserted beside it so that growing it fails here, not on the dashboard.
    It 'States what the zero-device finding measured (no MDM dependency) and what it did not assess (app protection without enrollment, MAM), as ONE sentence of exactly this text' {
        $zero = ' No Intune-enrolled devices were found for this account, so no device-management (MDM) dependency was detected, but Intune app protection without enrollment (MAM) was not assessed.'
        $t = Get-IntuneDependencyFinding -Ctx ([PSCustomObject]@{ ManagedDeviceCount = 0 }) -Tenant @{ ManagedDevicesLoaded = $true }
        $t | Should -BeExactly $zero
        $t | Should -Match 'Intune app protection without enrollment \(MAM\) was not assessed' -Because 'the zero count says nothing about app protection, and the sentence must say so'
        $t | Should -Not -Match 'so no device-management dependency was detected' -Because 'the old sentence read as a clean bill for everything Intune does'
        @($t.Trim() -csplit '(?<=[.!?])\s+(?=[A-Z0-9])').Count | Should -Be 1 -Because 'a second sentence is a seventh, eighth or tenth bullet on the E3 to E1 card'
        @($t -split '\s+' | Where-Object { $_ }).Count | Should -BeLessOrEqual 40 -Because 'the 40-word bar of the dashboards'
        # A null count is zero devices (TryParse leaves 0), so it reads the same sentence, the app-protection clause included.
        (Get-IntuneDependencyFinding -Ctx ([PSCustomObject]@{ ManagedDeviceCount = $null }) -Tenant @{ ManagedDevicesLoaded = $true }) | Should -BeExactly $zero
        # ... and an absent flag reads as loaded (the back-compat rule), so a zero count there says it too.
        (Get-IntuneDependencyFinding -Ctx ([PSCustomObject]@{ ManagedDeviceCount = 0 }) -Tenant @{}) | Should -BeExactly $zero
    }

    It 'Leaves the positive-device and failed-inventory sentences exactly as they were, and neither of them speaks of app protection' {
        $three = Get-IntuneDependencyFinding -Ctx ([PSCustomObject]@{ ManagedDeviceCount = 3 }) -Tenant @{ ManagedDevicesLoaded = $true }
        $three | Should -BeExactly ' Office 365 E1 includes no Intune: 3 Intune-enrolled devices were found for this account, so device management would need to be replaced (for example a standalone Intune Plan 1) before this downgrade.'
        $one = Get-IntuneDependencyFinding -Ctx ([PSCustomObject]@{ ManagedDeviceCount = 1 }) -Tenant @{ ManagedDevicesLoaded = $true }
        $one | Should -BeExactly ' Office 365 E1 includes no Intune: 1 Intune-enrolled device was found for this account, so device management would need to be replaced (for example a standalone Intune Plan 1) before this downgrade.'
        $failed = Get-IntuneDependencyFinding -Ctx ([PSCustomObject]@{ ManagedDeviceCount = 0 }) -Tenant @{ ManagedDevicesLoaded = $false }
        $failed | Should -BeExactly ' The Intune device inventory could not be collected this run, so device-management dependency could not be checked -- review whether this account manages devices through Intune before downgrading.'
        foreach ($sentence in @($three, $one, $failed)) {
            $sentence | Should -Not -MatchExactly 'MAM' -Because 'only the zero-device sentence needs the app-protection clause: an enrolled device is a dependency whatever app protection does, and a failed inventory asks the reader to check'
            $sentence | Should -Not -Match 'app protection'
        }
    }
}

Describe 'Get-AipDependencyFinding' {
    # The only one of the three dependency helpers whose honest answer still contains a
    # hedge: per-user label USAGE is unmeasurable at acceptable cost (unified audit log only,
    # needing AuditLogsQuery.Read.All and re-consent by every existing customer). The win is
    # consuming label EXISTENCE, which ComplianceCollection already collects every run and
    # which nothing consumed here -- on a zero-label tenant that removes the hedge outright.
    BeforeAll {
        $script:mkComp = {
            param($count, $loaded = $true, $names = @())
            @{ ComplianceData = @{ Loaded = $true; SensitivityLabelsLoaded = $loaded; SensitivityLabelCount = $count
                                   SensitivityLabels = @($names | ForEach-Object { [PSCustomObject]@{ DisplayName = $_ } }) } }
        }
    }

    It 'Drops the hedge entirely when the tenant has no labels (nobody can apply a label that does not exist)' {
        $t = Get-AipDependencyFinding -Tenant (& $script:mkComp 0) -SuiteName 'Microsoft 365 E3'
        $t | Should -Match 'No sensitivity labels are configured in the tenant'
        $t | Should -Match 'not a blocker for this downgrade'
        # The whole point: no residual ask on a zero-label tenant.
        $t | Should -Not -Match 'confirm that dependency'
        $t | Should -Not -Match 'review it separately'
    }

    It 'Names the labels and hedges ONLY on the unmeasurable part when labels exist' {
        $t = Get-AipDependencyFinding -Tenant (& $script:mkComp 4 $true @('Public','Internal','Confidential','Highly Confidential')) -SuiteName 'Microsoft 365 E3'
        $t | Should -Match '4 active sensitivity labels'
        $t | Should -Match 'Public, Internal, Confidential, Highly Confidential'
        # Availability is known; usage is not. Only the latter may be hedged.
        $t | Should -Match 'Whether this account applies labels is not visible'
        $t | Should -Not -Match 'No sensitivity labels are configured'
    }

    It 'Agrees in number for a single label' {
        $t = Get-AipDependencyFinding -Tenant (& $script:mkComp 1 $true @('Confidential')) -SuiteName 'Microsoft 365 E3'
        $t | Should -Match '1 active sensitivity label \('
        $t | Should -Not -Match '1 active sensitivity labels'
    }

    It 'Treats a failed label fetch as unmeasured, never as zero labels' {
        # A false SensitivityLabelsLoaded means the Get-Label call failed -- reporting that as
        # "no labels are configured" would turn a collection failure into a confident negative.
        $t = Get-AipDependencyFinding -Tenant (& $script:mkComp 0 $false) -SuiteName 'Microsoft 365 E3'
        $t | Should -Match 'could not be measured this run'
        $t | Should -Not -Match 'No sensitivity labels are configured'
    }

    It 'Treats absent ComplianceData (e.g. -SkipCompliance) as unmeasured' {
        $t = Get-AipDependencyFinding -Tenant @{} -SuiteName 'Microsoft 365 E3'
        $t | Should -Match 'could not be measured this run'
        $t | Should -Not -Match 'No sensitivity labels are configured'
    }
}

Describe 'Get-ExoRetentionLicenseNote' {
    <#
    FU-CR1. Exchange Online Plan 1 is absent from Microsoft's license list for ORG-WIDE
    Purview retention policies (Plan 2 and the Exchange Online Archiving add-on are on it),
    so a retention-covered mailbox downgraded from Plan 2 to Plan 1 keeps its data but leaves
    the seat unlicensed for a service it still benefits from. That is a LICENSING disclosure,
    not a data-loss risk, which is why the caller's savings figure never moves in any state.

    THE LOAD-BEARING TEST IN THIS BLOCK IS THE TEAMS-ONLY CONTROL. The same Learn page
    licenses a Teams-location retention policy on Plan-1-class seats, so a Teams-only (or
    SharePoint-only) policy MUST read Clear. The gate is therefore ENABLED + Exchange
    workload, never mere policy existence.
    #>
    BeforeAll {
        # Rows are [PSCustomObject] because that is the production shape --
        # ComplianceCollection.psm1 builds them with `Select-Object Name, Mode, Enabled,
        # Workload`. A hashtable fixture would exercise a different read path in the helper.
        $script:mkRetPolicy = {
            param([string]$Name, [bool]$Enabled, $Workload, [string]$Mode = 'Enforce')
            [PSCustomObject]@{ Name = $Name; Mode = $Mode; Enabled = $Enabled; Workload = $Workload }
        }
        # FULL-shaped ComplianceData: the helper reads only three keys, but a short fixture is
        # how a Positive test goes vacuous (a missing Loaded routes silently to Unmeasured),
        # so the shape mirrors ComplianceCollection's real contract.
        $script:mkRetTenant = {
            param($Policies, $RetentionLoaded = $true, $Loaded = $true, [switch]$OmitLoadedFlag)
            $comp = @{
                Loaded                  = $Loaded
                DlpPoliciesLoaded       = $true
                SensitivityLabelsLoaded = $true
                RetentionPolicies       = @($Policies)
                RetentionPolicyCount    = @($Policies).Count
                HasAnyPurviewConfig     = (@($Policies).Count -gt 0)
            }
            if (-not $OmitLoadedFlag) { $comp['RetentionPoliciesLoaded'] = $RetentionLoaded }
            return @{ ComplianceData = $comp }
        }
    }

    It 'Positive: an enabled Exchange-workload retention policy names the gap, the add-on route and the count' {
        $t = & $script:mkRetTenant @(& $script:mkRetPolicy 'Org-wide Exchange' $true 'Exchange')
        $r = Get-ExoRetentionLicenseNote -Tenant $t
        $r.State  | Should -Be 'Positive'
        $r.Demote | Should -BeTrue
        # Count phrase agrees in number (Get-LoaCountPhrase, the "1 policy(s)" class).
        $r.Note | Should -Match '1 enabled Purview retention policy covering Exchange'
        $r.Note | Should -Not -Match '1 enabled Purview retention policies'
        # Sentence 1 -- the finding, as a NOTE callout, naming BOTH licensed routes.
        $r.Note | Should -Match 'NOTE: this tenant has'
        $r.Note | Should -Match "Plan 1 is not on Microsoft's license list for organization-wide retention policies"
        $r.Note | Should -Match 'Exchange Online Plan 2 and the Exchange Online Archiving add-on are'
        # Sentence 2 -- the action. It MUST be its own capitalised sentence: the callout
        # renderer ejects exactly one sentence, and both dashboards split on
        # (?<=[.!?])\s+(?=[A-Z0-9]) with no /i, so a lowercase follow-on would silently glue
        # onto the previous bullet (the PR #107 class).
        $r.Note | Should -Match 'are\. Verify this mailbox does not rely on Purview retention coverage'
        $r.Note | Should -Match 'plan the Archiving add-on alongside Plan 1\.$'
    }

    It 'Positive: a Workload ARRAY is normalized, not stringified into a miss' {
        # Get-RetentionCompliancePolicy can hand back Workload as a bare string, a
        # comma-joined string, or an array; only the array shape exercises the @()-join.
        $t = & $script:mkRetTenant @(& $script:mkRetPolicy 'Multi' $true @('Exchange', 'SharePoint'))
        $r = Get-ExoRetentionLicenseNote -Tenant $t
        $r.State  | Should -Be 'Positive'
        $r.Demote | Should -BeTrue
    }

    It 'THE LOCATION-SCOPED GATE: a Teams-only retention policy reads Clear and says nothing' {
        # MUTANT M1: delete the Workload filter (count every enabled policy) and this It must
        # fail. Microsoft licenses a Teams-location retention policy on M365/O365 E3/E1/F3/F1,
        # Business Basic/Standard/Premium -- i.e. on Plan-1-class seats -- so raising the
        # caveat here would be a false accusation on every Teams-only tenant. This is the
        # single most important assertion in the block.
        $t = & $script:mkRetTenant @(& $script:mkRetPolicy 'Teams chats' $true 'Teams')
        $r = Get-ExoRetentionLicenseNote -Tenant $t
        $r.State  | Should -Be 'Clear'
        $r.Note   | Should -BeExactly ''
        $r.Demote | Should -BeFalse
    }

    It 'Clear: a DISABLED Exchange-workload policy imposes no licensing requirement' {
        $t = & $script:mkRetTenant @(& $script:mkRetPolicy 'Retired policy' $false 'Exchange')
        $r = Get-ExoRetentionLicenseNote -Tenant $t
        $r.State  | Should -Be 'Clear'
        $r.Note   | Should -BeExactly ''
        $r.Demote | Should -BeFalse
    }

    It 'Unmeasured: a FAILED retention fetch never reads as a confirmed clear' {
        # MUTANT M2: make the failed-fetch path return Clear and this It must fail. This is
        # the live state on the reference tenant (Get-RetentionCompliancePolicy is not exposed
        # to the app's S&C session), so silence here would drop the whole disclosure on
        # exactly the runs that matter. Keep the ask, name the cause -- and do NOT demote:
        # hedge-in-text/keep-the-money is the convention for a TENANT-LEVEL unmeasured fact.
        $t = & $script:mkRetTenant @(& $script:mkRetPolicy 'Org-wide Exchange' $true 'Exchange') $false
        $r = Get-ExoRetentionLicenseNote -Tenant $t
        $r.State  | Should -Be 'Unmeasured'
        $r.Demote | Should -BeFalse
        $r.Note | Should -Match 'could not be checked this run'
        $r.Note | Should -Match "Plan 1 is not on Microsoft's license list for organization-wide retention policies"
        # It must not claim a measurement it did not make.
        $r.Note | Should -Not -Match 'this tenant has'
    }

    It 'Unmeasured: a null Tenant, an absent ComplianceData and Loaded=false all land here' {
        # -SkipCompliance, a missing connection state and a failed Connect-IPPSSession all
        # return ComplianceCollection's $emptyResult, which carries Loaded=$false.
        foreach ($t in @($null, @{}, @{ ComplianceData = $null }, (& $script:mkRetTenant @(& $script:mkRetPolicy 'X' $true 'Exchange') $true $false))) {
            $r = Get-ExoRetentionLicenseNote -Tenant $t
            $r.State  | Should -Be 'Unmeasured'
            $r.Demote | Should -BeFalse
            $r.Note   | Should -Match 'could not be checked this run'
        }
    }

    It 'A STRING Enabled of "False" is a disabled policy, not a truthy one' {
        # REVIEW ROUND 1 (HIGH). The guard used to read `-not $v`, which is TRUTHINESS: any
        # non-empty string is true, so a policy whose Enabled deserialized as the STRING
        # 'False' -- the shape EXO's REST-backed cmdlets can return -- was COUNTED, printing
        # the measured-Positive sentence and demoting Confidence for a policy that is off.
        # BF-170's class; modules/ExoCollection.psm1:104 carries the same guard.
        #
        # The policy object is built HERE rather than through $script:mkRetPolicy on purpose:
        # that builder types $Enabled as [bool], so it structurally cannot express this shape,
        # and loosening it would weaken every other test in the block.
        #
        # MUTANT M4: revert the guard to `-not (& $readField $p 'Enabled')` -> this It fails.
        $t = @{ ComplianceData = @{ Loaded = $true; RetentionPoliciesLoaded = $true
                                    RetentionPolicies = @([PSCustomObject]@{ Name = 'Off policy'; Mode = 'Enforce'
                                                                             Enabled = 'False'; Workload = 'Exchange' }) } }
        $t.ComplianceData.RetentionPolicies[0].Enabled | Should -BeOfType [string] -Because 'this test is vacuous if the fixture hands over a real [bool]'
        $r = Get-ExoRetentionLicenseNote -Tenant $t
        $r.State  | Should -Be 'Clear'
        $r.Note   | Should -BeExactly ''
        $r.Demote | Should -BeFalse
    }

    It 'A STRING Enabled of "True" still counts -- the guard is by value, not a blanket reject' {
        # The other direction of the same pin. `'True' -eq $true` is true (the boolean
        # coerces to its string form for the comparison), so hardening against 'False' must
        # not have silenced a genuinely enabled policy that arrived as a string.
        $t = @{ ComplianceData = @{ Loaded = $true; RetentionPoliciesLoaded = $true
                                    RetentionPolicies = @([PSCustomObject]@{ Name = 'On policy'; Mode = 'Enforce'
                                                                             Enabled = 'True'; Workload = 'Exchange' }) } }
        $t.ComplianceData.RetentionPolicies[0].Enabled | Should -BeOfType [string]
        $r = Get-ExoRetentionLicenseNote -Tenant $t
        $r.State  | Should -Be 'Positive'
        $r.Demote | Should -BeTrue
        $r.Note   | Should -Match '1 enabled Purview retention policy covering Exchange'
    }

    It 'Back-compat: a ComplianceData lacking the RetentionPoliciesLoaded key reads as loaded' {
        # The documented PR #47 fixture idiom, shared with 260/285 and
        # Get-AipDependencyFinding: an absent per-collection flag reads as loaded, so
        # pre-flag fixtures keep their measured behaviour instead of silently hedging.
        $t = & $script:mkRetTenant @(& $script:mkRetPolicy 'Org-wide Exchange' $true 'Exchange') -OmitLoadedFlag
        $t.ComplianceData.ContainsKey('RetentionPoliciesLoaded') | Should -BeFalse -Because 'this test is vacuous if the fixture still carries the flag'
        $r = Get-ExoRetentionLicenseNote -Tenant $t
        $r.State  | Should -Be 'Positive'
        $r.Demote | Should -BeTrue
    }
}

Describe 'Task 1 budget -- shared helper notes are one sentence within the word budget' {
    <#
    Assessment-text plan (docs/superpowers/plans/2026-08-23-assessment-text-summarization.md),
    Task 1: each shared helper fragment that renders as its own bullet or callout must be ONE
    self-contained sentence of at most 40 RENDERED words.

    Why "rendered" and not raw: the dashboards run cleanBody BEFORE splitting, which turns
    every " -- " separator and every ";" into an attached comma -- so the rendered text is one
    token lighter per separator than the source string. The mirror below is copied from the
    measurement harness tools/Measure-AssessmentText.ps1 (its cleanBody / splitter section),
    which is the DEFINITION SOURCE for both the transform and the case-SENSITIVE splitter.
    Case sensitivity is load-bearing: the JS regex has no /i, so a lowercase-initial follow-on
    GLUES onto the previous bullet in the renderer (the PR #107 class) and must glue here too;
    PowerShell's default -split would split there and under-count the merged sentence.

    Callouts are NOT exempt here (unlike the harness, which exempts them at the measuring
    stage): a NOTE:/CAUTION: suffix IS the bullet the reader sees, so its length is the budget.
    #>
    BeforeAll {
        # Needed only for the SuiteName fixture below, which is read from the real catalogue
        # rather than invented, so the worst case tested is a shape production can produce.
        Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue | Out-Null

        # cleanBody mirror -- see tools/Measure-AssessmentText.ps1. The em-dash arm is kept
        # for harness parity even though the ASCII-only source rule should make it dead: an
        # em-dash sneaking into a future helper string would otherwise tokenize as a joiner
        # and silently UNDERCOUNT instead of failing (code-review LOW, S1).
        $script:tlRendered = {
            param([string]$Text)
            $t = "$Text".Trim()
            $t = $t -replace "\s*$([char]0x2014)\s*", ', '
            $t = $t -replace '\s*--\s*', ', '
            $t = $t -replace ';\s*', ', '
            $t = $t -replace ',\s*,', ','
            $t = $t -replace '^,\s*', ''
            return $t
        }
        $script:tlWordCount = {
            param([string]$Text)
            return @((& $script:tlRendered $Text) -split '\s+' | Where-Object { $_ }).Count
        }
        # The dashboards' boundary in non-interleaving lookbehind form, applied with -csplit.
        $script:tlSentences = {
            param([string]$Text)
            return @((& $script:tlRendered $Text) -csplit '(?<=[.!?])\s+(?=[A-Z0-9])')
        }
        # One assertion pair per state: exact sentence count (so future growth trips this
        # test) and the 40-word budget on EVERY sentence, not just the longest.
        $script:tlAssert = {
            param([string]$Label, [string]$Text, [int]$ExpectedSentences)
            $sentences = & $script:tlSentences $Text
            $sentences.Count | Should -Be $ExpectedSentences -Because "$Label must render as exactly $ExpectedSentences sentence(s)"
            foreach ($s in $sentences) {
                $n = & $script:tlWordCount $s
                $n | Should -BeLessOrEqual 40 -Because "$Label sentence '$s' renders as $n words (budget 40)"
            }
        }

        $script:tlVerified = @{ ExoConnected = $true; ExoDataPopulated = $true }
        $script:tlComp = {
            param($count, $loaded = $true, $names = @())
            @{ ComplianceData = @{ Loaded = $true; SensitivityLabelsLoaded = $loaded; SensitivityLabelCount = $count
                                   SensitivityLabels = @($names | ForEach-Object { [PSCustomObject]@{ DisplayName = $_ } }) } }
        }
        # WORST-CASE suite name, taken from the catalogue rather than invented: 255 passes
        # Resolve-SkuFriendlyName of the HELD spelling, and this HUB spelling is a member of
        # Helpers' own $e3Suites trigger list, so it is the longest name this helper can be
        # handed. With a 3-token name the old string fit the budget; the fixture is what makes
        # the test discriminating.
        $script:tlLongSuiteName = Resolve-SkuFriendlyName 'O365_w/o Teams Bundle_M3_(500_seats_min)_HUB'
    }

    It 'The rendered-word mirror follows cleanBody, is case-sensitive at the boundary, and can fail' {
        # Non-vacuity guard: a budget test that cannot fail is worthless.
        (& $script:tlWordCount 'alpha -- beta')  | Should -Be 2   # separator renders as an attached comma
        (& $script:tlWordCount 'alpha; beta')    | Should -Be 2
        (& $script:tlSentences 'One. two three.').Count | Should -Be 1   # lowercase follow-on GLUES
        (& $script:tlSentences 'One. Two three.').Count | Should -Be 2
        $over = (1..41 | ForEach-Object { 'word' }) -join ' '
        (& $script:tlWordCount $over) | Should -Be 41
        { & $script:tlAssert 'synthetic over-budget' $over 1 } | Should -Throw
        # And the fixture that makes the AIP case discriminating is really the long one.
        @($script:tlLongSuiteName -split '\s+').Count | Should -BeGreaterOrEqual 8 -Because 'the worst-case E3 friendly name is what pushes the AIP note over budget'
    }

    It 'Get-MdoDependencyFinding -- all four states are one sentence within budget' {
        & $script:tlAssert 'MDO unverified' (Get-MdoDependencyFinding -Ctx ([PSCustomObject]@{ MdoCoverageNonBuiltIn = $false; MdoPolicyCoverage = '' }) -Tenant @{ ExoConnected = $false }) 1
        & $script:tlAssert 'MDO in scope (named policies)' (Get-MdoDependencyFinding -Ctx ([PSCustomObject]@{ MdoCoverageNonBuiltIn = $true; MdoPolicyCoverage = 'SafeLinks-Custom; AntiPhish-Strict' }) -Tenant $script:tlVerified) 1
        & $script:tlAssert 'MDO in scope (unnameable)' (Get-MdoDependencyFinding -Ctx ([PSCustomObject]@{ MdoCoverageNonBuiltIn = $true; MdoPolicyCoverage = 'BuiltInProtection' }) -Tenant $script:tlVerified) 1
        # The rewrite: this state used to close with a second sentence about E1's built-in
        # protection, which the callout/bullet renderers show as a separate run.
        & $script:tlAssert 'MDO not in scope' (Get-MdoDependencyFinding -Ctx ([PSCustomObject]@{ MdoCoverageNonBuiltIn = $false; MdoPolicyCoverage = 'BuiltInProtection' }) -Tenant $script:tlVerified) 1
    }

    It 'Get-AipDependencyFinding -- unmeasured and zero-label states are one sentence; the N-label state stays two' {
        & $script:tlAssert 'AIP unmeasured' (Get-AipDependencyFinding -Tenant (& $script:tlComp 0 $false) -SuiteName 'Microsoft 365 E3') 1
        & $script:tlAssert 'AIP zero labels (short suite name)' (Get-AipDependencyFinding -Tenant (& $script:tlComp 0) -SuiteName 'Microsoft 365 E3') 1
        # The discriminating case: a 9-token catalogue friendly name pushed the old wording to
        # 42 rendered words.
        & $script:tlAssert 'AIP zero labels (worst-case suite name)' (Get-AipDependencyFinding -Tenant (& $script:tlComp 0) -SuiteName $script:tlLongSuiteName) 1
        # TWO sentences BY DESIGN and left alone: the label names are load-bearing evidence
        # (pinned above) and fusing the availability fact with the usage hedge would breach 40.
        & $script:tlAssert 'AIP N labels' (Get-AipDependencyFinding -Tenant (& $script:tlComp 4 $true @('Public','Internal','Confidential','Highly Confidential')) -SuiteName $script:tlLongSuiteName) 2
    }

    It 'Get-IntuneDependencyFinding -- all four states are one sentence within budget' {
        & $script:tlAssert 'Intune inventory unmeasured' (Get-IntuneDependencyFinding -Ctx ([PSCustomObject]@{ ManagedDeviceCount = 0 }) -Tenant @{ ManagedDevicesLoaded = $false }) 1
        & $script:tlAssert 'Intune devices (plural)' (Get-IntuneDependencyFinding -Ctx ([PSCustomObject]@{ ManagedDeviceCount = 3 }) -Tenant @{ ManagedDevicesLoaded = $true }) 1
        & $script:tlAssert 'Intune device (singular)' (Get-IntuneDependencyFinding -Ctx ([PSCustomObject]@{ ManagedDeviceCount = 1 }) -Tenant @{ ManagedDevicesLoaded = $true }) 1
        & $script:tlAssert 'Intune no devices' (Get-IntuneDependencyFinding -Ctx ([PSCustomObject]@{ ManagedDeviceCount = 0 }) -Tenant @{ ManagedDevicesLoaded = $true }) 1
    }

    It 'Get-ExoRetentionLicenseNote -- the unmeasured note is one sentence; the positive note stays two' {
        # The unmeasured hedge is a single self-contained callout.
        & $script:tlAssert 'retention unmeasured' (Get-ExoRetentionLicenseNote -Tenant @{}).Note 1
        # TWO sentences BY DESIGN, the Get-AipDependencyFinding N-label precedent: the callout
        # renderer ejects exactly ONE sentence, so the action half has to be a sentence of its
        # own or it would be stranded inside the callout. It opens with a CAPITAL ("Verify")
        # for the same reason the mirror above is case-sensitive -- a lowercase follow-on
        # GLUES onto the previous bullet instead of splitting (the PR #107 class), which this
        # assertion would then catch as a single over-budget sentence.
        $mkRet = {
            param([int]$Count)
            @{ ComplianceData = @{ Loaded = $true; RetentionPoliciesLoaded = $true
                                   RetentionPolicies = @(1..$Count | ForEach-Object {
                                       [PSCustomObject]@{ Name = "Policy $_"; Mode = 'Enforce'; Enabled = $true; Workload = 'Exchange' } }) } }
        }
        & $script:tlAssert 'retention positive (singular)' (Get-ExoRetentionLicenseNote -Tenant (& $mkRet 1)).Note 2
        & $script:tlAssert 'retention positive (plural)'   (Get-ExoRetentionLicenseNote -Tenant (& $mkRet 3)).Note 2
        # The Clear state is silence, so there is nothing to budget.
        (Get-ExoRetentionLicenseNote -Tenant @{ ComplianceData = @{ Loaded = $true; RetentionPoliciesLoaded = $true; RetentionPolicies = @() } }).Note | Should -BeExactly ''
    }

    It 'Get-HoldDisclosure -- both NOTE suffixes are one self-contained callout within budget' {
        # The cross-premises archive suffix: two sentences today, so the callout renderer
        # (which ejects exactly ONE sentence) stranded the second as a plain bullet.
        $xprem = (Get-HoldDisclosure -Ctx @{ IsLitigationHold = $false; MailboxType = ''; EffectiveSkuSet = @('EXCHANGE_S_STANDARD')
                                             MailboxLocation = 'OnPremises'; HasCrossPremisesArchive = $true } -Tenant $script:tlVerified).Suffix
        & $script:tlAssert 'cross-premises archive NOTE' $xprem 1
        $unver = (Get-HoldDisclosure -Ctx @{ IsLitigationHold = $false; MailboxSizeMB = 500 } -Tenant @{ ExoConnected = $false }).Suffix
        & $script:tlAssert 'EXO-unverified NOTE' $unver 1
    }

    It 'Get-HoldDisclosure -- the confirmed-hold CAUTION is one sentence within budget, and the silent states stay silent' {
        # Its own It so the word-budget failure cannot be masked by the NOTE assertions above.
        $caution = (Get-HoldDisclosure -Ctx @{ IsLitigationHold = $true } -Tenant $script:tlVerified).Suffix
        & $script:tlAssert 'confirmed-hold CAUTION' $caution 1
        (Get-HoldDisclosure -Ctx @{ IsLitigationHold = $false; MailboxType = 'UserMailbox' } -Tenant $script:tlVerified).Suffix | Should -Be ''
        (Get-HoldDisclosure -Ctx @{ IsLitigationHold = $false; MailboxType = ''; EffectiveSkuSet = @(); MailboxLocation = 'None' } -Tenant $script:tlVerified).Suffix | Should -Be ''
    }

    It 'Get-HoldDisclosure suffixes keep the boundary with the caller''s preceding sentence (S1 verify round)' {
        # THE HIGH the S1 verify round caught: cleanBody rewrites " -- " to ", ", so a suffix
        # led by " -- NOTE:" DESTROYS the sentence boundary with the caller's last sentence --
        # the finding sentence and the whole suffix merge into ONE oversized callout, and the
        # isolation-measured budget above cannot see it. A " NOTE:" lead after the caller's own
        # terminal period splits at the boundary instead (the Get-CopilotCoHeldNote ". NOTE:"
        # pattern), so the suffix renders as its own bounded callout and the finding sentence
        # stays a plain bullet. RED against the " -- NOTE:" form: the join renders as
        # "sentence., NOTE:" -- period followed by a comma, which the splitter never breaks.
        $lead = 'A sample finding sentence.'
        foreach ($case in @(
            @{ Label = 'cross-premises archive NOTE'; Suffix = (Get-HoldDisclosure -Ctx @{ IsLitigationHold = $false; MailboxType = ''; EffectiveSkuSet = @('EXCHANGE_S_STANDARD'); MailboxLocation = 'OnPremises'; HasCrossPremisesArchive = $true } -Tenant $script:tlVerified).Suffix }
            @{ Label = 'EXO-unverified NOTE';         Suffix = (Get-HoldDisclosure -Ctx @{ IsLitigationHold = $false; MailboxSizeMB = 500 } -Tenant @{ ExoConnected = $false }).Suffix }
            @{ Label = 'confirmed-hold CAUTION';      Suffix = (Get-HoldDisclosure -Ctx @{ IsLitigationHold = $true } -Tenant $script:tlVerified).Suffix }
        )) {
            $sentences = & $script:tlSentences ($lead + $case.Suffix)
            $sentences.Count | Should -Be 2 -Because "the $($case.Label) must render as its own sentence after the caller's period, not merge into it"
            $sentences[0] | Should -Be $lead -Because "the caller's finding sentence must stay its own bullet, unswallowed by the $($case.Label)"
            $sentences[1] | Should -Match '^(NOTE|CAUTION):' -Because "the $($case.Label) must carry its own callout token"
        }
    }

    It 'Get-NoCloudMailboxHoldNote and Get-StandaloneEntraP1Note are one sentence within budget' {
        & $script:tlAssert 'no-cloud-mailbox determination' (Get-NoCloudMailboxHoldNote) 1
        & $script:tlAssert 'standalone Entra ID P1 disclosure' (Get-StandaloneEntraP1Note -SkuList @('ENTERPRISEPACK','AAD_PREMIUM')) 1
        Get-StandaloneEntraP1Note -SkuList @('ENTERPRISEPACK') | Should -Be ''
    }
}

Describe 'SKU capability data -- verified against the licensing matrix' {
    # Cross-checked D:\M365-LOA-v2\docs\Microsoft-365-Matrix (1).xlsx against
    # M365SkuData.json's planCapabilities: 163 cells across 10 SKUs and 17 capabilities.
    # Only the M365 F1 entry disagreed. NOTE the Microsoft naming quirk that makes this easy
    # to get backwards: SPE_F1 is Microsoft 365 *F3*, and M365_F1 is Microsoft 365 F1.
    BeforeAll {
        $script:skuData = Get-Content -LiteralPath "$PSScriptRoot\..\data\M365SkuData.json" -Raw | ConvertFrom-Json
    }

    It 'Microsoft 365 F1 carries the Information Protection entitlement' {
        # Two independent sources agree: the licensing matrix marks "Information Protection"
        # as included for M365 F1, and Microsoft Learn's Purview service description lists
        # Manual Sensitivity Labeling for "Microsoft 365 E5/A5/G5/E3/A3/G3/F1/F3/Business
        # Premium". It was modelled false, which let 272-ExternalSharingReview tell an F1
        # holder they hold NO Information Protection entitlement -- a claim that scenario
        # states as fact, not as a possibility.
        $script:skuData.planCapabilities.M365_F1.AIPPlan1 | Should -BeTrue
    }

    It 'Keeps the F-series identities straight (SPE_F1 is Microsoft 365 F3, not F1)' {
        # Guards the pairing itself: mapping SPE_F1 to "F1" produces confident but wrong
        # capability comparisons, which is exactly what happened on the first sweep pass.
        $script:skuData.skuFriendlyNames.SPE_F1     | Should -Be 'Microsoft 365 F3'
        $script:skuData.skuFriendlyNames.M365_F1    | Should -Be 'Microsoft 365 F1'
        $script:skuData.skuFriendlyNames.DESKLESSPACK | Should -Be 'Office 365 F3'
    }

    It 'Both E3 flavours carry MDO P1, and E1 does not (July 2026 packaging, matrix-confirmed)' {
        $script:skuData.planCapabilities.ENTERPRISEPACK.MdoP1 | Should -BeTrue
        $script:skuData.planCapabilities.SPE_E3.MdoP1         | Should -BeTrue
        $script:skuData.planCapabilities.STANDARDPACK.MdoP1   | Should -Not -BeTrue
    }

    It 'Models the AIP split between the E3 flavours that the matrix shows' {
        # Matrix: M365 E3 has Information Protection / Azure RMS / Active Directory RMS;
        # O365 E3 has none of those (it has "Information Protection for M365" only).
        $script:skuData.planCapabilities.SPE_E3.AIPPlan1         | Should -BeTrue
        $script:skuData.planCapabilities.ENTERPRISEPACK.AIPPlan1 | Should -Not -BeTrue
    }
}

Describe 'Get-LoaMailboxLocation (hybrid on-premises mailbox classifier)' {
    <#
    Three-state classifier behind the on-premises suppression. #123 made
    Test-ExoDataVerified per-user aware, which correctly stopped 010/030/040 asserting
    "no litigation hold detected" for mailboxes Exchange Online never looked at -- but on a
    hybrid tenant that trades a false claim for a pointless errand: removing an M365 licence
    cannot delete or endanger an ON-PREMISES mailbox (it lives in the customer's own
    database, and Microsoft's 30-day-grace-then-permanent-deletion clock is an Exchange
    ONLINE rule), and no cloud API can read an on-premises hold anyway.

    Detection is Learn-verified: in a hybrid deployment, directory synchronisation
    represents an on-premises mailbox in Exchange Online as a MailUser -- Microsoft's own
    hybrid free/busy article ("creates mail-enabled users in Exchange Online") and the
    on-premises-room-mailbox KB ("After directory synchronization occurs, the
    recipientTypeDetails property of on-premises room mailboxes is set to MailUser"). The
    Remote*Mailbox values are the mirror image -- what the ON-PREMISES organisation reports
    for a mailbox that lives in the cloud -- so they are accepted here defensively but are
    not the expected Exchange Online reading.

    KNOWN AMBIGUITY, deliberately not resolved here: MailUser is also the type of a
    genuinely EXTERNAL mail-enabled user (Exchange's recipient-types reference: "represents
    a user outside the Exchange organization"). The classifier cannot separate the two from
    RecipientTypeDetails alone. That is behaviourally safe for the suppression this feeds --
    OnPremises and None both mean "no Exchange Online mailbox exists, so licence removal
    endangers no mailbox", and both suppress identically. The two states are still kept
    DISTINCT because prose that positively asserts "hosted on-premises" needs corroboration
    the classifier does not have.
    #>

    It 'Classifies a user with a cloud mailbox record as Cloud' {
        Get-LoaMailboxLocation -MailboxType 'UserMailbox' -RecipientType 'UserMailbox' -SweepLoaded $true | Should -Be 'Cloud'
    }
    It 'Classifies a mail-enabled user with no cloud mailbox as OnPremises' {
        Get-LoaMailboxLocation -MailboxType '' -RecipientType 'MailUser' -SweepLoaded $true | Should -Be 'OnPremises'
    }
    It 'Classifies an account absent from the recipient sweep as None' {
        Get-LoaMailboxLocation -MailboxType '' -RecipientType '' -SweepLoaded $true | Should -Be 'None'
    }
    It 'Classifies as Unknown when the recipient sweep did not run, so a failed sweep is never read as on-premises' {
        # RC2 discipline: unmeasured must stay distinguishable from measured-absent. Reading
        # a failed sweep as OnPremises would silently suppress a genuine hold warning.
        Get-LoaMailboxLocation -MailboxType '' -RecipientType '' -SweepLoaded $false | Should -Be 'Unknown'
    }
    It 'Still classifies a swept cloud mailbox as Cloud even when the recipient sweep failed' {
        # The mailbox record itself is proof of a cloud mailbox; it does not need the sweep.
        Get-LoaMailboxLocation -MailboxType 'UserMailbox' -RecipientType '' -SweepLoaded $false | Should -Be 'Cloud'
    }
    It 'Treats every cloud mailbox recipient type as Cloud even without a mailbox-sweep record' {
        foreach ($t in 'UserMailbox', 'SharedMailbox', 'RoomMailbox', 'EquipmentMailbox') {
            Get-LoaMailboxLocation -MailboxType '' -RecipientType $t -SweepLoaded $true | Should -Be 'Cloud'
        }
    }
    It 'Treats the Remote*Mailbox family as OnPremises' {
        foreach ($t in 'RemoteUserMailbox', 'RemoteSharedMailbox', 'RemoteRoomMailbox', 'RemoteEquipmentMailbox') {
            Get-LoaMailboxLocation -MailboxType '' -RecipientType $t -SweepLoaded $true | Should -Be 'OnPremises'
        }
    }
    It 'Treats a non-mailbox recipient type as None, not OnPremises' {
        foreach ($t in 'MailContact', 'MailUniversalDistributionGroup', 'GroupMailbox', 'DynamicDistributionGroup') {
            Get-LoaMailboxLocation -MailboxType '' -RecipientType $t -SweepLoaded $true | Should -Be 'None'
        }
    }
    It 'Is case-insensitive on recipient type' {
        Get-LoaMailboxLocation -MailboxType '' -RecipientType 'mailuser' -SweepLoaded $true | Should -Be 'OnPremises'
    }
    It 'Treats whitespace-only values as absent' {
        Get-LoaMailboxLocation -MailboxType '   ' -RecipientType '   ' -SweepLoaded $true | Should -Be 'None'
    }
    It 'Defaults to Unknown when SweepLoaded is omitted (back-compat for callers predating the sweep)' {
        Get-LoaMailboxLocation -MailboxType '' -RecipientType '' | Should -Be 'Unknown'
    }

    <#
    The MailUser ambiguity above is not only about on-premises: Microsoft documents that a
    CROSS-TENANT mailbox migration converts the SOURCE mailbox to a MailUser, and that
    cloud-native mail users exist in tenants with no Exchange Server at all. Those cases are
    still "no Exchange Online mailbox in THIS tenant", so suppression remains correct -- but
    if Graph independently reports a real cloud mailbox for the account, the two signals
    contradict each other and the safe reading is Cloud (keep the disclosure).
    #>
    It 'Prefers Cloud over OnPremises when Graph independently evidences a cloud mailbox' {
        Get-LoaMailboxLocation -MailboxType '' -RecipientType 'MailUser' -SweepLoaded $true -HasCloudMailboxEvidence $true | Should -Be 'Cloud'
    }
    It 'Is byte-identical when HasCloudMailboxEvidence is omitted' {
        Get-LoaMailboxLocation -MailboxType '' -RecipientType 'MailUser' -SweepLoaded $true | Should -Be 'OnPremises'
    }
    It 'Classifies the cloud-only mail-user variants as None, not OnPremises' {
        # GuestMailUser (B2B) and SharedWithMailUser are cloud-native object types with no
        # on-premises mailbox behind them; only the bare MailUser value is the hybrid marker.
        foreach ($t in 'GuestMailUser', 'SharedWithMailUser') {
            Get-LoaMailboxLocation -MailboxType '' -RecipientType $t -SweepLoaded $true | Should -Be 'None'
        }
    }
}

Describe 'Test-NoCloudMailbox (single consideration point for the mailbox-location states)' {
    <#
    The location literal @('OnPremises','None') was hand-duplicated in Helpers.psm1's
    Get-HoldDisclosure and in 010-DisabledAccount.ps1. Both are POSITIVE form, deliberately --
    an unrecognised or absent value matches nothing and keeps the hold disclosure, so the
    fail-safe direction is preserved. But that same property makes a new state a silent no-op
    at any site the author forgets: adding a fifth value and updating only one of the two
    literals would leave the other emitting the pre-#123 false claim, with every existing test
    still green. One shared predicate means a future state has exactly ONE place to be
    considered instead of two that must be kept in sync by hand.

    Location only, by design: the cross-premises-archive exception is NOT folded in here,
    because callers do different things with it (Get-HoldDisclosure swaps in archive-specific
    wording; 010 falls through to its hedge branch). A predicate named for location should
    answer about location.
    #>
    It 'Is true for the two states that mean no Exchange Online mailbox exists' {
        Test-NoCloudMailbox -Ctx @{ MailboxLocation = 'OnPremises' } | Should -BeTrue
        Test-NoCloudMailbox -Ctx @{ MailboxLocation = 'None' }       | Should -BeTrue
    }
    It 'Is false for Cloud' {
        Test-NoCloudMailbox -Ctx @{ MailboxLocation = 'Cloud' } | Should -BeFalse
    }
    It 'Is false for Unknown, so a failed sweep never suppresses' {
        Test-NoCloudMailbox -Ctx @{ MailboxLocation = 'Unknown' } | Should -BeFalse
    }
    It 'Is false when the field is absent entirely (every fixture predating the sweep)' {
        Test-NoCloudMailbox -Ctx @{} | Should -BeFalse
    }
    It 'Is false for a null context (defensive default, matches sibling Helpers guards)' {
        Test-NoCloudMailbox -Ctx $null | Should -BeFalse
    }
    It 'Is false for an unrecognised value, so a future state fails CLOSED until considered' {
        Test-NoCloudMailbox -Ctx @{ MailboxLocation = 'SomethingNew' } | Should -BeFalse
    }
}

Describe 'BF-171 -- Test-MdoCoverageDomainScopeOnly' {
    <#
    Run analysis 2026-08-28. The orchestrator's domain-based MDO fallback credits
    `DomainScope:<domain>` coverage by UPN-domain match alone -- no mailbox check. An
    account with NO Exchange Online mailbox anywhere (MailboxLocation 'None') then read
    as "covered by 1 MDO policy", producing a self-contradicting card (no-mailbox
    disclosure beside an MDO P1 pricing line). This predicate isolates the domain-only
    case: $true only when every source in the coverage string is a DomainScope:* entry,
    so the orchestrator can withhold the assignment without touching a mixed set (a
    per-mailbox or tenant-wide source structurally implies a mailbox exists).

    Fail-closed direction: empty coverage is NOT "domain-only" (there is nothing to
    gate), and a MIXED set is NOT "domain-only" (some other signal disagrees) -- both
    keep coverage.
    #>
    It 'Is false for an empty string (empty coverage is not "domain-only" -- nothing to gate)' {
        Test-MdoCoverageDomainScopeOnly -Coverage '' | Should -BeFalse
    }
    It 'Is false for $null (bound as an empty string by the [string] param cast)' {
        Test-MdoCoverageDomainScopeOnly -Coverage $null | Should -BeFalse
    }
    It 'Is false for whitespace-only coverage (exercises the Trim + empty-filter path -- distinct from the empty-string binding case above)' {
        Test-MdoCoverageDomainScopeOnly -Coverage '   ' | Should -BeFalse
    }
    It 'Trims surrounding whitespace from a DomainScope entry (CodeRabbit PR #212 round 2: removing .Trim() makes the padded token fail the DomainScope prefix match -- the positive pin the whitespace-only negative could not be)' {
        Test-MdoCoverageDomainScopeOnly -Coverage '  DomainScope:contoso.com  ' | Should -BeTrue
    }
    It 'Is true for a single DomainScope entry' {
        Test-MdoCoverageDomainScopeOnly -Coverage 'DomainScope:contoso.com' | Should -BeTrue
    }
    It 'Is true for two DomainScope entries joined "; " (the real orchestrator join -- catches a bare -split '';'' regression, since an un-trimmed '' DomainScope:b.com'' would fail the ^DomainScope: match)' {
        Test-MdoCoverageDomainScopeOnly -Coverage 'DomainScope:a.com; DomainScope:b.com' | Should -BeTrue
    }
    It 'Is false for a mixed set (a per-mailbox SafeLinks source alongside DomainScope) -- fails closed, keeps coverage' {
        Test-MdoCoverageDomainScopeOnly -Coverage 'SafeLinks:Policy1; DomainScope:contoso.com' | Should -BeFalse
    }
    It 'Is false for a lone per-mailbox SafeLinks source (no DomainScope entry at all)' {
        Test-MdoCoverageDomainScopeOnly -Coverage 'SafeLinks:Policy1' | Should -BeFalse
    }
    It 'Is false for BuiltInProtection alone (tenant-wide free preset, not a domain-scope entry)' {
        Test-MdoCoverageDomainScopeOnly -Coverage 'BuiltInProtection' | Should -BeFalse
    }
}

Describe 'Get-HoldDisclosure suppresses the hold errand when no Exchange Online mailbox exists' {
    <#
    THE POINT OF THE WHOLE FEATURE. PR #123 stopped 010/030/040 asserting "no litigation hold
    detected" for mailboxes Exchange Online never inspected -- correct, but on a hybrid tenant
    it replaced a false claim with a pointless errand: removing an M365 licence cannot delete
    or endanger an ON-PREMISES mailbox, and the admin cannot check a hold we cannot read.

    THE EXCEPTION THAT MAKES A BLANKET SUPPRESSION UNSAFE (Learn-verified, and the reason the
    approved plan's "no cloud API can read an on-prem hold" premise is only half right): an
    on-premises primary mailbox CAN have an Exchange Online ARCHIVE -- the "Exchange Online
    Archiving for Exchange Server" plan. That archive is licensed, cloud-resident, and its
    hold state propagates from on-premises via directory sync. For those accounts the hold
    question is genuinely live, so suppression must be gated on the archive being absent.

    FAIL-SAFE BY CONSTRUCTION: the predicate is positive-form (MailboxLocation -in
    OnPremises/None). Every fixture predating this field yields $null, which matches nothing,
    so nothing is suppressed. 'Unknown' likewise never suppresses.
    #>
    It 'Stays silent for an on-premises mailbox with no cloud archive' {
        $tenant = @{ ExoConnected = $true; ExoDataPopulated = $true }
        $ctx    = @{ IsLitigationHold = $false; MailboxType = ''; EffectiveSkuSet = @('EXCHANGE_S_STANDARD')
                     MailboxLocation = 'OnPremises'; HasCrossPremisesArchive = $false }
        $result = Get-HoldDisclosure -Ctx $ctx -Tenant $tenant
        $result.Suffix | Should -Be ''
        $result.Demote | Should -BeFalse
    }
    It 'Stays silent for an account with no mailbox anywhere' {
        $tenant = @{ ExoConnected = $true; ExoDataPopulated = $true }
        $ctx    = @{ IsLitigationHold = $false; MailboxType = ''; EffectiveSkuSet = @('EXCHANGE_S_STANDARD')
                     MailboxLocation = 'None'; HasCrossPremisesArchive = $false }
        $result = Get-HoldDisclosure -Ctx $ctx -Tenant $tenant
        $result.Suffix | Should -Be ''
        $result.Demote | Should -BeFalse
    }
    It 'KEEPS the #123 caveat when the recipient sweep failed (Unknown must never suppress)' {
        $tenant = @{ ExoConnected = $true; ExoDataPopulated = $true }
        $ctx    = @{ IsLitigationHold = $false; MailboxType = ''; EffectiveSkuSet = @('EXCHANGE_S_STANDARD')
                     MailboxLocation = 'Unknown' }
        $result = Get-HoldDisclosure -Ctx $ctx -Tenant $tenant
        $result.Demote | Should -BeTrue
        $result.Suffix | Should -BeLike '*could not be verified*'
    }
    It 'KEEPS the #123 caveat when MailboxLocation is absent entirely (every pre-sweep fixture)' {
        $tenant = @{ ExoConnected = $true; ExoDataPopulated = $true }
        $ctx    = @{ IsLitigationHold = $false; MailboxType = ''; EffectiveSkuSet = @('EXCHANGE_S_STANDARD') }
        $result = Get-HoldDisclosure -Ctx $ctx -Tenant $tenant
        $result.Demote | Should -BeTrue
        $result.Suffix | Should -BeLike '*could not be verified*'
    }
    It 'Warns about the CLOUD ARCHIVE instead of the mailbox when an on-premises account has one' {
        $tenant = @{ ExoConnected = $true; ExoDataPopulated = $true }
        $ctx    = @{ IsLitigationHold = $false; MailboxType = ''; EffectiveSkuSet = @('EXCHANGE_S_STANDARD')
                     MailboxLocation = 'OnPremises'; HasCrossPremisesArchive = $true }
        $result = Get-HoldDisclosure -Ctx $ctx -Tenant $tenant
        $result.Demote | Should -BeTrue
        $result.Suffix | Should -BeLike '*archive*'
        # It must not fall back to the mailbox-flavoured wording, which is wrong here.
        $result.Suffix | Should -Not -BeLike '*mailbox data is not available*'
    }
    It 'Never states a deletion timeline for a cross-premises archive (no Learn source for one)' {
        $tenant = @{ ExoConnected = $true; ExoDataPopulated = $true }
        $ctx    = @{ IsLitigationHold = $false; MailboxType = ''; EffectiveSkuSet = @('EXCHANGE_S_STANDARD')
                     MailboxLocation = 'OnPremises'; HasCrossPremisesArchive = $true }
        (Get-HoldDisclosure -Ctx $ctx -Tenant $tenant).Suffix | Should -Not -BeLike '*30-day*'
    }
    It 'Still reports a CONFIRMED hold as confirmed even if MailboxLocation says on-premises' {
        # Defence in depth. IsLitigationHold is only ever set from the Get-EXOMailbox sweep
        # (UserContext.psm1), so true implies a cloud mailbox and this combination should be
        # unreachable -- pin it so a future contract change cannot silently drop a real hold.
        $tenant = @{ ExoConnected = $true; ExoDataPopulated = $true }
        $ctx    = @{ IsLitigationHold = $true; MailboxType = 'UserMailbox'; MailboxLocation = 'OnPremises' }
        $result = Get-HoldDisclosure -Ctx $ctx -Tenant $tenant
        $result.Demote | Should -BeTrue
        $result.Suffix | Should -BeLike '*CAUTION*litigation hold*'
    }
    It 'Does not claim on-premises hosting, which the classifier cannot prove' {
        # MailUser is also the type of a cloud-native or cross-tenant-migration mail user, so
        # customer-facing text must stay location-neutral.
        $tenant = @{ ExoConnected = $true; ExoDataPopulated = $true }
        $ctx    = @{ IsLitigationHold = $false; MailboxType = ''; EffectiveSkuSet = @('EXCHANGE_S_STANDARD')
                     MailboxLocation = 'OnPremises'; HasCrossPremisesArchive = $true }
        (Get-HoldDisclosure -Ctx $ctx -Tenant $tenant).Suffix | Should -Not -BeLike '*on-premises*'
    }
}

Describe 'M365SkuData.json planCapabilities matches the 27/7/2026 licensing matrix' {
    <#
    Capability sweep, 2026-07-27. Every claim below is corroborated by at least two
    independent sources: the general matrix (docs export, 27/7/2026), the Frontline-specific
    matrix export of the same date, and for the Windows items m365maps' Frontline sheet which
    states it in plain English -- "Microsoft 365 F3 includes Windows Enterprise except for
    Long Term Servicing Chanel (LTSC)" and "Microsoft 365 F1 does not include Windows".

    ROOT CAUSE of the M365_F1 group: that object was cloned from SPE_F1 and the F1/F3 delta
    inverted. The three capabilities the matrix genuinely separates (Exchange, Office for the
    Web, Mobile App) were copied unchanged, and the one it says is IDENTICAL (OneDrive) was
    the only one differentiated.

    THE NAMING TRAP, restated because it is the reason this went unnoticed: SPE_F1 is
    Microsoft 365 **F3**, M365_F1 is F1. Pairing these by label is wrong (PR #119).

    ExchangeTier is NO LONGER LATENT (BF-047a, 2026-08-17): Test-SkuGrantsMailbox reads it, and
    through that helper it now gates Build-UserContext's HasExchangeEntitlement and
    Test-HasMailboxEvidence -- so M365_F1's 'CalendarOnly' value below is live production
    authority, not documentation. The remaining flags in this sweep ARE still latent (none
    appears in Merge-UserCapabilities' field list, so none reaches ctx.Capabilities); they were
    fixed so the next consumer to gate on one inherits correct data rather than a silent lie,
    which is exactly what ExchangeTier's first consumer just did.
    #>
    BeforeAll { $script:capJson = Get-Content "$PSScriptRoot\..\data\M365SkuData.json" -Raw | ConvertFrom-Json }

    It 'Business Premium does not claim a Windows Enterprise entitlement' {
        # Matrix "Windows" row gives Business Premium the value 'Business' (Windows 11
        # Business, a Pro-tier upgrade) against 'E3'/'E5'/'F3' elsewhere, it is blank on all
        # 13 Enterprise-exclusive Windows features, and its support period reads 24 months
        # against 36. Not an Enterprise entitlement.
        $script:capJson.planCapabilities.SPB.WindowsEnterprise | Should -BeFalse
    }
    It 'Microsoft 365 F3 does claim one, and F1 does not' {
        # SPE_F1 IS Microsoft 365 F3. m365maps states it outright; the Frontline matrix gives
        # "Windows" = F3, ticks the whole Enterprise-exclusive block, and excludes only
        # Long Term Servicing Channel ('--').
        $script:capJson.planCapabilities.SPE_F1.WindowsEnterprise  | Should -BeTrue
        $script:capJson.planCapabilities.M365_F1.WindowsEnterprise | Should -BeFalse
    }
    It 'F1 is calendar-only in Exchange, not Kiosk' {
        # Frontline matrix: "Exchange Online" = Calendaronly (F1) vs Kiosk(2 GB) (F3).
        # Calendar-only means no mailbox at all -- a materially different claim.
        $script:capJson.planCapabilities.M365_F1.ExchangeTier | Should -Be 'CalendarOnly'
        $script:capJson.planCapabilities.SPE_F1.ExchangeTier  | Should -Be 'Kiosk'
    }
    It 'F1 and F3 have the SAME OneDrive allowance -- the JSON invented a difference' {
        # Frontline matrix: "OneDrive" = Kiosk(2 GB) for BOTH. 080-FrontlinePipeline's
        # customer text agrees ("OneDrive limited to 2 GB (Kiosk)").
        $script:capJson.planCapabilities.M365_F1.OneDriveStorage | Should -Be '2GB'
        $script:capJson.planCapabilities.SPE_F1.OneDriveStorage  | Should -Be '2GB'
    }
    It 'F1 web and mobile apps are read-only -- a state neither true nor false can express' {
        # Frontline matrix: "Office for the Web" and "Microsoft 365 Mobile App" both read
        # 'Readonly' for F1 and tick for F3. true over-claims (no editing); false would
        # under-claim (access does exist). Three-state is the only honest answer.
        $script:capJson.planCapabilities.M365_F1.WebApps    | Should -Be 'ReadOnly'
        $script:capJson.planCapabilities.M365_F1.MobileApps | Should -Be 'ReadOnly'
        $script:capJson.planCapabilities.SPE_F1.WebApps     | Should -BeTrue
        $script:capJson.planCapabilities.SPE_F1.MobileApps  | Should -BeTrue
    }
    It 'E3 asserts Defender for Endpoint consistently with its own MdeP1' {
        # Hygiene: SPE_E3 was the only SKU of 38 with MdeP1 true and the rollup false.
        $script:capJson.planCapabilities.SPE_E3.MdeP1               | Should -BeTrue
        $script:capJson.planCapabilities.SPE_E3.DefenderForEndpoint | Should -BeTrue
    }

    It 'Purview add-on suites carry AIP P2 but NOT P1 -- the base licence supplies P1' {
        # Frontline matrix, Purview column: the "Information Protection" row (AIP P1) is
        # BLANK, while "Rules-Based Classification (Client & Scanner)" (the P2 capability)
        # ticks. Microsoft's own service-plan catalogue says the same thing structurally --
        # every compliance add-on carries RMS_S_PREMIUM2 and none carries RMS_S_PREMIUM,
        # because they layer on a base that already has it. Asserting P1 on the ADD-ON is
        # wrong even though the holder's effective entitlement includes it.
        #
        # The same catalogue evidence settles the other three compliance ADD-ONS, which is
        # why none of them is exempted from the suiteIncludes/planCapabilities guard below:
        # SPE_F5_SECCOMP is the Microsoft 365 F5 Security + Compliance add-on and
        # INFORMATION_PROTECTION_COMPLIANCE is Microsoft 365 E5 Compliance -- both layer on
        # a base, neither ships RMS_S_PREMIUM. Note SPE_F5_SECCOMP is the one SKU where the
        # matrix's two Information-Protection rows disagree with each other (blank vs tick);
        # the catalogue breaks that tie, the matrix alone could not.
        foreach ($addon in 'PURVIEW_SUITE_FLW', 'M365_PURVIEW_SUITE_BUSINESS',
                           'SPE_F5_SECCOMP', 'INFORMATION_PROTECTION_COMPLIANCE') {
            $script:capJson.planCapabilities.$addon.AIPPlan1 | Should -BeFalse -Because "$addon is a compliance add-on: it carries RMS_S_PREMIUM2, not RMS_S_PREMIUM"
            $script:capJson.planCapabilities.$addon.AIPPlan2 | Should -BeTrue  -Because "$addon is what ADDS AIP P2 on top of the base licence"
        }
    }
    It 'Purview add-on suites include Defender for Cloud Apps' {
        # Frontline matrix ticks "Defender for Cloud Apps" AND "App Governance" for the
        # Purview column; the Business Premium suite diagram shows the same component.
        # Add-on columns state what the add-on ADDS, so a tick there is authoritative.
        $script:capJson.planCapabilities.PURVIEW_SUITE_FLW.CloudAppSecurity | Should -BeTrue
        $script:capJson.planCapabilities.PURVIEW_SUITE_FLW.MdcApps          | Should -BeTrue
    }
    It 'The Business Purview suite is corrected the same way as its Frontline sibling' {
        # No standalone Purview-Suite-for-Business column exists in the general matrix, so
        # this rests on the product diagram (which shows Defender for Cloud Apps and NO
        # Information Protection component) plus the catalogue's add-on pattern. Same
        # product family, same structure -- fixing one and not the other would leave the
        # file internally inconsistent for no reason.
        $script:capJson.planCapabilities.M365_PURVIEW_SUITE_BUSINESS.AIPPlan1         | Should -BeFalse
        $script:capJson.planCapabilities.M365_PURVIEW_SUITE_BUSINESS.AIPPlan2         | Should -BeTrue
        $script:capJson.planCapabilities.M365_PURVIEW_SUITE_BUSINESS.CloudAppSecurity | Should -BeTrue
    }
}

Describe 'M365SkuData.json AIP coverage agrees with itself' {
    <#
    Assessment review of run 20260727_102555. A card asserted that Azure Information
    Protection "has no independently-held replacement detected" for a Microsoft 365 Business
    Premium holder -- a determined NEGATIVE that is false: Business Premium includes AIP.

    The JSON contradicted ITSELF. planCapabilities.SPB.AIPPlan1 was already $true, and
    Helpers.psm1's inline suiteIncludes fallback for SPB already listed RIGHTSMANAGEMENT under
    a header comment reading "Keep in lockstep with M365SkuData.json suiteIncludes" -- only
    the JSON's own suiteIncludes disagreed. 225-IntuneShelfware reads suiteIncludes, so that
    was the copy that reached the customer.

    Sweeping the whole file found SEVEN such mismatches, not one, all in the same direction
    (planCapabilities says AIP, suiteIncludes omits RIGHTSMANAGEMENT) -- so this was
    systematic, not a typo. Each was then checked INDIVIDUALLY against the repo's own
    licensing matrix (matrix/Microsoft-365-Matrix.csv, rows "Information Protection" and
    "Information Protection for M365"), because PR #119 established that pairing that matrix's
    columns by label alone is wrong -- SPE_F1 is Microsoft 365 *F3*, M365_F1 is F1.

    Five are matrix-confirmed suites, fixed by adding RIGHTSMANAGEMENT to suiteIncludes.
    The other two are neither suites nor matrix rows: SPE_F5_SECCOMP (Microsoft 365 F5
    Security + Compliance add-on) and INFORMATION_PROTECTION_COMPLIANCE (Microsoft 365 E5
    Compliance), joined later by the two Purview add-on bundles. Those four were resolved
    in the OPPOSITE direction -- by clearing planCapabilities.AIPPlan1 rather than adding
    RIGHTSMANAGEMENT -- once Microsoft's own product catalogue showed why: every compliance
    ADD-ON carries RMS_S_PREMIUM2 (AIP P2) and none carries RMS_S_PREMIUM (P1). The base
    licence supplies P1; the add-on layers P2 on top. Claiming P1 for an add-on that never
    ships it is the same class of error as the original drift, in a different structure.

    The pending set is therefore empty, and the guard below is unconditional.
    #>
    BeforeAll {
        $script:aipJson = Get-Content "$PSScriptRoot\..\data\M365SkuData.json" -Raw | ConvertFrom-Json
    }

    It 'Business Premium carries RIGHTSMANAGEMENT in suiteIncludes, in every spelling' {
        foreach ($s in 'SPB', 'Microsoft_365_Business_Premium_(no_Teams)', 'Office_365_w/o_Teams_Bundle_Business_Premium') {
            $script:aipJson.suiteIncludes.$s | Should -Contain 'RIGHTSMANAGEMENT' -Because "$s is Business Premium, which the licensing matrix marks as including Information Protection"
        }
    }

    It 'The F-series suites the matrix ticks carry it too' {
        # M365_F1 = Microsoft 365 F1 (matrix col 7); SPE_F1 = Microsoft 365 F3 (col 8).
        foreach ($s in 'M365_F1', 'SPE_F1') {
            $script:aipJson.suiteIncludes.$s | Should -Contain 'RIGHTSMANAGEMENT'
        }
    }

    It 'Business Basic and Business Standard do NOT carry it (the boundary the matrix draws)' {
        # O365_BUSINESS_PREMIUM is Microsoft 365 Business STANDARD despite its part number --
        # the matrix leaves both it and Basic blank, and planCapabilities already agrees
        # (O365_BUSINESS_PREMIUM.AIPPlan1 = false). Over-applying the fix would be the same
        # class of error in the opposite direction.
        foreach ($s in 'O365_BUSINESS_PREMIUM', 'O365_BUSINESS_ESSENTIALS') {
            $script:aipJson.suiteIncludes.$s | Should -Not -Contain 'RIGHTSMANAGEMENT'
        }
    }

    It 'suiteIncludes and planCapabilities agree about AIP for every SKU that declares both' {
        # The general guard: this drift existed because two structures could disagree with
        # nothing watching. Every SKU declaring both now agrees, so there is no allowlist --
        # any new disagreement, in either direction, fails here.
        $suites = $script:aipJson.suiteIncludes.PSObject.Properties.Name
        $caps   = $script:aipJson.planCapabilities.PSObject.Properties.Name
        $bad = foreach ($s in ($suites | Where-Object { $caps -contains $_ })) {
            $hasRm  = [bool]($script:aipJson.suiteIncludes.$s -contains 'RIGHTSMANAGEMENT')
            $capAip = [bool]$script:aipJson.planCapabilities.$s.AIPPlan1
            if ($hasRm -ne $capAip) { "$s (planCapabilities.AIPPlan1=$capAip, suiteIncludes RIGHTSMANAGEMENT=$hasRm)" }
        }
        @($bad) -join '; ' | Should -BeNullOrEmpty
    }

    It 'Helpers.psm1 inline SPB fallback still agrees with the JSON (the lockstep it claims)' {
        # The fallback was RIGHT and the JSON was wrong; pin that they now match, so a future
        # edit to either side cannot silently re-open the gap.
        $helpersSrc = Get-Content "$PSScriptRoot\..\modules\Helpers.psm1" -Raw
        $spbLine = [regex]::Match($helpersSrc, '(?m)^\s*"SPB"\s*=\s*@\([^\r\n]*').Value
        $spbLine | Should -Match 'RIGHTSMANAGEMENT'
        $script:aipJson.suiteIncludes.SPB | Should -Contain 'RIGHTSMANAGEMENT'
    }
}

Describe 'Test-HoldQuestionAnswered' {
    <#
    Strict refinement of Test-ExoDataVerified's negative case. That gate says "this user's
    hold state is not measured"; the recipient sweep added in PR #125 can now say WHY. When
    the reason is "there is no Exchange Online mailbox", the question is ANSWERED, not open --
    M365 cannot hold a mailbox it does not host. Positive form throughout: anything unknown
    returns $false and the caller keeps its existing hedge.
    #>
    BeforeAll {
        function New-HoldCtx {
            param([string]$Location = 'Cloud', [bool]$Archive = $false, [bool]$Hold = $false)
            [pscustomobject]@{
                MailboxLocation         = $Location
                HasCrossPremisesArchive = $Archive
                IsLitigationHold        = $Hold
            }
        }
    }

    It 'Answers the question for an on-premises mailbox with no cloud archive' {
        Test-HoldQuestionAnswered -Ctx (New-HoldCtx -Location 'OnPremises') | Should -BeTrue
    }

    It 'Answers the question for an account with no mailbox anywhere' {
        Test-HoldQuestionAnswered -Ctx (New-HoldCtx -Location 'None') | Should -BeTrue
    }

    It 'Leaves the question OPEN when a cross-premises archive exists' {
        # That archive IS cloud-resident and hold-capable, so the hold question is live.
        # Mirrors Get-HoldDisclosure's own documented exception.
        Test-HoldQuestionAnswered -Ctx (New-HoldCtx -Location 'OnPremises' -Archive $true) | Should -BeFalse
    }

    It 'Leaves the question OPEN for a cloud mailbox' {
        Test-HoldQuestionAnswered -Ctx (New-HoldCtx -Location 'Cloud') | Should -BeFalse
    }

    It 'Leaves the question OPEN when the sweep failed (Unknown must never read as no mailbox)' {
        Test-HoldQuestionAnswered -Ctx (New-HoldCtx -Location 'Unknown') | Should -BeFalse
    }

    It 'Never overrides a CONFIRMED hold' {
        # Defence in depth: IsLitigationHold true implies a cloud mailbox, so this should be
        # unreachable -- the guard keeps it that way.
        Test-HoldQuestionAnswered -Ctx (New-HoldCtx -Location 'OnPremises' -Hold $true) | Should -BeFalse
    }

    It 'Returns false for a null context and for a context with no location field' {
        Test-HoldQuestionAnswered -Ctx $null | Should -BeFalse
        Test-HoldQuestionAnswered -Ctx ([pscustomobject]@{}) | Should -BeFalse
    }
}

Describe 'Get-NoCloudMailboxHoldNote' {
    It 'Is one sentence that can survive the dashboard bullet splitter' {
        $n = Get-NoCloudMailboxHoldNote
        $n | Should -Match '^ [A-Z]'   -Because 'both dashboards split on (?<=[.!?])\s+(?=[A-Z0-9])'
        $n | Should -Match '\.$'       -Because 'the next appended note starts with a space'
        $n | Should -Not -Match '[–—€]' -Because 'no Unicode in PowerShell strings'
    }

    It 'States the determination and does NOT ask the reader to verify it' {
        $n = Get-NoCloudMailboxHoldNote
        $n | Should -BeLike '*no Exchange Online mailbox*'
        $n | Should -Not -BeLike '*could not be verified*'
        $n | Should -Not -BeLike '*confirm*'
        $n | Should -Not -BeLike '*verify*'
    }

    It 'Stays location-neutral -- the classifier cannot prove on-premises hosting' {
        # MailUser is also a cloud-native / cross-tenant-migration recipient type, so the
        # wording must claim only the fact it can defend. Same rule as 010 and 100.
        Get-NoCloudMailboxHoldNote | Should -Not -BeLike '*on-premises*'
    }
}

Describe 'Resolve-SkuCanonicalBase (BF-011/013 shared alias hop)' {
    BeforeAll {
        Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
        $script:rsSkuData = & (Get-Module Helpers) { $script:SkuData }
    }

    It 'Resolves a variant spelling to its canonical base' {
        Resolve-SkuCanonicalBase -Sku 'Microsoft_365_E3_(no_Teams)' -SkuData $script:rsSkuData | Should -Be 'SPE_E3'
        Resolve-SkuCanonicalBase -Sku 'Office_365_F3_EEA_(no_Teams)' -SkuData $script:rsSkuData | Should -Be 'DESKLESSPACK'
        Resolve-SkuCanonicalBase -Sku 'M365_F1_COMM' -SkuData $script:rsSkuData | Should -Be 'M365_F1'
    }

    It 'Returns the held partnumber unchanged when no alias applies' {
        Resolve-SkuCanonicalBase -Sku 'SPE_E3' -SkuData $script:rsSkuData | Should -Be 'SPE_E3'
        Resolve-SkuCanonicalBase -Sku 'NOT_A_REAL_SKU' -SkuData $script:rsSkuData | Should -Be 'NOT_A_REAL_SKU'
    }

    It 'Is null-safe: absent SkuData, absent alias map, and a null map all return the held SKU' {
        Resolve-SkuCanonicalBase -Sku 'Microsoft_365_E3_(no_Teams)' -SkuData $null |
            Should -Be 'Microsoft_365_E3_(no_Teams)'
        Resolve-SkuCanonicalBase -Sku 'Microsoft_365_E3_(no_Teams)' -SkuData @{} |
            Should -Be 'Microsoft_365_E3_(no_Teams)'
        Resolve-SkuCanonicalBase -Sku 'Microsoft_365_E3_(no_Teams)' -SkuData @{ PlanCapabilityAliases = $null } |
            Should -Be 'Microsoft_365_E3_(no_Teams)'
    }

    It 'DRIFT GUARD: planCapabilityAliases is FLAT -- no alias value is itself an alias key' {
        # The helper deliberately does ONE hop because the map is flat today. If a future
        # M365SkuData.json edit introduces a chain (A -> B, B -> C), a single hop would
        # silently resolve to an intermediate spelling and every consumer's membership test
        # would quietly go wrong again -- the exact BF-011/013 failure mode. Fail loudly here
        # instead, so whoever adds the chain has to make the loop a deliberate decision.
        $aliases = $script:rsSkuData.PlanCapabilityAliases
        $aliases | Should -Not -BeNullOrEmpty -Because 'a vacuous pass would hide the drift this guards'
        $chained = @($aliases.Keys | Where-Object { $aliases.ContainsKey($aliases[$_]) })
        $chained.Count | Should -Be 0 -Because "these alias values are themselves alias keys: $($chained -join ', ')"
    }

    It 'DRIFT GUARD: no alias maps a SKU to itself (would make the hop a silent no-op)' {
        $aliases = $script:rsSkuData.PlanCapabilityAliases
        @($aliases.Keys | Where-Object { $aliases[$_] -eq $_ }).Count | Should -Be 0
    }
}

# =====================================================================================
# BF-135 / BF-144 -- every aliased suite spelling carries its OWN suiteIncludes row.
#
# UserContext.psm1's EffectiveSkuSet expansion (:588-596) is HELD-SPELLING-ONLY: it looks the
# partnumber up in suiteIncludes and expands nothing when there is no row. It cannot use
# Resolve-SkuCanonicalBase, and deliberately must not -- eleven aliased spellings are no-Teams
# or without-Audio-Conferencing editions, so handing them their canonical's row wholesale would
# grant TEAMS1 / MCOMEETADV to products that do not include them, and 090-TeamsUnbundling gates
# on HasTeamsEntitlement. The fix is therefore CATALOGUE DATA -- a per-spelling row derived
# from the canonical minus exactly what the spelling's name says it drops -- and this block is
# the guard that keeps it complete.
#
# Consequences of a missing row, all measured on real spellings: 080's standard-path MDO
# netting never fires (EUR 97.68/yr/user overstated on the one priced spelling),
# 110-ComplianceGaps books CA/MDO/PIM compliance cost against entitlements the suite already
# includes, and 150's Cloud PC prerequisite legs read false-missing.
#
# Parsed from the JSON SOURCE rather than from Initialize-SkuData's loaded view: the guard is
# about what the catalogue file says, and a loader change must not be able to mask it.
# =====================================================================================
Describe 'BF-135 / BF-144 -- aliased suite spellings all carry their own suiteIncludes row' {
    BeforeAll {
        # $PSScriptRoot does NOT resolve inside an It block -- resolve every path here.
        $script:bf135JsonPath = Join-Path (Split-Path $PSScriptRoot -Parent) 'data\M365SkuData.json'
        $bf135Doc = (Get-Content -LiteralPath $script:bf135JsonPath -Raw) | ConvertFrom-Json
        # PSObject.Properties for an explicit, ordered walk of the raw keys. NOTE the
        # destination @{} folds case (unlike -AsHashtable's case-sensitive OrderedHashtable) --
        # verified no case-only key collisions exist in the catalogue today, so nothing folds;
        # a future case-colliding spelling would be silently merged here.
        $script:bf135Si = @{}
        foreach ($p in $bf135Doc.suiteIncludes.PSObject.Properties) { $script:bf135Si[$p.Name] = @($p.Value) }
        $script:bf135Alias = @{}
        foreach ($p in $bf135Doc.planCapabilityAliases.PSObject.Properties) { $script:bf135Alias[$p.Name] = [string]$p.Value }

        # THE ALLOWLIST. M365_E5_SUITE_COMPONENTS is an add-on / component SKU rather than a
        # full suite, so giving it SPE_E5's row wholesale would OVER-GRANT -- it would tell
        # every consumer its holder is entitled to a complete E5 stack. Establishing what it
        # actually contains needs its own verification pass against Microsoft's own
        # documentation, so it is deliberately left row-less and named here. Anything else
        # arriving in this set is a real gap and must fail this guard by name.
        $script:bf135Allowlist = @('M365_E5_SUITE_COMPONENTS')

        # The spellings this change filled in (10 new rows + the BF-144 replacement), each
        # with the canonical its row was derived from.
        $script:bf135Filled = @(
            @{ Sku = 'Microsoft_365_E3_EEA_(no_Teams)_Unattended_License';                          Canon = 'SPE_E3' }
            @{ Sku = 'Microsoft_365_E5_EEA_(no_Teams)_with_Calling_Minutes';                        Canon = 'SPE_E5' }
            @{ Sku = 'Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing';                  Canon = 'SPE_E5' }
            @{ Sku = 'Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing_(500_seats_min)_HUB'; Canon = 'SPE_E5' }
            @{ Sku = 'Microsoft_365_E5_without_Audio_Conferencing';                                 Canon = 'SPE_E5' }
            @{ Sku = 'O365_w/o Teams Bundle_M3_(500_seats_min)_HUB';                                Canon = 'SPE_E3' }
            @{ Sku = 'O365_w/o_Teams_Bundle_M5_(500_seats_min)_HUB';                                Canon = 'SPE_E5' }
            @{ Sku = 'Office_365_E1_(no_Teams)';                                                    Canon = 'STANDARDPACK' }
            @{ Sku = 'Office_365_w/o_Teams_Bundle_E1';                                              Canon = 'STANDARDPACK' }
            @{ Sku = 'Office_365_E5_EEA_(no_Teams)_without_Audio_Conferencing';                     Canon = 'ENTERPRISEPREMIUM' }
            @{ Sku = 'Microsoft_365_F1_EEA_(no_Teams)';                                             Canon = 'M365_F1' }
        )
    }

    It 'NON-VACUITY: the parse really read the catalogue' {
        # A guard that scanned nothing would report a clean set for every assertion below.
        $script:bf135Si.Keys.Count    | Should -BeGreaterThan 50 -Because 'a trimmed or failed parse must not read as "no gaps"'
        $script:bf135Alias.Keys.Count | Should -BeGreaterThan 20 -Because 'the alias map is what this guard enumerates'
        $script:bf135Si.ContainsKey('SPE_E5') | Should -BeTrue
        $script:bf135Alias['Microsoft_365_E3_(no_Teams)'] | Should -Be 'SPE_E3'
    }

    It 'DRIFT GUARD: the ONLY aliased spelling without a row of its own is the documented allowlist entry' {
        # SCOPE: the set below requires the CANONICAL to have a row -- an alias whose canonical
        # is itself rowless (today only SMB_BUSINESS -> O365_BUSINESS, both standalone Apps
        # SKUs with no suite bundle to derive a row from) never enters it and is excused by
        # this predicate, not by the allowlist. The allowlist is complete only for the
        # canonical-has-a-row population this guard is about.
        $rowless = @($script:bf135Alias.Keys | Where-Object {
            -not $script:bf135Si.ContainsKey($_) -and $script:bf135Si.ContainsKey($script:bf135Alias[$_])
        } | Sort-Object)
        $rowless -join ', ' | Should -Be (($script:bf135Allowlist | Sort-Object) -join ', ') `
            -Because 'a spelling with no row of its own gets an EffectiveSkuSet of just its own partnumber -- 080 nets nothing, 110 books compliance cost for entitlements the suite already includes, and 150 reads its Cloud PC prerequisites as missing'
    }

    It 'DRIFT GUARD: the allowlist entry is still genuinely row-less (so the allowlist is not stale)' {
        # The other direction. If someone fills this row without removing it from the list, the
        # allowlist silently starts excusing nothing and a future gap could hide behind it.
        foreach ($sku in $script:bf135Allowlist) {
            $script:bf135Alias.ContainsKey($sku) | Should -BeTrue -Because "$sku must still be an alias key"
            $script:bf135Si.ContainsKey($sku)    | Should -BeFalse -Because "$sku now has a row -- drop it from the allowlist"
        }
    }

    It 'Every spelling this change filled in has a row, and its canonical does too' {
        $script:bf135Filled.Count | Should -Be 11 -Because 'ten new rows plus the BF-144 replacement'
        foreach ($e in $script:bf135Filled) {
            $script:bf135Si.ContainsKey($e.Sku)   | Should -BeTrue -Because "$($e.Sku) must carry its own row"
            @($script:bf135Si[$e.Sku]).Count      | Should -BeGreaterThan 0 -Because "$($e.Sku) must not be an empty row"
            $script:bf135Alias[$e.Sku]            | Should -Be $e.Canon -Because "$($e.Sku) must still alias where its row was derived from"
            $script:bf135Si.ContainsKey($e.Canon) | Should -BeTrue
        }
    }

    It 'THE FIX: each filled spelling carries the entitlement tokens its canonical carries -- iff, in both directions' {
        # These four are the tokens the consumers BF-135 exists for actually read:
        # AAD_PREMIUM (110's Conditional Access leg, 150's Entra prerequisite),
        # ATP_ENTERPRISE (110's MDO leg, 080's netting), INTUNE_A (150's Intune prerequisite,
        # 225), SHAREPOINTDESKLESS (235's OneDrive Kiosk gate -- the BF-144 case).
        # Asserted as an IFF so the guard fails both on a missing token (the defect) and on an
        # invented one (the over-grant the rejected runtime-fallback fix would have caused).
        $tokens = @('AAD_PREMIUM', 'ATP_ENTERPRISE', 'INTUNE_A', 'SHAREPOINTDESKLESS')
        $required = 0
        foreach ($e in $script:bf135Filled) {
            $row   = @($script:bf135Si[$e.Sku])
            $canon = @($script:bf135Si[$e.Canon])
            foreach ($t in $tokens) {
                if ($canon -contains $t) {
                    $required++
                    $row | Should -Contain $t -Because "$($e.Sku) must not lose $t -- its canonical $($e.Canon) bundles it"
                } else {
                    $row | Should -Not -Contain $t -Because "$($e.Sku) must not gain $t -- its canonical $($e.Canon) does not bundle it"
                }
            }
        }
        $required | Should -BeGreaterThan 10 -Because 'non-vacuity: the positive half of the iff must actually be exercised'
    }

    It 'INVARIANT: a row whose NAME says no Teams never carries a Teams client plan' {
        # The load-bearing negative, and the reason the fix is data rather than a runtime hop
        # to the canonical row: 090-TeamsUnbundling gates on HasTeamsEntitlement, so handing a
        # no-Teams edition TEAMS1 would suppress a real finding for its holders.
        $noTeams = @($script:bf135Si.Keys | Where-Object { $_ -match '(?i)(no[_ ]teams|w/o[_ ]teams)' })
        $noTeams.Count | Should -BeGreaterThan 20 -Because 'non-vacuity: the name predicate must actually match the no-Teams family'
        $bad = @($noTeams | Where-Object { @($script:bf135Si[$_]) -match '^TEAMS' } | Sort-Object)
        $bad -join ', ' | Should -BeNullOrEmpty -Because 'these no-Teams editions carry a Teams client plan'
    }

    It 'INVARIANT: a row whose NAME says without Audio Conferencing never carries MCOMEETADV' {
        # The second half of the same rule. 250-AudioConfShelfware and 180-E5VoiceShelfware both
        # reason about Audio Conferencing entitlement, and the without-AC editions exist
        # precisely because a plain no-Teams suite still bundles it.
        $noAc = @($script:bf135Si.Keys | Where-Object { $_ -match '(?i)(without[_ ]audio[_ ]conferencing|NOPSTNCONF)' })
        $noAc.Count | Should -BeGreaterThan 4 -Because 'non-vacuity: the name predicate must actually match the without-AC family'
        $bad = @($noAc | Where-Object { @($script:bf135Si[$_]) -contains 'MCOMEETADV' } | Sort-Object)
        $bad -join ', ' | Should -BeNullOrEmpty -Because 'these without-Audio-Conferencing editions carry Audio Conferencing'
    }

    It 'INVARIANT: an aliased spelling never grants MORE than the canonical family it resolves to' {
        # A variant edition is its family minus what its name drops -- never plus. This is what
        # would catch a row copied from the wrong family, or a token invented while deriving one.
        # SPE_F5_COMP is the one documented exception, and for one token only -- any other extra
        # token on it still fails. Since 2026-10-03 it carries EXCHANGE_ARCHIVE, which Microsoft 365
        # F5 Compliance bundles and Microsoft 365 E5 Compliance does not (Microsoft Learn, "Product
        # names and service plan identifiers for licensing", read 2026-10-03: EXCHANGE_S_ARCHIVE_ADDON
        # on the F5 add-on only) -- E5 Compliance rides on a suite whose own mailbox plan archives, F5
        # Compliance on a Kiosk mailbox that has no archive. Until 2026-10-13 the row also named
        # INFORMATION_PROTECTION_COMPLIANCE, the part number of its own canonical, which read as an
        # over-grant and was a false one: F5 Compliance does not include the sellable Purview Suite
        # (tests/PurviewSuiteCoverage.Tests.ps1), so the token is gone and the allowance with it.
        $allowedExtra = @{ 'SPE_F5_COMP' = @('EXCHANGE_ARCHIVE') }
        foreach ($sku in $allowedExtra.Keys) {
            # The allowance must still be needed, or a stale entry would let a later typo through.
            foreach ($t in $allowedExtra[$sku]) {
                @($script:bf135Si[$sku]) | Should -Contain $t -Because "$sku's allowance names $t, so its row must carry it"
                @($script:bf135Si[$script:bf135Alias[$sku]]) | Should -Not -Contain $t -Because "$t is an extra only while the canonical lacks it"
            }
        }
        $checked = 0
        $bad = @()
        foreach ($sku in $script:bf135Alias.Keys) {
            $canon = $script:bf135Alias[$sku]
            if (-not $script:bf135Si.ContainsKey($sku) -or -not $script:bf135Si.ContainsKey($canon)) { continue }
            $checked++
            $extra = @(@($script:bf135Si[$sku]) | Where-Object { @($script:bf135Si[$canon]) -notcontains $_ -and @($allowedExtra[$sku]) -notcontains $_ })
            if ($extra.Count -gt 0) { $bad += "$sku (+$($extra -join '/'))" }
        }
        $checked | Should -BeGreaterThan 20 -Because 'non-vacuity: a scan that skipped every spelling would pass'
        $bad -join ', ' | Should -BeNullOrEmpty -Because 'a variant edition must be its family minus what its name drops, never plus'
    }

    It 'BF-144: the EEA no-Teams F1 row is exactly M365_F1 minus the Teams client plans' {
        # It used to be @("AAD_PREMIUM","INTUNE_A") -- missing SHAREPOINTDESKLESS, which is the
        # token 235-OneDriveKioskWaste gates on, so that scenario was dead for every holder of
        # this spelling. Derived from M365_F1 rather than from an F3 row: F1 and F3 differ (F1
        # has no mailbox at all), and pairing the two F-spellings by label is the naming trap
        # PR #119 documented.
        $expected = @(@($script:bf135Si['M365_F1']) | Where-Object { $_ -notmatch '^TEAMS' })
        $expected | Should -Contain 'SHAREPOINTDESKLESS' -Because 'non-vacuity: the token 235 gates on must be in the derivation'
        (@($script:bf135Si['Microsoft_365_F1_EEA_(no_Teams)']) -join ',') | Should -Be ($expected -join ',')
    }
}

# =====================================================================================
# FU-06 -- the E5 no-Teams family row drift BF-135 left behind.
#
# FU-06: BF-135 derived each new no-Teams E5 row from an EXISTING variant row rather than
# from SPE_E5 itself, and the row it copied was already short of four family tokens --
# RIGHTSMANAGEMENT (AIP P1), STREAM, FLOW_FREE, POWERAPPS_VIRAL. Six spellings carried the
# drift (the two the tracker named plus four siblings). The direction is missed-finding
# only: a token the row does not carry is an entitlement no consumer can see, so 070's
# suite-covers-standalone claim, 225's independent-provider disclosure and every capability
# read simply went silent for these holders.
#
# SPE_E3_RPA1 (Microsoft 365 E3 - Unattended License, priced EUR 84.00/mo) has the same
# defect class -- no row at all -- but its rowless state is PERMANENT, not a defect:
# FU-24 was contractually settled 2026-08-29 (expert ruling F7/A4, EX-09 in
# BUGS/expert-answers-2026-08-29.md) -- unattended plans can never license a human's
# sign-in, so the row must never exist for survivor/netting purposes. The last It below
# pins that state.
#
# Parsed from the JSON SOURCE, like the BF-135 block above, so a loader change cannot mask
# a catalogue regression. The no-Teams / without-Audio-Conferencing INVARIANTS are not
# restated here -- BF-135's own two invariant tests sweep every row in the file, these six
# included, and a duplicate would drift.
# =====================================================================================
Describe 'FU-06 -- catalogue completion' {
    BeforeAll {
        # $PSScriptRoot does NOT resolve inside an It block -- resolve every path here.
        $script:fu06JsonPath = Join-Path (Split-Path $PSScriptRoot -Parent) 'data\M365SkuData.json'
        $fu06Doc = (Get-Content -LiteralPath $script:fu06JsonPath -Raw) | ConvertFrom-Json
        $script:fu06Si = @{}
        foreach ($p in $fu06Doc.suiteIncludes.PSObject.Properties) { $script:fu06Si[$p.Name] = @($p.Value) }
        $script:fu06Alias = @{}
        foreach ($p in $fu06Doc.planCapabilityAliases.PSObject.Properties) { $script:fu06Alias[$p.Name] = [string]$p.Value }

        # The four tokens, and ONLY these four. Other families carry unrelated pre-existing
        # gaps against the same tokens (the EDU A3/A5 spellings, M365_F1_COMM, the Business
        # Premium no-Teams pair, Microsoft_365_F3_EEA_(no_Teams), DEVELOPERPACK_E5). Each
        # needs its own product verification, so FU-06 deliberately did not touch them and
        # this guard is deliberately not widened to them.
        $script:fu06Tokens = @('RIGHTSMANAGEMENT', 'STREAM', 'FLOW_FREE', 'POWERAPPS_VIRAL')

        # THE POPULATION: aliased spellings resolving to SPE_E5 whose NAME says no Teams.
        # Derived, not listed -- a seventh such spelling added later joins the guard by
        # itself. DEVELOPERPACK_E5 also resolves to SPE_E5 and shares the drift, but it is a
        # Developer subscription rather than a no-Teams edition (its row is short of TEAMS1
        # too, which Test-SkuIsNoTeams's docstring records as a catalogue quirk it works
        # around); completing it is a separate product question, so the name predicate keeps
        # it out.
        $script:fu06Pop = @($script:fu06Alias.Keys | Where-Object {
            $script:fu06Alias[$_] -eq 'SPE_E5' -and $_ -match '(?i)(no[_ ]teams|w/o[_ ]teams)'
        } | Sort-Object)
    }

    It 'NON-VACUITY: the parse read the catalogue and the derived population is the real one' {
        $script:fu06Si.Keys.Count | Should -BeGreaterThan 50 -Because 'a trimmed or failed parse must not read as "no gaps"'
        $script:fu06Pop.Count     | Should -Be 6 -Because 'six spellings carried the FU-06 drift; a derivation returning fewer would assert nothing'
        $script:fu06Pop           | Should -Contain 'Microsoft_365_E5_(no_Teams)' -Because 'the first spelling the tracker names'
        $script:fu06Pop           | Should -Contain 'O365_w/o_Teams_Bundle_M5_(500_seats_min)_HUB' -Because 'the HUB M5 spelling the tracker names'
    }

    It 'THE FIX: every no-Teams E5 spelling carries the four family tokens SPE_E5 carries -- iff, in both directions' {
        # Asserted as an iff against the LIVE canonical row rather than against a literal
        # list, so the guard also fails if a token is ever dropped from SPE_E5 and left
        # behind on a variant.
        $canon = @($script:fu06Si['SPE_E5'])
        $required = 0
        foreach ($sku in $script:fu06Pop) {
            $row = @($script:fu06Si[$sku])
            foreach ($t in $script:fu06Tokens) {
                if ($canon -contains $t) {
                    $required++
                    $row | Should -Contain $t -Because "$sku must not lose $t -- SPE_E5 bundles it and this edition drops only Teams"
                } else {
                    $row | Should -Not -Contain $t -Because "$sku must not gain $t -- SPE_E5 does not bundle it"
                }
            }
        }
        $required | Should -Be 24 -Because 'non-vacuity: all four tokens are on SPE_E5, so all six rows must be checked positively'
    }

    It 'CONTROL: the Office 365 E5 no-Teams spellings still carry NO RIGHTSMANAGEMENT' {
        # The discriminating negative for the whole item. These two spellings resolve to
        # ENTERPRISEPREMIUM, which bundles no Azure Rights Management, so a sweep that had
        # keyed on "E5-ish name" instead of on the canonical would have manufactured an AIP
        # P1 entitlement here -- and 070 would then book a standalone AIP P1 (EUR 2.00/mo,
        # a priced row) as redundant against a suite that does not cover it.
        foreach ($sku in @('Office_365_E5_EEA_(no_Teams)_without_Audio_Conferencing', 'Office_365_w/o_Teams_Bundle_E5')) {
            $script:fu06Alias[$sku] | Should -Be 'ENTERPRISEPREMIUM' -Because "non-vacuity: $sku must still be on the O365 ladder for this control to bite"
            @($script:fu06Si['ENTERPRISEPREMIUM']) | Should -Not -Contain 'RIGHTSMANAGEMENT'
            @($script:fu06Si[$sku])                | Should -Not -Contain 'RIGHTSMANAGEMENT' -Because "$sku must never grant what its own family lacks"
            # The other three ARE on ENTERPRISEPREMIUM and were already present -- pinned so
            # a future "tidy-up" cannot strip them while chasing the RIGHTSMANAGEMENT rule.
            foreach ($t in @('STREAM', 'FLOW_FREE', 'POWERAPPS_VIRAL')) {
                @($script:fu06Si[$sku]) | Should -Contain $t -Because "$sku -- ENTERPRISEPREMIUM bundles $t"
            }
        }
    }

    It 'PARKED: SPE_E3_RPA1 stays ROWLESS pending the owner decision recorded as FU-24' {
        # A Learn-verified row (SPE_E3 minus ATP_ENTERPRISE) was built and then PULLED from
        # this PR by its independent verifier: the row's real blast radius is not 070 but
        # the CO-HELD SURVIVOR role -- Test-ComplianceTokenSurvives / Get-CpcPrereqSurvivors
        # / Test-SkuGrantsMailbox read suiteIncludes generically, so the row lets an
        # unattended RPA licence (contractually scoped to a single OSE for robotic process
        # automation) release another seat's compliance netting and RAISE quoted savings
        # (measured: 260 went EUR 0 -> 76.32 on an SPB+RPA1 fixture).
        # FU-24 CLOSED -- contractually SETTLED 2026-08-29 (expert ruling F7/A4,
        # BUGS/expert-answers-2026-08-29.md; EX-09): the service plans inside an
        # unattended/RPA licence are legally restricted to the bot, so they can NEVER
        # license a human's sign-in -- the suiteIncludes row and alias stay absent
        # PERMANENTLY and must never become survivor/netting credits. This pin makes the
        # settled state DELIBERATE: adding the row now contradicts the ruling and
        # fails here.
        $script:fu06Si.ContainsKey('SPE_E3_RPA1') | Should -BeFalse
        $script:fu06Alias.ContainsKey('SPE_E3_RPA1') | Should -BeFalse -Because 'an alias to SPE_E3 would pull unattended RPA seats into 255/256/270/271''s held-OR-canonical downgrade populations -- their unattended exclusions key on the ''unattended'' SPELLING, which this partnumber does not contain'
    }
}

Describe 'Resolve-SkuCanonicalBase tolerates blank SkuList entries (self-review finding)' {
    BeforeAll {
        Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
        $script:rs2SkuData = & (Get-Module Helpers) { $script:SkuData }
    }

    It 'Does not throw on an empty or null SKU, and returns it unchanged' {
        # A Mandatory [string] param rejects '' and $null at BIND time with a terminating
        # error. ScenarioEngine swallows exceptions thrown inside an Evaluate block, so that
        # would have silently deleted the entire assessment for the user instead of failing
        # loudly -- strictly worse than the miss this helper fixes.
        { Resolve-SkuCanonicalBase -Sku '' -SkuData $script:rs2SkuData } | Should -Not -Throw
        { Resolve-SkuCanonicalBase -Sku $null -SkuData $script:rs2SkuData } | Should -Not -Throw
        Resolve-SkuCanonicalBase -Sku '' -SkuData $script:rs2SkuData | Should -Be ''
        Resolve-SkuCanonicalBase -Sku '   ' -SkuData $script:rs2SkuData | Should -Be '   '
    }

    It 'Survives the exact Where-Object shape the scenarios use over a dirty SkuList' {
        # This is the real call shape in 020-SharedMailbox and 082-FrontlineComplianceBreach.
        $dirty = @('SPE_E3', '', $null, 'Microsoft_365_E3_(no_Teams)')
        # Assigned OUTSIDE a Should -Not -Throw scriptblock on purpose: that scriptblock has
        # its own scope, so an assignment inside it never reaches the enclosing $matched and
        # the count assertion below would silently read $null (it did, on the first draft).
        # A throw here fails the test just as loudly.
        $matched = @($dirty | Where-Object {
            (Resolve-SkuCanonicalBase -Sku $_ -SkuData $script:rs2SkuData) -match '^(SPE_E)'
        })
        # Both the canonical and the variant spelling still resolve; the blanks drop out.
        $matched.Count | Should -Be 2
        $matched | Should -Contain 'SPE_E3'
        $matched | Should -Contain 'Microsoft_365_E3_(no_Teams)'
    }
}

Describe 'Test-SkuBundlesCpcPrereq (shared Cloud PC prerequisite read for 255/256/265)' {
    # 150-CloudPcUtilization.ps1:52-57 defines the Windows 365 Enterprise prerequisites as
    # Intune + Entra ID P1 (+ Windows Enterprise). For a DOWNGRADE scenario the discriminating
    # question is narrower: does the HELD source suite supply those prerequisites itself? If it
    # does, moving the user to a target that lacks them breaks their Cloud PC, and the downgrade
    # must be blocked with a Savings=0 review card. Two scenarios need the identical read, so it
    # lives here rather than as two private copies (the Test-SkuClaimedByPrior drift lesson).
    BeforeAll {
        Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
        $script:cpcSkuData = & (Get-Module Helpers) { $script:SkuData }

        # BF-135 (catalogue fill-in): every real alias spelling now carries its own
        # suiteIncludes row, so the canonical fallback can no longer be exercised from live
        # catalogue data. It is still the load-bearing branch for any spelling that lands in
        # planCapabilityAliases before it lands in suiteIncludes, so the two fallback cases
        # below run against a CLONED catalogue carrying synthetic alias keys with no rows of
        # their own (PR #171 pattern). The clone copies the alias map it mutates and shares
        # every other sub-hashtable read-only -- the shared fixture is never modified.
        function script:New-CpcRowlessSkuData {
            $copy = @{}
            foreach ($k in $script:cpcSkuData.Keys) { $copy[$k] = $script:cpcSkuData[$k] }
            $aliases = @{}
            foreach ($k in $script:cpcSkuData.PlanCapabilityAliases.Keys) {
                $aliases[$k] = $script:cpcSkuData.PlanCapabilityAliases[$k]
            }
            # Two synthetic spellings: one aliasing to a base that DOES bundle the
            # prerequisites, one to a base that does NOT. Neither gets a suiteIncludes row.
            $aliases['LOA_SYNTHETIC_E3_VARIANT_NO_ROW'] = 'SPE_E3'
            $aliases['LOA_SYNTHETIC_E1_VARIANT_NO_ROW'] = 'STANDARDPACK'
            $copy.PlanCapabilityAliases = $aliases
            return $copy
        }
    }

    It 'SPE_E3 bundles Intune and Entra ID P1 in its own entry -- downgrading off it strips Cloud PC prerequisites' {
        Test-SkuBundlesCpcPrereq -Sku 'SPE_E3' -SkuData $script:cpcSkuData | Should -BeTrue
    }

    It 'MICROSOFT365_E3 carries both tokens in its OWN suiteIncludes entry -- no alias hop needed to prove it' {
        # Verified directly against M365SkuData.json: the modern M365 E3 spelling has its own
        # suiteIncludes entry carrying INTUNE_A and AAD_PREMIUM, so the held-first read settles
        # it and the canonical fallback never runs for this SKU.
        Test-SkuBundlesCpcPrereq -Sku 'MICROSOFT365_E3' -SkuData $script:cpcSkuData | Should -BeTrue
    }

    It 'ENTERPRISEPACK (Office 365 E3) bundles neither -- the user sources prerequisites elsewhere, so a downgrade strips nothing' {
        Test-SkuBundlesCpcPrereq -Sku 'ENTERPRISEPACK' -SkuData $script:cpcSkuData | Should -BeFalse
    }

    It 'Office_365_E3_(no_Teams) has its OWN entry carrying neither token -- the no-Teams O365 E3 variant behaves like ENTERPRISEPACK' {
        # Spelling verified against M365SkuData.json suiteIncludes, not assumed from the brief.
        Test-SkuBundlesCpcPrereq -Sku 'Office_365_E3_(no_Teams)' -SkuData $script:cpcSkuData | Should -BeFalse
    }

    It 'SPB (Business Premium) bundles Intune + Entra ID P1, so it is a Cloud PC prerequisite source too' {
        Test-SkuBundlesCpcPrereq -Sku 'SPB' -SkuData $script:cpcSkuData | Should -BeTrue
    }

    It 'The HUB M3 spelling reads TRUE off its OWN suiteIncludes row (BF-135 filled it in; the answer is unchanged)' {
        # Verified: 'O365_w/o Teams Bundle_M3_(500_seats_min)_HUB' (spaces inside "w/o Teams
        # Bundle", underscores elsewhere) used to be a planCapabilityAliases key with no
        # suiteIncludes entry, so this read came through the canonical fallback to SPE_E3.
        # BF-135 gave it a real row (SPE_E3's minus the Teams client plans) because
        # UserContext's EffectiveSkuSet expansion is held-spelling-only and could not use the
        # fallback at all. The row carries INTUNE_A and AAD_PREMIUM, so the answer is the same
        # -- now established held-first. The fallback itself is exercised synthetically below.
        $script:cpcSkuData.SuiteIncludes.ContainsKey('O365_w/o Teams Bundle_M3_(500_seats_min)_HUB') |
            Should -BeTrue -Because 'BF-135 filled this row in; a removal must fail here, not silently re-route through the hop'
        Test-SkuBundlesCpcPrereq -Sku 'O365_w/o Teams Bundle_M3_(500_seats_min)_HUB' -SkuData $script:cpcSkuData |
            Should -BeTrue
    }

    It 'Office_365_E1_(no_Teams) reads FALSE off its OWN row -- an E1 bundle supplies no Cloud PC prerequisite' {
        # Also filled in by BF-135 (STANDARDPACK's row minus the Teams client plans =
        # Exchange + SharePoint + Skype only), so this is now a held-first read. It stays
        # here as the real-catalogue negative: the answer must not drift when the row moves.
        $script:cpcSkuData.SuiteIncludes.ContainsKey('Office_365_E1_(no_Teams)') |
            Should -BeTrue -Because 'BF-135 filled this row in'
        Test-SkuBundlesCpcPrereq -Sku 'Office_365_E1_(no_Teams)' -SkuData $script:cpcSkuData | Should -BeFalse
    }

    It 'SYNTHETIC: a spelling with no row of its own reads TRUE through the CANONICAL FALLBACK to SPE_E3' {
        # The positive half of the fallback. On its own it cannot prove the hop runs -- the
        # fail-closed default for an unknown SKU is $true too -- which is what the negative
        # case below is for.
        $sd = New-CpcRowlessSkuData
        $sd.SuiteIncludes.ContainsKey('LOA_SYNTHETIC_E3_VARIANT_NO_ROW') | Should -BeFalse -Because 'non-vacuity: the whole point is a spelling with no row'
        (Resolve-SkuCanonicalBase -Sku 'LOA_SYNTHETIC_E3_VARIANT_NO_ROW' -SkuData $sd) | Should -Be 'SPE_E3'
        Test-SkuBundlesCpcPrereq -Sku 'LOA_SYNTHETIC_E3_VARIANT_NO_ROW' -SkuData $sd | Should -BeTrue
    }

    It 'SYNTHETIC: a row-less spelling aliasing to STANDARDPACK reads FALSE -- proves the fallback actually runs' {
        # THE discriminating case for the fallback, kept alive after BF-135 filled in every
        # real row-less spelling. A base that bundles the prerequisites would be masked by the
        # fail-closed default ($true either way); STANDARDPACK carries neither token, so
        # deleting the hop flips this answer from $false to $true.
        $sd = New-CpcRowlessSkuData
        $sd.SuiteIncludes.ContainsKey('LOA_SYNTHETIC_E1_VARIANT_NO_ROW') | Should -BeFalse -Because 'non-vacuity: the whole point is a spelling with no row'
        (Resolve-SkuCanonicalBase -Sku 'LOA_SYNTHETIC_E1_VARIANT_NO_ROW' -SkuData $sd) | Should -Be 'STANDARDPACK'
        @($sd.SuiteIncludes['STANDARDPACK']) | Should -Not -Contain 'INTUNE_A' -Because 'non-vacuity: the canonical must genuinely lack the tokens'
        Test-SkuBundlesCpcPrereq -Sku 'LOA_SYNTHETIC_E1_VARIANT_NO_ROW' -SkuData $sd | Should -BeFalse
    }

    It 'An unknown SKU fails CLOSED to $true -- "no catalogue entry" must never read as "bundles nothing"' {
        # Consumers use $true to BLOCK a money-bearing downgrade behind a Savings=0 review card.
        # $true is therefore the safe direction: the worst case is a card asking a human to check.
        Test-SkuBundlesCpcPrereq -Sku 'TOTALLY_UNKNOWN_SKU_XYZ' -SkuData $script:cpcSkuData | Should -BeTrue
    }

    It 'A blank or null SKU fails closed to $true and MUST NOT THROW (ScenarioEngine swallows Evaluate exceptions)' {
        # The PR #146 landmine: a [Parameter(Mandatory)] [string] REJECTS '' and $null at bind
        # time with a terminating error, and ScenarioEngine swallows anything thrown inside an
        # Evaluate block -- so one blank SkuList entry would silently delete the user's WHOLE
        # assessment instead of failing loudly. Mirrors Resolve-SkuCanonicalBase's param shape.
        { Test-SkuBundlesCpcPrereq -Sku '' -SkuData $script:cpcSkuData } | Should -Not -Throw
        { Test-SkuBundlesCpcPrereq -Sku $null -SkuData $script:cpcSkuData } | Should -Not -Throw
        { Test-SkuBundlesCpcPrereq -Sku '   ' -SkuData $script:cpcSkuData } | Should -Not -Throw
        Test-SkuBundlesCpcPrereq -Sku '' -SkuData $script:cpcSkuData | Should -BeTrue
        Test-SkuBundlesCpcPrereq -Sku $null -SkuData $script:cpcSkuData | Should -BeTrue
        Test-SkuBundlesCpcPrereq -Sku '   ' -SkuData $script:cpcSkuData | Should -BeTrue
    }

    It 'A null or shapeless SkuData fails closed to $true rather than throwing' {
        { Test-SkuBundlesCpcPrereq -Sku 'SPE_E3' -SkuData $null } | Should -Not -Throw
        Test-SkuBundlesCpcPrereq -Sku 'SPE_E3' -SkuData $null | Should -BeTrue
        Test-SkuBundlesCpcPrereq -Sku 'SPE_E3' -SkuData @{} | Should -BeTrue
        Test-SkuBundlesCpcPrereq -Sku 'SPE_E3' -SkuData @{ SuiteIncludes = $null } | Should -BeTrue
    }

    It 'MECHANISM: the HELD spelling wins over its canonical when the two disagree' {
        # Deliberately SYNTHETIC SkuData, not the real catalogue -- this pins ORDERING, which
        # is a mechanism, not a catalogue fact (the house "real catalogue" rule governs the
        # latter). It has to be synthetic because no real SKU currently disagrees with its
        # canonical on these two tokens; the drift guard below is what watches for that.
        # The ordering matters because spellings sharing a canonical base do NOT necessarily
        # share its bundle -- M365EDU_A3_* alias to SPE_E3 yet omit ATP_ENTERPRISE, the
        # documented PR #153 case. Reading the canonical first would answer for the wrong SKU.
        $synth = @{
            SuiteIncludes = @{
                'HELD_SPELLING'   = @('EXCHANGE_S_ENTERPRISE')          # no prerequisites
                'CANONICAL_BASE'  = @('INTUNE_A', 'AAD_PREMIUM')        # both prerequisites
            }
            PlanCapabilityAliases = @{ 'HELD_SPELLING' = 'CANONICAL_BASE' }
        }
        Test-SkuBundlesCpcPrereq -Sku 'HELD_SPELLING' -SkuData $synth |
            Should -BeFalse -Because 'the held spelling has its own entry, so the canonical must never be consulted'
        # Mirror direction, so the assertion above cannot pass by always returning $false.
        $synthMirror = @{
            SuiteIncludes = @{
                'HELD_SPELLING'  = @('INTUNE_A')
                'CANONICAL_BASE' = @('EXCHANGE_S_ENTERPRISE')
            }
            PlanCapabilityAliases = @{ 'HELD_SPELLING' = 'CANONICAL_BASE' }
        }
        Test-SkuBundlesCpcPrereq -Sku 'HELD_SPELLING' -SkuData $synthMirror | Should -BeTrue
    }

    It 'DRIFT GUARD: no catalogue SKU currently disagrees with its canonical on these two tokens' {
        # Today held-first and canonical-first would return the same answer for every real SKU,
        # so the ordering is behaviourally unfalsifiable on real data (the mechanism test above
        # is synthetic for exactly that reason). If a future M365SkuData.json edit introduces a
        # spelling whose own entry disagrees with its base -- the way EDU A3 already does for
        # ATP_ENTERPRISE -- this fires, so whoever makes that edit has to confirm deliberately
        # that held-first still gives the right answer for a Cloud PC guard.
        $si = $script:cpcSkuData.SuiteIncludes
        $al = $script:cpcSkuData.PlanCapabilityAliases
        $al | Should -Not -BeNullOrEmpty -Because 'a vacuous pass would hide the drift this guards'
        # Token list mirrors the helper's $cpcPrereqPlans -- keep the three in lockstep
        # (AAD_PREMIUM_P2 joined in PR #158; verified it introduces no new disagreement).
        $hasPrereq = {
            param($n)
            if (-not $si.ContainsKey($n)) { return $null }
            [bool](($si[$n] -contains 'INTUNE_A') -or ($si[$n] -contains 'AAD_PREMIUM') -or
                   ($si[$n] -contains 'AAD_PREMIUM_P2'))
        }
        $checked = 0
        $disagree = @()
        foreach ($alias in $al.Keys) {
            $held = & $hasPrereq $alias
            if ($null -eq $held) { continue }   # entry-less spellings take the fallback by design
            $canon = & $hasPrereq ([string]$al[$alias])
            if ($null -eq $canon) { continue }
            $checked++
            if ($held -ne $canon) { $disagree += "$alias (held=$held) -> $($al[$alias]) (canonical=$canon)" }
        }
        $checked | Should -BeGreaterThan 0 -Because 'a zero-comparison guard would pass vacuously'
        $disagree.Count | Should -Be 0 -Because "held-first now changes the answer for: $($disagree -join '; ')"
    }

    It 'Reads EVERY token independently -- an Intune-only suite and an Entra-P1-only suite each qualify' {
        # Real catalogue entries chosen because they carry exactly ONE of the tokens, so
        # neither token read can be deleted or mistyped without a test going red. MEETING_ROOM
        # (Teams Rooms Pro) carries INTUNE_A and no AAD_PREMIUM; ENTRA_SUITE is the mirror.
        Test-SkuBundlesCpcPrereq -Sku 'MEETING_ROOM' -SkuData $script:cpcSkuData | Should -BeTrue
        Test-SkuBundlesCpcPrereq -Sku 'ENTRA_SUITE'  -SkuData $script:cpcSkuData | Should -BeTrue
    }

    It 'MECHANISM: an entry carrying ONLY AAD_PREMIUM_P2 qualifies -- Entra ID P2 is a superset of P1' {
        # cubic PR #158 finding 2: the token list omitted AAD_PREMIUM_P2 while
        # 150-CloudPcUtilization.ps1:53 -- the read this helper exists to stay in lockstep
        # with -- checks BOTH AAD_PREMIUM and AAD_PREMIUM_P2. A suite bundling only P2 still
        # supplies the Entra prerequisite, so downgrading off it still strips it.
        #
        # SYNTHETIC because the answer must be pinned on the TOKEN, not on a catalogue entry
        # that happens to carry INTUNE_A as well: every P2-bearing spelling in 255/256/265's
        # actual source lists (E3Suites / exoOnlySuites / the SPE_F1 family) also carries
        # INTUNE_A or AAD_PREMIUM, so a real-catalogue trigger case would pass with the token
        # deleted again. The five real P2-only entries verified in M365SkuData.json --
        # DEFENDER_SUITE_FLW, IDENTITY_THREAT_PROTECTION, M365_DEFENDER_SUITE_BUSINESS,
        # SPE_F5_SEC, SPE_F5_SECCOMP -- are security ADD-ONS, none of them a downgrade source,
        # so this mechanism test carries the pin. (They do matter on the survivor side, where
        # a co-held add-on can keep the Entra leg alive -- see Get-CpcPrereqSurvivors.)
        $synthP2 = @{
            SuiteIncludes = @{ 'P2_ONLY_SUITE' = @('AAD_PREMIUM_P2', 'EXCHANGE_S_ENTERPRISE') }
            PlanCapabilityAliases = @{}
        }
        Test-SkuBundlesCpcPrereq -Sku 'P2_ONLY_SUITE' -SkuData $synthP2 |
            Should -BeTrue -Because 'Entra ID P2 satisfies the Cloud PC Entra prerequisite exactly as P1 does'
        # Mirror direction, so the assertion above cannot pass by always returning $true --
        # the same entry shape without any prerequisite token must read $false.
        $synthNone = @{
            SuiteIncludes = @{ 'P2_ONLY_SUITE' = @('EXCHANGE_S_ENTERPRISE') }
            PlanCapabilityAliases = @{}
        }
        Test-SkuBundlesCpcPrereq -Sku 'P2_ONLY_SUITE' -SkuData $synthNone | Should -BeFalse
    }

    It 'REAL CATALOGUE: IDENTITY_THREAT_PROTECTION (Entra P2 only, no Intune/P1) reads TRUE' {
        # Verified against M365SkuData.json: this entry carries AAD_PREMIUM_P2 and neither
        # INTUNE_A nor AAD_PREMIUM. Not a downgrade source itself, but it proves the token is
        # read off real data and not only off a synthetic fixture.
        $entry = $script:cpcSkuData.SuiteIncludes['IDENTITY_THREAT_PROTECTION']
        $entry | Should -Contain 'AAD_PREMIUM_P2' -Because 'a vacuous pass would hide a catalogue change'
        $entry | Should -Not -Contain 'INTUNE_A'
        $entry | Should -Not -Contain 'AAD_PREMIUM'
        Test-SkuBundlesCpcPrereq -Sku 'IDENTITY_THREAT_PROTECTION' -SkuData $script:cpcSkuData | Should -BeTrue
    }

    It 'NON-VACUITY: the loaded catalogue really carries the tokens these cases assert on' {
        # Positive control (PR #152 idiom): if Initialize-SkuData silently loaded nothing, every
        # membership test above would fail closed to $true and the ENTERPRISEPACK/Office_365_E3
        # cases would be the only thing standing -- assert the underlying data directly so a
        # broken load cannot green-wash the outcome cases.
        $si = $script:cpcSkuData.SuiteIncludes
        $si | Should -Not -BeNullOrEmpty -Because 'a vacuous pass would hide a broken catalogue load'
        $si.ContainsKey('SPE_E3') | Should -BeTrue
        $si['SPE_E3'] | Should -Contain 'INTUNE_A'
        $si['SPE_E3'] | Should -Contain 'AAD_PREMIUM'
        $si.ContainsKey('ENTERPRISEPACK') | Should -BeTrue
        $si['ENTERPRISEPACK'] | Should -Not -Contain 'INTUNE_A'
        $si['ENTERPRISEPACK'] | Should -Not -Contain 'AAD_PREMIUM'
        # BF-135: the two spellings that used to anchor the fallback cases now have their own
        # rows, so the fallback is pinned synthetically instead (see the two SYNTHETIC cases
        # above). What is pinned here is that their rows really carry what the held-first read
        # now settles the answer on -- otherwise those cases would pass for the wrong reason.
        $si.ContainsKey('O365_w/o Teams Bundle_M3_(500_seats_min)_HUB') | Should -BeTrue
        $si['O365_w/o Teams Bundle_M3_(500_seats_min)_HUB'] | Should -Contain 'INTUNE_A'
        $si['O365_w/o Teams Bundle_M3_(500_seats_min)_HUB'] | Should -Contain 'AAD_PREMIUM'
        $si.ContainsKey('Office_365_E1_(no_Teams)') | Should -BeTrue
        $si['Office_365_E1_(no_Teams)'] | Should -Not -Contain 'INTUNE_A'
        $si['Office_365_E1_(no_Teams)'] | Should -Not -Contain 'AAD_PREMIUM'
        $script:cpcSkuData.PlanCapabilityAliases['Office_365_E1_(no_Teams)'] | Should -Be 'STANDARDPACK'
    }

    It 'Is exported from the module (consumers are separate scenario files)' {
        (Get-Command -Module Helpers -Name 'Test-SkuBundlesCpcPrereq' -ErrorAction SilentlyContinue) |
            Should -Not -BeNullOrEmpty
    }
}

Describe 'Test-SkuEntitlesWindowsEnterprise (the Windows leg of the Cloud PC prerequisites)' {
    # Hoisted verbatim from 150-CloudPcUtilization.ps1's inline $winEntSuiteRx fallback so the
    # survivor probe and the downgrade scenarios read the SAME list 150 does. No suiteIncludes
    # entry in M365SkuData.json carries a WIN10_* token (verified: the only WIN* token anywhere
    # in suiteIncludes is WIN_DEF_ATP, which is Defender for Endpoint, not the Windows OS
    # entitlement), which is exactly why this leg is a SKU-name test rather than a bundle read.
    BeforeAll {
        Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
        $script:winEntSkuData = & (Get-Module Helpers) { $script:SkuData }
        $script:cpc150Path = "$PSScriptRoot\..\scenarios\150-CloudPcUtilization.ps1"
    }

    It 'SPE_E3 entitles Windows 10/11 Enterprise (direct match on the held spelling)' {
        Test-SkuEntitlesWindowsEnterprise -Sku 'SPE_E3' -SkuData $script:winEntSkuData | Should -BeTrue
    }

    It 'MICROSOFT365_E3 entitles it through the CANONICAL hop -- the case BF-058 was about' {
        # THE discriminating case for the alias fallback: the modern spelling does not match
        # the pattern on its own, so deleting the canonical leg flips this to $false and
        # re-opens BF-058 (an M365 E3 Cloud PC holder told Windows Enterprise was missing).
        'MICROSOFT365_E3' | Should -Not -Match '^(SPE_E[35]|SPE_F1|SPB)' -Because 'the raw spelling must NOT match directly, or this test proves nothing about the hop'
        Test-SkuEntitlesWindowsEnterprise -Sku 'MICROSOFT365_E3' -SkuData $script:winEntSkuData | Should -BeTrue
    }

    It 'SPB (Microsoft 365 Business Premium) entitles it -- Microsoft lists it as a Windows 365 prerequisite source' {
        # DELIBERATE, and it survived review: M365SkuData.json's SPB.planCapabilities
        # .WindowsEnterprise is FALSE (Business Premium ships Windows *Business*, the OS-edition
        # fact), but Microsoft's own Windows 365 licensing pages are the governing licensing
        # fact here -- learn.microsoft.com/windows-365/enterprise/windows-365-flex-license and
        # .../windows-365-reserve-license both state the Windows Enterprise + Intune + Entra ID
        # P1 prerequisite licenses are "included in: Microsoft 365 E3, E5, F3, A3, A5, Business
        # Premium, and Microsoft 365 Education Student Use Benefit subscriptions" -- exactly the
        # list this pattern encodes, down to M365EDU_A5_STUUSEBNFT. Verified 2026-08-17.
        # Removing SPB from the pattern would tell a Business Premium Cloud PC holder their
        # prerequisites are missing, and would make a downgrade off SPB look Windows-safe.
        Test-SkuEntitlesWindowsEnterprise -Sku 'SPB' -SkuData $script:winEntSkuData | Should -BeTrue
        # The no-Teams Business Premium spelling matches on its own prefix, no hop required.
        Test-SkuEntitlesWindowsEnterprise -Sku 'Microsoft_365_Business_Premium_(no_Teams)' -SkuData $script:winEntSkuData |
            Should -BeTrue
    }

    It 'BF-089 REFUTATION AS AN INVARIANT: both Business Premium spellings carry all three Cloud PC prerequisites' {
        # BF-089 claimed 190-Arbitrage's E3 -> Business Premium path unbinds a Cloud PC, and
        # was REFUTED: Microsoft's Windows 365 prerequisite-inclusion list names Business
        # Premium (see the SPB test above, and Test-SkuEntitlesWindowsEnterprise's own
        # docstring), and both BP targets bundle Intune and Entra ID P1 outright. So 190
        # deliberately carries NO Cloud PC guard on that branch -- the swap keeps every leg.
        #
        # This is that refutation written as an executable invariant rather than left in a
        # tracker note. The three legs are exactly the three Get-CpcPrereqSurvivors reports on,
        # read off the REAL catalogue. If a future spelling drift breaks any leg, 190's
        # E3 -> BP branch needs a Cloud PC disposition decision (a Savings=0/Review card, the
        # 255/256/265 shape) -- what it must never do is drift into silently proposing a swap
        # that strips a prerequisite.
        foreach ($sku in @('SPB', 'Microsoft_365_Business_Premium_(no_Teams)')) {
            Test-SkuEntitlesWindowsEnterprise -Sku $sku -SkuData $script:winEntSkuData |
                Should -BeTrue -Because "$sku is on Microsoft's Windows 365 prerequisite-inclusion list"
            $inc = $script:winEntSkuData.SuiteIncludes[$sku]
            $inc | Should -Not -BeNullOrEmpty -Because "an absent bundle row would green-wash both membership assertions for $sku"
            $inc | Should -Contain 'INTUNE_A' -Because "$sku must supply the Intune leg after an E3 -> BP swap"
            $inc | Should -Contain 'AAD_PREMIUM' -Because "$sku must supply the Entra ID P1 leg after an E3 -> BP swap"
        }
    }

    It 'SPE_F1 (Microsoft 365 F3) and the EDU A3/A5 spellings are on the same Microsoft list' {
        foreach ($sku in @('SPE_F1', 'M365EDU_A3_FACULTY', 'M365EDU_A5_STUDENT', 'M365EDU_A5_STUUSEBNFT')) {
            Test-SkuEntitlesWindowsEnterprise -Sku $sku -SkuData $script:winEntSkuData |
                Should -BeTrue -Because "$sku is one of the subscriptions Microsoft names as including the prerequisite licenses"
        }
    }

    It 'ENTERPRISEPACK (Office 365 E3) does NOT entitle it -- an O365-family holder sources Windows elsewhere' {
        Test-SkuEntitlesWindowsEnterprise -Sku 'ENTERPRISEPACK' -SkuData $script:winEntSkuData | Should -BeFalse
        Test-SkuEntitlesWindowsEnterprise -Sku 'STANDARDPACK' -SkuData $script:winEntSkuData | Should -BeFalse
        Test-SkuEntitlesWindowsEnterprise -Sku 'DESKLESSPACK' -SkuData $script:winEntSkuData | Should -BeFalse
    }

    It 'DELIBERATE ASYMMETRY: an unknown SKU reads FALSE here while Test-SkuBundlesCpcPrereq reads TRUE' {
        # The two helpers answer questions consumed in OPPOSITE directions, so their unknown
        # defaults are opposite by design. Test-SkuBundlesCpcPrereq fails CLOSED to $true
        # because $true BLOCKS a money-bearing downgrade behind a review card. This one answers
        # a POSITIVE entitlement question read in the SURVIVOR direction, where $true UNBLOCKS
        # a downgrade -- so "unknown" must never count as a survivor.
        Test-SkuEntitlesWindowsEnterprise -Sku 'TOTALLY_UNKNOWN_SKU_XYZ' -SkuData $script:winEntSkuData | Should -BeFalse
        Test-SkuBundlesCpcPrereq -Sku 'TOTALLY_UNKNOWN_SKU_XYZ' -SkuData $script:winEntSkuData | Should -BeTrue
    }

    It 'A blank or null SKU reads FALSE and MUST NOT THROW (ScenarioEngine swallows Evaluate exceptions)' {
        { Test-SkuEntitlesWindowsEnterprise -Sku '' -SkuData $script:winEntSkuData } | Should -Not -Throw
        { Test-SkuEntitlesWindowsEnterprise -Sku $null -SkuData $script:winEntSkuData } | Should -Not -Throw
        { Test-SkuEntitlesWindowsEnterprise -Sku '   ' -SkuData $script:winEntSkuData } | Should -Not -Throw
        Test-SkuEntitlesWindowsEnterprise -Sku '' -SkuData $script:winEntSkuData | Should -BeFalse
        Test-SkuEntitlesWindowsEnterprise -Sku $null -SkuData $script:winEntSkuData | Should -BeFalse
        Test-SkuEntitlesWindowsEnterprise -Sku '   ' -SkuData $script:winEntSkuData | Should -BeFalse
    }

    It 'A null SkuData does not throw: the direct match still works, only the canonical hop is lost' {
        { Test-SkuEntitlesWindowsEnterprise -Sku 'SPE_E3' -SkuData $null } | Should -Not -Throw
        Test-SkuEntitlesWindowsEnterprise -Sku 'SPE_E3' -SkuData $null | Should -BeTrue
        Test-SkuEntitlesWindowsEnterprise -Sku 'MICROSOFT365_E3' -SkuData $null |
            Should -BeFalse -Because 'without the alias map there is nothing to resolve the modern spelling with'
    }

    It 'LOCKSTEP: 150-CloudPcUtilization calls the shared helper and re-inlines no copy of the pattern' {
        # The drift class this hoist exists to prevent: 150, the survivor probe and the three
        # downgrade scenarios must all answer "does this SKU entitle Windows Enterprise" the
        # same way. Non-vacuity first -- a mistyped path would make every -Not -Match pass.
        $raw = Get-Content -LiteralPath $script:cpc150Path -Raw
        $raw | Should -Not -BeNullOrEmpty -Because 'a bad path would green-wash every assertion below'
        # The CALL form, not the bare name: 150's own comment mentions the helper, so a
        # name-only assertion would keep passing after the call itself was re-inlined.
        $raw | Should -Match 'Test-SkuEntitlesWindowsEnterprise -Sku \$_ -SkuData' -Because '150 must CALL the shared helper, not merely reference it in prose'
        $raw | Should -Not -Match 'SPE_E\[35\]' -Because '150 must not carry its own copy of the Windows-entitlement alternation'
        $raw | Should -Not -Match 'winEntSuiteRx' -Because 'the hoisted variable must be gone, not merely unused'
        $raw | Should -Not -Match 'M365EDU_A\[35\]' -Because 'the EDU half of the alternation must be gone too'
    }

    It 'Is exported from the module (consumers are separate scenario files)' {
        (Get-Command -Module Helpers -Name 'Test-SkuEntitlesWindowsEnterprise' -ErrorAction SilentlyContinue) |
            Should -Not -BeNullOrEmpty
    }
}

Describe 'Get-CpcPrereqSurvivors (do the REMAINING SKUs still supply the Cloud PC prerequisites?)' {
    # cubic PR #158 findings 3/4: 255/256/265 blocked a downgrade whenever the source suite
    # supplied the Cloud PC prerequisites, without asking whether some OTHER held SKU supplies
    # them too. A user holding M365 E3 + EMS + a standalone Windows E3 loses nothing when the
    # E3 goes, so blocking there deletes a valid finding. This probe answers the survivor
    # question per leg; the CALLER decides how many legs it needs (255/256 need all three,
    # 265 only Windows -- see their own comments).
    BeforeAll {
        Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
        $script:survSkuData = & (Get-Module Helpers) { $script:SkuData }
    }

    It 'A co-held EMS keeps the Intune and Entra legs alive, but not Windows' {
        # EMS's own suiteIncludes entry carries INTUNE_A + AAD_PREMIUM and no Windows
        # entitlement (verified in M365SkuData.json) -- the exact shape that makes the
        # three-leg bar in 255/256 necessary rather than a two-leg one.
        $s = Get-CpcPrereqSurvivors -SkuList @('SPE_E3', 'EMS') -RemovedSku 'SPE_E3' -SkuData $script:survSkuData
        $s.Intune  | Should -BeTrue
        $s.Entra   | Should -BeTrue
        $s.Windows | Should -BeFalse -Because 'EMS carries no Windows 10/11 Enterprise entitlement'
    }

    It 'A co-held standalone Windows SKU keeps the Windows leg alive' {
        $s = Get-CpcPrereqSurvivors -SkuList @('SPE_F1', 'WIN10_VDA_E3') -RemovedSku 'SPE_F1' -SkuData $script:survSkuData
        $s.Windows | Should -BeTrue
        $s.Intune  | Should -BeFalse -Because 'a standalone Windows SKU supplies no Intune'
        $s.Entra   | Should -BeFalse
    }

    It 'A co-held second qualifying suite keeps ALL THREE legs alive' {
        $s = Get-CpcPrereqSurvivors -SkuList @('SPE_E3', 'SPB') -RemovedSku 'SPE_E3' -SkuData $script:survSkuData
        $s.Intune  | Should -BeTrue
        $s.Entra   | Should -BeTrue
        $s.Windows | Should -BeTrue
    }

    It 'A co-held Entra-P2-only add-on keeps the Entra leg alive (P2 is a superset of P1)' {
        # Real catalogue: IDENTITY_THREAT_PROTECTION carries AAD_PREMIUM_P2 and neither
        # INTUNE_A nor AAD_PREMIUM -- the survivor-side reason the P2 token matters.
        $s = Get-CpcPrereqSurvivors -SkuList @('SPE_E3', 'IDENTITY_THREAT_PROTECTION') -RemovedSku 'SPE_E3' -SkuData $script:survSkuData
        $s.Entra   | Should -BeTrue
        $s.Intune  | Should -BeFalse
        $s.Windows | Should -BeFalse
    }

    It 'The standalone partnumbers count directly, without any suiteIncludes entry' {
        # INTUNE_A / AAD_PREMIUM / AAD_PREMIUM_P2 are service-plan names that also ship as
        # their own partnumbers; none has a suiteIncludes entry, so the partnumber test is
        # the only thing that can find them.
        (Get-CpcPrereqSurvivors -SkuList @('X', 'INTUNE_A') -RemovedSku 'X' -SkuData $script:survSkuData).Intune | Should -BeTrue
        (Get-CpcPrereqSurvivors -SkuList @('X', 'AAD_PREMIUM') -RemovedSku 'X' -SkuData $script:survSkuData).Entra | Should -BeTrue
        (Get-CpcPrereqSurvivors -SkuList @('X', 'AAD_PREMIUM_P2') -RemovedSku 'X' -SkuData $script:survSkuData).Entra | Should -BeTrue
    }

    It 'FAIL-OPEN PIN: an unknown co-held SKU counts as no survivor at all' {
        # The direction that matters for money: a survivor reading $true UNBLOCKS a downgrade
        # and books real savings, so "we have no catalogue data for this SKU" must never be
        # read as "it supplies the prerequisites". Opposite default from
        # Test-SkuBundlesCpcPrereq, for the same reason its own default is opposite.
        $s = Get-CpcPrereqSurvivors -SkuList @('SPE_E3', 'TOTALLY_UNKNOWN_SKU_XYZ') -RemovedSku 'SPE_E3' -SkuData $script:survSkuData
        $s.Intune  | Should -BeFalse
        $s.Entra   | Should -BeFalse
        $s.Windows | Should -BeFalse
    }

    It 'REMOVED-SKU PIN: the SKU being removed never counts as its own survivor' {
        # SPE_E3 supplies all three legs, so if the removal were not applied this would read
        # true across the board and every guard built on it would silently stop blocking.
        $s = Get-CpcPrereqSurvivors -SkuList @('SPE_E3') -RemovedSku 'SPE_E3' -SkuData $script:survSkuData
        $s.Intune  | Should -BeFalse
        $s.Entra   | Should -BeFalse
        $s.Windows | Should -BeFalse
    }

    It 'Removes exactly ONE occurrence -- a duplicate spelling elsewhere in the list still counts' {
        # A user can hold two seats of the same partnumber; removing the claimed one leaves the
        # other genuinely supplying the prerequisites.
        $s = Get-CpcPrereqSurvivors -SkuList @('SPE_E3', 'SPE_E3') -RemovedSku 'SPE_E3' -SkuData $script:survSkuData
        $s.Intune  | Should -BeTrue
        $s.Entra   | Should -BeTrue
        $s.Windows | Should -BeTrue
    }

    It 'A null, empty or blank-only SkuList reads all-false and MUST NOT THROW' {
        { Get-CpcPrereqSurvivors -SkuList $null -RemovedSku 'SPE_E3' -SkuData $script:survSkuData } | Should -Not -Throw
        { Get-CpcPrereqSurvivors -SkuList @() -RemovedSku 'SPE_E3' -SkuData $script:survSkuData } | Should -Not -Throw
        { Get-CpcPrereqSurvivors -SkuList @('', $null) -RemovedSku '' -SkuData $script:survSkuData } | Should -Not -Throw
        { Get-CpcPrereqSurvivors -SkuList @('SPE_E3') -RemovedSku $null -SkuData $null } | Should -Not -Throw
        $s = Get-CpcPrereqSurvivors -SkuList $null -RemovedSku 'SPE_E3' -SkuData $script:survSkuData
        $s.Intune | Should -BeFalse; $s.Entra | Should -BeFalse; $s.Windows | Should -BeFalse
    }

    It 'Returns all three keys on every path, so a caller can read them without guards' {
        foreach ($probe in @(
            (Get-CpcPrereqSurvivors -SkuList $null -RemovedSku 'X' -SkuData $script:survSkuData),
            (Get-CpcPrereqSurvivors -SkuList @('SPE_E3', 'EMS') -RemovedSku 'SPE_E3' -SkuData $script:survSkuData)
        )) {
            $probe.ContainsKey('Intune')  | Should -BeTrue
            $probe.ContainsKey('Entra')   | Should -BeTrue
            $probe.ContainsKey('Windows') | Should -BeTrue
        }
    }

    It 'NON-VACUITY: the catalogue really carries the entries these cases lean on' {
        $si = $script:survSkuData.SuiteIncludes
        $si | Should -Not -BeNullOrEmpty -Because 'a broken catalogue load would make every leg read false and green-wash the negatives'
        $si['EMS'] | Should -Contain 'INTUNE_A'
        $si['EMS'] | Should -Contain 'AAD_PREMIUM'
        $si['SPB'] | Should -Contain 'INTUNE_A'
        (Get-WindowsStandaloneSkus) | Should -Contain 'WIN10_VDA_E3'
    }

    It 'Is exported from the module (consumers are separate scenario files)' {
        (Get-Command -Module Helpers -Name 'Get-CpcPrereqSurvivors' -ErrorAction SilentlyContinue) |
            Should -Not -BeNullOrEmpty
    }
}

Describe 'Test-ComplianceTokenSurvives (does another held licence still supply the token after the swap?)' {
    # BF-162 / BF-167 conjunct (B). The compliance netting asks "what does this user LOSE by
    # the downgrade" -- which needs BOTH "the source grants it today" (conjunct A, each
    # scenario's own EffectiveSkuSet-intersected row read) and "no OTHER held licence still
    # supplies it afterwards". No scenario asked the second question before this helper; 260
    # therefore netted Entra ID P1 out of a Business Premium seat that draws it from a
    # co-held EMS as well, clamping the whole EUR 76.32/yr card to zero.
    #
    # FAIL DIRECTION IS THE OPPOSITE OF Get-CpcPrereqSurvivors' and deliberately so: there a
    # survivor UNBLOCKS a downgrade, here a survivor RELEASES a netting and RAISES the quoted
    # saving. Both obey the same rule -- "unknown" must never be the value that lets a saving
    # through -- which lands this one on fail-CLOSED $false ("no survivor" -> keep netting ->
    # understate).
    BeforeAll {
        Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
        $script:ctsSkuData = & (Get-Module Helpers) { $script:SkuData }
    }

    It 'A co-held EMS survives an SPB removal and still supplies Entra ID P1' {
        Test-ComplianceTokenSurvives -SkuList @('SPB', 'EMS') -RemovedSku 'SPB' -Token 'AAD_PREMIUM' -SkuData $script:ctsSkuData |
            Should -BeTrue -Because 'EMS carries AAD_PREMIUM in its own suiteIncludes row and is untouched by the Business Premium downgrade'
    }

    It 'HIGHER TIER SATISFIES (cubic PR #188 P2): a standalone Entra ID P2 survivor supplies the AAD_PREMIUM token' {
        # Entra ID P2 supersets P1 (110-ComplianceGaps own Risk-CA rule; Test-SkuBundlesCpcPrereq
        # already counts AAD_PREMIUM_P2 for its Entra leg). Exact-token matching read a kept P2
        # as "no survivor" and netted a P1 replacement the seat does not need.
        Test-ComplianceTokenSurvives -SkuList @('SPB', 'AAD_PREMIUM_P2') -RemovedSku 'SPB' -Token 'AAD_PREMIUM' -SkuData $script:ctsSkuData |
            Should -BeTrue -Because 'Entra ID P2 includes every P1 capability'
    }

    It 'HIGHER TIER SATISFIES: a standalone MDO P2 (THREAT_INTELLIGENCE) survivor supplies the ATP_ENTERPRISE token' {
        Test-ComplianceTokenSurvives -SkuList @('SPB', 'THREAT_INTELLIGENCE') -RemovedSku 'SPB' -Token 'ATP_ENTERPRISE' -SkuData $script:ctsSkuData |
            Should -BeTrue -Because 'Defender for Office 365 Plan 2 includes every Plan 1 capability per Learn'
    }

    It 'HIGHER TIER + DISABLED: a disabled P2 satisfier counts for nobody, and a disabled P1 token alone no longer kills a live P2 survivor' {
        Test-ComplianceTokenSurvives -SkuList @('SPB', 'AAD_PREMIUM_P2') -RemovedSku 'SPB' -Token 'AAD_PREMIUM' -SkuData $script:ctsSkuData -DisabledPlans @('AAD_PREMIUM_P2') |
            Should -BeFalse -Because 'the only satisfier the survivor supplies is switched off'
        Test-ComplianceTokenSurvives -SkuList @('SPB', 'AAD_PREMIUM_P2') -RemovedSku 'SPB' -Token 'AAD_PREMIUM' -SkuData $script:ctsSkuData -DisabledPlans @('AAD_PREMIUM') |
            Should -BeTrue -Because 'the P1 plan being disabled says nothing about the live P2 licence that supersets it'
    }

    It 'A co-held ENTERPRISEPACK survives an SPB removal for MDO but NOT for Entra ID P1' {
        # The asymmetry is a real catalogue fact and is what makes per-token survivorship
        # necessary: Office 365 E3 carries ATP_ENTERPRISE and no AAD_PREMIUM.
        Test-ComplianceTokenSurvives -SkuList @('SPB', 'ENTERPRISEPACK') -RemovedSku 'SPB' -Token 'ATP_ENTERPRISE' -SkuData $script:ctsSkuData |
            Should -BeTrue
        Test-ComplianceTokenSurvives -SkuList @('SPB', 'ENTERPRISEPACK') -RemovedSku 'SPB' -Token 'AAD_PREMIUM' -SkuData $script:ctsSkuData |
            Should -BeFalse
    }

    It 'The standalone partnumber counts directly, with no suiteIncludes row involved' {
        Test-ComplianceTokenSurvives -SkuList @('SPB', 'AAD_PREMIUM') -RemovedSku 'SPB' -Token 'AAD_PREMIUM' -SkuData $script:ctsSkuData |
            Should -BeTrue
    }

    It 'REMOVED-SKU PIN: the SKU under assessment never counts as its own survivor' {
        # SPB's own row carries both tokens, so without the removal every caller would read
        # "a survivor exists" for every Business Premium holder and the netting would vanish
        # tenant-wide -- an OVERSTATEMENT, the direction that actually costs the customer.
        Test-ComplianceTokenSurvives -SkuList @('SPB') -RemovedSku 'SPB' -Token 'AAD_PREMIUM' -SkuData $script:ctsSkuData |
            Should -BeFalse
        Test-ComplianceTokenSurvives -SkuList @('SPB') -RemovedSku 'SPB' -Token 'ATP_ENTERPRISE' -SkuData $script:ctsSkuData |
            Should -BeFalse
    }

    It 'Removes exactly ONE occurrence -- a second seat of the same partnumber genuinely survives' {
        Test-ComplianceTokenSurvives -SkuList @('SPB', 'SPB') -RemovedSku 'SPB' -Token 'AAD_PREMIUM' -SkuData $script:ctsSkuData |
            Should -BeTrue
    }

    It 'FAIL-CLOSED PIN: an unknown co-held SKU is not a survivor' {
        Test-ComplianceTokenSurvives -SkuList @('SPB', 'TOTALLY_UNKNOWN_SKU_XYZ') -RemovedSku 'SPB' -Token 'AAD_PREMIUM' -SkuData $script:ctsSkuData |
            Should -BeFalse -Because 'no catalogue data must never read as "it supplies the token": that would release a netting and OVERSTATE the saving'
        # A missing catalogue altogether is the same answer, not an exception.
        Test-ComplianceTokenSurvives -SkuList @('SPB', 'EMS') -RemovedSku 'SPB' -Token 'AAD_PREMIUM' -SkuData $null |
            Should -BeFalse
        Test-ComplianceTokenSurvives -SkuList @('SPB', 'EMS') -RemovedSku 'SPB' -Token '' -SkuData $script:ctsSkuData |
            Should -BeFalse
    }

    It 'An admin-DISABLED plan on the surviving licence is not a survivor' {
        # UserDisabledPlansMap is a FLAT per-user set with no per-SKU attribution (070:168), so
        # a disabled token means "as far as this audit can tell the user has this capability
        # from no held licence" -- and the conservative read is the one that keeps the netting.
        # Deliberately stricter than UserContext's EffectiveSkuSet expansion, which filters only
        # the expanded plans and always seeds the partnumber itself.
        Test-ComplianceTokenSurvives -SkuList @('SPB', 'EMS') -RemovedSku 'SPB' -Token 'AAD_PREMIUM' -SkuData $script:ctsSkuData -DisabledPlans @('AAD_PREMIUM') |
            Should -BeFalse
        # ... and an unrelated disabled plan changes nothing.
        Test-ComplianceTokenSurvives -SkuList @('SPB', 'EMS') -RemovedSku 'SPB' -Token 'AAD_PREMIUM' -SkuData $script:ctsSkuData -DisabledPlans @('INTUNE_A') |
            Should -BeTrue
        # The standalone-partnumber path obeys the same filter.
        Test-ComplianceTokenSurvives -SkuList @('SPB', 'AAD_PREMIUM') -RemovedSku 'SPB' -Token 'AAD_PREMIUM' -SkuData $script:ctsSkuData -DisabledPlans @('AAD_PREMIUM') |
            Should -BeFalse
    }

    It 'A rowless co-held spelling falls back to its canonical family row (held-first, PR #153 rule d)' {
        # Counterfactual catalogue: drop EMS's own row so only the alias hop can answer. The
        # real catalogue gives EMS a row, so this shape cannot be reached with it.
        $si = @{}
        foreach ($k in $script:ctsSkuData.SuiteIncludes.Keys) { if ($k -ne 'EMS') { $si[$k] = $script:ctsSkuData.SuiteIncludes[$k] } }
        $clone = @{}
        foreach ($k in $script:ctsSkuData.Keys) { $clone[$k] = $script:ctsSkuData[$k] }
        $clone['SuiteIncludes'] = $si
        $clone['PlanCapabilityAliases'] = @{ 'EMS_SOME_FUTURE_EEA_SPELLING' = 'EMS' }
        # Non-vacuity: with EMS's row gone the direct read genuinely cannot answer.
        $si.ContainsKey('EMS') | Should -BeFalse
        Test-ComplianceTokenSurvives -SkuList @('SPB', 'EMS_SOME_FUTURE_EEA_SPELLING') -RemovedSku 'SPB' -Token 'AAD_PREMIUM' -SkuData $clone |
            Should -BeFalse -Because 'the canonical target row was dropped too, so nothing is knowable'
        # Restore EMS's row: the alias hop now resolves the rowless spelling to it.
        $si['EMS'] = $script:ctsSkuData.SuiteIncludes['EMS']
        Test-ComplianceTokenSurvives -SkuList @('SPB', 'EMS_SOME_FUTURE_EEA_SPELLING') -RemovedSku 'SPB' -Token 'AAD_PREMIUM' -SkuData $clone |
            Should -BeTrue
    }

    It 'A null, empty or blank SkuList reads false and MUST NOT THROW (ScenarioEngine swallows Evaluate exceptions)' {
        { Test-ComplianceTokenSurvives -SkuList $null -RemovedSku 'SPB' -Token 'AAD_PREMIUM' -SkuData $script:ctsSkuData } | Should -Not -Throw
        { Test-ComplianceTokenSurvives -SkuList @() -RemovedSku 'SPB' -Token 'AAD_PREMIUM' -SkuData $script:ctsSkuData } | Should -Not -Throw
        { Test-ComplianceTokenSurvives -SkuList @('', $null) -RemovedSku '' -Token 'AAD_PREMIUM' -SkuData $script:ctsSkuData } | Should -Not -Throw
        { Test-ComplianceTokenSurvives -SkuList @('SPB', 'EMS') -RemovedSku $null -Token $null -SkuData $null -DisabledPlans $null } | Should -Not -Throw
        Test-ComplianceTokenSurvives -SkuList $null -RemovedSku 'SPB' -Token 'AAD_PREMIUM' -SkuData $script:ctsSkuData | Should -BeFalse
    }

    It 'NON-VACUITY: the catalogue really carries the rows these cases lean on' {
        $si = $script:ctsSkuData.SuiteIncludes
        $si | Should -Not -BeNullOrEmpty
        $si['SPB'] | Should -Contain 'AAD_PREMIUM'
        $si['SPB'] | Should -Contain 'ATP_ENTERPRISE'
        $si['EMS'] | Should -Contain 'AAD_PREMIUM'
        $si['ENTERPRISEPACK'] | Should -Contain 'ATP_ENTERPRISE'
        $si['ENTERPRISEPACK'] | Should -Not -Contain 'AAD_PREMIUM'
    }

    It 'Is exported from the module (consumers are separate scenario files)' {
        (Get-Command -Module Helpers -Name 'Test-ComplianceTokenSurvives' -ErrorAction SilentlyContinue) |
            Should -Not -BeNullOrEmpty
    }
}

Describe 'Get-SkuTokenSupply / Test-SkuCarriesArchiveAddOnBase (one licence''s supply, counting an archive add-on only beside its base)' {
    # 2026-10-03 (owner rulings). 160-RoomEquipment's per-licence supply oracle was
    # Test-ComplianceTokenSurvives over a one-element list. It never saw the Exchange Online
    # Archiving add-on (no suiteIncludes row; its partnumber is not the EXCHANGE_ARCHIVE token), and
    # it read the frontline compliance add-ons -- whose rows carry the archive token (PR #329) -- as
    # supplying the archive on their own. An archive add-on (Test-SkuIsArchiveAddOn) adds the archive
    # to an Exchange Online Plan 1 or Kiosk plan, so it supplies EXCHANGE_ARCHIVE only beside a live
    # one. Every other licence must read exactly as Test-ComplianceTokenSurvives reads it.
    BeforeAll {
        Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
        $script:stsSkuData = & (Get-Module Helpers) { $script:SkuData }
        $script:stsSupply = {
            param([string]$Sku, [string]$Token, [string[]]$With = @(), $Disabled = $null, $Data = $script:stsSkuData, $ByLicense = $null)
            Get-SkuTokenSupply -Sku $Sku -Token $Token -WithSkus $With -SkuData $Data -DisabledPlans $Disabled -DisabledPlansByLicense $ByLicense
        }
    }

    It 'NON-VACUITY: the catalogue facts the rule reads (and the gap it closes)' {
        Test-SkuIsArchiveAddOn -Sku 'EXCHANGEARCHIVE_ADDON' -SkuData $script:stsSkuData | Should -BeTrue
        Test-SkuIsArchiveAddOn -Sku 'SPE_F5_COMP' -SkuData $script:stsSkuData | Should -BeTrue
        Test-SkuIsArchiveAddOn -Sku 'EXCHANGEARCHIVE' -SkuData $script:stsSkuData | Should -BeFalse -Because 'the Exchange Server archive is not one'
        $script:stsSkuData.SuiteIncludes.ContainsKey('EXCHANGEARCHIVE_ADDON') | Should -BeFalse -Because 'the add-on has no row -- which is why the per-licence read never counted it'
        $script:stsSkuData.SuiteIncludes['SPE_F5_COMP'] | Should -Contain 'EXCHANGE_ARCHIVE' -Because 'which is why the per-licence read counted F5 Compliance on its own'
        $script:stsSkuData.SuiteIncludes['O365_BUSINESS_ESSENTIALS'] | Should -Contain 'EXCHANGESTANDARD'
        $script:stsSkuData.SuiteIncludes['STANDARDPACK'] | Should -Contain 'EXCHANGESTANDARD'
        $script:stsSkuData.SuiteIncludes['SPE_F1'] | Should -Contain 'EXCHANGEDESKLESS'
        foreach ($room in @('MEETING_ROOM', 'Microsoft_Teams_Rooms_Pro', 'MTR_PREM')) {
            @($script:stsSkuData.SuiteIncludes[$room] | Where-Object { $_ -like 'EXCHANGE*' }).Count | Should -Be 0 -Because "$room carries no Exchange plan (PR #330)"
        }
        Test-ComplianceTokenSurvives -SkuList @('EXCHANGEARCHIVE_ADDON') -RemovedSku '' -Token 'EXCHANGE_ARCHIVE' -SkuData $script:stsSkuData | Should -BeFalse
        Test-ComplianceTokenSurvives -SkuList @('SPE_F5_COMP') -RemovedSku '' -Token 'EXCHANGE_ARCHIVE' -SkuData $script:stsSkuData | Should -BeTrue
    }

    It 'the add-on supplies EXCHANGE_ARCHIVE beside a standalone Plan 1, and names it as the base' {
        $r = & $script:stsSupply 'EXCHANGEARCHIVE_ADDON' 'EXCHANGE_ARCHIVE' @('EXCHANGESTANDARD', 'EXCHANGEARCHIVE_ADDON')
        $r.Supplies | Should -BeTrue
        @($r.BaseSkus) | Should -Be @('EXCHANGESTANDARD')
    }

    It 'a Kiosk plan is a base too -- standalone or inside F3 (owner ruling: Plan 1 and Kiosk)' {
        (& $script:stsSupply 'EXCHANGEARCHIVE_ADDON' 'EXCHANGE_ARCHIVE' @('EXCHANGEDESKLESS')).Supplies | Should -BeTrue
        $f3 = & $script:stsSupply 'EXCHANGEARCHIVE_ADDON' 'EXCHANGE_ARCHIVE' @('SPE_F1')
        $f3.Supplies | Should -BeTrue
        @($f3.BaseSkus) | Should -Be @('SPE_F1')
    }

    It 'a suite carrying Plan 1 in its row is a base -- Office 365 E1, Business Basic -- every base present is named in order, and a Teams Rooms licence is none' {
        (& $script:stsSupply 'EXCHANGEARCHIVE_ADDON' 'EXCHANGE_ARCHIVE' @('STANDARDPACK')).Supplies | Should -BeTrue
        $r = & $script:stsSupply 'EXCHANGEARCHIVE_ADDON' 'EXCHANGE_ARCHIVE' @('O365_BUSINESS_ESSENTIALS', 'MEETING_ROOM', 'VISIOCLIENT', 'EXCHANGESTANDARD')
        $r.Supplies | Should -BeTrue
        @($r.BaseSkus) | Should -Be @('O365_BUSINESS_ESSENTIALS', 'EXCHANGESTANDARD')
        (& $script:stsSupply 'EXCHANGEARCHIVE_ADDON' 'EXCHANGE_ARCHIVE' @('MEETING_ROOM', 'Microsoft_Teams_Rooms_Pro', 'MTR_PREM')).Supplies | Should -BeFalse
    }

    It 'the frontline compliance add-ons need a base too: alone they supply nothing, beside F3 or Plan 1 they do' {
        foreach ($addOn in @('SPE_F5_COMP', 'SPE_F5_SECCOMP', 'M365_SECURITY_COMPLIANCE_FOR_FLW')) {
            (& $script:stsSupply $addOn 'EXCHANGE_ARCHIVE' @()).Supplies | Should -BeFalse -Because "$addOn adds an archive to a mailbox plan it does not carry"
            (& $script:stsSupply $addOn 'EXCHANGE_ARCHIVE' @('M365_F1')).Supplies | Should -BeFalse -Because 'Microsoft 365 F1 carries no Exchange plan'
            @((& $script:stsSupply $addOn 'EXCHANGE_ARCHIVE' @('SPE_F1')).BaseSkus) | Should -Be @('SPE_F1')
            (& $script:stsSupply $addOn 'EXCHANGE_ARCHIVE' @('EXCHANGESTANDARD')).Supplies | Should -BeTrue
        }
    }

    It 'WITHOUT a base the add-on supplies nothing -- alone, beside a licence with no Exchange plan, or beside itself' {
        $alone = & $script:stsSupply 'EXCHANGEARCHIVE_ADDON' 'EXCHANGE_ARCHIVE' @()
        $alone.Supplies | Should -BeFalse
        @($alone.BaseSkus).Count | Should -Be 0
        (& $script:stsSupply 'EXCHANGEARCHIVE_ADDON' 'EXCHANGE_ARCHIVE' @('M365_F1', 'VISIOCLIENT')).Supplies | Should -BeFalse
        (& $script:stsSupply 'EXCHANGEARCHIVE_ADDON' 'EXCHANGE_ARCHIVE' @('EXCHANGEARCHIVE_ADDON', 'EXCHANGEARCHIVE_ADDON')).Supplies |
            Should -BeFalse -Because 'a second seat of the add-on carries no Exchange plan'
    }

    It 'a licence is never its own base -- even on a catalogue that gave the add-on a Plan 1 token of its own' {
        $si = @{}
        foreach ($k in $script:stsSkuData.SuiteIncludes.Keys) { $si[$k] = $script:stsSkuData.SuiteIncludes[$k] }
        $si['EXCHANGEARCHIVE_ADDON'] = @('EXCHANGE_ARCHIVE', 'EXCHANGESTANDARD')
        $clone = @{}
        foreach ($k in $script:stsSkuData.Keys) { $clone[$k] = $script:stsSkuData[$k] }
        $clone['SuiteIncludes'] = $si
        # Non-vacuity: on that catalogue the add-on carries the base token itself.
        Test-SkuCarriesArchiveAddOnBase -Sku 'EXCHANGEARCHIVE_ADDON' -SkuData $clone | Should -BeTrue
        (& $script:stsSupply 'EXCHANGEARCHIVE_ADDON' 'EXCHANGE_ARCHIVE' @('EXCHANGEARCHIVE_ADDON') $null $clone).Supplies | Should -BeFalse
        (& $script:stsSupply 'EXCHANGEARCHIVE_ADDON' 'EXCHANGE_ARCHIVE' @("EXCHANGEARCHIVE_ADDON$([char]0x200B)") $null $clone).Supplies |
            Should -BeFalse -Because 'a zero-width-polluted spelling of the same licence is the same licence'
    }

    It 'the add-on supplies the archive only -- never the Plan 2 tokens, base or no base' {
        (& $script:stsSupply 'EXCHANGEARCHIVE_ADDON' 'EXCHANGEENTERPRISE' @('EXCHANGESTANDARD')).Supplies | Should -BeFalse
        (& $script:stsSupply 'EXCHANGEARCHIVE_ADDON' 'EXCHANGE_S_ENTERPRISE' @('EXCHANGESTANDARD')).Supplies | Should -BeFalse
    }

    It 'flat switched-off set: the add-on''s own archive off, or its base''s plan off, means no supply; an unrelated plan off changes nothing' {
        (& $script:stsSupply 'EXCHANGEARCHIVE_ADDON' 'EXCHANGE_ARCHIVE' @('EXCHANGESTANDARD') @('EXCHANGE_ARCHIVE')).Supplies | Should -BeFalse
        (& $script:stsSupply 'EXCHANGEARCHIVE_ADDON' 'EXCHANGE_ARCHIVE' @('EXCHANGESTANDARD') @('EXCHANGESTANDARD')).Supplies | Should -BeFalse
        (& $script:stsSupply 'EXCHANGEARCHIVE_ADDON' 'EXCHANGE_ARCHIVE' @('EXCHANGEDESKLESS') @('EXCHANGEDESKLESS')).Supplies | Should -BeFalse
        (& $script:stsSupply 'EXCHANGEARCHIVE_ADDON' 'EXCHANGE_ARCHIVE' @('EXCHANGESTANDARD') @('INTUNE_A')).Supplies | Should -BeTrue
        # A HashSet, as UserDisabledPlansMap carries it.
        $set = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        [void]$set.Add('EXCHANGE_S_ARCHIVE_ADDON'); [void]$set.Add('EXCHANGE_ARCHIVE')
        (& $script:stsSupply 'EXCHANGEARCHIVE_ADDON' 'EXCHANGE_ARCHIVE' @('EXCHANGESTANDARD') $set).Supplies | Should -BeFalse
    }

    It 'PER LICENCE: each licence is read with its own switched-off plans -- a base off on its own licence is no base, a live one beside it still is' {
        $off = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        [void]$off.Add('EXCHANGE_S_STANDARD'); [void]$off.Add('EXCHANGESTANDARD')
        $byLicence = @{ 'STANDARDPACK' = $off }
        $r = & $script:stsSupply 'EXCHANGEARCHIVE_ADDON' 'EXCHANGE_ARCHIVE' @('STANDARDPACK', 'EXCHANGESTANDARD') $off $script:stsSkuData $byLicence
        $r.Supplies | Should -BeTrue
        @($r.BaseSkus) | Should -Be @('EXCHANGESTANDARD') -Because 'E1 has its Exchange plan off; the standalone has nothing off'
        # The flat set alone (the same token, no attribution) reads both off.
        (& $script:stsSupply 'EXCHANGEARCHIVE_ADDON' 'EXCHANGE_ARCHIVE' @('STANDARDPACK', 'EXCHANGESTANDARD') $off).Supplies | Should -BeFalse
        # The add-on's own archive off on its own licence only.
        $aOff = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        [void]$aOff.Add('EXCHANGE_S_ARCHIVE_ADDON'); [void]$aOff.Add('EXCHANGE_ARCHIVE')
        (& $script:stsSupply 'EXCHANGEARCHIVE_ADDON' 'EXCHANGE_ARCHIVE' @('EXCHANGESTANDARD') $null $script:stsSkuData @{ 'EXCHANGEARCHIVE_ADDON' = $aOff }).Supplies | Should -BeFalse
        # Business Premium's own archive off beside a live add-on: Business Premium no longer
        # supplies it on its own (the flat set leaves the token out while the add-on is live).
        (& $script:stsSupply 'SPB' 'EXCHANGE_ARCHIVE' @() $null $script:stsSkuData @{ 'SPB' = $aOff }).Supplies | Should -BeFalse
        (& $script:stsSupply 'SPB' 'EXCHANGE_ARCHIVE' @()).Supplies | Should -BeTrue
        # A licence absent from the map has nothing switched off, whatever the flat set says.
        (& $script:stsSupply 'SPB' 'EXCHANGE_ARCHIVE' @() @('EXCHANGE_ARCHIVE') $script:stsSkuData @{}).Supplies | Should -BeTrue
    }

    It 'Test-SkuCarriesArchiveAddOnBase: Plan 1 or Kiosk, standalone or in a row, switched on; nothing else' {
        foreach ($b in @('EXCHANGESTANDARD', 'EXCHANGEDESKLESS', 'STANDARDPACK', 'O365_BUSINESS_ESSENTIALS', 'SPE_F1', 'SPE_E3', 'SPB')) {
            Test-SkuCarriesArchiveAddOnBase -Sku $b -SkuData $script:stsSkuData | Should -BeTrue -Because $b
        }
        foreach ($n in @('EXCHANGEARCHIVE_ADDON', 'SPE_F5_COMP', 'M365_F1', 'MEETING_ROOM', 'Microsoft_Teams_Rooms_Pro', 'VISIOCLIENT', '', $null)) {
            Test-SkuCarriesArchiveAddOnBase -Sku $n -SkuData $script:stsSkuData | Should -BeFalse -Because "[$n]"
        }
        Test-SkuCarriesArchiveAddOnBase -Sku 'EXCHANGESTANDARD' -SkuData $script:stsSkuData -DisabledPlans @('EXCHANGESTANDARD') | Should -BeFalse
        Test-SkuCarriesArchiveAddOnBase -Sku 'EXCHANGESTANDARD' -SkuData $script:stsSkuData -DisabledPlans @('EXCHANGESTANDARD') -DisabledPlansByLicense @{} | Should -BeTrue -Because 'per licence, nothing is off on it'
    }

    It 'the add-on leg runs first: a row carrying the archive token cannot let an archive add-on count alone' {
        $si = @{}
        foreach ($k in $script:stsSkuData.SuiteIncludes.Keys) { $si[$k] = $script:stsSkuData.SuiteIncludes[$k] }
        $si['EXCHANGEARCHIVE_ADDON'] = @('EXCHANGE_ARCHIVE')
        $clone = @{}
        foreach ($k in $script:stsSkuData.Keys) { $clone[$k] = $script:stsSkuData[$k] }
        $clone['SuiteIncludes'] = $si
        # Non-vacuity: with that row the old read WOULD count the add-on alone.
        Test-ComplianceTokenSurvives -SkuList @('EXCHANGEARCHIVE_ADDON') -RemovedSku '' -Token 'EXCHANGE_ARCHIVE' -SkuData $clone | Should -BeTrue
        (& $script:stsSupply 'EXCHANGEARCHIVE_ADDON' 'EXCHANGE_ARCHIVE' @() $null $clone).Supplies | Should -BeFalse
        (& $script:stsSupply 'EXCHANGEARCHIVE_ADDON' 'EXCHANGE_ARCHIVE' @('EXCHANGESTANDARD') $null $clone).Supplies | Should -BeTrue
    }

    It 'PARITY: every licence that is not an archive add-on reads exactly as Test-ComplianceTokenSurvives reads it, with or without partners; an add-on does too for any other token' {
        $tokens = @('EXCHANGE_ARCHIVE', 'EXCHANGEENTERPRISE', 'EXCHANGE_S_ENTERPRISE', 'AAD_PREMIUM', 'ATP_ENTERPRISE', 'EXCHANGESTANDARD')
        $skus = @(@($script:stsSkuData.FriendlyNames.Keys) + @($script:stsSkuData.SuiteIncludes.Keys) | Sort-Object -Unique)
        $skus.Count | Should -BeGreaterThan 500 -Because 'non-vacuity: the sweep covers the whole catalogue'
        $mismatch = [System.Collections.Generic.List[string]]::new()
        $checked = 0
        foreach ($s in $skus) {
            $isAddOn = Test-SkuIsArchiveAddOn -Sku $s -SkuData $script:stsSkuData
            foreach ($t in $tokens) {
                if ($isAddOn -and $t -eq 'EXCHANGE_ARCHIVE') { continue }
                $old = Test-ComplianceTokenSurvives -SkuList @($s) -RemovedSku '' -Token $t -SkuData $script:stsSkuData
                $bare = & $script:stsSupply $s $t @()
                $paired = & $script:stsSupply $s $t @('EXCHANGESTANDARD', 'EXCHANGEDESKLESS')
                if ($bare.Supplies -ne $old -or $paired.Supplies -ne $old -or @($bare.BaseSkus).Count -ne 0 -or @($paired.BaseSkus).Count -ne 0) { $mismatch.Add("$s/$t") }
                $checked++
            }
        }
        $checked | Should -BeGreaterThan 3000
        @($mismatch) | Should -BeNullOrEmpty
    }

    It 'the switched-on and switched-off reads reach the same add-ons: Get-SwitchedOffArchiveLicenses names every archive add-on whose archive is off' {
        # 160 keeps a switched-off licence back through Get-SwitchedOffArchiveLicenses (and the
        # per-licence reader). An add-on this helper pairs with a base that the switched-off reader
        # never named would be kept switched on and dropped switched off.
        $addOns = @(@($script:stsSkuData.FriendlyNames.Keys) | Where-Object { Test-SkuIsArchiveAddOn -Sku $_ -SkuData $script:stsSkuData } | Sort-Object)
        $addOns | Should -Contain 'EXCHANGEARCHIVE_ADDON'
        $addOns | Should -Contain 'SPE_F5_COMP'
        foreach ($s in $addOns) {
            $ctx = [PSCustomObject]@{ UPN = 'sts@contoso.com'; SkuList = @($s) }
            $tenant = @{ UserDisabledPlansMap = @{ 'sts@contoso.com' = @('EXCHANGE_ARCHIVE') }; SkuData = $script:stsSkuData }
            @(Get-SwitchedOffArchiveLicenses -Ctx $ctx -Tenant $tenant -SkuData $script:stsSkuData) | Should -Contain $s
            (& $script:stsSupply $s 'EXCHANGE_ARCHIVE' @('EXCHANGESTANDARD')).Supplies | Should -BeTrue -Because "$s beside Plan 1"
            (& $script:stsSupply $s 'EXCHANGE_ARCHIVE' @()).Supplies | Should -BeFalse -Because "$s alone"
        }
    }

    It 'blank and null input reads no supply and MUST NOT THROW (ScenarioEngine swallows Evaluate exceptions)' {
        { Get-SkuTokenSupply -Sku $null -Token 'EXCHANGE_ARCHIVE' -WithSkus $null -SkuData $null -DisabledPlans $null } | Should -Not -Throw
        { Get-SkuTokenSupply -Sku 'EXCHANGEARCHIVE_ADDON' -Token $null -WithSkus @('', $null) -SkuData $script:stsSkuData } | Should -Not -Throw
        { Get-SkuTokenSupply -Sku 'EXCHANGEARCHIVE_ADDON' -Token 'EXCHANGE_ARCHIVE' -WithSkus @('', $null, 'EXCHANGESTANDARD') -SkuData $script:stsSkuData -DisabledPlans @($null) -DisabledPlansByLicense $null } | Should -Not -Throw
        { Test-SkuCarriesArchiveAddOnBase -Sku $null -SkuData $null -DisabledPlans $null -DisabledPlansByLicense $null } | Should -Not -Throw
        (Get-SkuTokenSupply -Sku '' -Token 'EXCHANGE_ARCHIVE' -WithSkus @('EXCHANGESTANDARD') -SkuData $script:stsSkuData).Supplies | Should -BeFalse
        (Get-SkuTokenSupply -Sku 'EXCHANGEARCHIVE_ADDON' -Token 'EXCHANGE_ARCHIVE' -WithSkus @('', $null, 'EXCHANGESTANDARD') -SkuData $script:stsSkuData).Supplies | Should -BeTrue
        (Get-SkuTokenSupply -Sku 'EXCHANGEARCHIVE_ADDON' -Token 'EXCHANGE_ARCHIVE' -WithSkus @('EXCHANGESTANDARD') -SkuData $null).Supplies | Should -BeFalse -Because 'no catalogue: the add-on leg is not entered and the old read says no'
    }

    It 'both are exported from the module (160 calls them)' {
        (Get-Command -Module Helpers -Name 'Get-SkuTokenSupply' -ErrorAction SilentlyContinue) | Should -Not -BeNullOrEmpty
        (Get-Command -Module Helpers -Name 'Test-SkuCarriesArchiveAddOnBase' -ErrorAction SilentlyContinue) | Should -Not -BeNullOrEmpty
    }
}

Describe 'Console progress policy -- the Graph SDK must not pin a banner to the console' {
    # The Graph SDK emits a Write-Progress record per request (activity
    # WriteRequestProgressActivity, "Graph Request completed. (Number of bytes processed: N)")
    # and never sends the matching -Completed record, so PowerShell reserves console rows for
    # the whole run: the banner repaints constantly and the stage output appears to scroll in
    # jerks. Suppressed by default, with the two collectors that own a REAL progress bar
    # opting back in for their own scope.

    Context 'Behaviour: the scoping the policy depends on' {
        # NOTE: Invoke-GraphWithRetry itself is not exercised here. It issues a real Graph
        # request and throws "Authentication needed" without a live connection, and this
        # suite never connects to a tenant. Its assignment is pinned by the source invariant
        # below instead; the language behaviour that assignment relies on is pinned here.
        It 'An inner function-scoped assignment shadows an outer one without disturbing it' {
            # The language behaviour the whole three-layer policy rests on: script scope off,
            # collector on, Graph wrapper off again. Pinned so a future PowerShell change
            # (or a reader who assumes preference variables are global) is caught here rather
            # than by the SDK banner reappearing on a customer run.
            function script:PPInner { $ProgressPreference = 'SilentlyContinue'; return $ProgressPreference }
            function script:PPOuter {
                $ProgressPreference = 'Continue'
                $inner = PPInner
                return @{ Inner = $inner; OuterAfter = $ProgressPreference }
            }
            $ProgressPreference = 'SilentlyContinue'
            $r = PPOuter
            $r.Inner      | Should -Be 'SilentlyContinue' -Because 'the Graph wrapper re-suppresses inside a collector that opted in'
            $r.OuterAfter | Should -Be 'Continue'         -Because 'the collector keeps its own bar after the call returns'
            $ProgressPreference | Should -Be 'SilentlyContinue' -Because 'and the script-scope default is untouched'
        }
    }

    Context 'Source invariants: the four sites that make the policy work' {
        BeforeAll {
            $script:ppRoot = Split-Path $PSCommandPath -Parent | Split-Path -Parent
        }

        It 'The orchestrator turns progress off at GLOBAL scope, and restores it' {
            # GLOBAL, not script: a module function resolves an unscoped preference variable
            # through its module scope then the GLOBAL scope, never the caller's script scope.
            # Script scope only appeared to work because for a `pwsh -File` entry script the
            # script scope IS the global scope -- true of that invocation, not of script
            # scope, so dot-sourcing would have silently brought the banner back.
            $src = Get-Content (Join-Path $script:ppRoot 'Invoke-M365LOA.ps1') -Raw
            $src | Should -Match "\`$global:ProgressPreference\s*=\s*'SilentlyContinue'" `
                -Because 'module functions read the global scope, not the caller''s'
            $src | Should -Match '_priorProgressPreference' `
                -Because 'a global assignment must not leak into a session that dot-sources this script'
            $src | Should -Match 'Remove-Variable -Name ProgressPreference -Scope Global' `
                -Because 'restoring a never-set variable means removing it, not writing $null back'

            # The restore must be in a finally, not just at the end and in one catch: an
            # earlier revision left ~70 statements before the Stage 3-6 wrap unprotected --
            # all 12 module imports and Connect-LOA, the likeliest thing in the script to
            # throw -- so a dot-sourcing session kept progress switched off after a failure.
            $src | Should -Match '(?s)\}\s*finally\s*\{[^}]*&\s*\$script:_restoreProgressPreference' `
                -Because 'every exit path must restore, including a throw before the stage wrap'

            # ...and the try must open BEFORE the module imports, or the window reopens.
            # Multiline ^ with \s* rather than IndexOf("`ntry {"): cubic raised this as a CRLF
            # problem, which it is NOT -- the LF survives inside CRLF, so the substring still
            # matches (verified against the real file converted to CRLF: index 8650, not -1).
            # The real fragility the check surfaced is whitespace: `try  {` or `try{` both
            # return -1 from the IndexOf form and would fail this assertion spuriously while
            # the try/finally was perfectly correct. The regex is tolerant of both, and of
            # either line ending.
            $tryIdx    = [regex]::Match($src, '(?m)^try\s*\{').Index
            $importIdx = $src.IndexOf('Import-Module "$PSScriptRoot\modules\ScenarioEngine.psm1"')
            [regex]::IsMatch($src, '(?m)^try\s*\{') | Should -BeTrue -Because 'the run must be wrapped'
            $importIdx | Should -BeGreaterThan $tryIdx -Because 'module imports must be inside the protected region'
        }

        It 'The one Graph call that bypasses Invoke-GraphWithRetry suppresses progress itself' {
            # Get-SignInGraphToken calls Invoke-MgGraphRequest directly, and its caller sets
            # 'Continue' for the pacing bar -- so without its own assignment it hands the SDK
            # a rendering preference on every run with more than one candidate.
            $src = Get-Content (Join-Path $script:ppRoot 'modules/SignInLogCollection.psm1') -Raw
            $fn = [regex]::Match($src, '(?s)function Get-SignInGraphToken\s*\{.*?\n\}')
            $fn.Success | Should -BeTrue -Because 'the function must exist to be guarded'
            $fn.Value | Should -Match "\`$ProgressPreference\s*=\s*'SilentlyContinue'"
            $fn.Value | Should -Match 'Invoke-MgGraphRequest' -Because 'this guard is only needed because it calls Graph directly'
        }

        It 'Invoke-GraphWithRetry re-suppresses in its own function scope' {
            # Belt-and-braces: this is what keeps the SDK quiet inside the two collectors
            # that re-enable progress, and it holds regardless of how the script was entered.
            $src = Get-Content (Join-Path $script:ppRoot 'modules/Helpers.psm1') -Raw
            $src | Should -Match "(?s)function Invoke-GraphWithRetry.*?\`$ProgressPreference\s*=\s*'SilentlyContinue'"
        }

        It 'Both collectors that own a real progress bar opt back in' {
            # Guards the opposite regression: a future blanket suppression that silently
            # removes the sign-in pacing/ETA bar (PR #90) or the PSTN paging bar. Each of
            # those stages can run for minutes with no other feedback.
            foreach ($m in @('modules/SignInLogCollection.psm1', 'modules/PstnCollection.psm1')) {
                $src = Get-Content (Join-Path $script:ppRoot $m) -Raw
                $src | Should -Match "\`$ProgressPreference\s*=\s*'Continue'" -Because "$m owns a progress bar the run needs"
                $src | Should -Match 'Write-Progress' -Because "$m is only expected to opt in because it has its own bar"
            }
        }

        It 'Every module that writes progress also completes it' {
            # An uncompleted bar is the exact defect this whole policy exists to work around,
            # so the tool must not commit it either.
            $modDir = Join-Path $script:ppRoot 'modules'
            $writers = @(Get-ChildItem $modDir -Filter '*.psm1' |
                Where-Object { (Get-Content $_.FullName -Raw) -match '(?m)^\s*Write-Progress\s+-Activity' })
            $writers.Count | Should -BeGreaterThan 0 -Because 'a vacuous pass would hide the drift this guards'

            foreach ($w in $writers) {
                $src = Get-Content $w.FullName -Raw
                $src | Should -Match 'Write-Progress[^\r\n]*-Completed' -Because "$($w.Name) must clear its own progress bar"
            }
        }
    }

Context 'Console noise: module imports must not print an "unapproved verbs" warning' {
    BeforeAll {
        # SINGLE definition of the matcher, used by BOTH the file scan below and the
        # form-coverage test. The coverage test previously carried its own copy, which would
        # have let the real guard drift while the copy kept passing -- a coverage claim has to
        # be tied to the code that actually runs.
        # Returns $true when $Cmd is a repo-module import MISSING -DisableNameChecking.
        $script:importNeedsSwitch = {
            param($Cmd, $FileAst)
            $isRepo = $Cmd.Extent.Text -match '\.psm1'
            $hasSwitch = @($Cmd.CommandElements | Where-Object {
                $_ -is [System.Management.Automation.Language.CommandParameterAst] -and
                $_.ParameterName -eq 'DisableNameChecking'
            }).Count -gt 0
            # Splat: the extent is only `Import-Module @vars`, so both the path and the switch
            # live in the hashtable assignment. Resolve it back by variable name.
            foreach ($sp in @($Cmd.CommandElements | Where-Object {
                    $_ -is [System.Management.Automation.Language.VariableExpressionAst] -and $_.Splatted })) {
                $nm = $sp.VariablePath.UserPath
                foreach ($a in $FileAst.FindAll({ param($n)
                        $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
                        $n.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and
                        $n.Left.VariablePath.UserPath -eq $nm }, $true)) {
                    if ($a.Extent.Text -match '\.psm1') { $isRepo = $true }
                    if ($a.Extent.Text -match 'DisableNameChecking') { $hasSwitch = $true }
                }
            }
            return ($isRepo -and -not $hasSwitch)
        }
    }

    # Helpers exports Download-GraphReport / Download-GraphReportNoPeriod, and "Download" is
    # not one of PowerShell's approved verbs. Importing without -DisableNameChecking prints a
    # five-line warning. The orchestrator always passed the switch; two Stage-6
    # post-processors did not, so a real run showed the warning after the audit's own output.

    It 'Every repo-module import in shipping code carries -DisableNameChecking' {
        # Blanket rule rather than "only the modules that currently have an unapproved verb":
        # the offending export can be added to ANY module later, and a per-module list is one
        # more thing to keep current. The switch is inert where it is not needed.
        $root = Split-Path $PSCommandPath -Parent | Split-Path -Parent
        # The post-processors live in postprocess/ since the root-folder move, so a root enumeration alone covers only the orchestrator
        # and the Count check below would still pass on the modules: the guard would stop covering the scripts it was written for.
        # The orchestrator is enumerated by its ONE name, never by a glob: since the rename M365-*.ps1 matches no script at the root (and while the forwarding stub lived, it
        # matched the stub, which imports nothing), and a *.ps1 glob would read the gitignored local scripts that .gitignore reserves for the owner's checkout. Get-Item throws
        # when the file is missing, so a rename fails here.
        $files = @(Get-Item -LiteralPath (Join-Path $root 'Invoke-M365LOA.ps1') -ErrorAction Stop) +
                 @(Get-ChildItem (Join-Path $root 'postprocess') -Filter '*.ps1' -File) +
                 @(Get-ChildItem (Join-Path $root 'modules') -Filter '*.psm1' -File)
        $files.Count | Should -BeGreaterThan 10 -Because 'a vacuous pass would hide the drift this guards'
        # By name, so that moving a script out of an enumerated folder (or a folder out of the list above) fails here, not silently.
        $guardedNames = @($files | ForEach-Object { $_.Name })
        foreach ($expectedName in @('Invoke-M365LOA.ps1', 'M365-Heatmap.ps1', 'M365-SummaryXLS.ps1', 'M365-AssessmentDoc.ps1', 'M365-RemediationPlan.ps1', 'M365-RemediationDoc.ps1', 'M365-MakeXLS.ps1')) {
            $guardedNames | Should -Contain $expectedName -Because "$expectedName is a shipping script that may import repo modules (the orchestrator does), so this guard must scan it"
        }

        # Matched via the PowerShell PARSER, not a source regex (cubic review). A regex over
        # raw lines only recognises the one spelling the repo happens to use today --
        # `Import-Module "$PSScriptRoot\...psm1"` on a single line -- so the very regression
        # this guard exists to catch could be written as a line continuation, a
        # `Join-Path $PSScriptRoot 'modules\X.psm1'`, or a splat and sail past a green test.
        # The AST sees one CommandAst per statement regardless of how it is laid out, and
        # exposes the parameter names directly, so none of those forms can hide.
        #
        # COVERED: literal path, Join-Path, line continuation (all keep '.psm1' in the
        # command's own extent), and splatting -- `Import-Module @args` has only
        # `Import-Module @args` in its extent, so the splatted hashtable is resolved back to
        # its assignment and inspected there, including for a DisableNameChecking key.
        #
        # NOT COVERED, stated rather than papered over: an import whose path is only known at
        # runtime (`Import-Module $mod`). A first draft flagged those on the reasoning that a
        # repo import was likelier than a third-party one here -- running it disproved that
        # immediately: both dynamic imports in the repo are third-party (Connection.psm1's
        # required-module loop and its ExchangeOnlineManagement version pin), whose verbs we
        # do not own, so flagging them would force the switch onto third-party imports purely
        # to satisfy this test.
        #
        # An earlier revision of this comment claimed splat coverage it did not have (cubic).
        # If a form is listed above, there is a case for it in the sibling
        # "recognises every import form" test -- do not add a claim here without one.
        $offenders = @()
        $orchestratorImports = 0
        foreach ($f in $files) {
            $parseErrors = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$parseErrors)
            @($parseErrors).Count | Should -Be 0 -Because "$($f.Name) must parse for this guard to mean anything"

            $imports = $ast.FindAll({
                param($n)
                $n -is [System.Management.Automation.Language.CommandAst] -and
                $n.GetCommandName() -eq 'Import-Module'
            }, $true)

            foreach ($cmd in $imports) {
                if (& $script:importNeedsSwitch $cmd $ast) {
                    $offenders += "$($f.Name):$($cmd.Extent.StartLineNumber)"
                }
                elseif ($f.Name -eq 'Invoke-M365LOA.ps1' -and $cmd.Extent.Text -match '\.psm1') {
                    $orchestratorImports++
                }
            }
        }
        $offenders | Should -BeNullOrEmpty -Because "these imports print an unapproved-verbs warning during a run: $($offenders -join ', ')"
        # Non-vacuity for the file this guard exists for: the orchestrator's OWN repo-module imports were inspected (one without the switch is listed above, so each one counted
        # here carries it). The orchestrator imports its modules from $PSScriptRoot\modules; the floor leaves room for a module to go, not for the file to drop out of the list.
        $minimumOrchestratorImports = 15
        $orchestratorImports | Should -BeGreaterOrEqual $minimumOrchestratorImports -Because 'the orchestrator imports its repo modules itself, so the guard has to have read those imports'
    }

    It 'The import-form matcher recognises every form the guard above claims to cover' {
        # The guard above scans real files, so it can only ever prove that TODAY's imports are
        # compliant -- it cannot show which forms it would CATCH. That gap is how an earlier
        # revision came to claim splat coverage it did not have: a probe used a spaced literal
        # and was labelled "splat-ish". These are synthetic sources exercising the matcher
        # directly, one per claimed form, so the claim and the capability stay tied together.
        $classify = {
            param([string]$Source)
            $errs = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseInput($Source, [ref]$null, [ref]$errs)
            @($errs).Count | Should -Be 0 -Because 'the fixture itself must parse'
            foreach ($cmd in $ast.FindAll({ param($n)
                    $n -is [System.Management.Automation.Language.CommandAst] -and
                    $n.GetCommandName() -eq 'Import-Module' }, $true)) {
                if (& $script:importNeedsSwitch $cmd $ast) { return $true }
            }
            return $false
        }

        # Every form the comment claims -- each MUST be flagged when the switch is absent.
        (& $classify 'Import-Module "$PSScriptRoot\modules\Helpers.psm1" -Force') |
            Should -BeTrue -Because 'single-line literal'
        (& $classify "Import-Module ``
    `"`$PSScriptRoot\modules\Helpers.psm1`" -Force") |
            Should -BeTrue -Because 'line continuation'
        (& $classify "Import-Module (Join-Path `$PSScriptRoot 'modules\Helpers.psm1') -Force") |
            Should -BeTrue -Because 'Join-Path'
        (& $classify "`$a = @{ Name = `"`$PSScriptRoot\modules\Helpers.psm1`"; Force = `$true }`nImport-Module @a") |
            Should -BeTrue -Because 'SPLAT -- the form the comment previously claimed without covering'

        # Compliant and out-of-scope forms must NOT be flagged.
        (& $classify 'Import-Module "$PSScriptRoot\modules\Helpers.psm1" -Force -DisableNameChecking') |
            Should -BeFalse -Because 'the switch is present'
        (& $classify "`$a = @{ Name = `"`$PSScriptRoot\modules\Helpers.psm1`"; DisableNameChecking = `$true }`nImport-Module @a") |
            Should -BeFalse -Because 'splatted hashtable carries the switch'
        (& $classify 'Import-Module ExchangeOnlineManagement -ErrorAction SilentlyContinue') |
            Should -BeFalse -Because 'third-party by name'
        (& $classify 'Import-Module $mod -ErrorAction Stop') |
            Should -BeFalse -Because 'dynamic path -- documented as out of scope'
    }

    It 'The unapproved-verb exports this guards are still the known ones' {
        # If this fails, a module gained (or lost) an unapproved verb. Not a defect by itself
        # -- but the rule above exists because of these two, so a change here is worth a look.
        # Deliberately not a hard ban: renaming an exported function is a breaking change
        # across every call site, and -DisableNameChecking is PowerShell's intended remedy.
        $ok  = (Get-Verb).Verb
        $bad = @(Get-Command -Module Helpers | Where-Object { $_.Verb -and $_.Verb -notin $ok } |
                 ForEach-Object { $_.Name } | Sort-Object)
        $bad | Should -Be @('Download-GraphReport', 'Download-GraphReportNoPeriod')
    }
}
}

Describe 'Get-PriorClaimedSkus (BF-101) -- which SKUs on this seat are already spoken for' {
    BeforeAll {
        # Deliberately PSCustomObject, not [Recommendation]: this file does not import
        # Classes.psm1, and the helper is duck-typed on .Savings/.Metadata by design so it can
        # be fed either a real rec or a scenario test's stub.
        function script:New-ClaimRec {
            param([decimal]$Savings, [string[]]$FlaggedSkus, [switch]$NoMetadata, [switch]$NoKey)
            $meta = if ($NoKey) { @{ SomethingElse = 1 } } else { @{ FlaggedSkus = [string[]]$FlaggedSkus } }
            [PSCustomObject]@{ Savings = $Savings; Metadata = $(if ($NoMetadata) { $null } else { $meta }) }
        }
    }

    It 'Unions the FlaggedSkus of every savings-bearing prior across all tags' {
        $prior = @{
            INACTIVE_ADDON = @((New-ClaimRec -Savings 156.00 -FlaggedSkus @('VISIOCLIENT')))
            DUPLICATE      = @((New-ClaimRec -Savings 88.80 -FlaggedSkus @('TEAMS1', 'POWER_BI_PRO')))
        }
        $claimed = Get-PriorClaimedSkus -PriorResults $prior
        $claimed | Should -HaveCount 3
        $claimed | Should -Contain 'VISIOCLIENT'
        $claimed | Should -Contain 'TEAMS1'
        $claimed | Should -Contain 'POWER_BI_PRO'
    }

    It 'A Savings=0 stamp is NOT a claim (the 080 FRONTLINE_BLOCKED shape)' {
        # This is the whole reason the helper exists rather than an inline union. 080 stamps
        # FlaggedSkus on a blocked card that books nothing; counting it would shrink a
        # downstream figure because an earlier card said "we could not quantify this".
        $prior = @{
            FRONTLINE      = @((New-ClaimRec -Savings 0 -FlaggedSkus @('SPE_E3')))
            INACTIVE_ADDON = @((New-ClaimRec -Savings 156.00 -FlaggedSkus @('VISIOCLIENT')))
        }
        $claimed = Get-PriorClaimedSkus -PriorResults $prior
        $claimed | Should -Be @('VISIOCLIENT')
        $claimed | Should -Not -Contain 'SPE_E3'
    }

    It 'Negative savings are not a claim either' {
        # Assigned, not @()-wrapped around the call -- see the consumption-contract test below.
        $prior = @{ X = @((New-ClaimRec -Savings -10 -FlaggedSkus @('SPE_E3'))) }
        $claimed = Get-PriorClaimedSkus -PriorResults $prior
        $claimed.Count | Should -Be 0
    }

    It 'De-duplicates case-insensitively and keeps first-seen order' {
        $prior = @{ A = @(
            (New-ClaimRec -Savings 10 -FlaggedSkus @('VISIOCLIENT', 'SPE_E3')),
            (New-ClaimRec -Savings 10 -FlaggedSkus @('visioclient'))
        ) }
        $claimed = Get-PriorClaimedSkus -PriorResults $prior
        $claimed | Should -HaveCount 2
        $claimed[0] | Should -Be 'VISIOCLIENT'
        $claimed[1] | Should -Be 'SPE_E3'
    }

    Context '-HoldSafe (2026-10-09 hold ruling)' {
        BeforeAll {
            # A removal that waits on a confirmed litigation hold, as 030 and 040 leave it: it books its figure, names its whole
            # paid stack in FlaggedSkus and carries the stamp beside it.
            function script:New-HeldRemoval {
                param([string[]]$Stack, [decimal]$Savings = 114.00, [switch]$Unstamped)
                $rec = New-ClaimRec -Savings $Savings -FlaggedSkus $Stack
                if (-not $Unstamped) { $rec.Metadata['HoldBlocked'] = $true }
                return $rec
            }
        }

        It 'a stamped removal names no SKU with the switch: the stack of a removal that waits on the hold is not a claim' {
            $prior = @{ DORMANT = @((New-HeldRemoval -Stack @('EXCHANGEENTERPRISE', 'EXCHANGEARCHIVE'))) }
            $claimed = Get-PriorClaimedSkus -PriorResults $prior -HoldSafe
            $claimed.Count | Should -Be 0
        }

        It 'the DEFAULT is unchanged: the same stamped removal claims its whole stack without the switch' {
            $prior = @{ DORMANT = @((New-HeldRemoval -Stack @('EXCHANGEENTERPRISE', 'EXCHANGEARCHIVE'))) }
            $claimed = Get-PriorClaimedSkus -PriorResults $prior
            $claimed | Should -HaveCount 2
            $claimed | Should -Contain 'EXCHANGEENTERPRISE'
            $claimed | Should -Contain 'EXCHANGEARCHIVE'
        }

        It 'an unstamped claim beside a stamped one still claims with the switch: only the stamped rec drops out' {
            $prior = @{
                DORMANT   = @((New-HeldRemoval -Stack @('SPE_E3', 'VISIOCLIENT')))
                DUPLICATE = @((New-ClaimRec -Savings 88.80 -FlaggedSkus @('VISIOCLIENT', 'TEAMS1')))
            }
            $claimed = Get-PriorClaimedSkus -PriorResults $prior -HoldSafe
            $claimed | Should -HaveCount 2
            $claimed[0] | Should -Be 'VISIOCLIENT' -Because 'the unstamped DUPLICATE still names it'
            $claimed[1] | Should -Be 'TEAMS1'
            $claimed | Should -Not -Contain 'SPE_E3' -Because 'only the stamped removal named it'
        }

        It 'two recs under one tag, the stamped first: the unstamped one after it still claims' {
            $prior = @{ DORMANT = @(
                (New-HeldRemoval -Stack @('SPE_E3')),
                (New-HeldRemoval -Stack @('VISIOCLIENT') -Unstamped)
            ) }
            $claimed = Get-PriorClaimedSkus -PriorResults $prior -HoldSafe
            $claimed | Should -HaveCount 1
            $claimed[0] | Should -Be 'VISIOCLIENT'
        }

        It 'a stamp of $false is not a stamp, and a rec without the key or without Metadata reads as no stamp' {
            $unset = New-ClaimRec -Savings 114 -FlaggedSkus @('SPE_E3'); $unset.Metadata['HoldBlocked'] = $false
            $absent = New-ClaimRec -Savings 114 -FlaggedSkus @('EMS')
            $noMetadata = [PSCustomObject]@{ Savings = 114; Metadata = $null }
            $prior = @{ DORMANT = @($unset); DUPLICATE = @($absent); NEVER_SIGNED_IN = @($noMetadata) }
            $claimed = Get-PriorClaimedSkus -PriorResults $prior -HoldSafe
            $claimed | Should -HaveCount 2
            $claimed | Should -Contain 'SPE_E3'
            $claimed | Should -Contain 'EMS'
        }

        It 'the Savings gate still applies with the switch: an unstamped Savings=0 stamp is not a claim' {
            $prior = @{ FRONTLINE = @((New-HeldRemoval -Stack @('SPE_E3') -Savings 0 -Unstamped)) }
            (Get-PriorClaimedSkus -PriorResults $prior -HoldSafe).Count | Should -Be 0
        }
    }

    # ------------------------------------------------------------------
    # THE ORDER IS A CONTRACT (2026-09-22). $PriorResults is a
    # Dictionary[string, List[Recommendation]] and .NET randomises string hashing PER
    # PROCESS, so the old `foreach ($tag in $PriorResults.Keys)` read the priors in a
    # different order in every run. Three callers render this order into customer-facing
    # card text (130's $lsaClaimNames130, 125's $guestClaimedNames, 185's $names185), so
    # the same seat printed its two claimed licences in a different order run to run --
    # and tools/Invoke-SeatSweep.ps1, which SHA256s that text, reported 20 / 0 / 20
    # differing seats on three consecutive sweeps of an IDENTICAL tree.
    #
    # WHY THESE FIXTURES ARE [ordered], AND WHY THAT IS THE WHOLE POINT. The flake is
    # per-process: a plain @{} fixture enumerates in ONE fixed order inside a single test
    # run, so a test built on one would pass under the bug in some processes and fail in
    # others -- exactly the non-reproducibility being fixed. An [ordered] bag enumerates
    # in INSERTION order, deterministically, so these fixtures can be built with their
    # keys in a DELIBERATELY WRONG order. Reverting the helper to key-order iteration then
    # fails them in every process, not in half of them.
    # ------------------------------------------------------------------

    It 'Orders the claims by the claiming rec Priority, not by the order the bag hands over its keys' {
        # The two tags are inserted in REVERSE priority order, so key order and the
        # required answer are opposites: a helper that reads keys returns MCOPSTN2 first.
        # These are the real SKUs from the seat that exposed the flake -- a card naming
        # Teams Phone Standard and Skype for Business PSTN calling.
        $prior = [ordered]@{
            AUDIO_CONF_SHELFWARE = @([PSCustomObject]@{ Priority = 250; Savings = 100; Metadata = @{ FlaggedSkus = [string[]]@('MCOPSTN2') } })
            TEAMS_PHONE          = @([PSCustomObject]@{ Priority = 105; Savings = 100; Metadata = @{ FlaggedSkus = [string[]]@('MCOEV') } })
        }
        (@($prior.Keys) -join ',') | Should -BeExactly 'AUDIO_CONF_SHELFWARE,TEAMS_PHONE' -Because 'vacuity guard: the fixture is only adversarial while its key order is the wrong answer'
        $claimed = Get-PriorClaimedSkus -PriorResults $prior
        ($claimed -join ',') | Should -BeExactly 'MCOEV,MCOPSTN2' -Because 'priority 105 fired before priority 250, so its claim is named first'
    }

    It 'The same claims in ANY key order give one identical answer (all 6 permutations)' {
        # The property the seat sweep needs: the result is a function of the priors, not of
        # the container that carries them. Three tags -> six permutations; under key-order
        # iteration five of the six return something else, so this cannot pass vacuously.
        $recs = @{
            LOW  = [PSCustomObject]@{ Priority = 10;  Savings = 50; Metadata = @{ FlaggedSkus = [string[]]@('SPE_E3') } }
            MID  = [PSCustomObject]@{ Priority = 120; Savings = 50; Metadata = @{ FlaggedSkus = [string[]]@('VISIOCLIENT') } }
            HIGH = [PSCustomObject]@{ Priority = 260; Savings = 50; Metadata = @{ FlaggedSkus = [string[]]@('PROJECTPROFESSIONAL') } }
        }
        $permutations = @(
            @('LOW', 'MID', 'HIGH'), @('LOW', 'HIGH', 'MID'), @('MID', 'LOW', 'HIGH'),
            @('MID', 'HIGH', 'LOW'), @('HIGH', 'LOW', 'MID'), @('HIGH', 'MID', 'LOW')
        )
        $answers = foreach ($order in $permutations) {
            $bag = [ordered]@{}
            foreach ($k in $order) { $bag[$k] = @($recs[$k]) }
            (Get-PriorClaimedSkus -PriorResults $bag) -join ','
        }
        @($answers) | Should -HaveCount 6 -Because 'vacuity guard: every permutation must actually have been evaluated'
        (@($answers) | Select-Object -Unique) | Should -HaveCount 1 -Because 'key order must not reach the answer at all'
        @($answers)[0] | Should -BeExactly 'SPE_E3,VISIOCLIENT,PROJECTPROFESSIONAL' -Because 'ascending Priority is the pinned order'
    }

    It 'Priority ties fall back to the tag ORDINALLY, then to the rec position in its tag' {
        # Two scenarios may share a priority number, and a tag may hold more than one
        # savings-bearing rec. Both fallbacks are pinned so the sort key stays unique per
        # entry -- which is what makes the sort's own stability irrelevant.
        $prior = [ordered]@{
            ZZ_LATER  = @([PSCustomObject]@{ Priority = 80; Savings = 5; Metadata = @{ FlaggedSkus = [string[]]@('Z_ONE') } })
            AA_EARLIER = @(
                [PSCustomObject]@{ Priority = 80; Savings = 5; Metadata = @{ FlaggedSkus = [string[]]@('A_FIRST') } },
                [PSCustomObject]@{ Priority = 80; Savings = 5; Metadata = @{ FlaggedSkus = [string[]]@('A_SECOND') } }
            )
        }
        $claimed = Get-PriorClaimedSkus -PriorResults $prior
        ($claimed -join ',') | Should -BeExactly 'A_FIRST,A_SECOND,Z_ONE'
    }

    It 'The position tiebreak survives the sort going unstable past 16 entries' {
        # THE TEST ABOVE CANNOT PIN THE POSITION FALLBACK, and that was measured, not
        # assumed: a mutant replacing `return $a.Position.CompareTo($b.Position)` with
        # `return 0` passed all 886 tests. List[T].Sort is introsort, which delegates to
        # INSERTION SORT at 16 elements or fewer, and insertion sort is stable -- so with
        # three entries a dead tiebreak is indistinguishable from a live one.
        #
        # Past that threshold the sort is no longer stable, so a dead tiebreak reorders
        # equal-priority claims arbitrarily. Twenty entries under ONE tag at ONE priority
        # leaves position as the only thing separating them, which is exactly the contract
        # the .OUTPUTS block promises and exactly what the cards render. Measured on this
        # runtime rather than taken from the documentation: stable through 16, unstable at
        # 17, and a dead-tiebreak mutant is hidden at 16 and caught at 17.
        #
        # THE NUMBERING IS DELIBERATELY NOT ZERO-PADDED. An earlier draft padded it to
        # 'SKU_01'..'SKU_20' and said padding stopped a name-sorting mutant passing by
        # accident. That was backwards, and measured so: padded, ordinal name order IS
        # position order, so a mutant ordering by SKU name reproduces the expected answer
        # exactly and survives. Unpadded, ordinal name order runs SKU_1, SKU_10, SKU_11 ...
        # which position order does not, so that mutant fails here too.
        $recs = foreach ($i in 1..20) {
            [PSCustomObject]@{ Priority = 55; Savings = 5; Metadata = @{ FlaggedSkus = [string[]]@("SKU_$i") } }
        }
        $prior = [ordered]@{ ONE_TAG = @($recs) }
        @($recs) | Should -HaveCount 20 -Because 'vacuity guard: 16 or fewer would sort stably and prove nothing'
        $expected = (1..20 | ForEach-Object { "SKU_$_" }) -join ','
        $byName = (($recs | ForEach-Object { $_.Metadata.FlaggedSkus[0] } | Sort-Object -CaseSensitive) -join ',')
        $byName | Should -Not -BeExactly $expected -Because 'vacuity guard: unpadded is only worth doing while name order and position order differ'
        ((Get-PriorClaimedSkus -PriorResults $prior) -join ',') | Should -BeExactly $expected
    }

    It 'A Priority that is not an integer sorts as unset instead of throwing' {
        # THE `-as [int]` CAST HAD NO COVERAGE, and it is the one line the function's own
        # comment justifies by "a throw here would delete the user's whole assessment":
        # ScenarioEngine catches and continues past a scenario that throws, so the card is
        # dropped and every later netting that would have seen this claim never does.
        # Deleting the cast passed all 14 tests in this Describe.
        #
        # Without it, List.Sort raises "Failed to compare two elements in the array" the
        # moment two Priority values cannot be compared -- a string against an int. With
        # it, an uncomparable value reads 0 and sorts with the unset group. Not reachable
        # from a real rec ([Recommendation] declares Priority as [int]), which is exactly
        # why nothing caught it: the guard exists for hand-built priors, so it is pinned
        # with one.
        $prior = [ordered]@{
            STRINGY = @([PSCustomObject]@{ Priority = 'not-a-number'; Savings = 5; Metadata = @{ FlaggedSkus = [string[]]@('GARBAGE_PRIORITY') } })
            NUMERIC = @([PSCustomObject]@{ Priority = 40;             Savings = 5; Metadata = @{ FlaggedSkus = [string[]]@('REAL_PRIORITY') } })
        }
        { Get-PriorClaimedSkus -PriorResults $prior } | Should -Not -Throw
        # 'not-a-number' reads 0, so it sorts BEFORE the priority-40 claim; the claim is
        # ordered, never dropped.
        ((Get-PriorClaimedSkus -PriorResults $prior) -join ',') | Should -BeExactly 'GARBAGE_PRIORITY,REAL_PRIORITY'
    }

    It 'A rec whose Priority was reassigned away from its scenario is ordered by the rec, not the scenario' {
        # PINNING A CONVENTION THIS REPOSITORY ALREADY RELIES ON, rather than assuming it.
        # ScenarioEngine stamps the scenario's Priority onto a rec only when the rec's own
        # is still 0 (:202), so a scenario may deliberately carry a DIFFERENT number --
        # 030-NeverSignedIn stamps AUTOMATION_ACCOUNT at 28 though the scenario is 30, and
        # 040 and 260 do the same -- because Get-PrimaryCategory treats rec.Priority as the
        # authoritative ordering signal. This function follows that same signal, so a
        # borrowed Priority wins over the scenario's own place in the run. That is the
        # intended behaviour and it is pinned here so a future reader does not "fix" it
        # into evaluation order, and so the .OUTPUTS contract stays honest about it.
        $prior = [ordered]@{
            FIRES_EARLY_BORROWS_LATE = @([PSCustomObject]@{ Priority = 900; Savings = 5; Metadata = @{ FlaggedSkus = [string[]]@('BORROWED_LATE') } })
            FIRES_LATE_BORROWS_EARLY = @([PSCustomObject]@{ Priority = 5;   Savings = 5; Metadata = @{ FlaggedSkus = [string[]]@('BORROWED_EARLY') } })
        }
        ((Get-PriorClaimedSkus -PriorResults $prior) -join ',') | Should -BeExactly 'BORROWED_EARLY,BORROWED_LATE'
    }

    It 'A rec carrying no Priority at all is ordered, not dropped' {
        # Every stub in this file is a PSCustomObject without the property, and a scenario
        # test may hand over the same shape. Reading it must neither throw nor lose the
        # claim: it reads 0 and lands in the tag-then-position fallback above.
        $prior = [ordered]@{
            ZULU  = @((New-ClaimRec -Savings 10 -FlaggedSkus @('Z1')))
            ALPHA = @((New-ClaimRec -Savings 10 -FlaggedSkus @('A1')))
        }
        $claimed = Get-PriorClaimedSkus -PriorResults $prior
        ($claimed -join ',') | Should -BeExactly 'A1,Z1'
    }

    It 'A single claimed SKU survives as an array, not an unwrapped string' {
        # The leading-comma return contract: a caller doing `| Where-Object { $_ -in ... }`
        # must not be handed a bare string that iterates as one item by accident.
        $prior = @{ A = @((New-ClaimRec -Savings 10 -FlaggedSkus @('VISIOCLIENT'))) }
        $claimed = Get-PriorClaimedSkus -PriorResults $prior
        , $claimed | Should -BeOfType [string[]]
        $claimed.Count | Should -Be 1
    }

    It 'CONSUMPTION CONTRACT: assign before filtering -- piping the return value nests it' {
        # Found the hard way while wiring 125: the leading-comma return protects a 1-element
        # result from unwrapping to a bare string, but it also means PIPING the call hands the
        # pipeline ONE object (the whole array). A filter like `| Where-Object { $_ -in $list }`
        # then compares an ARRAY against the list, which coerces true for a 1-element claim and
        # false for a 2-element one -- so the netting silently worked on one claim and silently
        # vanished on two. Same trap the repo documents for Get-TargetStackDisplay. This pins
        # both halves of the contract so the next caller sees it.
        $prior = @{ A = @([PSCustomObject]@{ Savings = 10; Metadata = @{ FlaggedSkus = [string[]]@('SPE_E3', 'VISIOCLIENT') } }) }

        # WRONG: piped directly -- the pipeline sees a single array object.
        @(Get-PriorClaimedSkus -PriorResults $prior | Where-Object { $_ -is [string] }) |
            Should -HaveCount 0 -Because 'the leading-comma return is not unrolled by a pipeline'

        # RIGHT: assigned first, then filtered.
        $claimed = Get-PriorClaimedSkus -PriorResults $prior
        @($claimed | Where-Object { $_ -is [string] }) |
            Should -HaveCount 2 -Because 'assignment unwraps the protective wrapper'
    }

    It 'Ignores recs with no Metadata, no FlaggedSkus key, or blank entries' {
        $prior = @{
            A = @((New-ClaimRec -Savings 10 -NoMetadata))
            B = @((New-ClaimRec -Savings 10 -NoKey))
            C = @((New-ClaimRec -Savings 10 -FlaggedSkus @('', '   ')))
            D = @($null)
        }
        $claimed = Get-PriorClaimedSkus -PriorResults $prior
        $claimed.Count | Should -Be 0
    }

    It 'An empty or null prior-results bag returns an empty array, never $null' {
        # The empty case is where "never $null" earns its keep: a caller doing
        # `$x.Count` or `foreach ($s in $x)` must not blow up on a seat with no prior claims.
        $fromEmpty = Get-PriorClaimedSkus -PriorResults @{}
        $null -eq $fromEmpty | Should -BeFalse
        $fromEmpty.Count | Should -Be 0
        , $fromEmpty | Should -BeOfType [string[]]

        $fromNull = Get-PriorClaimedSkus -PriorResults $null
        $null -eq $fromNull | Should -BeFalse
        $fromNull.Count | Should -Be 0
    }

    It 'Is exported from the module (the consumer is a separate scenario file)' {
        (Get-Command -Module Helpers -Name 'Get-PriorClaimedSkus' -ErrorAction SilentlyContinue) |
            Should -Not -BeNullOrEmpty
    }
}

Describe 'Test-SkuClaimedByPrior -HoldSafe (2026-10-09 hold ruling) -- the whole-stack stamp of a removal that waits on a hold is not a claim' {
    BeforeAll {
        function script:New-NamedRec {
            param([string[]]$Skus, [switch]$Stamped, [bool]$StampValue = $true)
            $rec = [PSCustomObject]@{ Savings = [decimal]114; Metadata = @{ FlaggedSkus = [string[]]$Skus } }
            if ($Stamped) { $rec.Metadata['HoldBlocked'] = $StampValue }
            return $rec
        }
    }

    It 'a stamped removal is no claimant with the switch, for every SKU it names' {
        $prior = @{ DORMANT = @((New-NamedRec -Skus @('EXCHANGEENTERPRISE', 'EXCHANGEARCHIVE') -Stamped)) }
        foreach ($sku in @('EXCHANGEENTERPRISE', 'EXCHANGEARCHIVE')) {
            Test-SkuClaimedByPrior -PriorResults $prior -Tags @('DORMANT') -Sku $sku -HoldSafe | Should -BeFalse -Because "$sku is on the seat while the hold stands"
        }
    }

    It 'the DEFAULT is unchanged: the same stamped removal claims each SKU it names without the switch' {
        $prior = @{ DORMANT = @((New-NamedRec -Skus @('EXCHANGEENTERPRISE', 'EXCHANGEARCHIVE') -Stamped)) }
        foreach ($sku in @('EXCHANGEENTERPRISE', 'EXCHANGEARCHIVE')) {
            Test-SkuClaimedByPrior -PriorResults $prior -Tags @('DORMANT') -Sku $sku | Should -BeTrue
        }
    }

    It 'an unstamped rec beside a stamped one under the same tag still claims with the switch, and the stamped one alone does not' {
        $prior = @{ DORMANT = @(
            (New-NamedRec -Skus @('SPE_E3', 'VISIOCLIENT') -Stamped),
            (New-NamedRec -Skus @('VISIOCLIENT', 'TEAMS1'))
        ) }
        Test-SkuClaimedByPrior -PriorResults $prior -Tags @('DORMANT') -Sku 'VISIOCLIENT' -HoldSafe | Should -BeTrue -Because 'the unstamped rec names it'
        Test-SkuClaimedByPrior -PriorResults $prior -Tags @('DORMANT') -Sku 'TEAMS1' -HoldSafe | Should -BeTrue
        Test-SkuClaimedByPrior -PriorResults $prior -Tags @('DORMANT') -Sku 'SPE_E3' -HoldSafe | Should -BeFalse -Because 'only the stamped removal names it'
    }

    It 'an unstamped rec under another asked-for tag still claims with the switch' {
        $prior = @{
            DORMANT   = @((New-NamedRec -Skus @('SPE_E3') -Stamped))
            DUPLICATE = @((New-NamedRec -Skus @('SPE_E3')))
        }
        Test-SkuClaimedByPrior -PriorResults $prior -Tags @('DORMANT', 'DUPLICATE') -Sku 'SPE_E3' -HoldSafe | Should -BeTrue
    }

    It 'a stamp of $false is not a stamp, and a rec without Metadata reads as no stamp without throwing' {
        $prior = @{ DORMANT = @((New-NamedRec -Skus @('SPE_E3') -Stamped -StampValue $false)) }
        Test-SkuClaimedByPrior -PriorResults $prior -Tags @('DORMANT') -Sku 'SPE_E3' -HoldSafe | Should -BeTrue
        $bare = @{ DORMANT = @([PSCustomObject]@{ Savings = 114 }) }
        Test-SkuClaimedByPrior -PriorResults $bare -Tags @('DORMANT') -Sku 'SPE_E3' -HoldSafe | Should -BeFalse
    }

    It 'the tag scope is unchanged: a stamped or unstamped rec under a tag that was not asked for is never read' {
        $prior = @{ DUPLICATE = @((New-NamedRec -Skus @('SPE_E3'))) }
        Test-SkuClaimedByPrior -PriorResults $prior -Tags @('DORMANT') -Sku 'SPE_E3' -HoldSafe | Should -BeFalse
    }
}

# ============================================================
# Round-2 batch D wave D1 -- BF-111
# ============================================================
Describe '2026-08-28 catalogue-gap pass -- the three new 0.00 rows and their suppression-gate reach' {
    # WHY THIS EXISTS. Adding an explicit 0.00 row is NOT inert data. SkuInventory.psm1:135-138
    # and Helpers.psm1's Initialize-SkuData both build FreeSkuSet from exactly the pricing rows whose value
    # is 0 -- a SKU with NO row is never in it. So pricing a free product at 0.00 moves it
    # unpriced -> priced-free, and Test-IdentityOnlyLicenseStack excludes FreeSkuSet members from
    # its paid-SKU test. That WIDENS a suppression gate feeding 030/040/050/280, and this
    # helper's own docstring warns that "widening a SUPPRESSION gate deletes findings when
    # wrong". The behaviour was previously asserted nowhere for these three SKUs.
    BeforeAll {
        # Self-contained on purpose: the file's other catalogue fixture ($script:d2Sku) is built
        # in a Describe that runs AFTER this one, so reusing it would read $null at Run time.
        $script:cg28Sku  = Initialize-SkuData -ScriptRoot (Split-Path -Parent $PSScriptRoot) -WarningAction SilentlyContinue
        $script:cg28Free = $script:cg28Sku.FreeSkuSet
        $script:cg28New  = @('CCIBOTS_PRIVPREV_VIRAL','Power_Pages_vTrial_for_Makers','Microsoft_Teams_Exploratory_Dept')
    }

    It 'each new 0.00 row is loaded as priced-free, not as unpriced' {
        foreach ($sku in $script:cg28New) {
            # Priced-free and unpriced are INDISTINGUISHABLE through Get-SkuMonthlyPrice (both
            # return 0) -- FreeSkuSet membership is the only thing that separates them, which is
            # exactly why this is asserted on the set and not on the price.
            $script:cg28Free.Contains($sku) | Should -BeTrue -Because "$sku carries an explicit 0.00 row, so it must load as priced-free"
        }
    }

    It 'the free-SKU set is built from explicit rows only -- a SKU with no row stays PAID' {
        # Non-vacuity + the discriminator for the test above: if FreeSkuSet were built from
        # "price resolves to 0" rather than "has a 0.00 row", every unpriced SKU would be in it
        # and the assertions here would pass for the wrong reason.
        (Get-SkuMonthlyPrice 'SPE_E5_CALLINGMINUTES') | Should -Be 0 -Because 'the probe must genuinely be unpriced'
        $script:cg28Free.Contains('SPE_E5_CALLINGMINUTES') | Should -BeFalse -Because 'an unpriced SKU resolves to 0 but must NOT count as free'
    }

    It 'DECLARED CONSEQUENCE: an identity seat co-holding one of these now reads as identity-only' {
        # This is the behaviour change the catalogue rows ship, pinned so it is a decision on
        # the record rather than a side effect nobody wrote down. Direction is deliberate and
        # matches the products already on the list -- TEAMS_EXPLORATORY, FLOW_FREE, POWERAPPS_VIRAL
        # and FLOW_P2_VIRAL are all already 0.00 on master, and these three are the departmental
        # and viral-trial spellings of that same class.
        foreach ($sku in $script:cg28New) {
            (Test-IdentityOnlyLicenseStack -SkuList @('AAD_PREMIUM', $sku) -FreeSkuSet $script:cg28Free) |
                Should -BeTrue -Because "a free $sku alongside a paid identity SKU leaves the stack identity-only"
        }
    }

    It 'and the gate still OPENS on a genuinely paid co-held workload SKU' {
        # The killing mutant for the It above: if FreeSkuSet swallowed everything, this would
        # also return true and the widening would be unbounded rather than scoped to free SKUs.
        foreach ($sku in $script:cg28New) {
            (Test-IdentityOnlyLicenseStack -SkuList @('AAD_PREMIUM', $sku, 'STANDARDPACK') -FreeSkuSet $script:cg28Free) |
                Should -BeFalse -Because 'a paid workload SKU must still break the identity-only test'
        }
    }
}

Describe 'PR C (C3) -- the two Fabric F64 capacity price rows are priced, never free (Sol verdict 6)' {
    # WHY THIS EXISTS. FreeSkuSet is built from exactly the pricing rows whose value is 0.00
    # (SkuInventory.psm1:135-138, Helpers.psm1 Initialize-SkuData -- the PR #207 rule), so a
    # FABRIC_F64 row priced 0.00 "until Bruno supplies the figure" would have joined it and
    # called a capacity PURCHASE free in every generic SKU test that walks the set. The rows
    # ship priced (Azure pricing page, West Europe, EUR, read 2026-09-03), and this pins that
    # they stay strictly above zero and outside the set; the reservation price is pinned
    # below pay-as-you-go so a swapped pair of figures fails loudly.
    BeforeAll {
        $script:c3Sku  = Initialize-SkuData -ScriptRoot (Split-Path -Parent $PSScriptRoot) -WarningAction SilentlyContinue
        $script:c3Free = $script:c3Sku.FreeSkuSet
    }

    It 'FABRIC_F64 and FABRIC_F64_RESERVED are priced strictly above zero and sit outside FreeSkuSet' {
        foreach ($sku in @('FABRIC_F64', 'FABRIC_F64_RESERVED')) {
            (Get-SkuMonthlyPrice $sku) | Should -BeGreaterThan ([decimal]0) -Because "$sku ships priced -- an absent row would resolve to 0 and a 0.00 row would read as free"
            $script:c3Sku.MonthlyPrices.ContainsKey($sku) | Should -BeTrue -Because "$sku must be a real row, not an absent one resolving to 0"
            $script:c3Free.Contains($sku) | Should -BeFalse -Because "a capacity purchase must never read as a free SKU"
        }
    }

    It 'the reservation price is below the pay-as-you-go price (live price list)' {
        (Get-SkuMonthlyPrice 'FABRIC_F64_RESERVED') | Should -BeLessThan (Get-SkuMonthlyPrice 'FABRIC_F64') -Because 'a one- or three-year reservation lists below pay-as-you-go; a swapped pair would invert the break-even clause'
    }

    It 'the two F64 prices are pinned EXACTLY (CodeRabbit PR #246 round 1)' {
        # The > 0 and ordering pins above would still pass a pair re-priced to 1.00 / 0.50,
        # which would silently move the customer break-even count. Azure pricing page, West
        # Europe, EUR, read 2026-09-03: a price change is a DELIBERATE catalogue edit that
        # updates these two literals in the same commit. An exact -Be on a literal is
        # mutation-sensitive by construction -- any other value in the CSV row fails it.
        (Get-SkuMonthlyPrice 'FABRIC_F64')          | Should -Be ([decimal]8825.69)
        (Get-SkuMonthlyPrice 'FABRIC_F64_RESERVED') | Should -Be ([decimal]5248.15)
    }
}

Describe 'BF-111 -- Test-IdentityOnlyLicenseStack recognises Entra ID Governance P2' {
    # ENTRA_ID_GOVERNANCE_P2 was the one identity SKU missing from the helper's list. It is a
    # real, independently-held partnumber (060-AdminReview.ps1:43-44 already classes it with
    # AAD_PREMIUM_P2 / ENTRA_SUITE / ENTRA_ID_GOVERNANCE as identity/PIM-class, and
    # 200-EntraP2Downgrade treats it as a P2-prerequisite holder), and like every other member
    # it grants no Exchange/Teams/OneDrive/SharePoint workload. The omission made the helper's
    # four consumers (030:135, 040:151, 050:59, 280:82) read a Governance-P2-only seat's
    # expected zero workload activity as waste.
    BeforeAll {
        $script:govP2Free = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    }

    It 'Reads a Governance-P2-only stack as identity-only' {
        (Test-IdentityOnlyLicenseStack -SkuList @('ENTRA_ID_GOVERNANCE_P2') -FreeSkuSet $script:govP2Free) | Should -BeTrue
    }

    It 'Reads Governance P2 alongside another identity SKU as identity-only' {
        (Test-IdentityOnlyLicenseStack -SkuList @('AAD_PREMIUM_P2','ENTRA_ID_GOVERNANCE_P2') -FreeSkuSet $script:govP2Free) | Should -BeTrue
    }

    It 'NON-VACUITY CONTROL: a workload SKU beside Governance P2 is still NOT identity-only' {
        # Without this the positives above would also pass a broken helper that returned $true
        # for everything.
        (Test-IdentityOnlyLicenseStack -SkuList @('ENTRA_ID_GOVERNANCE_P2','STANDARDPACK') -FreeSkuSet $script:govP2Free) | Should -BeFalse
    }

    It 'DRIFT GUARD: every SKU 060-AdminReview treats as identity/PIM-class and that this helper claims to cover is present' {
        # Not a blanket comparison against 060's list -- that list is deliberately wider (it
        # includes Intune, RMS, Defender add-ons and the viral/free SKUs, none of which are
        # identity-class for this helper's purpose). This pins the four Entra names only, which
        # is the family the helper's own synopsis enumerates.
        foreach ($sku in @('AAD_PREMIUM','AAD_PREMIUM_P2','ENTRA_ID_GOVERNANCE','ENTRA_ID_GOVERNANCE_P2','ENTRA_SUITE')) {
            (Test-IdentityOnlyLicenseStack -SkuList @($sku) -FreeSkuSet $script:govP2Free) |
                Should -BeTrue -Because "$sku is an Entra identity SKU that grants no M365 workload"
        }
    }
}

# ============================================================
# cubic PR #167 round 1 -- BF-111's spelling class, completed.
#
# The review asked for two spellings. One is real and is added; the other does not exist in
# the catalogue at all and is declined here in code, so the evidence outlives the PR thread.
# The rest of this Describe exists because a half-closed spelling class is the drift the
# repo bans: the list already claimed to cover Entra ID Governance, Governance P2 and the
# Entra Suite, and Microsoft ships each of those under more than one partnumber.
#
# Widening this list widens a SUPPRESSION gate in four scenarios (030/040/050/280), so the
# error it can cause is a DELETED finding, not merely a wrong one. That is why the scope is
# spellings of products ALREADY on the list -- a different spelling of a product this list
# already asserts is identity-only cannot be less identity-only -- and why the sovereign and
# EDU variants of the OTHER members are deliberately left out for their own decision.
# ============================================================
Describe 'cubic PR #167 r1 -- BF-111 spelling class: every catalogue spelling of the listed Entra products' {
    BeforeAll {
        $script:c1SkuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue
        $script:c1Free = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $script:c1Added = @(
            'ENTRA_ID_GOVERNANCE_FLW',
            'ENTRA_ID_GOVERNANCE_P2_FLW',
            'Microsoft_Entra_ID_Governance',
            'ENTRA_SUITE_FLW',
            'Microsoft_Entra_Suite'
        )
    }

    It 'Each newly recognised spelling reads a single-SKU stack as identity-only' {
        foreach ($sku in $script:c1Added) {
            (Test-IdentityOnlyLicenseStack -SkuList @($sku) -FreeSkuSet $script:c1Free) |
                Should -BeTrue -Because "$sku grants no Exchange/Teams/OneDrive/SharePoint workload"
        }
    }

    It 'NON-VACUITY CONTROL: each one beside a workload SKU is still NOT identity-only' {
        # Without this the positives above would also pass a helper that returned $true for
        # anything at all.
        foreach ($sku in $script:c1Added) {
            (Test-IdentityOnlyLicenseStack -SkuList @($sku, 'STANDARDPACK') -FreeSkuSet $script:c1Free) |
                Should -BeFalse -Because "$sku beside Office 365 E1 is a mixed stack"
        }
    }

    It 'CATALOGUE PIN: every added spelling is a real partnumber, not an invented one' {
        # The SKU-naming rule: Learn and the shipped catalogue are the only sources. A literal
        # list is only as trustworthy as the evidence that each literal exists.
        foreach ($sku in $script:c1Added) {
            $script:c1SkuData.FriendlyNames.ContainsKey($sku) |
                Should -BeTrue -Because "$sku must exist in M365SkuData.json to belong on the list"
        }
    }

    It 'DECLINED HALF: the long-form Governance P2 spelling the review asked for does not exist anywhere in the catalogue' {
        # cubic's first comment proposed 'Microsoft_Entra_ID_Governance_P2'. Microsoft ships a
        # long-form spelling of Governance (Microsoft_Entra_ID_Governance) and a short-form
        # spelling of Governance P2 (ENTRA_ID_GOVERNANCE_P2), but not the combination -- so
        # adding it would have been an invented partnumber. Asserted against every section a
        # partnumber can appear in, so a future catalogue addition flips this test rather than
        # silently leaving the gap open.
        $absent = 'Microsoft_Entra_ID_Governance_P2'
        $script:c1SkuData.FriendlyNames.ContainsKey($absent) | Should -BeFalse
        $script:c1SkuData.SuiteIncludes.ContainsKey($absent) | Should -BeFalse
        $script:c1SkuData.PlanCapabilityAliases.ContainsKey($absent) | Should -BeFalse
        # Non-vacuity: the same three probes must find the spelling that IS real.
        $script:c1SkuData.FriendlyNames.ContainsKey('Microsoft_Entra_ID_Governance') | Should -BeTrue
    }

    It 'MECHANISM PIN: canonicalising first would have moved none of them -- the alias map has no Governance or Entra Suite entry' {
        # The review offered "or canonicalize the SKU before this membership test" as an
        # alternative to literals. It is not one: planCapabilityAliases carries no entry for
        # any spelling in this family, so an alias hop resolves each to itself and changes
        # nothing. This is the measured basis for keeping BF-111's literal-list decision.
        foreach ($sku in $script:c1Added) {
            (Resolve-SkuCanonicalBase -Sku $sku -SkuData $script:c1SkuData) |
                Should -Be $sku -Because "$sku has no alias entry, so a hop is a no-op for it"
        }
        # Non-vacuity: the hop demonstrably DOES move a SKU that has an alias entry, so the
        # assertions above are testing a real mechanism rather than a broken resolver.
        (Resolve-SkuCanonicalBase -Sku 'Microsoft_365_E3_(no_Teams)' -SkuData $script:c1SkuData) |
            Should -Not -Be 'Microsoft_365_E3_(no_Teams)'
    }

    It 'LIVE-GAP PIN: an unpriced spelling counts as PAID, so each addition really does change the gate' {
        # The additions would be dead weight if these spellings were treated as free, because
        # the helper only inspects PAID SkuList entries. They are not: SkuInventory.psm1:135-138
        # builds FreeSkuSet exclusively from pricing rows whose value is 0, so a partnumber with
        # NO pricing row is never in it. Rebuilt here exactly that way rather than asserted.
        $freeLikeInventory = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($k in $script:c1SkuData.MonthlyPrices.Keys) {
            if ([decimal]$script:c1SkuData.MonthlyPrices[$k] -eq 0) { [void]$freeLikeInventory.Add($k) }
        }
        $freeLikeInventory.Count | Should -BeGreaterThan 0 -Because 'non-vacuity: a set built from nothing would pass trivially'
        foreach ($sku in $script:c1Added) {
            $freeLikeInventory.Contains($sku) |
                Should -BeFalse -Because "$sku is not zero-priced, so it reaches the identity test as a paid SKU"
            # And with that realistic free set, the helper still reads the seat as identity-only.
            (Test-IdentityOnlyLicenseStack -SkuList @($sku) -FreeSkuSet $freeLikeInventory) | Should -BeTrue
        }
    }

    It 'THE STEP-UP IS ON THE LIST: priced 7.80 since 2026-10-11, it is a paid identity licence -- identity-only alone and beside Entra ID P2' {
        # It was the one spelling of this family deliberately kept OFF the list: its row was a 0.00
        # placeholder (BF-034), so a zero-priced SKU was filtered out before the membership check ever
        # ran and an entry would have been dead weight. Priced, it reaches the test as a PAID licence,
        # and a P2 + Step-Up seat would read as holding a workload licence unless it is listed.
        $stepUp = 'Microsoft_Entra_Suite_Step_Up_for_Microsoft_Entra_ID_P2'
        $script:c1SkuData.FriendlyNames.ContainsKey($stepUp) | Should -BeTrue -Because 'non-vacuity: the spelling must exist'
        [decimal](Get-SkuMonthlyPrice $stepUp) | Should -Be ([decimal]7.80)
        # The free set rebuilt the way SkuInventory builds it (rows whose value is 0), as the LIVE-GAP PIN above does.
        $freeLikeInventory = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($k in $script:c1SkuData.MonthlyPrices.Keys) {
            if ([decimal]$script:c1SkuData.MonthlyPrices[$k] -eq 0) { [void]$freeLikeInventory.Add($k) }
        }
        $freeLikeInventory.Count | Should -BeGreaterThan 0 -Because 'non-vacuity: a set built from nothing would pass trivially'
        $freeLikeInventory.Contains($stepUp) | Should -BeFalse -Because 'priced above zero, so it reaches the identity test as a paid SKU'
        (Test-IdentityOnlyLicenseStack -SkuList @($stepUp) -FreeSkuSet $freeLikeInventory) | Should -BeTrue
        (Test-IdentityOnlyLicenseStack -SkuList @('AAD_PREMIUM_P2', $stepUp) -FreeSkuSet $freeLikeInventory) | Should -BeTrue
        # CONTROL: beside a workload SKU it is a mixed stack, so the list does not read every stack as identity-only.
        (Test-IdentityOnlyLicenseStack -SkuList @($stepUp, 'STANDARDPACK') -FreeSkuSet $freeLikeInventory) | Should -BeFalse
    }

    It 'The pre-existing members are untouched, and a free-only or empty stack is still not identity-only' {
        foreach ($sku in @('AAD_PREMIUM','AAD_PREMIUM_P2','ENTRA_ID_GOVERNANCE','ENTRA_ID_GOVERNANCE_P2','ENTRA_SUITE','EMS','EMSPREMIUM','IDENTITY_THREAT_PROTECTION','IDENTITY_THREAT_PROTECTION_FOR_EMS_E5')) {
            (Test-IdentityOnlyLicenseStack -SkuList @($sku) -FreeSkuSet $script:c1Free) | Should -BeTrue -Because "$sku is a pre-existing member"
        }
        $freeSet = [System.Collections.Generic.HashSet[string]]::new([string[]]@('FLOW_FREE'), [StringComparer]::OrdinalIgnoreCase)
        (Test-IdentityOnlyLicenseStack -SkuList @('FLOW_FREE') -FreeSkuSet $freeSet) | Should -BeFalse
        (Test-IdentityOnlyLicenseStack -SkuList @() -FreeSkuSet $script:c1Free) | Should -BeFalse
    }
}

Describe 'Wave 3 / BF-076 -- SPE_E3_RPA1 is not a Copilot add-on in the shared SkuData lists' {
    BeforeAll {
        $script:w3SkuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
    }

    It 'CopilotProductivitySkus does not carry SPE_E3_RPA1 (an EUR 84.00/mo E3 suite, not an add-on)' {
        # The list is consumed by 026 / 050 / 100 and by Get-CopilotCoHeldNote. Only the
        # first and last filtered it locally, so 100 priced the suite as a Copilot seat
        # (COPILOT_RECLAIM at EUR 1008.00/yr, Confidence High) and 050 rendered a false
        # "holds a Copilot license" note. 025-NonHumanPremium owns this SKU.
        @($script:w3SkuData.CopilotProductivitySkus) | Should -Not -Contain 'SPE_E3_RPA1'
    }

    It 'The genuine Copilot spellings are still on the canonical lists (non-vacuity)' {
        # Without this, the assertion above would also pass if the whole list were emptied.
        @($script:w3SkuData.CopilotProductivitySkus) | Should -Contain 'Microsoft_365_Copilot'
        @($script:w3SkuData.CopilotBusinessSkus)     | Should -Contain 'Microsoft_365_Copilot_Business'
    }

    It 'The Copilot Business list carries the tenant spelling MICROSOFT_365_COPILOT_FOR_BUSINESS beside Microsoft_365_Copilot_Business, and only that list (2026-10-01)' {
        @($script:w3SkuData.CopilotBusinessSkus)     | Should -Contain 'MICROSOFT_365_COPILOT_FOR_BUSINESS'
        @($script:w3SkuData.CopilotBusinessSkus)     | Should -Contain 'Microsoft_365_Copilot_Business'
        @($script:w3SkuData.CopilotProductivitySkus) | Should -Not -Contain 'MICROSOFT_365_COPILOT_FOR_BUSINESS' -Because 'the Business edition is held to the Business-base rule, not the broad prerequisite list'
    }

    It 'SPE_E3_RPA1 is still absent from CopilotQualifyingSkus -- the two facts must agree' {
        # This is WHY the entry was a defect and not merely untidy: an RPA1-only holder
        # tripped COPILOT_PREREQUISITE, which asserted at Confidence High that no
        # qualifying base was detected -- about a full E3 suite. Removing it from the
        # productivity list is what makes the two lists consistent.
        @($script:w3SkuData.CopilotQualifyingSkus) | Should -Not -Contain 'SPE_E3_RPA1'
    }

    It 'SPE_E3_RPA1 is still priced and named, so 025 can quote it (the SKU itself is not being retired)' {
        (Get-SkuMonthlyPrice 'SPE_E3_RPA1') | Should -BeGreaterThan 0
        (Resolve-SkuFriendlyName 'SPE_E3_RPA1') | Should -Not -Be 'SPE_E3_RPA1'
    }
}

Describe 'DEAD-002 -- Initialize-SkuData no longer carries the rule-pack payload' {
    BeforeAll {
        $repoRoot = Split-Path $PSScriptRoot -Parent
        $script:d2Sku = Initialize-SkuData -ScriptRoot $repoRoot -WarningAction SilentlyContinue
    }

    It 'returns no RulePackData / ManualRules / RulePackDocs keys' {
        $script:d2Sku.ContainsKey('RulePackData') | Should -BeFalse
        $script:d2Sku.ContainsKey('ManualRules')  | Should -BeFalse
        $script:d2Sku.ContainsKey('RulePackDocs') | Should -BeFalse
    }

    It 'still loads the SKU catalogue (positive control -- the removal must not gut the function)' {
        $script:d2Sku.SkuDataLoaded | Should -BeTrue
        $script:d2Sku.MonthlyPrices.Count | Should -BeGreaterThan 50
    }

    It 'no longer exposes a -RulePackPath parameter' {
        (Get-Command Initialize-SkuData).Parameters.ContainsKey('RulePackPath') | Should -BeFalse
    }
}

Describe 'OPT-003 -- Get-WinningRecommendation is the canonical winner selection' {
    It 'returns $null for null and empty input' {
        Get-WinningRecommendation -Recommendations $null | Should -BeNullOrEmpty
        Get-WinningRecommendation -Recommendations @() | Should -BeNullOrEmpty
    }

    It 'picks the lowest Priority' {
        $a = [pscustomobject]@{ Priority = 50;  Category = 'Later' }
        $b = [pscustomobject]@{ Priority = 10;  Category = 'Winner' }
        $c = [pscustomobject]@{ Priority = 170; Category = 'Last' }
        (Get-WinningRecommendation -Recommendations @($a, $b, $c)).Category | Should -Be 'Winner'
    }

    It 'first-encountered wins on a Priority tie (the 170-StorageWarnings contract)' {
        $first  = [pscustomobject]@{ Priority = 170; Category = 'Mailbox Storage' }
        $second = [pscustomobject]@{ Priority = 170; Category = 'Storage Warning' }
        (Get-WinningRecommendation -Recommendations @($first, $second)).Category | Should -Be 'Mailbox Storage'
    }

    It 'handles a single unwrapped object' {
        $a = [pscustomobject]@{ Priority = 10; Category = 'Solo' }
        (Get-WinningRecommendation -Recommendations $a).Category | Should -Be 'Solo'
    }
}

Describe 'Get-DesktopActivationCount (FU-12)' {
    # The Windows + Mac sum 080's GUARD 2 and 082 have always done, extracted so 190/255 read
    # the activations report through one implementation instead of a fourth copy (the BF-008
    # drift class). Fails OPEN to 0 on every absent input, because a throw inside a scenario
    # Evaluate block is swallowed by ScenarioEngine and would delete the user's whole
    # assessment rather than just a note.
    It 'Sums Windows and Mac activations across rows for the named user' {
        $lk = @{ Activations = @{ 'a@x.com' = @(
            [PSCustomObject]@{ 'Product Type' = 'Microsoft 365 Apps for enterprise'; 'Windows' = 2; 'Mac' = 1 },
            [PSCustomObject]@{ 'Product Type' = 'Office 365 ProPlus'; 'Windows' = 3; 'Mac' = 0 }
        ) } }
        Get-DesktopActivationCount -Lookups $lk -Upn 'a@x.com' | Should -Be 6
    }

    It 'Ignores rows whose Product Type is not an Office desktop product' {
        $lk = @{ Activations = @{ 'a@x.com' = @(
            [PSCustomObject]@{ 'Product Type' = 'Project Plan 3'; 'Windows' = 5; 'Mac' = 5 }
        ) } }
        Get-DesktopActivationCount -Lookups $lk -Upn 'a@x.com' | Should -Be 0
    }

    It 'Returns 0 for a user with no activation rows, an empty lookup, or a null lookup' {
        $lk = @{ Activations = @{ 'someone@x.com' = @() } }
        Get-DesktopActivationCount -Lookups $lk -Upn 'a@x.com' | Should -Be 0
        Get-DesktopActivationCount -Lookups @{} -Upn 'a@x.com' | Should -Be 0
        Get-DesktopActivationCount -Lookups $null -Upn 'a@x.com' | Should -Be 0
    }

    It 'Returns 0 rather than throwing on a blank or null UPN (a throw inside Evaluate is swallowed and would delete the assessment)' {
        $lk = @{ Activations = @{ 'a@x.com' = @([PSCustomObject]@{ 'Product Type' = 'Office'; 'Windows' = 1; 'Mac' = 0 }) } }
        Get-DesktopActivationCount -Lookups $lk -Upn '' | Should -Be 0
        Get-DesktopActivationCount -Lookups $lk -Upn $null | Should -Be 0
    }

    It 'Matches the UPN case-insensitively, as every other partnumber/UPN lookup in this codebase does' {
        $lk = @{ Activations = @{ 'a@x.com' = @([PSCustomObject]@{ 'Product Type' = 'M365 Apps'; 'Windows' = 4; 'Mac' = 0 }) } }
        Get-DesktopActivationCount -Lookups $lk -Upn 'A@X.COM' | Should -Be 4
    }

    It 'Tolerates a non-dictionary Activations value instead of throwing' {
        Get-DesktopActivationCount -Lookups @{ Activations = 'not a lookup' } -Upn 'a@x.com' | Should -Be 0
    }
}

Describe 'Get-LoaCountPhrase (PR-A pluralization)' {
    It 'renders singular at count 1' { Get-LoaCountPhrase -Count 1 -Singular 'day' | Should -BeExactly '1 day' }
    It 'renders default plural otherwise' { Get-LoaCountPhrase -Count 5 -Singular 'day' | Should -BeExactly '5 days' }
    It 'renders zero as plural' { Get-LoaCountPhrase -Count 0 -Singular 'add-on' | Should -BeExactly '0 add-ons' }
    It 'honors an explicit plural' { Get-LoaCountPhrase -Count 2 -Singular 'mailbox' -Plural 'mailboxes' | Should -BeExactly '2 mailboxes' }
}

# ============================================================================
# Get-LicenseGroupNote (A6, Bruno's card review 2026-09-02)
#
# The defect it fixes: 176's Power BI card printed ctx.LicenseGroups, which is EVERY group
# assigning ANY licence to the account. On run 20260902_201750 that was five groups -- a
# Business Premium + Teams Phone group, Project Plan 3, Visio, the Pro group, and one
# unresolved group id -- on a card about one Power BI licence. 115 and 165 ask stack-wide
# questions and keep reading the stack-wide string; a per-licence card needs a per-licence
# answer, which is what ctx.LicenseGroupsBySku carries and this helper renders.
# ============================================================================
Describe 'Get-LicenseGroupNote (A6 -- SKU-precise group-assignment note)' {
    BeforeAll {
        # Resolve-SkuFriendlyName reads the module-scoped $script:SkuData, so the catalogue
        # has to be loaded for the friendly-name half of the sentence to be real.
        Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue | Out-Null
    }

    function script:New-GroupNoteCtx {
        param([hashtable]$Map)
        return [PSCustomObject]@{ LicenseGroupsBySku = $Map }
    }

    It 'Renders one group as the singular "group"' {
        $n = Get-LicenseGroupNote -Ctx (New-GroupNoteCtx @{ 'POWER_BI_PRO' = [string[]]@('LICP_PowerBI_Pro') }) -Sku 'POWER_BI_PRO'
        $n | Should -BeExactly ' The Power BI Pro license is assigned through the group LICP_PowerBI_Pro; change the group membership, not the user.'
    }

    It 'Renders two groups with a plain conjunction' {
        $n = Get-LicenseGroupNote -Ctx (New-GroupNoteCtx @{ 'POWER_BI_PRO' = [string[]]@('Grp_A', 'Grp_B') }) -Sku 'POWER_BI_PRO'
        $n | Should -BeExactly ' The Power BI Pro license is assigned through the groups Grp_A and Grp_B; change the group membership, not the user.'
    }

    It 'Renders three groups in the Oxford form, never "A and B and C"' {
        # Get-TeamsDependentAddonNote's rule (PR-A): a flat -join ' and ' renders
        # "X and Y and Z" from three, in a sweep whose subject is grammar.
        $n = Get-LicenseGroupNote -Ctx (New-GroupNoteCtx @{ 'POWER_BI_PRO' = [string[]]@('Grp_A', 'Grp_B', 'Grp_C') }) -Sku 'POWER_BI_PRO'
        $n | Should -BeExactly ' The Power BI Pro license is assigned through the groups Grp_A, Grp_B, and Grp_C; change the group membership, not the user.'
        $n | Should -Not -Match 'Grp_A and Grp_B and Grp_C'
    }

    It 'Says the lookup failed instead of printing a bare group id' {
        # UserContext carries the raw object id when GroupNameCache had no name for it. A bare
        # GUID on a customer card reads as a group NAMED that, so the note says what happened.
        $n = Get-LicenseGroupNote -Ctx (New-GroupNoteCtx @{ 'POWER_BI_PRO' = [string[]]@('efc62fa7-a028-4819-b519-73dbd720ee84') }) -Sku 'POWER_BI_PRO'
        $n | Should -BeExactly ' The Power BI Pro license is assigned through the group an unnamed group (id efc62fa7-a028-4819-b519-73dbd720ee84); change the group membership, not the user.'
    }

    It 'Mixes a named group and an unresolved id in the same sentence' {
        $n = Get-LicenseGroupNote -Ctx (New-GroupNoteCtx @{ 'POWER_BI_PRO' = [string[]]@('LICP_PowerBI_Pro', 'efc62fa7-a028-4819-b519-73dbd720ee84') }) -Sku 'POWER_BI_PRO'
        $n | Should -BeExactly ' The Power BI Pro license is assigned through the groups LICP_PowerBI_Pro and an unnamed group (id efc62fa7-a028-4819-b519-73dbd720ee84); change the group membership, not the user.'
    }

    It 'Leaves a name that merely CONTAINS a guid alone -- only a whole-string id is unresolved' {
        # An admin may legitimately name a group after a project id. Only a value that IS a
        # bare GUID can be UserContext's "the cache had no name" state.
        $n = Get-LicenseGroupNote -Ctx (New-GroupNoteCtx @{ 'POWER_BI_PRO' = [string[]]@('Proj-efc62fa7-a028-4819-b519-73dbd720ee84-Pro') }) -Sku 'POWER_BI_PRO'
        $n | Should -Match ([regex]::Escape('the group Proj-efc62fa7-a028-4819-b519-73dbd720ee84-Pro;'))
        $n | Should -Not -Match 'an unnamed group'
    }

    It 'Names the licence from the catalogue, not the raw partnumber' {
        $n = Get-LicenseGroupNote -Ctx (New-GroupNoteCtx @{ 'VISIOCLIENT' = [string[]]@('Grp_V') }) -Sku 'VISIOCLIENT'
        $n | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName 'VISIOCLIENT')))
        $n | Should -Not -Match 'VISIOCLIENT'
    }

    It 'Returns EMPTY for a SKU that is not group-assigned, and for every unusable context' {
        # Every caller splices the result unconditionally, so the absent states must return ''
        # rather than $null -- and none of them may throw inside a scenario Evaluate, where
        # ScenarioEngine would swallow the exception into a missing assessment.
        $map = @{ 'POWER_BI_PRO' = [string[]]@('LICP_PowerBI_Pro') }
        (Get-LicenseGroupNote -Ctx (New-GroupNoteCtx $map) -Sku 'VISIOCLIENT') | Should -BeExactly ''
        (Get-LicenseGroupNote -Ctx (New-GroupNoteCtx @{}) -Sku 'POWER_BI_PRO') | Should -BeExactly ''
        (Get-LicenseGroupNote -Ctx (New-GroupNoteCtx $null) -Sku 'POWER_BI_PRO') | Should -BeExactly ''
        (Get-LicenseGroupNote -Ctx $null -Sku 'POWER_BI_PRO') | Should -BeExactly ''
        # A context built by an older [UserContext] has no such property at all.
        (Get-LicenseGroupNote -Ctx ([PSCustomObject]@{ LicenseGroups = 'LICP_PowerBI_Pro' }) -Sku 'POWER_BI_PRO') | Should -BeExactly ''
        # A present entry holding nothing usable is the same answer as an absent one.
        (Get-LicenseGroupNote -Ctx (New-GroupNoteCtx @{ 'POWER_BI_PRO' = [string[]]@('', '   ') }) -Sku 'POWER_BI_PRO') | Should -BeExactly ''
        { Get-LicenseGroupNote -Ctx $null -Sku 'POWER_BI_PRO' } | Should -Not -Throw
    }

    It 'Matches the SKU key case-insensitively, like every other partnumber read' {
        $n = Get-LicenseGroupNote -Ctx (New-GroupNoteCtx @{ 'POWER_BI_PRO' = [string[]]@('LICP_PowerBI_Pro') }) -Sku 'power_bi_pro'
        $n | Should -Match 'LICP_PowerBI_Pro'
    }

    It 'Opens with a space and a capital, and closes with a period -- the renderers bullet it' {
        # Both dashboards split a body on (?<=[.!?])\s+(?=[A-Z0-9]) case-SENSITIVELY, so a
        # lowercase-initial sentence GLUES onto the previous bullet (the PR #107 class).
        $n = Get-LicenseGroupNote -Ctx (New-GroupNoteCtx @{ 'POWER_BI_PRO' = [string[]]@('LICP_PowerBI_Pro') }) -Sku 'POWER_BI_PRO'
        $n | Should -MatchExactly '^ [A-Z]'
        $n | Should -Match '\.$'
        # One sentence, so exactly one bullet after the renderers' own separator rewrites.
        $body = ($n.Trim() -replace '\s*--\s*', ', ') -replace ';\s*', ', '
        @($body -csplit '(?<=[.!?])\s+(?=[A-Z0-9])').Count | Should -Be 1
    }

    It 'Rejects a blank SKU rather than silently answering for nothing' {
        { Get-LicenseGroupNote -Ctx (New-GroupNoteCtx @{}) -Sku '' } | Should -Throw
    }
}

# ============================================================================
# Format-PolicyNameBulletSentences (Task F, owner request 2026-08-28)
#
# The whole point of this helper is that its output SPLITS -- one bullet per policy in
# both dashboards. So the tests below are in two halves: the shape of the string, and
# the shape of the string AFTER the renderers' splitter has run over it. The second
# half is the one that can actually fail for a real reason, because the splitter is
# case-SENSITIVE and a sentence not beginning [A-Z0-9] silently GLUES onto the previous
# bullet instead of starting a new one (the PR #107 class).
# ============================================================================
Describe 'Format-PolicyNameBulletSentences -- one sentence per policy name' {
    BeforeAll {
        # The renderers' sentence splitter, mirrored from
        # tests/AssessmentTextBudget.Tests.ps1's $ToStaticSentences (which in turn mirrors
        # tools/Measure-AssessmentText.ps1 and M365-Heatmap.ps1's formatRecBody):
        # cleanBody's separator rewrites first, then a case-SENSITIVE split. -csplit is
        # load-bearing -- PowerShell's -split is case-insensitive by default and would
        # break where the dashboards glue, hiding exactly the defect this helper prevents.
        $script:fpSplit = {
            param([string]$Text)
            $t = "$Text".Trim()
            $t = $t -replace "\s*$([char]0x2014)\s*", ', '
            $t = $t -replace '\s*--\s*', ', '
            $t = $t -replace ';\s*', ', '
            $t = $t -replace ',\s*,', ','
            $t = $t -replace '^,\s*', ''
            return @($t -csplit '(?<=[.!?])\s+(?=[A-Z0-9])')
        }
        $script:fpNames6 = @(
            'CA02 [MFA] AllApps:AllUsers:IPv6_or_Country'
            'CA03 [BLOCK] AllApps:AllUsers:Blocked_non_whitelisted_countries'
            'CA06 [MFA] FortiClient:All Users:Always enforce MFA when starting VPN'
            'CA07 [BLOCK] AllApps:AllUsers:Legacy authentication'
            'CA09 [MFA] Azure Management:Admins:Require MFA for Azure management'
            'Microsoft-managed: Multifactor authentication for admins accessing Microsoft Admin Portals'
        )
    }

    Context 'Shape' {
        It 'returns an empty string for an empty or null list -- callers splice it unconditionally' {
            Format-PolicyNameBulletSentences -Names @() -PolicyKind 'CA' | Should -BeExactly ''
            Format-PolicyNameBulletSentences -Names $null -PolicyKind 'CA' | Should -BeExactly ''
        }

        It 'renders a single name as one complete sentence' {
            Format-PolicyNameBulletSentences -Names @('Require MFA') -PolicyKind 'CA' |
                Should -BeExactly 'CA policy 1 of 1: "Require MFA". '
        }

        It 'numbers every name against the TOTAL and quotes each one WHOLE' {
            $out = Format-PolicyNameBulletSentences -Names $script:fpNames6 -PolicyKind 'CA'
            for ($i = 0; $i -lt 6; $i++) {
                # [regex]::Escape, not -BeLike: these names carry '[MFA]' / '[BLOCK]', which
                # a wildcard match reads as a character class and silently mismatches.
                $expected = "CA policy $($i + 1) of 6: `"$($script:fpNames6[$i])`"."
                $out | Should -Match ([regex]::Escape($expected)) -Because 'a policy name is an identifier -- it is never truncated'
            }
            # The verbose Microsoft-managed name carries its OWN colon; the surrounding
            # quotes are what keep it from reading as a second clause (PR-A D1).
            $out | Should -BeLike '*"Microsoft-managed: Multifactor authentication for admins accessing Microsoft Admin Portals".*'
        }

        It 'ends with a trailing space so a caller can splice it as ". ${sentences}Next sentence."' {
            $out = Format-PolicyNameBulletSentences -Names @('A', 'B') -PolicyKind 'CA'
            $out | Should -Match ' $'
            $out | Should -Not -Match '^\s' -Because 'the caller owns the space after its own headline period; a leading one would double it'
        }

        It 'caps at $Cap sentences and discloses the remainder as a COUNT, never a silent drop' {
            $names = 1..12 | ForEach-Object { "Policy $_" }
            $out = Format-PolicyNameBulletSentences -Names $names -PolicyKind 'CA' -Cap 8
            $out | Should -BeLike '*CA policy 8 of 12: "Policy 8".*'
            $out | Should -Not -BeLike '*Policy 9*'
            $out | Should -BeLike '*And 4 more CA policies apply.*'
        }

        It 'agrees its verb and noun with the overflow count (the PR-A "1 add-on(s)" class)' {
            $names = 1..9 | ForEach-Object { "Policy $_" }
            (Format-PolicyNameBulletSentences -Names $names -PolicyKind 'CA' -Cap 8) |
                Should -BeLike '*And 1 more CA policy applies.*'
        }

        It 'upper-cases the kind lead itself so a lowercase caller cannot produce a gluing sentence' {
            # The defensive half of the splitter contract: 110 passes 'risk-based CA'.
            $out = Format-PolicyNameBulletSentences -Names @('Sign-in risk high') -PolicyKind 'risk-based CA'
            $out | Should -BeExactly 'Risk-based CA policy 1 of 1: "Sign-in risk high". '
        }

        It 'keeps the caller''s own casing in the mid-sentence overflow tail' {
            $names = 1..9 | ForEach-Object { "Policy $_" }
            (Format-PolicyNameBulletSentences -Names $names -PolicyKind 'risk-based CA' -Cap 8) |
                Should -BeLike '*And 1 more risk-based CA policy applies.*'
        }
    }

    Context 'Splitter compatibility -- the output really does become one bullet per policy' {
        It 'a headline plus N names splits into exactly 1 + N rendered sentences' {
            $headline = 'User is targeted by 6 Conditional Access policies but has no Entra ID P1 entitlement.'
            $text = "$headline $(Format-PolicyNameBulletSentences -Names $script:fpNames6 -PolicyKind 'CA')"
            $parts = & $script:fpSplit $text
            $parts.Count | Should -Be 7 -Because 'one headline bullet plus one bullet per policy'
            $parts[0] | Should -BeExactly $headline
            for ($i = 1; $i -le 6; $i++) {
                $parts[$i] | Should -BeExactly "CA policy $i of 6: `"$($script:fpNames6[$i - 1])`"."
            }
        }

        It 'the over-cap tail is its own bullet too' {
            $names = 1..10 | ForEach-Object { "Policy $_" }
            $text = "Headline sentence here. $(Format-PolicyNameBulletSentences -Names $names -PolicyKind 'CA' -Cap 8)"
            $parts = & $script:fpSplit $text
            $parts.Count | Should -Be 10 -Because '1 headline + 8 capped names + 1 overflow count'
            $parts[-1] | Should -BeExactly 'And 2 more CA policies apply.'
        }

        It 'every emitted sentence begins with [A-Z0-9], so none can glue onto its predecessor' {
            $text = Format-PolicyNameBulletSentences -Names $script:fpNames6 -PolicyKind 'risk-based CA' -Cap 3
            foreach ($p in (& $script:fpSplit $text)) {
                $p | Should -Match '^[A-Z0-9]' -Because 'the renderers'' split regex requires [A-Z0-9] after the whitespace -- a quote or a lowercase word GLUES'
            }
            # Non-vacuity: the same detector really does fire on a gluing sentence.
            @(& $script:fpSplit 'One sentence. "quoted lead" follows.').Count | Should -Be 1
        }

        It 'the trailing-space form leaves the FOLLOWING sentence intact in both states' {
            # The empty state must not leave a double space, and the populated state must
            # not swallow the next sentence -- the two failure modes of the splice contract.
            $tail = 'Conditional Access requires Entra ID P1.'
            $empty = Format-PolicyNameBulletSentences -Names @() -PolicyKind 'CA'
            "Headline here. ${empty}$tail" | Should -BeExactly "Headline here. $tail"
            $one = Format-PolicyNameBulletSentences -Names @('Require MFA') -PolicyKind 'CA'
            $parts = & $script:fpSplit "Headline here. ${one}$tail"
            $parts.Count | Should -Be 3
            $parts[-1] | Should -BeExactly $tail
        }
    }
}

# ============================================================================
# Task L (owner request 2026-08-28) -- Get-MailboxFlowRecencyNote.
#
# The owner asked, of a card reading "0 sent / 102 received in 90d": what if more than
# half of those receives landed in the past week? Two verified facts bound what may be
# claimed, and these tests exist to keep both honest:
#
#   (1) getEmailActivityUserDetail carries AGGREGATE period counts only -- no
#       within-window distribution -- so the literal ">50% in the past week" is NOT
#       computable and must never be implied.
#   (2) office365ActiveUserDetail.exchangeLastActivityDate is "The date when user last
#       read or sent email" (Graph v1.0 resource reference; the admin-centre Exchange
#       activity report agrees: "the last time the user performed a read or send email
#       activity"). RECEIVE is a separate metric and does NOT set it -- which is the same
#       fact this repo already prints on these cards via FU-R2 / PR #206.
#
# So every sentence is about a SEND OR READ, never about mail arriving. A test below
# pins that vocabulary directly, because "still arriving as recently as <date>" is the
# single most natural -- and false -- way to word this feature.
# ============================================================================
Describe 'Task L -- Get-MailboxFlowRecencyNote (mail-flow recency on conversion cards)' {
    BeforeAll {
        $script:mfrNow = [datetime]::ParseExact('2026-08-28', 'yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture)
        $script:mfrTenant = @{ InactiveSignInDays = 30 }

        # A ctx stand-in: the helper's $Ctx is deliberately UNTYPED (Helpers.psm1 has no
        # `using module Classes.psm1`), and it reads exactly two members.
        function script:New-MfrCtx {
            param([string]$Date, [switch]$NoRow, [switch]$NoColumn, [string[]]$Missing = @())
            $row = if ($NoRow) { $null }
                   elseif ($NoColumn) { [PSCustomObject]@{ 'Teams Last Activity Date' = '2026-08-01' } }
                   else { [PSCustomObject]@{ 'Exchange Last Activity Date' = $Date } }
            return [PSCustomObject]@{ ActiveUser = $row; MissingDataSources = $Missing }
        }
        # A date exactly $Ago days before the pinned clock.
        function script:Get-MfrDate { param([int]$Ago) return $script:mfrNow.AddDays(-$Ago).ToString('yyyy-MM-dd') }
        function script:Get-MfrNote {
            param([int]$Ago, [hashtable]$Tenant = $script:mfrTenant)
            return Get-MailboxFlowRecencyNote -Ctx (New-MfrCtx -Date (Get-MfrDate $Ago)) -Tenant $Tenant -Now $script:mfrNow
        }
        # The rendered-word mirror (cleanBody's separator collapse, then whitespace tokens).
        $script:mfrWords = {
            param([string]$Text)
            $t = "$Text".Trim() -replace '\s*--\s*', ', ' -replace ';\s*', ', '
            return @($t -split '\s+' | Where-Object { $_ }).Count
        }
    }

    Context 'The five states' {
        It 'State 1 (no ActiveUserDetail row) names the cause and renders NO date' {
            $n = Get-MailboxFlowRecencyNote -Ctx (New-MfrCtx -NoRow) -Tenant $script:mfrTenant -Now $script:mfrNow
            $n | Should -BeExactly 'The usage reports carry no activity row for this mailbox, so how recently anyone sent or read from it could not be determined. '
            $n | Should -Not -Match '\d{4}-\d{2}-\d{2}' -Because 'a card with no row must never print a date'
            $n | Should -Not -Match '\bdays? ago\b' -Because 'no row means no day count either'
        }

        It 'State 1 also fires on the MissingDataSources marker alone (the two upstream signals are read together)' {
            # UserContext.psm1:284 stamps the marker on exactly `-not $au`, so upstream they
            # coincide -- but a fixture can set one and not the other, and reading only one
            # would let the other take a dated branch with no date to render.
            $n = Get-MailboxFlowRecencyNote -Ctx (New-MfrCtx -Date (Get-MfrDate 2) -Missing @('ActiveUserDetail')) -Tenant $script:mfrTenant -Now $script:mfrNow
            $n | Should -Match 'carry no activity row'
            $n | Should -Not -Match '\d{4}-\d{2}-\d{2}'
        }

        It 'State 2 (row present, blank date) states the MEASURED absence and why received mail leaves the date blank' {
            $n = Get-MailboxFlowRecencyNote -Ctx (New-MfrCtx -Date '') -Tenant $script:mfrTenant -Now $script:mfrNow
            # v0.9.205 (card-wording round): the owner's wording -- same fact, fewer words,
            # still FACT-ONLY (no preference clause), still a trailing space (SPLICE CONTRACT).
            $n | Should -BeExactly 'Received mail alone does not set Exchange''s last-activity date; only sending or reading does, so the date of last real use is unknown. '
            $n | Should -Match 'only sending or reading does' -Because 'without it a blank date reads as "no mail arrived", contradicting the receive counter in the card''s own headline'
            $n | Should -Not -Match '\d{4}-\d{2}-\d{2}'
            $n | Should -Match ' $' -Because 'the SPLICE CONTRACT: a trailing space and no leading one'
            $n | Should -Not -Match '(?i)consider|retire|convert' -Because 'FACT-ONLY: the note carries no preference clause'
        }

        It 'State 2 also covers a row that has no Exchange column at all, and does not throw' {
            { Get-MailboxFlowRecencyNote -Ctx (New-MfrCtx -NoColumn) -Tenant $script:mfrTenant -Now $script:mfrNow } | Should -Not -Throw
            (Get-MailboxFlowRecencyNote -Ctx (New-MfrCtx -NoColumn) -Tenant $script:mfrTenant -Now $script:mfrNow) |
                Should -Match 'only sending or reading does'
        }

        It 'State 4 (LIVE) dates the activity and STOPS -- no preference, like every dated state' {
            $n = Get-MfrNote -Ago 2
            $n | Should -BeExactly "The most recent send or read recorded on this mailbox is $(Get-MfrDate 2), 2 days ago, so the mailbox is in live use. "
            # CodeRabbit PR #219: this arm used to close "conversion preserves that, while
            # retiring it would break the senders feeding it" -- a directional preference, and
            # so the same NO PREFERENCE violation as the UNREAD arm, pointing the other way.
            # It fronted an Option 1 / Option 2 structure that deliberately presents both
            # paths. Pinned ABSENT in both directions so neither can come back.
            $n | Should -Not -Match 'conversion preserves'
            $n | Should -Not -Match 'retiring it would break'
            $n | Should -Not -Match 'senders feeding it'
        }

        It 'State 2 (UNREADABLE) names the parse failure and never claims a measured absence' {
            # CodeRabbit PR #219 / the RC2 class: a value WAS reported and this run could not
            # read it. Saying the reports "record no send or read" would assert a measurement
            # that never happened. Get-CopilotActiveApps in the same module holds the same
            # line -- an unreadable date leaves DaysAgo $null rather than becoming a value.
            foreach ($garbage in @('not-a-date', '??', '0000-00-00', 'N/A')) {
                $n = Get-MailboxFlowRecencyNote -Ctx (New-MfrCtx -Date $garbage) -Tenant $script:mfrTenant -Now $script:mfrNow
                $n | Should -BeExactly "The usage reports carry a last send or read date for this mailbox that could not be read, so how recently anyone worked it could not be determined. " `
                    -Because "'$garbage' is an unreadable value, not an absent one"
                $n | Should -Not -Match 'Received mail alone does not set' -Because "'$garbage' must not read as a MEASURED absence (the state-3 sentence)"
                $n | Should -Not -Match ([regex]::Escape($garbage)) -Because 'the raw report value must not reach two HTML dashboards unescaped'
                $n | Should -Not -Match '\d{4}-\d{2}-\d{2}'
            }
        }

        It 'State 4 (between the bars) states the date with NO characterization' {
            $n = Get-MfrNote -Ago 14
            $n | Should -BeExactly "The most recent send or read recorded on this mailbox is $(Get-MfrDate 14), 14 days ago. "
            $n | Should -Not -Match 'live use'
            $n | Should -Not -Match 'no longer be read'
        }

        It 'State 5 (UNREAD) is about READING, never arrival, and recommends nothing' {
            $n = Get-MfrNote -Ago 149
            $n | Should -BeExactly "The most recent send or read recorded on this mailbox is $(Get-MfrDate 149), 149 days ago, so it may no longer be read by anyone. "
            # The card's own headline counts a NON-ZERO receive total by construction, so an
            # "inbound flow is winding down" claim would contradict the sentence beside it --
            # and the arrival vocabulary is disclaimed outright, so no state may say it.
            $n | Should -Not -Match 'winding down'
            $n | Should -Not -Match 'no longer arriv'
            $n | Should -Not -Match 'mail arriving'
            # NO PREFERENCE (local review 2026-08-29, HIGH). This state used to close
            # "-- consider whether the address can be retired rather than converted", which
            # rendered as the bullet immediately BEFORE the card's own conversion offer and its
            # savings badge: the card argued against conversion, then recommended it and booked
            # the money. The note states the fact and stops; the card's options are the sole
            # action guidance. Pinned ABSENT so the clause cannot come back.
            $n | Should -Not -Match 'retired rather than converted'
            $n | Should -Not -Match 'can be retired'
            $n | Should -Not -Match 'consider whether'
        }
    }

    Context 'Thresholds' {
        It 'The LIVE bar is 7 days inclusive: day 7 is live, day 8 is not' {
            (Get-MfrNote -Ago 7) | Should -Match 'in live use'
            (Get-MfrNote -Ago 8) | Should -Not -Match 'in live use'
        }

        It 'MUTANT GUARD: flipping the LIVE comparison would move day 7 out of the live band' {
            # -le vs -lt is the boundary this pins; a strict -lt renders day 7 as PLAIN.
            (Get-MfrNote -Ago 7) | Should -BeExactly "The most recent send or read recorded on this mailbox is $(Get-MfrDate 7), 7 days ago, so the mailbox is in live use. "
            (Get-MfrNote -Ago 6) | Should -Match 'in live use'
        }

        It 'The STALE bar is the tenant''s own -InactiveSignInDays, not a hardcoded 30' {
            # THE REASON: a hardcoded 30 would let the card say "may no longer be read" at 31
            # days on a run where the operator declared 60 days to be the dormancy bar --
            # contradicting the very card it sits on ("no sign-in for Nd (flagged at 60+ days)").
            (Get-MfrNote -Ago 100 -Tenant @{ InactiveSignInDays = 30 })  | Should -Match 'no longer be read'
            (Get-MfrNote -Ago 100 -Tenant @{ InactiveSignInDays = 180 }) | Should -Not -Match 'no longer be read'
            (Get-MfrNote -Ago 100 -Tenant @{ InactiveSignInDays = 180 }) | Should -Match '100 days ago\. $'
            # And the boundary is inclusive at the bar itself.
            (Get-MfrNote -Ago 60 -Tenant @{ InactiveSignInDays = 60 }) | Should -Match 'no longer be read'
            (Get-MfrNote -Ago 59 -Tenant @{ InactiveSignInDays = 60 }) | Should -Not -Match 'no longer be read'
        }

        It 'A missing tenant key (and a null tenant) falls back to 30 -- 040:27''s idiom' {
            (Get-MfrNote -Ago 45 -Tenant @{}) | Should -Match 'no longer be read'
            $n = Get-MailboxFlowRecencyNote -Ctx (New-MfrCtx -Date (Get-MfrDate 45)) -Now $script:mfrNow
            $n | Should -Match 'no longer be read'
        }

        It 'A bar below 8 collapses the middle band and can never double-characterize (LIVE wins)' {
            $n = Get-MfrNote -Ago 6 -Tenant @{ InactiveSignInDays = 5 }
            $n | Should -Match 'in live use'
            $n | Should -Not -Match 'no longer be read'
        }
    }

    Context 'Render contracts' {
        It 'Every state fits the 40-word body budget, starts [A-Z], ends "period + single trailing space", and is not a callout' {
            $states = @(
                (Get-MailboxFlowRecencyNote -Ctx (New-MfrCtx -NoRow)  -Tenant $script:mfrTenant -Now $script:mfrNow)
                (Get-MailboxFlowRecencyNote -Ctx (New-MfrCtx -Date '') -Tenant $script:mfrTenant -Now $script:mfrNow)
                (Get-MailboxFlowRecencyNote -Ctx (New-MfrCtx -Date 'not-a-date') -Tenant $script:mfrTenant -Now $script:mfrNow)
                (Get-MfrNote -Ago 2), (Get-MfrNote -Ago 14), (Get-MfrNote -Ago 149)
            )
            $states.Count | Should -Be 6 -Because 'non-vacuity: all six states must be exercised'
            foreach ($s in $states) {
                $s | Should -Match '^[A-Z]' -Because "a lowercase start GLUES onto the previous bullet (PR #107): '$s'"
                $s | Should -Match '\. $' -Because "the SPLICE CONTRACT is one sentence, terminal period, single trailing space: '$s'"
                $s | Should -Not -Match '^\s' -Because 'the return carries NO leading space -- callers splice ". ${note}<next>"'
                $s | Should -Not -Match '\b(NOTE|SECURITY|CAUTION|IMPORTANT):' -Because 'this is a finding, not a callout -- a callout is ejected from the bullet list'
                (& $script:mfrWords $s) | Should -BeLessOrEqual 40 -Because "over-budget body sentence: '$s'"
                @($s -csplit '(?<=[.!?])\s+(?=[A-Z0-9])').Count | Should -Be 1 -Because "the note must render as exactly ONE bullet: '$s'"
            }
        }

        It 'SPLICE CONTRACT: the sentence lands as its own bullet and leaves the following sentence intact' {
            $note = Get-MfrNote -Ago 2
            $spliced = "Distribution-shape mailbox -- 0 sent / 250 received in 90d. ${note}Conversion to an unlicensed shared mailbox is blocked: reasons."
            $rendered = $spliced -replace '\s*--\s*', ', '
            $parts = @($rendered -csplit '(?<=[.!?])\s+(?=[A-Z0-9])')
            $parts.Count | Should -Be 3
            $parts[-1] | Should -BeExactly 'Conversion to an unlicensed shared mailbox is blocked: reasons.'
            $spliced | Should -Not -Match '\s\s' -Because 'the trailing-space form must not produce a double space'
        }
    }

    Context 'The claim boundary -- what this data cannot say' {
        It 'No state ever claims a within-window receive DISTRIBUTION (the owner''s literal question is not computable)' {
            foreach ($s in @((Get-MfrNote -Ago 2), (Get-MfrNote -Ago 14), (Get-MfrNote -Ago 149),
                             (Get-MailboxFlowRecencyNote -Ctx (New-MfrCtx -NoRow) -Now $script:mfrNow),
                             (Get-MailboxFlowRecencyNote -Ctx (New-MfrCtx -Date 'not-a-date') -Now $script:mfrNow),
                             (Get-MailboxFlowRecencyNote -Ctx (New-MfrCtx -Date '') -Now $script:mfrNow))) {
                $s | Should -Not -Match '%'            -Because 'a percentage of receives is not derivable from aggregate period counts'
                $s | Should -Not -Match 'half'
                $s | Should -Not -Match 'past week'
                $s | Should -Not -Match 'still arriving as recently'  -Because 'receives do NOT set exchangeLastActivityDate -- this is the false wording the feature must never drift back to'
                $s | Should -Not -Match 'mail arriving'               -Because 'the LOW finding: the UNREAD state said "the mail arriving here", reintroducing the very vocabulary this block disclaims'
            }
        }

        It 'Every DATED state names the signal as a send or read -- never as arrival' {
            foreach ($ago in @(2, 14, 149)) {
                (Get-MfrNote -Ago $ago) | Should -Match '^The most recent send or read recorded on this mailbox is ' `
                    -Because 'the lead is the honest source statement; "mail was still arriving" would assert what this date cannot measure'
            }
        }

        It 'Day counts are singularized (the "1 days ago" class Get-LoaCountPhrase exists to kill)' {
            (Get-MfrNote -Ago 1) | Should -Match ', 1 day ago,'
            (Get-MfrNote -Ago 1) | Should -Not -Match '1 days'
            (Get-MfrNote -Ago 2) | Should -Match ', 2 days ago,'
        }

        It 'A future-dated row clamps to 0 rather than rendering a negative day count' {
            # The usage reports lag 24-48h and carry their own refresh date, so a same-day row
            # can sit marginally ahead of UtcNow.
            $n = Get-MailboxFlowRecencyNote -Ctx (New-MfrCtx -Date '2026-08-30') -Tenant $script:mfrTenant -Now $script:mfrNow
            $n | Should -Match ', 0 days ago,'
            $n | Should -Not -Match '-\d+ days'
            $n | Should -Match 'in live use'
        }

        It 'Dates are re-rendered canonically, so a differently-formatted report value cannot leak through' {
            $n = Get-MailboxFlowRecencyNote -Ctx (New-MfrCtx -Date '2026-08-26T00:00:00Z') -Tenant $script:mfrTenant -Now $script:mfrNow
            $n | Should -Match 'is 2026-08-26, '
            $n | Should -Not -Match 'T00:00:00'
        }
    }
}

Describe 'Test-HoldsTelephonyLicence' {
    # Narrows the PSTN-unmeasured hedge to accounts where missing call data could actually
    # be hiding something. Keyed on the LICENCE, never on UPN naming: a scanner@ or
    # printer@ account matches the service-account pattern but holds no phone plan, and
    # hedging it would withhold a real saving for a reason that cannot apply to it.
    It 'matches every telephony plan family' {
        # DERIVED, not hand-listed: every spelling this module's own $teamsPhoneSkus /
        # $callingPlanSkus sets (Helpers.psm1's Initialize-SkuData) call a phone SKU must match here,
        # or the hedge has a hole. TEAMS_PHONE_STANDARD shares no prefix with the rest and
        # was missing until CodeRabbit caught it on PR #231.
        foreach ($s in @('MCOEV','MCOEV_DOD','MCOEV_GOV','MCOPSTN1','MCOPSTN2','MCOPSTN5',
                         'MCOPSTN_1_GOV','MCOPSTN_2_GOV','MCOPSTNC','MCOCAP',
                         'MCOTEAMS_ESSENTIALS','PHONESYSTEM_VIRTUALUSER','TEAMS_PHONE_STANDARD',
                         'MCOMEETADV',
                         # 2026-10-12: the six spellings the calling-plan set gained; the two
                         # pay-as-you-go ones share no MCOPSTN prefix.
                         'Microsoft_Teams_Calling_Plan_pay_as_you_go_(country_zone_1)',
                         'Microsoft_Teams_Calling_Plan_pay_as_you_go_(country_zone_1_US)',
                         'MCOPSTN_6','MCOPSTN5_US','MCOPSTNEAU2','MCOPSTNPP')) {
            Test-HoldsTelephonyLicence -SkuList @($s) | Should -BeTrue -Because "$s can place or receive PSTN calls"
        }
    }
    It 'matches when a telephony plan sits beside other licences' {
        Test-HoldsTelephonyLicence -SkuList @('SPB','POWER_BI_STANDARD','MCOEV') | Should -BeTrue
    }
    It 'does NOT match a stack with no phone plan' {
        Test-HoldsTelephonyLicence -SkuList @('SPB','POWER_BI_PRO','PROJECT_P1') | Should -BeFalse
        # The exact shape that made UPN-based matching wrong: named like a resource account,
        # holds no telephony licence, so no missing call record could change its assessment.
        Test-HoldsTelephonyLicence -SkuList @('ATP_ENTERPRISE','EXCHANGESTANDARD') | Should -BeFalse
    }
    It 'is null- and empty-safe' {
        Test-HoldsTelephonyLicence -SkuList $null | Should -BeFalse
        Test-HoldsTelephonyLicence -SkuList @() | Should -BeFalse
        Test-HoldsTelephonyLicence -SkuList @('', '   ') | Should -BeFalse
    }
    It 'strips zero-width characters before matching' {
        Test-HoldsTelephonyLicence -SkuList @("MCOEV$([char]0x200B)") | Should -BeTrue
        Test-HoldsTelephonyLicence -SkuList @("$([char]0xFEFF)MCOEV") | Should -BeTrue
    }
    It 'CONTROL: does not match a merely similar-looking partnumber' {
        Test-HoldsTelephonyLicence -SkuList @('MCOSTANDARD') | Should -BeFalse -Because 'Skype for Business Online Plan 2 is not a PSTN telephony plan'
    }
}

Describe 'Test-HoldsTelephonyLicence -- suite-bundled telephony' {
    # Raised by cubic on PR #231 and confirmed against the catalogue: SPE_E5 and
    # ENTERPRISEPREMIUM both carry MCOEV in suiteIncludes, so a SkuList-only check returns
    # false for a user who genuinely has a phone line bundled in their suite.
    It 'matches Teams Phone bundled inside a suite via the effective set' {
        Test-HoldsTelephonyLicence -SkuList @('SPE_E5') -EffectiveSkuSet @('MCOSTANDARD','MCOEV','MCOMEETADV') |
            Should -BeTrue -Because 'SPE_E5 bundles MCOEV; the raw partnumber alone never reveals that'
    }
    It 'matches MCOTEAMS_ESSENTIALS -- this catalogue names it "Teams Phone with Calling Plan"' {
        Test-HoldsTelephonyLicence -SkuList @('MCOTEAMS_ESSENTIALS') | Should -BeTrue
    }
    It 'does NOT match a suite whose telephony plan is switched off' {
        # EffectiveSkuSet is built disabled-aware, so a suite with MCOEV disabled simply
        # does not carry the token -- and must not trigger the hedge.
        # The filler token used to be MCOMEETADV, which was a mistake: Audio Conferencing is
        # itself PSTN-visible (see the next test), so the fixture was asserting the opposite
        # of what it meant. MCOSTANDARD is Skype Plan 2 and carries no PSTN capability, which
        # is the CONTROL test below's own stated reason for using it.
        Test-HoldsTelephonyLicence -SkuList @('SPE_E5') -EffectiveSkuSet @('MCOSTANDARD') |
            Should -BeFalse -Because 'a disabled phone plan cannot place a call either'
    }
    It 'DRIFT GUARD: covers every SKU the module itself calls a phone plan' {
        # DERIVED from Initialize-SkuData's own TeamsPhoneSkus / CallingPlanSkus, not a
        # hand-copied list. The predicate's regex was widened twice by review (first
        # TEAMS_PHONE_STANDARD, then MCOMEETADV) because nothing tied it to the catalogue.
        # Now a phone SKU added to either set fails here until the hedge covers it.
        $sd = Initialize-SkuData -ScriptRoot (Split-Path $PSScriptRoot -Parent)
        $phone = @()
        foreach ($k in @('TeamsPhoneSkus','CallingPlanSkus')) {
            $sd[$k] | Should -Not -BeNullOrEmpty -Because "$k must exist for this guard to mean anything"
            $phone += @($sd[$k])
        }
        $phone.Count | Should -BeGreaterThan 8 -Because 'a truncated set would make this guard vacuous'
        foreach ($sku in $phone) {
            Test-HoldsTelephonyLicence -SkuList @($sku) |
                Should -BeTrue -Because "$sku is a phone plan by this module's own definition, so unmeasured call data must hedge it"
        }
    }
    It 'matches Audio Conferencing, whose usage is visible ONLY in the call log' {
        # getPstnCalls folds dial-in/dial-out rows (conf_in/conf_out) into the same log
        # (see Test-HasPstnEvidence in Helpers.psm1), and 095 already treats a standalone MCOMEETADV holder's idle
        # signal as the profile's Conference counter -- there is no other report that sees
        # it. So when the log is unmeasured, a dial-in-only account is exactly the account
        # whose activity is invisible, and reclaiming it as idle is the bug the hedge exists
        # to prevent. Direction is conservative: it withholds a saving, never books one.
        Test-HoldsTelephonyLicence -SkuList @('MCOMEETADV') | Should -BeTrue
        Test-HoldsTelephonyLicence -SkuList @('SPE_E5') -EffectiveSkuSet @('MCOSTANDARD','MCOMEETADV') |
            Should -BeTrue -Because 'an ENABLED Audio Conferencing plan can still generate dial-in rows'
    }
    It 'is safe when the effective set is absent (back-compat with a SkuList-only call)' {
        Test-HoldsTelephonyLicence -SkuList @('MCOEV') -EffectiveSkuSet $null | Should -BeTrue
        Test-HoldsTelephonyLicence -SkuList @('SPB')   -EffectiveSkuSet $null | Should -BeFalse
    }
    It 'CONTROL: an effective set with no telephony plan does not match' {
        Test-HoldsTelephonyLicence -SkuList @('SPB') -EffectiveSkuSet @('MCOSTANDARD','EXCHANGE_S_ENTERPRISE') |
            Should -BeFalse -Because 'MCOSTANDARD is Skype Plan 2, not a PSTN plan'
    }
}

Describe 'Get-PstnUnmeasuredCause' {
    # Test-HasPstnEvidence collapses FOUR distinct gaps into one Authoritative=$false.
    # A card that names the wrong one states something untrue about the tenant, so each
    # cause is pinned separately (cubic, PR #231 round 3).
    It 'names a missing collection when the PstnData token is absent' {
        Get-PstnUnmeasuredCause -Tenant @{ AvailableData = @('ActivityData') } |
            Should -Be 'PSTN call records were not collected on this run'
    }
    It 'names a truncated CALLING-PLAN log distinctly' {
        $t = @{ AvailableData = @('PstnData'); PstnCallProfile = @{}; PstnDataComplete = $false
                PstnDirectRoutingLoaded = $true; PstnDirectRoutingComplete = $true }
        Get-PstnUnmeasuredCause -Tenant $t | Should -Be 'the calling-plan call log was truncated on this run'
    }
    It 'names a Direct Routing fetch that failed outright' {
        $t = @{ AvailableData = @('PstnData'); PstnCallProfile = @{}; PstnDataComplete = $true
                PstnDirectRoutingLoaded = $false; PstnDirectRoutingComplete = $true }
        Get-PstnUnmeasuredCause -Tenant $t | Should -Be 'the Direct Routing call log could not be retrieved on this run'
    }
    It 'names a truncated Direct Routing log distinctly' {
        $t = @{ AvailableData = @('PstnData'); PstnCallProfile = @{}; PstnDataComplete = $true
                PstnDirectRoutingLoaded = $true; PstnDirectRoutingComplete = $false }
        Get-PstnUnmeasuredCause -Tenant $t | Should -Be 'the Direct Routing call log was incomplete on this run'
    }
    It 'returns empty when the picture is complete -- no caveat is warranted' {
        $t = @{ AvailableData = @('PstnData'); PstnCallProfile = @{}; PstnDataComplete = $true
                PstnDirectRoutingLoaded = $true; PstnDirectRoutingComplete = $true }
        Get-PstnUnmeasuredCause -Tenant $t | Should -BeExactly ''
    }
    It 'is null-safe and fails to the most conservative wording' {
        Get-PstnUnmeasuredCause -Tenant $null | Should -Be 'PSTN call records were not collected on this run'
    }
    It 'the five causes are mutually distinct strings' {
        $seen = @(
            (Get-PstnUnmeasuredCause -Tenant @{ AvailableData = @() }),
            (Get-PstnUnmeasuredCause -Tenant @{ AvailableData = @('PstnData') }),
            (Get-PstnUnmeasuredCause -Tenant @{ AvailableData=@('PstnData'); PstnCallProfile=@{}; PstnDataComplete=$false; PstnDirectRoutingLoaded=$true; PstnDirectRoutingComplete=$true }),
            (Get-PstnUnmeasuredCause -Tenant @{ AvailableData=@('PstnData'); PstnCallProfile=@{}; PstnDataComplete=$true; PstnDirectRoutingLoaded=$false; PstnDirectRoutingComplete=$true }),
            (Get-PstnUnmeasuredCause -Tenant @{ AvailableData=@('PstnData'); PstnCallProfile=@{}; PstnDataComplete=$true; PstnDirectRoutingLoaded=$true; PstnDirectRoutingComplete=$false })
        )
        ($seen | Select-Object -Unique).Count | Should -Be 5 -Because 'collapsing any two back together is the defect this helper exists to prevent'
    }
}

Describe 'Get-PstnUnmeasuredCause mirrors the production gate' {
    # This helper explains WHY Test-HasPstnEvidence returned Authoritative=$false. Any
    # divergence makes a card state something the evidence engine does not believe, so
    # these pin the two defaults a first draft got backwards.
    It 'a MISSING PstnDirectRoutingLoaded key reads as loaded, exactly as production does' {
        $t = @{ AvailableData = @('PstnData'); PstnCallProfile = @{}; PstnDataComplete = $true
                PstnDirectRoutingComplete = $true }   # Loaded key deliberately absent
        Get-PstnUnmeasuredCause -Tenant $t | Should -BeExactly '' -Because 'Helpers.psm1 computes $drLoaded as (-not ContainsKey) -or (-eq $true) -- a missing key is NOT a gap'
    }
    It 'a token with no call profile is named as a profile gap, not as "not collected"' {
        $t = @{ AvailableData = @('PstnData') }       # token present, profile absent
        $c = Get-PstnUnmeasuredCause -Tenant $t
        $c | Should -Be 'the PSTN call log was not attached to this run'
        # The -Because here was WRONG in a first draft: PstnCallProfile is a TENANT-level
        # key, so its absence means the map was never attached -- NOT that this user is
        # missing from a present map. A user absent from a present, complete map is
        # confirmed silence and must never be hedged.
        $c | Should -Not -Match 'for this account' -Because 'a tenant-level gap must not be worded as a per-user one'
    }
    It 'never returns an empty clause for a shape production calls non-authoritative' {
        # Every tenant shape that makes Test-HasPstnEvidence non-authoritative on the ZERO
        # path must yield a nameable cause, or a caller splices "" into its sentence.
        $shapes = @(
            @{ AvailableData = @() },
            @{ AvailableData = @('PstnData') },
            @{ AvailableData = @('PstnData'); PstnCallProfile=@{}; PstnDataComplete=$false },
            @{ AvailableData = @('PstnData'); PstnCallProfile=@{}; PstnDirectRoutingLoaded=$false },
            @{ AvailableData = @('PstnData'); PstnCallProfile=@{}; PstnDirectRoutingComplete=$false }
        )
        $nonAuth = 0
        foreach ($t in $shapes) {
            $ctx = New-Object psobject -Property @{ UPN = 'u@x.com'; TeamsCalls = 0 }
            $ev = Test-HasPstnEvidence -Ctx $ctx -Tenant $t
            if (-not $ev.Authoritative) {
                $nonAuth++
                Get-PstnUnmeasuredCause -Tenant $t | Should -Not -BeNullOrEmpty -Because 'a non-authoritative shape with no nameable cause renders "holds a telephony license and , so ..."'
            }
        }
        # WITHOUT this the whole test is vacuous: if every shape came back authoritative
        # the loop body would never execute and the It would pass having asserted nothing.
        $nonAuth | Should -Be $shapes.Count -Because 'every shape listed here is chosen BECAUSE production calls it non-authoritative'
        # And non-emptiness is not the contract -- the helper returning one generic string
        # for all five would satisfy it. Pin that the shapes map to DISTINCT causes.
        $causes = $shapes | ForEach-Object { Get-PstnUnmeasuredCause -Tenant $_ }
        ($causes | Select-Object -Unique).Count | Should -Be $shapes.Count
    }
}

Describe 'Business Center removal -- the FULL blast radius, in both directions' {
    # The pattern narrowing was disclosed as affecting one consumer (278's eligibility gate).
    # Review found two more, and they pull in OPPOSITE directions. Both reproduced by direct
    # invocation before being pinned here; neither had any coverage.
    #
    # $bizPattern drives the seat COUNT and the family CLASSIFICATION from the same match, so
    # dropping a free portal SKU from it changes three things at once.
    BeforeAll {
        $script:bcSkuData = Initialize-SkuData -ScriptRoot (Split-Path $PSScriptRoot -Parent)
        function script:New-BcSku {
            param([string]$Pn, [int]$Consumed, [int]$Enabled = 0, [int]$Warning = 0, [int]$Suspended = 0)
            if ($Enabled -eq 0) { $Enabled = $Consumed }
            [PSCustomObject]@{
                SkuPartNumber = $Pn
                ConsumedUnits = $Consumed
                PrepaidUnits  = [PSCustomObject]@{ Enabled = $Enabled; Warning = $Warning; Suspended = $Suspended }
            }
        }
    }

    It 'CONSUMER 1 (disclosed): Business Center seats no longer inflate the trio seat count' {
        $r = Get-TenantFamilyInfo -SkuData $script:bcSkuData -SubscribedSkus @(
            (New-BcSku -Pn 'SPB' -Consumed 240), (New-BcSku -Pn 'MICROSOFT_BUSINESS_CENTER' -Consumed 20))
        $r.BizFamilyConsumed | Should -Be 240 -Because 'a free portal SKU is not one of the three plans the 300 limit covers'
        $r.MatchedBusinessSkus | Should -Not -Contain 'MICROSOFT_BUSINESS_CENTER'
    }

    It 'CONSUMER 1b: the exclusion also holds on the PROVISIONED axis, which is what the cap counts' {
        # CONSUMER 1 proves the exclusion only for CONSUMED seats. The provisioned accumulator
        # runs BEFORE the ConsumedUnits gate and off the same $bizPattern, so it needs its own
        # proof -- and it is the axis Microsoft's 300 limit is actually on, so a leak here
        # inflates the customer-facing cap warning directly.
        #
        # Asserted as EXACT SPB-only figures rather than 'stays zero': a zero also passes when
        # the accumulator never ran at all, which would make the guard vacuous. These numbers
        # can only be produced by counting SPB and skipping Business Center.
        $r = Get-TenantFamilyInfo -SkuData $script:bcSkuData -SubscribedSkus @(
            (New-BcSku -Pn 'SPB' -Consumed 240 -Enabled 250 -Warning 10 -Suspended 5),
            (New-BcSku -Pn 'MICROSOFT_BUSINESS_CENTER' -Consumed 20 -Enabled 400 -Warning 30 -Suspended 70))

        $r.BizFamilyActiveProvisioned | Should -Be 260 -Because 'SPB Enabled 250 + Warning 10, and nothing from the free portal SKU'
        $r.BizFamilySuspended         | Should -Be 5   -Because "SPB's 5, not Business Center's 70"
        $r.BizFamilyProvisioned       | Should -Be 265 -Because 'active + suspended, both SPB-only'
        $r.MatchedBusinessProvisionedSkus | Should -Not -Contain 'MICROSOFT_BUSINESS_CENTER'
        $r.MatchedBusinessProvisionedSkus | Should -Contain 'SPB' -Because 'the real trio SKU must still be counted -- otherwise this test passes by counting nothing'
    }

    It 'CONSUMER 2 (was undisclosed): it also moves CombinedArbitrageSeats, which gates 190/195/080/279' {
        # $bizConsumed feeds CombinedArbitrageSeats, not just BizFamilyConsumed. At 245 + 10 the
        # pre-fix total was 255 -- over the 250 bar -- so the arbitrage gates were CLOSED by ten
        # seats of a free product. This is the boundary where cards newly fire.
        $r = Get-TenantFamilyInfo -SkuData $script:bcSkuData -SubscribedSkus @(
            (New-BcSku -Pn 'STANDARDPACK' -Consumed 245), (New-BcSku -Pn 'MICROSOFT_BUSINESS_CENTER' -Consumed 10))
        $r.CombinedArbitrageSeats | Should -Be 245 -Because 'the free SKU must not consume cross-family arbitrage headroom either'
        $r.CombinedArbitrageSeats | Should -BeLessOrEqual 250 -Because 'this is the gate 190/195/080/279 read; at 255 they stayed shut'
    }

    It 'CONSUMER 3 (was undisclosed, OPPOSITE direction): a Center-only match no longer makes a tenant Mixed' {
        # The same match sets $hasBusiness. An Enterprise tenant whose ONLY Business-family
        # match was assigned Business Center used to classify as Mixed; it is now Enterprise,
        # which CLOSES 278 and 190's Apps path. That is the reverse of consumers 1 and 2, and
        # the changelog originally claimed the change only ever releases savings.
        $r = Get-TenantFamilyInfo -SkuData $script:bcSkuData -SubscribedSkus @(
            (New-BcSku -Pn 'SPE_E3' -Consumed 400), (New-BcSku -Pn 'MICROSOFT_BUSINESS_CENTER' -Consumed 5))
        $r.TenantFamily | Should -Be 'Enterprise' -Because 'a free portal SKU should never have been classifying the tenant licensing family'
    }

    It 'CONTROL: a genuine trio holding still classifies as Business-family and still counts' {
        # The narrowing must drop ONLY the free SKU. If it had eaten a real spelling, a
        # compliance figure would silently understate -- the failure direction that matters.
        $r = Get-TenantFamilyInfo -SkuData $script:bcSkuData -SubscribedSkus @(
            (New-BcSku -Pn 'SPE_E3' -Consumed 400), (New-BcSku -Pn 'SPB' -Consumed 5))
        $r.TenantFamily | Should -Be 'Mixed'
        $r.BizFamilyConsumed | Should -Be 5
    }

    It 'CONTROL: every real trio spelling in the catalogue still matches' {
        # Derived from the catalogue, not a hand-list: the guard is that the narrowing dropped
        # nothing real. A dropped spelling understates the cap figure on a live tenant.
        $trio = @('SPB','M365_BUSINESS_BASIC','M365_BUSINESS_STANDARD','O365_BUSINESS_ESSENTIALS',
                  'O365_BUSINESS_PREMIUM','SMB_BUSINESS_ESSENTIALS','SMB_BUSINESS_PREMIUM',
                  'Microsoft_365_Business_Basic_EEA_(no_Teams)','Microsoft_365_Business_Standard_EEA_(no_Teams)',
                  'Microsoft_365_Business_Premium_(no_Teams)','Office_365_w/o_Teams_Bundle_Business_Standard')
        foreach ($pn in $trio) {
            $r = Get-TenantFamilyInfo -SkuData $script:bcSkuData -SubscribedSkus @((New-BcSku -Pn $pn -Consumed 7))
            $r.BizFamilyConsumed | Should -Be 7 -Because "$pn is a real Business-family spelling and must still count"
        }
    }
}

# ============================================================
# A4 -- Test-SkuGrantsPowerBiPro + the derived PbiProBearingSuites set
# ============================================================
Describe 'A4 -- Test-SkuGrantsPowerBiPro (three-state Power BI entitlement)' {
    BeforeAll {
        # REAL catalogue, never a fixture: every claim below is a claim about
        # M365SkuData.json / M365SkuPricing.csv, and a hand-built SkuData would keep
        # passing after the catalogue moved underneath it.
        $script:pbSkuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
    }

    It 'the catalogue actually carries POWER_BI_PRO rows (non-vacuity on the input side)' {
        $rows = @($script:pbSkuData.SuiteIncludes.Keys | Where-Object { @($script:pbSkuData.SuiteIncludes[$_]) -contains 'POWER_BI_PRO' })
        $rows.Count | Should -BeGreaterThan 10 -Because 'a mistyped token would make every assertion below vacuous'
    }

    It 'a Power BI user licence answers Yes' {
        foreach ($sku in @('POWER_BI_PRO', 'PBI_PREMIUM_PER_USER', 'POWER_BI_PREMIUM_PER_USER', 'POWER_BI_INDIVIDUAL_USER')) {
            Test-SkuGrantsPowerBiPro -Sku $sku -SkuData $script:pbSkuData | Should -Be 'Yes' -Because "$sku IS a Power BI licence"
        }
    }

    It 'POWER_BI_INDIVIDUAL_USER is the self-service trial SKU and clears the account (Q1)' {
        # Bruno's answer: a self-service Pro/PPU trial is visible in Graph as an assigned
        # licence, so a trial holder is licensed today and must never be accused. Pinned
        # separately from the loop above because it is a DECISION, not a naming fact.
        Test-SkuGrantsPowerBiPro -Sku 'POWER_BI_INDIVIDUAL_USER' -SkuData $script:pbSkuData | Should -Be 'Yes'
    }

    It 'an E5-family suite answers Yes off its own suiteIncludes row' {
        foreach ($sku in @('SPE_E5', 'MICROSOFT365_E5', 'ENTERPRISEPREMIUM', 'Microsoft_365_E5_(no_Teams)')) {
            Test-SkuGrantsPowerBiPro -Sku $sku -SkuData $script:pbSkuData | Should -Be 'Yes' -Because "$sku bundles Power BI Pro"
        }
    }

    It 'the three spellings the old literal list MISSED answer Yes (the widening this change exists for)' {
        foreach ($sku in @('DEVELOPERPACK_E5', 'M365EDU_A5_FACULTY', 'M365EDU_A5_STUDENT')) {
            Test-SkuGrantsPowerBiPro -Sku $sku -SkuData $script:pbSkuData | Should -Be 'Yes' -Because "$sku carries POWER_BI_PRO in the catalogue"
        }
    }

    It 'a suite whose row does not carry the token answers No' {
        foreach ($sku in @('SPE_E3', 'ENTERPRISEPACK', 'SPB', 'STANDARDPACK')) {
            Test-SkuGrantsPowerBiPro -Sku $sku -SkuData $script:pbSkuData | Should -Be 'No' -Because "$sku has a row and it carries no Power BI Pro"
        }
    }

    It 'a FreeSkuSet member answers No' {
        # Derived, not hand-named: a free SKU grants no paid Power BI rights, and the set is
        # built from explicit 0.00 price rows. EVERY member with no suite row held-or-canonical is
        # checked, in a fixed order: the set is filled from a hashtable, so its enumeration order
        # changes from process to process and "the first member" is not a stable choice (it was
        # the choice here until 2026-10-11, when ten more members made one with an alias a
        # one-in-thirty draw). A member whose CANONICAL carries a row is not a free-set case: the
        # helper answers it off that row first -- the row legs run before the free leg, by its
        # contract. M365_E5_SUITE_COMPONENTS is the one such member (planCapabilityAliases maps
        # it to SPE_E5, whose row carries Power BI Pro).
        $hasRowHeldOrCanonical = {
            param($Sku)
            if ($script:pbSkuData.SuiteIncludes.ContainsKey($Sku)) { return $true }
            $canonical = Resolve-SkuCanonicalBase -Sku $Sku -SkuData $script:pbSkuData
            return [bool]($canonical -and $canonical -ne $Sku -and $script:pbSkuData.SuiteIncludes.ContainsKey($canonical))
        }
        $free = @($script:pbSkuData.FreeSkuSet | Where-Object { -not (& $hasRowHeldOrCanonical $_) } | Sort-Object)
        $free.Count | Should -BeGreaterThan 0 -Because 'the free set must contain a rowless member for this assertion to bite'
        foreach ($sku in $free) {
            Test-SkuGrantsPowerBiPro -Sku $sku -SkuData $script:pbSkuData | Should -Be 'No' -Because "$sku is a free SKU"
        }
        # The aliased member, for the record: answered off its canonical's row, ahead of the free leg.
        $script:pbSkuData.FreeSkuSet.Contains('M365_E5_SUITE_COMPONENTS') | Should -BeTrue
        (& $hasRowHeldOrCanonical 'M365_E5_SUITE_COMPONENTS') | Should -BeTrue -Because 'non-vacuity: it is excluded above because its canonical has a row'
    }

    It 'ENTERPRISEPREMIUM_NOPBIPBX_GOV answers No -- the explicit strip (Q5)' {
        # It has NO suiteIncludes row, so without the literal it would read Unknown and the
        # card would stay silent on a bundle Microsoft has already told us strips Power BI.
        $script:pbSkuData.SuiteIncludes.ContainsKey('ENTERPRISEPREMIUM_NOPBIPBX_GOV') | Should -BeFalse -Because 'the literal is load-bearing only while the row is absent'
        Test-SkuGrantsPowerBiPro -Sku 'ENTERPRISEPREMIUM_NOPBIPBX_GOV' -SkuData $script:pbSkuData | Should -Be 'No'
    }

    It 'a PAID SKU with no row held-or-canonical answers Unknown -- never No (the 274 lesson)' {
        # These are the real rowless paid spellings in the catalogue today, and Bruno says the
        # G5/A5 families DO carry Pro. Reading them as No would accuse exactly the population
        # the catalogue cannot answer for.
        foreach ($sku in @('ENTERPRISEPREMIUM_GOV', 'M365_G5_GOV', 'M365_G5_GCC', 'ENTERPRISEPREMIUM_FACULTY', 'ENTERPRISEPREMIUM_STUDENT')) {
            $script:pbSkuData.SuiteIncludes.ContainsKey($sku) | Should -BeFalse -Because "$sku must still be rowless for this case to be the one under test"
            Test-SkuGrantsPowerBiPro -Sku $sku -SkuData $script:pbSkuData | Should -Be 'Unknown' -Because "$sku is paid and the catalogue cannot answer for it"
        }
    }

    It 'the PPU ADD-ON alone answers Unknown, and Yes only beside a Pro-bearing licence' {
        # PBI_PREMIUM_PER_USER_ADDON is the step-up: it upgrades an existing Pro seat and
        # grants nothing on its own. Both directions pinned -- the add-on held alone is an
        # unusual state this file must not resolve into either an accusation or a clearance.
        Test-SkuGrantsPowerBiPro -Sku 'PBI_PREMIUM_PER_USER_ADDON' -SkuData $script:pbSkuData | Should -Be 'Unknown'
        Test-SkuGrantsPowerBiPro -Sku 'PBI_PREMIUM_PER_USER_ADDON' -SkuData $script:pbSkuData -SkuList @('PBI_PREMIUM_PER_USER_ADDON') | Should -Be 'Unknown'
        Test-SkuGrantsPowerBiPro -Sku 'PBI_PREMIUM_PER_USER_ADDON' -SkuData $script:pbSkuData -SkuList @('SPE_E3', 'PBI_PREMIUM_PER_USER_ADDON') |
            Should -Be 'Unknown' -Because 'E3 carries no Power BI Pro, so the add-on still rests on nothing'
        Test-SkuGrantsPowerBiPro -Sku 'PBI_PREMIUM_PER_USER_ADDON' -SkuData $script:pbSkuData -SkuList @('POWER_BI_PRO', 'PBI_PREMIUM_PER_USER_ADDON') |
            Should -Be 'Yes' -Because 'a held Pro is what the add-on steps up'
        Test-SkuGrantsPowerBiPro -Sku 'PBI_PREMIUM_PER_USER_ADDON' -SkuData $script:pbSkuData -SkuList @('SPE_E5', 'PBI_PREMIUM_PER_USER_ADDON') |
            Should -Be 'Yes' -Because 'an E5 bundle supplies the Pro the add-on steps up'
    }

    It 'zero-width characters are stripped before every leg' {
        $zwsp = [char]0x200B
        $bom = [char]0xFEFF
        Test-SkuGrantsPowerBiPro -Sku ($zwsp + 'POWER_BI_PRO') -SkuData $script:pbSkuData | Should -Be 'Yes'
        Test-SkuGrantsPowerBiPro -Sku ('SPE_E5' + $bom) -SkuData $script:pbSkuData | Should -Be 'Yes'
        Test-SkuGrantsPowerBiPro -Sku ($zwsp + 'SPE_E3') -SkuData $script:pbSkuData | Should -Be 'No'
        Test-SkuGrantsPowerBiPro -Sku ($bom + 'ENTERPRISEPREMIUM_NOPBIPBX_GOV') -SkuData $script:pbSkuData | Should -Be 'No'
    }

    It 'a blank or null SKU answers Unknown and never throws (the Evaluate-swallow contract)' {
        Test-SkuGrantsPowerBiPro -Sku '' -SkuData $script:pbSkuData | Should -Be 'Unknown'
        Test-SkuGrantsPowerBiPro -Sku $null -SkuData $script:pbSkuData | Should -Be 'Unknown'
        Test-SkuGrantsPowerBiPro -Sku '   ' -SkuData $script:pbSkuData | Should -Be 'Unknown'
    }

    It 'the canonical fallback answers a rowless ALIAS off its base row' {
        # PR #153 rule, exercised on a real alias whose canonical carries the token. Derived
        # from the catalogue so it cannot pin a spelling that has since gained its own row.
        $aliases = @($script:pbSkuData.PlanCapabilityAliases.Keys | Where-Object {
            -not $script:pbSkuData.SuiteIncludes.ContainsKey($_) -and
            $script:pbSkuData.SuiteIncludes.ContainsKey($script:pbSkuData.PlanCapabilityAliases[$_]) -and
            @($script:pbSkuData.SuiteIncludes[$script:pbSkuData.PlanCapabilityAliases[$_]]) -contains 'POWER_BI_PRO'
        })
        $aliases.Count | Should -BeGreaterThan 0 -Because 'the canonical-fallback leg must have a real case to exercise'
        foreach ($a in $aliases) {
            Test-SkuGrantsPowerBiPro -Sku $a -SkuData $script:pbSkuData | Should -Be 'Yes' -Because "$a aliases to a Pro-bearing base"
        }
    }
}

Describe 'A4 -- PbiProBearingSuites is derived from the catalogue (drift guard)' {
    BeforeAll {
        $script:pbsSkuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
        $script:pbsDerived = @($script:pbsSkuData.SuiteIncludes.Keys | Where-Object { @($script:pbsSkuData.SuiteIncludes[$_]) -contains 'POWER_BI_PRO' })
        $script:pbsExported = @($script:pbsSkuData.PbiProBearingSuites)
    }

    It 'every catalogue row carrying POWER_BI_PRO is in the exported list' {
        $script:pbsDerived.Count | Should -BeGreaterThan 10 -Because 'non-vacuity: the token scan must find real rows'
        $missing = @($script:pbsDerived | Where-Object { $_ -notin $script:pbsExported })
        $missing | Should -BeNullOrEmpty -Because "a Pro-bearing suite outside the list makes 176 offer a reclaim on a bundled Pro: $($missing -join ', ')"
    }

    It 'the hand-written literal floor is still fully contained (the list can only widen)' {
        # The literal is a belt-and-braces floor for a spelling whose row might be dropped
        # from the catalogue. If one ever is, the list must keep it -- this is the assertion
        # that fails if the union is ever replaced by the derivation alone.
        $literalFloor = @('SPE_E5', 'ENTERPRISEPREMIUM', 'MICROSOFT365_E5', 'O365_w/o_Teams_Bundle_M5_(500_seats_min)_HUB', 'Office_365_w/o_Teams_Bundle_E5')
        foreach ($pn in $literalFloor) {
            $script:pbsExported | Should -Contain $pn -Because "$pn is on the literal floor"
        }
    }

    It 'nothing in the exported list contradicts the catalogue' {
        # The other direction: an entry whose row EXISTS and does NOT carry the token would be
        # a false claim that the suite bundles Pro, which suppresses a real 176 finding.
        $wrong = @($script:pbsExported | Where-Object {
            $script:pbsSkuData.SuiteIncludes.ContainsKey($_) -and -not (@($script:pbsSkuData.SuiteIncludes[$_]) -contains 'POWER_BI_PRO')
        })
        $wrong | Should -BeNullOrEmpty -Because "these are listed as Pro-bearing but their own row says otherwise: $($wrong -join ', ')"
    }

    It 'VisioSeededSuites is NOT widened by the derivation (deliberate scope limit)' {
        # 220-VisioSeeded books real Visio money off this set, and A4 has no business moving
        # it. The three spellings the Pro list gained must therefore NOT have joined the Visio
        # set -- if a later change wants them there, it is a separate, money-moving decision.
        foreach ($pn in @('DEVELOPERPACK_E5', 'M365EDU_A5_FACULTY', 'M365EDU_A5_STUDENT')) {
            $script:pbsExported | Should -Contain $pn -Because "$pn must be in the Pro list for this control to mean anything"
            $script:pbsSkuData.VisioSeededSuites.Contains($pn) | Should -BeFalse -Because "$pn must not have leaked into the Visio-seeded set"
        }
    }

    It 'CONTROL: VisioSeededSuites still carries its own real members' {
        # The narrowing above must have dropped nothing that belonged there.
        foreach ($pn in @('SPE_E5', 'SPE_E3', 'ENTERPRISEPREMIUM', 'SPB')) {
            $script:pbsSkuData.VisioSeededSuites.Contains($pn) | Should -BeTrue -Because "$pn is a genuine seeded-Visio suite"
        }
    }
}
# ============================================================
# B5 (run 20260903_100239) -- the Power BI human signal and its two renderers.
# ============================================================
Describe 'B5 -- Test-HasHumanPbiSignal, Get-HumanPbiSignalPhrase, Get-AutomationOverrideNote' {
    BeforeAll {
        function script:New-B5hCtx {
            param([string]$Role = 'Viewer', [object]$Events = 3, [string]$Verdict = 'Automation', [string]$Evidence = ' NI evidence sentence one. NI evidence sentence two.')
            return [PSCustomObject]@{ PbiRole = $Role; PbiEventCount = $Events; NiSignatureVerdict = $Verdict; NiEvidence = $Evidence }
        }
        $script:b5hTeams = " However, this account also shows real Teams calls, private chats, or organized meetings during the workload reporting period -- a signal an automation or service account would not produce -- so the automation pattern is treated as inconclusive here rather than confirmed."
    }

    Context 'Test-HasHumanPbiSignal -- a human signal that fails CLOSED' {
        It 'is true for a Viewer and an Author with events' {
            Test-HasHumanPbiSignal -Ctx (New-B5hCtx -Role 'Viewer' -Events 3) | Should -BeTrue
            Test-HasHumanPbiSignal -Ctx (New-B5hCtx -Role 'Author' -Events 1) | Should -BeTrue
            Test-HasHumanPbiSignal -Ctx (New-B5hCtx -Role 'Viewer' -Events '3') | Should -BeTrue -Because 'a string count parses'
        }

        It 'is false on every unmeasured or non-human shape -- the automation claim stands there' {
            Test-HasHumanPbiSignal -Ctx (New-B5hCtx -Role 'Unmeasured' -Events '') | Should -BeFalse -Because 'the class default'
            Test-HasHumanPbiSignal -Ctx (New-B5hCtx -Role 'None' -Events 0) | Should -BeFalse -Because 'a measured absence'
            Test-HasHumanPbiSignal -Ctx (New-B5hCtx -Role 'Unknown' -Events 5) | Should -BeFalse -Because 'events nobody classified as a person'
            Test-HasHumanPbiSignal -Ctx (New-B5hCtx -Role 'Viewer' -Events 0) | Should -BeFalse -Because 'a role without events is not a measured view'
            Test-HasHumanPbiSignal -Ctx (New-B5hCtx -Role 'Viewer' -Events '') | Should -BeFalse -Because 'an unmeasured count'
            Test-HasHumanPbiSignal -Ctx (New-B5hCtx -Role 'Viewer' -Events '   ') | Should -BeFalse
            Test-HasHumanPbiSignal -Ctx (New-B5hCtx -Role 'Viewer' -Events 'three') | Should -BeFalse -Because 'unparseable'
            Test-HasHumanPbiSignal -Ctx (New-B5hCtx -Role 'Viewer' -Events -1) | Should -BeFalse
            Test-HasHumanPbiSignal -Ctx (New-B5hCtx -Role 'viewer' -Events 3) | Should -BeTrue -Because 'PowerShell -in is case-insensitive; the orchestrator writes the collector''s casing'
            Test-HasHumanPbiSignal -Ctx $null | Should -BeFalse
            Test-HasHumanPbiSignal -Ctx ([PSCustomObject]@{ Something = 1 }) | Should -BeFalse -Because 'an object without the fields is unmeasured'
        }
    }

    Context 'Get-HumanPbiSignalPhrase' {
        It 'names views for a Viewer and authoring events for an Author, with the REAL collected window' {
            Get-HumanPbiSignalPhrase -Ctx (New-B5hCtx -Role 'Viewer' -Events 3) -Tenant @{ PbiActivityWindowDays = 27 } | Should -BeExactly '3 Power BI report views in the last 27 days'
            Get-HumanPbiSignalPhrase -Ctx (New-B5hCtx -Role 'Author' -Events 2) -Tenant @{ PbiActivityWindowDays = 27 } | Should -BeExactly '2 Power BI authoring events in the last 27 days'
        }

        It 'count phrases agree in number' {
            Get-HumanPbiSignalPhrase -Ctx (New-B5hCtx -Role 'Viewer' -Events 1) -Tenant @{ PbiActivityWindowDays = 1 } | Should -BeExactly '1 Power BI report view in the last 1 day'
            Get-HumanPbiSignalPhrase -Ctx (New-B5hCtx -Role 'Author' -Events 1) -Tenant @{ PbiActivityWindowDays = 7 } | Should -BeExactly '1 Power BI authoring event in the last 7 days'
        }

        It 'never invents a day count: an absent or unparseable window names the collected window instead' {
            Get-HumanPbiSignalPhrase -Ctx (New-B5hCtx) -Tenant @{} | Should -BeExactly '3 Power BI report views in the collected Power BI activity window'
            Get-HumanPbiSignalPhrase -Ctx (New-B5hCtx) -Tenant $null | Should -BeExactly '3 Power BI report views in the collected Power BI activity window'
            Get-HumanPbiSignalPhrase -Ctx (New-B5hCtx) -Tenant @{ PbiActivityWindowDays = 'soon' } | Should -BeExactly '3 Power BI report views in the collected Power BI activity window'
            Get-HumanPbiSignalPhrase -Ctx (New-B5hCtx) -Tenant @{ PbiActivityWindowDays = 0 } | Should -BeExactly '3 Power BI report views in the collected Power BI activity window'
        }

        It 'is empty when there is no signal' {
            Get-HumanPbiSignalPhrase -Ctx (New-B5hCtx -Role 'None' -Events 0) -Tenant @{ PbiActivityWindowDays = 27 } | Should -BeExactly ''
            Get-HumanPbiSignalPhrase -Ctx (New-B5hCtx -Role 'Unmeasured' -Events '') -Tenant @{ PbiActivityWindowDays = 27 } | Should -BeExactly ''
        }
    }

    Context 'Get-AutomationOverrideNote' {
        It 'renders nothing without an Automation verdict, or without any human signal' {
            Get-AutomationOverrideNote -Ctx (New-B5hCtx -Verdict 'Inconclusive') -Tenant @{} -HasHumanTeamsSignal $true -HasHumanPbiSignal $true | Should -BeExactly ''
            Get-AutomationOverrideNote -Ctx (New-B5hCtx -Verdict 'UserDevice') -Tenant @{} -HasHumanTeamsSignal $true | Should -BeExactly ''
            Get-AutomationOverrideNote -Ctx (New-B5hCtx) -Tenant @{} | Should -BeExactly ''
            Get-AutomationOverrideNote -Ctx $null -Tenant @{} -HasHumanTeamsSignal $true | Should -BeExactly ''
        }

        It 'Teams only: the pre-B5 030 sentence, byte for byte, led by the trimmed NI evidence' {
            $note = Get-AutomationOverrideNote -Ctx (New-B5hCtx) -Tenant @{} -HasHumanTeamsSignal $true
            $note | Should -BeExactly (" NI evidence sentence one. NI evidence sentence two." + $script:b5hTeams)
            $note | Should -Not -Match 'Power BI'
        }

        It 'Power BI only: names the measured views and the reason they outweigh the pattern' {
            $note = Get-AutomationOverrideNote -Ctx (New-B5hCtx) -Tenant @{ PbiActivityWindowDays = 27 } -HasHumanPbiSignal $true
            $note | Should -BeExactly " NI evidence sentence one. NI evidence sentence two. However, the Power BI activity log records 3 Power BI report views in the last 27 days -- a person opening or building reports, which an automation or service account would not do -- so the automation pattern is treated as inconclusive here rather than confirmed."
        }

        It 'both: the Teams sentence first, then the Power BI record as its own sentence' {
            $note = Get-AutomationOverrideNote -Ctx (New-B5hCtx) -Tenant @{ PbiActivityWindowDays = 27 } -HasHumanTeamsSignal $true -HasHumanPbiSignal $true
            $note | Should -BeExactly (" NI evidence sentence one. NI evidence sentence two." + $script:b5hTeams + " The Power BI activity log also records 3 Power BI report views in the last 27 days.")
        }

        It 'a Power BI flag passed true against an unmeasured context is dropped, never rendered as a view it cannot count' {
            Get-AutomationOverrideNote -Ctx (New-B5hCtx -Role 'Unmeasured' -Events '') -Tenant @{} -HasHumanPbiSignal $true | Should -BeExactly ''
            $note = Get-AutomationOverrideNote -Ctx (New-B5hCtx -Role 'None' -Events 0) -Tenant @{} -HasHumanTeamsSignal $true -HasHumanPbiSignal $true
            $note | Should -BeExactly (" NI evidence sentence one. NI evidence sentence two." + $script:b5hTeams)
        }

        It 'an empty NiEvidence leads straight into the contradiction with a single space' {
            $note = Get-AutomationOverrideNote -Ctx (New-B5hCtx -Evidence '') -Tenant @{} -HasHumanTeamsSignal $true
            $note | Should -BeExactly $script:b5hTeams
            $note | Should -Not -Match '  '
        }

        It 'every sentence is capitalised and period-terminated for the bullet splitter' {
            $note = Get-AutomationOverrideNote -Ctx (New-B5hCtx) -Tenant @{ PbiActivityWindowDays = 27 } -HasHumanTeamsSignal $true -HasHumanPbiSignal $true
            foreach ($s in @($note.Trim() -csplit '(?<=[.!?])\s+(?=[A-Z0-9])')) { $s | Should -Match '^[A-Z0-9]'; $s | Should -Match '\.$' }
        }
    }
}


# ============================================================
# Same-seat sweep (2026-09-03) -- the shared-mailbox-conversion claim predicate.
#
# 040-Dormant and 030-NeverSignedIn emit SHARED_MBX_CANDIDATE *instead of* the DORMANT /
# NEVER_SIGNED_IN parents that every dormancy defer list names, so nine downgrade and swap
# scenarios were pricing a licence the same report proposes to take away. This predicate is
# what they defer on, and it was previously inlined byte-identically in 090 and 260.
#
# The distinction the tests below pin is the whole point: STAMP-aware, NOT savings-aware.
# 040/030's PSTN-unmeasured hedge zeroes the figure while still advising the conversion, so
# Savings cannot separate a hedged candidate from a blocked one; only the BLOCKED arms --
# where the licence is KEPT and a downgrade is genuinely the live alternative -- stamp
# Metadata.ConversionBlocked. Both readings have a test that fails under the other.
# ============================================================
Describe 'Test-SharedMbxConversionClaimed' {
    # TWO READINGS, and the fix round exists because the wrong one shipped as the default.
    #
    # DEFAULT = SAVINGS-AWARE: only a BOOKED conversion is a claim. A HEDGED candidate --
    # 040/030's PSTN-unmeasured arm, which cannot cost the conversion while the seat holds a
    # telephony licence and the call log was never collected -- books nothing, so it silences
    # nothing. Under the shipped stamp-aware default it silenced EVERY money alternative on
    # every telephony-bearing receive-only dormant mailbox on every tenant without
    # CallRecords consent, and the row booked 0 with an empty breakdown.
    #
    # -IncludeHedged = STAMP-AWARE: PR #249's reading, kept for 090 and 260 alone, whose own
    # remedy conflicts with the unresolved telephony question rather than coexisting with it.
    #
    # BLOCKED excludes under BOTH readings.
    It 'is exported from Helpers.psm1' {
        (Get-Module Helpers).ExportedFunctions.ContainsKey('Test-SharedMbxConversionClaimed') | Should -BeTrue
    }
    It 'Returns false when SHARED_MBX_CANDIDATE is absent' {
        Test-SharedMbxConversionClaimed @{ 'DORMANT' = @([PSCustomObject]@{ Savings = [decimal]100 }) } | Should -BeFalse
        Test-SharedMbxConversionClaimed @{ 'DORMANT' = @([PSCustomObject]@{ Savings = [decimal]100 }) } -IncludeHedged | Should -BeFalse
    }
    It 'A BOOKED candidate is a claim under BOTH readings' {
        $prior = @{ 'SHARED_MBX_CANDIDATE' = @([PSCustomObject]@{ Savings = [decimal]229.20; Metadata = @{} }) }
        Test-SharedMbxConversionClaimed $prior | Should -BeTrue
        Test-SharedMbxConversionClaimed $prior -IncludeHedged | Should -BeTrue
    }
    It 'A HEDGED candidate (Savings 0, no stamp) is NOT a claim by default, and IS one under -IncludeHedged' {
        # The whole finding in one assertion pair.
        $prior = @{ 'SHARED_MBX_CANDIDATE' = @([PSCustomObject]@{ Savings = [decimal]0; Metadata = @{} }) }
        Test-SharedMbxConversionClaimed $prior | Should -BeFalse -Because 'a card that books nothing cannot double-count, and the alternatives on that seat are safe'
        Test-SharedMbxConversionClaimed $prior -IncludeHedged | Should -BeTrue -Because '090 and 260 opt in: their remedy conflicts with the open telephony question'
    }
    It 'A BLOCKED candidate is NOT a claim under EITHER reading -- the licence is kept' {
        $prior = @{ 'SHARED_MBX_CANDIDATE' = @([PSCustomObject]@{ Savings = [decimal]0; Metadata = @{ ConversionBlocked = $true } }) }
        Test-SharedMbxConversionClaimed $prior | Should -BeFalse
        Test-SharedMbxConversionClaimed $prior -IncludeHedged | Should -BeFalse
    }
    It 'A BOOKED candidate carrying ConversionBlocked is still excluded (the stamp wins over the figure)' {
        # Defensive: 040/030 never book money on a blocked arm today. Pinned so the stamp
        # cannot quietly become advisory if one ever did.
        $prior = @{ 'SHARED_MBX_CANDIDATE' = @([PSCustomObject]@{ Savings = [decimal]500; Metadata = @{ ConversionBlocked = $true } }) }
        Test-SharedMbxConversionClaimed $prior | Should -BeFalse
        Test-SharedMbxConversionClaimed $prior -IncludeHedged | Should -BeFalse
    }
    It 'A stamp present but $false does not exclude -- only $true does' {
        $prior = @{ 'SHARED_MBX_CANDIDATE' = @([PSCustomObject]@{ Savings = [decimal]229.20; Metadata = @{ ConversionBlocked = $false } }) }
        Test-SharedMbxConversionClaimed $prior | Should -BeTrue
        Test-SharedMbxConversionClaimed $prior -IncludeHedged | Should -BeTrue
    }
    It 'A prior carrying NO Metadata property at all is property-guarded, and still reads by figure' {
        Test-SharedMbxConversionClaimed @{ 'SHARED_MBX_CANDIDATE' = @([PSCustomObject]@{ Savings = [decimal]229.20 }) } | Should -BeTrue
        Test-SharedMbxConversionClaimed @{ 'SHARED_MBX_CANDIDATE' = @([PSCustomObject]@{ Savings = [decimal]0 }) } | Should -BeFalse
        Test-SharedMbxConversionClaimed @{ 'SHARED_MBX_CANDIDATE' = @([PSCustomObject]@{ Savings = [decimal]0 }) } -IncludeHedged | Should -BeTrue
    }
    It 'Returns true when only ONE of several candidate recs qualifies' {
        $prior = @{ 'SHARED_MBX_CANDIDATE' = @(
            [PSCustomObject]@{ Savings = [decimal]0; Metadata = @{ ConversionBlocked = $true } },
            [PSCustomObject]@{ Savings = [decimal]229.20; Metadata = @{} }
        ) }
        Test-SharedMbxConversionClaimed $prior | Should -BeTrue
    }
    It 'Returns false for null, empty, or an empty list under the key' {
        Test-SharedMbxConversionClaimed $null | Should -BeFalse
        Test-SharedMbxConversionClaimed @{} | Should -BeFalse
        Test-SharedMbxConversionClaimed @{ 'SHARED_MBX_CANDIDATE' = @() } | Should -BeFalse
        Test-SharedMbxConversionClaimed @{ 'SHARED_MBX_CANDIDATE' = @() } -IncludeHedged | Should -BeFalse
    }
}

Describe 'Get-HumanAppUseEvidence (owner rulings 2026-10-03: the uses 130 and 135 read as a person at work)' {
    BeforeAll {
        function script:New-HaCtx {
            param([bool]$UsesWeb = $false, [string[]]$WebApps = @(), $CpcUsageHours = $null, [string]$PbiRole = 'Unmeasured', $PbiEventCount = '')
            return [PSCustomObject]@{ UsesWeb = $UsesWeb; WebApps = $WebApps; CpcUsageHours = $CpcUsageHours; PbiRole = $PbiRole; PbiEventCount = $PbiEventCount }
        }
    }
    It 'is exported from Helpers.psm1' {
        (Get-Module Helpers).ExportedFunctions.ContainsKey('Get-HumanAppUseEvidence') | Should -BeTrue
    }
    It 'yields nothing on a null context and on a context with nothing measured' {
        @(Get-HumanAppUseEvidence -Ctx $null).Count | Should -Be 0
        @(Get-HumanAppUseEvidence -Ctx (New-HaCtx)).Count | Should -Be 0
    }
    It 'names the web apps except Outlook, and nothing when Outlook is the only one (OWA is email)' {
        @(Get-HumanAppUseEvidence -Ctx (New-HaCtx -UsesWeb $true -WebApps @('Outlook', 'Word', 'Excel'))) | Should -Be @('Office on the web (Word, Excel)')
        @(Get-HumanAppUseEvidence -Ctx (New-HaCtx -UsesWeb $true -WebApps @('Outlook'))).Count | Should -Be 0
    }
    It 'counts web use with no app named (fails closed), and no web use without the flag' {
        @(Get-HumanAppUseEvidence -Ctx (New-HaCtx -UsesWeb $true)) | Should -Be @('Office on the web')
        @(Get-HumanAppUseEvidence -Ctx (New-HaCtx -UsesWeb $false -WebApps @('Word'))).Count | Should -Be 0
    }
    It 'reads Cloud PC hours only when measured above zero, with a singular and a floor' {
        @(Get-HumanAppUseEvidence -Ctx (New-HaCtx -CpcUsageHours 0)).Count | Should -Be 0
        @(Get-HumanAppUseEvidence -Ctx (New-HaCtx -CpcUsageHours '')).Count | Should -Be 0
        @(Get-HumanAppUseEvidence -Ctx (New-HaCtx -CpcUsageHours 'n/a')).Count | Should -Be 0
        @(Get-HumanAppUseEvidence -Ctx (New-HaCtx -CpcUsageHours 1)) | Should -Be @('1 connected hour on a Cloud PC')
        @(Get-HumanAppUseEvidence -Ctx (New-HaCtx -CpcUsageHours 0.04)) | Should -Be @('under 0.1 connected hours on a Cloud PC')
        @(Get-HumanAppUseEvidence -Ctx (New-HaCtx -CpcUsageHours 7.5)) | Should -Be @('7.5 connected hours on a Cloud PC')
    }
    It 'prints Cloud PC hours with a decimal point on a comma-decimal host' {
        $orig = [System.Threading.Thread]::CurrentThread.CurrentCulture
        try {
            [System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::new('nl-NL')
            @(Get-HumanAppUseEvidence -Ctx (New-HaCtx -CpcUsageHours 7.5)) | Should -Be @('7.5 connected hours on a Cloud PC')
        } finally {
            [System.Threading.Thread]::CurrentThread.CurrentCulture = $orig
        }
    }
    It 'reads Power BI views or authoring through Test-HasHumanPbiSignal, never events tied to no person' {
        $t = @{ PbiActivityWindowDays = 27 }
        @(Get-HumanAppUseEvidence -Ctx (New-HaCtx -PbiRole 'Viewer' -PbiEventCount 3) -Tenant $t) | Should -Be @('3 Power BI report views in the last 27 days')
        @(Get-HumanAppUseEvidence -Ctx (New-HaCtx -PbiRole 'Author' -PbiEventCount 1) -Tenant $t) | Should -Be @('1 Power BI authoring event in the last 27 days')
        @(Get-HumanAppUseEvidence -Ctx (New-HaCtx -PbiRole 'Unknown' -PbiEventCount 9) -Tenant $t).Count | Should -Be 0
        @(Get-HumanAppUseEvidence -Ctx (New-HaCtx -PbiRole 'None' -PbiEventCount 0) -Tenant $t).Count | Should -Be 0
    }
    It 'returns one phrase per signal present, in a fixed order' {
        $all = @(Get-HumanAppUseEvidence -Ctx (New-HaCtx -UsesWeb $true -WebApps @('Word') -CpcUsageHours 5 -PbiRole 'Viewer' -PbiEventCount 2) -Tenant @{ PbiActivityWindowDays = 30 })
        $all | Should -Be @('Office on the web (Word)', '5 connected hours on a Cloud PC', '2 Power BI report views in the last 30 days')
    }
}

Describe 'Test-LegacyServiceReplacementBooked (2026-10-02, the opposite-Exchange-routes follow-up)' {
    # The ONE predicate every later right-sizer stands down on beside 130's booked whole-stack
    # replacement. SAVINGS-AWARE: a LEGACY_SERVICE card that books nothing keeps the stack, so a
    # later downgrade is a live alternative there.
    It 'is exported from Helpers.psm1' {
        (Get-Module Helpers).ExportedFunctions.ContainsKey('Test-LegacyServiceReplacementBooked') | Should -BeTrue
    }
    It 'A booked LEGACY_SERVICE card is a claim' {
        Test-LegacyServiceReplacementBooked @{ 'LEGACY_SERVICE' = @([PSCustomObject]@{ Savings = [decimal]365.88 }) } | Should -BeTrue
    }
    It 'A LEGACY_SERVICE card that books nothing is NOT a claim -- the hedged arms keep the stack' {
        Test-LegacyServiceReplacementBooked @{ 'LEGACY_SERVICE' = @([PSCustomObject]@{ Savings = [decimal]0 }) } | Should -BeFalse
    }
    It 'Returns true when only ONE of several LEGACY_SERVICE recs books' {
        Test-LegacyServiceReplacementBooked @{ 'LEGACY_SERVICE' = @(
            [PSCustomObject]@{ Savings = [decimal]0 },
            [PSCustomObject]@{ Savings = [decimal]40.80 }
        ) } | Should -BeTrue
    }
    It 'Another tag that books is not this claim' {
        Test-LegacyServiceReplacementBooked @{ 'DUPLICATE' = @([PSCustomObject]@{ Savings = [decimal]82.80 }) } | Should -BeFalse
    }
    It 'Returns false for null, empty, an empty list or a null entry under the key, and a prior with no Savings property' {
        Test-LegacyServiceReplacementBooked $null | Should -BeFalse
        Test-LegacyServiceReplacementBooked @{} | Should -BeFalse
        Test-LegacyServiceReplacementBooked @{ 'LEGACY_SERVICE' = @() } | Should -BeFalse
        Test-LegacyServiceReplacementBooked @{ 'LEGACY_SERVICE' = @($null) } | Should -BeFalse
        Test-LegacyServiceReplacementBooked @{ 'LEGACY_SERVICE' = @([PSCustomObject]@{ Tier = 2 }) } | Should -BeFalse
    }
}

Describe 'Test-ForwardingReclaimBooked (2026-10-05, the downgrades beside the forward-only reclaim)' {
    # The ONE predicate every later card stands down on beside 135's booked Mail Contact conversion.
    # SAVINGS-AWARE: a FORWARDING_MAILBOX card that books nothing (an internal forward, activity
    # beyond the forward, earlier cards that already count the whole licence) is not a claim.
    It 'is exported from Helpers.psm1' {
        (Get-Module Helpers).ExportedFunctions.ContainsKey('Test-ForwardingReclaimBooked') | Should -BeTrue
    }
    It 'A booked FORWARDING_MAILBOX card is a claim' {
        Test-ForwardingReclaimBooked @{ 'FORWARDING_MAILBOX' = @([PSCustomObject]@{ Savings = [decimal]476.04 }) } | Should -BeTrue
    }
    It 'A FORWARDING_MAILBOX card that books nothing is NOT a claim' {
        Test-ForwardingReclaimBooked @{ 'FORWARDING_MAILBOX' = @([PSCustomObject]@{ Savings = [decimal]0 }) } | Should -BeFalse
    }
    It 'Returns true when only ONE of several FORWARDING_MAILBOX recs books' {
        Test-ForwardingReclaimBooked @{ 'FORWARDING_MAILBOX' = @(
            [PSCustomObject]@{ Savings = [decimal]0 },
            [PSCustomObject]@{ Savings = [decimal]42.00 }
        ) } | Should -BeTrue
    }
    It 'Another tag that books is not this claim -- the legacy replacement included' {
        Test-ForwardingReclaimBooked @{ 'LEGACY_SERVICE' = @([PSCustomObject]@{ Savings = [decimal]365.88 }) } | Should -BeFalse
        Test-ForwardingReclaimBooked @{ 'DUPLICATE' = @([PSCustomObject]@{ Savings = [decimal]82.80 }) } | Should -BeFalse
    }
    It 'Returns false for null, empty, an empty list or a null entry under the key, and a prior with no Savings property' {
        Test-ForwardingReclaimBooked $null | Should -BeFalse
        Test-ForwardingReclaimBooked @{} | Should -BeFalse
        Test-ForwardingReclaimBooked @{ 'FORWARDING_MAILBOX' = @() } | Should -BeFalse
        Test-ForwardingReclaimBooked @{ 'FORWARDING_MAILBOX' = @($null) } | Should -BeFalse
        Test-ForwardingReclaimBooked @{ 'FORWARDING_MAILBOX' = @([PSCustomObject]@{ Tier = 2 }) } | Should -BeFalse
    }

    # -HoldSafe (owner ruling 2026-10-09): 135 stamps Metadata.HoldBlocked on a conversion that books its figure while
    # the mailbox is on a confirmed litigation hold. A card passing -HoldSafe keeps the Exchange plan and archive, so a
    # stamped card is no claim against it; the default is unchanged.
    It '-HoldSafe: a stamped booked card is NOT a claim with the switch and IS one without it' {
        $prior = @{ 'FORWARDING_MAILBOX' = @([PSCustomObject]@{ Savings = [decimal]476.04; Metadata = @{ HoldBlocked = $true } }) }
        Test-ForwardingReclaimBooked $prior -HoldSafe | Should -BeFalse
        Test-ForwardingReclaimBooked $prior | Should -BeTrue
    }
    It '-HoldSafe: a stamp of $false, no stamp, and no Metadata property at all are each still a claim with the switch' {
        Test-ForwardingReclaimBooked @{ 'FORWARDING_MAILBOX' = @([PSCustomObject]@{ Savings = [decimal]476.04; Metadata = @{ HoldBlocked = $false } }) } -HoldSafe | Should -BeTrue
        Test-ForwardingReclaimBooked @{ 'FORWARDING_MAILBOX' = @([PSCustomObject]@{ Savings = [decimal]476.04; Metadata = @{} }) } -HoldSafe | Should -BeTrue
        Test-ForwardingReclaimBooked @{ 'FORWARDING_MAILBOX' = @([PSCustomObject]@{ Savings = [decimal]476.04 }) } -HoldSafe | Should -BeTrue
    }
    It '-HoldSafe: two cards, one stamped and one not, are a claim with the switch' {
        Test-ForwardingReclaimBooked @{ 'FORWARDING_MAILBOX' = @(
            [PSCustomObject]@{ Savings = [decimal]476.04; Metadata = @{ HoldBlocked = $true } },
            [PSCustomObject]@{ Savings = [decimal]42.00; Metadata = @{} }
        ) } -HoldSafe | Should -BeTrue
    }
    It '-HoldSafe: a stamped card that books nothing is no claim either way' {
        $prior = @{ 'FORWARDING_MAILBOX' = @([PSCustomObject]@{ Savings = [decimal]0; Metadata = @{ HoldBlocked = $true } }) }
        Test-ForwardingReclaimBooked $prior | Should -BeFalse
        Test-ForwardingReclaimBooked $prior -HoldSafe | Should -BeFalse
    }
}

Describe 'Test-DormancyRemovalPresent (2026-10-09 hold ruling -- the presence reading of the four dormancy tags)' {
    # The PRESENCE-based counterpart of Test-FullCostRemovalClaimed, for the cards that stand down on the TAG
    # itself: it replaces the four inline ContainsKey terms and reads every input that carries no hold stamp
    # exactly as those did. With -HoldSafe, a tag whose recs are ALL stamped Metadata.HoldBlocked reads absent.
    It 'is exported from Helpers.psm1, and the private stamp reader is not' {
        (Get-Module Helpers).ExportedFunctions.ContainsKey('Test-DormancyRemovalPresent') | Should -BeTrue
        (Get-Module Helpers).ExportedFunctions.ContainsKey('Test-LoaHoldBlockedRec') | Should -BeFalse
    }
    It 'counts each of the four tags by presence, whatever the rec books' {
        foreach ($t in 'DORMANT', 'DORMANT_ADMIN', 'AUTOMATION_ACCOUNT', 'NEVER_SIGNED_IN') {
            Test-DormancyRemovalPresent @{ $t = @([PSCustomObject]@{ Savings = [decimal]100 }) } | Should -BeTrue -Because "$t at Savings 100"
            Test-DormancyRemovalPresent @{ $t = @([PSCustomObject]@{ Savings = [decimal]0 }) } | Should -BeTrue -Because "$t at Savings 0 still counts: the later card's advice is void either way"
        }
    }
    It 'reads null, an empty prior set and unrelated tags as not present' {
        Test-DormancyRemovalPresent $null | Should -BeFalse
        Test-DormancyRemovalPresent @{} | Should -BeFalse
        Test-DormancyRemovalPresent @{ 'STALE_SIGNIN' = @([PSCustomObject]@{ Savings = [decimal]0 }); 'ONBOARDING_WATCH' = @([PSCustomObject]@{ Savings = [decimal]0 }); 'NO_ACTIVITY' = @([PSCustomObject]@{ Savings = [decimal]100 }) } | Should -BeFalse
    }
    It 'keeps the ContainsKey reading of a key with an empty list, with and without the switch (the existing fixtures build "DORMANT already fired" this way)' {
        Test-DormancyRemovalPresent @{ 'DORMANT' = @() } | Should -BeTrue
        Test-DormancyRemovalPresent @{ 'DORMANT' = @() } -HoldSafe | Should -BeTrue
        Test-DormancyRemovalPresent @{ 'NEVER_SIGNED_IN' = @($null) } -HoldSafe | Should -BeTrue
    }
    It 'reads a single rec stored without an array wrapper' {
        Test-DormancyRemovalPresent @{ 'DORMANT' = [PSCustomObject]@{ Savings = [decimal]100; Metadata = @{ HoldBlocked = $true } } } | Should -BeTrue
        Test-DormancyRemovalPresent @{ 'DORMANT' = [PSCustomObject]@{ Savings = [decimal]100; Metadata = @{ HoldBlocked = $true } } } -HoldSafe | Should -BeFalse
    }

    Context '-HoldSafe' {
        It 'a tag whose only rec is stamped reads absent with the switch, for each of the four tags' {
            foreach ($t in 'DORMANT', 'DORMANT_ADMIN', 'AUTOMATION_ACCOUNT', 'NEVER_SIGNED_IN') {
                $prior = @{ $t = @([PSCustomObject]@{ Savings = [decimal]100; Metadata = @{ HoldBlocked = $true } }) }
                Test-DormancyRemovalPresent $prior -HoldSafe | Should -BeFalse -Because "$t is a removal that waits on the hold"
            }
        }
        It 'WITHOUT the switch the stamp is ignored: the same priors read present' {
            foreach ($t in 'DORMANT', 'DORMANT_ADMIN', 'AUTOMATION_ACCOUNT', 'NEVER_SIGNED_IN') {
                $prior = @{ $t = @([PSCustomObject]@{ Savings = [decimal]100; Metadata = @{ HoldBlocked = $true } }) }
                Test-DormancyRemovalPresent $prior | Should -BeTrue -Because "a consumer that has not declared its remedy hold-safe keeps standing down beside $t"
            }
        }
        It 'a stamp of $false, no stamp and no Metadata property each still read present with the switch' {
            Test-DormancyRemovalPresent @{ 'DORMANT' = @([PSCustomObject]@{ Savings = [decimal]100; Metadata = @{ HoldBlocked = $false } }) } -HoldSafe | Should -BeTrue
            Test-DormancyRemovalPresent @{ 'DORMANT' = @([PSCustomObject]@{ Savings = [decimal]100; Metadata = @{} }) } -HoldSafe | Should -BeTrue
            Test-DormancyRemovalPresent @{ 'DORMANT' = @([PSCustomObject]@{ Savings = [decimal]100 }) } -HoldSafe | Should -BeTrue
        }
        It 'two recs under one tag, one stamped and one not, read present with the switch' {
            $prior = @{ 'DORMANT' = @(
                [PSCustomObject]@{ Savings = [decimal]100; Metadata = @{ HoldBlocked = $true } },
                [PSCustomObject]@{ Savings = [decimal]0; Metadata = @{} }
            ) }
            Test-DormancyRemovalPresent $prior -HoldSafe | Should -BeTrue
        }
        It 'a stamped tag beside an unstamped OTHER dormancy tag still reads present with the switch' {
            $prior = @{
                'DORMANT'            = @([PSCustomObject]@{ Savings = [decimal]100; Metadata = @{ HoldBlocked = $true } })
                'AUTOMATION_ACCOUNT' = @([PSCustomObject]@{ Savings = [decimal]0; Metadata = @{} })
            }
            Test-DormancyRemovalPresent $prior -HoldSafe | Should -BeTrue
        }
    }

    Context '-Tags' {
        It 'tests only the tags it is given: a subset does not see a tag outside it' {
            $prior = @{ 'DORMANT_ADMIN' = @([PSCustomObject]@{ Savings = [decimal]0 }) }
            Test-DormancyRemovalPresent $prior | Should -BeTrue
            Test-DormancyRemovalPresent $prior -Tags 'DORMANT', 'NEVER_SIGNED_IN' | Should -BeFalse
            Test-DormancyRemovalPresent $prior -Tags 'DORMANT', 'DORMANT_ADMIN' | Should -BeTrue
        }
        It 'the switch applies inside a subset too' {
            $prior = @{ 'NEVER_SIGNED_IN' = @([PSCustomObject]@{ Savings = [decimal]100; Metadata = @{ HoldBlocked = $true } }) }
            Test-DormancyRemovalPresent $prior -Tags 'DORMANT', 'NEVER_SIGNED_IN' | Should -BeTrue
            Test-DormancyRemovalPresent $prior -Tags 'DORMANT', 'NEVER_SIGNED_IN' -HoldSafe | Should -BeFalse
        }
    }
}

Describe 'Get-HoldDisclosure carries Confirmed -- true only for a hold READ from Exchange Online (2026-10-09 hold ruling)' {
    # Producers (030, 040) stamp Metadata.HoldBlocked from this flag. An unverified hold is a check still to make,
    # not a hold to wait on, so it is deliberately NOT Confirmed -- on a -SkipEXO run every mailbox account's removal is
    # hold-unverified, and stamping those would release the later cards on every dormant seat of such a run.
    It 'a confirmed hold on a verified mailbox: Confirmed and Demote' {
        $result = Get-HoldDisclosure -Ctx @{ IsLitigationHold = $true; MailboxType = 'UserMailbox' } -Tenant @{ ExoConnected = $true; ExoDataPopulated = $true }
        $result.Confirmed | Should -BeTrue
        $result.Demote | Should -BeTrue
        $result.Suffix | Should -BeLike '*CAUTION*'
    }
    It 'Exchange Online unverified (not connected, with mailbox evidence): demoted but NOT Confirmed' {
        $result = Get-HoldDisclosure -Ctx @{ IsLitigationHold = $false; MailboxSizeMB = 500 } -Tenant @{ ExoConnected = $false }
        $result.Demote | Should -BeTrue
        $result.Confirmed | Should -BeFalse
        $result.Suffix | Should -BeLike '*NOTE*'
    }
    It 'Exchange Online unverified wins over a stale IsLitigationHold = true: still NOT Confirmed' {
        $result = Get-HoldDisclosure -Ctx @{ IsLitigationHold = $true; MailboxSizeMB = 500 } -Tenant @{ ExoConnected = $false }
        $result.Demote | Should -BeTrue
        $result.Confirmed | Should -BeFalse
    }
    It 'this mailbox missed by the sweep on a populated tenant (the hybrid case): NOT Confirmed even with the hold flag set' {
        $result = Get-HoldDisclosure -Ctx @{ IsLitigationHold = $true; MailboxType = ''; EffectiveSkuSet = @('EXCHANGE_S_STANDARD') } -Tenant @{ ExoConnected = $true; ExoDataPopulated = $true }
        $result.Demote | Should -BeTrue
        $result.Confirmed | Should -BeFalse
        $result.Suffix | Should -BeLike '*could not be verified*'
    }
    It 'the cross-premises archive NOTE: demoted but NOT Confirmed' {
        $result = Get-HoldDisclosure -Ctx @{ IsLitigationHold = $false; MailboxType = ''; EffectiveSkuSet = @('EXCHANGE_S_STANDARD'); MailboxLocation = 'OnPremises'; HasCrossPremisesArchive = $true } -Tenant @{ ExoConnected = $true; ExoDataPopulated = $true }
        $result.Demote | Should -BeTrue
        $result.Confirmed | Should -BeFalse
        $result.Suffix | Should -BeLike '*cloud-resident*'
    }
    It 'the clean case: nothing to disclose, nothing Confirmed' {
        $result = Get-HoldDisclosure -Ctx @{ IsLitigationHold = $false } -Tenant @{ ExoConnected = $true }
        $result.Demote | Should -BeFalse
        $result.Confirmed | Should -BeFalse
        $result.Suffix | Should -Be ''
    }
    It 'every silent return carries the key too: no cloud mailbox, and unverified with no mailbox evidence at all' {
        $none = Get-HoldDisclosure -Ctx @{ IsLitigationHold = $false; MailboxType = ''; EffectiveSkuSet = @('EXCHANGE_S_STANDARD'); MailboxLocation = 'OnPremises'; HasCrossPremisesArchive = $false } -Tenant @{ ExoConnected = $true; ExoDataPopulated = $true }
        $none.ContainsKey('Confirmed') | Should -BeTrue
        $none.Confirmed | Should -BeFalse
        $silent = Get-HoldDisclosure -Ctx @{ IsLitigationHold = $false } -Tenant @{ ExoConnected = $false }
        $silent.ContainsKey('Confirmed') | Should -BeTrue
        $silent.Confirmed | Should -BeFalse
        $silent.Demote | Should -BeFalse
    }
}

Describe 'Test-WholeAccountRouteBooked (2026-10-09 route ruling -- a Savings-0 card beside a booked whole-account route is void)' {
    # ONE predicate for the route question the informational cards ask: GUEST_REVIEW, LEGACY_SERVICE, FORWARDING_MAILBOX,
    # SHARED_MAILBOX and NON_HUMAN_PREMIUM at Savings > 0, and Test-AnyFullRemovalClaimed's dormancy removals. Savings-aware
    # throughout (a route that books nothing leaves the licence on the account), and with NO hold-safe reading: a removal that
    # waits on a litigation hold is still a route to a card that advises on USING the licence.
    It 'is exported, takes the prior results alone, and has no -HoldSafe switch' {
        (Get-Module Helpers).ExportedFunctions.ContainsKey('Test-WholeAccountRouteBooked') | Should -BeTrue
        $names = @((Get-Command Test-WholeAccountRouteBooked).Parameters.Keys | Where-Object { $_ -notin [System.Management.Automation.PSCmdlet]::CommonParameters })
        $names | Should -Be @('priorResults')
    }

    It '<Tag> at Savings > 0 is a booked route' -ForEach @(
        @{ Tag = 'GUEST_REVIEW' }, @{ Tag = 'LEGACY_SERVICE' }, @{ Tag = 'FORWARDING_MAILBOX' }, @{ Tag = 'SHARED_MAILBOX' }, @{ Tag = 'NON_HUMAN_PREMIUM' }
        @{ Tag = 'DORMANT' }, @{ Tag = 'DORMANT_ADMIN' }, @{ Tag = 'AUTOMATION_ACCOUNT' }, @{ Tag = 'NEVER_SIGNED_IN' }
        @{ Tag = 'SHARED_MBX_CANDIDATE' }, @{ Tag = 'NO_ACTIVITY' }, @{ Tag = 'BACKGROUND_SYNC' }
    ) {
        Test-WholeAccountRouteBooked @{ $Tag = @([PSCustomObject]@{ Savings = [decimal]100 }) } | Should -BeTrue
    }

    It '<Tag> at Savings 0 is not a route: the licence stays on the account and the later card is a live alternative' -ForEach @(
        @{ Tag = 'GUEST_REVIEW' }, @{ Tag = 'LEGACY_SERVICE' }, @{ Tag = 'FORWARDING_MAILBOX' }, @{ Tag = 'SHARED_MAILBOX' }, @{ Tag = 'NON_HUMAN_PREMIUM' }
        @{ Tag = 'DORMANT' }, @{ Tag = 'DORMANT_ADMIN' }, @{ Tag = 'AUTOMATION_ACCOUNT' }, @{ Tag = 'NEVER_SIGNED_IN' }
        @{ Tag = 'SHARED_MBX_CANDIDATE' }, @{ Tag = 'NO_ACTIVITY' }, @{ Tag = 'BACKGROUND_SYNC' }
    ) {
        Test-WholeAccountRouteBooked @{ $Tag = @([PSCustomObject]@{ Savings = [decimal]0 }) } | Should -BeFalse
    }

    It 'a shared mailbox that keeps its licence is no route, at any Savings: SHARED_MAILBOX_HOLD and SHARED_MAILBOX_RETAIN are separate keys' {
        foreach ($t in 'SHARED_MAILBOX_HOLD', 'SHARED_MAILBOX_RETAIN') {
            Test-WholeAccountRouteBooked @{ $t = @([PSCustomObject]@{ Savings = [decimal]0 }) } | Should -BeFalse
            Test-WholeAccountRouteBooked @{ $t = @([PSCustomObject]@{ Savings = [decimal]500 }) } | Should -BeFalse -Because "$t keeps the licence on the mailbox"
        }
    }

    It 'a blocked or hedged shared-mailbox conversion is no route, and a booked one is' {
        Test-WholeAccountRouteBooked @{ 'SHARED_MBX_CANDIDATE' = @([PSCustomObject]@{ Savings = [decimal]100; Metadata = @{ ConversionBlocked = $true } }) } | Should -BeFalse
        Test-WholeAccountRouteBooked @{ 'SHARED_MBX_CANDIDATE' = @([PSCustomObject]@{ Savings = [decimal]0; Metadata = @{} }) } | Should -BeFalse
        Test-WholeAccountRouteBooked @{ 'SHARED_MBX_CANDIDATE' = @([PSCustomObject]@{ Savings = [decimal]100; Metadata = @{} }) } | Should -BeTrue
    }

    It '050''s right-size is no route (it keeps a cheaper licence), its flat removal is' -ForEach @(
        @{ Tag = 'NO_ACTIVITY' }, @{ Tag = 'BACKGROUND_SYNC' }
    ) {
        Test-WholeAccountRouteBooked @{ $Tag = @([PSCustomObject]@{ Savings = [decimal]100; Metadata = @{ NoActRightsizeSave = $true } }) } | Should -BeFalse
        Test-WholeAccountRouteBooked @{ $Tag = @([PSCustomObject]@{ Savings = [decimal]100; Metadata = @{} }) } | Should -BeTrue
    }

    It 'a removal that waits on a litigation hold (Metadata.HoldBlocked) is still a route -- there is NO hold-safe reading here' -ForEach @(
        @{ Tag = 'DORMANT' }, @{ Tag = 'DORMANT_ADMIN' }, @{ Tag = 'AUTOMATION_ACCOUNT' }, @{ Tag = 'NEVER_SIGNED_IN' }, @{ Tag = 'FORWARDING_MAILBOX' }, @{ Tag = 'NO_ACTIVITY' }
    ) {
        $prior = @{ $Tag = @([PSCustomObject]@{ Savings = [decimal]100; Metadata = @{ HoldBlocked = $true } }) }
        Test-WholeAccountRouteBooked $prior | Should -BeTrue -Because 'an informational card about using a licence is void beside a removal that merely waits on a hold'
        Test-FullCostRemovalClaimed $prior -HoldSafe | Should -Not -Be $true -Because 'the control: the claim helpers'' -HoldSafe reading would have let a hold-safe money card through'
    }

    It 'reads null, an empty prior set, unrelated tags and malformed entries as not booked' {
        Test-WholeAccountRouteBooked $null | Should -BeFalse
        Test-WholeAccountRouteBooked @{} | Should -BeFalse
        Test-WholeAccountRouteBooked @{ 'STALE_SIGNIN' = @([PSCustomObject]@{ Savings = [decimal]100 }); 'ONBOARDING_WATCH' = @([PSCustomObject]@{ Savings = [decimal]100 })
                                         'E3_TO_E1' = @([PSCustomObject]@{ Savings = [decimal]100 }); 'DUPLICATE' = @([PSCustomObject]@{ Savings = [decimal]100 }) } | Should -BeFalse
        Test-WholeAccountRouteBooked @{ 'GUEST_REVIEW' = @($null) } | Should -BeFalse
        Test-WholeAccountRouteBooked @{ 'GUEST_REVIEW' = @([PSCustomObject]@{ Text = 'no Savings value' }) } | Should -BeFalse
        Test-WholeAccountRouteBooked @{ 'FORWARDING_MAILBOX' = @() } | Should -BeFalse
    }

    It 'one booked rec among several at 0 is enough, and a single rec stored without an array wrapper reads the same' {
        Test-WholeAccountRouteBooked @{ 'GUEST_REVIEW' = @([PSCustomObject]@{ Savings = [decimal]0 }, [PSCustomObject]@{ Savings = [decimal]5 }) } | Should -BeTrue
        Test-WholeAccountRouteBooked @{ 'GUEST_REVIEW' = [PSCustomObject]@{ Savings = [decimal]5 } } | Should -BeTrue
        Test-WholeAccountRouteBooked @{ 'GUEST_REVIEW' = [PSCustomObject]@{ Savings = [decimal]0 } } | Should -BeFalse
    }
}

Describe 'Test-FullCostRemovalClaimed learns the shared-mailbox conversion claim (same-seat sweep 2026-09-03)' {
    # The delegation closes 070-DuplicateDetection, 095-Shelfware, 210-ArchiveWaste,
    # 230-DefenderOverlap, 232-EntraSuiteOverlap, 240-PowerBIProWaste and every other
    # consumer of the two shared predicates without touching their own code -- and it
    # delegates with the SAVINGS-AWARE default, so it keeps this helper's "Savings ALONE"
    # rule instead of carving an exception into it.
    It 'Returns true for a BOOKED candidate' {
        Test-FullCostRemovalClaimed @{ 'SHARED_MBX_CANDIDATE' = @([PSCustomObject]@{ Savings = [decimal]229.20; Metadata = @{} }) } | Should -BeTrue
    }
    It 'Returns FALSE for a HEDGED candidate -- the delegated term obeys the savings rule like every other tag' {
        Test-FullCostRemovalClaimed @{ 'SHARED_MBX_CANDIDATE' = @([PSCustomObject]@{ Savings = [decimal]0; Metadata = @{} }) } | Should -BeFalse
    }
    It 'Returns FALSE for a BLOCKED candidate' {
        Test-FullCostRemovalClaimed @{ 'SHARED_MBX_CANDIDATE' = @([PSCustomObject]@{ Savings = [decimal]0; Metadata = @{ ConversionBlocked = $true } }) } | Should -BeFalse
    }
    It 'Test-AnyFullRemovalClaimed inherits it, all three states' {
        Test-AnyFullRemovalClaimed @{ 'SHARED_MBX_CANDIDATE' = @([PSCustomObject]@{ Savings = [decimal]229.20; Metadata = @{} }) } | Should -BeTrue
        Test-AnyFullRemovalClaimed @{ 'SHARED_MBX_CANDIDATE' = @([PSCustomObject]@{ Savings = [decimal]0; Metadata = @{} }) } | Should -BeFalse
        Test-AnyFullRemovalClaimed @{ 'SHARED_MBX_CANDIDATE' = @([PSCustomObject]@{ Savings = [decimal]0; Metadata = @{ ConversionBlocked = $true } }) } | Should -BeFalse
    }
    It 'The four dormancy tags keep their savings-aware reading' {
        foreach ($t in 'DORMANT', 'DORMANT_ADMIN', 'AUTOMATION_ACCOUNT', 'NEVER_SIGNED_IN') {
            Test-FullCostRemovalClaimed @{ $t = @([PSCustomObject]@{ Savings = [decimal]0 }) } | Should -BeFalse -Because "$t at Savings 0 books nothing and is not a claim"
        }
    }
    It 'STALE_SIGNIN stays excluded' {
        Test-FullCostRemovalClaimed @{ 'STALE_SIGNIN' = @([PSCustomObject]@{ Savings = [decimal]100 }) } | Should -BeFalse
    }
    It 'SOURCE PIN: no scenario tests SHARED_MBX_CANDIDATE by bare presence outside the named allow-list' {
        # The bug this catches is the one 256-ExoOnlyDowngrade had: a bare
        # ContainsKey('SHARED_MBX_CANDIDATE') that BOOKS money, so a hedged conversion --
        # which claims nothing -- silenced a real finding. Any file that reasons about the
        # candidate must go through Test-SharedMbxConversionClaimed, which forces the author
        # to choose a reading, EXCEPT the two below.
        #
        # THE ALLOW-LIST, each with the reason it is safe presence-based:
        #   130-LegacyServiceAccount -- its POP3/IMAP legacy-auth gate cannot be satisfied by
        #     a receive-only dormant mailbox, so the two populations do not meet.
        #   140-SecurityGap -- books no Savings at all (it prices ComplianceCost), so there
        #     is no figure for a hedged conversion to suppress.
        $allowed = @('130-LegacyServiceAccount.ps1', '140-SecurityGap.ps1')
        $scenDir = Join-Path $PSScriptRoot '..\scenarios'
        $files = @(Get-ChildItem -LiteralPath $scenDir -Filter '*.ps1')
        $files.Count | Should -BeGreaterThan 60 -Because 'non-vacuity: a scan over an empty directory would pass while proving nothing'

        # PER CODE LINE, not per file. A file-scoped check ("does this file mention the
        # helper anywhere?") let a bare presence test hide inside a file that already had a
        # legitimate helper call elsewhere -- measured: inserting
        # ContainsKey('SHARED_MBX_CANDIDATE') into 090, itself a helper caller, produced no
        # offender at all. The mutation for this pin is exactly that insertion.
        $offenders = @()
        foreach ($f in $files) {
            if ($f.Name -in $allowed) { continue }
            $raw = Get-Content -LiteralPath $f.FullName -Raw
            if ($raw -notmatch 'SHARED_MBX_CANDIDATE') { continue }
            $lineNo = 0
            foreach ($line in ($raw -split "`r?`n")) {
                $lineNo++
                # COMMENT BOUNDARY, quote-aware. A '#' inside a string is not a comment, so
                # a naive IndexOf('#') could hide a real check behind an earlier literal
                # such as 'a#b'. Walk the line tracking quote state and cut at the first
                # '#' that is genuinely outside quotes.
                $codePart = $line
                $inSingle = $false
                $inDouble = $false
                for ($i = 0; $i -lt $line.Length; $i++) {
                    $ch = $line[$i]
                    if ($ch -eq "'" -and -not $inDouble) { $inSingle = -not $inSingle; continue }
                    if ($ch -eq '"' -and -not $inSingle) { $inDouble = -not $inDouble; continue }
                    if ($ch -eq '#' -and -not $inSingle -and -not $inDouble) {
                        $codePart = $line.Substring(0, $i)
                        break
                    }
                }
                # COUNT occurrences rather than exempting the line. A sanctioned line names
                # the tag ZERO times: Test-SharedMbxConversionClaimed takes $priorResults and
                # never the tag itself, so there is no legitimate reason for a code line
                # outside the allow-list to carry it. Exempting any line that merely MENTIONS
                # the helper let a hybrid pass --
                # `(Test-SharedMbxConversionClaimed $p) -or $p.ContainsKey('SHARED_MBX_CANDIDATE')`
                # is half sanctioned and half the very defect this pin exists for.
                #
                # Quote-agnostic: PowerShell accepts both '...' and "..." for the literal.
                #
                # OUT OF REACH, stated rather than pretended: a concatenated or computed
                # reference ('SHARED_MBX' + '_CANDIDATE', a variable, a format string) cannot
                # be caught by a source scan at all. This pin raises the cost of the
                # accidental form; it is not a security boundary against a determined one.
                # PRODUCERS are exempt structurally, not by name, and PER ASSIGNMENT: the
                # text that ASSIGNS the tag emits the claim rather than reasoning about
                # someone else's (030 and 040 today), and a future producer needs no
                # allow-list edit. Only the assignment itself is removed before counting --
                # a bare presence check elsewhere in the same file, or even on the SAME LINE
                # after a semicolon, is still an offender, and a COMMENT quoting the
                # assignment exempts nothing because it was cut off with the rest of the
                # comment above. (A whole-file exemption keyed on the raw text let the first
                # two through; a per-line `continue` let the same-line form through.)
                $codeSansAssign = [regex]::Replace($codePart, 'Tag\s*=\s*[''"]SHARED_MBX_CANDIDATE[''"]', '')
                $hits = [regex]::Matches($codeSansAssign, '[''"]SHARED_MBX_CANDIDATE[''"]').Count
                if ($hits -gt 0) { $offenders += "$($f.Name):$lineNo" }
            }
        }
        ($offenders -join ', ') | Should -BeNullOrEmpty `
            -Because 'a scenario reasoning about the conversion claim must pick a reading through the helper, or be named in the allow-list above with its reason'

        # And the allow-list itself must stay honest: both entries must really still be
        # presence-based, or they are stale exemptions hiding a real consumer.
        foreach ($a in $allowed) {
            $raw = Get-Content -LiteralPath (Join-Path $scenDir $a) -Raw
            $raw | Should -Match 'SHARED_MBX_CANDIDATE' -Because "$a is exempted for a reason that assumes it still mentions the tag"
        }
    }

    It 'SOURCE PIN: only 090, 256 and 260 ask for the stamp-aware reading' {
        # A defer added elsewhere with -IncludeHedged would silently reopen the finding this
        # round fixed, and no behavioural test on a BOOKED seat would notice.
        $scenDir = Join-Path $PSScriptRoot '..\scenarios'
        $withSwitch = @(Get-ChildItem -LiteralPath $scenDir -Filter '*.ps1' | Where-Object {
            (Get-Content -LiteralPath $_.FullName -Raw) -match 'Test-SharedMbxConversionClaimed[^\r\n]*-IncludeHedged'
        } | ForEach-Object { $_.Name } | Sort-Object)
        $withSwitch | Should -Not -BeNullOrEmpty -Because 'non-vacuity: a scan that matched nothing would pass while proving nothing'
        $withSwitch | Should -Be @('090-TeamsUnbundling.ps1', '256-ExoOnlyDowngrade.ps1', '260-BizPremiumSecurityWaste.ps1')
    }
}

Describe 'Get-PaidSkuStack (Tier-1 stamping convention) -- what a whole-stack removal claims' {
    BeforeAll {
        function script:New-StackTenant {
            # The HashSet is built INSIDE this function and never crosses a function return
            # boundary on its own -- a helper that returned the bare set would have it
            # ENUMERATED into the output stream, so a 1-element set arrives as a plain
            # System.String and .Contains() silently becomes a substring test. That is the
            # trap Helpers.psm1's Test-IdentityOnlyLicenseStack documents, and it produced a fail-open-looking
            # result here on the first draft of these tests. Built with New-Object + .Add()
            # so it mirrors SkuInventory.psm1:135-138, which is where the real set comes from.
            param([string[]]$Free)
            $set = New-Object -TypeName 'System.Collections.Generic.HashSet[string]' -ArgumentList ([StringComparer]::OrdinalIgnoreCase)
            foreach ($s in $Free) { [void]$set.Add($s) }
            # A FreeSkuSet only means something beside the price list it was built from (it IS the
            # 0.00 rows of that list), and Get-PaidSkuStack reads "free" through
            # Test-SkuRecognisedFree, whose load gate recognises nothing as free without a price
            # list. So the fixture carries the rows: every free SKU at 0.00, plus one positive row.
            # (The one fixture changed for the owner's ruling of 2026-10-09; no assertion changed.)
            $prices = @{ SPE_E3 = [decimal]39.67 }
            foreach ($s in $Free) { $prices[$s] = [decimal]0 }
            @{ SkuData = @{ FreeSkuSet = $set; MonthlyPrices = $prices } }
        }
        function script:New-StackCtx {
            # PSCustomObject on purpose: this file does not import Classes.psm1 and the helper
            # reads only .SkuList (its param is untyped for exactly that reason).
            param([string[]]$SkuList)
            [PSCustomObject]@{ SkuList = $SkuList }
        }
    }

    It 'Drops the free co-held SKUs and keeps the paid ones, in SkuList order' {
        $stack = Get-PaidSkuStack -Ctx (New-StackCtx -SkuList @('SPE_E3', 'FLOW_FREE', 'VISIOCLIENT', 'TEAMS_EXPLORATORY')) `
                                  -Tenant (New-StackTenant -Free @('FLOW_FREE', 'TEAMS_EXPLORATORY'))
        $stack | Should -Be @('SPE_E3', 'VISIOCLIENT')
    }

    It 'Returns an EMPTY ARRAY, never $null, for a seat with no SKUs at all' {
        # A $null here would flow into [string[]] on the caller side and stamp a null element.
        $stack = Get-PaidSkuStack -Ctx (New-StackCtx -SkuList @()) -Tenant (New-StackTenant -Free @('FLOW_FREE'))
        $null -eq $stack | Should -BeFalse
        @($stack).Count | Should -Be 0
    }

    It 'Returns an empty array for a stack whose every SKU is free' {
        $stack = Get-PaidSkuStack -Ctx (New-StackCtx -SkuList @('FLOW_FREE', 'TEAMS_EXPLORATORY')) `
                                  -Tenant (New-StackTenant -Free @('FLOW_FREE', 'TEAMS_EXPLORATORY'))
        $null -eq $stack | Should -BeFalse
        @($stack).Count | Should -Be 0
    }

    It 'A 1-element result stays an array (the leading-comma contract) so -contains works' {
        # PR #165: piping this helper nests the leading-comma array and -contains silently
        # fails. ASSIGN, then use the variable -- which is what every stamp site does.
        $stack = Get-PaidSkuStack -Ctx (New-StackCtx -SkuList @('SPE_E3', 'FLOW_FREE')) `
                                  -Tenant (New-StackTenant -Free @('FLOW_FREE'))
        $stack -is [array] | Should -BeTrue
        $stack.Count | Should -Be 1
        $stack -contains 'SPE_E3' | Should -BeTrue
    }

    It 'An UNPRICED SKU is PAID: it is absent from FreeSkuSet and stays in the stack' {
        # SkuInventory.psm1:135-138 and Helpers.psm1 both build FreeSkuSet from pricing rows
        # reading EXACTLY 0.00 -- so no pricing row means no FreeSkuSet membership, which is
        # the repo's settled reading (PR #207). Grounded on the REAL catalogue rather than a
        # fixture: Teams_Premium_for_Faculty is a live deliberately-unpriced SKU (the departmental
        # spelling this test used was priced on 2026-10-11).
        $real = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue
        $real.MonthlyPrices.ContainsKey('Teams_Premium_for_Faculty') | Should -BeFalse -Because 'non-vacuity: the fixture SKU must really have no price row'
        $real.FreeSkuSet.Contains('Teams_Premium_for_Faculty') | Should -BeFalse -Because 'non-vacuity: the fixture SKU must really be unpriced-not-free'
        $stack = Get-PaidSkuStack -Ctx (New-StackCtx -SkuList @('SPE_E3', 'Teams_Premium_for_Faculty')) `
                                  -Tenant @{ SkuData = $real }
        $stack | Should -Be @('SPE_E3', 'Teams_Premium_for_Faculty')
    }

    It 'Fails OPEN to the whole SkuList when the tenant carries no SkuData' {
        # A claim that names one SKU too many can only make a downstream consumer defer; a
        # claim that names one too few lets a second card re-book the same licence.
        $stack = Get-PaidSkuStack -Ctx (New-StackCtx -SkuList @('SPE_E3', 'FLOW_FREE')) -Tenant @{}
        $stack | Should -Be @('SPE_E3', 'FLOW_FREE')
    }

    It 'Fails OPEN to the whole SkuList when SkuData carries no FreeSkuSet' {
        $stack = Get-PaidSkuStack -Ctx (New-StackCtx -SkuList @('SPE_E3', 'FLOW_FREE')) -Tenant @{ SkuData = @{} }
        $stack | Should -Be @('SPE_E3', 'FLOW_FREE')
    }

    It 'Does not throw on a null Ctx, a null Tenant, or a PSCustomObject tenant' {
        # It runs inside a scenario Evaluate block and ScenarioEngine SWALLOWS exceptions:
        # a throw here would delete the user's whole assessment, not merely the stamp.
        { Get-PaidSkuStack -Ctx $null -Tenant (New-StackTenant -Free @()) } | Should -Not -Throw
        # ASSIGN, then count. @(direct call) reports 1 here and that is the leading-comma
        # contract working as designed, not a defect: the comma keeps the empty array from
        # unwrapping to nothing, so the call emits exactly one object -- the empty array.
        # Get-PriorClaimedSkus's own tests count the same way for the same reason.
        $nullCtxStack = Get-PaidSkuStack -Ctx $null -Tenant (New-StackTenant -Free @())
        @($nullCtxStack).Count | Should -Be 0
        { Get-PaidSkuStack -Ctx (New-StackCtx -SkuList @('SPE_E3')) -Tenant $null } | Should -Not -Throw
        (Get-PaidSkuStack -Ctx (New-StackCtx -SkuList @('SPE_E3')) -Tenant $null) | Should -Be @('SPE_E3')
        $objTenant = [PSCustomObject]@{ SkuData = [PSCustomObject]@{ FreeSkuSet = 'nonsense' } }
        { Get-PaidSkuStack -Ctx (New-StackCtx -SkuList @('SPE_E3')) -Tenant $objTenant } | Should -Not -Throw
        (Get-PaidSkuStack -Ctx (New-StackCtx -SkuList @('SPE_E3')) -Tenant $objTenant) | Should -Be @('SPE_E3')
    }

    It 'Skips blank SkuList entries rather than stamping an empty string' {
        $stack = Get-PaidSkuStack -Ctx (New-StackCtx -SkuList @('SPE_E3', '', '   ', $null)) `
                                  -Tenant (New-StackTenant -Free @())
        $stack | Should -Be @('SPE_E3')
    }

    It 'The stamp expression the scenarios use survives a cast, empty stack included' {
        # Every stamp site writes exactly [string[]](Get-PaidSkuStack -Ctx .. -Tenant ..).
        # Without the leading-comma return the empty case would emit nothing, the
        # parenthesised call would be $null, and the cast would stamp $null rather than an
        # empty array. Pin the shape that actually ships, not just the helper in isolation.
        $mixed = [string[]](Get-PaidSkuStack -Ctx (New-StackCtx -SkuList @('SPE_E3', 'FLOW_FREE', 'VISIOCLIENT')) `
                                             -Tenant (New-StackTenant -Free @('FLOW_FREE')))
        $mixed -is [string[]] | Should -BeTrue
        $mixed | Should -Be @('SPE_E3', 'VISIOCLIENT')
        $one = [string[]](Get-PaidSkuStack -Ctx (New-StackCtx -SkuList @('SPE_E3', 'FLOW_FREE')) `
                                           -Tenant (New-StackTenant -Free @('FLOW_FREE')))
        $one -is [string[]] | Should -BeTrue
        $one.Count | Should -Be 1
        $none = [string[]](Get-PaidSkuStack -Ctx (New-StackCtx -SkuList @('FLOW_FREE')) `
                                            -Tenant (New-StackTenant -Free @('FLOW_FREE')))
        $null -eq $none | Should -BeFalse -Because 'an empty stack must stamp an empty array, never $null'
        $none.Count | Should -Be 0
    }

    It 'Matches FreeSkuSet case-insensitively (the set is built OrdinalIgnoreCase)' {
        $stack = Get-PaidSkuStack -Ctx (New-StackCtx -SkuList @('SPE_E3', 'flow_free')) `
                                  -Tenant (New-StackTenant -Free @('FLOW_FREE'))
        $stack | Should -Be @('SPE_E3')
    }

    It 'An unpriced TRIAL is DROPPED from the paid stack (owner ruling 2026-10-09): by part number and by the words of its product name' {
        # "In LOA reporting and partner incentive claims, an unpriced trial must be counted as $0 /
        # free, and it cannot be used to justify paid license claims." The claim and the stamp read
        # the same predicate as 010's card, 125's free path and the summary. This INVERTS round 1's
        # pin, which kept the trial in the claim so 125's mailbox census would see it.
        $real = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue
        foreach ($s in @('TEAMS_COMMERCIAL_TRIAL', 'MS_TEAMS_IW')) {
            $real.FriendlyNames.ContainsKey($s) | Should -BeTrue -Because "non-vacuity: $s must be a named part number"
            $real.MonthlyPrices.ContainsKey($s) | Should -BeFalse -Because "non-vacuity: $s must have no price row"
            Test-SkuRecognisedFree -Sku $s -SkuData $real | Should -BeTrue -Because "non-vacuity: the predicate frees $s"
        }
        'MS_TEAMS_IW' | Should -Not -Match '(?i)_TRIAL|vTRIAL|_VIRAL$|_FREE$' -Because 'non-vacuity: only the product name ("Microsoft Teams Trial") frees MS_TEAMS_IW'
        $stack = Get-PaidSkuStack -Ctx (New-StackCtx -SkuList @('SPE_E3', 'TEAMS_COMMERCIAL_TRIAL', 'MS_TEAMS_IW')) `
                                  -Tenant @{ SkuData = $real }
        $stack | Should -Be @('SPE_E3')
    }

    It 'A PRICED licence is never dropped for a trial-looking name, and the load gate keeps everything when the price list is unread' {
        $priced = @{ SkuData = @{
            FreeSkuSet = (New-StackTenant -Free @('PAID_TRIAL_SKU')).SkuData.FreeSkuSet
            MonthlyPrices = @{ PAID_TRIAL_SKU = [decimal]5.00 }
            FriendlyNames = @{ PAID_TRIAL_SKU = 'Contoso Suite Trial' } } }
        # ASSIGN, then compare: piping the helper's leading-comma array nests it (the PR #165 contract).
        $pricedStack = Get-PaidSkuStack -Ctx (New-StackCtx -SkuList @('PAID_TRIAL_SKU')) -Tenant $priced
        $pricedStack | Should -Be @('PAID_TRIAL_SKU')
        $set = (New-StackTenant -Free @('FLOW_FREE')).SkuData.FreeSkuSet
        $unreadStack = Get-PaidSkuStack -Ctx (New-StackCtx -SkuList @('SPE_E3', 'FLOW_FREE')) -Tenant @{ SkuData = @{ FreeSkuSet = $set } }
        $unreadStack | Should -Be @('SPE_E3', 'FLOW_FREE') -Because 'a free set with no price list reads nothing as free'
    }

    It 'An explicit 0.00 row is dropped from the stack, on the real catalogue' {
        $real = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue
        $real.MonthlyPrices['TEAMS_EXPLORATORY'] | Should -Be 0 -Because 'non-vacuity: TEAMS_EXPLORATORY carries an explicit 0.00 row'
        $real.FreeSkuSet.Contains('TEAMS_EXPLORATORY') | Should -BeTrue
        $stack = Get-PaidSkuStack -Ctx (New-StackCtx -SkuList @('SPE_E3', 'TEAMS_EXPLORATORY')) `
                                  -Tenant @{ SkuData = $real }
        $stack | Should -Be @('SPE_E3')
    }

    It 'A NAMED but unpriced SKU stays in the stack (a name is a label)' {
        $real = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue
        $real.FriendlyNames.ContainsKey('DYN365_BUSCENTRAL_PREMIUM') | Should -BeTrue -Because 'non-vacuity: a named part number'
        $real.MonthlyPrices.ContainsKey('DYN365_BUSCENTRAL_PREMIUM') | Should -BeFalse -Because 'non-vacuity: no price row'
        $stack = Get-PaidSkuStack -Ctx (New-StackCtx -SkuList @('SPE_E3', 'DYN365_BUSCENTRAL_PREMIUM')) `
                                  -Tenant @{ SkuData = $real }
        $stack | Should -Be @('SPE_E3', 'DYN365_BUSCENTRAL_PREMIUM')
    }
}

Describe 'Test-SkuUnderstood -- a name is a label, never knowledge' {
    BeforeAll {
        $script:nuReal = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue
        function script:Assert-NamedOnlySku {
            param($Cat, [string]$Sku)
            $Cat.FriendlyNames.ContainsKey($Sku) | Should -BeTrue -Because "non-vacuity: $Sku must be a NAMED part number"
            $Cat.MonthlyPrices.ContainsKey($Sku) | Should -BeFalse -Because "non-vacuity: $Sku must have no price row"
            $Cat.SuiteIncludes.ContainsKey($Sku) | Should -BeFalse -Because "non-vacuity: $Sku must have no suite row"
            $Cat.PlanCapabilities.ContainsKey($Sku) | Should -BeFalse -Because "non-vacuity: $Sku must have no capability profile"
            $Cat.PlanCapabilityAliases.ContainsKey($Sku) | Should -BeFalse -Because "non-vacuity: $Sku must have no capability alias"
        }
        function script:New-NuCatalogue {
            param([hashtable]$Prices = @{ ANCHOR_PRICED = [decimal]1.00 }, [hashtable]$Suites = @{}, [hashtable]$Profiles = @{}, [hashtable]$Aliases = @{})
            @{ FriendlyNames = @{}; MonthlyPrices = $Prices; SuiteIncludes = $Suites; PlanCapabilities = $Profiles; PlanCapabilityAliases = $Aliases }
        }
    }

    It 'a NAMED part number with no price row, no suite row and no capability profile is NOT understood' {
        foreach ($s in @('DYN365_BUSCENTRAL_PREMIUM', 'Microsoft_365_E3')) {
            Assert-NamedOnlySku -Cat $script:nuReal -Sku $s
            Test-SkuKnown $s | Should -BeTrue -Because 'non-vacuity: the OLD predicate (name OR price) called it known -- that is the defect'
            Test-SkuUnderstood -Sku $s -SkuData $script:nuReal | Should -BeFalse -Because "$s is only a label"
        }
    }

    It 'Test-SkuKnown is left exactly as it was: a name alone still reads known' {
        Test-SkuKnown 'DYN365_BUSCENTRAL_PREMIUM' | Should -BeTrue
        Test-SkuKnown 'ZZ_NOT_IN_THE_CATALOGUE_AT_ALL' | Should -BeFalse
    }

    It 'a price row makes a SKU understood -- an explicit 0.00 row included' {
        # POWER_BI_PRO: priced, and no suite row or profile of its own -- so the price row is the evidence.
        $script:nuReal.MonthlyPrices.ContainsKey('POWER_BI_PRO') | Should -BeTrue
        $script:nuReal.SuiteIncludes.ContainsKey('POWER_BI_PRO') | Should -BeFalse -Because 'non-vacuity: only the price row can make it understood'
        $script:nuReal.PlanCapabilities.ContainsKey('POWER_BI_PRO') | Should -BeFalse
        Test-SkuUnderstood -Sku 'POWER_BI_PRO' -SkuData $script:nuReal | Should -BeTrue
        $script:nuReal.MonthlyPrices['FLOW_FREE'] | Should -Be 0 -Because 'non-vacuity: FLOW_FREE carries an explicit 0.00 row'
        Test-SkuUnderstood -Sku 'FLOW_FREE' -SkuData $script:nuReal | Should -BeTrue
    }

    It 'a suite row alone makes a SKU understood' {
        $cat = New-NuCatalogue -Suites @{ SYN_SUITE_ONLY = @('EXCHANGESTANDARD') }
        $cat.MonthlyPrices.ContainsKey('SYN_SUITE_ONLY') | Should -BeFalse
        Test-SkuUnderstood -Sku 'SYN_SUITE_ONLY' -SkuData $cat | Should -BeTrue
        Test-SkuUnderstood -Sku 'SYN_NO_ROW' -SkuData $cat | Should -BeFalse
    }

    It 'a capability profile makes a SKU understood -- of its own and through an alias -- but an alias to nothing does not' {
        $cat = New-NuCatalogue -Profiles @{ SYN_PROFILE = @{ ExchangeTier = 'None' } } `
                               -Aliases @{ SYN_ALIAS = 'SYN_PROFILE'; SYN_DANGLING = 'SYN_NO_SUCH_PROFILE' }
        Test-SkuUnderstood -Sku 'SYN_PROFILE' -SkuData $cat | Should -BeTrue
        Test-SkuUnderstood -Sku 'SYN_ALIAS' -SkuData $cat | Should -BeTrue
        Test-SkuUnderstood -Sku 'SYN_DANGLING' -SkuData $cat | Should -BeFalse -Because 'an alias whose target has no profile is no capability data'
        # The real catalogue: MICROSOFT365_E3 is understood through its alias to SPE_E3's profile.
        $script:nuReal.PlanCapabilityAliases.ContainsKey('MICROSOFT365_E3') | Should -BeTrue
        Test-SkuUnderstood -Sku 'MICROSOFT365_E3' -SkuData $script:nuReal | Should -BeTrue
    }

    It 'blank, null and an unknown spelling are not understood; zero-width characters are stripped before the lookup' {
        $zw = [string][char]0x200B
        Test-SkuUnderstood -Sku '' -SkuData $script:nuReal | Should -BeFalse
        Test-SkuUnderstood -Sku $null -SkuData $script:nuReal | Should -BeFalse
        Test-SkuUnderstood -Sku '   ' -SkuData $script:nuReal | Should -BeFalse
        Test-SkuUnderstood -Sku $zw -SkuData $script:nuReal | Should -BeFalse
        Test-SkuUnderstood -Sku 'ZZ_NOT_IN_THE_CATALOGUE_AT_ALL' -SkuData $script:nuReal | Should -BeFalse
        Test-SkuUnderstood -Sku ('POWER_BI_PRO' + $zw) -SkuData $script:nuReal | Should -BeTrue
        Test-SkuUnderstood -Sku ($zw + 'POWER_BI_PRO ') -SkuData $script:nuReal | Should -BeTrue
        Test-SkuUnderstood -Sku ('DYN365_BUSCENTRAL_PREMIUM' + $zw) -SkuData $script:nuReal | Should -BeFalse
    }

    It 'reads only the catalogue it was GIVEN, never a mix with the module-scope one' {
        # The module catalogue understands POWER_BI_PRO; the passed one does not -> false.
        Test-SkuUnderstood -Sku 'POWER_BI_PRO' | Should -BeTrue -Because 'non-vacuity: with no catalogue passed the module-scope one is read'
        Test-SkuUnderstood -Sku 'POWER_BI_PRO' -SkuData (New-NuCatalogue) | Should -BeFalse
        # And the reverse: a row only the passed catalogue holds.
        Test-SkuUnderstood -Sku 'SYN_ONLY_HERE' | Should -BeFalse
        Test-SkuUnderstood -Sku 'SYN_ONLY_HERE' -SkuData (New-NuCatalogue -Prices @{ SYN_ONLY_HERE = [decimal]2.00 }) | Should -BeTrue
    }

    It 'fails closed on a catalogue that is not a dictionary, and tolerates a catalogue missing sections' {
        Test-SkuUnderstood -Sku 'POWER_BI_PRO' -SkuData 'nonsense' | Should -BeFalse
        Test-SkuUnderstood -Sku 'POWER_BI_PRO' -SkuData @{} | Should -BeFalse
        Test-SkuUnderstood -Sku 'POWER_BI_PRO' -SkuData @{ MonthlyPrices = @{ POWER_BI_PRO = [decimal]12.10 } } | Should -BeTrue
    }
}

Describe 'Test-SkuRecognisedFree -- free is a finding, not the absence of a price' {
    BeforeAll {
        $script:nfReal = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue
        function script:New-NfCatalogue {
            param([hashtable]$Prices = @{ ANCHOR_PRICED = [decimal]1.00 }, [string[]]$Free = @(), [hashtable]$Names = @{})
            $set = New-Object -TypeName 'System.Collections.Generic.HashSet[string]' -ArgumentList ([StringComparer]::OrdinalIgnoreCase)
            foreach ($s in $Free) { [void]$set.Add($s) }
            @{ MonthlyPrices = $Prices; FreeSkuSet = $set; FriendlyNames = $Names }
        }
    }

    It 'LOAD GATE: with an empty or missing price list nothing is free -- a trial name and a free-set member alike' {
        $set = (New-NfCatalogue -Free @('FLOW_FREE', 'SYN_ZERO_ROW')).FreeSkuSet
        $empty = @{ MonthlyPrices = @{}; FreeSkuSet = $set }
        $absent = @{ FreeSkuSet = $set }
        foreach ($cat in @($empty, $absent)) {
            Test-SkuRecognisedFree -Sku 'TEAMS_COMMERCIAL_TRIAL' -SkuData $cat | Should -BeFalse
            Test-SkuRecognisedFree -Sku 'FLOW_FREE' -SkuData $cat | Should -BeFalse
            Test-SkuRecognisedFree -Sku 'SYN_ZERO_ROW' -SkuData $cat | Should -BeFalse
        }
        # non-vacuity: the same two SKUs ARE free once the price list is read.
        $read = New-NfCatalogue -Prices @{ SYN_ZERO_ROW = [decimal]0; ANCHOR_PRICED = [decimal]1.00 } -Free @('SYN_ZERO_ROW')
        Test-SkuRecognisedFree -Sku 'TEAMS_COMMERCIAL_TRIAL' -SkuData $read | Should -BeTrue
        Test-SkuRecognisedFree -Sku 'SYN_ZERO_ROW' -SkuData $read | Should -BeTrue
    }

    It 'every explicit 0.00 row of the real catalogue is free (raw and zero-width spellings)' {
        $script:nfReal.FreeSkuSet.Count | Should -BeGreaterThan 0 -Because 'non-vacuity: the catalogue carries 0.00 rows'
        foreach ($s in @($script:nfReal.FreeSkuSet)) {
            $script:nfReal.MonthlyPrices[$s] | Should -Be 0
            Test-SkuRecognisedFree -Sku $s -SkuData $script:nfReal | Should -BeTrue -Because "$s has an explicit 0.00 row"
        }
        Test-SkuRecognisedFree -Sku ('TEAMS_EXPLORATORY' + [char]0x200B) -SkuData $script:nfReal | Should -BeTrue
        Test-SkuRecognisedFree -Sku 'teams_exploratory' -SkuData $script:nfReal | Should -BeTrue
    }

    It 'a trial or free sign-up part number with no price row is free, in each form' {
        $cat = New-NfCatalogue
        foreach ($s in @('SYN_PRODUCT_TRIAL', 'Syn_Product_vTrial', 'Syn_Product_viral_trial', 'SYN_PRODUCT_VIRAL', 'SYN_PRODUCT_FREE', 'syn_product_trial')) {
            $cat.MonthlyPrices.ContainsKey($s) | Should -BeFalse -Because "non-vacuity: $s has no price row"
            Test-SkuRecognisedFree -Sku $s -SkuData $cat | Should -BeTrue -Because "$s is trial / free sign-up named"
        }
        # The real catalogue's own trial-named, unpriced licences.
        foreach ($s in @('TEAMS_COMMERCIAL_TRIAL', 'Dynamics_365_Guides_vTrial', 'Dynamics_365_Sales_Premium_Viral_Trial')) {
            $script:nfReal.FriendlyNames.ContainsKey($s) | Should -BeTrue -Because "non-vacuity: $s is a named part number"
            $script:nfReal.MonthlyPrices.ContainsKey($s) | Should -BeFalse -Because "non-vacuity: $s has no price row"
            Test-SkuRecognisedFree -Sku $s -SkuData $script:nfReal | Should -BeTrue
        }
    }

    It 'a positive price beats a trial-looking name AND a free-set entry' {
        $cat = New-NfCatalogue -Prices @{ ANCHOR_PRICED = [decimal]1.00; PAID_TRIAL_SKU = [decimal]5.00 } -Free @('PAID_TRIAL_SKU')
        Test-SkuRecognisedFree -Sku 'PAID_TRIAL_SKU' -SkuData $cat | Should -BeFalse
        Test-SkuRecognisedFree -Sku ('PAID_TRIAL_SKU' + [char]0xFEFF) -SkuData $cat | Should -BeFalse
        # a row that does not convert to a decimal is no price: it fails toward not-free
        $bad = New-NfCatalogue -Prices @{ ANCHOR_PRICED = [decimal]1.00; BAD_TRIAL_ROW = 'N/A' }
        Test-SkuRecognisedFree -Sku 'BAD_TRIAL_ROW' -SkuData $bad | Should -BeFalse
    }

    It 'DEVELOPER and FREEFLOW part numbers are not free, nor are the four paid products the pricing-warning pattern would silence' {
        $cat = New-NfCatalogue
        foreach ($s in @('SYN_DEVELOPER_PACK', 'FREEFLOW_SYN', 'DEVELOPERPACK_E5')) {
            Test-SkuRecognisedFree -Sku $s -SkuData $cat | Should -BeFalse -Because "$s must not match the trial pattern"
        }
        foreach ($s in @('MICROSOFT_REMOTE_ASSIST_HOLOLENS', 'Clipchamp_Premium_Add_on', 'Forms_Pro_USL', 'STREAM_STORAGE')) {
            $script:nfReal.FriendlyNames.ContainsKey($s) | Should -BeTrue -Because "non-vacuity: $s is a named part number"
            $script:nfReal.MonthlyPrices.ContainsKey($s) | Should -BeFalse -Because "non-vacuity: $s has no price row"
            Test-SkuRecognisedFree -Sku $s -SkuData $script:nfReal | Should -BeFalse -Because "$s is a paid product at an unknown price"
        }
    }

    It 'a named but unpriced licence, a priced one and a blank are not free' {
        foreach ($s in @('DYN365_BUSCENTRAL_PREMIUM', 'Microsoft_365_E3', 'SPE_E3', 'POWER_BI_PRO', '', '   ')) {
            Test-SkuRecognisedFree -Sku $s -SkuData $script:nfReal | Should -BeFalse -Because "'$s' is not recognised free"
        }
        Test-SkuRecognisedFree -Sku $null -SkuData $script:nfReal | Should -BeFalse
        Test-SkuRecognisedFree -Sku ([string][char]0x200B) -SkuData $script:nfReal | Should -BeFalse
    }

    It 'a licence whose product NAME says Trial or Free is free, though its part number says neither (the eight real ones)' {
        # Nine until 2026-10-11: SMB_APPS ("Business Apps (free)") got its own explicit 0.00 row that day and is
        # free by that row (rule 3), checked at the foot of this It. The name rule keeps the other eight.
        $nine = @('D365_SALES_PRO_IW', 'DYN365_AI_SERVICE_INSIGHTS', 'DYN365_ENTERPRISE_P1_IW', 'DYN365_REGULATORY_SERVICE',
                  'FORMS_PRO', 'MS_TEAMS_IW', 'POWER_BI_STANDARD_FACULTY', 'POWER_BI_STANDARD_STUDENT')
        foreach ($s in $nine) {
            $script:nfReal.FriendlyNames.ContainsKey($s) | Should -BeTrue -Because "non-vacuity: $s is a named part number"
            $script:nfReal.MonthlyPrices.ContainsKey($s) | Should -BeFalse -Because "non-vacuity: $s has no price row"
            $s | Should -Not -Match '(?i)_TRIAL|vTRIAL|_VIRAL$|_FREE$' -Because "non-vacuity: the part number of $s says nothing"
            "$($script:nfReal.FriendlyNames[$s])" | Should -Match '(?i)\btrial\b|\bfree\b|\bviral\b' -Because "non-vacuity: the name of $s says Trial or Free"
            Test-SkuRecognisedFree -Sku $s -SkuData $script:nfReal | Should -BeTrue -Because "$s is named '$($script:nfReal.FriendlyNames[$s])'"
        }
        Test-SkuRecognisedFree -Sku ('MS_TEAMS_IW' + [char]0x200B) -SkuData $script:nfReal | Should -BeTrue
        Test-SkuRecognisedFree -Sku 'ms_teams_iw' -SkuData $script:nfReal | Should -BeTrue
        # The ninth, since 2026-10-11: free by its explicit 0.00 row, not by its name.
        $script:nfReal.MonthlyPrices.ContainsKey('SMB_APPS') | Should -BeTrue -Because 'Business Apps (free) has its own 0.00 row'
        $script:nfReal.FreeSkuSet.Contains('SMB_APPS') | Should -BeTrue
        Test-SkuRecognisedFree -Sku 'SMB_APPS' -SkuData $script:nfReal | Should -BeTrue
    }

    It 'no PRICED licence in the real catalogue is freed by its name, and the former gap is closed by its 0.00 row' {
        $named = @($script:nfReal.FriendlyNames.Keys | Where-Object { "$($script:nfReal.FriendlyNames[$_])" -match '(?i)\btrial\b|\bfree\b|\bviral\b' })
        $named.Count | Should -BeGreaterThan 0 -Because 'non-vacuity: the catalogue has names with those words'
        foreach ($s in @($named | Where-Object { $script:nfReal.MonthlyPrices.ContainsKey($_) })) {
            [decimal]$script:nfReal.MonthlyPrices[$s] | Should -Be 0 -Because "$s is priced, so its name may only agree with a 0.00 row"
        }
        # MICROSOFT_BUSINESS_CENTER is free but its name says neither word: it read as paid until the
        # price list gave it a 0.00 row (the documented gap), which it did on 2026-10-11 along with
        # RMSBASIC and the without-Audio-Conferencing Basic Teams Rooms spelling.
        $script:nfReal.FriendlyNames.ContainsKey('MICROSOFT_BUSINESS_CENTER') | Should -BeTrue
        $script:nfReal.MonthlyPrices.ContainsKey('MICROSOFT_BUSINESS_CENTER') | Should -BeTrue
        [decimal]$script:nfReal.MonthlyPrices['MICROSOFT_BUSINESS_CENTER'] | Should -Be 0
        Test-SkuRecognisedFree -Sku 'MICROSOFT_BUSINESS_CENTER' -SkuData $script:nfReal | Should -BeTrue
        # CONTROL: the gap is a property of a missing row, not of the name. A licence like it with no row still reads as paid.
        $script:nfReal.MonthlyPrices.ContainsKey('DYN365_BUSCENTRAL_PREMIUM') | Should -BeFalse -Because 'non-vacuity: the control has no row'
        Test-SkuRecognisedFree -Sku 'DYN365_BUSCENTRAL_PREMIUM' -SkuData $script:nfReal | Should -BeFalse
    }

    It 'a PRICED licence named "... Trial" stays not free: the positive price rule comes first' {
        $cat = New-NfCatalogue -Prices @{ ANCHOR_PRICED = [decimal]1.00; SYN_PAID_X = [decimal]5.00 } -Names @{ SYN_PAID_X = 'Contoso Suite Trial' }
        Test-SkuRecognisedFree -Sku 'SYN_PAID_X' -SkuData $cat | Should -BeFalse
        # and the same name on an UNPRICED licence is free -- the contrast that makes the pin bite
        $unpriced = New-NfCatalogue -Names @{ SYN_UNPRICED_X = 'Contoso Suite Trial' }
        Test-SkuRecognisedFree -Sku 'SYN_UNPRICED_X' -SkuData $unpriced | Should -BeTrue
    }

    It 'the name leg reads whole words only: "Freedom Suite", "Trials Manager" and "Freeform" are not free' {
        $names = @{ SYN_A = 'Freedom Suite'; SYN_B = 'Trials Manager'; SYN_C = 'Contoso Freeform'; SYN_D = 'Virality Pack'; SYN_E = 'Contoso Plan' }
        $cat = New-NfCatalogue -Names $names
        foreach ($k in $names.Keys) { Test-SkuRecognisedFree -Sku $k -SkuData $cat | Should -BeFalse -Because "'$($names[$k])' holds no whole word Trial, Free or Viral" }
        $words = @{ SYN_F = 'Contoso (free)'; SYN_G = 'Contoso TRIAL'; SYN_H = 'Contoso Viral Offer'; SYN_I = 'Contoso Fabric (Free) for faculty' }
        $cat2 = New-NfCatalogue -Names $words
        foreach ($k in $words.Keys) { Test-SkuRecognisedFree -Sku $k -SkuData $cat2 | Should -BeTrue -Because "'$($words[$k])' holds a whole word" }
    }

    It 'the name leg sits behind the load gate and reads the names of the catalogue GIVEN' {
        # an empty price list: a "Trial" name is not free
        $empty = @{ MonthlyPrices = @{}; FreeSkuSet = (New-NfCatalogue).FreeSkuSet; FriendlyNames = $script:nfReal.FriendlyNames }
        Test-SkuRecognisedFree -Sku 'MS_TEAMS_IW' -SkuData $empty | Should -BeFalse
        # a catalogue without the name: not free, though the module-scope catalogue names it
        Test-SkuRecognisedFree -Sku 'MS_TEAMS_IW' | Should -BeTrue -Because 'non-vacuity: the module-scope catalogue frees it by name'
        Test-SkuRecognisedFree -Sku 'MS_TEAMS_IW' -SkuData (New-NfCatalogue) | Should -BeFalse
        Test-SkuRecognisedFree -Sku 'MS_TEAMS_IW' -SkuData @{ MonthlyPrices = @{ ANCHOR_PRICED = [decimal]1.00 }; FriendlyNames = 'nonsense' } | Should -BeFalse
    }

    It 'reads only the catalogue it was GIVEN (the module-scope free set is not mixed in)' {
        Test-SkuRecognisedFree -Sku 'TEAMS_EXPLORATORY' | Should -BeTrue -Because 'non-vacuity: with no catalogue passed the module-scope one is read'
        Test-SkuRecognisedFree -Sku 'TEAMS_EXPLORATORY' -SkuData (New-NfCatalogue) | Should -BeFalse
        Test-SkuRecognisedFree -Sku 'TEAMS_EXPLORATORY' -SkuData 'nonsense' | Should -BeFalse
    }

    It '-FreeSkuSet replaces the catalogue free set, and a null one falls back to it' {
        $cat = New-NfCatalogue -Prices @{ ANCHOR_PRICED = [decimal]1.00; SYN_ZERO_ROW = [decimal]0 } -Free @('SYN_ZERO_ROW')
        $own = (New-NfCatalogue -Free @('SYN_OTHER_ZERO')).FreeSkuSet
        Test-SkuRecognisedFree -Sku 'SYN_OTHER_ZERO' -SkuData $cat -FreeSkuSet $own | Should -BeTrue
        Test-SkuRecognisedFree -Sku 'SYN_ZERO_ROW' -SkuData $cat -FreeSkuSet $own | Should -BeFalse -Because 'the override REPLACES the catalogue free set'
        Test-SkuRecognisedFree -Sku 'SYN_ZERO_ROW' -SkuData $cat -FreeSkuSet $null | Should -BeTrue
        # the load gate and the positive-price test still read the catalogue
        Test-SkuRecognisedFree -Sku 'SYN_OTHER_ZERO' -SkuData @{ MonthlyPrices = @{} } -FreeSkuSet $own | Should -BeFalse
        Test-SkuRecognisedFree -Sku 'ANCHOR_PRICED' -SkuData $cat -FreeSkuSet (New-NfCatalogue -Free @('ANCHOR_PRICED')).FreeSkuSet | Should -BeFalse
    }
}

Describe 'Get-UnpricedLicenseClause -- the sentence naming licences with no list price' {
    BeforeAll {
        $script:ucReal = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue
        # Four real named, unpriced spellings; the names below come from the catalogue itself.
        $script:ucSkus = @('DYN365_BUSCENTRAL_PREMIUM', 'Microsoft_365_E3', 'Forms_Pro_USL', 'STREAM_STORAGE', 'Clipchamp_Premium_Add_on')
        $script:ucNames = @($script:ucSkus | ForEach-Object { $script:ucReal.FriendlyNames[$_] })
    }

    It 'the fixtures are real named part numbers with no price row' {
        foreach ($s in $script:ucSkus) {
            $script:ucReal.FriendlyNames.ContainsKey($s) | Should -BeTrue
            $script:ucReal.MonthlyPrices.ContainsKey($s) | Should -BeFalse
        }
    }

    It 'nothing priced, one licence: singular, "no saving is counted for it"' {
        Get-UnpricedLicenseClause -Skus @($script:ucSkus[0]) -NothingPriced $true |
            Should -BeExactly " No list price is on file for $($script:ucNames[0]), so no saving is counted for it."
    }

    It 'nothing priced, two licences: "A and B", plural "for them"' {
        Get-UnpricedLicenseClause -Skus @($script:ucSkus[0], $script:ucSkus[1]) -NothingPriced $true |
            Should -BeExactly " No list price is on file for $($script:ucNames[0]) and $($script:ucNames[1]), so no saving is counted for them."
    }

    It 'something else priced, one licence: "so it is not counted in this figure"' {
        Get-UnpricedLicenseClause -Skus @($script:ucSkus[0]) -NothingPriced $false |
            Should -BeExactly " No list price is on file for $($script:ucNames[0]), so it is not counted in this figure."
    }

    It 'something else priced, three licences: "A, B and C", plural "they are not counted in this figure"' {
        Get-UnpricedLicenseClause -Skus $script:ucSkus[0..2] -NothingPriced $false |
            Should -BeExactly " No list price is on file for $($script:ucNames[0]), $($script:ucNames[1]) and $($script:ucNames[2]), so they are not counted in this figure."
    }

    It 'four or more licences list three names, then "and N more"' {
        Get-UnpricedLicenseClause -Skus $script:ucSkus[0..3] -NothingPriced $true |
            Should -BeExactly " No list price is on file for $($script:ucNames[0]), $($script:ucNames[1]), $($script:ucNames[2]) and 1 more, so no saving is counted for them."
        Get-UnpricedLicenseClause -Skus $script:ucSkus -NothingPriced $false |
            Should -BeExactly " No list price is on file for $($script:ucNames[0]), $($script:ucNames[1]), $($script:ucNames[2]) and 2 more, so they are not counted in this figure."
    }

    It 'a part number the catalogue does not name is shown as the part number itself' {
        Get-UnpricedLicenseClause -Skus @('ZZ_NOT_IN_THE_CATALOGUE_AT_ALL') -NothingPriced $true |
            Should -BeExactly ' No list price is on file for ZZ_NOT_IN_THE_CATALOGUE_AT_ALL, so no saving is counted for it.'
    }

    It 'an empty list, a null list and blank entries give an empty string; blank entries do not count toward the plural' {
        Get-UnpricedLicenseClause -Skus @() -NothingPriced $true | Should -BeExactly ''
        Get-UnpricedLicenseClause -Skus $null -NothingPriced $false | Should -BeExactly ''
        Get-UnpricedLicenseClause -Skus @('', '  ') -NothingPriced $true | Should -BeExactly ''
        Get-UnpricedLicenseClause -Skus @('', $script:ucSkus[0]) -NothingPriced $true |
            Should -BeExactly " No list price is on file for $($script:ucNames[0]), so no saving is counted for it."
    }

    # -Inline: the same words as a parenthetical, spliced after the figure it qualifies and ahead of
    # that sentence's own full stop (010's hold card, whose money sentence has no sentence to spare).
    It '-Inline, nothing priced: one licence and two licences' {
        Get-UnpricedLicenseClause -Skus @($script:ucSkus[0]) -NothingPriced $true -Inline |
            Should -BeExactly " (no list price is on file for $($script:ucNames[0]), so no saving is counted for it)"
        Get-UnpricedLicenseClause -Skus @($script:ucSkus[0], $script:ucSkus[1]) -NothingPriced $true -Inline |
            Should -BeExactly " (no list price is on file for $($script:ucNames[0]) and $($script:ucNames[1]), so no saving is counted for them)"
    }

    It '-Inline, something else priced: one licence, three licences and "and N more"' {
        Get-UnpricedLicenseClause -Skus @($script:ucSkus[0]) -NothingPriced $false -Inline |
            Should -BeExactly " (no list price is on file for $($script:ucNames[0]), so it is not counted in this figure)"
        Get-UnpricedLicenseClause -Skus $script:ucSkus[0..2] -NothingPriced $false -Inline |
            Should -BeExactly " (no list price is on file for $($script:ucNames[0]), $($script:ucNames[1]) and $($script:ucNames[2]), so they are not counted in this figure)"
        Get-UnpricedLicenseClause -Skus $script:ucSkus -NothingPriced $true -Inline |
            Should -BeExactly " (no list price is on file for $($script:ucNames[0]), $($script:ucNames[1]), $($script:ucNames[2]) and 2 more, so no saving is counted for them)"
    }

    It '-Inline of nothing is an empty string, not an empty pair of brackets' {
        Get-UnpricedLicenseClause -Skus @() -NothingPriced $true -Inline | Should -BeExactly ''
        Get-UnpricedLicenseClause -Skus $null -NothingPriced $false -Inline | Should -BeExactly ''
        Get-UnpricedLicenseClause -Skus @('', '  ') -NothingPriced $true -Inline | Should -BeExactly ''
    }

    It '-Inline is the sentence form''s own words: the same text with a lower-case lead, brackets, and the full stop left to the caller' {
        foreach ($count in 1..5) {
            $skus = $script:ucSkus[0..($count - 1)]
            foreach ($nothingPriced in @($true, $false)) {
                $sentence = Get-UnpricedLicenseClause -Skus $skus -NothingPriced $nothingPriced
                $inline = Get-UnpricedLicenseClause -Skus $skus -NothingPriced $nothingPriced -Inline
                $core = $sentence.Trim()
                $core | Should -BeLike 'No list price is on file for *.' -Because 'non-vacuity: the sentence form is the one under comparison'
                $inline | Should -BeExactly (' (' + 'n' + $core.Substring(1, $core.Length - 2) + ')') -Because "$count licence(s), nothing priced = $nothingPriced"
                $inline | Should -Not -Match '\.\)?$' -Because 'the caller closes the sentence'
                $inline | Should -Match '^ \(' -Because 'a leading space, so it splices straight after a figure'
            }
        }
    }

    It '-Inline carries no amount, so the dashboards'' euro badge extractor has nothing to lift' {
        $inline = Get-UnpricedLicenseClause -Skus $script:ucSkus[0..2] -NothingPriced $false -Inline
        $inline | Should -Not -Match ([regex]::Escape([string][char]0x20AC))
        $inline | Should -Not -Match '/(mo|yr)'
    }
}

Describe 'Format-LicenseNameList -- the one list join behind the unpriced-licence clause and 010''s unknown-licence sentence' {
    BeforeAll {
        $script:flReal = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue
        $script:flSkus = @('DYN365_BUSCENTRAL_PREMIUM', 'Microsoft_365_E3', 'Forms_Pro_USL', 'STREAM_STORAGE', 'Clipchamp_Premium_Add_on')
        $script:flNames = @($script:flSkus | ForEach-Object { $script:flReal.FriendlyNames[$_] })
    }

    It 'lists one, two and three names as "A", "A and B" and "A, B and C"' {
        Format-LicenseNameList -Skus @($script:flSkus[0]) | Should -BeExactly $script:flNames[0]
        Format-LicenseNameList -Skus $script:flSkus[0..1] | Should -BeExactly "$($script:flNames[0]) and $($script:flNames[1])"
        Format-LicenseNameList -Skus $script:flSkus[0..2] | Should -BeExactly "$($script:flNames[0]), $($script:flNames[1]) and $($script:flNames[2])"
    }

    It 'from four on lists three names and counts the rest' {
        Format-LicenseNameList -Skus $script:flSkus[0..3] | Should -BeExactly "$($script:flNames[0]), $($script:flNames[1]), $($script:flNames[2]) and 1 more"
        Format-LicenseNameList -Skus $script:flSkus | Should -BeExactly "$($script:flNames[0]), $($script:flNames[1]), $($script:flNames[2]) and 2 more"
    }

    It 'shows a part number the catalogue does not name as the part number, and gives an empty string for nothing' {
        Format-LicenseNameList -Skus @('ZZ_NOT_IN_THE_CATALOGUE_AT_ALL') | Should -BeExactly 'ZZ_NOT_IN_THE_CATALOGUE_AT_ALL'
        Format-LicenseNameList -Skus @() | Should -BeExactly ''
        Format-LicenseNameList -Skus $null | Should -BeExactly ''
        Format-LicenseNameList -Skus @('', '  ', $script:flSkus[0]) | Should -BeExactly $script:flNames[0]
    }

    It 'is exactly the list the unpriced-licence clause carries (one join, two callers)' {
        foreach ($count in 1..5) {
            $skus = $script:flSkus[0..($count - 1)]
            $clause = Get-UnpricedLicenseClause -Skus $skus -NothingPriced $true
            $clause | Should -BeLike " No list price is on file for $(Format-LicenseNameList -Skus $skus), so no saving is counted for *"
        }
    }
}

Describe 'Get-LoaUnknownSkus -- unknown means no data AND not free (owner ruling 2026-10-09)' {
    BeforeAll {
        $script:luReal = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue
        function script:New-LuCatalogue {
            param([hashtable]$Prices = @{ ANCHOR_PRICED = [decimal]1.00 }, [hashtable]$Names = @{}, [string[]]$Free = @())
            $set = New-Object -TypeName 'System.Collections.Generic.HashSet[string]' -ArgumentList ([StringComparer]::OrdinalIgnoreCase)
            foreach ($s in $Free) { [void]$set.Add($s) }
            @{ FriendlyNames = $Names; MonthlyPrices = $Prices; SuiteIncludes = @{}; PlanCapabilities = @{}; PlanCapabilityAliases = @{}; FreeSkuSet = $set }
        }
    }

    It 'a trial, a licence whose product name says Trial, an explicit 0.00 row and a priced licence are NOT unknown' {
        foreach ($s in @('TEAMS_COMMERCIAL_TRIAL', 'MS_TEAMS_IW', 'TEAMS_EXPLORATORY', 'POWER_BI_PRO', 'SPE_E3')) {
            $script:luReal.FriendlyNames.ContainsKey($s) | Should -BeTrue -Because "non-vacuity: $s is named"
        }
        # non-vacuity: the trial and the name-word licence ARE not understood -- only the free leg saves them
        Test-SkuUnderstood -Sku 'TEAMS_COMMERCIAL_TRIAL' -SkuData $script:luReal | Should -BeFalse
        Test-SkuUnderstood -Sku 'MS_TEAMS_IW' -SkuData $script:luReal | Should -BeFalse
        $unknown = @(Get-LoaUnknownSkus -SkuList @('TEAMS_COMMERCIAL_TRIAL', 'MS_TEAMS_IW', 'TEAMS_EXPLORATORY', 'POWER_BI_PRO', 'SPE_E3') -SkuData $script:luReal)
        $unknown.Count | Should -Be 0
    }

    It 'a named-but-unpriced PAID licence and an unnamed one ARE unknown, in held order' {
        foreach ($s in @('DYN365_BUSCENTRAL_PREMIUM', 'Microsoft_365_E3')) {
            $script:luReal.FriendlyNames.ContainsKey($s) | Should -BeTrue -Because "non-vacuity: $s is named"
            $script:luReal.MonthlyPrices.ContainsKey($s) | Should -BeFalse
        }
        $unknown = @(Get-LoaUnknownSkus -SkuList @('SPE_E3', 'DYN365_BUSCENTRAL_PREMIUM', 'TEAMS_COMMERCIAL_TRIAL', 'ZZ_NOT_IN_THE_CATALOGUE_AT_ALL', 'Microsoft_365_E3') -SkuData $script:luReal)
        $unknown | Should -Be @('DYN365_BUSCENTRAL_PREMIUM', 'ZZ_NOT_IN_THE_CATALOGUE_AT_ALL', 'Microsoft_365_E3')
    }

    It 'skips blank and null entries, and gives nothing for an empty or null list' {
        @(Get-LoaUnknownSkus -SkuList @('', '   ', $null, 'DYN365_BUSCENTRAL_PREMIUM') -SkuData $script:luReal) | Should -Be @('DYN365_BUSCENTRAL_PREMIUM')
        @(Get-LoaUnknownSkus -SkuList @() -SkuData $script:luReal).Count | Should -Be 0
        @(Get-LoaUnknownSkus -SkuList $null -SkuData $script:luReal).Count | Should -Be 0
    }

    It 'reads one catalogue for both tests: the passed catalogue is not mixed with the module-scope one' {
        # In the module catalogue the trial is free and POWER_BI_PRO is understood; in this thin one
        # neither is, and a synthetic trial-named licence is free only by the thin catalogue's own name.
        $thin = New-LuCatalogue -Names @{ SYN_TRIAL_BY_NAME = 'Contoso Trial Offer' }
        Get-LoaUnknownSkus -SkuList @('POWER_BI_PRO', 'TEAMS_COMMERCIAL_TRIAL') | Should -BeNullOrEmpty -Because 'non-vacuity: the module-scope catalogue knows both'
        @(Get-LoaUnknownSkus -SkuList @('POWER_BI_PRO', 'SYN_TRIAL_BY_NAME') -SkuData $thin) | Should -Be @('POWER_BI_PRO')
        # a thin catalogue with no price list recognises nothing as free (the load gate), so the trial is unknown there
        @(Get-LoaUnknownSkus -SkuList @('TEAMS_COMMERCIAL_TRIAL') -SkuData @{ MonthlyPrices = @{}; FriendlyNames = @{} }) | Should -Be @('TEAMS_COMMERCIAL_TRIAL')
    }
}

Describe 'Get-LoaUnpricedPaidSkus -- the held licences that are paid at an unknown price (010, 030 and 125 read it)' {
    BeforeAll {
        $script:upReal = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue
        $script:upThin = @{ MonthlyPrices = @{}; FriendlyNames = @{}; FreeSkuSet = $script:upReal.FreeSkuSet }
    }

    It 'a named-but-unpriced licence and an unnamed one are returned in held order; a priced one is not' {
        foreach ($s in @('DYN365_BUSCENTRAL_PREMIUM', 'Microsoft_365_E3')) {
            $script:upReal.FriendlyNames.ContainsKey($s) | Should -BeTrue -Because "non-vacuity: $s is named"
            $script:upReal.MonthlyPrices.ContainsKey($s) | Should -BeFalse -Because "non-vacuity: $s has no price row"
        }
        $script:upReal.MonthlyPrices.ContainsKey('SPE_E3') | Should -BeTrue -Because 'non-vacuity: SPE_E3 is priced'
        @(Get-LoaUnpricedPaidSkus -SkuList @('SPE_E3', 'DYN365_BUSCENTRAL_PREMIUM', 'ZZ_NOT_IN_THE_CATALOGUE_AT_ALL', 'Microsoft_365_E3') -SkuData $script:upReal) |
            Should -Be @('DYN365_BUSCENTRAL_PREMIUM', 'ZZ_NOT_IN_THE_CATALOGUE_AT_ALL', 'Microsoft_365_E3')
    }

    It 'an explicit 0.00 row, a trial-named licence and a licence whose product name says Trial are free, so they are not returned' {
        foreach ($s in @('TEAMS_EXPLORATORY', 'TEAMS_COMMERCIAL_TRIAL', 'MS_TEAMS_IW')) {
            [decimal](Get-SkuMonthlyPrice $s) | Should -Be 0 -Because "non-vacuity: $s adds nothing to AnnualCost"
            Test-SkuRecognisedFree -Sku $s -SkuData $script:upReal | Should -BeTrue -Because "non-vacuity: $s is recognised free"
        }
        @(Get-LoaUnpricedPaidSkus -SkuList @('TEAMS_EXPLORATORY', 'TEAMS_COMMERCIAL_TRIAL', 'MS_TEAMS_IW') -SkuData $script:upReal).Count | Should -Be 0
    }

    It 'a free licence beside an unpriced paid one: only the paid one is returned' {
        @(Get-LoaUnpricedPaidSkus -SkuList @('TEAMS_COMMERCIAL_TRIAL', 'DYN365_BUSCENTRAL_PREMIUM', 'TEAMS_EXPLORATORY') -SkuData $script:upReal) |
            Should -Be @('DYN365_BUSCENTRAL_PREMIUM')
    }

    It 'blank and null entries are skipped; an empty or null list gives nothing' {
        @(Get-LoaUnpricedPaidSkus -SkuList @('', '   ', $null, 'DYN365_BUSCENTRAL_PREMIUM') -SkuData $script:upReal) | Should -Be @('DYN365_BUSCENTRAL_PREMIUM')
        @(Get-LoaUnpricedPaidSkus -SkuList @() -SkuData $script:upReal).Count | Should -Be 0
        @(Get-LoaUnpricedPaidSkus -SkuList $null -SkuData $script:upReal).Count | Should -Be 0
    }

    It 'the free test reads the catalogue GIVEN: with no price list read nothing is free, so a 0.00-row licence and a trial are returned' {
        # non-vacuity: with the real catalogue both are free
        @(Get-LoaUnpricedPaidSkus -SkuList @('TEAMS_EXPLORATORY', 'TEAMS_COMMERCIAL_TRIAL') -SkuData $script:upReal).Count | Should -Be 0
        @(Get-LoaUnpricedPaidSkus -SkuList @('TEAMS_EXPLORATORY', 'TEAMS_COMMERCIAL_TRIAL') -SkuData $script:upThin) | Should -Be @('TEAMS_EXPLORATORY', 'TEAMS_COMMERCIAL_TRIAL')
    }

    It 'a priced licence is never returned, whatever catalogue is given: the price comes first' {
        # The thin catalogue recognises nothing as free, so only the price test keeps SPE_E3 out.
        @(Get-LoaUnpricedPaidSkus -SkuList @('SPE_E3') -SkuData $script:upThin).Count | Should -Be 0
        @(Get-LoaUnpricedPaidSkus -SkuList @('SPE_E3', 'DYN365_BUSCENTRAL_PREMIUM') -SkuData $script:upThin) | Should -Be @('DYN365_BUSCENTRAL_PREMIUM')
    }

    It 'with no catalogue passed the module-scope one is read' {
        @(Get-LoaUnpricedPaidSkus -SkuList @('TEAMS_COMMERCIAL_TRIAL', 'DYN365_BUSCENTRAL_PREMIUM')) | Should -Be @('DYN365_BUSCENTRAL_PREMIUM')
    }

    It 'is exported' {
        (Get-Command Get-LoaUnpricedPaidSkus -Module Helpers) | Should -Not -BeNullOrEmpty
    }
}

Describe 'Test-ActivityReportRowAbsent -- tells an account the usage report has no row for from one whose row reads zero' {
    BeforeAll {
        $script:arRow = [PSCustomObject]@{ 'User Principal Name' = 'a@contoso.com' }
        function script:New-ArCtx {
            param($Email = $null, $Teams = $null, $OneDrive = $null, $SharePoint = $null, [string[]]$Missing)
            return [PSCustomObject]@{ Email = $Email; Teams = $Teams; OneDrive = $OneDrive; SharePoint = $SharePoint; MissingDataSources = $Missing }
        }
    }

    It 'a row and no marker is present: the counters come from that row, a zero among them' {
        Test-ActivityReportRowAbsent -Ctx (New-ArCtx -Email $script:arRow -Missing @()) -Source Email | Should -BeFalse
        Test-ActivityReportRowAbsent -Ctx (New-ArCtx -Email $script:arRow -Missing $null) -Source Email | Should -BeFalse
        Test-ActivityReportRowAbsent -Ctx (New-ArCtx -Email $script:arRow -Missing @('MailboxUsage', 'TeamsActivity')) -Source Email | Should -BeFalse
    }

    It 'no row is absent, with or without the marker: a fixture may set one signal and not the other' {
        Test-ActivityReportRowAbsent -Ctx (New-ArCtx -Missing @()) -Source Email | Should -BeTrue
        Test-ActivityReportRowAbsent -Ctx (New-ArCtx -Missing @('EmailActivity')) -Source Email | Should -BeTrue
    }

    It 'a row WITH the marker is absent: the marker is the collection stage''s own statement' {
        Test-ActivityReportRowAbsent -Ctx (New-ArCtx -Email $script:arRow -Missing @('EmailActivity')) -Source Email | Should -BeTrue
    }

    It 'each Source reads its own row and its own marker' -ForEach @(
        @{ Source = 'Email';      Marker = 'EmailActivity' }
        @{ Source = 'Teams';      Marker = 'TeamsActivity' }
        @{ Source = 'OneDrive';   Marker = 'OneDriveActivity' }
        @{ Source = 'SharePoint'; Marker = 'SharePointActivity' }
    ) {
        $full = @{ Email = $script:arRow; Teams = $script:arRow; OneDrive = $script:arRow; SharePoint = $script:arRow }
        $ctx = New-ArCtx @full -Missing @()
        Test-ActivityReportRowAbsent -Ctx $ctx -Source $Source | Should -BeFalse -Because 'every row is there'
        # another source's marker does not make this source absent
        Test-ActivityReportRowAbsent -Ctx (New-ArCtx @full -Missing @('SomethingElseActivity')) -Source $Source | Should -BeFalse
        # its own marker does
        Test-ActivityReportRowAbsent -Ctx (New-ArCtx @full -Missing @($Marker)) -Source $Source | Should -BeTrue
        # and its own missing row does, while the other three rows stay present
        $hole = New-ArCtx @full -Missing @()
        $hole.$Source = $null
        Test-ActivityReportRowAbsent -Ctx $hole -Source $Source | Should -BeTrue
        foreach ($s in @('Email', 'Teams', 'OneDrive', 'SharePoint') | Where-Object { $_ -ne $Source }) {
            Test-ActivityReportRowAbsent -Ctx $hole -Source $s | Should -BeFalse -Because "$s has its row"
        }
    }

    It 'with nothing to read there is no row to find: a null context, and a context without the properties, are absent; none of them throws' {
        Test-ActivityReportRowAbsent -Ctx $null -Source Email | Should -BeTrue
        Test-ActivityReportRowAbsent -Ctx ([PSCustomObject]@{ Other = 1 }) -Source SharePoint | Should -BeTrue
        Test-ActivityReportRowAbsent -Ctx ([PSCustomObject]@{ Email = $script:arRow }) -Source Email | Should -BeFalse -Because 'a row, and no MissingDataSources property at all'
    }

    It 'a Source that is not one of the four report rows is refused' {
        { Test-ActivityReportRowAbsent -Ctx (New-ArCtx) -Source 'Mailbox' } | Should -Throw
    }

    It 'is exported' {
        (Get-Command Test-ActivityReportRowAbsent -Module Helpers) | Should -Not -BeNullOrEmpty
    }
}

Describe 'Get-MailboxReplacementPlan -- the mailbox replacement leg prices the plan the mailbox needs (Q5, 2026-09-07)' {
    <#
    125-GuestReview priced Exchange Online Plan 1 for every mailbox a guest's licences supplied,
    whatever the mailbox looked like. This helper is the nine-row decision table extracted from
    130 / 205 / 120 / 010-030-040 (see its docstring): the replaced TIER (capability profile,
    then the partnumber, then the held spelling's own bundle row) and the mailbox FACTS decide
    the plan, in a fixed order, and every unmeasured input falls to the DEARER plan. Helpers has
    no `using module`, so the context is a PSCustomObject carrying the six fields the helper
    reads -- the same property-guarded reads a [UserContext] takes.
    #>
    BeforeAll {
        Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue | Out-Null
        $script:mrpSkuData = & (Get-Module Helpers) { $script:SkuData }
        function script:New-MrpCtx {
            param($SizeMB = 1500, [AllowNull()]$ArchiveSizeMB = $null, [string[]]$Missing = @(), [switch]$Hold, [switch]$ArchiveFlag, [string]$ArchiveStatus = 'None', [switch]$AutoExp)
            return [PSCustomObject]@{
                MailboxSizeMB = $SizeMB; MissingDataSources = [string[]]$Missing
                IsLitigationHold = [bool]$Hold; HasArchiveMailbox = [bool]$ArchiveFlag
                ArchiveStatus = $ArchiveStatus; AutoExpandingArchive = [bool]$AutoExp
                ArchiveSizeMB = $ArchiveSizeMB
            }
        }
        $script:mrpAnnual = { param([string]$Sku) [math]::Round([decimal](Get-SkuMonthlyPrice -Sku $Sku) * 12, 2) }
    }

    It 'NON-VACUITY: the three plans price 20.76 / 42.00 / 82.80 a year from the live list, and the tiers the table reads are in the catalogue' {
        (& $script:mrpAnnual 'EXCHANGEDESKLESS')   | Should -Be ([decimal]20.76)
        (& $script:mrpAnnual 'EXCHANGESTANDARD')   | Should -Be ([decimal]42.00)
        (& $script:mrpAnnual 'EXCHANGEENTERPRISE') | Should -Be ([decimal]82.80)
        (Get-PlanCapabilities 'SPE_F1')['ExchangeTier']       | Should -BeExactly 'Kiosk'
        (Get-PlanCapabilities 'DESKLESSPACK')['ExchangeTier'] | Should -BeExactly 'Kiosk'
        (Get-PlanCapabilities 'STANDARDPACK')['ExchangeTier'] | Should -BeExactly 'Plan1'
        (Get-PlanCapabilities 'SPE_E3')['ExchangeTier']       | Should -BeExactly 'Plan2'
        (Get-Command Get-MailboxReplacementPlan -Module Helpers) | Should -Not -BeNullOrEmpty -Because 'the helper is exported'
    }

    It 'THE TABLE: <Name> prices <Plan>' -ForEach @(
        @{ Name = 'row 1, a litigation hold on a Plan2-tier mailbox';             Skus = @('SPE_E3');        Ctx = @{ Hold = $true };                                       Plan = 'EXCHANGESTANDARD'; Reason = 'is on litigation hold, which native Plan 1 and Kiosk do not support' }
        @{ Name = 'row 1, a litigation hold on a Kiosk-tier mailbox (rows 1-4 outrank row 6)'; Skus = @('SPE_F1'); Ctx = @{ Hold = $true };                              Plan = 'EXCHANGESTANDARD'; Reason = 'is on litigation hold' }
        @{ Name = 'row 2, an auto-expanding archive';                            Skus = @('SPE_E3');        Ctx = @{ ArchiveFlag = $true; ArchiveStatus = 'Active'; AutoExp = $true }; Plan = 'EXCHANGESTANDARD'; Reason = 'uses auto-expansion' }
        @{ Name = 'row 3, 60000 MB on a Plan1-tier mailbox (exceeds)';           Skus = @('STANDARDPACK');  Ctx = @{ SizeMB = 60000 };                                    Plan = 'EXCHANGEENTERPRISE'; Reason = 'the mailbox \(58\.6 GB\) exceeds Plan 1' }
        @{ Name = 'row 3, 48000 MB (approaches)';                                Skus = @('SPE_E3');        Ctx = @{ SizeMB = 48000 };                                    Plan = 'EXCHANGEENTERPRISE'; Reason = 'the mailbox \(46\.9 GB\) approaches Plan 1' }
        @{ Name = 'row 4, a null size WITH the MailboxUsage token';               Skus = @('SPE_E3');        Ctx = @{ SizeMB = $null; Missing = @('MailboxUsage') };        Plan = 'EXCHANGEENTERPRISE'; Reason = 'size was not collected on this run' }
        @{ Name = 'row 4 on a Kiosk-tier mailbox (unmeasured outranks the Kiosk row)'; Skus = @('SPE_F1');  Ctx = @{ SizeMB = $null; Missing = @('MailboxUsage') };        Plan = 'EXCHANGEENTERPRISE'; Reason = 'size was not collected' }
        @{ Name = 'row 5, a measured bounded archive on a Kiosk-tier mailbox (never Kiosk)'; Skus = @('SPE_F1'); Ctx = @{ ArchiveFlag = $true; ArchiveStatus = 'Active'; ArchiveSizeMB = 100 }; Plan = 'EXCHANGESTANDARD'; Reason = '' }
        @{ Name = 'row 6, a Kiosk-tier mailbox that fits Kiosk';                 Skus = @('SPE_F1');        Ctx = @{ SizeMB = 1500 };                                     Plan = 'EXCHANGEDESKLESS';   Reason = 'handed back is Kiosk-tier and holds 1500 MB with no archive' }
        @{ Name = 'row 6, Office 365 F3';                                        Skus = @('DESKLESSPACK');  Ctx = @{ SizeMB = 100 };                                      Plan = 'EXCHANGEDESKLESS';   Reason = 'holds 100 MB' }
        @{ Name = 'row 6, a standalone Kiosk partnumber (no capability profile)'; Skus = @('EXCHANGEDESKLESS'); Ctx = @{ SizeMB = 1500 };                                 Plan = 'EXCHANGEDESKLESS';   Reason = 'Kiosk-tier' }
        @{ Name = 'row 6, a null size WITHOUT the token is measured-absent (0 MB)'; Skus = @('SPE_F1');     Ctx = @{ SizeMB = $null };                                    Plan = 'EXCHANGEDESKLESS';   Reason = 'holds 0 MB' }
        @{ Name = 'row 7, a Kiosk-tier mailbox over the Kiosk bar';              Skus = @('SPE_F1');        Ctx = @{ SizeMB = 1900 };                                     Plan = 'EXCHANGESTANDARD';   Reason = '' }
        @{ Name = 'row 8, a Plan1-tier mailbox with no fact';                    Skus = @('STANDARDPACK');  Ctx = @{ SizeMB = 1500 };                                     Plan = 'EXCHANGESTANDARD';   Reason = '' }
        @{ Name = 'row 8, a Plan2-tier mailbox under the 45 GB gate';             Skus = @('SPE_E3');        Ctx = @{ SizeMB = 30000 };                                    Plan = 'EXCHANGESTANDARD';   Reason = '' }
        @{ Name = 'row 8, a Plan2-tier mailbox under 1843 MB is NEVER Kiosk (205s question)'; Skus = @('SPE_E3'); Ctx = @{ SizeMB = 100 };                               Plan = 'EXCHANGESTANDARD';   Reason = '' }
        @{ Name = 'row 8, the standalone Plan 1 / Plan 2 partnumbers';           Skus = @('EXCHANGEENTERPRISE', 'EXCHANGESTANDARD'); Ctx = @{ SizeMB = 1500 };            Plan = 'EXCHANGESTANDARD';   Reason = '' }
        @{ Name = 'row 4b, a rowless spelling the ladder scan cannot place (no tier at all)'; Skus = @('LITEPACK'); Ctx = @{ SizeMB = 1500 };                             Plan = 'EXCHANGEENTERPRISE'; Reason = 'could not be established from the licenses handed back' }
        @{ Name = 'row 9, an empty SKU list (nothing was handed over to place)'; Skus = @();                Ctx = @{ SizeMB = 1500 };                                     Plan = 'EXCHANGESTANDARD';   Reason = '' }
        @{ Name = 'row 4b on the EOA add-on alone: grant Yes, tier unplaceable';  Skus = @('EXCHANGEARCHIVE_ADDON'); Ctx = @{ SizeMB = 1500 };                            Plan = 'EXCHANGEENTERPRISE'; Reason = 'could not be established' }
        @{ Name = 'A1, a Kiosk-tier licence beside an unplaceable one is NOT Kiosk'; Skus = @('SPE_F1', 'EXCHANGEARCHIVE_ADDON'); Ctx = @{ SizeMB = 100 };                Plan = 'EXCHANGESTANDARD';   Reason = 'one license handed back has an Exchange plan the audit cannot establish' }
        @{ Name = 'A1 control, the same Kiosk-tier licence alone';                Skus = @('SPE_F1');        Ctx = @{ SizeMB = 100 };                                      Plan = 'EXCHANGEDESKLESS';   Reason = 'Kiosk-tier' }
        @{ Name = 'A1, an unplaceable licence beside a KNOWN Plan 2 is the Plan 1 status quo, silently'; Skus = @('SPE_E3', 'EXCHANGEARCHIVE_ADDON'); Ctx = @{ SizeMB = 1500 }; Plan = 'EXCHANGESTANDARD'; Reason = '' }
        @{ Name = 'A2, a negative size is COLLECTED-BUT-UNUSABLE, not a Kiosk fit'; Skus = @('SPE_F1');      Ctx = @{ SizeMB = -1 };                                       Plan = 'EXCHANGEENTERPRISE'; Reason = 'size collected for this account is not a usable figure' }
        @{ Name = 'B1, the GCC Plan 1 spelling resolves from the catalogue'; Skus = @('EXCHANGESTANDARD_GOV'); Ctx = @{ SizeMB = 1500 };                                   Plan = 'EXCHANGESTANDARD';   Reason = '' }
        @{ Name = 'B1, the GCC Plan 2 spelling resolves from the catalogue'; Skus = @('EXCHANGEENTERPRISE_GOV'); Ctx = @{ SizeMB = 1500 };                                 Plan = 'EXCHANGESTANDARD';   Reason = '' }
        @{ Name = 'B1, a spelling the catalogue does not place stays on row 4b (Essentials)'; Skus = @('EXCHANGE_S_ESSENTIALS'); Ctx = @{ SizeMB = 1500 };                 Plan = 'EXCHANGEENTERPRISE'; Reason = 'could not be established from the licenses handed back' }
        @{ Name = 'A2 control, a measured zero is still a measured zero';         Skus = @('SPE_F1');        Ctx = @{ SizeMB = 0 };                                        Plan = 'EXCHANGEDESKLESS';   Reason = 'holds 0 MB' }
        @{ Name = 'row 9 with a hold: an unresolved source tier keeps the conservative target'; Skus = @('LITEPACK'); Ctx = @{ Hold = $true }; Plan = 'EXCHANGEENTERPRISE'; Reason = 'could not be established' }
        @{ Name = 'a MIXED stack takes the highest tier (SPE_E3 + Kiosk = Plan2 -> Plan 1, never Kiosk)'; Skus = @('SPE_E3', 'EXCHANGEDESKLESS'); Ctx = @{ SizeMB = 100 }; Plan = 'EXCHANGESTANDARD'; Reason = '' }
    ) {
        $ctx = New-MrpCtx @Ctx
        $leg = Get-MailboxReplacementPlan -Ctx $ctx -Skus ([string[]]$Skus) -SkuData $script:mrpSkuData
        $leg.Sku | Should -BeExactly $Plan
        if ($Reason) { $leg.Reason | Should -Match $Reason } else { $leg.Reason | Should -BeExactly '' -Because 'Plan 1 is the plan the card always named and needs no explanation' }
    }

    It 'BOUNDARIES: 1842 MB is Kiosk and 1843 is Plan 1; 46079 MB is Plan 1 and 46080 is Plan 2 (mutant: -ge 46080 -> -gt)' {
        (Get-MailboxReplacementPlan -Ctx (New-MrpCtx -SizeMB 1842) -Skus @('SPE_F1') -SkuData $script:mrpSkuData).Sku | Should -BeExactly 'EXCHANGEDESKLESS'
        (Get-MailboxReplacementPlan -Ctx (New-MrpCtx -SizeMB 1843) -Skus @('SPE_F1') -SkuData $script:mrpSkuData).Sku | Should -BeExactly 'EXCHANGESTANDARD'
        (Get-MailboxReplacementPlan -Ctx (New-MrpCtx -SizeMB 46079) -Skus @('SPE_E3') -SkuData $script:mrpSkuData).Sku | Should -BeExactly 'EXCHANGESTANDARD'
        (Get-MailboxReplacementPlan -Ctx (New-MrpCtx -SizeMB 46080) -Skus @('SPE_E3') -SkuData $script:mrpSkuData).Sku | Should -BeExactly 'EXCHANGEENTERPRISE'
        (Get-MailboxReplacementPlan -Ctx (New-MrpCtx -SizeMB 51199) -Skus @('SPE_E3') -SkuData $script:mrpSkuData).Reason | Should -Match 'approaches'
        (Get-MailboxReplacementPlan -Ctx (New-MrpCtx -SizeMB 51200) -Skus @('SPE_E3') -SkuData $script:mrpSkuData).Reason | Should -Match 'exceeds'
    }

    It 'THE TOKEN decides an absent size: null WITH MailboxUsage is Plan 2, null WITHOUT it is measured-absent (mutant: the token test dropped)' {
        (Get-MailboxReplacementPlan -Ctx (New-MrpCtx -SizeMB $null -Missing @('MailboxUsage')) -Skus @('SPE_F1') -SkuData $script:mrpSkuData).Sku | Should -BeExactly 'EXCHANGEENTERPRISE'
        (Get-MailboxReplacementPlan -Ctx (New-MrpCtx -SizeMB $null) -Skus @('SPE_F1') -SkuData $script:mrpSkuData).Sku | Should -BeExactly 'EXCHANGEDESKLESS'
        (Get-MailboxReplacementPlan -Ctx (New-MrpCtx -SizeMB '' -Missing @('MailboxUsage')) -Skus @('SPE_E3') -SkuData $script:mrpSkuData).Sku | Should -BeExactly 'EXCHANGEENTERPRISE' -Because 'an empty string is the same absence (the IsNullOrWhiteSpace idiom, never -ne "")'
        $unread = Get-MailboxReplacementPlan -Ctx (New-MrpCtx -SizeMB 'not a number') -Skus @('SPE_F1') -SkuData $script:mrpSkuData
        $unread.Sku | Should -BeExactly 'EXCHANGEENTERPRISE' -Because 'a size that cannot be read is unmeasured, and unmeasured never lets a saving through'
        $unread.Reason | Should -Match 'is not a usable figure' -Because 'NIT-2: a value the run DID report and cannot read is not the same determination as one never collected'
    }

    It 'THE ARCHIVE is read two-field: ArchiveStatus Active alone keeps a Kiosk-tier mailbox off Kiosk (mutants: the archive term dropped; HasArchiveMailbox read alone)' {
        (Get-MailboxReplacementPlan -Ctx (New-MrpCtx -SizeMB 1500 -ArchiveStatus 'Active') -Skus @('SPE_F1') -SkuData $script:mrpSkuData).Sku | Should -BeExactly 'EXCHANGESTANDARD'
        (Get-MailboxReplacementPlan -Ctx (New-MrpCtx -SizeMB 1500 -ArchiveFlag) -Skus @('SPE_F1') -SkuData $script:mrpSkuData).Sku | Should -BeExactly 'EXCHANGESTANDARD'
        (Get-MailboxReplacementPlan -Ctx (New-MrpCtx -SizeMB 1500) -Skus @('SPE_F1') -SkuData $script:mrpSkuData).Sku | Should -BeExactly 'EXCHANGEDESKLESS' -Because 'control: without either archive field the Kiosk row fires'
    }

    It 'HOLD UNVERIFIED takes row 1 with its own sentence, hold or no hold (the safe cell if a MailboxType ever comes from a non-EXO source)' {
        $leg = Get-MailboxReplacementPlan -Ctx (New-MrpCtx -SizeMB 1500) -Skus @('SPE_F1') -SkuData $script:mrpSkuData -HoldUnverified
        $leg.Sku | Should -BeExactly 'EXCHANGEENTERPRISE'
        $leg.Reason | Should -Match 'hold state could not be verified on this run'
        $leg.Reason | Should -Not -Match 'is on litigation hold' -Because 'an unverified hold is not a confirmed one'
    }

    It 'the fact sentence is one capitalised, period-terminated sentence under 25 words on rows 1-4 and 6, and empty on 5, 7, 8, 9' {
        $withReason = @(
            (Get-MailboxReplacementPlan -Ctx (New-MrpCtx -Hold) -Skus @('SPE_E3') -SkuData $script:mrpSkuData),
            (Get-MailboxReplacementPlan -Ctx (New-MrpCtx -ArchiveFlag -ArchiveStatus 'Active' -AutoExp) -Skus @('SPE_E3') -SkuData $script:mrpSkuData),
            (Get-MailboxReplacementPlan -Ctx (New-MrpCtx -SizeMB 48000) -Skus @('SPE_E3') -SkuData $script:mrpSkuData),
            (Get-MailboxReplacementPlan -Ctx (New-MrpCtx -SizeMB 60000) -Skus @('SPE_E3') -SkuData $script:mrpSkuData),
            (Get-MailboxReplacementPlan -Ctx (New-MrpCtx -SizeMB $null -Missing @('MailboxUsage')) -Skus @('SPE_E3') -SkuData $script:mrpSkuData),
            (Get-MailboxReplacementPlan -Ctx (New-MrpCtx -SizeMB -1) -Skus @('SPE_E3') -SkuData $script:mrpSkuData),
            (Get-MailboxReplacementPlan -Ctx (New-MrpCtx -SizeMB 1500) -Skus @('SPE_F1') -SkuData $script:mrpSkuData),
            (Get-MailboxReplacementPlan -Ctx (New-MrpCtx -SizeMB 1500) -Skus @('SPE_F1') -SkuData $script:mrpSkuData -HoldUnverified),
            (Get-MailboxReplacementPlan -Ctx (New-MrpCtx -SizeMB 1500) -Skus @('LITEPACK') -SkuData $script:mrpSkuData),
            (Get-MailboxReplacementPlan -Ctx (New-MrpCtx -SizeMB 100) -Skus @('SPE_F1', 'EXCHANGEARCHIVE_ADDON') -SkuData $script:mrpSkuData),
            (Get-MailboxReplacementPlan -Ctx ([PSCustomObject]@{ Nothing = 1 }) -Skus @('SPE_F1') -SkuData $script:mrpSkuData)
        )
        foreach ($leg in $withReason) {
            $leg.Reason | Should -Match '^[A-Z].*\.$' -Because 'capital-initial and period-terminated, so the dashboards splitter renders it as its own bullet'
            @($leg.Reason -csplit '(?<=[.!?])\s+(?=[A-Z0-9])').Count | Should -Be 1 -Because "ONE sentence: '$($leg.Reason)'"
            @($leg.Reason -split '\s+' | Where-Object { $_ }).Count | Should -BeLessOrEqual 25 -Because "under the 25-word budget: '$($leg.Reason)'"
            $leg.Reason | Should -Match '^(Exchange Online (Kiosk|Plan 1|Plan 2)|Expanded archive rights) (is|are) priced because ' -Because 'every sentence names the target class and the fact that chose it'
        }
        foreach ($leg in @(
            (Get-MailboxReplacementPlan -Ctx (New-MrpCtx -ArchiveStatus 'Active' -ArchiveSizeMB 100) -Skus @('SPE_F1') -SkuData $script:mrpSkuData),
            (Get-MailboxReplacementPlan -Ctx (New-MrpCtx -SizeMB 1900) -Skus @('SPE_F1') -SkuData $script:mrpSkuData),
            (Get-MailboxReplacementPlan -Ctx (New-MrpCtx) -Skus @('SPE_E3') -SkuData $script:mrpSkuData),
            (Get-MailboxReplacementPlan -Ctx (New-MrpCtx -SizeMB 1500) -Skus @() -SkuData $script:mrpSkuData),
            (Get-MailboxReplacementPlan -Ctx (New-MrpCtx) -Skus @('SPE_E3', 'EXCHANGEARCHIVE_ADDON') -SkuData $script:mrpSkuData)
        )) {
            $leg.Sku | Should -BeExactly 'EXCHANGESTANDARD'
            $leg.Name | Should -BeExactly 'Exchange Online Plan 1' -Because '125s customer wording, not the catalogue parenthesised name, so unclaimed-seat cards stay byte-identical'
            $leg.Reason | Should -BeExactly ''
        }
    }

    It 'never throws inside an Evaluate block: a null SKU list, a blank spelling, a context with none of the fields' {
        { Get-MailboxReplacementPlan -Ctx (New-MrpCtx) -Skus $null -SkuData $script:mrpSkuData } | Should -Not -Throw
        { Get-MailboxReplacementPlan -Ctx (New-MrpCtx) -Skus @('', $null, ' ') -SkuData $script:mrpSkuData } | Should -Not -Throw
        $bare = Get-MailboxReplacementPlan -Ctx ([PSCustomObject]@{ Nothing = 1 }) -Skus @('SPE_F1') -SkuData $script:mrpSkuData
        $bare.Sku | Should -BeExactly 'EXCHANGESTANDARD' -Because 'A3: a context carrying NONE of the four mailbox facts has no hold, no archive and no size to read, and reading that as "empty mailbox, no archive" would hand out the cheapest plan on facts nobody collected -- so an ABSENT fact blocks Kiosk'
        $bare.Reason | Should -Match 'mailbox facts needed to confirm a Kiosk fit were not collected'
        $zw = Get-MailboxReplacementPlan -Ctx (New-MrpCtx -SizeMB 1500) -Skus @("SPE_F1$([char]0x200B)") -SkuData $script:mrpSkuData
        $zw.Sku | Should -BeExactly 'EXCHANGEDESKLESS' -Because 'a zero-width character on the spelling is stripped before the tier lookup'
        $zw.Tier | Should -BeExactly 'Kiosk'
    }

    It 'A3: an ABSENT mailbox fact blocks Kiosk, one field at a time, while the fully-collected zero keeps it (the production reading is untouched)' {
        # The four fields the Kiosk row depends on. [UserContext] declares every one of them and
        # UserContext.psm1 assigns every one, so this guard is defensive -- but the CONTROL below
        # is what proves the production reading did not change with it.
        $full = @{ MailboxSizeMB = 0; HasArchiveMailbox = $false; ArchiveStatus = 'None'; AutoExpandingArchive = $false }
        $ctl = Get-MailboxReplacementPlan -Ctx ([PSCustomObject]$full) -Skus @('SPE_F1') -SkuData $script:mrpSkuData
        $ctl.Sku | Should -BeExactly 'EXCHANGEDESKLESS' -Because 'CONTROL: all four collected, a measured zero -- Kiosk, exactly as production reads it'
        $ctl.Reason | Should -Match 'holds 0 MB'
        foreach ($drop in @('MailboxSizeMB', 'HasArchiveMailbox', 'ArchiveStatus', 'AutoExpandingArchive')) {
            $partial = @{}
            foreach ($k in $full.Keys) { if ($k -ne $drop) { $partial[$k] = $full[$k] } }
            $partial.Count | Should -Be 3 -Because "non-vacuity: exactly one field is missing ($drop)"
            $leg = Get-MailboxReplacementPlan -Ctx ([PSCustomObject]$partial) -Skus @('SPE_F1') -SkuData $script:mrpSkuData
            $leg.Sku | Should -BeExactly 'EXCHANGESTANDARD' -Because "an absent $drop cannot be read as a collected value, so Kiosk is not permitted"
            $leg.Reason | Should -Match 'mailbox facts needed to confirm a Kiosk fit were not collected'
        }
    }

    It 'A1: the unplaceable-licence guard blocks Kiosk on a MIXED set and prices Plan 2 when it can place nothing (mutants: the tracker dropped from the loop, from the Kiosk gate, from row 4b)' {
        # Non-vacuity first: these are the two real catalogue facts the guard turns on.
        (Get-SkuMailboxGrant -Sku 'EXCHANGEARCHIVE_ADDON' -SkuData $script:mrpSkuData) | Should -BeExactly 'Yes' -Because 'the caller hands this licence over'
        $eoaCaps = Get-PlanCapabilities 'EXCHANGEARCHIVE_ADDON'
        ($null -eq $eoaCaps -or -not $eoaCaps.ContainsKey('ExchangeTier')) | Should -BeTrue -Because 'and no capability profile places it on the ladder'
        # MIXED: Kiosk-tier beside the unplaceable one. The pre-existing mixed-tier case pairs
        # Kiosk with a KNOWN Plan 2 and cannot catch this.
        $mixed = Get-MailboxReplacementPlan -Ctx (New-MrpCtx -SizeMB 100) -Skus @('SPE_F1', 'EXCHANGEARCHIVE_ADDON') -SkuData $script:mrpSkuData
        $mixed.Sku | Should -BeExactly 'EXCHANGESTANDARD'
        $mixed.Tier | Should -BeExactly 'Kiosk' -Because 'the tier the scan DID resolve is still reported'
        $mixed.Reason | Should -Match 'one license handed back has an Exchange plan the audit cannot establish'
        # ORDER-INDEPENDENT: the unplaceable licence first.
        (Get-MailboxReplacementPlan -Ctx (New-MrpCtx -SizeMB 100) -Skus @('EXCHANGEARCHIVE_ADDON', 'SPE_F1') -SkuData $script:mrpSkuData).Sku | Should -BeExactly 'EXCHANGESTANDARD'
        # CONTROL: the same Kiosk-tier licence alone is still Kiosk.
        (Get-MailboxReplacementPlan -Ctx (New-MrpCtx -SizeMB 100) -Skus @('SPE_F1') -SkuData $script:mrpSkuData).Sku | Should -BeExactly 'EXCHANGEDESKLESS'
        # NOTHING PLACED AT ALL -> Plan 2; and a blank spelling is not an unplaceable licence.
        (Get-MailboxReplacementPlan -Ctx (New-MrpCtx -SizeMB 1500) -Skus @('EXCHANGEARCHIVE_ADDON') -SkuData $script:mrpSkuData).Sku | Should -BeExactly 'EXCHANGEENTERPRISE'
        (Get-MailboxReplacementPlan -Ctx (New-MrpCtx -SizeMB 1500) -Skus @('', ' ') -SkuData $script:mrpSkuData).Sku | Should -BeExactly 'EXCHANGESTANDARD' -Because 'a blank entry is skipped, not counted as unplaceable'
        # And a KNOWN tier beside the unplaceable one keeps the Plan 1 status quo, silently.
        $known = Get-MailboxReplacementPlan -Ctx (New-MrpCtx -SizeMB 1500) -Skus @('SPE_E3', 'EXCHANGEARCHIVE_ADDON') -SkuData $script:mrpSkuData
        $known.Sku | Should -BeExactly 'EXCHANGESTANDARD'
        $known.Reason | Should -BeExactly '' -Because 'Kiosk was never a candidate there, so nothing was blocked and there is nothing to explain'
    }

    It 'A2: a negative size is unmeasured (mutant: the -lt 0 test dropped) while 0 stays a measured zero' {
        foreach ($neg in @(-1, -0.5, -60000)) {
            $leg = Get-MailboxReplacementPlan -Ctx (New-MrpCtx -SizeMB $neg) -Skus @('SPE_F1') -SkuData $script:mrpSkuData
            $leg.Sku | Should -BeExactly 'EXCHANGEENTERPRISE' -Because "a size of $neg MB is a malformed reading, and the Kiosk fit bar would otherwise accept it"
            $leg.Reason | Should -Match 'size collected for this account is not a usable figure'
            $leg.Reason | Should -Not -Match 'was not collected on this run' -Because 'NIT-2: it WAS collected -- it is unusable, which is a different determination'
        }
        $zero = Get-MailboxReplacementPlan -Ctx (New-MrpCtx -SizeMB 0) -Skus @('SPE_F1') -SkuData $script:mrpSkuData
        $zero.Sku | Should -BeExactly 'EXCHANGEDESKLESS' -Because 'CONTROL: a collected zero is a real reading and keeps the Kiosk fit'
        $zero.Reason | Should -Match 'holds 0 MB'
        # A negative size on a Plan2-tier mailbox lands on the same unmeasured cell.
        (Get-MailboxReplacementPlan -Ctx (New-MrpCtx -SizeMB -1) -Skus @('SPE_E3') -SkuData $script:mrpSkuData).Sku | Should -BeExactly 'EXCHANGEENTERPRISE'
    }

    It 'B1: the edition suffixes resolve from the catalogue, and a spelling whose plan the catalogue does not state stays on row 4b (mutant: the prefix leg dropped)' {
        # Six real Exchange spellings answered Get-SkuMailboxGrant = Yes, resolved to tier
        # Unknown and took row 4b: the dearest plan under a card saying the plan could not be
        # established. For two of them the catalogue states the plan in the product name, so
        # that is a card claim the partnumber contradicts; for the other four it genuinely does
        # not, and row 4b is the right answer there.
        #
        # NON-VACUITY, from the live catalogue: each of these is a REAL partnumber the caller
        # hands to this helper (grant Yes), and none carries a capability profile to place it.
        # Round 3 (B3) replaced two invented spellings that used to sit in this list: they are
        # not in the catalogue at all, so citing them as catalogue evidence proved nothing
        # about the catalogue -- only about the StartsWith(EXCHANGE) grant rule, which the
        # separate assertion below now states in its own words.
        foreach ($s in @('EXCHANGESTANDARD_GOV', 'EXCHANGEENTERPRISE_GOV', 'EXCHANGE_S_ESSENTIALS',
                         'EXCHANGETELCO', 'EXCHANGEESSENTIALS', 'EXCHANGEARCHIVE_ADDON')) {
            (Test-SkuInCatalogue -Sku $s -SkuData $script:mrpSkuData) | Should -BeTrue -Because "$s is a real catalogue spelling, not an invented one"
            (Get-SkuMailboxGrant -Sku $s -SkuData $script:mrpSkuData) | Should -BeExactly 'Yes' -Because "$s is handed over by the caller"
            $caps = Get-PlanCapabilities $s
            ($null -eq $caps -or -not $caps.ContainsKey('ExchangeTier')) | Should -BeTrue -Because "$s has no capability profile to place it on the ladder"
        }
        # The grant rule alone answers Yes for ANY spelling starting EXCHANGE, catalogue or not
        # -- which is why the prefix legs below are bounded to the catalogue.
        foreach ($s in @('EXCHANGE_L_STANDARD', 'EXCHANGE_B_STANDARD')) {
            (Test-SkuInCatalogue -Sku $s -SkuData $script:mrpSkuData) | Should -BeFalse -Because "$s is NOT a catalogue spelling"
            (Get-SkuMailboxGrant -Sku $s -SkuData $script:mrpSkuData) | Should -BeExactly 'Yes' -Because "the StartsWith(EXCHANGE) token rule answers Yes anyway"
        }
        # PLACED BY THE PREFIX LEG -- and the catalogue is what says so, in its own product name.
        (Resolve-SkuFriendlyName 'EXCHANGESTANDARD_GOV')   | Should -Match 'Plan 1' -Because 'the plan is in the product, not the channel'
        (Resolve-SkuFriendlyName 'EXCHANGEENTERPRISE_GOV') | Should -Match 'Plan 2'
        foreach ($s in @('EXCHANGESTANDARD_GOV', 'EXCHANGESTANDARD_ALUMNI', 'EXCHANGESTANDARD_STUDENT')) {
            $leg = Get-MailboxReplacementPlan -Ctx (New-MrpCtx -SizeMB 1500) -Skus @($s) -SkuData $script:mrpSkuData
            $leg.Tier | Should -BeExactly 'Plan1' -Because "$s is a Plan 1 edition"
            $leg.Sku  | Should -BeExactly 'EXCHANGESTANDARD'
            $leg.Reason | Should -BeExactly '' -Because 'a placed licence is the silent status quo, not a finding'
        }
        foreach ($s in @('EXCHANGEENTERPRISE_GOV', 'EXCHANGEENTERPRISE_FACULTY')) {
            $leg = Get-MailboxReplacementPlan -Ctx (New-MrpCtx -SizeMB 1500) -Skus @($s) -SkuData $script:mrpSkuData
            $leg.Tier | Should -BeExactly 'Plan2' -Because "$s is a Plan 2 edition"
            $leg.Sku  | Should -BeExactly 'EXCHANGESTANDARD' -Because 'a Plan2-tier mailbox with no fact fits Plan 1 (row 8)'
        }
        # A hold still raises a prefix-placed edition, so the fact rows are unaffected.
        (Get-MailboxReplacementPlan -Ctx (New-MrpCtx -Hold) -Skus @('EXCHANGESTANDARD_GOV') -SkuData $script:mrpSkuData).Sku |
            Should -BeExactly 'EXCHANGESTANDARD'
        # LEFT ON ROW 4B, deliberately: the catalogue states no plan for these, and inferring one
        # from a display string is not a licensing fact. Row 4b is the safe cell.
        foreach ($s in @('EXCHANGE_S_ESSENTIALS', 'EXCHANGEESSENTIALS', 'EXCHANGETELCO',
                         'EXCHANGEARCHIVE_ADDON', 'EXCHANGE_L_STANDARD', 'EXCHANGE_B_STANDARD')) {
            $leg = Get-MailboxReplacementPlan -Ctx (New-MrpCtx -SizeMB 1500) -Skus @($s) -SkuData $script:mrpSkuData
            $leg.Tier | Should -BeExactly 'Unknown' -Because "the catalogue states no Exchange plan for $s"
            $leg.Sku  | Should -BeExactly 'EXCHANGEENTERPRISE'
            $leg.Reason | Should -Match 'could not be established from the licenses handed back'
        }
        # AND NO KIOSK PREFIX LEG: a prefix that resolves to the CHEAPEST plan is the direction
        # where a wrong guess costs the customer money. The exact literal still resolves.
        (Get-MailboxReplacementPlan -Ctx (New-MrpCtx -SizeMB 100) -Skus @('EXCHANGEDESKLESS_GOV') -SkuData $script:mrpSkuData).Tier |
            Should -BeExactly 'Unknown' -Because 'a hypothetical Kiosk edition is NOT guessed into the cheapest plan'
        (Get-MailboxReplacementPlan -Ctx (New-MrpCtx -SizeMB 100) -Skus @('EXCHANGEDESKLESS') -SkuData $script:mrpSkuData).Tier |
            Should -BeExactly 'Kiosk' -Because 'CONTROL: the exact literal is still the Kiosk tier'
        $src = Get-Content "$PSScriptRoot\..\modules\Helpers.psm1" -Raw
        $body = $src.Substring($src.IndexOf('function Get-MailboxReplacementPlan'))
        $body = $body.Substring(0, $body.IndexOf('function Test-SkuGrantsPowerBiPro'))
        $body | Should -Not -Match "\^EXCHANGEDESKLESS" -Because 'no Kiosk prefix leg may be added without revisiting the money direction'
    }

    It 'B4: the edition prefixes are bounded to the catalogue, so a spelling this audit has never seen is not placed by its prefix (mutant: the catalogue test dropped)' {
        # The prefix is evidence only because the CATALOGUE states the plan in the product
        # name. A spelling Microsoft ships next, absent from the catalogue, carries no such
        # statement -- and for the Plan 1 prefix, placing it would RAISE the saving.
        foreach ($s in @('EXCHANGESTANDARD_FUTURE', 'EXCHANGEENTERPRISE_FUTURE')) {
            (Test-SkuInCatalogue -Sku $s -SkuData $script:mrpSkuData) | Should -BeFalse -Because "non-vacuity: $s must be absent from the catalogue for this test to mean anything"
            $leg = Get-MailboxReplacementPlan -Ctx (New-MrpCtx -SizeMB 1500) -Skus @($s) -SkuData $script:mrpSkuData
            $leg.Tier | Should -BeExactly 'Unknown' -Because "$s is not placed by its prefix alone"
            $leg.Sku  | Should -BeExactly 'EXCHANGEENTERPRISE' -Because 'an unplaceable licence takes row 4b, the cautious cell'
            $leg.Reason | Should -Match 'could not be established from the licenses handed back'
        }
        # CONTROL: the five real prefixed spellings still resolve, so the bound did not disable
        # the leg it guards.
        foreach ($pair in @(@{ S = 'EXCHANGESTANDARD_GOV'; T = 'Plan1' }, @{ S = 'EXCHANGESTANDARD_ALUMNI'; T = 'Plan1' },
                            @{ S = 'EXCHANGESTANDARD_STUDENT'; T = 'Plan1' }, @{ S = 'EXCHANGEENTERPRISE_GOV'; T = 'Plan2' },
                            @{ S = 'EXCHANGEENTERPRISE_FACULTY'; T = 'Plan2' })) {
            (Get-MailboxReplacementPlan -Ctx (New-MrpCtx -SizeMB 1500) -Skus @($pair.S) -SkuData $script:mrpSkuData).Tier |
                Should -BeExactly $pair.T -Because "$($pair.S) is in the catalogue and names its plan"
        }
        # Test-SkuInCatalogue fails closed where there is nothing to read.
        (Test-SkuInCatalogue -Sku '' -SkuData $script:mrpSkuData)   | Should -BeFalse
        (Test-SkuInCatalogue -Sku ' ' -SkuData $script:mrpSkuData)  | Should -BeFalse
        (Test-SkuInCatalogue -Sku 'EXCHANGESTANDARD_GOV' -SkuData @{}) | Should -BeFalse -Because 'a catalogue with no name map knows nothing'
        (Test-SkuInCatalogue -Sku "EXCHANGESTANDARD_GOV$([char]0x200B)" -SkuData $script:mrpSkuData) | Should -BeTrue -Because 'a zero-width character is stripped, as everywhere else'
    }

    It 'A1: Get-MailboxSizeReading is the ONE size determination, and the plan table reads it (mutant: the reading re-derived in 125)' {
        # 125-GuestReview needs this determination before any plan is chosen, so it was
        # extracted rather than copied. Three states, and the third is the one a second copy
        # always gets wrong: an absent figure with NO MailboxUsage marker is a MEASURED
        # absence -- an empty mailbox -- not an unmeasured one.
        $m = Get-MailboxSizeReading -Ctx (New-MrpCtx -SizeMB 1500)
        $m.Mb | Should -Be ([decimal]1500); $m.Unmeasured | Should -BeFalse; $m.Malformed | Should -BeFalse; $m.Absent | Should -BeFalse
        $u = Get-MailboxSizeReading -Ctx (New-MrpCtx -SizeMB $null -Missing @('MailboxUsage'))
        $u.Unmeasured | Should -BeTrue; $u.Malformed | Should -BeFalse; $u.Absent | Should -BeTrue; $u.Mb | Should -Be ([decimal]0)
        $a = Get-MailboxSizeReading -Ctx (New-MrpCtx -SizeMB $null)
        $a.Unmeasured | Should -BeFalse -Because 'absent WITHOUT the marker is a measured absence'
        $a.Absent | Should -BeTrue; $a.Mb | Should -Be ([decimal]0)
        $z = Get-MailboxSizeReading -Ctx (New-MrpCtx -SizeMB 0)
        $z.Unmeasured | Should -BeFalse -Because 'a collected zero is a real reading'
        foreach ($bad in @(-1, -0.5, -60000)) {
            $n = Get-MailboxSizeReading -Ctx (New-MrpCtx -SizeMB $bad)
            $n.Unmeasured | Should -BeTrue; $n.Malformed | Should -BeTrue
            $n.Mb | Should -Be ([decimal]0) -Because "a rejected figure is normalised to 0 so no fit bar can read $bad"
        }
        $x = Get-MailboxSizeReading -Ctx (New-MrpCtx -SizeMB 'not a number')
        $x.Unmeasured | Should -BeTrue; $x.Malformed | Should -BeTrue
        # It never throws on a context that carries none of the fields.
        { Get-MailboxSizeReading -Ctx ([PSCustomObject]@{ Nothing = 1 }) } | Should -Not -Throw
        (Get-MailboxSizeReading -Ctx ([PSCustomObject]@{ Nothing = 1 })).Unmeasured | Should -BeFalse
        # AND THE PLAN TABLE READS IT: there is exactly one copy of the rule in the module.
        $src = Get-Content "$PSScriptRoot\..\modules\Helpers.psm1" -Raw
        $body = $src.Substring($src.IndexOf('function Get-MailboxReplacementPlan'))
        $body = $body.Substring(0, $body.IndexOf('function Test-SkuGrantsPowerBiPro'))
        $body | Should -Match 'Get-MailboxSizeReading -Ctx \$Ctx' -Because 'the table consumes the shared reading'
        $body | Should -Not -Match "MissingDataSources' \| Where-Object" -Because 'and does not re-derive it'
    }

    It 'B4: -Ctx is Mandatory, so a null is refused at binding and no dead guard is left behind' {
        (Get-Command Get-MailboxReplacementPlan -Module Helpers).Parameters['Ctx'].Attributes |
            Where-Object { $_ -is [System.Management.Automation.ParameterAttribute] -and $_.Mandatory } |
            Should -Not -BeNullOrEmpty
        { Get-MailboxReplacementPlan -Ctx $null -Skus @('SPE_F1') -SkuData $script:mrpSkuData } | Should -Throw
        $src = Get-Content "$PSScriptRoot\..\modules\Helpers.psm1" -Raw
        $body = $src.Substring($src.IndexOf('function Get-MailboxReplacementPlan'))
        $body = $body.Substring(0, $body.IndexOf('function Test-SkuGrantsPowerBiPro'))
        $body | Should -Not -Match 'if \(\$null -eq \$Ctx\)' -Because 'the guard could never run: Mandatory rejects a null before the body'
    }
}

Describe 'Get-SkuMonthlyPrice -- a zero-width character in the part number is priced (2026-10-01)' {
    # The retry that strips U+200B / U+FEFF never ran: its "$clean -ne $SkuPartNumber" guard is a
    # culture-aware comparison that ignores those characters, so such a spelling priced 0. No run
    # reached it -- Get-TenantSkuInventory strips the characters when it reads the tenant's
    # licences -- so this pins the helper itself, for every caller.
    BeforeAll {
        $null = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue
        $script:zwsp = [string][char]0x200B
        $script:bom  = [string][char]0xFEFF
    }

    It 'prices the spelling with the character before, after or inside it like the clean one' {
        $clean = Get-SkuMonthlyPrice 'SPB'
        $clean | Should -BeGreaterThan 0 -Because 'non-vacuity: SPB is priced'
        Get-SkuMonthlyPrice ('SPB' + $script:zwsp) | Should -Be $clean
        Get-SkuMonthlyPrice ($script:bom + 'SPB')  | Should -Be $clean
        Get-SkuMonthlyPrice ('SP' + $script:zwsp + 'B') | Should -Be $clean
    }

    It 'CONTROL -- an unknown spelling still prices 0, with or without the character' {
        Get-SkuMonthlyPrice 'TEST_UNKNOWN_SKU' | Should -Be 0
        Get-SkuMonthlyPrice ('TEST_UNKNOWN_SKU' + $script:zwsp) | Should -Be 0
    }
}

Describe 'Test-SkuIsPerServerLicense -- a licence counted per onboarded server, not per user (2026-10-01)' {
    BeforeAll {
        $null = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue
    }

    It 'is true for the per-server Defender licence, in any case and with a zero-width character' {
        Test-SkuIsPerServerLicense -Sku 'MDATP_Server' | Should -BeTrue
        Test-SkuIsPerServerLicense -Sku 'mdatp_server' | Should -BeTrue
        Test-SkuIsPerServerLicense -Sku ('MDATP_Server' + [string][char]0x200B) | Should -BeTrue
    }

    It 'is false for user licences, the per-user Defender plans, a look-alike and empty input' {
        foreach ($s in @('MDATP_XPLAT', 'SPB', 'DEFENDER_ENDPOINT_P1', 'MDATP_Server_TRIAL', '', $null)) {
            Test-SkuIsPerServerLicense -Sku $s | Should -BeFalse -Because "'$s' is not licensed per server"
        }
    }

    It 'names only partnumbers the catalogue knows (never an invented one)' {
        $tokens = $null; $errs = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile("$PSScriptRoot\..\modules\Helpers.psm1", [ref]$tokens, [ref]$errs)
        $errs.Count | Should -Be 0 -Because 'an AST pin on a file that does not parse proves nothing'
        $fn = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Test-SkuIsPerServerLicense' }, $true)
        $fn | Should -Not -BeNullOrEmpty
        $array = $fn.Body.Find({ param($n) $n -is [System.Management.Automation.Language.ArrayExpressionAst] }, $true)
        $array | Should -Not -BeNullOrEmpty
        $listed = @($array.FindAll({ param($n) $n -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true) | ForEach-Object { $_.Value })
        $listed.Count | Should -BeGreaterThan 0
        foreach ($sku in $listed) { Test-SkuKnown $sku | Should -BeTrue -Because "$sku must be a catalogue partnumber" }
    }
}

Describe 'Get-TeamsRoomsBasicOpportunity -- the Pro rooms that can move to the free Teams Rooms Basic licence (2026-10-11)' {
    BeforeAll {
        $null = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue
        # A subscribedSkus-shaped object: the three properties the function reads, and no more.
        function script:New-TrSku {
            param([string]$Part, $Consumed = 1, [string]$Status = 'Enabled')
            [PSCustomObject]@{ SkuPartNumber = $Part; ConsumedUnits = $Consumed; CapabilityStatus = $Status }
        }
    }

    It 'values every Pro room at its price: three Pro rooms and no Basic room are 3 x 34.70 x 12 a year' {
        (Get-SkuMonthlyPrice 'Microsoft_Teams_Rooms_Pro') | Should -Be 34.70 -Because 'non-vacuity: the figure below rests on this list price'
        $r = Get-TeamsRoomsBasicOpportunity -Skus @(New-TrSku 'Microsoft_Teams_Rooms_Pro' 3)
        $r.ProConsumed | Should -Be 3
        $r.BasicConsumed | Should -Be 0
        $r.EligibleDowngrades | Should -Be 3
        $r.PricedEligibleDowngrades | Should -Be 3
        $r.PricedProConsumed | Should -Be 3
        $r.ProPerUnitMonthly | Should -Be ([decimal]34.70)
        $r.AnnualSavings | Should -Be ([decimal]1249.20)
        @($r.UnpricedProSpellings).Count | Should -Be 0
        @($r.ProSpellings) | Should -Be @('Microsoft_Teams_Rooms_Pro')
        @($r.BasicSpellings).Count | Should -Be 0
    }

    It 'blends differently priced spellings: ten Standard and twenty Pro rooms against the 25 free slots are 9,790.00, not a first-come figure' {
        (Get-SkuMonthlyPrice 'MEETING_ROOM') | Should -Be 28.50 -Because 'non-vacuity: Teams Rooms Standard is priced, at a different figure from Pro'
        $r = Get-TeamsRoomsBasicOpportunity -Skus @((New-TrSku 'MEETING_ROOM' 10), (New-TrSku 'Microsoft_Teams_Rooms_Pro' 20))
        $r.ProConsumed | Should -Be 30
        $r.EligibleDowngrades | Should -Be 25 -Because 'only 25 Basic slots are free'
        $r.PricedEligibleDowngrades | Should -Be 25
        [math]::Round($r.ProPerUnitMonthly, 4) | Should -Be 32.6333 -Because '(10 x 28.50 + 20 x 34.70) / 30'
        $r.AnnualSavings | Should -Be ([decimal]9790.00) -Because '25 rooms at the blended 32.6333 a month, a year'
        $r.AnnualSavings | Should -Not -Be ([decimal]9666.00) -Because 'valuing the first 10 rooms at 28.50 and the next 15 at 34.70 is a different, order-dependent figure'
    }

    It 'a Pro room without Audio Conferencing is a Pro room at the same price' {
        (Get-SkuMonthlyPrice 'Microsoft_Teams_Rooms_Pro_without_Audio_Conferencing') | Should -Be 34.70 -Because 'non-vacuity'
        $r = Get-TeamsRoomsBasicOpportunity -Skus @(New-TrSku 'Microsoft_Teams_Rooms_Pro_without_Audio_Conferencing' 2)
        $r.ProConsumed | Should -Be 2
        $r.AnnualSavings | Should -Be ([decimal]832.80)
        @($r.ProSpellings) | Should -Be @('Microsoft_Teams_Rooms_Pro_without_Audio_Conferencing')
    }

    It 'both Basic spellings share the one cap of 25 free slots (CONTROL: 24 Basic rooms leave one)' {
        $pro = New-TrSku 'Microsoft_Teams_Rooms_Pro' 2
        $full = Get-TeamsRoomsBasicOpportunity -Skus @($pro, (New-TrSku 'Microsoft_Teams_Rooms_Basic' 15), (New-TrSku 'Microsoft_Teams_Rooms_Basic_without_Audio_Conferencing' 10))
        $full.BasicConsumed | Should -Be 25
        $full.EligibleDowngrades | Should -Be 0 -Because 'a 26th free Basic room does not exist'
        $full.AnnualSavings | Should -Be 0
        @($full.BasicSpellings).Count | Should -Be 2
        $one = Get-TeamsRoomsBasicOpportunity -Skus @($pro, (New-TrSku 'Microsoft_Teams_Rooms_Basic' 15), (New-TrSku 'Microsoft_Teams_Rooms_Basic_without_Audio_Conferencing' 9))
        $one.BasicConsumed | Should -Be 24
        $one.EligibleDowngrades | Should -Be 1 -Because 'non-vacuity: with a slot left one Pro room can move'
        $one.AnnualSavings | Should -Be ([decimal]416.40)
    }

    It 'a Pro spelling with no price leaves the average: it counts in the rooms, never in the amount (second cubic finding)' {
        (Get-SkuMonthlyPrice 'MTR_PREM') | Should -Be 0 -Because 'non-vacuity: Teams Rooms Premium (retired 2022-09-01) has no price row'
        $r = Get-TeamsRoomsBasicOpportunity -Skus @((New-TrSku 'Microsoft_Teams_Rooms_Pro' 3), (New-TrSku 'MTR_PREM' 2))
        $r.ProConsumed | Should -Be 5 -Because 'a retired room can still move to Basic'
        $r.EligibleDowngrades | Should -Be 5
        $r.PricedProConsumed | Should -Be 3
        $r.PricedEligibleDowngrades | Should -Be 3
        $r.ProPerUnitMonthly | Should -Be ([decimal]34.70) -Because 'the unpriced rooms leave numerator and denominator alike; counting them at 0 would give 20.82'
        $r.AnnualSavings | Should -Be ([decimal]1249.20) -Because 'only the three priced rooms are valued'
        $r.AnnualSavings | Should -Not -Be ([decimal]2082.00) -Because 'five rooms at 34.70 would value two rooms that have no list price'
        @($r.UnpricedProSpellings) | Should -Be @('MTR_PREM')
        # CONTROL: the same tenant with the second spelling PRICED is valued in full -- the treatment follows the price, not the name.
        $priced = Get-TeamsRoomsBasicOpportunity -Skus @((New-TrSku 'Microsoft_Teams_Rooms_Pro' 3), (New-TrSku 'MTR_PREM' 2)) -PriceOf { param($sku) if ($sku -eq 'MTR_PREM') { [decimal]30 } else { [decimal]34.70 } }
        $priced.PricedProConsumed | Should -Be 5
        @($priced.UnpricedProSpellings).Count | Should -Be 0
        $priced.AnnualSavings | Should -Be ([decimal]1969.20) -Because '(3 x 34.70 + 2 x 30) / 5 = 32.82 a month, five rooms, a year'
    }

    It 'a tenant whose Pro rooms are all unpriced has rooms that can move and no amount' {
        $r = Get-TeamsRoomsBasicOpportunity -Skus @(New-TrSku 'MTR_PREM' 2)
        $r.ProConsumed | Should -Be 2
        $r.EligibleDowngrades | Should -Be 2
        $r.PricedProConsumed | Should -Be 0
        $r.PricedEligibleDowngrades | Should -Be 0
        $r.ProPerUnitMonthly | Should -Be 0
        $r.AnnualSavings | Should -Be 0
        @($r.UnpricedProSpellings) | Should -Be @('MTR_PREM')
    }

    It 'counts only an Enabled subscription: Suspended, blank and missing statuses count nothing (CONTROL: Enabled counts)' {
        (Get-TeamsRoomsBasicOpportunity -Skus @(New-TrSku 'Microsoft_Teams_Rooms_Pro' 3 'Suspended')).ProConsumed | Should -Be 0
        (Get-TeamsRoomsBasicOpportunity -Skus @(New-TrSku 'Microsoft_Teams_Rooms_Pro' 3 '')).ProConsumed | Should -Be 0 -Because 'an unknown status must not be what lets a saving through'
        $noStatus = [PSCustomObject]@{ SkuPartNumber = 'Microsoft_Teams_Rooms_Pro'; ConsumedUnits = 3 }
        (Get-TeamsRoomsBasicOpportunity -Skus @($noStatus)).ProConsumed | Should -Be 0
        $suspendedBasic = Get-TeamsRoomsBasicOpportunity -Skus @((New-TrSku 'Microsoft_Teams_Rooms_Pro' 3), (New-TrSku 'Microsoft_Teams_Rooms_Basic' 25 'Suspended'))
        $suspendedBasic.BasicConsumed | Should -Be 0 -Because 'a suspended Basic subscription fills no free slot'
        (Get-TeamsRoomsBasicOpportunity -Skus @(New-TrSku 'Microsoft_Teams_Rooms_Pro' 3 'Enabled')).ProConsumed | Should -Be 3
    }

    It 'reads SkuInventory CSV rows (strings) and prices through -PriceOf, so a CSV price outranks the catalogue' {
        $csv = [PSCustomObject]@{ SkuPartNumber = 'Microsoft_Teams_Rooms_Pro'; ConsumedUnits = '3'; CapabilityStatus = 'Enabled'; 'Monthly Unit Price (EUR)' = '40.00' }
        $viaCsv = Get-TeamsRoomsBasicOpportunity -Skus @($csv) -PriceOf { param($sku) [decimal]40 }
        $viaCsv.ProConsumed | Should -Be 3 -Because 'the CSV cell is the string "3"'
        $viaCsv.AnnualSavings | Should -Be ([decimal]1440.00) -Because '3 x 40.00 x 12, the price the CSV carries'
        (Get-TeamsRoomsBasicOpportunity -Skus @($csv)).AnnualSavings | Should -Be ([decimal]1249.20) -Because 'CONTROL: without -PriceOf the catalogue prices it'
    }

    It 'returns every key on an empty, null or non-Rooms input, and never throws' {
        $keys = @('ProConsumed', 'BasicConsumed', 'EligibleDowngrades', 'PricedEligibleDowngrades', 'PricedProConsumed', 'UnpricedProSpellings', 'ProPerUnitMonthly', 'AnnualSavings', 'ProSpellings', 'BasicSpellings', 'ProDetail')
        $inputs = @{
            'no argument'        = { Get-TeamsRoomsBasicOpportunity }
            'null'               = { Get-TeamsRoomsBasicOpportunity -Skus $null }
            'a null element'     = { Get-TeamsRoomsBasicOpportunity -Skus @($null) }
            'zero consumed'      = { Get-TeamsRoomsBasicOpportunity -Skus @(New-TrSku 'Microsoft_Teams_Rooms_Pro' 0) }
            'another licence'    = { Get-TeamsRoomsBasicOpportunity -Skus @(New-TrSku 'SPE_E3' 50) }
        }
        foreach ($name in $inputs.Keys) {
            $r = & $inputs[$name]
            foreach ($k in $keys) { $r.ContainsKey($k) | Should -BeTrue -Because "$name must still return $k" }
            $r.ProConsumed | Should -Be 0 -Because $name
            $r.AnnualSavings | Should -Be 0 -Because $name
            @($r.ProDetail).Count | Should -Be 0 -Because $name
        }
    }

    It 'lists each held Pro spelling once, in input order, merging a duplicate row and pricing each' {
        $r = Get-TeamsRoomsBasicOpportunity -Skus @((New-TrSku 'MEETING_ROOM' 4), (New-TrSku 'Microsoft_Teams_Rooms_Pro' 2), (New-TrSku 'MEETING_ROOM' 1), (New-TrSku 'MTR_PREM' 1))
        @($r.ProSpellings) | Should -Be @('MEETING_ROOM', 'Microsoft_Teams_Rooms_Pro', 'MTR_PREM')
        $detail = @($r.ProDetail)
        $detail.Count | Should -Be 3
        $detail[0].SkuPartNumber | Should -Be 'MEETING_ROOM'
        $detail[0].ConsumedUnits | Should -Be 5 -Because 'the two MEETING_ROOM rows merge'
        $detail[0].MonthlyUnitPrice | Should -Be 28.50
        $detail[0].Priced | Should -BeTrue
        $detail[2].SkuPartNumber | Should -Be 'MTR_PREM'
        $detail[2].Priced | Should -BeFalse
        @($r.UnpricedProSpellings) | Should -Be @('MTR_PREM')
    }
}

# ============================================================
# Tenant spend (owner decision 2026-10-12). Two predicates decide which held part numbers a per-user cost may carry:
#   * Test-SkuIsTenantLevel  -- bought in units for the tenant (a GB of storage, a Dataverse capacity, one plan, a pool of
#     shared Cloud PCs): a TENANT cost, never a per-user one. The catalogue's tenantLevelSkus list answers for a part number with no
#     subscription to read; a subscription's own AppliesTo 'Company' answers for one the list does not name.
#   * Test-SkuIsUnassessedApp -- a Dynamics 365 app licence: real spend the audit cannot assess (it collects no Dynamics usage),
#     so it is counted in the spend and booked by no card. A tenant-level subscription is never one.
# ============================================================
Describe 'Test-SkuIsTenantLevel / Test-SkuIsUnassessedApp -- the catalogue list, the subscription flag, and which wins (2026-10-12)' {
    BeforeAll {
        $script:tsRoot = (Resolve-Path "$PSScriptRoot\..").Path
        $script:tsReal = Initialize-SkuData -ScriptRoot $script:tsRoot -WarningAction SilentlyContinue 6> $null
        function script:New-TsSub {
            param([string]$Part, [string]$AppliesTo = 'User')
            [PSCustomObject]@{ SkuPartNumber = $Part; AppliesTo = $AppliesTo; ConsumedUnits = 0; CapabilityStatus = 'Enabled'
                PrepaidUnits = [PSCustomObject]@{ Enabled = 1; Warning = 0; Suspended = 0 } }
        }
    }
    AfterAll {
        # Initialize-SkuData also sets the module-scope catalogue: put the shipped one back for whatever runs next.
        $null = Initialize-SkuData -ScriptRoot $script:tsRoot -WarningAction SilentlyContinue 6> $null
    }

    It 'the shipped catalogue loads tenantLevelSkus as a case-insensitive set of 24 NAMED part numbers' {
        $set = $script:tsReal.TenantLevelSkus
        ($set -is [System.Collections.Generic.HashSet[string]]) | Should -BeTrue -Because 'a statement-form read: a pipeline would enumerate the set'
        $set.Count | Should -Be 24
        $set.Contains('sharepointstorage') | Should -BeTrue -Because 'the scenarios and the summary test membership case-insensitively'
        $set.Contains('SPE_E3') | Should -BeFalse -Because 'non-vacuity: an ordinary suite is not in it'
        foreach ($entry in $set) { Test-SkuKnown $entry | Should -BeTrue -Because "$entry is a part number the catalogue names" }
    }

    It 'every Windows_365_S_ (Shared Use) spelling the catalogue names is on the list, and so are the storage, Dataverse, Copilot Studio, process, Customer Insights and Store part numbers' {
        $shared = @($script:tsReal.FriendlyNames.Keys | Where-Object { $_ -match '^Windows_365_S_' })
        $shared.Count | Should -Be 11 -Because 'non-vacuity: the catalogue names eleven'
        foreach ($sku in $shared) { $script:tsReal.TenantLevelSkus.Contains($sku) | Should -BeTrue -Because "$sku is a tenant pool" }
        # COPILOT_STUDIO is the current Copilot Studio part number (187.50 a month per tenant in the price list); Power_Virtual_Agents, the older
        # spelling of the same subscription, was the only one listed.
        foreach ($sku in @('SHAREPOINTSTORAGE', 'SHAREPOINTSTORAGE_GOV', 'CDS_FILE_CAPACITY', 'CDS_DB_CAPACITY', 'CDS_LOG_CAPACITY', 'Power_Virtual_Agents',
                           'COPILOT_STUDIO', 'Power_Automate_per_process', 'Dynamics_365_Customer_Insights', 'Dynamics_365_Customer_Insights_Attach_New',
                           'DYN365_CUSTOMER_INSIGHTS_BASE', 'DYN365_CUSTOMER_INSIGHTS_ATTACH', 'WINDOWS_STORE')) {
            $script:tsReal.TenantLevelSkus.Contains($sku) | Should -BeTrue -Because $sku
        }
    }

    It 'a catalogue without the key (an older one) has an EMPTY set and still works: the list answers false, the subscription flag still answers' {
        $text = [System.IO.File]::ReadAllText((Join-Path $script:tsRoot 'data\M365SkuData.json'))
        $stripped = [regex]::Replace($text, '(?s)\s*"tenantLevelSkus":\s*\[.*?\],', '')
        $stripped | Should -Not -Match 'tenantLevelSkus' -Because 'non-vacuity: the key was removed'
        $thin = Join-Path $TestDrive 'M365SkuData.old.json'
        [System.IO.File]::WriteAllText($thin, $stripped, [System.Text.UTF8Encoding]::new($false))
        $old = Initialize-SkuData -ScriptRoot $script:tsRoot -SkuDataPath $thin -WarningAction SilentlyContinue 6> $null
        $old.TenantLevelSkus.Count | Should -Be 0
        $old.TenantLevelSkus.GetType().Name | Should -Be 'HashSet`1' -Because 'an empty set, never $null'
        Test-SkuIsTenantLevel -Sku 'SHAREPOINTSTORAGE' -SkuData $old | Should -BeFalse -Because 'the older catalogue lists nothing'
        Test-SkuIsTenantLevel -Sku 'SHAREPOINTSTORAGE' -SubscribedSkus @(New-TsSub 'SHAREPOINTSTORAGE' 'Company') -SkuData $old | Should -BeTrue -Because 'the flag still answers'
        # CONTROL: the shipped catalogue lists it.
        Test-SkuIsTenantLevel -Sku 'SHAREPOINTSTORAGE' -SkuData $script:tsReal | Should -BeTrue
    }

    It 'Test-SkuIsTenantLevel: a listed part number is tenant-level in any case and spelling; an ordinary licence, a blank and a null are not' {
        $zw = [string][char]0x200B
        foreach ($sku in @('SHAREPOINTSTORAGE', 'sharepointstorage', '  SHAREPOINTSTORAGE  ', ('SHAREPOINTSTORAGE' + $zw), 'Windows_365_S_2vCPU_4GB_64GB', 'DYN365_CUSTOMER_INSIGHTS_BASE')) {
            Test-SkuIsTenantLevel -Sku $sku -SkuData $script:tsReal | Should -BeTrue -Because "'$sku'"
        }
        foreach ($sku in @('SPE_E3', 'DYN365_ENTERPRISE_SALES', 'POWER_BI_PRO', 'CPC_E_2C_4GB_64GB', '', '   ', $null, $zw)) {
            Test-SkuIsTenantLevel -Sku $sku -SkuData $script:tsReal | Should -BeFalse -Because "'$sku'"
        }
    }

    It 'Test-SkuIsTenantLevel reads the catalogue GIVEN, not the module-scope one, and takes a plain array as the list' {
        $given = @{ TenantLevelSkus = [System.Collections.Generic.HashSet[string]]::new([string[]]@('ZZ_ONLY_IN_THIS_CATALOGUE'), [StringComparer]::OrdinalIgnoreCase) }
        Test-SkuIsTenantLevel -Sku 'ZZ_ONLY_IN_THIS_CATALOGUE' -SkuData $given | Should -BeTrue
        Test-SkuIsTenantLevel -Sku 'SHAREPOINTSTORAGE' -SkuData $given | Should -BeFalse -Because 'the module-scope catalogue lists it; the one passed does not, and wins'
        $array = @{ TenantLevelSkus = [string[]]@('ZZ_FROM_AN_ARRAY') }
        Test-SkuIsTenantLevel -Sku 'zz_from_an_array' -SkuData $array | Should -BeTrue
        Test-SkuIsTenantLevel -Sku 'SHAREPOINTSTORAGE' -SkuData @{} | Should -BeFalse -Because 'a catalogue without the key lists nothing'
        Test-SkuIsTenantLevel -Sku 'SHAREPOINTSTORAGE' -SkuData 'not a catalogue' | Should -BeFalse -Because 'an unreadable catalogue lists nothing, and nothing throws'
    }

    It 'Test-SkuIsTenantLevel: the subscription''s own AppliesTo Company makes a part number the list does not name tenant-level; the same part number applied to users is not' {
        Test-SkuIsTenantLevel -Sku 'ZZ_UNLISTED_PLAN' -SkuData $script:tsReal | Should -BeFalse -Because 'non-vacuity: the list does not name it'
        Test-SkuIsTenantLevel -Sku 'ZZ_UNLISTED_PLAN' -SubscribedSkus @(New-TsSub 'ZZ_UNLISTED_PLAN' 'Company') -SkuData $script:tsReal | Should -BeTrue
        Test-SkuIsTenantLevel -Sku 'zz_unlisted_plan' -SubscribedSkus @(New-TsSub 'ZZ_UNLISTED_PLAN' 'Company') -SkuData $script:tsReal | Should -BeTrue -Because 'the part numbers compare case-insensitively'
        Test-SkuIsTenantLevel -Sku 'ZZ_UNLISTED_PLAN' -SubscribedSkus @(New-TsSub ('ZZ_UNLISTED_PLAN' + [string][char]0x200B) 'Company') -SkuData $script:tsReal | Should -BeTrue -Because 'a zero-width character in the subscription''s spelling does not hide it'
        # CONTROLS: applied to users, a Company flag on ANOTHER part number, an unread flag, a null element and an empty list.
        Test-SkuIsTenantLevel -Sku 'ZZ_UNLISTED_PLAN' -SubscribedSkus @(New-TsSub 'ZZ_UNLISTED_PLAN' 'User') -SkuData $script:tsReal | Should -BeFalse
        Test-SkuIsTenantLevel -Sku 'ZZ_UNLISTED_PLAN' -SubscribedSkus @(New-TsSub 'ZZ_OTHER_PLAN' 'Company') -SkuData $script:tsReal | Should -BeFalse -Because 'one subscription''s flag does not leak to another part number'
        Test-SkuIsTenantLevel -Sku 'ZZ_UNLISTED_PLAN' -SubscribedSkus @(New-TsSub 'ZZ_UNLISTED_PLAN' $null) -SkuData $script:tsReal | Should -BeFalse -Because 'an absent flag is not Company'
        Test-SkuIsTenantLevel -Sku 'ZZ_UNLISTED_PLAN' -SubscribedSkus @($null, (New-TsSub 'ZZ_UNLISTED_PLAN' 'User')) -SkuData $script:tsReal | Should -BeFalse
        Test-SkuIsTenantLevel -Sku 'ZZ_UNLISTED_PLAN' -SubscribedSkus @() -SkuData $script:tsReal | Should -BeFalse
        Test-SkuIsTenantLevel -Sku 'ZZ_UNLISTED_PLAN' -SubscribedSkus $null -SkuData $script:tsReal | Should -BeFalse
        # The CSV rows of the SKU inventory carry the same two properties, and answer the same way.
        Test-SkuIsTenantLevel -Sku 'ZZ_UNLISTED_PLAN' -SubscribedSkus @([PSCustomObject]@{ SkuPartNumber = 'ZZ_UNLISTED_PLAN'; AppliesTo = 'Company' }) -SkuData $script:tsReal | Should -BeTrue
    }

    It 'Test-SkuIsUnassessedApp: the four prefixes in any case, a padded or zero-width spelling; a look-alike, another product and a blank are not' {
        $zw = [string][char]0x200B
        foreach ($sku in @('DYN365_ENTERPRISE_SALES', 'dyn365_enterprise_sales', 'D365_MARKETING_USER', 'Dynamics_365_Test_App', 'DYNAMICS_365_CONTACT_CENTER', 'CRMSTANDARD',
                           '  DYN365_BUSCENTRAL_ESSENTIAL  ', ('DYN365_BUSCENTRAL_TEAM_MEMBER' + $zw))) {
            Test-SkuIsUnassessedApp -Sku $sku -SkuData $script:tsReal | Should -BeTrue -Because "'$sku'"
        }
        foreach ($sku in @('TEST_DYN365_LOOKALIKE', 'GUIDES_USER', 'SPE_E3', 'XCRM', '', '   ', $null)) {
            Test-SkuIsUnassessedApp -Sku $sku -SkuData $script:tsReal | Should -BeFalse -Because "'$sku'"
        }
    }

    It 'Test-SkuIsUnassessedApp: the tenant-level test WINS -- the Customer Insights plan and attach are Dynamics part numbers and belong to the tenant' {
        foreach ($sku in @('DYN365_CUSTOMER_INSIGHTS_BASE', 'DYN365_CUSTOMER_INSIGHTS_ATTACH', 'Dynamics_365_Customer_Insights', 'Dynamics_365_Customer_Insights_Attach_New')) {
            $sku -match '^(DYN365_|D365_|Dynamics_365_|CRM)' | Should -BeTrue -Because "non-vacuity: $sku matches the Dynamics pattern"
            Test-SkuIsTenantLevel -Sku $sku -SkuData $script:tsReal | Should -BeTrue
            Test-SkuIsUnassessedApp -Sku $sku -SkuData $script:tsReal | Should -BeFalse -Because "$sku is the tenant's, not an app licence"
        }
        # By the flag too: a Dynamics subscription the tenant owns as a whole is not an app licence; applied to users it is (CONTROL).
        Test-SkuIsUnassessedApp -Sku 'CRMSTORAGE' -SubscribedSkus @(New-TsSub 'CRMSTORAGE' 'Company') -SkuData $script:tsReal | Should -BeFalse
        Test-SkuIsUnassessedApp -Sku 'CRMSTORAGE' -SubscribedSkus @(New-TsSub 'CRMSTORAGE' 'User') -SkuData $script:tsReal | Should -BeTrue
        Test-SkuIsUnassessedApp -Sku 'CRMSTORAGE' -SkuData $script:tsReal | Should -BeTrue -Because 'with no subscription to read, the list alone decides, and the list does not name it'
    }

    It 'the Dynamics part-number pattern is written once in the modules: Helpers holds it, no other module repeats it' {
        $needle = '(DYN365_|D365_|Dynamics_365_|CRM)'
        $holders = @(Get-ChildItem -Path (Join-Path $script:tsRoot 'modules') -Filter '*.psm1' |
            Where-Object { [System.IO.File]::ReadAllText($_.FullName).Contains($needle) } | ForEach-Object { $_.Name })
        $holders | Should -Be @('Helpers.psm1') -Because 'Get-LoaPricingCoverage and Build-UserContext both ask Test-SkuIsUnassessedApp'
    }

    It 'both predicates are exported' {
        (Get-Module Helpers).ExportedFunctions.ContainsKey('Test-SkuIsTenantLevel') | Should -BeTrue
        (Get-Module Helpers).ExportedFunctions.ContainsKey('Test-SkuIsUnassessedApp') | Should -BeTrue
    }
}

# ============================================================
# Retired licences (owner decision 2026-10-12). M365SkuData.json holds a retiredSkus object: a part number Microsoft stopped selling,
# mapped to the date it stopped (a date a Microsoft source states, never a guess). Initialize-SkuData reads it into
# SkuData.RetiredSkus, Get-SkuRetiredDate answers with the date and Get-SkuRetiredMonth with the MM/yyyy text the executive summary
# prints; the SKU inventory CSV's Retired column and the heatmap chip read the same key. Presentation only: no scenario, cost or saving.
# ============================================================
Describe 'Retired licences -- the catalogue retiredSkus map and its two readers (2026-10-13)' {
    BeforeAll {
        $script:rsRoot = (Resolve-Path "$PSScriptRoot\..").Path
        $script:rsReal = Initialize-SkuData -ScriptRoot $script:rsRoot -WarningAction SilentlyContinue 6> $null
        # A catalogue text run through the real Initialize-SkuData: the catalogue it built and the retiredSkus warnings it raised (the
        # staleness warning of a dated catalogue is not the subject here, and would turn these counts into a clock). Initialize-SkuData
        # also sets the module-scope catalogue, so the shipped one is put back at once: every It starts with it in place.
        function script:Read-RsCatalogue {
            param([string]$Text, [string]$Name)
            $file = Join-Path $TestDrive $Name
            [System.IO.File]::WriteAllText($file, $Text, [System.Text.UTF8Encoding]::new($false))
            $warned = $null
            try {
                $loaded = Initialize-SkuData -ScriptRoot $script:rsRoot -SkuDataPath $file -WarningVariable warned -WarningAction SilentlyContinue 6> $null
            } finally {
                $null = Initialize-SkuData -ScriptRoot $script:rsRoot -WarningAction SilentlyContinue 6> $null
            }
            return [pscustomobject]@{ Catalogue = $loaded; Warnings = @($warned | ForEach-Object { "$_" } | Where-Object { $_ -like '*retiredSkus*' }) }
        }
    }
    AfterAll {
        # Initialize-SkuData also sets the module-scope catalogue: put the shipped one back for whatever runs next.
        $null = Initialize-SkuData -ScriptRoot $script:rsRoot -WarningAction SilentlyContinue 6> $null
    }

    It 'the shipped catalogue loads RetiredSkus as a case-insensitive dictionary of exactly the three part numbers, each with its date' {
        $map = $script:rsReal.RetiredSkus
        ($map -is [System.Collections.Generic.Dictionary[string, datetime]]) | Should -BeTrue -Because 'a statement-form read: a pipeline would enumerate the dictionary'
        @($map.Keys | Sort-Object) | Should -Be @('D365_MARKETING_USER', 'MEETING_ROOM', 'MTR_PREM')
        $map['MEETING_ROOM'] | Should -BeOfType [datetime]
        $map['MEETING_ROOM'] | Should -Be ([datetime]::new(2022, 9, 6)) -Because 'Teams Rooms Standard: no longer sold since 2022-09-06 (Learn, Microsoft Teams Rooms legacy licenses)'
        $map['MTR_PREM'] | Should -Be ([datetime]::new(2022, 9, 6)) -Because 'Teams Rooms Premium: the same page, the same date'
        $map['D365_MARKETING_USER'] | Should -Be ([datetime]::new(2023, 9, 1)) -Because 'the combined Customer Insights offer replaced the standalone licence on 2023-09-01 (Learn, Dynamics 365 Customer Insights FAQs)'
        $map.ContainsKey('meeting_room') | Should -BeTrue -Because 'the readers match without case'
        $map.ContainsKey('SPE_E3') | Should -BeFalse -Because 'non-vacuity: an ordinary suite is not in it'
        # The dictionary is the catalogue FILE's key read through the real loader, and every part number in it is one the catalogue names
        # (a misspelt key would draw no chip, ever) with a date that has already happened (a future date would mark a licence still sold).
        $fileKeys = @((([System.IO.File]::ReadAllText((Join-Path $script:rsRoot 'data\M365SkuData.json')) | ConvertFrom-Json).retiredSkus.PSObject.Properties).Name | Sort-Object)
        $fileKeys | Should -Be @('D365_MARKETING_USER', 'MEETING_ROOM', 'MTR_PREM')
        foreach ($key in $map.Keys) {
            Test-SkuKnown $key | Should -BeTrue -Because "$key is a part number the catalogue names"
            $map[$key] | Should -BeLessOrEqual ([datetime]::Today) -Because "$key has already been retired"
        }
    }

    It 'a catalogue without the retiredSkus key (an older one) loads an EMPTY dictionary, never $null, and nothing in it reads as retired' {
        $text = [System.IO.File]::ReadAllText((Join-Path $script:rsRoot 'data\M365SkuData.json'))
        $stripped = [regex]::Replace($text, '(?s)\s*"retiredSkus":\s*\{.*?\},', '')
        $stripped | Should -Not -Match 'retiredSkus' -Because 'non-vacuity: the key was removed'
        $stripped.Length | Should -BeLessThan $text.Length
        $read = Read-RsCatalogue -Text $stripped -Name 'M365SkuData.noretired.json'
        $old = $read.Catalogue
        ($null -ne $old.RetiredSkus) | Should -BeTrue -Because 'an empty dictionary, never $null'
        $old.RetiredSkus.GetType().Name | Should -Be 'Dictionary`2'
        $old.RetiredSkus.Count | Should -Be 0
        $read.Warnings.Count | Should -Be 0 -Because 'a missing key is an older catalogue, not a mistake: it raises no retiredSkus warning'
        $gotDate = Get-SkuRetiredDate -Sku 'MEETING_ROOM' -SkuData $old
        $gotDate | Should -BeNullOrEmpty
        $gotMonth = Get-SkuRetiredMonth -Sku 'MEETING_ROOM' -SkuData $old
        $gotMonth | Should -BeExactly ''
        # CONTROL: the shipped catalogue answers for the same part number.
        Get-SkuRetiredMonth -Sku 'MEETING_ROOM' -SkuData $script:rsReal | Should -BeExactly '09/2022'
    }

    It 'an entry whose value is not a yyyy-MM-dd date is skipped with exactly one warning, and the good entry still loads' {
        $text = @'
{
  "skuFriendlyNames": { "ZZ_SYNTHETIC": "Synthetic" },
  "retiredSkus": {
    "ZZ_GOOD": "2021-05-17",
    "ZZ_BAD": "September 2023"
  }
}
'@
        $read = Read-RsCatalogue -Text $text -Name 'M365SkuData.badretired.json'
        $map = $read.Catalogue.RetiredSkus
        $map.Count | Should -Be 1
        $map['ZZ_GOOD'] | Should -Be ([datetime]::new(2021, 5, 17))
        $map.ContainsKey('ZZ_BAD') | Should -BeFalse
        $read.Warnings.Count | Should -Be 1
        $read.Warnings[0] | Should -BeExactly "M365SkuData.json retiredSkus: 'ZZ_BAD' has no yyyy-MM-dd date ('September 2023') and is ignored"
    }

    It 'each unreadable value is its own warning (short month, empty, null, a date-time); a padded key and value load trimmed; a blank key is skipped without a word' {
        $text = @'
{
  "skuFriendlyNames": { "ZZ_SYNTHETIC": "Synthetic" },
  "retiredSkus": {
    "  ZZ_PADDED  ": " 2020-01-31 ",
    "   ": "2020-02-02",
    "ZZ_SHORT": "2020-3-4",
    "ZZ_EMPTY": "",
    "ZZ_NULL": null,
    "ZZ_DATE_TIME": "2020-03-04T00:00:00"
  }
}
'@
        $read = Read-RsCatalogue -Text $text -Name 'M365SkuData.paddedretired.json'
        $map = $read.Catalogue.RetiredSkus
        @($map.Keys) | Should -Be @('ZZ_PADDED')
        $map['ZZ_PADDED'] | Should -Be ([datetime]::new(2020, 1, 31))
        $read.Warnings.Count | Should -Be 4 -Because 'ZZ_SHORT, ZZ_EMPTY, ZZ_NULL and ZZ_DATE_TIME; the blank key is skipped silently'
        foreach ($key in @('ZZ_SHORT', 'ZZ_EMPTY', 'ZZ_NULL', 'ZZ_DATE_TIME')) {
            @($read.Warnings | Where-Object { $_ -like "M365SkuData.json retiredSkus: '$key' has no yyyy-MM-dd date (*) and is ignored" }).Count | Should -Be 1 -Because $key
        }
    }

    It 'a retiredSkus that is not an object of part number to date (an array, a null) loads an empty dictionary with one warning; an empty object loads silently' {
        $array = Read-RsCatalogue -Text '{ "skuFriendlyNames": { "ZZ_SYNTHETIC": "Synthetic" }, "retiredSkus": ["MEETING_ROOM"] }' -Name 'M365SkuData.arrayretired.json'
        $nullValue = Read-RsCatalogue -Text '{ "skuFriendlyNames": { "ZZ_SYNTHETIC": "Synthetic" }, "retiredSkus": null }' -Name 'M365SkuData.nullretired.json'
        $empty = Read-RsCatalogue -Text '{ "skuFriendlyNames": { "ZZ_SYNTHETIC": "Synthetic" }, "retiredSkus": {} }' -Name 'M365SkuData.emptyretired.json'
        foreach ($read in @($array, $nullValue)) {
            $read.Catalogue.RetiredSkus.Count | Should -Be 0
            $read.Warnings.Count | Should -Be 1
            $read.Warnings[0] | Should -BeExactly 'M365SkuData.json retiredSkus is not an object of part number to yyyy-MM-dd date and is ignored'
        }
        $empty.Catalogue.RetiredSkus.Count | Should -Be 0
        $empty.Warnings.Count | Should -Be 0
    }

    It 'Get-SkuRetiredDate: a retired spelling in any case, padded or with a zero-width character answers the date; a live spelling, a blank and a null answer nothing' {
        $zeroWidth = [string][char]0x200B
        $byteOrderMark = [string][char]0xFEFF
        foreach ($sku in @('MEETING_ROOM', 'meeting_room', ($zeroWidth + 'MEETING_ROOM'), ('MEETING_ROOM' + $byteOrderMark), '  MEETING_ROOM  ', ("`t" + 'MEETING_ROOM'))) {
            $got = Get-SkuRetiredDate -Sku $sku -SkuData $script:rsReal
            $got | Should -Be ([datetime]::new(2022, 9, 6)) -Because "'$sku'"
        }
        (Get-SkuRetiredDate -Sku 'MTR_PREM' -SkuData $script:rsReal) | Should -Be ([datetime]::new(2022, 9, 6))
        (Get-SkuRetiredDate -Sku 'D365_MARKETING_USER' -SkuData $script:rsReal) | Should -Be ([datetime]::new(2023, 9, 1))
        foreach ($sku in @('SPE_E3', 'MEETING_ROOM2', 'XMEETING_ROOM', 'MEETING_ROOM_GOV', '', '   ', $null, $zeroWidth)) {
            $got = Get-SkuRetiredDate -Sku $sku -SkuData $script:rsReal
            $got | Should -BeNullOrEmpty -Because "'$sku'"
        }
    }

    It 'Get-SkuRetiredDate reads the module-scope catalogue unless one is given, and the catalogue given wins' {
        (Get-SkuRetiredDate -Sku 'MEETING_ROOM') | Should -Be ([datetime]::new(2022, 9, 6)) -Because 'no -SkuData: the module-scope catalogue'
        (Get-SkuRetiredDate -Sku 'MEETING_ROOM' -SkuData $null) | Should -Be ([datetime]::new(2022, 9, 6)) -Because 'an explicit null is no catalogue given'
        $given = @{ RetiredSkus = [System.Collections.Generic.Dictionary[string, datetime]]::new([StringComparer]::OrdinalIgnoreCase) }
        $given.RetiredSkus['ZZ_ONLY_IN_THIS_CATALOGUE'] = [datetime]::new(2020, 2, 29)
        (Get-SkuRetiredDate -Sku 'zz_only_in_this_catalogue' -SkuData $given) | Should -Be ([datetime]::new(2020, 2, 29))
        $gotShipped = Get-SkuRetiredDate -Sku 'MEETING_ROOM' -SkuData $given
        $gotShipped | Should -BeNullOrEmpty -Because 'the module-scope catalogue names it; the one passed does not, and wins'
        $gotModule = Get-SkuRetiredDate -Sku 'ZZ_ONLY_IN_THIS_CATALOGUE'
        $gotModule | Should -BeNullOrEmpty -Because 'non-vacuity: the module-scope catalogue does not name the part number only the given one names'
    }

    It 'Get-SkuRetiredDate fails to "not retired": no key, no catalogue, an unreadable catalogue and a RetiredSkus that is not the dictionary Initialize-SkuData builds' {
        $unreadable = @{
            'a catalogue without the key'           = @{}
            'a catalogue holding an empty value'    = @{ RetiredSkus = $null }
            'a RetiredSkus that is a plain hashtable' = @{ RetiredSkus = @{ MEETING_ROOM = [datetime]::new(2022, 9, 6) } }
            'a RetiredSkus that is a string'        = @{ RetiredSkus = 'MEETING_ROOM' }
            'a catalogue that is a string'          = 'not a catalogue'
            'a catalogue that is a number'          = 42
        }
        foreach ($why in $unreadable.Keys) {
            $got = Get-SkuRetiredDate -Sku 'MEETING_ROOM' -SkuData $unreadable[$why]
            $got | Should -BeNullOrEmpty -Because $why
            $gotMonth = Get-SkuRetiredMonth -Sku 'MEETING_ROOM' -SkuData $unreadable[$why]
            $gotMonth | Should -BeExactly '' -Because $why
        }
    }

    It 'Get-SkuRetiredMonth: MM/yyyy for a retired licence, an empty string (never $null) for a live one, a blank and a null' {
        Get-SkuRetiredMonth -Sku 'D365_MARKETING_USER' -SkuData $script:rsReal | Should -BeExactly '09/2023'
        Get-SkuRetiredMonth -Sku 'MEETING_ROOM' -SkuData $script:rsReal | Should -BeExactly '09/2022'
        Get-SkuRetiredMonth -Sku 'MTR_PREM' -SkuData $script:rsReal | Should -BeExactly '09/2022'
        Get-SkuRetiredMonth -Sku 'd365_marketing_user' | Should -BeExactly '09/2023' -Because 'no -SkuData: the module-scope catalogue, matched without case'
        foreach ($sku in @('SPE_E3', '', '   ', $null)) {
            $got = Get-SkuRetiredMonth -Sku $sku -SkuData $script:rsReal
            ($got -is [string]) | Should -BeTrue -Because "'$sku' answers a string"
            $got | Should -BeExactly ''
        }
        # A single-digit month keeps its leading zero (the pattern is MM, not M).
        $given = @{ RetiredSkus = [System.Collections.Generic.Dictionary[string, datetime]]::new([StringComparer]::OrdinalIgnoreCase) }
        $given.RetiredSkus['ZZ_JANUARY'] = [datetime]::new(2021, 1, 9)
        Get-SkuRetiredMonth -Sku 'ZZ_JANUARY' -SkuData $given | Should -BeExactly '01/2021'
    }

    It 'Get-SkuRetiredMonth prints the same text under any host culture: de-DE and fa-IR (the Persian calendar) read 09/2023 and 09/2022' {
        $date = [datetime]::new(2023, 9, 1)
        $before = [cultureinfo]::CurrentCulture
        try {
            foreach ($name in @('de-DE', 'fa-IR')) {
                [cultureinfo]::CurrentCulture = [cultureinfo]::GetCultureInfo($name)
                $date.ToString('MM/yyyy') | Should -Not -BeExactly '09/2023' -Because "non-vacuity: under $name a bare ToString('MM/yyyy') prints a different text, so the culture really is in effect"
                Get-SkuRetiredMonth -Sku 'D365_MARKETING_USER' -SkuData $script:rsReal | Should -BeExactly '09/2023' -Because $name
                Get-SkuRetiredMonth -Sku 'MEETING_ROOM' -SkuData $script:rsReal | Should -BeExactly '09/2022' -Because $name
            }
        } finally {
            [cultureinfo]::CurrentCulture = $before
        }
        [cultureinfo]::CurrentCulture.Name | Should -Be $before.Name
    }

    It 'both readers are exported' {
        (Get-Module Helpers).ExportedFunctions.ContainsKey('Get-SkuRetiredDate') | Should -BeTrue
        (Get-Module Helpers).ExportedFunctions.ContainsKey('Get-SkuRetiredMonth') | Should -BeTrue
    }
}

# ============================================================
# Lane B, B1 -- Read-GraphListComplete and Test-EvidenceEnumerationComplete (the shared evidence reader and the one predicate)
# ============================================================
Describe 'Read-GraphListComplete -- a Graph list read that says whether it read ALL of the list' {
    BeforeAll {
        # The mocks run in Helpers' module scope, where a $script: variable of this file is not what they see: the fixtures live in GLOBAL
        # variables with a unique prefix and are removed in AfterAll.
        function script:New-GlcError {
            # What the Graph SDK throws: an exception whose Response carries the status (none when -Status is 0, like a connection error).
            param([int]$Status = 0, [string]$Message = 'ZZCANARY-glc-message alice@contoso.com 11111111-2222-3333-4444-555555555555')
            $exception = [System.Exception]::new($Message)
            if ($Status -gt 0) { Add-Member -InputObject $exception -NotePropertyName Response -NotePropertyValue ([pscustomobject]@{ StatusCode = $Status }) }
            [System.Management.Automation.ErrorRecord]::new($exception, 'GlcTest', [System.Management.Automation.ErrorCategory]::NotSpecified, $null)
        }
        # Runs the reader with every stream merged into the output and returns the result (the one hashtable) and the console text apart.
        function script:Invoke-Glc {
            param([string]$Uri = 'v1.0/x/items', [int]$MaxPages = 0)
            if ($MaxPages -gt 0) { $all = @(Read-GraphListComplete -Uri $Uri -MaxPages $MaxPages *>&1) } else { $all = @(Read-GraphListComplete -Uri $Uri *>&1) }
            @{ Result = @($all | Where-Object { $_ -is [hashtable] })[0]; Console = @($all | Where-Object { $_ -isnot [hashtable] } | ForEach-Object { [string]$_ }) }
        }
        Mock Invoke-GraphWithRetry -ModuleName Helpers {
            $global:LoaGlcCalls.Add(@{ Method = [string]$Method; Uri = [string]$Uri })
            if ($global:LoaGlcGenerate) {
                # An endless list: page n links to page n + 1.
                $n = [int](([string]$Uri) -replace '^.*page=', '')
                return @{ value = @(@{ n = $n }); '@odata.nextLink' = "v1.0/x/items?page=$($n + 1)" }
            }
            if (-not $global:LoaGlcRoutes.ContainsKey([string]$Uri)) { throw "ZZ-glc-unrouted $Uri" }
            $route = $global:LoaGlcRoutes[[string]$Uri]
            if ($route -is [System.Management.Automation.ErrorRecord]) { throw $route }
            , $route
        }
        Mock Write-Log -ModuleName Helpers { $global:LoaGlcLog.Add(@{ Message = [string]$Message; Level = [string]$Level }) }
    }
    BeforeEach {
        $global:LoaGlcCalls = [System.Collections.Generic.List[object]]::new()
        $global:LoaGlcLog = [System.Collections.Generic.List[object]]::new()
        $global:LoaGlcRoutes = @{}
        $global:LoaGlcGenerate = $false
    }
    AfterAll {
        foreach ($name in 'LoaGlcCalls', 'LoaGlcLog', 'LoaGlcRoutes', 'LoaGlcGenerate') { Remove-Variable -Name $name -Scope Global -ErrorAction SilentlyContinue }
    }

    It 'reads a single page with an empty value as a complete, empty read with every field typed' {
        $global:LoaGlcRoutes['v1.0/x/items'] = @{ value = @() }
        $ran = Invoke-Glc
        $r = $ran.Result
        ($r -is [hashtable]) | Should -BeTrue
        @($r.Keys | Sort-Object) | Should -Be @('Complete', 'FailedPage', 'FailureReason', 'Items', 'Pages', 'Status')
        ($r.Complete -is [bool]) | Should -BeTrue; $r.Complete | Should -BeTrue
        ($r.FailureReason -is [string]) | Should -BeTrue; $r.FailureReason | Should -BeExactly ''
        $r.Status | Should -BeNullOrEmpty
        ($r.Pages -is [int]) | Should -BeTrue; $r.Pages | Should -Be 1
        ($r.FailedPage -is [int]) | Should -BeTrue; $r.FailedPage | Should -Be 0
        ($r.Items -is [System.Collections.Generic.List[object]]) | Should -BeTrue
        $r.Items.Count | Should -Be 0
        $global:LoaGlcCalls.Count | Should -Be 1
        $global:LoaGlcCalls[0].Method | Should -BeExactly 'GET'
        $global:LoaGlcCalls[0].Uri | Should -BeExactly 'v1.0/x/items'
        $ran.Console.Count | Should -Be 0 -Because 'a clean read prints nothing'
    }
    It 'follows @odata.nextLink verbatim across pages, keeps every item in page order and is complete on the last page' {
        $global:LoaGlcRoutes['v1.0/x/items'] = @{ value = @(@{ id = 'a' }, @{ id = 'b' }); '@odata.nextLink' = 'https://graph.microsoft.com/v1.0/x/items?$skiptoken=p2' }
        $global:LoaGlcRoutes['https://graph.microsoft.com/v1.0/x/items?$skiptoken=p2'] = @{ value = @(); '@odata.nextLink' = 'https://graph.microsoft.com/v1.0/x/items?$skiptoken=p3' }
        $global:LoaGlcRoutes['https://graph.microsoft.com/v1.0/x/items?$skiptoken=p3'] = @{ value = @(@{ id = 'c' }) }
        $r = (Invoke-Glc).Result
        $r.Complete | Should -BeTrue
        $r.FailureReason | Should -BeExactly ''
        $r.Pages | Should -Be 3
        $r.FailedPage | Should -Be 0
        @($r.Items | ForEach-Object { $_['id'] }) | Should -Be @('a', 'b', 'c')
        @($global:LoaGlcCalls | ForEach-Object { $_.Uri }) | Should -Be @('v1.0/x/items', 'https://graph.microsoft.com/v1.0/x/items?$skiptoken=p2', 'https://graph.microsoft.com/v1.0/x/items?$skiptoken=p3') -Because 'an empty middle page with a next link is not the end of the list'
    }
    It 'treats an empty or blank @odata.nextLink as the end of the list' -ForEach @(@{ Link = $null }, @{ Link = '' }, @{ Link = '   ' }) {
        $global:LoaGlcRoutes['v1.0/x/items'] = @{ value = @(@{ id = 'a' }); '@odata.nextLink' = $Link }
        $r = (Invoke-Glc).Result
        $r.Complete | Should -BeTrue
        $r.Pages | Should -Be 1
        $global:LoaGlcCalls.Count | Should -Be 1
    }

    It 'page 1 refused with 403 is MissingScope: Status 403, no items, nothing read, failed at page 1, never complete' {
        $global:LoaGlcRoutes['v1.0/x/items'] = New-GlcError -Status 403
        $r = (Invoke-Glc).Result
        ($r.Complete -is [bool]) | Should -BeTrue; $r.Complete | Should -BeFalse
        $r.FailureReason | Should -BeExactly 'MissingScope'
        ($r.Status -is [int]) | Should -BeTrue; $r.Status | Should -Be 403
        $r.Items.Count | Should -Be 0
        $r.Pages | Should -Be 0
        $r.FailedPage | Should -Be 1
        $global:LoaGlcCalls.Count | Should -Be 1 -Because 'nothing is retried or rethrown here'
    }
    It 'page 1 failing with status <Status> is Error, and the status is kept' -ForEach @(@{ Status = 400 }, @{ Status = 401 }, @{ Status = 404 }, @{ Status = 429 }, @{ Status = 500 }, @{ Status = 503 }) {
        $global:LoaGlcRoutes['v1.0/x/items'] = New-GlcError -Status $Status
        $r = (Invoke-Glc).Result
        $r.Complete | Should -BeFalse
        $r.FailureReason | Should -BeExactly 'Error'
        $r.Status | Should -Be $Status
        $r.Pages | Should -Be 0
        $r.FailedPage | Should -Be 1
    }
    It 'page 1 failing with no usable status (a plain exception, a response without a status, a status that is not a number: <Kind>) is Error with a null Status' -ForEach @(@{ Kind = 'plain' }, @{ Kind = 'noStatusCode' }, @{ Kind = 'textStatus' }) {
        if ($Kind -eq 'plain') { $global:LoaGlcRoutes['v1.0/x/items'] = New-GlcError } else {
            $exception = [System.Exception]::new('ZZCANARY-no-status')
            $response = [pscustomobject]@{ Other = 1 }
            if ($Kind -eq 'textStatus') { $response = [pscustomobject]@{ StatusCode = 'not a number' } }
            Add-Member -InputObject $exception -NotePropertyName Response -NotePropertyValue $response
            $global:LoaGlcRoutes['v1.0/x/items'] = [System.Management.Automation.ErrorRecord]::new($exception, 'GlcTest', [System.Management.Automation.ErrorCategory]::NotSpecified, $null)
        }
        $r = (Invoke-Glc).Result
        $r.FailureReason | Should -BeExactly 'Error'
        ($null -eq $r.Status) | Should -BeTrue -Because 'no status is $null, never 0'
        $r.Complete | Should -BeFalse
    }
    It 'a call that throws a bare string is Error with a null Status (the mock throws a string for an unrouted address)' {
        $r = (Invoke-Glc -Uri 'v1.0/x/unrouted').Result
        $r.FailureReason | Should -BeExactly 'Error'
        ($null -eq $r.Status) | Should -BeTrue
    }

    It 'a later page failing is PagingFailure whatever its status, with page 1 kept (status <Status>)' -ForEach @(@{ Status = 403 }, @{ Status = 500 }, @{ Status = 0 }) {
        $global:LoaGlcRoutes['v1.0/x/items'] = @{ value = @(@{ id = 'a' }, @{ id = 'b' }); '@odata.nextLink' = 'v1.0/x/items?p=2' }
        $global:LoaGlcRoutes['v1.0/x/items?p=2'] = New-GlcError -Status $Status
        $r = (Invoke-Glc).Result
        $r.Complete | Should -BeFalse
        $r.FailureReason | Should -BeExactly 'PagingFailure' -Because 'a 403 on page 2 is not a missing scope: page 1 was readable'
        if ($Status -gt 0) { $r.Status | Should -Be $Status } else { ($null -eq $r.Status) | Should -BeTrue }
        $r.Items.Count | Should -Be 2 -Because 'what page 1 returned is positive evidence and is kept'
        @($r.Items | ForEach-Object { $_['id'] }) | Should -Be @('a', 'b')
        $r.Pages | Should -Be 1
        $r.FailedPage | Should -Be 2
    }

    It 'page 1 that is <Name> is MalformedPage: not an empty page, nothing read' -ForEach @(
        @{ Name = 'null'; Page = $null }
        @{ Name = 'a page without a value key'; Page = @{ '@odata.context' = 'x' } }
        @{ Name = 'a page whose value is text'; Page = @{ value = 'text' } }
        @{ Name = 'a page whose value is a table'; Page = @{ value = @{ a = 1 } } }
        @{ Name = 'a page whose value is null'; Page = @{ value = $null } }
        @{ Name = 'a page whose value is a number'; Page = @{ value = 3 } }
        @{ Name = 'an array instead of a page'; Page = @(1, 2) }
        @{ Name = 'text instead of a page'; Page = 'not a page' }
    ) {
        $global:LoaGlcRoutes['v1.0/x/items'] = $Page
        $r = (Invoke-Glc).Result
        $r.Complete | Should -BeFalse
        $r.FailureReason | Should -BeExactly 'MalformedPage'
        ($null -eq $r.Status) | Should -BeTrue
        $r.Items.Count | Should -Be 0
        $r.Pages | Should -Be 0
        $r.FailedPage | Should -Be 1
    }
    It 'a malformed page 2 keeps page 1 and ends the read at page 2' {
        $global:LoaGlcRoutes['v1.0/x/items'] = @{ value = @(@{ id = 'a' }); '@odata.nextLink' = 'v1.0/x/items?p=2' }
        $global:LoaGlcRoutes['v1.0/x/items?p=2'] = @{ '@odata.context' = 'x' }
        $r = (Invoke-Glc).Result
        $r.FailureReason | Should -BeExactly 'MalformedPage'
        $r.Items.Count | Should -Be 1
        $r.Pages | Should -Be 1
        $r.FailedPage | Should -Be 2
        $global:LoaGlcCalls.Count | Should -Be 2
    }
    It 'keeps every item of a page as it is, a null one included: judging an item is the caller''s business' {
        $global:LoaGlcRoutes['v1.0/x/items'] = @{ value = @($null, @{ id = 'a' }, 'text') }
        $r = (Invoke-Glc).Result
        $r.Complete | Should -BeTrue
        $r.Items.Count | Should -Be 3
        ($null -eq $r.Items[0]) | Should -BeTrue
        $r.Items[1]['id'] | Should -BeExactly 'a'
        $r.Items[2] | Should -BeExactly 'text'
    }
    It 'accepts a list type other than an object array as the value (a typed list is a list)' {
        $typed = [System.Collections.Generic.List[object]]::new(); $typed.Add(@{ id = 'a' })
        $global:LoaGlcRoutes['v1.0/x/items'] = @{ value = $typed }
        $r = (Invoke-Glc).Result
        $r.Complete | Should -BeTrue
        $r.Items.Count | Should -Be 1
    }
    It 'accepts a page that is any kind of dictionary: an ordered one, a typed one with ordinal keys' {
        $ordered = [ordered]@{ value = @(@{ id = 'a' }); '@odata.nextLink' = 'v1.0/x/items?p=2' }
        $typed = [System.Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal)
        $typed['value'] = @(@{ id = 'b' })
        $global:LoaGlcRoutes['v1.0/x/items'] = $ordered
        $global:LoaGlcRoutes['v1.0/x/items?p=2'] = $typed
        $r = (Invoke-Glc).Result
        $r.Complete | Should -BeTrue
        $r.Pages | Should -Be 2
        @($r.Items | ForEach-Object { $_['id'] }) | Should -Be @('a', 'b')
    }
    It 'a typed page whose key differs only in case is not a page with a value: MalformedPage, not an exception' {
        $typed = [System.Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal)
        $typed['Value'] = @(@{ id = 'b' })
        $global:LoaGlcRoutes['v1.0/x/items'] = $typed
        $ran = Invoke-Glc
        $ran.Console.Count | Should -Be 0 -Because 'an exception inside the reader would surface here as an error record'
        $ran.Result.FailureReason | Should -BeExactly 'MalformedPage'
    }
    It 'an @odata.nextLink that is not text cannot be followed: MalformedPage after the page that carried it is kept' {
        $global:LoaGlcRoutes['v1.0/x/items'] = @{ value = @(@{ id = 'a' }); '@odata.nextLink' = 5 }
        $r = (Invoke-Glc).Result
        $r.Complete | Should -BeFalse
        $r.FailureReason | Should -BeExactly 'MalformedPage'
        $r.Items.Count | Should -Be 1
        $r.Pages | Should -Be 1
        $r.FailedPage | Should -Be 2
        $global:LoaGlcCalls.Count | Should -Be 1
    }

    It 'a next link that repeats itself ends the read as Partial without a third request' {
        $global:LoaGlcRoutes['v1.0/x/items'] = @{ value = @(@{ id = 'a' }); '@odata.nextLink' = 'v1.0/x/items?p=2' }
        $global:LoaGlcRoutes['v1.0/x/items?p=2'] = @{ value = @(@{ id = 'b' }); '@odata.nextLink' = 'v1.0/x/items?p=2' }
        $r = (Invoke-Glc).Result
        $r.Complete | Should -BeFalse
        $r.FailureReason | Should -BeExactly 'Partial'
        $r.Items.Count | Should -Be 2
        $r.Pages | Should -Be 2
        $r.FailedPage | Should -Be 3
        ($null -eq $r.Status) | Should -BeTrue
        $global:LoaGlcCalls.Count | Should -Be 2
    }
    It 'a next link that loops back to the first address is Partial too' {
        $global:LoaGlcRoutes['v1.0/x/items'] = @{ value = @(@{ id = 'a' }); '@odata.nextLink' = 'v1.0/x/items?p=2' }
        $global:LoaGlcRoutes['v1.0/x/items?p=2'] = @{ value = @(@{ id = 'b' }); '@odata.nextLink' = 'v1.0/x/items' }
        $r = (Invoke-Glc).Result
        $r.FailureReason | Should -BeExactly 'Partial'
        $r.Pages | Should -Be 2
        $global:LoaGlcCalls.Count | Should -Be 2
    }
    It 'stops at -MaxPages with Partial and keeps the pages read; a list that ends exactly at the cap is complete' {
        $global:LoaGlcRoutes['v1.0/x/items'] = @{ value = @(@{ id = 'a' }); '@odata.nextLink' = 'v1.0/x/items?p=2' }
        $global:LoaGlcRoutes['v1.0/x/items?p=2'] = @{ value = @(@{ id = 'b' }); '@odata.nextLink' = 'v1.0/x/items?p=3' }
        $global:LoaGlcRoutes['v1.0/x/items?p=3'] = @{ value = @(@{ id = 'c' }) }
        $capped = (Invoke-Glc -MaxPages 2).Result
        $capped.Complete | Should -BeFalse
        $capped.FailureReason | Should -BeExactly 'Partial'
        $capped.Pages | Should -Be 2
        $capped.FailedPage | Should -Be 3
        $capped.Items.Count | Should -Be 2
        $global:LoaGlcCalls.Count | Should -Be 2 -Because 'the third page is not requested'
        $global:LoaGlcCalls.Clear()
        $exact = (Invoke-Glc -MaxPages 3).Result
        $exact.Complete | Should -BeTrue -Because 'three pages under a cap of three is the whole list'
        $exact.Pages | Should -Be 3
        $exact.Items.Count | Should -Be 3
    }
    It 'defaults the page cap to a named constant of 1000: an endless list stops at page 1000 as Partial' {
        (& (Get-Module Helpers) { $script:GraphListMaxPages }) | Should -Be 1000
        $global:LoaGlcGenerate = $true
        $r = (Invoke-Glc -Uri 'v1.0/x/items?page=1').Result
        $r.Complete | Should -BeFalse
        $r.FailureReason | Should -BeExactly 'Partial'
        $r.Pages | Should -Be 1000
        $r.FailedPage | Should -Be 1001
        $r.Items.Count | Should -Be 1000
        $global:LoaGlcCalls.Count | Should -Be 1000
    }
    It 'refuses a -MaxPages below 1 before any request' -ForEach @(@{ Pages = 0 }, @{ Pages = -1 }) {
        { Read-GraphListComplete -Uri 'v1.0/x/items' -MaxPages $Pages } | Should -Throw -ExpectedMessage "*Cannot validate argument on parameter 'MaxPages'*"
        $global:LoaGlcCalls.Count | Should -Be 0
    }

    It 'logs a failure at WARN and prints nothing: the exception message reaches neither the console nor the log (page 1 and a later page)' -ForEach @(@{ Where = 'page 1' }, @{ Where = 'page 2' }) {
        $failure = New-GlcError -Status 500
        if ($Where -eq 'page 1') { $global:LoaGlcRoutes['v1.0/x/items'] = $failure } else {
            $global:LoaGlcRoutes['v1.0/x/items'] = @{ value = @(@{ id = 'a' }); '@odata.nextLink' = 'v1.0/x/items?p=2' }
            $global:LoaGlcRoutes['v1.0/x/items?p=2'] = $failure
        }
        $ran = Invoke-Glc
        $ran.Result.Complete | Should -BeFalse
        $ran.Console.Count | Should -Be 0 -Because 'Write-Host, Write-Warning, Write-Error and the other streams stay silent'
        ($ran.Console -join "`n") | Should -Not -Match 'ZZCANARY|contoso|11111111'
        $global:LoaGlcLog.Count | Should -Be 1
        $global:LoaGlcLog[0].Level | Should -BeExactly 'WARN'
        $global:LoaGlcLog[0].Message | Should -Not -Match 'ZZCANARY|contoso|11111111' -Because 'the message can carry a tenant, a person or a request id'
        $global:LoaGlcLog[0].Message | Should -Match 'MissingScope|Error|PagingFailure' -Because 'the log line names the reason'
    }
    It 'a clean read writes no log line' {
        $global:LoaGlcRoutes['v1.0/x/items'] = @{ value = @(@{ id = 'a' }) }
        (Invoke-Glc).Result.Complete | Should -BeTrue -Because 'non-vacuity: the read ran and completed'
        $global:LoaGlcLog.Count | Should -Be 0
    }

    It 'asks Invoke-GraphWithRetry for every page and never calls Invoke-MgGraphRequest or Set-MgRequestContext' {
        $function = (Get-Command Read-GraphListComplete -Module Helpers).ScriptBlock.Ast
        $names = @($function.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] }, $true) | ForEach-Object { $_.GetCommandName() } | Where-Object { $_ })
        $names | Should -Contain 'Invoke-GraphWithRetry'
        $names | Should -Not -Contain 'Invoke-MgGraphRequest'
        $names | Should -Not -Contain 'Set-MgRequestContext'
        $call = @($function.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Invoke-GraphWithRetry' }, $true))
        $call.Count | Should -Be 1
        $call[0].Extent.Text | Should -Match '-Method GET'
    }
    It 'is exported by Helpers' {
        (Get-Module Helpers).ExportedFunctions.ContainsKey('Read-GraphListComplete') | Should -BeTrue
    }
}

Describe 'Test-EvidenceEnumerationComplete -- the one predicate that says an evidence list was enumerated completely' {
    It 'is a real $true for a loaded, complete dictionary whose failure reason is empty or null (<Name>)' -ForEach @(
        @{ Name = 'an empty-text reason'; Evidence = @{ Loaded = $true; Complete = $true; FailureReason = '' } }
        @{ Name = 'a null reason'; Evidence = @{ Loaded = $true; Complete = $true; FailureReason = $null } }
        @{ Name = 'the whole collector shape, a zero policy count among it'; Evidence = @{ Family = 'IntuneAppProtection'; Loaded = $true; Complete = $true; FailureReason = ''; PolicyCount = 0; UnreadSources = [string[]]@() } }
        @{ Name = 'an ordered dictionary'; Evidence = [ordered]@{ Loaded = $true; Complete = $true; FailureReason = '' } }
        @{ Name = 'a typed dictionary'; Evidence = ([System.Collections.Generic.Dictionary[string, object]]::new()) }
    ) {
        if ($Name -eq 'a typed dictionary') { $Evidence['Loaded'] = $true; $Evidence['Complete'] = $true; $Evidence['FailureReason'] = '' }
        $answer = Test-EvidenceEnumerationComplete -Evidence $Evidence
        ($answer -is [bool]) | Should -BeTrue -Because 'a real boolean, never $null or a truthy object'
        $answer | Should -BeTrue
    }
    It 'is a real $false for <Name>' -ForEach @(
        @{ Name = 'null'; Evidence = $null }
        @{ Name = 'text'; Evidence = 'True' }
        @{ Name = 'a boolean'; Evidence = $true }
        @{ Name = 'an array holding a good dictionary'; Evidence = @(@{ Loaded = $true; Complete = $true; FailureReason = '' }) }
        @{ Name = 'an object (not a dictionary) with the right properties'; Evidence = ([pscustomobject]@{ Loaded = $true; Complete = $true; FailureReason = '' }) }
        @{ Name = 'an empty dictionary'; Evidence = @{} }
        @{ Name = 'Loaded as the text True'; Evidence = @{ Loaded = 'True'; Complete = $true; FailureReason = '' } }
        @{ Name = 'Complete as the text True'; Evidence = @{ Loaded = $true; Complete = 'True'; FailureReason = '' } }
        @{ Name = 'Loaded as the number 1'; Evidence = @{ Loaded = 1; Complete = $true; FailureReason = '' } }
        @{ Name = 'Complete as the number 1'; Evidence = @{ Loaded = $true; Complete = 1; FailureReason = '' } }
        @{ Name = 'Loaded $false'; Evidence = @{ Loaded = $false; Complete = $true; FailureReason = '' } }
        @{ Name = 'Loaded $null'; Evidence = @{ Loaded = $null; Complete = $true; FailureReason = '' } }
        @{ Name = 'Complete $false'; Evidence = @{ Loaded = $true; Complete = $false; FailureReason = '' } }
        @{ Name = 'Complete $null'; Evidence = @{ Loaded = $true; Complete = $null; FailureReason = '' } }
        @{ Name = 'a missing Loaded key'; Evidence = @{ Complete = $true; FailureReason = '' } }
        @{ Name = 'a missing Complete key'; Evidence = @{ Loaded = $true; FailureReason = '' } }
        @{ Name = 'a missing FailureReason key'; Evidence = @{ Loaded = $true; Complete = $true } }
        @{ Name = 'a failure reason'; Evidence = @{ Loaded = $true; Complete = $true; FailureReason = 'MissingScope' } }
        @{ Name = 'a blank-but-not-empty failure reason'; Evidence = @{ Loaded = $true; Complete = $true; FailureReason = ' ' } }
        @{ Name = 'a failure reason of 0 (0 -eq the empty text is true in PowerShell)'; Evidence = @{ Loaded = $true; Complete = $true; FailureReason = 0 } }
        @{ Name = 'a failure reason of $false'; Evidence = @{ Loaded = $true; Complete = $true; FailureReason = $false } }
        @{ Name = 'an empty array as the failure reason'; Evidence = @{ Loaded = $true; Complete = $true; FailureReason = @() } }
        @{ Name = 'a zero policy count with Complete $false (a zero count never substitutes for completeness)'; Evidence = @{ Loaded = $true; Complete = $false; FailureReason = 'MissingScope'; PolicyCount = 0 } }
        @{ Name = 'a zero policy count and no Complete key'; Evidence = @{ Loaded = $true; FailureReason = ''; PolicyCount = 0 } }
        @{ Name = 'a positive policy count with Complete $false'; Evidence = @{ Loaded = $true; Complete = $false; FailureReason = 'PagingFailure'; PolicyCount = 4 } }
        @{ Name = 'the not-run default'; Evidence = @{ Family = 'IntuneAppProtection'; Loaded = $false; Complete = $false; FailureReason = 'NotRun'; PolicyCount = 0 } }
        @{ Name = 'a dictionary with other key types'; Evidence = ([System.Collections.Generic.Dictionary[int, string]]::new()) }
    ) {
        $answer = Test-EvidenceEnumerationComplete -Evidence $Evidence
        ($answer -is [bool]) | Should -BeTrue -Because 'a real boolean, never $null'
        $answer | Should -BeFalse
    }
    It 'answers false when called with no evidence at all' {
        $answer = Test-EvidenceEnumerationComplete
        ($answer -is [bool]) | Should -BeTrue
        $answer | Should -BeFalse
    }
    It 'never reads a count: no policy count is named in its source, so a zero cannot stand in for completeness' {
        $function = (Get-Command Test-EvidenceEnumerationComplete -Module Helpers).ScriptBlock.Ast
        $function.Extent.Text | Should -Not -MatchExactly 'PolicyCount|\.Count\b|Count\s*-'
    }
    It 'is exported by Helpers' {
        (Get-Module Helpers).ExportedFunctions.ContainsKey('Test-EvidenceEnumerationComplete') | Should -BeTrue
    }
}

# =====================================================================================================================================
# Lane B, B2 (2026-11-03): the Intune app-protection evidence reaches the assessments. The readers, in the order a scenario calls them:
#   Get-IntuneAppProtectionState  -- NOT RUN / UNKNOWN / ABSENT / PRESENT, and for PRESENT whom the policies reach (the account's scope)
#   Get-IntuneAppProtectionLeg    -- what a downgrade of the held licence takes away from this account, and what keeping it costs
#   Get-IntuneAppProtectionSentence -- the ONE wording source for every sentence about it (260, 225, and 255 through the finding)
#   Get-IntuneDependencyFinding   -- 255's Intune sentence, which folds the state in once the collector has run
# A reader decides "completely enumerated" ONLY through Test-EvidenceEnumerationComplete: an empty list is an absence only when every
# page was read, and a count of zero is never consulted before that question is answered. NOT RUN (no key, not a dictionary, Loaded not a
# real $true) is today's behaviour, byte for byte.
# =====================================================================================================================================
Describe 'Get-IntuneAppProtectionState -- NOT RUN, UNKNOWN, ABSENT and PRESENT, decided only through the one predicate' {
    BeforeAll {
        # The evidence a collector run returns (Lane B, B1 contract), by shape. Lower-case UPNs, as the collector stores them.
        function script:New-B2hEvidence {
            param([Parameter(Mandatory)][string]$Shape)
            $ci = [StringComparer]::OrdinalIgnoreCase
            $ev = @{
                Family = 'IntuneAppProtection'; Loaded = $true; Complete = $true; FailureReason = ''; UnreadSources = [string[]]@()
                PolicyCount = 1; TypeCounts = @{}; UnsupportedTypes = [string[]]@(); ScopeComplete = $true
                AllUsersPolicyExclusions = [System.Collections.Generic.List[System.Collections.Generic.HashSet[string]]]::new()
                CoveredUpns = [System.Collections.Generic.HashSet[string]]::new($ci)
                PossiblyCoveredUpns = [System.Collections.Generic.HashSet[string]]::new($ci)
                UnresolvedUpns = [System.Collections.Generic.HashSet[string]]::new($ci)
                UnresolvedAllExcept = [System.Collections.Generic.List[System.Collections.Generic.HashSet[string]]]::new()
                RegistrationsRead = $true
            }
            switch ($Shape) {
                'Absent'     { $ev.PolicyCount = 0 }
                'Covered'    { [void]$ev.CoveredUpns.Add('testuser@contoso.com') }
                'NotCovered' { $ev.PolicyCount = 2; [void]$ev.CoveredUpns.Add('someone.else@contoso.com') }
                'Possible'   { [void]$ev.PossiblyCoveredUpns.Add('testuser@contoso.com') }
                # An unfinished read that left a policy's reach open for everybody (an entry that knows no exclusion).
                'Unresolved' { $ev.ScopeComplete = $false; $ev.UnresolvedAllExcept.Add([System.Collections.Generic.HashSet[string]]::new($ci)) }
                # An unfinished read that left nothing open for this account: ScopeComplete is false and both new keys are present and empty.
                'PartialRead' { $ev.ScopeComplete = $false; [void]$ev.CoveredUpns.Add('someone.else@contoso.com') }
                'AllUsers'   { $ev.AllUsersPolicyExclusions.Add([System.Collections.Generic.HashSet[string]]::new($ci)) }
                'AllUsersExcluded' {
                    $excluded = [System.Collections.Generic.HashSet[string]]::new($ci)
                    [void]$excluded.Add('testuser@contoso.com')
                    $ev.AllUsersPolicyExclusions.Add($excluded)
                }
                default { throw "unknown evidence shape $Shape" }
            }
            return $ev
        }
        # A case is plain data (a shape, key overrides, keys to drop, named edits, and what the tenant holds); it is built into a tenant here, in the run phase.
        function script:New-B2hTenant {
            param([string]$Shape = 'Absent', [hashtable]$Set = @{}, [string[]]$Remove = @(), [string[]]$Do = @(), [string]$Kind = 'dictionary')
            $ev = New-B2hEvidence $Shape
            foreach ($key in @($Set.Keys)) { $ev[$key] = $Set[$key] }
            foreach ($key in $Remove) { $ev.Remove($key) }
            foreach ($op in $Do) {
                switch ($op) {
                    'AllUsersOpen' { $ev.AllUsersPolicyExclusions.Add([System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)) }
                    'PossibleSelf' { [void]$ev.PossiblyCoveredUpns.Add('testuser@contoso.com') }
                    'CoveredSelf'  { [void]$ev.CoveredUpns.Add('testuser@contoso.com') }
                    'ExcludeOther' { [void]$ev.AllUsersPolicyExclusions[0].Add('someone.else@contoso.com') }
                    'NullEntry'    { $ev.AllUsersPolicyExclusions = @($null) }
                    # The per-account evidence of an unfinished read (owner 2026-11-07).
                    'OpenAll'      { $ev.UnresolvedAllExcept.Add([System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)) }
                    'OpenExceptSelf' { $entry = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase); [void]$entry.Add('testuser@contoso.com'); $ev.UnresolvedAllExcept.Add($entry) }
                    'OpenExceptOther' { $entry = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase); [void]$entry.Add('someone.else@contoso.com'); $ev.UnresolvedAllExcept.Add($entry) }
                    'NamedSelf'    { [void]$ev.UnresolvedUpns.Add('testuser@contoso.com') }
                    'NamedOther'   { [void]$ev.UnresolvedUpns.Add('someone.else@contoso.com') }
                    'NullOpenEntry' { $ev.UnresolvedAllExcept = @($null) }
                    # A filtered all-users policy (PossibleAllUsersExclusions): the key is absent from the base evidence, an older evidence object's shape.
                    'PossibleAllEmpty' { if (-not $ev.ContainsKey('PossibleAllUsersExclusions')) { $ev.PossibleAllUsersExclusions = [System.Collections.Generic.List[System.Collections.Generic.HashSet[string]]]::new() }; $ev.PossibleAllUsersExclusions.Add([System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)) }
                    'PossibleAllOther' { if (-not $ev.ContainsKey('PossibleAllUsersExclusions')) { $ev.PossibleAllUsersExclusions = [System.Collections.Generic.List[System.Collections.Generic.HashSet[string]]]::new() }; $entry = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase); [void]$entry.Add('someone.else@contoso.com'); $ev.PossibleAllUsersExclusions.Add($entry) }
                    'PossibleAllSelf' { if (-not $ev.ContainsKey('PossibleAllUsersExclusions')) { $ev.PossibleAllUsersExclusions = [System.Collections.Generic.List[System.Collections.Generic.HashSet[string]]]::new() }; $entry = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase); [void]$entry.Add('testuser@contoso.com'); $ev.PossibleAllUsersExclusions.Add($entry) }
                    'PossibleAllNullEntry' { $ev.PossibleAllUsersExclusions = @($null) }
                    default { throw "unknown edit $op" }
                }
            }
            switch ($Kind) {
                'dictionary' { return @{ IntuneAppProtection = $ev } }
                'none'       { return @{} }
                'null'       { return @{ IntuneAppProtection = $null } }
                'text'       { return @{ IntuneAppProtection = 'True' } }
                'object'     { return @{ IntuneAppProtection = [pscustomobject]@{ Loaded = $true; Complete = $true; FailureReason = ''; PolicyCount = 0 } } }
                'array'      { return @{ IntuneAppProtection = @($ev) } }
                'nottenant'  { return 'not a tenant' }
                'nulltenant' { return $null }
                default { throw "unknown tenant kind $Kind" }
            }
        }
        $script:b2hCtx = [pscustomobject]@{ UPN = 'testuser@contoso.com' }
    }

    It 'reads NOT RUN, with no scope and no count, for <Name> (today''s behaviour: every figure and sentence as before the collector existed)' -ForEach @(
        @{ Name = 'a tenant with no IntuneAppProtection key'; Case = @{ Kind = 'none' } }
        @{ Name = 'the key set to $null'; Case = @{ Kind = 'null' } }
        @{ Name = 'the key set to text'; Case = @{ Kind = 'text' } }
        @{ Name = 'the key set to an object that is not a dictionary'; Case = @{ Kind = 'object' } }
        @{ Name = 'the key set to an array holding a good dictionary'; Case = @{ Kind = 'array' } }
        @{ Name = 'Loaded as the text True'; Case = @{ Set = @{ Loaded = 'True' } } }
        @{ Name = 'Loaded as the number 1'; Case = @{ Set = @{ Loaded = 1 } } }
        @{ Name = 'Loaded $false'; Case = @{ Set = @{ Loaded = $false } } }
        @{ Name = 'Loaded $null'; Case = @{ Set = @{ Loaded = $null } } }
        @{ Name = 'a missing Loaded key'; Case = @{ Remove = @('Loaded') } }
        @{ Name = 'the orchestrator''s not-run default'; Case = @{ Set = @{ Loaded = $false; Complete = $false; FailureReason = 'NotRun'; PolicyCount = 0 } } }
        @{ Name = 'a tenant that is not a dictionary (text)'; Case = @{ Kind = 'nottenant' } }
        @{ Name = 'a null tenant'; Case = @{ Kind = 'nulltenant' } }
    ) {
        $s = Get-IntuneAppProtectionState -Ctx $script:b2hCtx -Tenant (New-B2hTenant @Case)
        $s.State | Should -BeExactly 'NotRun'
        $s.Scope | Should -BeExactly ''
        $s.PolicyCount | Should -BeOfType ([int])
        $s.PolicyCount | Should -Be 0
        $s.FailureReason | Should -BeExactly 'NotRun'
    }

    It 'reads UNKNOWN, never ABSENT and never PRESENT, whenever the enumeration was not complete: <Name>' -ForEach @(
        @{ Name = 'missing consent, no policies seen'; Case = @{ Set = @{ Complete = $false; FailureReason = 'MissingScope' } }; Reason = 'MissingScope'; Count = 0 }
        @{ Name = 'a page that failed after three policies were seen (a lower bound is not a list)'; Case = @{ Shape = 'Covered'; Set = @{ Complete = $false; FailureReason = 'PagingFailure'; PolicyCount = 3 } }; Reason = 'PagingFailure'; Count = 3 }
        @{ Name = 'a zero count with Complete $false (a zero never stands in for completeness)'; Case = @{ Set = @{ Complete = $false; FailureReason = 'Partial' } }; Reason = 'Partial'; Count = 0 }
        @{ Name = 'Complete as the text True'; Case = @{ Set = @{ Complete = 'True' } }; Reason = 'Unknown'; Count = 0 }
        @{ Name = 'Complete $true with a failure reason'; Case = @{ Set = @{ FailureReason = 'UnsupportedType' } }; Reason = 'UnsupportedType'; Count = 0 }
        @{ Name = 'a missing Complete key'; Case = @{ Remove = @('Complete') }; Reason = 'Unknown'; Count = 0 }
        @{ Name = 'a missing FailureReason key'; Case = @{ Remove = @('FailureReason') }; Reason = 'Unknown'; Count = 0 }
        @{ Name = 'a failure reason of 0'; Case = @{ Set = @{ FailureReason = 0 } }; Reason = 'Unknown'; Count = 0 }
    ) {
        $s = Get-IntuneAppProtectionState -Ctx $script:b2hCtx -Tenant (New-B2hTenant @Case)
        $s.State | Should -BeExactly 'Unknown'
        $s.Scope | Should -BeExactly ''
        $s.FailureReason | Should -BeExactly $Reason
        $s.PolicyCount | Should -BeOfType ([int])
        $s.PolicyCount | Should -Be $Count
    }

    It 'carries the unread sources of an UNKNOWN read, as strings' {
        $tenant = New-B2hTenant -Set @{ Complete = $false; FailureReason = 'MissingScope'; UnreadSources = [string[]]@('managedAppPolicies', 'windowsManagedAppProtections') }
        $s = Get-IntuneAppProtectionState -Ctx $script:b2hCtx -Tenant $tenant
        (@($s.UnreadSources) -join '|') | Should -BeExactly 'managedAppPolicies|windowsManagedAppProtections'
    }

    It 'reads ABSENT only for a complete read of zero policies, and says so with no scope' {
        $s = Get-IntuneAppProtectionState -Ctx $script:b2hCtx -Tenant (New-B2hTenant)
        $s.State | Should -BeExactly 'Absent'
        $s.Scope | Should -BeExactly ''
        $s.PolicyCount | Should -BeOfType ([int])
        $s.PolicyCount | Should -Be 0
        $s.FailureReason | Should -BeExactly ''
        # a null failure reason is as good as the empty text, as the predicate reads it
        (Get-IntuneAppProtectionState -Ctx $script:b2hCtx -Tenant (New-B2hTenant -Set @{ FailureReason = $null })).State | Should -BeExactly 'Absent'
    }

    It 'reads a COMPLETE read whose policy count cannot be read as UNKNOWN, never as zero policies: <Name> ([int]$null and [int]'''' are both 0)' -ForEach @(
        @{ Name = 'a missing PolicyCount'; Case = @{ Shape = 'Covered'; Remove = @('PolicyCount') } }
        @{ Name = 'a null PolicyCount'; Case = @{ Shape = 'Covered'; Set = @{ PolicyCount = $null } } }
        @{ Name = 'an empty-text PolicyCount'; Case = @{ Shape = 'Covered'; Set = @{ PolicyCount = '' } } }
        @{ Name = 'the text 3'; Case = @{ Shape = 'Covered'; Set = @{ PolicyCount = '3' } } }
        @{ Name = 'a negative count'; Case = @{ Shape = 'Covered'; Set = @{ PolicyCount = -1 } } }
        @{ Name = 'a fraction'; Case = @{ Shape = 'Covered'; Set = @{ PolicyCount = 2.5 } } }
    ) {
        $s = Get-IntuneAppProtectionState -Ctx $script:b2hCtx -Tenant (New-B2hTenant @Case)
        $s.State | Should -BeExactly 'Unknown'
        $s.Scope | Should -BeExactly ''
    }

    It 'reads PRESENT for a complete read of at least one policy, and the count is the collector''s' {
        $s = Get-IntuneAppProtectionState -Ctx $script:b2hCtx -Tenant (New-B2hTenant -Shape 'Covered' -Set @{ PolicyCount = 7 })
        $s.State | Should -BeExactly 'Present'
        $s.PolicyCount | Should -BeOfType ([int])
        $s.PolicyCount | Should -Be 7
        $s.FailureReason | Should -BeExactly ''
    }

    It 'places the account for PRESENT evidence: <Name> -> <Scope>' -ForEach @(
        @{ Name = 'the account is in CoveredUpns'; Case = @{ Shape = 'Covered' }; Scope = 'Covered' }
        @{ Name = 'an all-users policy that excludes nobody'; Case = @{ Shape = 'AllUsers' }; Scope = 'Covered' }
        @{ Name = 'an all-users policy that excludes THIS account, scope fully read'; Case = @{ Shape = 'AllUsersExcluded' }; Scope = 'NotCovered' }
        @{ Name = 'an all-users policy that excludes THIS account, scope not fully read, and a policy left open for everybody'; Case = @{ Shape = 'AllUsersExcluded'; Set = @{ ScopeComplete = $false }; Do = @('OpenAll') }; Scope = 'Unresolved' }
        @{ Name = 'two all-users policies, one excluding the account and one not (ANY entry that does not contain it)'; Case = @{ Shape = 'AllUsersExcluded'; Do = @('AllUsersOpen') }; Scope = 'Covered' }
        @{ Name = 'an all-users policy that excludes only somebody else'; Case = @{ Shape = 'AllUsers'; Do = @('ExcludeOther') }; Scope = 'Covered' }
        @{ Name = 'the account is only in PossiblyCoveredUpns (a filtered assignment)'; Case = @{ Shape = 'Possible' }; Scope = 'PossiblyCovered' }
        @{ Name = 'the account is in both CoveredUpns and PossiblyCoveredUpns (certain wins)'; Case = @{ Shape = 'Covered'; Do = @('PossibleSelf') }; Scope = 'Covered' }
        @{ Name = 'excluded from an all-users policy but possibly covered by a filtered one'; Case = @{ Shape = 'AllUsersExcluded'; Do = @('PossibleSelf') }; Scope = 'PossiblyCovered' }
        @{ Name = 'nobody listed and every assignment read'; Case = @{ Shape = 'NotCovered' }; Scope = 'NotCovered' }
        @{ Name = 'nobody listed and the scope not fully read'; Case = @{ Shape = 'Unresolved' }; Scope = 'Unresolved' }
        @{ Name = 'ScopeComplete as the text True (not a real boolean)'; Case = @{ Shape = 'NotCovered'; Set = @{ ScopeComplete = 'True' } }; Scope = 'Unresolved' }
        @{ Name = 'ScopeComplete missing'; Case = @{ Shape = 'NotCovered'; Remove = @('ScopeComplete') }; Scope = 'Unresolved' }
        @{ Name = 'CoveredUpns missing (the list that says NOT covered cannot be read)'; Case = @{ Shape = 'NotCovered'; Remove = @('CoveredUpns') }; Scope = 'Unresolved' }
        @{ Name = 'PossiblyCoveredUpns null'; Case = @{ Shape = 'NotCovered'; Set = @{ PossiblyCoveredUpns = $null } }; Scope = 'Unresolved' }
        @{ Name = 'CoveredUpns as text'; Case = @{ Shape = 'NotCovered'; Set = @{ CoveredUpns = 'testuser@contoso.com' } }; Scope = 'Unresolved' }
        @{ Name = 'CoveredUpns as a dictionary where a set belongs (not read as a set of UPNs)'; Case = @{ Shape = 'NotCovered'; Set = @{ CoveredUpns = @{ 'testuser@contoso.com' = $true } } }; Scope = 'Unresolved' }
        @{ Name = 'AllUsersPolicyExclusions missing'; Case = @{ Shape = 'NotCovered'; Remove = @('AllUsersPolicyExclusions') }; Scope = 'Unresolved' }
        @{ Name = 'an all-users entry that cannot be read'; Case = @{ Shape = 'NotCovered'; Do = @('NullEntry') }; Scope = 'Unresolved' }
        # Owner 2026-11-07, PER ACCOUNT: an unfinished read leaves THIS account open only when the evidence says so.
        @{ Name = 'RULE 2: the read did not finish (ScopeComplete false) but nothing it left open reaches this account'; Case = @{ Shape = 'PartialRead' }; Scope = 'NotCovered' }
        @{ Name = 'RULE 2: an open policy that is KNOWN not to reach this account (the entry names it) and no other'; Case = @{ Shape = 'PartialRead'; Do = @('OpenExceptSelf') }; Scope = 'NotCovered' }
        @{ Name = 'an open policy whose known exclusions name only somebody else'; Case = @{ Shape = 'PartialRead'; Do = @('OpenExceptOther') }; Scope = 'Unresolved' }
        @{ Name = 'two open policies, one known not to reach the account and one that knows nothing (ANY entry that does not name it)'; Case = @{ Shape = 'PartialRead'; Do = @('OpenExceptSelf', 'OpenAll') }; Scope = 'Unresolved' }
        @{ Name = 'two open policies that both exclude the account'; Case = @{ Shape = 'PartialRead'; Do = @('OpenExceptSelf', 'OpenExceptSelf') }; Scope = 'NotCovered' }
        @{ Name = 'the account is NAMED by an unfinished read (UnresolvedUpns)'; Case = @{ Shape = 'PartialRead'; Do = @('NamedSelf') }; Scope = 'Unresolved' }
        @{ Name = 'somebody else is named by an unfinished read (rule 2: an unrelated incomplete read changes nothing for this account)'; Case = @{ Shape = 'PartialRead'; Do = @('NamedOther') }; Scope = 'NotCovered' }
        @{ Name = 'an open-policy entry that cannot be read (a null)'; Case = @{ Shape = 'PartialRead'; Do = @('NullOpenEntry') }; Scope = 'Unresolved' }
        @{ Name = 'RULE 3: Covered by CoveredUpns beside a policy left open for everybody (positive evidence stays established)'; Case = @{ Shape = 'Covered'; Set = @{ ScopeComplete = $false }; Do = @('OpenAll') }; Scope = 'Covered' }
        @{ Name = 'RULE 3: Covered by an all-users policy beside a policy left open for everybody and the account named'; Case = @{ Shape = 'AllUsers'; Set = @{ ScopeComplete = $false }; Do = @('OpenAll', 'NamedSelf') }; Scope = 'Covered' }
        @{ Name = 'RULE 1 before RULE 4: a filtered assignment beside a policy an unfinished read left open for everybody is Unresolved (the open read could make it covered for certain)'; Case = @{ Shape = 'Possible'; Set = @{ ScopeComplete = $false }; Do = @('OpenAll') }; Scope = 'Unresolved' }
        @{ Name = 'RULE 1 before RULE 4: a filtered assignment of an account an unfinished read NAMED is Unresolved'; Case = @{ Shape = 'Possible'; Set = @{ ScopeComplete = $false }; Do = @('NamedSelf') }; Scope = 'Unresolved' }
        @{ Name = 'RULE 4: a filtered assignment beside an open policy that does not concern the account stays PossiblyCovered'; Case = @{ Shape = 'Possible'; Set = @{ ScopeComplete = $false }; Do = @('OpenExceptSelf') }; Scope = 'PossiblyCovered' }
        @{ Name = 'RULE 4: a filtered assignment on a partial read that leaves nothing open stays PossiblyCovered'; Case = @{ Shape = 'Possible'; Set = @{ ScopeComplete = $false } }; Scope = 'PossiblyCovered' }
        @{ Name = 'UnresolvedUpns missing on a partial read (an older evidence object: fail closed)'; Case = @{ Shape = 'PartialRead'; Remove = @('UnresolvedUpns') }; Scope = 'Unresolved' }
        @{ Name = 'UnresolvedAllExcept missing on a partial read (an older evidence object: fail closed)'; Case = @{ Shape = 'PartialRead'; Remove = @('UnresolvedAllExcept') }; Scope = 'Unresolved' }
        @{ Name = 'UnresolvedUpns null on a partial read'; Case = @{ Shape = 'PartialRead'; Set = @{ UnresolvedUpns = $null } }; Scope = 'Unresolved' }
        @{ Name = 'UnresolvedAllExcept as text on a partial read'; Case = @{ Shape = 'PartialRead'; Set = @{ UnresolvedAllExcept = 'x' } }; Scope = 'Unresolved' }
        @{ Name = 'UnresolvedAllExcept as a dictionary where a list belongs'; Case = @{ Shape = 'PartialRead'; Set = @{ UnresolvedAllExcept = @{ a = 1 } } }; Scope = 'Unresolved' }
        @{ Name = 'a partial read with the scope flag missing is not trusted to have listed everything it left open'; Case = @{ Shape = 'PartialRead'; Remove = @('ScopeComplete') }; Scope = 'Unresolved' }
        @{ Name = 'ScopeComplete true: the new keys are not read (a complete scope has nothing left open)'; Case = @{ Shape = 'NotCovered'; Remove = @('UnresolvedUpns', 'UnresolvedAllExcept') }; Scope = 'NotCovered' }
        # A filtered all-users policy (PossibleAllUsersExclusions): possible coverage for every account its exclusions do not name.
        @{ Name = 'PossibleAllUsersExclusions: an entry that excludes nobody, complete scope'; Case = @{ Shape = 'NotCovered'; Do = @('PossibleAllEmpty') }; Scope = 'PossiblyCovered' }
        @{ Name = 'PossibleAllUsersExclusions: an entry that names only somebody else, complete scope'; Case = @{ Shape = 'NotCovered'; Do = @('PossibleAllOther') }; Scope = 'PossiblyCovered' }
        @{ Name = 'PossibleAllUsersExclusions: the only entry names THIS account, complete scope'; Case = @{ Shape = 'NotCovered'; Do = @('PossibleAllSelf') }; Scope = 'NotCovered' }
        @{ Name = 'PossibleAllUsersExclusions: two entries, one naming the account and one not (ANY entry that does not name it)'; Case = @{ Shape = 'NotCovered'; Do = @('PossibleAllSelf', 'PossibleAllOther') }; Scope = 'PossiblyCovered' }
        @{ Name = 'PossibleAllUsersExclusions: an empty list (nothing filtered)'; Case = @{ Shape = 'NotCovered'; Set = @{ PossibleAllUsersExclusions = [System.Collections.Generic.List[System.Collections.Generic.HashSet[string]]]::new() } }; Scope = 'NotCovered' }
        @{ Name = 'PossibleAllUsersExclusions MISSING reads as an empty list (an older evidence object has no filtered all-users policy to name): complete scope'; Case = @{ Shape = 'NotCovered'; Remove = @('PossibleAllUsersExclusions') }; Scope = 'NotCovered' }
        @{ Name = 'PossibleAllUsersExclusions MISSING on a partial read that leaves nothing open'; Case = @{ Shape = 'PartialRead'; Remove = @('PossibleAllUsersExclusions') }; Scope = 'NotCovered' }
        @{ Name = 'PossibleAllUsersExclusions null: possible coverage unknown, complete scope, never NotCovered'; Case = @{ Shape = 'NotCovered'; Set = @{ PossibleAllUsersExclusions = $null } }; Scope = 'Unresolved' }
        @{ Name = 'PossibleAllUsersExclusions as text'; Case = @{ Shape = 'NotCovered'; Set = @{ PossibleAllUsersExclusions = 'testuser@contoso.com' } }; Scope = 'Unresolved' }
        @{ Name = 'PossibleAllUsersExclusions as a dictionary where a list belongs'; Case = @{ Shape = 'NotCovered'; Set = @{ PossibleAllUsersExclusions = @{ 'testuser@contoso.com' = $true } } }; Scope = 'Unresolved' }
        @{ Name = 'PossibleAllUsersExclusions holding a null entry'; Case = @{ Shape = 'NotCovered'; Do = @('PossibleAllNullEntry') }; Scope = 'Unresolved' }
        @{ Name = 'PossibleAllUsersExclusions holding a text entry'; Case = @{ Shape = 'NotCovered'; Set = @{ PossibleAllUsersExclusions = @('testuser@contoso.com') } }; Scope = 'Unresolved' }
        @{ Name = 'PossibleAllUsersExclusions: Covered still wins beside it (CoveredUpns)'; Case = @{ Shape = 'Covered'; Do = @('PossibleAllOther') }; Scope = 'Covered' }
        @{ Name = 'PossibleAllUsersExclusions: Covered still wins beside it (an unfiltered all-users policy)'; Case = @{ Shape = 'AllUsers'; Do = @('PossibleAllOther') }; Scope = 'Covered' }
        @{ Name = 'PossibleAllUsersExclusions: Covered beside an unreadable value'; Case = @{ Shape = 'Covered'; Set = @{ PossibleAllUsersExclusions = $null } }; Scope = 'Covered' }
        @{ Name = 'RULE 1 before RULE 4: an entry that does not name the account beside a policy an unfinished read left open for everybody is Unresolved'; Case = @{ Shape = 'Unresolved'; Do = @('PossibleAllOther') }; Scope = 'Unresolved' }
        @{ Name = 'RULE 1 before RULE 4: the same, with the account NAMED by an unfinished read'; Case = @{ Shape = 'PartialRead'; Do = @('PossibleAllOther', 'NamedSelf') }; Scope = 'Unresolved' }
        @{ Name = 'RULE 4: an entry that does not name the account beside an open policy that does not concern it stays PossiblyCovered'; Case = @{ Shape = 'PartialRead'; Do = @('PossibleAllOther', 'OpenExceptSelf') }; Scope = 'PossiblyCovered' }
        @{ Name = 'an unreadable PossibleAllUsersExclusions on a partial read that leaves nothing else open is Unresolved'; Case = @{ Shape = 'PartialRead'; Set = @{ PossibleAllUsersExclusions = 'x' } }; Scope = 'Unresolved' }
    ) {
        $s = Get-IntuneAppProtectionState -Ctx $script:b2hCtx -Tenant (New-B2hTenant @Case)
        $s.State | Should -BeExactly 'Present'
        $s.Scope | Should -BeExactly $Scope
    }

    It 'matches the account''s UPN case-insensitively and trimmed, in every list that holds UPNs: <Where>' -ForEach @(
        @{ Where = 'CoveredUpns'; Shape = 'Covered'; Scope = 'Covered' }
        @{ Where = 'PossiblyCoveredUpns'; Shape = 'Possible'; Scope = 'PossiblyCovered' }
        @{ Where = 'an all-users exclusion'; Shape = 'AllUsersExcluded'; Scope = 'NotCovered' }
    ) {
        $tenant = New-B2hTenant -Shape $Shape
        foreach ($upn in @('TESTUSER@CONTOSO.COM', '  TestUser@Contoso.com  ', "`ttestuser@contoso.com")) {
            $s = Get-IntuneAppProtectionState -Ctx ([pscustomobject]@{ UPN = $upn }) -Tenant $tenant
            $s.Scope | Should -BeExactly $Scope -Because "[$upn] is the same account"
        }
        # ... and a list a collector filled with a case-sensitive comparer still matches a lower-case entry
        $plain = New-B2hTenant -Shape $Shape
        $caseSensitive = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        [void]$caseSensitive.Add('testuser@contoso.com')
        $ev = $plain.IntuneAppProtection
        if ($Shape -eq 'Covered') { $ev.CoveredUpns = $caseSensitive }
        elseif ($Shape -eq 'Possible') { $ev.PossiblyCoveredUpns = $caseSensitive }
        else { $ev.AllUsersPolicyExclusions = [System.Collections.Generic.List[System.Collections.Generic.HashSet[string]]]::new(); $ev.AllUsersPolicyExclusions.Add($caseSensitive) }
        (Get-IntuneAppProtectionState -Ctx ([pscustomobject]@{ UPN = 'TestUser@Contoso.com' }) -Tenant $plain).Scope | Should -BeExactly $Scope
    }

    It 'finds the account in a list the collector did not build as its own case-insensitive set, whatever the case or padding of the entry: <Where>' -ForEach @(
        @{ Where = 'CoveredUpns'; Shape = 'Covered'; Scope = 'Covered' }
        @{ Where = 'PossiblyCoveredUpns'; Shape = 'Possible'; Scope = 'PossiblyCovered' }
        @{ Where = 'an all-users exclusion'; Shape = 'AllUsersExcluded'; Scope = 'NotCovered' }
    ) {
        $holders = @(
            @{ Label = 'a plain array, other case'; Entry = 'TestUser@Contoso.com'; Make = 'array' }
            @{ Label = 'a plain array, padded'; Entry = "  testuser@contoso.com`t"; Make = 'array' }
            @{ Label = 'a list, other case and padded'; Entry = ' TESTUSER@CONTOSO.COM '; Make = 'list' }
            @{ Label = 'a case-sensitive set, other case'; Entry = 'TestUser@Contoso.com'; Make = 'set' }
        )
        foreach ($holder in $holders) {
            # the entry itself, then somebody else's (the control: the same holder must be able to say no)
            foreach ($member in @($holder.Entry, 'someone.else@contoso.com')) {
                if ($holder.Make -eq 'array') { $list = [string[]]@($member) }
                elseif ($holder.Make -eq 'list') { $list = [System.Collections.Generic.List[string]]::new(); $list.Add($member) }
                else { $list = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal); [void]$list.Add($member) }
                $tenant = New-B2hTenant -Shape $Shape
                $ev = $tenant.IntuneAppProtection
                if ($Shape -eq 'Covered') { $ev.CoveredUpns = $list }
                elseif ($Shape -eq 'Possible') { $ev.PossiblyCoveredUpns = $list }
                else { $ev.AllUsersPolicyExclusions = [System.Collections.Generic.List[object]]::new(); $ev.AllUsersPolicyExclusions.Add($list) }
                # NOT $scope: PowerShell variables ignore case, so that name would overwrite the -ForEach value $Scope and the comparison would be with itself
                $placed = (Get-IntuneAppProtectionState -Ctx $script:b2hCtx -Tenant $tenant).Scope
                if ($member -eq 'someone.else@contoso.com') { $placed | Should -Not -BeExactly $Scope -Because "$($holder.Label) holding somebody else's entry does not place the account" }
                else { $placed | Should -BeExactly $Scope -Because $holder.Label }
            }
        }
    }
    It 'reads the evidence the same when it arrives as a typed Dictionary[string,object], in the evidence, the tenant and the account (a member call on a cast variable throws for one): <Name>' -ForEach @(
        @{ Name = 'COVERED'; Shape = 'Covered'; Over = @{}; State = 'Present'; Scope = 'Covered' }
        @{ Name = 'POSSIBLY covered'; Shape = 'Possible'; Over = @{}; State = 'Present'; Scope = 'PossiblyCovered' }
        @{ Name = 'NOT covered'; Shape = 'NotCovered'; Over = @{}; State = 'Present'; Scope = 'NotCovered' }
        @{ Name = 'covered by an all-users policy'; Shape = 'AllUsers'; Over = @{}; State = 'Present'; Scope = 'Covered' }
        @{ Name = 'ABSENT'; Shape = 'Absent'; Over = @{}; State = 'Absent'; Scope = '' }
        @{ Name = 'UNKNOWN'; Shape = 'Covered'; Over = @{ Complete = $false; FailureReason = 'MissingScope' }; State = 'Unknown'; Scope = '' }
        @{ Name = 'NOT RUN'; Shape = 'Covered'; Over = @{ Loaded = $false }; State = 'NotRun'; Scope = '' }
    ) {
        $plain = New-B2hTenant -Shape $Shape -Set $Over
        $typedEvidence = [System.Collections.Generic.Dictionary[string, object]]::new()
        foreach ($key in @($plain.IntuneAppProtection.Keys)) { $typedEvidence[$key] = $plain.IntuneAppProtection[$key] }
        $typedTenant = [System.Collections.Generic.Dictionary[string, object]]::new()
        $typedTenant['IntuneAppProtection'] = $typedEvidence
        $typedAccount = [System.Collections.Generic.Dictionary[string, object]]::new()
        $typedAccount['UPN'] = 'testuser@contoso.com'
        $plainAnswer = Get-IntuneAppProtectionState -Ctx $script:b2hCtx -Tenant $plain
        $plainAnswer.State | Should -BeExactly $State -Because 'non-vacuity: the hashtable reading is the one this case names'
        foreach ($variant in @(
                @{ Label = 'a typed evidence in a hashtable tenant'; Account = $script:b2hCtx; Held = @{ IntuneAppProtection = $typedEvidence } }
                @{ Label = 'a typed tenant'; Account = $script:b2hCtx; Held = $typedTenant }
                @{ Label = 'a typed account'; Account = $typedAccount; Held = $plain })) {
            { $script:answer = Get-IntuneAppProtectionState -Ctx $variant.Account -Tenant $variant.Held } | Should -Not -Throw -Because $variant.Label
            $script:answer.State | Should -BeExactly $State -Because $variant.Label
            $script:answer.Scope | Should -BeExactly $Scope -Because $variant.Label
            $script:answer.PolicyCount | Should -BeOfType ([int])
            $script:answer.PolicyCount | Should -Be $plainAnswer.PolicyCount -Because $variant.Label
        }
    }

    It 'does not place an account it cannot identify: <Name> reads Unresolved (an all-users policy would otherwise "not contain" the empty text)' -ForEach @(
        @{ Name = 'a blank UPN'; Ctx = ([pscustomobject]@{ UPN = '  ' }) }
        @{ Name = 'no UPN property'; Ctx = ([pscustomobject]@{ ManagedDeviceCount = 0 }) }
        @{ Name = 'a null context'; Ctx = $null }
    ) {
        $s = Get-IntuneAppProtectionState -Ctx $Ctx -Tenant (New-B2hTenant -Shape 'AllUsers')
        $s.State | Should -BeExactly 'Present'
        $s.Scope | Should -BeExactly 'Unresolved'
    }

    It 'reads the context the way a hand-built test holds it: a [hashtable] context with a UPN key places the account too' {
        $s = Get-IntuneAppProtectionState -Ctx @{ UPN = 'testuser@contoso.com' } -Tenant (New-B2hTenant -Shape 'Covered')
        $s.Scope | Should -BeExactly 'Covered'
    }

    It 'never throws inside an Evaluate block: hostile inputs under strict mode answer NOT RUN, UNKNOWN or an unresolved scope' {
        Set-StrictMode -Version Latest
        try {
            { Get-IntuneAppProtectionState -Ctx $null -Tenant $null } | Should -Not -Throw
            { Get-IntuneAppProtectionState -Ctx ([pscustomobject]@{}) -Tenant @{ IntuneAppProtection = @{ Loaded = $true } } } | Should -Not -Throw
            { Get-IntuneAppProtectionState -Ctx 'text' -Tenant (New-B2hTenant -Shape 'Covered') } | Should -Not -Throw
            (Get-IntuneAppProtectionState -Ctx ([pscustomobject]@{}) -Tenant @{ IntuneAppProtection = @{ Loaded = $true } }).State | Should -BeExactly 'Unknown'
            (Get-IntuneAppProtectionState -Ctx 'text' -Tenant (New-B2hTenant -Shape 'Covered')).Scope | Should -BeExactly 'Unresolved'
        } finally { Set-StrictMode -Off }
    }

    It 'decides completeness only by asking Test-EvidenceEnumerationComplete: it never reads the Complete flag itself' {
        $function = (Get-Command Get-IntuneAppProtectionState -Module Helpers).ScriptBlock.Ast
        $calls = @($function.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Test-EvidenceEnumerationComplete' }, $true))
        $calls.Count | Should -BeGreaterThan 0 -Because 'completeness is decided only through the shared predicate'
        $strings = @($function.FindAll({ param($node) $node -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true) | ForEach-Object { $_.Value })
        $strings | Should -Not -Contain 'Complete' -Because 'a second reading of the flag is a second predicate'
    }

    It 'is exported by Helpers' {
        (Get-Module Helpers).ExportedFunctions.ContainsKey('Get-IntuneAppProtectionState') | Should -BeTrue
    }
}

Describe 'Get-IntuneAppProtectionLeg -- what a downgrade takes away from this account, and what keeping it costs' {
    BeforeAll {
        $null = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue
        $script:b2lSku = & (Get-Module Helpers) { $script:SkuData }
        $script:b2lPrice = [decimal](Get-SkuMonthlyPrice 'INTUNE_A')
        function script:New-B2lEvidence {
            param([Parameter(Mandatory)][string]$Shape)
            $ci = [StringComparer]::OrdinalIgnoreCase
            $ev = @{
                Family = 'IntuneAppProtection'; Loaded = $true; Complete = $true; FailureReason = ''; UnreadSources = [string[]]@()
                PolicyCount = 1; TypeCounts = @{}; UnsupportedTypes = [string[]]@(); ScopeComplete = $true
                AllUsersPolicyExclusions = [System.Collections.Generic.List[System.Collections.Generic.HashSet[string]]]::new()
                CoveredUpns = [System.Collections.Generic.HashSet[string]]::new($ci)
                PossiblyCoveredUpns = [System.Collections.Generic.HashSet[string]]::new($ci)
                UnresolvedUpns = [System.Collections.Generic.HashSet[string]]::new($ci)
                UnresolvedAllExcept = [System.Collections.Generic.List[System.Collections.Generic.HashSet[string]]]::new()
                RegistrationsRead = $true
            }
            switch ($Shape) {
                'NotRun'       { return $null }
                'Absent'       { $ev.PolicyCount = 0 }
                'Covered'      { [void]$ev.CoveredUpns.Add('testuser@contoso.com') }
                'NotCovered'   { $ev.PolicyCount = 2; [void]$ev.CoveredUpns.Add('someone.else@contoso.com') }
                'Possible'     { [void]$ev.PossiblyCoveredUpns.Add('testuser@contoso.com') }
                'Unresolved'   { $ev.ScopeComplete = $false; $ev.UnresolvedAllExcept.Add([System.Collections.Generic.HashSet[string]]::new($ci)) }
                'PartialRead'  { $ev.ScopeComplete = $false; [void]$ev.CoveredUpns.Add('someone.else@contoso.com') }
                'UnknownScope' { $ev.Complete = $false; $ev.FailureReason = 'MissingScope'; $ev.PolicyCount = 0; $ev.ScopeComplete = $false }
                'UnknownOther' { $ev.Complete = $false; $ev.FailureReason = 'PagingFailure'; $ev.PolicyCount = 3; $ev.ScopeComplete = $false }
                default { throw "unknown evidence shape $Shape" }
            }
            return $ev
        }
        # One leg, the way a scenario asks for it.
        function script:Get-B2lLeg {
            param([string]$Shape = 'Covered', [string]$Removed = 'SPB', [string]$Target = 'O365_BUSINESS_PREMIUM', [string[]]$Pool = $null, $Monthly = $null, $LicenseOff = $null, $Disabled = $null, $SkuData = $script:b2lSku)
            if ($null -eq $Pool) { $Pool = @($Removed) }
            $t = @{ SkuData = $SkuData }
            $ev = New-B2lEvidence $Shape
            if ($null -ne $ev) { $t.IntuneAppProtection = $ev }
            $splat = @{ Ctx = [pscustomobject]@{ UPN = 'testuser@contoso.com' }; Tenant = $t; RemovedSku = $Removed; TargetSku = $Target; SurvivorPool = [string[]]$Pool }
            if ($null -ne $LicenseOff) { $splat.LicenseOffTokens = $LicenseOff }
            if ($null -ne $Disabled) { $splat.DisabledPlans = $Disabled }
            if ($null -ne $Monthly) { $splat.MonthlyBefore = [decimal]$Monthly }
            return (Get-IntuneAppProtectionLeg @splat)
        }
    }

    It 'is REQUIRED only when the policy reaches the account, the source carries Intune, the target does not and nothing else keeps it (Business Premium to Business Standard)' {
        $leg = Get-B2lLeg 'Covered'
        $leg.Required | Should -BeOfType ([bool])
        $leg.Required | Should -BeTrue
        $leg.Review | Should -BeTrue
        $leg.SourceBundles | Should -BeTrue
        $leg.TargetBundles | Should -BeFalse
        $leg.Survives | Should -BeFalse
        $leg.State | Should -BeExactly 'Present'
        $leg.Scope | Should -BeExactly 'Covered'
        $leg.MonthlyPrice | Should -BeOfType ([decimal])
        $leg.MonthlyPrice | Should -Be $script:b2lPrice
        $script:b2lPrice | Should -BeGreaterThan 0 -Because 'non-vacuity: the loaded catalogue prices Intune Plan 1'
        $leg.PriceMissing | Should -BeFalse
    }

    It 'reads the price from the loaded catalogue (Get-SkuMonthlyPrice ''INTUNE_A''), never a literal, and the same for the E3 source' {
        $function = (Get-Command Get-IntuneAppProtectionLeg -Module Helpers).ScriptBlock.Ast
        $calls = @($function.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Get-SkuMonthlyPrice' }, $true))
        $calls.Count | Should -Be 1
        $calls[0].Extent.Text | Should -Match 'INTUNE_A'
        $function.Extent.Text | Should -Not -Match '6[.,]9' -Because 'no price literal'
        $survivors = @($function.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Test-ComplianceTokenSurvives' }, $true))
        $survivors.Count | Should -Be 1 -Because 'survival is the shared survivor test and nothing re-derived'
        $survivors[0].Extent.Text | Should -Match "-Token\s+'INTUNE_A'"
        $e3Leg = Get-B2lLeg 'Covered' -Removed 'SPE_E3' -Target 'STANDARDPACK'
        $e3Leg.MonthlyPrice | Should -BeOfType ([decimal])
        $e3Leg.MonthlyPrice | Should -Be $script:b2lPrice
    }

    It 'is NOT required when the source suite carries no Intune (Office 365 E3 to Office 365 E1) whatever the policies say, and has no wording kind' -ForEach @('Covered', 'Absent', 'Possible', 'UnknownScope') {
        $leg = Get-B2lLeg $_ -Removed 'ENTERPRISEPACK' -Target 'STANDARDPACK'
        $leg.SourceBundles | Should -BeFalse
        $leg.Required | Should -BeFalse
        $leg.Review | Should -BeFalse
        $leg.Kind | Should -BeExactly ''
        $leg.Withhold | Should -BeFalse
    }

    It 'is NOT required when the target keeps Intune (a downgrade to a suite that carries it loses nothing)' {
        $leg = Get-B2lLeg 'Covered' -Removed 'SPB' -Target 'SPE_E3'
        $leg.TargetBundles | Should -BeTrue
        $leg.Required | Should -BeFalse
        $leg.Review | Should -BeFalse
        $leg.Kind | Should -BeExactly 'Survivor'
    }

    It 'is NOT required, and says so, when another held licence keeps Intune after the swap: <Name>' -ForEach @(
        @{ Name = 'a co-held EMS'; Pool = @('SPB', 'EMS') }
        @{ Name = 'a co-held EMS E5'; Pool = @('SPB', 'EMSPREMIUM') }
        @{ Name = 'a standalone Intune Plan 1'; Pool = @('SPB', 'INTUNE_A') }
        @{ Name = 'a co-held Microsoft 365 E3'; Pool = @('SPB', 'SPE_E3') }
    ) {
        $leg = Get-B2lLeg 'Covered' -Pool $Pool
        $leg.Survives | Should -BeTrue
        $leg.Required | Should -BeFalse
        $leg.Review | Should -BeFalse
        $leg.Kind | Should -BeExactly 'Survivor'
    }

    It 'Survives is a fact about the pool alone: true beside an EMS even where the source carries no Intune (nothing is required there, and nothing is said)' {
        $leg = Get-B2lLeg 'Covered' -Removed 'ENTERPRISEPACK' -Target 'STANDARDPACK' -Pool @('ENTERPRISEPACK', 'EMS')
        $leg.Survives | Should -BeTrue
        $leg.SourceBundles | Should -BeFalse
        $leg.Required | Should -BeFalse
        $leg.Kind | Should -BeExactly ''
        (Get-B2lLeg 'Covered' -Removed 'ENTERPRISEPACK' -Target 'STANDARDPACK' -Pool @('ENTERPRISEPACK')).Survives | Should -BeFalse
    }

    It 'counts a survivor only from the pool it is given: a licence an earlier card claims for removal does not survive (the caller''s ASSIGN-then-filter)' {
        $prior = @{ DUPLICATE = @([pscustomobject]@{ Priority = 70; Savings = [decimal]100; Metadata = @{ FlaggedSkus = [string[]]@('EMS') } }) }
        $claimed = Get-PriorClaimedSkus -PriorResults $prior
        ($claimed -contains 'EMS') | Should -BeTrue -Because 'non-vacuity: the earlier card does claim EMS'
        $pool = @(@('SPB', 'EMS') | Where-Object { $_ -notin $claimed })
        $leg = Get-B2lLeg 'Covered' -Pool $pool
        $leg.Survives | Should -BeFalse
        $leg.Required | Should -BeTrue
        # the control: the same seat with the claim not made keeps the survivor
        (Get-B2lLeg 'Covered' -Pool @('SPB', 'EMS')).Survives | Should -BeTrue
        # a Savings 0 stamp is no claim (the shared helper's rule), so that EMS still survives
        $hedged = @{ DUPLICATE = @([pscustomobject]@{ Priority = 70; Savings = [decimal]0; Metadata = @{ FlaggedSkus = [string[]]@('EMS') } }) }
        $notClaimed = Get-PriorClaimedSkus -PriorResults $hedged
        (Get-B2lLeg 'Covered' -Pool @(@('SPB', 'EMS') | Where-Object { $_ -notin $notClaimed })).Survives | Should -BeTrue
    }

    It 'honours the switched-off plans: an EMS whose Intune plan is off for this account does not survive (per-licence map first, the flat set without it)' {
        $off = @{ EMS = [System.Collections.Generic.HashSet[string]]::new([string[]]@('INTUNE_A')) }
        $perLicence = Get-B2lLeg 'Covered' -Pool @('SPB', 'EMS') -LicenseOff $off
        $perLicence.Survives | Should -BeFalse
        $perLicence.Required | Should -BeTrue
        $flat = Get-B2lLeg 'Covered' -Pool @('SPB', 'EMS') -Disabled ([string[]]@('INTUNE_A'))
        $flat.Survives | Should -BeFalse
        # the per-licence map wins over the flat set: INTUNE_A off on ANOTHER licence leaves the EMS copy live
        $other = @{ SPE_E3 = [System.Collections.Generic.HashSet[string]]::new([string[]]@('INTUNE_A')) }
        (Get-B2lLeg 'Covered' -Pool @('SPB', 'EMS') -LicenseOff $other -Disabled ([string[]]@('INTUNE_A'))).Survives | Should -BeTrue
    }

    It 'reads the source and the target from the held spelling''s own row, and falls back to the canonical row only for a spelling with no row of its own' {
        $sku = $script:b2lSku.Clone()
        $rows = @{}
        foreach ($k in $script:b2lSku.SuiteIncludes.Keys) { $rows[$k] = $script:b2lSku.SuiteIncludes[$k] }
        $rows['FAKE_BP_WITH_INTUNE_ROW'] = [string[]]@('EXCHANGESTANDARD', 'INTUNE_A')
        $rows['FAKE_BP_NO_INTUNE_ROW'] = [string[]]@('EXCHANGESTANDARD')
        $sku.SuiteIncludes = $rows
        $aliases = @{}
        foreach ($k in $script:b2lSku.PlanCapabilityAliases.Keys) { $aliases[$k] = $script:b2lSku.PlanCapabilityAliases[$k] }
        $aliases['FAKE_BP_ROWLESS'] = 'SPB'              # no row of its own: the canonical row (Business Premium, Intune included) applies
        $aliases['FAKE_BP_NO_INTUNE_ROW'] = 'SPB'        # a row of its own WITHOUT Intune: the canonical row must NOT be read
        $sku.PlanCapabilityAliases = $aliases
        (Get-B2lLeg 'Covered' -Removed 'FAKE_BP_WITH_INTUNE_ROW' -SkuData $sku).SourceBundles | Should -BeTrue
        (Get-B2lLeg 'Covered' -Removed 'FAKE_BP_ROWLESS' -SkuData $sku).SourceBundles | Should -BeTrue -Because 'a rowless spelling reads its canonical family''s bundle'
        (Get-B2lLeg 'Covered' -Removed 'FAKE_BP_NO_INTUNE_ROW' -SkuData $sku).SourceBundles | Should -BeFalse -Because 'spellings sharing a canonical base do not share its capabilities'
        (Get-B2lLeg 'Covered' -Removed 'SPB' -Target 'FAKE_BP_ROWLESS' -SkuData $sku).TargetBundles | Should -BeTrue
        (Get-B2lLeg 'Covered' -Removed 'SPB' -Target 'FAKE_BP_NO_INTUNE_ROW' -SkuData $sku).TargetBundles | Should -BeFalse
        (Get-B2lLeg 'Covered' -Removed 'NOT_IN_ANY_CATALOGUE' -SkuData $sku).SourceBundles | Should -BeFalse -Because 'a spelling nobody has a row for claims nothing'
    }

    It 'reads a suiteIncludes table that is a typed Dictionary[string,string[]] the way it reads a hashtable, held row and rowless alike (a member call on a cast variable throws for one)' {
        $sku = $script:b2lSku.Clone()
        $typedRows = [System.Collections.Generic.Dictionary[string, string[]]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($k in $script:b2lSku.SuiteIncludes.Keys) { $typedRows[[string]$k] = [string[]]@($script:b2lSku.SuiteIncludes[$k]) }
        $typedRows.ContainsKey('SPB') | Should -BeTrue -Because 'non-vacuity: the typed table holds the Business Premium row'
        $typedRows['SPB'] | Should -Contain 'INTUNE_A' -Because 'non-vacuity: and it carries Intune'
        $sku.SuiteIncludes = $typedRows
        $script:typedRowsLeg = $null
        { $script:typedRowsLeg = Get-B2lLeg 'Covered' -SkuData $sku -Monthly 10 } | Should -Not -Throw
        $script:typedRowsLeg.SourceBundles | Should -BeTrue
        $script:typedRowsLeg.TargetBundles | Should -BeFalse
        $script:typedRowsLeg.Kind | Should -BeExactly 'Netted'
        $script:typedRowsLeg.NetAnnual | Should -BeOfType ([decimal])
        $script:typedRowsLeg.NetAnnual | Should -Be ([math]::Round((10 - $script:b2lPrice) * 12, 2))
        { $script:typedRowsLeg = Get-B2lLeg 'Covered' -Removed 'NOT_IN_ANY_CATALOGUE' -SkuData $sku } | Should -Not -Throw
        $script:typedRowsLeg.SourceBundles | Should -BeFalse -Because 'a spelling nobody has a row for claims nothing'
    }

    It 'asks for review, without requiring the deduction, when the policy may reach the account and nothing else keeps Intune: <Shape> -> <Kind> (withheld: <Withhold>)' -ForEach @(
        @{ Shape = 'Possible'; Kind = 'Possible'; Withhold = $false }
        # Owner 2026-11-07: an unresolved reach caused by an unfinished read follows B-Unknown: withheld, Review, its own wording.
        @{ Shape = 'Unresolved'; Kind = 'UnknownReach'; Withhold = $true }
    ) {
        $leg = Get-B2lLeg $Shape
        $leg.Required | Should -BeFalse
        $leg.Review | Should -BeTrue
        $leg.Kind | Should -BeExactly $Kind -Because 'an unfinished read establishes no reach (owner 2026-11-07): Unresolved is UnknownReach, a filtered assignment on a complete read stays Possible'
        $leg.Withhold | Should -BeOfType ([bool])
        $leg.Withhold | Should -Be $Withhold
        $withSurvivor = Get-B2lLeg $Shape -Pool @('SPB', 'EMS')
        $withSurvivor.Review | Should -BeFalse -Because 'a survivor means nothing is lost, whoever the policy reaches'
        $withSurvivor.Required | Should -BeFalse
        $withSurvivor.Withhold | Should -BeFalse
        # ... and it is never a card that says nothing: a policy exists, its reach is open, and another licence keeps Intune whoever it reaches
        $withSurvivor.Kind | Should -BeExactly 'PossibleSurvivor'
        (Get-B2lLeg $Shape -Target 'SPE_E3').Kind | Should -BeExactly 'PossibleSurvivor' -Because 'a target that carries Intune keeps it too'
    }

    It 'withholds an UNRESOLVED reach like an Unknown state, never like a filtered assignment: Savings withheld, Review, no deduction required (owner 2026-11-07)' {
        $unresolved = Get-B2lLeg 'Unresolved' -Monthly 10
        $unresolved.Kind | Should -BeExactly 'UnknownReach' -Because 'with a measured saving the leg still withholds: the figure is the caller''s comparison only'
        $unresolved.Withhold | Should -BeTrue
        $unresolved.Review | Should -BeTrue
        $unresolved.Required | Should -BeFalse
        $unresolved.State | Should -BeExactly 'Present'
        $unresolved.Scope | Should -BeExactly 'Unresolved'
        $unresolved.NetAnnual | Should -BeNullOrEmpty -Because 'nothing is netted on a reach nobody established'
        # Control (non-vacuity): a filtered assignment on a complete read keeps the figure at Review, not withheld.
        $possible = Get-B2lLeg 'Possible' -Monthly 10
        $possible.Kind | Should -BeExactly 'Possible'
        $possible.Withhold | Should -BeFalse
        $possible.Review | Should -BeTrue
        # An unresolved reach beside a survivor is the PossibleSurvivor wording and withholds nothing.
        $survivor = Get-B2lLeg 'Unresolved' -Pool @('SPB', 'EMS') -Monthly 10
        $survivor.Kind | Should -BeExactly 'PossibleSurvivor'
        $survivor.Withhold | Should -BeFalse
        $survivor.Review | Should -BeFalse
    }

    It 'an account whose reach the partial read resolved is NotCovered, with nothing to withhold or review' {
        $leg = Get-B2lLeg 'PartialRead' -Monthly 10
        $leg.Scope | Should -BeExactly 'NotCovered' -Because 'owner 2026-11-07 rule 2: resolved despite the partial read'
        $leg.Kind | Should -BeExactly 'NotCovered'
        $leg.Withhold | Should -BeFalse
        $leg.Review | Should -BeFalse
        $leg.Required | Should -BeFalse
    }

    It 'gives every state of the evidence a wording kind whenever the source carries Intune: nothing falls through to "no kind" (a card with no kind says what it said before the collector ran)' -ForEach @(
        @{ Shape = 'Absent' }, @{ Shape = 'NotCovered' }, @{ Shape = 'Possible' }, @{ Shape = 'Unresolved' }, @{ Shape = 'Covered' }, @{ Shape = 'UnknownScope' }, @{ Shape = 'UnknownOther' }
    ) {
        foreach ($pool in @(@('SPB'), @('SPB', 'EMS'))) {
            foreach ($target in @('O365_BUSINESS_PREMIUM', 'SPE_E3')) {
                $leg = Get-B2lLeg $Shape -Pool $pool -Target $target -Monthly 10
                $leg.SourceBundles | Should -BeTrue -Because 'non-vacuity: the source carries Intune'
                $leg.Kind | Should -Not -BeExactly '' -Because "$Shape beside [$($pool -join ' + ')] moving to $target"
            }
        }
    }

    It 'reads a typed Dictionary[string,object] tenant and evidence the way it reads hashtables' {
        $typedEvidence = [System.Collections.Generic.Dictionary[string, object]]::new()
        $hashEvidence = New-B2lEvidence 'Covered'
        foreach ($key in @($hashEvidence.Keys)) { $typedEvidence[$key] = $hashEvidence[$key] }
        $typedTenant = [System.Collections.Generic.Dictionary[string, object]]::new()
        $typedTenant['SkuData'] = $script:b2lSku
        $typedTenant['IntuneAppProtection'] = $typedEvidence
        $typedAccount = [System.Collections.Generic.Dictionary[string, object]]::new()
        $typedAccount['UPN'] = 'testuser@contoso.com'
        $plainLeg = Get-B2lLeg 'Covered' -Monthly 10
        $plainLeg.Kind | Should -BeExactly 'Netted' -Because 'non-vacuity: the hashtable reading is the booked arm'
        $script:typedLeg = $null
        { $script:typedLeg = Get-IntuneAppProtectionLeg -Ctx $typedAccount -Tenant $typedTenant -RemovedSku 'SPB' -TargetSku 'O365_BUSINESS_PREMIUM' -SurvivorPool ([string[]]@('SPB')) -MonthlyBefore ([decimal]10) } | Should -Not -Throw
        $script:typedLeg.Kind | Should -BeExactly 'Netted'
        $script:typedLeg.Scope | Should -BeExactly 'Covered'
        $script:typedLeg.NetAnnual | Should -BeOfType ([decimal])
        $script:typedLeg.NetAnnual | Should -Be $plainLeg.NetAnnual
        $script:typedLeg.Required | Should -BeTrue
    }

    It 'is neither required nor in review, and has its wording kind, for <Shape>' -ForEach @(
        @{ Shape = 'NotCovered'; Kind = 'NotCovered' }
        @{ Shape = 'Absent'; Kind = 'Absent' }
        @{ Shape = 'NotRun'; Kind = '' }
    ) {
        $leg = Get-B2lLeg $Shape
        $leg.Required | Should -BeFalse
        $leg.Review | Should -BeFalse
        $leg.Withhold | Should -BeFalse
        $leg.Kind | Should -BeExactly $Kind
    }

    It 'withholds the saving (UNKNOWN, source carries Intune, nothing keeps it) and names why: <Shape> -> <Kind>' -ForEach @(
        @{ Shape = 'UnknownScope'; Kind = 'UnknownScope' }
        @{ Shape = 'UnknownOther'; Kind = 'UnknownOther' }
    ) {
        $leg = Get-B2lLeg $Shape
        $leg.State | Should -BeExactly 'Unknown'
        $leg.Withhold | Should -BeTrue
        $leg.Required | Should -BeFalse -Because 'nothing is deducted on a guess'
        $leg.Kind | Should -BeExactly $Kind
        $leg.NetAnnual | Should -BeNullOrEmpty
        # the exception: a licence that keeps Intune means the route's own result stands, with the gap disclosed
        $kept = Get-B2lLeg $Shape -Pool @('SPB', 'EMS')
        $kept.Withhold | Should -BeFalse
        $kept.Kind | Should -BeExactly 'UnknownSurvivor'
        (Get-B2lLeg $Shape -Target 'SPE_E3').Kind | Should -BeExactly 'UnknownSurvivor'
        # ... and a source without Intune is no business of the evidence at all
        (Get-B2lLeg $Shape -Removed 'ENTERPRISEPACK' -Target 'STANDARDPACK').Withhold | Should -BeFalse
    }

    It 'reports a missing Intune Plan 1 price as such, at zero, and never deducts a guess' {
        $original = $script:b2lSku.MonthlyPrices['INTUNE_A']
        try {
            $script:b2lSku.MonthlyPrices.Remove('INTUNE_A')
            (Get-SkuMonthlyPrice 'INTUNE_A') | Should -Be 0 -Because 'non-vacuity: the price is gone'
            $leg = Get-B2lLeg 'Covered' -Monthly 10
            $leg.PriceMissing | Should -BeTrue
            $leg.MonthlyPrice | Should -BeOfType ([decimal])
            $leg.MonthlyPrice | Should -Be 0
            $leg.Required | Should -BeTrue -Because 'the dependency is real; only the price is missing'
            $leg.Kind | Should -BeExactly 'NoPrice'
            $leg.NetAnnual | Should -BeNullOrEmpty
        } finally { $script:b2lSku.MonthlyPrices['INTUNE_A'] = $original }
        (Get-SkuMonthlyPrice 'INTUNE_A') | Should -Be $original
    }

    It 'deducts the loaded price ONCE from the monthly saving before it and books what is left (the worked example: 10.00 a month, 120.00 a year)' {
        $leg = Get-B2lLeg 'Covered' -Monthly 10
        $leg.Kind | Should -BeExactly 'Netted'
        $leg.NetAnnual | Should -BeOfType ([decimal])
        $leg.NetAnnual | Should -Be ([math]::Round((10 - $script:b2lPrice) * 12, 2))
        # the contract's own example, on a price list that prices Intune Plan 1 at 6.90: 120.00 a year becomes 37.20
        $script:b2lPrice | Should -BeGreaterThan 0
        if ($script:b2lPrice -eq [decimal]6.90) { $leg.NetAnnual | Should -Be ([decimal]37.20) }
    }

    It 'books nothing, and says so, when the deduction takes the whole saving (a net of zero is not a saving): <Monthly> a month' -ForEach @(
        @{ Monthly = 6.36 }
        @{ Monthly = 1 }
        @{ Monthly = 0 }
    ) {
        $leg = Get-B2lLeg 'Covered' -Monthly $Monthly
        $leg.Kind | Should -BeExactly 'Zero'
        $leg.NetAnnual | Should -BeOfType ([decimal])
        $leg.NetAnnual | Should -Be 0
        $leg.Required | Should -BeTrue
        # the boundary: exactly the price leaves nothing
        $edge = Get-B2lLeg 'Covered' -Monthly $script:b2lPrice
        $edge.Kind | Should -BeExactly 'Zero'
        $edge.NetAnnual | Should -BeOfType ([decimal])
        $edge.NetAnnual | Should -Be 0
    }

    It 'with no monthly saving measured (an unpriced source: there is no worth to compare with) says what keeping Intune takes and nets nothing: NeedsPlan1, never Netted and never Zero' {
        $leg = Get-B2lLeg 'Covered'
        $leg.Kind | Should -BeExactly 'NeedsPlan1'
        $leg.NetAnnual | Should -BeNullOrEmpty
        $leg.Required | Should -BeTrue -Because 'the dependency is real; only the saving is unmeasured'
        $leg.Review | Should -BeTrue
        $leg.MonthlyPrice | Should -BeOfType ([decimal])
        $leg.MonthlyPrice | Should -Be $script:b2lPrice
        # a saving the caller MEASURED is compared, whatever its sign: the caller owns "measured from a priced source"
        (Get-B2lLeg 'Covered' -Monthly -3.5).Kind | Should -BeExactly 'Zero'
        (Get-B2lLeg 'Covered' -Monthly 10).Kind | Should -BeExactly 'Netted'
    }

    It 'NeedsPlan1 gives way to every kind that is true without a saving: a licence that keeps Intune, a missing Intune price, and every state but a required deduction' {
        (Get-B2lLeg 'Covered' -Pool @('SPB', 'EMS')).Kind | Should -BeExactly 'Survivor'
        foreach ($case in @(
                @{ Shape = 'Absent'; Kind = 'Absent' }, @{ Shape = 'NotCovered'; Kind = 'NotCovered' }, @{ Shape = 'Possible'; Kind = 'Possible' },
                @{ Shape = 'Unresolved'; Kind = 'UnknownReach' }, @{ Shape = 'UnknownScope'; Kind = 'UnknownScope' }, @{ Shape = 'UnknownOther'; Kind = 'UnknownOther' }
            )) {
            (Get-B2lLeg $case.Shape).Kind | Should -BeExactly $case.Kind -Because "$($case.Shape) with no saving passed"
        }
        $original = $script:b2lSku.MonthlyPrices['INTUNE_A']
        try {
            $script:b2lSku.MonthlyPrices.Remove('INTUNE_A')
            (Get-B2lLeg 'Covered').Kind | Should -BeExactly 'NoPrice' -Because 'no Intune price: the cost of keeping it cannot even be stated'
        } finally { $script:b2lSku.MonthlyPrices['INTUNE_A'] = $original }
    }

    It 'never throws inside an Evaluate block: null inputs under strict mode answer a leg with nothing required' {
        Set-StrictMode -Version Latest
        try {
            { Get-IntuneAppProtectionLeg -Ctx $null -Tenant $null -RemovedSku $null -TargetSku $null -SurvivorPool $null } | Should -Not -Throw
            $leg = Get-IntuneAppProtectionLeg -Ctx $null -Tenant $null -RemovedSku '' -TargetSku '' -SurvivorPool @()
            $leg.Required | Should -BeFalse
            $leg.Review | Should -BeFalse
            $leg.Withhold | Should -BeFalse
            $leg.Kind | Should -BeExactly ''
            $leg.State | Should -BeExactly 'NotRun'
        } finally { Set-StrictMode -Off }
    }

    It 'is exported by Helpers' {
        (Get-Module Helpers).ExportedFunctions.ContainsKey('Get-IntuneAppProtectionLeg') | Should -BeTrue
    }
}

Describe 'Get-IntuneAppProtectionSentence -- the one wording source for what the audit knows about Intune app protection' {
    BeforeAll {
        $script:b2sEur = [string][char]0x20AC
        $script:b2sP = $script:b2sEur + ([decimal]6.90).ToString('N2') + '/mo'
        # A leg, as Get-IntuneAppProtectionLeg returns it, by its wording kind.
        function script:New-B2sLeg { param([string]$Kind, [string]$State = 'Present') @{ State = $State; Kind = $Kind; MonthlyPrice = [decimal]6.90 } }
        function script:Get-B2sWords { param([string]$Text) @($Text -split '\s+' | Where-Object { $_ }).Count }
        function script:Get-B2sSentences { param([string]$Text) @($Text.Trim() -csplit '(?<=[.!?])\s+(?=[A-Z0-9])') }
        $script:b2sKinds = @('Absent', 'NotCovered', 'Possible', 'PossibleSurvivor', 'Survivor', 'Netted', 'Zero', 'NeedsPlan1', 'NoPrice', 'UnknownScope', 'UnknownOther', 'UnknownSurvivor')
    }

    It 'says exactly this for <Kind> (a sentence of its own: a leading space, a capital, a stop)' -ForEach @(
        @{ Kind = 'Absent'; Text = ' No Intune app protection or app configuration policy is configured in this tenant.' }
        @{ Kind = 'NotCovered'; Text = ' Intune app protection policies exist in this tenant, but none is assigned to this account.' }
        @{ Kind = 'Possible'; Text = ' An Intune app protection policy exists in this tenant, and whether it applies to this account could not be determined, so confirm it before downgrading to Contoso Standard, which does not include Intune.' }
        @{ Kind = 'PossibleSurvivor'; Text = ' An Intune app protection policy exists in this tenant, and another license on this account keeps providing Intune after this downgrade.' }
        @{ Kind = 'Survivor'; Text = ' Intune app protection applies to this account, and another license on this account keeps providing Intune after this downgrade.' }
        @{ Kind = 'Netted'; Text = ' Intune app protection applies to this account, so this comparison keeps it through Intune Plan 1 (<P>, netted out of the savings figure).' }
        @{ Kind = 'Zero'; Text = ' Intune app protection applies to this account, and keeping it through Intune Plan 1 (<P>) would cost at least as much as this downgrade would be worth.' }
        @{ Kind = 'NeedsPlan1'; Text = ' Intune app protection applies to this account, and keeping it after this downgrade would need Intune Plan 1 (<P>).' }
        @{ Kind = 'NoPrice'; Text = ' Intune app protection applies to this account, but Intune Plan 1 has no list price on file, so the cost of keeping it could not be netted and no saving is counted.' }
        @{ Kind = 'UnknownScope'; Text = ' App-protection requirements could not be checked because the required permission has not been consented. Complete consent and rerun before acting on this downgrade.' }
        @{ Kind = 'UnknownOther'; Text = ' Intune app protection policies could not be read completely this run, so app-protection requirements could not be checked. Rerun before acting on this downgrade.' }
        @{ Kind = 'UnknownSurvivor'; Text = ' Intune app protection policies could not be read this run, but another license on this account keeps providing Intune after this downgrade.' }
    ) {
        $got = Get-IntuneAppProtectionSentence -Leg (New-B2sLeg $Kind) -TargetName 'Contoso Standard'
        $got | Should -BeExactly $Text.Replace('<P>', $script:b2sP)
    }

    It 'gives the owner''s text for a missing consent, word for word (two sentences, nothing added)' {
        (Get-IntuneAppProtectionSentence -Leg (New-B2sLeg 'UnknownScope' 'Unknown')) | Should -BeExactly ' App-protection requirements could not be checked because the required permission has not been consented. Complete consent and rerun before acting on this downgrade.'
    }

    It 'says nothing when there is nothing to say: no leg, a leg with no kind, NOT RUN' -ForEach @(
        @{ Name = 'a null leg'; Leg = $null }
        @{ Name = 'a leg with an empty kind'; Leg = @{ State = 'Present'; Kind = '' } }
        @{ Name = 'a NOT RUN state'; Leg = @{ State = 'NotRun' } }
        @{ Name = 'text'; Leg = 'Absent' }
    ) {
        foreach ($form in @('Standalone', 'DevicesNone', 'DevicesFound')) {
            (Get-IntuneAppProtectionSentence -Leg $Leg -Form $form -TargetName 'Contoso Standard') | Should -BeExactly '' -Because "$Name in the $form form"
        }
    }

    It 'every standalone sentence is whole: <Kind> opens on a capital, ends on a stop, is within the 40-word bar, and says nothing the audit did not measure' -ForEach @(
        @{ Kind = 'Absent' }, @{ Kind = 'NotCovered' }, @{ Kind = 'Possible' }, @{ Kind = 'PossibleSurvivor' }, @{ Kind = 'Survivor' }, @{ Kind = 'Netted' }, @{ Kind = 'Zero' }, @{ Kind = 'NeedsPlan1' },
        @{ Kind = 'NoPrice' }, @{ Kind = 'UnknownScope' }, @{ Kind = 'UnknownOther' }, @{ Kind = 'UnknownSurvivor' }
    ) {
        # the longest target name a card carries: the Business Premium (no Teams) family's Business Standard spelling
        $text = Get-IntuneAppProtectionSentence -Leg (New-B2sLeg $Kind) -TargetName 'Microsoft 365 Business Standard EEA (no Teams)'
        $text | Should -Not -BeNullOrEmpty
        $text | Should -BeLike ' *'
        foreach ($sentence in (Get-B2sSentences $text)) {
            $sentence | Should -MatchExactly '^[A-Z0-9]' -Because "a sentence opens on a capital (the dashboards split on a stop and a capital): $sentence"
            $sentence | Should -Match '[.!?]$'
            (Get-B2sWords $sentence) | Should -BeLessOrEqual 40 -Because "40 words at most: $sentence"
        }
        $text | Should -Not -Match '(?i)\bunused\b' -Because 'once the collector ran, Intune is never called unused'
        $text | Should -Not -Match '(?i)every user|all users|this user is covered' -Because 'the evidence names whom a policy reaches, never everyone'
        $text | Should -Not -Match ';' -Because 'a semicolon is cut into a lowercase sentence by the dashboards'
    }

    It 'names the target in the POSSIBLE sentence and in no other standalone sentence' {
        (Get-IntuneAppProtectionSentence -Leg (New-B2sLeg 'Possible') -TargetName 'Office 365 E1') | Should -BeLike '* before downgrading to Office 365 E1, which does not include Intune.'
        foreach ($kind in @($script:b2sKinds | Where-Object { $_ -ne 'Possible' })) {
            (Get-IntuneAppProtectionSentence -Leg (New-B2sLeg $kind) -TargetName 'ZZ_TARGET_ZZ') | Should -Not -BeLike '*ZZ_TARGET_ZZ*' -Because $kind
        }
        (Get-IntuneAppProtectionSentence -Leg (New-B2sLeg 'Possible')) | Should -BeLike '* before downgrading to the target license, which does not include Intune.' -Because 'a blank name never leaves a hole in the sentence'
    }

    It 'carries no booking voice on a card that books nothing: the zero, no-price and unknown sentences say none of Potential annual savings, saves or frees' -ForEach @('Zero', 'NeedsPlan1', 'NoPrice', 'UnknownScope', 'UnknownOther', 'UnknownSurvivor') {
        foreach ($form in @('Standalone', 'DevicesNone')) {
            $text = Get-IntuneAppProtectionSentence -Leg (New-B2sLeg $_) -Form $form -TargetName 'Contoso Standard'
            $text | Should -Not -BeNullOrEmpty
            $text | Should -Not -Match '(?i)potential annual savings|\bsaves\b|\bfrees?\b|\bfreeing\b' -Because "$_ in the $form form"
            $text | Should -Not -Match '/yr' -Because 'ZERO and NOPRICE carry NO annual figure at all'
        }
    }

    It 'a card that prints no savings figure reads a netted leg without "netted out of the savings figure": -NoFigure turns Netted into the figure-free wording and moves nothing else' {
        foreach ($form in @('Standalone', 'DevicesNone', 'DevicesFound')) {
            $needs = Get-IntuneAppProtectionSentence -Leg (New-B2sLeg 'NeedsPlan1') -Form $form -TargetName 'Contoso Standard'
            $needs | Should -Not -BeNullOrEmpty -Because $form
            (Get-IntuneAppProtectionSentence -Leg (New-B2sLeg 'Netted') -Form $form -TargetName 'Contoso Standard' -NoFigure) | Should -BeExactly $needs -Because "$form : a netted leg on a card with no figure IS the figure-free sentence"
            (Get-IntuneAppProtectionSentence -Leg (New-B2sLeg 'Netted') -Form $form -TargetName 'Contoso Standard') | Should -Not -BeExactly $needs -Because 'non-vacuity: without the switch it is the netted sentence'
            foreach ($kind in @($script:b2sKinds | Where-Object { $_ -ne 'Netted' })) {
                (Get-IntuneAppProtectionSentence -Leg (New-B2sLeg $kind) -Form $form -TargetName 'Contoso Standard' -NoFigure) | Should -BeExactly (Get-IntuneAppProtectionSentence -Leg (New-B2sLeg $kind) -Form $form -TargetName 'Contoso Standard') -Because "$kind in the $form form: the switch moves only the netted kind"
            }
        }
        $unknown = New-B2sLeg 'UnknownScope' 'Unknown'
        (Get-IntuneAppProtectionSentence -Leg $unknown -Form Conditional -Annual ([decimal]371.64) -NoFigure) | Should -BeExactly (Get-IntuneAppProtectionSentence -Leg $unknown -Form Conditional -Annual ([decimal]371.64))
    }

    It 'wording class guard: only the netted kind says "netted out of the savings figure" (and never with -NoFigure), only the zero kind sets the cost of Intune Plan 1 against what the downgrade would be worth' {
        $seen = 0
        foreach ($kind in $script:b2sKinds) {
            foreach ($form in @('Standalone', 'DevicesNone', 'DevicesFound')) {
                foreach ($noFigure in @($false, $true)) {
                    $splat = @{ Leg = (New-B2sLeg $kind); Form = $form; TargetName = 'Contoso Standard'; NoFigure = $noFigure }
                    $got = Get-IntuneAppProtectionSentence @splat
                    $seen++
                    if ($got -like '*netted out of the savings figure*') { ($kind -eq 'Netted' -and -not $noFigure) | Should -BeTrue -Because "$kind / $form / NoFigure=$noFigure says the netted words" }
                    if ($got -like '*would be worth*') { $kind | Should -BeExactly 'Zero' -Because "$kind / $form / NoFigure=$noFigure compares the cost with a worth" }
                }
            }
        }
        $seen | Should -Be 72 -Because 'twelve kinds, three forms, both switch positions: nothing dropped out of the sweep'
    }

    It 'words the figure of a card that books nothing as a comparison, with no label the euro badge matches' {
        $text = Get-IntuneAppProtectionSentence -Leg (New-B2sLeg 'UnknownScope' 'Unknown') -Form Conditional -Annual ([decimal]371.64)
        $text | Should -BeExactly (' Once app-protection requirements are checked and none applies, this downgrade would be worth about ' + $script:b2sEur + ([decimal]371.64).ToString('N2') + '/yr -- shown for comparison only, not booked here.')
        $text | Should -Not -Match '(?i)potential annual savings|savings:|\bsaves\b'
        (Get-IntuneAppProtectionSentence -Leg (New-B2sLeg 'UnknownScope' 'Unknown') -Form Conditional) | Should -BeExactly '' -Because 'no figure, no sentence'
        # only a saving that is withheld has a comparison figure: every other kind says what it says on its own, whatever figure is handed in
        foreach ($other in @($script:b2sKinds | Where-Object { $_ -notin @('UnknownScope', 'UnknownOther') })) {
            (Get-IntuneAppProtectionSentence -Leg (New-B2sLeg $other) -Form Conditional -Annual ([decimal]371.64)) | Should -BeExactly '' -Because "$other has no comparison figure"
        }
        (Get-IntuneAppProtectionSentence -Leg (New-B2sLeg 'UnknownOther' 'Unknown') -Form Conditional -Annual ([decimal]371.64)) | Should -BeLike ' Once app-protection requirements are checked and none applies, this downgrade would be worth about */yr -- shown for comparison only, not booked here.'
    }

    It 'words 225''s note by the state of the evidence, and keeps today''s text for NOT RUN' -ForEach @(
        @{ State = 'NotRun'; Text = 'No Intune device management (MDM) was found, and Intune app protection without enrollment (MAM) was not assessed.' }
        @{ State = 'Absent'; Text = 'No Intune device management (MDM) was found, and no Intune app protection or app configuration policy is configured in this tenant.' }
        @{ State = 'Present'; Text = 'No Intune device management (MDM) was found, but Intune app protection policies exist in this tenant.' }
        @{ State = 'Unknown'; Text = 'No Intune device management (MDM) was found, and Intune app protection could not be checked this run.' }
    ) {
        (Get-IntuneAppProtectionSentence -Leg @{ State = $State } -Form Shelfware) | Should -BeExactly $Text
        # a null state and text read NOT RUN: the text of today
        (Get-IntuneAppProtectionSentence -Leg $null -Form Shelfware) | Should -BeExactly 'No Intune device management (MDM) was found, and Intune app protection without enrollment (MAM) was not assessed.'
    }

    It 'folds the zero-device fact into ONE sentence where one fits, and into the owner''s text where it does not: <Kind>' -ForEach @(
        @{ Kind = 'Absent'; Text = ' No Intune-enrolled devices were found for this account and no Intune app protection or app configuration policy is configured in this tenant, so no Intune dependency was detected.' }
        @{ Kind = 'NotCovered'; Text = ' No Intune-enrolled devices were found for this account, and Intune app protection policies exist in this tenant, but none is assigned to this account.' }
        @{ Kind = 'Possible'; Text = ' No Intune-enrolled devices were found for this account, but an Intune app protection policy exists in this tenant and whether it applies to this account could not be determined, so confirm it before downgrading.' }
        @{ Kind = 'PossibleSurvivor'; Text = ' No Intune-enrolled devices were found for this account, and an Intune app protection policy exists in this tenant, but another license on this account keeps providing Intune after this downgrade.' }
        @{ Kind = 'Survivor'; Text = ' No Intune-enrolled devices were found for this account, and Intune app protection applies to it, but another license on this account keeps providing Intune after this downgrade.' }
        @{ Kind = 'Netted'; Text = ' No Intune-enrolled devices were found for this account, but Intune app protection applies to it, so this comparison keeps that protection through Intune Plan 1 (<P>, netted out of the savings figure).' }
        @{ Kind = 'Zero'; Text = ' No Intune-enrolled devices were found for this account, but Intune app protection applies to it, and keeping that protection through Intune Plan 1 (<P>) would cost at least as much as this downgrade would be worth.' }
        @{ Kind = 'NeedsPlan1'; Text = ' No Intune-enrolled devices were found for this account, but Intune app protection applies to it, and keeping that protection after this downgrade would need Intune Plan 1 (<P>).' }
        @{ Kind = 'NoPrice'; Text = ' No Intune-enrolled devices were found for this account, but Intune app protection applies to it, and Intune Plan 1 has no list price on file, so the cost of keeping it could not be netted and no saving is counted.' }
        @{ Kind = 'UnknownScope'; Text = ' No Intune-enrolled devices were found for this account. App-protection requirements could not be checked because the required permission has not been consented. Complete consent and rerun before acting on this downgrade.' }
        @{ Kind = 'UnknownOther'; Text = ' No Intune-enrolled devices were found for this account, but Intune app protection policies could not be read completely this run, so app-protection requirements could not be checked. Rerun before acting on this downgrade.' }
        @{ Kind = 'UnknownSurvivor'; Text = ' No Intune-enrolled devices were found for this account, and Intune app protection policies could not be read this run, but another license on this account keeps providing Intune after this downgrade.' }
    ) {
        $got = Get-IntuneAppProtectionSentence -Leg (New-B2sLeg $Kind) -Form DevicesNone -TargetName 'Office 365 E1'
        $got | Should -BeExactly $Text.Replace('<P>', $script:b2sP)
        foreach ($sentence in (Get-B2sSentences $got)) {
            $sentence | Should -MatchExactly '^[A-Z0-9]'
            (Get-B2sWords $sentence) | Should -BeLessOrEqual 40 -Because $sentence
        }
    }

    It 'folds the enrolled-device fact into the sentence of the netted and the figure-free card only; every other kind keeps the device sentence as it is' -ForEach @(
        @{ Kind = 'Netted'; Text = ', and Intune app protection also applies, so this comparison keeps both through Intune Plan 1 (<P>, netted out of the savings figure).' }
        @{ Kind = 'NeedsPlan1'; Text = ', and Intune app protection also applies, so keeping both after this downgrade would need Intune Plan 1 (<P>).' }
        @{ Kind = 'Absent'; Text = '' }
        @{ Kind = 'NotCovered'; Text = '' }
        @{ Kind = 'Possible'; Text = '' }
        @{ Kind = 'PossibleSurvivor'; Text = '' }
        @{ Kind = 'Survivor'; Text = '' }
        @{ Kind = 'Zero'; Text = '' }
        @{ Kind = 'NoPrice'; Text = '' }
        @{ Kind = 'UnknownScope'; Text = '' }
    ) {
        (Get-IntuneAppProtectionSentence -Leg (New-B2sLeg $Kind) -Form DevicesFound) | Should -BeExactly $Text.Replace('<P>', $script:b2sP)
    }

    It 'reads a leg that is a typed Dictionary[string,object] the way it reads a hashtable, in every form (a member call on a cast variable throws for one): <Kind>' -ForEach @(
        @{ Kind = 'Absent' }, @{ Kind = 'Possible' }, @{ Kind = 'PossibleSurvivor' }, @{ Kind = 'Netted' }, @{ Kind = 'Zero' }, @{ Kind = 'NeedsPlan1' }, @{ Kind = 'UnknownScope' }, @{ Kind = 'UnknownOther' }, @{ Kind = 'UnknownSurvivor' }
    ) {
        $typedLeg = [System.Collections.Generic.Dictionary[string, object]]::new()
        $typedLeg['State'] = 'Present'; $typedLeg['Kind'] = $Kind; $typedLeg['MonthlyPrice'] = [decimal]6.90
        $plainLeg = New-B2sLeg $Kind
        (Get-IntuneAppProtectionSentence -Leg $plainLeg -TargetName 'Contoso Standard') | Should -Not -BeNullOrEmpty -Because 'non-vacuity: the hashtable leg has a sentence'
        foreach ($form in @('Standalone', 'DevicesNone', 'DevicesFound')) {
            $script:typedAnswer = $null
            { $script:typedAnswer = Get-IntuneAppProtectionSentence -Leg $typedLeg -Form $form -TargetName 'Contoso Standard' } | Should -Not -Throw -Because $form
            $script:typedAnswer | Should -BeExactly (Get-IntuneAppProtectionSentence -Leg $plainLeg -Form $form -TargetName 'Contoso Standard') -Because "$Kind in the $form form"
        }
        $script:typedAnswer = $null
        { $script:typedAnswer = Get-IntuneAppProtectionSentence -Leg $typedLeg -Form Conditional -Annual ([decimal]371.64) } | Should -Not -Throw
        $script:typedAnswer | Should -BeExactly (Get-IntuneAppProtectionSentence -Leg $plainLeg -Form Conditional -Annual ([decimal]371.64))
        $typedState = [System.Collections.Generic.Dictionary[string, object]]::new()
        $typedState['State'] = 'Absent'
        (Get-IntuneAppProtectionSentence -Leg $typedState -Form Shelfware) | Should -BeExactly (Get-IntuneAppProtectionSentence -Leg @{ State = 'Absent' } -Form Shelfware)
    }

    It 'words an UnknownReach in two sentences that name what is true and what to do: Standalone, DevicesNone, and the Conditional comparison (owner 2026-11-07)' {
        $leg = New-B2sLeg 'UnknownReach'
        $standalone = Get-IntuneAppProtectionSentence -Leg $leg -TargetName 'Contoso Standard'
        $standalone | Should -BeExactly ' Intune app protection policies exist in this tenant, but whether one applies to this account could not be established because their assignments or group members were only partly read. Rerun before acting on this downgrade.'
        $none = Get-IntuneAppProtectionSentence -Leg $leg -Form DevicesNone -TargetName 'Contoso Standard'
        $none | Should -BeExactly ' No Intune-enrolled devices were found for this account, and Intune app protection policies exist in this tenant, but whether one applies to this account could not be established because their assignments or group members were only partly read. Rerun before acting on this downgrade.'
        foreach ($text in @($standalone, $none)) {
            foreach ($sentence in (Get-B2sSentences $text)) {
                $sentence | Should -MatchExactly '^[A-Z0-9]'
                (Get-B2sWords $sentence) | Should -BeLessOrEqual 40 -Because $sentence
            }
            $text | Should -Not -Match '(?i)potential annual savings|saves|frees?|/yr|;' -Because 'a card that books nothing carries no booking voice'
        }
        $conditional = Get-IntuneAppProtectionSentence -Leg $leg -Form Conditional -Annual ([decimal]371.64)
        $conditional | Should -Match 'would be worth about .371[.,]64/yr -- shown for comparison only, not booked here\.$' -Because 'the figure of a withheld card is a comparison'
        $conditional | Should -Not -Match '(?i)potential annual savings'
        # Control: a kind that books keeps the Conditional form empty.
        (Get-IntuneAppProtectionSentence -Leg (New-B2sLeg 'Possible') -Form Conditional -Annual ([decimal]371.64)) | Should -BeExactly ''
    }

    It 'is exported by Helpers, and no scenario carries a second copy of its wording' {
        (Get-Module Helpers).ExportedFunctions.ContainsKey('Get-IntuneAppProtectionSentence') | Should -BeTrue
        foreach ($file in @('260-BizPremiumSecurityWaste.ps1', '255-E3ToE1Downgrade.ps1', '225-IntuneShelfware.ps1', '256-ExoOnlyDowngrade.ps1')) {
            $source = Get-Content -Raw -LiteralPath "$PSScriptRoot\..\scenarios\$file"
            $source | Should -Match 'Get-IntuneAppProtectionSentence|Get-IntuneDependencyFinding' -Because "$file reads the wording source"
            $source | Should -Not -Match 'app configuration policy is configured in this tenant' -Because "$file carries no copy of the wording"
            $source | Should -Not -Match 'could not be checked because the required permission' -Because "$file carries no copy of the owner's text"
        }
    }
}

Describe 'Get-IntuneDependencyFinding -- the Intune sentence of the E3 to E1 card, with the app-protection state folded in once the collector ran' {
    BeforeAll {
        $script:b2fEur = [string][char]0x20AC
        $script:b2fP = $script:b2fEur + ([decimal]6.90).ToString('N2') + '/mo'
        function script:New-B2fLeg { param([string]$Kind, [string]$State = 'Present') @{ State = $State; Kind = $Kind; MonthlyPrice = [decimal]6.90 } }
        $script:b2fZero = ' No Intune-enrolled devices were found for this account, so no device-management (MDM) dependency was detected, but Intune app protection without enrollment (MAM) was not assessed.'
        $script:b2fPositive = ' Office 365 E1 includes no Intune: 3 Intune-enrolled devices were found for this account, so device management would need to be replaced (for example a standalone Intune Plan 1) before this downgrade.'
        $script:b2fOne = ' Office 365 E1 includes no Intune: 1 Intune-enrolled device was found for this account, so device management would need to be replaced (for example a standalone Intune Plan 1) before this downgrade.'
        $script:b2fFailed = ' The Intune device inventory could not be collected this run, so device-management dependency could not be checked -- review whether this account manages devices through Intune before downgrading.'
        $script:b2fDeviceOnly = ' No Intune-enrolled devices were found for this account, so no device-management (MDM) dependency was detected.'
        $script:b2fCtx0 = [pscustomobject]@{ ManagedDeviceCount = 0 }
        $script:b2fCtx3 = [pscustomobject]@{ ManagedDeviceCount = 3 }
        $script:b2fCtx1 = [pscustomobject]@{ ManagedDeviceCount = 1 }
    }

    It 'keeps today''s three sentences byte for byte when the collector has not run: no leg, a NOT RUN leg, and a leg with no kind' -ForEach @(
        @{ Name = 'no leg'; Leg = $null }
        @{ Name = 'a NOT RUN leg'; Leg = @{ State = 'NotRun'; Kind = '' } }
        @{ Name = 'a leg with no state at all'; Leg = @{ Kind = '' } }
    ) {
        $params = @{}
        if ($null -ne $Leg) { $params.Leg = $Leg; $params.TargetName = 'Office 365 E1' }
        (Get-IntuneDependencyFinding -Ctx $script:b2fCtx0 -Tenant @{ ManagedDevicesLoaded = $true } @params) | Should -BeExactly $script:b2fZero
        (Get-IntuneDependencyFinding -Ctx $script:b2fCtx0 -Tenant @{} @params) | Should -BeExactly $script:b2fZero -Because 'an absent ManagedDevicesLoaded key still reads as loaded'
        (Get-IntuneDependencyFinding -Ctx $script:b2fCtx3 -Tenant @{ ManagedDevicesLoaded = $true } @params) | Should -BeExactly $script:b2fPositive
        (Get-IntuneDependencyFinding -Ctx $script:b2fCtx1 -Tenant @{ ManagedDevicesLoaded = $true } @params) | Should -BeExactly $script:b2fOne
        (Get-IntuneDependencyFinding -Ctx $script:b2fCtx0 -Tenant @{ ManagedDevicesLoaded = $false } @params) | Should -BeExactly $script:b2fFailed
    }

    It 'with no devices, folds the state into the device sentence: <Kind>' -ForEach @(
        @{ Kind = 'Absent' }, @{ Kind = 'NotCovered' }, @{ Kind = 'Possible' }, @{ Kind = 'PossibleSurvivor' }, @{ Kind = 'Survivor' }, @{ Kind = 'Netted' }, @{ Kind = 'Zero' }, @{ Kind = 'NeedsPlan1' }, @{ Kind = 'NoPrice' },
        @{ Kind = 'UnknownScope' }, @{ Kind = 'UnknownOther' }, @{ Kind = 'UnknownSurvivor' }
    ) {
        $leg = New-B2fLeg $Kind
        $got = Get-IntuneDependencyFinding -Ctx $script:b2fCtx0 -Tenant @{ ManagedDevicesLoaded = $true } -Leg $leg -TargetName 'Office 365 E1'
        $got | Should -BeExactly (Get-IntuneAppProtectionSentence -Leg $leg -Form DevicesNone -TargetName 'Office 365 E1')
        $got | Should -Not -BeLike '*without enrollment*' -Because 'the clause "not assessed" is false once the collector has run'
        # a null count and an absent flag read the same way as ever
        (Get-IntuneDependencyFinding -Ctx ([pscustomobject]@{ ManagedDeviceCount = $null }) -Tenant @{} -Leg $leg -TargetName 'Office 365 E1') | Should -BeExactly $got
    }

    It 'with enrolled devices, keeps the device sentence, and folds the app-protection fact into it only when the deduction is owed (Netted)' {
        $netted = Get-IntuneDependencyFinding -Ctx $script:b2fCtx3 -Tenant @{ ManagedDevicesLoaded = $true } -Leg (New-B2fLeg 'Netted') -TargetName 'Office 365 E1'
        $netted | Should -BeExactly (' Office 365 E1 includes no Intune: 3 Intune-enrolled devices were found for this account, and Intune app protection also applies, so this comparison keeps both through Intune Plan 1 (' + $script:b2fP + ', netted out of the savings figure).')
        $netted | Should -Not -BeLike '*would need to be replaced*'
        (@($netted.Trim() -csplit '(?<=[.!?])\s+(?=[A-Z0-9])').Count) | Should -Be 1 -Because 'one sentence'
        (@($netted -split '\s+' | Where-Object { $_ }).Count) | Should -BeLessOrEqual 40
        $one = Get-IntuneDependencyFinding -Ctx $script:b2fCtx1 -Tenant @{ ManagedDevicesLoaded = $true } -Leg (New-B2fLeg 'Netted') -TargetName 'Office 365 E1'
        $one | Should -BeLike ' Office 365 E1 includes no Intune: 1 Intune-enrolled device was found for this account, and Intune app protection also applies,*'
        foreach ($kind in @('Absent', 'NotCovered', 'PossibleSurvivor', 'Survivor')) {
            (Get-IntuneDependencyFinding -Ctx $script:b2fCtx3 -Tenant @{ ManagedDevicesLoaded = $true } -Leg (New-B2fLeg $kind) -TargetName 'Office 365 E1') | Should -BeExactly $script:b2fPositive -Because "$kind adds nothing to a seat whose enrolled devices are the dependency"
        }
    }

    It 'with enrolled devices, a figure-free leg folds into the device sentence without the netted words: NeedsPlan1 says what keeping Intune takes, and Netted on a card with no figure reads the same' {
        foreach ($kind in @('NeedsPlan1', 'Netted')) {
            $leg = New-B2fLeg $kind
            $got = Get-IntuneDependencyFinding -Ctx $script:b2fCtx3 -Tenant @{ ManagedDevicesLoaded = $true } -Leg $leg -TargetName 'Office 365 E1'
            if ($kind -eq 'NeedsPlan1') {
                $got | Should -BeExactly (' Office 365 E1 includes no Intune: 3 Intune-enrolled devices were found for this account, and Intune app protection also applies, so keeping both after this downgrade would need Intune Plan 1 (' + $script:b2fP + ').')
                $got | Should -Not -BeLike '*netted out of*'
                (@($got.Trim() -csplit '(?<=[.!?])\s+(?=[A-Z0-9])').Count) | Should -Be 1 -Because 'one sentence'
                (@($got -split '\s+' | Where-Object { $_ }).Count) | Should -BeLessOrEqual 40
            } else {
                $got | Should -BeLike '*netted out of the savings figure*' -Because 'non-vacuity: the netted leg of a card that prints a figure'
            }
        }
    }

    It 'with enrolled devices, adds the standalone sentence where the card''s figure or confidence moves on the evidence: <Kind>' -ForEach @(
        @{ Kind = 'Possible' }, @{ Kind = 'Zero' }, @{ Kind = 'NoPrice' }, @{ Kind = 'UnknownScope' }, @{ Kind = 'UnknownOther' }, @{ Kind = 'UnknownSurvivor' }
    ) {
        $leg = New-B2fLeg $Kind
        $got = Get-IntuneDependencyFinding -Ctx $script:b2fCtx3 -Tenant @{ ManagedDevicesLoaded = $true } -Leg $leg -TargetName 'Office 365 E1'
        $got | Should -BeExactly ($script:b2fPositive + (Get-IntuneAppProtectionSentence -Leg $leg -TargetName 'Office 365 E1'))
    }

    It 'with enrolled devices or a failed inventory, an UnknownReach adds the standalone sentence (the figure and confidence move on it)' {
        $leg = New-B2fLeg 'UnknownReach'
        $standalone = Get-IntuneAppProtectionSentence -Leg $leg -TargetName 'Office 365 E1'
        $standalone | Should -Not -BeNullOrEmpty
        (Get-IntuneDependencyFinding -Ctx $script:b2fCtx3 -Tenant @{ ManagedDevicesLoaded = $true } -Leg $leg -TargetName 'Office 365 E1') | Should -BeExactly ($script:b2fPositive + $standalone)
        (Get-IntuneDependencyFinding -Ctx $script:b2fCtx0 -Tenant @{ ManagedDevicesLoaded = $false } -Leg $leg -TargetName 'Office 365 E1') | Should -BeExactly ($script:b2fFailed + $standalone)
        (Get-IntuneDependencyFinding -Ctx $script:b2fCtx0 -Tenant @{ ManagedDevicesLoaded = $true } -Leg $leg -TargetName 'Office 365 E1') | Should -BeExactly (Get-IntuneAppProtectionSentence -Leg $leg -Form DevicesNone -TargetName 'Office 365 E1')
    }

    It 'with a failed device inventory, keeps today''s sentence and appends the standalone sentence for every kind: <Kind>' -ForEach @(
        @{ Kind = 'Absent' }, @{ Kind = 'NotCovered' }, @{ Kind = 'Possible' }, @{ Kind = 'PossibleSurvivor' }, @{ Kind = 'Survivor' }, @{ Kind = 'Netted' }, @{ Kind = 'Zero' }, @{ Kind = 'NeedsPlan1' }, @{ Kind = 'NoPrice' },
        @{ Kind = 'UnknownScope' }, @{ Kind = 'UnknownOther' }, @{ Kind = 'UnknownSurvivor' }
    ) {
        $leg = New-B2fLeg $Kind
        $got = Get-IntuneDependencyFinding -Ctx $script:b2fCtx0 -Tenant @{ ManagedDevicesLoaded = $false } -Leg $leg -TargetName 'Office 365 E1'
        $got | Should -BeExactly ($script:b2fFailed + (Get-IntuneAppProtectionSentence -Leg $leg -TargetName 'Office 365 E1'))
    }

    It 'folds in the state without ever throwing, under strict mode, for a leg that is a bare hashtable' {
        Set-StrictMode -Version Latest
        try {
            { Get-IntuneDependencyFinding -Ctx $script:b2fCtx0 -Tenant @{} -Leg @{ State = 'Present' } } | Should -Not -Throw
            (Get-IntuneDependencyFinding -Ctx $script:b2fCtx0 -Tenant @{} -Leg @{ State = 'Present' }) | Should -BeExactly $script:b2fDeviceOnly
        } finally { Set-StrictMode -Off }
    }

    It 'never falls back to "Intune app protection without enrollment (MAM) was not assessed" once the collector ran: no state but NOT RUN yields it, for any kind, any device count and a failed inventory' {
        $notAssessed = '*was not assessed*'
        $states = @('Absent', 'Present', 'Unknown')
        $kinds = @('', 'Absent', 'NotCovered', 'Possible', 'PossibleSurvivor', 'Survivor', 'Netted', 'Zero', 'NeedsPlan1', 'NoPrice', 'UnknownScope', 'UnknownOther', 'UnknownSurvivor')
        $cases = 0
        foreach ($state in $states) {
            foreach ($kind in $kinds) {
                $leg = @{ State = $state; Kind = $kind; MonthlyPrice = [decimal]6.90 }
                foreach ($tenant in @(@{ ManagedDevicesLoaded = $true }, @{}, @{ ManagedDevicesLoaded = $false })) {
                    foreach ($account in @($script:b2fCtx0, $script:b2fCtx1, $script:b2fCtx3)) {
                        $cases++
                        (Get-IntuneDependencyFinding -Ctx $account -Tenant $tenant -Leg $leg -TargetName 'Office 365 E1') | Should -Not -BeLike $notAssessed -Because "state $state, kind [$kind], $($account.ManagedDeviceCount) devices, tenant [$($tenant.Keys -join ',')]"
                    }
                }
            }
        }
        $cases | Should -Be 351 -Because 'nothing dropped out of the sweep (three states, thirteen kinds, three tenants, three accounts)'
        # the control: the one state that does say it
        (Get-IntuneDependencyFinding -Ctx $script:b2fCtx0 -Tenant @{} -Leg @{ State = 'NotRun'; Kind = '' }) | Should -BeLike $notAssessed
        (Get-IntuneDependencyFinding -Ctx $script:b2fCtx0 -Tenant @{}) | Should -BeLike $notAssessed
    }

    It 'says only what is true when the collector ran and the leg has no kind (a source without Intune): the device finding, no claim about app protection' {
        foreach ($state in @('Absent', 'Present', 'Unknown')) {
            $leg = @{ State = $state; Kind = '' }
            (Get-IntuneDependencyFinding -Ctx $script:b2fCtx0 -Tenant @{ ManagedDevicesLoaded = $true } -Leg $leg -TargetName 'Office 365 E1') | Should -BeExactly $script:b2fDeviceOnly -Because $state
            (Get-IntuneDependencyFinding -Ctx $script:b2fCtx3 -Tenant @{ ManagedDevicesLoaded = $true } -Leg $leg -TargetName 'Office 365 E1') | Should -BeExactly $script:b2fPositive -Because "$state with enrolled devices: the device sentence stands"
            (Get-IntuneDependencyFinding -Ctx $script:b2fCtx0 -Tenant @{ ManagedDevicesLoaded = $false } -Leg $leg -TargetName 'Office 365 E1') | Should -BeExactly $script:b2fFailed -Because "$state with the inventory failed"
        }
    }

    It 'reads a leg that is a typed Dictionary[string,object] the way it reads a hashtable (a member call on a cast variable throws for one)' {
        foreach ($kind in @('Netted', 'Possible', 'PossibleSurvivor', 'UnknownScope')) {
            $typedLeg = [System.Collections.Generic.Dictionary[string, object]]::new()
            $typedLeg['State'] = 'Present'; $typedLeg['Kind'] = $kind; $typedLeg['MonthlyPrice'] = [decimal]6.90
            $plainLeg = New-B2fLeg $kind
            foreach ($account in @($script:b2fCtx0, $script:b2fCtx3)) {
                $script:typedFinding = $null
                { $script:typedFinding = Get-IntuneDependencyFinding -Ctx $account -Tenant @{ ManagedDevicesLoaded = $true } -Leg $typedLeg -TargetName 'Office 365 E1' } | Should -Not -Throw -Because $kind
                $script:typedFinding | Should -BeExactly (Get-IntuneDependencyFinding -Ctx $account -Tenant @{ ManagedDevicesLoaded = $true } -Leg $plainLeg -TargetName 'Office 365 E1') -Because "$kind, $($account.ManagedDeviceCount) devices"
            }
        }
    }
}
