# GuideCoverage.Tests.ps1 -- Assessment Guide coverage drift-guard.
#
# CLAUDE.md documents (as a comment, not an enforced rule) that M365-Heatmap.ps1's
# $_autoTileDesc map and JS actionMap must be "updated together" whenever a new
# scenario Category or tag is introduced -- both are keyed by tile Label and consumed
# at render time (actionMap[t.label] || t.desc; $_autoTileDesc.ContainsKey($cat)).
# This file turns that comment into an enforced invariant: it regex-extracts the
# heatmap's predefined tileDefs/actionMap/$_autoTileDesc directly from source (same
# technique as tests/TagDisplay.Tests.ps1 / the RemediationEngine drift guard --
# tag scanning is reused verbatim via ScenarioTagScanner.psm1's Get-AllEmittedScenarioTags
# rather than writing a third parser) and asserts every label that WILL end up
# auto-tiled at runtime -- via an uncovered scenario Category, or an uncovered
# emitted tag resolved through TagDisplay's DisplayMap -- has both entries.
#
# This test is written BEFORE the guide-content-refresh implementation tasks land
# (deliberately) and is EXPECTED to be red on first run: its failure lists are the
# implementer's checklist. It goes green once those entries are added.
#
# NOTE (Task 3 review): this guard verifies key PRESENCE, not runtime reachability.
# A tag-derived label that exactly matches a predefined tileDefs Label (e.g.
# 'Inactive Audio Conferencing') attaches to that predefined tile at runtime and
# renders the tileDefs Desc -- the $_autoTileDesc entry for such a label is never
# read, but is still required here so coverage stays complete if the runtime
# label-match path ever changes. Keep such entries semantically aligned with the
# predefined tile's Desc (both must be true of every emitting scenario).

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\TagDisplay.psm1" -Force
    Import-Module "$PSScriptRoot\ScenarioTagScanner.psm1" -Force

    $script:heatmapPath = "$PSScriptRoot\..\M365-Heatmap.ps1"
    $script:heatmapLines = Get-Content -LiteralPath $script:heatmapPath
    $script:scenDir = "$PSScriptRoot\..\scenarios"

    # Locates a source block by a start-line pattern and a trimmed end-line literal,
    # returning the lines strictly between them (0-indexed $Lines array in, exclusive
    # slice out). Pattern-based, not line-number-based -- the heatmap file's line
    # numbers shift constantly as unrelated sections are edited.
    function Get-HeatmapBlockLines {
        param([string[]]$Lines, [string]$StartPattern, [string]$EndLineTrim)
        $startIdx = -1
        for ($i = 0; $i -lt $Lines.Count; $i++) {
            if ($Lines[$i] -match $StartPattern) { $startIdx = $i; break }
        }
        if ($startIdx -lt 0) { throw "GuideCoverage: start pattern not found in M365-Heatmap.ps1: $StartPattern" }
        $endIdx = -1
        for ($i = $startIdx + 1; $i -lt $Lines.Count; $i++) {
            if ($Lines[$i].Trim() -eq $EndLineTrim) { $endIdx = $i; break }
        }
        if ($endIdx -lt 0) { throw "GuideCoverage: end marker '$EndLineTrim' not found after start pattern: $StartPattern" }
        if ($endIdx -eq $startIdx + 1) { return @() }
        return $Lines[($startIdx + 1)..($endIdx - 1)]
    }

    # ---- 1. Extract predefined tileDefs (Label / CatKey / TagKey), actionMap
    # (keys + values), and $_autoTileDesc (keys + values) straight from source. ----

    $script:tileDefLines      = Get-HeatmapBlockLines -Lines $script:heatmapLines -StartPattern '^\$tileDefs\s*=\s*@\(' -EndLineTrim ')'
    $script:actionMapLines    = Get-HeatmapBlockLines -Lines $script:heatmapLines -StartPattern 'const actionMap = \{' -EndLineTrim '};'
    $script:autoTileDescLines = Get-HeatmapBlockLines -Lines $script:heatmapLines -StartPattern '^\$_autoTileDesc = @\{' -EndLineTrim '}'

    $tileDefRx = "Label='([^']*)';\s*Desc='([^']*)';\s*CatKey='([^']*)';\s*TagKey=@\(([^)]*)\);"
    $script:predefinedTileDefs = [System.Collections.Generic.List[object]]::new()
    foreach ($l in $script:tileDefLines) {
        $m = [regex]::Match($l, $tileDefRx)
        if (-not $m.Success) { continue }
        $tagKeyRaw = $m.Groups[4].Value
        $tags = @()
        if ($tagKeyRaw.Trim()) {
            $tags = @([regex]::Matches($tagKeyRaw, "'([^']*)'") | ForEach-Object { $_.Groups[1].Value })
        }
        $script:predefinedTileDefs.Add([PSCustomObject]@{
            Label  = $m.Groups[1].Value
            CatKey = $m.Groups[3].Value
            TagKey = $tags
        })
    }

    # Tags claimed by a predefined tile's TagKey never auto-tile -- mirrors the
    # runtime $_claimedTags set built from the same tileDefs array (M365-Heatmap.ps1).
    $script:claimedTags = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($p in $script:predefinedTileDefs) { foreach ($t in $p.TagKey) { [void]$script:claimedTags.Add($t) } }

    # actionMap: 'Label':'value text...' JS object literal entries, one per line.
    # Escaped-quote-tolerant capture (e.g. "The user\'s E3 base...") so an apostrophe
    # inside a value does not truncate the match early.
    $actionMapEntryRx = "^\s*'((?:[^'\\]|\\.)*)':'((?:[^'\\]|\\.)*)'"
    $script:actionMapKeys = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $script:actionMapValues = [System.Collections.Generic.List[string]]::new()
    foreach ($l in $script:actionMapLines) {
        if ($l.Trim().StartsWith('//')) { continue }
        $m = [regex]::Match($l, $actionMapEntryRx)
        if (-not $m.Success) { continue }
        [void]$script:actionMapKeys.Add($m.Groups[1].Value)
        $script:actionMapValues.Add($m.Groups[2].Value)
    }

    # $_autoTileDesc: 'Label' = 'subtitle text' PowerShell hashtable entries.
    $autoTileDescEntryRx = "^\s*'([^']*)'\s*=\s*'([^']*)'"
    $script:autoTileDescKeys = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $script:autoTileDescValues = [System.Collections.Generic.List[string]]::new()
    foreach ($l in $script:autoTileDescLines) {
        if ($l.Trim().StartsWith('#')) { continue }
        $m = [regex]::Match($l, $autoTileDescEntryRx)
        if (-not $m.Success) { continue }
        [void]$script:autoTileDescKeys.Add($m.Groups[1].Value)
        $script:autoTileDescValues.Add($m.Groups[2].Value)
    }

    # ---- 2. Extract every scenario Category assignment and every emitted tag. ----

    # Every `Category = '...'` (or "...") literal across scenarios/*.ps1 -- covers
    # both a scenario's top-level default Category and any rec-level override,
    # exactly like the equivalent Tag scan in ScenarioTagScanner.psm1.
    $categoryRx = 'Category\s*=\s*[''"]([^''"]+)[''"]'
    $script:emittedCategories = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($file in (Get-ChildItem $script:scenDir -Filter '*.ps1')) {
        foreach ($l in (Get-Content $file.FullName)) {
            $m = [regex]::Match($l, $categoryRx)
            if ($m.Success) { [void]$script:emittedCategories.Add($m.Groups[1].Value) }
        }
    }

    # Same categories the heatmap itself never tiles at all (M365-Heatmap.ps1 $_skipCats).
    $script:skipCats = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    @('No Findings', '', 'Unlicensed') | ForEach-Object { [void]$script:skipCats.Add($_) }

    $script:emittedTags = Get-AllEmittedScenarioTags -ScenarioDir $script:scenDir
    $script:tagDisplay = Get-LoaTagDisplay

    # ---- 3. Derive the two "will auto-tile" label sets. ----

    # (a) Categories with no predefined tile CatKey match -- the exact test the
    # heatmap's own dynamic-tile loop runs (M365-Heatmap.ps1, `$covered` check).
    $script:autoTileCategories = [System.Collections.Generic.List[string]]::new()
    foreach ($cat in $script:emittedCategories) {
        if ($script:skipCats.Contains($cat)) { continue }
        $covered = $false
        foreach ($p in $script:predefinedTileDefs) {
            if ($p.CatKey -and $cat -match $p.CatKey) { $covered = $true; break }
        }
        if (-not $covered) { $script:autoTileCategories.Add($cat) }
    }

    # (b)/(c) Emitted tags not claimed by any predefined tile's TagKey, resolved to
    # their TagDisplay DisplayMap label (falling back to the raw tag when the tag
    # itself has no DisplayMap entry -- mirrors the heatmap's own tag-tile fallback).
    # A HashSet naturally dedupes multiple tags landing on the same label, which is
    # what "every DisplayMap label used as a tag-tile label" (point c) means in practice.
    $script:uncoveredTagLabels = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($tag in $script:emittedTags) {
        if ($script:claimedTags.Contains($tag)) { continue }
        $lbl = if ($script:tagDisplay.DisplayMap.ContainsKey($tag)) { $script:tagDisplay.DisplayMap[$tag] } else { $tag }
        [void]$script:uncoveredTagLabels.Add($lbl)
    }
}

