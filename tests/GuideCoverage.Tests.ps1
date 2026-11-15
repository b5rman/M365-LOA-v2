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

    $script:heatmapPath = "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1"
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

    It 'The Onboarding Watch guide entry defers any license change to the 60-day mark (CodeRabbit PR #248)' {
        # The producer (030's in-band card) and remediation/RemediationActions.json's
        # ONBOARDING_WATCH entry both defer reclaim until the account passes 60 days. The
        # guide used to say a stalled batch "can often be trued down before the seats age
        # into shelfware" -- early-reduction advice that contradicted that deferral. The
        # entry is looked up by KEY on the raw actionMap lines (the extracted key/value
        # lists are not parallel: keys live in a HashSet), so this cannot silently pass on
        # some other entry's text.
        $entryRx = "^\s*'Onboarding Watch':'((?:[^'\\]|\\.)*)'"
        $watch = @($script:actionMapLines | ForEach-Object { [regex]::Match($_, $entryRx) } | Where-Object { $_.Success } | ForEach-Object { $_.Groups[1].Value })
        $watch.Count | Should -Be 1 -Because 'the guide must carry exactly one Onboarding Watch entry'
        $watch[0] | Should -Match 'provisioning owner' -Because 'the check is a provisioning-owner check'
        $watch[0] | Should -Match 'no license change is due before the 60-day mark' -Because 'the entry must state the deferral the producer and the remediation action establish'
        $watch[0] | Should -Not -Match '(?i)trued down|before the seats age|true(?:d|ing)? down' -Because 'a stalled batch is NOT trued down inside the 60-day window'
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

    It 'The two Power BI activity-review subtitles name the finding, not the data source it came from (spec D, item D1)' {
        # Owner read of a v0.9.207 card: 'Power BI Pro right-sized from the activity log'
        # describes the METHOD. A tile subtitle says what the tile is about; where the
        # evidence came from belongs in the Assessment Guide entry, which already says it.
        # Looked up by KEY on the raw $_autoTileDesc lines -- the extracted keys/values
        # lists are not parallel (keys live in a HashSet), so a value pin taken off
        # $autoTileDescValues could silently pass on some other entry's text.
        $lookup = {
            param([string]$Key)
            $rx = "^\s*'" + [regex]::Escape($Key) + "'\s*=\s*'([^']*)'"
            @($script:autoTileDescLines | ForEach-Object { [regex]::Match($_, $rx) } |
                Where-Object { $_.Success } | ForEach-Object { $_.Groups[1].Value })
        }
        # @()-wrapped at the CALL SITE too: a scriptblock's pipeline output unrolls a
        # one-element array to a scalar, and $scalar[0] is its first CHARACTER.
        $pro = @(& $lookup 'Power BI Activity Review')
        $ppu = @(& $lookup 'Power BI PPU Activity Review')
        $pro.Count | Should -Be 1 -Because 'exactly one subtitle entry may exist per category label'
        $ppu.Count | Should -Be 1 -Because 'exactly one subtitle entry may exist per category label'
        $pro[0] | Should -BeExactly 'Power BI Pro right-sizing'
        $ppu[0] | Should -BeExactly 'Premium Per User right-sizing'
        # The wording these replace, banned across BOTH subtitle maps so the phrase cannot
        # come back on a sibling entry either.
        $offenders = @($script:autoTileDescValues | Where-Object { $_ -match 'right-sized from the activity log' })
        $offenders | Should -BeNullOrEmpty -Because "a subtitle names the finding, not the collection method: $($offenders -join ' | ')"
    }
}

