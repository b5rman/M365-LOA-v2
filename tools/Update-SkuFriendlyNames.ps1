#Requires -Version 7.0
<#
.SYNOPSIS
    Add the product names Microsoft publishes for licence part numbers that the catalogue does not know yet.
.DESCRIPTION
    Reads Microsoft's "Product names and service plan identifiers for licensing" CSV (one row per
    service plan, so a String_Id repeats) and compares it with the skuFriendlyNames block of
    M365SkuData.json. The tool only ever ADDS entries:

      - an existing entry is never renamed, even when the CSV name differs (the CSV lags Learn and
        the catalogue, so a difference is reported for a human to look at, nothing more);
      - an entry is never removed (catalogue keys absent from the CSV are listed and kept);
      - no other top-level key of the file is touched (suiteIncludes, planCapabilities, ... are
        hand-curated).

    Ids and names are normalised before they are compared or written: NO-BREAK SPACE becomes a
    plain space, U+200B and U+FEFF are removed, the result is trimmed. A CSV id that is not an exact
    (case-insensitive) match but whose FOLD KEY equals the fold key of a catalogue key (all whitespace
    removed, trailing underscores removed, lower-cased) is a near-duplicate typo: it is reported and
    NOT added. A String_Id carrying more than one display name is reported; an addition takes the first
    name in file order.

    Additions are written textually into the skuFriendlyNames block, so everything else in the file is
    byte-identical. The file's own line ending is kept. A sorted block (ordinal, case-insensitive)
    receives each new key at its sorted position; any other block receives them before its closing
    brace. New keys and names are JSON-escaped, every character above U+007E as a \uXXXX escape.

    With -Apply the result is verified twice (on the candidate text before anything is written, then on
    the file read back from disk). Every pre-existing entry must be unchanged, every other top-level
    key must serialise identically, every added key must be present with its name, and the only textual
    difference may be the inserted lines plus at most one comma fix. A failed check restores the original
    bytes and throws.

    The _meta string is left alone on purpose: the owner updates it.
.PARAMETER CsvPath
    Microsoft's CSV (untrusted input, read only). Needs the columns String_Id and Product_Display_Name.
.PARAMETER SkuDataPath
    The catalogue to compare with and, with -Apply, to extend. Defaults to M365SkuData.json in the repo root.
.PARAMETER Apply
    Write the additions. Without it the tool reports and writes nothing.
.PARAMETER ReportPath
    Optional. Write the report as Markdown to this file (the directory must exist).
.OUTPUTS
    PSCustomObject: Added (Sku, Name), NearDuplicates (CsvId, CatalogueKey), NameDifferences (Sku,
    Catalogue, Csv), MultiNameIds (Sku, Names), CatalogueOnly (string[]), Applied (bool; true only when
    the file was written), plus CsvRowCount and CsvIdCount.
.EXAMPLE
    pwsh -NoProfile -File ./tools/Update-SkuFriendlyNames.ps1 -CsvPath ./licensing.csv -ReportPath ./refresh.md
.EXAMPLE
    pwsh -NoProfile -File ./tools/Update-SkuFriendlyNames.ps1 -CsvPath ./licensing.csv -Apply
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$CsvPath,
    [string]$SkuDataPath = (Join-Path (Split-Path -Parent $PSScriptRoot) 'M365SkuData.json'),
    [switch]$Apply,
    [string]$ReportPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:Utf8Strict = [Text.UTF8Encoding]::new($false, $true)
$script:NoBreakSpace = [char]0x00A0
$script:ZeroWidthSpace = [char]0x200B
$script:ByteOrderMark = [char]0xFEFF
$script:Backslash = [char]0x5C
$script:BlockName = 'skuFriendlyNames'
# One entry per line: indent, "key": "value", optional comma, optional trailing blanks, optional line end.
$script:EntryPattern = [regex]::new(
    '\A(?<body>[ \t]*"(?<key>(?:[^"\\\r\n]|\\.)*)"[ \t]*:[ \t]*"(?<value>(?:[^"\\\r\n]|\\.)*)")(?<comma>,?)(?<trail>[ \t]*)(?<eol>\r?\n)?\z')
