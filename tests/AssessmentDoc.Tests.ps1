# AssessmentDoc.Tests.ps1 -- Task A6 (money-display truth, Word report): the .txt-parsed
# Tier N Subtotal stays authoritative (no longer overwritten by a tile-derived sum), tile
# rows carry countOnly/advisory display flags, the "Other savings" reconciliation line is
# parsed and rendered, and the "About the figures" paragraph no longer claims the Excel
# executive summary "may differ slightly" (it no longer can -- see Task A1's Savings
# Breakdown column and Task A4's route-classified pivot).
#
# M365-AssessmentDoc.ps1 has no -PayloadOnly hook (unlike M365-RemediationDoc.ps1), and this
# repo's established convention keeps Node out of the Pester suite entirely (see
# tests/RemediationDoc.Tests.ps1's own header comment: "-PayloadOnly keeps node out of the
# test path" and its later "Pester has no JS execution harness by design"). So:
#   - The PS-side (M365-AssessmentDoc.ps1) TILES-parse logic IS tested behaviorally below --
#     the real `if ($htmlContent -match 'const TILES'...) { ... }` block is extracted
#     verbatim from the live source file (via plain literal-substring IndexOf, not a
#     hand-copied re-implementation) and executed against fixture tile JSON, so these tests
#     fail if the shipped logic's actual behavior regresses, not just if a string moves.
#   - The .txt "Other savings" regex is exercised behaviorally too (compiled from the exact
#     literal pattern text, applied to a real reference-run-shaped sample line).
#   - generate-report.js changes are source-invariant only (Contains() literal-substring
#     checks) -- real Node execution of the new tierAmountCell()/reconciliation-line logic is
#     covered out-of-band as part of the Step 4 real-data verification, not in this suite,
#     matching the established convention above.

BeforeAll {
    $script:docPath = "$PSScriptRoot\..\M365-AssessmentDoc.ps1"
    $script:jsPath  = "$PSScriptRoot\..\generate-report.js"
    $script:docSrc  = Get-Content -LiteralPath $script:docPath -Raw
    $script:jsSrc   = Get-Content -LiteralPath $script:jsPath -Raw

    # Extracts the real, currently-shipped `if ($htmlContent -match 'const TILES...') { ... }`
    # block out of M365-AssessmentDoc.ps1 by locating it between two unique, ASCII-only,
    # already-adjacent anchor lines (IndexOf is a literal substring search, not a regex --
    # no escaping needed), compiles it as a standalone scriptblock, and runs it against
    # fixture $tiles/$htmlContent/$result/$deDE. This proves actual behavior of the shipped
    # code, not a hand-written stand-in that could silently drift from it.
    function script:Invoke-TilesBlockFixture {
        param(
            [Parameter(Mandatory)][array]$Tiles,
            [string]$SeedTier1Subtotal = 'SEED-T1-UNCHANGED',
            [string]$SeedTier2Subtotal = 'SEED-T2-UNCHANGED'
        )

        $startMarker = "if (`$htmlContent -match 'const TILES"
        $endMarker   = "if (`$htmlContent -match 'const POOL_SKUS"
        $startIdx = $script:docSrc.IndexOf($startMarker)
        $endIdx   = $script:docSrc.IndexOf($endMarker)
        if ($startIdx -lt 0 -or $endIdx -lt 0 -or $endIdx -le $startIdx) {
            throw 'Could not locate the TILES block anchors in M365-AssessmentDoc.ps1 -- source shape changed, update this test harness'
        }
        $blockText = $script:docSrc.Substring($startIdx, $endIdx - $startIdx)

        $tilesJson = $Tiles | ConvertTo-Json -Compress -Depth 6
        # PowerShell's ConvertTo-Json collapses a single-element array to a bare object --
        # the real heatmap never emits fewer than the pool tile plus at least one real tile,
        # but a one-tile fixture here must still produce valid '[...]' JSON for the regex.
        if ($Tiles.Count -eq 1 -and -not $tilesJson.TrimStart().StartsWith('[')) {
            $tilesJson = "[$tilesJson]"
        }
        # The real TILES regex is greedy-but-single-line ('.' doesn't cross '`n' without
        # Singleline mode) -- it relies on each `const X = [...];` sitting on its OWN line in
        # the real heatmap output to stop at the right ']'. A fixture that puts TILES and
        # POOL_SKUS on one line would let the greedy match swallow both, so mirror the real
        # per-line layout here with real newlines, not '; ' on a single line.
        $htmlContent = "<html><script>`nconst TILES = $tilesJson;`nconst POOL_SKUS = [];`n</script></html>"
        $deDE = [System.Globalization.CultureInfo]::GetCultureInfo('de-DE')
        $result = @{
            tier1 = @{ items = @(); subtotal = $SeedTier1Subtotal }
            tier2 = @{ items = @(); subtotal = $SeedTier2Subtotal }
        }

        $sb = [scriptblock]::Create("Set-StrictMode -Version Latest`n" + $blockText)
        & $sb

        return $result
    }
}

