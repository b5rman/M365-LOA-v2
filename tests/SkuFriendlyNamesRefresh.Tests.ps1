# SkuFriendlyNamesRefresh.Tests.ps1 -- tools/Update-SkuFriendlyNames.ps1 (catalogue refresh from Microsoft's CSV).
#
# The tool adds product names for licence part numbers the catalogue lacks, from the CSV Microsoft
# publishes ("Product names and service plan identifiers for licensing", one row per service plan).
# Contract pinned here, every fixture synthetic (a few-entry catalogue and a few-row CSV in TestDrive):
#   - report only unless -Apply; an existing entry is NEVER renamed (the CSV lags the catalogue, a
#     difference is only reported); an entry is NEVER removed; no other top-level key is touched;
#   - NO-BREAK SPACE ids/names match their space spelling; a typo'd twin (same fold key) is reported,
#     not added, and its catalogue key is not listed as catalogue-only; ids differing only by case are
#     one id; a multi-name id takes its first name and is reported; a catalogue name is compared as the
#     block's own text (a date-like name is not a DateTime); an id or name holding a control or
#     invisible formatting character (categories Cc, Cf, Zl, Zp) is skipped and reported, never
#     written; header cells are trimmed, and a header that names a column twice is refused with the
#     file named;
#   - additions are written textually: sorted block -> sorted position, otherwise before the closing
#     brace, commas right, the block's own line ending kept, new text ASCII (\uXXXX escapes);
#   - every part number added (or that would be) is looked up in the price list the way the AUDIT does
#     it (Initialize-SkuData's loader + Get-SkuMonthlyPrice: raw header names, raw cells, only U+200B /
#     U+FEFF stripped from the query, case-insensitive): those the audit would not price are warned
#     about, returned as AddedWithoutPrice and reported, never blocked; a row that matches only after
#     the tool's own clean-up is unpriced AND flagged in AddedPriceRowNeedsCleanup (the "no row"
#     warning counts only the part numbers without any row, so it never asks for a duplicate row);
#     a 0.00 row is priced; a missing, directory or unreadable price list is a warning and leaves
#     every addition unpriced. The tool's verdict is compared with the REAL loader (Helpers'
#     Initialize-SkuData + Get-SkuMonthlyPrice) over a table of price rows: where the tool says priced
#     the audit prices it too (the tool may be more cautious, never less);
#   - relative CsvPath / SkuDataPath / PricingPath / ReportPath resolve against PowerShell's location;
#     none of the four accepts an empty value; ReportPath may be neither the CSV, the catalogue, the
#     price list (compared as full paths, so a trailing dot or space or another letter case is the same
#     file) nor a directory, its name must end in .md on the full path AND as typed (so a stream name,
#     a device, share or junction spelling of another file and any other extension are refused), it may
#     not name a ':' stream, and an existing link (hard link, junction, symbolic link) is refused;
#     parameters are named only;
#   - a report that cannot be written after -Apply is reported as exactly that: the error says the
#     catalogue WAS updated and checked, and the result is still emitted;
#   - -Apply is idempotent. Its self-check (Test-CatalogueEdit) can actually fail: the tool's own
#     pre-write check refuses a block whose last entry carries a trailing comma when a key would land
#     before it (pinned through the tool), a block that the text and the JSON parser read differently
#     is refused, and every other bad edit is exercised directly with a crafted candidate. The write
#     itself (Write-CatalogueEdit) keeps a backup file next to the catalogue, checks the file ON DISK,
#     and moves the backup back over the catalogue when that check returns problems OR throws (the
#     check is replaced by a Mock where no fixture makes a correct candidate read back wrong; a Mock of
#     the move stands in for a disk that holds something else); a failed restore keeps the backup and
#     names it; success and an early failure leave no temporary file. A replace that reports a failure
#     deletes the backup only when the disk shows the catalogue still holds the original bytes: a move
#     that landed before the error, or a catalogue that cannot be read, keeps it and the error names it.
#     An AST pin proves the catalogue path is written only through Write-CatalogueEdit, that
#     Restore-CatalogueFromBackup is called only from there, and that $reportFull is bound exactly once.
# Pester 5.7.1.

BeforeAll {
    $script:toolPath = Join-Path $PSScriptRoot '../tools/Update-SkuFriendlyNames.ps1'
    $script:helpersPath = Join-Path $PSScriptRoot '../modules/Helpers.psm1'
    $script:nbsp = [string][char]0x00A0
    $script:bs = [string][char]0x5C
    $script:crlf = "`r`n"
    $script:csvHeader = 'Product_Display_Name,String_Id,GUID,Service_Plan_Name,Service_Plan_Id,Service_Plans_Included_Friendly_Names'

    # A sorted (ordinal, case-insensitive) block plus two hand-curated blocks that must never change.
    $script:baseJson = @'
{
  "_meta": "mini fixture",
  "skuFriendlyNames": {
    "BETA": "Beta Product",
    "DELTA": "Delta Product",
    "GAMMA": "Gamma Product",
    "MULTI_APP": "Multi App",
    "O365_w/o Teams Bundle_M3": "Office 365 E3 (no Teams)",
    "ONLY_HERE": "Catalogue Only Product",
    "ZETA": "Zeta Product"
  },
  "suiteIncludes": {
    "BETA": ["X", "Y"],
    "ZETA": []
  },
  "planCapabilities": {
    "X": { "mailbox": true, "tier": "P1" }
  }
}
'@.Replace("`r`n", "`n")

    function ConvertTo-Eol {
        param([string]$Text, [string]$Eol)
        return $Text.Replace("`r`n", "`n").Replace("`n", $Eol)
    }

    function New-CsvRow {
        param([string]$Id, [string]$Name)
        return @{ Id = $Id; Name = $Name }
    }

    function New-Fixture {
        param(
            [object[]]$Rows = @(),
            [string]$Json = $script:baseJson,
            [string]$Eol = "`r`n",
            [switch]$Bom,
            [string]$RawCsv,
            [string]$PriceCsv = ('SkuPartNumber,MonthlyPriceEUR' + "`r`n" + 'SPE_E3,39.67' + "`r`n"),
            [switch]$NoPriceFile
        )
        $dir = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        [void](New-Item -ItemType Directory -Path $dir)
        $jsonPath = Join-Path $dir 'M365SkuData.json'
        $csvPath = Join-Path $dir 'licensing.csv'
        $jsonBytes = [Text.UTF8Encoding]::new($Bom.IsPresent).GetPreamble() + [Text.UTF8Encoding]::new($false).GetBytes((ConvertTo-Eol $Json $Eol))
        [IO.File]::WriteAllBytes($jsonPath, $jsonBytes)
        if ($PSBoundParameters.ContainsKey('RawCsv')) {
            $csvText = $RawCsv
        } else {
            $objects = foreach ($row in $Rows) {
                [pscustomobject][ordered]@{
                    Product_Display_Name = $row.Name
                    String_Id = $row.Id
                    GUID = '00000000-0000-0000-0000-000000000000'
                    Service_Plan_Name = 'PLAN_ONE'
                    Service_Plan_Id = '11111111-1111-1111-1111-111111111111'
                    Service_Plans_Included_Friendly_Names = 'Plan one'
                }
            }
            $csvText = ((@($objects | ConvertTo-Csv -NoTypeInformation)) -join "`r`n") + "`r`n"
            if (@($objects).Count -eq 0) { $csvText = $script:csvHeader + "`r`n" }
        }
        [IO.File]::WriteAllText($csvPath, $csvText, [Text.UTF8Encoding]::new($true))
        $pricingPath = Join-Path $dir 'M365SkuPricing.csv'
        if (-not $NoPriceFile) { [IO.File]::WriteAllText($pricingPath, $PriceCsv, [Text.UTF8Encoding]::new($false)) }
        return [pscustomobject]@{ Dir = $dir; Json = $jsonPath; Csv = $csvPath; Pricing = $pricingPath; Report = (Join-Path $dir 'report.md'); Eol = $Eol }
    }

    function Invoke-Tool {
        param([Parameter(Mandatory)][object]$Fixture, [switch]$Apply, [string]$ReportPath)
        $arguments = @{ CsvPath = $Fixture.Csv; SkuDataPath = $Fixture.Json; PricingPath = $Fixture.Pricing }
        if ($Apply) { $arguments['Apply'] = $true }
        if ($ReportPath) { $arguments['ReportPath'] = $ReportPath }
        return (& $script:toolPath @arguments 6>$null 3>$null)
    }

    function Invoke-ToolWithWarnings {
        # Result object plus the warning messages, for the tests that read what the tool says about a skipped row.
        param([Parameter(Mandatory)][object]$Fixture, [switch]$Apply, [string]$ReportPath)
        $arguments = @{ CsvPath = $Fixture.Csv; SkuDataPath = $Fixture.Json; PricingPath = $Fixture.Pricing }
        if ($Apply) { $arguments['Apply'] = $true }
        if ($ReportPath) { $arguments['ReportPath'] = $ReportPath }
        $output = @(& $script:toolPath @arguments 3>&1 6>$null)
        return [pscustomobject]@{
            Result = @($output | Where-Object { $_ -isnot [Management.Automation.WarningRecord] })[-1]
            Warnings = @($output | Where-Object { $_ -is [Management.Automation.WarningRecord] } | ForEach-Object { $_.Message })
        }
    }

    function New-PriceCsv {
        # A price list: the standard header, then the given lines (CR LF).
        param([string[]]$Line)
        return ('SkuPartNumber,MonthlyPriceEUR' + "`r`n" + (($Line -join "`r`n") + "`r`n"))
    }

    function Read-Fixture { param([string]$Path) return [IO.File]::ReadAllText($Path, [Text.UTF8Encoding]::new($false, $true)) }
    function Get-Hash { param([string]$Path) return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash }
    function Get-InputHash {
        # The three inputs of a fixture as one string, to prove none of them changed.
        param([Parameter(Mandatory)][object]$Fixture)
        return ((@($Fixture.Json, $Fixture.Csv, $Fixture.Pricing) | ForEach-Object { Get-Hash $_ }) -join '|')
    }
    function Get-StrayFile {
        # Anything in the fixture folder besides the fixture's own files (a leftover temporary file would show here).
        param([Parameter(Mandatory)][string]$Directory)
        return @(Get-ChildItem -LiteralPath $Directory -File | Where-Object { $_.Name -notin @('M365SkuData.json', 'licensing.csv', 'M365SkuPricing.csv') })
    }
    function Get-Line { param([string]$Text) return @([regex]::Split($Text, '(?<=\n)') | Where-Object { $_ -ne '' }) }
    function Get-ThrownMessage {
        # The message of the first terminating error the script block raises, or $null when it completes.
        param([Parameter(Mandatory)][scriptblock]$Script)
        try { & $Script | Out-Null; return $null } catch { return $_.Exception.Message }
    }
    function Test-RawInvisible {
        # Independent oracle for the tests: a control, format, line/paragraph separator or surrogate half. A line feed is allowed (the report joins lines with it).
        param([AllowNull()][string]$Text)
        if ([string]::IsNullOrEmpty($Text)) { return $false }
        return [regex]::IsMatch($Text.Replace("`n", ''), '[\p{Cc}\p{Cf}\p{Zl}\p{Zp}\p{Cs}]')
    }

    # The tool's own functions and $script: constants, loaded by AST so its self-check can be called directly.
    $tokens = $null
    $parseErrors = $null
    $ast = [Management.Automation.Language.Parser]::ParseFile((Resolve-Path $script:toolPath).Path, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw "The tool does not parse: $($parseErrors[0].Message)" }
    $pieces = foreach ($statement in $ast.EndBlock.Statements) {
        $isFunction = $statement -is [Management.Automation.Language.FunctionDefinitionAst]
        $isConstant = $statement -is [Management.Automation.Language.AssignmentStatementAst] -and $statement.Left.Extent.Text.StartsWith('$script:')
        if ($isFunction -or $isConstant) { $statement.Extent.Text }
    }
    . ([scriptblock]::Create($pieces -join "`n"))
}

Describe 'Update-SkuFriendlyNames -- report only' {
    It 'writes nothing without -Apply: the catalogue file hash is unchanged and no stray file appears' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'ALPHA' 'Alpha Product'), (New-CsvRow 'BETA' 'Beta Product'))
        $before = Get-Hash $fixture.Json

        $result = Invoke-Tool $fixture

        Get-Hash $fixture.Json | Should -Be $before
        $result.Applied | Should -BeFalse
        @($result.Added).Count | Should -Be 1
        $result.Added[0].Sku | Should -Be 'ALPHA'
        $result.Added[0].Name | Should -Be 'Alpha Product'
        @(Get-StrayFile $fixture.Dir).Count | Should -Be 0
    }

    It 'reports row and id counts (several CSV rows per id count once)' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'BETA' 'Beta Product'), (New-CsvRow 'BETA' 'Beta Product'), (New-CsvRow 'ZETA' 'Zeta Product'))
        $result = Invoke-Tool $fixture
        $result.CsvRowCount | Should -Be 3
        $result.CsvIdCount | Should -Be 2
    }

    It 'with -Apply but nothing to add: Applied is false and the file is not rewritten' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'BETA' 'Beta Product'))
        $before = Get-Hash $fixture.Json
        (Invoke-Tool $fixture -Apply).Applied | Should -BeFalse
        Get-Hash $fixture.Json | Should -Be $before
    }
}

Describe 'Update-SkuFriendlyNames -- where an addition lands' {
    It 'a key sorting first goes to the top of the block, with its comma' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'ALPHA' 'Alpha Product'))
        $expected = (ConvertTo-Eol $script:baseJson $script:crlf).Replace('    "BETA": "Beta Product",', '    "ALPHA": "Alpha Product",' + $script:crlf + '    "BETA": "Beta Product",')

        (Invoke-Tool $fixture -Apply).Applied | Should -BeTrue

        Read-Fixture $fixture.Json | Should -BeExactly $expected
    }

    It 'a key sorting in the middle goes between its neighbours' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'EPSILON' 'Epsilon Product'))
        $expected = (ConvertTo-Eol $script:baseJson $script:crlf).Replace('    "GAMMA": "Gamma Product",', '    "EPSILON": "Epsilon Product",' + $script:crlf + '    "GAMMA": "Gamma Product",')

        (Invoke-Tool $fixture -Apply).Applied | Should -BeTrue

        Read-Fixture $fixture.Json | Should -BeExactly $expected
    }

    It 'a key sorting last goes before the closing brace: the old last entry gains a comma, the new one has none' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'ZULU' 'Zulu Product'))
        $expected = (ConvertTo-Eol $script:baseJson $script:crlf).Replace('    "ZETA": "Zeta Product"', '    "ZETA": "Zeta Product",' + $script:crlf + '    "ZULU": "Zulu Product"')

        (Invoke-Tool $fixture -Apply).Applied | Should -BeTrue

        Read-Fixture $fixture.Json | Should -BeExactly $expected
    }

    It 'first, middle and last together: block order is the ordinal ignore-case order and the JSON parses' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'ZULU' 'Zulu Product'), (New-CsvRow 'EPSILON' 'Epsilon Product'), (New-CsvRow 'ALPHA' 'Alpha Product'))

        $result = Invoke-Tool $fixture -Apply

        $result.Applied | Should -BeTrue
        $parsed = (Read-Fixture $fixture.Json) | ConvertFrom-Json -AsHashtable
        (@($parsed['skuFriendlyNames'].Keys) -join '|') | Should -BeExactly 'ALPHA|BETA|DELTA|EPSILON|GAMMA|MULTI_APP|O365_w/o Teams Bundle_M3|ONLY_HERE|ZETA|ZULU'
    }

    It 'sorts case-insensitively (a lower-case key lands beside its upper-case neighbours, not after Z)' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'gamma_b' 'Gamma B'))
        [void](Invoke-Tool $fixture -Apply)
        $keys = @(((Read-Fixture $fixture.Json) | ConvertFrom-Json -AsHashtable)['skuFriendlyNames'].Keys)
        $keys.IndexOf('gamma_b') | Should -Be ($keys.IndexOf('GAMMA') + 1)
    }

    It 'an unsorted block gets the new key before the closing brace, whatever its sorted position' {
        $unsorted = $script:baseJson.Replace('    "BETA": "Beta Product",' + "`n" + '    "DELTA": "Delta Product",', '    "DELTA": "Delta Product",' + "`n" + '    "BETA": "Beta Product",')
        $fixture = New-Fixture -Rows @((New-CsvRow 'AAA_NEW' 'Triple A')) -Json $unsorted
        $expected = (ConvertTo-Eol $unsorted $script:crlf).Replace('    "ZETA": "Zeta Product"', '    "ZETA": "Zeta Product",' + $script:crlf + '    "AAA_NEW": "Triple A"')

        (Invoke-Tool $fixture -Apply).Applied | Should -BeTrue

        Read-Fixture $fixture.Json | Should -BeExactly $expected
    }

    It 'several additions to an unsorted block keep CSV file order' {
        $unsorted = $script:baseJson.Replace('    "BETA": "Beta Product",' + "`n" + '    "DELTA": "Delta Product",', '    "DELTA": "Delta Product",' + "`n" + '    "BETA": "Beta Product",')
        $fixture = New-Fixture -Rows @((New-CsvRow 'NEW_TWO' 'Two'), (New-CsvRow 'NEW_ONE' 'One')) -Json $unsorted
        [void](Invoke-Tool $fixture -Apply)
        $keys = @(((Read-Fixture $fixture.Json) | ConvertFrom-Json -AsHashtable)['skuFriendlyNames'].Keys)
        ($keys[-2..-1] -join '|') | Should -BeExactly 'NEW_TWO|NEW_ONE'
    }

    It 'an LF file stays LF: no carriage return appears anywhere' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'ALPHA' 'Alpha Product'), (New-CsvRow 'ZULU' 'Zulu Product')) -Eol "`n"
        [void](Invoke-Tool $fixture -Apply)
        $text = Read-Fixture $fixture.Json
        $text.Contains("`r") | Should -BeFalse
        $text | Should -BeExactly ((ConvertTo-Eol $script:baseJson "`n").Replace('    "BETA": "Beta Product",', '    "ALPHA": "Alpha Product",' + "`n" + '    "BETA": "Beta Product",').Replace('    "ZETA": "Zeta Product"', '    "ZETA": "Zeta Product",' + "`n" + '    "ZULU": "Zulu Product"'))
    }

    It 'a CRLF file stays CRLF: every line ending is CR LF' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'ALPHA' 'Alpha Product'), (New-CsvRow 'ZULU' 'Zulu Product')) -Eol $script:crlf
        [void](Invoke-Tool $fixture -Apply)
        $text = Read-Fixture $fixture.Json
        [regex]::Matches($text, '(?<!\r)\n').Count | Should -Be 0
        [regex]::Matches($text, '\r\n').Count | Should -Be ([regex]::Matches((ConvertTo-Eol $script:baseJson $script:crlf), '\r\n').Count + 2)
    }

    It 'takes the line ending from the block''s own entry lines: LF entries inside an otherwise CRLF file get LF additions' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'ALPHA' 'Alpha Product'), (New-CsvRow 'ZULU' 'Zulu Product')) -Eol $script:crlf
        $crlfText = ConvertTo-Eol $script:baseJson $script:crlf
        $entriesStart = $crlfText.IndexOf('  "skuFriendlyNames": {' + $script:crlf) + '  "skuFriendlyNames": {'.Length + $script:crlf.Length
        $entriesEnd = $crlfText.IndexOf('  },' + $script:crlf + '  "suiteIncludes"')
        $mixed = $crlfText.Substring(0, $entriesStart) + $crlfText.Substring($entriesStart, $entriesEnd - $entriesStart).Replace($script:crlf, "`n") + $crlfText.Substring($entriesEnd)
        [IO.File]::WriteAllBytes($fixture.Json, [Text.UTF8Encoding]::new($false).GetBytes($mixed))
        $expected = $mixed.Replace('    "BETA": "Beta Product",', '    "ALPHA": "Alpha Product",' + "`n" + '    "BETA": "Beta Product",').Replace('    "ZETA": "Zeta Product"', '    "ZETA": "Zeta Product",' + "`n" + '    "ZULU": "Zulu Product"')

        (Invoke-Tool $fixture -Apply).Applied | Should -BeTrue

        Read-Fixture $fixture.Json | Should -BeExactly $expected
    }

    It 'a byte-order mark on the catalogue is kept' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'ALPHA' 'Alpha Product')) -Bom
        [void](Invoke-Tool $fixture -Apply)
        $bytes = [IO.File]::ReadAllBytes($fixture.Json)
        ($bytes[0..2] -join ',') | Should -Be '239,187,191'
        ((Read-Fixture $fixture.Json).TrimStart([char]0xFEFF) | ConvertFrom-Json -AsHashtable)['skuFriendlyNames'].Contains('ALPHA') | Should -BeTrue
    }
}

