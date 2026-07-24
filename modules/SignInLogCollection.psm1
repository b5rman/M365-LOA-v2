# SignInLogCollection.psm1 - Non-interactive sign-in log profiling for automation detection
#
# Queries the Graph beta auditLogs/signIns endpoint per candidate with
# $filter=... signInEventTypes/any(t: t eq 'nonInteractiveUser') to build a per-user
# NI signature (event volume, app diversity, device binding). 030/040 use the verdict
# to tell unattended automation from a user's device refreshing tokens.
# Requires AuditLog.Read.All + Directory.Read.All (application). Tenant needs Entra ID
# P1/P2 or the endpoint errors -- ANY failure soft-fails the whole collection
# (SignInLogLoaded=$false) so scenarios keep their pre-existing hedged wording.
# beta, not v1.0: Microsoft's own how-to uses beta for the signInEventTypes filter
# (verified 2026-07-09). BaseUri is a parameter so a later v1.0 switch is one line.
# Window: 7 days (Bruno 2026-07-09) -- constant traffic is the defining automation trait;
# candidates whose NI activity is 8-30 days old profile empty -> Inconclusive (safe).
# Pacing (2026-07-19): the signIn resource has a documented Graph throttle of 5 requests
# per 10 seconds per app per tenant (Microsoft Graph service-specific throttling limits) --
# far tighter than the report-download endpoints GraphCollection.psm1 parallelizes. Firing
# candidates concurrently would blow through that ceiling and trigger 429-retry overhead
# that costs more than it saves, so this collector paces every individual request (not just
# once per candidate -- a multi-page candidate's page 2/3 count against the same ceiling)
# to a deliberate minimum interval instead. Invoke-GraphWithRetry's OWN internal retries
# (on a 429/5xx) are floored at the same interval via -MinRetryDelaySeconds, so a retry
# invisible to this outer pacing can't undercut it either. A live Write-Progress status
# bar reports progress across a run, since a 100+ candidate run genuinely takes minutes no
# matter how the code is written -- Graph itself won't go faster than its own documented
# limit. Pacing clock fix (2026-07-19, Bruno-reported live-run slowness): the clock now
# marks request START, not finish -- an earlier version reset it AFTER the request
# completed, so a request's own round-trip time was pure overhead stacked on top of the
# interval instead of counting toward it, making every run measurably slower than the
# throttle actually requires. cubic then caught a second gap in the same area: if
# Invoke-GraphWithRetry retries internally, the true last HTTP attempt fires later than
# this call's own start, so the outer clock (anchored to that start) can understate how
# recently a request actually fired -- closed via Invoke-GraphWithRetry's new
# -LastAttemptStopwatch [ref] param, which the outer clock re-syncs from after the call.

