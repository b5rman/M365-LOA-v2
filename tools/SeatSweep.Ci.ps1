#Requires -Version 7.2
<#
.SYNOPSIS
    The seat sweep as CI asks for it: reuse an earlier result where nothing swept changed, sweep only when asked.
.DESCRIPTION
    Called by .github/workflows/seat-sweep.yml with the two sides of GitHub's merge commit. In this order:

      1. A stored verdict whose swept files are identical on BOTH sides is restated (tools/SeatSweep.Store.psm1),
         whatever else the pull request changed since. A stored FAIL is not restated on a re-run: asking again sweeps.
      2. With no verdict to restate, the FIRST attempt of a run sweeps nothing and fails: an unswept head must not
         look checked. Re-running the job (attempt 2 and up) is how a sweep is asked for, once the review is done.
      3. A sweep reuses the stored results of the base branch's tree when there are any from the same day, and then
         gives every worker to the pull request's tree.

    The report lands in -OutputDirectory; tools/Invoke-SeatSweepGate.ps1 judges it. The step output 'state' is
    reused, swept or not-requested.
.PARAMETER Baseline
    The commit the pull request is merged into (the merge commit's first parent).
.PARAMETER Candidate
    The merge commit. The repository's working tree must be at it.
.PARAMETER StoreDirectory
    Where verdicts and runs are kept between jobs, on the runner that sweeps.
.PARAMETER RunAttempt
    github.run_attempt.
.PARAMETER Sweeper
    Test seam. A scriptblock { param([hashtable]$Arguments) } that stands in for tools/Invoke-SeatSweep.ps1 and
    returns its exit code.
.OUTPUTS
    Exit code 0 when a report is in -OutputDirectory (a FAIL report included), 1 otherwise.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Baseline,
    [Parameter(Mandatory)][string]$Candidate,
    [Parameter(Mandatory)][string]$StoreDirectory,
    [Parameter(Mandatory)][string]$OutputDirectory,
    [Parameter(Mandatory)][int]$RunAttempt,
    [string]$BaselineLabel = 'base',
    [string]$CandidateLabel = 'pull request',
    [ValidateRange(1, 32)][int]$WorkersPerTree = 1,
    [int]$TimeoutSeconds = 7200,
    [string]$RepositoryRoot = (Split-Path -Parent $PSScriptRoot),
    [string]$RunId = $env:GITHUB_RUN_ID,
    [string]$OutputFile = $env:GITHUB_OUTPUT,
    [datetime]$NowUtc = [datetime]::UtcNow,
    [scriptblock]$Sweeper
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
Import-Module (Join-Path $PSScriptRoot 'SeatSweep.Store.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'SeatSweep.Compare.psm1') -Force

# A verdict is restated for 24 hours at most (owner): a sweep reads today's date, and a date in a rule or the catalogue
# can pass, so an older result is swept again rather than repeated.
$verdictMaxAgeDays = 1
# Saved base results are reused only early enough that the sweep ends on the same UTC day. Some card texts print an age
# in days, so seats evaluated after midnight would differ from yesterday's saved ones and fail an unchanged card.
$baseReuseBeforeHourUtc = 21
$reportNames = @('seat-sweep.json', 'seat-sweep.md')

function Set-SweepState {
    param([string]$State)
    if ($OutputFile) { [System.IO.File]::AppendAllText($OutputFile, "state=$State`n", $utf8NoBom) }
}

if ($null -eq $Sweeper) {
    $Sweeper = {
        param([hashtable]$Arguments)
        & (Join-Path $PSScriptRoot 'Invoke-SeatSweep.ps1') @Arguments | Out-Host
        return $LASTEXITCODE
    }
}

New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
$today = $NowUtc.ToString('yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture)
$key = Get-SeatSweepKey -RepositoryRoot $RepositoryRoot -Baseline $Baseline -Candidate $Candidate -Date $today

$stored = Find-SeatSweepEntry -StoreDirectory $StoreDirectory -Kind verdicts -Key $key.Verdict -MaxAgeDays $verdictMaxAgeDays
if ($null -ne $stored -and ($RunAttempt -le 1 -or -not [bool]$stored.Meta.failed)) {
    foreach ($name in $reportNames) { Copy-Item -LiteralPath (Join-Path $stored.Directory $name) -Destination (Join-Path $OutputDirectory $name) -Force }
    $from = "run $($stored.Meta.runId) of $(([datetime]$stored.Meta.savedUtc).ToString('yyyy-MM-dd HH:mm', [System.Globalization.CultureInfo]::InvariantCulture)) UTC"
    $mdPath = Join-Path $OutputDirectory 'seat-sweep.md'
    $note = "> Reused from $from`: the swept files of both sides are identical to what that sweep compared.`n`n"
    [System.IO.File]::WriteAllText($mdPath, $note + [System.IO.File]::ReadAllText($mdPath), $utf8NoBom)
    Write-Host "::notice title=Seat sweep reused::The result of $from is restated: no file the sweep reads has changed on either side since."
    Set-SweepState 'reused'
    exit 0
}

if ($RunAttempt -le 1) {
    $ask = if ($RunId) { "gh run rerun $RunId --failed" } else { 're-run this job' }
    Write-Host "::error title=Seat sweep not run::This head has NOT been swept. A sweep runs when asked, once the review is done: $ask (or 'Re-run failed jobs' on GitHub)."
    Set-SweepState 'not-requested'
    exit 1
}

# The key carries today's date, so only a run made today can match; the age limit is a second guard.
$baselineRun = if ($NowUtc.Hour -lt $baseReuseBeforeHourUtc) { Find-SeatSweepEntry -StoreDirectory $StoreDirectory -Kind runs -Key $key.BaselineRun -MaxAgeDays 1 }
$arguments = @{
    BaselineRef     = $Baseline
    BaselineLabel   = $BaselineLabel
    CandidatePath   = $RepositoryRoot
    CandidateLabel  = $CandidateLabel
    OutputDirectory = $OutputDirectory
    WorkersPerTree  = $WorkersPerTree
    TimeoutSeconds  = $TimeoutSeconds
}
if ($null -ne $baselineRun) {
    $arguments.BaselineRunPath = Join-Path $baselineRun.Directory 'run.json'
    # The base side starts no worker, so the pull request's side gets both shares.
    $arguments.WorkersPerTree = 2 * $WorkersPerTree
    Write-Host "Reusing today's results of the base tree (saved by run $($baselineRun.Meta.runId)); $($arguments.WorkersPerTree) workers sweep the pull request's tree."
}

Set-SweepState 'swept'
$code = $null
try {
    $code = & $Sweeper $arguments
} finally {
    # A sweep that failed to run on reused results drops them, so the next attempt computes its own.
    if ($null -ne $baselineRun -and $code -notin 0, 2) { Remove-Item -LiteralPath $baselineRun.Directory -Recurse -Force }
}
Write-Host "Invoke-SeatSweep exited $code"

$jsonPath = Join-Path $OutputDirectory 'seat-sweep.json'
if ($code -notin 0, 2 -or -not (Test-Path -LiteralPath $jsonPath)) {
    Write-Host '::error title=Seat sweep::The sweep did not finish, so nothing was checked. Nothing is stored.'
    exit 1
}

# Storing is a convenience for later jobs: a full disk must not turn a finished sweep into a failed one.
try {
    $gate = Get-SeatSweepGate -Diff ([System.IO.File]::ReadAllText($jsonPath) | ConvertFrom-Json)
    $report = @{}
    foreach ($name in $reportNames) { $report[$name] = Join-Path $OutputDirectory $name }
    Save-SeatSweepEntry -StoreDirectory $StoreDirectory -Kind verdicts -Key $key.Verdict -File $report -Meta @{ runId = $RunId; failed = [bool]$gate.failed }
    $sides = @(@{ File = 'run-candidate.json'; Key = $key.CandidateRun })
    if ($null -eq $baselineRun) { $sides += @{ File = 'run-baseline.json'; Key = $key.BaselineRun } }
    foreach ($side in $sides) {
        $path = Join-Path $OutputDirectory $side.File
        if (Test-Path -LiteralPath $path) { Save-SeatSweepEntry -StoreDirectory $StoreDirectory -Kind runs -Key $side.Key -File @{ 'run.json' = $path } -Meta @{ runId = $RunId } }
    }
    Clear-SeatSweepStore -StoreDirectory $StoreDirectory
} catch {
    Write-Host "::warning title=Seat sweep::The sweep finished but its results could not be stored for reuse: $($_.Exception.Message)"
}
exit 0