Describe 'Update-SkuFriendlyNames -- what is never touched' {
    It 'never renames an existing key whose CSV name differs; reports it instead' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'DELTA' 'Delta Renamed By Csv'), (New-CsvRow 'ALPHA' 'Alpha Product'))

        $report = Invoke-Tool $fixture
        $applied = Invoke-Tool $fixture -Apply

        @($report.NameDifferences).Count | Should -Be 1
        $report.NameDifferences[0].Sku | Should -Be 'DELTA'
        $report.NameDifferences[0].Catalogue | Should -Be 'Delta Product'
        $report.NameDifferences[0].Csv | Should -Be 'Delta Renamed By Csv'
        $applied.Applied | Should -BeTrue
        $names = ((Read-Fixture $fixture.Json) | ConvertFrom-Json -AsHashtable)['skuFriendlyNames']
        $names['DELTA'] | Should -BeExactly 'Delta Product'
        (Read-Fixture $fixture.Json).Contains('Delta Renamed By Csv') | Should -BeFalse
    }

    It 'never removes a catalogue-only key; lists it and keeps it' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'BETA' 'Beta Product'), (New-CsvRow 'ALPHA' 'Alpha Product'))

        $result = Invoke-Tool $fixture -Apply

        $result.CatalogueOnly | Should -Contain 'ONLY_HERE'
        $result.CatalogueOnly | Should -Not -Contain 'BETA'
        $names = ((Read-Fixture $fixture.Json) | ConvertFrom-Json -AsHashtable)['skuFriendlyNames']
        $names['ONLY_HERE'] | Should -BeExactly 'Catalogue Only Product'
        $names.Count | Should -Be 8
    }

    It 'leaves every other top-level key byte-identical, and changes only the inserted lines plus one comma' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'ALPHA' 'Alpha Product'), (New-CsvRow 'ZULU' 'Zulu Product'))
        $oldText = Read-Fixture $fixture.Json

        [void](Invoke-Tool $fixture -Apply)
        $newText = Read-Fixture $fixture.Json

        $tail = '  "suiteIncludes"'
        $newText.Substring($newText.IndexOf($tail)) | Should -BeExactly $oldText.Substring($oldText.IndexOf($tail))
        $headMarker = '  "skuFriendlyNames"'
        $newText.Substring(0, $newText.IndexOf($headMarker)) | Should -BeExactly $oldText.Substring(0, $oldText.IndexOf($headMarker))
        $difference = @(Compare-Object (Get-Line $oldText) (Get-Line $newText) -CaseSensitive)
        $difference.Count | Should -Be 4
        @($difference | Where-Object SideIndicator -eq '<=').Count | Should -Be 1
        (@($difference | Where-Object SideIndicator -eq '<=')[0].InputObject) | Should -Be ('    "ZETA": "Zeta Product"' + $script:crlf)
    }

    It 'is idempotent: a second -Apply adds nothing and leaves the file as the first left it' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'ZULU' 'Zulu Product'), (New-CsvRow 'EPSILON' 'Epsilon Product'), (New-CsvRow 'ALPHA' 'Alpha Product'))
        $first = Invoke-Tool $fixture -Apply
        $afterFirst = Get-Hash $fixture.Json

        $second = Invoke-Tool $fixture -Apply

        $first.Applied | Should -BeTrue
        $second.Applied | Should -BeFalse
        @($second.Added).Count | Should -Be 0
        Get-Hash $fixture.Json | Should -Be $afterFirst
    }
}

Describe 'Update-SkuFriendlyNames -- matching rules' {
    It 'a NO-BREAK SPACE id matches the catalogue key spelled with a plain space: no addition, no name difference' {
        $nbspId = 'O365_w/o' + $script:nbsp + 'Teams' + $script:nbsp + 'Bundle_M3'
        $nbspName = 'Office 365 E3 (no' + $script:nbsp + 'Teams)'
        $fixture = New-Fixture -Rows @((New-CsvRow $nbspId $nbspName))
        $before = Get-Hash $fixture.Json

        $result = Invoke-Tool $fixture -Apply

        @($result.Added).Count | Should -Be 0
        @($result.NameDifferences).Count | Should -Be 0
        @($result.NearDuplicates).Count | Should -Be 0
        $result.CatalogueOnly | Should -Not -Contain 'O365_w/o Teams Bundle_M3'
        Get-Hash $fixture.Json | Should -Be $before
    }

    It 'a trailing NO-BREAK SPACE, a trailing tab and a zero-width space in an id are all trimmed away before matching' {
        $zero = [string][char]0x200B
        $fixture = New-Fixture -Rows @((New-CsvRow ('BETA' + $script:nbsp) 'Beta Product'), (New-CsvRow ("DELTA`t") 'Delta Product'), (New-CsvRow ('GAM' + $zero + 'MA') 'Gamma Product'))
        $result = Invoke-Tool $fixture
        @($result.Added).Count | Should -Be 0
        @($result.NearDuplicates).Count | Should -Be 0
        $result.CatalogueOnly | Should -Not -Contain 'BETA'
        $result.CatalogueOnly | Should -Not -Contain 'DELTA'
        $result.CatalogueOnly | Should -Not -Contain 'GAMMA'
    }

    It 'matches the id case-insensitively' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'beta' 'Beta Product'))
        $result = Invoke-Tool $fixture
        @($result.Added).Count | Should -Be 0
        @($result.NearDuplicates).Count | Should -Be 0
    }

    It 'a name differing only by a NO-BREAK SPACE is not a name difference' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'BETA' ('Beta' + $script:nbsp + 'Product')))
        @((Invoke-Tool $fixture).NameDifferences).Count | Should -Be 0
    }

    It 'a fold near-duplicate (spaces inside, or a trailing underscore) is reported and not added' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'MULTI_APP_' 'Multi App'), (New-CsvRow 'DEL TA' 'Delta Product'), (New-CsvRow 'ALPHA' 'Alpha Product'))
        $before = Get-Hash $fixture.Json

        $report = Invoke-Tool $fixture
        $applied = Invoke-Tool $fixture -Apply

        @($report.NearDuplicates).Count | Should -Be 2
        $pairs = @($report.NearDuplicates | ForEach-Object { "$($_.CsvId)=>$($_.CatalogueKey)" })
        $pairs | Should -Contain 'MULTI_APP_=>MULTI_APP'
        $pairs | Should -Contain 'DEL TA=>DELTA'
        @($report.Added).Count | Should -Be 1
        $report.Added[0].Sku | Should -Be 'ALPHA'
        $applied.Applied | Should -BeTrue
        $text = Read-Fixture $fixture.Json
        $text.Contains('MULTI_APP_') | Should -BeFalse
        $text.Contains('DEL TA') | Should -BeFalse
        $before | Should -Not -Be (Get-Hash $fixture.Json)
    }

    It 'a catalogue key matched through its fold twin is not also listed as catalogue-only' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'DEL TA' 'Delta Product'), (New-CsvRow 'MULTI_APP_' 'Multi App'))

        $result = Invoke-Tool $fixture

        @($result.NearDuplicates | ForEach-Object { "$($_.CsvId)=>$($_.CatalogueKey)" }) | Should -Contain 'DEL TA=>DELTA'
        $result.CatalogueOnly | Should -Not -Contain 'DELTA'
        $result.CatalogueOnly | Should -Not -Contain 'MULTI_APP'
        $result.CatalogueOnly | Should -Contain 'BETA'
    }

    It 'CSV ids that differ only by case are one id: first spelling kept, names merged, no near-duplicate' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'NEWID' 'First Name'), (New-CsvRow 'newid' 'Second Name'))

        $result = Invoke-Tool $fixture

        $result.CsvIdCount | Should -Be 1
        $result.CsvRowCount | Should -Be 2
        @($result.NearDuplicates).Count | Should -Be 0
        @($result.Added).Count | Should -Be 1
        $result.Added[0].Sku | Should -BeExactly 'NEWID'
        $result.Added[0].Name | Should -Be 'First Name'
        @($result.MultiNameIds).Count | Should -Be 1
        (@($result.MultiNameIds[0].Names) -join '|') | Should -Be 'First Name|Second Name'
    }

    It 'compares a date-like catalogue name as the block''s own text, not as the DateTime ConvertFrom-Json makes of it' {
        $stamp = '2025-01-01T10:00:00Z'
        $json = $script:baseJson.Replace('    "ZETA": "Zeta Product"', '    "STAMPED": "' + $stamp + '",' + "`n" + '    "ZETA": "Zeta Product"')
        $same = New-Fixture -Rows @((New-CsvRow 'STAMPED' $stamp)) -Json $json
        $other = New-Fixture -Rows @((New-CsvRow 'STAMPED' 'Something Else')) -Json $json

        @((Invoke-Tool $same).NameDifferences).Count | Should -Be 0

        $difference = @((Invoke-Tool $other).NameDifferences)
        $difference.Count | Should -Be 1
        $difference[0].Catalogue | Should -BeExactly $stamp
    }

    It 'two new CSV ids that fold to the same key add only the first' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'NEW_THING_' 'New Thing'), (New-CsvRow 'NEW_ THING' 'New Thing Again'))
        $result = Invoke-Tool $fixture
        @($result.Added).Count | Should -Be 1
        $result.Added[0].Sku | Should -Be 'NEW_THING_'
        @($result.NearDuplicates).Count | Should -Be 1
    }

    It 'a multi-name id is added under its FIRST name and reported with every name, in file order' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'NEWID' 'First Name'), (New-CsvRow 'NEWID' 'Second Name'), (New-CsvRow 'NEWID' 'First Name'))

        $report = Invoke-Tool $fixture
        [void](Invoke-Tool $fixture -Apply)

        $report.Added[0].Name | Should -Be 'First Name'
        @($report.MultiNameIds).Count | Should -Be 1
        $report.MultiNameIds[0].Sku | Should -Be 'NEWID'
        (@($report.MultiNameIds[0].Names) -join '|') | Should -Be 'First Name|Second Name'
        ((Read-Fixture $fixture.Json) | ConvertFrom-Json -AsHashtable)['skuFriendlyNames']['NEWID'] | Should -BeExactly 'First Name'
    }

    It 'an existing multi-name id is no name difference when the catalogue holds any of its CSV names' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'GAMMA' 'Gamma Old Name'), (New-CsvRow 'GAMMA' 'Gamma Product'))
        $report = Invoke-Tool $fixture
        @($report.NameDifferences).Count | Should -Be 0
        @($report.MultiNameIds).Count | Should -Be 1
    }

    It 'an existing multi-name id the catalogue matches by neither name is one difference, quoting the first CSV name' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'GAMMA' 'Gamma Alt A'), (New-CsvRow 'GAMMA' 'Gamma Alt B'))
        $report = Invoke-Tool $fixture
        @($report.NameDifferences).Count | Should -Be 1
        $report.NameDifferences[0].Csv | Should -Be 'Gamma Alt A'
    }

    It 'skips rows with a blank id (empty, spaces, NO-BREAK SPACE only)' {
        $fixture = New-Fixture -Rows @((New-CsvRow '' 'Nameless Id'), (New-CsvRow '   ' 'Spaces Id'), (New-CsvRow $script:nbsp 'Nbsp Id'), (New-CsvRow 'BETA' 'Beta Product'))
        $result = Invoke-Tool $fixture
        @($result.Added).Count | Should -Be 0
        $result.CsvIdCount | Should -Be 1
    }

    It 'does not add an id whose CSV rows carry no display name at all' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'NO_NAME' ''))
        $result = Invoke-Tool $fixture
        @($result.Added).Count | Should -Be 0
    }
}

Describe 'Update-SkuFriendlyNames -- JSON escaping' {
    It 'writes non-ASCII as \uXXXX escapes, keeps the file ASCII, and the value round-trips through ConvertFrom-Json' {
        $emoji = [char]::ConvertFromUtf32(0x1F600)
        $name = 'Caf' + [char]0x00E9 + ' Suite ' + $emoji
        $fixture = New-Fixture -Rows @((New-CsvRow 'CAFE_SUITE' $name))

        [void](Invoke-Tool $fixture -Apply)

        $text = Read-Fixture $fixture.Json
        $text.Contains('"CAFE_SUITE": "Caf' + $script:bs + 'u00E9 Suite ' + $script:bs + 'uD83D' + $script:bs + 'uDE00"') | Should -BeTrue
        @([IO.File]::ReadAllBytes($fixture.Json) | Where-Object { $_ -gt 127 }).Count | Should -Be 0
        (($text | ConvertFrom-Json -AsHashtable)['skuFriendlyNames']['CAFE_SUITE']) | Should -BeExactly $name
    }

    It 'escapes a quote and a backslash in both key and name, and they round-trip (a control character never gets this far: it is skipped)' {
        $id = 'ODD"ID' + $script:bs + 'X'
        $name = 'Say "hi"' + $script:bs + 'there now'
        $fixture = New-Fixture -Rows @((New-CsvRow $id $name))

        [void](Invoke-Tool $fixture -Apply)

        $parsed = (Read-Fixture $fixture.Json) | ConvertFrom-Json -AsHashtable
        $parsed['skuFriendlyNames'].Contains($id) | Should -BeTrue
        $parsed['skuFriendlyNames'][$id] | Should -BeExactly $name
        (Read-Fixture $fixture.Json).Contains('"ODD' + $script:bs + '"ID' + $script:bs + $script:bs + 'X"') | Should -BeTrue
    }

    It 'ConvertTo-JsonStringLiteral / ConvertFrom-JsonStringBody are inverses over controls, DEL, quotes, backslashes and astral characters' {
        $sample = "a`b`f`n`r`t" + [char]0x01 + [char]0x7F + '"' + $script:bs + '/' + [char]0x00E9 + [char]::ConvertFromUtf32(0x1F600)
        $literal = ConvertTo-JsonStringLiteral $sample
        @($literal.ToCharArray() | Where-Object { [int]$_ -lt 0x20 -or [int]$_ -gt 0x7E }).Count | Should -Be 0
        ($literal | ConvertFrom-Json) | Should -BeExactly $sample
        ConvertFrom-JsonStringBody $literal.Substring(1, $literal.Length - 2) | Should -BeExactly $sample
    }
}

Describe 'Update-SkuFriendlyNames -- input checks' {
    It 'throws on a header without String_Id and leaves the catalogue alone' {
        $fixture = New-Fixture -RawCsv ("Product_Display_Name,Id,GUID`r`nBeta,BETA,1`r`n")
        $before = Get-Hash $fixture.Json
        { Invoke-Tool $fixture -Apply } | Should -Throw -ExpectedMessage "*has no 'String_Id' column*"
        Get-Hash $fixture.Json | Should -Be $before
    }

    It 'throws on a header without Product_Display_Name' {
        $fixture = New-Fixture -RawCsv ("Name,String_Id,GUID`r`nBeta,BETA,1`r`n")
        { Invoke-Tool $fixture } | Should -Throw -ExpectedMessage "*has no 'Product_Display_Name' column*"
    }

    It 'throws on an empty CSV' {
        $fixture = New-Fixture -RawCsv ''
        { Invoke-Tool $fixture } | Should -Throw -ExpectedMessage '*empty*'
    }

    It 'throws when the CSV or the catalogue does not exist' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'BETA' 'Beta Product'))
        { & $script:toolPath -CsvPath (Join-Path $fixture.Dir 'missing.csv') -SkuDataPath $fixture.Json 6>$null } | Should -Throw -ExpectedMessage '*CSV not found*'
        { & $script:toolPath -CsvPath $fixture.Csv -SkuDataPath (Join-Path $fixture.Dir 'missing.json') 6>$null } | Should -Throw -ExpectedMessage '*Catalogue not found*'
    }

    It 'throws on a catalogue without the skuFriendlyNames key, and on an entry split over several lines, writing nothing' {
        $noBlock = New-Fixture -Rows @((New-CsvRow 'ALPHA' 'Alpha Product')) -Json "{`n  `"other`": {}`n}`n"
        { Invoke-Tool $noBlock -Apply } | Should -Throw -ExpectedMessage "*skuFriendlyNames*"

        $splitJson = "{`n  `"skuFriendlyNames`": {`n    `"A`":`n      `"x`"`n  }`n}`n"
        $split = New-Fixture -Rows @((New-CsvRow 'ALPHA' 'Alpha Product')) -Json $splitJson
        $before = Get-Hash $split.Json
        { Invoke-Tool $split -Apply } | Should -Throw -ExpectedMessage '*Unsupported*'
        Get-Hash $split.Json | Should -Be $before
    }

    It 'refuses a ReportPath that is the CSV or the catalogue, or sits in a missing directory' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'BETA' 'Beta Product'))
        { Invoke-Tool $fixture -ReportPath $fixture.Csv } | Should -Throw -ExpectedMessage '*must not be*'
        { Invoke-Tool $fixture -ReportPath $fixture.Json } | Should -Throw -ExpectedMessage '*must not be*'
        { Invoke-Tool $fixture -ReportPath (Join-Path $fixture.Dir 'nope/report.md') } | Should -Throw -ExpectedMessage '*does not exist*'
    }

    It 'refuses a ReportPath that differs from the CSV or the catalogue only by letter case, leaving both untouched' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'BETA' 'Beta Product'))
        $csvBefore = Get-Hash $fixture.Csv
        $jsonBefore = Get-Hash $fixture.Json

        { Invoke-Tool $fixture -ReportPath (Join-Path $fixture.Dir 'LICENSING.CSV') } | Should -Throw -ExpectedMessage '*must not be*'
        { Invoke-Tool $fixture -ReportPath (Join-Path $fixture.Dir 'M365SKUDATA.JSON') } | Should -Throw -ExpectedMessage '*must not be*'

        Get-Hash $fixture.Csv | Should -Be $csvBefore
        Get-Hash $fixture.Json | Should -Be $jsonBefore
    }

    It 'refuses a ReportPath that names the catalogue or the CSV with a trailing dot or space (Windows ignores them when it writes), leaving both untouched' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'ALPHA' 'Alpha Product'))
        $csvBefore = Get-Hash $fixture.Csv
        $jsonBefore = Get-Hash $fixture.Json
        $spellings = @(
            (Join-Path $fixture.Dir 'M365SkuData.json.'),
            (Join-Path $fixture.Dir 'M365SkuData.json '),
            (Join-Path $fixture.Dir 'M365SkuData.json. '),
            (Join-Path $fixture.Dir 'licensing.csv.'),
            (Join-Path $fixture.Dir 'M365SKUDATA.JSON.'))

        foreach ($spelling in $spellings) {
            { Invoke-Tool $fixture -Apply -ReportPath $spelling } | Should -Throw -ExpectedMessage '*must not be*' -Because "'$spelling' is the same file"
        }

        Get-Hash $fixture.Json | Should -Be $jsonBefore
        Get-Hash $fixture.Csv | Should -Be $csvBefore
    }

    It 'refuses a ReportPath that is the price list, in any spelling, leaving it untouched' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'ALPHA' 'Alpha Product'))
        $pricingBefore = Get-Hash $fixture.Pricing

        { Invoke-Tool $fixture -ReportPath $fixture.Pricing } | Should -Throw -ExpectedMessage '*must not be*price list*'
        { Invoke-Tool $fixture -ReportPath (Join-Path $fixture.Dir 'm365skupricing.CSV.') } | Should -Throw -ExpectedMessage '*must not be*'

        Get-Hash $fixture.Pricing | Should -Be $pricingBefore
    }

    It 'refuses a ReportPath that is an existing directory before anything is written: -Apply has not touched the catalogue' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'ALPHA' 'Alpha Product'))
        $subDirectory = Join-Path $fixture.Dir 'reports'
        [void](New-Item -ItemType Directory -Path $subDirectory)
        $before = Get-Hash $fixture.Json

        { Invoke-Tool $fixture -Apply -ReportPath $subDirectory } | Should -Throw -ExpectedMessage '*is a directory*'
        { Invoke-Tool $fixture -Apply -ReportPath $fixture.Dir } | Should -Throw -ExpectedMessage '*is a directory*'

        Get-Hash $fixture.Json | Should -Be $before -Because 'the catalogue must not be rewritten when the report cannot be'
        @(Get-StrayFile $fixture.Dir).Count | Should -Be 0
    }

    It 'takes named parameters only: a stray third argument cannot bind to -ReportPath, nothing is written' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'ALPHA' 'Alpha Product'))
        $strayReport = Join-Path $fixture.Dir 'stray-report.md'
        $before = Get-Hash $fixture.Json

        { & $script:toolPath -CsvPath $fixture.Csv -SkuDataPath $fixture.Json -PricingPath $fixture.Pricing -Apply $strayReport 6>$null } |
            Should -Throw -ExpectedMessage '*positional parameter*'
        { & $script:toolPath $fixture.Csv $fixture.Json 6>$null } | Should -Throw -ExpectedMessage '*positional parameter*'

        Test-Path -LiteralPath $strayReport | Should -BeFalse
        Get-Hash $fixture.Json | Should -Be $before
    }

    It 'resolves relative CsvPath, SkuDataPath, PricingPath and ReportPath against PowerShell''s location, not the process directory' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'ALPHA' 'Alpha Product')) -PriceCsv ('SkuPartNumber,MonthlyPriceEUR' + "`r`n" + 'ALPHA,1.00' + "`r`n")
        $subDirectory = Join-Path $fixture.Dir 'sub'
        [void](New-Item -ItemType Directory -Path $subDirectory)
        $reportName = "relative-$([guid]::NewGuid().ToString('N')).md"
        $strayReport = Join-Path ([Environment]::CurrentDirectory) $reportName

        Push-Location $subDirectory
        try {
            $result = & $script:toolPath -CsvPath (Join-Path '..' 'licensing.csv') -SkuDataPath (Join-Path '..' 'M365SkuData.json') -PricingPath (Join-Path '..' 'M365SkuPricing.csv') -ReportPath $reportName -Apply 6>$null 3>$null
        } finally {
            Pop-Location
            if (Test-Path -LiteralPath $strayReport) { Remove-Item -LiteralPath $strayReport -Force }
        }

        $result.Applied | Should -BeTrue
        @($result.AddedWithoutPrice).Count | Should -Be 0 -Because 'the relative PricingPath reached the price list that prices ALPHA'
        Test-Path -LiteralPath (Join-Path $subDirectory $reportName) | Should -BeTrue
        (Read-Fixture $fixture.Json).Contains('"ALPHA": "Alpha Product"') | Should -BeTrue
    }

    It 'reads a header whose cells carry surrounding spaces or quoted padding (String_Id  and "String_Id " are String_Id)' {
        $fixture = New-Fixture -RawCsv ('Product_Display_Name , "String_Id " ,GUID' + "`r`n" + 'Alpha Product,ALPHA,1' + "`r`n" + 'Beta Product,BETA,2' + "`r`n")

        $result = Invoke-Tool $fixture

        $result.CsvRowCount | Should -Be 2
        @($result.Added).Count | Should -Be 1
        $result.Added[0].Sku | Should -Be 'ALPHA'
        $result.Added[0].Name | Should -Be 'Alpha Product'
        $result.CatalogueOnly | Should -Not -Contain 'BETA'
    }

    It 'a header that names a column twice after trimming is refused with the file and the cells named, not PowerShell''s own "already present"' {
        $fixture = New-Fixture -RawCsv ('Product_Display_Name,String_Id,String_Id ' + "`r`n" + 'Beta Product,BETA,BETA' + "`r`n")
        $before = Get-Hash $fixture.Json

        $message = Get-ThrownMessage { Invoke-Tool $fixture -Apply }

        $message | Should -Not -BeNullOrEmpty
        $message | Should -BeLike "*names the column 'String_Id' twice (cells 2 and 3)*"
        $message.Contains($fixture.Csv) | Should -BeTrue -Because 'the message must name the CSV'
        $message | Should -Not -BeLike '*already present*'
        Get-Hash $fixture.Json | Should -Be $before
    }

    It 'a header that repeats a name in another letter case is the same refusal' {
        $fixture = New-Fixture -RawCsv ('Product_Display_Name,String_Id,string_id' + "`r`n" + 'Beta Product,BETA,BETA' + "`r`n")
        Get-ThrownMessage { Invoke-Tool $fixture } | Should -BeLike "*names the column 'string_id' twice (cells 2 and 3)*"
    }

    It 'an empty header cell (read as ColumnN) that collides with a real ColumnN is refused and says so' {
        $fixture = New-Fixture -RawCsv ('Product_Display_Name,String_Id,,Column3' + "`r`n" + 'Beta Product,BETA,x,y' + "`r`n")

        $message = Get-ThrownMessage { Invoke-Tool $fixture }

        $message | Should -BeLike "*names the column 'Column3' twice (cells 3 and 4)*empty header cell*"
        $message.Contains($fixture.Csv) | Should -BeTrue
        $message | Should -Not -BeLike '*already present*'
    }

    It 'control: one empty trailing header cell is still fine (it is just a Column3 nobody reads)' {
        $fixture = New-Fixture -RawCsv ('Product_Display_Name,String_Id,' + "`r`n" + 'Alpha Product,ALPHA,' + "`r`n")
        $result = Invoke-Tool $fixture
        @($result.Added).Count | Should -Be 1
        $result.Added[0].Sku | Should -Be 'ALPHA'
    }

    It 'the same duplicate-header refusal reaches the price list as a warning that names the price list file' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'ALPHA' 'Alpha Product')) -PriceCsv ('SkuPartNumber,SkuPartNumber ,MonthlyPriceEUR' + "`r`n" + 'ALPHA,ALPHA,1.00' + "`r`n")

        $run = Invoke-ToolWithWarnings $fixture

        $warning = @($run.Warnings | Where-Object { $_ -like '*price list could not be read*twice*' })
        $warning.Count | Should -Be 1
        $warning[0].Contains($fixture.Pricing) | Should -BeTrue
        (@($run.Result.AddedWithoutPrice) -join '|') | Should -BeExactly 'ALPHA'
    }

    It 'a block whose last entry carries a trailing comma is refused before anything is written when a key would land before that entry' {
        $json = $script:baseJson.Replace('    "ZETA": "Zeta Product"', '    "ZETA": "Zeta Product",')
        $fixture = New-Fixture -Rows @((New-CsvRow 'EPSILON' 'Epsilon Product')) -Json $json
        $before = Get-Hash $fixture.Json

        { Invoke-Tool $fixture } | Should -Not -Throw
        { Invoke-Tool $fixture -Apply } | Should -Throw -ExpectedMessage '*Self-check failed before writing, the catalogue was not touched*unexpected change*'

        Get-Hash $fixture.Json | Should -Be $before
        @(Get-StrayFile $fixture.Dir).Count | Should -Be 0
    }
}

