# RemediationEngine.Tests.ps1 -- Pester tests for the remediation plan engine (v0.9).
# Spec: docs/superpowers/specs/2026-06-12-remediation-plan-design.md
BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\RemediationEngine.psm1" -Force
    $script:actionsPath = "$PSScriptRoot\..\remediation\RemediationActions.json"
}

Describe 'RemediationActions.json schema' {
    BeforeAll {
        $script:raw = Get-Content $script:actionsPath -Raw | ConvertFrom-Json
    }

    It 'Has a Settings block with a positive ConfirmationOverheadMin' {
        [int]$script:raw.Settings.ConfirmationOverheadMin | Should -BeGreaterThan 0
    }

    It 'Every action entry carries the required fields with valid values' {
        foreach ($p in $script:raw.Actions.PSObject.Properties) {
            $a = $p.Value
            $a.Action          | Should -Not -BeNullOrEmpty -Because "$($p.Name) needs Action"
            [int]$a.Phase      | Should -BeIn @(1, 2, 3) -Because "$($p.Name) Phase must be 1/2/3"
            [int]$a.EffortBaseMin    | Should -BeGreaterOrEqual 0 -Because "$($p.Name)"
            [int]$a.EffortPerUserMin | Should -BeGreaterOrEqual 0 -Because "$($p.Name)"
            $a.RiskClass       | Should -BeIn @('Low', 'Medium', 'High') -Because "$($p.Name)"
            $a.Steps           | Should -Not -BeNullOrEmpty -Because "$($p.Name) needs Steps"
            ($a.Prerequisites -is [array]) | Should -BeTrue -Because "$($p.Name) Prerequisites must be an array"
        }
    }

    It 'Phase 2 entries carry a VerificationQuestion' {
        foreach ($p in $script:raw.Actions.PSObject.Properties) {
            if ([int]$p.Value.Phase -eq 2) {
                $p.Value.VerificationQuestion | Should -Not -BeNullOrEmpty -Because "$($p.Name) is verification-gated"
            }
        }
    }

    It 'Compliance-lane entries are Phase 3' {
        foreach ($p in $script:raw.Actions.PSObject.Properties) {
            if ($p.Value.PSObject.Properties['Lane'] -and $p.Value.Lane -eq 'Compliance') {
                [int]$p.Value.Phase | Should -Be 3 -Because "$($p.Name) compliance work is structural"
            }
        }
    }
}

Describe 'Import-RemediationActions' {
    It 'Loads Settings and Actions as hashtable-addressable data' {
        $data = Import-RemediationActions -Path $script:actionsPath
        $data.Settings.ConfirmationOverheadMin | Should -BeGreaterThan 0
        $data.Actions.ContainsKey('DISABLED_ACCOUNT') | Should -BeTrue
        $data.Actions['DISABLED_ACCOUNT'].Phase | Should -Be 1
    }
    It 'Throws a clear error for a missing file' {
        { Import-RemediationActions -Path 'Z:\does\not\exist.json' } | Should -Throw '*RemediationActions*'
    }
}

Describe 'Get-EngagementConfig' {
    It 'Returns the default rate when no config file exists' {
        $cfg = Get-EngagementConfig -ScriptRoot $TestDrive
        $cfg.HourlyRateEUR | Should -Be 125
    }
    It 'Reads HourlyRateEUR from LOA-Engagement.json when present' {
        '{ "HourlyRateEUR": 150 }' | Set-Content (Join-Path $TestDrive 'LOA-Engagement.json')
        (Get-EngagementConfig -ScriptRoot $TestDrive).HourlyRateEUR | Should -Be 150
    }
    It 'Falls back to the default on malformed config without throwing' {
        'not-json{{' | Set-Content (Join-Path $TestDrive 'LOA-Engagement.json')
        (Get-EngagementConfig -ScriptRoot $TestDrive).HourlyRateEUR | Should -Be 125
    }
    It 'Ignores a non-positive configured rate' {
        '{ "HourlyRateEUR": 0 }' | Set-Content (Join-Path $TestDrive 'LOA-Engagement.json')
        (Get-EngagementConfig -ScriptRoot $TestDrive).HourlyRateEUR | Should -Be 125
    }
}

