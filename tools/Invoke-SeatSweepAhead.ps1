#Requires -Version 7.2
<#
.SYNOPSIS
    Sweeps a pull request on top of the pull requests that will merge before it, while those still wait for their merge.
.DESCRIPTION
    A seat sweep compares two commits, and CI keeps its verdict under a key built from the CONTENT of the swept files of
    both (tools/SeatSweep.Store.psm1). So a verdict can be made before the commits GitHub will compare exist: this script
    builds, in the clone it runs in, the base branch plus the pull requests named in -Ahead (in merge order), and that plus
    the pull request, and hands the two commits to tools/SeatSweep.Ci.ps1. When the pull requests ahead have really been
    merged and the pull request has taken the base branch in, the run its push starts finds the same swept files on both
    sides and restates the verdict: no second sweep.

    A wrong prediction never shows as swept: the verdict is restated only where the real commits hold the same swept
    files as the predicted ones. A later commit on a pull request ahead that touches a swept file, or a conflict resolved
    by hand, gives other content, another key, and the ordinary "not swept". Another history that ends in the same
    content has the same key, and is rightly restated.

    What it refuses, each with nothing built:
      - a pull request whose head is not the tip of a branch of the remote (a fork's pull request, or a deleted branch):
        nothing of a fork runs where this runs;
      - a merge that does not end cleanly: a conflict cannot be predicted;
      - a pull request that adds nothing on top of what is ahead of it;
      - a working tree with changes, a clone in the middle of another git operation, and an ignored file in a folder
        the sweep loads from (the candidate's side would run it, the base's would not).

    It is meant for the sweep runner's clone and leaves the clone detached at the candidate commit. After a refusal the
    clone is back where it was. It decides WHICH commits are compared, never the outcome for two given commits, so it is
    deliberately not on the paths list of .github/workflows/seat-sweep.yml (that list is the sweep's own code and part of
    every key).
.PARAMETER PullRequest
    The pull request to sweep.
.PARAMETER Ahead
    The pull requests that merge first, in merge order.
.PARAMETER BuildOnly
    Builds the two commits, writes them as one JSON object and sweeps nothing.
.PARAMETER Ci
    Test seam. A scriptblock { param([hashtable]$Arguments) } that stands in for tools/SeatSweep.Ci.ps1 and returns its
    exit code.
.OUTPUTS
    With -BuildOnly one JSON object: baseline, candidate, baselineLabel, candidateLabel, heads. Otherwise the exit code of
    tools/SeatSweep.Ci.ps1.
.EXAMPLE
    ./tools/Invoke-SeatSweepAhead.ps1 -PullRequest 535 -Ahead 533 -BuildOnly
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateRange(1, 999999)][int]$PullRequest,
    [ValidateRange(1, 999999)][int[]]$Ahead = @(),
    [string]$BaseBranch = 'master',
    [string]$Remote = 'origin',
    [string]$RepositoryRoot = (Split-Path -Parent $PSScriptRoot),
    [switch]$BuildOnly,
    [string]$StoreDirectory,
    [string]$OutputDirectory,
    [ValidateRange(1, 32)][int]$WorkersPerTree = 1,
    [int]$TimeoutSeconds = 7200,
    [scriptblock]$Ci
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# An attempt above 1 is how tools/SeatSweep.Ci.ps1 is asked to sweep; attempt 1 only restates a stored verdict.
$sweepRunAttempt = 2
# What git leaves in its folder while an operation is unfinished. The status can be empty all the same.
$unfinishedOperationMarks = 'MERGE_HEAD', 'CHERRY_PICK_HEAD', 'REVERT_HEAD', 'BISECT_START', 'BISECT_LOG', 'rebase-merge', 'rebase-apply', 'sequencer'
# The folders a sweep loads code and data from. The candidate is swept from the working tree, the base from an export
# of its commit, so a file git does not track here would be run on one side only.
$sweptFolders = 'scenarios', 'modules', 'data', 'tools'
$shortIdLength = 7
$refPrefix = 'refs/sweep-ahead'