# EX-39 (2026-08-30). The guide is the ONLY customer-facing surface that explains what a
# tile means, and it desynced from the scenario for two whole fix rounds: EX-31 retracted
# ruling A4 ("Microsoft's licensing terms assign these to dedicated bot or service
# identities, not to named user accounts"), the scenario dropped the sentence, and
# tests/Scenarios.Tests.ps1 banned it -- but ONLY in rec.Text. M365-Heatmap.ps1 carried the
# retracted claim byte-for-byte, so a consultant opening the Assessment Guide beside the
# corrected card read the opposite of it, about Microsoft's terms.
#
# WHY THE COVERAGE GUARD ABOVE DID NOT CATCH IT: it asserts a KEY EXISTS. A key can hold
# any text at all, including a claim the repo has formally retracted. This Describe is the
# TEXT half -- the same bans the scenario test applies to rec.Text, applied to the strings
# the guide actually ships, plus positive pins so "corrected" cannot silently become
# "emptied". Both halves are needed; neither substitutes for the other.
#
# The extractor is shared with the coverage guard above, so a parse regression fails the
# 'Sanity: parses a substantial number of actionMap entries' It rather than quietly
# scanning nothing. Values arrive as RAW JS source, so an apostrophe reads as \' -- every
# assertion below is deliberately worded to avoid one.
Describe 'M365-Heatmap.ps1 -- Assessment Guide FACT guard (EX-39: the guide may not contradict the scenario)' {

    BeforeAll {
        # Byte-for-byte the two bans tests/Scenarios.Tests.ps1 applies to rec.Text, plus the
        # milder requirement-implying form the Unattended Compliance entries used to carry. Learn:
        # "The account can be a regular user account, a system/service account, or a robot
        # account." The restriction is on USE -- a single OSE for RPA -- not on account type.
        #
        # DEFINED HERE, NOT INSIDE THE FIRST It, ON PURPOSE. Pester gives each It its own
        # scope, so a copy declared in one It is $null in the next -- the non-vacuity guard
        # below would then loop over nothing and pass no matter what, which is the exact
        # empty-scan failure it exists to detect. Mutation-proven: with the list It-scoped,
        # typo-ing the THIRD pattern left all 21 tests green.
        $script:bannedGuideClaims = @(
            @{ Rx = 'not to named user accounts';            Why = 'Learn permits a regular user account outright' }
            @{ Rx = 'assign unattended licenses to dedicated bot'; Why = 'the retired A4 framing' }
            @{ Rx = 'belongs on a dedicated bot';            Why = 'moving the license is best practice, never a requirement' }
        )
    }

    It 'No guide value carries the claim EX-31 retracted' {
        foreach ($b in $script:bannedGuideClaims) {
            $offenders = @(@($script:actionMapValues) + @($script:autoTileDescValues) | Where-Object { $_ -match $b.Rx })
            $offenders | Should -BeNullOrEmpty -Because "$($b.Why): $($offenders -join ' | ')"
        }
    }

    It 'GUARD NON-VACUITY: the same scan DOES flag a synthetic value carrying the retracted claim' {
        # Without this the ban above is indistinguishable from a scan over an empty list --
        # which is exactly the failure mode that let the real drift survive two rounds.
        # EVERY banned pattern gets its own synthetic carrier. Proving only the first one
        # reachable would leave a typo'd or dead regex in the other two passing forever --
        # the ban would still report "clean" because nothing can match it, which is the same
        # empty-scan failure this guard exists to prevent, just one level down.
        $carriers = @{
            'not to named user accounts'                 = 'Microsoft licensing terms assign these to dedicated bot or service identities, not to named user accounts.'
            'assign unattended licenses to dedicated bot' = 'Microsoft terms assign unattended licenses to dedicated bot or service identities.'
            'belongs on a dedicated bot'                  = 'The unattended license belongs on a dedicated bot identity.'
        }
        @($script:bannedGuideClaims).Count | Should -Be 3 -Because 'the guard must iterate the REAL ban list, not an empty one'
        @($script:actionMapValues).Count | Should -BeGreaterThan 20 -Because 'and it must be pointed at a populated list'
        foreach ($b in $script:bannedGuideClaims) {
            $carriers.ContainsKey($b.Rx) | Should -BeTrue -Because "every banned pattern needs a synthetic carrier proving it can match; '$($b.Rx)' has none"
            # THE CARRIER IS INJECTED INTO THE REAL SCANNED LIST, and the expression below is
            # the ban's own, character for character. An earlier version matched the carrier
            # against its pattern in isolation -- which proved the pattern could match a string
            # written to contain it, and nothing about the scan that actually guards the guide.
            # Cross-vendor review read that as fully tautological; it was not (a typo'd pattern
            # still dies on the ContainsKey above), but it was weak in exactly this way, so the
            # guard now exercises the real path: real values, real expression, one planted
            # offender, and the count pins that the OTHER values stay clean.
            $planted = @(@($script:actionMapValues) + @($script:autoTileDescValues) + @($carriers[$b.Rx]))
            @($planted | Where-Object { $_ -match $b.Rx }).Count |
                Should -Be 1 -Because "the ban on '$($b.Rx)' must report exactly the planted carrier and nothing else ($($b.Why))"
        }
    }

    It 'All four unattended guide entries state the permission, the real restriction, and the reseller caveat' {
        # Positive half: a ban alone is satisfied by deleting the sentence. These three
        # facts are what EX-31 established and what the scenario card now says, so the
        # guide must say them too. Keys are asserted present first -- a renamed key would
        # otherwise make every assertion below iterate over nothing.
        foreach ($key in @('Unattended License Review', 'Unattended License Compliance', 'Unattended License', 'Unattended Compliance')) {
            $script:actionMapKeys.Contains($key) | Should -BeTrue -Because "'$key' must have a guide entry for its text to be guarded at all"
            $idx = @($script:actionMapLines | Where-Object { $_ -match "^\s*'$([regex]::Escape($key))':" })
            @($idx).Count | Should -Be 1 -Because "'$key' must appear exactly once in actionMap"
            $val = [regex]::Match($idx[0], "^\s*'(?:[^'\\]|\\.)*':'((?:[^'\\]|\\.)*)'").Groups[1].Value
            $val | Should -Not -BeNullOrEmpty
            $val | Should -Match 'allow an unattended license on a regular user account' -Because "'$key': EX-31's correction is the fact the guide got wrong"
            $val | Should -Match 'single device or virtual machine' -Because "'$key': the restriction Learn does impose is the single-OSE use scope"
            $val | Should -Match 'robotic process automation only' -Because "'$key': and that scope is RPA-only"
            $val | Should -Match 'verify the assignment terms with your reseller' -Because "'$key': Product Terms territory stays verify-with-reseller"
        }
    }

    It 'The two compliance-tile entries disclose BOTH evidence limits the card puts on itself' {
        # The card states that a recorded sign-in cannot be told from the robot own logon
        # (EX-36) and, since EX-38, that a Teams message or meeting can be raised by a flow
        # running as the account. A guide that explains the same tile without those limits
        # reads more certain than the assessment it explains -- the EX-39 desync class, in
        # the other direction. BOTH halves are pinned: the guide entry names two evidence
        # routes in its first sentence, so qualifying only one told the reader the
        # unqualified route was the safer one, which is backwards.
        foreach ($key in @('Unattended License Compliance', 'Unattended Compliance')) {
            $line = @($script:actionMapLines | Where-Object { $_ -match "^\s*'$([regex]::Escape($key))':" })[0]
            $val = [regex]::Match($line, "^\s*'(?:[^'\\]|\\.)*':'((?:[^'\\]|\\.)*)'").Groups[1].Value
            $val | Should -Match 'an unattended robot can authenticate with this account' -Because "'$key': the sign-in evidence is not conclusive and the guide must say so"
            $val | Should -Match 'an automated flow can post Teams messages or create meetings as the account' -Because "'$key': EX-38 -- the Teams evidence carries its own limit and the guide must state it too"
            $val | Should -Match 'prompt to check rather than a settled finding' -Because "'$key': and it must say what to do about that"
        }
    }
}

