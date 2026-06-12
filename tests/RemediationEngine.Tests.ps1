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
