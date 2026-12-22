#Requires -Version 7.2
<#
.SYNOPSIS
    Differential seat sweep: the implementer gate for any change that decides a euro figure.
.DESCRIPTION
    Runs the FULL scenario set over a grid of synthetic seats on TWO trees -- a baseline
    (a worktree, an extracted archive, or a git ref exported on the spot) and the candidate
    (the working tree by default) -- and classifies every difference:

      * per seat: the row's savings and compliance cost, the Savings Breakdown, All Tags, the
        primary category and tier, and per rec tag | tier | savings | confidence | priority |
        FlaggedSkus | hatch | text hash;
      * rows higher / lower with euro totals, grouped into (shape, stack, from, to) classes;
      * recs added / removed / changed by tag, each attributed to the scenario file(s) that can
        emit it and whether that file changed between the trees;
      * invariants: no row above its AnnualCost; every Tier-1 GUEST_REVIEW figure equals the
        AnnualCost; no rec added, removed or changed in an untouched scenario file that runs
        before every touched one (it cannot be a priorResults cascade; advisory when a shared
        module or catalogue file changed); no scenario error;
      * review items: a rec that moved in an untouched file running after a touched scenario
        (a possible cascade, to be explained in the PR); a Savings Breakdown that newly
        over-sums the AnnualCost; a Tier-1 figure below the AnnualCost on a producer other
        than 125; and every removal claim newly co-fired beside a booked card, in the line
        form of the same-seat matrix guard's offender list ('<seat>: A -> B (x beside y Pn)',
        figures to two decimals).

    The report -- seat-sweep.md and seat-sweep.json, next to the two per-tree runs and their
    logs -- is part of a money change's definition of done: the implementer attaches it to the
    PR. It is not a reviewer tool.

    Each tree is swept in its own pwsh: the classes must come from THAT tree's Classes.psm1,
    which `using module` binds at parse time, so this script writes a two-line wrapper per tree
    and runs tools/SeatSweep.Worker.ps1 -- always the copy next to this script, whichever tree
    it sweeps -- through it. The two trees run in parallel unless -Sequential. With
    -WorkersPerTree N each tree is swept by N workers, each taking every N-th seat of the grid,
    and the N runs are put back together (Merge-SeatSweepSlices) before anything is compared.
.PARAMETER BaselinePath
    The baseline tree (any directory with modules\, scenarios\ and the two catalogue files).
.PARAMETER BaselineRef
    Instead of a path: a git ref of the candidate repository (master, a tag, a SHA), exported
    with `git archive` into the output directory and swept from there.
.PARAMETER BaselineRunPath
    A run JSON of the baseline tree from an earlier sweep: the baseline is then read from it and no baseline worker
    starts. The CALLER vouches that it is the same grid, the same sweep code and the same swept files, made the same
    day (tools/SeatSweep.Ci.ps1 keys its store on exactly that).
.PARAMETER CandidatePath
    The candidate tree. Defaults to the repository this script lives in.
.PARAMETER GridPath
    The grid data file. Defaults to tools\SeatSweep.Grid.psd1 next to this script.
.PARAMETER OutputDirectory
    Where the runs, logs and the report go. Defaults to <candidate>\output\seat-sweep\<stamp>.
.PARAMETER Families
    Subset filters: sweep only these families / PstnData states / shape names / stacks
    (a stack is its partnumbers joined with '+', e.g. 'ENTERPRISEPACK+WIN10_PRO_ENT_SUB').
    A name not in the grid is an error, never a silent empty sweep.
    The full grid includes sparse policy controls. Filtered runs cover the
    Cartesian grid unless -Shapes explicitly names a scope control. Each
    control uses its specified family and stack with measured PSTN.
.PARAMETER Sequential
    Run the workers one after the other instead of side by side.
.PARAMETER WorkersPerTree
    Workers per tree (default 1). Each worker is one single-threaded pwsh, so the default uses
    two logical processors; N workers per tree use 2 x N. Each worker takes every N-th seat of
    the grid (the expensive shapes spread evenly) and the slices are interleaved back into the
    grid's order, so the report is the one a single worker per tree gives. Each worker holds its
    own runs in memory (several hundred MB on the full grid), and the timeout applies to each.
    Two threads of one core share it: past the physical cores a worker adds less than a core.
