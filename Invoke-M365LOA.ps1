using module .\modules\Classes.psm1

<#
.SYNOPSIS
    Invoke-M365LOA.ps1 - the M365 License Optimization Audit orchestrator.

.DESCRIPTION
    Thin orchestrator that imports modules and runs the audit pipeline.

    Pipeline stages:
      1. Parameters & Init         (this file)
      2. Helpers & Static Data     (modules/Helpers.psm1)
      3. Connection & Auth         (modules/Connection.psm1) - FROZEN
      4. Graph Report Downloads    (modules/GraphCollection.psm1)
      5. Extended Data Collection  (modules/ExoCollection.psm1,
                                    modules/EntraCollection.psm1,
                                    modules/SkuInventory.psm1)
      6. Per-User Context Build    (modules/UserContext.psm1)
      7. Scenario Evaluation       (modules/ScenarioEngine.psm1)
      8. Output Generation         (modules/OutputWriter.psm1, modules/SummaryEngine.psm1)
      9. Post-processors           (M365-Heatmap.ps1, M365-SummaryXLS.ps1 - optional)

.PARAMETER OutputProfile
    Standard preserves the script CLI. Secure creates a private working folder and the three customer deliverables with concise console output.
.PARAMETER IncludeReviewNames
    Include safe display names in the private workbook for this run only. Requires ConsultantReviewRoot.
.PARAMETER ConsultantReviewRoot
    Opt in to a private Standard or Secure review record. Supply an absolute private folder outside Git and audit output.
    Use local unsynced folders without links. Limit an existing private root to the current user, SYSTEM and administrators.
    The read-only replay copies and the manifest contain sensitive assessment information. Keep both private.
.PARAMETER OutputFolder
    Directory for output files. Defaults to the output folder beside this script.
.PARAMETER ReportPeriod
    Graph usage report period: D7, D30, D90, D180. Default: D90.
.PARAMETER InactiveSignInDays
    Days without sign-in to flag as dormant. Default: 30.
.PARAMETER SkipEXO
    Skip Exchange Online data collection (no mailbox types, MDO, etc.).
.PARAMETER SkipArchiveSize
    Skip the serial Exchange Online archive-mailbox size collection stage.
.PARAMETER MaxArchiveMailboxes
    Maximum archive-mailbox population to size. Defaults to 2000.
.PARAMETER SkipPbiActivity
    Skip the Power BI Admin activity-events collection (Fabric read-only admin APIs).
    Without it, 176 is skipped and the SKU-only Power BI checks (095/175) remain.
.PARAMETER SkipAuditLog
    Skip the Purview unified audit log collection (Power Apps, Power Automate and Copilot activity, read through Graph audit search).
    With this switch no audit search is submitted and the audit-log columns of the CSV stay blank (unread).
.PARAMETER AuditLogWaitMinutes
    Minutes the drain at the end of stage 3 may spend reading the audit log searches, 1 to 180. No new request starts after that limit; a request already running can end later. Default: 90 for both output profiles. Collection finishes earlier when the searches are complete.
.PARAMETER AuditLogMaxInFlight
    Most audit log searches submitted at once, 1 to 50. Microsoft's baseline is at least 50 queued or running searches per tenant, shared with other applications, and the default stays below it. Default: 40.
.PARAMETER PowerPlatformAuditCoverageConfirmed
    The operator's statement that the customer confirmed every relevant production environment logs to Purview for the audit window.
    It is necessary, not sufficient, for an absence of activity in the audit log to be read as a measured zero: audit ingestion confirmed on, a complete read, an observed pipeline and a confirmed family are needed too. Without it only observed activity is reported.
    A family is confirmed only by a commit that adds it to the collector's confirmation list and cites the probe run that met its acceptance criteria (Helpers' Test-AuditLogFamilyConfirmed reads the list), so none is confirmed until such a commit lands.
.PARAMETER SkipCompliance
    Skip Security & Compliance posture collection (DLP, sensitivity labels, retention). Defaults to the value of -SkipEXO if not specified.
.PARAMETER VerboseLog
    Enable DEBUG-level logging for per-user/per-scenario tracing.
.PARAMETER WordStyle
    Classic uses the July design for both Word reports. Current uses the artwork and contents page.
    The Secure profile does not generate Word reports.
.PARAMETER AssessmentTextMode
    Reviewed is the default. It appends two display columns and uses the reviewed report wording.
    Legacy keeps the original 127-column CSV and report presentation.
.PARAMETER NoHeatmap
    Skip automatic heatmap HTML generation after CSV export.
.PARAMETER RestorePrivacySetting
    Close out the tenant report privacy setting: make sure names are concealed in usage reports
    (displayConcealedNames = true) and read the setting back. It runs once, before the Graph session is
    disconnected, when the audit completes and when it aborts after connecting, whether or not this run
    made the names visible. A run that itself asked to make them visible always sends the change; any
    other run reads the setting and changes it only when it is off. Either way it reads it back. A
    close-out that cannot be verified fails the run and names the manual check. The read confirms the
    setting itself; when existing and regenerated usage reports follow is on Microsoft's own timeline.
    OFF by default: LOA engagements run the audit multiple times, and the setting takes time to propagate
    into Graph usage reports -- restoring after every run makes the NEXT run's reports come back with
    hashed UPNs. Pass this switch on the engagement's FINAL run (GDPR: the unhidden state should not
    outlive the engagement).
.PARAMETER KeepHashedUPNs
    Skip unhiding user data in Graph usage reports (leave displayConcealedNames as-is).
    OFF by default: v0.8 unhides reports automatically like v0.7.1 did. Pass this switch
    to opt OUT of that behavior on a run where hashed/pseudonymized UPNs are acceptable
    or required (e.g. a quick scoping pass before the customer has approved the full
    engagement). It governs collection only: passed together with -RestorePrivacySetting,
    nothing is unhidden and the setting is still closed out at the end of the run.
#>

#Requires -PSEdition Core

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
    [int]$AuditLogWaitMinutes = 90,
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
    [string]$PriorReportPath,
    [ValidateSet('Standard','Secure')]
    [string]$OutputProfile = 'Standard',
    [string]$ConsultantReviewRoot,
    [switch]$IncludeReviewNames,
    [ValidateSet('Legacy','Reviewed')]
    [string]$AssessmentTextMode = 'Reviewed',
    [ValidateSet('Classic','Current')][string]$WordStyle = 'Classic'
)

# PowerShell 7.7 or later only (README, Requirements). On .NET 11 a double converts to a decimal exactly, so a money figure
# that passes through a double reads differently below 7.7, and the suite runs on 7.7 alone. First, before anything runs.
if ($PSVersionTable.PSVersion -lt [version]'7.7') {
    throw "Invoke-M365LOA.ps1 needs PowerShell 7.7 or later, and this is PowerShell $($PSVersionTable.PSVersion). Install PowerShell 7.7 from Microsoft (https://learn.microsoft.com/powershell/scripting/install/installing-powershell-on-windows) and start the script with pwsh, not powershell.exe."
}

# ==============================================================================
# CONSOLE PROGRESS POLICY
# ==============================================================================
# The Microsoft Graph PowerShell SDK emits a Write-Progress record ("Graph Request
# completed. (Number of bytes processed: N)", activity WriteRequestProgressActivity) for
# EVERY request, and never sends the matching -Completed record. PowerShell therefore keeps
# the banner reserved at the bottom of the console for the entire run: it permanently steals
# console rows, repaints on every request, and makes the stage output appear to scroll in
# jerks rather than flowing past.
#
# Silencing it here is the DEFAULT, not a blanket ban -- this tool has two progress bars of
# its own that are genuinely wanted (SignInLogCollection's pacing/ETA bar from PR #90, which
# exists precisely because that stage can run for minutes with no other feedback, and
# PstnCollection's paging bar). Both re-enable it for their own scope; Invoke-GraphWithRetry
# then re-suppresses inside them, so the SDK stays quiet even during those stages.
# PowerShell's scoping makes that compose: an inner assignment shadows without disturbing the
# caller (verified, not assumed).
#
# GLOBAL scope, with the previous value restored at COMPLETION.
#
# An earlier revision used script scope, on the strength of a probe showing module functions
# picking it up. That probe was right about the OUTCOME and wrong about the MECHANISM (cubic
# review): a module function resolves an unscoped preference variable through its own module
# scope and then the GLOBAL scope -- never the caller's script scope. It appeared to work only
# because, for a `pwsh -File` entry script, the script scope IS the global scope (verified:
# `$script:ProgressPreference -eq $global:ProgressPreference` is $true there). That is a
# property of the invocation, not of script scope, so dot-sourcing this file or running it
# from an existing session would silently bring the banner back.
#
# The distinction matters because layer 3 (Invoke-GraphWithRetry) covers only the ~40 call
# sites routed through it -- SkuInventory, EntraCollection, ComplianceCollection, Connection
# and GraphCollection all call Graph cmdlets directly -- so this assignment does most of the
# work and cannot be the fragile one.
#
# $global: does leak into a session that dot-sources this script, hence the restore at the
# end of this file. $null is a meaningful prior value (never set), so it is captured as-is
# and removed rather than written back on restore.
#
# NOTE for future editors: OrchestratorGuards.Tests.ps1 locates the final section of this
# file with a plain IndexOf on its banner text, so a comment line up here that begins with
# that banner silently re-points four source-shape assertions at the wrong region. Drafting
# this note is exactly how that happened. Keep such references mid-sentence, as above.
$script:_priorProgressPreference = if (Test-Path Variable:\global:ProgressPreference) { $global:ProgressPreference } else { $null }
$global:ProgressPreference = 'SilentlyContinue'

# Invoked from one place, the outermost finally at the end of the script, so a terminating error cannot leave a
# dot-sourcing session with progress switched off. It must run AFTER the last Graph call:
# Restore-LOAPrivacySetting sends requests during the privacy close-out, and restoring the caller's
# 'Continue' before it would let the SDK pin its banner one final time.
# Best-effort by design -- a cosmetic console setting must never mask the run's outcome.
# Restoring $null means the variable was never set, so remove it rather than writing a
# literal $null back.
$script:_restoreProgressPreference = {
    try {
        if ($null -eq $script:_priorProgressPreference) {
            Remove-Variable -Name ProgressPreference -Scope Global -ErrorAction SilentlyContinue
        } else {
            $global:ProgressPreference = $script:_priorProgressPreference
        }
    } catch { }
}

# Everything from here to the end runs inside a try/finally so the caller's progress
# preference is restored on EVERY exit -- success, a handled failure, or a terminating error
# anywhere in module import, Connect-LOA, or any stage (cubic, confidence 10). An earlier
# revision invoked the restore from the end of the file plus the Stage 3-6 catch, which left
# ~70 statements before that wrap unprotected, including all 12 module imports and the auth
# call. The finally also guarantees the restore is the LAST thing to run, after the requests of a
# -RestorePrivacySetting close-out, so the SDK cannot pin its banner one more time.
# Body is deliberately NOT re-indented: it would bury a 2-line change in an 800-line diff and
# break the column-0 anchors OrchestratorGuards.Tests.ps1 matches on.
$script:_priorLoaOutputProfile = [Environment]::GetEnvironmentVariable('LOA_OUTPUT_PROFILE','Process')
$script:_hadLoaOutputProfile = Test-Path Env:LOA_OUTPUT_PROFILE
try {
$reviewRequested=$PSBoundParameters.ContainsKey('ConsultantReviewRoot')
if ($IncludeReviewNames -and !$reviewRequested) { throw 'IncludeReviewNames requires ConsultantReviewRoot.' }
$reviewRun=$null
$reviewFailure=$null
if ($reviewRequested) {
    $selected=$script:_priorLoaOutputProfile
    if (($selected -and $selected -notin 'Secure','Standard') -or
        ($selected -and $PSBoundParameters.ContainsKey('OutputProfile') -and $selected -ne $OutputProfile) -or
        $AssessmentTextMode -ne 'Reviewed' -or $NoHeatmap) { throw 'Consultant review requires compatible Reviewed settings.' }
    $AssessmentTextMode='Reviewed'
    $WordStyle=if ($WordStyle -eq 'Current') {'Current'} else {'Classic'}
    $ReportPeriod=$ReportPeriod.ToUpperInvariant()
    $OutputProfile=if ($selected -eq 'Secure' -or $OutputProfile -eq 'Secure') {'Secure'} else {'Standard'}
    if ($env:LOA_RUNTIME_HOST) {
        if ($env:LOA_RUNTIME_HOST -cne 'MemoryV1' -or $OutputProfile -ne 'Secure' -or
            !(Get-Command Get-LoaMemoryReviewCapability -ErrorAction Ignore) -or (Get-LoaMemoryReviewCapability) -ne 1) {
            throw 'Consultant review requires a capable Secure host.'
        }
        Import-LoaMemoryModule 'modules/ConsultantReview.psm1'
    } else {
        if (!(Test-Path -LiteralPath "$PSScriptRoot/modules/ConsultantReview.psm1")) { throw 'Consultant review requires the review module.' }
        Import-Module "$PSScriptRoot/modules/ConsultantReview.psm1" -Force -DisableNameChecking -ErrorAction Stop
    }
    if ($OutputProfile -eq 'Secure' -and !$PSBoundParameters.ContainsKey('OutputFolder') -and $env:LOA_DISTRIBUTION_ROOT) {
        $OutputFolder=Join-Path $env:LOA_DISTRIBUTION_ROOT 'output'
    }
    $OutputFolder=$ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputFolder)
    Assert-LoaReviewRoot -Root $ConsultantReviewRoot -Archive $OutputFolder -ScriptRoot $PSScriptRoot
}
$env:LOA_OUTPUT_PROFILE = $OutputProfile
if ($OutputProfile -eq 'Secure') {
    if (-not $PSBoundParameters.ContainsKey('AuditLogWaitMinutes')) { $AuditLogWaitMinutes = 90 }
    if (-not $PSBoundParameters.ContainsKey('OutputFolder') -and $env:LOA_DISTRIBUTION_ROOT) {
        $OutputFolder = Join-Path $env:LOA_DISTRIBUTION_ROOT 'output'
    }
}

# ==============================================================================
# MODULE IMPORTS
# ==============================================================================
# using module .\modules\Classes.psm1 - moved to line 1 (PS requires it before all other statements)

if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
    Import-LoaMemoryModule 'modules/ScenarioEngine.psm1'
} else {
    Import-Module "$PSScriptRoot\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
}
if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
    Import-LoaMemoryModule 'modules/Helpers.psm1'
} else {
    Import-Module "$PSScriptRoot\modules\Helpers.psm1" -Force -DisableNameChecking
}
if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
    Import-LoaMemoryModule 'modules/Connection.psm1'
} else {
    Import-Module "$PSScriptRoot\modules\Connection.psm1" -Force -DisableNameChecking
}
if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
    Import-LoaMemoryModule 'modules/GraphCollection.psm1'
} else {
    Import-Module "$PSScriptRoot\modules\GraphCollection.psm1" -Force -DisableNameChecking
}
if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
    Import-LoaMemoryModule 'modules/PstnCollection.psm1'
} else {
    Import-Module "$PSScriptRoot\modules\PstnCollection.psm1" -Force -DisableNameChecking
}
if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
    Import-LoaMemoryModule 'modules/PbiActivityCollection.psm1'
} else {
    Import-Module "$PSScriptRoot\modules\PbiActivityCollection.psm1" -Force -DisableNameChecking
}
if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
    Import-LoaMemoryModule 'modules/SignInLogCollection.psm1'
} else {
    Import-Module "$PSScriptRoot\modules\SignInLogCollection.psm1" -Force -DisableNameChecking
}
if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
    Import-LoaMemoryModule 'modules/AuditLogCollection.psm1'
} else {
    Import-Module "$PSScriptRoot\modules\AuditLogCollection.psm1" -Force -DisableNameChecking
}
if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
    Import-LoaMemoryModule 'modules/SkuInventory.psm1'
} else {
    Import-Module "$PSScriptRoot\modules\SkuInventory.psm1" -Force -DisableNameChecking
}
if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
    Import-LoaMemoryModule 'modules/ExoCollection.psm1'
} else {
    Import-Module "$PSScriptRoot\modules\ExoCollection.psm1" -Force -DisableNameChecking
}
if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
    Import-LoaMemoryModule 'modules/EntraCollection.psm1'
} else {
    Import-Module "$PSScriptRoot\modules\EntraCollection.psm1" -Force -DisableNameChecking
}
# Collection diagnostics are optional. Never call a previously loaded copy
# after an import failure. Secure only uses the private, opted-in projection.
$caLinkEnabled = $false
if ($reviewRequested) { $caLinkEnabled = $true }
$caDiagnosticsLoaded = $false
if ($OutputProfile -eq 'Standard' -or ($caLinkEnabled -and $reviewRequested)) {
    try {
        if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
            Import-LoaMemoryModule 'modules/CaConsultantDiagnostics.psm1'
        } else {
            Import-Module "$PSScriptRoot\modules\CaConsultantDiagnostics.psm1" -Force -DisableNameChecking -ErrorAction Stop
        }
        $caDiagnosticsLoaded = $true
    } catch { $caDiagnosticsLoaded = $false }
}
if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
    Import-LoaMemoryModule 'modules/UserContext.psm1'
} else {
    Import-Module "$PSScriptRoot\modules\UserContext.psm1" -Force -DisableNameChecking
}
if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
    Import-LoaMemoryModule 'modules/OutputWriter.psm1'
    Import-LoaMemoryModule 'modules/AssessmentText.psm1'
} else {
    Import-Module "$PSScriptRoot\modules\OutputWriter.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\modules\AssessmentText.psm1" -Force -DisableNameChecking
}
if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
    Import-LoaMemoryModule 'modules/SummaryEngine.psm1'
} else {
    Import-Module "$PSScriptRoot\modules\SummaryEngine.psm1" -Force -DisableNameChecking
}
if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
    Import-LoaMemoryModule 'modules/ComplianceCollection.psm1'
} else {
    Import-Module "$PSScriptRoot\modules\ComplianceCollection.psm1" -Force -DisableNameChecking
}
if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
    Import-LoaMemoryModule 'modules/ExcelWriter.psm1'
} else {
    Import-Module "$PSScriptRoot\modules\ExcelWriter.psm1"   -Force -DisableNameChecking
}