Describe 'Update-SkuFriendlyNames -- a report path can never reach an input, however it is spelled' {
    It 'rejects an empty value for -CsvPath, -SkuDataPath, -PricingPath and -ReportPath at parameter binding, naming the parameter, before anything is read or written' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'ALPHA' 'Alpha Product'))
        $before = Get-InputHash $fixture
        $given = @{ CsvPath = $fixture.Csv; SkuDataPath = $fixture.Json; PricingPath = $fixture.Pricing }

        foreach ($name in @('CsvPath', 'SkuDataPath', 'PricingPath', 'ReportPath')) {
            foreach ($empty in @('', $null)) {
                $arguments = $given.Clone()
                $arguments[$name] = $empty
                { & $script:toolPath @arguments -Apply 6>$null 3>$null } | Should -Throw -ExpectedMessage "*parameter '$name'*" -Because "an empty -$name must be refused by the parameter itself"
            }
        }

        Get-InputHash $fixture | Should -Be $before
        @(Get-StrayFile $fixture.Dir).Count | Should -Be 0
    }

    It 'an empty -PricingPath cannot drop the price list from the guard: an empty -PricingPath with the price list as -ReportPath is refused and the price list is untouched' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'ALPHA' 'Alpha Product'))
        $before = Get-InputHash $fixture

        { & $script:toolPath -CsvPath $fixture.Csv -SkuDataPath $fixture.Json -PricingPath '' -ReportPath $fixture.Pricing -Apply 6>$null 3>$null } |
            Should -Throw -ExpectedMessage "*parameter 'PricingPath'*"
        { & $script:toolPath -CsvPath $fixture.Csv -SkuDataPath $fixture.Json -PricingPath $fixture.Pricing -ReportPath $fixture.Pricing -Apply 6>$null 3>$null } |
            Should -Throw -ExpectedMessage '*must not be the CSV, the catalogue or the price list*'

        Get-InputHash $fixture | Should -Be $before
    }

    It 'refuses every spelling that reaches the catalogue, the CSV or the price list under another name, leaving all three untouched (stream, device, share, junction, other extension)' -Skip:(-not $IsWindows) {
        $fixture = New-Fixture -Rows @((New-CsvRow 'ALPHA' 'Alpha Product'))
        $junction = Join-Path $fixture.Dir 'jn'
        [void](New-Item -ItemType Junction -Path $junction -Target $fixture.Dir)
        $before = Get-InputHash $fixture
        $share = '\\localhost\' + $fixture.Json.Substring(0, 1) + '$' + $fixture.Json.Substring(2)
        $mustEndInMd = '*must end in .md*'
        $spellings = [ordered]@{
            'catalogue stream'              = @{ Path = $fixture.Json + '::$DATA'; Message = $mustEndInMd }
            'catalogue stream, lower case'  = @{ Path = $fixture.Json + '::$data'; Message = $mustEndInMd }
            'CSV stream'                    = @{ Path = $fixture.Csv + '::$DATA'; Message = $mustEndInMd }
            'price list stream'             = @{ Path = $fixture.Pricing + '::$DATA'; Message = $mustEndInMd }
            'report stream'                 = @{ Path = $fixture.Report + '::$DATA'; Message = $mustEndInMd }
            'trailing dot after .md'        = @{ Path = $fixture.Report + '.'; Message = $mustEndInMd }
            'device path to the catalogue'  = @{ Path = '\\.\' + $fixture.Json; Message = $mustEndInMd }
            'admin share to the catalogue'  = @{ Path = $share; Message = $mustEndInMd }
            'junction to the catalogue'     = @{ Path = Join-Path $junction 'M365SkuData.json'; Message = $mustEndInMd }
            'junction to the price list'    = @{ Path = Join-Path $junction 'M365SkuPricing.csv'; Message = $mustEndInMd }
            'junction to the CSV'           = @{ Path = Join-Path $junction 'licensing.csv'; Message = $mustEndInMd }
            'a .txt name'                   = @{ Path = Join-Path $fixture.Dir 'report.txt'; Message = $mustEndInMd }
            'no extension'                  = @{ Path = Join-Path $fixture.Dir 'report'; Message = $mustEndInMd }
            'a named stream on the file'    = @{ Path = $fixture.Json + ':evil.md'; Message = '*must not hold a ''*'' after the drive*' }
        }

        try {
            foreach ($label in $spellings.Keys) {
                $spelling = $spellings[$label]
                { Invoke-Tool $fixture -Apply -ReportPath $spelling.Path } | Should -Throw -ExpectedMessage $spelling.Message -Because "'$label' ($($spelling.Path)) is not a report path"
                Get-InputHash $fixture | Should -Be $before -Because "'$label' must not have changed an input"
            }
        } finally {
            [IO.Directory]::Delete($junction)
        }

        Test-Path -LiteralPath $fixture.Report | Should -BeFalse
        @(Get-StrayFile $fixture.Dir).Count | Should -Be 0
    }

    It 'refuses a report path that is an existing hard link to the catalogue: writing the report would overwrite the catalogue through it' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'ALPHA' 'Alpha Product'))
        [void](New-Item -ItemType HardLink -Path $fixture.Report -Target $fixture.Json)
        $before = Get-InputHash $fixture

        { Invoke-Tool $fixture -Apply -ReportPath $fixture.Report } | Should -Throw -ExpectedMessage '*is a link (HardLink)*'

        Get-InputHash $fixture | Should -Be $before
    }

    It 'control: an ordinary .md path still works, in any letter case, and an existing plain report is overwritten' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'ALPHA' 'Alpha Product'))
        $upper = Join-Path $fixture.Dir 'REPORT.MD'
        [IO.File]::WriteAllText($fixture.Report, 'stale report')

        [void](Invoke-Tool $fixture -ReportPath $fixture.Report)
        [void](Invoke-Tool $fixture -ReportPath $upper)

        Read-Fixture $fixture.Report | Should -Match '## Additions \(1\)'
        Test-Path -LiteralPath $upper | Should -BeTrue
        Read-Fixture $upper | Should -Match '## Additions \(1\)'
    }
}

Describe 'Update-SkuFriendlyNames -- the text block and the parsed block must be the same block' {
    BeforeAll {
        # The tool edits the FIRST "skuFriendlyNames" it finds in the text; ConvertFrom-Json sees the top-level one (the last, when duplicated).
        $script:nested = @(
            '{', '  "wrapper": {', '    "skuFriendlyNames": {', '      "A": "Alpha",', '      "B": "Bravo"', '    }', '  },',
            '  "skuFriendlyNames": {', '      "C": "Charlie",', '      "D": "Delta"', '  }', '}', '') -join "`n"
        $script:nestedFewer = $script:nested.Replace('      "A": "Alpha",' + "`n", '')
        $script:duplicate = @('{', '  "skuFriendlyNames": {', '    "A": "Alpha"', '  },', '  "skuFriendlyNames": {', '    "B": "Bravo"', '  }', '}', '') -join "`n"
        $script:duplicateMore = $script:duplicate.Replace('    "A": "Alpha"', '    "A": "Alpha",' + "`n" + '    "A2": "Alpha Two"')
    }

    It 'a nested block earlier in the file with the same entry count: the self-check sees the parser and the text disagree, nothing is written' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'NEWID' 'New Name')) -Json $script:nested
        $before = Get-Hash $fixture.Json
        { Invoke-Tool $fixture -Apply } | Should -Throw -ExpectedMessage '*Self-check failed before writing*the JSON parser sees 2 entries in the block, the text holds 3*'
        Get-Hash $fixture.Json | Should -Be $before
    }

    It 'a nested block earlier in the file with a different entry count: refused up front, even without -Apply' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'NEWID' 'New Name')) -Json $script:nestedFewer
        $before = Get-Hash $fixture.Json
        { Invoke-Tool $fixture } | Should -Throw -ExpectedMessage '*holds 1 entries but the parsed JSON holds 2; refusing to continue*'
        Get-Hash $fixture.Json | Should -Be $before
    }

    It 'a duplicate top-level block with the same entry count: the self-check sees the parser and the text disagree, nothing is written' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'NEWID' 'New Name')) -Json $script:duplicate
        $before = Get-Hash $fixture.Json
        { Invoke-Tool $fixture -Apply } | Should -Throw -ExpectedMessage '*Self-check failed before writing*the JSON parser sees 1 entries in the block, the text holds 2*'
        Get-Hash $fixture.Json | Should -Be $before
    }

    It 'a duplicate top-level block with a different entry count: refused up front, even without -Apply' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'NEWID' 'New Name')) -Json $script:duplicateMore
        $before = Get-Hash $fixture.Json
        { Invoke-Tool $fixture } | Should -Throw -ExpectedMessage '*holds 2 entries but the parsed JSON holds 1; refusing to continue*'
        Get-Hash $fixture.Json | Should -Be $before
    }
}

Describe 'Update-SkuFriendlyNames -- control characters are never written' {
    BeforeAll {
        $script:controlRows = @(
            (New-CsvRow ('LINE' + "`n" + 'BREAK') 'Line Break Product'),
            (New-CsvRow ('BELL' + [char]0x07 + 'ID') 'Bell Product'),
            (New-CsvRow 'TAB_NAME' ('Tab' + "`t" + 'Name')),
            (New-CsvRow 'CR_NAME' ('Cr' + "`r" + 'Name')),
            (New-CsvRow 'ESC_NAME' ('Esc' + [char]0x1B + '[31m')),
            (New-CsvRow 'TAB_NAME_OK' ('Tab' + "`t" + 'Bad')),
            (New-CsvRow 'TAB_NAME_OK' 'Clean Name'),
            (New-CsvRow 'ALPHA' 'Alpha Product'))
    }

    It 'adds only the clean rows and the clean name of a mixed id; every other row is skipped and listed with its control characters shown as \uXXXX' {
        $fixture = New-Fixture -Rows $script:controlRows

        $run = Invoke-ToolWithWarnings $fixture -Apply

        $run.Result.Applied | Should -BeTrue
        (@($run.Result.Added | ForEach-Object { "$($_.Sku)=$($_.Name)" }) -join '|') | Should -BeExactly 'TAB_NAME_OK=Clean Name|ALPHA=Alpha Product'
        $skipped = @($run.Result.Skipped | ForEach-Object { "$($_.Sku) :: $($_.Reason)" })
        $skipped | Should -Contain ('LINE' + $script:bs + 'u000ABREAK :: the id holds a control or invisible formatting character')
        $skipped | Should -Contain ('BELL' + $script:bs + 'u0007ID :: the id holds a control or invisible formatting character')
        $skipped | Should -Contain 'TAB_NAME :: a display name holds a control or invisible formatting character and was dropped'
        $skipped | Should -Contain 'TAB_NAME :: the CSV carries no usable display name for it'
        $skipped | Should -Contain 'CR_NAME :: a display name holds a control or invisible formatting character and was dropped'
        $skipped | Should -Contain 'ESC_NAME :: a display name holds a control or invisible formatting character and was dropped'
        $skipped | Should -Contain 'TAB_NAME_OK :: a display name holds a control or invisible formatting character and was dropped'
        @($run.Result.Skipped | Where-Object { $_.Reason -like '*no usable display name*' }).Count | Should -Be 3
        $text = Read-Fixture $fixture.Json
        foreach ($leftOut in 'LINE', 'BELL', 'TAB_NAME"', 'CR_NAME', 'ESC_NAME', 'Bad') { $text.Contains($leftOut) | Should -BeFalse -Because "'$leftOut' must not be written" }
        $names = ($text | ConvertFrom-Json -AsHashtable)['skuFriendlyNames']
        $names['TAB_NAME_OK'] | Should -BeExactly 'Clean Name'
        $names.Count | Should -Be 9
        @($run.Warnings | Where-Object { $_ -match '\p{Cc}' }).Count | Should -Be 0
        @($run.Warnings | Where-Object { $_.Contains('LINE' + $script:bs + 'u000ABREAK') }).Count | Should -BeGreaterThan 0
    }

    It 'lists the skipped rows in the Markdown report without a raw control character' {
        $fixture = New-Fixture -Rows $script:controlRows

        [void](Invoke-ToolWithWarnings $fixture -ReportPath $fixture.Report)

        $report = Read-Fixture $fixture.Report
        $report | Should -Match '## Skipped rows and names \(9\)'
        $report | Should -Not -Match 'Skipped, not added'
        $report.Contains('| LINE' + $script:bs + $script:bs + 'u000ABREAK | the id holds a control or invisible formatting character |') | Should -BeTrue -Because 'the cell writes the escape the tool shows for a control character with its backslash doubled, which a renderer prints as one'
        [regex]::IsMatch($report, '[\x00-\x09\x0B-\x1F\x7F]') | Should -BeFalse
    }

    It 'says in the report that the section also lists names dropped from ids that were added or matched (J)' {
        $fixture = New-Fixture -Rows $script:controlRows

        [void](Invoke-ToolWithWarnings $fixture -ReportPath $fixture.Report)

        Read-Fixture $fixture.Report | Should -Match 'display names dropped from ids that were added or matched'
    }

    It 'lists a skipped id once however many rows repeat it, in the result, the warnings and the report (MX7)' {
        $fixture = New-Fixture -Rows @(
            (New-CsvRow ('BELL' + [char]0x07 + 'ID') 'Bell One'),
            (New-CsvRow ('BELL' + [char]0x07 + 'ID') 'Bell Two'),
            (New-CsvRow ('BELL' + [char]0x07 + 'ID') 'Bell Three'),
            (New-CsvRow 'TAB_NAME' ('Tab' + "`t" + 'Bad')),
            (New-CsvRow 'TAB_NAME' ('Tab' + "`t" + 'Bad')),
            (New-CsvRow 'ALPHA' 'Alpha Product'))

        $run = Invoke-ToolWithWarnings $fixture -ReportPath $fixture.Report

        @($run.Result.Skipped | Where-Object { $_.Sku -ceq ('BELL' + $script:bs + 'u0007ID') }).Count | Should -Be 1
        @($run.Result.Skipped | Where-Object { $_.Sku -ceq 'TAB_NAME' -and $_.Reason -like '*dropped' }).Count | Should -Be 1
        @($run.Warnings | Where-Object { $_.Contains('BELL' + $script:bs + 'u0007ID') }).Count | Should -Be 1
        $report = Read-Fixture $fixture.Report
        [regex]::Matches($report, [regex]::Escape('| BELL' + $script:bs + $script:bs + 'u0007ID |')).Count | Should -Be 1
    }

    It 'a catalogue entry whose CSV name holds a control character is still matched: not catalogue-only, not a name difference' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'GAMMA' ('Gamma' + "`t" + 'Product')))

        $run = Invoke-ToolWithWarnings $fixture

        $run.Result.CatalogueOnly | Should -Not -Contain 'GAMMA'
        @($run.Result.NameDifferences).Count | Should -Be 0
        @($run.Result.Skipped).Count | Should -Be 1
    }
}

