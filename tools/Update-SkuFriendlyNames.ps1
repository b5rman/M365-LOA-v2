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
    NOT added; the catalogue key it matches counts as present in the CSV, so it is not listed as
    catalogue-only. A String_Id carrying more than one display name is reported; an addition takes the
    first usable name in file order. Header cells are trimmed (surrounding spaces and quotes), so a
    column spelled 'String_Id ' reads as String_Id.

    An id or a display name that still holds a control character after that normalisation (CR, LF, tab
    inside the text, ESC, NUL and the rest of Unicode category Cc) is never written: a row whose id has
    one is skipped, a name that has one is dropped, a warning names it (control characters shown as
    \uXXXX) and the Skipped list and the report's Skipped section carry it. An id left with no usable
    display name is listed there too.

    Additions are written textually into the skuFriendlyNames block, so everything else in the file is
    byte-identical. The block's own line ending is kept (the one on its entry lines, not a guess from
    the rest of the file). A sorted block (ordinal, case-insensitive) receives each new key at its
    sorted position; any other block receives them before its closing brace. New keys and names are
    JSON-escaped, every character above U+007E as a \uXXXX escape.

    With -Apply the result is verified twice (on the candidate text before anything is written, then on
    the file read back from disk). Every pre-existing entry must be unchanged, every other top-level
    key must serialise identically, every added key must be present with its name, the JSON parser and
    the text must see the same number of entries in the block, every inserted line must be pure ASCII,
    and the only textual difference may be the inserted lines plus at most one comma fix. A failed
    check restores the original bytes and throws; so does a check that itself throws after the file was
    replaced. A block whose last entry carries a trailing comma is refused before anything is written
    when a new key would land before that entry (the edit would have to drop the comma).

    A part number that gains a name but has no row in the price list reads as known and free to parts
    of the audit, so every part number the tool adds (or would add) is looked up in the price list the
    way ids are matched (normalised, case-insensitive). Those without a row are warned about, returned
    in AddedWithoutPrice and listed in the report: add their price rows in the same change, or a 0.00 row
    for a genuinely free licence. A row counts as a price the way the audit's own loader counts it (a
    MonthlyPriceEUR that parses as a non-negative decimal, so 0.00 is priced and a blank cell is not).
    This is a warning, not a block: -Apply still writes. A price list that is missing or unreadable is a
    warning too, and then every addition counts as unpriced.

    The _meta string is left alone on purpose: the owner updates it.
.PARAMETER CsvPath
    Microsoft's CSV (untrusted input, read only). Needs the columns String_Id and Product_Display_Name.
    A relative path resolves against PowerShell's current location.
.PARAMETER SkuDataPath
    The catalogue to compare with and, with -Apply, to extend. Defaults to M365SkuData.json in the repo
    root. A relative path resolves against PowerShell's current location.
.PARAMETER Apply
    Write the additions. Without it the tool reports and writes nothing.
.PARAMETER ReportPath
    Optional. Write the report as Markdown to this file (the directory must exist). A relative path
    resolves against PowerShell's current location, like the other two.
.PARAMETER PricingPath
    The price list (header SkuPartNumber,MonthlyPriceEUR) the additions are checked against. Defaults to
    M365SkuPricing.csv in the repo root. Read only. A relative path resolves against PowerShell's
    current location.
.OUTPUTS
    PSCustomObject: Added (Sku, Name), AddedWithoutPrice (string[]; the Added part numbers with no
    price row), NearDuplicates (CsvId, CatalogueKey), NameDifferences (Sku,
    Catalogue, Csv), MultiNameIds (Sku, Names), CatalogueOnly (string[]), Skipped (Sku, Reason; Sku
    shows control characters as \uXXXX), Applied (bool; true only when the file was written), plus
    CsvRowCount and CsvIdCount.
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
    [string]$ReportPath,
    [string]$PricingPath = (Join-Path (Split-Path -Parent $PSScriptRoot) 'M365SkuPricing.csv')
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
$script:OpenPattern = [regex]::new('(?m)^(?<indent>[ \t]*)"skuFriendlyNames"[ \t]*:[ \t]*\{[ \t]*(?<eol>\r\n|\n)')
$script:ControlPattern = [regex]::new('\p{Cc}')
$script:NonAsciiPattern = [regex]::new('[^\x00-\x7F]')

