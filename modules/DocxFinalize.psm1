# DocxFinalize.psm1 -- hands a generated Word deliverable to Word itself for a refresh and
# re-save, so nothing in the file says "generated".
#
# node (docx-brand.js) writes a structurally complete document, but a library-written package
# differs from a Word-written one in ways a reader can notice: the Table of Contents is an
# unfilled field that makes Word ask "update fields?" on first open, the application property
# is empty, the last-modified-by name is a placeholder, and the media parts carry hash names.
# One pass through Word fixes all of it: Word fills the contents, clears the update flag and
# the field's dirty marker, stamps its own application and author properties, and rewrites
# the package the way it always does.
#
# Word automation is deliberately treated as OPTIONAL and UNTRUSTED:
#   - Word only ever works on a STAGING COPY beside the original; the original is replaced
#     only after the round trip reports OK, so a save that Word never finished, or a job that
#     died after saving, can never leave the deliverable half-written or misreported;
#   - the round trip runs in a background job with a watchdog, because a leftover Word instance
#     or a first-run dialog can hang Documents.Open indefinitely (seen repeatedly in
#     non-interactive sessions on 2026-09-03);
#   - any failure -- no Word installed, a timeout, an automation error -- returns
#     Finalized=$false with a reason and leaves the node-written file untouched. That file is a
#     complete deliverable in its own right; Word fills the contents when it is first opened;
#   - only the Word process THIS job created is ever stopped: the job records the process it
#     started (the WINWORD that appeared between two snapshots taken around New-Object, a
#     millisecond window) in a side file, and cleanup stops that id only if it still names a
#     WINWORD process started after this call began. A user's own Word is never touched.
# The contract is pinned by tests/DocxFinalize.Tests.ps1.

Set-StrictMode -Version Latest

function Invoke-LoaStagedReplace {
    <#
    .SYNOPSIS
        Runs an action against a same-directory staging copy of a file and replaces the
        original only when the action returns exactly 'OK'.
    .OUTPUTS
        [pscustomobject] @{ Succeeded = [bool]; Reason = [string] }
    .NOTES
        Module-private. The staging copy is removed on every path; the original is
        byte-untouched on every failure path.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][scriptblock]$Action
    )
    $dir  = Split-Path -Parent $Path
    $name = [System.IO.Path]::GetFileNameWithoutExtension($Path)
    $ext  = [System.IO.Path]::GetExtension($Path)
    $staging = Join-Path $dir ("{0}.wordrefresh-{1}{2}" -f $name, [guid]::NewGuid().ToString('N').Substring(0, 8), $ext)
    try {
        Copy-Item -LiteralPath $Path -Destination $staging -Force
        $result = & $Action $staging
        if (@($result)[-1] -ne 'OK') {
            return [pscustomobject]@{ Succeeded = $false; Reason = "Word refresh did not report OK (got '$(@($result)[-1])')" }
        }
        if (-not (Test-Path -LiteralPath $staging -PathType Leaf) -or (Get-Item -LiteralPath $staging).Length -le 0) {
            return [pscustomobject]@{ Succeeded = $false; Reason = 'Word refresh left no staging file' }
        }
        Move-Item -LiteralPath $staging -Destination $Path -Force
        return [pscustomobject]@{ Succeeded = $true; Reason = 'refreshed and re-saved by Word' }
    } catch {
        return [pscustomobject]@{ Succeeded = $false; Reason = "Word refresh failed: $($_.Exception.Message)" }
    } finally {
        if (Test-Path -LiteralPath $staging) { Remove-Item -LiteralPath $staging -Force -ErrorAction SilentlyContinue }
    }
}

function Stop-LoaWordProcess {
    <#
    .SYNOPSIS
        Stops the given process ids, but only those that are a WINWORD process started at or
        after -NotBefore -- ownership must be proven, otherwise the process is left alone.
    .NOTES
        Module-private. Never throws; a vanished or foreign id is skipped.
    #>
    [CmdletBinding()]
    param(
        [AllowEmptyCollection()][int[]]$ProcessIds = @(),
        [Parameter(Mandatory)][datetime]$NotBefore
    )
    foreach ($id in @($ProcessIds)) {
        try {
            $p = Get-Process -Id $id -ErrorAction Stop
            if ($p.ProcessName -ne 'WINWORD') { continue }
            if ($p.StartTime.ToUniversalTime() -lt $NotBefore.ToUniversalTime().AddSeconds(-2)) { continue }
            Stop-Process -Id $id -Force -ErrorAction SilentlyContinue
        } catch { }
    }
}