Describe 'M365-Heatmap.ps1 -- CAT_COLORS covers every scenario-emitted category (source invariant)' {
    # The SKU-waste chart colours its stacked segments, its legend and the SKU modal swatch by
    # category, through catColor()'s substring match over CAT_COLORS. A category matching no key
    # renders in the muted default -- how 170's three storage warnings read as "no category"
    # next to every other finding, the same miss BF-142 fixed for BACKGROUND_SYNC.
    #
    # Categories come from scenario source (the AST scan shared with tests/SummaryXLS.Tests.ps1),
    # the keys from M365-Heatmap.ps1's own source, and the resolution below mirrors catColor()
    # exactly: FIRST key, in insertion order, that the lowercased category contains.
    #
    # $knownDefault is a RATCHET, not a list to grow: these emitted categories already fell to
    # the muted default when this guard was written, and colouring one means deleting it here
    # AND lowering the count. No -Skip: reads source only.
    BeforeAll {
        Import-Module "$PSScriptRoot\ScenarioTagScanner.psm1" -Force
        $script:catScan = Get-AllEmittedScenarioCategories -ScenarioDir "$PSScriptRoot\..\scenarios"

        # Ordered key list, exactly as catColor() iterates Object.keys(CAT_COLORS).
        $script:catColorLines = Get-HeatmapBlockLines -Lines $script:heatmapLines -StartPattern '^const CAT_COLORS = \{' -EndLineTrim '};'
        $script:catColorKeys = [System.Collections.Generic.List[string]]::new()
        $script:catColorByKey = @{}
        foreach ($l in $script:catColorLines) {
            # EVERY pair on the line, not just the first: two entries folded onto one line are
            # valid JS and would otherwise be invisible here while colouring a category live.
            # Comments are stripped first so a quoted word inside one cannot parse as an entry.
            $code = $l -replace '//.*$', ''
            foreach ($m in [regex]::Matches($code, "'([^']+)'\s*:\s*'([^']+)'")) {
                $script:catColorKeys.Add($m.Groups[1].Value)
                $script:catColorByKey[$m.Groups[1].Value] = $m.Groups[2].Value
            }
        }

        # catColor(): the first key the lowercased name CONTAINS wins, so a more specific key
        # must sit ahead of a shorter one it contains. Returns the key, not just the colour,
        # so a test can pin WHICH key answered.
        function script:Resolve-CatColorKey {
            param([string]$Category)
            # No skip of the 'default' key: catColor() does not skip it either, and a category
            # containing that literal would take it there too. Mirror the loop, not an idea of it.
            $low = $Category.ToLowerInvariant()
            foreach ($k in $script:catColorKeys) {
                if ($low.Contains($k)) { return $k }
            }
            return 'default'
        }

        $script:knownDefault = @(
            'Archive Waste', 'Bundle Consolidation', 'Bundle Opportunity',
            'Business Downgrade', 'Business Premium Review', 'Calling Plan Right-Sizing',
            'Cloud PC Review', 'Defender Coverage Review', 'Defender Overlap',
            'Device Account Review', 'E3 to E1 Review', 'E5 Voice Review',
            'EXO Right-Sizing', 'Entra P2 Downgrade', 'Entra Suite Overlap',
            'Exchange Kiosk Candidate', 'Exchange Shelfware', 'Exchange-Only Downgrade',
            'External Sharing Review', 'F3 to F1 Review', 'Forwarding Mailbox',
            'Frankenstein Suite', 'Intune Shelfware', 'Intune Suite Overlap',
            'Legacy Service Account', 'License Arbitrage', 'Never Activated',
            'Onboarding Watch', 'OneDrive Kiosk Risk', 'Overlapping License',
            'Power BI Activity Review', 'Power BI PPU Activity Review', 'Power BI Pro Overlap',
            'Power BI Review', 'Room/Equipment', 'Security Gap',
            'SharePoint Underutilization', 'Shelfware', 'Stale App Activation',
            'Suite Inversion', 'Teams Phone Review', 'Teams Unbundling',
            'Unlicensed Data Risk', 'Usage Observation', 'Viral Cleanup'
        )
    }

    It 'reads the palette and the emitted categories (non-vacuity)' {
        @($script:catScan.Unresolved) | Should -BeNullOrEmpty -Because 'an unresolvable Category assignment would drop categories from this guard'
        $script:catScan.Categories.Count | Should -BeGreaterThan 80
        $script:catColorKeys.Count | Should -BeGreaterThan 40
        $script:catColorKeys | Should -Contain 'default' -Because 'catColor falls back to this key'
        # The resolver must really discriminate, not answer 'default' for everything.
        Resolve-CatColorKey 'Dormant' | Should -BeExactly 'dormant'
    }

    It 'every emitted category resolves to a colour, apart from the known-gap ratchet' {
        # An exact count, so a pay-down cannot leave room to list new gaps later.
        $script:knownDefault.Count | Should -Be 45 -Because 'the ratchet only shrinks: give a new category a key instead of listing it, and lower this count when you do'
        $defaulted = @($script:catScan.Categories | Where-Object { (Resolve-CatColorKey $_) -eq 'default' })
        $newGaps = @($defaulted | Where-Object { $script:knownDefault -cnotcontains $_ })
        $newGaps | Should -BeNullOrEmpty -Because 'a scenario-emitted category needs a CAT_COLORS key in M365-Heatmap.ps1, or its chart segments render in the muted default'
        $closed = @($script:knownDefault | Where-Object { $defaulted -cnotcontains $_ })
        $closed | Should -BeNullOrEmpty -Because 'a category that now has a key (or is no longer emitted) must leave $knownDefault so the ratchet only shrinks'
    }

    It 'all four storage warnings share one colour, each through its own key' {
        # 170 emits the three specific categories plus its scenario-level fallback. Both
        # specific keys must stay AHEAD of 'storage warning', which is a substring of all of
        # them -- otherwise the parent key answers for its children.
        $expected = @{
            'Mailbox Storage Warning'  = 'mailbox storage'
            'Archive Storage Warning'  = 'archive storage'
            'OneDrive Storage Warning' = 'onedrive storage'
            'Storage Warning'          = 'storage warning'
        }
        foreach ($cat in $expected.Keys) {
            $script:catScan.Categories | Should -Contain $cat -Because "170-StorageWarnings.ps1 emits '$cat'"
            Resolve-CatColorKey $cat | Should -BeExactly $expected[$cat] -Because "'$cat' must answer through its own key, not a parent or an unrelated substring"
        }
        $colours = @($expected.Keys | ForEach-Object { $script:catColorByKey[(Resolve-CatColorKey $_)] } | Sort-Object -Unique)
        $colours.Count | Should -Be 1 -Because 'one family of finding must not render in several colours (BF-142)'
    }
}

