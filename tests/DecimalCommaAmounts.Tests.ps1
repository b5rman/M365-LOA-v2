# DecimalCommaAmounts.Tests.ps1 -- a report amount written with a decimal comma keeps its value in every reader.
#
# Export-Csv writes a decimal in the culture of the machine: 12.125 is "12,125" under nl-BE. The readers took a comma for the
# decimal separator only when one or two digits followed it, so a unit price with three decimals was read as 12125: the live run
# stopped at the reconciliation check, and a remediation plan or dashboard rebuilt by hand showed the price a thousand times too high.
# Rule pinned here: no writer groups digits without also writing decimals, so a single comma is the decimal separator.
#
# Everything that depends on the culture runs in a child process per culture (Culture.ps1 below), started together. Synthetic
# accounts and licences only: 5 spare paid seats of Power BI Pro at 12.125 a month are 727.50 a year.

BeforeDiscovery {
    $script:dcCultures = @(
        @{ Culture = 'nl-BE'; Separator = ','; PriceCell = '12,125' }
        @{ Culture = 'en-US'; Separator = '.'; PriceCell = '12.125' }
    )
    $script:dcReaders = 'RemDecimal', 'TlMoney', 'HeatmapDecimal', 'ExcelDecimal', 'SummaryXlsDecimal'
}

BeforeAll {
    $script:dcRoot = Split-Path -Parent $PSScriptRoot
    $script:dcChildTimeoutMs = 180000

    $script:dcProbe = @'
param([string]$Culture, [string]$Repo, [string]$Out)
$ErrorActionPreference = 'Stop'
$inv = [cultureinfo]::InvariantCulture
[cultureinfo]::CurrentCulture = [cultureinfo]::GetCultureInfo($Culture)
[cultureinfo]::CurrentUICulture = [cultureinfo]::CurrentCulture
foreach ($name in 'Helpers', 'OutputWriter', 'SummaryEngine', 'TargetLicense', 'RemediationEngine', 'ExcelWriter') {
    Import-Module "$Repo/modules/$name.psm1" -DisableNameChecking 3>$null 6>$null
}
$null = Initialize-SkuData -ScriptRoot $Repo 6>$null
$text = { param($v) ([decimal]$v).ToString($inv) }
$message = { param([scriptblock]$Do) try { $null = & $Do; '' } catch { $_.Exception.Message } }

# The shipped text of a function that lives in a script, not in a module.
function Get-ShippedFunction([string]$File, [string]$Name) {
    $tokens = $null; $errors = $null
    $ast = [Management.Automation.Language.Parser]::ParseFile("$Repo/$File", [ref]$tokens, [ref]$errors)
    if ($errors.Count) { throw "$File does not parse" }
    $found = $ast.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $Name }, $true)
    if (-not $found) { throw "$Name is not in $File" }
    $found.Extent.Text
}
$heatmapDecimal = [scriptblock]::Create((Get-ShippedFunction 'postprocess/M365-Heatmap.ps1' 'Parse-Decimal') + "`nParse-Decimal @args")
$xlsDecimal = [scriptblock]::Create((Get-ShippedFunction 'postprocess/M365-SummaryXLS.ps1' 'ConvertTo-LoaDecimal') + "`nConvertTo-LoaDecimal @args")
$targetLicense = Get-Module TargetLicense
if (-not $targetLicense) { $targetLicense = Import-Module "$Repo/modules/TargetLicense.psm1" -DisableNameChecking -PassThru }
$excelWriter = Get-Module ExcelWriter

$result = [ordered]@{ Separator = [cultureinfo]::CurrentCulture.NumberFormat.NumberDecimalSeparator; Readers = @{}; Strict = @{} }
foreach ($cell in $env:DC_CELLS | ConvertFrom-Json) {
    $result.Readers["RemDecimal|$cell"]        = & $text (ConvertTo-RemDecimal $cell)
    $result.Readers["TlMoney|$cell"]           = & $text (& $targetLicense { param($c) Get-TlMoney $c } $cell)
    $result.Readers["HeatmapDecimal|$cell"]    = & $text (& $heatmapDecimal $cell)
    $result.Readers["ExcelDecimal|$cell"]      = & $text (& $excelWriter { param($c) ConvertTo-LoaDecimal $c } $cell)
    $result.Readers["SummaryXlsDecimal|$cell"] = & $text (& $xlsDecimal $cell)
}