function ConvertTo-CleanText {
    # NO-BREAK SPACE -> space, zero-width space / BOM removed, trimmed. Null and empty read as ''.
    param([AllowNull()][AllowEmptyString()][string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    $clean = $Text.Replace($script:NoBreakSpace, [char]' ').Replace([string]$script:ZeroWidthSpace, '').Replace([string]$script:ByteOrderMark, '')
    return $clean.Trim()
}

function Get-VisibleText {
    # Control characters shown as \uXXXX, so a hostile CSV cell cannot drive the console or break a report table.
    param([AllowNull()][AllowEmptyString()][string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    return $script:ControlPattern.Replace($Text, { param($match) '\u' + ([int][char]$match.Value).ToString('X4') })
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

function Read-CsvTable {
    # CSV -> trimmed header names plus the data rows as objects. The trimmed header names ARE the property names of every row,
    # so a column spelled 'String_Id ' reads as String_Id.
    param([Parameter(Mandatory)][string]$Path)
    $text = [IO.File]::ReadAllText($Path, $script:Utf8Strict)
    if ([string]::IsNullOrWhiteSpace($text)) { throw "The CSV is empty: $Path" }
    $parts = $text.TrimStart($script:ByteOrderMark) -split '\r?\n', 2
    $cells = @($parts[0] -split ',')
    $columns = [string[]]@(for ($c = 0; $c -lt $cells.Count; $c++) {
            $cell = ConvertTo-CleanText ($cells[$c].Trim().Trim('"'))
            if ($cell -eq '') { "Column$($c + 1)" } else { $cell }
        })
    $body = if ($parts.Count -gt 1) { $parts[1] } else { '' }
    $rows = @(if (-not [string]::IsNullOrWhiteSpace($body)) { $body | ConvertFrom-Csv -Header $columns })
    return [pscustomobject]@{ Columns = $columns; Rows = $rows }
}

function Read-CsvGroup {
    # CSV -> ordered groups: normalised id (first spelling wins, case-insensitive) with its distinct names in file order,
    # plus the rows or names left out because they hold a control character.
    param([Parameter(Mandatory)][string]$Path)
    $table = Read-CsvTable -Path $Path
    $columns = $table.Columns
    foreach ($required in @('String_Id', 'Product_Display_Name')) {
        if ($columns -notcontains $required) {
            throw "The CSV header has no '$required' column (found: $($columns -join ', ')). Is this Microsoft's 'Product names and service plan identifiers for licensing' file?"
        }
    }
    $rows = $table.Rows
    $index = [Collections.Generic.Dictionary[string, object]]::new([StringComparer]::OrdinalIgnoreCase)
    $groups = [Collections.Generic.List[object]]::new()
    $skipped = [Collections.Generic.List[object]]::new()
    $skippedSeen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($row in $rows) {
        $id = ConvertTo-CleanText $row.String_Id
        if ($id -eq '') { continue }
        $name = ConvertTo-CleanText $row.Product_Display_Name
        $reason = $null
        if ($script:ControlPattern.IsMatch($id)) {
            $reason = 'the id holds a control character'
        } elseif ($script:ControlPattern.IsMatch($name)) {
            $reason = 'a display name holds a control character and was dropped'
        }
        if ($reason) {
            $shown = Get-VisibleText $id
            if ($skippedSeen.Add("$shown|$reason")) {
                Write-Warning "Skipping CSV id '$shown': $reason."
                $skipped.Add([pscustomobject]@{ Sku = $shown; Reason = $reason })
            }
            if ($script:ControlPattern.IsMatch($id)) { continue }
            $name = ''
        }
        $group = $null
        if (-not $index.TryGetValue($id, [ref]$group)) {
            $group = [pscustomobject]@{ Id = $id; Names = [Collections.Generic.List[string]]::new() }
            $index[$id] = $group
            $groups.Add($group)
        }
        if ($name -ne '' -and -not $group.Names.Contains($name)) { $group.Names.Add($name) }
    }
    return [pscustomobject]@{ RowCount = $rows.Count; Groups = $groups; Skipped = $skipped }
}

function Read-PricedPartNumberSet {
    # Normalised part numbers (case-insensitive) with a usable row in the price list. A row counts the way the audit's own
    # loader counts it: a part number plus a MonthlyPriceEUR that parses as a non-negative decimal. A 0.00 row is priced;
    # a blank or 'N/A' price is not.
    param([Parameter(Mandatory)][string]$Path)
    $table = Read-CsvTable -Path $Path
    foreach ($required in @('SkuPartNumber', 'MonthlyPriceEUR')) {
        if ($table.Columns -notcontains $required) {
            throw "the price list header has no '$required' column (found: $($table.Columns -join ', '))"
        }
    }
    $priced = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($row in $table.Rows) {
        $part = ConvertTo-CleanText $row.SkuPartNumber
        $price = [decimal]0
        $parsed = [decimal]::TryParse((ConvertTo-CleanText $row.MonthlyPriceEUR), [Globalization.NumberStyles]::Number, [Globalization.CultureInfo]::InvariantCulture, [ref]$price)
        if ($part -ne '' -and $parsed -and $price -ge 0) { [void]$priced.Add($part) }
    }
    return , $priced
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
        OpenEol = $open.Groups['eol'].Value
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
    $existing = @($Block.Lines)
    # The block's own line ending: its first entry line, or its opening line when it has no entries yet.
    $eol = if ($existing.Count -gt 0 -and $existing[0].Eol) { $existing[0].Eol } else { $Block.OpenEol }
    $indent = if ($existing.Count -gt 0) { [regex]::Match($existing[-1].Body, '\A[ \t]*').Value } else { $Block.OpenIndent + '  ' }
    $isSorted = Test-KeysSorted -Lines $existing
    $merged = [Collections.Generic.List[object]]::new()
    $merged.AddRange([object[]]$existing)
    $newLines = [object[]]@(foreach ($item in $Added) {
            [pscustomobject]@{
                Key = $item.Sku
                Name = $item.Name
                Body = $indent + (ConvertTo-JsonStringLiteral $item.Sku) + ': ' + (ConvertTo-JsonStringLiteral $item.Name)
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
        $isInsertedEntry = $false
        if ($entry.Success) {
            # The entry pattern accepts any backslash pair; a key the decoder rejects is not an expected entry, and must not throw out of the check.
            try { $isInsertedEntry = $expectedNew.Contains((ConvertFrom-JsonStringBody $entry.Groups['key'].Value)) } catch { $isInsertedEntry = $false }
        }
        if ($isInsertedEntry) {
            if ($script:NonAsciiPattern.IsMatch($newLines[$j])) {
                $problems.Add("inserted line $($j + 1) of the edited file holds a non-ASCII character; additions are written as \uXXXX escapes")
                break
            }
            $inserted++
            continue
        }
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

function Restore-CatalogueContent {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][byte[]]$Bytes, [Parameter(Mandatory)][string]$Reason)
    try {
        [IO.File]::WriteAllBytes($Path, $Bytes)
    } catch {
        throw "$Reason RESTORING THE ORIGINAL BYTES FAILED TOO ($($_.Exception.Message)); check '$Path' and restore it from version control."
    }
}

function Write-CatalogueEdit {
    # Replaces the catalogue with the candidate text, then checks what is on disk. Any failure of that check, a returned problem
    # or an exception, puts the original bytes back before the error surfaces.
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][byte[]]$OriginalBytes,
        [Parameter(Mandatory)][string]$OriginalText,
        [Parameter(Mandatory)][string]$CandidateText,
        [Parameter(Mandatory)][object[]]$Added
    )
    $temporaryPath = "$Path.tmp-$([guid]::NewGuid().ToString('N'))"
    try {
        [IO.File]::WriteAllBytes($temporaryPath, $script:Utf8Strict.GetBytes($CandidateText))
        [IO.File]::Move($temporaryPath, $Path, $true)
    } finally {
        if (Test-Path -LiteralPath $temporaryPath) { Remove-Item -LiteralPath $temporaryPath -Force }
    }
    try {
        $writtenText = $script:Utf8Strict.GetString([IO.File]::ReadAllBytes($Path))
        $problems = @(Test-CatalogueEdit -OldText $OriginalText -NewText $writtenText -Added $Added)
    } catch {
        $failure = $_.Exception.Message
        Restore-CatalogueContent -Path $Path -Bytes $OriginalBytes -Reason "Self-check threw after writing ($failure)."
        throw "Self-check threw after writing, the original bytes were restored: $failure"
    }
    if ($problems.Count -gt 0) {
        Restore-CatalogueContent -Path $Path -Bytes $OriginalBytes -Reason "Self-check failed after writing ($($problems -join '; '))."
        throw "Self-check failed after writing, the original bytes were restored: $($problems -join '; ')"
    }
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
    $out.Add("## Added without a price row ($(@($Result.AddedWithoutPrice).Count))")
    $out.Add('')
    if (@($Result.AddedWithoutPrice).Count -gt 0) {
        $out.Add('Add a price row for each (or a 0.00 row for a genuinely free licence) in the same change: a licence with a name but no price reads as known and free.')
        $out.Add('')
        foreach ($key in $Result.AddedWithoutPrice) { $out.Add("- ``$(ConvertTo-MarkdownCell $key)``") }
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
    $out.Add("## Skipped, not added ($(@($Result.Skipped).Count))")
    $out.Add('')
    if (@($Result.Skipped).Count -gt 0) {
        $out.Add('| String_Id | Reason |'); $out.Add('| --- | --- |')
        foreach ($item in $Result.Skipped) { $out.Add("| $(ConvertTo-MarkdownCell $item.Sku) | $(ConvertTo-MarkdownCell $item.Reason) |") }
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
    # Against PowerShell's location like the two paths above; [IO.Path]::GetFullPath would use the process directory.
    $reportFull = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($ReportPath)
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
# Names as the block's own decoded text: ConvertFrom-Json would turn a date-like name into a DateTime.
$catalogueNames = [Collections.Generic.Dictionary[string, string]]::new([StringComparer]::Ordinal)
foreach ($line in $block.Lines) {
    $catalogueNames[$line.Key] = $line.Name
    $normalised = ConvertTo-CleanText $line.Key
    if (-not $catalogueByNormalised.ContainsKey($normalised)) { $catalogueByNormalised[$normalised] = $line.Key }
    $fold = Get-FoldKey $normalised
    if (-not $catalogueByFold.ContainsKey($fold)) { $catalogueByFold[$fold] = $line.Key }
}

$added = [Collections.Generic.List[object]]::new()
$nearDuplicates = [Collections.Generic.List[object]]::new()
$nameDifferences = [Collections.Generic.List[object]]::new()
$multiNameIds = [Collections.Generic.List[object]]::new()
$skipped = [Collections.Generic.List[object]]::new()
$skipped.AddRange([object[]]@($csv.Skipped))
$matchedKeys =[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
$addedFolds = [Collections.Generic.Dictionary[string, string]]::new([StringComparer]::Ordinal)

foreach ($group in $csv.Groups) {
    if ($group.Names.Count -gt 1) {
        $multiNameIds.Add([pscustomobject]@{ Sku = $group.Id; Names = [string[]]$group.Names.ToArray() })
    }
    $catalogueKey = $null
    if ($catalogueByNormalised.TryGetValue($group.Id, [ref]$catalogueKey)) {
        [void]$matchedKeys.Add($catalogueKey)
        $catalogueName = ConvertTo-CleanText $catalogueNames[$catalogueKey]
        if ($group.Names.Count -gt 0 -and -not $group.Names.Contains($catalogueName)) {
            $nameDifferences.Add([pscustomobject]@{ Sku = $catalogueKey; Catalogue = $catalogueName; Csv = $group.Names[0] })
        }
        continue
    }
    $fold = Get-FoldKey $group.Id
    $twin = $null
    if ($catalogueByFold.TryGetValue($fold, [ref]$twin)) {
        # The twin is the catalogue's own spelling of this id, so it is present in the CSV, not catalogue-only.
        [void]$matchedKeys.Add($twin)
        $nearDuplicates.Add([pscustomobject]@{ CsvId = $group.Id; CatalogueKey = $twin })
        continue
    }
    if ($addedFolds.TryGetValue($fold, [ref]$twin)) {
        $nearDuplicates.Add([pscustomobject]@{ CsvId = $group.Id; CatalogueKey = $twin })
        continue
    }
    if ($group.Names.Count -eq 0) {
        Write-Warning "Skipping '$($group.Id)': the CSV carries no usable display name for it."
        $skipped.Add([pscustomobject]@{ Sku = $group.Id; Reason = 'the CSV carries no usable display name for it' })
        continue
    }
    $added.Add([pscustomobject]@{ Sku = $group.Id; Name = $group.Names[0] })
    $addedFolds[$fold] = $group.Id
}

$catalogueOnly = [string[]]@($block.Lines | Where-Object { -not $matchedKeys.Contains($_.Key) } | ForEach-Object { $_.Key })

# --- price rows ---------------------------------------------------------------------------------
# A part number that gains a NAME but has no PRICE ROW reads as known and free to parts of the audit. A warning, never a block.
$addedWithoutPrice = [string[]]@()
if ($added.Count -gt 0) {
    $pricedSet = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    try {
        if (-not (Test-Path -LiteralPath $PricingPath -PathType Leaf)) { throw "not found: $PricingPath" }
        $pricedSet = Read-PricedPartNumberSet -Path (Resolve-Path -LiteralPath $PricingPath).ProviderPath
    } catch {
        Write-Warning "The price list could not be read ($($_.Exception.Message)); every addition is reported as having no price row."
    }
    $addedWithoutPrice = [string[]]@($added | Where-Object { -not $pricedSet.Contains($_.Sku) } | ForEach-Object { $_.Sku })
    if ($addedWithoutPrice.Count -gt 0) {
        Write-Warning "$($addedWithoutPrice.Count) added part number(s) have no row in the price list ($PricingPath). Add their price rows (or a 0.00 row for a genuinely free licence) in the same change: a licence with a name but no price reads as known and free."
    }
}

# --- apply --------------------------------------------------------------------------------------
$applied = $false
if ($Apply -and $added.Count -gt 0) {
    $candidateText = Merge-FriendlyNameBlock -Text $originalText -Block $block -Added $added.ToArray()
    $problems = @(Test-CatalogueEdit -OldText $originalText -NewText $candidateText -Added $added.ToArray())
    if ($problems.Count -gt 0) { throw "Self-check failed before writing, the catalogue was not touched: $($problems -join '; ')" }
    Write-CatalogueEdit -Path $SkuDataPath -OriginalBytes $originalBytes -OriginalText $originalText -CandidateText $candidateText -Added $added.ToArray()
    $applied = $true
}

$result = [pscustomobject]@{
    Added = [object[]]$added.ToArray()
    AddedWithoutPrice = $addedWithoutPrice
    NearDuplicates = [object[]]$nearDuplicates.ToArray()
    NameDifferences = [object[]]$nameDifferences.ToArray()
    MultiNameIds = [object[]]$multiNameIds.ToArray()
    CatalogueOnly = $catalogueOnly
    Skipped = [object[]]$skipped.ToArray()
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
Write-Host ("  additions {0}, near-duplicates {1}, name differences {2}, multi-name ids {3}, catalogue-only {4}, skipped {5}, added without a price row {6}" -f $added.Count, $nearDuplicates.Count, $nameDifferences.Count, $multiNameIds.Count, $catalogueOnly.Count, $skipped.Count, $addedWithoutPrice.Count)
if (-not $Apply -and $added.Count -gt 0) { Write-Host '  Re-run with -Apply to write the additions.' }

$result
