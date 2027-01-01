# GraphCollection.psm1 - Graph report downloads + lookup table building
# Extracted from M365-LOA.ps1 Sections 3+4 (lines 1098-1510)

# Root of the usage-report URLs the parallel download runspaces request. Module scope so a test can
# point the real runspace pool at a loopback socket: Pester mocks do not cross runspaces.
$script:GraphReportsBaseUri = 'https://graph.microsoft.com/v1.0/reports'

function Hide-GraphSecret {
    <#
    .SYNOPSIS
        Redacts bearer tokens / JWTs from an error message before it reaches the
        log file. Same patterns the runspace download block applies to Write-Error;
        runspace exception messages can echo request headers.
    #>
    param([string]$Message)
    return "$Message" -replace '(Bearer\s+)[A-Za-z0-9\-_\.]{20,}','$1[REDACTED]' -replace '(eyJ[A-Za-z0-9\-_=]{10,}\.[A-Za-z0-9\-_=]+\.[A-Za-z0-9\-_=]*)','[REDACTED-JWT]'
}

# The usage report columns the audit relies on (register item 68). A cell is read by its column's name: a name that is not in the
# report gives nothing, and the number readers turn nothing into 0. Test-LoaReportReadable judges each downloaded report against
# these rules, once, in Get-GraphReports.
#   Key        the column that names the account. Always required.
#   Required   a reader turns its absence into 0 or "not used", AND a stored real run proves the name is a live one
#              (tests/ReportReadability.LiveNames.psd1). Missing: the report counts as not downloaded.
#   Numeric    the Required columns that hold numbers: a column of non-numbers is unreadable too.
#   Watch      read the same way, but no stored run proves the name, or the reader accepts a report without it, or it feeds a
#              display cell only. Missing: one line in the run warnings, and the report stays.
#   StateAware every reader of the column tells "column absent" apart and has its own ruling (value = that reader). Never judged here.
#   NotServed  documented by Microsoft and absent from the live report (LiveCheck.MissingWatch in the file named above). It is read where a
#              report holds it; its absence reads as "not used", is never judged and gets no warning: a warning would stand in every run.
# tests/ReportReadability.Tests.ps1 removes each column Microsoft documents from an account and fails when one the audit reads is
# in none of the lists. The Copilot usage report is not judged here: it is downloaded after this check, and its reader,
# Get-LoaCopilotUse, reads both spellings of its activity columns. Its key column is read as before.
$script:LoaReportColumnRules = [ordered]@{
    activeUserDetail   = @{
        Key        = 'User Principal Name'
        Required   = @('Exchange Last Activity Date', 'Teams Last Activity Date', 'OneDrive Last Activity Date', 'SharePoint Last Activity Date')
        Numeric    = @()
        Watch      = @('Is Deleted', 'Has Exchange License', 'Has Teams License', 'Has OneDrive License', 'Has SharePoint License')
        StateAware = @{}
        NotServed  = @()
    }
    m365AppDetail      = @{
        Key        = 'User Principal Name'
        Required   = @(
            'Outlook (Windows)', 'Word (Windows)', 'Excel (Windows)', 'PowerPoint (Windows)', 'OneNote (Windows)',
            'Outlook (Mac)', 'Word (Mac)', 'Excel (Mac)', 'PowerPoint (Mac)', 'OneNote (Mac)',
            'Outlook (Mobile)', 'Word (Mobile)', 'Excel (Mobile)', 'PowerPoint (Mobile)', 'OneNote (Mobile)',
            'Outlook (Web)', 'Word (Web)', 'Excel (Web)', 'PowerPoint (Web)', 'OneNote (Web)'
        )
        Numeric    = @()
        Watch      = @()
        StateAware = @{ 'Windows' = 'Build-UserContext'; 'Teams (Windows)' = 'Build-UserContext' }
        NotServed  = @()
    }
    emailActivity      = @{
        Key        = 'User Principal Name'
        Required   = @('Send Count', 'Receive Count', 'Read Count')
        Numeric    = @('Send Count', 'Receive Count', 'Read Count')
        Watch      = @()
        StateAware = @{ 'Meeting Created Count' = 'Get-LoaCalendarUseReading'; 'Meeting Interacted Count' = 'Get-LoaCalendarUseReading' }
        NotServed  = @()
    }
    teamsActivity      = @{
        Key        = 'User Principal Name'
        Required   = @('Team Chat Message Count', 'Private Chat Message Count', 'Call Count', 'Meeting Count')
        Numeric    = @('Team Chat Message Count', 'Private Chat Message Count', 'Call Count', 'Meeting Count')
        Watch      = @('Meetings Organized Count')
        StateAware = @{}
        NotServed  = @()
    }
    oneDriveActivity   = @{
        Key        = 'User Principal Name'
        Required   = @('Viewed Or Edited File Count', 'Synced File Count', 'Shared Internally File Count', 'Shared Externally File Count')
        Numeric    = @('Viewed Or Edited File Count', 'Synced File Count', 'Shared Internally File Count', 'Shared Externally File Count')
        Watch      = @()
        StateAware = @{}
        NotServed  = @()
    }
    sharePointActivity = @{
        Key        = 'User Principal Name'
        Required   = @('Viewed Or Edited File Count', 'Shared Internally File Count', 'Shared Externally File Count', 'Visited Page Count')
        Numeric    = @('Viewed Or Edited File Count', 'Shared Internally File Count', 'Shared Externally File Count', 'Visited Page Count')
        Watch      = @()
        StateAware = @{}
        NotServed  = @()
    }
    mailboxUsage       = @{
        Key        = 'User Principal Name'
        Required   = @('Storage Used (Byte)')
        Numeric    = @('Storage Used (Byte)')
        Watch      = @('Item Count', 'Has Archive')
        StateAware = @{}
        NotServed  = @()
    }
    emailAppUsage      = @{
        Key        = 'User Principal Name'
        Required   = @('Outlook For Windows', 'Outlook For Mac', 'Outlook For Web', 'Outlook For Mobile', 'Other For Mobile', 'IMAP4 App', 'SMTP App')
        Numeric    = @()
        Watch      = @('POP3 App')
        StateAware = @{}
        NotServed  = @()
    }
    oneDriveUsage      = @{
        Key        = 'Owner Principal Name'
        Required   = @('Storage Used (Byte)')
        Numeric    = @('Storage Used (Byte)')
        Watch      = @()
        StateAware = @{ 'File Count' = 'Get-LoaOneDriveStorageState' }
        NotServed  = @()
    }
    teamsDeviceUsage   = @{
        Key        = 'User Principal Name'
        Required   = @('Used Windows', 'Used Mac', 'Used Web', 'Used iOS', 'Used Android Phone')
        Numeric    = @()
        Watch      = @('Used Linux')
        StateAware = @{}
        # Microsoft documents 'Used Chrome OS'; the live report of 2027-01-01 did not hold it. Build-UserContext reads it where a row
        # has it, and a report without it reads as "not used on Chrome OS", exactly as before this check existed.
        NotServed  = @('Used Chrome OS')
    }
    activations        = @{
        Key        = 'User Principal Name'
        Required   = @('Product Type', 'Windows', 'Mac', 'iOS', 'Android')
        Numeric    = @()
        Watch      = @('Windows 10 Mobile')
        StateAware = @{ 'Activated On Shared Computer' = 'Build-UserContext' }
        NotServed  = @()
    }
}

