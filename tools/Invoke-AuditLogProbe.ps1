#Requires -PSEdition Core
<#
.SYNOPSIS
    First-run probe of the audit-log collector: runs one small collection against a real tenant and prints counts and Microsoft's own labels.
.DESCRIPTION
    The audit-log collector (modules/AuditLogCollection.psm1) reads Power Apps, Power Automate and Copilot activity from the Microsoft Purview
    audit log through Graph. Before its figures are trusted, ONE real run settles what no document settles: the operation names Graph returns,
    where the Copilot application identity sits in a record, which application hosts appear on records without an identity, whether the status of
    a search can be read with the one permission the app registration asks for (AuditLogsQuery.Read.All), and how long the searches take. This
    tool is that run. The tenant owner runs it, and nothing in the repository runs it for him.

    WHAT IT DOES. It connects with the audit's own app registration (the same LOA-Connection.json, found the same way as for Invoke-M365LOA.ps1:
    next to the orchestrator), reads whether unified audit log ingestion is on (Exchange Online, Get-AdminAuditLogConfig), checks how a failed Graph
    call is handled (one read of a search that does not exist, described below), submits the collector's searches for the last -Days days (3 searches
    for 7 days: one per area and week, newest week first), polls and pages them back to the end or until -WaitMinutes have passed (no new request
    starts after that; a request already running can end later, the Graph SDK's own timeout being 5 minutes per call), prints the summary below and,
    last, ends the Graph and Exchange Online sessions it opened (best effort: a disconnect that fails is ignored, as in the orchestrator). It
    connects through Connect-LOA with the parameter table the orchestrator builds, except that KeepHashedUPNs is $true: Connect-LOA then never reads
    or changes the tenant's report privacy setting (displayConcealedNames), which it would otherwise lower. NoExcel is $true, AutoInstallModules is
    $false (nothing is installed) and no certificate is imported.

    THE ERROR-HANDLING CHECK. Before it submits anything the tool reads ONE audit search that cannot exist (the searches collection plus a GUID
    generated for the call) through the collector's own request wrapper, and prints one line: a verdict (a 404 is the expected one), the HTTP status,
    how many waits the collector started (a 404 should have none) and how many error records the Graph SDK wrote that the collector kept off
    the console (the SDK writes such a record, "The pipeline has been stopped.", only for a failure before the request is sent, so the expected
    404 shows 0; a line like that on the console would mean the collector missed one). Because it runs first, the submission that follows is a successful request
    after a failed one. A 403 here answers the open permission question: reading a search's status then needs more than AuditLogsQuery.Read.All.
    The check never stops the run and never changes the exit code.

    WHAT IT CALLS. First Connect-LOA's own calls: it signs in with the app registration's certificate, reads the tenant's organization record
    (GET /organization, twice: the display name, then the initial domain Exchange Online needs) and connects to Exchange Online. After that only
    the collector's own Graph requests: one GET of a search that does not exist (the error-handling check above; nothing is created), a POST that
    creates an audit-log search per area and week (named "LOA <area> <date>"), and GETs of one search and its records. Nothing is patched, put or
    deleted, and the searches it creates stay in the tenant's list of audit searches (the collector never deletes one). Exchange Online is asked
    one read-only question.

    FILES. The tool writes no file and has no command or .NET call that could. The Graph and Exchange modules keep their usual caches, as for
    every audit run: Connect-MgGraph its token cache under the user profile, Connect-ExchangeOnline a temporary module under %TEMP%.

    WHAT IT PRINTS. Write-Host lines of its own, in this order, and the collector's own console output; nothing else:
      - a few progress lines of its own (connecting, connected, the error-handling check, submitting) and, if a step fails, one line naming the step
        and the exception TYPE; the error-handling check is the one step whose failure does not end the run;
      - the error-handling check's one line: its verdict in words, then the HTTP status, the number of waits and the number of SDK error records
        kept off the console, and "It was retried." when the collector waited; a GUID, a URI and the error message are never part of it;
      - what the collector itself shows while it works, which carries counts only: after the submission the console line "Audit log: N search(es)
        submitted, M pending (D-day window)"; before the searches are read back the line "Reading the audit log: N search(es) submitted, Q waiting
        to be submitted; this waits up to W minute(s) ..."; while they are read a progress bar ("F of T slice(s) finished, R running, Q waiting to
        be submitted") and, at most once a minute, the line "Still reading the audit log after E of up to W minute(s): " with the bar's counts;
        and when the reading ends the console line "Audit log: R record(s), D of S slice(s) drained, C family(ies) complete, D-day window; " and
        why it ended (nothing left to read, the time limit with searches still running, submitting stopped, or an unexpected error);
      - the summary of Get-AuditLogProbeSummary: whether ingestion is on, off or unread; how many searches were planned, accepted by the service,
        left pending or not submitted; the days read; the run's warnings, verbatim (they are fixed texts: a family name, a slice number, counts, an
        exception type name and an HTTP status; a refused poll shows with its permission sentence); and for each area its slices, records returned
        and counted, the DISTINCT operation strings of the records returned with a count each and what the collector does with each, and for
        every operation the records by actor category (eligible human actor, explicit non-human actor, missing or unresolved actor); for Copilot
        also the identity families seen (microsoftCopilot, microsoftAgent, studio, other, absent) with counts, where the identity was found
        (auditData, eventData) with counts, the identity FORMS with counts and by licence-type category (Premium, Starter, missing,
        unrecognised), the DISTINCT application hosts per identity family with counts, each marked as inside or outside the collector's fallback
        table, and the records with and without message metadata; the number of Launched-app records; the time the submission and the reading took.
    An identity FORM is built only from the collector's identity prefixes and its finite allowlists: the prefix, a listed surface or a listed app prints as
    its canonical label, while the agent component of a MicrosoftAgent identity, the remainder of a Copilot Studio identity (an application id)
    and every unknown or extra component print as <masked>. The licence type is printed only as one of its four categories.
    Operation and host strings are Microsoft's own labels (LaunchPowerApp, CopilotInteraction, Word, Teams ...) and are printed as they come, in
    quotes, cut down to printable ASCII and 64 characters. A value that holds an '@', a '/' or a '\' (a user name, a link, a path) is not a label:
    it is printed as (not a label), one line for each distinct value, and counted like any other. NOTHING ELSE of a record leaves the collector:
    no user name, no tenant name or id, no search id, no date or time of a search, no link, no file name, no app name (a listed Microsoft app label inside an identity form is the one exception), no message or thread, and not the
    raw application identity (a Copilot Studio identity carries an application id; only its normalised family and its allowlisted form, every
    other component masked, are counted). Connect-LOA's own
    console lines, warnings and non-terminating errors, which name the tenant and the application, are not shown. This is the reading of the
    setup script's promise that the audit log is read to count activity and that no file name, URL, message content or other raw audit content
    is kept, logged or exported.

    A refused or failed read never becomes a zero: what the summary does not show as read was not read. Run it before passing
    -PowerPlatformAuditCoverageConfirmed to the audit, and paste the printed lines back; by design they carry nothing that names the tenant or a
    person.

    MEMORY. The tool keeps one small entry in memory for every audit record the searches return, to count them at the end. The default run (7 days)
    returns few; -Days 90 or 180 on a tenant with very heavy Copilot use can return millions, so use the longer windows with that in mind.
