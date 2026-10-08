# SkuFriendlyNamesRefresh.Tests.ps1 -- tools/Update-SkuFriendlyNames.ps1 (catalogue refresh from Microsoft's CSV).
#
# The tool adds product names for licence part numbers the catalogue lacks, from the CSV Microsoft
# publishes ("Product names and service plan identifiers for licensing", one row per service plan).
# Contract pinned here, every fixture synthetic (a few-entry catalogue and a few-row CSV in TestDrive):
#   - report only unless -Apply; an existing entry is NEVER renamed (the CSV lags the catalogue, a
#     difference is only reported); an entry is NEVER removed; no other top-level key is touched;
#   - NO-BREAK SPACE ids/names match their space spelling; a typo'd twin (same fold key) is reported,
#     not added; a multi-name id takes its first name and is reported;
#   - additions are written textually: sorted block -> sorted position, otherwise before the closing
#     brace, commas right, the file's own line ending kept, new text ASCII (\uXXXX escapes);
#   - -Apply is idempotent, and its self-check (Test-CatalogueEdit) can actually fail: it is exercised
#     directly with crafted bad edits, because no fixture can make the tool itself produce one.
# Pester 5.7.1.

BeforeAll {
    $script:toolPath = Join-Path $PSScriptRoot '../tools/Update-SkuFriendlyNames.ps1'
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
            [string]$RawCsv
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
        return [pscustomobject]@{ Dir = $dir; Json = $jsonPath; Csv = $csvPath; Report = (Join-Path $dir 'report.md'); Eol = $Eol }
    }

    function Invoke-Tool {
        param([Parameter(Mandatory)][object]$Fixture, [switch]$Apply, [string]$ReportPath)
        $arguments = @{ CsvPath = $Fixture.Csv; SkuDataPath = $Fixture.Json }
        if ($Apply) { $arguments['Apply'] = $true }
        if ($ReportPath) { $arguments['ReportPath'] = $ReportPath }
        return (& $script:toolPath @arguments 6>$null 3>$null)
    }

    function Read-Fixture { param([string]$Path) return [IO.File]::ReadAllText($Path, [Text.UTF8Encoding]::new($false, $true)) }
    function Get-Hash { param([string]$Path) return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash }
    function Get-Line { param([string]$Text) return @([regex]::Split($Text, '(?<=\n)') | Where-Object { $_ -ne '' }) }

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
        @(Get-ChildItem -LiteralPath $fixture.Dir).Count | Should -Be 2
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

    It 'escapes a quote, a backslash and a tab in both key and name, and they round-trip' {
        $id = 'ODD"ID' + $script:bs + 'X'
        $name = 'Say "hi"' + $script:bs + "there`tnow"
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
        $report.Contains('| MULTI_APP_ | MULTI_APP |') | Should -BeTrue
        $report.Contains('| DELTA | Delta Product | Delta Renamed |') | Should -BeTrue
        $report.Contains('Gamma Product / Gamma Other') | Should -BeTrue
        $report.Contains('- `ONLY_HERE`') | Should -BeTrue
        $result.Applied | Should -BeFalse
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