function Invoke-AheadGit {
    # Runs git in the clone under a throwaway identity. Throws on a failure unless -AllowFailure.
    param([Parameter(Mandatory)][string[]]$Argument, [switch]$AllowFailure)
    $lines = @(& git -C $RepositoryRoot -c core.quotepath=false -c user.name=sweep-ahead -c user.email=sweep-ahead@example.invalid `
            -c commit.gpgsign=false @Argument 2>&1 | ForEach-Object { "$_" })
    $code = $LASTEXITCODE
    if ($code -ne 0 -and -not $AllowFailure) { throw "git $($Argument -join ' ') failed (exit $code) in ${RepositoryRoot}: $($lines -join ' | ')" }
    return [pscustomobject]@{ Code = $code; Lines = $lines }
}
function Get-AheadCommit {
    param([Parameter(Mandatory)][string]$Revision)
    return (Invoke-AheadGit -Argument @('rev-parse', '--verify', "$Revision^{commit}")).Lines[0]
}
function Get-AheadTree {
    param([Parameter(Mandatory)][string]$Revision)
    return (Invoke-AheadGit -Argument @('rev-parse', '--verify', "$Revision^{tree}")).Lines[0]
}

$twice = @(@($Ahead) + $PullRequest | Group-Object | Where-Object Count -gt 1 | ForEach-Object Name)
if ($twice.Count -gt 0) { throw "PR #$($twice[0]) is named twice: a pull request is swept once, and never on top of itself." }
if (-not $BuildOnly -and (-not $StoreDirectory -or -not $OutputDirectory)) {
    throw 'A sweep needs -StoreDirectory and -OutputDirectory. With -BuildOnly the two commits are built and nothing is swept.'
}
$RepositoryRoot = (Resolve-Path -LiteralPath $RepositoryRoot).Path
$changes = (Invoke-AheadGit -Argument @('status', '--porcelain')).Lines
if ($changes.Count -gt 0) { throw "The working tree has changes ($($changes.Count) path(s)): nothing is built over them. This script is for a clean clone." }
foreach ($mark in $unfinishedOperationMarks) {
    $markPath = (Invoke-AheadGit -Argument @('rev-parse', '--git-path', $mark)).Lines[0]
    if (-not [System.IO.Path]::IsPathRooted($markPath)) { $markPath = Join-Path $RepositoryRoot $markPath }
    if (Test-Path -LiteralPath $markPath) { throw "The clone is in the middle of an unfinished git operation ($mark): nothing is built over it." }
}
$ignored = @((Invoke-AheadGit -Argument (@('status', '--porcelain', '--ignored', '--') + $sweptFolders)).Lines |
        Where-Object { $_ -like '!! *' } | ForEach-Object { $_.Substring(3) })
if ($ignored.Count -gt 0) {
    throw "The clone holds $($ignored.Count) ignored file(s) in a folder the sweep loads from (first: $($ignored[0])). The sweep would run them on one side only: remove them, or use a fresh clone."
}

# Where the clone stands now, to go back to after a refusal: the branch when it is on one, else the commit.
$onBranch = Invoke-AheadGit -Argument @('symbolic-ref', '--quiet', '--short', 'HEAD') -AllowFailure
$startedAt = Get-AheadCommit -Revision 'HEAD'
if ($onBranch.Code -eq 0) { $startedAt = $onBranch.Lines[0] }

$numbers = @($Ahead) + $PullRequest
$refspecs = @("+refs/heads/${BaseBranch}:$refPrefix/base") + @($numbers | ForEach-Object { "+refs/pull/$_/head:$refPrefix/pr-$_" })
$null = Invoke-AheadGit -Argument (@('fetch', '--quiet', '--no-tags', $Remote) + $refspecs)

# The fork rule, without a token: a pull request of this repository has its head on one of the repository's own branches.
$branchTips = @((Invoke-AheadGit -Argument @('ls-remote', '--heads', $Remote)).Lines | ForEach-Object { ($_ -split '\s+')[0] })
$heads = [ordered]@{}
foreach ($number in $numbers) {
    $head = Get-AheadCommit -Revision "$refPrefix/pr-$number"
    if ($branchTips -cnotcontains $head) {
        throw "PR #$number is not a branch of this repository (a fork, or closed and deleted): nothing is run for it."
    }
    $heads["$number"] = $head
}

$built = $false
try {
    $null = Invoke-AheadGit -Argument @('checkout', '--quiet', '--detach', "$refPrefix/base")
    $baselineLabel = "$BaseBranch@$((Get-AheadCommit -Revision 'HEAD').Substring(0, $shortIdLength))"
    foreach ($number in $numbers) {
        $treeBefore = Get-AheadTree -Revision 'HEAD'
        $merge = Invoke-AheadGit -Argument @('merge', '--quiet', '--no-ff', '--no-edit', '-m', "sweep-ahead: PR #$number", "$refPrefix/pr-$number") -AllowFailure
        if ($merge.Code -ne 0) {
            # The forced checkout in the finally block below also ends the unfinished merge.
            throw "PR #$number does not merge cleanly onto ${baselineLabel}: it cannot be swept ahead. Sweep it after those are merged."
        }
        $addsNothing = (Get-AheadTree -Revision 'HEAD') -ceq $treeBefore
        if ($number -eq $PullRequest) {
            if ($addsNothing) { throw "PR #$number adds nothing on top of ${baselineLabel}: there is nothing to sweep." }
            break
        }
        # A pull request the base already holds (merged since, squashed or not) changes no file and is not named.
        if (-not $addsNothing) { $baselineLabel += " + #$number@$($heads["$number"].Substring(0, $shortIdLength))" }
        $baseline = Get-AheadCommit -Revision 'HEAD'
    }
    if ($Ahead.Count -eq 0) { $baseline = Get-AheadCommit -Revision "$refPrefix/base" }
    $candidate = Get-AheadCommit -Revision 'HEAD'
    $built = $true
} finally {
    if (-not $built) { $null = Invoke-AheadGit -Argument @('checkout', '--quiet', '--force', $startedAt) -AllowFailure }
}
$candidateLabel = "PR #$PullRequest@$($heads["$PullRequest"].Substring(0, $shortIdLength)) ahead"

if ($BuildOnly) {
    [ordered]@{ baseline = $baseline; candidate = $candidate; baselineLabel = $baselineLabel; candidateLabel = $candidateLabel; heads = $heads } |
        ConvertTo-Json -Compress
    return
}

if ($null -eq $Ci) {
    $Ci = {
        param([hashtable]$Arguments)
        & (Join-Path $PSScriptRoot 'SeatSweep.Ci.ps1') @Arguments | Out-Host
        return $LASTEXITCODE
    }
}
Write-Host "Sweeping $candidateLabel ($candidate) against $baselineLabel ($baseline)."
$code = & $Ci @{
    Baseline        = $baseline
    Candidate       = $candidate
    StoreDirectory  = $StoreDirectory
    OutputDirectory = $OutputDirectory
    RunAttempt      = $sweepRunAttempt
    BaselineLabel   = $baselineLabel
    CandidateLabel  = $candidateLabel
    WorkersPerTree  = $WorkersPerTree
    TimeoutSeconds  = $TimeoutSeconds
    RepositoryRoot  = $RepositoryRoot
}
exit $code