.PARAMETER WorkerPriority
    The scheduling priority of every worker: BelowNormal (the default), Idle or Normal. A sweep keeps
    one logical processor busy per worker for its whole run; below normal, whatever else the machine
    runs (an editor, a test suite, another CI job) gets the processor first and the sweep takes the
    time left over, so a machine stays usable while it sweeps. Normal gives the sweep full speed.
    The result does not depend on it.
.PARAMETER TimeoutSeconds
    Per-worker wall-clock limit (default 3600).
.PARAMETER MaxRows
    Cap on every class or line list in the markdown (the JSON keeps everything).
.PARAMETER PassThru
    Return the diff object (Compare-SeatSweepRuns's result plus an 'outputs' property).
.OUTPUTS
    Exit code 0 on a PASS verdict, 2 on FAIL (the report files and the -PassThru object are
    written first), 1 when the sweep itself could not run (a throw). A caller chaining the
    sweep with && or reading $LASTEXITCODE sees a failed invariant.
.EXAMPLE
    ./tools/Invoke-SeatSweep.ps1 -BaselineRef master
    The whole grid, master vs the working tree; runtime depends on the machine.
.EXAMPLE
    ./tools/Invoke-SeatSweep.ps1 -BaselinePath D:\M365-LOA-v2-wtN -Shapes gMbx,gNoMbxCa -Stacks SPE_E3
    A quick subset against another worktree.
.EXAMPLE
    ./tools/Invoke-SeatSweep.ps1 -BaselineRef master -WorkersPerTree ([Math]::Max(1, [Math]::Floor(([Environment]::ProcessorCount - 1) / 2)))
    The whole grid on every logical processor but one.
#>
[CmdletBinding(DefaultParameterSetName = 'Path')]
param(
    [Parameter(Mandatory, ParameterSetName = 'Path')][string]$BaselinePath,
    [Parameter(Mandatory, ParameterSetName = 'Ref')][string]$BaselineRef,
    [string]$CandidatePath = (Split-Path -Parent $PSScriptRoot),
    [string]$BaselineRunPath,
    [string]$GridPath = (Join-Path $PSScriptRoot 'SeatSweep.Grid.psd1'),
    [string]$OutputDirectory,
    [string]$BaselineLabel,
    [string]$CandidateLabel,
    [string[]]$Families,
    # Strings, parsed below: a [bool[]] parameter binds the command-line text 'false' as $true
    # (any non-empty string is true), so `-PstnData false` would silently sweep the wrong half.
    [string[]]$PstnData,
    [string[]]$Shapes,
    [string[]]$Stacks,
    [switch]$Sequential,
    [ValidateRange(1, 64)][int]$WorkersPerTree = 1,
    [ValidateSet('Idle', 'BelowNormal', 'Normal')][string]$WorkerPriority = 'BelowNormal',
    [int]$TimeoutSeconds = 3600,
    [int]$MaxRows = 40,
    [switch]$PassThru
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
Import-Module (Join-Path $PSScriptRoot 'SeatSweep.Compare.psm1') -Force

function Test-SweepTree {
    param([string]$Path, [string]$What)
    # The two catalogue files live in data\ (the root-folder move, PR #381). A tree from before that move keeps them at
    # its root and is refused here by name: the sweep against such a tree was the first release's job, done once.
    $needed = @('modules\Classes.psm1', 'modules\Helpers.psm1', 'modules\ScenarioEngine.psm1', 'modules\OutputWriter.psm1',
                'scenarios', 'data\M365SkuData.json', 'data\M365SkuPricing.csv')
    $missing = @($needed | Where-Object { -not (Test-Path (Join-Path $Path $_)) })
    if ($missing.Count -gt 0) { throw "$What tree $Path is missing: $($missing -join ', ')" }
}

$pstnStates = @()
foreach ($p in @($PstnData | Where-Object { $null -ne $_ })) {
    $parsed = $false
    if (-not [bool]::TryParse([string]$p, [ref]$parsed)) { throw "PstnData must be true or false, got '$p'" }
    $pstnStates += $parsed
}

$workerPath = Join-Path $PSScriptRoot 'SeatSweep.Worker.ps1'
$scannerPath = Join-Path (Join-Path (Split-Path -Parent $PSScriptRoot) 'tests') 'ScenarioTagScanner.psm1'
foreach ($p in @($workerPath, $scannerPath, $GridPath)) { if (-not (Test-Path $p)) { throw "Required file not found: $p" } }

$candidateRoot = (Resolve-Path $CandidatePath).Path
Test-SweepTree -Path $candidateRoot -What 'Candidate'
$gridFull = (Resolve-Path $GridPath).Path

if (-not $OutputDirectory) {
    $OutputDirectory = Join-Path (Join-Path (Join-Path $candidateRoot 'output') 'seat-sweep') ([DateTime]::Now.ToString('yyyyMMdd_HHmmss'))
}
New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
$outDir = (Resolve-Path $OutputDirectory).Path

if ($PSCmdlet.ParameterSetName -eq 'Ref') {
    # git archive -> zip -> extract: a byte pipeline through PowerShell would not survive.
    $zip = Join-Path $outDir 'baseline.zip'
    $baselineRoot = Join-Path $outDir 'baseline'
    & git -C $candidateRoot archive --format=zip -o $zip $BaselineRef
    if ($LASTEXITCODE -ne 0) { throw "git archive $BaselineRef failed (exit $LASTEXITCODE) in $candidateRoot" }
    Expand-Archive -Path $zip -DestinationPath $baselineRoot -Force
    Remove-Item -Path $zip -Force
    if (-not $BaselineLabel) { $BaselineLabel = $BaselineRef }
} else {
    $baselineRoot = (Resolve-Path $BaselinePath).Path
    if (-not $BaselineLabel) { $BaselineLabel = Split-Path -Leaf $baselineRoot }
}
Test-SweepTree -Path $baselineRoot -What 'Baseline'
if ($BaselineRunPath -and -not (Test-Path -LiteralPath $BaselineRunPath -PathType Leaf)) { throw "Baseline run not found: $BaselineRunPath" }
if (-not $CandidateLabel) { $CandidateLabel = Split-Path -Leaf $candidateRoot }

# -SkipLimitCheck (PowerShell 7.2, hence the #Requires line): the grid is past the data-file size cap
# Import-PowerShellDataFile applies by default, so it loads only with the switch. The switch lifts the
# cap only; the file is still read as data and never run (the grid header, THE SIZE LIMIT).
$grid = Import-PowerShellDataFile -Path $gridFull -SkipLimitCheck
# Unmeasured is not zero: a grid without removal tags would make the co-fire pass look for
# nothing and report "0 new pairs" as if it had checked. Refuse it.
$removalTags = @()
if ($grid.ContainsKey('RemovalTags')) { $removalTags = @($grid.RemovalTags | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) }) }
if ($removalTags.Count -eq 0) { throw "The grid $gridFull declares no RemovalTags; the co-fire claim pass would silently report nothing (keep the list in lockstep with the matrix guard's `$ssmRemovalTags)" }

