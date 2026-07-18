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

function ConvertTo-PstnUserProfile {
    <#
    .SYNOPSIS
        Aggregates a collection of pstnCallLogRow objects into a per-user domestic /
        international call profile.
    .DESCRIPTION
        Returns a case-insensitive hashtable keyed by userPrincipalName; each value is
        @{ Domestic; International; Unknown; Total }. Bot call types (ucap_in/ucap_out)
        have a null/blank userPrincipalName and are skipped. An unrecognised
        destinationContext is bucketed as Unknown but still counted in Total (so the
        scenario never treats an unclassifiable call as "no calls").
    #>
    param([object[]]$Rows)
    $profile = @{}  # PowerShell hashtable literals are case-insensitive by default
    if (-not $Rows) { return $profile }
    foreach ($row in $Rows) {
        if (-not $row) { continue }
        $upn = $row.userPrincipalName
        if ([string]::IsNullOrWhiteSpace($upn)) { continue }  # bot rows carry no user
        if (-not $profile.ContainsKey($upn)) {
            $profile[$upn] = @{ Domestic = 0; International = 0; Unknown = 0; Total = 0 }
        }
        $context = ('' + $row.destinationContext).Trim().ToLowerInvariant()
        switch ($context) {
            'domestic'     { $profile[$upn].Domestic++ }
            'international' { $profile[$upn].International++ }
            default        { $profile[$upn].Unknown++ }
        }
        $profile[$upn].Total++
    }
    return $profile
}

function Get-PstnData {
    <#
    .SYNOPSIS
        Downloads PSTN call records over the (<=90-day) report window and returns a
        per-user domestic/international profile plus a PstnDataLoaded flag.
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
        pages. This flag defaults to $true (including the soft-fail path, where
        PstnDataLoaded=$false already gates every consumer off the profile) and is set
        $false ONLY when the MaxPages backstop trips with a nextLink still pending, so
        consumers (Helpers.psm1 Test-HasPstnEvidence; scenarios 105/106/250) can tell a
        genuinely clean zero from a truncated one and stop treating the latter as
        confirmed-zero.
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
    $result = @{ UserPstnProfile = @{}; PstnDataLoaded = $false; PstnDataComplete = $true; RowCount = 0; PageCount = 0; PstnWindowDays = 90 }
    try {
        $window = Get-PstnCallWindow -ReportPeriod $ReportPeriod -Now $Now
        $result.PstnWindowDays = $window.Days
        Write-Host "  Downloading PSTN call records ($($window.Days)-day window) ..." -ForegroundColor DarkGreen
        $uri = "https://graph.microsoft.com/v1.0/communications/callRecords/getPstnCalls(fromDateTime=$($window.From),toDateTime=$($window.To))"
        $allRows = [System.Collections.Generic.List[object]]::new()
        $page = 0
        while ($uri -and $page -lt $MaxPages) {
            $page++
            $resp = Invoke-GraphWithRetry -Method GET -Uri $uri
            if ($resp -and $resp.value) {
                foreach ($r in $resp.value) { [void]$allRows.Add($r) }
            }
            $uri = if ($resp) { $resp.'@odata.nextLink' } else { $null }
        }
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
        Write-Host "    getPstnCalls : $($allRows.Count) PSTN call row(s) across $page page(s), $($result.UserPstnProfile.Count) user(s) with PSTN calls" -ForegroundColor DarkGreen
        Write-Log "PSTN call records: $($allRows.Count) rows, $($result.UserPstnProfile.Count) users with PSTN calls ($($window.Days)-day window)"
    } catch {
        Write-Log "PSTN call-records download failed (getPstnCalls) -- calling-plan rightsizing (106) will be skipped" -Level WARN -ErrorRecord $_
        Write-Host "    PSTN call records unavailable: $($_.Exception.Message)" -ForegroundColor Yellow
        if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("PSTN call records (getPstnCalls) - $($_.Exception.Message)") }
        $result.UserPstnProfile = @{}
        $result.PstnDataLoaded = $false
    }
    return $result
}

Export-ModuleMember -Function Get-PstnData, Get-PstnCallWindow, ConvertTo-PstnUserProfile