function Get-LoaReportColumnRule {
    <#
    .SYNOPSIS
        The column rules of one usage report, or the whole table without -ReportName. $null for a report that has none.
    .PARAMETER ReportName
        The report's name in Get-GraphReports (emailActivity, mailboxUsage, ...).
    #>
    param([string]$ReportName)
    if (-not $PSBoundParameters.ContainsKey('ReportName')) { return $script:LoaReportColumnRules }
    if ($script:LoaReportColumnRules.Contains($ReportName)) { return $script:LoaReportColumnRules[$ReportName] }
    return $null
}

# A number column is unreadable when more than this share of its filled cells holds no digit at all ("Unlimited", "N/A").
$script:LoaReportUnreadableShare = 0.5d
# A number column is judged only with at least this many filled cells: one odd cell on a small tenant decides nothing.
$script:LoaReportMinJudgedCells = 10

function Test-LoaReportReadable {
    <#
    .SYNOPSIS
        Can the audit read the columns it relies on in one downloaded usage report?
    .DESCRIPTION
        Judged against the column rules (Get-LoaReportColumnRule). Not readable: the key column or a Required column is not in the
        header, or a Numeric column holds no digit in more than $script:LoaReportUnreadableShare of its filled cells, judged from
        $script:LoaReportMinJudgedCells filled cells on. A blank cell counts for neither side: whether Microsoft ever leaves a count
        blank for an idle account is not known, and a rule that read blank as unreadable could drop a report on a quiet tenant.
        A cell that holds a digit counts as a number, whatever else it holds: the readers of today take "1,234".
        A report with no rows, and a report without rules, is readable: an empty download is a quiet tenant.
    .OUTPUTS
        Hashtable: Readable [bool], MissingRequired, UnreadableNumeric, MissingWatch (sorted [string[]]), RowCount [int].
    #>
    param(
        [Parameter(Mandatory)][string]$ReportName,
        [AllowNull()][object[]]$Rows
    )
    $reading = @{ Readable = $true; MissingRequired = [string[]]@(); UnreadableNumeric = [string[]]@(); MissingWatch = [string[]]@(); RowCount = 0 }
    $present = @($Rows | Where-Object { $null -ne $_ })
    $reading.RowCount = $present.Count
    $rule = Get-LoaReportColumnRule -ReportName $ReportName
    if ($null -eq $rule -or $present.Count -eq 0) { return $reading }

    $header = @($present[0].PSObject.Properties.Name)
    $missingRequired = [string[]]@(@($rule.Key) + @($rule.Required) | Where-Object { $_ -notin $header })
    $missingWatch = [string[]]@(@($rule.Watch) | Where-Object { $_ -notin $header })
    $unreadable = [System.Collections.Generic.List[string]]::new()
    foreach ($name in @($rule.Numeric)) {
        if ($name -notin $header) { continue }
        $filled = 0; $withoutDigit = 0
        foreach ($row in $present) {
            $cell = $row.PSObject.Properties[$name]
            if ($null -eq $cell -or [string]::IsNullOrWhiteSpace([string]$cell.Value)) { continue }
            $filled++
            if ([string]$cell.Value -notmatch '\d') { $withoutDigit++ }
        }
        if ($filled -ge $script:LoaReportMinJudgedCells -and ($withoutDigit / $filled) -gt $script:LoaReportUnreadableShare) { $unreadable.Add($name) }
    }
    $unreadableNumeric = [string[]]$unreadable.ToArray()
    [Array]::Sort($missingRequired, [StringComparer]::Ordinal)
    [Array]::Sort($missingWatch, [StringComparer]::Ordinal)
    [Array]::Sort($unreadableNumeric, [StringComparer]::Ordinal)
    $reading.MissingRequired = $missingRequired
    $reading.MissingWatch = $missingWatch
    $reading.UnreadableNumeric = $unreadableNumeric
    $reading.Readable = ($missingRequired.Count -eq 0 -and $unreadableNumeric.Count -eq 0)
    return $reading
}

# What each report is called where the run speaks of it (the Secure console, the run warnings).
$script:LoaReportLabels = @{
    activeUserDetail   = 'Active users'
    m365AppDetail      = 'Microsoft 365 Apps usage'
    emailActivity      = 'Email activity'
    teamsActivity      = 'Teams activity'
    oneDriveActivity   = 'OneDrive activity'
    sharePointActivity = 'SharePoint activity'
    mailboxUsage       = 'Mailbox usage'
    emailAppUsage      = 'Email app usage'
    oneDriveUsage      = 'OneDrive storage usage'
    teamsDeviceUsage   = 'Teams device usage'
    activations        = 'Office activations'
}

function Get-LoaReportLabel {
    <#
    .SYNOPSIS
        The name a usage report goes by in the run's own messages; the report's name itself where it has none.
    #>
    param([Parameter(Mandatory)][string]$ReportName)
    if ($script:LoaReportLabels.ContainsKey($ReportName)) { return $script:LoaReportLabels[$ReportName] }
    return $ReportName
}

function Set-LoaReportReadability {
    <#
    .SYNOPSIS
        Judges every downloaded usage report once and gives one that cannot be read the end state of a failed download.
    .DESCRIPTION
        For a report whose key column or a Required column is missing, or whose number column holds no numbers
        (Test-LoaReportReadable): the rows are dropped, its load status becomes $false and one line names the report and the
        columns. From there on every reader meets what it meets after a failed download: the data tokens of
        Get-AvailableDataTokens are withheld for the reports that have one, and a report without a token (active users, mailbox
        usage, OneDrive usage) reads as holding no row for any account. A missing Watch column keeps the report and gets one line.
        A report that failed to download is not judged. The lines name Microsoft's columns only: no account, no cell value.
    .OUTPUTS
        Hashtable: the name of each dropped report -> the sorted names of the columns that could not be read. Empty when none.
    #>
    param(
        [Parameter(Mandatory)][hashtable]$Reports,
        [Parameter(Mandatory)][hashtable]$LoadStatus,
        [AllowNull()][System.Collections.Generic.List[string]]$SkippedWarnings
    )
    $dropped = @{}
    foreach ($name in @($script:LoaReportColumnRules.Keys)) {
        if ($LoadStatus[$name] -ne $true) { continue }
        $reading = Test-LoaReportReadable -ReportName $name -Rows $Reports[$name]
        $label = Get-LoaReportLabel -ReportName $name
        if (-not $reading.Readable) {
            $columns = [string[]]@(@($reading.MissingRequired) + @($reading.UnreadableNumeric))
            [Array]::Sort($columns, [StringComparer]::Ordinal)
            $message = "$label report - column(s) '$($columns -join "', '")' could not be read; the report is treated as not downloaded"
            $Reports[$name] = @()
            $LoadStatus[$name] = $false
            $dropped[$name] = $columns
        } elseif ($reading.MissingWatch.Count -gt 0) {
            $message = "$label report - column(s) '$($reading.MissingWatch -join "', '")' not found; what the audit reads from them is missing in this run"
        } else {
            continue
        }
        if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add($message) }
        Write-Log $message -Level WARN
        # The Secure console says "Report unavailable" for a dropped report further down, in its own words.
        if ($env:LOA_OUTPUT_PROFILE -ne 'Secure') { Write-Warning "    $message" }
    }
    return $dropped
}