# The account export: the amounts and the breakdown never take the machine's separator.
$account = [ordered]@{}
foreach ($column in 'User Principal Name', 'Display Name', 'Department', 'Assessment Category', 'Assessment Confidence', 'Assessment', 'Assessment Tier',
    'All Tags', 'License Friendly Names', 'Assigned Licenses', 'Admin Privilege Level', 'Copilot Active Apps', 'Has Exchange License', 'Exchange Intensity',
    'Has Teams License', 'Teams Intensity', 'No Desktop Apps', 'Uses Desktop Apps', 'Has OneDrive License', 'OneDrive Intensity', 'Has SharePoint License',
    'SharePoint Intensity', 'Mailbox Location', 'Power BI Events', 'Power BI Last Activity', 'Power BI Clients') { $account[$column] = '' }
$account['User Principal Name'] = 'a@contoso.com'; $account['Display Name'] = 'Fixture A'; $account['Department'] = 'IT'
$account['Assessment Category'] = 'Disabled Account'; $account['Assessment Confidence'] = 'High'; $account['Assessment Tier'] = 1
$account['Assessment'] = 'DISABLED ACCOUNT -- Account sign-in is blocked.'; $account['All Tags'] = 'DISABLED_ACCOUNT'
$account['License Friendly Names'] = 'Power BI Pro'; $account['Assigned Licenses'] = 'POWER_BI_PRO'
$account['Power BI Role'] = 'Unmeasured'; $account['Power BI Entitlement'] = 'Unknown'
$amount = [decimal]::Parse('256.44', $inv)
$account['Annual License Cost (EUR)'] = $amount; $account['Estimated Annual Savings (EUR)'] = $amount
$account['Estimated Compliance Cost (EUR)'] = [decimal]0; $account['Savings Breakdown'] = 'DISABLED_ACCOUNT=256.44'
$stamp = '20990101_000000'
$null = New-Item -ItemType Directory -Path $Out
$accountCsv = Export-LicenseOptimizationCsv -Rows @([pscustomobject]$account) -OutputFolder $Out -Timestamp $stamp 6>$null
$written = @(Import-Csv -LiteralPath $accountCsv)[0]
$result.AccountSavings = $written.'Estimated Annual Savings (EUR)'

# The inventory export with a three-decimal price, then both dashboards built from the files by hand.
& (Get-Module Helpers) { param($p) $script:SkuData.MonthlyPrices['POWER_BI_PRO'] = $p } ([decimal]::Parse('12.125', $inv))
$sku = [pscustomobject]@{
    SkuPartNumber = 'POWER_BI_PRO'; SkuId = '00000000-0000-0000-0000-000000000001'; AppliesTo = 'User'; CapabilityStatus = 'Enabled'
    ConsumedUnits = 1; PrepaidUnits = [pscustomobject]@{ Enabled = 6; Warning = 0; Suspended = 0 }
}
$lifecycle = @{ POWER_BI_PRO = @{ Status = 'Enabled'; NextLifecycle = $null; IsTrial = $false; CloudState = ''; PaidLicenses = 6; TrialLicenses = 0
        UnclassifiedSubscriptions = 0; ListComplete = $true; TotalLicenses = 6; PaidNextLifecycle = $null } }
$inventoryCsv = Export-SkuInventoryCsv -SubscribedSkus @($sku) -SkuInventoryData @{ LkpSubscription = $lifecycle } -OutputFolder $Out -Timestamp $stamp 6>$null
$inventory = @(Import-Csv -LiteralPath $inventoryCsv)[0]
$result.PriceCell = $inventory.'Monthly Unit Price (EUR)'
$result.SeatSplit = $inventory.'Seat Split'

& "$Repo/postprocess/M365-RemediationPlan.ps1" -OutputFolder $Out -ReportCsv $accountCsv *> $null
$html = Get-Content -Raw -LiteralPath (Get-ChildItem $Out -Filter 'M365_RemediationPlan_*.html').FullName
$result.PoolInPlan = @([regex]::Matches($html, '"SavingsEUR":([0-9.]+)') | ForEach-Object { & $text ([decimal]::Parse($_.Groups[1].Value, $inv)) } | Sort-Object -Unique)
& "$Repo/postprocess/M365-Heatmap.ps1" -OutputFolder $Out -ReportCsv $accountCsv *> $null
$html = Get-Content -Raw -LiteralPath (Get-ChildItem $Out -Filter 'M365_OptimizationHeatmap_*.html').FullName
$literal = [regex]::Match($html, 'const SKU_INVENTORY\s*=\s*(\[.*?\]);').Groups[1].Value
$result.HeatmapPrice = [regex]::Match($literal, '"price":([0-9.]+)').Groups[1].Value

