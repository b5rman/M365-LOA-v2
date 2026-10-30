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
    column spelled 'String_Id ' reads as String_Id. A header that names one column twice after that
    trimming (or an empty cell, read as ColumnN, that collides with a real ColumnN) is refused with a
    message that names the file and the cells.

    An id or a display name that still holds a control or invisible formatting character after that
    normalisation is never written. Unicode categories Cc (CR, LF, tab inside the text, ESC, NUL and
    the rest of the controls), Cf (bidirectional overrides such as U+202E, zero-width joiners, the soft
    hyphen, tag characters), Zl and Zp (U+2028, U+2029) all count. A row whose id has one is skipped, a
    name that has one is dropped, a warning names it (those characters shown as \uXXXX) and the
    Skipped list and the report's "Skipped rows and names" section carry it. An id left with no usable
    display name is listed there too, and so is a name dropped from an id that was added or matched.

    Additions are written textually into the skuFriendlyNames block, so everything else in the file is
    byte-identical. The block's own line ending is kept (the one on its entry lines, not a guess from
    the rest of the file). A sorted block (ordinal, case-insensitive) receives each new key at its
    sorted position; any other block receives them before its closing brace. New keys and names are
    JSON-escaped, every character above U+007E as a \uXXXX escape.

    With -Apply the result is verified twice (on the candidate text before anything is written, then on
    the file read back from disk). Every pre-existing entry must be unchanged, every other top-level
    key must serialise identically, every added key must be present with its name, the JSON parser and
    the text must see the same number of entries in the block, every inserted line must be pure ASCII,
    and the only textual difference may be the inserted lines plus at most one comma fix. A block whose
    last entry carries a trailing comma is refused before anything is written when a new key would land
    before that entry (the edit would have to drop the comma).

    The write keeps a backup. The original bytes go to <catalogue>.<guid>.bak.tmp and the candidate to
    <catalogue>.<guid>.tmp (both match the repo's *.tmp ignore rule), the candidate is moved over the
    catalogue, and the file ON DISK is read back and checked. A failed check, or a check that itself
    throws, moves the backup back over the catalogue (a move, never a rewrite in place) and throws; on
    success the backup is deleted. If that restore fails as well, the backup is KEPT and its path is in
    the error. The backup is never deleted on the strength of a flag: when the replace itself reports a
    failure, the catalogue is read back and the backup is deleted only if the file still holds the
    original bytes; otherwise (the move may have landed before the error, or the file cannot be read)
    it is KEPT and the error names it and says the catalogue may hold an unchecked edit. A run that is
    stopped between the replace and the check leaves the backup behind the same way; it holds the
    original bytes. A replace or a delete that Windows refuses for a moment (a scanner or indexer that
    has just opened the file) is tried up to five times, 100 ms apart, before the error counts; a
    missing file is never retried.

    A part number that gains a name but has no row in the price list is read by the audit as paid at an
    unknown price (unless its part number or product name marks it as a trial or free licence): it adds
    nothing to the cost or the savings reported. So every part number the tool
    adds (or would add) is looked up in the price list the way the audit looks it up. The reading matches the audit's (Initialize-SkuData and
    Get-SkuMonthlyPrice): Import-Csv's raw header names and raw cells (no trimming, no NO-BREAK SPACE
    folding), a MonthlyPriceEUR cell that parses raw as a non-negative decimal (0.00 is priced, a
    blank cell is not), and a lookup that removes only U+200B and U+FEFF and ignores case. Where the
    tool and the audit differ the tool warns MORE, never less: a header cell holding a quoted comma,
    CR-only line endings and bytes that are not UTF-8 make the tool call a part number unpriced that
    the audit would price, and so does a skuMonthlyPricesEUR block in the catalogue (the audit prices
    from it, this tool does not look). The test file pins the agreement against Helpers'
    Initialize-SkuData over a table of price rows. A row that matches only after this tool's own
    normalisation (a trailing space, a NO-BREAK SPACE, padded quotes, a padded header cell, a NO-BREAK
    SPACE in the price cell) is UNPRICED for the audit: the part number is warned about, returned in
    AddedWithoutPrice and AddedPriceRowNeedsCleanup, and listed in the report with that reason (the
    "no row" warning counts only the part numbers without any row, so it never asks for a duplicate
    row). Those without any row: add their price rows in the same change, or a 0.00 row for a
    genuinely free licence. This is a warning, not a block: -Apply still writes. A price list that is
    missing, a directory or unreadable is a warning too, and then every addition counts as unpriced.

    The _meta string is left alone on purpose: the owner updates it.