Describe 'Update-SkuFriendlyNames -- invisible formatting characters are never written either (Cf, Zl, Zp)' {
    BeforeAll {
        $script:tagA = [char]::ConvertFromUtf32(0xE0041)
        $script:invisibleRows = @(
            (New-CsvRow ('RLO' + [char]0x202E + 'ID') 'Rlo Product'),
            (New-CsvRow ('SEP' + [char]0x2028 + 'ID') 'Line Separator Product'),
            (New-CsvRow ('ZWJ' + [char]0x200D + 'ID') 'Joiner Product'),
            (New-CsvRow ('TAG' + $script:tagA + 'ID') 'Tag Product'),
            (New-CsvRow 'PARA_NAME' ('Para' + [char]0x2029 + 'Bad')),
            (New-CsvRow 'PARA_NAME' 'Para Clean'),
            (New-CsvRow 'SOFT_NAME' ('Soft' + [char]0x00AD + 'Hyphen')),
            (New-CsvRow 'TAGGED_NAME' ('Tagged' + $script:tagA)),
            (New-CsvRow 'ALPHA' 'Alpha Product'))
    }

    It 'skips an id holding a bidi override, a line separator, a joiner or a tag character, and drops a name holding a paragraph separator, a soft hyphen or a tag character' {
        $fixture = New-Fixture -Rows $script:invisibleRows

        $run = Invoke-ToolWithWarnings $fixture -Apply

        $run.Result.Applied | Should -BeTrue
        (@($run.Result.Added | ForEach-Object { "$($_.Sku)=$($_.Name)" }) -join '|') | Should -BeExactly 'PARA_NAME=Para Clean|ALPHA=Alpha Product'
        $skipped = @($run.Result.Skipped | ForEach-Object { "$($_.Sku) :: $($_.Reason)" })
        $idReason = 'the id holds a control or invisible formatting character'
        $nameReason = 'a display name holds a control or invisible formatting character and was dropped'
        $skipped | Should -Contain ('RLO' + $script:bs + 'u202EID :: ' + $idReason)
        $skipped | Should -Contain ('SEP' + $script:bs + 'u2028ID :: ' + $idReason)
        $skipped | Should -Contain ('ZWJ' + $script:bs + 'u200DID :: ' + $idReason)
        $skipped | Should -Contain ('TAG' + $script:bs + 'uDB40' + $script:bs + 'uDC41ID :: ' + $idReason) -Because 'an astral tag character is shown as its two UTF-16 escapes'
        $skipped | Should -Contain ('PARA_NAME :: ' + $nameReason)
        $skipped | Should -Contain ('SOFT_NAME :: ' + $nameReason)
        $skipped | Should -Contain ('TAGGED_NAME :: ' + $nameReason)
        $skipped | Should -Contain 'SOFT_NAME :: the CSV carries no usable display name for it'
        $skipped | Should -Contain 'TAGGED_NAME :: the CSV carries no usable display name for it'
        $skipped | Should -Not -Contain 'PARA_NAME :: the CSV carries no usable display name for it'
        $skipped.Count | Should -Be 9
        $text = Read-Fixture $fixture.Json
        $names = $text | ConvertFrom-Json -AsHashtable
        $names['skuFriendlyNames']['PARA_NAME'] | Should -BeExactly 'Para Clean'
        $names['skuFriendlyNames'].Count | Should -Be 9 -Because 'seven catalogue entries plus PARA_NAME and ALPHA'
        foreach ($leftOut in 'RLO', 'SEP', 'ZWJ', 'TAG', 'SOFT', 'Tagged', 'Para Bad') { $text.Contains($leftOut) | Should -BeFalse -Because "'$leftOut' must not be written" }
        @([IO.File]::ReadAllBytes($fixture.Json) | Where-Object { $_ -gt 127 }).Count | Should -Be 0
    }

    It 'neither the warnings nor the Markdown report carry a raw invisible character: they are all shown as escapes' {
        $fixture = New-Fixture -Rows $script:invisibleRows

        $run = Invoke-ToolWithWarnings $fixture -ReportPath $fixture.Report

        $run.Warnings.Count | Should -BeGreaterThan 0
        foreach ($warning in $run.Warnings) { Test-RawInvisible $warning | Should -BeFalse -Because "warning '$warning' must show the characters as escapes" }
        $report = Read-Fixture $fixture.Report
        Test-RawInvisible $report | Should -BeFalse
        $report | Should -Match '## Skipped rows and names \(9\)'
        $report.Contains('| RLO' + $script:bs + $script:bs + 'u202EID |') | Should -BeTrue
    }

    It 'Get-VisibleText / Test-InvisibleCharacter: Cc, Cf, Zl, Zp (BMP and astral) are escaped, an accent, a NO-BREAK SPACE and an emoji are not' {
        $emoji = [char]::ConvertFromUtf32(0x1F600)
        $plain = 'Caf' + [char]0x00E9 + ' ' + $script:nbsp + $emoji
        Get-VisibleText $plain | Should -BeExactly $plain
        Test-InvisibleCharacter $plain | Should -BeFalse
        Test-InvisibleCharacter $null | Should -BeFalse
        Test-InvisibleCharacter '' | Should -BeFalse

        $cases = @(
            @{ Text = 'a' + [char]0x202E + 'b'; Shown = 'a' + $script:bs + 'u202Eb' },
            @{ Text = 'a' + [char]0x2028 + 'b'; Shown = 'a' + $script:bs + 'u2028b' },
            @{ Text = 'a' + [char]0x2029 + 'b'; Shown = 'a' + $script:bs + 'u2029b' },
            @{ Text = 'a' + [char]0x00AD + 'b'; Shown = 'a' + $script:bs + 'u00ADb' },
            @{ Text = 'a' + [char]0x0085 + 'b'; Shown = 'a' + $script:bs + 'u0085b' },
            @{ Text = 'a' + $script:tagA + 'b'; Shown = 'a' + $script:bs + 'uDB40' + $script:bs + 'uDC41b' })
        foreach ($case in $cases) {
            Test-InvisibleCharacter $case.Text | Should -BeTrue
            Get-VisibleText $case.Text | Should -BeExactly $case.Shown
        }
    }
}

Describe 'Update-SkuFriendlyNames -- Markdown report' {
    It 'lists every section, escapes pipes, and does not change the catalogue in report-only mode' {
        $fixture = New-Fixture -Rows @(
            (New-CsvRow 'ALPHA' 'Alpha | Product'),
            (New-CsvRow 'DELTA' 'Delta Renamed'),
            (New-CsvRow 'MULTI_APP_' 'Multi App'),
            (New-CsvRow 'GAMMA' 'Gamma Product'),
            (New-CsvRow 'GAMMA' 'Gamma Other'))
        $before = Get-Hash $fixture.Json

        $result = Invoke-Tool $fixture -ReportPath $fixture.Report

        Get-Hash $fixture.Json | Should -Be $before
        $report = Read-Fixture $fixture.Report
        $report | Should -Match '## Additions \(1\)'
        $report | Should -Match '## Near-duplicate ids, not added \(1\)'
        $report | Should -Match '## Name differences, existing entries left as they are \(1\)'
        $report | Should -Match '## Ids with more than one display name \(1\)'
        $report | Should -Match '## Catalogue keys absent from the CSV, kept \(\d+\)'
        $report.Contains('| ALPHA | Alpha \| Product |') | Should -BeTrue
        $report.Contains('| MULTI\_APP\_ | MULTI\_APP |') | Should -BeTrue -Because 'an underscore in a part number is backslash-escaped in a table cell'
        $report.Contains('| DELTA | Delta Product | Delta Renamed |') | Should -BeTrue
        $report.Contains('Gamma Product \/ Gamma Other') | Should -BeTrue -Because 'the separator the tool writes between names goes through the cell function, and a slash is ASCII punctuation like any other character'
        $report.Contains('- `ONLY_HERE`') | Should -BeTrue
        $result.Applied | Should -BeFalse
    }

    It 'states "Applied: no" for a report-only run and "Applied: yes" once -Apply wrote the file, on the summary line (MX6)' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'ALPHA' 'Alpha Product'))

        [void](Invoke-Tool $fixture -ReportPath $fixture.Report)
        $reportOnly = Read-Fixture $fixture.Report
        [void](Invoke-Tool $fixture -Apply -ReportPath $fixture.Report)
        $applied = Read-Fixture $fixture.Report
        [void](Invoke-Tool $fixture -Apply -ReportPath $fixture.Report)
        $nothingToAdd = Read-Fixture $fixture.Report

        $reportOnly.Contains('CSV: `licensing.csv` (1 rows, 1 distinct String_Id). Catalogue: `M365SkuData.json`. Applied: no.') | Should -BeTrue
        $applied.Contains('CSV: `licensing.csv` (1 rows, 1 distinct String_Id). Catalogue: `M365SkuData.json`. Applied: yes.') | Should -BeTrue
        $nothingToAdd | Should -Match 'Applied: no\.'
        $nothingToAdd | Should -Not -Match 'Applied: yes'
    }

    It 'writes the two file names on the summary line as code spans that a backtick in a name cannot close early' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'ALPHA' 'Alpha Product'))
        $result = Invoke-Tool $fixture -ReportPath $fixture.Report

        $markdown = (Format-MarkdownReport -Result $result -CsvName 'tick`name.csv' -CatalogueName 'two``ticks.json') -join "`n"

        $markdown.Contains('CSV: ``tick`name.csv`` (') | Should -BeTrue -Because 'a name holding one backtick needs a two-backtick fence'
        $markdown.Contains('Catalogue: ```two``ticks.json```. Applied:') | Should -BeTrue -Because 'a name holding two backticks needs a three-backtick fence'
    }

    It 'a report that cannot be written AFTER -Apply says the catalogue WAS updated and checked, names the additions, and the result is still emitted (RW)' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'ALPHA' 'Alpha Product'), (New-CsvRow 'ZULU' 'Zulu Product'))
        [IO.File]::WriteAllText($fixture.Report, 'old report')
        (Get-Item -LiteralPath $fixture.Report).IsReadOnly = $true
        $emitted = [Collections.Generic.List[object]]::new()
        try {
            $message = Get-ThrownMessage {
                & $script:toolPath -CsvPath $fixture.Csv -SkuDataPath $fixture.Json -PricingPath $fixture.Pricing -ReportPath $fixture.Report -Apply 3>$null 6>$null | ForEach-Object { $emitted.Add($_) }
            }
        } finally {
            (Get-Item -LiteralPath $fixture.Report).IsReadOnly = $false
        }

        $message | Should -BeLike '*The catalogue WAS updated and checked (2 part number(s) added: ALPHA, ZULU); only the report failed*'
        $message.Contains($fixture.Report) | Should -BeTrue -Because 'the error must name the report file'
        $message | Should -Not -BeLike '*was not changed*'
        $names = ((Read-Fixture $fixture.Json) | ConvertFrom-Json -AsHashtable)['skuFriendlyNames']
        $names['ALPHA'] | Should -BeExactly 'Alpha Product'
        $names['ZULU'] | Should -BeExactly 'Zulu Product'
        Read-Fixture $fixture.Report | Should -BeExactly 'old report'
        @($emitted).Count | Should -Be 1 -Because 'the result object is emitted before the error'
        $emitted[0].Applied | Should -BeTrue
        @($emitted[0].Added).Count | Should -Be 2
        @(Get-StrayFile $fixture.Dir | Where-Object { $_.Name -ne 'report.md' }).Count | Should -Be 0
    }

    It 'a report that cannot be written in a report-only run is named as that, and says the catalogue was not changed' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'ALPHA' 'Alpha Product'))
        [IO.File]::WriteAllText($fixture.Report, 'old report')
        (Get-Item -LiteralPath $fixture.Report).IsReadOnly = $true
        $before = Get-Hash $fixture.Json
        try {
            $message = Get-ThrownMessage { Invoke-Tool $fixture -ReportPath $fixture.Report }
        } finally {
            (Get-Item -LiteralPath $fixture.Report).IsReadOnly = $false
        }

        $message | Should -BeLike "*The report could not be written to '*report.md'*The catalogue was not changed.*"
        $message | Should -Not -BeLike '*WAS updated*'
        Get-Hash $fixture.Json | Should -Be $before
    }
}