# ── Stale-class guard ────────────────────────────────────────────────────────
# `using module .\modules\Classes.psm1` pins the [UserContext] type to the
# session at first parse. Import-Module -Force reloads functions but NOT
# classes. If Classes.psm1 was modified in a long-lived pwsh session, the new
# property will be missing here and Build-UserContext fails silently with
# `InvalidOperation: The property 'X' cannot be found on this object`,
# producing a degraded report (e.g. scenario 226 will not fire).
# Probe the most recently added properties; append to this list when adding more.
$_requiredCtxProps = @(
    'CaScopeEvidence',
    'ManagedDeviceOldestSync',
    'ManagedDeviceNewestSync',
    'ManagedDeviceStaleCount',
    'ManagedDeviceNeverSyncedCount',
    'AccountCreatedDate',
    'DaysSinceAccountCreated',
    'NiSignatureVerdict',
    'NiEvidence',
    'MailboxLocation',
    'HasCrossPremisesArchive',
    'PbiRole',
    'PbiEventCount',
    'PbiLastActivityUtc',
    'PbiClients',
    'PbiEntitlement',
    'LicenseGroupsBySku',
    'LicenseStateBySku',
    'LicenseStateAsOfUtc',
    'IsB2BInvitedGuest',
    'ExternalUserState',
    'ArchiveSizeMB',
    'TelephoneActivityEvidence',
    'CopilotPlanEvidence',
    'AvdEvidence',
    'UnassessedAnnualCost',
    'UnassessedSkus',
    'PpAppLaunches',
    'PpAppsDistinct',
    'PpAppLastLaunchUtc',
    'PpFlowAuthoringEvents',
    'PpAgentInteractions',
    'PpAgentAuthoringEvents',
    'MicrosoftAgentInteractions',
    'CopilotInteractions',
    'CopilotPrompts',
    'CopilotDaysActive',
    'CopilotLastInteractionUtc',
    'CopilotHosts',
    'CopilotGroundedInteractions',
    'CopilotPluginsEnabled',
    'CopilotOtherInteractions',
    'ODUsedBytes',
    'HasWindowsAppUsage',
    'RemovableDirectPartNums',
    'RemovableDirectSkus',
    'RemovableDirectGroupsBySku',
    # Finding 36: shared computer activation, a nullable reading and its unreadable marker.
    'SharedComputerActivated', 'SharedActivationUnreadable'
)
$_probe = [UserContext]::new()
$_missing = @($_requiredCtxProps | Where-Object { -not $_probe.PSObject.Properties[$_] })
if ($_missing.Count -gt 0) {
    Write-Host ""
    Write-Host "ERROR: Stale [UserContext] class definition detected." -ForegroundColor Red
    Write-Host "Missing properties: $($_missing -join ', ')" -ForegroundColor Red
    Write-Host ""
    Write-Host "PowerShell caches classes loaded via 'using module' for the lifetime" -ForegroundColor Yellow
    Write-Host "of the session. Import-Module -Force does NOT reload them." -ForegroundColor Yellow
    Write-Host "Close this pwsh window and start a fresh one, then re-run." -ForegroundColor Yellow
    Write-Host ""
    throw "Stale UserContext class cache. Restart pwsh and re-run."
}

# ==============================================================================
# STAGE 1: INITIALIZATION
# ==============================================================================
if ($OutputProfile -eq 'Secure') {
# Distribution output setup: fail before authentication if the customer workbook cannot be built.
if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
    Import-LoaMemoryModule 'modules/SecureReports.psm1'
} else {
    Import-Module "$PSScriptRoot\modules\SecureReports.psm1" -DisableNameChecking
}
$secureOutput = New-LoaSecureOutputContext -OutputFolder $OutputFolder -ScriptRoot $PSScriptRoot
$runFolder = $secureOutput.RunFolder
$deliverablesFolder = $secureOutput.DeliverablesFolder
$OutputFolder = $secureOutput.OutputFolder
$deliverableErrors = $secureOutput.Errors
# End distribution output setup.
}

$ts = Get-Date -Format 'yyyyMMdd_HHmmss'
if ($reviewRequested) {
    try {
        $reviewSettings=@{IncludeReviewNames=$IncludeReviewNames.IsPresent; AssessmentTextMode=$AssessmentTextMode; OutputProfile=$OutputProfile
            AuditLogWaitMinutes=$AuditLogWaitMinutes; AuditLogMaxInFlight=$AuditLogMaxInFlight
            SignInMaxConcurrency=$SignInMaxConcurrency; MaxArchiveMailboxes=$MaxArchiveMailboxes
            PowerPlatformAuditCoverageConfirmed=$PowerPlatformAuditCoverageConfirmed.IsPresent
            Period=$ReportPeriod; WordStyle=$WordStyle; InactiveSignInDays=$InactiveSignInDays
            SkipEXO=$SkipEXO; SkipPbiActivity=$SkipPbiActivity; SkipCompliance=$SkipCompliance
            SkipAuditLog=$SkipAuditLog; SkipArchiveSize=$SkipArchiveSize; KeepHashedUPNs=$KeepHashedUPNs}
        $reviewRun=New-LoaReviewRun -ScriptRoot $PSScriptRoot -RunStamp $ts -Settings $reviewSettings -Archive $OutputFolder
    } catch { $reviewRun=$null; $reviewFailure="initialize/$($_.Exception.GetType().Name)" }
}
$logFile = Initialize-LogFile -OutputFolder $OutputFolder -VerboseLog:$VerboseLog
Write-Log "Parameters: ReportPeriod=$ReportPeriod, InactiveSignInDays=$InactiveSignInDays, SkipEXO=$SkipEXO, SkipPbiActivity=$SkipPbiActivity, VerboseLog=$VerboseLog"

Write-Host "`nM365 License Optimization Assessment" -ForegroundColor Cyan
if ($OutputProfile -eq 'Standard') { Write-Host "===========================================" -ForegroundColor DarkGray }

# -- Load SKU reference data --
$SkuData = Initialize-SkuData -ScriptRoot $PSScriptRoot
Write-Log "SKU data loaded: $($SkuData.FriendlyNames.Count) names, $($SkuData.MonthlyPrices.Count) prices, $($SkuData.SuiteIncludes.Count) suites"

# -- Load scenarios --
$LoadedScenarios = Import-Scenarios -Path "$PSScriptRoot\scenarios"
# Count sub-scenarios (unique tags/assessment paths) across all scenario files
$subScenarioCount = 0
if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
    foreach ($sf in Get-LoaMemoryScenarioFiles) {
        $subScenarioCount += @(Select-String -InputObject (Get-LoaMemoryText $sf.FullName) -Pattern '\.Tag\s*=' -AllMatches | ForEach-Object { $_.Matches } | ForEach-Object { $_.Value }).Count
    }
} else {
foreach ($sf in Get-ChildItem "$PSScriptRoot\scenarios\*.ps1") {
    $subScenarioCount += @(Select-String -Path $sf.FullName -Pattern '\.Tag\s*=' -AllMatches | ForEach-Object { $_.Matches } | ForEach-Object { $_.Value }).Count
}
}
if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
    Write-Verbose -Message "  Scenarios: $($LoadedScenarios.Count) loaded ($subScenarioCount sub-scenarios)"
} else {
    Write-Host "  Scenarios: $($LoadedScenarios.Count) loaded ($subScenarioCount sub-scenarios)" -ForegroundColor Gray
}

# ==============================================================================
# STAGE 2: AUTHENTICATION
# ==============================================================================

$ConnectionState = Connect-LOA -Params @{
    SkipEXO               = $SkipEXO
    NoExcel               = $false
    AutoInstallModules    = $false
    KeepHashedUPNs        = $KeepHashedUPNs
    ClientId              = $null
    TenantId              = $null
    CertificateThumbprint = $null
    CertificatePath       = $null
    CertificatePassword   = $null
    ScriptRoot            = $PSScriptRoot
}
# ==============================================================================
# STAGE 3-6 WRAP: THE PRIVACY CLOSE-OUT (opt-in)
# ==============================================================================
# Everything after the connection runs inside this try (closed right before the COMPLETION section), whose
# finally is the one place -RestorePrivacySetting is acted on: normal completion, the three abort guards inside
# it (a core activity report that cannot be read, empty tenant, every user failed) and any other exception all reach it. Without the switch the setting is
# never written at close-out: engagements run the LOA multiple times (owner decision). Deliberately NOT
# reindented (the enclosed Stage 3-6 code keeps its column-0 anchors).
$privacyRestoreFailed = $false
try {
Reset-LoaGroupMembershipState -Access $ConnectionState.HiddenMembershipAccess
$tenantDisplayName = $ConnectionState.TenantDisplayName
Write-Log "Connected to tenant: $tenantDisplayName (EXO=$($ConnectionState.ExoConnected))"

# ==============================================================================
# STAGE 3: DATA COLLECTION
# ==============================================================================
$SkippedWarnings = [System.Collections.Generic.List[string]]::new()

# 3-0. Purview unified audit log (Power Apps, Power Automate and Copilot usage; modules/AuditLogCollection.psm1): the ingestion preflight and the
# search submission. Both run right here, before any usage report, so that the searches are running at the service while the rest of stage 3
# collects; the drain is the last step of the stage (3h). The preflight MUST come before the compliance stage (3e) connects Security & Compliance
# PowerShell: that session's copy of Get-AdminAuditLogConfig always reports UnifiedAuditLogIngestionEnabled = False (Microsoft Learn,
# Get-AdminAuditLogConfig), which would read as "auditing is off" on every tenant. Inside the Stage 3-6 wrap above on purpose: Connect-LOA may
# already have lowered the report privacy setting, and an unexpected throw anywhere from here on must still get the opt-in restore.
# Everything starts at its "nothing collected" value, so every key exists whatever happens below: $AuditLogIngestion is $true, $false or $null
# (unread: -SkipEXO, a failed connection, a failed read), $AuditLogHandle says whether anything was submitted (the drain runs only when it was)
# and $AuditLogData is the default result until the drain replaces it. -PowerPlatformAuditCoverageConfirmed is the operator's statement that the
# customer confirmed every relevant production environment logs to Purview for the window; the collector cannot establish that itself, and
# without it no zero in the audit log is ever read as a measured zero.
$AuditLogOutcome = $null
$_delayEntry = $null
$AuditLogIngestion = $null
$AuditLogHandle = @{ Submitted = $false }
$AuditLogData = Get-AuditLogDefaultResult
if ($PowerPlatformAuditCoverageConfirmed) {
    Write-Log "Operator asserted -PowerPlatformAuditCoverageConfirmed: the customer confirmed that every relevant production environment logs to Purview for the audit window"
}
if ($OutputProfile -eq 'Secure' -and -not $SkipAuditLog) { Write-Host "`n[*] Preparing audit-log searches (period=$ReportPeriod); this can take a few minutes ..." -ForegroundColor Cyan }
if (-not $SkipAuditLog) {
    $AuditLogIngestion = Get-UnifiedAuditLogIngestionState -ExoConnected $ConnectionState.ExoConnected -SkippedWarnings $SkippedWarnings
    $_submissionWarnings = $SkippedWarnings
    $_delayIndex = $SkippedWarnings.Count
    $AuditLogHandle = Start-AuditLogQueries -ReportPeriod $ReportPeriod -Now ([datetime]::UtcNow) -IngestionEnabled $AuditLogIngestion -MaxInFlight $AuditLogMaxInFlight -SkippedWarnings $SkippedWarnings
    if ($AuditLogHandle.Submitted -and $AuditLogHandle.SubmitThrottled -and $SkippedWarnings.Count -eq ($_delayIndex + 1)) {
        $_delayEntry = $SkippedWarnings[$_delayIndex]
    }
} else {
    Write-Log "Audit log collection skipped (-SkipAuditLog)" -Level WARN
}

# 3a. Graph reports (parallel download)
$Reports = Get-GraphReports -ReportPeriod $ReportPeriod -SkippedWarnings $SkippedWarnings
# Unreadable-report guard (register item 68): where the email, Teams, OneDrive or SharePoint activity report arrived in a layout
# this version cannot read, every activity assessment would be withheld anyway. Stop here, before the long collection and before
# any customer file, with a message a consultant can pass on. A report that merely failed to download does not stop the run, and
# neither does an unreadable report outside those four. The key is read through the indexer: a collector without it reads as none.
$unreadableReports = $Reports['UnreadableReports']
if ($unreadableReports -is [System.Collections.IDictionary] -and $unreadableReports.Count -gt 0) {
    $unreadableCoreLines = Get-LoaUnreadableCoreReportMessage -Unreadable $unreadableReports
    if ($unreadableCoreLines.Count -gt 0) {
        Write-Log "Data collection stopped: $($unreadableCoreLines.Count) core activity report(s) could not be read" -Level ERROR
        # A requested privacy close-out runs in the Stage 3-6 finally this throw unwinds into.
        throw ($unreadableCoreLines -join [Environment]::NewLine)
    }
}
$Lookups = Build-ReportLookups -Reports $Reports

# 3b. SKU inventory, license maps, sign-in, Cloud PC
$SkuInventoryData = Get-TenantSkuInventory -SkuData $SkuData -ConnectionState $ConnectionState `
    -SkippedWarnings $SkippedWarnings -Lookups $Lookups -SkipArchiveSize:$SkipArchiveSize `
    -MaxArchiveMailboxes $MaxArchiveMailboxes

# 3c. Exchange Online (mailbox types, MDO, holds, forwarding)
$ExoData = Get-ExoData -ExoConnected $ConnectionState.ExoConnected -SkipEXO:(-not $ConnectionState.ExoConnected) `
    -SkuInventoryData $SkuInventoryData -SkippedWarnings $SkippedWarnings

# 3d. Entra ID (users, admin roles, PIM, CA policies, Intune devices)
$EntraData = Get-EntraData -SkuInventoryData $SkuInventoryData -SkippedWarnings $SkippedWarnings

# 3e. Compliance posture (DLP policies, sensitivity labels, retention policies)
$skipComplianceEffective = if ($PSBoundParameters.ContainsKey('SkipCompliance')) { $SkipCompliance } else { $SkipEXO }
$ComplianceData = Get-CompliancePosture -ConnectionState $ConnectionState -SkipCompliance:$skipComplianceEffective -SkippedWarnings $SkippedWarnings

# 3f. PSTN call records (getPstnCalls) -- per-user domestic/international profile for
# calling-plan rightsizing (106). Non-fatal: a 403 (CallRecords.Read.All not consented)
# or any download failure returns PstnDataLoaded=$false, so the 'PstnData' token is
# withheld and 106 is skipped rather than reading missing data as zero international calls.
$PstnData = Get-PstnData -ReportPeriod $ReportPeriod -SkippedWarnings $SkippedWarnings

# 3f-bis. Power BI Admin activity events + capacity/workspace inventory (Fabric read-only
# admin APIs, cert app-only). Non-fatal: HTTP 401 when the tenant setting 'Service
# principals can access read-only admin APIs' is off, or any failure, returns
# PbiActivityLoaded=$false so the 'PbiActivityData' token is withheld, 176 is skipped and
# 095/175 keep their SKU-only Power BI behaviour. -SkipPbiActivity short-circuits the call.
$PbiData = @{
    PbiActivityLoaded = $false; PbiActivityComplete = $true; PbiActivityWindowDays = 0
    PbiActivityDaysRead = 0
    PbiActivityProfile = @{}; WorkspaceMap = @{}; DatasetMap = @{}; Capacities = @(); HasQualifyingPbiCapacity = $false
    WorkspaceMapComplete = $true
    ActivityRowCount = 0; DayCount = 0; SkipReason = 'SkipPbiActivity'
}
if (-not $SkipPbiActivity) {
    $PbiData = Get-PbiData -ReportPeriod $ReportPeriod -ConnectionState $ConnectionState -SkippedWarnings $SkippedWarnings
} else {
    Write-Log "Power BI activity collection skipped (-SkipPbiActivity)" -Level WARN
}

# 3g. Non-interactive sign-in log profiling (auditLogs/signIns, beta) -- per-candidate
# NI signature so 030/040 can tell unattended automation from a user's device refreshing
# tokens. Candidates: licensed + recent NI + stale/absent interactive sign-in. Non-fatal:
# any first-query failure (permission, Entra P1/P2 licensing) returns SignInLogLoaded=$false
# and the scenarios keep their pre-existing hedged wording.
$SignInLogData = @{ UserNiAssessment = @{}; UserNiProfile = @{}; SignInLogLoaded = $false; CandidateCount = 0; QueriedCount = 0 }
if ($SkuInventoryData.SignInDataLoaded -eq $true) {
    $niCandidates = Get-NiCandidateUpns -UserLicenseMap $SkuInventoryData.UserLicenseMap -LkpSignIn $SkuInventoryData.LkpSignIn -InactiveSignInDays $InactiveSignInDays
    $SignInLogData = Get-SignInLogData -CandidateUpns $niCandidates -SkippedWarnings $SkippedWarnings -MaxConcurrency $SignInMaxConcurrency
} else {
    Write-Log "Sign-in log profiling skipped -- signInActivity data was not loaded (candidate selection depends on it)" -Level WARN
}

# 3g-2. Azure Virtual Desktop: is the app in the directory, and did an account without a Cloud PC sign in to it (audit finding 17)? Two or a few
# requests for the whole tenant. Never fatal: a failed read leaves the question unknown, and an unknown answer holds the saving.
$AvdEvidence = Get-AvdTenantEvidence -CloudPcUpns (Get-LoaCloudPcHolderUpns -UserLicenseMap $SkuInventoryData.UserLicenseMap) -SkippedWarnings $SkippedWarnings

# 3h. Purview unified audit log: drain the searches submitted at the top of this stage (3-0). Last on purpose: they have been running at the service
# through everything above, and the drain's own deadline (-AuditLogWaitMinutes) starts here. Only a handle that was submitted is drained; a skipped,
# switched-off, refused or failed submission leaves the default result in place (nothing loaded, nothing measured).
$_beforeDrain = $SkippedWarnings.Count
if ($AuditLogHandle.Submitted -eq $true) {
    $AuditLogData = Complete-AuditLogQueries -Handle $AuditLogHandle -WaitMinutes $AuditLogWaitMinutes -SkippedWarnings $SkippedWarnings
}

# Reconcile the single notice owned by submission. Other collectors share
# this list and may have appended identical messages in the meantime.
if (-not $SkipAuditLog -and $AuditLogHandle -is [hashtable] -and $AuditLogData -is [hashtable]) {
    $_drainWarnings = $SkippedWarnings.Count - $_beforeDrain
    $AuditLogOutcome = Get-LoaAuditCollectionOutcome -Handle $AuditLogHandle -Result $AuditLogData `
        -Requested $true -DrainWarned ($_drainWarnings -gt 0)
    # Only the synchronous drain writes in this interval. Write-AuditLogDrainWarning
    # emits a separate entry for each incomplete family, unverified read and fault.
    $_explained = $_drainWarnings -gt 0 -and $_drainWarnings -ge $AuditLogOutcome.RequiredWarnings
    if ($null -ne $_delayEntry -and [object]::ReferenceEquals($_submissionWarnings, $SkippedWarnings) -and
        $_delayIndex -lt $SkippedWarnings.Count -and [object]::ReferenceEquals($_delayEntry, $SkippedWarnings[$_delayIndex]) -and
        ($AuditLogOutcome.RecoveredSubmission -or $_explained)) {
        $SkippedWarnings.RemoveAt($_delayIndex)
        if ($AuditLogOutcome.RecoveredSubmission) {
            Write-Log "Audit log: all $($AuditLogOutcome.Drained) searches completed after an initial submission delay." -Level INFO
        }
        elseif ($AuditLogOutcome.State -eq 'Fault') {
            Write-Log "Audit log: submission resumed, but the drain reported an error. See the warning above." -Level INFO
        }
    }
    elseif ($AuditLogOutcome.RecoveredSubmission) {
        # Ambiguous ownership. Do not print a recovery beside an unresolved notice.
        $AuditLogOutcome = $null
    }
}