# The four reports nearly every assessment of an account's use rests on. The same four whose failed download withholds the
# ActivityData token (Get-AvailableDataTokens in Helpers; tests/ReportReadability.Tests.ps1 compares the two lists).
$script:LoaCoreActivityReports = @('emailActivity', 'teamsActivity', 'oneDriveActivity', 'sharePointActivity')

function Get-LoaUnreadableCoreReportMessage {
    <#
    .SYNOPSIS
        The message the audit stops with where a core activity report could not be read: one line per such report.
    .DESCRIPTION
        -Unreadable is the UnreadableReports table of Get-GraphReports (report name -> the columns that could not be read).
        A report outside $script:LoaCoreActivityReports gives no line: the run goes on without it, as after a failed download.
        The consultant who meets this has no code, so the line says what happened and what to do, and names the report and the
        columns for whoever makes the next version. It names Microsoft's columns only.
    .OUTPUTS
        [string[]], empty when no core report is named. It is returned whole: assign it, do not wrap the call in @().
    #>
    param([AllowNull()][System.Collections.IDictionary]$Unreadable)
    $lines = [System.Collections.Generic.List[string]]::new()
    if ($null -ne $Unreadable) {
        foreach ($name in $script:LoaCoreActivityReports) {
            if (-not $Unreadable.Contains($name)) { continue }
            $columns = [string[]]@($Unreadable[$name])
            [Array]::Sort($columns, [StringComparer]::Ordinal)
            $lines.Add("ABORT: Microsoft changed the layout of the $(Get-LoaReportLabel -ReportName $name) report: column(s) '$($columns -join "', '")' could not be read. This version of the audit cannot assess this tenant, and nothing was written for the customer. Pass this message on to the person who provided the audit and wait for an updated version.")
        }
    }
    return , $lines.ToArray()
}

