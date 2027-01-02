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
        # Full elapsed days on both sides, the way Build-UserContext counts them: [int] alone rounds a fraction.
        if ([math]::Floor(($Now - $niDt).TotalDays) -ge $InactiveSignInDays) { continue }   # NI not recent
        $rawSignIn = $sia['lastSignInDateTime']
        if ($rawSignIn) {
            $siDt = [datetime]::Parse([string]$rawSignIn, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
            if ([math]::Floor(($Now - $siDt).TotalDays) -lt $InactiveSignInDays) { continue }  # interactive is fresh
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
    # D5 wording fix (Step 1): TopApps is capped at 3 (ConvertTo-NiUserProfile's own
    # Select-Object -First 3), so once DistinctApps exceeds that cap the parenthetical
    # named only the top 3 apps with no signal that the list was cut short --
    # "8 distinct applications (A, B, C)" read as though A/B/C were the whole set.
    # "including" is honest about a partial list; the bare list is kept when it really
    # is the complete set (shown count reaches the distinct count).
    $topAppsForList = @($NiProfile.TopApps)
    $shownAppCount = $topAppsForList.Count
    $appList = if ($shownAppCount -eq 0) {
        ''
    } elseif ($shownAppCount -lt $apps) {
        " (including $($topAppsForList -join ', '))"
    } else {
        " ($($topAppsForList -join ', '))"
    }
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
        # D5 wording fix (Step 2): the lead follows the ALREADY-COMPUTED device-bound
        # share -- wording only, no new branch or threshold. At 0% device-bound this
        # verdict was reached via the apps>=5 disjunct alone, so "a user's enrolled
        # device" overclaims a device signal that is not present; the apps-refreshing-
        # tokens half is what the evidence actually shows, so it leads instead. Above
        # 0%, a device signal genuinely contributed, so the original sentence (which
        # already covers both readings) stays verbatim.
        $userDeviceTail = if ($pct -eq 0) {
            "This pattern is consistent with apps refreshing tokens on a user's behalf, not unattended automation."
        } else {
            "This pattern is consistent with a user's enrolled device or apps refreshing tokens, not unattended automation."
        }
        return @{ Verdict = 'UserDevice'; Evidence = "$base $userDeviceTail" }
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

function Get-BatchPaceSleepMs {
    <#
    .SYNOPSIS
        Aggregate pacing for a wave of CONCURRENT requests: how long to wait after a wave
        of BatchSize requests that took ElapsedMs, before the next wave may fire.
    .DESCRIPTION
        Graph's documented signIn limit is 5 requests per 10 seconds per app per tenant --
        a limit on the REQUEST RATE, not on concurrency. Serially, Get-PaceSleepMs honours
        it by spacing single requests MinRequestIntervalMs apart. That is correct but it
        also caps throughput at one round-trip at a time, and a signIns round-trip measures
        4-9 seconds against a 2.2 second floor -- so the serial stage ran at roughly a
        fifth of the permitted rate and the pacing sleep computed to zero on every single
        request (it never once fired). Firing BatchSize requests at once and then owing
        BatchSize intervals of wall time keeps the SAME average rate while hiding the
        latency behind concurrency, which makes the rate limit -- not the round-trip --
        the binding constraint.
    .PARAMETER BatchSize
        Number of requests issued concurrently in the wave that just completed.
    .PARAMETER ElapsedMs
        Wall-clock milliseconds the wave itself took (its slowest request).
    .OUTPUTS
        [int] milliseconds to sleep; 0 when the wave already spanned its allowance.
    #>
    param(
        [int]$BatchSize,
        [long]$ElapsedMs,
        [int]$MinRequestIntervalMs = 2200
    )
    if ($BatchSize -le 0) { return 0 }
    $required = [long]$BatchSize * [long]$MinRequestIntervalMs
    $remaining = $required - $ElapsedMs
    if ($remaining -le 0) { return 0 }
    return [int]$remaining
}

function Get-SignInQueryUri {
    <#
    .SYNOPSIS
        Builds the per-candidate beta auditLogs/signIns query URI.
    .DESCRIPTION
        Single source of truth for the filter, its encoding, and the page size, shared by
        the serial structural probe and the concurrent workers so the two can never drift.
        The UPN's apostrophes are doubled for OData, then the whole $filter VALUE is
        URL-encoded: a guest UPN contains '#' (user_domain.com#EXT#@tenant...) and a raw
        '#' starts a URI fragment, truncating the query string. $select and $top are
        literal query-string syntax and stay unencoded.
    #>
    param(
        [Parameter(Mandatory)][string]$BaseUri,
        [Parameter(Mandatory)][string]$Upn,
        [Parameter(Mandatory)][string]$FromIso,
        [int]$Top = 999
    )
    $upnEsc = $Upn -replace "'", "''"
    $filter = "userPrincipalName eq '$upnEsc' and signInEventTypes/any(t: t eq 'nonInteractiveUser') and createdDateTime ge $FromIso"
    $filterEsc = [uri]::EscapeDataString($filter)
    return "$BaseUri/auditLogs/signIns?`$filter=$filterEsc&`$select=appDisplayName,deviceDetail,ipAddress,clientAppUsed,createdDateTime&`$top=$Top"
}

function Hide-SignInSecret {
    <#
    .SYNOPSIS
        Redacts bearer tokens / JWTs from a message before it reaches a log.
    .DESCRIPTION
        The concurrent requests below carry an Authorization header explicitly, so a
        transport-level error message can embed it. Same redaction GraphCollection.psm1
        applies to its runspace error messages, kept local to this module for the same
        reason: it must work without taking a dependency on another collection module.
    #>
    param([string]$Message)
    return "$Message" -replace '(Bearer\s+)[A-Za-z0-9\-_\.]{20,}', '$1[REDACTED]' -replace '(eyJ[A-Za-z0-9\-_=]{10,}\.[A-Za-z0-9\-_=]+\.[A-Za-z0-9\-_=]*)', '[REDACTED-JWT]'
}

function Get-SignInGraphToken {
    <#
    .SYNOPSIS
        Lifts the bearer token of the current Graph connection, for the concurrent requests.
    .DESCRIPTION
        Mockable seam (like New-PaceStopwatch): issues one minimal GET and reads the
        Authorization header the SDK attached to the outgoing request -- the same
        piggyback pattern GraphCollection.psm1 uses to hand a token to its runspaces.
        The request is a real (tiny) Graph call, so it is only worth making when there is
        more than one candidate to profile.
    #>
    param([Parameter(Mandatory)][string]$Uri)
    # This is the ONE Graph call in this module that does not go through
    # Invoke-GraphWithRetry, so it does not inherit that function's progress suppression --
    # and its caller (Get-SignInLogData) deliberately sets 'Continue' for its own pacing bar,
    # which this function would otherwise inherit and hand to the SDK. Without this line the
    # SDK's never-completed banner pins to the console on every run with more than one
    # candidate, i.e. the common path (cubic review of PR #148).
    $ProgressPreference = 'SilentlyContinue'
    $resp = $null
    try {
        $resp = Invoke-MgGraphRequest -Method GET -Uri $Uri -OutputType HttpResponseMessage
        return $resp.RequestMessage.Headers.Authorization.Parameter
    } finally {
        if ($resp -is [System.IDisposable]) { $resp.Dispose() }
    }
}

function Invoke-SignInBatch {
    <#
    .SYNOPSIS
        Issues a wave of signIns GET requests CONCURRENTLY and returns one record per item.
    .DESCRIPTION
        Concurrency is achieved with HttpClient async tasks from the CURRENT runspace, not
        with ForEach-Object -Parallel or a runspace pool. That is deliberate: a separate
        runspace cannot see this module's functions (so retry, redaction and the profile
        builder would have to be duplicated into it) and, more importantly, Pester mocks do
        not cross runspaces -- the pacing, soft-fail and URI contracts pinned by this
        module's tests would silently stop being exercised on the path that actually ships.
        Staying in one runspace keeps every one of those seams mockable.

        Never throws for a per-request failure: each record reports Success plus a
        StatusCode so the caller can decide what is retryable. Errors are redacted.
    .PARAMETER Items
        Work items, each with Upn, Uri, and (carried through untouched) Page and Attempt.
    .OUTPUTS
        One hashtable per item: Upn, Uri, Page, Attempt, Success, Rows, NextLink,
        StatusCode, Error.
    #>
    param(
        [object[]]$Items = @(),
        [Parameter(Mandatory)][string]$Token,
        [int]$TimeoutSec = 120
    )
    $out = [System.Collections.Generic.List[object]]::new()
    if (@($Items).Count -eq 0) { return $out.ToArray() }
    # One HttpClient per wave, disposed here. Creating a client per call is the classic
    # socket-exhaustion antipattern, but it needs thousands of instances to bite: the cap of
    # 300 candidates at 4 per wave bounds this run at ~75 clients over several minutes, each
    # opening at most 4 connections. Keeping the lifetime inside this function keeps the
    # function self-contained and mockable, which is worth more here than pooling.
    $client = [System.Net.Http.HttpClient]::new()
    try {
        $client.Timeout = [TimeSpan]::FromSeconds($TimeoutSec)
        $inflight = [System.Collections.Generic.List[object]]::new()
        foreach ($item in @($Items)) {
            $req = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::Get, [string]$item.Uri)
            $req.Headers.Authorization = [System.Net.Http.Headers.AuthenticationHeaderValue]::new('Bearer', $Token)
            # SendAsync starts the request immediately; the whole wave is in flight before
            # the first response is read below.
            [void]$inflight.Add(@{ Item = $item; Task = $client.SendAsync($req) })
        }
        foreach ($f in $inflight) {
            $rec = @{
                Upn = $f.Item.Upn; Uri = $f.Item.Uri; Page = $f.Item.Page; Attempt = $f.Item.Attempt
                Success = $false; Rows = @(); NextLink = $null; StatusCode = 0; Error = $null
            }
            $resp = $null
            try {
                $resp = $f.Task.GetAwaiter().GetResult()
                $rec.StatusCode = [int]$resp.StatusCode
                $bodyText = $resp.Content.ReadAsStringAsync().GetAwaiter().GetResult()
                if ($resp.IsSuccessStatusCode) {
                    if ($bodyText) {
                        $obj = $bodyText | ConvertFrom-Json
                        $vp = $obj.PSObject.Properties['value']
                        if ($vp -and $vp.Value) { $rec.Rows = @($vp.Value) }
                        $np = $obj.PSObject.Properties['@odata.nextLink']
                        if ($np -and $np.Value) { $rec.NextLink = [string]$np.Value }
                    }
                    $rec.Success = $true
                } else {
                    $rec.Error = "HTTP $([int]$resp.StatusCode) $(Hide-SignInSecret -Message $bodyText)".Trim()
                }
            } catch {
                # StatusCode stays 0 = transport/timeout failure, which the caller treats as
                # retryable (unlike a definitive 4xx).
                $rec.Error = Hide-SignInSecret -Message "$($_.Exception.Message)"
            } finally {
                if ($resp -is [System.IDisposable]) { $resp.Dispose() }
            }
            [void]$out.Add($rec)
        }
    } finally {
        $client.Dispose()
    }
    return $out.ToArray()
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
        SkippedWarnings rather than silently dropped. A candidate entry with a blank
        user principal name is filtered out before anything is counted or queried,
        and is recorded the same way. The two blank shapes fail DIFFERENTLY and the
        filter covers both: an absent or empty name cannot form a query at all
        (Get-SignInQueryUri's -Upn is a Mandatory [string], which rejects '' and
        $null) and throws where nothing catches it, aborting the run; a
        whitespace-only name binds fine instead and issues a real but useless query,
        costing one request against a tight throttle and a zero-event profile stored
        under a blank key. Every individual request (across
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
        [int]$MinRequestIntervalMs = 2200,
        # 4 concurrent requests is the measured setting (probe 2026-07-26: 3.0-4.2x faster
        # than serial, zero 429s). Tunable rather than hardcoded because the burst measured
        # was 8 requests, not a full stage -- if a large tenant ever starts drawing 429s,
        # this comes down without a code change. 1 disables concurrency entirely.
        # ValidateRange is load-bearing, not hygiene (cubic P1): at 0 or negative, the
        # batch-fill loop's `$batch.Count -lt $MaxConcurrency` is false on the first
        # iteration, so nothing is ever dequeued while `while ($queue.Count -gt 0)` stays
        # true -- and Get-BatchPaceSleepMs returns 0 for an empty batch, so it spins at full
        # CPU forever instead of even sleeping. Fail fast at the boundary instead. The
        # orchestrator caps its own switch at 1-8, but this function is exported and callable
        # directly, so the guard belongs here too.
        [ValidateRange(1, [int]::MaxValue)]
        [int]$MaxConcurrency = 4,
        [ValidateRange(1, [int]::MaxValue)]
        [int]$MaxRequestAttempts = 3
    )
    # This stage owns a real progress bar (the pacing/ETA line below) and is the one stage
    # that most needs it -- it is rate-limited by Graph itself and runs for minutes with no
    # other output. The orchestrator turns progress OFF at script scope to stop the Graph
    # SDK pinning its never-completed banner to the console, so opt back in here. Function-
    # scoped, so it does not leak to callers; and Invoke-GraphWithRetry re-suppresses inside
    # its own scope, so the SDK's per-request spam stays silenced during this stage.
    $ProgressPreference = 'Continue'
    # NORMALIZE BEFORE COUNTING. Three unusable shapes reach this parameter; none of them
    # can produce a usable profile, and they fail in three different ways.
    # (a) NO LIST: the real selector emits no pipeline items when nobody qualifies, so its
    #     assigned result binds here as $null -- and @($null).Count is 1, so the empty-set
    #     return below would not fire. This is NOT a skipped entry and must not be counted
    #     as one.
    # (b) AN ABSENT OR EMPTY ENTRY: Get-SignInQueryUri's -Upn is a Mandatory [string], which
    #     rejects '' and $null outright. Neither of its call sites -- the serial
    #     first-candidate probe and the concurrent queue build -- is inside ANY try/catch in
    #     this function, so neither soft-fail path engages: the exception unwinds into the
    #     orchestrator's Stage 3-6 wrap and the whole audit aborts before any report is
    #     written. THIS is the shape the real call path produces (see below).
    # (c) A WHITESPACE-ONLY ENTRY: this one BINDS (Mandatory rejects only '' and $null), so
    #     it does NOT crash. The certain cost is smaller and duller than (b): one wasted
    #     request against a tight throttle, and a zero-event profile stored under a blank
    #     key. There is a worse case, but it is conditional and UNMEASURED here -- if Graph
    #     answers a filter on a blank name with an ERROR rather than an empty result set,
    #     and the blank entry sorted first, then it is the structural probe above and the
    #     WHOLE collection soft-fails. A 200 with no rows does not do that: it takes the
    #     success path, and the run continues. Filtering removes both outcomes without
    #     needing to know which one Graph actually returns.
    # WHICH SHAPE ARRIVES IN PRODUCTION: (b), and it gets there through (c). SkuInventory
    # skips a falsy userPrincipalName, but a whitespace-only one passes that truthiness
    # check and is Trimmed to '' before it becomes a key, which Get-NiCandidateUpns then
    # emits verbatim. So (c) is reachable only from a direct caller passing raw whitespace.
    # One IsNullOrWhiteSpace filter covers all three; a truthiness or -ne '' test would
    # keep the whitespace shape.
    $suppliedCount = if ($null -eq $CandidateUpns) { 0 } else { @($CandidateUpns).Count }
    $CandidateUpns = @($CandidateUpns | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    $unusableCount = $suppliedCount - $CandidateUpns.Count
    if ($unusableCount -gt 0) {
        # Never dropped silently: this function's contract records what it skips.
        $unusablePhrase = Get-LoaCountPhrase -Count $unusableCount -Singular 'candidate entry' -Plural 'candidate entries'
        Write-Log "Sign-in log profiling: $unusablePhrase could not be queried (blank user principal name) -- skipped; those accounts keep pre-existing hedged wording" -Level WARN
        if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("Sign-in log profiling - skipped $unusablePhrase with a blank user principal name") }
    }
    $result = @{ UserNiAssessment = @{}; UserNiProfile = @{}; SignInLogLoaded = $false; CandidateCount = @($CandidateUpns).Count; QueriedCount = 0 }
    if (@($CandidateUpns).Count -eq 0) { $result.SignInLogLoaded = $true; return $result }
    # De-duplicate before capping. Get-NiCandidateUpns enumerates a hashtable so it cannot
    # emit a UPN twice, but this parameter is caller-supplied and a repeat would now be
    # actively harmful rather than merely wasteful: the concurrent path accumulates rows per
    # UPN across pages, so two chains for one account would MERGE their rows and inflate its
    # EventCount -- the figure the Automation verdict keys on (>=5 events) and the one quoted
    # in the customer-facing evidence sentence. Capping distinct UPNs also makes
    # MaxCandidates mean what it says: distinct accounts queried.
    $toQuery = @(@($CandidateUpns) | Select-Object -Unique)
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
    # Counted so the completion line below reports what this stage actually did. Two prior
    # attempts to speed this stage up shipped without any per-run evidence of their effect,
    # and the only way to measure them afterwards was to bracket the stage between adjacent
    # log timestamps. One INFO line closes that gap for every future run, without needing
    # -VerboseLog (DEBUG is suppressed by default, so a DEBUG-only figure would not appear
    # on the runs that matter).
    $requestCount = 0
    $waveCount = 0
    # The FIRST candidate is profiled SERIALLY, and doubles as the structural probe: if this
    # query fails, the failure is a property of the tenant/app (consent, Entra ID P1/P2,
    # endpoint availability) rather than of one account, and the whole collection soft-fails
    # below. Only once it has succeeded do the remaining candidates go out concurrently --
    # so a structural failure still costs exactly one request, exactly as before, and the
    # "first query failed" contract is preserved verbatim under concurrency.
    foreach ($upn in @($toQuery[0])) {
        $uri = Get-SignInQueryUri -BaseUri $BaseUri -Upn $upn -FromIso $fromIso
        # $top=999 is set by Get-SignInQueryUri. NOTE, measured 2026-07-26 and corrected
        # here: raising the page size 100 -> 999 did NOT reduce this stage's wall time.
        # It genuinely cut requests-per-candidate 2.33 -> 1.11, but per-request latency
        # rose 3.95s -> 8.67s because a 999-row page costs proportionally more to serve,
        # and the two effects cancelled (941s -> 997s on consecutive real runs). Page size
        # is zero-sum on this endpoint; its real benefit is that the classifier no longer
        # sees a sample truncated at the MaxPagesPerUser cap (300 events where the true
        # figure was 411+). Wall time is fixed by concurrency below, not by page size.
        try {
            $rows = [System.Collections.Generic.List[object]]::new()
            $page = 0
            while ($uri -and $page -lt $MaxPagesPerUser) {
                $page++
                $requestCount++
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

    # ---- Remaining candidates: concurrent waves --------------------------------------
    # Measured 2026-07-26 on a live tenant: a single signIns round-trip takes 4-9s, so a
    # strictly serial stage spent ~997s issuing ~115 requests = 0.10-0.31 req/s against a
    # documented ceiling of 5 requests / 10s (0.5 req/s). Zero 429s were logged across two
    # full runs -- we were never rate-limited, only latency-bound, and Get-PaceSleepMs
    # returned 0 on every single request because each round-trip already exceeded the
    # 2200ms floor. A read-only probe confirmed 4 concurrent requests complete in 4.6-6.4s
    # versus 19.4s serial-equivalent with no throttling. Concurrency hides the latency;
    # Get-BatchPaceSleepMs then holds the AVERAGE rate at or under the documented limit,
    # so the limiter becomes the binding constraint instead of the round-trip.
    $rest = if ($toQuery.Count -gt 1) { @($toQuery[1..($toQuery.Count - 1)]) } else { @() }
    if ($rest.Count -gt 0) {
        # One extra minimal request ($top=1) lifts the bearer token the concurrent requests
        # need. It cannot be piggybacked off the probe above: that goes through
        # Invoke-GraphWithRetry, which returns parsed JSON rather than the response message.
        # ~3s to unlock ~700s of savings, and only when there is more than one candidate.
        $token = $null
        try {
            $token = Get-SignInGraphToken -Uri (Get-SignInQueryUri -BaseUri $BaseUri -Upn $toQuery[0] -FromIso $fromIso -Top 1)
        } catch {
            $token = $null
            Write-Log "Sign-in log profiling: could not obtain a bearer token for concurrent profiling -- the remaining $($rest.Count) candidate(s) keep pre-existing hedged wording" -Level WARN -ErrorRecord $_
            if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("Sign-in log profiling - concurrent profiling unavailable, $($rest.Count) of $($toQuery.Count) candidate(s) unprofiled") }
        }
        if ($token) {
            $queue = [System.Collections.Generic.Queue[object]]::new()
            foreach ($u in $rest) {
                $queue.Enqueue(@{ Upn = $u; Uri = (Get-SignInQueryUri -BaseUri $BaseUri -Upn $u -FromIso $fromIso); Page = 1; Attempt = 1 })
            }
            $rowsByUpn = @{}
            $extraBackoffMs = 0
            while ($queue.Count -gt 0) {
                $batch = [System.Collections.Generic.List[object]]::new()
                while ($batch.Count -lt $MaxConcurrency -and $queue.Count -gt 0) { [void]$batch.Add($queue.Dequeue()) }
                if ($extraBackoffMs -gt 0) { Start-Sleep -Milliseconds $extraBackoffMs; $extraBackoffMs = 0 }
                $waveSw = [System.Diagnostics.Stopwatch]::StartNew()
                $waveResults = Invoke-SignInBatch -Items $batch.ToArray() -Token $token
                $waveSw.Stop()
                $waveCount++
                $requestCount += $batch.Count
                Write-Log "Sign-in log wave: $($batch.Count) concurrent request(s) in $($waveSw.ElapsedMilliseconds)ms" -Level DEBUG
                foreach ($r in @($waveResults)) {
                    $upn = [string]$r.Upn
                    $finished = $false
                    if (-not $r.Success) {
                        # 401 is deliberately NOT retryable: these requests carry a fixed
                        # token with no refresh path, so a retry cannot succeed (the same
                        # call GraphCollection.psm1 makes for its runspace downloads).
                        $retryable = ($r.StatusCode -eq 429) -or ($r.StatusCode -ge 500) -or ($r.StatusCode -eq 0)
                        if ($retryable -and [int]$r.Attempt -lt $MaxRequestAttempts) {
                            if ($r.StatusCode -eq 429) { $extraBackoffMs = [math]::Max($extraBackoffMs, $MinRequestIntervalMs * 2) }
                            $queue.Enqueue(@{ Upn = $upn; Uri = $r.Uri; Page = [int]$r.Page; Attempt = ([int]$r.Attempt + 1) })
                            continue
                        }
                        # Give up on this candidate: it keeps pre-existing hedged wording,
                        # exactly as a per-candidate failure does on the serial path. No
                        # partial profile is recorded -- a half-paged candidate would
                        # understate its own event count.
                        Write-Log "Sign-in log query failed for one candidate -- that account keeps pre-existing hedged wording ($($r.Error))" -Level WARN
                        $rowsByUpn.Remove($upn)
                        $finished = $true
                    } else {
                        if (-not $rowsByUpn.ContainsKey($upn)) { $rowsByUpn[$upn] = [System.Collections.Generic.List[object]]::new() }
                        foreach ($row in @($r.Rows)) { [void]$rowsByUpn[$upn].Add($row) }
                        if ($r.NextLink -and ([int]$r.Page) -lt $MaxPagesPerUser) {
                            $queue.Enqueue(@{ Upn = $upn; Uri = [string]$r.NextLink; Page = ([int]$r.Page + 1); Attempt = 1 })
                        } else {
                            $userProfile = ConvertTo-NiUserProfile -Rows $rowsByUpn[$upn].ToArray()
                            $result.UserNiProfile[$upn] = $userProfile
                            $result.UserNiAssessment[$upn] = Get-NiSignatureAssessment -NiProfile $userProfile -WindowDays $LookbackDays
                            $result.QueriedCount++
                            $rowsByUpn.Remove($upn)
                            $finished = $true
                        }
                    }
                    if ($finished) { $doneCount++ }
                }
                $pct = [int](100.0 * $doneCount / $toQuery.Count)
                $avgSecPerCandidate = $progressStopwatch.Elapsed.TotalSeconds / [math]::Max(1, $doneCount)
                $etaSec = [int][math]::Round($avgSecPerCandidate * ($toQuery.Count - $doneCount))
                Write-Progress -Activity 'Profiling non-interactive sign-ins' -Status "$doneCount / $($toQuery.Count) candidates ($LookbackDays-day window), ~${etaSec}s left" -PercentComplete $pct -SecondsRemaining $etaSec
                $sleepMs = Get-BatchPaceSleepMs -BatchSize $batch.Count -ElapsedMs $waveSw.ElapsedMilliseconds -MinRequestIntervalMs $MinRequestIntervalMs
                if ($sleepMs -gt 0) { Start-Sleep -Milliseconds $sleepMs }
            }
        }
    }
    Write-Progress -Activity 'Profiling non-interactive sign-ins' -Completed
    $result.SignInLogLoaded = $true
    if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
        Write-Verbose -Message "    auditLogs/signIns : $($result.QueriedCount) candidate(s) profiled"
    } else {
        Write-Host "    auditLogs/signIns : $($result.QueriedCount) candidate(s) profiled" -ForegroundColor DarkGreen
    }
    $progressStopwatch.Stop()
    $elapsedSec = [math]::Round($progressStopwatch.Elapsed.TotalSeconds, 1)
    $ratePerSec = if ($elapsedSec -gt 0) { [math]::Round($requestCount / $elapsedSec, 3) } else { 0 }
    Write-Log "Sign-in log profiling: $($result.QueriedCount) of $($result.CandidateCount) candidates profiled ($LookbackDays-day window) -- $requestCount request(s) in $waveCount concurrent wave(s) of up to $MaxConcurrency, ${elapsedSec}s elapsed, $ratePerSec req/s (Graph documents 0.5 req/s for this endpoint)"
    return $result
}

$script:AvdResourceAppId = '9cdead84-a844-4324-93f2-b2e6bb768d07'

function Get-AvdTenantEvidence {
    <#
    .SYNOPSIS
        Whether Azure Virtual Desktop is set up in the tenant, and whether anyone without a Cloud PC signed in to it in the window.
    .DESCRIPTION
        Two readings, both with permissions the audit already holds (Directory.Read.All, AuditLog.Read.All). (1) The directory: is there a
        service principal for the Azure Virtual Desktop app (app id above; shown as Windows Virtual Desktop on older tenants)? Microsoft
        Learn ("Enforce Microsoft Entra multifactor authentication for Azure Virtual Desktop", read 2026-12-20) names it as the app a user
        signs in to when subscribing and on every connection through the gateway. (2) Only where it exists: successful sign-ins to it as
        the RESOURCE (resourceId, status/errorCode 0), interactive and non-interactive read apart. The Windows App signs in
        to this app for a Windows 365 user too (same page), so a sign-in by an account in -CloudPcUpns is counted apart and proves nothing.
        Reading stops at the first other account: one is enough for "in use". A failed attempt is not use (a client keeps trying for an
        account that can no longer sign in). Nothing here throws: a failed read is stated in FailureReason, and Helpers'
        Get-LoaAvdTenantState reads anything short of a complete answer as unknown. NOT confirmed on a live tenant (2026-12-20): that the
        app is absent wherever Azure Virtual Desktop was never set up, and under which sign-in kind its entries are filed.
    .OUTPUTS
        @{ Family; Loaded; AppPresent ($true / $false / $null = not read); SignInsRead; SignInsComplete; WindowDays;
           OtherUserSignIns; CloudPcUserSignIns (distinct accounts); FailureReason }
    #>
    [CmdletBinding()]
    param(
        [string[]]$CloudPcUpns = @(),
        [ValidateRange(1, 30)] [int]$LookbackDays = 30,
        [ValidateRange(1, 200)] [int]$MaxPagesPerKind = 10,
        [System.Collections.Generic.List[string]]$SkippedWarnings,
        [datetime]$Now = [datetime]::UtcNow,
        [string]$BaseUri = 'https://graph.microsoft.com/beta',
        [string]$DirectoryUri = 'https://graph.microsoft.com/v1.0',
        [ValidateRange(0, 60000)] [int]$MinRequestIntervalMs = 2200
    )
    $evidence = @{
        Family = 'AvdEvidence'; Loaded = $false; AppPresent = $null; SignInsRead = $false; SignInsComplete = $false
        WindowDays = $LookbackDays; OtherUserSignIns = 0; CloudPcUserSignIns = 0; FailureReason = ''
    }
    try {
        $spFilter = [uri]::EscapeDataString("appId eq '$($script:AvdResourceAppId)'")
        $resp = Invoke-GraphWithRetry -Method GET -Uri "$DirectoryUri/servicePrincipals?`$filter=$spFilter&`$select=id,appId"
        if ($resp -isnot [System.Collections.IDictionary] -or -not $resp.ContainsKey('value')) { throw 'The directory answered without a result list.' }
        $evidence.AppPresent = (@($resp['value']).Count -gt 0)
        $evidence.Loaded = $true
    } catch {
        $evidence.FailureReason = 'DirectoryReadFailed'
        Write-Log "Azure Virtual Desktop evidence: the directory read failed" -Level WARN -ErrorRecord $_
        if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("Azure Virtual Desktop setup (servicePrincipals) - $($_.Exception.Message)") }
        return $evidence
    }
    if (-not $evidence.AppPresent) {
        Write-Log "Azure Virtual Desktop evidence: the app is not in the directory; the sign-in log is not read"
        return $evidence
    }
    $cloudPc = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($u in $CloudPcUpns) { if (-not [string]::IsNullOrWhiteSpace($u)) { [void]$cloudPc.Add($u.Trim()) } }
    $seenCloudPc = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $fromIso = $Now.AddDays(-$LookbackDays).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ', [cultureinfo]::InvariantCulture)
    $complete = $true; $found = $false; $first = $true
    try {
        foreach ($kind in 'interactiveUser', 'nonInteractiveUser') {
            if ($found) { break }
            $filter = "resourceId eq '$($script:AvdResourceAppId)' and status/errorCode eq 0 and createdDateTime ge $fromIso and signInEventTypes/any(t: t eq '$kind')"
            $uri = "$BaseUri/auditLogs/signIns?`$filter=$([uri]::EscapeDataString($filter))&`$select=userPrincipalName,userId&`$top=999"
            $pages = 0
            while ($uri -and -not $found) {
                if ($pages -ge $MaxPagesPerKind) { $complete = $false; break }
                if (-not $first -and $MinRequestIntervalMs -gt 0) { Start-Sleep -Milliseconds $MinRequestIntervalMs }
                $first = $false
                $resp = Invoke-GraphWithRetry -Method GET -Uri $uri -MinRetryDelaySeconds ($MinRequestIntervalMs / 1000.0)
                if ($resp -isnot [System.Collections.IDictionary] -or -not $resp.ContainsKey('value')) { throw 'The sign-in log answered without a result list.' }
                $pages++
                foreach ($row in @($resp['value'])) {
                    $upn = "$($row['userPrincipalName'])".Trim()
                    # A row without a name cannot be matched to a Cloud PC holder, so it counts as another account.
                    if ($upn -and $cloudPc.Contains($upn)) { [void]$seenCloudPc.Add($upn) } else { $found = $true; break }
                }
                $uri = $resp['@odata.nextLink']
            }
        }
        $evidence.SignInsRead = $true
        $evidence.SignInsComplete = ($complete -and -not $found)
        $evidence.OtherUserSignIns = if ($found) { 1 } else { 0 }
        $evidence.CloudPcUserSignIns = $seenCloudPc.Count
        if (-not $complete -and -not $found) { $evidence.FailureReason = 'PageLimitReached' }
    } catch {
        $evidence.FailureReason = 'SignInReadFailed'
        Write-Log "Azure Virtual Desktop evidence: the sign-in log read failed" -Level WARN -ErrorRecord $_
        if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("Azure Virtual Desktop sign-ins (auditLogs/signIns) - $($_.Exception.Message)") }
    }
    Write-Log "Azure Virtual Desktop evidence: app present; sign-ins read=$($evidence.SignInsRead) complete=$($evidence.SignInsComplete) other accounts seen=$($evidence.OtherUserSignIns) Cloud PC accounts seen=$($evidence.CloudPcUserSignIns)"
    return $evidence
}

Export-ModuleMember -Function Get-NiCandidateUpns, ConvertTo-NiUserProfile, Get-NiSignatureAssessment, Get-SignInLogData, Get-PaceSleepMs, Get-BatchPaceSleepMs, Get-SignInQueryUri, Invoke-SignInBatch, Get-AvdTenantEvidence
