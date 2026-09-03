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
            $endMarker   = '    } catch {'
            $startIdx = $script:docSrc.IndexOf($startMarker)
            $endIdx   = $script:docSrc.IndexOf($endMarker)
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
    # Source-invariant per this file's own convention (line 19): generate-report.js is not unit
    # tested, so its behaviour is pinned by literal substring plus a syntax check.
    BeforeAll {
        $script:pvJsPath = "$PSScriptRoot\..\generate-report.js"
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

    # -Skip: at the It, not Set-ItResult inside it, matching tests/HeatmapHtml.Tests.ps1:7-11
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
