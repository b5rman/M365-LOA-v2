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
}
