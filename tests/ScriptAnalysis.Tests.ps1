BeforeAll {
    $script:analysisRunner = Join-Path $PSScriptRoot '../tools/Invoke-LoaScriptAnalysis.ps1'
    $script:settingsFile = Join-Path $PSScriptRoot '../PSScriptAnalyzerSettings.psd1'
    $script:pwsh = (Get-Command pwsh -ErrorAction Stop).Source
    $available = @(Get-Module -ListAvailable PSScriptAnalyzer | Where-Object Version -eq '1.25.0')
    if ($available.Count -eq 0) { throw 'PSScriptAnalyzer 1.25.0 is required for ScriptAnalysis.Tests.ps1.' }

    function Invoke-AnalysisFixture {
        param(
            [Parameter(Mandatory)][AllowEmptyCollection()][string[]]$RunnerArguments,
            [Parameter(Mandatory)][string]$OutputDirectory,
            [string]$WorkingDirectory = $PSScriptRoot,
            [string]$RunnerPath = $script:analysisRunner,
            [string]$PSModulePath
        )
        if ($PSModulePath) {
            $wrappedRunner = $RunnerPath
            $RunnerPath = Join-Path $TestDrive ("module-path-wrapper-{0}.ps1" -f [guid]::NewGuid())
            @"
param([string[]]`$Path, [string]`$OutputDirectory, [switch]`$FailOnWarning)
`$env:PSModulePath = '$($PSModulePath.Replace("'", "''"))'
& '$($wrappedRunner.Replace("'", "''"))' @PSBoundParameters
exit `$LASTEXITCODE
"@ | Set-Content -LiteralPath $RunnerPath -Encoding utf8NoBOM
        }
        $arguments = @('-NoProfile', '-NonInteractive', '-File', $RunnerPath) + $RunnerArguments + @('-OutputDirectory', $OutputDirectory)
        $start = [Diagnostics.ProcessStartInfo]::new()
        $start.FileName = $script:pwsh
        $start.WorkingDirectory = $WorkingDirectory
        $start.UseShellExecute = $false
        $start.RedirectStandardOutput = $true
        $start.RedirectStandardError = $true
        foreach ($argument in $arguments) { [void]$start.ArgumentList.Add($argument) }
        $process = [Diagnostics.Process]::new()
        $process.StartInfo = $start
        [void]$process.Start()
        $stdout = $process.StandardOutput.ReadToEndAsync()
        $stderr = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit(120000)) {
            $process.Kill($true)
            $process.WaitForExit()
            throw "Analyzer fixture timed out after 120 seconds: $($arguments -join ' ')"
        }
        $console = @($stdout.GetAwaiter().GetResult(), $stderr.GetAwaiter().GetResult())
        $exitCode = $process.ExitCode
        $reportPath = Join-Path $OutputDirectory 'script-analysis.json'
        [pscustomobject]@{
            ExitCode = $exitCode
            ReportPath = $reportPath
            Report = if (Test-Path -LiteralPath $reportPath) { Get-Content -LiteralPath $reportPath -Raw | ConvertFrom-Json } else { $null }
            RawJson = if (Test-Path -LiteralPath $reportPath) { Get-Content -LiteralPath $reportPath -Raw } else { '' }
            Console = $console -join "`n"
        }
    }

    function New-ExplicitCase {
        param([Parameter(Mandatory)][string]$Source)
        $case = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        [void](New-Item -ItemType Directory -Path $case)
        $fixture = Join-Path $case 'fixture.ps1'
        $Source | Set-Content -LiteralPath $fixture -Encoding utf8NoBOM
        [pscustomobject]@{ Root = $case; Fixture = $fixture; Output = (Join-Path $case 'report') }
    }

    function New-SimulatedReparseRepository {
        $repo = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        [void](New-Item -ItemType Directory -Path (Join-Path $repo 'tools') -Force)
        [void](New-Item -ItemType Directory -Path (Join-Path $repo 'src') -Force)
        $runner = Join-Path $repo 'tools/Invoke-LoaScriptAnalysis.ps1'
        Copy-Item -LiteralPath $script:analysisRunner -Destination $runner
        Copy-Item -LiteralPath $script:settingsFile -Destination (Join-Path $repo 'PSScriptAnalyzerSettings.psd1')
        $fixture = Join-Path $repo 'src/simulated-link.ps1'
        'param()' | Set-Content -LiteralPath $fixture -Encoding utf8NoBOM

        $source = Get-Content -LiteralPath $runner -Raw
        $tokens = $null
        $errors = $null
        $ast = [Management.Automation.Language.Parser]::ParseInput($source, [ref]$tokens, [ref]$errors)
        $errors.Count | Should -Be 0
        $function = @($ast.FindAll({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Test-ReparsePoint' }, $true))
        $function.Count | Should -Be 1
        $replacement = @'
function Test-ReparsePoint {
    param([Parameter(Mandatory)][IO.FileSystemInfo]$Item)
    return $Item.Name -eq 'simulated-link.ps1'
}
'@
        $source = $source.Substring(0, $function[0].Extent.StartOffset) + $replacement + $source.Substring($function[0].Extent.EndOffset)
        $source | Set-Content -LiteralPath $runner -Encoding utf8NoBOM
        & git -C $repo init -q
        & git -C $repo add PSScriptAnalyzerSettings.psd1 tools/Invoke-LoaScriptAnalysis.ps1 src/simulated-link.ps1
        [pscustomobject]@{ Root = $repo; Runner = $runner; Fixture = $fixture; SourceDirectory = (Join-Path $repo 'src') }
    }

    function New-FakeAnalyzerModule {
        $moduleRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        $versionRoot = Join-Path $moduleRoot 'PSScriptAnalyzer/1.25.0'
        [void](New-Item -ItemType Directory -Path $versionRoot -Force)
        @'
@{
    RootModule = 'PSScriptAnalyzer.psm1'
    ModuleVersion = '1.25.0'
    GUID = 'ba1ee8b8-6684-4f15-a17e-97f310582db5'
    FunctionsToExport = @('Invoke-ScriptAnalyzer')
}
'@ | Set-Content -LiteralPath (Join-Path $versionRoot 'PSScriptAnalyzer.psd1') -Encoding utf8NoBOM
        @'
function Invoke-ScriptAnalyzer {
    param([string]$Path, [string]$Settings, [System.Management.Automation.ActionPreference]$ErrorAction)
    if ([IO.Path]::GetFileName($Path) -eq 'b.ps1') { throw 'controlled analyzer failure' }
    @(
        [pscustomobject]@{ Line = 2; Column = 1; Severity = 'Warning'; RuleName = 'ZRule'; Message = 'z message' }
        [pscustomobject]@{ Line = 1; Column = 2; Severity = 'Warning'; RuleName = 'BRule'; Message = 'b message' }
        [pscustomobject]@{ Line = 1; Column = 1; Severity = 'Warning'; RuleName = 'CRule'; Message = 'c message' }
        [pscustomobject]@{ Line = 1; Column = 1; Severity = 'Warning'; RuleName = 'ARule'; Message = 'z message' }
        [pscustomobject]@{ Line = 1; Column = 1; Severity = 'Warning'; RuleName = 'ARule'; Message = 'a message' }
    )
}
'@ | Set-Content -LiteralPath (Join-Path $versionRoot 'PSScriptAnalyzer.psm1') -Encoding utf8NoBOM
        return $moduleRoot
    }
}

Describe 'Invoke-LoaScriptAnalysis contract' {
    It 'uses the exact analyzer version and emits stable empty arrays for valid code' {
        $case = New-ExplicitCase -Source 'param()'
        $result = Invoke-AnalysisFixture -RunnerArguments @('-Path', $case.Fixture) -OutputDirectory $case.Output

        $result.ExitCode | Should -Be 0
        $result.Report.Status | Should -Be 'Passed'
        $result.Report.AnalyzerVersion | Should -Be '1.25.0'
        $result.Report.FilesAnalyzed | Should -Be 1
        $result.RawJson | Should -Match '"Findings"\s*:\s*\[\]'
        $result.RawJson | Should -Match '"Failures"\s*:\s*\[\]'
    }

    It 'reports a warning by default and fails it only in strict mode' {
        $case = New-ExplicitCase -Source '$unused = 1'
        $default = Invoke-AnalysisFixture -RunnerArguments @('-Path', $case.Fixture) -OutputDirectory $case.Output
        $strict = Invoke-AnalysisFixture -RunnerArguments @('-Path', $case.Fixture, '-FailOnWarning') -OutputDirectory $case.Output

        $default.ExitCode | Should -Be 0
        $default.Report.WarningCount | Should -BeGreaterThan 0
        $default.Report.Findings.Rule | Should -Contain 'PSUseDeclaredVarsMoreThanAssignments'
        $strict.ExitCode | Should -Not -Be 0
        $strict.Report.Status | Should -Be 'Failed'
        $strict.Report.WarningCount | Should -Be $default.Report.WarningCount
        @($strict.Report.Failures).Count | Should -Be 0
    }

    It 'fails malformed PowerShell and preserves parse diagnostics' {
        $case = New-ExplicitCase -Source 'function Broken {'
        $result = Invoke-AnalysisFixture -RunnerArguments @('-Path', $case.Fixture) -OutputDirectory $case.Output

        $result.ExitCode | Should -Not -Be 0
        $result.Report.Status | Should -Be 'Failed'
        $result.Report.ErrorCount | Should -BeGreaterThan 0
        $result.Report.Findings.Count | Should -BeGreaterThan 0
        @($result.Report.Failures).Count | Should -Be 0
    }

    It 'replaces a prior success report when discovery later fails' {
        $case = New-ExplicitCase -Source 'param()'
        $first = Invoke-AnalysisFixture -RunnerArguments @('-Path', $case.Fixture) -OutputDirectory $case.Output
        $empty = Join-Path $case.Root 'empty'
        [void](New-Item -ItemType Directory -Path $empty)
        $second = Invoke-AnalysisFixture -RunnerArguments @('-Path', $empty) -OutputDirectory $case.Output

        $first.Report.Status | Should -Be 'Passed'
        $second.ExitCode | Should -Not -Be 0
        $second.Report.Status | Should -Be 'Failed'
        $second.Report.FilesAnalyzed | Should -Be 0
        $second.Report.Failures.Count | Should -Be 1
        $second.Report.Failures[0] | Should -Match 'No PowerShell files found'
    }

    It 'sorts explicit finding paths deterministically' {
        $case = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        [void](New-Item -ItemType Directory -Path $case)
        '$z = 1' | Set-Content -LiteralPath (Join-Path $case 'z.ps1') -Encoding utf8NoBOM
        '$a = 1' | Set-Content -LiteralPath (Join-Path $case 'a.ps1') -Encoding utf8NoBOM
        $result = Invoke-AnalysisFixture -RunnerArguments @('-Path', $case) -OutputDirectory (Join-Path $case 'report')

        $result.ExitCode | Should -Be 0
        $result.Report.FilesAnalyzed | Should -Be 2
        @($result.Report.Findings.File) | Should -Be (@($result.Report.Findings.File) | Sort-Object)
    }

    It 'analyzes source text without executing it' {
        $case = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        [void](New-Item -ItemType Directory -Path $case)
        $sentinel = Join-Path $case 'must-not-exist.txt'
        $source = "Set-Content -LiteralPath '$($sentinel.Replace("'", "''"))' -Value executed"
        $fixture = Join-Path $case 'sentinel.ps1'
        $source | Set-Content -LiteralPath $fixture -Encoding utf8NoBOM
        $result = Invoke-AnalysisFixture -RunnerArguments @('-Path', $fixture) -OutputDirectory (Join-Path $case 'report')

        $result.ExitCode | Should -Be 0
        Test-Path -LiteralPath $sentinel | Should -BeFalse
    }

    It 'refuses a reparse-point directory without analyzing its target' -Skip:(-not $IsWindows) {
        $case = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        $target = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        [void](New-Item -ItemType Directory -Path $case)
        [void](New-Item -ItemType Directory -Path $target)
        'function Broken {' | Set-Content -LiteralPath (Join-Path $target 'outside.ps1') -Encoding utf8NoBOM
        [void](New-Item -ItemType Junction -Path (Join-Path $case 'shared') -Target $target)
        $result = Invoke-AnalysisFixture -RunnerArguments @('-Path', $case) -OutputDirectory (Join-Path $case 'report')

        $result.ExitCode | Should -Not -Be 0
        $result.Report.Status | Should -Be 'Failed'
        $result.Report.FilesAnalyzed | Should -Be 0
        $result.Report.Failures[0] | Should -Match 'reparse-point directory'
        Test-Path -LiteralPath (Join-Path $target 'outside.ps1') | Should -BeTrue
    }

    It 'refuses an output directory reached through a reparse point before deleting reports' -Skip:(-not $IsWindows) {
        $case = New-ExplicitCase -Source 'param()'
        $target = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        [void](New-Item -ItemType Directory -Path $target)
        $stale = Join-Path $target 'script-analysis.json'
        '{"Status":"Passed","stale":true}' | Set-Content -LiteralPath $stale -Encoding utf8NoBOM
        $link = Join-Path $case.Root 'shared-output'
        [void](New-Item -ItemType Junction -Path $link -Target $target)
        $result = Invoke-AnalysisFixture -RunnerArguments @('-Path', $case.Fixture) -OutputDirectory $link

        $result.ExitCode | Should -Not -Be 0
        (Get-Content -LiteralPath $stale -Raw) | Should -Match '"stale":true'
    }

    It 'resolves a relative output from the PowerShell location rather than native process cwd (<Label>)' -ForEach @(
        @{ Label = 'plain folder'; FolderName = '' }
        @{ Label = 'folder name with a space'; FolderName = 'folder with a space' }
    ) {
        $case = New-ExplicitCase -Source 'param()'
        # The second case is the regression guard for the quoting of the wrapper path below: the
        # whole case then lives under a folder with a space in its NAME, which is how the
        # self-hosted CI runner's work folder is spelled. Start-Process joins an -ArgumentList
        # array with single spaces and quotes nothing, so an unquoted path with a space reached
        # pwsh as two arguments: -File took the first half as the script name and the run died
        # before the wrapper started.
        $root = if ($FolderName) { Join-Path $case.Root $FolderName } else { $case.Root }
        $native = Join-Path $root 'native'
        $location = Join-Path $root 'powershell-location'
        [void](New-Item -ItemType Directory -Path $native)
        [void](New-Item -ItemType Directory -Path $location)
        $wrapper = Join-Path $root 'invoke-relative.ps1'
        if ($FolderName) { $wrapper | Should -Match ' ' -Because 'the fixture folder must contain a space or this tests nothing' }
        @"
[Environment]::CurrentDirectory = '$($native.Replace("'", "''"))'
Set-Location -LiteralPath '$($location.Replace("'", "''"))'
& '$($script:analysisRunner.Replace("'", "''"))' -Path '$($case.Fixture.Replace("'", "''"))' -OutputDirectory 'relative-report'
exit `$LASTEXITCODE
"@ | Set-Content -LiteralPath $wrapper -Encoding utf8NoBOM
        # Wrapped in double quotes by hand, for the reason above. Plain wrapping is a complete
        # quoting here: this is always a FILE path, which never ends in a backslash, and a
        # Windows path cannot hold a double quote.
        $quotedWrapper = '"{0}"' -f $wrapper
        $process = Start-Process -FilePath $script:pwsh -ArgumentList @('-NoProfile', '-NonInteractive', '-File', $quotedWrapper) -Wait -PassThru -NoNewWindow

        $process.ExitCode | Should -Be 0
        Test-Path -LiteralPath (Join-Path $location 'relative-report/script-analysis.json') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $native 'relative-report/script-analysis.json') | Should -BeFalse
    }

    It 'rejects simulated leaf reparse signals through explicit file directory and Git discovery' {
        $case = New-SimulatedReparseRepository
        $explicitFile = Invoke-AnalysisFixture -RunnerArguments @('-Path', $case.Fixture) -OutputDirectory (Join-Path $case.Root 'report-file') -WorkingDirectory $case.Root -RunnerPath $case.Runner
        $explicitDirectory = Invoke-AnalysisFixture -RunnerArguments @('-Path', $case.SourceDirectory) -OutputDirectory (Join-Path $case.Root 'report-directory') -WorkingDirectory $case.Root -RunnerPath $case.Runner
        $gitDefault = Invoke-AnalysisFixture -RunnerArguments @() -OutputDirectory (Join-Path $case.Root 'report-git') -WorkingDirectory $case.Root -RunnerPath $case.Runner

        foreach ($result in @($explicitFile, $explicitDirectory, $gitDefault)) {
            $result.ExitCode | Should -Not -Be 0
            $result.Report.Status | Should -Be 'Failed'
            $result.Report.Failures[0] | Should -Match 'reparse-point item.+simulated-link\.ps1'
        }
    }

    It 'rejects an explicit symbolic-link file when the host grants link privilege' -Tag 'PrivilegedProbe' -Skip:(-not $IsWindows) {
        $case = New-ExplicitCase -Source 'param()'
        $link = Join-Path $case.Root 'linked.ps1'
        try {
            [void](New-Item -ItemType SymbolicLink -Path $link -Target $case.Fixture -ErrorAction Stop)
        } catch {
            Set-ItResult -Skipped -Because "Host cannot create a file symbolic link: $($_.Exception.Message)"
            return
        }
        $result = Invoke-AnalysisFixture -RunnerArguments @('-Path', $link) -OutputDirectory (Join-Path $case.Root 'link-report')

        $result.ExitCode | Should -Not -Be 0
        $result.Report.Status | Should -Be 'Failed'
        $result.Report.Failures[0] | Should -Match 'reparse-point item'
    }

    It 'preserves completed-file diagnostics and count when a later analyzer call fails' {
        $case = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        [void](New-Item -ItemType Directory -Path $case)
        'param()' | Set-Content -LiteralPath (Join-Path $case 'a.ps1') -Encoding utf8NoBOM
        'param()' | Set-Content -LiteralPath (Join-Path $case 'b.ps1') -Encoding utf8NoBOM
        $modulePath = New-FakeAnalyzerModule
        $success = Invoke-AnalysisFixture -RunnerArguments @('-Path', (Join-Path $case 'a.ps1')) -OutputDirectory (Join-Path $case 'success-report') -PSModulePath $modulePath
        $result = Invoke-AnalysisFixture -RunnerArguments @('-Path', $case) -OutputDirectory (Join-Path $case 'report') -PSModulePath $modulePath

        $success.ExitCode | Should -Be 0
        $success.Report.Status | Should -Be 'Passed'
        @($success.Report.Findings.Rule) | Should -Be @('ARule', 'ARule', 'CRule', 'BRule', 'ZRule')
        @($success.Report.Findings.Message) | Should -Be @('a message', 'z message', 'c message', 'b message', 'z message')
        @($success.Report.Failures).Count | Should -Be 0
        $result.ExitCode | Should -Not -Be 0
        $result.Report.Status | Should -Be 'Failed'
        $result.Report.FilesAnalyzed | Should -Be 1
        $result.Report.WarningCount | Should -Be 5
        @($result.Report.Findings).Count | Should -Be 5
        @($result.Report.Findings.Rule) | Should -Be @('ARule', 'ARule', 'CRule', 'BRule', 'ZRule')
        @($result.Report.Findings.Message) | Should -Be @('a message', 'z message', 'c message', 'b message', 'z message')
        @($result.Report.Failures).Count | Should -Be 1
        $result.Report.Failures[0] | Should -Match 'controlled analyzer failure'
    }

    It 'reports an unavailable pinned analyzer as a runner failure with no analyzed files' {
        $case = New-ExplicitCase -Source 'param()'
        $emptyModulePath = Join-Path $case.Root 'empty-modules'
        [void](New-Item -ItemType Directory -Path $emptyModulePath)
        $result = Invoke-AnalysisFixture -RunnerArguments @('-Path', $case.Fixture) -OutputDirectory $case.Output -PSModulePath $emptyModulePath

        $result.ExitCode | Should -Not -Be 0
        $result.Report.Status | Should -Be 'Failed'
        $result.Report.AnalyzerVersion | Should -Be 'unavailable'
        $result.Report.FilesAnalyzed | Should -Be 0
        @($result.Report.Findings).Count | Should -Be 0
        @($result.Report.Failures).Count | Should -Be 1
        $result.Report.Failures[0] | Should -Match 'PSScriptAnalyzer'
    }

    It 'refuses settings that narrow analyzer severity before malformed code can be hidden' {
        $repo = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        [void](New-Item -ItemType Directory -Path (Join-Path $repo 'tools') -Force)
        Copy-Item -LiteralPath $script:analysisRunner -Destination (Join-Path $repo 'tools/Invoke-LoaScriptAnalysis.ps1')
        $settings = Get-Content -LiteralPath $script:settingsFile -Raw
        $settings = $settings -replace '(?s)^\s*@\{', "@{`n    Severity = @('Information')"
        $settings | Set-Content -LiteralPath (Join-Path $repo 'PSScriptAnalyzerSettings.psd1') -Encoding utf8NoBOM
        $fixture = Join-Path $repo 'malformed.ps1'
        'function Broken {' | Set-Content -LiteralPath $fixture -Encoding utf8NoBOM

        $result = Invoke-AnalysisFixture -RunnerArguments @('-Path', $fixture) -OutputDirectory (Join-Path $repo 'report') -RunnerPath (Join-Path $repo 'tools/Invoke-LoaScriptAnalysis.ps1')

        $result.ExitCode | Should -Not -Be 0
        $result.Report.Status | Should -Be 'Failed'
        $result.Report.FilesAnalyzed | Should -Be 0
        @($result.Report.Findings).Count | Should -Be 0
        $result.Report.Failures[0] | Should -Match 'must not restrict Severity'
    }
}

Describe 'Invoke-LoaScriptAnalysis Git discovery' {
    It 'includes tracked and untracked source while excluding tests ignored legacy and deleted files' {
        $repo = Join-Path $TestDrive 'repo'
        [void](New-Item -ItemType Directory -Path (Join-Path $repo 'tools') -Force)
        [void](New-Item -ItemType Directory -Path (Join-Path $repo 'tests') -Force)
        [void](New-Item -ItemType Directory -Path (Join-Path $repo 'src') -Force)
        Copy-Item -LiteralPath $script:analysisRunner -Destination (Join-Path $repo 'tools/Invoke-LoaScriptAnalysis.ps1')
        Copy-Item -LiteralPath $script:settingsFile -Destination (Join-Path $repo 'PSScriptAnalyzerSettings.psd1')
        'ignored.ps1' | Set-Content -LiteralPath (Join-Path $repo '.gitignore') -Encoding utf8NoBOM
        'param()' | Set-Content -LiteralPath (Join-Path $repo 'src/tracked.ps1') -Encoding utf8NoBOM
        'param()' | Set-Content -LiteralPath (Join-Path $repo 'src/deleted.ps1') -Encoding utf8NoBOM
        'function Broken {' | Set-Content -LiteralPath (Join-Path $repo 'tests/broken.ps1') -Encoding utf8NoBOM
        'function Broken {' | Set-Content -LiteralPath (Join-Path $repo 'ignored.ps1') -Encoding utf8NoBOM
        'function Broken {' | Set-Content -LiteralPath (Join-Path $repo 'M365-LOA.ps1') -Encoding utf8NoBOM
        & git -C $repo init -q
        & git -C $repo add .gitignore PSScriptAnalyzerSettings.psd1 tools/Invoke-LoaScriptAnalysis.ps1 src/tracked.ps1 src/deleted.ps1 M365-LOA.ps1
        @(& git -C $repo ls-files -- M365-LOA.ps1) | Should -Contain 'M365-LOA.ps1'
        Remove-Item -LiteralPath (Join-Path $repo 'src/deleted.ps1')
        '$new = 1' | Set-Content -LiteralPath (Join-Path $repo 'src/untracked.ps1') -Encoding utf8NoBOM

        $output = Join-Path $repo 'analysis-output'
        $result = Invoke-AnalysisFixture -RunnerArguments @() -OutputDirectory $output -WorkingDirectory $repo -RunnerPath (Join-Path $repo 'tools/Invoke-LoaScriptAnalysis.ps1')
        $paths = @($result.Report.Findings.File)

        $result.ExitCode | Should -Be 0
        $result.Report.Status | Should -Be 'Passed'
        $result.Report.FilesAnalyzed | Should -Be 4
        $paths | Should -Contain 'src/untracked.ps1'
        $paths | Should -Not -Contain 'tests/broken.ps1'
        $paths | Should -Not -Contain 'ignored.ps1'
        $paths | Should -Not -Contain 'M365-LOA.ps1'
        $paths | Should -Not -Contain 'src/deleted.ps1'
    }

    It 'preserves a host-valid Unicode and spaced Git-visible path' {
        $repo = Join-Path $TestDrive 'unusual-path-repo'
        [void](New-Item -ItemType Directory -Path (Join-Path $repo 'tools') -Force)
        [void](New-Item -ItemType Directory -Path (Join-Path $repo 'src') -Force)
        Copy-Item -LiteralPath $script:analysisRunner -Destination (Join-Path $repo 'tools/Invoke-LoaScriptAnalysis.ps1')
        Copy-Item -LiteralPath $script:settingsFile -Destination (Join-Path $repo 'PSScriptAnalyzerSettings.psd1')
        $relative = 'src/space ü name.ps1'
        'function Broken {' | Set-Content -LiteralPath (Join-Path $repo $relative) -Encoding utf8NoBOM
        & git -C $repo init -q
        & git -C $repo add PSScriptAnalyzerSettings.psd1 tools/Invoke-LoaScriptAnalysis.ps1 $relative

        $copiedRunner = Join-Path $repo 'tools/Invoke-LoaScriptAnalysis.ps1'
        $wrapper = Join-Path $TestDrive 'invoke-oem437.ps1'
        @"
param([string]`$OutputDirectory)
[Console]::OutputEncoding = [Text.Encoding]::GetEncoding(437)
& '$($copiedRunner.Replace("'", "''"))' -OutputDirectory `$OutputDirectory
exit `$LASTEXITCODE
"@ | Set-Content -LiteralPath $wrapper -Encoding utf8NoBOM
        $result = Invoke-AnalysisFixture -RunnerArguments @() -OutputDirectory (Join-Path $repo 'report') -WorkingDirectory $repo -RunnerPath $wrapper

        $result.ExitCode | Should -Not -Be 0
        $result.Report.Status | Should -Be 'Failed'
        $result.Report.FilesAnalyzed | Should -Be 3
        @($result.Report.Findings.File) | Should -Contain $relative
        @($result.Report.Findings | Where-Object File -eq $relative).Count | Should -BeGreaterThan 0
    }
}