# A prior report with a three-decimal cost: the delta reads the same amount on both sides.
$current = [pscustomobject]$account
$current.'Annual License Cost (EUR)' = '12.125'
$prior = $current.PSObject.Copy(); $prior.'Annual License Cost (EUR)' = '12,125'
$prior | Export-Csv -LiteralPath "$Out/prior.csv" -NoTypeInformation -Encoding utf8BOM
$delta = Export-DeltaReport -PriorReportPath "$Out/prior.csv" -CurrentRows @($current) -OutputFolder $Out -Timestamp $stamp 6>$null
$row = @(Import-Csv -LiteralPath $delta)[0]
$result.DeltaPrior = [decimal]::Parse($row.'Prior Annual Cost (EUR)', [cultureinfo]::CurrentCulture).ToString($inv)
$result.DeltaCost = [decimal]::Parse($row.'Cost Delta (EUR)', [cultureinfo]::CurrentCulture).ToString($inv)

# A price that is text but no amount: stop, never 0 and never a guess. No price at all stays "no price".
foreach ($cell in $env:DC_BAD_PRICES | ConvertFrom-Json) {
    $result.Strict["plan|$cell"] = & $message { ConvertTo-RemDecimal $cell -Strict }
    $result.Strict["heatmap|$cell"] = & $message { & $heatmapDecimal $cell -Strict }
}
foreach ($cell in $env:DC_NO_PRICES | ConvertFrom-Json) {
    $result.Strict["plan|$cell"] = try { & $text (ConvertTo-RemDecimal $cell -Strict) } catch { "stopped: $($_.Exception.Message)" }
    $result.Strict["heatmap|$cell"] = try { & $text (& $heatmapDecimal $cell -Strict) } catch { "stopped: $($_.Exception.Message)" }
}
$bad = $inventory.PSObject.Copy(); $bad.'Monthly Unit Price (EUR)' = '12,12,5'
$badOut = New-Item -ItemType Directory -Path "$Out/bad"
Copy-Item -LiteralPath $accountCsv -Destination $badOut
$bad | Export-Csv -LiteralPath "$badOut/$(Split-Path -Leaf $inventoryCsv)" -NoTypeInformation -Encoding utf8BOM
$badAccount = Join-Path $badOut (Split-Path -Leaf $accountCsv)
$result.BadPlan = & $message { & "$Repo/postprocess/M365-RemediationPlan.ps1" -OutputFolder "$badOut" -ReportCsv $badAccount *> $null }
$result.BadHeatmap = & $message { & "$Repo/postprocess/M365-Heatmap.ps1" -OutputFolder "$badOut" -ReportCsv $badAccount *> $null }
$result.BadFiles = @(Get-ChildItem $badOut -Filter '*.html').Count

[IO.File]::WriteAllText("$Out/result.json", ($result | ConvertTo-Json -Depth 5))
'@

    # Every shape a report cell takes, and its value. Two or more groups of three are the only commas that group digits.
    $script:dcCases = @(
        @('256,44', '256.44'), @('12,125', '12.125'), @('-12,125', '-12.125'), @('0,1234', '0.1234'), @('413,15999999999997', '413.15999999999997')
        @('1.234,567', '1234.567'), @('1.234,56', '1234.56'), @('12.125', '12.125'), @('1,234.56', '1234.56'), @('1,234,567', '1234567'), @('', '0')
    )
    $script:dcBadPrices = '12,12,5', '12;125', '1,2345,678', '12.125.5', '1,23.45', '1.23,45'
    $script:dcNoPrices = '', 'N/A', '--', 'Unknown'
    $probePath = Join-Path $TestDrive 'Culture.ps1'
    [IO.File]::WriteAllText($probePath, $script:dcProbe, [Text.UTF8Encoding]::new($true))

    $script:dc = @{}
    $children = foreach ($culture in 'nl-BE', 'en-US') {
        $out = Join-Path $TestDrive $culture
        $start = [Diagnostics.ProcessStartInfo]::new([Environment]::ProcessPath)
        foreach ($argument in '-NoProfile', '-NonInteractive', '-File', $probePath, '-Culture', $culture, '-Repo', $script:dcRoot, '-Out', $out) {
            $start.ArgumentList.Add($argument)
        }
        $start.Environment['DC_CELLS'] = ConvertTo-Json -Compress @($script:dcCases | ForEach-Object { $_[0] })
        $start.Environment['DC_BAD_PRICES'] = ConvertTo-Json -Compress @($script:dcBadPrices)
        $start.Environment['DC_NO_PRICES'] = ConvertTo-Json -Compress @($script:dcNoPrices)
        $start.RedirectStandardError = $true; $start.RedirectStandardOutput = $true; $start.UseShellExecute = $false
        $process = [Diagnostics.Process]::Start($start)
        @{ Culture = $culture; Out = $out; Process = $process; Error = $process.StandardError.ReadToEndAsync(); Output = $process.StandardOutput.ReadToEndAsync() }
    }
    foreach ($child in $children) {
        if (-not $child.Process.WaitForExit($script:dcChildTimeoutMs)) { $child.Process.Kill($true); throw "the $($child.Culture) child did not finish in time" }
        if ($child.Process.ExitCode -ne 0) { throw "the $($child.Culture) child failed: $($child.Error.Result) $($child.Output.Result)" }
        $script:dc[$child.Culture] = Get-Content -Raw -LiteralPath (Join-Path $child.Out 'result.json') | ConvertFrom-Json -AsHashtable
    }
}