function Get-GraphReports {
    <#
    .SYNOPSIS
        Downloads all 11 Graph usage reports (parallel with sequential fallback),
        the Copilot usage detail report (v1.0), and the tenant-level Copilot
        adoption trend. Returns raw report data arrays plus a
        'ReportLoadStatus' hashtable (report var name -> $true downloaded OK /
        $false download failed) so callers can tell failure apart from empty.
    .PARAMETER ReportPeriod
        D7, D30, D90, or D180.
    .PARAMETER MaxParallel
        Maximum concurrent runspace pool downloads (1-11).
    .PARAMETER SkippedWarnings
        Reference to the skipped data warnings list for reporting failures.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$ReportPeriod,
        [int]$MaxParallel = 6,
        [System.Collections.Generic.List[string]]$SkippedWarnings
    )

    Write-Host "`n[2/12] Downloading usage reports (period=$ReportPeriod) ..." -ForegroundColor Cyan
    Write-Log "[2/12] Downloading usage reports (period=$ReportPeriod)"

    $parallelSuccess = $false
    $dlStopwatch = [System.Diagnostics.Stopwatch]::StartNew()

    # Report definitions: [VarName, ReportName, HasPeriod]
    $reportDefs = @(
        ,@("activeUserDetail",   "getOffice365ActiveUserDetail",   $true)
        ,@("m365AppDetail",      "getM365AppUserDetail",           $true)
        ,@("emailActivity",      "getEmailActivityUserDetail",     $true)
        ,@("teamsActivity",      "getTeamsUserActivityUserDetail",  $true)
        ,@("oneDriveActivity",   "getOneDriveActivityUserDetail",  $true)
        ,@("sharePointActivity", "getSharePointActivityUserDetail", $true)
        ,@("mailboxUsage",       "getMailboxUsageDetail",           $true)
        ,@("emailAppUsage",      "getEmailAppUsageUserDetail",      $true)
        ,@("oneDriveUsage",      "getOneDriveUsageAccountDetail",   $true)
        ,@("teamsDeviceUsage",   "getTeamsDeviceUsageUserDetail",   $true)
        ,@("activations",        "getOffice365ActivationsUserDetail", $false)
    )

    $reportResults = @{}
    # Per-report download status (VarName -> $true downloaded OK / $false failed).
    # $null = download failure; @() = successfully downloaded but empty -- the two must
    # not be conflated, or a failed Email report reads as a tenant with zero email.
    $reportLoadStatus = @{}
    # Why the run falls back to sequential downloads; set wherever the parallel path gives up.
    $fallbackReason = $null

    try {
        # The runspaces send their own requests, so they need the bearer token of the current Graph
        # connection. It is read off the request the SDK signed for a small call Graph answers with
        # 200 itself (Learn, "List organizations"; Organization.Read.All, which the app registration
        # grants). A usage report cannot hand it over: every report endpoint answers 302 with a
        # preauthenticated download URL on another host (Learn, "reportRoot:
        # getOffice365ActiveUserDetail", Response), the SDK follows it, and its redirect handler
        # drops the Authorization header when the origin changes (Learn, Kiota "Implementing
        # middleware", "Scrubbing sensitive headers on redirects"). Reading the token off a report
        # response therefore found none, and every run fell back to sequential downloads.
        $graphToken = $null
        $tokenResp = $null
        try {
            $tokenResp = Invoke-MgGraphRequest -Method GET -Uri 'https://graph.microsoft.com/v1.0/organization?$select=id' -OutputType HttpResponseMessage
            $graphToken = $tokenResp.RequestMessage.Headers.Authorization.Parameter
            if (-not $graphToken) {
                Write-Log "No Graph bearer token for the parallel report downloads: the signed request carried no Authorization header" -Level WARN
            }
        } catch {
            Write-Log "Could not read the Graph bearer token for the parallel report downloads: $(Hide-GraphSecret $_.Exception.Message)" -Level WARN
        } finally {
            if ($tokenResp -is [System.IDisposable]) { $tokenResp.Dispose() }
        }
        if (-not $graphToken) { $fallbackReason = 'no Graph token for the parallel downloads (details in the log)' }

        if ($graphToken) {
            if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
                Write-Verbose -Message "  Downloading $($reportDefs.Count) reports ($MaxParallel concurrent) ..."
            } else {
                Write-Host "  Downloading $($reportDefs.Count) reports ($MaxParallel concurrent) ..." -ForegroundColor DarkGreen
            }
            Write-Log "Downloading $($reportDefs.Count) reports in parallel (max $MaxParallel)"

            $downloadBlock = {
                param([string]$ReportName, [string]$Period, [bool]$HasPeriod, [string]$Token, [string]$BaseUri)
                $uri = if ($HasPeriod) {
                    "$BaseUri/$ReportName(period='$Period')"
                } else {
                    "$BaseUri/$ReportName"
                }
                $headers = @{ Authorization = "Bearer $Token" }
                $maxAttempts = 3
                $baseDelay   = 2
                for ($attempt = 1; $attempt -le $maxAttempts; $attempt++) {
                    try {
                        $csvText = Invoke-RestMethod -Uri $uri -Headers $headers -Method GET -ErrorAction Stop
                        if (-not $csvText -or $csvText.Length -lt 10) { return }
                        if ($csvText[0] -eq [char]0xFEFF) { $csvText = $csvText.Substring(1) }
                        return ($csvText | ConvertFrom-Csv)
                    } catch {
                        $statusCode = 0
                        if ($_.Exception.Response) {
                            try { $statusCode = [int]$_.Exception.Response.StatusCode } catch { }
                        }
                        # 401 intentionally NOT retryable: the runspace holds a fixed bearer
                        # token, so retrying an expired/invalid token without a refresh is
                        # futile (matches Invoke-GraphWithRetry, which also omits 401)
                        $isRetryable = ($statusCode -eq 429) -or ($statusCode -ge 500 -and $statusCode -lt 600)
                        if ($isRetryable -and $attempt -lt $maxAttempts) {
                            $delay = $baseDelay * [Math]::Pow(2, $attempt - 1)
                            if ($statusCode -eq 429 -and $_.Exception.Response.Headers) {
                                try {
                                    $raHeader = $_.Exception.Response.Headers | Where-Object { $_.Key -eq 'Retry-After' }
                                    if ($raHeader.Value) {
                                        $parsed = [int]($raHeader.Value | Select-Object -First 1)
                                        if ($parsed -gt 0) { $delay = $parsed }
                                    }
                                } catch { }
                            }
                            $delay = [Math]::Min($delay, 60)
                            Start-Sleep -Seconds $delay
                            continue
                        }
                        $safeMsg = "$($_.Exception.Message)" -replace '(Bearer\s+)[A-Za-z0-9\-_\.]{20,}','$1[REDACTED]' -replace '(eyJ[A-Za-z0-9\-_=]{10,}\.[A-Za-z0-9\-_=]+\.[A-Za-z0-9\-_=]*)','[REDACTED-JWT]'
                        Write-Error "[$ReportName] $safeMsg (after $attempt attempt(s))"
                        # Exit emitting NOTHING. A bare $null here is pipeline OUTPUT: the
                        # collector counted it as a row, so a failed download looked loaded
                        # and was never retried sequentially.
                        return
                    }
                }
            }

            $pool = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspacePool(1, $MaxParallel)
            $pool.Open()
            try {
                $jobs = [System.Collections.Generic.List[hashtable]]::new()
                foreach ($def in $reportDefs) {
                    $ps = [System.Management.Automation.PowerShell]::Create().AddScript($downloadBlock)
                    $ps.AddParameter("ReportName", $def[1]) | Out-Null
                    $ps.AddParameter("Period",     $ReportPeriod) | Out-Null
                    $ps.AddParameter("HasPeriod",  $def[2]) | Out-Null
                    $ps.AddParameter("Token",      $graphToken) | Out-Null
                    $ps.AddParameter("BaseUri",    $script:GraphReportsBaseUri) | Out-Null
                    $ps.RunspacePool = $pool
                    $jobs.Add(@{
                        VarName  = $def[0]
                        Instance = $ps
                        Handle   = $ps.BeginInvoke()
                    })
                }

                foreach ($job in $jobs) {
                    try {
                        $result = $job.Instance.EndInvoke($job.Handle)
                        $flat = [System.Collections.Generic.List[object]]::new()
                        foreach ($item in $result) {
                            # Skip null output items: a failure path that leaks $null into the
                            # stream must not count as downloaded rows (belt-and-braces with
                            # the explicit no-output return in the download block)
                            if ($null -eq $item) { continue }
                            if ($item -is [System.Array]) {
                                foreach ($sub in $item) { if ($null -ne $sub) { [void]$flat.Add($sub) } }
                            } else {
                                [void]$flat.Add($item)
                            }
                        }
                        # Zero rows here is ambiguous (failure vs genuinely empty) -- mark $null
                        # so the sequential retry below decides authoritatively via the
                        # Download-GraphReport contract ($null=failed, @()=successfully empty)
                        # and overwrites this provisional status.
                        $reportResults[$job.VarName] = if ($flat.Count -gt 0) { $flat.ToArray() } else { $null }
                        $reportLoadStatus[$job.VarName] = ($flat.Count -gt 0)
                        $rsErrors = $job.Instance.Streams.Error
                        if ($rsErrors -and $rsErrors.Count -gt 0) {
                            foreach ($rsErr in $rsErrors) {
                                Write-Log "Parallel download error for $($job.VarName): $(Hide-GraphSecret $rsErr.Exception.Message)" -Level WARN
                            }
                        }
                    } catch {
                        Write-Log "Runspace error for $($job.VarName): $(Hide-GraphSecret $_.Exception.Message)" -Level WARN
                        $reportResults[$job.VarName] = $null
                        $reportLoadStatus[$job.VarName] = $false
                    }
                    $job.Instance.Dispose()
                }
            } finally {
                $pool.Close()
                $pool.Dispose()
            }

            # Retry failed reports sequentially. NOTE: $reportResults must contain only
            # report VarName keys at this point -- ReportLoadStatus is added just before
            # return; inserting it earlier would break the $defByVar lookup below.
            $failedReports = @($reportResults.Keys | Where-Object { $null -eq $reportResults[$_] })
            if ($failedReports.Count -gt 0) {
                Write-Host "    $($failedReports.Count) report(s) failed - retrying sequentially ..." -ForegroundColor Yellow
                Write-Log "$($failedReports.Count) parallel report(s) failed, retrying: $($failedReports -join ', ')" -Level WARN
                $defByVar = @{}
                foreach ($def in $reportDefs) { $defByVar[$def[0]] = $def }

                foreach ($varName in $failedReports) {
                    $def = $defByVar[$varName]
                    $retryResult = if ($def[2]) {
                        Download-GraphReport -ReportName $def[1] -Period $ReportPeriod
                    } else {
                        Download-GraphReportNoPeriod -ReportName $def[1]
                    }
                    # Download-GraphReport contract: $null = download failed, @() = downloaded OK
                    # but the report is genuinely empty. Only $null counts as a failure here.
                    if ($null -ne $retryResult) {
                        $reportResults[$varName] = @($retryResult)
                        $reportLoadStatus[$varName] = $true
                        Write-Log "  Retry succeeded for $varName : $(@($retryResult).Count) rows"
                    } else {
                        $reportResults[$varName] = @()
                        $reportLoadStatus[$varName] = $false
                        Write-Log "  Retry also failed for $varName - report data will be missing" -Level WARN
                        if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("$($def[1]) report - download failed after retry") }
                    }
                }
            }

            foreach ($def in $reportDefs) {
                if ($failedReports -contains $def[0]) { continue }
                [int]$count = @($reportResults[$def[0]]).Count
                if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
                    Write-Verbose -Message "    $($def[1]) : $count rows"
                } else {
                    Write-Host "    $($def[1]) : $count rows" -ForegroundColor DarkGreen
                }
            }

            $parallelSuccess = $true
        }
    } catch {
        Write-Log "Parallel download setup failed" -Level WARN -ErrorRecord $_
        Write-Host "  Parallel download setup failed: $($_.Exception.Message)" -ForegroundColor Yellow
        $fallbackReason = 'the parallel download setup failed'
    }

    if (-not $parallelSuccess) {
        Write-Host "  Falling back to sequential downloads: $fallbackReason ..." -ForegroundColor Yellow
        Write-Log "Falling back to sequential report downloads: $fallbackReason" -Level WARN
        $reportResults["activeUserDetail"]   = Download-GraphReport -ReportName "getOffice365ActiveUserDetail"   -Period $ReportPeriod
        $reportResults["m365AppDetail"]      = Download-GraphReport -ReportName "getM365AppUserDetail"           -Period $ReportPeriod
        $reportResults["emailActivity"]      = Download-GraphReport -ReportName "getEmailActivityUserDetail"     -Period $ReportPeriod
        $reportResults["teamsActivity"]      = Download-GraphReport -ReportName "getTeamsUserActivityUserDetail"  -Period $ReportPeriod
        $reportResults["oneDriveActivity"]   = Download-GraphReport -ReportName "getOneDriveActivityUserDetail"  -Period $ReportPeriod
        $reportResults["sharePointActivity"] = Download-GraphReport -ReportName "getSharePointActivityUserDetail" -Period $ReportPeriod
        $reportResults["mailboxUsage"]       = Download-GraphReport -ReportName "getMailboxUsageDetail"           -Period $ReportPeriod
        $reportResults["emailAppUsage"]      = Download-GraphReport -ReportName "getEmailAppUsageUserDetail"      -Period $ReportPeriod
        $reportResults["oneDriveUsage"]      = Download-GraphReport -ReportName "getOneDriveUsageAccountDetail"   -Period $ReportPeriod
        $reportResults["teamsDeviceUsage"]   = Download-GraphReport -ReportName "getTeamsDeviceUsageUserDetail"   -Period $ReportPeriod
        $reportResults["activations"]        = Download-GraphReportNoPeriod -ReportName "getOffice365ActivationsUserDetail"

        foreach ($rptName in @('activeUserDetail','m365AppDetail','emailActivity','teamsActivity','oneDriveActivity','sharePointActivity','mailboxUsage','emailAppUsage','oneDriveUsage','teamsDeviceUsage','activations')) {
            # Overwrite any stale parallel-path status: sequential results are authoritative here
            $reportLoadStatus[$rptName] = ($null -ne $reportResults[$rptName])
            if ($null -eq $reportResults[$rptName] -and $null -ne $SkippedWarnings) {
                [void]$SkippedWarnings.Add("$rptName report - download failed")
            }
        }
    }

    $dlStopwatch.Stop()
    $dlMode = if ($parallelSuccess) { "parallel (max $MaxParallel)" } else { "sequential" }

    # Register item 68: a report whose columns cannot be read counts as not downloaded from here on. It stands before the lines
    # below that say which reports arrived, so they speak of a dropped report as unavailable.
    $unreadableReports = Set-LoaReportReadability -Reports $reportResults -LoadStatus $reportLoadStatus -SkippedWarnings $SkippedWarnings
    if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
        # Colleague report-download results: use the collector's authoritative status,
        # including successful empty reports and results recovered by sequential retries.
        $_consoleDownloaded = 0
        foreach ($_consoleDef in $reportDefs) {
            $_consoleName = Get-LoaReportLabel -ReportName $_consoleDef[0]
            if ($reportLoadStatus[$_consoleDef[0]] -eq $true) {
                $_consoleDownloaded++
                $_consoleCount = @($reportResults[$_consoleDef[0]]).Count
                $_consoleMessage = "Downloaded: $_consoleName - $_consoleCount row(s)"
                Write-Host "    $_consoleMessage" -ForegroundColor DarkGreen
                Write-Log -Message $_consoleMessage
            } else {
                $_consoleMessage = "Report unavailable: $_consoleName - related activity data is incomplete."
                Write-Host "    WARNING: $_consoleMessage" -ForegroundColor Yellow
                Write-Log -Message $_consoleMessage -Level WARN
            }
        }
        Write-Host "  Usage reports downloaded: $_consoleDownloaded / $($reportDefs.Count)" -ForegroundColor DarkGreen
        # End colleague report-download results.
    }
    if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
        Write-Verbose -Message "  Downloaded $($reportDefs.Count) reports in $([math]::Round($dlStopwatch.Elapsed.TotalSeconds, 1))s ($dlMode)"
    } else {
        Write-Host "  Downloaded $($reportDefs.Count) reports in $([math]::Round($dlStopwatch.Elapsed.TotalSeconds, 1))s ($dlMode)" -ForegroundColor Green
    }
    Write-Log "Report downloads completed in $([math]::Round($dlStopwatch.Elapsed.TotalSeconds, 1))s ($dlMode)"

    # Ensure all entries are arrays (not $null)
    foreach ($key in @($reportResults.Keys)) {
        if ($null -eq $reportResults[$key]) { $reportResults[$key] = @() }
    }

    # ── Copilot usage report (v1.0 GA — migrated off the beta endpoint; response
    # schema is identical field-for-field, verified against Microsoft's copilot
    # extensibility API docs) ──
    $copilotUsageDetail = @()
    $copilotUsageLoaded = $false
    $copilotTempFile = $null
    try {
        Write-Host "  Downloading Copilot usage report ..." -ForegroundColor DarkGreen
        $copilotTempFile = Join-Path $env:TEMP "copilotUsageDetail_$((Get-Date).ToString('yyyyMMdd_HHmmss')).csv"
        $copilotUri = "https://graph.microsoft.com/v1.0/copilot/reports/getMicrosoft365CopilotUsageUserDetail(period='$ReportPeriod')"
        Invoke-GraphWithRetry -Method GET -Uri $copilotUri -OutputFilePath $copilotTempFile
        $copilotRaw = [System.IO.File]::ReadAllText($copilotTempFile)
        if ($copilotRaw.Length -gt 0 -and $copilotRaw[0] -eq [char]0xFEFF) { $copilotRaw = $copilotRaw.Substring(1) }

        Write-Log "Copilot CSV raw size: $($copilotRaw.Length) chars"

        $copilotTrimmed = $copilotRaw.TrimStart()
        if ($copilotTrimmed.Length -gt 0 -and $copilotTrimmed[0] -eq '{') {
            Write-Log "Copilot response is JSON - remapping camelCase fields"
            $copilotJson = ConvertFrom-Json $copilotRaw
            $copilotUsageDetail = @($copilotJson.value | ForEach-Object {
                [PSCustomObject]@{
                    'Report Refresh Date'                        = $_.reportRefreshDate
                    'Report Period'                              = @($_.copilotActivityUserDetailsByPeriod)[0].reportPeriod
                    'User Principal Name'                        = $_.userPrincipalName
                    'Display Name'                               = $_.displayName
                    'Last Activity Date'                         = $_.lastActivityDate
                    'Microsoft Teams Copilot Last Activity Date' = $_.microsoftTeamsCopilotLastActivityDate
                    'Word Copilot Last Activity Date'            = $_.wordCopilotLastActivityDate
                    'Excel Copilot Last Activity Date'           = $_.excelCopilotLastActivityDate
                    'PowerPoint Copilot Last Activity Date'      = $_.powerPointCopilotLastActivityDate
                    'Outlook Copilot Last Activity Date'         = $_.outlookCopilotLastActivityDate
                    'OneNote Copilot Last Activity Date'         = $_.oneNoteCopilotLastActivityDate
                    'Loop Copilot Last Activity Date'            = $_.loopCopilotLastActivityDate
                    'Copilot Chat Last Activity Date'            = $_.copilotChatLastActivityDate
                }
            })
        } else {
            $copilotLines = $copilotRaw -split "`n", 2
            if ($copilotLines.Count -ge 2) {
                $headerLine = $copilotLines[0].TrimEnd("`r")
                $hdrs = [System.Collections.Generic.List[string]]::new()
                $current = [System.Text.StringBuilder]::new()
                $inQuotes = $false
                foreach ($ch in $headerLine.ToCharArray()) {
                    if ($ch -eq '"') { $inQuotes = !$inQuotes; [void]$current.Append($ch) }
                    elseif ($ch -eq ',' -and -not $inQuotes) { [void]$hdrs.Add($current.ToString()); [void]$current.Clear() }
                    else { [void]$current.Append($ch) }
                }
                if ($current.Length -gt 0) { [void]$hdrs.Add($current.ToString()) }

                $seen = @{}
                for ($hi = 0; $hi -lt $hdrs.Count; $hi++) {
                    $bare = $hdrs[$hi].Trim('"')
                    if ($seen.ContainsKey($bare)) {
                        $seen[$bare]++
                        $hdrs[$hi] = "`"${bare}_$($seen[$bare])`""
                        Write-Log "Copilot CSV: deduplicated column '$bare' -> '${bare}_$($seen[$bare])'" -Level INFO
                    } else {
                        $seen[$bare] = 1
                    }
                }
                $copilotRaw = ($hdrs -join ',') + "`n" + $copilotLines[1]
            }
            $copilotUsageDetail = @($copilotRaw | ConvertFrom-Csv)
        }
        Remove-Item $copilotTempFile -Force -ErrorAction SilentlyContinue
        $copilotUsageLoaded = $true
        if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
            Write-Host "    Downloaded: Copilot usage - $(@($copilotUsageDetail).Count) row(s)" -ForegroundColor DarkGreen
        } else {
            Write-Host "    getMicrosoft365CopilotUsageUserDetail : $(@($copilotUsageDetail).Count) rows" -ForegroundColor DarkGreen
        }
    } catch {
        if ($copilotTempFile) { Remove-Item $copilotTempFile -Force -ErrorAction SilentlyContinue }
        Write-Log "Copilot usage report download failed" -Level WARN -ErrorRecord $_
        Write-Host "    Copilot usage report unavailable: $($_.Exception.Message)" -ForegroundColor Yellow
        if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("Copilot usage report - $($_.Exception.Message)") }
    }

    $reportResults["copilotUsage"] = $copilotUsageDetail
    $reportResults["copilotUsageLoaded"] = $copilotUsageLoaded
    $reportLoadStatus["copilotUsage"] = $copilotUsageLoaded

    # ── Copilot adoption trend (tenant-level daily aggregate, NOT per-user) ──
    $copilotTrend = Get-CopilotAdoptionTrend -ReportPeriod $ReportPeriod -SkippedWarnings $SkippedWarnings
    $reportResults["copilotTrend"] = $copilotTrend.TrendRows
    $reportResults["copilotTrendLoaded"] = $copilotTrend.TrendLoaded
    $reportLoadStatus["copilotTrend"] = $copilotTrend.TrendLoaded

    # Per-report download status for the orchestrator's AvailableData gate
    # (Get-AvailableDataTokens) -- lets downstream consumers distinguish a failed
    # download from a legitimately empty report.
    $reportResults["ReportLoadStatus"] = $reportLoadStatus
    # Which reports the column check dropped, and for which columns (empty when none). The orchestrator stops the run on a core
    # activity report in it; a report that merely failed to download is never in it.
    $reportResults["UnreadableReports"] = $unreadableReports

    return $reportResults
}