# ==============================================================================
# STAGE 4: PER-USER ANALYSIS (Context Build -> Scenario Evaluation)
# ==============================================================================
# Merge UPNs from directory, active user report, and M365 app report (matches monolith)
$allUPNs = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
foreach ($k in $SkuInventoryData.AllUPNs) { [void]$allUPNs.Add($k) }
if ($Lookups.ActiveUser) { foreach ($entry in $Lookups.ActiveUser.GetEnumerator()) { [void]$allUPNs.Add($entry.Key) } }
if ($Lookups.M365App) { foreach ($entry in $Lookups.M365App.GetEnumerator()) { [void]$allUPNs.Add($entry.Key) } }

# Empty-tenant guard: distinct from the post-loop $userFailCount guard below, which only
# catches the case where every user THREW during analysis. If $allUPNs itself is empty
# (Graph permission gap, wrong-tenant connection, or a silently-swallowed upstream
# throttling/collection failure that returned zero users), the per-user foreach never
# executes at all -- $userFailCount stays 0, that guard never fires, and the run would
# otherwise proceed to write empty CSV/XLSX/heatmap deliverables with a green "Complete"
# banner and no non-zero exit signal for automation/CI to catch. Abort loudly instead.
if ($allUPNs.Count -eq 0) {
    $emptyInventoryWarning = Get-LoaMembershipWarning -Gaps $EntraData.MembershipGaps -EmptyInventory
    if ($emptyInventoryWarning) { Write-Warning $emptyInventoryWarning; [void]$SkippedWarnings.Add($emptyInventoryWarning) }
    # A requested privacy close-out runs in the Stage 3-6 finally this throw unwinds into.
    if ($SkippedWarnings.Count -gt 0) {
        Write-Log "Data collection stopped with $($SkippedWarnings.Count) warning(s) before analysis" -Level WARN
    }
    throw "ABORT: no users found in tenant inventory -- aborting. This likely indicates a Graph permission gap, wrong tenant connection, or an upstream data-collection failure."
}

Write-Host "`n[9/12] Analyzing $($allUPNs.Count) users ..." -ForegroundColor Cyan
Write-Log "[9/12] Per-user analysis: $($allUPNs.Count) users, $($LoadedScenarios.Count) scenarios"

$Thresholds = @{
    ExchangeLow  = 50;  ExchangeHigh  = 500
    TeamsLow     = 20;  TeamsHigh     = 200
    OneDriveLow  = 10;  OneDriveHigh  = 100
    SharePointLow = 10; SharePointHigh = 100
    InactiveSignInDays = $InactiveSignInDays
}

# -- Tenant-level pre-computations for scenario context --
# TenantFamily detection + arbitrage seat counts (external-review money batch,
# 2026-07-12): extracted to Helpers Get-TenantFamilyInfo. The old inline regexes
# missed the modern MICROSOFT365_E3/E5 partnumbers, modern M365_BUSINESS_*, and every
# EEA no-Teams variant -- misclassifying fully Teams-unbundled tenants as 'Mixed'
# (wrong 080 rescue target) and undercounting E3 arbitrage seats (an 800-seat
# MICROSOFT365_E3 tenant read as 0, leaving E3ToBpEligible open past the 300-seat
# Business cap). Combined arbitrage cap: all cross-family paths share the 300-seat
# Business limit.
$_tenantFamilyInfo = Get-TenantFamilyInfo -SubscribedSkus $SkuInventoryData.SubscribedSkus -SkuData $SkuData
$_tenantFamily           = $_tenantFamilyInfo.TenantFamily
$_bizFamilyConsumed      = $_tenantFamilyInfo.BizFamilyConsumed
# PROVISIONED trio seats -- what Microsoft's 300 cap is actually counted on. Exposed to
# scenarios so a cross-family recommendation can tell whether the move it proposes could
# even be purchased: a tenant at 300 provisioned cannot take another Business seat, however
# few are currently assigned.
$_bizFamilyProvisioned   = $_tenantFamilyInfo.BizFamilyProvisioned
$_stdpackConsumed        = $_tenantFamilyInfo.StdpackConsumed
$_speE3Consumed          = $_tenantFamilyInfo.SpeE3Consumed
$_appsEntConsumed        = $_tenantFamilyInfo.AppsEntConsumed
$_combinedArbitrageSeats = $_tenantFamilyInfo.CombinedArbitrageSeats

# Power BI Premium Capacity detection (RC6 ord 4, CRITICAL: Test-PbiPremiumCapacitySku
# excludes PER_USER partnumbers, so a PPU-only tenant with zero real capacity no longer
# reads as having capacity)
$_hasPbiPremiumCapacity = $false
foreach ($sku in $SkuInventoryData.SubscribedSkus) {
    if ((Test-PbiPremiumCapacitySku -SkuPartNumber $sku.SkuPartNumber) -and $sku.CapabilityStatus -eq 'Enabled') {
        $_hasPbiPremiumCapacity = $true; break
    }
}

# Intune app protection evidence (EntraCollection's Get-IntuneAppProtectionEvidence, handed on by Get-EntraData): the collector's own result when that is a
# dictionary, else the NOT-RUN default, so the key is always present. The default says nothing was read (Loaded and Complete $false, FailureReason
# 'NotRun'); it never says that no policy exists, and a reader that finds the key absent reads it the same way. "Completely enumerated" is decided only by
# Helpers' Test-EvidenceEnumerationComplete. Computed here, ahead of the tenant table below, so that the table gains one plain line and no closing brace in
# column 1 (the pins in OrchestratorGuards.Tests.ps1 read the table up to its first one).
$_intuneAppProtection = if ($EntraData.IntuneAppProtection -is [System.Collections.IDictionary]) { $EntraData.IntuneAppProtection } else {
    @{
        Family                   = 'IntuneAppProtection'
        Loaded                   = $false
        Complete                 = $false
        FailureReason            = 'NotRun'
        UnreadSources            = [string[]]@()
        PolicyCount              = 0
        TypeCounts               = @{}
        UnsupportedTypes         = [string[]]@()
        ScopeComplete            = $false
        AllUsersPolicyExclusions = [System.Collections.Generic.List[System.Collections.Generic.HashSet[string]]]::new()
        PossibleAllUsersExclusions = [System.Collections.Generic.List[System.Collections.Generic.HashSet[string]]]::new()
        CoveredUpns              = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        PossiblyCoveredUpns      = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        UnresolvedUpns           = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        UnresolvedAllExcept      = [System.Collections.Generic.List[System.Collections.Generic.HashSet[string]]]::new()
        RegistrationsRead        = $false
    }
}

# Entra governance evidence (Lane C; EntraCollection's Get-EntraGovernanceEvidence, handed on by Get-EntraData): the collector's own result when that is
# a dictionary, else the NOT-RUN default, so the key is always present. The default says nothing was read (Loaded and Complete $false, FailureReason
# 'NotRun'); it never says that nobody depends on PIM for Groups, approvals, access reviews or access packages, and a reader that finds the key absent
# reads it the same way (Helpers' Get-EntraGovernanceState: NotRun keeps every figure of scenario 200 as it was). Computed here for the same reason as the
# Intune default above: the tenant table gains one plain line.
$_entraGovernance = if ($EntraData.EntraGovernance -is [System.Collections.IDictionary]) { $EntraData.EntraGovernance } else {
    @{
        Family                 = 'EntraGovernance'
        Loaded                 = $false
        Complete               = $false
        FailureReason          = 'NotRun'
        UnreadSources          = [string[]]@()
        FeatureReasons         = @{}
        GroupDiscoveryComplete = $false
        CandidateGroupCount    = 0
        PimGroupCount          = 0
        DependentUpns          = @{}
        UnresolvedUpns         = @{}
        UnresolvedAllExcept    = [System.Collections.Generic.List[hashtable]]::new()
    }
}

$TenantContext = @{
    IncludeAssessmentText = ($AssessmentTextMode -eq 'Reviewed')
    SkuData         = $SkuData
    Lookups         = $Lookups
    ReportPeriod    = $ReportPeriod
    ExoConnected    = $ConnectionState.ExoConnected
    # B4a (cubic PR #93 follow-up): ExoConnected alone doesn't prove the per-mailbox
    # sweep actually populated anything -- a run where EXO connected but the sweep
    # returned nothing (partial failure) must not read as "verified" by
    # Test-ExoDataVerified. LkpMailboxType is populated in the same per-mailbox loop
    # iteration as LkpLitigationHold (SkuInventory.psm1), so a non-zero count here is a
    # reliable proxy for "the sweep ran and returned rows."
    ExoDataPopulated = ($SkuInventoryData.LkpMailboxType.Count -gt 0)
    # ActivityData requires ALL four core activity reports to have DOWNLOADED
    # successfully (per-report status from Get-GraphReports) -- a single failed report
    # (e.g. Email) would otherwise read as genuine zero usage and emit false Tier-1
    # findings. ActivationsData gates the activation-dependent scenarios (270/271/215/082)
    # the same way. A successfully downloaded but empty report does NOT withhold a token.
    # Must be a real [string[]] -- a $()+$() expression here once collapsed to the
    # concatenated string 'ActivityDataSignInData' and silently skipped all 29
    # ActivityData-gated scenarios (zero DORMANT/NEVER_ACTIVATED/etc. in the output).
    AvailableData   = Get-AvailableDataTokens -Lookups $Lookups -SignInDataLoaded ($SkuInventoryData.SignInDataLoaded -eq $true) -ReportLoadStatus $Reports['ReportLoadStatus'] -PstnDataLoaded ($PstnData.PstnDataLoaded -eq $true) -SignInLogLoaded ($SignInLogData.SignInLogLoaded -eq $true) -PbiActivityLoaded ($PbiData.PbiActivityLoaded -eq $true) -AuditLogLoaded ($AuditLogData.AuditLogLoaded -eq $true)
    InactiveSignInDays = $InactiveSignInDays
    MdoCoverageChecked = ($ExoData.MdoCoverageChecked -eq $true)
    # EX-15: the tenant-wide Safe Attachments SPO/OneDrive/Teams toggle, read during
    # ExoCollection. AtpPolicyLoaded distinguishes measured-off from not-evaluated (a
    # -SkipEXO run flows $false/$false here naturally -> no exec-summary notice row).
    AtpSpoTeamsOdbEnabled = ($ExoData.AtpSpoTeamsOdbEnabled -eq $true)
    AtpPolicyLoaded       = ($ExoData.AtpPolicyLoaded -eq $true)
    UserDisabledPlansMap = $SkuInventoryData.UserDisabledPlansMap
    # The same switched-off plans per held licence (UPN -> part number -> set): 070 needs to know
    # WHICH licence has a plan off, which the flat map above cannot say.
    UserLicenseOffTokensMap = $SkuInventoryData.UserLicenseOffTokensMap
    # Per-user PSTN call profile (UPN -> @{Domestic;International;Unknown;Total}) for 106.
    # Empty @{} when PstnData was withheld -- 106 is DependsOn-gated on 'PstnData' so it
    # never reads this on a failed collection.
    PstnCallProfile = $PstnData.UserPstnProfile
    # Task 1 (PR #84 deferred cubic finding): $true unless the getPstnCalls paging backstop
    # tripped with pages still pending -- a truncated profile can prove PRESENCE but never
    # ABSENCE. Consumed by Helpers.psm1 Test-HasPstnEvidence and scenarios 105/106/250 so a
    # user with zero rows in a truncated log is not read as confirmed-zero PSTN usage.
    PstnDataComplete = ($PstnData.PstnDataComplete -eq $true)
    # T1 (PR8): whether the getDirectRoutingCalls fetch succeeded this run (Direct Routing
    # telephony evidence). Folded into the per-user profile as a DirectRouting count; this
    # tenant-level flag lets 105 make a confident "no Direct Routing calls" claim only when
    # the log was actually collected (a DR fetch failure leaves the count absent, which must
    # not read as a verified zero). $false when PSTN data was never collected or DR failed.
    PstnDirectRoutingLoaded = ($PstnData.DirectRoutingLoaded -eq $true)
    # Finding 2 (cubic PR #108): DR-only completeness, kept SEPARATE from PstnDataComplete
    # (which is CP-only). Defaults true; false only when the getDirectRoutingCalls paging
    # backstop tripped with pages pending. Consumed by Helpers.psm1 Test-HasPstnEvidence
    # (authoritative-absence gate) and 105 (confident "0 Direct Routing call records" wording)
    # so a truncated DR log never reads as a confirmed DR zero, while a DR truncation never
    # demotes a complete calling-plan finding (106 downgrade / 105 shelfware).
    PstnDirectRoutingComplete = ($PstnData.PstnDirectRoutingComplete -ne $false)
    # Real queried PSTN window (RC6 ord 38/39/81) -- min(requested, 90), never the raw
    # unclamped -ReportPeriod day count. Consumed by 106 and 250 for window wording.
    PstnWindowDays  = $PstnData.PstnWindowDays
    # Power BI Admin activity events + capacity/workspace inventory (PbiActivityCollection.psm1,
    # Fabric read-only admin APIs). API-derived, separate from the SKU-inventory
    # HasPbiPremiumCapacity flag below -- 175 Path 1 still keys on the SKU flag when this
    # activity data is absent. PbiActivityComplete follows the PstnDirectRoutingComplete
    # idiom (defaults true; false only when the collector's own day-loop backstop tripped
    # with days still pending, i.e. absence cannot be proven from a truncated log).
    PbiActivityProfile       = $PbiData.PbiActivityProfile
    PbiActivityLoaded        = ($PbiData.PbiActivityLoaded -eq $true)
    PbiActivityComplete      = ($PbiData.PbiActivityComplete -ne $false)
    PbiActivityWindowDays    = $PbiData.PbiActivityWindowDays
    # How much of that window the collector actually drained. 176 reads it ONLY on a
    # truncated run, where a card that still said "the last 27 days" would assert a full
    # window and retract it two sentences later.
    PbiActivityDaysRead      = [int]$PbiData.PbiActivityDaysRead
    PbiWorkspaceMap          = $PbiData.WorkspaceMap
    # datasetId -> workspaceId from admin/groups?$expand=datasets (PR C). Evidence only:
    # 176's semantic-model check reads a dataset absent from it as unconfirmed, never as
    # blocked. Same bare read as PbiWorkspaceMap -- the collector and the default hashtable
    # both always carry the key.
    PbiDatasetMap            = $PbiData.DatasetMap
    # Follows the PbiActivityComplete idiom (defaults true; false only when the collector's
    # workspace-page backstop tripped with a full page pending, so the workspace AND dataset
    # maps are partial). 176 may lift a viewer verdict to High only when this is $true.
    PbiWorkspaceMapComplete  = ($PbiData.WorkspaceMapComplete -ne $false)
    HasQualifyingPbiCapacity = ($PbiData.HasQualifyingPbiCapacity -eq $true)
    # Purview unified audit log (AuditLogCollection.psm1): Power Apps, Power Automate and Copilot usage, API-derived and separate from every report-based
    # field above. REAL booleans on purpose: Test-AuditLogAbsenceMeasurable accepts nothing else as a statement (the text 'False' casts to $true and a
    # switch OBJECT is no boolean), and AuditLogIngestionEnabled is passed on exactly as the preflight answered: $true, $false or $null (unread).
    # AuditLogComplete follows the -ne $false idiom of the Power BI flag above; AuditLogFamilies is the result's per-family block, which the result
    # keeps under the key Families; the profile is keyed by user principal name, case-insensitively.
    AuditLogProfile           = $AuditLogData.AuditLogProfile
    AuditLogLoaded            = ($AuditLogData.AuditLogLoaded -eq $true)
    AuditLogComplete          = ($AuditLogData.AuditLogComplete -ne $false)
    AuditLogWindowDays        = [int]$AuditLogData.AuditLogWindowDays
    AuditLogDaysRead          = [int]$AuditLogData.AuditLogDaysRead
    AuditLogFamilies          = $AuditLogData.Families
    AuditLogIngestionEnabled  = $AuditLogIngestion
    AuditLogCoverageConfirmed = ($PowerPlatformAuditCoverageConfirmed.IsPresent)
    # The collector's CONFIRMATION LIST (spec section 9): the families whose live acceptance criteria were met in a probe run, each added by a commit that cites one (flow and copilot since 2026-10-25).
    # A family not on it stays unread in every consumer (its zeros stay blank, its positives change no assessment). A real string array on purpose, a copy of
    # the module's list, so no consumer can change the collector's own: Test-AuditLogFamilyConfirmed accepts any list (IList) and refuses text, sets and tables.
    AuditLogConfirmedFamilies = [string[]]@(Get-AuditLogConfirmedFamilies)
    # Tenant family & cross-family gates
    TenantFamily    = $_tenantFamily
    E1ToBasicEligible    = ($_stdpackConsumed -gt 0 -and $_combinedArbitrageSeats -le 250)
    E3ToBpEligible       = ($_speE3Consumed -gt 0 -and $_combinedArbitrageSeats -le 250)
    AppsEntToBizEligible = ($_appsEntConsumed -gt 0 -and $_combinedArbitrageSeats -le 250)
    BusinessFamilySeatInfo = "$($_bizFamilyConsumed)/300"
    BusinessFamilyProvisioned = $_bizFamilyProvisioned
    BusinessFamilyConsumed = $_bizFamilyConsumed
    # Raw combined cross-family seat count (Business-family seats + every arbitrage source
    # SKU) -- exposed alongside the three pre-derived eligibility booleans above so scenarios
    # whose Business-tier target ISN'T keyed to one of those three specific source SKUs
    # (080-FrontlinePipeline's premium-suite rescue, 195-FrankensteinSuite's F-series->SPB
    # leg) can apply the same 250-seat cap inline instead of duplicating the derivation.
    CombinedArbitrageSeats = $_combinedArbitrageSeats
    # Power BI Premium Capacity
    HasPbiPremiumCapacity = $_hasPbiPremiumCapacity
    # B2B guest coverage
    B2bGuestsCovered = $SkuInventoryData.B2bGuestsCovered
    # Cloud PC data availability
    CloudPcUsageLoaded = $SkuInventoryData.CloudPcUsageLoaded
    LkpCloudPcUsageHours = $SkuInventoryData.LkpCloudPcUsageHours
    LkpCloudPcUsageUnread = $SkuInventoryData.LkpCloudPcUsageUnread
    LkpCloudPcCreatedDate = $SkuInventoryData.LkpCloudPcCreatedDate
    LkpCloudPcDaysSinceSignIn = $SkuInventoryData.LkpCloudPcDaysSinceSignIn
    # Intune device data
    ManagedDevicesLoaded = if ($EntraData.ManagedDevicesLoaded) { $true } else { $false }
    IntuneAppProtection  = $_intuneAppProtection
    EntraGovernance      = $_entraGovernance
    # Azure Virtual Desktop in this tenant (SignInLogCollection's Get-AvdTenantEvidence); read only through Helpers' Get-LoaAvdTenantState.
    AvdEvidence          = if ($AvdEvidence -is [System.Collections.IDictionary]) { $AvdEvidence } else { @{ Family = 'AvdEvidence'; Loaded = $false; FailureReason = 'NotRun' } }
    # PIM/admin-role/CA fetch success flags (RC2 finding #69) -- each $true only when that
    # specific Graph fetch reached its success point, so 200-EntraP2Downgrade can tell a
    # genuinely-empty result apart from a failed one instead of asserting confirmed absence.
    PimDataLoaded    = if ($EntraData.PimDataLoaded) { $true } else { $false }
    AdminRolesLoaded = if ($EntraData.AdminRolesLoaded) { $true } else { $false }
    CaDataLoaded     = if ($EntraData.CaDataLoaded) { $true } else { $false }
    # Cloud Licensing data (trial/capacity/sync errors)
    CloudLicensingData   = $SkuInventoryData.CloudLicensingData
    CloudLicensingLoaded = if ($SkuInventoryData.CloudLicensingLoaded) { $true } else { $false }
    ClAssignmentErrors   = $SkuInventoryData.ClAssignmentErrors
    ClWaitingMembers     = $SkuInventoryData.ClWaitingMembers
    # Compliance posture (S&C collection)
    ComplianceData       = $ComplianceData
}

