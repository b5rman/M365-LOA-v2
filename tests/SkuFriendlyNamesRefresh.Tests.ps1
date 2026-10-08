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
#     block's own text (a date-like name is not a DateTime); an id or name holding a control character
#     is skipped and reported, never written; header cells are trimmed;
#   - additions are written textually: sorted block -> sorted position, otherwise before the closing
#     brace, commas right, the block's own line ending kept, new text ASCII (\uXXXX escapes);
#   - every part number added (or that would be) is looked up in the price list: those with no row are
#     warned about, returned as AddedWithoutPrice and reported, never blocked; a 0.00 row is priced; a
#     missing or unreadable price list is a warning and leaves every addition unpriced;
#   - relative CsvPath / SkuDataPath / PricingPath / ReportPath resolve against PowerShell's location;
#   - -Apply is idempotent. Its self-check (Test-CatalogueEdit) can actually fail: the tool's own
#     pre-write check refuses a block whose last entry carries a trailing comma when a key would land
#     before it (pinned through the tool), a block that the text and the JSON parser read differently
#     is refused, and every other bad edit is exercised directly with a crafted candidate. The write
#     itself (Write-CatalogueEdit) puts the original bytes back when the read-back check returns problems
#     OR throws; that check is replaced by a Mock, because no fixture makes a correct candidate read back
#     wrong.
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

    function Read-Fixture { param([string]$Path) return [IO.File]::ReadAllText($Path, [Text.UTF8Encoding]::new($false, $true)) }
    function Get-Hash { param([string]$Path) return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash }
    function Get-StrayFile {
        # Anything in the fixture folder besides the fixture's own files (a leftover temporary file would show here).
        param([Parameter(Mandatory)][string]$Directory)
        return @(Get-ChildItem -LiteralPath $Directory -File | Where-Object { $_.Name -notin @('M365SkuData.json', 'licensing.csv', 'M365SkuPricing.csv') })
    }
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
        $skipped | Should -Contain ('LINE' + $script:bs + 'u000ABREAK :: the id holds a control character')
        $skipped | Should -Contain ('BELL' + $script:bs + 'u0007ID :: the id holds a control character')
        $skipped | Should -Contain 'TAB_NAME :: a display name holds a control character and was dropped'
        $skipped | Should -Contain 'TAB_NAME :: the CSV carries no usable display name for it'
        $skipped | Should -Contain 'CR_NAME :: a display name holds a control character and was dropped'
        $skipped | Should -Contain 'ESC_NAME :: a display name holds a control character and was dropped'
        $skipped | Should -Contain 'TAB_NAME_OK :: a display name holds a control character and was dropped'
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
        $report | Should -Match '## Skipped, not added \(9\)'
        $report.Contains('| LINE' + $script:bs + 'u000ABREAK | the id holds a control character |') | Should -BeTrue
        [regex]::IsMatch($report, '[\x00-\x09\x0B-\x1F\x7F]') | Should -BeFalse
    }

    It 'a catalogue entry whose CSV name holds a control character is still matched: not catalogue-only, not a name difference' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'GAMMA' ('Gamma' + "`t" + 'Product')))

        $run = Invoke-ToolWithWarnings $fixture

        $run.Result.CatalogueOnly | Should -Not -Contain 'GAMMA'
        @($run.Result.NameDifferences).Count | Should -Be 0
        @($run.Result.Skipped).Count | Should -Be 1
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

