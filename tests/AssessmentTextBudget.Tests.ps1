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

# ============================================================================
# Task 8 -- THE RATCHET (PR S6). Everything above this line MEASURES; everything
# below GATES. The measurement harness itself (tools/Measure-AssessmentText.ps1)
# stays measure-only by design: it is the instrument, not the policy.
#
# Three legs, per the plan's Task 8:
#
#  (a) The `Options:\s*\(` source scan becomes a HARD failure. PR S2 removed the
#      last of these; this stops them coming back. A sentence that starts "(a)"
#      or "(1)" never splits in either dashboard, so it always renders as one
#      oversized bullet -- which is why the pattern is banned outright rather
#      than budgeted.
#
#  (b) A CONSERVATIVE static-literal sentence-length gate over scenarios/*.ps1.
#      It reads STRING TOKENS ONLY (the tokenizer idiom the source scan already
#      uses, so no comment class can ever report a finding) and counts a
#      sentence's STATIC whitespace tokens, with every interpolation collapsed
#      to ONE token. It is deliberately blind in one direction and one direction
#      only -- it UNDER-counts -- so a finding is always real:
#        * `$(...)`, `$name`, `${name}` and `$obj.Prop` each count as one token,
#          which is what they render as;
#        * cleanBody's separator rewrites are applied, and they only ever ATTACH
#          a token to its neighbour;
#        * a sentence assembled by CONCATENATION across several literals is not
#          visible to this gate at all. That is the documented limitation, and it
#          is why leg (c) exists.
#      Residuals that PR S6 deliberately left are seeded into a SHRINK-ONLY
#      per-file allowlist below.
#
#  (c) The fixture-side sentence-count and word pins in the 'Task S2'..'Task S6'
#      Describes of tests/Scenarios.Tests.ps1 ARE the per-file ceilings for the
#      cards those PRs compacted -- a rendered-text gate that sees concatenated
#      sentences, which leg (b) cannot. The two are complements, not duplicates.
#
# CSV mode stays MEASURE-ONLY: output/ is gitignored and the newest local run
# predates this series, so every compacted card would false-fail. Gate on it once
# a post-series run exists.
# ============================================================================
Describe 'Assessment-text budget ratchet (PR S6)' {
    BeforeAll {
        $script:toolPath2 = Join-Path $PSScriptRoot '..\tools\Measure-AssessmentText.ps1'
        $script:scenarioDir2 = Join-Path $PSScriptRoot '..\scenarios'

        # Only STRING tokens can reach rec.Text -- the same set the tool's own source
        # scan uses, which is what makes every comment class (line, inline, <# block #>)
        # structurally unreachable rather than filtered.
        $script:strKinds = @(
            [System.Management.Automation.Language.TokenKind]::StringLiteral
            [System.Management.Automation.Language.TokenKind]::StringExpandable
            [System.Management.Automation.Language.TokenKind]::HereStringLiteral
            [System.Management.Automation.Language.TokenKind]::HereStringExpandable
        )

        # Split ONE string literal into rendered-sentence candidates, with every
        # interpolation collapsed to a single token. See the block comment above for why
        # each rule can only under-count.
        $script:ToStaticSentences = {
            param([string]$Raw)
            # STRING DELIMITERS first (cubic on PR S6, the over-count corners): the raw
            # token text carries its own quotes/here-string markers, and a here-string's
            # opening '@"' line or a literal that BEGINS with a separator would otherwise
            # count a token no renderer ever shows. Stripping them keeps the under-count
            # invariant strict.
            $Raw = $Raw -replace '^@["'']\r?\n', '' -replace '\r?\n["'']@$', ''
            $Raw = $Raw -replace '^["'']', '' -replace '["'']$', ''
            # Balanced $( ... ) first: a sub-expression may contain spaces (an if/else, a
            # -join, a .ToString('N2')) and counting those would OVER-count -- the one
            # thing this gate must never do.
            $sb = [System.Text.StringBuilder]::new()
            $i = 0
            while ($i -lt $Raw.Length) {
                if ($Raw[$i] -eq '$' -and ($i + 1) -lt $Raw.Length -and $Raw[$i + 1] -eq '(') {
                    $depth = 0; $j = $i + 1
                    while ($j -lt $Raw.Length) {
                        if ($Raw[$j] -eq '(') { $depth++ }
                        elseif ($Raw[$j] -eq ')') { $depth--; if ($depth -eq 0) { break } }
                        $j++
                    }
                    [void]$sb.Append('X'); $i = $j + 1; continue
                }
                [void]$sb.Append($Raw[$i]); $i++
            }
            $t = $sb.ToString()
            # Simple interpolations too. Besides being one rendered token, a sentence that
            # STARTS with one ("... capacity. $bpName includes ...") DOES split in the
            # renderer once the value expands to a capital, while a raw '$' is not [A-Z0-9]
            # -- leaving it would glue two real sentences together and report a length
            # nobody ever renders. Substituting 'X' splits there; when a value happens to
            # expand lowercase this under-counts, the direction this gate may err in.
            $t = $t -replace '\$\{[^}]+\}', 'X'
            $t = $t -replace '\$[A-Za-z_][A-Za-z0-9_]*(\.[A-Za-z_][A-Za-z0-9_]*)*', 'X'
            # cleanBody's separator rewrites -- each ATTACHES a token to its neighbour, so
            # applying them can only reduce the count.
            $t = $t -replace "\s*$([char]0x2014)\s*", ', '
            $t = $t -replace '\s*--\s*', ', '
            $t = $t -replace ';\s*', ', '
            # The tool's two reduction steps too (cubic): a literal that STARTS with a
            # separator would otherwise carry a free-standing ',' token the renderer
            # collapses away -- an over-count, however rare the shape.
            $t = $t -replace ',\s*,', ','
            $t = $t -replace '^,\s*', ''
            return @($t -csplit '(?<=[.!?])\s+(?=[A-Z0-9])')
        }

        $script:ScanStaticLiterals = {
            param([string]$Dir, [int]$Budget = 40)
            @(Get-ChildItem (Join-Path $Dir '*.ps1') | ForEach-Object {
                $file = $_; $tok = $null; $err = $null
                [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$tok, [ref]$err) | Out-Null
                foreach ($t in $tok) {
                    if ($t.Kind -notin $script:strKinds) { continue }
                    foreach ($s in (& $script:ToStaticSentences $t.Text)) {
                        $n = @($s -split '\s+' | Where-Object { $_ }).Count
                        if ($n -gt $Budget) {
                            [PSCustomObject]@{
                                File = $file.Name; Line = $t.Extent.StartLineNumber; Words = $n
                                Text = ($s -replace '\s+', ' ').Trim()
                            }
                        }
                    }
                }
            })
        }

        # -- SHRINK-ONLY ALLOWLIST ------------------------------------------------
        # Seeded from the measured state at the end of PR S6. THE CONTRACT: these
        # numbers may only ever go DOWN. Compacting a literal removes it from the scan
        # and the file's number must be lowered in the SAME PR; a file that is absent
        # must measure ZERO. Any PR that pushes a file above its number fails here.
        #
        # Per-FILE counts rather than per-literal fingerprints, deliberately: a
        # fingerprint is the first words of a sentence, so any edit to that sentence --
        # including the edit that FIXES it -- churns the list, and a churning allowlist
        # stops being read. A count cannot drift silently in the direction that matters.
        #
        # WHY THESE REMAIN: PR S6's worklist was the measured over-budget set from the
        # reference run plus the series' filed items. The entries below are literals in
        # branches that measured COMPLIANT when invoked through the scenario chain (the
        # fixture sweep), or that this PR did not reach; they are real candidates for a
        # later pass, not accepted-forever prose. The 050/080/081/105/175/190/256 counts
        # are the largest and are the natural next batch.
        #
        # KNOWN CONSERVATIVE OVER-SCOPE (cubic on PR S6, accepted): this scan counts EVERY
        # string literal in a scenario file, not only strings that become rec.Text -- a
        # long Write-Log/throw message or an unrendered template would trip the gate too.
        # That failure mode is LOUD (a named file:line finding) and its remedy is a
        # one-line allowlist entry with a comment; the alternative (tracing which literals
        # reach rec.Text) would make the gate unauditable. Today zero non-rendered
        # literals exceed the budget.
        $script:staticAllow = @{
            '050-NoActivity.ps1'            = 6
            '080-FrontlinePipeline.ps1'     = 4
            '175-PowerBIReview.ps1'         = 3
            '190-Arbitrage.ps1'             = 3
            '256-ExoOnlyDowngrade.ps1'      = 2
            '081-BusinessToFrontline.ps1'   = 2
            # 105 lowered 2 -> 1 on 2026-10-13 (the calling-plan spellings): the fallback-basis
            # proxy caveat of the shelfware card is written once, in its own literal, and shared
            # by the priced and the unpriced arm (rendered text byte-identical, pinned).
            '105-TeamsPhone.ps1'            = 1
            '130-LegacyServiceAccount.ps1'  = 2
            '185-BundleConsolidation.ps1'   = 2
            # 265 lowered 2 -> 1 in the S6 cubic round: the delimiter-strip fix removed a
            # phantom hit (the raw token's own quote characters were counted as tokens).
            '265-F3ToF1Downgrade.ps1'       = 1
            '020-SharedMailbox.ps1'         = 1
            # 030 dropped off the list in B5 (run 20260903_100239): its one residual was the
            # Teams-signal override sentence, which now lives in Helpers'
            # Get-AutomationOverrideNote (shared with 040) -- the sentence itself is unchanged
            # in length; the ratchet scans scenarios/ literals only, so this is a relocation,
            # recorded as such rather than claimed as a compaction.
            '095-Shelfware.ps1'             = 1
            # 110's single residual = the BF-030 disclosure sentence (110:241, 47 static
            # tokens) -- DELIBERATE, its shape is load-bearing (worded to fit all five
            # compliance tags, owner decision at 110:216-237). Do not "fix" it from this
            # list alone; changing it is an owner escalation per plan D9.
            '110-ComplianceGaps.ps1'        = 1
            '195-FrankensteinSuite.ps1'     = 1
            '210-ArchiveWaste.ps1'          = 1
            '225-IntuneShelfware.ps1'       = 1
            '227-IntuneEnrollmentGap.ps1'   = 1
            '232-EntraSuiteOverlap.ps1'     = 1
            '280-UsageObservations.ps1'     = 1
        }
        # RETIRED KEYS (CodeRabbit PR #248): a file that has LEFT the allowlist stays out.
        # The seeded ceiling table below still carries these names (it is the immutable
        # as-shipped state of PR S6), so without this list the retired literal and its
        # allowlist line could be put back and satisfy both the ceiling and the stale-entry
        # gate -- the deletion would be silently reversible. Re-admitting a retired key needs
        # an owner decision AND a deliberate edit of this list, never the allowlist alone.
        $script:retiredStaticAllowKeys = @(
            # 030 left in B5 (run 20260903_100239): its residual moved to Helpers.
            '030-NeverSignedIn.ps1'
        )
    }

    Context 'Leg (a) -- the Options: ( run-on is banned outright' {
        It 'GATE: scenarios/ contains no Options: ( run-on' {
            $r = & $script:toolPath2 6>$null
            $offenders = @($r.OptionsRunOns) | ForEach-Object { "$($_.File):$($_.Line)" }
            @($r.OptionsRunOns).Count | Should -Be 0 -Because "a sentence starting (a) or (1) never splits in either dashboard, so it always renders as one oversized bullet: $($offenders -join ', ')"
        }

        It 'GATE NON-VACUITY: the same scan FAILS on a synthetic scenario carrying one' {
            # Without this the gate above is indistinguishable from a scan that found
            # nothing because it looked nowhere -- the vacuous-guard class.
            $dir = Join-Path $TestDrive 'ratchet-optionsdir'
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            '$rec.Text = "Real card text. Options: (a) keep it or (b) drop it."' |
                Set-Content -LiteralPath (Join-Path $dir '900-Synthetic.ps1')
            $r = & $script:toolPath2 -ScenariosPath $dir 6>$null
            @($r.OptionsRunOns).Count | Should -Be 1 -Because 'the instrument the gate relies on must be able to report a finding'
        }
    }

    Context 'Leg (b) -- static literal sentence length, shrink-only' {
        BeforeAll {
            # THE ONE OWNER-ALLOWED SENTENCE (owner, 2026-12-19): the Defender-scoped conversion card of 030 and 040 states its two paths as ONE
            # sentence, so that the card stays within seven bullets; that sentence may pass the 40-word budget. It is taken out of the scan by its
            # own wording, one literal per file, and held to its own ceiling below. This is not an allowlist entry: the allowlist, its seeded
            # table and the retired keys are untouched, and every other literal of 030 and 040 keeps the budget of 40.
            $script:staticOwnerSentence = '*Two paths worth considering: Path A: *, Path B: *'
            $staticAll = @(& $script:ScanStaticLiterals $script:scenarioDir2 40)
            $script:staticOwnerHits = @($staticAll | Where-Object { $_.Text -clike $script:staticOwnerSentence })
            $script:staticHits = @($staticAll | Where-Object { $_.Text -cnotlike $script:staticOwnerSentence })
            $script:staticByFile = @{}
            foreach ($h in $script:staticHits) {
                if (-not $script:staticByFile.ContainsKey($h.File)) { $script:staticByFile[$h.File] = 0 }
                $script:staticByFile[$h.File]++
            }
        }

        It 'the scan actually read the real scenarios directory' {
            # Non-vacuity on the INPUT side: 66 scenario files, thousands of string tokens.
            @(Get-ChildItem (Join-Path $script:scenarioDir2 '*.ps1')).Count |
                Should -BeGreaterThan 60 -Because 'a mistyped path must not read as "nothing over budget"'
        }

        It 'GATE: no scenario file exceeds its seeded static-literal ceiling' {
            $over = @()
            foreach ($f in $script:staticByFile.Keys) {
                $allowed = if ($script:staticAllow.ContainsKey($f)) { $script:staticAllow[$f] } else { 0 }
                if ($script:staticByFile[$f] -gt $allowed) {
                    $worst = @($script:staticHits | Where-Object { $_.File -eq $f } | Sort-Object Words -Descending)[0]
                    $over += "$f has $($script:staticByFile[$f]) (ceiling $allowed); worst is line $($worst.Line) at $($worst.Words) static tokens"
                }
            }
            $over -join ' | ' | Should -BeNullOrEmpty -Because 'a scenario string literal grew a sentence past 40 tokens; split it, or -- only with a measured reason -- raise nothing and lower something'
        }

        It 'GATE: the owner-allowed sentence is the two-paths sentence of 030 and 040, once in each, and within its own ceiling' {
            # Non-vacuity and bound of the exception above: it takes exactly two literals out of the scan, one per file, and a third literal, another
            # file or a longer sentence fails here. CEILING is the static count of the sentence as written; the rendered bullet has its own ceiling
            # in tests/CardWordingRender.Tests.ps1.
            @($script:staticOwnerHits | ForEach-Object { $_.File } | Sort-Object) | Should -Be @('030-NeverSignedIn.ps1', '040-Dormant.ps1')
            foreach ($h in $script:staticOwnerHits) { $h.Words | Should -BeLessOrEqual 42 -Because "$($h.File) line $($h.Line): $($h.Words) static tokens: $($h.Text)" }
        }

        It 'GATE: the allowlist may only SHRINK -- every entry still names a real residual' {
            # The other half of a shrink-only contract. An entry whose file has since been
            # compacted below its number must be LOWERED, not left as unused headroom that
            # silently re-admits a regression later.
            $stale = @()
            foreach ($f in $script:staticAllow.Keys) {
                $actual = if ($script:staticByFile.ContainsKey($f)) { $script:staticByFile[$f] } else { 0 }
                if ($actual -lt $script:staticAllow[$f]) {
                    $stale += "$f is allowed $($script:staticAllow[$f]) but now measures $actual -- lower the number"
                }
            }
            $stale -join ' | ' | Should -BeNullOrEmpty -Because 'unused headroom in a shrink-only allowlist is a regression waiting to happen'
        }

        It 'the allowlist can only shrink WITHIN its seeded ceilings -- keys and values are bounded above' {
            # Reworked from an exact-sum pin (cubic P3 on PR S6): pinning the sum at its
            # seeded value made a LEGITIMATE shrink fail its own contract -- lowering a
            # number changed the sum and required editing the magic constant in the same
            # breath. The seeded table below is the AS-SHIPPED state of PR S6 and is the
            # ceiling forever: live entries must be a SUBSET of these keys (a new file can
            # never join the allowlist) and each live value must be <= its seeded value
            # (numbers only go down). Shrinks now pass without touching this table; growth
            # in any direction still fails loudly.
            $seeded = @{
                '050-NoActivity.ps1' = 6; '080-FrontlinePipeline.ps1' = 4; '175-PowerBIReview.ps1' = 3
                '190-Arbitrage.ps1' = 3; '256-ExoOnlyDowngrade.ps1' = 3; '081-BusinessToFrontline.ps1' = 2
                '105-TeamsPhone.ps1' = 2; '130-LegacyServiceAccount.ps1' = 2; '185-BundleConsolidation.ps1' = 2
                '265-F3ToF1Downgrade.ps1' = 2; '020-SharedMailbox.ps1' = 1; '030-NeverSignedIn.ps1' = 1
                '095-Shelfware.ps1' = 1; '110-ComplianceGaps.ps1' = 1; '195-FrankensteinSuite.ps1' = 1
                '210-ArchiveWaste.ps1' = 1; '225-IntuneShelfware.ps1' = 1; '227-IntuneEnrollmentGap.ps1' = 1
                '232-EntraSuiteOverlap.ps1' = 1; '280-UsageObservations.ps1' = 1
            }
            foreach ($k in $script:staticAllow.Keys) {
                $seeded.ContainsKey($k) | Should -BeTrue -Because "'$k' is not in PR S6's seeded allowlist -- new files never join it; split the literal instead"
                $script:staticAllow[$k] | Should -BeLessOrEqual $seeded[$k] -Because "'$k' may only shrink below its seeded ceiling of $($seeded[$k])"
            }
        }

        It 'GATE: a retired allowlist key never returns -- the seeded ceiling alone would let it back in' {
            # MUTATION: re-add '030-NeverSignedIn.ps1' = 1 to $staticAllow together with a
            # 41-token literal in scenarios/030 -- the ceiling gate and the stale-entry gate
            # both pass (the seeded table still names the key at 1), and ONLY this assertion
            # reds. Proven on a mirror copy at the time of writing.
            @($script:retiredStaticAllowKeys).Count | Should -BeGreaterThan 0 -Because 'an empty retired list guards nothing'
            foreach ($k in $script:retiredStaticAllowKeys) {
                $script:staticAllow.ContainsKey($k) | Should -BeFalse -Because "'$k' was retired from the allowlist; re-admitting it needs an owner decision and an edit of `$retiredStaticAllowKeys, not a new allowlist line"
            }
        }

        It 'GATE NON-VACUITY: the scanner FAILS a synthetic 41-token literal and PASSES a 40-token one' {
            $dir = Join-Path $TestDrive 'ratchet-staticdir'
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            $w41 = ('word ' * 40).Trim() + ' end.'   # 41 tokens
            $w40 = ('word ' * 39).Trim() + ' end.'   # 40 tokens
            "`$rec.Text = `"$w41`"" | Set-Content -LiteralPath (Join-Path $dir '901-Over.ps1')
            "`$rec.Text = `"$w40`"" | Set-Content -LiteralPath (Join-Path $dir '902-At.ps1')
            $hits = & $script:ScanStaticLiterals $dir 40
            @($hits | Where-Object { $_.File -eq '901-Over.ps1' }).Count | Should -Be 1
            @($hits | Where-Object { $_.File -eq '902-At.ps1' }).Count  | Should -Be 0 -Because '40 tokens is the budget, not one past it'
        }

        It 'CONSERVATISM: an interpolation counts as ONE token, however wide its expression' {
            # The property that makes a finding always real. A 30-word sentence carrying a
            # sub-expression full of spaces must not be reported as over budget.
            $dir = Join-Path $TestDrive 'ratchet-interpdir'
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            $wide = '$(if ($x -gt 0) { "a b c d e f g h i j k l m n o p q r s t" } else { "z" })'
            $line = '$rec.Text = "' + ('word ' * 30).Trim() + " $wide" + ' end."'
            $line | Set-Content -LiteralPath (Join-Path $dir '903-Interp.ps1')
            @(& $script:ScanStaticLiterals $dir 40).Count | Should -Be 0 -Because 'the sub-expression renders as one token, so counting its spaces would be a false positive'
        }

        It 'CONSERVATISM: comments can never report a finding (string tokens only)' {
            $dir = Join-Path $TestDrive 'ratchet-commentdir'
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            $long = ('word ' * 60).Trim() + ' end.'
            @"
# $long
`$x = 1  # $long
<#
   $long
#>
`$y = 2
"@ | Set-Content -LiteralPath (Join-Path $dir '904-Comments.ps1')
            @(& $script:ScanStaticLiterals $dir 40).Count | Should -Be 0
        }
    }

    Context 'Leg (c) -- where the rendered-text ceilings live' {
        It 'the compacted-card ceilings are the fixture pins in Scenarios.Tests.ps1, and they exist' {
            # Leg (b) cannot see a sentence built by concatenating several literals; the
            # S2-S6 Describes measure the FIXTURE-INVOKED rec.Text, which can. This test
            # pins that those Describes are present, so the two halves of the ratchet
            # cannot be separated by a refactor that quietly deletes one of them.
            $src = Get-Content (Join-Path $PSScriptRoot 'Scenarios.Tests.ps1') -Raw
            foreach ($d in @('Task S2', 'Task S3', 'Task S4', 'Task S5', 'Task S6')) {
                $src | Should -Match ([regex]::Escape("Describe '$d")) -Because "$d's fixture pins are the rendered-text half of the ratchet"
            }
            # And that they really do assert a word budget rather than only facts.
            ([regex]::Matches($src, 'MaxBodyWords \| Should -BeLessOrEqual 40')).Count |
                Should -BeGreaterThan 10 -Because 'the rendered-text ceiling is asserted per compacted card, not once'
        }
    }
}