Describe 'Update-SkuFriendlyNames -- Markdown cells cannot carry markup: ampersand and angle brackets HTML-encoded, every other ASCII punctuation character backslash-escaped' {
    BeforeAll {
        # The characters, derived from the code points and never from the tool's pattern. 0x21-0x7E without letters and digits is the 32
        # ASCII punctuation characters; '&', '<' and '>' are HTML-encoded and the other 29 get a backslash.
        $script:punctuation = @(0x21..0x7E | Where-Object { -not [char]::IsLetterOrDigit([char]$_) } | ForEach-Object { [string][char]$_ })
        $script:escapedCharacters = @(0x21..0x7E | Where-Object { -not [char]::IsLetterOrDigit([char]$_) -and $_ -notin 0x26, 0x3C, 0x3E } | ForEach-Object { [string][char]$_ })
        $script:htmlEncoded = [ordered]@{ '&' = '&amp;'; '<' = '&lt;'; '>' = '&gt;' }

        # Two readers of a cell, written from the CommonMark rules and not from the tool's code. Read-MarkdownCell reads a cell the
        # way a renderer does, one pass from left to right: a backslash before an ASCII punctuation character is that character, and
        # the three entities the tool writes are '&', '<' and '>' again. Test-InertMarkdownCell says whether anything in a cell is
        # still live: it may hold only a backslash-escaped ASCII punctuation character, one of those three entities, or a character
        # that is neither ASCII punctuation nor a line break, so any bare punctuation character (a bracket, a brace, a tilde, a dollar,
        # a colon, a dot, an ampersand, an angle bracket ...) or line break fails it.
        function Read-MarkdownCell {
            param([Parameter(Mandatory)][AllowEmptyString()][string]$Cell)
            return [regex]::Replace($Cell, '\\(?<escaped>[!-/:-@\[-`{-~])|&(?<entity>lt|gt|amp);', {
                    param($match)
                    if ($match.Groups['escaped'].Success) { return $match.Groups['escaped'].Value }
                    $entities = @{ lt = '<'; gt = '>'; amp = '&' }
                    return $entities[$match.Groups['entity'].Value]
                })
        }
        function Test-InertMarkdownCell {
            param([Parameter(Mandatory)][AllowEmptyString()][string]$Cell)
            return [regex]::IsMatch($Cell, '\A(?:\\[!-/:-@\[-`{-~]|&(?:lt|gt|amp);|[^!-/:-@\[-`{-~\r\n])*\z')
        }

        # The cells the tool writes for some names, handed to PowerShell's own renderer in ONE table (so a name can reach a row or the
        # table tag it does not belong to). Returns the HTML and, per name, the cells of its row with their entities decoded.
        function Get-RenderedNameRow {
            param([Parameter(Mandatory)][string[]]$Name, [Parameter(Mandatory)][string]$Directory)
            $lines = [Collections.Generic.List[string]]::new()
            $lines.Add('| String_Id | Name |')
            $lines.Add('| --- | --- |')
            for ($index = 0; $index -lt $Name.Count; $index++) { $lines.Add('| ID' + $index + ' | ' + (ConvertTo-MarkdownCell $Name[$index]) + ' |') }
            $markdownPath = Join-Path $Directory ([guid]::NewGuid().ToString('N') + '.md')
            [IO.File]::WriteAllText($markdownPath, ($lines -join "`n") + "`n", [Text.UTF8Encoding]::new($false))
            $html = (ConvertFrom-Markdown -LiteralPath $markdownPath).Html
            $body = [regex]::Match($html, '(?s)<tbody>(.*?)</tbody>')
            if (-not $body.Success) { throw "The renderer made no table body from: $html" }
            $rows = foreach ($row in ($body.Groups[1].Value -split '</tr>' | Where-Object { $_ -match '<td' })) {
                [pscustomobject]@{ Cells = [string[]]@([regex]::Matches($row, '(?s)<td>(.*?)</td>') | ForEach-Object { [Net.WebUtility]::HtmlDecode($_.Groups[1].Value) }) }
            }
            return [pscustomobject]@{ Html = $html; Rows = @($rows) }
        }
    }

    It 'HTML-encodes ampersand, less-than and greater-than, then escapes pipes and folds the CR LF into one space' {
        ConvertTo-MarkdownCell "a & b <c> | d`r`ne" | Should -BeExactly 'a &amp; b &lt;c&gt; \| d e'
    }

    It 'encodes an ampersand once: an existing amp entity in the text comes out as literal text, its semicolon backslash-escaped like any punctuation' {
        ConvertTo-MarkdownCell '&amp;' | Should -BeExactly '&amp;amp\;'
        ConvertTo-MarkdownCell '&lt;' | Should -BeExactly '&amp;lt\;'
    }

    It 'a Markdown link, an image or an attribute block in a name comes out as literal text: its punctuation is backslash-escaped, so nothing is fetched, linked, styled or scripted' {
        ConvertTo-MarkdownCell '![x](https://host/pixel)' | Should -BeExactly '\!\[x\]\(https\:\/\/host\/pixel\)'
        ConvertTo-MarkdownCell '[a](https://h)' | Should -BeExactly '\[a\]\(https\:\/\/h\)'
        ConvertTo-MarkdownCell '![x][ref]' | Should -BeExactly '\!\[x\]\[ref\]'
        ConvertTo-MarkdownCell '<img src="https://host/pixel"> <https://h/x>' | Should -BeExactly '&lt;img src\=\"https\:\/\/host\/pixel\"&gt; &lt;https\:\/\/h\/x&gt;'
        ConvertTo-MarkdownCell 'Beta {style="display:none"}' | Should -BeExactly 'Beta \{style\=\"display\:none\"\}'
        ConvertTo-MarkdownCell 'Name {onclick="alert(1)"}' | Should -BeExactly 'Name \{onclick\=\"alert\(1\)\"\}'
        ConvertTo-MarkdownCell '{.cls}' | Should -BeExactly '\{\.cls\}'
        ConvertTo-MarkdownCell '~~struck~~' | Should -BeExactly '\~\~struck\~\~'
        ConvertTo-MarkdownCell 'H~2~O ^sup^ ==mark== ++ins++ $x$' | Should -BeExactly 'H\~2\~O \^sup\^ \=\=mark\=\= \+\+ins\+\+ \$x\$'
    }

    It 'a backslash in the name is escaped once, and before anything else: the backslash added for a later character is never doubled' {
        ConvertTo-MarkdownCell 'a\b' | Should -BeExactly 'a\\b'
        ConvertTo-MarkdownCell 'tail\' | Should -BeExactly 'tail\\'
        ConvertTo-MarkdownCell '\\' | Should -BeExactly '\\\\'
        ConvertTo-MarkdownCell '\[' | Should -BeExactly '\\\['
        ConvertTo-MarkdownCell '\|' | Should -BeExactly '\\\|'
        ConvertTo-MarkdownCell '\&' | Should -BeExactly '\\&amp;'
        ConvertTo-MarkdownCell '\{' | Should -BeExactly '\\\{'
        ConvertTo-MarkdownCell ('LINE' + $script:bs + 'u000ABREAK') | Should -BeExactly ('LINE' + $script:bs + $script:bs + 'u000ABREAK')
    }

    It 'each of the 29 ASCII punctuation characters other than ampersand, less-than and greater-than gets its own backslash, and those three are HTML-encoded instead' {
        $script:punctuation.Count | Should -Be 32 -Because '0x21-0x7E is 94 characters, 62 of them letters and digits'
        $script:escapedCharacters.Count | Should -Be 29 -Because 'the 32 punctuation characters without ampersand, less-than and greater-than'
        foreach ($char in $script:escapedCharacters) {
            ConvertTo-MarkdownCell ('a' + $char + 'b') | Should -BeExactly ('a' + $script:bs + $char + 'b') -Because "'$char' is ASCII punctuation"
        }
        foreach ($char in $script:htmlEncoded.Keys) {
            ConvertTo-MarkdownCell ('a' + $char + 'b') | Should -BeExactly ('a' + $script:htmlEncoded[$char] + 'b') -Because "'$char' is HTML-encoded, not backslash-escaped"
        }
        ConvertTo-MarkdownCell '`code` *bold* _em_' | Should -BeExactly '\`code\` \*bold\* \_em\_'
    }

    It 'an ordinary licence name stays readable: letters, digits and spaces are untouched, and the rendered text is the name' {
        $plain = -join @(0x30..0x39 + 0x41..0x5A + 0x61..0x7A + 0x20 | ForEach-Object { [char]$_ })
        ConvertTo-MarkdownCell $plain | Should -BeExactly $plain
        ConvertTo-MarkdownCell 'Microsoft 365 E3 Business Standard' | Should -BeExactly 'Microsoft 365 E3 Business Standard'
        ConvertTo-MarkdownCell '' | Should -BeExactly ''
        ConvertTo-MarkdownCell $null | Should -BeExactly ''
        ConvertTo-MarkdownCell 'Microsoft 365 E3 (500 seats min)_HUB' | Should -BeExactly 'Microsoft 365 E3 \(500 seats min\)\_HUB' -Because 'raw readability is traded for an exact rendered text'

        $names = @('Microsoft 365 E3 (500 seats min)_HUB', 'Business Apps (free)', 'Office 365 E3 - EEA (no Teams) v1.0/yr', 'SPE_E3', 'O365_w/o Teams Bundle_M3')
        $rendered = Get-RenderedNameRow -Name $names -Directory $TestDrive
        $rendered.Rows.Count | Should -Be $names.Count -Because 'every name is one table row'
        for ($index = 0; $index -lt $names.Count; $index++) {
            $rendered.Rows[$index].Cells[1] | Should -BeExactly $names[$index] -Because 'the renderer must show the name itself'
        }
    }

    It 'the two readers can fail, and they agree with the tool: they reject live syntax and a misplaced backslash, and accept and read back the cell the tool makes from a hostile name' {
        Test-InertMarkdownCell '\!\[x\]\(https\:\/\/h\)' | Should -BeTrue
        Test-InertMarkdownCell 'a\\b &amp; &lt;c&gt; \| d \{\}\~\$\:' | Should -BeTrue
        foreach ($char in $script:punctuation) {
            Test-InertMarkdownCell ('a' + $char + 'b') | Should -BeFalse -Because "a bare '$char' is live syntax or the start of an entity"
            Test-InertMarkdownCell ('a' + $script:bs + $char + 'b') | Should -BeTrue -Because "a backslash-escaped '$char' is inert"
        }
        foreach ($live in '![x](https://h)', '[a]', 'a\', '\\[', '*b*', 'a_b', '`c`', 'a | b', '<b>', '&', '&copy;', '{x}', '~~s~~', 'a:b', "a`nb") {
            Test-InertMarkdownCell $live | Should -BeFalse -Because "[$live] holds live syntax"
        }
        Read-MarkdownCell '\!\[x\]\[ref\] \\ \| &amp;lt\;' | Should -BeExactly '![x][ref] \ | &lt;'

        $hostile = '![x](https://host/pixel) [a](https://h) `c` *b* _e_ a|b {x="y"} ~~s~~ $m$ \'
        $cell = ConvertTo-MarkdownCell $hostile
        Test-InertMarkdownCell $cell | Should -BeTrue -Because "the tool left live syntax in [$cell]"
        Read-MarkdownCell $cell | Should -BeExactly $hostile
    }

    It 'over every string of up to two characters from the punctuation, a letter, a digit, a space and a line break, and of up to three from the ten that interact: the cell reads back as the original text and nothing live is left in it' {
        $named = @(
            '![x](https://host/pixel)', '[a](https://h)', '![x][ref]', '<img src="https://host/pixel">', '<https://h/x>', '&lt;b&gt;', '&amp;', '&#60;', '&#x3C;', '&copy;',
            '\&amp;', '\&lt;', '`code`', '**bold**', '__bold__', 'a | b | c', 'a\|b', '\\|', 'tail\', "two`r`nlines", "x`n`ny",
            'Beta {style="display:none"}', '~~struck~~', 'H~2~O ^sup^ ==mark== ++ins++ $x$', ':smile: -- "q" ''s''', '[^1] *[HTML]: x')
        $wide = [string[]]@($script:punctuation + 'a' + '1' + ' ' + "`n")
        $narrow = [string[]]@('\', '&', ';', '<', '>', '|', '[', 'a', ' ', "`n")
        $inputs = [Collections.Generic.HashSet[string]]::new([string[]]$named)
        foreach ($first in $wide) {
            [void]$inputs.Add($first)
            foreach ($second in $wide) { [void]$inputs.Add($first + $second) }
        }
        foreach ($first in $narrow) {
            foreach ($second in $narrow) {
                foreach ($third in $narrow) { [void]$inputs.Add($first + $second + $third) }
            }
        }
        $failures = [Collections.Generic.List[string]]::new()
        foreach ($sample in $inputs) {
            $cell = ConvertTo-MarkdownCell $sample
            $expected = [regex]::Replace($sample, '[\r\n]+', ' ')
            if (-not (Test-InertMarkdownCell $cell)) { $failures.Add("live syntax left: [$sample] -> [$cell]") }
            elseif ((Read-MarkdownCell $cell) -cne $expected) { $failures.Add("reads back differently: [$sample] -> [$cell]") }
        }

        $inputs.Count | Should -BeGreaterThan 2000 -Because 'the table must really be there'
        @($failures).Count | Should -Be 0 -Because ('first failures: ' + (($failures | Select-Object -First 5) -join ' ; '))
    }

    It 'a real renderer (PowerShell''s own ConvertFrom-Markdown) shows each name of a FIXED list of hostile names as the text it is: a bare table tag, no tag added, and every row keeps its two cells' {
        # A fixed list, not a sweep: the names of the finding (an attribute block in a middle row, strike, sub and superscript, mark,
        # insert, math, emoji and typographic text, footnote and abbreviation syntax), the image and link names of the first round, and
        # plain names before and after. Bare web addresses are left out on purpose: the cell function documents them as not covered.
        $names = @(
            'Alpha', 'Beta {style="display:none"}', '~~struck~~', 'H~2~O ^sup^ ==mark== ++ins++ $x$', '{.cls}', 'Name {onclick="alert(1)"}',
            ':smile: -- "q" ''s''', '![x](p.png) [a](b) *b* _e_ `c` a|b tail\', 'Microsoft 365 E3 (500 seats min)_HUB', '---', '&#60;b&#62; <b>x</b> &amp;',
            '[^1] *[HTML]: x', 'a\|b', '\\', '![x](pixel.png)', '[click](page.html)', '![x][ref]', '*bold* and _em_ and `code`', 'a | b', 'tail\', '\[',
            '<img src="pixel.png"> &amp; <b>x</b>', 'O365_w/o Teams Bundle_M3', 'Zeta')

        $rendered = Get-RenderedNameRow -Name $names -Directory $TestDrive

        [regex]::Match($rendered.Html, '<table[^>]*>').Value | Should -BeExactly '<table>' -Because 'an attribute block in a name must not reach the table'
        foreach ($tag in 'img', 'a', 'em', 'strong', 'code', 'del', 'sub', 'sup', 'mark', 'ins', 'span') {
            [regex]::IsMatch($rendered.Html, '<' + $tag + '\b') | Should -BeFalse -Because "<$tag> would mean a name became live Markdown"
        }
        $markup = @([regex]::Matches($rendered.Html, '<[^>]+>') | ForEach-Object { $_.Value } | Where-Object { $_ -notmatch '^</?(table|thead|tbody|tr|th|td)>$' })
        $markup.Count | Should -Be 0 -Because ('the renderer added markup beyond the bare table tags: ' + (($markup | Select-Object -Unique) -join ' '))
        $rendered.Rows.Count | Should -Be $names.Count -Because 'every name is one table row'
        for ($index = 0; $index -lt $names.Count; $index++) {
            $cells = $rendered.Rows[$index].Cells
            $cells.Count | Should -Be 2 -Because "[$($names[$index])] must stay in one cell"
            $cells[1] | Should -BeExactly $names[$index] -Because 'the renderer must show the name itself'
        }
    }

    It 'the report shows a name that is Markdown syntax as plain text in every table: the escaping reaches the additions, near-duplicate, name-difference, multi-name and skipped rows, and a real renderer adds nothing to the tables' {
        $json = $script:baseJson.Replace('"DELTA": "Delta Product",', '"DELTA": "Delta [old](https://c)",').Replace('    "ZETA": "Zeta Product"', '    "ZED*[1]": "Zed Product",' + "`n" + '    "ZETA": "Zeta Product"')
        $fixture = New-Fixture -Json $json -Rows @(
            (New-CsvRow 'ALPHA' '![x](https://host/pixel)'),
            (New-CsvRow 'BRAVO' 'Bravo {style="display:none"}'),
            (New-CsvRow 'DELTA' '[a](https://h)'),
            (New-CsvRow 'ZED*[1]_' 'Zed Product'),
            (New-CsvRow 'NEWID' 'First *bold*'),
            (New-CsvRow 'NEWID' 'Second `code`'),
            (New-CsvRow ('LINE' + "`n" + 'BREAK') 'Line Break Product'))

        [void](Invoke-Tool $fixture -ReportPath $fixture.Report)

        $report = Read-Fixture $fixture.Report
        $report.Contains('| ALPHA | \!\[x\]\(https\:\/\/host\/pixel\) |') | Should -BeTrue -Because 'the additions table'
        $report.Contains('| BRAVO | Bravo \{style\=\"display\:none\"\} |') | Should -BeTrue -Because 'an attribute block in a middle row of the additions table'
        $alphaAt = $report.IndexOf('| ALPHA |', [StringComparison]::Ordinal)
        $bravoAt = $report.IndexOf('| BRAVO |', [StringComparison]::Ordinal)
        $newIdAt = $report.IndexOf('| NEWID |', [StringComparison]::Ordinal)
        ($alphaAt -ge 0 -and $alphaAt -lt $bravoAt -and $bravoAt -lt $newIdAt) | Should -BeTrue -Because 'BRAVO must be a middle row of the additions table'
        $report.Contains('| ZED\*\[1\]\_ | ZED\*\[1\] |') | Should -BeTrue -Because 'the near-duplicate table'
        $report.Contains('| DELTA | Delta \[old\]\(https\:\/\/c\) | \[a\]\(https\:\/\/h\) |') | Should -BeTrue -Because 'the name-difference table'
        $report.Contains('| NEWID | First \*bold\* \/ Second \`code\` |') | Should -BeTrue -Because 'the multi-name table'
        $report.Contains('| LINE' + $script:bs + $script:bs + 'u000ABREAK |') | Should -BeTrue -Because 'the skipped table'
        $report.Contains('![x]') | Should -BeFalse -Because 'no image syntax is left in the report'
        $report.Contains('[a](') | Should -BeFalse -Because 'no link syntax is left in the report'
        $lines = @($report -split "`n")
        $cells = [Collections.Generic.List[string]]::new()
        for ($index = 0; $index -lt $lines.Count; $index++) {
            $line = $lines[$index]
            $isRow = $line.StartsWith('| ') -and -not $line.StartsWith('| --- |')
            $isHeader = $isRow -and $index + 1 -lt $lines.Count -and $lines[$index + 1].StartsWith('| --- |')
            if ($isRow -and -not $isHeader) { $cells.AddRange([string[]]$line.Substring(2, $line.Length - 4).Split(' | ')) }
        }
        $cells.Count | Should -BeGreaterThan 10 -Because 'the check must really have read the table cells'
        $liveCells = @($cells | Where-Object { -not (Test-InertMarkdownCell $_) })
        $liveCells.Count | Should -Be 0 -Because ('a cell left live syntax in the report: ' + ($liveCells -join ' ; '))

        $reportHtml = (ConvertFrom-Markdown -LiteralPath $fixture.Report).Html
        $tableTags = @([regex]::Matches($reportHtml, '<table[^>]*>') | ForEach-Object { $_.Value })
        $tableTags.Count | Should -BeGreaterThan 3 -Because 'the report holds several tables'
        @($tableTags | Where-Object { $_ -ne '<table>' }).Count | Should -Be 0 -Because 'no name may put an attribute on a table'
        foreach ($tag in 'img', 'a', 'del', 'sub', 'sup', 'mark', 'ins', 'span') {
            [regex]::IsMatch($reportHtml, '<' + $tag + '\b') | Should -BeFalse -Because "<$tag> would mean a name became live Markdown in the rendered report"
        }
    }
}

Describe 'Update-SkuFriendlyNames -- part numbers inside Markdown code spans are shown as they are' {
    It 'writes the text unchanged: no HTML entity, no pipe escape, a line break folded into one space' {
        ConvertTo-MarkdownCodeSpan 'AMP&CO' | Should -BeExactly '`AMP&CO`'
        ConvertTo-MarkdownCodeSpan '<X>|Y' | Should -BeExactly '`<X>|Y`'
        ConvertTo-MarkdownCodeSpan "A`r`nB" | Should -BeExactly '`A B`'
        ConvertTo-MarkdownCodeSpan '' | Should -BeExactly ''
    }

    It 'a backtick in the text cannot end the span: the fence is one longer than the longest run, padded when the text starts or ends with one' {
        ConvertTo-MarkdownCodeSpan 'a`b' | Should -BeExactly '``a`b``'
        ConvertTo-MarkdownCodeSpan 'a``b' | Should -BeExactly '```a``b```'
        ConvertTo-MarkdownCodeSpan '`lead' | Should -BeExactly '`` `lead ``'
        ConvertTo-MarkdownCodeSpan 'tail`' | Should -BeExactly '`` tail` ``'
        ConvertTo-MarkdownCodeSpan '``x' | Should -BeExactly '``` ``x ```'
    }

    It 'a table cell and a code span treat the same text differently: the cell encodes and escapes, the span shows the text as it is' {
        ConvertTo-MarkdownCell 'AMP&CO' | Should -BeExactly 'AMP&amp;CO'
        ConvertTo-MarkdownCodeSpan 'AMP&CO' | Should -BeExactly '`AMP&CO`'
        ConvertTo-MarkdownCell 'SPE_[E3]' | Should -BeExactly 'SPE\_\[E3\]'
        ConvertTo-MarkdownCodeSpan 'SPE_[E3]' | Should -BeExactly '`SPE_[E3]`'
    }

    It 'the report lists an added-without-price part number and a catalogue-only key in code spans, unencoded, while the Additions table cell stays encoded' {
        $json = $script:baseJson.Replace('"BETA": "Beta Product",', '"ONLY&HERE": "Amp Only Product",' + "`n" + '    "BETA": "Beta Product",')
        $fixture = New-Fixture -Rows @((New-CsvRow 'AMP&CO' 'Amp Product')) -Json $json
        [void](Invoke-Tool $fixture -ReportPath $fixture.Report)
        $report = Read-Fixture $fixture.Report
        $report | Should -Match '(?m)^\| AMP&amp;CO \| Amp Product \|$' -Because 'plain table cells stay HTML-encoded'
        $report | Should -Match '(?m)^- `AMP&CO`$' -Because 'the added-without-price list item is a code span with the raw text'
        $report | Should -Match '(?m)^- `ONLY&HERE`$' -Because 'the catalogue-only list item is a code span with the raw text'
        $report | Should -Not -Match '`[^`\r\n]*&amp;'
    }
}

Describe 'Update-SkuFriendlyNames -- additions without a price row' {
    It 'lists an addition that has no price row (not one that has), warns with the count, and still writes under -Apply' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'ALPHA' 'Alpha Product'), (New-CsvRow 'ZULU' 'Zulu Product')) -PriceCsv (New-PriceCsv 'ALPHA,1.50')
        $before = Get-Hash $fixture.Json

        $reportOnly = Invoke-ToolWithWarnings $fixture -ReportPath $fixture.Report
        Get-Hash $fixture.Json | Should -Be $before
        $applied = Invoke-ToolWithWarnings $fixture -Apply

        (@($reportOnly.Result.AddedWithoutPrice) -join '|') | Should -BeExactly 'ZULU'
        ($reportOnly.Result.AddedWithoutPrice -is [string[]]) | Should -BeTrue
        @($reportOnly.Warnings | Where-Object { $_ -like '*1 added part number(s) have no row in the price list*0.00 row*' }).Count | Should -Be 1
        $markdown = Read-Fixture $fixture.Report
        $markdown | Should -Match '## Added without a price row \(1\)'
        $markdown.Contains('- `ZULU`') | Should -BeTrue
        $markdown.Contains('- `ALPHA`') | Should -BeFalse
        $applied.Result.Applied | Should -BeTrue
        (@($applied.Result.AddedWithoutPrice) -join '|') | Should -BeExactly 'ZULU'
        $names = ((Read-Fixture $fixture.Json) | ConvertFrom-Json -AsHashtable)['skuFriendlyNames']
        $names['ZULU'] | Should -BeExactly 'Zulu Product'
    }

    It 'counts a 0.00 row as priced: a genuinely free licence needs its row, not a price' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'ALPHA' 'Alpha Product')) -PriceCsv (New-PriceCsv 'ALPHA,0.00')

        $run = Invoke-ToolWithWarnings $fixture -ReportPath $fixture.Report

        @($run.Result.Added).Count | Should -Be 1
        @($run.Result.AddedWithoutPrice).Count | Should -Be 0
        @($run.Warnings).Count | Should -Be 0
        Read-Fixture $fixture.Report | Should -Match '## Added without a price row \(0\)'
    }

    It 'matches the price row the way the AUDIT does: case-insensitively on the raw part number, and an id that was normalised on its way in finds the row spelled the same' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'ALPHA' 'Alpha Product'), (New-CsvRow ('NEW' + $script:nbsp + 'ID') 'New Id')) `
            -PriceCsv (New-PriceCsv 'alpha,2.00', 'NEW ID,4.00')

        $run = Invoke-ToolWithWarnings $fixture

        @($run.Result.Added).Count | Should -Be 2
        @($run.Result.AddedWithoutPrice).Count | Should -Be 0
        @($run.Result.AddedPriceRowNeedsCleanup).Count | Should -Be 0
        @($run.Warnings).Count | Should -Be 0
    }

    It 'a price row that matches only after trimming or normalising is UNPRICED, like the audit reads it: trailing space, NO-BREAK SPACE, padded quotes, a NO-BREAK SPACE in the price cell' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'ZULU' 'Zulu Product'), (New-CsvRow 'YANK' 'Yank Product'), (New-CsvRow 'XRAY' 'Xray Product'), (New-CsvRow 'WHIS' 'Whis Product'), (New-CsvRow 'VICT' 'Vict Product')) `
            -PriceCsv (New-PriceCsv ('ZULU' + $script:nbsp + ',3.00'), 'YANK ,4.00', '" XRAY ",5.00', ('WHIS,6.00' + $script:nbsp), 'VICT,7.00')

        $run = Invoke-ToolWithWarnings $fixture -ReportPath $fixture.Report

        (@($run.Result.Added | ForEach-Object { $_.Sku }) -join '|') | Should -BeExactly 'ZULU|YANK|XRAY|WHIS|VICT'
        (@($run.Result.AddedWithoutPrice) -join '|') | Should -BeExactly 'ZULU|YANK|XRAY|WHIS'
        (@($run.Result.AddedPriceRowNeedsCleanup) -join '|') | Should -BeExactly 'ZULU|YANK|XRAY|WHIS'
        ($run.Result.AddedPriceRowNeedsCleanup -is [string[]]) | Should -BeTrue
        @($run.Warnings | Where-Object { $_ -like '*no row in the price list*' }).Count | Should -Be 0 -Because 'all four HAVE a row (the audit cannot read it): asking for a price row too would tell the operator to add a duplicate'
        $cleanupWarning = @($run.Warnings | Where-Object { $_ -like '*4 added part number(s) have a price row that matches only after trimming/normalising (ZULU, YANK, XRAY, WHIS)*the audit reads that row as unpriced*' })
        $cleanupWarning.Count | Should -Be 1
        $markdown = Read-Fixture $fixture.Report
        $markdown | Should -Match '## Added without a price row \(4\)'
        foreach ($sku in 'ZULU', 'YANK', 'XRAY', 'WHIS') {
            $markdown.Contains('- `' + $sku + '` -- a price row matches only after trimming/normalising; the audit reads it as unpriced') | Should -BeTrue -Because "$sku has a row the audit cannot use"
        }
        $markdown.Contains('- `VICT`') | Should -BeFalse -Because 'VICT has an exact row'
    }

    It 'the two warnings never contradict: the "no row" count and list leave out a part number whose row only needs clean-up, which the other warning names (M)' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'ZULU' 'Zulu Product'), (New-CsvRow 'YANK' 'Yank Product'), (New-CsvRow 'XRAY' 'Xray Product')) `
            -PriceCsv (New-PriceCsv 'YANK ,4.00', 'XRAY,5.00')

        $run = Invoke-ToolWithWarnings $fixture -ReportPath $fixture.Report

        (@($run.Result.AddedWithoutPrice) -join '|') | Should -BeExactly 'ZULU|YANK' -Because 'both are unpriced for the audit'
        (@($run.Result.AddedPriceRowNeedsCleanup) -join '|') | Should -BeExactly 'YANK'
        $noRow = @($run.Warnings | Where-Object { $_ -like '*no row in the price list*' })
        $noRow.Count | Should -Be 1
        $noRow[0] | Should -BeLike '1 added part number(s) have no row in the price list*' -Because 'only ZULU has no row at all'
        $cleanup = @($run.Warnings | Where-Object { $_ -like '*have a price row that matches only after trimming/normalising*' })
        $cleanup.Count | Should -Be 1
        $cleanup[0] | Should -BeLike '1 added part number(s) have a price row that matches only after trimming/normalising (YANK)*'
        $cleanup[0] | Should -Not -BeLike '*ZULU*'
        $markdown = Read-Fixture $fixture.Report
        $markdown | Should -Match '## Added without a price row \(2\)'
        $markdown.Contains('Add a price row for each part number without one') | Should -BeTrue
        $markdown.Contains('and fix a row that is marked below') | Should -BeTrue
    }

    It 'a part number with no row at all is unpriced WITHOUT the clean-up reason' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'ZULU' 'Zulu Product'), (New-CsvRow 'YANK' 'Yank Product')) -PriceCsv (New-PriceCsv 'YANK ,4.00')

        $run = Invoke-ToolWithWarnings $fixture -ReportPath $fixture.Report

        (@($run.Result.AddedWithoutPrice) -join '|') | Should -BeExactly 'ZULU|YANK'
        (@($run.Result.AddedPriceRowNeedsCleanup) -join '|') | Should -BeExactly 'YANK'
        $markdown = Read-Fixture $fixture.Report
        ([regex]::IsMatch($markdown, '- `ZULU`\n')) | Should -BeTrue
        ([regex]::IsMatch($markdown, '- `ZULU` --')) | Should -BeFalse
        ([regex]::IsMatch($markdown, '- `YANK` -- a price row matches only after')) | Should -BeTrue
    }

    It 'a padded price list header makes the audit read the columns as missing: every addition is unpriced, flagged for clean-up, and the header is named' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'ALPHA' 'Alpha Product')) -PriceCsv ('SkuPartNumber ,MonthlyPriceEUR' + "`r`n" + 'ALPHA,1.00' + "`r`n")

        $run = Invoke-ToolWithWarnings $fixture

        (@($run.Result.AddedWithoutPrice) -join '|') | Should -BeExactly 'ALPHA'
        (@($run.Result.AddedPriceRowNeedsCleanup) -join '|') | Should -BeExactly 'ALPHA'
        @($run.Warnings | Where-Object { $_ -like '*price list header does not spell SkuPartNumber and MonthlyPriceEUR exactly*' }).Count | Should -Be 1
    }

    It 'Test-AuditPriceRow is Get-SkuMonthlyPrice''s lookup: it strips only U+200B and U+FEFF from the query, never folds a NO-BREAK SPACE, and ignores case' {
        $set = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        [void]$set.Add('ABC')
        [void]$set.Add('X' + $script:nbsp + 'Y')
        [void]$set.Add('P' + [char]0x200B + 'Q')

        Test-AuditPriceRow -PricedSet $set -PartNumber 'abc' | Should -BeTrue
        Test-AuditPriceRow -PricedSet $set -PartNumber ('A' + [char]0x200B + 'BC') | Should -BeTrue
        Test-AuditPriceRow -PricedSet $set -PartNumber ('AB' + [char]0xFEFF + 'C') | Should -BeTrue
        Test-AuditPriceRow -PricedSet $set -PartNumber 'X Y' | Should -BeFalse -Because 'the audit does not fold a NO-BREAK SPACE'
        Test-AuditPriceRow -PricedSet $set -PartNumber ('X' + $script:nbsp + 'Y') | Should -BeTrue
        Test-AuditPriceRow -PricedSet $set -PartNumber 'ABC ' | Should -BeFalse -Because 'the audit does not trim'
        Test-AuditPriceRow -PricedSet $set -PartNumber 'PQ' | Should -BeFalse -Because 'the zero-width character is stripped from the QUERY only'
    }

    It 'treats a blank, unparseable or negative price as no price (the audit''s own loader skips such a row), and lists only the unpriced' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'ALPHA' 'A'), (New-CsvRow 'ZULU' 'Z'), (New-CsvRow 'KAPPA' 'K'), (New-CsvRow 'OKAY' 'O')) `
            -PriceCsv (New-PriceCsv 'ALPHA,', 'ZULU,N/A', 'KAPPA,-1.00', 'OKAY,12.50')

        $run = Invoke-ToolWithWarnings $fixture

        (@($run.Result.AddedWithoutPrice) -join '|') | Should -BeExactly 'ALPHA|ZULU|KAPPA'
        @($run.Warnings | Where-Object { $_ -like '*3 added part number(s) have no row*' }).Count | Should -Be 1
    }

    It 'a missing price list is a warning: every addition counts as unpriced and -Apply still writes' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'ALPHA' 'Alpha Product'), (New-CsvRow 'ZULU' 'Zulu Product')) -NoPriceFile

        $run = Invoke-ToolWithWarnings $fixture -Apply

        $run.Result.Applied | Should -BeTrue
        (@($run.Result.AddedWithoutPrice) -join '|') | Should -BeExactly 'ALPHA|ZULU'
        @($run.Warnings | Where-Object { $_ -like '*price list could not be read (not found:*' }).Count | Should -Be 1
        @($run.Warnings | Where-Object { $_ -like '*2 added part number(s) have no row in the price list*' }).Count | Should -Be 1
    }

    It 'a price list without the SkuPartNumber and MonthlyPriceEUR columns is unreadable: same warning, every addition unpriced' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'ALPHA' 'Alpha Product')) -PriceCsv ('Part,Price' + "`r`n" + 'ALPHA,1.00' + "`r`n")

        $run = Invoke-ToolWithWarnings $fixture

        @($run.Warnings | Where-Object { $_ -like "*price list could not be read (the price list header has no 'SkuPartNumber' column*" }).Count | Should -Be 1
        (@($run.Result.AddedWithoutPrice) -join '|') | Should -BeExactly 'ALPHA'
    }

    It 'with nothing to add the price list is not looked at: no warning even when it is missing' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'BETA' 'Beta Product')) -NoPriceFile

        $run = Invoke-ToolWithWarnings $fixture

        @($run.Warnings).Count | Should -Be 0
        @($run.Result.AddedWithoutPrice).Count | Should -Be 0
    }

    It 'defaults PricingPath to the price list in the repo data folder, and that file reads with this reader (header drift would fail here)' {
        $toolFile = (Resolve-Path $script:toolPath).Path
        $parsed = [Management.Automation.Language.Parser]::ParseFile($toolFile, [ref]$null, [ref]$null)
        $default = ($parsed.ParamBlock.Parameters | Where-Object { $_.Name.VariablePath.UserPath -eq 'PricingPath' }).DefaultValue.Extent.Text
        $default | Should -Match 'M365SkuPricing\.csv'
        $repoPricing = Join-Path (Split-Path -Parent (Split-Path -Parent $toolFile)) 'data\M365SkuPricing.csv'
        Test-Path -LiteralPath $repoPricing | Should -BeTrue

        $priced = Read-PricedPartNumberSet -Path $repoPricing

        $priced.Audit.Contains('spe_e3') | Should -BeTrue
        $priced.Audit.Count | Should -BeGreaterThan 100
        $priced.HeaderPadded | Should -BeFalse
        $cleanupOnly = @($priced.Normalised | Where-Object { -not (Test-AuditPriceRow -PricedSet $priced.Audit -PartNumber $_) })
        $cleanupOnly.Count | Should -Be 0 -Because "the shipped price list must not hold rows the audit cannot read: $($cleanupOnly -join ', ')"
    }

    It 'a PricingPath that is a directory is called a directory, not "not found": same warning, every addition unpriced' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'ALPHA' 'Alpha Product'))
        $fixture.Pricing = $fixture.Dir

        $run = Invoke-ToolWithWarnings $fixture -Apply

        $run.Result.Applied | Should -BeTrue
        (@($run.Result.AddedWithoutPrice) -join '|') | Should -BeExactly 'ALPHA'
        $unreadable = @($run.Warnings | Where-Object { $_ -like '*price list could not be read*' })
        $unreadable.Count | Should -Be 1
        $unreadable[0] | Should -BeLike '*is a directory, not a price list file*'
        $unreadable[0] | Should -Not -BeLike '*not found*'
    }
}