function Get-NiCandidateUpns {
    <#
    .SYNOPSIS
        Selects the licensed UPNs worth profiling for non-interactive sign-in activity:
        recent NI traffic with either no interactive sign-in at all, or a stale one.
    .DESCRIPTION
        A candidate must (1) hold a license (be present in UserLicenseMap and not marked
        '[UNLICENSED]'), (2) have a lastNonInteractiveSignInDateTime within
        InactiveSignInDays of Now, and (3) have EITHER no lastSignInDateTime at all
        (never-interactive) OR one older than InactiveSignInDays (stale interactive).
        A user whose interactive sign-in is still fresh is excluded -- they are already
        a known active human, not an NI-profiling candidate. Returns a sorted array.
    #>
    param(
        [hashtable]$UserLicenseMap,
        [hashtable]$LkpSignIn,
        [int]$InactiveSignInDays = 30,
        [datetime]$Now = [datetime]::UtcNow
    )
    $candidates = [System.Collections.Generic.List[string]]::new()
    if (-not $LkpSignIn) { return @() }
    foreach ($entry in $LkpSignIn.GetEnumerator()) {
        $upn = $entry.Key
        if (-not $UserLicenseMap -or -not $UserLicenseMap.ContainsKey($upn)) { continue }
        if ($UserLicenseMap[$upn] -eq '[UNLICENSED]') { continue }
        $sia = $entry.Value
        if (-not $sia) { continue }
        $rawNi = $sia['lastNonInteractiveSignInDateTime']
        if (-not $rawNi) { continue }
        $niDt = [datetime]::Parse([string]$rawNi, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
        if ([int]($Now - $niDt).TotalDays -ge $InactiveSignInDays) { continue }   # NI not recent
        $rawSignIn = $sia['lastSignInDateTime']
        if ($rawSignIn) {
            $siDt = [datetime]::Parse([string]$rawSignIn, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
            if ([int]($Now - $siDt).TotalDays -lt $InactiveSignInDays) { continue }  # interactive is fresh
        }
        [void]$candidates.Add($upn)
    }
    return @($candidates | Sort-Object)
}

function ConvertTo-NiUserProfile {
    <#
    .SYNOPSIS
        Aggregates a collection of beta auditLogs/signIns rows into a per-user
        non-interactive sign-in signature.
    .DESCRIPTION
        Returns @{EventCount;DistinctApps;TopApps;DeviceBoundCount;DeviceBoundPct;
        DistinctIPs;OsSeen;LegacyAuthCount}. App names are merged case-insensitively
        (the first casing seen wins for display). DeviceBoundPct is an int percentage
        of rows carrying a non-empty deviceDetail.deviceId, 0 when there are no rows
        (no divide-by-zero). Never returns $null -- an empty/null Rows collection still
        yields an EventCount 0 profile so callers can always assess it.
    #>
    param([object[]]$Rows)
    $apps = @{}; $ips = @{}; $os = @{}
    $deviceBound = 0; $legacy = 0; $count = 0
    foreach ($row in @($Rows)) {
        if (-not $row) { continue }
        $count++
        $app = ('' + $row.appDisplayName).Trim()
        if ($app) {
            $appKey = $app.ToLowerInvariant()
            if ($apps.ContainsKey($appKey)) { $apps[$appKey].N++ } else { $apps[$appKey] = @{ Name = $app; N = 1 } }
        }
        $dev = $row.deviceDetail
        if ($dev -and ('' + $dev.deviceId).Trim()) { $deviceBound++ }
        if ($dev -and ('' + $dev.operatingSystem).Trim()) { $os[('' + $dev.operatingSystem).Trim()] = $true }
        $ip = ('' + $row.ipAddress).Trim()
        if ($ip) { $ips[$ip] = $true }
        $client = ('' + $row.clientAppUsed).Trim()
        if ($client -and $client -notin @('Browser', 'Mobile Apps and Desktop clients')) { $legacy++ }
    }
    $topApps = @($apps.Values | Sort-Object -Property @{Expression={$_.N};Descending=$true}, @{Expression={$_.Name}} | Select-Object -First 3 | ForEach-Object { $_.Name })
    return @{
        EventCount       = $count
        DistinctApps     = $apps.Count
        TopApps          = $topApps
        DeviceBoundCount = $deviceBound
        DeviceBoundPct   = if ($count -gt 0) { [int][math]::Round(100.0 * $deviceBound / $count) } else { 0 }
        DistinctIPs      = $ips.Count
        OsSeen           = @($os.Keys | Sort-Object)
        LegacyAuthCount  = $legacy
    }
}

function Get-NiSignatureAssessment {
    <#
    .SYNOPSIS
        Classifies a non-interactive sign-in profile as Automation, UserDevice, or
        Inconclusive, with a customer-facing evidence sentence.
    .DESCRIPTION
        Automation: at least 5 events, 0% device-bound, and 2 or fewer distinct apps --
        steady, narrow, un-enrolled traffic consistent with unattended automation.
        UserDevice: 50%+ device-bound OR 5+ distinct apps -- consistent with a user's
        enrolled device or apps refreshing tokens. Anything else (including 0 events) is
        Inconclusive. Evidence text is advisory ("consistent with", never a directive)
        and never uses the word "recommendation".
    #>
    param([hashtable]$NiProfile, [int]$WindowDays = 7)
    if (-not $NiProfile -or $NiProfile.EventCount -eq 0) {
        return @{ Verdict = 'Inconclusive'; Evidence = " Non-interactive sign-in log (last $WindowDays days): no events recorded in the window -- too little recent data to characterize the sign-in pattern." }
    }
    $n = [int]$NiProfile.EventCount
    $apps = [int]$NiProfile.DistinctApps
    $pct = [int]$NiProfile.DeviceBoundPct
    $appList = if (@($NiProfile.TopApps).Count -gt 0) { " ($(@($NiProfile.TopApps) -join ', '))" } else { '' }
    $base = " Non-interactive sign-in log (last $WindowDays days): $n event$(if ($n -ne 1) {'s'}), $apps distinct application$(if ($apps -ne 1) {'s'})$appList, $pct% from a registered device."
    # Run-review item E (2026-07-24, real-tenant finding): 86 NI events from 'Microsoft
    # Authenticator App' alone (0% device-bound -- a personal, unenrolled phone) matched the
    # Automation signature and produced "convert to a Workload Identity" advice for what is
    # almost certainly a human's phone doing MFA/passwordless checks. An unattended service
    # account does not run Authenticator. When EVERY observed app is a companion app, the
    # Automation verdict must not fire; the account reads Inconclusive with evidence that
    # explains the phone pattern (040's NI-recency branch keeps its own hedged reclaim for
    # the zero-activity population, so dormant accounts keep their money).
    $topAppsList = @($NiProfile.TopApps)
    $isCompanionOnly = ($topAppsList.Count -gt 0) -and
        (@($topAppsList | Where-Object { $_ -notmatch '(?i)authenticator' }).Count -eq 0)
    if ($n -ge 5 -and $pct -eq 0 -and $apps -le 2 -and -not $isCompanionOnly) {
        return @{ Verdict = 'Automation'; Evidence = "$base This pattern -- steady traffic, a narrow application set, and no registered device -- is consistent with unattended automation rather than a user's device." }
    }
    if ($isCompanionOnly -and $n -ge 5 -and $pct -eq 0) {
        return @{ Verdict = 'Inconclusive'; Evidence = "$base The traffic consists of Microsoft Authenticator sign-ins -- typically a user's phone performing MFA or passwordless checks, which keeps an account's non-interactive trail alive without indicating unattended automation." }
    }
    if ($pct -ge 50 -or $apps -ge 5) {
        return @{ Verdict = 'UserDevice'; Evidence = "$base This pattern is consistent with a user's enrolled device or apps refreshing tokens, not unattended automation." }
    }
    return @{ Verdict = 'Inconclusive'; Evidence = "$base The pattern is not distinctive enough to characterize either way." }
}

function Get-PaceSleepMs {
    <#
    .SYNOPSIS
        Computes the milliseconds to sleep before the next Graph request so
        consecutive requests to a throttled resource never exceed a minimum
        interval. Pure and clock-free -- the caller supplies the elapsed time.
    .DESCRIPTION
        Returns 0 when ElapsedSinceLastRequestMs is $null (no prior request this
        run -- nothing to pace against) or once MinIntervalMs has already elapsed.
        Otherwise returns the remaining milliseconds needed to reach MinIntervalMs.
    #>
    param(
        [Nullable[long]]$ElapsedSinceLastRequestMs,
        [int]$MinIntervalMs = 2200
    )
    if ($null -eq $ElapsedSinceLastRequestMs) { return 0 }
    $remaining = $MinIntervalMs - $ElapsedSinceLastRequestMs
    if ($remaining -le 0) { return 0 }
    return [int]$remaining
}

function New-PaceStopwatch {
    <#
    .SYNOPSIS
        Thin wrapper around [System.Diagnostics.Stopwatch]::StartNew() that marks the
        start of a fresh pacing interval.
    .DESCRIPTION
        Exists purely as a mockable seam: Pester cannot mock a static .NET method call
        directly, so Get-SignInLogData resets its pacing clock through this function
        instead of calling [System.Diagnostics.Stopwatch]::StartNew() inline. This lets
        tests assert HOW MANY TIMES the clock was reset (e.g. once per request attempt,
        success or failure) without depending on real wall-clock timing.
    #>
    [System.Diagnostics.Stopwatch]::StartNew()
}

function Get-SignInLogData {
    <#
    .SYNOPSIS
        Downloads and profiles non-interactive sign-in activity for a set of candidate
        UPNs over a lookback window, returning per-user profiles and assessments plus a
        SignInLogLoaded flag.
    .DESCRIPTION
        Queries beta auditLogs/signIns per candidate (one $filter per UPN) at the
        endpoint-maximum page size ($top=999 -- the throttle below counts requests, not
        rows, so one big page beats three small ones), paging via @odata.nextLink up to
        MaxPagesPerUser as a backstop for extreme accounts. A failure on the FIRST candidate is
        treated as structural (permission not consented, tenant lacks Entra ID P1/P2, or
        the endpoint is unavailable) and soft-fails the WHOLE collection
        (SignInLogLoaded=$false, empty maps) so 030/040 keep their pre-existing hedged
        wording rather than reading a missing profile as "confirmed automation" or
        "confirmed user". A failure on a LATER candidate only drops that one UPN --
        the accounts already profiled keep their assessment. MaxCandidates caps the
        number of Graph queries issued per run; any overflow is recorded in
        SkippedWarnings rather than silently dropped. Every individual request (across
        candidates and across a candidate's own pages) is paced at least
        MinRequestIntervalMs apart, START-to-START, to stay under Graph's documented
        5-requests-per-10-seconds-per-app-per-tenant limit for the signIn resource, and
        progress is reported live via Write-Progress. The pacing clock marks the moment
        a request is ABOUT TO fire (not when the previous one finished), so a request's
        own round-trip time counts toward the interval instead of adding on top of it,
        and it fires unconditionally before every attempt -- success or failure -- so a
        mid-run failure can never leave it stale. Invoke-GraphWithRetry's own internal
        429/5xx retries are floored at the same interval (-MinRetryDelaySeconds), so a
        retry the outer pacing can't see doesn't undercut it either; -LastAttemptStopwatch
        additionally re-syncs the outer clock to the true last internal attempt after the
        call returns, so a request that DID retry internally doesn't make the next
        request appear more overdue than it really is.
    #>
    [CmdletBinding()]
    param(
        [string[]]$CandidateUpns = @(),
        [int]$LookbackDays = 7,
        [int]$MaxPagesPerUser = 3,
        [int]$MaxCandidates = 300,
        [System.Collections.Generic.List[string]]$SkippedWarnings,
        [datetime]$Now = [datetime]::UtcNow,
        [string]$BaseUri = 'https://graph.microsoft.com/beta',
        [int]$MinRequestIntervalMs = 2200
    )
    $result = @{ UserNiAssessment = @{}; UserNiProfile = @{}; SignInLogLoaded = $false; CandidateCount = @($CandidateUpns).Count; QueriedCount = 0 }
    if (@($CandidateUpns).Count -eq 0) { $result.SignInLogLoaded = $true; return $result }
    $toQuery = @($CandidateUpns)
    if ($toQuery.Count -gt $MaxCandidates) {
        Write-Log "Sign-in log profiling: $($toQuery.Count) candidates exceed the $MaxCandidates cap -- profiling the first $MaxCandidates only (remaining candidates keep pre-existing hedged wording)" -Level WARN
        if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("Sign-in log profiling - truncated at $MaxCandidates of $($toQuery.Count) candidates") }
        $toQuery = $toQuery[0..($MaxCandidates - 1)]
    }
    $fromIso = $Now.ToUniversalTime().AddDays(-$LookbackDays).ToString("yyyy-MM-ddTHH:mm:ssZ", [System.Globalization.CultureInfo]::InvariantCulture)
    Write-Host "  Profiling non-interactive sign-ins for $($toQuery.Count) candidate(s) ($LookbackDays-day window) ..." -ForegroundColor DarkGreen
    $first = $true
    $paceStopwatch = $null
    $progressStopwatch = [System.Diagnostics.Stopwatch]::StartNew()
    $doneCount = 0
    foreach ($upn in $toQuery) {
        $upnEsc = $upn -replace "'", "''"
        $filter = "userPrincipalName eq '$upnEsc' and signInEventTypes/any(t: t eq 'nonInteractiveUser') and createdDateTime ge $fromIso"
        # cubic r1 (F6): guest UPNs contain '#' (e.g. user_domain.com#EXT#@tenant...), and '#'
        # starts a URI fragment -- spliced in raw, it truncates the query string and would
        # soft-fail the whole collection on the very first candidate. URL-encode the filter
        # VALUE only; $select and $top are literal query-string syntax and stay unencoded.
        $filterEsc = [uri]::EscapeDataString($filter)
        # $top=999: Graph documents the signIns max page size as 1,000 (999 keeps one row
        # of margin under the documented boundary) and its throttle counts REQUESTS, not
        # rows -- at the old $top=100, candidates (who have recent NI activity BY
        # CONSTRUCTION, i.e. hourly token-refresh traffic) nearly all paged to the
        # MaxPagesPerUser cap, tripling the paced request count and the stage's wall time.
        # One big page is both faster and a larger classification sample.
        $uri = "$BaseUri/auditLogs/signIns?`$filter=$filterEsc&`$select=appDisplayName,deviceDetail,ipAddress,clientAppUsed,createdDateTime&`$top=999"
        try {
            $rows = [System.Collections.Generic.List[object]]::new()
            $page = 0
            while ($uri -and $page -lt $MaxPagesPerUser) {
                $page++
                # Pace every individual request (not just once per candidate) -- a
                # multi-page candidate's 2nd/3rd page counts against the same signIn
                # throttle ceiling as the next candidate's first page. The clock marks
                # request START, not finish -- 2026-07-19 fix: an earlier version reset
                # it AFTER the request completed, so a request's own round-trip time was
                # pure overhead stacked on top of MinRequestIntervalMs (observed: ~102
                # candidates took far longer than the ceiling implies) instead of counting
                # toward it. Marking start-to-start means a request that already took
                # MinRequestIntervalMs (e.g. it hit an internal retry) needs zero extra
                # wait before the next one fires, while still never going faster than the
                # floor. This also fires unconditionally before every attempt, success or
                # failure, so it structurally can't go stale across a failure the way a
                # post-completion reset could (the earlier bug this replaces).
                $elapsedMs = if ($paceStopwatch) { $paceStopwatch.ElapsedMilliseconds } else { $null }
                $sleepMs = Get-PaceSleepMs -ElapsedSinceLastRequestMs $elapsedMs -MinIntervalMs $MinRequestIntervalMs
                if ($sleepMs -gt 0) { Start-Sleep -Milliseconds $sleepMs }
                $paceStopwatch = New-PaceStopwatch
                # MinRetryDelaySeconds floors Invoke-GraphWithRetry's OWN internal retries
                # too (cubic finding) -- its default backoff (2s base) is otherwise invisible
                # to this outer pacing and can undercut it on a 429/5xx with no or a short
                # Retry-After header. LastAttemptStopwatch closes a second cubic finding: if
                # an internal retry DOES happen, the true last HTTP attempt fires later than
                # this call's own start (the line above), so re-syncing $paceStopwatch from
                # the ref after the call keeps the outer clock anchored to the ACTUAL last
                # attempt instead of understating how recently a request really fired.
                $lastAttemptRef = [ref]$null
                try {
                    $resp = Invoke-GraphWithRetry -Method GET -Uri $uri -MinRetryDelaySeconds ($MinRequestIntervalMs / 1000.0) -LastAttemptStopwatch $lastAttemptRef
                } finally {
                    if ($lastAttemptRef.Value) { $paceStopwatch = $lastAttemptRef.Value }
                }
                if ($resp -and $resp.value) { foreach ($r in $resp.value) { [void]$rows.Add($r) } }
                $uri = if ($resp) { $resp.'@odata.nextLink' } else { $null }
            }
            $userProfile = ConvertTo-NiUserProfile -Rows $rows.ToArray()
            $result.UserNiProfile[$upn] = $userProfile
            $result.UserNiAssessment[$upn] = Get-NiSignatureAssessment -NiProfile $userProfile -WindowDays $LookbackDays
            $result.QueriedCount++
            $first = $false
        } catch {
            if ($first) {
                # First call failing = structural (permission not consented, tenant lacks
                # Entra P1/P2, endpoint unavailable) -- soft-fail the whole collection.
                Write-Log "Sign-in log profiling unavailable (first query failed) -- 030/040 keep pre-existing hedged wording" -Level WARN -ErrorRecord $_
                Write-Host "    Sign-in log profiling unavailable: $($_.Exception.Message)" -ForegroundColor Yellow
                if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("Sign-in log profiling (auditLogs/signIns) - $($_.Exception.Message)") }
                $result.UserNiAssessment = @{}; $result.UserNiProfile = @{}
                $result.SignInLogLoaded = $false
                return $result
            }
            Write-Log "Sign-in log query failed for one candidate -- that account keeps pre-existing hedged wording" -Level WARN -ErrorRecord $_
        }
        $doneCount++
        $pct = [int](100.0 * $doneCount / $toQuery.Count)
        $avgSecPerCandidate = $progressStopwatch.Elapsed.TotalSeconds / $doneCount
        $etaSec = [int][math]::Round($avgSecPerCandidate * ($toQuery.Count - $doneCount))
        Write-Progress -Activity 'Profiling non-interactive sign-ins' -Status "$doneCount / $($toQuery.Count) candidates ($LookbackDays-day window), ~${etaSec}s left" -PercentComplete $pct -SecondsRemaining $etaSec
    }
    Write-Progress -Activity 'Profiling non-interactive sign-ins' -Completed
    $result.SignInLogLoaded = $true
    Write-Host "    auditLogs/signIns : $($result.QueriedCount) candidate(s) profiled" -ForegroundColor DarkGreen
    Write-Log "Sign-in log profiling: $($result.QueriedCount) of $($result.CandidateCount) candidates profiled ($LookbackDays-day window)"
    return $result
}

Export-ModuleMember -Function Get-NiCandidateUpns, ConvertTo-NiUserProfile, Get-NiSignatureAssessment, Get-SignInLogData, Get-PaceSleepMs
