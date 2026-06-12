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