Describe 'Update-SkuFriendlyNames -- the priced verdict agrees with the audit''s own loader (Helpers'' Initialize-SkuData + Get-SkuMonthlyPrice)' {
    BeforeAll {
        Import-Module $script:helpersPath -Force -DisableNameChecking

        function Get-AuditPricedVerdict {
            # What the audit makes of this fixture's price list: Initialize-SkuData loads it, MonthlyPrices is the lookup table, and
            # Get-SkuMonthlyPrice probes it with the part number as given, then with U+200B / U+FEFF removed.
            param([Parameter(Mandatory)][object]$Fixture, [Parameter(Mandatory)][string]$Part)
            $skuData = Initialize-SkuData -ScriptRoot $Fixture.Dir -PricingCsvPath $Fixture.Pricing -SkuDataPath $Fixture.Json -WarningAction SilentlyContinue 6>$null 3>$null
            $stripped = $Part.Replace([string][char]0x200B, '').Replace([string][char]0xFEFF, '')
            $isPriced = $skuData.MonthlyPrices.ContainsKey($Part) -or $skuData.MonthlyPrices.ContainsKey($stripped)
            return [pscustomobject]@{ Priced = $isPriced; Price = (Get-SkuMonthlyPrice $Part) }
        }
    }

    AfterAll {
        Remove-Module Helpers -Force -ErrorAction SilentlyContinue
    }

    It 'over a table of price rows: the tool calls a part number priced only when the audit prices it, and for these rows the two agree exactly' {
        $table = @(
            @{ Name = 'clean row'; Csv = (New-PriceCsv 'ALPHA,1.00'); Priced = $true; Price = [decimal]1.00 },
            @{ Name = 'lower-case part number'; Csv = (New-PriceCsv 'alpha,1.50'); Priced = $true; Price = [decimal]1.50 },
            @{ Name = 'trailing space in the part number'; Csv = (New-PriceCsv 'ALPHA ,1.00'); Priced = $false },
            @{ Name = 'NO-BREAK SPACE in the part number'; Csv = (New-PriceCsv ('ALPHA' + $script:nbsp + ',1.00')); Priced = $false },
            @{ Name = 'NO-BREAK SPACE in the price cell'; Csv = (New-PriceCsv ('ALPHA,1.00' + $script:nbsp)); Priced = $false },
            @{ Name = 'padded quoted part number'; Csv = (New-PriceCsv '" ALPHA ",1.00'); Priced = $false },
            @{ Name = 'padded header cell'; Csv = ('SkuPartNumber ,MonthlyPriceEUR' + "`r`n" + 'ALPHA,1.00' + "`r`n"); Priced = $false },
            @{ Name = 'quoted header cells'; Csv = ('"SkuPartNumber","MonthlyPriceEUR"' + "`r`n" + 'ALPHA,1.00' + "`r`n"); Priced = $true; Price = [decimal]1.00 },
            @{ Name = '0.00 is a price'; Csv = (New-PriceCsv 'ALPHA,0.00'); Priced = $true; Price = [decimal]0 },
            @{ Name = 'blank price'; Csv = (New-PriceCsv 'ALPHA,'); Priced = $false },
            @{ Name = 'N/A price'; Csv = (New-PriceCsv 'ALPHA,N/A'); Priced = $false },
            @{ Name = 'negative price'; Csv = (New-PriceCsv 'ALPHA,-1.00'); Priced = $false },
            @{ Name = 'duplicate part number, valid then invalid'; Csv = (New-PriceCsv 'ALPHA,1.00', 'ALPHA,N/A'); Priced = $true; Price = [decimal]1.00 },
            @{ Name = 'duplicate part number, invalid then valid'; Csv = (New-PriceCsv 'ALPHA,N/A', 'ALPHA,2.00'); Priced = $true; Price = [decimal]2.00 },
            @{ Name = 'duplicate part number, two prices (last wins)'; Csv = (New-PriceCsv 'ALPHA,1.00', 'ALPHA,3.00'); Priced = $true; Price = [decimal]3.00 })
        $table.Count | Should -BeGreaterOrEqual 15 -Because 'the table must really be there'

        foreach ($case in $table) {
            $fixture = New-Fixture -Rows @((New-CsvRow 'ALPHA' 'Alpha Product')) -PriceCsv $case.Csv
            $run = Invoke-ToolWithWarnings $fixture
            $toolPriced = @($run.Result.Added).Count -eq 1 -and @($run.Result.AddedWithoutPrice) -notcontains 'ALPHA'
            $audit = Get-AuditPricedVerdict -Fixture $fixture -Part 'ALPHA'

            @($run.Result.Added).Count | Should -Be 1 -Because "'$($case.Name)': the fixture must add ALPHA"
            ($toolPriced -and -not $audit.Priced) | Should -BeFalse -Because "'$($case.Name)': the tool must never call a part number priced that the audit would not"
            $audit.Priced | Should -Be $case.Priced -Because "'$($case.Name)': the audit's own verdict"
            $toolPriced | Should -Be $case.Priced -Because "'$($case.Name)': the tool's verdict"
            if ($case.Priced) { $audit.Price | Should -Be $case.Price -Because "'$($case.Name)': the price the audit reads" }
        }
    }

    It 'where the tool and the audit differ, the tool is the more cautious one (a quoted comma in the header, CR-only line endings, non-UTF-8 bytes, a skuMonthlyPricesEUR block in the catalogue)' {
        $crOnly = 'SkuPartNumber,MonthlyPriceEUR' + "`r" + 'ALPHA,1.00' + "`r"
        $quotedCommaHeader = '"Note,SkuPartNumber",SkuPartNumber,MonthlyPriceEUR' + "`r`n" + 'x,ALPHA,1.00' + "`r`n"
        $withPriceBlock = $script:baseJson.Replace('  "suiteIncludes": {', '  "skuMonthlyPricesEUR": { "ALPHA": 3.5 },' + "`n" + '  "suiteIncludes": {')
        $cases = @(
            @{ Name = 'quoted comma in a header cell'; Fixture = (New-Fixture -Rows @((New-CsvRow 'ALPHA' 'Alpha Product')) -PriceCsv $quotedCommaHeader) },
            @{ Name = 'CR-only line endings'; Fixture = (New-Fixture -Rows @((New-CsvRow 'ALPHA' 'Alpha Product')) -PriceCsv $crOnly) },
            @{ Name = 'a skuMonthlyPricesEUR block in the catalogue'; Fixture = (New-Fixture -Rows @((New-CsvRow 'ALPHA' 'Alpha Product')) -Json $withPriceBlock -PriceCsv (New-PriceCsv 'OTHER,1.00')) },
            @{ Name = 'a byte that is not UTF-8'; Fixture = (New-Fixture -Rows @((New-CsvRow 'ALPHA' 'Alpha Product'))) })
        [IO.File]::WriteAllBytes($cases[3].Fixture.Pricing, [byte[]]([Text.Encoding]::ASCII.GetBytes('SkuPartNumber,MonthlyPriceEUR' + "`r`n" + 'ALPHA,1.00' + "`r`n" + 'CAF') + [byte]0xE9 + [Text.Encoding]::ASCII.GetBytes(',2.00' + "`r`n")))

        foreach ($case in $cases) {
            $run = Invoke-ToolWithWarnings $case.Fixture
            $toolPriced = @($run.Result.AddedWithoutPrice) -notcontains 'ALPHA'
            $audit = Get-AuditPricedVerdict -Fixture $case.Fixture -Part 'ALPHA'

            $audit.Priced | Should -BeTrue -Because "'$($case.Name)': the audit prices ALPHA here"
            $toolPriced | Should -BeFalse -Because "'$($case.Name)': the tool warns MORE than the audit, never less"
        }
    }

    It 'the tool''s documentation says its reading MATCHES the audit''s and that it warns more where they differ, not that it is exact' {
        $source = [IO.File]::ReadAllText((Resolve-Path $script:toolPath).Path)
        $source | Should -Not -Match 'counts as priced exactly when'
        $source | Should -Match 'the tool warns MORE, never less'
        $source | Should -Match 'matches the audit''s'
    }
}

Describe 'Update-SkuFriendlyNames -- the self-check can fail (Test-CatalogueEdit, called directly)' {
    BeforeAll {
        $script:oldText = ConvertTo-Eol $script:baseJson $script:crlf
        $script:goodText = $script:oldText.Replace('    "ZETA": "Zeta Product"', '    "ZETA": "Zeta Product",' + $script:crlf + '    "ZULU": "Zulu Product"')
        $script:zulu = @([pscustomobject]@{ Sku = 'ZULU'; Name = 'Zulu Product' })
    }

    It 'passes the intended edit (one inserted line, one comma fix)' {
        @(Test-CatalogueEdit -OldText $script:oldText -NewText $script:goodText -Added $script:zulu).Count | Should -Be 0
    }

    It 'fails when an existing entry was renamed' {
        $problems = @(Test-CatalogueEdit -OldText $script:oldText -NewText $script:goodText.Replace('"Delta Product"', '"Delta Renamed"') -Added $script:zulu)
        ($problems -join ' ') | Should -Match "existing entry 'DELTA' changed"
    }

    It 'fails when an existing entry was removed' {
        $problems = @(Test-CatalogueEdit -OldText $script:oldText -NewText $script:goodText.Replace('    "BETA": "Beta Product",' + $script:crlf, '') -Added $script:zulu)
        ($problems -join ' ') | Should -Match "existing entry 'BETA' disappeared"
    }

    It 'fails when another top-level key changed' {
        $problems = @(Test-CatalogueEdit -OldText $script:oldText -NewText $script:goodText.Replace('"tier": "P1"', '"tier": "P2"') -Added $script:zulu)
        ($problems -join ' ') | Should -Match "top-level key 'planCapabilities' changed"
    }

    It 'fails when a stray character changes outside the block (even where the JSON value does not change)' {
        $problems = @(Test-CatalogueEdit -OldText $script:oldText -NewText $script:goodText.Replace('"mailbox": true', '"mailbox":  true') -Added $script:zulu)
        ($problems -join ' ') | Should -Match 'unexpected change'
    }

    It 'fails when a line ending flips from CR LF to LF' {
        $problems = @(Test-CatalogueEdit -OldText $script:oldText -NewText $script:goodText.Replace('    "GAMMA": "Gamma Product",' + $script:crlf, '    "GAMMA": "Gamma Product",' + "`n") -Added $script:zulu)
        ($problems -join ' ') | Should -Match 'unexpected change'
    }

    It 'fails when the added entry is missing' {
        $problems = @(Test-CatalogueEdit -OldText $script:oldText -NewText $script:oldText -Added $script:zulu)
        ($problems -join ' ') | Should -Match "added entry 'ZULU' is missing"
    }

    It 'fails when the added entry carries the wrong name' {
        $problems = @(Test-CatalogueEdit -OldText $script:oldText -NewText $script:goodText.Replace('"Zulu Product"', '"Zulu Wrong"') -Added $script:zulu)
        ($problems -join ' ') | Should -Match "added entry 'ZULU' has the wrong name"
    }

    It 'fails when an entry nobody asked for was inserted' {
        $rogue = $script:goodText.Replace('    "ZULU": "Zulu Product"', '    "ZULU": "Zulu Product",' + $script:crlf + '    "ZZZ": "Rogue"')
        $problems = @(Test-CatalogueEdit -OldText $script:oldText -NewText $rogue -Added $script:zulu)
        $problems.Count | Should -BeGreaterThan 0
    }

    It 'fails when the edited text is no longer JSON (a missing comma between top-level keys)' {
        $broken = $script:goodText.Replace('  },' + $script:crlf + '  "suiteIncludes"', '  }' + $script:crlf + '  "suiteIncludes"')
        $problems = @(Test-CatalogueEdit -OldText $script:oldText -NewText $broken -Added $script:zulu)
        ($problems -join ' ') | Should -Match 'does not parse'
    }

    It 'fails when the new line lacks its comma fix (the old last entry still has none)' {
        $noComma = $script:oldText.Replace('    "ZETA": "Zeta Product"', '    "ZETA": "Zeta Product"' + $script:crlf + '    "ZULU": "Zulu Product"')
        $problems = @(Test-CatalogueEdit -OldText $script:oldText -NewText $noComma -Added $script:zulu)
        $problems.Count | Should -BeGreaterThan 0
    }

    It 'fails when an inserted line holds a raw non-ASCII character; the same name written as a \uXXXX escape passes' {
        $accented = 'Zulu Caf' + [char]0x00E9
        $added = @([pscustomobject]@{ Sku = 'ZULU'; Name = $accented })
        $withLine = { param($literal) $script:oldText.Replace('    "ZETA": "Zeta Product"', '    "ZETA": "Zeta Product",' + $script:crlf + '    "ZULU": "' + $literal + '"') }

        @(Test-CatalogueEdit -OldText $script:oldText -NewText (& $withLine ('Zulu Caf' + $script:bs + 'u00E9')) -Added $added).Count | Should -Be 0
        $problems = @(Test-CatalogueEdit -OldText $script:oldText -NewText (& $withLine $accented) -Added $added)

        $problems.Count | Should -Be 1
        $problems[0] | Should -Match 'non-ASCII'
    }

    It 'fails when two lines are comma-fixed (at most one is allowed), though the JSON still reads the same' {
        $oldTwo = ConvertTo-Eol (@('{', '  "skuFriendlyNames": {', '    "BETA": "Beta Product",', '    "ZETA": "Zeta Product"', '  },', '  "other": {', '    "K": "v"', '  }', '}', '') -join "`n") $script:crlf
        $newTwo = $oldTwo.Replace('    "ZETA": "Zeta Product"', '    "ZETA": "Zeta Product",' + $script:crlf + '    "ZULU": "Zulu Product"').Replace('    "K": "v"', '    "K": "v",')
        $oneFix = $oldTwo.Replace('    "ZETA": "Zeta Product"', '    "ZETA": "Zeta Product",' + $script:crlf + '    "ZULU": "Zulu Product"')

        @(Test-CatalogueEdit -OldText $oldTwo -NewText $oneFix -Added $script:zulu).Count | Should -Be 0
        $problems = @(Test-CatalogueEdit -OldText $oldTwo -NewText $newTwo -Added $script:zulu)

        $problems.Count | Should -Be 1
        $problems[0] | Should -Match '2 comma fixes, at most one is allowed'
    }

    Context 'with a block comment holding lines the JSON parser ignores' {
        BeforeAll {
            # An empty /* */ pair in the OLD text: any line the candidate puts between them is invisible to the JSON checks.
            $script:commentedOld = $script:oldText.Replace('{' + $script:crlf + '  "_meta"', '{' + $script:crlf + '  /*' + $script:crlf + '  */' + $script:crlf + '  "_meta"')
            $script:commentedGood = $script:commentedOld.Replace('    "ZETA": "Zeta Product"', '    "ZETA": "Zeta Product",' + $script:crlf + '    "ZULU": "Zulu Product"')
            $script:hiddenSlot = '  /*' + $script:crlf + '  */'
        }

        It 'control: the commented fixture with the intended edit passes' {
            $script:commentedOld.Contains($script:hiddenSlot) | Should -BeTrue
            @(Test-CatalogueEdit -OldText $script:commentedOld -NewText $script:commentedGood -Added $script:zulu).Count | Should -Be 0
        }

        It 'fails when an extra line for an expected key is inserted as well (inserted 2 lines, expected 1)' {
            $extra = $script:commentedGood.Replace($script:hiddenSlot, '  /*' + $script:crlf + '    "ZULU": "Zulu Product"' + $script:crlf + '  */')

            $problems = @(Test-CatalogueEdit -OldText $script:commentedOld -NewText $extra -Added $script:zulu)

            $problems.Count | Should -Be 1
            $problems[0] | Should -Match 'inserted 2 lines, expected 1'
        }

        It 'reports a key with an unsupported escape as a problem instead of throwing out of the check' {
            $bad = $script:commentedGood.Replace($script:hiddenSlot, '  /*' + $script:crlf + '    "BAD' + $script:bs + 'x": "v"' + $script:crlf + '  */')

            { Test-CatalogueEdit -OldText $script:commentedOld -NewText $bad -Added $script:zulu } | Should -Not -Throw
            $problems = @(Test-CatalogueEdit -OldText $script:commentedOld -NewText $bad -Added $script:zulu)

            $problems.Count | Should -Be 1
            $problems[0] | Should -Match 'unexpected change at line 3'
        }
    }
}

