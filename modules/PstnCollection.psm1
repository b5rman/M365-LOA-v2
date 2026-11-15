# PstnCollection.psm1 - PSTN call-record collection for calling-plan rightsizing (PR5, scenario 106)
#
# Uses the Microsoft Graph v1.0 callRecords getPstnCalls function
# (GET /communications/callRecords/getPstnCalls(fromDateTime=..,toDateTime=..)).
# Requires the CallRecords.Read.All application permission (Application only -- there is
# no delegated variant). A 90-day maximum date range is a hard API limit. Results page
# via @odata.nextLink when there are more than 1,000 rows.
#
# The module surfaces a per-user domestic/international call profile so 106 can flag a
# holder of the Domestic AND International Calling Plan (MCOPSTN2) who placed zero
# international PSTN calls -- a candidate to downgrade to the Domestic Calling Plan
# (MCOPSTN1). destinationContext ("domestic"/"international", per the user's location)
# gives that split directly. Reference:
# https://learn.microsoft.com/graph/api/callrecords-callrecord-getpstncalls?view=graph-rest-1.0
# https://learn.microsoft.com/graph/api/resources/callrecords-pstncalllogrow?view=graph-rest-1.0

function Get-PstnCallWindow {
    <#
    .SYNOPSIS
        Computes the fromDateTime/toDateTime window for a getPstnCalls query, capped at
        the API's 90-day maximum.
    .DESCRIPTION
        ReportPeriod is the audit's 'D<days>' token (D7/D30/D90/D180). Any request longer
        than 90 days is capped to 90 (the getPstnCalls hard limit); a malformed or zero
        period also falls back to 90. Timestamps are emitted as UTC ISO-8601 (Z-suffixed).
        $Now is injectable for deterministic testing.

        RETENTION NOTE (verified 2026-07-06 against Microsoft Learn): the generic call
        records API FAQ states callRecord OBJECTS are retained 30 days (404 beyond), but the
        Teams PSTN usage report doc explicitly scopes the longer per-country regulatory
        retention -- 150-730 days, >=365 for most countries (NL/DE/SE 180, UK 450) -- to
        "the PSTN and Direct Routing call logs available via Microsoft Graph", i.e. this
        getPstnCalls billing log. So a 90-day window returns data in every country. We keep
        the full window deliberately: a SHORTER window would see fewer calls and thus be MORE
        likely to miss an older international call and false-flag a user as domestic-only. If
        a range ever does fall outside retention and 404s, Get-PstnData's try/catch degrades
        gracefully (PstnDataLoaded=$false -> 106 skipped), so partial data never drives a rec.
        Refs: learn.microsoft.com/microsoftteams/teams-analytics-and-reports/pstn-usage-report
              learn.microsoft.com/graph/api/callrecords-callrecord-getpstncalls
    #>
    param(
        [string]$ReportPeriod = 'D90',
        [datetime]$Now = [datetime]::UtcNow
    )
    $days = 90
    if ($ReportPeriod -match '^D(\d+)$') { $days = [int]$Matches[1] }
    if ($days -gt 90 -or $days -lt 1) { $days = 90 }  # getPstnCalls query-range hard limit; guard D0/garbage
    $toUtc   = $Now.ToUniversalTime()
    $fromUtc = $toUtc.AddDays(-$days)
    return @{
        From = $fromUtc.ToString("yyyy-MM-ddTHH:mm:ssZ", [System.Globalization.CultureInfo]::InvariantCulture)
        To   = $toUtc.ToString("yyyy-MM-ddTHH:mm:ssZ",   [System.Globalization.CultureInfo]::InvariantCulture)
        Days = $days
    }
}