.PARAMETER Days
    How many days back to search: 7 (the default, 3 searches), 30, 90 or 180, the report periods the collector accepts.
.PARAMETER WaitMinutes
    The minutes the run may spend polling and reading the searches back, 1 to 180. Default 10. No new request starts after them; a request already
    running can end later (the Graph SDK's own timeout is 5 minutes per call).
.PARAMETER Connect
    A test seam: the connection step, called with the Connect-LOA parameter table. The default runs Connect-LOA.
.PARAMETER Preflight
    A test seam: the ingestion read, called with (ExoConnected, the warnings list). The default runs Get-UnifiedAuditLogIngestionState.
.PARAMETER ErrorCheck
    A test seam: the error-handling check, called with no arguments, after the ingestion read and before the submission. It returns a dictionary with
    Status, Ok, Waits, HiddenRecords and Verdict. The default runs Test-AuditLogErrorHandling.
.PARAMETER Submit
    A test seam: the submission, called with (period, now, ingestion state, the warnings list). The default runs Start-AuditLogQueries.
.PARAMETER Drain
    A test seam: the reading back, called with (handle, wait minutes, the warnings list, the observer). The default runs Complete-AuditLogQueries.
.PARAMETER Disconnect
    A test seam: the end of the run, called with no arguments, last, whatever happened. The default ends the Graph and Exchange Online sessions
    (Disconnect-MgGraph and Disconnect-ExchangeOnline), each only when its command exists, with every stream of both calls discarded.
.OUTPUTS
    None. Exit code 0 when the run finished (whatever it found), 1 when a step failed.
.EXAMPLE
    pwsh -NoProfile -File .\tools\Invoke-AuditLogProbe.ps1
    Searches the last 7 days (3 searches) and starts no new request after 10 minutes.
.EXAMPLE
    pwsh -NoProfile -File .\tools\Invoke-AuditLogProbe.ps1 -Days 30 -WaitMinutes 20
    Searches the last 30 days (15 searches).
#>
[CmdletBinding()]
param(
    [ValidateSet(7, 30, 90, 180)]
    [int]$Days = 7,
    [ValidateRange(1, 180)]
    [int]$WaitMinutes = 10,
    # The six boundaries of the run, injected so that a test can execute the whole tool with doubles. Their defaults are the real functions and
    # are resolved when they are called, after the modules below are imported. The two disconnect cmdlets come from the Graph and Exchange modules
    # and are looked up first, as the orchestrator does at its end: a bare call of a command that does not exist throws before -ErrorAction applies.
    [scriptblock]$Connect = { param($Params) Connect-LOA -Params $Params },
    [scriptblock]$Preflight = { param($ExoConnected, $Warn) Get-UnifiedAuditLogIngestionState -ExoConnected $ExoConnected -SkippedWarnings $Warn },
    [scriptblock]$ErrorCheck = { Test-AuditLogErrorHandling },
    [scriptblock]$Submit = { param($Period, $Now, $Ingestion, $Warn) Start-AuditLogQueries -ReportPeriod $Period -Now $Now -IngestionEnabled $Ingestion -SkippedWarnings $Warn },
    [scriptblock]$Drain = { param($Handle, $Wait, $Warn, $Observe) Complete-AuditLogQueries -Handle $Handle -WaitMinutes $Wait -SkippedWarnings $Warn -Observe $Observe },
    [scriptblock]$Disconnect = {
        if (Get-Command Disconnect-MgGraph -ErrorAction SilentlyContinue) { Disconnect-MgGraph -ErrorAction SilentlyContinue *>$null }
        if (Get-Command Disconnect-ExchangeOnline -ErrorAction SilentlyContinue) { Disconnect-ExchangeOnline -Confirm:$false -ErrorAction SilentlyContinue *>$null }
    }
)

# PowerShell 7.7 or later only (README, Requirements). On .NET 11 a double converts to a decimal exactly, so a money figure
# that passes through a double reads differently below 7.7, and the suite runs on 7.7 alone. First, before anything runs.
if ($PSVersionTable.PSVersion -lt [version]'7.7') {
    throw "Invoke-AuditLogProbe.ps1 needs PowerShell 7.7 or later, and this is PowerShell $($PSVersionTable.PSVersion). Install PowerShell 7.7 from Microsoft (https://learn.microsoft.com/powershell/scripting/install/installing-powershell-on-windows) and start the script with pwsh, not powershell.exe."
}

Set-StrictMode -Version Latest
# $ErrorActionPreference is deliberately left alone. A script started with -File runs in the global scope, which the audit's module code reads
# its preferences from, so a 'Stop' set here would change how Connect-LOA and the collector treat a non-terminating error; the orchestrator never
# does that. Strict mode does not reach the modules. The tool's own imports ask for -ErrorAction Stop and every step below sits in one try block.

$repoRoot = Split-Path -Parent $PSScriptRoot
foreach ($moduleName in 'Helpers', 'Connection', 'ExoCollection', 'AuditLogCollection') {
    if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
        Import-LoaMemoryModule "modules/$moduleName.psm1"
    } else {
    Import-Module (Join-Path (Join-Path $repoRoot 'modules') "$moduleName.psm1") -Force -DisableNameChecking -ErrorAction Stop
    }
}