Describe 'Update-SkuFriendlyNames -- additions without a price row' {
    BeforeAll {
        function New-PriceCsv {
            param([string[]]$Line)
            return ('SkuPartNumber,MonthlyPriceEUR' + "`r`n" + (($Line -join "`r`n") + "`r`n"))
        }
    }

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

    It 'matches the price row the way ids are matched: case-insensitively and after the same normalisation' {
        $fixture = New-Fixture -Rows @((New-CsvRow 'ALPHA' 'Alpha Product'), (New-CsvRow 'ZULU' 'Zulu Product'), (New-CsvRow ('NEW' + $script:nbsp + 'ID') 'New Id')) `
            -PriceCsv (New-PriceCsv 'alpha,2.00', ('ZULU' + $script:nbsp + ',3.00'), 'NEW ID,4.00')

        $run = Invoke-ToolWithWarnings $fixture

        @($run.Result.Added).Count | Should -Be 3
        @($run.Result.AddedWithoutPrice).Count | Should -Be 0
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

    It 'defaults PricingPath to the repo root price list, and that file reads with this reader (header drift would fail here)' {
        $toolFile = (Resolve-Path $script:toolPath).Path
        $parsed = [Management.Automation.Language.Parser]::ParseFile($toolFile, [ref]$null, [ref]$null)
        $default = ($parsed.ParamBlock.Parameters | Where-Object { $_.Name.VariablePath.UserPath -eq 'PricingPath' }).DefaultValue.Extent.Text
        $default | Should -Match 'M365SkuPricing\.csv'
        $repoPricing = Join-Path (Split-Path -Parent (Split-Path -Parent $toolFile)) 'M365SkuPricing.csv'
        Test-Path -LiteralPath $repoPricing | Should -BeTrue

        $priced = Read-PricedPartNumberSet -Path $repoPricing

        $priced.Contains('spe_e3') | Should -BeTrue
        $priced.Count | Should -BeGreaterThan 100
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

Describe 'Update-SkuFriendlyNames -- the written file is read back, and undone when that check fails or throws' {
    BeforeEach {
        $fixture = New-Fixture
        $script:target = $fixture.Json
        $script:targetDirectory = $fixture.Dir
        $script:originalBytes = [IO.File]::ReadAllBytes($fixture.Json)
        $script:originalText = [Text.UTF8Encoding]::new($false, $true).GetString($script:originalBytes)
        $script:candidate = $script:originalText.Replace('    "ZETA": "Zeta Product"', '    "ZETA": "Zeta Product",' + $script:crlf + '    "ZULU": "Zulu Product"')
        $script:onDiskDuringCheck = $null
        $script:zuluOnly = @([pscustomobject]@{ Sku = 'ZULU'; Name = 'Zulu Product' })
    }

    It 'control: a good candidate is written, verified and kept, and no temporary file is left' {
        Write-CatalogueEdit -Path $script:target -OriginalBytes $script:originalBytes -OriginalText $script:originalText -CandidateText $script:candidate -Added $script:zuluOnly

        Read-Fixture $script:target | Should -BeExactly $script:candidate
        @(Get-StrayFile $script:targetDirectory).Count | Should -Be 0
    }

    It 'puts the original bytes back when the read-back check returns problems' {
        Mock Test-CatalogueEdit { $script:onDiskDuringCheck = [IO.File]::ReadAllBytes($script:target); return @('simulated problem') }

        { Write-CatalogueEdit -Path $script:target -OriginalBytes $script:originalBytes -OriginalText $script:originalText -CandidateText $script:candidate -Added $script:zuluOnly } |
            Should -Throw -ExpectedMessage '*Self-check failed after writing, the original bytes were restored*simulated problem*'

        Should -Invoke Test-CatalogueEdit -Times 1 -Exactly
        [Convert]::ToBase64String($script:onDiskDuringCheck) | Should -Not -Be ([Convert]::ToBase64String($script:originalBytes)) -Because 'the candidate was on disk when the check ran'
        [Convert]::ToBase64String([IO.File]::ReadAllBytes($script:target)) | Should -Be ([Convert]::ToBase64String($script:originalBytes))
        @(Get-StrayFile $script:targetDirectory).Count | Should -Be 0
    }

    It 'puts the original bytes back when the read-back check throws' {
        Mock Test-CatalogueEdit { $script:onDiskDuringCheck = [IO.File]::ReadAllBytes($script:target); throw 'simulated check failure' }

        { Write-CatalogueEdit -Path $script:target -OriginalBytes $script:originalBytes -OriginalText $script:originalText -CandidateText $script:candidate -Added $script:zuluOnly } |
            Should -Throw -ExpectedMessage '*Self-check threw after writing, the original bytes were restored*simulated check failure*'

        Should -Invoke Test-CatalogueEdit -Times 1 -Exactly
        [Convert]::ToBase64String($script:onDiskDuringCheck) | Should -Not -Be ([Convert]::ToBase64String($script:originalBytes)) -Because 'the candidate was on disk when the check ran'
        [Convert]::ToBase64String([IO.File]::ReadAllBytes($script:target)) | Should -Be ([Convert]::ToBase64String($script:originalBytes))
        @(Get-StrayFile $script:targetDirectory).Count | Should -Be 0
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
