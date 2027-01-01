#Requires -PSEdition Core
<#
.SYNOPSIS
    Checks, on a real tenant, that the audit can read the columns it relies on in the eleven usage reports. Run it before a consultant package is created.
.DESCRIPTION
    The audit reads a usage report cell by its column's name. When Microsoft renames or drops a column, or changes the form of its values, the
    audit treats that report as not downloaded, and it stops where the email, Teams, OneDrive or SharePoint activity report is the one it cannot
    read (modules/GraphCollection.psm1: Test-LoaReportReadable and the column rules). A consultant runs a package and has no code, so a changed
    column reaches a consultant as a stopped audit. This tool finds the change first: the owner runs it on his own tenant, from the checkout the
    package is exported from, and creates the package only on PASS.

    WHAT IT DOES. It connects with the audit's own app registration (the same LOA-Connection.json, found next to the orchestrator), downloads the
    eleven usage reports with the audit's own collector (Get-GraphReports, so the check is the one the audit makes), prints one line per report and
    a verdict, and ends the Graph session it opened (best effort). It connects through Connect-LOA with the parameter table the orchestrator
    builds, except that KeepHashedUPNs is $true: Connect-LOA then never reads or changes the tenant's report privacy setting
    (displayConcealedNames). Hidden user names do not matter here: only the column names and the form of the values are judged. SkipEXO is $true
    (no Exchange Online session), NoExcel is $true and AutoInstallModules is $false (nothing is installed).

    WHAT IT PRINTS. Its own lines only: which download path the reports came through (the parallel one a normal audit uses, or the sequential
    fallback), the label of each report, its number of rows, Microsoft's column names where one cannot be read, and the verdict. No account name and no cell value. The console output of the connection and of the download is not shown, and the message of an
    error is never printed, because a message can name the environment or a person.

    FILES. The tool itself writes no file. The collector it runs downloads some reports to temporary files under %TEMP% and deletes them,
    as in every audit run. The reports are held in memory until the tool ends.

    WHAT IT CANNOT SEE. A change Microsoft makes after this run, or makes on a customer's tenant before the owner's. The stop inside the audit
    covers that. A report without rows has no header the reader can see, so it proves nothing: the verdict is then INCOMPLETE.
.PARAMETER ReportPeriod
    The period the reports are asked for, as for the audit. Default D90.
.PARAMETER Connect
    A test seam: the connection, called with the parameter table. The default is Connect-LOA.
.PARAMETER Download
    A test seam: the download, called with the period and a list for warnings. The default is Get-GraphReports.
.PARAMETER Disconnect
    A test seam: the end of the run, called with no arguments, last, whatever happened. The default ends the Graph session.
.OUTPUTS
    None. Exit code 0 = PASS (every report downloaded, has rows and can be read). 2 = FAIL (a report cannot be read) or INCOMPLETE (a report
    did not download or has no rows). 1 = the tool could not connect or run.
.EXAMPLE
    pwsh -NoProfile -File .\tools\Invoke-ReportColumnCheck.ps1
#>
[CmdletBinding()]
param(
    [ValidateSet('D7', 'D30', 'D90', 'D180')]
    [string]$ReportPeriod = 'D90',
    # The three boundaries of the run, injected so that a test can execute the whole tool with doubles. The defaults are the real functions and are
    # resolved when they are called, after the modules below are imported.
    [scriptblock]$Connect = { param($Params) Connect-LOA -Params $Params },
    [scriptblock]$Download = { param($Period, $Warn) Get-GraphReports -ReportPeriod $Period -SkippedWarnings $Warn },
    [scriptblock]$Disconnect = {
        if (Get-Command Disconnect-MgGraph -ErrorAction SilentlyContinue) { Disconnect-MgGraph -ErrorAction SilentlyContinue *>$null }
    }
)

# PowerShell 7.7 or later only (README, Requirements), as for the audit whose collector this tool runs. First, before anything runs.
if ($PSVersionTable.PSVersion -lt [version]'7.7') {
    throw "Invoke-ReportColumnCheck.ps1 needs PowerShell 7.7 or later, and this is PowerShell $($PSVersionTable.PSVersion). Install PowerShell 7.7 from Microsoft (https://learn.microsoft.com/powershell/scripting/install/installing-powershell-on-windows) and start the script with pwsh, not powershell.exe."
}

Set-StrictMode -Version Latest
# $ErrorActionPreference is left alone, as in tools/Invoke-AuditLogProbe.ps1: a script started with -File runs in the global scope, which the
# audit's module code reads its preferences from.

$repoRoot = Split-Path -Parent $PSScriptRoot
foreach ($moduleName in 'Helpers', 'Connection', 'GraphCollection') {
    Import-Module (Join-Path (Join-Path $repoRoot 'modules') "$moduleName.psm1") -Force -DisableNameChecking -ErrorAction Stop
}