# -- Pre-compute per-user CA/Risk policy coverage (avoids O(U*P) in per-user loop) --
# Guests/external users carry a distinct CA scope (includeGuestsOrExternalUsers /
# excludeGuestsOrExternalUsers). Build the guest-UPN set so an All-users policy that
# EXCLUDES guests is not credited to a guest, and a guest-TARGETED policy is credited to
# guests (whom the member include-set never enumerates). Keyed off LkpUserObj.UserType --
# the same UPN space as $allUPNs and the policy include/exclude sets.
$_guestUpns = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
if ($SkuInventoryData.LkpUserObj) {
    foreach ($kv in $SkuInventoryData.LkpUserObj.GetEnumerator()) {
        $_uo = $kv.Value
        if ($_uo -and $_uo.UserType -eq 'Guest') { [void]$_guestUpns.Add($kv.Key) }
    }
}

$caMap = Get-LoaCaScopeEvidence -EntraData $EntraData -AllUPNs $allUPNs -GuestUpns $_guestUpns
foreach ($account in $allUPNs) {
    if ($caMap.Evidence[$account].Source -ne 'Mapped') { throw 'Incomplete Conditional Access account mapping.' }
}
$preCA = $caMap.General; $preRisk = $caMap.Risk
$_scopedCa = $caMap.ScopedGeneral; $_scopedRisk = $caMap.ScopedRisk
$_caUnknown = $caMap.UnknownGeneral; $_riskUnknown = $caMap.UnknownRisk
# Release the index before reporting on every exit from analysis.
$caLinkIndex = $null
try {
$caDiagnosticIssues = @()
if ($caDiagnosticsLoaded) {
    try {
        if ($caLinkEnabled -and ($reviewRun -or $OutputProfile -eq 'Standard')) {
            $caDiagnosticIssues = @(Get-LoaCaDiagnosticIssue -EntraData $EntraData -ScopeMap $caMap -GuestUpns $_guestUpns -LinkIndex ([ref]$caLinkIndex))
            if ($reviewRun -and $caLinkIndex.Run) { $caLinkIndex.Run=$reviewRun.RunKey }
        } else {
            $caDiagnosticIssues = @(Get-LoaCaDiagnosticIssue -EntraData $EntraData)
        }
    } catch { $caDiagnosticIssues = @() }
}

# -- Pre-compute per-user MDO coverage (avoids per-user source merging + string ops) --
$preMdo = @{}  # UPN -> @{ Coverage=; NonBuiltIn=; Summary= }

# Pre-compute tenant-wide MDO sources once
$_allTenantSrcs = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
if ($ExoData.MdoAllTenantSources -and $ExoData.MdoAllTenantSources.Count -gt 0) {
    foreach ($s in $ExoData.MdoAllTenantSources) { [void]$_allTenantSrcs.Add($s) }
}

foreach ($u in $allUPNs) {
    $mdoSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    if ($ExoData.MdoCoverageByUpn -and $ExoData.MdoCoverageByUpn.ContainsKey($u)) {
        foreach ($s in $ExoData.MdoCoverageByUpn[$u]) { [void]$mdoSet.Add($s) }
    }
    foreach ($s in $_allTenantSrcs) { [void]$mdoSet.Add($s) }
    # Domain-based fallback
    if ($mdoSet.Count -eq 0 -and $ExoData.MdoPolicyDomains -and $ExoData.MdoPolicyDomains.Count -gt 0) {
        $uDomain = ($u -split '@')[-1]
        if ($ExoData.MdoPolicyDomains.Contains($uDomain)) {
            [void]$mdoSet.Add("DomainScope:$uDomain")
        }
    }
    if ($mdoSet.Count -gt 0) {
        $srcs = @($mdoSet | Sort-Object)
        $nonBuiltIn = (@($srcs | Where-Object { $_ -ne "BuiltInProtection" }).Count -gt 0)
        $types = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($src in $srcs) {
            if ($src -match '^SafeLinks:')       { [void]$types.Add("Safe Links") }
            elseif ($src -match '^SafeAttach:')   { [void]$types.Add("Safe Attachments") }
            elseif ($src -match '^AntiPhish:')    { [void]$types.Add("Anti-Phishing") }
            elseif ($src -eq 'BuiltInProtection') { [void]$types.Add("Built-in Protection") }
            else                                  { [void]$types.Add($src) }
        }
        $preMdo[$u] = @{
            Coverage    = $srcs -join "; "
            NonBuiltIn  = $nonBuiltIn
            Summary     = ($types | Sort-Object) -join ", "
        }
    }
}

# -- Pre-compute duplicate-DisplayName clusters (rehire/leaver artifacts) --
# Admin accounts are excluded from the pool (2026-07-28): every DUPLICATE_PERSON finding on
# the run that surfaced this was a deliberate admin/productivity pair, which is recommended
# practice and not duplicate-person evidence. Union of standing admin roles + PIM eligible +
# PIM active. Each lookup is guarded (IDictionary covers both a hashtable and a generic
# Dictionary) -- on a failed Entra collection the set is simply empty and admin twins
# reappear as (savings-0) findings, never the reverse.
$_dupAdminUpns = [System.Collections.Generic.List[string]]::new()
foreach ($_admLkp in @($EntraData.AdminRoles, $EntraData.PimEligibleRoles, $EntraData.PimActiveRoles)) {
    if ($_admLkp -is [System.Collections.IDictionary]) {
        foreach ($_admKey in $_admLkp.Keys) { $_dupAdminUpns.Add([string]$_admKey) }
    }
}
$preDuplicateNames = Get-DuplicateNameLookup -LkpUserObj $SkuInventoryData.LkpUserObj -LkpMailboxType $SkuInventoryData.LkpMailboxType -UserLicenseMap $SkuInventoryData.UserLicenseMap -ExcludeAdminUpns $_dupAdminUpns.ToArray()

$userRows = [System.Collections.Generic.List[PSCustomObject]]::new()
$presentationCounts = @{Reviewed=0; NoFinding=0; Partial=0; Legacy=0; Failed=0}
$userCount = 0; $recCount = 0; $userFailCount = 0; $userSkipCount = 0
# Audit finding 07: accounts whose admin status or role-based Conditional Access scope this run could not confirm (reported after the loop).
$_roleEvidenceOpenCount = 0
$_pricedPimAccounts = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
# EX-15 / EX-01 tenant-row counters (consumed by Build-ExecutiveSummary, Stage 5e).
# Token lists mirror the catalogue's service-plan spellings: any SharePoint tier
# (Standard / Enterprise / Kiosk) counts as SharePoint/OneDrive access, and so do the
# two standalone OneDrive plans -- WACONEDRIVESTANDARD / WACONEDRIVEENTERPRISE are real
# priced catalogue entries that appear in ZERO suiteIncludes rows, so a standalone
# OneDrive holder's EffectiveSkuSet carries nothing but the partnumber; omitting them
# made a row that calls itself an upper bound quietly undercount.
# The two MDO tokens are the only Defender for Office 365 service plans reachable on a
# commercial tenant (P1 = ATP_ENTERPRISE, P2 adds THREAT_INTELLIGENCE). The membership
# test is EXACT on those two canonical spellings: the catalogue also carries
# ATP_ENTERPRISE_GOV / _FACULTY / _STUDENT / _USGOV_GCCHIGH and THREAT_INTELLIGENCE_GOV
# as friendly names, but none has a planCapabilityAliases entry and none appears in any
# suiteIncludes row, so no commercial-tenant EffectiveSkuSet or subscription can reach
# them -- recorded here so a future reader does not mistake the omission for an oversight.
# $exMdoTokens is ALSO the pool-side list at Stage 5e below: ONE variable, never a second
# literal copy of the same concept in the same file (the drift MEDIUM-6 caught).
$exSpoTokens = @('SHAREPOINTSTANDARD','SHAREPOINTENTERPRISE','SHAREPOINTDESKLESS','WACONEDRIVESTANDARD','WACONEDRIVEENTERPRISE')
$exMdoTokens = @('ATP_ENTERPRISE','THREAT_INTELLIGENCE')
$exSpoNoMdoCount = 0
$exMdoScopedSharedCount = 0
# PR C (C3): the MEASURED population behind the Power BI capacity-trade tenant row. Counted
# inside the per-user loop from the 176 blocked card's Metadata facts (PbiBlockerCode /
# PbiLogComplete): only a NotOnCapacity or DatasetNotOnCapacity blocker on a COMPLETE log is a measured reclaimable
# Pro seat -- PPU, trial and inactive-capacity (at the workspace level or behind the model), the
# three evidence-gap codes and a truncated-log viewer are all PBI_VIEWER_BLOCKED too, and none of
# them is one (Sol verdict 1). The count-only
# row keeps its wider population; the PRICED sentence uses this count alone.
# -1 means NOT MEASURED (the activity log was not collected) and suppresses the row -- distinct
# from a measured 0, which suppresses it too.
$_pbiCapacityCandidates = -1
# -1 unmeasured / 0 measured none / 1 measured present. A bool default would read an
# uncollected log as "no capacity" and price a purchase the tenant may already own
# (Sol verdict 2), so the state is an int with its own unmeasured sentinel.
$_pbiCapacityState = -1
if ($TenantContext.PbiActivityLoaded) {
    $_pbiCapacityCandidates = 0
    $_pbiCapacityState = if ($TenantContext.HasQualifyingPbiCapacity -eq $true) { 1 } else { 0 }
}
# BF-046: scope the scenario-error accumulator to THIS run by construction rather than relying
# on the module having just been imported (see ScenarioEngine.psm1's own note). Rolled up after
# the loop below, alongside $userFailCount.
Reset-ScenarioErrorTotal
# Finding 24: scenario 155's two run-level counts restart with every run, like the error total above.
Clear-LoaWorkloadDataDiagnostic
$presentationEvidence = if ($AssessmentTextMode -eq 'Reviewed') {
    # Optional cross-account evidence must never prevent an audit from completing.
    try { New-LoaPresentationEvidence -Inventory $SkuInventoryData -Tenant $TenantContext -SharePointLoaded ($Reports.ReportLoadStatus.sharePointActivity -eq $true) }
    catch { Write-Verbose 'Additional presentation evidence is unavailable.' }
}
$sw = [System.Diagnostics.Stopwatch]::StartNew()
# UTC to match Build-UserContext's RoundtripKind (Kind=Utc) parse of Graph timestamps --
# a local 'now' would inflate DaysSinceSignIn/etc. by the machine's UTC offset.
$now = [datetime]::UtcNow

foreach ($upn in $allUPNs) {
    $userCount++

    $stampingCa = $false
    # Per-user guard: an unexpected data shape or a scenario throwing a terminating error
    # must not abort the loop and silently drop every remaining user. Log, count, continue.
    try {
        # Build context
        $ctx = Build-UserContext -UPN $upn -Lookups $Lookups -SkuInventoryData $SkuInventoryData `
            -EntraData $EntraData -ExoData $ExoData -SkuData $SkuData -Thresholds $Thresholds -Now $now
        if ($null -eq $ctx) { $userSkipCount++; continue }  # soft-deleted / absent from inventory

        # A broken mapping is a run failure. Never silently omit the affected account.
        $stampingCa = $true
        $ctx.CaScopeEvidence = $caMap.Evidence[$upn]
        $caView = Get-LoaCaEvidenceView $ctx
        if ($caView.Source -ne 'Mapped') { throw 'Missing live Conditional Access evidence.' }
        # -- CA/Risk policy coverage (pre-computed) --
        $ctx.CaPolicies = if ($preCA.ContainsKey($upn)) { $preCA[$upn] } else { "" }
        $ctx.RiskPolicies = if ($preRisk.ContainsKey($upn)) { $preRisk[$upn] } else { "" }
        $ctx.MatchedScopedCaPolicy = $_scopedCa.ContainsKey($upn)
        $ctx.MatchedScopedRiskPolicy = $_scopedRisk.ContainsKey($upn)
        # Audit finding 07: a role-based policy scope that is unknown for this account travels as a missing-data token (the CSV cell included), so an
        # empty or shorter policy list beside it is never read as "no policy applies" (Helpers' Test-LoaCaScopeUnresolved).
        if ($_caUnknown.ContainsKey($upn))   { $ctx.MissingDataSources += (Get-LoaRoleEvidenceToken -Kind Ca) }
        if ($_riskUnknown.ContainsKey($upn)) { $ctx.MissingDataSources += (Get-LoaRoleEvidenceToken -Kind RiskCa) }
        if ($caView.Markers.Count) { $ctx.MissingDataSources += $caView.Markers }
        $ctx.MissingDataSourcesStr = $ctx.MissingDataSources -join '; '
        $stampingCa = $false
        if ((Test-LoaAdminStatusUnresolved -Ctx $ctx) -or (Test-LoaCaScopeUnresolved -Ctx $ctx) -or (Test-LoaCaScopeUnresolved -Ctx $ctx -Risk)) { $_roleEvidenceOpenCount++ }

        # -- MDO policy coverage (pre-computed; shared mailbox domain validation stays inline) --
        # BF-171 (run analysis 2026-08-28): $preMdo's domain-based fallback (see the block
        # above) credits `DomainScope:<domain>` coverage by UPN-domain match
        # alone, with no check that the account has a mailbox at all. Assigning that to an
        # account whose MailboxLocation is 'None' produced a self-contradicting card --
        # "This account has no Exchange Online mailbox ... " beside "1 MDO policy ... MDO
        # P1 is required" -- because MDO's mail-delivery protections have nothing to act on
        # for a mailbox that does not exist (028's issue-#44 reasoning, verbatim). ctx is
        # fully built above (Build-UserContext already ran), so ctx.MailboxLocation is
        # available here. Withholding the assignment leaves ctx at its class defaults
        # (empty Coverage, NonBuiltIn $false) so 110-ComplianceGaps' MDO legs never fire
        # for that user, the 030/040/050 policy-dependency notes render no MDO count, and
        # CSV column 24 is empty -- the intended behavioral change.
        #
        # Three deliberate choices, each fail-safe toward keeping today's behavior/coverage:
        #   - 'OnPremises' is deliberately NOT gated: in hybrid routing, mail to an
        #     on-premises mailbox (or a MailUser forward) can still transit EOP/MDO, so the
        #     coverage question stays live there.
        #   - 'Unknown' (recipient sweep not loaded / -SkipEXO) keeps coverage -- fail
        #     closed toward today's behavior (RC2 discipline: a failed sweep must never
        #     delete a finding).
        #   - A MIXED source set (per-mailbox or tenant-wide entries alongside DomainScope)
        #     keeps coverage even at 'None' -- per-mailbox sources structurally imply a
        #     mailbox, so if the signals disagree the safe reading keeps the card.
        if ($preMdo.ContainsKey($upn)) {
            $_mdoDomainScopeOnly = Test-MdoCoverageDomainScopeOnly -Coverage $preMdo[$upn].Coverage
            $_mdoNoMailboxDomainFallback = ($_mdoDomainScopeOnly -and ($ctx.MailboxLocation -eq 'None'))
            if (-not $_mdoNoMailboxDomainFallback) {
                $ctx.MdoPolicyCoverage = $preMdo[$upn].Coverage
                $ctx.MdoCoverageNonBuiltIn = $preMdo[$upn].NonBuiltIn
                $ctx.MdoPolicySummary = $preMdo[$upn].Summary
            }
        }

        # -- ComplianceDLP marker (RC2 / contract 4c): a failed/skipped S&C DLP collection leaves the
        #    per-user 'DLP User Scope' column empty, indistinguishable from a genuine measured zero.
        #    Build-UserContext has no compliance data, so stamp it here. MissingDataSources is a
        #    [string[]] on the class -- rebuild the array + re-join the string (cannot .Add() an array).
        if ((-not $ComplianceData.Loaded) -or (-not $ComplianceData.DlpPoliciesLoaded)) {
            $ctx.MissingDataSources += 'ComplianceDLP'
            $ctx.MissingDataSourcesStr = ($ctx.MissingDataSources -join "; ")
        }

        # -- Duplicate-DisplayName candidates (pre-computed) --
        $_dupKey = if ($ctx.DisplayName) { ($ctx.DisplayName.Trim().ToLowerInvariant() -replace '\s+', ' ') } else { $null }
        $ctx.DuplicateCandidateUpns = if ($_dupKey -and $preDuplicateNames.ContainsKey($_dupKey)) {
            (($preDuplicateNames[$_dupKey] | Where-Object { $_ -ne $upn }) | Sort-Object) -join "; "
        } else { "" }

        # -- Non-interactive sign-in signature (pre-computed, Stage 3g) --
        if ($SignInLogData.SignInLogLoaded -and $SignInLogData.UserNiAssessment.ContainsKey($upn)) {
            $ctx.NiSignatureVerdict = $SignInLogData.UserNiAssessment[$upn].Verdict
            $ctx.NiEvidence         = $SignInLogData.UserNiAssessment[$upn].Evidence
        }

        # -- Purview audit-log evidence (pre-computed, stages 3-0 and 3h) --
        # Stamped HERE like the Power BI fields below, and not by Build-UserContext, which receives no audit-log data (a new parameter on its signature is
        # the catastrophic-failure class: a renamed or extra parameter made every user throw). ONE call per user, before the scenarios and the CSV row read
        # the context: it sets the fifteen fields metric by metric, copies every observed positive, and stamps a zero only for a family whose absence
        # Test-AuditLogAbsenceMeasurable says is measurable (else the field stays blank). It writes nothing and logs nothing: the user principal name
        # is only its lookup key.
        Set-AuditLogContextFields -Ctx $ctx -Upn $upn -Tenant $TenantContext

        # -- Telephone calls (audit finding 32): the 'Telephone Activity Evidence' cell, from the logs the scenarios read --
        $ctx.TelephoneActivityEvidence = Get-LoaTelephoneActivityEvidence -Ctx $ctx -Tenant $TenantContext
        # -- Recent Copilot use (audit finding 31): the 'Copilot Plan Evidence' cell, after the audit-log fields it reads --
        $ctx.CopilotPlanEvidence = Get-LoaCopilotPlanEvidence -Ctx $ctx -Tenant $TenantContext
        # -- Azure Virtual Desktop in the tenant: the 'Azure Virtual Desktop Evidence' cell, the same on every row --
        $ctx.AvdEvidence = Get-LoaAvdEvidenceLabel -Tenant $TenantContext

        # -- Power BI activity evidence (pre-computed, Stage 3f-bis) --
        # Assigned HERE and not in Build-UserContext, which receives no Power BI data: adding
        # a parameter to that signature is the catastrophic-failure class (a renamed/extra
        # param made every user throw), so this follows the ctx.CaPolicies pattern above.
        #
        # THREE states, and the class defaults carry the first one. PbiActivityLoaded is false
        # -- and the 'PbiActivityData' token withheld -- whenever the collection did not
        # happen at all: -SkipPbiActivity, Fabric's read-only-admin-API tenant setting off, no
        # Power BI in the tenant, or a token/rate-limit failure. On those runs every field
        # stays at 'Unmeasured'/'' so nothing downstream can read an absent collection as a
        # measured absence.
        #
        # Loaded WITH a profile row  -> the measured facts, on EITHER completeness state:
        # presence is provable from the pages that were read, so a truncated log never
        # withdraws a fact it did establish.
        # Loaded, COMPLETE, WITHOUT a profile row -> a MEASURED zero: the log was read end to
        # end and this account appears nowhere in it. That is exactly the evidence 176's
        # shelfware card books on, so 'None' / 0 is the truthful answer here.
        # Loaded, TRUNCATED, WITHOUT a profile row -> back to 'Unmeasured' / ''. A partial log
        # proves presence for whoever appears in it and absence for nobody: the pages the
        # rate-limit backstop never read may hold exactly this account's events. Stamping
        # 'None' / 0 there asserts "the log was read and this account did nothing in it",
        # which is what OutputWriter's columns-100-103 contract says the pair means -- so it
        # would put an unproven claim on the CSV and on both dashboards as confirmed evidence.
        #
        # Statement form throughout, never an $()-inline hashtable expression: $() unwraps a
        # one-element array (the 2026-06-11 AvailableData bug), and the sort below has to be
        # ordinal-ignore-case rather than Sort-Object's culture-aware default so the joined
        # string is byte-stable across hosts.
        if ($TenantContext.PbiActivityLoaded) {
            $_pbiEntry = $null
            if ($TenantContext.PbiActivityProfile -and $TenantContext.PbiActivityProfile.ContainsKey($upn)) {
                $_pbiEntry = $TenantContext.PbiActivityProfile[$upn]
            }
            if ($null -eq $_pbiEntry) {
                # Only a COMPLETE log may assert a measured absence. On a truncated run the
                # class defaults ('Unmeasured' / '') stay, which is the same answer a run that
                # never collected at all gives -- correct, because in both cases nobody can
                # say this account did nothing. PbiActivityComplete is already on the
                # TenantContext (set from PbiData near the top of this file), so this reads a
                # value the collector computed rather than re-deriving one here.
                if ($TenantContext.PbiActivityComplete) {
                    $ctx.PbiRole            = 'None'
                    $ctx.PbiEventCount      = 0
                    $ctx.PbiLastActivityUtc = ''
                    $ctx.PbiClients         = ''
                }
            }
            else {
                # A row exists, so the account HAS events -- 'Unknown' (the collector's own
                # word for "did something the operation vocabulary does not recognise") is the
                # only safe fallback for a missing Role. 'None' would claim a measured absence
                # for an account the log actually recorded.
                $_pbiRole = 'Unknown'
                if ($_pbiEntry.ContainsKey('Role') -and -not [string]::IsNullOrWhiteSpace([string]$_pbiEntry['Role'])) {
                    $_pbiRole = [string]$_pbiEntry['Role']
                }
                $ctx.PbiRole = $_pbiRole

                # Left at the '' default when the key is absent or unparseable: the ROLE can be
                # known while the count is not, and a fabricated 0 beside a real row would be
                # a false measured zero.
                if ($_pbiEntry.ContainsKey('EventCount')) {
                    $_pbiEvents = 0
                    if ([int]::TryParse("$($_pbiEntry['EventCount'])", [ref]$_pbiEvents) -and $_pbiEvents -ge 0) {
                        $ctx.PbiEventCount = $_pbiEvents
                    }
                }

                # The collector stores a [datetime] already normalised to UTC. A string form
                # is re-parsed with InvariantCulture/RoundtripKind (271's idiom) rather than
                # the machine culture, which can read an ISO date day-for-month.
                if ($_pbiEntry.ContainsKey('LastActivityUtc') -and $null -ne $_pbiEntry['LastActivityUtc']) {
                    $_pbiLast = $_pbiEntry['LastActivityUtc']
                    if ($_pbiLast -is [datetime]) {
                        $ctx.PbiLastActivityUtc = $_pbiLast.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture)
                    }
                    else {
                        $_pbiParsed = [datetime]::MinValue
                        if ([datetime]::TryParse("$_pbiLast", [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind, [ref]$_pbiParsed)) {
                            $ctx.PbiLastActivityUtc = $_pbiParsed.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture)
                        }
                    }
                }

                if ($_pbiEntry.ContainsKey('ConsumptionMethods') -and $null -ne $_pbiEntry['ConsumptionMethods']) {
                    $_pbiMethods = [string[]]@(@($_pbiEntry['ConsumptionMethods']) | Where-Object { -not [string]::IsNullOrWhiteSpace("$_") } | ForEach-Object { "$_".Trim() })
                    if ($_pbiMethods.Count -gt 0) {
                        [array]::Sort($_pbiMethods, [StringComparer]::OrdinalIgnoreCase)
                        $ctx.PbiClients = ($_pbiMethods -join '; ')
                    }
                }
            }
        }

        # -- Power BI ENTITLEMENT (row-level three-state verdict) --
        # A LICENCE fact, folded from the held stack, and deliberately OUTSIDE the
        # PbiActivityLoaded gate above: whether this account is entitled to Power BI Pro has
        # nothing to do with whether the activity log was collected, and the whole point of
        # carrying it is to tell a measured absence on a HOLDER (evidence for 176) from the
        # same absence on an account that holds no Power BI at all (evidence for nothing).
        #
        # Single source of truth is Helpers' Test-SkuGrantsPowerBiPro, the same three-state
        # helper 177 accuses on -- so the CSV column and the accusing scenario can never
        # disagree about what a spelling means.
        #
        # THE FOLD, and the order is the contract: any 'Yes' wins (one Pro-bearing licence
        # entitles the account no matter what else it holds), otherwise any 'Unknown' wins
        # ('No' is a determination and an uncatalogued paid SKU has determined nothing --
        # the 274 rule), otherwise the seed. An account with an empty SkuList never enters
        # the loop at all, so the seed IS its answer -- which is why the seed below has to
        # tell 'read, and holds nothing' from 'never read'.
        #
        # -SkuList is threaded through because PBI_PREMIUM_PER_USER_ADDON is the step-up
        # add-on -- it grants nothing alone and answers 'Yes' only in the company of a real
        # Pro-bearing licence on the SAME account, which the helper cannot see otherwise.
        #
        # The `$_pbiEntUnknown = $false` on the Yes arm is LOAD-BEARING despite the break
        # beside it: the post-loop line below would otherwise overwrite a Yes reached AFTER
        # an Unknown (an uncatalogued SKU listed before the Pro licence) straight back to
        # Unknown. Pinned by the 'YesBeatsUnk' fixture, which holds them in that order.
        #
        # The second arm tests `-ne 'No'`, NOT `-eq 'Unknown'`, and the asymmetry is the
        # repo's own rule rather than a style choice: 'No' is the value that makes both
        # dashboards HIDE evidence, so it is the one answer that must be stated explicitly.
        # Any verdict the helper's documented three states do not cover therefore lands on
        # Unknown -- the harmless side -- instead of being read as a determination nobody
        # made. Unreachable today (every return in Test-SkuGrantsPowerBiPro is one of the
        # three literals), which is exactly why the fold must not depend on that holding.
        #
        # THE SEED distinguishes two states that are NOT the same fact.
        # Build-UserContext's '[NOT IN DIRECTORY]' stamp fires when the UPN is absent from
        # UserLicenseMap, and the sentinel strip that builds SkuList removes BOTH that
        # sentinel and '[UNLICENSED]' -- so an account whose licences were NEVER READ
        # arrives here with an empty SkuList, byte-identical to a genuinely unlicensed one.
        # Seeding 'No' for both shipped the one HIDING value on a stack nobody read.
        #
        # The map itself is the discriminator, because '[UNLICENSED]' is what the two
        # UserLicenseMap writers in Get-TenantSkuInventory actually STORE, while
        # '[NOT IN DIRECTORY]' appears nowhere in that module at all: key PRESENT means the
        # account's stack was read, and an empty paid stack is then a determined absence of
        # entitlement ('No'); key ABSENT means nobody read it, which is 'Unknown'. A null
        # or missing map reads as "read nothing" -- the same safe side -- guarded in the
        # same shape the shared-mailbox SMTP lookup below uses on LkpMailboxPrimarySmtp
        # (named rather than numbered: this block's own insertion moved that line once).
        $_pbiLicMap = $null
        if ($null -ne $SkuInventoryData) { $_pbiLicMap = $SkuInventoryData.UserLicenseMap }
        $_pbiStackRead = ($null -ne $_pbiLicMap -and $_pbiLicMap.ContainsKey($upn))
        $_pbiEnt = if ($_pbiStackRead) { 'No' } else { 'Unknown' }
        $_pbiEntUnknown = $false
        $_pbiHeld = @($ctx.SkuList | Where-Object { -not [string]::IsNullOrWhiteSpace("$_") })
        foreach ($_pbiSku in $_pbiHeld) {
            $_pbiVerdict = Test-SkuGrantsPowerBiPro -Sku $_pbiSku -SkuData $TenantContext.SkuData -SkuList $_pbiHeld
            if ($_pbiVerdict -eq 'Yes') { $_pbiEnt = 'Yes'; $_pbiEntUnknown = $false; break }
            if ($_pbiVerdict -ne 'No')  { $_pbiEntUnknown = $true }
        }
        if ($_pbiEntUnknown) { $_pbiEnt = 'Unknown' }
        $ctx.PbiEntitlement = $_pbiEnt

        # Shared mailbox domain validation for MDO
        if ($ctx.IsSharedMailbox -and $ctx.MdoCoverageNonBuiltIn -and $ExoData.MdoPolicyDomains) {
            $userPrimarySmtp = if ($SkuInventoryData.LkpMailboxPrimarySmtp -and $SkuInventoryData.LkpMailboxPrimarySmtp.ContainsKey($upn)) { $SkuInventoryData.LkpMailboxPrimarySmtp[$upn] } else { $upn }
            $userSmtpDomain = ($userPrimarySmtp -split '@')[-1]
            if ($ExoData.MdoPolicyDomains.Count -gt 0) {
                $ctx.MdoSharedDomainOk = $ExoData.MdoPolicyDomains.Contains($userSmtpDomain)
            } else {
                $ctx.MdoSharedDomainOk = -not ($userSmtpDomain -like '*.onmicrosoft.com')
            }
            $upnDomain = ($upn -split '@')[-1]
            if ($upnDomain -ne $userSmtpDomain) {
                $ctx.MdoUpnNote = " Note: This mailbox's sign-in name uses the $upnDomain domain, but its primary email address (@$userSmtpDomain) is covered by MDO policies."
            }
        }

        # -- EX-15 / EX-01 tenant-row counters --
        # ONE EffectiveSkuSet walk feeds BOTH rows: the SharePoint/OneDrive access half
        # (EX-15) and the "does this account already hold its own MDO entitlement" half
        # (EX-01). Computed OUTSIDE the IsLicensed gate so both readings are defined for
        # every user -- an unlicensed shared mailbox correctly reads "no MDO entitlement".
        # EffectiveSkuSet is disabled-service-plan-aware. For EX-15 that means a disabled
        # SharePoint plan correctly does not count as access; the SAME filter means an E3
        # seat whose ATP_ENTERPRISE plan is switched OFF reads as "no MDO entitlement" on
        # BOTH counters. That is intended, not a gap: the user is not receiving the
        # protection the licensing term is about, so the entitlement question is live.
        $_exHasSpo = $false; $_exHasMdo = $false
        if ($null -ne $ctx.EffectiveSkuSet) {
            foreach ($_exT in $exSpoTokens) { if ($ctx.EffectiveSkuSet.Contains($_exT)) { $_exHasSpo = $true; break } }
            foreach ($_exT in $exMdoTokens) { if ($ctx.EffectiveSkuSet.Contains($_exT)) { $_exHasMdo = $true; break } }
        }
        # EX-15 design choice (expert follow-up F9): ACCESS entitlement, not activity, is
        # the contractual trigger -- while the tenant-wide Safe Attachments SPO/OneDrive/
        # Teams toggle is on, every user who CAN access SharePoint/OneDrive must hold MDO,
        # so activity data must never shrink this count.
        # Guests are excluded per expert follow-up F3 ("B2B guest mailboxes do not require
        # MDO licensing"), matching 110-ComplianceGaps' own `-not $ctx.IsGuest` term on its
        # MDO gap -- and licensed guests are a real population (125-GuestReview).
        if ($ctx.IsLicensed -and -not $ctx.IsGuest -and $_exHasSpo -and -not $_exHasMdo) { $exSpoNoMdoCount++ }
        # EX-01 (expert ruling F2): the MDO licensing scenarios are ADDITIVE, not
        # alternative -- a shared mailbox in MDO scope is an independent beneficiary, and
        # fully MDO-licensed DELEGATES do NOT discount it. That ruling is about OTHER
        # accounts' licences. A mailbox holding its OWN MDO-bearing licence is precisely
        # the compliant configuration F2 prescribes, so it must NOT be counted as still
        # needing one -- counting it made the notice tell the customer to fix what they
        # had already done (11 standalone ATP_ENTERPRISE shared mailboxes on the reference
        # tenant). Hence the `-not $_exHasMdo` term: delegate licensing never discounts,
        # the mailbox's own entitlement does.
        # MdoSharedDomainOk is the codebase's own shared-mailbox scope qualifier, computed
        # ~20 lines above and required by EVERY other consumer of this same question
        # (010:335, 010:401, 020:95, 020:149, 110:136). Without it the tenant row could
        # assert N mailboxes in MDO scope while ZERO per-user cards agree -- e.g. a mailbox
        # whose primary SMTP domain sits outside ExoData.MdoPolicyDomains.
        # EX-02 (known limitation): external-vs-internal mail flow is unmeasurable from
        # usage reports, so the scoped count is the honest upper bound -- internal-only
        # shared mailboxes are exempt per the expert ruling but indistinguishable here
        # (conservative direction).
        if ($ctx.IsSharedMailbox -and $ctx.MdoCoverageNonBuiltIn -and $ctx.MdoSharedDomainOk -and -not $_exHasMdo) { $exMdoScopedSharedCount++ }

        # Evaluate scenarios
        if ($reviewRun -and !$reviewRun.Invalid) {
            $reviewTrace=[Collections.Generic.List[object]]::new()
            if ($presentationEvidence) { $presentationEvidence.ReviewLayout=@{Owners=@{}} }
            $status='Failed'
            $recommendations = Invoke-Scenarios -Scenarios $LoadedScenarios -Context $ctx -TenantContext $TenantContext -ReviewTrace $reviewTrace
        } else {
            $recommendations = Invoke-Scenarios -Scenarios $LoadedScenarios -Context $ctx -TenantContext $TenantContext
        }
        $primaryCategory = Get-PrimaryCategory -Results $recommendations

        # PR C (C3): ONE increment per user (a user carries at most one 176 card; the flag
        # guards the count regardless), every read property-guarded -- a rec whose Metadata is
        # not a hashtable, or lacks either key, counts for nothing. -ge 0 means the log was
        # collected; on an uncollected run the sentinel stays -1 and no rec can move it.
        if ($_pbiCapacityCandidates -ge 0) {
            $_pbiUserIsCandidate = $false
            foreach ($_pbiRec in @($recommendations)) {
                if ($null -eq $_pbiRec -or "$($_pbiRec.Tag)" -ne 'PBI_VIEWER_BLOCKED') { continue }
                $_pbiMeta = $_pbiRec.Metadata
                if (-not ($_pbiMeta -is [hashtable])) { continue }
                if (-not $_pbiMeta.ContainsKey('PbiBlockerCode') -or -not $_pbiMeta.ContainsKey('PbiLogComplete')) { continue }
                # DatasetNotOnCapacity joins NotOnCapacity: a report on qualifying capacity whose
                # data model sits on shared capacity is the same content-placement trade (moving
                # the model frees the seat). It can only occur on a tenant that OWNS qualifying
                # capacity, so it feeds the state-1 wording, never the F64 break-even. The
                # resolver's DatasetTrial / DatasetInactiveCapacity codes stay OUT, exactly as
                # the workspace-level Trial / InactiveCapacity do: neither is content on shared
                # capacity, and neither is freed by moving content. A viewer who also uses Premium Per
                # User content (PbiPpuCovered) keeps the paid seat wherever that content moves.
                if ($_pbiMeta['PbiPpuCovered'] -eq $true) { continue }
                if ("$($_pbiMeta['PbiBlockerCode'])" -in @('NotOnCapacity', 'DatasetNotOnCapacity') -and $_pbiMeta['PbiLogComplete'] -eq $true) {
                    $_pbiUserIsCandidate = $true
                }
            }
            if ($_pbiUserIsCandidate) { $_pbiCapacityCandidates++ }
        }

        # Build output row
        $row = Build-UserRow -Context $ctx -Recommendations $recommendations `
            -PrimaryCategory $primaryCategory -SkuInventoryData $SkuInventoryData -ReportPeriod $ReportPeriod `
            -ComplianceData $TenantContext.ComplianceData
        if ($AssessmentTextMode -eq 'Reviewed') {
            # Presentation must never enter the per-account failure path below.
            try {
                $status = Add-LoaAssessmentPresentation -Evidence $presentationEvidence -Context $ctx -Recommendations $recommendations -Row $row -ReportPeriod $ReportPeriod
                $presentationCounts[$status]++
            } catch { $presentationCounts.Failed++ }
        }
        $userRows.Add($row)
        if ($EntraData.MembershipGaps.Pim -or $EntraData.MembershipGaps.PimSchedule) {
            foreach ($card in $recommendations) {
                if ($card.Tag -eq 'ENTRA_P2_DOWNGRADE' -and $card.Savings -gt 0 -and $card.Confidence -eq 'Review') {
                    [void]$_pricedPimAccounts.Add($upn)
                }
            }
        }

        if ($recommendations.Count -gt 0) { $recCount += $recommendations.Count }
    } catch {
        if ($stampingCa) { throw }
        $userFailCount++
        Write-Log "Per-user analysis failed for '$upn' (skipped): $($_.Exception.Message)" -Level WARN -ErrorRecord $_
        continue
    }

    # Only the current receipt's trace can carry a private dependency. A failed
    # diagnostic leaves the original review and all audit outputs untouched.
    if ($caLinkIndex -and $caDiagnosticIssues.Count -and $recommendations.Count) {
        try {
            if ($reviewRun -and !$reviewRun.Invalid) {
                $caInput=Get-LoaCaDiagnosticReviewInput -Index $caLinkIndex -Account $upn -Recommendations $recommendations -ReviewTrace $reviewTrace
                foreach ($bound in $caInput.Proven) {
                    $source=$reviewTrace[$bound.Occurrence-1]
                    $source.CaAccountRef=$caLinkIndex.Refs[$upn]
                    $source.CaDependency=$bound
                }
            } else {
                $null = Get-LoaCaDiagnosticReviewInput -Index $caLinkIndex -Account $upn -Recommendations $recommendations
            }
        } catch { $null = $_ }
        finally { $caInput=$null; $bound=$null; $source=$null }
    }

    # The optional record cannot turn a successful account into a skipped one.
    if ($reviewRun -and !$reviewRun.Invalid) {
        try {
            Add-LoaReviewOccurrence $reviewRun $row $recommendations $reviewTrace $status $ctx $TenantContext.AvailableData `
                -SharePointLoaded ($Reports.ReportLoadStatus.sharePointActivity -eq $true) -Layout $presentationEvidence.ReviewLayout -TrialProducts $presentationEvidence.TrialProducts
        } catch { $reviewRun.Invalid=$true; $reviewFailure="occurrence/$($_.Exception.GetType().Name)" }
    }

    # Progress indicator
    if ($userCount % 100 -eq 0) {
        Write-Host "    $userCount / $($allUPNs.Count) users processed ..." -ForegroundColor DarkGray
    }
}
} finally {
    if ($null -ne $caLinkIndex) {
        try { $caLinkIndex.Clear() } catch { $null = $_ }
        $caLinkIndex = $null
    }
}
$membershipWarning = Get-LoaMembershipWarning -Gaps $EntraData.MembershipGaps -PricedPimAccounts $_pricedPimAccounts.Count
if ($membershipWarning) { Write-Warning $membershipWarning; [void]$SkippedWarnings.Add($membershipWarning) }
if ($caDiagnosticIssues.Count -and $userRows.Count -and $OutputProfile -eq 'Standard') {
    try {
        $caNotice = Format-LoaCaConsultantNotice -Issues $caDiagnosticIssues
        if ($caNotice) { Write-Host "  $caNotice" -ForegroundColor DarkCyan }
    } catch { $null = $_ } # Optional explanation. Preserve all original warnings and failures.
}
if ($_roleEvidenceOpenCount -gt 0) {
    $_roleEvidenceMsg = "Admin role evidence incomplete - $_roleEvidenceOpenCount account(s) could not be confirmed as non-admin or as in or out of a role-based Conditional Access scope; the assessments that need that were withheld, so this run understates the optimization potential"
    Write-Log $_roleEvidenceMsg -Level WARN
    Write-Host "  WARNING: $_roleEvidenceMsg." -ForegroundColor Yellow
    [void]$SkippedWarnings.Add($_roleEvidenceMsg)
}
if ($SkippedWarnings.Count -gt 0) {
    Write-Log "Data collection completed with $($SkippedWarnings.Count) warning(s)" -Level WARN
}