function Get-PstnPagingStatus {
    <#
    .SYNOPSIS
        Formats the Write-Progress status line for a paged callRecords download
        (getPstnCalls / getDirectRoutingCalls). Pure and side-effect-free.
    .DESCRIPTION
        The callRecords aggregation endpoints page via @odata.nextLink with a total
        page count that is unknown until nextLink comes back null, so an honest
        progress indicator is INDETERMINATE -- it reports the current page and the
        rows accumulated from completed pages, never a fabricated percentage. The
        caller emits this BEFORE each page request so a slow server-side aggregation
        (a single page can take many seconds while Graph tallies the tenant's whole
        call log for the window) shows liveness instead of reading as a hang -- the
        exact gap Bruno hit on the first live Direct Routing collection, where the
        console sat silent between the getPstnCalls and getDirectRoutingCalls summary
        lines. RowsSoFar is the count from COMPLETED pages (0 on page 1), so it never
        over-claims rows the in-flight request has not returned yet.
    #>
    param(
        [int]$Page,
        [int]$RowsSoFar,
        [int]$WindowDays
    )
    return "page $Page -- $RowsSoFar row(s) so far ($WindowDays-day window)"
}

function ConvertTo-PstnUserProfile {
    <#
    .SYNOPSIS
        Aggregates a collection of pstnCallLogRow objects into a per-user domestic /
        international call profile.
    .DESCRIPTION
        Returns a case-insensitive hashtable keyed by userPrincipalName; each value is
        @{ Domestic; International; Unknown; Total; Conference }. Bot call types
        (ucap_in/ucap_out) have a null/blank userPrincipalName and are skipped. An
        unrecognised destinationContext is bucketed as Unknown but still counted in Total
        (so the scenario never treats an unclassifiable call as "no calls"). Conference
        tallies the Audio Conferencing dial-in/dial-out rows (callType starting 'conf',
        case-insensitive) that getPstnCalls folds in; those rows are STILL counted in Total
        and the context buckets -- Conference is an additional per-user signal, never a
        subtraction (run-review item H).
    #>
    param([object[]]$Rows)
    $profile = @{}  # PowerShell hashtable literals are case-insensitive by default
    if (-not $Rows) { return $profile }
    foreach ($row in $Rows) {
        if (-not $row) { continue }
        $upn = $row.userPrincipalName
        if ([string]::IsNullOrWhiteSpace($upn)) { continue }  # bot rows carry no user
        if (-not $profile.ContainsKey($upn)) {
            # Run-review item H: Conference counts the Audio Conferencing dial-in/dial-out
            # rows (conf_in/conf_out) getPstnCalls folds into this log. It is a SEPARATE
            # tally: Total (and the Domestic/International/Unknown buckets) STILL include the
            # conf rows below, so Test-HasPstnEvidence and every existing consumer stay
            # byte-identical. NEVER subtract Conference from Total to make it "calling only".
            $profile[$upn] = @{ Domestic = 0; International = 0; Unknown = 0; Total = 0; Conference = 0 }
        }
        $context = ('' + $row.destinationContext).Trim().ToLowerInvariant()
        switch ($context) {
            'domestic'     { $profile[$upn].Domestic++ }
            'international' { $profile[$upn].International++ }
            default        { $profile[$upn].Unknown++ }
        }
        # Run-review item H: conf_in/conf_out are the Audio Conferencing dial-in/dial-out rows
        # getPstnCalls folds into this log -- the ONLY per-user evidence that the MCOMEETADV
        # entitlement (meeting dial-in) is actually used. Counted separately so 095/250 can key
        # idle detection on conferencing specifically; Total (and the context buckets) still
        # include these rows, so every existing consumer is byte-identical.
        if (('' + $row.callType).Trim() -match '^(?i)conf') { $profile[$upn].Conference++ }
        $profile[$upn].Total++
    }
    return $profile
}

