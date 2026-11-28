#Requires -Version 7.0
<#
.SYNOPSIS
    Assessment-text measurement harness (Task 0 of the assessment-text plan).
    Measures, never fails: the CI budget ratchet is a later task (Task 8).
.DESCRIPTION
    Two independent measurements, both read-only:

    1. SOURCE SCAN -- every `Options:\s*\(` run-on left in scenarios/*.ps1. These are
       single sentences the dashboards' splitter cannot break (a sentence starting `(a)`
       or `(1)` never splits), so they render as one oversized bullet.

    2. CSV WALK (optional, -CsvPath) -- walks a real LicenseOptimization CSV's
       `Assessment` column: segments split on ' | ' (1:1 with `All Tags` on ';'), each
       segment split into sentences with the DASHBOARDS' OWN boundary rule, then flagged
       when the segment exceeds the sentence budget or any non-callout sentence exceeds
       the word budget. A "word" is one whitespace-delimited token (a euro interpolation
       like `(EUR X.XX/mo)` counts as one token) -- the plan's locked definition.

    The dashboards split prose on `([.!?])\s+(?=[A-Z0-9])` (M365-Heatmap.ps1 /
    M365-RemediationPlan.ps1). PowerShell's -split would interleave a capture group into
    the results, so this script uses the lookbehind form `(?<=[.!?])\s+(?=[A-Z0-9])` --
    identical boundaries, no interleaving -- applied with -csplit, because the JS regex
    is case-SENSITIVE and PowerShell's default is not (a lowercase-initial follow-on
    glues onto the previous bullet in the renderer, and must here too).

    Callout sentences are exempt from the word budget: formatRecBody ejects them into
    styled blocks, and the plan budgets them separately (count, not length, at this
    stage). The callout test is the renderers' own: \b(NOTE|SECURITY|CAUTION|IMPORTANT):
    with the colon, case-insensitive -- keyword-only prose like "Important guidance" is
    NOT a callout and counts toward the word budget.
.OUTPUTS
    A hashtable: OptionsRunOns (source hits), LongSegments (flagged CSV segments),
    ByTag (per-tag aggregation of LongSegments), Summary (counts). The human-readable
    table prints to the host; the object is for tests and for re-deriving the plan's
    "Still long today" inventory.
.EXAMPLE
    ./tools/Measure-AssessmentText.ps1
    ./tools/Measure-AssessmentText.ps1 -CsvPath output/M365_LicenseOptimization_20260814_230638.csv
#>
[CmdletBinding()]
param(
    [string]$ScenariosPath = (Join-Path $PSScriptRoot '..\scenarios'),
    [string]$CsvPath,
    [int]$SentenceBudget = 7,
    [int]$WordBudget = 40
)

Set-StrictMode -Version Latest

# The dashboards' sentence boundary, in non-interleaving lookbehind form (see .DESCRIPTION).
# CASE-SENSITIVITY IS LOAD-BEARING (cubic PR #193): the JS splitter has no /i flag, so a
# lowercase-initial follow-on GLUES onto the previous bullet (the PR #107 class) -- but
# PowerShell regex is case-INSENSITIVE by default and would split there, under-counting
# merged sentence lengths vs what the dashboard actually renders. Every use below is
# -csplit / -cmatch to mirror the renderer exactly.
$splitter = '(?<=[.!?])\s+(?=[A-Z0-9])'
# The renderers' own isCallout (in M365-Heatmap.ps1): \b-anchored WITH the colon, /i --
# a keyword-only lead like "Important guidance" is NOT a callout and must count toward
# the word budget; the /i means plain -match (case-insensitive) is the faithful mirror.
$calloutLead = '\b(NOTE|SECURITY|CAUTION|IMPORTANT):'
# The renderers' extractAmount (in M365-Heatmap.ps1), mirrored verbatim: a trailing
# money sentence is STRIPPED into a chip before formatRecBody ever sees the text, so
# counting it as a rendered bullet over-counts (cubic PR #193 round 2). Same order, first
# match wins, case-insensitive like the /i; euro via char code (ASCII-only source rule).
# SIX patterns since v0.9.159 -- the sixth is the "Potential annual savings:" label 16 sites across 15
# right-sizing scenarios share. Conditional labels (words between the keyword and the
# colon) still match nothing, by design.
$eur = [char]0x20AC
$amountPatterns = @(
    "\.\s*((?:Potential |Estimated )?(?:savings|cost|waste):\s*$eur(?:[\d.,]|[\u00A0\u202F\u2019\u0027\u060C\u066B\u066C\u2E41](?=\d))+/mo\s*\($eur(?:[\d.,]|[\u00A0\u202F\u2019\u0027\u060C\u066B\u066C\u2E41](?=\d))+/yr\))\.?$"
    "\.\s*(Annual (?:waste|cost|overlap cost|savings|compliance cost|licensing cost):\s*$eur(?:[\d.,]|[\u00A0\u202F\u2019\u0027\u060C\u066B\u066C\u2E41](?=\d))+(?:/yr)?)\.?$"
    "\.\s*(Saves?\s*$eur(?:[\d.,]|[\u00A0\u202F\u2019\u0027\u060C\u066B\u066C\u2E41](?=\d))+/mo\s*\($eur(?:[\d.,]|[\u00A0\u202F\u2019\u0027\u060C\u066B\u066C\u2E41](?=\d))+/yr\))\.?$"
    "\.\s*(Estimated compliance cost:\s*$eur(?:[\d.,]|[\u00A0\u202F\u2019\u0027\u060C\u066B\u066C\u2E41](?=\d))+(?:/yr)?)\.?$"
    "\.\s*((?:Annual |Estimated )?(?:cost|savings):\s*$eur(?:[\d.,]|[\u00A0\u202F\u2019\u0027\u060C\u066B\u066C\u2E41](?=\d))+(?:/yr)?)\.?$"
    "\.\s*(Potential annual savings:\s*$eur(?:[\d.,]|[\u00A0\u202F\u2019\u0027\u060C\u066B\u066C\u2E41](?=\d))*\d(?:/yr)?)\.?$"
)

function Get-TokenCount {
    param([string]$Sentence)
    return @($Sentence -split '\s+' | Where-Object { $_ }).Count
}

# -- 1. Source scan: Options run-ons the splitter cannot break --
# TOKENIZER, not line grep (cubic PR #193 round 3): only STRING tokens can reach
# rec.Text, so scanning them excludes every comment class at once -- line comments,
# INLINE trailing comments, and <# block #> comments (two scenarios carry the pattern
# only in comments DESCRIBING the July PR C reshape, and listing those would misdirect
# the Task 2 worklist at exactly the files already fixed).
$stringKinds = @(
    [System.Management.Automation.Language.TokenKind]::StringLiteral
    [System.Management.Automation.Language.TokenKind]::StringExpandable
    [System.Management.Automation.Language.TokenKind]::HereStringLiteral
    [System.Management.Automation.Language.TokenKind]::HereStringExpandable
)
$optionsRunOns = @(Get-ChildItem (Join-Path $ScenariosPath '*.ps1') | ForEach-Object {
    $file = $_
    $fileTokens = $null; $parseErrors = $null
    [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$fileTokens, [ref]$parseErrors) | Out-Null
    foreach ($t in $fileTokens) {
        if ($t.Kind -in $stringKinds -and $t.Text -match 'Options:\s*\(') {
            $flat = ($t.Text -replace '\s+', ' ').Trim()
            [PSCustomObject]@{
                File    = $file.Name
                Line    = $t.Extent.StartLineNumber
                Preview = $flat.Substring(0, [Math]::Min(100, $flat.Length))
            }
        }
    }
})

# -- 2. CSV walk: over-budget rendered segments --
$longSegments = [System.Collections.Generic.List[object]]::new()
$rowsWalked = 0
$segmentsWalked = 0
if ($CsvPath) {
    if (-not (Test-Path -LiteralPath $CsvPath)) { throw "CSV not found: $CsvPath" }
    foreach ($row in (Import-Csv -LiteralPath $CsvPath)) {
        $assessment = if ($row.PSObject.Properties['Assessment']) { [string]$row.Assessment } else { '' }
        if ([string]::IsNullOrWhiteSpace($assessment)) { continue }
        $rowsWalked++
        # Outer @() is load-bearing: an if EXPRESSION streams its output, so a
        # single-tag row would otherwise unwrap to a scalar string and .Count throws
        # under StrictMode 2.
        $tags = @(if ($row.PSObject.Properties['All Tags']) { [string]$row.'All Tags' -split ';' | ForEach-Object { $_.Trim() } })
        $segments = @($assessment -split ' \| ')
        for ($i = 0; $i -lt $segments.Count; $i++) {
            $segmentsWalked++
            $seg = $segments[$i]
            $tag = if ($i -lt $tags.Count -and $tags[$i]) { $tags[$i] } else { '(untagged)' }
            # formatRec's secondary COPILOT_ACTIVE skip, mirrored exactly (the CLAUDE.md
            # PR #134 contract: `tag === 'COPILOT_ACTIVE' && i > 0 && parts.length > 1`) --
            # the dashboard never renders these segments on assessment cards, so measuring
            # them reports false over-budget findings (cubic PR #193 round 2).
            if ($tag -eq 'COPILOT_ACTIVE' -and $i -gt 0 -and $segments.Count -gt 1) { continue }
            # cleanBody mirror, FIRST -- the renderer's order is cleanBody -> extractAmount
            # -> split (M365-Heatmap.ps1's formatRec). Each " -- " separator and semicolon
            # becomes an attached comma, so the RENDERED text is one token lighter per
            # separator than the raw CSV; counting raw tokens overstates (cubic PR #193
            # round 3). Em-dash via char code (ASCII-only source rule).
            $seg = $seg.Trim()
            $seg = $seg -replace "\s*$([char]0x2014)\s*", ', '
            $seg = $seg -replace '\s*--\s*', ', '
            $seg = $seg -replace ';\s*', ', '
            $seg = $seg -replace ',\s*,', ','
            $seg = $seg -replace '^,\s*', ''
            # extractAmount mirror: strip the chipped trailing money sentence the way the
            # renderer does (replace with '.', collapse the doubled period) BEFORE
            # splitting -- it renders as a badge, not a bullet.
            foreach ($rx in $amountPatterns) {
                if ($seg -match $rx) {
                    $seg = (($seg -replace $rx, '.') -replace '\.\s*\.$', '.').Trim()
                    break
                }
            }
            $sentences = @($seg -csplit $splitter)
            $nonCallout = @($sentences | Where-Object { $_ -notmatch $calloutLead })
            $wordCounts = @($nonCallout | ForEach-Object { Get-TokenCount $_ })
            $overWord = @($wordCounts | Where-Object { $_ -gt $WordBudget })
            if ($sentences.Count -gt $SentenceBudget -or $overWord.Count -gt 0) {
                $longest = if ($wordCounts.Count -gt 0) { ($wordCounts | Measure-Object -Maximum).Maximum } else { 0 }
                [void]$longSegments.Add([PSCustomObject]@{
                    UPN               = if ($row.PSObject.Properties['User Principal Name']) { [string]$row.'User Principal Name' } else { '' }
                    Tag               = $tag
                    Sentences         = $sentences.Count
                    OverWordSentences = $overWord.Count
                    LongestWords      = $longest
                    Preview           = $seg.Substring(0, [Math]::Min(120, $seg.Length))
                })
            }
        }
    }
}

$byTag = @($longSegments | Group-Object Tag | Sort-Object Count -Descending | ForEach-Object {
    [PSCustomObject]@{
        Tag          = $_.Name
        Segments     = $_.Count
        MaxSentences = (@($_.Group.Sentences) | Measure-Object -Maximum).Maximum
        MaxWords     = (@($_.Group.LongestWords) | Measure-Object -Maximum).Maximum
    }
})

$summary = [PSCustomObject]@{
    OptionsRunOnCount = $optionsRunOns.Count
    RowsWalked        = $rowsWalked
    SegmentsWalked    = $segmentsWalked
    LongSegmentCount  = $longSegments.Count
    TagsAffected      = $byTag.Count
    SentenceBudget    = $SentenceBudget
    WordBudget        = $WordBudget
}

Write-Host "`n== Assessment-text measurement ==" -ForegroundColor Cyan
Write-Host ("Options run-ons in scenarios/: {0}" -f $summary.OptionsRunOnCount)
if ($optionsRunOns.Count -gt 0) { $optionsRunOns | Format-Table File, Line -AutoSize | Out-String | Write-Host }
if ($CsvPath) {
    Write-Host ("CSV: {0} rows with assessments, {1} segments, {2} over budget (>{3} sentences or a non-callout sentence >{4} words) across {5} tag(s)" -f `
        $summary.RowsWalked, $summary.SegmentsWalked, $summary.LongSegmentCount, $SentenceBudget, $WordBudget, $summary.TagsAffected)
    if ($byTag.Count -gt 0) { $byTag | Format-Table -AutoSize | Out-String | Write-Host }
}

return @{
    OptionsRunOns = $optionsRunOns
    LongSegments  = @($longSegments)
    ByTag         = $byTag
    Summary       = $summary
}
