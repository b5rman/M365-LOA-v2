# LoaSuite.Tests.ps1 -- the sharded suite runner: tools/Invoke-LoaSuite.ps1, its module tools/LoaSuite.psm1
# and its worker tools/LoaSuite.Worker.ps1.
#
# Why the runner judges the results itself: Pester 5.7.1 reports FailedCount = 0 for a test file that does
# not parse and for a Describe that throws while it is being discovered, and it calls a Describe that
# throws AFTER its tests were registered a Passed container with the failure only in its error record.
# A green count proves nothing, so the runner fails on anything that is not a clean pass.
#
# This file runs inside the suite it speeds up, so it is built to be quick. Two layers:
#   1. in-process, on the module, with hand-built objects shaped like the ones Pester 5.7.1 produced:
#      planning, timings, the result files, judging each kind of failure (one anomaly per case, so a check
#      that is removed or loosened leaves its own case red), waiting for processes (stand-in process
#      objects, so no real limit has to pass), the shard side (what the worker writes) and the report;
#   2. the runner as a process: fifteen runs are started TOGETHER in one BeforeAll and each It reads one of
#      them. One run starts real Pester shards over throwaway test files (the only place that happens;
#      the real suite is never run from here), one runs the real worker under a stand-in ENGINE (a tiny
#      module named Pester at a version nobody installs), four go around a stand-in worker that writes
#      the result it is told to write, or none, and four never get as far as a shard.
#
# The engine: every run started here uses the Pester that runs this file (-PesterVersion), and the
# in-process import asks for that same version, so this file never loads a second Pester. What the real
# shards are REQUIRED to do (fail every file that did not pass, name the failed test, load the pinned
# module and the chosen engine) is asserted on any engine. The exact shapes Pester gave those failures
# are a characterisation, measured on 5.7.1 and kept in a table keyed by version: on an engine without
# a row the characterisation test is Inconclusive, which fails the suite, until its shapes are measured.
# Every fixture is synthetic; nothing identifies a customer.

# Pester 5 runs a file's top-level code at discovery only; the code that runs the tests (BeforeAll,
# BeforeEach, It, the helpers below) sees strict mode only if it is set inside the file-level BeforeAll
# (measured: a Set-StrictMode at file scope alone does not reach it). Both are set.
Set-StrictMode -Version Latest

BeforeAll {
    Set-StrictMode -Version Latest
    $script:repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    $script:testsDir = $PSScriptRoot
    $script:toolsDir = Join-Path $script:repoRoot 'tools'
    $script:runner = Join-Path $script:toolsDir 'Invoke-LoaSuite.ps1'
    $script:shippedTimings = Join-Path $script:toolsDir 'LoaSuite.Timings.psd1'
    $script:pwshPath = [System.Environment]::ProcessPath
    $script:utf8NoBom = [System.Text.UTF8Encoding]::new($false)
    Import-Module (Join-Path $script:toolsDir 'LoaSuite.psm1') -Force -DisableNameChecking
    # The Pester running this file: the version the runs below select, and the only one this process may hold.
    $running = @(Get-Module -Name Pester)
    if ($running.Count -ne 1) { throw "Expected one Pester module in this process, found $($running.Count): $(@($running | ForEach-Object { [string]$_.Version }) -join ', ')." }
    $script:engineVersion = $running[0].Version.ToString()
    # The judging layer compares texts and loads nothing, so its receipts name an arbitrary version.
    $script:judgedEngine = '4.5.6'

    # -- a registry of its own --
    # A test may not remove HKEY_CURRENT_USER\Software\Pester to see what happens without it: every Pester on the machine, this
    # one included, keeps its TestRegistry there. So a process under test gets an empty key as its HKEY_CURRENT_USER.
    $script:testHives = [System.Collections.Generic.List[string]]::new()
    function script:New-TestHive {
        # -Volatile: Windows refuses to create an ordinary key below a volatile one, whoever asks, so nothing can be created in it.
        param([switch]$Volatile)
        $name = 'Software\LoaSuiteTests-' + [guid]::NewGuid().ToString('N')
        $option = if ($Volatile) { [Microsoft.Win32.RegistryOptions]::Volatile } else { [Microsoft.Win32.RegistryOptions]::None }
        $script:testHives.Add($name)
        [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey("$name\Software", $true, $option).Dispose()
        return $name
    }

    # -- builders for the planning and judging layers --
    function script:New-PlanFile {
        # Files in the order Get-SuiteTestFile would hand them over: the position is the Order.
        param([Parameter(Mandatory)][string[]]$Name, [int[]]$Bytes)
        for ($index = 0; $index -lt $Name.Count; $index++) {
            $size = if ($Bytes) { $Bytes[$index] } else { 100 }
            [pscustomobject]@{ Key = $Name[$index]; FullPath = "C:\suite\tests\$($Name[$index])"; Bytes = $size; Order = $index }
        }
    }
    function script:New-PlanTiming {
        param([hashtable]$Seconds = @{}, [double]$PerKilobyte = 0.032, [double]$Minimum = 1.0)
        $table = [hashtable]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($key in $Seconds.Keys) { $table[$key] = [double]$Seconds[$key] }
        [pscustomobject]@{ Seconds = $table; SecondsPerKilobyte = $PerKilobyte; MinimumSeconds = $Minimum; Problem = '' }
    }
    function script:Get-ShardMembers {
        param([Parameter(Mandatory)]$Plan)
        (@($Plan | ForEach-Object { (@($_.Files | ForEach-Object { $_.Key })) -join ',' })) -join '|'
    }
    function script:New-ContainerEntry {
        param([string]$Path = 'C:\suite\tests\a.Tests.ps1', [string]$Result = 'Passed', [int]$ErrorCount = 0, [string]$Error = '', [double]$Seconds = 1.5)
        [pscustomobject]@{ Path = $Path; Result = $Result; Seconds = $Seconds; ErrorCount = $ErrorCount; Error = $Error }
    }
    function script:New-ParsedResult {
        # What Read-ShardResult returns. Everything defaults to a clean pass.
        param(
            [string]$Verdict = 'Passed', [int]$Passed = 2, [int]$Failed = 0, [int]$Skipped = 0, [int]$NotRun = 0, [int]$Inconclusive = 0,
            [object[]]$Containers = $null, [string[]]$Failures = @(),
            [string]$Pester = $script:judgedEngine, [AllowEmptyCollection()][string[]]$Loaded = @($script:judgedEngine)
        )
        if ($null -eq $Containers) { $Containers = @(New-ContainerEntry) }
        [pscustomobject]@{
            Result = $Verdict; Passed = $Passed; Failed = $Failed; Skipped = $Skipped; NotRun = $NotRun
            Total = $Passed + $Failed + $Skipped + $NotRun + $Inconclusive; Inconclusive = $Inconclusive
            PesterRequested = $script:judgedEngine; Pester = $Pester; PowerShell = '7.6.4'
            PesterModules = @($Loaded | ForEach-Object { [pscustomobject]@{ Version = $_; Path = "C:\modules\Pester\$_" } })
            Failures = $Failures; Containers = @($Containers)
        }
    }
    function script:New-ShardRun {
        param(
            [int]$Shard = 1, [object]$Result = $null, [switch]$NoResult, [object]$ExitCode = 0, [bool]$TimedOut = $false,
            [string]$Problem = 'wrote no result file'
        )
        $parsed = if ($NoResult) { $null } elseif ($null -ne $Result) { $Result } else { New-ParsedResult }
        [pscustomobject]@{
            Shard = $Shard; TimedOut = $TimedOut; ExitCode = $ExitCode; Result = $parsed
            Problem = $(if ($NoResult) { $Problem } else { '' }); ResultPath = "C:\suite\out\shard-$Shard.json"
        }
    }
    function script:Get-CheckList {
        param($Failure)
        (@($Failure | ForEach-Object { $_.Check })) -join ','
    }
    function script:Get-ShardChecks {
        param($Shard, [int]$Limit = 60)
        $found = @(Get-ShardFailure -Shard $Shard -TestRoot 'C:\suite\tests' -TimeoutSeconds $Limit -PesterVersion $script:judgedEngine)
        , $found
    }

    # -- fakes of what Pester hands the worker: the members the worker reads, in the shapes Pester 5.7.1 gave them --
    function script:New-FakeErrorRecord {
        param([Parameter(Mandatory)][string]$Message)
        [System.Management.Automation.ErrorRecord]::new([System.Exception]::new($Message), 'LoaSuiteFixture', [System.Management.Automation.ErrorCategory]::NotSpecified, $null)
    }
    function script:New-FakeContainer {
        param(
            [string]$Path = 'C:\suite\tests\a.Tests.ps1', [string]$Result = 'Passed', [object[]]$ErrorRecord = @(), [double]$DurationSeconds = 1.5,
            [int]$Passed = 2, [int]$Failed = 0, [int]$Skipped = 0
        )
        [pscustomobject]@{
            Item = [System.IO.FileInfo]::new($Path); Name = [System.IO.Path]::GetFileName($Path); Result = $Result; ErrorRecord = $ErrorRecord
            Duration = [System.TimeSpan]::FromSeconds($DurationSeconds); PassedCount = $Passed; FailedCount = $Failed; SkippedCount = $Skipped
        }
    }
    function script:New-FakeRun {
        param(
            [string]$Result = 'Passed', [int]$Passed = 0, [int]$Failed = 0, [int]$Skipped = 0, [int]$NotRun = 0, [int]$Inconclusive = 0, [int]$FailedBlocksCount = 0,
            [int]$FailedContainersCount = 0, [double]$DurationSeconds = 3.5, [object[]]$Container = @(),
            [object[]]$FailedTest = @(), [object[]]$FailedBlock = @(), [object[]]$FailedContainer = @(),
            [string]$Version = $script:judgedEngine, [string]$PSVersion = '7.6.4'
        )
        # Version and PSVersion are strings on Pester's run object (Pester.psm1 sets them from the module that runs
        # Invoke-Pester and from $PSVersionTable).
        [pscustomobject]@{
            Version = $Version; PSVersion = $PSVersion
            Result = $Result; PassedCount = $Passed; FailedCount = $Failed; SkippedCount = $Skipped; NotRunCount = $NotRun; InconclusiveCount = $Inconclusive
            TotalCount = $Passed + $Failed + $Skipped + $NotRun + $Inconclusive; FailedBlocksCount = $FailedBlocksCount; FailedContainersCount = $FailedContainersCount
            Duration = [System.TimeSpan]::FromSeconds($DurationSeconds); Containers = $Container
            Failed = $FailedTest; FailedBlocks = $FailedBlock; FailedContainers = $FailedContainer
        }
    }
    function script:New-FakeFailure {
        # A failed test or block is named by its ExpandedPath, a failed container by its Name.
        param([Parameter(Mandatory)][string]$Path, [string]$Message = '', [switch]$Container)
        $records = if ($Message) { @(New-FakeErrorRecord -Message $Message) } else { @() }
        if ($Container) { return [pscustomobject]@{ Name = $Path; ErrorRecord = $records } }
        [pscustomobject]@{ ExpandedPath = $Path; ErrorRecord = $records }
    }
    function script:New-FakePesterModule {
        # What Get-Module -Name Pester hands the worker and the preflight: the members they read. -Prerelease adds the
        # manifest's PrivateData.PSData.Prerelease, as hashtables, the shape Get-Module -ListAvailable gives ('' on a release).
        param([Parameter(Mandatory)][string]$Version, [string]$Path = "C:\modules\Pester\$Version", [AllowEmptyString()][string]$Prerelease)
        $module = [pscustomobject]@{ Version = [version]$Version; ModuleBase = $Path }
        if ($PSBoundParameters.ContainsKey('Prerelease')) { $module | Add-Member -NotePropertyName PrivateData -NotePropertyValue @{ PSData = @{ Prerelease = $Prerelease } } }
        $module
    }
    function script:Invoke-FixtureGit {
        # The fixture repositories' own git calls. GIT_DIR, GIT_WORK_TREE and GIT_INDEX_FILE point git at another repository
        # than -C names, and a run started from a git hook inherits them, so they are removed for the call and put back after
        # it. Remove-Item, not SetEnvironmentVariable($name, $null), which PowerShell turns into an empty, still-set value.
        param([Parameter(Mandatory)][string[]]$Argument)
        $git = (Get-Command -Name git -CommandType Application | Select-Object -First 1).Source
        $saved = @{}
        foreach ($name in 'GIT_DIR', 'GIT_WORK_TREE', 'GIT_INDEX_FILE') {
            $item = Get-Item -LiteralPath "Env:$name" -ErrorAction SilentlyContinue
            $saved[$name] = if ($null -ne $item) { $item.Value } else { $null }
            Remove-Item -LiteralPath "Env:$name" -ErrorAction SilentlyContinue
        }
        try { & $git @Argument }
        finally { foreach ($name in @($saved.Keys)) { if ($null -ne $saved[$name]) { Set-Item -LiteralPath "Env:$name" -Value $saved[$name] } } }
    }
    function script:New-FixtureRepository {
        # A git repository with one commit: tests/a.Tests.ps1 holding -Content, and a .gitignore naming ignored.txt. Returns
        # the commit. Two fixtures need different content: the same tree committed in the same second is the same commit.
        param([Parameter(Mandatory)][string]$Root, [string]$Content = 'one')
        $sub = Join-Path $Root 'tests'
        [void](New-Item -ItemType Directory -Path $sub -Force)
        $null = Invoke-FixtureGit -Argument '-C', $Root, 'init', '-q'
        # A machine-wide core.autocrlf would make git warn about the LF files below; this fixture repository opts out.
        $null = Invoke-FixtureGit -Argument '-C', $Root, 'config', 'core.autocrlf', 'false'
        [System.IO.File]::WriteAllText((Join-Path $sub 'a.Tests.ps1'), "$Content`n", $script:utf8NoBom)
        [System.IO.File]::WriteAllText((Join-Path $Root '.gitignore'), "ignored.txt`n", $script:utf8NoBom)
        $null = Invoke-FixtureGit -Argument '-C', $Root, 'add', '-A'
        $null = Invoke-FixtureGit -Argument '-C', $Root, '-c', 'user.name=LoaSuite', '-c', 'user.email=loasuite@example.invalid', '-c', 'commit.gpgsign=false', 'commit', '-q', '-m', 'fixture'
        ([string](Invoke-FixtureGit -Argument '-C', $Root, 'rev-parse', 'HEAD')).Trim()
    }
    function script:New-FakePinModule {
        # A module at an exact version in a folder of its own, for a PSModulePath that finds it. -Decoy names commands
        # it also exports that throw: a module that is loaded when it should not have been announces itself.
        param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][string]$Version, [string[]]$Decoy = @())
        $folder = Join-Path (Join-Path $Root $Name) $Version
        [void](New-Item -ItemType Directory -Path $folder -Force)
        $body = "function Get-$Name { 'pinned-$Version' }`r`n"
        foreach ($command in $Decoy) { $body += "function $command { throw 'the decoy module $Name $Version was loaded' }`r`n" }
        $export = (@("Get-$Name") + $Decoy | ForEach-Object { "'$_'" }) -join ', '
        [System.IO.File]::WriteAllText((Join-Path $folder "$Name.psm1"), $body, $script:utf8NoBom)
        [System.IO.File]::WriteAllText((Join-Path $folder "$Name.psd1"), "@{ RootModule = '$Name.psm1'; ModuleVersion = '$Version'; GUID = '$([guid]::NewGuid())'; FunctionsToExport = @($export) }`r`n", $script:utf8NoBom)
    }
}

