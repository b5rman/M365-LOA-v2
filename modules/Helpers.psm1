# Helpers.psm1 - Utility functions and static data loading (Sections 2+3)
# Extracted verbatim from M365-LOA.ps1 lines 311-899

#region Utility Functions

function ConvertTo-CsvSafeValue {
    # Neutralize spreadsheet formula / DDE injection. A CSV cell whose first character is
    # = + - @ (or a leading control char) is evaluated as a formula when the file is opened
    # in Excel / Google Sheets -- a crafted Entra display name, department, or UPN like
    # '=cmd|...' or '@SUM(...)' becomes live code in the consultant's spreadsheet. Prefix
    # such a cell with a single quote so the spreadsheet renders it as literal text.
    # Leading +/- are left alone when the value is a valid number (legitimate negative/positive
    # amounts) so numeric columns the downstream post-processors parse are never corrupted;
    # = / @ / control chars never lead a real number, so they are always neutralized.
    #
    # Fullwidth Unicode variants (defense-in-depth, L1): a crafted display name using the
    # fullwidth forms U+FF1D (=), U+FF0B (+), U+FF0D (-), U+FF20 (@) renders visually
    # near-identical to the ASCII trigger characters above but was not caught by the
    # ASCII-only checks -- neutralize them too, via [char] codepoint literals (ASCII-only
    # source per house rules, never paste the fullwidth glyphs themselves). Fullwidth = and
    # @ mirror ASCII =/@ exactly (always dangerous). Fullwidth + and - deliberately do NOT
    # get the ASCII +/- numeric exemption below: [double]::TryParse does not recognize
    # fullwidth digit or sign characters under InvariantCulture or CurrentCulture, so a
    # fullwidth-signed value can never be a legitimate parsed number in the first place --
    # it must always neutralize, unconditionally.
    param([string]$Value)
    if ([string]::IsNullOrEmpty($Value)) { return $Value }
    $c = $Value[0]
    $danger = ($c -eq '=' -or $c -eq '@' -or $c -eq "`t" -or $c -eq "`r" -or $c -eq "`n" -or
               $c -eq [char]0xFF1D -or $c -eq [char]0xFF20 -or $c -eq [char]0xFF0B -or $c -eq [char]0xFF0D)
    if (-not $danger -and ($c -eq '+' -or $c -eq '-')) {
        $n = 0.0
        $styles = [System.Globalization.NumberStyles]::Any
        $isNum = [double]::TryParse($Value, $styles, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$n) -or
                 [double]::TryParse($Value, $styles, [System.Globalization.CultureInfo]::CurrentCulture, [ref]$n)
        $danger = -not $isNum
    }
    if ($danger) { return "'" + $Value }
    return $Value
}

function ConvertTo-CsvSafeRows {
    # Apply ConvertTo-CsvSafeValue to every string-typed property of each row, returning new
    # objects -- for the Export-Csv paths (SkuInventory / LicenseGroups / ServicePlanDetail)
    # which carry Entra-sourced group/SKU names. Non-string (numeric) properties pass through
    # untouched (a plain number is never a formula trigger).
    param([object[]]$Rows)
    if (-not $Rows) { return @() }
    foreach ($r in $Rows) {
        $h = [ordered]@{}
        foreach ($p in $r.PSObject.Properties) {
            $h[$p.Name] = if ($p.Value -is [string]) { ConvertTo-CsvSafeValue $p.Value } else { $p.Value }
        }
        [PSCustomObject]$h
    }
}

function ConvertTo-XlsxSafeRows {
    # Neutralize XLSX formula injection at the ImportExcel Export-Excel row-object export
    # path. Verified against the installed ImportExcel 7.8.10 source (Public/Export-Excel.ps1,
    # its per-row/per-property loop): `elseif ($v[0] -eq '=') { $ws.Cells[...].Formula =
    # ($v -replace '^=', '') }` -- ANY string property whose first character is '=' is
    # stored as a LIVE formula, unconditionally, with no parameter to opt out. Only ASCII '='
    # is a CONFIRMED live trigger in XLSX this way (unlike the CSV/Export-Csv path, where
    # Excel's own import parser additionally fires on a leading + - @ or control char -- see
    # ConvertTo-CsvSafeValue) -- ASCII +/-/@ are deliberately left untouched here, matching
    # that verified scope exactly (pinned by tests/Helpers.Tests.ps1).
    #
    # Fullwidth Unicode variants (defense-in-depth, L1): U+FF1D (=), U+FF0B (+), U+FF0D (-),
    # U+FF20 (@) are added as neutralization triggers alongside ASCII '=' even though only
    # ASCII '=' is confirmed live against the installed ImportExcel version -- a value that
    # passes through this sanitizer may also reach a CSV export elsewhere, other spreadsheet
    # tools opening this workbook, or a future ImportExcel release, and a fullwidth character
    # is not caught by the ASCII-only check above. Via [char] codepoint literals (ASCII-only
    # source per house rules, never paste the fullwidth glyphs themselves). This sanitizer has
    # no numeric-leading exemption for ANY of +/-/@ (ASCII or fullwidth) -- that exemption is
    # exclusive to ConvertTo-CsvSafeValue's ASCII +/- handling, so there is nothing to
    # preserve or extend here.
    # Returns NEW row objects (mirrors ConvertTo-CsvSafeRows's immutable per-row-copy shape)
    # rather than mutating the caller's original $Rows in place; non-string properties pass
    # through untouched, matching ConvertTo-CsvSafeRows's convention exactly.
    # Accepted residual (documented, not fixed): Export-Excel also auto-converts a
    # well-formed URI string into a live hyperlink -- that is a navigation convenience, not
    # code execution, and is out of scope for this formula-injection guard.
    param([Parameter(Mandatory)][AllowEmptyCollection()][array]$Rows)
    $safe = foreach ($r in $Rows) {
        $h = [ordered]@{}
        foreach ($p in $r.PSObject.Properties) {
            $v = $p.Value
            if ($v -is [string] -and $v.Length -gt 0 -and
                ($v[0] -eq '=' -or $v[0] -eq [char]0xFF1D -or $v[0] -eq [char]0xFF0B -or
                 $v[0] -eq [char]0xFF0D -or $v[0] -eq [char]0xFF20)) {
                $h[$p.Name] = "'" + $v
            } else {
                $h[$p.Name] = $v
            }
        }
        [PSCustomObject]$h
    }
    # ',@()' idiom (matches Get-AvailableDataTokens's own documented convention in this repo)
    # guarantees an array return even when $Rows has exactly one element -- a bare pipeline
    # assignment would otherwise collapse a single emitted object to a scalar.
    return , @($safe)
}

function ConvertTo-CsvLine {
    param (
        [PSCustomObject]$Row,
        [string[]]$Columns
    )
    $parts = [string[]]::new($Columns.Count)
    for ($i = 0; $i -lt $Columns.Count; $i++) {
        $val = $Row.($Columns[$i])
        if ($null -eq $val) {
            $parts[$i] = '""'
        } else {
            # Pin numeric/date cells to InvariantCulture so the CSV decimal separator is a
            # period regardless of host locale -- otherwise [decimal] cost columns render as
            # '1234,56' under nl-NL and the heatmap/remediation readers must culture-guess
            # (audit crit gap 3). Strings/other types are not IFormattable -> plain ToString().
            [string]$raw = if ($val -is [System.IFormattable]) { $val.ToString($null, [System.Globalization.CultureInfo]::InvariantCulture) } else { $val.ToString() }
            [string]$s = ConvertTo-CsvSafeValue $raw
            if ($s -match '[",\r\n]') {
                $parts[$i] = '"' + ($s -replace '"', '""') + '"'
            } else {
                $parts[$i] = $s
            }
        }
    }
    return $parts -join ','
}

function Write-Log {
    param(
        [string]$Message,
        [ValidateSet('INFO','WARN','ERROR','DEBUG')]
        [string]$Level = 'INFO',
        [System.Management.Automation.ErrorRecord]$ErrorRecord
    )
    # Skip DEBUG unless verbose logging is enabled
    if ($Level -eq 'DEBUG' -and -not $script:VerboseLog) { return }

    $stamp = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff')
    $entry = "[$stamp] [$Level] $Message"
    if ($ErrorRecord) {
        $entry += "`n  Exception : $($ErrorRecord.Exception.GetType().FullName): $($ErrorRecord.Exception.Message)"
        $entry += "`n  Category  : $($ErrorRecord.CategoryInfo.Category)"
        $entry += "`n  Target    : $($ErrorRecord.CategoryInfo.TargetName)"
        $entry += "`n  Line      : $($ErrorRecord.InvocationInfo.ScriptLineNumber)"
        $entry += "`n  Statement : $($ErrorRecord.InvocationInfo.Line.Trim())"
        $entry += "`n  Stack     :`n$($ErrorRecord.ScriptStackTrace)"
        $inner = $ErrorRecord.Exception.InnerException
        if ($inner) {
            $entry += "`n  Inner     : $($inner.GetType().FullName): $($inner.Message)"
        }
    }
    $entry = $entry -replace '(Bearer\s+)[A-Za-z0-9\-_\.]{20,}', '$1[REDACTED]'
    $entry = $entry -replace '(eyJ[A-Za-z0-9\-_]{10,}\.[A-Za-z0-9\-_]+\.[A-Za-z0-9\-_]*)', '[REDACTED-JWT]'
    if ($script:logFile) {
        try { Add-Content -Path $script:logFile -Value $entry -Encoding UTF8 -ErrorAction SilentlyContinue }
        catch { }
    }
}

function Initialize-LogFile {
    <#
    .SYNOPSIS
        Initializes the log file for the current run.
    .PARAMETER OutputFolder
        Directory where the log file will be created.
    .PARAMETER VerboseLog
        When set, enables DEBUG-level logging for detailed troubleshooting.
    #>
    param(
        [Parameter(Mandatory)]
        [string]$OutputFolder,
        [switch]$VerboseLog
    )
    if (-not (Test-Path $OutputFolder)) {
        New-Item -Path $OutputFolder -ItemType Directory -Force | Out-Null
    }
    $script:logFile    = Join-Path $OutputFolder "M365_OptimizationLog_$(Get-Date -Format 'yyyyMMdd_HHmmss').log"
    $script:VerboseLog = $VerboseLog.IsPresent

    # Write header
    Write-Log "==============================================================="
    Write-Log "M365 License Optimization Assessment"
    Write-Log "==============================================================="
    Write-Log "Run started: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')"
    Write-Log "PowerShell: $($PSVersionTable.PSVersion) ($($PSVersionTable.PSEdition))"
    Write-Log "OS: $([System.Environment]::OSVersion.VersionString)"
    Write-Log "Host: $($Host.Name) $($Host.Version)"
    Write-Log "Working directory: $(Get-Location)"
    Write-Log "Output folder: $OutputFolder"
    Write-Log "Verbose logging: $($VerboseLog.IsPresent)"
    Write-Log "Log file: $($script:logFile)"
    Write-Log "---------------------------------------------------------------"

    return $script:logFile
}

function New-RetryAttemptStopwatch {
    <#
    .SYNOPSIS
        Thin wrapper around [System.Diagnostics.Stopwatch]::StartNew(), used to mark
        the start of each individual attempt inside Invoke-GraphWithRetry. Exists
        purely as a mockable seam -- Pester cannot mock a static .NET method call
        directly.
    #>
    return [System.Diagnostics.Stopwatch]::StartNew()
}

function Get-RetryClockUtc {
    <#
    .SYNOPSIS
        The current UTC time, as Invoke-GraphWithRetry reads it after a failed attempt to count an HTTP-date Retry-After from. Exists purely as a
        mockable seam, like New-RetryAttemptStopwatch -- Pester cannot mock a static .NET property -- so a test can fix the instant, and move it
        between the attempt and the wait.
    #>
    [OutputType([datetime])]
    param()
    return [datetime]::UtcNow
}

function Get-GraphRetryAfterDelay {
    <#
    .SYNOPSIS
        The whole seconds a failed Graph response's Retry-After header asks for, or 0 when the response carries no usable one.
    .DESCRIPTION
        Two forms are read, the two RFC 9110 defines. A delay in seconds, digits alone (NumberStyles.None, invariant culture): a sign, a decimal
        point, text, an empty value, non-ASCII digits and a number too large for an Int32 all read as 0, and a header of 0 is 0. An HTTP-date in the
        IMF-fixdate form ('Fri, 20 Nov 2026 12:00:30 GMT'), counted from -Now: it is read as a DateTimeOffset with the 'r' format and the invariant
        culture, so neither the culture nor the machine's time zone changes how it reads (another zone than GMT, the obsolete RFC 850 and asctime
        forms and a wrong weekday are not read); the wait is the date minus -Now, rounded UP so it never ends before the date, and at least 1, so a
        date at or before -Now is 0; a date beyond the Int32 range is clamped to the largest Int32. Without a -Now there is nothing to count a date
        from and the answer is 0: this function never reads the clock, the caller passes its reading in. The header name is matched without regard
        to case.
        The caller applies its own back-off whenever the answer is not above 0.
        A real response's header collection hands over every date its HTTP stack can parse (RFC 850, asctime and a zone offset too) as the
        IMF-fixdate of the same instant, so such a date arrives in the one form read here (measured on pwsh 7.6.4 with a real HttpResponseMessage).
        Modelled on Get-AuditLogRetryAfterDelay and Get-AuditLogHttpDateDelay (AuditLogCollection.psm1), which the audit-log lane keeps for itself.
    .PARAMETER Response
        The failed request's response: an HttpResponseMessage, or any object whose Headers hold Key/Value pairs. $null, an object without a Headers
        collection and one with no Retry-After header give 0.
    .PARAMETER Now
        The clock reading the caller took after the failed attempt, converted with DateTime.ToUniversalTime(): a Kind Utc value is used as it is, a
        Kind Local value is converted from local time, and a Kind Unspecified value is read as LOCAL time too, never as UTC. Pass a UTC reading (as
        Get-RetryClockUtc gives) unless the machine's own zone is the one the reading was taken in. $null or omitted: a date gives 0.
    .OUTPUTS
        [int]
    #>
    [OutputType([int])]
    param($Response, [Nullable[datetime]]$Now)

    if ($null -eq $Response) { return 0 }
    $headerProperty = $Response.PSObject.Properties['Headers']
    if ($null -eq $headerProperty) { return 0 }
    foreach ($header in $headerProperty.Value) {
        if ($header.Key -ne 'Retry-After') { continue }
        $text = [string]($header.Value | Select-Object -First 1)
        $seconds = 0
        if ([int]::TryParse($text, [System.Globalization.NumberStyles]::None, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$seconds)) { return $seconds }
        if ($null -eq $Now) { return 0 }
        $at = [datetimeoffset]::MinValue
        # A DateTimeOffset parse of the 'r' format is GMT by definition: the offset comes out 0 whatever the style and whatever the machine's time zone
        # (measured on pwsh 7.6.4 in a UTC+01:00 zone with every style tried, AssumeLocal included), where [datetime]::TryParseExact returns Utc, Local or
        # Unspecified by style and is off by the zone's offset unless the styles are exactly right. AssumeUniversal says what is meant.
        if (-not [datetimeoffset]::TryParseExact($text, 'r', [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::AssumeUniversal, [ref]$at)) { return 0 }
        # $at.UtcDateTime is UTC whatever the zone; only -Now can arrive in another Kind, so it alone is converted (an Unspecified reading is read as local time).
        $waitSeconds = [math]::Ceiling(($at.UtcDateTime - $Now.ToUniversalTime()).TotalSeconds)
        if ($waitSeconds -lt 1) { return 0 }
        return [int][math]::Min($waitSeconds, [int]::MaxValue)
    }
    return 0
}

function Invoke-GraphWithRetry {
    <#
    .SYNOPSIS
        Calls Invoke-MgGraphRequest with exponential/Retry-After-aware retry on
        429/5xx. A Retry-After given in seconds or as an HTTP-date replaces the
        back-off (Get-GraphRetryAfterDelay); every wait is capped at 120 seconds.
    .PARAMETER MinRetryDelaySeconds
        Optional floor under the computed retry wait (exponential backoff or a
        server Retry-After header, whichever applies) -- never shortens a longer
        server-directed wait, only raises a shorter one. Default 0 (no floor,
        byte-identical to every existing call site). A caller that paces its own
        OUTER request cadence (e.g. SignInLogCollection.psm1, which targets a
        signIn-resource-specific Graph throttle tighter than this function's
        generic default backoff) needs this so an INTERNAL retry -- invisible to
        that outer pacing -- can't fire sooner than the outer floor allows.
    .PARAMETER LastAttemptStopwatch
        Optional [ref] the caller passes in; updated to a fresh running stopwatch at
        the start of EVERY internal attempt (first try and every retry), so by the
        time this function returns or throws, .Value marks the MOST RECENT attempt --
        not the first. Closes a gap in outer pacing (cubic finding, PR #91): a caller
        that marks its own pacing clock once before calling this function, then
        resumes it once this function returns, measures elapsed time from the CALL's
        start -- correct with zero internal retries, but wrong once retries occur,
        since the true last HTTP attempt fired later than the call's start (each
        retry wait already consumed time), making the outer caller think more time
        has passed than actually has since the last real request and under-pace the
        next one. Default $null (no-op, byte-identical for every other call site).
    #>
    param (
        [string]$Method = "GET",
        [string]$Uri,
        [string]$Body,
        [string]$ContentType,
        [string]$OutputFilePath,
        [string]$OutputType,
        [hashtable]$Headers,
        [int]$MaxRetries = 5,
        [int]$BaseDelaySeconds = 2,
        [double]$MinRetryDelaySeconds = 0,
        # No "= $null" default here -- PowerShell runs a [ref] parameter's default
        # expression through the same type-transformation pipeline as a supplied
        # argument, and $null cannot transform into a [ref], throwing
        # ArgumentTransformationMetadataException for every caller that omits this
        # parameter (i.e. all ~40 existing call sites). Omitting the default entirely
        # lets PowerShell's normal not-supplied-so-it's-$null behavior apply instead.
        [ref]$LastAttemptStopwatch,
        [switch]$RedactRequest
    )
    # The Graph SDK writes a never-completed Write-Progress record per request, which pins a
    # banner to the bottom of the console for the whole run (see the orchestrator's console
    # progress policy). Suppressing it HERE as well as at script scope is what lets the two
    # collectors that own a real progress bar re-enable progress for themselves without the
    # SDK's spam coming back with it: this assignment is function-scoped, so it shadows their
    # 'Continue' for the duration of the Graph call and restores it on return.
    $ProgressPreference = 'SilentlyContinue'
    $attempt = 0
    while ($true) {
        $attempt++
        if ($LastAttemptStopwatch) { $LastAttemptStopwatch.Value = New-RetryAttemptStopwatch }
        try {
            $params = @{ Method = $Method; Uri = $Uri }
            if ($Body)           { $params.Body           = $Body }
            if ($ContentType)    { $params.ContentType    = $ContentType }
            if ($OutputFilePath) { $params.OutputFilePath = $OutputFilePath }
            if ($OutputType)     { $params.OutputType     = $OutputType }
            if ($Headers)        { $params.Headers        = $Headers }
            return (Invoke-MgGraphRequest @params)
        } catch {
            $statusCode = $null
            if ($_.Exception.Response) {
                $statusCode = [int]$_.Exception.Response.StatusCode
            }
            $isRetryable = ($statusCode -eq 429) -or ($statusCode -ge 500 -and $statusCode -lt 600)
            if ($isRetryable -and $attempt -le $MaxRetries) {
                $retryAfter = $BaseDelaySeconds * [math]::Pow(2, $attempt - 1)
                # A Retry-After from the server replaces the back-off when it is usable: a whole number of seconds, or an HTTP-date counted from the
                # clock reading taken HERE, after the failed attempt, so the wait ends AT the date and the time the attempt itself took is not slept a
                # second time. The parser never reads the clock, and a header it cannot use (absent, text, a decimal, a date at or before now) answers 0,
                # which keeps the back-off above.
                $serverWait = Get-GraphRetryAfterDelay -Response $_.Exception.Response -Now (Get-RetryClockUtc)
                if ($serverWait -gt 0) { $retryAfter = $serverWait }
                if ($MinRetryDelaySeconds -gt 0) { $retryAfter = [math]::Max($retryAfter, $MinRetryDelaySeconds) }
                $retryAfter = [math]::Min($retryAfter, 120)
                $target = if ($RedactRequest) { 'a directory list' } else { $Uri }
                Write-Log "Graph API throttled/error ($statusCode) on $target - retry $attempt/$MaxRetries in ${retryAfter}s" -Level WARN
                Write-Host "    Graph API throttled/error ($statusCode) - retry $attempt/$MaxRetries in ${retryAfter}s ..." -ForegroundColor Yellow
                Start-Sleep -Seconds $retryAfter
            } else {
                throw
            }
        }
    }
}

# The most pages one Read-GraphListComplete follows. A policy or governance list is a page or two; the cap only stops a runaway
# next-link chain, and a read that hits it is reported as Partial, never as complete.
$script:GraphListMaxPages = 1000

function Get-LoaGraphFailureInfo {
    # Never return the body, arbitrary keys or values from a Graph error.
    param([System.Management.Automation.ErrorRecord]$ErrorRecord, [string]$ScopePattern)
    $info = @{
        Status = $null; ExceptionType = ''; BodyState = 'Absent'; BodyRead = $false
        BodySource = 'none'; BodyLength = 0; JsonStart = -1; Embedded = $false
        Code = ''; ErrorKeys = @(); InnerKeys = @(); NamesScope = $false
        NotAuthorized = $false; NestedJson = $false
    }
    if ($null -eq $ErrorRecord) { return $info }
    $ex = $ErrorRecord.Exception
    $info.ExceptionType = $ex.GetType().Name
    try {
        if ($null -ne $ex.Response.StatusCode) { $info.Status = [int]$ex.Response.StatusCode }
    } catch { $info.Status = $null }
    $body = if ($ErrorRecord.ErrorDetails) { [string]$ErrorRecord.ErrorDetails.Message } else { '' }
    if ($body) { $info.BodySource = 'error details' }
    elseif ($ex.Message) { $body = $ex.Message; $info.BodySource = 'exception message' }
    if (!$body) { return $info }
    $info.BodyLength = $body.Length
    $info.NamesScope = [bool]($ScopePattern -and $body -match $ScopePattern)
    $info.NotAuthorized = $body -match 'not authorized'

    # A Graph envelope starts on its own line after any SDK status and HTTP
    # headers. JSON embedded in prose can describe a failure for the probes,
    # but must never authorize the unsupported-group exception.
    $payload = [regex]::Replace($body, '(?m)^[ \t]*(?![Rr]esponse:)[a-zA-Z0-9_-]+:[^\r\n]*', {
        param($line)
        ' ' * $line.Length
    })
    $start = $payload.IndexOf('{')
    $info.JsonStart = $start
    if ($start -lt 0) { return $info }
    $info.BodyState = 'Invalid'
    $json = $payload.Substring($start).TrimEnd()
    $prefix = $payload.Substring(0,$start)
    $standalone = $prefix -match '(^|\n)[ \t]*\z'
    if (!$standalone) {
        # Legacy diagnostic wrappers (including "Response: ...") only.
        if ($prefix -match '[\[\]]' -or $json -notmatch '(?s)^(\{.*\})[^{}\[\]]*$') { return $info }
        $json = $Matches[1]
    }
    $info.Embedded = $body.Trim() -ne $json
    $doc = $null
    $options = [System.Text.Json.JsonDocumentOptions]::new()
    if ($options.PSObject.Properties['AllowDuplicateProperties']) { $options.AllowDuplicateProperties = $false }
    try {
        $doc = [System.Text.Json.JsonDocument]::Parse($json, $options)
        $parsed = $json | ConvertFrom-Json -AsHashtable -ErrorAction Stop
    } catch {
        if ($json -match '}\s*{') { $info.BodyState = 'Ambiguous' }
        return $info
    } finally { if ($null -ne $doc) { $doc.Dispose() } }
    $info.BodyRead = $true
    $info.BodyState = if ($standalone) { 'Parsed' } else { 'Ambiguous' }
    $info.Code = '(none)'
    $err = $parsed['error']
    if ($err -isnot [System.Collections.IDictionary]) { return $info }
    $info.ErrorKeys = @('code','innerError','message','target' | Where-Object { $err.Contains($_) })
    $inner = $err['innerError']
    if ($inner -is [System.Collections.IDictionary]) {
        $info.InnerKeys = @('client-request-id','date','request-id' | Where-Object { $inner.Contains($_) })
    }
    $info.NestedJson = $err['message'] -is [string] -and $err['message'].TrimStart().StartsWith('{')
    $code = $err['code']
    if ($code -is [string] -and $code.Trim()) {
        $info.Code = if ($code.Trim() -cmatch '^[A-Za-z0-9._-]{1,64}$') { $code.Trim() } else { '(not a label)' }
    }
    return $info
}

function Get-GraphFailureErrorCode {
    param([System.Management.Automation.ErrorRecord]$ErrorRecord)
    return (Get-LoaGraphFailureInfo -ErrorRecord $ErrorRecord).Code
}

function Get-LoaPimGroupReadState {
    # The collector and probe supply one entry per list. A skipped list stays missing.
    param([bool]$MailSecurityGroup, [System.Collections.IDictionary]$Reads)
    $complete = 0
    $unsupported = 0
    foreach ($kind in 'Eligibility','Assignment') {
        $read = $Reads[$kind]
        if ($null -eq $read) { continue }
        if ($read.Complete) { $complete++; continue }
        if ($read.Pages -eq 0 -and $read.ItemCount -eq 0 -and $read.Status -eq 400 -and
            $read.BodyState -eq 'Parsed' -and $read.ErrorCode -ceq 'ResourceTypeNotSupported') {
            $unsupported++
        }
    }
    if ($complete -eq 2) { return 'Complete' }
    if ($MailSecurityGroup -and $unsupported -eq 2) { return 'Unsupported' }
    return 'Incomplete'
}

# The run owns both successful and partial reads. A later consumer may use the
# first traversal's positives, but may not turn a partial result into an absence.
function Reset-LoaGroupMembershipState {
    param([string]$Access)
    $script:HiddenAccess = if ($Access -in 'Granted','Missing') { $Access } else { 'Unverified' }
    $script:MembershipWarningSent = $false
    $script:GroupVisibility = @{}
    $script:__groupMemberCache = @{}
    $script:MembershipReads = @{}
    $script:MembershipGaps = @{}
    $script:UnreadGroupMembers = @{}
    $script:PolicySizeFallback = @{}
    $script:MembershipSizes = @{}
    $script:StagedGroupMembers = @{}
}

# Call only on a projection that requested visibility. A returned null is
# ordinary, while an omitted property or failed lookup establishes nothing.
function Set-LoaGroupVisibility {
    param($Group)
    if (-not $Group.Id) { return }
    $present = if ($Group -is [Collections.IDictionary]) { $Group.Contains('visibility') }
               else { $null -ne $Group.PSObject.Properties['visibility'] }
    $class = 'Unresolved'
    if ($present) {
        if ($null -eq $Group.Visibility -or $Group.Visibility -in 'Public','Private') { $class = 'Ordinary' }
        elseif ($Group.Visibility -eq 'HiddenMembership') { $class = 'Hidden' }
    }
    $script:GroupVisibility[[string]$Group.Id] = $class
}

function Test-LoaMembershipUnavailable {
    param([string]$GroupId)
    if ($script:HiddenAccess -eq 'Granted') { return $false }
    if (-not $GroupId) { return $true }
    if (-not $script:GroupVisibility.ContainsKey($GroupId)) {
        $script:GroupVisibility[$GroupId] = 'Unresolved'
        try {
            $uri = 'v1.0/groups/' + [uri]::EscapeDataString($GroupId) + '?$select=id,visibility'
            $group = Invoke-GraphWithRetry -Method GET -Uri $uri -RedactRequest
            if ($group.Id -eq $GroupId) { Set-LoaGroupVisibility -Group $group }
        } catch { } # Reuse Unresolved for this run. No per-group diagnostic.
    }
    if ($script:GroupVisibility[$GroupId] -ne 'Ordinary') { $script:MembershipGaps[$GroupId] = $true; return $true }
    return $false
}

function Get-LoaMembershipWarning {
    param($Gaps, [int]$PricedPimAccounts, [switch]$EmptyInventory)
    if ($script:MembershipWarningSent) { return }
    $parts = [Collections.Generic.List[string]]::new()
    if ($script:HiddenAccess -ne 'Granted') {
        $status = if ($script:HiddenAccess -eq 'Missing') { 'is missing from this session' } else { 'could not be confirmed for this session' }
        $parts.Add("Member.Read.Hidden $status. Hidden group membership may be incomplete. After admin consent, run again in a new session.")
    }
    $groups = [Math]::Max([int]$Gaps.Groups, $script:MembershipGaps.Count)
    if ($groups) {
        $parts.Add("Membership could not be verified for $groups group(s). Conditional Access policies with unresolved inclusions: $([int]$Gaps.Inclusions). Unresolved exclusions: $([int]$Gaps.Exclusions).")
    }
    if ($Gaps.Pim) { $parts.Add('Directory-role PIM membership was incomplete.') }
    if ($Gaps.PimSchedule) { $parts.Add('PIM role schedules or principal types could not be verified completely.') }
    if (-not $EmptyInventory -and ($Gaps.Pim -or $Gaps.PimSchedule)) {
        $parts.Add("Priced Entra ID P2 downgrade assessments requiring review: $PricedPimAccounts.")
    }
    if ($parts.Count) {
        $script:MembershipWarningSent = $true
        return $parts -join ' '
    }
}

function Get-LoaListContinuation {
    param([string]$Start, [string]$Link)
    # Derive the trusted origin from the request, never from a continuation.
    try {
        $base = [uri]::new($Start, [UriKind]::RelativeOrAbsolute)
        if (-not $base.IsAbsoluteUri) {
            $environment = (Get-MgContext -ErrorAction Stop).Environment
            if (-not $environment) { return }
            $cloud = Get-MgEnvironment -Name $environment -ErrorAction Stop
            if ($cloud.Name -ne $environment) { return }
            $endpoint = $cloud.GraphEndpoint
            if ($endpoint -isnot [string]) { return }
            $base = [uri]::new([uri]::new($endpoint), $Start)
        }
        if ($Link -match '^(v1\.0|beta)/') { $Link = '/' + $Link }
        $next = [uri]::new($base, $Link)
        if ($base.Scheme -ne 'https' -or $next.Scheme -ne 'https' -or $next.UserInfo -or
            $next.Fragment -or $next.IdnHost -ne $base.IdnHost -or $next.Port -ne $base.Port) { return }
        return $next.AbsoluteUri
    } catch { return }
}

function Get-LoaGroupSize {
    param([string]$GroupId)
    if (-not $script:MembershipSizes.ContainsKey($GroupId)) {
        $size = $null
        if ($script:PolicySizeFallback.ContainsKey($GroupId) -or
            ($script:__groupMemberCache[$GroupId] -and $script:__groupMemberCache[$GroupId].Contains('[ALL_TENANT]'))) {
            # Legacy marker proves the threshold only.
            $size = 10001
        } else {
            try {
                $countUri = 'v1.0/groups/' + $GroupId + '/transitiveMembers/$count'
                $raw = Invoke-MgGraphRequest -Method GET -Uri $countUri -Headers @{ ConsistencyLevel = 'eventual' } -ErrorAction Stop
                if ($null -ne $raw -and [string]$raw -match '^[0-9]+$') { $size = [long]$raw }
            } catch { $size = $null }
        }
        $script:MembershipSizes[$GroupId] = $size
    }
    return $script:MembershipSizes[$GroupId]
}

function Get-LoaGroupReadEvidence {
    param([string]$GroupId, [switch]$Policy)
    $size = if ($Policy) { Get-LoaGroupSize $GroupId }
    $uri = 'v1.0/groups/' + $GroupId + '/transitiveMembers/microsoft.graph.user?$select=userPrincipalName&$top=999'
    $read = Read-GraphListComplete -Uri $uri -MembershipKey userPrincipalName
    $first = if ($read.Recovery -eq 'Recovered') { $read.FirstTraversal } else { $read }
    $members = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $original = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($pair in @(@{Read=$read;Set=$members},@{Read=$first;Set=$original})) {
        foreach ($item in $pair.Read.Items) {
            $name = $item.userPrincipalName
            if ($name -is [string] -and $name.Trim() -and $name.Trim() -ne '[ALL_TENANT]') { [void]$pair.Set.Add($name.Trim().ToLowerInvariant()) }
        }
    }
    $accessGap = Test-LoaMembershipUnavailable $GroupId
    return @{
        Members=$members; FirstMembers=$original; FirstCount=$first.FirstCount
        FirstComplete=($first.Complete -or $first.FailureReason -in 'CountShortfall','MembershipAccess')
        FirstCause=$first.FailureReason; Cause=$read.FailureReason; Recovery=$read.Recovery
        Complete=$read.Complete; AccessGap=$accessGap; Grant=$script:HiddenAccess
        Visibility=$script:GroupVisibility[$GroupId]; Large=($Policy -and $size -gt 10000)
    }
}

function Read-LoaCountedMembership {
    param([string]$Uri, [string]$Key, [int]$MaxPages)
    $cacheKey = "$Key|$Uri"
    if ($script:MembershipReads.ContainsKey($cacheKey)) { return $script:MembershipReads[$cacheKey] }
    $request = @{
        Uri = $Uri + '&$count=true'
        Headers = @{ ConsistencyLevel = 'eventual' }
        MaxPages = $MaxPages
    }
    # Count distinct, usable identities before any caller projects the result.
    # Only a well formed, terminal, short list warrants one fresh traversal.
    for ($pass = 1; $pass -le 2; $pass++) {
        $read = Read-GraphListComplete @request
        $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($item in $read.Items) {
            # A pipeline would unwrap a single-element array and falsely
            # validate an id which Get-GovId later rejects as a non-string.
            $identity = $null
            if ($item -is [Collections.IDictionary]) { $identity = $item[$Key] }
            elseif ($null -ne $item -and $item.PSObject.Properties[$Key]) { $identity = $item.PSObject.Properties[$Key].Value }
            if ($identity -isnot [string] -or -not $identity.Trim() -or $identity.Trim() -eq '[ALL_TENANT]' -or
                ($Key -eq 'id' -and $identity.Trim() -notmatch '^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$')) {
                if ($read.Complete) { $read.FailureReason = 'InvalidIdentity'; $read.Complete = $false }
                continue
            }
            [void]$seen.Add($identity.Trim())
        }
        $read.DistinctCount = $seen.Count
        $short = $null -ne $read.FirstCount -and $seen.Count -lt $read.FirstCount
        if ($pass -eq 1) {
            $result = $read
            $result.Recovery = 'None'
            if ($read.Pages -gt 0 -and $null -eq $read.FirstCount) {
                Write-Log 'Membership count unavailable. The number of returned members could not be verified.' -Level INFO
            }
            if ($read.Complete -and $null -ne $read.FirstCount -and $seen.Count -gt $read.FirstCount) {
                Write-Log "Membership count surplus ($($seen.Count) against $($read.FirstCount))." -Level WARN
            }
            if (-not $read.Complete -or -not $short) { break }
            $result.Complete = $false
            $result.FailureReason = 'CountShortfall'
            Write-Log "Membership count shortfall ($($seen.Count) of $($read.FirstCount)). Reading once more." -Level WARN
        } else {
            if ($read.Complete -and $null -ne $read.FirstCount -and -not $short) {
                $read.FirstTraversal = $result
                $result = $read
                $result.Recovery = 'Recovered'
            } else {
                # Additional observations belong to the diagnostic record only.
                $result.Recovery = if (-not $read.Complete) { $read.FailureReason } elseif ($short) { 'StillShort' } else { 'Unverified' }
                $result.SecondTraversal = $read
            }
        }
    }
    # A terminal page can still omit every hidden member. Record the gap
    # on the shared result so no later consumer sees a verified absence.
    if ($Key -eq 'userPrincipalName' -and $Uri -match '^v1\.0/groups/([^/]+)/' -and (Test-LoaMembershipUnavailable $Matches[1])) {
        if ($result.Complete) { $result.FailureReason = 'MembershipAccess' }
        $result.Complete = $false
    }
    if (-not $result.Complete -and $Key -eq 'userPrincipalName' -and $Uri -match '^v1\.0/groups/([^/]+)/') {
        $script:MembershipGaps[$Matches[1]] = $true
    }
    $script:MembershipReads[$cacheKey] = $result
    return $result
}

function Read-GraphListComplete {
    <#
    .SYNOPSIS
        Reads one Graph list to its last page and says whether it read ALL of it.
    .DESCRIPTION
        Evidence readers turn a list into "the tenant has none" or "the tenant has some", and an empty list is only an absence when
        every page was read and was well formed. So this reader never hands back a bare list: it asks for each page through
        Invoke-GraphWithRetry (GET; the first address as given, then each @odata.nextLink as given) and returns a hashtable:
          Items          [List[object]]  every item of every page read, kept even when a later page fails (what was read is positive evidence)
          Complete       [bool]          $true only when every page was read and well formed and the last page carried no next link
          FailureReason  [string]        '' when Complete; otherwise exactly one of
                           MissingScope   page 1 failed with HTTP 403
                           Error          page 1 failed with any other status, or with none
                           PagingFailure  a later page failed (any status)
                           MalformedPage  a page was $null, was not a dictionary, had no 'value' key or a 'value' that is not a list, or
                                          carried a next link that is not text. A null page and a page without 'value' are NOT empty
                                          pages: the Graph SDK has answered a list read with nothing at all (seen live, 2026-11-03).
                           Partial        the page cap was reached, or a next link pointed at an address already asked for
          Status         [int] or $null  the HTTP status of the failure, when it had one (read as Invoke-GraphWithRetry reads it)
          Pages          [int]           pages read successfully
          FailedPage     [int]           when not Complete, the 1-based number of the first page NOT read (Pages + 1); 0 when Complete
          ErrorCode      [string]        whether the failure carried a JSON error body: '' when it carried none (or nothing failed), else
                                          the body's error.code when it is a Microsoft label, '(none)' when it has no code, '(not a label)'
                                          otherwise. Never the message.
        A failure is caught and logged at WARN with its reason, page, status and exception TYPE. The exception MESSAGE is neither printed
        nor logged: a Graph error message can carry a tenant, a person or a request id. Nothing is rethrown and nothing is written to
        the console. Callers reach the SDK only through this reader and Invoke-GraphWithRetry, never through the SDK request context.
    .PARAMETER Uri
        The first address, relative ('v1.0/...') or absolute, as Invoke-GraphWithRetry takes it.
    .PARAMETER Headers
        Additional headers repeated on each same-origin page.
    .PARAMETER ValidateOrigin
        Restrict a discovery list to the first Graph origin, including when headerless.
    .PARAMETER MembershipKey
        Compare a cast list with its first count and allow one recovery traversal.
    .PARAMETER DeferPimWarning
        Only for the paired PIM reads. Return the body state and let the caller report one group outcome.
    .PARAMETER MaxPages
        The most pages to read before giving up as Partial. Default: the module's page cap (1000).
    #>
    [OutputType([hashtable])]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Uri,
        [ValidateRange(1, [int]::MaxValue)][int]$MaxPages = $script:GraphListMaxPages,
        [switch]$DeferPimWarning,
        [hashtable]$Headers,
        [switch]$ValidateOrigin,
        [ValidateSet('userPrincipalName', 'id')][string]$MembershipKey
    )
    if ($MembershipKey) { return Read-LoaCountedMembership -Uri $Uri -Key $MembershipKey -MaxPages $MaxPages }
    $requestOptions = @{}
    if ($ValidateOrigin -or $Headers) { $requestOptions.RedactRequest = $true }
    if ($Headers) { $requestOptions.Headers = $Headers }
    $result = @{
        Items         = [System.Collections.Generic.List[object]]::new()
        Complete      = $false
        FailureReason = ''
        Status        = $null
        Pages         = 0
        FailedPage    = 0
        ErrorCode     = ''
    }
    if ($Headers) { $result.FirstCount = $null; $result.FirstEmpty = $null }
    if ($DeferPimWarning) { $result.BodyState = 'Absent' }
    # Every address asked for: a next link that points back at one of them would make the list endless.
    $asked = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $next = $Uri
    $reason = ''
    $errorType = ''
    while ($true) {
        if ($result.Pages -ge $MaxPages -or -not $asked.Add($next)) { $reason = 'Partial'; break }
        $page = $null
        try {
            $page = Invoke-GraphWithRetry -Method GET -Uri $next @requestOptions
        } catch {
            $failure = Get-LoaGraphFailureInfo -ErrorRecord $_
            $errorType = $failure.ExceptionType
            $result.Status = $failure.Status
            $result.ErrorCode = $failure.Code
            if ($DeferPimWarning) { $result.BodyState = $failure.BodyState }
            if ($result.Pages -gt 0) { $reason = 'PagingFailure' }
            elseif ($result.Status -eq 403) { $reason = 'MissingScope' }
            else { $reason = 'Error' }
            break
        }
        # The cast is repeated inline on purpose: Contains is an explicit interface member on a typed Dictionary, and PowerShell binds it
        # only on a cast expression, not on a variable that holds the cast result.
        $values = $null
        $link = $null
        if ($page -is [System.Collections.IDictionary]) {
            if (([System.Collections.IDictionary]$page).Contains('value')) { $values = ([System.Collections.IDictionary]$page)['value'] }
            if (([System.Collections.IDictionary]$page).Contains('@odata.nextLink')) { $link = ([System.Collections.IDictionary]$page)['@odata.nextLink'] }
        }
        if ($Headers -and $null -eq $result.FirstEmpty -and
            ($null -eq $values -or ($values -is [Collections.IList] -and $values.Count -eq 0))) {
            # The staged legacy resolver stops here even with a continuation.
            $result.FirstEmpty = $result.Items.Count
        }
        if ($values -isnot [System.Collections.IList]) { $reason = 'MalformedPage'; break }
        if ($Headers -and $result.Pages -eq 0) {
            $count = $page['@odata.count']
            if (($count -is [int] -or $count -is [long]) -and $count -ge 0) { $result.FirstCount = $count }
        }
        foreach ($item in $values) { $result.Items.Add($item) }
        $result.Pages++
        if ($null -eq $link) { $result.Complete = $true; break }
        if ($link -isnot [string]) { $reason = 'MalformedPage'; break }
        if ([string]::IsNullOrWhiteSpace($link)) { $result.Complete = $true; break }
        $next = $link
        if ($ValidateOrigin -or $Headers) {
            $next = Get-LoaListContinuation -Start $Uri -Link $link
            if (-not $next) { $reason = 'Partial'; break }
            if ($result.Pages -eq 1 -and $Uri -notmatch '^https://') {
                $canonical = Get-LoaListContinuation -Start $Uri -Link $Uri
                if (!$canonical) { $reason = 'Partial'; break }
                [void]$asked.Add($canonical)
            }
        }
    }
    if (-not $result.Complete) {
        $result.FailureReason = $reason
        $result.FailedPage = $result.Pages + 1
        $statusText = 'none'
        if ($null -ne $result.Status) { $statusText = [string]$result.Status }
        $typeText = ''
        if ($errorType) { $typeText = "; $errorType" }
        if (!$DeferPimWarning) {
            Write-Log "Graph list read not complete: $reason at page $($result.FailedPage) after $($result.Pages) page(s); status $statusText$typeText" -Level WARN
        }
    }
    return $result
}

function Test-EvidenceEnumerationComplete {
    <#
    .SYNOPSIS
        THE one way a reader decides that an evidence list was enumerated completely.
    .DESCRIPTION
        True ONLY when Evidence is a dictionary that carries Loaded, Complete and FailureReason, Loaded and Complete are each a real [bool]
        $true, and FailureReason is $null or the empty text. Everything else is a real $false: no evidence, the text 'True', a missing
        key, a failure reason, an object that is not a dictionary. No count of anything is consulted: an empty list is an absence only
        when the enumeration was complete, and this is the question that says so.
    .PARAMETER Evidence
        The evidence dictionary a collector returned (or anything else; it answers false).
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([AllowNull()][object]$Evidence)
    if ($Evidence -isnot [System.Collections.IDictionary]) { return $false }
    # The cast is repeated inline on purpose: Contains is an explicit interface member on a typed Dictionary, and PowerShell binds it
    # only on a cast expression, not on a variable that holds the cast result.
    foreach ($key in 'Loaded', 'Complete', 'FailureReason') {
        if (-not ([System.Collections.IDictionary]$Evidence).Contains($key)) { return $false }
    }
    $loaded = ([System.Collections.IDictionary]$Evidence)['Loaded']
    $complete = ([System.Collections.IDictionary]$Evidence)['Complete']
    $reason = ([System.Collections.IDictionary]$Evidence)['FailureReason']
    if ($loaded -isnot [bool] -or -not $loaded) { return $false }
    if ($complete -isnot [bool] -or -not $complete) { return $false }
    # Type first: 0 -eq '' is true in PowerShell, so a reason of 0 must not read as the empty text.
    if ($null -ne $reason -and -not ($reason -is [string] -and $reason.Length -eq 0)) { return $false }
    return $true
}

function Get-Intensity {
    param([int]$Value, [int]$Low, [int]$High)
    if ($Value -ge $High) { return "High" }
    elseif ($Value -le $Low) { return "Low" }
    else { return "Medium" }
}

function ConvertTo-NumericField {
    param([string]$Value)
    if (-not $Value) { return 0 }
    # Preserve a leading minus sign -- the digit strip below would silently turn a
    # negative figure positive (same guard as ConvertTo-DoubleField).
    $negative = $Value.TrimStart().StartsWith('-')
    $cleaned = $Value -replace '[^\d]',''
    if ($cleaned) {
        # TryParse instead of a bare [int] cast -- a garbled cell that strips down to
        # more than ~10 digits throws an uncaught OverflowException otherwise (same
        # safe-default rationale as ConvertTo-DoubleField's TryParse guard below).
        $n = 0
        if ([int]::TryParse($cleaned, [ref]$n)) {
            return $(if ($negative) { -$n } else { $n })
        }
        return 0
    }
    return 0
}

function ConvertTo-DoubleField {
    param([string]$Value)
    if (-not $Value) { return 0 }
    # Preserve a leading minus sign -- the character strips below would silently turn
    # a negative figure positive.
    $negative = $Value.TrimStart().StartsWith('-')
    if ($Value -match ',\d{1,2}$' -and $Value -notmatch '\.\d') {
        $cleaned = ($Value -replace '[^\d,]','') -replace ',','.'
    } else {
        $cleaned = $Value -replace '[^\d.]',''
    }
    if ($cleaned) {
        # TryParse (InvariantCulture, already dot-normalized above) instead of a bare [double]
        # cast -- the comma-vs-thousands-separator heuristic above can misclassify an ambiguous
        # multi-group string (e.g. "12,345,67" has no '.', and its last group is 2 digits, so it
        # is read as European-decimal and every comma is replaced with a dot, producing the
        # unparseable "12.345.67"). A bare [double] cast throws uncaught on that shape today,
        # which propagates out of this exported/reusable function; TryParse instead returns a
        # safe 0, matching this file's established safe-default style for malformed input (see
        # Initialize-SkuData's [decimal]::TryParse handling above).
        $result = 0.0
        $parsed = [double]::TryParse($cleaned, [System.Globalization.NumberStyles]::Float,
            [System.Globalization.CultureInfo]::InvariantCulture, [ref]$result)
        if (-not $parsed) { return 0 }
        return $(if ($negative) { -$result } else { $result })
    }
    return 0
}

function ConvertTo-LoaWholeNumber {
    <#
    .SYNOPSIS
        A report cell as a nonnegative whole number ([long]), or $null when it does not state one.
    .DESCRIPTION
        Audit finding 26. For a count a decision rests on (stored bytes, a file count), where "not
        measured" must stay apart from a measured 0. Digits only after trimming, read with the
        invariant culture: a blank, a sign, a decimal point, a group separator, an exponent, inner
        spaces, non-ASCII digits and a value above Int64.MaxValue all read $null.
        ConvertTo-NumericField is the display reader and is not a substitute: it strips non-digits
        (1.0 reads 10) and returns 0 for a blank. Assign the RESULT to a nullable field, never the
        raw cell: '' assigned to [Nullable[long]] becomes 0.
    #>
    param([AllowNull()] $Value)
    if ($null -eq $Value) { return $null }
    $number = [long]0
    if ([long]::TryParse(([string]$Value).Trim(), [System.Globalization.NumberStyles]::None,
            [System.Globalization.CultureInfo]::InvariantCulture, [ref]$number)) { return $number }
    return $null
}

# Exact powers of ten as the nearest doubles (the C# literals 1E0 .. 1E80), the table ConvertTo-StableDecimal scales by.
# Parsed, not [math]::Pow: Pow is not guaranteed to return the correctly rounded double for large exponents.
$script:StableDecimalPowers10 = [double[]]@(0..80 | ForEach-Object { [double]::Parse("1e$_", [System.Globalization.CultureInfo]::InvariantCulture) })

function ConvertTo-StableDecimal {
    <#
    .SYNOPSIS
        Converts a double or single to [decimal] exactly as .NET 10 and earlier did, on every runtime.
    .DESCRIPTION
        .NET 11 (PowerShell 7.7) changed the double-to-decimal conversion: [decimal]8.7 is now
        8.699999999999999289457264240, the double's exact binary value, where .NET 10 and earlier
        (PowerShell 7.6 and earlier) gave 8.7. Every cast of a double to [decimal], and every implicit
        conversion where PowerShell mixes a double into decimal arithmetic or a decimal comparison,
        follows the runtime. A money total that passes through a double (Measure-Object -Sum always
        returns one) therefore reaches the CSV, the plan and the dashboards as 489.60000000000002273736754432
        on 7.7, and a comparison such as 0.01d -lt [decimal]0.01 flips at the boundary.

        This function is a port of the .NET 10 runtime's VarDecFromR8 (and VarDecFromR4 for [single]):
        estimate the power of ten from the binary exponent, scale by the double power table, round
        the result to a 15-digit (7 for single) integer with banker's rounding, and strip trailing
        zeros no further than the scale. It is NOT ToString('G15'): .NET 10 scales in double arithmetic,
        so about one value in 25 differs from a correctly rounded G15 in the last digit, and this
        function reproduces .NET 10, not an idealised rounding.

        A string is converted the way PowerShell's own [decimal] cast converts it: PowerShell parses it as
        a number literal, so an integer string stays exact and a real one ('8.70') becomes a double first.
        That double step is why [decimal]'8.70' is 8.7 on PowerShell 7.6 and 8.699999999999999289457264240
        on 7.7: every [decimal] cast of a CSV cell follows the runtime too. Here the double takes the
        .NET 10 route. Any other input (decimal, int, long, $null) goes through a plain [decimal] cast,
        unchanged: those conversions did not change in .NET 11.
    .PARAMETER Value
        The value to convert. NaN and infinity throw as the [decimal] cast does; a magnitude above
        about 7.9E28 throws OverflowException; one below 1E-28 or so returns 0.
    .OUTPUTS
        [decimal]
    .EXAMPLE
        ConvertTo-StableDecimal ($rows | Measure-Object -Property SavingsEUR -Sum).Sum
    .NOTES
        Fuzz-checked against the native [decimal] cast on PowerShell 7.6.10 / .NET 10.0.15 (1.2 million
        doubles and singles across the whole range, and 800,000 strings -- money amounts, integers up to the
        decimal maximum, exponents, blanks, hex, invalid text -- value and scale compared as text: no
        difference), and on PowerShell 7.7.0 / .NET 11 against the 7.6 output (no difference).
        tests/StableDecimal.Tests.ps1 pins the boundary values.
    #>
    [OutputType([decimal])]
    param([Parameter(Mandatory)][AllowNull()][object]$Value)
    if ($Value -is [string]) {
        # PowerShell casts a string to [decimal] by parsing it as a number literal first: an integer literal stays exact
        # (int, long or decimal), a real literal ('8.70', '1e3') becomes a [double] and then takes the double route below.
        # 0 + $Value runs that same literal parse. A string that is no number throws from the plain cast, as before.
        $parsed = $null
        try { $parsed = 0 + $Value } catch { return [decimal]$Value }
        if ($parsed -isnot [double]) { return [decimal]$parsed }
        $Value = $parsed
    }
    if (-not ($Value -is [double] -or $Value -is [single])) { return [decimal]$Value }
    $isSingle = $Value -is [single]
    $dbl = [double]$Value
    if ([double]::IsNaN($dbl) -or [double]::IsInfinity($dbl)) { return [decimal]$Value }
    if ($isSingle) {
        $biased = [int](([System.BitConverter]::SingleToInt32Bits([single]$Value) -shr 23) -band 0xFF)
        $exp = $biased - 126; $digits = 7; $maxStrip = 6
    } else {
        $biased = [int](([System.BitConverter]::DoubleToInt64Bits($dbl) -shr 52) -band 0x7FF)
        $exp = $biased - 1022; $digits = 15; $maxStrip = 14
    }
    # 10^28 is just above 2^93: a binary exponent below -94 cannot reach 0.5 at the largest scale.
    if ($exp -lt -94) { return [decimal]0 }
    if ($exp -gt 96) { throw [System.OverflowException]::new('Value was either too large or too small for a Decimal.') }
    $negative = $dbl -lt 0
    if ($negative) { $dbl = -$dbl }
    $low = [math]::Pow(10, $digits - 1); $high = [math]::Pow(10, $digits)
    # log10(2) * 2^16 = 19728.3: the largest power of ten the value can carry, from its exponent.
    $power = ($digits - 1) - (($exp * 19728) -shr 16)
    if ($power -ge 0) {
        if ($power -gt 28) { $power = 28 }
        $dbl *= $script:StableDecimalPowers10[$power]
    } else {
        if ($power -ne -1 -or $dbl -ge $high) { $dbl /= $script:StableDecimalPowers10[-$power] } else { $power = 0 }
    }
    if ($dbl -lt $low -and $power -lt 28) { $dbl *= 10; $power++ }
    $mant = [uint64][math]::Round($dbl, [System.MidpointRounding]::ToEven)
    if ($mant -eq 0) { return [decimal]0 }
    if ($power -lt 0) {
        $result = [decimal]$mant * [decimal]::Parse("1e$(-$power)", [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture)
        $scale = 0
    } else {
        $lmax = [math]::Min($power, $maxStrip)
        # $mant is below 10^15 (< 2^53), so the division PowerShell does in double is exact.
        while ($lmax -gt 0 -and ($mant % 10) -eq 0) { $mant = [uint64]($mant / 10); $power--; $lmax-- }
        $result = [decimal]$mant
        $scale = $power
    }
    $bits = [decimal]::GetBits($result)
    return [decimal]::new($bits[0], $bits[1], $bits[2], $negative, [byte]$scale)
}

function Import-CsvStripBom {
    param ([string]$Path)
    $raw = [System.IO.File]::ReadAllText($Path)
    if ($raw.Length -gt 0 -and $raw[0] -eq [char]0xFEFF) {
        $raw = $raw.Substring(1)
    }
    return @($raw | ConvertFrom-Csv)
}

function Download-GraphReport {
    param (
        [string]$ReportName,
        [string]$Period
    )
    $tempFile = Join-Path $env:TEMP "$ReportName`_$((Get-Date).ToString('yyyyMMdd_HHmmss')).csv"
    try {
        $uri = "https://graph.microsoft.com/v1.0/reports/$ReportName(period='$Period')"
        Invoke-GraphWithRetry -Method GET -Uri $uri -OutputFilePath $tempFile
        $data = Import-CsvStripBom -Path $tempFile
        Remove-Item $tempFile -Force -ErrorAction SilentlyContinue
        if ($env:LOA_OUTPUT_PROFILE -ne 'Secure') { Write-Host "    $ReportName : $($data.Count) rows" -ForegroundColor DarkGreen }
        return $data
    } catch {
        Write-Log "Failed to download $ReportName" -Level ERROR -ErrorRecord $_
        Write-Warning "    Failed to download $ReportName : $($_.Exception.Message)"
        Remove-Item $tempFile -Force -ErrorAction SilentlyContinue
        return $null
    }
}

function Download-GraphReportNoPeriod {
    param ([string]$ReportName)
    $tempFile = Join-Path $env:TEMP "$ReportName`_$((Get-Date).ToString('yyyyMMdd_HHmmss')).csv"
    try {
        $uri = "https://graph.microsoft.com/v1.0/reports/$ReportName"
        Invoke-GraphWithRetry -Method GET -Uri $uri -OutputFilePath $tempFile
        $data = Import-CsvStripBom -Path $tempFile
        Remove-Item $tempFile -Force -ErrorAction SilentlyContinue
        if ($env:LOA_OUTPUT_PROFILE -ne 'Secure') { Write-Host "    $ReportName : $($data.Count) rows" -ForegroundColor DarkGreen }
        return $data
    } catch {
        Write-Log "Failed to download $ReportName" -Level ERROR -ErrorRecord $_
        Write-Warning "    Failed to download $ReportName : $($_.Exception.Message)"
        Remove-Item $tempFile -Force -ErrorAction SilentlyContinue
        return $null
    }
}

#endregion

#region SKU Resolution Functions

function Resolve-SkuFriendlyName {
    param([string]$SkuPartNumber)
    $clean = $SkuPartNumber -replace '[\u200B\uFEFF]', ''
    if ($script:SkuData.FriendlyNames.ContainsKey($clean)) { return $script:SkuData.FriendlyNames[$clean] }
    if ($script:SkuData.FriendlyNames.ContainsKey($SkuPartNumber)) { return $script:SkuData.FriendlyNames[$SkuPartNumber] }
    return $clean
}

# Standalone renderers can run without Initialize-SkuData. Read names only, without
# initializing pricing, changing the audit catalogue or resetting the run logger.
$script:reportNames = $null
function Get-LoaReportLicenseNames {
    if ($script:SkuData -and $script:SkuData.FriendlyNames) { return $script:SkuData.FriendlyNames }
    if ($null -eq $script:reportNames) {
        $script:reportNames = @{}
        $file = Join-Path $PSScriptRoot '../data/M365SkuData.json'
        if (Test-Path -LiteralPath $file) {
            try {
                $catalogue = Get-Content -LiteralPath $file -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
                foreach ($entry in $catalogue.skuFriendlyNames.PSObject.Properties) {
                    $script:reportNames[$entry.Name] = $entry.Value
                }
            } catch { Write-Warning 'License names could not be loaded. Keeping the labels from the export.' }
        }
    }
    return $script:reportNames
}

function Format-LoaLicenseList {
    param([string]$Assigned, [string]$Friendly, [switch]$Errors)
    $value = if ([string]::IsNullOrWhiteSpace($Friendly)) { $Assigned } else { $Friendly }
    if ([string]::IsNullOrWhiteSpace($value)) { return '' }
    $names = Get-LoaReportLicenseNames
    # Older samples put the test stack in the name column. Only interpret a plus
    # when the actual assignments confirm the stack. Product names can contain +.
    if ($value.Contains('+') -and $value -eq (($Assigned -split ';\s*') -join '+')) { $value = $Assigned }
    $labels = foreach ($part in ($value -split ';\s*')) {
        $token = $part.Trim() -replace '[\u200B\uFEFF]', ''
        if (!$token) { continue }
        $suffix = ''
        if (($Errors -and $token -match '^([^:]+)(:.*)$') -or
            (!$Errors -and $token -match '^(.+?)(\s+\(\d+ plans? disabled\))$')) {
            $token = $Matches[1].Trim()
            $suffix = $Matches[2]
        }
        $name = $names[$token]
        if ($name) { "$name$suffix" } else { $part.Trim() }
    }
    return $labels -join '; '
}

# Archived exports can repeat individual "PART: error" entries inside a longer
# assessment. Match only evidence from that row, never arbitrary words in prose.
function Format-LoaLicenseErrorEvidence {
    param([string]$Text, [string]$Errors)
    if (!$Text -or !$Errors) { return $Text }
    foreach ($entry in ($Errors -split ';\s*')) {
        if ($entry -match '^[^:]+:\s*\S' -and $Text.Contains($entry)) {
            $label = Format-LoaLicenseList $entry -Errors
            $Text = [regex]::Replace($Text, '(?<![\w.-])' + [regex]::Escape($entry) + '(?!\w)', { $label })
        }
    }
    return $Text
}

function Get-SkuMonthlyPrice {
    param([string]$SkuPartNumber)
    if ($script:SkuData.MonthlyPrices.ContainsKey($SkuPartNumber)) { return [decimal]$script:SkuData.MonthlyPrices[$SkuPartNumber] }
    # Retry without zero-width characters (the original script recorded that Graph sometimes
    # appends one to Cloud PC / Windows 365 part numbers). No "$clean -ne $SkuPartNumber" guard:
    # PowerShell's -ne compares culture-aware and IGNORES U+200B/U+FEFF, so that guard read the
    # two spellings as equal and the retry never ran (fixed 2026-10-01). Hardening: no run reached
    # it, because Get-TenantSkuInventory strips the characters when it reads the tenant's licences,
    # before any part-number map is built. Without the guard an unchanged spelling simply misses a
    # second time.
    $clean = $SkuPartNumber -replace '[\u200B\uFEFF]', ''
    if ($script:SkuData.MonthlyPrices.ContainsKey($clean)) { return [decimal]$script:SkuData.MonthlyPrices[$clean] }
    return [decimal]0.00
}

function Get-StandaloneAppsSkus {
    <#
    .SYNOPSIS
        Single source of truth for the standalone desktop-Apps SKU residual list
        (CodeRabbit DRY finding on PR #46, follow-up to issue #45).
    .DESCRIPTION
        No dedicated canonical list exists for these in M365SkuData.json -- they only
        appear as CONTAINED plans inside suites elsewhere in the data, never as their
        own suite-level bucket -- so this remains an explicit residual, now centralized
        instead of triplicated across 080-FrontlinePipeline.ps1, 082-
        FrontlineComplianceBreach.ps1, and 279-StandaloneAppsReview.ps1.
    #>
    return @("OFFICESUBSCRIPTION","O365_BUSINESS","SMB_BUSINESS")
}

function Get-WindowsStandaloneSkus {
    <#
    .SYNOPSIS
        Single source of truth for the standalone per-user/VDA Windows 10/11 Enterprise
        SKU list (Task D3, PR-3 -- centralizes 215-WindowsLicenseWaste.ps1's own inline
        literal, the sole consumer).
    .DESCRIPTION
        WIN10_PRO_ENT_SUB / WIN10_VDA_E5 / WIN10_VDA_E3 / E3_VDA_only match the prior
        inline list verbatim (215 keeps its own separate VDA-channel subset for the
        Cloud PC/AVD dependency hedge -- unaffected by this centralization).
        WIN_ENT_E5 ("Windows 10/11 Enterprise E5 (Original)") was added after Microsoft
        Learn's licensing-service-plan-reference confirmed it carries the same
        WIN10_PRO_ENT_SUB service plan GUID (21b439ba-a0ca-424f-a6cc-52f954a5b111) as
        the already-recognized WIN10_PRO_ENT_SUB SKU's own included plan -- the same
        underlying per-user Windows entitlement, not a VDA-channel license (it does
        NOT carry the "Virtualization Rights for Windows 10 (E3/E5+VDA)" plan
        e7c91390-7625-45be-94e0-e16907e03118 that WIN10_VDA_E5/WIN10_VDA_E3/E3_VDA_only
        DO carry).
    #>
    return @("WIN10_PRO_ENT_SUB","WIN10_VDA_E5","WIN10_VDA_E3","E3_VDA_only","WIN_ENT_E5")
}

function Get-IntuneStandaloneSkus {
    <#
    .SYNOPSIS
        Single source of truth for the standalone Intune/EMS SKU list shared by
        225-IntuneShelfware.ps1 and 227-IntuneEnrollmentGap.ps1 (Task D3, PR-3 --
        both files carried an identical inline literal with a "keep in sync with
        22x" comment; this closes the drift risk that caused verified finding #17).
    .DESCRIPTION
        INTUNE_A / INTUNE_A_D / EMS / EMSPREMIUM / INTUNE_SMB / INTUNE_P1 /
        INTUNE_EDU match the prior inline list verbatim.
        INTUNE_A_GOV / INTUNE_A_D_GOV / INTUNE_A_VL were added after Microsoft Learn's
        licensing-service-plan-reference confirmed all three are real, currently
        Learn-listed products: "Microsoft Intune Government" (INTUNE_A_GOV),
        "Microsoft Intune Device for Government" (INTUNE_A_D_GOV), and "Microsoft
        Intune Plan 1 A VL" (INTUNE_A_VL). None of the three resolve through
        M365SkuData.json's planCapabilityAliases to INTUNE_A -- INTUNE_A_GOV and
        INTUNE_A_VL each carry their OWN distinct service plan GUID (not INTUNE_A's),
        and while INTUNE_A_D_GOV does carry the literal INTUNE_A service plan (same
        as INTUNE_A_D), INTUNE_A_D itself has no planCapabilities entry either, so an
        alias would be a functional no-op -- M365SkuData.json was therefore
        deliberately left untouched; this docstring is the alias-decision record.
        227-IntuneEnrollmentGap.ps1's
        guard previously missed all three GOV/VL spellings, which meant a
        correctly-licensed INTUNE_A_GOV holder with an enrolled device was booked a
        false compliance cost as if unlicensed (verified finding #17).
    #>
    return @("INTUNE_A","INTUNE_A_D","EMS","EMSPREMIUM","INTUNE_SMB","INTUNE_P1","INTUNE_EDU","INTUNE_A_GOV","INTUNE_A_D_GOV","INTUNE_A_VL")
}

function Get-MdoDependencyFinding {
    <#
    .SYNOPSIS
        States what the audit DETERMINED about a user's Defender for Office 365 dependency
        on an E3 -> E1 downgrade, instead of asking the reader to go and find out.
    .DESCRIPTION
        Both E3->E1 recommendations (255-E3ToE1Downgrade and 190-Arbitrage's mirrored O365
        leg) used to close with "Review whether any Safe Links / Safe Attachments /
        anti-phishing dependency exists before downgrading" -- on BOTH branches. That is a
        question the audit has already answered: MDO policy scope per user is collected from
        Exchange Online into ctx.MdoCoverageNonBuiltIn / ctx.MdoPolicyCoverage, and the
        caller has just used that very signal to decide whether to net the replacement MDO
        P1 cost. On the in-scope branch the ask directly contradicted the sentence before it
        ("this user appears to be in Defender for Office 365 scope ... review whether a
        dependency exists"); on the not-in-scope branch it delegated a check that had
        already come back negative.

        Three states, because "no policy found" only means something when EXO was actually
        collected -- on a -SkipEXO run MdoCoverageNonBuiltIn is $false for EVERY user, which
        is indistinguishable from genuinely-not-covered (the RC2 discipline):

          unverified  -> keep the ask, and name the cause (cause-neutral, PR #102 idiom)
          in scope    -> state the confirmed scope; the caller has netted the replacement
          not in scope-> state that no policy was found, AND that the downgrade keeps the
                         built-in mailbox protection (anti-spam, anti-malware, spoof
                         protection) that ships with every Exchange Online plan including
                         E1 -- so the reader is not left assuming email protection is lost

        BuiltInProtection is excluded from the policy count for the same reason 110 excludes
        it: it is Microsoft's free preset applying to all mailboxes and creates no licensing
        dependency, so counting it would overstate the MDO footprint.
    .PARAMETER Ctx
        The [UserContext] -- reads MdoCoverageNonBuiltIn and MdoPolicyCoverage.
    .PARAMETER Tenant
        TenantContext, for the Test-ExoDataVerified gate.
    .OUTPUTS
        [string] a single sentence (leading space) to append to the compliance note.
    #>
    param(
        [Parameter(Mandatory)]$Ctx,
        [Parameter(Mandatory)][hashtable]$Tenant
    )
    if (-not (Test-ExoDataVerified -Tenant $Tenant)) {
        return " Exchange Online data was not collected this run, so Defender for Office 365 policy scope could not be checked -- review whether any Safe Links / Safe Attachments / anti-phishing dependency exists before downgrading."
    }
    if ($Ctx.MdoCoverageNonBuiltIn) {
        # NEVER print a count that came back 0 here. MdoCoverageNonBuiltIn true with no
        # nameable non-built-in entry should not happen in production (the orchestrator
        # derives the flag from the same Coverage string, and even the domain-scope fallback
        # writes a 'DomainScope:<domain>' entry), but printing "in scope of 0 policies" would
        # assert a confirmation while showing zero evidence for it -- the precise failure
        # this whole change exists to remove. Fall back to the unquantified statement.
        $names = @("$($Ctx.MdoPolicyCoverage)" -split ';\s*' | Where-Object { $_ -and $_ -ne 'BuiltInProtection' })
        if ($names.Count -eq 0) {
            return " The dependency is confirmed, not assumed: this account is in Defender for Office 365 scope."
        }
        $pol = if ($names.Count -eq 1) { 'policy' } else { 'policies' }
        return " The dependency is confirmed, not assumed: this account is in scope of $($names.Count) Defender for Office 365 $pol ($($names -join ', '))."
    }
    # ONE sentence (assessment-text plan, Task 1): the built-in-protection half used to be a
    # second sentence, which the dashboards split into its own bullet away from the finding it
    # qualifies. Joined with the ASCII " -- " separator, which cleanBody renders as an attached
    # comma, so both facts stay in the reader's single bullet. 37 rendered words.
    return " No Safe Links, Safe Attachments or anti-phishing policy was found targeting this account, so no Defender for Office 365 dependency was detected -- Office 365 E1 keeps the built-in mailbox protection (anti-spam, anti-malware, spoof protection) of every Exchange Online plan."
}

function Get-AipDependencyFinding {
    <#
    .SYNOPSIS
        States what the audit can and cannot determine about a user's Microsoft Purview
        Information Protection (AIP) dependency on an E3 -> E1 downgrade.
    .DESCRIPTION
        Third of the three dependency-finding helpers, and the only one where the honest
        answer still contains a hedge. Label USAGE per user is genuinely unmeasurable at
        acceptable cost: there is no Graph usage report for it, only the unified audit log
        (an async query engine needing AuditLogsQuery.Read.All, i.e. re-consent by every
        existing customer). So this helper cannot say "the user does not apply labels".

        What it CAN say, for free, is whether the tenant has any active sensitivity labels
        at all -- ComplianceCollection already collects that every run
        (SensitivityLabels / SensitivityLabelCount / SensitivityLabelsLoaded) and, before
        this helper, nothing consumed it here. That turns a permanent blanket hedge into
        three honest states:

          zero labels, measured -> the hedge DISAPPEARS: with no labels configured anywhere
                                   in the tenant, nobody can be applying one, so the AIP
                                   entitlement cannot be a blocker for this downgrade
          N labels, measured    -> names them, and hedges only on the part that is truly
                                   unmeasurable (whether THIS user applies them)
          unmeasured            -> says the label configuration could not be measured, and
                                   keeps the review ask

        Note the asymmetry that makes the zero-label state sound: label availability is a
        tenant-wide fact, so "no labels exist" is a complete answer for every user, whereas
        "labels exist" says nothing about any individual. Only the negative closes.
    .PARAMETER Tenant
        TenantContext -- reads ComplianceData.SensitivityLabelCount / SensitivityLabels /
        SensitivityLabelsLoaded. A missing ComplianceData (e.g. -SkipCompliance) is treated
        as unmeasured, never as zero labels.
    .PARAMETER SuiteName
        Friendly name of the suite being downgraded FROM, for the entitlement sentence.
    .OUTPUTS
        [string] one or two sentences (leading space) to append to the compliance note.
    #>
    param(
        [Parameter(Mandatory)][hashtable]$Tenant,
        [string]$SuiteName = 'this suite'
    )
    $comp = if ($Tenant.ContainsKey('ComplianceData')) { $Tenant.ComplianceData } else { $null }
    $measured = $false
    if ($comp -and $comp.Loaded) {
        # Back-compat idiom used by 260/285: an absent per-collection flag reads as loaded.
        $measured = (-not $comp.ContainsKey('SensitivityLabelsLoaded')) -or $comp.SensitivityLabelsLoaded
    }
    if (-not $measured) {
        return " Sensitivity label configuration could not be measured this run, so the Microsoft Purview Information Protection (AIP) dependency could not be assessed -- review it separately before downgrading."
    }
    $count = 0
    if ($comp.ContainsKey('SensitivityLabelCount')) { [void][int]::TryParse("$($comp.SensitivityLabelCount)", [ref]$count) }
    if ($count -le 0) {
        # Assessment-text plan, Task 1. $SuiteName is a catalogue friendly name and can run to
        # nine tokens (the HUB E3 spelling), which pushed the old wording to 42 rendered words
        # -- over the 40-word bullet budget. Trimmed on the restatements only ("included",
        # "by any account"); every fact survives, and the product keeps its full "Microsoft
        # Purview" name so both branches of this helper name it identically. 32 rendered words
        # with a three-token suite name, 38 with the worst case.
        return " No sensitivity labels are configured in the tenant, so the Microsoft Purview Information Protection (AIP) entitlement in $SuiteName is not in use and is not a blocker for this downgrade."
    }
    $names = @()
    if ($comp.ContainsKey('SensitivityLabels')) {
        $names = @(@($comp.SensitivityLabels) | ForEach-Object {
            if ($_ -and $_.DisplayName) { "$($_.DisplayName)" } elseif ($_ -and $_.Name) { "$($_.Name)" }
        } | Where-Object { $_ } | Select-Object -First 4)
    }
    $which = if ($names.Count -gt 0) { " ($($names -join ', '))" } else { '' }
    $lbl = if ($count -eq 1) { 'label' } else { 'labels' }
    return " The tenant has $count active sensitivity $lbl$which, and $SuiteName includes the Microsoft Purview Information Protection (AIP) entitlement that Office 365 E1 does not. Whether this account applies labels is not visible to any report this tool collects, so confirm that dependency before downgrading."
}

function Get-IntuneDependencyFinding {
    <#
    .SYNOPSIS
        States what the audit DETERMINED about a user's Intune device-management dependency
        on an M365 E3 -> Office 365 E1 downgrade, instead of asking the reader to find out.
    .DESCRIPTION
        Twin of Get-MdoDependencyFinding, same three-state shape and the same reason for
        existing: 255-E3ToE1Downgrade and 190-Arbitrage closed with "Verify no ... Intune ...
        dependency exists before downgrading" while containing ZERO references to
        ctx.ManagedDevice* -- a signal six other scenarios already read. Office 365 E1
        includes no Intune at all, so enrolled devices are a genuine blocker the audit can
        detect rather than delegate.

        Gated on tenant.ManagedDevicesLoaded, NOT on EXO: the device inventory comes from
        Graph (EntraCollection), and on a failed fetch ManagedDeviceCount is 0 for EVERY
        user -- indistinguishable from genuinely-no-devices. 260-BizPremiumSecurityWaste
        already treats that flag as load-bearing (it suppresses itself entirely when the
        fetch failed), so the precedent for not trusting a 0 here is established.

        Deliberately does NOT zero savings or demote confidence -- the caller owns that. An
        enrolled-device blocker is usually resolvable (a standalone Intune P1 costs far less
        than a typical E3->E1 delta), so silently zeroing the finding would hide a real
        saving; naming the blocker lets the reader price it.
    .PARAMETER Ctx
        The [UserContext] -- reads ManagedDeviceCount.
    .PARAMETER Tenant
        TenantContext -- reads ManagedDevicesLoaded (absent key reads as loaded, for
        back-compat with fixtures predating the flag).
    .PARAMETER Leg
        Lane B (B2). The Intune app-protection leg of the card (Get-IntuneAppProtectionLeg): once the collector has run, the sentence folds in what it
        found. Without a leg, with a NOT RUN leg, or with a leg whose Kind is '' (the source suite carries no Intune) the three sentences below are
        exactly what they were before the collector existed. With one:
          * no enrolled devices: ONE sentence that states the device fact and the app-protection fact together (Get-IntuneAppProtectionSentence
            -Form DevicesNone), so the claim "app protection was not assessed" is gone once it was assessed; the owner's text for a missing consent
            stays two sentences of its own;
          * enrolled devices: the sentence stands, and the app-protection fact joins it only where the deduction is owed (both dependencies are kept
            through Intune Plan 1) or where the card's figure or confidence moves on the evidence (the standalone sentence follows it);
          * a device inventory that could not be collected: its sentence stands and the standalone sentence follows it.
    .PARAMETER TargetName
        The target's friendly name, for the sentences that name it.
    .OUTPUTS
        [string] a single sentence (leading space) to append to the compliance note; with a leg that has something to say, the sentence or sentences
        that carry it.
    #>
    param(
        [Parameter(Mandatory)]$Ctx,
        [Parameter(Mandatory)][hashtable]$Tenant,
        [AllowNull()]$Leg = $null,
        [AllowNull()][AllowEmptyString()][string]$TargetName = ''
    )
    $legKind = ''
    $legState = ''
    if ($Leg -is [System.Collections.IDictionary]) {
        if (([System.Collections.IDictionary]$Leg).Contains('Kind') -and ([System.Collections.IDictionary]$Leg)['Kind'] -is [string]) { $legKind = ([System.Collections.IDictionary]$Leg)['Kind'] }
        if (([System.Collections.IDictionary]$Leg).Contains('State') -and ([System.Collections.IDictionary]$Leg)['State'] -is [string]) { $legState = ([System.Collections.IDictionary]$Leg)['State'] }
    }
    $loaded = if ($Tenant.ContainsKey('ManagedDevicesLoaded')) { [bool]$Tenant.ManagedDevicesLoaded } else { $true }
    if (-not $loaded) {
        $failed = " The Intune device inventory could not be collected this run, so device-management dependency could not be checked -- review whether this account manages devices through Intune before downgrading."
        if ($legKind.Length -gt 0) { return $failed + (Get-IntuneAppProtectionSentence -Leg $Leg -TargetName $TargetName) }
        return $failed
    }
    $count = 0
    if ($null -ne $Ctx.ManagedDeviceCount) { [void][int]::TryParse("$($Ctx.ManagedDeviceCount)", [ref]$count) }
    if ($count -gt 0) {
        $dev  = if ($count -eq 1) { 'device' } else { 'devices' }
        $verb = if ($count -eq 1) { 'was' } else { 'were' }
        $found = " Office 365 E1 includes no Intune: $count Intune-enrolled $dev $verb found for this account"
        if ($legKind -eq 'Netted' -or $legKind -eq 'NeedsPlan1') { return $found + (Get-IntuneAppProtectionSentence -Leg $Leg -Form DevicesFound -TargetName $TargetName) }
        $foundText = "$found, so device management would need to be replaced (for example a standalone Intune Plan 1) before this downgrade."
        # Where the figure or the confidence moves on the evidence the card has to say why; Absent, NotCovered and Survivor move neither, and the
        # enrolled devices are the dependency on their own.
        if ($legKind -in @('Possible', 'Zero', 'NoPrice', 'UnknownScope', 'UnknownOther', 'UnknownReach', 'UnknownSurvivor')) {
            return $foundText + (Get-IntuneAppProtectionSentence -Leg $Leg -TargetName $TargetName)
        }
        return $foundText
    }
    if ($legKind.Length -gt 0) { return (Get-IntuneAppProtectionSentence -Leg $Leg -Form DevicesNone -TargetName $TargetName) }
    # The collector ran (the leg's State is anything but NOT RUN) and this leg has no kind: the source carries no Intune to lose. The device fact is all there is to say; the
    # sentence below ("... was not assessed") is only true of a tenant the collector never saw, so it is never what a leg that ran falls back to.
    if ($legState.Length -gt 0 -and $legState -ne 'NotRun') {
        return " No Intune-enrolled devices were found for this account, so no device-management (MDM) dependency was detected."
    }
    # What a zero count measures: the audit reads Intune ENROLLED devices (Graph managedDevices), so 0 proves that no device management (MDM) is in use.
    # Intune app protection without enrollment (MAM-WE) is never collected (the app has no DeviceManagementApps.Read.All), so the sentence says it was
    # not assessed instead of reading as a clean bill for everything Intune does. ONE sentence ON PURPOSE: 255 appends this to a card that already
    # renders 7, 8 or 9 bullets, so a second sentence would add a bullet to a card with none to spare (the 7-bullet budget).
    return " No Intune-enrolled devices were found for this account, so no device-management (MDM) dependency was detected, but Intune app protection without enrollment (MAM) was not assessed."
}

function Get-LoaUpnSetMembership {
    # Does an evidence collection hold this UPN? 'yes', 'no', or 'unreadable' (a null, text or non-collection value: what it holds cannot be said, which is
    # NOT the same as "not in it"). The UPN arrives trimmed and lower-case, as the collector stores them. A set built with the case-insensitive comparer
    # is answered by Contains alone (no scan of a few thousand members per account); any other collection is scanned, trimmed and case-insensitive.
    param([AllowNull()]$Set, [AllowEmptyString()][string]$Upn)
    if ($null -eq $Set -or $Set -is [string] -or $Set -is [System.Collections.IDictionary] -or $Set -isnot [System.Collections.IEnumerable]) { return 'unreadable' }
    if ($Set -is [System.Collections.Generic.HashSet[string]]) {
        if ($Set.Contains($Upn)) { return 'yes' }
        if ($Set.Comparer.Equals([StringComparer]::OrdinalIgnoreCase)) { return 'no' }
    }
    foreach ($member in $Set) {
        if ($member -is [string] -and [string]::Equals($member.Trim(), $Upn, [System.StringComparison]::OrdinalIgnoreCase)) { return 'yes' }
    }
    return 'no'
}

function Get-IntuneAppProtectionState {
    <#
    .SYNOPSIS
        What the audit knows about the tenant's Intune app protection (MAM) policies, and for one account whom they reach.
    .DESCRIPTION
        Lane B (B2). Intune app protection works without device enrollment, so "no enrolled devices" never showed Intune unused; the collector
        (EntraCollection's Get-IntuneAppProtectionEvidence) reads the tenant's app management policies and TenantContext carries the result as
        IntuneAppProtection. This reads it, for ONE account, into a state a scenario can word and decide on:

          NotRun    the TenantContext has no such key, it is not a dictionary, or Loaded is not a real $true: the collector has not run, and every
                    figure, confidence and sentence is what it was before the collector existed
          Unknown   the collector ran and Test-EvidenceEnumerationComplete says the enumeration was not complete (a refused read, a failed page, a
                    type this audit does not know), or it was complete and the policy count cannot be read; never Absent, never Present
          Absent    a complete enumeration that found no policy
          Present   a complete enumeration that found at least one, and Scope says whether it reaches this account:
                      Covered          the account is in CoveredUpns, or ANY all-users policy does not exclude it
                      PossiblyCovered  not Covered, no unfinished read leaves its reach open (below), and the account is in PossiblyCoveredUpns (a
                                       filtered include group) or some PossibleAllUsersExclusions entry (a policy whose all-users target is
                                       filtered) does not name it
                      NotCovered       none of the above and every assignment was read, OR (owner 2026-11-07, per account) the scope was not fully
                                       read but the unfinished read leaves THIS account's reach resolved: it is not in UnresolvedUpns and every
                                       UnresolvedAllExcept entry (a policy whose reach an unfinished read left open for everyone but the accounts
                                       it is known not to reach) names it
                      Unresolved       none of the above and an unfinished read left this account's reach open (it is in UnresolvedUpns, or some
                                       UnresolvedAllExcept entry does not name it), or a list that decides it cannot be read (including either new
                                       key missing: an older evidence object reads Unresolved; and a PossibleAllUsersExclusions that is present but
                                       unreadable -- text, a dictionary, a null entry -- because whether a filtered all-users policy reaches the
                                       account is then unknown), or the account cannot be identified

        A MISSING PossibleAllUsersExclusions key reads as an empty list: no collector before the one that added the key emitted a filtered all-users
        policy as such (it recorded it as certain), so an older evidence object has none to name.

        Completeness is decided ONLY through Test-EvidenceEnumerationComplete: an empty list is an absence only when every page was read, and the count
        is consulted after that question has been answered, never before. Property-guarded throughout: it runs inside scenario Evaluate blocks, where
        ScenarioEngine swallows a thrown error and the assessment would vanish.
    .PARAMETER Ctx
        The account (a [UserContext], or anything that carries a UPN). Its UPN is compared trimmed and case-insensitively.
    .PARAMETER Tenant
        TenantContext; the evidence is its IntuneAppProtection key.
    .OUTPUTS
        Hashtable @{ State; Scope; PolicyCount [int]; FailureReason [string]; UnreadSources [string[]] }. Scope is '' unless Present. FailureReason is
        'NotRun' for NotRun and '' for Absent and Present.
    #>
    [OutputType([hashtable])]
    [CmdletBinding()]
    param(
        [AllowNull()]$Ctx,
        [AllowNull()]$Tenant
    )
    $result = @{ State = 'NotRun'; Scope = ''; PolicyCount = 0; FailureReason = 'NotRun'; UnreadSources = [string[]]@() }
    $evidence = $null
    if ($Tenant -is [System.Collections.IDictionary] -and ([System.Collections.IDictionary]$Tenant).Contains('IntuneAppProtection')) {
        $evidence = ([System.Collections.IDictionary]$Tenant)['IntuneAppProtection']
    }
    if ($evidence -isnot [System.Collections.IDictionary]) { return $result }
    $ev = [System.Collections.IDictionary]$evidence
    # Every member call below goes through the inline cast, never through $ev itself: the cast does not change what the variable holds, and a typed
    # Dictionary[string,object] has no Contains on its own type (it only implements it through IDictionary), so a call on the variable throws for one.
    $loaded = $null
    if (([System.Collections.IDictionary]$ev).Contains('Loaded')) { $loaded = $ev['Loaded'] }
    if ($loaded -isnot [bool] -or -not $loaded) { return $result }

    # The count is read as a whole number or not at all: [int]$null and [int]'' are both 0, and a zero read that way would be an absence nobody measured.
    $count = 0
    $countKnown = $false
    if (([System.Collections.IDictionary]$ev).Contains('PolicyCount')) {
        $rawCount = $ev['PolicyCount']
        if (($rawCount -is [int] -or $rawCount -is [long]) -and $rawCount -ge 0 -and $rawCount -le [int]::MaxValue) { $count = [int]$rawCount; $countKnown = $true }
    }
    $result.PolicyCount = $count

    if (-not (Test-EvidenceEnumerationComplete -Evidence $ev) -or -not $countKnown) {
        $result.State = 'Unknown'
        $reason = $null
        if (([System.Collections.IDictionary]$ev).Contains('FailureReason')) { $reason = $ev['FailureReason'] }
        $result.FailureReason = 'Unknown'
        if ($reason -is [string] -and $reason.Trim().Length -gt 0) { $result.FailureReason = $reason.Trim() }
        $unread = [System.Collections.Generic.List[string]]::new()
        if (([System.Collections.IDictionary]$ev).Contains('UnreadSources')) {
            $rawUnread = $ev['UnreadSources']
            if ($rawUnread -is [System.Collections.IEnumerable] -and $rawUnread -isnot [string]) {
                foreach ($source in $rawUnread) { if ($source -is [string] -and $source.Trim().Length -gt 0) { [void]$unread.Add($source.Trim()) } }
            }
        }
        $result.UnreadSources = $unread.ToArray()
        return $result
    }

    $result.FailureReason = ''
    if ($count -eq 0) { $result.State = 'Absent'; return $result }
    $result.State = 'Present'

    # Whom the policies reach. An account that cannot be identified cannot be placed: an all-users policy "does not exclude" the empty text.
    $upn = ''
    if ($Ctx -is [System.Collections.IDictionary]) {
        if (([System.Collections.IDictionary]$Ctx).Contains('UPN')) { $upn = "$(([System.Collections.IDictionary]$Ctx)['UPN'])" }
    } elseif ($null -ne $Ctx -and $null -ne $Ctx.PSObject.Properties['UPN']) {
        $upn = "$($Ctx.UPN)"
    }
    $upn = $upn.Trim().ToLowerInvariant()
    if ($upn.Length -eq 0) { $result.Scope = 'Unresolved'; return $result }

    $coveredSet = $null
    if (([System.Collections.IDictionary]$ev).Contains('CoveredUpns')) { $coveredSet = $ev['CoveredUpns'] }
    $possibleSet = $null
    if (([System.Collections.IDictionary]$ev).Contains('PossiblyCoveredUpns')) { $possibleSet = $ev['PossiblyCoveredUpns'] }
    $allUsers = $null
    if (([System.Collections.IDictionary]$ev).Contains('AllUsersPolicyExclusions')) { $allUsers = $ev['AllUsersPolicyExclusions'] }
    # A missing key is an empty list (see the docstring); a PRESENT key holding anything but a list of sets is unreadable.
    $possibleAll = @()
    if (([System.Collections.IDictionary]$ev).Contains('PossibleAllUsersExclusions')) { $possibleAll = $ev['PossibleAllUsersExclusions'] }
    $unresolvedSet = $null
    if (([System.Collections.IDictionary]$ev).Contains('UnresolvedUpns')) { $unresolvedSet = $ev['UnresolvedUpns'] }
    $unresolvedAll = $null
    if (([System.Collections.IDictionary]$ev).Contains('UnresolvedAllExcept')) { $unresolvedAll = $ev['UnresolvedAllExcept'] }
    $inCovered = Get-LoaUpnSetMembership -Set $coveredSet -Upn $upn
    $inPossible = Get-LoaUpnSetMembership -Set $possibleSet -Upn $upn
    $inUnresolved = Get-LoaUpnSetMembership -Set $unresolvedSet -Upn $upn
    # An all-users policy reaches the account unless the account is in that policy's exclusions: ANY policy that does not exclude it covers it.
    $reachedByAllUsers = $false
    $allUsersReadable = ($allUsers -is [System.Collections.IEnumerable]) -and ($allUsers -isnot [string])
    if ($allUsersReadable) {
        foreach ($exclusions in $allUsers) {
            $membership = Get-LoaUpnSetMembership -Set $exclusions -Upn $upn
            if ($membership -eq 'no') { $reachedByAllUsers = $true }
            elseif ($membership -eq 'unreadable') { $allUsersReadable = $false }
        }
    }
    # A filtered all-users policy possibly reaches the account unless the account is in that policy's exclusions. A value or an entry that cannot be read
    # leaves the account's possible coverage unknown (never NotCovered): it counts as open below.
    $reachedByPossibleAll = $false
    $possibleAllReadable = ($possibleAll -is [System.Collections.IEnumerable]) -and ($possibleAll -isnot [string]) -and ($possibleAll -isnot [System.Collections.IDictionary])
    if ($possibleAllReadable) {
        foreach ($exclusions in $possibleAll) {
            $membership = Get-LoaUpnSetMembership -Set $exclusions -Upn $upn
            if ($membership -eq 'no') { $reachedByPossibleAll = $true }
            elseif ($membership -eq 'unreadable') { $possibleAllReadable = $false }
        }
    }
    $scopeComplete = $false
    $scopeReadable = $false
    if (([System.Collections.IDictionary]$ev).Contains('ScopeComplete')) { $rawScope = $ev['ScopeComplete']; $scopeReadable = ($rawScope -is [bool]); $scopeComplete = ($scopeReadable -and $rawScope) }

    # Whether an unfinished read leaves THIS account's reach open (owner, 2026-11-07, PER ACCOUNT): the evidence names the account (UnresolvedUpns), or a
    # policy an unfinished read left open for every account but the ones it does not concern has not been shown not to concern it (UnresolvedAllExcept),
    # or what decides that cannot be read. A ScopeComplete that is not a real boolean (missing, text) is a flag nobody can read, so the lists that depend on
    # it cannot be trusted to be exhaustive: open.
    $open = -not $scopeReadable -or ($inUnresolved -ne 'no') -or ($inCovered -eq 'unreadable') -or ($inPossible -eq 'unreadable') -or -not $allUsersReadable -or -not $possibleAllReadable
    $openPolicyListReadable = ($unresolvedAll -is [System.Collections.IEnumerable]) -and ($unresolvedAll -isnot [string]) -and ($unresolvedAll -isnot [System.Collections.IDictionary])
    if (-not $openPolicyListReadable) { $open = $true }
    else {
        foreach ($knownNotReached in $unresolvedAll) {
            # A null or unreadable entry names nobody, so the account is not shown to be out of that policy's open reach: the 'unreadable' answer is open too.
            if ((Get-LoaUpnSetMembership -Set $knownNotReached -Upn $upn) -ne 'yes') { $open = $true }
        }
    }
    # The order is the owner's rules: positive evidence wins (rule 3); then a reach an unfinished read left open is Unresolved (rule 1) -- BEFORE a filtered
    # assignment, because PossiblyCovered is the reach left open on a COMPLETE read (rule 4), and an unfinished read beside a filter can still make the
    # account covered for certain; then PossiblyCovered; then NotCovered, on a complete read or one whose unfinished part does not concern the account (rule 2).
    if ($inCovered -eq 'yes' -or $reachedByAllUsers) { $result.Scope = 'Covered' }
    elseif (-not $scopeComplete -and $open) { $result.Scope = 'Unresolved' }
    elseif ($inPossible -eq 'yes' -or $reachedByPossibleAll) { $result.Scope = 'PossiblyCovered' }
    elseif ($scopeComplete -and $inCovered -eq 'no' -and $inPossible -eq 'no' -and $allUsersReadable -and $possibleAllReadable) { $result.Scope = 'NotCovered' }
    elseif ($open) { $result.Scope = 'Unresolved' }
    else { $result.Scope = 'NotCovered' }
    return $result
}

function Test-LoaSkuRowCarriesToken {
    # Does the HELD spelling's own suiteIncludes row carry this token? A spelling with no row of its own reads its canonical family's row instead
    # (unknown capabilities must not read as "bundles nothing"); a spelling with a row of its own never borrows the canonical one, because spellings that
    # share a canonical base do not share its capabilities (PR #153 rule (d)). The 255 / 260 idiom, in one place.
    param([AllowNull()][AllowEmptyString()][string]$Sku, [string]$Token, [AllowNull()]$SkuData)
    if ([string]::IsNullOrWhiteSpace($Sku) -or $SkuData -isnot [hashtable] -or -not $SkuData.ContainsKey('SuiteIncludes')) { return $false }
    $rows = $SkuData.SuiteIncludes
    if ($rows -isnot [System.Collections.IDictionary]) { return $false }
    if (([System.Collections.IDictionary]$rows).Contains($Sku)) { return (@($rows[$Sku]) -contains $Token) }
    $canonical = Resolve-SkuCanonicalBase -Sku $Sku -SkuData $SkuData
    if ($canonical -and $canonical -ne $Sku -and ([System.Collections.IDictionary]$rows).Contains($canonical)) { return (@($rows[$canonical]) -contains $Token) }
    return $false
}

function Get-IntuneAppProtectionLeg {
    <#
    .SYNOPSIS
        What a downgrade of one held licence takes away from THIS account where Intune app protection is concerned, and what keeping it would cost.
    .DESCRIPTION
        Lane B (B2). 260 (Business Premium to Business Standard) and 255 (Microsoft 365 E3 to Office 365 E1) move an account off a suite that carries Intune
        onto one that does not. Where a policy reaches the account that move would end its app protection, and keeping it costs Intune Plan 1. This returns
        the facts the scenarios decide on, from Get-IntuneAppProtectionState and the licences:

          SourceBundles  the removed licence's own suiteIncludes row carries INTUNE_A (a rowless spelling reads its canonical family's row)
          TargetBundles  the target's does
          Survives       another held licence still supplies INTUNE_A after the swap: Test-ComplianceTokenSurvives over -SurvivorPool, which the CALLER
                         has already filtered by the licences earlier cards claim for removal (ASSIGN Get-PriorClaimedSkus, then filter: piping it nests
                         the array); the per-licence switched-off map is read when it is passed, else the flat set. A Teams Rooms licence in the pool is a
                         device licence and does not count (owner ruling, 2026-11-21: Test-ComplianceTokenSurvives skips it unless asked about the device)
          Required       PRESENT, the policy reaches the account (Covered), the source carries Intune, and neither the target nor a survivor keeps it:
                         the loaded Intune Plan 1 price (Get-SkuMonthlyPrice 'INTUNE_A', never a literal) is deducted once
          Review         Required, or PRESENT with the reach not resolved (PossiblyCovered / Unresolved) and nothing keeping Intune: the card is at
                         Review; the figure is kept for PossiblyCovered (a filtered assignment on a complete read), and an Unresolved reach is also
                         Withhold (below)
          Withhold       UNKNOWN (the enumeration was not complete), or PRESENT with an Unresolved reach, the source carries Intune and nothing keeps
                         it: the saving is not booked, and the card says why; no deduction is made on a guess
          Kind           what the card says: '' (nothing: NOT RUN, or a source without Intune), Absent, NotCovered, Possible, PossibleSurvivor (a policy
                         exists, its reach is open, and another licence keeps Intune whoever it reaches), Survivor, Netted, Zero, NeedsPlan1 (no saving was measured to set the
                         cost against: the cost of keeping Intune is stated and nothing is netted or compared), NoPrice, UnknownScope,
                         UnknownOther, UnknownReach (PRESENT, but the reach was not established because a read did not finish: withheld like
                         UNKNOWN), UnknownSurvivor (Get-IntuneAppProtectionSentence words each). Once the collector ran and the source carries Intune,
                         every state has a kind: a leg with no kind is never a leg that ran.
          NetAnnual      with -MonthlyBefore (the monthly saving BEFORE this leg, after every other netting, measured from a PRICED source): Round((MonthlyBefore -
                         price) * 12, 2) when that is above zero (Kind Netted), else 0 (Kind Zero: keeping Intune costs at least what the downgrade saves); $null
                         otherwise. Without -MonthlyBefore (an unpriced source, or nothing measured) a required leg is Kind NeedsPlan1 and nothing is netted
          MonthlyPrice / PriceMissing   the loaded price as a [decimal], and whether there is none (a missing price is Kind NoPrice: nothing is netted
                         and no saving is counted)

        TargetBundles counts as a licence that keeps Intune (it is "another license on this account after the downgrade" as far as the card is concerned);
        neither shipped route has a target that carries it, so it is pinned on synthetic catalogue rows. UNKNOWN is never turned into a deduction and a
        NOT RUN seat is never touched: Kind is '' and nothing else is set.
    .PARAMETER Ctx
        The account.
    .PARAMETER Tenant
        TenantContext: IntuneAppProtection and SkuData.
    .PARAMETER RemovedSku
        The held licence the downgrade removes (the held spelling).
    .PARAMETER TargetSku
        The licence it moves to.
    .PARAMETER SurvivorPool
        The account's held licences with the ones earlier cards claim for removal already left out.
    .PARAMETER DisabledPlans
        The account's flat set of switched-off plans (UserDisabledPlansMap), or $null.
    .PARAMETER LicenseOffTokens
        The account's per-licence switched-off map (Get-LoaUserLicenseOffEntry), or $null; it wins over the flat set.
    .PARAMETER MonthlyBefore
        The monthly saving before this leg, measured from a PRICED source (an unpriced source has no saving to measure: pass $null, and the leg says what
        keeping Intune takes without netting or comparing anything).
    .OUTPUTS
        Hashtable of State, Scope, FailureReason, PolicyCount, SourceBundles, TargetBundles, Survives, Required, Review, Withhold, MonthlyPrice, PriceMissing,
        Kind and NetAnnual.
    #>
    [OutputType([hashtable])]
    [CmdletBinding()]
    param(
        [AllowNull()]$Ctx,
        [AllowNull()]$Tenant,
        [AllowNull()][AllowEmptyString()][string]$RemovedSku,
        [AllowNull()][AllowEmptyString()][string]$TargetSku,
        [AllowNull()][AllowEmptyCollection()][string[]]$SurvivorPool,
        [AllowNull()]$DisabledPlans,
        [AllowNull()]$LicenseOffTokens,
        [AllowNull()][Nullable[decimal]]$MonthlyBefore = $null
    )
    $state = Get-IntuneAppProtectionState -Ctx $Ctx -Tenant $Tenant
    $skuData = $null
    if ($Tenant -is [System.Collections.IDictionary] -and ([System.Collections.IDictionary]$Tenant).Contains('SkuData')) { $skuData = ([System.Collections.IDictionary]$Tenant)['SkuData'] }
    $sourceBundles = Test-LoaSkuRowCarriesToken -Sku $RemovedSku -Token 'INTUNE_A' -SkuData $skuData
    $targetBundles = Test-LoaSkuRowCarriesToken -Sku $TargetSku -Token 'INTUNE_A' -SkuData $skuData
    $survives = [bool](Test-ComplianceTokenSurvives -SkuList $SurvivorPool -RemovedSku $RemovedSku -Token 'INTUNE_A' -SkuData $skuData -DisabledPlans $DisabledPlans -LicenseOffTokens $LicenseOffTokens)
    $price = [decimal](Get-SkuMonthlyPrice 'INTUNE_A')
    $priceMissing = ($price -le 0)
    if ($priceMissing) { $price = [decimal]0 }

    $keeps = ($targetBundles -or $survives)
    $required = ($state.State -eq 'Present' -and $state.Scope -eq 'Covered' -and $sourceBundles -and -not $keeps)
    # B-Unknown, clarified by the owner on 2026-11-07: an UNRESOLVED reach (a read that did not finish, so whether a policy applies to this account
    # was not established) is withheld like an Unknown state; a reach left open on a complete read (PossiblyCovered: a filtered assignment) keeps the
    # figure at Review.
    $unresolved = ($state.State -eq 'Present' -and $state.Scope -eq 'PossiblyCovered' -and $sourceBundles -and -not $keeps)
    $reachUnread = ($state.State -eq 'Present' -and $state.Scope -eq 'Unresolved' -and $sourceBundles -and -not $keeps)
    $review = ($required -or $unresolved -or $reachUnread)
    $withhold = (($state.State -eq 'Unknown' -or $reachUnread) -and $sourceBundles -and -not $keeps)

    $kind = ''
    $netAnnual = $null
    if ($sourceBundles) {
        if ($state.State -eq 'Absent') { $kind = 'Absent' }
        elseif ($state.State -eq 'Unknown') {
            if ($keeps) { $kind = 'UnknownSurvivor' }
            elseif ($state.FailureReason -eq 'MissingScope') { $kind = 'UnknownScope' }
            else { $kind = 'UnknownOther' }
        }
        elseif ($state.State -eq 'Present') {
            if ($state.Scope -eq 'NotCovered') { $kind = 'NotCovered' }
            elseif ($state.Scope -eq 'Covered') {
                if ($keeps) { $kind = 'Survivor' }
                elseif ($priceMissing) { $kind = 'NoPrice' }
                elseif ($null -eq $MonthlyBefore) { $kind = 'NeedsPlan1' }
                else {
                    # Netted and Zero set the price of Intune Plan 1 against a saving the CALLER measured from a priced source: with none, nothing is netted and
                    # nothing is said to be worth more or less than the cost of keeping Intune (NeedsPlan1).
                    $net = [math]::Round(([decimal]$MonthlyBefore - $price) * 12, 2)
                    if ($net -gt 0) { $kind = 'Netted'; $netAnnual = $net } else { $kind = 'Zero'; $netAnnual = [decimal]0 }
                }
            }
            elseif ($keeps) { $kind = 'PossibleSurvivor' }
            elseif ($state.Scope -eq 'Unresolved') { $kind = 'UnknownReach' }
            else { $kind = 'Possible' }
        }
    }
    return @{
        State         = $state.State
        Scope         = $state.Scope
        FailureReason = $state.FailureReason
        PolicyCount   = $state.PolicyCount
        SourceBundles = $sourceBundles
        TargetBundles = $targetBundles
        Survives      = $survives
        Required      = $required
        Review        = $review
        Withhold      = $withhold
        MonthlyPrice  = $price
        PriceMissing  = $priceMissing
        Kind          = $kind
        NetAnnual     = $netAnnual
    }
}

# Display only. Both reviewed copy and the CSV-based alternative must
# recognize the same disclosure, without copying arbitrary account text.
function Test-LoaIntuneReachGap([string]$Tag, [string]$Text) {
    if ($Tag -notin 'E3_TO_E1','BIZ_PREMIUM_WASTE','EXO_ONLY_DOWNGRADE') { return $false }
    $gap = (Get-IntuneAppProtectionSentence -Leg @{Kind='UnknownReach'}).Trim()
    return $gap -and $Text.Contains($gap)
}

function Get-IntuneAppProtectionSentence {
    <#
    .SYNOPSIS
        THE wording source for every sentence about Intune app protection: 260's card, 225's note, and 255 through Get-IntuneDependencyFinding.
    .DESCRIPTION
        Lane B (B2). One place, so the three scenarios cannot drift apart and a reviewer reads the owner's wording once. Takes the leg
        (Get-IntuneAppProtectionLeg: its Kind says which sentence) or, for -Form Shelfware, any state (Get-IntuneAppProtectionState). Every sentence a
        card carries is a sentence of its own: a leading space, a capital, a stop, no semicolon, no "This" or "It" opener, at most 40 words (the dashboards
        split prose into bullets on a stop and a capital, and a bullet over 40 words fails the budget). None says "unused" or "every user", and a
        sentence of a card that books nothing carries no booking voice (no "saves", no "frees", no "Potential annual savings") and no annual figure.

          Standalone    the sentence for the Kind (260's card; 255 appends it after a failed device inventory):
                          Absent, NotCovered, Possible (names the target), PossibleSurvivor, Survivor, Netted (names the Intune Plan 1 price), Zero (the price),
                          NeedsPlan1 (the price, and no figure to net it from), NoPrice, UnknownScope (the owner's text, two sentences, word for word), UnknownOther,
                          UnknownReach (two sentences), UnknownSurvivor
          Conditional   the comparison sentence of an UNKNOWN card that books nothing, quoting -Annual (the figure BEFORE any leg):
                        "... would be worth about <EUR>X/yr -- shown for comparison only, not booked here." No label the euro badge matches
          DevicesNone   255's Intune sentence when the account has no enrolled devices, with the Kind folded in: ONE sentence where one fits (every
                        Kind but UnknownScope, UnknownOther and UnknownReach, which need a second), so the card gains no bullet
          DevicesFound  255's Intune sentence when devices are enrolled: the tail that replaces "so device management would need to be replaced ..."
                        for Netted (both dependencies kept through Intune Plan 1), '' for every other Kind (the device sentence stands as it was)
          Shelfware     225's note: "No Intune device management (MDM) was found" and what the evidence says of app protection; the text of today for
                        NotRun (a null, text or NOT RUN state)

        -NoFigure is for a card that prints no savings figure: a Netted leg then reads as NeedsPlan1 (a card cannot say "netted out of the savings figure"
        when it prints none). Every other kind is unchanged.

        Returns '' when there is nothing to say (no leg, a Kind of '', or NOT RUN in the sentence forms).
    .PARAMETER Leg
        The leg or state.
    .PARAMETER TargetName
        The target's friendly name (Possible names it); a blank reads "the target license".
    .PARAMETER Form
        Standalone (default), Conditional, DevicesNone, DevicesFound or Shelfware.
    .PARAMETER Annual
        The annual figure the Conditional form quotes.
    .PARAMETER NoFigure
        The card prints no savings figure: a Netted leg reads as NeedsPlan1.
    .OUTPUTS
        [string]
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowNull()]$Leg,
        [AllowNull()][AllowEmptyString()][string]$TargetName = '',
        [ValidateSet('Standalone', 'Conditional', 'DevicesNone', 'DevicesFound', 'Shelfware')][string]$Form = 'Standalone',
        [AllowNull()][Nullable[decimal]]$Annual = $null,
        [switch]$NoFigure
    )
    $state = ''
    $kind = ''
    $price = [decimal]0
    if ($Leg -is [System.Collections.IDictionary]) {
        $legMap = [System.Collections.IDictionary]$Leg
        if (([System.Collections.IDictionary]$legMap).Contains('State') -and $legMap['State'] -is [string]) { $state = $legMap['State'] }
        if (([System.Collections.IDictionary]$legMap).Contains('Kind') -and $legMap['Kind'] -is [string]) { $kind = $legMap['Kind'] }
        if (([System.Collections.IDictionary]$legMap).Contains('MonthlyPrice')) {
            $rawPrice = $legMap['MonthlyPrice']
            if ($rawPrice -is [decimal] -or $rawPrice -is [int] -or $rawPrice -is [double]) { $price = [decimal]$rawPrice }
        }
    }
    if ($Form -eq 'Shelfware') {
        $stem = 'No Intune device management (MDM) was found'
        switch ($state) {
            'Absent'  { return "$stem, and no Intune app protection or app configuration policy is configured in this tenant." }
            'Present' { return "$stem, but Intune app protection policies exist in this tenant." }
            'Unknown' { return "$stem, and Intune app protection could not be checked this run." }
            default   { return "$stem, and Intune app protection without enrollment (MAM) was not assessed." }
        }
    }
    if ($kind.Length -eq 0) { return '' }
    if ($NoFigure -and $kind -eq 'Netted') { $kind = 'NeedsPlan1' }
    $priceText = [string][char]0x20AC + $price.ToString('N2', [cultureinfo]::InvariantCulture) + '/mo'
    $target = 'the target license'
    if (-not [string]::IsNullOrWhiteSpace($TargetName)) { $target = $TargetName.Trim() }

    if ($Form -eq 'Conditional') {
        if (($kind -ne 'UnknownScope' -and $kind -ne 'UnknownOther' -and $kind -ne 'UnknownReach') -or $null -eq $Annual) { return '' }
        return " Once app-protection requirements are checked and none applies, this downgrade would be worth about $([char]0x20AC)$(([decimal]$Annual).ToString('N2', [cultureinfo]::InvariantCulture))/yr -- shown for comparison only, not booked here."
    }
    if ($Form -eq 'DevicesFound') {
        if ($kind -eq 'Netted') { return ", and Intune app protection also applies, so this comparison keeps both through Intune Plan 1 ($priceText, netted out of the savings figure)." }
        if ($kind -eq 'NeedsPlan1') { return ", and Intune app protection also applies, so keeping both after this downgrade would need Intune Plan 1 ($priceText)." }
        return ''
    }
    if ($Form -eq 'DevicesNone') {
        $none = ' No Intune-enrolled devices were found for this account'
        switch ($kind) {
            'Absent'          { return "$none and no Intune app protection or app configuration policy is configured in this tenant, so no Intune dependency was detected." }
            'NotCovered'      { return "$none, and Intune app protection policies exist in this tenant, but none is assigned to this account." }
            'Possible'        { return "$none, but an Intune app protection policy exists in this tenant and whether it applies to this account could not be determined, so confirm it before downgrading." }
            'PossibleSurvivor' { return "$none, and an Intune app protection policy exists in this tenant, but another license on this account keeps providing Intune after this downgrade." }
            'Survivor'        { return "$none, and Intune app protection applies to it, but another license on this account keeps providing Intune after this downgrade." }
            'Netted'          { return "$none, but Intune app protection applies to it, so this comparison keeps that protection through Intune Plan 1 ($priceText, netted out of the savings figure)." }
            'Zero'            { return "$none, but Intune app protection applies to it, and keeping that protection through Intune Plan 1 ($priceText) would cost at least as much as this downgrade would be worth." }
            'NeedsPlan1'      { return "$none, but Intune app protection applies to it, and keeping that protection after this downgrade would need Intune Plan 1 ($priceText)." }
            'NoPrice'         { return "$none, but Intune app protection applies to it, and Intune Plan 1 has no list price on file, so the cost of keeping it could not be netted and no saving is counted." }
            # The owner's text stays two sentences of its own, so the device fact is a sentence of its own before it.
            'UnknownScope'    { return "$none. App-protection requirements could not be checked because the required permission has not been consented. Complete consent and rerun before acting on this downgrade." }
            'UnknownOther'    { return "$none, but Intune app protection policies could not be read completely this run, so app-protection requirements could not be checked. Rerun before acting on this downgrade." }
            'UnknownSurvivor' { return "$none, and Intune app protection policies could not be read this run, but another license on this account keeps providing Intune after this downgrade." }
            'UnknownReach'    { return "$none, and Intune app protection policies exist in this tenant, but whether one applies to this account could not be established because their assignments or group members were only partly read. Rerun before acting on this downgrade." }
            default           { return '' }
        }
    }
    switch ($kind) {
        'Absent'          { return ' No Intune app protection or app configuration policy is configured in this tenant.' }
        'NotCovered'      { return ' Intune app protection policies exist in this tenant, but none is assigned to this account.' }
        'Possible'        { return " An Intune app protection policy exists in this tenant, and whether it applies to this account could not be determined, so confirm it before downgrading to $target, which does not include Intune." }
        'PossibleSurvivor' { return ' An Intune app protection policy exists in this tenant, and another license on this account keeps providing Intune after this downgrade.' }
        'Survivor'        { return ' Intune app protection applies to this account, and another license on this account keeps providing Intune after this downgrade.' }
        'Netted'          { return " Intune app protection applies to this account, so this comparison keeps it through Intune Plan 1 ($priceText, netted out of the savings figure)." }
        'Zero'            { return " Intune app protection applies to this account, and keeping it through Intune Plan 1 ($priceText) would cost at least as much as this downgrade would be worth." }
        'NeedsPlan1'      { return " Intune app protection applies to this account, and keeping it after this downgrade would need Intune Plan 1 ($priceText)." }
        'NoPrice'         { return ' Intune app protection applies to this account, but Intune Plan 1 has no list price on file, so the cost of keeping it could not be netted and no saving is counted.' }
        'UnknownScope'    { return ' App-protection requirements could not be checked because the required permission has not been consented. Complete consent and rerun before acting on this downgrade.' }
        'UnknownOther'    { return ' Intune app protection policies could not be read completely this run, so app-protection requirements could not be checked. Rerun before acting on this downgrade.' }
        'UnknownSurvivor' { return ' Intune app protection policies could not be read this run, but another license on this account keeps providing Intune after this downgrade.' }
        'UnknownReach'    { return ' Intune app protection policies exist in this tenant, but whether one applies to this account could not be established because their assignments or group members were only partly read. Rerun before acting on this downgrade.' }
        default           { return '' }
    }
}

# Lane C. The Graph governance features scenario 200 reads (EntraCollection's $script:EntraGovernanceFeatures, in the same order), and how a card names
# them: the use (what the account does), the data (what the audit reads), and the phrase of the absence sentence.
$script:EntraGovernanceFeatureOrder = @('PimGroups', 'Approvers', 'AccessReviews', 'AccessPackages')
$script:EntraGovernanceUse = @{
    PimGroups      = 'has an eligible or time-bound membership or ownership of a PIM-managed group'
    Approvers      = 'approves PIM activation requests'
    AccessReviews  = 'takes part in an access review'
    AccessPackages = 'has an access package assignment'
}
$script:EntraGovernanceTopic = @{
    PimGroups      = 'PIM for Groups membership or ownership'
    Approvers      = 'approving PIM activations'
    AccessReviews  = 'access reviews'
    AccessPackages = 'access packages'
}
$script:EntraGovernanceData = @{
    PimGroups      = 'PIM for Groups assignments'
    Approvers      = 'PIM approval settings'
    AccessReviews  = 'access reviews'
    AccessPackages = 'access package assignments'
}
# The one place the Azure exclusion is worded (owner decision 2026-11-07): it ships once, on an emitted ENTRA_P2_DOWNGRADE card, only once the collector ran.
$script:EntraGovernanceAzureSentence = 'Azure-resource PIM is outside this assessment.'

function Get-EntraGovernanceState {
    <#
    .SYNOPSIS
        What the audit knows about ONE account's dependence on the Graph governance features that need Entra ID P2 (or ID Governance).
    .DESCRIPTION
        Lane C. EntraCollection's Get-EntraGovernanceEvidence reads PIM for Groups, PIM activation approvers, access reviews and access packages, and
        TenantContext carries the result as EntraGovernance. This reads it, for one account, into a state scenario 200 (and, through it, 232) decides on:
          NotRun   the TenantContext has no such key, it is not a dictionary, or Loaded is not a real $true: the collector has not run, and every figure,
                   confidence and sentence stays what it was before the collector existed (evidence first)
          Present  the account is in a feature's DependentUpns: a positive the reads established, kept whatever else was not read (owner rule: incomplete
                   data never erases a known reason to keep the entitlement)
          Unknown  no positive, and an unfinished read leaves THIS account's reach open for at least one feature: it is in that feature's UnresolvedUpns, or
                   an UnresolvedAllExcept entry for the feature does not name it, or a structure that decides it cannot be read, or the account cannot be
                   identified. Per account (owner, 2026-11-07, as B-Unknown's F-B2): an unfinished read that settles this account leaves it out of Unknown
          Absent   no positive and nothing open for this account: the enumeration was complete (Test-EvidenceEnumerationComplete), or every unfinished read
                   was settled for this account
        Completeness is decided ONLY through Test-EvidenceEnumerationComplete; a count is never consulted. Property-guarded throughout (it runs inside
        scenario Evaluate blocks, where a thrown error would delete the assessment): every doubt is Unknown, never Absent.
    .PARAMETER Ctx
        The account (a [UserContext], or anything that carries a UPN). Its UPN is compared trimmed and case-insensitively.
    .PARAMETER Tenant
        TenantContext; the evidence is its EntraGovernance key.
    .OUTPUTS
        Hashtable @{ State; Features [string[]] (the features the account depends on, in feature order); OpenFeatures [string[]] (the features left open
        for it, in feature order, Unknown only); Gaps [hashtable] (open feature -> the collector's reason for it, 'Unknown' when none was given) }.
    #>
    [OutputType([hashtable])]
    [CmdletBinding()]
    param([AllowNull()]$Ctx, [AllowNull()]$Tenant)
    $result = @{ State = 'NotRun'; Features = [string[]]@(); OpenFeatures = [string[]]@(); Gaps = @{} }
    $evidence = $null
    if ($Tenant -is [System.Collections.IDictionary] -and ([System.Collections.IDictionary]$Tenant).Contains('EntraGovernance')) { $evidence = ([System.Collections.IDictionary]$Tenant)['EntraGovernance'] }
    if ($evidence -isnot [System.Collections.IDictionary]) { return $result }
    $ev = [System.Collections.IDictionary]$evidence
    $loaded = $null
    if (([System.Collections.IDictionary]$ev).Contains('Loaded')) { $loaded = $ev['Loaded'] }
    if ($loaded -isnot [bool] -or -not $loaded) { return $result }

    $features = $script:EntraGovernanceFeatureOrder
    $reasons = $null
    if (([System.Collections.IDictionary]$ev).Contains('FeatureReasons')) { $reasons = $ev['FeatureReasons'] }
    $openAll = {
        param([string]$Why)
        $result.State = 'Unknown'
        $result.Features = [string[]]@()
        $result.OpenFeatures = [string[]]@($features)
        foreach ($feature in $features) { $result.Gaps[$feature] = $Why }
        return $result
    }

    $upn = ''
    if ($Ctx -is [System.Collections.IDictionary]) {
        if (([System.Collections.IDictionary]$Ctx).Contains('UPN')) { $upn = "$(([System.Collections.IDictionary]$Ctx)['UPN'])" }
    } elseif ($null -ne $Ctx -and $null -ne $Ctx.PSObject.Properties['UPN']) {
        $upn = "$($Ctx.UPN)"
    }
    $upn = $upn.Trim().ToLowerInvariant()
    if ($upn.Length -eq 0) { return (& $openAll 'Unidentified') }

    # Positives first: a dependency the reads established survives every unfinished read.
    $dependents = $null
    if (([System.Collections.IDictionary]$ev).Contains('DependentUpns')) { $dependents = $ev['DependentUpns'] }
    $present = [System.Collections.Generic.List[string]]::new()
    $unreadablePositive = $false
    if ($dependents -is [System.Collections.IDictionary]) {
        foreach ($feature in $features) {
            $set = $null
            if (([System.Collections.IDictionary]$dependents).Contains($feature)) { $set = $dependents[$feature] }
            $membership = Get-LoaUpnSetMembership -Set $set -Upn $upn
            if ($membership -eq 'yes') { $present.Add($feature) } elseif ($membership -eq 'unreadable') { $unreadablePositive = $true }
        }
    } else {
        $unreadablePositive = $true
    }
    if ($present.Count -gt 0) {
        $result.State = 'Present'
        $result.Features = $present.ToArray()
        return $result
    }

    # The reason a feature is not complete, in the collector's words; '' when it gave none (the feature is complete).
    $reasonOf = {
        param([string]$Feature)
        if ($reasons -is [System.Collections.IDictionary] -and ([System.Collections.IDictionary]$reasons).Contains($Feature)) {
            $text = ([System.Collections.IDictionary]$reasons)[$Feature]
            if ($text -is [string] -and $text.Trim().Length -gt 0) { return $text.Trim() }
        }
        return ''
    }
    if ($unreadablePositive) { return (& $openAll 'Unknown') }
    if (Test-EvidenceEnumerationComplete -Evidence $ev) { $result.State = 'Absent'; return $result }

    # Not complete: per account and per feature, is this account's reach left open?
    $named = $null
    if (([System.Collections.IDictionary]$ev).Contains('UnresolvedUpns')) { $named = $ev['UnresolvedUpns'] }
    $allExcept = $null
    if (([System.Collections.IDictionary]$ev).Contains('UnresolvedAllExcept')) { $allExcept = $ev['UnresolvedAllExcept'] }
    if ($named -isnot [System.Collections.IDictionary] -or $allExcept -isnot [System.Collections.IEnumerable] -or $allExcept -is [string] -or $allExcept -is [System.Collections.IDictionary]) {
        $result.State = 'Unknown'
        $result.OpenFeatures = [string[]]@($features)
        foreach ($feature in $features) { $why = & $reasonOf $feature; if ($why -eq '') { $why = 'Unknown' }; $result.Gaps[$feature] = $why }
        return $result
    }
    $open = [System.Collections.Generic.List[string]]::new()
    foreach ($feature in $features) {
        $isOpen = $false
        $set = $null
        if (([System.Collections.IDictionary]$named).Contains($feature)) { $set = $named[$feature] }
        # A missing named set is an empty one only for a feature the collector reports complete; for any other feature it is unreadable.
        $featureReason = & $reasonOf $feature
        if ($null -eq $set) { if ($featureReason -ne '') { $isOpen = $true } }
        elseif ((Get-LoaUpnSetMembership -Set $set -Upn $upn) -ne 'no') { $isOpen = $true }
        foreach ($entry in $allExcept) {
            if ($entry -isnot [System.Collections.IDictionary]) { $isOpen = $true; continue }
            if (-not ([System.Collections.IDictionary]$entry).Contains('Feature') -or [string]$entry['Feature'] -ne $feature) { continue }
            $except = $null
            if (([System.Collections.IDictionary]$entry).Contains('Except')) { $except = $entry['Except'] }
            if ((Get-LoaUpnSetMembership -Set $except -Upn $upn) -ne 'yes') { $isOpen = $true }
        }
        # A feature the collector reports not complete but that recorded nothing this reader can see is open: an unaccounted failure is never an absence.
        if (-not $isOpen -and $featureReason -ne '') {
            $accounted = @($allExcept | Where-Object { $_ -is [System.Collections.IDictionary] -and ([System.Collections.IDictionary]$_).Contains('Feature') -and [string]$_['Feature'] -eq $feature }).Count -gt 0
            if (-not $accounted -and ($null -eq $set -or @($set).Count -eq 0)) { $isOpen = $true }
        }
        if ($isOpen) {
            $open.Add($feature)
            if ($featureReason -eq '') { $featureReason = 'Unknown' }
            $result.Gaps[$feature] = $featureReason
        }
    }
    if ($open.Count -gt 0) {
        $result.State = 'Unknown'
        $result.OpenFeatures = $open.ToArray()
        return $result
    }
    $result.State = 'Absent'
    return $result
}

function Join-EntraGovernanceList {
    # "A", "A and B", "A, B and C" (no serial comma), with the given conjunction.
    param([string[]]$Items, [string]$Conjunction = 'and')
    $list = @($Items | Where-Object { $_ })
    if ($list.Count -eq 0) { return '' }
    if ($list.Count -eq 1) { return $list[0] }
    return (($list[0..($list.Count - 2)] -join ', ') + " $Conjunction " + $list[-1])
}

function Get-EntraGovernanceText {
    <#
    .SYNOPSIS
        The sentences scenario 200 (and 232, following it) adds once the governance collector ran, for one Get-EntraGovernanceState answer.
    .DESCRIPTION
        Lane C. Returns a hashtable of sentences, each with a leading space, capitalised and period-terminated (the dashboards split a body into bullets
        on a stop followed by a capital), each under the 40-word bullet budget for the shipped feature set:
          Absent      " No eligible or time-bound PIM for Groups membership or ownership, PIM approval role, access review or access package assignment was
                      found for this account." -- names exactly the features read, never more
          Use         Present: " The account <uses, joined>." -- '' for any other state
          Requirement Present: " Microsoft licensing requires Entra ID P2 or Microsoft Entra ID Governance for that use, so a downgrade to Entra ID P1 is
                      not counted here." -- '' for any other state
          Prerequisite Present: " Entra ID P1 would keep that use only with Microsoft Entra ID Governance added, which itself needs Entra ID P1 or P2." -- ''
                      otherwise
          Gap         Unknown: " Whether this account depends on <topics, joined with or> could not be assessed because <the one gap>." or, with several
                      gaps, " Whether ... could not be assessed." followed by one capitalised sentence per gap -- the
                      text says the dependency could not be assessed, never that it is absent; '' for any other state
          Azure       " Azure-resource PIM is outside this assessment." for every state but NotRun; '' for NotRun (the sentence ships only with the collector)
        NotRun gives '' everywhere: every card stays what it was before the collector existed.
    .PARAMETER State
        A Get-EntraGovernanceState answer.
    #>
    [OutputType([hashtable])]
    [CmdletBinding()]
    param([AllowNull()]$State)
    $text = @{ Absent = ''; Use = ''; Requirement = ''; Prerequisite = ''; Gap = ''; Azure = '' }
    $stateName = ''
    if ($State -is [System.Collections.IDictionary] -and ([System.Collections.IDictionary]$State).Contains('State')) { $stateName = [string]$State['State'] }
    if ($stateName -notin @('Absent', 'Present', 'Unknown')) { return $text }
    $text.Azure = " $script:EntraGovernanceAzureSentence"
    if ($stateName -eq 'Absent') {
        $text.Absent = ' No eligible or time-bound PIM for Groups membership or ownership, PIM approval role, access review or access package assignment was found for this account.'
        return $text
    }
    if ($stateName -eq 'Present') {
        $uses = @(@($State['Features']) | Where-Object { $script:EntraGovernanceUse.ContainsKey([string]$_) } | ForEach-Object { $script:EntraGovernanceUse[[string]$_] })
        if ($uses.Count -eq 0) { $uses = @('depends on an Entra ID governance feature') }
        $text.Use = " The account $(Join-EntraGovernanceList -Items $uses)."
        $text.Requirement = ' Microsoft licensing requires Entra ID P2 or Microsoft Entra ID Governance for that use, so a downgrade to Entra ID P1 is not counted here.'
        $text.Prerequisite = ' Entra ID P1 would keep that use only with Microsoft Entra ID Governance added, which itself needs Entra ID P1 or P2.'
        return $text
    }
    $openFeatures = @(@($State['OpenFeatures']) | ForEach-Object { [string]$_ } | Where-Object { $script:EntraGovernanceTopic.ContainsKey($_) })
    if ($openFeatures.Count -eq 0) { $openFeatures = @($script:EntraGovernanceFeatureOrder) }
    $gaps = @{}
    if (([System.Collections.IDictionary]$State).Contains('Gaps') -and $State['Gaps'] -is [System.Collections.IDictionary]) { $gaps = $State['Gaps'] }
    $topics = @($openFeatures | ForEach-Object { $script:EntraGovernanceTopic[$_] })
    $clauses = [System.Collections.Generic.List[string]]::new()
    $scopeData = [System.Collections.Generic.List[string]]::new()
    $pageData = [System.Collections.Generic.List[string]]::new()
    $partData = [System.Collections.Generic.List[string]]::new()
    $whoData = [System.Collections.Generic.List[string]]::new()
    $discovery = $false
    $approverRule = $false
    foreach ($feature in $openFeatures) {
        $reason = 'Unknown'
        if ($gaps.Contains($feature) -and $gaps[$feature] -is [string]) { $reason = $gaps[$feature] }
        $data = $script:EntraGovernanceData[$feature]
        switch ($reason) {
            'MissingScope'       { $scopeData.Add($data) }
            'GroupDiscovery'     { $discovery = $true }
            'PagingFailure'      { $pageData.Add($data) }
            'MalformedPage'      { $pageData.Add($data) }
            'Error'              { $pageData.Add($data) }
            'Unidentified'       { $whoData.Add($data) }
            'UnresolvedApprover' { $approverRule = $true }
            default              { $partData.Add($data) }
        }
    }
    if ($scopeData.Count -gt 0) { $clauses.Add("the app registration has no consent to read $(Join-EntraGovernanceList -Items $scopeData.ToArray())") }
    if ($discovery) { $clauses.Add('PIM-managed groups could not all be discovered') }
    if ($pageData.Count -gt 0) { $clauses.Add("part of the $(Join-EntraGovernanceList -Items $pageData.ToArray()) could not be read") }
    if ($partData.Count -gt 0) { $clauses.Add("the $(Join-EntraGovernanceList -Items $partData.ToArray()) were only partly read") }
    if ($whoData.Count -gt 0) { $clauses.Add("someone in the $(Join-EntraGovernanceList -Items $whoData.ToArray()) could not be identified") }
    if ($approverRule) { $clauses.Add('some approvers are set by a rule this audit cannot resolve into people') }
    $opener = "Whether this account depends on $(Join-EntraGovernanceList -Items $topics -Conjunction 'or') could not be assessed"
    # One cause: one sentence. Several: the opener, then one short sentence per cause, so no rendered bullet runs past the 40-word budget.
    if ($clauses.Count -eq 1) { $text.Gap = " $opener because $($clauses[0])."; return $text }
    $text.Gap = " $opener." + (($clauses | ForEach-Object { " $($_.Substring(0,1).ToUpperInvariant())$($_.Substring(1))." }) -join '')
    return $text
}

function Get-ExoRetentionLicenseNote {
    <#
    .SYNOPSIS
        Three-state disclosure of the ORG-WIDE PURVIEW RETENTION licensing gap that an
        Exchange Online Plan 2 -> Plan 1 downgrade opens on a covered mailbox. Consumed by
        120-ExoRightSizing.

    .DESCRIPTION
        THE FINDING (FU-CR1), and what it is NOT. The question originally raised was whether
        an org-wide retention policy makes the Plan 2 -> Plan 1 downgrade unsafe because of
        the Recoverable Items quota. That premise is DEAD: Microsoft Learn ("Recoverable
        Items folder in Exchange Online") raises the quota "when you place a mailbox on
        Litigation Hold or In-Place Hold or if a Microsoft 365 or Office 365 retention policy
        is applied to the mailbox" -- the trigger is the hold or the retention policy itself,
        and no licence plan appears anywhere in that rule. 120 already hard-gates on
        IsLitigationHold and AutoExpandingArchive, so nothing further is owed on that axis.

        The REAL exposure is LICENSING. Microsoft Purview service description
        (learn.microsoft.com/office365/servicedescriptions/microsoft-365-service-descriptions/
        microsoft-365-tenantlevel-services-licensing-guidance/microsoft-purview-service-description),
        verbatim:

          "For organization-wide, location-wide, or include/exclude retention policies, the
           following licenses provide user rights: 1. Microsoft 365 E5/A5/G5/E3/A3/G3,
           Business Premium ... 4. Office 365 E5/A5/G5/E3/A3/G3. If the retention policy
           location is an Exchange mailbox, then the following licenses also provide user
           rights: 1. Exchange Plan 2 2. Exchange Online Archiving"

        Exchange Online Plan 1 is ABSENT from every one of those lists, and the same page
        adds: "Any user benefiting from the service requires a license... For user mailboxes,
        the user must have the required license assigned." So a retention-covered mailbox
        moved from Plan 2 to Plan 1 keeps its hold and keeps its data, but the seat is left
        UNLICENSED for a retention service it still benefits from -- unless the Exchange
        Online Archiving add-on is bought alongside Plan 1.

        That is a LICENSING-COMPLIANCE disclosure, not a data-loss risk, which is precisely
        why this helper moves NO money: the caller keeps its savings figure on every arm in
        every state, and only the wording (plus, on the measured-positive arm, the
        confidence) changes.

        *** THE GATE IS LOCATION-SCOPED. THIS IS THE CORRECTNESS CONSTRAINT. ***
        The same Learn page, verbatim: "If the retention policy location is Microsoft Teams
        chats, channels, or private channels, then the following licenses also provide user
        rights...: Microsoft 365 E5/G5/A5/E3/G3/A3/F3/F1, Business Basic, Business Standard,
        and Business Premium; Office 365 E5/G5/A5/E3/G3/A3/F3/E1/G1". A Teams-location (or
        SharePoint-only) retention policy is therefore licensed perfectly well on
        Plan-1-class seats and MUST NOT raise this caveat. The gate keys on ENABLED policies
        whose Workload includes Exchange -- NEVER on mere policy existence. Dropping the
        Workload filter converts a correct silence into a false accusation on every
        Teams-only tenant; the Teams-only control in tests/Helpers.Tests.ps1 is the pin that
        stops exactly that, and it is mutation-verified.

        WHY THE UNMEASURED ARM SPEAKS AT ALL. Per the pinned owner decision on the retention
        fetch (Get-RetentionCompliancePolicy is not exposed to the app's S&C session on the
        reference tenant), Unmeasured is the EXPECTED live state here, not a rare edge case.
        Staying silent there would quietly drop the entire disclosure on precisely the runs
        that matter, so this arm keeps the ask and names its cause -- the repo's
        maximize-usable-signals rule (keep the ask + name the cause), the same shape as the
        three dependency-finding helpers above. It deliberately does NOT demote confidence
        and does NOT zero anything: hedge-in-text/keep-the-money is the house convention for
        a TENANT-LEVEL unmeasured fact (the 255/256/260 CA precedent), because the fact is
        not about this user and one failed tenant fetch must not silently reprice every seat.

    .PARAMETER Tenant
        TenantContext. Reads ComplianceData only -- ComplianceCollection.psm1's contract:
        Loaded, RetentionPoliciesLoaded, and RetentionPolicies (rows carrying
        Name/Mode/Enabled/Workload, produced by `Select-Object Name, Mode, Enabled,
        Workload`). A null Tenant, an absent ComplianceData, Loaded false or
        RetentionPoliciesLoaded false ALL read as Unmeasured: a failed fetch must never read
        as a confirmed clear. Back-compat: a ComplianceData that carries policy data but
        lacks the RetentionPoliciesLoaded key reads as loaded -- the documented PR #47
        fixture idiom already shared with 260/285 and Get-AipDependencyFinding.

        SHAPE CAVEAT, stated because it is an assumption and not an observation: the
        Enabled and Workload shapes are derived from ComplianceCollection's
        `Select-Object Name, Mode, Enabled, Workload` contract and have NEVER been seen
        from a live tenant here -- the retention fetch is not exposed to the app's S&C
        session on the reference tenant, which is why Unmeasured is the expected live
        state. Both reads are therefore written to fail toward Clear (silence) on any
        shape they do not recognise, never toward the accusation.

    .OUTPUTS
        Hashtable @{ State = 'Positive'|'Clear'|'Unmeasured'; Note = [string]; Demote = [bool] }.
        Note carries its own leading space and is '' on Clear, so a caller may splice it
        unconditionally. Demote is advisory only -- the caller owns Confidence.
    #>
    [CmdletBinding()]
    param(
        [AllowNull()]
        [hashtable]$Tenant
    )

    $unmeasuredNote = " NOTE: whether a Purview retention policy covers Exchange mailboxes could not be checked this run, and Exchange Online Plan 1 is not on Microsoft's license list for organization-wide retention policies -- verify before downgrading."

    $comp = $null
    if ($null -ne $Tenant -and $Tenant.ContainsKey('ComplianceData')) { $comp = $Tenant.ComplianceData }

    # Every read below is Contains-guarded rather than a bare dot-read: the orchestrator runs
    # under Set-StrictMode -Version Latest, where a missing key read as a property THROWS
    # instead of returning $null, and a throw inside Evaluate is swallowed by ScenarioEngine's
    # own try/catch -- it would delete 120's whole assessment silently.
    $measured = $false
    if ($comp -is [System.Collections.IDictionary]) {
        $loaded = $comp.Contains('Loaded') -and $comp['Loaded']
        if ($loaded) {
            $measured = (-not $comp.Contains('RetentionPoliciesLoaded')) -or $comp['RetentionPoliciesLoaded']
        }
    }
    if (-not $measured) {
        return @{ State = 'Unmeasured'; Note = $unmeasuredNote; Demote = $false }
    }

    $policies = @()
    if ($comp.Contains('RetentionPolicies') -and $null -ne $comp['RetentionPolicies']) {
        $policies = @($comp['RetentionPolicies'])
    }

    # Reads one field off a policy row whether it arrived as a PSCustomObject (the production
    # shape, from Select-Object) or as a hashtable (a hand-built fixture), and without
    # throwing under StrictMode when the field is absent.
    $readField = {
        param($Row, [string]$Name)
        if ($null -eq $Row) { return $null }
        if ($Row -is [System.Collections.IDictionary]) {
            if ($Row.Contains($Name)) { return $Row[$Name] }
            return $null
        }
        $prop = $Row.PSObject.Properties[$Name]
        if ($null -eq $prop) { return $null }
        return $prop.Value
    }

    $matchCount = 0
    foreach ($p in $policies) {
        # `-eq $true` semantics (expressed as -ne for the skip), NEVER truthiness. A
        # bare `-not $v` reads ANY non-empty string as true, so a property deserialized
        # as the STRING 'False' -- the shape EXO's REST-backed cmdlets can return --
        # would count a DISABLED policy, print the measured-Positive sentence and demote
        # Confidence. That is BF-170's class exactly; see modules/ExoCollection.psm1:104
        # for the same guard on EnableATPForSPOTeamsODB. The comparison is total: native
        # $true/$false pass through, 'True'/'False' compare as strings and land
        # correctly, and every other shape ($null, '', '0', an absent property) fails
        # toward Clear -- silence, which is the safe direction for an accusing caveat.
        if ((& $readField $p 'Enabled') -ne $true) { continue }
        # Mode is DELIBERATELY ignored. The value set Get-RetentionCompliancePolicy returns
        # for it is not established here, and for a hedged verify-first caveat that carries
        # no money OVER-inclusion is the safe direction: a test-mode policy wrongly counted
        # adds a caveat the reader can dismiss in a moment, while a wrongly excluded
        # enforcing policy hides a real licensing gap for good.
        $workload = & $readField $p 'Workload'
        # Workload may arrive as a bare string, a comma-joined string, or an array --
        # normalize all three shapes to one string before matching.
        if ((@($workload) -join ',') -match '(?i)exchange') { $matchCount++ }
    }

    if ($matchCount -le 0) {
        # MEASURED NEGATIVE -> SILENCE, by design, and this is the one place this helper
        # differs in shape from the three dependency-finding helpers above. Those replace a
        # pre-existing ask on the card; 120 has no retention ask for a determined negative to
        # replace, so a sentence here would be pure noise on every card of every tenant
        # without Exchange-workload retention -- the anti-upsell rule. Reached when no
        # policies exist, when none of them is Enabled, and -- the load-bearing case -- when
        # every enabled one is scoped to Teams or SharePoint only.
        return @{ State = 'Clear'; Note = ''; Demote = $false }
    }

    $countPhrase = Get-LoaCountPhrase -Count $matchCount -Singular 'enabled Purview retention policy' -Plural 'enabled Purview retention policies'
    # TWO sentences, deliberately. The callout renderer ejects exactly ONE sentence into its
    # own styled block, so the action half must be a sentence of its own or it would be
    # stranded inside the callout; and it must open with a CAPITAL ("Verify"), because both
    # dashboards split on (?<=[.!?])\s+(?=[A-Z0-9]) with no /i, so a lowercase follow-on
    # silently GLUES onto the previous bullet (the PR #107 class).
    # It also NAMES ITS OWN SUBJECT rather than pointing back at the NOTE. formatRecBody
    # renders plain bullets BEFORE callouts, so this sentence appears ABOVE the NOTE that
    # would have introduced it: a back-reference dangled, the reader meeting "that retention
    # coverage" a line before it was defined.
    $note = " NOTE: this tenant has $countPhrase covering Exchange, and Exchange Online Plan 1 is not on Microsoft's license list for organization-wide retention policies -- Exchange Online Plan 2 and the Exchange Online Archiving add-on are." +
            " Verify this mailbox does not rely on Purview retention coverage before downgrading, or plan the Archiving add-on alongside Plan 1."
    return @{ State = 'Positive'; Note = $note; Demote = $true }
}

# -- Exchange data loss prevention right (audit finding 37) -------------------------------------
# Exchange Online Plan 2 carries Microsoft Purview DLP for Exchange; Plan 1 does not. One reader says
# whether a DLP policy covers the mailbox and one gate says whether a licence change may be booked.
# Policy shapes follow a redacted Get-DlpCompliancePolicy capture: every Exchange selector is a
# collection, empty when unused. Anything else reads as Unknown, never as "not covered".

# Licences Microsoft lists for the standard DLP service (Exchange, SharePoint, OneDrive) that can sit
# beside an Exchange plan. Owner decision for finding 37: these two only.
$script:LoaExchangeDlpSurvivorSkus = @('SHAREPOINTENTERPRISE', 'WACONEDRIVEENTERPRISE')

# Licences that carry the right and whose catalogue entry does not say so: most have a price or a name only, and the F5
# Security and Compliance part number has plan data without it. Source: Microsoft's subscription suites table (it lists
# Exchange Online Plan 2 and Purview DLP under E3, E5 and E7, A3, A5 and A7, G3, G5 and G7) and the Purview service
# description (read 2026-12-14); for Exchange Enterprise CAL Services, the Exchange Online Protection service
# description. Office 365 E4 and the unattended, developer and hub editions are on none of these pages: they are held
# as the plans they are editions of, because holding books nothing unsupported.
$script:LoaExchangeDlpUncataloguedCarrierSkus = @(
    'MICROSOFT_365_E7'
    'Microsoft_365_Business_Premium_Donation_(Non_Profit_Pricing)'   # the nonprofit grant of Business Premium itself
    'SPE_E3_RPA1', 'SPE_E3_USGOV_DOD', 'SPE_E3_USGOV_GCCHIGH', 'SPE_E5_USGOV_GCCHIGH', 'Microsoft_365_E3', 'Microsoft_365_E5'
    'M365_G3_GOV', 'M365_G3_RPA1_GOV', 'M365_G5_GCC', 'M365_G5_GOV'
    'M365EDU_A3_STUUSEBNFT', 'M365EDU_A3_STUUSEBNFT_RPA1', 'M365EDU_A5_NOPSTNCONF_STUUSEBNFT'
    'M365_A5_SUITE_COMPONENTS_FACULTY', 'Microsoft 365 A3 Suite features for faculty'
    'DEVELOPERPACK', 'ENTERPRISEWITHSCAL', 'ENTERPRISEPACKPLUS_FACULTY', 'ENTERPRISEPACKPLUS_STUDENT'
    'ENTERPRISEPACKWITHOUTPROPLUS_GOV', 'ENTERPRISEPACK_GOV', 'ENTERPRISEPREMIUM_FACULTY', 'ENTERPRISEPREMIUM_GOV'
    'ENTERPRISEPACK_USGOV_DOD', 'ENTERPRISEPACK_USGOV_GCCHIGH'
    'ENTERPRISEPREMIUM_NOPBIPBX_GOV', 'ENTERPRISEPREMIUM_NOPSTNCONF_NOPBI_GOV', 'ENTERPRISEPREMIUM_STUDENT'
    'EXCHANGEENTERPRISE_FACULTY', 'EXCHANGEENTERPRISE_GOV', 'EOP_ENTERPRISE_PREMIUM'
    'SPE_F5_COMP_AR_D_USGOV_DOD', 'SPE_F5_COMP_AR_USGOV_GCCHIGH', 'SPE_F5_COMP_GCC', 'M365_SECURITY_COMPLIANCE_FOR_FLW'
)

function ConvertFrom-LoaDlpSenderGroupEntry {
    <#
    .SYNOPSIS
        The Entra object ID of one ExchangeSenderMemberOf / ...Exception entry, or $null.
    .DESCRIPTION
        The observed entry is a JSON string carrying ExternalDirectoryObjectId and
        RecipientTypeDetails. Any other shape gives $null, and so does a dynamic group, whose
        membership a directory listing does not show.
    #>
    param([AllowNull()] $Entry)
    if ($Entry -isnot [string] -or -not $Entry.TrimStart().StartsWith('{')) { return $null }
    try { $parsed = ConvertFrom-Json -InputObject $Entry -ErrorAction Stop } catch { return $null }
    if ($null -eq $parsed -or -not $parsed.PSObject.Properties['ExternalDirectoryObjectId'] -or
        -not $parsed.PSObject.Properties['RecipientTypeDetails']) { return $null }
    $details = "$($parsed.RecipientTypeDetails)".Trim()
    if (-not $details -or $details -match 'Dynamic') { return $null }
    $guid = [guid]::Empty
    if (-not [guid]::TryParse("$($parsed.ExternalDirectoryObjectId)", [ref]$guid) -or $guid -eq [guid]::Empty) { return $null }
    return $guid.ToString()
}

# The two DLP policy modes that record what a policy would do and enforce nothing.
$script:LoaDlpSimulationModes = @('TestWithNotifications', 'TestWithoutNotifications')

function Get-LoaDlpValue {
    param([AllowNull()] $Source, [string]$Name)
    if ($Source -is [System.Collections.IDictionary]) {
        if ($Source.Contains($Name)) { return , $Source[$Name] }
        return $null
    }
    if ($null -ne $Source -and $Source.PSObject.Properties[$Name]) { return , $Source.PSObject.Properties[$Name].Value }
    return $null
}

# A selector that must be present: its entries, or $null when the value is not a collection.
function Get-LoaDlpSelector {
    param($Policy, [string]$Name)
    $value = Get-LoaDlpValue -Source $Policy -Name $Name
    if ($null -eq $value -or $value -is [string] -or $value -is [System.Collections.IDictionary] -or
        $value -isnot [System.Collections.IEnumerable]) { return $null }
    return , @($value)
}

# 'In' (a direct member of one group), 'Out' (shown to be a member of none) or 'Maybe'.
function Get-LoaDlpMembership {
    param([object[]]$Entries, [string]$Upn, [AllowNull()] $Groups, [bool]$IdentityKnown)
    $allOut = $true
    foreach ($entry in $Entries) {
        $id = ConvertFrom-LoaDlpSenderGroupEntry -Entry $entry
        $group = if ($id -and $Groups -is [System.Collections.IDictionary] -and $Groups.Contains($id)) { $Groups[$id] } else { $null }
        if ($null -eq $group) { $allOut = $false; continue }
        if ($group['DirectUpns'].Contains($Upn)) { return 'In' }
        # A nested member is only a possible member: whether the policy expands nesting is not established.
        if ($group['AllUpns'].Contains($Upn) -or $group['Complete'] -ne $true -or -not $IdentityKnown) { $allOut = $false }
    }
    if ($allOut) { return 'Out' }
    return 'Maybe'
}

# One policy for one mailbox: 'Enforced', 'Simulation', 'Unresolved', 'Excluded' or 'None'.
function Get-LoaDlpPolicyVerdict {
    param($Policy, [string]$Upn, [AllowNull()] $Groups, [bool]$IdentityKnown)
    $mode = "$(Get-LoaDlpValue -Source $Policy -Name 'Mode')".Trim()
    if ($mode -in 'Disable', 'PendingDeletion') { return 'None' }

    $location      = Get-LoaDlpSelector -Policy $Policy -Name 'ExchangeLocation'
    $memberOf      = Get-LoaDlpSelector -Policy $Policy -Name 'ExchangeSenderMemberOf'
    $memberExcept  = Get-LoaDlpSelector -Policy $Policy -Name 'ExchangeSenderMemberOfException'
    $adaptive      = Get-LoaDlpSelector -Policy $Policy -Name 'ExchangeAdaptiveScopes'
    $adaptExcept   = Get-LoaDlpSelector -Policy $Policy -Name 'ExchangeAdaptiveScopesException'
    $directSender  = Get-LoaDlpSelector -Policy $Policy -Name 'ExchangeSender'
    $senderExcept  = Get-LoaDlpSelector -Policy $Policy -Name 'ExchangeSenderException'
    foreach ($required in @(, $location) + @(, $memberOf) + @(, $memberExcept) + @(, $adaptive) + @(, $adaptExcept) + @(, $directSender) + @(, $senderExcept)) {
        if ($null -eq $required) { return 'Unresolved' }
    }
    # No Exchange selector filled at all: the policy gives no Exchange cover (the Workload text cannot say so).
    if (($location.Count + $memberOf.Count + $adaptive.Count + $directSender.Count +
         $memberExcept.Count + $adaptExcept.Count + $senderExcept.Count) -eq 0) { return 'None' }

    $excluded = if ($memberExcept.Count -gt 0) {
        Get-LoaDlpMembership -Entries $memberExcept -Upn $Upn -Groups $Groups -IdentityKnown $IdentityKnown
    } else { 'Out' }
    if ($excluded -eq 'In') { return 'Excluded' }
    if ($adaptExcept.Count -gt 0 -or $senderExcept.Count -gt 0) { $excluded = 'Maybe' }

    $included = if ($adaptive.Count -gt 0 -or $directSender.Count -gt 0 -or
                    $location.Count -ne 1 -or "$($location[0])".Trim() -ine 'All') { 'Maybe' }
                elseif ($memberOf.Count -eq 0) { 'In' }
                else { Get-LoaDlpMembership -Entries $memberOf -Upn $Upn -Groups $Groups -IdentityKnown $IdentityKnown }
    if ($included -eq 'Out') { return 'None' }
    if ($mode -in $script:LoaDlpSimulationModes) { return 'Simulation' }
    if ($included -ne 'In' -or $excluded -ne 'Out' -or $mode -ne 'Enable' -or
        (Get-LoaDlpValue -Source $Policy -Name 'Enabled') -ne $true) { return 'Unresolved' }
    return 'Enforced'
}

function Get-LoaDlpAllScope {
    <#
    .SYNOPSIS
        What an All entry on one policy location reaches: 'None', 'Wide', 'Narrowed' or 'Unread'.
    .DESCRIPTION
        Sender selectors, shared-by selectors, location exceptions, adaptive scopes and administrative units
        narrow a location that still reads All. 'Wide' is the single entry All with each of them present as a
        list and empty. 'Narrowed' is one that names something. 'Unread' is neither shown: a setting or the
        entry is not the list expected, or a setting holds only blank entries. 'None' is no All entry. Mode
        and Enabled are the caller's question.
    #>
    param(
        [AllowNull()] $Policy,
        [Parameter(Mandatory)]
        [ValidateSet('ExchangeLocation', 'SharePointLocation', 'OneDriveLocation', 'TeamsLocation', 'EndpointDlpLocation')]
        [string] $Location
    )
    # The service hands the All entry back as an object: compare its text.
    $value = Get-LoaDlpValue -Source $Policy -Name $Location
    if (@(@($value) | ForEach-Object { "$_".Trim() }) -inotcontains 'All') { return 'None' }
    $selectors = switch ($Location) {
        'ExchangeLocation'    { 'ExchangeSender', 'ExchangeSenderException', 'ExchangeSenderMemberOf',
                                'ExchangeSenderMemberOfException', 'ExchangeAdaptiveScopes', 'ExchangeAdaptiveScopesException' }
        'SharePointLocation'  { 'SharePointLocationException', 'SharePointAdaptiveScopes', 'SharePointAdaptiveScopesException' }
        'OneDriveLocation'    { 'OneDriveLocationException', 'OneDriveSharedBy', 'OneDriveSharedByMemberOf', 'ExceptIfOneDriveSharedBy',
                                'ExceptIfOneDriveSharedByMemberOf', 'OneDriveAdaptiveScopes', 'OneDriveAdaptiveScopesException' }
        'TeamsLocation'       { 'TeamsLocationException', 'TeamsAdaptiveScopes', 'TeamsAdaptiveScopesException' }
        'EndpointDlpLocation' { 'EndpointDlpLocationException', 'EndpointDlpAdaptiveScopes', 'EndpointDlpAdaptiveScopesException' }
    }
    $unread = $false
    foreach ($name in @($selectors) + 'PolicyRBACScopes') {
        $entries = Get-LoaDlpSelector -Policy $Policy -Name $name
        if ($null -eq $entries) { $unread = $true; continue }
        if (@($entries | Where-Object { "$_".Trim() }).Count -gt 0) { return 'Narrowed' }
        # Blank entries name nobody: the setting is shown neither to narrow nor to be empty.
        if ($entries.Count -gt 0) { $unread = $true }
    }
    $entry = Get-LoaDlpSelector -Policy $Policy -Name $Location
    if ($unread -or $null -eq $entry -or $entry.Count -ne 1) { return 'Unread' }
    return 'Wide'
}

function Get-LoaDlpPremiumAllScope {
    <#
    .SYNOPSIS
        For each premium DLP workload a policy that is on puts on All, what those entries reach.
    .DESCRIPTION
        A hashtable keyed 'Teams chat' / 'Endpoint DLP'; a workload no such policy puts on All has no key.
        'Unread' wins over any other reading: one entry that may reach everyone leaves the question open.
    #>
    param([AllowNull()] $ComplianceData)
    $found = @{}
    $policies = Get-LoaDlpValue -Source $ComplianceData -Name 'DlpPolicies'
    foreach ($policy in @($policies)) {
        if ($null -eq $policy -or "$(Get-LoaDlpValue -Source $policy -Name 'Mode')" -in 'Disable', 'PendingDeletion') { continue }
        foreach ($premium in @(@{ Name = 'Teams chat'; Location = 'TeamsLocation' }, @{ Name = 'Endpoint DLP'; Location = 'EndpointDlpLocation' })) {
            $scope = Get-LoaDlpAllScope -Policy $policy -Location $premium.Location
            if ($scope -ne 'None' -and $found[$premium.Name] -ne 'Unread') { $found[$premium.Name] = $scope }
        }
    }
    return $found
}

function Get-LoaDlpSimulationOnlyWorkload {
    <#
    .SYNOPSIS
        The workloads whose tenant-wide DLP policies are all in simulation mode.
    .DESCRIPTION
        'Exchange', 'SharePoint', 'OneDrive', 'Teams chat' and 'Endpoint DLP'. A policy in simulation mode
        enforces nothing, so a card must not call the workload's policies active. One tenant-wide policy that
        is not in simulation keeps the workload out.
    #>
    param([AllowNull()] $ComplianceData)
    $locations = [ordered]@{ 'Exchange' = 'ExchangeLocation'; 'SharePoint' = 'SharePointLocation'; 'OneDrive' = 'OneDriveLocation'
        'Teams chat' = 'TeamsLocation'; 'Endpoint DLP' = 'EndpointDlpLocation' }
    $simulationOnly = @{}
    $policies = Get-LoaDlpValue -Source $ComplianceData -Name 'DlpPolicies'
    foreach ($policy in @($policies)) {
        if ($null -eq $policy) { continue }
        $mode = "$(Get-LoaDlpValue -Source $policy -Name 'Mode')"
        if ($mode -in 'Disable', 'PendingDeletion') { continue }
        $simulated = $mode -in $script:LoaDlpSimulationModes
        foreach ($workload in $locations.Keys) {
            if ((Get-LoaDlpAllScope -Policy $policy -Location $locations[$workload]) -ne 'Wide') { continue }
            $simulationOnly[$workload] = $simulated -and ($simulationOnly[$workload] -ne $false)
        }
    }
    return @($locations.Keys | Where-Object { $simulationOnly[$_] -eq $true })
}

function Test-LoaDlpPremiumSimulationOnly {
    <#
    .SYNOPSIS
        Whether premium DLP (Teams chat or Endpoint DLP) is on All in simulation mode only.
    .DESCRIPTION
        $true needs a premium policy in simulation mode whose All entry is Wide, and no policy outside
        simulation whose premium All entry is Wide or Unread: one that is Unread may reach everyone. A
        Narrowed one reaches only some users. Such a tenant has premium DLP configured, not enforced.
    #>
    param([AllowNull()] $ComplianceData)
    $simulated = $false
    $policies = Get-LoaDlpValue -Source $ComplianceData -Name 'DlpPolicies'
    foreach ($policy in @($policies)) {
        if ($null -eq $policy) { continue }
        $mode = "$(Get-LoaDlpValue -Source $policy -Name 'Mode')"
        if ($mode -in 'Disable', 'PendingDeletion') { continue }
        foreach ($location in 'TeamsLocation', 'EndpointDlpLocation') {
            $scope = Get-LoaDlpAllScope -Policy $policy -Location $location
            if ($mode -in $script:LoaDlpSimulationModes) { if ($scope -eq 'Wide') { $simulated = $true } }
            elseif ($scope -in 'Wide', 'Unread') { return $false }
        }
    }
    return $simulated
}

function Test-LoaDlpTargetSimulationOnly {
    <#
    .SYNOPSIS
        Whether every policy that is on and targets one premium workload is in simulation mode.
    .DESCRIPTION
        'Teams chat' or 'Endpoint DLP'. -PolicyName limits the question to the named policies. $false where
        no such policy targets the workload: simulation is only said of a policy that was read.
    #>
    param(
        [AllowNull()] $ComplianceData,
        [Parameter(Mandatory)][ValidateSet('Teams chat', 'Endpoint DLP')] [string] $Workload,
        [AllowNull()] [string[]] $PolicyName
    )
    $location = if ($Workload -eq 'Teams chat') { 'TeamsLocation' } else { 'EndpointDlpLocation' }
    $found = $false
    $policies = Get-LoaDlpValue -Source $ComplianceData -Name 'DlpPolicies'
    foreach ($policy in @($policies)) {
        if ($null -eq $policy) { continue }
        $mode = "$(Get-LoaDlpValue -Source $policy -Name 'Mode')"
        if ($mode -in 'Disable', 'PendingDeletion') { continue }
        if ($PSBoundParameters.ContainsKey('PolicyName') -and "$(Get-LoaDlpValue -Source $policy -Name 'Name')" -notin $PolicyName) { continue }
        $entries = Get-LoaDlpValue -Source $policy -Name $location
        if (@($entries | Where-Object { "$_".Trim() }).Count -eq 0) { continue }
        if ($mode -notin $script:LoaDlpSimulationModes) { return $false }
        $found = $true
    }
    return $found
}

function Test-LoaDlpEnforcedMayReach {
    <#
    .SYNOPSIS
        Whether a policy outside simulation mode may cover an account that no such policy names for a premium workload.
    .DESCRIPTION
        'Teams chat' or 'Endpoint DLP'. An All entry that other settings narrow may reach anyone. A named entry
        may reach the account only where the scope lookup could not resolve that entry: one that did not resolve
        on another location or another policy says nothing about this one.
    #>
    param(
        [AllowNull()] $ComplianceData,
        [Parameter(Mandatory)][ValidateSet('Teams chat', 'Endpoint DLP')] [string] $Workload
    )
    $location = if ($Workload -eq 'Teams chat') { 'TeamsLocation' } else { 'EndpointDlpLocation' }
    $unread = Get-LoaDlpValue -Source $ComplianceData -Name 'DlpUnresolvedEntries'
    $unresolved = @(@($unread) | ForEach-Object { "$_".Trim() } | Where-Object { $_ })
    $policies = Get-LoaDlpValue -Source $ComplianceData -Name 'DlpPolicies'
    foreach ($policy in @($policies)) {
        if ($null -eq $policy) { continue }
        $mode = "$(Get-LoaDlpValue -Source $policy -Name 'Mode')"
        if ($mode -in 'Disable', 'PendingDeletion' -or $mode -in $script:LoaDlpSimulationModes) { continue }
        $entries = Get-LoaDlpValue -Source $policy -Name $location
        $named = @(@($entries) | ForEach-Object { "$_".Trim() } | Where-Object { $_ })
        if ($named -icontains 'All' -or @($named | Where-Object { $unresolved -icontains $_ }).Count -gt 0) { return $true }
    }
    return $false
}

function Test-LoaDlpAllMayReach {
    <#
    .SYNOPSIS
        Whether a policy with an All entry covers, or may cover, this account.
    .DESCRIPTION
        For a card that wants to say the account was found in no policy: other settings narrow an All
        entry, and the per-user scope lookup does not read them. Only the Exchange sender selectors are
        resolved per account; an All entry on any other location of a policy that is on may cover anyone.
        $false only where every Exchange All policy is shown to leave this mailbox out and no policy that
        is on has an All entry elsewhere.
    #>
    param(
        [Parameter(Mandatory)] $Ctx,
        [AllowNull()] $Tenant
    )
    $data = Get-LoaDlpValue -Source $Tenant -Name 'ComplianceData'
    $policies = Get-LoaDlpValue -Source $data -Name 'DlpPolicies'
    $groups = Get-LoaDlpValue -Source $data -Name 'DlpSenderGroups'
    $identities = Get-LoaDlpValue -Source $data -Name 'DlpIdentityUpns'
    $upn = "$($Ctx.UPN)".Trim().ToLowerInvariant()
    $identityKnown = ($null -ne $identities) -and $identities.Contains($upn)
    foreach ($policy in @($policies)) {
        if ($null -eq $policy) { continue }
        if ("$(Get-LoaDlpValue -Source $policy -Name 'Mode')" -notin 'Disable', 'PendingDeletion') {
            foreach ($name in 'SharePointLocation', 'OneDriveLocation', 'TeamsLocation', 'EndpointDlpLocation') {
                $elsewhere = Get-LoaDlpValue -Source $policy -Name $name
                if (@(@($elsewhere) | ForEach-Object { "$_".Trim() }) -icontains 'All') { return $true }
            }
        }
        $location = Get-LoaDlpValue -Source $policy -Name 'ExchangeLocation'
        if (@(@($location) | ForEach-Object { "$_".Trim() }) -inotcontains 'All') { continue }
        $verdict = Get-LoaDlpPolicyVerdict -Policy $policy -Upn $upn -Groups $groups -IdentityKnown $identityKnown
        if ($verdict -notin 'None', 'Excluded') { return $true }
    }
    return $false
}

function Get-LoaDlpLimitedPremiumNote {
    <#
    .SYNOPSIS
        The premium DLP sentences of 260 and 285, for each workload a read policy targets; '' for none.
    .DESCRIPTION
        The caller has already ruled out an enforced tenant-wide premium policy. A workload on All in
        simulation mode only is said to enforce nothing, and a policy for it outside simulation is named
        apart. An All entry whose narrowing settings were not read is stated as a scope that is not
        established, not as a limit. A workload whose policies all run in simulation mode is said to.
    #>
    param([AllowNull()] $ComplianceData)
    $scoped = "$(Get-LoaDlpValue -Source $ComplianceData -Name 'DlpE5ScopedWorkloads')"
    $targets = @(
        if ($scoped -match 'Teams Chat') { 'Teams chat' }
        if ($scoped -match 'Endpoint DLP') { 'Endpoint DLP' }
    )
    $onAll = Get-LoaDlpPremiumAllScope -ComplianceData $ComplianceData
    $simulatedOnAll = @(Get-LoaDlpSimulationOnlyWorkload -ComplianceData $ComplianceData)
    return (@($targets | ForEach-Object {
                $simulatedOnly = Test-LoaDlpTargetSimulationOnly -ComplianceData $ComplianceData -Workload $_
                $mode = if ($simulatedOnly) { ' in simulation mode' } else { '' }
                if ($simulatedOnAll -contains $_) {
                    "A tenant-wide DLP policy for $_ is in simulation mode and enforces nothing."
                    if (-not $simulatedOnly) { "Another DLP policy, not in simulation mode, targets $_ for some users." }
                }
                elseif ($onAll[$_] -eq 'Unread') { "A DLP policy is configured to target $_$mode. The audit could not establish its full scope." }
                else { "A DLP policy targets $_ for some users$mode." }
            }) -join ' ')
}

function Get-LoaExchangeDlpCover {
    <#
    .SYNOPSIS
        Whether an Exchange DLP policy covers one mailbox: Covered, Excluded, NotCovered or Unknown.
    .DESCRIPTION
        Reads TenantContext.ComplianceData. NotCovered and Excluded need a complete policy read.
        Across policies: enforced cover, then anything uncertain, then an exclusion, then nothing.
        Conditions names why a state is Unknown: AccessDenied, Skipped, Simulation, Unresolved.
    #>
    param(
        [Parameter(Mandatory)] $Ctx,
        [AllowNull()] $Tenant
    )
    $data = Get-LoaDlpValue -Source $Tenant -Name 'ComplianceData'
    if ($data -isnot [System.Collections.IDictionary] -or $data.Count -eq 0) {
        return @{ State = 'Unknown'; Conditions = [string[]]@('Skipped') }
    }
    $readState = "$($data['DlpReadState'])"
    if ($data['Loaded'] -ne $true) {
        $why = switch ($readState) { 'AccessDenied' { 'AccessDenied' } 'Failed' { 'Unresolved' } default { 'Skipped' } }
        return @{ State = 'Unknown'; Conditions = [string[]]@($why) }
    }
    $complete = ($data['DlpPoliciesLoaded'] -is [bool]) -and $data['DlpPoliciesLoaded'] -and $data.Contains('DlpPolicies')
    $upn = "$($Ctx.UPN)".Trim().ToLowerInvariant()
    $identities = $data['DlpIdentityUpns']
    $identityKnown = ($null -ne $identities) -and $identities.Contains($upn)
    $verdicts = @(foreach ($policy in @($data['DlpPolicies'] | Where-Object { $null -ne $_ })) {
        Get-LoaDlpPolicyVerdict -Policy $policy -Upn $upn -Groups $data['DlpSenderGroups'] -IdentityKnown $identityKnown
    })
    if ($verdicts -contains 'Enforced') { return @{ State = 'Covered'; Conditions = [string[]]@() } }
    $conditions = [System.Collections.Generic.List[string]]::new()
    if (-not $complete) { $conditions.Add($(if ($readState -eq 'AccessDenied') { 'AccessDenied' } else { 'Unresolved' })) }
    if ($verdicts -contains 'Simulation') { $conditions.Add('Simulation') }
    if ($verdicts -contains 'Unresolved' -and -not $conditions.Contains('Unresolved')) { $conditions.Add('Unresolved') }
    if ($conditions.Count -gt 0) { return @{ State = 'Unknown'; Conditions = [string[]]$conditions.ToArray() } }
    $state = if ($verdicts -contains 'Excluded') { 'Excluded' } else { 'NotCovered' }
    return @{ State = $state; Conditions = [string[]]@() }
}

function Get-LoaExchangeDlpGate {
    <#
    .SYNOPSIS
        Whether a change that removes an Exchange Online Plan 2 licence, or a suite carrying its right, may be booked, and the words.
    .DESCRIPTION
        Not asked, and never blocked, for an account shown to have no Exchange Online mailbox
        (Test-NoCloudMailbox: on-premises or none; an unknown location is not shown).
        Otherwise blocked when the mailbox is Covered or Unknown and no other held licence is shown to keep the
        right: a survivor is held, is not removed by this change or claimed by an earlier priced card,
        and has no service plan switched off on its own assignment. RemovedSkus is what the caller's
        change removes. Note starts with a space and is '' for a confirmed clear mailbox.
    #>
    param(
        [Parameter(Mandatory)] $Ctx,
        [AllowNull()] $Tenant,
        [AllowNull()] $PriorResults,
        [AllowEmptyCollection()][string[]]$RemovedSkus = @(),
        # What the closing check comes before: a card that removes the licence rather than downgrades it says so.
        [string]$Before = 'downgrading'
    )
    # An Exchange Online policy has no mailbox to act on where there is shown to be none.
    if (Test-NoCloudMailbox -Ctx $Ctx) {
        return @{ Blocked = $false; State = 'NoCloudMailbox'; Survivors = [string[]]@(); Note = '' }
    }
    $cover = Get-LoaExchangeDlpCover -Ctx $Ctx -Tenant $Tenant
    if ($cover.State -in 'NotCovered', 'Excluded') {
        return @{ Blocked = $false; State = $cover.State; Survivors = [string[]]@(); Note = '' }
    }
    $state = $cover.State
    $conditions = $cover.Conditions
    # A policy on every mailbox says nothing about a mailbox this run never saw: no cloud location, no mailbox type, no usage-report row.
    if ($state -eq 'Covered' -and $Ctx.MailboxLocation -ne 'Cloud' -and [string]::IsNullOrWhiteSpace($Ctx.MailboxType) -and $null -eq $Ctx.Mailbox) {
        $state = 'Unknown'
        $conditions = [string[]]@('Unresolved')
    }
    $sentences = [System.Collections.Generic.List[string]]::new()
    if ($state -eq 'Covered') { $sentences.Add('An Exchange data loss prevention policy covers this mailbox.') }
    foreach ($condition in $conditions) {
        $sentences.Add($(switch ($condition) {
            'AccessDenied' { 'The audit could not verify Exchange data loss prevention coverage because access to the policy read was denied.' }
            'Skipped'      { 'Exchange data loss prevention coverage was not checked in this run.' }
            'Simulation'   { 'An Exchange data loss prevention policy in simulation mode may apply to this mailbox.' }
            default        { 'The audit could not determine whether an Exchange data loss prevention policy covers this mailbox.' }
        }))
    }

    $survivors = [System.Collections.Generic.List[string]]::new()
    # Without both switched-off-plan maps no assignment can be shown to be fully on.
    if ((Get-LoaDlpValue -Source $Tenant -Name 'UserDisabledPlansMap') -is [System.Collections.IDictionary] -and
        (Get-LoaDlpValue -Source $Tenant -Name 'UserLicenseOffTokensMap') -is [System.Collections.IDictionary]) {
        $offEntry = Get-LoaUserLicenseOffEntry -Ctx $Ctx -Tenant $Tenant
        # Assigned before use: the helper returns the set behind a unary comma.
        $claimed = Get-PriorClaimedSkus -PriorResults $PriorResults
        $held = @($Ctx.SkuList | ForEach-Object { ("$_" -replace '[\u200B\uFEFF]', '').Trim() })
        foreach ($sku in $script:LoaExchangeDlpSurvivorSkus) {
            if ($held -notcontains $sku -or $RemovedSkus -contains $sku -or $claimed -contains $sku) { continue }
            if ($offEntry -and $offEntry.Contains($sku)) { continue }
            $survivors.Add($sku)
        }
    }
    if ($survivors.Count -gt 0) {
        $names = @($survivors | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join ' and '
        $verbs = if ($survivors.Count -gt 1) { 'stay on the account and carry' } else { 'stays on the account and carries' }
        $sentences.Add("$names $verbs the Exchange data loss prevention right after this change.")
    } else {
        $sentences.Add("Verify the remaining Exchange DLP licence before $Before.")
    }
    return @{
        Blocked   = ($survivors.Count -eq 0)
        State     = $state
        Survivors = [string[]]$survivors.ToArray()
        Note      = ' ' + ($sentences -join ' ')
    }
}

function Test-LoaHoldsExchangeDlpRight {
    <#
    .SYNOPSIS
        Whether any of these licences carries the Exchange data loss prevention right.
    .DESCRIPTION
        For a change that replaces suites, not only a standalone Plan 2: where none of the licences carries the
        right there is nothing to lose and Get-LoaExchangeDlpGate is not asked. A licence carries it when the
        catalogue marks its plan profile DlpEmailFiles, its bundle row names Exchange Online (Plan 2), it is
        Exchange Online Plan 2 itself or one of the two licences that can stay beside an Exchange plan, or it is
        on the list of carriers the catalogue has no such data for. A part number that is in no catalogue table
        answers yes. A licence with a price or a name and no plan data answers no unless it is on that list.
    #>
    param(
        [AllowEmptyCollection()][string[]]$Skus = @(),
        [AllowNull()] $Tenant
    )
    $skuData = Get-LoaDlpValue -Source $Tenant -Name 'SkuData'
    $bundles = Get-LoaDlpValue -Source $skuData -Name 'SuiteIncludes'
    $names = Get-LoaDlpValue -Source $skuData -Name 'FriendlyNames'
    $prices = Get-LoaDlpValue -Source $skuData -Name 'MonthlyPrices'
    foreach ($raw in $Skus) {
        $sku = ("$raw" -replace '[\u200B\uFEFF]', '').Trim()
        if (-not $sku) { continue }
        if ($sku -in 'EXCHANGEENTERPRISE', 'EXCHANGE_S_ENTERPRISE' -or $script:LoaExchangeDlpSurvivorSkus -contains $sku) { return $true }
        if ($script:LoaExchangeDlpUncataloguedCarrierSkus -contains $sku) { return $true }
        $caps = Get-PlanCapabilities $sku
        if ($caps -and $caps['DlpEmailFiles'] -eq $true) { return $true }
        # A bundle row names Exchange Online (Plan 2) by its part number; the service plan name is accepted too.
        if ($bundles -and $bundles.ContainsKey($sku) -and
            ($bundles[$sku] -contains 'EXCHANGEENTERPRISE' -or $bundles[$sku] -contains 'EXCHANGE_S_ENTERPRISE')) { return $true }
        if (-not $caps -and -not ($bundles -and $bundles.ContainsKey($sku)) -and
            -not ($names -and $names.ContainsKey($sku)) -and -not ($prices -and $prices.ContainsKey($sku))) { return $true }
    }
    return $false
}

function Test-LoaServiceAccount {
    <#
    .SYNOPSIS
        A service account by its sign-in name or by the Directory Synchronization role (030, 040 and the dead-account test).
    .PARAMETER IgnoreAdminNames
        admin_ and _admin@ also name human administrators (BF-103), so for an account that holds an admin role those two
        do not count.
    #>
    param([Parameter(Mandatory)] $Ctx, [switch]$IgnoreAdminNames)
    $names = 'svc_|_svc@|sync_|_sync@|noreply@|do-?not-?reply@|scanner@|printer@|fax@|room_|conf_'
    if (-not $IgnoreAdminNames) { $names += '|admin_|_admin@' }
    return [bool]($Ctx.UPN -match "($names)" -or $Ctx.AdminRoles -match 'Directory Synchronization Accounts')
}

# Audit finding 07 -- role evidence that is not complete, carried per account in MissingDataSources (and so in the 'Missing Data Sources' CSV cell):
#   AdminRoles          an admin role whose holders are not all known could apply to this account (it is not a known holder of that role)
#   AdminRolesHighPriv  the same for a HIGH-privilege role: also blocks a card that lets a low-privilege admin through
#   EntraCARoles        a Conditional Access policy names such a role and this account's place in its scope is unknown
#   EntraRiskCARoles    the same for a risk-based policy
# Unknown is never "not an admin" and never "no policy applies". It is not "an admin" either: IsAdmin and ADMIN_REVIEW need evidence.
$script:LoaRoleEvidenceTokens = @{ Admin = 'AdminRoles'; HighPrivAdmin = 'AdminRolesHighPriv'; Ca = 'EntraCARoles'; RiskCa = 'EntraRiskCARoles' }

function Get-LoaCaEvidenceView {
    # Old saved contexts and scenario fixtures predate the mapping boundary.
    # Preserve their strings and scoped flags without inventing policy names.
    param($Ctx)
    if ($null -ne $Ctx.CaScopeEvidence) { return $Ctx.CaScopeEvidence }
    $view = @{Source='Legacy'; Markers=@($Ctx.MissingDataSources)}
    foreach ($kind in 'General','Risk') {
        $risk = $kind -eq 'Risk'
        $labels = if ($risk) { $Ctx.RiskPolicies } else { $Ctx.CaPolicies }
        $flag = if ($risk) { $Ctx.MatchedScopedRiskPolicy } else { $Ctx.MatchedScopedCaPolicy }
        $role = if ($risk) { 'EntraRiskCARoles' } else { 'EntraCARoles' }
        $unknown = 'EntraCA' -in $view.Markers -or $role -in $view.Markers -or "EntraCA$kind" -in $view.Markers
        $count = 0
        foreach ($part in ([string]$labels -split ';')) { if ($part.Trim()) { $count++ } }
        $state = if ($count) { 'Covered' } elseif ($unknown) { 'Unknown' } else { 'NotCovered' }
        $view[$kind] = @{State=$state; Labels=$labels; Count=$count; Causes=@()}
        $state = if ($flag) { 'Covered' } elseif ($unknown -or "EntraCAScoped$kind" -in $view.Markers) { 'Unknown' } else { 'NotCovered' }
        $view["Scoped$kind"] = @{State=$state; Labels=''; Count=[int][bool]$flag; Causes=@()}
    }
    return $view
}

function Get-LoaRoleEvidenceToken {
    <#
    .SYNOPSIS
        The MissingDataSources token of one kind of incomplete role evidence (audit finding 07): Admin, HighPrivAdmin, Ca or RiskCa.
    #>
    param([Parameter(Mandatory)][ValidateSet('Admin', 'HighPrivAdmin', 'Ca', 'RiskCa')][string]$Kind)
    return [string]$script:LoaRoleEvidenceTokens[$Kind]
}

function Get-LoaAdminRoleCertainty {
    <#
    .SYNOPSIS
        Whether an admin role whose holders are not all known could apply to one account (audit finding 07). The ONE reading of the
        collector's role completeness; Build-UserContext stamps its answer and every card reads the stamp.
    .DESCRIPTION
        Returns @{ Unresolved; HighPrivUnresolved }. Both $false only when the role list was read (AdminRolesLoaded a real $true) AND either
        every role's holders are known (AdminRolesComplete a real $true) or the account is a known holder of every incomplete role. An absent
        or non-Boolean flag is unknown, so it is unresolved: this value BLOCKS a saving, and it fails closed to $true. HighPrivUnresolved is
        $true when one of the open roles is high-privilege, has no name, or the high-privilege list itself is missing. A complete, empty
        role group leaves the role complete and opens nothing.
    .PARAMETER HeldRoles
        The permanent role names the account is known to hold (the collector's AdminRoles entry).
    #>
    [OutputType([hashtable])]
    param([AllowNull()]$EntraData, [AllowNull()]$HeldRoles, [AllowNull()]$HighPrivRoles)
    $open = @{ Unresolved = $true; HighPrivUnresolved = $true }
    if ($EntraData -isnot [System.Collections.IDictionary]) { return $open }
    if ($EntraData['AdminRolesLoaded'] -isnot [bool] -or -not $EntraData['AdminRolesLoaded']) { return $open }
    if ($EntraData['AdminRolesComplete'] -is [bool] -and $EntraData['AdminRolesComplete']) { return @{ Unresolved = $false; HighPrivUnresolved = $false } }
    $incomplete = @($EntraData['IncompleteRoleNames'] | Where-Object { $null -ne $_ })
    # Not complete and no role named: which roles are open is unknown, so all are.
    if ($incomplete.Count -eq 0) { return $open }
    $held = @($HeldRoles | ForEach-Object { [string]$_ })
    $answer = @{ Unresolved = $false; HighPrivUnresolved = $false }
    foreach ($roleName in $incomplete) {
        $name = [string]$roleName
        if ($name.Trim() -ne '' -and $held -contains $name) { continue }
        $answer.Unresolved = $true
        $isHigh = ($name.Trim() -eq '') -or ($name -match '^[0-9a-fA-F-]{36}$') -or ($null -eq $HighPrivRoles) -or (@($HighPrivRoles) -contains $name)
        if ($isHigh) { $answer.HighPrivUnresolved = $true }
    }
    return $answer
}

function Test-LoaAdminStatusUnresolved {
    <#
    .SYNOPSIS
        True when this run could not show that the account holds no (further) admin role (audit finding 07): a card that needs a confirmed
        non-admin account stands down. Not the same as IsAdmin: an unresolved account is not treated as an admin anywhere.
    .PARAMETER HighPrivilegeOnly
        For a card that lets a low-privilege admin through: true only when an unread HIGH-privilege role could apply.
    #>
    param([Parameter(Mandatory)] $Ctx, [switch]$HighPrivilegeOnly)
    $kind = if ($HighPrivilegeOnly) { 'HighPrivAdmin' } else { 'Admin' }
    return [bool](@($Ctx.MissingDataSources) -contains $script:LoaRoleEvidenceTokens[$kind])
}

function Get-LoaCaUncheckedSentence {
    <#
    .SYNOPSIS
        The sentence a card prints when it could not check whether the account depends on Conditional Access, or '' when it could.
    .DESCRIPTION
        Two different gaps, two sentences (audit finding 07): the policies were not collected at all, or they were collected and one names an admin role whose
        holders are not all known while this account is confirmed for no policy. An account confirmed for a policy has an answer, so it gets no sentence.
        Both start with a space and a capital: the dashboards split a body on a stop followed by a capital.
    #>
    [OutputType([string])]
    param([Parameter(Mandatory)] $Ctx, [bool]$CaLoaded = $true)
    if (-not $CaLoaded) { return " Conditional Access policies could not be collected this run, so CA dependency could not be checked." }
    if ((Test-LoaCaScopeUnresolved -Ctx $Ctx) -and [string]::IsNullOrWhiteSpace([string]$Ctx.CaPolicies)) {
        return " A Conditional Access policy is scoped to an admin role whose membership was not read completely, so the CA dependency of this account could not be checked."
    }
    return ''
}
function Test-LoaCaScopeUnresolved {
    <#
    .SYNOPSIS
        True when a Conditional Access policy names a role whose holders are not all known and this account's place in its scope is unknown
        (audit finding 07). An empty CaPolicies / RiskPolicies beside it is NOT "no policy applies".
    .PARAMETER Risk
        The risk-based policies (Entra ID P2) instead of the general ones (Entra ID P1).
    #>
    param([Parameter(Mandatory)] $Ctx, [switch]$Risk)
    $kind = if ($Risk) { 'RiskCa' } else { 'Ca' }
    return [bool](@($Ctx.MissingDataSources) -contains $script:LoaRoleEvidenceTokens[$kind])
}

# The activity counts the dead-account test reads, per usage report. All must read 0.
$script:LoaDeadAccountZeroColumns = [ordered]@{
    Email      = 'Send Count', 'Read Count', 'Meeting Created Count', 'Meeting Interacted Count'
    Teams      = 'Team Chat Message Count', 'Private Chat Message Count', 'Call Count', 'Meeting Count', 'Meetings Organized Count'
    OneDrive   = 'Viewed Or Edited File Count', 'Synced File Count', 'Shared Internally File Count', 'Shared Externally File Count'
    SharePoint = 'Viewed Or Edited File Count', 'Synced File Count', 'Shared Internally File Count', 'Shared Externally File Count', 'Visited Page Count'
}

function Test-LoaMailboxRetired {
    <#
    .SYNOPSIS
        Collected data shows the account is dead, so removing its licences ends a mailbox nobody operates.
    .DESCRIPTION
        OWNER RULING 2026-12-14, an exception to the Exchange DLP gate (audit finding 37): a dead account stays booked.
        A missing or unread report or column named below counts as in use. Cloud PC, Power BI and audit-log use are extra
        evidence: they count where those were read, and their absence alone does not make an account in use.
        $true only when all of these hold:
        - a user mailbox of an account that is neither a guest nor a service account;
        - nothing goes out from it: no mailbox forwarding is set (inbox RULES that forward are not read, a limit the
          owner accepted 2026-12-14);
        - sign-in data was read and holds no recent non-interactive sign-in;
        - the Microsoft 365 Apps and Teams device reports were collected;
        - the Email, Teams, OneDrive and SharePoint reports each hold a row for the account;
        - every count named in LoaDeadAccountZeroColumns reads 0 (mail sent and read,
          meeting requests sent and answered, Teams, OneDrive, SharePoint), no
          app use, and no Cloud PC, Power BI or audit-log use. Received mail alone is not use.
        A disabled, dormant or never-signed-in account says nothing by itself. The caller does not ask this where the
        proposal keeps the mailbox or its function running (a conversion, an automation account).
    #>
    param([Parameter(Mandatory)] $Ctx, [AllowNull()] $Tenant)
    if ($Ctx.IsGuest -or (Test-LoaServiceAccount -Ctx $Ctx -IgnoreAdminNames:([bool]$Ctx.IsAdmin))) { return $false }
    if ($Ctx.MailboxType -ne 'UserMailbox') { return $false }
    if (-not [string]::IsNullOrWhiteSpace($Ctx.ForwardingTarget)) { return $false }
    if (-not $Ctx.SignInDataLoaded -or $Ctx.HasRecentNonInteractive) { return $false }
    # The app and device flags below are $false both for no use and for a report that never ran.
    $collected = @($Tenant.AvailableData)
    if ($collected -notcontains 'M365AppUsageData' -or $collected -notcontains 'TeamsDeviceData') { return $false }
    # Read the cells, not the context totals: a blank or garbled cell is 0 there.
    foreach ($source in $script:LoaDeadAccountZeroColumns.Keys) {
        if (Test-ActivityReportRowAbsent -Ctx $Ctx -Source $source) { return $false }
        foreach ($column in $script:LoaDeadAccountZeroColumns[$source]) {
            $count = ConvertTo-LoaWholeNumber (Get-LoaDlpValue -Source $Ctx.$source -Name $column)
            if ($null -eq $count -or $count -ne 0) { return $false }
        }
    }
    if ($Ctx.TeamsMeetingsOrganized -gt 0 -or $Ctx.TeamsTotal -gt 0 -or $Ctx.ODTotal -gt 0 -or $Ctx.SPTotal -gt 0) { return $false }
    foreach ($used in 'UsesDesktop', 'UsesWeb', 'UsesMobile', 'TeamsUsesDesktop', 'TeamsUsesWeb', 'TeamsUsesMobile') {
        if ($Ctx.$used) { return $false }
    }
    if (@(Get-HumanAppUseEvidence -Ctx $Ctx -Tenant $Tenant).Count -gt 0 -or (Get-LoaCopilotUse -Usage $Ctx.CopilotUsage).InUse) { return $false }
    return $true
}

function Get-LoaExchangeDlpRemovalGate {
    <#
    .SYNOPSIS
        The Exchange DLP gate for a card that removes licences from an account or converts its mailbox (finding 37).
    .DESCRIPTION
        Not blocked when the removed licences carry no right, when the account is dead (Test-LoaMailboxRetired, the owner
        ruling of 2026-12-14; not asked with -StaysInUse, where the proposal keeps the mailbox or its function running),
        or when Get-LoaExchangeDlpGate clears it:
        no cloud mailbox, no applicable policy after a complete read, or a right that stays on the account.
    #>
    param(
        [Parameter(Mandatory)] $Ctx,
        [AllowNull()] $Tenant,
        [AllowNull()] $PriorResults,
        [AllowEmptyCollection()][string[]]$RemovedSkus = @(),
        [switch]$StaysInUse,
        [string]$Before = 'removing the license'
    )
    if (-not $StaysInUse -and (Test-LoaMailboxRetired -Ctx $Ctx -Tenant $Tenant)) {
        return @{ Blocked = $false; State = 'Retired'; Survivors = [string[]]@(); Note = '' }
    }
    return Get-LoaExchangeDlpMoveGate -Ctx $Ctx -Tenant $Tenant -PriorResults $PriorResults -RemovedSkus $RemovedSkus -Before $Before
}

function Set-LoaExchangeDlpRemovalHold {
    <#
    .SYNOPSIS
        Turns a removal, conversion or downgrade card into a held one: Tier 2, Review, EUR 0, not for remediation
        (finding 37).
    .DESCRIPTION
        -Lead states what was measured and -Keep the hold, archive, policy and backup notes that still apply. Neither
        may propose the change or state a figure. -Proposal names the change that is held back. The card claims no
        licence.
    #>
    param(
        [Parameter(Mandatory)] $Rec,
        [Parameter(Mandatory)] $Gate,
        [AllowEmptyCollection()][string[]]$RemovedSkus = @(),
        [Parameter(Mandatory)][string]$Lead,
        [string]$Keep = '',
        [string]$Proposal = 'Removing the license'
    )
    $Rec.Savings    = [decimal]0
    $Rec.Confidence = 'Review'
    $Rec.Tier       = 2
    $Rec.Metadata['RemediationIneligible']  = $true
    $Rec.Metadata['ExchangeDlpBlockedSkus'] = [string[]]@($RemovedSkus)
    $Rec.Metadata.Remove('FlaggedSkus')
    $Rec.Metadata.Remove('ClaimsUnassessedCost')
    $Rec.Text = "$Lead $Proposal is not proposed while this is open.$($Gate.Note)$Keep"
}

# The cards that propose removing or converting all of an account's licenses. $true: the proposal keeps the mailbox or
# its work running, so the account is never taken as dead.
$script:LoaExchangeDlpRemovalCardTags = @{
    DISABLED_ACCOUNT = $false; DISABLED_ACCOUNT_REVIEW = $false; INACTIVE_HOLD = $false; NEVER_SIGNED_IN = $false
    DORMANT = $false; DORMANT_ADMIN = $false; NO_ACTIVITY = $false; BACKGROUND_SYNC = $false
    DISABLED_SHARED_MAILBOX = $true; SHARED_MAILBOX = $true; SHARED_MAILBOX_RETAIN = $true; SHARED_MBX_CANDIDATE = $true; AUTOMATION_ACCOUNT = $true
}

function Add-LoaExchangeDlpRemovalNote {
    <#
    .SYNOPSIS
        A removal card that books nothing still says to check the Exchange DLP right, and no remediation package acts on it.
    .DESCRIPTION
        The booked arms are held by their own scenarios. A card with one of the removal tags that books nothing (its keep and
        review cards included), where removing or converting would take the only right away, gets the gate's sentence and
        Metadata.RemediationIneligible. A Tier-1 zero becomes Tier 2: the row builder would fill in the annual cost.
        A right-size card (it carries a target or the 050 hatch) is left to its own gate. Called by Invoke-Scenarios for
        every card, so a new zero arm is covered without a call of its own.
    #>
    param([Parameter(Mandatory)] $Rec, [Parameter(Mandatory)] $Ctx, [AllowNull()] $Tenant, [AllowNull()] $PriorResults)
    if ($Rec.Savings -ne 0 -or -not $script:LoaExchangeDlpRemovalCardTags.ContainsKey("$($Rec.Tag)")) { return }
    if ($Rec.Metadata.ContainsKey('NoActRightsizeSave') -or $Rec.Metadata.ContainsKey('RightSizeTargetSku')) { return }
    if ($Rec.Metadata['RemediationIneligible'] -and $Rec.Text -match 'Verify the remaining Exchange DLP licence') { return }
    $gate = Get-LoaExchangeDlpRemovalGate -Ctx $Ctx -Tenant $Tenant -PriorResults $PriorResults -RemovedSkus @($Ctx.SkuList) `
        -StaysInUse:$script:LoaExchangeDlpRemovalCardTags["$($Rec.Tag)"]
    if (-not $gate.Blocked) { return }
    $Rec.Text = $Rec.Text.TrimEnd() + $gate.Note
    $Rec.Metadata['RemediationIneligible'] = $true
    if ($Rec.Tier -eq 1) { $Rec.Tier = 2 }
}

function Get-LoaExchangeDlpMoveGate {
    <#
    .SYNOPSIS
        Get-LoaExchangeDlpGate, asked only where a move takes the Exchange data loss prevention right away.
    .DESCRIPTION
        The before/after rule in one place: blocked only where a removed licence carries the right, no
        destination licence does, and the gate blocks. TargetSkus is what the change buys or moves to; pass
        fixed part numbers from a card's own target map, never a held or unknown one, because a part number
        in no catalogue table counts as carrying the right. A licence that merely stays is the gate's
        question (only SharePoint Online (Plan 2) and OneDrive for Business (Plan 2) count), not this one's.
    #>
    param(
        [Parameter(Mandatory)] $Ctx,
        [AllowNull()] $Tenant,
        [AllowNull()] $PriorResults,
        [AllowEmptyCollection()][string[]]$RemovedSkus = @(),
        [AllowEmptyCollection()][string[]]$TargetSkus = @(),
        [string]$Before = 'downgrading'
    )
    if (-not (Test-LoaHoldsExchangeDlpRight -Skus $RemovedSkus -Tenant $Tenant) -or
        (Test-LoaHoldsExchangeDlpRight -Skus $TargetSkus -Tenant $Tenant)) {
        return @{ Blocked = $false; State = 'NotAsked'; Survivors = [string[]]@(); Note = '' }
    }
    return Get-LoaExchangeDlpGate -Ctx $Ctx -Tenant $Tenant -PriorResults $PriorResults -RemovedSkus $RemovedSkus -Before $Before
}

function Get-StandaloneEntraP1Note {
    <#
    .SYNOPSIS
        Single source of truth for the "co-held standalone Entra ID P1 is unaffected"
        disclosure on Office 365 E3 (ENTERPRISEPACK) -> E1 downgrade recommendations
        (CodeRabbit DRY finding on PR #54).
    .DESCRIPTION
        ENTERPRISEPACK never bundles Microsoft Entra ID P1 (verified against Microsoft's
        licensing-service-plan-reference -- AAD_PREMIUM is absent from ENTERPRISEPACK's
        service plan list, unlike SPE_E3/MICROSOFT365_E3 which do include it), so a
        co-held AAD_PREMIUM here is always a genuinely separate subscription, untouched
        by an E3->E1 downgrade either way (E1 doesn't bundle it either). Extracted from
        near-identical duplicated logic in 255-E3ToE1Downgrade.ps1 and 190-Arbitrage.ps1's
        mirrored O365 E3->E1 branch.
    .PARAMETER SkuList
        The user's held SKU partnumbers (ctx.SkuList).
    .OUTPUTS
        string: the disclosure sentence (with a leading space, ready to append to an
        existing note) when AAD_PREMIUM is held, otherwise an empty string.
    #>
    param([string[]]$SkuList)
    if (@($SkuList) -contains 'AAD_PREMIUM') {
        return " This user also holds a separate Microsoft Entra ID P1 license, which is independent of Office 365 E3 and will not be affected by this downgrade."
    }
    return ""
}

function Get-CopilotCoHeldNote {
    <#
    .SYNOPSIS
        Disclosure for a co-held Microsoft 365 Copilot seat on a base-downgrade
        assessment card (task C8, 2026-07-25; fix wave 1, 2026-07-25; fix wave 2,
        2026-07-25). Twin of Get-StandaloneEntraP1Note.
    .DESCRIPTION
        FIX WAVE 2 (2026-07-25, CRITICAL): fix wave 1 introduced -TargetKeepsTeams as
        a tri-state input, but every caller still derived it from the PROPOSED
        TARGET's own SuiteIncludes bundle alone -- a USER-CAPABILITY claim ("Copilot's
        Teams surfaces would no longer be available") computed from TARGET-SUITE
        membership only, blind to whether the user's Teams entitlement survives via
        some OTHER held SKU the swap does not touch. See Get-TeamsContinuityForSwap
        (defined just after Get-TeamsDependentAddonNote) for the corrected derivation
        and the three confirmed false/misleading shapes it closes -- this function's
        own contract (what it renders given -TargetKeepsTeams) is unchanged; only the
        VALUE callers now pass changed. Fix wave 2 also shortened the $false-branch
        Teams tail (FIX 4 below) -- see that section for the word-count rationale.

        Fix wave 1 closed three accuracy gaps found reviewing the original task C8
        cut of this helper:

        FIX 1 (Teams claim was false on every no-Teams target): the original wording
        unconditionally claimed "web and Teams Copilot surfaces continue" -- false on
        090-TeamsUnbundling.ps1's entire trigger population (its whole action IS
        removing the Teams entitlement) and unstated on the desktop-app variant
        (silently omitting the one material Copilot consequence of that swap). Teams
        continuity is now its own tri-state -TargetKeepsTeams input ($true keeps /
        $false removes / $null unknown -> no Teams claim at all, never a guess).
        090 passes $false unconditionally (a no-Teams swap is removing TEAMS1 BY
        DEFINITION -- no lookup needed, and several of its no-Teams targets have no
        SuiteIncludes entry to look up at all). 145/255 derive it from the PROPOSED
        target's own SkuData.SuiteIncludes membership of TEAMS1 (mirrors the existing
        -TargetHasDesktopApps derivation idiom one caller over).

        FIX 2 (Copilot Business eligible-base list is narrower than the full edition's):
        Learn ("License options for Microsoft 365 Copilot",
        https://learn.microsoft.com/microsoft-365/copilot/microsoft-365-copilot-licensing,
        verified 2026-07-25) publishes TWO separate eligible-base lists under one page:
        "Microsoft 365 Copilot Business" is eligible ONLY on Microsoft 365 Business
        Basic / Business Standard / Business Premium / Microsoft 365 Apps for Business.
        "Microsoft 365 Copilot" (the full edition) is eligible on a much broader list
        that separately names Office 365 E1/E3/E5, Microsoft 365 E3/E5/E7/F1/F3, the
        same three Business tiers, Apps for business/enterprise, Teams-only plans,
        and several standalone Exchange/SharePoint/OneDrive/Visio/Project plans. Every
        target 255/145/090 propose IS on the full edition's broad list (independently
        checked against the SkuData.CopilotQualifyingSkus set this repo already builds
        from that same Learn page -- see Initialize-SkuData), so a held
        Microsoft_365_Copilot seat's entitlement genuinely survives every downgrade
        here without further checking. A held Microsoft_365_Copilot_Business seat is
        different: 255's Office 365 E1 target, and several of 090's Enterprise/F-series
        no-Teams targets, are OUTSIDE the Business edition's narrow list, so the old
        unconditional reassurance was false for that population. The reassurance now
        renders for the Business edition ONLY when the caller's -TargetSku is a member
        of SkuData's BusinessPremiumSkus / BusinessStandardSkus / BusinessNoSecurity
        sets (the same family lists Get-PremiumSuiteSet -IncludeBusinessFamily draws
        on, which already carry every no-Teams/EEA spelling these three callers
        propose); when -TargetSku is absent or SkuData lacks those sets, eligibility
        cannot be confirmed and the function says nothing rather than assert it.

        FIX 3 (Copilot-add-on identification was a hand-picked 2-of-4 literal list):
        the add-on set is now derived from SkuData.CopilotProductivitySkus and
        SkuData.CopilotBusinessSkus (Initialize-SkuData's own canonical lists) via the
        new -SkuData parameter, minus two DELIBERATE, documented, test-locked
        exclusions that ride along in those canonical lists for other consumers:
          - SPE_E3_RPA1: a full E3 Unattended-RPA SUITE, not an interactive add-on --
            026-NonHumanAddon.ps1's own $notAddOns excludes it for the identical reason.
          - MICROSOFT_COPILOT: the free/legacy "Microsoft Copilot" product, NOT the
            paid Microsoft 365 Copilot add-on this note is about -- it carries no price
            row and no skuFriendlyNames entry anywhere in M365SkuData.json /
            M365SkuPricing.csv (verified 2026-07-25), and Scenarios.Tests.ps1 already
            documents it elsewhere as "the free MICROSOFT_COPILOT" distinct from the
            real priced add-on. A missing -SkuData falls back to the same two-literal
            list task C8 shipped with, so pre-existing bare calls keep working.

        FIX 4 (fix wave 2, note exceeded the 40-word bullet budget): measured against
        every real -TargetName these three callers resolve to, the $false-branch
        Teams tail ("...Copilot's Teams surfaces would no longer be available after
        this switch", 12 words after its connector) pushed the whole note to 41-45
        words on 7 of the real firing combinations -- this repo's heatmap/remediation
        renderers split each sentence into its own bullet, so a 40+-word single
        sentence is exactly the defect this PR exists to eliminate. Shortened to
        "...Teams Copilot surfaces end with this switch" (see the $teamsClause
        assignment below), plus the $false-branch desktop clause shortened from
        "...desktop-app experiences (Word/Excel/PowerPoint) are not part of this
        plan" to "...desktop apps (Word/Excel/PowerPoint) are not included" for
        extra margin; worst real combination measured is now 39 words, worst
        SYNTHETIC combination (any Desktop x Teams pairing on the single longest
        real -TargetName, "Microsoft 365 E5 EEA (no Teams) without Audio
        Conferencing") is 38 (task report, "## Fix wave 2"). The $true-branch tails
        were already well under budget on every target and are unchanged.

        This is a reassuring disclosure when it fires, never a warning that the
        downgrade breaks Copilot -- when eligibility cannot be confirmed either way
        (Teams continuity or, for the Business edition, base eligibility) the function
        omits that claim rather than assert something that might be false.
    .PARAMETER SkuList
        The user's held SKU partnumbers (ctx.SkuList).
    .PARAMETER TargetSku
        The downgrade target's raw partnumber. Required to confirm a held
        Microsoft_365_Copilot_Business seat's eligibility against SkuData's
        Business-family sets (FIX 2); the full Microsoft_365_Copilot edition does not
        need it (broadly eligible on every target these callers propose). Optional --
        a held Business-edition seat with no -TargetSku renders no reassurance rather
        than an unconfirmed one.
    .PARAMETER TargetName
        The downgrade target's resolved friendly name (Resolve-SkuFriendlyName).
    .PARAMETER TargetHasDesktopApps
        True when the downgrade target retains desktop Office app entitlement
        (OFFICESUBSCRIPTION / O365_BUSINESS). Default $false, correct for every
        255/145 target; 090 callers must compute and pass the real value per-target
        (derived from the CURRENT/source suite's own SuiteIncludes -- the no-Teams
        swap never touches desktop-app entitlement, but the target SKU's own
        SuiteIncludes entry is missing for several no-Teams spellings).
    .PARAMETER TargetKeepsTeams
        Tri-state (FIX 1; corrected fix wave 2): $true when Teams (TEAMS1) survives
        the proposed swap, $false when it is genuinely lost, $null when unknown --
        omits any Teams claim rather than guess. This is a USER-CAPABILITY claim, not
        a target-suite-membership claim: it must account for a co-held standalone
        Teams SKU or a second Teams-bundling suite the swap does not touch, not just
        the proposed target's own bundle. All three callers (090/145/255) now derive
        this via Get-TeamsContinuityForSwap (defined just after
        Get-TeamsDependentAddonNote), which checks the target's own SuiteIncludes
        membership OR any other held SKU before returning $false -- fix wave 1's
        target-only derivation was the exact bug fix wave 2 closes.
    .PARAMETER SkuData
        The tenant SkuData hashtable (tenant.SkuData) carrying CopilotProductivitySkus,
        CopilotBusinessSkus, BusinessPremiumSkus, BusinessStandardSkus, and
        BusinessNoSecurity. Missing keys degrade to the task-C8 hardcoded fallback list
        for add-on identification, and to "cannot confirm" (no reassurance) for a held
        Business-edition seat's target-family check.
    .OUTPUTS
        string: the disclosure sentence (leading space, ready to append) when a
        Copilot SKU is held AND its entitlement on the target can be confirmed,
        otherwise an empty string.
    #>
    param(
        [string[]]$SkuList,
        [string]$TargetSku,
        [string]$TargetName,
        [bool]$TargetHasDesktopApps = $false,
        [Nullable[bool]]$TargetKeepsTeams = $null,
        [hashtable]$SkuData
    )
    # FIX 3: derive the add-on set from the canonical SkuData lists (falling back to
    # task C8's original two-literal list when SkuData is absent), minus the two
    # documented non-add-on exclusions.
    $notCopilotAddOns = @('SPE_E3_RPA1', 'MICROSOFT_COPILOT')
    $cpFullSourceSkus = if ($SkuData -and $SkuData.ContainsKey('CopilotProductivitySkus')) { @($SkuData.CopilotProductivitySkus) } else { @('MICROSOFT_COPILOT', 'Microsoft_365_Copilot', 'SPE_E3_RPA1') }
    $cpBizSourceSkus  = if ($SkuData -and $SkuData.ContainsKey('CopilotBusinessSkus'))  { @($SkuData.CopilotBusinessSkus) }  else { @('Microsoft_365_Copilot_Business', 'MICROSOFT_365_COPILOT_FOR_BUSINESS') }
    $cpFullSkus = @($cpFullSourceSkus | Where-Object { $_ -notin $notCopilotAddOns })
    $cpBizSkus  = @($cpBizSourceSkus  | Where-Object { $_ -notin $notCopilotAddOns })

    $heldFull = @($SkuList | Where-Object { $_ -in $cpFullSkus }) | Select-Object -First 1
    $heldBiz = $null
    if (-not $heldFull) {
        $heldBiz = @($SkuList | Where-Object { $_ -in $cpBizSkus }) | Select-Object -First 1
    }
    if (-not $heldFull -and -not $heldBiz) { return '' }

    # FIX 2: the Business edition's eligible-base list is narrower than the full
    # edition's -- confirm the proposed target is actually in the Business family
    # before reassuring; when it cannot be confirmed, say nothing rather than risk a
    # false entitlement claim (the full edition needs no such check -- every target
    # these callers propose is already on its much broader Learn-published list).
    if ($heldBiz) {
        $bizFamily = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        if ($SkuData) {
            foreach ($key in @('BusinessPremiumSkus', 'BusinessStandardSkus', 'BusinessNoSecurity')) {
                if ($SkuData.ContainsKey($key)) {
                    foreach ($s in @($SkuData[$key])) { [void]$bizFamily.Add($s) }
                }
            }
        }
        if (-not $TargetSku -or -not $bizFamily.Contains($TargetSku)) { return '' }
    }

    # FIX 5 (fix wave 2, tracked follow-up, comment-only -- do NOT implement a new
    # finding here): the suppression two lines above is the CORRECT behavior -- it is
    # never right to assert a false entitlement claim just because it would be
    # reassuring. But the inverse case is currently unaddressed by any scenario: a
    # held Microsoft_365_Copilot_Business seat on an Enterprise-family downgrade
    # target (outside the Business edition's Learn-published eligible-base list) is a
    # seat the downgrade arguably STRIPS, not merely a seat this note can't confirm
    # survives. 100-CopilotAdoption.ps1:78 gates its own Copilot-prerequisite check on
    # the union SkuData.CopilotQualifyingSkus (both editions together), so a
    # Business-edition holder downgrading off that union's broader membership passes
    # 100's check silently and no other scenario surfaces the loss either. A future
    # scenario (or an extension of 090/145/255) would need to positively confirm the
    # target is OUTSIDE the Business family AND the user holds no other qualifying
    # base before booking this as a real finding -- out of scope for this fix wave,
    # which is a text-accuracy pass only (no new findings, no Savings/Tier/Confidence
    # changes).

    # FIX 1: desktop-app and Teams-continuity are independent, truthful clauses --
    # neither is asserted unless the caller supplied real data for it.
    # Fix wave 2 (FIX 4): the $false-branch tail also shortened -- "its desktop-app
    # experiences (Word/Excel/PowerPoint) are not part of this plan" (10 words) ->
    # "its desktop apps (Word/Excel/PowerPoint) are not included" (7 words). Gives a
    # 3-word safety margin on top of the Teams-tail shortening below so the note
    # stays under budget even on the -TargetHasDesktopApps=$false x -TargetKeepsTeams
    # =$false combination paired with the single longest real -TargetName in
    # production (090's "Microsoft 365 E5 EEA (no Teams) without Audio
    # Conferencing") -- a combination that never actually co-occurs in this
    # codebase's real call sites (that source is always desktop-entitled) but is
    # tested as a synthetic worst case (Helpers.Tests.ps1) precisely so the budget
    # holds regardless of which future caller change might pair them. The $true
    # branch was already well under budget on every target and is unchanged.
    $desktopClause = if ($TargetHasDesktopApps) {
        ", including its desktop-app experiences (Word/Excel/PowerPoint)"
    } else {
        "; its desktop apps (Word/Excel/PowerPoint) are not included"
    }
    # Fix wave 2 (FIX 4): the "false" Teams tail ("Copilot's Teams surfaces would no
    # longer be available after this switch", 12 words after the connector) pushed
    # the note to 41-45 words on several real -TargetName values, exceeding this
    # PR's 40-word bullet budget. Shortened to "Teams Copilot surfaces end with this
    # switch" -- word-for-word measured against every real target name these three
    # callers resolve to (task report, "## Fix wave 2"): worst real case is 39
    # words, worst SYNTHETIC (any Desktop x Teams combo, longest real name) is 38
    # after the desktop-clause shortening above. The $true branch was already well
    # under budget on every target and is unchanged, keeping the same "Teams
    # Copilot surfaces" subject phrasing for both branches.
    $teamsClause = if ($null -eq $TargetKeepsTeams) {
        ""
    } elseif ($TargetKeepsTeams) {
        if ($TargetHasDesktopApps) { " and Teams Copilot surfaces" } else { ", but Teams Copilot surfaces continue" }
    } else {
        if ($TargetHasDesktopApps) { "; Teams Copilot surfaces end with this switch" } else { ", and Teams Copilot surfaces end with this switch" }
    }

    return " Note: the co-held Microsoft 365 Copilot add-on remains supported on $TargetName (a qualifying Copilot base)$desktopClause$teamsClause."
}

function Test-SkuListHasTeamsBase {
    <#
    .SYNOPSIS
        True when any SKU in the list provides the Teams service plan (TEAMS1) --
        directly, via SkuCoverageAliases, or via SuiteIncludes bundle membership.
    .DESCRIPTION
        Fix wave 2 (task C8, 2026-07-25): extracted from Get-TeamsDependentAddonNote's
        own -ReplacedSku walk (added PR #83, Finding 1) into a single reusable
        predicate. That walk was the ONLY place in this module that correctly asked
        "does the user retain a Teams entitlement from some OTHER held SKU" -- but
        Get-CopilotCoHeldNote's -TargetKeepsTeams callers (090/145/255) never used it,
        instead reading only the PROPOSED TARGET's own SuiteIncludes bundle. That is a
        USER-CAPABILITY claim ("Copilot's Teams surfaces would no longer be
        available") computed from TARGET-SUITE membership alone, blind to a co-held
        standalone Teams SKU (e.g. Microsoft_Teams_EEA_New, aliasing to TEAMS1) or a
        second, untouched Teams-bundling suite -- both of which keep Teams alive
        regardless of what the swap's target itself bundles. This predicate is now
        shared by both consumers (see Get-TeamsContinuityForSwap immediately below
        Get-TeamsDependentAddonNote, which composes it into the tri-state
        -TargetKeepsTeams derivation).
    .PARAMETER SkuList
        The user's held SKU partnumbers to search.
    .PARAMETER SkuData
        The tenant SkuData hashtable carrying SkuCoverageAliases and SuiteIncludes.
        Missing keys degrade to "no match" for that lookup, so an absent entry never
        invents a Teams base. Scoped caveat: this is an entitlement-ASSIGNMENT read, so
        an assigned-but-service-plan-disabled TEAMS1, or a co-held Teams SKU another
        assessment flags for removal, both still count as surviving. Same exposure and
        same direction of error as Get-TeamsDependentAddonNote's own walk (PR #83) and
        as 080/082/279's $coHeldAppsSku disabled-plan blind spot -- documented, not fixed.
    .PARAMETER ExcludeSkus
        SKUs to skip while searching -- typically the SKU(s) an assessment proposes
        to remove, since they will no longer be held after the change and must not
        count as "another" surviving base.
    .OUTPUTS
        bool
    #>
    param([string[]]$SkuList, [hashtable]$SkuData, [string[]]$ExcludeSkus = @())
    $aliases = if ($SkuData -and $SkuData.ContainsKey('SkuCoverageAliases')) { $SkuData.SkuCoverageAliases } else { @{} }
    $suiteIncludes = if ($SkuData -and $SkuData.ContainsKey('SuiteIncludes')) { $SkuData.SuiteIncludes } else { @{} }
    foreach ($sku in @($SkuList)) {
        if ($sku -in $ExcludeSkus) { continue }
        $canonical = if ($aliases.ContainsKey($sku)) { $aliases[$sku] } else { $null }
        if ($sku -eq 'TEAMS1' -or $canonical -eq 'TEAMS1') { return $true }
        if ($suiteIncludes.ContainsKey($sku) -and (@($suiteIncludes[$sku]) -contains 'TEAMS1')) { return $true }
    }
    return $false
}

function Get-TeamsDependentAddonNote {
    <#
    .SYNOPSIS
        Single source of truth for the "co-held standalone Teams-dependent add-on"
        disclosure on assessments whose proposed target removes the Teams service plan
        (090-TeamsUnbundling's no-Teams suite swap, 256-ExoOnlyDowngrade's
        standalone-Exchange swap).
    .DESCRIPTION
        A standalone Teams Phone (MCOEV family), Calling Plan (MCOPSTN family), Audio
        Conferencing (MCOMEETADV family), or Teams Premium add-on requires a
        Teams-capable base license to function. The phone/calling SKU sets are read from
        SkuData's canonical TeamsPhoneSkus/CallingPlanSkus HashSets (Initialize-SkuData)
        plus the static add-ons those sets deliberately exclude (MCOMEETADV, MCOEVSMB_1
        -- partnumbers verified against M365SkuPricing.csv 2026-07-17) and the Teams
        Premium canonical set (SkuData.TeamsPremiumSkus -- all 4 real partnumbers per
        licensing-service-plan-reference, falling back to the single legacy
        'Microsoft_Teams_Premium' literal when SkuData lacks the set).
        Cubic (PR #83 round 2, Finding 6): the canonical sets above miss documented
        family variants that were never added to them individually (e.g. MCOEV_FACULTY,
        MCOMEETADV_GOV). A SKU is now ALSO treated as Teams-dependent when its
        partnumber starts with 'MCOEV', 'MCOPSTN', or 'MCOMEETADV' (catch-all
        prefix-family match, applied alongside -- not instead of -- the existing set
        checks, so e.g. MCOEVSMB_1 keeps matching even though it is also in the static
        list). The pay-as-you-go calling plan spellings (2026-10-12) share none of those
        prefixes and are reached through the set check alone.
        Cubic (PR #83 round 2, Finding 5): PHONESYSTEM_VIRTUALUSER (in
        SkuData.TeamsPhoneSkus) is the zero-cost Teams Phone RESOURCE ACCOUNT license
        (auto attendants, call queues) -- it is not a user add-on that needs a
        Teams-capable base, so it is explicitly excluded from Teams-dependent
        detection even though it would otherwise match the phone-set check.
        Callers own any additional gating; this centralizes the SKU list and the wording.
    .PARAMETER SkuList
        The user's held SKU partnumbers (ctx.SkuList).
    .PARAMETER SkuData
        The tenant SkuData hashtable (tenant.SkuData) carrying TeamsPhoneSkus,
        CallingPlanSkus, TeamsPremiumSkus, SkuCoverageAliases, and SuiteIncludes.
        Missing keys degrade to the static add-on list only (and skip the -ReplacedSku
        base-remains check below).
    .PARAMETER ReplacedSku
        Cubic (PR #83, Finding 1): the SKU the assessment proposes to replace (the
        suite/base being swapped away from). When -ReplacedSku is supplied and at least
        one Teams-dependent add-on is held, the function also checks whether any OTHER
        held SKU (not $ReplacedSku, not itself one of the dependent add-ons) still
        provides the Teams service (TEAMS1) -- either a co-held standalone Teams license
        (e.g. Microsoft_Teams_EEA_New, which resolves to TEAMS1 via SkuCoverageAliases)
        or a second Teams-bundling suite (a SuiteIncludes key whose component array
        contains TEAMS1). If such a SKU remains, the add-ons keep a base and the
        "requires a Teams-capable base license, which the proposed target does not
        provide" warning would be false -- the function returns "" instead. Optional:
        omitted callers get the pre-existing unconditional-warning behavior.
    .OUTPUTS
        string: the disclosure sentence (leading space, ready to append) when at least
        one Teams-dependent standalone add-on is held AND no other held SKU keeps a
        Teams base alive, otherwise an empty string.
    #>
    param([string[]]$SkuList, [hashtable]$SkuData, [string]$ReplacedSku)
    $phoneSet   = if ($SkuData -and $SkuData.ContainsKey('TeamsPhoneSkus'))  { $SkuData.TeamsPhoneSkus }  else { $null }
    $callingSet = if ($SkuData -and $SkuData.ContainsKey('CallingPlanSkus')) { $SkuData.CallingPlanSkus } else { $null }
    $premiumSet = if ($SkuData -and $SkuData.ContainsKey('TeamsPremiumSkus')) { @($SkuData.TeamsPremiumSkus) } else { @('Microsoft_Teams_Premium') }
    $staticTeamsAddons = @('MCOMEETADV', 'MCOEVSMB_1')
    $dependent = [System.Collections.Generic.List[string]]::new()
    foreach ($sku in @($SkuList)) {
        # Finding 5: the Teams Phone resource-account license is not a user add-on --
        # exclude it before any of the membership/prefix checks below can match it.
        if ($sku -eq 'PHONESYSTEM_VIRTUALUSER') { continue }
        # Finding 6: family-prefix catch-all (MCOEV_FACULTY, MCOMEETADV_GOV, etc.),
        # applied ALONGSIDE the existing canonical-set checks.
        $isTeamsFamilyPrefix = $sku -like 'MCOEV*' -or $sku -like 'MCOPSTN*' -or $sku -like 'MCOMEETADV*'
        if ($isTeamsFamilyPrefix -or
            ($phoneSet -and $phoneSet.Contains($sku)) -or
            ($callingSet -and $callingSet.Contains($sku)) -or
            ($sku -in $staticTeamsAddons) -or
            ($sku -in $premiumSet)) { [void]$dependent.Add($sku) }
    }
    if ($dependent.Count -eq 0) { return "" }

    # Cubic (PR #83, Finding 1): a co-held standalone Teams license or a second
    # Teams-bundling suite keeps the add-ons' base alive -- the unconditional warning
    # would be false for that user (real-tenant reference case: STANDARDPACK + MCOEV +
    # standalone Microsoft_Teams_EEA_New keeps Teams after the E1-no-Teams swap).
    # Fix wave 2 (task C8, 2026-07-25): the walk itself is now the shared
    # Test-SkuListHasTeamsBase predicate (also consumed by Get-TeamsContinuityForSwap,
    # below) -- behavior here is unchanged, only the walk moved.
    if ($ReplacedSku) {
        $otherBaseRemains = Test-SkuListHasTeamsBase -SkuList $SkuList -SkuData $SkuData -ExcludeSkus (@($ReplacedSku) + @($dependent))
        if ($otherBaseRemains) { return "" }
    }

    # IMPORTANT 3 (PR-A final wave): $dependent is UNBOUNDED -- every MCOEV* / MCOPSTN* /
    # MCOMEETADV* spelling plus the whole TeamsPremiumSkus set can join it, and 101 users on
    # the reference run hold two or more. A flat -join ' and ' renders "X and Y and Z" from
    # three, in a sweep whose subject is grammar. Two names take the plain conjunction; three
    # or more take the Oxford form, which is what the rest of the assessment text uses.
    $tdaNames = @($dependent | ForEach-Object { Resolve-SkuFriendlyName $_ })
    $names = if ($tdaNames.Count -gt 2) {
        ($tdaNames[0..($tdaNames.Count - 2)] -join ', ') + ', and ' + $tdaNames[-1]
    } else {
        $tdaNames -join ' and '
    }
    if ($dependent.Count -eq 1) {
        return " Note: this account also holds $names -- this standalone add-on requires a Teams-capable base license, which the proposed target does not provide; verify how it would be re-based (or whether it should be reviewed separately) before any change."
    }
    return " Note: this account also holds $names -- these standalone add-ons require a Teams-capable base license, which the proposed target does not provide; verify how they would be re-based (or whether they should be reviewed separately) before any change."
}

function Get-TeamsContinuityForSwap {
    <#
    .SYNOPSIS
        Tri-state: does the user's Teams (TEAMS1) entitlement survive a proposed
        base-suite swap -- the correct input for Get-CopilotCoHeldNote's
        -TargetKeepsTeams parameter.
    .DESCRIPTION
        Fix wave 2 (task C8, 2026-07-25): fix wave 1 introduced -TargetKeepsTeams as a
        tri-state input, but every caller (090/145/255) derived it from the PROPOSED
        TARGET's own SuiteIncludes bundle alone -- a USER-CAPABILITY claim computed
        from TARGET-SUITE membership only, blind to whether the user's Teams
        entitlement actually survives via some OTHER held SKU the swap does not
        touch. Three confirmed false/misleading shapes this closes (live-rendered
        proof in the task report):
          1. A no-Teams swap (090) when a co-held standalone Teams SKU (e.g.
             Microsoft_Teams_EEA_New, aliasing to TEAMS1 via SkuCoverageAliases)
             survives untouched -- Get-TeamsDependentAddonNote's own docstring names
             this exact configuration as its real-tenant reference case, and this
             module's own PR history documents it as an INTENTIONAL 070/090 co-fire.
             The pre-fix wording was TRUE for this population; the fix-wave-1 wording
             was FALSE. A regression.
          2. A no-Teams swap (090) when a second, untouched Teams-bundling suite
             (e.g. a co-held STANDARDPACK) survives the swap.
          3. A no-Teams-source-to-no-Teams-target downgrade (145) where the user
             never had Teams before the switch -- attributing a "loss" to the switch
             misstates the cause even though the post-state claim (no Teams after)
             is literally true.
        Basis: $true when either the proposed TARGET's own bundle carries TEAMS1
        (SuiteIncludes membership), or any OTHER held SKU -- excluding -ReplacedSku,
        which will no longer be held after the swap -- still provides it
        (Test-SkuListHasTeamsBase, the same walk Get-TeamsDependentAddonNote's
        -ReplacedSku parameter already used before this fix wave extracted it into
        that shared predicate). Otherwise: $null when -RequireSourceHadTeams is set
        AND -ReplacedSku itself never carried TEAMS1 (closes shape 3 above -- no loss
        is attributable to a switch that never had Teams to lose), else $false (a
        genuine loss claim).
    .PARAMETER SkuList
        The user's held SKU partnumbers (ctx.SkuList), BEFORE the swap.
    .PARAMETER ReplacedSku
        The current base SKU the assessment proposes to remove/replace. Excluded from
        the "other held SKU" search (it will not survive the swap) and, with
        -RequireSourceHadTeams, used to test whether the user had Teams at all before
        the switch.
    .PARAMETER TargetSku
        The proposed swap target's partnumber. Optional -- when its SuiteIncludes
        entry is absent (several no-Teams spellings have none), the target simply
        contributes nothing to the $true case; the OTHER-held-SKU check still runs.
    .PARAMETER SkuData
        The tenant SkuData hashtable (tenant.SkuData) carrying SkuCoverageAliases and
        SuiteIncludes.
    .PARAMETER RequireSourceHadTeams
        When set, a $false result additionally requires -ReplacedSku to have
        genuinely carried TEAMS1 -- otherwise returns $null (no claim) instead, per
        shape 3 above. 090 omits this switch: every trigger SKU in its own list is
        independently a verified Teams-bundling base (that IS the scenario's
        precondition), so the source-never-had-Teams case cannot arise there and the
        documented call contract is a plain $true/$false.
    .OUTPUTS
        [Nullable[bool]]
    #>
    param(
        [string[]]$SkuList,
        [string]$ReplacedSku,
        [string]$TargetSku,
        [hashtable]$SkuData,
        [switch]$RequireSourceHadTeams
    )
    if ($TargetSku -and (Test-SkuListHasTeamsBase -SkuList @($TargetSku) -SkuData $SkuData)) { return $true }
    $excludeList = if ($ReplacedSku) { @($ReplacedSku) } else { @() }
    if (Test-SkuListHasTeamsBase -SkuList $SkuList -SkuData $SkuData -ExcludeSkus $excludeList) { return $true }
    if ($RequireSourceHadTeams -and $ReplacedSku -and -not (Test-SkuListHasTeamsBase -SkuList @($ReplacedSku) -SkuData $SkuData)) {
        return $null
    }
    return $false
}

function Get-LoaRetainedTeamsState {
    <#
    .SYNOPSIS
        Does the account keep Teams on a paid license once the named licenses are removed (audit finding 45)?
    .DESCRIPTION
        Asked by 165 before it calls a Teams trial safe to remove. A license stays when it is held, is not in RemovedSkus and no
        earlier card that books a saving claims it (090 and 091 stamp the license they take). State:
        - Kept:    a license that stays carries Teams, and both switched-off-plan maps were read and show its Teams plan on.
        - Unknown: no license is shown to keep Teams, but one might: the maps were not read, or a paid license that stays has no
                   plan list in the catalogue (Teams Essentials), or a list that contradicts its edition (the E5 developer suite).
        - None:    no paid license that stays carries Teams with its plan on.
        Never read Unknown as None: a card may not say that the account has no other license with Teams.
        The trial is never its own replacement, because the caller names it in RemovedSkus. Another free license neither keeps Teams
        nor makes the answer Unknown. A Teams Rooms license is a device license: it counts on a room or equipment account only.
        The other members are part numbers for the card's wording: PlanOff (Teams plan switched off), Claimed (carries Teams, taken by an
        earlier card), Unread (carries Teams, plan state not read), Undescribed (no usable plan list), RoomDevice.
    #>
    param(
        [Parameter(Mandatory)] $Ctx,
        [Parameter(Mandatory)][hashtable]$Tenant,
        [AllowNull()] $PriorResults,
        [AllowEmptyCollection()][AllowNull()][string[]]$RemovedSkus = @()
    )
    $clean = { param($Names) @($Names | ForEach-Object { ("$_" -replace '[\u200B\uFEFF]', '').Trim() } | Where-Object { $_ } | Select-Object -Unique) }
    $removed = & $clean $RemovedSkus
    # Assigned before use: the helper returns the set behind a unary comma.
    $claimedRaw = Get-PriorClaimedSkus -PriorResults $(if ($null -eq $PriorResults) { @{} } else { $PriorResults })
    $claimed = & $clean $claimedRaw
    $skuData = Get-LoaDlpValue -Source $Tenant -Name 'SkuData'
    $rows = Get-LoaDlpValue -Source $skuData -Name 'SuiteIncludes'
    $mapsRead = (Get-LoaDlpValue -Source $Tenant -Name 'UserDisabledPlansMap') -is [System.Collections.IDictionary] -and
                (Get-LoaDlpValue -Source $Tenant -Name 'UserLicenseOffTokensMap') -is [System.Collections.IDictionary]
    $off = if ($mapsRead) { Get-LoaUserLicenseOffEntry -Ctx $Ctx -Tenant $Tenant } else { $null }
    $room = [bool]$Ctx.IsRoomOrEquipment

    $found = @{ Kept = @(); PlanOff = @(); Claimed = @(); Unread = @(); Undescribed = @(); RoomDevice = @() }
    foreach ($sku in @(& $clean $Ctx.SkuList | Where-Object { $_ -notin $removed })) {
        $carries = Test-LoaLicenseSupplies -Sku $sku -Token 'TEAMS1' -SkuData $skuData -RoomDevice:$room
        if ($sku -in $claimed) { if ($carries) { $found.Claimed += $sku } }
        elseif ($carries) {
            if (-not $mapsRead) { $found.Unread += $sku }
            elseif ($off -and $off.Contains($sku) -and @($off[$sku]) -contains 'TEAMS1') { $found.PlanOff += $sku }
            else { $found.Kept += $sku }
        }
        elseif (Test-SkuIsTeamsRoomsLicense -Sku $sku) { $found.RoomDevice += $sku }
        elseif ((Test-SkuRecognisedFree -Sku $sku -SkuData $skuData) -or (Test-SkuIsNoTeams -Sku $sku -SkuData $skuData)) { continue }
        elseif (-not ($rows -and $rows.ContainsKey($sku)) -or
            (Test-LoaLicenseSupplies -Sku (Resolve-SkuCanonicalBase -Sku $sku -SkuData $skuData) -Token 'TEAMS1' -SkuData $skuData)) { $found.Undescribed += $sku }
    }
    $found['State'] = if ($found.Kept.Count -gt 0) { 'Kept' } elseif ($found.Unread.Count -gt 0 -or $found.Undescribed.Count -gt 0) { 'Unknown' } else { 'None' }
    return $found
}

function Get-AppsForBusinessScaNote {
    <#
    .SYNOPSIS
        Single source of truth for the Apps-for-Business capability caveat (Shared
        Computer Activation + advanced Excel/virtualization features) on any assessment
        whose target replaces Apps for Enterprise (OFFICESUBSCRIPTION) with Apps for
        Business -- 190-Arbitrage's APPS_ARBITRAGE swap and 278-BundleOpportunity's
        Business Standard consolidation (Business Standard bundles O365_BUSINESS / Apps
        for Business).
    .DESCRIPTION
        Extracted verbatim from 190-Arbitrage.ps1's APPS_ARBITRAGE rec text (Batch 2,
        2026-07-17) so the call sites can never drift. NOTE: 190's E3_TO_BP branch
        deliberately does NOT use this caveat -- per Microsoft Learn (overview-shared-
        computer-activation), Business Premium is the one Business plan that RETAINS
        Shared Computer Activation (RC7 ordinal 68) -- do not "DRY" that branch into
        this helper.
    .OUTPUTS
        string: the caveat clause, no leading/trailing space, ending with a period.
        Callers own gating and surrounding punctuation.
    #>
    param()
    return "Apps for Business lacks Shared Computer Activation and a few advanced Excel/virtualization features -- verify no RDS/VDI/shared-computer deployment depends on this before downgrading."
}

function Test-HasHumanTeamsSignal {
    <#
    .SYNOPSIS
        True when a user's Teams activity contains a signal an automation or service
        account would not realistically produce -- a real call, a private 1:1 chat
        message, or an organized meeting all require live human interaction.
    .DESCRIPTION
        Single source of truth for 030-NeverSignedIn.ps1 and 040-Dormant.ps1's
        AUTOMATION_ACCOUNT branches, both of which let a profiled non-interactive
        sign-in log verdict of 'Automation' (steady traffic, one app, 0% device-bound
        -- SignInLogCollection.psm1) override real workload-activity evidence. That
        NI-log pattern is also exactly what a human's Teams client on an unregistered
        device (BYOD, personal phone, or a web session) produces, so it cannot stand
        on its own against direct evidence of live human interaction in the SAME
        account's workload data. A real-tenant audit run (2026-07-19) flagged several
        genuinely active employees this way -- up to 40 private chats and 7 calls in
        the window -- before this guard existed. Deliberately excludes TeamsChatMsg
        (channel/team chat, which a notification bot could plausibly post to) and
        plain TeamsMeetings (attended, not organized) -- only signals that require the
        account itself to be an active participant, not merely present, count here.
    #>
    param(
        [int]$TeamsCalls = 0,
        [int]$TeamsPrivateMsg = 0,
        [int]$TeamsMeetingsOrganized = 0
    )
    return ($TeamsCalls -gt 0 -or $TeamsPrivateMsg -gt 0 -or $TeamsMeetingsOrganized -gt 0)
}

function Test-HasHumanPbiSignal {
    <#
    .SYNOPSIS
        True when the Power BI activity log recorded this account VIEWING or AUTHORING
        content -- a human signal the non-interactive sign-in profiler cannot explain away.
    .DESCRIPTION
        Sibling of Test-HasHumanTeamsSignal for 030-NeverSignedIn.ps1 and 040-Dormant.ps1's
        Automation-verdict arms (B5, run 20260903_100239). A Power BI Pro holder whose only
        sign-in traffic is "Microsoft Authentication Broker, Power BI Service" profiles
        EXACTLY like automation -- steady, a narrow app set, no registered device -- while
        the activity log says a person opened reports through that broker (Viewer, 3 events,
        Power BI Mobile). The verdict booked the whole licence at Tier 1 and 176 then
        presence-deferred on the full-cost claim, so the seat was never assessed as the
        viewer it is.

        DIRECTION, stated because it is the opposite of a money gate's: this signal BLOCKS a
        full-cost automation claim, so it FAILS CLOSED TO $false on absent data. 'Unmeasured'
        (the class default: every -SkipPbiActivity run, and a truncated log where the
        orchestrator leaves the defaults in place), 'None', 'Unknown' (events outside the
        viewer/author vocabularies -- a service principal's refresh looks like that), a blank
        or unparseable count, a zero count and a null context all read as "no human signal",
        and the automation claim stands exactly as it does today. Absent data never blocks a
        finding here; only a MEASURED view or authoring event does. The role is read
        alongside the count on purpose: a row with events but an 'Unknown' role is real
        traffic that nobody classified as a person, and a 'Viewer' role always comes with the
        events that produced it (ConvertTo-PbiUserProfile), so the two agree by construction
        and the count is the belt-and-braces half.
    #>
    param($Ctx)
    if ($null -eq $Ctx) { return $false }
    $role = ''
    if ($Ctx.PSObject.Properties['PbiRole']) { $role = [string]$Ctx.PbiRole }
    if ($role -notin @('Viewer', 'Author')) { return $false }
    $raw = ''
    if ($Ctx.PSObject.Properties['PbiEventCount']) { $raw = "$($Ctx.PbiEventCount)" }
    if ([string]::IsNullOrWhiteSpace($raw)) { return $false }
    $count = 0
    if (-not [int]::TryParse($raw.Trim(), [ref]$count)) { return $false }
    return ($count -gt 0)
}

function Get-HumanPbiSignalPhrase {
    <#
    .SYNOPSIS
        The evidence phrase a card names when Test-HasHumanPbiSignal is true -- "3 Power BI
        report views in the last 27 days" -- or '' when it is not.
    .DESCRIPTION
        One builder for both dormancy files, so the phrase cannot drift between 030 and 040
        (the twin-drift class). Viewer and Author get different nouns because they are
        different acts: a viewer opened reports, an author changed them. The window is the
        REAL collected one (tenant.PbiActivityWindowDays, 178's idiom -- the log holds 28
        days and the collector stays one day inside it, so a D90 run still read 27); when the
        key is absent or unparseable the phrase says "in the collected Power BI activity
        window" rather than inventing a day count. Count phrases go through
        Get-LoaCountPhrase ("1 Power BI report view", never "1 views").
    #>
    param($Ctx, [hashtable]$Tenant)
    if (-not (Test-HasHumanPbiSignal -Ctx $Ctx)) { return '' }
    $count = [int]::Parse("$($Ctx.PbiEventCount)".Trim())
    $window = 'in the collected Power BI activity window'
    if ($null -ne $Tenant -and $Tenant.ContainsKey('PbiActivityWindowDays')) {
        $days = 0
        if ([int]::TryParse("$($Tenant.PbiActivityWindowDays)", [ref]$days) -and $days -ge 1) {
            $window = "in the last $(Get-LoaCountPhrase -Count $days -Singular 'day' -Plural 'days')"
        }
    }
    if ([string]$Ctx.PbiRole -eq 'Author') {
        return "$(Get-LoaCountPhrase -Count $count -Singular 'Power BI authoring event' -Plural 'Power BI authoring events') $window"
    }
    return "$(Get-LoaCountPhrase -Count $count -Singular 'Power BI report view' -Plural 'Power BI report views') $window"
}

function Get-HumanAppUseEvidence {
    <#
    .SYNOPSIS
        The evidence phrases for the uses only a person produces beyond email -- Office apps on
        the web, Cloud PC connected hours, Power BI report views or authoring, and the Purview
        audit log's six counts -- one item per kind present, none when nothing was measured.
    .DESCRIPTION
        Owner rulings 2026-10-03: 130-LegacyServiceAccount reads these as a person at work (its
        Exchange-only replacement books nothing beside them), and 135-ForwardingMailbox's two
        activity gates read the same uses (a Mail Contact would remove them with the account).
        ONE builder for both cards, so the signal and its words cannot drift (the twin-drift
        class Get-HumanPbiSignalPhrase was written for).

        - Web: the M365 apps report's WebApps, Outlook left out -- on the web it is OWA, which is
          email and comes with every Exchange Online plan, so it is no work beyond email. Web use
          with no app named still counts as 'Office on the web' (UserContext always names one; an
          unnamed reading must not be the value that lets a saving through).
        - Cloud PC: CpcUsageHours > 0 ($null when unmeasured; a measured 0 is no use -- the PR #208
          IsNullOrWhiteSpace idiom, never `-ne ''`), with a singular and an 'under 0.1' floor.
        - Power BI: Test-HasHumanPbiSignal (Viewer or Author role AND events) and its phrase --
          events the log could not tie to a person ('Unknown') are not a person.
        - Copilot: the usage report's own reading (Get-LoaCopilotUse, audit finding 31), confirmed use only. Use that could not be
          dated is no evidence of a person at work, so 130, 135 and the dead-account test ask for it themselves and book nothing on it.
        - Audit log (audit-log PR 2, spec 6.1; strict D1): the LAST item, and ONE item however
          many of the six legs are positive -- Power Apps launches, flow authoring events, agent
          interactions, agent authoring events, Copilot interactions and (the Copilot identity
          fix, 2026-10-24) interactions with Microsoft first-party agents, in that order ("3 Power
          Apps launches and 2 flow authoring events observed in the last 90 days") -- so 130 and
          135 list the audit log once. It is Get-AuditLogUseItem's answer and nothing else: only
          what Get-AuditLogEligiblePositives returns is counted or named, a positive count of a
          CONFIRMED family on a LOADED collection. A count of an unconfirmed family, a 0, a blank,
          an unreadable count, an unloaded collection and a profile that is not a dictionary give
          no item (never an absence), and an agent authoring event alone is enough. The window is
          worded by the families behind the counted legs (owner decision D3): "observed in the last
          90 days" when every one was read completely, "observed in the collected portions of the
          last 90 days" otherwise. The web, Cloud PC and Power BI items do not depend on the audit
          state.

        POSITIVES ONLY: an unread report leaves each field at its empty default and yields no
        phrase. Emits strings to the pipeline; callers wrap the call in @(...). 135 reads this
        builder with no change to how it calls it (its dormant arm and its low-mail arm both
        do), so it names the audit item beside the other uses; its low-mail sentence was split
        like 130's (R4), so the evidence list is a bullet of its own.
    #>
    param($Ctx, [hashtable]$Tenant)
    if ($null -eq $Ctx) { return }
    if ($Ctx.UsesWeb) {
        $webNamed = @($Ctx.WebApps | Where-Object { $_ })
        $webApps = @($webNamed | Where-Object { $_ -ne 'Outlook' })
        if ($webApps.Count -gt 0) { "Office on the web ($($webApps -join ', '))" }
        elseif ($webNamed.Count -eq 0) { 'Office on the web' }
    }
    if (-not [string]::IsNullOrWhiteSpace([string]$Ctx.CpcUsageHours)) {
        [double]$cpcHours = 0
        if ([double]::TryParse([string]$Ctx.CpcUsageHours, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$cpcHours) -and $cpcHours -gt 0) {
            $cpcRounded = [math]::Round($cpcHours, 1)
            if ($cpcRounded -lt 0.1) { 'under 0.1 connected hours on a Cloud PC' }
            elseif ($cpcRounded -eq 1) { '1 connected hour on a Cloud PC' }
            else { "$($cpcRounded.ToString([System.Globalization.CultureInfo]::InvariantCulture)) connected hours on a Cloud PC" }
        }
    }
    if (Test-HasHumanPbiSignal -Ctx $Ctx) { Get-HumanPbiSignalPhrase -Ctx $Ctx -Tenant $Tenant }
    $copilotRow = $Ctx.PSObject.Properties['CopilotUsage']
    if ($copilotRow) {
        $copilotUse = Get-LoaCopilotUse -Usage $copilotRow.Value
        if ($copilotUse.Confirmed) { "Copilot ($($copilotUse.Detail))" }
    }
    # The audit log, last and as ONE item (see .DESCRIPTION): '' unless a confirmed family shows a positive count on a loaded collection.
    $auditUse = Get-AuditLogUseItem -Ctx $Ctx -Tenant $Tenant
    if (-not [string]::IsNullOrWhiteSpace($auditUse)) { $auditUse }
}

#region Audit-log evidence (Purview unified audit log; collector in AuditLogCollection.psm1)

function Get-AuditLogDictionaryValue {
    <#
    .SYNOPSIS
        One value of a dictionary, or $null when the thing is not a dictionary or does not hold the key.
    .DESCRIPTION
        Private reader for the audit-log tenant keys and profile entries. The key is matched by the dictionary's OWN comparer (the profile
        is keyed case-insensitively on the user principal name, as a Hashtable or a Dictionary[string, hashtable]), and a missing key is
        $null, never an error under Set-StrictMode. The existence test is ContainsKey where the dictionary has one (a Hashtable has both;
        Dictionary[string, T] has only ContainsKey, its Contains being an explicit interface member the engine does not bind) and Contains
        otherwise (OrderedDictionary).

        The value comes back EXACTLY as the dictionary holds it, an empty array included. A function that returns an empty array unrolls it
        into nothing, so the caller got $null and read a key that holds an empty list as a key that is not there; the stamping then wrote a
        measured 0 for a value it could not read. The comma in the last return keeps the array whole.
    #>
    param($Dictionary, [string]$Key)
    if ($Dictionary -isnot [System.Collections.IDictionary]) { return $null }
    $found = $false
    if ($Dictionary.PSObject.Methods['ContainsKey']) { $found = $Dictionary.ContainsKey($Key) }
    elseif ($Dictionary.PSObject.Methods['Contains']) { $found = $Dictionary.Contains($Key) }
    if (-not $found) { return $null }
    return , $Dictionary[$Key]
}

function ConvertTo-AuditLogInt {
    <#
    .SYNOPSIS
        A count of the audit-log profile or tenant as an [int], or $null when it is blank, missing or not a whole number.
    .DESCRIPTION
        Private. InvariantCulture, integer styles only: a count of 3 given as the text '3' reads as 3, while '', 'many' and 3.5 read as
        $null. A negative number is returned as it is, and each caller decides what it means: an entry count reads it as UNREADABLE
        (Read-AuditLogEntryCount), a prompt figure as blank, and a window or a day count below one as "no day count to quote".
    #>
    param($Value)
    if ($null -eq $Value) { return $null }
    $parsed = 0
    if ([int]::TryParse([string]$Value, [System.Globalization.NumberStyles]::Integer, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$parsed)) { return $parsed }
    return $null
}

function ConvertTo-AuditLogIsoDate {
    <#
    .SYNOPSIS
        A date of the audit-log profile re-read and written as UTC 'yyyy-MM-ddTHH:mm:ssZ' (InvariantCulture), or '' when it is not a date.
    .DESCRIPTION
        Private. A [datetime] or a text is re-parsed with InvariantCulture and RoundtripKind: an offset is converted to UTC, a value with no
        zone is taken as UTC (audit timestamps always are), and a text that is not a date, or anything else, is '' -- so nothing but a
        well-formed date ever reaches the context or the CSV.
    #>
    param($Value)
    $parsed = [datetime]::MinValue
    if ($Value -is [datetime]) { $parsed = $Value }
    elseif ($Value -is [string] -and -not [string]::IsNullOrWhiteSpace($Value)) {
        if (-not [datetime]::TryParse($Value, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind, [ref]$parsed)) { return '' }
    }
    else { return '' }
    if ($parsed.Kind -eq [System.DateTimeKind]::Unspecified) { $parsed = [datetime]::SpecifyKind($parsed, [System.DateTimeKind]::Utc) }
    return $parsed.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture)
}

function Test-AuditLogAbsenceMeasurable {
    <#
    .SYNOPSIS
        The ONE place that says whether a ZERO in an audit-log family may be read as a measured zero.
    .DESCRIPTION
        The audit log can prove that something happened and almost never that nothing did, so a zero speaks only through this predicate
        and a positive never needs it. It is TRUE only when all five of these hold (design spec section 3.6):
          1. AuditLogIngestionEnabled is $true: the Exchange preflight confirmed that audit ingestion is on;
          2. the family is Complete: every one of its weekly searches was read to its end and none hit the record limit;
          3. the family is PipelineObserved: the service returned at least one record of it, so the pipeline is not dead;
          4. AuditLogCoverageConfirmed is $true: the operator passed -PowerPlatformAuditCoverageConfirmed, stating that the customer confirmed
             every relevant production environment logs to Purview for the window. The collector cannot establish this itself: a record from
             environment A proves nothing about environment B;
          5. the family is CONFIRMED (2026-10-22, PR 2): it is on the collector's confirmation list (Get-AuditLogConfirmedFamilies, threaded as the
             TenantContext key AuditLogConfirmedFamilies), which a family joins only by a commit that cites a probe run that met design spec
             section 9's acceptance criteria for it (flow and copilot since 2026-10-25). Until then the family's zeros stay blank in the CSV and no
             consumer states an absence for it. (A guest's zero is kept blank by the stamper itself, not here.)
        Condition 3 is NOT coverage; it only rules out a dead pipeline. Every reader that speaks of an absence rests on this predicate: the
        stamping function and the summary buckets call it, and the clause helper reads only the zeros the stamper wrote through it (scenario
        283 reads a measured absence through the clause). No card raises its confidence above Review on an absence,
        even when this is true. This predicate does not read AuditLogLoaded (a family can only be confirmed, observed and complete on a loaded
        collection); Get-PowerPlatformUseClause does.

        Only a real boolean counts as a confirmation: the text 'False' casts to $true, 1 is not a statement, and an unread preflight is
        $null, so every doubt reads FALSE, the direction that never lets a saving through. A tenant that is $null, lacks a key or does not
        carry the family is FALSE, and the answer is always a real [bool].
    .PARAMETER Family
        'powerapps', 'flow' or 'copilot'.
    .PARAMETER Tenant
        The TenantContext: AuditLogIngestionEnabled, AuditLogCoverageConfirmed, AuditLogConfirmedFamilies and AuditLogFamilies (family name ->
        Complete, PipelineObserved).
    .OUTPUTS
        bool
    #>
    [OutputType([bool])]
    param([string]$Family, [AllowNull()] [hashtable]$Tenant)
    if ($null -eq $Tenant -or [string]::IsNullOrWhiteSpace($Family)) { return $false }
    $ingestion = Get-AuditLogDictionaryValue -Dictionary $Tenant -Key 'AuditLogIngestionEnabled'
    if ($ingestion -isnot [bool] -or -not $ingestion) { return $false }
    $coverage = Get-AuditLogDictionaryValue -Dictionary $Tenant -Key 'AuditLogCoverageConfirmed'
    if ($coverage -isnot [bool] -or -not $coverage) { return $false }
    if (-not (Test-AuditLogFamilyConfirmed -Family $Family -Tenant $Tenant)) { return $false }
    $familyState = Get-AuditLogDictionaryValue -Dictionary (Get-AuditLogDictionaryValue -Dictionary $Tenant -Key 'AuditLogFamilies') -Key $Family
    $complete = Get-AuditLogDictionaryValue -Dictionary $familyState -Key 'Complete'
    $observed = Get-AuditLogDictionaryValue -Dictionary $familyState -Key 'PipelineObserved'
    return (($complete -is [bool]) -and $complete -and ($observed -is [bool]) -and $observed)
}

function Get-AuditLogWindowPhrase {
    <#
    .SYNOPSIS
        The words that say how much of the audit-log window a family read, for a card that quotes one of its figures.
    .DESCRIPTION
        One helper, so the forms cannot drift between the cards that use them (the Get-HumanPbiSignalPhrase idiom):
          the family read the whole window     "in the last 90 days"
          it read less                         "in the 63 of the last 90 days the audit log covered"
          it read exactly one day              "in the 1 day of the last 90 days the audit log covered"
          it read no whole day, or the figure  "in the collected audit log window"
            is not known
          -Partial (a positive kept from a read that was not complete; the caller decides)
                                               "observed in the collected portions of the last 90 days"
          -Partial, and no whole day was read  "observed in the collected audit log window"
        W is the tenant's AuditLogWindowDays and D the family's DaysRead (days covered by its fully read searches only). A read at or
        above the window counts as the whole window. -Partial wins over a whole read, because it says the positive came from an
        incomplete one. A family whose DaysRead is 0 (or below) read no whole day, so there is no day count to quote and the phrase is
        the generic one: "in the 0 of the last 90 days the audit log covered" would say the log covered nothing in the very sentence that
        quotes a figure from it. When the window, the family or (without -Partial) the days read are missing or unreadable the phrase is
        the generic one as well, "in the collected audit log window" ("observed in ..." with -Partial), rather than inventing a day count --
        Get-HumanPbiSignalPhrase's rule. Day counts go through Get-LoaCountPhrase ("1 day", never "1 days"), and the one-day read says
        "1 day of" where the others say "63 of", so that no branch reads "the 1 of the last 90 days". These phrases reach customer cards:
        every branch is a true English clause. Callers join the phrase to a sentence themselves.
    .PARAMETER Family
        'powerapps', 'flow' or 'copilot'.
    .PARAMETER Tenant
        The TenantContext: AuditLogWindowDays and AuditLogFamilies (family name -> DaysRead).
    .PARAMETER Partial
        The figure being quoted is a positive observed in a read that was not complete.
    .OUTPUTS
        string
    #>
    [OutputType([string])]
    param([string]$Family, [AllowNull()] [hashtable]$Tenant, [switch]$Partial)
    $lead = 'in'
    if ($Partial) { $lead = 'observed in' }
    $generic = "$lead the collected audit log window"
    $windowDays = ConvertTo-AuditLogInt -Value (Get-AuditLogDictionaryValue -Dictionary $Tenant -Key 'AuditLogWindowDays')
    $familyState = Get-AuditLogDictionaryValue -Dictionary (Get-AuditLogDictionaryValue -Dictionary $Tenant -Key 'AuditLogFamilies') -Key $Family
    if ($null -eq $windowDays -or $windowDays -lt 1 -or $familyState -isnot [System.Collections.IDictionary]) { return $generic }
    $daysRead = ConvertTo-AuditLogInt -Value (Get-AuditLogDictionaryValue -Dictionary $familyState -Key 'DaysRead')
    # No whole day was read: there is no day count to quote, whichever form was asked for.
    if ($null -ne $daysRead -and $daysRead -lt 1) { return $generic }
    $windowText = Get-LoaCountPhrase -Count $windowDays -Singular 'day' -Plural 'days'
    if ($Partial) { return "observed in the collected portions of the last $windowText" }
    if ($null -eq $daysRead) { return $generic }
    if ($daysRead -ge $windowDays) { return "in the last $windowText" }
    if ($daysRead -eq 1) { return "in the 1 day of the last $windowText the audit log covered" }
    return "in the $daysRead of the last $windowText the audit log covered"
}

# The exclusions of scenario 100-CopilotAdoption's COPILOT residual (100-CopilotAdoption.ps1, $hasCopilotAny), in one place for Test-HoldsCopilotLicence:
# the Copilot Studio and Security Copilot lists scenario 100 falls back to when the catalogue carries no such key, and the Dynamics-family Copilot add-on
# it keeps scenario-local. Scenario 100 owns its own copy and is not edited by this change, so the two are compared off disk by tests/Helpers.Tests.ps1
# ('keeps the residual's exclusions in lockstep with scenario 100').
$script:CopilotHolderDefaults = @{
    Studio   = [string[]]@('COPILOT_STUDIO', 'COPILOT_STUDIO_VIRAL')
    Security = [string[]]@('MICROSOFT_SECURITY_COPILOT')
    Sales    = [string[]]@('Microsoft_Copilot_for_Sales')
}

# One list of a catalogue as a case-insensitive set of clean part numbers (private; Test-HoldsCopilotLicence). A key the catalogue CARRIES is read as it is,
# an empty or $null value included (scenario 100's rule is ContainsKey, not the value); a key it lacks gives the default. Entries are zero-width-stripped
# and trimmed like every held part number, and the list may be an array, a list or a set. The set comes back inside a one-element array so that the
# pipeline does not unroll it.
function Get-CopilotCatalogueSet {
    param($Catalogue, [string]$Key, [string[]]$Default)
    $present = $false
    if ($Catalogue.PSObject.Methods['ContainsKey']) { $present = $Catalogue.ContainsKey($Key) }
    elseif ($Catalogue.PSObject.Methods['Contains']) { $present = $Catalogue.Contains($Key) }
    $source = $Default
    if ($present) { $source = $Catalogue[$Key] }
    $set = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($item in @($source)) {
        $cleanItem = ([string]$item -replace '[\u200B\uFEFF]', '').Trim()
        if ($cleanItem.Length -gt 0) { [void]$set.Add($cleanItem) }
    }
    return , $set
}

function Test-HoldsCopilotLicence {
    <#
    .SYNOPSIS
        Does this account hold a Microsoft 365 Copilot licence, as scenario 100-CopilotAdoption counts one?
    .DESCRIPTION
        Copilot metrics are surfaced for licence holders only (design spec section 1), and the CSV blanks the Copilot columns of an account
        for which this is false. It answers as scenario 100 does (100-CopilotAdoption.ps1, $hasCopilotProd, $hasCopilotBusiness and
        $hasCopilotAny), so the CSV and the scenario cannot disagree about who holds Copilot. A holder is an account with ANY held part number
        that is
          - on SkuData.CopilotProductivitySkus or SkuData.CopilotBusinessSkus (Initialize-SkuData's canonical lists), or
          - the residual: matches 'COPILOT' (any case), is ASSESSABLE (Test-SkuIsAssessable: not a Dynamics 365 app licence and not a
            tenant-level subscription, the class rule of 2026-10-12), and is none of: a Copilot Studio licence (SkuData.CopilotStudioSkus,
            COPILOT_STUDIO and COPILOT_STUDIO_VIRAL when the catalogue has no such key), a Security Copilot licence (SkuData.CopilotSecuritySkus,
            MICROSOFT_SECURITY_COPILOT when it has no such key) or Microsoft_Copilot_for_Sales.
        So a spelling nobody has listed yet, such as Microsoft_365_Copilot_EDU, holds Copilot here exactly as it does in the scenario, and the
        Studio, Security and Copilot for Sales licences alone do not. A list key the catalogue carries is read as it is, an empty or $null value
        included, and only a key it lacks takes the default: that is scenario 100's ContainsKey rule, kept to the letter. Copilot for Sales is
        scenario-local in 100 and local here; both exclusion sets are held in $script:CopilotHolderDefaults, which tests/Helpers.Tests.ps1
        compares with scenario 100's own text.

        A held part number is zero-width-stripped (U+200B, U+FEFF), trimmed and matched without case; scenario 100 compares the raw spelling, which
        differs only for a zero-width character no Graph part number carries. A catalogue given with -SkuData outranks the module-scope one (the
        one Initialize-SkuData loaded) and is the WHOLE truth: a list it lacks is empty or scenario 100's default, never the module-scope one.
        With no catalogue at all, or an empty or $null list of held part numbers, the answer is $false: every doubt reads "not a holder", the
        direction that surfaces nothing. The lists may be arrays, lists or sets. The answer is always a real [bool].
    .PARAMETER SkuList
        The account's held part numbers (ctx.SkuList).
    .PARAMETER SkuData
        Optional catalogue (tenant.SkuData); the module-scope one otherwise.
    .OUTPUTS
        bool
    #>
    [OutputType([bool])]
    param([AllowNull()] [AllowEmptyCollection()] [string[]]$SkuList, [AllowNull()] [hashtable]$SkuData)
    # The module-scope catalogue is read with Get-Variable: before Initialize-SkuData has run the variable does not exist, and a bare
    # $script:SkuData read of it THROWS under a caller's Set-StrictMode instead of giving $null.
    $catalogue = $SkuData
    if ($null -eq $catalogue) { $catalogue = Get-Variable -Name SkuData -Scope Script -ValueOnly -ErrorAction Ignore }
    if ($catalogue -isnot [System.Collections.IDictionary]) { return $false }
    $listed = Get-CopilotCatalogueSet -Catalogue $catalogue -Key 'CopilotProductivitySkus' -Default @()
    $listed.UnionWith((Get-CopilotCatalogueSet -Catalogue $catalogue -Key 'CopilotBusinessSkus' -Default @()))
    # One pass over the held part numbers: a listed one answers at once; a COPILOT-named one waits for the exclusions, which are read only when there is one.
    $named = [System.Collections.Generic.List[string]]::new()
    foreach ($held in @($SkuList)) {
        $cleanHeld = ([string]$held -replace '[\u200B\uFEFF]', '').Trim()
        if ($cleanHeld.Length -eq 0) { continue }
        if ($listed.Contains($cleanHeld)) { return $true }
        if ($cleanHeld -match 'COPILOT') { $named.Add($cleanHeld) }
    }
    if ($named.Count -eq 0) { return $false }
    $excluded = Get-CopilotCatalogueSet -Catalogue $catalogue -Key 'CopilotStudioSkus' -Default $script:CopilotHolderDefaults.Studio
    $excluded.UnionWith((Get-CopilotCatalogueSet -Catalogue $catalogue -Key 'CopilotSecuritySkus' -Default $script:CopilotHolderDefaults.Security))
    $excluded.UnionWith($script:CopilotHolderDefaults.Sales)
    foreach ($candidate in $named) {
        if ($excluded.Contains($candidate)) { continue }
        if (Test-SkuIsAssessable -Sku $candidate -SkuData $catalogue) { return $true }
    }
    return $false
}

# One count of a profile entry (private): @{ Number = the whole number, or $null; Unreadable = whether the entry HAS a value there that is no usable count }.
# A count that is missing, $null or blank is "nothing recorded" (Number $null, not unreadable); a count that is there and cannot be read as a whole number
# -- 'abc', 3.5, '1,234', a number beyond Int32, a boolean, an empty list or a list of several values, an object -- is UNREADABLE, and so is a NEGATIVE
# number: counts are never negative, so a negative figure is an unknown and not "no observed activity" (a measured 0 would assert that nothing happened,
# which the entry does not say). An unreadable count comes back with Number $null, so nothing downstream can mistake it for a figure. The key is called
# Number and not Count because a hashtable has a Count of its own, and a reader of $read.Count could not tell which one it got.
function Read-AuditLogEntryCount {
    param($Entry, [string]$Key)
    $raw = Get-AuditLogDictionaryValue -Dictionary $Entry -Key $Key
    $number = ConvertTo-AuditLogInt -Value $raw
    $blank = ($null -eq $raw) -or ($raw -is [string] -and [string]::IsNullOrWhiteSpace($raw))
    if ($null -ne $number -and $number -lt 0) { $number = $null; $blank = $false }
    return @{ Number = $number; Unreadable = ($null -eq $number -and -not $blank) }
}

# One metric's stamped value (private): a positive count is kept, always. A count that is there but unreadable is unread (''), whatever the predicate says:
# the entry holds something the stamping cannot read, which is not the fact "nothing was seen", and a measured 0 would assert that (a negative count is one
# of those: Read-AuditLogEntryCount calls it unreadable). Anything else -- 0, blank, missing -- is "no observed activity", which is a measured 0 only where
# Test-AuditLogAbsenceMeasurable said so for the metric's family, else unread ('').
function Get-AuditLogMetricValue {
    param($Count, [bool]$AbsenceMeasurable, [bool]$Unreadable = $false)
    if ($Unreadable) { return '' }
    if ($null -ne $Count -and $Count -gt 0) { return $Count }
    if ($AbsenceMeasurable) { return 0 }
    return ''
}

# Is this account a guest (private)? THE GUEST RULE (owner decision 2026-10-25, ledger T7 / RP-1): no probe has shown which key a guest's
# audit-log records carry -- the guest's directory UPN (the #EXT# form) or the home UPN -- so a guest the profile has no entry for may simply be
# looked up under the wrong key. A guest's ZERO therefore stays unread in every family, whatever the predicate says: the stamper writes no
# measured 0 for a guest, and the two state helpers (Get-PowerPlatformUseClause, Get-AuditLogCopilotUse) answer Unread for a guest once no
# positive answered. A guest's POSITIVE still counts: a record found under the guest's key is the guest's. TRUE only for a real $true IsGuest;
# an object without the property, a $null context or anything else is no guest.
function Test-AuditLogGuestAccount {
    param($Ctx)
    if ($null -eq $Ctx) { return $false }
    $property = $Ctx.PSObject.Properties['IsGuest']
    if ($null -eq $property) { return $false }
    return (($property.Value -is [bool]) -and $property.Value)
}

# The Power Apps and Power Automate fields (private): ctx property name -> stamped value. The date is copied only beside a positive
# launch count; a distinct-app count of 0 beside launches is a count the records could not name, so it is unread rather than a zero.
# -AbsenceAllowed $false (a guest, Test-AuditLogGuestAccount) stamps no measured 0 in either family; a positive is copied as always.
function Get-AuditLogPowerPlatformStamp {
    param($Entry, [hashtable]$Tenant, [bool]$AbsenceAllowed = $true)
    $appsMeasurable = $AbsenceAllowed -and (Test-AuditLogAbsenceMeasurable -Family 'powerapps' -Tenant $Tenant)
    $flowMeasurable = $AbsenceAllowed -and (Test-AuditLogAbsenceMeasurable -Family 'flow' -Tenant $Tenant)
    $launches = Read-AuditLogEntryCount -Entry $Entry -Key 'AppLaunches'
    $distinct = Read-AuditLogEntryCount -Entry $Entry -Key 'AppsDistinct'
    $flowEvents = Read-AuditLogEntryCount -Entry $Entry -Key 'FlowAuthoringEvents'
    $hasLaunches = ($null -ne $launches.Number -and $launches.Number -gt 0)
    $lastLaunch = ''
    $distinctValue = ''
    if ($hasLaunches) {
        $lastLaunch = ConvertTo-AuditLogIsoDate -Value (Get-AuditLogDictionaryValue -Dictionary $Entry -Key 'AppLastLaunchUtc')
        if ($null -ne $distinct.Number -and $distinct.Number -gt 0) { $distinctValue = $distinct.Number }
    }
    else { $distinctValue = Get-AuditLogMetricValue -Count $distinct.Number -AbsenceMeasurable $appsMeasurable -Unreadable $distinct.Unreadable }
    return @{
        PpAppLaunches         = (Get-AuditLogMetricValue -Count $launches.Number -AbsenceMeasurable $appsMeasurable -Unreadable $launches.Unreadable)
        PpAppsDistinct        = $distinctValue
        PpAppLastLaunchUtc    = $lastLaunch
        PpFlowAuthoringEvents = (Get-AuditLogMetricValue -Count $flowEvents.Number -AbsenceMeasurable $flowMeasurable -Unreadable $flowEvents.Unreadable)
    }
}

# The prompt figure (private). Blank stays blank. A positive is kept whatever else the account's records carried. A zero is a stamped
# 0 only when the finalized entry says EVERY interaction was identity-confirmed and carried message metadata (CopilotPromptsVerified is
# a real $true) AND the copilot family passes the absence predicate; any other zero, and anything unreadable, is blank.
function Get-AuditLogPromptValue {
    param($Entry, [bool]$AbsenceMeasurable)
    $prompts = ConvertTo-AuditLogInt -Value (Get-AuditLogDictionaryValue -Dictionary $Entry -Key 'CopilotPrompts')
    if ($null -eq $prompts -or $prompts -lt 0) { return '' }
    if ($prompts -gt 0) { return $prompts }
    $verified = Get-AuditLogDictionaryValue -Dictionary $Entry -Key 'CopilotPromptsVerified'
    if ($verified -is [bool] -and $verified -and $AbsenceMeasurable) { return 0 }
    return ''
}

# The Copilot, agent, Microsoft first-party agent and Copilot Studio fields (private): ctx property name -> stamped value. The last-interaction date and the host list
# are copied only beside a positive interaction count; a day count of 0 beside interactions is a count the records could not date, so it
# is unread rather than a zero. THE DAY RULE (PR 3, finding R4), enforced ONCE below both branches and whatever the interaction count says: a
# POSITIVE day count is stamped only when the entry's CopilotDaysVerified is a real $true (every interaction carried a readable timestamp, the way
# a zero prompt count needs CopilotPromptsVerified); a day count the records could not fully date is a lower bound and is UNREAD (''), while the
# interactions, the hosts and every other count beside it are kept. A measured zero day count is no positive count and is not the rule's business.
function Get-AuditLogCopilotStamp {
    param($Entry, [hashtable]$Tenant, [bool]$AbsenceAllowed = $true)
    # -AbsenceAllowed $false (a guest) stamps no measured 0 for any field here; a positive is copied as always.
    $measurable = $AbsenceAllowed -and (Test-AuditLogAbsenceMeasurable -Family 'copilot' -Tenant $Tenant)
    # ctx property -> the entry key it is read from. All of these are plain counts: a positive is copied, anything else goes through the predicate.
    # MicrosoftAgentInteractions (the Copilot identity fix, 2026-10-24) is one of them, and RETENTION is not ELIGIBILITY: a readable positive is copied whatever the family's
    # confirmation says, a 0 is stamped only through the predicate above, and an unreadable or negative count is blank. This function adds no confirmation gate for it or
    # for any other count -- whether the positive may DECIDE anything is the shared readers' business (Get-AuditLogEligiblePositives), never the stamper's.
    $plainCounts = [ordered]@{
        PpAgentInteractions         = 'AgentInteractions'
        PpAgentAuthoringEvents      = 'AgentAuthoringEvents'
        MicrosoftAgentInteractions  = 'MicrosoftAgentInteractions'
        CopilotInteractions         = 'CopilotInteractions'
        CopilotGroundedInteractions = 'CopilotGroundedInteractions'
        CopilotPluginsEnabled       = 'CopilotPluginsEnabled'
        CopilotOtherInteractions    = 'CopilotOtherInteractions'
    }
    $stamp = @{}
    foreach ($property in $plainCounts.Keys) {
        $observed = Read-AuditLogEntryCount -Entry $Entry -Key $plainCounts[$property]
        $stamp[$property] = Get-AuditLogMetricValue -Count $observed.Number -AbsenceMeasurable $measurable -Unreadable $observed.Unreadable
    }
    $stamp['CopilotPrompts'] = Get-AuditLogPromptValue -Entry $Entry -AbsenceMeasurable $measurable
    $interactions = Read-AuditLogEntryCount -Entry $Entry -Key 'CopilotInteractions'
    $daysActive = Read-AuditLogEntryCount -Entry $Entry -Key 'CopilotDaysActive'
    $stamp['CopilotLastInteractionUtc'] = ''
    $stamp['CopilotHosts'] = ''
    if ($null -ne $interactions.Number -and $interactions.Number -gt 0) {
        $stamp['CopilotLastInteractionUtc'] = ConvertTo-AuditLogIsoDate -Value (Get-AuditLogDictionaryValue -Dictionary $Entry -Key 'CopilotLastInteractionUtc')
        $stamp['CopilotHosts'] = ([string](Get-AuditLogDictionaryValue -Dictionary $Entry -Key 'CopilotHosts')).Trim()
        $stamp['CopilotDaysActive'] = ''
        if ($null -ne $daysActive.Number -and $daysActive.Number -gt 0) { $stamp['CopilotDaysActive'] = $daysActive.Number }
    }
    else { $stamp['CopilotDaysActive'] = Get-AuditLogMetricValue -Count $daysActive.Number -AbsenceMeasurable $measurable -Unreadable $daysActive.Unreadable }
    # THE DAY RULE, the one place it is enforced: whichever branch copied a positive day count, it stays only beside a real $true CopilotDaysVerified.
    $daysVerified = Get-AuditLogDictionaryValue -Dictionary $Entry -Key 'CopilotDaysVerified'
    if ($null -ne (Get-AuditLogPositiveCount -Value $stamp['CopilotDaysActive']) -and -not ($daysVerified -is [bool] -and $daysVerified)) { $stamp['CopilotDaysActive'] = '' }
    return $stamp
}

function Set-AuditLogContextFields {
    <#
    .SYNOPSIS
        Stamps one account's fifteen audit-log fields on its [UserContext], metric by metric (design spec section 5).
    .DESCRIPTION
        Called once per user by the orchestrator's per-user loop, beside the Power BI stamping, with the account's user principal name and
        the TenantContext. It reads AuditLogLoaded, AuditLogProfile and AuditLogFamilies itself, and AuditLogIngestionEnabled and
        AuditLogCoverageConfirmed through the predicate (AuditLogWindowDays belongs to Get-AuditLogWindowPhrase). Mutates $Ctx and returns
        nothing, writes nothing and logs nothing: the user principal name is the profile's LOOKUP KEY and appears nowhere else.

        The rule is PER METRIC, whether or not the profile holds an entry for the account, and each metric reads the shared predicate
        (Test-AuditLogAbsenceMeasurable) for its OWN family: powerapps (launches, distinct apps), flow (flow authoring), copilot (agent
        interactions, agent authoring, Microsoft first-party agent interactions and every Copilot field).
          - an observed positive (an [int] above zero after a TryParse) is ALWAYS copied, for every account, whatever the Copilot licence,
            the coverage switch or how much of the window was read: it is a lower bound when the family is not Complete. The CSV applies
            the Copilot holder rule (Test-HoldsCopilotLicence) to its seven Copilot columns, not this function and not to column 122;
          - a count the entry holds that is there but UNREADABLE ('abc', 3.5, '1,234', a number beyond Int32, a boolean, an empty list or a
            list of several values) is '' (unread), whatever the predicate says: the entry says something is there that cannot be read, which
            is not the fact "nothing was seen", and a measured 0 would assert that. A NEGATIVE count is unreadable too: counts are never
            negative, so a negative figure is an unknown, never a measured 0 and never a positive;
          - anything else the entry holds for the metric (0, blank, missing) is "no observed activity", which is a measured 0 only
            when the family passes the predicate, and '' (unread) otherwise;
          - a date and the host list are copied only beside a positive count, dates re-read as UTC ISO text; a day count or a distinct-app
            count of 0 beside a positive base count is unread, not a zero; and a positive Copilot day count is copied only when the entry's
            CopilotDaysVerified is a real $true (every interaction carried a readable timestamp), whatever the interaction count says, else
            it is unread: a day count the records could not fully date is a lower bound, and the interactions beside it are kept;
          - CopilotPrompts: blank stays blank, a positive is kept, and a 0 is stamped only when the entry's CopilotPromptsVerified is a real
            $true (every interaction was identity-confirmed and carried message metadata) AND the copilot family passes the predicate;
          - THE GUEST RULE (2026-10-25, Test-AuditLogGuestAccount): for a guest no field gets a measured 0, in any family, whatever the
            predicate says -- no probe has shown which key a guest's records carry. A guest's positive is copied as always.
        A collection that is not loaded (AuditLogLoaded is not a real $true: -SkipAuditLog, a failed or empty-and-unverified drain) stamps
        nothing: every field keeps its '' default. So does a collection whose AuditLogProfile is not a dictionary ($null, text, an array, an
        object that is no table, or a tenant with no such key) beside AuditLogLoaded $true: a profile nobody can read is a collection nobody
        can read, and taking it for "nobody did anything" would stamp a measured 0 on EVERY user of the tenant. An empty dictionary is a
        profile (a quiet tenant). The entry is found by the dictionary's own comparer, so a profile keyed case-insensitively
        (Complete-AuditLogProfile's is) finds an account whose user principal name differs in case.
    .PARAMETER Ctx
        The account's [UserContext].
    .PARAMETER Upn
        The account's user principal name: the profile's lookup key.
    .PARAMETER Tenant
        The TenantContext hashtable.
    #>
    [CmdletBinding()]
    param($Ctx, [string]$Upn, [AllowNull()] [hashtable]$Tenant)
    if ($null -eq $Ctx -or $null -eq $Tenant) { return }
    $loaded = Get-AuditLogDictionaryValue -Dictionary $Tenant -Key 'AuditLogLoaded'
    if ($loaded -isnot [bool] -or -not $loaded) { return }
    $auditProfile = Get-AuditLogDictionaryValue -Dictionary $Tenant -Key 'AuditLogProfile'
    if ($auditProfile -isnot [System.Collections.IDictionary]) { return }
    $entry = $null
    if (-not [string]::IsNullOrWhiteSpace($Upn)) { $entry = Get-AuditLogDictionaryValue -Dictionary $auditProfile -Key $Upn }
    # THE GUEST RULE (Test-AuditLogGuestAccount): a guest's zero stays unread in every family.
    $absenceAllowed = -not (Test-AuditLogGuestAccount -Ctx $Ctx)
    foreach ($stamp in @((Get-AuditLogPowerPlatformStamp -Entry $entry -Tenant $Tenant -AbsenceAllowed $absenceAllowed), (Get-AuditLogCopilotStamp -Entry $entry -Tenant $Tenant -AbsenceAllowed $absenceAllowed))) {
        foreach ($fieldName in $stamp.Keys) { $Ctx.$fieldName = $stamp[$fieldName] }
    }
}

# ---- Keep signals (audit-log collector PR 2, 2026-10-22): the confirmation gate, the positive reader and the state helper -------------------------------
# Spec section 9: a family whose live acceptance criteria are not met "stays UNREAD in every consumer" -- its zeros stay blank AND its positives change
# no assessment (owner decision D1, strict). The collector's confirmation list (AuditLogCollection's Get-AuditLogConfirmedFamilies, threaded as the
# TenantContext key AuditLogConfirmedFamilies) says which families are confirmed. The eligibility test lives in the helpers below and nowhere else: no
# scenario reads the list, a raw count or the predicate.

# The metrics a consumer may read as a person at work, in the order their words are listed. Name is the [UserContext] property, Family its family,
# EntryKey the profile-entry key the stamper read it from, Singular and Plural the noun phrase (through Get-LoaCountPhrase), and Clause whether
# Get-PowerPlatformUseClause requests it (CopilotInteractions is evidence of use, not a Power Platform metric). The keys avoid the names a hashtable
# has of its own (Count, Keys, Values), which a dotted read would return instead of the entry.
# MicrosoftAgentInteractions (the Copilot identity fix, 2026-10-24; owner decision ID-8) is the LAST row: interactions with the agents Microsoft ships inside
# its own apps are workload activity, a person at work, so every reader of this table (human use, the evidence phrase, the human-use builder) follows it
# through this one row. It is NOT a Power Platform metric (Clause is $false) and NOT Copilot use: the readers that must not see it -- the veto, the Copilot
# statistics, the F1 block and the F1 rights phrase -- read named metrics or named fields, never this table as a whole, so none of them changes.
# Held (owner decision 2026-10-25, ledger OQ2 / RP-2): a metric whose POSITIVE stays unread although its family is confirmed. PpAgentInteractions (Copilot
# Studio agent interactions) is held because no probe has shown whose identity an AUTONOMOUS Copilot Studio agent's run carries: if it is the maker's, a
# positive would read a person at work who did nothing. So its positive is never eligible (Get-AuditLogEligiblePositives), and the Power Platform clause
# answers Unread beside it (its R1 rule: a raw positive with no eligible positive is never an absence). Its ZERO is not in doubt -- no Copilot Studio
# interaction record names the account, whichever identity an autonomous run carries -- so it is stamped and read as any zero. Agent AUTHORING is not
# held: its records name the person who built or published the agent. A commit that lifts a hold cites the probe run that settled its question.
$script:AuditLogUseMetrics = @(
    @{ Name = 'PpAppLaunches'; Family = 'powerapps'; EntryKey = 'AppLaunches'; Singular = 'Power Apps launch'; Plural = 'Power Apps launches'; Clause = $true; Held = $false }
    @{ Name = 'PpFlowAuthoringEvents'; Family = 'flow'; EntryKey = 'FlowAuthoringEvents'; Singular = 'flow authoring event'; Plural = 'flow authoring events'; Clause = $true; Held = $false }
    @{ Name = 'PpAgentInteractions'; Family = 'copilot'; EntryKey = 'AgentInteractions'; Singular = 'agent interaction'; Plural = 'agent interactions'; Clause = $true; Held = $true }
    @{ Name = 'PpAgentAuthoringEvents'; Family = 'copilot'; EntryKey = 'AgentAuthoringEvents'; Singular = 'agent authoring event'; Plural = 'agent authoring events'; Clause = $true; Held = $false }
    @{ Name = 'CopilotInteractions'; Family = 'copilot'; EntryKey = 'CopilotInteractions'; Singular = 'Copilot interaction'; Plural = 'Copilot interactions'; Clause = $false; Held = $false }
    @{ Name = 'MicrosoftAgentInteractions'; Family = 'copilot'; EntryKey = 'MicrosoftAgentInteractions'; Singular = 'interaction with Microsoft first-party agents'; Plural = 'interactions with Microsoft first-party agents'; Clause = $false; Held = $false }
)
# What the absence sentence calls an event of each family, in the families' own order (also the order of the families everywhere below).
$script:AuditLogAbsenceKinds = [ordered]@{ powerapps = 'Power Apps launch'; flow = 'flow authoring'; copilot = 'agent event' }

function Test-AuditLogFamilyConfirmed {
    <#
    .SYNOPSIS
        Is this audit-log family on the collector's confirmation list, the families whose live acceptance criteria (design spec section 9) were met?
    .DESCRIPTION
        The list is AuditLogCollection's Get-AuditLogConfirmedFamilies, threaded by the orchestrator as the TenantContext key
        AuditLogConfirmedFamilies. A family joins it only by a commit that cites a probe run in which its criteria were met: flow and copilot since
        2026-10-25, powerapps not yet, so every consumer reads powerapps as unread. TRUE only when the key holds an array or a list (IList) that has an entry which, trimmed, equals
        the family without regard to case. Anything else is FALSE -- a tenant that is not a [hashtable] ($null, a text, an [ordered] dictionary), a missing
        key, $null, a text, a table, a set, an entry that is not text, a blank family -- because unknown never lets a family count. The answer is always a
        real [bool].
    .PARAMETER Family
        'powerapps', 'flow' or 'copilot'.
    .PARAMETER Tenant
        The TenantContext.
    .OUTPUTS
        bool
    #>
    [OutputType([bool])]
    param([string]$Family, $Tenant)
    if ($Tenant -isnot [hashtable] -or [string]::IsNullOrWhiteSpace($Family)) { return $false }
    $confirmed = Get-AuditLogDictionaryValue -Dictionary $Tenant -Key 'AuditLogConfirmedFamilies'
    if ($confirmed -isnot [System.Collections.IList]) { return $false }
    foreach ($entry in $confirmed) {
        if ($entry -is [string] -and $entry.Trim() -ieq $Family) { return $true }
    }
    return $false
}

# One family flag of the tenant's per-family block as a real [bool] (private): Loaded, Complete or PipelineObserved. Anything but a real $true reads $false.
function Get-AuditLogFamilyFlag {
    param($Tenant, [string]$Family, [string]$Flag)
    $familyState = Get-AuditLogDictionaryValue -Dictionary (Get-AuditLogDictionaryValue -Dictionary $Tenant -Key 'AuditLogFamilies') -Key $Family
    $value = Get-AuditLogDictionaryValue -Dictionary $familyState -Key $Flag
    return (($value -is [bool]) -and $value)
}

# The ONE reader of a positive count (private): the [int] above zero that a context value holds, else $null. A context count is an [int] or the empty
# text (PR #208: `0 -ne ''` is $false, so a compare against '' decides nothing), so the value is read through IsNullOrWhiteSpace and a TryParse with
# InvariantCulture and integer styles. $null, a blank, 0, a negative number, text that is no whole number, a fraction, and anything that is a list
# or a table (not a count the stamper writes) all read $null. No consumer re-derives this.
function Get-AuditLogPositiveCount {
    param($Value)
    if ($null -eq $Value) { return $null }
    if ($Value -is [System.Collections.IEnumerable] -and $Value -isnot [string]) { return $null }
    $text = [string]$Value
    if ([string]::IsNullOrWhiteSpace($text)) { return $null }
    $parsed = 0
    if (-not [int]::TryParse($text, [System.Globalization.NumberStyles]::Integer, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$parsed)) { return $null }
    if ($parsed -le 0) { return $null }
    return $parsed
}

# A list of phrases as one clause (private): "A", "A and B", "A, B and C" (no serial comma); -LastWord 'or' gives "A or B", "A, B or C". Blank entries are skipped.
function Join-AuditLogPhraseList {
    param([string[]]$Phrases, [string]$LastWord = 'and')
    $items = @($Phrases | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($items.Count -eq 0) { return '' }
    if ($items.Count -eq 1) { return $items[0] }
    return (@($items[0..($items.Count - 2)]) -join ', ') + " $LastWord " + $items[$items.Count - 1]
}

function Get-AuditLogEligiblePositives {
    <#
    .SYNOPSIS
        THE one eligibility rule: the audit-log counts a consumer may read as a person at work, as an ordered list of objects with Family, Metric, Count
        and Phrase -- launches, flow authoring, agent interactions, agent authoring, Copilot interactions, Microsoft first-party agent interactions -- or nothing.
    .DESCRIPTION
        Strict D1 (owner decision 2026-10-22) and N1 (the plan's review round 2) in one place. A count is eligible only when
          1. the TENANT's AuditLogLoaded is a real $true AND its AuditLogProfile is a dictionary -- a count on the context is not proof of a loaded
             collection: the stamper leaves a prepopulated field alone when the collection is not loaded, and a test or a trait can put a count on a
             context directly. A profile that is no dictionary ($null, a text, an array, a missing key) is a collection nobody can read: the stamper
             stamps nothing for it and Get-PowerPlatformUseClause reads it as Unread, so a positive prepopulated under it counts for nothing here
             either (fail closed). An EMPTY dictionary is a profile, a quiet tenant, and does not stop a count;
          2. the context value is a positive count (Get-AuditLogPositiveCount: a 0, a blank or anything unreadable is never positive); and
          3. its family is confirmed (Test-AuditLogFamilyConfirmed): a positive of an unconfirmed family stays on the context and in the CSV and
             changes no assessment. It is never returned, and it never becomes a zero either; and
          4. the metric is not HELD (the table's Held, 2026-10-25: Copilot Studio agent interactions): a held metric's positive is treated exactly
             like an unconfirmed family's.
        A confirmed family's positive counts from a partial read and without the coverage switch -- a positive is evidence whatever else was read.
        Phrase is the count phrase ("3 Power Apps launches", "1 flow authoring event", "4 agent interactions", "1 agent authoring event", "1 Copilot
        interaction", "6 interactions with Microsoft first-party agents"), through Get-LoaCountPhrase. A null context or tenant, a context without the
        property and a tenant without a key give nothing.
        Emits the objects one by one; callers wrap the call in @(...). The objects are PSCustomObjects, not tables, because a table's Count is its entry
        count and not the key of that name.
    #>
    param($Ctx, $Tenant)
    if ($null -eq $Ctx -or $Tenant -isnot [hashtable]) { return }
    $loaded = Get-AuditLogDictionaryValue -Dictionary $Tenant -Key 'AuditLogLoaded'
    if ($loaded -isnot [bool] -or -not $loaded) { return }
    $profileMap = Get-AuditLogDictionaryValue -Dictionary $Tenant -Key 'AuditLogProfile'
    if ($profileMap -isnot [System.Collections.IDictionary]) { return }
    foreach ($metric in $script:AuditLogUseMetrics) {
        $property = $Ctx.PSObject.Properties[$metric.Name]
        if ($null -eq $property) { continue }
        $count = Get-AuditLogPositiveCount -Value $property.Value
        if ($null -eq $count) { continue }
        if (-not (Test-AuditLogFamilyConfirmed -Family $metric.Family -Tenant $Tenant)) { continue }
        if (($metric.Held -is [bool]) -and $metric.Held) { continue }
        [pscustomobject]@{
            Family = $metric.Family
            Metric = $metric.Name
            Count  = $count
            Phrase = (Get-LoaCountPhrase -Count $count -Singular $metric.Singular -Plural $metric.Plural)
        }
    }
}

function Test-AuditLogHumanUse {
    <#
    .SYNOPSIS
        Does the audit log show this account at work -- is any of the six audit-log counts positive, for a confirmed family on a loaded collection?
    .DESCRIPTION
        The ONE decision point for "a person at work, by the audit log": 050 (its activity gate and its passive-sync exclusion), 170 (its twin of that gate and
        its sync-only wording), 100 (the COPILOT_RECLAIM money guard), 265 (the "No activity detected across any workload" fallback sentence it drops) and 125 (the
        no-dependency card's activity clause and confidence gate) all call it, so they cannot drift. It reads Get-AuditLogEligiblePositives and nothing else:
        positives only, never an absence, so a 0, a blank, an unreadable count, an unconfirmed family, an unloaded collection and a profile that is not a
        dictionary are all FALSE. A null context or tenant is FALSE, and a context without the audit properties too, never a throw: this runs inside scenario
        Evaluate blocks, where a throw is swallowed as a skipped scenario. The answer is always a real [bool].
    .OUTPUTS
        bool
    #>
    [OutputType([bool])]
    param($Ctx, $Tenant)
    if ($null -eq $Ctx -or $Tenant -isnot [hashtable]) { return $false }
    return (@(Get-AuditLogEligiblePositives -Ctx $Ctx -Tenant $Tenant).Count -gt 0)
}

# The words that say how much of the window the families behind a POSITIVE were read (private; owner decision D3, 2026-10-22: the caller decides).
# "observed in the last 90 days" when EVERY family listed was read completely and their plain window phrases agree; otherwise the partial form,
# "observed in the collected portions of the last 90 days", when the families' partial phrases agree; otherwise the generic
# "observed in the collected audit log window" (a family that read no whole day, or whose figures cannot be read, has the generic partial phrase).
function Get-AuditLogUsePhrase {
    param([string[]]$Families, $Tenant)
    $generic = 'observed in the collected audit log window'
    $names = @($Families | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($names.Count -eq 0 -or $Tenant -isnot [hashtable]) { return $generic }
    $allComplete = $true
    foreach ($name in $names) {
        if (-not (Get-AuditLogFamilyFlag -Tenant $Tenant -Family $name -Flag 'Complete')) { $allComplete = $false }
    }
    $plainPhrases = @($names | ForEach-Object { Get-AuditLogWindowPhrase -Family $_ -Tenant $Tenant })
    if ($allComplete -and @($plainPhrases | Select-Object -Unique).Count -eq 1) { return "observed $($plainPhrases[0])" }
    $partialPhrases = @($names | ForEach-Object { Get-AuditLogWindowPhrase -Family $_ -Tenant $Tenant -Partial })
    if (@($partialPhrases | Select-Object -Unique).Count -eq 1) { return $partialPhrases[0] }
    return $generic
}

function Get-AuditLogUseItem {
    <#
    .SYNOPSIS
        The ONE audit-log evidence phrase -- "3 Power Apps launches and 2 flow authoring events observed in the last 90 days" -- or '' when there is none.
    .DESCRIPTION
        The eligible positives' phrases joined "A, B and C", then the window phrase of the families they come from (Get-AuditLogUsePhrase: the plain
        "observed in the last 90 days" when every family was read completely, the partial form otherwise). Only what Get-AuditLogEligiblePositives
        returns is named: an unconfirmed family's count, a 0, a blank, an unreadable count, an unloaded collection and a profile that is not a dictionary
        are left out of the words as well as out of the decision. EXPORTED because scenarios 170, 125, 095 and 100 call it from their Evaluate blocks (and Test-AuditLogFirstPartyAgentUse and Get-AuditLogF1RightsItem through -Metrics) (the audit
        contribution ALONE, not the human-use builder's whole result, which also carries web, Cloud PC and Power BI items; 125 only where its Power
        Platform note does not already name a launch or a flow); Get-HumanAppUseEvidence (130 and 135) adds
        the same phrase as ONE item, so the cards list it once.

        SCOPE (PR 3, review finding N2): -Families and -Metrics, both optional, narrow the phrase to some of the eligible positives AFTER the eligibility rule
        has run, so a scope can only take evidence away, never admit any. -Families names families ('powerapps', 'flow', 'copilot'); -Metrics names rows of the use
        table by their Name (PpAppLaunches, PpFlowAuthoringEvents, PpAgentInteractions, PpAgentAuthoringEvents, CopilotInteractions, MicrosoftAgentInteractions). The
        copilot family holds four of the six metrics, so -Families copilot is NOT an authoring-only reader: the F1 reader (Test-AuditLogAgentAuthoringBlocksF1) asks for the one metric. Names
        compare without regard to case; a blank name is ignored, and with no name left a scope is off. Both given means a positive must pass both. A scope that
        matches nothing gives ''. The window phrase is worded over the families that REMAIN, not over the families that were eligible. Called with neither, the
        answer is PR 2's phrase byte for byte (130, 135 and 170 call it so).
    .PARAMETER Families
        Optional: only the positives of these families.
    .PARAMETER Metrics
        Optional: only the positives of these use-table rows, by Name.
    .OUTPUTS
        string
    #>
    [OutputType([string])]
    param($Ctx, $Tenant, [string[]]$Families, [string[]]$Metrics)
    $positives = @(Get-AuditLogEligiblePositives -Ctx $Ctx -Tenant $Tenant)
    if ($positives.Count -eq 0) { return '' }
    $scopeFamilies = @($Families | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ })
    $scopeMetrics = @($Metrics | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ })
    if ($scopeFamilies.Count -gt 0) { $positives = @($positives | Where-Object { $_.Family -in $scopeFamilies }) }
    if ($scopeMetrics.Count -gt 0) { $positives = @($positives | Where-Object { $_.Metric -in $scopeMetrics }) }
    if ($positives.Count -eq 0) { return '' }
    $families = @($positives | ForEach-Object { $_.Family } | Select-Object -Unique)
    return (Join-AuditLogPhraseList -Phrases @($positives | ForEach-Object { $_.Phrase })) + ' ' + (Get-AuditLogUsePhrase -Families $families -Tenant $Tenant)
}

# The window an ABSENCE sentence quotes (private): the families' plain phrase when they all agree, else the generic "in the collected audit log window".
function Get-AuditLogAbsenceWindow {
    param([string[]]$Families, $Tenant)
    $phrases = @($Families | ForEach-Object { Get-AuditLogWindowPhrase -Family $_ -Tenant $Tenant })
    if ($phrases.Count -gt 0 -and @($phrases | Select-Object -Unique).Count -eq 1) { return $phrases[0] }
    return 'in the collected audit log window'
}

function Get-PowerPlatformUseClause {
    <#
    .SYNOPSIS
        What the audit log says about Power Platform use by this account, for the named families: use, an observed or measured absence, or nothing.
    .DESCRIPTION
        THE one state helper behind 050's Power Platform note, 080's, 081's and 265's F1 hedges, 125's four notes and 283's Power Apps review card (which
        fires on MeasuredZero alone and writes its own lead, never Absence). Returns a table with State, Window,
        Absence and Use (all text). The states are checked IN THIS ORDER, and every doubt reads Unread:
          Positive     Get-AuditLogEligiblePositives returns at least one count of a requested family (powerapps: launches; flow: flow authoring;
                       copilot: agent interactions and agent authoring -- CopilotInteractions and MicrosoftAgentInteractions are not Power Platform metrics
                       and are not requested).
                       Use is those counts' phrases joined "A, B and C" plus the window phrase ("3 Power Apps launches observed in the last 90 days"),
                       Window is that phrase. Positives come first (strict D1): a positive of one family wins over an unread other, and a positive of an
                       UNCONFIRMED requested family is not a Positive and not an absence -- it is left out of Use, and the other families still answer.
          Unread       the collection is not loaded (AuditLogLoaded not a real $true), its profile is not a table, a requested family is not Loaded, not
                       confirmed (Test-AuditLogFamilyConfirmed) or not PipelineObserved (a family that returned no record says nothing), or (R1) a
                       requested metric's RAW profile value is unreadable ('abc', 3.5, a negative number, a list) or positive while the context holds no
                       positive. The clause re-reads the account's profile entry through the stamper's own Read-AuditLogEntryCount, because the context
                       alone cannot tell the stamper's '' for "unreadable" from its '' for "observed zero"; the validation stays in that one reader.
                       Since 2026-10-25 also: the account is a GUEST (Test-AuditLogGuestAccount: no probe has shown which key a guest's records carry,
                       so no absence is stated about a guest). This comes after Positive, so a guest's positive still answers. A HELD metric's positive
                       (the metric table's Held: Copilot Studio agent interactions) is never a Positive and lands here through R1 above.
                       Window, Absence and Use are empty.
          MeasuredZero every requested metric's stamped context value IS an [int] equal to 0 (never a bare `-eq 0`: PowerShell's `0 -eq ''` is $true, so
                       a coerced compare would read a blank as a measured zero). The stamper writes a 0 only for a family that passes the five-condition
                       predicate (Test-AuditLogAbsenceMeasurable) and a readable raw count, so this needs no second predicate call.
          ObservedZero otherwise: a readable zero, blank or missing count on a loaded, confirmed and observed family that the predicate does not pass
                       (the coverage switch is off, or the read was incomplete).
        For MeasuredZero and ObservedZero, Window is the requested families' plain window phrase when they all agree (else "in the collected audit log
        window") and Absence is "the audit log shows no <kinds> by this <subject> <Window>" -- no capital, no stop; kinds are "Power Apps launch",
        "flow authoring" and "agent event", joined "A, B or C". The absence predicate does not read AuditLogLoaded; this helper does (a family can only be
        confirmed, observed and loaded on a loaded collection). A null context or tenant, a missing key and an unknown or empty family list give Unread,
        never a throw: this runs inside scenario Evaluate blocks.
    .PARAMETER Ctx
        The account's [UserContext].
    .PARAMETER Tenant
        The TenantContext.
    .PARAMETER Families
        The families the card speaks about: 'powerapps', 'flow', 'copilot'.
    .PARAMETER Subject
        'account' (default) or 'guest', without regard to case: who the absence sentence names ("this account", "this guest").
    .OUTPUTS
        hashtable
    #>
    [OutputType([hashtable])]
    param(
        $Ctx,
        $Tenant,
        [string[]]$Families,
        [ValidateSet('account', 'guest')] [string]$Subject = 'account'
    )
    # [ValidateSet] matches without regard to case but keeps the argument as it was typed, so -Subject Guest would print "this Guest".
    $Subject = $Subject.ToLowerInvariant()
    $answer = @{ State = 'Unread'; Window = ''; Absence = ''; Use = '' }
    if ($null -eq $Ctx -or $Tenant -isnot [hashtable]) { return $answer }
    $known = @($script:AuditLogAbsenceKinds.Keys)
    $wanted = @($Families | ForEach-Object { ([string]$_).Trim().ToLowerInvariant() } | Where-Object { $_ })
    if ($wanted.Count -eq 0 -or @($wanted | Where-Object { $_ -notin $known }).Count -gt 0) { return $answer }
    $requested = @($known | Where-Object { $_ -in $wanted })
    $metrics = @($script:AuditLogUseMetrics | Where-Object { $_.Clause -and $_.Family -in $requested })
    $metricNames = @($metrics | ForEach-Object { $_.Name })

    # 1. Positive.
    $positives = @(Get-AuditLogEligiblePositives -Ctx $Ctx -Tenant $Tenant | Where-Object { $_.Metric -in $metricNames })
    if ($positives.Count -gt 0) {
        $positiveFamilies = @($positives | ForEach-Object { $_.Family } | Select-Object -Unique)
        $usePhrase = Get-AuditLogUsePhrase -Families $positiveFamilies -Tenant $Tenant
        $answer.State = 'Positive'
        $answer.Window = $usePhrase
        $answer.Use = (Join-AuditLogPhraseList -Phrases @($positives | ForEach-Object { $_.Phrase })) + ' ' + $usePhrase
        return $answer
    }

    # 2. Unread. THE GUEST RULE first (2026-10-25): no absence is stated about a guest.
    if (Test-AuditLogGuestAccount -Ctx $Ctx) { return $answer }
    $loaded = Get-AuditLogDictionaryValue -Dictionary $Tenant -Key 'AuditLogLoaded'
    $profileMap = Get-AuditLogDictionaryValue -Dictionary $Tenant -Key 'AuditLogProfile'
    if ($loaded -isnot [bool] -or -not $loaded -or $profileMap -isnot [System.Collections.IDictionary]) { return $answer }
    foreach ($family in $requested) {
        if (-not ((Get-AuditLogFamilyFlag -Tenant $Tenant -Family $family -Flag 'Loaded') -and (Test-AuditLogFamilyConfirmed -Family $family -Tenant $Tenant) -and (Get-AuditLogFamilyFlag -Tenant $Tenant -Family $family -Flag 'PipelineObserved'))) { return $answer }
    }
    $entry = $null
    $upnProperty = $Ctx.PSObject.Properties['UPN']
    if ($null -ne $upnProperty -and -not [string]::IsNullOrWhiteSpace([string]$upnProperty.Value)) { $entry = Get-AuditLogDictionaryValue -Dictionary $profileMap -Key ([string]$upnProperty.Value) }
    foreach ($metric in $metrics) {
        $raw = Read-AuditLogEntryCount -Entry $entry -Key $metric.EntryKey
        if ($raw.Unreadable -or ($null -ne $raw.Number -and $raw.Number -gt 0)) { return $answer }
    }

    # 3. MeasuredZero, else 4. ObservedZero.
    $measured = $true
    foreach ($zeroMetric in $metrics) {
        $property = $Ctx.PSObject.Properties[$zeroMetric.Name]
        $stamped = $null
        if ($null -ne $property) { $stamped = $property.Value }
        $isMeasuredZero = ($stamped -is [int] -and $stamped -eq 0)
        if (-not $isMeasuredZero) { $measured = $false }
    }
    $answer.State = 'ObservedZero'
    if ($measured) { $answer.State = 'MeasuredZero' }
    $window = Get-AuditLogAbsenceWindow -Families $requested -Tenant $Tenant
    $kinds = Join-AuditLogPhraseList -Phrases @($requested | ForEach-Object { $script:AuditLogAbsenceKinds[$_] }) -LastWord 'or'
    $answer.Window = $window
    $answer.Absence = "the audit log shows no $kinds by this $Subject $window"
    return $answer
}

# ---- Copilot intensity (audit-log collector PR 3, 2026-10-24): the readers of the Copilot fields ---------------------------------------------------------------
# Strict D1 governs every function below as it governs the readers of PR 2: the Copilot fields of a context are read only on a LOADED collection whose profile is a
# table and whose copilot family is CONFIRMED, and anything else gets the fail-closed answer (no veto, an Unread state, a 0, no sentence, no block). A positive of an
# unconfirmed family stays on the context and in the CSV and changes nothing, and no reader turns a blank into a zero: a measured zero is an [int] 0 on the stamped
# value and nothing else. Every function is property-guarded because it runs inside scenario Evaluate blocks, where a throw is swallowed as a skipped scenario: a null
# context or tenant, a missing property and an unreadable value give the fail-closed answer and never an error. No scenario calls a private reader below or reads a
# Copilot field: the last Describe of tests/AuditLogKeepSignals.Tests.ps1 keeps every scenario file, by AST, off them.

# Does a POSITIVE Copilot count count under this tenant? (private) Asked of THE one eligibility rule itself (Get-AuditLogEligiblePositives), so its three conditions --
# the collection loaded (a real $true AuditLogLoaded), its profile a table, the copilot family confirmed -- are stated there and nowhere else: a probe context holding
# one Copilot interaction is handed to the rule and the answer is whether that count is eligible. Every Copilot reader below asks this FIRST and looks at no Copilot
# field of the context until it holds. A null or foreign tenant is $false, and the answer is always a real [bool].
function Test-AuditLogCopilotEligible {
    [OutputType([bool])]
    param($Tenant)
    $probe = [pscustomobject]@{ CopilotInteractions = 1 }
    return (@(Get-AuditLogEligiblePositives -Ctx $probe -Tenant $Tenant | Where-Object { $_.Metric -eq 'CopilotInteractions' }).Count -gt 0)
}

# One stamped Copilot count as the members of Get-AuditLogCopilotUse show it (private): a positive count as an [int], an [int] 0 (the stamper's measured zero, which it
# writes only through the absence predicate), else '' -- a blank, text, a negative number and every other type read '' and are never turned into a 0. A missing
# property reads ''.
function Get-AuditLogCopilotCountMember {
    param($Ctx, [string]$Name)
    $property = $Ctx.PSObject.Properties[$Name]
    if ($null -eq $property) { return '' }
    $stampedValue = $property.Value
    if ($stampedValue -is [int] -and $stampedValue -eq 0) { return 0 }
    $positiveValue = Get-AuditLogPositiveCount -Value $stampedValue
    if ($null -ne $positiveValue) { return $positiveValue }
    return ''
}

# The stamped CopilotHosts text ("Teams 12; Word 3; Chat 40") as one object per part, in the order written (private): @{ Label; Count }. A part is "<label> <count>":
# the COUNT is the LAST whitespace-separated token (a label may hold spaces: "Copilot in Azure 300") and must be a positive whole number (Get-AuditLogPositiveCount);
# a part with no label, no count, a count that is no positive whole number or a blank part is dropped. A label is the words before the count joined by single spaces.
# Emits the objects one by one; callers wrap the call in @(...).
function ConvertFrom-AuditLogCopilotHostList {
    param([string]$HostList)
    foreach ($part in @($HostList -split ';')) {
        $partText = $part.Trim()
        if ($partText.Length -eq 0) { continue }
        $tokens = @($partText -split '\s+')
        if ($tokens.Count -lt 2) { continue }
        $hostCount = Get-AuditLogPositiveCount -Value $tokens[$tokens.Count - 1]
        if ($null -eq $hostCount) { continue }
        [pscustomobject]@{ Label = ($tokens[0..($tokens.Count - 2)] -join ' '); Count = $hostCount }
    }
}

# The host sentence of Get-AuditLogCopilotUse (private): "Most used in A (n), B (n) and C (n), with N other hosts." over the THREE hosts with the highest counts, ties in
# label order (ordinal, without regard to case: the collector's own order), "with 1 other host" for one more, no remainder at three or fewer, "Most used in A (n)." for
# one and "A (n) and B (n)" for two; '' when the list holds no readable part. The full list stays in the CSV and the dashboard: with a three-word label such as "Copilot
# in Azure" a one-sentence host list measured 41 words through the dashboard's renderer (plan evidence E2c), the split form 20.
function Get-AuditLogCopilotHostSentence {
    param([string]$HostList)
    $hostParts = [System.Collections.Generic.List[object]]::new()
    foreach ($hostPart in @(ConvertFrom-AuditLogCopilotHostList -HostList $HostList)) { $hostParts.Add($hostPart) }
    if ($hostParts.Count -eq 0) { return '' }
    $hostParts.Sort([System.Comparison[object]] {
            param($left, $right)
            $byCount = $right.Count.CompareTo($left.Count)
            if ($byCount -ne 0) { return $byCount }
            return [string]::Compare($left.Label, $right.Label, [System.StringComparison]::OrdinalIgnoreCase)
        })
    $shown = @($hostParts | Select-Object -First 3 | ForEach-Object { "$($_.Label) ($($_.Count.ToString([System.Globalization.CultureInfo]::InvariantCulture)))" })
    $text = 'Most used in ' + (Join-AuditLogPhraseList -Phrases $shown)
    $others = $hostParts.Count - $shown.Count
    if ($others -gt 0) { $text += ', with ' + (Get-LoaCountPhrase -Count $others -Singular 'other host' -Plural 'other hosts') }
    return $text + '.'
}

function Test-AuditLogCopilotPromptVerified {
    <#
    .SYNOPSIS
        Does the audit log show a VERIFIED Copilot prompt for this account -- THE veto that makes a Microsoft 365 Copilot holder the usage report shows idle read as active?
    .DESCRIPTION
        $true only when the copilot family is eligible (Get-AuditLogEligiblePositives' three conditions: the collection loaded, its profile a table, the family
        confirmed) AND the context's CopilotPrompts is a positive count (Get-AuditLogPositiveCount). A null context or tenant, a context without the property, a blank,
        a 0 (a measured zero prompt count is no prompt), text, a negative number and any other unreadable value are $false, never an error. The answer is always a real
        [bool]. It is THE veto of the owner decision of 2026-10-18 (a holder with a verified prompt is active whatever the usage report shows): it can only withdraw a Copilot
        reclaim, so it moves money only DOWN. Consumer: scenario 100, whose COPILOT_RECLAIM stands down on it.

        What a counted prompt is (design spec 3.5): the collector counts a message with a boolean isPrompt = true ONLY on an IDENTITY-CONFIRMED Microsoft 365 Copilot
        interaction (identity Copilot.MicrosoftCopilot.<app>) that carried message metadata, so these never supply one: a HOST-ONLY interaction (no identity, a host
        the fallback table lists), a Copilot Studio agent conversation (identity Copilot.Studio.<id>), an agent AUTHORING event (a Bot* operation), an interaction with a
        Microsoft first-party agent (identity MicrosoftAgent.*, the context's MicrosoftAgentInteractions: workload activity, and never a prompt even when its record carried
        prompt metadata -- the collector counts no prompt on it) and an interaction of ANOTHER product or an unknown identity (CopilotOtherInteractions); nor does an interaction
        whose messages hold no prompt. The interaction count is a different field
        (CopilotInteractions): twelve interactions with no prompt are not a prompt and are never read here, so an account with interactions and a blank prompt count is
        $false.
    .OUTPUTS
        bool
    #>
    [OutputType([bool])]
    param($Ctx, $Tenant)
    if ($null -eq $Ctx) { return $false }
    if (-not (Test-AuditLogCopilotEligible -Tenant $Tenant)) { return $false }
    $promptProperty = $Ctx.PSObject.Properties['CopilotPrompts']
    if ($null -eq $promptProperty) { return $false }
    return ($null -ne (Get-AuditLogPositiveCount -Value $promptProperty.Value))
}

function Get-AuditLogCopilotUse {
    <#
    .SYNOPSIS
        What the audit log says about this account's Microsoft 365 Copilot use: a state, the stamped figures, the one intensity sentence and the host sentence.
    .DESCRIPTION
        Returns @{ State; Interactions; DaysActive; Prompts; Hosts; Grounded; Sentence; HostSentence }. Nothing of the context is read until Test-AuditLogCopilotEligible
        holds (strict D1: the collection loaded, its profile a table, the copilot family confirmed); without it the answer is State Unread with every other member ''.
        A context that has no CopilotInteractions property at all (not a [UserContext], not an object the stamper wrote to) is Unread too, never an observed zero: a blank VALUE
        is ObservedZero, a missing property says nothing.
        The states are checked IN THIS ORDER, every doubt reading Unread (the order of Get-PowerPlatformUseClause):
          Positive     CopilotInteractions is an eligible positive (Get-AuditLogEligiblePositives, the one rule: a positive count of a confirmed family on a loaded
                       collection, a partial read and a missing coverage statement included).
          Unread       the copilot family was not Loaded or its pipeline not observed, or (R1) the account's RAW profile entry for the count is unreadable or positive
                       while the context shows no positive. The entry is re-read through the stamper's own Read-AuditLogEntryCount, because the context alone cannot
                       tell the stamper's '' for "unreadable" from its '' for "observed zero". Since 2026-10-25 also a GUEST (Test-AuditLogGuestAccount): no
                       probe has shown which key a guest's records carry, so a guest's zero is never read; a guest's positive still answers Positive.
          MeasuredZero CopilotInteractions IS an [int] equal to 0, which the stamper writes only through the absence predicate (Test-AuditLogAbsenceMeasurable). The
                       test is `-is [int] -and -eq 0` on the stamped value and nothing else: PowerShell's `0 -eq ''` is $true, so a bare or reversed compare would read a
                       blank as a measured zero.
          ObservedZero otherwise: a blank, or a count the predicate did not pass, on a loaded, confirmed, observed family.
        The members are the stamped values as an [int] or '' (a blank stays blank and is never turned into a 0; a measured zero is [int] 0; DaysActive is '' whenever the
        stamper left it unread, which it does for a day count the records could not fully date -- Get-AuditLogCopilotStamp). Hosts is the stamped host list, and only in
        the Positive state.

        Sentence, '' unless Positive, is the ONE intensity sentence: "The audit log shows N Copilot interaction(s)" + " on M day(s)" (only when DaysActive is positive,
        so a day count that is unread leaves it out) + " " + the window phrase of the copilot family (plain "observed in the last 90 days", or the partial form, or the
        generic one: Get-AuditLogUsePhrase) + ", K with accessed resources" (only when Grounded is positive) + ", P prompt(s)" (only when Prompts is positive) + ".". It
        carries NO host list. HostSentence, '' unless Positive and the stamped host list holds a readable part, is a sentence of its own: "Most used in A (n), B (n) and
        C (n), with N other hosts." over the three hosts with the highest counts. Measured through the dashboard's renderer (plan evidence E2c): the intensity sentence at
        its longest (four-digit counts, the partial window, every optional part) is 26 words, the host sentence with the three longest labels 20; a one-sentence form
        with the host list measured 41 and was rejected.
    .PARAMETER Ctx
        The account's [UserContext].
    .PARAMETER Tenant
        The TenantContext.
    .OUTPUTS
        hashtable
    #>
    [OutputType([hashtable])]
    param($Ctx, $Tenant)
    $answer = @{ State = 'Unread'; Interactions = ''; DaysActive = ''; Prompts = ''; Hosts = ''; Grounded = ''; Sentence = ''; HostSentence = '' }
    if ($null -eq $Ctx) { return $answer }
    if (-not (Test-AuditLogCopilotEligible -Tenant $Tenant)) { return $answer }
    # An object that carries no CopilotInteractions property at all is no context the stamper ever wrote to: nothing is known about the account, and a missing value is never an observed zero.
    $interactionsProperty = $Ctx.PSObject.Properties['CopilotInteractions']
    if ($null -eq $interactionsProperty) { return $answer }

    # 1. Positive.
    $positive = @(Get-AuditLogEligiblePositives -Ctx $Ctx -Tenant $Tenant | Where-Object { $_.Metric -eq 'CopilotInteractions' })
    if ($positive.Count -gt 0) {
        $answer.State = 'Positive'
        $answer.Interactions = $positive[0].Count
        $answer.DaysActive = Get-AuditLogCopilotCountMember -Ctx $Ctx -Name 'CopilotDaysActive'
        $answer.Prompts = Get-AuditLogCopilotCountMember -Ctx $Ctx -Name 'CopilotPrompts'
        $answer.Grounded = Get-AuditLogCopilotCountMember -Ctx $Ctx -Name 'CopilotGroundedInteractions'
        $hostsProperty = $Ctx.PSObject.Properties['CopilotHosts']
        if ($null -ne $hostsProperty -and $hostsProperty.Value -is [string]) { $answer.Hosts = $hostsProperty.Value.Trim() }
        $sentence = "The audit log shows $($positive[0].Phrase)"
        if ($answer.DaysActive -is [int] -and $answer.DaysActive -gt 0) { $sentence += ' on ' + (Get-LoaCountPhrase -Count $answer.DaysActive -Singular 'day' -Plural 'days') }
        $sentence += ' ' + (Get-AuditLogUsePhrase -Families @('copilot') -Tenant $Tenant)
        if ($answer.Grounded -is [int] -and $answer.Grounded -gt 0) { $sentence += ", $($answer.Grounded) with accessed resources" }
        if ($answer.Prompts -is [int] -and $answer.Prompts -gt 0) { $sentence += ', ' + (Get-LoaCountPhrase -Count $answer.Prompts -Singular 'prompt' -Plural 'prompts') }
        $answer.Sentence = $sentence + '.'
        $answer.HostSentence = Get-AuditLogCopilotHostSentence -HostList $answer.Hosts
        return $answer
    }

    # 2. Unread: THE GUEST RULE (2026-10-25, Test-AuditLogGuestAccount: no zero is read for a guest), the family did not read, or the raw entry says
    # something the context does not show.
    if (Test-AuditLogGuestAccount -Ctx $Ctx) { return $answer }
    if (-not ((Get-AuditLogFamilyFlag -Tenant $Tenant -Family 'copilot' -Flag 'Loaded') -and (Get-AuditLogFamilyFlag -Tenant $Tenant -Family 'copilot' -Flag 'PipelineObserved'))) { return $answer }
    $profileEntry = $null
    $upnProperty = $Ctx.PSObject.Properties['UPN']
    if ($null -ne $upnProperty -and -not [string]::IsNullOrWhiteSpace([string]$upnProperty.Value)) {
        $profileEntry = Get-AuditLogDictionaryValue -Dictionary (Get-AuditLogDictionaryValue -Dictionary $Tenant -Key 'AuditLogProfile') -Key ([string]$upnProperty.Value)
    }
    $rawInteractions = Read-AuditLogEntryCount -Entry $profileEntry -Key 'CopilotInteractions'
    if ($rawInteractions.Unreadable -or ($null -ne $rawInteractions.Number -and $rawInteractions.Number -gt 0)) { return $answer }

    # 3. MeasuredZero, else 4. ObservedZero. The members are the stamped values.
    $stampedInteractions = $interactionsProperty.Value
    $isZeroMeasured = ($stampedInteractions -is [int] -and $stampedInteractions -eq 0)
    $answer.State = 'ObservedZero'
    if ($isZeroMeasured) { $answer.State = 'MeasuredZero' }
    $answer.Interactions = Get-AuditLogCopilotCountMember -Ctx $Ctx -Name 'CopilotInteractions'
    $answer.DaysActive = Get-AuditLogCopilotCountMember -Ctx $Ctx -Name 'CopilotDaysActive'
    $answer.Prompts = Get-AuditLogCopilotCountMember -Ctx $Ctx -Name 'CopilotPrompts'
    $answer.Grounded = Get-AuditLogCopilotCountMember -Ctx $Ctx -Name 'CopilotGroundedInteractions'
    return $answer
}

function Get-AuditLogCopilotHostCount {
    <#
    .SYNOPSIS
        How many Copilot interactions the audit log shows this account in ONE host (an app label such as Teams), or 0.
    .DESCRIPTION
        0 unless Get-AuditLogCopilotUse is Positive (strict D1: a confirmed copilot family on a loaded collection, with a positive interaction count). Then the stamped
        CopilotHosts list ("Teams 12; Word 3; Chat 40") is split on ';', each part is "<label> <count>" with the count the LAST whitespace-separated token (a label may
        hold spaces, such as "Copilot in Azure"), and the answer is the count of the part whose label equals the one asked for (ordinal, without regard to case, after Trim). A
        part whose count cannot be read counts 0 and a label that is absent counts 0. NEVER a substring match ("Team" is not "Teams", "Azure" is not "Copilot in Azure"),
        and never an inference from another label: the collector's "Chat" label stands for five surfaces and says nothing about Teams. A label listed twice (it never is
        by the collector) adds its counts. A blank label is 0, and a null context or tenant is 0, never an error.

        The parameter is -HostLabel, with the alias -Host: PowerShell's $Host is a constant and cannot be bound as a parameter name, and callers write -Host 'Teams'.
        Plan decision D2 (owner-approved 2026-10-24): a Positive Copilot use whose Teams count is above 0 is Teams activity for the zero-Teams gates of scenarios 090 and 091,
        its consumers. Only the exact label Teams counts; an interaction hosted in Word, Chat or Outlook changes nothing there.
    .PARAMETER HostLabel
        The host label to count, for example Teams (alias Host).
    .OUTPUTS
        int
    #>
    [OutputType([int])]
    param($Ctx, $Tenant, [Alias('Host')] [string]$HostLabel)
    $wantedLabel = ([string]$HostLabel).Trim()
    if ($wantedLabel.Length -eq 0) { return 0 }
    $use = Get-AuditLogCopilotUse -Ctx $Ctx -Tenant $Tenant
    if ($use.State -ne 'Positive') { return 0 }
    $total = 0
    foreach ($hostPart in @(ConvertFrom-AuditLogCopilotHostList -HostList $use.Hosts)) {
        if ([string]::Equals($hostPart.Label, $wantedLabel, [System.StringComparison]::OrdinalIgnoreCase)) { $total += $hostPart.Count }
    }
    return $total
}

function Get-AuditLogCopilotSummaryState {
    <#
    .SYNOPSIS
        The tenant-wide state of the Copilot audit evidence: Unread, Observed (with the reason) or Measured -- THE one state every summary surface follows.
    .DESCRIPTION
        Returns @{ State; Reason; Window }. The orchestrator reads it ONCE and passes it to both summary generators, so the executive summary rows, the .txt twins, the
        dashboard's fields and KPI and the Word report cannot disagree (owner decision D3, 2026-10-24: one state reader, three states, the reason named).
          Measured  Test-AuditLogAbsenceMeasurable -Family copilot is $true: all five conditions hold (ingestion on, the family read completely and observed, the operator's
                    coverage statement, the family confirmed), so an exact day count and a measured zero mean what they say.
          Observed  the family is Loaded, confirmed and PipelineObserved but the predicate is not true. Reason is 'period incomplete' when the family's Complete flag is not a
                    real $true (a positive is a lower bound), else 'coverage not confirmed' -- the conditions left: the operator's coverage statement, and the preflight's
                    confirmation that auditing is on (an unread preflight, as on a run without Exchange Online, is a log whose coverage nobody confirmed either; the
                    vocabulary has two reasons).
          Unread    everything else, an UNCONFIRMED family included (strict D1: a family nobody has confirmed adds nothing audit-driven anywhere), with Reason ''.
        The checks run IN THIS ORDER and every doubt reads Unread: (1) Test-AuditLogCopilotEligible -- the collection loaded, its profile a table and the copilot family confirmed
        (strict D1; a hand-built tenant whose family flags all read true on a collection that is not loaded is Unread); (2) the copilot block is Loaded and PipelineObserved -- a block
        nothing was read from, or one that returned no record, has no state; this comes BEFORE the Measured decision because the absence predicate reads Complete and PipelineObserved but
        not Loaded, and Get-AuditLogCopilotUse checks the two flags in the same order for a seat with no positive, so on such a seat the two readers never disagree (a block with
        Loaded false and every other flag true is Unread in both; a seat with a positive count reads Positive in Get-AuditLogCopilotUse before any flag is asked, which the
        collector cannot pair with an unloaded or unobserved block, since a returned copilot record sets both flags); (3) Measured when the predicate holds; (4) Observed otherwise. Window is the copilot family's plain window phrase (Get-AuditLogWindowPhrase: "in the
        last 90 days", "in the 63 of the last 90 days the audit log covered"), and '' when the state is Unread. A null or foreign tenant is Unread, never an error.
    .PARAMETER Tenant
        The TenantContext.
    .OUTPUTS
        hashtable
    #>
    [OutputType([hashtable])]
    param($Tenant)
    $answer = @{ State = 'Unread'; Reason = ''; Window = '' }
    if (-not (Test-AuditLogCopilotEligible -Tenant $Tenant)) { return $answer }
    # The block must have been read, and have returned a record, before ANY state but Unread: this check comes BEFORE the Measured decision, because the absence predicate does not read the
    # Loaded flag, and it is the order Get-AuditLogCopilotUse checks them in for a seat with no positive (on such a seat the two readers never disagree).
    if (-not ((Get-AuditLogFamilyFlag -Tenant $Tenant -Family 'copilot' -Flag 'Loaded') -and (Get-AuditLogFamilyFlag -Tenant $Tenant -Family 'copilot' -Flag 'PipelineObserved'))) { return $answer }
    if (Test-AuditLogAbsenceMeasurable -Family 'copilot' -Tenant $Tenant) {
        $answer.State = 'Measured'
        $answer.Window = Get-AuditLogWindowPhrase -Family 'copilot' -Tenant $Tenant
        return $answer
    }
    $answer.State = 'Observed'
    $answer.Reason = 'coverage not confirmed'
    if (-not (Get-AuditLogFamilyFlag -Tenant $Tenant -Family 'copilot' -Flag 'Complete')) { $answer.Reason = 'period incomplete' }
    $answer.Window = Get-AuditLogWindowPhrase -Family 'copilot' -Tenant $Tenant
    return $answer
}

function Test-AuditLogAgentAuthoringBlocksF1 {
    <#
    .SYNOPSIS
        Does a CONFIRMED agent authoring event keep this seat off Microsoft 365 F1 -- the saving 080, 081 and 265 would book -- because the source licence's Copilot Studio for
        Teams plan is still live for the account? (owner decision D1, 2026-10-24)
    .DESCRIPTION
        TWO decisions in order, each with its OWN direction of doubt (plan finding Q2):
          1. Is there an eligible, confirmed authoring positive -- Get-AuditLogUseItem -Metrics PpAgentAuthoringEvents is not empty? If not, $false: STRICT D1, missing or
             unconfirmed evidence never creates a block. A null context or tenant, a blank, 0 or unreadable count, an unloaded collection, a profile that is no table and an
             unconfirmed copilot family are all this case. Agent INTERACTIONS, Copilot interactions and interactions with Microsoft first-party agents are chat, not
             authoring (owner 2026-10-23; ID-8, 2026-10-24): they never block.
          2. With that positive established, is the source licence's Power Virtual Agents for Office 365 plan EXPLICITLY switched off for this account? Only then, $false (the
             block is released). No off map for the account, no entry for the source licence, a blank source and an off entry on ANOTHER held licence all keep the block,
             $true: an unknown must never be what lets a saving through. The entry is the source's own (Get-LoaUserLicenseOffEntry: part number -> that licence's switched-off
             plan names; the source compared zero-width-stripped, trimmed, ordinally and without regard to case) and the plan is any member starting POWER_VIRTUAL_AGENTS_O365.
        Why: Copilot Studio for Teams IS the service plan Power Virtual Agents for Office 365, and Learn's licensing service plan reference (read 2026-10-23 and
        2026-10-24) lists it on Office 365 E1 (POWER_VIRTUAL_AGENTS_O365_P1), on Office 365 E3, Microsoft 365 E3 and Business Standard (_P2) and on every F3 edition (_F1,
        the EEA no-Teams spellings included); for Business Basic only the "no Teams" and "EEA (no Teams)" rows list _P1, while the O365_BUSINESS_ESSENTIALS row lists 14
        plans without it (a row visibly shorter than its siblings), and the block stands there by rule 2 like any other unknown. The enterprise-to-frontline comparison
        lists none on Microsoft 365 F1. The catalogue has no token for the plan, so the fact lives HERE. An authoring
        record cannot show which licence carried the plan, and Learn says existing Dataverse for Teams environments run until the upgrade deadline of 2027-10-30 (only new
        ones stop on 2026-11-15), so the saving is withheld, not booked on a guess. The release is a statement about the CURRENT entitlement only: the source does not
        provide the right today, so the downgrade does not newly remove it. The off map is a snapshot of the current assignment and says nothing about which licence a past
        event used. D1b is FILED, not decided: whether a co-held Microsoft 365 Copilot or standalone Copilot Studio licence should release the block; no co-held-licence
        exception exists until its capability is established.
        Consumers: the F1 gates of 080 and 081, which fall back to F3 as they do on a launch, and of 265, which books 0 at Review in the comparison voice.
    .PARAMETER Ctx
        The account's [UserContext].
    .PARAMETER Tenant
        The TenantContext (the audit-log keys and UserLicenseOffTokensMap).
    .PARAMETER SourceSku
        The held part number the F1 move would replace (zero-width characters and surrounding spaces are ignored).
    .OUTPUTS
        bool
    #>
    [OutputType([bool])]
    param($Ctx, $Tenant, [string]$SourceSku)
    # 1. No eligible, confirmed authoring positive: no block (strict D1). The use item is '' for everything that is not one.
    if ($null -eq $Ctx -or $Tenant -isnot [hashtable]) { return $false }
    $authoringItem = Get-AuditLogUseItem -Ctx $Ctx -Tenant $Tenant -Metrics @('PpAgentAuthoringEvents')
    if ([string]::IsNullOrWhiteSpace($authoringItem)) { return $false }
    # 2. The positive stands: only an EXPLICIT off entry for the source releases the block.
    $zeroWidth = @([string][char]0x200B, [string][char]0xFEFF)
    $wantedSource = ([string]$SourceSku).Replace($zeroWidth[0], '').Replace($zeroWidth[1], '').Trim()
    if ($wantedSource.Length -eq 0) { return $true }
    $offEntry = Get-LoaUserLicenseOffEntry -Ctx $Ctx -Tenant $Tenant
    if ($null -eq $offEntry) { return $true }
    foreach ($heldSku in @($offEntry.Keys)) {
        # Ordinal and without regard to case, on the STRIPPED text: PowerShell's own -eq and -ne ignore zero-width characters (measured: they read "DESKLESSPACK" and
        # "DESKLESSPACK" + U+200B as equal, -ceq included), so the stripping above would never decide anything through them.
        $heldClean = ([string]$heldSku).Replace($zeroWidth[0], '').Replace($zeroWidth[1], '').Trim()
        if (-not [string]::Equals($heldClean, $wantedSource, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
        foreach ($offPlan in @($offEntry[$heldSku])) {
            if ([string]$offPlan -match '^POWER_VIRTUAL_AGENTS_O365') { return $false }
        }
    }
    return $true
}

function Get-AuditLogF1RightsItem {
    <#
    .SYNOPSIS
        The audit-log evidence phrase for the rights a move to Microsoft 365 F1 takes away -- Power Apps launches, flow authoring events and agent AUTHORING events, and nothing
        else -- or '' when there is none. (PR 3, fix round 2026-10-24)
    .DESCRIPTION
        A move to F1 removes Power Apps and Power Automate for Microsoft 365 and Copilot Studio for Teams (the service plan Power Virtual Agents for Office 365). A card that says WHY it
        books nothing must therefore name only the activity that rests on those rights: a Power Apps launch (PpAppLaunches), a flow authoring event (PpFlowAuthoringEvents) and an agent
        AUTHORING event (PpAgentAuthoringEvents). Agent interactions, Copilot interactions and interactions with Microsoft first-party agents are chat, and chat never blocks F1 (owner
        decisions 2026-10-23 and ID-8, 2026-10-24): they are not a reason, so they are never named here, even when the account has them and their family is confirmed. -Families copilot
        would name them, because the copilot family holds four of the six metrics (agent interactions, agent authoring events, Copilot interactions and Microsoft first-party agent
        interactions); that is why this reader asks Get-AuditLogUseItem for the metrics by name.
        Without -AuthoringOnly: the three metrics above. With it: PpAgentAuthoringEvents alone, the one metric Test-AuditLogAgentAuthoringBlocksF1 decides on, for the card of an account whose
        only reason is authoring. Everything else is Get-AuditLogUseItem's own: the eligibility rule runs first (a family nobody confirmed, a blank, 0 or unreadable count, an unloaded
        collection and a profile that is no table all give ''), the scope can only take evidence away, and the window phrase is worded over the families that remain. A null context or a
        tenant that is no table gives '' too, never a throw: this runs inside scenario Evaluate blocks. EXPORTED because scenario 265 calls it from its Evaluate block; the scenario pin
        (tests/AuditLogKeepSignals.Tests.ps1) bans a scenario from naming a metric, so the two metric lists live HERE, once.
    .PARAMETER Ctx
        The account's [UserContext].
    .PARAMETER Tenant
        The TenantContext (the audit-log keys).
    .PARAMETER AuthoringOnly
        Only the agent authoring metric.
    .OUTPUTS
        string
    #>
    [OutputType([string])]
    param($Ctx, $Tenant, [switch]$AuthoringOnly)
    if ($null -eq $Ctx -or $Tenant -isnot [hashtable]) { return '' }
    $metrics = if ($AuthoringOnly) { @('PpAgentAuthoringEvents') } else { @('PpAppLaunches', 'PpFlowAuthoringEvents', 'PpAgentAuthoringEvents') }
    return [string](Get-AuditLogUseItem -Ctx $Ctx -Tenant $Tenant -Metrics $metrics)
}

function Test-AuditLogFirstPartyAgentUse {
    <#
    .SYNOPSIS
        Does the confirmed audit log show this account interacting with Microsoft first-party agents -- an eligible, positive MicrosoftAgentInteractions count? (the Copilot identity fix,
        owner decisions ID-8 and DB, 2026-10-24)
    .DESCRIPTION
        $true only when Get-AuditLogUseItem, scoped to the one metric MicrosoftAgentInteractions, names it: the shared eligibility rule (Get-AuditLogEligiblePositives) let the count through,
        which means a loaded collection, a profile that is a table, the copilot family CONFIRMED (strict D1) and a context value that is a positive whole number. A zero, a blank, an
        unreadable count, an unconfirmed family, an unloaded collection, a profile that is no table, a null context and a tenant that is no table are all $false, never an error: this runs inside
        scenario Evaluate blocks, where a throw is swallowed as a skipped scenario. The answer is always a real [bool].
        EXPORTED because scenario 100 calls it from its COPILOT_WATCHLIST arm: when it is $true the card appends the owner's caveat sentence ("The interactions with Microsoft first-party agents
        show activity, but do not establish use of the paid Microsoft 365 Copilot license.") after the evidence sentence. The scenario pin (tests/AuditLogKeepSignals.Tests.ps1) bans a scenario from
        naming a metric, so the metric's name lives HERE, once, as Get-AuditLogF1RightsItem's metric lists do. It decides one sentence of one Savings-0 card and nothing else: an interaction with
        a first-party agent is workload activity, never Copilot use (Test-AuditLogCopilotPromptVerified and Get-AuditLogCopilotUse do not read it) and never evidence that the paid seat was consumed.
    .PARAMETER Ctx
        The account's [UserContext].
    .PARAMETER Tenant
        The TenantContext (the audit-log keys).
    .OUTPUTS
        bool
    #>
    [OutputType([bool])]
    param($Ctx, $Tenant)
    if ($null -eq $Ctx -or $Tenant -isnot [hashtable]) { return $false }
    return (-not [string]::IsNullOrWhiteSpace([string](Get-AuditLogUseItem -Ctx $Ctx -Tenant $Tenant -Metrics @('MicrosoftAgentInteractions'))))
}

#endregion

function Get-AutomationOverrideNote {
    <#
    .SYNOPSIS
        The sentence(s) a non-automation card carries when the NI sign-in log read as
        automation but the account also shows direct human evidence -- '' otherwise.
    .DESCRIPTION
        Extracted from 030-NeverSignedIn.ps1's $automationOverrideNote (B5) so 040-Dormant's
        STALE_SIGNIN card can carry the same wording without a hand-mirrored copy. The Teams
        sentence is that file's pre-existing text, byte for byte; the Power BI sentence is
        new. Renders ONLY on an 'Automation' verdict with at least one human signal -- the
        case where the card must say why the reading the evidence supports elsewhere is not
        asserted here. Leads with the verdict's own evidence sentence (NiEvidence), then the
        contradiction; every sentence is capitalised and period-terminated for the bullet
        splitter. A Power BI flag passed true against a context that carries no measured
        signal is dropped rather than rendered: the card must never name a view it cannot
        count.
    #>
    param($Ctx, [hashtable]$Tenant, [bool]$HasHumanTeamsSignal = $false, [bool]$HasHumanPbiSignal = $false)
    if ($null -eq $Ctx) { return '' }
    if ([string]$Ctx.NiSignatureVerdict -ne 'Automation') { return '' }
    $pbiPhrase = if ($HasHumanPbiSignal) { Get-HumanPbiSignalPhrase -Ctx $Ctx -Tenant $Tenant } else { '' }
    $pbiLive = -not [string]::IsNullOrWhiteSpace($pbiPhrase)
    if (-not $HasHumanTeamsSignal -and -not $pbiLive) { return '' }
    $evidence = "$($Ctx.NiEvidence)".TrimStart()
    $lead = if ([string]::IsNullOrWhiteSpace($evidence)) { '' } else { " $evidence" }
    if ($HasHumanTeamsSignal) {
        $note = "$lead However, this account also shows real Teams calls, private chats, or organized meetings during the workload reporting period -- a signal an automation or service account would not produce -- so the automation pattern is treated as inconclusive here rather than confirmed."
        if ($pbiLive) { $note += " The Power BI activity log also records $pbiPhrase." }
        return $note
    }
    return "$lead However, the Power BI activity log records $pbiPhrase -- a person opening or building reports, which an automation or service account would not do -- so the automation pattern is treated as inconclusive here rather than confirmed."
}

function Test-IdentityOnlyLicenseStack {
    <#
    .SYNOPSIS
        True when the user's PAID SKUs are all identity-class (Entra ID P1/P2, Entra ID
        Governance, Entra Suite and its Step-Up add-on for P2, EMS/EMS E5, Identity Threat
        Protection) -- licenses that
        grant NO Exchange/Teams/OneDrive/SharePoint workload, so zero workload activity is
        the EXPECTED state, not a waste signal.
    .DESCRIPTION
        Single source of truth for the identity-class SKU list, extracted from
        050-NoActivity.ps1's identity-only suppression guard (PR C, Task C10, 2026-07-24,
        item 29 -- "when a user only has an entra-id p1 we do not have to state the obvious
        like: emails sent = 0, teams 0 -- because that license does not carry those
        services"). Also consumed by 030-NeverSignedIn.ps1 and 040-Dormant.ps1 to swap
        their "0 sent, 0 received, Teams 0, ..." evidence sentence for one naming the held
        license instead of restating meaningless zeros -- money/Savings/Tier/Confidence are
        untouched there; 030/040 still reclaim an unused identity license on the sign-in/
        dormancy basis, per 050's own documented split.
        Requires at least one PAID identity SKU: an all-free or empty SkuList returns
        false (there is no paid identity license to name). 050's own guard separately
        covers the all-free/no-paid-SKU case via its own free-only fallback check -- this
        helper deliberately does not, so callers must not assume false here means "safe to
        proceed" without their own free-only handling if that matters to them.

        TWO READINGS OF "FREE", chosen by whether the caller hands over its catalogue.
        OWNER RULING (2026-10-09): "In LOA reporting and partner incentive claims, an unpriced
        trial must be counted as $0 / free, and it cannot be used to justify paid license
        claims." So with -SkuData a held SKU is free when Test-SkuRecognisedFree says so (an
        explicit 0.00 price row, a trial or free sign-up part number, a product name that says
        Trial, Free or Viral): an identity license beside the Teams Commercial trial
        (TEAMS_COMMERCIAL_TRIAL) is identity-only, as it is beside Power Automate Free.
        030, 040, 050 and 280 pass their tenant catalogue, so every one of them reads the
        trial the way 010, 125 and Get-PaidSkuStack do. Without -SkuData (a caller with no
        catalogue at hand, and this helper's own older tests) the filter is the raw
        -FreeSkuSet membership, unchanged: a SKU with no price row is then PAID, a trial
        included.
    .PARAMETER SkuList
        The user's held SKU partnumbers (ctx.SkuList).
    .PARAMETER FreeSkuSet
        Tenant-wide set of zero-priced SKU partnumbers (tenant.SkuData.FreeSkuSet). A free
        SKU is excluded from the paid-SKU test either way. $null-tolerant -- treated as an
        empty set when not supplied. With -SkuData it is the run's own set that
        Test-SkuRecognisedFree reads in place of the catalogue's (when $null, the catalogue's).
    .PARAMETER SkuData
        Optional catalogue (tenant.SkuData). When it is a dictionary, "free" is
        Test-SkuRecognisedFree against it (the load gate included: a catalogue with no
        MonthlyPrices recognises nothing as free, FreeSkuSet or not). Untyped and $null-tolerant
        because Helpers.psm1 carries no class import; anything that is not a dictionary reads as
        not supplied.
    .OUTPUTS
        bool
    #>
    param([string[]]$SkuList, [System.Collections.Generic.HashSet[string]]$FreeSkuSet, [AllowNull()] $SkuData)
    # BF-111: ENTRA_ID_GOVERNANCE_P2 belongs on this list and was missing from it. It is a
    # real, independently-held identity SKU (060-AdminReview.ps1 already classes it with
    # AAD_PREMIUM_P2 / ENTRA_SUITE / ENTRA_ID_GOVERNANCE as identity/PIM-class, and
    # 200-EntraP2Downgrade treats it as a P2-prerequisite holder), and like every other
    # entry here it grants no Exchange/Teams/OneDrive/SharePoint workload -- so a seat
    # holding only Governance P2 has zero workload activity as its EXPECTED state, not as a
    # waste signal. Omitting it let 030/040/050/280's suppression gates read that seat as
    # unused and offer a FALSE reclaim. Added as a literal rather than via an alias hop:
    # every other member here is a literal too, the map is not consulted by this helper's
    # four consumers, and a hop would widen four gates at once on unexamined spellings.
    #
    # BF-111 (cubic r1) completes the SPELLING class for the two Entra products BF-111 and
    # its predecessor put on this list. An alias hop was re-examined and is provably not the
    # answer here: planCapabilityAliases carries ZERO entries for any Governance or Entra
    # Suite spelling, so canonicalising first would move none of these five. They are added
    # as literals for the same reason the rest are.
    #   Governance:  ENTRA_ID_GOVERNANCE_FLW, ENTRA_ID_GOVERNANCE_P2_FLW,
    #                Microsoft_Entra_ID_Governance
    #   Entra Suite: ENTRA_SUITE_FLW, Microsoft_Entra_Suite
    # Every one is a live gap, not a theoretical one: $paid above excludes only SKUs in
    # FreeSkuSet, and SkuInventory.psm1:135-138 builds that set exclusively from pricing rows
    # whose value is 0 -- a SKU with NO pricing row is never in it. So the four unpriced
    # spellings count as PAID and break the all-paid-are-identity test just as loudly as the
    # two priced ones (Microsoft_Entra_ID_Governance 6.10, Microsoft_Entra_Suite 10.40).
    # 2026-10-11: Microsoft_Entra_Suite_Step_Up_for_Microsoft_Entra_ID_P2 joins the list. Its price
    # row was a 0.00 placeholder (BF-034), so it sat in FreeSkuSet and never reached this test;
    # it is priced 7.80 now, so it is a PAID identity licence that grants no Exchange/Teams/
    # OneDrive/SharePoint workload. Without it a P2 + Step-Up seat reads as holding a paid
    # workload licence and takes 030/040/050's removal cards on zero workload activity. The
    # Step-Up also REQUIRES Entra ID P2, so 200-EntraP2Downgrade keeps that P2 (same guard as
    # Governance P2); this list only decides what counts as expected inactivity.
    # Deliberately NOT added, with the reason measured rather than assumed:
    #   - Microsoft_Entra_ID_Governance_P2 -- no such partnumber exists in M365SkuData.json
    #     (friendly names, suiteIncludes or planCapabilities). The SKU-naming rule is that
    #     Learn/the catalogue is the only source, so an invented spelling stays out.
    #   - The sovereign/EDU variants of the OTHER products here (AAD_PREMIUM_FACULTY,
    #     AAD_PREMIUM_USGOV_GCCHIGH, EMS_GOV, EMS_EDU_FACULTY, EMSPREMIUM_GOV,
    #     EMSPREMIUM_USGOV_GCCHIGH) and AAD_BASIC are the same shape of gap and are real,
    #     but they are a different product family from the finding under review and widening
    #     a SUPPRESSION gate deletes findings when wrong -- they get their own decision.
    $identitySkus = [System.Collections.Generic.HashSet[string]]::new(
        [string[]]@('AAD_PREMIUM','AAD_PREMIUM_P2',
                    'ENTRA_ID_GOVERNANCE','ENTRA_ID_GOVERNANCE_FLW',
                    'ENTRA_ID_GOVERNANCE_P2','ENTRA_ID_GOVERNANCE_P2_FLW',
                    'Microsoft_Entra_ID_Governance',
                    'ENTRA_SUITE','ENTRA_SUITE_FLW','Microsoft_Entra_Suite',
                    'Microsoft_Entra_Suite_Step_Up_for_Microsoft_Entra_ID_P2',
                    'EMS','EMSPREMIUM','IDENTITY_THREAT_PROTECTION','IDENTITY_THREAT_PROTECTION_FOR_EMS_E5'),
        [StringComparer]::OrdinalIgnoreCase)
    # Deliberately a STATEMENT-form if/else, not `$free = if (...) {...} else {...}` --
    # verified during Task C10 that an if/else used as a TAIL EXPRESSION pipeline-enumerates
    # whichever branch returns the HashSet value: an EMPTY HashSet enumerates to nothing and
    # collapses the assignment to $null (reproduced directly -- an empty
    # [HashSet[string]]::new(...) returned from a tail-expression branch assigns $null every
    # time), and a non-empty one silently degrades into a plain Object[] instead of staying a
    # HashSet. A plain if/else statement assigning inside each branch avoids the pipeline
    # capture entirely. HashSet fallback via New-Object, not [Type]::new(), for the same
    # by-design, version-independent tail-expression quirk 100-CopilotAdoption.ps1's
    # CopilotQualifyingSkus fallback avoids.
    if ($null -ne $FreeSkuSet) {
        $free = $FreeSkuSet
    } else {
        $free = New-Object -TypeName 'System.Collections.Generic.HashSet[string]' -ArgumentList ([StringComparer]::OrdinalIgnoreCase)
    }
    # The two readings of "free" (see .DESCRIPTION). With a catalogue the filter is the ONE
    # predicate every other "is this free" reader uses, so an unpriced trial leaves the paid
    # stack here as it does in 010, 125 and Get-PaidSkuStack. $free above is still built first and
    # still serves the other reading, byte for byte the filter this helper always had.
    if ($SkuData -is [System.Collections.IDictionary]) {
        $paid = @($SkuList | Where-Object { $_ -and -not (Test-SkuRecognisedFree -Sku $_ -SkuData $SkuData -FreeSkuSet $FreeSkuSet) })
    } else {
        $paid = @($SkuList | Where-Object { $_ -and -not $free.Contains($_) })
    }
    $paidIdentity = @($paid | Where-Object { $identitySkus.Contains($_) })
    return ($paid.Count -gt 0 -and $paidIdentity.Count -eq $paid.Count)
}

# -- Copilot use (audit finding 31) ------------------------------------------------------------------------------------------
$script:LoaCopilotLongestPeriodDays = 180   # the longest period the usage report offers
$script:LoaCopilotDateFormats = [string[]]@('yyyy-MM-dd', "yyyy-MM-dd'T'HH:mm:ssK", "yyyy-MM-dd'T'HH:mm:ss.FFFFFFFK")
# Report-column order is the contract (OutputWriter joins the plain list verbatim into the 'Copilot Active Apps' CSV column,
# which the heatmap regex-parses).
$script:LoaCopilotAppColumns = @(
    @{ App = 'Teams';      Column = 'Microsoft Teams Copilot Last Activity Date' }
    @{ App = 'Word';       Column = 'Word Copilot Last Activity Date' }
    @{ App = 'Excel';      Column = 'Excel Copilot Last Activity Date' }
    @{ App = 'PowerPoint'; Column = 'PowerPoint Copilot Last Activity Date' }
    @{ App = 'Outlook';    Column = 'Outlook Copilot Last Activity Date' }
    @{ App = 'OneNote';    Column = 'OneNote Copilot Last Activity Date' }
    @{ App = 'Loop';       Column = 'Loop Copilot Last Activity Date' }
    @{ App = 'Chat';       Column = 'Copilot Chat Last Activity Date' }
)

function Get-LoaCopilotWindow {
    # The days one Copilot usage report row covers, from its own refresh date (the last day) and period. $null = cannot be read.
    param($Usage)
    $last = ConvertTo-LoaCopilotDate -Value $Usage.'Report Refresh Date'
    $days = 0
    if ($null -eq $last -or -not [int]::TryParse("$($Usage.'Report Period')".Trim(), [System.Globalization.NumberStyles]::None, [cultureinfo]::InvariantCulture, [ref]$days)) { return $null }
    if ($days -lt 1 -or $days -gt $script:LoaCopilotLongestPeriodDays) { return $null }
    return @{ First = $last.AddDays(1 - $days); Last = $last; Days = $days }
}

function ConvertTo-LoaCopilotDate {
    # An ISO date as a UTC day, or $null: 03/04/2026 does not say which number is the month.
    param($Value)
    if ($Value -is [datetime]) { return $(if ($Value.Kind -eq [System.DateTimeKind]::Local) { $Value.ToUniversalTime().Date } else { $Value.Date }) }
    $parsed = [datetime]::MinValue
    if ([datetime]::TryParseExact("$Value".Trim(), $script:LoaCopilotDateFormats, [cultureinfo]::InvariantCulture,
            ([System.Globalization.DateTimeStyles]::AssumeUniversal -bor [System.Globalization.DateTimeStyles]::AdjustToUniversal), [ref]$parsed)) { return $parsed.Date }
    return $null
}

function Get-LoaCopilotDatePlace {
    # Where a date cell lies: 'Blank', 'In' the report period, 'Before' it, or 'Unplaced' (unreadable, after the refresh, or no window).
    param($Value, $Window)
    if ([string]::IsNullOrWhiteSpace("$Value")) { return 'Blank' }
    $day = ConvertTo-LoaCopilotDate -Value $Value
    if ($null -eq $day -or $null -eq $Window -or $day -gt $Window.Last) { return 'Unplaced' }
    if ($day -lt $Window.First) { return 'Before' }
    return 'In'
}

function Get-LoaCopilotUse {
    <#
    .SYNOPSIS
        What one user's Copilot usage report row says about recent use (audit finding 31). The one reader of that question.
    .DESCRIPTION
        Every column whose name ends in 'Last Activity Date' or starts with 'Prompts submitted' or 'Active Usage Days' is read, so a
        column this tool has never seen counts as use and is never silence. A date counts inside the row's own report period
        (Get-LoaCopilotWindow); the counts are for that period by definition. State, strongest first:
        - Qualifying: an app date (Teams, Word, Excel, PowerPoint, Outlook, OneNote, Loop), or a work Chat date or prompt. It keeps
                      the license. It is no proof of a paid feature: the Teams and Outlook dates include web Chat used there.
        - Other:      any other use: web Chat, Edge, the Microsoft 365 app, the shared Chat column, the aggregate date, the counts.
        - Uncertain:  a filled date or count that cannot be read or placed. It protects the license and is no confirmed use.
        - None:       a row without any of these. LastOldDate is the latest date before the period, if there is one.
        - NoRow:      the report holds no row for the user ($null).
        InUse is true for the first three: it protects. Confirmed is true for the first two: only then may a card say Copilot was used.
        Detail lists the confirmed use ('Word, work Chat'). TeamsNotIdle is true for a Teams date in the period or one that cannot be
        placed: a card that takes Teams away asks it. Sentence is '' for None without an old date.
        Apps names every app or surface with use in the period, Unreadable every date or count that could not be read or placed: one
        readable app never hides an unreadable one. Unnamed is true where use is recorded and nothing in the row says in which app.
        The live service and Microsoft's documentation spell three columns differently (2026-12-16); both are read.
    #>
    param($Usage)
    $use = [pscustomobject]@{ State = 'None'; InUse = $false; Confirmed = $false; TeamsNotIdle = $false; Detail = ''; LastOldDate = $null; Sentence = ''
        Apps = [string[]]@(); Unreadable = [string[]]@(); Unnamed = $false }
    if (-not $Usage) {
        $use.State = 'NoRow'; $use.Sentence = 'The Copilot usage report has no row for this account.'
        return $use
    }
    $window = Get-LoaCopilotWindow -Usage $Usage
    $qualifying = [System.Collections.Generic.List[string]]::new(); $other = [System.Collections.Generic.List[string]]::new(); $counts = [System.Collections.Generic.List[string]]::new()
    $aggregate = $false; $uncertain = $false; $unreadable = [System.Collections.Generic.List[string]]::new()
    $cells = if ($Usage -is [System.Collections.IDictionary]) { ([pscustomobject]$Usage).PSObject.Properties } else { $Usage.PSObject.Properties }
    foreach ($property in $cells) {
        $name = $property.Name -replace '_\d+$'   # the collector numbers a column name that comes twice
        $isDate = $name -match 'Last Activity Date$'
        if ($isDate) {
            $place = Get-LoaCopilotDatePlace -Value $property.Value -Window $window
            if ($name -match '^Microsoft Teams ' -and $place -in 'In', 'Unplaced') { $use.TeamsNotIdle = $true }
            if ($place -eq 'Unplaced') { $uncertain = $true; $unreadable.Add((Get-LoaCopilotCellName -Column $name)) }
            elseif ($place -eq 'Before') {
                $day = ConvertTo-LoaCopilotDate -Value $property.Value
                if ($null -eq $use.LastOldDate -or $day -gt $use.LastOldDate) { $use.LastOldDate = $day }
            }
            if ($place -ne 'In') { continue }
        } elseif ($name -match '^(Prompts submitted|Active Usage Days)') {
            if ([string]::IsNullOrWhiteSpace("$($property.Value)")) { continue }
            $count = 0L
            if (-not [long]::TryParse("$($property.Value)".Trim(), [System.Globalization.NumberStyles]::None, [cultureinfo]::InvariantCulture, [ref]$count)) { $uncertain = $true; $unreadable.Add((Get-LoaCopilotCellName -Column $name)); continue }
            if ($count -eq 0) { continue }
        } else { continue }

        $app = if ($isDate) { @($script:LoaCopilotAppColumns | Where-Object { $_.Column -eq $name -and $_.App -ne 'Chat' })[0] }
        if ($app) { $qualifying.Add($app.App) }
        elseif ($name -match 'Chat \(?work\)?') { $qualifying.Add('work Chat') }
        elseif ($name -match 'Chat \(?web\)?') { $other.Add('web Chat') }
        elseif ($name -match '^Microsoft 365 (App|Copilot) ') { $other.Add('the Microsoft 365 app') }
        elseif ($name -eq 'Last Activity Date') { $aggregate = $true }
        elseif ($isDate) { $other.Add(($name -replace '^Copilot (?=Chat)|( Copilot)? Last Activity Date$')) }
        elseif ($name -match '^Active') { $counts.Add((Get-LoaCountPhrase -Count $count -Singular 'active day')) }
        elseif ($name -match 'all apps$') { $counts.Add((Get-LoaCountPhrase -Count $count -Singular 'prompt')) }
        else { $other.Add("$($name -replace '^Prompts submitted (for )?')") }
    }
    $period = if ($window) { "$($window.Days)-day report period" } else { 'report period' }
    if ($qualifying.Count -gt 0) {
        $use.State = 'Qualifying'
        $use.Detail = @($qualifying | Select-Object -Unique) -join ', '
    } elseif ($other.Count -gt 0 -or $counts.Count -gt 0 -or $aggregate) {
        $use.State = 'Other'
        $parts = @($other | Select-Object -Unique) + @($counts)
        if ($parts.Count -eq 0) { $parts = @('an activity date with no app named') }
        $use.Detail = $parts -join ', '
    } elseif ($uncertain) {
        $use.State = 'Uncertain'
        $use.Sentence = 'The Copilot usage report holds an activity date or count for this account that could not be placed in its report period, so recent Copilot use is uncertain.'
    } elseif ($null -ne $use.LastOldDate) {
        $use.Sentence = "The last recorded Copilot activity was on $($use.LastOldDate.ToString('dd/MM/yyyy', [cultureinfo]::InvariantCulture)), before the $period."
    }
    $use.Confirmed = $use.State -in 'Qualifying', 'Other'
    if ($use.Confirmed) { $use.Sentence = "Copilot use is recorded in the ${period}: $($use.Detail)." }
    $use.InUse = $use.State -in 'Qualifying', 'Other', 'Uncertain'
    $use.Apps = [string[]]@(@($qualifying) + @($other) | Select-Object -Unique)
    $use.Unreadable = [string[]]@($unreadable | Select-Object -Unique)
    $use.Unnamed = $use.Apps.Count -eq 0 -and ($aggregate -or $counts.Count -gt 0)
    return $use
}

function Get-LoaCopilotCellName {
    # The app a date or count column of the Copilot usage report speaks of, for a cell that could not be read.
    param([string]$Column)
    $app = @($script:LoaCopilotAppColumns | Where-Object { $_.Column -eq $Column })[0]
    if ($app) { return $app.App }
    if ($Column -match 'Chat \(?work\)?') { return 'work Chat' }
    if ($Column -match 'Chat \(?web\)?') { return 'web Chat' }
    if ($Column -match '^Microsoft 365 (App|Copilot) ') { return 'the Microsoft 365 app' }
    if ($Column -eq 'Last Activity Date' -or $Column -match 'all apps$') { return 'the total' }
    return ($Column -replace '( Copilot)? Last Activity Date$|^Prompts submitted (for )?')
}

# -- Copilot use and a smaller plan (audit finding 31, owner decision 2026-12-16) --------------------------------------------
# One evidence text per account: the 'Copilot Plan Evidence' column. The cards and the right-sizing view read the same parts.
$script:LoaCopilotEvidenceUsed = 'Recent use: '
$script:LoaCopilotEvidenceUnreadable = 'Not readable: '
$script:LoaCopilotEvidenceUnnamed = 'app not named'
$script:LoaCopilotEvidenceAudit = 'Verified prompt in the audit log'
$script:LoaCopilotDesktopApps = 'Word', 'Excel', 'PowerPoint', 'OneNote', 'Outlook'   # what a plan without desktop apps takes away

function Get-LoaCopilotPlanEvidence {
    <#
    .SYNOPSIS
        The 'Copilot Plan Evidence' CSV cell of one account: which apps show recent Copilot use and what could not be read.
    .DESCRIPTION
        Parts, joined with '; ': 'Recent use: Word, Teams' (or 'Recent use: app not named'), 'Not readable: Excel' and 'Verified
        prompt in the audit log'. Without any of them: 'No recent use' (a report row without use in the period), 'No report row', or
        '' where the report was not collected. No identity and no prompt content. ConvertFrom-LoaCopilotPlanEvidence reads it back.
    #>
    param([Parameter(Mandatory)] $Ctx, [AllowNull()] $Tenant)
    $use = Get-LoaCopilotUse -Usage $Ctx.CopilotUsage
    $parts = [System.Collections.Generic.List[string]]::new()
    if ($use.Apps.Count -gt 0) { $parts.Add("$($script:LoaCopilotEvidenceUsed)$($use.Apps -join ', ')") }
    elseif ($use.Unnamed) { $parts.Add("$($script:LoaCopilotEvidenceUsed)$($script:LoaCopilotEvidenceUnnamed)") }
    if ($use.Unreadable.Count -gt 0) { $parts.Add("$($script:LoaCopilotEvidenceUnreadable)$($use.Unreadable -join ', ')") }
    if (Test-AuditLogCopilotPromptVerified -Ctx $Ctx -Tenant $Tenant) { $parts.Add($script:LoaCopilotEvidenceAudit) }
    if ($parts.Count -gt 0) { return $parts -join '; ' }
    if ($use.State -eq 'None') { return 'No recent use' }
    $collected = $Tenant -is [System.Collections.IDictionary] -and @($Tenant['AvailableData']) -contains 'CopilotData'
    return $(if ($collected) { 'No report row' } else { '' })
}

function ConvertFrom-LoaCopilotPlanEvidence {
    # The parts of a 'Copilot Plan Evidence' cell. Text in no known form is use that cannot be placed: it protects.
    param([AllowNull()][AllowEmptyString()][string]$Text)
    $evidence = [pscustomobject]@{ Apps = [string[]]@(); Unreadable = [string[]]@(); Unnamed = $false; AuditPrompt = $false; InUse = $false }
    if ([string]::IsNullOrWhiteSpace($Text) -or $Text.Trim() -in 'No recent use', 'No report row') { return $evidence }
    foreach ($part in @($Text -split ';\s*' | Where-Object { $_.Trim() })) {
        $part = $part.Trim()
        if ($part -eq $script:LoaCopilotEvidenceAudit) { $evidence.AuditPrompt = $true }
        elseif ($part -eq "$($script:LoaCopilotEvidenceUsed)$($script:LoaCopilotEvidenceUnnamed)") { $evidence.Unnamed = $true }
        elseif ($part.StartsWith($script:LoaCopilotEvidenceUsed)) { $evidence.Apps = [string[]]@($part.Substring($script:LoaCopilotEvidenceUsed.Length) -split ',\s*' | Where-Object { $_ }) }
        elseif ($part.StartsWith($script:LoaCopilotEvidenceUnreadable)) { $evidence.Unreadable = [string[]]@($part.Substring($script:LoaCopilotEvidenceUnreadable.Length) -split ',\s*' | Where-Object { $_ }) }
        else { $evidence.Unreadable = [string[]]@($evidence.Unreadable + 'the cell') }
    }
    $evidence.InUse = $evidence.Apps.Count -gt 0 -or $evidence.Unreadable.Count -gt 0 -or $evidence.Unnamed -or $evidence.AuditPrompt
    return $evidence
}

function Get-LoaCopilotPlanGate {
    <#
    .SYNOPSIS
        May a move to TargetSku be proposed to an account with this Copilot evidence? Blocked, and why.
    .DESCRIPTION
        The target plan's own capabilities decide. Desktop apps: nothing is lost. Web apps with an Exchange Online Plan 1 or Plan 2
        mailbox (Office 365 E1, Business Basic): allowed where each of Word, Excel, PowerPoint, OneNote and Outlook that shows Copilot
        use also shows web or mobile use of that same app (ClientApps; AppsNotRead where that report was not collected). Evidence that names no app, cannot be read, or rests on the
        audit log alone could be any of the five, so it blocks. Every other target (Frontline, Exchange alone, no license, a plan the
        catalogue does not describe) blocks on any recent use.
    #>
    param([Parameter(Mandatory)] $Evidence, [AllowNull()][AllowEmptyCollection()][string[]]$ClientApps = @(), [AllowEmptyString()][string]$TargetSku = '', [switch]$AppsNotRead)
    $gate = [pscustomobject]@{ Blocked = $false; Reason = '' }
    if (-not $Evidence.InUse) { return $gate }
    $plan = if ($TargetSku) { Get-PlanCapabilities $TargetSku } else { $null }
    if ($plan -and $plan.DesktopApps -eq $true) { return $gate }
    $name = if ($TargetSku) { Resolve-SkuFriendlyName $TargetSku } else { '' }
    if (-not ($plan -and $plan.WebApps -is [bool] -and $plan.WebApps -and $plan.ExchangeTier -in 'Plan1', 'Plan2')) {
        $gate.Blocked = $true
        $gate.Reason = if ($TargetSku -eq '') { 'Copilot needs an Exchange Online mailbox to work with email, calendar and meetings.' }
            elseif (-not $plan) { 'A standalone Exchange Online plan includes a mailbox and no Word, Excel, PowerPoint, OneNote, Teams or OneDrive.' }
            elseif ("$($plan.WebApps)" -eq 'ReadOnly') { "$name has read-only web apps, no desktop apps and no mailbox of its own." }
            else { 'A Frontline plan has no desktop apps, at most a 2 GB mailbox and 2 GB of OneDrive storage.' }
        return $gate
    }
    $open = $Evidence.Unreadable.Count -gt 0 -or $Evidence.Unnamed -or ($Evidence.AuditPrompt -and $Evidence.Apps.Count -eq 0)
    $unmatched = @($Evidence.Apps | Where-Object { $_ -in $script:LoaCopilotDesktopApps -and $_ -notin @($ClientApps) })
    if (-not $open -and $unmatched.Count -eq 0) { return $gate }
    $gate.Blocked = $true
    $gate.Reason = if ($unmatched.Count -gt 0 -and $AppsNotRead) {
        "Web or mobile use of $(Join-AuditLogPhraseList -Phrases $unmatched) could not be checked, and $name has no desktop apps."
    } elseif ($unmatched.Count -gt 0) {
        "The Microsoft 365 Apps report shows no web or mobile use of $(Join-AuditLogPhraseList -Phrases $unmatched), and $name has no desktop apps."
    } else { "The data does not show in which app all of that use took place, and $name has no desktop apps." }
    return $gate
}

function Get-LoaCopilotPlanGateForUser {
    # Get-LoaCopilotPlanGate for a card: the evidence and the web and mobile apps of the account in hand.
    param([Parameter(Mandatory)] $Ctx, [AllowNull()] $Tenant, [AllowEmptyString()][string]$TargetSku = '')
    return Get-LoaCopilotPlanGate -Evidence (ConvertFrom-LoaCopilotPlanEvidence -Text (Get-LoaCopilotPlanEvidence -Ctx $Ctx -Tenant $Tenant)) `
        -ClientApps @(@($Ctx.WebApps) + @($Ctx.MobileApps) | Where-Object { $_ }) -TargetSku $TargetSku `
        -AppsNotRead:(-not ($Tenant -is [System.Collections.IDictionary] -and @($Tenant['AvailableData']) -contains 'M365AppUsageData'))
}

function Get-LoaCopilotEvidenceSentence {
    # The Copilot evidence of an account in words, for a card: the usage report's sentence, what it could not read, or the audit log's.
    param([Parameter(Mandatory)] $Ctx, [AllowNull()] $Tenant)
    $use = Get-LoaCopilotUse -Usage $Ctx.CopilotUsage
    if ($use.InUse) {
        $extra = if ($use.Confirmed -and $use.Unreadable.Count -gt 0) { " Its activity for $(Join-AuditLogPhraseList -Phrases $use.Unreadable) could not be read." } else { '' }
        return "$($use.Sentence)$extra"
    }
    if (Test-AuditLogCopilotPromptVerified -Ctx $Ctx -Tenant $Tenant) { return 'The audit log shows a verified Copilot prompt for this account.' }
    return ''
}

function Get-LoaCopilotLabelNote {
    <#
    .SYNOPSIS
        For a move off Business Premium: the request to check sensitivity labels before a Copilot user loses label inheritance.
    .DESCRIPTION
        Microsoft's Purview service description (read 2026-12-16) lists label inheritance for Copilot output with Business Premium and
        not with Business Standard. '' without recent Copilot use, or where the tenant is shown to have no sensitivity label. Labels
        in the tenant prove no reliance of this user, so the card keeps its amount, at Review.
    #>
    param([Parameter(Mandatory)] $Ctx, [AllowNull()] $Tenant, [Parameter(Mandatory)][string]$TargetName)
    $evidence = Get-LoaCopilotEvidenceSentence -Ctx $Ctx -Tenant $Tenant
    if (-not $evidence) { return '' }
    $compliance = if ($Tenant -is [System.Collections.IDictionary]) { $Tenant['ComplianceData'] } else { $null }
    $read = $compliance -is [System.Collections.IDictionary] -and $compliance['Loaded'] -eq $true -and $compliance['SensitivityLabelsLoaded'] -eq $true
    $count = 0
    $counted = $read -and [int]::TryParse("$($compliance['SensitivityLabelCount'])", [ref]$count)
    if ($counted -and $count -eq 0) { return '' }
    $labels = if ($counted) { '' } else { ' The sensitivity labels of the tenant could not be read.' }
    return " $evidence$labels Before switching, verify that Copilot output does not have to inherit sensitivity labels from its sources: $TargetName does not include that."
}

# The cards that propose a smaller plan on the kind of work (no desktop use, email only, no email), and the plan each proposes. A card
# with more than one possible plan states it in Metadata.PlanTargetSku. Without it the entry here counts: for the two Frontline cards of
# 080 a plan that always holds.
# '' = the license goes and nothing replaces it.
$script:LoaCopilotPlanCardTargets = @{
    E3_TO_E1 = 'STANDARDPACK'; BIZ_DOWNGRADE = 'O365_BUSINESS_ESSENTIALS'; BIZ_BASIC_REVIEW = 'O365_BUSINESS_ESSENTIALS'
    FRONTLINE = 'SPE_F1'; FRONTLINE_RESCUE = 'SPE_F1'; FRONTLINE_DOWNGRADE = 'DESKLESSPACK'; F3_TO_F1 = 'M365_F1'
    EXO_ONLY_DOWNGRADE = 'EXCHANGESTANDARD'; EXO_SHELFWARE = ''
}

function Set-LoaCopilotPlanHold {
    <#
    .SYNOPSIS
        A card that proposes a smaller plan to a recent Copilot user: held where that plan lacks what the use needs, else the use is named.
    .DESCRIPTION
        Held = Tier 2, Review, EUR 0, no claim, not for remediation. A card another question already holds keeps its text and markers and
        gets the Copilot reason after them; any other card is rewritten, so no amount and no target stays. 080's held cards take the
        tag FRONTLINE_BLOCKED, as for the telephone service. The last sentence differs from the one of Set-LoaCopilotUseHold on purpose: that
        one keeps the right-sizing view on the whole account, and here another plan may still fit (the view applies the rule itself).
    #>
    param([Parameter(Mandatory)] $Rec, [Parameter(Mandatory)] $Ctx, [AllowNull()] $Tenant)
    $tag = "$($Rec.Tag)"
    if (-not $script:LoaCopilotPlanCardTargets.ContainsKey($tag)) { return }
    $evidence = Get-LoaCopilotEvidenceSentence -Ctx $Ctx -Tenant $Tenant
    if (-not $evidence) { return }
    $target = if ($Rec.Metadata.ContainsKey('PlanTargetSku')) { "$($Rec.Metadata['PlanTargetSku'])" } else { $script:LoaCopilotPlanCardTargets[$tag] }
    $gate = Get-LoaCopilotPlanGateForUser -Ctx $Ctx -Tenant $Tenant -TargetSku $target
    if (-not $gate.Blocked) {
        if ($Rec.Savings -le 0 -or $Rec.Text.Contains($evidence)) { return }
        # In front of the first callout or the closing money sentence: the dashboards lift the one and read the amount from the other.
        $mark = [regex]::Match($Rec.Text, ' (IMPORTANT: |CAUTION: |NOTE: |Note: |Potential (annual )?savings: |Savings: )')
        $Rec.Text = if ($mark.Success) { $Rec.Text.Insert($mark.Index, " $evidence") } else { "$($Rec.Text.TrimEnd()) $evidence" }
        return
    }
    $closing = "$evidence $($gate.Reason) No smaller plan is proposed on this card until that use is reviewed."
    if ($Rec.Metadata['RemediationIneligible'] -eq $true -and $Rec.Savings -eq 0) {
        $Rec.Text = "$($Rec.Text.TrimEnd()) $closing"
    } else {
        $lead = switch ($tag) {
            'EXO_ONLY_DOWNGRADE' { 'Apart from Copilot, only email activity was recorded in the report period.' }
            'EXO_SHELFWARE'      { 'No email activity is recorded for the standalone Exchange Online plan.' }
            'F3_TO_F1'           { 'No email or OneDrive activity is recorded for this account.' }
            default              { if (@($Tenant['AvailableData']) -contains 'M365AppUsageData') { 'No desktop Office use was recorded in the report period.' } else { 'The Microsoft 365 Apps usage report was not collected, so desktop Office use could not be measured.' } }
        }
        $Rec.Text = "$lead $closing"
    }
    $Rec.Savings = [decimal]0
    $Rec.Confidence = 'Review'
    $Rec.Tier = 2
    foreach ($key in 'FlaggedSkus', 'SwapTargetSku', 'PlanTargetSku', 'ExchangeTargetSkus', 'ArchiveCapacityBasis', 'RequiredArchiveSkus', 'ClaimsUnassessedCost') { [void]$Rec.Metadata.Remove($key) }
    $Rec.Metadata['RemediationIneligible'] = $true
    $Rec.Metadata['CopilotUseHeld'] = $true
    if ($tag -in 'FRONTLINE', 'FRONTLINE_RESCUE') { $Rec.Tag = 'FRONTLINE_BLOCKED' }
}

# The cards that propose removing or changing all licenses because the account looks idle: 030, 040 and 050, in every arm.
$script:LoaIdleAccountCardTags = 'NEVER_SIGNED_IN', 'DORMANT', 'DORMANT_ADMIN', 'AUTOMATION_ACCOUNT', 'SHARED_MBX_CANDIDATE', 'NO_ACTIVITY', 'BACKGROUND_SYNC'

function Set-LoaCopilotUseHold {
    <#
    .SYNOPSIS
        Recent Copilot use holds an idle-account card: Tier 2, Review, EUR 0, no claim, not for remediation (audit finding 31).
    .DESCRIPTION
        Called by Invoke-Scenarios for every card, after the Exchange DLP and telephone notes, so every arm of 030, 040 and 050 is
        covered. The usage report (Get-LoaCopilotUse, uncertain use included) or a verified prompt in the audit log holds it. The
        card keeps the observation and any question another gate left open, and drops the proposal with its amounts.
        Metadata.CopilotUseHeld lets the cards that read licenses alone speak beside a held card 050 (Test-LoaIdleCardPresent).
    #>
    param([Parameter(Mandatory)] $Rec, [Parameter(Mandatory)] $Ctx, [AllowNull()] $Tenant)
    if ("$($Rec.Tag)" -notin $script:LoaIdleAccountCardTags) { return }
    $use = Get-LoaCopilotUse -Usage $Ctx.CopilotUsage
    $evidence = if ($use.InUse) { $use.Sentence } elseif (Test-AuditLogCopilotPromptVerified -Ctx $Ctx -Tenant $Tenant) { 'The audit log shows a verified Copilot prompt for this account.' } else { return }
    $signIn = if ("$($Ctx.LastSignIn)") { "No interactive sign-in for $(Get-LoaCountPhrase -Count ([long]$Ctx.DaysSinceSignIn) -Singular 'day')." } else { 'No interactive sign-in is on record.' }
    $lead = switch ("$($Rec.Tag)") {
        'DORMANT_ADMIN'        { "$signIn Consider whether the admin role is still needed." }
        'AUTOMATION_ACCOUNT'   { "$signIn The account may run automated work. Review its purpose." }
        'SHARED_MBX_CANDIDATE' { "$signIn The mailbox received $(Get-LoaCountPhrase -Count ([long]$Ctx.EmailReceive) -Singular 'email') and sent none." }
        'NO_ACTIVITY'          { 'No email, Teams, OneDrive or SharePoint activity was recorded in the report period.' }
        'BACKGROUND_SYNC'      { "OneDrive synced $(Get-LoaCountPhrase -Count ([long]$Ctx.ODSynced) -Singular 'file') in the background." }
        default                { $signIn }
    }
    # A question the Exchange DLP or the telephone gate left open on this card stays on it, in its own words.
    $open = @([regex]::Matches($Rec.Text, 'Verify the (remaining Exchange DLP licence|telephone service)[^.]*\.') | ForEach-Object { $_.Value } | Select-Object -Unique)
    $Rec.Text = (@($lead, $evidence, 'This card proposes no license change until that use is reviewed.') + $open) -join ' '
    $Rec.Savings = [decimal]0
    $Rec.Confidence = 'Review'
    $Rec.Tier = 2
    foreach ($key in 'FlaggedSkus', 'ClaimsUnassessedCost', 'HoldBlocked', 'NoActRightsizeSave', 'RightSizeTargetSku', 'SwapTargetSku', 'WholeStackRemovedSkus', 'ExchangeTargetSkus') { [void]$Rec.Metadata.Remove($key) }
    $Rec.Metadata['RemediationIneligible'] = $true
    $Rec.Metadata['CopilotUseHeld'] = $true
    # No ConversionBlocked on a held conversion: that marker lets the cards that propose a smaller plan speak, which would contradict
    # this card (Test-SharedMbxConversionClaimed reads CopilotUseHeld as a claim).
    [void]$Rec.Metadata.Remove('ConversionBlocked')
}

function Test-LoaIdleCardPresent {
    # For a card whose saving reads licenses alone and no usage: is there a card 050 to stand down beside? Presence-based whatever it
    # booked (owner decision BF-051), except a card held over recent Copilot use: that account is not idle, and the held card carries
    # no right-size figure that would replace the row's sum.
    param($PriorResults)
    foreach ($tag in 'NO_ACTIVITY', 'BACKGROUND_SYNC') {
        if (-not $PriorResults.ContainsKey($tag)) { continue }
        if (@($PriorResults[$tag] | Where-Object { -not ($_.Metadata -is [System.Collections.IDictionary] -and $_.Metadata['CopilotUseHeld'] -eq $true) }).Count -gt 0) { return $true }
    }
    return $false
}

function Get-CopilotActiveApps {
    <#
    .SYNOPSIS
        Single source of truth for which Copilot-in-app surfaces a user shows activity in,
        from the Copilot usage report row.
    .DESCRIPTION
        100-CopilotAdoption.ps1 had its own regex-based extraction of this same data
        (stripping ' Copilot Last Activity Date' / 'Microsoft ' off the column name), which
        broke specifically for 'Copilot Chat Last Activity Date': 'Copilot' sits at the START
        of that column name rather than immediately before 'Last Activity Date', so the regex
        never matched and the raw column name leaked verbatim into the rec.Text ("active in:
        Copilot Chat Last Activity Date, Excel, Outlook."). OutputWriter.psm1's Build-UserRow
        had its own separate, correct, hardcoded-per-column implementation feeding the
        'Copilot Active Apps' CSV column -- extracted here as the canonical version so both
        call sites share one implementation instead of drifting.
    .PARAMETER CopilotUsage
        The user's row from the Copilot usage report (ctx.CopilotUsage), or $null.
    .PARAMETER WithRecency
        When set, returns PSCustomObject[] of @{App; DaysAgo} instead of plain names.
        DaysAgo = whole days between the app's last-activity date and -Now (floored,
        clamped to 0 for a future-dated row -- clock skew must never read negative);
        Sorting is the caller's presentation choice.
    .PARAMETER Now
        Injectable clock for DaysAgo math (default [datetime]::UtcNow) -- test hook,
        mirrors Build-UserContext's injectable $Now.
    .OUTPUTS
        Default: string[] of clean app names (Teams, Word, Excel, PowerPoint, Outlook,
        OneNote, Loop, Chat), in report-column order, limited to apps whose last-activity
        date lies in the row's own report period (audit finding 31: the service keeps a date
        whatever the period is, so an old or unplaced date is no recent use). Empty array
        when CopilotUsage is $null/absent.
        With -WithRecency: PSCustomObject[] of @{App; DaysAgo} for the same apps, same order.
    #>
    param(
        $CopilotUsage,
        [switch]$WithRecency,
        [datetime]$Now = [datetime]::UtcNow
    )
    $apps = [System.Collections.Generic.List[string]]::new()
    $detail = [System.Collections.Generic.List[object]]::new()
    if ($CopilotUsage) {
        $window = Get-LoaCopilotWindow -Usage $CopilotUsage
        foreach ($entry in $script:LoaCopilotAppColumns) {
            $rawDate = $CopilotUsage.($entry.Column)
            if ((Get-LoaCopilotDatePlace -Value $rawDate -Window $window) -ne 'In') { continue }
            $daysAgo = [int][math]::Max(0, [math]::Floor(($Now.ToUniversalTime() - (ConvertTo-LoaCopilotDate -Value $rawDate)).TotalDays))
            [void]$apps.Add($entry.App)
            [void]$detail.Add([PSCustomObject]@{ App = $entry.App; DaysAgo = $daysAgo })
        }
    }
    if ($WithRecency) { return $detail.ToArray() }
    return $apps.ToArray()
}

function Get-TenantFamilyInfo {
    <#
    .SYNOPSIS
        Tenant family classification (Enterprise/Business/Mixed) plus the arbitrage
        seat counts feeding the 250-seat cross-family eligibility gates.
    .DESCRIPTION
        External-review money batch (2026-07-12, finding 1.4): extracted from
        Invoke-M365LOA.ps1's inline pre-computation block. The old inline regexes missed
        the modern MICROSOFT365_E3/E5 partnumbers, modern M365_BUSINESS_*, and every
        EEA/no-Teams variant -- a fully Teams-unbundled EEA tenant classified as
        'Mixed' (steering 080-FrontlinePipeline's rescue target to Business Basic on
        what is really an Enterprise tenant), and an 800-seat MICROSOFT365_E3 tenant
        counted ZERO E3 arbitrage seats, leaving E3ToBpEligible open on a tenant that
        can never fit the 300-seat Business cap.

        Enterprise detection resolves each held partnumber through the canonical
        SkuData.PlanCapabilityAliases map (M365SkuData.json) to its base suite BEFORE
        testing the legacy regex/PremiumSuites membership -- e.g. the ~500-seat-minimum
        HUB variants (O365_w/o Teams Bundle_M3/M5_(500_seats_min)_HUB) and the EEA F1/F3/
        no-Teams-E1 variants all alias to a base already covered by the regex (SPE_E3/
        SPE_E5/STANDARDPACK/M365_F1/SPE_F1), so this closes those gaps generally instead
        of hardcoding an ever-growing literal list (self-review finding: a first draft
        that hardcoded ~10 more literals still missed the HUB/unattended-license variants
        the alias map already resolves for free). PremiumSuites membership is kept as a
        second, independent check (belt-and-braces -- covers any future SkuData entry
        that isn't yet mirrored into PlanCapabilityAliases).
        Business detection + the Business 300-cap seat count share ONE pattern (they
        previously disagreed: the seat-count regex knew ^M365_BUSINESS, the family flag
        did not). The E3 seat count sums the M365-E3-family sibling partnumbers (via the
        same alias resolution) NOT just the literal SPE_E3. 190-Arbitrage's per-user
        E3_TO_BP trigger USED to stay SPE_E3-only for exactly the RC4 reason (pointing a
        no-Teams E3 holder at with-Teams SPB would silently change their Teams position);
        BF-052 removed that constraint the right way round -- the trigger is now alias-
        resolved to the SPE_E3 canonical family AND the Business Premium target is chosen
        from the held spelling's own suiteIncludes TEAMS1 flag (SPB vs
        Microsoft_365_Business_Premium_(no_Teams)), so the Teams position is preserved
        rather than avoided. The seat count is unaffected either way: it only ever tightens
        the <=250 eligibility gate, so widening it can close the gate earlier but can never
        open a rec path on its own.
        CombinedArbitrageSeats (seat-cap protection sweep, 2026-07-12, adversarial review
        finding): originally BizFamilyConsumed + StdpackConsumed + SpeE3Consumed +
        AppsEntConsumed -- i.e. Business-family seats plus ONLY the three literal SKUs
        190-Arbitrage's per-SKU paths key off of. That undercounted the moment a consumer
        other than 190 needed the cap: 080-FrontlinePipeline's premium-suite rescue fires
        on SPE_E5/ENTERPRISEPACK/ENTERPRISEPREMIUM/MICROSOFT365_E3/E5 (not just SPE_E3),
        and 195-FrankensteinSuite's F-series leg fires ONLY on SPE_F1/DESKLESSPACK/M365_F1
        -- a population the narrow three-SKU sum never counted AT ALL, so a 5000-seat
        F-series tenant with 10 SPB seats read CombinedArbitrageSeats=10 and sailed
        straight through the 250-seat gate. Now BizFamilyConsumed + EntFamilyConsumed,
        where EntFamilyConsumed uses the SAME entPattern/PremiumSuites/alias test as
        $hasEnterprise -- a strict superset of the old three-SKU sum (STANDARDPACK/SPE_E3/
        OFFICESUBSCRIPTION all match entPattern), so this can only make 190's existing
        E1ToBasicEligible/E3ToBpEligible/AppsEntToBizEligible gates MORE conservative,
        never less (same "widen only ever closes the gate" property as the E3 seat count
        above) -- verified against every existing CombinedArbitrageSeats fixture, none of
        which include an SPE_E5/ENTERPRISEPACK/F-series SKU, so all pre-existing numeric
        assertions are unchanged by this widening.
    .OUTPUTS
        Hashtable: TenantFamily ('Enterprise'|'Business'|'Mixed'), BizFamilyConsumed,
        StdpackConsumed, SpeE3Consumed, AppsEntConsumed, EntFamilyConsumed,
        CombinedArbitrageSeats, MatchedBusinessSkus, AppsForBusinessConsumed,
        MatchedAppsForBusinessSkus.

        EX-06 (2026-08-29, expert answer A3 + rulings F6/F10): BizFamilyConsumed and
        MatchedBusinessSkus are TRIO-ONLY -- Business Basic/Standard/Premium, the set
        Microsoft's aggregate 300-seat cap actually names. Apps for Business
        (O365_BUSINESS/SMB_BUSINESS, which $bizPattern's bare ^O365_BUSINESS/^SMB_BUSINESS
        prefixes also match) has its OWN separate 300 cap and is split out into
        AppsForBusinessConsumed / MatchedAppsForBusinessSkus. BizFamilyConsumed shrinking
        on Apps-holding tenants is an INTENDED release for 278-BundleOpportunity's <250
        gate (F10: Apps seats do not consume trio headroom). TenantFamily classification
        and CombinedArbitrageSeats are numerically byte-identical to the pre-split
        behavior BY DESIGN (see the inline comments at both sites). "TRIO-ONLY" is exact
        for the Apps-for-Business split only. $bizPattern NO LONGER admits the non-trio
        MICROSOFT_BUSINESS_CENTER spelling (removed 2026-08-31; see the note at the pattern).
        Also returns BizFamilyProvisioned / BizFamilyActiveProvisioned / BizFamilySuspended /
        MatchedBusinessProvisionedSkus -- the PROVISIONED-basis figures the 300-seat cap row
        reads. BizFamilyConsumed keeps its ASSIGNED basis for 278's eligibility gate.
    #>
    param(
        [AllowEmptyCollection()][AllowNull()]
        [object[]]$SubscribedSkus,
        $SkuData = $null
    )

    $entPattern = 'SPE_E[35]|SPE_F|M365_F1|ENTERPRISEPACK|ENTERPRISEPREMIUM|ENTERPRISEWITHSCAL|STANDARDPACK|DESKLESSPACK|OFFICESUBSCRIPTION'
    $premiumSuites = if ($SkuData -and $SkuData.ContainsKey('PremiumSuites')) { @($SkuData.PremiumSuites) } else { @() }
    $aliases = if ($SkuData -and $SkuData.ContainsKey('PlanCapabilityAliases')) { $SkuData.PlanCapabilityAliases } else { @{} }
    # entPattern's 'SPE_F' alternative also matches the F5 Security/Compliance ADD-ON
    # bundles (SPE_F5_SEC/SPE_F5_SECCOMP/SPE_F5_COMP) -- these are layered on top of a
    # base F1/F3 license, not their own trigger-family seats, so counting their consumed
    # units into EntFamilyConsumed would double-count the same users (CodeRabbit finding,
    # PR #53). $SkuData.AddOnBundles is the existing canonical add-on list (single source
    # of truth, mirrors M365SkuData.json's addOnBundles array) -- reused here rather than
    # a new literal list.
    $addOnBundles = if ($SkuData -and $SkuData.ContainsKey('AddOnBundles')) { @($SkuData.AddOnBundles) } else { @() }
    # Single Business-family pattern for BOTH the family flag and the 300-cap seat count.
    # '^MICROSOFT_365_ ?BUSINESS' covers the EEA no-Teams variants including the
    # space-bearing 'Microsoft_365_ Business_...' spelling present in M365SkuData.json.
    $bizPattern = '^SPB$|^O365_BUSINESS|^SMB_BUSINESS|^M365_BUSINESS|^MICROSOFT_365_ ?BUSINESS|^Office_365_w/o_Teams_Bundle_Business'
    # EX-06 (F10): Apps for Business is NOT a trio member -- Microsoft's aggregate 300-seat
    # cap names only Business Basic/Standard/Premium; Apps for Business carries its OWN
    # separate 300 cap. $bizPattern's bare ^O365_BUSINESS/^SMB_BUSINESS prefixes match the
    # EXACT Apps-for-Business partnumbers as well as the suffixed trio spellings
    # (O365_BUSINESS_ESSENTIALS/_PREMIUM, SMB_BUSINESS_ESSENTIALS/_PREMIUM), so the split
    # is an EXACT-match set tested on both the held spelling and its canonical
    # (SMB_BUSINESS aliases to O365_BUSINESS -- the canonical leg keeps it caught even if
    # the alias map changes). EXACT by contract: a prefix match here would swallow the
    # suffixed trio spellings out of the 300-cap count (the mutation-magnet, pinned).
    #
    # SET FIXED (licensing-expert confirmation, 2026-08-31): the pattern used to carry a bare
    # '^MICROSOFT_BUSINESS' alternative, whose ONLY real match in M365SkuData.json is
    # MICROSOFT_BUSINESS_CENTER -- a FREE portal SKU on both known-free lists, not a trio
    # member. The expert confirmed the aggregate names exactly Business Basic/Standard/Premium.
    # The alternative is REMOVED rather than narrowed: all 18 real trio spellings match on the
    # other alternatives, so a narrowed '^MICROSOFT_BUSINESS_(BASIC|STANDARD|PREMIUM)' matched
    # nothing that exists -- dead code inviting a later reader to think it load-bearing.
    #
    # BLAST RADIUS -- WIDER THAN ONE CONSUMER, and the first version of this note said
    # otherwise. $bizPattern drives BOTH the seat count and the family CLASSIFICATION, so on a
    # tenant holding assigned Business Center seats this changes THREE things, in two
    # directions (all reproduced by direct invocation, all pinned by test):
    #   1. $bizConsumed drops, which OPENS 278-BundleOpportunity's -ge 250 gate -- a real
    #      savings card was being suppressed by a free product.
    #   2. $bizConsumed also feeds CombinedArbitrageSeats (this function's return), which gates
    #      E1ToBasicEligible / E3ToBpEligible / AppsEntToBizEligible and so 190/195/080/279.
    #      A tenant near the 250 boundary can newly see arbitrage cards fire.
    #   3. A tenant whose ONLY Business-family match was Business Center no longer sets
    #      $hasBusiness, so TenantFamily flips Mixed -> Enterprise. That CLOSES 278 and 190's
    #      Apps path -- the OPPOSITE direction from (1) and (2). A free SKU should not have
    #      been classifying a tenant's licensing family either way.
    $appsForBizSkus = @('O365_BUSINESS','SMB_BUSINESS')

    $hasEnterprise = $false
    $hasBusiness = $false
    [int]$bizConsumed = 0
    [int]$stdpackConsumed = 0
    [int]$speE3Consumed = 0
    [int]$appsEntConsumed = 0
    # Full Enterprise-family seat population -- the SAME entPattern/PremiumSuites/alias
    # test as $hasEnterprise below, NOT just the three literal SKUs (STANDARDPACK/SPE_E3/
    # OFFICESUBSCRIPTION) 190-Arbitrage's per-SKU paths key off of. Feeds
    # CombinedArbitrageSeats so consumers whose Business-tier target ISN'T keyed to one of
    # those three specific SKUs (080-FrontlinePipeline's premium-suite rescue, which fires
    # on SPE_E5/ENTERPRISEPACK/ENTERPRISEPREMIUM too; 195-FrankensteinSuite's F-series leg,
    # whose entire trigger population -- SPE_F1/DESKLESSPACK/M365_F1 -- the narrow sum
    # never counted at all) get a seat-cap check against their own actual trigger
    # population instead of a number with no relationship to it (seat-cap protection
    # sweep, 2026-07-12, adversarial review finding).
    [int]$entFamilyConsumed = 0
    # CodeRabbit (PR #49): exposes the matched Business-family partnumbers so a consumer
    # needing a per-SKU breakdown (SummaryEngine's exec-summary 300-seat warning) can use
    # THIS as its single source of truth instead of re-deriving a second copy of
    # $bizPattern -- closing the exact KEEP-IN-SYNC drift risk this PR fixes elsewhere.
    $matchedBizSkus = [System.Collections.Generic.List[string]]::new()
    # EX-06: Apps-for-Business seats, split out of the trio count (see $appsForBizSkus).
    [int]$appsForBizConsumed = 0
    # Provisioned-basis accumulators for the 300 cap (see the block in the loop below).
    # DELIBERATELY SEPARATE from $bizConsumed: that value feeds 278-BundleOpportunity's
    # eligibility gate, which asks a different question (how many seats are in use), and
    # moving its basis would move a savings card. Whether that gate should also become
    # provisioned-based is filed, not decided here.
    [int]$bizActiveProvisioned = 0
    [int]$bizSuspended = 0
    $matchedBizProvisionedSkus = [System.Collections.Generic.List[string]]::new()
    $matchedAppsForBizSkus = [System.Collections.Generic.List[string]]::new()

    foreach ($sub in @($SubscribedSkus)) {
        if (-not $sub) { continue }
        $pn = [string]$sub.SkuPartNumber
        $canonicalPn = if ($aliases.ContainsKey($pn)) { [string]$aliases[$pn] } else { $pn }

        # ---- PROVISIONED trio seats: accumulated BEFORE the ConsumedUnits gate ----
        # Microsoft's 300 cap is on PROVISIONED licences, not assigned ones: 'if an
        # organization is provisioned for 250 seats ... eligible to provision only 50 more'
        # (Business Premium FAQ / office-365-plan-options footnote 1). The gate below skips a
        # subscription with nothing assigned, which is precisely the 300-purchased /
        # 0-assigned tenant the cap warning exists for -- so this runs first.
        #
        # SUSPENDED IS INCLUDED in the raw figure BY DESIGN. Those seats keep occupying the
        # tenant's provisioning quota until the subscription is cancelled or tombstoned, so
        # excluding them reports headroom that commerce will refuse. They are also returned
        # SEPARATELY so the caller can name the cleanup lever instead of selling an E3 step-up.
        if (($pn -match $bizPattern -or $canonicalPn -match $bizPattern) -and
            -not (($appsForBizSkus -contains $pn) -or ($appsForBizSkus -contains $canonicalPn))) {
            $pre = $sub.PrepaidUnits
            if ($null -ne $pre) {
                $en = 0; $wa = 0; $su = 0
                [void][int]::TryParse([string]$pre.Enabled,   [ref]$en)
                [void][int]::TryParse([string]$pre.Warning,   [ref]$wa)
                [void][int]::TryParse([string]$pre.Suspended, [ref]$su)
                $bizActiveProvisioned += ($en + $wa)
                $bizSuspended         += $su
                if (($en + $wa + $su) -gt 0) { [void]$matchedBizProvisionedSkus.Add($pn) }
            }
        }

        # Tolerate a non-numeric ConsumedUnits (defensive parity with the old code's
        # bare '-gt 0' comparison, which silently skipped a malformed value instead of
        # throwing and aborting the whole run) -- self-review finding.
        $consumed = 0
        if (-not [int]::TryParse([string]$sub.ConsumedUnits, [ref]$consumed) -or $consumed -le 0) { continue }
        $isEnterpriseSku = [bool]($pn -match $entPattern -or $canonicalPn -match $entPattern -or
            ($premiumSuites -contains $pn) -or ($premiumSuites -contains $canonicalPn))
        if ($isEnterpriseSku) {
            $hasEnterprise = $true
            # $hasEnterprise classification is unaffected by an add-on-only holding (still
            # real evidence of an Enterprise-family relationship) -- only the numeric seat
            # SUM excludes add-on bundles, since they ride on top of a base license's seats
            # rather than representing their own trigger-family population.
            if (-not (($addOnBundles -contains $pn) -or ($addOnBundles -contains $canonicalPn))) {
                $entFamilyConsumed += $consumed
            }
        }
        if ($pn -match $bizPattern -or $canonicalPn -match $bizPattern) {
            # EX-06: family CLASSIFICATION is byte-identical BY DESIGN -- an
            # Apps-for-Business holding is still real evidence of a Business-family
            # relationship, so $hasBusiness (and therefore TenantFamily) must not move.
            # Only the trio-vs-Apps SEAT COUNTS split below.
            $hasBusiness = $true
            if (($appsForBizSkus -contains $pn) -or ($appsForBizSkus -contains $canonicalPn)) {
                $appsForBizConsumed += $consumed
                [void]$matchedAppsForBizSkus.Add($pn)
            } else {
                $bizConsumed += $consumed
                [void]$matchedBizSkus.Add($pn)
            }
        }
        if ($pn -eq 'STANDARDPACK' -or $canonicalPn -eq 'STANDARDPACK')             { $stdpackConsumed += $consumed }
        if ($pn -eq 'SPE_E3' -or $canonicalPn -eq 'SPE_E3')                         { $speE3Consumed   += $consumed }
        if ($pn -eq 'OFFICESUBSCRIPTION' -or $canonicalPn -eq 'OFFICESUBSCRIPTION') { $appsEntConsumed += $consumed }
    }

    $family = if ($hasEnterprise -and -not $hasBusiness) { 'Enterprise' }
              elseif ($hasBusiness -and -not $hasEnterprise) { 'Business' }
              else { 'Mixed' }

    return @{
        TenantFamily           = $family
        BizFamilyConsumed      = $bizConsumed
        # 300-cap figures, provisioned basis. Raw = what commerce counts against the cap;
        # Active = what remains once dead inventory is deleted; Suspended = the recoverable
        # difference between them.
        BizFamilyProvisioned       = ($bizActiveProvisioned + $bizSuspended)
        BizFamilyActiveProvisioned = $bizActiveProvisioned
        BizFamilySuspended         = $bizSuspended
        MatchedBusinessProvisionedSkus = @($matchedBizProvisionedSkus)
        StdpackConsumed        = $stdpackConsumed
        SpeE3Consumed          = $speE3Consumed
        AppsEntConsumed        = $appsEntConsumed
        EntFamilyConsumed      = $entFamilyConsumed
        # EX-06: numerically IDENTICAL to the pre-split ($bizConsumed + $entFamilyConsumed)
        # formula -- Apps-for-Business seats moved out of $bizConsumed and are added back
        # here, so every arbitrage-gate consumer (080/195/279 via Get-CombinedArbitrageSeats,
        # 190's eligibility flags) sees the same number as before. Do NOT drop
        # $appsForBizConsumed from this sum (drift-matrix pinned).
        CombinedArbitrageSeats = ($bizConsumed + $appsForBizConsumed + $entFamilyConsumed)
        MatchedBusinessSkus    = $matchedBizSkus.ToArray()
        AppsForBusinessConsumed    = $appsForBizConsumed
        MatchedAppsForBusinessSkus = $matchedAppsForBizSkus.ToArray()
    }
}

function Get-CombinedArbitrageSeats {
    <#
    .SYNOPSIS
        Null-safe CombinedArbitrageSeats read with the shared over-cap sentinel default --
        single source of truth for 080/195/279's 250-seat Business-family cap gate reads
        (CodeRabbit DRY finding, PR #53 -- the same read was duplicated verbatim across all
        three scenario files, risking silent divergence between them).
    .DESCRIPTION
        ContainsKey ALONE is not enough -- PowerShell's -le/-gt comparisons treat a
        present-but-$null value as satisfying most comparisons, which would open the risky
        Business-family branch instead of closing it. Requires a non-null value before
        trusting it; falls back to 999 (an unambiguously over-cap sentinel) otherwise, so a
        tenant whose $TenantContext is missing this key -- or was built by test/legacy code
        that predates it -- gets the SAFE (gate-closed) default rather than an open one.
    #>
    param([hashtable]$Tenant)
    if ($null -ne $Tenant -and $Tenant.ContainsKey('CombinedArbitrageSeats') -and $null -ne $Tenant.CombinedArbitrageSeats) {
        return $Tenant.CombinedArbitrageSeats
    }
    return 999
}

function Get-PremiumSuiteSet {
    <#
    .SYNOPSIS
        Alias-resolved premium-suite membership set (deep-review bonus 4, decision D1).
    .DESCRIPTION
        M365SkuData.json's premiumSuites array is Enterprise-only BY DESIGN -- it feeds
        Get-TenantFamilyInfo's Enterprise/Business/Mixed classification, and a Business
        partnumber landing in it would misclassify every Business-family tenant as
        Enterprise. Scenarios that ALSO treat Business Premium/Standard as "premium"
        (025-NonHumanPremium, 080-FrontlinePipeline) previously each hardcoded their own
        literal SPE_E3/SPE_E5/.../SPB/O365_BUSINESS_PREMIUM list -- two independent copies
        drifting from each other and from the JSON, neither resolving a no-Teams/EEA/HUB
        alias spelling (e.g. Microsoft_365_E3_(no_Teams), the HUB M3/M5 variants) without
        its own separate literal.

        This helper is the single source of truth: the canonical Enterprise set always
        comes from SkuData.PremiumSuites (never mutated here); a caller that also needs
        the Business family opts in via -IncludeBusinessFamily, which adds SPB and
        O365_BUSINESS_PREMIUM to the RETURNED set only -- the JSON list itself is never
        touched, so Get-TenantFamilyInfo's classification can never be affected by this
        switch. Verified against Microsoft Learn's licensing-service-plan-reference
        (2026-07-19): SPB = String ID for "Microsoft 365 Business Premium"; O365_BUSINESS_PREMIUM
        = String ID for "Microsoft 365 Business Standard" (a historical, confusingly-named
        String ID -- see the same naming note on 260-BizPremiumSecurityWaste.ps1). The
        companion Test-IsPremiumSuite does the alias hop through
        SkuData.PlanCapabilityAliases, so a no-Teams/EEA/HUB spelling of either family
        resolves to its canonical base without needing its own literal in either list.
    .OUTPUTS
        System.Collections.Generic.HashSet[string]
    #>
    param(
        [Parameter(Mandatory)]$SkuData,
        [switch]$IncludeBusinessFamily
    )
    $set = [System.Collections.Generic.HashSet[string]]::new()
    $premiumSuites = if ($SkuData -and $SkuData.ContainsKey('PremiumSuites')) { @($SkuData.PremiumSuites) } else { @() }
    foreach ($pn in $premiumSuites) { [void]$set.Add($pn) }
    if ($IncludeBusinessFamily) {
        [void]$set.Add('SPB')
        [void]$set.Add('O365_BUSINESS_PREMIUM')
    }
    # ',' idiom (matches ConvertTo-XlsxSafeRows's own documented convention): a bare
    # 'return $set' lets PowerShell's default pipeline enumeration unroll the HashSet
    # into its individual string members instead of returning the collection object
    # itself -- the single-element wrapper survives unwrapped, the HashSet inside does not
    # get flattened a second level.
    return , $set
}

function Test-IsPremiumSuite {
    <#
    .SYNOPSIS
        Alias-resolved membership test against a Get-PremiumSuiteSet result (deep-review
        bonus 4, decision D1).
    .DESCRIPTION
        Resolves $Sku through SkuData.PlanCapabilityAliases to its canonical base BEFORE
        testing $Set membership (mirrors Get-TenantFamilyInfo's own alias-hop pattern) --
        closes the whole no-Teams/EEA/HUB spelling class generically instead of requiring
        every alias spelling to also be a literal in $Set. Falsy/missing Sku or Set
        return $false rather than throwing (defensive parity with the repo's other
        Test-* helpers).
    .OUTPUTS
        [bool]
    #>
    param(
        [string]$Sku,
        [System.Collections.Generic.HashSet[string]]$Set,
        $SkuData
    )
    if ([string]::IsNullOrEmpty($Sku) -or -not $Set) { return $false }
    if ($Set.Contains($Sku)) { return $true }
    $aliases = if ($SkuData -and $SkuData.ContainsKey('PlanCapabilityAliases')) { $SkuData.PlanCapabilityAliases } else { @{} }
    $canonical = if ($aliases.ContainsKey($Sku)) { [string]$aliases[$Sku] } else { $Sku }
    return $Set.Contains($canonical)
}

function Get-CpcFamilyFloorPrice {
    <#
    .SYNOPSIS
        RC1 (ord 54): lowest catalogue monthly price in a Cloud PC SKU's OWN family ladder,
        for conservative downsize-delta math in 150-CloudPcUtilization.
    .DESCRIPTION
        Family token = the leading CPC_E_ / CPC_B_ / Windows_365_S_ prefix. Ladders are
        never crossed -- an Enterprise Cloud PC must not be compared against a Business or
        Frontline/Shared floor (different prerequisites and management models). Returns
        $null when the SKU matches no known family or no PRICED catalogue entry shares its
        prefix; callers must price-guard on $null (never invent a delta).
    #>
    param([Parameter(Mandatory)][string]$Sku)
    $clean = $Sku -replace '[\u200B\uFEFF]', ''
    if ($clean -notmatch '^(CPC_E_|CPC_B_|Windows_365_S_)') { return $null }
    $prefix = $Matches[1]
    $floor = $null
    foreach ($key in $script:SkuData.MonthlyPrices.Keys) {
        if ($key -like "$prefix*") {
            $p = [decimal]$script:SkuData.MonthlyPrices[$key]
            if ($p -gt 0 -and ($null -eq $floor -or $p -lt $floor)) { $floor = $p }
        }
    }
    return $floor
}

function Test-CpcEnterpriseSku {
    <#
    .SYNOPSIS
        PR #135 final review M-1/M-2: single source of truth for "is this partnumber a
        Windows 365 ENTERPRISE Cloud PC?" -- shared by UserContext (HasCpcEnterprise),
        080 GUARD 3's SKU naming, 150's prerequisite check, and TargetLicense's A5 floor.
    .DESCRIPTION
        Catalogue basis (Learn licensing-service-plan-reference, verified 2026-07-30):
        Enterprise partnumbers are CPC_E_* plus the level-based CPC_LVL_1/2/3 spellings
        ("Windows 365 Enterprise ... (Preview)"), which carry the same CPC_n Enterprise
        service plans as their CPC_E_ size twins (CPC_LVL_2 additionally bundles Windows
        10 ESU Commercial). Business is CPC_B_* / Windows_365_Business_*, and Shared Use
        / Frontline is Windows_365_S_* -- none of them Enterprise. The four sites' old
        inline pattern also carried a Windows_365_E_ alternation that matched nothing in
        any catalogue edition (Enterprise never used that spelling, and Microsoft's NEW
        Enterprise spellings went CPC_LVL_ instead) -- it was dropped, not migrated.
        Zero-width characters are stripped before matching (same defence as
        Get-CpcFamilyFloorPrice).
    #>
    param([string]$Sku)
    if ([string]::IsNullOrEmpty($Sku)) { return $false }
    $clean = $Sku -replace '[\u200B\uFEFF]', ''
    return [bool]($clean -match '^(CPC_E_|CPC_LVL_)')
}

function Test-CpcRequiresSuitePrereq {
    <#
    .SYNOPSIS
        BF-163: does this HELD Cloud PC partnumber require the suite-supplied licensing
        prerequisites (Windows 10/11 Enterprise + Microsoft Intune + Entra ID P1)?
    .DESCRIPTION
        Single source of truth for the "would this downgrade break the Cloud PC" question,
        shared by 050-NoActivity's Office 365 E1 right-size arm and the three downgrade
        scenarios (255-E3ToE1Downgrade, 256-ExoOnlyDowngrade, 265-F3ToF1Downgrade). It is
        deliberately WIDER than Test-CpcEnterpriseSku, which answers a different question
        ("is this an ENTERPRISE Cloud PC") and remains the right predicate for edition
        naming and the CPC_PREREQUISITE compliance card -- do not conflate the two. The
        TargetLicense A5 floor and 080's GUARD 3 consume THIS predicate (round-4 residuals
        PR): both ask the prerequisite question, not the edition question.

        Catalogue basis (Microsoft Learn, verified 2026-08-23):
          * Windows 365 ENTERPRISE (CPC_E_* and the level-based CPC_LVL_1/2/3 "(Preview)"
            spellings) requires Windows 10/11 Enterprise, Microsoft Intune and Entra ID P1
            per user.
          * Windows 365 FRONTLINE / Shared Use (Windows_365_S_*) carries the SAME
            prerequisite list ("windows-365/enterprise/windows-365-flex-license": Windows
            10/11 Enterprise, Intune and Entra ID P1, satisfied by Microsoft 365 E3, E5,
            F3, A3, A5, Business Premium or the EDU subscriptions -- Office 365 E1 is
            absent from that list). Microsoft renamed Windows 365 Frontline to Windows 365
            FLEX in the week of 4 May 2026; the "What's new in Windows 365" note states the
            product, licensing and capabilities are unchanged, so the same prerequisite
            fact governs both names and both partnumber generations.
          * Windows 365 BUSINESS (CPC_B_* / Windows_365_Business_*) is deliberately
            EXCLUDED: "There are no licensing prerequisites to set up Windows 365 Business"
            (windows-365/business/get-started-windows-365-business), so a Business Cloud PC
            survives a downgrade to Office 365 E1 intact and blocking it would delete a
            valid finding.

        Zero-width characters are stripped before matching, the same defence
        Test-CpcEnterpriseSku and Get-CpcFamilyFloorPrice carry.

        A shared predicate rather than four inline `-match` copies on purpose: this exact
        blind spot existed in all four consumers at once because each had its own private
        Cloud PC read, and a re-inlined copy of a shared read is the drift class that
        produced BF-008. A source-scan lockstep guard in Helpers.Tests.ps1 bans the
        alternation from every module and scenario file except this one.

        REACHABILITY (stated honestly): Learn describes Windows 365 Flex licences as
        pooled at the TENANT level and never assigned to individual users ("the Microsoft
        365 admin center shows Windows 365 Flex licenses as assigned to zero users"), and
        the reference tenant carries no Windows_365_S_* assignment. The catalogue
        nonetheless prices eleven Windows_365_S_* rows, historic Frontline group-based
        licensing did stamp per-user assignment states, and the four consumers were wrong
        on their face -- so this is DEFENSIVE class-closure, and its tests are necessarily
        synthetic.
    .OUTPUTS
        System.Boolean
    #>
    param([string]$Sku)
    if ([string]::IsNullOrEmpty($Sku)) { return $false }
    $clean = $Sku -replace '[\u200B\uFEFF]', ''
    return [bool]($clean -match '^(CPC_E_|CPC_LVL_|Windows_365_S_)')
}

function Test-PbiPremiumCapacitySku {
    <#
    .SYNOPSIS
        RC6 (ord 4, CRITICAL): does this SubscribedSkus partnumber represent real Power BI
        Premium/Fabric CAPACITY (a shared tenant resource), as opposed to a PER-USER Power
        BI license?
    .DESCRIPTION
        The tenant-wide "has Power BI Premium Capacity" detection previously matched any
        partnumber against '^(PBI_PREMIUM|BI_AZURE_P|POWER_BI_PREMIUM)' with no exclusion
        for the PER_USER suffix -- so a tenant holding ONLY Premium Per User (PPU) seats,
        with zero real capacity, was read as having capacity. PPU literals
        (PBI_PREMIUM_PER_USER, PBI_PREMIUM_PER_USER_ADDON, POWER_BI_PREMIUM_PER_USER) all
        match the same three prefixes as genuine capacity SKUs (PBI_PREMIUM_P1_ADDON,
        PBI_PREMIUM_EM1_ADDON/EM2_ADDON, POWER_BI_PREMIUM_P) -- exclude any partnumber
        containing PER_USER before applying the prefix match.
    #>
    param([Parameter(Mandatory)][string]$SkuPartNumber)
    if ($SkuPartNumber -match 'PER_USER') { return $false }
    return [bool]($SkuPartNumber -match '^(PBI_PREMIUM|BI_AZURE_P|POWER_BI_PREMIUM)')
}

function Test-PstnDataComplete {
    <#
    .SYNOPSIS
        Task B1 (PR #87 follow-up): single source of truth for whether the tenant's PSTN
        call-log collection (getPstnCalls, modules/PstnCollection.psm1) is complete for
        this run -- i.e. the getPstnCalls paging backstop did not trip mid-run.
    .DESCRIPTION
        Pure extraction of the completeness expression that had drifted into ~5 duplicated
        inline copies after PR #87 introduced $Tenant.PstnDataComplete: Test-HasPstnEvidence
        (this module), 105-TeamsPhone.ps1 (two sites), 106-PstnCallingPlanRightsize.ps1, and
        250-AudioConfShelfware.ps1. Zero behavior change from the original inline semantics
        -- an ABSENT PstnDataComplete key (legacy callers, and every fixture predating the
        flag) is treated as complete.

        Also requires the 'PstnData' AvailableData token itself: a tenant that never
        collected PSTN data at all (CallRecords.Read.All absent, or the collection failed
        outright) does not satisfy this helper's "complete" claim either. This means a
        $false return has two distinct causes -- PSTN data was never collected, or it was
        collected but truncated -- which this helper alone cannot disambiguate; a caller
        that needs to tell those two apart (e.g. 180-E5VoiceShelfware's proxy-branch
        wording) must additionally check for PstnData's own presence in AvailableData.
    .OUTPUTS
        [bool] -- $true only when 'PstnData' is present in $Tenant.AvailableData AND the
        collection's PstnDataComplete flag is not explicitly $false.
    #>
    param(
        [Parameter(Mandatory)][hashtable]$Tenant
    )
    $pstnTokenPresent = ($Tenant -and $Tenant.ContainsKey('AvailableData') -and
                         (@($Tenant.AvailableData) -contains 'PstnData'))
    if (-not $pstnTokenPresent) { return $false }
    return ((-not $Tenant.ContainsKey('PstnDataComplete')) -or ($Tenant.PstnDataComplete -eq $true))
}

function Test-HasPstnEvidence {
    <#
    .SYNOPSIS
        RC6 (ords 30/62/63/92/93): single source of truth for the PSTN-authority-with-fallback
        pattern, extracted from 250-AudioConfShelfware.ps1's original correct implementation.
    .DESCRIPTION
        When CallRecords.Read.All is granted, modules/PstnCollection.psm1 exposes
        $tenant.PstnCallProfile (getPstnCalls) and the orchestrator advertises the 'PstnData'
        AvailableData token -- the same source 105/106/250 key on. getPstnCalls includes
        Audio Conferencing dial-in/dial-out rows (callType conf_in/conf_out) alongside
        calling-plan calls, so a per-user profile total is authoritative for "did this user
        touch PSTN telephony in any form" (calling AND conferencing dial-in).

        Without that grant, ctx.TeamsCalls (the Teams activity report's "1:1 Call Count") is
        the only available proxy -- but it measures VoIP/video calls on ANY Teams license and
        says nothing about PSTN telephony specifically. Three scenarios (090-TeamsUnbundling,
        180-E5VoiceShelfware, 285-PurviewUnderutilized) previously read TeamsCalls/TeamsTotal
        as if it were confirmed-zero PSTN/telephony evidence; callers must label a
        non-authoritative result as a proxy, never as a confirmed PSTN finding.

        Completeness asymmetry (Task 1, PR #84; extended by Finding 1, cubic PR #108):
        partial PSTN data can prove PRESENCE -- a user with rows genuinely made those calls
        -- but can never prove ABSENCE, since calls may sit in unread pages or in a log that
        was never collected. So a zero combined call count (getPstnCalls Total + Direct
        Routing) is trusted as confirmed-absence ONLY when the FULL PSTN picture was
        collected: the calling-plan log complete ($Tenant.PstnDataComplete -ne $false, via
        Test-PstnDataComplete) AND the Direct Routing log both loaded
        ($Tenant.PstnDirectRoutingLoaded -eq $true) and complete
        ($Tenant.PstnDirectRoutingComplete -ne $false). If any of those is missing -- a
        truncated CP log, or a DR fetch that failed or truncated -- evaluation falls through
        to the TeamsCalls proxy branch below (Authoritative=$false) exactly as if PstnData
        had never been collected. A tenant that omits the PstnDataComplete /
        PstnDirectRoutingLoaded / PstnDirectRoutingComplete keys (legacy callers, and every
        test predating these flags) is treated as complete+loaded -- behavior is unchanged;
        the orchestrator always stamps them on a real run. Presence (callCount -gt 0) is
        never affected by any completeness or loaded flag.
    .OUTPUTS
        Hashtable: Authoritative (bool, true when PstnCallProfile data was used), HasUsage
        (bool, true when real PSTN activity -- or the VoIP proxy -- is non-zero), CallCount
        (int, the combined getPstnCalls + Direct Routing total on the authoritative branch,
        or the VoIP proxy count on the fallback branch), Complete
        (bool -- on the authoritative branch this mirrors the tenant's own completeness
        flag, so it is $false exactly when the overall log was truncated but this user's
        own rows were present, i.e. presence-on-partial; on the proxy branch it is always
        $true, including the truncated-zero fall-through case, where Authoritative=$false
        already carries the not-confirmed signal).
    #>
    param(
        [Parameter(Mandatory)] $Ctx,
        [Parameter(Mandatory)][hashtable]$Tenant
    )
    $pstnAvailable = ($Tenant -and $Tenant.ContainsKey('AvailableData') -and
                      @($Tenant.AvailableData) -contains 'PstnData' -and
                      $Tenant.ContainsKey('PstnCallProfile'))
    if ($pstnAvailable) {
        $pstnProfile = $null
        if ($Tenant.PstnCallProfile.ContainsKey($Ctx.UPN)) { $pstnProfile = $Tenant.PstnCallProfile[$Ctx.UPN] }
        # T1 (PR8): the presence signal is now getPstnCalls Total PLUS the Direct Routing
        # count (getDirectRoutingCalls, folded into the same profile entry by
        # PstnCollection.psm1). A Direct-Routing-only phone user has Total=0 but
        # DirectRouting>0 -- their telephony is real PSTN usage that getPstnCalls never sees.
        # An absent DirectRouting key reads as 0 (legacy profiles and every fixture predating
        # this change are unchanged); on a run where the DR fetch failed the key is likewise
        # absent, so evidence gracefully degrades to the getPstnCalls-only figure.
        $cpCount = if ($pstnProfile) { [int]$pstnProfile.Total } else { 0 }
        $drCount = if ($pstnProfile) { [int]$pstnProfile.DirectRouting } else { 0 }
        $callCount = $cpCount + $drCount
        $complete = Test-PstnDataComplete -Tenant $Tenant
        if ($callCount -gt 0) {
            # PRESENCE proves presence regardless of any completeness/loaded flag.
            return @{ Authoritative = $true; HasUsage = $true; CallCount = $callCount; Complete = $complete }
        }
        # ABSENCE (callCount == 0) is authoritative ("confirmed PSTN-silent") ONLY when the
        # FULL PSTN picture was collected: the getPstnCalls (calling-plan) log complete AND
        # the Direct Routing log both loaded and complete (Finding 1, cubic PR #108). A DR
        # fetch that FAILED (not loaded) or TRUNCATED (incomplete) means a Direct Routing
        # call could sit unseen, so a CP-zero user is NOT confirmed-silent -- the RC2
        # discipline (unmeasured data must never render as a measured zero, applied to our
        # own new DR collection) forces the fall-through to the VoIP proxy below.
        # BACK-COMPAT (Test-ExoDataVerified precedent): a tenant that omits
        # PstnDirectRoutingLoaded / PstnDirectRoutingComplete (legacy callers, every fixture
        # predating T1/PR8) is treated as loaded+complete, so behavior is unchanged; the
        # orchestrator always stamps both keys on a real run.
        $drLoaded   = (-not $Tenant.ContainsKey('PstnDirectRoutingLoaded'))   -or ($Tenant.PstnDirectRoutingLoaded   -eq $true)
        $drComplete = (-not $Tenant.ContainsKey('PstnDirectRoutingComplete')) -or ($Tenant.PstnDirectRoutingComplete -ne $false)
        if ($complete -and $drLoaded -and $drComplete) {
            return @{ Authoritative = $true; HasUsage = $false; CallCount = 0; Complete = $complete }
        }
        # Zero rows on an incomplete PSTN picture (truncated CP log, or a DR log that failed
        # or truncated) is not authoritative for absence -- fall through to the VoIP proxy
        # below exactly as if PstnData were unavailable.
    }
    $proxyCount = [int]$Ctx.TeamsCalls
    return @{ Authoritative = $false; HasUsage = ($proxyCount -gt 0); CallCount = $proxyCount; Complete = $true }
}

function Test-HoldsTelephonyLicence {
    <#
    .SYNOPSIS
        Does this account hold a licence that could place or receive PSTN calls at all?
    .DESCRIPTION
        BF-PSTN-UNMEASURED. Test-HasPstnEvidence returns Authoritative=$false both when the
        PSTN log was never collected (no CallRecords.Read.All) and when a Direct Routing
        fetch was incomplete. On those runs "no call evidence" is UNMEASURED, not measured
        silence -- so a live phone line can still reach a Tier-1 full-cost removal.

        Hedging every PSTN-unmeasured account would be wildly disproportionate: on the
        20260831_081535 reference run that is 45 accounts and EUR 10,638.12, because no
        account on a permission-less tenant has PSTN evidence. This predicate narrows the
        hedge to the population where unmeasured data could actually be hiding something:
        an account with NO telephony licence cannot have placed a PSTN call, so no amount
        of missing call data changes its assessment. Measured on the same run: 3 accounts,
        EUR 896.40 -- 8% of the dormancy reclaim rather than 73%.

        Deliberately keyed on the LICENCE, not on UPN naming. A `scanner@` or `printer@`
        account matches the service-account naming pattern but holds no phone plan, and
        hedging it would withhold a real saving for a reason that cannot apply to it.

        MCOEV = Teams Phone Standard, MCOPSTN* = Calling Plans, MCOCAP = Teams Shared
        Devices, PHONESYSTEM_VIRTUALUSER = Resource Account, MCOTEAMS_ESSENTIALS = "Teams
        Phone with Calling Plan" per this repo's own catalogue naming (105-TeamsPhone.ps1
        already treats it as a bundled calling plan). Zero-width characters are stripped
        first, matching Test-CpcEnterpriseSku's idiom.

        MCOSTANDARD is deliberately NOT matched -- Skype for Business Online Plan 2 is not
        a PSTN telephony plan, and the anchored alternation is what keeps it out. Do not
        widen this to a bare '^MCO'.

        -EffectiveSkuSet is REQUIRED for correctness, not a convenience. Teams Phone ships
        bundled inside SPE_E5 and ENTERPRISEPREMIUM (both carry MCOEV in suiteIncludes),
        where the raw SkuList holds only the suite partnumber and a SkuList-only check
        returns $false for a user who genuinely has a phone line. UserContext builds
        EffectiveSkuSet disabled-aware, so a suite whose MCOEV service plan is switched off
        correctly does not count.
    .OUTPUTS
        [bool] -- $true when any held SKU, or any effective service plan, is telephony.
    #>
    [CmdletBinding()]
    param(
        [Parameter()][AllowNull()][string[]]$SkuList,
        [Parameter()][AllowNull()]$EffectiveSkuSet
    )
    # KEEP IN LOCKSTEP with $teamsPhoneSkus / $callingPlanSkus in Initialize-SkuData -- that set
    # is this module's own answer to "is this a phone SKU". TEAMS_PHONE_STANDARD shares
    # no prefix with the others, so a direct holder of that spelling escaped the hedge
    # entirely and could still be reclaimed from unmeasured call data (CodeRabbit, #231).
    # MCOMEETADV belongs here for the same reason even though it places no calls of its
    # own: getPstnCalls folds Audio Conferencing dial-in/dial-out rows (conf_in/conf_out)
    # into the same log (see Test-HasPstnEvidence), so a dial-in-only account's usage is precisely what
    # unmeasured call data hides. The pay-as-you-go calling plan (2026-10-12) shares no
    # MCOPSTN prefix with the other calling plans, so its spelling is its own alternative;
    # tests/Helpers.Tests.ps1's drift guard fails on any set member this regex misses.
    $rx = '^(MCOEV|MCOPSTN|MCOCAP|MCOTEAMS_ESSENTIALS|PHONESYSTEM|TEAMS_PHONE_STANDARD|MCOMEETADV|Microsoft_Teams_Calling_Plan_pay_as_you_go)'
    foreach ($s in @($SkuList)) {
        if ([string]::IsNullOrWhiteSpace($s)) { continue }
        $clean = ($s -replace [char]0x200B, '' -replace [char]0xFEFF, '').Trim()
        if ($clean -match $rx) { return $true }
    }
    if ($null -ne $EffectiveSkuSet) {
        foreach ($p in @($EffectiveSkuSet)) {
            if ([string]::IsNullOrWhiteSpace($p)) { continue }
            $clean = ($p -replace [char]0x200B, '' -replace [char]0xFEFF, '').Trim()
            if ($clean -match $rx) { return $true }
        }
    }
    return $false
}

function Get-PstnUnmeasuredCause {
    <#
    .SYNOPSIS
        Which specific gap made PSTN evidence non-authoritative on this run?
    .DESCRIPTION
        Test-HasPstnEvidence collapses FOUR distinct gaps into a single
        Authoritative=$false, and a card that names the wrong one states something untrue
        about the customer's tenant. The zero path (in Test-HasPstnEvidence) gates on
        three separate flags -- PstnDataComplete for the calling-plan log,
        PstnDirectRoutingLoaded and PstnDirectRoutingComplete for Direct Routing -- plus
        the presence of the PstnData token itself.

        Shared by 030 and 040 rather than duplicated: a private copy in each is exactly
        the drift this repo has been bitten by before.
    .OUTPUTS
        [string] -- a lower-case clause naming the actual gap, for a caller to splice into
        a sentence. Returns '' when evidence IS authoritative and no caveat is warranted.
    #>
    [CmdletBinding()]
    param(
        [Parameter()][AllowNull()][hashtable]$Tenant
    )
    if ($null -eq $Tenant) { return 'PSTN call records were not collected on this run' }

    # MIRROR Test-HasPstnEvidence's gate EXACTLY -- same expressions, same defaults, same
    # helper. This function's whole job is to explain WHY that one returned
    # Authoritative=$false, so any divergence makes the card state something the evidence
    # engine does not believe. A first draft diverged on two of the four terms: it read a
    # MISSING PstnDirectRoutingLoaded key as a gap where production reads it as loaded, and
    # it labelled a token-without-profile tenant "not collected" when records were in fact
    # collected and only the per-user profile was absent. Both would have printed a false
    # statement on a customer card.
    # @() wrap matches production (Test-HasPstnEvidence's $pstnAvailable) -- a single-string AvailableData behaves
    # differently under -contains without it.
    $hasToken   = ($Tenant.ContainsKey('AvailableData') -and (@($Tenant.AvailableData) -contains 'PstnData'))
    if (-not $hasToken) { return 'PSTN call records were not collected on this run' }
    # TENANT-level key. This is "the call map was never attached to this run", which
    # Test-HasPstnEvidence ($pstnAvailable) treats as unavailable -- NOT per-user absence.
    # A user simply MISSING from a present, complete map is confirmed silence
    # (callCount 0 -> Authoritative $true in Test-HasPstnEvidence), and this branch must never claim
    # otherwise. Do not "improve" this to PstnCallProfile.ContainsKey($UPN): that would
    # hedge measured zeros and withhold real savings.
    if (-not $Tenant.ContainsKey('PstnCallProfile')) {
        return 'the PSTN call log was not attached to this run'
    }

    $complete   = Test-PstnDataComplete -Tenant $Tenant
    $drLoaded   = (-not $Tenant.ContainsKey('PstnDirectRoutingLoaded'))   -or ($Tenant.PstnDirectRoutingLoaded   -eq $true)
    $drComplete = (-not $Tenant.ContainsKey('PstnDirectRoutingComplete')) -or ($Tenant.PstnDirectRoutingComplete -ne $false)

    if (-not $complete)   { return 'the calling-plan call log was truncated on this run' }
    if (-not $drLoaded)   { return 'the Direct Routing call log could not be retrieved on this run' }
    if (-not $drComplete) { return 'the Direct Routing call log was incomplete on this run' }
    return ''
}

# Part numbers that give a person a telephone service and are bought beside a license with Teams: Teams Phone in every
# spelling, Teams Phone with a calling plan, Teams Phone Mobile and the Business Voice bundles.
# PHONESYSTEM_VIRTUALUSER (a resource account), Teams Rooms and Teams Shared Devices (MCOCAP) are no personal voice license.
# The first and the last still carry a telephone service of their own: a call queue, an auto attendant or a shared phone.
$script:LoaDeviceVoiceLicensePattern = '^(PHONESYSTEM_VIRTUALUSER|MCOCAP)'
$script:LoaVoiceLicensePattern = '^(MCOEV|TEAMS_PHONE_STANDARD$|MCOTEAMS_ESSENTIALS$|Operator_Connect_Mobile$|BUSINESS_VOICE)'
# The ones shown to carry Phone System. Mobile and Business Voice have no plan data, so they prove a need, never a supply.
$script:LoaPhoneSystemLicensePattern = '^(MCOEV|TEAMS_PHONE_STANDARD$|MCOTEAMS_ESSENTIALS$)'
$script:LoaCallingMinutesPattern = 'CALLING_?MINUTES'
# Suites that include Phone System and have no plan row in the catalogue. They prove a need, never a supply. The student-use A5
# editions are not here: Microsoft's service-plan table lists no MCOEV on them, nor on the G5 without Phone System.
$script:LoaUncataloguedPhoneSuites = @(
    'MICROSOFT_365_E7', 'Microsoft_365_E5', 'SPE_E5_USGOV_GCCHIGH', 'M365_G5_GCC', 'M365_G5_GOV'
    'ENTERPRISEPREMIUM_FACULTY', 'ENTERPRISEPREMIUM_STUDENT', 'ENTERPRISEPREMIUM_GOV', 'ENTERPRISEPREMIUM_NOPSTNCONF_NOPBI_GOV'
)

function Test-LoaLicenseSupplies {
    # Does this license carry Teams (TEAMS1) or Phone System (MCOEV) for a person, by its OWN catalogue row or part number?
    # No alias of the edition: a canonical base says nothing about what this edition holds. A Teams Rooms license never does,
    # except for the room device it is made for (-RoomDevice): there it is the Teams license, and its row says if it has Phone System.
    param([string]$Sku, [ValidateSet('TEAMS1', 'MCOEV')][string]$Token, [AllowNull()] $SkuData, [switch]$RoomDevice)
    if (-not $Sku) { return $false }
    if (Test-SkuIsTeamsRoomsLicense -Sku $Sku) {
        if (-not $RoomDevice) { return $false }
        if ($Token -eq 'TEAMS1') { return $true }
    }
    if ($Token -eq 'MCOEV' -and $Sku -match $script:LoaPhoneSystemLicensePattern) { return $true }
    if ($Token -eq 'TEAMS1') { return (Test-SkuListHasTeamsBase -SkuList @($Sku) -SkuData $SkuData) }
    $rows = Get-LoaDlpValue -Source $SkuData -Name 'SuiteIncludes'
    return [bool]($rows -and $rows.ContainsKey($Sku) -and @($rows[$Sku]) -contains $Token)
}

function Test-LoaTelephoneZeroProven {
    # A proven zero needs the call data, all three completeness flags explicitly true and an authoritative zero.
    # Test-HasPstnEvidence alone reads a missing flag as complete, and its Complete is true on the proxy as well.
    param([Parameter(Mandatory)][hashtable]$Tenant, [Parameter(Mandatory)] $Evidence)
    $flagsTrue = @('PstnDataComplete', 'PstnDirectRoutingLoaded', 'PstnDirectRoutingComplete' | Where-Object { $Tenant[$_] -is [bool] -and $Tenant[$_] }).Count -eq 3
    return [bool]($flagsTrue -and $Tenant['PstnCallProfile'] -is [System.Collections.IDictionary] -and
        $Evidence.Authoritative -and $Evidence.Complete -and -not $Evidence.HasUsage -and $Evidence.CallCount -eq 0)
}

# The four values of the 'Telephone Activity Evidence' column (owner decision 2026-12-15). TargetLicense compares them exactly.
$script:LoaTelephoneEvidenceLabels = @{
    Calls = 'Calls recorded'; Zero = "No calls recorded $([char]0x2014) complete"; Incomplete = 'Incomplete'; None = 'Not collected'
}

function Get-LoaTelephoneActivityEvidence {
    <#
    .SYNOPSIS
        The 'Telephone Activity Evidence' CSV cell of one account: what the PSTN and Direct Routing logs show.
    .DESCRIPTION
        A recorded call counts on a partial log too. A zero is written only where it is proven (Test-LoaTelephoneZeroProven).
        Calls between Teams users are no telephone calls and are not read.
    #>
    param([Parameter(Mandatory)] $Ctx, [Parameter(Mandatory)][hashtable]$Tenant)
    $evidence = Test-HasPstnEvidence -Ctx $Ctx -Tenant $Tenant
    if ($evidence.Authoritative -and $evidence.HasUsage) { return $script:LoaTelephoneEvidenceLabels.Calls }
    if (Test-LoaTelephoneZeroProven -Tenant $Tenant -Evidence $evidence) { return $script:LoaTelephoneEvidenceLabels.Zero }
    if (@($Tenant['AvailableData']) -contains 'PstnData' -or $Tenant['PstnDirectRoutingLoaded'] -eq $true) { return $script:LoaTelephoneEvidenceLabels.Incomplete }
    return $script:LoaTelephoneEvidenceLabels.None
}

function Get-LoaTeamsPhoneExportGate {
    <#
    .SYNOPSIS
        Get-LoaTeamsPhoneGate for a row of the export: may the base license be replaced by this target?
    .DESCRIPTION
        The same rule, fed from three cells. Evidence is the 'Telephone Activity Evidence' cell: any other text than the four
        labels, a blank cell and an export without the column read as not collected, never as a zero. DisabledPlans is the
        'Disabled Plans' cell ($null: no such column). The export does not say on WHICH license a plan is off: where one held license
        carries it, it is that one; otherwise, or where another card already removes a license (-OthersLeave), no license that stays
        counts as a supplier.
    #>
    param(
        [AllowEmptyCollection()][string[]]$HeldSkus = @(), [string]$BaseSku, [string]$TargetSku,
        [AllowNull()][AllowEmptyString()][string]$Evidence, [AllowNull()] $DisabledPlans, [switch]$OthersLeave, [AllowNull()] $SkuData
    )
    $upn = 'row'
    $tenant = @{ SkuData = $SkuData; AvailableData = [string[]]@(); PstnCallProfile = @{} }
    if ($Evidence -ceq $script:LoaTelephoneEvidenceLabels.Calls -or $Evidence -ceq $script:LoaTelephoneEvidenceLabels.Zero) {
        $tenant.AvailableData = [string[]]@('PstnData')
        $tenant.PstnDataComplete = $true; $tenant.PstnDirectRoutingLoaded = $true; $tenant.PstnDirectRoutingComplete = $true
        if ($Evidence -ceq $script:LoaTelephoneEvidenceLabels.Calls) { $tenant.PstnCallProfile = @{ $upn = @{ Total = 1; DirectRouting = 0 } } }
    }
    if (-not $OthersLeave -and $null -ne $DisabledPlans) {
        $off = @{}; $attributed = $true
        foreach ($token in @('TEAMS1', 'MCOEV' | Where-Object { "$DisabledPlans" -match "(^|;)\s*$_\s*(;|$)" })) {
            $carriers = @($HeldSkus | Where-Object { Test-LoaLicenseSupplies -Sku $_ -Token $token -SkuData $SkuData })
            if ($carriers.Count -eq 1) { $off[$carriers[0]] = [string[]]@(@($off[$carriers[0]] | Where-Object { $_ }) + $token) } else { $attributed = $false }
        }
        if ($attributed) { $tenant.UserDisabledPlansMap = @{}; $tenant.UserLicenseOffTokensMap = $(if ($off.Count) { @{ $upn = $off } } else { @{} }) }
    }
    $ctx = [pscustomobject]@{ UPN = $upn; SkuList = [string[]]$HeldSkus; TeamsCalls = 0; IsRoomOrEquipment = $false }
    return Get-LoaTeamsPhoneGate -Ctx $ctx -Tenant $tenant -PriorResults @{} -RemovedSkus @($BaseSku) -TargetSkus @($TargetSku)
}

function Get-LoaTeamsPhoneGate {
    <#
    .SYNOPSIS
        Whether a change may take Teams or Phone System away from an account, and the words (audit finding 32).
    .DESCRIPTION
        Teams Phone needs a license with Teams AND Phone System. RemovedSkus is what the card takes away, TargetSkus what it
        puts in place. State, first match wins:
        - None:  no voice license is held, or the only one is an E5 whose own Phone System plan is shown to be switched off,
                 with no recorded call and no calling plan.
        - Calls / Held, before anything else: the change takes away the license of a resource account (call queue, auto
                 attendant) or of a shared phone, or a calling plan while calls were recorded. Nothing can replace those. Blocked.
        - Kept:  Teams and Phone System are both shown to remain.
        - Calls: built-in Phone System would be lost or cut off, and a PSTN or Direct Routing call was recorded (a partial log
                 proves a call, never the absence of one). Blocked.
        - Held:  a separate voice license is held; or a calling plan sits beside the built-in Phone System; or no call was
                 seen and the logs do not prove a zero. Blocked.
        - Quiet: built-in Phone System only, and a proven zero. The caller may book, at Review, with Note.
        The need is read from every license held: an earlier card that claims the Teams Phone license removes a supplier, not
        the need. A license remains only when this card does not remove it, no earlier booked card claims it, both
        switched-off-plan maps were read and its own plan is not off; anything unknown counts as not shown.
        A Teams Rooms license is a supplier on a room or equipment account only. A proven zero: Test-LoaTelephoneZeroProven.
        Sign-in being blocked is no evidence that a telephone service has ended (owner, 2026-12-15), so it is not read.
        Note starts with a space and is '' for None and Kept. CallsRecorded and CallCount are set in every state.
    #>
    param(
        [Parameter(Mandatory)] $Ctx,
        [Parameter(Mandatory)][hashtable]$Tenant,
        [AllowNull()] $PriorResults,
        [AllowEmptyCollection()][AllowNull()][string[]]$RemovedSkus = @(),
        [AllowEmptyCollection()][AllowNull()][string[]]$TargetSkus = @()
    )
    $clean = { param($Names) @($Names | ForEach-Object { ("$_" -replace '[\u200B\uFEFF]', '').Trim() } | Where-Object { $_ }) }
    $held = & $clean $Ctx.SkuList
    $removed = & $clean $RemovedSkus
    $targets = & $clean $TargetSkus
    $skuData = Get-LoaDlpValue -Source $Tenant -Name 'SkuData'
    $evidence = Test-HasPstnEvidence -Ctx $Ctx -Tenant $Tenant
    $calls = [bool]($evidence.Authoritative -and $evidence.HasUsage)
    $answer = @{ State = 'None'; Blocked = $false; CallsRecorded = $calls; CallCount = $(if ($calls) { [int]$evidence.CallCount } else { 0 }); Note = '' }
    $verify = 'Verify the telephone service of this account first.'

    $separate = @($held | Where-Object { $_ -match $script:LoaVoiceLicensePattern })
    $builtIn = @($held | Where-Object { $_ -notin $separate -and ($_ -in $script:LoaUncataloguedPhoneSuites -or (Test-LoaLicenseSupplies -Sku $_ -Token 'MCOEV' -SkuData $skuData)) })
    $callingSet = Get-LoaDlpValue -Source $skuData -Name 'CallingPlanSkus'
    $plans = @($held | Where-Object { ($callingSet -and $callingSet.Contains($_)) -or $_ -like 'MCOPSTN*' -or $_ -match $script:LoaCallingMinutesPattern })
    $ending = @($held | Where-Object { $_ -in $removed -and ($_ -match $script:LoaDeviceVoiceLicensePattern -or ($calls -and $separate.Count -eq 0 -and $builtIn.Count -eq 0 -and $_ -in $plans)) })
    if ($ending.Count -gt 0) {
        $answer.State = if ($calls) { 'Calls' } else { 'Held' }; $answer.Blocked = $true
        $serves = if (@($ending | Where-Object { $_ -match $script:LoaDeviceVoiceLicensePattern }).Count -gt 0) { ', which serves a call queue, an auto attendant or a shared phone' } else { '' }
        $answer.Note = "$(if ($calls) { ' Telephone calls were recorded for this account.' }) The change would remove $(Format-LicenseNameList -Skus $ending)$serves. $verify"
        return $answer
    }
    $mapsRead = (Get-LoaDlpValue -Source $Tenant -Name 'UserDisabledPlansMap') -is [System.Collections.IDictionary] -and
                (Get-LoaDlpValue -Source $Tenant -Name 'UserLicenseOffTokensMap') -is [System.Collections.IDictionary]
    $off = if ($mapsRead) { Get-LoaUserLicenseOffEntry -Ctx $Ctx -Tenant $Tenant } else { $null }
    $isOff = { param([string]$Sku, [string]$Token) [bool]($off -and $off.Contains($Sku) -and @($off[$Sku]) -contains $Token) }
    if ($separate.Count -eq 0 -and $plans.Count -eq 0 -and -not $calls) {
        $builtIn = @($builtIn | Where-Object { -not (& $isOff $_ 'MCOEV') })
    }
    if ($separate.Count -eq 0 -and $builtIn.Count -eq 0) { return $answer }

    # Assigned before use: the helper returns the set behind a unary comma.
    $claimedRaw = Get-PriorClaimedSkus -PriorResults $(if ($null -eq $PriorResults) { @{} } else { $PriorResults })
    $claimed = & $clean $claimedRaw
    $staying = @(if ($mapsRead) { $held | Where-Object { $_ -notin $removed -and $_ -notin $claimed } })
    $remains = @{}
    $room = [bool]$Ctx.IsRoomOrEquipment
    foreach ($token in 'TEAMS1', 'MCOEV') {
        $remains[$token] = @($targets | Where-Object { Test-LoaLicenseSupplies -Sku $_ -Token $token -SkuData $skuData }).Count -gt 0 -or
            @($staying | Where-Object { (Test-LoaLicenseSupplies -Sku $_ -Token $token -SkuData $skuData -RoomDevice:$room) -and -not (& $isOff $_ $token) }).Count -gt 0
    }
    if ($remains['TEAMS1'] -and $remains['MCOEV']) { $answer.State = 'Kept'; return $answer }

    $lost = if (-not $remains['TEAMS1'] -and -not $remains['MCOEV']) { 'Teams or Phone System' } elseif (-not $remains['TEAMS1']) { 'Teams' } else { 'Phone System' }
    $after = "After this change no license on the account is shown to keep $lost, which the telephone service needs."
    $suiteFact = if ($builtIn.Count -eq 0) { '' } else { "$(Format-LicenseNameList -Skus $builtIn) $(if ($builtIn.Count -eq 1) { 'includes' } else { 'include' }) Phone System" }
    if ($builtIn.Count -gt 0 -and $calls) {
        $answer.State = 'Calls'; $answer.Blocked = $true
        $answer.Note = " Telephone calls were recorded for this account, and $suiteFact. $after $verify"
        return $answer
    }
    if ($separate.Count -gt 0) {
        $answer.State = 'Held'; $answer.Blocked = $true
        $answer.Note = " The account holds $(Format-LicenseNameList -Skus $separate). $after $verify"
        return $answer
    }
    if ($plans.Count -gt 0) {
        $answer.State = 'Held'; $answer.Blocked = $true
        $extra = @($plans | Where-Object { $_ -notin $builtIn })
        $minutesFact = if ($extra.Count -gt 0) { ", and this account also holds $(Format-LicenseNameList -Skus $extra)" }
            elseif ($plans.Count -eq $builtIn.Count) { ' and calling minutes' }
            else { ", and $(Format-LicenseNameList -Skus $plans) $(if ($plans.Count -eq 1) { 'includes' } else { 'include' }) calling minutes" }
        $answer.Note = " $suiteFact$minutesFact. $after $verify"
        return $answer
    }
    if (-not (Test-LoaTelephoneZeroProven -Tenant $Tenant -Evidence $evidence)) {
        $cause = Get-PstnUnmeasuredCause -Tenant $Tenant
        if (-not $cause) { $cause = 'the call records are not shown to be complete' }
        $answer.State = 'Held'; $answer.Blocked = $true
        $answer.Note = " $suiteFact. No PSTN or Direct Routing calls were seen, but $cause, so calls cannot be ruled out. $after $verify"
        return $answer
    }
    $answer.State = 'Quiet'
    # The owner's sentence, word for word: the two sentences of 2026-12-14 joined into one on 2026-12-18, so that the note is one bullet.
    $answer.Note = ' No PSTN or Direct Routing calls were recorded during the period checked, so before switching verify that no assigned telephone number or operational phone service depends on Teams.'
    return $answer
}

function Set-LoaTeamsPhoneHold {
    <#
    .SYNOPSIS
        Turns a card into one held over the telephone service: Tier 2, Review, EUR 0, not for remediation (finding 32).
    .DESCRIPTION
        Tier 2 is not a detail: the row builder fills a Tier-1 zero with the whole annual cost. The card claims no license and
        names no swap target, so later cards read the licenses as staying. The caller writes the text, which quotes no saving.
    #>
    param([Parameter(Mandatory)] $Rec, [AllowEmptyCollection()][string[]]$RemovedSkus = @())
    $Rec.Savings = [decimal]0
    $Rec.Confidence = 'Review'
    $Rec.Tier = 2
    foreach ($key in 'FlaggedSkus', 'SwapTargetSku', 'WholeStackRemovedSkus', 'ExchangeTargetSkus', 'HoldBlocked', 'RightSizeTargetSku', 'ClaimsUnassessedCost') { [void]$Rec.Metadata.Remove($key) }
    $Rec.Metadata['RemediationIneligible'] = $true
    $Rec.Metadata['TeamsPhoneBlockedSkus'] = [string[]]@($RemovedSkus)
    # The license stays, so cards that keep it may speak: Test-SharedMbxConversionClaimed reads a conversion without this marker as still proposed.
    if ($Rec.Tag -eq 'SHARED_MBX_CANDIDATE') { $Rec.Metadata['ConversionBlocked'] = $true }
}

function Set-LoaAdminEvidenceHold {
    <#
    .SYNOPSIS
        Holds a booked 040 card, and 030's shared-mailbox conversion, on an account whose admin status this run could not confirm (audit finding 07;
        owner ruling 2026-12-18). Called by Invoke-Scenarios for every card.
    .DESCRIPTION
        Those are the cards of 030 and 040 that read IsAdmin: 040 books an admin's dormancy on another card with other advice, and neither file offers
        an admin's mailbox for conversion. Withdrawing them would hand the seat to a later removal card, so they stay as a hold: Tier 2, Review, EUR 0,
        no license claimed, not for remediation. Tier 2 is not a detail: the row builder fills a Tier-1 zero with the whole annual cost. A card that
        books nothing, a known admin and an account whose role evidence is complete are left exactly as they were.
    .PARAMETER ScenarioTag
        The tag of the scenario that produced the card (its definition's Tag), which tells 040's cards from another file's with the same tag.
    #>
    param([Parameter(Mandatory)] $Rec, [Parameter(Mandatory)] $Ctx, [string]$ScenarioTag = '')
    if ($Rec.Savings -le 0 -or $Ctx.IsAdmin -or -not (Test-LoaAdminStatusUnresolved -Ctx $Ctx)) { return }
    $reads = ($ScenarioTag -eq 'DORMANT') -or ($ScenarioTag -eq 'NEVER_SIGNED_IN' -and $Rec.Tag -eq 'SHARED_MBX_CANDIDATE')
    if (-not $reads) { return }
    $Rec.Savings = [decimal]0
    $Rec.Confidence = 'Review'
    $Rec.Tier = 2
    foreach ($key in 'FlaggedSkus', 'SwapTargetSku', 'WholeStackRemovedSkus', 'ExchangeTargetSkus', 'HoldBlocked', 'RightSizeTargetSku', 'ClaimsUnassessedCost') { [void]$Rec.Metadata.Remove($key) }
    $Rec.Metadata['RemediationIneligible'] = $true
    $Rec.Metadata['AdminEvidenceHeld'] = $true
    # The license stays, so cards that keep it may speak: Test-SharedMbxConversionClaimed reads a conversion without this marker as still proposed.
    if ($Rec.Tag -eq 'SHARED_MBX_CANDIDATE') { $Rec.Metadata['ConversionBlocked'] = $true }
    $Rec.Text = 'This change is not proposed while the following is open. This run could not confirm whether the account holds an administrator role, because the admin role membership was not read completely. Verify the role assignments of this account first.'
}

function Get-LoaRemovalGate {
    <#
    .SYNOPSIS
        Both questions of a card that removes or replaces licenses: the Exchange DLP right (finding 37) and the telephone
        service (finding 32).
    .DESCRIPTION
        Without TargetSkus the licenses simply go (Get-LoaExchangeDlpRemovalGate); with them it is a move
        (Get-LoaExchangeDlpMoveGate). Blocked is either answer and Note holds the sentences of both. DlpBlocked and Phone keep
        the two apart: wording about Exchange plans belongs to the first alone, and a dead account is an exception to the first
        alone.
    #>
    param(
        [Parameter(Mandatory)] $Ctx,
        [AllowNull()] $Tenant,
        [AllowNull()] $PriorResults,
        [AllowEmptyCollection()][string[]]$RemovedSkus = @(),
        [AllowEmptyCollection()][string[]]$TargetSkus = @(),
        [switch]$StaysInUse
    )
    if ($null -eq $Tenant) { $Tenant = @{} }   # no audit context, so no license catalogue: Phone System inside most suites is then not recognised
    $dlp = if ($TargetSkus.Count -gt 0) {
        Get-LoaExchangeDlpMoveGate -Ctx $Ctx -Tenant $Tenant -PriorResults $PriorResults -RemovedSkus $RemovedSkus -TargetSkus $TargetSkus
    } else {
        Get-LoaExchangeDlpRemovalGate -Ctx $Ctx -Tenant $Tenant -PriorResults $PriorResults -RemovedSkus $RemovedSkus -StaysInUse:$StaysInUse
    }
    return Join-LoaRemovalGate -Dlp $dlp -Phone (Get-LoaTeamsPhoneGate -Ctx $Ctx -Tenant $Tenant -PriorResults $PriorResults -RemovedSkus $RemovedSkus -TargetSkus $TargetSkus)
}

function Join-LoaRemovalGate {
    # One answer from the two gates; see Get-LoaRemovalGate.
    param([Parameter(Mandatory)] $Dlp, [Parameter(Mandatory)] $Phone)
    return @{
        Blocked = [bool]($Dlp.Blocked -or $Phone.Blocked); DlpBlocked = [bool]$Dlp.Blocked; Phone = $Phone
        DlpNote = "$($Dlp.Note)"; State = $Dlp.State; Survivors = $Dlp.Survivors
        # On a held card only the question that blocks speaks; an answered one adds nothing to "not proposed while this is open".
        Note = if ($Phone.Blocked) { "$(if ($Dlp.Blocked) { $Dlp.Note })$($Phone.Note)" } else { "$($Dlp.Note)" }
    }
}

function Set-LoaRemovalHold {
    # Set-LoaExchangeDlpRemovalHold for a joined gate: the same text rule, and a marker only for the question that blocks.
    param(
        [Parameter(Mandatory)] $Rec, [Parameter(Mandatory)] $Gate, [AllowEmptyCollection()][string[]]$RemovedSkus = @(),
        [Parameter(Mandatory)][string]$Lead, [string]$Keep = '', [string]$Proposal = 'Removing the license'
    )
    Set-LoaExchangeDlpRemovalHold -Rec $Rec -Gate $Gate -RemovedSkus $RemovedSkus -Lead $Lead -Keep $Keep -Proposal $Proposal
    if (-not $Gate.DlpBlocked) { [void]$Rec.Metadata.Remove('ExchangeDlpBlockedSkus') }
    if ($Gate.Phone.Blocked) { Set-LoaTeamsPhoneHold -Rec $Rec -RemovedSkus $RemovedSkus }
}

function Add-LoaTeamsPhoneVerifyNote {
    # A booked card on a quiet E5-class suite: Review, with the owner's sentence (one sentence, so one bullet). It goes in front of the first callout
    # or closing money sentence, because the dashboards lift the one out of the bullets and read the amount from the other.
    param([Parameter(Mandatory)] $Rec, [Parameter(Mandatory)] $Gate)
    if ($Gate.State -ne 'Quiet' -or $Rec.Savings -le 0 -or $Rec.Text.Contains($Gate.Note.Trim())) { return }
    $Rec.Confidence = 'Review'
    $mark = [regex]::Match($Rec.Text, ' (IMPORTANT: |CAUTION: |NOTE: |Potential (annual )?savings: )')
    $Rec.Text = if ($mark.Success) { $Rec.Text.Insert($mark.Index, $Gate.Note) } else { $Rec.Text.TrimEnd() + $Gate.Note }
}

# The cards whose telephone question is the same on every arm: $true, all licenses of the account go; $false, the ones it claims.
$script:LoaPhoneRemovalCardTags = @{
    DISABLED_ACCOUNT = $true; DISABLED_ACCOUNT_REVIEW = $true; INACTIVE_HOLD = $true; DISABLED_SHARED_MAILBOX = $true
    SHARED_MAILBOX = $true; SHARED_MAILBOX_RETAIN = $true; NON_HUMAN_PREMIUM = $true
    NEVER_SIGNED_IN = $true; DORMANT = $true; DORMANT_ADMIN = $true; AUTOMATION_ACCOUNT = $true; SHARED_MBX_CANDIDATE = $true
    NO_ACTIVITY = $true; BACKGROUND_SYNC = $true; GUEST_REVIEW = $true
    FRONTLINE = $false; FRONTLINE_RESCUE = $false
}

function Add-LoaTeamsPhoneRemovalNote {
    <#
    .SYNOPSIS
        The telephone part every removal card shares (finding 32), called by Invoke-Scenarios for each card.
    .DESCRIPTION
        A booked card on a quiet suite goes to Review with the request to verify the number. A card that removes everything and
        books nothing gets the gate's sentence and leaves the remediation package where the telephone service would end. The
        booked arms are held by their own scenarios, which know the facts to keep. For the tags marked $true above, one that
        still carries a saving when it arrives here is held, with the bare reason. Not covered here: a right-size card and 080 (each asks its own gate with its
        target) and 160 (it removes the licenses a room does not need, not the whole list).
    #>
    param([Parameter(Mandatory)] $Rec, [Parameter(Mandatory)] $Ctx, [AllowNull()] $Tenant, [AllowNull()] $PriorResults)
    if (-not $Tenant -or -not $script:LoaPhoneRemovalCardTags.ContainsKey("$($Rec.Tag)") -or $Rec.Metadata.ContainsKey('TeamsPhoneBlockedSkus')) { return }
    if ($Rec.Metadata.ContainsKey('NoActRightsizeSave') -or $Rec.Metadata.ContainsKey('RightSizeTargetSku')) { return }
    $all = $script:LoaPhoneRemovalCardTags["$($Rec.Tag)"]
    $removed = @(if ($all) { $Ctx.SkuList } else { $Rec.Metadata['FlaggedSkus'] }) | Where-Object { $_ }
    if (@($removed).Count -eq 0) { return }
    $gate = Get-LoaTeamsPhoneGate -Ctx $Ctx -Tenant $Tenant -PriorResults $PriorResults -RemovedSkus @($removed)
    if ($gate.State -eq 'Quiet') { Add-LoaTeamsPhoneVerifyNote -Rec $Rec -Gate $gate; return }
    if (-not $all -or -not $gate.Blocked) { return }
    if ($Rec.Savings -gt 0) {
        $Rec.Text = "Removing the license is not proposed while this is open.$($gate.Note)"
    } else {
        # Such a card may propose no change, so the sentence speaks of the licenses and not of a change.
        $Rec.Text = $Rec.Text.TrimEnd() + $gate.Note.Replace(' After this change no license on the account is shown to keep ', ' Without its licenses the account has nothing shown to keep ').Replace(' The change would remove ', ' The account holds ')
    }
    Set-LoaTeamsPhoneHold -Rec $Rec -RemovedSkus @($removed)
}

function Get-ComplianceNettingAddon {
    <#
    .SYNOPSIS
        RC5 single source of truth for the monthly price + dependency label of the
        compliance/security legs that a suite downgrade or license removal would strip:
        Conditional Access == Microsoft Entra ID P1 (AAD_PREMIUM) and Defender for
        Office 365 Plan 1 (ATP_ENTERPRISE / MDO P1). Callers own the GATING (which legs
        apply for this user/branch); this centralizes only the price literal and the
        wording, so no caller re-introduces the historical wrong-product drift
        (255 previously priced MDE_LITE / Defender for Endpoint instead of ATP_ENTERPRISE).
        The MDO leg is priced as ATP_ENTERPRISE consistently with 080/110/130/205/271/
        030/040/050/125/135/275/285/255/260.
    .OUTPUTS
        Hashtable @{ MonthlyAddon = [decimal]; DepParts = [string[]] } -- DepParts in
        CA-then-MDO order. MonthlyAddon is always a typed [decimal] (including 0) so a
        caller's [math]::Max([decimal]0, ...) keeps the decimal overload.
    #>
    param(
        [bool]$AddCaLeg,
        [bool]$AddMdoLeg
    )
    [decimal]$monthly = 0
    $parts = [System.Collections.Generic.List[string]]::new()
    if ($AddCaLeg) {
        $monthly += Get-SkuMonthlyPrice 'AAD_PREMIUM'
        [void]$parts.Add('Conditional Access (Entra ID P1)')
    }
    if ($AddMdoLeg) {
        $monthly += Get-SkuMonthlyPrice 'ATP_ENTERPRISE'
        [void]$parts.Add('Defender for Office 365 coverage (MDO P1)')
    }
    return @{ MonthlyAddon = $monthly; DepParts = $parts.ToArray() }
}

function Get-MailboxQuotaGB {
    <#
    .SYNOPSIS
        Resolves the licensed primary-mailbox quota (GB) for a held SKU list, honoring
        per-suite overrides (e.g. the Business family's 100 GB summer 2026 packaging
        bump). Default 50 GB when SkuData carries no override for any held SKU.
    #>
    param([hashtable]$SkuData, [string[]]$Skus, [int]$DefaultGB = 50)
    $quotaGB = $DefaultGB
    if ($SkuData -and $SkuData.ContainsKey('MailboxQuotaOverrideGB') -and $SkuData.MailboxQuotaOverrideGB) {
        $overrides = $SkuData.MailboxQuotaOverrideGB
        foreach ($sku in $Skus) {
            if ($overrides.ContainsKey($sku) -and [int]$overrides[$sku] -gt $quotaGB) { $quotaGB = [int]$overrides[$sku] }
        }
    }
    return $quotaGB
}

function Get-LoaPaidPool {
    <#
    .SYNOPSIS
        The unassigned seats of one licence that are SHOWN to be paid -- the one reader behind the unassigned-licence pool.
    .DESCRIPTION
        An unassigned trial seat costs nothing, so a pool priced on every unassigned seat books money nobody pays. With P
        paid seats and C assigned ones, at least min(max(0, available), max(0, P - C)) paid seats are unassigned, whatever
        mix of paid and trial seats the assigned ones are. Two sources, one answer:
          -Subscription  the lifecycle entry of the Graph inventory (SkuInventory's LkpSubscription), or $null. The split is
                         Verified when the whole subscription list was read, every active subscription says paid or trial,
                         and the two add up to the licence's seats.
          -InventoryRow  a row of M365_SkuInventory_*.csv. With a 'Seat Split' column the same facts are read back. An
                         older file has no such column: a row with a live subscription and 'Is Trial' False has no trial
                         seat to leave out (AllPaidExport); anything else is Unverified.
        A split that is not shown is Unverified and counts NO seat. The physical count is returned beside it, so a caller
        can name what it left out.
    .OUTPUTS
        PSCustomObject: Available (seats minus assigned seats, may be negative), PaidAvailable, NotCounted, Split
        ('Verified' | 'AllPaidExport' | 'Unverified'), PaidSeats and TrialSeats ($null unless Verified), PaidRenewal (the
        paid renewal date as the source writes it, or $null).
    #>
    [CmdletBinding(DefaultParameterSetName = 'Inventory')]
    param(
        [Parameter(Mandatory, ParameterSetName = 'Inventory')][int]$Total,
        [Parameter(Mandatory, ParameterSetName = 'Inventory')][int]$Consumed,
        [Parameter(ParameterSetName = 'Inventory')][AllowNull()]$Subscription,
        [Parameter(Mandatory, ParameterSetName = 'Export')]$InventoryRow
    )
    $split = 'Unverified'
    $paid = $null
    $trial = $null
    $renewal = $null
    $assigned = $Consumed
    $liveStates = @('Enabled', 'Active', 'Warning')
    if ($PSCmdlet.ParameterSetName -eq 'Inventory') {
        $available = $Total - $Consumed
        if ($Subscription -is [System.Collections.IDictionary] -and $Subscription['ListComplete'] -eq $true -and
            $null -ne $Subscription['PaidLicenses'] -and $Subscription['UnclassifiedSubscriptions'] -eq 0 -and
            ([int]$Subscription['PaidLicenses'] + [int]$Subscription['TrialLicenses']) -eq $Total) {
            $split = 'Verified'
            $paid = [int]$Subscription['PaidLicenses']
            $trial = [int]$Subscription['TrialLicenses']
            $renewal = $Subscription['PaidNextLifecycle']
        }
    } else {
        $cells = $InventoryRow.PSObject.Properties
        $available = 0
        if ($null -ne $cells['Available']) { [void][int]::TryParse(("$($cells['Available'].Value)" -replace '[^-\d]', ''), [ref]$available) }
        if ($null -ne $cells['Seat Split']) {
            # Digits only: a blank, a negative or any other text leaves the count unread.
            $counts = @{}
            foreach ($name in 'Total', 'ConsumedUnits', 'Paid Seats', 'Trial Seats') {
                $number = 0
                if ($null -ne $cells[$name] -and [int]::TryParse("$($cells[$name].Value)", [System.Globalization.NumberStyles]::None,
                        [System.Globalization.CultureInfo]::InvariantCulture, [ref]$number)) { $counts[$name] = $number }
            }
            if ("$($cells['Seat Split'].Value)" -eq 'Verified' -and $counts.Count -eq 4 -and
                ($counts['Paid Seats'] + $counts['Trial Seats']) -eq $counts['Total'] -and
                ($counts['Total'] - $counts['ConsumedUnits']) -eq $available) {
                $split = 'Verified'
                $paid = $counts['Paid Seats']
                $trial = $counts['Trial Seats']
                $assigned = $counts['ConsumedUnits']
                if ($null -ne $cells['Paid Next Lifecycle Date']) { $renewal = "$($cells['Paid Next Lifecycle Date'].Value)" }
            }
        } elseif ($null -ne $cells['Is Trial'] -and "$($cells['Is Trial'].Value)" -eq 'False' -and
            $null -ne $cells['Subscription Status'] -and "$($cells['Subscription Status'].Value)" -in $liveStates) {
            $split = 'AllPaidExport'
            if ($null -ne $cells['Next Lifecycle Date']) { $renewal = "$($cells['Next Lifecycle Date'].Value)" }
        }
    }
    $physical = [math]::Max(0, $available)
    $counted = switch ($split) {
        'Verified' { [math]::Max(0, [math]::Min($available, $paid - $assigned)) }
        'AllPaidExport' { $physical }
        default { 0 }
    }
    return [PSCustomObject]@{
        Available     = $available
        PaidAvailable = [int]$counted
        NotCounted    = [int]($physical - $counted)
        Split         = $split
        PaidSeats     = $paid
        TrialSeats    = $trial
        PaidRenewal   = if ($renewal) { $renewal } else { $null }
    }
}

function Test-SkuIsPerServerLicense {
    <#
    .SYNOPSIS
        True for a SKU that is licensed per onboarded server, not per user.
    .DESCRIPTION
        Microsoft's licensing guide: Microsoft Defender for Endpoint for servers needs a
        "Separate license required for each OSE (e.g., servers or virtual machines)". Graph lists
        the SKU with appliesTo = User, but onboarded servers do not consume user assignments, so
        its consumedUnits stays 0 however many servers it covers: an unassigned-seat figure on it
        is no evidence of waste (owner decision, 2026-10-01). The three unassigned-seat pool
        computations (SummaryEngine's exec rows and narrative summary, RemediationEngine's
        true-down package) skip it, and the narrative summary names it on its own line.
        Literal list on purpose: the catalogue carries no per-server flag, and no other partnumber
        in it is a per-server product (checked 2026-10-01). Never invent one.
    #>
    param([AllowNull()][AllowEmptyString()][string]$Sku)
    $clean = ("$Sku" -replace '[\u200B\uFEFF]', '').Trim()
    return ($clean -in @('MDATP_Server'))
}

# THE ONE set of Teams Rooms part numbers: every catalogue part number whose display name says Teams Rooms (twelve, read off M365SkuData.json skuFriendlyNames on 2026-11-21).
# The one source for ONE question -- which part numbers ARE Teams Rooms licences -- for scenario 070's guard and the two survivor readers (they ask Test-SkuIsTeamsRoomsLicense).
# Two other lists answer DIFFERENT questions and stay: Get-TeamsRoomsBasicOpportunity's Pro and Basic lists (the Pro-to-Basic saving) and scenario 160's room-permitted patterns.
# Teams Shared Devices (MCOCAP, MCOCAP_FACULTY, MCOCAP_GOV) is another product, NOT in the set. Case-insensitive. tests/Scenario070Order.Tests.ps1 (test D) pins this literal.
$script:TeamsRoomsLicenseSkus = [System.Collections.Generic.HashSet[string]]::new([string[]]@(
        'Microsoft_Teams_Rooms_Pro', 'Microsoft_Teams_Rooms_Pro_without_Audio_Conferencing',
        'Microsoft_Teams_Rooms_Pro_FAC', 'Microsoft_Teams_Rooms_Pro_GCC',
        'Microsoft_Teams_Rooms_Basic', 'Microsoft_Teams_Rooms_Basic_without_Audio_Conferencing',
        'Microsoft_Teams_Rooms_Basic_FAC', 'MEETING_ROOM', 'MEETING_ROOM_NOAUDIOCONF',
        'MEETING_ROOM_GOV', 'MEETING_ROOM_GOV_NOAUDIOCONF', 'MTR_PREM'
    ), [StringComparer]::OrdinalIgnoreCase)

function Test-SkuIsTeamsRoomsLicense {
    <#
    .SYNOPSIS
        True when the licence is a Teams Rooms licence: a licence for a shared meeting-room DEVICE, not for a person. Returns [bool].
    .DESCRIPTION
        2026-11-21. Microsoft's Teams Rooms licensing page (learn.microsoft.com/microsoftteams/rooms/rooms-licensing, read 2026-11-21) says a shared meeting
        device needs a Teams Rooms licence and that enterprise per-user Microsoft 365 suite licences are not authorized for use on one: the licence belongs to
        the DEVICE. The catalogue has a row for three of the twelve spellings, and those rows name plans that Microsoft 365 E5 carries too -- Teams Rooms Pro
        and Premium: Teams Phone, Audio Conferencing, Intune and Entra ID P1; Teams Rooms Standard: Teams Phone, Audio Conferencing and Intune among them, and
        no Entra ID P1; the other nine spellings have no row (read 2026-11-21) -- and the readers that ask this question do it so that none of them reads
        those plans as a person's:
          * scenario 070 puts a Teams Rooms licence forward as a duplicate only beside another Teams Rooms licence;
          * Test-ComplianceTokenSurvives skips a Teams Rooms licence among the licences that STAY, unless the caller passes -IncludeDeviceLicenses (the room
            oracle's two functions, Get-SkuTokenSupply and Test-SkuCarriesArchiveAddOnBase, each pass it; scenario 160 calls both);
          * Get-CpcPrereqSurvivors reads a Teams Rooms licence as supplying none of the three Cloud PC prerequisites (a Cloud PC is a person's).
        The set is the twelve catalogue part numbers whose display name says Teams Rooms: the Pro, Basic, Standard and Premium spellings and their
        without-Audio-Conferencing, FAC, GCC and GOV editions. Microsoft Teams Shared Devices (MCOCAP, MCOCAP_FACULTY, MCOCAP_GOV) is a different product and is
        not in it. A literal list on purpose: the catalogue carries no device flag, and the rule is keyed on the product class, never on a price or a row.
        It answers ONE question, which part numbers are Teams Rooms licences, and tests/Scenario070Order.Tests.ps1 (test D) pins the literal, read off the
        syntax tree, to exactly the twelve catalogue names (no other entry, no duplicate) and the predicate to every part number the catalogue names. Two other
        lists name some of the same part numbers for DIFFERENT questions and are not this set: Get-TeamsRoomsBasicOpportunity's Pro and Basic lists (which rooms
        count toward the Pro-to-Basic saving and the 25 free Basic slots: six of the twelve) and scenario 160's room-permitted patterns (which held licences a
        room may keep beside its Rooms licence: matched by substring, and they also admit Microsoft Teams Shared Devices, MCOCAP).
        The part number is zero-width-stripped and trimmed, and the comparison ignores case. A blank or null part number is not a Teams Rooms licence ($false);
        callers skip blanks before they ask. Never throws, so it is safe inside an Evaluate block.
    .OUTPUTS
        System.Boolean
    #>
    param([AllowNull()][AllowEmptyString()][string]$Sku)
    if ([string]::IsNullOrWhiteSpace($Sku)) { return $false }
    $clean = ($Sku -replace '[\u200B\uFEFF]', '').Trim()
    return $script:TeamsRoomsLicenseSkus.Contains($clean)
}

# TWO ROLES INSIDE THE SET ABOVE, for ONE reader: scenario 070's review of a possible Teams Rooms transition (owner ruling, 2026-11-21: the legacy Teams Rooms Premium licence beside a
# current Teams Rooms Pro licence is a possible transition, never a duplicate). They are not a second list of what a Teams Rooms licence is: every part number below is also in
# $script:TeamsRoomsLicenseSkus, and tests/RoomsFollowups070.Tests.ps1 pins both against the catalogue's display names -- the legacy Premium is the one part number whose display name says
# Teams Rooms Premium (MTR_PREM, withdrawn from sale on 2022-09-06 per the catalogue's retiredSkus block), the current Pro spellings are the four whose display name starts Microsoft Teams
# Rooms Pro (the licence itself, its without-Audio-Conferencing spelling and the EDU and GCC editions). Teams Rooms Standard and Basic are neither. Case-insensitive.
$script:TeamsRoomsLegacyPremiumSku = 'MTR_PREM'
$script:TeamsRoomsProCurrentSkus = [System.Collections.Generic.HashSet[string]]::new([string[]]@(
        'Microsoft_Teams_Rooms_Pro', 'Microsoft_Teams_Rooms_Pro_without_Audio_Conferencing',
        'Microsoft_Teams_Rooms_Pro_FAC', 'Microsoft_Teams_Rooms_Pro_GCC'
    ), [StringComparer]::OrdinalIgnoreCase)

function Test-SkuIsTeamsRoomsLegacyPremium {
    <#
    .SYNOPSIS
        True for the legacy Teams Rooms Premium licence (MTR_PREM). Returns [bool].
    .DESCRIPTION
        2026-11-21. Microsoft stopped selling Teams Rooms Premium on 2022-09-06 and lets a legacy Teams Rooms licence run until its subscription ends, so an account that holds it beside a
        current Teams Rooms Pro licence is most likely mid-transition. Scenario 070 reads that pair through this function and Test-SkuIsTeamsRoomsProCurrent: the two licences are never put
        forward as a duplicate of each other (no hit and no saving, whichever of them is the provider) and the account gets one Savings-0 review note instead. One part number: the catalogue
        names no other licence Teams Rooms Premium, and tests/RoomsFollowups070.Tests.ps1 pins the answer to every part number the catalogue names. The part number is zero-width-stripped and
        trimmed, and the comparison ignores case. A blank or null part number is not the legacy Premium ($false). Never throws, so it is safe inside an Evaluate block.
    .OUTPUTS
        System.Boolean
    #>
    param([AllowNull()][AllowEmptyString()][string]$Sku)
    if ([string]::IsNullOrWhiteSpace($Sku)) { return $false }
    $clean = ($Sku -replace '[\u200B\uFEFF]', '').Trim()
    return [string]::Equals($clean, $script:TeamsRoomsLegacyPremiumSku, [System.StringComparison]::OrdinalIgnoreCase)
}

function Test-SkuIsTeamsRoomsProCurrent {
    <#
    .SYNOPSIS
        True for a current Teams Rooms Pro licence: a part number whose display name starts Microsoft Teams Rooms Pro. Returns [bool].
    .DESCRIPTION
        2026-11-21. The licence a legacy Teams Rooms Premium licence moves to (see Test-SkuIsTeamsRoomsLegacyPremium). Four part numbers, read off the catalogue's display names: Microsoft
        Teams Rooms Pro, Microsoft Teams Rooms Pro without Audio Conferencing, and the EDU and GCC editions of Pro. Teams Rooms Standard and Basic are not current Pro licences, so a legacy
        Premium beside either is no transition note. tests/RoomsFollowups070.Tests.ps1 pins the answer to every part number the catalogue names. The part number is zero-width-stripped and
        trimmed, and the comparison ignores case. A blank or null part number is not one ($false). Never throws, so it is safe inside an Evaluate block.
    .OUTPUTS
        System.Boolean
    #>
    param([AllowNull()][AllowEmptyString()][string]$Sku)
    if ([string]::IsNullOrWhiteSpace($Sku)) { return $false }
    $clean = ($Sku -replace '[\u200B\uFEFF]', '').Trim()
    return $script:TeamsRoomsProCurrentSkus.Contains($clean)
}

function Get-TeamsRoomsBasicOpportunity {
    <#
    .SYNOPSIS
        How many Teams Rooms Pro rooms could move to the free Teams Rooms Basic licence, and what
        that is worth a year at the price in force.
    .DESCRIPTION
        ONE reading shared by both consumers, so they cannot disagree about the same tenant: the
        executive summary (SummaryEngine: the Estimated Optimization Potential headline, the two
        Tenant rows and the .txt block) and the remediation plan (RemediationEngine: the tenant
        package whose total keeps equal to that headline).

        INPUT. Any objects carrying SkuPartNumber, ConsumedUnits and CapabilityStatus: Graph
        subscribedSkus objects and the SkuInventory CSV rows both do (a CSV cell is a string and
        is parsed). Only a subscription whose CapabilityStatus is 'Enabled' counts, and a blank or
        absent status does NOT: an unknown status must not be what lets a saving through. Rows
        with no consumed units are ignored.

        THE LISTS. Pro = Microsoft_Teams_Rooms_Pro, Microsoft_Teams_Rooms_Pro_without_Audio_Conferencing,
        MEETING_ROOM (Teams Rooms Standard) and MTR_PREM (Teams Rooms Premium). Basic =
        Microsoft_Teams_Rooms_Basic and its without-Audio-Conferencing spelling. A Basic room
        without Audio Conferencing fills one of the same 25 free slots as any other Basic room;
        left out of the list, a tenant with 25 of them would be offered a 26th at the Pro price.
        Teams Rooms Standard and Premium were retired on 2022-09-01 and can no longer be bought
        or renewed (licence expert, 2026-10-11), so they are priced here only through their own
        rows: the catalogue prices MEETING_ROOM and carries no row for MTR_PREM.

        THE AMOUNT. EligibleDowngrades = max(0, min(ProConsumed, 25 - BasicConsumed)) counts
        every Pro room, a retired one included, because a retired room can still move to Basic.
        ProPerUnitMonthly is the average price of the PRICED Pro rooms only: a spelling with no
        price leaves the numerator and the denominator alike, since counting its rooms at 0 would
        pull the average down and understate every priced room beside it. AnnualSavings values
        only rooms that have a price (PricedEligibleDowngrades = min(EligibleDowngrades,
        PricedProConsumed)): a room with no list price is counted in the rooms and never in the
        amount, and a tenant with no priced Pro room books 0. The two figures coincide whenever
        every held Pro spelling is priced.

        -PriceOf receives a part number and returns its monthly price. The default reads the
        catalogue; the remediation plan passes a reader of its own SkuInventory CSV so the plan
        prices exactly what that file says and never needs the catalogue.

        RETURNS a hashtable: ProConsumed, BasicConsumed, EligibleDowngrades,
        PricedEligibleDowngrades, PricedProConsumed, UnpricedProSpellings (string[]),
        ProPerUnitMonthly, AnnualSavings, ProSpellings and BasicSpellings (the part numbers HELD,
        string[], input order) and ProDetail (one record per held Pro spelling: SkuPartNumber,
        ConsumedUnits, MonthlyUnitPrice, Priced).
    #>
    [CmdletBinding()]
    param(
        [Parameter()][AllowNull()][AllowEmptyCollection()][object[]]$Skus = @(),
        [Parameter()][scriptblock]$PriceOf = { param($sku) Get-SkuMonthlyPrice $sku }
    )

    $proList        = @('Microsoft_Teams_Rooms_Pro', 'Microsoft_Teams_Rooms_Pro_without_Audio_Conferencing', 'MEETING_ROOM', 'MTR_PREM')
    $basicList      = @('Microsoft_Teams_Rooms_Basic', 'Microsoft_Teams_Rooms_Basic_without_Audio_Conferencing')
    $freeBasicSlots = 25   # Teams Rooms Basic is free for up to 25 certified devices per tenant

    $proOrder   = [System.Collections.Generic.List[string]]::new()
    $proBy      = @{}
    $basicOrder = [System.Collections.Generic.List[string]]::new()
    [int]$basicConsumed = 0
    foreach ($sku in @($Skus)) {
        if ($null -eq $sku) { continue }
        $partProp   = $sku.PSObject.Properties['SkuPartNumber']
        $statusProp = $sku.PSObject.Properties['CapabilityStatus']
        if (-not $partProp -or -not $statusProp) { continue }
        if ("$($statusProp.Value)" -ne 'Enabled') { continue }
        $part  = ("$($partProp.Value)" -replace '[\u200B\uFEFF]', '').Trim()
        $isPro = $part -in $proList
        if (-not $isPro -and $part -notin $basicList) { continue }
        [int]$consumed = 0
        $consumedProp = $sku.PSObject.Properties['ConsumedUnits']
        if ($consumedProp) { [void][int]::TryParse(("$($consumedProp.Value)" -replace '[^-\d]', ''), [ref]$consumed) }
        if ($consumed -le 0) { continue }
        if ($isPro) {
            if (-not $proBy.ContainsKey($part)) { $proOrder.Add($part); $proBy[$part] = 0 }
            $proBy[$part] = [int]$proBy[$part] + $consumed
        } else {
            if (-not $basicOrder.Contains($part)) { $basicOrder.Add($part) }
            $basicConsumed += $consumed
        }
    }

    $proDetail = foreach ($part in $proOrder) {
        [decimal]$unit = 0
        $price = & $PriceOf $part
        if ($null -ne $price) { $unit = [decimal]$price }
        [PSCustomObject]@{
            SkuPartNumber = $part; ConsumedUnits = [int]$proBy[$part]
            MonthlyUnitPrice = $unit; Priced = ($unit -gt 0)
        }
    }
    $proDetail = @($proDetail)

    [int]$proConsumed = 0
    [int]$pricedConsumed = 0
    [decimal]$pricedMonthly = 0
    foreach ($d in $proDetail) {
        $proConsumed += $d.ConsumedUnits
        if ($d.Priced) {
            $pricedConsumed += $d.ConsumedUnits
            $pricedMonthly  += $d.MonthlyUnitPrice * $d.ConsumedUnits
        }
    }

    $eligible       = [math]::Max(0, [math]::Min($proConsumed, $freeBasicSlots - $basicConsumed))
    $pricedEligible = [math]::Min($eligible, $pricedConsumed)
    [decimal]$perUnit = 0
    [decimal]$annual  = 0
    if ($pricedConsumed -gt 0) {
        $perUnit = $pricedMonthly / $pricedConsumed
        if ($pricedEligible -gt 0) {
            $annual = [math]::Round(($pricedMonthly * $pricedEligible * 12) / $pricedConsumed, 2)
        }
    }

    return @{
        ProConsumed              = $proConsumed
        BasicConsumed            = $basicConsumed
        EligibleDowngrades       = $eligible
        PricedEligibleDowngrades = $pricedEligible
        PricedProConsumed        = $pricedConsumed
        UnpricedProSpellings     = [string[]]@($proDetail | Where-Object { -not $_.Priced } | ForEach-Object { $_.SkuPartNumber })
        ProPerUnitMonthly        = $perUnit
        AnnualSavings            = $annual
        ProSpellings             = [string[]]@($proOrder)
        BasicSpellings           = [string[]]@($basicOrder)
        ProDetail                = $proDetail
    }
}

function Test-SkuKnown {
    param([string]$SkuPartNumber)
    $clean = $SkuPartNumber -replace '[\u200B\uFEFF]', ''
    return ($script:SkuData.FriendlyNames.ContainsKey($SkuPartNumber) -or $script:SkuData.FriendlyNames.ContainsKey($clean) -or
            $script:SkuData.MonthlyPrices.ContainsKey($SkuPartNumber) -or $script:SkuData.MonthlyPrices.ContainsKey($clean))
}

function Test-SkuUnderstood {
    <#
    .SYNOPSIS
        Does the catalogue hold DATA about this part number -- a price row, a suite-contents
        row or a capability profile? A display name alone never makes a SKU understood.
    .DESCRIPTION
        THREE predicates, three jobs; pick by the question being asked:
          * Test-SkuKnown -- "the catalogue lists it at all" (a display name OR a price row).
            Left exactly as it was: tests and the seat-sweep grid guard read it that way.
          * Test-SkuUnderstood (this) -- "the catalogue holds data about it". The test for
            anything that words a card or books a figure on the strength of "we know what
            this licence is".
          * Test-SkuRecognisedFree -- "it costs nothing, with evidence".

        WHY A NAME IS A LABEL, NOT KNOWLEDGE. Of the 669 part numbers the catalogue names, 407
        have no price row, and 393 of those have no suite row and no capability profile either:
        the audit knows what Microsoft CALLS them and nothing about what they provide or cost.
        Names are added in bulk from Microsoft's own licensing list
        (tools/Update-SkuFriendlyNames.ps1), so a rule keyed on a name would change its answer
        every time that tool ran. Reading a name as understanding let a Dynamics 365 app, or the
        500-seat Microsoft 365 E3 spelling, pass for a licence the audit had a view on.

        TRUE when ANY of: the part number (raw or zero-width-stripped spelling) has a row in
        MonthlyPrices (a 0.00 row counts: it states a price), a row in SuiteIncludes, or a
        capability profile -- a PlanCapabilities row of its own, or a PlanCapabilityAliases
        entry whose target has one. Every section is read from the catalogue GIVEN, so a passed
        catalogue is never mixed with the module-scope one. FAILS CLOSED to $false: a blank
        spelling, and a catalogue that is absent or not a dictionary, read "not understood".
    .PARAMETER Sku
        The partnumber, in the spelling actually held.
    .PARAMETER SkuData
        Optional catalogue; the module-scope one otherwise.
    #>
    param(
        [AllowNull()] [AllowEmptyString()] [string]$Sku,
        $SkuData
    )
    if ([string]::IsNullOrWhiteSpace($Sku)) { return $false }
    $clean = ($Sku -replace '[\u200B\uFEFF]', '').Trim()
    if ([string]::IsNullOrEmpty($clean)) { return $false }
    $cat = $null
    if ($null -ne $SkuData) { $cat = $SkuData } else { $cat = $script:SkuData }
    if ($null -eq $cat -or -not ($cat -is [System.Collections.IDictionary])) { return $false }
    foreach ($section in @('MonthlyPrices', 'SuiteIncludes', 'PlanCapabilities')) {
        if (-not $cat.Contains($section)) { continue }
        $rows = $cat[$section]
        if ($rows -is [System.Collections.IDictionary] -and ($rows.Contains($Sku) -or $rows.Contains($clean))) { return $true }
    }
    if ($cat.Contains('PlanCapabilityAliases') -and $cat.Contains('PlanCapabilities')) {
        $aliases = $cat['PlanCapabilityAliases']
        $profiles = $cat['PlanCapabilities']
        if ($aliases -is [System.Collections.IDictionary] -and $profiles -is [System.Collections.IDictionary]) {
            foreach ($key in @($Sku, $clean)) {
                if (-not $aliases.Contains($key)) { continue }
                $target = "$($aliases[$key])"
                if ($target -and $profiles.Contains($target)) { return $true }
            }
        }
    }
    return $false
}

function Test-SkuIsTenantLevel {
    <#
    .SYNOPSIS
        Is this part number a TENANT-LEVEL subscription: bought in units for the tenant (a GB of extra
        file storage, a Dataverse capacity, a Copilot Studio plan, a Power Automate process, a pool of
        shared Cloud PCs, the Customer Insights plan and its attach), never assigned to a person?
    .DESCRIPTION
        A tenant-level subscription is a TENANT cost and never a per-user one. Its price is per unit for
        the tenant (the Customer Insights base plan is 1,473.00 a month for the whole tenant), so no
        per-user figure may carry it: Build-UserContext sums the price of every part number a user holds,
        and one holder's row that carried a 1,473.00 tenant plan booked the whole subscription on that
        account's removal card (the review of PR #356 measured 18,152.04 at Tier 1 High on a disabled
        account holding Microsoft 365 E3 and the base plan, against 476.04 without it). The audit counts
        a tenant-level subscription ONCE, in the tenant's spend (SummaryEngine: price x 12 x its prepaid
        units), and never in the unassigned-seat pool: licence data cannot show whether a capacity is used.

        TRUE when ANY of: the part number (zero-width-stripped, trimmed) is in the catalogue's
        tenantLevelSkus list (SkuData.TenantLevelSkus, a case-insensitive set; a catalogue without the key
        has an empty set), or -SubscribedSkus is given and the subscription object for that part number
        carries AppliesTo 'Company', the flag Graph sets on a subscription the tenant owns as a whole. The
        list answers for a part number with no subscription object to read (a synthetic seat, a tenant that
        assigned one to a user); the flag answers for a tenant-level subscription the list does not name.
        A blank spelling, an absent or unreadable catalogue and an absent subscription list read $false.
    .PARAMETER Sku
        The part number, in the spelling actually held.
    .PARAMETER SubscribedSkus
        Optional: the tenant's subscribedSkus objects (SkuPartNumber, AppliesTo), or the SkuInventory CSV
        rows, which carry the same two properties.
    .PARAMETER SkuData
        Optional catalogue; the module-scope one otherwise.
    #>
    param(
        [AllowNull()] [AllowEmptyString()] [string]$Sku,
        [AllowNull()] [object[]]$SubscribedSkus,
        $SkuData
    )
    if ([string]::IsNullOrWhiteSpace($Sku)) { return $false }
    $clean = ($Sku -replace '[\u200B\uFEFF]', '').Trim()
    if ([string]::IsNullOrEmpty($clean)) { return $false }
    $cat = $null
    if ($null -ne $SkuData) { $cat = $SkuData } else { $cat = $script:SkuData }
    if ($cat -is [System.Collections.IDictionary] -and $cat.Contains('TenantLevelSkus')) {
        $listed = $cat['TenantLevelSkus']
        if ($listed -is [System.Collections.Generic.HashSet[string]]) {
            if ($listed.Contains($clean)) { return $true }
        } elseif ($null -ne $listed -and $listed -isnot [string] -and $listed -isnot [System.Collections.IDictionary] -and $listed -is [System.Collections.IEnumerable]) {
            foreach ($entry in $listed) { if ("$entry" -eq $clean) { return $true } }
        }
    }
    # Called once per held licence per user, so the scan stays cheap: -ne is case-insensitive and already
    # ignores a zero-width character, and a padded spelling gets one Trim before it is passed over.
    foreach ($subscription in @($SubscribedSkus)) {
        if ($null -eq $subscription) { continue }
        $part = $subscription.SkuPartNumber
        if ($part -ne $clean -and "$part".Trim() -ne $clean) { continue }
        if ("$($subscription.AppliesTo)" -eq 'Company') { return $true }
    }
    return $false
}

function Get-SkuRetiredDate {
    <#
    .SYNOPSIS
        The date Microsoft stopped selling this licence, from the catalogue's retiredSkus map, or $null when the
        catalogue does not name the part number as retired.
    .DESCRIPTION
        A RETIRED licence is one Microsoft no longer sells to new customers and an existing tenant can still hold:
        Teams Rooms Standard and Premium (MEETING_ROOM, MTR_PREM; no longer sold since 2022-09-06) and the standalone
        Dynamics 365 for Marketing user licence (D365_MARKETING_USER; only the combined Customer Insights offer has been
        sold to new customers since 2023-09-01). The fact is DATA: M365SkuData.json holds a retiredSkus object that maps
        a part number to a yyyy-MM-dd date, Initialize-SkuData reads it into SkuData.RetiredSkus (a case-insensitive
        Dictionary[string, datetime]; a catalogue without the key has an EMPTY one) and this is the one reader. A date
        is added to the catalogue only with a Microsoft source that states it. The answer is presentation only: the SKU
        inventory CSV's Retired column, the heatmap's Retired chip and the legacy Marketing notice in the executive
        summary read it, and nothing prices, assesses or claims on it.

        The part number is zero-width-stripped, trimmed and matched without case. $null (NOT retired) is the answer for a
        blank spelling, a part number the map does not name, a catalogue that is not a dictionary, one without the
        RetiredSkus key and one whose RetiredSkus is not a Dictionary[string, datetime]: every doubt reads "not retired",
        so no chip is ever drawn on a guess.
    .PARAMETER Sku
        The part number, in the spelling actually held.
    .PARAMETER SkuData
        Optional catalogue; the module-scope one otherwise.
    #>
    param(
        [AllowNull()] [AllowEmptyString()] [string]$Sku,
        $SkuData
    )
    if ([string]::IsNullOrWhiteSpace($Sku)) { return $null }
    $clean = ($Sku -replace '[\u200B\uFEFF]', '').Trim()
    if ([string]::IsNullOrEmpty($clean)) { return $null }
    $cat = $null
    if ($null -ne $SkuData) { $cat = $SkuData } else { $cat = $script:SkuData }
    if ($cat -isnot [System.Collections.IDictionary] -or -not $cat.Contains('RetiredSkus')) { return $null }
    $retired = $cat['RetiredSkus']
    if ($retired -isnot [System.Collections.Generic.Dictionary[string, datetime]]) { return $null }
    $retiredOn = [datetime]::MinValue
    if ($retired.TryGetValue($clean, [ref]$retiredOn)) { return $retiredOn }
    return $null
}

function Get-SkuRetiredMonth {
    <#
    .SYNOPSIS
        The month Microsoft stopped selling this licence as MM/yyyy, or an empty string when it is not retired.
    .DESCRIPTION
        THE formatting of the retirement month: Get-SkuRetiredDate's date written with the INVARIANT culture, so a host
        in another locale or calendar prints the same text (fa-IR counts years in the Persian calendar, and a bare
        ToString('MM/yyyy') would print one of those). The executive summary's legacy Marketing row and its .txt twin
        splice this month; the SKU inventory CSV carries the date itself (yyyy-MM-dd), and the heatmap, a standalone CSV
        post-processor that does not import this module, formats that cell with the same literal pattern in a local
        copy that tests/HeatmapHtml.Tests.ps1 compares with this function. An empty string, never $null, so a caller can
        splice it into a sentence or test it with IsNullOrEmpty.
    .PARAMETER Sku
        The part number, in the spelling actually held.
    .PARAMETER SkuData
        Optional catalogue; the module-scope one otherwise.
    #>
    param(
        [AllowNull()] [AllowEmptyString()] [string]$Sku,
        $SkuData
    )
    $retiredOn = Get-SkuRetiredDate -Sku $Sku -SkuData $SkuData
    if ($null -eq $retiredOn) { return '' }
    return $retiredOn.ToString('MM/yyyy', [System.Globalization.CultureInfo]::InvariantCulture)
}

# The Dynamics 365 application part numbers, in ONE place. Get-LoaPricingCoverage and Build-UserContext
# both ask Test-SkuIsUnassessedApp, so the pricing report and the per-user cost cannot disagree about
# which licences these are.
$script:UnassessedAppRx = [regex]::new('^(DYN365_|D365_|Dynamics_365_|CRM)', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)

function Test-SkuIsUnassessedApp {
    <#
    .SYNOPSIS
        Is this part number a Dynamics 365 APP licence: one the audit COUNTS in spend and never ASSESSES?
    .DESCRIPTION
        The audit collects no Dynamics usage. A whole-account card rests on Microsoft 365 activity alone
        (050-NoActivity books the account's AnnualCost when no Microsoft 365 workload was used), so a
        Dynamics licence inside that figure would let the card book the licence of someone who works only
        in Dynamics. These licences therefore stay out of AnnualCost (Build-UserContext sums them into
        UnassessedAnnualCost instead) and no card that rests on activity books them (the one exception is a whole-account
        removal that stands on sign-in evidence alone, see Test-SkuIsAssessable). They are real spend all the same, so they
        are COUNTED: in the user row's 'Unassessed Licence Cost (EUR)' column, in Total Annual M365 Spend
        and in the unassigned-seat pool, which prices a licence the tenant owns and nobody holds.

        TRUE when the zero-width-stripped, trimmed spelling starts with DYN365_, D365_, Dynamics_365_ or CRM
        (any case: the catalogue spells seven Dynamics part numbers DYNAMICS_365_ in capitals) AND the part
        number is not a tenant-level subscription: Test-SkuIsTenantLevel wins, because the Customer Insights
        plan is a Dynamics part number and belongs to the tenant, not to a user. The test reads the part
        number only: a Dynamics product sold under another spelling (Dynamics 365 Guides is GUIDES_USER)
        is an ordinary licence. A blank spelling reads $false.

        THE SCENARIO RULE (2026-10-12, measured by the seat sweep): the exclusion lives in AnnualCost / MonthlyCost,
        which every whole-account card books, but a scenario that sums the price of the held licences ON ITS OWN reads
        the price Get-SkuMonthlyPrice returns (160-RoomEquipment's reclaim sum booked a Dynamics licence held by a room;
        050-NoActivity's retained add-on cost was subtracted from a MonthlyCost it is not in). A scenario therefore asks
        Test-SkuIsAssessable, which is this predicate and Test-SkuIsTenantLevel together, before it prices, names or
        claims a held licence; tests/UnassessedLicenceScenarios.Tests.ps1 scans scenarios/ for a held-licence price
        loop that does not.
    .PARAMETER Sku
        The part number, in the spelling actually held.
    .PARAMETER SubscribedSkus
        Optional: handed to Test-SkuIsTenantLevel, so a Dynamics subscription the tenant owns as a whole
        (AppliesTo 'Company') is not an app licence.
    .PARAMETER SkuData
        Optional catalogue for Test-SkuIsTenantLevel; the module-scope one otherwise.
    #>
    param(
        [AllowNull()] [AllowEmptyString()] [string]$Sku,
        [AllowNull()] [object[]]$SubscribedSkus,
        $SkuData
    )
    if ([string]::IsNullOrWhiteSpace($Sku)) { return $false }
    $clean = ($Sku -replace '[\u200B\uFEFF]', '').Trim()
    if ([string]::IsNullOrEmpty($clean)) { return $false }
    if (-not $script:UnassessedAppRx.IsMatch($clean)) { return $false }
    return (-not (Test-SkuIsTenantLevel -Sku $clean -SubscribedSkus $SubscribedSkus -SkuData $SkuData))
}

function Test-SkuIsAssessable {
    <#
    .SYNOPSIS
        THE predicate a scenario asks before it prices, names or claims a licence the account HOLDS: TRUE when the
        part number is neither a tenant-level subscription nor a Dynamics 365 app licence.
    .DESCRIPTION
        AnnualCost / MonthlyCost (Build-UserContext) leave two kinds of held part number out: a tenant-level
        subscription (Test-SkuIsTenantLevel: its price is per tenant, never a per-user cost) and a Dynamics 365 app
        licence (Test-SkuIsUnassessedApp: the audit collects no Dynamics usage, so no card may book it). Both ARE
        priced, and Get-SkuMonthlyPrice returns that price to anybody who asks. A scenario that adds up the price of
        what an account holds, subtracts it from MonthlyCost, lists it as part of a figure or stamps it as claimed
        therefore has to skip them, or it books money the row does not contain (a room holding a Dynamics licence
        booked its price), takes away money the row never had (the right-size of a suite beside a Dynamics licence
        was lost), or names a licence as part of a figure it is not in.

        THE CLASS RULE: a scenario never PRICES, NAMES AS PAID OR CLAIMS AS PART OF A FIGURE a licence that fails this
        test. What it may do is say that such a licence is held and is NOT in the figure
        (Get-UnassessedLicenceClause). It does not, however, withhold a whole-account claim on that account: 091 and 275
        leave a non-assessable licence out of the 'another paid licence is held' test, so such a licence is neither a second
        paid licence for their Tier 1 test nor one their 'other paid licenses' sentence lists, and a standalone Teams or
        Exchange seat beside a Dynamics licence STAYS Tier 1 while the clause names the licence. The money agrees: the
        Tier 1 claim stamp (Get-PaidSkuStack) leaves that licence out too, and the row's cap is the assessable AnnualCost.
        ONE EXCEPTION, kept by design: a non-assessable licence that has NO price stays in Get-PaidSkuStack's stamp, like any
        unpriced paid licence (the removal takes it away; the stack's docstring says so, and
        tests/UnassessedLicenceScenarios.Tests.ps1 pins that the same seat on an unpriced Dynamics licence still claims it),
        so the rule is about a licence WITH a price. A loop over a NAMED target or source licence (a suite, a plan, an
        add-on the scenario picks by part number) prices what it picked and does not need the guard; a loop over the held
        list does.

        THE SIGN-IN EXCEPTION (owner decision 2026-10-12): a whole-account removal that stands on sign-in evidence alone (010
        disabled, 030 never signed in, 040 dormant) claims the account's Dynamics 365 licence through
        Add-UnassessedLicenceClaim, because an account that is dead on every channel uses no Dynamics either; a card that
        rests on activity never does.

        Reads the module-scope catalogue unless -SkuData is given, exactly as Get-SkuMonthlyPrice does, so the guard
        and the price it guards come from one source. A scenario has no subscription objects, so the catalogue's
        tenantLevelSkus list stands in for the subscription flag there (a tenant-level subscription is not assigned to
        a user in practice; the list covers the synthetic seat). A blank spelling reads $true: there is nothing to
        exclude, and it prices at 0 anyway.
    .PARAMETER Sku
        The part number, in the spelling actually held.
    .PARAMETER SubscribedSkus
        Optional, handed to both tests: a subscription the tenant owns as a whole (AppliesTo 'Company') is tenant-level
        whatever the catalogue list says.
    .PARAMETER SkuData
        Optional catalogue; the module-scope one otherwise.
    #>
    param(
        [AllowNull()] [AllowEmptyString()] [string]$Sku,
        [AllowNull()] [object[]]$SubscribedSkus,
        $SkuData
    )
    if (Test-SkuIsTenantLevel -Sku $Sku -SubscribedSkus $SubscribedSkus -SkuData $SkuData) { return $false }
    if (Test-SkuIsUnassessedApp -Sku $Sku -SubscribedSkus $SubscribedSkus -SkuData $SkuData) { return $false }
    return $true
}

function Test-UnassessedClaimBooked {
    <#
    .SYNOPSIS
        True when an earlier assessment on this account BOOKS a Dynamics 365 licence claim: a prior rec, under any tag, with a
        Savings above 0 and a Metadata.ClaimsUnassessedCost above 0.
    .DESCRIPTION
        The ONE question every card that does not claim the licence asks before it says what it says about it
        (Get-UnassessedLicenceClause -PriorResults). A whole-account removal that rests on sign-in evidence alone (010 disabled,
        030 never signed in, 040 dormant) adds the licence's price to its own figure through Add-UnassessedLicenceClaim and
        writes the amount in Metadata.ClaimsUnassessedCost; a card on the SAME row that says the licence "is not in this
        figure" (the guest review first of all) then contradicts it, because the removal beside it books the licence.

        Both terms are required. A claim marker on a rec that books nothing (Savings 0) is not a booked claim, and a rec that
        books money but carries no marker has not claimed the licence. There is NO -HoldSafe reading: a hold-blocked claimer
        still books the licence at Review, so the sentence beside it must still say the licence is booked.

        Property-guarded exactly like Test-LoaHoldBlockedRec: a null prior set, a prior set that is not a dictionary, a null
        entry, a rec without a Savings or Metadata property, a Metadata that is not a dictionary or lacks the key, and a value
        that is not a number all read as "no booked claim" -- the direction that leaves today's sentence in place. The priors
        are the engine's Dictionary[string, List[Recommendation]], or a hashtable of arrays in a fixture.
    .PARAMETER PriorResults
        The scenario's priorResults. AllowNull; untyped.
    #>
    param([AllowNull()] $PriorResults)
    if ($null -eq $PriorResults -or $PriorResults -isnot [System.Collections.IDictionary]) { return $false }
    foreach ($tag in @($PriorResults.Keys)) {
        foreach ($rec in @($PriorResults[$tag])) {
            if ($null -eq $rec) { continue }
            $savingsProp = $rec.PSObject.Properties['Savings']
            $metadataProp = $rec.PSObject.Properties['Metadata']
            if ($null -eq $savingsProp -or $null -eq $metadataProp) { continue }
            $metadata = $metadataProp.Value
            if ($metadata -isnot [System.Collections.IDictionary] -or @($metadata.Keys) -notcontains 'ClaimsUnassessedCost') { continue }
            [decimal]$savings = 0
            [decimal]$claim = 0
            try {
                $savings = [decimal]$savingsProp.Value
                $claim = [decimal]$metadata['ClaimsUnassessedCost']
            } catch { continue }
            if ($savings -gt 0 -and $claim -gt 0) { return $true }
        }
    }
    return $false
}

function Get-UnassessedLicenceClause {
    <#
    .SYNOPSIS
        The one sentence a card adds when the account holds Dynamics 365 app licences that the audit counts in spend
        and does not assess, so the reader knows they are held and are not in the card's figure. Empty when the
        account holds none with a price.
    .DESCRIPTION
        The twin of Get-UnpricedLicenseClause for the other licence a figure leaves out: this one HAS a price, but
        Build-UserContext keeps it out of AnnualCost (UnassessedAnnualCost carries it) because the audit collects no
        Dynamics usage. A card that books the account's cost, or says there is none, would otherwise read as covering
        or clearing the whole stack. Built from the context alone: UnassessedSkus (the held Dynamics part numbers) and
        UnassessedAnnualCost (their yearly price). A licence the price list does not price is not counted here;
        Get-UnpricedLicenseClause names it.

        Wording, in the house advisory voice and with the house plurals (Get-LoaCountPhrase):
          " The account also holds 2 Dynamics 365 licenses (EUR 1,092.00/yr) that this audit counts in spend and does
           not assess, so they are not in this figure."      (one licence: "1 Dynamics 365 license ... so it is not in this figure")
          " The account holds 2 Dynamics 365 licenses (EUR 1,092.00/yr) that this audit counts in spend and does not
           assess, so no figure is quoted for them."         (one licence: "1 Dynamics 365 license ... so no figure is quoted for it")
        "also holds" when the account carries a Microsoft 365 cost of its own (AnnualCost above zero): the card has a figure
        and the sentence says the licence is not in it. "holds" when the Dynamics licences are all it has, so the sentence
        never says "also" of nothing -- and the tail follows the same switch: such a card books nothing and quotes no figure
        of its own (030 and 125 say "No Microsoft 365 license cost is involved."), so "not in this figure" would point at a
        figure the card does not have, and the sentence says that no figure is quoted for the licence instead.
        -Inline gives the same words as a parenthetical for a card with no sentence to spare (010's hold card, whose
        money sentence is already the seventh bullet): " (the account also holds ... at EUR 1,092.00/yr that this audit
        counts in spend and does not assess, so they are not in this figure)" -- or, on an account with no cost of its own,
        " (the account holds ... so no figure is quoted for them)" -- a leading space, no closing period, so a caller splices
        it after the figure it qualifies and ahead of that sentence's own full stop.

        THE WORDING IS CHOSEN FOR THE DASHBOARD'S SPLITTER (tests/CardWordingRender.Tests.ps1 renders it through the real chain): no
        semicolon (cleanBody turns '; ' into ', ', so the rendered bullet would not equal the helper's string), and no sentence that
        opens on "This" or "It" (a demonstrative subject read as a pronoun is its own bullet, cut loose from the sentence that names it).

        The sentence has a LEADING SPACE so a caller splices it straight after a full stop. It carries an amount but no
        label the dashboards' euro-badge extractor matches ('Potential savings:', 'Annual cost:' and the like all need a
        label and a colon), so it is never lifted as the card's figure; a card whose money sentence comes LAST keeps it
        last by splicing this one BEFORE it.

        -Claimed (owner decision 2026-10-12, the second one) is the wording of a card that BOOKS the licence: the three
        whole-account routes that rest on sign-in evidence alone (010 disabled, 030 never signed in, 040 dormant) add the
        licence's price to their figure through Add-UnassessedLicenceClaim, which calls this function. It is the same
        sentence under the same splitter rules and the same "also holds" / "holds" switch, with a tail that says the
        licence IS in the figure and why -- and the why is THE ROUTE'S OWN EVIDENCE, handed in as -Reason, because the three
        routes do not share one (a dormant account HAS a sign-in on record, and a disabled account may have signed in
        yesterday). 030's is record-based, not "has never signed in": its own card calls a missing record ambiguous on an
        account created before April 2020 (or with no creation date), so the claim says only what the record shows:
          " The account also holds 1 Dynamics 365 license (EUR 1,092.00/yr), included in this figure because the account
           shows no sign-in on record."
        and, with -Inline, " (the account also holds 1 Dynamics 365 license at EUR 1,092.00/yr, included in this figure
        because the account is disabled)". A blank or missing -Reason falls back to the route-neutral "the account is not in
        use" and NEVER throws: this runs inside a scenario Evaluate, where an exception deletes the whole assessment. The two
        wordings live in this one function so they cannot drift apart, and a claiming card carries ONE of them, never both.

        -PriorResults (the first fix round of the same decision) is for the card that does NOT claim. When an earlier
        assessment on the same account BOOKS the claim (Test-UnassessedClaimBooked: a prior rec with a Savings above 0 and a
        Metadata.ClaimsUnassessedCost above 0), "that this audit counts in spend and does not assess, so it is not in this
        figure" is false of the account -- the removal beside it books the licence -- so the sentence says that instead:
          " The account also holds 1 Dynamics 365 license (EUR 1,092.00/yr), already included in the whole-account removal
           another assessment books for this account, so it is not counted again here."
        (plural: "so they are not counted again here"; with -Inline: " (the account also holds 1 Dynamics 365 license at EUR
        1,092.00/yr, already included in the whole-account removal another assessment books for this account)"). The same
        splitter rules, the same "also holds" / "holds" switch. Without a booked claim the sentence is byte-identical to the
        not-claimed one above, and a -Claimed sentence never reads the priors (it IS the claim).
    .PARAMETER Ctx
        The [UserContext] (untyped, Helpers carries no class import); only UnassessedSkus and UnassessedAnnualCost are
        read, both property-guarded because a hand-built context or an older class lacks them.
    .PARAMETER Inline
        Return the parenthetical form instead of the sentence.
    .PARAMETER Claimed
        Return the wording of a card that books the licence (the tail says it is in the figure) instead of the wording of
        a card that leaves it out.
    .PARAMETER Reason
        With -Claimed only: the route's own evidence, completing "included in this figure because ...". 030: "the account
        shows no sign-in on record"; 040: "the account shows no recent interactive sign-in"; 010: "the account is disabled".
        Blank or absent: "the account is not in use". A trailing full stop is dropped (the sentence adds its own).
    .PARAMETER PriorResults
        The scenario's priorResults. Without -Claimed, a booked claim among them (Test-UnassessedClaimBooked) turns the
        sentence into the "already included in the whole-account removal" form. Optional; $null reads as no booked claim.
    #>
    param(
        [AllowNull()] $Ctx,
        [switch]$Inline,
        [switch]$Claimed,
        [string]$Reason = '',
        [AllowNull()] $PriorResults = $null
    )
    if ($null -eq $Ctx) { return '' }
    $skusProp = $Ctx.PSObject.Properties['UnassessedSkus']
    $costProp = $Ctx.PSObject.Properties['UnassessedAnnualCost']
    if ($null -eq $skusProp -or $null -eq $costProp) { return '' }
    [decimal]$annual = 0
    try { $annual = [decimal]$costProp.Value } catch { $annual = 0 }
    $held = @(@($skusProp.Value) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($annual -le 0 -or $held.Count -eq 0) { return '' }
    [long]$count = @($held | Where-Object { (Get-SkuMonthlyPrice $_) -gt 0 }).Count
    if ($count -lt 1) { $count = $held.Count }
    $noun = Get-LoaCountPhrase -Count $count -Singular 'Dynamics 365 license' -Plural 'Dynamics 365 licenses'
    $figure = "$([char]0x20AC)$($annual.ToString('N2', [cultureinfo]::InvariantCulture))/yr"
    $holds = 'holds'
    $assessableCostProp = $Ctx.PSObject.Properties['AnnualCost']
    if ($null -ne $assessableCostProp) {
        [decimal]$assessableCost = 0
        try { $assessableCost = [decimal]$assessableCostProp.Value } catch { $assessableCost = 0 }
        if ($assessableCost -gt 0) { $holds = 'also holds' }
    }
    # A card that BOOKS the licence says so with the same words, the same plural and the same "also holds" / "holds" switch (the switch is about
    # the account's own Microsoft 365 cost, which is true of a claiming card as well). The reason is the calling route's own evidence (-Reason).
    if ($Claimed) {
        # The route's own evidence. Trimmed, a trailing full stop dropped, and a blank one replaced: a claim is made inside a scenario Evaluate,
        # where an exception (or a sentence ending "because .") would cost the whole assessment or the customer's trust in it.
        $because = ([string]$Reason).Trim().TrimEnd('.').Trim()
        if ($because -eq '') { $because = 'the account is not in use' }
        if ($Inline) { return " (the account $holds $noun at $figure, included in this figure because $because)" }
        return " The account $holds $noun ($figure), included in this figure because $because."
    }
    # A card that does NOT claim, beside one that BOOKS the claim on this same account (the guest review is the case that surfaced it): the
    # licence is in the figure of the removal next door, so "counted in spend and not assessed, so it is not in this figure" would contradict
    # the row. The licence is held and already counted there; the same splitter rules, the same "also holds" / "holds" switch.
    if (Test-UnassessedClaimBooked -PriorResults $PriorResults) {
        if ($Inline) { return " (the account $holds $noun at $figure, already included in the whole-account removal another assessment books for this account)" }
        $againTail = if ($count -eq 1) { 'so it is not counted again here' } else { 'so they are not counted again here' }
        return " The account $holds $noun ($figure), already included in the whole-account removal another assessment books for this account, $againTail."
    }
    # The tail follows the SAME switch as "also". An account with a Microsoft 365 cost of its own has a figure on the card, and the licence
    # is not in it. One without books nothing and quotes no figure (030 and 125 say "No Microsoft 365 license cost is involved."), so
    # "not in this figure" would point at a figure that is not there: the sentence says no figure is quoted for the licence instead.
    $tail = if ($holds -eq 'also holds') {
        if ($count -eq 1) { 'it is not in this figure' } else { 'they are not in this figure' }
    } elseif ($count -eq 1) { 'no figure is quoted for it' } else { 'no figure is quoted for them' }
    if ($Inline) { return " (the account $holds $noun at $figure that this audit counts in spend and does not assess, so $tail)" }
    return " The account $holds $noun ($figure) that this audit counts in spend and does not assess, so $tail."
}

function Add-UnassessedLicenceClaim {
    <#
    .SYNOPSIS
        Makes a whole-account removal card CLAIM the Dynamics 365 app licences the account holds: adds their yearly price to
        the card's figure, stamps them as claimed and returns the sentence that says so. Returns '' and leaves the card
        untouched when the account holds no Dynamics 365 licence with a price.
    .DESCRIPTION
        THE RULE (owner decision 2026-10-12). The audit collects no Dynamics usage, so a card that rests on Microsoft 365
        ACTIVITY never books a Dynamics 365 app licence (Test-SkuIsAssessable: the licence is counted in spend and nothing
        more). A card that rests on the ACCOUNT being dead on every channel is different. An account that has never signed in,
        a disabled account and a dormant account use no Dynamics either, so the licence is as removable as the Microsoft 365
        one. Exactly these routes call this function -- 010's DISABLED_ACCOUNT, DISABLED_ACCOUNT_REVIEW and INACTIVE_HOLD, 030's
        flat NEVER_SIGNED_IN removal (both legs), 040's base DORMANT on a non-admin and DORMANT_ADMIN -- and no other: an
        automation account may drive Dynamics through its API, a shared-mailbox conversion keeps the licence question open,
        and every card that rests on activity (050, 125, 160, 091, 275, ...) stays as it was. A hold-blocked variant of those
        arms claims too: the litigation hold is on the mailbox, not on the Dynamics licence.

        WHAT IT CHANGES, on the rec (it MUTATES the rec in place; the caller adds the rec to its results afterwards):
          * Savings = (Savings when it is above 0, else the account's AnnualCost) + UnassessedAnnualCost, rounded to 2. A
            Tier-1 rec with Savings 0 is OutputWriter's "full AnnualCost" fallback, so the figure has to be EXPLICIT or the row
            builder re-inflates it to the assessable cost alone (the Dynamics-only account books 0 + the Dynamics price).
          * Metadata.FlaggedSkus. THE CONVENTION TRAP (OutputWriter's KNOWN LIMITATION block): a Tier-1 rec with Savings above
            0 and NO FlaggedSkus claims the WHOLE paid stack. Stamping only the Dynamics part numbers would NARROW the claim to
            them and release every consumer of the Microsoft 365 licences. So a rec that already carries a stamp gets the
            PRICED Dynamics part numbers appended, and one that carries none gets Get-PaidSkuStack plus them. A part number
            with no price (the 0.00 legacy Marketing licence) is never stamped and never adds money.
          * Metadata.ClaimsUnassessedCost = the Dynamics cost that was added (UnassessedAnnualCost, a decimal): the marker
            OutputWriter reads to lift the row's cap by exactly that amount, and the seat sweep reads to do the same.
        A rec that already carries the marker is not claimed a second time (the function returns the sentence and changes
        nothing), so a caller cannot double the figure.

        THE SENTENCE is Get-UnassessedLicenceClause -Claimed -Reason <the route's own evidence> (-Inline for the parenthetical a
        card with no sentence to spare uses). The caller splices the returned string where its card splices
        Get-UnassessedLicenceClause, and it REPLACES that
        sentence on the claiming arms: a card says the licence is in the figure or that it is not, never both. A card the PSTN
        hedge of 030 and 040 is going to zero (a telephony licence while the call log is unmeasured) does not call this function
        at all: the hedge sets its figure to 0 whatever the claim added, and a card that books nothing claims nothing, so it
        keeps the not-claimed sentence, byte for byte what it said before the claim existed.

        ORDER IN THE CALLER: set Savings and Tier, stamp FlaggedSkus (only when Savings is above 0), call this, then stamp
        HoldBlocked and write the Text. HoldBlocked follows the booked figure, which a Dynamics-only account only has once this
        function has run.
    .PARAMETER Rec
        The [Recommendation] of the card (untyped, Helpers carries no class import); Savings and Metadata are read and written.
    .PARAMETER Ctx
        The [UserContext]; UnassessedSkus, UnassessedAnnualCost, AnnualCost and SkuList are read.
    .PARAMETER SkuData
        The tenant's catalogue, handed to Get-PaidSkuStack when it has to build the stamp. Optional.
    .PARAMETER Inline
        Return the parenthetical form of the sentence.
    .PARAMETER Reason
        The route's own evidence, handed to Get-UnassessedLicenceClause -Claimed: 030 "the account shows no sign-in on record", 040
        "the account shows no recent interactive sign-in", 010 "the account is disabled". Blank or absent: "the account is not in use".
    #>
    param(
        [Parameter(Mandatory)] [AllowNull()] $Rec,
        [Parameter(Mandatory)] [AllowNull()] $Ctx,
        $SkuData,
        [switch]$Inline,
        [string]$Reason = ''
    )
    if ($null -eq $Rec -or $null -eq $Ctx) { return '' }
    $metadataProp = $Rec.PSObject.Properties['Metadata']
    $savingsProp = $Rec.PSObject.Properties['Savings']
    if ($null -eq $metadataProp -or $null -eq $savingsProp) { return '' }
    $skusProp = $Ctx.PSObject.Properties['UnassessedSkus']
    $costProp = $Ctx.PSObject.Properties['UnassessedAnnualCost']
    if ($null -eq $skusProp -or $null -eq $costProp) { return '' }
    [decimal]$unassessed = 0
    try { $unassessed = [math]::Round([decimal]$costProp.Value, 2) } catch { $unassessed = 0 }
    $priced = @(@($skusProp.Value) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) -and (Get-SkuMonthlyPrice $_) -gt 0 })
    if ($unassessed -le 0 -or $priced.Count -eq 0) { return '' }
    $sentence = Get-UnassessedLicenceClause -Ctx $Ctx -Claimed -Inline:$Inline -Reason $Reason
    if ($sentence -eq '') { return '' }
    if ($null -eq $Rec.Metadata) { $Rec.Metadata = @{} }
    if ($Rec.Metadata.ContainsKey('ClaimsUnassessedCost')) { return $sentence }

    [decimal]$figure = 0
    try { $figure = [decimal]$savingsProp.Value } catch { $figure = 0 }
    if ($figure -le 0) {
        $assessableProp = $Ctx.PSObject.Properties['AnnualCost']
        if ($null -ne $assessableProp) { try { $figure = [decimal]$assessableProp.Value } catch { $figure = 0 } }
    }
    $Rec.Savings = [math]::Round($figure + $unassessed, 2)

    $stamp = [System.Collections.Generic.List[string]]::new()
    $seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $existing = @()
    if ($Rec.Metadata.ContainsKey('FlaggedSkus')) { $existing = @(@($Rec.Metadata['FlaggedSkus']) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }) }
    if ($existing.Count -eq 0) {
        $stackTenant = @{}
        if ($null -ne $SkuData) { $stackTenant['SkuData'] = $SkuData }
        # ASSIGN first: Get-PaidSkuStack returns a leading-comma array, and wrapping the call itself would nest it.
        $paidStack = Get-PaidSkuStack -Ctx $Ctx -Tenant $stackTenant
        $existing = @($paidStack)
    }
    foreach ($s in @($existing) + @($priced)) {
        if ($seen.Add([string]$s)) { $stamp.Add([string]$s) }
    }
    $Rec.Metadata['FlaggedSkus'] = [string[]]$stamp.ToArray()
    $Rec.Metadata['ClaimsUnassessedCost'] = $unassessed
    return $sentence
}

function Test-SkuRecognisedFree {
    <#
    .SYNOPSIS
        Is this licence free WITH EVIDENCE: an explicit 0.00 price row, or a trial / free
        sign-up licence the owner does not price (its part number carries a trial or free
        sign-up marker, or Microsoft's product name says Trial, Free or Viral)? The "is this
        free" predicate for 010's paid-or-free card, 125's free path, SummaryEngine's
        disabled-account split, Get-PaidSkuStack (the FlaggedSkus claim), Get-LoaUnknownSkus,
        Test-IdentityOnlyLicenseStack (with -SkuData) and through it 030, 040, 050 and 280, and
        UserContext's IsPhoneResource.
    .DESCRIPTION
        AN UNPRICED SKU IS PAID, NOT FREE (the repo's settled reading, Get-PaidSkuStack): a SKU
        with no price row is one whose price is unknown, never one that costs nothing. Free is
        therefore a positive finding, in this order. OWNER RULING (2026-10-09): "In LOA
        reporting and partner incentive claims, an unpriced trial must be counted as $0 / free,
        and it cannot be used to justify paid license claims." Every caller above reads that
        trial through this one predicate, so on a readable catalogue the card, the claim stamp, the
        summary count and the unknown-licence flag agree. So do the readers that followed: every
        "is this free" reader that words a card, books a figure or reaches a deliverable is now on
        this predicate except two, which differ on purpose. Test-IdentityOnlyLicenseStack reads it
        whenever a caller hands it the catalogue (-SkuData: 030, 040, 050 and 280 do; without it
        the raw FreeSkuSet filter stays), 030 and 040 name the paid licences from
        Get-PaidSkuStack and count the unpriced ones from Get-LoaUnpricedPaidSkus, the all-free
        arms in 050 and 280 test Get-PaidSkuStack for nothing, and UserContext's IsPhoneResource
        asks it of every co-held licence. The two that differ: 274's residual test is an allowlist
        plus a 0.00 price by design, so a trial changes nothing there; and the Power BI
        entitlement helper reads an unpriced trial as 'Unknown' rather than 'No', the safe
        direction, since a trial of a paid Power BI licence can carry its rights. A third reader
        stays on the raw set and is harmless: SkuInventory's mapping validation (the console line
        "N paid suite(s) not in suiteIncludes") tests the 0.00 set the inventory builds from the
        price list, writes to the console only, reaches no deliverable and books nothing; a trial
        with three or more service plans and no bundle row is listed there as a paid suite, and
        that is all it does. The order:
          1. LOAD GATE -- a catalogue with no MonthlyPrices, or an empty one, recognises
             nothing as free. An unread price list proves nothing, and a trial-looking name is
             only a hint while the price list that could contradict it was not read.
          2. A price row (raw or stripped spelling) above 0 -> not free. A positive price
             always wins, over a free-set entry and over a trial-looking name alike. A row that
             does not convert to a decimal is no price and fails toward not free.
          3. In FreeSkuSet (raw or stripped spelling) -> free: the explicit 0.00 rows.
          4. Else the part number carries a trial or free sign-up marker (_TRIAL, vTRIAL,
             _VIRAL at the end, _FREE at the end) -> free. The owner does not price trial or
             free sign-up licences. The pattern matches every trial-named licence the
             catalogue lists, e.g. TEAMS_COMMERCIAL_TRIAL, Dynamics_365_Guides_vTrial and
             Dynamics_365_Sales_Premium_Viral_Trial.
          5. Else the licence's catalogue DISPLAY NAME (the given catalogue's FriendlyNames, raw
             or stripped key) says Trial, Free or Viral as a whole word -> free. Microsoft's
             own name for the licence states the offer type -- "Microsoft Teams Trial",
             "Business Apps (free)", "Dynamics 365 Customer Voice Trial" -- the way
             Test-SkuInCatalogue's callers read the plan stated in a product name, and the
             part number alone does not say it (MS_TEAMS_IW, SMB_APPS, FORMS_PRO). Reading the
             WORDS of a name is not "a name makes it known": the mere presence of a name still
             counts for nothing (Test-SkuUnderstood), and a name without those words changes no
             answer. Whole words only (\b), so "Freedom Suite" and "Trials Manager" do not match;
             a hyphen or a slash IS a word break, so a future unpriced name such as "Toll-Free
             Number" would read as free -- review the names tools/Update-SkuFriendlyNames.ps1
             reports as added without a price row.
             Measured 2026-10-08: 9 unpriced named licences match and nothing else changes
             (D365_SALES_PRO_IW, DYN365_AI_SERVICE_INSIGHTS, DYN365_ENTERPRISE_P1_IW,
             DYN365_REGULATORY_SERVICE, FORMS_PRO, MS_TEAMS_IW, SMB_APPS and the two education
             Fabric (Free) spellings; SMB_APPS got its own 0.00 row on 2026-10-11 and is free by
             that row now, so eight match by name); NO priced licence's name matches, and every
             0.00-row licence whose name matches (CCIBOTS_PRIVPREV_VIRAL, FLOW_FREE,
             FLOW_P2_VIRAL, POWER_BI_STANDARD, POWERAPPS_VIRAL, TEAMS_FREE) is already free.
             KNOWN GAP: a free licence whose part number and name carry neither marker reads as
             paid until the price list gives it a 0.00 row. Among them, checked 2026-10-09:
             RMSBASIC (Rights Management Service Basic Content Protection),
             MICROSOFT_BUSINESS_CENTER and Microsoft_Teams_Rooms_Basic_without_Audio_Conferencing
             (a room licence; 010 hands rooms to 160) -- all three got their 0.00 rows on
             2026-10-11 and are free by rule 3 now -- plus the education A1 plans, which the
             audit is not run on. Such a licence adds no cost and no saving of its own, but it
             has the effects the ruling removes for a recognised trial: it stays in
             Get-PaidSkuStack's claim, so 125's mailbox census lets its unknown mailbox grant keep
             the replacement leg (a guest with a mailbox holding WIN10_VDA_E3 + RMSBASIC books
             Tier 2 139.44, where the same guest beside a recognised trial books Tier 1 181.44 --
             master books 139.44 for both); it is in Get-LoaUnknownSkus, so 070 hedges a
             duplicate beside it at Review; and the card's wording and SummaryEngine's free-only
             count read it as paid (on a disabled shared mailbox 010's tag is
             DISABLED_SHARED_MAILBOX instead of the free DISABLED_ACCOUNT card).
          6. Anything else -> not free, a named licence without a price row included.
        NOT USED, on purpose: the prefix "known free" pattern in SkuInventory.psm1
        (Get-LoaPricingCoverage), which silences a pricing WARNING and matches paid products
        too (MICROSOFT_REMOTE_ASSIST_HOLOLENS, Clipchamp_Premium_Add_on, Forms_Pro_USL,
        STREAM_STORAGE); the substrings DEVELOPER and FREEFLOW, which match paid developer
        packs; and Graph's subscription IsTrial flag, which is sticky per SKU (one trial
        subscription marks a SKU that also has paid seats).
    .PARAMETER Sku
        The partnumber, in the spelling actually held.
    .PARAMETER SkuData
        Optional catalogue; the module-scope one otherwise. Reads MonthlyPrices, FreeSkuSet and
        FriendlyNames.
    .PARAMETER FreeSkuSet
        Optional free set that replaces the catalogue's FreeSkuSet: for a caller holding the
        run's own set but no catalogue (SummaryEngine reads the inventory's). The price list
        and the display names are still read from the catalogue.
    #>
    param(
        [AllowNull()] [AllowEmptyString()] [string]$Sku,
        $SkuData,
        [AllowNull()] $FreeSkuSet
    )
    if ([string]::IsNullOrWhiteSpace($Sku)) { return $false }
    $clean = ($Sku -replace '[\u200B\uFEFF]', '').Trim()
    if ([string]::IsNullOrEmpty($clean)) { return $false }
    $cat = $null
    if ($null -ne $SkuData) { $cat = $SkuData } else { $cat = $script:SkuData }
    if ($null -eq $cat -or -not ($cat -is [System.Collections.IDictionary])) { return $false }

    $prices = $null
    if ($cat.Contains('MonthlyPrices')) { $prices = $cat['MonthlyPrices'] }
    if (-not ($prices -is [System.Collections.IDictionary]) -or $prices.Count -eq 0) { return $false }
    foreach ($key in @($Sku, $clean)) {
        if (-not $prices.Contains($key)) { continue }
        # The cast Get-SkuMonthlyPrice uses: lossless for a decimal, culture-invariant for text.
        try { $price = [decimal]$prices[$key] } catch { return $false }
        if ($price -gt 0) { return $false }
    }

    # Statement form, never `$x = if (...) { $set }`: an if-EXPRESSION enumerates a HashSet.
    $free = $null
    if ($null -ne $FreeSkuSet) { $free = $FreeSkuSet }
    elseif ($cat.Contains('FreeSkuSet')) { $free = $cat['FreeSkuSet'] }
    if ($free -is [System.Collections.Generic.HashSet[string]]) {
        if ($free.Contains($Sku) -or $free.Contains($clean)) { return $true }
    } elseif ($null -ne $free -and $free -isnot [string] -and $free -isnot [System.Collections.IDictionary] -and $free -is [System.Collections.IEnumerable]) {
        if (($free -contains $Sku) -or ($free -contains $clean)) { return $true }
    }

    if ($clean -match '(?i)_TRIAL|vTRIAL|_VIRAL$|_FREE$') { return $true }

    # The display name's own words (docstring step 5), read from the catalogue GIVEN.
    $names = $null
    if ($cat.Contains('FriendlyNames')) { $names = $cat['FriendlyNames'] }
    if ($names -is [System.Collections.IDictionary]) {
        foreach ($key in @($Sku, $clean)) {
            if ($names.Contains($key) -and "$($names[$key])" -match '(?i)\btrial\b|\bfree\b|\bviral\b') { return $true }
        }
    }
    return $false
}

function Get-LoaUnknownSkus {
    <#
    .SYNOPSIS
        The held licences the audit holds no word on: not understood by the catalogue AND not
        recognised free. What Build-UserContext stores as UnknownSkus, and what 070 reads
        (DUPLICATE_REVIEW beside one) and the CSV carries as 'Has Unknown SKU'.
    .DESCRIPTION
        A held, non-blank SKU is unknown when Test-SkuUnderstood says the catalogue holds no
        data about it (no price row, suite row or capability profile) AND Test-SkuRecognisedFree
        does not read it as free -- both against the SAME catalogue. A recognised-free licence is
        not an unknown one: an explicit 0.00-row licence never made 070 hedge, because its price
        row makes it understood, and a trial is free by the owner's ruling (2026-10-09: an
        unpriced trial counts as $0 / free and cannot justify a paid claim) the same way, so it
        must not hedge a paid duplicate beside it either. A named-only PAID licence (a Dynamics
        365 app, the 500-seat Microsoft 365 E3 spelling) and an unnamed one stay unknown.
        Returns the part numbers in held order, unrolled (nothing at all when none), so a caller
        wraps the call in @(...).
    .PARAMETER SkuList
        The held part numbers; blank entries are skipped.
    .PARAMETER SkuData
        Optional catalogue for both tests; the module-scope one otherwise.
    #>
    param(
        [AllowNull()] [string[]]$SkuList,
        $SkuData
    )
    foreach ($sku in @($SkuList | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })) {
        if (Test-SkuUnderstood -Sku $sku -SkuData $SkuData) { continue }
        if (Test-SkuRecognisedFree -Sku $sku -SkuData $SkuData) { continue }
        $sku
    }
}

function Get-LoaUnpricedPaidSkus {
    <#
    .SYNOPSIS
        The held licences the price list gives no price above zero and that are not recognised
        free: paid at an unknown price. What a card names when it words an account's cost.
    .DESCRIPTION
        ONE reading for every card that words a cost of 0: 010's paid-or-free test and the
        unpriced clause on each of its cards that books money, 030's never-signed-in leg that
        books nothing, 030's and 040's mixed-price note on the blocked shared-mailbox conversion
        card, and 125's free path. A cost of 0 on a seat is not evidence that the seat
        pays nothing. A licence with no price row adds nothing to AnnualCost and is PAID at an
        unknown price (Test-SkuRecognisedFree: free is a finding -- an explicit 0.00 row, a trial
        or free sign-up part number, or a product name that says Trial, Free or Viral; owner
        ruling 2026-10-09: an unpriced trial counts as $0 / free and cannot justify a paid claim).
        So a card may say "no financial impact" or "free SKU only" only when this list is empty,
        and otherwise names these licences (Get-UnpricedLicenseClause).
        The price is Get-SkuMonthlyPrice's, the figure AnnualCost sums; the free test reads the
        catalogue GIVEN, so a catalogue whose price list was not read recognises nothing as free
        (Test-SkuRecognisedFree's load gate).
        Returns the part numbers in held order, unrolled (nothing at all when none), so a caller
        wraps the call in @(...). Blank entries are skipped.
    .PARAMETER SkuList
        The held part numbers.
    .PARAMETER SkuData
        Optional catalogue for the free test; the module-scope one otherwise.
    #>
    param(
        [AllowNull()] [string[]]$SkuList,
        $SkuData
    )
    foreach ($sku in @($SkuList | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })) {
        if ((Get-SkuMonthlyPrice $sku) -gt 0) { continue }
        if (Test-SkuRecognisedFree -Sku $sku -SkuData $SkuData) { continue }
        $sku
    }
}

function Get-PlanCapabilities {
    param([string]$SkuPartNumber)
    if ($script:SkuData.PlanCapabilities.ContainsKey($SkuPartNumber)) { return $script:SkuData.PlanCapabilities[$SkuPartNumber] }
    if ($script:SkuData.PlanCapabilityAliases.ContainsKey($SkuPartNumber)) {
        return $script:SkuData.PlanCapabilities[$script:SkuData.PlanCapabilityAliases[$SkuPartNumber]]
    }
    return $null
}

function Merge-UserCapabilities {
    param([string[]]$SkuList)
    $merged = @{
        DefenderForO365 = $false; DefenderForEndpoint = $false
        DefenderForIdentity = $false; CloudAppSecurity = $false
        DLP = $false; AIPPlan1 = $false; AIPPlan2 = $false
        eDiscoveryStandard = $false; eDiscoveryPremium = $false
        AuditStandard = $false; AuditPremium = $false
        InsiderRisk = $false; IntunePlan1 = $false
        EntraIdTier = "Free"
        MdoP1 = $false; MdoP2 = $false
        MdeP1 = $false; MdeP2OrBusiness = $false
        Mdi = $false; MdcApps = $false; Xdr = $false
        DlpEmailFiles = $false; DlpTeams = $false; EndpointDlp = $false
    }
    $entraRank = @{ "Free" = 0; "P1" = 1; "P2" = 2 }
    foreach ($sku in $SkuList) {
        $caps = Get-PlanCapabilities $sku
        if (-not $caps) { continue }
        foreach ($field in @("DefenderForO365","DefenderForEndpoint","DefenderForIdentity",
                             "CloudAppSecurity","DLP","AIPPlan1","AIPPlan2",
                             "eDiscoveryStandard","eDiscoveryPremium",
                             "AuditStandard","AuditPremium","InsiderRisk","IntunePlan1",
                             "MdoP1","MdoP2","MdeP1","MdeP2OrBusiness",
                             "Mdi","MdcApps","Xdr",
                             "DlpEmailFiles","DlpTeams","EndpointDlp")) {
            if ($caps.ContainsKey($field) -and $caps[$field] -eq $true) {
                $merged[$field] = $true
            }
        }
        if ($caps.ContainsKey("EntraIdTier")) {
            $capRank = if ($entraRank.ContainsKey($caps["EntraIdTier"])) { $entraRank[$caps["EntraIdTier"]] } else { 0 }
            $curRank = if ($entraRank.ContainsKey($merged["EntraIdTier"])) { $entraRank[$merged["EntraIdTier"]] } else { 0 }
            if ($capRank -gt $curRank) { $merged["EntraIdTier"] = $caps["EntraIdTier"] }
        }
    }
    return $merged
}

#endregion

#region Static Data Initialization

function Initialize-SkuData {
    <#
    .SYNOPSIS
        Loads all SKU reference data (pricing, friendly names, suite mappings, capabilities).
        Returns a hashtable containing all reference data structures.
    .PARAMETER ScriptRoot
        Repository root directory. M365SkuData.json and M365SkuPricing.csv are read from its data folder.
    .PARAMETER PricingCsvPath
        Optional override path for SKU pricing CSV.
    .PARAMETER SkuDataPath
        Optional override path for M365SkuData.json.
    .PARAMETER SkuStalenessDays
        Days threshold for staleness warning (default: 90).
    .PARAMETER ForceSkuRefresh
        If set, abort when SKU data is missing or stale.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$ScriptRoot,
        [string]$PricingCsvPath,
        [string]$SkuDataPath,
        [int]$SkuStalenessDays = 90,
        [switch]$ForceSkuRefresh
    )

    # -- Minimal fallback friendly names --
    $skuFriendlyNames = @{
        "SPE_E3" = "Microsoft 365 E3"; "SPE_E5" = "Microsoft 365 E5"; "SPE_F1" = "Microsoft 365 F3"
        "SPB" = "Microsoft 365 Business Premium"; "ENTERPRISEPACK" = "Office 365 E3"
        "OFFICESUBSCRIPTION" = "Microsoft 365 Apps for Enterprise"
    }

    # -- Monthly EUR list prices (from CSV) --
    $skuMonthlyPrices = @{}
    $pricingCsvDefault = Join-Path $ScriptRoot 'data\M365SkuPricing.csv'
    $_pricingCsvFile   = if ($PricingCsvPath) { $PricingCsvPath } else { $pricingCsvDefault }
    if (Test-Path $_pricingCsvFile) {
        $csvPrices = Import-Csv $_pricingCsvFile
        $_priceParseFails = 0
        foreach ($row in $csvPrices) {
            if (-not $row.SkuPartNumber -or -not $row.MonthlyPriceEUR) { continue }
            # TryParse (InvariantCulture) -- a single malformed price cell ("N/A", "TBD",
            # locale-mismatched) must NOT throw and abort the entire run at startup. Bad
            # rows are skipped (the SKU then resolves to EUR 0.00) and counted for a warning.
            # NumberStyles::Number (not ::Any) so parentheses-negatives "(8.70)" and currency
            # symbols are rejected rather than silently sign-flipping/corrupting a price; the
            # explicit -ge 0 guard rejects an authored leading-minus price as nonsensical.
            $_price = [decimal]0
            if ([decimal]::TryParse($row.MonthlyPriceEUR, [System.Globalization.NumberStyles]::Number,
                [System.Globalization.CultureInfo]::InvariantCulture, [ref]$_price) -and $_price -ge 0) {
                # Duplicate-key detection: two rows for the same partnumber with different prices
                # is a silent money-integrity bug (last-wins CSV load order decides savings math).
                # Keep loading (last-wins) but make a conflicting duplicate loud instead of silent.
                if ($skuMonthlyPrices.ContainsKey($row.SkuPartNumber) -and $skuMonthlyPrices[$row.SkuPartNumber] -ne $_price) {
                    Write-Log -Message "SKU pricing CSV: duplicate partnumber '$($row.SkuPartNumber)' with conflicting prices (EUR $($skuMonthlyPrices[$row.SkuPartNumber]) vs EUR $_price) - last-wins, using EUR $_price." -Level WARN
                }
                $skuMonthlyPrices[$row.SkuPartNumber] = $_price
            } else {
                $_priceParseFails++
            }
        }
        if ($_priceParseFails -gt 0) {
            Write-Warning "SKU pricing CSV: $_priceParseFails row(s) had an unparseable MonthlyPriceEUR and were skipped (those SKUs default to EUR 0.00)."
        }
        if ($env:LOA_OUTPUT_PROFILE -ne 'Secure') {
            Write-Host "  Loaded $(@($csvPrices).Count) SKU price(s) from $_pricingCsvFile" -ForegroundColor Green
        }
    } else {
        Write-Warning "SKU pricing CSV not found: $_pricingCsvFile - all SKUs will default to EUR 0.00."
    }

    # -- M365SkuData.json --
    $skuJsonPath = if ($SkuDataPath) { $SkuDataPath } else { Join-Path $ScriptRoot 'data\M365SkuData.json' }
    $skuDataDate = $null
    $skuDataAge  = -1
    $skuDataLoaded = $false
    $jsonData = $null

    if (Test-Path $skuJsonPath) {
        try {
            $jsonRaw  = Get-Content $skuJsonPath -Raw -ErrorAction Stop
            $jsonData = $jsonRaw | ConvertFrom-Json
            if ($jsonData.PSObject.Properties['skuFriendlyNames'] -and $jsonData.skuFriendlyNames) {
                foreach ($prop in $jsonData.skuFriendlyNames.PSObject.Properties) {
                    $skuFriendlyNames[$prop.Name] = $prop.Value
                }
            }
            if ($jsonData.PSObject.Properties['skuMonthlyPricesEUR']) {
                foreach ($prop in $jsonData.skuMonthlyPricesEUR.PSObject.Properties) {
                    # ConvertFrom-Json reads 9.99 as a [double]: ConvertTo-StableDecimal gives the 9.99 a [decimal] cast gave on .NET 10.
                    $_jsonPrice = ConvertTo-StableDecimal $prop.Value
                    # The JSON price block wins over the CSV (last-wins, kept). When it changes a price the CSV
                    # already holds, say so in the log, as the CSV's own duplicate-partnumber case above does: a
                    # silent override lets a catalogue figure decide savings math without anyone having chosen it.
                    # An equal price is no override, and a part number only in the JSON is an addition.
                    if ($skuMonthlyPrices.ContainsKey($prop.Name) -and $skuMonthlyPrices[$prop.Name] -ne $_jsonPrice) {
                        $_csvText  = $skuMonthlyPrices[$prop.Name].ToString('0.00##', [System.Globalization.CultureInfo]::InvariantCulture)
                        $_jsonText = $_jsonPrice.ToString('0.00##', [System.Globalization.CultureInfo]::InvariantCulture)
                        Write-Log -Message "SKU pricing: M365SkuData.json skuMonthlyPricesEUR overrides the CSV list price for partnumber '$($prop.Name)' (EUR $_csvText in the CSV vs EUR $_jsonText in the JSON) - last-wins, using the JSON price, EUR $_jsonText." -Level WARN
                    }
                    $skuMonthlyPrices[$prop.Name] = $_jsonPrice
                }
            }
            $skuDataLoaded = $true
            $metaProp = $jsonData.PSObject.Properties['_meta']
            if ($metaProp -and $metaProp.Value -match 'Last updated:\s*(?<skuDate>\d{4}-\d{2}-\d{2})') {
                $skuDataDate = [datetime]::ParseExact($Matches['skuDate'], 'yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture)
                $skuDataAge  = [int](New-TimeSpan -Start $skuDataDate -End (Get-Date)).TotalDays
                if ($skuDataAge -gt $SkuStalenessDays) {
                    Write-Warning "M365SkuData.json is $skuDataAge days old (threshold: ${SkuStalenessDays}d). Refresh the names with tools/Update-SkuFriendlyNames.ps1: run it with -CsvPath <Microsoft licensing CSV> for a report, review the report and the prices, rerun it with -Apply, then update the 'Last updated' date in its _meta line."
                }
            }
            $skuNameCount  = if ($jsonData.PSObject.Properties['skuFriendlyNames']) { @($jsonData.skuFriendlyNames.PSObject.Properties).Count } else { 0 }
            $skuPriceCount = if ($jsonData.PSObject.Properties['skuMonthlyPricesEUR']) { @($jsonData.skuMonthlyPricesEUR.PSObject.Properties).Count } else { 0 }
            if ($env:LOA_OUTPUT_PROFILE -ne 'Secure') {
                Write-Host "  Loaded SKU naming/pricing from $skuJsonPath ($skuNameCount names, $skuPriceCount prices)" -ForegroundColor Green
            }
        } catch {
            Write-Log "Failed to parse SKU JSON ($skuJsonPath)" -Level ERROR -ErrorRecord $_
            Write-Warning "Failed to parse SKU JSON ($skuJsonPath): $($_.Exception.Message) - using CSV pricing only."
        }
    } elseif ($SkuDataPath) {
        Write-Warning "SKU data file not found: $SkuDataPath - using CSV pricing only."
    }

    # -- ForceSkuRefresh gate --
    if ($ForceSkuRefresh) {
        $abortReason = $null
        if (-not (Test-Path $skuJsonPath)) { $abortReason = "M365SkuData.json not found at $skuJsonPath." }
        elseif (-not $skuDataLoaded)       { $abortReason = "M365SkuData.json failed to load." }
        elseif ($skuDataAge -lt 0)         { $abortReason = "M365SkuData.json has no 'Last updated' date in _meta." }
        elseif ($skuDataAge -gt $SkuStalenessDays) { $abortReason = "SKU data is ${skuDataAge}d old (threshold: ${SkuStalenessDays}d)." }
        if ($abortReason) {
            throw "ABORT (-ForceSkuRefresh): $abortReason Refresh the names with tools/Update-SkuFriendlyNames.ps1: run it with -CsvPath <Microsoft licensing CSV> for a report, review the report and the prices, rerun it with -Apply, then update the 'Last updated' date in its _meta line."
        }
    }

    # -- Suite includes (inline fallbacks + JSON overrides) --
    # Keep in lockstep with M365SkuData.json suiteIncludes (packaging 2026: E3 gains
    # ATP_ENTERPRISE; M365 E3/E5 gain the Intune P2/Remote Help/Advanced Analytics trio,
    # E5 additionally EPM/Cloud PKI/EAM).
    $suiteIncludes = @{
        "SPE_E3" = @("EXCHANGESTANDARD","EXCHANGEENTERPRISE","EXCHANGE_ARCHIVE","SHAREPOINTSTANDARD","SHAREPOINTENTERPRISE","MCOSTANDARD","OFFICESUBSCRIPTION","INTUNE_A","AAD_PREMIUM","RIGHTSMANAGEMENT","ATP_ENTERPRISE","MDE_LITE","FLOW_FREE","POWERAPPS_VIRAL","STREAM","TEAMS1","TEAMS_EXPLORATORY","INTUNE_P2","INTUNE_REMOTE_HELP","INTUNE_ADVANCED_ANALYTICS")
        "SPE_E5" = @("EXCHANGESTANDARD","EXCHANGEENTERPRISE","EXCHANGE_ARCHIVE","SHAREPOINTSTANDARD","SHAREPOINTENTERPRISE","MCOSTANDARD","OFFICESUBSCRIPTION","INTUNE_A","AAD_PREMIUM","AAD_PREMIUM_P2","EMSPREMIUM","RIGHTSMANAGEMENT","ATP_ENTERPRISE","THREAT_INTELLIGENCE","MCOEV","MCOMEETADV","INFORMATION_PROTECTION_COMPLIANCE","POWER_BI_PRO","ATA","ADALLOM_S_STANDALONE","WIN_DEF_ATP","FLOW_FREE","POWERAPPS_VIRAL","STREAM","TEAMS1","TEAMS_EXPLORATORY","INTUNE_P2","INTUNE_REMOTE_HELP","INTUNE_ADVANCED_ANALYTICS","INTUNE_EPM","INTUNE_CLOUD_PKI","INTUNE_EAM")
        "SPB" = @("EXCHANGESTANDARD","EXCHANGE_ARCHIVE","SHAREPOINTSTANDARD","MCOSTANDARD","O365_BUSINESS","INTUNE_A","AAD_PREMIUM","ATP_ENTERPRISE","MDE_SMB","RIGHTSMANAGEMENT")
        "O365_BUSINESS_ESSENTIALS" = @("EXCHANGESTANDARD","SHAREPOINTSTANDARD","MCOSTANDARD","TEAMS1")
        "SMB_BUSINESS_ESSENTIALS"  = @("EXCHANGESTANDARD","SHAREPOINTSTANDARD","MCOSTANDARD","TEAMS1")
        "M365_BUSINESS_BASIC"      = @("EXCHANGESTANDARD","SHAREPOINTSTANDARD","MCOSTANDARD","TEAMS1")
        "O365_BUSINESS_PREMIUM"    = @("EXCHANGESTANDARD","SHAREPOINTSTANDARD","MCOSTANDARD","O365_BUSINESS","INTUNE_A","AAD_PREMIUM","TEAMS1")
        "M365_BUSINESS_STANDARD"   = @("EXCHANGESTANDARD","SHAREPOINTSTANDARD","MCOSTANDARD","O365_BUSINESS","TEAMS1")
    }

    $addOnBundles = [System.Collections.Generic.HashSet[string]]::new(
        [string[]]@("EMS","EMSPREMIUM",
                    "IDENTITY_THREAT_PROTECTION","IDENTITY_THREAT_PROTECTION_FOR_EMS_E5",
                    "SPE_F5_SEC","SPE_F5_SECCOMP","M365_SECURITY_COMPLIANCE_FOR_FLW",
                    "DEFENDER_SUITE_FLW","PURVIEW_SUITE_FLW",
                    "M365_DEFENDER_SUITE_BUSINESS","M365_PURVIEW_SUITE_BUSINESS",
                    "ENTRA_SUITE","INTUNE_SUITE"),
        [StringComparer]::OrdinalIgnoreCase)

    $skuCoverageAliases = @{ "ADALLOM_STANDALONE"="ADALLOM_S_STANDALONE"; "DEFENDER_ENDPOINT_P1"="MDE_LITE"; "DEFENDER_ENDPOINT_P2"="WIN_DEF_ATP"; "DEFENDER_BUSINESS"="MDE_SMB"; "MDE_SMB"="WIN_DEF_ATP"; "MDATP_XPLAT"="WIN_DEF_ATP" }

    # Kiosk / device-bound account SKU shape (per-device licenses with no productivity entitlement).
    # Drives 035-DeviceAccount classification. Override-able via M365SkuData.json deviceClassSkus.
    $deviceClassSkus = @('INTUNE_A_D','MDATP_XPLAT')

    # Per-suite mailbox quota overrides in GB (partnumber -> quota). Microsoft's summer 2026
    # packaging update raised the Business-family primary mailbox from 50 GB to 100 GB while
    # standalone EXO Plan 1 and O365 E1 stay at 50 GB -- an Exchange-tier token alone can no
    # longer distinguish them. Populated from M365SkuData.json mailboxQuotaOverrideGB;
    # consumers (170-StorageWarnings, 080-FrontlinePipeline) fall back to the tier default
    # when a SKU has no override row.
    $mailboxQuotaOverrideGB = @{}

    $planCapabilities = @{}
    $planCapabilityAliases = @{
        "MICROSOFT365_E3" = "SPE_E3"; "MICROSOFT365_E5" = "SPE_E5"; "DEVELOPERPACK_E5" = "SPE_E5"
        "SMB_BUSINESS_ESSENTIALS" = "O365_BUSINESS_ESSENTIALS"; "M365_BUSINESS_BASIC" = "O365_BUSINESS_ESSENTIALS"
        "M365_BUSINESS_STANDARD" = "O365_BUSINESS_PREMIUM"; "SMB_BUSINESS_PREMIUM" = "O365_BUSINESS_PREMIUM"
        "SMB_BUSINESS" = "O365_BUSINESS"
    }

    # -- Phase 2: Load licensing matrices from M365SkuData.json --
    $premiumSuites = @("SPE_E3","SPE_E5","ENTERPRISEPACK","ENTERPRISEPREMIUM","MICROSOFT365_E3","MICROSOFT365_E5",
                        "SPE_E5_NOPSTNCONF","ENTERPRISEPREMIUM_NOPSTNCONF",
                        "M365EDU_A3_FACULTY","M365EDU_A3_STUDENT","M365EDU_A5_FACULTY","M365EDU_A5_STUDENT","M365EDU_A5_STUUSEBNFT")

    if ($skuDataLoaded -and $jsonData) {
        if ($jsonData.PSObject.Properties['suiteIncludes']) {
            foreach ($prop in $jsonData.suiteIncludes.PSObject.Properties) {
                $suiteIncludes[$prop.Name] = @($prop.Value)
            }
        }
        if ($jsonData.PSObject.Properties['planCapabilities']) {
            foreach ($prop in $jsonData.planCapabilities.PSObject.Properties) {
                $ht = @{}
                foreach ($cap in $prop.Value.PSObject.Properties) {
                    $val = $cap.Value
                    if ($cap.Name -eq 'MaxUsers' -and $val -eq 0) { $val = [int]::MaxValue }
                    $ht[$cap.Name] = $val
                }
                $planCapabilities[$prop.Name] = $ht
            }
        }
        if ($jsonData.PSObject.Properties['planCapabilityAliases']) {
            foreach ($prop in $jsonData.planCapabilityAliases.PSObject.Properties) {
                $planCapabilityAliases[$prop.Name] = $prop.Value
            }
        }
        if ($jsonData.PSObject.Properties['addOnBundles']) {
            foreach ($item in $jsonData.addOnBundles) { [void]$addOnBundles.Add($item) }
        }
        if ($jsonData.PSObject.Properties['premiumSuites']) {
            $premiumSuites = @($jsonData.premiumSuites)
        }
        if ($jsonData.PSObject.Properties['skuCoverageAliases']) {
            foreach ($prop in $jsonData.skuCoverageAliases.PSObject.Properties) {
                $skuCoverageAliases[$prop.Name] = $prop.Value
            }
        }
        if ($jsonData.PSObject.Properties['deviceClassSkus']) {
            $deviceClassSkus = @($jsonData.deviceClassSkus)
        }
        if ($jsonData.PSObject.Properties['mailboxQuotaOverrideGB']) {
            foreach ($prop in $jsonData.mailboxQuotaOverrideGB.PSObject.Properties) {
                $mailboxQuotaOverrideGB[$prop.Name] = [int]$prop.Value
            }
        }
        if ($env:LOA_OUTPUT_PROFILE -ne 'Secure') {
            Write-Host "  Loaded licensing matrices: $($suiteIncludes.Count) suites, $($planCapabilities.Count) capability profiles, $($planCapabilityAliases.Count) aliases" -ForegroundColor Green
        }
    } elseif (-not $skuDataLoaded) {
        Write-Warning "M365SkuData.json not loaded - using minimal inline fallbacks."
    }

    # -- Static reference lists --
    # D4 (2026-07-21, PR-5 Task C2): MDATP_XPLAT (Microsoft Defender for Endpoint P2_XPLAT,
    # the cross-platform standalone spelling) added beside WIN_DEF_ATP/DEFENDER_ENDPOINT_P2 --
    # same product family, same WINDEFATP service plan (871d91ec-ec1a-452b-a83f-bd76c7d770ef),
    # Learn-verified via licensing-service-plan-reference (PR #87, re-confirmed live here).
    # Previously it counted toward the inversion math only indirectly, via its WIN_DEF_ATP
    # SkuCoverageAliases entry inside 085's separate co-held-SKU classification loop (rendered
    # as a "fully contained in" superseded note, no savings contribution). Listing it here
    # routes it through the same paid/priced/absorbed pipeline as its siblings; the existing
    # family-aware absorbed-set in 085-SuiteInversion.ps1 already restricts absorption to
    # M365-family targets (Office 365 E5's suiteIncludes carries no WINDEFATP), so no other
    # code change was needed to keep D4 scoped to M365 family only.
    $e5AddOns = @("THREAT_INTELLIGENCE","MCOEV","MCOMEETADV",
                  "AAD_PREMIUM_P2","INFORMATION_PROTECTION_COMPLIANCE","POWER_BI_PRO",
                  "WIN_DEF_ATP","DEFENDER_ENDPOINT_P2","MDATP_XPLAT",
                  "ATA","ADALLOM_STANDALONE",
                  "IDENTITY_THREAT_PROTECTION","IDENTITY_THREAT_PROTECTION_FOR_EMS_E5")
    # DR-020a (PR-2 Task 18): Unattended-License / HUB M3 spellings added -- both resolve
    # to the SPE_E3 family via planCapabilityAliases, so an E3+add-on inversion check must
    # see them as E3 suites too. Microsoft_365_E3_Extra_Features is deliberately NOT here
    # (adversarial-review HIGH): Learn (GUID f5b15d67) shows it is an ADD-ON only -- Avatars
    # for Teams, Bing Chat Enterprise, Clipchamp, Loop, Universal Print, Windows Autopatch --
    # with no Office/Exchange/Teams/Intune service plan; listing it as an E3 base made 082
    # treat it as desktop-entitling (compliance false-negative) and let 085's order-dependent
    # first-match pick resolve to an unpriced add-on (real inversion finding suppressed).
    $e3Suites = @("SPE_E3","ENTERPRISEPACK","MICROSOFT365_E3","M365EDU_A3_FACULTY","M365EDU_A3_STUDENT",
                  "Microsoft_365_E3_(no_Teams)","O365_w/o Teams Bundle_M3",
                  "Microsoft_365_E3_EEA_(no_Teams)_Unattended_License",
                  "O365_w/o Teams Bundle_M3_(500_seats_min)_HUB",
                  "O365_w/o_Teams_Bundle_E3","Office_365_E3_(no_Teams)")

    $expensiveStandalone = @{
        "VISIOCLIENT"         = "Visio Plan 2"
        "VISIOONLINE_PLAN1"   = "Visio Plan 1"
        "PROJECTPROFESSIONAL" = "Planner and Project Plan 3"
        "PROJECTPREMIUM"      = "Planner and Project Plan 5"
        "PROJECTESSENTIALS"   = "Project Online Essentials"
        "POWER_BI_PRO"        = "Power BI Pro"
        # PPU String ID per Microsoft Learn licensing-service-plan-reference is
        # PBI_PREMIUM_PER_USER (GUID c1d032e0); the legacy repo literal
        # POWER_BI_PREMIUM_PER_USER is kept for existing fixtures. The former
        # POWER_BI_PREMIUM_P entry was an undocumented literal mislabeled as PPU
        # (M365SkuData.json calls it capacity) -- removed 2026-07-04.
        "POWER_BI_PREMIUM_PER_USER" = "Power BI Premium Per User"
        "PBI_PREMIUM_PER_USER"      = "Power BI Premium Per User"
        "Microsoft_Teams_Premium" = "Teams Premium"
        # 2026-10-11: the current part number and the departmental spelling are priced (8.70, like the
        # introductory-pricing SKU above), so 095's per-SKU loop reaches them and claims an idle seat
        # FIRST; 100's Teams Premium + Copilot overlap then stands down on 095's FlaggedSkus stamp
        # (Test-SkuClaimedByPrior), one claimant per seat. They are the spellings of
        # SkuData.TeamsPremiumSkus, the set 095's organiser branch and 100 both read; the fourth
        # member, Teams_Premium_for_Faculty (education, unpriced), stays out of this map.
        "M365_TEAMS_PREMIUM" = "Teams Premium"
        "Teams_Premium_(for_Departments)" = "Teams Premium"
        # Standalone Microsoft 365 Audio Conferencing (2.31/mo). Priced
        # (M365SkuPricing.csv) and named (M365SkuData.json) already; added here so
        # 095-Shelfware's per-SKU loop evaluates a standalone MCOMEETADV holder. Idle
        # signal is PSTN / Audio Conferencing dial-in evidence (Test-HasPstnEvidence),
        # handled by 095's dedicated MCOMEETADV branch -- NOT the generic app-activity
        # branch. A suite-BUNDLED MCOMEETADV is 250-AudioConfShelfware's territory (a
        # standalone holder holds none of 250's E5 suite spellings, so the two are
        # mutually exclusive by SKU membership).
        "MCOMEETADV" = "Microsoft 365 Audio Conferencing"
    }

    $teamsPhoneSkus  = [System.Collections.Generic.HashSet[string]]::new(
        [string[]]@("MCOEV","MCOEV_DOD","MCOEV_GOV","PHONESYSTEM_VIRTUALUSER",
                    "MCOTEAMS_ESSENTIALS","TEAMS_PHONE_STANDARD"),
        [System.StringComparer]::OrdinalIgnoreCase)
    # 2026-10-12 (licence expert rulings of 2026-10-11, filed from the review of PR #356): the six
    # spellings after the GOV pair were catalogue names outside this set, so a Teams Phone holder
    # beside one read as "no Microsoft Calling Plan detected" and none was ever priced as shelfware.
    # Every member is a calling plan for 105's route check, 160's room-permitted read and the
    # Teams-dependent add-on note; the two SUBSETS below say what 105's two read sites must NOT do
    # with four of them. Prices: MCOPSTN_6, MCOPSTN5_US, MCOPSTNEAU2 and the US pay-as-you-go
    # spelling have no price row (105 reports them at Review with no figure until the owner prices
    # them); MCOPSTNPP has none either and must never get a shelfware figure.
    $callingPlanSkus = [System.Collections.Generic.HashSet[string]]::new(
        [string[]]@("MCOPSTN1","MCOPSTN2","MCOPSTN5","MCOPSTN_5","MCOPSTNC",
                    "MCOPSTN_1_GOV","MCOPSTN_2_GOV",
                    "Microsoft_Teams_Calling_Plan_pay_as_you_go_(country_zone_1)",
                    "Microsoft_Teams_Calling_Plan_pay_as_you_go_(country_zone_1_US)",
                    "MCOPSTN_6","MCOPSTN5_US","MCOPSTNEAU2","MCOPSTNPP"),
        [System.StringComparer]::OrdinalIgnoreCase)
    # Consumption billing, USD 0 idle: Communications Credits (MCOPSTNC) and the legacy PSTN Usage
    # Calling Plan (MCOPSTNPP, pay per minute, service plan MCOPSTN3). Never shelfware, never a
    # right-size target; 105's shelfware loop skips them, 060 and 274 list them beside the other
    # billing vehicles. Both are members of $callingPlanSkus: a holder has a route.
    $callingPlanConsumptionSkus = [System.Collections.Generic.HashSet[string]]::new(
        [string[]]@("MCOPSTNC","MCOPSTNPP"),
        [System.StringComparer]::OrdinalIgnoreCase)
    # A fixed per-user fee that grants a phone number and 0 calling minutes: the pay-as-you-go
    # plan (1.73 for zone 1). A zero-call holder's fee is real shelfware (105 prices it), but the
    # plan is an outbound route only beside Communications Credits -- held without them, 105's
    # Teams Phone card says so in its own sentence instead of reading the plan as a route.
    $callingPlanZeroMinuteSkus = [System.Collections.Generic.HashSet[string]]::new(
        [string[]]@("Microsoft_Teams_Calling_Plan_pay_as_you_go_(country_zone_1)",
                    "Microsoft_Teams_Calling_Plan_pay_as_you_go_(country_zone_1_US)"),
        [System.StringComparer]::OrdinalIgnoreCase)

    # BF-076: SPE_E3_RPA1 ("Microsoft 365 E3 - Unattended License", EUR 84.00/mo) is NOT a
    # Copilot add-on -- it is a full E3 SUITE licensed for unattended RPA automation, and it
    # is deliberately absent from CopilotQualifyingSkus below. Carrying it here made every
    # consumer that does not filter it locally read an E3 suite as a Copilot seat:
    #   - 100-CopilotAdoption booked its EUR 1008.00/yr as a COPILOT_RECLAIM at Confidence
    #     High (and, holding it alone, asserted "no qualifying base license detected" about
    #     an E3 suite), and on a genuine Copilot co-hold its price could win the add-on pick.
    #   - 050-NoActivity rendered a false "this account holds a Copilot license" note and
    #     demoted its Confidence on it.
    # 025-NonHumanPremium owns this SKU (it adds it to its own premium-suite set, and does
    # not read this list at all). The two consumers that already filtered it locally
    # (Get-CopilotCoHeldNote above, 026-NonHumanAddon) KEEP those filters as belt-and-braces:
    # both also carry a no-SkuData fallback list of their own that still names the literal.
    # BF-127 (2026-08-19): MICROSOFT_COPILOT is DROPPED -- it is not a Microsoft String ID (absent
    # from the licensing-service-plan-reference), it never appeared in any real inventory, and its
    # only effect was an unpriced canonical candidate that could quote EUR 0.00 at Confidence High.
    # BF-129: M365_Copilot (a809996b, "Microsoft Copilot for Microsoft 365") IS a documented String
    # ID and joins the list (its friendly name was already in M365SkuData.json). It is the SAME
    # product as Microsoft_365_Copilot under Microsoft's other String ID and is priced at the same
    # 27.30 since v0.9.137; 100's unpriced-pick guard (Review / Savings=0 naming the SKU) stays in
    # place for any future spelling that lacks a CSV row.
    # 2026-10-01: MICROSOFT_365_COPILOT_FOR_BUSINESS is the String ID a tenant reported for
    # Microsoft 365 Copilot Business; Microsoft_365_Copilot_Business (on this list since the
    # v0.7.1 import) stays. Both carry the same CSV price, so the seat is named, priced and
    # held to the Business-base rule whichever spelling the tenant uses. M365-Heatmap.ps1's
    # $copilotPriceSkus mirrors this list (lockstep test in HeatmapHtml.Tests.ps1).
    $copilotProductivitySkus = @("Microsoft_365_Copilot","M365_Copilot")
    $copilotBusinessSkus     = @("Microsoft_365_Copilot_Business","MICROSOFT_365_COPILOT_FOR_BUSINESS")
    $copilotSecuritySkus     = @("MICROSOFT_SECURITY_COPILOT")
    $copilotStudioSkus       = @("COPILOT_STUDIO")

    $businessFamilySkus = @("O365_BUSINESS","O365_BUSINESS_ESSENTIALS","O365_BUSINESS_PREMIUM",
                            "SMB_BUSINESS","SMB_BUSINESS_ESSENTIALS","SMB_BUSINESS_PREMIUM",
                            "SPB","M365_BUSINESS_BASIC","M365_BUSINESS_STANDARD")

    $exoPlan2Skus = @("EXCHANGEENTERPRISE","EXCHANGE_S_ENTERPRISE")

    $businessNoSecurity = @("O365_BUSINESS_ESSENTIALS","SMB_BUSINESS_ESSENTIALS",
                            "O365_BUSINESS_PREMIUM","SMB_BUSINESS_PREMIUM",
                            "O365_BUSINESS","SMB_BUSINESS",
                            "M365_BUSINESS_BASIC","M365_BUSINESS_STANDARD",
                            "Microsoft_365_Business_Basic_(no Teams)",
                            "Microsoft_365_Business_Basic_EEA_(no_Teams)",
                            "MICROSOFT_365_BUSINESS_STANDARD_NO_TEAMS",
                            "Microsoft_365_Business_Standard_EEA_(no_Teams)",
                            "Office_365_w/o_Teams_Bundle_Business_Standard")
    $businessPremiumSkus = @("SPB","Office_365_w/o_Teams_Bundle_Business_Premium",
                            "Microsoft_365_Business_Premium_(no_Teams)")

    $entraGovSkus   = @("ENTRA_ID_GOVERNANCE","ENTRA_ID_GOVERNANCE_P2",
                         "ENTRA_ID_GOVERNANCE_FLW","ENTRA_ID_GOVERNANCE_P2_FLW")
    $entraSuiteSkus = @("ENTRA_SUITE","ENTRA_SUITE_FLW")
    $intuneSuiteSkus = @("INTUNE_SUITE","INTUNE_REMOTE_HELP","INTUNE_ADVANCED_ANALYTICS",
                          "INTUNE_EPM","INTUNE_CLOUD_PKI")
    $audit10YearSkus = @("COMPLIANCE_AUDIT_10YEAR","M365_COMPLIANCE_AUDIT_10YEAR")
    $privaSkus       = @("PRIVA_RISK_MANAGEMENT","PRIVA_SUBJECT_RIGHTS_REQUEST",
                          "PRIVACY_MANAGEMENT","PRIVACY_MANAGEMENT_RISK")
    $flwDefenderSkus = @("DEFENDER_ENDPOINT_P1_FLW","DEFENDER_ENDPOINT_P2_FLW",
                          "MDO_P1_FLW","MDO_P2_FLW","DEFENDER_SUITE_FLW")
    $advancedSecCompAddons = [System.Collections.Generic.HashSet[string]]::new(
        [string[]]($entraGovSkus + $entraSuiteSkus + $intuneSuiteSkus + $audit10YearSkus + $privaSkus),
        [StringComparer]::OrdinalIgnoreCase)

    $businessStandardSkus = @("O365_BUSINESS_PREMIUM","SMB_BUSINESS_PREMIUM",
                              "M365_BUSINESS_STANDARD",
                              "Microsoft_365_Business_Standard_EEA_(no_Teams)",
                              "MICROSOFT_365_BUSINESS_STANDARD_NO_TEAMS",
                              "Office_365_w/o_Teams_Bundle_Business_Standard")
    # RC4: the no-Teams (EEA-unbundled) Business Standard variants. A no-Teams holder must be
    # downgraded to no-Teams Business Basic, not the with-Teams O365_BUSINESS_ESSENTIALS. Kept as
    # a SEPARATE list -- do NOT fold into or subtract from $businessStandardSkus, which
    # 082-FrontlineComplianceBreach consumes wholesale as a desktop-entitling list.
    $businessStandardNoTeamsSkus = @("Microsoft_365_Business_Standard_EEA_(no_Teams)",
                                     "MICROSOFT_365_BUSINESS_STANDARD_NO_TEAMS",
                                     "Office_365_w/o_Teams_Bundle_Business_Standard")

    # -- Copilot-qualifying base licenses --
    # Source: https://learn.microsoft.com/microsoft-365/copilot/microsoft-365-copilot-licensing
    #         https://learn.microsoft.com/microsoft-365/copilot/microsoft-365-copilot-minimum-requirements
    # Partnumber strings pulled from families already resolved elsewhere in this codebase
    # (see $e3Suites, $businessNoSecurity, $businessStandardSkus, $businessPremiumSkus above,
    # plus M365SkuData.json planCapabilityAliases) to keep exact string forms consistent,
    # including EEA / "(no Teams)" variants. This is deliberately NOT "any paid SKU" --
    # it is the literal Learn-published qualifying list (E7/E5/E3, F1/F3, Business Basic/
    # Standard/Premium, Apps for business/enterprise, O365 E1/E3/E5/F3, Teams Essentials/
    # Enterprise/EEA, Exchange/SharePoint/OneDrive Kiosk+P1+P2, Planner P1, Project P3/P5/
    # Online Essentials, Visio P1/P2, Clipchamp, Education A1-A5).
    $copilotQualifyingSkus = [System.Collections.Generic.HashSet[string]]::new(
        [string[]]@(
            # Microsoft 365 E7/E5/E3 (incl. no-Teams/EEA variants)
            "SPE_E5","SPE_E5_NOPSTNCONF","SPE_E5_CALLINGMINUTES",
            "Microsoft_365_E5_(no_Teams)","Microsoft_365_E5_EEA_(no_Teams)_with_Calling_Minutes",
            "Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing",
            "Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing_(500_seats_min)_HUB",
            "Microsoft_365_E5_without_Audio_Conferencing",
            "O365_w/o_Teams_Bundle_M5","O365_w/o_Teams_Bundle_M5_(500_seats_min)_HUB",
            "MICROSOFT365_E5",
            "SPE_E3","ENTERPRISEPACK","MICROSOFT365_E3",
            "Microsoft_365_E3_(no_Teams)","Microsoft_365_E3_EEA_(no_Teams)_Unattended_License",
            "O365_w/o Teams Bundle_M3","O365_w/o Teams Bundle_M3_(500_seats_min)_HUB",
            "O365_w/o_Teams_Bundle_E3","Office_365_E3_(no_Teams)",
            # Microsoft 365 F1/F3
            "M365_F1","M365_F1_COMM","Microsoft_365_F1_EEA_(no_Teams)",
            "SPE_F1","Microsoft_365_F3_EEA_(no_Teams)",
            # Microsoft 365 Business Basic/Standard/Premium (incl. no-Teams/EEA variants)
            "O365_BUSINESS_ESSENTIALS","SMB_BUSINESS_ESSENTIALS","M365_BUSINESS_BASIC",
            "Microsoft_365_Business_Basic_(no Teams)","Microsoft_365_Business_Basic_EEA_(no_Teams)",
            "O365_BUSINESS_PREMIUM","SMB_BUSINESS_PREMIUM","M365_BUSINESS_STANDARD",
            "Microsoft_365_Business_Standard_EEA_(no_Teams)","MICROSOFT_365_BUSINESS_STANDARD_NO_TEAMS",
            "Office_365_w/o_Teams_Bundle_Business_Standard",
            "SPB","Office_365_w/o_Teams_Bundle_Business_Premium","Microsoft_365_Business_Premium_(no_Teams)",
            "Microsoft_365_ Business_ Premium_(no Teams)",
            # Microsoft 365 Apps for business / for enterprise
            "O365_BUSINESS","OFFICESUBSCRIPTION",
            # Office 365 E1/E3/E5/F3
            "STANDARDPACK","Office_365_E1_(no_Teams)","Office_365_w/o_Teams_Bundle_E1",
            "ENTERPRISEPREMIUM","ENTERPRISEPREMIUM_NOPSTNCONF",
            "Office_365_E5_EEA_(no_Teams)_without_Audio_Conferencing",
            "Office_365_w/o_Teams_Bundle_E5",
            "DESKLESSPACK","Office_365_F3_EEA_(no_Teams)",
            # Microsoft Teams Essentials / Enterprise / EEA
            "Teams_Ess","TEAMS_ESSENTIALS_AAD","Microsoft_Teams_Enterprise_New","Microsoft_Teams_EEA_New",
            # Exchange Online Kiosk / Plan 1 / Plan 2
            "EXCHANGEDESKLESS","EXCHANGESTANDARD","EXCHANGEENTERPRISE",
            # SharePoint Online Kiosk / Plan 1 / Plan 2
            "SHAREPOINTDESKLESS","SHAREPOINTSTANDARD","SHAREPOINTENTERPRISE",
            # OneDrive for Business Plan 1 / Plan 2
            "WACONEDRIVESTANDARD","WACONEDRIVEENTERPRISE",
            # Planner Plan 1
            "PROJECT_P1",
            # Project Plan 3 / Plan 5 / Online Essentials
            "PROJECTPROFESSIONAL","PROJECTPREMIUM","PROJECTESSENTIALS",
            # Visio Plan 1 / Plan 2
            "VISIOONLINE_PLAN1","VISIOCLIENT",
            # Clipchamp
            "Clipchamp_Standard","Clipchamp_Premium","Clipchamp_Premium_Add_on",
            # Education A1-A5
            "M365EDU_A1","M365EDU_A3_FACULTY","M365EDU_A3_STUDENT",
            "M365EDU_A5_FACULTY","M365EDU_A5_STUDENT","M365EDU_A5_STUUSEBNFT"
        ),
        [StringComparer]::OrdinalIgnoreCase)

    # -- Teams Premium (4 real partnumbers per licensing-service-plan-reference) --
    # M365_TEAMS_PREMIUM is the current "Microsoft Teams Premium" part number on Microsoft's
    # 2026-10-08 licensing list; Microsoft_Teams_Premium is the introductory-pricing SKU
    # ("Microsoft Teams Premium Introductory Pricing"). Tenants hold either, so both are listed.
    $teamsPremiumSkus = @("Microsoft_Teams_Premium","M365_TEAMS_PREMIUM","Teams_Premium_(for_Departments)","Teams_Premium_for_Faculty")

    # -- Microsoft 365 E5-family suites (packaging 2026: Intune Plan 2/Remote Help/Advanced
    # Analytics/EPM/Cloud PKI/Enterprise App Management + Security Copilot inclusion) --
    # Single source of truth for the M365-E5-specific check used by 100-CopilotAdoption,
    # 232-EntraSuiteOverlap, and (as the M365-E5 subset of its own broader Defender-capability
    # list) 230-DefenderOverlap -- CodeRabbit PR23 caught 100/232's hand-duplicated 7-entry
    # list silently missing the 4 EEA/calling-minutes/no-audio-conf variants that 230's own
    # list already carries as "identical security entitlements to SPE_E5" (M365SkuData.json
    # planCapabilityAliases confirms all 4 alias to SPE_E5). Deliberately excludes
    # O365 E5 (ENTERPRISEPREMIUM) -- O365 E5 bundles no Intune components.
    $m365E5FamilySkus = @(
        "SPE_E5","MICROSOFT365_E5","SPE_E5_NOPSTNCONF","SPE_E5_CALLINGMINUTES",
        "Microsoft_365_E5_(no_Teams)","O365_w/o_Teams_Bundle_M5","DEVELOPERPACK_E5",
        "Microsoft_365_E5_EEA_(no_Teams)_with_Calling_Minutes",
        "Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing",
        "Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing_(500_seats_min)_HUB",
        # CAND-4 (BF-072's sibling asymmetry): the 500-seat HUB twin of
        # O365_w/o_Teams_Bundle_M5 was present in $pbiProBearingSuites but missing here,
        # one file over. NOT zero-money, unlike BF-072's own 180/250 additions: this list
        # drives 232's Check 3, where an Intune Suite co-hold beside a HUB M5 previously
        # matched NEITHER the E5 leg nor the E3/EMS leg and produced no card at all. It now
        # takes the E5 leg and books the held Intune Suite's own annual price. The capability
        # claim rests on the alias to SPE_E5, exactly as it already does for the HUB
        # without-AC spelling on the line above -- neither has a suiteIncludes row.
        "O365_w/o_Teams_Bundle_M5_(500_seats_min)_HUB",
        "Microsoft_365_E5_without_Audio_Conferencing"
    )

    # -- Microsoft 365/Office 365 E5-family suites whose bundle includes BI_AZURE_P2 (Power BI Pro) --
    # Confirmed via M365SkuData.json planCapabilityAliases: SPE_E5 and its no-Teams/no-PSTN/
    # calling-minutes variants all carry POWER_BI_PRO in their service-plan bundle -- the EEA/
    # no-Teams/no-PSTN-conferencing variants only strip Teams/audio-conferencing components,
    # not Power BI Pro.
    #
    # A4 (2026-09-02): the hand-written list below is now a FLOOR, not the answer. It was
    # missing three catalogue rows that DO carry the POWER_BI_PRO token -- DEVELOPERPACK_E5,
    # M365EDU_A5_FACULTY and M365EDU_A5_STUDENT -- so a Power BI Pro held next to one of
    # those read as a standalone Pro rather than a bundled one. The set is derived from
    # suiteIncludes instead: every row carrying the token joins it, and the literal stays as
    # a belt-and-braces floor for any spelling whose row might be dropped from the catalogue
    # (the Get-TenantFamilyInfo idiom -- data-driven, literal-guaranteed). Consumers only
    # ever test membership, so enumeration order is irrelevant.
    #
    # The derivation is deliberately NOT extended to $visioSeededSuites below, which still
    # reads the LITERAL list: that set drives 220-VisioSeeded's savings-bearing card, and
    # widening it would book new Visio money in a scenario this change has no business
    # moving. Filed rather than fixed here.
    $pbiProBearingSuitesLiteral = @("SPE_E5","SPE_E5_NOPSTNCONF","SPE_E5_CALLINGMINUTES",
                             "ENTERPRISEPREMIUM","ENTERPRISEPREMIUM_NOPSTNCONF",
                             "Microsoft_365_E5_(no_Teams)",
                             "Microsoft_365_E5_EEA_(no_Teams)_with_Calling_Minutes",
                             "Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing",
                             "Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing_(500_seats_min)_HUB",
                             "Microsoft_365_E5_without_Audio_Conferencing",
                             "O365_w/o_Teams_Bundle_M5","O365_w/o_Teams_Bundle_M5_(500_seats_min)_HUB",
                             "Office_365_E5_EEA_(no_Teams)_without_Audio_Conferencing",
                             "Office_365_w/o_Teams_Bundle_E5",
                             "MICROSOFT365_E5")
    $pbiProBearingSet = [System.Collections.Generic.HashSet[string]]::new(
        [string[]]$pbiProBearingSuitesLiteral, [StringComparer]::OrdinalIgnoreCase)
    foreach ($pbiRowKey in @($suiteIncludes.Keys)) {
        if (@($suiteIncludes[$pbiRowKey]) -contains 'POWER_BI_PRO') { [void]$pbiProBearingSet.Add($pbiRowKey) }
    }
    $pbiProBearingSuites = [string[]]@($pbiProBearingSet)

    # -- Visio-seeded suites: SKUs known to include the "Visio in Microsoft 365" seeded web app --
    # Microsoft Learn (https://learn.microsoft.com/microsoft-365/admin/activity-reports/visio-activity)
    # states seeded Visio occurs "as part of a Microsoft 365 commercial subscription" but does not
    # publish an exhaustive SKU list on Learn (the full list lives only on a marketing page outside
    # Learn docs). Judgment call: build this as the union of every suite/bundle family this codebase
    # already tracks (E3, Business Standard, Business Premium, Business-no-security, E5-family) --
    # i.e. "any known suite/bundle SKU", NOT standalone Apps-only or point-product SKUs. Broader-net,
    # data-driven rather than hand-curated, given the source ambiguity.
    $visioSeededSuites = [System.Collections.Generic.HashSet[string]]::new(
        [string[]]($e3Suites + $businessStandardSkus + $businessPremiumSkus + $businessNoSecurity + $pbiProBearingSuitesLiteral),
        [StringComparer]::OrdinalIgnoreCase)

    # Build the free SKU set (SKUs with zero cost)
    $freeSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($k in $skuMonthlyPrices.Keys) {
        if ($skuMonthlyPrices[$k] -eq 0) { [void]$freeSkuSet.Add($k) }
    }

    # Tenant-level subscriptions (M365SkuData.json tenantLevelSkus): bought in units for the tenant, never
    # a per-user cost -- see Test-SkuIsTenantLevel. An older catalogue without the key leaves the set empty
    # (the subscription's own AppliesTo flag still answers where it is passed).
    $tenantLevelSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    if ($skuDataLoaded -and $jsonData -and $jsonData.PSObject.Properties['tenantLevelSkus']) {
        foreach ($tenantLevelItem in @($jsonData.tenantLevelSkus)) {
            if (-not [string]::IsNullOrWhiteSpace("$tenantLevelItem")) { [void]$tenantLevelSkuSet.Add("$tenantLevelItem".Trim()) }
        }
    }

    # Partial suite rows (M365SkuData.json partialSuiteRows): the sellable suites whose suiteIncludes row cannot
    # describe them, because the catalogue has no token for any Microsoft Purview service plan -- the commercial
    # Purview Suite (INFORMATION_PROTECTION_COMPLIANCE, formerly Microsoft 365 E5 Compliance), the Purview Suite
    # (FLW), the Purview Suite for Business and Microsoft 365 F5 Compliance. Each of those rows names only Defender
    # for Cloud Apps (and, on F5 Compliance, the archive), so 070's suite-covers-suite test read "every one of its
    # plans is in the parent" as true beside anything that carries Defender for Cloud Apps: Enterprise Mobility +
    # Security E5 "fully covered" the 10.40 Purview Suite, and F5 Compliance (7.40) "included" it (2026-10-13). A
    # member of this set is covered ONLY where a parent's row names it or its coverage alias (070's pass 1: the
    # Microsoft 365 E5 family names the Purview Suite; F5 Security + Compliance names F5 Compliance); the
    # component-subset test is never read for it. Power Apps Premium is a member too (2026-10-25): its row names
    # only its in-app Power Automate plan, Flow_PowerApps_PerUser, which is also the plan's Graph name, so switching
    # that one plan off would empty the row and the subset test's all-plans-disabled arm would read the licence as
    # redundant beside any suite. An older catalogue without the key leaves the set EMPTY, and 070 then reads every
    # suite as before.
    $partialSuiteRowSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    if ($skuDataLoaded -and $jsonData -and $jsonData.PSObject.Properties['partialSuiteRows']) {
        foreach ($partialRowItem in @($jsonData.partialSuiteRows)) {
            if (-not [string]::IsNullOrWhiteSpace("$partialRowItem")) { [void]$partialSuiteRowSet.Add("$partialRowItem".Trim()) }
        }
    }

    # Retired licences (M365SkuData.json retiredSkus): part number -> the date Microsoft stopped selling the licence,
    # read by Get-SkuRetiredDate / Get-SkuRetiredMonth. Presentation only; nothing prices or assesses on it. A catalogue
    # without the key leaves the dictionary EMPTY (never $null), an entry whose value is not a yyyy-MM-dd date is skipped
    # with a warning, and so is a retiredSkus that is not an object of part number -> date: a bad catalogue entry must
    # never stop a run.
    $retiredSkuMap = [System.Collections.Generic.Dictionary[string, datetime]]::new([StringComparer]::OrdinalIgnoreCase)
    if ($skuDataLoaded -and $jsonData -and $jsonData.PSObject.Properties['retiredSkus']) {
        if ($jsonData.retiredSkus -is [System.Management.Automation.PSCustomObject]) {
            foreach ($retiredItem in $jsonData.retiredSkus.PSObject.Properties) {
                $retiredKey = "$($retiredItem.Name)".Trim()
                if ([string]::IsNullOrEmpty($retiredKey)) { continue }
                $retiredText = "$($retiredItem.Value)".Trim()
                try {
                    $retiredSkuMap[$retiredKey] = [datetime]::ParseExact($retiredText, 'yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture)
                } catch {
                    Write-Warning "M365SkuData.json retiredSkus: '$retiredKey' has no yyyy-MM-dd date ('$retiredText') and is ignored"
                }
            }
        } else {
            Write-Warning "M365SkuData.json retiredSkus is not an object of part number to yyyy-MM-dd date and is ignored"
        }
    }

    # -- Store in module-scoped variable for SKU resolution functions --
    $script:SkuData = @{
        FriendlyNames        = $skuFriendlyNames
        MonthlyPrices        = $skuMonthlyPrices
        SuiteIncludes        = $suiteIncludes
        AddOnBundles         = $addOnBundles
        SkuCoverageAliases   = $skuCoverageAliases
        PlanCapabilities     = $planCapabilities
        PlanCapabilityAliases = $planCapabilityAliases
        PremiumSuites        = $premiumSuites
        E5AddOns             = $e5AddOns
        E3Suites             = $e3Suites
        ExpensiveStandalone  = $expensiveStandalone
        TeamsPhoneSkus       = $teamsPhoneSkus
        CallingPlanSkus      = $callingPlanSkus
        CallingPlanConsumptionSkus = $callingPlanConsumptionSkus
        CallingPlanZeroMinuteSkus  = $callingPlanZeroMinuteSkus
        CopilotProductivitySkus = $copilotProductivitySkus
        CopilotBusinessSkus  = $copilotBusinessSkus
        CopilotSecuritySkus  = $copilotSecuritySkus
        CopilotStudioSkus    = $copilotStudioSkus
        BusinessFamilySkus   = $businessFamilySkus
        ExoPlan2Skus         = $exoPlan2Skus
        BusinessNoSecurity   = $businessNoSecurity
        BusinessPremiumSkus  = $businessPremiumSkus
        EntraGovSkus         = $entraGovSkus
        EntraSuiteSkus       = $entraSuiteSkus
        IntuneSuiteSkus      = $intuneSuiteSkus
        Audit10YearSkus      = $audit10YearSkus
        PrivaSkus            = $privaSkus
        FlwDefenderSkus      = $flwDefenderSkus
        AdvancedSecCompAddons = $advancedSecCompAddons
        BusinessStandardSkus = $businessStandardSkus
        BusinessStandardNoTeamsSkus = $businessStandardNoTeamsSkus
        CopilotQualifyingSkus = $copilotQualifyingSkus
        TeamsPremiumSkus     = $teamsPremiumSkus
        M365E5FamilySkus     = $m365E5FamilySkus
        PbiProBearingSuites  = $pbiProBearingSuites
        VisioSeededSuites    = $visioSeededSuites
        FreeSkuSet           = $freeSkuSet
        TenantLevelSkus      = $tenantLevelSkuSet
        PartialSuiteRows     = $partialSuiteRowSet
        RetiredSkus          = $retiredSkuMap
        DeviceClassSkus      = $deviceClassSkus
        MailboxQuotaOverrideGB = $mailboxQuotaOverrideGB
        SkuDataLoaded        = $skuDataLoaded
        SkuDataDate          = $skuDataDate
        SkuDataAge           = $skuDataAge
    }

    return $script:SkuData
}

#endregion

#region Shared Group Member Cache

Reset-LoaGroupMembershipState

function Resolve-GroupMembersWithCache {
    <#
    .SYNOPSIS
        Resolves group members via /transitiveMembers with a shared cross-module cache.
    .PARAMETER GroupId
        The Entra ID group object ID.
    .PARAMETER NoCircuitBreaker
        If set, skips the >10K member circuit breaker (used by PIM which needs full expansion).
    .PARAMETER CheckCount
        Use the counted Defender path. The directory role and policy callers keep their original first read.
    .PARAMETER AccessOnly
        True on a counted read when only the hidden membership permission is uncertain.
    .PARAMETER ResolutionFailed
        Optional [ref] to a bool. Set to $true ONLY when the expansion failed and the caller
        is therefore handed an empty/partial set that is NOT evidence of a small group
        (FU-11). The caller decides what an unmeasured membership means for its own answer;
        ExoCollection turns it into an under-evaluated MDO stage. Deliberately NOT set on the
        cache-hit, circuit-breaker or [ALL_TENANT]-fallback paths -- each of those returns a
        usable, measured answer.
        The default is deliberately UNSET (never "= $null"): a [ref] parameter's default
        expression goes through the same type transformation as a supplied argument, and
        $null cannot transform into [ref], which would throw for every caller that omits it
        (PR #91). Every write is guarded on $PSBoundParameters.
    #>
    param(
        [string]$GroupId,
        [switch]$NoCircuitBreaker,
        [ref]$ResolutionFailed,
        [switch]$CheckCount,
        [ref]$AccessOnly
    )
    if (-not $GroupId) { return ,[System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase) }

    $accessGap = Test-LoaMembershipUnavailable $GroupId
    if ($PSBoundParameters.ContainsKey('ResolutionFailed')) { $ResolutionFailed.Value = $accessGap }
    if ($CheckCount) {
        # Size counts all directory objects. Only the cast list's own count
        # can detect missing users. Remember failed size lookups too.
        if (-not $accessGap) {
            $newSize = -not $script:MembershipSizes.ContainsKey($GroupId)
            $size = Get-LoaGroupSize $GroupId
            if ($size -gt 10000 -and $newSize) { Write-Log "Large group ($size objects). Using approximate Defender coverage." -Level WARN }
        }
        $set = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        if (-not $accessGap -and -not $NoCircuitBreaker -and $script:MembershipSizes[$GroupId] -gt 10000) {
            [void]$set.Add('[ALL_TENANT]')
            $script:__groupMemberCache[$GroupId] = $set
            return ,$set
        }
        $uri = 'v1.0/groups/' + $GroupId + '/transitiveMembers/microsoft.graph.user?$select=userPrincipalName&$top=999'
        $read = Read-GraphListComplete -Uri $uri -MembershipKey userPrincipalName
        foreach ($member in $read.Items) {
            $name = $member.userPrincipalName
            if ($name -is [string] -and $name.Trim()) { [void]$set.Add($name.Trim().ToLowerInvariant()) }
        }
        # Exchange used to warm the CA/PIM resolver before those collectors ran.
        # Keep its first-pass projection separate from the counted membership
        # record. A thrown first page never warmed the original cache.
        if (-not $accessGap -and -not $script:StagedGroupMembers.ContainsKey($GroupId)) {
            $first = if ($read.Recovery -eq 'Recovered') { $read.FirstTraversal } else { $read }
            if ($first.Complete -or $first.FailureReason -in 'CountShortfall','InvalidIdentity' -or $null -ne $first.FirstEmpty) {
                $limit = if ($null -ne $first.FirstEmpty) { $first.FirstEmpty } else { $first.Items.Count }
                $staged = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                for ($i = 0; $i -lt $limit; $i++) {
                    $name = $first.Items[$i].userPrincipalName
                    # A missing name was skipped. A truthy non-string could make
                    # the original Trim call fail, leaving no cached result.
                    if ($name -and $name -isnot [string]) { $staged = $null; break }
                    if ($name -is [string] -and $name.Trim()) { [void]$staged.Add($name.Trim().ToLowerInvariant()) }
                }
                if ($null -ne $staged) { $script:StagedGroupMembers[$GroupId] = $staged }
            }
        }
        if ($PSBoundParameters.ContainsKey('ResolutionFailed')) { $ResolutionFailed.Value = $accessGap -or -not $read.Complete }
        if ($PSBoundParameters.ContainsKey('AccessOnly')) { $AccessOnly.Value = $accessGap -and $read.FailureReason -eq 'MembershipAccess' }
        return ,$set
    }

    # Share only observations across the uncounted callers. The failure
    # signal above is set on every reuse, including a no-circuit-breaker call.
    # A positive large size retains the legacy policy price only. Neither
    # a failed expansion nor PIM's need for actual names can erase it.
    if ($accessGap -and -not $NoCircuitBreaker -and $script:PolicySizeFallback.ContainsKey($GroupId)) {
        return ,$script:PolicySizeFallback[$GroupId]
    }
    if ($accessGap -and $script:UnreadGroupMembers.ContainsKey($GroupId)) {
        # An earlier principal lookup bypassed the size check. Keep its
        # names separate from the policy fallback in either call order.
        if (-not $NoCircuitBreaker -and (Get-LoaGroupSize $GroupId) -gt 10000) {
            $marker = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            [void]$marker.Add('[ALL_TENANT]')
            $script:PolicySizeFallback[$GroupId] = $marker
            return ,$marker
        }
        return ,$script:UnreadGroupMembers[$GroupId]
    }
    if (-not $accessGap -and $script:StagedGroupMembers.ContainsKey($GroupId)) { return ,$script:StagedGroupMembers[$GroupId] }

    # If cached and caller doesn't need full expansion, return cached result.
    # If cached result is [ALL_TENANT] but caller needs full expansion (-NoCircuitBreaker),
    # skip cache and do full resolution (then update cache for future callers).
    $wasCachedAsAllTenant = $false
    if (-not $accessGap -and $script:__groupMemberCache.ContainsKey($GroupId)) {
        $cached = $script:__groupMemberCache[$GroupId]
        if (-not ($NoCircuitBreaker -and $cached.Contains("[ALL_TENANT]"))) {
            return ,$cached
        }
        $wasCachedAsAllTenant = $true
    }

    $set = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $success = $false
    $expansionFailed = $false

    try {
        if (-not $NoCircuitBreaker) {
            $memberCount = $null
            try {
                $countUri = "https://graph.microsoft.com/v1.0/groups/$GroupId/transitiveMembers/`$count"
                $memberCount = Invoke-MgGraphRequest -Method GET -Uri $countUri -Headers @{ 'ConsistencyLevel' = 'eventual' }
            } catch { }
            if ($null -ne $memberCount -and [int]$memberCount -gt 10000) {
                if ($accessGap) {
                    [void]$set.Add("[ALL_TENANT]")
                    $script:PolicySizeFallback[$GroupId] = $set
                    return ,$set
                }
                Write-Log "Group $GroupId is massive ($memberCount members). Using [ALL_TENANT] marker." -Level WARN
                [void]$set.Add("[ALL_TENANT]")
                $script:__groupMemberCache[$GroupId] = $set
                return ,$set
            }
        }

        $uri = "https://graph.microsoft.com/v1.0/groups/$GroupId/transitiveMembers/microsoft.graph.user?`$select=userPrincipalName&`$top=999"
        while ($uri) {
            $resp = Invoke-GraphWithRetry -Method GET -Uri $uri
            if (-not $resp) { break }
            $members = $resp['value']; if (-not $members) { break }
            foreach ($m in $members) {
                $mUpn = $m['userPrincipalName']
                if ($mUpn) { [void]$set.Add($mUpn.Trim().ToLower()) }
            }
            $uri = $resp['@odata.nextLink']
        }
        $success = $true
    } catch {
        $expansionFailed = $true
        if (-not $accessGap) { Write-Log "Group member expansion failed" -Level WARN }
    }

    if ($accessGap) { $script:UnreadGroupMembers[$GroupId] = $set }
    elseif ($success) { $script:__groupMemberCache[$GroupId] = $set }
    elseif ($wasCachedAsAllTenant) {
        # The group was previously identified as massive (>10K members, [ALL_TENANT]
        # sentinel) and this -NoCircuitBreaker full re-expansion just threw partway
        # through pagination (transient Graph throttling/permission blip). $set here is
        # empty or only partially filled -- returning it to the caller (e.g. PIM role
        # resolution) would silently understate a known-large group's membership with no
        # signal beyond a generic WARN. Callers already know how to interpret the
        # [ALL_TENANT] sentinel (EntraCollection/ExoCollection treat it as "covers
        # everyone"), so re-emit it here instead of the empty/partial local $set --
        # the cache itself is left untouched (still holds the prior successful
        # [ALL_TENANT] result for the next caller).
        Write-Log "Group $GroupId full expansion failed but was previously known to be massive -- returning [ALL_TENANT] instead of an incomplete member set" -Level WARN
        # No FU-11 failure signal here: this path answers the caller's question
        # conservatively (covers everyone) instead of handing back an unmeasured set.
        $fallback = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        [void]$fallback.Add("[ALL_TENANT]")
        return ,$fallback
    }

    # FU-11: the empty/partial $set below is indistinguishable from a genuinely small group,
    # so an opted-in caller is told the difference explicitly.
    if ($expansionFailed -and $PSBoundParameters.ContainsKey('ResolutionFailed')) {
        $ResolutionFailed.Value = $true
    }
    return ,$set
}

function Get-AvailableDataTokens {
    <#
    .SYNOPSIS
        Builds the AvailableData token array for scenario DependsOn gating.
    .DESCRIPTION
        When -ReportLoadStatus (from Get-GraphReports) is supplied, availability is
        decided per report DOWNLOAD, not per row count:
        - 'ActivityData' requires ALL four core activity reports
          (emailActivity/teamsActivity/oneDriveActivity/sharePointActivity) to have
          downloaded successfully. A single failed report (e.g. Email) must withhold
          the token -- otherwise scenarios read the missing report as genuine zero
          usage and emit false Tier-1 findings (EXO_SHELFWARE/EXO_KIOSK/etc.).
          A successfully downloaded but EMPTY report is a quiet tenant, not missing
          data, and does NOT withhold the token.
        - 'ActivationsData' requires the activations report to have downloaded
          successfully; gates 270/271/215/082 (271 fires on the ABSENCE of
          activations, so a failed download would flag every user NEVER_ACTIVATED).
        - 'M365AppUsageData'/'EmailAppUsageData' (RC2) are NOT DependsOn gates (like
          CopilotData below) -- they tell 280-UsageObservations/205-ExchangeKiosk
          whether the m365AppDetail/emailAppUsage reports specifically were measured,
          so a failed download hedges the one claim that report backs instead of
          being read as a confirmed zero.
        - 'TeamsDeviceData' (BF-109) is the same shape for the teamsDeviceUsage
          report. It answers "did the report download", which is NOT the same
          question as UserContext's per-user 'TeamsDeviceUsage' missing-data token
          ("does THIS user have a row"): a zero-Teams user legitimately has no
          device row, so per-user absence with a loaded report is a measured zero
          (the quiet-tenant convention), not missing data. Consumed by
          256-ExoOnlyDowngrade (report-level suppression -- its whole premise is
          "nothing but email", which requires knowing the Teams clients were absent)
          and by 090-TeamsUnbundling/091-TeamsStandaloneShelfware (text hedge on
          their "0 Teams activity" claim). Not a DependsOn gate.
        - 'PbiActivityData' comes from PbiActivityCollection.Get-PbiData (Power BI
          Admin activity events + capacity/workspace inventory), NOT Get-GraphReports,
          so it is passed as a standalone flag rather than read from ReportLoadStatus.
          Gates 176-PowerBiActivityRightsize; withheld when the Fabric tenant setting
          is off / the token call fails / -SkipPbiActivity, so the scenario is skipped
          rather than reading missing data as tenant-wide zero Power BI usage. 095/175
          read its presence to stand down their SKU-only Power BI proxy paths.
        - 'AuditLogData' comes from AuditLogCollection.Complete-AuditLogQueries (the Purview
          unified audit log through Graph Audit Search), NOT Get-GraphReports, so it is a
          standalone flag like PbiActivityData: -AuditLogLoaded $true adds the token, and
          -AuditLogLoaded $false withholds it with ONE WARN. Unlike its siblings, a caller
          that does not pass -AuditLogLoaded has said nothing about the audit log and gets
          neither the token nor a WARN, so its output is exactly what it was before the
          parameter existed (the orchestrator passes it on every run). One scenario
          declares it in DependsOn: 283-PowerAppsActivityReview, skipped without it.
        Without -ReportLoadStatus (legacy callers/tests), falls back to the old
        rows-present heuristic on the lookups. A WARN is logged whenever a token
        is withheld, with ONE exception: AuditLogData when -AuditLogLoaded is not
        passed at all (the caller said nothing about the audit log, so nothing is
        withheld on its behalf and nothing is logged). Always returns a [string[]]
        array (never a scalar string) --
        ScenarioEngine iterates the tokens into a HashSet and a concatenated scalar
        would silently disable every ActivityData-gated scenario.
    #>
    [CmdletBinding()]
    param(
        [hashtable]$Lookups,
        [bool]$SignInDataLoaded,
        [hashtable]$ReportLoadStatus,
        [bool]$PstnDataLoaded,
        [bool]$SignInLogLoaded,
        [bool]$PbiActivityLoaded,
        [bool]$AuditLogLoaded
    )
    $tokens = [System.Collections.Generic.List[string]]::new()

    if ($ReportLoadStatus -and $ReportLoadStatus.Count -gt 0) {
        # Per-report download status available: failure vs empty is distinguishable
        $coreActivityReports = @('emailActivity', 'teamsActivity', 'oneDriveActivity', 'sharePointActivity')
        $failedCore = @($coreActivityReports | Where-Object { $ReportLoadStatus[$_] -ne $true })
        if ($failedCore.Count -eq 0) {
            [void]$tokens.Add('ActivityData')
        } else {
            Write-Log "Core activity report download failed ($($failedCore -join ', ')) -- ActivityData withheld from scenario gating (activity-dependent scenarios will be skipped)" -Level WARN
        }
        if ($ReportLoadStatus['activations'] -eq $true) {
            [void]$tokens.Add('ActivationsData')
        } else {
            Write-Log "Activations report download failed -- ActivationsData withheld from scenario gating (activation-dependent scenarios will be skipped)" -Level WARN
        }
        # CopilotData is NOT a DependsOn gate (the Copilot report can still fail to
        # download on a given run -- gating would silently drop ALL Copilot scenarios
        # on a failed download). It only tells
        # 100-CopilotAdoption whether Copilot usage was actually measured, so COPILOT_RECLAIM
        # demotes to Review/savings=0 instead of asserting confirmed-zero usage. (audit #8)
        if ($ReportLoadStatus['copilotUsage'] -eq $true) {
            [void]$tokens.Add('CopilotData')
        } else {
            Write-Log "Copilot usage report unavailable -- CopilotData withheld (100-CopilotAdoption RECLAIM will demote to Review/savings=0 rather than assert unmeasured zero-usage)" -Level WARN
        }
        # M365AppUsageData/EmailAppUsageData (RC2, findings #71/#90): neither is a DependsOn
        # gate (mirrors CopilotData) -- 205-ExchangeKiosk and 280-UsageObservations still
        # fire, but hedge the specific desktop/web/mobile-app or email-client claim that
        # only this report can back, instead of reading a failed download as a measured
        # zero. Kept as two SEPARATE tokens: they gate two independently-failing reports
        # with non-overlapping consumers, and a combined flag would over-withhold one
        # scenario whenever only the other report failed.
        if ($ReportLoadStatus['m365AppDetail'] -eq $true) {
            [void]$tokens.Add('M365AppUsageData')
        } else {
            Write-Log "M365 Apps usage report unavailable -- M365AppUsageData withheld (280-UsageObservations NO_APP_CLIENT will hedge rather than assert unmeasured zero app-usage)" -Level WARN
        }
        if ($ReportLoadStatus['emailAppUsage'] -eq $true) {
            [void]$tokens.Add('EmailAppUsageData')
        } else {
            Write-Log "Email app usage report unavailable -- EmailAppUsageData withheld (205-ExchangeKiosk will hedge rather than assert unmeasured zero client usage)" -Level WARN
        }
        # TeamsDeviceData (BF-109): mirrors the two tokens above -- report-level, never a
        # DependsOn gate. 256-ExoOnlyDowngrade suppresses entirely when it is withheld (its
        # email-only premise rests on the Teams clients being KNOWN absent); 090/091 keep
        # firing but hedge their "0 Teams activity" sentence, since their primary evidence
        # (the teamsActivity counters) is ActivityData-gated and measured either way.
        if ($ReportLoadStatus['teamsDeviceUsage'] -eq $true) {
            [void]$tokens.Add('TeamsDeviceData')
        } else {
            Write-Log "Teams device usage report unavailable -- TeamsDeviceData withheld (256-ExoOnlyDowngrade will not fire; 090/091 will hedge rather than assert unmeasured zero Teams client usage)" -Level WARN
        }
    } else {
        # Legacy fallback: no download status supplied, infer from lookup row counts
        $activityRows = 0
        foreach ($k in @('Email', 'Teams', 'OneDrive', 'SharePoint')) {
            if ($Lookups -and $Lookups[$k]) { $activityRows += $Lookups[$k].Count }
        }
        if ($activityRows -gt 0) {
            [void]$tokens.Add('ActivityData')
        } else {
            Write-Log "Activity report lookups are all empty -- ActivityData withheld from scenario gating (activity-dependent scenarios will be skipped)" -Level WARN
        }
        if ($Lookups -and $Lookups['Activations'] -and $Lookups['Activations'].Count -gt 0) {
            [void]$tokens.Add('ActivationsData')
        } else {
            Write-Log "Activations lookup is empty -- ActivationsData withheld from scenario gating (activation-dependent scenarios will be skipped)" -Level WARN
        }
        # Legacy best-effort: no per-report status, so infer Copilot measurement from the
        # lookup row count (mirrors ActivationsData above). Only consumed by 100's RECLAIM
        # demotion -- never a DependsOn gate. (audit #8)
        if ($Lookups -and $Lookups['CopilotUsage'] -and $Lookups['CopilotUsage'].Count -gt 0) {
            [void]$tokens.Add('CopilotData')
        }
        if ($Lookups -and $Lookups['M365App'] -and $Lookups['M365App'].Count -gt 0) {
            [void]$tokens.Add('M365AppUsageData')
        }
        if ($Lookups -and $Lookups['EmailApp'] -and $Lookups['EmailApp'].Count -gt 0) {
            [void]$tokens.Add('EmailAppUsageData')
        }
        # BF-109: same rows-present heuristic as its two siblings above. Build-ReportLookups
        # keys the teamsDeviceUsage lookup 'TeamsDevice' (GraphCollection.psm1).
        if ($Lookups -and $Lookups['TeamsDevice'] -and $Lookups['TeamsDevice'].Count -gt 0) {
            [void]$tokens.Add('TeamsDeviceData')
        }
    }

    if ($SignInDataLoaded) { [void]$tokens.Add('SignInData') }
    # PstnData comes from PstnCollection.Get-PstnData (getPstnCalls), NOT Get-GraphReports,
    # so it is passed as a standalone flag rather than read from ReportLoadStatus. Gates
    # 106-PstnCallingPlanRightsize; withheld when CallRecords.Read.All is absent / the call
    # failed, so the scenario is skipped rather than reading missing data as zero calls.
    if ($PstnDataLoaded) { [void]$tokens.Add('PstnData') }
    # PbiActivityData: Power BI Admin activity events + capacity/workspace inventory
    # (PbiActivityCollection.psm1). A DependsOn gate for 176-PowerBiActivityRightsize
    # (like PstnData for 106); 095/175 read it as "measured" and stand their SKU-only
    # Power BI paths down. Withheld whenever the collector soft-failed (Fabric tenant
    # setting off, token failure, -SkipPbiActivity) -- never read as tenant-wide zero.
    if ($PbiActivityLoaded) {
        [void]$tokens.Add('PbiActivityData')
    } else {
        Write-Log "Power BI activity collection unavailable -- PbiActivityData withheld from scenario gating (176 skipped; 095/175 keep their SKU-only Power BI paths)" -Level WARN
    }
    # SignInLogDetail comes from SignInLogCollection.Get-SignInLogData (auditLogs/signIns),
    # NOT Get-GraphReports, so it is passed as a standalone flag rather than read from
    # ReportLoadStatus. NOT a DependsOn gate (mirrors CopilotData) -- 030-NeverSignedIn and
    # 040-Dormant keep firing on their pre-existing hedged wording without it; the
    # token only tells them whether the non-interactive sign-in log profile was actually
    # measured for a given candidate.
    if ($SignInLogLoaded) {
        [void]$tokens.Add('SignInLogDetail')
    } else {
        Write-Log "Sign-in log profiling unavailable -- SignInLogDetail withheld (030-NeverSignedIn/040-Dormant keep pre-existing hedged wording rather than an NI-signature verdict)" -Level WARN
    }
    # AuditLogData: the Purview unified audit log read through Graph Audit Search
    # (AuditLogCollection.psm1; the orchestrator passes Complete-AuditLogQueries' AuditLogLoaded).
    # Withheld on a skipped, failed or empty-and-unverified collection, never read as zero use.
    # 283-PowerAppsActivityReview gates on it. A caller that does not pass -AuditLogLoaded has said nothing
    # about the audit log: no token and no WARN, so its output is what it was before this
    # parameter existed. Only an explicit $false is a statement worth a WARN.
    if ($AuditLogLoaded) {
        [void]$tokens.Add('AuditLogData')
    } elseif ($PSBoundParameters.ContainsKey('AuditLogLoaded')) {
        Write-Log "Audit log collection unavailable -- AuditLogData withheld from scenario gating (283-PowerAppsActivityReview is skipped)" -Level WARN
    }
    return ,[string[]]$tokens.ToArray()
}

function Test-SkuClaimedByPrior {
    <#
    .SYNOPSIS
        Single-claimant helper: returns $true when any rec under the given prior
        tags carries Metadata.FlaggedSkus naming the SKU -- i.e. an earlier
        scenario already claimed that SKU's euros and later savings-bearing
        recs on the same SKU must defer.
    .DESCRIPTION
        Consolidates the loop previously copied inline in 100-CopilotAdoption.ps1
        ($_tpClaimedByShelfware), 175-PowerBIReview.ps1 ($_ppuClaimedByShelfware
        and $_proClaimedByDup), and 240-PowerBIProWaste.ps1 (the DUPLICATE
        FlaggedSkus loop).

        See the Tier-1 stamping CONVENTION at OutputWriter.psm1's Tier-1 override
        (tracker 2026-09-01-tier1-supersede-vs-partial-claim): an UNSTAMPED Tier-1
        rec with Savings > 0 claims the whole paid stack, so absence of a stamp is
        never absence of a claim -- this helper answers only "was this SKU NAMED".

        -HoldSafe (owner ruling 2026-10-09; the stamp, the default direction and the opt-in rule are those of
        Test-FullCostRemovalClaimed): a rec stamped Metadata.HoldBlocked = $true is a removal that waits on a
        confirmed litigation hold, and the whole-stack FlaggedSkus it carries is not a claim against a card
        whose remedy leaves every Exchange plan and archive add-on on the account untouched, because those
        licences are still on the seat while the hold stands. With the switch such a rec names no SKU; without
        it the stamp is ignored and every rec naming the SKU claims it, as before. An unstamped rec beside a
        stamped one still claims. The stamp is read through the one private Test-LoaHoldBlockedRec.
    #>
    param(
        [Parameter(Mandatory)] $PriorResults,
        [Parameter(Mandatory)] [string[]]$Tags,
        [Parameter(Mandatory)] [string]$Sku,
        [switch]$HoldSafe
    )
    $holdSafeOn = [bool]$HoldSafe
    foreach ($tag in $Tags) {
        if (-not $PriorResults.ContainsKey($tag)) { continue }
        foreach ($rec in $PriorResults[$tag]) {
            if ($holdSafeOn -and (Test-LoaHoldBlockedRec $rec)) { continue }
            if ($rec.Metadata -and $rec.Metadata.ContainsKey('FlaggedSkus') -and
                ([string[]]$rec.Metadata['FlaggedSkus']) -contains $Sku) { return $true }
        }
    }
    return $false
}

function Get-WinningRecommendation {
    <#
    .SYNOPSIS
        Canonical winner selection: the recommendation with the LOWEST Priority wins;
        on a Priority tie the FIRST-ENCOUNTERED recommendation wins.
    .DESCRIPTION
        Single source of truth shared by OutputWriter's Build-UserRow (row winner: Tier,
        Confidence, NoActRightsizeSave metadata) and ScenarioEngine's Get-PrimaryCategory
        (Assessment Category). The two previously carried independent implementations and
        Get-PrimaryCategory's used an unqualified Sort-Object, which PowerShell does NOT
        guarantee stable (PR #47 lesson) -- on a Priority tie the CSV's category could name
        a different rec than the same row's Tier/Confidence. The first-encountered tie-break
        is load-bearing: 170-StorageWarnings deliberately emits its bare STORAGE_WARNING
        branch LAST so a real quota card wins the primary tie.
        The parameter is deliberately UNTYPED: Helpers.psm1 carries no 'using module
        Classes.psm1', and standalone importers (ExcelWriter guard-import, the remediation
        post-processors) must parse this file without the [Recommendation] type loaded.
        Only the numeric Priority property is read.
    .PARAMETER Recommendations
        Recommendation objects (anything with a numeric Priority property), an array or a
        single object.
    .OUTPUTS
        The winning recommendation object, or $null when the input is null or empty.
    #>
    param($Recommendations)
    $recList = @($Recommendations)
    if ($recList.Count -eq 0) { return $null }
    $winner = $null
    foreach ($rec in $recList) {
        if ($null -eq $rec) { continue }
        if ($null -eq $winner -or $rec.Priority -lt $winner.Priority) { $winner = $rec }
    }
    return $winner
}

function Get-PriorClaimedSkus {
    <#
    .SYNOPSIS
        Returns the union of Metadata.FlaggedSkus across every prior recommendation
        that actually BOOKS euros -- i.e. which SKUs on this seat an earlier
        scenario has already claimed.
    .DESCRIPTION
        The set-valued sibling of Test-SkuClaimedByPrior. That helper answers "is
        THIS one SKU spoken for?", which is what a scenario calls when it intends to
        defer wholesale. This one answers "WHICH SKUs on this seat are spoken for?",
        and exists for the SUBTRACTION case: a scenario whose figure is derived from
        the account's WHOLE stack (125-GuestReview's alt-stack swap) cannot defer --
        its finding is still real and its card must still be shown -- but it must not
        re-book euros another card has already taken. Netting the claimed SKUs out of
        the baseline keeps the card AND keeps the row's arithmetic honest.

        SAVINGS -gt 0 IS THE CLAIM TEST, and it is the whole reason this is a helper
        rather than an inline union. A stamp on a rec that books nothing is NOT a
        claim: 080-FrontlinePipeline stamps FlaggedSkus on its FRONTLINE_BLOCKED card
        at Savings = 0, and several scenarios stamp the same way on a price-guarded or
        hedged Review card. Counting those as claims would silently SHRINK a
        downstream figure because an earlier card said "we could not quantify this"
        -- the opposite of what a blocked card means. (Cross-cutting rule 1 of the
        batch-B plan; the same filter every FlaggedSkus-keyed defer in this repo
        applies before trusting a stamp.)

        Callers MUST intersect the result with the SKUs the user actually HOLDS
        before pricing it: a prior claim naming a SKU outside this account's stack
        says nothing about this account's cost, and pricing it would shrink the
        residual by euros the seat never paid.

        Since 2026-10-12 a stamp can also name a Dynamics 365 app licence that a sign-in route CLAIMED
        (Add-UnassessedLicenceClaim). That licence is in no assessable cost, so a caller that prices what it
        intersects keeps Test-SkuIsAssessable in front of the price (125 and 130 do), and a caller that only
        excludes or tests membership is not affected (the survivor pools of 025, 080, 190, 255, 256 and 260, 170's
        provider removal, 185's stack members, 205's and 210's retained entitlements, 225's providers).

        See the Tier-1 stamping CONVENTION at OutputWriter.psm1's Tier-1 override
        (tracker 2026-09-01-tier1-supersede-vs-partial-claim): a Tier-1 rec with
        Savings > 0 and no stamp claims the WHOLE paid stack, so a caller netting
        against this set must not read an empty result as "nothing was claimed" on
        a seat where a Tier-1 removal card fired. The nine Tier-1-capable producers
        (010/020/030/040/050/091/125/155/275) now name their whole-stack arms with
        Get-PaidSkuStack, so this set is complete for THIS helper's callers.

        NOT for every consumer of a stamp, though, and the distinction matters:
        225-IntuneShelfware's survivor filter is a two-axis AND -- this helper
        INTERSECTED with a Test-SkuClaimedByPrior over DUPLICATE / DUPLICATE_REVIEW
        only -- because its question is "was this licence booked for REMOVAL", not
        "were its euros booked at all" (a netted claim leaves the licence on the
        seat, still supplying the capability). None of the whole-stack removal tags
        above is in that tag list, so 225 does not read these stamps today. Widening
        it is a consumer-side decision about which tags invalidate a survival claim,
        and is deliberately not part of the stamping change.

        -HoldSafe (owner ruling 2026-10-09; the stamp, the default direction and the opt-in rule are those of
        Test-FullCostRemovalClaimed): a prior rec stamped Metadata.HoldBlocked = $true is a removal (030, 040)
        that waits on a confirmed litigation hold, and the whole paid stack it names is not a claim against a
        card whose remedy leaves every Exchange plan and archive add-on on the account untouched, because those
        licences are still on the seat while the hold stands: such a rec contributes no SKUs, so a retained
        Exchange plan stays in the card's own residual (210's REDUNDANT_ARCHIVE retained-entitlement test, 185's
        stack netting).
        Without the switch the stamp is ignored and every Savings > 0 stamp counts, as before. An unstamped rec
        beside a stamped one still claims, and the order contract below is unchanged. The stamp is read
        through the one private Test-LoaHoldBlockedRec.
    .OUTPUTS
        System.String[] -- distinct (case-insensitive), in the DETERMINISTIC order defined
        below: ascending rec Priority, then tag ordinal, then the rec's position in its
        tag's list, and within one rec the FlaggedSkus array's own order. That is the
        repository's own ordering signal (the one Get-PrimaryCategory ranks by), which is
        USUALLY the order the claiming cards appear in the report but is not the same
        thing as evaluation order -- see the note above the sort.
        That is a CONTRACT, not an implementation detail -- three callers render this
        order into customer-facing card text (130's $lsaClaimNames130, 125's
        $guestClaimedNames, 185's $names185), and the seat sweep hashes that text. Empty
        array when nothing is claimed; the leading-comma return keeps a 1-element
        result an array instead of unwrapping to a bare string.
    #>
    param(
        # AllowNull, and the guard below fails OPEN to "nothing is claimed" -- the same
        # reasoning Resolve-SkuCanonicalBase's param carries. This helper is called from
        # inside a scenario Evaluate block, and ScenarioEngine SWALLOWS exceptions thrown
        # there: a null $priorResults reaching a Mandatory-without-AllowNull param would
        # throw, and the whole assessment for that user would silently vanish rather than
        # merely skipping the netting. Claiming nothing is the conservative failure -- it
        # leaves the un-netted figure, which is the pre-existing behaviour.
        [Parameter(Mandatory)] [AllowNull()] $PriorResults,
        [switch]$HoldSafe
    )
    if (-not $PriorResults) { return , [string[]]@() }
    # THE PRIORS ARE RE-ORDERED BEFORE THEY ARE READ, and that is a correctness fix, not
    # tidiness. $PriorResults is a Dictionary[string, List[Recommendation]] (ScenarioEngine
    # 147-148) and .NET RANDOMISES STRING HASHING PER PROCESS, so `foreach ($tag in
    # $PriorResults.Keys)` enumerates the tags in a different order in every run. The
    # result LOOKED insertion-ordered -- the List[string]/HashSet pair below carefully
    # preserves whatever order it is fed -- but the order it was fed was arbitrary.
    #
    # Two things broke. (1) Customer-visible: a card that NAMES the claimed licences
    # (130's $lsaClaimNames130, 125's $guestClaimedNames, 185's $names185 -- the three
    # render sites, all of which keep this function's order) printed the same two licences
    # in a different order run to run. (2) tools/Invoke-SeatSweep.ps1, the implementer gate
    # for any change that decides a euro figure, went non-reproducible: on an IDENTICAL
    # tree three consecutive sweeps reported 20 / 0 / 20 differing seats, every one of them
    # a LEGACY_SERVICE textHash on a seat whose card names two claimed licences. A gate
    # that randomly reports 20 changed recs is one a reader learns to wave through.
    #
    # ASCENDING rec.Priority IS THE ORDER, because rec.Priority is what this repository
    # already treats as the authoritative ordering signal: Get-PrimaryCategory picks the
    # winning card by it, and ScenarioEngine sorts the scenarios by Priority before
    # evaluating them (110), stamps the scenario's Priority onto the rec (202) and appends
    # each rec as it fires (216).
    #
    # IT IS NOT, HOWEVER, THE SAME THING AS EVALUATION ORDER, and an earlier draft of this
    # comment said it was. Line 202 stamps ONLY while the rec's own Priority is still 0, so
    # a scenario may deliberately carry a different number: 030-NeverSignedIn stamps
    # AUTOMATION_ACCOUNT at 28 although the scenario is 30, and 040 and 260 do the same, to
    # win the primary category. Sorting by rec.Priority therefore follows the repository's
    # own notion of which card leads, which is the right signal to follow, but a reader
    # should not expect it to reproduce the run order on a seat where a rec borrowed a
    # priority. Pinned in Helpers.Tests so nobody "fixes" it into evaluation order.
    #
    # Reconstructing it here rather than at the caller is deliberate: 130 copies the priors
    # into a PLAIN hashtable before calling (130:152), so an insertion-ordered container
    # upstream would be re-randomised on the way in.
    #
    # Ties fall back to the tag ORDINALLY (never culture-sensitively -- 'A_B' vs 'AB'
    # orders differently under a culture-aware compare) and then to the rec's position in
    # its tag's list, which makes the sort key unique per entry and the sort's own
    # stability irrelevant. A rec carrying no Priority at all -- every stub in the tests --
    # reads 0 and lands in that same tag-then-position fallback.
    $entries = [System.Collections.Generic.List[object]]::new()
    foreach ($tag in @($PriorResults.Keys)) {
        $position = 0
        foreach ($rec in $PriorResults[$tag]) {
            $position++
            if ($null -eq $rec) { continue }
            # PSObject.Properties, not a bare $rec.Priority: a stub without the property
            # would throw under a caller's Set-StrictMode, and this runs inside a scenario
            # Evaluate block where ScenarioEngine SWALLOWS the exception -- the whole
            # assessment for that user would vanish rather than merely skipping the netting.
            $priority = 0
            $priorityProp = $rec.PSObject.Properties['Priority']
            if ($priorityProp -and $null -ne $priorityProp.Value) {
                $priorityInt = $priorityProp.Value -as [int]
                if ($null -ne $priorityInt) { $priority = $priorityInt }
            }
            [void]$entries.Add([PSCustomObject]@{
                Priority = $priority
                Tag      = [string]$tag
                Position = $position
                Rec      = $rec
            })
        }
    }
    $entries.Sort([System.Comparison[object]] {
        param($a, $b)
        if ($a.Priority -ne $b.Priority) { return $a.Priority.CompareTo($b.Priority) }
        $byTag = [string]::CompareOrdinal($a.Tag, $b.Tag)
        if ($byTag -ne 0) { return $byTag }
        return $a.Position.CompareTo($b.Position)
    })
    $claimed = [System.Collections.Generic.List[string]]::new()
    $seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $holdSafeOn = [bool]$HoldSafe
    foreach ($entry in $entries) {
        $rec = $entry.Rec
        if ($holdSafeOn -and (Test-LoaHoldBlockedRec $rec)) { continue }
        if (-not ($rec.Savings -gt 0)) { continue }
        if (-not ($rec.Metadata -and $rec.Metadata.ContainsKey('FlaggedSkus'))) { continue }
        foreach ($s in ([string[]]$rec.Metadata['FlaggedSkus'])) {
            if ([string]::IsNullOrWhiteSpace($s)) { continue }
            if ($seen.Add($s)) { [void]$claimed.Add($s) }
        }
    }
    return , [string[]]$claimed.ToArray()
}

function Get-PaidSkuStack {
    <#
    .SYNOPSIS
        The PAID SKUs on a seat: the user's SkuList minus the ones Test-SkuRecognisedFree
        reads as free. This is what a whole-stack removal assessment actually claims, and the
        value its Metadata.FlaggedSkus stamp carries.
    .DESCRIPTION
        Written for the Tier-1 stamping convention (tracker
        2026-09-01-tier1-supersede-vs-partial-claim, documented at OutputWriter.psm1's
        Tier-1 override). A Tier-1 arm that removes the whole licence stack books the
        account's AnnualCost, and AnnualCost is priced over the paid SKUs -- so the SKUs
        the figure covers, and therefore the SKUs the stamp must name, are exactly the paid
        ones. Naming a free co-held SKU (a viral Flow/Teams Exploratory entitlement) would
        claim euros the seat never paid and could shrink a downstream consumer's residual.

        AN UNPRICED SKU IS PAID, NOT FREE, EXCEPT AN UNPRICED TRIAL. FreeSkuSet is built at
        SkuInventory.psm1:135-138 exclusively from pricing rows that read EXACTLY 0.00, so a
        SKU with no pricing row at all is absent from the set and, unless it is recognised
        free (below), stays in the result here. That is the repo's settled reading (PR #207):
        an unpriced SKU is one whose price is unknown, and excluding it would silently drop a
        licence the removal genuinely takes away.

        OWNER RULING (2026-10-09), verbatim: "In LOA reporting and partner incentive claims, an
        unpriced trial must be counted as $0 / free, and it cannot be used to justify paid
        license claims." So "free" here is Test-SkuRecognisedFree -- the same predicate as
        010's paid-or-free card, 125's free path and SummaryEngine's disabled-account split:
        on a licence the price list does not price above zero, an explicit 0.00 price row, a
        part number carrying a trial / free sign-up marker, or a product name that says Trial,
        Free or Viral. A trial therefore leaves the stack (and the stamp). Every other
        licence, a NAMED SKU with no price row included, is paid at an unknown price and stays.

        MEASURED CONSEQUENCE (2026-10-09): 125-GuestReview feeds this stack to its mailbox
        census, whose rule is "an Unknown mailbox grant KEEPS the replacement leg"; a
        recognised-free trial no longer reaches that rule. A guest with a 1.5 GB user mailbox
        holding WIN10_VDA_E3 + TEAMS_COMMERCIAL_TRIAL therefore books GUEST_REVIEW Tier 1 at
        the whole EUR 181.44 instead of Tier 2 at EUR 139.44 -- which is what master already
        books for a guest holding an explicit 0.00-row free licence (OFFICESUBSCRIPTION +
        TEAMS_EXPLORATORY: Tier 1, EUR 194.04).

        A LICENCE THE AUDIT COUNTS ASIDE IS NOT IN THE STACK (2026-10-12). The stack is what the
        figure covers, and AnnualCost no longer covers a tenant-level subscription or a Dynamics
        365 app licence that carries a price (Test-SkuIsAssessable is false for it): its yearly
        price is in Total Annual M365 Spend and in the user row's Unassessed Licence Cost column,
        in no card. Stamping it would claim euros the seat's figure never held, and a consumer
        that prices its claims (125's and 130's netting) would take that price out of a baseline
        it was never in. One that has NO price stays, like any unpriced paid licence (PR #207):
        the removal takes it away, and the card names it with Get-UnpricedLicenseClause. Cards
        say that a licence is held and not in the figure with Get-UnassessedLicenceClause. The cards that CLAIM it (the
        sign-in routes, Add-UnassessedLicenceClaim) append its part number to this stack, so the stack stays what the
        assessable figure covers.

        PROPERTY-GUARDED, failing OPEN to the whole SkuList: a tenant hashtable with no
        SkuData, or SkuData with no FreeSkuSet, means "the free set could not be read", and
        the conservative answer for a CLAIM is the wider one -- a claim that names one SKU
        too many can only make a downstream consumer defer, while a claim that names one too
        few lets a second card re-book the same licence. (A catalogue with a free set but no
        price list reads nothing as free too: Test-SkuRecognisedFree's load gate.) The guard
        also matters because this runs inside a scenario Evaluate block, where ScenarioEngine
        SWALLOWS exceptions: a throw here would delete the user's whole assessment, not just
        the stamp.
    .PARAMETER Ctx
        The [UserContext] (untyped -- Helpers.psm1 carries no 'using module Classes.psm1';
        only .SkuList is read).
    .PARAMETER Tenant
        The tenant context hashtable; only .SkuData is read (its FreeSkuSet gates the
        fail-open above, then Test-SkuRecognisedFree reads its MonthlyPrices, FreeSkuSet and
        FriendlyNames).
    .OUTPUTS
        System.String[] -- the paid SkuList entries in SkuList order. Empty array (never
        $null) when the seat holds nothing, or nothing paid. The leading-comma return keeps
        a 1-element result an array instead of unwrapping to a bare string, so callers must
        ASSIGN and then use the variable -- piping nests it and -contains silently fails
        (the PR #165 contract Get-PriorClaimedSkus carries too).
    #>
    param(
        [Parameter(Mandatory)] [AllowNull()] $Ctx,
        [Parameter(Mandatory)] [AllowNull()] $Tenant
    )
    if ($null -eq $Ctx) { return , [string[]]@() }
    $skus = @($Ctx.SkuList | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($skus.Count -eq 0) { return , [string[]]@() }
    # -is [IDictionary] before ContainsKey, the orchestrator's own idiom: ContainsKey THROWS
    # on a PSCustomObject, and a throw here costs the user their whole assessment.
    $free = $null
    $sd = $null
    if ($Tenant -is [System.Collections.IDictionary] -and $Tenant.Contains('SkuData')) {
        $sd = $Tenant['SkuData']
        if ($sd -is [System.Collections.IDictionary] -and $sd.Contains('FreeSkuSet')) { $free = $sd['FreeSkuSet'] }
    }
    # Counted aside: priced, and failing Test-SkuIsAssessable. Read with the same catalogue the price is read from.
    $countedAside = { param($s) (-not (Test-SkuIsAssessable -Sku $s -SkuData $sd)) -and ((Get-SkuMonthlyPrice $s) -gt 0) }
    if ($null -eq $free) { return , [string[]]@($skus | Where-Object { -not (& $countedAside $_) }) }
    return , [string[]]@($skus | Where-Object { -not (Test-SkuRecognisedFree -Sku $_ -SkuData $sd) -and -not (& $countedAside $_) })
}

function Format-LicenseNameList {
    <#
    .SYNOPSIS
        The product names of some held licences as one readable list: "A", "A and B",
        "A, B and C", and from four on "A, B, C and N more". Empty for no licence.
    .DESCRIPTION
        Names come from Resolve-SkuFriendlyName, which returns the part number itself for one
        the catalogue does not name. At most three names are listed, then the rest are counted.
        The ONE join behind Get-UnpricedLicenseClause and 010's unknown-licence archive sentence,
        so the two cannot word the same list differently. Exported because the scenarios can
        reach only exported functions. Blank entries are skipped.
    .PARAMETER Skus
        The held part numbers.
    #>
    param([AllowNull()] [string[]]$Skus)
    $held = @($Skus | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($held.Count -eq 0) { return '' }
    $names = @($held | ForEach-Object { Resolve-SkuFriendlyName $_ })
    if ($names.Count -eq 1) { return $names[0] }
    if ($names.Count -eq 2) { return "$($names[0]) and $($names[1])" }
    if ($names.Count -eq 3) { return "$($names[0]), $($names[1]) and $($names[2])" }
    return "$($names[0]), $($names[1]), $($names[2]) and $($names.Count - 3) more"
}

function Get-UnpricedLicenseClause {
    <#
    .SYNOPSIS
        The one sentence a card adds when licences it holds carry no list price, so the reader
        knows which licences the figure does not cover. Empty when there is none.
    .DESCRIPTION
        An unpriced licence is PAID, not free (Test-SkuRecognisedFree), but it adds nothing to
        the account's cost, so a card that books the account's cost silently leaves it out. The
        clause names it. Two forms, by whether anything else on the account IS priced:
          * -NothingPriced $true:  " No list price is on file for <names>, so no saving is
            counted for it." (".. for them." for 2 or more licences)
          * -NothingPriced $false: " No list price is on file for <names>, so it is not counted
            in this figure." (".. so they are not counted in this figure.")
        The names are Format-LicenseNameList's: "A", "A and B", "A, B and C", "A, B, C and 2
        more" (the part number itself for one the catalogue does not name). The sentence
        carries a LEADING SPACE so a caller
        splices it straight after a full stop, and it holds no amount, so the dashboards' euro
        badge extractor never lifts it.

        -Inline gives the same words as a parenthetical, for a card with no sentence to spare:
        " (no list price is on file for <names>, so it is not counted in this figure)". It has a
        leading space and no closing period, so a caller splices it straight after the figure it
        qualifies and ahead of that sentence's own full stop. 010's hold card (INACTIVE_HOLD) is
        that caller: its money sentence is the seventh rendered bullet of the card, so a sentence of
        its own would be an eighth. Like the sentence it holds no amount, so the dashboards' euro
        badge extractor never lifts it.
    .PARAMETER Skus
        The held part numbers with no price; blank entries are skipped.
    .PARAMETER NothingPriced
        $true when no licence on the account has a price (the account's cost is 0).
    .PARAMETER Inline
        Return the parenthetical form (no capital, no closing period) instead of the sentence.
    #>
    param(
        [AllowNull()] [string[]]$Skus,
        [bool]$NothingPriced,
        [switch]$Inline
    )
    $held = @($Skus | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($held.Count -eq 0) { return '' }
    $list = Format-LicenseNameList -Skus $held
    $plural = ($held.Count -gt 1)
    if ($NothingPriced) {
        $tail = if ($plural) { 'so no saving is counted for them' } else { 'so no saving is counted for it' }
    } else {
        $tail = if ($plural) { 'so they are not counted in this figure' } else { 'so it is not counted in this figure' }
    }
    if ($Inline) { return " (no list price is on file for $list, $tail)" }
    return " No list price is on file for $list, $tail."
}

function Test-SkuIsNoTeams {
    <#
    .SYNOPSIS
        Round-2 batch C (BF-108 / BF-091 / BF-069): single source of truth for "is this HELD
        spelling a Teams-unbundled edition?" -- the predicate a swap scenario must consult
        before it picks a target, so a customer who deliberately unbundled Teams is never
        pointed at a with-Teams product (the RC4 defect class).
    .DESCRIPTION
        NAME-BASED, and that is a deliberate choice over the suiteIncludes TEAMS1 read that
        085/145/180/250/255/265 use. Those files each drive off a CLOSED, audited literal list
        where every member has been checked to carry an accurate suiteIncludes entry. 080 and
        050 do not: their source set is Get-PremiumSuiteSet, an OPEN set, and it admits
        DEVELOPERPACK_E5 -- priced at 55.20, a member of premiumSuites, and carrying a
        catalogue entry that is a strict 25-of-33 subset of SPE_E5's with TEAMS1 MISSING.
        Microsoft Learn's licensing-service-plan-reference row for that product (GUID
        c42b9cae-ea4f-4ab7-9717-81576235ccac) lists TEAMS1, TEAMS, MCOSTANDARD and MCOEV, so
        the absence is a catalogue data bug, not a Teams-unbundled edition. A TEAMS1 read in
        080 would therefore aim a real with-Teams holder at Microsoft_365_F3_EEA_(no_Teams)
        and OVERSTATE the saving with the wrong product -- strictly worse than the bug being
        fixed. The name predicate does not have that failure mode, and until BF-135/PR 2 filled
        their rows it was the ONLY signal available for the nine spellings that carried no
        suiteIncludes entry at all (both HUB M3/M5 spellings, the EEA E5
        without-Audio-Conferencing pair, Office_365_E1_(no_Teams),
        Office_365_w/o_Teams_Bundle_E1, and the Unattended E3 spelling among them). The name
        stays the PRIMARY signal; a row's TEAMS1 only ever corroborates true -> false.

        The algorithm is the one already proven in modules/TargetLicense.psm1's Test-TlNoTeams
        (strip [_ ], lowercase, match 'noteams' or 'w/oteams'; partnumber first, catalogue
        friendly name second). That copy is DELIBERATELY NOT consolidated onto this one:
        TargetLicense carries its own pinned money contracts and 215 tests, and the
        corroboration leg below would change its answers for the fourteen no-TEAMS1 entries.
        Tracked separately.

        CORROBORATION LEG: when the held spelling HAS its own suiteIncludes entry and that
        entry carries TEAMS1, the catalogue overrides the name and the answer is $false. It
        can only ever make the answer MORE conservative (with-Teams targets are the dearer
        ones, so "unknown" never lets a larger figure through -- the BF-066 rule). Measured
        across the whole catalogue it is a verified no-op today: zero SKUs carry TEAMS1 while
        their partnumber or friendly name says no-Teams. It exists so a future catalogue
        disagreement fails toward with-Teams instead of silently flipping a swap target.

        FEED IT THE HELD SPELLING. Passing a canonical is a contract violation: alias
        resolution collapses every no-Teams spelling onto its WITH-Teams canonical, so a
        genuine no-Teams holder would come back $false.
    .PARAMETER Sku
        The HELD partnumber. Null/empty answers $false (fail toward with-Teams). Deliberately
        not Mandatory and empty-allowed: callers pipe raw SkuList entries in, and
        Invoke-Scenarios swallows an Evaluate that throws, so a blank entry must not silently
        delete a whole assessment.
    .PARAMETER SkuData
        Optional catalogue. Defaults to the module-scope catalogue Initialize-SkuData built,
        which is the same hashtable scenarios receive as $tenant.SkuData.
    #>
    param(
        [AllowNull()][AllowEmptyString()][string]$Sku,
        $SkuData
    )
    if ([string]::IsNullOrWhiteSpace($Sku)) { return $false }
    if ($null -eq $SkuData) { $SkuData = $script:SkuData }
    $clean = $Sku -replace '[\u200B\uFEFF]', ''

    $nameSaysNoTeams = $false
    $norm = ($clean -replace '[_ ]', '').ToLowerInvariant()
    if ($norm -match 'noteams' -or $norm -match 'w/oteams') {
        $nameSaysNoTeams = $true
    } else {
        # Read the friendly name from the SUPPLIED catalogue when it has one, so -SkuData means
        # the same thing on both legs; otherwise Resolve-SkuFriendlyName, which falls back to
        # the partnumber for an unknown SKU (harmless -- the partnumber was tested above).
        $fn = ''
        if ($null -ne $SkuData -and $SkuData.ContainsKey('FriendlyNames') -and
            $null -ne $SkuData.FriendlyNames -and $SkuData.FriendlyNames.ContainsKey($clean)) {
            $fn = [string]$SkuData.FriendlyNames[$clean]
        } else {
            $fn = Resolve-SkuFriendlyName $clean
        }
        $fnorm = ($fn -replace '[_ ]', '').ToLowerInvariant()
        $nameSaysNoTeams = ($fnorm -match 'noteams' -or $fnorm -match 'w/oteams')
    }
    if (-not $nameSaysNoTeams) { return $false }

    if ($null -ne $SkuData -and $SkuData.ContainsKey('SuiteIncludes')) {
        $si = $SkuData.SuiteIncludes
        if ($null -ne $si -and $si.ContainsKey($clean) -and (@($si[$clean]) -contains 'TEAMS1')) { return $false }
    }
    return $true
}

function Test-SkuBundlesEntraP2 {
    <#
    .SYNOPSIS
        Returns $true when the SKU's bundle carries Entra ID P2 as a component --
        i.e. removing a standalone AAD_PREMIUM_P2 next to it loses nothing.
    .DESCRIPTION
        Single source of truth for the Entra-P2-bundler classification shared by
        200-EntraP2Downgrade (deference: a bundled P2 makes the downgrade rec
        wrong) and 230-DefenderOverlap (the EntraP2 redundancy leg). Verified
        against docs/Modern-Work-Plan-Comparison-Enterprise.pdf (June 2026, page
        7): M365 E5/E7, Defender Suite (=E5 Security/IDENTITY_THREAT_PROTECTION),
        EMS E5, Defender Suite FLW and Defender + Purview Suite FLW bundle Entra
        ID P2; Office 365 E5 does NOT (Entra Free only). Derived from
        M365SkuData.json planCapabilities EntraIdTier == 'P2' (Get-PlanCapabilities
        resolves the no-Teams/EEA aliases) with PREREQUISITE products excluded:
        ENTRA_SUITE requires an Entra P1/P2 base (Microsoft sells a separate
        'Entra Suite Add-On for Entra ID P2'), and ENTRA_ID_GOVERNANCE(_P2)
        REQUIRES Entra P1/P2 (PDF footnotes 14/15) -- next to those a standalone
        P2 is load-bearing, not redundant. AAD_PREMIUM_P2 itself is the add-on
        under test. ITP_FOR_EMS_E5 has no P2 capability entry by design (its
        mandatory EMS E5 base carries the P2 and triggers on its own).

        A profile that names an EntraIdTier is the DETERMINED answer. A spelling
        whose profile names no Entra tier -- or that has no profile at all -- answers
        from its OWN suiteIncludes row (AAD_PREMIUM_P2 in it), the catalogue's other
        statement of what the licence bundles and the one 070-DuplicateDetection
        reads. Without that leg the two readers disagreed: Microsoft 365 Security and
        Compliance for Firstline Workers has no capability profile, and once its row
        carried Entra ID P2 (Microsoft Learn's service plan reference, checked
        2026-10-03) 070 booked a standalone P2 beside it as redundant (109.68) while
        200 still downgraded the same P2 (32.76) -- one licence, two treatments,
        summed on the row. The held spelling's own row only, no alias hop: the
        Test-SkuGrantsMailbox rule (an alias that has a profile already answered).
    #>
    param([Parameter(Mandatory)] [string]$Sku)
    $entraP2NonBundlers = @('AAD_PREMIUM_P2', 'ENTRA_SUITE', 'Microsoft_Entra_Suite',
                            'ENTRA_ID_GOVERNANCE', 'Microsoft_Entra_ID_Governance',
                            'ENTRA_ID_GOVERNANCE_P2', 'Microsoft_Entra_ID_Governance_P2')
    if ($Sku -in $entraP2NonBundlers) { return $false }
    $caps = Get-PlanCapabilities $Sku
    if ($caps -and "$($caps.EntraIdTier)".Trim()) { return ($caps.EntraIdTier -eq 'P2') }
    $rows = if ($script:SkuData -and $script:SkuData.ContainsKey('SuiteIncludes')) { $script:SkuData.SuiteIncludes } else { $null }
    return [bool]($null -ne $rows -and $rows.ContainsKey($Sku) -and (@($rows[$Sku]) -contains 'AAD_PREMIUM_P2'))
}

function Resolve-SkuCanonicalBase {
    <#
    .SYNOPSIS
        Resolves a HELD partnumber to its canonical base via SkuData.PlanCapabilityAliases
        (e.g. Microsoft_365_E3_(no_Teams) -> SPE_E3, Office_365_F3_EEA_(no_Teams) ->
        DESKLESSPACK), so every EEA / no-Teams / HUB / COMM / unattended spelling collapses
        onto the base a membership test or regex already reasons about.
    .DESCRIPTION
        Single source of truth for the alias hop, extracted in the BF-011/013 batch. Applying
        a literal list or a `^(...)` regex to the RAW held partnumber is the defect class this
        exists to prevent: 082-FrontlineComplianceBreach's 3-literal F-series trigger missed
        4 real spellings, and 020-SharedMailbox's Exchange-bearing regex missed 20 suites
        (17 of them alias-recoverable) -- in both cases the check already INTENDED to cover
        that family, the spelling just never matched. Same generic-over-literal-list reasoning
        as Get-TenantFamilyInfo (PR #49), whose own self-review found that hardcoding ~10 more
        literals still missed the HUB variants the alias map resolves for free.

        ONE hop, deliberately: verified against M365SkuData.json that no alias VALUE is itself
        an alias KEY, so the map is flat and a loop would be dead code. (Contrast
        070-DuplicateDetection's skuCoverageAliases chain, which is a DIFFERENT map and does
        need two hops.)

        Callers that display the SKU must keep the HELD spelling -- resolution is for the
        membership test only; the customer holds the variant, not the canonical base.

        Null-safe by the same defensive idiom as Get-TenantFamilyInfo: an absent $SkuData or
        alias map returns the held partnumber unchanged rather than throwing.

        NOTE: three pre-existing private copies of this hop remain (Get-TenantFamilyInfo,
        Test-IsPremiumSuite, TargetLicense.psm1's Resolve-SkuCanonical). They are deliberately
        NOT collapsed onto this helper in the BF-011/013 batch -- each is covered by pinned
        drift-guard tests and TargetLicense's is a documented module-local copy -- but new
        call sites must use THIS one rather than re-inlining a fourth.
    .OUTPUTS
        System.String -- the canonical base, or the held partnumber when no alias applies.
    #>
    param(
        # NOT Mandatory, and empty explicitly allowed: a Mandatory [string] REJECTS '' and
        # $null at bind time with a terminating error. Every caller pipes raw SkuList entries
        # in (`... | Where-Object { (Resolve-SkuCanonicalBase -Sku $_ ...) -match ... }`), and
        # ScenarioEngine SWALLOWS an exception thrown inside Evaluate -- so one blank entry
        # would silently delete the whole assessment for that user rather than failing loudly.
        # That is a worse outcome than the miss this helper exists to fix. Build-UserContext
        # (UserContext.psm1:486) does filter blanks today, but [UserContext] is a public class
        # any caller can populate directly, and the operators this replaced (`-in`, `-match`)
        # were both total functions over empty input.
        [AllowEmptyString()] [AllowNull()] [string]$Sku,
        $SkuData
    )
    if ([string]::IsNullOrWhiteSpace($Sku)) { return $Sku }
    if ($null -ne $SkuData -and $SkuData.ContainsKey('PlanCapabilityAliases') -and
        $null -ne $SkuData.PlanCapabilityAliases -and
        $SkuData.PlanCapabilityAliases.ContainsKey($Sku)) {
        return [string]$SkuData.PlanCapabilityAliases[$Sku]
    }
    return $Sku
}

function Test-SkuBundlesCpcPrereq {
    <#
    .SYNOPSIS
        Returns $true when the HELD suite itself supplies the Windows 365 Enterprise
        (Cloud PC) prerequisites -- i.e. downgrading off it would strip them.
    .DESCRIPTION
        Single source of truth for the Cloud PC prerequisite read shared by the
        downgrade scenarios (255-E3ToE1Downgrade, 256-ExoOnlyDowngrade,
        265-F3ToF1Downgrade). A downgrade must be blocked with a Savings=0 review
        card when the source suite is the thing providing the prerequisites and the
        target does not.

        The prerequisite set is 150-CloudPcUtilization.ps1:52-57's: Intune + Entra ID
        P1 (+ Windows Enterprise). This helper answers the narrower, discriminating
        half of that -- does the suite's own suiteIncludes carry INTUNE_A,
        AAD_PREMIUM or AAD_PREMIUM_P2 -- keying on the SAME tokens 150's Intune and
        Entra checks do (150:52-53 accepts EITHER Entra spelling, because P2 is a
        superset of P1), so the two reads cannot drift apart. AAD_PREMIUM_P2 joined
        this list in PR #158 (cubic finding 2): the five real catalogue entries it
        newly matches -- DEFENDER_SUITE_FLW, IDENTITY_THREAT_PROTECTION,
        M365_DEFENDER_SUITE_BUSINESS, SPE_F5_SEC, SPE_F5_SECCOMP -- are all security
        add-ons rather than downgrade sources, so no consumer's answer changes on
        today's data; it is a lockstep fix, and it matters most on the survivor side
        (Get-CpcPrereqSurvivors), where a co-held P2 add-on genuinely keeps the Entra
        prerequisite alive. Verified against M365SkuData.json: SPE_E3 /
        MICROSOFT365_E3 / the M365 no-Teams variants / EDU A3 all carry both, while
        ENTERPRISEPACK / O365_w/o_Teams_Bundle_E3 / Office_365_E3_(no_Teams) carry
        neither (an Office-365-family holder with a Cloud PC necessarily sources the
        prerequisites from some other SKU, which the downgrade does not touch).

        A shared helper rather than two private copies on purpose: a re-inlined copy
        of a shared read is the drift class that produced past money bugs (see
        Test-SkuClaimedByPrior, whose three re-inlined copies hid BF-008 entirely).

        HELD-FIRST, canonical fallback (the PR #153 rule): capability reads stay on
        the HELD spelling's own suiteIncludes entry, because spellings sharing a
        canonical base do NOT necessarily share its bundle (M365EDU_A3_* alias to
        SPE_E3 yet omit ATP_ENTERPRISE). Only when the held spelling has NO entry of
        its own does this fall back to Resolve-SkuCanonicalBase's canonical -- which
        recovers the entry-less HUB/EEA/unattended spellings for free.

        FAILS CLOSED to $true: when neither the held spelling nor the canonical has a
        suiteIncludes entry -- or the SKU/catalogue is blank -- "unknown" must not
        read as "bundles nothing". Consumers use $true to BLOCK a money-bearing
        downgrade behind a review card, so $true is the safe direction: the worst
        case is a card asking a human to check, whereas a wrong $false quotes a
        saving that breaks the user's Cloud PC.

        DELIBERATE ASYMMETRY with the two siblings below: Test-SkuEntitlesWindowsEnterprise
        and Get-CpcPrereqSurvivors default the OTHER way ($false on unknown input),
        because their answers are consumed in the SURVIVOR direction, where $true
        UNBLOCKS a downgrade. Both defaults follow the same rule -- unknown must never
        be the value that lets a saving through -- and that rule points in opposite
        directions for a "does the source supply it" question and a "does something
        else still supply it" question.
    .OUTPUTS
        System.Boolean
    #>
    param(
        # NOT Mandatory, and empty/null explicitly allowed -- same reasoning as
        # Resolve-SkuCanonicalBase above: a Mandatory [string] rejects '' and $null at bind
        # time with a terminating error, and ScenarioEngine SWALLOWS exceptions thrown inside
        # an Evaluate block, so one blank SkuList entry would silently delete the whole
        # assessment for that user rather than failing loudly.
        [AllowEmptyString()] [AllowNull()] [string]$Sku,
        $SkuData
    )
    # -- Cloud PC Enterprise prerequisite tokens, kept identical to 150-CloudPcUtilization.ps1:52-53
    #    (which accepts EITHER Entra spelling -- AAD_PREMIUM_P2 is a superset of AAD_PREMIUM) --
    $cpcPrereqPlans = @('INTUNE_A', 'AAD_PREMIUM', 'AAD_PREMIUM_P2')

    if ([string]::IsNullOrWhiteSpace($Sku)) { return $true }
    if ($null -eq $SkuData -or -not $SkuData.ContainsKey('SuiteIncludes') -or
        $null -eq $SkuData.SuiteIncludes) { return $true }

    $suiteIncludes = $SkuData.SuiteIncludes
    # Held spelling first; only an ABSENT entry falls back to the canonical base.
    $entry = $null
    if ($suiteIncludes.ContainsKey($Sku)) {
        $entry = $suiteIncludes[$Sku]
    } else {
        $canonical = Resolve-SkuCanonicalBase -Sku $Sku -SkuData $SkuData
        if ($canonical -ne $Sku -and $suiteIncludes.ContainsKey($canonical)) {
            $entry = $suiteIncludes[$canonical]
        }
    }
    # Neither spelling is in the catalogue -- fail closed rather than assert a negative.
    if ($null -eq $entry) { return $true }

    foreach ($plan in $cpcPrereqPlans) {
        if ($entry -contains $plan) { return $true }
    }
    return $false
}

function Test-SkuEntitlesWindowsEnterprise {
    <#
    .SYNOPSIS
        Returns $true when the SKU carries the Windows 10/11 Enterprise entitlement --
        the third Windows 365 Enterprise (Cloud PC) prerequisite.
    .DESCRIPTION
        Hoisted verbatim (PR #158) from 150-CloudPcUtilization.ps1's inline
        $winEntSuiteRx fallback so that 150, the survivor probe below, and the
        downgrade scenarios all answer this question the same way. A re-inlined copy
        of a shared read is the drift class that produced past money bugs (see
        Test-SkuClaimedByPrior, whose three re-inlined copies hid BF-008 entirely).

        This leg is a SKU-NAME test rather than a bundle read on purpose: no
        suiteIncludes entry in M365SkuData.json carries a Windows OS token at all
        (the only WIN* token anywhere in suiteIncludes is WIN_DEF_ATP, which is
        Defender for Endpoint), so there is nothing to read. Held-OR-canonical: the
        modern MICROSOFT365_E3 / MICROSOFT365_E5 spellings do not match the pattern
        directly and would otherwise be missed -- that miss WAS BF-058, where an M365
        E3 Cloud PC holder was told as a High-confidence compliance finding that
        Windows 10/11 Enterprise was absent.

        THE PATTERN IS MICROSOFT'S OWN PREREQUISITE-INCLUSION LIST, not an inference
        from the capability catalogue. learn.microsoft.com/windows-365/enterprise/
        windows-365-flex-license and .../windows-365-reserve-license both state the
        Windows Enterprise + Intune + Entra ID P1 prerequisite licenses are "included
        in: Microsoft 365 E3, E5, F3, A3, A5, Business Premium, and Microsoft 365
        Education Student Use Benefit subscriptions" -- exactly what the alternation
        encodes, down to M365EDU_A5_STUUSEBNFT (verified 2026-08-17).

        Business Premium (SPB) therefore BELONGS on this list and must not be removed
        on the strength of M365SkuData.json's SPB.planCapabilities.WindowsEnterprise
        being false: that flag is the OS-EDITION fact (Business Premium ships Windows
        Business), whereas the question here is the LICENSING one -- which
        subscriptions Microsoft counts as supplying the Windows 365 prerequisite. The
        two are different facts and this helper needs the second.

        FAILS to $false on an unknown, blank or unresolvable SKU -- the OPPOSITE of
        Test-SkuBundlesCpcPrereq's fail-closed $true, and deliberately so. This answers
        a POSITIVE entitlement question whose main consumer (Get-CpcPrereqSurvivors)
        reads it in the SURVIVOR direction, where $true UNBLOCKS a money-bearing
        downgrade. Both defaults obey the same rule: "unknown" must never be the value
        that lets a saving through.
    .OUTPUTS
        System.Boolean
    #>
    param(
        # NOT Mandatory, and empty/null explicitly allowed -- same reasoning as
        # Resolve-SkuCanonicalBase / Test-SkuBundlesCpcPrereq above: a Mandatory [string]
        # rejects '' and $null at bind time with a terminating error, and ScenarioEngine
        # SWALLOWS exceptions thrown inside an Evaluate block, so one blank SkuList entry
        # would silently delete the whole assessment for that user rather than failing loudly.
        [AllowEmptyString()] [AllowNull()] [string]$Sku,
        $SkuData
    )
    # Pattern moved here byte-for-byte from 150 -- do not "tidy" it without re-checking it
    # against the Learn prerequisite list cited above.
    $winEntSuiteRx = '^(SPE_E[35]|SPE_F1|SPB|M365EDU_A[35]|M365EDU_A5_STUUSEBNFT|Microsoft_365_Business_Premium)'
    if ([string]::IsNullOrWhiteSpace($Sku)) { return $false }
    if ($Sku -match $winEntSuiteRx) { return $true }
    return ((Resolve-SkuCanonicalBase -Sku $Sku -SkuData $SkuData) -match $winEntSuiteRx)
}

function Get-CpcPrereqSurvivors {
    <#
    .SYNOPSIS
        After removing ONE instance of $RemovedSku from the held list, do the REMAINING
        SKUs still supply each Windows 365 Enterprise prerequisite? Returns
        @{ Intune = [bool]; Entra = [bool]; Windows = [bool] }.
    .DESCRIPTION
        PR #158 (cubic findings 3/4). The downgrade scenarios already asked "does the
        source suite supply the Cloud PC prerequisites itself" (Test-SkuBundlesCpcPrereq)
        and blocked when it did -- but never asked whether some OTHER held SKU supplies
        them too. A user holding Microsoft 365 E3 + EMS + a standalone Windows E3 loses
        nothing when the E3 goes, and blocking there deletes a valid finding.

        Per remaining SKU, each leg is satisfied by either the partnumber itself or a
        KNOWN suiteIncludes entry (held-first, canonical fallback -- the PR #153 rule,
        because spellings sharing a canonical base do not necessarily share its bundle):
          Intune  -- partnumber INTUNE_A, or a known entry containing INTUNE_A.
          Entra   -- partnumber AAD_PREMIUM / AAD_PREMIUM_P2, or a known entry containing
                     either (P2 is a superset of P1, exactly as 150:53 reads it).
          Windows -- a standalone per-user Windows SKU (Get-WindowsStandaloneSkus, the
                     same single source of truth 215-WindowsLicenseWaste consumes), or
                     Test-SkuEntitlesWindowsEnterprise.

        The Windows leg's standalone list is deliberately the SHARED five-entry one
        rather than the three tokens 150 happens to check in EffectiveSkuSet: every
        entry on it is a Learn-verified per-user Windows 10/11 Enterprise licence held
        independently of any suite, so counting it as a survivor is a true statement,
        and the list is KNOWN DATA rather than an unknown-SKU pass.

        FAILS OPEN to $false per leg: an unknown co-held SKU contributes nothing.
        This is the money-safe direction and the OPPOSITE of Test-SkuBundlesCpcPrereq's
        fail-closed $true, for the reason spelled out in both of their docstrings -- a
        survivor reading $true UNBLOCKS a downgrade and books real savings, so "we have
        no catalogue data for this SKU" must never be read as "it supplies them".

        Only ONE occurrence of $RemovedSku is dropped: a user can hold two seats of the
        same partnumber, and the second one genuinely survives the first's removal.

        A TEAMS ROOMS LICENCE SUPPLIES NO LEG (owner ruling, 2026-11-21). The prerequisites are a person's: a Cloud PC is assigned to a user. A Teams Rooms
        licence (Test-SkuIsTeamsRoomsLicense) is a DEVICE licence: the three spellings that have a catalogue row (Teams Rooms Pro, Standard and Premium) all name
        Intune there, Pro and Premium also Entra ID P1, and the other nine have no row; those plans belong to the room device, so beside the licence being
        removed it does not keep the person's Intune, Entra ID P1 or Windows. It is skipped before any leg is read -- the same rule
        Test-ComplianceTokenSurvives applies to every caller that is not the room oracle.

        The CALLER owns how many legs it needs. 255/256 require all three (their targets
        strip all three); 265 requires only Windows (F1 retains Intune and Entra) -- see
        each scenario's own comment. This helper deliberately states facts, not verdicts.
    .OUTPUTS
        System.Collections.Hashtable -- keys Intune / Entra / Windows, all present on
        every path so callers can read them without ContainsKey guards.
    #>
    param(
        # Same non-Mandatory, empty-tolerant shape as the siblings above: ScenarioEngine
        # swallows Evaluate exceptions, so a bind-time rejection would silently delete a
        # user's whole assessment.
        [AllowEmptyCollection()] [AllowNull()] [string[]]$SkuList,
        [AllowEmptyString()] [AllowNull()] [string]$RemovedSku,
        $SkuData
    )
    $survivors = @{ Intune = $false; Entra = $false; Windows = $false }
    if ($null -eq $SkuList -or $SkuList.Count -eq 0) { return $survivors }

    # Drop exactly one occurrence of the SKU under assessment (-eq is case-insensitive,
    # matching every other partnumber comparison in this codebase).
    $remaining = [System.Collections.Generic.List[string]]::new()
    $dropped = $false
    foreach ($s in $SkuList) {
        if (-not $dropped -and $s -eq $RemovedSku) { $dropped = $true; continue }
        [void]$remaining.Add($s)
    }

    $winStandaloneSkus = Get-WindowsStandaloneSkus
    $suiteIncludes = if ($null -ne $SkuData -and $SkuData.ContainsKey('SuiteIncludes')) { $SkuData.SuiteIncludes } else { $null }

    foreach ($s in $remaining) {
        if ([string]::IsNullOrWhiteSpace($s)) { continue }
        # A Teams Rooms licence is a DEVICE licence (owner ruling, 2026-11-21; see the help): it supplies none of the three legs to a person.
        if (Test-SkuIsTeamsRoomsLicense -Sku $s) { continue }

        # -- partnumber-level reads --
        if ($s -eq 'INTUNE_A') { $survivors.Intune = $true }
        if ($s -eq 'AAD_PREMIUM' -or $s -eq 'AAD_PREMIUM_P2') { $survivors.Entra = $true }
        if ($s -in $winStandaloneSkus) { $survivors.Windows = $true }
        if (-not $survivors.Windows -and (Test-SkuEntitlesWindowsEnterprise -Sku $s -SkuData $SkuData)) {
            $survivors.Windows = $true
        }

        # -- bundle read: held spelling first, canonical only when the held one is absent --
        if ($null -eq $suiteIncludes) { continue }
        $entry = $null
        if ($suiteIncludes.ContainsKey($s)) {
            $entry = $suiteIncludes[$s]
        } else {
            $canonical = Resolve-SkuCanonicalBase -Sku $s -SkuData $SkuData
            if ($canonical -ne $s -and $suiteIncludes.ContainsKey($canonical)) { $entry = $suiteIncludes[$canonical] }
        }
        # An entry-less SKU contributes nothing -- the fail-open default above stands.
        if ($null -eq $entry) { continue }
        if ($entry -contains 'INTUNE_A') { $survivors.Intune = $true }
        if (($entry -contains 'AAD_PREMIUM') -or ($entry -contains 'AAD_PREMIUM_P2')) { $survivors.Entra = $true }
    }

    return $survivors
}

# The service plans that give a person Windows 10/11 Enterprise (or Business) on the licenses Get-LoaAvdSurvivor accepts, as Microsoft's
# service plan reference spells them (read 2026-12-19).
$script:LoaAvdWindowsPlans = @('WIN10_PRO_ENT_SUB', 'Virtualization Rights for Windows 10 (E3/E5+VDA)', 'WIN10_ENT_LOC_F1', 'WINBIZ')
# The catalogue reads these as Microsoft 365 E5; the same reference lists no Windows plan on them.
$script:LoaAvdNoWindowsSkus = @('DEVELOPERPACK_E5', 'M365_E5_SUITE_COMPONENTS')
# Cards that can book without naming the license in FlaggedSkus, and that only ever take a Visio, Power BI, Cloud PC or Intune license.
$script:LoaAvdNeutralTags = @('VISIO_SEEDED', 'PBI_PRO_WASTE', 'CPC_DORMANT', 'CPC_NEVER_SIGNED_IN', 'CPC_LOW_USAGE', 'INTUNE_DEVICE_STALE', 'INTUNE_DEVICE_NEVER_SYNCED')

function Get-LoaAvdSurvivor {
    <#
    .SYNOPSIS
        The first license that keeps a person's access rights to Windows 10/11 Enterprise on Azure Virtual Desktop once $RemovedSku goes,
        or $null where none is verified.
    .DESCRIPTION
        Audit finding 17. Microsoft's eligible licenses (learn.microsoft.com/azure/virtual-desktop/licensing, read 2026-12-19): Microsoft 365
        E3, E5, F3, A3, A5, Business Premium and Student Use Benefit; Windows Enterprise E3 and E5; Windows Education A3 and A5; Windows VDA
        per user. Each license is asked of Get-CpcPrereqSurvivors' Windows leg, which reads the same list (Windows Education is not in it and
        answers no) and skips a Teams Rooms license. Not counted on top of that: a license that an earlier booked card names (FlaggedSkus), an
        unattended license (it is no person's), an E5 spelling without a Windows plan, and a license with one of the Windows plans above
        switched off. Nothing is verified where the tenant carries no per-license switched-off map, or where an earlier card books without
        naming its license (215's ordinary arm, 130 and 260 among them) and is not on the neutral list. A caller that passes a map it built
        itself answers for what is in it.
    .OUTPUTS
        System.String (the held spelling) or $null.
    #>
    param(
        [Parameter(Mandatory)] $Ctx,
        [Parameter(Mandatory)] $Tenant,
        [AllowNull()] $PriorResults,
        [AllowEmptyString()] [AllowNull()] [string]$RemovedSku
    )
    if ((Get-LoaDlpValue -Source $Tenant -Name 'UserLicenseOffTokensMap') -isnot [System.Collections.IDictionary]) { return $null }
    $skuData = Get-LoaDlpValue -Source $Tenant -Name 'SkuData'
    $off = Get-LoaUserLicenseOffEntry -Ctx $Ctx -Tenant $Tenant
    # Assigned before use: the helper returns the set behind a unary comma.
    $claimed = Get-PriorClaimedSkus -PriorResults $PriorResults
    if ($null -ne $PriorResults) {
        foreach ($tag in @($PriorResults.Keys)) {
            if ($script:LoaAvdNeutralTags -contains $tag) { continue }
            foreach ($rec in @($PriorResults[$tag])) {
                if ($null -ne $rec -and $rec.Savings -gt 0 -and @(if ($rec.Metadata) { $rec.Metadata['FlaggedSkus'] | Where-Object { $_ } }).Count -eq 0) { return $null }
            }
        }
    }
    $dropped = $false
    foreach ($sku in @($Ctx.SkuList)) {
        if (-not $dropped -and $sku -eq $RemovedSku) { $dropped = $true; continue }
        if ($claimed -contains $sku -or $sku -match '_RPA|unattended' -or $script:LoaAvdNoWindowsSkus -contains $sku) { continue }
        if ($off -and $off.Contains("$sku") -and @($off["$sku"] | Where-Object { $script:LoaAvdWindowsPlans -contains $_ }).Count -gt 0) { continue }
        if ((Get-CpcPrereqSurvivors -SkuList @($sku) -RemovedSku '' -SkuData $skuData).Windows) { return $sku }
    }
    return $null
}

function Test-ComplianceTokenSurvives {
    <#
    .SYNOPSIS
        After removing ONE instance of $RemovedSku from the held list, does any REMAINING
        held SKU still supply $Token to this user? Returns [bool].
    .DESCRIPTION
        BF-162 / BF-167 conjunct (B). The compliance netting in 080/260 (and the wider
        family 145/255/256) answers "what does this user LOSE by this swap", which takes
        two independent facts: (A) the SOURCE suite grants the entitlement today -- each
        caller's own held-row read INTERSECTED with the disabled-aware EffectiveSkuSet --
        and (B) no OTHER held licence still supplies it once the source is gone. Only (A)
        existed anywhere in the repo. A Business Premium seat drawing Entra ID P1 from a
        co-held EMS therefore had Entra ID P1 netted out of its downgrade delta as though
        the downgrade removed it, which on the live price list (AAD_PREMIUM 6.41 against a
        6.36 delta) clamped the entire EUR 76.32/yr card to zero.

        Per remaining SKU the token is satisfied by either the partnumber itself (the
        service-plan names double as standalone partnumbers -- AAD_PREMIUM, ATP_ENTERPRISE)
        or a KNOWN suiteIncludes entry, read HELD-SPELLING FIRST with the canonical family
        row consulted only when the held spelling has no row of its own (PR #153 rule (d):
        spellings sharing a canonical base do not necessarily share its bundle).

        FAILS CLOSED to $false -- an unknown SKU, an absent catalogue, a blank token and an
        empty list all read "no survivor". This is the OPPOSITE of Get-CpcPrereqSurvivors'
        fail-open $false-per-leg only in appearance: both obey the one rule that "unknown"
        must never be the value that lets a saving through. There a survivor UNBLOCKS a
        downgrade, so $false is the cautious answer; here a survivor RELEASES a netting and
        RAISES the quoted saving, so $false -- keep netting, understate -- is the cautious
        answer. The two defaults agree on the rule and differ only in what the rule implies.

        -DisabledPlans takes the per-user UserDisabledPlansMap entry (a FLAT set of disabled
        service-plan ids with no per-SKU attribution -- 070:168 documents that limitation).
        A disabled token is treated as supplied by nobody, on BOTH the partnumber and the
        bundle path. That is deliberately STRICTER than UserContext.psm1:586-598, which
        filters only the expanded plans and always seeds the held partnumber: with no
        attribution available, "some licence has this plan switched off" cannot be resolved
        to a particular licence, and the conservative reading -- no survivor, keep the
        netting -- is the one that cannot invent a saving.

        -LicenseOffTokens (2026-10-03) takes the user's UserLicenseOffTokensMap entry instead
        (Get-LoaUserLicenseOffEntry: part number -> that licence's own switched-off plans), and
        then the flat set is not read: a remaining licence supplies the token unless ITS OWN plan
        is off. A caller that reads conjunct (A) from ctx.EffectiveSkuSet passes it -- since
        that set is built per licence, a plan switched off on the source suite and live on
        another licence leaves the token in the set, and the flat reading here would then find
        no survivor and net a replacement the downgrade never takes away. A licence an earlier
        card claims is still the caller's to leave out of -SkuList.

        Only ONE occurrence of $RemovedSku is dropped: a user can hold two seats of the same
        partnumber and the second genuinely survives the first's removal.

        WHO THE QUESTION IS ABOUT (owner ruling, 2026-11-21). The question is whether a licence that stays supplies the token to the ACCOUNT being assessed, never
        to a room DEVICE. A Teams Rooms licence (Test-SkuIsTeamsRoomsLicense) is a DEVICE licence: the three spellings that have a catalogue row (Teams Rooms Pro,
        Standard and Premium) all name Intune there, Pro and Premium also Entra ID P1, and the other nine have no row; those plans belong to the room device, so on
        a person's account it is NOT a survivor -- its presence alone is not evidence that the person's Intune app protection or Entra ID P1 survives the removal
        of an E3 or an E5. Without -IncludeDeviceLicenses a Teams Rooms licence in -SkuList is skipped, on the partnumber path and the bundle path alike, and the
        answer reads as if it were not in the list. -IncludeDeviceLicenses gives the device reading back to the callers whose question IS about the device: the room
        oracle's two functions, Get-SkuTokenSupply and Test-SkuCarriesArchiveAddOnBase, each pass it (scenario 160 asks both, per licence, about a room).
        Every other caller asks about an account that is not a room device -- a person (080, 190, 255, 256, 260 and Get-IntuneAppProtectionLeg) or, in scenario 025,
        a shared mailbox -- and there too a Teams Rooms licence is not read as keeping Entra ID P1 (owner ruling, 2026-11-21; the cautious reading: the replacement
        is netted). On a shared mailbox the Rooms licence that reaches this reader today is Teams Rooms Premium (no price row, so it stays in 025's survivor pool;
        the priced Rooms licences sit inside 025's own claim): its Entra ID P1 entitlement is real, but assigning that SKU to a shared mailbox does not establish
        that the mailbox qualifies for the device rights, so the P1 replacement stays netted. That is a replacement-cost assumption for a mailbox whose Conditional
        Access dependency the card preserves, never a rule that every shared mailbox needs P1: 025 nets no P1 when Conditional Access was collected and the mailbox
        is outside its scope, and its precautionary netting when the collection failed is unchanged. A new caller gets this reading unless it asks about the device
        by passing the switch.
    .PARAMETER IncludeDeviceLicenses
        Count a Teams Rooms licence among the licences that supply the token. Only the room oracle passes it (see above).
    .OUTPUTS
        System.Boolean
    #>
    param(
        # Same non-Mandatory, empty-tolerant shape as Get-CpcPrereqSurvivors above:
        # ScenarioEngine SWALLOWS exceptions thrown inside an Evaluate block, so a bind-time
        # rejection of one blank SkuList entry would silently delete a user's whole assessment.
        [AllowEmptyCollection()] [AllowNull()] [string[]]$SkuList,
        [AllowEmptyString()] [AllowNull()] [string]$RemovedSku,
        [AllowEmptyString()] [AllowNull()] [string]$Token,
        $SkuData,
        [AllowNull()] $DisabledPlans,
        [AllowNull()] $LicenseOffTokens,
        [switch]$IncludeDeviceLicenses
    )
    if ([string]::IsNullOrWhiteSpace($Token)) { return $false }
    if ($null -eq $SkuList -or $SkuList.Count -eq 0) { return $false }

    # Filled by foreach rather than the IEnumerable constructor: that overload throws on a
    # null collection, and this parameter must fail OPEN to "nothing disabled" (the absent
    # map is the normal case for every fixture and for a tenant with no disabled plans).
    $perLicence = $LicenseOffTokens -is [System.Collections.IDictionary]
    $disabledSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    if (-not $perLicence -and $null -ne $DisabledPlans) { foreach ($p in $DisabledPlans) { if ($p) { [void]$disabledSet.Add([string]$p) } } }

    # A higher tier of the same capability satisfies the P1 token (cubic PR #188 P2): Entra
    # ID P2 supersets P1 (110's own Risk-CA rule; Test-SkuBundlesCpcPrereq already counts
    # AAD_PREMIUM_P2 for its Entra leg) and Defender for Office 365 P2 (THREAT_INTELLIGENCE)
    # includes every P1 capability per Learn. Exact-token-only matching read a kept P2 as
    # "no survivor" and netted a P1 replacement the seat does not need (understate). The map
    # is closed and additive-only; an unknown token falls back to itself. A satisfier in the
    # disabled set counts for nobody; when every satisfier is disabled there is no survivor.
    $tokenSatisfierMap = @{
        'AAD_PREMIUM'    = @('AAD_PREMIUM', 'AAD_PREMIUM_P2')
        'ATP_ENTERPRISE' = @('ATP_ENTERPRISE', 'THREAT_INTELLIGENCE')
    }
    $satisfiers = @(
        $(if ($tokenSatisfierMap.ContainsKey($Token)) { $tokenSatisfierMap[$Token] } else { @($Token) }) |
        Where-Object { -not $disabledSet.Contains($_) }
    )
    if ($satisfiers.Count -eq 0) { return $false }

    # Drop exactly one occurrence of the SKU under assessment (-eq is case-insensitive,
    # matching every other partnumber comparison in this codebase).
    $remaining = [System.Collections.Generic.List[string]]::new()
    $dropped = $false
    foreach ($s in $SkuList) {
        if (-not $dropped -and $s -eq $RemovedSku) { $dropped = $true; continue }
        [void]$remaining.Add($s)
    }

    $suiteIncludes = if ($null -ne $SkuData -and $SkuData.ContainsKey('SuiteIncludes')) { $SkuData.SuiteIncludes } else { $null }

    foreach ($s in $remaining) {
        if ([string]::IsNullOrWhiteSpace($s)) { continue }
        # A Teams Rooms licence is a DEVICE licence (owner ruling, 2026-11-21; see the help): it supplies nothing to a person, so unless the caller asks about the
        # device (-IncludeDeviceLicenses, the room oracle) it is not a survivor, on the partnumber path and the bundle path below alike.
        if (-not $IncludeDeviceLicenses -and (Test-SkuIsTeamsRoomsLicense -Sku $s)) { continue }
        # Per licence: the satisfiers this licence has not switched off itself.
        $ownSatisfiers = $satisfiers
        if ($perLicence -and $LicenseOffTokens.Contains($s)) {
            $ownOff = @($LicenseOffTokens[$s])
            $ownSatisfiers = @($satisfiers | Where-Object { $ownOff -notcontains $_ })
        }

        # -- partnumber-level read: the standalone licence for the plan itself, or for a
        #    higher tier of the same capability --
        if ($ownSatisfiers -contains $s) { return $true }

        # -- bundle read: held spelling first, canonical only when the held one is absent --
        if ($null -eq $suiteIncludes) { continue }
        $entry = $null
        if ($suiteIncludes.ContainsKey($s)) {
            $entry = $suiteIncludes[$s]
        } else {
            $canonical = Resolve-SkuCanonicalBase -Sku $s -SkuData $SkuData
            if ($canonical -ne $s -and $suiteIncludes.ContainsKey($canonical)) { $entry = $suiteIncludes[$canonical] }
        }
        # An entry-less SKU contributes nothing -- the fail-closed default above stands.
        if ($null -eq $entry) { continue }
        foreach ($sat in $ownSatisfiers) {
            if ($entry -contains $sat) { return $true }
        }
    }

    return $false
}

function Get-LoaArchiveAddOnBaseTokenList {
    # The catalogue tokens of the Exchange Online plans an archive add-on (Test-SkuIsArchiveAddOn)
    # sits on (2026-10-03, owner ruling). Microsoft Learn (Exchange Online Archiving service
    # description, read 2026-10-03): the add-on is sold "as an add-on for" Exchange Online Plan 1,
    # Exchange Online Kiosk, Business Basic and Standard, E1, A1, G1 and F3, and "adds auto-expanding
    # archiving and In-Place Hold and Litigation Hold"; Exchange Online limits: a shared mailbox on
    # litigation hold needs "an Exchange Online Plan 2 license or an Exchange Online Plan 1 license
    # with an Exchange Online Archiving add-on license". The frontline compliance add-ons carry the
    # same archive plan and no mailbox plan, so they sit on a mailbox plan the same way.
    # EXCHANGESTANDARD is the catalogue's Plan 1 token (the standalone, and the rows of Business
    # Basic/Standard, E1 and A1), EXCHANGEDESKLESS its Kiosk token (the standalone, and F3). No
    # Teams Rooms licence carries either (PR #330). A new array on every call.
    return @('EXCHANGESTANDARD', 'EXCHANGEDESKLESS')
}

function Get-LoaLicenseDisabledPlanSet {
    # The switched-off plans ONE held licence is read with (2026-10-03): its own entry in the
    # per-licence map (SkuInventory's UserLicenseOffTokensMap, one user's part) when the caller
    # passes one -- an absent entry means nothing is switched off on that licence -- else the
    # user's flat set, exactly as 070-DuplicateDetection reads the two.
    param([string]$Sku, $DisabledPlans, $DisabledPlansByLicense)
    if ($null -ne $DisabledPlansByLicense) {
        if ($DisabledPlansByLicense.Contains($Sku)) { return , $DisabledPlansByLicense[$Sku] }
        return $null
    }
    if ($null -eq $DisabledPlans) { return $null }
    return , $DisabledPlans
}

function Test-SkuCarriesArchiveAddOnBase {
    <#
    .SYNOPSIS
        Does this held licence carry, switched on, an Exchange Online plan an archive add-on sits on
        -- Exchange Online Plan 1 or Kiosk, standalone or inside a suite? Returns [bool].
    .DESCRIPTION
        2026-10-03. The base half of Get-SkuTokenSupply's archive add-on leg, exported so a card can
        tell a base that is switched off from one that is live: a licence that is a base with every
        plan on but not with its own switched-off plans has its Exchange plan switched off. Reads
        the licence's partnumber and its held-spelling-first bundle row through
        Test-ComplianceTokenSurvives, filtered by that licence's own switched-off plans
        (-DisabledPlansByLicense) or, without one, the user's flat set (-DisabledPlans). FAILS CLOSED
        to $false on a blank licence.

        It is part of the room oracle (Get-SkuTokenSupply's archive add-on leg calls it, and scenario 160 calls it
        directly), so it asks about the DEVICE: it passes -IncludeDeviceLicenses to Test-ComplianceTokenSurvives,
        which otherwise skips a Teams Rooms licence (owner ruling, 2026-11-21; a Teams Rooms licence supplies
        nothing to a person, but the room oracle is not asking about one).
    .OUTPUTS
        System.Boolean
    #>
    param(
        [AllowEmptyString()] [AllowNull()] [string]$Sku,
        $SkuData,
        [AllowNull()] $DisabledPlans,
        [AllowNull()] [System.Collections.IDictionary]$DisabledPlansByLicense
    )
    if ([string]::IsNullOrWhiteSpace($Sku)) { return $false }
    $off = Get-LoaLicenseDisabledPlanSet -Sku $Sku -DisabledPlans $DisabledPlans -DisabledPlansByLicense $DisabledPlansByLicense
    foreach ($baseToken in (Get-LoaArchiveAddOnBaseTokenList)) {
        if (Test-ComplianceTokenSurvives -SkuList ([string[]]@($Sku)) -RemovedSku '' -Token $baseToken -SkuData $SkuData -DisabledPlans $off -IncludeDeviceLicenses) { return $true }
    }
    return $false
}

function Get-SkuTokenSupply {
    <#
    .SYNOPSIS
        Does ONE held licence supply $Token to this user -- on its own, or, for an archive add-on,
        together with an Exchange Online base among -WithSkus? Returns
        @{ Supplies = [bool]; BaseSkus = [string[]] }.
    .DESCRIPTION
        2026-10-03. 160-RoomEquipment decides which held licence a room's litigation hold or
        auto-expanding archive depends on with a per-licence supply oracle, which used to be
        Test-ComplianceTokenSurvives over a one-element list. That read cannot see the Exchange
        Online Archiving add-on (no catalogue row, and its partnumber is not the EXCHANGE_ARCHIVE
        token), so a room holding Exchange Online (Plan 1) and the add-on read as holding nothing
        that licenses its hold or archive, and the add-on, the Plan 1 beside it, or both were
        booked for removal while they licensed it. The frontline compliance add-ons read the
        other way: their rows carry the archive token (PR #329), so they read as licensing the
        hold on their own, with no mailbox plan to add the archive to.

        Per licence:
          * An archive add-on (Test-SkuIsArchiveAddOn -- the add-on and the frontline compliance
            add-ons) asked for EXCHANGE_ARCHIVE supplies it only while its own archive plan is on
            AND some OTHER licence in -WithSkus carries a live Exchange Online Plan 1 or Kiosk plan
            (Test-SkuCarriesArchiveAddOnBase). BaseSkus names those licences, in -WithSkus order.
            With no base it supplies nothing: it adds an archive to a mailbox plan and licenses
            nothing without one. This leg runs FIRST, so a bundle row carrying the archive token
            cannot let an add-on count alone.
          * Anything else: Test-ComplianceTokenSurvives over the one licence, unchanged (the
            partnumber read, the held-spelling-first bundle read, the disabled-plan filter, the
            higher-tier satisfiers). BaseSkus is empty.

        Switched-off plans: with -DisabledPlansByLicense (one user's part of SkuInventory's
        per-licence map) every licence -- the one asked about and each base -- is read with its OWN
        switched-off plans, an absent entry meaning none, as 070-DuplicateDetection reads them.
        Without it every licence is read with the flat per-user set (-DisabledPlans), which cannot
        say which licence has a plan off; a token in it is off on every licence.

        FAILS CLOSED to no supply, as Test-ComplianceTokenSurvives does: a blank licence or token,
        and no catalogue (the add-on leg needs one). The base is the caller's to keep: a caller
        that keeps the add-on for a right must keep a licence from BaseSkus with it.

        THE DEVICE READING (owner ruling, 2026-11-21). This is the room oracle: it asks what ONE licence on a ROOM supplies, and a Teams Rooms licence
        supplies the room device the plans its catalogue row names (Teams Rooms Pro and Premium: Intune and Entra ID P1; Standard: Intune; the other nine
        spellings have no row). Both of this function's reads of Test-ComplianceTokenSurvives therefore pass -IncludeDeviceLicenses: its own plain read below
        and the base read behind the archive add-on leg, which goes through Test-SkuCarriesArchiveAddOnBase and passes it there. Without the switch
        Test-ComplianceTokenSurvives skips a Teams Rooms licence, because on a PERSON's account it supplies nothing. 160-RoomEquipment is the only scenario
        that calls this function; it also calls Test-SkuCarriesArchiveAddOnBase directly, which passes the switch the same way, so its answers are exactly
        what they were before the rule.
    .PARAMETER Sku
        The licence asked about, in the spelling held.
    .PARAMETER Token
        The service-plan token (EXCHANGE_ARCHIVE, AAD_PREMIUM, ...).
    .PARAMETER WithSkus
        The licences that may be an archive add-on's base -- typically those that stay on the
        account. Ignored for anything that is not an archive add-on asked for EXCHANGE_ARCHIVE.
    .PARAMETER SkuData
        The tenant SkuData hashtable.
    .PARAMETER DisabledPlans
        The user's flat UserDisabledPlansMap entry, or $null for "every plan on".
    .PARAMETER DisabledPlansByLicense
        The user's UserLicenseOffTokensMap entry (part number -> switched-off plans), or $null.
    .OUTPUTS
        Hashtable: Supplies ([bool]), BaseSkus ([string[]]).
    #>
    param(
        # Not Mandatory, blank-tolerant: the Test-ComplianceTokenSurvives contract -- ScenarioEngine
        # swallows a throw inside Evaluate, so a bind-time rejection would delete the assessment.
        [AllowEmptyString()] [AllowNull()] [string]$Sku,
        [AllowEmptyString()] [AllowNull()] [string]$Token,
        [AllowEmptyCollection()] [AllowNull()] [string[]]$WithSkus,
        $SkuData,
        [AllowNull()] $DisabledPlans,
        [AllowNull()] [System.Collections.IDictionary]$DisabledPlansByLicense
    )
    $none = @{ Supplies = $false; BaseSkus = [string[]]@() }
    if ([string]::IsNullOrWhiteSpace($Sku) -or [string]::IsNullOrWhiteSpace($Token)) { return $none }
    $clean = ($Sku -replace '[\u200B\uFEFF]', '').Trim()
    $own = Get-LoaLicenseDisabledPlanSet -Sku $Sku -DisabledPlans $DisabledPlans -DisabledPlansByLicense $DisabledPlansByLicense

    if ($Token -eq 'EXCHANGE_ARCHIVE' -and $null -ne $SkuData -and (Test-SkuIsArchiveAddOn -Sku $clean -SkuData $SkuData)) {
        foreach ($p in @($own)) {
            if ($null -ne $p -and ([string]$p).Trim() -in @('EXCHANGE_ARCHIVE', 'EXCHANGE_S_ARCHIVE_ADDON')) { return $none }
        }
        $bases = [System.Collections.Generic.List[string]]::new()
        foreach ($w in @($WithSkus)) {
            if ([string]::IsNullOrWhiteSpace([string]$w)) { continue }
            # A licence is never its own base, and a second seat of the add-on is not one either.
            if ((([string]$w -replace '[\u200B\uFEFF]', '').Trim()) -eq $clean) { continue }
            if ($bases.Contains([string]$w)) { continue }
            if (Test-SkuCarriesArchiveAddOnBase -Sku $w -SkuData $SkuData -DisabledPlans $DisabledPlans -DisabledPlansByLicense $DisabledPlansByLicense) {
                [void]$bases.Add([string]$w)
            }
        }
        if ($bases.Count -eq 0) { return $none }
        return @{ Supplies = $true; BaseSkus = [string[]]$bases.ToArray() }
    }

    # The raw spelling, exactly as callers passed it before this helper existed. -IncludeDeviceLicenses: this is the room oracle, which asks about the device (see the help).
    if (Test-ComplianceTokenSurvives -SkuList ([string[]]@($Sku)) -RemovedSku '' -Token $Token -SkuData $SkuData -DisabledPlans $own -IncludeDeviceLicenses) {
        return @{ Supplies = $true; BaseSkus = [string[]]@() }
    }
    return $none
}

function Get-DesktopActivationCount {
    <#
    .SYNOPSIS
        Total Windows + Mac desktop Office activations recorded for one user in the
        Office activations report. Returns [int]; 0 when there is nothing to read.
    .DESCRIPTION
        FU-12. The Activations report answers a different question from the M365 Apps
        USAGE report every downgrade scenario already reads: usage says whether the
        desktop apps were OPENED in the window, activations say whether they are
        INSTALLED and activated on a device. A card that proposes taking desktop Office
        away is more useful when it can name the installs the change would deactivate.

        This read was already duplicated in 080-FrontlinePipeline (GUARD 2's multi-PC
        gate) and 082-FrontlineComplianceBreach; 190/255 made it four copies, which is
        the drift class this repo has been consolidating out ever since BF-008. 082
        keeps its own loop deliberately -- it also collects the product NAMES for its
        rec text, so it reads more than a count.

        CALLERS MUST GATE ON THE 'ActivationsData' TOKEN THEMSELVES. A zero from this
        helper is "no activation rows for this user", which on a run where the report
        failed to download is indistinguishable from a genuine zero -- the BF-109 rule.
        The helper deliberately does not read tenant.AvailableData: 080's GUARD 2 needs
        the count and the token separately (it hedges rather than blocking when the
        report is missing), and folding them would take that choice away.
    .OUTPUTS
        System.Int32
    #>
    param(
        # Null-tolerant on both parameters, and failing OPEN to 0: this is called from
        # inside scenario Evaluate blocks, where ScenarioEngine SWALLOWS a throw and the
        # user's whole assessment would silently vanish rather than merely losing a note.
        [AllowNull()] $Lookups,
        [AllowEmptyString()] [AllowNull()] [string]$Upn
    )
    if ($null -eq $Lookups -or [string]::IsNullOrWhiteSpace($Upn)) { return 0 }
    $act = $Lookups.Activations
    if ($null -eq $act -or -not ($act -is [System.Collections.IDictionary]) -or -not $act.Contains($Upn)) { return 0 }
    $total = 0
    foreach ($ar in $act[$Upn]) {
        if ($null -eq $ar) { continue }
        # Same product filter and the same Windows + Mac sum as 080:476-480 / 082:68-73.
        if ($ar.'Product Type' -match 'Office|Microsoft 365 Apps|M365 Apps') {
            $total += [int]($ar.'Windows' -as [int]) + [int]($ar.'Mac' -as [int])
        }
    }
    return $total
}

function Get-DuplicateNameLookup {
    <#
    .SYNOPSIS
        Groups licensed, Member-type, non-room/equipment/shared-mailbox users by
        normalized DisplayName. Returns a hashtable: normalized name -> [string[]]
        of UPNs, containing only names held by 2 or more qualifying users.
    .DESCRIPTION
        Licensing status is checked against $UserLicenseMap: a UPN absent from the
        map, or mapped to the literal "[UNLICENSED]" sentinel, is excluded. This
        tool audits license spend, and the consuming scenario's rec text asserts
        the match is "another licensed account" -- an unlicensed name-match isn't
        the signal that scenario is for, so it must never enter a cluster.

        -ExcludeAdminUpns drops admin accounts from the pool for the same reason:
        a deliberate admin/productivity pairing (a separate admin account carrying
        the same person's display name, which is recommended practice) is not
        duplicate-person evidence, and 060-AdminReview already owns the admin
        account's own license question. Excluding the admin side kills both
        directions of such a pair -- the admin account never enters a cluster, and
        the productivity twin's cluster falls below the 2-member threshold. An
        empty list (the default) is exactly the pre-2026-07-28 behaviour.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)][hashtable]$LkpUserObj,
        [Parameter(Mandatory)][hashtable]$LkpMailboxType,
        [Parameter(Mandatory)][hashtable]$UserLicenseMap,
        [string[]]$ExcludeAdminUpns = @()
    )
    # OrdinalIgnoreCase: UPN casing is not guaranteed consistent between the admin-role
    # lookups and LkpUserObj, and a UPN is case-insensitive by definition. Filled by
    # foreach rather than the IEnumerable constructor deliberately -- that overload throws
    # on a null collection, and this parameter must fail OPEN (an absent/empty admin set
    # means "exclude nobody", never an exception that aborts the caller's run).
    $adminSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($adminUpn in $ExcludeAdminUpns) { [void]$adminSet.Add($adminUpn) }
    $groups = @{}
    foreach ($kv in $LkpUserObj.GetEnumerator()) {
        $upn = $kv.Key
        $user = $kv.Value
        if ($adminSet.Contains($upn)) { continue }
        if (-not $user -or [string]::IsNullOrWhiteSpace($user.DisplayName)) { continue }
        if ($user.UserType -eq 'Guest') { continue }
        $mbxType = if ($LkpMailboxType.ContainsKey($upn)) { $LkpMailboxType[$upn] } else { '' }
        if ($mbxType -eq 'RoomMailbox' -or $mbxType -eq 'EquipmentMailbox' -or $mbxType -eq 'SharedMailbox') { continue }
        if (-not $UserLicenseMap.ContainsKey($upn) -or $UserLicenseMap[$upn] -eq '[UNLICENSED]') { continue }
        $normalized = ($user.DisplayName.Trim().ToLowerInvariant()) -replace '\s+', ' '
        if (-not $groups.ContainsKey($normalized)) { $groups[$normalized] = [System.Collections.Generic.List[string]]::new() }
        $groups[$normalized].Add($upn)
    }
    $result = @{}
    foreach ($kv in $groups.GetEnumerator()) {
        if ($kv.Value.Count -gt 1) { $result[$kv.Key] = $kv.Value.ToArray() }
    }
    return $result
}

function Test-DisabledForRemoval {
    <#
    .SYNOPSIS
        True when 010-DisabledAccount has already claimed this user for license REMOVAL,
        so a downstream right-sizer must defer (its downgrade / add-on rec would
        contradict 010 and double-count savings).
    .DESCRIPTION
        Matches ONLY 010's license-removal tags in $priorResults: DISABLED_ACCOUNT,
        DISABLED_ACCOUNT_REVIEW, DISABLED_SHARED_MAILBOX, INACTIVE_HOLD. It deliberately
        EXCLUDES SHARED_MAILBOX_HOLD -- a disabled shared mailbox kept LICENSED for a
        litigation hold. There the base license stays, so add-on reclaims (redundant
        archive / Defender / Power BI / Visio / Entra overlaps) are still real savings
        and must NOT be suppressed. This replaces the old blanket `-not IsAccountEnabled`
        guard, which wrongly suppressed those reclaims on hold-bound shared mailboxes
        (shared mailboxes are sign-in-disabled by design, so "disabled" != "dead").
        ScenarioEngine keys $priorResults by every fired rec's Tag (incl. 010 sub-tags),
        and 010 (Priority 10) runs before every right-sizer, so the tags are present.
    #>
    param($priorResults)
    if ($null -eq $priorResults) { return $false }
    foreach ($t in 'DISABLED_ACCOUNT', 'DISABLED_ACCOUNT_REVIEW', 'DISABLED_SHARED_MAILBOX', 'INACTIVE_HOLD') {
        if ($priorResults.ContainsKey($t)) { return $true }
    }
    return $false
}

function Test-ExoDataVerified {
    <#
    .SYNOPSIS
        True when Exchange Online was connected for this run AND the mailbox sweep
        actually populated data, so EXO-sourced fields (IsLitigationHold, ArchiveStatus,
        AutoExpandingArchive) reflect real data rather than the "not blocked" defaults
        UserContext.psm1 assigns when the key is absent.
    .DESCRIPTION
        SkuInventory.psm1 populates LkpLitigationHold/LkpArchiveStatus/
        LkpAutoExpandingArchive ONLY inside "if ($exoConnected)" -- on a -SkipEXO run or a
        failed EXO connection they stay empty, and UserContext.psm1 defaults the
        corresponding ctx fields to false/absent (the safe/clear value) rather than
        leaving them unmeasured. A scenario that reads those fields without checking this
        first silently treats "we never checked" as "confirmed no hold," which can send a
        hold-bound mailbox a savings-bearing downgrade/removal rec that would break the
        hold. Single source of truth for that check, DRY'd from 010-DisabledAccount's own
        pre-existing inline idiom -- back-compat default $true when the key is absent
        (every $tenant fixture across the test suite that predates this field, and every
        real run before -SkipEXO existed, must keep behaving exactly as before).

        B4a (cubic PR #93 follow-up): ExoConnected alone only proves the connection
        succeeded, not that the per-mailbox sweep returned anything -- a partial failure
        (connected, sweep empty) previously still read as "verified." TenantContext now
        also carries ExoDataPopulated ([bool], stamped by the orchestrator from
        LkpMailboxType.Count -gt 0). Same absent-key back-compat idiom as ExoConnected
        itself: a $Tenant without the key (every pre-existing fixture) is unaffected.

        PER-USER DEPTH (optional -Ctx; Bruno decision 2026-07-26, from a hybrid-Exchange
        run): ExoDataPopulated is a bare emptiness test, so it cannot express "the sweep
        returned data, but not for THIS user". On a hybrid tenant whose mailboxes are
        mostly on-premises it returned 69 records against 1,057 paying users and stamped
        the whole run verified -- while the other 988 carried IsLitigationHold = $false
        purely as UserContext.psm1:341's ContainsKey default, i.e. never observed. 150
        removal-class findings rested on that default.

        A coverage RATIO was considered and rejected: the threshold would be arbitrary,
        and being tenant-wide it would also flip the users who genuinely WERE swept to
        unverified. The per-user gate is exact -- it demotes only accounts the sweep
        actually missed, and leaves the measured ones at full confidence.

        Two conditions, both required, so the gate stays conservative in the right
        direction: this user has no mailbox record (ctx.MailboxType empty -- the same
        absence that makes the hold/archive fields defaults), AND Test-HasMailboxEvidence
        says a mailbox was expected. Without the second half an identity-only account
        (Entra ID P1, no mailbox at all) would collect a hold caveat about a mailbox that
        does not exist. Omitting -Ctx is byte-identical to the tenant-only behaviour, so
        every pre-existing call site and fixture is unaffected until it opts in.
    #>
    param($Tenant, $Ctx)
    if ($null -eq $Tenant -or -not $Tenant.ContainsKey('ExoConnected')) { return $true }
    if (-not [bool]$Tenant.ExoConnected) { return $false }
    if ($Tenant.ContainsKey('ExoDataPopulated') -and -not [bool]$Tenant.ExoDataPopulated) { return $false }
    if ($null -ne $Ctx -and -not "$($Ctx.MailboxType)".Trim() -and (Test-HasMailboxEvidence -Ctx $Ctx)) { return $false }
    return $true
}

function Test-SkuGrantsMailbox {
    <#
    .SYNOPSIS
        Returns $true when holding this SKU actually gives the account a MAILBOX, as opposed
        to merely putting an Exchange service-plan token in its bundle.
    .DESCRIPTION
        OWNER DECISION, 2026-08-17 (BF-047a): Microsoft 365 F1 is CALENDAR-ONLY. The Exchange
        plan in its bundle (EXCHANGEDESKLESS) is there for calendar and free/busy, not for a
        mailbox, so an F1-only account has no mailbox to protect, warn about, or right-size.

        M365SkuData.json already said so -- planCapabilities.M365_F1.ExchangeTier is
        'CalendarOnly' -- but that field had ZERO production consumers (it is absent from
        Merge-UserCapabilities' field list), so the authority sat inert while both live reads
        keyed on the TOKEN and answered "yes, a mailbox": UserContext.psm1's four-token
        HasExchangeEntitlement, and Test-HasMailboxEvidence's EXCHANGE* prefix scan below.
        Three scenarios believed them -- 170 warned about a mailbox quota, 210 booked money
        for an "over-licensed archive", 280 observed low email volume -- all for a mailbox
        that does not exist. This helper is that field's first production consumer.

        RESOLUTION ORDER, and the override is the whole point:
          1. The SKU's own capability profile, via Get-PlanCapabilities, which makes the
             planCapabilityAliases hop itself -- so M365_F1_COMM and the EEA no-Teams
             spelling land on M365_F1's profile with no second literal list here. A named
             ExchangeTier is a DETERMINED answer and BEATS the token evidence below, because
             the token is exactly what lies.
          2. Otherwise the token evidence the previous reads used: the partnumber is itself
             an Exchange plan (the real EXCHANGEDESKLESS / EXCHANGESTANDARD / ... SKUs), or
             its own suiteIncludes entry carries an EXCHANGE* service plan other than the
             archive (below). Most SKUs have no capability profile at all -- only ~38 of ~70
             do -- so this is the normal path.

        'CalendarOnly' AND 'None' are both determined NEGATIVES. 'None' matters: OFFICESUBSCRIPTION
        and O365_BUSINESS are Apps-only SKUs carrying it, and reading "any non-empty tier" as
        $true would have manufactured a mailbox for an Apps-only holder -- the same bug class
        this fix removes, and a regression besides (neither carries an Exchange token today,
        so both already read $false).

        DIRECTION OF THE DEFAULT -- deliberately NOT the fail-closed $true of
        Test-SkuBundlesCpcPrereq, because the question is a different shape. Consumers ask
        "is there a mailbox to protect or warn about". A false POSITIVE costs a hedge or a
        quota card on a mailbox-less seat: noise. A false NEGATIVE silently drops a real
        mailbox's litigation-hold hedge -- the RC2 class, where unmeasured data reads as a
        measured zero. So an UNKNOWN sku that still carries Exchange token evidence reads
        $true (mailbox assumed), and only a determined negative or a total absence of
        evidence reads $false.

        The Exchange Online Archiving add-ons (EXCHANGEARCHIVE / EXCHANGEARCHIVE_ADDON)
        reach the prefix test and read $true DELIBERATELY (cubic #159 R2, declined
        2026-08-17): EOA grants no PRIMARY mailbox, but an EOA-only holder is the
        cross-premises shape -- on-premises primary mailbox plus a HOLD-CAPABLE cloud
        archive the licence itself proves exists -- and this helper's only reachable
        effect for that population is Test-HasMailboxEvidence's hold-hedge gating, where
        $false would silently drop the hedge on an EXO-unverified run (every other
        evidence leg reads empty for an on-premises mailbox). The mailbox-class card
        consumers (170/210/280 via HasExchangeEntitlement) already exclude EOA-only
        holders through the four-token AND-shape, so the $true costs nothing there.

        AN ARCHIVE PLAN IS NOT A MAILBOX (2026-10-03). EXCHANGE_ARCHIVE in a bundle row says
        the licence carries Exchange Online Archiving -- an archive for a mailbox some other
        licence provides -- so the row leg skips it. Microsoft 365 F5 Compliance, F5 Security +
        Compliance and Security and Compliance for Firstline Workers carry that plan and no
        Exchange mailbox plan (Microsoft Learn, "Product names and service plan identifiers for
        licensing", read 2026-10-03), and their rows gained the token that day; read as mailbox
        evidence, all three became mailbox licences of no known tier, which blocked the Kiosk
        replacement 125-GuestReview prices for a Microsoft 365 F3 guest holding one of them
        (measured on the seat sweep). Every other row with the token also carries a mailbox plan,
        or belongs to a partnumber the prefix test answers first (EXCHANGEENTERPRISE, whose row is
        the archive alone), so no other answer moves. The archiving add-ons above are
        PARTNUMBERS and keep their deliberate $true.

        No canonical hop on the suiteIncludes leg, deliberately (contrast
        Test-SkuBundlesCpcPrereq): a spelling that reaches step 2 at all has no capability
        profile even after the alias hop, and Build-UserContext expands EffectiveSkuSet from
        the HELD spelling's own entry -- so a canonical fallback here would credit tokens the
        account was never given.
    .OUTPUTS
        System.Boolean
    #>
    param(
        # NOT Mandatory, and empty/null explicitly allowed -- the Resolve-SkuCanonicalBase /
        # Test-SkuBundlesCpcPrereq contract. A Mandatory [string] rejects '' and $null at bind
        # time with a terminating error, callers pipe raw SkuList entries in, and
        # ScenarioEngine SWALLOWS exceptions thrown inside an Evaluate block -- so one blank
        # entry would silently delete a whole user's assessment rather than failing loudly.
        [AllowEmptyString()] [AllowNull()] [string]$Sku,
        # Optional: falls back to the module-scope catalogue, which is where Get-PlanCapabilities
        # reads from anyway. Test-HasMailboxEvidence has no SkuData of its own to pass.
        $SkuData
    )
    if ([string]::IsNullOrWhiteSpace($Sku)) { return $false }

    # Zero-width strip mirrors Test-SkuKnown / Test-CpcEnterpriseSku above, and guards BOTH
    # legs below -- Get-PlanCapabilities does a raw ContainsKey, so a polluted spelling would
    # miss its capability profile and fall through to the token evidence that profile exists
    # to OVERRIDE, manufacturing a mailbox for a calendar-only SKU.
    $clean = $Sku -replace '[\u200B\uFEFF]', ''

    $caps = Get-PlanCapabilities $clean
    if ($null -ne $caps -and $caps.ContainsKey('ExchangeTier')) {
        $tier = "$($caps['ExchangeTier'])".Trim()
        if ($tier) { return ($tier -notin @('CalendarOnly', 'None')) }
    }

    if ($clean.StartsWith('EXCHANGE', [System.StringComparison]::OrdinalIgnoreCase)) { return $true }

    $catalogue = if ($null -ne $SkuData) { $SkuData } else { $script:SkuData }
    if ($null -ne $catalogue -and $catalogue.ContainsKey('SuiteIncludes') -and
        $null -ne $catalogue.SuiteIncludes -and $catalogue.SuiteIncludes.ContainsKey($clean)) {
        foreach ($inc in $catalogue.SuiteIncludes[$clean]) {
            # An archive plan is not a mailbox (AN ARCHIVE PLAN IS NOT A MAILBOX, above).
            if ($inc -eq 'EXCHANGE_ARCHIVE') { continue }
            if ($inc -and $inc.StartsWith('EXCHANGE', [System.StringComparison]::OrdinalIgnoreCase)) { return $true }
        }
    }
    return $false
}

function Get-SkuMailboxGrant {
    <#
    .SYNOPSIS
        Three-state answer to "does holding this SKU give the account a MAILBOX": 'Yes',
        'No', or 'Unknown'.
    .DESCRIPTION
        The three-state twin of Test-SkuGrantsMailbox, in Test-SkuGrantsPowerBiPro's idiom,
        for the one consumer that needs the third state: 125-GuestReview, which prices a
        replacement Exchange Online plan for the mailbox the licences it proposes to hand
        back were supplying. There the boolean is not enough, because the leg LOWERS a booked
        figure -- so a determined "no mailbox" must drop it while an UNDETERMINED answer must
        keep it. Test-SkuGrantsMailbox's $false conflates the two: 566 of the 668 spellings the
        catalogue names or prices read 'Unknown' here -- no ExchangeTier, no suiteIncludes row of
        their own, no EXCHANGE partnumber prefix and not a standalone Windows spelling (565 of
        the 667 it names; the one spelling in the wider basis is priced but unnamed. 584 lack a
        tier and a row; the 18 of those that still resolve are the 13 EXCHANGE-prefixed
        partnumbers, which read 'Yes', and the 5 Windows spellings, which read 'No') -- and real
        mailbox-bearing products sit among them (Office 365 E2/E4,
        Microsoft 365 E3 Unattended, the two standalone Teams SKUs that each bundle an
        Exchange Online Kiosk mailbox, and every GOV/GCC/DoD/EDU/HUB suite spelling).
        Reading those as a determined negative raised a saving on an ABSENCE of evidence.

        THE RULES, in resolution order:
          'Yes'     -- Test-SkuGrantsMailbox says so: a capability profile whose ExchangeTier
                       is neither 'None' nor 'CalendarOnly', a partnumber that is itself an
                       Exchange plan, or an EXCHANGE* mailbox-plan token in its own
                       suiteIncludes row (the archive token is not one).
                       REUSED, never re-implemented -- one authority for the positive.
          'No'      -- a DETERMINED negative, and only these three:
                       * the capability profile's ExchangeTier is 'None' or 'CalendarOnly'
                         (Apps-only SKUs and Microsoft 365 F1 respectively -- BF-047a);
                       * a suiteIncludes row EXISTS for the held spelling and carries no
                         EXCHANGE* mailbox-plan token -- the bundle is enumerated and holds no
                         mail plan (the frontline compliance add-ons carry the archive alone);
                       * the spelling is a standalone per-user Windows licence
                         (Get-WindowsStandaloneSkus, this repo's single source of truth for
                         those five spellings). An OS subscription carries no mail plan, and
                         this leg is what makes the Windows shapes DETERMINED without a
                         catalogue edit.
          'Unknown' -- everything else: a named-but-rowless suite, an add-on with no
                       ExchangeTier, a spelling the catalogue has never seen.

        FAIL DIRECTION, said plainly because it reads backwards: the consumer's leg lowers a
        saving, so 'Unknown' KEEPS it, and unknown is never what raises a figure (the repo
        rule). A caller that wants the opposite posture -- "is there a mailbox to protect or
        warn about" -- wants Test-SkuGrantsMailbox, whose default is mailbox-ASSUMED for
        exactly that reason.

        SERVICE-PLAN STATE IS NOT READ. This answers what a SKU grants, from the catalogue
        alone -- UserDisabledPlansMap never reaches it. A suite whose only Exchange plan has
        been disabled for a user therefore still reads 'Yes' and keeps the consumer's
        replacement leg alive, which UNDERSTATES that seat's saving. That is the same
        direction the boolean twin and master already take, and the same direction 'Unknown'
        takes above, so it is a known conservatism rather than a gap this function closes.

        No alias hop on the row leg, matching Test-SkuGrantsMailbox: a spelling that reaches
        it has no capability profile even after Get-PlanCapabilities' own hop, and
        Build-UserContext expands EffectiveSkuSet from the HELD spelling's own entry, so a
        canonical fallback would credit tokens the account was never given. A variant whose
        canonical carries mail while it has no row of its own therefore reads 'Unknown', which
        keeps the leg -- the safe direction.
    .OUTPUTS
        System.String -- 'Yes', 'No' or 'Unknown'.
    #>
    param(
        # NOT Mandatory, empty/null allowed: the Resolve-SkuCanonicalBase /
        # Test-SkuGrantsMailbox contract. Callers pipe raw SkuList entries in and
        # ScenarioEngine SWALLOWS a throw inside an Evaluate block, so one blank entry must
        # not silently delete a whole user's assessment.
        [AllowEmptyString()] [AllowNull()] [string]$Sku,
        # Optional: falls back to the module-scope catalogue, as the boolean twin does. The capability leg (Get-PlanCapabilities) always reads the module-scope catalogue; -SkuData governs the bundle-row leg only, exactly as in the twin.
        $SkuData
    )
    if ([string]::IsNullOrWhiteSpace($Sku)) { return 'Unknown' }

    # Zero-width strip mirrors Test-SkuKnown / Test-SkuGrantsMailbox / Test-SkuGrantsPowerBiPro:
    # a polluted spelling would miss both its capability profile and its own row, and read
    # 'Unknown' by accident rather than by evidence.
    $clean = ($Sku -replace '[\u200B\uFEFF]', '').Trim()

    if (Test-SkuGrantsMailbox -Sku $clean -SkuData $SkuData) { return 'Yes' }

    $caps = Get-PlanCapabilities $clean
    if ($null -ne $caps -and $caps.ContainsKey('ExchangeTier')) {
        $tier = "$($caps['ExchangeTier'])".Trim()
        if ($tier -in @('CalendarOnly', 'None')) { return 'No' }
    }

    $catalogue = if ($null -ne $SkuData) { $SkuData } else { $script:SkuData }
    if ($null -ne $catalogue -and $catalogue.ContainsKey('SuiteIncludes') -and
        $null -ne $catalogue.SuiteIncludes -and $catalogue.SuiteIncludes.ContainsKey($clean)) { return 'No' }

    if ($clean -in (Get-WindowsStandaloneSkus)) { return 'No' }

    return 'Unknown'
}

function Test-SkuInCatalogue {
    <#
    .SYNOPSIS
        Does M365SkuData.json know this partnumber at all? $true when it carries a
        skuFriendlyNames entry for the spelling.
    .DESCRIPTION
        Written for Get-MailboxReplacementPlan (2026-09-07, review round 3) so its edition
        prefix legs are bounded to spellings this audit knows: it is the catalogue that states
        the plan in the product name ("Exchange Online (Plan 1) for GCC"), so a spelling with
        no catalogue entry carries no such statement and must not be placed by its prefix.
        FAILS CLOSED to $false wherever there is nothing to read: a blank spelling, and a
        catalogue that is absent or carries no name map (after the documented fallback to
        the module-scope one), all read "not known", which sends the caller to its cautious
        cell rather than its cheap one.
        Zero-width characters are stripped, matching every other SKU read in this module.
    .PARAMETER Sku
        The partnumber, in the spelling actually held.
    .PARAMETER SkuData
        Optional catalogue; the module-scope one otherwise.
    #>
    param(
        [AllowNull()] [AllowEmptyString()] [string]$Sku,
        $SkuData
    )
    if ([string]::IsNullOrWhiteSpace($Sku)) { return $false }
    $cleanSku = ($Sku -replace '[\u200B\uFEFF]', '').Trim()
    $cat = if ($null -ne $SkuData) { $SkuData } else { $script:SkuData }
    if ($null -eq $cat) { return $false }
    if (-not ($cat -is [System.Collections.IDictionary]) -or -not $cat.Contains('FriendlyNames')) { return $false }
    $names = $cat['FriendlyNames']
    if ($null -eq $names -or -not ($names -is [System.Collections.IDictionary])) { return $false }
    return [bool]$names.Contains($cleanSku)
}

function Get-MailboxSizeReading {
    <#
    .SYNOPSIS
        The audit's determination about a mailbox's SIZE: the figure, and whether it is a
        usable measured one. Returns @{ Mb; Absent; Unmeasured; Malformed }.
    .DESCRIPTION
        Extracted from Get-MailboxReplacementPlan (2026-09-07, review round 3) so that the
        plan table and 125-GuestReview read ONE definition instead of two. 125 needs it
        because an unmeasured size is a reason to keep a replacement plan priced, and that
        decision is taken before any plan is chosen -- re-deriving the test there would be a
        second copy of a rule this repo has already been bitten by twice.

        THE THREE STATES, and why they are not two:
          * NOT COLLECTED -- the figure is absent AND MissingDataSources carries
            MailboxUsage, i.e. the mailbox-usage report has no row for this account. RC2.
          * COLLECTED BUT UNUSABLE -- a value WAS reported and cannot be used: it will not
            parse, or it is negative (the repo's own numeric reader deliberately preserves a
            leading minus sign, so a malformed report row can produce one). Telling a reader
            this was never collected would be false, so it is its own determination.
          * MEASURED -- anything else, INCLUDING an absent figure with no MailboxUsage
            marker, which is a measured absence (nothing in the mailbox) and reads as 0 MB.
        Unmeasured is true for the first two and is the flag a caller should read for "is
        this a usable measured figure"; Malformed distinguishes the second so a card can say
        which of the two it met. Mb is 0 whenever Unmeasured is true, so no fit bar can be
        compared against a figure this function has already rejected.
    .PARAMETER Ctx
        The [UserContext] (untyped -- Helpers.psm1 carries no using-module for Classes.psm1);
        only MailboxSizeMB and MissingDataSources are read, each property-guarded, so an
        absent property is the same as an absent value and this never throws.
    .OUTPUTS
        Hashtable: Mb ([decimal]), Absent, Unmeasured, Malformed ([bool]).
    #>
    param([Parameter(Mandatory)] $Ctx)
    $rd = {
        param([string]$Name)
        $pr = $Ctx.PSObject.Properties[$Name]
        if ($null -ne $pr) { return $pr.Value }
        return $null
    }
    $raw = & $rd 'MailboxSizeMB'
    $absent = [string]::IsNullOrWhiteSpace([string]$raw)
    $miss = @(& $rd 'MissingDataSources' | Where-Object { $_ })
    $unmeasured = ($absent -and ($miss -contains 'MailboxUsage'))
    $malformed = $false
    [decimal]$mb = 0
    if (-not $absent) {
        try { $mb = [decimal]$raw } catch { $unmeasured = $true; $malformed = $true }
        if ($mb -lt 0) { $unmeasured = $true; $malformed = $true }
    }
    # Mb is normalised to 0 on every rejected reading, so a caller that reads Mb without
    # checking Unmeasured still cannot compare a negative figure against a fit bar.
    if ($unmeasured) { $mb = 0 }
    return @{ Mb = $mb; Absent = $absent; Unmeasured = $unmeasured; Malformed = $malformed }
}

function Get-ArchiveSizeReading {
    <#
    .SYNOPSIS
        Returns the trusted nullable archive-size reading as
        @{ Mb; Measured; Unmeasured; Absent; Malformed }.
    .DESCRIPTION
        ArchiveSizeMB is a per-mailbox retained reading. A valid value remains usable even
        when a stage-wide collection flag is false because another mailbox may have failed
        during the same collection stage. Zero is a real measurement. Null, blank, a missing
        property, malformed text, and negative values are never converted into a measured
        zero. This helper deliberately does not infer archive enablement or licensing rights.
    .PARAMETER Ctx
        Any object that may carry ArchiveSizeMB. The property read is guarded.
    #>
    param([Parameter(Mandatory)] $Ctx)

    $property = $Ctx.PSObject.Properties['ArchiveSizeMB']
    $raw = if ($null -ne $property) { $property.Value } else { $null }
    $absent = ($null -eq $raw -or [string]::IsNullOrWhiteSpace([string]$raw))
    $malformed = $false
    [decimal]$mb = 0

    if (-not $absent) {
        try { $mb = [decimal]$raw }
        catch { $malformed = $true }
        if (-not $malformed -and $mb -lt 0) { $malformed = $true }
    }

    $measured = (-not $absent -and -not $malformed)
    if (-not $measured) { $mb = 0 }
    return @{
        Mb         = $mb
        Measured   = $measured
        Unmeasured = (-not $measured)
        Absent     = $absent
        Malformed  = $malformed
    }
}

function Get-LoaArchiveProvisioning {
    <#
    .SYNOPSIS
        Whether an archive is provisioned for this account, and whether the run could tell:
        @{ Provisioned; Unresolved; Reading }.
    .DESCRIPTION
        Audit finding 11. The one answer for 080 and 081, whose Frontline targets include no archive.
          Provisioned -- any one source says so: the Graph archive flag, the Exchange archive status, a cross-premises
                         or auto-expanding archive, or a measured size. A measured 0 MB is an archive that exists.
          Unresolved  -- the size is malformed, or it is absent and the run stamped ArchiveSize as missing, so not
                         every source agreed that there is no archive. It can be true beside Provisioned.
          Both false  -- the run established that there is no archive.
        Reading is Get-ArchiveSizeReading's. An absent size is never read as auto-expansion (owner, 2026-12-15).
        This says nothing about archive rights: Get-RetainedArchiveEntitlement answers those.
    #>
    param([Parameter(Mandatory)] $Ctx)
    $reading = Get-ArchiveSizeReading -Ctx $Ctx
    return @{
        Provisioned = [bool]((Test-LoaArchiveInUse -Ctx $Ctx) -or $reading.Measured)
        Unresolved  = [bool]($reading.Malformed -or ($reading.Unmeasured -and @($Ctx.MissingDataSources) -contains 'ArchiveSize'))
        Reading     = $reading
    }
}

function Test-ActivityReportRowAbsent {
    <#
    .SYNOPSIS
        Does a usage report that WAS downloaded hold no row for this account? $true when the
        account has no row in that report, $false when it has one.
    .DESCRIPTION
        UserContext reads each per-user usage report into one row and writes every counter from it
        with "if ($row) { .. } else { 0 }", so an account the report has no row for carries
        counters of 0 that the counters alone cannot tell from a row that reads 0. Get-Intensity
        puts a total of 0 in 'Low', and a card that prints "(0 emails)" or "Low SharePoint
        activity (0 files)" presents that zero as a count. The same stage stamps
        '<Source>Activity' into MissingDataSources on exactly that condition (EmailActivity,
        TeamsActivity, OneDriveActivity, SharePointActivity).

        This is the ONE reading of that difference, so a card can word the three states it meets
        -- a positive count, a zero from a row (the account has a row and it reads 0) and an absent
        row -- instead of printing the first form for the other two. It reports whether the row
        exists and nothing about what its absence means: the repo reads that case two ways (a
        user absent from a report that DID load is a measured zero; UserContext stamps the
        marker above), so a card that calls this states the fact -- the report holds no row --
        and claims neither reading. It also says nothing about whether the report was downloaded
        at all: that is the tenant-level 'ActivityData' token, which the scenarios that call this
        declare in DependsOn.

        BOTH signals are read, the row and the marker, because a hand-built fixture may set one
        and not the other (Get-MailboxFlowRecencyNote reads both for the same question): a row
        that is $null, or a marker that is present, is an absent row. With nothing to read there
        is no row to find, so a $null context is an absent row.
    .PARAMETER Ctx
        The [UserContext] (untyped -- Helpers.psm1 carries no using-module for Classes.psm1);
        only the row property and MissingDataSources are read, each property-guarded, so a
        property the object does not have is the same as an absent row and this never throws.
    .PARAMETER Source
        Email, Teams, OneDrive or SharePoint: the report whose row is asked about.
    #>
    param(
        [AllowNull()] $Ctx,
        [Parameter(Mandatory)] [ValidateSet('Email', 'Teams', 'OneDrive', 'SharePoint')] [string]$Source
    )
    if ($null -eq $Ctx) { return $true }
    $rowProperty = $Ctx.PSObject.Properties[$Source]
    if ($null -eq $rowProperty -or $null -eq $rowProperty.Value) { return $true }
    $missingProperty = $Ctx.PSObject.Properties['MissingDataSources']
    $missing = @()
    if ($null -ne $missingProperty -and $null -ne $missingProperty.Value) { $missing = @($missingProperty.Value) }
    return ($missing -contains "${Source}Activity")
}

function Get-LoaSharePointCountReading {
    <#
    .SYNOPSIS
        What one account's SharePoint report row says about use: Used, Measured, RowAbsent,
        ColumnAbsent or ValueUnread.
    .DESCRIPTION
        Audit finding 30. UserContext sums the SharePoint report's four activity counts with
        ConvertTo-NumericField. That sum reads a missing row, a missing column and a blank cell
        as 0, strips every other non-digit ('1.0' reads 10), reads a number above 2147483647 as
        0 and keeps a minus sign, so a negative cell can cancel a positive one. A decision that
        rests on "no SharePoint use" asks here.

        RowAbsent     no row for the account (Test-ActivityReportRowAbsent). Says nothing about
                      why: a sparse report, an unjoined identity and an empty report look alike.
        Used          at least one of the four cells reads above 0, as a whole number or through
                      the sum's own reader, whatever the other cells hold.
        ValueUnread   no such cell, and at least one count that is present is blank or does not
                      read as a nonnegative whole number. Wins over a missing column.
        ColumnAbsent  every count that is present is 0, and at least one of the four columns is
                      not in the report.
        Measured      all four counts are there and are 0.

        It reads the four cells only; a failed download is the tenant-level 'ActivityData' token.
    .PARAMETER Ctx
        The [UserContext] (untyped -- Helpers.psm1 carries no using-module for Classes.psm1).
        The row may be an object or a dictionary; a $null context is an absent row.
    #>
    param([AllowNull()] $Ctx)
    if (Test-ActivityReportRowAbsent -Ctx $Ctx -Source SharePoint) { return 'RowAbsent' }
    $row = $Ctx.SharePoint
    $columnAbsent = $false
    $valueUnread = $false
    foreach ($column in 'Viewed Or Edited File Count', 'Shared Internally File Count', 'Shared Externally File Count', 'Visited Page Count') {
        if ($row -is [System.Collections.IDictionary]) {
            if (-not $row.Contains($column)) { $columnAbsent = $true; continue }
            $cell = $row[$column]
        } else {
            $property = $row.PSObject.Properties[$column]
            if ($null -eq $property) { $columnAbsent = $true; continue }
            $cell = $property.Value
        }
        $count = ConvertTo-LoaWholeNumber $cell
        # Either reader above 0 is use: the sum's reader takes '1.0' as 10, so a negative cell could cancel it there.
        if (($null -ne $count -and $count -gt 0) -or (ConvertTo-NumericField $cell) -gt 0) { return 'Used' }
        if ($null -eq $count) { $valueUnread = $true }
    }
    if ($valueUnread) { return 'ValueUnread' }
    if ($columnAbsent) { return 'ColumnAbsent' }
    return 'Measured'
}

function Get-LoaMailCountReading {
    <#
    .SYNOPSIS
        What one account's email report row says about sends, receives and reads, and whether it shows measured zeros.
    .DESCRIPTION
        Audit finding 29. UserContext's counters read a missing row, a missing column and a blank cell as 0, so a decision
        that rests on "nobody uses this mailbox" asks here.

        Send, Receive and Read are each @{ State; Value }:
          Measured      Value is the count ([long], 0 or more).
          RowAbsent     no row for the account (Test-ActivityReportRowAbsent); Value is $null, as for the next two.
          ColumnAbsent  the row has no such column.
          ValueUnread   the cell is blank or not a nonnegative whole number (ConvertTo-LoaWholeNumber).
        InteractionClear is $true only where sends and reads are both a measured 0: received mail is delivered to a mailbox,
        not done in it. AllZero also needs a measured 0 for receives.

        A send is not attributed: the report does not say whether a person, an application or a forward sent the message.
    .PARAMETER Ctx
        The [UserContext] (untyped -- Helpers.psm1 carries no using-module for Classes.psm1). The row may be an object or a
        dictionary; a $null context is an absent row.
    #>
    param([AllowNull()] $Ctx)
    $reading = @{}
    foreach ($name in 'Send', 'Receive', 'Read') { $reading[$name] = Get-LoaEmailReportCell -Ctx $Ctx -Column "$name Count" }
    # $null -eq 0 is $false, so an unread count is never a zero here.
    $reading['InteractionClear'] = $reading.Send.Value -eq 0 -and $reading.Read.Value -eq 0
    $reading['AllZero'] = $reading.InteractionClear -and $reading.Receive.Value -eq 0
    return $reading
}

function Get-LoaEmailReportCell {
    <#
    .SYNOPSIS
        One count cell of an account's email report row as @{ State; Value }, read from the raw cell (audit findings 29 and 28).
    .DESCRIPTION
        State is Measured (Value is the count, [long], 0 or more), RowAbsent (no row for the account), ColumnAbsent (the row has
        no such column) or ValueUnread (the cell is blank or not a nonnegative whole number, ConvertTo-LoaWholeNumber). Value is
        $null in every state but Measured. The raw cell is read, never the context's processed counter: that one reads a missing
        row, a missing column and a blank cell as 0.
    #>
    param([AllowNull()] $Ctx, [Parameter(Mandatory)] [string]$Column)
    if (Test-ActivityReportRowAbsent -Ctx $Ctx -Source Email) { return @{ State = 'RowAbsent'; Value = $null } }
    $row = $Ctx.Email
    if ($row -is [System.Collections.IDictionary]) {
        $present = $row.Contains($Column)
        $cell = $row[$Column]
    } else {
        $property = $row.PSObject.Properties[$Column]
        $present = $null -ne $property
        $cell = if ($present) { $property.Value } else { $null }
    }
    $value = ConvertTo-LoaWholeNumber $cell
    $state = if (-not $present) { 'ColumnAbsent' } elseif ($null -eq $value) { 'ValueUnread' } else { 'Measured' }
    return @{ State = $state; Value = $value }
}

function Get-LoaCalendarUseReading {
    <#
    .SYNOPSIS
        What one account's email report row says about calendar use: meetings created and meetings interacted with (audit finding 28).
    .DESCRIPTION
        The Graph email report row carries 'Meeting Created Count' and 'Meeting Interacted Count' beside send, receive and read.
        UserContext keeps none of the two, so a person who lives in a calendar and sends and reads no mail read as "no Exchange
        activity". A decision that rests on that asks here. The same meeting may sit in both counts, so they are never added.

        Created and Interacted are each @{ State; Value } as Get-LoaEmailReportCell reads them. State names the account:
          Used          either count reads above 0, whatever the other cell holds. The only state that changes a card that
                        books nothing when the calendar is quiet (030, 040, 050, 135).
          ValueUnread   no count above 0, and a present column holds a blank or invalid cell. Wins over a missing column.
          RowAbsent     no row for the account (Test-ActivityReportRowAbsent): there is nothing to read.
          ColumnAbsent  no count above 0, every cell present reads 0, and a column is not in the report.
          Measured      both counts are there and read 0.
        Used is a positive; no other state is evidence of use.
    .PARAMETER Ctx
        The [UserContext] (untyped, as Get-LoaMailCountReading). The row may be an object or a dictionary; $null is an absent row.
    #>
    param([AllowNull()] $Ctx)
    $created = Get-LoaEmailReportCell -Ctx $Ctx -Column 'Meeting Created Count'
    $interacted = Get-LoaEmailReportCell -Ctx $Ctx -Column 'Meeting Interacted Count'
    $cells = @($created, $interacted)
    # $null -gt 0 is $false, so an unread count is never a positive.
    $state = if (@($cells | Where-Object { $_.Value -gt 0 }).Count -gt 0) { 'Used' }
             elseif (@($cells | Where-Object { $_.State -eq 'ValueUnread' }).Count -gt 0) { 'ValueUnread' }
             elseif ($created.State -eq 'RowAbsent') { 'RowAbsent' }
             elseif (@($cells | Where-Object { $_.State -eq 'ColumnAbsent' }).Count -gt 0) { 'ColumnAbsent' }
             else { 'Measured' }
    return @{ Created = $created; Interacted = $interacted; State = $state; Used = ($state -eq 'Used') }
}

function Get-LoaCalendarUsePhrase {
    <#
    .SYNOPSIS
        The calendar counts a card names, from a Get-LoaCalendarUseReading: "9 meetings created and 35 meeting interactions".
    .DESCRIPTION
        Names each count that was measured (a measured 0 included) and leaves out one that was not read: an unavailable count has no
        label and no zero. Empty when neither was measured. The wording says what the report recorded, not who did it.
    #>
    param([Parameter(Mandatory)] $Reading)
    $parts = @(
        if ($Reading.Created.State -eq 'Measured') { Get-LoaCountPhrase -Count $Reading.Created.Value -Singular 'meeting created' -Plural 'meetings created' }
        if ($Reading.Interacted.State -eq 'Measured') { Get-LoaCountPhrase -Count $Reading.Interacted.Value -Singular 'meeting interaction' -Plural 'meeting interactions' }
    )
    return ($parts -join ' and ')
}

function Get-LoaCalendarConversionAdvice {
    <#
    .SYNOPSIS
        The sentence a shared-mailbox conversion card adds when the report shows calendar use (audit finding 28, stage 2).
    .DESCRIPTION
        A shared mailbox keeps its calendar, so calendar use does not stop the conversion; the report does not say who used it, so
        the card names the counts (Get-LoaCalendarUsePhrase: an unread count has no label and no zero) and asks for the delegates to be
        confirmed first: "The mailbox recorded 2 meetings created during the report period, so confirm that delegates use this calendar
        before converting the mailbox." One sentence: a card has room for seven bullets. Empty unless the reading is Used (one measured positive), so a card with a measured zero, a
        blank, an invalid cell or a missing column is byte for byte what it was. No padding: the caller splices it.
    #>
    param([Parameter(Mandatory)] $Reading)
    if (-not $Reading.Used) { return '' }
    return "The mailbox recorded $(Get-LoaCalendarUsePhrase -Reading $Reading) during the report period, so confirm that delegates use this calendar before converting the mailbox."
}

function Test-SkuIsArchiveAddOn {
    <#
    .SYNOPSIS
        Returns $true when the licence adds Exchange Online Archiving to a mailbox another
        licence provides: the archiving add-on itself, or a licence whose own catalogue row
        carries the archive plan and no Exchange mailbox plan.
    .DESCRIPTION
        2026-10-03. Microsoft 365 F5 Compliance (SPE_F5_COMP), F5 Security + Compliance
        (SPE_F5_SECCOMP) and Security and Compliance for Firstline Workers
        (M365_SECURITY_COMPLIANCE_FOR_FLW) carry EXCHANGE_S_ARCHIVE_ADDON -- the plan the
        Exchange Online Archiving for Exchange Online add-on carries -- and no mailbox plan
        (Microsoft Learn, "Product names and service plan identifiers for licensing", read
        2026-10-03); their rows carry EXCHANGE_ARCHIVE and no other Exchange token. Held beside a
        mailbox, each keeps the archive the add-on keeps, so the readers asking "which retained
        licence keeps the archive" (Get-RetainedArchiveEntitlement, 205-ExchangeKiosk) ask here
        instead of naming the add-on's part number.

        The row leg reads the HELD spelling's own row with no canonical hop, as the entitlement
        reader does: a spelling with no row makes no statement about its plans. A row carrying
        any other Exchange token -- a mailbox plan, Kiosk included -- belongs to a mailbox
        licence, and an EXCHANGE* part number is a mailbox plan or the Exchange Server archive
        (EXCHANGEENTERPRISE's row is the archive alone; EXCHANGEARCHIVE archives an on-premises
        mailbox), so neither is an add-on here. FAILS CLOSED to $false on a blank spelling and
        on an absent catalogue -- except the add-on's own part number, which needs no row.
    #>
    param(
        [AllowNull()][AllowEmptyString()][string]$Sku,
        $SkuData
    )
    if ([string]::IsNullOrWhiteSpace($Sku)) { return $false }
    $clean = ($Sku -replace '[\u200B\uFEFF]', '').Trim()
    if ($clean -ieq 'EXCHANGEARCHIVE_ADDON') { return $true }
    if ($clean.StartsWith('EXCHANGE', [System.StringComparison]::OrdinalIgnoreCase)) { return $false }
    $catalogue = if ($null -ne $SkuData) { $SkuData } else { $script:SkuData }
    if (-not ($catalogue -is [System.Collections.IDictionary]) -or -not $catalogue.Contains('SuiteIncludes')) { return $false }
    $rows = $catalogue['SuiteIncludes']
    if (-not ($rows -is [System.Collections.IDictionary]) -or -not $rows.Contains($clean)) { return $false }
    $carriesArchive = $false
    foreach ($token in @($rows[$clean])) {
        $plan = "$token".Trim()
        if ($plan -ieq 'EXCHANGE_ARCHIVE') { $carriesArchive = $true; continue }
        if ($plan.StartsWith('EXCHANGE', [System.StringComparison]::OrdinalIgnoreCase)) { return $false }
    }
    return $carriesArchive
}

function Get-RetainedArchiveEntitlement {
    <#
    .SYNOPSIS
        Describes archive capacity proven by explicitly retained, enabled licenses.
    .DESCRIPTION
        The caller owns the removal decision and supplies only SKUs proven to survive it.
        This reader never treats a prior claim as retention. It requires the tenant's
        disabled-plan map to be present, checks every required Exchange service plan, and
        returns Unknown when catalogue or enablement evidence is incomplete. Pricing is not
        consulted. Expanded means a Plan 2 provider with its archive plan enabled, a Plan 1
        provider whose same catalogue row carries an enabled expanded-archive component, or
        an enabled Plan 1 provider combined with a modern Exchange Online Archiving provider:
        the add-on, or a licence whose own row carries the archive plan and no mailbox plan
        (Test-SkuIsArchiveAddOn -- the three frontline compliance add-ons, 2026-10-03, which
        carry the add-on's own archive plan).
        HasPlan1, HasPlan2, HasModernEoa, and HasExpandedArchive are independently proved
        component facts. They remain usable when a different retained SKU leaves aggregate
        State Unknown; unknown evidence never manufactures a component or erases a proved one.
    #>
    param(
        [Parameter(Mandatory)] $Ctx,
        [Parameter(Mandatory)] $Tenant,
        [AllowNull()] [AllowEmptyCollection()] [string[]]$RetainedSkus,
        $SkuData
    )

    $result = {
        param([string]$State, [bool]$Verified, [string[]]$Providers, [string]$Evidence,
              [bool]$HasPlan1 = $false, [bool]$HasPlan2 = $false, [bool]$HasModernEoa = $false,
              [bool]$HasExpandedArchive = $false)
        return @{
            State          = $State
            Verified       = $Verified
            NativeLimitMB  = if ($State -in @('Native50','Expanded')) { [decimal]51200 } else { $null }
            InitialLimitMB = if ($State -eq 'Expanded') { [decimal]102400 } else { $null }
            ProviderSkus   = [string[]]@($Providers)
            Evidence       = $Evidence
            HasPlan1       = $HasPlan1
            HasPlan2       = $HasPlan2
            HasModernEoa   = $HasModernEoa
            # Separate from HasPlan2: a Plan 1 suite can carry its own enabled expanded
            # archive component without supplying a Plan 2 primary mailbox (for example SPB).
            HasExpandedArchive = $HasExpandedArchive
        }
    }

    $disabledMap = if ($Tenant -is [System.Collections.IDictionary] -and $Tenant.Contains('UserDisabledPlansMap')) {
        $Tenant['UserDisabledPlansMap']
    } elseif ($Tenant.PSObject.Properties['UserDisabledPlansMap']) {
        $Tenant.UserDisabledPlansMap
    } else { $null }
    if (-not ($disabledMap -is [System.Collections.IDictionary])) {
        return (& $result 'Unknown' $false @() 'Disabled-plan provenance is unavailable.')
    }
    $upn = if ($Ctx -is [System.Collections.IDictionary] -and $Ctx.Contains('UPN')) {
        "$($Ctx['UPN'])".Trim()
    } elseif ($Ctx.PSObject.Properties['UPN']) { "$($Ctx.UPN)".Trim() } else { '' }
    $disabled = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    if ($upn -and $disabledMap.Contains($upn)) {
        foreach ($plan in @($disabledMap[$upn])) {
            if (-not [string]::IsNullOrWhiteSpace([string]$plan)) { [void]$disabled.Add("$plan".Trim()) }
        }
    }

    $catalogue = if ($null -ne $SkuData) { $SkuData }
                 elseif ($Tenant -is [System.Collections.IDictionary] -and $Tenant.Contains('SkuData')) { $Tenant['SkuData'] }
                 elseif ($Tenant.PSObject.Properties['SkuData']) { $Tenant.SkuData }
                 else { $script:SkuData }
    if ($null -eq $catalogue -or -not ($catalogue -is [System.Collections.IDictionary]) -or
        -not $catalogue.Contains('SuiteIncludes')) {
        return (& $result 'Unknown' $false @() 'SKU entitlement catalogue evidence is unavailable.')
    }
    $rows = $catalogue['SuiteIncludes']
    if (-not ($rows -is [System.Collections.IDictionary])) {
        return (& $result 'Unknown' $false @() 'SKU entitlement catalogue evidence is unavailable.')
    }

    $plan1Providers = [System.Collections.Generic.List[string]]::new()
    $plan2Providers = [System.Collections.Generic.List[string]]::new()
    $expandedPlan2Providers = [System.Collections.Generic.List[string]]::new()
    $eoaProviders = [System.Collections.Generic.List[string]]::new()
    $expandedPlan1Providers = [System.Collections.Generic.List[string]]::new()
    $unresolved = $false
    foreach ($sku in @($RetainedSkus)) {
        if ([string]::IsNullOrWhiteSpace([string]$sku)) { continue }
        $clean = (($sku -replace '[\u200B\uFEFF]', '').Trim())
        $row = if ($rows.Contains($clean)) { [string[]]@($rows[$clean]) } else { [string[]]@() }
        $rowSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($token in $row) { if ($token) { [void]$rowSet.Add("$token".Trim()) } }

        $isPlan1 = ($clean -ieq 'EXCHANGESTANDARD') -or $rowSet.Contains('EXCHANGESTANDARD') -or $rowSet.Contains('EXCHANGE_S_STANDARD')
        $isPlan2 = ($clean -ieq 'EXCHANGEENTERPRISE') -or $rowSet.Contains('EXCHANGEENTERPRISE') -or $rowSet.Contains('EXCHANGE_S_ENTERPRISE')
        # The archiving add-on, or a licence whose row carries its archive plan and no mailbox
        # plan (Test-SkuIsArchiveAddOn). A row with a mailbox plan takes one of the two legs above.
        $isModernEoa = Test-SkuIsArchiveAddOn -Sku $clean -SkuData $catalogue
        $mailboxPlan = if ($isPlan2) { 'EXCHANGEENTERPRISE' } elseif ($isPlan1) { 'EXCHANGESTANDARD' } else { $null }
        $mailboxEnabled = $mailboxPlan -and -not $disabled.Contains($mailboxPlan) -and -not $disabled.Contains($clean)

        if ($isPlan2) {
            if ($mailboxEnabled) {
                [void]$plan2Providers.Add($clean)
                if ($rowSet.Contains('EXCHANGE_ARCHIVE') -and -not $disabled.Contains('EXCHANGE_ARCHIVE')) {
                    [void]$expandedPlan2Providers.Add($clean)
                } else {
                    # Keep the enabled Plan 2 primary as independent proof. Its missing or
                    # disabled archive component still prevents a complete archive entitlement.
                    $unresolved = $true
                }
            } else {
                $unresolved = $true
            }
        } elseif ($isPlan1) {
            if ($mailboxEnabled) {
                [void]$plan1Providers.Add($clean)
                # Some suites expose a Plan 1 primary mailbox and a separate expanded
                # archive service plan in the same retained SKU. That archive proof must
                # not be represented as Plan 2 primary-mailbox proof.
                if ($rowSet.Contains('EXCHANGE_ARCHIVE') -and -not $disabled.Contains('EXCHANGE_ARCHIVE')) {
                    [void]$expandedPlan1Providers.Add($clean)
                }
            } else { $unresolved = $true }
        } elseif ($isModernEoa) {
            # A frontline compliance add-on's OWN archive plan can be switched off while another
            # held licence keeps the archive live, which the per-user set shows as on; so it is read
            # per licence too (Test-LicenseArchivePlanOff). The archiving add-on keeps the per-user
            # reading it always had: reading it per licence would move 080's and 120's figures, a
            # change of its own.
            $ownArchiveOff = ($clean -ine 'EXCHANGEARCHIVE_ADDON') -and (Test-LicenseArchivePlanOff -Ctx $Ctx -Tenant $Tenant -Sku $clean)
            if (-not $disabled.Contains('EXCHANGE_ARCHIVE') -and -not $disabled.Contains($clean) -and -not $ownArchiveOff) {
                [void]$eoaProviders.Add($clean)
            } else { $unresolved = $true }
        } else {
            # A non-Exchange SKU the catalogue holds DATA about is positive evidence that this
            # retained item is unrelated; it cannot erase archive components proved by other
            # rows. The evidence is a price row or a capability profile (Test-SkuUnderstood) --
            # a display name alone is not: the name list is extended in bulk from Microsoft's
            # list and says nothing about what a licence provides, so a named-only SKU stays
            # unresolved here like an unnamed one.
            # The legacy Exchange Server archive SKU is also a known non-provider: it cannot
            # prove modern online archive rights, but its known meaning is not uncertainty.
            # Unknown spellings and other unresolved Exchange products remain conservative.
            $knownUnrelated = ($clean -ieq 'EXCHANGEARCHIVE') -or
                              ((Test-SkuUnderstood -Sku $clean -SkuData $catalogue) -and
                               $clean -notmatch '(?i)^EXCHANGE' -and $rowSet.Count -eq 0)
            if (-not $knownUnrelated) { $unresolved = $true }
        }
    }

    if ($unresolved) {
        $providers = [System.Collections.Generic.List[string]]::new()
        foreach ($provider in @($plan1Providers) + @($plan2Providers) + @($eoaProviders)) {
            if (-not $providers.Contains($provider)) { [void]$providers.Add($provider) }
        }
        $hasExpanded = ($expandedPlan2Providers.Count -gt 0 -or $expandedPlan1Providers.Count -gt 0 -or
                        ($plan1Providers.Count -gt 0 -and $eoaProviders.Count -gt 0))
        return (& $result 'Unknown' $false ([string[]]$providers) 'Retained archive entitlement could not be fully verified from enabled service-plan evidence.' `
                    ($plan1Providers.Count -gt 0) ($plan2Providers.Count -gt 0) ($eoaProviders.Count -gt 0) $hasExpanded)
    }
    if ($expandedPlan2Providers.Count -gt 0) {
        return (& $result 'Expanded' $true @($expandedPlan2Providers[0]) 'An enabled retained Plan 2 provider includes its archive service plan.' $false $true $false $true)
    }
    if ($expandedPlan1Providers.Count -gt 0) {
        return (& $result 'Expanded' $true @($expandedPlan1Providers[0]) 'An enabled retained Plan 1 provider includes its expanded archive service plan.' $true $false $false $true)
    }
    if ($plan1Providers.Count -gt 0 -and $eoaProviders.Count -gt 0) {
        return (& $result 'Expanded' $true @($plan1Providers[0], $eoaProviders[0]) 'Enabled retained Plan 1 and Exchange Online Archiving providers supply expanded archive rights.' $true $false $true $true)
    }
    if ($plan1Providers.Count -gt 0) {
        return (& $result 'Native50' $true @($plan1Providers[0]) 'An enabled retained Plan 1 provider supplies native 50 GB archive rights.' $true $false ($eoaProviders.Count -gt 0))
    }
    return (& $result 'None' $true @($eoaProviders) 'No retained license supplies mailbox archive rights.' $false $false ($eoaProviders.Count -gt 0))
}

function Get-SwitchedOffArchiveLicenses {
    <#
    .SYNOPSIS
        The held licenses that carry Exchange Online Archiving but have it switched off for this
        user, in SkuList order; empty when the archive is not switched off.
    .DESCRIPTION
        SkuInventory.psm1 (Get-LoaUserDisabledPlanSet) adds the EXCHANGE_ARCHIVE token to a
        user's disabled-plans set only while NO held license still provides the archive live, so
        the token there means every held license that carries the archive has it switched off --
        held and paid for, not missing. Those are the licenses returned: each held SKU whose own
        catalogue row carries EXCHANGE_ARCHIVE (the held spelling's row, as UserContext.psm1
        expands it) and the Exchange Online Archiving add-on, which has no row. The Exchange
        Server archive (EXCHANGEARCHIVE) is never named: it archives an on-premises mailbox.
        A caller uses it to say "switch it back on" where it would otherwise say "buy" or
        "upgrade", and to keep a held license it would otherwise read as not supplying the
        archive. FAILS CLOSED to empty -- no map, no entry for the user, no token, no catalogue --
        which leaves every caller on the wording and figures it had before. Returns the names
        unrolled (nothing at all when empty), so a caller wraps the call in @(...).
    #>
    param(
        [Parameter(Mandatory)] $Ctx,
        [Parameter(Mandatory)] $Tenant,
        $SkuData
    )
    $disabledMap = if ($Tenant -is [System.Collections.IDictionary] -and $Tenant.Contains('UserDisabledPlansMap')) {
        $Tenant['UserDisabledPlansMap']
    } elseif ($Tenant.PSObject.Properties['UserDisabledPlansMap']) {
        $Tenant.UserDisabledPlansMap
    } else { $null }
    if (-not ($disabledMap -is [System.Collections.IDictionary])) { return }
    $upn = if ($Ctx -is [System.Collections.IDictionary] -and $Ctx.Contains('UPN')) {
        "$($Ctx['UPN'])".Trim()
    } elseif ($Ctx.PSObject.Properties['UPN']) { "$($Ctx.UPN)".Trim() } else { '' }
    if (-not $upn -or -not $disabledMap.Contains($upn)) { return }
    $archiveOff = @(@($disabledMap[$upn]) | Where-Object { "$_".Trim() -eq 'EXCHANGE_ARCHIVE' }).Count -gt 0
    if (-not $archiveOff) { return }

    $catalogue = if ($null -ne $SkuData) { $SkuData }
                 elseif ($Tenant -is [System.Collections.IDictionary] -and $Tenant.Contains('SkuData')) { $Tenant['SkuData'] }
                 elseif ($Tenant.PSObject.Properties['SkuData']) { $Tenant.SkuData }
                 else { $script:SkuData }
    if ($null -eq $catalogue -or -not ($catalogue -is [System.Collections.IDictionary]) -or -not $catalogue.Contains('SuiteIncludes')) { return }
    $rows = $catalogue['SuiteIncludes']
    if (-not ($rows -is [System.Collections.IDictionary])) { return }

    $skus = if ($Ctx -is [System.Collections.IDictionary] -and $Ctx.Contains('SkuList')) { @($Ctx['SkuList']) }
            elseif ($Ctx.PSObject.Properties['SkuList']) { @($Ctx.SkuList) } else { @() }
    $found = [System.Collections.Generic.List[string]]::new()
    foreach ($sku in $skus) {
        if ([string]::IsNullOrWhiteSpace([string]$sku)) { continue }
        $clean = (("$sku" -replace '[\u200B\uFEFF]', '').Trim())
        $carries = ($clean -eq 'EXCHANGEARCHIVE_ADDON') -or ($rows.Contains($clean) -and @($rows[$clean]) -contains 'EXCHANGE_ARCHIVE')
        if ($carries -and -not $found.Contains($clean)) { $found.Add($clean) }
    }
    return [string[]]$found.ToArray()
}

function Test-LicenseArchivePlanOff {
    <#
    .SYNOPSIS
        $true when the per-licence switched-off map says this held licence has its OWN Exchange
        Online Archiving plan switched off for this user; $false otherwise.
    .DESCRIPTION
        2026-10-03. The per-user set (UserDisabledPlansMap) carries the EXCHANGE_ARCHIVE token only
        while NO held licence still provides the archive live, so a licence whose own archive plan
        is off beside another live copy reads as on there. SkuInventory's UserLicenseOffTokensMap
        (PR #326: UPN -> part number -> that licence's own switched-off plan names and tokens) says
        which licence it is; this reads it for EXCHANGE_ARCHIVE or the plan name
        EXCHANGE_S_ARCHIVE_ADDON. Answers $true only on that positive evidence: no map, or no entry
        for the user or for the licence, returns $false and leaves the caller on its per-user
        reading (the inventory builds both maps from the same assignments).
    #>
    param(
        [Parameter(Mandatory)] $Ctx,
        [Parameter(Mandatory)] $Tenant,
        [AllowNull()][AllowEmptyString()][string]$Sku
    )
    if ([string]::IsNullOrWhiteSpace($Sku)) { return $false }
    $map = if ($Tenant -is [System.Collections.IDictionary] -and $Tenant.Contains('UserLicenseOffTokensMap')) {
        $Tenant['UserLicenseOffTokensMap']
    } elseif ($Tenant.PSObject.Properties['UserLicenseOffTokensMap']) {
        $Tenant.UserLicenseOffTokensMap
    } else { $null }
    if (-not ($map -is [System.Collections.IDictionary])) { return $false }
    $upn = if ($Ctx -is [System.Collections.IDictionary] -and $Ctx.Contains('UPN')) {
        "$($Ctx['UPN'])".Trim()
    } elseif ($Ctx.PSObject.Properties['UPN']) { "$($Ctx.UPN)".Trim() } else { '' }
    if (-not $upn -or -not $map.Contains($upn)) { return $false }
    $byLicence = $map[$upn]
    $part = $Sku.Trim()
    if (-not ($byLicence -is [System.Collections.IDictionary]) -or -not $byLicence.Contains($part)) { return $false }
    foreach ($spelling in @($byLicence[$part])) {
        if ("$spelling".Trim() -in @('EXCHANGE_ARCHIVE', 'EXCHANGE_S_ARCHIVE_ADDON')) { return $true }
    }
    return $false
}

function Get-SwitchedOffArchiveClause {
    # The one wording every card uses for Get-SwitchedOffArchiveLicenses' result: "The held
    # <license> has its archive plan switched off for this account" -- no closing period, so a
    # caller can continue the sentence -- or the plural for two or more. Empty for none. Names
    # come from the catalogue, never typed.
    param([AllowNull()][AllowEmptyCollection()][string[]]$Skus)
    $names = @(@($Skus) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { Resolve-SkuFriendlyName $_ })
    if ($names.Count -eq 0) { return '' }
    if ($names.Count -eq 1) { return "The held $($names[0]) has its archive plan switched off for this account" }
    $list = ($names[0..($names.Count - 2)] -join ', ') + ' and ' + $names[-1]
    return "The held $list have their archive plans switched off for this account"
}

function Test-SkuProvidesExchangeKiosk {
    <#
    .SYNOPSIS
        Returns $true when holding this licence gives the account an Exchange Online Kiosk mailbox:
        the Exchange Online Kiosk licence itself, or a mailbox licence whose own catalogue row
        carries the Kiosk plan.
    .DESCRIPTION
        2026-11-01 (owner decision of 2026-10-03). 205-ExchangeKiosk proposed buying Exchange Online
        Kiosk for a standalone Exchange Online (Plan 1) mailbox on a seat whose other licence already
        includes it -- Microsoft 365 F3 (SPE_F1), Office 365 F3 (DESKLESSPACK) and their EEA (no Teams)
        editions, whose rows carry EXCHANGEDESKLESS, or a standalone Kiosk licence -- and booked the
        Plan 1 to Kiosk difference where removing the Plan 1 saves its whole price. This is the
        predicate it asks instead of naming part numbers.

        THE ANSWER RAISES A FIGURE (21.24 a year becomes 42.00), so it is a determined yes or nothing.
        A holder is a provider when (a) the part number IS EXCHANGEDESKLESS, or (b) the HELD spelling's
        own suiteIncludes row carries EXCHANGEDESKLESS (no hop to a canonical spelling, as
        Test-SkuIsArchiveAddOn and Build-UserContext read it) AND Get-SkuMailboxGrant answers its
        determined 'Yes'. The three-state reader is asked, never the boolean Test-SkuGrantsMailbox:
        its 'Yes' is the one determined positive, 'No' (Microsoft 365 F1's 'CalendarOnly' profile,
        which overrides a Kiosk token should a row ever gain one) and 'Unknown' stay apart, and the
        boolean's documented default leans toward ASSUMING a mailbox -- the safe direction for the hold
        hedges that read it and the wrong one for a predicate that raises a saving. On today's
        catalogue the two readers agree and exactly five spellings answer yes; asking the three-state
        reader keeps this predicate on the determined answer should they ever part. Anything but a
        determined yes leaves the seat on the purchase-Kiosk path, which understates and never
        overstates.

        Any other EXCHANGE* part number is another plan (Plan 1, Plan 2, an archive, POP) and never
        answers yes, whatever a row says. A spelling with no row of its own answers no -- the standalone
        Teams licence the catalogue names without a row makes no statement about its plans here.
        FAILS CLOSED to $false on a blank spelling, on an absent catalogue and on one without a
        SuiteIncludes table, except the Kiosk licence's own part number, which needs no row. Whether
        the plan is switched off for a user is a separate question (Get-SwitchedOffKioskLicenses): a
        switched-off plan is still held and paid for.
    .PARAMETER Sku
        The part number, in the spelling actually held.
    .PARAMETER SkuData
        Optional catalogue; the module-scope one otherwise.
    #>
    param(
        [AllowNull()][AllowEmptyString()][string]$Sku,
        $SkuData
    )
    if ([string]::IsNullOrWhiteSpace($Sku)) { return $false }
    $clean = (($Sku -replace '[\u200B\uFEFF]', '').Trim())
    if ($clean -ieq 'EXCHANGEDESKLESS') { return $true }
    if ($clean.StartsWith('EXCHANGE', [System.StringComparison]::OrdinalIgnoreCase)) { return $false }
    $catalogue = if ($null -ne $SkuData) { $SkuData } else { $script:SkuData }
    if (-not ($catalogue -is [System.Collections.IDictionary]) -or -not $catalogue.Contains('SuiteIncludes')) { return $false }
    $rows = $catalogue['SuiteIncludes']
    if (-not ($rows -is [System.Collections.IDictionary]) -or -not $rows.Contains($clean)) { return $false }
    $carriesKiosk = @(@($rows[$clean]) | Where-Object { "$_".Trim() -ieq 'EXCHANGEDESKLESS' }).Count -gt 0
    if (-not $carriesKiosk) { return $false }
    return ((Get-SkuMailboxGrant -Sku $clean -SkuData $catalogue) -eq 'Yes')
}

function Get-SwitchedOffKioskLicenses {
    <#
    .SYNOPSIS
        The held licences that provide Exchange Online Kiosk and have the Kiosk plan switched off for this
        user, and WHICH source of the inventory said so -- as ONE object, @{ Licenses; Evidence }.
    .DESCRIPTION
        2026-11-01. Microsoft does not let Exchange Online Kiosk (EXCHANGE_S_DESKLESS) and Exchange Online
        (Plan 1) (EXCHANGE_S_STANDARD) be assigned to one user at the same time (Microsoft Learn, "Product
        names and service plan identifiers for licensing", "Service plans that cannot be assigned at the same
        time", read 2026-11-01), so a Microsoft 365 F3 holder given a standalone Plan 1 normally has F3's
        Kiosk plan switched off. 205-ExchangeKiosk reads this to say that plan goes back on in the same change
        that removes the Plan 1 -- but only where the evidence supports saying so, which is why the answer is
        one object with two fields and not a list of names.

        Licenses  the part numbers, in SkuList order, as a [string[]] that is empty and never $null.
        Evidence  which source answered:
          'PerLicence'  SkuInventory's UserLicenseOffTokensMap (PR #326: UPN -> part number -> that
                        licence's own switched-off plan names and tokens) is a table and names a licence that
                        carries the Kiosk plan (its row, or the part number itself) with it off. It is
                        AUTHORITATIVE: it says which licence, and a Kiosk licence whose own plan is live
                        beside a switched-off F3 is not named.
          'PerUser'     that map is NOT a table (an inventory from before PR #326, or a hand-built tenant), the
                        per-user set (UserDisabledPlansMap) is, and its entry for the user carries the Kiosk
                        token or Microsoft's plan name. The set cannot say which licence: SkuInventory's
                        Get-LoaUserDisabledPlanSet runs its "still provided live by another held licence" check
                        only for the tokens of $script:LoaExplicitPlanAliases (the archive and Power BI Pro),
                        so the Kiosk token joins the set on ANY held licence's disabled plan, and with an F3
                        off beside a live standalone Kiosk the set carries it for both. Every held provider is
                        named, and the evidence says the names over-read.
          'None'        a table answered and nothing is off: no licence carries the plan with it off, or the
                        per-user entry holds no Kiosk spelling. The MAP's presence decides, not the user's
                        entry -- the inventory builds both maps from the same assignments, so a user with no
                        entry in a present map has nothing off, and the per-user set is NOT consulted.
          'Unknown'     neither map is a table, or the user cannot be identified: nothing establishes either
                        state.

        EVIDENCE DECIDES WORDING ONLY. The figure a card books follows the entitlement (the Kiosk is held and
        paid for either way); a card says the plan IS switched off only on 'PerLicence' evidence naming the
        provider it chose, and asks the reader to verify it on 'PerUser' and 'Unknown'.

        Null-safe on every input (ScenarioEngine swallows a throw inside an Evaluate block, which would drop
        the user's whole assessment): a null context or tenant, a context with no UPN or SkuList, a map that is
        no table. Read from a table or an object, as Get-LoaUserLicenseOffEntry reads them.
    .OUTPUTS
        System.Management.Automation.PSCustomObject -- one object; read .Licenses (wrap it in @(...) to count)
        and .Evidence.
    .PARAMETER SkuData
        Optional catalogue; the tenant's, then the module-scope one otherwise.
    #>
    param(
        [Parameter(Mandatory)][AllowNull()] $Ctx,
        [Parameter(Mandatory)][AllowNull()] $Tenant,
        $SkuData
    )
    $licenses = [string[]]@()
    $evidence = 'Unknown'
    if ($null -ne $Ctx -and $null -ne $Tenant) {
        $upn = if ($Ctx -is [System.Collections.IDictionary] -and $Ctx.Contains('UPN')) {
            "$($Ctx['UPN'])".Trim()
        } elseif ($Ctx.PSObject.Properties['UPN']) { "$($Ctx.UPN)".Trim() } else { '' }
        $byLicenceMap = if ($Tenant -is [System.Collections.IDictionary] -and $Tenant.Contains('UserLicenseOffTokensMap')) {
            $Tenant['UserLicenseOffTokensMap']
        } elseif ($Tenant.PSObject.Properties['UserLicenseOffTokensMap']) {
            $Tenant.UserLicenseOffTokensMap
        } else { $null }
        $perUserMap = if ($Tenant -is [System.Collections.IDictionary] -and $Tenant.Contains('UserDisabledPlansMap')) {
            $Tenant['UserDisabledPlansMap']
        } elseif ($Tenant.PSObject.Properties['UserDisabledPlansMap']) {
            $Tenant.UserDisabledPlansMap
        } else { $null }
        if (-not $upn) {
            # A user who cannot be identified cannot be looked up in either map.
        } elseif ($byLicenceMap -is [System.Collections.IDictionary]) {
            $named = @(Get-LicensesWithPlanSwitchedOff -Ctx $Ctx -Tenant $Tenant -Token 'EXCHANGEDESKLESS' -SkuData $SkuData)
            $licenses = [string[]]$named
            $evidence = if ($named.Count -gt 0) { 'PerLicence' } else { 'None' }
        } elseif ($perUserMap -is [System.Collections.IDictionary]) {
            $entry = if ($perUserMap.Contains($upn)) { $perUserMap[$upn] } else { $null }
            $kioskOff = $null -ne $entry -and
                @(@($entry) | Where-Object { "$_".Trim() -in @('EXCHANGEDESKLESS', 'EXCHANGE_S_DESKLESS') }).Count -gt 0
            $evidence = 'None'
            if ($kioskOff) {
                $catalogue = if ($null -ne $SkuData) { $SkuData }
                             elseif ($Tenant -is [System.Collections.IDictionary] -and $Tenant.Contains('SkuData')) { $Tenant['SkuData'] }
                             elseif ($Tenant.PSObject.Properties['SkuData']) { $Tenant.SkuData }
                             else { $script:SkuData }
                $skus = if ($Ctx -is [System.Collections.IDictionary] -and $Ctx.Contains('SkuList')) { @($Ctx['SkuList']) }
                        elseif ($Ctx.PSObject.Properties['SkuList']) { @($Ctx.SkuList) } else { @() }
                $found = [System.Collections.Generic.List[string]]::new()
                foreach ($sku in $skus) {
                    if ([string]::IsNullOrWhiteSpace([string]$sku)) { continue }
                    $clean = (("$sku" -replace '[\u200B\uFEFF]', '').Trim())
                    if ((Test-SkuProvidesExchangeKiosk -Sku $clean -SkuData $catalogue) -and -not $found.Contains($clean)) { $found.Add($clean) }
                }
                $licenses = [string[]]$found.ToArray()
                $evidence = 'PerUser'
            }
        }
    }
    return [pscustomobject]@{ Licenses = $licenses; Evidence = $evidence }
}

function Get-KioskKeepingSwapTarget {
    <#
    .SYNOPSIS
        The no-Teams edition a booked Teams-unbundling swap (090, TEAMS_UNBUNDLING) moves a held licence to, when that
        edition still provides an Exchange Online Kiosk mailbox and no other booked card claims the licence; $null
        otherwise.
    .DESCRIPTION
        2026-11-02 (owner decision D-K3 of PR #392). 205-ExchangeKiosk drops a Kiosk provider that an earlier booked card
        claims (Get-PriorClaimedSkus names the SKU, not the card), and a booked 090 swap of Microsoft 365 F3 for
        Microsoft 365 F3 EEA (no Teams) is such a claim -- although the replacement carries the same Kiosk mailbox, so the
        Kiosk never leaves the seat and the whole Plan 1 still goes. 090 stamps the replacement it proposes as
        Metadata.SwapTargetSku (ONE string, beside its FlaggedSkus, on every arm where its map names a target); this is
        the one reader of that stamp.

        THE ANSWER KEEPS A PROVIDER AND RAISES A FIGURE (21.24 a year becomes 42.00), so it is given only when EVERY
        booked card naming the licence is a TEAMS_UNBUNDLING card whose SwapTargetSku Test-SkuProvidesExchangeKiosk
        answers yes for (the determined mailbox grant on the replacement's own row), and every such card names the same
        replacement. FAILS CLOSED to $null -- the licence stays claimed, today's behaviour -- on a null or empty prior
        map, a blank licence, a rec without Metadata, without FlaggedSkus naming the licence, without the key, with a
        null, blank or non-string value, a replacement that is not a provider (Microsoft 365 E3 (no Teams) has a mailbox
        without the Kiosk plan; Microsoft 365 F1 EEA (no Teams) has no mailbox; a spelling with no catalogue row has an
        Unknown grant), the stamp on any other tag, two swaps naming different replacements, and a second booked card of
        any tag naming the licence. A card that books nothing is no claim (Savings -gt 0 is the claim test, as in
        Get-PriorClaimedSkus) and is skipped, so a zero 090 beside a booked DUPLICATE still answers $null for the
        DUPLICATE. A rec is read by the tag it is filed under; the licence is matched case-insensitively, as FlaggedSkus
        are read everywhere. Null-safe inside Evaluate: nothing here throws on a shape it does not recognise.
    .PARAMETER PriorResults
        The scenario engine's prior results (tag -> recommendations); $null reads as nothing claimed.
    .PARAMETER Sku
        The held licence 205 would read as the Kiosk provider, in the spelling held.
    .PARAMETER SkuData
        Optional catalogue for the provider test; the module-scope one otherwise.
    .OUTPUTS
        System.String -- the replacement's part number, or $null.
    #>
    param(
        [AllowNull()] $PriorResults,
        [AllowNull()][AllowEmptyString()][string]$Sku,
        $SkuData
    )
    if ([string]::IsNullOrWhiteSpace($Sku) -or -not $PriorResults) { return $null }
    $target = $null
    foreach ($tag in @($PriorResults.Keys)) {
        foreach ($rec in @($PriorResults[$tag])) {
            if ($null -eq $rec) { continue }
            if (-not ($rec.Savings -gt 0)) { continue }
            $meta = $rec.PSObject.Properties['Metadata']
            if (-not ($meta -and ($meta.Value -is [System.Collections.IDictionary]) -and $meta.Value.ContainsKey('FlaggedSkus'))) { continue }
            if (-not (([string[]]@($meta.Value['FlaggedSkus'] | Where-Object { $null -ne $_ })) -contains $Sku)) { continue }
            # From here the card claims the licence. Only a Teams-unbundling swap to a Kiosk-providing edition keeps it.
            if ([string]$tag -ine 'TEAMS_UNBUNDLING') { return $null }
            if (-not $meta.Value.ContainsKey('SwapTargetSku')) { return $null }
            $swap = $meta.Value['SwapTargetSku']
            if (-not ($swap -is [string]) -or [string]::IsNullOrWhiteSpace($swap)) { return $null }
            if (-not (Test-SkuProvidesExchangeKiosk -Sku $swap -SkuData $SkuData)) { return $null }
            if ($null -ne $target -and $target -ine $swap) { return $null }
            $target = [string]$swap
        }
    }
    return $target
}

function Get-LicensesWithPlanSwitchedOff {
    <#
    .SYNOPSIS
        The held licences that carry -Token (on their own catalogue row, or as their part number)
        but have it switched off for this user, in SkuList order; empty when none is, or when
        the inventory cannot say which licence has a plan off.
    .DESCRIPTION
        2026-10-03, beside the per-licence EffectiveSkuSet. Office 365 E3 or Microsoft 365 E3/E5
        with its Exchange Online (Plan 2) plan switched off no longer reads as holding a mailbox
        plan, a hold or an archive; a card that would otherwise advise buying or upgrading to
        that capability names the held licence and the plan to switch back on instead (PR #323's
        Get-SwitchedOffArchiveLicenses does the same for the archive). Read from the user's
        UserLicenseOffTokensMap entry, so carried tokens count (a suite's archive is off with its
        Exchange plan); FAILS CLOSED to empty without an entry, which leaves every caller on the
        wording it had. Returns the part numbers unrolled, so a caller wraps the call in @(...).
    #>
    param(
        [Parameter(Mandatory)] $Ctx,
        [Parameter(Mandatory)] $Tenant,
        [AllowNull()][AllowEmptyString()][string]$Token,
        $SkuData
    )
    if ([string]::IsNullOrWhiteSpace($Token)) { return }
    $entry = Get-LoaUserLicenseOffEntry -Ctx $Ctx -Tenant $Tenant
    if ($null -eq $entry) { return }
    $catalogue = if ($null -ne $SkuData) { $SkuData }
                 elseif ($Tenant -is [System.Collections.IDictionary] -and $Tenant.Contains('SkuData')) { $Tenant['SkuData'] }
                 elseif ($Tenant.PSObject.Properties['SkuData']) { $Tenant.SkuData }
                 else { $script:SkuData }
    $rows = $null
    if ($catalogue -is [System.Collections.IDictionary] -and $catalogue.Contains('SuiteIncludes')) { $rows = $catalogue['SuiteIncludes'] }
    $skus = if ($Ctx -is [System.Collections.IDictionary] -and $Ctx.Contains('SkuList')) { @($Ctx['SkuList']) }
            elseif ($Ctx.PSObject.Properties['SkuList']) { @($Ctx.SkuList) } else { @() }
    $found = [System.Collections.Generic.List[string]]::new()
    foreach ($sku in $skus) {
        if ([string]::IsNullOrWhiteSpace([string]$sku)) { continue }
        $clean = (("$sku" -replace '[\u200B\uFEFF]', '').Trim())
        $carries = ($clean -eq $Token) -or ($null -ne $rows -and $rows.Contains($clean) -and @($rows[$clean]) -contains $Token)
        if (-not $carries -or -not $entry.Contains($clean)) { continue }
        if (@($entry[$clean]) -contains $Token -and -not $found.Contains($clean)) { $found.Add($clean) }
    }
    return [string[]]$found.ToArray()
}

function Get-SwitchedOffPlanClause {
    # Get-SwitchedOffArchiveClause's twin for a named plan: "The held <licence> has its <plan> plan
    # switched off for this account" -- no closing period, so a caller can continue the sentence --
    # or the plural for two or more. The plan's name is Resolve-LoaPlanTokenName's (Exchange
    # Online (Plan 2) for EXCHANGEENTERPRISE), licence names the catalogue's. Empty for none.
    param([AllowNull()][AllowEmptyCollection()][string[]]$Skus, [string]$Token)
    $names = @(@($Skus) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { Resolve-SkuFriendlyName $_ })
    if ($names.Count -eq 0) { return '' }
    $plan = Resolve-LoaPlanTokenName $Token
    if ($names.Count -eq 1) {
        # A standalone named like its plan (Exchange Online (Plan 2)) would read the name twice.
        if ($names[0] -eq $plan) { return "The held $plan has its plan switched off for this account" }
        return "The held $($names[0]) has its $plan plan switched off for this account"
    }
    $list = ($names[0..($names.Count - 2)] -join ', ') + ' and ' + $names[-1]
    return "The held $list have their $plan plans switched off for this account"
}

function Get-LoaCarriedRowTokens {
    # Row tokens a licence carries only THROUGH another of its plans, each mapped to the token of
    # the plan that carries it (2026-10-02). Office 365 E3, Microsoft 365 E3/E5 and the education
    # A3/A5 rows list Exchange Online (Plan 1) coverage and the archive beside Plan 2, but those
    # licences have one Exchange plan, EXCHANGE_S_ENTERPRISE, which maps to EXCHANGEENTERPRISE
    # alone; SharePoint (Plan 1) coverage rides on SHAREPOINTENTERPRISE the same way. Switching the
    # carrying plan off switches the carried token off ON THAT LICENCE -- unless the licence has a
    # plan of its own for it (Business Premium's archive plan, for one). SkuInventory.psm1's
    # per-licence map applies it, and 070 reads it to name the plan to switch back on. A new table
    # on every call, so no caller can change another's.
    return @{
        'EXCHANGESTANDARD'   = 'EXCHANGEENTERPRISE'
        'EXCHANGE_ARCHIVE'   = 'EXCHANGEENTERPRISE'
        'SHAREPOINTSTANDARD' = 'SHAREPOINTENTERPRISE'
    }
}

function Get-LoaEffectiveSkuSet {
    <#
    .SYNOPSIS
        A user's live entitlements: every held part number, plus each held licence's catalogue
        row minus what is switched off ON THAT LICENCE.
    .DESCRIPTION
        2026-10-03. Build-UserContext's EffectiveSkuSet, and the seat sweep's, so the two cannot
        drift. The set is a UNION over the held licences; a row is read from the HELD spelling's
        own suiteIncludes entry (a rowless spelling contributes its part number alone).

        -LicenseOffTokens is the user's UserLicenseOffTokensMap entry (SkuInventory.psm1, PR #326:
        part number -> that licence's switched-off plan names and tokens, plus the row tokens it
        carries only through one of them -- Get-LoaCarriedRowTokens). Given it, a row loses only
        what its OWN licence has off. That is the fix: Office 365 E3, Microsoft 365 E3/E5 and A3/A5
        list Exchange Online (Plan 1) coverage and the archive beside Plan 2 but carry both
        through their one Exchange plan, so with that plan off the flat reading below kept
        EXCHANGESTANDARD and EXCHANGE_ARCHIVE in the set; and a plan off on one licence no longer
        hides another licence's live copy of the same capability.

        Without it (no map in the inventory, or no entry for this user), -DisabledPlans -- the
        flat UserDisabledPlansMap entry, which cannot say which licence has a plan off -- takes a
        token out of EVERY held row, as before. The two maps are built from the same assignments,
        so a user with a plan off has both; the fallback serves an inventory from before the map
        and hand-built fixtures. Never fails: a null list or catalogue yields the part numbers
        alone, or an empty set.
    .OUTPUTS
        System.Collections.Generic.HashSet[string], case-insensitive.
    #>
    param(
        [AllowNull()][AllowEmptyCollection()][string[]]$SkuList,
        [AllowNull()]$SuiteIncludes,
        [AllowNull()]$DisabledPlans,
        [AllowNull()]$LicenseOffTokens
    )
    $set = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $perLicence = $LicenseOffTokens -is [System.Collections.IDictionary]
    # Filled by foreach: the IEnumerable constructor throws on a null collection.
    $flatOff = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    if (-not $perLicence -and $null -ne $DisabledPlans) { foreach ($p in $DisabledPlans) { if ($p) { [void]$flatOff.Add([string]$p) } } }
    $rows = if ($SuiteIncludes -is [System.Collections.IDictionary]) { $SuiteIncludes } else { $null }
    foreach ($sku in @($SkuList)) {
        if ([string]::IsNullOrWhiteSpace($sku)) { continue }
        [void]$set.Add($sku)
        if ($null -eq $rows -or -not $rows.Contains($sku)) { continue }
        $off = $flatOff
        if ($perLicence) {
            $off = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            if ($LicenseOffTokens.Contains($sku)) { foreach ($p in @($LicenseOffTokens[$sku])) { if ($p) { [void]$off.Add([string]$p) } } }
        }
        foreach ($inc in @($rows[$sku])) {
            if ($inc -and -not $off.Contains([string]$inc)) { [void]$set.Add([string]$inc) }
        }
    }
    # Unary comma: an empty HashSet returned bare reaches the caller as $null.
    return , $set
}

function Get-LoaUserLicenseOffEntry {
    # The user's UserLicenseOffTokensMap entry (SkuInventory.psm1: part number -> that licence's own
    # switched-off plans), or $null when there is none -- no map, an inventory from before it, or a
    # user with nothing switched off. A caller then keeps its flat reading, which with nothing off
    # is the same answer. 2026-10-03.
    param(
        [Parameter(Mandatory)] $Ctx,
        [Parameter(Mandatory)] $Tenant
    )
    $map = if ($Tenant -is [System.Collections.IDictionary] -and $Tenant.Contains('UserLicenseOffTokensMap')) {
        $Tenant['UserLicenseOffTokensMap']
    } elseif ($Tenant.PSObject.Properties['UserLicenseOffTokensMap']) {
        $Tenant.UserLicenseOffTokensMap
    } else { $null }
    if (-not ($map -is [System.Collections.IDictionary])) { return $null }
    $upn = if ($Ctx -is [System.Collections.IDictionary] -and $Ctx.Contains('UPN')) {
        "$($Ctx['UPN'])".Trim()
    } elseif ($Ctx.PSObject.Properties['UPN']) { "$($Ctx.UPN)".Trim() } else { '' }
    if (-not $upn -or -not $map.Contains($upn)) { return $null }
    $entry = $map[$upn]
    if (-not ($entry -is [System.Collections.IDictionary])) { return $null }
    # Unary comma: the dictionary must reach the caller as one object.
    return , $entry
}

function Get-LoaLicenseEffectiveSet {
    <#
    .SYNOPSIS
        What ONE held licence contributes to the user's EffectiveSkuSet: its part number plus its
        own catalogue row minus what is switched off on it. $null when the inventory cannot say
        which licence has a plan off for this user.
    .DESCRIPTION
        2026-10-03, beside Get-LoaEffectiveSkuSet. EffectiveSkuSet is a union over the held
        licences, so it answers "does the user have X live", never "does THIS licence give X":
        with X switched off on one licence and live on another, the union still has X. A reader
        that names one licence -- 010's list of the licences that license an archive -- reads this
        set instead. A downgrade's compliance netting does
        not: it asks what the user loses, which the union answers together with the per-licence
        survivor test (Test-ComplianceTokenSurvives -LicenseOffTokens) -- the live copy on another
        licence survives unless an earlier card claims that licence.

        Built per licence from the user's UserLicenseOffTokensMap entry (SkuInventory.psm1), with
        the row read from the HELD spelling as Get-LoaEffectiveSkuSet reads it (a rowless spelling
        gives its part number alone). Returns $null when there is no entry for the user (no map,
        an inventory from before it, or a user with nothing switched off): the caller then keeps
        the reading it always had, which with nothing off is the same answer, and without the map
        is the flat filter's.
    .OUTPUTS
        System.Collections.Generic.HashSet[string] (case-insensitive), or $null.
    #>
    param(
        [Parameter(Mandatory)] $Ctx,
        [Parameter(Mandatory)] $Tenant,
        [AllowNull()][AllowEmptyString()][string]$Sku,
        $SkuData
    )
    if ([string]::IsNullOrWhiteSpace($Sku)) { return $null }
    $entry = Get-LoaUserLicenseOffEntry -Ctx $Ctx -Tenant $Tenant
    if ($null -eq $entry) { return $null }
    $catalogue = if ($null -ne $SkuData) { $SkuData }
                 elseif ($Tenant -is [System.Collections.IDictionary] -and $Tenant.Contains('SkuData')) { $Tenant['SkuData'] }
                 elseif ($Tenant.PSObject.Properties['SkuData']) { $Tenant.SkuData }
                 else { $script:SkuData }
    $rows = $null
    if ($catalogue -is [System.Collections.IDictionary] -and $catalogue.Contains('SuiteIncludes')) { $rows = $catalogue['SuiteIncludes'] }
    $part = $Sku.Trim()
    $own = @{}
    if ($entry.Contains($part)) { $own[$part] = $entry[$part] }
    # Unary comma: the HashSet must reach the caller as one object.
    return , (Get-LoaEffectiveSkuSet -SkuList @($part) -SuiteIncludes $rows -LicenseOffTokens $own)
}

function Get-LoaPersonalEffectiveSkuSet {
    <#
    .SYNOPSIS
        The account's live entitlements as they stand for the PERSON using it: ctx.EffectiveSkuSet without what only a Teams Rooms licence supplies. A case-insensitive
        HashSet, never $null.
    .DESCRIPTION
        2026-11-21 (owner ruling, rooms follow-up 2). A Teams Rooms licence (Test-SkuIsTeamsRoomsLicense) is a DEVICE licence: its catalogue row (Teams Rooms Pro and Premium:
        Entra ID P1, Intune, Teams Phone and Audio Conferencing; Standard: Intune, Teams Phone and Audio Conferencing among them, and no Entra ID P1) names plans that belong to the room, and Teams Rooms Pro can cover the
        room device. Its presence on an account that is not a room device is not evidence that a PERSON holds those plans. EffectiveSkuSet (Get-LoaEffectiveSkuSet) is the union
        of every held licence's row, Teams Rooms licences included, and takes no account-type input, so it holds AAD_PREMIUM beside Teams Rooms Pro for a person too. A reader that
        asks "does a licence that covers the person supply this token now" (the compliance-gap cards of scenario 110, the Cloud PC prerequisites of 150, 050's Conditional Access
        note) reads THIS set instead, and a reader that asks "does any licence on the account supply it" keeps ctx.EffectiveSkuSet.

        WHAT IT RETURNS. A new set on every call, so no caller can change ctx.EffectiveSkuSet through it.
          * An account that is a room device (ctx.IsRoomOrEquipment): a copy of ctx.EffectiveSkuSet -- the device reading, for which Teams Rooms coverage stays valid.
          * An account holding no Teams Rooms licence: a copy of ctx.EffectiveSkuSet, so every account the ruling is not about reads exactly as before.
          * Any other account holding a Teams Rooms licence (a person, a shared mailbox, a guest: every mailbox kind but a room): Get-LoaEffectiveSkuSet over ctx.SkuList WITHOUT
            the Teams Rooms licences, with the inputs Build-UserContext passes it: the user's flat UserDisabledPlansMap entry and the user's UserLicenseOffTokensMap entry, read from
            the tenant (Get-LoaUserLicenseOffEntry for the second). An account without either map entry gets what Build-UserContext gives it without them: the part numbers and their
            rows, nothing switched off. For an account with no Teams Rooms licence the rebuild would equal ctx.EffectiveSkuSet exactly (Build-UserContext builds the set from the
            same list through the same function); the copy is returned instead so a hand-built context whose set was written apart from its SkuList is not rebuilt out from under it.
        It never throws (it runs inside Evaluate blocks, where a throw is swallowed as a skipped scenario): a null context gives an empty set and a null tenant means no maps and the
        module's own catalogue.
    .OUTPUTS
        System.Collections.Generic.HashSet[string], case-insensitive.
    #>
    param(
        [AllowNull()] $Ctx,
        [AllowNull()] $Tenant
    )
    $result = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    if ($null -eq $Ctx) { return , $result }
    $readCtx = {
        param([string]$Name)
        if ($Ctx -is [System.Collections.IDictionary]) { if ($Ctx.Contains($Name)) { return $Ctx[$Name] } else { return $null } }
        if ($Ctx.PSObject.Properties[$Name]) { return $Ctx.$Name }
        return $null
    }
    foreach ($token in @(& $readCtx 'EffectiveSkuSet')) {
        if (-not [string]::IsNullOrWhiteSpace([string]$token)) { [void]$result.Add([string]$token) }
    }
    # A room device: Teams Rooms coverage is valid for it, so the account's own set is the answer.
    if ((& $readCtx 'IsRoomOrEquipment') -eq $true) { return , $result }
    $held = @(@(& $readCtx 'SkuList') | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) } | ForEach-Object { [string]$_ })
    $withoutRooms = @($held | Where-Object { -not (Test-SkuIsTeamsRoomsLicense -Sku $_) })
    if ($withoutRooms.Count -eq $held.Count) { return , $result }

    # The inputs Build-UserContext hands Get-LoaEffectiveSkuSet, from the tenant (TenantContext carries both maps and the catalogue).
    $catalogue = if ($Tenant -is [System.Collections.IDictionary] -and $Tenant.Contains('SkuData')) { $Tenant['SkuData'] }
                 elseif ($null -ne $Tenant -and $Tenant.PSObject.Properties['SkuData']) { $Tenant.SkuData }
                 else { $script:SkuData }
    $rows = if ($catalogue -is [System.Collections.IDictionary] -and $catalogue.Contains('SuiteIncludes')) { $catalogue['SuiteIncludes'] } else { $null }
    $upn = "$(& $readCtx 'UPN')".Trim()
    $disabledMap = if ($Tenant -is [System.Collections.IDictionary] -and $Tenant.Contains('UserDisabledPlansMap')) { $Tenant['UserDisabledPlansMap'] }
                   elseif ($null -ne $Tenant -and $Tenant.PSObject.Properties['UserDisabledPlansMap']) { $Tenant.UserDisabledPlansMap }
                   else { $null }
    $disabledPlans = if ($disabledMap -is [System.Collections.IDictionary] -and $upn -and $disabledMap.Contains($upn)) { $disabledMap[$upn] } else { $null }
    $licenseOff = if ($null -ne $Tenant) { Get-LoaUserLicenseOffEntry -Ctx $Ctx -Tenant $Tenant } else { $null }
    $personal = Get-LoaEffectiveSkuSet -SkuList ([string[]]$withoutRooms) -SuiteIncludes $rows -DisabledPlans $disabledPlans -LicenseOffTokens $licenseOff
    # Unary comma: the HashSet must reach the caller as one object.
    return , $personal
}

function Resolve-LoaPlanTokenName {
    # The name a card gives a catalogue row token when it names a SERVICE PLAN (2026-10-02, 070's
    # "whose ... plan is switched off"): the catalogue's name where it has one, else Microsoft's
    # service-plan name for the five row tokens the catalogue (a list of products) does not name --
    # Learn, "Product names and service plan identifiers for licensing", read 2026-10-02 (the in-app
    # Power Automate plan of Power Apps Premium, 2026-10-25) -- else the token itself.
    # tests/DuplicatePerLicense.Tests.ps1 fails when a catalogue row gains a token that resolves to
    # neither, so no card can print a bare token.
    param([string]$Token)
    $name = Resolve-SkuFriendlyName $Token
    if ($name -ne $Token) { return $name }
    $servicePlanNames = @{
        'TEAMS1'                 = 'Microsoft Teams'
        'MDE_LITE'               = 'Microsoft Defender for Endpoint Plan 1'
        'ADALLOM_S_STANDALONE'   = 'Microsoft Defender for Cloud Apps'
        'UNIVERSAL_PRINT_01'     = 'Universal Print'
        'Flow_PowerApps_PerUser' = 'Power Automate for Power Apps per User Plan'
    }
    if ($servicePlanNames.ContainsKey($Token)) { return $servicePlanNames[$Token] }
    return $Token
}

function Get-MailboxReplacementPlan {
    <#
    .SYNOPSIS
        The priced Exchange target that replaces the mailbox a license removal would leave
        behind, including archive capacity and enabled retained-provider evidence.
    .DESCRIPTION
        Written for 125-GuestReview (2026-09-07, plan
        docs/superpowers/plans/2026-09-06-125-exchange-leg-and-265-defer.md Part A). That
        card priced Exchange Online Plan 1 for every mailbox a guest's licences supplied --
        whatever the mailbox looked like -- so a Kiosk-tier mailbox handed back with a
        Microsoft 365 F3 was "replaced" at 42.00/yr where Kiosk (20.76) hosts it, and a
        mailbox on litigation hold, with an auto-expanding archive or at 45 GB and above was
        "replaced" by a Plan 1 that cannot host it (the whole route overstated by 40.80 on
        every such seat). The decision table below is EXTRACTED, cell by cell, from the plan
        choices the repo's other cards already make for the same mailbox, so this leg agrees
        with them; every cell names its source.

        The 2026-09-09 archive-capacity extension refines rows 1, 2 and 5. When the primary
        mailbox still fits Plan 1, confirmed hold or auto-expansion compares Plan 2 with Plan
        1 plus Exchange Online Archiving. An active archive uses native Plan 1 only for a
        measured value strictly below 50 GB; exact 50 GB, above, or unmeasured requires the
        same expanded comparison. Authored non-negative zero prices are known. Missing price
        rows make a candidate unpriced, and if no eligible candidate is fully priced the
        conservative Plan 2 target returns PriceKnown=false rather than a fabricated zero.

        INPUTS. T = the replaced tier: the highest ExchangeTier over -Skus (the licences being
        handed back that Get-SkuMailboxGrant answers 'Yes' for -- the CALLER filters),
        resolved capability-first (Get-PlanCapabilities: SPE_F1 / DESKLESSPACK carry Kiosk,
        STANDARDPACK / SPB / O365_BUSINESS_ESSENTIALS Plan1, SPE_E3 / SPE_E5 / ENTERPRISEPACK
        Plan2), then the partnumber itself (EXCHANGEDESKLESS / EXCHANGESTANDARD /
        EXCHANGEENTERPRISE), then an EDITION PREFIX for the dearer two of those
        (EXCHANGEENTERPRISE* -> Plan2, EXCHANGESTANDARD* -> Plan1, covering the _GOV /
        _FACULTY / _ALUMNI / _STUDENT spellings the catalogue names "(Plan 1) for GCC" and
        the like; no Kiosk prefix, since a prefix resolving to the cheapest plan is the
        direction where a guess costs money), then the HELD spelling's own suiteIncludes row
        (an EXCHANGE* plan token; no canonical hop, matching Get-SkuMailboxGrant);
        'Unknown' otherwise -- which for a spelling whose plan the catalogue does not state
        (EXCHANGE_S_ESSENTIALS, EXCHANGEESSENTIALS, EXCHANGETELCO, the archive add-ons) is
        deliberate: row 4b is the safe cell and a display string is not a licensing fact.
        S = MailboxSizeMB, read with the IsNullOrWhiteSpace idiom -- never `-ne ''`, the PR
        #208 trap. H = IsLitigationHold (only ever true from the EXO sweep). A =
        HasArchiveMailbox -or ArchiveStatus -eq 'Active' (130:119 / 205:25's own two-field
        read). AE = AutoExpandingArchive. sizeUnmeasured = S null AND MissingDataSources
        carries 'MailboxUsage' (the RC2 predicate, 265:249-258 / 081:187); S null WITHOUT the
        token is measured-absent (nothing in the mailbox) and reads as 0 MB.

        THE TABLE, checked in this order:
          1  H (or -HoldUnverified)      Plan 2   130:122-123 reroutes Plan 1 to EXCHANGEENTERPRISE
                                                  on a hold; 205:15 excludes Kiosk; Learn EXO
                                                  service description: In-Place / Litigation
                                                  Hold -- Plan 2 Yes, Plan 1 No, Kiosk No.
          2  AE                          Plan 2   130:119-123 ($hasUnboundedArchive hard-blocks
                                                  Plan 1); 120:87; Learn limits: Plan 1
                                                  archive 50 GB, Plan 2 1.5 TB auto-expanding.
          3  S >= 46080 MB (45 GB)       Plan 2   120:82-87 (the 45 GB gate, matched to 170's
                                                  warning band); 130:122 $plan1TooSmall;
                                                  030/040 "Plan 2 only ... the Archiving add-on
                                                  does not raise the 50 GB primary cap";
                                                  "approaches" under 51200 MB, "exceeds" at
                                                  and above (130:199-200).
          4  sizeUnmeasured, in two       Plan 2   RC2: 120:87 never offers Plan 1 on a null
             determinations: NOT                  size; 125's own rule that unknown is never
             COLLECTED (null with the             what raises a saving (a Plan 1 leg on an
             token) and COLLECTED-BUT-            unmeasured mailbox RAISES the figure). A
             UNUSABLE (negative, or a            value the run DID report and cannot use is
             value that will not parse)          not "never collected", so it says so.
          4b NO tier resolved and at     Plan 2   the caller filters on Get-SkuMailboxGrant,
             least one licence this               which answers Yes on token evidence alone;
             scan cannot place                    a set it can place nowhere leaves the
                                                  mailbox capability unverifiable. An EMPTY
                                                  list is not this state -- see row 9.
          5  A (bounded), none of 1-4    Plan 1   130:112-117 "Plan 1 natively supports a
                                                  BOUNDED archive"; 205:25 Kiosk "does not
                                                  include in-place archive"; never Kiosk.
          6  T = Kiosk, no archive,      Kiosk    205:83 (1843 MB = 90% of the 2 GB cap, the
             S < 1843 MB (measured or             Kiosk fit bar); 130:182 (the Kiosk
             measured-absent), EVERY              alternative's three guards). Kiosk is the
             licence placed and EVERY             cheapest answer here, so it is permitted
             mailbox fact collected               only on a fully understood seat.
          7  T = Kiosk, S >= 1843 MB     Plan 1   205:83 (over the Kiosk bar), 120's floor.
          8  T = Plan1 or Plan2          Plan 1   120:87; the pre-2026-09-07 leg.
          9  T = Unknown                 Plan 1   status quo (125:353-366 names the class);
                                                  rows 1-4 still raise it.

        NEVER BELOW THE REPLACED TIER'S FLOOR except through row 6, and never Kiosk on
        anything but a Kiosk-tier mailbox: a Plan 1 / Plan 2 mailbox under 1843 MB is
        205-ExchangeKiosk's question (IMAP use, admin identity, dormancy), which this leg
        cannot answer, and pricing Kiosk there would raise a saving on facts nobody checked.
        Kiosk itself is not contractually restricted to frontline workers (the Product Terms
        eligibility clause names the F suites, not Exchange Online Kiosk -- plan cross-check
        2026-09-07), so row 6 is a MONEY guard, not a licensing one.

        UNMEASURED FAILS TOWARDS THE DEARER PLAN, each input in the direction that does not
        let a saving through: an unmeasured size is row 4, not the inversion arm (a Plan 2
        leg keeps a figure, owner ruling 1 of 2026-08-29); a size that cannot be parsed, and
        a NEGATIVE one, are read as unmeasured; a licence the ladder scan cannot place blocks
        Kiosk and, where it places nothing at all, takes row 4b; an ABSENT mailbox fact
        (defensive only -- see below) blocks Kiosk too; and -HoldUnverified is the caller's
        statement that the hold state
        could not be read for THIS mailbox (Test-ExoDataVerified false with a MailboxType
        still set -- not a production shape, since MailboxType is EXO-sourced, but the safe
        cell if that invariant is ever broken), which takes row 1 with its own sentence.
        ARCHIVE UNKNOWN needs no cell: ArchiveStatus / AutoExpandingArchive are EXO-sourced
        and real whenever the leg exists, and HasArchiveMailbox comes from the mailbox-usage
        report -- when that report failed the size is null with the token too, and row 4
        already prices Plan 2.

        NAMES are 125's customer wording ('Exchange Online Plan 1' -- the catalogue's own
        friendly name is 'Exchange Online (Plan 1)' with parentheses) so the Plan 1 cell
        keeps every unclaimed-seat card byte-identical to what shipped before (the increment
        model's test contract). REASON is one capitalised, period-terminated sentence under
        25 words for rows 1-4 and 6 -- rendered as its own bullet by the dashboards' splitter
        -- and EMPTY for rows 5, 7, 8, 9 (Plan 1 is the plan the card always named and needs
        no explanation), with ONE exception: where the tier WAS Kiosk and an unplaceable
        licence or an absent mailbox fact blocked it, Plan 1 carries its own such sentence,
        because there the dearer plan is a finding rather than the default. Never throws
        inside an Evaluate block: every context read is property-guarded and every SKU is
        zero-width-stripped.
    .PARAMETER Ctx
        The [UserContext] (untyped -- Helpers.psm1 carries no 'using module Classes.psm1';
        only MailboxSizeMB, MissingDataSources, IsLitigationHold, HasArchiveMailbox,
        ArchiveStatus and AutoExpandingArchive are read, each property-guarded; the hold
        sentence's words also read HoldEvidenceState / HoldEvidenceKinds). Mandatory,
        so a null is refused at binding and never reaches the body; an ABSENT property is
        told apart from a collected value for the four mailbox facts, which is what the
        defensive Kiosk guard reads.
    .PARAMETER Skus
        The licences being handed back that grant the mailbox (the caller filters on
        Get-SkuMailboxGrant -eq 'Yes'). Null or empty reads as tier Unknown with nothing
        unplaceable -> row 9; a non-empty set this scan can place nowhere -> row 4b.
    .PARAMETER SkuData
        Optional catalogue for the suiteIncludes leg; the module-scope catalogue otherwise.
    .PARAMETER HoldUnverified
        The caller could not read this mailbox's hold state: row 1, with its own sentence.
    .PARAMETER Tenant
        Optional tenant context used only to verify disabled plans for retained providers.
    .PARAMETER RetainedSkus
        Optional licenses the caller has independently proven survive its proposed action.
        Earlier claims are not retention evidence.
    .OUTPUTS
        Hashtable retaining Sku, Name, Tier and Reason, plus Skus, PurchaseName, MonthlyCost,
        PriceKnown, CoveredByRetained and RetainedSkus.
    #>
    param(
        [Parameter(Mandatory)] $Ctx,
        [AllowNull()] [AllowEmptyCollection()] [string[]]$Skus,
        $SkuData,
        [switch]$HoldUnverified,
        $Tenant,
        [AllowNull()] [AllowEmptyCollection()] [string[]]$RetainedSkus
    )
    # -Ctx is Mandatory, so PowerShell refuses a null at binding and this reader never sees
    # one; an ABSENT property and a property holding $null both read as $null here, and the
    # Kiosk guard below is what tells those two apart where the difference decides money.
    $read = {
        param([string]$Name)
        $p = $Ctx.PSObject.Properties[$Name]
        if ($null -ne $p) { return $p.Value }
        return $null
    }

    # -- T: the replaced tier, the MAX over the handed-back mailbox-granting licences --
    $rank = @{ Kiosk = 1; Plan1 = 2; Plan2 = 3 }
    $tier = $null
    # A LICENCE THIS HELPER CANNOT PLACE ON THE LADDER IS TRACKED, NEVER DROPPED (2026-09-07,
    # review round 1). The caller hands over the licences Get-SkuMailboxGrant answers "Yes"
    # for, and that helper answers Yes on TOKEN evidence -- a partnumber starting EXCHANGE, or
    # an own-suiteIncludes EXCHANGE* token -- which does not imply a tier this scan can
    # resolve (EXCHANGEARCHIVE_ADDON is exactly that: grant Yes, no capability profile, no
    # bundle row of its own). Skipping it silently read a {Kiosk-tier licence, unplaceable
    # licence} set as wholly Kiosk-tier and returned the cheapest plan of all -- overstating
    # the saving on a seat whose mailbox rights were only partly understood.
    $unresolvedGrant = $false
    $catalogue = if ($null -ne $SkuData) { $SkuData } else { $script:SkuData }
    $rows = if ($null -ne $catalogue -and $catalogue.ContainsKey('SuiteIncludes')) { $catalogue.SuiteIncludes } else { $null }
    foreach ($sku in @($Skus)) {
        if ([string]::IsNullOrWhiteSpace($sku)) { continue }
        $clean = ($sku -replace '[\u200B\uFEFF]', '').Trim()
        $t = $null
        $caps = Get-PlanCapabilities $clean
        if ($null -ne $caps -and $caps.ContainsKey('ExchangeTier')) {
            $ct = "$($caps['ExchangeTier'])".Trim()
            if ($ct -in @('Kiosk', 'Plan1', 'Plan2')) { $t = $ct }
        }
        if (-not $t) {
            if ($clean -ieq 'EXCHANGEDESKLESS')       { $t = 'Kiosk' }
            elseif ($clean -ieq 'EXCHANGESTANDARD')   { $t = 'Plan1' }
            elseif ($clean -ieq 'EXCHANGEENTERPRISE') { $t = 'Plan2' }
        }
        # THE EDITION SUFFIXES (review round 2). The exact literals above are the commercial
        # spellings; the catalogue also carries EXCHANGESTANDARD_GOV / _ALUMNI / _STUDENT and
        # EXCHANGEENTERPRISE_GOV / _FACULTY, whose own friendly names read "Exchange Online
        # (Plan 1) for GCC", "(Plan 2) for Faculty" and so on -- the plan is in the product,
        # not in the channel. They answer Get-SkuMailboxGrant = Yes and carry no capability
        # profile and no bundle row, so without this leg a GCC tenant took row 4b: the dearest
        # plan under a card saying the plan could not be established, which the partnumber
        # itself contradicts.
        #
        # ONLY THE TWO DEARER PREFIXES, and deliberately no EXCHANGEDESKLESS one: a prefix that
        # resolves to the CHEAPEST plan is the direction where a wrong guess costs the customer
        # money, and no such spelling exists in the catalogue today. Spellings whose plan the
        # catalogue does not state -- EXCHANGE_S_ESSENTIALS, EXCHANGEESSENTIALS, EXCHANGETELCO,
        # the archive add-ons -- are LEFT on row 4b rather than guessed at: 4b is the safe cell,
        # and inferring a tier from a display string is not a licensing fact.
        #
        # AND BOUNDED TO THE CATALOGUE (round 3, second-model MEDIUM): the prefix is evidence
        # only for spellings this audit knows, because it is the CATALOGUE that states the plan
        # in the product name. A spelling Microsoft ships next, which this audit has never
        # seen, would otherwise be placed by its prefix alone -- and for the Plan 1 prefix that
        # is the saving-RAISING direction. An unknown spelling falls to row 4b instead, which
        # is the same answer this table gives every other licence it cannot place.
        if (-not $t -and (Test-SkuInCatalogue -Sku $clean -SkuData $catalogue)) {
            if ($clean -match '(?i)^EXCHANGEENTERPRISE')   { $t = 'Plan2' }
            elseif ($clean -match '(?i)^EXCHANGESTANDARD') { $t = 'Plan1' }
        }
        if (-not $t -and $null -ne $rows -and $rows.ContainsKey($clean)) {
            $row = @($rows[$clean])
            if ($row -contains 'EXCHANGEENTERPRISE' -or $row -contains 'EXCHANGE_S_ENTERPRISE')  { $t = 'Plan2' }
            elseif ($row -contains 'EXCHANGESTANDARD' -or $row -contains 'EXCHANGE_S_STANDARD') { $t = 'Plan1' }
            elseif ($row -contains 'EXCHANGEDESKLESS' -or $row -contains 'EXCHANGE_S_DESKLESS') { $t = 'Kiosk' }
        }
        if ($t) { if ($null -eq $tier -or $rank[$t] -gt $rank[$tier]) { $tier = $t } }
        else    { $unresolvedGrant = $true }
    }
    if ($null -eq $tier) { $tier = 'Unknown' }

    # -- the mailbox facts, each read in the direction that does not let a saving through --
    # The SIZE determination comes from Get-MailboxSizeReading, which is the one definition
    # of it in the repo: 125-GuestReview reads the same function for its own idle test, and a
    # second copy here is exactly the drift this table was written to end. NOT COLLECTED and
    # COLLECTED-BUT-UNUSABLE stay distinct because they get different sentences; both price
    # Plan 2. Mb arrives normalised to 0 on either, so no fit bar can read a rejected figure.
    $sizeReading = Get-MailboxSizeReading -Ctx $Ctx
    $sizeAbsent = $sizeReading.Absent
    $sizeUnmeasured = $sizeReading.Unmeasured
    $sizeMalformed = $sizeReading.Malformed
    [decimal]$sizeMb = $sizeReading.Mb
    $hold    = [bool](& $read 'IsLitigationHold')
    $archive = ([bool](& $read 'HasArchiveMailbox') -or ("$(& $read 'ArchiveStatus')".Trim() -eq 'Active'))
    $autoExp = [bool](& $read 'AutoExpandingArchive')
    # DEFENSIVE ONLY, exactly like the null-size-without-the-token cell: [UserContext] declares
    # all four of these fields and UserContext.psm1 assigns every one of them, so a context
    # carrying none of them cannot come from a run -- but a caller passing a hand-built object
    # would otherwise have "no hold, no archive, an empty mailbox" read out of thin air and be
    # given the cheapest plan for it. An ABSENT fact blocks Kiosk; a COLLECTED zero does not.
    $factsAbsent = @(@('MailboxSizeMB', 'HasArchiveMailbox', 'ArchiveStatus', 'AutoExpandingArchive') |
                         Where-Object { $null -eq $Ctx.PSObject.Properties[$_] })
    $mailboxFactsAbsent = ($factsAbsent.Count -gt 0)

    # A retained provider can reduce this replacement only when the caller proves that the
    # SKU survives its proposed action and this helper can prove its required service plans
    # are enabled. Prior claims are deliberately not accepted as retention evidence.
    $retained = @{ Verified = $true; State = 'None'; HasPlan1 = $false; HasPlan2 = $false; HasModernEoa = $false; HasExpandedArchive = $false; ProviderSkus = @() }
    if ($null -ne $Tenant -and @($RetainedSkus | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) }).Count -gt 0) {
        $retained = Get-RetainedArchiveEntitlement -Ctx $Ctx -Tenant $Tenant -RetainedSkus $RetainedSkus -SkuData $catalogue
    }
    # Component booleans mean that component was independently proved enabled. A different
    # unresolved co-hold can keep the aggregate State Unknown, but cannot invalidate proof
    # from an enabled Plan 1, Plan 2, EOA, or bundled expanded-archive row.
    $retainedPlan1 = ($retained.HasPlan1 -or $retained.HasPlan2)
    $retainedPlan2 = [bool]$retained.HasPlan2
    $retainedNativeArchive = [bool]$retained.HasPlan1
    $retainedEoa = ($retained.HasModernEoa -or $retained.HasExpandedArchive)
    $retainedPlan2ArchiveReason = 'Retained Plan 2 satisfies the primary mailbox requirement; expanded archive rights are priced because its archive component is not enabled.'
    $priceMap = if ($null -ne $catalogue -and $catalogue.ContainsKey('MonthlyPrices') -and
                    $catalogue.MonthlyPrices -is [System.Collections.IDictionary]) { $catalogue.MonthlyPrices } else { $null }

    $makeCandidate = {
        param([string]$BaseSku, [string]$FinalName, [string[]]$PurchaseSkus, [string]$Reason, [bool]$Eligible = $true)
        [decimal]$monthly = 0
        $known = ($null -ne $priceMap)
        $purchaseNames = [System.Collections.Generic.List[string]]::new()
        foreach ($purchaseSku in @($PurchaseSkus)) {
            if ([string]::IsNullOrWhiteSpace($purchaseSku)) { continue }
            $display = switch ($purchaseSku) {
                'EXCHANGEDESKLESS'      { 'Exchange Online Kiosk' }
                'EXCHANGESTANDARD'      { 'Exchange Online Plan 1' }
                'EXCHANGEENTERPRISE'    { 'Exchange Online Plan 2' }
                'EXCHANGEARCHIVE_ADDON' { 'Exchange Online Archiving' }
            }
            [void]$purchaseNames.Add($display)
            if ($null -eq $priceMap -or -not $priceMap.Contains($purchaseSku)) { $known = $false; continue }
            try {
                [decimal]$price = $priceMap[$purchaseSku]
                if ($price -lt 0) { $known = $false } else { $monthly += $price }
            } catch { $known = $false }
        }
        return @{
            Sku               = $BaseSku
            Skus              = [string[]]@($PurchaseSkus | Where-Object { $_ })
            Name              = $FinalName
            PurchaseName      = ($purchaseNames -join ' + ')
            Tier              = $tier
            Reason            = $Reason
            MonthlyCost       = $monthly
            PriceKnown        = $known
            Eligible          = $Eligible
            CoveredByRetained = (@($PurchaseSkus | Where-Object { $_ }).Count -eq 0)
            RetainedSkus      = [string[]]@($retained.ProviderSkus)
        }
    }
    $plan1Candidate = {
        param([string]$Reason = '', [bool]$RequiresArchive = $false)
        $purchases = if ($retainedPlan1 -and (-not $RequiresArchive -or $retainedNativeArchive)) { @() } else { @('EXCHANGESTANDARD') }
        & $makeCandidate 'EXCHANGESTANDARD' 'Exchange Online Plan 1' $purchases $Reason
    }
    $plan2Candidate = {
        param([string]$Reason = '', [bool]$RequiresArchive = $false)
        $eligible = (-not $retainedPlan2) -or (-not $RequiresArchive) -or [bool]$retained.HasExpandedArchive
        $purchases = if ($retainedPlan2) { @() } else { @('EXCHANGEENTERPRISE') }
        & $makeCandidate 'EXCHANGEENTERPRISE' 'Exchange Online Plan 2' $purchases $Reason $eligible
    }
    $expandedCandidate = {
        param([string]$Reason = '', [bool]$RequiresPlan2Primary = $false)
        $purchases = [System.Collections.Generic.List[string]]::new()
        if (-not $retainedPlan1) { [void]$purchases.Add('EXCHANGESTANDARD') }
        if (-not $retainedEoa) { [void]$purchases.Add('EXCHANGEARCHIVE_ADDON') }
        $eligible = (-not $RequiresPlan2Primary) -or $retainedPlan2
        & $makeCandidate 'EXCHANGESTANDARD' 'Exchange Online Plan 1 + Exchange Online Archiving' ([string[]]$purchases) $Reason $eligible
    }
    $chooseCandidate = {
        param([object[]]$Candidates)
        $eligible = @($Candidates | Where-Object { $_.Eligible })
        $priced = @($eligible | Where-Object { $_.PriceKnown } | Sort-Object MonthlyCost, @{ Expression = { @($_.Skus).Count } },
                    @{ Expression = { if ($_.Sku -eq 'EXCHANGEENTERPRISE') { 0 } else { 1 } } }, Name)
        if ($priced.Count -gt 0) { return $priced[0] }
        $fallback = @($eligible | Where-Object { $_.Sku -eq 'EXCHANGEENTERPRISE' } | Select-Object -First 1)
        if ($fallback.Count -gt 0) { return $fallback[0] }
        return $eligible[0]
    }

    $plan2 = { param([string]$Reason, [bool]$RequiresArchive = $false) return (& $plan2Candidate $Reason $RequiresArchive) }
    # 1 -- hold (confirmed, or the caller could not read it)
    if ($HoldUnverified) {
        $why = "Exchange Online Plan 2 is priced because the mailbox's hold state could not be verified on this run, so Plan 1 cannot be confirmed."
        if ($retainedPlan2 -and -not [bool]$retained.HasExpandedArchive) {
            $why = "Expanded archive rights are priced because the mailbox's hold state could not be verified and the retained archive component is not enabled."
            return (& $expandedCandidate $why $true)
        }
        return (& $plan2Candidate $why $true)
    }
    # The hold words follow the evidence (Get-LoaHoldWording); the two shorter forms keep each sentence under 25 words.
    $holdWords = Get-LoaHoldWording -Ctx $Ctx
    if ($hold -and ((-not $sizeUnmeasured -and $sizeMb -ge 46080) -or $sizeUnmeasured)) {
        $why = if ($holdWords.Literal) {
            'Exchange Online Plan 2 is priced because the mailbox is on litigation hold and its primary size does not confirm a Plan 1 fit.'
        } elseif ($holdWords.Confirmed) {
            "Exchange Online Plan 2 is priced because the mailbox $($holdWords.Predicate) and its size does not confirm a Plan 1 fit."
        } else {
            "Exchange Online Plan 2 is priced because the mailbox's hold or retention marker is unresolved and a Plan 1 fit is unconfirmed."
        }
        if ($retainedPlan2 -and -not [bool]$retained.HasExpandedArchive) { $why = $retainedPlan2ArchiveReason }
        return (& $chooseCandidate @((& $expandedCandidate $why $true), (& $plan2Candidate $why $true)))
    }
    # 3 -- at or over the 45 GB gate
    if (-not $sizeUnmeasured -and $sizeMb -ge 46080) {
        $verb = if ($sizeMb -ge 51200) { 'exceeds' } else { 'approaches' }
        $sizeGb = [math]::Round($sizeMb / 1024, 1)
        $why = "Exchange Online Plan 2 is priced because the mailbox ($sizeGb GB) $verb Plan 1's 50 GB quota."
        if ($archive -or $hold -or $autoExp) {
            if ($retainedPlan2 -and -not [bool]$retained.HasExpandedArchive) { $why = $retainedPlan2ArchiveReason }
            return (& $chooseCandidate @((& $expandedCandidate $why $true), (& $plan2Candidate $why $true)))
        }
        return (& $plan2 $why)
    }
    # 4 -- size unmeasured, in its two determinations
    if ($sizeMalformed) {
        $why = 'Exchange Online Plan 2 is priced because the mailbox size collected for this account is not a usable figure.'
        if ($archive -or $hold -or $autoExp) {
            if ($retainedPlan2 -and -not [bool]$retained.HasExpandedArchive) { $why = $retainedPlan2ArchiveReason }
            return (& $chooseCandidate @((& $expandedCandidate $why $true), (& $plan2Candidate $why $true)))
        }
        return (& $plan2 $why)
    }
    if ($sizeUnmeasured) {
        $why = "Exchange Online Plan 2 is priced because the mailbox's size was not collected on this run, so a Plan 1 fit cannot be confirmed."
        if ($archive -or $hold -or $autoExp) {
            if ($retainedPlan2 -and -not [bool]$retained.HasExpandedArchive) { $why = $retainedPlan2ArchiveReason }
            return (& $chooseCandidate @((& $expandedCandidate $why $true), (& $plan2Candidate $why $true)))
        }
        return (& $plan2 $why)
    }
    # 4b -- NO tier resolved and at least one licence unplaceable: the mailbox capability itself
    # is unverifiable, so the dearest plan is the only honest answer. An EMPTY licence list is a
    # different state -- nothing was handed over to place -- and keeps row 9's Plan 1 status quo.
    if ($tier -eq 'Unknown' -and $unresolvedGrant) {
        $why = 'Exchange Online Plan 2 is priced because the Exchange plan behind this mailbox could not be established from the licenses handed back.'
        if ($archive -or $hold -or $autoExp) {
            if ($retainedPlan2 -and -not [bool]$retained.HasExpandedArchive) { $why = $retainedPlan2ArchiveReason }
            return (& $chooseCandidate @((& $expandedCandidate $why $true), (& $plan2Candidate $why $true)))
        }
        return (& $plan2 $why)
    }
    # Confirmed holds, auto-expansion and active archives at or beyond the strict 50 GB
    # native archive boundary require expanded archive rights. Plan 2 and Plan 1 plus the
    # modern Archiving add-on are both eligible and are compared using authored prices.
    if ($hold) {
        $why = if ($holdWords.Confirmed) {
            "Expanded archive rights are priced because the mailbox $($holdWords.Predicate), which native Plan 1 and Kiosk do not support."
        } else {
            "Expanded archive rights are priced because the mailbox's hold or retention marker is unresolved."
        }
        return (& $chooseCandidate @((& $expandedCandidate $why), (& $plan2Candidate $why $true)))
    }
    if ($autoExp) {
        $why = "Expanded archive rights are priced because the mailbox uses auto-expansion, beyond Plan 1's native 50 GB archive."
        return (& $chooseCandidate @((& $expandedCandidate $why), (& $plan2Candidate $why $true)))
    }
    if ($archive) {
        $archiveReading = Get-ArchiveSizeReading -Ctx $Ctx
        if (-not $archiveReading.Measured) {
            $why = "Expanded archive rights are priced because the active archive size was not measured, so native Plan 1 fit cannot be confirmed."
            return (& $chooseCandidate @((& $expandedCandidate $why), (& $plan2Candidate $why $true)))
        }
        if ($archiveReading.Mb -ge 51200) {
            $archiveGb = [math]::Round($archiveReading.Mb / 1024, 1)
            $why = if ($archiveReading.Mb -eq 51200) {
                "Expanded archive rights are priced because the measured archive ($archiveGb GB) does not meet the under-50 GB native archive gate."
            } else {
                "Expanded archive rights are priced because the measured archive ($archiveGb GB) does not fit Plan 1's native 50 GB archive."
            }
            return (& $chooseCandidate @((& $expandedCandidate $why), (& $plan2Candidate $why $true)))
        }
        return (& $chooseCandidate @((& $expandedCandidate ''), (& $plan1Candidate '' $true), (& $plan2Candidate '' $true)))
    }
    # 6 -- a Kiosk-tier mailbox that fits Kiosk (5 and 7 fall through to Plan 1). Kiosk is the
    # cheapest answer this table can give, so it is permitted only on a fully placed licence set
    # whose mailbox facts were all collected.
    if ($tier -eq 'Kiosk' -and -not $unresolvedGrant -and -not $mailboxFactsAbsent -and
        -not $archive -and $sizeMb -lt 1843) {
        $kioskPurchases = if ($retainedPlan1) { @() } else { @('EXCHANGEDESKLESS') }
        $kioskReason = "Exchange Online Kiosk is priced because the mailbox handed back is Kiosk-tier and holds $([int][math]::Floor($sizeMb)) MB with no archive, within Kiosk's 2 GB cap."
        return (& $makeCandidate 'EXCHANGEDESKLESS' 'Exchange Online Kiosk' $kioskPurchases $kioskReason)
    }
    # 5, 7, 8, 9 -- Plan 1, the plan the card always named. It carries a Reason on exactly the
    # two paths where Kiosk WAS the tier and something blocked it, so the card can say why the
    # dearer plan is priced; the archive and over-the-bar blockers (rows 5 and 7) stay silent,
    # as does every seat Kiosk was never a candidate for.
    $plan1Reason = ''
    if ($tier -eq 'Kiosk') {
        if ($unresolvedGrant) {
            $plan1Reason = 'Exchange Online Plan 1 is priced because one license handed back has an Exchange plan the audit cannot establish, so Kiosk cannot be confirmed.'
        } elseif ($mailboxFactsAbsent) {
            $plan1Reason = 'Exchange Online Plan 1 is priced because the mailbox facts needed to confirm a Kiosk fit were not collected on this run.'
        }
    }
    return (& $plan1Candidate $plan1Reason)
}

function Test-SkuGrantsPowerBiPro {
    <#
    .SYNOPSIS
        Three-state answer to "does holding this SKU give the account Power BI Pro (or
        better) rights": 'Yes', 'No', or 'Unknown'.
    .DESCRIPTION
        Consumed by 177-PowerBiUnlicensedConsumer, which ACCUSES a tenant of a licensing
        breach, so the whole point of the third state is that it is never an accusation.
        The rule (Bruno, docs/License awnsers.md 2026-09-02, and Learn's end-user-license
        page):

          'Yes'  -- the partnumber IS a Power BI user licence (POWER_BI_PRO, either PPU
                    spelling, or POWER_BI_INDIVIDUAL_USER, the self-service trial SKU that
                    Graph reports as a normal assigned licence), OR its suiteIncludes row
                    (held first, canonical fallback) carries the POWER_BI_PRO token.
                    PBI_PREMIUM_PER_USER_ADDON is a special case -- see below.
          'No'    -- a row EXISTS (held or canonical) and does not carry the token, or the
                    SKU is a free one (FreeSkuSet: Fabric Free and friends grant no Pro
                    rights), or it is ENTERPRISEPREMIUM_NOPBIPBX_GOV, whose partnumber and
                    friendly name both say the bundle strips Power BI.
          'Unknown' -- a PAID SKU with no row held-or-canonical. The catalogue carries
                    several of these today (ENTERPRISEPREMIUM_GOV, M365_G5_GOV, M365_G5_GCC,
                    ENTERPRISEPREMIUM_FACULTY/STUDENT), and Bruno's answer is that the G5/A5
                    families DO carry Pro. Reading a missing row as 'No' would therefore
                    accuse exactly the population the catalogue cannot answer for -- the 274
                    lesson, where an accusing gate's unknown state read as "guilty".

        PBI_PREMIUM_PER_USER_ADDON (8.50) is the STEP-UP add-on: it upgrades an existing Pro
        seat to PPU and grants nothing on its own. So it answers 'Yes' only when the SAME
        account also holds something Pro-bearing, which is why -SkuList exists; the add-on
        held ALONE is an unusual, un-diagnosable state and answers 'Unknown' rather than
        either accusing the account or clearing it.

        No alias hop on the token leg beyond Resolve-SkuCanonicalBase's single step (the PR
        #153 rule: held spelling first, canonical only when the held spelling has no row of
        its own, so a variant that carries a row is answered by its own row).
    .OUTPUTS
        System.String -- 'Yes', 'No' or 'Unknown'.
    #>
    param(
        # NOT Mandatory, empty/null allowed: the Resolve-SkuCanonicalBase / Test-SkuGrantsMailbox
        # contract. Callers pipe raw SkuList entries in and ScenarioEngine swallows a throw
        # inside an Evaluate block, so a blank entry must not delete a whole assessment.
        [AllowEmptyString()] [AllowNull()] [string]$Sku,
        # Optional: falls back to the module-scope catalogue.
        $SkuData,
        # The rest of the account's held SKUs. Only read for the PPU ADD-ON spelling, which
        # cannot be answered without them.
        [AllowNull()] [string[]]$SkuList
    )
    if ([string]::IsNullOrWhiteSpace($Sku)) { return 'Unknown' }

    $catalogue = if ($null -ne $SkuData) { $SkuData } else { $script:SkuData }
    # Zero-width strip mirrors Test-SkuKnown / Test-CpcEnterpriseSku / Test-SkuGrantsMailbox:
    # a polluted spelling would miss its own row and fall through to a different answer.
    $clean = ($Sku -replace '[\u200B\uFEFF]', '').Trim()

    # Explicit strip FIRST: this spelling has no suiteIncludes row, so without the literal it
    # would read 'Unknown' and the card would stay silent on an account Microsoft has already
    # told us has no Power BI.
    if ($clean -ieq 'ENTERPRISEPREMIUM_NOPBIPBX_GOV') { return 'No' }

    # The step-up add-on: a 'Yes' only in the company of a real Pro-bearing licence.
    if ($clean -ieq 'PBI_PREMIUM_PER_USER_ADDON') {
        foreach ($other in @($SkuList)) {
            $otherClean = ("$other" -replace '[\u200B\uFEFF]', '').Trim()
            if ([string]::IsNullOrWhiteSpace($otherClean)) { continue }
            # Skip the add-on itself (any spelling of it) so the recursion cannot loop.
            if ($otherClean -ieq 'PBI_PREMIUM_PER_USER_ADDON') { continue }
            if ((Test-SkuGrantsPowerBiPro -Sku $otherClean -SkuData $catalogue) -eq 'Yes') { return 'Yes' }
        }
        return 'Unknown'
    }

    $proLicences = @('POWER_BI_PRO', 'PBI_PREMIUM_PER_USER', 'POWER_BI_PREMIUM_PER_USER', 'POWER_BI_INDIVIDUAL_USER')
    if ($clean -in $proLicences) { return 'Yes' }

    $suiteIncludes = if ($null -ne $catalogue -and $catalogue.ContainsKey('SuiteIncludes')) { $catalogue.SuiteIncludes } else { $null }
    if ($null -ne $suiteIncludes) {
        $row = $null
        if ($suiteIncludes.ContainsKey($clean)) {
            $row = @($suiteIncludes[$clean])
        }
        else {
            $canonical = Resolve-SkuCanonicalBase -Sku $clean -SkuData $catalogue
            if ($canonical -and $canonical -ne $clean -and $suiteIncludes.ContainsKey($canonical)) {
                $row = @($suiteIncludes[$canonical])
            }
        }
        if ($null -ne $row) {
            if ($row -contains 'POWER_BI_PRO') { return 'Yes' }
            return 'No'
        }
    }

    # A free SKU grants no paid Power BI rights. Tested AFTER the row legs so a (hypothetical)
    # free bundle carrying the token would still answer 'Yes' off its own row.
    $freeSet = if ($null -ne $catalogue -and $catalogue.ContainsKey('FreeSkuSet')) { $catalogue.FreeSkuSet } else { $null }
    if ($null -ne $freeSet -and $freeSet.Contains($clean)) { return 'No' }

    return 'Unknown'
}

function Test-HasMailboxEvidence {
    <#
    .SYNOPSIS
        True when a UserContext (or a test hashtable shaped like one) carries any
        Graph-sourced signal that a real mailbox exists for this account.
    .DESCRIPTION
        A litigation-hold disclosure is meaningless for an account with no mailbox at
        all (e.g. an identity-only Entra ID P1 holder, or a dormant admin whose only
        entitlement is identity-class) -- there is nothing for a hold to protect, and
        appending the unverified-EXO NOTE there is just noise. Checks MailboxSizeMB,
        EmailTotal, EmailRead, HasArchiveMailbox, and IsSharedMailbox -- all of which are
        sourced from Graph activity/usage reports (ActiveUserDetail, MailboxUsage) rather
        than Exchange Online itself, so the check stays meaningful even on a -SkipEXO
        run. Also counts a bare Exchange SERVICE-PLAN ENTITLEMENT (any ctx.EffectiveSkuSet
        entry starting with 'EXCHANGE', e.g. EXCHANGESTANDARD/EXCHANGEENTERPRISE/
        EXCHANGEDESKLESS/EXCHANGE_ARCHIVE) as evidence on its own (cubic round-2 item 1,
        2026-07-19): an EXISTING-but-EMPTY mailbox (MailboxSizeMB 0, zero sends/reads, no
        archive, not shared) still has a real mailbox behind it -- the entitled account has
        something for a hold to protect even though every activity/size counter reads zero,
        so the prior evidence set wrongly stayed silent for exactly that case on an
        EXO-unverified run. Evidence-based and deliberately conservative: it stays silent
        for accounts with no mailbox signal at all, and fires for any account with a real
        one, however small or however entitled-but-unused. Consumed by Get-HoldDisclosure's
        EXO-unverified state (030/040) and by 050-NoActivity.ps1's inline flat-branch NOTE
        and COLD_STORAGE hedge, so the same evidence bar applies everywhere the
        EXO-unverified disclosure can fire.

        BF-047a (2026-08-17): that entitlement leg is now NARROWED by Test-SkuGrantsMailbox.
        An EXCHANGE* token is still what gathers the evidence, but it is no longer CREDITED
        when no HELD sku actually grants a mailbox -- a Microsoft 365 F1 bundle contains
        EXCHANGEDESKLESS for calendar and free/busy only (planCapabilities ExchangeTier
        'CalendarOnly'), so the old prefix scan promised a hold hedge for a mailbox that does
        not exist. AND-shaped deliberately, for two reasons: it can only ever narrow, and the
        token scan is the half that respects Build-UserContext's disabled-service-plan
        filtering (a suite with Exchange switched off contributes no token), which a
        held-SKU-only read would silently discard. The narrowing needs Ctx.SkuList, so a ctx
        without one -- every pre-BF-047a fixture -- keeps the exact previous answer.
    #>
    param($Ctx)
    if ($null -eq $Ctx) { return $false }
    $hasExchangeEntitlement = $false
    if ($Ctx.EffectiveSkuSet) {
        foreach ($sku in $Ctx.EffectiveSkuSet) {
            if ($sku -and $sku.StartsWith('EXCHANGE', [System.StringComparison]::OrdinalIgnoreCase)) {
                $hasExchangeEntitlement = $true
                break
            }
        }
    }
    if ($hasExchangeEntitlement -and $Ctx.SkuList) {
        $hasExchangeEntitlement = @($Ctx.SkuList | Where-Object { Test-SkuGrantsMailbox -Sku $_ }).Count -gt 0
    }
    return [bool]($Ctx.MailboxSizeMB -gt 0 -or $Ctx.EmailTotal -gt 0 -or $Ctx.EmailRead -gt 0 -or $Ctx.HasArchiveMailbox -or $Ctx.IsSharedMailbox -or $hasExchangeEntitlement)
}

function Get-LoaMailboxLocation {
    <#
    .SYNOPSIS
        Classifies WHERE this account's mailbox lives: 'Cloud', 'OnPremises', 'None', or
        'Unknown'. Single source of truth for the hybrid-tenant on-premises detection.
    .DESCRIPTION
        PR #123 made Test-ExoDataVerified per-user aware, which correctly stopped 010/030/040
        asserting "no litigation hold detected" for mailboxes Exchange Online never looked at.
        On a hybrid tenant that traded a false claim for a pointless errand: removing an M365
        licence cannot delete or endanger an ON-PREMISES mailbox -- it lives in the customer's
        own database, the licence has no authority over it, and Microsoft's
        30-day-grace-then-permanent-deletion clock is an Exchange ONLINE rule that does not
        apply. No cloud API can read an on-premises hold either. So once we know the mailbox
        is on-premises, the hold sentence is noise, not a safety net.

        DETECTION (Learn-verified, 2026-07-26). In a hybrid deployment, directory
        synchronisation represents an on-premises mailbox in Exchange Online as a MailUser:
        Microsoft's hybrid free/busy article states Entra Connect "creates mail-enabled users
        in Exchange Online" for on-premises mailbox users, and the on-premises-room-mailbox KB
        states "After directory synchronization occurs, the recipientTypeDetails property of
        on-premises room mailboxes is set to MailUser". The Remote*Mailbox family is the
        MIRROR IMAGE -- what the ON-PREMISES organisation reports for a mailbox that lives in
        the cloud (the archive-GUID KB reads them from the on-premises EMS) -- so they are
        accepted here defensively, but MailUser is the expected Exchange Online reading.

        KNOWN AMBIGUITY, deliberately not resolved: MailUser is ALSO the type of a genuinely
        external mail-enabled user (Exchange recipient-types reference: "represents a user
        outside the Exchange organization"). RecipientTypeDetails alone cannot separate the
        two. That is behaviourally safe for the suppression this feeds -- 'OnPremises' and
        'None' both mean "no Exchange Online mailbox exists, so licence removal endangers no
        mailbox", and both suppress identically. The states are still kept DISTINCT because
        prose that positively asserts "hosted on-premises" would need corroboration this
        classifier does not have.

        RC2 DISCIPLINE: 'Unknown' (the recipient sweep did not run or failed) must NEVER be
        collapsed into 'OnPremises'. Reading a failed sweep as on-premises would silently
        delete a genuine hold warning -- the one outcome that can send an admin to break a
        live litigation hold. A cloud mailbox RECORD is self-proving, so it still classifies
        as 'Cloud' even when the sweep failed.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [string]$MailboxType,
        [string]$RecipientType,
        [bool]$SweepLoaded = $false,
        [bool]$HasCloudMailboxEvidence = $false
    )
    # A mailbox record from the Get-EXOMailbox sweep is proof of a cloud mailbox on its own,
    # and does not depend on the recipient sweep having succeeded.
    if ("$MailboxType".Trim()) { return 'Cloud' }
    # Contradiction guard. MailUser is ALSO what Microsoft documents for a cloud-native mail
    # user and for the source-side remnant of a cross-tenant mailbox migration -- neither of
    # which involves Exchange Server. If Graph independently reports real mailbox activity or
    # size for the account, the two signals disagree, and the safe reading is the one that
    # keeps the hold disclosure rather than the one that removes it.
    if ($HasCloudMailboxEvidence) { return 'Cloud' }

    $rt = "$RecipientType".Trim()
    if ($rt) {
        # Order matters: Remote*Mailbox must be tested BEFORE the generic *Mailbox rule.
        if ($rt -match '^Remote.+Mailbox$') { return 'OnPremises' }
        if ($rt -eq 'MailUser')             { return 'OnPremises' }
        # A Microsoft 365 Group's mailbox is not a user mailbox -- nothing here is a
        # per-user licence-removal hold question.
        if ($rt -eq 'GroupMailbox')         { return 'None' }
        if ($rt -match 'Mailbox$')          { return 'Cloud' }
        return 'None'
    }

    # No mailbox record and no recipient record. Only a SUCCESSFUL sweep licenses the
    # conclusion "this account genuinely has no mailbox".
    if (-not $SweepLoaded) { return 'Unknown' }
    return 'None'
}

function Test-NoCloudMailbox {
    <#
    .SYNOPSIS
        True when this account has NO Exchange Online mailbox -- the single consideration
        point for every consumer of Get-LoaMailboxLocation's non-cloud states.
    .DESCRIPTION
        The literal @('OnPremises','None') was hand-duplicated in Get-HoldDisclosure and in
        010-DisabledAccount.ps1. Both are POSITIVE form on purpose: an absent or unrecognised
        value matches nothing, so every fixture predating the recipient sweep, every -SkipEXO
        run, and 'Unknown' (sweep failed) all keep the hold disclosure. That fail-safe property
        is exactly what makes a duplicated literal dangerous -- add a fifth state, update only
        one of the two sites, and the other silently keeps emitting the pre-#123 false claim
        while every existing test stays green. One predicate means a future state has ONE place
        to be considered.

        LOCATION ONLY, deliberately. The cross-premises-archive exception is not folded in:
        callers do genuinely different things with it (Get-HoldDisclosure swaps in
        archive-specific wording, 010 falls through to its hedge branch), and a predicate named
        for location should answer about location. Callers apply the archive check themselves.
    #>
    param($Ctx)
    if ($null -eq $Ctx) { return $false }
    return [bool]($Ctx.MailboxLocation -in @('OnPremises', 'None'))
}

function Test-MdoCoverageDomainScopeOnly {
    <#
    .SYNOPSIS
        $true when an MDO coverage string is non-empty AND every source in it is a
        DomainScope:* entry -- i.e. the coverage rests ONLY on the UPN-domain heuristic,
        with no per-mailbox or tenant-wide source behind it.
    .DESCRIPTION
        BF-171 (run analysis 2026-08-28). The orchestrator's domain-based MDO fallback
        credits `DomainScope:<domain>` coverage by UPN-domain match alone, with no check
        that the account has a mailbox at all -- an account with NO Exchange Online
        mailbox anywhere (MailboxLocation 'None': a Power BI + Project-only holder, an
        adm_* account) then reads as "covered by 1 MDO policy" and every consumer repeats
        it (110-ComplianceGaps prices MDO P1 for a mailbox that does not exist; the
        030/040/050 policy-dependency notes render the count). MDO's mail-delivery
        protections have nothing to act on for such an account (028's issue-#44
        reasoning, verbatim).

        This predicate isolates the domain-only case so the orchestrator can withhold
        the assignment for a no-mailbox account without touching a mixed coverage set --
        a per-mailbox (SafeLinks:/SafeAttach:/AntiPhish:) or tenant-wide source
        structurally implies a mailbox exists, so a set that mixes those with
        DomainScope entries must NOT read as domain-only. Fail closed toward KEEPING
        coverage: an empty string is not "domain-only" either (there is nothing to gate),
        and a mixed set is not "domain-only" (some other signal disagrees).
    .PARAMETER Coverage
        The joined MDO coverage string (Helpers/orchestrator idiom: sources joined with
        "; ", i.e. semicolon AND a space -- PR #147's canonical split is `-split ';\s*'`
        plus a Trim on each token; a bare `-split ';'` leaves a leading space on every
        token after the first and silently breaks the `^DomainScope:` match).
    .OUTPUTS
        [bool]
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([string]$Coverage)
    $srcs = @("$Coverage" -split ';\s*' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    if ($srcs.Count -eq 0) { return $false }
    return (@($srcs | Where-Object { $_ -notmatch '^DomainScope:' }).Count -eq 0)
}

function Test-HoldQuestionAnswered {
    <#
    .SYNOPSIS
        True when the litigation-hold / archive question is DETERMINED inapplicable for this
        account, as opposed to merely unmeasured.
    .DESCRIPTION
        Test-ExoDataVerified answers "are this user's EXO-sourced fields real data?". When it
        says no, the six inline hold sites hedge -- correctly, until PR #125's recipient sweep
        gave us the REASON. If the reason is "this account has no Exchange Online mailbox",
        the question is closed: Microsoft 365 cannot place a litigation hold on a mailbox it
        does not host, so asking the reader to confirm one is asking them to establish a fact
        the audit already has. See memory project_hybrid_onprem_mailbox_hold.

        This is a strict REFINEMENT, never a widening. Callers must only consult it inside a
        branch Test-ExoDataVerified already routed to the hedge, so an account whose data was
        genuinely collected is untouched.

        THE EXCEPTION mirrors Get-HoldDisclosure exactly: an on-premises primary mailbox can
        still carry a cloud archive (Exchange Online Archiving for Exchange Server). That
        archive IS licensed and cloud-resident and hold state reaches it via directory sync,
        so for those accounts the question is genuinely live and this returns $false. Keeping
        the two paths on the same rule is the point -- a future fifth mailbox state then has
        one place to be considered, not two that can silently disagree.

        Positive form, like Test-NoCloudMailbox: null, an absent field, and 'Unknown' (the
        sweep failed) all return $false, so every pre-existing fixture and every -SkipEXO run
        keeps its current hedge. Reading unmeasured as "no mailbox" is the one mistake that
        could drop a real warning.
    #>
    param($Ctx)
    if ($null -eq $Ctx) { return $false }
    # A confirmed hold is a verified positive and must always be reported, whatever the
    # location says. Should be unreachable (IsLitigationHold is only ever set from the
    # Get-EXOMailbox sweep, so true implies a cloud mailbox) -- this keeps it that way.
    if ($Ctx.IsLitigationHold) { return $false }
    if ($Ctx.HasCrossPremisesArchive) { return $false }
    return [bool](Test-NoCloudMailbox -Ctx $Ctx)
}

function Get-NoCloudMailboxHoldNote {
    <#
    .SYNOPSIS
        The single sentence that replaces an EXO-unverified hold hedge once
        Test-HoldQuestionAnswered has determined the question inapplicable.
    .DESCRIPTION
        One builder so all seven call sites read identically and a future rewording lands
        everywhere at once. Deliberately LOCATION-NEUTRAL: Get-LoaMailboxLocation cannot prove
        on-premises hosting (MailUser is also a cloud-native or cross-tenant-migration type),
        so the note states only the fact it can defend, exactly as 010 and 100 do.

        Leading space and capital initial, trailing period: both dashboards split prose into
        bullets on (?<=[.!?])\s+(?=[A-Z0-9]), so a lowercase start would be glued onto the
        previous bullet (the PR #107 class).
    #>
    return " This account has no Exchange Online mailbox, so no Microsoft 365 litigation hold or cloud archive applies to it."
}

function Get-LoaHoldKindPhrase {
    <#
    .SYNOPSIS
        The words for what a mailbox hold IS, or '' when the evidence does not show that anything is preserved.
    .DESCRIPTION
        IsLitigationHold is the conservative guard: ANY hold or retention marker sets it, an exclusion from a policy
        included (audit finding 01). A card may assert a hold only on affirmative evidence
        (SkuInventory Get-LoaMailboxHoldEvidence), and names the kind that was read. A literal litigation hold wins
        over the narrower kinds. A context without evidence ('' state) asserts nothing.
    #>
    param($Ctx)
    if ($null -eq $Ctx -or -not $Ctx.IsLitigationHold -or "$($Ctx.HoldEvidenceState)" -ne 'Affirmative') { return '' }
    $kinds = @($Ctx.HoldEvidenceKinds)
    if ($kinds -notcontains 'LitigationHold') {
        if ($kinds -contains 'eDiscovery') { return 'an eDiscovery hold' }
        if ($kinds -contains 'Retention') { return 'a retention policy hold' }
    }
    return 'litigation hold'
}

function Get-LoaHoldWording {
    <#
    .SYNOPSIS
        How a card words the mailbox's hold or retention marker, or $null when no marker was read.
    .DESCRIPTION
        The one way to word a card for ANY marker (hold-wording follow-up, owner decision 2026-11-28), built on
        Get-LoaHoldKindPhrase: a confirmed hold keeps its kind's words; every other marker (a policy exclusion,
        something unread, no evidence) is said to be a marker that does not establish what is preserved. WORDING
        ONLY: every gate keeps reading IsLitigationHold.
        Confirmed  the evidence shows something is preserved
        Literal    it is a literal litigation hold
        AHold      'a litigation hold' | 'an eDiscovery hold' | 'a retention policy hold' | 'a hold or retention marker that ...'
        Predicate  'is on litigation hold' | 'is on an eDiscovery hold' | ... | 'carries a hold or retention marker that ...'
        Noun       'litigation hold' | 'eDiscovery hold' | 'retention policy hold' | 'hold or retention marker'
    #>
    param($Ctx)
    if ($null -eq $Ctx -or -not $Ctx.IsLitigationHold) { return $null }
    $kind = Get-LoaHoldKindPhrase -Ctx $Ctx
    if (-not $kind) {
        $marker = 'a hold or retention marker that does not establish what is preserved'
        return @{ Confirmed = $false; Literal = $false; AHold = $marker; Predicate = "carries $marker"; Noun = 'hold or retention marker' }
    }
    $literal = ($kind -eq 'litigation hold')
    $aHold = if ($literal) { 'a litigation hold' } else { $kind }
    return @{ Confirmed = $true; Literal = $literal; AHold = $aHold; Predicate = "is on $kind"; Noun = ($aHold -replace '^an? ', '') }
}

function Get-LoaHoldEvidenceLabel {
    <#
    .SYNOPSIS
        The 'Mailbox Hold Evidence' CSV cell: what the evidence behind the 'Litigation Hold' flag showed.
    .DESCRIPTION
        '' (no marker flag and no evidence: the mailbox was not collected) | 'No marker' | 'Confirmed: <kinds>' (litigation
        hold, eDiscovery hold, retention policy hold, in that order) | 'Policy exclusion only' | 'Not established' for
        every other combination. TargetLicense reads these exact strings: change both together.
    #>
    param($Ctx)
    $state = "$($Ctx.HoldEvidenceState)"
    if (-not $Ctx.IsLitigationHold) {
        if ($state -eq '') { return '' }
        if ($state -eq 'None') { return 'No marker' }
        return 'Not established'
    }
    if ($state -eq 'Exclusion') { return 'Policy exclusion only' }
    if ($state -eq 'Affirmative') {
        $kinds = @($Ctx.HoldEvidenceKinds)
        $words = @(
            if ($kinds -contains 'LitigationHold') { 'litigation hold' }
            if ($kinds -contains 'eDiscovery') { 'eDiscovery hold' }
            if ($kinds -contains 'Retention') { 'retention policy hold' }
        )
        if ($words.Count -gt 0) { return "Confirmed: $($words -join ', ')" }
    }
    return 'Not established'
}

function Get-HoldDisclosure {
    <#
    .SYNOPSIS
        Single source of truth for the hold-safety disclosure appended to Tier-1
        full-removal recs (030-NeverSignedIn's flat branch, 040-Dormant's Tier-1
        sub-tags, 050-NoActivity's flat-removal branch; since PR-4's B3 consolidation
        also 205-ExchangeKiosk and 155-UnlicensedData's generic branch -- callers may
        append scenario-specific supplemental sentences alongside the Suffix).
        Returns @{ Suffix; Demote; Confirmed }.
    .DESCRIPTION
        Deep-review money/hold policy (2026-07-19): for a full-account removal whose
        finding premise (no sign-in / dormancy / no activity) is Graph-measured and
        independent of Exchange Online, an unverified litigation hold is a SAFETY-CHECK
        gap, not a premise gap -- the booked Savings stays, but Confidence demotes to
        'Review' and the text gains a disclosure naming what could not be confirmed.
        Two demoting states, checked in this order:
          1. Exchange Online mailbox data is unavailable for this account
             (Test-ExoDataVerified false) -- the hold question itself is unmeasured, not
             just unanswered; this wins over whatever IsLitigationHold happens to hold
             (UserContext defaults it to false/"not blocked" whenever the lookup has no
             entry, which is not a confirmed clean read). Since the -Ctx per-user gate
             (2026-07-26) that covers TWO causes -- EXO never connected, and EXO connected
             but this mailbox absent from the sweep (the hybrid/on-premises case) -- so the
             wording is deliberately CAUSE-NEUTRAL. Claiming "Exchange Online data was not
             collected this run" is plainly false on a hybrid tenant where it was collected
             for a thousand other mailboxes, and sends the reader to fix the wrong thing.
             Adversarial review item 3 (2026-07-19): this state is now gated on
             Test-HasMailboxEvidence -- evidence-based, so it stays conservative (fires)
             for any account with a real mailbox signal, and silent for an account with
             no mailbox evidence at all (a hold question is meaningless there).
          2. IsLitigationHold is true -- caution wording, since a marker WAS read from
             this mailbox (not an unmeasured gap); NOT gated on mailbox evidence --
             a marker read from real EXO data already implies a real mailbox. The words
             follow Get-LoaHoldKindPhrase: a hold is asserted, and named, only on
             affirmative evidence; otherwise the suffix says the marker does not
             establish what is preserved. Demote and Confirmed are the same either way.
        Neither state fires -> empty suffix, no demotion (today's clean-case behavior,
        byte-identical).

        Confirmed (owner ruling 2026-10-09): $true ONLY in the second state, the CAUTION -- the hold is
        a VERIFIED positive, so the removal WAITS ON THE HOLD. The unverified NOTE (state 1) and the
        cross-premises archive NOTE are deliberately NOT Confirmed: there the removal waits on a CHECK
        that was never made, and on a -SkipEXO run every mailbox account's removal is hold-unverified, so
        a producer that stamped on Demote would release the later cards on every dormant seat of such a
        run, far beyond the ruling. 030 and 040 stamp Metadata.HoldBlocked from this flag (see
        Test-FullCostRemovalClaimed -HoldSafe); the silent returns carry Confirmed = $false.
    #>
    param($Ctx, $Tenant)
    # ON-PREMISES / NO-MAILBOX SUPPRESSION (2026-07-26). Checked FIRST, because it answers the
    # hold question rather than hedging it: if this account has no Exchange Online mailbox,
    # removing the licence endangers no mailbox, and the errand below is noise. Removing an
    # M365 licence has no authority over an on-premises mailbox -- it lives in the customer's
    # own database, and Microsoft's 30-day-grace-then-permanent-deletion clock is an Exchange
    # ONLINE rule. See Get-LoaMailboxLocation for the Learn-verified detection.
    #
    # POSITIVE FORM ON PURPOSE (never `-ne 'Cloud'`): a $Ctx hashtable predating this field
    # yields $null, which matches neither value, so every existing fixture and every -SkipEXO
    # run keeps its current behaviour. 'Unknown' (sweep failed) likewise never suppresses --
    # reading unmeasured as "no mailbox" is the one mistake that could drop a real warning.
    # `-not IsLitigationHold` is defence in depth, not decoration: a CONFIRMED hold is a
    # verified positive and must always be reported, whatever the location says. The
    # combination should be unreachable (IsLitigationHold is only ever set from the
    # Get-EXOMailbox sweep, so true implies a cloud mailbox) -- this keeps it that way.
    if (-not $Ctx.IsLitigationHold -and (Test-NoCloudMailbox -Ctx $Ctx)) {
        # THE EXCEPTION: an on-premises primary mailbox can still carry a cloud archive
        # (Microsoft's "Exchange Online Archiving for Exchange Server" plan). That archive IS
        # licensed and cloud-resident, and hold state reaches it from on-premises via
        # directory sync -- so for these accounts the hold question is genuinely live and the
        # suppression must not apply. Wording is deliberately location-neutral (the
        # classifier cannot prove on-premises hosting) and carries NO deletion timeline: no
        # Learn page states one for a cross-premises archive after de-licensing.
        if ($Ctx.HasCrossPremisesArchive) {
            return @{
                # ONE sentence (assessment-text plan, Task 1). formatRecBody ejects exactly the
                # token-carrying sentence into the styled callout, so the old second sentence
                # ("That archive is licensed and cloud-resident, and its hold state ...")
                # stranded as a plain bullet detached from its own NOTE. The archive's licensed,
                # cloud-resident status is now an adjective pair on first mention.
                # LEAD-IN IS " NOTE:" NOT " -- NOTE:" (S1 verify round): cleanBody rewrites
                # " -- " to ", ", which DESTROYS the sentence boundary with the caller's
                # preceding sentence, so a " -- NOTE:" suffix merges lead + suffix into one
                # oversized callout and pulls the finding sentence out of the bullet list.
                # The callers all end their preceding text with a period, so a plain " NOTE:"
                # splits at the boundary and this suffix renders as its own bounded callout
                # (the Get-CopilotCoHeldNote ". NOTE:" pattern). Same for the two below.
                # KEEP VERBATIM: 'its hold state cannot be read from Microsoft 365' is
                # RemediationEngine.psm1's $exoUnverifiedMarkers[1] -- the checklist's
                # "already verified by the audit" swap keys on that exact substring.
                Suffix = " NOTE: this account has no Exchange Online mailbox, but a licensed, cloud-resident Exchange Online archive is provisioned and its hold state cannot be read from Microsoft 365 -- confirm no hold or retention policy applies before removing the license."
                Demote = $true
                Confirmed = $false
            }
        }
        return @{ Suffix = ""; Demote = $false; Confirmed = $false }
    }
    if (-not (Test-ExoDataVerified -Tenant $Tenant -Ctx $Ctx)) {
        if (-not (Test-HasMailboxEvidence -Ctx $Ctx)) {
            return @{ Suffix = ""; Demote = $false; Confirmed = $false }
        }
        return @{
            Suffix = " NOTE: Exchange Online mailbox data is not available for this account, so hold status could not be verified -- confirm no hold or retention policy applies before removing the license."
            Demote = $true
            Confirmed = $false
        }
    }
    if ($Ctx.IsLitigationHold) {
        $holdKind = Get-LoaHoldKindPhrase -Ctx $Ctx
        # 39 rendered words, down from 42 (assessment-text plan, Task 1): the semicolon
        # became a comma-joined clause and "to be preserved" went, since "the hold requires
        # the license" already says it. Every pinned fact stays -- the hold kind, 30-day
        # grace period, permanent deletion, the Inactive Mailbox conversion alternative,
        # and the closing action. " CAUTION:" lead-in for the same boundary reason as the
        # cross-premises NOTE above.
        $caution = if ($holdKind) {
            " CAUTION: this mailbox is on $holdKind, removing the license starts Microsoft's 30-day grace period toward permanent deletion, and the hold requires the license (or an Inactive Mailbox conversion on a qualifying plan) -- resolve the hold question before reclaiming."
        } else {
            " CAUTION: this mailbox has hold information from Exchange Online that does not establish what is preserved -- confirm with the records owner which holds apply before reclaiming."
        }
        return @{
            Suffix = $caution
            Demote = $true
            # The only Confirmed = $true in this function (owner ruling 2026-10-09): a marker was READ from
            # Exchange Online for this mailbox, so a removal waits on that hold question itself, not on a
            # check that was never made. Money is the same whether or not the marker proves preservation.
            Confirmed = $true
        }
    }
    return @{ Suffix = ""; Demote = $false; Confirmed = $false }
}

function Get-UnlicensedOneDriveRetentionFact {
    <#
    .SYNOPSIS
        Single source of truth for the unlicensed-OneDrive retention/cost fact rendered by
        010/030/040/155's data-backup notes (run-review item F, Bruno 2026-07-24).
    .DESCRIPTION
        Verified against Microsoft Learn (Manage unlicensed OneDrive user accounts; M365
        Archive pricing; pay-as-you-go services), 2026-07-24: after license removal a
        OneDrive is read-only at 60 days and archived at 93 days; with unlicensed-account
        billing enabled the archive is charged USD 0.05/GB/month plus USD 0.60/GB on
        reactivation (the March-2025 reactivation-fee elimination covers SharePoint sites
        only, NOT OneDrive accounts); without billing the content is eventually deleted
        (365-day cumulative-nonpayment clock, even WITH retention policies/holds honored
        first). Returned as a composable fragment: no leading space, no trailing period.
        Rates are Microsoft USD list prices -- do not convert to EUR.
    #>
    # 2026-07-27 deliverable review (Bruno): USD rates deliberately dropped from this
    # fragment -- on a removal card the callout's job is "back up first, these are the
    # deadlines", and USD list prices in an otherwise all-EUR report read as a glitch.
    # The rates live on in 155-UnlicensedData's own inline prose (the card actually about
    # orphaned-data economics). Still ONE sentence by contract: the callout renderer
    # ejects exactly one sentence, so no internal [.!?] boundary is allowed.
    return "an unlicensed OneDrive is read-only after 60 days, archived at 93, and eventually deleted unless pay-as-you-go retention billing is enabled"
}

function Get-LoaOneDriveStorageState {
    <#
    .SYNOPSIS
        What the account's OneDrive usage row establishes about stored data: 'Occupied',
        'VerifiedEmpty', 'SeatUnmeasured', 'NoRow' or 'FeedGap'.
    .DESCRIPTION
        Audit finding 26. THE one reading of ctx.ODUsedBytes and ctx.ODFileCount for a decision
        that would take the account's OneDrive away; a card never compares the rounded ODStorageMB.
          Occupied       -- positive bytes or a positive file count. Positive evidence stands
                            whatever else the row lacks.
          VerifiedEmpty  -- a matched row with an explicit 0 in BOTH cells. The only state that
                            shows an empty drive.
          SeatUnmeasured -- a matched row that carries the bytes column and does not show an
                            empty drive: the bytes cell is blank or invalid, or the bytes read 0
                            and the file count is blank, invalid or has no column. Stored data
                            cannot be ruled out for this account.
          NoRow          -- no usage row for the account. It does not show an empty drive (the row
                            may not have joined), and it does not show data either: by owner
                            decision (2026-12-02) a caller keeps its booking and discloses the gap.
          FeedGap        -- the row has no bytes column (and no positive file count), so the
                            report carried no storage measurement for anyone: treated like NoRow.
                            A missing File Count column alone is never a feed gap.
        The row is read as Build-UserContext sets it (an object) or as the seat sweep sets it (a
        dictionary). A null context reads 'NoRow'. Never throws.
    #>
    param([AllowNull()] $Ctx)
    if ($null -eq $Ctx) { return 'NoRow' }
    $bytes = $Ctx.ODUsedBytes
    $files = $Ctx.ODFileCount
    if (($null -ne $bytes -and $bytes -gt 0) -or ($null -ne $files -and $files -gt 0)) { return 'Occupied' }
    $row = $Ctx.ODUsage
    if (-not $row) { return 'NoRow' }
    $bytesColumn = if ($row -is [System.Collections.IDictionary]) { $row.Contains('Storage Used (Byte)') } else { $null -ne $row.PSObject.Properties['Storage Used (Byte)'] }
    if (-not $bytesColumn) { return 'FeedGap' }
    # From here the bytes are 0 or unread. A null file count covers a blank cell, an invalid one and a missing column alike.
    if ($null -eq $bytes -or $null -eq $files) { return 'SeatUnmeasured' }
    return 'VerifiedEmpty'
}

function Get-LoaOneDriveSupplier {
    <#
    .SYNOPSIS
        Which of the given licences supplies OneDrive to the account, and how much:
        @{ State = 'Entitled' | 'Absent' | 'Unknown'; SupplierSku; CapacityBytes; CapacityIsFloor }.
    .DESCRIPTION
        Audit finding 26 (findings 27, 24, 38 and 39 read it too). The caller passes the licences
        to judge -- for a swap, the licences that STAY (the removed one and every licence an
        earlier card claims left out) plus the target -- so the answer is about entitlement, never
        about what the drive holds or was allocated.
          Entitled -- a licence whose own catalogue row carries a SharePoint plan (and whose
                      profile does not say 'None'), with at least one of those plans not
                      switched off ON THAT LICENCE; a plan the row carries only through another
                      (Get-LoaCarriedRowTokens) is off when its carrier is (-LicenseOffTokens,
                      the user's UserLicenseOffTokensMap entry; without it the flat
                      -DisabledPlans set, which takes the plan off every licence).
          Absent   -- every licence is known to supply none: a standalone Exchange Online plan,
                      a profile that says 'None', a row without a SharePoint plan, a supplier
                      whose plan is switched off, a Teams Rooms device licence.
          Unknown  -- no licence is Entitled and at least one cannot be placed (no row and no
                      statement, or no readable catalogue). Unknown never lets a saving through.
        CapacityBytes is [long] or $null: '2GB' = 2,147,483,648; '1TB' and '1TB+' =
        1,099,511,627,776 (the verified floor); any other label is $null (entitled, capacity not
        stated). CapacityIsFloor is $true for '1TB+': the licence allows AT LEAST that much. A
        floor is a safe reading for a licence that STAYS and never for the licence being REMOVED,
        whose real allowance may be larger: a caller sizing what a removal takes away must
        refuse a floor. Of several suppliers the LARGEST is returned, never a sum: overlapping
        allowances do not add up. The profile is read from the held spelling, then its capability
        alias; the row from the held spelling, then its canonical base. Never throws.
    #>
    param(
        [AllowNull()] [AllowEmptyCollection()] [string[]]$SkuList,
        [AllowNull()] $SkuData,
        [AllowNull()] $DisabledPlans,
        [AllowNull()] $LicenseOffTokens
    )
    $result = @{ State = 'Absent'; SupplierSku = $null; CapacityBytes = $null; CapacityIsFloor = $false }
    $floorLabels = @('1TB+')
    $capacityByLabel = @{ '2GB' = [long]2147483648; '1TB' = [long]1099511627776; '1TB+' = [long]1099511627776 }
    $mailboxOnlySkus = @('EXCHANGESTANDARD', 'EXCHANGEENTERPRISE', 'EXCHANGEDESKLESS')
    $sharePointTokens = @('SHAREPOINTDESKLESS', 'SHAREPOINTSTANDARD', 'SHAREPOINTENTERPRISE')
    $catalogue = $SkuData -is [System.Collections.IDictionary]
    $rows = if ($catalogue -and $SkuData['SuiteIncludes'] -is [System.Collections.IDictionary]) { $SkuData['SuiteIncludes'] } else { $null }
    $profiles = if ($catalogue -and $SkuData['PlanCapabilities'] -is [System.Collections.IDictionary]) { $SkuData['PlanCapabilities'] } else { $null }
    $aliases = if ($catalogue -and $SkuData['PlanCapabilityAliases'] -is [System.Collections.IDictionary]) { $SkuData['PlanCapabilityAliases'] } else { $null }
    $perLicence = $LicenseOffTokens -is [System.Collections.IDictionary]
    $unknown = $false
    foreach ($held in @($SkuList)) {
        if ([string]::IsNullOrWhiteSpace($held)) { continue }
        $sku = $held.Trim()
        if ($mailboxOnlySkus -contains $sku -or (Test-SkuIsTeamsRoomsLicense -Sku $sku)) { continue }
        if ($null -eq $rows -or $null -eq $profiles) { $unknown = $true; continue }
        $capsKey = if ($profiles.Contains($sku)) { $sku } elseif ($null -ne $aliases -and $aliases.Contains($sku)) { [string]$aliases[$sku] } else { '' }
        $caps = if ($capsKey -and $profiles.Contains($capsKey)) { $profiles[$capsKey] } else { $null }
        $label = if ($caps -is [System.Collections.IDictionary] -and $caps.Contains('OneDriveStorage')) { [string]$caps['OneDriveStorage'] } else { $null }
        if ($label -eq 'None') { continue }
        $row = $null
        if ($rows.Contains($sku)) { $row = $rows[$sku] }
        else {
            # An unreadable alias map is no reason to stop the card: the licence then has no row and reads Unknown below.
            $canonical = try { Resolve-SkuCanonicalBase -Sku $sku -SkuData $SkuData } catch { $sku }
            if ($canonical -and $canonical -ne $sku -and $rows.Contains($canonical)) { $row = $rows[$canonical] }
        }
        $ownPlans = @($row | Where-Object { $sharePointTokens -contains $_ })
        if ($ownPlans.Count -eq 0) {
            # A row without a SharePoint plan and no stated allowance supplies none; anything else cannot be placed.
            if ($null -eq $row -or $null -ne $label) { $unknown = $true }
            continue
        }
        $off = if ($perLicence) { if ($LicenseOffTokens.Contains($held)) { @($LicenseOffTokens[$held]) } else { @() } } else { @($DisabledPlans) }
        # SharePoint (Plan 1) coverage on an E3-class row rides on its Plan 2 plan: with the carrier off, the carried token is off too.
        $carried = Get-LoaCarriedRowTokens
        $livePlans = @($ownPlans | Where-Object { $off -notcontains $_ -and -not ($carried.ContainsKey($_) -and $ownPlans -contains $carried[$_] -and $off -contains $carried[$_]) })
        if ($livePlans.Count -eq 0) { continue }
        $capacity = if ($label -and $capacityByLabel.ContainsKey($label)) { $capacityByLabel[$label] } else { $null }
        if ($result.State -ne 'Entitled' -or ($null -ne $capacity -and ($null -eq $result.CapacityBytes -or $capacity -gt $result.CapacityBytes))) {
            $result.State = 'Entitled'; $result.SupplierSku = $held; $result.CapacityBytes = $capacity
            $result.CapacityIsFloor = ($null -ne $capacity -and $floorLabels -contains $label)
        }
    }
    if ($result.State -ne 'Entitled' -and $unknown) { $result.State = 'Unknown' }
    return $result
}

# Audit finding 24 (owner decision 6, 2026-12-03): on a partly licensed account, stored bytes alone warn only ABOVE
# this many raw bytes (100 MB). A positive file count warns whatever the size.
$script:LoaWorkloadDataByteThreshold = [long]104857600

function Get-LoaWorkloadOneDriveEvidence {
    <#
    .SYNOPSIS
        What a partly licensed account's OneDrive usage row shows for the workload-data advisory:
        @{ Kind = 'Count' | 'Bytes' | 'None'; CountUnmeasured = [bool] }.
    .DESCRIPTION
        Audit finding 24. Read from the raw ctx.ODFileCount and ctx.ODUsedBytes, never the rounded
        ODStorageMB (104,857,600 and 104,857,601 bytes both display as 100 MB).
          Count -- a positive file count. It warns even when the size reads 0 or was not read.
          Bytes -- no positive file count, and MORE than 104,857,600 stored bytes.
          None  -- anything else. CountUnmeasured is $true when a usage row matched, its file
                   count could not be read and the bytes did not warn: files cannot be ruled out,
                   and nothing shows an empty drive. No usage row is never unmeasured.
        Get-LoaOneDriveStorageState stays the reading for a decision that takes OneDrive away (256);
        its Occupied covers any positive byte, which this advisory deliberately does not.
        Never throws.
    #>
    param([AllowNull()] $Ctx)
    $result = @{ Kind = 'None'; CountUnmeasured = $false }
    if ($null -eq $Ctx) { return $result }
    $files = $Ctx.ODFileCount
    $bytes = $Ctx.ODUsedBytes
    if ($null -ne $files -and $files -gt 0) { $result.Kind = 'Count'; return $result }
    if ($null -ne $bytes -and $bytes -gt $script:LoaWorkloadDataByteThreshold) { $result.Kind = 'Bytes'; return $result }
    if ($Ctx.ODUsage -and $null -eq $files) { $result.CountUnmeasured = $true }
    return $result
}

function Get-LoaExchangeMailboxRight {
    <#
    .SYNOPSIS
        Whether one of the account's licences gives it an Exchange Online mailbox, read per
        licence: 'Entitled', 'Absent' or 'Unknown'.
    .DESCRIPTION
        Audit finding 24 (owner decision 3, 2026-12-03). ctx.HasExchangeEntitlement is
        account-wide and is left as it is (170, 210 and 280 read it): it reads a standalone
        Exchange plan as entitled even with its own plan switched off, because a held part
        number always stays in the effective set.
          Entitled -- ONE licence gives a mailbox (Get-SkuMailboxGrant 'Yes'), has a mailbox plan
                      token on its own slice (its part number and its own catalogue row) and has
                      no mailbox plan in its own switched-off set, under either spelling
                      (EXCHANGESTANDARD or EXCHANGE_S_STANDARD). A second licence with a live
                      plan counts, whatever is off on the first. The account-wide flag is never
                      read: another licence's calendar-only token can carry it.
          Absent   -- at least one held licence is DETERMINED and none is left open: the
                      catalogue shows it carries no mailbox plan (Get-SkuMailboxGrant 'No': a
                      suite row or capability profile without one), it is an archive add-on, or
                      its own mailbox plan is switched off on it. A price row or a "free"
                      classification alone determines nothing.
          Unknown  -- no licence is Entitled and something is not determined: no catalogue, no
                      licence to read, a licence whose contents the catalogue does not list, a
                      mailbox licence whose plan is under a spelling this function does not know
                      and is not switched off, or a mailbox plan in the flat switched-off set
                      without the per-licence entry that says on which licence (an inventory
                      from before the map).
        LIMIT: a held licence the tenant's subscription list does not describe gets no
        switched-off entry, so a plan switched off on it cannot be seen here.
        Never throws.
    #>
    param(
        [Parameter(Mandatory)] [AllowNull()] $Ctx,
        [Parameter(Mandatory)] [AllowNull()] $Tenant
    )
    if ($null -eq $Ctx -or -not ($Tenant -is [System.Collections.IDictionary])) { return 'Unknown' }
    $skuData = if ($Tenant.Contains('SkuData')) { $Tenant['SkuData'] } else { $null }
    if (-not ($skuData -is [System.Collections.IDictionary])) { return 'Unknown' }
    $suiteRows = if ($skuData.Contains('SuiteIncludes')) { $skuData['SuiteIncludes'] } else { $null }
    $mailboxTokens = @('EXCHANGESTANDARD', 'EXCHANGEENTERPRISE', 'EXCHANGEDESKLESS', 'EXCHANGE_S_DESKLESS')
    # The service-plan spelling of a mailbox plan, as a tenant reports it (EXCHANGE_S_STANDARD_GOV included).
    # EXCHANGE_S_FOUNDATION and EXCHANGE_S_ARCHIVE are not mailbox plans.
    $mailboxPlanNamePattern = '^EXCHANGE_S_(STANDARD|ENTERPRISE|DESKLESS)'
    $archiveOnlySkus = @('EXCHANGEARCHIVE', 'EXCHANGEARCHIVE_ADDON')
    $isMailboxPlan = { param($name) ($mailboxTokens -contains "$name") -or ("$name" -match $mailboxPlanNamePattern) }
    $entry = Get-LoaUserLicenseOffEntry -Ctx $Ctx -Tenant $Tenant
    $unknown = $false
    $determined = $false
    $live = $false
    foreach ($held in @($Ctx.SkuList)) {
        if ([string]::IsNullOrWhiteSpace([string]$held)) { continue }
        $sku = ("$held" -replace '[\u200B\uFEFF]', '').Trim()
        if ($archiveOnlySkus -contains $sku) { $determined = $true; continue }
        $grant = Get-SkuMailboxGrant -Sku $sku -SkuData $skuData
        if ($grant -eq 'No') { $determined = $true; continue }
        if ($grant -ne 'Yes') { $unknown = $true; continue }
        $own = @{}
        if ($null -ne $entry -and $entry.Contains($sku)) { $own[$sku] = $entry[$sku] }
        if ($own.Count -gt 0 -and @($own[$sku] | Where-Object { & $isMailboxPlan $_ }).Count -gt 0) { $determined = $true; continue }
        # This licence's own contribution, the way Get-LoaLicenseEffectiveSet builds it; with nothing off it is
        # the part number and its own row.
        $slice = Get-LoaEffectiveSkuSet -SkuList @($sku) -SuiteIncludes $suiteRows -LicenseOffTokens $own
        if ($null -ne $slice -and @($mailboxTokens | Where-Object { $slice.Contains($_) }).Count -gt 0) { $live = $true; continue }
        # A mailbox licence with nothing of its own mailbox plan switched off, whose plan is not under a known token.
        $unknown = $true
    }
    if ($live) {
        if ($null -ne $entry) { return 'Entitled' }
        $upn = ([string]$Ctx.UPN).Trim()
        $flatOff = if ($upn -and $Tenant.Contains('UserDisabledPlansMap') -and
                       ($Tenant['UserDisabledPlansMap'] -is [System.Collections.IDictionary]) -and
                       $Tenant['UserDisabledPlansMap'].Contains($upn)) { @($Tenant['UserDisabledPlansMap'][$upn]) } else { @() }
        # A mailbox plan is off somewhere and no entry says on which licence.
        if (@($flatOff | Where-Object { & $isMailboxPlan $_ }).Count -gt 0) { return 'Unknown' }
        return 'Entitled'
    }
    if ($unknown -or -not $determined) { return 'Unknown' }
    return 'Absent'
}

# Owner decision 2026-12-14 (card 265): stored mail above 100 MiB holds a change that would leave no mailbox.
$script:LoaIdleMailboxMaxBytes = [long]104857600

# What the primary mailbox of each standalone Exchange Online plan holds.
$script:LoaExchangePlanMailboxBytes = @{ EXCHANGESTANDARD = [long]50GB; EXCHANGEENTERPRISE = [long]100GB }

function Test-LoaArchiveInUse {
    param([Parameter(Mandatory)] $Ctx)
    return [bool]($Ctx.HasArchiveMailbox -eq $true -or "$($Ctx.ArchiveStatus)" -eq 'Active' -or
        $Ctx.HasCrossPremisesArchive -eq $true -or $Ctx.AutoExpandingArchive -eq $true)
}

function Get-LoaStoredMailByteCount {
    # The byte count of the mailbox usage row, or $null where it was not read.
    param([Parameter(Mandatory)] $Ctx)
    if (-not $Ctx.Mailbox) { return $null }
    return (ConvertTo-LoaWholeNumber $Ctx.Mailbox.'Storage Used (Byte)')
}

# Audit finding 10. What a protocol cell of the email app usage report holds where the protocol was not used. The
# report writes the date of the last use, or leaves the cell blank; the other three values come from older exports.
$script:LoaMailProtocolUnusedValues = @('', 'False', '0', 'No')
$script:LoaMailProtocolColumns = @{ IMAP4 = 'IMAP4 App'; POP3 = 'POP3 App'; SMTP = 'SMTP App' }
$script:LoaFullExchangePlanTokens = @('EXCHANGESTANDARD', 'EXCHANGEENTERPRISE')
$script:LoaEmailAppFeedOpaque = @{ Lookup = $null; Value = $false }

function Test-LoaMailProtocolValueUsed {
    <#
    .SYNOPSIS
        THE reading of one protocol cell: anything but blank, False, 0 or No says the protocol was used.
    #>
    param([AllowNull()] $Value)
    return ("$Value".Trim() -notin $script:LoaMailProtocolUnusedValues)
}

function Test-LoaEmailAppFeedOpaque {
    # $true where the email app usage report has rows and none is keyed by an address (concealed names): no account
    # can be matched to its row. An empty report is not opaque. Asked once per lookup table.
    param([AllowNull()] $Tenant)
    $lookups = if ($Tenant -is [System.Collections.IDictionary] -and $Tenant.Contains('Lookups')) { $Tenant['Lookups'] } else { $null }
    $feed = if ($lookups -is [System.Collections.IDictionary] -and $lookups.Contains('EmailApp')) { $lookups['EmailApp'] } else { $null }
    if (-not ($feed -is [System.Collections.IDictionary]) -or $feed.Count -eq 0) { return $false }
    if ([object]::ReferenceEquals($script:LoaEmailAppFeedOpaque.Lookup, $feed)) { return $script:LoaEmailAppFeedOpaque.Value }
    $opaque = $true
    foreach ($key in $feed.Keys) { if ("$key".Contains('@')) { $opaque = $false; break } }
    $script:LoaEmailAppFeedOpaque = @{ Lookup = $feed; Value = $opaque }
    return $opaque
}

function Get-LoaMailProtocolReading {
    <#
    .SYNOPSIS
        What the email app usage report says about one protocol (IMAP4, POP3 or SMTP) for this account:
        'Used', 'NotUsed', 'NoRow', 'NoColumn', 'Unread' or 'Opaque'.
    .DESCRIPTION
        Audit finding 10. The one reading for 080, 081 and 205.
          Used     -- the account's row holds a date or another affirmative value. Kept whatever the report token
                      says: a positive is a lower bound.
          Unread   -- the report was not collected this run.
          Opaque   -- the report was collected but its rows are not keyed by an address, so no row can be matched.
          NoRow    -- the report was collected and joined, and holds no row for this account.
          NoColumn -- the account's row has no column for the protocol.
          NotUsed  -- the row's cell is blank, False, 0 or No.
        Only 'Used' may hold a booking back. 'Unread', 'Opaque' and 'NoColumn' keep the booking with a disclosure,
        'NoRow' keeps it as it is.
    #>
    param(
        [Parameter(Mandatory)] [AllowNull()] $Ctx,
        [AllowNull()] $Tenant,
        [Parameter(Mandatory)] [ValidateSet('IMAP4', 'POP3', 'SMTP')] [string]$Protocol
    )
    $column = $script:LoaMailProtocolColumns[$Protocol]
    $row = if ($null -ne $Ctx) { $Ctx.EmailApp } else { $null }
    $hasColumn = $false
    if ($row -is [System.Collections.IDictionary]) { $hasColumn = $row.Contains($column) }
    elseif ($null -ne $row) { $hasColumn = $null -ne $row.PSObject.Properties[$column] }
    if ($hasColumn -and (Test-LoaMailProtocolValueUsed $row.$column)) { return 'Used' }
    $collected = ($Tenant -is [System.Collections.IDictionary]) -and $Tenant.Contains('AvailableData') -and
                 (@($Tenant['AvailableData']) -contains 'EmailAppUsageData')
    if (-not $collected) { return 'Unread' }
    if ($null -eq $row) {
        if (Test-LoaEmailAppFeedOpaque -Tenant $Tenant) { return 'Opaque' }
        return 'NoRow'
    }
    if (-not $hasColumn) { return 'NoColumn' }
    return 'NotUsed'
}

function Test-LoaSkuCarriesFullExchange {
    <#
    .SYNOPSIS
        Whether a license's own catalogue row carries Exchange Online Plan 1 or Plan 2 (a mailbox with IMAP and POP
        access). A kiosk mailbox does not count. Unknown reads $false.
    #>
    param([AllowNull()][AllowEmptyString()][string]$Sku, [AllowNull()] $SkuData)
    if ([string]::IsNullOrWhiteSpace($Sku) -or -not ($SkuData -is [System.Collections.IDictionary])) { return $false }
    $rows = if ($SkuData.Contains('SuiteIncludes')) { $SkuData['SuiteIncludes'] } else { $null }
    $clean = ($Sku -replace '[\u200B\uFEFF]', '').Trim()
    $names = [System.Collections.Generic.List[string]]::new()
    $names.Add($clean)
    $hasRow = ($rows -is [System.Collections.IDictionary]) -and $rows.Contains($clean)
    if (-not $hasRow -and $clean -notin $script:LoaFullExchangePlanTokens) {
        $canonical = Resolve-SkuCanonicalBase -Sku $clean -SkuData $SkuData
        if ($canonical -and $canonical -ne $clean) { $names.Add([string]$canonical) }
    }
    foreach ($name in $names) {
        $slice = Get-LoaEffectiveSkuSet -SkuList @($name) -SuiteIncludes $rows
        if ($null -ne $slice -and @($script:LoaFullExchangePlanTokens | Where-Object { $slice.Contains($_) }).Count -gt 0) { return $true }
    }
    return $false
}

function Test-LoaFullExchangeRemains {
    <#
    .SYNOPSIS
        Whether a license that stays on the account after a change still gives it Exchange Online Plan 1 or Plan 2.
    .DESCRIPTION
        Audit finding 10. Read per license, the way Get-LoaExchangeMailboxRight does. Not counted: a removed
        license, a license an earlier booked card already takes, a license whose own Exchange plan is switched
        off, and a Teams Rooms license on an account that is not a room. A survivor RELEASES a booking, so
        anything unknown reads $false: no catalogue, or a mailbox plan switched off without the entry that says
        on which license.
    #>
    param(
        [Parameter(Mandatory)] [AllowNull()] $Ctx,
        [AllowNull()] $Tenant,
        [AllowNull()] $PriorResults,
        [AllowEmptyCollection()][string[]]$RemovedSkus = @()
    )
    if ($null -eq $Ctx -or -not ($Tenant -is [System.Collections.IDictionary])) { return $false }
    $skuData = if ($Tenant.Contains('SkuData')) { $Tenant['SkuData'] } else { $null }
    if (-not ($skuData -is [System.Collections.IDictionary])) { return $false }
    $rows = if ($skuData.Contains('SuiteIncludes')) { $skuData['SuiteIncludes'] } else { $null }
    $fullPlanPattern = '^EXCHANGE_S_(STANDARD|ENTERPRISE)'
    $isFullPlan = { param($name) ($script:LoaFullExchangePlanTokens -contains "$name") -or ("$name" -match $fullPlanPattern) }
    $entry = Get-LoaUserLicenseOffEntry -Ctx $Ctx -Tenant $Tenant
    if ($null -eq $entry) {
        $upn = ([string]$Ctx.UPN).Trim()
        $flatOff = if ($upn -and $Tenant.Contains('UserDisabledPlansMap') -and
                       ($Tenant['UserDisabledPlansMap'] -is [System.Collections.IDictionary]) -and
                       $Tenant['UserDisabledPlansMap'].Contains($upn)) { @($Tenant['UserDisabledPlansMap'][$upn]) } else { @() }
        if (@($flatOff | Where-Object { & $isFullPlan $_ }).Count -gt 0) { return $false }
    }
    # Assigned before use: the helper returns the set behind a unary comma.
    $claimed = if ($null -ne $PriorResults) { Get-PriorClaimedSkus -PriorResults $PriorResults } else { @() }
    $removed = @($RemovedSkus | ForEach-Object { ("$_" -replace '[\u200B\uFEFF]', '').Trim() })
    foreach ($held in @($Ctx.SkuList)) {
        if ([string]::IsNullOrWhiteSpace([string]$held)) { continue }
        $sku = ("$held" -replace '[\u200B\uFEFF]', '').Trim()
        if ($removed -contains $sku -or @($claimed) -contains $sku) { continue }
        if ($Ctx.IsRoomOrEquipment -ne $true -and (Test-SkuIsTeamsRoomsLicense -Sku $sku)) { continue }
        $own = @{}
        if ($null -ne $entry -and $entry.Contains($sku)) { $own[$sku] = $entry[$sku] }
        if ($own.Count -gt 0 -and @($own[$sku] | Where-Object { & $isFullPlan $_ }).Count -gt 0) { continue }
        $slice = Get-LoaEffectiveSkuSet -SkuList @($sku) -SuiteIncludes $rows -LicenseOffTokens $own
        if ($null -ne $slice -and @($script:LoaFullExchangePlanTokens | Where-Object { $slice.Contains($_) }).Count -gt 0) { return $true }
    }
    return $false
}

function Get-LoaMailProtocolMoveGate {
    <#
    .SYNOPSIS
        Whether a move to a smaller plan would take away IMAP (or, on a plan without a mailbox, POP) access the
        email app usage report shows in use: @{ Blocked; Reading; Protocols; Note; Disclosure }.
    .DESCRIPTION
        Audit finding 10, asked by 080 and 081 for the target they selected.
          - A target that itself carries Exchange Online Plan 1 or 2 loses nothing: not blocked, no disclosure.
          - Blocked only on a 'Used' reading with no full Exchange plan left on the account
            (Test-LoaFullExchangeRemains). IMAP is asked for every target; POP only for a target that gives no
            mailbox at all (a kiosk mailbox keeps POP).
          - IMAP 'Unread', 'Opaque' or 'NoColumn' with no full Exchange plan left: not blocked, and Disclosure
            holds the one sentence the card adds. 'NoRow' and 'NotUsed' change nothing.
        Note and Disclosure start with a space and end with a full stop.
    #>
    param(
        [Parameter(Mandatory)] [AllowNull()] $Ctx,
        [AllowNull()] $Tenant,
        [AllowNull()] $PriorResults,
        [AllowEmptyCollection()][string[]]$RemovedSkus = @(),
        [AllowEmptyCollection()][string[]]$TargetSkus = @()
    )
    $gate = @{ Blocked = $false; Reading = 'NotUsed'; Protocols = [string[]]@(); Note = ''; Disclosure = '' }
    $skuData = if ($Tenant -is [System.Collections.IDictionary] -and $Tenant.Contains('SkuData')) { $Tenant['SkuData'] } else { $null }
    $targets = @($TargetSkus | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) })
    if (@($targets | Where-Object { Test-LoaSkuCarriesFullExchange -Sku $_ -SkuData $skuData }).Count -gt 0) { return $gate }
    $gate.Reading = Get-LoaMailProtocolReading -Ctx $Ctx -Tenant $Tenant -Protocol IMAP4
    $used = [System.Collections.Generic.List[string]]::new()
    if ($gate.Reading -eq 'Used') { $used.Add('IMAP') }
    $targetHasMailbox = @($targets | Where-Object { (Get-SkuMailboxGrant -Sku $_ -SkuData $skuData) -eq 'Yes' }).Count -gt 0
    if (-not $targetHasMailbox -and (Get-LoaMailProtocolReading -Ctx $Ctx -Tenant $Tenant -Protocol POP3) -eq 'Used') { $used.Add('POP') }
    $unread = $gate.Reading -in @('Unread', 'Opaque', 'NoColumn')
    if ($used.Count -eq 0 -and -not $unread) { return $gate }
    if (Test-LoaFullExchangeRemains -Ctx $Ctx -Tenant $Tenant -PriorResults $PriorResults -RemovedSkus $RemovedSkus) { return $gate }
    if ($used.Count -gt 0) {
        $gate.Blocked = $true
        $gate.Protocols = [string[]]$used.ToArray()
        $gate.Note = " The email app usage report shows $($used -join ' and ') access to this mailbox, which the smaller plan does not include, and no license that would remain on the account keeps an Exchange Online Plan 1 or Plan 2 mailbox."
        return $gate
    }
    $why = switch ($gate.Reading) {
        'Opaque'   { 'the email app usage report could not be matched to accounts' }
        'NoColumn' { 'the email app usage report has no IMAP column' }
        default    { 'the email app usage report was not collected' }
    }
    $gate.Disclosure = " IMAP use could not be checked this run ($why). The smaller plan does not include IMAP access, so confirm no IMAP client is in use before any change."
    return $gate
}

function Get-LoaMailboxNeed {
    <#
    .SYNOPSIS
        Why an account's mailbox may still be needed, before a change that removes its mailbox entitlement.
    .DESCRIPTION
        OWNER DECISION 2026-12-14 (card 265): zero email activity does not show that a mailbox can go. Each of these
        is a reason on its own: the Exchange data was not read (ExoUnread); no measured zero for sends, receives and
        reads (EmailUnmeasured); forwarding (Forwarding); an active archive (Archive); stored mail above 100 MiB
        (StoredMail) or its size not read (SizeUnread); POP3, IMAP or SMTP use (BasicProtocols) or no email app
        report (ProtocolsUnread); a service account name (ServiceAccount). An empty list does not show that the
        mailbox can go, so the card still asks for a manual check.
        HasMailbox is $false only where the data was read and shows no mailbox at all: the mailbox plan is off,
        there is no mailbox record or usage row, no archive and no forwarding. Reasons is then empty.
    .OUTPUTS
        @{ HasMailbox; EmailMeasuredZero; Reasons } -- Reasons holds the codes above, in that order.
    #>
    param(
        [Parameter(Mandatory)] $Ctx,
        [Parameter(Mandatory)] $Tenant
    )
    $emailZero = (Get-LoaMailCountReading -Ctx $Ctx).AllZero
    # A tenant context that does not say Exchange Online was connected has not read it (the shared helper's older default is the other way).
    $exoRead = $Tenant.ContainsKey('ExoConnected') -and (Test-ExoDataVerified -Tenant $Tenant -Ctx $Ctx)
    $forwarding = -not [string]::IsNullOrWhiteSpace([string]$Ctx.ForwardingTarget)
    $archive = Test-LoaArchiveInUse -Ctx $Ctx
    if ($exoRead -and -not $forwarding -and -not $archive -and -not $Ctx.Mailbox -and -not "$($Ctx.MailboxType)".Trim() -and
        (Get-LoaExchangeMailboxRight -Ctx $Ctx -Tenant $Tenant) -eq 'Absent') {
        return @{ HasMailbox = $false; EmailMeasuredZero = $emailZero; Reasons = [string[]]@() }
    }
    $reasons = [System.Collections.Generic.List[string]]::new()
    if (-not $exoRead) { $reasons.Add('ExoUnread') }
    if (-not $emailZero) { $reasons.Add('EmailUnmeasured') }
    if ($forwarding) { $reasons.Add('Forwarding') }
    if ($archive) { $reasons.Add('Archive') }
    $bytes = Get-LoaStoredMailByteCount -Ctx $Ctx
    if ($null -eq $bytes) { $reasons.Add('SizeUnread') }
    elseif ($bytes -gt $script:LoaIdleMailboxMaxBytes) { $reasons.Add('StoredMail') }
    # The report leaves an unused protocol blank. An account absent from a downloaded report does not hold on it.
    if ('EmailAppUsageData' -notin @($Tenant.AvailableData)) { $reasons.Add('ProtocolsUnread') }
    elseif ($Ctx.EmailApp -and @('POP3 App', 'IMAP4 App', 'SMTP App' | Where-Object { Test-LoaMailProtocolValueUsed $Ctx.EmailApp.$_ }).Count -gt 0) {
        $reasons.Add('BasicProtocols')
    }
    if (Test-LoaServiceAccount -Ctx $Ctx -IgnoreAdminNames) { $reasons.Add('ServiceAccount') }
    return @{ HasMailbox = $true; EmailMeasuredZero = $emailZero; Reasons = [string[]]$reasons.ToArray() }
}

function Test-LoaPlanHoldsMailbox {
    <#
    .SYNOPSIS
        Whether a standalone Exchange Online plan can hold this account's stored mail and active archive.
    .DESCRIPTION
        $false unless the stored mail size was read and fits (50 GB on Plan 1, 100 GB on Plan 2). With an active
        archive the archive size must also be read and fit the plan's own archive entitlement. An archive beside an
        on-premises mailbox is not judged. An auto-expanding archive is carried by a Plan 2 whatever its size, and by
        nothing else (owner ruling 2026-12-15): the collector reads an archive's size only where auto-expansion is off,
        so an auto-expanding archive has none here. A missing size never means auto-expansion (a failed read and
        organization-wide auto-expansion leave it blank too): only the mailbox's own flag does, so an active archive with
        no size and no flag answers $false. Where the archive rides on an expanded entitlement (a Plan 2, sized
        or auto-expanding) that plan must have its OWN archive plan on, which only the per-license switched-off map shows
        (the per-user set reads the archive as on while another license provides it); without that map nothing is shown
        and the answer is $false. Plan 1's native 50 GB archive is part of its mailbox plan and is judged on size alone,
        once the per-user switched-off set is there: without that set the entitlement is unknown and the answer is $false.
    #>
    param(
        [Parameter(Mandatory)] $Ctx,
        [Parameter(Mandatory)] $Tenant,
        [Parameter(Mandatory)][string]$Sku
    )
    $limit = $script:LoaExchangePlanMailboxBytes[$Sku]
    $bytes = Get-LoaStoredMailByteCount -Ctx $Ctx
    if (-not $limit -or $null -eq $bytes -or $bytes -gt $limit) { return $false }
    if (-not (Test-LoaArchiveInUse -Ctx $Ctx)) { return $true }
    if ($Ctx.HasCrossPremisesArchive -eq $true) { return $false }
    $autoExpanding = $Ctx.AutoExpandingArchive -eq $true
    if (-not $autoExpanding -and $null -eq $Ctx.ArchiveSizeMB) { return $false }
    $entitlement = Get-RetainedArchiveEntitlement -Ctx $Ctx -Tenant $Tenant -RetainedSkus @($Sku) -SkuData $Tenant.SkuData
    $ownArchiveOn = $Tenant -is [System.Collections.IDictionary] -and $Tenant.Contains('UserLicenseOffTokensMap') -and
        $Tenant['UserLicenseOffTokensMap'] -is [System.Collections.IDictionary] -and
        -not (Test-LicenseArchivePlanOff -Ctx $Ctx -Tenant $Tenant -Sku $Sku)
    if ($autoExpanding) { return ($entitlement.State -eq 'Expanded' -and $entitlement.HasPlan2 -and $ownArchiveOn) }
    if ($entitlement.State -eq 'Expanded') { return ($ownArchiveOn -and ([decimal]$Ctx.ArchiveSizeMB -le $entitlement.InitialLimitMB)) }
    if ($entitlement.State -ne 'Native50') { return $false }
    return [decimal]$Ctx.ArchiveSizeMB -le $entitlement.NativeLimitMB
}

# Audit finding 24: run-level counts the orchestrator logs once after the per-user loop. Module state, like
# ScenarioEngine's error total: scenarios run one user at a time.
$script:LoaWorkloadDataDiagnostics = @{ OneDriveCountUnmeasured = 0; SharedResourceOneDriveWarnings = 0 }

function Clear-LoaWorkloadDataDiagnostic {
    param()
    $script:LoaWorkloadDataDiagnostics = @{ OneDriveCountUnmeasured = 0; SharedResourceOneDriveWarnings = 0 }
}

function Add-LoaWorkloadDataDiagnostic {
    # OneDriveCountUnmeasured: a partly licensed account without the OneDrive right whose file count could not be
    # read and whose bytes did not warn. SharedResourceOneDriveWarnings: an unlicensed shared mailbox or room that
    # now gets the OneDrive-only warning (owner decision 1: counted apart, these were silent before).
    param([Parameter(Mandatory)][ValidateSet('OneDriveCountUnmeasured', 'SharedResourceOneDriveWarnings')][string]$Name)
    $script:LoaWorkloadDataDiagnostics[$Name] = [int]$script:LoaWorkloadDataDiagnostics[$Name] + 1
}

function Get-LoaWorkloadDataDiagnostic {
    return @{
        OneDriveCountUnmeasured        = [int]$script:LoaWorkloadDataDiagnostics.OneDriveCountUnmeasured
        SharedResourceOneDriveWarnings = [int]$script:LoaWorkloadDataDiagnostics.SharedResourceOneDriveWarnings
    }
}

function Get-LoaOneDriveFitAfterSwap {
    <#
    .SYNOPSIS
        Whether the account's stored OneDrive data is shown to fit what remains after a suite
        swap: @{ Outcome = 'Fits' | 'Unverified' | 'Blocked'; ExcessMeasured; Sentence;
        SupplierSku; CapacityBytes }.
    .DESCRIPTION
        Audit finding 27 (owner decisions of 2026-12-03). THE one reading for the Office E3 to
        E1 routes (190 and 255). It decides on the raw ctx.ODUsedBytes alone -- never the
        rounded ODStorageMB and never the file count (the question is whether the data fits,
        not whether the drive is empty; Get-LoaOneDriveStorageState answers that one for 256).
          Fits       -- measured bytes that fit: a measured zero (nothing to hold), or bytes at
                        or below the LARGEST stated allowance among the licences that stay and
                        the target. Equal fits; one byte more does not. Allowances are never
                        added up, and an allowance that is not stated cannot justify a booking.
                        A "1 TB or more" licence that stays counts as its verified 1 TB.
          Unverified -- no usage row for the account, or a row without the bytes column: no
                        measurement exists, the caller KEEPS its booking and prints Sentence.
          Blocked    -- the row carries the bytes column and this account's value is blank or
                        malformed, or the measured bytes are not shown to fit: the caller
                        books nothing (Review) and prints Sentence.
        Sentence is one of the two owner-approved sentences, or '' for Fits. The second one
        ("exceeds E1's standard 1 TB allowance") is used only when ExcessMeasured: measured
        bytes above 1,099,511,627,776. Every other open state uses the first.
        The stay pool is -SurvivorPool less every entry spelled like -RemovedSku; it is read
        with the user's switched-off plans (per licence where the map exists). The target is
        a NEW assignment and is read with nothing switched off. The allowance is the
        catalogue's standard one, not the quota configured for the account (finding 38).
        Never throws: any failure reads Blocked with the first sentence.
    #>
    param(
        [AllowNull()] $Ctx,
        [AllowNull()] $Tenant,
        [AllowNull()] [AllowEmptyCollection()] [string[]]$SurvivorPool,
        [AllowNull()] [AllowEmptyString()] [string]$RemovedSku,
        [AllowNull()] [AllowEmptyString()] [string]$TargetSku
    )
    $unverifiedSentence = 'OneDrive storage could not be verified for this account.'
    $excessSentence = "This account's stored OneDrive data exceeds E1's standard 1 TB allowance; verify that sufficient OneDrive capacity will remain before downgrading."
    $standardAllowance = [long]1099511627776
    $result = @{ Outcome = 'Unverified'; ExcessMeasured = $false; Sentence = $unverifiedSentence; SupplierSku = $null; CapacityBytes = $null }
    try {
        if ($null -eq $Ctx) { return $result }
        $bytes = $Ctx.ODUsedBytes
        if ($null -eq $bytes) {
            $row = $Ctx.ODUsage
            if (-not $row) { return $result }
            $bytesColumn = if ($row -is [System.Collections.IDictionary]) { $row.Contains('Storage Used (Byte)') } else { $null -ne $row.PSObject.Properties['Storage Used (Byte)'] }
            # The column exists and this account's value could not be read: stored data cannot be shown to fit.
            if ($bytesColumn) { $result.Outcome = 'Blocked' }
            return $result
        }
        $bytes = [long]$bytes
        if ($bytes -eq 0) { $result.Outcome = 'Fits'; $result.Sentence = ''; return $result }
        $skuData = if ($Tenant -is [System.Collections.IDictionary] -and $Tenant.Contains('SkuData')) { $Tenant['SkuData'] } else { $null }
        $upn = [string]$Ctx.UPN
        $flatOff = if ($upn -and $Tenant -is [System.Collections.IDictionary] -and $Tenant.Contains('UserDisabledPlansMap') -and
                       $Tenant['UserDisabledPlansMap'] -is [System.Collections.IDictionary] -and $Tenant['UserDisabledPlansMap'].Contains($upn)) { $Tenant['UserDisabledPlansMap'][$upn] } else { $null }
        $licenceOff = Get-LoaUserLicenseOffEntry -Ctx $Ctx -Tenant $Tenant
        $stay = [System.Collections.Generic.List[string]]::new()
        foreach ($held in @($SurvivorPool)) {
            if ([string]::IsNullOrWhiteSpace($held) -or $held -eq $RemovedSku) { continue }
            [void]$stay.Add($held)
        }
        $kept = Get-LoaOneDriveSupplier -SkuList $stay -SkuData $skuData -DisabledPlans $flatOff -LicenseOffTokens $licenceOff
        $new = if ([string]::IsNullOrWhiteSpace($TargetSku)) { $null } else { Get-LoaOneDriveSupplier -SkuList @($TargetSku) -SkuData $skuData -DisabledPlans $null -LicenseOffTokens $null }
        # The largest stated allowance of the two readings, never their sum.
        foreach ($supplier in @($kept, $new)) {
            if ($null -eq $supplier -or $supplier.State -ne 'Entitled' -or $null -eq $supplier.CapacityBytes) { continue }
            if ($null -eq $result.CapacityBytes -or $supplier.CapacityBytes -gt $result.CapacityBytes) {
                $result.CapacityBytes = [long]$supplier.CapacityBytes; $result.SupplierSku = $supplier.SupplierSku
            }
        }
        if ($null -ne $result.CapacityBytes -and $bytes -le $result.CapacityBytes) {
            $result.Outcome = 'Fits'; $result.Sentence = ''
            return $result
        }
        $result.Outcome = 'Blocked'
        if ($bytes -gt $standardAllowance) { $result.ExcessMeasured = $true; $result.Sentence = $excessSentence }
        return $result
    } catch {
        return @{ Outcome = 'Blocked'; ExcessMeasured = $false; Sentence = $unverifiedSentence; SupplierSku = $null; CapacityBytes = $null }
    }
}

function Test-SharedMbxConversionClaimed {
    <#
    .SYNOPSIS
        True when 040-Dormant or 030-NeverSignedIn has already claimed this seat for
        conversion to an unlicensed shared mailbox (SHARED_MBX_CANDIDATE), so a
        downstream downgrade or swap of the same license must defer.
    .DESCRIPTION
        040/030 emit SHARED_MBX_CANDIDATE *instead of* the DORMANT / NEVER_SIGNED_IN
        parents that every dormancy defer list names, so a scenario keying on those
        parents never sees the claim. The candidate card's advice is "convert the mailbox
        and take the license away"; a downgrade or swap of that same license beside it is
        two mutually exclusive remedies summed on one seat.

        TWO READINGS, and picking the wrong one costs real money in opposite directions.

        DEFAULT -- SAVINGS-AWARE: a candidate is a claim when it books Savings -gt 0
        (and is not blocked), or when it is held over recent Copilot use (below). This is the repo's class-(a) rule, "a blocked or hedged prior
        is not a claim", and it is the reading every consumer wants unless it has a specific
        conflict with the conversion. 040/030 zero the figure on their PSTN-unmeasured hedge
        -- the seat holds a telephony licence and the call log was never collected, so the
        card says the conversion cannot be costed yet. Treating that as a claim silenced
        EVERY money alternative on the seat and booked 0 with an empty breakdown, across
        every telephony-bearing receive-only dormant mailbox on every tenant without
        CallRecords consent. The E3-to-E1 downgrade and the idle add-on reclaim are SAFE on
        exactly that shape (they keep the phone licence), and a hedged candidate books
        nothing, so there is no double count to prevent.

        HELD OVER RECENT COPILOT USE (Metadata.CopilotUseHeld, audit finding 31): a claim under both readings above although it books
        nothing. The account is under review, and a smaller plan read off its quiet mailbox would contradict the held card.
        Set-LoaCopilotUseHold takes ConversionBlocked off such a card, so the BLOCKED rule below does not apply to it.
        -ExceptCopilotHeld leaves this rule out; only Test-FullCostRemovalClaimed passes it. A held DORMANT or NEVER_SIGNED_IN card
        is no claim there either, so its consumers speak beside all of 030's and 040's held cards alike.

        -IncludeHedged -- STAMP-AWARE: a candidate is a claim unless it carries
        Metadata.ConversionBlocked, whatever it books. Only for a consumer whose own remedy
        conflicts with the unresolved telephony question rather than merely coexisting with
        it: 090-TeamsUnbundling (a no-Teams swap is the one change that cannot be offered
        while "is there a live phone line here" is open), 260-BizPremiumSecurityWaste, and
        256-ExoOnlyDowngrade (a standalone-Exchange swap strips Teams the same way; it joined
        in the 2026-09-03 sweep). PR #249 decided this reading for the first two; those three
        are its only consumers and it stays exactly there.

        BLOCKED excludes under BOTH readings (040:~794 / 030:~730, where an archive or an
        oversize mailbox means the free unlicensed path does not exist and the licence is
        KEPT) -- there a downgrade or swap is the live alternative, not a contradiction.

        Property-guarded on Metadata exactly like Test-AnyFullRemovalClaimed, so a
        PSCustomObject prior or a trimmed fixture without the property reads as "no
        stamp" -- i.e. as a claim, the conservative direction for a suppression guard.

        Extracted from the byte-identical inline copies in 090-TeamsUnbundling and
        260-BizPremiumSecurityWaste (PR #249), following the Test-DisabledForRemoval /
        Test-SkuClaimedByPrior pattern: a private copy of a single-claimant predicate is
        the drift that hid BF-008.
    #>
    param($priorResults, [switch]$IncludeHedged, [switch]$ExceptCopilotHeld)
    if ($null -eq $priorResults -or -not $priorResults.ContainsKey('SHARED_MBX_CANDIDATE')) { return $false }
    $smcHedgedCounts = [bool]$IncludeHedged
    $smcHeldCounts = -not $ExceptCopilotHeld
    return (@($priorResults['SHARED_MBX_CANDIDATE'] | Where-Object {
        $mdProp = $_.PSObject.Properties['Metadata']
        $smcBlocked = ($mdProp -and ($mdProp.Value -is [System.Collections.IDictionary]) -and
                       $mdProp.Value.ContainsKey('ConversionBlocked') -and $mdProp.Value['ConversionBlocked'] -eq $true)
        $smcCopilotHeld = $mdProp -and ($mdProp.Value -is [System.Collections.IDictionary]) -and $mdProp.Value['CopilotUseHeld'] -eq $true
        (-not $smcBlocked) -and ($smcHedgedCounts -or $_.Savings -gt 0 -or ($smcHeldCounts -and $smcCopilotHeld))
    }).Count -gt 0)
}

function Test-LegacyServiceReplacementBooked {
    <#
    .SYNOPSIS
        True when 130-LegacyServiceAccount has BOOKED its whole-stack replacement for this
        seat (a LEGACY_SERVICE card with Savings -gt 0), so a later right-sizer must stand down.
    .DESCRIPTION
        130 proposes replacing the account's WHOLE licence stack with one Exchange Online plan
        (Plan 1, or Plan 2 where a hold, an auto-expanding archive or the mailbox size rules
        Plan 1 out) and books the stack less that plan. A later card that books its own change
        to a licence inside that stack -- an E3 -> E1 or Business Premium -> Business Standard
        downgrade, an E5 voice-edition swap, a bundle consolidation, an Entra P2 -> P1 or suite
        overlap reclaim, an add-on removal, a Cloud PC, Power BI, Visio or per-device Intune
        reclaim -- books euros the replacement already counts, and its advice is moot once the
        stack is replaced. (135's forwarding-mailbox card is the exception: it stays visible beside
        the replacement and books what the earlier cards leave of the licence, since the Mail
        Contact route frees the Exchange plan 130 keeps as well -- owner ruling 2026-10-03; it reads
        this predicate only for its wording, and LEGACY_SERVICE's presence for its caveat.) Measured on master 8d15ced (2026-10-02): 952
        later card instances co-booked beside a booked LEGACY_SERVICE on the legacy-protocol
        grid, and an E3 + Entra ID P1 POP3 account read 365.88 + 226.56, capped at its 407.88
        cost -- "everything is removable" -- although every route keeps a mailbox plan.

        SAVINGS-AWARE, the class-(a) rule: a LEGACY_SERVICE card that books nothing (Exchange data
        unverified, an archive of unmeasured size, measured non-email activity, an unpriced
        target, 120's diverging archive target) keeps the stack, so a later downgrade is a live
        alternative there, not a double count.

        ONE predicate for every consumer, so a future whole-stack replacement has one place to
        join, and the same-seat matrix guard in tests/Scenarios.Tests.ps1 classifies
        LEGACY_SERVICE as a removal claim -- a future card that books beside it fails that guard
        rather than relying on its author remembering this check. A null entry, or a prior with
        no Savings value, reads as not booked (`$null -gt 0` is false; this module runs without
        strict mode, the reading Test-SharedMbxConversionClaimed's figure test relies on too).
    #>
    param($priorResults)
    if ($null -eq $priorResults -or -not $priorResults.ContainsKey('LEGACY_SERVICE')) { return $false }
    return (@($priorResults['LEGACY_SERVICE'] | Where-Object { $_ -and $_.Savings -gt 0 }).Count -gt 0)
}

function Test-LoaHoldBlockedRec {
    <#
    .SYNOPSIS
        True when a recommendation carries Metadata.HoldBlocked = $true. PRIVATE: not exported.
    .DESCRIPTION
        The ONE reader of the stamp 030, 040 and 135 put on a whole-licence removal that books its figure
        but WAITS ON A CONFIRMED LITIGATION HOLD (owner ruling 2026-10-09). Test-FullCostRemovalClaimed,
        Test-AnyFullRemovalClaimed, Test-ForwardingReclaimBooked, Test-DormancyRemovalPresent,
        Get-PriorClaimedSkus and Test-SkuClaimedByPrior all read it through this function under -HoldSafe,
        so the reading cannot drift between them.

        Property-guarded exactly like Test-SharedMbxConversionClaimed reads ConversionBlocked: a
        PSCustomObject prior or a trimmed fixture without a Metadata property reads as "no stamp" (a claim,
        the conservative direction for a suppression guard), a value other than $true is not a stamp, and a
        null entry is not a stamp.
    #>
    param($Rec)
    if ($null -eq $Rec) { return $false }
    $mdProp = $Rec.PSObject.Properties['Metadata']
    return [bool]($mdProp -and ($mdProp.Value -is [System.Collections.IDictionary]) -and
                  $mdProp.Value.ContainsKey('HoldBlocked') -and $mdProp.Value['HoldBlocked'] -eq $true)
}

function Test-ForwardingReclaimBooked {
    <#
    .SYNOPSIS
        True when 135-ForwardingMailbox has BOOKED its Mail Contact conversion for this seat (a
        FORWARDING_MAILBOX card with Savings -gt 0), so a later card must stand down.
    .DESCRIPTION
        135 puts a forward-only mailbox forward for conversion to a free Mail Contact, which frees
        the account's WHOLE licence stack, and books that stack less whatever the earlier cards on
        the row already book (the increment model, 2026-10-05). A later card that books its own
        change to a licence inside that stack -- a Kiosk, E1, Business Standard or Entra ID P1 step,
        an arbitrage, a Cloud PC, Power BI, Visio, device or suite-overlap reclaim -- books euros the conversion
        already counts, and its advice is moot once the mailbox is converted. The Kiosk step beside
        it was the first known limit of the v0.9.230 release. Measured on master c67e74e (2026-10-05)
        over the seat sweep's 141,912 seats: 2,104 later cards booked beside a booked conversion, on
        1,932 seats; every such row was capped at its licence cost while its Savings Breakdown
        summed past it.

        SAVINGS-AWARE, the class-(a) rule: a FORWARDING_MAILBOX card that books nothing (an internal
        forward, measured activity beyond the forward, or earlier cards that already count the whole
        licence) keeps the conversion off the table or already counted, so a later card is a live
        alternative there, not a double count. 256-ExoOnlyDowngrade keeps its older presence-based
        defer on the tag (its standalone-Exchange swap is the conversion's opposite route).

        The same-seat matrix guard in tests/Scenarios.Tests.ps1 classifies FORWARDING_MAILBOX as a
        removal claim, so a future card that books beside it fails that guard rather than relying
        on its author remembering this check. A null entry, or a prior with no Savings value, reads
        as not booked, as in Test-LegacyServiceReplacementBooked.

        -HoldSafe (owner ruling 2026-10-09): 135 stamps Metadata.HoldBlocked on a conversion that books its
        figure while the mailbox is on a confirmed litigation hold -- the conversion waits on the hold. A later
        card whose remedy leaves every Exchange plan and archive add-on on the account untouched (a Defender,
        Entra, Intune, Windows, Visio, Power BI, Cloud PC, phone or Teams licence; a duplicate; a suite
        consolidation whose target carries the same Exchange plan as its source) stays actionable under the
        hold, so it passes -HoldSafe and a stamped card is not a claim against it. DEFAULT (no switch) is
        UNCHANGED: a stamped card is a claim like any other, the fail-closed direction for a suppression
        guard, so a consumer that has not declared its remedy hold-safe keeps standing down. Never pass it
        from a card that changes the mailbox plan or removes an archive add-on. The stamp is read through the
        one private Test-LoaHoldBlockedRec, shared with Test-FullCostRemovalClaimed and
        Test-AnyFullRemovalClaimed.
    #>
    param($priorResults, [switch]$HoldSafe)
    if ($null -eq $priorResults -or -not $priorResults.ContainsKey('FORWARDING_MAILBOX')) { return $false }
    $holdSafeOn = [bool]$HoldSafe
    return (@($priorResults['FORWARDING_MAILBOX'] | Where-Object {
        $_ -and $_.Savings -gt 0 -and -not ($holdSafeOn -and (Test-LoaHoldBlockedRec $_))
    }).Count -gt 0)
}

function Test-FullCostRemovalClaimed {
    <#
    .SYNOPSIS
        True when a full-cost Tier-1 removal scenario (030/040) has already claimed
        this user's entire AnnualCost, so a downstream partial/sub-SKU rec must defer
        (it would contradict the removal and double-count savings on the same row).
    .DESCRIPTION
        Matches NEVER_SIGNED_IN (030's own removal tag) plus DORMANT/DORMANT_ADMIN/
        AUTOMATION_ACCOUNT (040 emits DORMANT_ADMIN/AUTOMATION_ACCOUNT INSTEAD OF plain
        DORMANT for those sub-cases, so checking DORMANT alone misses them). Deliberately
        EXCLUDES STALE_SIGNIN -- that is a savings-0 hygiene review on a workload-ACTIVE
        user, and a structural finding (duplicate coverage, PBI overlap, etc.) on the same
        row stays valid and actionable there. Consolidates the identical inline check
        previously copied in 070-DuplicateDetection.ps1, 175-PowerBIReview.ps1, and
        240-PowerBIProWaste.ps1 (review 2026-07 S5), following the Test-DisabledForRemoval/
        Test-SkuClaimedByPrior pattern for single-claimant guards.
        SAVINGS-AWARE (Task D2 review fix): a prior rec under one of the four tags only
        counts as a "full-cost removal claimed" when it actually books Savings -gt 0. This
        helper keys on Savings ALONE, never on Tier -- a scenario's Tier assignment does not
        change what it returns. Several emitters produce Savings=0 cards under these same
        tags: 040-Dormant's verdict-Automation ADMIN branch and its NI-recency ADMIN branch
        both emit AUTOMATION_ACCOUNT at Savings=0/Tier=2/Confidence=Review; its base DORMANT
        rec for an admin emits DORMANT at Savings=0/Tier=2 with Confidence High (unless
        hold-demoted to Review) -- the admin's money path is the DORMANT_ADMIN sub-tag and
        the base card shows no euro figure, so it books 0 (D5 checkpoint 2026-07-21; Tier 2
        keeps the rec out of OutputWriter's Tier-1 full-cost fallback). All three read as
        "not a claim" here because Savings is 0, regardless of Tier.
        Tag-presence-only matching made those Savings=0 cards silently suppress a genuinely
        savings-bearing downstream Tier-2 finding (e.g. DEFENDER_OVERLAP) with nothing
        replacing it. Mirrors the repo's established savings-aware-deference idiom (PR #87's
        130-LegacyServiceAccount sign-in-family guard; 256-ExoOnlyDowngrade's AUDIO_CONF_SHELFWARE
        defer) -- Confidence is deliberately NOT checked: RC3's hold-demoted AUTOMATION_ACCOUNT/
        DORMANT_ADMIN branches keep Savings at full AnnualCost with Confidence=Review and must
        still count as a claim.

        ONE EXTRA TAG beyond the four above, added 2026-09-03 for the same-seat sweep:
        SHARED_MBX_CANDIDATE. 040/030 emit it INSTEAD OF the four dormancy tags matched
        here, so this helper was blind to a seat those same two scenarios had already
        claimed -- and the claim is exactly the kind this predicate exists to catch, since
        converting the mailbox takes the license away. Delegated to
        Test-SharedMbxConversionClaimed, called with its SAVINGS-AWARE default and
        -ExceptCopilotHeld, so the "Savings ALONE" rule above holds for it too: a hedged candidate (the
        PSTN-unmeasured arm, which cannot cost the conversion yet) books nothing and is
        therefore not a claim, exactly like a Savings=0 DORMANT card. A blocked candidate
        is excluded as well. Only 090 and 260 want the stamp-aware reading, and they ask
        for it explicitly with -IncludeHedged; see that helper's docstring for why the two
        readings exist and what each costs when it is wrong.
        Test-AnyFullRemovalClaimed inherits this, since it calls this helper first.

        -HoldSafe (owner ruling 2026-10-09): a removal that WAITS ON A CONFIRMED LITIGATION HOLD is stamped by
        its producer (030 and 040: Metadata.HoldBlocked, from Get-HoldDisclosure's Confirmed) and still books
        its figure, because the removal cannot happen until the hold is resolved. A card whose remedy leaves
        every Exchange plan and archive add-on on the account untouched stays actionable under that hold, so
        it passes -HoldSafe and a stamped rec under the four tags is NOT a claim against it. DEFAULT (no
        switch) is UNCHANGED: a stamped rec is a claim like any other, the fail-closed direction for a
        suppression guard, so a consumer that has not declared its remedy hold-safe keeps standing down.
        THE OPT-IN RULE: add -HoldSafe only where the card removes, swaps or consolidates a licence that
        carries no mailbox and no archive (a Defender, Entra, Intune, Windows, Visio, Power BI, Copilot,
        Cloud PC, phone, audio-conferencing or Teams licence; a duplicate; a suite consolidation whose
        target carries the same Exchange plan as its source) -- never where the target changes the mailbox
        plan or removes an archive add-on. The stamp is read through the one private Test-LoaHoldBlockedRec,
        property-guarded like Test-SharedMbxConversionClaimed reads ConversionBlocked, so a prior without
        Metadata reads as "no stamp" (a claim). The shared-mailbox conversion term below is unaffected:
        030 and 040 emit that candidate only off a hold (their shape gates read -not IsLitigationHold).
    #>
    param($priorResults, [switch]$HoldSafe)
    if ($null -eq $priorResults) { return $false }
    $holdSafeOn = [bool]$HoldSafe
    foreach ($t in 'DORMANT', 'DORMANT_ADMIN', 'AUTOMATION_ACCOUNT', 'NEVER_SIGNED_IN') {
        if (-not $priorResults.ContainsKey($t)) { continue }
        if (@($priorResults[$t] | Where-Object { $_.Savings -gt 0 -and -not ($holdSafeOn -and (Test-LoaHoldBlockedRec $_)) }).Count -gt 0) { return $true }
    }
    if (Test-SharedMbxConversionClaimed $priorResults -ExceptCopilotHeld) { return $true }
    return $false
}

function Test-AnyFullRemovalClaimed {
    <#
    .SYNOPSIS
        True when ANY prior scenario has claimed this user's license for FULL removal --
        Test-FullCostRemovalClaimed's four dormancy tags PLUS 050-NoActivity's own
        flat-removal card (NO_ACTIVITY / BACKGROUND_SYNC).
    .DESCRIPTION
        A SUPERSET of Test-FullCostRemovalClaimed, not a replacement: that helper
        deliberately does not look at NO_ACTIVITY, and its other call sites stay on the
        narrower predicate (each pairs it with its own NO_ACTIVITY handling, which differs
        per scenario -- deliberately no count is quoted here, so this cannot drift).

        This one exists because the NO_ACTIVITY check is not a one-liner. 050-NoActivity
        tags BOTH its flat-removal card (050:391-397) and its E1/E3 RIGHT-SIZE card
        (050:221-350) 'NO_ACTIVITY', and both carry Tier = 1 (except the released Cloud PC
        right-size arm, Tier 2 since run 20260903_135829) -- so neither the tag nor the
        Tier separates them. Only the right-size branches stamp
        Metadata.NoActRightsizeSave (050:230/234/271/335/344); the flat-removal branch
        deliberately does not. That stamp is the discriminator used here.

        The distinction is load-bearing for any caller asking "will this seat still hold a
        license afterwards?" A flat removal takes the license away entirely. A right-size
        leaves a cheaper license in place -- one that still carries Conditional Access /
        MDO entitlement obligations and still has a mailbox quota worth warning about --
        so a caller must NOT treat it as a reclaim.

        Savings-aware throughout, matching Test-FullCostRemovalClaimed: a Savings=0 card
        under any of these tags is a review, not a claim. Property-guarded on Metadata, so
        a trimmed fixture or a PSCustomObject without the property reads as a flat removal
        -- failing OPEN to "claimed", the conservative direction for a suppression guard.

        SHARED_MBX_CANDIDATE is inherited, not added here: Test-FullCostRemovalClaimed
        also answers true for a BOOKED shared-mailbox conversion claim. It is savings-aware
        like everything else in these two helpers -- a hedged or blocked candidate is not a
        claim. See its docstring.

        -HoldSafe (owner ruling 2026-10-09) is passed through to Test-FullCostRemovalClaimed and applied to
        the NO_ACTIVITY / BACKGROUND_SYNC loop below by the same private predicate (Test-LoaHoldBlockedRec): a
        rec stamped Metadata.HoldBlocked = $true is not a claim. 050 stamps nothing today, so on that loop the
        switch is inert until it does; it is applied here so this helper is already right when 050 stamps.
        See Test-FullCostRemovalClaimed for the stamp, the default direction (unchanged) and the opt-in rule.
    #>
    param($priorResults, [switch]$HoldSafe)
    if ($null -eq $priorResults) { return $false }
    if (Test-FullCostRemovalClaimed $priorResults -HoldSafe:$HoldSafe) { return $true }
    $holdSafeOn = [bool]$HoldSafe
    foreach ($t in 'NO_ACTIVITY', 'BACKGROUND_SYNC') {
        if (-not $priorResults.ContainsKey($t)) { continue }
        $flatRemovals = @($priorResults[$t] | Where-Object {
            $mdProp = $_.PSObject.Properties['Metadata']
            $isRightSize = ($mdProp -and ($mdProp.Value -is [System.Collections.IDictionary]) -and $mdProp.Value.ContainsKey('NoActRightsizeSave'))
            ($_.Savings -gt 0) -and (-not $isRightSize) -and (-not ($holdSafeOn -and (Test-LoaHoldBlockedRec $_)))
        })
        if ($flatRemovals.Count -gt 0) { return $true }
    }
    return $false
}

function Test-DormancyRemovalPresent {
    <#
    .SYNOPSIS
        True when a prior scenario fired a rec under any of the four dormancy tags (DORMANT, DORMANT_ADMIN,
        AUTOMATION_ACCOUNT, NEVER_SIGNED_IN) -- by PRESENCE, whatever the rec books. With -HoldSafe, a rec
        stamped Metadata.HoldBlocked = $true does not count.
    .DESCRIPTION
        The presence-based counterpart of Test-FullCostRemovalClaimed, for the cards that stand down on the
        TAG rather than on its figure: a Savings-0 dormancy card (an admin's base DORMANT card, the admin
        AUTOMATION_ACCOUNT forks) still counts, because the later card's advice is void while the account is
        on its way out, whatever the earlier card books (the class-(c) reading). It replaces the four inline
        ContainsKey terms those cards carried, so the hold reading below lives in one place and every input
        that carries no hold stamp reads exactly as the ContainsKey it replaces -- a key present with an empty
        list included (the unit fixtures build "DORMANT already fired" as @{ 'DORMANT' = @() }; the engine itself
        never stores an empty list).

        -HoldSafe (owner ruling 2026-10-09; see Test-FullCostRemovalClaimed for the stamp and the opt-in rule):
        a rec under a dormancy tag that carries Metadata.HoldBlocked = $true is a removal that waits on a
        confirmed litigation hold, so it does not count: a tag whose recs are ALL stamped reads as absent, and
        one stamped rec beside an unstamped one still counts. Without the switch the stamp is ignored: every
        key counts, as before.

        -Tags names the tags to test; the default is the four above. A card whose own list named fewer passes
        its subset, so adopting this helper widens nothing.

        A null priorResults and a tag that is absent read as not present.
    #>
    param(
        $priorResults,
        [switch]$HoldSafe,
        [string[]]$Tags = @('DORMANT', 'DORMANT_ADMIN', 'AUTOMATION_ACCOUNT', 'NEVER_SIGNED_IN')
    )
    if ($null -eq $priorResults) { return $false }
    $holdSafeOn = [bool]$HoldSafe
    foreach ($t in $Tags) {
        if (-not $priorResults.ContainsKey($t)) { continue }
        if (-not $holdSafeOn) { return $true }
        $tagRecs = @($priorResults[$t] | Where-Object { $_ })
        if ($tagRecs.Count -eq 0) { return $true }
        if (@($tagRecs | Where-Object { -not (Test-LoaHoldBlockedRec $_) }).Count -gt 0) { return $true }
    }
    return $false
}

function Test-WholeAccountRouteBooked {
    <#
    .SYNOPSIS
        True when an earlier card has BOOKED a route that removes or replaces this account's whole licence stack,
        so a Savings-0 card that advises on the use, fit or redundancy of that stack is void beside it.
    .DESCRIPTION
        Owner ruling 2026-10-09: ONE rule. Advice about using or changing a licence the route removes is void and
        stands down; a caveat that is a risk OF the route stays, reworded as a caveat on the route (215's
        on-premises virtual desktop sentence is the one such caveat). This is the ONLY predicate the informational
        cards call for the route question, so the set of routes lives here once and cannot drift between them.

        A ROUTE is a card that puts the account's whole licence stack forward for removal or replacement and books
        it (Savings -gt 0):
          - GUEST_REVIEW (125-GuestReview);
          - LEGACY_SERVICE (130-LegacyServiceAccount; Test-LegacyServiceReplacementBooked);
          - FORWARDING_MAILBOX (135-ForwardingMailbox; Test-ForwardingReclaimBooked);
          - SHARED_MAILBOX (020-SharedMailbox);
          - NON_HUMAN_PREMIUM (025-NonHumanPremium);
          - a dormancy removal (Test-AnyFullRemovalClaimed): 030's and 040's four dormancy tags, a booked
            SHARED_MBX_CANDIDATE and 050's flat NO_ACTIVITY / BACKGROUND_SYNC card.

        SAVINGS-AWARE throughout, the class-(a) rule: a route that books nothing leaves the stack on the account,
        so the later card stays live there -- an internal forward, a hedged or blocked shared-mailbox conversion,
        a guest review whose replacement costs more, a legacy-protocol card held at Review. 020's
        SHARED_MAILBOX_HOLD and SHARED_MAILBOX_RETAIN are separate keys that keep the licence on the mailbox; this
        predicate never reads them. A null entry, or a prior with no Savings value, reads as not booked.

        NO -HoldSafe READING, deliberately. The claim helpers' -HoldSafe lets a card whose remedy leaves every
        Exchange plan and archive add-on on the account stay actionable beside a removal that waits on a
        litigation hold. A card that advises on USING a licence is void beside such a removal as well: the removal
        is booked and the licence is on its way out, whether it waits on a hold or not. A rec stamped
        Metadata.HoldBlocked is therefore a route here.
    #>
    param($priorResults)
    if ($null -eq $priorResults) { return $false }
    foreach ($routeTag in 'GUEST_REVIEW', 'SHARED_MAILBOX', 'NON_HUMAN_PREMIUM') {
        if (-not $priorResults.ContainsKey($routeTag)) { continue }
        if (@($priorResults[$routeTag] | Where-Object { $_ -and $_.Savings -gt 0 }).Count -gt 0) { return $true }
    }
    if (Test-LegacyServiceReplacementBooked $priorResults) { return $true }
    if (Test-ForwardingReclaimBooked $priorResults) { return $true }
    return (Test-AnyFullRemovalClaimed $priorResults)
}

function Get-LoaCountPhrase {
    # PR-A (2026-08-25): count-aware noun phrase -- kills the "1 add-on(s)" / "1 days ago"
    # interpolation class. Default plural = Singular + 's'.
    param(
        [Parameter(Mandatory)][long]$Count,
        [Parameter(Mandatory)][string]$Singular,
        [string]$Plural
    )
    if (-not $Plural) { $Plural = "${Singular}s" }
    if ($Count -eq 1) { return "1 $Singular" }
    return "$Count $Plural"
}

function Get-LoaAnalysisGapLine {
    <#
        .SYNOPSIS
        ONE plain sentence for the run's closing banner and log when the analysis had holes, or ''
        when it had none.

        .DESCRIPTION
        The orchestrator counts the users whose analysis threw (skipped; the run goes on) and the
        scenario evaluations that threw (left out; the user keeps every other finding). Each had its
        own yellow warning in the middle of the run, but the closing banner said "complete" in green
        whatever the counts were, so a run with holes read as clean. This is the sentence the banner
        and the log add under that line. Pure: the counts in, text out.

        '' when both counts are 0, so a clean run's banner is exactly what it was. Otherwise one
        sentence naming only the part or parts that happened, worded as the mid-run warnings word them
        ("user(s)", "scenario evaluation(s)"), pointing at the log. There is no threshold: one failure
        is a gap. The banner is the whole of it -- nothing here stops a run or changes an output.

        .PARAMETER UserFailCount
        Users whose per-user analysis threw and were skipped.

        .PARAMETER UserCount
        Users the per-user loop started on: the denominator of the user part.

        .PARAMETER ScenarioErrorTotal
        Scenario evaluations that threw across the run (ScenarioEngine's Get-ScenarioErrorTotal).
    #>
    param(
        [int]$UserFailCount,
        [int]$UserCount,
        [int]$ScenarioErrorTotal
    )
    $parts = [System.Collections.Generic.List[string]]::new()
    if ($UserFailCount -gt 0) { $parts.Add("$UserFailCount of $UserCount user(s) were skipped after an error") }
    if ($ScenarioErrorTotal -gt 0) { $parts.Add("$ScenarioErrorTotal scenario evaluation(s) failed and were left out") }
    if ($parts.Count -eq 0) { return '' }
    return ('Analysis gaps: ' + ($parts -join '; ') + ' -- details in the log.')
}

function Get-LicenseGroupNote {
    <#
        .SYNOPSIS
        ONE sentence naming the group(s) that assign ONE licence, for a card that proposes
        changing that licence.

        .DESCRIPTION
        Group-based licensing undoes a per-user licence change at the next group sync, so a
        card proposing a removal or a swap has to point the admin at the group instead. The
        note this builds is SKU-PRECISE: it reads ctx.LicenseGroupsBySku, the per-partnumber
        map UserContext.psm1 fills from the same licenseAssignmentStates walk that builds
        ctx.LicenseGroups.

        Why not ctx.LicenseGroups: that string is the STACK-WIDE list of every group
        assigning ANY licence to the account. On the run that surfaced this (20260902_201750)
        a Power BI Pro card printed five of them -- a Business Premium + Teams Phone group, a
        Project Plan 3 group, a Visio group, the Pro group, and one unresolved group id --
        which reads as five groups to change for one licence. 281-OverlappingLicense and
        165-ViralCleanup ask stack-wide questions and read the stack-wide string on purpose;
        they are not callers of this.

        APPEND ONLY ON A CARD THAT PROPOSES A LICENCE CHANGE. A card that books nothing and
        proposes nothing (176's PBI_VIEWER_BLOCKED, where the seat keeps its licence) has no
        group membership to redirect, and the sentence there is noise at best.

        An unresolved group id -- GroupNameCache had no name for it, so UserContext carried
        the raw object id -- renders as "an unnamed group (id <guid>)". The lookup failed, so
        the note says so rather than printing a bare GUID as though it were a group name.

        Returns '' (never $null) when the SKU is not group-assigned, when the map is absent
        (a trimmed or stale context), or when the entry holds no usable name -- so every
        caller can splice the result unconditionally.

        .PARAMETER Ctx
        The [UserContext]. Untyped and null-tolerant: Helpers.psm1 carries no
        `using module Classes.psm1`, and the standalone importers must parse without the
        type. Only LicenseGroupsBySku is read.

        .PARAMETER Sku
        The partnumber the card proposes changing, e.g. 'POWER_BI_PRO'.
    #>
    [CmdletBinding()]
    param(
        [AllowNull()]
        $Ctx,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Sku
    )

    if ($null -eq $Ctx) { return '' }
    # Property-guarded: a context built by an older class definition has no such property,
    # and a bare read would throw inside a scenario Evaluate -- which ScenarioEngine
    # swallows, so the visible symptom would be a missing assessment, not an error.
    if (-not $Ctx.PSObject.Properties['LicenseGroupsBySku']) { return '' }
    $map = $Ctx.LicenseGroupsBySku
    if ($null -eq $map -or -not ($map -is [System.Collections.IDictionary])) { return '' }
    if (-not $map.Contains($Sku)) { return '' }

    $raw = @($map[$Sku] | Where-Object { -not [string]::IsNullOrWhiteSpace("$_") } | ForEach-Object { "$_".Trim() })
    if ($raw.Count -eq 0) { return '' }

    $guidOnly = '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
    $names = @($raw | ForEach-Object {
        if ($_ -match $guidOnly) { "an unnamed group (id $_)" } else { $_ }
    })

    # Oxford form past two names, matching Get-TeamsDependentAddonNote: a flat -join ' and '
    # renders "X and Y and Z" from three.
    $joined = if ($names.Count -gt 2) {
        ($names[0..($names.Count - 2)] -join ', ') + ', and ' + $names[-1]
    } else {
        $names -join ' and '
    }
    $noun = if ($names.Count -eq 1) { 'group' } else { 'groups' }
    $friendly = Resolve-SkuFriendlyName $Sku
    return " The $friendly license is assigned through the $noun $joined; change the group membership, not the user."
}

function ConvertTo-LoaUtcDateTime {
    <#
        .SYNOPSIS
        A [datetime] as a Kind=Utc value. Private: the licence-state functions below use it.

        .DESCRIPTION
        Local converts, Utc stays, and Unspecified is READ as Utc: the audit takes every clock value it is
        handed as UTC (Build-UserContext's injectable -Now is documented that way), whereas
        ToUniversalTime() on an Unspecified value assumes local time and would move it by the machine's
        offset. Instants are compared and subtracted, and [datetime] arithmetic ignores Kind, so every
        instant is brought to one Kind before it is used.
    #>
    [CmdletBinding()]
    [OutputType([datetime])]
    param(
        [Parameter(Mandatory)]
        [datetime]$Value
    )

    if ($Value.Kind -eq [System.DateTimeKind]::Local) { return $Value.ToUniversalTime() }
    return [datetime]::SpecifyKind($Value, [System.DateTimeKind]::Utc)
}

function Get-LoaLicenseStateEvidence {
    <#
        .SYNOPSIS
        For every licence an account holds, the instant THAT licence's own assignment state last changed,
        and whether the instant can be believed.

        .DESCRIPTION
        Graph gives every licence assignment, direct or by group, its own licenseAssignmentStates row with
        its own lastUpdatedDateTime. Build-UserContext already folds the rows into ONE account-wide date,
        ctx.LastLicenseChange: the most recent change on ANY licence. That date answers "was anything on
        this account touched lately". A card about ONE add-on asks a different question -- has THIS
        licence been held long enough to have shown use -- and the account-wide date answers it wrongly in
        both directions: an add-on assigned last week looks mature when the suite beside it was assigned
        years ago, and a two-year-old add-on looks new when an admin switched a plan on another licence
        this morning. So the date is kept per held part number. LastLicenseChange itself is untouched.

        The key is the part number resolved exactly as the loop in Build-UserContext resolves it: the
        SkuIdToPartNumber entry when the map has one, otherwise the raw skuId. (A mapped name that is
        blank falls back to the raw skuId rather than keying an entry by nothing.) The result is a
        PowerShell @{}, which keys case-insensitively, so a lookup by 'POWER_BI_PRO' answers whatever
        spelling the row carried -- the property ctx.LicenseGroupsBySku relies on as well.

        A licence held both directly and through a group has two rows, and the best evidence wins:
          Valid    some row is dated no later than AsOfUtc. LastChangeUtc is the LATEST such date, a
                   [datetime] of Kind Utc (of two rows, the newer state change is the one that counts).
          Future   no row is usable, but one is dated after AsOfUtc: a skewed clock, not an assignment.
                   The date is not believed.
          Invalid  no row is usable and none is future, but one carries text that is not a date.
          Missing  no row carries a date at all.
        LastChangeUtc is $null unless the quality is Valid. An entry holds these two keys and no others.

        THE DATE IS A STATE CHANGE, NOT THE FIRST ASSIGNMENT. lastUpdatedDateTime moves whenever the
        assignment's state changes (for example a service-plan toggle) and Graph does not expose when
        the licence was first assigned, so this is the best date there is -- the caveat Build-UserContext
        already records for LastLicenseChange. An old licence can therefore look new. That defers a card
        and books nothing, a missed finding being the safe failure mode of an advisory tool, and the card
        tells the reader so (Get-LicenseGraceDeferralText).

        HOW A DATE IS READ. A [datetimeoffset] keeps its instant. A [datetime] is brought to UTC (see
        ConvertTo-LoaUtcDateTime). Text is parsed as a [datetimeoffset] with AssumeUniversal, so an offset
        in the text is honoured and text with no zone is UTC, on every machine. [datetime]::TryParse with
        RoundtripKind, which the LastLicenseChange loop uses, is NOT used here: for text with an offset
        ('2026-10-04T14:00:00+02:00') it returns a Kind=Local value, the instant written in the zone of
        the machine running the audit, and a reader that then takes that value as UTC is wrong by the
        machine's offset. A blank value is no date; text that does not parse makes its row Invalid.

        .PARAMETER AssignmentStates
        The account's licenseAssignmentStates rows: the Graph hashtables SkuInventory keeps in
        LkpLicAssignment (skuId, assignedByGroup, state, error, lastUpdatedDateTime). $null, an empty
        list, a $null row, a row that is not a dictionary and a row with a blank skuId are skipped:
        nothing here throws on odd input.

        .PARAMETER SkuIdToPartNumber
        The tenant's skuId -> part number map (SkuInventoryData.SkuIdToPartNumber). $null, or anything
        that is not a dictionary, reads as an empty map: every key is then the raw skuId.

        .PARAMETER AsOfUtc
        The instant the evidence is read against; a row dated later is Future. A Local value converts and
        an Unspecified one is read as UTC. There is no default: the function reads no clock of its own.

        .OUTPUTS
        hashtable
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [AllowNull()]
        $AssignmentStates,

        [AllowNull()]
        $SkuIdToPartNumber,

        [Parameter(Mandatory)]
        [datetime]$AsOfUtc
    )

    # A licence keeps the best evidence any of its rows gives: Valid over Future over Invalid over Missing.
    $rank = @{ Missing = 0; Invalid = 1; Future = 2; Valid = 3 }
    $asOf = ConvertTo-LoaUtcDateTime -Value $AsOfUtc
    $evidence = @{}

    foreach ($row in @($AssignmentStates)) {
        if ($row -isnot [System.Collections.IDictionary]) { continue }
        $skuId = $row['skuId']
        if ([string]::IsNullOrWhiteSpace([string]$skuId)) { continue }

        # The loop in Build-UserContext resolves the part number the same way. The indexer answers $null
        # for a missing key on any dictionary, so no ContainsKey/Contains split is needed here.
        $part = $skuId
        if ($SkuIdToPartNumber -is [System.Collections.IDictionary]) {
            $mapped = $SkuIdToPartNumber[$skuId]
            if (-not [string]::IsNullOrWhiteSpace([string]$mapped)) { $part = $mapped }
        }
        $key = [string]$part

        if (-not $evidence.ContainsKey($key)) { $evidence[$key] = @{ LastChangeUtc = $null; Quality = 'Missing' } }
        $entry = $evidence[$key]

        $raw = $row['lastUpdatedDateTime']
        $instant = $null
        $rowQuality = 'Missing'
        if ($raw -is [datetimeoffset]) {
            $instant = $raw.UtcDateTime
        } elseif ($raw -is [datetime]) {
            $instant = ConvertTo-LoaUtcDateTime -Value $raw
        } elseif (-not [string]::IsNullOrWhiteSpace([string]$raw)) {
            $parsed = [datetimeoffset]::MinValue
            if ([datetimeoffset]::TryParse(([string]$raw).Trim(), [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::AssumeUniversal, [ref]$parsed)) {
                $instant = $parsed.UtcDateTime
            } else {
                $rowQuality = 'Invalid'
            }
        }
        if ($null -ne $instant) {
            if ($instant -gt $asOf) { $rowQuality = 'Future' } else { $rowQuality = 'Valid' }
        }

        if ($rank[$rowQuality] -gt $rank[$entry.Quality]) { $entry.Quality = $rowQuality }
        if ($rowQuality -eq 'Valid' -and ($null -eq $entry.LastChangeUtc -or $instant -gt $entry.LastChangeUtc)) { $entry.LastChangeUtc = $instant }
    }

    return $evidence
}

function Get-LoaRemovableDirectLicense {
    <#
        .SYNOPSIS
        The licences whose DIRECT assignment can be removed without taking a service plan from the account,
        each with the group(s) that keep it.

        .DESCRIPTION
        A licence held both directly and through a group is not, by that fact alone, safe to tidy up. The
        direct assignment is the only working one when the group leg is in error or disabled, and it is the
        only source of a service plan the group assignment switches off. Audit finding 33: scenario 281
        offered "remove the direct assignment" for every part number in both sets, whatever the state.

        This reads the same licenseAssignmentStates rows as Build-UserContext's assignment loop and answers
        only where the rows PROVE the removal loses nothing. A part number is in the result when all of
        the following hold:
          1. It has at least one direct row (no assignedByGroup), and EVERY direct row states its disabled
             plans. The plans the direct assignment enables are then known: every plan of the licence
             except the ones all its direct rows switch off.
          2. It has at least one HEALTHY group row that states its disabled plans. Healthy is: state
             explicitly 'Active', no error ('None' or blank), and a group the run could name (a
             GroupNameCache entry that is not blank and not the id itself). 'Error', 'ActiveWithError',
             'Disabled', a missing or unknown state, an error-bearing row and an unnamed group are not
             providers.
          3. The healthy group rows together keep every plan the direct assignment enables: the plans
             disabled in ALL of them (the intersection of their disabled sets) are all disabled on the
             direct side too. One group whose disabled set is contained in the direct one suffices; two
             groups that each switch off a different plan cover it jointly.

        AN EMPTY LIST IS EVIDENCE, A MISSING PROPERTY IS NOT. `disabledPlans = @()` says "nothing is
        switched off". A row without the property, or with $null, says nothing: an old export, a synthetic
        row or a trimmed response. A row like that proves nothing on either side, so a direct row without
        it withholds the part number and a group row without it is no provider.

        The state of the DIRECT row is not a condition. A direct assignment in error grants nothing today,
        and its configured intent (the plans it would enable) is what a healthy covering group must keep;
        where it does, removing the failed direct assignment is safe. The error itself is not consumed
        here: Build-UserContext keeps it in ctx.LicenseErrors and scenario 281 reports it on its own card.

        The key is the part number resolved as Get-LoaLicenseStateEvidence resolves it (the map entry, or
        the raw skuId when the map has none or a blank one). The result is a PowerShell @{}, which keys
        case-insensitively. Nothing here throws on odd input: $null, a non-dictionary row and a row with a
        blank skuId are skipped.

        .PARAMETER AssignmentStates
        The account's licenseAssignmentStates rows (skuId, assignedByGroup, state, error, disabledPlans).

        .PARAMETER SkuIdToPartNumber
        The tenant's skuId -> part number map. Anything that is not a dictionary reads as an empty map.

        .PARAMETER GroupNameCache
        Group id -> display name (SkuInventoryData.GroupNameCache). A failed lookup stores the id as the
        name; such a group, and one with no entry, cannot be named and is no provider.

        .OUTPUTS
        hashtable. Part number -> [string[]] the display names of the healthy groups that keep it, sorted:
        ONE ENTRY PER GROUP, so two groups that share a display name give that name twice. More than one
        entry means the licence may be kept by the groups together and by none of them alone.
        Empty (never $null) when nothing is proven.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [AllowNull()]
        $AssignmentStates,

        [AllowNull()]
        $SkuIdToPartNumber,

        [AllowNull()]
        $GroupNameCache
    )

    # One row's disabled plans as a set, or $null when the row does not state them.
    $readDisabledPlans = {
        param($Row)
        $raw = $Row['disabledPlans']
        if ($null -eq $raw) { return $null }
        $set = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        if ($raw -is [string]) {
            # A one-element list that PowerShell unrolled on the way here. A blank string states nothing.
            if ([string]::IsNullOrWhiteSpace($raw)) { return $null }
            [void]$set.Add($raw.Trim())
            return , $set
        }
        if ($raw -isnot [System.Collections.IEnumerable]) { return $null }
        foreach ($plan in $raw) {
            if (-not [string]::IsNullOrWhiteSpace([string]$plan)) { [void]$set.Add(([string]$plan).Trim()) }
        }
        return , $set
    }

    # Per part number: the direct rows' disabled sets (a $null entry = a direct row without evidence) and
    # the healthy group rows (name + disabled set).
    $legs = @{}
    foreach ($row in @($AssignmentStates)) {
        if ($row -isnot [System.Collections.IDictionary]) { continue }
        $skuId = $row['skuId']
        if ([string]::IsNullOrWhiteSpace([string]$skuId)) { continue }
        $part = $skuId
        if ($SkuIdToPartNumber -is [System.Collections.IDictionary]) {
            $mapped = $SkuIdToPartNumber[$skuId]
            if (-not [string]::IsNullOrWhiteSpace([string]$mapped)) { $part = $mapped }
        }
        $key = [string]$part
        if (-not $legs.ContainsKey($key)) {
            $legs[$key] = @{ Direct = [System.Collections.Generic.List[object]]::new(); Providers = [System.Collections.Generic.List[object]]::new() }
        }

        $groupId = [string]$row['assignedByGroup']
        $disabled = & $readDisabledPlans $row
        if ([string]::IsNullOrWhiteSpace($groupId)) {
            $legs[$key].Direct.Add($disabled)
            continue
        }

        # A provider must be explicitly Active, free of errors, nameable and state its disabled plans.
        if (([string]$row['state']).Trim() -ne 'Active') { continue }
        $errorCode = ([string]$row['error']).Trim()
        if ($errorCode -and $errorCode -ne 'None') { continue }
        if ($null -eq $disabled) { continue }
        $groupName = ''
        if ($GroupNameCache -is [System.Collections.IDictionary]) { $groupName = ([string]$GroupNameCache[$groupId]).Trim() }
        if (-not $groupName -or $groupName -eq $groupId.Trim()) { continue }
        $legs[$key].Providers.Add(@{ Name = $groupName; Disabled = $disabled })
    }

    $removable = @{}
    foreach ($key in $legs.Keys) {
        $leg = $legs[$key]
        if ($leg.Direct.Count -eq 0 -or $leg.Providers.Count -eq 0) { continue }

        # Disabled on the direct side = switched off in EVERY direct row. A direct row without evidence
        # leaves the enabled plans unknown.
        $directDisabled = $null
        $directKnown = $true
        foreach ($set in $leg.Direct) {
            if ($null -eq $set) { $directKnown = $false; break }
            if ($null -eq $directDisabled) {
                $directDisabled = [System.Collections.Generic.HashSet[string]]::new([string[]]@($set), [StringComparer]::OrdinalIgnoreCase)
            } else {
                $directDisabled.IntersectWith([string[]]@($set))
            }
        }
        if (-not $directKnown) { continue }

        # Lost after the removal = switched off in EVERY healthy group row, yet enabled directly.
        $lost = $null
        foreach ($provider in $leg.Providers) {
            if ($null -eq $lost) {
                $lost = [System.Collections.Generic.HashSet[string]]::new([string[]]@($provider.Disabled), [StringComparer]::OrdinalIgnoreCase)
            } else {
                $lost.IntersectWith([string[]]@($provider.Disabled))
            }
        }
        $lost.ExceptWith([string[]]@($directDisabled))
        if ($lost.Count -gt 0) { continue }

        $removable[$key] = [string[]]@($leg.Providers | ForEach-Object { $_.Name } | Sort-Object)
    }

    return $removable
}

function Get-LicenseGraceDecision {
    <#
        .SYNOPSIS
        Whether a licence is too new for a card to judge its use: the ONE shared decision, with the
        numbers a card quotes.

        .DESCRIPTION
        Scenarios 095, 176 and 178 book an add-on as shelfware when its report window shows no use. A
        licence whose own assignment state changed last week has not had a whole window to show use, so
        "no use in the window" says nothing about it yet. The owner's policy (2026-11-02, "per window"):
        a licence whose own assignment state changed LESS than the arm's window ago is DEFERRED -- the
        card books nothing (Savings 0) and speaks in the conditional voice. Every arm passes the window
        its own check reads, which is why the window is a parameter and not a constant. AT the full
        window the licence has had its whole window and is no longer deferred (ElapsedDays -lt
        WindowDays).

        UNKNOWN KEEPS TODAY'S DECISION. A licence with no usable date -- no evidence at all, or Missing,
        Invalid or Future evidence -- is never deferred, and neither is any licence whose window is not a
        whole number of days of at least one: the card keeps the booking it made before this rule
        existed. That is the owner's choice of direction (step D1 of lane D measured at most four unknown
        dates in a run). It makes the rule a deferral that needs evidence, not a withholding that needs
        none, and a card on an account whose dates cannot be read is exactly the card it was.

        The function reads no clock. RunUtc is the audit run's instant (ctx.LicenseStateAsOfUtc) and is
        passed in, so a re-run or a test gets the same answer; RunUtc and the evidence's date are both
        brought to UTC first.

        Returns a hashtable:
          Quality        'Valid', 'Missing', 'Invalid' or 'Future'. The evidence's own quality ('Missing'
                         for no evidence and for a blank quality); 'Future' also for a Valid date later
                         than RunUtc; 'Invalid' for a Valid entry that has no [datetime].
          Deferred       [bool].
          ElapsedDays    [double], days from the last state change to RunUtc; $null unless Valid.
          DaysHeld       [int], whole days of ElapsedDays (0 means less than a day); $null unless Valid.
          DaysRemaining  [int], days until the window is complete, rounded UP; only when Deferred.
          WindowDays     [int], the window as read; $null when it is not a whole number of at least one.

        .PARAMETER Evidence
        One entry of Get-LoaLicenseStateEvidence's map (@{ LastChangeUtc; Quality }), or $null.

        .PARAMETER RunUtc
        The instant of the audit run. A Local value converts and an Unspecified one is read as UTC.

        .PARAMETER WindowDays
        The arm's window in days: a number or its text ('90'). Blank, $null, text, a fraction, zero and a
        negative number all read as no window, and a licence is never deferred without one.

        .OUTPUTS
        hashtable
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [AllowNull()]
        $Evidence,

        [Parameter(Mandatory)]
        [datetime]$RunUtc,

        [AllowNull()]
        $WindowDays
    )

    # TryParse, never a cast: [int]'' and [int]$null are both 0. Whole days only, in the invariant culture.
    $window = 0
    $windowKnown = [int]::TryParse([string]$WindowDays, [System.Globalization.NumberStyles]::Integer, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$window) -and $window -ge 1

    $decision = @{
        Quality       = 'Missing'
        Deferred      = $false
        ElapsedDays   = $null
        DaysHeld      = $null
        DaysRemaining = $null
        WindowDays    = $null
    }
    if ($windowKnown) { $decision.WindowDays = $window }

    # The indexer reads a missing key as $null under Set-StrictMode too; a dotted read would throw.
    $quality = 'Missing'
    $lastChange = $null
    if ($Evidence -is [System.Collections.IDictionary]) {
        $stated = [string]$Evidence['Quality']
        if (-not [string]::IsNullOrWhiteSpace($stated)) { $quality = $stated.Trim() }
        $lastChange = $Evidence['LastChangeUtc']
    }
    $decision.Quality = $quality
    if ($quality -ne 'Valid') { return $decision }

    # A Valid entry is only as good as its date.
    if ($lastChange -isnot [datetime]) {
        $decision.Quality = 'Invalid'
        return $decision
    }
    $last = ConvertTo-LoaUtcDateTime -Value $lastChange
    $run = ConvertTo-LoaUtcDateTime -Value $RunUtc
    if ($last -gt $run) {
        $decision.Quality = 'Future'
        return $decision
    }

    $elapsed = ($run - $last).TotalDays
    $decision.ElapsedDays = $elapsed
    $decision.DaysHeld = [int][math]::Floor($elapsed)
    if ($windowKnown -and $elapsed -lt $window) {
        $decision.Deferred = $true
        $decision.DaysRemaining = [int][math]::Ceiling($window - $elapsed)
    }
    return $decision
}

function Get-LicenseGraceForSku {
    <#
        .SYNOPSIS
        The grace decision for ONE held licence of a [UserContext].

        .DESCRIPTION
        What a scenario calls. It takes the licence's entry from ctx.LicenseStateBySku (filled by
        Build-UserContext from Get-LoaLicenseStateEvidence) and the context's own clock,
        ctx.LicenseStateAsOfUtc, and hands both to Get-LicenseGraceDecision with the arm's window. The part
        number is looked up with zero-width characters stripped and trimmed, as every other part-number
        reader in this module does, and the map answers any letter case.

        It runs inside scenario Evaluate blocks, where ScenarioEngine swallows a throw and the symptom
        would be a card that silently never appears. So it never throws: a null context, a context built
        by an older class definition (no such property), a map that is not a dictionary, no entry for the
        licence, a clock that is not a [datetime] and a part number that is not a [string] scalar all give
        the decision for NO evidence -- Missing, not deferred, the booking the card made before the rule.

        .PARAMETER Ctx
        The [UserContext]. Untyped and null-tolerant: Helpers.psm1 carries no `using module Classes.psm1`,
        and the standalone importers must parse without the type. Only LicenseStateBySku and
        LicenseStateAsOfUtc are read, each property-guarded.

        .PARAMETER Sku
        The part number of the held licence, e.g. 'M365_TEAMS_PREMIUM'. It is read ONLY when it is a
        [string] scalar. $null, '' and anything that is not a string -- an array of any length (an empty
        one included), a number, a table -- read as no licence, whatever the map holds. The parameter is
        untyped for that reason: a [string] parameter throws at the binding for an array.

        .PARAMETER WindowDays
        The arm's window in days: a number or its text ('90'). See Get-LicenseGraceDecision.

        .OUTPUTS
        hashtable
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [AllowNull()]
        $Ctx,

        # Untyped on purpose: a [string] parameter throws at the binding for an array, and this function
        # never throws. The body reads it only when it is a [string] scalar.
        [Parameter(Mandatory)]
        [AllowNull()]
        [AllowEmptyString()]
        $Sku,

        [AllowNull()]
        $WindowDays
    )

    $evidence = $null
    # With no evidence the decision never reads RunUtc; the placeholder only satisfies its mandatory parameter.
    $runUtc = [datetime]::MinValue
    if ($null -ne $Ctx) {
        # Property-guarded: a context built by an older class definition has no such property, and a
        # bare read would throw inside a scenario Evaluate.
        $mapProperty = $Ctx.PSObject.Properties['LicenseStateBySku']
        $clockProperty = $Ctx.PSObject.Properties['LicenseStateAsOfUtc']
        if ($mapProperty -and $clockProperty -and $mapProperty.Value -is [System.Collections.IDictionary] -and $clockProperty.Value -is [datetime]) {
            $runUtc = $clockProperty.Value
            # Only a [string] scalar names a licence. An array of any length, a number or a table is not
            # one and reads as no licence.
            $clean = ''
            if ($Sku -is [string]) { $clean = ($Sku -replace '[\u200B\uFEFF]', '').Trim() }
            if (-not [string]::IsNullOrEmpty($clean)) { $evidence = $mapProperty.Value[$clean] }
        }
    }
    return Get-LicenseGraceDecision -Evidence $evidence -RunUtc $runUtc -WindowDays $WindowDays
}

function Get-LicenseGraceDeferralText {
    <#
        .SYNOPSIS
        The sentences a deferred card adds, with a LEADING SPACE; '' when the licence is not deferred.

        .DESCRIPTION
        Exactly three sentences, so both dashboards bullet them one each. They split a body on
        (?<=[.!?])\s+(?=[A-Z0-9]), so each begins with a capital and ends with a full stop, and none is
        over 40 words:
          1. when the licence's assignment state last changed, and that it may not yet have been held for
             the window (the date is a state change, not the first assignment, so "has not yet been held"
             would claim what the audit did not measure);
          2. that the change is the most recent one to the assignment, which is not necessarily when the
             licence was first assigned -- Graph does not expose that date;
          3. that no saving is counted yet and when to look again; with -AnnualCost above zero it adds
             what removing the licence would then free.
        The card behind it books nothing, so none of the three uses booking voice: no "saves", no
        "Potential", no "Annual cost:" and no "savings:" label (the zero-fork rule).

        -WindowPhrase is the caller's own words for the window, e.g. 'the whole 90-day window this check
        reads'. The function does not invent one, so a card whose window is not 90 days says so itself; a
        trailing full stop is dropped. The amount is formatted the way every scenario formats a euro
        figure, "$([char]0x20AC)$($cost.ToString('N2', [cultureinfo]::InvariantCulture))", with the
        invariant culture's separators on every host, so it reads like the figures beside it on the card.

        -LicenseName is for a card that speaks of several licences: its first sentence then names the one
        this text is about, "The <name> license's assignment state last changed ...", in place of "The
        license's assignment state ...". The name is given without the word license, which the sentence
        adds. A blank name (empty, white space only or $null) or none gives the nameless sentence, byte
        for byte as it always was, so a card about one licence (095, 176) leaves it out. The other two
        sentences are the same either way.

        AN ADD-ON IS NOT A LICENSE IN ITS OWN RIGHT. When the trimmed name ends in "add-on" (any letter
        case), the first sentence reads "The <name>'s assignment state last changed ..." (no " license")
        and the second ends "... not necessarily when the add-on was first assigned." Only the end of the
        name decides: "Add-on Pack" and "Premium Per User add-ons" keep the license wording. The third
        sentence is the same for every name.

        Returns '' (never $null) for a $null or not-deferred decision, and for a deferred one whose day
        counts cannot be read: a number is never guessed.

        .PARAMETER Grace
        A decision from Get-LicenseGraceDecision or Get-LicenseGraceForSku.

        .PARAMETER WindowPhrase
        The window in the caller's words, spliced after "may not yet have been held for".

        .PARAMETER AnnualCost
        The licence's yearly cost. Above zero, the third sentence says what removing it would free.

        .PARAMETER LicenseName
        The name of the licence this text is about, without the word license ("Power BI Pro"), for a card
        that names several licences. It is trimmed. Blank or absent keeps "The license's". A name that
        ends in "add-on" is spoken of as an add-on, not as a license (see the description).

        .OUTPUTS
        string
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowNull()]
        $Grace,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$WindowPhrase,

        [decimal]$AnnualCost = 0,

        [string]$LicenseName = ''
    )

    if ($Grace -isnot [System.Collections.IDictionary] -or $Grace['Deferred'] -ne $true) { return '' }
    $held = 0
    $remaining = 0
    $countsKnown = [int]::TryParse([string]$Grace['DaysHeld'], [ref]$held) -and [int]::TryParse([string]$Grace['DaysRemaining'], [ref]$remaining)
    if (-not $countsKnown -or $held -lt 0 -or $remaining -lt 1) { return '' }

    $heldPhrase = 'less than a day ago'
    if ($held -gt 0) { $heldPhrase = (Get-LoaCountPhrase -Count $held -Singular 'day') + ' ago' }
    $remainingPhrase = Get-LoaCountPhrase -Count $remaining -Singular 'day'
    $window = $WindowPhrase.Trim().TrimEnd('.')

    $subject = "The license's"
    $assigned = 'license'
    if (-not [string]::IsNullOrWhiteSpace($LicenseName)) {
        $named = $LicenseName.Trim()
        if ($named.EndsWith('add-on', [System.StringComparison]::OrdinalIgnoreCase)) {
            $subject = "The $named's"
            $assigned = 'add-on'
        } else {
            $subject = "The $named license's"
        }
    }

    $text = " $subject assignment state last changed $heldPhrase, so it may not yet have been held for $window." +
        " The change is the most recent one to the assignment, which is not necessarily when the $assigned was first assigned."
    if ($AnnualCost -gt 0) {
        $text += " No saving is counted yet; consider reviewing it again in $remainingPhrase, and if it is still unused then, removing it would free about $([char]0x20AC)$($AnnualCost.ToString('N2', [cultureinfo]::InvariantCulture))/yr."
    } else {
        $text += " No saving is counted yet; consider reviewing it again in $remainingPhrase."
    }
    return $text
}

function Format-PolicyNameBulletSentences {
    <#
        .SYNOPSIS
        Render a list of policy names as ONE SENTENCE EACH, so both dashboards bullet them.

        .DESCRIPTION
        Owner request 2026-08-28: a Licensing Compliance Gap card rendered its CA policy
        names as a single parenthesised run-on ("... 6 Conditional Access policies (CA02
        [MFA] AllApps:AllUsers:IPv6_or_Country, CA03 [BLOCK] ..., CA06 [MFA] ...)"), which
        both dashboards show as one giant bullet.

        Neither renderer can break that up: formatRecBody() bullets a multi-sentence body
        ONE BULLET PER SENTENCE, splitting on the case-sensitive regex
        `(?<=[.!?])\s+(?=[A-Z0-9])`. So the only place the fix can live is the TEXT --
        each policy has to BE its own sentence. This helper builds exactly that.

        SPLITTER CONTRACT (the PR #107 glue class). Every sentence emitted here must begin
        with an [A-Z0-9] character or the renderer glues it onto the previous bullet
        instead of breaking. Two properties guarantee that and neither is decorative:
          * the numbered "<Kind> policy N of M:" prefix means the sentence never STARTS
            with the name's own opening double quote (a quote is not [A-Z0-9], so a
            bare-quoted name would glue);
          * $PolicyKind's first character is upper-cased here rather than trusted from the
            caller, so a caller passing 'risk-based CA' still yields a splittable sentence.
        The overflow tail starts with the literal "And", which is uppercase by construction.

        Names are QUOTED (PR-A convention): a Microsoft-managed preset name carries its own
        embedded colon ("Microsoft-managed: Multifactor authentication..."), which unquoted
        reads as a second clause rather than an identifier.

        Names render WHOLE and are never truncated (the S6 rule -- a policy name is an
        identifier and half of one is corrupt). Bounding is by COUNT: past $Cap, the
        remainder is disclosed as a count, so a withheld name is always accounted for.

        KNOWN LIMITATION, deliberately not "fixed" here: a customer policy name that itself
        contains a sentence boundary -- a period, then whitespace, then an upper-case letter
        or digit -- splits mid-name in both dashboards. That is a pre-existing property of
        the renderers' splitter and applies to every scenario's text equally. Mangling the
        name (collapsing the space, inserting an entity) would corrupt the identifier the
        customer has to search for in their own tenant, which is the worse failure.

        .PARAMETER Names
        The policy names, already split out of their ';'-joined UserContext field.

        .PARAMETER PolicyKind
        The SHORT label used in each sentence's prefix and in the overflow tail -- e.g. 'CA'
        renders "CA policy 1 of 6: ..." / "And 2 more CA policies apply.". The prefix
        capitalises it; the tail uses the caller's own casing (it is mid-sentence there).

        .PARAMETER Cap
        Maximum number of names given their own sentence. The rest become the count tail.

        .OUTPUTS
        One string of appended sentences, each ending with its period and a TRAILING space;
        empty string for an empty/null list.

        SPLICE CONTRACT -- callers write:  "<headline>. ${sentences}<next sentence>"
        i.e. the caller owns the space AFTER its own headline period, and the braces are
        required so the interpolation abuts the next sentence's first word. That form is
        deliberate and is NOT the repo's usual leading-space note idiom, for two reasons:
          * spacing is correct in BOTH states -- an empty return collapses to the caller's
            own ". <next>" with no double space, and a non-empty one needs no separator;
          * it keeps the splice point a REAL sentence boundary in the static source, which
            matters because tests/AssessmentTextBudget.Tests.ps1's leg (b) ratchet splits
            source literals with the renderer's own regex after collapsing every
            interpolation to one token. With a leading-space return the literal reads
            "...entitlement.X Next sentence" -- no period before the space -- so the gate
            GLUES two sentences that always split at runtime and reports a length nobody
            ever renders. With this form it reads "...entitlement. XNext sentence", which
            splits exactly where the dashboards split.
    #>
    param(
        [AllowNull()][AllowEmptyCollection()][string[]]$Names,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$PolicyKind,
        [ValidateRange(1, [int]::MaxValue)][int]$Cap = 8
    )
    if (-not $Names -or $Names.Count -eq 0) { return "" }
    $total = $Names.Count
    $shown = [Math]::Min($Cap, $total)
    # See SPLITTER CONTRACT above: the prefix must start [A-Z0-9], whatever the caller passed.
    $kindLead = $PolicyKind.Substring(0, 1).ToUpperInvariant() + $PolicyKind.Substring(1)
    $sb = [System.Text.StringBuilder]::new()
    for ($i = 0; $i -lt $shown; $i++) {
        # The closing quote sits INSIDE the sentence, before its terminal period, so the
        # period stays the last character and the splitter's lookbehind still matches.
        [void]$sb.Append("$kindLead policy $($i + 1) of ${total}: `"$($Names[$i])`". ")
    }
    $rest = $total - $shown
    if ($rest -gt 0) {
        $restVerb = if ($rest -eq 1) { 'applies' } else { 'apply' }
        [void]$sb.Append("And $(Get-LoaCountPhrase -Count $rest -Singular "more $PolicyKind policy" -Plural "more $PolicyKind policies") $restVerb. ")
    }
    return $sb.ToString()
}

function Get-MailboxFlowRecencyNote {
    <#
    .SYNOPSIS
        The single mail-flow RECENCY sentence carried by every distribution-shape /
        receive-only shared-mailbox conversion card (030-NeverSignedIn and 040-Dormant).

    .DESCRIPTION
        Owner question 2026-08-28, on a card reading "Distribution-shape mailbox -- 0 sent /
        102 received in 90d, 102 MB retained, and no interactive sign-in on record": what if
        most of those 102 receives landed in the past week? That would be an ACTIVE mailbox,
        and the card said nothing either way.

        WHAT THE DATA CAN AND CANNOT ANSWER (verified against Microsoft Learn 2026-08-28 --
        do not re-litigate, and do NOT reword any sentence here toward an ARRIVAL framing):
          * getEmailActivityUserDetail returns AGGREGATE period counts per user. A
            within-window temporal distribution of receives is not collected, so the literal
            ">50% of receives in the past week" is NOT computable. Nothing here may imply it.
          * office365ActiveUserDetail.exchangeLastActivityDate is documented as "The date when
            user last read or sent email" (Graph v1.0 resource reference), and the admin-centre
            Exchange activity report says the same ("The last time the user performed a read
            or send email activity"). RECEIVE is a separate metric and does NOT set it.
            This repo already states that fact on the card (FU-R2 / PR #206, the byte-twinned
            $workloadHistoryNote / $daWorkloadNote receive-only arm in 040 and 010): "receipt
            alone does not set Exchange's last-activity date; only sending or reading does."

        So the honest question this note answers is not "is mail still arriving" -- the
        header's own receive counter is the only evidence of that -- but "is anyone still
        WORKING this mailbox", which is the actionable half of the owner's question and an
        INPUT to the convert-vs-retire decision -- never a verdict on it (see NO PREFERENCE).
        Every sentence below therefore names the signal
        as a "send or read", never as arrival.

        SIX STATES, in evaluation order. The three unmeasured ones are deliberately distinct
        because they are different determinations, and the maximize-usable-signals directive
        is to state the determination rather than hedge a fact already in hand:
          1. NO ROW     -- ActiveUserDetail has no row for this user (UserContext.psm1:284
                           stamps 'ActiveUserDetail' into MissingDataSources on exactly that
                           condition). Genuinely unmeasured; name the cause.
          2. UNREADABLE -- row present, a value WAS reported, and it would not parse. Also
                           unmeasured, and NOT the same determination as state 3: the report
                           carried a date and this run could not read it, so claiming the
                           reports "record no send or read" would assert a measured absence
                           about data that was never measured (the RC2 class). Get-CopilotActiveApps
                           in this same file holds the identical line -- an app with an unreadable
                           date is not listed rather than given a made-up value.
          3. NO DATE    -- row present, the Exchange date genuinely blank. A MEASURED absence,
                           not a gap -- but it must never read as "no mail arrived", so the
                           sentence says that received mail alone does not set that date
                           (only a send or a read does). Draws NO conclusion, matching
                           the FU-R2 precedent for this identical state.
          4. LIVE       -- within $RecentDays: the mailbox is in live use.
          5. PLAIN      -- between the two bars: the date, with no characterization.
          6. UNREAD     -- at or beyond the stale bar: it may no longer be read by anyone.
        States 4-6 all STATE THE FACT AND STOP -- see NO PREFERENCE below.

        THRESHOLDS. $RecentDays = 7 is a real constant with three independent justifications:
        it is the owner's own framing ("the past week"); D7 is the shortest period Microsoft
        offers for these very reports, so a week is the finest recency band the data natively
        supports; and it is already this repo's "recent activity" window in
        SignInLogCollection.psm1's non-interactive profiling. The STALE bar is NOT a second
        invented constant -- it is the tenant's own -InactiveSignInDays (040:27's idiom,
        default 30). A hardcoded 30 would let a card say "may no longer be read" at 31 days on
        a run where the operator declared 60 days to be the dormancy bar, contradicting the
        very card it sits on ("no sign-in for 279d (flagged at 60+ days of inactivity)"). If a
        tenant sets the bar below 8 the middle band simply collapses; LIVE is tested first, so
        the two characterizations can never both apply.

        WHY THE CARD IS NOT CONTRADICTED. A recent send-or-read beside "no sign-in for 279d"
        is not a conflict: a DELEGATE's read is attributed to the mailbox owner without the
        owner ever signing in, which is precisely this population (see 040's BF-073 note --
        the one reference-run account matching the shape reads 1,972 of its 1,982 received
        messages). That reading strengthens the conversion advice rather than weakening it,
        which is why the LIVE state points at conversion and away from retirement.

        NO PREFERENCE (local review, 2026-08-29 -- HIGH). This note supplies the recency FACT
        and issues no recommendation of its own. It splices in FRONT of arms whose own option
        structure already presents the paths -- "May be a candidate for conversion..." with a
        savings badge attached, "Option 1 / Option 2", "Path A / Path B", "Consider whether
        conversion..." -- so a preference clause here argues with the card's own action
        guidance one bullet later. The UNREAD state originally closed "-- consider whether the
        address can be retired rather than converted", which rendered immediately before the
        card recommended conversion and booked its money. The fact alone carries the signal;
        the card's existing options remain the sole action guidance. Do NOT reintroduce a
        recommendation clause in any state, and do not make the arms' conversion sentences
        conditional instead -- that is long-pinned arm text and money-line structure.
        The LIVE arm broke the same rule in the other direction and was trimmed for it
        (CodeRabbit, PR #219): it closed "conversion preserves that, while retiring it would
        break the senders feeding it", which AGREES with the offer instead of contradicting
        it -- but a preference is a preference, and on the blocked and MDO arms it fronted an
        Option 1 / Option 2 structure that deliberately presents both paths. Every dated
        state now ends at the fact.

        SPLICE CONTRACT -- the Format-PolicyNameBulletSentences form, NOT the repo's usual
        leading-space note idiom. Callers write:  "<headline>. ${note}<next sentence>"
        The return is one sentence with a TRAILING space and no leading space, so:
          * spacing is correct in both states (an empty return, unreachable today, would
            collapse cleanly to the caller's own ". <next>");
          * the splice point stays a REAL sentence boundary in the STATIC SOURCE, which
            tests/AssessmentTextBudget.Tests.ps1 leg (b) requires -- it collapses every
            interpolation to one token, so a leading-space form would read "record.X Next"
            (no whitespace after the period), glue two sentences that always split at
            runtime, and report a length nobody renders. This form reads "record. XNext".
        Capital initial and terminal period: both dashboards bullet on
        (?<=[.!?])\s+(?=[A-Z0-9]), so a lowercase start would glue (the PR #107 class). The
        sentence is a FINDING and must never lead "NOTE:"/"CAUTION:" -- the callout renderer
        would eject it from the bullet list.

        MONEY: none. Every caller splices this BEFORE its own trailing money line, so the euro
        badge still chips (the PR #200 money-sentence-LAST contract).

    .PARAMETER Ctx
        The [UserContext]. DELIBERATELY UNTYPED: Helpers.psm1 has no `using module
        Classes.psm1`, and standalone importers must parse without the type (the
        Get-WinningRecommendation precedent). Only .ActiveUser and .MissingDataSources are
        read, both property-guarded.

    .PARAMETER Tenant
        TenantContext hashtable; only 'InactiveSignInDays' is read, ContainsKey-guarded.

    .PARAMETER RecentDays
        The LIVE bar. See THRESHOLDS above before changing it.

    .PARAMETER Now
        Injectable clock, UTC, mirroring Build-UserContext's own $Now so day counts are
        computed the same way everywhere.

    .OUTPUTS
        One sentence, trailing space, never empty.
    #>
    param(
        [AllowNull()]$Ctx,
        [AllowNull()][hashtable]$Tenant,
        [ValidateRange(1, [int]::MaxValue)][int]$RecentDays = 7,
        [datetime]$Now = [datetime]::UtcNow
    )

    # State 1 -- no row at all. UserContext.psm1:284 adds the marker on exactly `-not $au`, so
    # the marker and a null ActiveUser are the same condition upstream; BOTH are read because
    # a hand-built fixture may set one and not the other, and reading only one would let the
    # other silently take a dated branch with no date to render.
    $auRow = if ($Ctx) { $Ctx.ActiveUser } else { $null }
    $missing = if ($Ctx -and $Ctx.MissingDataSources) { @($Ctx.MissingDataSources) } else { @() }
    if (-not $auRow -or ($missing -contains 'ActiveUserDetail')) {
        return "The usage reports carry no activity row for this mailbox, so how recently anyone sent or read from it could not be determined. "
    }

    # PSObject.Properties rather than a bare $auRow.'Exchange Last Activity Date': the row is a
    # raw Import-Csv object, and a trimmed report (or a fixture built from a narrower shape)
    # simply has no such column. A bare read throws under Set-StrictMode -Version Latest, which
    # several sibling modules set -- TargetLicense.psm1:843 records the same trap.
    $rawDate = $null
    $prop = $auRow.PSObject.Properties['Exchange Last Activity Date']
    if ($prop) { $rawDate = [string]$prop.Value }

    # States 2 and 3 are SEPARATE determinations and must never be collapsed (CodeRabbit,
    # PR #219). A blank cell is a measured absence; a value this run could not read is an
    # unmeasured one, and saying the reports "record no send or read" about it asserts a
    # measurement that never happened -- the RC2 class. Get-CopilotActiveApps (this file)
    # holds the same line for the same reason: an app with an unreadable date is not listed.
    $dt = [datetime]::MinValue
    $hasRawDate = -not [string]::IsNullOrWhiteSpace($rawDate)
    $parsed = $hasRawDate -and
              [datetime]::TryParse($rawDate, [System.Globalization.CultureInfo]::InvariantCulture,
                                   [System.Globalization.DateTimeStyles]::RoundtripKind, [ref]$dt)

    # State 2 -- UNREADABLE. Name the parse failure; never a measured-absence claim, and never
    # the raw value itself (it is report data of unknown shape and would land unescaped in two
    # HTML dashboards).
    if ($hasRawDate -and -not $parsed) {
        return "The usage reports carry a last send or read date for this mailbox that could not be read, so how recently anyone worked it could not be determined. "
    }

    # State 3 -- NO DATE. A MEASURED absence: state the fact and the mechanism, and draw no
    # conclusion (the FU-R2 precedent for this exact state). The "received mail alone does
    # not set" clause is load-bearing: without it a blank date reads as "no mail arrived",
    # contradicting the receive counter in the card's own headline. Reworded v0.9.205
    # (owner wording, card-wording round): same fact, fewer words, still no preference.
    if (-not $parsed) {
        return "Received mail alone does not set Exchange's last-activity date; only sending or reading does, so the date of last real use is unknown. "
    }

    # Negative clamp: the usage reports lag 24-48h and carry their own refresh date, so a
    # same-day row can sit marginally ahead of UtcNow, which would otherwise render "-1 days
    # ago". 0 is the honest floor, and "0 days ago" is already shipped wording here -- 040:404
    # renders DaysSinceLastWorkloadActivity, computed the same [int]-of-TotalDays way, for a
    # same-day workload date. The date arithmetic mirrors Build-UserContext exactly: parsed
    # InvariantCulture/RoundtripKind, subtracted from an injectable UTC $Now.
    $days = [int]($Now - $dt).TotalDays
    if ($days -lt 0) { $days = 0 }
    $dateStr = $dt.ToString('yyyy-MM-dd')
    $lead = "The most recent send or read recorded on this mailbox is $dateStr, $(Get-LoaCountPhrase -Count $days -Singular 'day') ago"

    # State 4 -- LIVE. Fact only, exactly like state 6: the closing clause used to read
    # "conversion preserves that, while retiring it would break the senders feeding it",
    # which is a directional preference and so violated this function's own NO PREFERENCE
    # contract -- the same defect as the UNREAD arm, pointing the other way (CodeRabbit,
    # PR #219). "in live use" survives because it is a pure consequence of a send or read
    # inside the window, with no recommendation attached.
    if ($days -le $RecentDays) {
        return "$lead, so the mailbox is in live use. "
    }

    $staleDays = if ($Tenant -and $Tenant.ContainsKey('InactiveSignInDays')) { [int]$Tenant.InactiveSignInDays } else { 30 }

    # State 6 -- UNREAD. Two constraints, both learned from review. (a) Deliberately about
    # READING, not arrival: the card's own receive counter is non-zero by construction, so an
    # "inbound flow is winding down" claim would contradict the sentence it sits beside -- and
    # the arrival vocabulary is disclaimed above, so no state may say "mail arriving".
    # (b) FACT ONLY, no recommendation: see the NO PREFERENCE block in the docstring.
    if ($days -ge $staleDays) {
        return "$lead, so it may no longer be read by anyone. "
    }

    # State 5 -- PLAIN. Between the bars, the date carries no characterization.
    return "$lead. "
}

#endregion

#region Run identity (the report post-processors)

function Get-LoaRunStamp {
    <#
    .SYNOPSIS
        The run stamp (yyyyMMdd_HHmmss) of an artifact the audit named, or $null.
    .DESCRIPTION
        Every file one audit run writes is named M365_<Kind>_<yyyyMMdd_HHmmss>.<ext>. Only that shape carries a run identity:
        a custom name, a renamed copy or a "_DEMO" variant has none, so nothing is paired with it implicitly.
    #>
    param([AllowNull()][AllowEmptyString()][string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $null }
    $name = [System.IO.Path]::GetFileName($Path)
    if ($name -match '^M365_[A-Za-z]+_([0-9]{8}_[0-9]{6})\.[A-Za-z0-9]+$') { return $Matches[1] }
    return $null
}

function Resolve-LoaRunCompanion {
    <#
    .SYNOPSIS
        The file of the same audit run as a chosen primary artifact: its exact path, or $null.
    .DESCRIPTION
        Returns <Prefix>_<stamp>.<Extension> in the primary's own folder, where <stamp> is the primary's run stamp (Get-LoaRunStamp).
        NEVER a file of another run: there is no search by file time and no wildcard, so a folder holding many runs cannot lend one
        run's names or figures to another. $null when the primary carries no run stamp or the file does not exist; the caller omits
        that section, or stops with the name it expected where the input is required.
    .PARAMETER AnchorPath
        The primary artifact the operator chose (a report CSV or a summary text), absolute or relative to the current location.
    .PARAMETER Prefix
        The companion's name up to the stamp, e.g. 'M365_ExecutiveSummary'.
    .PARAMETER Extension
        The companion's extension without the dot, e.g. 'csv'.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$AnchorPath,
        [Parameter(Mandatory)][string]$Prefix,
        [Parameter(Mandatory)][string]$Extension
    )
    $stamp = Get-LoaRunStamp -Path $AnchorPath
    if (-not $stamp) { return $null }
    $anchorFull = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($AnchorPath)
    $candidate = [System.IO.Path]::Combine([System.IO.Path]::GetDirectoryName($anchorFull), "${Prefix}_$stamp.$Extension")
    if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
    return $null
}

#endregion

Export-ModuleMember -Function @(
    'Get-LoaCaEvidenceView', 'Get-LoaRoleEvidenceToken', 'Get-LoaAdminRoleCertainty', 'Test-LoaAdminStatusUnresolved', 'Test-LoaCaScopeUnresolved', 'Get-LoaCaUncheckedSentence', 'Set-LoaAdminEvidenceHold',
    'Get-LoaRunStamp',
    'Resolve-LoaRunCompanion',
    'ConvertTo-CsvLine',
    'ConvertTo-CsvSafeValue',
    'ConvertTo-CsvSafeRows',
    'ConvertTo-XlsxSafeRows',
    'Write-Log',
    'Initialize-LogFile',
    'Invoke-GraphWithRetry',
    'Get-GraphRetryAfterDelay',
    'Get-LoaGraphFailureInfo',
    'Get-LoaPimGroupReadState',
    'Read-GraphListComplete',
    'Reset-LoaGroupMembershipState',
    'Set-LoaGroupVisibility',
    'Test-LoaMembershipUnavailable',
    'Get-LoaMembershipWarning',
    'Get-LoaGroupReadEvidence',
    'Test-EvidenceEnumerationComplete',
    'Get-Intensity',
    'ConvertTo-NumericField',
    'ConvertTo-DoubleField',
    'ConvertTo-LoaWholeNumber',
    'ConvertTo-StableDecimal',
    'Import-CsvStripBom',
    'Download-GraphReport',
    'Download-GraphReportNoPeriod',
    'Resolve-SkuFriendlyName',
    'Format-LoaLicenseList',
    'Format-LoaLicenseErrorEvidence',
    'Get-SkuMonthlyPrice',
    'Get-CpcFamilyFloorPrice',
    'Test-CpcEnterpriseSku',
    'Test-CpcRequiresSuitePrereq',
    'Get-StandaloneAppsSkus',
    'Get-WindowsStandaloneSkus',
    'Get-IntuneStandaloneSkus',
    'Get-AipDependencyFinding',
    'Get-IntuneDependencyFinding',
    'Get-IntuneAppProtectionState',
    'Get-IntuneAppProtectionLeg',
    'Get-IntuneAppProtectionSentence', 'Test-LoaIntuneReachGap',
    'Get-EntraGovernanceState',
    'Get-EntraGovernanceText',
    'Get-MdoDependencyFinding',
    'Get-StandaloneEntraP1Note',
    'Get-CopilotCoHeldNote',
    'Test-SkuListHasTeamsBase',
    'Get-TeamsDependentAddonNote',
    'Get-TeamsContinuityForSwap',
    'Get-LoaRetainedTeamsState',
    'Get-AppsForBusinessScaNote',
    'Test-HasHumanTeamsSignal',
    'Test-HasHumanPbiSignal',
    'Get-HumanPbiSignalPhrase',
    'Get-HumanAppUseEvidence',
    'Get-AutomationOverrideNote',
    'Test-IdentityOnlyLicenseStack',
    'Get-LoaCopilotUse',
    'Get-LoaCopilotPlanEvidence',
    'ConvertFrom-LoaCopilotPlanEvidence',
    'Get-LoaCopilotPlanGate',
    'Get-LoaCopilotPlanGateForUser',
    'Get-LoaCopilotEvidenceSentence',
    'Get-LoaCopilotLabelNote',
    'Set-LoaCopilotPlanHold',
    'Set-LoaCopilotUseHold',
    'Test-LoaIdleCardPresent',
    'Get-CopilotActiveApps',
    'Get-TenantFamilyInfo',
    'Resolve-SkuCanonicalBase',
    'Get-CombinedArbitrageSeats',
    'Get-PremiumSuiteSet',
    'Test-IsPremiumSuite',
    'Test-PbiPremiumCapacitySku',
    'Test-HasPstnEvidence',
    'Test-HoldsTelephonyLicence',
    'Get-PstnUnmeasuredCause',
    'Get-LoaTeamsPhoneGate',
    'Set-LoaTeamsPhoneHold',
    'Get-LoaTelephoneActivityEvidence',
    'Get-LoaTeamsPhoneExportGate',
    'Get-LoaRemovalGate',
    'Join-LoaRemovalGate',
    'Set-LoaRemovalHold',
    'Add-LoaTeamsPhoneVerifyNote',
    'Add-LoaTeamsPhoneRemovalNote',
    'Test-PstnDataComplete',
    'Get-ComplianceNettingAddon',
    'Get-MailboxQuotaGB',
    'Test-SkuKnown',
    'Test-SkuUnderstood',
    'Test-SkuRecognisedFree',
    'Test-SkuIsTenantLevel',
    'Get-SkuRetiredDate',
    'Get-SkuRetiredMonth',
    'Test-SkuIsUnassessedApp',
    'Test-SkuIsAssessable',
    'Get-UnassessedLicenceClause',
    'Add-UnassessedLicenceClaim',
    'Test-UnassessedClaimBooked',
    'Get-LoaUnknownSkus',
    'Get-LoaUnpricedPaidSkus',
    'Get-LoaPaidPool',
    'Test-SkuIsPerServerLicense',
    'Test-SkuIsTeamsRoomsLicense',
    'Test-SkuIsTeamsRoomsLegacyPremium',
    'Test-SkuIsTeamsRoomsProCurrent',
    'Get-TeamsRoomsBasicOpportunity',
    'Get-PlanCapabilities',
    'Merge-UserCapabilities',
    'Initialize-SkuData',
    'Resolve-GroupMembersWithCache',
    'Get-AvailableDataTokens',
    'Test-DisabledForRemoval',
    'Test-SkuClaimedByPrior',
    'Get-WinningRecommendation',
    'Get-PriorClaimedSkus',
    'Get-PaidSkuStack',
    'Get-UnpricedLicenseClause',
    'Format-LicenseNameList',
    'Test-SkuBundlesEntraP2',
    'Test-SkuIsNoTeams',
    'Test-SkuBundlesCpcPrereq',
    'Test-SkuGrantsMailbox',
    'Get-SkuMailboxGrant',
    'Get-MailboxReplacementPlan',
    'Get-MailboxSizeReading',
    'Get-ArchiveSizeReading',
    'Get-LoaArchiveProvisioning',
    'Test-ActivityReportRowAbsent',
    'Get-LoaSharePointCountReading',
    'Get-LoaMailCountReading',
    'Get-LoaCalendarUseReading',
    'Get-LoaCalendarUsePhrase',
    'Get-LoaCalendarConversionAdvice',
    'Test-SkuIsArchiveAddOn',
    'Get-RetainedArchiveEntitlement',
    'Get-SwitchedOffArchiveLicenses',
    'Test-LicenseArchivePlanOff',
    'Get-SwitchedOffArchiveClause',
    'Test-SkuProvidesExchangeKiosk',
    'Get-SwitchedOffKioskLicenses',
    'Get-KioskKeepingSwapTarget',
    'Get-LicensesWithPlanSwitchedOff',
    'Get-SwitchedOffPlanClause',
    'Get-LoaCarriedRowTokens',
    'Get-LoaEffectiveSkuSet',
    'Get-LoaPersonalEffectiveSkuSet',
    'Get-LoaUserLicenseOffEntry',
    'Get-LoaLicenseEffectiveSet',
    'Resolve-LoaPlanTokenName',
    'Test-SkuInCatalogue',
    'Test-SkuGrantsPowerBiPro',
    'Test-SkuEntitlesWindowsEnterprise',
    'Get-CpcPrereqSurvivors',
    'Get-LoaAvdSurvivor',
    'Test-ComplianceTokenSurvives',
    'Get-SkuTokenSupply',
    'Test-SkuCarriesArchiveAddOnBase',
    'Get-DesktopActivationCount',
    'Test-SharedMbxConversionClaimed',
    'Test-LegacyServiceReplacementBooked',
    'Test-ForwardingReclaimBooked',
    'Test-FullCostRemovalClaimed',
    'Test-AnyFullRemovalClaimed',
    'Test-DormancyRemovalPresent',
    'Test-WholeAccountRouteBooked',
    'Test-ExoDataVerified',
    'Get-LoaMailboxLocation',
    'Test-NoCloudMailbox',
    'Test-MdoCoverageDomainScopeOnly',
    'Test-HoldQuestionAnswered',
    'Get-NoCloudMailboxHoldNote',
    'Get-HoldDisclosure',
    'Get-LoaHoldKindPhrase',
    'Get-LoaHoldWording',
    'Get-LoaHoldEvidenceLabel',
    'Get-UnlicensedOneDriveRetentionFact',
    'Get-LoaOneDriveStorageState',
    'Get-LoaOneDriveSupplier',
    'Get-LoaOneDriveFitAfterSwap',
    'Get-LoaWorkloadOneDriveEvidence',
    'Get-LoaExchangeMailboxRight',
    'Get-LoaMailboxNeed', 'Test-LoaPlanHoldsMailbox',
    'Test-LoaMailProtocolValueUsed', 'Get-LoaMailProtocolReading', 'Test-LoaSkuCarriesFullExchange',
    'Test-LoaFullExchangeRemains', 'Get-LoaMailProtocolMoveGate',
    'Clear-LoaWorkloadDataDiagnostic',
    'Add-LoaWorkloadDataDiagnostic',
    'Get-LoaWorkloadDataDiagnostic',
    'Get-ExoRetentionLicenseNote',
    'ConvertFrom-LoaDlpSenderGroupEntry', 'Get-LoaExchangeDlpCover', 'Get-LoaExchangeDlpGate', 'Get-LoaExchangeDlpMoveGate', 'Test-LoaMailboxRetired', 'Get-LoaExchangeDlpRemovalGate', 'Set-LoaExchangeDlpRemovalHold', 'Add-LoaExchangeDlpRemovalNote', 'Test-LoaServiceAccount', 'Test-LoaHoldsExchangeDlpRight',
    'Get-LoaDlpAllScope', 'Get-LoaDlpPremiumAllScope', 'Get-LoaDlpSimulationOnlyWorkload', 'Test-LoaDlpAllMayReach', 'Get-LoaDlpLimitedPremiumNote',
    'Test-LoaDlpPremiumSimulationOnly', 'Test-LoaDlpTargetSimulationOnly', 'Test-LoaDlpEnforcedMayReach',
    'Test-HasMailboxEvidence',
    'Get-DuplicateNameLookup',
    'Get-LoaCountPhrase',
    'Get-LoaAnalysisGapLine',
    'Get-LicenseGroupNote',
    'Get-LoaLicenseStateEvidence',
    'Get-LoaRemovableDirectLicense',
    'Get-LicenseGraceDecision',
    'Get-LicenseGraceForSku',
    'Get-LicenseGraceDeferralText',
    'Format-PolicyNameBulletSentences',
    'Get-MailboxFlowRecencyNote',
    'Test-AuditLogAbsenceMeasurable',
    'Get-AuditLogWindowPhrase',
    'Test-HoldsCopilotLicence',
    'Set-AuditLogContextFields',
    'Test-AuditLogFamilyConfirmed',
    'Test-AuditLogHumanUse',
    'Get-AuditLogUseItem',
    'Get-PowerPlatformUseClause',
    'Test-AuditLogCopilotPromptVerified',
    'Get-AuditLogCopilotUse',
    'Get-AuditLogCopilotHostCount',
    'Get-AuditLogCopilotSummaryState',
    'Test-AuditLogAgentAuthoringBlocksF1',
    'Get-AuditLogF1RightsItem',
    'Test-AuditLogFirstPartyAgentUse'
)
