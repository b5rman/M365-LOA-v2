# StableDecimal.Tests.ps1 -- money figures do not depend on the PowerShell runtime (.NET 11 decimal conversion).
#
# .NET 11 (PowerShell 7.7) converts a double to [decimal] exactly: [decimal]8.7 is 8.699999999999999289457264240,
# where .NET 10 and earlier (PowerShell 7.6 and earlier) round to 15 significant digits and give 8.7. The same
# conversion runs implicitly when PowerShell mixes a double into decimal arithmetic or a decimal comparison
# (1.5d + 0.1, 104.40d -eq 104.4). Measured on this repository at commit c304fab: the suite run on PowerShell 7.7.0
# failed 861 tests that pass on 7.6.10. Three production paths moved:
#   * money totals summed through Measure-Object -Sum (always a [double]) and cast back to [decimal]: the
#     remediation plan's Totals and the dashboard KPIs read 489.60000000000002273736754432 instead of 489.60;
#   * [decimal]<double literal> constants (a tolerance, a quota buffer, a display threshold) gained a binary tail,
#     so 0.01d -lt [decimal]0.01 became true;
#   * a decimal reference multiplied by a double literal (51200 * 0.9) gave a threshold a hair above 46080, so an
#     archive at exactly 90 % of its reference stopped warning (scenario 170).
# ConvertTo-StableDecimal (modules/Helpers.psm1, a KEEP-IN-SYNC copy in postprocess/M365-SummaryXLS.ps1) is a port of
# .NET 10's VarDecFromR8/R4, so a double that has to become a decimal does so exactly as on 7.6, on every runtime.
#
# This file pins (1) the conversion against values whose .NET 10 result was captured on PowerShell 7.6.10 / .NET 10.0.15,
# including values where a correctly rounded G15 string would differ in the last digit; (2) that the two copies of the
# function carry the same logic; and (3) the source patterns that reintroduce the runtime dependency.
Set-StrictMode -Version Latest