Describe 'Update-SkuFriendlyNames -- the written file is read back, and undone from a backup when that check fails or throws' {
    BeforeAll {
        function ConvertTo-Base64 { param([byte[]]$Bytes) return [Convert]::ToBase64String($Bytes) }

        function Assert-BackupKept {
            # The state a failed replace must leave when the catalogue is not provably the original: the backup holds the original bytes,
            # the error names it and says the catalogue may hold an unchecked edit, and nothing else is left beside the catalogue.
            param([Parameter(Mandatory)][string]$Message)
            $backups = @(Get-ChildItem -LiteralPath $script:targetDirectory -Filter '*.bak.tmp')
            $backups.Count | Should -Be 1 -Because 'the backup must survive'
            $Message.Contains($backups[0].FullName) | Should -BeTrue -Because 'the error must name the backup'
            $Message | Should -BeLike '*unchecked edit*'
            ConvertTo-Base64 ([IO.File]::ReadAllBytes($backups[0].FullName)) | Should -Be (ConvertTo-Base64 $script:originalBytes)
            @(Get-StrayFile $script:targetDirectory).Count | Should -Be 1 -Because 'only the backup is left, the temporary file is gone'
        }
    }

    BeforeEach {
        $fixture = New-Fixture
        $script:target = $fixture.Json
        $script:targetDirectory = $fixture.Dir
        $script:originalBytes = [IO.File]::ReadAllBytes($fixture.Json)
        $script:originalText = [Text.UTF8Encoding]::new($false, $true).GetString($script:originalBytes)
        $script:candidate = $script:originalText.Replace('    "ZETA": "Zeta Product"', '    "ZETA": "Zeta Product",' + $script:crlf + '    "ZULU": "Zulu Product"')
        $script:tamperedBytes = [Text.UTF8Encoding]::new($false).GetBytes($script:candidate.Replace('Zulu Product', 'Zulu Tampered'))
        $script:onDiskDuringCheck = $null
        $script:textSeenByCheck = $null
        $script:diskTextDuringCheck = $null
        $script:backupDuringCheck = $null
        $script:moves = [Collections.Generic.List[object]]::new()
        $script:zuluOnly = @([pscustomobject]@{ Sku = 'ZULU'; Name = 'Zulu Product' })
        $script:write = { Write-CatalogueEdit -Path $script:target -OriginalBytes $script:originalBytes -OriginalText $script:originalText -CandidateText $script:candidate -Added $script:zuluOnly }
    }

    It 'control: a good candidate is written, verified and kept, and neither a temporary nor a backup file is left' {
        & $script:write

        Read-Fixture $script:target | Should -BeExactly $script:candidate
        @(Get-StrayFile $script:targetDirectory).Count | Should -Be 0
    }

    It 'the check receives exactly the text that is ON DISK at that moment, and the original bytes already sit in a backup file next to the catalogue (E)' {
        Mock Test-CatalogueEdit {
            $script:textSeenByCheck = $NewText
            $script:diskTextDuringCheck = [Text.UTF8Encoding]::new($false).GetString([IO.File]::ReadAllBytes($script:target))
            $script:backupDuringCheck = @(Get-ChildItem -LiteralPath $script:targetDirectory -Filter '*.tmp' | ForEach-Object { [pscustomobject]@{ Name = $_.Name; Bytes = [IO.File]::ReadAllBytes($_.FullName) } })
            return @()
        }

        & $script:write

        Should -Invoke Test-CatalogueEdit -Times 1 -Exactly
        $script:textSeenByCheck | Should -BeExactly $script:diskTextDuringCheck
        $script:textSeenByCheck | Should -BeExactly $script:candidate
        $script:diskTextDuringCheck | Should -Not -BeExactly $script:originalText -Because 'the candidate replaced the original before the check ran'
        @($script:backupDuringCheck).Count | Should -Be 1 -Because 'only the backup is next to the catalogue while the check runs (the temporary file was moved)'
        $script:backupDuringCheck[0].Name | Should -Match '^M365SkuData\.json\.[0-9a-f]{32}\.bak\.tmp$'
        ConvertTo-Base64 $script:backupDuringCheck[0].Bytes | Should -Be (ConvertTo-Base64 $script:originalBytes)
        @(Get-StrayFile $script:targetDirectory).Count | Should -Be 0 -Because 'the backup is deleted once the check passed'
    }

    It 'a disk that holds something else than the candidate is caught by the check and undone: the check reads the FILE, not the candidate text (MX4)' {
        # The move that replaces the catalogue is replaced by one that leaves tampered bytes behind (a disk fault, a scanner rewriting the file).
        # The backup's move back is the real one. Pester 6 no longer falls back to the real command when no filter matches.
        $realMove = Get-Command Move-FileOverwriting -CommandType Function
        Mock Move-FileOverwriting { & $realMove @PesterBoundParameters }
        Mock Move-FileOverwriting {
            [IO.File]::WriteAllBytes($Destination, $script:tamperedBytes)
            [IO.File]::Delete($Source)
        } -ParameterFilter { $Source -notlike '*.bak.tmp' }

        $message = Get-ThrownMessage $script:write

        $message | Should -BeLike "*Self-check failed after writing, the original bytes were restored*added entry 'ZULU' has the wrong name*"
        Should -Invoke Move-FileOverwriting -Times 1 -Exactly -ParameterFilter { $Source -notlike '*.bak.tmp' }
        ConvertTo-Base64 ([IO.File]::ReadAllBytes($script:target)) | Should -Be (ConvertTo-Base64 $script:originalBytes)
        @(Get-StrayFile $script:targetDirectory).Count | Should -Be 0
    }

    It 'puts the original bytes back when the read-back check returns problems: the backup is MOVED over the catalogue, nothing is left behind' {
        Mock Test-CatalogueEdit { $script:onDiskDuringCheck = [IO.File]::ReadAllBytes($script:target); return @('simulated problem') }
        # The mock records the move and leaves the moving to the real function, which tries again when Windows holds a file for a moment.
        $realMove = Get-Command Move-FileOverwriting -CommandType Function
        Mock Move-FileOverwriting {
            $script:moves.Add([pscustomobject]@{ Source = $Source; Destination = $Destination })
            & $realMove @PesterBoundParameters
        }

        { & $script:write } | Should -Throw -ExpectedMessage '*Self-check failed after writing, the original bytes were restored*simulated problem*'

        Should -Invoke Test-CatalogueEdit -Times 1 -Exactly
        ConvertTo-Base64 $script:onDiskDuringCheck | Should -Not -Be (ConvertTo-Base64 $script:originalBytes) -Because 'the candidate was on disk when the check ran'
        ConvertTo-Base64 ([IO.File]::ReadAllBytes($script:target)) | Should -Be (ConvertTo-Base64 $script:originalBytes)
        @(Get-StrayFile $script:targetDirectory).Count | Should -Be 0
        $script:moves.Count | Should -Be 2 -Because 'one move replaces the catalogue, one moves the backup back'
        $script:moves[0].Source | Should -Match '[\\/]M365SkuData\.json\.[0-9a-f]{32}\.tmp$'
        $script:moves[1].Source | Should -Match '[\\/]M365SkuData\.json\.[0-9a-f]{32}\.bak\.tmp$'
        foreach ($move in $script:moves) { $move.Destination | Should -Be $script:target }
        ($script:moves[0].Source -replace '\.tmp$', '') | Should -Be (($script:moves[1].Source -replace '\.bak\.tmp$', ''))
    }

    It 'puts the original bytes back when the read-back check throws' {
        Mock Test-CatalogueEdit { $script:onDiskDuringCheck = [IO.File]::ReadAllBytes($script:target); throw 'simulated check failure' }

        { & $script:write } | Should -Throw -ExpectedMessage '*Self-check threw after writing, the original bytes were restored*simulated check failure*'

        Should -Invoke Test-CatalogueEdit -Times 1 -Exactly
        ConvertTo-Base64 $script:onDiskDuringCheck | Should -Not -Be (ConvertTo-Base64 $script:originalBytes) -Because 'the candidate was on disk when the check ran'
        ConvertTo-Base64 ([IO.File]::ReadAllBytes($script:target)) | Should -Be (ConvertTo-Base64 $script:originalBytes)
        @(Get-StrayFile $script:targetDirectory).Count | Should -Be 0
    }

    It 'when the restore fails as well after a failed check, the backup is KEPT with the original bytes and the error names it (MX2)' {
        Mock Test-CatalogueEdit { return @('simulated problem') }
        # The move that replaces the catalogue is the real one. Pester 6 no longer falls back to the real command when no filter matches.
        $realMove = Get-Command Move-FileOverwriting -CommandType Function
        Mock Move-FileOverwriting { & $realMove @PesterBoundParameters }
        Mock Move-FileOverwriting { throw 'simulated: disk full' } -ParameterFilter { $Source -like '*.bak.tmp' }

        $message = Get-ThrownMessage $script:write

        $message | Should -BeLike '*Self-check failed after writing (simulated problem).*FAILED TOO (simulated: disk full)*'
        $backups = @(Get-ChildItem -LiteralPath $script:targetDirectory -Filter '*.bak.tmp')
        $backups.Count | Should -Be 1
        $message.Contains($backups[0].FullName) | Should -BeTrue -Because 'the error must name the backup'
        ConvertTo-Base64 ([IO.File]::ReadAllBytes($backups[0].FullName)) | Should -Be (ConvertTo-Base64 $script:originalBytes)
        @(Get-ChildItem -LiteralPath $script:targetDirectory -Filter '*.tmp').Count | Should -Be 1 -Because 'only the backup is left, the temporary file is gone'
        Read-Fixture $script:target | Should -BeExactly $script:candidate -Because 'the failed restore leaves the candidate where it is, which is why the backup is kept'
    }

    It 'when the restore fails as well after a check that threw, the same: backup kept, error names it, FAILED TOO (MX2)' {
        Mock Test-CatalogueEdit { throw 'simulated check failure' }
        # The move that replaces the catalogue is the real one. Pester 6 no longer falls back to the real command when no filter matches.
        $realMove = Get-Command Move-FileOverwriting -CommandType Function
        Mock Move-FileOverwriting { & $realMove @PesterBoundParameters }
        Mock Move-FileOverwriting { throw 'simulated: access denied' } -ParameterFilter { $Source -like '*.bak.tmp' }

        $message = Get-ThrownMessage $script:write

        $message | Should -BeLike '*Self-check threw after writing (simulated check failure).*FAILED TOO (simulated: access denied)*'
        $backups = @(Get-ChildItem -LiteralPath $script:targetDirectory -Filter '*.bak.tmp')
        $backups.Count | Should -Be 1
        $message.Contains($backups[0].FullName) | Should -BeTrue
        ConvertTo-Base64 ([IO.File]::ReadAllBytes($backups[0].FullName)) | Should -Be (ConvertTo-Base64 $script:originalBytes)
        @(Get-ChildItem -LiteralPath $script:targetDirectory -Filter '*.tmp').Count | Should -Be 1 -Because 'only the backup is left, the temporary file is gone'
        Read-Fixture $script:target | Should -BeExactly $script:candidate -Because 'the failed restore leaves the candidate where it is, which is why the backup is kept'
    }

    It 'when the replace itself fails, the catalogue is untouched and neither the temporary file nor the backup is left behind (MX1)' {
        Mock Move-FileOverwriting { throw 'simulated: sharing violation' }

        $message = Get-ThrownMessage $script:write

        $message | Should -BeLike '*simulated: sharing violation*'
        ConvertTo-Base64 ([IO.File]::ReadAllBytes($script:target)) | Should -Be (ConvertTo-Base64 $script:originalBytes)
        @(Get-StrayFile $script:targetDirectory).Count | Should -Be 0
    }

    It 'a move that LANDS and then reports a failure (the retry finds the temporary file already moved) keeps the backup: the catalogue may hold an unchecked edit and the error names the backup (J)' {
        $script:moveAttempts = 0
        # The real function makes the move, so a real hold by Windows is waited out inside one attempt and does not change the count.
        $realMove = Get-Command Move-FileOverwriting -CommandType Function
        Mock Move-FileOverwriting {
            Invoke-WithFileRetry -Operation {
                param($from, $to)
                $script:moveAttempts++
                & $realMove -Source $from -Destination $to
                throw [IO.IOException]::new('simulated: the network name is no longer available')
            } -ArgumentList $Source, $Destination
        } -ParameterFilter { $Source -notlike '*.bak.tmp' }

        $message = Get-ThrownMessage $script:write

        $script:moveAttempts | Should -Be 2 -Because 'the first attempt moved the file and failed, the retry found nothing left to move'
        Assert-BackupKept $message
        Read-Fixture $script:target | Should -BeExactly $script:candidate -Because 'the move landed, so the catalogue holds a candidate no check has seen'
    }

    It 'the same when the replace throws an IOException straight after the move landed' {
        $realMove = Get-Command Move-FileOverwriting -CommandType Function
        Mock Move-FileOverwriting {
            & $realMove @PesterBoundParameters
            throw [IO.IOException]::new('simulated: the share dropped the reply')
        } -ParameterFilter { $Source -notlike '*.bak.tmp' }

        $message = Get-ThrownMessage $script:write

        $message | Should -BeLike '*simulated: the share dropped the reply*'
        Assert-BackupKept $message
        Read-Fixture $script:target | Should -BeExactly $script:candidate
    }

    It 'a catalogue that cannot be read after a failed replace keeps the backup too: an unknown state is never proof that the original is there' {
        Mock Move-FileOverwriting { throw [IO.IOException]::new('simulated: sharing violation') }
        $held = [IO.File]::Open($script:target, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
        try {
            $message = Get-ThrownMessage $script:write
        } finally {
            $held.Dispose()
        }

        $message | Should -BeLike '*simulated: sharing violation*'
        Assert-BackupKept $message
        ConvertTo-Base64 ([IO.File]::ReadAllBytes($script:target)) | Should -Be (ConvertTo-Base64 $script:originalBytes)
    }

    It 'a backup that cannot be deleted after a good write is a warning that names it, not a failure' {
        Mock Remove-Item { throw 'simulated: file in use' } -ParameterFilter { $LiteralPath -like '*.bak.tmp' }

        $output = @(& $script:write 3>&1)

        Read-Fixture $script:target | Should -BeExactly $script:candidate
        $warnings = @($output | Where-Object { $_ -is [Management.Automation.WarningRecord] } | ForEach-Object { $_.Message })
        $warnings.Count | Should -Be 1
        $warnings[0] | Should -BeLike '*Could not delete the leftover file*.bak.tmp*simulated: file in use*'
        $backups = @(Get-ChildItem -LiteralPath $script:targetDirectory -Filter '*.bak.tmp')
        $backups.Count | Should -Be 1
        ConvertTo-Base64 ([IO.File]::ReadAllBytes($backups[0].FullName)) | Should -Be (ConvertTo-Base64 $script:originalBytes)
    }
}

Describe 'Update-SkuFriendlyNames -- a file operation Windows refuses for a moment is tried again' {
    BeforeEach {
        # A test run once hit "Access to the path is denied" on the replace of a freshly written file: a scanner or indexer holding it for a moment.
        $script:attempts = 0
        $script:hold = $null
        Mock Start-Sleep {}
    }

    AfterEach {
        if ($null -ne $script:hold) { $script:hold.Dispose(); $script:hold = $null }
    }

    It 'retries an IOException and an UnauthorizedAccessException, pausing between attempts, and succeeds on the first free attempt' {
        Invoke-WithFileRetry -Operation {
            $script:attempts++
            if ($script:attempts -eq 1) { throw [IO.IOException]::new('simulated: sharing violation') }
            if ($script:attempts -eq 2) { throw [UnauthorizedAccessException]::new('simulated: access denied') }
        }

        $script:attempts | Should -Be 3
        Should -Invoke Start-Sleep -Times 2 -Exactly -ParameterFilter { $Milliseconds -eq $script:FileRetryDelayMilliseconds }
    }

    It 'gives up after the configured number of attempts and lets the LAST error through' {
        $message = Get-ThrownMessage { Invoke-WithFileRetry -Operation { $script:attempts++; throw [IO.IOException]::new("simulated: attempt $($script:attempts)") } }

        $script:attempts | Should -Be $script:FileRetryAttempts
        $message | Should -BeLike "*simulated: attempt $($script:FileRetryAttempts)"
        Should -Invoke Start-Sleep -Times ($script:FileRetryAttempts - 1) -Exactly
    }

    It 'never retries a missing file or directory, nor any other kind of error' {
        foreach ($failure in @([IO.FileNotFoundException]::new('missing file'), [IO.DirectoryNotFoundException]::new('missing directory'), [ArgumentException]::new('bad argument'))) {
            $script:attempts = 0
            $thrown = $failure
            $message = Get-ThrownMessage { Invoke-WithFileRetry -Operation { $script:attempts++; throw $thrown } }
            $message | Should -Be $failure.Message
            $script:attempts | Should -Be 1 -Because "$($failure.GetType().Name) is permanent"
        }
        Should -Invoke Start-Sleep -Times 0 -Exactly
    }

    It 'a replace that fails while the destination is held succeeds once the hold is released (real files; the pause is where the hold ends)' {
        $fixture = New-Fixture
        $source = Join-Path $fixture.Dir 'moving.tmp'
        $destination = Join-Path $fixture.Dir 'target.txt'
        [IO.File]::WriteAllText($source, 'new')
        [IO.File]::WriteAllText($destination, 'old')
        $script:hold = [IO.File]::Open($destination, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
        Mock Start-Sleep { $script:hold.Dispose() }

        Move-FileOverwriting -Source $source -Destination $destination

        [IO.File]::ReadAllText($destination) | Should -Be 'new'
        Test-Path -LiteralPath $source | Should -BeFalse
        Should -Invoke Start-Sleep -Times 1 -Exactly
    }

    It 'a delete that fails while the file is held succeeds once the hold is released, without a warning' {
        $fixture = New-Fixture
        $leftover = Join-Path $fixture.Dir 'leftover.bak.tmp'
        [IO.File]::WriteAllText($leftover, 'x')
        $script:hold = [IO.File]::Open($leftover, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
        Mock Start-Sleep { $script:hold.Dispose() }

        $output = @(Clear-StrayFile -Path $leftover 3>&1)

        Test-Path -LiteralPath $leftover | Should -BeFalse
        @($output | Where-Object { $_ -is [Management.Automation.WarningRecord] }).Count | Should -Be 0
        Should -Invoke Start-Sleep -Times 1 -Exactly
    }

    It 'a delete that stays refused ends as ONE warning that names the file, after every attempt' {
        $fixture = New-Fixture
        $leftover = Join-Path $fixture.Dir 'leftover.bak.tmp'
        [IO.File]::WriteAllText($leftover, 'x')
        $script:hold = [IO.File]::Open($leftover, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)

        $output = @(Clear-StrayFile -Path $leftover 3>&1)

        $warnings = @($output | Where-Object { $_ -is [Management.Automation.WarningRecord] } | ForEach-Object { $_.Message })
        $warnings.Count | Should -Be 1
        $warnings[0].Contains($leftover) | Should -BeTrue
        $warnings[0] | Should -BeLike '*Could not delete the leftover file*'
        Should -Invoke Start-Sleep -Times ($script:FileRetryAttempts - 1) -Exactly
        $script:hold.Dispose()
        $script:hold = $null
        Test-Path -LiteralPath $leftover | Should -BeTrue
    }

    It 'Move-FileOverwriting and Clear-StrayFile go through the retry helper (a Mock of it swallows the operation)' {
        $fixture = New-Fixture
        $source = Join-Path $fixture.Dir 'stays.tmp'
        $destination = Join-Path $fixture.Dir 'never-created.txt'
        [IO.File]::WriteAllText($source, 'x')
        Mock Invoke-WithFileRetry {}

        Move-FileOverwriting -Source $source -Destination $destination
        Clear-StrayFile -Path $source

        Should -Invoke Invoke-WithFileRetry -Times 2 -Exactly
        Test-Path -LiteralPath $source | Should -BeTrue
        Test-Path -LiteralPath $destination | Should -BeFalse
    }
}

Describe 'Update-SkuFriendlyNames -- the catalogue path is written only through Write-CatalogueEdit (AST pin)' {
    BeforeAll {
        # [IO.File], [System.IO.File], [IO.Directory] and a bare [File] / [Directory] (a script that says 'using namespace System.IO')
        # all end in these; the match is on the last dotted segment of the type name.
        $script:writeTypeLeaves = @('File', 'Directory')
        $script:writeStatics = @('WriteAllBytes', 'WriteAllText', 'WriteAllLines', 'AppendAllText', 'AppendAllLines', 'Move', 'Copy', 'Delete', 'Replace', 'Create', 'CreateText', 'AppendText', 'Open', 'OpenWrite', 'SetAttributes', 'CreateDirectory',
            'WriteAllBytesAsync', 'WriteAllTextAsync', 'WriteAllLinesAsync', 'AppendAllTextAsync', 'AppendAllLinesAsync', 'OpenHandle')
        # Types the tool never needs: naming one at all (a constructor, a cast, a static, New-Object) is a violation, because each can
        # write or delete a file. Instance members that write or delete are flagged on any receiver ((Get-Item $x).Delete()); String's
        # Replace is deliberately not among them.
        $script:handleTypeLeaves = @('FileStream', 'StreamWriter', 'FileInfo', 'DirectoryInfo')
        $script:handleTypePattern = '(?i)\b(FileStream|StreamWriter|FileInfo|DirectoryInfo)\b'
        $script:writeInstanceMembers = @('Delete', 'MoveTo', 'CopyTo', 'Create', 'CreateText', 'AppendText', 'OpenWrite', 'Open', 'Encrypt', 'Decrypt', 'SetAccessControl')
        $script:writeCommands = @('Set-Content', 'Add-Content', 'Out-File', 'Clear-Content', 'Move-Item', 'Copy-Item', 'Remove-Item', 'Rename-Item', 'New-Item', 'Set-ItemProperty', 'Tee-Object', 'Export-Csv', 'Export-Clixml',
            'sc', 'ac', 'clc', 'mi', 'mv', 'move', 'cpi', 'cp', 'copy', 'ri', 'rm', 'rd', 'del', 'erase', 'rni', 'ren', 'ni', 'sp')
        # The functions allowed to touch files at all, and the only functions allowed to CALL the generic file helpers.
        $script:writeAllowed = @('Write-CatalogueEdit', 'Move-FileOverwriting', 'Clear-StrayFile')
        $script:helperCallers = @('Write-CatalogueEdit', 'Restore-CatalogueFromBackup')
        $script:restoreCallers = @('Write-CatalogueEdit')
        # The one script-level binding of $reportFull the tool is allowed.
        $script:reportFullSource = '[IO.Path]::GetFullPath($PSCmdlet.GetUnresolvedProviderPathFromPSPath($ReportPath))'
        $script:reportFullNamePattern = '(?i)^(\w+:)?reportFull$'

        function Get-EnclosingFunction {
            param([Parameter(Mandatory)]$Node)
            for ($current = $Node.Parent; $null -ne $current; $current = $current.Parent) {
                if ($current -is [Management.Automation.Language.FunctionDefinitionAst]) { return $current.Name }
            }
            return ''
        }

        function Get-WriteSite {
            # Every place the script text can write, move, copy or delete a file: static [IO.File]/[IO.Directory] calls (incl. the *Async
            # writers and OpenHandle, any spelling of the type, a quoted member name), instance members such as .Delete() / .MoveTo(),
            # any mention of FileStream / StreamWriter / FileInfo / DirectoryInfo (constructor, cast, static, New-Object), file cmdlets
            # (and their aliases), file redirections. A STATIC pin: dynamic invocation (Invoke-Expression, a computed command name, a
            # native executable) is out of its reach.
            param([Parameter(Mandatory)][string]$ScriptText)
            $parsed = [Management.Automation.Language.Parser]::ParseInput($ScriptText, [ref]$null, [ref]$null)
            $nodes = $parsed.FindAll({
                    param($node)
                    if ($node -is [Management.Automation.Language.InvokeMemberExpressionAst]) {
                        $isConstantMember = $node.Member -is [Management.Automation.Language.StringConstantExpressionAst]
                        $memberName = if ($isConstantMember) { $node.Member.Value } else { $node.Member.Extent.Text }
                        if ($node.Static -and $node.Expression -is [Management.Automation.Language.TypeExpressionAst]) {
                            # A member name that is computed ([IO.File]::$method(...)) cannot be checked against the list, so it counts.
                            $leaf = ($node.Expression.TypeName.Name -split '\.')[-1]
                            return ($leaf -in $script:writeTypeLeaves -and (-not $isConstantMember -or $memberName -in $script:writeStatics))
                        }
                        return (-not $node.Static -and $memberName -in $script:writeInstanceMembers)
                    }
                    if ($node -is [Management.Automation.Language.TypeExpressionAst] -or $node -is [Management.Automation.Language.TypeConstraintAst]) {
                        return ((($node.TypeName.Name -split '\.')[-1]) -in $script:handleTypeLeaves)
                    }
                    if ($node -is [Management.Automation.Language.CommandAst]) {
                        $commandName = $node.GetCommandName()
                        return ($commandName -in $script:writeCommands -or ($commandName -eq 'New-Object' -and $node.Extent.Text -match $script:handleTypePattern))
                    }
                    if ($node -is [Management.Automation.Language.FileRedirectionAst]) { return ($node.Location.Extent.Text -ne '$null') }
                    return $false
                }, $true)
            return @(foreach ($node in $nodes) {
                    $isMember = $node -is [Management.Automation.Language.InvokeMemberExpressionAst]
                    [pscustomobject]@{
                        Line = $node.Extent.StartLineNumber
                        Text = $node.Extent.Text
                        Function = (Get-EnclosingFunction $node)
                        Member = $(if ($isMember) { if ($node.Member -is [Management.Automation.Language.StringConstantExpressionAst]) { $node.Member.Value } else { $node.Member.Extent.Text } } else { '' })
                        FirstArgument = $(if ($isMember -and $node.Arguments.Count -gt 0) { $node.Arguments[0].Extent.Text } else { '' })
                    }
                })
        }

        function Get-WriteViolation {
            # A write site outside the allowed functions, unless it is the script-level report write (File.WriteAllText whose FIRST argument
            # is exactly $reportFull, never the catalogue path); a call to a generic file helper from a function that is not the write/restore
            # pair; and a call to Restore-CatalogueFromBackup from anywhere but Write-CatalogueEdit.
            param([Parameter(Mandatory)][string]$ScriptText)
            $violations = [Collections.Generic.List[string]]::new()
            foreach ($site in @(Get-WriteSite $ScriptText)) {
                if ($site.Function -in $script:writeAllowed) { continue }
                if ($site.Function -eq '' -and $site.Member -eq 'WriteAllText' -and $site.FirstArgument -eq '$reportFull') { continue }
                $violations.Add("line $($site.Line) in '$($site.Function)': $($site.Text)")
            }
            $parsed = [Management.Automation.Language.Parser]::ParseInput($ScriptText, [ref]$null, [ref]$null)
            $helperCalls = $parsed.FindAll({ param($node) $node -is [Management.Automation.Language.CommandAst] -and $node.GetCommandName() -in @('Move-FileOverwriting', 'Clear-StrayFile') }, $true)
            foreach ($call in $helperCalls) {
                $caller = Get-EnclosingFunction $call
                if ($caller -notin $script:helperCallers) { $violations.Add("line $($call.Extent.StartLineNumber): '$($call.Extent.Text)' called from '$caller'") }
            }
            $restoreCalls = $parsed.FindAll({ param($node) $node -is [Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Restore-CatalogueFromBackup' }, $true)
            foreach ($call in $restoreCalls) {
                $caller = Get-EnclosingFunction $call
                if ($caller -notin $script:restoreCallers) { $violations.Add("line $($call.Extent.StartLineNumber): '$($call.Extent.Text)' called from '$caller'") }
            }
            return $violations.ToArray()
        }

        function Get-ReportFullBinding {
            # Every place the script text can give $reportFull a value: an assignment of any operator (typed or not, any scope prefix),
            # a foreach variable, the *-Variable cmdlets and their aliases, and a [ref] of it.
            param([Parameter(Mandatory)][string]$ScriptText)
            $parsed = [Management.Automation.Language.Parser]::ParseInput($ScriptText, [ref]$null, [ref]$null)
            $nodes = $parsed.FindAll({
                    param($node)
                    if ($node -is [Management.Automation.Language.AssignmentStatementAst]) {
                        return (@($node.Left.FindAll({ param($inner) $inner -is [Management.Automation.Language.VariableExpressionAst] -and $inner.VariablePath.UserPath -match $script:reportFullNamePattern }, $true)).Count -gt 0)
                    }
                    if ($node -is [Management.Automation.Language.ForEachStatementAst]) { return ($node.Variable.VariablePath.UserPath -match $script:reportFullNamePattern) }
                    if ($node -is [Management.Automation.Language.CommandAst]) {
                        return ($node.GetCommandName() -in @('Set-Variable', 'New-Variable', 'Remove-Variable', 'Clear-Variable', 'sv', 'set', 'nv', 'rv', 'clv') -and $node.Extent.Text -match '(?i)reportFull')
                    }
                    if ($node -is [Management.Automation.Language.ConvertExpressionAst]) {
                        return ($node.Type.TypeName.Name -eq 'ref' -and $node.Child.Extent.Text -match '(?i)reportFull')
                    }
                    return $false
                }, $true)
            return @(foreach ($node in $nodes) {
                    [pscustomobject]@{
                        Line = $node.Extent.StartLineNumber
                        Text = $node.Extent.Text
                        Function = (Get-EnclosingFunction $node)
                        Right = $(if ($node -is [Management.Automation.Language.AssignmentStatementAst]) { $node.Right.Extent.Text } else { '' })
                        IsPlainAssignment = ($node -is [Management.Automation.Language.AssignmentStatementAst] -and $node.Operator -eq [Management.Automation.Language.TokenKind]::Equals)
                    }
                })
        }

        function Get-ReportFullViolation {
            # $reportFull is bound exactly once, by a plain script-level assignment of the resolved ReportPath: nothing can later point the
            # report write (whose first argument is $reportFull) at another file.
            param([Parameter(Mandatory)][string]$ScriptText)
            $bindings = @(Get-ReportFullBinding $ScriptText)
            if ($bindings.Count -ne 1) { return @("`$reportFull is bound $($bindings.Count) times, expected exactly 1: " + (($bindings | ForEach-Object { "line $($_.Line)" }) -join ', ')) }
            $binding = $bindings[0]
            $violations = [Collections.Generic.List[string]]::new()
            if (-not $binding.IsPlainAssignment -or $binding.Function -ne '') { $violations.Add("line $($binding.Line): the one binding must be a plain assignment in the script body: $($binding.Text)") }
            if ($binding.Right -cne $script:reportFullSource) { $violations.Add("line $($binding.Line): `$reportFull must be $($script:reportFullSource), not $($binding.Right)") }
            return $violations.ToArray()
        }

        $script:toolText = [IO.File]::ReadAllText((Resolve-Path $script:toolPath).Path)
    }

    It 'the tool has no write site outside Write-CatalogueEdit and its two file helpers, except the one report write, which targets $reportFull' {
        $violations = @(Get-WriteViolation $script:toolText)
        $violations.Count | Should -Be 0 -Because ($violations -join ' // ')

        $sites = @(Get-WriteSite $script:toolText)
        @($sites | Where-Object { $_.Function -eq 'Write-CatalogueEdit' }).Count | Should -BeGreaterOrEqual 2 -Because 'the pin must be able to see the real writes (non-vacuous)'
        @($sites | Where-Object { $_.Function -eq 'Move-FileOverwriting' }).Count | Should -Be 1
        $scriptLevel = @($sites | Where-Object { $_.Function -eq '' })
        $scriptLevel.Count | Should -Be 1
        $scriptLevel[0].Text | Should -BeLike '*WriteAllText($reportFull,*'
    }

    It 'Write-CatalogueEdit is called exactly once, from the script body, with -Path $SkuDataPath' {
        $parsed = [Management.Automation.Language.Parser]::ParseInput($script:toolText, [ref]$null, [ref]$null)
        $calls = @($parsed.FindAll({ param($node) $node -is [Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Write-CatalogueEdit' }, $true))
        $calls.Count | Should -Be 1
        (Get-EnclosingFunction $calls[0]) | Should -Be ''
        $calls[0].Extent.Text | Should -Match '-Path \$SkuDataPath\b'
    }

    It 'Restore-CatalogueFromBackup is called exactly once, from Write-CatalogueEdit: nothing else may move a backup over a file' {
        $parsed = [Management.Automation.Language.Parser]::ParseInput($script:toolText, [ref]$null, [ref]$null)
        $calls = @($parsed.FindAll({ param($node) $node -is [Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Restore-CatalogueFromBackup' }, $true))
        $calls.Count | Should -Be 1
        (Get-EnclosingFunction $calls[0]) | Should -Be 'Write-CatalogueEdit'
    }

    It '$reportFull is bound exactly once, by a plain script-level assignment of the resolved ReportPath: nothing can later point the report write at another file' {
        @(Get-ReportFullBinding $script:toolText).Count | Should -Be 1
        $violations = @(Get-ReportFullViolation $script:toolText)
        $violations.Count | Should -Be 0 -Because ($violations -join ' // ')
    }

    It 'negative controls: each spelling listed here is flagged as a write to the catalogue path (a static pin: dynamic invocation such as Invoke-Expression, a computed command name or a native executable is out of its reach)' {
        $rogue = @(
            '[IO.File]::WriteAllBytes($SkuDataPath, $bytes)',
            '[System.IO.File]::WriteAllText($SkuDataPath, $text)',
            'Set-Content -LiteralPath $SkuDataPath -Value $text',
            '$text | Out-File $SkuDataPath',
            '$text | Out-File -LiteralPath $SkuDataPath',
            "'x' > `$SkuDataPath",
            '[IO.File]::Move($temp, $SkuDataPath, $true)',
            'Move-Item $temp $SkuDataPath',
            'Remove-Item -LiteralPath $SkuDataPath',
            '$target = $SkuDataPath; [IO.File]::WriteAllBytes($target, $bytes)',
            'Move-FileOverwriting -Source $temp -Destination $SkuDataPath',
            'function Merge-Anything { [IO.File]::Move($a, $SkuDataPath, $true) }',
            'function Merge-Anything { Move-FileOverwriting -Source $a -Destination $b }',
            'function Write-Elsewhere { Clear-StrayFile -Path $a }',
            # the *Async writers and OpenHandle
            '[IO.File]::WriteAllBytesAsync($SkuDataPath, $bytes).Wait()',
            '[IO.File]::WriteAllTextAsync($SkuDataPath, $text).Wait()',
            '[System.IO.File]::WriteAllLinesAsync($SkuDataPath, $lines).Wait()',
            '[IO.File]::AppendAllTextAsync($SkuDataPath, $text).Wait()',
            '[IO.File]::AppendAllLinesAsync($SkuDataPath, $lines).Wait()',
            '$handle = [IO.File]::OpenHandle($SkuDataPath, [IO.FileMode]::Create, [IO.FileAccess]::Write)',
            # FileStream / StreamWriter / FileInfo / DirectoryInfo: constructors, casts, statics, New-Object, instance members
            '$stream = [IO.FileStream]::new($SkuDataPath, [IO.FileMode]::Create)',
            '$stream = [System.IO.FileStream]::new($SkuDataPath, [IO.FileMode]::Open, [IO.FileAccess]::Write)',
            '$writer = [IO.StreamWriter]::new($SkuDataPath)',
            '$writer = New-Object IO.StreamWriter $SkuDataPath',
            '$stream = New-Object -TypeName System.IO.FileStream -ArgumentList $SkuDataPath, "Create"',
            '[IO.FileInfo]::new($temp).MoveTo($SkuDataPath, $true)',
            '[IO.FileInfo]::new($temp).CopyTo($SkuDataPath, $true)',
            '([IO.FileInfo]$SkuDataPath).Delete()',
            '(Get-Item -LiteralPath $SkuDataPath).Delete()',
            '(Get-Item -LiteralPath $SkuDataPath).MoveTo($other)',
            '$info = [IO.DirectoryInfo]::new($folder)',
            # spelling variants of the File type and member
            "using namespace System.IO`n[File]::WriteAllBytes(`$SkuDataPath, `$bytes)",
            '[IO.File]::"WriteAllBytes"($SkuDataPath, $bytes)',
            '[IO.File]::$method($SkuDataPath, $bytes)',
            # the restore helper moves a backup over a file
            'Restore-CatalogueFromBackup -Path $SkuDataPath -BackupPath $CsvPath -Reason ''x''',
            'function Merge-Anything { Restore-CatalogueFromBackup -Path $a -BackupPath $b -Reason ''x'' }')
        foreach ($snippet in $rogue) {
            @(Get-WriteViolation $snippet).Count | Should -BeGreaterThan 0 -Because "'$snippet' writes the catalogue and must be flagged"
        }
    }

    It 'negative controls: the allowed shapes pass (the report write, a write inside Write-CatalogueEdit, the helpers called from the write/restore pair, reads and ordinary string and collection members)' {
        $allowed = @(
            '[IO.File]::WriteAllText($reportFull, $markdown, $encoding)',
            'function Write-CatalogueEdit { [IO.File]::WriteAllBytes($temporaryPath, $bytes); Move-FileOverwriting -Source $a -Destination $Path; Clear-StrayFile -Path $a }',
            'function Write-CatalogueEdit { Restore-CatalogueFromBackup -Path $Path -BackupPath $backupPath -Reason $reason }',
            'function Restore-CatalogueFromBackup { Move-FileOverwriting -Source $BackupPath -Destination $Path }',
            'function Move-FileOverwriting { [IO.File]::Move($Source, $Destination, $true) }',
            '$value = [IO.File]::ReadAllBytes($SkuDataPath)',
            '$value = [IO.File]::ReadAllText($Path, $encoding)',
            '$list = [Collections.Generic.List[object]]::new(); $list.Add(1); $clean = $text.Replace("a", "b").Trim()',
            '$builder = [Text.StringBuilder]::new(); [void]$builder.Append("x")',
            '$report | Write-Host 6>$null')
        foreach ($snippet in $allowed) {
            @(Get-WriteViolation $snippet).Count | Should -Be 0 -Because "'$snippet' must not be flagged"
        }
    }

    It 'the pins catch what a rogue line appended to the REAL tool would do: a script-level Restore-CatalogueFromBackup, a $reportFull reassignment, a WriteAllBytesAsync onto the catalogue' {
        @(Get-WriteViolation $script:toolText).Count | Should -Be 0 -Because 'control: the real tool is clean'
        @(Get-ReportFullViolation $script:toolText).Count | Should -Be 0

        $restoreFromBody = $script:toolText + "`r`nRestore-CatalogueFromBackup -Path `$SkuDataPath -BackupPath `$CsvPath -Reason 'x'`r`n"
        $asyncWrite = $script:toolText + "`r`n[IO.File]::WriteAllBytesAsync(`$SkuDataPath, `$originalBytes).Wait()`r`n"
        $reassigned = $script:toolText + "`r`n`$reportFull = `$SkuDataPath`r`n"
        $reassignedEarly = $script:toolText.Replace('$reportProblem = Get-ReportPathProblem', '$reportFull = $SkuDataPath' + "`r`n    " + '$reportProblem = Get-ReportPathProblem')
        $reassignedEarly | Should -Not -BeExactly $script:toolText -Because 'the early reassignment must have been inserted'

        (@(Get-WriteViolation $restoreFromBody) -join ' ') | Should -BeLike "*Restore-CatalogueFromBackup*called from ''*"
        (@(Get-WriteViolation $asyncWrite) -join ' ') | Should -BeLike '*WriteAllBytesAsync*'
        @(Get-ReportFullViolation $reassigned).Count | Should -BeGreaterThan 0
        @(Get-ReportFullViolation $reassignedEarly).Count | Should -BeGreaterThan 0
        @(Get-ReportFullViolation ($script:toolText + "`r`n`$reportFull += 'x'`r`n")).Count | Should -BeGreaterThan 0
        @(Get-ReportFullViolation ($script:toolText + "`r`nSet-Variable reportFull `$SkuDataPath`r`n")).Count | Should -BeGreaterThan 0
        @(Get-ReportFullViolation ($script:toolText + "`r`nforeach (`$reportFull in `$x) { }`r`n")).Count | Should -BeGreaterThan 0
        @(Get-ReportFullViolation ($script:toolText + "`r`n`$null = Get-Foo -Out ([ref]`$reportFull)`r`n")).Count | Should -BeGreaterThan 0
    }
}

Describe 'Update-SkuFriendlyNames -- helpers' {
    It 'ConvertTo-CleanText turns NO-BREAK SPACE into a space, drops zero-width characters and trims' {
        ConvertTo-CleanText ($script:nbsp + 'a' + $script:nbsp + 'b' + [char]0x200B + [char]0xFEFF + ' ') | Should -BeExactly 'a b'
        ConvertTo-CleanText $null | Should -BeExactly ''
    }

    It 'Get-FoldKey drops whitespace and trailing underscores and lower-cases' {
        Get-FoldKey 'DYN365_ ENTERPRISE _RELATIONSHIP_SALES' | Should -BeExactly 'dyn365_enterprise_relationship_sales'
        Get-FoldKey 'Dynamics_365_Multi_app_' | Should -BeExactly 'dynamics_365_multi_app'
        Get-FoldKey 'Dynamics_365_Multi_app' | Should -BeExactly 'dynamics_365_multi_app'
    }
}
