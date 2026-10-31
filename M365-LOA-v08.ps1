#Requires -Version 7.0
<#
.SYNOPSIS
    M365-LOA-v08.ps1 was renamed to Invoke-M365LOA.ps1. This file only forwards to it.
.DESCRIPTION
    Kept for one release so an existing command line keeps working. The parameters below are the orchestrator's own, declared
    here so that the old name binds and validates exactly as the new one does; every bound parameter is passed through
    unchanged to Invoke-M365LOA.ps1 in this folder. Run Get-Help .\Invoke-M365LOA.ps1 for what each parameter does.
    The release after this one removes this file.
#>

[CmdletBinding()]
param(
    [string]$OutputFolder = (Join-Path $PSScriptRoot 'output'),
    [ValidateSet('D7','D30','D90','D180')]
    [string]$ReportPeriod = 'D90',
    [ValidateRange(1, 365)]   # 0/negative would flag every user as dormant
    [int]$InactiveSignInDays = 30,
    # Concurrent sign-in log queries. 4 is the measured setting (see SignInLogCollection.psm1);
    # 1 restores one-request-at-a-time behaviour if a tenant ever starts returning 429s on
    # this endpoint. Upper bound is deliberately low: Graph documents 5 requests per 10
    # seconds for the signIn resource, so more workers cannot buy more throughput -- they
    # would only queue behind the rate limiter.
    [ValidateRange(1, 8)]
    [int]$SignInMaxConcurrency = 4,
    [switch]$SkipEXO,
    [switch]$SkipArchiveSize,
    [ValidateRange(1, 2147483647)]
    [int]$MaxArchiveMailboxes = 2000,
    [switch]$SkipPbiActivity,
    # Purview unified audit log (Power Apps, Power Automate and Copilot usage; modules/AuditLogCollection.psm1): the searches are submitted right
    # after the connection and drained after the sign-in stage. The two numbers carry the module's own ranges.
    [switch]$SkipAuditLog,
    [ValidateRange(1, 180)]
    [int]$AuditLogWaitMinutes = 15,
    [ValidateRange(1, 50)]
    [int]$AuditLogMaxInFlight = 40,
    # The operator's statement that the customer confirmed every relevant production environment logs to Purview for the window: the one fact the
    # collector cannot establish itself, and a necessary (not sufficient) condition for reading a zero in the audit log as a measured zero.
    [switch]$PowerPlatformAuditCoverageConfirmed,
    [switch]$SkipCompliance,
    [switch]$VerboseLog,
    [switch]$NoHeatmap,
    [switch]$RestorePrivacySetting,
    [switch]$KeepHashedUPNs,
    [string]$PriorReportPath
)

Write-Host 'M365-LOA-v08.ps1 has been renamed to Invoke-M365LOA.ps1; this forwarding stub is removed in the next release. Starting Invoke-M365LOA.ps1 ...'
& (Join-Path $PSScriptRoot 'Invoke-M365LOA.ps1') @PSBoundParameters