if ($userFailCount -gt 0) {
    Write-Log "Per-user analysis: $userFailCount of $userCount user(s) failed and were skipped -- see WARN entries above." -Level WARN
    Write-Host "  WARNING: $userFailCount user(s) failed analysis and were skipped (details in log)." -ForegroundColor Yellow
}
# BF-046: a scenario whose Evaluate throws is caught per-scenario inside Invoke-Scenarios (the
# user keeps every OTHER scenario's findings, which is why it is not a per-user failure), but
# until now that only ever produced scattered per-user ERROR lines. On a large tenant a
# systematically broken scenario is thousands of them and no summary -- exactly the "looks
# green from the console" failure mode the $userFailCount rollup above exists to prevent.
$scenarioErrorTotal = Get-ScenarioErrorTotal
if ($scenarioErrorTotal -gt 0) {
    Write-Log "Scenario evaluation: $scenarioErrorTotal scenario evaluation(s) threw across $userCount user(s) and were skipped -- see ERROR entries above. Affected users kept their remaining findings." -Level WARN
    Write-Host "  WARNING: $scenarioErrorTotal scenario evaluation(s) failed and were skipped (details in log)." -ForegroundColor Yellow
}
# Finding 24: two counts scenario 155 keeps for the operator. Neither is a finding on its own: a licensed
# account whose OneDrive file count was not reported got no warning from the count, and a shared or resource
# mailbox was warned about its OneDrive only (its mailbox needs no license).
$workloadDataDiagnostics = Get-LoaWorkloadDataDiagnostic
Write-Log "Workload data warnings: $($workloadDataDiagnostics.OneDriveCountUnmeasured) licensed account(s) without an established OneDrive right had no OneDrive file count reported and no stored size above the warning threshold, so no OneDrive warning was written for them; $($workloadDataDiagnostics.SharedResourceOneDriveWarnings) unlicensed shared or resource mailbox account(s) were warned about OneDrive data only."
# Catastrophic-failure guard: if EVERY user threw (e.g. a renamed Build-UserContext
# param or a missing UserContext property), the per-user catch would silently swallow
# all of them and we would write an empty report. Abort loudly instead.
if ($userFailCount -gt 0 -and $userRows.Count -eq 0) {
    # A requested privacy close-out runs in the Stage 3-6 finally this throw unwinds into.
    throw "ABORT: all $userFailCount user(s) failed per-user analysis -- no output rows produced. Check the WARN log entries above for the root cause."
}