function Get-CopilotAdoptionTrend {
    <#
    .SYNOPSIS
        Downloads the tenant-level Microsoft 365 Copilot adoption trend (daily
        enabled/active user counts, tenant-wide and per-app) and flattens it into
        one row per day.
    .DESCRIPTION
        GET v1.0/copilot/reports/getMicrosoft365CopilotUserCountTrend(period=...) --
        a tenant-wide aggregate, distinct from getMicrosoft365CopilotUsageUserDetail
        (per-user). Soft-fails the same way the per-user Copilot report does: a
        download/permission failure returns TrendLoaded=$false and an empty row set
        rather than throwing, so callers can simply omit the trend chart on a run
        where this call fails.
    .PARAMETER ReportPeriod
        D7, D30, D90, or D180.
    .PARAMETER SkippedWarnings
        Reference to the skipped-data warnings list for reporting failures.
    .OUTPUTS
        Hashtable: @{ TrendRows = [PSCustomObject[]]; TrendLoaded = [bool] }.
        TrendRows is sorted ascending by date, one row per day.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$ReportPeriod,
        [System.Collections.Generic.List[string]]$SkippedWarnings
    )

    # dd/MM/yyyy display date from an ISO report date, tolerant of unparseable input.
    function ConvertTo-TrendDateDisplay([string]$IsoDate) {
        try {
            [datetime]::Parse($IsoDate, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind).ToString('dd/MM/yyyy')
        } catch { $IsoDate }
    }

    $trendTempFile = $null
    try {
        Write-Host "  Downloading Copilot adoption trend ..." -ForegroundColor DarkGreen
        # The v1.0 copilot endpoints serve this report as CSV ONLY -- requesting
        # $format=application/json is rejected with 400 "JSON format is not supported"
        # (probe-verified against a live tenant 2026-07-13; the Learn page's JSON example
        # is ahead of the service). Mirror the working getMicrosoft365CopilotUsageUserDetail
        # pattern above: no $format, download to a temp file, then sniff JSON-vs-CSV so a
        # future service-side JSON rollout keeps working without another code change.
        $trendTempFile = Join-Path $env:TEMP "copilotTrend_$((Get-Date).ToString('yyyyMMdd_HHmmss')).csv"
        $trendUri = "https://graph.microsoft.com/v1.0/copilot/reports/getMicrosoft365CopilotUserCountTrend(period='$ReportPeriod')"
        Invoke-GraphWithRetry -Method GET -Uri $trendUri -OutputFilePath $trendTempFile

        $trendRaw = [System.IO.File]::ReadAllText($trendTempFile)
        if ($trendRaw.Length -gt 0 -and $trendRaw[0] -eq [char]0xFEFF) { $trendRaw = $trendRaw.Substring(1) }
        Remove-Item $trendTempFile -Force -ErrorAction SilentlyContinue

        $trendRows = @()
        $trendTrimmed = $trendRaw.TrimStart()
        if ($trendTrimmed.Length -gt 0 -and $trendTrimmed[0] -eq '{') {
            # JSON body (camelCase API field names, nested value[0].adoptionByDate)
            $trendResponse = ConvertFrom-Json $trendRaw
            $periodEntry = @($trendResponse.value) | Select-Object -First 1
            $byDate = if ($periodEntry) { @($periodEntry.adoptionByDate) | Where-Object { $_ } | Sort-Object reportDate } else { @() }
            $trendRows = @(foreach ($day in $byDate) {
                [PSCustomObject]@{
                    'Report Date'                = ConvertTo-TrendDateDisplay $day.reportDate
                    'Any App Enabled Users'      = [int]$day.anyAppEnabledUsers
                    'Any App Active Users'       = [int]$day.anyAppActiveUsers
                    'Teams Enabled Users'        = [int]$day.microsoftTeamsEnabledUsers
                    'Teams Active Users'         = [int]$day.microsoftTeamsActiveUsers
                    'Word Enabled Users'         = [int]$day.wordEnabledUsers
                    'Word Active Users'          = [int]$day.wordActiveUsers
                    'Excel Enabled Users'        = [int]$day.excelEnabledUsers
                    'Excel Active Users'         = [int]$day.excelActiveUsers
                    'PowerPoint Enabled Users'   = [int]$day.powerPointEnabledUsers
                    'PowerPoint Active Users'    = [int]$day.powerPointActiveUsers
                    'Outlook Enabled Users'      = [int]$day.outlookEnabledUsers
                    'Outlook Active Users'       = [int]$day.outlookActiveUsers
                    'OneNote Enabled Users'      = [int]$day.oneNoteEnabledUsers
                    'OneNote Active Users'       = [int]$day.oneNoteActiveUsers
                    'Loop Enabled Users'         = [int]$day.loopEnabledUsers
                    'Loop Active Users'          = [int]$day.loopActiveUsers
                    'Copilot Chat Enabled Users' = [int]$day.copilotChatEnabledUsers
                    'Copilot Chat Active Users'  = [int]$day.copilotChatActiveUsers
                }
            })
        } else {
            # CSV body ('Report Refresh Date,Report Date,Microsoft Teams Enabled Users,...'
            # -- live-captured header). Rows arrive NEWEST-FIRST; ISO dates sort
            # lexicographically == chronologically, so a plain string sort suffices.
            # 'Report Refresh Date' / 'Report Period' are service metadata, not part of
            # the TrendRows contract.
            $csvDays = @($trendRaw | ConvertFrom-Csv) | Where-Object { $_.'Report Date' } | Sort-Object 'Report Date'
            $trendRows = @(foreach ($day in $csvDays) {
                [PSCustomObject]@{
                    'Report Date'                = ConvertTo-TrendDateDisplay $day.'Report Date'
                    'Any App Enabled Users'      = [int]$day.'Any App Enabled Users'
                    'Any App Active Users'       = [int]$day.'Any App Active Users'
                    'Teams Enabled Users'        = [int]$day.'Microsoft Teams Enabled Users'
                    'Teams Active Users'         = [int]$day.'Microsoft Teams Active Users'
                    'Word Enabled Users'         = [int]$day.'Word Enabled Users'
                    'Word Active Users'          = [int]$day.'Word Active Users'
                    'Excel Enabled Users'        = [int]$day.'Excel Enabled Users'
                    'Excel Active Users'         = [int]$day.'Excel Active Users'
                    'PowerPoint Enabled Users'   = [int]$day.'PowerPoint Enabled Users'
                    'PowerPoint Active Users'    = [int]$day.'PowerPoint Active Users'
                    'Outlook Enabled Users'      = [int]$day.'Outlook Enabled Users'
                    'Outlook Active Users'       = [int]$day.'Outlook Active Users'
                    'OneNote Enabled Users'      = [int]$day.'OneNote Enabled Users'
                    'OneNote Active Users'       = [int]$day.'OneNote Active Users'
                    'Loop Enabled Users'         = [int]$day.'Loop Enabled Users'
                    'Loop Active Users'          = [int]$day.'Loop Active Users'
                    'Copilot Chat Enabled Users' = [int]$day.'Copilot Chat Enabled Users'
                    'Copilot Chat Active Users'  = [int]$day.'Copilot Chat Active Users'
                }
            })
        }

        if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
            Write-Host "    Downloaded: Copilot adoption trend - $($trendRows.Count) day(s)" -ForegroundColor DarkGreen
        } else {
            Write-Host "    getMicrosoft365CopilotUserCountTrend : $($trendRows.Count) day(s)" -ForegroundColor DarkGreen
        }
        return @{ TrendRows = $trendRows; TrendLoaded = $true }
    } catch {
        if ($trendTempFile) { Remove-Item $trendTempFile -Force -ErrorAction SilentlyContinue }
        # Include the Graph error response body when present: the original 400 sat
        # undiagnosed for two runs because only the status code was logged while the
        # actual cause ("JSON format is not supported") was in ErrorDetails.Message.
        $trendErrBody = if ($_.ErrorDetails -and $_.ErrorDetails.Message) { Hide-GraphSecret $_.ErrorDetails.Message } else { $null }
        $trendErrSuffix = if ($trendErrBody) { " -- Graph error body: $trendErrBody" } else { "" }
        Write-Log "Copilot adoption trend download failed$trendErrSuffix" -Level WARN -ErrorRecord $_
        Write-Host "    Copilot adoption trend unavailable: $($_.Exception.Message)" -ForegroundColor Yellow
        if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("Copilot adoption trend - $($_.Exception.Message)") }
        return @{ TrendRows = @(); TrendLoaded = $false }
    }
}