BeforeAll {
    $script:sdRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $script:sdRoot 'modules/Helpers.psm1') -Force -DisableNameChecking 3>$null

    # Every production PowerShell file the runtime ships or runs (the post-processors, tools and setup included).
    $script:sdProductionFiles = @(
        @(Get-ChildItem -LiteralPath (Join-Path $script:sdRoot 'modules'), (Join-Path $script:sdRoot 'scenarios'),
            (Join-Path $script:sdRoot 'postprocess'), (Join-Path $script:sdRoot 'tools'), (Join-Path $script:sdRoot 'App registration') `
            -Recurse -File -Include '*.ps1', '*.psm1')
        Get-Item -LiteralPath (Join-Path $script:sdRoot 'Invoke-M365LOA.ps1')
    )
    # The money path: what computes, books, sums or renders a euro figure (the developer tools and the app-registration setup do not).
    $script:sdMoneyFiles = @(
        @(Get-ChildItem -LiteralPath (Join-Path $script:sdRoot 'modules'), (Join-Path $script:sdRoot 'scenarios'),
            (Join-Path $script:sdRoot 'postprocess') -Recurse -File -Include '*.ps1', '*.psm1')
        Get-Item -LiteralPath (Join-Path $script:sdRoot 'Invoke-M365LOA.ps1')
    )
    $script:sdTestFiles = @(Get-ChildItem -LiteralPath (Join-Path $script:sdRoot 'tests') -Recurse -File -Include '*.ps1', '*.psm1')

    function script:Get-SdAst {
        param([Parameter(Mandatory)][string]$Path)
        $tokens = $null; $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors)
        if ($errors.Count -gt 0) { throw "$Path does not parse: $($errors[0].Message)" }
        return $ast
    }
    function script:Test-SdExactBinary {
        # True when a literal's decimal value is a dyadic rational (m / 2^k, as 1.00, 0.5, 0.25): its double is exact, so
        # [decimal]<it> is the same on every runtime. 0.1, 8.7 and 0.005 are not.
        param([Parameter(Mandatory)][string]$Text)
        $t = [decimal]::Parse($Text, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture)
        for ($k = 0; $k -le 60; $k++) { if ($t -eq [decimal]::Truncate($t)) { return $true }; $t *= 2 }
        return $false
    }
    function script:Get-SdRelativePath {
        param([Parameter(Mandatory)][string]$Path)
        return [System.IO.Path]::GetRelativePath($script:sdRoot, $Path).Replace('\', '/')
    }
}

Describe 'ConvertTo-StableDecimal: the .NET 10 conversion on every runtime' {

    It 'converts <Text> to <Expected> (value and scale), as PowerShell 7.6 / .NET 10 did' -ForEach @(
        @{ Text = '8.7';                Expected = '8.7' }
        @{ Text = '8.70';               Expected = '8.7' }
        @{ Text = '489.6';              Expected = '489.6' }
        @{ Text = '0.1';                Expected = '0.1' }
        @{ Text = '0.005';              Expected = '0.005' }
        @{ Text = '0.9';                Expected = '0.9' }
        @{ Text = '489';                Expected = '489' }
        @{ Text = '-107.16';            Expected = '-107.16' }
        @{ Text = '123456789012345.67'; Expected = '123456789012346' }
        @{ Text = '1E15';               Expected = '1000000000000000' }
        @{ Text = '1E-28';              Expected = '0.0000000000000000000000000001' }
        @{ Text = '1E-30';              Expected = '0' }
        @{ Text = '-0';                 Expected = '0' }
        # Negative values: the exponent is read from the signed bit pattern, where the shift copies the sign bit in and
        # the mask drops it again.
        @{ Text = '-8.7';               Expected = '-8.7' }
        @{ Text = '-123456789012345.67'; Expected = '-123456789012346' }
        @{ Text = '-1E-28';             Expected = '-0.0000000000000000000000000001' }
        @{ Text = '-1E-30';             Expected = '0' }
        # .NET 10 scales in double arithmetic before it rounds, so these differ from a correctly rounded
        # ToString('G15') in the last digit (captured on 7.6.10: G15 gives ...333, ...667, ...333).
        @{ Text = '788.0433333333334';  Expected = '788.043333333334' }
        @{ Text = '9371.541666666666';  Expected = '9371.54166666666' }
        @{ Text = '918.4633333333335';  Expected = '918.463333333334' }
    ) {
        $value = [double]::Parse($Text, [System.Globalization.CultureInfo]::InvariantCulture)
        $result = ConvertTo-StableDecimal $value
        $result | Should -BeOfType ([decimal])
        $result.ToString([System.Globalization.CultureInfo]::InvariantCulture) | Should -BeExactly $Expected
    }

    It 'turns the double a Measure-Object -Sum returns into the decimal the summed values make (40.80 x 12 = 489.60)' {
        $sum = (@(1..12 | ForEach-Object { 40.80d }) | Measure-Object -Sum).Sum
        $sum | Should -BeOfType ([double])
        (ConvertTo-StableDecimal $sum) | Should -Be 489.60d
        (ConvertTo-StableDecimal $sum).ToString([System.Globalization.CultureInfo]::InvariantCulture) | Should -BeExactly '489.6'
        (ConvertTo-StableDecimal (0.1 + 0.2)) | Should -Be 0.3d
    }

    It 'converts a [single] to 7 significant digits, as .NET 10 did' {
        (ConvertTo-StableDecimal ([single]0.1)).ToString([System.Globalization.CultureInfo]::InvariantCulture) | Should -BeExactly '0.1'
        (ConvertTo-StableDecimal ([single]8.7)).ToString([System.Globalization.CultureInfo]::InvariantCulture) | Should -BeExactly '8.7'
        (ConvertTo-StableDecimal ([single]1234567.89)).ToString([System.Globalization.CultureInfo]::InvariantCulture) | Should -BeExactly '1234568'
        (ConvertTo-StableDecimal ([single]-8.7)).ToString([System.Globalization.CultureInfo]::InvariantCulture) | Should -BeExactly '-8.7'
        (ConvertTo-StableDecimal ([single]-1234567.89)).ToString([System.Globalization.CultureInfo]::InvariantCulture) | Should -BeExactly '-1234568'
    }

    It 'passes a <Kind> through the plain [decimal] cast, unchanged' -ForEach @(
        @{ Kind = 'decimal (its scale kept)'; Value = 8.70d;  Expected = '8.70' }
        @{ Kind = 'int';                      Value = 42;     Expected = '42' }
        @{ Kind = 'long';                     Value = 42L;    Expected = '42' }
        @{ Kind = 'string';                   Value = '12.5'; Expected = '12.5' }
        @{ Kind = 'null';                     Value = $null;  Expected = '0' }
    ) {
        (ConvertTo-StableDecimal $Value).ToString([System.Globalization.CultureInfo]::InvariantCulture) | Should -BeExactly $Expected
    }

    It 'throws where the [decimal] cast throws: <Name>' -ForEach @(
        @{ Name = 'NaN';               Value = [double]::NaN }
        @{ Name = 'positive infinity'; Value = [double]::PositiveInfinity }
        @{ Name = 'above 7.9E28';      Value = 8E28 }
    ) {
        { ConvertTo-StableDecimal $Value } | Should -Throw
    }

    It 'gives the same result on this runtime as the [decimal] cast on .NET 10 and earlier (no-op there, a correction on .NET 11 and later)' {
        $runtimeMajor = [System.Environment]::Version.Major
        $probe = 8.7
        if ($runtimeMajor -le 10) {
            (ConvertTo-StableDecimal $probe).ToString([System.Globalization.CultureInfo]::InvariantCulture) |
                Should -BeExactly ([decimal]$probe).ToString([System.Globalization.CultureInfo]::InvariantCulture)
        } else {
            (ConvertTo-StableDecimal $probe).ToString([System.Globalization.CultureInfo]::InvariantCulture) | Should -BeExactly '8.7'
        }
    }
}

Describe 'ConvertTo-StableDecimal KEEP-IN-SYNC: modules/Helpers.psm1 and postprocess/M365-SummaryXLS.ps1' {

    It 'both copies carry the same logic and the same power-of-ten table' {
        $copies = foreach ($rel in @('modules/Helpers.psm1', 'postprocess/M365-SummaryXLS.ps1')) {
            $ast = Get-SdAst -Path (Join-Path $script:sdRoot $rel)
            $fn = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'ConvertTo-StableDecimal' }, $true))
            $fn.Count | Should -Be 1 -Because "$rel defines ConvertTo-StableDecimal once"
            $table = @($ast.FindAll({ param($n)
                $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
                $n.Left.Extent.Text -eq '$script:StableDecimalPowers10' }, $true))
            $table.Count | Should -Be 1 -Because "$rel defines the power-of-ten table once"
            # The logic is the param block and the body statements; the comment-based help is not (Helpers carries it, the copy refers to it).
            $body = $fn[0].Body
            $logic = (@($body.ParamBlock.Extent.Text) + @($body.EndBlock.Statements | ForEach-Object { $_.Extent.Text })) -join "`n"
            [pscustomobject]@{ Path = $rel; Logic = ($logic -replace '\s+', ' ').Trim(); Table = ($table[0].Extent.Text -replace '\s+', ' ').Trim() }
        }
        $copies[1].Logic | Should -BeExactly $copies[0].Logic -Because 'the two copies must convert identically'
        $copies[1].Table | Should -BeExactly $copies[0].Table
    }
}