AfterAll {
    foreach ($name in @($script:testHives)) { [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree($name, $false) }
}

Describe 'LoaSuite planning' {
    It 'puts the longest file first and each file on the shard with the least time so far' {
        $files = New-PlanFile -Name 'a.Tests.ps1', 'b.Tests.ps1', 'c.Tests.ps1', 'd.Tests.ps1', 'e.Tests.ps1', 'f.Tests.ps1'
        $timing = New-PlanTiming -Seconds @{ 'a.Tests.ps1' = 10; 'b.Tests.ps1' = 9; 'c.Tests.ps1' = 8; 'd.Tests.ps1' = 7; 'e.Tests.ps1' = 6; 'f.Tests.ps1' = 5 }
        $plan = @(Get-SuitePlan -File $files -Timing $timing -ShardCount 3)

        Get-ShardMembers $plan | Should -Be 'a.Tests.ps1,f.Tests.ps1|b.Tests.ps1,e.Tests.ps1|c.Tests.ps1,d.Tests.ps1'
        (@($plan | ForEach-Object { $_.EstimatedSeconds }) -join ',') | Should -Be '15,15,15'
        (@($plan | ForEach-Object { $_.Shard }) -join ',') | Should -Be '1,2,3'
    }

    It 'gives the same split on every call' {
        $files = New-PlanFile -Name 'a.Tests.ps1', 'b.Tests.ps1', 'c.Tests.ps1', 'd.Tests.ps1', 'e.Tests.ps1'
        $timing = New-PlanTiming -Seconds @{ 'a.Tests.ps1' = 4; 'b.Tests.ps1' = 4; 'c.Tests.ps1' = 3; 'd.Tests.ps1' = 3; 'e.Tests.ps1' = 1 }
        $first = Get-ShardMembers (Get-SuitePlan -File $files -Timing $timing -ShardCount 2)
        $second = Get-ShardMembers (Get-SuitePlan -File $files -Timing $timing -ShardCount 2)
        $second | Should -Be $first
    }

    It 'runs the files of a shard in name order, not in the order they were placed' {
        $files = New-PlanFile -Name 'a.Tests.ps1', 'b.Tests.ps1', 'c.Tests.ps1', 'd.Tests.ps1'
        # The shard that gets a and c is filled b first (20 s), then a, then c, but it runs a, b, c.
        $timing = New-PlanTiming -Seconds @{ 'a.Tests.ps1' = 1; 'b.Tests.ps1' = 20; 'c.Tests.ps1' = 1; 'd.Tests.ps1' = 30 }
        Get-ShardMembers (Get-SuitePlan -File $files -Timing $timing -ShardCount 2) | Should -Be 'd.Tests.ps1|a.Tests.ps1,b.Tests.ps1,c.Tests.ps1'
    }

    It 'breaks a tie toward the lowest shard and keeps files of equal length in name order, past 16 files' {
        $names = 1..20 | ForEach-Object { 'x{0:D2}.Tests.ps1' -f $_ }
        $seconds = @{}
        foreach ($name in $names) { $seconds[$name] = 5 }
        $plan = @(Get-SuitePlan -File (New-PlanFile -Name $names) -Timing (New-PlanTiming -Seconds $seconds) -ShardCount 4)

        # Round robin in name order: stable sort, and every tie goes to the lowest-numbered shard.
        $expected = foreach ($shard in 0..3) { (@(foreach ($position in ($shard..19 | Where-Object { ($_ % 4) -eq $shard })) { $names[$position] })) -join ',' }
        Get-ShardMembers $plan | Should -Be ($expected -join '|')
    }

    It 'estimates a file with no timing from its size, never below the floor, and prefers a listed timing' {
        $files = New-PlanFile -Name 'big.Tests.ps1', 'listed.Tests.ps1', 'small.Tests.ps1' -Bytes 10240, 999999, 100
        $timing = New-PlanTiming -Seconds @{ 'listed.Tests.ps1' = 2 } -PerKilobyte 0.5 -Minimum 1.5
        $plan = @(Get-SuitePlan -File $files -Timing $timing -ShardCount 1)
        $byKey = @{}
        foreach ($file in $plan[0].Files) { $byKey[$file.Key] = $file }

        $byKey['big.Tests.ps1'].Seconds | Should -Be 5 -Because '10 KB at 0.5 s per KB'
        $byKey['big.Tests.ps1'].Source | Should -Be 'size'
        $byKey['small.Tests.ps1'].Seconds | Should -Be 1.5 -Because 'about 0.05 s from its size, raised to the floor'
        $byKey['small.Tests.ps1'].Source | Should -Be 'size'
        $byKey['listed.Tests.ps1'].Seconds | Should -Be 2 -Because 'a listed file never looks at its size'
        $byKey['listed.Tests.ps1'].Source | Should -Be 'timings'
    }

    It 'never leaves a shard empty, even when every file is listed at zero seconds' {
        $files = New-PlanFile -Name 'a.Tests.ps1', 'b.Tests.ps1', 'c.Tests.ps1'
        $timing = New-PlanTiming -Seconds @{ 'a.Tests.ps1' = 0; 'b.Tests.ps1' = 0; 'c.Tests.ps1' = 0 }
        $plan = @(Get-SuitePlan -File $files -Timing $timing -ShardCount 3)

        $plan.Count | Should -Be 3
        Get-ShardMembers $plan | Should -Be 'a.Tests.ps1|b.Tests.ps1|c.Tests.ps1' -Because 'a shard with no file would start a worker that has nothing to run'
    }

    It 'plans no more shards than there are files, and refuses a shard count below 1' {
        $files = New-PlanFile -Name 'a.Tests.ps1', 'b.Tests.ps1'
        $plan = @(Get-SuitePlan -File $files -Timing (New-PlanTiming) -ShardCount 5)
        $plan.Count | Should -Be 2 -Because 'a shard with no file would start a worker that has nothing to run'
        Get-ShardMembers $plan | Should -Be 'a.Tests.ps1|b.Tests.ps1'
        { Get-SuitePlan -File $files -Timing (New-PlanTiming) -ShardCount 0 } | Should -Throw '*at least 1*'
    }

    It 'places every real test file on exactly one shard, for one to four shards, with the shipped timings' {
        $files = @(Get-SuiteTestFile -Directory $script:testsDir)
        $timing = Get-SuiteTiming -TimingsFile $script:shippedTimings
        $files.Count | Should -BeGreaterThan 50
        @($files | ForEach-Object { $_.Key }) | Should -Contain 'LoaSuite.Tests.ps1'
        foreach ($count in 1..4) {
            $plan = @(Get-SuitePlan -File $files -Timing $timing -ShardCount $count)
            $placed = @($plan | ForEach-Object { $_.Files } | ForEach-Object { $_.Key })
            $placed.Count | Should -Be $files.Count
            @($placed | Sort-Object -Unique).Count | Should -Be $files.Count
        }
    }
}

Describe 'LoaSuite test files' {
    BeforeEach {
        $script:fileCase = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        [void](New-Item -ItemType Directory -Path (Join-Path $script:fileCase 'sub') -Force)
    }

    It 'finds *.Tests.ps1 below the directory, in a culture-free name order, and nothing else' {
        foreach ($name in 'B.tests.ps1', 'a.Tests.ps1', 'sub\c.Tests.ps1', 'notatest.ps1', 'x.Tests.psm1', 'd.Tests.ps1.bak') {
            [System.IO.File]::WriteAllText((Join-Path $script:fileCase $name), '# fixture', $script:utf8NoBom)
        }
        $found = @(Get-SuiteTestFile -Directory $script:fileCase)

        (@($found | ForEach-Object { $_.Key }) -join '|') | Should -Be 'a.Tests.ps1|B.tests.ps1|sub/c.Tests.ps1'
        (@($found | ForEach-Object { $_.Order }) -join ',') | Should -Be '0,1,2'
        $found[0].Bytes | Should -Be 9
        $found[0].FullPath | Should -Be (Join-Path $script:fileCase 'a.Tests.ps1')
    }

    It 'refuses a directory without test files and a directory that does not exist' {
        { Get-SuiteTestFile -Directory $script:fileCase } | Should -Throw '*empty suite is not a pass*'
        { Get-SuiteTestFile -Directory (Join-Path $script:fileCase 'missing') } | Should -Throw '*not found*'
    }
}

Describe 'LoaSuite timings' {
    BeforeEach {
        $script:timingCase = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        [void](New-Item -ItemType Directory -Path $script:timingCase -Force)
        function script:Write-TimingFile {
            param([string]$Text)
            $file = Join-Path $script:timingCase 'timings.psd1'
            [System.IO.File]::WriteAllText($file, $Text, $script:utf8NoBom)
            $file
        }
    }

    It 'reads the seconds, the rate and the floor, and matches a file name in any letter case' {
        $file = Write-TimingFile "@{ Version = 1; EstimateSecondsPerKilobyte = 0.5; MinimumSeconds = 2.5; Seconds = @{ 'Alpha.Tests.ps1' = 12; 'beta.Tests.ps1' = 3.25 } }"
        $timing = Get-SuiteTiming -TimingsFile $file

        $timing.Problem | Should -Be ''
        $timing.SecondsPerKilobyte | Should -Be 0.5
        $timing.MinimumSeconds | Should -Be 2.5
        $timing.Seconds['alpha.tests.ps1'] | Should -Be 12
        $timing.Seconds['BETA.TESTS.PS1'] | Should -Be 3.25
    }

    It 'ignores an entry that is not a non-negative number, names it, and keeps the others' {
        $file = Write-TimingFile "@{ Seconds = @{ 'ok.Tests.ps1' = 5; 'negative.Tests.ps1' = -1; 'text.Tests.ps1' = 'soon'; 'nothing.Tests.ps1' = `$null; 'zero.Tests.ps1' = 0 } }"
        $timing = Get-SuiteTiming -TimingsFile $file

        $timing.Seconds['ok.Tests.ps1'] | Should -Be 5
        $timing.Seconds['zero.Tests.ps1'] | Should -Be 0 -Because 'zero is a legal timing'
        $timing.Seconds.ContainsKey('negative.Tests.ps1') | Should -BeFalse
        $timing.Seconds.ContainsKey('text.Tests.ps1') | Should -BeFalse
        $timing.Seconds.ContainsKey('nothing.Tests.ps1') | Should -BeFalse
        $timing.Problem | Should -BeLike '*negative.Tests.ps1*'
        $timing.Problem | Should -BeLike '*text.Tests.ps1*'
        $timing.Problem | Should -BeLike '*nothing.Tests.ps1*'
    }

    It 'falls back to the built-in rate and floor, and says so, when the file is missing, does not parse or is not a hashtable' {
        $missing = Get-SuiteTiming -TimingsFile (Join-Path $script:timingCase 'missing.psd1')
        $broken = Get-SuiteTiming -TimingsFile (Write-TimingFile '@{ Seconds = ')
        $notATable = Get-SuiteTiming -TimingsFile (Write-TimingFile '@(1, 2, 3)')

        foreach ($timing in @($missing, $broken, $notATable)) {
            $timing.Seconds.Count | Should -Be 0
            $timing.SecondsPerKilobyte | Should -Be 0.032
            $timing.MinimumSeconds | Should -Be 1
            $timing.Problem | Should -Not -BeNullOrEmpty
        }
        $missing.Problem | Should -BeLike '*not found*'
        $broken.Problem | Should -BeLike '*cannot be read*'
        $notATable.Problem | Should -BeLike '*cannot be read*' -Because 'a data file must be a hashtable at the root, and Import-PowerShellDataFile refuses anything else'
    }

    It 'rewrites to text that reads back exactly, in name order, with a quote in a name doubled and CR LF line ends' {
        $measured = @{ 'zeta.Tests.ps1' = 0.04; "it's.Tests.ps1" = 1; 'Alpha.Tests.ps1' = 3.25 }
        # A hashtable's key order is not stable from one process to the next: enough keys that a missing sort cannot pass by luck.
        foreach ($index in 1..12) { $measured[('file{0:D2}.Tests.ps1' -f $index)] = $index }
        $timing = New-PlanTiming -PerKilobyte 0.032 -Minimum 1
        $text = Format-SuiteTiming -Measured $measured -Timing $timing -ShardCount 3 -Date '2026-10-09'
        $file = Write-TimingFile $text
        $back = Import-PowerShellDataFile -LiteralPath $file

        $back.Version | Should -Be 1
        $back.EstimateSecondsPerKilobyte | Should -Be 0.032
        $back.MinimumSeconds | Should -Be 1
        $back.Seconds.Count | Should -Be 15
        $back.Seconds['Alpha.Tests.ps1'] | Should -Be 3.3 -Because 'one decimal'
        $back.Seconds["it's.Tests.ps1"] | Should -Be 1
        $back.Seconds['file12.Tests.ps1'] | Should -Be 12
        $listed = @([regex]::Matches($text, "(?m)^        '((?:[^']|'')+)' = ") | ForEach-Object { $_.Groups[1].Value.Replace("''", "'") })
        [string[]]$expectedOrder = @($measured.Keys)
        [Array]::Sort($expectedOrder, [System.StringComparer]::OrdinalIgnoreCase)
        ($listed -join '|') | Should -Be ($expectedOrder -join '|')
        $text | Should -BeLike "*'it''s.Tests.ps1' = 1.0*"
        $text | Should -BeLike '*2026-10-09*3 shard(s)*'
        @($text -split "`n" | Where-Object { $_ -ne '' -and -not $_.EndsWith("`r") }).Count | Should -Be 0
    }

    It 'writes the header with the date, the shard count and the machine, and leaves the machine out when it is not known' {
        $timing = New-PlanTiming
        $with = Format-SuiteTiming -Measured @{ 'a.Tests.ps1' = 1 } -Timing $timing -ShardCount 3 -Date '2026-10-10' -LogicalCpu 6
        $without = Format-SuiteTiming -Measured @{ 'a.Tests.ps1' = 1 } -Timing $timing -ShardCount 3 -Date '2026-10-10'
        $with | Should -BeLike '*Measured on 2026-10-10 by Invoke-LoaSuite.ps1 -UpdateTimings: 1 test files in 3 shard(s),*every check passed. Machine: 6 logical CPUs. Each value*'
        $without | Should -BeLike '*3 shard(s),*every check passed. Each value*'
        $without | Should -Not -BeLike '*Machine:*'
    }

    It 'saves a run in which every check passed, keeps the rate and the floor, and leaves no temporary file' {
        $file = Join-Path $script:timingCase 'new folder\timings.psd1'
        $timing = New-PlanTiming -PerKilobyte 0.5 -Minimum 2
        $saved = Save-SuiteTiming -TimingsFile $file -Measured @{ 'a.Tests.ps1' = 2.5; 'b.Tests.ps1' = 7 } -Timing $timing -ShardCount 2 -FailureCount 0 -Date '2026-10-10' -LogicalCpu 6

        $saved | Should -BeTrue
        $back = Import-PowerShellDataFile -LiteralPath $file
        (@($back.Seconds.Keys | Sort-Object) -join '|') | Should -Be 'a.Tests.ps1|b.Tests.ps1'
        $back.EstimateSecondsPerKilobyte | Should -Be 0.5
        $back.MinimumSeconds | Should -Be 2
        Test-Path -LiteralPath "$file.tmp" | Should -BeFalse
        [System.IO.File]::ReadAllText($file) | Should -BeLike '*2 test files in 2 shard(s),*every check passed. Machine: 6 logical CPUs.*'
    }

    It 'saves nothing after a run in which a check failed: the old file stays as it was, and a missing file stays missing' {
        $kept = Write-TimingFile '@{ Seconds = @{ ''old.Tests.ps1'' = 9 } }'
        $before = (Get-FileHash -LiteralPath $kept -Algorithm SHA256).Hash
        $timing = New-PlanTiming
        (Save-SuiteTiming -TimingsFile $kept -Measured @{ 'a.Tests.ps1' = 0 } -Timing $timing -ShardCount 2 -FailureCount 1 -Date '2026-10-10') | Should -BeFalse
        (Get-FileHash -LiteralPath $kept -Algorithm SHA256).Hash | Should -Be $before

        $absent = Join-Path $script:timingCase 'absent.psd1'
        (Save-SuiteTiming -TimingsFile $absent -Measured @{ 'a.Tests.ps1' = 0 } -Timing $timing -ShardCount 2 -FailureCount 3 -Date '2026-10-10') | Should -BeFalse
        Test-Path -LiteralPath $absent | Should -BeFalse
    }

    It 'reads the shipped timings file without a problem, as positive numbers' {
        $timing = Get-SuiteTiming -TimingsFile $script:shippedTimings
        $timing.Problem | Should -Be ''
        $timing.SecondsPerKilobyte | Should -BeGreaterThan 0
        $timing.MinimumSeconds | Should -BeGreaterThan 0
        $timing.Seconds.Count | Should -BeGreaterThan 5
        foreach ($name in $timing.Seconds.Keys) { $timing.Seconds[$name] | Should -BeGreaterThan 0 }
    }
}

Describe 'LoaSuite result files' {
    BeforeEach {
        $script:resultCase = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        [void](New-Item -ItemType Directory -Path $script:resultCase -Force)
        function script:Write-ResultFile {
            param([Parameter(Mandatory)][AllowEmptyString()][string]$Text)
            $file = Join-Path $script:resultCase 'shard-1.json'
            [System.IO.File]::WriteAllText($file, $Text, $script:utf8NoBom)
            $file
        }
    }

    It 'reads a complete result with its containers and failures' {
        $document = [ordered]@{
            Shard = 1; PesterRequested = '4.5.6'; Pester = '4.5.6'; PowerShell = '7.6.4'
            PesterModules = @([ordered]@{ Version = '4.5.6'; Path = 'C:\modules\Pester\4.5.6' })
            Result = 'Failed'; Passed = 5; Failed = 1; Skipped = 2; NotRun = 0; Inconclusive = 0; Total = 8
            FailedBlocks = 0; FailedContainers = 1; Seconds = 9.5
            Containers = @(
                [ordered]@{ Path = 'C:\suite\tests\a.Tests.ps1'; Result = 'Failed'; Seconds = 4.25; Passed = 5; Failed = 1; Skipped = 0; ErrorCount = 0; Error = '' },
                [ordered]@{ Path = 'C:\suite\tests\b.Tests.ps1'; Result = 'Passed'; Seconds = 1.5; Passed = 0; Failed = 0; Skipped = 2; ErrorCount = 1; Error = 'late throw' }
            )
            Failures = @('test: a.one -- Expected 2, but got 1.')
        }
        $read = Read-ShardResult -ResultPath (Write-ResultFile ($document | ConvertTo-Json -Depth 6))

        $read.Problem | Should -Be ''
        $read.Result.Result | Should -Be 'Failed'
        "$($read.Result.Passed) $($read.Result.Failed) $($read.Result.Skipped) $($read.Result.NotRun) $($read.Result.Total)" | Should -Be '5 1 2 0 8'
        $read.Result.Containers.Count | Should -Be 2
        $read.Result.Containers[0].Seconds | Should -Be 4.25
        $read.Result.Containers[1].ErrorCount | Should -Be 1
        $read.Result.Containers[1].Error | Should -Be 'late throw'
        $read.Result.Failures | Should -Be 'test: a.one -- Expected 2, but got 1.'
        "$($read.Result.PesterRequested) $($read.Result.Pester) $($read.Result.PowerShell)" | Should -Be '4.5.6 4.5.6 7.6.4'
        @($read.Result.PesterModules).Count | Should -Be 1
        "$($read.Result.PesterModules[0].Version) $($read.Result.PesterModules[0].Path)" | Should -Be '4.5.6 C:\modules\Pester\4.5.6'
    }

    It 'defaults what a result may leave out, and nothing else' {
        $text = '{"Result":"Passed","Passed":1,"Failed":0,"Skipped":0,"NotRun":0,"Total":1,"Containers":[{"Path":"C:\\x.Tests.ps1","Result":"Passed"}]}'
        $read = Read-ShardResult -ResultPath (Write-ResultFile $text)

        $read.Problem | Should -Be ''
        $read.Result.Inconclusive | Should -Be 0
        @($read.Result.Failures).Count | Should -Be 0
        $read.Result.Containers[0].ErrorCount | Should -Be 0
        $read.Result.Containers[0].Seconds | Should -Be 0
        # A result without the engine receipt is still read: the judge, not the reader, fails it (PesterEngine).
        "[$($read.Result.PesterRequested)] [$($read.Result.Pester)] [$($read.Result.PowerShell)]" | Should -Be '[] [] []'
        @($read.Result.PesterModules).Count | Should -Be 0
    }

    It 'returns no result, with the reason, for a file that is missing, empty, not JSON, not an object or incomplete' {
        $cases = @(
            @{ Label = 'missing'; Text = $null; Expect = 'wrote no result file' },
            @{ Label = 'empty'; Text = ''; Expect = 'is not a JSON object' },
            @{ Label = 'not JSON'; Text = 'this is not json'; Expect = 'is not valid JSON' },
            @{ Label = 'an array'; Text = '[1, 2, 3]'; Expect = 'is not a JSON object' },
            @{ Label = 'no Containers'; Text = '{"Result":"Passed","Passed":1,"Failed":0,"Skipped":0,"NotRun":0,"Total":1}'; Expect = 'wrote a result without: Containers' },
            @{ Label = 'a count that is not a number'; Text = '{"Result":"Passed","Passed":"many","Failed":0,"Skipped":0,"NotRun":0,"Total":1,"Containers":[]}'; Expect = 'missing or invalid field' },
            @{ Label = 'a container without a Path'; Text = '{"Result":"Passed","Passed":1,"Failed":0,"Skipped":0,"NotRun":0,"Total":1,"Containers":[{"Result":"Passed"}]}'; Expect = 'missing or invalid field' }
        )
        foreach ($case in $cases) {
            $path = if ($null -eq $case.Text) { Join-Path $script:resultCase 'never-written.json' } else { Write-ResultFile $case.Text }
            $read = Read-ShardResult -ResultPath $path
            $read.Result | Should -BeNullOrEmpty -Because $case.Label
            $read.Problem | Should -BeLike "*$($case.Expect)*" -Because $case.Label
        }
    }
}

Describe 'LoaSuite judging -- a shard' {
    It 'finds nothing wrong with a clean shard, a Skipped container and skipped tests included' {
        $result = New-ParsedResult -Passed 3 -Skipped 1 -Containers @(
            (New-ContainerEntry -Path 'C:\suite\tests\a.Tests.ps1'),
            (New-ContainerEntry -Path 'C:\suite\tests\b.Tests.ps1' -Result 'Skipped'))
        $found = Get-ShardChecks (New-ShardRun -Result $result)
        $found.Count | Should -Be 0
    }

    It 'ShardExit: a shard process that exited with a non-zero code fails, with the code' {
        $found = Get-ShardChecks (New-ShardRun -ExitCode 7)
        Get-CheckList $found | Should -Be 'ShardExit'
        $found[0].Message | Should -BeLike '*shard 1 exited with code 7*'
        (Get-ShardChecks (New-ShardRun -ExitCode $null))[0].Message | Should -BeLike '*exited with code unknown*'
    }

    It 'ShardTimeout: a shard that was stopped is a timeout, named with the limit, and not also an exit code' {
        $found = Get-ShardChecks (New-ShardRun -TimedOut $true -ExitCode -1) -Limit 90
        Get-CheckList $found | Should -Be 'ShardTimeout'
        $found[0].Message | Should -BeLike '*after 90 s*'
    }

    It 'ShardResult: a shard that left no usable result fails, with the reason and the file' {
        $found = Get-ShardChecks (New-ShardRun -NoResult -Problem 'wrote a result that is not valid JSON (boom)')
        Get-CheckList $found | Should -Be 'ShardResult'
        $found[0].Message | Should -BeLike '*not valid JSON (boom)*'
        $found[0].Message | Should -BeLike '*shard-1.json*'
    }

    It 'PesterEngine: a shard that ran another Pester than the one requested fails, and names both versions' {
        $found = Get-ShardChecks (New-ShardRun -Result (New-ParsedResult -Pester '6.2.0' -Loaded '6.2.0'))
        Get-CheckList $found | Should -Be 'PesterEngine'
        $found[0].Message | Should -BeLike '*shard 1: ran Pester 6.2.0, not the requested 4.5.6*'
        $found[0].Message | Should -BeLike '*had Pester 6.2.0 loaded after its run, not 4.5.6 alone*'
    }

    It 'PesterEngine: a second Pester loaded after the run fails even when the run itself names the requested one' {
        $found = Get-ShardChecks (New-ShardRun -Result (New-ParsedResult -Loaded '4.5.6', '6.2.0'))
        Get-CheckList $found | Should -Be 'PesterEngine'
        $found[0].Message | Should -BeLike '*had Pester 4.5.6, 6.2.0 loaded after its run, not 4.5.6 alone*'
        $found[0].Message | Should -Not -BeLike '*ran Pester*' -Because 'the run object named the requested version'
    }

    It 'PesterEngine: a shard that does not say which Pester ran it fails (no version on the run, no module recorded)' {
        $noVersion = Get-ShardChecks (New-ShardRun -Result (New-ParsedResult -Pester ''))
        $noModule = Get-ShardChecks (New-ShardRun -Result (New-ParsedResult -Loaded @()))
        Get-CheckList $noVersion | Should -Be 'PesterEngine'
        Get-CheckList $noModule | Should -Be 'PesterEngine'
        $noVersion[0].Message | Should -BeLike '*recorded no Pester version*'
        $noModule[0].Message | Should -BeLike '*recorded no loaded Pester module*'
    }

    It 'PesterEngine: compares the whole version, so a prerelease of the requested release does not pass for it' {
        $found = Get-ShardChecks (New-ShardRun -Result (New-ParsedResult -Pester '4.5.6-rc1'))
        Get-CheckList $found | Should -Be 'PesterEngine'
        $found[0].Message | Should -BeLike '*ran Pester 4.5.6-rc1, not the requested 4.5.6*'
    }

    It 'PesterVerdict: Pester calling the run Failed fails it even when no count and no container shows it' {
        $found = Get-ShardChecks (New-ShardRun -Result (New-ParsedResult -Verdict 'Failed'))
        Get-CheckList $found | Should -Be 'PesterVerdict'
        $found[0].Message | Should -BeLike "*reported the run as 'Failed'*"
    }

    It 'ContainerNotPassed: a container whose result is Failed fails (a Describe whose AfterAll threw: tests passed, block failed)' {
        $result = New-ParsedResult -Containers @(New-ContainerEntry -Path 'C:\suite\tests\afterall.Tests.ps1' -Result 'Failed')
        $found = Get-ShardChecks (New-ShardRun -Result $result)
        Get-CheckList $found | Should -Be 'ContainerNotPassed'
        $found[0].Message | Should -BeLike '*afterall.Tests.ps1 did not pass (result Failed)*'
    }

    It 'ContainerNotPassed: a container in which no test was found fails (result NotRun)' {
        $result = New-ParsedResult -Containers @(New-ContainerEntry -Path 'C:\suite\tests\empty.Tests.ps1' -Result 'NotRun')
        $found = Get-ShardChecks (New-ShardRun -Result $result)
        Get-CheckList $found | Should -Be 'ContainerNotPassed'
        $found[0].Message | Should -BeLike '*empty.Tests.ps1 did not pass (result NotRun)*'
    }

    It 'ContainerNotPassed: a Passed container that carries an error record fails (a Describe that threw after its tests were registered)' {
        $result = New-ParsedResult -Containers @(New-ContainerEntry -Path 'C:\suite\tests\late.Tests.ps1' -Result 'Passed' -ErrorCount 1 -Error 'late discovery throw')
        $found = Get-ShardChecks (New-ShardRun -Result $result)
        Get-CheckList $found | Should -Be 'ContainerNotPassed'
        $found[0].Message | Should -BeLike '*late.Tests.ps1 did not pass (result Passed; 1 error record(s), the first: late discovery throw)*'
    }

    It 'ContainerNotPassed: a Skipped container with an error record fails too' {
        $result = New-ParsedResult -Containers @(New-ContainerEntry -Result 'Skipped' -ErrorCount 2 -Error 'boom')
        Get-CheckList (Get-ShardChecks (New-ShardRun -Result $result)) | Should -Be 'ContainerNotPassed'
    }

    It 'ContainerNotPassed: names every container that did not pass and none that did' {
        $result = New-ParsedResult -Containers @(
            (New-ContainerEntry -Path 'C:\suite\tests\good.Tests.ps1'),
            (New-ContainerEntry -Path 'C:\suite\tests\bad1.Tests.ps1' -Result 'Failed'),
            (New-ContainerEntry -Path 'C:\suite\tests\bad2.Tests.ps1' -Result 'NotRun'))
        $found = Get-ShardChecks (New-ShardRun -Result $result)
        Get-CheckList $found | Should -Be 'ContainerNotPassed,ContainerNotPassed'
        ($found | ForEach-Object { $_.Message }) -join ' ' | Should -Not -BeLike '*good.Tests.ps1*'
    }

    It 'ContainerNotPassed: names a file below the test root by its relative path, and one outside it (beside it, or on another drive) by its full path' {
        $result = New-ParsedResult -Containers @(
            (New-ContainerEntry -Path 'C:\suite\tests\sub\inner.Tests.ps1' -Result 'Failed'),
            (New-ContainerEntry -Path 'C:\suite\other\beside.Tests.ps1' -Result 'Failed'),
            (New-ContainerEntry -Path 'D:\elsewhere\outer.Tests.ps1' -Result 'Failed'))
        $found = Get-ShardChecks (New-ShardRun -Result $result)
        $found[0].Message | Should -BeLike 'shard 1: sub/inner.Tests.ps1 did not pass*'
        $found[1].Message | Should -BeLike 'shard 1: C:\suite\other\beside.Tests.ps1 did not pass*'
        $found[2].Message | Should -BeLike 'shard 1: D:\elsewhere\outer.Tests.ps1 did not pass*'
    }

    It 'TestsFailed: a failed test fails the shard, with the count' {
        $found = Get-ShardChecks (New-ShardRun -Result (New-ParsedResult -Failed 3))
        Get-CheckList $found | Should -Be 'TestsFailed'
        $found[0].Message | Should -BeLike '*3 test(s) failed*'
    }

    It 'TestsNotRun: a test with no result fails the shard, whether it was not run or inconclusive' {
        $notRun = Get-ShardChecks (New-ShardRun -Result (New-ParsedResult -NotRun 2))
        $inconclusive = Get-ShardChecks (New-ShardRun -Result (New-ParsedResult -Inconclusive 1))
        Get-CheckList $notRun | Should -Be 'TestsNotRun'
        Get-CheckList $inconclusive | Should -Be 'TestsNotRun'
        $notRun[0].Message | Should -BeLike '*2 test(s) have no result (NotRun=2, Inconclusive=0)*'
        $inconclusive[0].Message | Should -BeLike '*1 test(s) have no result (NotRun=0, Inconclusive=1)*'
    }

    It 'reports every problem of a shard that has several, each under its own check' {
        $result = New-ParsedResult -Verdict 'Failed' -Failed 1 -Containers @(New-ContainerEntry -Result 'Failed') -Pester '6.2.0'
        $found = Get-ShardChecks (New-ShardRun -Result $result -ExitCode 1)
        Get-CheckList $found | Should -Be 'ShardExit,PesterEngine,PesterVerdict,ContainerNotPassed,TestsFailed'
    }

    It 'carries the shard number on every failure, so a report can say which shard' {
        $found = Get-ShardChecks (New-ShardRun -Shard 3 -ExitCode 2 -NoResult)
        (@($found | ForEach-Object { $_.Shard }) | Sort-Object -Unique) -join ',' | Should -Be '3'
        $found[0].Message | Should -BeLike 'shard 3 *'
    }
}

Describe 'LoaSuite judging -- the containers and the totals' {
    BeforeAll {
        $script:expectedFiles = @(New-PlanFile -Name 'a.Tests.ps1', 'b.Tests.ps1', 'c.Tests.ps1')
        function script:New-RunWith {
            param([int]$Shard, [string[]]$Name, [switch]$NoResult)
            $containers = @($Name | ForEach-Object { New-ContainerEntry -Path "C:\suite\tests\$_" })
            if ($NoResult) { return New-ShardRun -Shard $Shard -NoResult }
            return New-ShardRun -Shard $Shard -Result (New-ParsedResult -Containers $containers)
        }
        function script:Get-CountFailure {
            param([object[]]$Shard)
            $found = @(Get-ContainerCountFailure -Shard $Shard -File $script:expectedFiles -TestRoot 'C:\suite\tests')
            , $found
        }
    }

    It 'passes when every file comes back as exactly one container, whatever the letter case of the path' {
        $shards = @((New-RunWith -Shard 1 -Name 'a.Tests.ps1', 'c.Tests.ps1'), (New-RunWith -Shard 2 -Name 'B.TESTS.ps1'))
        (Get-CountFailure $shards).Count | Should -Be 0
    }

    It 'ContainerCount: a file with no container fails, and is named' {
        $found = Get-CountFailure @((New-RunWith -Shard 1 -Name 'a.Tests.ps1', 'b.Tests.ps1'))
        Get-CheckList $found | Should -Be 'ContainerCount'
        $found[0].Message | Should -BeLike '*reported 2 container(s) for 3 test file(s)*'
        $found[0].Message | Should -BeLike '*no container for: c.Tests.ps1*'
    }

    It 'ContainerCount: a file reported twice fails even when the numbers add up (one file missing, another doubled)' {
        $found = Get-CountFailure @((New-RunWith -Shard 1 -Name 'a.Tests.ps1', 'a.Tests.ps1'), (New-RunWith -Shard 2 -Name 'b.Tests.ps1'))
        Get-CheckList $found | Should -Be 'ContainerCount'
        $found[0].Message | Should -BeLike '*reported 3 container(s) for 3 test file(s)*'
        $found[0].Message | Should -BeLike '*no container for: c.Tests.ps1*'
        $found[0].Message | Should -BeLike '*reported more than once: a.Tests.ps1*'
    }

    It 'ContainerCount: a container for a file that was not part of the run fails' {
        $found = Get-CountFailure @((New-RunWith -Shard 1 -Name 'a.Tests.ps1', 'b.Tests.ps1', 'c.Tests.ps1', 'stranger.Tests.ps1'))
        Get-CheckList $found | Should -Be 'ContainerCount'
        $found[0].Message | Should -BeLike '*not part of the run: stranger.Tests.ps1*'
    }

    It 'ContainerCount: the files of a shard that left no result count as missing' {
        $found = Get-CountFailure @((New-RunWith -Shard 1 -Name 'a.Tests.ps1', 'b.Tests.ps1'), (New-RunWith -Shard 2 -NoResult))
        Get-CheckList $found | Should -Be 'ContainerCount'
        $found[0].Message | Should -BeLike '*no container for: c.Tests.ps1*'
    }

    It 'ContainerCount: names the first five missing files and counts the rest' {
        $many = @(New-PlanFile -Name (1..7 | ForEach-Object { 'f{0}.Tests.ps1' -f $_ }))
        $found = @(Get-ContainerCountFailure -Shard @((New-ShardRun -NoResult)) -File $many -TestRoot 'C:\suite\tests')
        $found[0].Message | Should -BeLike '*no container for: f1.Tests.ps1, f2.Tests.ps1, f3.Tests.ps1, f4.Tests.ps1, f5.Tests.ps1 (+2 more)*'
    }

    It 'sums every figure over the shards, a shard without a result adding nothing, so that the parts add up to the total' {
        $first = New-ParsedResult -Passed 11 -Failed 1 -Skipped 2 -NotRun 3 -Inconclusive 5 -Containers @((New-ContainerEntry), (New-ContainerEntry))
        $second = New-ParsedResult -Passed 100 -Failed 20 -Skipped 30 -NotRun 40 -Inconclusive 60 -Containers @(New-ContainerEntry)
        $total = Get-SuiteTotal -Shard @((New-ShardRun -Shard 1 -Result $first), (New-ShardRun -Shard 2 -Result $second), (New-ShardRun -Shard 3 -NoResult))

        "$($total.Passed) $($total.Failed) $($total.Skipped) $($total.NotRun) $($total.Inconclusive) $($total.Total) $($total.Containers)" | Should -Be '111 21 32 43 65 272 3'
        ($total.Passed + $total.Failed + $total.Skipped + $total.NotRun + $total.Inconclusive) | Should -Be $total.Total
    }

    It 'takes the seconds Pester measured per file, keyed by the file name, ignoring a container it did not plan' {
        $result = New-ParsedResult -Containers @(
            (New-ContainerEntry -Path 'C:\suite\tests\a.Tests.ps1' -Seconds 3.5),
            (New-ContainerEntry -Path 'C:\suite\tests\C.tests.ps1' -Seconds 8),
            (New-ContainerEntry -Path 'C:\suite\tests\stranger.Tests.ps1' -Seconds 99))
        $measured = Get-MeasuredDuration -Shard @((New-ShardRun -Result $result), (New-ShardRun -Shard 2 -NoResult)) -File $script:expectedFiles

        (@($measured.Keys | Sort-Object) -join '|') | Should -Be 'a.Tests.ps1|c.Tests.ps1'
        $measured['a.Tests.ps1'] | Should -Be 3.5
        $measured['c.Tests.ps1'] | Should -Be 8
    }
}

Describe 'LoaSuite waiting for shards' {
    BeforeAll {
        # The poll interval is a module setting; nothing here should sleep a quarter of a second per turn.
        $script:suiteModule = Get-Module -Name LoaSuite
        & $script:suiteModule { $script:PollMilliseconds = 5 }

        function script:New-FakeProcess {
            # What the two functions touch of a process: Id, HasExited, ExitCode, Kill($tree) and WaitForExit([ms]).
            # HasExited reads $false the first -ExitsAfterReads times and $true after that (-1: until it is killed).
            param([int]$ExitCode = 0, [int]$ExitsAfterReads = 0, [switch]$KillFails, [switch]$ExitCodeThrows)
            $state = [pscustomobject]@{
                Reads = 0; Exited = $false; ExitsAfter = $ExitsAfterReads; Code = $ExitCode; KillCalls = 0; KillArgument = $null
                WaitCalls = 0; KillFails = [bool]$KillFails; CodeThrows = [bool]$ExitCodeThrows
            }
            $process = [pscustomobject]@{ Id = 4242; State = $state }
            $process | Add-Member -MemberType ScriptProperty -Name HasExited -Value {
                $this.State.Reads++
                return ($this.State.Exited -or ($this.State.ExitsAfter -ge 0 -and $this.State.Reads -gt $this.State.ExitsAfter))
            }
            $process | Add-Member -MemberType ScriptProperty -Name ExitCode -Value {
                if ($this.State.CodeThrows) { throw 'no exit code is available' }
                return $this.State.Code
            }
            $process | Add-Member -MemberType ScriptMethod -Name Kill -Value {
                param($Tree)
                $this.State.KillCalls++
                $this.State.KillArgument = $Tree
                $this.State.Exited = $true
                if ($this.State.KillFails) { throw 'access is denied' }
            }
            $process | Add-Member -MemberType ScriptMethod -Name WaitForExit -Value {
                param($Milliseconds)
                $this.State.WaitCalls++
                return $true
            }
            return $process
        }
        function script:New-FakeShard {
            param([int]$Shard = 1, [Parameter(Mandatory)]$Process, [double]$StartedSecondsAgo = 2)
            [pscustomobject]@{ Shard = $Shard; Process = $Process; Started = [DateTime]::UtcNow.AddSeconds(-$StartedSecondsAgo); Seconds = 0.0; ExitCode = $null; TimedOut = $false }
        }
    }
    AfterAll {
        & $script:suiteModule { $script:PollMilliseconds = 250 }
    }

    It 'records the exit code and the time of a shard that has exited, and does not stop it' {
        $process = New-FakeProcess -ExitCode 3
        $shard = New-FakeShard -Shard 2 -Process $process
        $said = Wait-SuiteShard -Running @($shard) -Limit 60 6>&1 | Out-String

        $shard.ExitCode | Should -Be 3
        $shard.TimedOut | Should -BeFalse
        $shard.Seconds | Should -BeGreaterOrEqual 2 -Because 'it started two seconds ago'
        $process.State.KillCalls | Should -Be 0
        $process.State.WaitCalls | Should -Be 1 -Because 'the output streams of an exited process are drained by waiting for it'
        $said | Should -BeLike '*[[]shard 2] exited with code 3,*'
    }

    It 'keeps waiting for a shard that is still running, and stops when it has exited' {
        $process = New-FakeProcess -ExitsAfterReads 3 -ExitCode 0
        $shard = New-FakeShard -Process $process -StartedSecondsAgo 0
        Wait-SuiteShard -Running @($shard) -Limit 60 6>$null

        $process.State.Reads | Should -BeGreaterOrEqual 4
        $shard.TimedOut | Should -BeFalse
        $shard.ExitCode | Should -Be 0
        $process.State.KillCalls | Should -Be 0
    }

    It 'stops a shard that is still running after the limit, with its whole process tree, and reports the timeout' {
        $process = New-FakeProcess -ExitsAfterReads -1 -ExitCode -1
        $shard = New-FakeShard -Process $process -StartedSecondsAgo 5
        $said = Wait-SuiteShard -Running @($shard) -Limit 1 6>&1 | Out-String

        $shard.TimedOut | Should -BeTrue
        $process.State.KillCalls | Should -Be 1
        $process.State.KillArgument | Should -BeTrue -Because 'a shard is a pwsh with children of its own'
        $process.State.WaitCalls | Should -BeGreaterOrEqual 1 -Because 'the stop is waited for'
        $shard.ExitCode | Should -Be -1
        $said | Should -BeLike '*[[]shard 1] stopped after the 1 s limit*'
    }

    It 'measures the limit from the start of each shard: one is stopped while another, inside its limit, is waited for' {
        $late = New-FakeProcess -ExitsAfterReads -1
        $quick = New-FakeProcess -ExitsAfterReads 2 -ExitCode 0
        $stopped = New-FakeShard -Shard 1 -Process $late -StartedSecondsAgo 10
        $waited = New-FakeShard -Shard 2 -Process $quick -StartedSecondsAgo 0
        Wait-SuiteShard -Running @($stopped, $waited) -Limit 5 6>$null

        $stopped.TimedOut | Should -BeTrue
        $waited.TimedOut | Should -BeFalse
        $waited.ExitCode | Should -Be 0
        $quick.State.KillCalls | Should -Be 0
    }

    It 'records an exit code it cannot read as unknown, not as zero' {
        # A property getter that throws reads as $null in PowerShell, for a script property as for a Process.
        $shard = New-FakeShard -Process (New-FakeProcess -ExitCodeThrows)
        Wait-SuiteShard -Running @($shard) -Limit 60 6>$null
        $shard.ExitCode | Should -BeNullOrEmpty
        $shard.TimedOut | Should -BeFalse
    }

    It 'Close-SuiteShard: stops a running process, leaves an exited one alone, and warns instead of throwing when it cannot stop one' {
        $running = New-FakeProcess -ExitsAfterReads -1
        Close-SuiteShard -Shard (New-FakeShard -Process $running)
        $running.State.KillCalls | Should -Be 1
        $running.State.KillArgument | Should -BeTrue
        $running.State.WaitCalls | Should -Be 1

        $done = New-FakeProcess -ExitsAfterReads 0
        Close-SuiteShard -Shard (New-FakeShard -Process $done)
        $done.State.KillCalls | Should -Be 0

        $stuck = New-FakeProcess -ExitsAfterReads -1 -KillFails
        $warning = Close-SuiteShard -Shard (New-FakeShard -Shard 4 -Process $stuck) 3>&1 | Out-String
        $warning | Should -BeLike '*[[]shard 4] could not stop pid 4242:*access is denied*'
    }
}

Describe 'LoaSuite shard side' {
    Context 'what a container becomes' {
        It 'keeps the path, result, seconds and counts of a container that passed' {
            $entry = ConvertTo-ContainerEntry -Container (New-FakeContainer -Path 'C:\suite\tests\a.Tests.ps1' -DurationSeconds 1.234 -Passed 4 -Failed 1 -Skipped 2)
            $entry.Path | Should -Be 'C:\suite\tests\a.Tests.ps1'
            $entry.Result | Should -Be 'Passed'
            $entry.Seconds | Should -Be 1.23
            "$($entry.Passed) $($entry.Failed) $($entry.Skipped)" | Should -Be '4 1 2'
            $entry.ErrorCount | Should -Be 0
            $entry.Error | Should -Be ''
        }

        It 'carries the error record of a container that still says Passed (a Describe that threw after its tests were registered)' {
            $entry = ConvertTo-ContainerEntry -Container (New-FakeContainer -Result 'Passed' -ErrorRecord @(New-FakeErrorRecord -Message 'late throw'))
            $entry.Result | Should -Be 'Passed'
            $entry.ErrorCount | Should -Be 1
            $entry.Error | Should -Be 'late throw'
        }

        It 'counts every error record, quotes only the first, and puts a multi-line message on one line' {
            $records = @((New-FakeErrorRecord -Message "first line`r`n    second line"), (New-FakeErrorRecord -Message 'another'))
            $entry = ConvertTo-ContainerEntry -Container (New-FakeContainer -Result 'Failed' -ErrorRecord $records)
            $entry.ErrorCount | Should -Be 2
            $entry.Error | Should -Be 'first line second line'
        }

        It 'cuts a very long message to 400 characters and marks the cut' {
            $entry = ConvertTo-ContainerEntry -Container (New-FakeContainer -Result 'Failed' -ErrorRecord @(New-FakeErrorRecord -Message ('x' * 1000)))
            $entry.Error.Length | Should -Be 403
            $entry.Error | Should -Be (('x' * 400) + '...')
        }

        It 'reads a container that lacks the members Pester usually sets, and skips empty error entries' {
            $bare = ConvertTo-ContainerEntry -Container ([pscustomobject]@{ Name = 'C:\suite\tests\odd.Tests.ps1' })
            $bare.Path | Should -Be 'C:\suite\tests\odd.Tests.ps1'
            $bare.Result | Should -Be ''
            $bare.Seconds | Should -Be 0
            "$($bare.Passed) $($bare.Failed) $($bare.Skipped) $($bare.ErrorCount)" | Should -Be '0 0 0 0'
            (ConvertTo-ContainerEntry -Container (New-FakeContainer -ErrorRecord @($null))).ErrorCount | Should -Be 0
        }
    }

    Context 'the failure lines' {
        It 'names tests, then blocks, then containers, each with its first error' {
            $run = New-FakeRun -Result 'Failed' -FailedTest @(New-FakeFailure -Path 'Block.one' -Message 'Expected 2, but got 1.') `
                -FailedBlock @(New-FakeFailure -Path 'Block' -Message 'AfterAll failed') `
                -FailedContainer @(New-FakeFailure -Path 'C:\suite\tests\bad.Tests.ps1' -Message 'Missing closing brace' -Container)
            $lines = @(Get-ShardFailureLine -Run $run)
            $lines | Should -Be @('test: Block.one -- Expected 2, but got 1.', 'block: Block -- AfterAll failed', 'container: C:\suite\tests\bad.Tests.ps1 -- Missing closing brace')
        }

        It 'still names a failure that has no error record, and returns nothing for a run with no failure' {
            @(Get-ShardFailureLine -Run (New-FakeRun -FailedTest @(New-FakeFailure -Path 'Block.bare'))) | Should -Be @('test: Block.bare -- ')
            @(Get-ShardFailureLine -Run (New-FakeRun)).Count | Should -Be 0
            @(Get-ShardFailureLine -Run ([pscustomobject]@{ Result = 'Passed' })).Count | Should -Be 0
        }

        It 'stops at 40 lines' {
            $many = @(1..60 | ForEach-Object { New-FakeFailure -Path "Block.test$_" -Message 'boom' })
            $lines = @(Get-ShardFailureLine -Run (New-FakeRun -FailedTest $many))
            $lines.Count | Should -Be 40
            $lines[39] | Should -Be 'test: Block.test40 -- boom'
        }
    }

    Context 'the result file' {
        It 'writes what the runner reads back, and what the runner judges from it' {
            $path = Join-Path $TestDrive ('shard-2-' + [guid]::NewGuid().ToString('N') + '.json')
            $containers = @(
                (New-FakeContainer -Path 'C:\suite\tests\ok.Tests.ps1' -DurationSeconds 3.5 -Passed 3),
                (New-FakeContainer -Path 'C:\suite\tests\parse.Tests.ps1' -Result 'Failed' -Passed 0 -ErrorRecord @(New-FakeErrorRecord -Message 'Missing closing brace')),
                (New-FakeContainer -Path 'C:\suite\tests\late.Tests.ps1' -Result 'Passed' -Passed 2 -ErrorRecord @(New-FakeErrorRecord -Message 'late throw')))
            $run = New-FakeRun -Result 'Failed' -Passed 5 -Failed 1 -Skipped 2 -NotRun 3 -Inconclusive 4 -FailedBlocksCount 1 -FailedContainersCount 2 -DurationSeconds 12.5 -Container $containers `
                -FailedTest @(New-FakeFailure -Path 'ok.one' -Message 'Expected 1') -Version '4.5.6' -PSVersion '7.4.1'
            Write-ShardResult -Job ([pscustomobject]@{ Shard = 2; ResultPath = $path; PesterVersion = '4.5.6' }) -Run $run -PesterModule @(New-FakePesterModule -Version '4.5.6' -Path 'C:\modules\Pester\4.5.6')

            $bytes = [System.IO.File]::ReadAllBytes($path)
            ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) | Should -BeFalse -Because 'no byte order mark'
            $raw = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
            "$($raw.Shard) $($raw.FailedBlocks) $($raw.FailedContainers)" | Should -Be '2 1 2'
            "$($raw.PesterRequested) $($raw.Pester) $($raw.PowerShell)" | Should -Be '4.5.6 4.5.6 7.4.1' -Because 'the version the job asked for, the one the run object names, and the PowerShell it ran on'
            @($raw.PesterModules).Count | Should -Be 1
            "$($raw.PesterModules[0].Version) $($raw.PesterModules[0].Path)" | Should -Be '4.5.6 C:\modules\Pester\4.5.6'
            $raw.Seconds | Should -Be 12.5

            $read = Read-ShardResult -ResultPath $path
            $read.Problem | Should -Be ''
            "$($read.Result.Result) $($read.Result.Passed) $($read.Result.Failed) $($read.Result.Skipped) $($read.Result.NotRun) $($read.Result.Inconclusive) $($read.Result.Total) $($read.Result.Containers.Count)" | Should -Be 'Failed 5 1 2 3 4 15 3'
            $read.Result.Failures | Should -Be 'test: ok.one -- Expected 1'
            $judged = @(Get-ShardFailure -Shard ([pscustomobject]@{ Shard = 2; TimedOut = $false; ExitCode = 0; Result = $read.Result; Problem = ''; ResultPath = $path }) -TestRoot 'C:\suite\tests' -TimeoutSeconds 60 -PesterVersion '4.5.6')
            Get-CheckList $judged | Should -Be 'PesterVerdict,ContainerNotPassed,ContainerNotPassed,TestsFailed,TestsNotRun'
            $judged[1].Message | Should -BeLike '*parse.Tests.ps1 did not pass (result Failed; 1 error record(s), the first: Missing closing brace)*'
            $judged[2].Message | Should -BeLike '*late.Tests.ps1 did not pass (result Passed; 1 error record(s), the first: late throw)*'
            $judged[4].Message | Should -BeLike '*7 test(s) have no result (NotRun=3, Inconclusive=4)*'
        }

        It 'writes a run with no container and no duration as an empty, readable result' {
            $path = Join-Path $TestDrive ('shard-3-' + [guid]::NewGuid().ToString('N') + '.json')
            $run = [pscustomobject]@{
                Result = 'Passed'; PassedCount = 0; FailedCount = 0; SkippedCount = 0; NotRunCount = 0; InconclusiveCount = 0; TotalCount = 0
                FailedBlocksCount = 0; FailedContainersCount = 0; Containers = $null
            }
            Write-ShardResult -Job ([pscustomobject]@{ Shard = 3; ResultPath = $path }) -Run $run
            $read = Read-ShardResult -ResultPath $path
            $read.Problem | Should -Be ''
            $read.Result.Containers.Count | Should -Be 0
            @($read.Result.Failures).Count | Should -Be 0
        }

        It 'records the Pester modules of this process when none are handed in, and a blank version for a run object without one' {
            $path = Join-Path $TestDrive ('shard-4-' + [guid]::NewGuid().ToString('N') + '.json')
            $run = [pscustomobject]@{
                Result = 'Passed'; PassedCount = 0; FailedCount = 0; SkippedCount = 0; NotRunCount = 0; InconclusiveCount = 0; TotalCount = 0
                FailedBlocksCount = 0; FailedContainersCount = 0; Containers = $null
            }
            Write-ShardResult -Job ([pscustomobject]@{ Shard = 4; ResultPath = $path; PesterVersion = $script:engineVersion }) -Run $run
            $read = Read-ShardResult -ResultPath $path

            @($read.Result.PesterModules).Count | Should -Be 1 -Because 'this process holds the one Pester that runs this file'
            $read.Result.PesterModules[0].Version | Should -Be $script:engineVersion
            Test-Path -LiteralPath (Join-Path $read.Result.PesterModules[0].Path 'Pester.psd1') | Should -BeTrue -Because 'the path is the module folder that loaded'
            $read.Result.Pester | Should -Be '' -Because 'this run object carries no Version'
            $judged = @(Get-ShardFailure -Shard ([pscustomobject]@{ Shard = 4; TimedOut = $false; ExitCode = 0; Result = $read.Result; Problem = ''; ResultPath = $path }) -TestRoot 'C:\suite\tests' -TimeoutSeconds 60 -PesterVersion $script:engineVersion)
            Get-CheckList $judged | Should -Be 'PesterEngine'
        }
    }

    Context 'the Pester configuration' {
        It 'asks for the shard files, a result object that is returned rather than an exit, plain text and an NUnit file' {
            $job = [pscustomobject]@{ Files = @('C:\suite\tests\a.Tests.ps1', 'C:\suite\tests\b.Tests.ps1'); XmlPath = 'C:\suite\out\shard-1.xml' }
            $configuration = Get-ShardConfiguration -Job $job
            (@($configuration.Run.Path.Value) -join '|') | Should -Be 'C:\suite\tests\a.Tests.ps1|C:\suite\tests\b.Tests.ps1'
            $configuration.Run.PassThru.Value | Should -BeTrue -Because 'the worker reads the result object'
            $configuration.Run.Exit.Value | Should -BeFalse -Because 'an exit inside Invoke-Pester would end the worker before it wrote its result'
            $configuration.Output.Verbosity.Value | Should -Be 'Detailed'
            $configuration.Output.RenderMode.Value | Should -Be 'Plaintext'
            $configuration.TestResult.Enabled.Value | Should -BeTrue
            $configuration.TestResult.OutputPath.Value | Should -Be 'C:\suite\out\shard-1.xml'
            $configuration.TestResult.OutputFormat.Value | Should -Be 'NUnitXml'
        }
    }

    Context 'the pinned modules' {
        BeforeAll {
            $script:pinSavedPath = $env:PSModulePath
            $script:pinRoot = Join-Path $TestDrive 'pin-modules'
            New-FakePinModule -Root $script:pinRoot -Name 'LoaSuiteFakePinA' -Version '1.2.3'
            New-FakePinModule -Root $script:pinRoot -Name 'LoaSuiteFakePinA' -Version '1.9.0'
            New-FakePinModule -Root $script:pinRoot -Name 'LoaSuiteFakePinB' -Version '2.0.0'
            # Listed in the jobs that must be refused: still unloaded afterwards shows the refusal came before any import.
            New-FakePinModule -Root $script:pinRoot -Name 'LoaSuiteFakePinC' -Version '3.0.0'
            $env:PSModulePath = $script:pinRoot + [System.IO.Path]::PathSeparator + $env:PSModulePath
        }
        AfterAll {
            $env:PSModulePath = $script:pinSavedPath
            Remove-Module -Name LoaSuiteFakePinA, LoaSuiteFakePinB, LoaSuiteFakePinC -Force -ErrorAction SilentlyContinue
        }

        It 'imports the engine the job names and each pinned module at its exact version (not the newest), globally, and loads no second Pester' {
            # The job names the engine running this file, the one version this process may import.
            $job = [pscustomobject]@{ PesterVersion = $script:engineVersion; PinnedModules = @([pscustomobject]@{ Name = 'LoaSuiteFakePinA'; Version = '1.2.3' }, [pscustomobject]@{ Name = 'LoaSuiteFakePinB'; Version = '2.0.0' }) }
            Import-ShardModule -Job $job

            (Get-Module -Name LoaSuiteFakePinA).Version.ToString() | Should -Be '1.2.3'
            (Get-Module -Name LoaSuiteFakePinB).Version.ToString() | Should -Be '2.0.0'
            @(Get-Module -Name Pester).Count | Should -Be 1
            (Get-Module -Name Pester).Version.ToString() | Should -Be $script:engineVersion
            & { Get-LoaSuiteFakePinA } | Should -Be 'pinned-1.2.3' -Because 'the pinned commands are visible outside the module that imported them'
        }

        It 'throws for a pinned module that is missing or only available at another version' {
            { Import-ShardModule -Job ([pscustomobject]@{ PesterVersion = $script:engineVersion; PinnedModules = @([pscustomobject]@{ Name = 'LoaSuiteFakeNoSuchModule'; Version = '1.0.0' }) }) } | Should -Throw '*LoaSuiteFakeNoSuchModule*'
            { Import-ShardModule -Job ([pscustomobject]@{ PesterVersion = $script:engineVersion; PinnedModules = @([pscustomobject]@{ Name = 'LoaSuiteFakePinA'; Version = '9.9.9' }) }) } | Should -Throw '*LoaSuiteFakePinA*9.9.9*'
        }

        It 'accepts a job that pins nothing' {
            { Import-ShardModule -Job ([pscustomobject]@{ Shard = 1; PesterVersion = $script:engineVersion }) } | Should -Not -Throw
            { Import-ShardModule -Job ([pscustomobject]@{ PesterVersion = $script:engineVersion; PinnedModules = @() }) } | Should -Not -Throw
        }

        It 'refuses a job that names no engine, before it imports anything' {
            $pinC = [pscustomobject]@{ Name = 'LoaSuiteFakePinC'; Version = '3.0.0' }
            { Import-ShardModule -Job ([pscustomobject]@{ Shard = 1; PinnedModules = @($pinC) }) } | Should -Throw '*names no Pester version*'
            { Import-ShardModule -Job ([pscustomobject]@{ PesterVersion = ''; PinnedModules = @($pinC) }) } | Should -Throw '*names no Pester version*'
            Get-Module -Name LoaSuiteFakePinC | Should -BeNullOrEmpty
        }

        It 'refuses a job that pins Pester among its modules, in any letter case, before it imports anything' {
            foreach ($name in 'Pester', 'pester') {
                $job = [pscustomobject]@{ PesterVersion = $script:engineVersion; PinnedModules = @([pscustomobject]@{ Name = 'LoaSuiteFakePinC'; Version = '3.0.0' }, [pscustomobject]@{ Name = $name; Version = $script:engineVersion }) }
                { Import-ShardModule -Job $job } | Should -Throw "*pins Pester $($script:engineVersion) among its modules*" -Because $name
            }
            Get-Module -Name LoaSuiteFakePinC | Should -BeNullOrEmpty
        }

        It 'refuses another engine while one is loaded in this process, and leaves the running one alone' {
            { Import-ShardModule -Job ([pscustomobject]@{ PesterVersion = '4.5.6'; PinnedModules = @([pscustomobject]@{ Name = 'LoaSuiteFakePinC'; Version = '3.0.0' }) }) } |
                Should -Throw "*Pester $($script:engineVersion) is already loaded in this process, so Pester 4.5.6 cannot be imported here*"
            @(Get-Module -Name Pester).Count | Should -Be 1
            (Get-Module -Name Pester).Version.ToString() | Should -Be $script:engineVersion
            Get-Module -Name LoaSuiteFakePinC | Should -BeNullOrEmpty
        }
    }
}

Describe 'LoaSuite registry key -- made before the shards race for it' {
    It 'creates the key, also where its parents are missing' {
        $hive = New-TestHive
        Initialize-PesterRegistryKey -SubKey "$hive\new\Pester"
        Test-Path -LiteralPath "HKCU:\$hive\new\Pester" | Should -BeTrue
    }
    It 'leaves a key that is there as it is, with everything in it' {
        $hive = New-TestHive
        $inside = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey("$hive\Pester\another-run")
        try { $inside.SetValue('kept', 'by another run') } finally { $inside.Dispose() }
        Initialize-PesterRegistryKey -SubKey "$hive\Pester"
        Initialize-PesterRegistryKey -SubKey "$hive\Pester"
        (Get-ItemProperty -LiteralPath "HKCU:\$hive\Pester\another-run").kept | Should -Be 'by another run'
    }
    It 'says which key could not be created, and why' {
        $hive = New-TestHive -Volatile
        { Initialize-PesterRegistryKey -SubKey "$hive\Pester" } | Should -Throw "*HKEY_CURRENT_USER\$hive\Pester could not be created (?*). Pester needs it*"
    }
}

Describe 'LoaSuite run files and report' {
    It 'ConvertTo-PinList: reads Name=Version, splits a comma-joined list, and trims' {
        $pins = @(ConvertTo-PinList -Spec 'ImportExcel=7.8.10', ' Microsoft.Graph.Authentication=2.36.1 , PSScriptAnalyzer=1.25.0')
        (@($pins | ForEach-Object { "$($_.Name)@$($_.Version)" }) -join '|') | Should -Be 'ImportExcel@7.8.10|Microsoft.Graph.Authentication@2.36.1|PSScriptAnalyzer@1.25.0'
        @(ConvertTo-PinList).Count | Should -Be 0
        @(ConvertTo-PinList -Spec @()).Count | Should -Be 0
        @(ConvertTo-PinList -Spec '', ' ').Count | Should -Be 0
    }

    It 'ConvertTo-PinList: refuses anything that is not Name=Version, and quotes it' {
        foreach ($bad in 'ImportExcel', 'ImportExcel=', '=7.8.10', 'ImportExcel=7', 'ImportExcel=7.8.10.1.2', 'ImportExcel=latest', 'Import Excel=7.8.10', 'ImportExcel = 7.8.10') {
            { ConvertTo-PinList -Spec $bad } | Should -Throw "*Name=Version*'$bad'*" -Because $bad
        }
    }

    It 'ConvertTo-PinList: refuses a Pester pin in any letter case, alone or inside a comma-joined list, and points to -PesterVersion' {
        foreach ($spec in 'Pester=5.7.1', 'pester=6.2.0', 'ImportExcel=7.8.10,PESTER=6.2.0') {
            { ConvertTo-PinList -Spec $spec } | Should -Throw '*-PinnedModule cannot name Pester*chosen with -PesterVersion*' -Because $spec
        }
        @(ConvertTo-PinList -Spec 'PesterHelpers=1.0.0').Count | Should -Be 1 -Because 'only the module named Pester is refused'
    }

    It 'ConvertTo-PesterVersion: takes a release version of three numbers, trimmed and normalised, and refuses every other form' {
        ConvertTo-PesterVersion '5.7.1' | Should -BeExactly '5.7.1'
        ConvertTo-PesterVersion ' 6.2.0 ' | Should -BeExactly '6.2.0'
        # The import and the preflight read a leading zero away, the judge compares the text the run reports: normalised.
        ConvertTo-PesterVersion '05.7.1' | Should -BeExactly '5.7.1'
        ConvertTo-PesterVersion '6.02.000' | Should -BeExactly '6.2.0'
        foreach ($bad in '', ' ', '6', '6.2', '6.2.0.1', '6.2.0-rc1', 'v6.2.0', 'latest', '6.x.0', '99999999999.0.0') {
            { ConvertTo-PesterVersion $bad } | Should -Throw "*release version of three numbers*'$bad'*" -Because "'$bad'"
        }
        { ConvertTo-PesterVersion $null } | Should -Throw '*release version of three numbers*'
    }

    It 'Get-PesterHostRequirement: PowerShell 7.4 for Pester 6 and later, the runner''s own 7.2 below that' {
        foreach ($case in @(@('5.7.1', '7.2.0'), @('5.9.1', '7.2.0'), @('6.0.0', '7.4.0'), @('6.2.0', '7.4.0'), @('7.0.0', '7.4.0'))) {
            (Get-PesterHostRequirement -PesterVersion $case[0]).ToString() | Should -Be $case[1] -Because $case[0]
        }
    }

    It 'Assert-PesterEngine: refuses a host below the engine''s PowerShell, naming both versions, and accepts the lowest one it runs on' {
        $available = @(New-FakePesterModule -Version '6.2.0')
        { Assert-PesterEngine -PesterVersion '6.2.0' -HostVersion '7.3.9' -Available $available } | Should -Throw '*Pester 6.2.0 needs PowerShell 7.4.0 or later, and this is PowerShell 7.3.9*'
        Assert-PesterEngine -PesterVersion '6.2.0' -HostVersion '7.4.0' -Available $available | Should -Be 'C:\modules\Pester\6.2.0' -Because '7.4.0 itself is supported'
        Assert-PesterEngine -PesterVersion '5.7.1' -HostVersion '7.2.0' -Available @(New-FakePesterModule -Version '5.7.1') | Should -Be 'C:\modules\Pester\5.7.1'
    }

    It 'Assert-PesterEngine: returns the folder of exactly the requested version, never a newer one beside it' {
        $available = @((New-FakePesterModule -Version '6.2.0'), (New-FakePesterModule -Version '6.1.0'), (New-FakePesterModule -Version '5.7.1'))
        Assert-PesterEngine -PesterVersion '6.1.0' -HostVersion '7.6.4' -Available $available | Should -Be 'C:\modules\Pester\6.1.0'
        Assert-PesterEngine -PesterVersion '5.7.1' -HostVersion '7.6.4' -Available $available | Should -Be 'C:\modules\Pester\5.7.1'
    }

    It 'Assert-PesterEngine: refuses an engine that is not installed, and lists what is, highest first and once each' {
        $available = @((New-FakePesterModule -Version '5.7.1' -Path 'C:\a\5.7.1'), (New-FakePesterModule -Version '5.7.1' -Path 'C:\b\5.7.1'), (New-FakePesterModule -Version '3.4.0'), (New-FakePesterModule -Version '10.0.0'))
        { Assert-PesterEngine -PesterVersion '6.2.0' -HostVersion '7.6.4' -Available $available } | Should -Throw '*Pester 6.2.0 is not installed*Installed: 10.0.0, 5.7.1, 3.4.0.*'
        { Assert-PesterEngine -PesterVersion '6.2.0' -HostVersion '7.6.4' -Available @() } | Should -Throw '*Installed: none.*'
    }

    It 'Assert-PesterEngine: refuses a version that is on the module path as a prerelease, alone or beside the release, and names the label' {
        $alone = @(New-FakePesterModule -Version '6.0.0' -Prerelease 'rc1')
        $beside = @((New-FakePesterModule -Version '6.0.0' -Path 'C:\a\6.0.0' -Prerelease ''), (New-FakePesterModule -Version '6.0.0' -Path 'C:\b\6.0.0' -Prerelease 'rc1'))
        { Assert-PesterEngine -PesterVersion '6.0.0' -HostVersion '7.6.4' -Available $alone } | Should -Throw '*Pester 6.0.0 is on the module path as the prerelease 6.0.0-rc1*'
        { Assert-PesterEngine -PesterVersion '6.0.0' -HostVersion '7.6.4' -Available $beside } | Should -Throw '*as the prerelease 6.0.0-rc1*' -Because 'which of the two a shard would load depends on the path'
        Assert-PesterEngine -PesterVersion '6.0.0' -HostVersion '7.6.4' -Available @(New-FakePesterModule -Version '6.0.0' -Prerelease '') | Should -Be 'C:\modules\Pester\6.0.0' -Because 'a release carries an empty label'
        Assert-PesterEngine -PesterVersion '6.2.0' -HostVersion '7.6.4' -Available @((New-FakePesterModule -Version '6.0.0' -Prerelease 'rc1'), (New-FakePesterModule -Version '6.2.0')) | Should -Be 'C:\modules\Pester\6.2.0' -Because 'a prerelease of another version does not matter'
        Assert-PesterEngine -PesterVersion $script:engineVersion -HostVersion '7.6.4' -Available @(Get-Module -ListAvailable -Name Pester) | Should -Not -BeNullOrEmpty -Because 'the installed engine, read from its real manifest, is a release'
    }

    It 'Get-SuiteSourceReceipt: outside a git work tree, no commit and a note that says so' {
        $outside = Join-Path $TestDrive ('no-repo-' + [guid]::NewGuid().ToString('N'))
        [void](New-Item -ItemType Directory -Path $outside -Force)
        $receipt = Get-SuiteSourceReceipt -Directory $outside
        "[$($receipt.Commit)] [$($receipt.TrackedChangesSha256)] $($receipt.UntrackedFiles)" | Should -Be '[] [] 0'
        $receipt.Note | Should -Be 'git found no work tree it could read here'
    }

    It 'Get-SuiteSourceReceipt: with $PSNativeCommandUseErrorActionPreference turned on, a git call that fails still gives a note, not a throw, and the test puts the setting back' {
        $outside = Join-Path $TestDrive ('no-repo-' + [guid]::NewGuid().ToString('N'))
        [void](New-Item -ItemType Directory -Path $outside -Force)
        # The VALUE, not the variable: Get-Variable returns the live variable, whose .Value follows the assignment below, so a
        # restore from it would leave the setting on for every later test file of the shard.
        $hadSetting = $null -ne (Get-Variable -Name PSNativeCommandUseErrorActionPreference -Scope Global -ErrorAction SilentlyContinue)
        $settingBefore = if ($hadSetting) { $global:PSNativeCommandUseErrorActionPreference } else { $null }
        try {
            $global:PSNativeCommandUseErrorActionPreference = $true
            # CONTROL: the setting is live in this host, so the same failing call throws where nothing turns it off. Through
            # Invoke-FixtureGit, so that a GIT_DIR inherited from a git hook cannot make the call succeed.
            { $ErrorActionPreference = 'Stop'; Invoke-FixtureGit -Argument '-C', $outside, 'rev-parse', '--show-toplevel' 2>$null } | Should -Throw
            $receipt = Get-SuiteSourceReceipt -Directory $outside
        } finally {
            if ($hadSetting) { $global:PSNativeCommandUseErrorActionPreference = $settingBefore }
            else { Remove-Variable -Name PSNativeCommandUseErrorActionPreference -Scope Global -ErrorAction SilentlyContinue }
        }
        ($null -ne (Get-Variable -Name PSNativeCommandUseErrorActionPreference -Scope Global -ErrorAction SilentlyContinue)) | Should -Be $hadSetting -Because 'the setting exists after the test exactly when it existed before'
        if ($hadSetting) { $global:PSNativeCommandUseErrorActionPreference | Should -Be $settingBefore -Because 'the test puts the setting back as it found it' }
        $receipt.Note | Should -Be 'git found no work tree it could read here'
    }

    It 'Get-SuiteSourceReceipt: an inherited GIT_DIR, GIT_WORK_TREE and GIT_INDEX_FILE neither redirect it nor are left changed, and the fixtures stay out of that repository too' {
        $decoy = Join-Path $TestDrive ('decoy-' + [guid]::NewGuid().ToString('N'))
        $decoyHead = New-FixtureRepository -Root $decoy -Content 'decoy'
        $decoyGit = Join-Path $decoy '.git'
        $decoyFiles = { (@('config', 'index', 'HEAD') | ForEach-Object { (Get-FileHash -LiteralPath (Join-Path $decoyGit $_) -Algorithm SHA256).Hash }) -join ' ' }
        $decoyBefore = & $decoyFiles
        $inherited = @{ GIT_DIR = $decoyGit; GIT_WORK_TREE = $decoy; GIT_INDEX_FILE = (Join-Path $decoyGit 'index') }
        $saved = @{}
        foreach ($name in @($inherited.Keys)) {
            $item = Get-Item -LiteralPath "Env:$name" -ErrorAction SilentlyContinue
            $saved[$name] = if ($null -ne $item) { $item.Value } else { $null }
        }
        try {
            # As a git hook would hand them over: everything below runs with the variables pointing at the decoy.
            foreach ($name in @($inherited.Keys)) { Set-Item -LiteralPath "Env:$name" -Value $inherited[$name] }
            $repo = Join-Path $TestDrive ('repo-' + [guid]::NewGuid().ToString('N'))
            $head = New-FixtureRepository -Root $repo
            $receipt = Get-SuiteSourceReceipt -Directory (Join-Path $repo 'tests')
            $after = @{}
            foreach ($name in @($inherited.Keys)) { $after[$name] = [System.Environment]::GetEnvironmentVariable($name) }
        } finally {
            foreach ($name in @($inherited.Keys)) {
                if ($null -ne $saved[$name]) { Set-Item -LiteralPath "Env:$name" -Value $saved[$name] } else { Remove-Item -LiteralPath "Env:$name" -ErrorAction SilentlyContinue }
            }
        }
        $head | Should -Not -Be $decoyHead -Because 'the two fixtures hold different content'
        $receipt.Commit | Should -Be $head -Because 'the receipt reads the tree it was asked about, not the one GIT_DIR names'
        $receipt.Note | Should -Be ''
        foreach ($name in @($inherited.Keys)) { $after[$name] | Should -Be $inherited[$name] -Because "$name is put back as it was" }
        ([string](Invoke-FixtureGit -Argument '-C', $decoy, 'rev-parse', 'HEAD')).Trim() | Should -Be $decoyHead -Because 'nothing was committed to the decoy'
        & $decoyFiles | Should -Be $decoyBefore -Because 'its config, index and HEAD are as they were'
    }

    It 'Get-SuiteSourceReceipt: a git variable that was unset stays unset, and one that was set comes back on the early return too' {
        # The two ways the restore can go wrong without the decoy test above seeing it: an unset variable put back as an
        # empty one (git then fails on an empty GIT_DIR), and a set one left removed when the function returns early.
        $names = @('GIT_DIR', 'GIT_WORK_TREE', 'GIT_INDEX_FILE')
        $outside = Join-Path $TestDrive ('no-repo-' + [guid]::NewGuid().ToString('N'))
        [void](New-Item -ItemType Directory -Path $outside -Force)
        $repo = Join-Path $TestDrive ('repo-' + [guid]::NewGuid().ToString('N'))
        $head = New-FixtureRepository -Root $repo
        $saved = @{}
        foreach ($name in $names) {
            $item = Get-Item -LiteralPath "Env:$name" -ErrorAction SilentlyContinue
            $saved[$name] = if ($null -ne $item) { $item.Value } else { $null }
        }
        $state = { param([string[]]$Of) foreach ($name in $Of) { if (Test-Path -LiteralPath "Env:$name") { "$name=[$((Get-Item -LiteralPath "Env:$name").Value)]" } else { "$name unset" } } }
        try {
            foreach ($name in $names) { Remove-Item -LiteralPath "Env:$name" -ErrorAction SilentlyContinue }
            $unsetReceipt = Get-SuiteSourceReceipt -Directory (Join-Path $repo 'tests')
            $afterUnset = @(& $state $names)
            $set = @{ GIT_DIR = (Join-Path $outside 'not-a-repo.git'); GIT_WORK_TREE = $outside; GIT_INDEX_FILE = (Join-Path $outside 'not-an-index') }
            foreach ($name in $names) { Set-Item -LiteralPath "Env:$name" -Value $set[$name] }
            $earlyReceipt = Get-SuiteSourceReceipt -Directory $outside
            $afterEarly = @(& $state $names)
        } finally {
            foreach ($name in $names) {
                if ($null -ne $saved[$name]) { Set-Item -LiteralPath "Env:$name" -Value $saved[$name] } else { Remove-Item -LiteralPath "Env:$name" -ErrorAction SilentlyContinue }
            }
        }
        $unsetReceipt.Commit | Should -Be $head -Because 'the premise: the full path ran, to the final return'
        ($afterUnset -join '; ') | Should -Be 'GIT_DIR unset; GIT_WORK_TREE unset; GIT_INDEX_FILE unset' -Because 'an unset variable is not put back as an empty one'
        $earlyReceipt.Note | Should -Be 'git found no work tree it could read here' -Because 'the premise: the function returned early'
        ($afterEarly -join '; ') | Should -Be (@($names | ForEach-Object { "$_=[$($set[$_])]" }) -join '; ') -Because 'each set variable is back after the early return'
    }

    It 'Get-SuiteSourceReceipt: in a git work tree, the commit, a hash of the tracked changes that follows them, and the untracked files, from any folder of the tree' {
        $repo = Join-Path $TestDrive ('repo-' + [guid]::NewGuid().ToString('N'))
        $sub = Join-Path $repo 'tests'
        $head = New-FixtureRepository -Root $repo

        $clean = Get-SuiteSourceReceipt -Directory $sub
        "$($clean.Commit) [$($clean.TrackedChangesSha256)] $($clean.UntrackedFiles) [$($clean.Note)]" | Should -Be "$head [] 0 []"

        [System.IO.File]::WriteAllText((Join-Path $sub 'a.Tests.ps1'), "two`n", $script:utf8NoBom)
        [System.IO.File]::WriteAllText((Join-Path $repo 'ignored.txt'), 'x', $script:utf8NoBom)
        $changed = Get-SuiteSourceReceipt -Directory $sub
        $changed.Commit | Should -Be $head
        $changed.TrackedChangesSha256 | Should -Match '^[0-9A-F]{64}$'
        $changed.UntrackedFiles | Should -Be 0 -Because 'an ignored file is not counted'
        (Get-SuiteSourceReceipt -Directory $repo).TrackedChangesSha256 | Should -Be $changed.TrackedChangesSha256 -Because 'the same tree gives the same hash, whichever folder of it is asked'

        [System.IO.File]::WriteAllText((Join-Path $sub 'a.Tests.ps1'), "three`n", $script:utf8NoBom)
        [System.IO.File]::WriteAllText((Join-Path $repo 'new.txt'), 'x', $script:utf8NoBom)
        $again = Get-SuiteSourceReceipt -Directory $sub
        $again.TrackedChangesSha256 | Should -Not -Be $changed.TrackedChangesSha256 -Because 'another change is another hash'
        $again.UntrackedFiles | Should -Be 1 -Because 'an untracked file outside the folder asked is counted too: the whole tree ran'
    }

    It 'Format-SuiteReceipt: one line with the engine, where it was found, the PowerShell and the source' {
        $base = [ordered]@{ PesterRequested = '6.2.0'; PesterPath = 'C:\modules\Pester\6.2.0'; PowerShell = '7.6.4'; Commit = ''; TrackedChangesSha256 = ''; UntrackedFiles = 0; SourceNote = 'git found no work tree it could read here' }
        Format-SuiteReceipt -Receipt $base | Should -BeExactly 'Engine: Pester 6.2.0 (C:\modules\Pester\6.2.0) on PowerShell 7.6.4; source: no commit (git found no work tree it could read here)'
        $base.Commit = 'abc123'
        Format-SuiteReceipt -Receipt $base | Should -BeExactly 'Engine: Pester 6.2.0 (C:\modules\Pester\6.2.0) on PowerShell 7.6.4; source: commit abc123'
        $base.TrackedChangesSha256 = 'F00D'
        $base.UntrackedFiles = 2
        Format-SuiteReceipt -Receipt $base | Should -BeExactly 'Engine: Pester 6.2.0 (C:\modules\Pester\6.2.0) on PowerShell 7.6.4; source: commit abc123 with tracked changes (sha256 F00D) and 2 untracked file(s)'
    }

    It 'Assert-SuiteRequest: refuses -UpdateTimings together with -PlanOnly, and nothing else' {
        { Assert-SuiteRequest -UpdateTimings -PlanOnly } | Should -Throw '*cannot be combined with -PlanOnly*'
        { Assert-SuiteRequest -UpdateTimings } | Should -Not -Throw
        { Assert-SuiteRequest -PlanOnly } | Should -Not -Throw
        { Assert-SuiteRequest } | Should -Not -Throw
    }

    It 'Clear-SuiteOutput: deletes the runner''s own files of an earlier run and nothing else' {
        $folder = Join-Path $TestDrive ('clear-' + [guid]::NewGuid().ToString('N'))
        [void](New-Item -ItemType Directory -Path $folder -Force)
        $mine = 'shard-1.json', 'shard-12.xml', 'shard-3.log', 'shard-3.err.log', 'shard-3.pid', 'shard-3.job.json', 'suite-plan.json', 'suite-result.json'
        $others = 'shard-notes.txt', 'shard-1.json.bak', 'notes.json', 'shard-x.json', 'my-suite-result.json'
        foreach ($name in ($mine + $others)) { [System.IO.File]::WriteAllText((Join-Path $folder $name), 'x', $script:utf8NoBom) }
        Clear-SuiteOutput -Directory $folder

        (@(Get-ChildItem -LiteralPath $folder -File | ForEach-Object { $_.Name } | Sort-Object)) -join '|' | Should -Be ((@($others) | Sort-Object) -join '|')
    }

    It 'Get-SuitePlanDocument: records the split, the figures to one decimal, and where each figure came from' {
        $files = New-PlanFile -Name 'a.Tests.ps1', 'b.Tests.ps1', 'c.Tests.ps1' -Bytes 100, 100, 2048
        $timing = New-PlanTiming -Seconds @{ 'a.Tests.ps1' = 10.26; 'b.Tests.ps1' = 4 } -PerKilobyte 0.5 -Minimum 1
        $document = Get-SuitePlanDocument -Plan @(Get-SuitePlan -File $files -Timing $timing -ShardCount 2) -TimingsFile 'C:\suite\timings.psd1'

        "$($document.Shards) $($document.Files) $($document.TimingsPath)" | Should -Be '2 3 C:\suite\timings.psd1'
        $document.Plan[0].Shard | Should -Be 1
        $document.Plan[0].EstimatedSeconds | Should -Be 10.3
        $document.Plan[0].Files[0].File | Should -Be 'a.Tests.ps1'
        $document.Plan[0].Files[0].Seconds | Should -Be 10.3
        $document.Plan[0].Files[0].Source | Should -Be 'timings'
        $document.Plan[1].Files[1].File | Should -Be 'c.Tests.ps1'
        $document.Plan[1].Files[1].Source | Should -Be 'size'
        $document.Plan[1].EstimatedSeconds | Should -Be 5
    }

    It 'Get-SuiteResultDocument: says PASS only without a failure, and carries the totals, the shards and the failures' {
        $result = New-ParsedResult -Passed 4 -Inconclusive 2
        $shards = @(
            [pscustomobject]@{ Shard = 1; Plan = [pscustomobject]@{ Files = @(1, 2) }; Seconds = 3.04; ExitCode = 0; TimedOut = $false; Result = $result },
            [pscustomobject]@{ Shard = 2; Plan = [pscustomobject]@{ Files = @(3) }; Seconds = 1.5; ExitCode = 7; TimedOut = $false; Result = $null })
        $total = Get-SuiteTotal -Shard $shards
        $receipt = [ordered]@{ PesterRequested = '4.5.6'; PesterPath = 'C:\modules\Pester\4.5.6'; PowerShell = '7.6.4'; Commit = 'abc123' }
        $pass = Get-SuiteResultDocument -Total $total -Shard $shards -Failure @() -WallSeconds 12.34 -FileCount 3 -Receipt $receipt
        $failure = [pscustomobject]@{ Check = 'ShardExit'; Shard = 2; Message = 'shard 2 exited with code 7' }
        $fail = Get-SuiteResultDocument -Total $total -Shard $shards -Failure @($failure) -WallSeconds 12.34 -FileCount 3 -Receipt $receipt

        $pass.Verdict | Should -Be 'PASS'
        $fail.Verdict | Should -Be 'FAIL'
        "$($fail.Passed) $($fail.Failed) $($fail.Inconclusive) $($fail.Total) $($fail.Containers) $($fail.Files) $($fail.Shards)" | Should -Be '4 0 2 6 1 3 2'
        $fail.Seconds | Should -Be 12.3
        "$($fail.Receipt.PesterRequested) $($fail.Receipt.PesterPath) $($fail.Receipt.Commit)" | Should -Be '4.5.6 C:\modules\Pester\4.5.6 abc123'
        "$($fail.ShardResults[0].Shard) $($fail.ShardResults[0].Files) $($fail.ShardResults[0].ExitCode) $($fail.ShardResults[0].HasResult)" | Should -Be '1 2 0 True'
        "$($fail.ShardResults[0].Pester) $($fail.ShardResults[0].PowerShell) $(@($fail.ShardResults[0].PesterModules).Count) $($fail.ShardResults[0].PesterModules[0].Version)" | Should -Be '4.5.6 7.6.4 1 4.5.6' -Because 'each shard says which Pester ran it'
        $fail.ShardResults[0].Seconds | Should -Be 3
        "$($fail.ShardResults[1].HasResult) $($fail.ShardResults[1].ExitCode) [$($fail.ShardResults[1].Pester)] $(@($fail.ShardResults[1].PesterModules).Count)" | Should -Be 'False 7 [] 0'
        "$($fail.Failures[0].Check) $($fail.Failures[0].Shard) $($fail.Failures[0].Message)" | Should -Be 'ShardExit 2 shard 2 exited with code 7'
        @($pass.Failures).Count | Should -Be 0
    }

    It 'Passed, Failed, Skipped, NotRun and Inconclusive add up to Total in the sum, the result document and the summary line' {
        # Inconclusive tests are judged failures (TestsNotRun), so they have to be counted wherever Total counts them.
        $shards = @(
            [pscustomobject]@{ Shard = 1; Plan = [pscustomobject]@{ Files = @(1) }; Seconds = 1.0; ExitCode = 0; TimedOut = $false; Result = (New-ParsedResult -Passed 7 -Failed 1 -Skipped 2 -NotRun 3 -Inconclusive 4) },
            [pscustomobject]@{ Shard = 2; Plan = [pscustomobject]@{ Files = @(2) }; Seconds = 1.0; ExitCode = 0; TimedOut = $false; Result = (New-ParsedResult -Passed 70 -Failed 10 -Skipped 20 -NotRun 30 -Inconclusive 40) })
        $total = Get-SuiteTotal -Shard $shards
        $document = Get-SuiteResultDocument -Total $total -Shard $shards -Failure @() -WallSeconds 1 -FileCount 2 -Receipt ([ordered]@{})
        $line = Format-SuiteSummary -Total $total -ShardCount 2 -WallSeconds 1 -ShardSeconds @(1, 1)
        $fromLine = [regex]::Match($line, '^Passed=(\d+) Failed=(\d+) Skipped=(\d+) NotRun=(\d+) Inconclusive=(\d+) Total=(\d+) ')

        $fromLine.Success | Should -BeTrue -Because $line
        $parts = [pscustomobject]@{
            Sum = @($total.Passed, $total.Failed, $total.Skipped, $total.NotRun, $total.Inconclusive, $total.Total)
            Document = @($document.Passed, $document.Failed, $document.Skipped, $document.NotRun, $document.Inconclusive, $document.Total)
            Line = @($fromLine.Groups[1..6] | ForEach-Object { [int]$_.Value })
        }
        foreach ($name in 'Sum', 'Document', 'Line') {
            $figure = $parts.$name
            ($figure -join ' ') | Should -Be '77 11 22 33 44 187' -Because $name
            ($figure[0] + $figure[1] + $figure[2] + $figure[3] + $figure[4]) | Should -Be $figure[5] -Because "$name adds up"
        }
    }

    It 'Format-SuiteSummary: one line with the totals and the seconds, with a decimal point whatever the culture' {
        $total = [ordered]@{ Passed = 9; Failed = 1; Skipped = 2; NotRun = 1; Inconclusive = 3; Total = 16; Containers = 4 }
        $thread = [System.Threading.Thread]::CurrentThread
        $saved = $thread.CurrentCulture
        try {
            $thread.CurrentCulture = [System.Globalization.CultureInfo]::new('nl-BE')
            $line = Format-SuiteSummary -Total $total -ShardCount 3 -WallSeconds 12.34 -ShardSeconds @(1.5, 2, 3.54)
            $duration = Format-Duration 1.5
        } finally {
            $thread.CurrentCulture = $saved
        }
        $line | Should -Be 'Passed=9 Failed=1 Skipped=2 NotRun=1 Inconclusive=3 Total=16 Containers=4 Shards=3 Seconds=12.3 ShardSeconds=1.5,2.0,3.5'
        $duration | Should -Be '1.5'
    }
}

Describe 'LoaSuite slices -- one run spread over several machines' {
    # A hosted CI runner is too small for the whole suite, so the workflow runs it as SLICES: each job runs
    # Invoke-LoaSuite.ps1 -Slice k -SliceCount n on a machine of its own, and a last job adds the slices up
    # (-MergeFrom). Every slice job computes the same split, so the slices hold every test file exactly once;
    # the merge does not take that on trust.
    BeforeAll {
        function script:New-SliceEntry {
            # What Read-SuiteSliceResult returns for one slice's suite-result.json. Everything defaults to a clean pass.
            param(
                [int]$Number = 1, [int]$Count = 2, [string[]]$Files = @('a.Tests.ps1'), [string]$Verdict = 'PASS',
                [int]$Passed = 3, [int]$Failed = 0, [int]$Skipped = 0, [string]$Commit = 'abc123', [string]$Engine = '4.5.6',
                [double]$Seconds = 10, [int]$FailureCount = 0, [string]$Problem = ''
            )
            if ($Problem) { return [pscustomobject]@{ Source = "slice-$Number/suite-result.json"; Document = $null; Problem = $Problem } }
            [pscustomobject]@{
                Source = "slice-$Number/suite-result.json"; Problem = ''
                Document = [pscustomobject]@{
                    Verdict = $Verdict; Passed = $Passed; Failed = $Failed; Skipped = $Skipped; NotRun = 0; Inconclusive = 0
                    Total = $Passed + $Failed + $Skipped; Containers = $Files.Count; Files = $Files.Count; Seconds = $Seconds
                    Number = $Number; Count = $Count; FileKeys = @($Files); Commit = $Commit; TrackedChangesSha256 = ''
                    PesterRequested = $Engine; FailureCount = $FailureCount
                }
            }
        }
        function script:Get-MergeChecks {
            param($Merge)
            (@($Merge.Failures | ForEach-Object { $_.Check } | Sort-Object -Unique)) -join ','
        }
    }

    It 'Get-SuiteSlice: the slices are the shards of one split, so together they hold every file exactly once' {
        $files = New-PlanFile -Name 'a.Tests.ps1', 'b.Tests.ps1', 'c.Tests.ps1', 'd.Tests.ps1', 'e.Tests.ps1', 'f.Tests.ps1', 'g.Tests.ps1' -Bytes 10, 20, 30, 40, 50, 60, 70
        $timing = New-PlanTiming -Seconds @{ 'a.Tests.ps1' = 10; 'b.Tests.ps1' = 9; 'c.Tests.ps1' = 8; 'd.Tests.ps1' = 7; 'e.Tests.ps1' = 6; 'f.Tests.ps1' = 5; 'g.Tests.ps1' = 4 }
        $plan = @(Get-SuitePlan -File $files -Timing $timing -ShardCount 3)
        $seen = [System.Collections.Generic.List[string]]::new()
        foreach ($number in 1..3) {
            $slice = @(Get-SuiteSlice -File $files -Timing $timing -Slice $number -SliceCount 3)
            $keys = @($slice | ForEach-Object { $_.Key })
            ($keys -join ',') | Should -Be ((@($plan[$number - 1].Files | ForEach-Object { $_.Key })) -join ',') -Because "slice $number is shard $number of the three-way split"
            foreach ($key in $keys) { $seen.Add($key) }
            # The files come back as they were handed over (size included), so the slice can be split into shards in turn.
            (@($slice | ForEach-Object { $_.Bytes }) -join ',') | Should -Be ((@($files | Where-Object { $keys -contains $_.Key } | ForEach-Object { $_.Bytes })) -join ',')
        }
        $seen.Count | Should -Be 7
        ((@($seen | Sort-Object)) -join ',') | Should -Be 'a.Tests.ps1,b.Tests.ps1,c.Tests.ps1,d.Tests.ps1,e.Tests.ps1,f.Tests.ps1,g.Tests.ps1'
        (@(Get-SuiteSlice -File $files -Timing $timing -Slice 1 -SliceCount 1 | ForEach-Object { $_.Key }) -join ',') | Should -Be 'a.Tests.ps1,b.Tests.ps1,c.Tests.ps1,d.Tests.ps1,e.Tests.ps1,f.Tests.ps1,g.Tests.ps1' -Because 'one slice is the whole suite'
    }

    It 'Get-SuiteSlice: gives the same slice on every call' {
        $files = New-PlanFile -Name 'a.Tests.ps1', 'b.Tests.ps1', 'c.Tests.ps1', 'd.Tests.ps1', 'e.Tests.ps1'
        $timing = New-PlanTiming -Seconds @{ 'a.Tests.ps1' = 4; 'b.Tests.ps1' = 4; 'c.Tests.ps1' = 3; 'd.Tests.ps1' = 3; 'e.Tests.ps1' = 1 }
        $first = (@(Get-SuiteSlice -File $files -Timing $timing -Slice 2 -SliceCount 2 | ForEach-Object { $_.Key })) -join ','
        $second = (@(Get-SuiteSlice -File $files -Timing $timing -Slice 2 -SliceCount 2 | ForEach-Object { $_.Key })) -join ','
        $first | Should -Not -BeNullOrEmpty
        $second | Should -Be $first
    }

    It 'Get-SuiteSlice: refuses a slice outside 1..count, a count below 1, and more slices than files' {
        $files = New-PlanFile -Name 'a.Tests.ps1', 'b.Tests.ps1'
        $timing = New-PlanTiming
        { Get-SuiteSlice -File $files -Timing $timing -Slice 0 -SliceCount 2 } | Should -Throw '*Slice must be between 1 and 2, got 0*'
        { Get-SuiteSlice -File $files -Timing $timing -Slice 3 -SliceCount 2 } | Should -Throw '*Slice must be between 1 and 2, got 3*'
        { Get-SuiteSlice -File $files -Timing $timing -Slice 1 -SliceCount 0 } | Should -Throw '*SliceCount must be at least 1, got 0*'
        # A slice without a file would start nothing and report a pass over nothing.
        { Get-SuiteSlice -File $files -Timing $timing -Slice 1 -SliceCount 3 } | Should -Throw '*Only 2 test file(s) for 3 slices*'
    }

    It 'Assert-SuiteRequest: a slice needs its number and its count together, and neither a slice nor a merge rewrites the timings or only plans' {
        { Assert-SuiteRequest -Slice 1 -SliceCount 4 } | Should -Not -Throw
        { Assert-SuiteRequest -Slice 2 } | Should -Throw '*-Slice and -SliceCount go together*'
        { Assert-SuiteRequest -Slice 1 -SliceCount 4 -UpdateTimings } | Should -Throw '*-UpdateTimings needs the whole suite*'
        { Assert-SuiteRequest -MergeFrom 'C:\slices' } | Should -Not -Throw
        { Assert-SuiteRequest -MergeFrom 'C:\slices' -SliceCount 4 } | Should -Not -Throw -Because 'the merge may be told how many slices to expect'
        { Assert-SuiteRequest -MergeFrom 'C:\slices' -Slice 1 -SliceCount 4 } | Should -Throw '*-MergeFrom adds up slices that have run*'
        { Assert-SuiteRequest -MergeFrom 'C:\slices' -PlanOnly } | Should -Throw '*-MergeFrom adds up slices that have run*'
        { Assert-SuiteRequest -MergeFrom 'C:\slices' -UpdateTimings } | Should -Throw '*-MergeFrom adds up slices that have run*'
    }

    It 'Get-SuiteResultDocument: a sliced run says which slice it is and which files it holds; a whole run has no Slice entry' {
        $shards = @([pscustomobject]@{ Shard = 1; Plan = [pscustomobject]@{ Files = @(1, 2) }; Seconds = 3.0; ExitCode = 0; TimedOut = $false; Result = (New-ParsedResult) })
        $total = Get-SuiteTotal -Shard $shards
        $whole = Get-SuiteResultDocument -Total $total -Shard $shards -Failure @() -WallSeconds 1 -FileCount 2 -Receipt ([ordered]@{})
        $sliced = Get-SuiteResultDocument -Total $total -Shard $shards -Failure @() -WallSeconds 1 -FileCount 2 -Receipt ([ordered]@{}) -Slice ([ordered]@{ Number = 2; Count = 4; Files = @('a.Tests.ps1', 'sub/b.Tests.ps1') })
        $whole.Contains('Slice') | Should -BeFalse
        "$($sliced.Slice.Number) $($sliced.Slice.Count) $(@($sliced.Slice.Files) -join ',')" | Should -Be '2 4 a.Tests.ps1,sub/b.Tests.ps1'
    }

    It 'Read-SuiteSliceResult: reads what a sliced run wrote, and says why it cannot read anything else' {
        $folder = Join-Path $TestDrive ('slice-read-' + [guid]::NewGuid().ToString('N'))
        [void](New-Item -ItemType Directory -Path $folder -Force)
        $good = [ordered]@{
            Verdict = 'PASS'; Passed = 5; Failed = 0; Skipped = 1; NotRun = 0; Inconclusive = 0; Total = 6; Containers = 2; Files = 2; Shards = 2; Seconds = 12.5
            Receipt = [ordered]@{ PesterRequested = '4.5.6'; Commit = 'abc123'; TrackedChangesSha256 = 'F00D' }
            Slice = [ordered]@{ Number = 2; Count = 4; Files = @('a.Tests.ps1', 'sub/b.Tests.ps1') }
            Failures = @([ordered]@{ Check = 'X'; Shard = 1; Message = 'm' })
        }
        $path = Join-Path $folder 'good.json'
        [System.IO.File]::WriteAllText($path, ($good | ConvertTo-Json -Depth 6), $script:utf8NoBom)
        $read = Read-SuiteSliceResult -Path $path
        $read.Problem | Should -Be ''
        $read.Source | Should -Be $path
        $d = $read.Document
        "$($d.Verdict) $($d.Passed) $($d.Failed) $($d.Skipped) $($d.NotRun) $($d.Inconclusive) $($d.Total) $($d.Containers) $($d.Files) $($d.Seconds)" | Should -Be 'PASS 5 0 1 0 0 6 2 2 12.5'
        "$($d.Number) $($d.Count) $($d.FileKeys -join ',') $($d.Commit) $($d.TrackedChangesSha256) $($d.PesterRequested) $($d.FailureCount)" | Should -Be '2 4 a.Tests.ps1,sub/b.Tests.ps1 abc123 F00D 4.5.6 1'

        (Read-SuiteSliceResult -Path (Join-Path $folder 'absent.json')).Problem | Should -BeLike '*no result file*'
        $bad = Join-Path $folder 'bad.json'
        [System.IO.File]::WriteAllText($bad, '{ not json', $script:utf8NoBom)
        (Read-SuiteSliceResult -Path $bad).Problem | Should -BeLike '*not valid JSON*'
        (Read-SuiteSliceResult -Path $bad).Document | Should -BeNullOrEmpty
        $whole = [ordered]@{} + $good
        $whole.Remove('Slice')
        [System.IO.File]::WriteAllText($bad, ($whole | ConvertTo-Json -Depth 6), $script:utf8NoBom)
        (Read-SuiteSliceResult -Path $bad).Problem | Should -BeLike '*not the result of a slice*'
        $short = [ordered]@{} + $good
        $short.Remove('Total')
        [System.IO.File]::WriteAllText($bad, ($short | ConvertTo-Json -Depth 6), $script:utf8NoBom)
        (Read-SuiteSliceResult -Path $bad).Problem | Should -BeLike '*without: Total*'
        $noNumber = [ordered]@{} + $good
        $noNumber.Slice = [ordered]@{ Count = 4; Files = @('a.Tests.ps1') }
        [System.IO.File]::WriteAllText($bad, ($noNumber | ConvertTo-Json -Depth 6), $script:utf8NoBom)
        (Read-SuiteSliceResult -Path $bad).Problem | Should -BeLike '*missing or invalid field*'
    }

    It 'Get-SuiteMerge: passes when every slice is there once, passed, on one commit, and the files add up; the totals are the sums' {
        $files = New-PlanFile -Name 'a.Tests.ps1', 'b.Tests.ps1', 'c.Tests.ps1'
        $entries = @(
            (New-SliceEntry -Number 2 -Count 2 -Files 'b.Tests.ps1' -Passed 4 -Skipped 1 -Seconds 20),
            (New-SliceEntry -Number 1 -Count 2 -Files 'a.Tests.ps1', 'c.Tests.ps1' -Passed 3 -Seconds 12.5))
        $merge = Get-SuiteMerge -Slice $entries -File $files -SliceCount 2
        @($merge.Failures).Count | Should -Be 0
        "$($merge.Total.Passed) $($merge.Total.Failed) $($merge.Total.Skipped) $($merge.Total.NotRun) $($merge.Total.Inconclusive) $($merge.Total.Total) $($merge.Total.Containers)" | Should -Be '7 0 1 0 0 8 3'
        (@($merge.Slices | ForEach-Object { $_.Number }) -join ',') | Should -Be '1,2' -Because 'the slices are reported in their own order, whatever order the files were found in'
        Format-SuiteMergeSummary -Merge $merge | Should -BeExactly 'Passed=7 Failed=0 Skipped=1 NotRun=0 Inconclusive=0 Total=8 Containers=3 Slices=2 Seconds=20.0 SliceSeconds=12.5,20.0'
        @((Get-SuiteMerge -Slice $entries -File $files).Failures).Count | Should -Be 0 -Because 'without an expected count the slices'' own count decides'
    }

    It 'Get-SuiteMerge fails on <Name>' -ForEach @(
        @{ Name = 'a slice that is not there'; Entries = @(@{ Number = 1; Files = @('a.Tests.ps1') }); Files = @('a.Tests.ps1', 'b.Tests.ps1'); Checks = 'SliceFiles,SliceSet'; Like = '*slice 2 of 2 is missing*' }
        @{ Name = 'a slice that is there twice'; Entries = @(@{ Number = 1; Files = @('a.Tests.ps1') }, @{ Number = 1; Files = @('a.Tests.ps1') }, @{ Number = 2; Files = @('b.Tests.ps1') }); Files = @('a.Tests.ps1', 'b.Tests.ps1'); Checks = 'SliceFiles,SliceSet'; Like = '*slice 1 is there 2 times*' }
        @{ Name = 'slices that disagree on how many there are'; Entries = @(@{ Number = 1; Files = @('a.Tests.ps1') }, @{ Number = 2; Count = 3; Files = @('b.Tests.ps1') }); Files = @('a.Tests.ps1', 'b.Tests.ps1'); Checks = 'SliceSet'; Like = '*disagree on the number of slices*' }
        @{ Name = 'another number of slices than the workflow asked for'; Entries = @(@{ Number = 1; Files = @('a.Tests.ps1') }, @{ Number = 2; Files = @('b.Tests.ps1') }); Files = @('a.Tests.ps1', 'b.Tests.ps1'); Expected = 3; Checks = 'SliceSet'; Like = '*3 slices were asked for*' }
        @{ Name = 'a slice that ran another commit'; Entries = @(@{ Number = 1; Files = @('a.Tests.ps1') }, @{ Number = 2; Files = @('b.Tests.ps1'); Commit = 'def456' }); Files = @('a.Tests.ps1', 'b.Tests.ps1'); Checks = 'SliceSource'; Like = '*did not run the same source*' }
        @{ Name = 'a slice that ran another engine'; Entries = @(@{ Number = 1; Files = @('a.Tests.ps1') }, @{ Number = 2; Files = @('b.Tests.ps1'); Engine = '9.9.9' }); Files = @('a.Tests.ps1', 'b.Tests.ps1'); Checks = 'SliceSource'; Like = '*did not run the same source*' }
        @{ Name = 'a slice that did not pass'; Entries = @(@{ Number = 1; Files = @('a.Tests.ps1') }, @{ Number = 2; Files = @('b.Tests.ps1'); Verdict = 'FAIL'; Failed = 1; FailureCount = 2 }); Files = @('a.Tests.ps1', 'b.Tests.ps1'); Checks = 'SliceVerdict'; Like = '*slice 2 of 2 did not pass*2 problem(s)*' }
        @{ Name = 'a test file that is in no slice'; Entries = @(@{ Number = 1; Files = @('a.Tests.ps1') }, @{ Number = 2; Files = @('b.Tests.ps1') }); Files = @('a.Tests.ps1', 'b.Tests.ps1', 'c.Tests.ps1'); Checks = 'SliceFiles'; Like = '*in no slice: c.Tests.ps1*' }
        @{ Name = 'a file a slice ran that is not in the suite'; Entries = @(@{ Number = 1; Files = @('a.Tests.ps1', 'x.Tests.ps1') }, @{ Number = 2; Files = @('b.Tests.ps1') }); Files = @('a.Tests.ps1', 'b.Tests.ps1'); Checks = 'SliceFiles'; Like = '*not among the test files found: x.Tests.ps1*' }
        @{ Name = 'a file that two slices ran'; Entries = @(@{ Number = 1; Files = @('a.Tests.ps1', 'b.Tests.ps1') }, @{ Number = 2; Files = @('b.Tests.ps1') }); Files = @('a.Tests.ps1', 'b.Tests.ps1'); Checks = 'SliceFiles'; Like = '*in more than one slice: b.Tests.ps1*' }
        @{ Name = 'a result that cannot be read'; Entries = @(@{ Number = 1; Files = @('a.Tests.ps1') }, @{ Number = 2; Problem = 'holds a result that is not valid JSON' }); Files = @('a.Tests.ps1', 'b.Tests.ps1'); Checks = 'SliceFiles,SliceResult,SliceSet'; Like = '*slice-2/suite-result.json holds a result that is not valid JSON*' }
        @{ Name = 'no result at all'; Entries = @(); Files = @('a.Tests.ps1'); Checks = 'SliceFiles,SliceSet'; Like = '*no slice result was found*' }
    ) {
        $entries = @(foreach ($spec in $Entries) { New-SliceEntry @spec })
        $expected = if ($_.ContainsKey('Expected')) { $_.Expected } else { 0 }
        $merge = Get-SuiteMerge -Slice $entries -File (New-PlanFile -Name $Files) -SliceCount $expected
        Get-MergeChecks $merge | Should -Be $Checks
        ((@($merge.Failures | ForEach-Object { $_.Message })) -join "`n") | Should -BeLike $Like
    }

    It 'Get-SuiteMergeDocument: says PASS only without a failure, and carries the totals, each slice and the failures' {
        $files = New-PlanFile -Name 'a.Tests.ps1', 'b.Tests.ps1'
        $good = Get-SuiteMerge -Slice @((New-SliceEntry -Number 1 -Files 'a.Tests.ps1'), (New-SliceEntry -Number 2 -Files 'b.Tests.ps1' -Seconds 30)) -File $files
        $bad = Get-SuiteMerge -Slice @((New-SliceEntry -Number 1 -Files 'a.Tests.ps1')) -File $files
        $pass = Get-SuiteMergeDocument -Merge $good -FileCount 2
        $fail = Get-SuiteMergeDocument -Merge $bad -FileCount 2
        $pass.Verdict | Should -Be 'PASS'
        $fail.Verdict | Should -Be 'FAIL'
        "$($pass.Passed) $($pass.Total) $($pass.Containers) $($pass.Files) $($pass.Slices) $($pass.Seconds)" | Should -Be '6 6 2 2 2 30'
        "$($pass.SliceResults[1].Slice) $($pass.SliceResults[1].Count) $($pass.SliceResults[1].Verdict) $($pass.SliceResults[1].Files) $($pass.SliceResults[1].Seconds) $($pass.SliceResults[1].Commit)" | Should -Be '2 2 PASS 1 30 abc123'
        @($pass.Failures).Count | Should -Be 0
        (@($fail.Failures | ForEach-Object { $_.Check } | Sort-Object -Unique) -join ',') | Should -Be 'SliceFiles,SliceSet'
    }
}

Describe 'LoaSuite limits -- the shard limit and the cap of the CI job' {
    It 'the CI job leaves the suite at least 15 minutes beyond the limit of one shard' {
        # Were the job stopped first, the run would end without naming the shard that was too slow.
        $parseErrors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($script:runner, [ref]$null, [ref]$parseErrors)
        @($parseErrors).Count | Should -Be 0 -Because 'the runner must parse'
        $parameter = @($ast.ParamBlock.Parameters | Where-Object { $_.Name.VariablePath.UserPath -eq 'TimeoutSeconds' })
        $parameter.Count | Should -Be 1
        $shardSeconds = [int]$parameter[0].DefaultValue.SafeGetValue()

        $workflow = Get-Content -LiteralPath (Join-Path $script:repoRoot '.github/workflows/pester.yml') -Raw
        # Two jobs, in this order: the slice job, which runs shards, and the job that adds the slices up, which runs none.
        $caps = [regex]::Matches($workflow, '(?m)^    timeout-minutes: (\d+)\s*$')
        $caps.Count | Should -Be 2 -Because 'the workflow has two jobs, and each has a cap'
        $calls = [regex]::Matches($workflow, '(?m)^\s+\./tools/Invoke-LoaSuite\.ps1 .*$')
        $calls.Count | Should -Be 2
        $calls[0].Value | Should -Match ' -Slice ' -Because 'the first call is the one that runs shards'
        $calls[1].Value | Should -Match ' -MergeFrom ' -Because 'the second only adds results up'
        $workflow.IndexOf($caps[0].Value) | Should -BeLessThan $workflow.IndexOf($calls[0].Value) -Because 'the first cap is the cap of the job that runs shards'
        $calls[0].Value | Should -Not -Match '-Timeout' -Because 'the default read above must be the limit CI runs with'

        (([int]$caps[0].Groups[1].Value * 60) - $shardSeconds) | Should -BeGreaterOrEqual 900
    }
}

Describe 'Invoke-LoaSuite -- the runner as a process' {
    BeforeAll {
        # All runs are started together and each It reads one of them: what takes time here is starting pwsh,
        # not running anything, and the runs share nothing (each has a directory of its own).
        function script:Start-RunnerProcess {
            param([Parameter(Mandatory)][string[]]$Argument, [string]$ModulePath, [string]$Script = $script:runner)
            $start = [System.Diagnostics.ProcessStartInfo]::new()
            $start.FileName = $script:pwshPath
            $start.UseShellExecute = $false
            $start.RedirectStandardOutput = $true
            $start.RedirectStandardError = $true
            if ($ModulePath) { $start.Environment['PSModulePath'] = $ModulePath + [System.IO.Path]::PathSeparator + $env:PSModulePath }
            foreach ($item in (@('-NoProfile', '-NonInteractive', '-File', $Script) + $Argument)) { [void]$start.ArgumentList.Add($item) }
            $process = [System.Diagnostics.Process]::new()
            $process.StartInfo = $start
            [void]$process.Start()
            [pscustomobject]@{ Process = $process; Stdout = $process.StandardOutput.ReadToEndAsync(); Stderr = $process.StandardError.ReadToEndAsync(); Argument = $Argument }
        }
        function script:Wait-RunnerProcess {
            # The output is awaited for a bounded time only: a process the runner left behind would hold the pipe open.
            param([Parameter(Mandatory)]$Handle, [int]$LimitSeconds = 240)
            if (-not $Handle.Process.WaitForExit($LimitSeconds * 1000)) {
                $Handle.Process.Kill($true)
                $Handle.Process.WaitForExit()
                throw "The runner did not finish within $LimitSeconds s: $($Handle.Argument -join ' ')"
            }
            $drained = [System.Threading.Tasks.Task]::WaitAll([System.Threading.Tasks.Task[]]@($Handle.Stdout, $Handle.Stderr), 15000)
            $text = if ($drained) { $Handle.Stdout.Result + "`n" + $Handle.Stderr.Result } else { '(output incomplete: a process the runner started still holds its output pipe)' }
            [pscustomobject]@{ ExitCode = $Handle.Process.ExitCode; Output = $text }
        }
        function script:New-RunnerCase {
            # A directory of test files, a timings file and an output directory with a space in its name (the job path handed to the worker is quoted).
            param([Parameter(Mandatory)][hashtable]$File, [string]$TimingText = "@{ Version = 1; EstimateSecondsPerKilobyte = 0.5; MinimumSeconds = 2; Seconds = @{ 'old.Tests.ps1' = 99 } }`r`n")
            $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
            $tests = Join-Path $root 'tests'
            [void](New-Item -ItemType Directory -Path $tests -Force)
            foreach ($name in $File.Keys) { [System.IO.File]::WriteAllText((Join-Path $tests $name), $File[$name], $script:utf8NoBom) }
            $timingsFile = Join-Path $root 'timings.psd1'
            [System.IO.File]::WriteAllText($timingsFile, $TimingText, $script:utf8NoBom)
            [pscustomobject]@{ Root = $root; Tests = $tests; Output = (Join-Path $root 'out put'); Timings = $timingsFile; Worker = (Join-Path $root 'stand in.ps1') }
        }
        function script:Get-CaseArgument {
            # Every run selects an engine explicitly: the one running this file unless a case asks for another.
            param([Parameter(Mandatory)]$Case, [string[]]$Extra = @(), [switch]$StandIn, [string]$Engine = $script:engineVersion)
            $arguments = @('-Path', $Case.Tests, '-OutputDirectory', $Case.Output, '-TimingsPath', $Case.Timings, '-PesterVersion', $Engine)
            if ($StandIn) { $arguments += @('-WorkerPath', $Case.Worker) }
            $arguments + $Extra
        }
        function script:Read-Document {
            param([Parameter(Mandatory)]$Case, [string]$Name = 'suite-result.json')
            Get-Content -LiteralPath (Join-Path $Case.Output $Name) -Raw | ConvertFrom-Json
        }
        function script:Get-FailureChecks {
            param([Parameter(Mandatory)]$Case)
            (@((Read-Document $Case).Failures | ForEach-Object { $_.Check } | Sort-Object)) -join ','
        }
        function script:Get-SummaryTotals {
            param([Parameter(Mandatory)][string]$Output)
            $match = [regex]::Match($Output, '(?m)^Passed=(\d+) Failed=(\d+) Skipped=(\d+) NotRun=(\d+) Inconclusive=(\d+) Total=(\d+) Containers=(\d+) Shards=(\d+) Seconds=[\d.]+ ShardSeconds=[\d.,]+\s*$')
            if (-not $match.Success) { return 'no summary line' }
            $value = @($match.Groups[1..8] | ForEach-Object { [int]$_.Value })
            $line = $value -join ' '
            # Passed, Failed, Skipped, NotRun and Inconclusive must add up to Total, in every run.
            if (($value[0] + $value[1] + $value[2] + $value[3] + $value[4]) -ne $value[5]) { $line += ' (the parts do not add up to the total)' }
            $line
        }

        # A worker that writes the result its test file's entry in stand-in.json asks for -- or crashes, or writes nothing, or never
        # ends -- and nothing else: no Pester starts. It echoes the engine and the pins it was given so a test can see them arrive,
        # and its receipt names the engine the job asked for unless its entry claims another (Pester).
        $script:standInSource = @'
param([Parameter(Mandatory)][string]$JobPath)
$job = Get-Content -Raw -LiteralPath $JobPath | ConvertFrom-Json
$plan = Get-Content -Raw -LiteralPath (Join-Path (Split-Path -Parent $PSCommandPath) 'stand-in.json') | ConvertFrom-Json
$mine = $plan.PSObject.Properties[(Split-Path -Leaf @($job.Files)[0])].Value
$pins = (@($job.PinnedModules) | ForEach-Object { "$($_.Name)=$($_.Version)" }) -join ','
Write-Output "stand-in shard $($job.Shard): $(@($job.Files).Count) file(s), pester=$($job.PesterVersion), pins=$pins"
if ($mine.PSObject.Properties['Marker']) { Set-Content -LiteralPath $mine.Marker -Value 'started' }
$role = if ($mine.PSObject.Properties['Role']) { $mine.Role } else { 'pass' }
if ($role -eq 'crash') { Write-Output 'stand-in crash marker'; exit 7 }
if ($role -eq 'sleep') { Start-Sleep -Seconds 120; exit 0 }
$containers = @($job.Files | ForEach-Object { [ordered]@{ Path = $_; Result = 'Passed'; Seconds = [double]$mine.Seconds; ErrorCount = 0; Error = '' } })
$inconclusive = if ($mine.PSObject.Properties['Inconclusive']) { [int]$mine.Inconclusive } else { 0 }
$ran = if ($mine.PSObject.Properties['Pester']) { [string]$mine.Pester } else { [string]$job.PesterVersion }
$result = [ordered]@{
    Shard = [int]$job.Shard; PesterRequested = [string]$job.PesterVersion; Pester = $ran; PesterModules = @([ordered]@{ Version = $ran; Path = 'stand-in' })
    PowerShell = [string]$PSVersionTable.PSVersion
    Result = 'Passed'; Passed = [int]$mine.Passed; Failed = 0; Skipped = [int]$mine.Skipped; NotRun = 0; Inconclusive = $inconclusive
    Total = [int]$mine.Passed + [int]$mine.Skipped + $inconclusive; Containers = $containers; Failures = @()
}
($result | ConvertTo-Json -Depth 5) | Set-Content -LiteralPath $job.ResultPath
exit 0
'@
        function script:New-StandInCase {
            param([Parameter(Mandatory)][hashtable]$Behavior)
            $files = @{}
            foreach ($name in $Behavior.Keys) { $files[$name] = '# not run: the stand-in worker does not start Pester' }
            $case = New-RunnerCase -File $files
            [System.IO.File]::WriteAllText($case.Worker, $script:standInSource, $script:utf8NoBom)
            [System.IO.File]::WriteAllText((Join-Path $case.Root 'stand-in.json'), ($Behavior | ConvertTo-Json -Depth 5), $script:utf8NoBom)
            return $case
        }

        # -- the cases --
        # Starting Pester costs a second or more per test file that runs a test, so only two of these five do: one passes,
        # skips and fails a test, the other throws after registering its own. The other three never run a test.
        # The run pins a module (two versions of it are on the path of the shards); the passing test calls a command only
        # that module has, at that version. A newer 'Pester' that throws is on the path too, as the Windows image's newer
        # Pester is on the runner's: a shard that does not import the chosen engine by version would find that one.
        $script:realPins = Join-Path $TestDrive 'real-pins'
        New-FakePinModule -Root $script:realPins -Name 'LoaSuiteFakePinA' -Version '1.2.3'
        New-FakePinModule -Root $script:realPins -Name 'LoaSuiteFakePinA' -Version '1.9.0'
        New-FakePinModule -Root $script:realPins -Name 'Pester' -Version '9.9.9' -Decoy 'Invoke-Pester', 'New-PesterConfiguration'
        $realFiles = @{
            'a-fail.Tests.ps1' = @'
Describe 'one failing test' {
    It 'passes' { Get-LoaSuiteFakePinA | Should -Be 'pinned-1.2.3' }
    It 'is skipped on purpose' -Skip { 1 | Should -Be 2 }
    It 'fails with a marker' { 'actual-marker' | Should -Be 'expected-marker' }
}
'@
            'b-parse.Tests.ps1' = @'
Describe 'does not parse' {
    It 'is never reached' { 1 | Should -Be 1 }
'@
            'c-before.Tests.ps1' = @'
Describe 'throws before it registers a test' {
    throw 'discovery-marker-before'
    It 'is never registered' { 1 | Should -Be 1 }
}
'@
            'd-late.Tests.ps1' = @'
Describe 'throws after it registered its tests' {
    It 'passes' { 1 | Should -Be 1 }
    It 'also passes' { 2 | Should -Be 2 }
    throw 'discovery-marker-after'
}
'@
            'e-empty.Tests.ps1' = '# a test file in which no test is found'
        }
        $realTimings = "@{ Version = 1; Seconds = @{ 'a-fail.Tests.ps1' = 3; 'd-late.Tests.ps1' = 3; 'b-parse.Tests.ps1' = 0.5; 'c-before.Tests.ps1' = 0.5; 'e-empty.Tests.ps1' = 0.5 } }`r`n"
        $script:real = New-RunnerCase -File $realFiles -TimingText $realTimings
        # How each engine reported those five files, measured: the summary totals (Passed Failed Skipped NotRun Inconclusive
        # Total Containers Shards), the reason the runner gives for each file that did not pass, the result and passed count of
        # the Describe that throws after registering its tests, and the NUnit test cases. A row is added only from a measured run;
        # an engine without one leaves the characterisation test Inconclusive, which fails the suite (TestsNotRun).
        $script:realShapes = @{
            '5.7.1' = @{
                Totals = '3 1 1 0 0 5 5 2'
                NotPassed = [ordered]@{
                    'a-fail.Tests.ps1' = 'did not pass (result Failed)'
                    'b-parse.Tests.ps1' = 'did not pass (result Failed; 1 error record(s)*Missing closing'
                    'c-before.Tests.ps1' = 'did not pass (result Failed; 1 error record(s), the first: discovery-marker-before)'
                    'd-late.Tests.ps1' = 'did not pass (result Passed; 1 error record(s), the first: discovery-marker-after)'
                    'e-empty.Tests.ps1' = 'did not pass (result NotRun)'
                }
                LateResult = 'Passed'; LatePassed = 2
                TestCases = 5
            }
        }

        $script:fail = New-StandInCase -Behavior @{
            'a.Tests.ps1' = @{ Passed = 11; Skipped = 1; Seconds = 2.5 }
            'b.Tests.ps1' = @{ Passed = 100; Skipped = 20; Inconclusive = 4; Seconds = 7.25 }
            'c.Tests.ps1' = @{ Role = 'crash' }
        }
        # A result an earlier run left behind, valid and passing, for the shard that will write nothing; and files of other kinds.
        [void](New-Item -ItemType Directory -Path $script:fail.Output -Force)
        $failPlan = @(Get-SuitePlan -File @(Get-SuiteTestFile -Directory $script:fail.Tests) -Timing (Get-SuiteTiming -TimingsFile $script:fail.Timings) -ShardCount 3)
        foreach ($shardPlan in $failPlan) {
            if ((Split-Path -Leaf $shardPlan.Files[0].FullPath) -ne 'c.Tests.ps1') { continue }
            $stale = [ordered]@{
                Result = 'Passed'; Passed = 5; Failed = 0; Skipped = 0; NotRun = 0; Total = 5
                Containers = @([ordered]@{ Path = $shardPlan.Files[0].FullPath; Result = 'Passed'; Seconds = 1; ErrorCount = 0; Error = '' })
            }
            [System.IO.File]::WriteAllText((Join-Path $script:fail.Output "shard-$($shardPlan.Shard).json"), ($stale | ConvertTo-Json -Depth 5), $script:utf8NoBom)
        }
        [System.IO.File]::WriteAllText((Join-Path $script:fail.Output 'suite-result.json'), '{"Verdict":"PASS"}', $script:utf8NoBom)
        [System.IO.File]::WriteAllText((Join-Path $script:fail.Output 'shard-9.log'), 'old log', $script:utf8NoBom)
        [System.IO.File]::WriteAllText((Join-Path $script:fail.Output 'shard-notes.txt'), 'not one of the runner files', $script:utf8NoBom)
        $script:failTimingsBefore = (Get-FileHash -LiteralPath $script:fail.Timings -Algorithm SHA256).Hash

        $script:pass = New-StandInCase -Behavior @{
            'a.Tests.ps1' = @{ Passed = 3; Skipped = 0; Seconds = 2.5 }
            'b.Tests.ps1' = @{ Passed = 4; Skipped = 1; Seconds = 7.25 }
        }

        $script:marker = Join-Path $TestDrive ('marker-' + [guid]::NewGuid().ToString('N'))
        $script:plan = New-StandInCase -Behavior @{ 'a.Tests.ps1' = @{ Marker = $script:marker }; 'b.Tests.ps1' = @{ Marker = $script:marker } }

        $script:empty = New-RunnerCase -File @{}
        $script:refuse = New-StandInCase -Behavior @{ 'a.Tests.ps1' = @{ Passed = 1; Skipped = 0; Seconds = 1 } }
        $script:sleeper = New-StandInCase -Behavior @{ 'a.Tests.ps1' = @{ Role = 'sleep' } }
        # One shard says another Pester ran it; the other is clean.
        $script:engine = New-StandInCase -Behavior @{
            'a.Tests.ps1' = @{ Passed = 2; Skipped = 0; Seconds = 1 }
            'b.Tests.ps1' = @{ Passed = 3; Skipped = 0; Seconds = 1; Pester = '0.0.1' }
        }
        # A stand-in ENGINE, for the one thing no installed Pester can show on a machine that has only one: that the version
        # asked for is the module each shard imports, records and is judged by. A module named Pester at 0.0.2, alone on the
        # shards' module path at that version, whose two commands do what the worker needs: a configuration it can fill in, and
        # a run object that passes every file. The real worker runs it.
        $script:fakeEngineVersion = '0.0.2'
        $script:fakeEngineRoot = Join-Path $TestDrive 'fake-engine'
        $fakeEngineFolder = Join-Path (Join-Path $script:fakeEngineRoot 'Pester') $script:fakeEngineVersion
        [void](New-Item -ItemType Directory -Path $fakeEngineFolder -Force)
        $fakeEngineBody = @'
function New-PesterConfiguration {
    [pscustomobject]@{
        Run = [pscustomobject]@{ Path = $null; PassThru = $null; Exit = $null }
        Output = [pscustomobject]@{ Verbosity = $null; RenderMode = $null }
        TestResult = [pscustomobject]@{ Enabled = $null; OutputPath = $null; OutputFormat = $null }
    }
}
function Invoke-Pester {
    param($Configuration)
    $files = @($Configuration.Run.Path)
    $containers = @($files | ForEach-Object {
        [pscustomobject]@{ Item = [System.IO.FileInfo]::new($_); Name = $_; Result = 'Passed'; ErrorRecord = @(); Duration = [timespan]::FromSeconds(0.5); PassedCount = 1; FailedCount = 0; SkippedCount = 0 }
    })
    [pscustomobject]@{
        Version = $ExecutionContext.SessionState.Module.Version.ToString(); PSVersion = $PSVersionTable.PSVersion.ToString()
        Result = 'Passed'; PassedCount = $files.Count; FailedCount = 0; SkippedCount = 0; NotRunCount = 0; InconclusiveCount = 0; TotalCount = $files.Count
        FailedBlocksCount = 0; FailedContainersCount = 0; Duration = [timespan]::FromSeconds(1); Containers = $containers; Failed = @(); FailedBlocks = @(); FailedContainers = @()
    }
}
'@
        [System.IO.File]::WriteAllText((Join-Path $fakeEngineFolder 'Pester.psm1'), $fakeEngineBody, $script:utf8NoBom)
        [System.IO.File]::WriteAllText((Join-Path $fakeEngineFolder 'Pester.psd1'), "@{ RootModule = 'Pester.psm1'; ModuleVersion = '$($script:fakeEngineVersion)'; GUID = '$([guid]::NewGuid())'; FunctionsToExport = @('New-PesterConfiguration', 'Invoke-Pester') }`r`n", $script:utf8NoBom)
        $script:fakeEngineCase = New-RunnerCase -File @{ 'a.Tests.ps1' = '# run by the stand-in engine, which reads no file'; 'b.Tests.ps1' = '# run by the stand-in engine, which reads no file' }

        # An engine nobody installed: the runner must stop before a worker starts (the marker) or anything is written.
        $script:absentEngine = '9.9.8'
        $script:missingMarker = Join-Path $TestDrive ('marker-' + [guid]::NewGuid().ToString('N'))
        $script:missing = New-StandInCase -Behavior @{ 'a.Tests.ps1' = @{ Marker = $script:missingMarker } }

        # Two slices of one four-file suite, each a run of its own with its own output directory, as two CI jobs would be;
        # a slice number beyond the count; and two merges over hand-written slice results (a merge runs nothing).
        $script:sliced = New-StandInCase -Behavior @{
            'a.Tests.ps1' = @{ Passed = 2; Skipped = 0; Seconds = 1 }; 'b.Tests.ps1' = @{ Passed = 3; Skipped = 1; Seconds = 1 }
            'c.Tests.ps1' = @{ Passed = 2; Skipped = 0; Seconds = 1 }; 'd.Tests.ps1' = @{ Passed = 3; Skipped = 1; Seconds = 1 }
        }
        $script:slicedTwo = [pscustomobject]@{ Root = $script:sliced.Root; Tests = $script:sliced.Tests; Output = (Join-Path $script:sliced.Root 'out two'); Timings = $script:sliced.Timings; Worker = $script:sliced.Worker }
        $script:slicedBeyond = [pscustomobject]@{ Root = $script:sliced.Root; Tests = $script:sliced.Tests; Output = (Join-Path $script:sliced.Root 'out beyond'); Timings = $script:sliced.Timings; Worker = $script:sliced.Worker }
        function script:Write-SliceDocument {
            param([Parameter(Mandatory)][string]$Directory, [Parameter(Mandatory)][int]$Number, [Parameter(Mandatory)][string[]]$Files, [int]$Passed = 4)
            $document = [ordered]@{
                Verdict = 'PASS'; Passed = $Passed; Failed = 0; Skipped = 1; NotRun = 0; Inconclusive = 0; Total = $Passed + 1; Containers = $Files.Count; Files = $Files.Count
                Shards = 1; Seconds = 10.5 * $Number
                Receipt = [ordered]@{ PesterRequested = '5.7.1'; Commit = 'abc123'; TrackedChangesSha256 = '' }
                ShardResults = @(); Failures = @()
                Slice = [ordered]@{ Number = $Number; Count = 2; Files = @($Files) }
            }
            $folder = Join-Path $Directory "test-results-slice-$Number"
            [void](New-Item -ItemType Directory -Path $folder -Force)
            [System.IO.File]::WriteAllText((Join-Path $folder 'suite-result.json'), ($document | ConvertTo-Json -Depth 6), $script:utf8NoBom)
        }
        $script:merged = New-RunnerCase -File @{ 'a.Tests.ps1' = '# not run'; 'b.Tests.ps1' = '# not run'; 'c.Tests.ps1' = '# not run' }
        $script:mergedSlices = Join-Path $script:merged.Root 'slices'
        Write-SliceDocument -Directory $script:mergedSlices -Number 1 -Files 'a.Tests.ps1', 'c.Tests.ps1' -Passed 4
        Write-SliceDocument -Directory $script:mergedSlices -Number 2 -Files 'b.Tests.ps1' -Passed 6
        $script:mergedShort = New-RunnerCase -File @{ 'a.Tests.ps1' = '# not run'; 'b.Tests.ps1' = '# not run'; 'c.Tests.ps1' = '# not run' }
        $script:mergedShortSlices = Join-Path $script:mergedShort.Root 'slices'
        Write-SliceDocument -Directory $script:mergedShortSlices -Number 1 -Files 'a.Tests.ps1', 'c.Tests.ps1'

        # Two shards on a machine that has no HKEY_CURRENT_USER\Software\Pester yet, as a fresh CI runner. Pester looks for the key and
        # creates it in two steps. The worker below holds each shard between the two until both have looked, and lets shard 1
        # create it first, so shard 2 always loses: what two shards starting together do now and then. Everything else is
        # Pester's own code and the real worker. `race` starts the two workers bare; `fresh` goes through the runner.
        $script:hiveSource = @'
Add-Type -Namespace LoaSuiteTests -Name Registry -MemberDefinition '[DllImport("advapi32.dll")] public static extern int RegOverridePredefKey(IntPtr key, Microsoft.Win32.SafeHandles.SafeRegistryHandle replacement);'
$loaHive = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('{HIVE}', $true)
$loaHiveResult = [LoaSuiteTests.Registry]::RegOverridePredefKey([IntPtr]::new(-2147483647), $loaHive.Handle)
if ($loaHiveResult -ne 0) { throw "HKEY_CURRENT_USER was not replaced (Windows error $loaHiveResult)." }
'@
        $script:hiveRunnerSource = @'
param([string]$Path, [string]$OutputDirectory, [string]$TimingsPath, [string]$PesterVersion, [string]$WorkerPath, [int]$Shards)
{REPLACE}
& '{TARGET}' @PSBoundParameters
exit $LASTEXITCODE
'@
        $script:racingWorkerSource = @'
param([Parameter(Mandatory)][string]$JobPath)
$ErrorActionPreference = 'Stop'
{REPLACE}
$loaRaceJob = Get-Content -Raw -LiteralPath $JobPath | ConvertFrom-Json
Import-Module -Name Pester -RequiredVersion $loaRaceJob.PesterVersion -Global
& (Get-Module -Name Pester) {
    param($Shard, $Folder)
    $script:loaRace = @{ Shard = [int]$Shard; Folder = $Folder; NewItem = $script:SafeCommands['New-Item'] }
    function script:Wait-LoaRaceFile {
        param([string]$Name)
        $limit = [DateTime]::UtcNow.AddSeconds(60)
        while (-not [System.IO.File]::Exists("$($script:loaRace.Folder)\$Name")) {
            if ([DateTime]::UtcNow -gt $limit) { throw "race: $Name never came" }
            [System.Threading.Thread]::Sleep(20)
        }
    }
    $script:SafeCommands['New-Item'] = {
        if ($args -notcontains 'Microsoft.PowerShell.Core\Registry::HKEY_CURRENT_USER\Software\Pester') { return & $script:loaRace.NewItem @args }
        [System.IO.File]::WriteAllText("$($script:loaRace.Folder)\looked-$($script:loaRace.Shard)", '')
        foreach ($other in 1, 2) { Wait-LoaRaceFile "looked-$other" }
        if ($script:loaRace.Shard -ne 1) { Wait-LoaRaceFile 'created' }
        & $script:loaRace.NewItem @args
        [System.IO.File]::WriteAllText("$($script:loaRace.Folder)\created", '')
    }
} $loaRaceJob.Shard (Split-Path -Parent $PSCommandPath)
& '{TARGET}' -JobPath $JobPath
exit $LASTEXITCODE
'@
        function script:New-HiveScript {
            param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Source, [Parameter(Mandatory)][string]$Hive, [Parameter(Mandatory)][string]$Target)
            $text = $Source.Replace('{REPLACE}', $script:hiveSource.Replace('{HIVE}', $Hive)).Replace('{TARGET}', $Target.Replace("'", "''"))
            [System.IO.File]::WriteAllText($Path, $text, $script:utf8NoBom)
            return $Path
        }
        $registryTest = "Describe 'registry' { It 'has a registry of its own' { (New-Item -Path 'TestRegistry:\mine').PSChildName | Should -Be 'mine' } }"
        $realWorker = Join-Path $script:toolsDir 'LoaSuite.Worker.ps1'
        $script:fresh = New-RunnerCase -File @{ 'a.Tests.ps1' = $registryTest; 'b.Tests.ps1' = $registryTest }
        $freshHive = New-TestHive
        $null = New-HiveScript -Path $script:fresh.Worker -Source $script:racingWorkerSource -Hive $freshHive -Target $realWorker
        $freshRunner = New-HiveScript -Path (Join-Path $script:fresh.Root 'runner.ps1') -Source $script:hiveRunnerSource -Hive $freshHive -Target $script:runner

        $script:race = New-RunnerCase -File @{ 'a.Tests.ps1' = $registryTest; 'b.Tests.ps1' = $registryTest }
        $null = New-HiveScript -Path $script:race.Worker -Source $script:racingWorkerSource -Hive (New-TestHive) -Target $realWorker
        $raceJobs = @(foreach ($shard in 1, 2) {
            $job = [ordered]@{
                Shard = $shard; Files = @(Join-Path $script:race.Tests "$('ab'[$shard - 1]).Tests.ps1"); PesterVersion = $script:engineVersion; PinnedModules = @()
                XmlPath = (Join-Path $script:race.Root "shard-$shard.xml"); ResultPath = (Join-Path $script:race.Root "shard-$shard.json")
            }
            $jobFile = Join-Path $script:race.Root "shard-$shard.job.json"
            [System.IO.File]::WriteAllText($jobFile, ($job | ConvertTo-Json -Depth 4), $script:utf8NoBom)
            $jobFile
        })

        # A machine on which the key cannot be created: the runner must stop before a worker starts (the marker).
        $script:noKeyMarker = Join-Path $TestDrive ('marker-' + [guid]::NewGuid().ToString('N'))
        $script:noKey = New-StandInCase -Behavior @{ 'a.Tests.ps1' = @{ Passed = 1; Skipped = 0; Seconds = 1; Marker = $script:noKeyMarker } }
        $noKeyRunner = New-HiveScript -Path (Join-Path $script:noKey.Root 'runner.ps1') -Source $script:hiveRunnerSource -Hive (New-TestHive -Volatile) -Target $script:runner

        $started = [ordered]@{
            fresh = Start-RunnerProcess -Script $freshRunner -Argument (Get-CaseArgument $script:fresh -StandIn -Extra '-Shards', '2')
            raceOne = Start-RunnerProcess -Script $script:race.Worker -Argument '-JobPath', $raceJobs[0]
            raceTwo = Start-RunnerProcess -Script $script:race.Worker -Argument '-JobPath', $raceJobs[1]
            noKey = Start-RunnerProcess -Script $noKeyRunner -Argument (Get-CaseArgument $script:noKey -StandIn -Extra '-Shards', '1')
            sliceOne = Start-RunnerProcess -Argument (Get-CaseArgument $script:sliced -StandIn -Extra '-Shards', '1', '-Slice', '1', '-SliceCount', '2')
            sliceTwo = Start-RunnerProcess -Argument (Get-CaseArgument $script:slicedTwo -StandIn -Extra '-Shards', '2', '-Slice', '2', '-SliceCount', '2')
            sliceBeyond = Start-RunnerProcess -Argument (Get-CaseArgument $script:slicedBeyond -StandIn -Extra '-Slice', '3', '-SliceCount', '2')
            # A merge needs no engine: it is asked for one that is not installed.
            merge = Start-RunnerProcess -Argument (Get-CaseArgument $script:merged -Engine '9.9.8' -Extra '-MergeFrom', $script:mergedSlices, '-SliceCount', '2')
            mergeShort = Start-RunnerProcess -Argument (Get-CaseArgument $script:mergedShort -Extra '-MergeFrom', $script:mergedShortSlices, '-SliceCount', '2')
            real = Start-RunnerProcess -ModulePath $script:realPins -Argument (Get-CaseArgument $script:real -Extra '-Shards', '2', '-PinnedModule', 'LoaSuiteFakePinA=1.2.3')
            fail = Start-RunnerProcess -Argument (Get-CaseArgument $script:fail -StandIn -Extra '-Shards', '3', '-UpdateTimings')
            pass = Start-RunnerProcess -Argument (Get-CaseArgument $script:pass -StandIn -Extra '-Shards', '5', '-PinnedModule', 'LoaSuiteFakeA=1.2.3,LoaSuiteFakeB=2.0', '-UpdateTimings')
            # -PlanOnly runs nothing, so it is asked for an engine that is not installed: the plan must not need one.
            plan = Start-RunnerProcess -Argument (Get-CaseArgument $script:plan -StandIn -Engine $script:absentEngine -Extra '-Shards', '2', '-PlanOnly')
            empty = Start-RunnerProcess -Argument (Get-CaseArgument $script:empty -Extra '-Shards', '2')
            refuse = Start-RunnerProcess -Argument (Get-CaseArgument $script:refuse -StandIn -Extra '-PlanOnly', '-UpdateTimings')
            sleeper = Start-RunnerProcess -Argument (Get-CaseArgument $script:sleeper -StandIn -Extra '-Shards', '1', '-TimeoutSeconds', '1')
            engine = Start-RunnerProcess -Argument (Get-CaseArgument $script:engine -StandIn -Extra '-Shards', '2')
            missing = Start-RunnerProcess -Argument (Get-CaseArgument $script:missing -StandIn -Engine $script:absentEngine -Extra '-Shards', '1')
            fakeEngine = Start-RunnerProcess -ModulePath $script:fakeEngineRoot -Argument (Get-CaseArgument $script:fakeEngineCase -Engine $script:fakeEngineVersion -Extra '-Shards', '2')
        }
        $script:processRun = @{}
        try {
            foreach ($name in @($started.Keys)) { $script:processRun[$name] = Wait-RunnerProcess -Handle $started[$name] -LimitSeconds 240 }
        } finally {
            foreach ($handle in $started.Values) {
                try { if (-not $handle.Process.HasExited) { $handle.Process.Kill($true) } }
                catch { Write-Warning "Could not stop a runner left running: $($_.Exception.Message)" }
            }
        }
    }
    AfterAll {
        # A runner that failed to stop its sleeping stand-in would leave it for two minutes.
        $pidFile = if ($null -ne $script:sleeper) { Join-Path $script:sleeper.Output 'shard-1.pid' } else { '' }
        if ($pidFile -and (Test-Path -LiteralPath $pidFile)) {
            $leftOver = [int](Get-Content -LiteralPath $pidFile -Raw)
            Stop-Process -Id $leftOver -Force -ErrorAction SilentlyContinue
        }
    }

    It 'two shards that both find no Pester registry key: Pester itself loses a whole test file (the control for the next test)' {
        foreach ($name in 'raceOne', 'raceTwo') { $script:processRun[$name].ExitCode | Should -Be 0 -Because $script:processRun[$name].Output }
        $one, $two = foreach ($shard in 1, 2) { Get-Content -LiteralPath (Join-Path $script:race.Root "shard-$shard.json") -Raw | ConvertFrom-Json }
        "$($one.Result) $($one.Passed)" | Should -Be 'Passed 1'
        "$($two.Result) $($two.Passed)" | Should -Be 'Failed 0'
        $two.Containers[0].Error | Should -BeLike '*Was not able to create a Pester Registry key for TestRegistry*A key in this path already exists*'
    }

    It 'the runner creates the Pester registry key before its shards start, so the same two shards both pass' {
        $run = $script:processRun.fresh
        $run.ExitCode | Should -Be 0 -Because $run.Output
        Get-SummaryTotals $run.Output | Should -Be '2 0 0 0 0 2 2 2'
    }

    It 'stops before any shard starts, and before it writes anything, where the Pester registry key cannot be created' {
        $run = $script:processRun.noKey
        $run.ExitCode | Should -Be 1 -Because $run.Output
        $run.Output | Should -BeLike '*HKEY_CURRENT_USER\Software\Pester could not be created*'
        Test-Path -LiteralPath $script:noKeyMarker | Should -BeFalse
        Test-Path -LiteralPath $script:noKey.Output | Should -BeFalse
    }

    It 'real Pester shards, on any engine: fail the run for every file that did not pass, name the failed test, and load the chosen engine and the pinned module before any file runs' {
        # What the runner is REQUIRED to do whatever shape the engine gives these failures. The shapes are the next test.
        $run = $script:processRun.real
        $run.ExitCode | Should -Be 1 -Because $run.Output
        $run.Output | Should -BeLike '*Suite FAILED*'

        $plan = Read-Document $script:real 'suite-plan.json'
        (@($plan.Plan | ForEach-Object { @($_.Files | ForEach-Object { $_.File }) -join ',' }) -join '|') | Should -Be 'a-fail.Tests.ps1,b-parse.Tests.ps1,e-empty.Tests.ps1|c-before.Tests.ps1,d-late.Tests.ps1' -Because 'the seconds listed in the timings file balance the shards'
        @($plan.Plan | ForEach-Object { $_.Files } | ForEach-Object { $_.Source } | Sort-Object -Unique) | Should -Be @('timings')

        $document = Read-Document $script:real
        $failures = @($document.Failures)
        $messages = (@($failures | ForEach-Object { $_.Message })) -join "`n"
        foreach ($name in 'a-fail.Tests.ps1', 'b-parse.Tests.ps1', 'c-before.Tests.ps1', 'd-late.Tests.ps1', 'e-empty.Tests.ps1') {
            $messages | Should -BeLike "*$name*" -Because "$name did not pass (a failed test, a parse error, a throw before or after its tests were registered, no test at all), however the engine reports it"
        }
        (Get-FailureChecks $script:real) | Should -Not -BeLike '*Shard*' -Because 'both shards ran to the end and wrote a result; no check about the processes or the result files fired'
        (Get-FailureChecks $script:real) | Should -Not -BeLike '*PesterEngine*' -Because 'each shard ran the engine it was asked for'
        @($failures | Where-Object { $_.Check -eq 'TestsFailed' }).Count | Should -BeGreaterOrEqual 1
        $run.Output | Should -BeLike '*one failing test.fails with a marker*'
        $run.Output | Should -BeLike '*expected-marker*'

        # The test that calls the pinned module is the one that passed in a-fail.
        $byName = @{}
        foreach ($shard in 1..2) {
            foreach ($container in @((Get-Content -LiteralPath (Join-Path $script:real.Output "shard-$shard.json") -Raw | ConvertFrom-Json).Containers)) { $byName[(Split-Path -Leaf $container.Path)] = $container }
        }
        "$($byName['a-fail.Tests.ps1'].Passed) $($byName['a-fail.Tests.ps1'].Failed) $($byName['a-fail.Tests.ps1'].Skipped)" | Should -Be '1 1 1' -Because 'Passed Failed Skipped of a-fail'

        # The engine: each shard ran the version asked for, and only that one was loaded, with a newer 'Pester' on its path.
        foreach ($shard in 1..2) {
            $raw = Get-Content -LiteralPath (Join-Path $script:real.Output "shard-$shard.json") -Raw | ConvertFrom-Json
            "$($raw.PesterRequested) $($raw.Pester) $(@($raw.PesterModules).Count) $($raw.PesterModules[0].Version)" | Should -Be "$($script:engineVersion) $($script:engineVersion) 1 $($script:engineVersion)" -Because "shard $shard"
            $nunit = [xml](Get-Content -LiteralPath (Join-Path $script:real.Output "shard-$shard.xml") -Raw)
            ($null -ne $nunit.DocumentElement) | Should -BeTrue -Because "shard $shard writes its NUnit file"
        }
        $document.Receipt.PesterRequested | Should -Be $script:engineVersion
        $run.Output | Should -BeLike "*Engine: Pester $($script:engineVersion) (*"
    }

    It 'real Pester shards, the shapes measured per engine: the totals, the reason given for each file, what Pester counted for the files with no failed test, and the NUnit test cases' {
        $shape = $script:realShapes[$script:engineVersion]
        if ($null -eq $shape) {
            Set-ItResult -Inconclusive -Because "the result shapes of Pester $($script:engineVersion) are not characterised. Run this file under it, read what the real shards wrote, and add a row to realShapes; the test above already checks, on any engine, that every file that did not pass fails the run"
            return
        }
        $run = $script:processRun.real
        Get-SummaryTotals $run.Output | Should -Be $shape.Totals -Because 'Passed Failed Skipped NotRun Inconclusive Total Containers Shards: the only failed test is the one in a-fail'

        $failures = @((Read-Document $script:real).Failures)
        $notPassed = (@($failures | Where-Object { $_.Check -eq 'ContainerNotPassed' } | ForEach-Object { $_.Message }) | Sort-Object) -join "`n"
        @($failures | Where-Object { $_.Check -eq 'ContainerNotPassed' }).Count | Should -Be $shape.NotPassed.Count -Because 'a-fail has a failed test, and the other four have none'
        foreach ($name in $shape.NotPassed.Keys) { $notPassed | Should -BeLike "*$name $($shape.NotPassed[$name])*" -Because $name }
        (Get-FailureChecks $script:real) | Should -Not -BeLike '*ContainerCount*' -Because 'every file came back as a container'
        @($failures | Where-Object { $_.Check -eq 'TestsFailed' }).Count | Should -Be 1

        # What Pester itself counted for the four files that have no failed test: none, whatever the file did.
        $byName = @{}
        foreach ($shard in 1..2) {
            foreach ($container in @((Get-Content -LiteralPath (Join-Path $script:real.Output "shard-$shard.json") -Raw | ConvertFrom-Json).Containers)) { $byName[(Split-Path -Leaf $container.Path)] = $container }
        }
        foreach ($name in 'b-parse.Tests.ps1', 'c-before.Tests.ps1', 'd-late.Tests.ps1', 'e-empty.Tests.ps1') { $byName[$name].Failed | Should -Be 0 -Because $name }
        $byName['d-late.Tests.ps1'].Result | Should -Be $shape.LateResult -Because 'how this engine reports a Describe that throws after its tests were registered'
        $byName['d-late.Tests.ps1'].Passed | Should -Be $shape.LatePassed

        $testCases = 0
        foreach ($shard in 1..2) { $testCases += @(([xml](Get-Content -LiteralPath (Join-Path $script:real.Output "shard-$shard.xml") -Raw)).SelectNodes('//test-case')).Count }
        $testCases | Should -Be $shape.TestCases -Because 'the NUnit files together carry every test that ran, the skipped one included'
    }

    It 'stand-in worker, a failing run: sums the shards that reported, fails the one that crashed, and never reads a stale result' {
        $run = $script:processRun.fail
        $run.ExitCode | Should -Be 1 -Because $run.Output
        Get-SummaryTotals $run.Output | Should -Be '111 0 21 0 4 136 2 3' -Because 'only the two shards that wrote a result add to the figures, the 4 inconclusive tests of one of them included'

        $document = Read-Document $script:fail
        $document.Verdict | Should -Be 'FAIL' -Because 'the earlier suite-result.json said PASS'
        $document.Inconclusive | Should -Be 4 -Because 'the suite result carries the count that its total includes'
        (Get-FailureChecks $script:fail) | Should -Be 'ContainerCount,ShardExit,ShardResult,TestsNotRun'
        @($document.Failures | Where-Object { $_.Check -eq 'TestsNotRun' })[0].Message | Should -BeLike '*4 test(s) have no result (NotRun=0, Inconclusive=4)*'
        $run.Output | Should -BeLike '*Passed=100 Failed=0 Skipped=20 NotRun=0 Inconclusive=4 Containers=1*' -Because 'the line of each shard carries it too'
        $failures = @($document.Failures)
        $exit = @($failures | Where-Object { $_.Check -eq 'ShardExit' })
        $exit[0].Message | Should -BeLike '*exited with code 7*'
        $noResult = @($failures | Where-Object { $_.Check -eq 'ShardResult' })
        $noResult[0].Message | Should -BeLike '*wrote no result file*' -Because 'the stale shard-N.json was deleted before the shard started'
        $noResult[0].Shard | Should -Be $exit[0].Shard
        (@($failures | Where-Object { $_.Check -eq 'ContainerCount' })[0]).Message | Should -BeLike '*reported 2 container(s) for 3 test file(s)*no container for: c.Tests.ps1*'

        $run.Output | Should -BeLike '*no result; the end of its output follows*'
        $run.Output | Should -BeLike '*stand-in crash marker*' -Because 'the end of a dead shard''s output is what says why it died'
        Test-Path -LiteralPath (Join-Path $script:fail.Output 'shard-9.log') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $script:fail.Output 'shard-notes.txt') | Should -BeTrue -Because 'only the runner''s own file names are deleted'
        $run.Output | Should -BeLike '*Timings NOT updated*'
        (Get-FileHash -LiteralPath $script:fail.Timings -Algorithm SHA256).Hash | Should -Be $script:failTimingsBefore
    }

    It 'stand-in worker, a passing run: exits 0, runs no more shards than files, hands the engine and the pins to every shard, writes the receipt, and rewrites the timings' {
        $run = $script:processRun.pass
        $run.ExitCode | Should -Be 0 -Because $run.Output
        $run.Output | Should -BeLike '*Only 2 test file(s): running 2 shard(s), not 5.*'
        $run.Output | Should -BeLike '*Suite passed.*'
        Get-SummaryTotals $run.Output | Should -Be '7 0 1 0 0 8 2 2'
        $document = Read-Document $script:pass
        $document.Verdict | Should -Be 'PASS'
        $document.Shards | Should -Be 2
        foreach ($shard in 1..2) {
            (Get-Content -LiteralPath (Join-Path $script:pass.Output "shard-$shard.log") -Raw) | Should -BeLike "*pester=$($script:engineVersion), pins=LoaSuiteFakeA=1.2.3,LoaSuiteFakeB=2.0*"
            (Get-Content -LiteralPath (Join-Path $script:pass.Output "shard-$shard.job.json") -Raw | ConvertFrom-Json).PesterVersion | Should -Be $script:engineVersion
            $document.ShardResults[$shard - 1].Pester | Should -Be $script:engineVersion
        }

        # The receipt: the engine asked for and the folder it was found in, the PowerShell, and the source (a test directory
        # outside any git work tree here, so no commit), and the command line that ran it.
        $receipt = $document.Receipt
        $receipt.PesterRequested | Should -Be $script:engineVersion
        $receipt.PesterPath | Should -Be (@(Get-Module -ListAvailable -Name Pester | Where-Object { $_.Version -eq [version]$script:engineVersion })[0].ModuleBase)
        $receipt.PowerShell | Should -Be $PSVersionTable.PSVersion.ToString()
        "[$($receipt.Commit)] [$($receipt.SourceNote)]" | Should -Be '[] [git found no work tree it could read here]'
        $receipt.CommandLine | Should -BeLike "*-PesterVersion*$($script:engineVersion)*"
        $run.Output | Should -BeLike "*Engine: Pester $($script:engineVersion) ($($receipt.PesterPath)) on PowerShell*source: no commit (git found no work tree it could read here)*"

        $run.Output | Should -BeLike '*Timings written:*'
        $back = Import-PowerShellDataFile -LiteralPath $script:pass.Timings
        (@($back.Seconds.Keys | Sort-Object) -join '|') | Should -Be 'a.Tests.ps1|b.Tests.ps1' -Because 'the old entry for a file that is not there is gone'
        $back.Seconds['a.Tests.ps1'] | Should -Be 2.5
        $back.Seconds['b.Tests.ps1'] | Should -Be 7.3 -Because 'one decimal'
        $back.EstimateSecondsPerKilobyte | Should -Be 0.5
        $back.MinimumSeconds | Should -Be 2
        Test-Path -LiteralPath "$($script:pass.Timings).tmp" | Should -BeFalse
    }

    It 'stand-in worker, a shard that says another Pester ran it: fails the run for that shard alone, naming both versions' {
        $run = $script:processRun.engine
        $run.ExitCode | Should -Be 1 -Because $run.Output
        (Get-FailureChecks $script:engine) | Should -Be 'PesterEngine'
        $failure = @((Read-Document $script:engine).Failures)[0]
        $failure.Message | Should -BeLike "*ran Pester 0.0.1, not the requested $($script:engineVersion)*"
        $failure.Shard | Should -Be (@((Read-Document $script:engine).ShardResults | Where-Object { $_.Pester -eq '0.0.1' })[0].Shard)
        Get-SummaryTotals $run.Output | Should -Be '5 0 0 0 0 5 2 2' -Because 'the counts of both shards still add up; only the engine is wrong'
    }

    It 'the real worker under a stand-in engine: every shard imports the version asked for, records it with its folder, and is judged by it' {
        $run = $script:processRun.fakeEngine
        $run.ExitCode | Should -Be 0 -Because $run.Output
        $run.Output | Should -BeLike '*Suite passed.*'
        Get-SummaryTotals $run.Output | Should -Be '2 0 0 0 0 2 2 2'
        $folder = Join-Path (Join-Path $script:fakeEngineRoot 'Pester') $script:fakeEngineVersion
        $document = Read-Document $script:fakeEngineCase
        $document.Receipt.PesterRequested | Should -Be $script:fakeEngineVersion
        $document.Receipt.PesterPath | Should -Be $folder -Because 'the preflight found the stand-in on the module path'
        foreach ($shard in 1..2) {
            $raw = Get-Content -LiteralPath (Join-Path $script:fakeEngineCase.Output "shard-$shard.json") -Raw | ConvertFrom-Json
            "$($raw.PesterRequested) $($raw.Pester) $(@($raw.PesterModules).Count)" | Should -Be "$($script:fakeEngineVersion) $($script:fakeEngineVersion) 1" -Because "shard $shard"
            $raw.PesterModules[0].Path | Should -Be $folder -Because "shard $shard loaded the stand-in, not the installed Pester"
        }
        $run.Output | Should -BeLike "*Engine: Pester $($script:fakeEngineVersion) ($folder)*"
    }

    It 'refuses an engine that is not installed with exit code 1, before any shard starts or anything is written' {
        @(Get-Module -ListAvailable -Name Pester | Where-Object { $_.Version -eq [version]$script:absentEngine }).Count | Should -Be 0 -Because 'the case needs a version nobody installed'
        $run = $script:processRun.missing
        $run.ExitCode | Should -Be 1 -Because $run.Output
        $run.Output | Should -BeLike "*Pester $($script:absentEngine) is not installed*Installed:*$($script:engineVersion)*"
        Test-Path -LiteralPath $script:missingMarker | Should -BeFalse -Because 'no worker may start'
        Test-Path -LiteralPath $script:missing.Output | Should -BeFalse -Because 'the preflight comes before the output directory is made'
    }

    It '-PlanOnly writes and prints the split, starts nothing, and leaves no shard file behind, even for an engine that is not installed' {
        $run = $script:processRun.plan
        $run.ExitCode | Should -Be 0 -Because $run.Output
        $run.Output | Should -BeLike '*Suite plan: 2 test files in 2 shard(s)*'
        Test-Path -LiteralPath $script:marker | Should -BeFalse -Because 'no worker may start'
        @(Get-ChildItem -LiteralPath $script:plan.Output -Filter 'shard-*').Count | Should -Be 0
        Test-Path -LiteralPath (Join-Path $script:plan.Output 'suite-result.json') | Should -BeFalse
        $document = Read-Document $script:plan 'suite-plan.json'
        $document.Shards | Should -Be 2
        $document.Files | Should -Be 2
        (@($document.Plan | ForEach-Object { @($_.Files | ForEach-Object { $_.File }) -join ',' }) -join '|') | Should -Be 'a.Tests.ps1|b.Tests.ps1'
    }

    It 'refuses a directory without test files with exit code 1, and says why' {
        $run = $script:processRun.empty
        $run.ExitCode | Should -Be 1 -Because $run.Output
        $run.Output | Should -BeLike '*No *.Tests.ps1 files*'
        Test-Path -LiteralPath (Join-Path $script:empty.Output 'suite-result.json') | Should -BeFalse
    }

    It 'a slice runs its own files only, says which slice it is, and passes on its own containers; two slices hold every file once and add up' {
        $one = $script:processRun.sliceOne
        $two = $script:processRun.sliceTwo
        $one.ExitCode | Should -Be 0 -Because $one.Output
        $two.ExitCode | Should -Be 0 -Because $two.Output
        $one.Output | Should -BeLike '*Slice 1 of 2: 2 of 4 test files*'
        $two.Output | Should -BeLike '*Slice 2 of 2: 2 of 4 test files*'
        # Four files of equal weight: the split deals them out in turn, so slice 1 holds a and c, slice 2 holds b and d.
        $first = Read-Document $script:sliced
        $second = Read-Document $script:slicedTwo
        "$($first.Slice.Number) $($first.Slice.Count) $(@($first.Slice.Files) -join ',')" | Should -Be '1 2 a.Tests.ps1,c.Tests.ps1'
        "$($second.Slice.Number) $($second.Slice.Count) $(@($second.Slice.Files) -join ',')" | Should -Be '2 2 b.Tests.ps1,d.Tests.ps1'
        "$($first.Verdict) $($first.Containers) $($first.Files) $($first.Shards)" | Should -Be 'PASS 2 2 1'
        "$($second.Verdict) $($second.Containers) $($second.Files) $($second.Shards)" | Should -Be 'PASS 2 2 2' -Because 'a slice is split into shards like any run'
        Get-SummaryTotals $one.Output | Should -Be '2 0 0 0 0 2 2 1'
        Get-SummaryTotals $two.Output | Should -Be '6 0 2 0 0 8 2 2'

        # What the two runs wrote is what the merge reads: no failure, and the sums.
        $entries = @((Read-SuiteSliceResult -Path (Join-Path $script:sliced.Output 'suite-result.json')), (Read-SuiteSliceResult -Path (Join-Path $script:slicedTwo.Output 'suite-result.json')))
        $merge = Get-SuiteMerge -Slice $entries -File @(Get-SuiteTestFile -Directory $script:sliced.Tests) -SliceCount 2
        (@($merge.Failures | ForEach-Object { $_.Message }) -join '; ') | Should -Be ''
        "$($merge.Total.Passed) $($merge.Total.Skipped) $($merge.Total.Total) $($merge.Total.Containers)" | Should -Be '8 2 10 4'
    }

    It 'refuses a slice number beyond the count with exit code 1, before any shard starts or anything is written' {
        $run = $script:processRun.sliceBeyond
        $run.ExitCode | Should -Be 1 -Because $run.Output
        $run.Output | Should -BeLike '*Slice must be between 1 and 2, got 3*'
        $run.Output | Should -Not -BeLike '*stand-in shard*'
        Test-Path -LiteralPath $script:slicedBeyond.Output | Should -BeFalse
    }

    It '-MergeFrom adds the slices up without an engine: exit 0, one summary line, and the merged result' {
        $run = $script:processRun.merge
        $run.ExitCode | Should -Be 0 -Because $run.Output
        $run.Output | Should -BeLike '*`[slice 1 of 2`] PASS, 2 files*'
        $run.Output | Should -BeLike '*`[slice 2 of 2`] PASS, 1 files*'
        $run.Output | Should -Match '(?m)^Passed=10 Failed=0 Skipped=2 NotRun=0 Inconclusive=0 Total=12 Containers=3 Slices=2 Seconds=21\.0 SliceSeconds=10\.5,21\.0\s*$'
        $run.Output | Should -BeLike '*Suite passed*'
        $run.Output | Should -Not -BeLike '*stand-in shard*'
        $document = Read-Document $script:merged
        "$($document.Verdict) $($document.Passed) $($document.Total) $($document.Containers) $($document.Files) $($document.Slices) $(@($document.SliceResults).Count) $(@($document.Failures).Count)" | Should -Be 'PASS 10 12 3 3 2 2 0'
        Test-Path -LiteralPath (Join-Path $script:merged.Output 'suite-plan.json') | Should -BeFalse -Because 'a merge plans nothing'
    }

    It '-MergeFrom fails with exit code 1 when a slice is missing, names it, and still writes the result' {
        $run = $script:processRun.mergeShort
        $run.ExitCode | Should -Be 1 -Because $run.Output
        $run.Output | Should -BeLike '*FAIL `[SliceSet`] slice 2 of 2 is missing*'
        $run.Output | Should -BeLike '*FAIL `[SliceFiles`]*in no slice: b.Tests.ps1*'
        $run.Output | Should -BeLike '*Suite FAILED: 2 problem(s)*'
        (Read-Document $script:mergedShort).Verdict | Should -Be 'FAIL'
    }

    It 'refuses -UpdateTimings together with -PlanOnly with exit code 1, before it writes anything' {
        $run = $script:processRun.refuse
        $run.ExitCode | Should -Be 1 -Because $run.Output
        $run.Output | Should -BeLike '*cannot be combined with -PlanOnly*'
        Test-Path -LiteralPath $script:refuse.Output | Should -BeFalse
    }

    It 'stops a shard that outlives -TimeoutSeconds, fails the run for it, and leaves no process behind' {
        $run = $script:processRun.sleeper
        $run.ExitCode | Should -Be 1 -Because $run.Output
        (Get-FailureChecks $script:sleeper) | Should -Be 'ContainerCount,ShardResult,ShardTimeout' -Because 'a stopped shard is a timeout, not also an exit code'
        $timeout = @((Read-Document $script:sleeper).Failures | Where-Object { $_.Check -eq 'ShardTimeout' })
        $timeout[0].Message | Should -BeLike '*still running after 1 s*'
        $shardPid = [int](Get-Content -LiteralPath (Join-Path $script:sleeper.Output 'shard-1.pid') -Raw)
        try {
            Get-Process -Id $shardPid -ErrorAction SilentlyContinue | Should -BeNullOrEmpty -Because 'the stopped shard must not keep running after the runner has returned'
        } finally {
            Stop-Process -Id $shardPid -Force -ErrorAction SilentlyContinue
        }
    }
}