Describe 'ConvertTo-RemDecimal (locale-robust CSV amounts)' {
    It 'Parses European format' { ConvertTo-RemDecimal '1.234,56' | Should -Be 1234.56 }
    It 'Parses simple comma decimal' { ConvertTo-RemDecimal '114,96' | Should -Be 114.96 }
    It 'Parses US format' { ConvertTo-RemDecimal '1,234.56' | Should -Be 1234.56 }
    It 'Parses plain dot decimal' { ConvertTo-RemDecimal '114.96' | Should -Be 114.96 }
    It 'Returns 0 for empty/null' {
        ConvertTo-RemDecimal '' | Should -Be 0
        ConvertTo-RemDecimal $null | Should -Be 0
    }
    It 'Preserves a negative European amount' { ConvertTo-RemDecimal '-114,96' | Should -Be (-114.96) }
    It 'Preserves a negative European amount with thousands separator' { ConvertTo-RemDecimal '-1.234,56' | Should -Be (-1234.56) }
    It 'Resolves bare 1.234 as a dot-decimal (documented ambiguity)' { ConvertTo-RemDecimal '1.234' | Should -Be 1.234 }
}

Describe 'Get-PackageEffortHours' {
    BeforeAll {
        $script:def = [PSCustomObject]@{ EffortBaseMin = 30; EffortPerUserMin = 3 }
    }
    It 'Computes base + per-user minutes as hours' {
        # 30 + 3*10 = 60 min = 1.0 h
        Get-PackageEffortHours -ActionDef $script:def -UserCount 10 | Should -Be 1.0
    }
    It 'Rounds UP to the next half hour' {
        # 30 + 3*11 = 63 min -> 1.5 h
        Get-PackageEffortHours -ActionDef $script:def -UserCount 11 | Should -Be 1.5
    }
    It 'Adds the confirmation overhead minutes' {
        # 30 + 3*10 + 120 = 180 min = 3.0 h
        Get-PackageEffortHours -ActionDef $script:def -UserCount 10 -ConfirmationOverheadMin 120 | Should -Be 3.0
    }
    It 'Handles zero users (base effort only)' {
        # 30 + 3*0 = 30 min -> 0.5 h
        Get-PackageEffortHours -ActionDef $script:def -UserCount 0 | Should -Be 0.5
    }
}

Describe 'Get-PaybackBand' {
    # Bands: effortEUR / (annualSavings/12) months -> green <1, gold <3, grey <12, none otherwise
    It 'Returns green when payback is under a month' {
        # 12h * 125 = 1500 EUR effort; 21483/12 = 1790/mo -> 0.84 months
        Get-PaybackBand -EffortHours 12 -HourlyRateEUR 125 -AnnualSavingsEUR 21483 | Should -Be 'green'
    }
    It 'Returns gold when payback is under a quarter' {
        # 18h * 125 = 2250; 12000/12 = 1000/mo -> 2.25 months
        Get-PaybackBand -EffortHours 18 -HourlyRateEUR 125 -AnnualSavingsEUR 12000 | Should -Be 'gold'
    }
    It 'Returns grey when payback is under a year' {
        # 10h * 125 = 1250; 2400/12 = 200/mo -> 6.25 months
        Get-PaybackBand -EffortHours 10 -HourlyRateEUR 125 -AnnualSavingsEUR 2400 | Should -Be 'grey'
    }
    It 'Returns none when payback exceeds a year' {
        # 20h * 125 = 2500; 1200/12 = 100/mo -> 25 months
        Get-PaybackBand -EffortHours 20 -HourlyRateEUR 125 -AnnualSavingsEUR 1200 | Should -Be 'none'
    }
    It 'Returns none for zero savings (compliance lane)' {
        Get-PaybackBand -EffortHours 5 -HourlyRateEUR 125 -AnnualSavingsEUR 0 | Should -Be 'none'
    }
    It 'Exact one-month boundary lands in gold (bands are strict less-than)' {
        # 8h * 125 = 1000; 12000/12 = 1000/mo -> exactly 1.0 month
        Get-PaybackBand -EffortHours 8 -HourlyRateEUR 125 -AnnualSavingsEUR 12000 | Should -Be 'gold'
    }
}