function Get-RowActivityScore {
    <#
    .SYNOPSIS
        Computes a numeric activity score for a report row by summing all parseable numeric property values.
        Used by Build-UPNLookup to prefer higher-activity rows on duplicate UPN collisions.
    #>
    param (
        [PSCustomObject]$Row,
        [string]$UPNColumn
    )
    [decimal]$score = 0
    foreach ($prop in $Row.PSObject.Properties) {
        if ($prop.Name -eq $UPNColumn) { continue }
        $val = $prop.Value
        if ($null -ne $val) {
            [decimal]$num = 0
            if ([decimal]::TryParse($val.ToString(), [System.Globalization.NumberStyles]::Any, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$num)) {
                $score += [math]::Abs($num)
            }
        }
    }
    return $score
}

function Build-UPNLookup {
    <#
    .SYNOPSIS
        Builds a case-insensitive hashtable from report data, keyed by UPN.
        On duplicate UPNs (shared mailboxes, renamed accounts), prefers the row
        with the higher numeric activity score instead of silently using the last row.
    .PARAMETER UseScoredTiebreak
        Whether duplicate UPNs should be resolved via Get-RowActivityScore. Defaults
        to $true for genuine workload-activity reports (Email/Teams/OneDrive/SharePoint/
        Mailbox/EmailApp/ODUsage/TeamsDevice/CopilotUsage), where summing numeric activity
        counts is a meaningful tiebreak. Non-activity reports (activeUserDetail,
        m365AppDetail) carry unrelated numeric-like columns (license-assignment flags,
        boolean app-usage indicators) that have nothing to do with "how active is this
        user" -- scoring on them could pick the wrong row on a collision for reasons
        unrelated to activity. Callers processing those reports should pass
        -UseScoredTiebreak:$false, which falls back to simple first-row-wins.
    #>
    param (
        [array]$Data,
        [string]$UPNColumn = 'User Principal Name',
        [bool]$UseScoredTiebreak = $true
    )
    $ht = @{}
    if (-not $Data -or $Data.Count -eq 0) { return $ht }
    $firstRow = $Data[0]
    if ($firstRow -and $UPNColumn -notin $firstRow.PSObject.Properties.Name) {
        $actualCols = ($firstRow.PSObject.Properties.Name | Select-Object -First 3) -join ', '
        Write-Warning "    Report missing expected column '$UPNColumn' (first cols: $actualCols). Skipping $($Data.Count) rows."
        return $ht
    }
    foreach ($row in $Data) {
        if ($null -eq $row) { continue }
        $upn = $row.$UPNColumn
        if ($upn) {
            $upnKey = $upn.ToString().Trim().ToLower()
            if ($ht.ContainsKey($upnKey)) {
                if ($UseScoredTiebreak) {
                    $existingScore = Get-RowActivityScore -Row $ht[$upnKey] -UPNColumn $UPNColumn
                    $newScore      = Get-RowActivityScore -Row $row -UPNColumn $UPNColumn
                    if ($newScore -gt $existingScore) {
                        $ht[$upnKey] = $row
                        Write-Log "Duplicate UPN '$upnKey' in report (column '$UPNColumn') -- kept higher-activity row (score $newScore > $existingScore)" -Level WARN
                    } else {
                        Write-Log "Duplicate UPN '$upnKey' in report (column '$UPNColumn') -- kept existing row (score $existingScore >= $newScore)" -Level WARN
                    }
                } else {
                    # Non-activity report (e.g. activeUserDetail, m365AppDetail): no
                    # activity-bearing columns to score against, so scoring would key
                    # off unrelated numeric-like fields (license flags, etc). Keep the
                    # first row encountered instead of silently overwriting with the last.
                    Write-Log "Duplicate UPN '$upnKey' in report (column '$UPNColumn') -- kept first row (non-activity report, scored tiebreak skipped)" -Level WARN
                }
            } else {
                $ht[$upnKey] = $row
            }
        }
    }
    return $ht
}