$sw.Stop()
$elapsed = $sw.Elapsed.TotalSeconds
$_skipNote = if ($userSkipCount -gt 0) { ", $userSkipCount skipped (deleted/not in inventory)" } else { "" }
if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
    Write-Verbose -Message "  $($userRows.Count) users analyzed ($recCount recommendations$_skipNote) in $([math]::Round($elapsed, 1))s"
} else {
    Write-Host "  $($userRows.Count) users analyzed ($recCount recommendations$_skipNote) in $([math]::Round($elapsed, 1))s" -ForegroundColor Green
}
Write-Log "[9/12] Per-user analysis complete: $($userRows.Count) users, $recCount recommendations$_skipNote, $([math]::Round($elapsed, 1))s"

# ==============================================================================
# STAGE 5: OUTPUT GENERATION
# ==============================================================================
Write-Host "`n[10/12] Generating output files ..." -ForegroundColor Cyan

# Sort rows to match monolith output order: findings first (by category then UPN), then No Findings/Unlicensed
# Pre-compute sort key to avoid scriptblock invocation in O(N log N) comparisons (#12 perf fix)
foreach ($row in $userRows) {
    $row | Add-Member -NotePropertyName '_SortKey' -NotePropertyValue $(
        if ($row.'Assessment Category' -in @('No Findings','Unlicensed')) {1} else {0}
    ) -Force
}
$sortedRows = @($userRows | Sort-Object '_SortKey', 'Assessment Category', 'User Principal Name')
foreach ($row in $sortedRows) { $row.PSObject.Properties.Remove('_SortKey') }
$userRows = [System.Collections.Generic.List[PSCustomObject]]::new([PSCustomObject[]]$sortedRows)
if ($AssessmentTextMode -eq 'Reviewed') {
    Write-Log ("Assessment text: " + (($presentationCounts.GetEnumerator() | Sort-Object Key | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join ', '))
    # Export-LicenseOptimizationCsv derives its columns from the first sorted row.
    foreach ($item in $userRows) {
        if (-not $item.PSObject.Properties['Assessment Summary'] -or -not $item.PSObject.Properties['Assessment Details']) {
            foreach ($original in $userRows) {
                $original.PSObject.Properties.Remove('Assessment Summary')
                $original.PSObject.Properties.Remove('Assessment Details')
            }
            $AssessmentTextMode = 'Legacy'
            Write-Log 'Incomplete assessment display columns. Using the original report format for this run.' -Level WARN
            break
        }
    }
}

# 5a. Per-user CSV
$mainCsvPath = Export-LicenseOptimizationCsv -Rows $userRows -OutputFolder $OutputFolder -Timestamp $ts

# 5b. SKU Inventory CSV
if ($SkuInventoryData.SubscribedSkus) {
    Export-SkuInventoryCsv -SubscribedSkus $SkuInventoryData.SubscribedSkus `
        -SkuInventoryData $SkuInventoryData -OutputFolder $OutputFolder -Timestamp $ts | Where-Object { $OutputProfile -eq 'Standard' }
}

# 5c. License Groups CSV
if ($SkuInventoryData.GroupLicenseInventory -and $SkuInventoryData.GroupLicenseInventory.Count -gt 0) {
    Export-LicenseGroupsCsv -GroupInventory @($SkuInventoryData.GroupLicenseInventory) `
        -OutputFolder $OutputFolder -Timestamp $ts | Where-Object { $OutputProfile -eq 'Standard' }
}

# 5d. Service Plan Detail CSV
Export-ServicePlanDetailCsv -SkuInventoryData $SkuInventoryData -OutputFolder $OutputFolder -Timestamp $ts | Where-Object { $OutputProfile -eq 'Standard' }

# 5d-bis. Copilot Adoption Trend CSV (tenant-level, only written when the trend
# collection succeeded and returned at least one day of data)
Export-CopilotTrendCsv -TrendRows @($Reports.copilotTrend) -OutputFolder $OutputFolder -Timestamp $ts | Where-Object { $OutputProfile -eq 'Standard' }

# 5e. Executive Summary CSV
Write-Host "`n[11/12] Generating executive summary ..." -ForegroundColor Cyan
# EX-01: UNASSIGNED MDO entitlements in the tenant -- the only supply figure comparable to
# the shortfall count above. Prepaid TOTALS are not: the reference tenant holds 299
# MDO-bearing seats of which just 8 are free, so quoting the total beside a shortfall count
# reads "comfortably compliant" on a tenant that is short. Uses this module's own
# unassigned-seat idiom (SummaryEngine.psm1's unassigned-license loops, the DR-007 rule): Enabled +
# Warning - Consumed, floored at 0 per subscription (a negative must never net away another
# subscription's genuinely free seats), skipping any subscription whose CapabilityStatus is
# present and not 'Enabled' -- a suspended/locked-out/expired subscription's seats cannot be
# assigned. The property guard (`-and` on presence) keeps a trimmed fixture back-compatible.
# MDO-bearing = the partnumber held OR canonical (the PR #146 rule: alias-resolve before ANY
# membership test) IS a standalone MDO SKU, or its suiteIncludes row carries an MDO token.
# Computed here because SkuData lives in the orchestrator; SummaryEngine stays dumb and
# receives the [int] only. $exMdoTokens is the SAME variable the per-user counter uses --
# one list, one concept, one file (MEDIUM-6).
# KNOWN RESIDUAL (recorded, not fixed): the figure counts every free seat that CARRIES
# Defender, which includes free seats inside user suites (the reference tenant's 8 = 6
# Business Premium + 1 standalone MDO P1 + 1 MDO P2). Assigning a Business Premium seat to
# a shared mailbox would satisfy the licensing term but is a poor remedy (025-NonHumanPremium
# would then flag it), so the practical standalone supply is smaller than the figure. The row
# says only what this counts -- seats that carry the entitlement -- and never claims they are
# all a sensible fit; splitting standalone from suite seats is a wording decision for the owner.
[int]$exMdoUnassignedUnits = 0
foreach ($_exSku in @($SkuInventoryData.SubscribedSkus)) {
    if (-not $_exSku -or -not $_exSku.SkuPartNumber) { continue }
    if ($_exSku.CapabilityStatus -and $_exSku.CapabilityStatus -ne 'Enabled') { continue }
    $_exHeld  = $_exSku.SkuPartNumber
    $_exCanon = Resolve-SkuCanonicalBase -Sku $_exHeld -SkuData $SkuData
    $_exBearing = ($_exHeld -in $exMdoTokens -or $_exCanon -in $exMdoTokens)
    if (-not $_exBearing) {
        foreach ($_exRowKey in @($_exHeld, $_exCanon)) {
            if ($SkuData.SuiteIncludes.ContainsKey($_exRowKey)) {
                foreach ($_exTok in $exMdoTokens) {
                    if ($SkuData.SuiteIncludes[$_exRowKey] -contains $_exTok) { $_exBearing = $true; break }
                }
            }
            if ($_exBearing) { break }
        }
    }
    if ($_exBearing) {
        $_exFree = [int]$_exSku.PrepaidUnits.Enabled + [int]$_exSku.PrepaidUnits.Warning - [int]$_exSku.ConsumedUnits
        if ($_exFree -gt 0) { $exMdoUnassignedUnits += $_exFree }
    }
}
# EX-Purview: -1 means the collection did not run or failed, which suppresses that
# workload's clause on BOTH summary surfaces. A failed fetch must never render as a
# confirmed zero. ComplianceCollection's $emptyResult sets all three *Loaded flags
# $false on every early-return path (-SkipCompliance, no connection, failed IPPS),
# so a -SkipCompliance run correctly emits nothing.
$_pvDlp       = if ($ComplianceData.DlpPoliciesLoaded)       { [int]$ComplianceData.DlpPolicyCount }       else { -1 }
$_pvLabels    = if ($ComplianceData.SensitivityLabelsLoaded) { [int]$ComplianceData.SensitivityLabelCount } else { -1 }
$_pvRetention = if ($ComplianceData.RetentionPoliciesLoaded) { [int]$ComplianceData.RetentionPolicyCount }  else { -1 }
# A4 / Q2 -- guest accounts that acted on shared-capacity Power BI content. 177 excludes
# guests from its per-user card (a guest's Power BI Pro can be assigned by their HOME tenant,
# invisible here), so the population reaches the customer as one count-only tenant row.
# Computed HERE and passed in: the count needs the activity profile AND the workspace map,
# neither of which Build-ExecutiveSummary receives, and the $_guestUpns set above is already
# the file's single source for "who is a guest" (LkpUserObj UserType).
# -1 means NOT MEASURED and suppresses the row -- distinct from a measured 0.
$_pbiGuestConsumers = -1
if ($TenantContext.PbiActivityLoaded -and $TenantContext.PbiActivityProfile) {
    $_pbiGuestConsumers = 0
    $_pbiGuestMap = if ($TenantContext.PbiWorkspaceMap) { $TenantContext.PbiWorkspaceMap } else { @{} }
    foreach ($_pbiGuestUpn in $_guestUpns) {
        if (-not $TenantContext.PbiActivityProfile.ContainsKey($_pbiGuestUpn)) { continue }
        # The SAME rule 177 applies, through the SAME collector helper -- never a second copy
        # of the shared/free/unresolved test, which is exactly the drift the helper exists to
        # prevent (a tenant row and a per-user card disagreeing about the same population).
        $_pbiGuestFacts = Get-PbiSharedConsumptionFacts -UserProfile $TenantContext.PbiActivityProfile[$_pbiGuestUpn] -WorkspaceMap $_pbiGuestMap
        if ([int]$_pbiGuestFacts.SharedWorkspaceCount -gt 0) { $_pbiGuestConsumers++ }
    }
}
# PR 3 (audit-log Copilot intensity): the Purview audit log's copilot family reaches BOTH summary generators below as ONE tenant-wide state, read ONCE here
# the way the Purview and Power BI counts above travel: Unread (nothing audit-driven is written: no state row, no bucket row, no .txt line), Observed (with
# its reason) or Measured (with its window). Helpers' Get-AuditLogCopilotSummaryState is the one reader; both generators default to Unread, so a call that
# omits the three parameters writes no audit rows or lines: they are written only outside the Unread state, and the Unread state adds nothing.
$_cpAudit = Get-AuditLogCopilotSummaryState -Tenant $TenantContext
$summaryRows = Build-ExecutiveSummary -UserRows $userRows -SkuInventoryData $SkuInventoryData `
    -SubscribedSkus @($SkuInventoryData.SubscribedSkus) -TenantDisplayName $tenantDisplayName `
    -InactiveSignInDays $InactiveSignInDays `
    -AtpSpoTeamsOdbEnabled ($TenantContext.AtpSpoTeamsOdbEnabled -eq $true) `
    -AtpPolicyLoaded ($TenantContext.AtpPolicyLoaded -eq $true) `
    -SpoAccessNoMdoCount $exSpoNoMdoCount `
    -MdoScopedSharedCount $exMdoScopedSharedCount `
    -MdoUnassignedUnits $exMdoUnassignedUnits `
    -PurviewDlpCount $_pvDlp -PurviewLabelCount $_pvLabels -PurviewRetentionCount $_pvRetention `
    -PbiGuestConsumerCount $_pbiGuestConsumers `
    -CopilotAuditState $_cpAudit.State -CopilotAuditReason $_cpAudit.Reason -CopilotAuditWindow $_cpAudit.Window `
    -PbiCapacityCandidateCount $_pbiCapacityCandidates -PbiQualifyingCapacityState $_pbiCapacityState
Export-ExecutiveSummaryCsv -SummaryRows $summaryRows -OutputFolder $OutputFolder -Timestamp $ts | Where-Object { $OutputProfile -eq 'Standard' }

# 5f. Optimization Summary Text (narrative for Assessment Doc)
Export-OptimizationSummaryText -UserRows $userRows -SummaryRows $summaryRows `
    -OutputFolder $OutputFolder -TenantDisplayName $tenantDisplayName `
    -ReportPeriod $ReportPeriod -InactiveSignInDays $InactiveSignInDays -Timestamp $ts `
    -SkuInventoryData $SkuInventoryData -SubscribedSkus @($SkuInventoryData.SubscribedSkus) `
    -SkippedWarnings $SkippedWarnings -AuditLogOutcome $AuditLogOutcome `
    -AtpSpoTeamsOdbEnabled ($TenantContext.AtpSpoTeamsOdbEnabled -eq $true) `
    -AtpPolicyLoaded ($TenantContext.AtpPolicyLoaded -eq $true) `
    -SpoAccessNoMdoCount $exSpoNoMdoCount `
    -MdoScopedSharedCount $exMdoScopedSharedCount `
    -MdoUnassignedUnits $exMdoUnassignedUnits `
    -PurviewDlpCount $_pvDlp -PurviewLabelCount $_pvLabels -PurviewRetentionCount $_pvRetention `
    -PbiGuestConsumerCount $_pbiGuestConsumers `
    -CopilotAuditState $_cpAudit.State -CopilotAuditReason $_cpAudit.Reason -CopilotAuditWindow $_cpAudit.Window `
    -PbiCapacityCandidateCount $_pbiCapacityCandidates -PbiQualifyingCapacityState $_pbiCapacityState

# ==============================================================================
# 5g. Delta Report (if prior report specified)
if ($PriorReportPath) {
    Export-DeltaReport -PriorReportPath $PriorReportPath -CurrentRows $userRows `
        -OutputFolder $OutputFolder -Timestamp $ts | Where-Object { $OutputProfile -eq 'Standard' }
}

# STAGE 6: POST-PROCESSORS (optional)
# ==============================================================================
if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
    Write-Host "`n[12/12] Creating customer reports ..." -ForegroundColor Cyan
} else {
    Write-Host "`n[12/12] Post-processing ..." -ForegroundColor Cyan
}

# Report failures are collected before the privacy close-out and disconnect.
$publicationErrors = [System.Collections.Generic.List[string]]::new()
try {
$standardWordErrors = [System.Collections.Generic.List[string]]::new()
# XLSX workbook
$_skuCsvPath   = Join-Path $OutputFolder "M365_SkuInventory_$ts.csv"
$_groupCsvPath = Join-Path $OutputFolder "M365_LicenseGroups_$ts.csv"
$_planCsvPath  = Join-Path $OutputFolder "M365_ServicePlanDetail_$ts.csv"
if (-not (Test-Path $_skuCsvPath))   { $_skuCsvPath   = $null }
if (-not (Test-Path $_groupCsvPath)) { $_groupCsvPath = $null }
if (-not (Test-Path $_planCsvPath))  { $_planCsvPath  = $null }
# Prepare one financial and remediation view from the completed audit. Detection
# and savings are finished at this point. Renderers only receive the resulting view.
if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
    Import-LoaMemoryModule 'modules/RemediationEngine.psm1'
    Import-LoaMemoryModule 'modules/RemediationText.psm1'
    Import-LoaMemoryModule 'modules/TagDisplay.psm1'
    Import-LoaMemoryModule 'modules/ReportSnapshot.psm1'
} else {
    Import-Module "$PSScriptRoot\modules\RemediationEngine.psm1" -DisableNameChecking
    Import-Module "$PSScriptRoot\modules\RemediationText.psm1" -DisableNameChecking
    Import-Module "$PSScriptRoot\modules\TagDisplay.psm1" -DisableNameChecking
    Import-Module "$PSScriptRoot\modules\ReportSnapshot.psm1" -DisableNameChecking
}
$_reportView=New-LoaLiveSnapshot $PSScriptRoot $ts $ReportPeriod $mainCsvPath $_skuCsvPath $summaryRows $SkuData ($AssessmentTextMode -eq 'Reviewed')
$_reportView.Public.WordStyle=$WordStyle
$_reportArgs=@{ReportSnapshot=$_reportView}
if ($_reportView.Public.Notes.Count) {
    $presentationRows=foreach ($note in $_reportView.Public.Notes) {
        [pscustomobject]@{Tier='Disclosure';Category=$note.Notice;Users=$note.Available;'Annual Amount (EUR)'='';'Pct of Spend'=''}
    }
    Export-ExecutiveSummaryCsv -SummaryRows (@($summaryRows)+@($presentationRows)) -OutputFolder $OutputFolder -Timestamp $ts | Out-Null
    Add-Content -LiteralPath (Join-Path $OutputFolder "M365_OptimizationSummary_$ts.txt") -Value @('',$_reportView.Public.Heading,$_reportView.Public.Notes.Notice) -Encoding utf8
}
Export-LicenseOptimizationXlsx `
    -UserRows              $userRows `
    -SummaryRows           $summaryRows `
    -SkuInventoryCsvPath   $_skuCsvPath `
    -GroupLicensingCsvPath $_groupCsvPath `
    -ServicePlanCsvPath    $_planCsvPath `
    -OutputFolder          $OutputFolder `
    -Timestamp             $ts | Out-Null
# End XLSX workbook.

if ($OutputProfile -eq 'Secure') {
$secureOutput.ReportSnapshot=$_reportView
# Customer deliverables. Source-owned policy; only completed files are promoted.
Invoke-LoaSecureReports -Context $secureOutput -ScriptRoot $PSScriptRoot -Timestamp $ts -MainCsvPath $mainCsvPath -TenantDisplayName $tenantDisplayName -ReportPeriod $ReportPeriod -NoHeatmap:$NoHeatmap -AssessmentTextMode $AssessmentTextMode
# Secure publishes into a new directory for this run only. The validated
# workbook may still carry the renderer's clock. Never search another run.
if (!$secureOutput.Errors.Count -and $secureOutput.ReportSnapshot.Facts.Run) {
    $books=@(Get-ChildItem -LiteralPath $deliverablesFolder -File -Force -Filter 'M365_LicenseAssessment_*.xlsx' -ErrorAction Stop)
    if ($books.Count -ne 1 -or $books[0].LinkType -or !$books[0].Length -or
        $books[0].Name -cnotmatch '^M365_LicenseAssessment_\d{8}_\d{6}\.xlsx$') {
        throw 'Missing, invalid or ambiguous customer workbook for this audit.'
    }
    $leaf="M365_LicenseAssessment_$ts.xlsx"
    if ($books[0].Name -cne $leaf) {
        [IO.File]::Move($books[0].FullName,(Join-Path $deliverablesFolder $leaf))
    }
}
# End customer deliverables.
} else {
# Publish customer deliverables only after a read-back check. Source CSVs
# remain in their normal location and keep their original run identities.
$_finalFolder=$OutputFolder
$_originalCsv=$mainCsvPath
$failedReports=[Collections.Generic.List[string]]::new()
$OutputFolder=(New-Item -ItemType Directory -Path (Join-Path $_finalFolder ('.reports-'+[guid]::NewGuid().ToString('N')))).FullName
try {
    foreach ($kind in 'LicenseOptimization','SkuInventory','LicenseGroups','ServicePlanDetail','ExecutiveSummary','CopilotTrend','OptimizationSummary') {
        $ext=if ($kind -eq 'OptimizationSummary') {'txt'} else {'csv'}
        $src=Join-Path $_finalFolder "M365_$($kind)_$ts.$ext"
        if (Test-Path -LiteralPath $src) { Copy-Item -LiteralPath $src -Destination $OutputFolder }
    }
    $mainCsvPath=Join-Path $OutputFolder "M365_LicenseOptimization_$ts.csv"
    $detailFile=Join-Path $_finalFolder "M365_LicenseOptimization_$ts.xlsx"
    if (Test-Path -LiteralPath $detailFile) { Copy-Item -LiteralPath $detailFile -Destination $OutputFolder }
# Heatmap HTML
if (-not $NoHeatmap) {
    $heatmapScript = Join-Path $PSScriptRoot "postprocess\M365-Heatmap.ps1"
    if (Test-Path $heatmapScript) {
        Write-Host "  Generating heatmap dashboard ..." -ForegroundColor DarkGreen
        try {
            # Every post-processor below is handed THIS run's files: a shared output folder holds other runs too.
            $_heatmapArgs = @{ OutputFolder = $OutputFolder; ReportCsv = $mainCsvPath; ReportPeriod = $ReportPeriod }
            $_summaryCsvPath = Join-Path $OutputFolder "M365_ExecutiveSummary_$ts.csv"
            if (Test-Path -LiteralPath $_summaryCsvPath -PathType Leaf) { $_heatmapArgs.SummaryCsv = $_summaryCsvPath }
            & $heatmapScript @_heatmapArgs @_reportArgs
            Write-Log "Heatmap generated successfully"
        } catch {
            $failedReports.Add('OptimizationHeatmap')
        Write-Log "Heatmap generation failed" -Level WARN -ErrorRecord $_
            Write-Warning "  Heatmap generation failed: $($_.Exception.Message)"
        }
    }
}

# Customer-facing XLSX (post-processed copy)
$summaryXlsScript = Join-Path $PSScriptRoot "postprocess\M365-SummaryXLS.ps1"
if (!(Test-Path -LiteralPath $detailFile -PathType Leaf)) {
    $failedReports.Add('LicenseAssessment')
    Write-Warning 'Customer workbook skipped because the detailed workbook is unavailable.'
} elseif (Test-Path $summaryXlsScript) {
    Write-Host "  Generating customer-facing XLSX ..." -ForegroundColor DarkGreen
    try {
        & $summaryXlsScript -OutputFolder $OutputFolder -SourceXlsx (Join-Path $OutputFolder "M365_LicenseOptimization_$ts.xlsx") @_reportArgs
        Write-Log "Customer-facing XLSX generated successfully"
    } catch {
        $failedReports.Add('LicenseAssessment')
        Write-Log "Customer-facing XLSX generation failed" -Level WARN -ErrorRecord $_
        Write-Warning "  Customer-facing XLSX failed: $($_.Exception.Message)"
    }
}

# Assessment Word document
$assessmentDocScript = Join-Path $PSScriptRoot "postprocess\M365-AssessmentDoc.ps1"
if (Test-Path $assessmentDocScript) {
    Write-Host "  Generating assessment Word document ..." -ForegroundColor DarkGreen
    try {
        & $assessmentDocScript -OutputFolder $OutputFolder -CustomerName $tenantDisplayName -SummaryFile (Join-Path $OutputFolder "M365_OptimizationSummary_$ts.txt") @_reportArgs
        Write-Log "Assessment document generated successfully"
    } catch {
        $failedReports.Add('AssessmentReport')
        Write-Log "Assessment document generation failed" -Level WARN -ErrorRecord $_
        Write-Warning "  Assessment document failed: $($_.Exception.Message)"
        $standardWordErrors.Add("Assessment Word report: $($_.Exception.Message)")
    }
}

# Remediation plan dashboard (standalone deliverable -- spec 2026-06-12)
$remediationScript = Join-Path $PSScriptRoot "postprocess\M365-RemediationPlan.ps1"
if (Test-Path $remediationScript) {
    Write-Host "  Generating remediation plan dashboard ..." -ForegroundColor DarkGreen
    try {
        & $remediationScript -OutputFolder $OutputFolder -ReportCsv $mainCsvPath -TenantName $tenantDisplayName -AssessmentTextMode $AssessmentTextMode @_reportArgs
        Write-Log "Remediation plan dashboard generated successfully"
    } catch {
        $failedReports.Add('RemediationPlan')
        Write-Log "Remediation plan generation failed" -Level WARN -ErrorRecord $_
        Write-Warning "  Remediation plan generation failed: $($_.Exception.Message)"
    }
}

# Remediation proposal document (standalone deliverable -- spec 2026-06-12)
$remediationDocScript = Join-Path $PSScriptRoot "postprocess\M365-RemediationDoc.ps1"
if (Test-Path $remediationDocScript) {
    Write-Host "  Generating remediation proposal document ..." -ForegroundColor DarkGreen
    try {
        & $remediationDocScript -OutputFolder $OutputFolder -ReportCsv $mainCsvPath -CustomerName $tenantDisplayName -AssessmentTextMode $AssessmentTextMode @_reportArgs
        Write-Log "Remediation proposal document generated successfully"
    } catch {
        $failedReports.Add('RemediationProposal')
        Write-Log "Remediation proposal generation failed" -Level WARN -ErrorRecord $_
        Write-Warning "  Remediation proposal generation failed: $($_.Exception.Message)"
        $standardWordErrors.Add("Remediation proposal Word document: $($_.Exception.Message)")
    }
}

    if (Test-Path -LiteralPath $detailFile -PathType Leaf) {
        Import-Module ImportExcel -DisableNameChecking -ErrorAction Stop
    }
    $ready=Assert-LoaReportSet -Snapshot $_reportView -Folder $OutputFolder -NoHeatmap:$NoHeatmap `
        -FailedReports $failedReports.ToArray() -StandardErrors $standardWordErrors
    if (Test-Path -LiteralPath $detailFile -PathType Leaf) {
        $detail=Open-ExcelPackage -Path $detailFile
        try { Add-LoaReportWorkbookView $detail $_reportView -Detailed; $detail.Save() } finally { $detail.Dispose() }
    }
    # Publish only the validated files from this isolated stage. Standalone
    # renderers retain their own clocks, including across midnight.
    foreach ($kind in $ready.Keys) {
        $path=$ready[$kind]
        $leaf=[IO.Path]::GetFileName($path)
        if ($kind -in 'LicenseAssessment','AssessmentReport') {
            $leaf="M365_$($kind)_$ts"+[IO.Path]::GetExtension($path)
        }
        try {
            if (Test-Path -LiteralPath (Join-Path $_finalFolder $leaf)) { throw 'Report destination already exists.' }
            Move-Item -LiteralPath $path -Destination (Join-Path $_finalFolder $leaf) -ErrorAction Stop
            Write-Host "  Published $leaf" -ForegroundColor DarkGreen
        } catch { $publicationErrors.Add("Could not publish $($leaf): $($_.Exception.Message)") }
    }
} finally {
    $staged=$OutputFolder
    $OutputFolder=$_finalFolder
    $mainCsvPath=$_originalCsv
    if ((Split-Path -Leaf $staged) -match '^\.reports-[0-9a-f]{32}$' -and
        (Split-Path -Parent $staged) -eq (Get-Item -LiteralPath $_finalFolder).FullName -and
        !(Get-Item -LiteralPath $staged).LinkType) { Remove-Item -LiteralPath $staged -Recurse -Force }
}
}

} catch {
    $reportFailure="Report validation or publication failed: $($_.Exception.Message)"
    if ($OutputProfile -eq 'Secure') { $deliverableErrors.Add($reportFailure) }
    else { $publicationErrors.Add($reportFailure) }
    Write-Log 'Customer report generation incomplete' -Level ERROR -ErrorRecord $_
}

} finally {
    # PRIVACY CLOSE-OUT (opt-in), the one place the setting is restored. It runs when Stages 3-6 finished and
    # when anything in them threw, before the session is disconnected, and whether or not THIS run made the
    # names visible (an earlier run of the engagement may have). Without the switch nothing is written.
    # A run that itself asked to make them visible says so, and then no first read excuses the change.
    # Nothing here may throw, so an aborted run keeps its own error; a killed process still skips it.
    if ($RestorePrivacySetting) {
        try {
            # The last item is the function's Boolean (a stray pipeline item before it is ignored); an empty
            # or non-true result counts as unverified, so an unknown result can never read as success.
            $privacyRestoreFailed = -not (@(Restore-LOAPrivacySetting -UnhideSentByThisRun:($ConnectionState.PrivacyUnhideSent -eq $true))[-1] -eq $true)
        } catch {
            $privacyRestoreFailed = $true
            Write-Log "Privacy close-out failed" -Level ERROR -ErrorRecord $_
        }
        if ($privacyRestoreFailed) {
            Write-Host "  Privacy close-out unverified -- check displayConcealedNames manually: M365 admin center > Settings > Org settings > Reports." -ForegroundColor Red
        }
    }
}