# The parameter table of Connect-LOA, with the ten keys the orchestrator passes. The credentials are $null so that Connect-LOA reads
# LOA-Connection.json, as it does for the orchestrator. KeepHashedUPNs is $true ON PURPOSE: without it Connect-LOA reads the tenant's report
# settings and, when user names are concealed, PATCHES displayConcealedNames to false. A column check needs no real names.
$connectParams = @{
    SkipEXO               = $true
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

# One try block: a step that throws ends the run with a fixed line naming the step and the exception TYPE, never its message. The session is
# ended in the finally block whether the run finished or a step failed.
$exitCode = 0
$step = 'connect'
try {
    Write-Host "Report column check: connecting to Microsoft Graph (the connection's own output is not shown)."
    # The connection's console lines, warnings and non-terminating errors name the tenant and the application: all three streams are discarded.
    $null = & $Connect $connectParams 6>$null 3>$null 2>$null

    $step = 'download'
    Write-Host "Report column check: downloading the eleven usage reports (period $ReportPeriod)."
    $warn = [System.Collections.Generic.List[string]]::new()
    # The download's console lines are read for one fact, which path the reports came through, and are never printed: they can name
    # the environment. Warnings and non-terminating errors are discarded.
    $downloaded = @(& $Download $ReportPeriod $warn 6>&1 3>$null 2>$null)
    $tables = @($downloaded | Where-Object { $_ -is [System.Collections.IDictionary] })
    if ($tables.Count -eq 0) { throw [System.InvalidOperationException]::new('The download returned no report table.') }
    $reports = $tables[$tables.Count - 1]
    $said = @($downloaded | Where-Object { $_ -is [System.Management.Automation.InformationRecord] } | ForEach-Object { [string]$_.MessageData })
    if (@($said | Where-Object { $_ -match '\(sequential\)|Falling back to sequential' }).Count -gt 0) {
        Write-Host 'Report column check: the reports came through the sequential download, the fallback. The parallel download, which a normal audit uses, was not exercised.'
    }
    elseif (@($said | Where-Object { $_ -match '\(parallel' }).Count -gt 0) {
        # The pool retries a report that failed in it one by one and still calls the run parallel.
        if (@($said | Where-Object { $_ -match 'failed - retrying sequentially' }).Count -gt 0) {
            Write-Host 'Report column check: the reports came through the parallel download, the one a normal audit uses; some were fetched again one by one after a failure there.'
        }
        else {
            Write-Host 'Report column check: the reports came through the parallel download, the one a normal audit uses.'
        }
    }
    else {
        Write-Host 'Report column check: the collector did not say which download path it used.'
    }

    $step = 'check'
    $status = $reports['ReportLoadStatus']
    $unreadable = $reports['UnreadableReports']
    if ($status -isnot [System.Collections.IDictionary] -or $unreadable -isnot [System.Collections.IDictionary]) {
        throw [System.InvalidOperationException]::new('The download returned no load status or no column check.')
    }
    $cannotRead = [System.Collections.Generic.List[string]]::new()
    $incomplete = [System.Collections.Generic.List[string]]::new()
    $names = @((Get-LoaReportColumnRule).Keys)
    foreach ($name in $names) {
        $label = Get-LoaReportLabel -ReportName $name
        if ($unreadable.Contains($name)) {
            Write-Host "  ${label}: CANNOT BE READ - column(s) '$(@($unreadable[$name]) -join "', '")'"
            $cannotRead.Add($label)
            continue
        }
        if ($status[$name] -ne $true) {
            Write-Host "  ${label}: not downloaded"
            $incomplete.Add($label)
            continue
        }
        $rows = @($reports[$name])
        if ($rows.Count -eq 0) {
            Write-Host "  ${label}: no rows, so its columns cannot be checked"
            $incomplete.Add($label)
            continue
        }
        $line = "  ${label}: $($rows.Count) row(s), columns read"
        $reading = Test-LoaReportReadable -ReportName $name -Rows $rows
        if (@($reading.MissingWatch).Count -gt 0) { $line += "; not found, warning only: '$(@($reading.MissingWatch) -join "', '")'" }
        Write-Host $line
    }

    if ($cannotRead.Count -gt 0) {
        Write-Host "Report column check: FAIL ($($cannotRead.Count) report(s) cannot be read: $($cannotRead -join ', '))"
        if ($incomplete.Count -gt 0) { Write-Host "Also INCOMPLETE ($($incomplete.Count) report(s) not downloaded or without rows: $($incomplete -join ', '))" }
        Write-Host 'Do not create a package: bring the column rules in modules/GraphCollection.psm1 in line with the live report first.'
        $exitCode = 2
    }
    elseif ($incomplete.Count -gt 0) {
        Write-Host "Report column check: INCOMPLETE ($($incomplete.Count) report(s) not downloaded or without rows: $($incomplete -join ', '))"
        Write-Host 'A report that did not arrive or holds no rows proves nothing: run the check again, or on a tenant with activity.'
        $exitCode = 2
    }
    else {
        Write-Host "Report column check: PASS ($($names.Count) of $($names.Count) reports read)"
    }
}
catch {
    Write-Host "Report column check stopped at the $step step ($($_.Exception.GetType().Name)). Nothing more was run."
    Write-Host 'The error message is not printed, because a message can name the environment or a person; run that step by hand to read it.'
    $exitCode = 1
}
finally {
    try { & $Disconnect *>$null } catch { $null = $_ }
}
exit $exitCode