function Build-ReportLookups {
    <#
    .SYNOPSIS
        Builds all lookup hashtables from downloaded report data.
    .PARAMETER Reports
        Hashtable of report data arrays from Get-GraphReports.
    .OUTPUTS
        Hashtable of lookup tables keyed by name.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [hashtable]$Reports
    )

    Write-Host "`n[3/12] Indexing report data by UPN ..." -ForegroundColor Cyan
    Write-Log "[3/12] Indexing report data by UPN"

    $lookups = @{
        # activeUserDetail and m365AppDetail are non-activity reports (license flags /
        # boolean app-usage indicators, not genuine activity counts) -- scoring on their
        # columns would pick a duplicate-UPN winner for reasons unrelated to activity, so
        # they use simple first-row-wins instead of Get-RowActivityScore.
        ActiveUser   = Build-UPNLookup $Reports["activeUserDetail"] -UseScoredTiebreak:$false
        M365App      = Build-UPNLookup $Reports["m365AppDetail"] -UseScoredTiebreak:$false
        Email        = Build-UPNLookup $Reports["emailActivity"]
        Teams        = Build-UPNLookup $Reports["teamsActivity"]
        OneDrive     = Build-UPNLookup $Reports["oneDriveActivity"]
        SharePoint   = Build-UPNLookup $Reports["sharePointActivity"]
        Mailbox      = Build-UPNLookup $Reports["mailboxUsage"]
        EmailApp     = Build-UPNLookup $Reports["emailAppUsage"]
        ODUsage      = Build-UPNLookup $Reports["oneDriveUsage"] -UPNColumn 'Owner Principal Name'
        TeamsDevice  = Build-UPNLookup $Reports["teamsDeviceUsage"]
        CopilotUsage = Build-UPNLookup $Reports["copilotUsage"]
    }

    # M365 App report diagnostic logging
    if ($lookups.M365App.Count -gt 0) {
        $sampleRow  = ($lookups.M365App.GetEnumerator() | Select-Object -First 1).Value
        $sampleCols = @($sampleRow.PSObject.Properties.Name)
        Write-Log "M365 App report: $($lookups.M365App.Count) user(s), $($sampleCols.Count) columns"
        $expectedCol = 'Outlook (Windows)'
        if ($expectedCol -in $sampleCols) {
            $sampleVal = $sampleRow.$expectedCol
            Write-Log "  Column '$expectedCol' found - sample value: '$sampleVal'"
        } else {
            $outlookCols = @($sampleCols | Where-Object { $_ -match 'Outlook' })
            Write-Log "  Column '$expectedCol' NOT FOUND - Outlook-related: $($outlookCols -join ', ')" -Level WARN
        }
    }

    Write-Log "Lookup sizes: Email=$($lookups.Email.Count), Teams=$($lookups.Teams.Count), OneDrive=$($lookups.OneDrive.Count), SharePoint=$($lookups.SharePoint.Count), Mailbox=$($lookups.Mailbox.Count), EmailApp=$($lookups.EmailApp.Count), ODUsage=$($lookups.ODUsage.Count), TeamsDevice=$($lookups.TeamsDevice.Count), Copilot=$($lookups.CopilotUsage.Count)"

    # Activations: multiple rows per user (one per product type)
    $lkpActivations = @{}
    $activations = $Reports["activations"]
    $_actUPNCol = 'User Principal Name'
    # What the report as a whole can prove about an account WITHOUT a row (finding 36): whether the shared computer column is there
    # (never in an empty or failed report) and the rows that name nobody. Build-UserContext adds AllJoined, once per run.
    $activationsFeed = @{ HasSharedColumn = $false; NamelessRows = 0; AllJoined = $null }
    if ($activations -and $activations.Count -gt 0) {
        if ($_actUPNCol -notin $activations[0].PSObject.Properties.Name) {
            Write-Warning "    Activations report missing expected column '$_actUPNCol'."
        } else {
            $activationsFeed.HasSharedColumn = 'Activated On Shared Computer' -in $activations[0].PSObject.Properties.Name
            foreach ($row in $activations) {
                $upn = $row.$_actUPNCol
                if ([string]::IsNullOrWhiteSpace($upn)) { $activationsFeed.NamelessRows++; continue }
                $upnKey = $upn.ToString().Trim().ToLower()
                if (-not $lkpActivations.ContainsKey($upnKey)) {
                    $lkpActivations[$upnKey] = [System.Collections.Generic.List[PSCustomObject]]::new()
                }
                $lkpActivations[$upnKey].Add($row)
            }
        }
    }
    $lookups["Activations"] = $lkpActivations
    $lookups["ActivationsFeed"] = $activationsFeed

    return $lookups
}

Export-ModuleMember -Function Get-GraphReports, Build-UPNLookup, Build-ReportLookups, Get-CopilotAdoptionTrend, Get-LoaReportColumnRule, Test-LoaReportReadable, Get-LoaReportLabel, Set-LoaReportReadability, Get-LoaUnreadableCoreReportMessage