Describe 'M365-Heatmap.ps1 -- the Assessment Guide follows a split tile''s base label (display rows PR 2)' {
    # Since the display rows PR 2 a category whose accounts sit at two tiers renders one tile per tier, labelled
    # '<Label> (Tier N)'. actionMap is keyed by the predefined Label, so the guide must look a tile up by its base label
    # (the predefined Label every split carries) or a split tile silently loses its guidance to the one-line subtitle.
    BeforeAll {
        $script:gcSrc = Get-Content -LiteralPath $script:heatmapPath -Raw
    }

    It 'the guide looks a tile up by its base label, never by the (possibly suffixed) display label' {
        $script:gcSrc | Should -Match 'actionMap\[t\.base \|\| t\.label\]'
        $script:gcSrc | Should -Not -Match 'actionMap\[t\.label\]'
    }

    It 'every category tile carries its definition''s Label as base, and the split suffix is added to the display label only' {
        $script:gcSrc | Should -Match 'base\s+= \$def\.Label'
        $script:gcSrc | Should -Match 'label\s+= if \(\$isSplit\) \{ "\$\(\$def\.Label\) \(Tier \$tier\)" \} else \{ \$def\.Label \}'
    }

    It 'the residual tile''s base label has its own guide entry' {
        $script:gcSrc | Should -Match "base\s+= 'Savings from other findings on review-only accounts'"
        $script:actionMapKeys.Contains('Savings from other findings on review-only accounts') | Should -BeTrue
    }

    It 'every predefined tile Label that has a guide entry keeps it through the base label (non-vacuity: the predefined labels are read)' {
        $labels = @($script:tileDefLines | ForEach-Object { [regex]::Match($_, "Label='([^']+)'") } | Where-Object { $_.Success } | ForEach-Object { $_.Groups[1].Value })
        $labels.Count | Should -BeGreaterThan 30
        @($labels | Where-Object { $script:actionMapKeys.Contains($_) }).Count | Should -BeGreaterThan 20 -Because 'the guide covers the predefined tiles by their Label, which is exactly the base every split carries'
    }
}