.PARAMETER CsvPath
    Microsoft's CSV (untrusted input, read only). Needs the columns String_Id and Product_Display_Name.
    A relative path resolves against PowerShell's current location.
.PARAMETER SkuDataPath
    The catalogue to compare with and, with -Apply, to extend. Defaults to M365SkuData.json in the repo's
    data folder. A relative path resolves against PowerShell's current location.
.PARAMETER Apply
    Write the additions. Without it the tool reports and writes nothing.
.PARAMETER ReportPath
    Optional. Write the report as Markdown to this file (the directory must exist). A relative path
    resolves against PowerShell's current location, like the other two. Refused, before anything is
    written, when it resolves to the CSV, the catalogue or the price list (each is resolved to a full
    path, a trailing dot or space is dropped as Windows does when it writes, and the comparison ignores
    case), when it is a directory, when the name does not end in .md (checked on the resolved full path
    AND on the path as given, ignoring case, so a 'x.md::$DATA' stream name, a 'x.md.' spelling or the
    catalogue reached through a device, share or junction path is refused), when it names a ':' stream
    after the drive, or when an existing file there is a link (symbolic link, junction or hard link:
    writing the report would write through it to another file).
.PARAMETER PricingPath
    The price list (header SkuPartNumber,MonthlyPriceEUR) the additions are checked against. Defaults to
    M365SkuPricing.csv in the repo's data folder. Read only. A relative path resolves against PowerShell's
    current location.
.NOTES
    Parameters are named only (positional binding is off): a stray third argument cannot bind to
    -ReportPath. None of -CsvPath, -SkuDataPath, -PricingPath and -ReportPath accepts an empty value
    (an empty -PricingPath would otherwise drop the price list from the report-path guard).
    A report that cannot be written after -Apply does not hide the write: the error says the catalogue
    WAS updated and checked and that only the report failed.
.OUTPUTS
    PSCustomObject: Added (Sku, Name), AddedWithoutPrice (string[]; the Added part numbers the audit
    would not price), AddedPriceRowNeedsCleanup (string[]; the part of AddedWithoutPrice whose price row
    matches only after trimming or normalising), NearDuplicates (CsvId, CatalogueKey), NameDifferences
    (Sku, Catalogue, Csv), MultiNameIds (Sku, Names), CatalogueOnly (string[]), Skipped (Sku, Reason;
    rows and names left out; Sku shows control and invisible characters as \uXXXX), Applied (bool; true
    only when the file was written), plus CsvRowCount and CsvIdCount.
.EXAMPLE
    pwsh -NoProfile -File ./tools/Update-SkuFriendlyNames.ps1 -CsvPath ./licensing.csv -ReportPath ./refresh.md
.EXAMPLE
    pwsh -NoProfile -File ./tools/Update-SkuFriendlyNames.ps1 -CsvPath ./licensing.csv -Apply