Describe 'ConvertTo-StableDecimal runs on PowerShell 7.0, the minimum the README and #Requires -Version 7.0 state' {

    # PowerShell 7.0 runs on .NET Core 3.1 and 7.1 on .NET 5. BitConverter's DoubleToUInt64Bits and SingleToUInt32Bits exist
    # only from .NET 6 (PowerShell 7.2), so a converter that called them failed with 'method not found' on 7.0 and 7.1, and the
    # executive summary failed with it. DoubleToInt64Bits (.NET Framework) and SingleToInt32Bits (.NET Core 2.0) give the
    # same exponent bits. CI runs no PowerShell below 7.6, so this guard is what holds the minimum.
    It 'both copies call only BitConverter methods that exist on .NET Core 3.1: <Rel>' -ForEach @(
        @{ Rel = 'modules/Helpers.psm1' }
        @{ Rel = 'postprocess/M365-SummaryXLS.ps1' }
    ) {
        $ast = Get-SdAst -Path (Join-Path $script:sdRoot $Rel)
        $fn = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'ConvertTo-StableDecimal' }, $true))
        $fn.Count | Should -Be 1
        $calls = @($fn[0].Body.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and $n.Static -and
            $n.Expression -is [System.Management.Automation.Language.TypeExpressionAst] -and
            $n.Expression.TypeName.FullName -in @('System.BitConverter', 'BitConverter') }, $true))
        $calls.Count | Should -Be 2 -Because 'the converter reads the exponent of a double and of a single'
        $names = @($calls | ForEach-Object { $_.Member.Value } | Sort-Object)
        $names | Should -Be @('DoubleToInt64Bits', 'SingleToInt32Bits') -Because 'DoubleToUInt64Bits and SingleToUInt32Bits need .NET 6 (PowerShell 7.2)'
    }
}