$script:ClosePattern = [regex]::new('\A[ \t]*\},?[ \t]*\r?\n?\z')
$script:OpenPattern = [regex]::new('(?m)^(?<indent>[ \t]*)"skuFriendlyNames"[ \t]*:[ \t]*\{[ \t]*(?:\r\n|\n)')

function ConvertTo-CleanText {
    # NO-BREAK SPACE -> space, zero-width space / BOM removed, trimmed. Null and empty read as ''.
    param([AllowNull()][AllowEmptyString()][string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    $clean = $Text.Replace($script:NoBreakSpace, [char]' ').Replace([string]$script:ZeroWidthSpace, '').Replace([string]$script:ByteOrderMark, '')
    return $clean.Trim()
}

function Get-FoldKey {
    # All whitespace removed, trailing underscores removed, lower-cased. Catches typo'd twins of a real id.
    param([Parameter(Mandatory)][string]$Id)
    return (($Id -replace '\s+', '').TrimEnd('_')).ToLowerInvariant()
}

function ConvertTo-JsonStringLiteral {
    # Quoted JSON string; backslash, quote, control characters and anything above U+007E are escaped.
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Text)
    $builder = [Text.StringBuilder]::new($Text.Length + 2)
    [void]$builder.Append('"')
    foreach ($char in $Text.ToCharArray()) {
        $code = [int]$char
        if ($code -eq 0x5C) { [void]$builder.Append($script:Backslash).Append($script:Backslash) }
        elseif ($code -eq 0x22) { [void]$builder.Append($script:Backslash).Append('"') }
        elseif ($code -eq 0x08) { [void]$builder.Append($script:Backslash).Append('b') }
        elseif ($code -eq 0x09) { [void]$builder.Append($script:Backslash).Append('t') }
        elseif ($code -eq 0x0A) { [void]$builder.Append($script:Backslash).Append('n') }
        elseif ($code -eq 0x0C) { [void]$builder.Append($script:Backslash).Append('f') }
        elseif ($code -eq 0x0D) { [void]$builder.Append($script:Backslash).Append('r') }
        elseif ($code -lt 0x20 -or $code -gt 0x7E) { [void]$builder.Append($script:Backslash).Append('u').Append($code.ToString('X4')) }
        else { [void]$builder.Append($char) }
    }
    [void]$builder.Append('"')
    return $builder.ToString()
}

function ConvertFrom-JsonStringBody {
    # Decode the inside of a JSON string literal (no surrounding quotes). Own decoder: ConvertFrom-Json would turn a date-like string into a DateTime.
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Raw)
    if (-not $Raw.Contains($script:Backslash)) { return $Raw }
    $simple = @{ 'b' = "`b"; 'f' = "`f"; 'n' = "`n"; 'r' = "`r"; 't' = "`t"; '"' = '"'; '/' = '/' }
    $simple[[string]$script:Backslash] = [string]$script:Backslash
    return [regex]::Replace($Raw, '\\(?:u(?<hex>[0-9a-fA-F]{4})|(?<char>.))', {
            param($match)
            if ($match.Groups['hex'].Success) { return [string][char][Convert]::ToInt32($match.Groups['hex'].Value, 16) }
            $escaped = $match.Groups['char'].Value
            if (-not $simple.ContainsKey($escaped)) { throw "Unsupported JSON escape '\$escaped'." }
            return $simple[$escaped]
        })
}

function Read-CsvGroup {
    # CSV -> ordered groups: normalised id (first spelling wins, case-insensitive) with its distinct names in file order.
    param([Parameter(Mandatory)][string]$Path)
    $text = [IO.File]::ReadAllText($Path, $script:Utf8Strict)
    if ([string]::IsNullOrWhiteSpace($text)) { throw "The CSV is empty: $Path" }
    $headerLine = ($text -split '\r?\n', 2)[0]
    $columns = @($headerLine.TrimStart($script:ByteOrderMark) -split ',' | ForEach-Object { $_.Trim().Trim('"') })
    foreach ($required in @('String_Id', 'Product_Display_Name')) {
        if ($columns -notcontains $required) {
            throw "The CSV header has no '$required' column (found: $($columns -join ', ')). Is this Microsoft's 'Product names and service plan identifiers for licensing' file?"
        }
    }
    $rows = @($text | ConvertFrom-Csv)
    $index = [Collections.Generic.Dictionary[string, object]]::new([StringComparer]::OrdinalIgnoreCase)
    $groups = [Collections.Generic.List[object]]::new()
    foreach ($row in $rows) {
        $id = ConvertTo-CleanText $row.String_Id
        if ($id -eq '') { continue }
        $name = ConvertTo-CleanText $row.Product_Display_Name
        $group = $null
        if (-not $index.TryGetValue($id, [ref]$group)) {
            $group = [pscustomobject]@{ Id = $id; Names = [Collections.Generic.List[string]]::new() }
            $index[$id] = $group
            $groups.Add($group)
        }
        if ($name -ne '' -and -not $group.Names.Contains($name)) { $group.Names.Add($name) }
    }
    return [pscustomobject]@{ RowCount = $rows.Count; Groups = $groups }
}