# The parameter table of Connect-LOA, with the ten keys the orchestrator passes (a bare call omits keys it requires). The credentials are $null so
# that Connect-LOA reads LOA-Connection.json, as it does for the orchestrator; ScriptRoot is the folder that holds the orchestrator, where that
# file is expected. KeepHashedUPNs is $true ON PURPOSE: without it Connect-LOA reads the tenant's report settings and, when user names are
# concealed, PATCHES displayConcealedNames to false. This tool reads no usage report, so it must never touch that setting.
$connectParams = @{
    SkipEXO               = $false
    NoExcel               = $true
    AutoInstallModules    = $false
    KeepHashedUPNs        = $true
    ClientId              = $null
    TenantId              = $null
    CertificateThumbprint = $null
    CertificatePath       = $null
    CertificatePassword   = $null
    ScriptRoot            = $repoRoot
}

# One try block: a step that throws ends the run with a fixed line naming the step and the exception TYPE. The exception's message is never
# printed, because a connection or service error can carry the tenant or a user name. The sessions are ended in the finally block, whether the
# run finished or a step failed, and a failure to end them changes nothing: not the exit code, and not what is printed.
$exitCode = 0
$step = 'connect'
try {
    Write-Host "Audit log probe: connecting to Microsoft Graph and Exchange Online (the connection's own output is not shown)."
    # The connection's console lines, warnings and non-terminating errors name the tenant and the application (an organization read that fails
    # carries the tenant in its message), so all three streams are discarded. A terminating error is not a stream and still reaches the catch block.
    $connection = & $Connect $connectParams 6>$null 3>$null 2>$null
    $exoConnected = ($connection -is [System.Collections.IDictionary]) -and ($connection['ExoConnected'] -eq $true)
    $exoWord = 'not connected'
    if ($exoConnected) { $exoWord = 'connected' }
    Write-Host "Audit log probe: connected; Exchange Online is $exoWord."

    $step = 'preflight'
    $warn = [System.Collections.Generic.List[string]]::new()
    $ingestion = & $Preflight $exoConnected $warn
    if ($ingestion -isnot [bool]) { $ingestion = $null }

    # The error-handling check (plan revision 8d): ONE read of a search that cannot exist, run BEFORE the submission so that the submission is the
    # successful request that follows a failed one. It never stops the run and never changes the exit code: its result becomes one line, and a check
    # that throws is reported by step and exception TYPE (never its message) and the run goes on. Only three whole numbers and one of five fixed
    # verdicts can be printed, so nothing else the check returned (a GUID, a URI) can leave this block. The check's streams are NOT discarded: an
    # error record that reached the console would be the proof that the collector missed one.
    $step = 'errorcheck'
    try {
        $check = & $ErrorCheck
        if ($check -isnot [System.Collections.IDictionary]) {
            Write-Host 'Audit log probe: error-handling check: it returned something this tool does not read, so nothing of it is shown.'
        }
        else {
            $checkStatus = [int]$check['Status']
            $checkWaits = [int]$check['Waits']
            $checkHidden = [int]$check['HiddenRecords']
            $facts = "status $checkStatus, $checkWaits wait(s), $checkHidden SDK error record(s) kept off the console"
            $retried = ''
            if ($checkWaits -gt 0) { $retried = ' It was retried.' }
            switch -CaseSensitive ($check['Verdict']) {
                'not-found' {
                    $noRetry = ''
                    if ($checkWaits -eq 0) { $noRetry = ', with no retry' }
                    Write-Host "Audit log probe: error-handling check: the read of a search that does not exist was answered not found, as expected$noRetry ($facts).$retried"
                }
                'refused' {
                    Write-Host "Audit log probe: error-handling check: reading a search's status is refused with AuditLogsQuery.Read.All alone ($facts). Microsoft's page for reading a search's status names ThreatIntelligence.Read.All, which this audit does not request; this answers the open permission question.$retried"
                }
                'other-status' {
                    Write-Host "Audit log probe: error-handling check: it did not behave as expected: the read of a search that does not exist was answered with an HTTP status other than 404 or 403 ($facts).$retried"
                }
                'no-status' {
                    Write-Host "Audit log probe: error-handling check: it did not behave as expected: the read failed without an HTTP status ($facts).$retried"
                }
                'succeeded' {
                    Write-Host "Audit log probe: error-handling check: it did not behave as expected: the read of a search that does not exist succeeded ($facts).$retried"
                }
                default {
                    Write-Host "Audit log probe: error-handling check: it returned a verdict this tool does not read, so only its numbers are shown ($facts).$retried"
                }
            }
        }
    }
    catch {
        Write-Host "Audit log probe: the $step step failed ($($_.Exception.GetType().Name)); the run goes on. The error message is not printed, because a message can name the environment or a person."
    }

    $step = 'submit'
    Write-Host "Audit log probe: submitting the searches and reading them back (no new request starts after $WaitMinutes minute(s); a request already running can end later)."
    # The timer starts here, after the connection, the preflight and the error-handling check: the summary's label says it counts the submission and the reading.
    $timer = [System.Diagnostics.Stopwatch]::StartNew()
    $handle = & $Submit "D$Days" ([datetime]::UtcNow) $ingestion $warn

    $step = 'drain'
    $observations = [System.Collections.Generic.List[object]]::new()
    $observe = { param($Family, $Operation, $AppHost, $HasMessages, $IdentityFamily, $IdentitySource, $IdentityForm, $LicenceCategory, $ActorCategory) $observations.Add(@($Family, $Operation, $AppHost, $HasMessages, $IdentityFamily, $IdentitySource, $IdentityForm, $LicenceCategory, $ActorCategory)) }
    $result = & $Drain $handle $WaitMinutes $warn $observe
    $timer.Stop()

    $step = 'summary'
    $lines = Get-AuditLogProbeSummary -IngestionEnabled $ingestion -Handle $handle -Result $result -Observations $observations -Elapsed $timer.Elapsed -Warnings $warn.ToArray()
    foreach ($line in $lines) { Write-Host $line }
}
catch {
    Write-Host "Audit log probe stopped at the $step step ($($_.Exception.GetType().Name)). Nothing more was run."
    Write-Host 'The error message is not printed, because a message can name the environment or a person; run that step by hand to read it.'
    $exitCode = 1
}
finally {
    try { & $Disconnect *>$null } catch { $null = $_ }
}
if ($exitCode -ne 0) { exit $exitCode }