Describe 'Source guards: patterns that make a money figure depend on the runtime' {

    It 'no file casts an inexact double literal to [decimal] (write the decimal literal, 0.9d, instead of [decimal]0.9)' {
        $offenders = foreach ($file in @($script:sdProductionFiles) + @($script:sdTestFiles)) {
            $ast = Get-SdAst -Path $file.FullName
            $ast.FindAll({ param($n)
                $n -is [System.Management.Automation.Language.ConvertExpressionAst] -and
                $n.Type.TypeName.FullName -in @('decimal', 'System.Decimal') -and
                $n.Child -is [System.Management.Automation.Language.ConstantExpressionAst] -and
                $n.Child.Value -is [double] }, $true) |
                Where-Object { -not (Test-SdExactBinary $_.Child.Extent.Text) } |
                ForEach-Object { '{0}:{1} {2}' -f (Get-SdRelativePath $file.FullName), $_.Extent.StartLineNumber, $_.Extent.Text }
        }
        @($offenders) | Should -BeNullOrEmpty -Because 'on .NET 11 [decimal]<double literal> keeps the binary error of the double'
    }

    It 'no production file casts a Measure-Object -Sum to [decimal] (wrap it in ConvertTo-StableDecimal instead)' {
        $offenders = foreach ($file in $script:sdProductionFiles) {
            $ast = Get-SdAst -Path $file.FullName
            $ast.FindAll({ param($n)
                $n -is [System.Management.Automation.Language.ConvertExpressionAst] -and
                $n.Type.TypeName.FullName -in @('decimal', 'System.Decimal') -and
                $null -ne $n.Child.Find({ param($m)
                    $m -is [System.Management.Automation.Language.CommandAst] -and $m.GetCommandName() -eq 'Measure-Object' -and
                    @($m.CommandElements | Where-Object { $_ -is [System.Management.Automation.Language.CommandParameterAst] -and $_.ParameterName -eq 'Sum' }).Count -gt 0 }, $true) }, $true) |
                ForEach-Object { '{0}:{1}' -f (Get-SdRelativePath $file.FullName), $_.Extent.StartLineNumber }
        }
        @($offenders) | Should -BeNullOrEmpty -Because 'Measure-Object -Sum returns a [double], and a [decimal] cast of it depends on the runtime'
    }

    It 'no production file puts a raw Measure-Object -Sum into a [decimal] through a variable (the indirect form of the guard above)' {
        $isRawSum = { param($expr)
            # A Measure-Object -Sum in the expression that no ConvertTo-StableDecimal wraps.
            $null -ne $expr.Find({ param($m)
                if (-not ($m -is [System.Management.Automation.Language.CommandAst] -and $m.GetCommandName() -eq 'Measure-Object' -and
                    @($m.CommandElements | Where-Object { $_ -is [System.Management.Automation.Language.CommandParameterAst] -and $_.ParameterName -eq 'Sum' }).Count -gt 0)) { return $false }
                $p = $m.Parent
                while ($p -and $p -ne $expr.Parent) {
                    if ($p -is [System.Management.Automation.Language.CommandAst] -and $p.GetCommandName() -eq 'ConvertTo-StableDecimal') { return $false }
                    $p = $p.Parent
                }
                return $true }, $true) }
        $offenders = foreach ($file in $script:sdProductionFiles) {
            $ast = Get-SdAst -Path $file.FullName
            $scopes = @($ast) + @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.ScriptBlockAst] -and $null -ne $n.Parent }, $true))
            foreach ($scope in $scopes) {
                # Only the nodes whose nearest script block is this one.
                $own = { param($n) $q = $n.Parent; while ($q -and $q -isnot [System.Management.Automation.Language.ScriptBlockAst]) { $q = $q.Parent }; $q -eq $scope }
                $assignments = @($scope.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] }, $true) | Where-Object { & $own $_ })
                $decimalVars = @($assignments | Where-Object {
                    $_.Left -is [System.Management.Automation.Language.ConvertExpressionAst] -and $_.Left.Type.TypeName.FullName -in @('decimal', 'System.Decimal') -and
                    $_.Left.Child -is [System.Management.Automation.Language.VariableExpressionAst] } | ForEach-Object { $_.Left.Child.VariablePath.UserPath })
                $sumAssignments = @($assignments | Where-Object { & $isRawSum $_.Right })
                foreach ($asg in $sumAssignments) {
                    $target = if ($asg.Left -is [System.Management.Automation.Language.ConvertExpressionAst]) { $asg.Left.Child } else { $asg.Left }
                    if ($target -isnot [System.Management.Automation.Language.VariableExpressionAst]) { continue }
                    $name = $target.VariablePath.UserPath
                    # (a) the sum lands in a variable typed [decimal] in this scope
                    if ($decimalVars -contains $name) { '{0}:{1} ${2} is [decimal]' -f (Get-SdRelativePath $file.FullName), $asg.Extent.StartLineNumber, $name; continue }
                    # (b) the variable holding the sum is cast to [decimal] (an expression cast, not a type constraint)
                    $scope.FindAll({ param($n)
                        $n -is [System.Management.Automation.Language.ConvertExpressionAst] -and $n.Type.TypeName.FullName -in @('decimal', 'System.Decimal') -and
                        $n.Child -is [System.Management.Automation.Language.VariableExpressionAst] -and $n.Child.VariablePath.UserPath -eq $name -and
                        -not ($n.Parent -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Parent.Left -eq $n) }, $true) |
                        Where-Object { & $own $_ } |
                        ForEach-Object { '{0}:{1} {2}' -f (Get-SdRelativePath $file.FullName), $_.Extent.StartLineNumber, $_.Extent.Text }
                }
            }
        }
        @($offenders | Select-Object -Unique) | Should -BeNullOrEmpty -Because 'Measure-Object -Sum is a [double]; convert it with ConvertTo-StableDecimal before it meets a decimal'
    }

    It 'every non-integer double literal on the money path is a known pure-double site (a new one decides: decimal literal, or listed here)' {
        # These literals only ever meet doubles or ints (connected hours, effort minutes, a stopwatch, an [int] quota), so
        # .NET 11 does not move them. Anything that meets a decimal must be written as a decimal literal (0.01d).
        $allowed = @{
            'modules/Helpers.psm1'           = @('0.1')    # connected Cloud PC hours, a [double]
            'modules/RemediationEngine.psm1' = @('0.5')    # effort hours from [double] minutes
            'modules/SkuInventory.psm1'      = @('0.001')  # stopwatch seconds
            'scenarios/170-StorageWarnings.ps1' = @('0.9') # [int] mailbox quota in MB x 0.9, floored to [int]
            'scenarios/190-Arbitrage.ps1'    = @('0.9')    # [int] mailbox quota in GB x 1024 x 0.9, floored to [int]
        }
        $found = @{}
        foreach ($file in $script:sdMoneyFiles) {
            $ast = Get-SdAst -Path $file.FullName
            $hits = @($ast.FindAll({ param($n)
                $n -is [System.Management.Automation.Language.ConstantExpressionAst] -and $n.StaticType -eq [double] -and
                $n.Value -ne [math]::Floor($n.Value) }, $true) | ForEach-Object { $_.Extent.Text })
            if ($hits.Count -gt 0) { $found[(Get-SdRelativePath $file.FullName)] = $hits }
        }
        foreach ($rel in $found.Keys) {
            $allowed.ContainsKey($rel) | Should -BeTrue -Because "$rel has non-integer double literal(s) $($found[$rel] -join ', '): write a decimal literal where it meets a decimal, or list the site here with the reason"
            (@($found[$rel]) -join ', ') | Should -BeExactly (@($allowed[$rel]) -join ', ') -Because "$rel carries exactly the listed pure-double literals"
        }
        foreach ($rel in $allowed.Keys) {
            $found.ContainsKey($rel) | Should -BeTrue -Because "$rel is listed but no longer carries the literal: remove the entry"
        }
    }
}
