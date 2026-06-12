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