# ==============================================================================
# COMPLETION
# ==============================================================================
# With -RestorePrivacySetting the close-out already ran, in the finally above. Without the switch the
# setting is deliberately LEFT as it is: engagements run the LOA multiple times, and
# displayConcealedNames changes take time to propagate into Graph usage reports -- an automatic restore
# after every run made the next run's reports come back with hashed UPNs (review 2026-07 S15). When
# THIS run made the names visible, say so.
if ($ConnectionState.PrivacyChanged -and -not $RestorePrivacySetting) {
    Write-Host "`n[i] Report privacy setting (displayConcealedNames) remains LOWERED for follow-up runs." -ForegroundColor Yellow
    Write-Host "    On the engagement's final run, pass -RestorePrivacySetting to restore it (GDPR close-out)," -ForegroundColor Yellow
    Write-Host "    or restore manually: M365 admin center > Settings > Org settings > Reports." -ForegroundColor Yellow
    Write-Log "Report privacy setting left lowered (no -RestorePrivacySetting) -- restore on the engagement's final run"
}

# Best-effort session cleanup (#23, v0.7->v0.8 CLI regression: the v0.7.1 monolith
# explicitly disconnected Graph + EXO/S&C at completion; v0.8 never did, leaving the
# operator's PowerShell session connected after every run). COMPLETION-only by design
# (per D9) -- the abort paths above (empty-tenant, catastrophic-failure guards) unwind
# via throw and the process is exiting regardless, so there is no successful-run
# summary to reach cleanly for them. Swallowed by design: a disconnect failure must
# never fail an otherwise-successful run -- worst case the operator's session just
# stays open a little longer, same as every prior run before this fix existed.
Disconnect-MgGraph -ErrorAction SilentlyContinue | Out-Null
if (Get-Command Disconnect-ExchangeOnline -ErrorAction SilentlyContinue) {
    # Gated on command availability, NOT $ConnectionState.ExoConnected (cubic PR #101):
    # ComplianceCollection's Connect-IPPSSession establishes its Security & Compliance
    # session independently, so a run where the EXO connect failed but Purview connected
    # would leave the S&C session open under an ExoConnected gate. Disconnect-ExchangeOnline
    # ends BOTH session kinds of the ExchangeOnlineManagement module; when the module was
    # never loaded (-SkipEXO + -SkipCompliance) the cmdlet doesn't resolve and this block
    # is skipped entirely (a bare call would CommandNotFound-throw before -ErrorAction applies).
    Disconnect-ExchangeOnline -Confirm:$false -ErrorAction SilentlyContinue | Out-Null
}