Describe 'M365-Heatmap.ps1 -- Assessment Guide coverage drift-guard (categories/tags vs actionMap + $_autoTileDesc)' {

    It 'Sanity: parses a substantial number of predefined tileDefs (regex/parse guard)' {
        $script:predefinedTileDefs.Count | Should -BeGreaterThan 20
    }

    It 'Sanity: parses a substantial number of actionMap entries (regex/parse guard)' {
        $script:actionMapKeys.Count | Should -BeGreaterThan 20
    }

    It 'Sanity: parses a substantial number of $_autoTileDesc entries (regex/parse guard)' {
        $script:autoTileDescKeys.Count | Should -BeGreaterThan 20
    }

    It 'Sanity: finds a substantial number of distinct emitted scenario categories (scan guard)' {
        $script:emittedCategories.Count | Should -BeGreaterThan 20
    }

    It 'Sanity: finds a substantial number of distinct emitted scenario tags (scan guard)' {
        $script:emittedTags.Count | Should -BeGreaterThan 100
    }

    It 'Every auto-tiled category (no predefined CatKey match) has a $_autoTileDesc subtitle' {
        $missing = @($script:autoTileCategories | Where-Object { -not $script:autoTileDescKeys.Contains($_) } | Sort-Object -Unique)
        $missing | Should -BeNullOrEmpty -Because "these auto-tiled categories render 'Auto-detected category' instead of a real subtitle, missing-subtitle: $($missing -join ', ')"
    }

    It 'Every auto-tiled category (no predefined CatKey match) has an actionMap entry' {
        $missing = @($script:autoTileCategories | Where-Object { -not $script:actionMapKeys.Contains($_) } | Sort-Object -Unique)
        $missing | Should -BeNullOrEmpty -Because "these auto-tiled categories fall back to the subtitle text in the Assessment Guide instead of real guidance, missing-actionMap: $($missing -join ', ')"
    }

    It 'Every emitted tag not claimed by a predefined tile TagKey resolves to a label with a $_autoTileDesc subtitle' {
        $missing = @($script:uncoveredTagLabels | Where-Object { -not $script:autoTileDescKeys.Contains($_) } | Sort-Object -Unique)
        $missing | Should -BeNullOrEmpty -Because "these tag-driven tile labels render 'Secondary findings...' instead of a real subtitle, missing-subtitle: $($missing -join ', ')"
    }

    It 'Every emitted tag not claimed by a predefined tile TagKey resolves to a label with an actionMap entry' {
        $missing = @($script:uncoveredTagLabels | Where-Object { -not $script:actionMapKeys.Contains($_) } | Sort-Object -Unique)
        $missing | Should -BeNullOrEmpty -Because "these tag-driven tile labels fall back to the subtitle text in the Assessment Guide instead of real guidance, missing-actionMap: $($missing -join ', ')"
    }
}