function ConvertTo-DirectRoutingCounts {
    <#
    .SYNOPSIS
        Aggregates a collection of directRoutingLogRow objects into a per-user call COUNT.
    .DESCRIPTION
        getDirectRoutingCalls (Teams Direct Routing / bring-your-own-SBC telephony) rows
        carry NO destinationContext and NO licenseCapability/charge (verified vs Learn:
        callrecords-directroutinglogrow), so they cannot feed the Domestic/International
        split that 106 consumes -- they only establish PRESENCE ("did this user place or
        receive a call over Direct Routing in the window"). Returns a case-insensitive
        hashtable keyed by userPrincipalName -> [int] count. Bot/system rows carry a
        null/blank userPrincipalName and are skipped (same rule as ConvertTo-PstnUserProfile).
        Every non-bot row is counted regardless of successfulCall -- a failed call is still
        an attempt on a configured line, and getPstnCalls itself counts every row without a
        success filter, so this stays consistent with that log.
    #>
    param([object[]]$Rows)
    $counts = @{}  # case-insensitive by default
    if (-not $Rows) { return $counts }
    foreach ($row in $Rows) {
        if (-not $row) { continue }
        $upn = $row.userPrincipalName
        if ([string]::IsNullOrWhiteSpace($upn)) { continue }  # bot/system rows carry no user
        if (-not $counts.ContainsKey($upn)) { $counts[$upn] = 0 }
        $counts[$upn]++
    }
    return $counts
}

function Get-PstnData {
    <#
    .SYNOPSIS
        Downloads PSTN call records over the (<=90-day) report window and returns a
        per-user domestic/international profile plus a PstnDataLoaded flag. Also folds in
        a per-user Direct Routing call COUNT from getDirectRoutingCalls (T1) so a
        Direct-Routing-only phone user is not misread as PSTN-silent.
    .DESCRIPTION
        Pages getPstnCalls via @odata.nextLink. A failure (most commonly HTTP 403 when
        CallRecords.Read.All is not consented) is non-fatal: it logs a WARN, records a
        skipped-data warning, and returns PstnDataLoaded=$false with an empty profile so
        the orchestrator withholds the 'PstnData' token and scenario 106 is skipped
        (rather than reading missing data as "zero international calls" and mis-flagging).
        Mirrors the Copilot usage report's soft-fail pattern in GraphCollection.psm1.

        PstnDataComplete (Task 1, PR #84 deferred cubic finding): partial (truncated) PSTN
        data can prove PRESENCE -- a user with rows in the truncated log genuinely made
        those calls -- but can never prove ABSENCE, since their calls may sit in the unread
        pages. This flag is CP-ONLY (getPstnCalls): it defaults to $true (including the
        soft-fail path, where PstnDataLoaded=$false already gates every consumer off the
        profile) and is set $false ONLY when the getPstnCalls MaxPages backstop trips with a
        nextLink still pending, so consumers (Helpers.psm1 Test-HasPstnEvidence; scenarios
        105/106/250) can tell a genuinely clean calling-plan zero from a truncated one and
        stop treating the latter as confirmed-zero. A Direct Routing truncation does NOT set
        this flag (see PstnDirectRoutingComplete below) -- the two dimensions are independent.

        PstnDirectRoutingComplete (Finding 2, cubic PR #108): the DR analogue of the CP flag,
        defaulting to $true and set $false ONLY when the getDirectRoutingCalls MaxPages
        backstop trips with a nextLink pending. It is kept SEPARATE from PstnDataComplete so a
        truncated DR fetch never suppresses a calling-plan classification it cannot affect
        (106's downgrade / 105's shelfware path stay authoritative on complete CP data);
        instead it gates only DR-absence claims -- Test-HasPstnEvidence's authoritative-
        absence outcome and 105's confident "0 Direct Routing call records" wording.

        Direct Routing enrichment (T1, PR8): after a SUCCESSFUL getPstnCalls fetch, a second
        paginated fetch of getDirectRoutingCalls runs over the SAME window in its own
        try/catch. Its rows are folded into the per-user profile as a new DirectRouting
        COUNT (getDirectRoutingCalls carries no destinationContext, so it never touches the
        Domestic/International/Unknown/Total classification 106 consumes -- those stay
        getPstnCalls-only). A DR-only user (zero getPstnCalls rows) gains a profile entry
        with Total=0 and DirectRouting>0, closing the false-confirmed-zero for
        Direct-Routing (bring-your-own-SBC) phone users in 090/180/245/250/285. Soft-fail
        isolation runs both ways: a DR fetch failure logs a WARN and degrades to the
        getPstnCalls-only profile without discarding it (DirectRoutingLoaded=$false); a
        getPstnCalls failure soft-fails the whole collection (PstnDataLoaded=$false, token
        withheld) and the DR fetch is not surfaced, matching the existing "soft-fails the
        whole collection" contract (advertising a PstnData token whose calling-plan
        dimension is missing would over-claim). A truncated DR fetch (MaxPages backstop
        trips with a nextLink pending) sets the DR-only PstnDirectRoutingComplete=$false flag
        (NOT PstnDataComplete); an outright DR failure does NOT (it is absence-of-data, not
        truncation, surfaced via DirectRoutingLoaded=$false), so a confident getPstnCalls-based
        zero is not invalidated by an unrelated DR API hiccup. DirectRoutingLoaded is threaded
        to consumers so a confident "no Direct Routing calls" claim (105, Test-HasPstnEvidence)
        is made only when DR was actually collected AND complete.

        WINDOW CAP NOTE (T1): getDirectRoutingCalls reuses Get-PstnCallWindow's 90-day-capped
        range. getPstnCalls documents a hard 90-day query-range limit; the getDirectRoutingCalls
        Learn page (fetched 2026-07 for this change) carries NO equivalent stated cap, so
        whether it shares the 90-day maximum is UNVERIFIED pending a live run. If the DR
        endpoint rejects the range, the DR try/catch soft-fails the DR half only.
    #>
    [CmdletBinding()]
    param(
        [string]$ReportPeriod = 'D90',
        [datetime]$Now = [datetime]::UtcNow,
        [System.Collections.Generic.List[string]]$SkippedWarnings,
        [int]$MaxPages = 1000  # safety backstop against a runaway nextLink loop
    )
    # PstnWindowDays (RC6 ord 38/39/81): the REAL queried window (min(requested, 90) --
    # see Get-PstnCallWindow), threaded through to consumers (106, 250) so they never
    # substitute the raw, unclamped -ReportPeriod day count into customer-facing text.
    # Owns a real paging progress bar (below) and re-enables progress for its own scope --
    # see Get-SignInLogData's twin comment and the orchestrator's console progress policy.
    # Invoke-GraphWithRetry re-suppresses inside its own scope, so the Graph SDK's
    # per-request banner does not return along with this.
    $ProgressPreference = 'Continue'
    $result = @{ UserPstnProfile = @{}; PstnDataLoaded = $false; PstnDataComplete = $true; RowCount = 0; PageCount = 0; PstnWindowDays = 90
                 DirectRoutingLoaded = $false; DirectRoutingRowCount = 0; DirectRoutingPageCount = 0; PstnDirectRoutingComplete = $true }
    # Window is computed once, up front (Get-PstnCallWindow is pure/non-throwing), so both
    # the getPstnCalls fetch and the Direct Routing fetch (T1) query the identical range and
    # PstnWindowDays stays populated even if getPstnCalls throws before the network call.
    $window = Get-PstnCallWindow -ReportPeriod $ReportPeriod -Now $Now
    $result.PstnWindowDays = $window.Days
    try {
        Write-Host "  Downloading PSTN call records ($($window.Days)-day window) ..." -ForegroundColor DarkGreen
        $uri = "https://graph.microsoft.com/v1.0/communications/callRecords/getPstnCalls(fromDateTime=$($window.From),toDateTime=$($window.To))"
        $allRows = [System.Collections.Generic.List[object]]::new()
        $page = 0
        while ($uri -and $page -lt $MaxPages) {
            $page++
            # Emitted BEFORE the request so the bar is up during the (often multi-second)
            # server-side aggregation of a single page, not just between pages. Indeterminate
            # by necessity -- total page count is unknown until nextLink drains (see
            # Get-PstnPagingStatus). Cleared by the -Completed calls on every exit path below.
            Write-Progress -Activity 'Downloading PSTN call records' -Status (Get-PstnPagingStatus -Page $page -RowsSoFar $allRows.Count -WindowDays $window.Days)
            $resp = Invoke-GraphWithRetry -Method GET -Uri $uri
            if ($resp -and $resp.value) {
                foreach ($r in $resp.value) { [void]$allRows.Add($r) }
            }
            $uri = if ($resp) { $resp.'@odata.nextLink' } else { $null }
        }
        Write-Progress -Activity 'Downloading PSTN call records' -Completed
        # If the backstop tripped with pages still pending, the profile is PARTIAL -- surface
        # it loudly so a later "zero international calls" finding on incomplete data is not
        # mistaken for a clean result during troubleshooting.
        if ($uri -and $page -ge $MaxPages) {
            Write-Log "PSTN call-records paging hit the $MaxPages-page backstop with more pages pending -- the per-user profile is PARTIAL (106 may under-count calls for some users)" -Level WARN
            Write-Host "    WARNING: PSTN call log exceeded $MaxPages pages -- data is partial" -ForegroundColor Yellow
            if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("PSTN call records (getPstnCalls) - truncated at $MaxPages pages; profile is partial") }
            $result.PstnDataComplete = $false
        }
        $result.UserPstnProfile = ConvertTo-PstnUserProfile -Rows $allRows.ToArray()
        $result.RowCount   = $allRows.Count
        $result.PageCount  = $page
        $result.PstnDataLoaded = $true
        if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
            Write-Verbose -Message "    getPstnCalls : $($allRows.Count) PSTN call row(s) across $page page(s), $($result.UserPstnProfile.Count) user(s) with PSTN calls"
        } else {
            Write-Host "    getPstnCalls : $($allRows.Count) PSTN call row(s) across $page page(s), $($result.UserPstnProfile.Count) user(s) with PSTN calls" -ForegroundColor DarkGreen
        }
        Write-Log "PSTN call records: $($allRows.Count) rows, $($result.UserPstnProfile.Count) users with PSTN calls ($($window.Days)-day window)"
        # Live-verification observability (run-review item H): summarise the distinct callType
        # values seen so the next live run can confirm the '^conf' prefix against real data
        # (doc-verified-is-not-live-verified). DEBUG-only -- visible with -VerboseLog, no console
        # noise. Bounded to the first 20 distinct types so a pathological log can't bloat the line.
        $callTypeCounts = @{}
        foreach ($r in $allRows) {
            $ct = ('' + $r.callType).Trim()
            if ([string]::IsNullOrWhiteSpace($ct)) { $ct = '(blank)' }
            if (-not $callTypeCounts.ContainsKey($ct)) { $callTypeCounts[$ct] = 0 }
            $callTypeCounts[$ct]++
        }
        $callTypeSummary = (($callTypeCounts.GetEnumerator() | Sort-Object -Property Value -Descending |
            Select-Object -First 20 | ForEach-Object { "$($_.Key)($($_.Value))" }) -join ', ')
        Write-Log "getPstnCalls callTypes observed: $callTypeSummary" -Level DEBUG
    } catch {
        Write-Progress -Activity 'Downloading PSTN call records' -Completed
        Write-Log "PSTN call-records download failed (getPstnCalls) -- calling-plan rightsizing (106) will be skipped" -Level WARN -ErrorRecord $_
        Write-Host "    PSTN call records unavailable: $($_.Exception.Message)" -ForegroundColor Yellow
        if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("PSTN call records (getPstnCalls) - $($_.Exception.Message)") }
        $result.UserPstnProfile = @{}
        $result.PstnDataLoaded = $false
    }

    # -- Direct Routing enrichment (T1) --
    # Runs ONLY on a successful getPstnCalls fetch (the calling-plan authority 106 needs and
    # the PstnData token is gated on). Its own try/catch keeps a DR failure from discarding
    # the getPstnCalls profile; a getPstnCalls failure short-circuits here so DR is never
    # merged into an unadvertised profile. Same paging idiom, same soft-fail philosophy.
    if ($result.PstnDataLoaded) {
        try {
            # Symmetry with the getPstnCalls line above: DR previously printed nothing until
            # its post-fetch summary, so on a slow single-page DR aggregation the console sat
            # silent after "getPstnCalls : ..." -- the gap Bruno reported. This persistent line
            # marks the start in scrollback (Write-Progress clears itself on -Completed, leaving
            # no trace), and the per-page Write-Progress below shows liveness during the wait.
            Write-Host "  Downloading Direct Routing call records ($($window.Days)-day window) ..." -ForegroundColor DarkGreen
            $drUri = "https://graph.microsoft.com/v1.0/communications/callRecords/getDirectRoutingCalls(fromDateTime=$($window.From),toDateTime=$($window.To))"
            $drRows = [System.Collections.Generic.List[object]]::new()
            $drPage = 0
            while ($drUri -and $drPage -lt $MaxPages) {
                $drPage++
                Write-Progress -Activity 'Downloading Direct Routing call records' -Status (Get-PstnPagingStatus -Page $drPage -RowsSoFar $drRows.Count -WindowDays $window.Days)
                $drResp = Invoke-GraphWithRetry -Method GET -Uri $drUri
                if ($drResp -and $drResp.value) {
                    foreach ($r in $drResp.value) { [void]$drRows.Add($r) }
                }
                $drUri = if ($drResp) { $drResp.'@odata.nextLink' } else { $null }
            }
            Write-Progress -Activity 'Downloading Direct Routing call records' -Completed
            # A truncated DR fetch is an incompleteness -- a zero for a user may sit in the
            # unread pages -- but it is a DR-ONLY incompleteness. It sets its OWN flag
            # (PstnDirectRoutingComplete), NOT the shared PstnDataComplete, which is CP-only
            # (getPstnCalls): a Direct Routing truncation can never affect a Microsoft Calling
            # Plan classification, so it must not make 106 withhold its domestic/international
            # downgrade or 105 lose its authoritative calling-plan-shelfware path on perfectly
            # complete CP data (Finding 2, cubic PR #108). An outright DR failure below does
            # NOT set this flag: that is absence of data, not truncation, surfaced instead via
            # DirectRoutingLoaded=$false.
            if ($drUri -and $drPage -ge $MaxPages) {
                Write-Log "Direct Routing call-records paging hit the $MaxPages-page backstop with more pages pending -- the per-user Direct Routing counts are PARTIAL" -Level WARN
                Write-Host "    WARNING: Direct Routing call log exceeded $MaxPages pages -- data is partial" -ForegroundColor Yellow
                if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("Direct Routing call records (getDirectRoutingCalls) - truncated at $MaxPages pages; counts are partial") }
                $result.PstnDirectRoutingComplete = $false
            }
            # Fold DR counts into the per-user profile. A user with only DR calls gets a fresh
            # entry carrying the full four classification keys (all 0) plus DirectRouting and
            # Conference = 0 (DR rows are never conference rows), so 106's $profile.Total/
            # .International and 095/250's $profile.Conference reads never NRE and read a clean 0.
            $drCounts = ConvertTo-DirectRoutingCounts -Rows $drRows.ToArray()
            foreach ($drUpn in $drCounts.Keys) {
                if (-not $result.UserPstnProfile.ContainsKey($drUpn)) {
                    $result.UserPstnProfile[$drUpn] = @{ Domestic = 0; International = 0; Unknown = 0; Total = 0; DirectRouting = 0; Conference = 0 }
                }
                $result.UserPstnProfile[$drUpn].DirectRouting = $drCounts[$drUpn]
            }
            $result.DirectRoutingRowCount  = $drRows.Count
            $result.DirectRoutingPageCount = $drPage
            $result.DirectRoutingLoaded    = $true
            if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
                Write-Verbose -Message "    getDirectRoutingCalls : $($drRows.Count) Direct Routing call row(s) across $drPage page(s), $($drCounts.Count) user(s) with Direct Routing calls"
            } else {
                Write-Host "    getDirectRoutingCalls : $($drRows.Count) Direct Routing call row(s) across $drPage page(s), $($drCounts.Count) user(s) with Direct Routing calls" -ForegroundColor DarkGreen
            }
            Write-Log "Direct Routing call records: $($drRows.Count) rows, $($drCounts.Count) users with Direct Routing calls ($($window.Days)-day window)"
        } catch {
            # Soft-fail the DR half only -- the getPstnCalls profile above is intact.
            Write-Progress -Activity 'Downloading Direct Routing call records' -Completed
            Write-Log "Direct Routing call-records download failed (getDirectRoutingCalls) -- PSTN evidence falls back to the calling-plan log only" -Level WARN -ErrorRecord $_
            Write-Host "    Direct Routing call records unavailable: $($_.Exception.Message)" -ForegroundColor Yellow
            if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("Direct Routing call records (getDirectRoutingCalls) - $($_.Exception.Message)") }
            $result.DirectRoutingLoaded = $false
        }
    }
    return $result
}

Export-ModuleMember -Function Get-PstnData, Get-PstnCallWindow, Get-PstnPagingStatus, ConvertTo-PstnUserProfile, ConvertTo-DirectRoutingCounts