Describe 'Decimal comma amounts under <Culture>' -ForEach $script:dcCultures {
    BeforeAll { $r = $script:dc[$Culture] }

    It 'the child really runs in this culture and the inventory export follows it' {
        $r.Separator | Should -BeExactly $Separator
        $r.PriceCell | Should -BeExactly $PriceCell
        $r.SeatSplit | Should -BeExactly 'Verified'
    }

    It '<_> reads every written amount at its value' -ForEach $script:dcReaders {
        $reader = $_
        foreach ($case in $script:dcCases) {
            $r.Readers["$reader|$($case[0])"] | Should -BeExactly $case[1] -Because "$reader reads '$($case[0])'"
        }
    }

    It 'the account export writes its amounts with a point' {
        $r.AccountSavings | Should -BeExactly '256.44'
    }

    It 'a remediation plan built by hand values the spare seats at 727.50, not at 727,500' {
        $amounts = @($r.PoolInPlan | ForEach-Object { [decimal]::Parse($_, [cultureinfo]::InvariantCulture) } | Sort-Object)
        $amounts | Should -Be @(256.44d, 727.5d, 983.94d) -Because 'the account, the spare seats and their total are the only amounts'
    }

    It 'a heatmap built by hand shows the unit price that was written' {
        $r.HeatmapPrice | Should -BeExactly '12.125'
    }

    It 'the delta report reads a three-decimal cost of the prior run as the same amount' {
        $r.DeltaPrior | Should -BeExactly '12.125'
        [decimal]::Parse($r.DeltaCost, [cultureinfo]::InvariantCulture) | Should -Be 0
    }

    It 'an unreadable unit price stops the <_> reader' -ForEach 'plan', 'heatmap' {
        foreach ($cell in $script:dcBadPrices) {
            $r.Strict["$_|$cell"] | Should -BeLike "*unit price*cannot be read*" -Because "'$cell' is no amount"
        }
    }

    It 'a missing unit price is no price for the <_> reader' -ForEach 'plan', 'heatmap' {
        foreach ($cell in $script:dcNoPrices) { $r.Strict["$_|$cell"] | Should -BeExactly '0' -Because "'$cell' means no price" }
    }

    It 'the plan and the heatmap stop on an unreadable price and write no page' {
        $r.BadPlan | Should -BeLike '*unit price*cannot be read*'
        $r.BadHeatmap | Should -BeLike '*unit price*cannot be read*'
        $r.BadFiles | Should -Be 0
    }
}

Describe 'Decimal comma readers kept in step' {
    It 'the two workbook readers carry the same code' {
        $bodies = foreach ($file in 'modules\ExcelWriter.psm1', 'postprocess\M365-SummaryXLS.ps1') {
            $tokens = $null; $errors = $null
            $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $script:dcRoot $file), [ref]$tokens, [ref]$errors)
            $errors.Count | Should -Be 0
            $function = $ast.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'ConvertTo-LoaDecimal' }, $true)
            $function | Should -Not -BeNullOrEmpty
            $function.Extent.Text -replace '\r', ''
        }
        $bodies[0] | Should -BeExactly $bodies[1]
    }
}