Describe 'M365-Heatmap.ps1 -- Assessment Guide tone guard (actionMap / $_autoTileDesc VALUES only)' {
    # Scoped to the extracted VALUES only, never the whole file -- M365-Heatmap.ps1
    # legitimately contains internal PS/JS comments using these exact words.

    It 'No actionMap value uses directive "should be removed" phrasing' {
        $offenders = @($script:actionMapValues | Where-Object { $_ -match '(?i)should be removed' })
        $offenders | Should -BeNullOrEmpty -Because "assessment tone must be advisory, not directive: $($offenders -join ' | ')"
    }

    It 'No $_autoTileDesc value uses directive "should be removed" phrasing' {
        $offenders = @($script:autoTileDescValues | Where-Object { $_ -match '(?i)should be removed' })
        $offenders | Should -BeNullOrEmpty -Because "assessment tone must be advisory, not directive: $($offenders -join ' | ')"
    }

    It 'No actionMap value uses the word "recommendation"' {
        $offenders = @($script:actionMapValues | Where-Object { $_ -match '(?i)recommendation' })
        $offenders | Should -BeNullOrEmpty -Because "customer-facing copy uses 'assessment', not 'recommendation': $($offenders -join ' | ')"
    }

    It 'No $_autoTileDesc value uses the word "recommendation"' {
        $offenders = @($script:autoTileDescValues | Where-Object { $_ -match '(?i)recommendation' })
        $offenders | Should -BeNullOrEmpty -Because "customer-facing copy uses 'assessment', not 'recommendation': $($offenders -join ' | ')"
    }

    It 'No actionMap value contains a literal em-dash or en-dash glyph (U+2014 / U+2013)' {
        $offenders = @($script:actionMapValues | Where-Object { $_ -match "[$([char]0x2014)$([char]0x2013)]" })
        $offenders | Should -BeNullOrEmpty -Because "use ASCII '--' per repo convention, not a literal em/en-dash glyph: $($offenders -join ' | ')"
    }

    It 'No $_autoTileDesc value contains a literal em-dash or en-dash glyph (U+2014 / U+2013)' {
        $offenders = @($script:autoTileDescValues | Where-Object { $_ -match "[$([char]0x2014)$([char]0x2013)]" })
        $offenders | Should -BeNullOrEmpty -Because "use ASCII '--' per repo convention, not a literal em/en-dash glyph: $($offenders -join ' | ')"
    }

    It 'No actionMap value names the raw Graph API method (task B6: customer text describes what was checked, not the function that checked it)' {
        $offenders = @($script:actionMapValues | Where-Object { $_ -match 'getPstnCalls' })
        $offenders | Should -BeNullOrEmpty -Because "customer-facing guide copy must describe Microsoft's PSTN call log in plain English, never the raw Graph function name 'getPstnCalls': $($offenders -join ' | ')"
    }

    It 'No $_autoTileDesc value names the raw Graph API method (task B6)' {
        $offenders = @($script:autoTileDescValues | Where-Object { $_ -match 'getPstnCalls' })
        $offenders | Should -BeNullOrEmpty -Because "customer-facing guide copy must describe Microsoft's PSTN call log in plain English, never the raw Graph function name 'getPstnCalls': $($offenders -join ' | ')"
    }
}
