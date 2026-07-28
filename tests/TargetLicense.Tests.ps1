BeforeAll {
    $script:RepoRoot = Split-Path $PSScriptRoot -Parent
    # Production order: Helpers into the session + Initialize FIRST, then TargetLicense.
    # This makes TargetLicense's guard find Get-SkuMonthlyPrice already present (no nested
    # re-import), so its internal calls resolve to the SAME initialized Helpers instance.
    Import-Module "$script:RepoRoot\modules\Helpers.psm1" -Force -DisableNameChecking
    $script:Sku = Initialize-SkuData -ScriptRoot $script:RepoRoot -WarningAction SilentlyContinue
    Import-Module "$script:RepoRoot\modules\TargetLicense.psm1" -Force -DisableNameChecking
}

Describe 'TargetLicense module scaffold' {
    It 'imports and the Helpers dependency guard leaves Get-SkuMonthlyPrice resolvable with real prices' {
        (Get-Command Get-SkuMonthlyPrice -ErrorAction SilentlyContinue) | Should -Not -BeNullOrEmpty
        (Get-SkuMonthlyPrice 'STANDARDPACK') | Should -Be ([decimal]8.70)
    }

    It 'exposes the section-3.4 locked disclaimer as an ASCII constant with no directive wording' {
        $d = InModuleScope TargetLicense { $script:TargetLicenseDisclaimer }
        $d | Should -BeLike 'Base-license view only.*'
        $d | Should -BeLike '*Do not add*Optimization Potential*'
        $d | Should -BeLike '*Committed = base moves this plan already packages*'
        $d | Should -Not -Match 'recommend'
        # ASCII-only: no byte above 0x7F (no em-dash, no EUR glyph, no smart quotes)
        (($d.ToCharArray() | Where-Object { [int][char]$_ -gt 127 }) | Measure-Object).Count | Should -Be 0
    }

    It 'dependency guard imports Helpers itself in a clean session (guard branch exercised)' {
        # Neither test above can fail if the guard block is deleted: BeforeAll imports Helpers
        # into THIS session BEFORE TargetLicense, so Get-SkuMonthlyPrice resolves from that
        # import no matter what the module does (the RED run passed test 1 with the module
        # absent entirely). A clean child pwsh holds no Helpers, so the guard's Import-Module
        # branch is the ONLY thing that can make the module's call sites resolve.
        #
        # Probe INSIDE TargetLicense's own session state, not the caller's: a nested import
        # without -Global is by design invisible to the caller, and that module scope is
        # exactly where the Get-SkuMonthlyPrice / Get-ComplianceNettingAddon call sites run.
        # Child-script idiom (not -Command) mirrors tests/ExcelWriter.Tests.ps1:749 and keeps
        # the interpolated path out of the shell's hands.
        $modPath = (Resolve-Path "$PSScriptRoot\..\modules\TargetLicense.psm1").Path
        $childPath = Join-Path ([System.IO.Path]::GetTempPath()) ("loa-tl-guard-{0}.ps1" -f [guid]::NewGuid().ToString('N').Substring(0, 8))
        $childBody = @'
# Precondition: prove the child session is genuinely clean before the import under test.
'PRE-HELPERS:' + [bool](Get-Module Helpers)
Import-Module '__MODPATH__' -DisableNameChecking -WarningAction SilentlyContinue
& (Get-Module TargetLicense) { 'GUARD-RESOLVES:' + [bool](Get-Command Get-SkuMonthlyPrice -ErrorAction SilentlyContinue) }
'@
        Set-Content -Path $childPath -Value $childBody.Replace('__MODPATH__', $modPath) -Encoding UTF8
        try {
            $probe = pwsh -NoProfile -NonInteractive -File $childPath
            $probe | Should -Contain 'PRE-HELPERS:False'
            $probe | Should -Contain 'GUARD-RESOLVES:True'
        } finally {
            Remove-Item $childPath -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'Resolve-SkuCanonical' {
    It 'resolves a known alias to its canonical base' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            Resolve-SkuCanonical -Held 'MICROSOFT365_E3' -SkuData $Sku | Should -Be 'SPE_E3'
            Resolve-SkuCanonical -Held 'M365_F1_COMM'    -SkuData $Sku | Should -Be 'M365_F1'
            Resolve-SkuCanonical -Held 'Office_365_E3_(no_Teams)' -SkuData $Sku | Should -Be 'ENTERPRISEPACK'
        }
    }

    It 'returns the held partnumber unchanged when no alias exists' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            Resolve-SkuCanonical -Held 'SPE_E3' -SkuData $Sku | Should -Be 'SPE_E3'
            Resolve-SkuCanonical -Held 'NOT_A_REAL_SKU' -SkuData $Sku | Should -Be 'NOT_A_REAL_SKU'
        }
    }

    It 'is null-safe when SkuData or its alias map is absent' {
        InModuleScope TargetLicense {
            Resolve-SkuCanonical -Held 'SPE_E3' -SkuData $null | Should -Be 'SPE_E3'
            Resolve-SkuCanonical -Held 'SPE_E3' -SkuData @{} | Should -Be 'SPE_E3'
        }
    }
}