function Read-FriendlyNameBlock {
    # Locate the skuFriendlyNames block in the raw text and split its entry lines. Throws on any layout it does not understand.
    param([Parameter(Mandatory)][string]$Text)
    $open = $script:OpenPattern.Match($Text)
    if (-not $open.Success) { throw "Cannot find a '$($script:BlockName)' block that opens on its own line." }
    $entriesStart = $open.Index + $open.Length
    $lines = [Collections.Generic.List[object]]::new()
    $cursor = $entriesStart
    $closeStart = -1
    while ($cursor -lt $Text.Length) {
        $newline = $Text.IndexOf("`n", $cursor)
        $end = if ($newline -ge 0) { $newline + 1 } else { $Text.Length }
        $raw = $Text.Substring($cursor, $end - $cursor)
        if ($script:ClosePattern.IsMatch($raw)) { $closeStart = $cursor; break }
        $match = $script:EntryPattern.Match($raw)
        if (-not $match.Success) { throw "Unsupported $($script:BlockName) layout at offset ${cursor}: every entry must be a single '`"KEY`": `"NAME`"' line." }
        $lines.Add([pscustomobject]@{
                Key = ConvertFrom-JsonStringBody $match.Groups['key'].Value
                Name = ConvertFrom-JsonStringBody $match.Groups['value'].Value
                Body = $match.Groups['body'].Value
                HasComma = ($match.Groups['comma'].Value -eq ',')
                Trail = $match.Groups['trail'].Value
                Eol = $match.Groups['eol'].Value
            })
        $cursor = $end
    }
    if ($closeStart -lt 0) { throw "The $($script:BlockName) block has no closing brace on its own line." }
    return [pscustomobject]@{
        EntriesStart = $entriesStart
        CloseStart = $closeStart
        OpenIndent = $open.Groups['indent'].Value
        Lines = $lines
    }
}

function Test-KeysSorted {
    param([Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Lines)
    for ($i = 1; $i -lt $Lines.Count; $i++) {
        if ([string]::Compare($Lines[$i - 1].Key, $Lines[$i].Key, [StringComparison]::OrdinalIgnoreCase) -gt 0) { return $false }
    }
    return $true
}

function Merge-FriendlyNameBlock {
    # Returns the new file text: existing lines verbatim, new lines inserted, commas fixed.
    param(
        [Parameter(Mandatory)][string]$Text,
        [Parameter(Mandatory)][object]$Block,
        [Parameter(Mandatory)][object[]]$Added
    )
    $eol = if ($Text.Contains("`r`n")) { "`r`n" } else { "`n" }
    $existing = @($Block.Lines)
    $indent = if ($existing.Count -gt 0) { [regex]::Match($existing[-1].Body, '\A[ \t]*').Value } else { $Block.OpenIndent + '  ' }
    $isSorted = Test-KeysSorted -Lines $existing
    $merged = [Collections.Generic.List[object]]::new()
    $merged.AddRange([object[]]$existing)
    $newLines = [object[]]@(foreach ($item in $Added) {
            [pscustomobject]@{
                Key = $item.Sku
                Name = $item.Name
                Body = $indent + (ConvertTo-JsonStringLiteral $item.Sku) + ': ' + (ConvertTo-JsonStringLiteral $item.Name)
                HasComma = $true
                Trail = ''
                Eol = $eol
            }
        })
    if ($isSorted) {
        # Array.Sort with the ordinal ignore-case comparer; Sort-Object would compare by culture.
        $sortKeys = [string[]]@($newLines | ForEach-Object { $_.Key })
        [Array]::Sort($sortKeys, $newLines, [StringComparer]::OrdinalIgnoreCase)
        foreach ($line in $newLines) {
            $position = $merged.Count
            for ($i = 0; $i -lt $merged.Count; $i++) {
                if ([string]::Compare($merged[$i].Key, $line.Key, [StringComparison]::OrdinalIgnoreCase) -gt 0) { $position = $i; break }
            }
            $merged.Insert($position, $line)
        }
    } else {
        $merged.AddRange($newLines)
    }
    $region = [Text.StringBuilder]::new()
    for ($i = 0; $i -lt $merged.Count; $i++) {
        $line = $merged[$i]
        $comma = if ($i -lt $merged.Count - 1) { ',' } else { '' }
        [void]$region.Append($line.Body).Append($comma).Append($line.Trail).Append($line.Eol)
    }
    return $Text.Substring(0, $Block.EntriesStart) + $region.ToString() + $Text.Substring($Block.CloseStart)
}

function Split-LineKeepingEnding {
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Text)
    return [regex]::Split($Text, '(?<=\n)') | Where-Object { $_ -ne '' }
}

function ConvertTo-NameMap {
    # Key -> name, ordinal and case-sensitive, from a block read by Read-FriendlyNameBlock. A repeated key throws.
    param([Parameter(Mandatory)][object]$Block)
    $map = [Collections.Generic.Dictionary[string, string]]::new([StringComparer]::Ordinal)
    foreach ($line in $Block.Lines) { $map.Add($line.Key, $line.Name) }
    return $map
}

function Test-CatalogueEdit {
    # Returns the list of problems found comparing OldText with NewText; empty means the edit is exactly the intended one.
    param(
        [Parameter(Mandatory)][string]$OldText,
        [Parameter(Mandatory)][string]$NewText,
        [Parameter(Mandatory)][object[]]$Added
    )
    $problems = [Collections.Generic.List[string]]::new()
    try {
        $old = $OldText.TrimStart($script:ByteOrderMark) | ConvertFrom-Json -AsHashtable
        $new = $NewText.TrimStart($script:ByteOrderMark) | ConvertFrom-Json -AsHashtable
    } catch {
        $problems.Add("the edited text does not parse as JSON: $($_.Exception.Message)")
        return $problems.ToArray()
    }
    # Entries are compared as the block's own decoded text, not as ConvertFrom-Json values: the parser turns a date-like string into a DateTime.
    try {
        $oldNames = ConvertTo-NameMap (Read-FriendlyNameBlock -Text $OldText)
        $newNames = ConvertTo-NameMap (Read-FriendlyNameBlock -Text $NewText)
    } catch {
        $problems.Add("the $($script:BlockName) block cannot be read back: $($_.Exception.Message)")
        return $problems.ToArray()
    }
    foreach ($key in $oldNames.Keys) {
        if (-not $newNames.ContainsKey($key)) { $problems.Add("existing entry '$key' disappeared") }
        elseif (-not ($newNames[$key] -ceq $oldNames[$key])) { $problems.Add("existing entry '$key' changed") }
    }
    foreach ($item in $Added) {
        if (-not $newNames.ContainsKey($item.Sku)) { $problems.Add("added entry '$($item.Sku)' is missing") }
        elseif (-not ($newNames[$item.Sku] -ceq $item.Name)) { $problems.Add("added entry '$($item.Sku)' has the wrong name") }
    }
    if ($newNames.Count -ne $oldNames.Count + $Added.Count) {
        $problems.Add("the block holds $($newNames.Count) entries, expected $($oldNames.Count + $Added.Count)")
    }
    if ($new[$script:BlockName].Count -ne $newNames.Count) {
        $problems.Add("the JSON parser sees $($new[$script:BlockName].Count) entries in the block, the text holds $($newNames.Count)")
    }
    if ((@($old.Keys) -join '|') -cne (@($new.Keys) -join '|')) { $problems.Add('the top-level keys changed') }
    foreach ($key in $old.Keys) {
        if ($key -ceq $script:BlockName -or -not $new.Contains($key)) { continue }
        $before = $old[$key] | ConvertTo-Json -Depth 20 -Compress
        $after = $new[$key] | ConvertTo-Json -Depth 20 -Compress
        if ($before -cne $after) { $problems.Add("top-level key '$key' changed") }
    }
    $expectedNew = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($item in $Added) { [void]$expectedNew.Add($item.Sku) }
    $oldLines = @(Split-LineKeepingEnding $OldText)
    $newLines = @(Split-LineKeepingEnding $NewText)
    $i = 0
    $commaFixes = 0
    $inserted = 0
    for ($j = 0; $j -lt $newLines.Count; $j++) {
        if ($i -lt $oldLines.Count -and $newLines[$j] -ceq $oldLines[$i]) { $i++; continue }
        if ($i -lt $oldLines.Count) {
            $oldEntry = $script:EntryPattern.Match($oldLines[$i])
            $withComma = if ($oldEntry.Success -and -not $oldEntry.Groups['comma'].Value) {
                $oldEntry.Groups['body'].Value + ',' + $oldEntry.Groups['trail'].Value + $oldEntry.Groups['eol'].Value
            }
            if ($withComma -and $newLines[$j] -ceq $withComma) { $commaFixes++; $i++; continue }
        }
        $entry = $script:EntryPattern.Match($newLines[$j])
        $isInsertedEntry = $entry.Success -and $expectedNew.Contains((ConvertFrom-JsonStringBody $entry.Groups['key'].Value))
        if ($isInsertedEntry) { $inserted++; continue }
        $problems.Add("unexpected change at line $($j + 1) of the edited file")
        break
    }
    if ($problems.Count -eq 0) {
        if ($i -ne $oldLines.Count) { $problems.Add('original lines are missing from the edited file') }
        if ($inserted -ne $Added.Count) { $problems.Add("inserted $inserted lines, expected $($Added.Count)") }
        if ($commaFixes -gt 1) { $problems.Add("$commaFixes comma fixes, at most one is allowed") }
    }
    return $problems.ToArray()
}

function ConvertTo-MarkdownCell {
    param([AllowNull()][AllowEmptyString()][string]$Text)
    if ($null -eq $Text) { return '' }
    return ($Text -replace '[\r\n]+', ' ').Replace('|', '\|')
}

function Format-MarkdownReport {
    param([Parameter(Mandatory)][object]$Result, [Parameter(Mandatory)][string]$CsvName, [Parameter(Mandatory)][string]$CatalogueName)
    $out = [Collections.Generic.List[string]]::new()
    $out.Add('# skuFriendlyNames refresh')
    $out.Add('')
    $out.Add("CSV: ``$CsvName`` ($($Result.CsvRowCount) rows, $($Result.CsvIdCount) distinct String_Id). Catalogue: ``$CatalogueName``. Applied: $(if ($Result.Applied) { 'yes' } else { 'no' }).")
    $out.Add('')
    $out.Add("## Additions ($(@($Result.Added).Count))")
    $out.Add('')
    if (@($Result.Added).Count -gt 0) {
        $out.Add('| String_Id | Name |'); $out.Add('| --- | --- |')
        foreach ($item in $Result.Added) { $out.Add("| $(ConvertTo-MarkdownCell $item.Sku) | $(ConvertTo-MarkdownCell $item.Name) |") }
    } else { $out.Add('None.') }
    $out.Add('')
    $out.Add("## Near-duplicate ids, not added ($(@($Result.NearDuplicates).Count))")
    $out.Add('')
    if (@($Result.NearDuplicates).Count -gt 0) {
        $out.Add('| CSV id | Catalogue key |'); $out.Add('| --- | --- |')
        foreach ($item in $Result.NearDuplicates) { $out.Add("| $(ConvertTo-MarkdownCell $item.CsvId) | $(ConvertTo-MarkdownCell $item.CatalogueKey) |") }
    } else { $out.Add('None.') }
    $out.Add('')
    $out.Add("## Name differences, existing entries left as they are ($(@($Result.NameDifferences).Count))")
    $out.Add('')
    if (@($Result.NameDifferences).Count -gt 0) {
        $out.Add('| String_Id | Catalogue | CSV |'); $out.Add('| --- | --- | --- |')
        foreach ($item in $Result.NameDifferences) { $out.Add("| $(ConvertTo-MarkdownCell $item.Sku) | $(ConvertTo-MarkdownCell $item.Catalogue) | $(ConvertTo-MarkdownCell $item.Csv) |") }
    } else { $out.Add('None.') }
    $out.Add('')
    $out.Add("## Ids with more than one display name ($(@($Result.MultiNameIds).Count))")
    $out.Add('')
    if (@($Result.MultiNameIds).Count -gt 0) {
        $out.Add('| String_Id | Names, in file order |'); $out.Add('| --- | --- |')
        foreach ($item in $Result.MultiNameIds) { $out.Add("| $(ConvertTo-MarkdownCell $item.Sku) | $(ConvertTo-MarkdownCell (@($item.Names) -join ' / ')) |") }
    } else { $out.Add('None.') }
    $out.Add('')
    $out.Add("## Catalogue keys absent from the CSV, kept ($(@($Result.CatalogueOnly).Count))")
    $out.Add('')
    if (@($Result.CatalogueOnly).Count -gt 0) {
        foreach ($key in $Result.CatalogueOnly) { $out.Add("- ``$(ConvertTo-MarkdownCell $key)``") }
    } else { $out.Add('None.') }
    $out.Add('')
    return ($out -join "`n")
}

# --- inputs -------------------------------------------------------------------------------------
if (-not (Test-Path -LiteralPath $CsvPath -PathType Leaf)) { throw "CSV not found: $CsvPath" }
if (-not (Test-Path -LiteralPath $SkuDataPath -PathType Leaf)) { throw "Catalogue not found: $SkuDataPath" }
$CsvPath = (Resolve-Path -LiteralPath $CsvPath).ProviderPath
$SkuDataPath = (Resolve-Path -LiteralPath $SkuDataPath).ProviderPath
if ($ReportPath) {
    $reportFull = [IO.Path]::GetFullPath($ReportPath)
    if ($reportFull -ieq $CsvPath -or $reportFull -ieq $SkuDataPath) { throw "ReportPath must not be the CSV or the catalogue: $ReportPath" }
    $reportDirectory = Split-Path -Parent $reportFull
    if (-not (Test-Path -LiteralPath $reportDirectory -PathType Container)) { throw "The directory for ReportPath does not exist: $reportDirectory" }
}

$originalBytes = [IO.File]::ReadAllBytes($SkuDataPath)
$originalText = $script:Utf8Strict.GetString($originalBytes)
$catalogueData = $originalText.TrimStart($script:ByteOrderMark) | ConvertFrom-Json -AsHashtable
if (-not $catalogueData.Contains($script:BlockName)) { throw "The catalogue has no '$($script:BlockName)' key." }
$block = Read-FriendlyNameBlock -Text $originalText
$catalogue = $catalogueData[$script:BlockName]
if ($block.Lines.Count -ne $catalogue.Count) {
    throw "The textual $($script:BlockName) block holds $($block.Lines.Count) entries but the parsed JSON holds $($catalogue.Count); refusing to continue."
}

$csv = Read-CsvGroup -Path $CsvPath

# --- compare ------------------------------------------------------------------------------------
$catalogueByNormalised = [Collections.Generic.Dictionary[string, string]]::new([StringComparer]::OrdinalIgnoreCase)
$catalogueByFold = [Collections.Generic.Dictionary[string, string]]::new([StringComparer]::Ordinal)
foreach ($line in $block.Lines) {
    $normalised = ConvertTo-CleanText $line.Key
    if (-not $catalogueByNormalised.ContainsKey($normalised)) { $catalogueByNormalised[$normalised] = $line.Key }
    $fold = Get-FoldKey $normalised
    if (-not $catalogueByFold.ContainsKey($fold)) { $catalogueByFold[$fold] = $line.Key }
}

$added = [Collections.Generic.List[object]]::new()
$nearDuplicates = [Collections.Generic.List[object]]::new()
$nameDifferences = [Collections.Generic.List[object]]::new()
$multiNameIds = [Collections.Generic.List[object]]::new()
$matchedKeys = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
$addedFolds = [Collections.Generic.Dictionary[string, string]]::new([StringComparer]::Ordinal)

foreach ($group in $csv.Groups) {
    if ($group.Names.Count -gt 1) {
        $multiNameIds.Add([pscustomobject]@{ Sku = $group.Id; Names = [string[]]$group.Names.ToArray() })
    }
    $catalogueKey = $null
    if ($catalogueByNormalised.TryGetValue($group.Id, [ref]$catalogueKey)) {
        [void]$matchedKeys.Add($catalogueKey)
        $catalogueName = ConvertTo-CleanText $catalogue[$catalogueKey]
        if ($group.Names.Count -gt 0 -and -not $group.Names.Contains($catalogueName)) {
            $nameDifferences.Add([pscustomobject]@{ Sku = $catalogueKey; Catalogue = $catalogueName; Csv = $group.Names[0] })
        }
        continue
    }
    $fold = Get-FoldKey $group.Id
    $twin = $null
    if ($catalogueByFold.TryGetValue($fold, [ref]$twin)) {
        $nearDuplicates.Add([pscustomobject]@{ CsvId = $group.Id; CatalogueKey = $twin })
        continue
    }
    if ($addedFolds.TryGetValue($fold, [ref]$twin)) {
        $nearDuplicates.Add([pscustomobject]@{ CsvId = $group.Id; CatalogueKey = $twin })
        continue
    }
    if ($group.Names.Count -eq 0) {
        Write-Warning "Skipping '$($group.Id)': the CSV carries no display name for it."
        continue
    }
    $added.Add([pscustomobject]@{ Sku = $group.Id; Name = $group.Names[0] })
    $addedFolds[$fold] = $group.Id
}

$catalogueOnly = [string[]]@($block.Lines | Where-Object { -not $matchedKeys.Contains($_.Key) } | ForEach-Object { $_.Key })

# --- apply --------------------------------------------------------------------------------------
$applied = $false
if ($Apply -and $added.Count -gt 0) {
    $candidateText = Merge-FriendlyNameBlock -Text $originalText -Block $block -Added $added.ToArray()
    $problems = @(Test-CatalogueEdit -OldText $originalText -NewText $candidateText -Added $added.ToArray())
    if ($problems.Count -gt 0) { throw "Self-check failed before writing, the catalogue was not touched: $($problems -join '; ')" }
    $temporaryPath = "$SkuDataPath.tmp-$([guid]::NewGuid().ToString('N'))"
    try {
        [IO.File]::WriteAllBytes($temporaryPath, $script:Utf8Strict.GetBytes($candidateText))
        [IO.File]::Move($temporaryPath, $SkuDataPath, $true)
    } finally {
        if (Test-Path -LiteralPath $temporaryPath) { Remove-Item -LiteralPath $temporaryPath -Force }
    }
    $writtenText = $script:Utf8Strict.GetString([IO.File]::ReadAllBytes($SkuDataPath))
    $problems = @(Test-CatalogueEdit -OldText $originalText -NewText $writtenText -Added $added.ToArray())
    if ($problems.Count -gt 0) {
        [IO.File]::WriteAllBytes($SkuDataPath, $originalBytes)
        throw "Self-check failed after writing, the original bytes were restored: $($problems -join '; ')"
    }
    $applied = $true
}

$result = [pscustomobject]@{
    Added = [object[]]$added.ToArray()
    NearDuplicates = [object[]]$nearDuplicates.ToArray()
    NameDifferences = [object[]]$nameDifferences.ToArray()
    MultiNameIds = [object[]]$multiNameIds.ToArray()
    CatalogueOnly = $catalogueOnly
    Applied = $applied
    CsvRowCount = $csv.RowCount
    CsvIdCount = $csv.Groups.Count
}

if ($ReportPath) {
    $markdown = Format-MarkdownReport -Result $result -CsvName (Split-Path -Leaf $CsvPath) -CatalogueName (Split-Path -Leaf $SkuDataPath)
    [IO.File]::WriteAllText($reportFull, $markdown, [Text.UTF8Encoding]::new($false))
}

$mode = if ($applied) { 'applied' } elseif ($Apply) { 'nothing to add' } else { 'report only' }
Write-Host ("skuFriendlyNames refresh ({0}): {1} CSV rows, {2} ids; catalogue {3} names" -f $mode, $csv.RowCount, $csv.Groups.Count, $catalogue.Count)
Write-Host ("  additions {0}, near-duplicates {1}, name differences {2}, multi-name ids {3}, catalogue-only {4}" -f $added.Count, $nearDuplicates.Count, $nameDifferences.Count, $multiNameIds.Count, $catalogueOnly.Count)
if (-not $Apply -and $added.Count -gt 0) { Write-Host '  Re-run with -Apply to write the additions.' }

$result