# -- one job, one wrapper, one child per tree --
function New-SweepJob {
    # -SliceCount 1 is the whole tree in one worker, with the file names of every earlier run; a slice of N adds its number to
    # each name (job-baseline-2.json, worker-baseline-2.log, ...) and to the label printed here, never to the label in the run.
    param([string]$Side, [string]$Root, [string]$Label, [int]$SliceIndex = 0, [int]$SliceCount = 1)
    $name = $Side; $shown = $Label
    if ($SliceCount -gt 1) { $name = "$Side-$($SliceIndex + 1)"; $shown = "$Label $($SliceIndex + 1)/$SliceCount" }
    $jobPath = Join-Path $outDir "job-$name.json"
    $runPath = Join-Path $outDir "run-$name.json"
    $wrapperPath = Join-Path $outDir "wrapper-$name.ps1"
    # An unset filter is an EMPTY list, never @($null): '[null]' would read as a filter that
    # names nothing and the worker refuses it (measured on the first unfiltered run).
    $asList = { param($v) if ($null -eq $v) { return , @() } return , @($v | Where-Object { $null -ne $_ }) }
    $job = [ordered]@{
        Root = $Root; GridPath = $gridFull; OutPath = $runPath; Label = $Label; ScannerPath = $scannerPath
        Families = (& $asList $Families); PstnData = (& $asList $pstnStates); Shapes = (& $asList $Shapes); Stacks = (& $asList $Stacks)
        SliceIndex = $SliceIndex; SliceCount = $SliceCount
    }
    [System.IO.File]::WriteAllText($jobPath, ($job | ConvertTo-Json -Depth 4), $utf8NoBom)
    $classes = Join-Path $Root 'modules\Classes.psm1'
    # The paths land inside single-quoted PowerShell literals: an apostrophe in a directory
    # name (O'Brien) must be doubled or the wrapper does not parse.
    $q = { param([string]$s) $s -replace "'", "''" }
    $wrapper = @(
        "using module '$(& $q $classes)'",
        "& '$(& $q $workerPath)' -JobPath '$(& $q $jobPath)'",
        'exit $LASTEXITCODE'
    ) -join "`r`n"
    [System.IO.File]::WriteAllText($wrapperPath, $wrapper + "`r`n", $utf8NoBom)
    return [PSCustomObject]@{
        Side = $Side; Root = $Root; Label = $shown; Wrapper = $wrapperPath; Run = $runPath
        Log = (Join-Path $outDir "worker-$name.log"); ErrLog = (Join-Path $outDir "worker-$name.err.log")
        PidFile = (Join-Path $outDir "worker-$name.pid"); Process = $null; Started = $null
    }
}

