# AssessmentTextBudget.Tests.ps1 -- Task 0 STUB for the assessment-text plan.
#
# At this stage the harness MEASURES and never gates: the plan's Task 8 turns this file
# into the per-file shrink-only CI ratchet AFTER the compaction tasks land. Until then the
# tests here prove only that the measurement itself is sound -- the tool parses, its
# sentence/word rules match the plan's locked definitions, and its two scan modes return
# the documented shape -- so Task 8 inherits a verified instrument rather than building
# the ratchet on an unproven one. Deliberately NO assertion on live scenario or CSV
# counts ("Do not fail CI on historical cards yet" -- Task 0 Step 2).

Describe 'Measure-AssessmentText -- the Task 0 measurement harness' {
    BeforeAll {
        $script:toolPath = Join-Path $PSScriptRoot '..\tools\Measure-AssessmentText.ps1'

        # A synthetic CSV exercising every rule the tool encodes: one under-budget
        # segment, one over-SENTENCE-budget segment (8 sentences), one with a single
        # 45-word non-callout sentence, and one whose only long sentence is a NOTE:
        # callout (exempt from the word budget by design).
        $script:csvPath = Join-Path $TestDrive 'mini.csv'
        $longSentence = ('word ' * 44).Trim() + ' end.'
        $calloutLong = 'NOTE: ' + ('word ' * 50).Trim() + '.'
        $eight = ((1..8 | ForEach-Object { "Sentence number $_." }) -join ' ')
        @(
            [PSCustomObject]@{ 'User Principal Name' = 'a@contoso.com'; 'Assessment' = 'One short sentence. And a second one.'; 'All Tags' = 'DORMANT' }
            [PSCustomObject]@{ 'User Principal Name' = 'b@contoso.com'; 'Assessment' = $eight; 'All Tags' = 'NO_ACTIVITY' }
            [PSCustomObject]@{ 'User Principal Name' = 'c@contoso.com'; 'Assessment' = $longSentence; 'All Tags' = 'E3_TO_E1' }
            [PSCustomObject]@{ 'User Principal Name' = 'd@contoso.com'; 'Assessment' = "Holds a licence. $calloutLong"; 'All Tags' = 'FRONTLINE' }
            [PSCustomObject]@{ 'User Principal Name' = 'e@contoso.com'; 'Assessment' = "First finding here. | $eight"; 'All Tags' = 'COPILOT;NO_ACTIVITY' }
        ) | Export-Csv -LiteralPath $script:csvPath -NoTypeInformation
    }

    It 'parses cleanly (a broken tool must not read as "nothing to measure")' {
        $tokens = $null; $errors = $null
        [System.Management.Automation.Language.Parser]::ParseFile($script:toolPath, [ref]$tokens, [ref]$errors) | Out-Null
        @($errors).Count | Should -Be 0
    }

    It 'source scan returns the documented shape against the real scenarios directory' {
        $r = & $script:toolPath 6>$null
        $r.ContainsKey('OptionsRunOns') | Should -BeTrue
        $r.ContainsKey('Summary') | Should -BeTrue
        $r.Summary.OptionsRunOnCount | Should -BeGreaterOrEqual 0
        # No CSV supplied: the walk halves stay empty rather than absent.
        @($r.LongSegments).Count | Should -Be 0
        $r.Summary.RowsWalked | Should -Be 0
    }

    It 'flags exactly the over-budget synthetic segments, with the plan''s locked rules' {
        $r = & $script:toolPath -CsvPath $script:csvPath 6>$null
        $flaggedTags = @($r.LongSegments | ForEach-Object { $_.Tag }) | Sort-Object
        # b (8 sentences), c (45-word sentence), and e's SECOND segment (the 8-sentence
        # one, attributed to its own tag) -- never a, never d (callout-exempt).
        $flaggedTags | Should -Be @('E3_TO_E1', 'NO_ACTIVITY', 'NO_ACTIVITY')
        @($r.LongSegments | Where-Object { $_.Tag -eq 'E3_TO_E1' })[0].LongestWords | Should -Be 45 `
            -Because 'a word is one whitespace-delimited token -- the plan''s locked definition'
        $r.Summary.RowsWalked | Should -Be 5
    }

    It 'segments split on '' | '' stay 1:1 with All Tags on '';'' (the D3 contract the walk relies on)' {
        $r = & $script:toolPath -CsvPath $script:csvPath 6>$null
        # Row e: two segments, two tags; the flagged one is the second (NO_ACTIVITY),
        # proving per-segment tag attribution rather than first-tag-for-everything.
        $eFlags = @($r.LongSegments | Where-Object { $_.UPN -eq 'e@contoso.com' })
        $eFlags.Count | Should -Be 1
        $eFlags[0].Tag | Should -Be 'NO_ACTIVITY'
    }

    It 'a sentence starting <Marker> never splits -- the renderer splitter rule, verified against the tool''s own regex' -ForEach @(
        @{ Marker = '(a)'; RunOn = 'Options: (a) do one thing with many words here or (b) do the other thing with many more words in the very same breath, which is exactly why this one single sentence runs so very far beyond the forty word budget for any body sentence.' }
        @{ Marker = '(1)'; RunOn = 'Options: (1) do one thing with many words here or (2) do the other thing with many more words in the very same breath, which is exactly why this one single sentence runs so very far beyond the forty word budget for any body sentence.' }
    ) {
        # The plan's Options-run-on premise: the dashboards cannot break these, which is
        # why the source scan hunts them. The tool must agree with the renderer here --
        # on BOTH marker spellings (cubic PR #193 round 2: the (1) form was untested).
        $csv2 = Join-Path $TestDrive "runon-$($Marker -replace '[()]','').csv"
        @([PSCustomObject]@{ 'User Principal Name' = 'f@contoso.com'; 'Assessment' = $RunOn; 'All Tags' = 'INACTIVE_HOLD' }) |
            Export-Csv -LiteralPath $csv2 -NoTypeInformation
        $r = & $script:toolPath -CsvPath $csv2 6>$null
        $flag = @($r.LongSegments)
        $flag.Count | Should -Be 1
        $flag[0].Sentences | Should -Be 1 -Because "the splitter must not break on $Marker -- that is exactly why run-ons render as one oversized bullet"
        $flag[0].OverWordSentences | Should -Be 1
    }

    It 'a secondary COPILOT_ACTIVE segment is skipped, a primary one is measured -- formatRec''s own rule' {
        # cubic PR #193 round 2: `tag === 'COPILOT_ACTIVE' && i > 0 && parts.length > 1`
        # (the CLAUDE.md PR #134 contract) -- the dashboard never renders a secondary
        # Copilot-Active segment on assessment cards, so measuring it reports a false
        # over-budget finding; a PRIMARY one (i === 0) still renders and still counts.
        $csv5 = Join-Path $TestDrive 'copilot.csv'
        $eight = ((1..8 | ForEach-Object { "Sentence number $_." }) -join ' ')
        @(
            [PSCustomObject]@{ 'User Principal Name' = 'i@contoso.com'; 'Assessment' = "Short one. | $eight"; 'All Tags' = 'DORMANT;COPILOT_ACTIVE' }
            [PSCustomObject]@{ 'User Principal Name' = 'j@contoso.com'; 'Assessment' = "$eight | Short one."; 'All Tags' = 'COPILOT_ACTIVE;DORMANT' }
        ) | Export-Csv -LiteralPath $csv5 -NoTypeInformation
        $r = & $script:toolPath -CsvPath $csv5 6>$null
        $flags = @($r.LongSegments)
        $flags.Count | Should -Be 1 -Because 'the secondary Copilot segment never renders; the primary one does'
        $flags[0].UPN | Should -Be 'j@contoso.com'
        $flags[0].Tag | Should -Be 'COPILOT_ACTIVE'
    }

    It 'the source scan reads STRING tokens only -- line, inline, and block comments never report a run-on' {
        # cubic PR #193 round 3: only string tokens can reach rec.Text, so the tokenizer
        # excludes every comment class at once; a line-based filter missed inline and
        # <# block #> comments.
        $dir = Join-Path $TestDrive 'scen'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        @'
# Options: (1) a line-comment decoy
$x = 1  # trailing decoy: Options: (2) inline
<#
   Options: (a) block-comment decoy
#>
$rec = "Real card text. Options: (a) keep it or (b) drop it."
'@ | Set-Content -LiteralPath (Join-Path $dir '999-Fixture.ps1')
        $r = & $script:toolPath -ScenariosPath $dir 6>$null
        @($r.OptionsRunOns).Count | Should -Be 1 -Because 'three comment decoys, one real string'
        @($r.OptionsRunOns)[0].Line | Should -Be 6
    }

    It 'each " -- " separator and semicolon renders one token lighter -- cleanBody''s own rule' {
        # cubic PR #193 round 3: the renderer runs cleanBody before splitting, turning
        # " -- " and "; " into attached commas. A sentence measuring 41 raw tokens with
        # one " -- " separator renders at 40 -- inside budget, and flagging it would
        # misdirect the worklist.
        $csv7 = Join-Path $TestDrive 'sep.csv'
        # 39 words + ' -- ' + 1 word = 41 raw whitespace tokens, 40 after cleanBody.
        $sep = ('word ' * 39).Trim() + ' -- last.'
        @([PSCustomObject]@{ 'User Principal Name' = 'm@contoso.com'; 'Assessment' = $sep; 'All Tags' = 'DORMANT' }) |
            Export-Csv -LiteralPath $csv7 -NoTypeInformation
        $r = & $script:toolPath -CsvPath $csv7 6>$null
        @($r.LongSegments).Count | Should -Be 0 -Because 'the rendered sentence is exactly at the 40-word budget once the separator collapses'
    }

    It 'a chipped trailing money sentence does not count as a rendered bullet -- extractAmount''s own rule' {
        # cubic PR #193 round 2: the renderer strips the trailing money sentence into a
        # badge BEFORE formatRecBody splits the text, so a 7-bullet card with a money chip
        # must not read as 8 sentences. The euro is interpolated (ASCII-only source rule),
        # exactly as rec.Text builds it.
        $csv6 = Join-Path $TestDrive 'money.csv'
        $eur = [char]0x20AC
        $seven = ((1..7 | ForEach-Object { "Sentence number $_." }) -join ' ')
        $withMoney = "$seven Potential savings: ${eur}2.00/mo (${eur}24.00/yr)."
        @([PSCustomObject]@{ 'User Principal Name' = 'k@contoso.com'; 'Assessment' = $withMoney; 'All Tags' = 'E3_TO_E1' }) |
            Export-Csv -LiteralPath $csv6 -NoTypeInformation
        $r = & $script:toolPath -CsvPath $csv6 6>$null
        @($r.LongSegments).Count | Should -Be 0 -Because 'seven bullets plus a chip is within the 7-sentence budget -- counting the chip as an eighth sentence would misdirect the compaction worklist'
    }

    It 'a lowercase-initial follow-on GLUES onto the previous sentence -- the splitter is case-sensitive like the renderer (PR #107 class)' {
        # cubic PR #193 round: the JS splitter has no /i flag, but PowerShell regex is
        # case-insensitive by default -- an uncorrected -split would break at
        # "licence. word" where the dashboard glues, under-counting the rendered bullet.
        $csv3 = Join-Path $TestDrive 'glue.csv'
        $glued = 'Holds a licence. ' + ('word ' * 44).Trim() + ' end.'
        @([PSCustomObject]@{ 'User Principal Name' = 'g@contoso.com'; 'Assessment' = $glued; 'All Tags' = 'DORMANT' }) |
            Export-Csv -LiteralPath $csv3 -NoTypeInformation
        $r = & $script:toolPath -CsvPath $csv3 6>$null
        $flag = @($r.LongSegments)
        $flag.Count | Should -Be 1
        $flag[0].Sentences | Should -Be 1 -Because 'the renderer does not split before a lowercase token, so neither may the measurement'
        $flag[0].LongestWords | Should -Be 48 -Because '3 prefix tokens glue onto the 45-word sentence exactly as the dashboard renders them'
    }

    It 'keyword-only prose is NOT a callout -- the colon is required, like the renderers'' own isCallout' {
        # cubic PR #193 round: isCallout is /\b(NOTE|SECURITY|CAUTION|IMPORTANT):/i --
        # "Important guidance ..." stays a body sentence and counts toward the word budget.
        $csv4 = Join-Path $TestDrive 'colon.csv'
        $keywordOnly = 'Important guidance ' + ('word ' * 45).Trim() + '.'
        @([PSCustomObject]@{ 'User Principal Name' = 'h@contoso.com'; 'Assessment' = $keywordOnly; 'All Tags' = 'FRONTLINE' }) |
            Export-Csv -LiteralPath $csv4 -NoTypeInformation
        $r = & $script:toolPath -CsvPath $csv4 6>$null
        @($r.LongSegments).Count | Should -Be 1 -Because 'without the colon the sentence is body prose -- exempting it would hide an over-budget sentence'
    }
}
