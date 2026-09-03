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
#   - it runs in a background job with a watchdog, because a leftover Word instance or a
#     first-run dialog can hang Documents.Open indefinitely (seen repeatedly in non-interactive
#     sessions on 2026-09-03);
#   - any failure -- no Word installed, a timeout, an automation error -- returns
#     Finalized=$false with a reason and leaves the node-written file untouched. That file is a
#     complete deliverable in its own right; Word fills the contents when it is first opened.
#   - a Word instance the job started but could not close is stopped by process id, and only
#     one this module started (a snapshot is taken before the job).
# The contract is pinned by tests/DocxFinalize.Tests.ps1.

Set-StrictMode -Version Latest

function Complete-LoaWordDocument {
    <#
    .SYNOPSIS
        Refreshes and re-saves a generated .docx through Word so it carries no generation tells.
    .PARAMETER Path
        The .docx node wrote. Modified in place on success, untouched on any failure.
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

    $fullPath = (Resolve-Path -LiteralPath $Path).Path
    $before = @(Get-Process -Name WINWORD -ErrorAction SilentlyContinue | ForEach-Object { $_.Id })

    $job = $null
    try {
        $job = Start-Job -ArgumentList $fullPath -ScriptBlock {
            param([string]$p)
            $ErrorActionPreference = 'Stop'
            $word = New-Object -ComObject Word.Application
            try {
                $word.Visible = $false
                $word.DisplayAlerts = 0   # wdAlertsNone: never block on a dialog
                # Open(FileName, ConfirmConversions, ReadOnly)
                $doc = $word.Documents.Open($p, $false, $false)
                try {
                    foreach ($toc in $doc.TablesOfContents) { $null = $toc.Update() }
                    $null = $doc.Fields.Update()
                    $doc.Save()
                } finally {
                    $doc.Close(0)          # wdDoNotSaveChanges: everything was saved above
                }
            } finally {
                $word.Quit()
                $null = [System.Runtime.InteropServices.Marshal]::ReleaseComObject($word)
            }
            'OK'
        }

        if (Wait-Job -Job $job -Timeout $TimeoutSeconds) {
            $failed = $job.State -ne 'Completed'
            $out = @(Receive-Job -Job $job -ErrorAction SilentlyContinue 2>&1)
            $errors = @($out | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] })
            if ($failed -or $errors.Count -gt 0 -or ($out -notcontains 'OK')) {
                $detail = if ($errors.Count -gt 0) { $errors[0].ToString() } elseif ($job.ChildJobs.Count -gt 0 -and $job.ChildJobs[0].JobStateInfo.Reason) { $job.ChildJobs[0].JobStateInfo.Reason.Message } else { "job state $($job.State)" }
                return [pscustomobject]@{ Finalized = $false; Reason = "Word refresh failed: $detail" }
            }
            return [pscustomobject]@{ Finalized = $true; Reason = 'refreshed and re-saved by Word' }
        }

        Stop-Job -Job $job -ErrorAction SilentlyContinue
        return [pscustomobject]@{ Finalized = $false; Reason = "Word refresh timed out after $TimeoutSeconds s" }
    } catch {
        return [pscustomobject]@{ Finalized = $false; Reason = "Word refresh failed: $($_.Exception.Message)" }
    } finally {
        if ($null -ne $job) { Remove-Job -Job $job -Force -ErrorAction SilentlyContinue }
        # Only an instance this call started is stopped -- never the user's own Word.
        $after = @(Get-Process -Name WINWORD -ErrorAction SilentlyContinue | ForEach-Object { $_.Id })
        foreach ($id in $after) {
            if ($before -notcontains $id) { Stop-Process -Id $id -Force -ErrorAction SilentlyContinue }
        }
    }
}

Export-ModuleMember -Function Complete-LoaWordDocument
