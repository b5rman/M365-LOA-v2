#Requires -Version 7.2
<#
.SYNOPSIS
    Holds a pull request to its seat sweep: fails on what must be fixed, warns on what must be fixed or explained.
.DESCRIPTION
    Reads the seat-sweep.json that tools/Invoke-SeatSweep.ps1 wrote and applies Get-SeatSweepGate
    (tools/SeatSweep.Compare.psm1): an invariant failure, a new licence over-claim or a new card naming a
    licence the seat does not hold is an error; the verdict's advisories and review items and a new shared
    claim are warnings; rows moved are a notice. Each item is printed in the job log and, under GitHub
    Actions, as an annotation on the pull request; the whole gate goes to the job summary too. The text is
    written for whoever implements the pull request, a coding session included: every error is to be fixed
    in the pull request, every warning fixed or explained there, and the last lines say how to reproduce
    the sweep.
.PARAMETER ReportDirectory
    The sweep's output directory (the one holding seat-sweep.json).
.PARAMETER Reproduce
    The command that reproduces the sweep, printed with the result.
.PARAMETER MaxItems
    Lines shown per list (the JSON report holds them all).
.OUTPUTS
    Exit code 0 when the gate passes, 1 when it fails or the report cannot be read.
.EXAMPLE
    ./tools/Invoke-SeatSweepGate.ps1 -ReportDirectory $env:RUNNER_TEMP/seat-sweep -Reproduce './tools/Invoke-SeatSweep.ps1 -BaselineRef origin/master'
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$ReportDirectory,
    [string]$Reproduce = './tools/Invoke-SeatSweep.ps1 -BaselineRef origin/master',
    [ValidateRange(1, 1000)][int]$MaxItems = 20
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'SeatSweep.Compare.psm1') -Force

$jsonPath = Join-Path $ReportDirectory 'seat-sweep.json'
if (-not (Test-Path -LiteralPath $jsonPath)) {
    Write-Host "::error title=Seat sweep::No seat-sweep.json in ${ReportDirectory}: the sweep did not finish, so nothing was checked. Read the sweep step's log above, fix what stopped it, and reproduce it with: $Reproduce"
    exit 1
}
$diff = [System.IO.File]::ReadAllText($jsonPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
$gate = Get-SeatSweepGate -Diff $diff -MaxItems $MaxItems
$onActions = $env:GITHUB_ACTIONS -eq 'true'

# One annotation per item: a list's head and its lines travel together. GitHub reads %, CR and LF in a message as
# its own escapes, so they are escaped here.
function Group-GateLine {
    param([string[]]$Lines)
    $groups = [System.Collections.Generic.List[string]]::new()
    foreach ($l in @($Lines)) {
        if ($l.StartsWith('  ') -and $groups.Count -gt 0) { $groups[$groups.Count - 1] += "`n$l" } else { $groups.Add($l) }
    }
    return , $groups.ToArray()
}
function Write-GateItem {
    param([string]$Kind, [string[]]$Lines)
    foreach ($g in (Group-GateLine $Lines)) {
        Write-Host "$($Kind.ToUpperInvariant()): $g"
        if ($onActions) { Write-Host ("::{0} title=Seat sweep::{1}" -f $Kind, ($g -replace '%', '%25' -replace "`r", '%0D' -replace "`n", '%0A')) }
    }
}

Write-Host ''
Write-Host "Seat sweep gate: verdict $($gate.verdict); $(@($gate.errors).Count) error line(s), $(@($gate.warnings).Count) warning line(s)"
Write-GateItem -Kind 'error' -Lines $gate.errors
Write-GateItem -Kind 'warning' -Lines $gate.warnings
Write-GateItem -Kind 'notice' -Lines $gate.notices

$summary = [System.Collections.Generic.List[string]]::new()
$summary.Add('## Seat sweep gate')
$summary.Add('')
if ($gate.failed) {
    $summary.Add('**FAILED.** Every error below is to be fixed in this pull request before it merges; every warning fixed or explained in it.')
} else {
    $summary.Add('**Passed.** Every warning below is to be fixed or explained in this pull request.')
}
foreach ($section in @(@{ Name = 'Errors'; Lines = $gate.errors }, @{ Name = 'Warnings'; Lines = $gate.warnings }, @{ Name = 'Notices'; Lines = $gate.notices })) {
    if (@($section.Lines).Count -eq 0) { continue }
    $summary.Add(''); $summary.Add("### $($section.Name)"); $summary.Add(''); $summary.Add('```')
    foreach ($l in $section.Lines) { $summary.Add($l) }
    $summary.Add('```')
}
$summary.Add(''); $summary.Add("Reproduce: ``$Reproduce``")
if ($env:GITHUB_STEP_SUMMARY) {
    try { [System.IO.File]::AppendAllText($env:GITHUB_STEP_SUMMARY, (($summary -join "`n") + "`n"), [System.Text.UTF8Encoding]::new($false)) }
    catch { Write-Warning "Could not write the job summary: $($_.Exception.Message)" }
}

if ($gate.failed) {
    Write-Host ''
    Write-Host 'Seat sweep gate FAILED. Fix every ERROR above in this pull request, then push: the check runs again. Fix or explain every WARNING in the pull request.'
    Write-Host "Reproduce locally: $Reproduce"
    exit 1
}
Write-Host "Seat sweep gate passed. Reproduce locally: $Reproduce"
exit 0