Describe 'M365-AssessmentDoc.ps1 -- TILES parse keeps the .txt subtotals authoritative (Task A6 Step 1)' {
    BeforeAll {
        $script:fixtureTiles = @(
            @{ label = 'Stale Sign-In'; tier = 2; savings = 0; users = 23; countOnly = $true; advisory = $false }
            @{ label = 'Copilot At Risk'; tier = 1; savings = 226.56; users = 3; countOnly = $false; advisory = $true }
            @{ label = 'Dormant Accounts'; tier = 1; savings = 5154.24; users = 49; countOnly = $false; advisory = $false }
            @{ label = 'Legacy Tile No Flags'; tier = 2; savings = 100; users = 2 }
            @{ label = 'Unassigned Licenses'; tier = 1; savings = 9999; users = 5 }
        )
        $script:tilesResult = Invoke-TilesBlockFixture -Tiles $script:fixtureTiles
    }

    It 'A countOnly tile is still surfaced (never silently dropped) but with a placeholder amount, never a false EUR figure' {
        $row = $script:tilesResult.tier2.items | Where-Object { $_.category -eq 'Stale Sign-In' }
        $row | Should -Not -BeNullOrEmpty
        $row.amount | Should -Be '--'
        $row.countOnly | Should -BeTrue
        $row.advisory | Should -BeFalse
        $row.count | Should -Be '23'
    }

    It 'An advisory tile keeps its real EUR amount and is tagged advisory' {
        $row = $script:tilesResult.tier1.items | Where-Object { $_.category -eq 'Copilot At Risk' }
        $row | Should -Not -BeNullOrEmpty
        $row.amount | Should -Be '€226,56'
        $row.countOnly | Should -BeFalse
        $row.advisory | Should -BeTrue
    }

    It 'A normal savings tile is unaffected (byte-identical shape, both flags false)' {
        $row = $script:tilesResult.tier1.items | Where-Object { $_.category -eq 'Dormant Accounts' }
        $row | Should -Not -BeNullOrEmpty
        $row.amount | Should -Be '€5.154,24'
        $row.countOnly | Should -BeFalse
        $row.advisory | Should -BeFalse
    }

    It 'A tile JSON with no countOnly/advisory keys at all (a stale, pre-Task-A3 heatmap) defaults both flags false -- back-compat' {
        $row = $script:tilesResult.tier2.items | Where-Object { $_.category -eq 'Legacy Tile No Flags' }
        $row | Should -Not -BeNullOrEmpty
        $row.amount | Should -Be '€100,00'
        $row.countOnly | Should -BeFalse
        $row.advisory | Should -BeFalse
    }

    It 'The Unassigned Licenses tile is still excluded regardless of countOnly/advisory (unchanged pre-existing rule)' {
        $script:tilesResult.tier1.items.category | Should -Not -Contain 'Unassigned Licenses'
        $script:tilesResult.tier2.items.category | Should -Not -Contain 'Unassigned Licenses'
    }

    It 'THE CORE FIX: $result.tier1.subtotal and $result.tier2.subtotal are never overwritten by the tile-derived sums -- the .txt-parsed values stay authoritative' {
        # Seeded values simulate what the earlier .txt-parse block (Tier 1/2 Subtotal
        # regexes) would have already set. Before this task's fix, this same fixture data
        # (5,154.24 tier-1 tile total, 100 tier-2 tile total) would have overwritten these
        # seeds with a tile-derived sum -- silently disagreeing with the .txt subtotal
        # whenever any tile's primary-category attribution didn't match the real per-user
        # savings partition (exactly the historical bug class this task fixes).
        $script:tilesResult.tier1.subtotal | Should -Be 'SEED-T1-UNCHANGED'
        $script:tilesResult.tier2.subtotal | Should -Be 'SEED-T2-UNCHANGED'
    }

    It 'Source: the tile-row diagnostics are relabeled "tile rows (display)" -- no longer implying they are authoritative' {
        $script:docSrc.Contains('tile rows (display)') | Should -BeTrue
    }

    It 'Source: the old unconditional tile-sum-overwrite lines are gone' {
        $script:docSrc.Contains("`$result.tier1.subtotal = '€' + `$tier1Sum") | Should -BeFalse
        $script:docSrc.Contains("`$result.tier2.subtotal = '€' + `$tier2Sum") | Should -BeFalse
    }

    It 'Source: the old savings-only gate (no countOnly allowance) is gone' {
        $script:docSrc.Contains("if (`$t.savings -gt 0 -and `$t.label -ne 'Unassigned Licenses') {") | Should -BeFalse
    }
}

