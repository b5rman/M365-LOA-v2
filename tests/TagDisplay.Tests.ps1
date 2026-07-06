# TagDisplay.Tests.ps1 -- shared tag label/style source of truth
BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\TagDisplay.psm1" -Force
    Import-Module "$PSScriptRoot\ScenarioTagScanner.psm1" -Force
}
Describe 'Get-LoaTagDisplay' {
    BeforeAll { $script:td = Get-LoaTagDisplay }
    It 'Returns non-empty display map, palette, assignment and style map' {
        $script:td.DisplayMap.Count | Should -BeGreaterThan 100
        $script:td.Palette.Count | Should -BeGreaterThan 5
        $script:td.ColorAssignment.Count | Should -BeGreaterThan 80
        $script:td.StyleMap.Count | Should -Be $script:td.ColorAssignment.Count
    }
    It 'Every color assignment references an existing palette key' {
        foreach ($k in $script:td.ColorAssignment.Keys) {
            $script:td.Palette.ContainsKey($script:td.ColorAssignment[$k]) | Should -BeTrue -Because $k
        }
    }
    It 'Every display-map tag has a color assignment (lockstep)' {
        foreach ($k in $script:td.DisplayMap.Keys) {
            $script:td.ColorAssignment.ContainsKey($k) | Should -BeTrue -Because "$k has a label but no color"
        }
    }
}

Describe 'Review 2026-07 -- reverse lockstep: every scenario-emitted tag has a DisplayMap entry' {
    # A tag missing from DisplayMap silently renders no heatmap bubble for that finding --
    # a real historical bug class (audited 2026-06-12, 15 tags found missing at the time).
    # Get-AllEmittedScenarioTags (ScenarioTagScanner.psm1, shared with RemediationEngine
    # .Tests.ps1's drift guard) scans the live scenario files for every way a Tag literal
    # can reach a Recommendation: a plain rec-level .Tag = 'X' assignment, a conditional
    # .Tag = if (...) { 'X' } else { 'Y' } assignment (both branches, e.g. 150's CPC tags),
    # and the scenario-level top `Tag = 'X'` hashtable key that ScenarioEngine backfills
    # onto any rec that leaves its own .Tag unset. Scanned ONCE here and cached -- both
    # It blocks below reuse the same result rather than re-scanning every file twice.
    BeforeAll {
        # Fetched directly rather than relying on the sibling 'Get-LoaTagDisplay' Describe's
        # $script:td -- Pester happens to run Describes in file order today, but this block
        # must not depend on that (test randomization or reordering would otherwise turn
        # into a null-reference instead of a clear failure).
        $script:tagDisplayLocal = Get-LoaTagDisplay
        $script:emittedTags = Get-AllEmittedScenarioTags -ScenarioDir "$PSScriptRoot\..\scenarios"
    }

    It 'Finds a substantial number of distinct emitted tags (scan sanity check)' {
        # Guards against a regex/path regression silently making this test vacuously pass.
        $script:emittedTags.Count | Should -BeGreaterThan 100
    }

    It 'Every emitted tag has a DisplayMap entry -- no allow-listed gaps exist as of this review' {
        $missing = @($script:emittedTags | Where-Object { -not $script:tagDisplayLocal.DisplayMap.ContainsKey($_) })
        $missing | Should -BeNullOrEmpty -Because "these scenario-emitted tags render no heatmap bubble: $($missing -join ', ')"
    }
}
