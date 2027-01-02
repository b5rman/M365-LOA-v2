#Requires -Version 7.2
<#
.SYNOPSIS
    Runs the Pester suite as balanced shards in parallel child processes, and fails on anything that is not a clean pass.
.DESCRIPTION
    The test files under -Path are split into -Shards groups of about equal expected length: longest
    file first, each onto the shard with the least time so far, using the seconds in -TimingsPath and,
    for a file that is not listed there, an estimate from its size. Each shard runs in its own pwsh
    process (tools/LoaSuite.Worker.ps1: the Pester version -PesterVersion names, the shard's files, one
    NUnit XML and one small JSON result) and the runner waits for all of them. What is decided and
    written, as opposed to started and waited for, lives in tools/LoaSuite.psm1.

    Before any shard starts, the runner checks that this PowerShell can run the chosen Pester (Pester 6
    needs PowerShell 7.4) and that the version is installed, and stops with a message when either is not
    so. It also creates the registry key under which Pester keeps its TestRegistry, which two shards
    starting at the same moment on a fresh machine would otherwise race to create, and stops when it
    cannot. Each shard's result records the Pester that actually ran it; suite-result.json carries those and a
    receipt of the run: the engine asked for and where it was found, the PowerShell version, the commit
    the tests ran on, a hash of any tracked changes on top of it, the number of untracked files, and
    the command line.

    The run passes only when every one of these checks holds; each failed check is printed as
    'FAIL [Check] ...' and recorded in suite-result.json:
      ShardExit          a shard process exited with a non-zero code (a crash, a lost process, a module
                         that would not import)
      ShardTimeout       a shard was still running after -TimeoutSeconds and was stopped
      ShardResult        a shard wrote no result, or one that cannot be read or lacks a field
      PesterEngine       a shard ran another Pester than -PesterVersion, had a second Pester loaded after
                         its run, or did not say which Pester ran it
      PesterVerdict      Pester called a shard's run anything but Passed
      ContainerNotPassed a test file (container) did not pass: its result is not Passed or Skipped
                         (a parse failure, a file in which no test was found), OR it carries an error
                         record. Pester 5.7.1 reports a Describe that throws after its tests were
                         registered as a Passed container with the error only in its error record, and
                         counts no failed test for any discovery failure, so a bare FailedCount of 0
                         proves nothing
      TestsFailed        at least one test failed
      TestsNotRun        a test was discovered but has no result (not run, or inconclusive)
      ContainerCount     the containers the shards reported are not exactly the test files found

    Every file found must come back as exactly one container, and the totals are summed over the
    shards, so -Shards 1 gives the totals a single Invoke-Pester over the same files gives.

    Everything lands in -OutputDirectory: suite-plan.json (the split), shard-N.xml (NUnit),
    shard-N.json (the shard's result), shard-N.log and shard-N.err.log (its console output),
    shard-N.job.json, shard-N.pid, and suite-result.json (totals, the receipt, per-shard figures with
    the Pester each shard ran, failures). Stale files of those names are deleted first, so an earlier
    run's result is never read as this one's.
.PARAMETER Shards
    How many shards to run side by side (default 3, minimum 1). Never more than the number of test
    files. Use 1 while something else is using the machine heavily, e.g. the two-process seat sweep.
.PARAMETER Path
    The directory searched, recursively, for *.Tests.ps1 files. Defaults to tests below the repository.
.PARAMETER OutputDirectory
    Where the plan, the results and the logs go. Defaults to output/test-shards below the repository.
.PARAMETER TimingsPath
    The per-file seconds. Defaults to tools/LoaSuite.Timings.psd1 next to this script. A file that is
    missing or unreadable only costs balance: every file is then estimated from its size, with a warning.
.PARAMETER TimeoutSeconds
    How long one shard may run before it is stopped and the run fails (default 2700, 45 minutes). The slowest
    shard takes 8 to 10 minutes on a quiet machine, but two suites and a seat sweep can share this one: on
    2026-12-16 the former limit of 1500 stopped four runs in which no test had failed. The job's
    timeout-minutes in .github/workflows/pester.yml must stay above it (tests/LoaSuite.Tests.ps1).
.PARAMETER PesterVersion
    The Pester every shard runs, as a release version of three numbers (default 5.7.1). It must be
    installed; nothing is installed for you. Each shard imports exactly that version in a fresh
    process. -PlanOnly runs nothing, so it does not need the engine.
.PARAMETER PinnedModule
    Modules every shard imports at an exact version, after Pester and in the order given, as
    Name=Version. The shards start with nothing loaded, so the pins the calling process loaded are
    not inherited; list the ones the suite needs. Pester cannot be pinned here: -PesterVersion
    chooses it.
.PARAMETER WorkerPath
    The script that runs one shard. Defaults to tools/LoaSuite.Worker.ps1 next to this script; the
    parameter exists so the runner can be tested against a stand-in worker.
.PARAMETER Slice
    Run one slice of the suite only: slice -Slice of -SliceCount (both are needed). The test files are split into
    -SliceCount groups by the same rule that fills the shards, and this run takes group number -Slice, splits it
    into -Shards shards and judges it by all the checks above, over its own files. suite-result.json then
    carries a Slice entry (its number, the count and its files). For a CI run spread over several small machines:
    every job runs one slice, and a last job adds them up with -MergeFrom. Not with -UpdateTimings.
.PARAMETER SliceCount
    How many slices the suite is split into. With -MergeFrom: how many slices to expect (optional).
.PARAMETER MergeFrom
    Adds up the slices of one run and runs nothing: reads every suite-result.json below this directory (each
    slice's in a folder of its own), and passes only when the slices are exactly 1..n once each, ran the same
    commit and Pester, each passed, and together hold every test file under -Path exactly once (checks
    SliceResult, SliceSet, SliceSource, SliceVerdict, SliceFiles). Prints one line per slice and a summary line
    with the same leading fields as a run's own, and writes the merged suite-result.json to -OutputDirectory,
    which must not lie inside this directory. Needs no Pester.
.PARAMETER UpdateTimings
    After a run in which every check passed, rewrite -TimingsPath from the seconds measured per file
    (every file found, the whole directory). A run that failed leaves the file alone.
.PARAMETER PlanOnly
    Write and print the split, run nothing, exit 0.
.OUTPUTS
    Exit code 0 when every check passed; 1 when any failed or the runner itself could not run.
.EXAMPLE
    ./tools/Invoke-LoaSuite.ps1
    The whole suite in three shards.
.EXAMPLE
    ./tools/Invoke-LoaSuite.ps1 -Shards 1
    The whole suite in one process: the same totals, the checks of the sharded run.
.EXAMPLE
    ./tools/Invoke-LoaSuite.ps1 -PlanOnly -Shards 4
    Show how the files would be split four ways.
.EXAMPLE
    ./tools/Invoke-LoaSuite.ps1 -PesterVersion 6.2.0 -OutputDirectory output/test-shards-6.2.0
    The whole suite under another installed Pester, into a directory of its own.
#>
[CmdletBinding()]
param(
    [ValidateRange(1, [int]::MaxValue)][int]$Shards = 3,
    [string]$Path = (Join-Path (Split-Path -Parent $PSScriptRoot) 'tests'),
    [string]$OutputDirectory = (Join-Path (Split-Path -Parent $PSScriptRoot) 'output/test-shards'),
    [string]$TimingsPath = (Join-Path $PSScriptRoot 'LoaSuite.Timings.psd1'),
    [ValidateRange(1, [int]::MaxValue)][int]$TimeoutSeconds = 2700,
    [string]$PesterVersion = '5.7.1',
    [string[]]$PinnedModule = @(),
    [string]$WorkerPath = (Join-Path $PSScriptRoot 'LoaSuite.Worker.ps1'),
    [switch]$UpdateTimings,
    [switch]$PlanOnly,
    [ValidateRange(0, [int]::MaxValue)][int]$Slice = 0,
    [ValidateRange(0, [int]::MaxValue)][int]$SliceCount = 0,
    [string]$MergeFrom = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'LoaSuite.psm1') -Force -DisableNameChecking
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$script:LogTailLines = 15

function ConvertTo-FullPath {
    param([Parameter(Mandatory)][string]$Value)
    return [System.IO.Path]::GetFullPath($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Value))
}

function Write-SuitePlan {
    param(
        [Parameter(Mandatory)][object[]]$Plan,
        [Parameter(Mandatory)][string]$TimingsFile,
        [Parameter(Mandatory)][string]$Directory
    )
    $document = Get-SuitePlanDocument -Plan $Plan -TimingsFile $TimingsFile
    [System.IO.File]::WriteAllText((Join-Path $Directory 'suite-plan.json'), ($document | ConvertTo-Json -Depth 6), $utf8NoBom)
    Write-Host "Suite plan: $($document.Files) test files in $($Plan.Count) shard(s)"
    foreach ($shardPlan in $Plan) {
        Write-Host "  shard $($shardPlan.Shard): $($shardPlan.Files.Count) files, about $(Format-Duration $shardPlan.EstimatedSeconds) s"
    }
}

# -- the shard processes -----------------------------------------------------------------------

function Invoke-SuiteShard {
    param(
        [Parameter(Mandatory)]$Plan,
        [Parameter(Mandatory)][string]$Directory,
        [Parameter(Mandatory)][string]$Worker,
        [Parameter(Mandatory)][string]$Engine,
        [AllowEmptyCollection()][object[]]$Pin = @()
    )
    $number = $Plan.Shard
    $paths = @{
        Job = Join-Path $Directory "shard-$number.job.json"
        Xml = Join-Path $Directory "shard-$number.xml"
        Result = Join-Path $Directory "shard-$number.json"
        Log = Join-Path $Directory "shard-$number.log"
        ErrorLog = Join-Path $Directory "shard-$number.err.log"
        ProcessId = Join-Path $Directory "shard-$number.pid"
    }
    $job = [ordered]@{
        Shard = $number
        Files = @($Plan.Files | ForEach-Object { $_.FullPath })
        XmlPath = $paths.Xml
        ResultPath = $paths.Result
        PesterVersion = $Engine
        PinnedModules = @($Pin | ForEach-Object { [ordered]@{ Name = $_.Name; Version = $_.Version } })
    }
    [System.IO.File]::WriteAllText($paths.Job, ($job | ConvertTo-Json -Depth 4), $utf8NoBom)
    # Start-Process joins the elements with spaces and quotes none of them: a path with a space is quoted here.
    $arguments = @('-NoProfile', '-NonInteractive', '-File', "`"$Worker`"", '-JobPath', "`"$($paths.Job)`"")
    $process = Start-Process -FilePath ([System.Environment]::ProcessPath) -ArgumentList $arguments `
        -WorkingDirectory (Get-Location -PSProvider FileSystem).ProviderPath `
        -RedirectStandardOutput $paths.Log -RedirectStandardError $paths.ErrorLog -PassThru -NoNewWindow
    [System.IO.File]::WriteAllText($paths.ProcessId, [string]$process.Id, $utf8NoBom)
    Write-Host "[shard $number] started (pid $($process.Id)): $($Plan.Files.Count) files, about $(Format-Duration $Plan.EstimatedSeconds) s"
    return [pscustomobject]@{
        Shard = $number; Plan = $Plan; Process = $process; Started = [DateTime]::UtcNow; Seconds = 0.0
        ExitCode = $null; TimedOut = $false; Paths = $paths; ResultPath = $paths.Result; Result = $null; Problem = ''
    }
}

function Invoke-SuiteRun {
    param(
        [Parameter(Mandatory)][object[]]$Plan,
        [Parameter(Mandatory)][string]$Directory,
        [Parameter(Mandatory)][string]$Worker,
        [Parameter(Mandatory)][string]$Engine,
        [AllowEmptyCollection()][object[]]$Pin,
        [Parameter(Mandatory)][int]$Limit
    )
    $started = [System.Collections.Generic.List[object]]::new()
    try {
        foreach ($shardPlan in $Plan) {
            $started.Add((Invoke-SuiteShard -Plan $shardPlan -Directory $Directory -Worker $Worker -Engine $Engine -Pin $Pin))
        }
        Wait-SuiteShard -Running $started.ToArray() -Limit $Limit
    } finally {
        # Whatever ended the wait (a timeout, an error, Ctrl+C), no shard is left running as an orphan.
        foreach ($shard in $started) { Close-SuiteShard -Shard $shard }
    }
    foreach ($shard in $started) {
        $read = Read-ShardResult -ResultPath $shard.ResultPath
        $shard.Result = $read.Result
        $shard.Problem = $read.Problem
    }
    return $started.ToArray()
}

function Write-ShardReport {
    param([Parameter(Mandatory)]$Shard)
    $label = "[shard $($Shard.Shard)]"
    if ($null -eq $Shard.Result) {
        Write-Host "$label no result; the end of its output follows (full logs: $($Shard.Paths.Log), $($Shard.Paths.ErrorLog))"
        foreach ($log in @($Shard.Paths.ErrorLog, $Shard.Paths.Log)) {
            if (Test-Path -LiteralPath $log -PathType Leaf) {
                foreach ($line in @(Get-Content -LiteralPath $log -Tail $script:LogTailLines)) { Write-Host "  | $line" }
            }
        }
        return
    }
    $result = $Shard.Result
    Write-Host ("{0} {1} files, {2} s: Passed={3} Failed={4} Skipped={5} NotRun={6} Inconclusive={7} Containers={8}" -f `
            $label, $Shard.Plan.Files.Count, (Format-Duration $Shard.Seconds), $result.Passed, $result.Failed, $result.Skipped, $result.NotRun, $result.Inconclusive, $result.Containers.Count)
    foreach ($line in $result.Failures) { Write-Host "  $label $line" }
}

# -- main --------------------------------------------------------------------------------------

try {
    Assert-SuiteRequest -UpdateTimings:$UpdateTimings -PlanOnly:$PlanOnly -Slice $Slice -SliceCount $SliceCount -MergeFrom $MergeFrom
    $testRoot = ConvertTo-FullPath $Path
    $outputRoot = ConvertTo-FullPath $OutputDirectory

    if ($MergeFrom) {
        # Adds up what the slices of one run wrote. Nothing is run, so no engine is needed or looked for.
        $mergeRoot = ConvertTo-FullPath $MergeFrom
        if (-not (Test-Path -LiteralPath $mergeRoot -PathType Container)) { throw "Slice results directory not found: $mergeRoot" }
        $separator = [System.IO.Path]::DirectorySeparatorChar
        if (($outputRoot.TrimEnd($separator) + $separator).StartsWith($mergeRoot.TrimEnd($separator) + $separator, [System.StringComparison]::OrdinalIgnoreCase)) {
            throw "-OutputDirectory ($outputRoot) lies inside -MergeFrom ($mergeRoot): the merged result would be read as a slice the next time."
        }
        $suiteFiles = @(Get-SuiteTestFile -Directory $testRoot)
        $entries = @(Get-ChildItem -LiteralPath $mergeRoot -Filter 'suite-result.json' -File -Recurse | Sort-Object -Property FullName | ForEach-Object { Read-SuiteSliceResult -Path $_.FullName })
        $merge = Get-SuiteMerge -Slice $entries -File $suiteFiles -SliceCount $SliceCount
        [void][System.IO.Directory]::CreateDirectory($outputRoot)
        [System.IO.File]::WriteAllText((Join-Path $outputRoot 'suite-result.json'), ((Get-SuiteMergeDocument -Merge $merge -FileCount $suiteFiles.Count) | ConvertTo-Json -Depth 6), $utf8NoBom)
        foreach ($document in $merge.Slices) {
            Write-Host ("[slice {0} of {1}] {2}, {3} files, {4} s: Passed={5} Failed={6} Skipped={7} NotRun={8} Inconclusive={9} Containers={10}" -f `
                    $document.Number, $document.Count, $document.Verdict, @($document.FileKeys).Count, (Format-Duration $document.Seconds),
                $document.Passed, $document.Failed, $document.Skipped, $document.NotRun, $document.Inconclusive, $document.Containers)
        }
        foreach ($failure in $merge.Failures) { Write-Host "FAIL [$($failure.Check)] $($failure.Message)" }
        Write-Host (Format-SuiteMergeSummary -Merge $merge)
        if (@($merge.Failures).Count -gt 0) {
            Write-Host "Suite FAILED: $(@($merge.Failures).Count) problem(s). Results: $outputRoot"
            exit 1
        }
        Write-Host "Suite passed. Results: $outputRoot"
        exit 0
    }

    $engine = ConvertTo-PesterVersion $PesterVersion
    $timingsFull = ConvertTo-FullPath $TimingsPath
    $workerFull = ConvertTo-FullPath $WorkerPath
    $pins = @(ConvertTo-PinList -Spec $PinnedModule)
    if (-not $PlanOnly -and -not (Test-Path -LiteralPath $workerFull -PathType Leaf)) { throw "Worker script not found: $workerFull" }
    # The host preflight, before anything is written: a host that cannot run the engine, or an engine that is not
    # installed, would otherwise only show up as every shard failing at its import.
    $enginePath = ''
    if (-not $PlanOnly) {
        $hostVersion = [version]::new($PSVersionTable.PSVersion.Major, $PSVersionTable.PSVersion.Minor, $PSVersionTable.PSVersion.Patch)
        $enginePath = Assert-PesterEngine -PesterVersion $engine -HostVersion $hostVersion -Available @(Get-Module -ListAvailable -Name Pester)
        Initialize-PesterRegistryKey
    }

    $files = @(Get-SuiteTestFile -Directory $testRoot)
    $timing = Get-SuiteTiming -TimingsFile $timingsFull
    if ($timing.Problem) { Write-Warning "Timings: $($timing.Problem). A file without a usable timing is estimated from its size." }
    $sliceInfo = $null
    if ($SliceCount -gt 0) {
        # From here on the run is about this slice's files only: the split, the shards, the container check, the result.
        $suiteFileCount = $files.Count
        $files = @(Get-SuiteSlice -File $files -Timing $timing -Slice $Slice -SliceCount $SliceCount)
        $sliceInfo = [ordered]@{ Number = $Slice; Count = $SliceCount; Files = @($files | ForEach-Object { $_.Key }) }
        Write-Host "Slice $Slice of ${SliceCount}: $($files.Count) of $suiteFileCount test files"
    }
    $plan = @(Get-SuitePlan -File $files -Timing $timing -ShardCount $Shards)
    if ($plan.Count -lt $Shards) { Write-Host "Only $($files.Count) test file(s): running $($plan.Count) shard(s), not $Shards." }

    [void][System.IO.Directory]::CreateDirectory($outputRoot)
    Clear-SuiteOutput -Directory $outputRoot
    Write-SuitePlan -Plan $plan -TimingsFile $timingsFull -Directory $outputRoot
    if ($PlanOnly) { exit 0 }

    $source = Get-SuiteSourceReceipt -Directory $testRoot
    $receipt = [ordered]@{
        PesterRequested = $engine
        PesterPath = $enginePath
        PowerShell = $PSVersionTable.PSVersion.ToString()
        Commit = $source.Commit
        TrackedChangesSha256 = $source.TrackedChangesSha256
        UntrackedFiles = $source.UntrackedFiles
        SourceNote = $source.Note
        CommandLine = [System.Environment]::CommandLine
    }
    Write-Host (Format-SuiteReceipt -Receipt $receipt)

    $wall = [System.Diagnostics.Stopwatch]::StartNew()
    $shardRuns = @(Invoke-SuiteRun -Plan $plan -Directory $outputRoot -Worker $workerFull -Engine $engine -Pin $pins -Limit $TimeoutSeconds)
    $wall.Stop()

    $failures = [System.Collections.Generic.List[object]]::new()
    foreach ($shardRun in $shardRuns) {
        foreach ($failure in @(Get-ShardFailure -Shard $shardRun -TestRoot $testRoot -TimeoutSeconds $TimeoutSeconds -PesterVersion $engine)) { $failures.Add($failure) }
    }
    foreach ($failure in @(Get-ContainerCountFailure -Shard $shardRuns -File $files -TestRoot $testRoot)) { $failures.Add($failure) }
    $total = Get-SuiteTotal -Shard $shardRuns
    $document = Get-SuiteResultDocument -Total $total -Shard $shardRuns -Failure $failures.ToArray() -WallSeconds $wall.Elapsed.TotalSeconds -FileCount $files.Count -Receipt $receipt -Slice $sliceInfo
    [System.IO.File]::WriteAllText((Join-Path $outputRoot 'suite-result.json'), ($document | ConvertTo-Json -Depth 6), $utf8NoBom)

    foreach ($shardRun in $shardRuns) { Write-ShardReport -Shard $shardRun }
    foreach ($failure in $failures) { Write-Host "FAIL [$($failure.Check)] $($failure.Message)" }
    Write-Host (Format-SuiteSummary -Total $total -ShardCount $shardRuns.Count -WallSeconds $wall.Elapsed.TotalSeconds -ShardSeconds @($shardRuns | ForEach-Object { [double]$_.Seconds }))

    if ($UpdateTimings) {
        $saved = Save-SuiteTiming -TimingsFile $timingsFull -Measured (Get-MeasuredDuration -Shard $shardRuns -File $files) -Timing $timing `
            -ShardCount $shardRuns.Count -FailureCount $failures.Count -LogicalCpu ([System.Environment]::ProcessorCount) `
            -Date (Get-Date).ToString('yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture)
        if ($saved) { Write-Host "Timings written: $timingsFull" } else { Write-Host 'Timings NOT updated: the run did not pass.' }
    }
    if ($failures.Count -gt 0) {
        Write-Host "Suite FAILED: $($failures.Count) problem(s). Results: $outputRoot"
        exit 1
    }
    Write-Host "Suite passed. Results: $outputRoot"
    exit 0
} catch {
    Write-Error "Invoke-LoaSuite could not complete: $($_.Exception.Message)" -ErrorAction Continue
    exit 1
}