Describe 'M365-AssessmentDoc.ps1 -- "Other savings" line parse (Task A6 Step 2)' {
    It '$result seeds otherSavings as an empty string' {
        $script:docSrc.Contains("otherSavings         = ''") | Should -BeTrue
    }

    It 'Source: the Other-savings regex and its assignment ship in the EXEC case (where the line is actually processed)' {
        $script:docSrc.Contains("if (`$trimmed -match 'Other savings [^:]*:\s*(.+?)/yr') {") | Should -BeTrue
        $script:docSrc.Contains('$result.otherSavings = $Matches[1].Trim()') | Should -BeTrue
    }

    It 'Behavior: the exact shipped regex captures the euro amount from a real reference-run-shaped .txt line' {
        # Mirrors the literal pattern pinned by the sibling source test above -- if the two
        # ever drift apart, that Contains() check fails first (it demands this EXACT string).
        $regex = [regex]'Other savings [^:]*:\s*(.+?)/yr'
        $sampleLine = "Other savings (Tier-3/hygiene-primary users' secondary reclaim) : €1.371,24/yr  (0.4%) -- included in Estimated Optimization Potential"
        $m = $regex.Match($sampleLine)
        $m.Success | Should -BeTrue
        $m.Groups[1].Value.Trim() | Should -Be '€1.371,24'
    }

    It 'Behavior: the regex does not fire on a Tier 2 category line that happens to contain "savings" and an amount' {
        $regex = [regex]'Other savings [^:]*:\s*(.+?)/yr'
        $sampleLine = 'Biz Std + Add-Ons -> Premium (cheaper savings)            : €626,52  (25 users)'
        $regex.Match($sampleLine).Success | Should -BeFalse
    }
}

Describe 'generate-report.js -- tier tables render countOnly/advisory + the reconciliation line (Task A6 Step 3)' {
    It 'A shared tierAmountCell() helper renders a dash for countOnly rows and appends the advisory marker for advisory rows' {
        $script:jsSrc.Contains('function tierAmountCell(item) {') | Should -BeTrue
        $script:jsSrc.Contains("if (item.countOnly) return '—';") | Should -BeTrue
        $script:jsSrc.Contains('if (item.advisory) return `${item.amount} (advisory — not in subtotal)`;') | Should -BeTrue
    }

    It 'Both Tier 1 and Tier 2 tables route their amount cell through tierAmountCell(), not the raw item.amount' {
        $script:jsSrc.Contains('tier1Items.map(i => [i.category, tierAmountCell(i), i.count])') | Should -BeTrue
        $script:jsSrc.Contains('tier2Items.map(i => [i.category, tierAmountCell(i), i.count])') | Should -BeTrue
        $script:jsSrc.Contains('tier1Items.map(i => [i.category, i.amount, i.count])') | Should -BeFalse
        $script:jsSrc.Contains('tier2Items.map(i => [i.category, i.amount, i.count])') | Should -BeFalse
    }

    It 'The Other-savings line and the reconciliation line render after the Tier 2 subtotal, gated on d.otherSavings being non-empty' {
        $script:jsSrc.Contains('if (d.otherSavings) {') | Should -BeTrue
        $script:jsSrc.Contains('Other savings (secondary findings on compliance/hygiene-primary users): ') | Should -BeTrue
        $script:jsSrc.Contains('Tier 1 + Tier 2 + Other savings + Unassigned pool = ${d.optimizationPotential') | Should -BeTrue
    }

    It 'The reconciliation block sits inside the Tier 2 items section (never renders with zero Tier 2 categories)' {
        $tier2SectionIdx = $script:jsSrc.IndexOf('const tier2Items = d.tier2')
        $otherSavingsIdx = $script:jsSrc.IndexOf('if (d.otherSavings) {')
        $tier2SectionIdx | Should -BeGreaterThan 0
        $otherSavingsIdx | Should -BeGreaterThan $tier2SectionIdx
        # The pool-waste section (the next major block) must start AFTER the otherSavings
        # block, confirming otherSavings is nested inside Tier 2's own `if` and not spliced
        # in some unrelated location.
        $poolSectionIdx = $script:jsSrc.IndexOf('// Pool waste')
        $poolSectionIdx | Should -BeGreaterThan $otherSavingsIdx
    }
}

Describe 'generate-report.js -- "About the figures" paragraph no longer overclaims a mismatch (Task A6 Step 3)' {
    It 'The old "differ slightly" / Excel-executive-summary-pointer sentence is gone' {
        $script:jsSrc.Contains('Totals in the Excel executive summary may therefore differ slightly') | Should -BeFalse
        $script:jsSrc.Contains('This report and the interactive HTML dashboard use primary-category attribution') | Should -BeFalse
    }

    It 'The new paragraph explains the real reconciliation rule (countOnly/advisory rows excluded from the subtotal)' {
        $script:jsSrc.Contains("attribute each user\'s findings to one primary category") | Should -BeTrue
        $script:jsSrc.Contains("so rows marked \'—\' or \'(advisory)\' are excluded and displayed rows need not sum to the subtotal") | Should -BeTrue
        $script:jsSrc.Contains('The Excel workbook carries the full per-user detail, where a user may appear under multiple findings.') | Should -BeTrue
    }
}