function Start-SweepJob {
    param($Job)
    $Job.Started = [DateTime]::UtcNow
    # -ArgumentList joins the elements with spaces and quotes none of them: a wrapper path with
    # a space (any output directory under a path with one) is quoted here or it splits.
    $Job.Process = Start-Process -FilePath 'pwsh' -ArgumentList @('-NoProfile', '-NonInteractive', '-File', "`"$($Job.Wrapper)`"") `
        -RedirectStandardOutput $Job.Log -RedirectStandardError $Job.ErrLog -PassThru -NoNewWindow
    [System.IO.File]::WriteAllText($Job.PidFile, "$($Job.Process.Id)", $utf8NoBom)
    # Lowered right after the start (Start-Process takes no priority), and read back for the log line. A worker that has
    # already exited, or a system that refuses the change, costs the sweep nothing but speed: a warning, never a failure.
    $priority = 'unchanged'
    try {
        $Job.Process.PriorityClass = [System.Diagnostics.ProcessPriorityClass]$WorkerPriority
        $priority = [string]$Job.Process.PriorityClass
    } catch { Write-Warning "[$($Job.Label)] could not set priority $WorkerPriority on worker pid $($Job.Process.Id): $($_.Exception.Message)" }
    Write-Host "[$($Job.Label)] worker started (pid $($Job.Process.Id), priority $priority) on $($Job.Root)"
}

function Stop-SweepJobs {
    # Runs in the finally below: whatever aborted the sweep (a failed sibling, a timeout, Ctrl+C),
    # no worker is left running as an orphan. Kill then wait, so the caller can rely on it.
    param($Jobs)
    foreach ($j in $Jobs) {
        if ($null -eq $j.Process) { continue }
        try {
            if (-not $j.Process.HasExited) {
                Write-Host "[$($j.Label)] stopping worker (pid $($j.Process.Id))"
                $j.Process.Kill($true)
                [void]$j.Process.WaitForExit(10000)
            }
        } catch { Write-Warning "[$($j.Label)] could not stop worker pid $($j.Process.Id): $($_.Exception.Message)" }
    }
}

function Wait-SweepJob {
    param($Job)
    # The limit is measured from THIS worker's own start: the jobs start together and are
    # awaited in order, so a wait that restarted the clock would grant the second worker up
    # to twice the configured limit.
    $elapsed = ([DateTime]::UtcNow - $Job.Started).TotalSeconds
    $remainingMs = [int][math]::Max(0, ($TimeoutSeconds - $elapsed) * 1000)
    if (-not $Job.Process.WaitForExit($remainingMs)) {
        try { $Job.Process.Kill($true); [void]$Job.Process.WaitForExit(10000) } catch { }
        throw "[$($Job.Label)] worker timed out after $TimeoutSeconds s from its start (log: $($Job.Log))"
    }
    $tail = ''
    foreach ($l in @($Job.Log, $Job.ErrLog)) { if (Test-Path $l) { $tail += "`n--- $l ---`n" + ((Get-Content $l -Tail 25) -join "`n") } }
    if ($Job.Process.ExitCode -ne 0) { throw "[$($Job.Label)] worker failed (exit $($Job.Process.ExitCode))$tail" }
    if (-not (Test-Path $Job.Run)) { throw "[$($Job.Label)] worker wrote no run file$tail" }
    Write-Host "[$($Job.Label)] worker finished: $((Get-Content $Job.Log -Tail 1))"
}

$jobs = @(
    if (-not $BaselineRunPath) { for ($i = 0; $i -lt $WorkersPerTree; $i++) { New-SweepJob -Side 'baseline' -Root $baselineRoot -Label $BaselineLabel -SliceIndex $i -SliceCount $WorkersPerTree } }
    for ($i = 0; $i -lt $WorkersPerTree; $i++) { New-SweepJob -Side 'candidate' -Root $candidateRoot -Label $CandidateLabel -SliceIndex $i -SliceCount $WorkersPerTree }
)
$baselineJobs = @($jobs | Where-Object { $_.Side -eq 'baseline' })
$candidateJobs = @($jobs | Where-Object { $_.Side -eq 'candidate' })
try {
    if ($Sequential) {
        foreach ($j in $jobs) { Start-SweepJob -Job $j; Wait-SweepJob -Job $j }
    } else {
        foreach ($j in $jobs) { Start-SweepJob -Job $j }
        foreach ($j in $jobs) { Wait-SweepJob -Job $j }
    }
} finally {
    Stop-SweepJobs -Jobs $jobs
}

function Read-SweepTreeRun {
    # One worker: its run file, read as before. N workers: their slices put back together, and written as run-<side>.json, so a
    # tree's run is one file whatever the worker count (the -PassThru outputs and anyone re-reading the run rely on it).
    param([object[]]$TreeJobs, [string]$Side)
    $read = { param($path) [System.IO.File]::ReadAllText($path, [System.Text.Encoding]::UTF8) | ConvertFrom-Json }
    if ($TreeJobs.Count -eq 1) { return [PSCustomObject]@{ Run = (& $read $TreeJobs[0].Run); Path = $TreeJobs[0].Run } }
    $merged = Merge-SeatSweepSlices -Runs @($TreeJobs | ForEach-Object { & $read $_.Run })
    $path = Join-Path $outDir "run-$Side.json"
    [System.IO.File]::WriteAllText($path, ($merged | ConvertTo-Json -Depth 8 -Compress), $utf8NoBom)
    Write-Host "[$Side] $($TreeJobs.Count) slices merged: $(@($merged.seats).Count) seats -> $path"
    return [PSCustomObject]@{ Run = $merged; Path = $path }
}
if ($BaselineRunPath) {
    $saved = [System.IO.File]::ReadAllText($BaselineRunPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
    # The report names the two sides of THIS sweep; the seats and file hashes are the saved ones.
    $saved.label = $BaselineLabel
    $saved.root = $baselineRoot
    Write-Host "[$BaselineLabel] not swept: $(@($saved.seats).Count) seats read from $BaselineRunPath"
    $baselineRead = [PSCustomObject]@{ Run = $saved; Path = $BaselineRunPath }
} else {
    $baselineRead = Read-SweepTreeRun -TreeJobs $baselineJobs -Side 'baseline'
}
$candidateRead = Read-SweepTreeRun -TreeJobs $candidateJobs -Side 'candidate'
$baselineRun = $baselineRead.Run
$candidateRun = $candidateRead.Run

$scopeCases = Get-SweepScopeMatrix $grid $Shapes $Stacks $Families $pstnStates
$diff = Compare-SeatSweepRuns -Baseline $baselineRun -Candidate $candidateRun -RemovalTags $removalTags -ScopeCases $scopeCases
$markdown = Format-SeatSweepMarkdown -Diff $diff -MaxRows $MaxRows
$jsonPath = Join-Path $outDir 'seat-sweep.json'
$mdPath = Join-Path $outDir 'seat-sweep.md'
[System.IO.File]::WriteAllText($jsonPath, ($diff | ConvertTo-Json -Depth 12), $utf8NoBom)
[System.IO.File]::WriteAllText($mdPath, $markdown, $utf8NoBom)

$inv = $diff.invariants
Write-Host ''
# A trait key a tree's class does not declare was skipped by that tree's worker (the seat
# kept the class default). Said here as well as in the markdown, so a baseline that predates
# a [UserContext] field is never read as having evaluated the fact.
foreach ($side in @(@{ Name = 'baseline'; Run = $baselineRun }, @{ Name = 'candidate'; Run = $candidateRun })) {
    $g = $side.Run.PSObject.Properties['grid']
    $skipped = @()
    if ($null -ne $g -and $null -ne $g.Value -and $null -ne $g.Value.PSObject.Properties['unsupportedTraitKeys']) { $skipped = @($g.Value.unsupportedTraitKeys) }
    if ($skipped.Count -gt 0) { Write-Host "NOTE: the $($side.Name) tree's [UserContext] does not declare $($skipped -join ', ') -- those trait keys were skipped there and the property kept its class default" }
    # A tree from before SkuInventory.psm1's disabled-plan helpers had its seats with a plan
    # switched off resolved by the sweep's copy of that tree's inline code.
    $resolver = ''; $offSeats = 0
    if ($null -ne $g -and $null -ne $g.Value) {
        if ($null -ne $g.Value.PSObject.Properties['disabledPlanResolver']) { $resolver = [string]$g.Value.disabledPlanResolver }
        if ($null -ne $g.Value.PSObject.Properties['disabledPlanSeats']) { $offSeats = [int]$g.Value.disabledPlanSeats }
    }
    if ($resolver -eq 'worker-copy' -and $offSeats -gt 0) { Write-Host "NOTE: the $($side.Name) tree predates SkuInventory.psm1's disabled-plan helpers -- its $offSeats seat(s) with a plan switched off were resolved by the sweep's copy of that tree's inline code" }
}
Write-Host "Seat sweep: $($diff.seatsCompared) seats compared, $($diff.seatsDiffering) differing; rows higher $(@($diff.rows.higher).Count), lower $(@($diff.rows.lower).Count); recs added $(@($diff.recs.added).Count), removed $(@($diff.recs.removed).Count), changed $(@($diff.recs.changed).Count); new co-fired pairs $(@($diff.cofire.newPairs).Count)"
Write-Host "Verdict: $($inv.verdict)"
foreach ($f in @($inv.failures)) { Write-Host "  FAIL: $f" }
foreach ($a in @($inv.advisories)) { Write-Host "  ADVISORY: $a" }
foreach ($r in @($inv.reviewItems)) { Write-Host "  REVIEW: $r" }
Write-Host "Report: $mdPath"

if ($PassThru) {
    $diff | Add-Member -NotePropertyName 'outputs' -NotePropertyValue ([PSCustomObject]@{
        directory = $outDir; json = $jsonPath; markdown = $mdPath
        baselineRun = $baselineRead.Path; candidateRun = $candidateRead.Path
        # One log per worker: a string for one worker per tree (as before), the list of slice logs for more.
        baselineLog = $(if ($BaselineRunPath) { $null } elseif ($baselineJobs.Count -eq 1) { $baselineJobs[0].Log } else { @($baselineJobs | ForEach-Object Log) })
        candidateLog = $(if ($candidateJobs.Count -eq 1) { $candidateJobs[0].Log } else { @($candidateJobs | ForEach-Object Log) })
    })
    $diff
}
# The verdict is machine-readable: exit 2 on FAIL (after the report and the object are out), 0 on
# PASS; a sweep that could not run throws, which is exit 1 for a -File caller.
if ($inv.verdict -eq 'FAIL') { exit 2 }
exit 0