#>
[CmdletBinding(PositionalBinding = $false)]
param(
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$CsvPath,
    [ValidateNotNullOrEmpty()][string]$SkuDataPath = (Join-Path (Split-Path -Parent $PSScriptRoot) 'data\M365SkuData.json'),
    [switch]$Apply,
    [ValidateNotNullOrEmpty()][string]$ReportPath,
    [ValidateNotNullOrEmpty()][string]$PricingPath = (Join-Path (Split-Path -Parent $PSScriptRoot) 'data\M365SkuPricing.csv')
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
# Categories that never belong in an id or a display name: controls (Cc), invisible formatting such as bidi overrides (Cf), line and paragraph separators (Zl, Zp).
$script:InvisibleCategories = [Globalization.UnicodeCategory[]]@(
    [Globalization.UnicodeCategory]::Control,
    [Globalization.UnicodeCategory]::Format,
    [Globalization.UnicodeCategory]::LineSeparator,
    [Globalization.UnicodeCategory]::ParagraphSeparator)
$script:NonAsciiPattern = [regex]::new('[^\x00-\x7F]')
# Windows can refuse to replace or delete a file for a moment while a scanner or indexer has just opened it ("Access to the path is
# denied"): a file operation is tried this many times, this far apart, before the error is allowed through.
$script:FileRetryAttempts = 5
$script:FileRetryDelayMilliseconds = 100

function ConvertTo-CleanText {
    # NO-BREAK SPACE -> space, zero-width space / BOM removed, trimmed. Null and empty read as ''.
    param([AllowNull()][AllowEmptyString()][string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    $clean = $Text.Replace($script:NoBreakSpace, [char]' ').Replace([string]$script:ZeroWidthSpace, '').Replace([string]$script:ByteOrderMark, '')
    return $clean.Trim()
}

function Get-VisibleText {
    # Control and invisible formatting characters shown as \uXXXX (astral ones as their surrogate pair), so a hostile CSV cell
    # cannot drive the console, flip the text direction of a report or break a report table.
    param([AllowNull()][AllowEmptyString()][string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    $builder = [Text.StringBuilder]::new($Text.Length)
    $index = 0
    while ($index -lt $Text.Length) {
        $isPair = [char]::IsHighSurrogate($Text[$index]) -and $index + 1 -lt $Text.Length -and [char]::IsLowSurrogate($Text[$index + 1])
        $width = if ($isPair) { 2 } else { 1 }
        $unit = $Text.Substring($index, $width)
        if ($script:InvisibleCategories -contains [Globalization.CharUnicodeInfo]::GetUnicodeCategory($Text, $index)) {
            foreach ($char in $unit.ToCharArray()) { [void]$builder.Append($script:Backslash).Append('u').Append(([int]$char).ToString('X4')) }
        } else {
            [void]$builder.Append($unit)
        }
        $index += $width
    }
    return $builder.ToString()
}

function Test-InvisibleCharacter {
    # True when the text holds a control or invisible formatting character (see $script:InvisibleCategories). Get-VisibleText only
    # ever rewrites those characters, so the text differs from its visible form exactly when it holds one.
    param([AllowNull()][AllowEmptyString()][string]$Text)
    return (Get-VisibleText $Text) -cne $(if ($null -eq $Text) { '' } else { $Text })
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
    # so a column spelled 'String_Id ' reads as String_Id. A name that two cells share after trimming (ignoring case), or that an
    # empty cell (read as ColumnN) shares with a real ColumnN, is refused here with the file named: ConvertFrom-Csv would
    # otherwise fail with 'The member ... is already present'.
    param([Parameter(Mandatory)][string]$Path)
    $text = [IO.File]::ReadAllText($Path, $script:Utf8Strict)
    if ([string]::IsNullOrWhiteSpace($text)) { throw "The CSV is empty: $Path" }
    $parts = $text.TrimStart($script:ByteOrderMark) -split '\r?\n', 2
    $cells = @($parts[0] -split ',')
    $cleaned = [string[]]@(for ($c = 0; $c -lt $cells.Count; $c++) { ConvertTo-CleanText ($cells[$c].Trim().Trim('"')) })
    $columns = [string[]]@(for ($c = 0; $c -lt $cleaned.Count; $c++) { if ($cleaned[$c] -eq '') { "Column$($c + 1)" } else { $cleaned[$c] } })
    $firstCell = [Collections.Generic.Dictionary[string, int]]::new([StringComparer]::OrdinalIgnoreCase)
    for ($c = 0; $c -lt $columns.Count; $c++) {
        $first = 0
        if ($firstCell.TryGetValue($columns[$c], [ref]$first)) {
            $blankNote = if ($cleaned[$first] -eq '' -or $cleaned[$c] -eq '') { " (an empty header cell is read as 'ColumnN', N being its position)" } else { '' }
            throw "The CSV header names the column '$($columns[$c])' twice (cells $($first + 1) and $($c + 1))${blankNote}: $Path. Rename or remove one of the two cells."
        }
        $firstCell[$columns[$c]] = $c
    }
    $body = if ($parts.Count -gt 1) { $parts[1] } else { '' }
    $rows = @(if (-not [string]::IsNullOrWhiteSpace($body)) { $body | ConvertFrom-Csv -Header $columns })
    return [pscustomobject]@{ Columns = $columns; Rows = $rows }
}

function Read-CsvGroup {
    # CSV -> ordered groups: normalised id (first spelling wins, case-insensitive) with its distinct names in file order,
    # plus the rows or names left out because they hold a control or invisible formatting character.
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
        $idIsInvisible = Test-InvisibleCharacter $id
        if ($idIsInvisible) {
            $reason = 'the id holds a control or invisible formatting character'
        } elseif (Test-InvisibleCharacter $name) {
            $reason = 'a display name holds a control or invisible formatting character and was dropped'
        }
        if ($reason) {
            $shown = Get-VisibleText $id
            if ($skippedSeen.Add("$shown|$reason")) {
                Write-Warning "Skipping CSV id '$shown': $reason."
                $skipped.Add([pscustomobject]@{ Sku = $shown; Reason = $reason })
            }
            if ($idIsInvisible) { continue }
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
    # The price list read two ways. Audit = this tool's copy of the audit's reading (Initialize-SkuData keys MonthlyPrices with
    # these): Import-Csv's raw header names and raw cells (no trimming, no NO-BREAK SPACE folding), kept only when the part number
    # and the price cell are both non-empty and the price parses raw as a non-negative decimal (0.00 is priced; a blank or 'N/A'
    # price is not). It is a copy, not the loader: where it differs it is more cautious, and the test file pins the agreement
    # against the real loader over a table of rows. The set is
    # case-insensitive like the audit's hashtable. Normalised = the part numbers this tool WOULD price after its own clean-up;
    # one that is in Normalised and not in Audit is a price row the audit reads as unpriced. HeaderPadded is true when the raw
    # header lacks the exact column names (the audit then prices nothing from the file).
    param([Parameter(Mandatory)][string]$Path)
    $table = Read-CsvTable -Path $Path
    foreach ($required in @('SkuPartNumber', 'MonthlyPriceEUR')) {
        if ($table.Columns -notcontains $required) {
            throw "the price list header has no '$required' column (found: $($table.Columns -join ', '))"
        }
    }
    $normalised = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($row in $table.Rows) {
        $part = ConvertTo-CleanText $row.SkuPartNumber
        $price = [decimal]0
        $parsed = [decimal]::TryParse((ConvertTo-CleanText $row.MonthlyPriceEUR), [Globalization.NumberStyles]::Number, [Globalization.CultureInfo]::InvariantCulture, [ref]$price)
        if ($part -ne '' -and $parsed -and $price -ge 0) { [void]$normalised.Add($part) }
    }
    $audit = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $headerPadded = $false
    # The warning Import-Csv raises for an empty header cell is the audit's to show; this tool names such a header itself.
    foreach ($row in @(Import-Csv -LiteralPath $Path -WarningAction SilentlyContinue)) {
        $partProperty = $row.PSObject.Properties['SkuPartNumber']
        $priceProperty = $row.PSObject.Properties['MonthlyPriceEUR']
        if ($null -eq $partProperty -or $null -eq $priceProperty) { $headerPadded = $true; break }
        $part = [string]$partProperty.Value
        $cell = [string]$priceProperty.Value
        if (-not $part -or -not $cell) { continue }
        $price = [decimal]0
        if ([decimal]::TryParse($cell, [Globalization.NumberStyles]::Number, [Globalization.CultureInfo]::InvariantCulture, [ref]$price) -and $price -ge 0) { [void]$audit.Add($part) }
    }
    return [pscustomobject]@{ Audit = $audit; Normalised = $normalised; HeaderPadded = $headerPadded }
}

function Test-AuditPriceRow {
    # Get-SkuMonthlyPrice's lookup: the part number as given, then with only U+200B and U+FEFF removed. The set is case-insensitive.
    param([Parameter(Mandatory)][object]$PricedSet, [Parameter(Mandatory)][AllowEmptyString()][string]$PartNumber)
    if ($PricedSet.Contains($PartNumber)) { return $true }
    return $PricedSet.Contains($PartNumber.Replace([string]$script:ZeroWidthSpace, '').Replace([string]$script:ByteOrderMark, ''))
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

function Invoke-WithFileRetry {
    # Runs a file operation again, a few times, when Windows refuses it for a moment: a scanner or indexer that has just opened the
    # file makes a replace or a delete fail with IOException or UnauthorizedAccessException ("Access to the path is denied").
    # A missing file or directory is permanent and is not retried; neither is any other kind of error.
    param([Parameter(Mandatory)][scriptblock]$Operation, [object[]]$ArgumentList = @())
    for ($attempt = 1; ; $attempt++) {
        try {
            & $Operation @ArgumentList
            return
        } catch [IO.FileNotFoundException], [IO.DirectoryNotFoundException] {
            throw
        } catch [IO.IOException], [UnauthorizedAccessException] {
            if ($attempt -ge $script:FileRetryAttempts) { throw }
            Start-Sleep -Milliseconds $script:FileRetryDelayMilliseconds
        }
    }
}

function Move-FileOverwriting {
    # The one place a finished file replaces another. A function of its own so a test can stand in for the disk.
    param([Parameter(Mandatory)][string]$Source, [Parameter(Mandatory)][string]$Destination)
    Invoke-WithFileRetry -Operation { param($from, $to) [IO.File]::Move($from, $to, $true) } -ArgumentList $Source, $Destination
}

function Clear-StrayFile {
    # Deletes a temporary or backup file this tool made. A failure is a warning that names the file, never a second error that
    # would mask the one being reported.
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return }
    try {
        Invoke-WithFileRetry -Operation { param($target) Remove-Item -LiteralPath $target -Force -ErrorAction Stop } -ArgumentList $Path
    } catch {
        Write-Warning "Could not delete the leftover file '$Path' ($($_.Exception.Message)); delete it by hand."
    }
}

function Restore-CatalogueFromBackup {
    # Moves the backup over the catalogue (a replace, never a rewrite in place). If that fails too, the backup stays where it is
    # and the error names it.
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$BackupPath, [Parameter(Mandatory)][string]$Reason)
    try {
        Move-FileOverwriting -Source $BackupPath -Destination $Path
    } catch {
        throw "$Reason RESTORING THE ORIGINAL BYTES FAILED TOO ($($_.Exception.Message)). The original bytes are kept in '$BackupPath': copy that file over '$Path' (or restore the catalogue from version control)."
    }
}

function Test-FileHasContent {
    # True only when the file can be read and holds exactly these bytes. A missing or unreadable file answers no: the caller then
    # keeps whatever protects the data.
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][byte[]]$Expected)
    try {
        $actual = [IO.File]::ReadAllBytes($Path)
    } catch {
        return $false
    }
    return $actual.Length -eq $Expected.Length -and [Convert]::ToBase64String($actual) -ceq [Convert]::ToBase64String($Expected)
}

function Write-CatalogueEdit {
    # Replaces the catalogue with the candidate text, then checks what is ON DISK. The original bytes sit in a backup file next to
    # the catalogue for the whole time; any failure of the check, a returned problem or an exception, moves that backup back over
    # the catalogue before the error surfaces. The backup is deleted on success, and kept (named in the error) when the restore
    # itself fails. Both files end in .tmp, which the repo's .gitignore already covers.
    # The backup is NOT deleted from a finally block or on the strength of a flag. A replace that reports a failure may still have
    # landed (a share that lost the reply, a retry that then finds the temporary file already moved), and a run that is stopped
    # after the move never reaches the code below the try. So the only deletion on the failure path is the one that has just seen,
    # on disk, that the catalogue still holds the original bytes; every other case keeps the backup and says so.
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][byte[]]$OriginalBytes,
        [Parameter(Mandatory)][string]$OriginalText,
        [Parameter(Mandatory)][string]$CandidateText,
        [Parameter(Mandatory)][object[]]$Added
    )
    $token = [guid]::NewGuid().ToString('N')
    $temporaryPath = "$Path.$token.tmp"
    $backupPath = "$Path.$token.bak.tmp"
    $replaceFailure = $null
    try {
        [IO.File]::WriteAllBytes($backupPath, $OriginalBytes)
        [IO.File]::WriteAllBytes($temporaryPath, $script:Utf8Strict.GetBytes($CandidateText))
        Move-FileOverwriting -Source $temporaryPath -Destination $Path
    } catch {
        $replaceFailure = $_
    } finally {
        Clear-StrayFile -Path $temporaryPath
    }
    if ($null -ne $replaceFailure) {
        if (Test-FileHasContent -Path $Path -Expected $OriginalBytes) {
            # The catalogue provably still holds the original, so the backup has nothing to protect.
            Clear-StrayFile -Path $backupPath
            throw $replaceFailure
        }
        throw "Replacing the catalogue failed ($($replaceFailure.Exception.Message)) and the file does not hold its original bytes (or cannot be read), so the catalogue may hold an unchecked edit. The original bytes are kept in '$backupPath': copy that file over '$Path' to undo it (or restore the catalogue from version control)."
    }
    $verdict = $null
    $detail = $null
    try {
        $writtenText = $script:Utf8Strict.GetString([IO.File]::ReadAllBytes($Path))
        $problems = @(Test-CatalogueEdit -OldText $OriginalText -NewText $writtenText -Added $Added)
        if ($problems.Count -gt 0) {
            $verdict = 'failed'
            $detail = $problems -join '; '
        }
    } catch {
        $verdict = 'threw'
        $detail = $_.Exception.Message
    }
    if ($verdict) {
        Restore-CatalogueFromBackup -Path $Path -BackupPath $backupPath -Reason "Self-check $verdict after writing ($detail)."
        throw "Self-check $verdict after writing, the original bytes were restored: $detail"
    }
    Clear-StrayFile -Path $backupPath
}

function Get-ReportPathProblem {
    # Why a report must not be written to this path, or $null when it may be. ReportFull and ProtectedFull arrive as full paths
    # (see the inputs section); ReportPath is the path as the caller spelled it. Nothing is written here.
    param(
        [Parameter(Mandatory)][string]$ReportFull,
        [Parameter(Mandatory)][string]$ReportPath,
        [Parameter(Mandatory)][string[]]$ProtectedFull
    )
    foreach ($protectedFull in $ProtectedFull) {
        if ([string]::Equals($ReportFull, $protectedFull, [StringComparison]::OrdinalIgnoreCase)) { return "ReportPath must not be the CSV, the catalogue or the price list: $ReportPath" }
    }
    if (Test-Path -LiteralPath $ReportFull -PathType Container) { return "ReportPath is a directory, not a file: $ReportPath" }
    # The full path decides, because Windows resolves a device, share or junction spelling, a stream name ('::' + 'DATA') and a
    # trailing dot into other names than the one typed; the spelling as typed has to agree, so 'x.md.' is refused as well.
    $isMarkdown = $ReportFull.EndsWith('.md', [StringComparison]::OrdinalIgnoreCase) -and $ReportPath.EndsWith('.md', [StringComparison]::OrdinalIgnoreCase)
    if (-not $isMarkdown) { return "ReportPath must end in .md: a report is Markdown, and any other name could be a data file (the catalogue, the CSV or the price list reached by another spelling): $ReportPath" }
    if ($ReportFull.Substring([IO.Path]::GetPathRoot($ReportFull).Length).Contains(':')) { return "ReportPath must not hold a ':' after the drive (an NTFS stream name writes into another file): $ReportPath" }
    $reportDirectory = Split-Path -Parent $ReportFull
    if (-not (Test-Path -LiteralPath $reportDirectory -PathType Container)) { return "The directory for ReportPath does not exist: $reportDirectory" }
    if (Test-Path -LiteralPath $ReportFull -PathType Leaf) {
        $linkType = (Get-Item -LiteralPath $ReportFull -Force).LinkType
        if ($linkType) { return "ReportPath is a link ($linkType) to another file; writing the report would write through it: $ReportPath" }
    }
    return $null
}

# One licence name, part number or reason as the text of a Markdown table cell. A name or part number can come from the CSV, which is
# untrusted input, and a viewer acts on any Markdown or HTML it reads: a link or an image, a code span, emphasis, and the syntax that
# renderer extensions build on punctuation (an attribute block '{...}' that reaches the whole table, '~~' strike, '~' and '^' sub and
# superscript, '==' mark, '++' insert, '$' math, ':name:' emoji, typographic quotes and dashes). So EVERY ASCII punctuation character
# except '&', '<' and '>' gets a backslash: CommonMark renders a backslash before any ASCII punctuation character as that character,
# which closes the whole class without a list of syntaxes that has to be kept complete. '&', '<' and '>' are HTML-encoded instead, so no
# tag, no <...> autolink and no entity can form; a line break becomes one space. MEASURED, in PowerShell's ConvertFrom-Markdown only: a
# fixed list of hostile names (see the test) each render as exactly their own text, under a bare <table> tag with no tag added. That
# renderer converts neither emoji nor typographic quotes and dashes, so for those two the CommonMark rule is the only guarantee. NOT
# covered: a viewer that links bare web and e-mail addresses (GitHub-style) may still link one; its visible text is the address itself,
# so it conceals nothing and fetches nothing. NOT measured: how GitHub treats a backslash before ':' in an emoji shortcode.
function ConvertTo-MarkdownCell {
    param([AllowNull()][AllowEmptyString()][string]$Text)
    if ($null -eq $Text) { return '' }
    # ONE pass over 0x21-0x7E without letters, digits, '&', '<' and '>' (29 characters), so every one gets exactly one backslash and a
    # backslash this adds is never escaped again (escaping the backslash AFTER the others would turn '\[' into '\\[': a literal
    # backslash and a live bracket).
    $escaped = [regex]::Replace($Text, '[!-%''-/:;=?-@\[-`{-~]', '\$0')
    # The entities come AFTER that pass because their own ';' is in the class (encoded first, '<' would end as '&lt\;'). '&' first, so no
    # entity is encoded twice.
    $encoded = $escaped.Replace('&', '&amp;').Replace('<', '&lt;').Replace('>', '&gt;')
    return ($encoded -replace '[\r\n]+', ' ')
}

# A part number listed inside a Markdown CODE SPAN. A code span shows every character as it is, so the HTML encoding
# ConvertTo-MarkdownCell applies to plain text and table cells would print '&amp;' literally here, and a backslash escape does
# not work in one either. The fence is one backtick longer than the longest backtick run in the text (CommonMark), with a space
# of padding when the text starts or ends with a backtick; a line break becomes one space. Nothing here can inject markup.
function ConvertTo-MarkdownCodeSpan {
    param([AllowNull()][AllowEmptyString()][string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    $flat = $Text -replace '[\r\n]+', ' '
    $longestRun = 0
    foreach ($run in [regex]::Matches($flat, '`+')) { if ($run.Length -gt $longestRun) { $longestRun = $run.Length } }
    $fence = '`' * ($longestRun + 1)
    $pad = if ($flat.StartsWith('`') -or $flat.EndsWith('`')) { ' ' } else { '' }
    return "$fence$pad$flat$pad$fence"
}

function Format-MarkdownReport {
    param([Parameter(Mandatory)][object]$Result, [Parameter(Mandatory)][string]$CsvName, [Parameter(Mandatory)][string]$CatalogueName)
    $out = [Collections.Generic.List[string]]::new()
    $out.Add('# skuFriendlyNames refresh')
    $out.Add('')
    $out.Add("CSV: $(ConvertTo-MarkdownCodeSpan $CsvName) ($($Result.CsvRowCount) rows, $($Result.CsvIdCount) distinct String_Id). Catalogue: $(ConvertTo-MarkdownCodeSpan $CatalogueName). Applied: $(if ($Result.Applied) { 'yes' } else { 'no' }).")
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
        $out.Add('Add a price row for each part number without one (or a 0.00 row for a genuinely free licence) in the same change, and fix a row that is marked below: a licence with a name but no price row the audit can read adds nothing to the cost or the savings the audit reports.')
        $out.Add('')
        foreach ($key in $Result.AddedWithoutPrice) {
            $reason = if (@($Result.AddedPriceRowNeedsCleanup) -contains $key) { ' -- a price row matches only after trimming/normalising; the audit reads it as unpriced' } else { '' }
            $out.Add("- $(ConvertTo-MarkdownCodeSpan $key)$reason")
        }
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
        foreach ($key in $Result.CatalogueOnly) { $out.Add("- $(ConvertTo-MarkdownCodeSpan $key)") }
    } else { $out.Add('None.') }
    $out.Add('')
    $out.Add("## Skipped rows and names ($(@($Result.Skipped).Count))")
    $out.Add('')
    if (@($Result.Skipped).Count -gt 0) {
        $out.Add('Rows left out of the comparison, and display names dropped from ids that were added or matched anyway.')
        $out.Add('')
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
    # Resolved against PowerShell's location like the paths above (GetFullPath alone would use the process directory), THEN made
    # a full path: GetFullPath drops a trailing dot or space, which Windows ignores when it writes, so 'M365SkuData.json.' IS the
    # catalogue. All four are compared this way, ignoring case; the rest of the refusals are in Get-ReportPathProblem.
    $reportFull = [IO.Path]::GetFullPath($PSCmdlet.GetUnresolvedProviderPathFromPSPath($ReportPath))
    $protectedFullPaths = [string[]]@(foreach ($protectedPath in @($CsvPath, $SkuDataPath, $PricingPath)) {
            [IO.Path]::GetFullPath($PSCmdlet.GetUnresolvedProviderPathFromPSPath($protectedPath))
        })
    $reportProblem = Get-ReportPathProblem -ReportFull $reportFull -ReportPath $ReportPath -ProtectedFull $protectedFullPaths
    if ($reportProblem) { throw $reportProblem }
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
$matchedKeys = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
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
# A part number that gains a NAME but has no PRICE ROW adds nothing to the audit's cost or savings. A warning, never a block.
# "Has a price row" means what the audit means by it (see Read-PricedPartNumberSet): a row this tool can only match after its own
# clean-up is unpriced for the audit, and is reported as such.
$addedWithoutPrice = [string[]]@()
$addedPriceRowNeedsCleanup = [string[]]@()
if ($added.Count -gt 0) {
    $priceList = [pscustomobject]@{
        Audit = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        Normalised = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        HeaderPadded = $false
    }
    try {
        if (Test-Path -LiteralPath $PricingPath -PathType Container) { throw "$PricingPath is a directory, not a price list file" }
        if (-not (Test-Path -LiteralPath $PricingPath -PathType Leaf)) { throw "not found: $PricingPath" }
        $priceList = Read-PricedPartNumberSet -Path (Resolve-Path -LiteralPath $PricingPath).ProviderPath
    } catch {
        Write-Warning "The price list could not be read ($($_.Exception.Message)); every addition is reported as having no price row."
    }
    $addedWithoutPrice = [string[]]@($added | Where-Object { -not (Test-AuditPriceRow -PricedSet $priceList.Audit -PartNumber $_.Sku) } | ForEach-Object { $_.Sku })
    $addedPriceRowNeedsCleanup = [string[]]@($addedWithoutPrice | Where-Object { $priceList.Normalised.Contains($_) })
    # A part number whose row matches only after clean-up HAS a row (the audit cannot read it): it is named by the clean-up warning
    # below, and counted here it would be told to get a second, duplicate row.
    $addedWithoutAnyRow = [string[]]@($addedWithoutPrice | Where-Object { $addedPriceRowNeedsCleanup -cnotcontains $_ })
    if ($addedWithoutAnyRow.Count -gt 0) {
        Write-Warning "$($addedWithoutAnyRow.Count) added part number(s) have no row in the price list ($PricingPath). Add their price rows (or a 0.00 row for a genuinely free licence) in the same change: a licence with a name but no price adds nothing to the cost or the savings the audit reports."
    }
    if ($priceList.HeaderPadded) {
        Write-Warning "The price list header does not spell SkuPartNumber and MonthlyPriceEUR exactly (a padded or quoted header cell): the audit reads those columns as missing and prices nothing from the file. Fix the header."
    }
    if ($addedPriceRowNeedsCleanup.Count -gt 0) {
        Write-Warning "$($addedPriceRowNeedsCleanup.Count) added part number(s) have a price row that matches only after trimming/normalising ($($addedPriceRowNeedsCleanup -join ', ')): the audit reads that row as unpriced (a trailing space, a NO-BREAK SPACE, padded quotes or a NO-BREAK SPACE in the price cell). Fix the row in $PricingPath."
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
    AddedPriceRowNeedsCleanup = $addedPriceRowNeedsCleanup
    NearDuplicates = [object[]]$nearDuplicates.ToArray()
    NameDifferences = [object[]]$nameDifferences.ToArray()
    MultiNameIds = [object[]]$multiNameIds.ToArray()
    CatalogueOnly = $catalogueOnly
    Skipped = [object[]]$skipped.ToArray()
    Applied = $applied
    CsvRowCount = $csv.RowCount
    CsvIdCount = $csv.Groups.Count
}

# The report is written last, after the catalogue. A failure here is held back until the summary and the result have been shown,
# and then reported for what it is: with -Apply the catalogue was already updated and checked.
$reportFailure = $null
if ($ReportPath) {
    try {
        $markdown = Format-MarkdownReport -Result $result -CsvName (Split-Path -Leaf $CsvPath) -CatalogueName (Split-Path -Leaf $SkuDataPath)
        [IO.File]::WriteAllText($reportFull, $markdown, [Text.UTF8Encoding]::new($false))
    } catch {
        $reportFailure = $_.Exception.Message
    }
}

$mode = if ($applied) { 'applied' } elseif ($Apply) { 'nothing to add' } else { 'report only' }
Write-Host ("skuFriendlyNames refresh ({0}): {1} CSV rows, {2} ids; catalogue {3} names" -f $mode, $csv.RowCount, $csv.Groups.Count, $catalogue.Count)
Write-Host ("  additions {0}, near-duplicates {1}, name differences {2}, multi-name ids {3}, catalogue-only {4}, skipped rows and names {5}, added without a price row {6}" -f $added.Count, $nearDuplicates.Count, $nameDifferences.Count, $multiNameIds.Count, $catalogueOnly.Count, $skipped.Count, $addedWithoutPrice.Count)
if (-not $Apply -and $added.Count -gt 0) { Write-Host '  Re-run with -Apply to write the additions.' }

$result

if ($null -ne $reportFailure) {
    if ($applied) {
        $addedNames = @($added | Select-Object -First 20 | ForEach-Object { $_.Sku }) -join ', '
        $addedMore = if ($added.Count -gt 20) { ", and $($added.Count - 20) more" } else { '' }
        throw "The catalogue WAS updated and checked ($($added.Count) part number(s) added: $addedNames$addedMore); only the report failed: it could not be written to '$reportFull' ($reportFailure). Nothing needs undoing. A second -Apply would find nothing to add, so the part numbers named here are the record of this run."
    }
    throw "The report could not be written to '$reportFull' ($reportFailure). The catalogue was not changed."
}
