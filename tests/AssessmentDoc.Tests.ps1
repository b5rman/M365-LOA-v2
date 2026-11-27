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

# node and the docx package are optional here (see tests/JsSuite.Tests.ps1): the one test that renders a real .docx skips without them.
$script:rmCanRender = [bool](Get-Command node -ErrorAction SilentlyContinue) -and (Test-Path -LiteralPath "$PSScriptRoot\..\node_modules\docx")

BeforeAll {
    $script:docPath = "$PSScriptRoot\..\postprocess\M365-AssessmentDoc.ps1"
    $script:jsPath  = "$PSScriptRoot\..\report\generate-report.js"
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
        $sampleLine = "Other savings (Tier-3-primary users' secondary reclaim) : €1.371,24/yr  (0.4%) -- included in Estimated Optimization Potential"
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

    It 'Both Tier 1 and Tier 2 tables (and, since the display rows PR 2, the Other table) route their amount cell through tierAmountCell(), not the raw item.amount' {
        # Display rows PR 2: the three tier tables share tierRows(), which adds the co-fired caption and the residual's
        # overlapping-subset count around the same tierAmountCell() amount cell.
        $script:jsSrc.Contains('capText(tierAmountCell(i)),') | Should -BeTrue
        $script:jsSrc.Contains('tierRows(tier1Items)') | Should -BeTrue
        $script:jsSrc.Contains('tierRows(tier2Items)') | Should -BeTrue
        $script:jsSrc.Contains('tierRows(otherItems)') | Should -BeTrue
        $script:jsSrc.Contains('tier1Items.map(i => [i.category, i.amount, i.count])') | Should -BeFalse
        $script:jsSrc.Contains('tier2Items.map(i => [i.category, i.amount, i.count])') | Should -BeFalse
    }

    It 'The Other-savings line and the reconciliation line render after the Tier 2 subtotal, gated on d.otherSavings being non-empty' {
        $script:jsSrc.Contains('if (d.otherSavings) {') | Should -BeTrue
        $script:jsSrc.Contains('Other savings (secondary findings on compliance-primary users): ') | Should -BeTrue -Because 'since 2026-11-08 only a Tier-3 card''s row lands in Other savings (the subtotals follow each account''s own tier), so the label names compliance-primary users only'
        $script:jsSrc.Contains('Tier 1 + Tier 2 + Other savings + Unassigned pool = ${d.optimizationPotential') | Should -BeTrue
    }

    It 'REBASELINE (Fix wave 1, FIX 3): the reconciliation block now sits OUTSIDE the Tier 2 items gate, so it still renders for a tenant with Other savings but zero Tier 2 tile rows. This deliberately replaces the prior "sits inside the Tier 2 items section" pin -- that was the defect being fixed (a real tenant with countOnly/advisory-only Tier 2 rows could lose the reconciliation line entirely).' {
        # The old nested placement was a 2-space-indented `if (d.otherSavings) {` living inside
        # `if (tier2Items.length > 0) { ... }`. Confirm that exact indented form is gone.
        $script:jsSrc.Contains("`n  if (d.otherSavings) {") | Should -BeFalse
        # The new placement is a top-level (0-indent) statement.
        $script:jsSrc.Contains("`nif (d.otherSavings) {") | Should -BeTrue

        $tier2SectionIdx  = $script:jsSrc.IndexOf('const tier2Items = d.tier2')
        $otherSavingsIdx  = $script:jsSrc.IndexOf("`nif (d.otherSavings) {")
        $poolSectionIdx   = $script:jsSrc.IndexOf('// Pool waste')
        $tier2SectionIdx | Should -BeGreaterThan 0
        # Still renders after the Tier 2 section (ordering unchanged) ...
        $otherSavingsIdx | Should -BeGreaterThan $tier2SectionIdx
        # ... and still before Pool waste ...
        $poolSectionIdx | Should -BeGreaterThan $otherSavingsIdx
        # ... but is no longer NESTED inside the Tier 2 `if (tier2Items.length > 0) { ... }`
        # block: the Tier 2 block's own closing brace (at 0-indent, immediately after the
        # Tier 2 Subtotal `if`) must appear BEFORE the otherSavings block opens. The file is
        # CRLF (`r`n) -- search for `n}`r, not `n}`n, or the trailing half of the CRLF pair
        # right after the closing brace never matches.
        $tier2BlockCloseIdx = $script:jsSrc.IndexOf("`n}`r", $tier2SectionIdx)
        $tier2BlockCloseIdx | Should -BeGreaterThan 0
        $tier2BlockCloseIdx | Should -BeLessThan $otherSavingsIdx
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

# ─────────────────────────────────────────────────────────────────────────────────────────
# Fix wave 1 -- four review findings closed on top of Task A6's landed change:
#   FIX 1: the reconciliation line's RHS was 16 cents off (whole-euro heatmap KPI vs the
#          exact-cents sum of its four named parts) -- a new optimizationPotentialExact field
#          preserves the .txt-parsed exact value, decoupled from the KPI override.
#   FIX 2: "Other savings" rendered without its /yr unit, unlike its Tier 1/2 subtotal
#          siblings in the same three-line block.
#   FIX 3: the reconciliation line was nested inside the Tier-2-items gate, so a tenant with
#          Other savings but zero Tier 2 tile rows silently lost it (rebaseline above).
#   FIX 4: '[]' | ConvertFrom-Json returns $null under this PowerShell, and $null.Count
#          throws under Set-StrictMode -Version Latest -- fires for real on a healthy tenant
#          (reference-run preview heatmap carries 'const SUB_ALERTS = []'), aborting the rest
#          of the heatmap-override try block (COPILOT_ROI, USERS/recDistribution silently
#          fall back to stale .txt values).
# ─────────────────────────────────────────────────────────────────────────────────────────

Describe 'M365-AssessmentDoc.ps1 -- optimizationPotentialExact stays exact, decoupled from the KPI override (Fix wave 1, FIX 1)' {
    It '$result seeds optimizationPotentialExact as an empty string, alongside optimizationPotential' {
        $script:docSrc.Contains("optimizationPotential = ''") | Should -BeTrue
        $script:docSrc.Contains("optimizationPotentialExact = ''") | Should -BeTrue
    }

    It 'The .txt EXEC-section parse sets optimizationPotentialExact from the same regex match as optimizationPotential' {
        $script:docSrc.Contains('$result.optimizationPotential = $Matches[1]') | Should -BeTrue
        $script:docSrc.Contains('$result.optimizationPotentialExact = $Matches[1]') | Should -BeTrue
    }

    It 'Behavior: the exact shipped EXEC regex captures the same cents-precise value for both fields from a real reference-run-shaped line' {
        $regex = [regex]'Estimated Optimization Potential\s*:\s*(€[\d.,]+)\s*\((.+?)\)'
        $sampleLine = '  Estimated Optimization Potential   : €107.660,16  (45.0% of annual spend)'
        $m = $regex.Match($sampleLine)
        $m.Success | Should -BeTrue
        $m.Groups[1].Value | Should -Be '€107.660,16'
    }

    It 'The heatmap KPI override block (whole-euro figure) never touches optimizationPotentialExact -- it stays the .txt-parsed exact value' {
        $kpiStart = $script:docSrc.IndexOf('# ── KPI hero numbers')
        $kpiEnd   = $script:docSrc.IndexOf('# ── TILES')
        $kpiStart | Should -BeGreaterThan 0
        $kpiEnd | Should -BeGreaterThan $kpiStart
        $kpiBlock = $script:docSrc.Substring($kpiStart, $kpiEnd - $kpiStart)
        # The override DOES still overwrite the plain (whole-euro) field...
        $kpiBlock.Contains('$result.optimizationPotential = ') | Should -BeTrue
        # ...but must never touch the exact-cents twin.
        $kpiBlock.Contains('optimizationPotentialExact') | Should -BeFalse
    }
}

Describe 'generate-report.js -- reconciliation RHS prefers the exact figure, falls back to the KPI figure (Fix wave 1, FIX 1)' {
    It 'The reconciliation line reads optimizationPotentialExact first, falling back to optimizationPotential then the em-dash placeholder' {
        $script:jsSrc.Contains('Tier 1 + Tier 2 + Other savings + Unassigned pool = ${d.optimizationPotentialExact || d.optimizationPotential || ') | Should -BeTrue
    }

    It 'The old bare optimizationPotential-only reconciliation RHS is gone (16-cent mismatch class)' {
        $script:jsSrc.Contains('Tier 1 + Tier 2 + Other savings + Unassigned pool = ${d.optimizationPotential || ') | Should -BeFalse
    }

    It 'The headline KPI box (Estimated Optimization Potential callout) is untouched -- still the whole-euro heatmap figure, not the exact one' {
        # [char]0x2014 (em-dash), not a literal glyph, per this task's ASCII-only-in-PowerShell-
        # strings constraint -- generate-report.js legitimately uses the literal glyph, this
        # PowerShell test file does not.
        $emDash = [char]0x2014
        $script:jsSrc.Contains("txt(d.optimizationPotential || '$emDash', { bold: true, color: PURPLE, size: 36 })") | Should -BeTrue
    }
}

Describe 'generate-report.js -- Other savings amount carries the /yr unit like its Tier subtotal siblings (Fix wave 1, FIX 2)' {
    It 'The old bare (unit-less) render of d.otherSavings is gone' {
        $script:jsSrc.Contains('txt(d.otherSavings, { bold: true, color: PURPLE, size: 20 })') | Should -BeFalse
    }

    It 'The Other-savings amount is rendered with an appended /yr suffix' {
        # Body runs inherit the template size since the docx-brand.js move (v0.9.208), so
        # the pin no longer carries a size token -- the /yr suffix is what this guards.
        $script:jsSrc.Contains('txt(`${d.otherSavings}/yr`, { bold: true, color: PURPLE })') | Should -BeTrue
    }

    It 'The truthiness guard still reads the raw (unit-less) d.otherSavings field -- only the render call changed shape' {
        $script:jsSrc.Contains('if (d.otherSavings) {') | Should -BeTrue
    }
}

Describe 'M365-AssessmentDoc.ps1 -- heatmap-override JSON array reads are null-safe (Fix wave 1, FIX 4)' {
    BeforeAll {
        # Extracts the real, currently-shipped POOL_SKUS -> SUB_ALERTS -> COPILOT_ROI -> USERS
        # override chain out of M365-AssessmentDoc.ps1 (same IndexOf-between-anchors idiom as
        # Invoke-TilesBlockFixture above -- proves the actual shipped logic, not a re-implementation)
        # and runs it under Set-StrictMode -Version Latest against fixture JSON, so an empty-array
        # regression ('[]' | ConvertFrom-Json -> $null -> $null.Count throws) is caught for real.
        function script:Invoke-PostTilesBlockFixture {
            param(
                [array]$PoolSkus = @(),
                [array]$SubAlerts = @(),
                [hashtable]$CopilotRoi = @{ total = 5; active = 3; watchlist = 1; reclaim = 1; annualInvestment = 100.00 },
                [array]$Users = @(
                    @{ Category = 'Security Gap' }, @{ Category = 'Security Gap' }, @{ Category = 'No Findings' }
                )
            )

            $startMarker = "if (`$htmlContent -match 'const POOL_SKUS"
            # The outer catch at the start of its line, searched after the start marker: since the display rows PR 2 a
            # more deeply indented inner catch (the new-schema tile read) holds the same text earlier in the file.
            $endMarker   = "`n    } catch {"
            $startIdx = $script:docSrc.IndexOf($startMarker)
            $endIdx   = if ($startIdx -ge 0) { $script:docSrc.IndexOf($endMarker, $startIdx) } else { -1 }
            if ($startIdx -lt 0 -or $endIdx -lt 0 -or $endIdx -le $startIdx) {
                throw 'Could not locate the POOL_SKUS..USERS override block anchors in M365-AssessmentDoc.ps1 -- source shape changed, update this test harness'
            }
            $blockText = $script:docSrc.Substring($startIdx, $endIdx - $startIdx)

            # Mirror the real heatmap's per-line const layout -- each regex is greedy-but-
            # single-line, so TILES/POOL_SKUS/SUB_ALERTS/etc. must each sit on their own line.
            function local:ToJsonArray([array]$Items) {
                if ($Items.Count -eq 0) { return '[]' }
                $json = $Items | ConvertTo-Json -Compress -Depth 6
                if ($Items.Count -eq 1 -and -not $json.TrimStart().StartsWith('[')) { $json = "[$json]" }
                return $json
            }

            $poolJson  = ToJsonArray $PoolSkus
            $subJson   = ToJsonArray $SubAlerts
            $cpJson    = $CopilotRoi | ConvertTo-Json -Compress -Depth 6
            $usersJson = ToJsonArray $Users

            $htmlContent = "<html><script>`n" +
                "const POOL_SKUS = $poolJson;`n" +
                "const SUB_ALERTS = $subJson;`n" +
                "const COPILOT_ROI = $cpJson;`n" +
                "const USERS = $usersJson;`n" +
                "</script></html>"
            $deDE = [System.Globalization.CultureInfo]::GetCultureInfo('de-DE')
            $result = @{
                poolWaste          = @{ items = @(); total = '' }
                subscriptionAlerts = @()
                copilot            = @{ totalHolders = 0; activeCount = 0; watchlistCount = 0; reclaimCount = 0; items = @() }
                recDistribution    = @()
            }

            $sb = [scriptblock]::Create("Set-StrictMode -Version Latest`n" + $blockText)
            & $sb

            return $result
        }
    }

    It 'THE CORE FIX: an empty POOL_SKUS array does not throw under Set-StrictMode (was: PropertyNotFoundException on $null.Count)' {
        { Invoke-PostTilesBlockFixture -PoolSkus @() -SubAlerts @(@{ sku = 'Test SKU'; status = 'Enabled'; days = 30; consumed = 1 }) } | Should -Not -Throw
    }

    It 'THE CORE FIX: an empty SUB_ALERTS array does not throw under Set-StrictMode, matching the real reference-run preview heatmap ("const SUB_ALERTS = []")' {
        { Invoke-PostTilesBlockFixture -PoolSkus @(@{ sku = 'Visio Plan 2'; unassigned = 9; waste = 1404.00 }) -SubAlerts @() } | Should -Not -Throw
    }

    It 'THE CORE FIX: BOTH POOL_SKUS and SUB_ALERTS empty simultaneously -- override block survives and still populates COPILOT_ROI + USERS/recDistribution (the actual failure mode: a caught crash silently stranded these on stale .txt values)' {
        # Called directly (not via a `{ } | Should -Not -Throw` wrapper) -- an assignment
        # inside that scriptblock form does not propagate to this scope, which would have
        # left every assertion below silently checking a $null $r. A throw here still fails
        # the test (Pester reports the uncaught exception), which is all "does not throw"
        # needs -- the isolated single-array tests above already pin that behavior precisely.
        $r = Invoke-PostTilesBlockFixture -PoolSkus @() -SubAlerts @()
        $r.poolWaste.items.Count | Should -Be 0
        $r.poolWaste.total | Should -Be ''
        $r.subscriptionAlerts.Count | Should -Be 0
        $r.copilot.totalHolders | Should -Be 5
        $r.copilot.activeCount | Should -Be 3
        $r.recDistribution.Count | Should -BeGreaterThan 0
        ($r.recDistribution | Where-Object { $_.category -eq 'Security Gap' }).count | Should -Be '2'
    }

    It 'Regression guard: a populated POOL_SKUS and SUB_ALERTS still parse exactly as before' {
        $r = Invoke-PostTilesBlockFixture `
            -PoolSkus @(@{ sku = 'Visio Plan 2'; unassigned = 9; waste = 1404.00 }) `
            -SubAlerts @(@{ sku = 'Test SKU'; status = 'Enabled'; days = 30; consumed = 1 })
        $r.poolWaste.items.Count | Should -Be 1
        $r.poolWaste.items[0].sku | Should -Be 'Visio Plan 2'
        $r.poolWaste.total | Should -Be '€1.404,00'
        $r.subscriptionAlerts.Count | Should -Be 1
        $r.subscriptionAlerts[0].days | Should -Be '30d'
    }

    It 'Source: both null-safety fixes use the @(...) array-wrap idiom, not a manual null-check' {
        $script:docSrc.Contains('$poolSkus = @($Matches[1] | ConvertFrom-Json)') | Should -BeTrue
        $script:docSrc.Contains('$subAlerts = @($Matches[1] | ConvertFrom-Json)') | Should -BeTrue
        $script:docSrc.Contains('$poolSkus = $Matches[1] | ConvertFrom-Json') | Should -BeFalse
        $script:docSrc.Contains('$subAlerts = $Matches[1] | ConvertFrom-Json') | Should -BeFalse
    }
}

Describe 'generate-report.js -- the Purview notice is not framed as a licensing gap' {
    # The Word document is the artifact a customer reads, and it was about to contradict the
    # notice. The Licensing Compliance table's standing Note DEFINES a licensing gap ("licenses
    # that may need to be added"). The Purview deployment row is deliberately not one: it counts
    # what is CONFIGURED and makes no claim about entitlement. On a tenant with no other gap it
    # would have been the only row under that Note.
    #
    # Found independently by the local code-reviewer (HIGH) and grok (MEDIUM #1) on PR 2. The
    # banned-phrase tests guard the emitted STRINGS in SummaryEngine.psm1 and structurally cannot
    # see this frame, which lives in the JS renderer.
    #
    # Source-invariant per this file's own convention (stated in its header): generate-report.js is not unit
    # tested, so its behaviour is pinned by literal substring plus a syntax check.
    BeforeAll {
        $script:pvJsPath = "$PSScriptRoot\..\report\generate-report.js"
        $script:pvJsSrc  = Get-Content -LiteralPath $script:pvJsPath -Raw
    }

    It 'splits the Purview row out of the gap table' {
        $script:pvJsSrc.Contains("const PURVIEW_ROW_LABEL = 'Purview deployment';") | Should -BeTrue
        $script:pvJsSrc.Contains("const complianceGapRows = compliance.filter(r => String(r[0]).trim() !== PURVIEW_ROW_LABEL);") | Should -BeTrue
        $script:pvJsSrc.Contains("const purviewRows       = compliance.filter(r => String(r[0]).trim() === PURVIEW_ROW_LABEL);") | Should -BeTrue
    }

    It 'gates the licensing-gap Note on GAP rows, never on the whole table' {
        # The defect was `if (compliance.length > 0)` wrapping both the table and the Note.
        $script:pvJsSrc.Contains('if (complianceGapRows.length > 0) {') | Should -BeTrue
        $script:pvJsSrc.Contains('coverChildren.push(kvTable(complianceGapRows));') | Should -BeTrue
        # NEGATIVE: the old unconditional form must be gone, or the fix is cosmetic.
        $script:pvJsSrc.Contains('if (compliance.length > 0) {') | Should -BeFalse -Because 'the Note must not render on a table whose only row is the Purview notice'
        $script:pvJsSrc.Contains('coverChildren.push(kvTable(compliance));') | Should -BeFalse
    }

    It 'still renders the Purview row, in its own table' {
        # Splitting it out must not DROP it -- that would trade a false frame for a missing row.
        $script:pvJsSrc.Contains('if (purviewRows.length > 0) {') | Should -BeTrue
        $script:pvJsSrc.Contains('coverChildren.push(kvTable(purviewRows));') | Should -BeTrue
    }

    It 'the Note text itself is unchanged -- it is correct for the rows it now describes' {
        $script:pvJsSrc.Contains('Compliance gaps represent licenses that may need to be added to maintain policy coverage.') | Should -BeTrue
    }

    # -Skip: at the It, not Set-ItResult inside it, matching the $script:hasNode probe in tests/HeatmapHtml.Tests.ps1
    # where node is documented as an OPTIONAL dependency. A skip is VISIBLE in the Pester
    # summary; a mid-body Set-ItResult reads as a pass in some reporters.
    #
    # Review asked for the node check to be replaced with a PowerShell source assertion so it
    # could never skip. Declined: a source assertion cannot detect a syntax error at all, so
    # that trades a skippable real check for an unskippable fake one. The repo already treats
    # node as optional and guards the two dashboards' emitted JS exactly this way.
    It 'the file still parses' -Skip:(-not (Get-Command node -ErrorAction SilentlyContinue)) {
        $out = & node --check $script:pvJsPath 2>&1
        $LASTEXITCODE | Should -Be 0 -Because "node --check reported: $out"
    }
}

# ================================================================
# Teams Rooms Pro to Basic (owner decision 2026-10-11): the .txt's TENANT RIGHT-SIZING block reaches the Word report.
# ================================================================
# The Word generator reads only the .txt narrative, never the exec CSV's Tenant rows, so the Rooms amount that joined
# Estimated Optimization Potential needs a narrative block and a parser for it. The real parse loop is lifted out of
# M365-AssessmentDoc.ps1 (anchor to anchor, never a copy kept here) and run against .txt fixtures, one of them written by
# the real Export-OptimizationSummaryText, so the emitter and the parser cannot drift apart unseen.
Describe 'M365-AssessmentDoc.ps1 -- TENANT RIGHT-SIZING block parse (Teams Rooms Pro to Basic, 2026-10-11)' {
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
        Import-Module "$PSScriptRoot\..\modules\SummaryEngine.psm1" -Force -DisableNameChecking
        $null = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue 6> $null

        # The shipped parse loop, from its first helper function to the heatmap-override comment, run under StrictMode
        # exactly as the script runs it; returns the $result hashtable it builds.
        function script:Invoke-TxtParseFixture {
            param([string[]]$TxtLines)
            $startIdx = $script:docSrc.IndexOf('function Get-LineValue([string]$line) {')
            $endIdx   = $script:docSrc.IndexOf('Override financial data from HTML heatmap')
            if ($startIdx -lt 0 -or $endIdx -lt 0 -or $endIdx -le $startIdx) {
                throw 'Could not locate the .txt parse loop anchors in M365-AssessmentDoc.ps1 -- source shape changed, update this harness'
            }
            $blockText = $script:docSrc.Substring($startIdx, $endIdx - $startIdx)
            $lines = @($TxtLines)
            $CustomerName = 'Contoso'
            $sb = [scriptblock]::Create("Set-StrictMode -Version Latest`n" + $blockText + "`n`$result")
            & $sb
        }

        # A .txt in the shipped shape (de-DE grouping): exec summary, both tiers, Other savings, the pool block, then the new block.
        $euro = [string][char]0x20AC
        $script:rmTxtBlock = @(
            '  TENANT RIGHT-SIZING -- Teams Rooms:'
            "    Teams Rooms Pro to Basic: 3 of 3 rooms -- ${euro}1.249,20/yr (0/25 free Basic slots used)"
            '    Note: Teams Rooms Basic is free for up to 25 certified devices per tenant. Included in Estimated Optimization Potential total.'
        )
        $script:rmTxtHead = @(
            'M365 LICENSE ASSESSMENT SUMMARY'
            '2026-10-11'
            'Report Period: D90'
            'Tenant: contoso.com'
            '================================================================'
            'EXECUTIVE FINANCIAL SUMMARY'
            "  Total Annual M365 Spend      : ${euro}9.940,80"
            "  Estimated Optimization Potential   : ${euro}11.190,00  (112.6% of annual spend)"
            ''
            '  TIER 1 -- Quick Wins:'
            "    Dormant accounts (no sign-in >30d)     : ${euro}420,00  (1 flagged, 1 primary)"
            '    ----------------------------------------'
            "    Tier 1 Subtotal             : ${euro}420,00/yr  (4.2%)"
            ''
            '  TIER 2 -- Right-Sizing Opportunities:'
            "    Exchange Plan 2 -> Plan 1 (mailbox <50 GB)        : ${euro}100,00  (1 users)"
            '    ----------------------------------------'
            "    Tier 2 Subtotal             : ${euro}100,00/yr  (1.0%)"
            "    Other savings (Tier-3-primary users' secondary reclaim) : ${euro}60,00/yr  (0.6%) -- included in Estimated Optimization Potential"
            ''
        )
        $script:rmTxtPool = @(
            '  TENANT POOL -- Unassigned License Waste:'
            "    Microsoft 365 E3: 20/100 unassigned (20%) -- ${euro}9.520,80/yr"
            '    ----------------------------------------'
            "    Pool waste total              : ${euro}9.520,80/yr  (95.8%)"
            '    Note: Unassigned licenses are paid but unused. Consider whether to reduce'
            '    the seat count at the next renewal or assign them to users. Included in Estimated Optimization Potential total.'
        )
        $script:rmTxtTail = @(
            '================================================================'
            ''
            'COST ANALYSIS (EUR):'
            "  Total monthly spend         : ${euro}828,40"
            "  Total annual spend          : ${euro}9.940,80"
        )
    }

    It 'parses the block into rooms, Pro rooms and the euro amount, and leaves every other figure where it was' {
        $r = Invoke-TxtParseFixture ($script:rmTxtHead + $script:rmTxtPool + @('') + $script:rmTxtBlock + $script:rmTxtTail)
        $euro = [string][char]0x20AC
        $r.tenantRightSizing | Should -Not -BeNullOrEmpty
        $r.tenantRightSizing.rooms | Should -Be '3'
        $r.tenantRightSizing.proRooms | Should -Be '3'
        $r.tenantRightSizing.amount | Should -Be "${euro}1.249,20"
        # Nothing else moved: the new lines were not swallowed by a Tier / Pool catch-all and did not flip the section.
        $r.optimizationPotentialExact | Should -Be "${euro}11.190,00"
        $r.tier1.subtotal | Should -Be "${euro}420,00/yr"
        $r.tier2.subtotal | Should -Be "${euro}100,00/yr"
        @($r.tier2.items).Count | Should -Be 1 -Because 'the Rooms line is not a bogus extra Tier 2 row'
        $r.tier2.items[0].category | Should -BeLike 'Exchange Plan 2*'
        $r.otherSavings | Should -Be "${euro}60,00"
        @($r.poolWaste.items).Count | Should -Be 1 -Because 'the Rooms line is not a bogus extra pool row'
        $r.poolWaste.total | Should -Be "${euro}9.520,80/yr"
    }

    It 'also parses when the tenant has no pool block (the block then follows the Tier 2 lines directly)' {
        $r = Invoke-TxtParseFixture ($script:rmTxtHead + $script:rmTxtBlock + $script:rmTxtTail)
        $r.tenantRightSizing.rooms | Should -Be '3'
        $r.tenantRightSizing.amount | Should -Be ([string][char]0x20AC + '1.249,20')
        @($r.poolWaste.items).Count | Should -Be 0
        @($r.tier2.items).Count | Should -Be 1
    }

    It 'CONTROL: a .txt without the block leaves tenantRightSizing null, so the report renders no section' {
        $r = Invoke-TxtParseFixture ($script:rmTxtHead + $script:rmTxtPool + $script:rmTxtTail)
        $r.ContainsKey('tenantRightSizing') | Should -BeTrue -Because 'the key is seeded, so StrictMode never meets a missing one'
        $r.tenantRightSizing | Should -BeNullOrEmpty
    }

    It 'agrees with the real emitter: the .txt Export-OptimizationSummaryText writes for a tenant with three Pro rooms parses back to the same rooms and amount' {
        $row = [PSCustomObject]@{
            'User Principal Name' = 'dormant@contoso.com'; 'Assessment Category' = 'Dormant'; 'Annual License Cost (EUR)' = [decimal]420
            'Estimated Annual Savings (EUR)' = [decimal]420; 'Assigned Licenses' = 'Microsoft 365 E3'; 'Assessment' = ''
            'Security Coverage' = 'Basic'; 'Compliance Coverage' = 'Basic'; 'Mailbox Type' = 'UserMailbox'; 'User Type' = 'Member'
            'Admin Roles' = ''; 'Litigation Hold' = ''; 'Department' = ''; 'Missing Data Sources' = ''; 'All Tags' = 'DORMANT'
            'Assessment Tier' = '1'  # the subtotals read the row's tier (2026-11-08); a money row without one is refused
        }
        $sku = {
            param($Part, $Enabled, $Consumed)
            [PSCustomObject]@{ SkuPartNumber = $Part; ConsumedUnits = $Consumed; CapabilityStatus = 'Enabled'; AppliesTo = 'User'
                PrepaidUnits = [PSCustomObject]@{ Enabled = $Enabled; Warning = 0; Suspended = 0 } }
        }
        $skus = @((& $sku 'SPE_E3' 100 80), (& $sku 'Microsoft_Teams_Rooms_Pro' 3 3))
        # The emitter formats with the host culture and the parser reads de-DE style text: pin the culture so the amount is
        # one string everywhere, and restore it whatever happens.
        $orig = [System.Threading.Thread]::CurrentThread.CurrentCulture
        try {
            [System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::GetCultureInfo('de-DE')
            $sum = Build-ExecutiveSummary -UserRows @($row) -SkuInventoryData @{} -SubscribedSkus $skus
            $path = Export-OptimizationSummaryText -UserRows @($row) -SummaryRows $sum -SubscribedSkus $skus -OutputFolder $TestDrive -Timestamp 'ADRM01'
        } finally { [System.Threading.Thread]::CurrentThread.CurrentCulture = $orig }
        $r = Invoke-TxtParseFixture (Get-Content -LiteralPath $path -Encoding UTF8)
        $r.tenantRightSizing | Should -Not -BeNullOrEmpty -Because 'the emitter writes the block the parser reads'
        $r.tenantRightSizing.rooms | Should -Be '3'
        $r.tenantRightSizing.proRooms | Should -Be '3'
        $r.tenantRightSizing.amount | Should -Be ([string][char]0x20AC + '1.249,20')
        @($r.tier2.items | Where-Object { $_.category -like 'Teams Rooms*' }).Count | Should -Be 0 -Because 'and the Rooms line is not a Tier row'
    }

    It 'the Teams Rooms tile is not a Tier row in the Word report (CONTROL: the same fields under another label are)' {
        $tile = { param($label) @{ label = $label; tier = 2; savings = 1249; users = 3; countOnly = $false; advisory = $false } }
        $r = Invoke-TilesBlockFixture -Tiles @(
            (& $tile 'Teams Rooms Pro to Basic'),
            (& $tile 'Teams Rooms Review'),
            @{ label = 'Exchange Plan 2 to Plan 1'; tier = 2; savings = 100; users = 2; countOnly = $false; advisory = $false },
            @{ label = 'Unassigned Licenses'; tier = 1; savings = 9999; users = 5 })
        @($r.tier2.items.category) | Should -Not -Contain 'Teams Rooms Pro to Basic' -Because 'its amount is in the .txt block and the Tenant-Level section, not the Tier 2 subtotal'
        @($r.tier2.items.category) | Should -Contain 'Teams Rooms Review' -Because 'non-vacuity: the exclusion is keyed on the label'
        @($r.tier2.items.category) | Should -Contain 'Exchange Plan 2 to Plan 1'
        @($r.tier1.items).Count | Should -Be 0 -Because 'the pool tile stays out as before'
    }

    It 'Source: $result seeds tenantRightSizing as $null, alongside the other parsed figures' {
        $script:docSrc.Contains('tenantRightSizing    = $null') | Should -BeTrue
    }

    # The seam between the parser (PowerShell) and the renderer (generate-report.js): each side is pinned on its own, so a
    # renamed key on one side would pass both. This runs the parser's own JSON through the real generator.
    It 'the parsed block renders on the Word page: the parser result, as JSON, gives the Tenant-Level Right-Sizing row (node)' -Skip:(-not $script:rmCanRender) {
        $r = Invoke-TxtParseFixture ($script:rmTxtHead + $script:rmTxtPool + @('') + $script:rmTxtBlock + $script:rmTxtTail)
        $root = (Resolve-Path "$PSScriptRoot\..").Path
        $dir = Join-Path ([System.IO.Path]::GetTempPath()) ("loa-adrm-$([guid]::NewGuid().ToString('N'))")
        New-Item -ItemType Directory -Path $dir | Out-Null
        try {
            $jsonPath = Join-Path $dir 'in.json'; $docxPath = Join-Path $dir 'out.docx'; $textPath = Join-Path $dir 'text.txt'
            [System.IO.File]::WriteAllText($jsonPath, ($r | ConvertTo-Json -Depth 10), (New-Object System.Text.UTF8Encoding $false))
            $raw = (& node (Join-Path $root 'report/generate-report.js') $jsonPath $docxPath 2>&1 | Out-String)
            $LASTEXITCODE | Should -Be 0 -Because "generate-report.js must accept the parser's JSON. Output:`n$raw"
            # The text comes back through a UTF-8 FILE, never a pipe: the euro sign does not survive the console code page.
            $probe = 'const { docxText } = require(process.argv[1]); require("fs").writeFileSync(process.argv[3], docxText(process.argv[2]), "utf8");'
            $null = & node -e $probe (Join-Path $root 'tests/js/helpers/docx.js') $docxPath $textPath 2>&1
            $text = [System.IO.File]::ReadAllText($textPath, [System.Text.Encoding]::UTF8)
        } finally { Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue }
        $euro = [string][char]0x20AC
        $text | Should -BeLike '*Tenant-Level Right-Sizing*'
        $text | Should -BeLike "*Teams Rooms Pro to Basic 3 of 3 rooms ${euro}1.249,20*"
        $text | Should -BeLike '*Tier 1 + Tier 2 + Other savings + Unassigned pool + Tenant right-sizing = *' -Because 'the fixture has Other savings, so the five-part sentence renders'
    }
}

# ================================================================
# Spend counted, not assessed (owner decision 2026-10-12): the .txt's SPEND COUNTED, NOT ASSESSED block reaches the Word report.
# ================================================================
# The Word generator reads only the .txt narrative. The block holds the tenant-level subscriptions (bought for the tenant, never a
# per-user cost) and the Dynamics 365 user licences (the audit collects no Dynamics usage), both inside Total Annual M365 Spend and in
# no saving. The real parse loop is lifted out of M365-AssessmentDoc.ps1 (anchor to anchor) and run against .txt fixtures, one of them
# written by the real Export-OptimizationSummaryText, so the emitter and the parser cannot drift apart unseen.
Describe 'M365-AssessmentDoc.ps1 -- SPEND COUNTED, NOT ASSESSED block parse (2026-10-12)' {
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
        Import-Module "$PSScriptRoot\..\modules\SummaryEngine.psm1" -Force -DisableNameChecking
        $null = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue 6> $null

        function script:Invoke-SpendParse {
            param([string[]]$TxtLines)
            $startIdx = $script:docSrc.IndexOf('function Get-LineValue([string]$line) {')
            $endIdx   = $script:docSrc.IndexOf('Override financial data from HTML heatmap')
            if ($startIdx -lt 0 -or $endIdx -lt 0 -or $endIdx -le $startIdx) {
                throw 'Could not locate the .txt parse loop anchors in M365-AssessmentDoc.ps1 -- source shape changed, update this harness'
            }
            $blockText = $script:docSrc.Substring($startIdx, $endIdx - $startIdx)
            $lines = @($TxtLines)
            $CustomerName = 'Contoso'
            $sb = [scriptblock]::Create("Set-StrictMode -Version Latest`n" + $blockText + "`n`$result")
            & $sb
        }

        $euro = [string][char]0x20AC
        $script:spHead = @(
            'M365 LICENSE ASSESSMENT SUMMARY'
            '2026-10-12'
            'Report Period: D90'
            'Tenant: contoso.com'
            '================================================================'
            'EXECUTIVE FINANCIAL SUMMARY'
            "  Total Annual M365 Spend      : ${euro}24.000,00"
            "  Estimated Optimization Potential   : ${euro}2.400,00  (10.0% of annual spend)"
            ''
            '  TIER 1 -- Quick Wins:'
            "    Dormant accounts (no sign-in >30d)     : ${euro}420,00  (1 flagged, 1 primary)"
            '    ----------------------------------------'
            "    Tier 1 Subtotal             : ${euro}420,00/yr  (1.8%)"
            ''
            '  TIER 2 -- Right-Sizing Opportunities:'
            "    Exchange Plan 2 -> Plan 1 (mailbox <50 GB)        : ${euro}100,00  (1 users)"
            '    ----------------------------------------'
            "    Tier 2 Subtotal             : ${euro}100,00/yr  (0.4%)"
            ''
        )
        $script:spBlock = @(
            '  SPEND COUNTED, NOT ASSESSED:'
            '    Tenant-level subscriptions (bought for the tenant, never a per-user cost):'
            "      Dataverse Database Capacity: 20 unit(s) -- ${euro}8.328,00/yr"
            "      Office 365 Extra File Storage: 1000 unit(s) -- ${euro}2.160,00/yr"
            "      Tenant-level subscriptions total : ${euro}10.488,00/yr  (43.7%)"
            "    Dynamics 365 user licences: 3 account(s) -- ${euro}3.276,00/yr counted in spend; no assessment books them (no Dynamics usage is collected)"
            '    Note: these amounts are inside Total Annual M365 Spend and in no saving.'
        )
        $script:spTail = @(
            '================================================================'
            ''
            'COST ANALYSIS (EUR):'
            "  Total monthly spend         : ${euro}2.000,00"
            "  Total annual spend          : ${euro}24.000,00"
        )
    }

    It 'parses the block into the subscriptions, their total and the Dynamics accounts, and leaves every other figure where it was' {
        $r = Invoke-SpendParse ($script:spHead + $script:spBlock + $script:spTail)
        $euro = [string][char]0x20AC
        $r.spendNotAssessed | Should -Not -BeNullOrEmpty
        @($r.spendNotAssessed.items).Count | Should -Be 2
        $r.spendNotAssessed.items[0].name | Should -Be 'Dataverse Database Capacity'
        $r.spendNotAssessed.items[0].units | Should -Be '20'
        $r.spendNotAssessed.items[0].amount | Should -Be "${euro}8.328,00"
        $r.spendNotAssessed.items[1].name | Should -Be 'Office 365 Extra File Storage'
        $r.spendNotAssessed.items[1].units | Should -Be '1000'
        $r.spendNotAssessed.items[1].amount | Should -Be "${euro}2.160,00"
        $r.spendNotAssessed.total | Should -Be "${euro}10.488,00"
        $r.spendNotAssessed.dynamics.accounts | Should -Be '3'
        $r.spendNotAssessed.dynamics.amount | Should -Be "${euro}3.276,00"
        # Nothing else moved: the new lines were not swallowed by a Tier / Pool catch-all and did not flip the section.
        $r.totalAnnualSpend | Should -Be "${euro}24.000,00"
        $r.optimizationPotentialExact | Should -Be "${euro}2.400,00"
        $r.tier1.subtotal | Should -Be "${euro}420,00/yr"
        $r.tier2.subtotal | Should -Be "${euro}100,00/yr"
        @($r.tier1.items).Count | Should -Be 1 -Because 'the block''s lines are not bogus extra Tier 1 rows'
        @($r.tier2.items).Count | Should -Be 1 -Because 'the block''s lines are not bogus extra Tier 2 rows'
        @($r.poolWaste.items).Count | Should -Be 0 -Because 'the block''s lines are not pool rows'
        $r.tenantRightSizing | Should -BeNullOrEmpty
    }

    It 'CONTROL: a .txt without the block leaves spendNotAssessed null, so the report renders no section; the key is seeded' {
        $r = Invoke-SpendParse ($script:spHead + $script:spTail)
        $r.ContainsKey('spendNotAssessed') | Should -BeTrue -Because 'the key is seeded, so StrictMode never meets a missing one'
        $r.spendNotAssessed | Should -BeNullOrEmpty
    }

    It 'a block with only the Dynamics line, or only the subscriptions, parses what it has and nothing else' {
        $dynOnly = Invoke-SpendParse ($script:spHead + @($script:spBlock[0], $script:spBlock[5], $script:spBlock[6]) + $script:spTail)
        @($dynOnly.spendNotAssessed.items).Count | Should -Be 0
        $dynOnly.spendNotAssessed.total | Should -Be ''
        $dynOnly.spendNotAssessed.dynamics.accounts | Should -Be '3'
        $tenantOnly = Invoke-SpendParse ($script:spHead + $script:spBlock[0..4] + @($script:spBlock[6]) + $script:spTail)
        @($tenantOnly.spendNotAssessed.items).Count | Should -Be 2
        $tenantOnly.spendNotAssessed.dynamics | Should -BeNullOrEmpty
    }

    It 'a subscription NAME that carries a section word cannot flip the parser''s section: it is a spend row, and the tiers around it keep their own' {
        $euro = [string][char]0x20AC
        $block = @(
            '  SPEND COUNTED, NOT ASSESSED:'
            '    Tenant-level subscriptions (bought for the tenant, never a per-user cost):'
            "      Dynamics 365 for Marketing Addnl Contacts Tier 1: 5 unit(s) -- ${euro}60,00/yr"
            "      Tenant-level subscriptions total : ${euro}60,00/yr  (0.3%)"
            '    Note: these amounts are inside Total Annual M365 Spend and in no saving.'
        )
        $r = Invoke-SpendParse ($script:spHead + $block + $script:spTail)
        @($r.spendNotAssessed.items).Count | Should -Be 1
        $r.spendNotAssessed.items[0].name | Should -Be 'Dynamics 365 for Marketing Addnl Contacts Tier 1'
        @($r.tier1.items).Count | Should -Be 1 -Because 'the name''s "Tier 1" did not open the Tier 1 section'
        $r.tier1.subtotal | Should -Be "${euro}420,00/yr"
        $r.tier2.subtotal | Should -Be "${euro}100,00/yr"
        # CONTROL: the same words on a line the spend matchers do not read DO switch the section (the parser's own rule), so the guard above is real.
        $control = Invoke-SpendParse ($script:spHead + @('  Contoso Tier 1 review pending') + $script:spTail)
        $control.spendNotAssessed | Should -BeNullOrEmpty
    }

    It 'the Note line is not parsed as spend, and a line with a euro amount but no unit count is not a subscription' {
        $euro = [string][char]0x20AC
        $block = @(
            '  SPEND COUNTED, NOT ASSESSED:'
            "    Something else: ${euro}1.000,00/yr"
            '    Note: these amounts are inside Total Annual M365 Spend and in no saving.'
        )
        $r = Invoke-SpendParse ($script:spHead + $block + $script:spTail)
        $r.spendNotAssessed | Should -BeNullOrEmpty
        $r.totalAnnualSpend | Should -Be "${euro}24.000,00" -Because 'the Note names Total Annual M365 Spend and must not overwrite it'
    }

    It 'agrees with the real emitter: the .txt Export-OptimizationSummaryText writes parses back to the same subscriptions, total and Dynamics accounts' {
        $mk = {
            param($Part, $Enabled, $Consumed, $AppliesTo)
            [PSCustomObject]@{ SkuPartNumber = $Part; ConsumedUnits = $Consumed; CapabilityStatus = 'Enabled'; AppliesTo = $AppliesTo
                PrepaidUnits = [PSCustomObject]@{ Enabled = $Enabled; Warning = 0; Suspended = 0 } }
        }
        $row = {
            param($Upn, $Dyn)
            [PSCustomObject]@{
                'User Principal Name' = $Upn; 'Assessment Category' = 'No Findings'; 'Annual License Cost (EUR)' = [decimal]476.04
                'Unassessed Licence Cost (EUR)' = [decimal]$Dyn
                'Estimated Annual Savings (EUR)' = [decimal]0; 'Assigned Licenses' = 'SPE_E3'; 'Assessment' = ''
                'Security Coverage' = 'Basic'; 'Compliance Coverage' = 'Basic'; 'Mailbox Type' = 'UserMailbox'; 'User Type' = 'Member'
                'Admin Roles' = ''; 'Litigation Hold' = ''; 'Department' = ''; 'Missing Data Sources' = ''; 'All Tags' = ''
            }
        }
        $rows = @((& $row 'a@contoso.com' 1092), (& $row 'b@contoso.com' 1092), (& $row 'c@contoso.com' 1092))
        $skus = @(
            (& $mk 'SPE_E3' 3 3 'User'), (& $mk 'DYN365_ENTERPRISE_SALES' 3 3 'User'),
            (& $mk 'SHAREPOINTSTORAGE' 1000 0 'Company'), (& $mk 'CDS_DB_CAPACITY' 20 0 'Company'),
            (& $mk 'CDS_LOG_CAPACITY' 5 0 'Company')
        )
        $orig = [System.Threading.Thread]::CurrentThread.CurrentCulture
        try {
            [System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::GetCultureInfo('de-DE')
            $sum = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{} -SubscribedSkus $skus
            $path = Export-OptimizationSummaryText -UserRows $rows -SummaryRows $sum -SubscribedSkus $skus -OutputFolder $TestDrive -Timestamp 'ADSP01'
        } finally { [System.Threading.Thread]::CurrentThread.CurrentCulture = $orig }
        $r = Invoke-SpendParse (Get-Content -LiteralPath $path -Encoding UTF8)
        $euro = [string][char]0x20AC
        $r.spendNotAssessed | Should -Not -BeNullOrEmpty -Because 'the emitter writes the block the parser reads'
        @($r.spendNotAssessed.items).Count | Should -Be 2 -Because 'the unpriced capacity (CDS_LOG_CAPACITY) is in no amount, so it is not a row'
        $r.spendNotAssessed.items[0].name | Should -Be 'Dataverse Database Capacity'
        $r.spendNotAssessed.items[0].amount | Should -Be "${euro}8.328,00"
        $r.spendNotAssessed.items[1].name | Should -Be 'Office 365 Extra File Storage'
        $r.spendNotAssessed.items[1].units | Should -Be '1000'
        $r.spendNotAssessed.items[1].amount | Should -Be "${euro}2.160,00"
        $r.spendNotAssessed.total | Should -Be "${euro}10.488,00"
        $r.spendNotAssessed.dynamics.accounts | Should -Be '3'
        $r.spendNotAssessed.dynamics.amount | Should -Be "${euro}3.276,00"
        # The headline total the parser reads is the one that contains these amounts: 3 x 476.04 x ... + 3.276,00 + 10.488,00.
        $r.totalAnnualSpend | Should -Be "${euro}$((3 * 476.04 + 3276 + 10488).ToString('N2', [System.Globalization.CultureInfo]::GetCultureInfo('de-DE')))" `
            -Because 'Total Annual M365 Spend carries the assessable cost, the Dynamics licences and the tenant-level subscriptions'
        @($r.tier1.items | Where-Object { $_.category -like 'Dataverse*' -or $_.category -like 'Office 365 Extra*' }).Count | Should -Be 0 -Because 'and none of it is a Tier row'
    }

    It 'the Dynamics line extended with the part that is BOOKED for removal (owner decision 2026-10-12, the second one) still parses: the head is byte-identical, the parser keeps the COUNTED amount, and the new Note does not disturb the block (de-DE figures)' {
        $euro = [string][char]0x20AC
        $head = "    Dynamics 365 user licences: 3 account(s) -- ${euro}3.276,00/yr counted in spend; "
        $partial = $head + "${euro}1.092,00/yr of it on 1 disabled, dormant or never-signed-in account(s) is booked for removal, the rest is not assessed (no Dynamics usage is collected)"
        $all = $head + "${euro}3.276,00/yr of it on 3 disabled, dormant or never-signed-in account(s) is booked for removal (no Dynamics usage is collected)"
        $note = '    Note: these amounts are inside Total Annual M365 Spend and in no saving, apart from the Dynamics 365 amount booked for removal above.'
        foreach ($line in @($partial, $all)) {
            $r = Invoke-SpendParse ($script:spHead + @($script:spBlock[0..4]) + @($line, $note) + $script:spTail)
            $r.spendNotAssessed.dynamics.accounts | Should -Be '3'
            $r.spendNotAssessed.dynamics.amount | Should -Be "${euro}3.276,00" -Because 'the counted spend, read off the head of the line; the booked part after it is a second amount the anchored pattern never reaches'
            @($r.spendNotAssessed.items).Count | Should -Be 2
            $r.spendNotAssessed.total | Should -Be "${euro}10.488,00"
            # Nothing else moved: the longer line and the longer Note were not swallowed by a Tier / Pool catch-all, and the Note (which names Total Annual
            # M365 Spend) did not overwrite the spend.
            $r.totalAnnualSpend | Should -Be "${euro}24.000,00"
            $r.optimizationPotentialExact | Should -Be "${euro}2.400,00"
            $r.tier1.subtotal | Should -Be "${euro}420,00/yr"
            $r.tier2.subtotal | Should -Be "${euro}100,00/yr"
            @($r.tier1.items).Count | Should -Be 1
            @($r.tier2.items).Count | Should -Be 1
            @($r.poolWaste.items).Count | Should -Be 0
        }
        # CONTROL: the head of the line is what the anchored pattern needs -- a line whose head changed would not parse, so the head is pinned above.
        $r = Invoke-SpendParse ($script:spHead + @($script:spBlock[0..4]) + @("    Dynamics 365 licences: 3 account(s) -- ${euro}3.276,00/yr", $note) + $script:spTail)
        $r.spendNotAssessed.dynamics | Should -BeNullOrEmpty -Because 'non-vacuity: the pattern is anchored on the head'
    }

    It 'agrees with the real emitter on a partly claimed Dynamics spend: the line it writes under de-DE parses back to the counted amount, and says what is booked' {
        $mk = {
            param($Part, $Enabled, $Consumed, $AppliesTo)
            [PSCustomObject]@{ SkuPartNumber = $Part; ConsumedUnits = $Consumed; CapabilityStatus = 'Enabled'; AppliesTo = $AppliesTo
                PrepaidUnits = [PSCustomObject]@{ Enabled = $Enabled; Warning = 0; Suspended = 0 } }
        }
        $row = {
            param($Upn, $Claimed)
            [PSCustomObject]@{
                'User Principal Name' = $Upn; 'Assessment Category' = 'No Findings'; 'Annual License Cost (EUR)' = [decimal]476.04
                'Unassessed Licence Cost (EUR)' = [decimal]1092; 'Unassessed Licence Claimed (EUR)' = [decimal]$Claimed
                'Estimated Annual Savings (EUR)' = [decimal]0; 'Assigned Licenses' = 'SPE_E3'; 'Assessment' = ''
                'Security Coverage' = 'Basic'; 'Compliance Coverage' = 'Basic'; 'Mailbox Type' = 'UserMailbox'; 'User Type' = 'Member'
                'Admin Roles' = ''; 'Litigation Hold' = ''; 'Department' = ''; 'Missing Data Sources' = ''; 'All Tags' = ''
            }
        }
        $rows = @((& $row 'a@contoso.com' 1092), (& $row 'b@contoso.com' 0), (& $row 'c@contoso.com' 1092))
        $skus = @((& $mk 'SPE_E3' 3 3 'User'), (& $mk 'DYN365_ENTERPRISE_SALES' 3 3 'User'), (& $mk 'SHAREPOINTSTORAGE' 1000 0 'Company'))
        $orig = [System.Threading.Thread]::CurrentThread.CurrentCulture
        try {
            [System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::GetCultureInfo('de-DE')
            $sum = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{} -SubscribedSkus $skus
            $path = Export-OptimizationSummaryText -UserRows $rows -SummaryRows $sum -SubscribedSkus $skus -OutputFolder $TestDrive -Timestamp 'ADSP03'
        } finally { [System.Threading.Thread]::CurrentThread.CurrentCulture = $orig }
        $lines = @(Get-Content -LiteralPath $path -Encoding UTF8)
        $euro = [string][char]0x20AC
        @($lines | Where-Object { $_ -ceq "    Dynamics 365 user licences: 3 account(s) -- ${euro}3.276,00/yr counted in spend; ${euro}2.184,00/yr of it on 2 disabled, dormant or never-signed-in account(s) is booked for removal, the rest is not assessed (no Dynamics usage is collected)" }).Count |
            Should -Be 1 -Because 'two of the three holders claim: 2 x 1.092,00 of the counted 3.276,00'
        @($lines | Where-Object { $_ -ceq "    Dynamics 365 user licences booked for removal: 2 account(s) -- ${euro}2.184,00/yr (disabled, dormant or never signed in)" }).Count |
            Should -Be 1 -Because 'the booked part has a line of its own, which the parser reads'
        @($lines | Where-Object { $_ -ceq '    Note: these amounts are inside Total Annual M365 Spend and in no saving, apart from the Dynamics 365 amount booked for removal above.' }).Count | Should -Be 1
        $r = Invoke-SpendParse $lines
        $r.spendNotAssessed.dynamics.accounts | Should -Be '3'
        $r.spendNotAssessed.dynamics.amount | Should -Be "${euro}3.276,00" -Because 'the parser reads the COUNTED amount off the head, not the booked one after it'
        $r.spendNotAssessed.dynamicsClaimed.accounts | Should -Be '2' -Because 'the booked part comes off the line of its own (the first fix round), under de-DE'
        $r.spendNotAssessed.dynamicsClaimed.amount | Should -Be "${euro}2.184,00"
        # CONTROL: the same rows without a claim read the old line, to the byte.
        $unclaimed = @($rows | ForEach-Object { $_ | Select-Object -Property * -ExcludeProperty 'Unassessed Licence Claimed (EUR)' })
        try {
            [System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::GetCultureInfo('de-DE')
            $sum2 = Build-ExecutiveSummary -UserRows $unclaimed -SkuInventoryData @{} -SubscribedSkus $skus
            $path2 = Export-OptimizationSummaryText -UserRows $unclaimed -SummaryRows $sum2 -SubscribedSkus $skus -OutputFolder $TestDrive -Timestamp 'ADSP04'
        } finally { [System.Threading.Thread]::CurrentThread.CurrentCulture = $orig }
        $lines2 = @(Get-Content -LiteralPath $path2 -Encoding UTF8)
        @($lines2 | Where-Object { $_ -ceq "    Dynamics 365 user licences: 3 account(s) -- ${euro}3.276,00/yr counted in spend; no assessment books them (no Dynamics usage is collected)" }).Count | Should -Be 1
        @($lines2 | Where-Object { $_ -ceq '    Note: these amounts are inside Total Annual M365 Spend and in no saving.' }).Count | Should -Be 1
        @($lines2 | Where-Object { $_ -like '*booked for removal*' }).Count | Should -Be 0 -Because 'nothing booked, no line'
        (Invoke-SpendParse $lines2).spendNotAssessed.dynamicsClaimed | Should -BeNullOrEmpty -Because 'and the key stays null, so the report renders the section as it always did'
    }

    It 'the booked line is read by a pattern of its own: the counted line never matches it and it never matches the counted line, in any order, and it alone sets only the key it owns (the first fix round)' {
        $euro = [string][char]0x20AC
        $counted = "    Dynamics 365 user licences: 3 account(s) -- ${euro}3.276,00/yr counted in spend; ${euro}2.184,00/yr of it on 2 disabled, dormant or never-signed-in account(s) is booked for removal, the rest is not assessed (no Dynamics usage is collected)"
        $booked = "    Dynamics 365 user licences booked for removal: 2 account(s) -- ${euro}2.184,00/yr (disabled, dormant or never signed in)"
        $note = '    Note: these amounts are inside Total Annual M365 Spend and in no saving, apart from the Dynamics 365 amount booked for removal above.'
        foreach ($order in @(@($counted, $booked), @($booked, $counted))) {
            $r = Invoke-SpendParse ($script:spHead + @($script:spBlock[0..4]) + $order + @($note) + $script:spTail)
            $r.spendNotAssessed.dynamics.accounts | Should -Be '3'
            $r.spendNotAssessed.dynamics.amount | Should -Be "${euro}3.276,00" -Because 'the counted line sets the counted amount whichever line comes first'
            $r.spendNotAssessed.dynamicsClaimed.accounts | Should -Be '2'
            $r.spendNotAssessed.dynamicsClaimed.amount | Should -Be "${euro}2.184,00"
            @($r.spendNotAssessed.items).Count | Should -Be 2 -Because 'the booked line is not a subscription row either'
            $r.tier1.subtotal | Should -Be "${euro}420,00/yr" -Because 'nor did it flip the section'
        }
        # the booked line ALONE: only the key it owns is set, the counted Dynamics amount is not invented from it
        $alone = Invoke-SpendParse ($script:spHead + @($script:spBlock[0], $booked) + $script:spTail)
        $alone.spendNotAssessed.dynamicsClaimed.amount | Should -Be "${euro}2.184,00"
        $alone.spendNotAssessed.dynamics | Should -BeNullOrEmpty -Because 'the pattern of the counted line needs the colon right after "licences"'
        # and the counted line alone sets no booked key
        $countedOnly = Invoke-SpendParse ($script:spHead + @($script:spBlock[0..4]) + @($counted) + $script:spTail)
        $countedOnly.spendNotAssessed.dynamicsClaimed | Should -BeNullOrEmpty
    }

    It 'agrees with the real emitter in en-US as well as de-DE: the booked line the .txt writes parses back into dynamicsClaimed, and a tenant with nothing booked leaves it null (the first fix round)' {
        $mk = {
            param($Part, $Enabled, $Consumed, $AppliesTo)
            [PSCustomObject]@{ SkuPartNumber = $Part; ConsumedUnits = $Consumed; CapabilityStatus = 'Enabled'; AppliesTo = $AppliesTo
                PrepaidUnits = [PSCustomObject]@{ Enabled = $Enabled; Warning = 0; Suspended = 0 } }
        }
        $row = {
            param($Upn, $Claimed)
            [PSCustomObject]@{
                'User Principal Name' = $Upn; 'Assessment Category' = 'No Findings'; 'Annual License Cost (EUR)' = [decimal]476.04
                'Unassessed Licence Cost (EUR)' = [decimal]1092; 'Unassessed Licence Claimed (EUR)' = [decimal]$Claimed
                'Estimated Annual Savings (EUR)' = [decimal]0; 'Assigned Licenses' = 'SPE_E3'; 'Assessment' = ''
                'Security Coverage' = 'Basic'; 'Compliance Coverage' = 'Basic'; 'Mailbox Type' = 'UserMailbox'; 'User Type' = 'Member'
                'Admin Roles' = ''; 'Litigation Hold' = ''; 'Department' = ''; 'Missing Data Sources' = ''; 'All Tags' = ''
            }
        }
        $skus = @((& $mk 'SPE_E3' 3 3 'User'), (& $mk 'DYN365_ENTERPRISE_SALES' 3 3 'User'))
        $orig = [System.Threading.Thread]::CurrentThread.CurrentCulture
        $stamp = 0
        try {
            foreach ($culture in @('en-US', 'de-DE')) {
                $info = [System.Globalization.CultureInfo]::GetCultureInfo($culture)
                [System.Threading.Thread]::CurrentThread.CurrentCulture = $info
                foreach ($claimedEach in @(1092, 0)) {
                    $stamp++
                    $rows = @((& $row 'a@contoso.com' $claimedEach), (& $row 'b@contoso.com' $claimedEach), (& $row 'c@contoso.com' 0))
                    $sum = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{} -SubscribedSkus $skus
                    $path = Export-OptimizationSummaryText -UserRows $rows -SummaryRows $sum -SubscribedSkus $skus -OutputFolder $TestDrive -Timestamp "ADSP1$stamp"
                    $r = Invoke-SpendParse (Get-Content -LiteralPath $path -Encoding UTF8)
                    $euro = [string][char]0x20AC
                    $r.spendNotAssessed.dynamics.accounts | Should -Be '3' -Because "$culture : the counted line parses"
                    if ($claimedEach -gt 0) {
                        $r.spendNotAssessed.dynamicsClaimed | Should -Not -BeNullOrEmpty -Because "$culture : the emitter writes the booked line the parser reads"
                        $r.spendNotAssessed.dynamicsClaimed.accounts | Should -Be '2'
                        $r.spendNotAssessed.dynamicsClaimed.amount | Should -Be ($euro + (2184).ToString('N2', $info)) -Because "$culture : the booked amount, in the culture the .txt was written in"
                    } else {
                        $r.spendNotAssessed.dynamicsClaimed | Should -BeNullOrEmpty -Because "$culture : nothing booked, no line, key null"
                    }
                }
            }
        } finally { [System.Threading.Thread]::CurrentThread.CurrentCulture = $orig }
    }

    It 'a subscription whose name carries a section word is written with a hyphen by the emitter, so no reader of the .txt mistakes it for a section' {
        $mk = {
            param($Part, $Enabled, $Consumed, $AppliesTo)
            [PSCustomObject]@{ SkuPartNumber = $Part; ConsumedUnits = $Consumed; CapabilityStatus = 'Enabled'; AppliesTo = $AppliesTo
                PrepaidUnits = [PSCustomObject]@{ Enabled = $Enabled; Warning = 0; Suspended = 0 } }
        }
        $row = [PSCustomObject]@{
            'User Principal Name' = 'a@contoso.com'; 'Assessment Category' = 'No Findings'; 'Annual License Cost (EUR)' = [decimal]476.04
            'Unassessed Licence Cost (EUR)' = [decimal]0; 'Estimated Annual Savings (EUR)' = [decimal]0; 'Assigned Licenses' = 'SPE_E3'; 'Assessment' = ''
            'Security Coverage' = 'Basic'; 'Compliance Coverage' = 'Basic'; 'Mailbox Type' = 'UserMailbox'; 'User Type' = 'Member'
            'Admin Roles' = ''; 'Litigation Hold' = ''; 'Department' = ''; 'Missing Data Sources' = ''; 'All Tags' = ''
        }
        $skus = @((& $mk 'SPE_E3' 3 3 'User'), (& $mk 'DYN365_MARKETING_CONTACT_ADDON' 5 0 'Company'))
        # The catalogue names DYN365_MARKETING_CONTACT_ADDON "Dynamics 365 for Marketing Addnl Contacts Tier 1" and holds no price for it:
        # a price is set on the module's own catalogue for this one test and taken off again.
        InModuleScope Helpers { $script:SkuData.MonthlyPrices['DYN365_MARKETING_CONTACT_ADDON'] = [decimal]1.00 }
        try {
            $sum = Build-ExecutiveSummary -UserRows @($row) -SkuInventoryData @{} -SubscribedSkus $skus
            $path = Export-OptimizationSummaryText -UserRows @($row) -SummaryRows $sum -SubscribedSkus $skus -OutputFolder $TestDrive -Timestamp 'ADSP02'
        } finally {
            InModuleScope Helpers { [void]$script:SkuData.MonthlyPrices.Remove('DYN365_MARKETING_CONTACT_ADDON') }
        }
        $lines = @(Get-Content -LiteralPath $path -Encoding UTF8)
        @($lines | Where-Object { $_ -match 'Addnl Contacts Tier-1: 5 unit\(s\) --' }).Count | Should -Be 1 -Because 'the emitter hyphenates the section word'
        @($lines | Where-Object { $_ -match 'Addnl Contacts Tier 1' }).Count | Should -Be 0
        $r = Invoke-SpendParse $lines
        @($r.spendNotAssessed.items).Count | Should -Be 1
        $r.spendNotAssessed.items[0].name | Should -Be 'Dynamics 365 for Marketing Addnl Contacts Tier-1'
    }

    It 'the parsed block renders on the Word page: the parser result, as JSON, gives the Spend Counted, Not Assessed section (node)' -Skip:(-not $script:rmCanRender) {
        $r = Invoke-SpendParse ($script:spHead + $script:spBlock + $script:spTail)
        $root = (Resolve-Path "$PSScriptRoot\..").Path
        $dir = Join-Path ([System.IO.Path]::GetTempPath()) ("loa-adsp-$([guid]::NewGuid().ToString('N'))")
        New-Item -ItemType Directory -Path $dir | Out-Null
        try {
            $jsonPath = Join-Path $dir 'in.json'; $docxPath = Join-Path $dir 'out.docx'; $textPath = Join-Path $dir 'text.txt'
            [System.IO.File]::WriteAllText($jsonPath, ($r | ConvertTo-Json -Depth 10), (New-Object System.Text.UTF8Encoding $false))
            $raw = (& node (Join-Path $root 'report/generate-report.js') $jsonPath $docxPath 2>&1 | Out-String)
            $LASTEXITCODE | Should -Be 0 -Because "generate-report.js must accept the parser's JSON. Output:`n$raw"
            $probe = 'const { docxText } = require(process.argv[1]); require("fs").writeFileSync(process.argv[3], docxText(process.argv[2]), "utf8");'
            $null = & node -e $probe (Join-Path $root 'tests/js/helpers/docx.js') $docxPath $textPath 2>&1
            $text = [System.IO.File]::ReadAllText($textPath, [System.Text.Encoding]::UTF8)
        } finally { Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue }
        $euro = [string][char]0x20AC
        $text | Should -BeLike '*Spend Counted, Not Assessed*'
        $text | Should -BeLike "*Dataverse Database Capacity 20 ${euro}8.328,00*"
        $text | Should -BeLike "*Office 365 Extra File Storage 1000 ${euro}2.160,00*"
        $text | Should -BeLike "*Tenant-level subscriptions total: ${euro}10.488,00*"
        $text | Should -BeLike "*Dynamics 365 user licenses: 3 account(s), ${euro}3.276,00/yr*"
    }

    It 'Source: $result seeds spendNotAssessed as $null, alongside the other parsed figures' {
        $script:docSrc.Contains('spendNotAssessed     = $null') | Should -BeTrue
    }
}

# ================================================================
# The Copilot pipeline block reaches the Word report (PR 3, Task 5; plan evidence E1 and E1b)
# ================================================================
# SummaryEngine writes the COPILOT RECLAIM PIPELINE tree with ASCII "+--" lines and a "<-" note, but this parser's COPILOT case read only the box-drawing tree and the
# left arrow. Until PR 3 every tree line was therefore dropped from the Word items table (the three counts read 0 from the .txt; the heatmap's COPILOT_ROI override hid
# it) and one tree line was read a second time by the unanchored second pattern. The audit-log twin adds a STATE line whose value is words ("measured in the last 90
# days"), which the numeric tree pattern can never match, so an explicit branch reads it first. The real parse loop is lifted out of M365-AssessmentDoc.ps1 (anchor to
# anchor, never a copy kept here) and run over blocks written by the REAL Export-OptimizationSummaryText. No HTML is present, so the COPILOT_ROI override never runs and
# the counts come from the .txt alone -- which is what makes the parser's own reading visible.
Describe 'M365-AssessmentDoc.ps1 -- the Copilot pipeline block parse (the +-- tree, the <- note, the audit-log lines; PR 3, Task 5)' {
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
        Import-Module "$PSScriptRoot\..\modules\SummaryEngine.psm1" -Force -DisableNameChecking
        $null = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue 6> $null

        # The shipped parse loop, from its first helper function to the heatmap-override comment, run under StrictMode exactly as the script runs it.
        function script:Invoke-CopilotParseFixture {
            param([string[]]$TxtLines)
            $startIdx = $script:docSrc.IndexOf('function Get-LineValue([string]$line) {')
            $endIdx   = $script:docSrc.IndexOf('Override financial data from HTML heatmap')
            if ($startIdx -lt 0 -or $endIdx -lt 0 -or $endIdx -le $startIdx) {
                throw 'Could not locate the .txt parse loop anchors in M365-AssessmentDoc.ps1 -- source shape changed, update this harness'
            }
            $blockText = $script:docSrc.Substring($startIdx, $endIdx - $startIdx)
            $lines = @($TxtLines)
            $CustomerName = 'Contoso'
            $sb = [scriptblock]::Create("Set-StrictMode -Version Latest`n" + $blockText + "`n`$result")
            & $sb
        }

        # Three real holders -- one Active, one Watchlist, one Reclaim with 312.00 -- written through the REAL summary generators. Their audit columns give the
        # plan's E1b counts: Measured 1 / 1 / 1 / 0 (no active day / 1-2 / 3 or more / unread), Observed 2 observed and 1 unread.
        function script:New-CopilotTxtLines {
            param([hashtable]$AuditArgs = @{}, [string]$Stamp)
            $row = {
                param($Upn, $Category, $Savings, $Tags, $Days, $Interactions)
                [PSCustomObject]@{
                    'User Principal Name' = $Upn; 'Assessment Category' = $Category; 'Annual License Cost (EUR)' = [decimal]717
                    'Estimated Annual Savings (EUR)' = [decimal]$Savings; 'Assigned Licenses' = 'Microsoft 365 E3'; 'Assessment' = ''
                    'Security Coverage' = 'Basic'; 'Compliance Coverage' = 'Basic'; 'Mailbox Type' = 'UserMailbox'; 'User Type' = 'Member'
                    'Admin Roles' = ''; 'Litigation Hold' = ''; 'Department' = ''; 'Missing Data Sources' = ''; 'All Tags' = $Tags
                    'Copilot Interactions' = $Interactions; 'Copilot Days Active' = $Days
                    # The subtotals read the row's tier (2026-11-08): 100's reclaim card is Tier 1, its Active and Watchlist cards Tier 2.
                    'Assessment Tier' = $(if ($Category -eq 'Copilot Reclaim') { '1' } else { '2' })
                }
            }
            $rows = @(
                (& $row 'active@contoso.com' 'Copilot Active' 0 'COPILOT_ACTIVE' 1 4)
                (& $row 'watch@contoso.com' 'Copilot At Risk' 0 'COPILOT_WATCHLIST' 3 12)
                (& $row 'reclaim@contoso.com' 'Copilot Reclaim' 312 'COPILOT_RECLAIM' 0 0)
            )
            $originalCulture = [System.Threading.Thread]::CurrentThread.CurrentCulture
            try {
                [System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::InvariantCulture
                $summary = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{} @AuditArgs
                $path = Export-OptimizationSummaryText -UserRows $rows -SummaryRows $summary -OutputFolder $TestDrive -Timestamp $Stamp @AuditArgs
            }
            finally { [System.Threading.Thread]::CurrentThread.CurrentCulture = $originalCulture }
            , @(Get-Content -LiteralPath $path -Encoding UTF8)
        }

        $script:dash = [string][char]0x2014   # the " -- " the parser puts between a count and its note ("$count -- $note")
        # What the parser must read from each block: label -> value, in order. Written once here so every It reads the same table.
        $script:cpTreeLabels = @('Properly licensed', 'KEEP (active usage)', 'WATCHLIST (at risk)', 'RECLAIM (no readiness)', 'Prerequisite missing', 'Copilot Studio', 'Reclaim savings', 'Watchlist (at risk)')
    }

    It 'E1: the real block (Unread) parses every tree line once -- 3 holders, active 1 / watchlist 1 / reclaim 1, eight items, none starting with "+--", no audit-log item' {
        $lines = New-CopilotTxtLines -Stamp 'ADCP01'
        @($lines | Where-Object { $_ -match '^  \+-- ' }).Count | Should -BeGreaterThan 5 -Because 'non-vacuity: the emitter wrote the ASCII tree this parser could not read'
        $r = Invoke-CopilotParseFixture $lines
        $r.copilot.totalHolders | Should -Be 3
        $r.copilot.activeCount | Should -Be 1
        $r.copilot.watchlistCount | Should -Be 1
        $r.copilot.reclaimCount | Should -Be 1
        $labels = @($r.copilot.items | ForEach-Object { $_[0] })
        $labels.Count | Should -Be 8
        ($labels -join '|') | Should -BeExactly ($script:cpTreeLabels -join '|') -Because 'each label once, in the block''s order (the tree line WATCHLIST (at risk) and the trailing Watchlist (at risk) differ in case only)'
        @($labels | Where-Object { $_ -like '+--*' }).Count | Should -Be 0 -Because 'the unanchored second pattern read the WATCHLIST tree line a second time with its "+--" prefix in the label'
        @($labels | Where-Object { $_ -match 'Audit' }).Count | Should -Be 0 -Because 'the Unread state writes no audit-log line'
        # The <- note reaches the value (the shipped parser expected the left arrow and dropped it).
        $keep = @($r.copilot.items | Where-Object { $_[0] -ceq 'KEEP (active usage)' })
        $keep.Count | Should -Be 1
        $keep[0][1] | Should -BeExactly ("1 $($script:dash) Copilot activity detected across M365 apps")
        @($r.copilot.items | Where-Object { $_[1] -match '<-' }).Count | Should -Be 0 -Because 'no ASCII arrow is left in a value'
    }

    It 'Measured: the state row once with its value verbatim, every bucket row once with its count and note, thirteen items, the counts unchanged' {
        $lines = New-CopilotTxtLines -AuditArgs @{ CopilotAuditState = 'Measured'; CopilotAuditWindow = 'in the last 90 days' } -Stamp 'ADCP02'
        $r = Invoke-CopilotParseFixture $lines
        $r.copilot.totalHolders | Should -Be 3
        $r.copilot.activeCount | Should -Be 1
        $r.copilot.watchlistCount | Should -Be 1
        $r.copilot.reclaimCount | Should -Be 1
        $labels = @($r.copilot.items | ForEach-Object { $_[0] })
        $labels.Count | Should -Be 13
        # The emitter writes the audit lines straight after the last tree line (Copilot Studio), above the two summary lines: that is the order the table keeps.
        ($labels -join '|') | Should -BeExactly ((@($script:cpTreeLabels[0..5]) + @('Audit log', 'Holders, no active day', 'Holders, 1-2 active days', 'Holders, 3 or more active days', 'Holders, usage unread') + @($script:cpTreeLabels[6..7])) -join '|')
        @($labels | Where-Object { $_ -like '+--*' }).Count | Should -Be 0
        $expected = [ordered]@{
            'Audit log'                      = 'measured in the last 90 days'
            'Holders, no active day'         = "1 $($script:dash) a measured zero: no Copilot interaction in the window"
            'Holders, 1-2 active days'       = "1 $($script:dash) Copilot interactions dated on 1-2 days"
            'Holders, 3 or more active days' = "1 $($script:dash) Copilot interactions dated on 3 or more days"
            'Holders, usage unread'          = "0 $($script:dash) the log could not date every interaction, the holder's count could not be read, or the holder is a guest, whose zero is not read"
        }
        foreach ($label in $expected.Keys) {
            $item = @($r.copilot.items | Where-Object { $_[0] -ceq $label })
            $item.Count | Should -Be 1 -Because "'$label' is one row of the Word table"
            $item[0][1] | Should -BeExactly $expected[$label] -Because "the value of '$label' reaches the table verbatim"
        }
    }

    It 'Observed (<Reason>): the state row once with its reason verbatim, the two bucket rows once each, eleven items, the counts unchanged' -ForEach @(
        @{ Reason = 'period incomplete'; Activity = 'Copilot interactions in the collected portions of the window, no day range asserted'; Unread = 'no Copilot interaction recorded in the collected portions of the window (not a measured zero), or an unread count' }
        @{ Reason = 'coverage not confirmed'; Activity = 'Copilot interactions in the window, coverage not confirmed, no day range asserted'; Unread = 'no Copilot interaction recorded in the window, coverage not confirmed (not a measured zero), or an unread count' }
    ) {
        $lines = New-CopilotTxtLines -AuditArgs @{ CopilotAuditState = 'Observed'; CopilotAuditReason = $Reason; CopilotAuditWindow = 'in the last 90 days' } -Stamp "ADCP03$($Reason.Length)"
        $r = Invoke-CopilotParseFixture $lines
        $r.copilot.totalHolders | Should -Be 3
        $r.copilot.activeCount | Should -Be 1
        $r.copilot.watchlistCount | Should -Be 1
        $r.copilot.reclaimCount | Should -Be 1
        $labels = @($r.copilot.items | ForEach-Object { $_[0] })
        $labels.Count | Should -Be 11
        ($labels -join '|') | Should -BeExactly ((@($script:cpTreeLabels[0..5]) + @('Audit log', 'Holders, activity observed', 'Holders, usage unread') + @($script:cpTreeLabels[6..7])) -join '|')
        @($labels | Where-Object { $_ -match 'active day' }).Count | Should -Be 0 -Because 'no Measured bucket in the Observed state'
        $expected = [ordered]@{
            'Audit log'                  = "observed ($Reason)"
            'Holders, activity observed' = "2 $($script:dash) $Activity"
            'Holders, usage unread'      = "1 $($script:dash) $Unread"
        }
        foreach ($label in $expected.Keys) {
            $item = @($r.copilot.items | Where-Object { $_[0] -ceq $label })
            $item.Count | Should -Be 1 -Because "'$label' is one row of the Word table"
            $item[0][1] | Should -BeExactly $expected[$label]
        }
    }

    It 'the state line is read by its own branch BEFORE the numeric tree pattern: words after the colon stay whole, even when they hold a digit' {
        $block = @(
            'COPILOT RECLAIM PIPELINE:'
            '  Total Copilot license holders  : 3'
            '  +-- Audit log                   : 7 days read'
            '  +-- Holders, usage unread       : 1 <- an unread count'
        )
        $r = Invoke-CopilotParseFixture $block
        $state = @($r.copilot.items | Where-Object { $_[0] -ceq 'Audit log' })
        $state.Count | Should -Be 1
        $state[0][1] | Should -BeExactly '7 days read' -Because 'the numeric tree pattern would have read label "Audit log" and count 7, losing "days read"'
        @($r.copilot.items).Count | Should -Be 2
    }

    It 'the state branch accepts the box-drawing tree of an older run beside the ASCII tree' {
        $tee = [string][char]0x251C
        $bar = [string][char]0x2500
        $block = @('COPILOT RECLAIM PIPELINE:', "  $tee$bar Audit log : measured in the last 90 days")
        $r = Invoke-CopilotParseFixture $block
        @($r.copilot.items).Count | Should -Be 1
        $r.copilot.items[0][0] | Should -BeExactly 'Audit log'
        $r.copilot.items[0][1] | Should -BeExactly 'measured in the last 90 days'
    }

    It 'back-compat: an older run''s box-drawing block with the left arrow still parses -- 3 holders, 1 / 1 / 1, eight items, each once, the note in the value' {
        $tee = [string][char]0x251C
        $corner = [string][char]0x2514
        $bar = [string][char]0x2500
        $arrow = [string][char]0x2190
        $euro = [string][char]0x20AC
        $block = @(
            'COPILOT RECLAIM PIPELINE:'
            '  Total Copilot license holders  : 3'
            "  $tee$bar Properly licensed           : 3"
            "  $tee$bar KEEP (active usage)         : 1 $arrow Copilot activity detected across M365 apps"
            "  $tee$bar WATCHLIST (at risk)         : 1 $arrow zero Copilot activity but active in M365 workloads (enablement candidate)"
            "  $tee$bar RECLAIM (no readiness)      : 1 $arrow zero Copilot AND zero workload activity; candidate for reassignment"
            "  $tee$bar Prerequisite missing        : 0 $arrow Copilot assigned without qualifying base license"
            "  $corner$bar Copilot Studio              : 0 $arrow admin/developer tool, separate from productivity Copilot"
            "  Reclaim savings                : ${euro}312.00/yr  (immediate -- no usage, no readiness)"
            '  Watchlist (at risk)             : 1 users  (zero Copilot usage but active in M365 workloads -- enablement candidates)'
        )
        $r = Invoke-CopilotParseFixture $block
        $r.copilot.totalHolders | Should -Be 3
        $r.copilot.activeCount | Should -Be 1
        $r.copilot.watchlistCount | Should -Be 1
        $r.copilot.reclaimCount | Should -Be 1
        $labels = @($r.copilot.items | ForEach-Object { $_[0] })
        $labels.Count | Should -Be 8 -Because 'the tree line WATCHLIST (at risk) was read twice by the unanchored second pattern, which also kept its glyph prefix in the label'
        ($labels -join '|') | Should -BeExactly ($script:cpTreeLabels -join '|')
        $keep = @($r.copilot.items | Where-Object { $_[0] -ceq 'KEEP (active usage)' })
        $keep[0][1] | Should -BeExactly ("1 $($script:dash) Copilot activity detected across M365 apps")
    }

    It 'the second pattern''s value split accepts the ASCII arrow beside the left arrow: a note after either arrow is cut off the value' {
        $arrow = [string][char]0x2190
        $block = @(
            'COPILOT RECLAIM PIPELINE:'
            '  Reclaim savings                : 312.00/yr <- a note after the ASCII arrow'
            "  Watchlist (at risk)             : 2 users $arrow a note after the left arrow"
        )
        $r = Invoke-CopilotParseFixture $block
        $r.copilot.items.Count | Should -Be 2
        $r.copilot.items[0][1] | Should -BeExactly '312.00/yr'
        $r.copilot.items[1][1] | Should -BeExactly '2 users'
    }

    It 'the Word page shows the audit-log rows the parser now keeps: the parser result, as JSON, gives the Copilot pipeline table with the state and bucket rows (node)' -Skip:(-not $script:rmCanRender) {
        $lines = New-CopilotTxtLines -AuditArgs @{ CopilotAuditState = 'Measured'; CopilotAuditWindow = 'in the last 90 days' } -Stamp 'ADCP04'
        $r = Invoke-CopilotParseFixture $lines
        $root = (Resolve-Path "$PSScriptRoot\..").Path
        $dir = Join-Path ([System.IO.Path]::GetTempPath()) ("loa-adcp-$([guid]::NewGuid().ToString('N'))")
        New-Item -ItemType Directory -Path $dir | Out-Null
        try {
            $jsonPath = Join-Path $dir 'in.json'; $docxPath = Join-Path $dir 'out.docx'; $textPath = Join-Path $dir 'text.txt'
            [System.IO.File]::WriteAllText($jsonPath, ($r | ConvertTo-Json -Depth 10), (New-Object System.Text.UTF8Encoding $false))
            $raw = (& node (Join-Path $root 'report/generate-report.js') $jsonPath $docxPath 2>&1 | Out-String)
            $LASTEXITCODE | Should -Be 0 -Because "generate-report.js must accept the parser's JSON. Output:`n$raw"
            $probe = 'const { docxText } = require(process.argv[1]); require("fs").writeFileSync(process.argv[3], docxText(process.argv[2]), "utf8");'
            $null = & node -e $probe (Join-Path $root 'tests/js/helpers/docx.js') $docxPath $textPath 2>&1
            $text = [System.IO.File]::ReadAllText($textPath, [System.Text.Encoding]::UTF8)
        } finally { Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue }
        $text | Should -BeLike '*Copilot Adoption*'
        $text | Should -BeLike '*KEEP (active usage)*Copilot activity detected across M365 apps*' -Because 'the five pipeline lines the parser used to drop are in the table'
        $text | Should -BeLike '*Audit log measured in the last 90 days*'
        $text | Should -BeLike '*Holders, 1-2 active days*Copilot interactions dated on 1-2 days*'
    }
}

# ════════════════════════════════════════════════════════════════
# The .txt parser and the display rows of 2026-11-09: the residual line is additive but not a category item,
# the [view] lines after the subtotal are never items (plan docs/exec-display-rows-plan-2026-11-09.md, R4)
# ════════════════════════════════════════════════════════════════
Describe 'M365-AssessmentDoc.ps1 -- the .txt parser reads the residual line as an additive item and skips the detail views (2026-11-09; residual restored by the display rows PR 2)' {
    BeforeAll {
        function script:Invoke-DrTxtParse {
            param([string[]]$TxtLines)
            $startIdx = $script:docSrc.IndexOf('function Get-LineValue([string]$line) {')
            $endIdx   = $script:docSrc.IndexOf('Override financial data from HTML heatmap')
            if ($startIdx -lt 0 -or $endIdx -lt 0 -or $endIdx -le $startIdx) {
                throw 'Could not locate the .txt parse loop anchors in M365-AssessmentDoc.ps1 -- source shape changed, update this harness'
            }
            $blockText = $script:docSrc.Substring($startIdx, $endIdx - $startIdx)
            $lines = @($TxtLines)
            $CustomerName = 'Contoso'
            $sb = [scriptblock]::Create("Set-StrictMode -Version Latest`n" + $blockText + "`n`$result")
            & $sb
        }
        $euro = [string][char]0x20AC
        # A .txt in the shape SummaryEngine writes since 2026-11-09: a twin row in each section, a count-only review
        # line, the residual line before each subtotal, the detail views after the Tier 2 subtotal, the Other block.
        $script:drTxt = @(
            'M365 LICENSE ASSESSMENT SUMMARY'
            '2026-11-09'
            'Report Period: D90'
            'Tenant: contoso.com'
            '================================================================'
            'EXECUTIVE FINANCIAL SUMMARY'
            "  Total Annual M365 Spend      : ${euro}9.940,80"
            "  Estimated Optimization Potential   : ${euro}1.000,00  (10.1% of annual spend)"
            ''
            '  TIER 1 -- Quick Wins:'
            "    Disabled accounts (sign-in blocked) : ${euro}300,00  (1 accounts)"
            "    Shared mailbox (no license needed <50 GB) : ${euro}104,40  (1 accounts)"
            "    Savings from other findings on review-only accounts : ${euro}50,00  (1 accounts, an overlapping subset of the rows above)"
            '    ----------------------------------------'
            "    Tier 1 Subtotal             : ${euro}454,40/yr  (4.6%)"
            ''
            '  TIER 2 -- Right-Sizing Opportunities:'
            "    Disabled accounts (sign-in blocked) : ${euro}40,00  (1 accounts)"
            "    Admin review (admin on paid productivity SKU) : 1 accounts (review -- booked savings, if any, are on this tier's 'Savings from other findings' line)"
            "    Savings from other findings on review-only accounts : ${euro}25,00  (1 accounts, an overlapping subset of the rows above)"
            '    ----------------------------------------'
            "    Tier 2 Subtotal             : ${euro}65,00/yr  (0.7%)"
            '    Detail views -- overlap with totals; do not add:'
            "    [view] O365 E1 -> Biz Basic (same features, lower cost) : ${euro}12,00  (1 users)"
            "    [view] F-License blocked -> E1/Basic alternative : ${euro}0,00  (0 users)"
            "    Security Gap : ${euro}70,00  (1 accounts)"
            "    Other savings (Tier-3-primary users' secondary reclaim) : ${euro}70,00/yr  (0.7%) -- included in Estimated Optimization Potential"
            ''
            '================================================================'
            ''
            'COST ANALYSIS (EUR):'
            "  Total monthly spend         : ${euro}828,40"
            "  Total annual spend          : ${euro}9.940,80"
        )
    }

    It 'reads every category line of both sections as an item and the subtotals as before' {
        $r = Invoke-DrTxtParse $script:drTxt
        $euro = [string][char]0x20AC
        @($r.tier1.items).Count | Should -Be 3 -Because 'the two Tier 1 category lines and the Tier 1 residual line (display rows PR 2)'
        @($r.tier1.items.category) | Should -Contain 'Disabled accounts (sign-in blocked)'
        @($r.tier1.items.category) | Should -Contain 'Shared mailbox (no license needed <50 GB)'
        $r.tier1.subtotal | Should -Be "${euro}454,40/yr"
        @($r.tier2.items).Count | Should -Be 3 -Because 'the Tier 2 Disabled line, the count-only Admin review line (kept as a count since the display rows PR 2) and the Tier 2 residual line'
        $r.tier2.items[0].category | Should -Be 'Disabled accounts (sign-in blocked)'
        $r.tier2.items[0].amount | Should -Be "${euro}40,00"
        $r.tier2.items[0].count | Should -Be '1'
        $r.tier2.subtotal | Should -Be "${euro}65,00/yr"
        $r.otherSavings | Should -Be "${euro}70,00"
        $r.other.subtotal | Should -Be "${euro}70,00"
    }

    It 'the residual line is an additive item once per section, flagged residual (display rows PR 2), the [view] lines never become items, and the Other rows land in the Other table, not in Tier 2' {
        $euro = [string][char]0x20AC
        $r = Invoke-DrTxtParse $script:drTxt
        foreach ($sec in @($r.tier1, $r.tier2)) {
            $res = @(@($sec.items) | Where-Object { $_['residual'] })
            $res.Count | Should -Be 1
            $res[0].category | Should -Be 'Savings from other findings on review-only accounts'
        }
        (@(@($r.tier1.items) | Where-Object { $_['residual'] })[0]).amount | Should -Be "${euro}50,00"
        (@(@($r.tier2.items) | Where-Object { $_['residual'] })[0]).amount | Should -Be "${euro}25,00"
        foreach ($cat in @($r.tier1.items.category) + @($r.tier2.items.category) + @($r.other.items.category)) {
            $cat | Should -Not -Match '^\[view\]'
        }
        @($r.tier1.items.category) + @($r.tier2.items.category) | Should -Not -Contain 'Security Gap'
        @($r.other.items.category) | Should -Be @('Security Gap')
    }

    It 'the skip is the residual line''s own label, not every line with "savings" in it (a category line that mentions savings stays an item)' {
        $euro = [string][char]0x20AC
        $lines = @($script:drTxt)
        $i = [array]::IndexOf($lines, "    Disabled accounts (sign-in blocked) : ${euro}40,00  (1 accounts)")
        $i | Should -BeGreaterThan -1
        $lines[$i] = "    Savings review for Exchange Plan 2 : ${euro}40,00  (1 accounts)"
        $r = Invoke-DrTxtParse $lines
        $item = @(@($r.tier2.items) | Where-Object { $_.category -eq 'Savings review for Exchange Plan 2' })
        $item.Count | Should -Be 1 -Because 'a category line that mentions savings stays an ordinary item'
        $item[0]['residual'] | Should -BeNullOrEmpty -Because 'only the residual line''s own label marks the residual'
    }

    It 'the parser source reads the residual by its own label in each of the three section handlers (source pin, so a refactor cannot drop one)' {
        ([regex]::Matches($script:docSrc, [regex]::Escape("^Savings from other findings on review-only accounts\s*:\s*(\u20AC-?\d[\d.,''\u2019\u00A0\u202F]*)"))).Count | Should -Be 3
    }
}

# -- PR 2 of the display rows (owner decision 2026-11-09): reconciled Word inputs and the Other table --
# The Word report's three tier tables (Tier 1, Tier 2 and, new here, Other) are built either from the heatmap's tiles
# (each category tile's exact money plus one residual tile per tier) or, without a heatmap, from the .txt's rows (the
# residual line restored as an additive item, the Other rows after the Tier 2 subtotal with the detail views skipped).
# Either way each section's serialized item amounts must equal its subtotal to the cent before the report says so; a
# modern input that does not add up fails instead of falling back to the old caveat. Only an input identified as
# historical (a heatmap without tile kinds; a .txt without the detail-view heading PR #402 always prints) keeps it.
Describe 'M365-AssessmentDoc.ps1 -- reconciled Word inputs and the Other table (display rows PR 2)' {
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
        Import-Module "$PSScriptRoot\..\modules\SummaryEngine.psm1" -Force -DisableNameChecking
        $null = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue 6> $null
        $script:pr2Euro = [string][char]0x20AC

        # The shipped parse, heatmap read and reconciliation (from the "Parsing:" line up to the SKU-inventory
        # load), run under StrictMode exactly as the script runs it. Returns @{ Result; Error }.
        function script:Invoke-Pr2DocPayload {
            param([string]$Folder, [string]$Summary)
            $start = $script:docSrc.IndexOf('Write-Host "Parsing: $SummaryFile"')
            $end = $script:docSrc.IndexOf('Load SKU Inventory from CSV')
            if ($start -lt 0 -or $end -le $start) { throw 'Could not locate the Parsing / SKU-inventory anchors in M365-AssessmentDoc.ps1 -- source shape changed, update this harness' }
            $block = $script:docSrc.Substring($start, $end - $start)
            $stamp = [regex]::Match([System.IO.Path]::GetFileName($Summary), '_(\d{8}_\d{6})\.txt$').Groups[1].Value
            $sb = [scriptblock]::Create("param(`$OutputFolder, `$SummaryFile, `$runStamp, `$CustomerName)`nSet-StrictMode -Version Latest`n`$ErrorActionPreference = 'Stop'`n" + $block + "`n`$result")
            try { return @{ Result = (& $sb $Folder $Summary $stamp 'Contoso' 6>$null); Error = $null } }
            catch { return @{ Result = $null; Error = "$($_.Exception.Message)" } }
        }
        function script:New-Pr2Row {
            param([string]$Upn, [string]$Category, [string]$Tier, [decimal]$Savings, [string]$Tags)
            [PSCustomObject][ordered]@{
                'User Principal Name' = $Upn; 'Display Name' = $Upn; 'Department' = 'IT'; 'Assessment Category' = $Category
                'Assessment Confidence' = 'High'; 'Assessment' = 'Consider it.'; 'Assessment Tier' = $Tier; 'All Tags' = $Tags
                'Annual License Cost (EUR)' = '500.00'; 'Estimated Annual Savings (EUR)' = $Savings; 'Estimated Compliance Cost (EUR)' = '0.00'
                'License Friendly Names' = 'Microsoft 365 E3'; 'Assigned Licenses' = 'Microsoft 365 E3'; 'Admin Privilege Level' = ''; 'Copilot Active Apps' = ''
                'Has Exchange License' = 'True'; 'Exchange Intensity' = 'Low'; 'Has Teams License' = 'True'; 'Teams Intensity' = 'Low'
                'No Desktop Apps' = 'True'; 'Uses Desktop Apps' = 'False'; 'Has OneDrive License' = 'True'; 'OneDrive Intensity' = 'Low'
                'Has SharePoint License' = 'True'; 'SharePoint Intensity' = 'Low'; 'Security Coverage' = 'Basic'; 'Compliance Coverage' = 'Basic'
                'Mailbox Type' = 'UserMailbox'; 'User Type' = 'Member'; 'Admin Roles' = ''; 'Litigation Hold' = ''; 'Missing Data Sources' = ''
                'Mailbox Location' = 'Cloud'; 'Power BI Role' = 'Unmeasured'; 'Power BI Events' = ''; 'Power BI Last Activity' = ''
                'Power BI Clients' = ''; 'Power BI Entitlement' = 'Unknown'
            }
        }
        # One run folder built by the REAL producers: the per-user CSV, the executive summary and the .txt from
        # SummaryEngine (de-DE, as on the owner's machine), and the heatmap from M365-Heatmap.ps1. A copy of the .txt
        # alone sits in text-only/ for the text path.
        function script:New-Pr2Run {
            param([array]$Rows, [string]$Name, [string]$Culture = 'de-DE')
            $dir = Join-Path $TestDrive $Name
            $txtDir = Join-Path $dir 'text-only'
            New-Item -ItemType Directory -Path $txtDir -Force | Out-Null
            $ts = '20991231_235959'
            $Rows | ForEach-Object { $c = $_.PSObject.Copy(); $c.'Estimated Annual Savings (EUR)' = ([decimal]$_.'Estimated Annual Savings (EUR)').ToString('0.00', [System.Globalization.CultureInfo]::InvariantCulture); $c } |
                Export-Csv -Path (Join-Path $dir "M365_LicenseOptimization_$ts.csv") -NoTypeInformation -Encoding UTF8
            $orig = [System.Threading.Thread]::CurrentThread.CurrentCulture
            try {
                [System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::GetCultureInfo($Culture)
                $sum = Build-ExecutiveSummary -UserRows $Rows -SkuInventoryData @{} 6>$null
                $null = Export-ExecutiveSummaryCsv -SummaryRows $sum -OutputFolder $dir -Timestamp $ts 6>$null
                $txt = Export-OptimizationSummaryText -UserRows $Rows -SummaryRows $sum -OutputFolder $dir -Timestamp $ts 6>$null
            } finally { [System.Threading.Thread]::CurrentThread.CurrentCulture = $orig }
            Copy-Item -LiteralPath $txt -Destination $txtDir
            & "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1" -OutputFolder $dir *> $null
            return @{ Dir = $dir; Txt = $txt; TxtDir = $txtDir; TxtOnly = (Join-Path $txtDir (Split-Path $txt -Leaf)) }
        }
        function script:Get-Pr2Item {
            param($Items, [string]$Category)
            $hit = @(@($Items) | Where-Object { $_.category -eq $Category })
            if ($hit.Count -ne 1) { throw "expected one item '$Category', found $($hit.Count): $((@($Items) | ForEach-Object { $_.category }) -join ' | ')" }
            return $hit[0]
        }

        # The plan's cents fixture (savings route 0.37, compliance route 2.19, info route 1.43 at Tier 3; Copilot At Risk
        # with 0.23 at Tier 2) beside ordinary Tier 1 and Tier 2 money and a zero-money review.
        $script:pr2Rows = @(
            (New-Pr2Row 'w1@example.invalid' 'Windows License Waste' '3' 0.37 'WINDOWS_WASTE')
            (New-Pr2Row 'k1@example.invalid' 'Compliance Gap' '3' 2.19 'COMPLIANCE_GAP; INACTIVE_ADDON')
            (New-Pr2Row 'k2@example.invalid' 'Mailbox Storage Warning' '3' 1.43 'MAILBOX_STORAGE; DUPLICATE')
            (New-Pr2Row 'c1@example.invalid' 'Copilot At Risk' '2' 0.23 'COPILOT_WATCHLIST; DUPLICATE')
            (New-Pr2Row 'd1@example.invalid' 'Dormant' '1' 300.10 'DORMANT')
            (New-Pr2Row 'd2@example.invalid' 'Dormant' '2' 40.25 'DORMANT')
            (New-Pr2Row 's1@example.invalid' 'Shelfware' '2' 60.00 'INACTIVE_ADDON')
            (New-Pr2Row 'a1@example.invalid' 'Admin Review' '2' 0 'ADMIN_REVIEW')
        )
        $script:pr2Run = New-Pr2Run -Rows $script:pr2Rows -Name 'pr2-cents'
        $script:pr2Heat = Invoke-Pr2DocPayload -Folder $script:pr2Run.Dir -Summary $script:pr2Run.Txt
        $script:pr2Text = Invoke-Pr2DocPayload -Folder $script:pr2Run.TxtDir -Summary $script:pr2Run.TxtOnly

        # The exact .txt sequence after the Tier 2 subtotal, as SummaryEngine writes it since PR #402.
        $e = $script:pr2Euro
        $script:pr2SeqTxt = @(
            'M365 LICENSE ASSESSMENT SUMMARY'
            '2026-11-10'
            'Report Period: D90'
            'Tenant: contoso.com'
            '================================================================'
            'EXECUTIVE FINANCIAL SUMMARY'
            "  Total Annual M365 Spend      : ${e}9.940,80"
            "  Estimated Optimization Potential   : ${e}1.000,00  (10.1% of annual spend)"
            ''
            '  TIER 1 -- Quick Wins:'
            "    Disabled accounts (sign-in blocked) : ${e}300,00  (1 accounts)"
            "    Savings from other findings on review-only accounts : ${e}50,00  (1 accounts, an overlapping subset of the rows above)"
            '    ----------------------------------------'
            "    Tier 1 Subtotal             : ${e}350,00/yr  (3.5%)"
            ''
            '  TIER 2 -- Right-Sizing Opportunities:'
            "    Disabled accounts (sign-in blocked) : ${e}40,00  (1 accounts)"
            "    Admin review (admin on paid productivity SKU) : 1 accounts (review -- booked savings, if any, are on this tier's 'Savings from other findings' line)"
            "    Savings from other findings on review-only accounts : ${e}25,00  (1 accounts, an overlapping subset of the rows above)"
            '    ----------------------------------------'
            "    Tier 2 Subtotal             : ${e}65,00/yr  (0.7%)"
            '    Detail views -- overlap with totals; do not add:'
            "    [view] O365 E1 -> Biz Basic (same features, lower cost) : ${e}12,00  (1 users)"
            "    [view] F-License blocked -> E1/Basic alternative : ${e}0,00  (0 users)"
            "    Security Gap : ${e}70,00  (1 accounts)"
            "    Data Gap : 2 accounts (review -- booked savings, if any, are on this tier's 'Savings from other findings' line)"
            "    Savings from other findings on review-only accounts : ${e}1,43  (1 accounts, an overlapping subset of the rows above)"
            "    Other savings (Tier-3-primary users' secondary reclaim) : ${e}71,43/yr  (0.7%) -- included in Estimated Optimization Potential"
            ''
            '================================================================'
            ''
            'COST ANALYSIS (EUR):'
            "  Total monthly spend         : ${e}828,40"
        )
        function script:Invoke-Pr2TxtOnly {
            param([string[]]$Lines, [string]$Name)
            $dir = Join-Path $TestDrive $Name
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            $path = Join-Path $dir 'M365_OptimizationSummary_20991231_235959.txt'
            [System.IO.File]::WriteAllLines($path, $Lines, [System.Text.UTF8Encoding]::new($false))
            return Invoke-Pr2DocPayload -Folder $dir -Summary $path
        }

        # A genuinely historical run: the .txt and the heatmap tiles below were emitted by revision b45544e (PR #401,
        # before the display rows), for six accounts; the tiles are trimmed to the pool tile and the non-empty tiles.
        # Its Tier 1 rows add up to EUR 405 against a EUR 300 subtotal (the category convention) and its Copilot line is
        # advisory -- exactly what the old caveat describes.
        $euro = $script:pr2Euro
        $script:pr2HistTxt = @(
                'M365 LICENSE ASSESSMENT SUMMARY'
                '2026-11-10'
                'Report Period: D90'
                '================================================================'
                'NOTE: All cost figures are INDICATIVE estimates based on public Microsoft'
                'list prices (EUR). Actual costs may differ due to EA/CSP/volume pricing.'
                '================================================================'
                ''
                'EXECUTIVE FINANCIAL SUMMARY'
                "  Total Annual M365 Spend      : ${euro}3.000,00"
                "  Estimated Optimization Potential   : ${euro}500,00  (16.7% of annual spend)"
                ''
                '  NOTE: Users may appear in multiple categories below (e.g. a dormant account'
                '  can also have a compliance gap). The "Assessment Distribution" section'
                '  shows the single primary category assigned to each user.'
                ''
                '  TIER 1 -- Quick Wins:'
                "    Dormant accounts (no sign-in >30d)     : ${euro}300,00  (1 flagged, 1 primary)"
                "    Dormant admin accounts (no interactive sign-in >30d) : ${euro}0,00  (0 flagged)"
                "    Disabled accounts (sign-in blocked)    : ${euro}40,00  (1 paid, 0 free-SKU-only)"
                "    Zero M365 usage (no app activity)      : ${euro}0,00  (0 flagged)"
                "    Unused premium add-ons                 : ${euro}60,00  (3 flagged)"
                "    Copilot reclaim (zero usage/readiness) : ${euro}0,00  (0 users)"
                "    Copilot at risk (Copilot adoption to review) : ${euro}5,00  (1 users)  [advisory -- not in subtotal]"
                "    Shared mailbox (no license needed <50 GB) : ${euro}0,00  (0 flagged)"
                "    Never signed in (no Entra sign-in record) : ${euro}0,00  (0 flagged)"
                "    Shared mailbox candidate (UserMbx as group endpoint) : ${euro}0,00  (0 flagged)"
                "    Automation account (service-account pattern) : ${euro}0,00  (0 flagged)"
                "    Guest with paid license            : ${euro}0,00  (0 flagged)"
                "    Non-human premium (shared/room on premium) : ${euro}0,00  (0 flagged)"
                "    Exchange shelfware (zero email)    : ${euro}0,00  (0 flagged)"
                "    Duplicate licenses (standalone in suite)  : ${euro}5,00  (1 flagged)"
                "    Teams standalone shelfware (no measured Teams usage) : ${euro}0,00  (0 flagged)"
                '    ----------------------------------------'
                "    Tier 1 Subtotal             : ${euro}300,00/yr  (10.0%)"
                ''
                '  TIER 2 -- Right-Sizing Opportunities:'
                "    E3/E5 -> Frontline F1/F3 (web/mobile only)       : ${euro}0,00  (0 users)"
                "    Biz Standard -> Basic (no desktop apps used)      : ${euro}0,00  (0 users)"
                "    Exchange Plan 2 -> Plan 1 (mailbox <50 GB)        : ${euro}0,00  (0 users)"
                "    Shared mailbox -> Defender for Office 365 P1 add-on (<50 GB) : ${euro}0,00  (0 users)"
                "    E3 + Add-Ons -> E5 Upgrade (cheaper as E5)        : ${euro}0,00  (0 users: 0 inversion + 0 consolidation)"
                "    O365+EMS+Windows -> M365 Bundle (cheaper combined): ${euro}0,00  (0 users)"
                "    O365 E1 -> Biz Basic (same features, lower cost)  : ${euro}0,00  (0 users)"
                "    O365 E3 -> E1 (web/mobile only, mailbox <50 GB)   : ${euro}0,00  (0 users)"
                "    M365 E3 -> Biz Premium (<300 seats, cheaper)      : ${euro}0,00  (0 users)"
                "    Inactive Audio Conferencing (E5-bundled)           : ${euro}0,00  (0 flagged; standalone add-ons under Unused Premium Add-Ons)"
                "    Apps Enterprise -> Apps Business (<300 seats)      : ${euro}0,00  (0 users)"
                "    PBI PPU Standalone -> Add-On (Pro from suite)     : ${euro}0,00  (0 users)"
                "    Web-Only Mailbox (EXO Plan 1, <2 GB)              : ${euro}0,00  (0 users)"
                "    Biz Std + Add-Ons -> Premium (cheaper)            : ${euro}0,00  (0 users)"
                "    F-License blocked -> E1/Basic alternative         : ${euro}0,00  (0 users)"
                "    Teams Unbundling (zero Teams on bundled suite)    : ${euro}0,00  (0 users)"
                "    Device account / Stale Intune device reclaim     : ${euro}0,00  (0 users)"
                "    Cloud PC reclaim / downsize (dormant/low usage)  : ${euro}0,00  (0 users)"
                "    Power BI Pro unused / viewer on capacity         : ${euro}0,00  (0 users)"
                "    Power BI PPU right-sizing (unused / no PPU work) : ${euro}0,00  (0 users)"
                '    Admin review (admin on paid productivity SKU)     : 1 users (hygiene review -- no savings booked under this finding)'
                "    Forwarding mailbox                                : ${euro}0,00  (0 users)"
                "    Non-human add-on (Copilot/Visio/PBI/Project)      : ${euro}0,00  (0 users)"
                '    Stale Sign-In (workload activity, no recent SI)   : 0 users (hygiene review -- no savings booked under this finding)'
                '    ----------------------------------------'
                "    Tier 2 Subtotal             : ${euro}130,00/yr  (4.3%)"
                "    Other savings (Tier-3-primary users' secondary reclaim) : ${euro}70,00/yr  (2.3%) -- included in Estimated Optimization Potential"
                ''
                '================================================================'
                ''
                'COST ANALYSIS (EUR):'
        )
        $script:pr2HistTiles = '[{"label":"Unassigned Licenses","desc":"Licenses not assigned to any user","color":"#3ddad7","key":"","tags":[],"users":0,"savings":0.0,"advisory":false,"countOnly":false,"tier":1},{"label":"Dormant Accounts","desc":"No sign-in >30 days","color":"#3ddad7","key":"^dormant$","tags":["DORMANT"],"licFilter":"","licFilterTags":[],"users":1,"savings":300.0,"advisory":false,"countOnly":false,"tier":1},{"label":"Unused Add-Ons","desc":"No activation detected","color":"#3ddad7","key":"^shelfware$","tags":["INACTIVE_ADDON"],"licFilter":"","licFilterTags":[],"users":3,"savings":60.0,"advisory":false,"countOnly":false,"tier":1},{"label":"Disabled Accounts","desc":"Sign-in blocked","color":"#3ddad7","key":"^disabled","tags":["DISABLED_ACCOUNT","DISABLED_ACCOUNT_REVIEW","DISABLED_SHARED_MAILBOX"],"licFilter":"","licFilterTags":[],"users":1,"savings":40.0,"advisory":false,"countOnly":false,"tier":1},{"label":"Copilot At Risk","desc":"Copilot adoption to review, active in M365","color":"#ffd166","key":"^copilot.at.risk$","tags":["COPILOT_WATCHLIST"],"licFilter":"","licFilterTags":[],"users":1,"savings":5.0,"advisory":true,"countOnly":false,"tier":2},{"label":"Duplicate Coverage","desc":"Standalone covered by suite","color":"#ffd166","key":"^duplicate.coverage$","tags":["DUPLICATE"],"licFilter":"","licFilterTags":[],"users":1,"savings":0.0,"advisory":false,"countOnly":false,"tier":2},{"label":"Security Gap","desc":"Missing security coverage detected","color":"#ff9f80","key":"^Security\\ Gap$","tags":["SECURITY_GAP"],"licFilter":"","licFilterTags":[],"users":1,"savings":0.0,"advisory":false,"countOnly":true,"tier":3},{"label":"Admin Review","desc":"Admin with productivity license","color":"#3ddad7","key":"^admin review$","tags":["ADMIN_REVIEW"],"licFilter":"","licFilterTags":[],"users":1,"savings":0.0,"advisory":false,"countOnly":true,"tier":1}]'
    }

    It 'heatmap path, Other: the Tier 3 category items and the Tier 3 residual add up to EUR 3,99, the residual once, OTHER SAVINGS as the subtotal only' {
        $script:pr2Heat.Error | Should -BeNullOrEmpty
        $r = $script:pr2Heat.Result
        $r.reconciled | Should -BeTrue
        (Get-Pr2Item $r.other.items 'Windows License Review').amount | Should -Be "$($script:pr2Euro)0,37" -Because 'a sub-euro amount survives even though the tile displays 0'
        $lc = Get-Pr2Item $r.other.items 'Licensing Compliance'
        $lc.amount | Should -Be "$($script:pr2Euro)2,19"
        $lc.coFired | Should -BeTrue -Because 'compliance-route money is other findings'' money on these accounts'
        $res = @(@($r.other.items) | Where-Object { $_.residual })
        $res.Count | Should -Be 1
        $res[0].category | Should -Be 'Savings from other findings on review-only accounts'
        $res[0].amount | Should -Be "$($script:pr2Euro)1,43"
        @($r.other.items | Where-Object { $_.category -like 'Other savings*' -or $_.category -like 'OTHER SAVINGS*' }).Count | Should -Be 0
        $r.other.subtotal | Should -Be "$($script:pr2Euro)3,99"
        $r.otherSavings | Should -Be "$($script:pr2Euro)3,99" -Because 'the compatibility field keeps its meaning'
    }

    It 'heatmap path, Tier 2: Copilot At Risk is a count-only row and its EUR 0,23 is the Tier 2 residual item; the split Dormant row carries its Tier 2 money under the base label' {
        $r = $script:pr2Heat.Result
        $cp = Get-Pr2Item $r.tier2.items 'Copilot At Risk'
        $cp.countOnly | Should -BeTrue
        $cp.amount | Should -Be '--'
        $res = @(@($r.tier2.items) | Where-Object { $_.residual })
        $res.Count | Should -Be 1
        $res[0].amount | Should -Be "$($script:pr2Euro)0,23"
        (Get-Pr2Item $r.tier2.items 'Dormant Accounts').amount | Should -Be "$($script:pr2Euro)40,25"
        (Get-Pr2Item $r.tier1.items 'Dormant Accounts').amount | Should -Be "$($script:pr2Euro)300,10"
        (Get-Pr2Item $r.tier2.items 'Admin Review').countOnly | Should -BeTrue -Because 'a zero-money review stays in the table'
    }

    It 'text path: the same three sections reconcile from the .txt alone -- EUR 3,99 in Other (0,37 + 2,19 + residual 1,43) and the EUR 0,23 residual in Tier 2, each once' {
        $script:pr2Text.Error | Should -BeNullOrEmpty
        $r = $script:pr2Text.Result
        $r.reconciled | Should -BeTrue
        (Get-Pr2Item $r.other.items 'Windows License Waste').amount | Should -Be "$($script:pr2Euro)0,37"
        (Get-Pr2Item $r.other.items 'Compliance Gap').amount | Should -Be "$($script:pr2Euro)2,19"
        @(@($r.other.items) | Where-Object { $_.residual }).Count | Should -Be 1
        (@(@($r.other.items) | Where-Object { $_.residual })[0]).amount | Should -Be "$($script:pr2Euro)1,43"
        $r.other.subtotal | Should -Be "$($script:pr2Euro)3,99"
        $t2res = @(@($r.tier2.items) | Where-Object { $_.residual })
        $t2res.Count | Should -Be 1
        $t2res[0].amount | Should -Be "$($script:pr2Euro)0,23"
    }

    It 'the exact .txt sequence: Tier 2 Subtotal, the view heading and [view] lines, the Other rows, the Tier 3 residual, Other savings -- the views enter neither table and the tail leaves Tier 2 alone' {
        $p = Invoke-Pr2TxtOnly -Lines $script:pr2SeqTxt -Name 'pr2-seq'
        $p.Error | Should -BeNullOrEmpty
        $r = $p.Result
        $r.reconciled | Should -BeTrue
        @($r.tier2.items.category) | Should -Be @('Disabled accounts (sign-in blocked)', 'Admin review (admin on paid productivity SKU)', 'Savings from other findings on review-only accounts')
        @($r.other.items.category) | Should -Be @('Security Gap', 'Data Gap', 'Savings from other findings on review-only accounts')
        (@($r.tier2.items) | Where-Object { $_.category -like 'Admin review*' }).countOnly | Should -BeTrue -Because 'a review row stays in the table as a count'
        (@($r.other.items) | Where-Object { $_.category -eq 'Data Gap' }).count | Should -Be '2'
        foreach ($it in @($r.tier1.items) + @($r.tier2.items) + @($r.other.items)) { $it.category | Should -Not -Match '^\[view\]|Detail views|Other savings' }
        $r.other.subtotal | Should -Be "$($script:pr2Euro)71,43"
        $r.tier2.subtotal | Should -Be "$($script:pr2Euro)65,00/yr"
    }

    It 'a modern .txt with no residual line (zero residual) is still validated, not taken for legacy: it reconciles, and the same file with a row removed fails' {
        $lines = @($script:pr2SeqTxt | Where-Object { $_ -notmatch '^\s*Savings from other findings' })
        $lines = @($lines | ForEach-Object { $_ -replace '350,00/yr', '300,00/yr' -replace '65,00/yr', '40,00/yr' -replace '71,43/yr', '70,00/yr' })
        $ok = Invoke-Pr2TxtOnly -Lines $lines -Name 'pr2-zero-res'
        $ok.Error | Should -BeNullOrEmpty
        $ok.Result.reconciled | Should -BeTrue
        $bad = Invoke-Pr2TxtOnly -Lines @($lines | Where-Object { $_ -notmatch '^\s*Security Gap :' }) -Name 'pr2-zero-res-bad'
        $bad.Error | Should -Match 'do not add up'
        $bad.Error | Should -Match 'Other'
    }

    It 'a modern .txt whose rows do not add up fails (a duplicated row, a missing residual): never the old caveat' {
        $dup = @($script:pr2SeqTxt); $i = [array]::IndexOf($dup, "    Security Gap : $($script:pr2Euro)70,00  (1 accounts)")
        $dup = @($dup[0..$i]) + @($dup[$i]) + @($dup[($i + 1)..($dup.Count - 1)])
        (Invoke-Pr2TxtOnly -Lines $dup -Name 'pr2-dup').Error | Should -Match 'do not add up'
        $miss = @($script:pr2SeqTxt | Where-Object { $_ -ne "    Savings from other findings on review-only accounts : $($script:pr2Euro)25,00  (1 accounts, an overlapping subset of the rows above)" })
        (Invoke-Pr2TxtOnly -Lines $miss -Name 'pr2-miss').Error | Should -Match 'Tier 2'
    }

    It 'a modern heatmap with a field missing from a tile is malformed, not legacy: the report is refused' {
        $dir = Join-Path $TestDrive 'pr2-malformed'
        Copy-Item -LiteralPath $script:pr2Run.Dir -Destination $dir -Recurse
        $html = Get-ChildItem $dir -Filter 'M365_OptimizationHeatmap_*.html' | Select-Object -First 1
        $src = Get-Content $html.FullName -Raw
        $src = $src -replace '"savingsExact":0\.37,', ''
        Set-Content -LiteralPath $html.FullName -Value $src -Encoding UTF8 -NoNewline
        $p = Invoke-Pr2DocPayload -Folder $dir -Summary (Join-Path $dir (Split-Path $script:pr2Run.Txt -Leaf))
        $p.Error | Should -Match 'malformed'
    }

    It 'a modern heatmap whose tiles do not add up to the .txt subtotals fails (a duplicated residual tile)' {
        $dir = Join-Path $TestDrive 'pr2-dup-tile'
        Copy-Item -LiteralPath $script:pr2Run.Dir -Destination $dir -Recurse
        $html = Get-ChildItem $dir -Filter 'M365_OptimizationHeatmap_*.html' | Select-Object -First 1
        $src = Get-Content $html.FullName -Raw
        $m = [regex]::Match($src, '(?m)^(const TILES\s*=\s*)(.*)(;\s*)$')
        $tiles = @($m.Groups[2].Value | ConvertFrom-Json)
        $tiles += @($tiles | Where-Object { $_.kind -eq 'residual' -and $_.tier -eq 3 })[0]
        $src = $src.Substring(0, $m.Groups[2].Index) + (ConvertTo-Json -InputObject $tiles -Depth 5 -Compress) + $src.Substring($m.Groups[2].Index + $m.Groups[2].Length)
        Set-Content -LiteralPath $html.FullName -Value $src -Encoding UTF8 -NoNewline
        $p = Invoke-Pr2DocPayload -Folder $dir -Summary (Join-Path $dir (Split-Path $script:pr2Run.Txt -Leaf))
        $p.Error | Should -Match 'do not add up'
    }

    It 'a genuinely historical run (b45544e) keeps the old convention and the old caveat: no reconciliation is claimed and nothing is refused' {
        $dir = Join-Path $TestDrive 'pr2-hist'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $txtPath = Join-Path $dir 'M365_OptimizationSummary_20261108_120000.txt'
        [System.IO.File]::WriteAllLines($txtPath, $script:pr2HistTxt, [System.Text.UTF8Encoding]::new($false))
        $t = Invoke-Pr2DocPayload -Folder $dir -Summary $txtPath
        $t.Error | Should -BeNullOrEmpty
        $t.Result.reconciled | Should -BeFalse
        @($t.Result.tier1.items).Count | Should -BeGreaterThan 0
        $t.Result.otherSavings | Should -Be "$($script:pr2Euro)70,00"
        "<html><script>`nconst TILES     = $($script:pr2HistTiles);`nconst POOL_SKUS = [];`n</script></html>" | Set-Content -LiteralPath (Join-Path $dir 'M365_OptimizationHeatmap_20261108_120000.html') -Encoding UTF8
        $h = Invoke-Pr2DocPayload -Folder $dir -Summary $txtPath
        $h.Error | Should -BeNullOrEmpty
        $h.Result.reconciled | Should -BeFalse
        (@($h.Result.tier2.items) | Where-Object { $_.category -eq 'Copilot At Risk' }).advisory | Should -BeTrue -Because 'the historical tiles keep their own advisory row'
    }

    It 'the modern .txt marker agrees with the real emitter: SummaryEngine always writes the detail-view heading, even with no view money' {
        $rows = @((New-Pr2Row 'only@example.invalid' 'Dormant' '1' 10.00 'DORMANT'))
        $run = New-Pr2Run -Rows $rows -Name 'pr2-marker'
        (Get-Content -LiteralPath $run.TxtOnly -Encoding UTF8) -contains '    Detail views -- overlap with totals; do not add:' | Should -BeTrue
        $p = Invoke-Pr2DocPayload -Folder $run.TxtDir -Summary $run.TxtOnly
        $p.Result.reconciled | Should -BeTrue
    }

    It 'a modern .txt beside a historical heatmap must add up or fail; tiles that carry the new fields without a kind are malformed (Fable review)' {
        $strip = {
            param([string]$Name, [string[]]$Fields)
            $dir = Join-Path $TestDrive $Name
            Copy-Item -LiteralPath $script:pr2Run.Dir -Destination $dir -Recurse
            $html = Get-ChildItem $dir -Filter 'M365_OptimizationHeatmap_*.html' | Select-Object -First 1
            $src = Get-Content $html.FullName -Raw
            $m = [regex]::Match($src, '(?m)^(const TILES\s*=\s*)(.*)(;\s*)$')
            $tiles = @($m.Groups[2].Value | ConvertFrom-Json)
            foreach ($t in $tiles) { foreach ($f in $Fields) { $t.PSObject.Properties.Remove($f) } }
            $src = $src.Substring(0, $m.Groups[2].Index) + (ConvertTo-Json -InputObject $tiles -Depth 5 -Compress) + $src.Substring($m.Groups[2].Index + $m.Groups[2].Length)
            Set-Content -LiteralPath $html.FullName -Value $src -Encoding UTF8 -NoNewline
            Invoke-Pr2DocPayload -Folder $dir -Summary (Join-Path $dir (Split-Path $script:pr2Run.Txt -Leaf))
        }
        (& $strip 'pr2-nokind' @('kind')).Error | Should -Match 'malformed' -Because 'the tiles still carry savingsExact, base, residual and home'
        $legacy = & $strip 'pr2-legacytiles' @('kind', 'base', 'savingsExact', 'complianceSavings', 'residual', 'home')
        $legacy.Error | Should -Match 'do not add up' -Because 'the .txt is modern, so its tables must reconcile; the historical tiles follow the old convention and do not'
    }

    It 'a modern tile without a label is malformed and refuses the report, never a warning (Fable review)' {
        $dir = Join-Path $TestDrive 'pr2-nolabel'
        Copy-Item -LiteralPath $script:pr2Run.Dir -Destination $dir -Recurse
        $html = Get-ChildItem $dir -Filter 'M365_OptimizationHeatmap_*.html' | Select-Object -First 1
        $src = Get-Content $html.FullName -Raw
        $m = [regex]::Match($src, '(?m)^(const TILES\s*=\s*)(.*)(;\s*)$')
        $tiles = @($m.Groups[2].Value | ConvertFrom-Json)
        (@($tiles | Where-Object { $_.kind -eq 'category' })[0]).PSObject.Properties.Remove('label')
        $src = $src.Substring(0, $m.Groups[2].Index) + (ConvertTo-Json -InputObject $tiles -Depth 5 -Compress) + $src.Substring($m.Groups[2].Index + $m.Groups[2].Length)
        Set-Content -LiteralPath $html.FullName -Value $src -Encoding UTF8 -NoNewline
        $p = Invoke-Pr2DocPayload -Folder $dir -Summary (Join-Path $dir (Split-Path $script:pr2Run.Txt -Leaf))
        $p.Error | Should -Match 'malformed'
    }

    It 'the summary written under <Culture> (its own thousands separator) reconciles on both paths (Fable review: fr-BE groups with a narrow no-break space, de-CH with an apostrophe)' -ForEach @(
        @{ Culture = 'fr-BE' }, @{ Culture = 'de-CH' }, @{ Culture = 'en-US' }, @{ Culture = 'nl-BE' }
    ) {
        $rows = @(
            (New-Pr2Row 'big1@example.invalid' 'Dormant' '1' 1300.10 'DORMANT')
            (New-Pr2Row 'big2@example.invalid' 'Shelfware' '2' 12345.67 'INACTIVE_ADDON')
            (New-Pr2Row 'big3@example.invalid' 'Admin Review' '2' 1001.01 'ADMIN_REVIEW; INACTIVE_ADDON')
            (New-Pr2Row 'big4@example.invalid' 'Compliance Gap' '3' 2002.02 'COMPLIANCE_GAP; INACTIVE_ADDON')
        )
        $run = New-Pr2Run -Rows $rows -Name "pr2-culture-$Culture" -Culture $Culture
        $t = Invoke-Pr2DocPayload -Folder $run.TxtDir -Summary $run.TxtOnly
        $t.Error | Should -BeNullOrEmpty
        $t.Result.reconciled | Should -BeTrue
        $h = Invoke-Pr2DocPayload -Folder $run.Dir -Summary $run.Txt
        $h.Error | Should -BeNullOrEmpty
        $h.Result.reconciled | Should -BeTrue
    }

    It 'text path: a zero-money review row stays in its table as a count, as on the heatmap path; a carriers-only row does not (display rows PR 2)' {
        $r = $script:pr2Text.Result
        $ar = @(@($r.tier2.items) | Where-Object { $_.category -like 'Admin review*' })
        $ar.Count | Should -Be 1
        $ar[0].countOnly | Should -BeTrue
        $ar[0].amount | Should -Be '--'
        @(@($r.tier2.items) | Where-Object { $_.category -like 'Copilot at risk*' -and $_.countOnly }).Count | Should -Be 1
        $carriers = @($script:pr2SeqTxt) + @("    Guest with paid license : 3 accounts (counted here; their savings are booked on the row of each account's main finding, or on the 'Savings from other findings' line of that account's own tier when that finding is a review)")
        $p = Invoke-Pr2TxtOnly -Lines $carriers -Name 'pr2-carriers-line'
        @($p.Result.other.items.category) | Should -Not -Contain 'Guest with paid license'
    }

    It 'source: the throw on a mismatch sits outside the heatmap try/catch, so it can never be downgraded to a warning' {
        $tryIdx = $script:docSrc.IndexOf('Could not extract data from HTML heatmap')
        $gateIdx = $script:docSrc.IndexOf('Test-LoaWordReconciliation -Result $result')
        $tryIdx | Should -BeGreaterThan 0
        $gateIdx | Should -BeGreaterThan $tryIdx
    }
}

Describe 'generate-report.js -- the Other table and the reconciliation copy (display rows PR 2)' {
    It 'source: the replacement sentence is gated on d.reconciled, the old caveat kept for the historical input' {
        $script:jsSrc | Should -Match ([regex]::Escape("Category savings and savings from other findings on review-only accounts add up to each section\'s subtotal."))
        $script:jsSrc | Should -Match 'd\.reconciled\s*\?'
        $script:jsSrc | Should -Match ([regex]::Escape("rows marked \'" + [char]0x2014 + "\' or \'(advisory)\' are excluded and displayed rows need not sum to the subtotal"))
        $script:jsSrc | Should -Not -Match 'Detail views overlap with these amounts' -Because 'the report presents no detail views, so the second sentence has no place'
    }
    It 'source: the Other table renders other.items, with OTHER SAVINGS as its subtotal line, and the residual count is labelled an overlapping subset' {
        $script:jsSrc | Should -Match 'd\.other \? asArray\(d\.other\.items\)'
        $script:jsSrc | Should -Match 'overlapping subset'
        $script:jsSrc | Should -Match 'Savings from other findings on these accounts'
    }
    It 'renders: a reconciled payload gives the Other table, the residual rows and the replacement sentence; a historical one keeps the caveat (node)' -Skip:(-not $script:rmCanRender) {
        $e = [string][char]0x20AC
        $base = @{ customerName = 'Contoso'; reportDate = '2026-11-10'; totalAnnualSpend = "${e}10.000,00"; optimizationPotential = "${e}500,00"; optimizationPotentialExact = "${e}500,00"; optimizationPct = '5%'
            tier1 = @{ items = @(@{ category = 'Dormant Accounts'; amount = "${e}300,10"; count = '1' }); subtotal = "${e}300,10/yr" }
            tier2 = @{ items = @(@{ category = 'Copilot At Risk'; amount = '--'; count = '1'; countOnly = $true }, @{ category = 'Savings from other findings on review-only accounts'; amount = "${e}0,23"; count = '1'; residual = $true }); subtotal = "${e}0,23/yr" }
            other = @{ items = @(@{ category = 'Licensing Compliance'; amount = "${e}2,19"; count = '1'; coFired = $true }, @{ category = 'Windows License Review'; amount = "${e}0,37"; count = '1' }, @{ category = 'Savings from other findings on review-only accounts'; amount = "${e}1,43"; count = '1'; residual = $true }); subtotal = "${e}3,99" }
            otherSavings = "${e}3,99"; reconciled = $true; poolWaste = @{ items = @(); total = '' } }
        $render = {
            param($payload, $name)
            $root = (Resolve-Path "$PSScriptRoot\..").Path
            $dir = Join-Path ([System.IO.Path]::GetTempPath()) ("loa-adpr2-$name-$([guid]::NewGuid().ToString('N'))")
            New-Item -ItemType Directory -Path $dir | Out-Null
            try {
                $jsonPath = Join-Path $dir 'in.json'; $docxPath = Join-Path $dir 'out.docx'; $textPath = Join-Path $dir 'text.txt'
                [System.IO.File]::WriteAllText($jsonPath, ($payload | ConvertTo-Json -Depth 10), (New-Object System.Text.UTF8Encoding $false))
                $raw = (& node (Join-Path $root 'report/generate-report.js') $jsonPath $docxPath 2>&1 | Out-String)
                if ($LASTEXITCODE -ne 0) { throw "generate-report.js failed: $raw" }
                # The text comes back through a UTF-8 FILE, never a pipe (the euro sign does not survive the console code page).
                $probe = 'const { docxText } = require(process.argv[1]); require("fs").writeFileSync(process.argv[3], docxText(process.argv[2]), "utf8");'
                $null = & node -e $probe (Join-Path $root 'tests/js/helpers/docx.js') $docxPath $textPath 2>&1
                return [System.IO.File]::ReadAllText($textPath, [System.Text.Encoding]::UTF8)
            } finally { Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue }
        }
        $text = & $render $base 'pr2-reconciled'
        $text | Should -Match 'Other \u2014 Compliance and Review Findings'
        $text | Should -Match 'Category savings and savings from other findings on review-only accounts add up to each section'
        $text | Should -Not -Match 'need not sum to the subtotal'
        $text | Should -Match '1 \(overlapping subset\)'
        $text.IndexOf('Other Subtotal') | Should -BeGreaterThan $text.IndexOf('Windows License Review') -Because 'OTHER SAVINGS is the table''s subtotal line, after its rows, never one of them'
        $text | Should -Match 'Savings from other findings on these accounts'
        $text | Should -Match ([regex]::Escape("${e}0,37"))
        $hist = $base.Clone(); $hist.reconciled = $false; $hist.Remove('other')
        $htext = & $render $hist 'pr2-hist'
        $htext | Should -Match 'need not sum to the subtotal'
        $htext | Should -Not -Match 'add up to each section'
    }
}

Describe 'M365-AssessmentDoc.ps1 -- a failed node run throws, and a failed npm install already stops the script (the orchestrator logs a script that throws nothing as generated)' {
    # The orchestrator calls this script inside try/catch and logs 'Assessment document generated successfully' when nothing is thrown.
    # A node run that failed used to print one red line and fall off the end, so the caller read it as a success; M365-RemediationDoc.ps1
    # already throws, and now so does this script. The npm install failure was not changed: its Write-Error already terminates, because
    # the script sets $ErrorActionPreference = 'Stop'; the npm It below pins that the script still stops there and never reaches node.
    # The install itself moved into Install-LoaDocxPackage (modules/DocxFinalize.psm1), which writes no error: the script writes it from its
    # own scope, where that preference applies, so the It below runs the real helper through the real script.
    BeforeAll {
        # The shipped script is driven end to end, node call included, from a FIXTURE REPOSITORY: a byte copy of the script sits in
        # <fixture>\postprocess, so its $repoRoot is the fixture and node, npm, the generator path and the node_modules probe never reach the
        # real repository or its shared node_modules. node is an in-session function stub that records its arguments and sets $LASTEXITCODE
        # the way a native command does. DocxFinalize is a fixture module: a stub Complete-LoaWordDocument, so Word is never started, beside the
        # REAL Install-LoaDocxPackage and its pin, cut out of the shipped module by AST so the install runs exactly as shipped, and an `npm`
        # function of its own, which is what the helper's `& npm` resolves to (a function in a test's scope is invisible to a module function);
        # it records each call as one JSON line in <fixture>\npm-calls.jsonl. The summary is the smallest one the parser takes (a
        # historical input: no heatmap, nothing to reconcile). Helpers, which the script reads the run's companions through, is loaded
        # here from the repository: the script then loads none, so no second module named Helpers appears in the session.
        Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
        $script:docFinalizePath = "$PSScriptRoot\..\modules\DocxFinalize.psm1"

        function script:New-DocxFinalizeFixtureText {
            param([Parameter(Mandatory)][string]$Root)
            $errors = $null
            $moduleAst = [System.Management.Automation.Language.Parser]::ParseFile($script:docFinalizePath, [ref]$null, [ref]$errors)
            if (@($errors).Count -gt 0) { throw "modules\DocxFinalize.psm1 does not parse: $(@($errors)[0].Message)" }
            $helper = @($moduleAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Install-LoaDocxPackage' }, $true))
            $pin = @($moduleAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$script:LoaDocxPin' }, $true))
            if ($helper.Count -ne 1 -or $pin.Count -ne 1) { throw "expected one Install-LoaDocxPackage and one `$script:LoaDocxPin in the shipped module, found $($helper.Count) and $($pin.Count)" }
            $npmStub = @(
                'function npm {'
                '    Add-Content -LiteralPath ''__LOG__'' -Value (ConvertTo-Json -Compress -InputObject @{ Args = @($args | ForEach-Object { "$_" }); Folder = (Get-Location).Path })'
                '    $global:LASTEXITCODE = 1'
                '    ''npm ERR! the registry could not be reached'''
                '}'
            ) -join "`r`n"
            $npmStub = $npmStub.Replace('__LOG__', (Join-Path $Root 'npm-calls.jsonl').Replace("'", "''"))
            return (@(
                    'Set-StrictMode -Version Latest'
                    $pin[0].Extent.Text
                    'function Complete-LoaWordDocument {'
                    '    param([Parameter(Mandatory)][string]$Path)'
                    '    [pscustomobject]@{ Finalized = $false; Reason = ''test stub'' }'
                    '}'
                    $npmStub
                    $helper[0].Extent.Text
                    'Export-ModuleMember -Function Complete-LoaWordDocument, Install-LoaDocxPackage'
                ) -join "`r`n")
        }

        function script:New-NodeRunFixture {
            param([Parameter(Mandatory)][string]$Name, [switch]$NoDocxPackage)
            $root = Join-Path $TestDrive $Name
            $folders = @('postprocess', 'modules', 'out')
            if (-not $NoDocxPackage) { $folders += 'node_modules\docx' }
            foreach ($f in $folders) { $null = New-Item -ItemType Directory -Path (Join-Path $root $f) -Force }
            $copy = Join-Path $root 'postprocess\M365-AssessmentDoc.ps1'
            Copy-Item -LiteralPath $script:docPath -Destination $copy
            [System.IO.File]::WriteAllText((Join-Path $root 'modules\DocxFinalize.psm1'), (New-DocxFinalizeFixtureText -Root $root))
            [System.IO.File]::WriteAllLines((Join-Path $root 'out\M365_OptimizationSummary_20991231_235959.txt'), @('M365 LICENSE ASSESSMENT SUMMARY', '2026-11-10', 'Report Period: D90', 'EXECUTIVE FINANCIAL SUMMARY'))
            return @{ Root = $root; Script = $copy; Out = (Join-Path $root 'out') }
        }

        # Runs the fixture's script in this session and returns what a caller could see: the exception, every console line in order
        # (with the colour of a Write-Host line), the stubs' calls and the payloads left in the output folder.
        function script:Invoke-NodeRun {
            param([Parameter(Mandatory)][hashtable]$Fixture, [int]$NodeExit = 0, [switch]$CallerContinues)
            # The stub reaches $loaStub through the scope chain: a $script: variable read inside a function that the script under test
            # calls resolves to THAT script's scope, not to this file's (measured: "variable ... has not been set").
            $loaStub = @{ NodeExit = $NodeExit; NodeCalls = [System.Collections.Generic.List[object]]::new() }
            function node { $loaStub.NodeCalls.Add(@($args | ForEach-Object { "$_" })); $global:LASTEXITCODE = $loaStub.NodeExit }
            if ((Get-Command node -ErrorAction Stop).CommandType -ne 'Function') { throw 'the node stub is not what resolves: a real node would run' }
            $lastExitVar = Get-Variable -Name LASTEXITCODE -Scope Global -ErrorAction SilentlyContinue
            $savedExit = if ($lastExitVar) { $lastExitVar.Value } else { $null }
            $lines = [System.Collections.Generic.List[object]]::new()
            $err = $null
            $savedGlobalPreference = $global:ErrorActionPreference
            try {
                # CallerContinues models the orchestrator, which runs the script in-process from a session whose own preference is Continue: the script sets 'Stop' for
                # itself, and a module function it calls reads the GLOBAL preference, never the script's. A script that leaned on its caller's preference would not stop.
                if ($CallerContinues) { $global:ErrorActionPreference = 'Continue'; $ErrorActionPreference = 'Continue' }
                & $Fixture.Script -OutputFolder $Fixture.Out -CustomerName 'Contoso' *>&1 | ForEach-Object {
                    $color = if ($_ -is [System.Management.Automation.InformationRecord] -and $_.MessageData -is [System.Management.Automation.HostInformationMessage]) { "$($_.MessageData.ForegroundColor)" } else { '' }
                    $lines.Add([pscustomobject]@{ Text = "$_"; Color = $color })
                }
            }
            catch { $err = $_ }
            finally {
                $global:ErrorActionPreference = $savedGlobalPreference
                # The stubs set the session's exit code, and the script imports its DocxFinalize with -Force under the module's own name.
                if ($null -ne $savedExit) { $global:LASTEXITCODE = $savedExit } else { Remove-Variable -Name LASTEXITCODE -Scope Global -ErrorAction SilentlyContinue }
                Remove-Module -Name DocxFinalize -Force -ErrorAction SilentlyContinue
            }
            # npm ran inside the fixture's DocxFinalize module, which logged each call as one JSON line (none when it never ran).
            $npmLog = Join-Path $Fixture.Root 'npm-calls.jsonl'
            $npmRecords = @()
            if (Test-Path -LiteralPath $npmLog) { $npmRecords = @(Get-Content -LiteralPath $npmLog | Where-Object { $_ } | ForEach-Object { $_ | ConvertFrom-Json }) }
            return @{
                Fixture = $Fixture; Error = $err; Lines = $lines
                NodeCalls = @($loaStub.NodeCalls); NpmCalls = @($npmRecords | ForEach-Object { , @($_.Args) }); NpmFolders = @($npmRecords | ForEach-Object { $_.Folder })
                Payloads = @(Get-ChildItem -LiteralPath $Fixture.Out -Filter 'report_data_*.json' -File)
            }
        }

        $script:nodeFailRun = Invoke-NodeRun -Fixture (New-NodeRunFixture -Name 'node-fail') -NodeExit 3
        $script:nodeOkRun = Invoke-NodeRun -Fixture (New-NodeRunFixture -Name 'node-ok') -NodeExit 0
        $script:npmFailRun = Invoke-NodeRun -Fixture (New-NodeRunFixture -Name 'npm-fail' -NoDocxPackage)
    }

    It 'a non-zero exit of generate-report.js throws "generate-report.js failed (exit <Code>)" and names the preserved payload' -ForEach @(
        @{ Code = 3 }, @{ Code = 101 }
    ) {
        $run = Invoke-NodeRun -Fixture (New-NodeRunFixture -Name "node-exit-$Code") -NodeExit $Code
        $run.Error | Should -Not -BeNullOrEmpty -Because 'a run that throws nothing is logged by the orchestrator as generated'
        $run.NodeCalls.Count | Should -Be 1 -Because 'the node stub ran once, a real node never'
        $run.Payloads.Count | Should -Be 1
        $run.Error.Exception.Message | Should -Be "generate-report.js failed (exit $Code). JSON data preserved at: $($run.Payloads[0].FullName)"
    }

    It 'a failed node run keeps the payload on disk and still prints the red failure line, never the saved-document line' {
        $run = $script:nodeFailRun
        $run.Payloads.Count | Should -Be 1
        (Get-Content -LiteralPath $run.Payloads[0].FullName -Raw | ConvertFrom-Json).customerName | Should -Be 'Contoso' -Because 'the preserved payload is the real one, not an empty file'
        $red = @($run.Lines | Where-Object { $_.Text -eq "Report generation failed. JSON data preserved at: $($run.Payloads[0].FullName)" })
        $red.Count | Should -Be 1
        $red[0].Color | Should -Be 'Red'
        @($run.Lines | Where-Object { $_.Text -match 'Report saved to|Word refresh' }).Count | Should -Be 0
    }

    It 'control: with the same fixture a zero exit throws nothing, reports the saved document and removes the payload' {
        $run = $script:nodeOkRun
        $run.Error | Should -BeNullOrEmpty -Because 'the fixture reaches the success branch, so the failing runs above differ by the node exit code alone'
        $run.NodeCalls.Count | Should -Be 1
        $run.NodeCalls[0][0] | Should -Be (Join-Path $run.Fixture.Root 'report\generate-report.js') -Because 'the generator is looked up under the repository root, which here is the fixture'
        $run.NpmCalls.Count | Should -Be 0 -Because 'the fixture holds node_modules\docx, so no install runs'
        $run.Payloads.Count | Should -Be 0
        @($run.Lines | Where-Object { $_.Text -match '^Report saved to: .*M365_AssessmentReport_\d{8}_\d{6}\.docx$' }).Count | Should -Be 1
        @($run.Lines | Where-Object { $_.Text -match 'generation failed' }).Count | Should -Be 0
    }

    It 'an npm install that leaves no docx package throws the manual-install message and never reaches node' {
        $run = $script:npmFailRun
        $run.Error | Should -Not -BeNullOrEmpty
        $run.Error.Exception.Message | Should -Match ('^Failed to install ''docx@\S+'' npm package\. Run ''npm install --no-save docx@\S+'' manually in ' + [regex]::Escape($run.Fixture.Root) + ' then retry\.$')
        $run.NpmCalls.Count | Should -Be 1 -Because 'the npm stub ran once, a real npm never'
        $run.NpmCalls[0][0] | Should -Be 'install'
        $run.NpmCalls[0].Count | Should -Be 3 -Because 'install, --no-save and the package, nothing else'
        $run.NpmCalls[0][1] | Should -Be '--no-save' -Because 'package.json is not distributed, so the install must not write one'
        $run.NpmCalls[0][2] | Should -Match '^docx@\d+\.\d+\.\d+$' -Because 'one exact version, never a range'
        $run.Error.Exception.Message | Should -Match ([regex]::Escape("'$($run.NpmCalls[0][2])'")) -Because 'the message names the package the install asked for'
        $run.Error.Exception.Message | Should -Match ([regex]::Escape("Run 'npm $($run.NpmCalls[0] -join ' ')' manually in")) -Because 'the sentence tells the user to run the very command the install ran, --no-save included: a plain npm install writes the package.json this repository does not track'
        $run.NpmFolders[0] | Should -Be $run.Fixture.Root -Because 'npm install runs in the repository root, which here is the fixture'
        $run.NodeCalls.Count | Should -Be 0
    }

    It 'a failed install still stops the script when the calling session''s own error preference is Continue (the orchestrator''s route): the script writes the error from its own scope' {
        $run = Invoke-NodeRun -Fixture (New-NodeRunFixture -Name 'npm-fail-continue' -NoDocxPackage) -CallerContinues
        $run.Error | Should -Not -BeNullOrEmpty -Because 'a script that returns quietly here is logged by the orchestrator as generated'
        $run.Error.Exception.Message | Should -Match '^Failed to install ''docx@\S+'' npm package\.'
        $run.NpmCalls.Count | Should -Be 1
        $run.NodeCalls.Count | Should -Be 0
    }
}
