# TagDisplay.Tests.ps1 -- shared tag label/style source of truth
BeforeAll { Import-Module "$PSScriptRoot\..\modules\TagDisplay.psm1" -Force }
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
    # This scans the live scenario files for every way a Tag literal can reach a
    # Recommendation: (1) a plain rec-level .Tag = 'X' assignment, (2) a conditional
    # .Tag = if (...) { 'X' } else { 'Y' } assignment (both branches, e.g. 150's CPC tags --
    # invisible to a plain single-quote regex since no quote follows '='), and (3) the
    # scenario-level top `Tag = 'X'` hashtable key, which ScenarioEngine backfills onto any
    # rec that leaves its own .Tag unset.
    BeforeAll {
        $script:scenarioTagRx     = "\.Tag\s*=\s*'([A-Z0-9_]+)'"
        $script:scenarioCondTagRx = "\.Tag\s*=\s*if\b[^\n]*?\{\s*'([A-Z0-9_]+)'\s*\}\s*else\s*\{\s*'([A-Z0-9_]+)'\s*\}"
        $script:scenarioTopTagRx  = "^\s*Tag\s*=\s*'([A-Z0-9_]+)'"

        function script:Get-AllEmittedScenarioTags {
            $seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            foreach ($file in (Get-ChildItem "$PSScriptRoot\..\scenarios" -Filter '*.ps1')) {
                foreach ($l in (Get-Content $file.FullName)) {
                    $m = [regex]::Match($l, $script:scenarioTagRx)
                    if ($m.Success) { [void]$seen.Add($m.Groups[1].Value) }
                    $cm = [regex]::Match($l, $script:scenarioCondTagRx)
                    if ($cm.Success) { [void]$seen.Add($cm.Groups[1].Value); [void]$seen.Add($cm.Groups[2].Value) }
                    $sm = [regex]::Match($l, $script:scenarioTopTagRx)
                    if ($sm.Success) { [void]$seen.Add($sm.Groups[1].Value) }
                }
            }
            return $seen
        }
    }

    It 'Finds a substantial number of distinct emitted tags (scan sanity check)' {
        # Guards against a regex/path regression silently making this test vacuously pass.
        (Get-AllEmittedScenarioTags).Count | Should -BeGreaterThan 100
    }

    It 'Every emitted tag has a DisplayMap entry -- no allow-listed gaps exist as of this review' {
        $emitted = Get-AllEmittedScenarioTags
        $missing = @($emitted | Where-Object { -not $script:td.DisplayMap.ContainsKey($_) })
        $missing | Should -BeNullOrEmpty -Because "these scenario-emitted tags render no heatmap bubble: $($missing -join ', ')"
    }
}
