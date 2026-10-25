#Requires -Version 7.2
<#
.SYNOPSIS
    One shard of tools/Invoke-LoaSuite.ps1: runs the test files of a job under Pester and writes a small JSON result.
.DESCRIPTION
    The runner starts one of these per shard, each in its own pwsh process. The worker reads the job
    file, imports the Pester version the job names (PesterVersion) and then the modules the job pins
    at an exact version, runs the job's test files in this process, and writes two files: the NUnit XML
    that Pester produces, and a JSON result holding the counts, one entry per test file (Pester calls it
    a container), the first failures with their messages, and a receipt of the Pester that actually ran.
    What goes into the result is decided by tools/LoaSuite.psm1.

    The exit code says whether THIS script did its job, not whether the tests passed: 0 means the
    result was written, whatever it contains, and the runner decides pass or fail from the JSON. A
    worker that could not import a module, or whose process was lost, writes no result and exits
    non-zero (or is killed), which the runner reports as a failed shard.
.PARAMETER JobPath
    The job file written by Invoke-LoaSuite.ps1: Shard, Files, XmlPath, ResultPath, PesterVersion, PinnedModules.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$JobPath
)

# No Set-StrictMode here, on purpose: the test files run in scopes below this one and must see the
# same defaults the single-process run gave them. The variables this script leaves at script scope
# are kept to a few distinctive names for the same reason.
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'LoaSuite.psm1') -DisableNameChecking
# The test files run in this very process, and tests/LoaSuite.Tests.ps1 imports the module again with
# -Force, which removes the instance imported above and the commands it brought. The one command needed
# after the run is therefore kept as the command object it is now; it still works when the module has
# been removed from the session.
$loaWriteShardResult = Get-Command -Name Write-ShardResult -CommandType Function

$loaShardJob = [System.IO.File]::ReadAllText($JobPath) | ConvertFrom-Json
# Pester given an empty path list would run whatever sits in the current directory: refuse it.
if (@($loaShardJob.Files).Count -eq 0) { throw "Job $JobPath lists no test files." }
Import-ShardModule -Job $loaShardJob
$loaShardRun = Invoke-Pester -Configuration (Get-ShardConfiguration -Job $loaShardJob)
& $loaWriteShardResult -Job $loaShardJob -Run $loaShardRun
exit 0
