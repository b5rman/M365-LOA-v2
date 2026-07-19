# TagDisplay.Tests.ps1 -- shared tag label/style source of truth
BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\TagDisplay.psm1" -Force
    Import-Module "$PSScriptRoot\ScenarioTagScanner.psm1" -Force
    $script:heatmapSrc = Get-Content -LiteralPath "$PSScriptRoot\..\M365-Heatmap.ps1" -Raw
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

Describe 'Get-LoaTagDisplay -- RouteMap (savings-vs-compliance route classification)' {
    BeforeAll {
        $script:tdRoute = Get-LoaTagDisplay
        $script:actionsPath = "$PSScriptRoot\..\remediation\RemediationActions.json"
        $script:actionsRaw = Get-Content -LiteralPath $script:actionsPath -Raw | ConvertFrom-Json
        $script:emittedTagsRoute = Get-AllEmittedScenarioTags -ScenarioDir "$PSScriptRoot\..\scenarios"
    }

    It 'Returns a non-empty RouteMap with only valid route values' {
        $script:tdRoute.RouteMap.Count | Should -BeGreaterThan 100
        $validRoutes = @('savings', 'compliance', 'info')
        foreach ($k in $script:tdRoute.RouteMap.Keys) {
            $validRoutes | Should -Contain $script:tdRoute.RouteMap[$k] -Because "$k has an unrecognized route value"
        }
    }

    It 'Every scenario-emitted tag has a RouteMap entry (reverse lockstep)' {
        $missing = @($script:emittedTagsRoute | Where-Object { -not $script:tdRoute.RouteMap.ContainsKey($_) })
        $missing | Should -BeNullOrEmpty -Because "these scenario-emitted tags have no route classification: $($missing -join ', ')"
    }

    It 'Every RemediationActions.json Lane:Compliance tag is classified compliance (forward lockstep)' {
        $laneComplianceTags = @($script:actionsRaw.Actions.PSObject.Properties | Where-Object { $_.Value.Lane -eq 'Compliance' } | ForEach-Object { $_.Name })
        $laneComplianceTags.Count | Should -BeGreaterThan 0 -Because 'sanity check the JSON parse found the Lane:Compliance entries'
        foreach ($tag in $laneComplianceTags) {
            $script:tdRoute.RouteMap[$tag] | Should -Be 'compliance' -Because "$tag carries Lane:Compliance in RemediationActions.json"
        }
    }

    It 'Every RemediationActions.json Hygiene:true tag is classified info, never savings' {
        $hygieneTags = @($script:actionsRaw.Actions.PSObject.Properties | Where-Object { $_.Value.Hygiene -eq $true } | ForEach-Object { $_.Name })
        $hygieneTags.Count | Should -BeGreaterThan 0 -Because 'sanity check the JSON parse found the Hygiene:true entries'
        foreach ($tag in $hygieneTags) {
            $script:tdRoute.RouteMap[$tag] | Should -Be 'info' -Because "$tag carries Hygiene:true (always savings=0) in RemediationActions.json"
        }
    }

    It 'A RemediationActions.json entry that is neither Lane:Compliance nor Hygiene:true is classified savings' {
        $moneyedTags = @($script:actionsRaw.Actions.PSObject.Properties | Where-Object { $_.Value.Lane -ne 'Compliance' -and $_.Value.Hygiene -ne $true } | ForEach-Object { $_.Name })
        $moneyedTags.Count | Should -BeGreaterThan 30 -Because 'sanity check: most RemediationActions.json entries are real savings packages'
        foreach ($tag in $moneyedTags) {
            $script:tdRoute.RouteMap[$tag] | Should -Be 'savings' -Because "$tag has a real (non-Hygiene, non-Compliance-lane) remediation package"
        }
    }

    It 'SECURITY_GAP is classified compliance (Tier-3 upgrade-advisory, no remediation package)' {
        $script:tdRoute.RouteMap['SECURITY_GAP'] | Should -Be 'compliance'
    }

    It 'DUPLICATE_PERSON is classified info (Hygiene-equivalent Review-only finding, never a route decision)' {
        $script:tdRoute.RouteMap['DUPLICATE_PERSON'] | Should -Be 'info'
    }

    It 'DATA_GAP is classified info (telemetry-failure informational tag, not a compliance route)' {
        $script:tdRoute.RouteMap['DATA_GAP'] | Should -Be 'info'
    }

    It 'SHARED_MAILBOX_HOLD is classified info (010: disabled shared mailbox kept licensed for a litigation hold -- savings 0, no compliance-investment option, no RemediationActions.json entry)' {
        $script:tdRoute.RouteMap['SHARED_MAILBOX_HOLD'] | Should -Be 'info'
    }

    It 'SHARED_MAILBOX_RETAIN is classified info (DR-016/D3: 020 retain-only branches -- mailbox size unknown / over 50 GB / active archive -- are savings-0 Hygiene reviews, never a claimable savings package)' {
        $script:tdRoute.RouteMap['SHARED_MAILBOX_RETAIN'] | Should -Be 'info'
    }

    It 'PURVIEW_UNDERUTILIZED is classified info (285: E5 Purview-utilization review, savings 0, not a new-compliance-spend ask)' {
        $script:tdRoute.RouteMap['PURVIEW_UNDERUTILIZED'] | Should -Be 'info'
    }
}

Describe 'M365-Heatmap.ps1 -- Shared Mailbox tile TagKey lockstep (adversarial review item 2, 2026-07-19)' {
    # SHARED_MAILBOX_RETAIN (020's retain-only branches, DR-016) is a live emitted tag with
    # RouteMap 'info' and no home in the "Shared Mailbox" tile's TagKey array. Without this
    # tag listed here, the heatmap's auto-tag-tile pass (M365-Heatmap.ps1 ~:611-633) treats it
    # as an unclaimed tag and creates a SEPARATE "Shared Mailbox (Retain)" tag-tile (its
    # TagDisplay label) for the same always-EUR0 users the Shared Mailbox tile already lists
    # -- a spurious duplicate tile. Source-presence guard (house convention: no JS harness to
    # exercise the generated tile grid directly).
    It 'The Shared Mailbox tile TagKey includes SHARED_MAILBOX_RETAIN alongside SHARED_MAILBOX and SHARED_MAILBOX_HOLD' {
        $script:heatmapSrc | Should -BeLike "*TagKey=@('SHARED_MAILBOX','SHARED_MAILBOX_HOLD','SHARED_MAILBOX_RETAIN')*"
    }
}