function Complete-LoaWordDocument {
    <#
    .SYNOPSIS
        Refreshes and re-saves a generated .docx through Word so it carries no generation tells.
    .PARAMETER Path
        The .docx node wrote. Replaced in place only after Word's round trip succeeded;
        byte-untouched on any failure.
    .PARAMETER TimeoutSeconds
        Watchdog for the whole Word round trip (open, update fields, save, close).
    .PARAMETER SkipWord
        Do nothing and report the skip -- for callers (and tests) that must never start Word.
    .OUTPUTS
        [pscustomobject] @{ Finalized = [bool]; Reason = [string] }
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [ValidateRange(1, 3600)][int]$TimeoutSeconds = 120,
        [switch]$SkipWord
    )

    if ($SkipWord) {
        return [pscustomobject]@{ Finalized = $false; Reason = 'skipped (Word refresh disabled by the caller)' }
    }
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        return [pscustomobject]@{ Finalized = $false; Reason = "document not found: $Path" }
    }

    $fullPath  = (Resolve-Path -LiteralPath $Path).Path
    $startedAt = [datetime]::UtcNow
    $pidFile   = Join-Path ([System.IO.Path]::GetTempPath()) ('loa-wordrefresh-' + [guid]::NewGuid().ToString('N') + '.pid')

    $outcome = Invoke-LoaStagedReplace -Path $fullPath -Action {
        param([string]$staging)
        $job = $null
        try {
            $job = Start-Job -ArgumentList $staging, $pidFile -ScriptBlock {
                param([string]$p, [string]$pidFile)
                $ErrorActionPreference = 'Stop'
                # Record the Word process this job creates: the WINWORD id that appears
                # between two snapshots taken around New-Object. Written BEFORE any work, so a
                # hang later still leaves the owner known to the caller's cleanup.
                $seen = @(Get-Process -Name WINWORD -ErrorAction SilentlyContinue | ForEach-Object { $_.Id })
                $word = New-Object -ComObject Word.Application
                # From here on Word exists: everything, the id recording included, sits inside
                # the try so Quit() runs even when the side file cannot be written.
                try {
                    $mine = @(Get-Process -Name WINWORD -ErrorAction SilentlyContinue | ForEach-Object { $_.Id } | Where-Object { $seen -notcontains $_ })
                    Set-Content -LiteralPath $pidFile -Value ($mine -join ',') -Encoding ascii
                    $word.Visible = $false
                    $word.DisplayAlerts = 0   # wdAlertsNone: never block on a dialog
                    # Open(FileName, ConfirmConversions, ReadOnly)
                    $doc = $word.Documents.Open($p, $false, $false)
                    try {
                        foreach ($toc in $doc.TablesOfContents) { $null = $toc.Update() }
                        $null = $doc.Fields.Update()
                        $doc.Save()
                    } finally {
                        $doc.Close(0)      # wdDoNotSaveChanges: everything was saved above
                    }
                } finally {
                    $word.Quit()
                    $null = [System.Runtime.InteropServices.Marshal]::ReleaseComObject($word)
                }
                'OK'
            }

            if (Wait-Job -Job $job -Timeout $TimeoutSeconds) {
                $out = @(Receive-Job -Job $job -ErrorAction SilentlyContinue 2>&1)
                $errors = @($out | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] })
                if ($job.State -ne 'Completed' -or $errors.Count -gt 0 -or ($out -notcontains 'OK')) {
                    $detail = if ($errors.Count -gt 0) { $errors[0].ToString() } elseif ($job.ChildJobs.Count -gt 0 -and $job.ChildJobs[0].JobStateInfo.Reason) { $job.ChildJobs[0].JobStateInfo.Reason.Message } else { "job state $($job.State)" }
                    throw $detail
                }
                return 'OK'
            }
            Stop-Job -Job $job -ErrorAction SilentlyContinue
            throw "timed out after $TimeoutSeconds s"
        } finally {
            if ($null -ne $job) { Remove-Job -Job $job -Force -ErrorAction SilentlyContinue }
            # Stop only the Word process the job recorded as its own, and only if it still is.
            $owned = @()
            if (Test-Path -LiteralPath $pidFile) {
                $owned = @((Get-Content -LiteralPath $pidFile -Raw -ErrorAction SilentlyContinue) -split ',' | Where-Object { $_ -match '^\d+$' } | ForEach-Object { [int]$_ })
                Remove-Item -LiteralPath $pidFile -Force -ErrorAction SilentlyContinue
            }
            Stop-LoaWordProcess -ProcessIds $owned -NotBefore $startedAt
        }
    }

    return [pscustomobject]@{ Finalized = $outcome.Succeeded; Reason = $outcome.Reason }
}

Export-ModuleMember -Function Complete-LoaWordDocument