$totalSavings = ($userRows | Measure-Object -Property 'Estimated Annual Savings (EUR)' -Sum).Sum
$licensedCount = @($userRows | Where-Object { $_.'Assigned Licenses' -ne '[UNLICENSED]' }).Count

if ($OutputProfile -eq 'Secure' -and $deliverableErrors.Count -gt 0) {
    $publishedNames=@(Get-ChildItem -LiteralPath $deliverablesFolder -File | Select-Object -ExpandProperty Name)
    if ($publishedNames.Count) {
        Write-Host "  Completed deliverables: $deliverablesFolder ($($publishedNames -join ', '))" -ForegroundColor Yellow
    } else { Write-Host '  No customer deliverables were published.' -ForegroundColor Yellow }
    Write-Host "  Working files and log: $OutputFolder" -ForegroundColor Gray
    throw ("Audit collected data, but report generation was incomplete: " + ($deliverableErrors -join '; '))
}

# Close-out gate for what must not end on the green banner: a Standard-profile Word deliverable
# whose generator failed ($standardWordErrors) and a requested privacy close-out that could not be
# verified ($privacyRestoreFailed). It sits here, after the privacy close-out and the session
# disconnect, so those two always run first, and after the Secure incomplete block, so a Secure
# run's own incomplete message wins (the close-out has already reported itself above).
$closeOutErrors = [System.Collections.Generic.List[string]]::new($standardWordErrors)
$closeOutErrors.AddRange($publicationErrors)
if ($privacyRestoreFailed) {
    $closeOutErrors.Add('Privacy close-out unverified: the report privacy setting (displayConcealedNames) could not be confirmed as true. Check it manually (M365 admin center > Settings > Org settings > Reports).')
}
if ($closeOutErrors.Count -gt 0) {
    Write-Host "`n  Assessment run INCOMPLETE" -ForegroundColor Red
    foreach ($closeOutError in $closeOutErrors) { Write-Host "  - $closeOutError" -ForegroundColor Red }
    Write-Host "  Output: $OutputFolder" -ForegroundColor Gray
    Write-Log "Run incomplete: $($closeOutErrors -join '; ')" -Level ERROR
    throw ("Audit collected data, but the run did not complete cleanly: " + ($closeOutErrors -join '; '))
}

if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
    Write-Verbose -Message "`n==========================================="
} else {
    Write-Host "`n===========================================" -ForegroundColor DarkGray
}
Write-Host "  M365 License Optimization Assessment complete" -ForegroundColor Green
# Analysis gaps (users skipped after an error, scenario evaluations that threw) were warned about in the middle of the
# run only, and this banner said "complete" in green whatever the counts were. Banner only: the same Write-Host in
# BOTH profiles (never Write-Verbose -- a gap is exactly what a Secure operator has to see), and a WARN log line below.
$analysisGapLine = Get-LoaAnalysisGapLine -UserFailCount $userFailCount -UserCount $userCount -ScenarioErrorTotal $scenarioErrorTotal
if ($analysisGapLine) {
    Write-Host "  $analysisGapLine" -ForegroundColor Yellow
}
if ($reviewRequested) {
    try {
        if (!$reviewRun -or $reviewRun.Invalid) { throw 'Capture unavailable.' }
        $captureArgs=@{}
        if ($OutputProfile -eq 'Secure') {
            # Preserve minimal replay metadata only after successful promotion.
            # Failure here must never suppress the original Secure reports.
            $reviewText=Join-Path $OutputFolder "M365_OptimizationSummary_$ts.txt"
            $date=[datetime]::ParseExact($ts,'yyyyMMdd_HHmmss',[cultureinfo]::InvariantCulture)
            @($date.ToString('yyyy-MM-dd',[cultureinfo]::InvariantCulture),"Report Period: $ReportPeriod") |
                Add-Content -LiteralPath $reviewText -Encoding utf8 -ErrorAction Stop
            $captureArgs.Deliverables=$deliverablesFolder
        }
        $reviewFolder=Complete-LoaReviewRun @captureArgs -Run $reviewRun -TenantContext $TenantContext -Root $ConsultantReviewRoot -Archive $OutputFolder `
            -Rows $userRows -Scenarios $LoadedScenarios -Attempted $userCount -Skipped $userSkipCount `
            -Inventory $SkuInventoryData -UsageReports $Reports `
            -Failed $userFailCount -ScenarioErrors $scenarioErrorTotal -DisplayMode $AssessmentTextMode -Snapshot $_reportView
        Write-Host "  Private review record: $reviewFolder"
        try {
            if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') { Import-LoaMemoryModule 'modules/ConsultantReviewWorkbook.psm1' }
            else { Import-Module "$PSScriptRoot/modules/ConsultantReviewWorkbook.psm1" -Force -DisableNameChecking -ErrorAction Stop }
            $binding=@{Folder=$reviewFolder;Archive=$OutputFolder;RunKey=$reviewRun.RunKey}
            if ($OutputProfile -eq 'Secure') { $binding.Archive=Join-Path $reviewFolder 'archive' }
            $issued=Export-LoaReviewWorkbook -Run $binding -Revision 0
            if ($issued) {
                Write-Host "  Private consultant workbook: $issued"
            } else {
                $receipt=Get-Content -LiteralPath "$reviewFolder/manifest.json" -Raw | ConvertFrom-Json -AsHashtable
                $counts=(Get-LoaReviewQuestions $receipt).Counts
                Write-Host "  No individual questions. Unresolved findings $($counts.UnsupportedFindings), collection gaps $($counts.Gaps), unlinked observations $($counts.Unlinked), excluded $($counts.Excluded)."
            }
        } catch {
            Write-Log "Private workbook unavailable ($($_.Exception.GetType().Name))." -Level WARN
            Write-Host '  Private workbook unavailable. The private record and original audit remain intact.' -ForegroundColor Yellow
        }
    } catch {
        if (!$reviewFailure) { $reviewFailure="finalize/$($_.Exception.GetType().Name)" }
        # Use fixed messages only. The underlying error may contain private data.
        $reason=switch ($_.Exception.Data['ReviewFailure']) {
            'MissingReport'  { 'A required audit file is missing.' }
            'DifferentStamp' { 'A required file was found only under a different audit timestamp.' }
            default          { 'Private review capture or validation failed.' }
        }
        Write-Log "Private review record unavailable ($reviewFailure). $reason" -Level WARN
        Write-Host "  Private review record unavailable. $reason The original audit is unchanged." -ForegroundColor Yellow
    } finally { $reviewRun=$null; $reviewTrace=$null }
}
if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
    Write-Verbose -Message "  Tenant: $tenantDisplayName"
    Write-Verbose -Message "  Users: $($userRows.Count) analyzed ($licensedCount licensed)"
    Write-Verbose -Message "  Potential savings: $([char]0x20AC)$([math]::Round($totalSavings, 2).ToString('N2'))/yr"
    Write-Host "  Reports saved to: $deliverablesFolder" -ForegroundColor Gray
    Write-Verbose -Message "  Working files: $OutputFolder"
    if ($logFile) { Write-Verbose -Message "  Log: $logFile" }
    Write-Verbose -Message "==========================================="
} else {
    Write-Host "  Tenant: $tenantDisplayName" -ForegroundColor White
    Write-Host "  Users: $($userRows.Count) analyzed ($licensedCount licensed)" -ForegroundColor White
    Write-Host "  Potential savings: $([char]0x20AC)$([math]::Round($totalSavings, 2).ToString('N2'))/yr" -ForegroundColor Yellow
    Write-Host "  Output: $OutputFolder" -ForegroundColor Gray
    if ($logFile) { Write-Host "  Log: $logFile" -ForegroundColor DarkGray }
    Write-Host "===========================================" -ForegroundColor DarkGray
}

Write-Log "==========================================="
Write-Log "Run complete: $($userRows.Count) users, $licensedCount licensed, savings=$([char]0x20AC)$([math]::Round($totalSavings, 2).ToString('N2'))"
if ($analysisGapLine) { Write-Log $analysisGapLine -Level WARN }
Write-Log "==========================================="

} finally {
    # Single restore point for every exit path -- see the try's own note above.
    & $script:_restoreProgressPreference
    if ($script:_hadLoaOutputProfile) {
        [Environment]::SetEnvironmentVariable('LOA_OUTPUT_PROFILE',$script:_priorLoaOutputProfile,'Process')
    } else {
        [Environment]::SetEnvironmentVariable('LOA_OUTPUT_PROFILE',$null,'Process')
    }
}
