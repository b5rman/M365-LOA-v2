# SignInLogCollection.Tests.ps1 - unit tests for the non-interactive sign-in log
# profiling module (Task 1 of the sign-in log evidence plan).
# Covers candidate selection, row aggregation, the automation classifier, and
# Get-SignInLogData's paging + soft-fail contract (Invoke-GraphWithRetry mocked).

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\SignInLogCollection.psm1" -Force
}

Describe 'Get-NiCandidateUpns' {
    It 'A licensed user with recent NI activity and no interactive sign-in at all is a candidate (never-interactive account)' {
        $now = [datetime]::new(2026, 7, 18, 12, 0, 0, [System.DateTimeKind]::Utc)
        $lkp = @{ 'svc@x.com' = @{ lastSignInDateTime = $null; lastNonInteractiveSignInDateTime = '2026-07-17T08:00:00Z' } }
        $lic = @{ 'svc@x.com' = 'ENTERPRISEPACK' }
        $r = Get-NiCandidateUpns -UserLicenseMap $lic -LkpSignIn $lkp -InactiveSignInDays 30 -Now $now
        $r | Should -Be @('svc@x.com')
    }

    It 'A licensed user with recent NI activity and a STALE interactive sign-in is a candidate' {
        $now = [datetime]::new(2026, 7, 18, 12, 0, 0, [System.DateTimeKind]::Utc)
        $lkp = @{ 'svc@x.com' = @{ lastSignInDateTime = '2026-05-01T08:00:00Z'; lastNonInteractiveSignInDateTime = '2026-07-17T08:00:00Z' } }
        $lic = @{ 'svc@x.com' = 'ENTERPRISEPACK' }
        $r = Get-NiCandidateUpns -UserLicenseMap $lic -LkpSignIn $lkp -InactiveSignInDays 30 -Now $now
        $r | Should -Be @('svc@x.com')
    }

    It 'Excludes an [UNLICENSED] user even with recent NI activity' {
        $now = [datetime]::new(2026, 7, 18, 12, 0, 0, [System.DateTimeKind]::Utc)
        $lkp = @{ 'svc@x.com' = @{ lastSignInDateTime = $null; lastNonInteractiveSignInDateTime = '2026-07-17T08:00:00Z' } }
        $lic = @{ 'svc@x.com' = '[UNLICENSED]' }
        Get-NiCandidateUpns -UserLicenseMap $lic -LkpSignIn $lkp -InactiveSignInDays 30 -Now $now | Should -Be @()
    }

    It 'Excludes a UPN absent from UserLicenseMap' {
        $now = [datetime]::new(2026, 7, 18, 12, 0, 0, [System.DateTimeKind]::Utc)
        $lkp = @{ 'svc@x.com' = @{ lastSignInDateTime = $null; lastNonInteractiveSignInDateTime = '2026-07-17T08:00:00Z' } }
        $lic = @{}
        Get-NiCandidateUpns -UserLicenseMap $lic -LkpSignIn $lkp -InactiveSignInDays 30 -Now $now | Should -Be @()
    }

    It 'Excludes a user whose NI activity is older than InactiveSignInDays' {
        $now = [datetime]::new(2026, 7, 18, 12, 0, 0, [System.DateTimeKind]::Utc)
        $lkp = @{ 'svc@x.com' = @{ lastSignInDateTime = $null; lastNonInteractiveSignInDateTime = '2026-06-01T08:00:00Z' } }
        $lic = @{ 'svc@x.com' = 'ENTERPRISEPACK' }
        Get-NiCandidateUpns -UserLicenseMap $lic -LkpSignIn $lkp -InactiveSignInDays 30 -Now $now | Should -Be @()
    }

    It 'Excludes a user with no NI timestamp at all' {
        $now = [datetime]::new(2026, 7, 18, 12, 0, 0, [System.DateTimeKind]::Utc)
        $lkp = @{ 'svc@x.com' = @{ lastSignInDateTime = $null; lastNonInteractiveSignInDateTime = $null } }
        $lic = @{ 'svc@x.com' = 'ENTERPRISEPACK' }
        Get-NiCandidateUpns -UserLicenseMap $lic -LkpSignIn $lkp -InactiveSignInDays 30 -Now $now | Should -Be @()
    }

    It 'Excludes a user whose interactive sign-in is RECENT (fresher than InactiveSignInDays)' {
        $now = [datetime]::new(2026, 7, 18, 12, 0, 0, [System.DateTimeKind]::Utc)
        $lkp = @{ 'svc@x.com' = @{ lastSignInDateTime = '2026-07-16T08:00:00Z'; lastNonInteractiveSignInDateTime = '2026-07-17T08:00:00Z' } }
        $lic = @{ 'svc@x.com' = 'ENTERPRISEPACK' }
        Get-NiCandidateUpns -UserLicenseMap $lic -LkpSignIn $lkp -InactiveSignInDays 30 -Now $now | Should -Be @()
    }

    # Full elapsed days, as Build-UserContext counts them (register item 28): [int] on a fraction rounds 29.5 to 30.
    It 'A non-interactive sign-in <Elapsed> days old is recent: <Recent>' -ForEach @(
        @{ Elapsed = 29.4; Recent = $true }
        @{ Elapsed = 29.5; Recent = $true }
        @{ Elapsed = 29.9; Recent = $true }
        @{ Elapsed = 30.0; Recent = $false }
    ) {
        $now = [datetime]::new(2026, 7, 18, 12, 0, 0, [System.DateTimeKind]::Utc)
        $lkp = @{ 'svc@contoso.com' = @{ lastSignInDateTime = $null; lastNonInteractiveSignInDateTime = $now.AddDays(-$Elapsed).ToString('o') } }
        $r = @(Get-NiCandidateUpns -UserLicenseMap @{ 'svc@contoso.com' = 'ENTERPRISEPACK' } -LkpSignIn $lkp -InactiveSignInDays 30 -Now $now)
        $r.Count | Should -Be ([int]$Recent)
    }

    It 'An interactive sign-in <Elapsed> days old is stale: <Stale>' -ForEach @(
        @{ Elapsed = 29.4; Stale = $false }
        @{ Elapsed = 29.5; Stale = $false }
        @{ Elapsed = 29.9; Stale = $false }
        @{ Elapsed = 30.0; Stale = $true }
    ) {
        $now = [datetime]::new(2026, 7, 18, 12, 0, 0, [System.DateTimeKind]::Utc)
        $lkp = @{ 'svc@contoso.com' = @{ lastSignInDateTime = $now.AddDays(-$Elapsed).ToString('o'); lastNonInteractiveSignInDateTime = '2026-07-17T08:00:00Z' } }
        $r = @(Get-NiCandidateUpns -UserLicenseMap @{ 'svc@contoso.com' = 'ENTERPRISEPACK' } -LkpSignIn $lkp -InactiveSignInDays 30 -Now $now)
        $r.Count | Should -Be ([int]$Stale)
    }

    It 'Returns candidates sorted' {
        $now = [datetime]::new(2026, 7, 18, 12, 0, 0, [System.DateTimeKind]::Utc)
        $lkp = @{
            'zzz@x.com' = @{ lastSignInDateTime = $null; lastNonInteractiveSignInDateTime = '2026-07-17T08:00:00Z' }
            'aaa@x.com' = @{ lastSignInDateTime = $null; lastNonInteractiveSignInDateTime = '2026-07-17T08:00:00Z' }
        }
        $lic = @{ 'zzz@x.com' = 'ENTERPRISEPACK'; 'aaa@x.com' = 'ENTERPRISEPACK' }
        Get-NiCandidateUpns -UserLicenseMap $lic -LkpSignIn $lkp -InactiveSignInDays 30 -Now $now | Should -Be @('aaa@x.com', 'zzz@x.com')
    }

    It 'Excludes safely when the LkpSignIn value for a key is null' {
        $now = [datetime]::new(2026, 7, 18, 12, 0, 0, [System.DateTimeKind]::Utc)
        $lkp = @{ 'svc@x.com' = $null }
        $lic = @{ 'svc@x.com' = 'ENTERPRISEPACK' }
        { Get-NiCandidateUpns -UserLicenseMap $lic -LkpSignIn $lkp -InactiveSignInDays 30 -Now $now } | Should -Not -Throw
        Get-NiCandidateUpns -UserLicenseMap $lic -LkpSignIn $lkp -InactiveSignInDays 30 -Now $now | Should -Be @()
    }
}

Describe 'ConvertTo-NiUserProfile' {
    It 'Aggregates event count, distinct apps (case-insensitive), top apps, device binding, distinct IPs, OS, and legacy auth' {
        $rows = [System.Collections.Generic.List[object]]::new()
        for ($i = 0; $i -lt 5; $i++) {
            $dev = if ($i -lt 2) { [PSCustomObject]@{ deviceId = "dev$i"; operatingSystem = if ($i -eq 0) { 'Windows' } else { 'Linux' } } } else { $null }
            $client = if ($i -lt 3) { 'Browser' } else { 'Exchange ActiveSync' }
            $rows.Add([PSCustomObject]@{
                appDisplayName = if ($i % 2 -eq 0) { 'App1' } else { 'app1' }
                deviceDetail   = $dev
                ipAddress      = "10.0.0.$i"
                clientAppUsed  = $client
            })
        }
        for ($i = 0; $i -lt 3; $i++) {
            $rows.Add([PSCustomObject]@{ appDisplayName = 'App2'; deviceDetail = $null; ipAddress = "10.0.1.$i"; clientAppUsed = 'Browser' })
        }
        for ($i = 0; $i -lt 2; $i++) {
            $rows.Add([PSCustomObject]@{ appDisplayName = 'App3'; deviceDetail = $null; ipAddress = "10.0.2.$i"; clientAppUsed = 'Browser' })
        }
        $rows.Add([PSCustomObject]@{ appDisplayName = 'App4'; deviceDetail = $null; ipAddress = '10.0.3.0'; clientAppUsed = 'Browser' })

        $p = ConvertTo-NiUserProfile -Rows $rows.ToArray()

        $p.EventCount             | Should -Be 11
        $p.DistinctApps           | Should -Be 4
        @($p.TopApps)             | Should -Be @('App1', 'App2', 'App3')
        $p.DeviceBoundCount       | Should -Be 2
        $p.DeviceBoundPct         | Should -Be 18
        $p.DistinctIPs            | Should -Be 11
        @($p.OsSeen)              | Should -Be @('Linux', 'Windows')
        $p.LegacyAuthCount        | Should -Be 2
    }

    It 'Returns an EventCount 0 profile (not $null) for null or empty rows' {
        $fromNull  = ConvertTo-NiUserProfile -Rows $null
        $fromEmpty = ConvertTo-NiUserProfile -Rows @()
        $fromNull  | Should -Not -BeNullOrEmpty
        $fromEmpty | Should -Not -BeNullOrEmpty
        $fromNull.EventCount  | Should -Be 0
        $fromEmpty.EventCount | Should -Be 0
    }

    It 'Rounds DeviceBoundPct to an int and avoids divide-by-zero at 0 events' {
        $p = ConvertTo-NiUserProfile -Rows @()
        $p.DeviceBoundPct | Should -Be 0
    }

    It 'TopApps breaks a tie on equal counts alphabetically by app name' {
        $rows = [System.Collections.Generic.List[object]]::new()
        $rows.Add([PSCustomObject]@{ appDisplayName = 'Bravo'; deviceDetail = $null; ipAddress = '10.0.0.1'; clientAppUsed = 'Browser' })
        $rows.Add([PSCustomObject]@{ appDisplayName = 'Alpha'; deviceDetail = $null; ipAddress = '10.0.0.2'; clientAppUsed = 'Browser' })
        $p = ConvertTo-NiUserProfile -Rows $rows.ToArray()
        @($p.TopApps) | Should -Be @('Alpha', 'Bravo')
    }
}

Describe 'Get-NiSignatureAssessment' {
    It 'Automation: steady volume, a single app, and no registered device' {
        $profile = @{ EventCount = 5; DistinctApps = 1; DeviceBoundPct = 0; TopApps = @('Exchange Online PowerShell') }
        $a = Get-NiSignatureAssessment -NiProfile $profile -WindowDays 7
        $a.Verdict  | Should -Be 'Automation'
        $a.Evidence | Should -Match 'last 7 days'
        $a.Evidence | Should -Match '5 event'
        $a.Evidence | Should -Match 'Exchange Online PowerShell'
        $a.Evidence | Should -Not -Match '\$'
    }

    It 'Boundary: EventCount 4 (below the automation threshold) is Inconclusive' {
        $profile = @{ EventCount = 4; DistinctApps = 1; DeviceBoundPct = 0; TopApps = @('App1') }
        (Get-NiSignatureAssessment -NiProfile $profile -WindowDays 7).Verdict | Should -Be 'Inconclusive'
    }

    It 'Boundary: 3 distinct apps with 0 percent device-bound is Inconclusive (too broad for Automation, too narrow for UserDevice)' {
        $profile = @{ EventCount = 10; DistinctApps = 3; DeviceBoundPct = 0; TopApps = @('App1', 'App2', 'App3') }
        (Get-NiSignatureAssessment -NiProfile $profile -WindowDays 7).Verdict | Should -Be 'Inconclusive'
    }

    It 'UserDevice: 50 percent device-bound is consistent with a user device' {
        $profile = @{ EventCount = 10; DistinctApps = 3; DeviceBoundPct = 50; TopApps = @('App1', 'App2', 'App3') }
        (Get-NiSignatureAssessment -NiProfile $profile -WindowDays 7).Verdict | Should -Be 'UserDevice'
    }

    It 'UserDevice: 5 distinct apps with 0 percent device-bound is consistent with a user device (broad app usage)' {
        $profile = @{ EventCount = 3; DistinctApps = 5; DeviceBoundPct = 0; TopApps = @('App1', 'App2', 'App3') }
        (Get-NiSignatureAssessment -NiProfile $profile -WindowDays 7).Verdict | Should -Be 'UserDevice'
    }

    It 'Boundary: 49 percent device-bound with 3 distinct apps is Inconclusive (one below the UserDevice pct threshold)' {
        $profile = @{ EventCount = 10; DistinctApps = 3; DeviceBoundPct = 49; TopApps = @('App1', 'App2', 'App3') }
        (Get-NiSignatureAssessment -NiProfile $profile -WindowDays 7).Verdict | Should -Be 'Inconclusive'
    }

    It 'Boundary: 2 distinct apps with 0 percent device-bound is Automation (upper bound of the apps<=2 clause)' {
        $profile = @{ EventCount = 5; DistinctApps = 2; DeviceBoundPct = 0; TopApps = @('App1', 'App2') }
        (Get-NiSignatureAssessment -NiProfile $profile -WindowDays 7).Verdict | Should -Be 'Automation'
    }

    It 'Evidence text never contains the word recommendation or a dollar-sign artifact, for every verdict' {
        $automation   = Get-NiSignatureAssessment -NiProfile @{ EventCount = 5; DistinctApps = 1; DeviceBoundPct = 0; TopApps = @('App1') } -WindowDays 7
        $userDevice   = Get-NiSignatureAssessment -NiProfile @{ EventCount = 10; DistinctApps = 3; DeviceBoundPct = 50; TopApps = @('App1', 'App2', 'App3') } -WindowDays 7
        $inconclusive = Get-NiSignatureAssessment -NiProfile @{ EventCount = 10; DistinctApps = 3; DeviceBoundPct = 0; TopApps = @('App1', 'App2', 'App3') } -WindowDays 7
        foreach ($assessment in @($automation, $userDevice, $inconclusive)) {
            $assessment.Evidence | Should -Not -Match 'recommendation'
            $assessment.Evidence | Should -Not -Match '\$'
        }
    }

    It 'EventCount 0 is Inconclusive and the evidence names zero events in the window' {
        $profile = @{ EventCount = 0; DistinctApps = 0; DeviceBoundPct = 0; TopApps = @() }
        $a = Get-NiSignatureAssessment -NiProfile $profile -WindowDays 7
        $a.Verdict  | Should -Be 'Inconclusive'
        $a.Evidence | Should -Match 'no events'
    }

    It 'Reflects WindowDays in the evidence text' {
        $profile = @{ EventCount = 5; DistinctApps = 1; DeviceBoundPct = 0; TopApps = @('App1') }
        (Get-NiSignatureAssessment -NiProfile $profile -WindowDays 14).Evidence | Should -Match 'last 14 days'
    }

    # Run-review item E (2026-07-24): a personal phone running Microsoft Authenticator
    # produces the exact Automation signature (steady token refreshes, one app, 0%
    # device-bound). When EVERY observed app is a companion app, the Automation verdict
    # must not fire -- the account reads Inconclusive with phone-pattern evidence, so a
    # workload-active human is no longer offered "convert to a Workload Identity".
    It 'Authenticator-only traffic never classifies as Automation (run-review item E)' {
        $p = ConvertTo-NiUserProfile -Rows @(
            1..86 | ForEach-Object { [PSCustomObject]@{ appDisplayName = 'Microsoft Authenticator App'; deviceDetail = $null; ipAddress = '1.1.1.1'; clientAppUsed = 'Mobile Apps and Desktop clients' } }
        )
        $a = Get-NiSignatureAssessment -NiProfile $p -WindowDays 7
        $a.Verdict  | Should -Be 'Inconclusive'
        $a.Evidence | Should -Match 'Authenticator'
        $a.Evidence | Should -Match "user's phone"
        $a.Evidence | Should -Not -Match 'unattended automation rather'
    }
    It 'A genuine single-app automation signature still classifies as Automation (regression guard)' {
        $p = ConvertTo-NiUserProfile -Rows @(
            1..20 | ForEach-Object { [PSCustomObject]@{ appDisplayName = 'PowerShell-SMTP-Relay'; deviceDetail = $null; ipAddress = '10.0.0.5'; clientAppUsed = 'Other clients' } }
        )
        (Get-NiSignatureAssessment -NiProfile $p -WindowDays 7).Verdict | Should -Be 'Automation'
    }
    It 'Authenticator mixed with a second non-companion app keeps the normal classification path' {
        $rows = @(1..10 | ForEach-Object { [PSCustomObject]@{ appDisplayName = 'Microsoft Authenticator App'; deviceDetail = $null; ipAddress = '1.1.1.1'; clientAppUsed = 'Mobile Apps and Desktop clients' } })
        $rows += @(1..10 | ForEach-Object { [PSCustomObject]@{ appDisplayName = 'CustomDaemon'; deviceDetail = $null; ipAddress = '10.0.0.5'; clientAppUsed = 'Other clients' } })
        (Get-NiSignatureAssessment -NiProfile (ConvertTo-NiUserProfile -Rows $rows) -WindowDays 7).Verdict | Should -Be 'Automation'
    }

    # D5 wording fix (Step 1): TopApps is capped at 3 (ConvertTo-NiUserProfile's own
    # Select-Object -First 3). When DistinctApps exceeds the shown count the old text
    # named only the top 3 with no signal the list was cut short -- "8 distinct
    # applications (A, B, C)" read as if A/B/C were the complete set.
    It 'Names a truncated app list with "including" when the shown apps are fewer than the distinct count' {
        $profile = @{ EventCount = 10; DistinctApps = 8; DeviceBoundPct = 60; TopApps = @('AppA', 'AppB', 'AppC') }
        $a = Get-NiSignatureAssessment -NiProfile $profile -WindowDays 7
        $a.Evidence | Should -Match '8 distinct applications \(including AppA, AppB, AppC\)'
    }

    It 'Keeps the bare app list (no "including") when the shown apps equal the distinct count' {
        $profile = @{ EventCount = 10; DistinctApps = 3; DeviceBoundPct = 60; TopApps = @('AppA', 'AppB', 'AppC') }
        $a = Get-NiSignatureAssessment -NiProfile $profile -WindowDays 7
        $a.Evidence | Should -Match '3 distinct applications \(AppA, AppB, AppC\)'
        $a.Evidence | Should -Not -Match 'including'
    }

    # D5 wording fix (Step 2): the UserDevice lead now follows the ALREADY-COMPUTED
    # device-bound share -- wording only. The Verdict assertions in both tests below are
    # the guard that the Automation/UserDevice/Inconclusive thresholds were not touched.
    It 'UserDevice at 0 percent device-bound (apps-driven) leads with the apps-refreshing-tokens wording, verdict unchanged' {
        $profile = @{ EventCount = 10; DistinctApps = 5; DeviceBoundPct = 0; TopApps = @('App1', 'App2', 'App3', 'App4', 'App5') }
        $a = Get-NiSignatureAssessment -NiProfile $profile -WindowDays 7
        $a.Verdict  | Should -Be 'UserDevice' -Because 'apps >= 5 alone must still classify UserDevice -- the wording change must not move this threshold'
        $a.Evidence | Should -Match "This pattern is consistent with apps refreshing tokens on a user's behalf, not unattended automation\."
        $a.Evidence | Should -Not -Match "a user's enrolled device or apps refreshing tokens"
    }

    It 'UserDevice at 100 percent device-bound keeps the original enrolled-device wording, verdict unchanged' {
        $profile = @{ EventCount = 10; DistinctApps = 3; DeviceBoundPct = 100; TopApps = @('App1', 'App2', 'App3') }
        $a = Get-NiSignatureAssessment -NiProfile $profile -WindowDays 7
        $a.Verdict  | Should -Be 'UserDevice' -Because 'pct >= 50 alone must still classify UserDevice -- the wording change must not move this threshold'
        $a.Evidence | Should -Match "This pattern is consistent with a user's enrolled device or apps refreshing tokens, not unattended automation\."
        $a.Evidence | Should -Not -Match "apps refreshing tokens on a user's behalf"
    }
}

Describe 'Get-PaceSleepMs' {
    It 'Returns 0 when there is no prior request this run (ElapsedSinceLastRequestMs is null)' {
        Get-PaceSleepMs -ElapsedSinceLastRequestMs $null -MinIntervalMs 2200 | Should -Be 0
    }

    It 'Returns 0 once the minimum interval has already elapsed' {
        Get-PaceSleepMs -ElapsedSinceLastRequestMs 2500 -MinIntervalMs 2200 | Should -Be 0
    }

    It 'Returns 0 exactly at the minimum interval boundary' {
        Get-PaceSleepMs -ElapsedSinceLastRequestMs 2200 -MinIntervalMs 2200 | Should -Be 0
    }

    It 'Returns the remaining milliseconds when less than the interval has elapsed' {
        Get-PaceSleepMs -ElapsedSinceLastRequestMs 500 -MinIntervalMs 2200 | Should -Be 1700
    }
}

Describe 'Get-BatchPaceSleepMs' {
    # Concurrency changes what "pacing" has to mean. Serially, one request per interval
    # keeps us under Graph's documented 5-requests-per-10-seconds signIn limit. With N
    # requests in flight at once, the SAME limit has to be honoured in aggregate: a wave
    # of N concurrent requests owes N intervals of wall time before the next wave may
    # fire. That makes the limiter -- not the round-trip latency -- the binding
    # constraint, which is the whole point (see PR body: the stage was using a fifth of
    # the permitted request rate because every round-trip was serialized).
    It 'A wave that ran faster than its aggregate allowance sleeps for the remainder' {
        # 4 concurrent requests owe 4 x 2200 = 8800 ms; the wave itself took 6000 ms.
        Get-BatchPaceSleepMs -BatchSize 4 -ElapsedMs 6000 -MinRequestIntervalMs 2200 | Should -Be 2800
    }

    It 'A wave that already spanned its aggregate allowance sleeps 0' {
        Get-BatchPaceSleepMs -BatchSize 4 -ElapsedMs 9000 -MinRequestIntervalMs 2200 | Should -Be 0
    }

    It 'Sleeps 0 exactly at the aggregate boundary' {
        Get-BatchPaceSleepMs -BatchSize 4 -ElapsedMs 8800 -MinRequestIntervalMs 2200 | Should -Be 0
    }

    It 'Scales the allowance with batch size -- a single-request wave owes one interval, not four' {
        Get-BatchPaceSleepMs -BatchSize 1 -ElapsedMs 0 -MinRequestIntervalMs 2200 | Should -Be 2200
        Get-BatchPaceSleepMs -BatchSize 4 -ElapsedMs 0 -MinRequestIntervalMs 2200 | Should -Be 8800
    }

    It 'Never returns a negative sleep' {
        Get-BatchPaceSleepMs -BatchSize 1 -ElapsedMs 99999 -MinRequestIntervalMs 2200 | Should -Be 0
    }

    It 'An empty wave owes nothing' {
        Get-BatchPaceSleepMs -BatchSize 0 -ElapsedMs 0 -MinRequestIntervalMs 2200 | Should -Be 0
    }
}

Describe 'Get-SignInQueryUri' {
    # Extracted so the serial probe and the concurrent workers cannot drift apart on the
    # filter, the encoding, or the page size -- one builder, two callers.
    It 'Builds the canonical NI filter at top=999, doubling the UPN apostrophe, with the filter value URL-encoded' {
        $uri = Get-SignInQueryUri -BaseUri 'https://graph.microsoft.com/beta' -Upn "o'brien@contoso.com" -FromIso '2026-07-11T12:00:00Z'
        $uri | Should -Match '^https://graph\.microsoft\.com/beta/auditLogs/signIns\?\$filter='
        $uri | Should -Match '\$top=999'
        $m = [regex]::Match($uri, '\$filter=([^&]+)&')
        $m.Success | Should -BeTrue
        $decoded = [uri]::UnescapeDataString($m.Groups[1].Value)
        $decoded | Should -Match "o''brien"
        $decoded | Should -Match "signInEventTypes/any\(t: t eq 'nonInteractiveUser'\)"
        $decoded | Should -Match 'createdDateTime ge 2026-07-11T12:00:00Z'
    }

    It 'Never leaves a raw # in the URI for a guest UPN (a fragment char would truncate the query string)' {
        $uri = Get-SignInQueryUri -BaseUri 'https://graph.microsoft.com/beta' -Upn 'guest_ext.com#EXT#@contoso.onmicrosoft.com' -FromIso '2026-07-11T12:00:00Z'
        $uri | Should -Not -Match '#'
    }

    It 'Honours an explicit Top' {
        Get-SignInQueryUri -BaseUri 'https://graph.microsoft.com/beta' -Upn 'a@x.com' -FromIso '2026-07-11T12:00:00Z' -Top 1 | Should -Match '\$top=1(?!\d)'
    }
}

Describe 'Get-SignInLogData' {
    BeforeEach {
        # Pacing (Start-Sleep) and the live status bar (Write-Progress) are new in this
        # module -- mock both everywhere so existing tests don't regress to real
        # multi-second delays, and so the new pacing/progress tests below can assert
        # on call counts without console side effects.
        Mock Start-Sleep    -ModuleName SignInLogCollection {}
        Mock Write-Progress -ModuleName SignInLogCollection {}
        # Candidates 2..N are profiled CONCURRENTLY through Invoke-SignInBatch, using a
        # bearer token lifted by Get-SignInGraphToken. Both are real network seams, so mock
        # them by default: without this, every multi-candidate test would attempt a live
        # Graph call. The default batch mock mirrors the single-row shape the
        # Invoke-GraphWithRetry mocks use for the serial probe, so a candidate profiled
        # concurrently looks identical to one profiled serially.
        Mock Get-SignInGraphToken -ModuleName SignInLogCollection { 'test-bearer-token' }
        Mock Invoke-SignInBatch -ModuleName SignInLogCollection {
            param($Items, $Token, $TimeoutSec)
            @(@($Items) | ForEach-Object {
                @{
                    Upn = $_.Upn; Uri = $_.Uri; Page = $_.Page; Attempt = $_.Attempt
                    Success = $true
                    Rows = @([PSCustomObject]@{ appDisplayName = 'App1'; deviceDetail = $null; ipAddress = '1.1.1.1'; clientAppUsed = 'Browser' })
                    NextLink = $null; StatusCode = 200; Error = $null
                }
            })
        }
    }

    It 'Happy path: profiles all candidates and reports SignInLogLoaded=true' {
        Mock Invoke-GraphWithRetry -ModuleName SignInLogCollection {
            @{ value = @([PSCustomObject]@{ appDisplayName = 'App1'; deviceDetail = $null; ipAddress = '1.1.1.1'; clientAppUsed = 'Browser' }) }
        }
        Mock Write-Log  -ModuleName SignInLogCollection {}
        Mock Write-Host -ModuleName SignInLogCollection {}
        $r = Get-SignInLogData -CandidateUpns @('a@x.com', 'b@x.com')
        $r.SignInLogLoaded        | Should -BeTrue
        $r.QueriedCount           | Should -Be 2
        $r.CandidateCount         | Should -Be 2
        $r.UserNiAssessment.Count | Should -Be 2
        $r.UserNiProfile.Count    | Should -Be 2
        # Candidate 1 goes through the serial structural probe, candidate 2 through the
        # concurrent wave -- both land in the same maps, indistinguishable to consumers.
        Should -Invoke Invoke-GraphWithRetry -ModuleName SignInLogCollection -Times 1 -Exactly
        Should -Invoke Invoke-SignInBatch    -ModuleName SignInLogCollection -Times 1 -Exactly
    }

    It 'A failure on the FIRST candidate soft-fails the whole collection' {
        Mock Invoke-GraphWithRetry -ModuleName SignInLogCollection { throw 'Forbidden (403): Directory.Read.All not granted' }
        Mock Write-Log  -ModuleName SignInLogCollection {}
        Mock Write-Host -ModuleName SignInLogCollection {}
        $warns = [System.Collections.Generic.List[string]]::new()
        $r = Get-SignInLogData -CandidateUpns @('a@x.com') -SkippedWarnings $warns
        $r.SignInLogLoaded        | Should -BeFalse
        $r.UserNiAssessment.Count | Should -Be 0
        $r.UserNiProfile.Count    | Should -Be 0
        $warns.Count              | Should -Be 1
    }

    It 'A failure on the SECOND candidate does not invalidate the first (soft-fail is per-candidate after the first succeeds)' {
        # Candidate 2 is profiled on the CONCURRENT path, so its failure arrives as a
        # non-success record rather than a thrown exception. 403 is deliberately
        # non-retryable, so the candidate is dropped after one attempt.
        Mock Invoke-GraphWithRetry -ModuleName SignInLogCollection {
            @{ value = @([PSCustomObject]@{ appDisplayName = 'App1'; deviceDetail = $null; ipAddress = '1.1.1.1'; clientAppUsed = 'Browser' }) }
        }
        Mock Invoke-SignInBatch -ModuleName SignInLogCollection {
            param($Items, $Token, $TimeoutSec)
            @(@($Items) | ForEach-Object {
                @{ Upn = $_.Upn; Uri = $_.Uri; Page = $_.Page; Attempt = $_.Attempt
                   Success = $false; Rows = @(); NextLink = $null; StatusCode = 403; Error = 'HTTP 403 Forbidden' }
            })
        }
        Mock Write-Log  -ModuleName SignInLogCollection {}
        Mock Write-Host -ModuleName SignInLogCollection {}
        $r = Get-SignInLogData -CandidateUpns @('a@x.com', 'b@x.com')
        $r.SignInLogLoaded                         | Should -BeTrue
        $r.UserNiAssessment.ContainsKey('a@x.com')  | Should -BeTrue
        $r.UserNiAssessment.ContainsKey('b@x.com')  | Should -BeFalse
        $r.QueriedCount                            | Should -Be 1
        # A definitive 4xx must not be retried -- one attempt only.
        Should -Invoke Invoke-SignInBatch -ModuleName SignInLogCollection -Times 1 -Exactly
    }

    It 'An empty candidate set returns SignInLogLoaded=true with empty maps and makes zero Graph calls' {
        Mock Invoke-GraphWithRetry -ModuleName SignInLogCollection { @{ value = @() } }
        Mock Write-Log  -ModuleName SignInLogCollection {}
        Mock Write-Host -ModuleName SignInLogCollection {}
        $r = Get-SignInLogData -CandidateUpns @()
        $r.SignInLogLoaded        | Should -BeTrue
        $r.UserNiAssessment.Count | Should -Be 0
        $r.UserNiProfile.Count    | Should -Be 0
        Should -Invoke Invoke-GraphWithRetry -ModuleName SignInLogCollection -Times 0 -Exactly
    }

    It 'Handles no candidates returned by the real selector: <Case>' -TestCases @(
        @{ Case = 'empty lookup' }
        @{ Case = 'recent interactive sign-in excludes the licensed user' }
    ) {
        param($Case)
        Mock Invoke-GraphWithRetry -ModuleName SignInLogCollection { throw 'No Graph request expected' }
        Mock Write-Log -ModuleName SignInLogCollection {}
        Mock Write-Host -ModuleName SignInLogCollection {}
        $now = [datetime]::new(2026, 7, 18, 12, 0, 0, [System.DateTimeKind]::Utc)
        $licenses = @{}
        $signIns = @{}
        if ($Case -ne 'empty lookup') {
            $licenses['active@example.invalid'] = 'ENTERPRISEPACK'
            $signIns['active@example.invalid'] = @{
                lastSignInDateTime = '2026-07-18T10:00:00Z'
                lastNonInteractiveSignInDateTime = '2026-07-18T11:00:00Z'
            }
        }
        # Keep the same assignment/call boundary as the orchestrator: do not wrap
        # the selector in @(), which would hide its empty-pipeline return shape.
        $candidates = Get-NiCandidateUpns -UserLicenseMap $licenses -LkpSignIn $signIns -Now $now
        $warnings = [System.Collections.Generic.List[string]]::new()
        $r = Get-SignInLogData -CandidateUpns $candidates -SkippedWarnings $warnings -Now $now
        $r.SignInLogLoaded        | Should -BeTrue
        $r.CandidateCount         | Should -Be 0
        $r.QueriedCount           | Should -Be 0
        $r.UserNiAssessment.Count | Should -Be 0
        $r.UserNiProfile.Count    | Should -Be 0
        $warnings.Count          | Should -Be 0
        Should -Invoke Invoke-GraphWithRetry -ModuleName SignInLogCollection -Times 0 -Exactly
        Should -Invoke Get-SignInGraphToken -ModuleName SignInLogCollection -Times 0 -Exactly
        Should -Invoke Invoke-SignInBatch -ModuleName SignInLogCollection -Times 0 -Exactly
    }

    It 'Still profiles a candidate returned by the real selector' {
        Mock Invoke-GraphWithRetry -ModuleName SignInLogCollection { @{ value = @() } }
        Mock Write-Log -ModuleName SignInLogCollection {}
        Mock Write-Host -ModuleName SignInLogCollection {}
        $now = [datetime]::new(2026, 7, 18, 12, 0, 0, [System.DateTimeKind]::Utc)
        $licenses = @{ 'service@example.invalid' = 'ENTERPRISEPACK' }
        $signIns = @{ 'service@example.invalid' = @{
            lastSignInDateTime = $null
            lastNonInteractiveSignInDateTime = '2026-07-18T11:00:00Z'
        } }
        $candidates = Get-NiCandidateUpns -UserLicenseMap $licenses -LkpSignIn $signIns -Now $now
        $r = Get-SignInLogData -CandidateUpns $candidates -Now $now
        $r.SignInLogLoaded | Should -BeTrue
        $r.CandidateCount  | Should -Be 1
        $r.QueriedCount    | Should -Be 1
        $r.UserNiProfile.ContainsKey('service@example.invalid') | Should -BeTrue
        Should -Invoke Invoke-GraphWithRetry -ModuleName SignInLogCollection -Times 1 -Exactly
        Should -Invoke Get-SignInGraphToken -ModuleName SignInLogCollection -Times 0 -Exactly
        Should -Invoke Invoke-SignInBatch -ModuleName SignInLogCollection -Times 0 -Exactly
    }

    It 'Skips an unusable candidate entry instead of aborting the run: <Case>' -TestCases @(
        @{ Case = 'a null element'; Upns = @($null) }
        @{ Case = 'an empty string'; Upns = @('') }
        @{ Case = 'a whitespace-only UPN'; Upns = @('   ') }
    ) {
        param($Case, $Upns)
        # These three do NOT all fail the same way, which is why all three are here.
        # $null and '' are refused by Get-SignInQueryUri's Mandatory [string] at a call site
        # outside any try/catch, so before the filter they aborted the whole audit -- that is
        # the production shape, since SkuInventory Trims a whitespace UPN to '' upstream.
        # '   ' BINDS instead, so it never crashed: it reached Graph as a useless query. It is
        # here because a truthiness or -ne '' filter would still let it through.
        Mock Invoke-GraphWithRetry -ModuleName SignInLogCollection { throw 'No Graph request expected' }
        Mock Write-Log -ModuleName SignInLogCollection {}
        Mock Write-Host -ModuleName SignInLogCollection {}
        $warnings = [System.Collections.Generic.List[string]]::new()
        $r = Get-SignInLogData -CandidateUpns $Upns -SkippedWarnings $warnings
        $r.SignInLogLoaded | Should -BeTrue
        $r.CandidateCount  | Should -Be 0
        $r.QueriedCount    | Should -Be 0
        $warnings.Count    | Should -Be 1
        $warnings[0]       | Should -BeExactly 'Sign-in log profiling - skipped 1 candidate entry with a blank user principal name'
        Should -Invoke Invoke-GraphWithRetry -ModuleName SignInLogCollection -Times 0 -Exactly
        # The operator-facing half of "never dropped silently". Without this, deleting the
        # Write-Log line survives the whole suite -- the SkippedWarnings assertions above
        # only cover the summary-file half.
        Should -Invoke Write-Log -ModuleName SignInLogCollection -Times 1 -Exactly -ParameterFilter {
            $Level -eq 'WARN' -and $Message -eq 'Sign-in log profiling: 1 candidate entry could not be queried (blank user principal name) -- skipped; those accounts keep pre-existing hedged wording'
        }
    }

    It 'Queries the usable candidates and records only the blank ones as skipped' {
        Mock Invoke-GraphWithRetry -ModuleName SignInLogCollection { @{ value = @() } }
        Mock Write-Log -ModuleName SignInLogCollection {}
        Mock Write-Host -ModuleName SignInLogCollection {}
        $warnings = [System.Collections.Generic.List[string]]::new()
        $r = Get-SignInLogData -CandidateUpns @('b@example.invalid', '', 'a@example.invalid', '  ') -SkippedWarnings $warnings
        $r.CandidateCount | Should -Be 2
        $r.QueriedCount   | Should -Be 2
        $r.UserNiProfile.ContainsKey('a@example.invalid') | Should -BeTrue
        $r.UserNiProfile.ContainsKey('b@example.invalid') | Should -BeTrue
        $warnings.Count   | Should -Be 1
        $warnings[0]      | Should -BeExactly 'Sign-in log profiling - skipped 2 candidate entries with a blank user principal name'
        Should -Invoke Write-Log -ModuleName SignInLogCollection -Times 1 -Exactly -ParameterFilter {
            $Level -eq 'WARN' -and $Message -eq 'Sign-in log profiling: 2 candidate entries could not be queried (blank user principal name) -- skipped; those accounts keep pre-existing hedged wording'
        }
        # Candidate 1 goes down the serial probe, candidate 2 through the concurrent batch:
        # one call each proves both usable entries survived the filter, on both code paths.
        Should -Invoke Invoke-GraphWithRetry -ModuleName SignInLogCollection -Times 1 -Exactly
        Should -Invoke Invoke-SignInBatch -ModuleName SignInLogCollection -Times 1 -Exactly
    }

    It 'Records no skip warning when nobody qualifies, and none when every candidate is usable' -TestCases @(
        @{ Case = 'no candidates at all'; Upns = $null; Expected = 0 }
        @{ Case = 'every candidate usable'; Upns = @('a@example.invalid'); Expected = 1 }
    ) {
        param($Case, $Upns, $Expected)
        # The control for the warning above: an absent candidate list is not a skipped entry,
        # so the count arithmetic must not report one.
        Mock Invoke-GraphWithRetry -ModuleName SignInLogCollection { @{ value = @() } }
        Mock Write-Log -ModuleName SignInLogCollection {}
        Mock Write-Host -ModuleName SignInLogCollection {}
        $warnings = [System.Collections.Generic.List[string]]::new()
        $r = Get-SignInLogData -CandidateUpns $Upns -SkippedWarnings $warnings
        $r.CandidateCount | Should -Be $Expected
        $warnings.Count   | Should -Be 0
        Should -Invoke Write-Log -ModuleName SignInLogCollection -Times 0 -Exactly -ParameterFilter {
            $Message -like 'Sign-in log profiling: * could not be queried*'
        }
    }

    It 'MaxCandidates truncates the candidate list and records a SkippedWarnings entry' {
        Mock Invoke-GraphWithRetry -ModuleName SignInLogCollection { @{ value = @() } }
        Mock Write-Log  -ModuleName SignInLogCollection {}
        Mock Write-Host -ModuleName SignInLogCollection {}
        $warns = [System.Collections.Generic.List[string]]::new()
        $r = Get-SignInLogData -CandidateUpns @('a@x.com', 'b@x.com') -MaxCandidates 1 -SkippedWarnings $warns
        $r.QueriedCount | Should -Be 1
        $warns.Count    | Should -Be 1
        $warns[0]       | Should -Match 'truncat'
        Should -Invoke Invoke-GraphWithRetry -ModuleName SignInLogCollection -Times 1 -Exactly
    }

    It 'Pages via @odata.nextLink up to MaxPagesPerUser' {
        Mock Invoke-GraphWithRetry -ModuleName SignInLogCollection {
            @{ value = @([PSCustomObject]@{ appDisplayName = 'App1'; deviceDetail = $null; ipAddress = '1.1.1.1'; clientAppUsed = 'Browser' })
               '@odata.nextLink' = 'https://graph.microsoft.com/beta/next' }
        }
        Mock Write-Log  -ModuleName SignInLogCollection {}
        Mock Write-Host -ModuleName SignInLogCollection {}
        $r = Get-SignInLogData -CandidateUpns @('a@x.com') -MaxPagesPerUser 3
        $r.UserNiProfile['a@x.com'].EventCount | Should -Be 3
        Should -Invoke Invoke-GraphWithRetry -ModuleName SignInLogCollection -Times 3 -Exactly
    }

    It 'Builds a URI with the doubled apostrophe, the NI filter, the lookback window, and a select clause' {
        $script:capturedUri = $null
        Mock Invoke-GraphWithRetry -ModuleName SignInLogCollection { param($Method, $Uri) $script:capturedUri = $Uri; @{ value = @() } }
        Mock Write-Log  -ModuleName SignInLogCollection {}
        Mock Write-Host -ModuleName SignInLogCollection {}
        $now = [datetime]::new(2026, 7, 18, 12, 0, 0, [System.DateTimeKind]::Utc)
        Get-SignInLogData -CandidateUpns @("o'brien@contoso.com") -Now $now -LookbackDays 7 | Out-Null
        # cubic r1 (F6): the $filter query-string VALUE is now URL-encoded ([uri]::EscapeDataString),
        # so assert against the decoded filter value rather than raw substrings -- this stays
        # meaningful (and readable) regardless of how the encoder escapes individual characters.
        $script:capturedUri | Should -Match '^https://graph\.microsoft\.com/beta/auditLogs/signIns\?\$filter='
        $filterMatch = [regex]::Match($script:capturedUri, '\$filter=([^&]+)&')
        $filterMatch.Success | Should -BeTrue
        $decodedFilter = [uri]::UnescapeDataString($filterMatch.Groups[1].Value)
        $decodedFilter | Should -Match "o''brien"
        $decodedFilter | Should -Match "signInEventTypes/any\(t: t eq 'nonInteractiveUser'\)"
        $decodedFilter | Should -Match 'createdDateTime ge 2026-07-11T12:00:00Z'
        $script:capturedUri | Should -Match '\$select='
    }

    It 'Requests the endpoint-maximum page size (top=999) so a chatty candidate costs one paced request, not three' {
        # Root cause of the ~11-minute profiling stage on real runs: candidates are BY
        # CONSTRUCTION accounts with recent NI activity (hourly token refreshes), so at
        # $top=100 nearly every candidate paged to the MaxPagesPerUser=3 cap = 3 throttle-
        # paced requests (~6.8s each at MinRequestIntervalMs=2200). Graph documents the
        # signIns max page size as 1,000 (Learn: List signIns) and the throttle counts
        # REQUESTS not rows, so one big page is strictly faster AND a larger sample.
        $script:capturedUri = $null
        Mock Invoke-GraphWithRetry -ModuleName SignInLogCollection { param($Method, $Uri) $script:capturedUri = $Uri; @{ value = @() } }
        Mock Write-Log  -ModuleName SignInLogCollection {}
        Mock Write-Host -ModuleName SignInLogCollection {}
        Get-SignInLogData -CandidateUpns @('a@x.com') | Out-Null
        $script:capturedUri | Should -Match '\$top=999'
        $script:capturedUri | Should -Not -Match '\$top=100(?!\d)'
    }

    It 'Encodes a guest UPN containing #EXT# so the fragment-breaking char never appears raw in the URI' {
        $script:capturedUri = $null
        Mock Invoke-GraphWithRetry -ModuleName SignInLogCollection { param($Method, $Uri) $script:capturedUri = $Uri; @{ value = @() } }
        Mock Write-Log  -ModuleName SignInLogCollection {}
        Mock Write-Host -ModuleName SignInLogCollection {}
        Get-SignInLogData -CandidateUpns @('guest_external.com#EXT#@contoso.onmicrosoft.com') | Out-Null
        $script:capturedUri | Should -Not -BeNullOrEmpty
        # A raw '#' after the path would be interpreted as the start of a URI fragment,
        # silently truncating the query string -- assert none survives unencoded.
        $pathAndQuery = $script:capturedUri
        $pathAndQuery.Contains('#') | Should -BeFalse
        $filterMatch = [regex]::Match($script:capturedUri, '\$filter=([^&]+)&')
        $filterMatch.Success | Should -BeTrue
        $decodedFilter = [uri]::UnescapeDataString($filterMatch.Groups[1].Value)
        $decodedFilter | Should -Match ([regex]::Escape('guest_external.com#EXT#@contoso.onmicrosoft.com'))
    }

    It 'A candidate with zero rows in the window still gets an Inconclusive assessment (present in the map)' {
        Mock Invoke-GraphWithRetry -ModuleName SignInLogCollection { @{ value = @() } }
        Mock Write-Log  -ModuleName SignInLogCollection {}
        Mock Write-Host -ModuleName SignInLogCollection {}
        $r = Get-SignInLogData -CandidateUpns @('a@x.com')
        $r.UserNiProfile['a@x.com'].EventCount     | Should -Be 0
        $r.UserNiAssessment.ContainsKey('a@x.com') | Should -BeTrue
        $r.UserNiAssessment['a@x.com'].Verdict     | Should -Be 'Inconclusive'
    }

    It 'Paces every request on the serial probe, not just between candidates -- never before the very first request, always before every request after it' {
        # Scoped to ONE candidate now that only the first is profiled serially: it pages
        # three times (nextLink on pages 1 and 2), so 3 requests -> 2 pacing gaps, and the
        # very first request of the run is never paced. A single candidate also means no
        # concurrent wave runs, so every Start-Sleep observed here belongs to this path
        # (wave-level pacing is asserted separately against Get-BatchPaceSleepMs).
        $script:reqCall = 0
        Mock Invoke-GraphWithRetry -ModuleName SignInLogCollection {
            $script:reqCall++
            if ($script:reqCall -lt 3) {
                @{ value = @([PSCustomObject]@{ appDisplayName = 'App1'; deviceDetail = $null; ipAddress = '1.1.1.1'; clientAppUsed = 'Browser' })
                   '@odata.nextLink' = 'https://graph.microsoft.com/beta/next' }
            } else {
                @{ value = @() }
            }
        }
        Mock Write-Log  -ModuleName SignInLogCollection {}
        Mock Write-Host -ModuleName SignInLogCollection {}
        Get-SignInLogData -CandidateUpns @('a@x.com') -MaxPagesPerUser 3 | Out-Null
        Should -Invoke Invoke-GraphWithRetry -ModuleName SignInLogCollection -Times 3 -Exactly
        Should -Invoke Start-Sleep -ModuleName SignInLogCollection -Times 2 -Exactly
    }

    It 'Marks the pacing clock before EVERY attempt on the serial probe, success or failure -- never skipped on a failed request' {
        # New-PaceStopwatch is the only place the pacing clock is (re)started, so asserting
        # its call count directly proves whether the mark ran ahead of the FAILED attempt
        # too, without depending on real wall-clock timing (which a Start-Sleep-mocked test
        # cannot observe -- no real time passes for either a buggy or a fixed code path, so
        # a timing-based assertion here would pass regardless of a regression).
        #
        # Scoped to the serial probe's own pages now that only candidate 1 is serial: page 1
        # succeeds, page 2 throws. Expected 2 marks, one per request ATTEMPT -- the mark
        # fires unconditionally BEFORE the call, so no failure path can skip it. If a future
        # change moved it back into a success-only branch it would be invoked once, silently
        # skipping the failed attempt.
        $script:reqCall = 0
        Mock Invoke-GraphWithRetry -ModuleName SignInLogCollection {
            $script:reqCall++
            if ($script:reqCall -eq 1) {
                @{ value = @(); '@odata.nextLink' = 'https://graph.microsoft.com/beta/next' }
            } else {
                throw 'Gateway Timeout (504)'
            }
        }
        Mock New-PaceStopwatch -ModuleName SignInLogCollection { [System.Diagnostics.Stopwatch]::StartNew() }
        Mock Write-Log  -ModuleName SignInLogCollection {}
        Mock Write-Host -ModuleName SignInLogCollection {}
        $r = Get-SignInLogData -CandidateUpns @('a@x.com') -MaxPagesPerUser 3
        Should -Invoke Invoke-GraphWithRetry -ModuleName SignInLogCollection -Times 2 -Exactly
        Should -Invoke New-PaceStopwatch     -ModuleName SignInLogCollection -Times 2 -Exactly
        # A failure anywhere in the FIRST candidate (any page) is still structural: it is
        # the probe, so the whole collection soft-fails rather than reporting a candidate
        # profiled from a half-read page set.
        $r.SignInLogLoaded | Should -BeFalse
    }

    It 'Marks the pacing clock BEFORE firing the request, not after -- a slow request counts toward the interval instead of padding it' {
        # 2026-07-19 fix: an earlier version reset the clock in a `finally` AFTER
        # Invoke-GraphWithRetry returned, so the interval was measured from when the
        # PREVIOUS request finished -- meaning a request's own round-trip time was pure
        # overhead stacked on top of MinRequestIntervalMs rather than counting toward it
        # (the exact bug Bruno's "pacing is very slow, are we at max pace?" surfaced).
        # A shared ordered call log proves the fix directly: the sequence must alternate
        # reset-then-request for every attempt ("reset, request, reset, request"), never
        # "request, reset" (the old, buggy order).
        # One candidate paging twice keeps both requests on the serial path this invariant
        # governs (a second candidate would be profiled concurrently, where pacing is
        # per-wave rather than per-request).
        $script:callLog = [System.Collections.Generic.List[string]]::new()
        $script:pgCall = 0
        Mock Invoke-GraphWithRetry -ModuleName SignInLogCollection {
            [void]$script:callLog.Add('request')
            $script:pgCall++
            if ($script:pgCall -eq 1) { @{ value = @(); '@odata.nextLink' = 'https://graph.microsoft.com/beta/next' } } else { @{ value = @() } }
        }
        Mock New-PaceStopwatch -ModuleName SignInLogCollection {
            [void]$script:callLog.Add('reset')
            [System.Diagnostics.Stopwatch]::StartNew()
        }
        Mock Write-Log  -ModuleName SignInLogCollection {}
        Mock Write-Host -ModuleName SignInLogCollection {}
        Get-SignInLogData -CandidateUpns @('a@x.com') -MaxPagesPerUser 3 | Out-Null
        @($script:callLog) | Should -Be @('reset', 'request', 'reset', 'request')
    }

    It 'Re-syncs the pacing clock from Invoke-GraphWithRetry''s LastAttemptStopwatch ref, not the pre-call timestamp (cubic finding)' {
        # Simulates Invoke-GraphWithRetry reporting (via the ref it writes to internally)
        # that its own last attempt already satisfies the pacing floor several times over
        # -- e.g. because it retried internally and the retry waits alone consumed more
        # than MinRequestIntervalMs. If Get-SignInLogData reads this back correctly, the
        # NEXT request needs zero additional sleep. If it instead trusted its own pre-call
        # "now" timestamp (the gap cubic caught), that timestamp is only microseconds old
        # in a mocked test, so it would still sleep close to the full interval.
        # Scoped to one candidate paging twice: both requests are on the serial path, and no
        # concurrent wave runs, so the only Start-Sleep that could fire is this path's own
        # per-request pacing (a second candidate would add the wave's aggregate pacing and
        # mask the assertion).
        $script:refCall = 0
        Mock Invoke-GraphWithRetry -ModuleName SignInLogCollection {
            param($Method, $Uri, $MinRetryDelaySeconds, $LastAttemptStopwatch)
            if ($LastAttemptStopwatch) {
                $LastAttemptStopwatch.Value = [PSCustomObject]@{ ElapsedMilliseconds = 5000 }
            }
            $script:refCall++
            if ($script:refCall -eq 1) { @{ value = @(); '@odata.nextLink' = 'https://graph.microsoft.com/beta/next' } } else { @{ value = @() } }
        }
        Mock Write-Log  -ModuleName SignInLogCollection {}
        Mock Write-Host -ModuleName SignInLogCollection {}
        Get-SignInLogData -CandidateUpns @('a@x.com') -MaxPagesPerUser 3 | Out-Null
        # Page 1 is never paced (first request of the whole run); page 2 needs zero
        # additional sleep too IF the sync worked, since the ref-reported "5000ms elapsed"
        # already exceeds the 2200ms default floor.
        Should -Invoke Start-Sleep -ModuleName SignInLogCollection -Times 0 -Exactly
    }

    It 'Issues candidates 2..N in waves of at most MaxConcurrency' {
        # 9 candidates: #1 is the serial probe, the remaining 8 go out concurrently. At
        # MaxConcurrency 4 that is exactly 2 waves. This is the whole point of the change --
        # a serial stage spent ~9.6s per candidate against a documented rate ceiling it was
        # nowhere near.
        $script:waveSizes = [System.Collections.Generic.List[int]]::new()
        Mock Invoke-GraphWithRetry -ModuleName SignInLogCollection { @{ value = @() } }
        Mock Invoke-SignInBatch -ModuleName SignInLogCollection {
            param($Items, $Token, $TimeoutSec)
            [void]$script:waveSizes.Add(@($Items).Count)
            @(@($Items) | ForEach-Object {
                @{ Upn = $_.Upn; Uri = $_.Uri; Page = $_.Page; Attempt = $_.Attempt
                   Success = $true; Rows = @(); NextLink = $null; StatusCode = 200; Error = $null }
            })
        }
        Mock Write-Log  -ModuleName SignInLogCollection {}
        Mock Write-Host -ModuleName SignInLogCollection {}
        $upns = 1..9 | ForEach-Object { "u$_@x.com" }
        $r = Get-SignInLogData -CandidateUpns $upns -MaxConcurrency 4
        @($script:waveSizes) | Should -Be @(4, 4)
        $r.QueriedCount | Should -Be 9
        $r.UserNiAssessment.Count | Should -Be 9
    }

    It 'MaxConcurrency 1 issues one request per wave (kill switch for the concurrency change)' {
        $script:waveSizes = [System.Collections.Generic.List[int]]::new()
        Mock Invoke-GraphWithRetry -ModuleName SignInLogCollection { @{ value = @() } }
        Mock Invoke-SignInBatch -ModuleName SignInLogCollection {
            param($Items, $Token, $TimeoutSec)
            [void]$script:waveSizes.Add(@($Items).Count)
            @(@($Items) | ForEach-Object {
                @{ Upn = $_.Upn; Uri = $_.Uri; Page = $_.Page; Attempt = $_.Attempt
                   Success = $true; Rows = @(); NextLink = $null; StatusCode = 200; Error = $null }
            })
        }
        Mock Write-Log  -ModuleName SignInLogCollection {}
        Mock Write-Host -ModuleName SignInLogCollection {}
        Get-SignInLogData -CandidateUpns @('a@x.com', 'b@x.com', 'c@x.com') -MaxConcurrency 1 | Out-Null
        @($script:waveSizes) | Should -Be @(1, 1)
    }

    It 'Paces each wave in aggregate so N concurrent requests still owe N intervals' {
        # The rate limit is on requests, not on concurrency: a wave of 4 must span at least
        # 4 x MinRequestIntervalMs before the next wave fires. Asserting the sleep argument
        # (not just that a sleep happened) is what distinguishes aggregate pacing from a
        # single per-wave gap, which would quietly run 4x over the documented rate.
        $script:sleeps = [System.Collections.Generic.List[int]]::new()
        Mock Start-Sleep -ModuleName SignInLogCollection { param($Milliseconds, $Seconds) if ($Milliseconds) { [void]$script:sleeps.Add([int]$Milliseconds) } }
        Mock Invoke-GraphWithRetry -ModuleName SignInLogCollection { @{ value = @() } }
        Mock Invoke-SignInBatch -ModuleName SignInLogCollection {
            param($Items, $Token, $TimeoutSec)
            @(@($Items) | ForEach-Object {
                @{ Upn = $_.Upn; Uri = $_.Uri; Page = $_.Page; Attempt = $_.Attempt
                   Success = $true; Rows = @(); NextLink = $null; StatusCode = 200; Error = $null }
            })
        }
        Mock Write-Log  -ModuleName SignInLogCollection {}
        Mock Write-Host -ModuleName SignInLogCollection {}
        # 5 candidates -> probe + one wave of 4. The mocked batch returns instantly, so the
        # wave owes very nearly its full 4 x 2200 = 8800 ms allowance.
        $upns = 1..5 | ForEach-Object { "u$_@x.com" }
        Get-SignInLogData -CandidateUpns $upns -MaxConcurrency 4 -MinRequestIntervalMs 2200 | Out-Null
        @($script:sleeps).Count | Should -BeGreaterThan 0
        $waveSleep = @($script:sleeps)[-1]
        $waveSleep | Should -BeGreaterThan 8000
        $waveSleep | Should -BeLessOrEqual 8800
    }

    It 'Retries a 429 on the concurrent path and keeps the candidate once it succeeds' {
        Mock Invoke-GraphWithRetry -ModuleName SignInLogCollection { @{ value = @() } }
        $script:batchCall = 0
        Mock Invoke-SignInBatch -ModuleName SignInLogCollection {
            param($Items, $Token, $TimeoutSec)
            $script:batchCall++
            $throttleThisWave = ($script:batchCall -eq 1)
            @(@($Items) | ForEach-Object {
                if ($throttleThisWave) {
                    @{ Upn = $_.Upn; Uri = $_.Uri; Page = $_.Page; Attempt = $_.Attempt
                       Success = $false; Rows = @(); NextLink = $null; StatusCode = 429; Error = 'HTTP 429 Too Many Requests' }
                } else {
                    @{ Upn = $_.Upn; Uri = $_.Uri; Page = $_.Page; Attempt = $_.Attempt
                       Success = $true; Rows = @(); NextLink = $null; StatusCode = 200; Error = $null }
                }
            })
        }
        Mock Write-Log  -ModuleName SignInLogCollection {}
        Mock Write-Host -ModuleName SignInLogCollection {}
        $r = Get-SignInLogData -CandidateUpns @('a@x.com', 'b@x.com')
        $r.UserNiAssessment.ContainsKey('b@x.com') | Should -BeTrue
        $r.QueriedCount | Should -Be 2
        Should -Invoke Invoke-SignInBatch -ModuleName SignInLogCollection -Times 2 -Exactly
    }

    It 'Gives up on a candidate after MaxRequestAttempts throttled attempts, without failing the run' {
        Mock Invoke-GraphWithRetry -ModuleName SignInLogCollection { @{ value = @() } }
        Mock Invoke-SignInBatch -ModuleName SignInLogCollection {
            param($Items, $Token, $TimeoutSec)
            @(@($Items) | ForEach-Object {
                @{ Upn = $_.Upn; Uri = $_.Uri; Page = $_.Page; Attempt = $_.Attempt
                   Success = $false; Rows = @(); NextLink = $null; StatusCode = 429; Error = 'HTTP 429 Too Many Requests' }
            })
        }
        Mock Write-Log  -ModuleName SignInLogCollection {}
        Mock Write-Host -ModuleName SignInLogCollection {}
        $r = Get-SignInLogData -CandidateUpns @('a@x.com', 'b@x.com') -MaxRequestAttempts 3
        Should -Invoke Invoke-SignInBatch -ModuleName SignInLogCollection -Times 3 -Exactly
        $r.SignInLogLoaded | Should -BeTrue
        $r.UserNiAssessment.ContainsKey('a@x.com') | Should -BeTrue
        $r.UserNiAssessment.ContainsKey('b@x.com') | Should -BeFalse
    }

    It 'Follows nextLink on the concurrent path up to MaxPagesPerUser and accumulates every page' {
        Mock Invoke-GraphWithRetry -ModuleName SignInLogCollection { @{ value = @() } }
        Mock Invoke-SignInBatch -ModuleName SignInLogCollection {
            param($Items, $Token, $TimeoutSec)
            @(@($Items) | ForEach-Object {
                $page = [int]$_.Page
                @{ Upn = $_.Upn; Uri = $_.Uri; Page = $page; Attempt = $_.Attempt; Success = $true
                   Rows = @([PSCustomObject]@{ appDisplayName = "App$page"; deviceDetail = $null; ipAddress = '1.1.1.1'; clientAppUsed = 'Browser' })
                   NextLink = 'https://graph.microsoft.com/beta/next'   # always offers another page
                   StatusCode = 200; Error = $null }
            })
        }
        Mock Write-Log  -ModuleName SignInLogCollection {}
        Mock Write-Host -ModuleName SignInLogCollection {}
        $r = Get-SignInLogData -CandidateUpns @('a@x.com', 'b@x.com') -MaxPagesPerUser 3
        # The cap stops the walk at 3 pages, and all 3 pages' rows land in one profile.
        Should -Invoke Invoke-SignInBatch -ModuleName SignInLogCollection -Times 3 -Exactly
        $r.UserNiProfile['b@x.com'].EventCount | Should -Be 3
        $r.UserNiProfile['b@x.com'].DistinctApps | Should -Be 3
    }

    It 'A partially-paged candidate whose later page fails is dropped rather than profiled from a truncated sample' {
        # Recording a profile built from page 1 alone would understate that account's event
        # count and could flip its verdict (the Automation signature keys on >=5 events and
        # <=2 distinct apps), so a mid-walk failure drops the candidate to hedged wording.
        Mock Invoke-GraphWithRetry -ModuleName SignInLogCollection { @{ value = @() } }
        Mock Invoke-SignInBatch -ModuleName SignInLogCollection {
            param($Items, $Token, $TimeoutSec)
            @(@($Items) | ForEach-Object {
                if ([int]$_.Page -eq 1) {
                    @{ Upn = $_.Upn; Uri = $_.Uri; Page = 1; Attempt = $_.Attempt; Success = $true
                       Rows = @([PSCustomObject]@{ appDisplayName = 'App1'; deviceDetail = $null; ipAddress = '1.1.1.1'; clientAppUsed = 'Browser' })
                       NextLink = 'https://graph.microsoft.com/beta/next'; StatusCode = 200; Error = $null }
                } else {
                    @{ Upn = $_.Upn; Uri = $_.Uri; Page = [int]$_.Page; Attempt = $_.Attempt
                       Success = $false; Rows = @(); NextLink = $null; StatusCode = 403; Error = 'HTTP 403 Forbidden' }
                }
            })
        }
        Mock Write-Log  -ModuleName SignInLogCollection {}
        Mock Write-Host -ModuleName SignInLogCollection {}
        $r = Get-SignInLogData -CandidateUpns @('a@x.com', 'b@x.com') -MaxPagesPerUser 3
        $r.SignInLogLoaded | Should -BeTrue
        $r.UserNiAssessment.ContainsKey('b@x.com') | Should -BeFalse
        $r.UserNiProfile.ContainsKey('b@x.com')    | Should -BeFalse
    }

    It 'A token failure leaves the remaining candidates unprofiled and loudly records it, without failing the run' {
        Mock Invoke-GraphWithRetry -ModuleName SignInLogCollection { @{ value = @() } }
        Mock Get-SignInGraphToken -ModuleName SignInLogCollection { throw 'token acquisition failed' }
        Mock Write-Log  -ModuleName SignInLogCollection {}
        Mock Write-Host -ModuleName SignInLogCollection {}
        $warn = [System.Collections.Generic.List[string]]::new()
        $r = Get-SignInLogData -CandidateUpns @('a@x.com', 'b@x.com', 'c@x.com') -SkippedWarnings $warn
        # The probe candidate is still profiled; the rest keep pre-existing hedged wording
        # and the shortfall reaches the end-of-run warning rollup rather than passing as a
        # confirmed-empty profile.
        $r.SignInLogLoaded | Should -BeTrue
        $r.QueriedCount    | Should -Be 1
        $r.UserNiAssessment.ContainsKey('a@x.com') | Should -BeTrue
        $r.UserNiAssessment.ContainsKey('b@x.com') | Should -BeFalse
        @($warn).Count | Should -Be 1
        $warn[0] | Should -Match 'concurrent profiling unavailable'
        Should -Invoke Invoke-SignInBatch -ModuleName SignInLogCollection -Times 0 -Exactly
    }

    It 'A repeated candidate UPN is queried once, so its event count cannot be inflated by merged pages' {
        # The concurrent path accumulates rows per UPN across pages, so two chains for one
        # account would merge their rows and double its EventCount -- the figure the
        # Automation verdict keys on (>=5 events) and the one quoted in the evidence
        # sentence. One row per response here, so a de-duplicated run must report exactly 1.
        Mock Invoke-GraphWithRetry -ModuleName SignInLogCollection { @{ value = @() } }
        Mock Write-Log  -ModuleName SignInLogCollection {}
        Mock Write-Host -ModuleName SignInLogCollection {}
        $r = Get-SignInLogData -CandidateUpns @('a@x.com', 'b@x.com', 'b@x.com', 'b@x.com')
        Should -Invoke Invoke-SignInBatch -ModuleName SignInLogCollection -Times 1 -Exactly
        $r.QueriedCount | Should -Be 2
        $r.UserNiProfile['b@x.com'].EventCount | Should -Be 1
    }

    It 'Reports request count, wave count and achieved request rate at INFO so a normal run is self-verifying' {
        # Two earlier attempts to speed this stage up shipped with no per-run evidence of
        # their effect; the only way to measure them afterwards was to bracket the stage
        # between adjacent log timestamps. This line closes that gap -- and it must be INFO,
        # because DEBUG is suppressed unless -VerboseLog, which is exactly the mode a large
        # tenant will not use.
        $script:logged = [System.Collections.Generic.List[string]]::new()
        Mock Write-Log -ModuleName SignInLogCollection {
            param($Message, $Level)
            if ($Level -ne 'DEBUG') { [void]$script:logged.Add("$Message") }
        }
        Mock Write-Host -ModuleName SignInLogCollection {}
        Mock Invoke-GraphWithRetry -ModuleName SignInLogCollection { @{ value = @() } }
        $upns = 1..9 | ForEach-Object { "u$_@x.com" }
        Get-SignInLogData -CandidateUpns $upns -MaxConcurrency 4 | Out-Null
        $summary = @($script:logged | Where-Object { $_ -match 'candidates profiled' })[-1]
        $summary | Should -Not -BeNullOrEmpty
        # 1 serial probe request + 8 concurrent across 2 waves of 4.
        $summary | Should -Match '9 request\(s\) in 2 concurrent wave\(s\) of up to 4'
        $summary | Should -Match '\d+(\.\d+)?s elapsed'
        $summary | Should -Match 'req/s'
    }

    It 'Rejects a non-positive MaxConcurrency / MaxRequestAttempts at the parameter boundary (guards an infinite loop)' {
        # cubic P1. At MaxConcurrency 0 or below, the batch-fill loop's
        # `$batch.Count -lt $MaxConcurrency` is false on its first iteration, so nothing is
        # ever dequeued while `while ($queue.Count -gt 0)` stays true -- and
        # Get-BatchPaceSleepMs returns 0 for an empty batch, so the stage spins at full CPU
        # forever rather than even sleeping between rounds.
        #
        # Asserted against parameter METADATA rather than by calling the function with 0.
        # That is deliberate: a behavioural test would pass only while the guard exists and
        # would HANG THE ENTIRE SUITE the moment someone removed it -- turning the exact
        # failure mode being guarded into an un-debuggable CI timeout. Metadata can never hang.
        $cmd = Get-Command Get-SignInLogData
        foreach ($p in @('MaxConcurrency', 'MaxRequestAttempts')) {
            $range = @($cmd.Parameters[$p].Attributes | Where-Object { $_ -is [System.Management.Automation.ValidateRangeAttribute] })
            $range.Count | Should -Be 1 -Because "$p must carry a ValidateRange so a non-positive value fails fast"
            $range[0].MinRange | Should -Be 1 -Because "$p below 1 is nonsense and must be rejected, not interpreted"
        }
    }

    It 'Only asks for a bearer token when there is more than one candidate' {
        Mock Invoke-GraphWithRetry -ModuleName SignInLogCollection { @{ value = @() } }
        Mock Write-Log  -ModuleName SignInLogCollection {}
        Mock Write-Host -ModuleName SignInLogCollection {}
        Get-SignInLogData -CandidateUpns @('a@x.com') | Out-Null
        Should -Invoke Get-SignInGraphToken -ModuleName SignInLogCollection -Times 0 -Exactly
        Should -Invoke Invoke-SignInBatch   -ModuleName SignInLogCollection -Times 0 -Exactly
    }

    It 'Reports live progress once per candidate and clears the bar when the run completes' {
        Mock Invoke-GraphWithRetry -ModuleName SignInLogCollection { @{ value = @() } }
        Mock Write-Log  -ModuleName SignInLogCollection {}
        Mock Write-Host -ModuleName SignInLogCollection {}
        Get-SignInLogData -CandidateUpns @('a@x.com', 'b@x.com') | Out-Null
        # 2 per-candidate progress updates + 1 final -Completed call
        Should -Invoke Write-Progress -ModuleName SignInLogCollection -Times 3 -Exactly
        Should -Invoke Write-Progress -ModuleName SignInLogCollection -ParameterFilter { $Completed -eq $true } -Times 1 -Exactly
    }

    It 'Does not report or clear progress when the FIRST candidate fails (whole collection soft-fails before any progress is shown)' {
        Mock Invoke-GraphWithRetry -ModuleName SignInLogCollection { throw 'Forbidden (403)' }
        Mock Write-Log  -ModuleName SignInLogCollection {}
        Mock Write-Host -ModuleName SignInLogCollection {}
        Get-SignInLogData -CandidateUpns @('a@x.com') | Out-Null
        Should -Invoke Write-Progress -ModuleName SignInLogCollection -Times 0 -Exactly
    }
}

Describe 'Invoke-SignInBatch' {
    # Every Get-SignInLogData test above mocks this function, so without this block the
    # code that actually ships -- HttpClient, JSON parsing, nextLink extraction, redaction
    # -- would have no coverage at all. These tests exercise the real implementation
    # against a local loopback socket, so they need no tenant and no network egress.

    It 'Returns an empty result for an empty item list without opening a connection' {
        @(Invoke-SignInBatch -Items @() -Token 'tok').Count | Should -Be 0
    }

    It 'Reports a transport failure as StatusCode 0 (which the caller treats as retryable) rather than throwing' {
        # Port 1 on loopback refuses immediately -- a deterministic transport failure.
        $res = @(Invoke-SignInBatch -Items @(@{ Upn = 'a@x.com'; Uri = 'http://127.0.0.1:1/x'; Page = 1; Attempt = 1 }) -Token 'tok' -TimeoutSec 10)
        $res.Count            | Should -Be 1
        $res[0].Success       | Should -BeFalse
        $res[0].StatusCode    | Should -Be 0
        $res[0].Error         | Should -Not -BeNullOrEmpty
        # The work item's identity must survive the failure so the caller can requeue it.
        $res[0].Upn           | Should -Be 'a@x.com'
        $res[0].Page          | Should -Be 1
        $res[0].Attempt       | Should -Be 1
    }

    It 'Issues the whole wave CONCURRENTLY, and parses rows and nextLink from each response' {
        # The server accepts every connection BEFORE writing any response. A serial
        # implementation cannot get past the first request (it would block waiting for a
        # response that only arrives after all four connections exist), so the observed
        # simultaneous-connection count is a direct, timing-free proof of concurrency.
        # A deadline keeps a serial regression a bounded failure instead of a hang.
        $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
        $listener.Start()
        try {
            $port = ([System.Net.IPEndPoint]$listener.LocalEndpoint).Port
            $server = Start-ThreadJob -ArgumentList $listener, 4 -ScriptBlock {
                param($l, $n)
                $clients = [System.Collections.Generic.List[object]]::new()
                $deadline = [datetime]::UtcNow.AddSeconds(20)
                while ($clients.Count -lt $n -and [datetime]::UtcNow -lt $deadline) {
                    if ($l.Pending()) { [void]$clients.Add($l.AcceptTcpClient()) } else { Start-Sleep -Milliseconds 20 }
                }
                $accepted = $clients.Count
                $body = '{"value":[{"appDisplayName":"App1","ipAddress":"1.1.1.1","clientAppUsed":"Browser"}],"@odata.nextLink":"http://127.0.0.1/next"}'
                foreach ($c in $clients) {
                    try {
                        $s = $c.GetStream()
                        $s.ReadTimeout = 5000
                        $buf = New-Object byte[] 8192
                        try { [void]$s.Read($buf, 0, $buf.Length) } catch { }
                        $resp = "HTTP/1.1 200 OK`r`nContent-Type: application/json`r`nContent-Length: $([System.Text.Encoding]::UTF8.GetByteCount($body))`r`nConnection: close`r`n`r`n$body"
                        $bytes = [System.Text.Encoding]::UTF8.GetBytes($resp)
                        $s.Write($bytes, 0, $bytes.Length); $s.Flush()
                    } catch { } finally { $c.Close() }
                }
                $accepted
            }
            $items = 1..4 | ForEach-Object { @{ Upn = "u$_@x.com"; Uri = "http://127.0.0.1:$port/signIns?u=$_"; Page = 1; Attempt = 1 } }
            $res = @(Invoke-SignInBatch -Items $items -Token 'tok' -TimeoutSec 30)
            $accepted = Receive-Job $server -Wait
            Remove-Job $server -Force

            $accepted | Should -Be 4 -Because 'all four requests must be in flight at once; a serial implementation would only ever open one'
            $res.Count | Should -Be 4
            @($res | Where-Object { $_.Success }).Count | Should -Be 4
            @($res | Where-Object { $_.StatusCode -eq 200 }).Count | Should -Be 4
            # Parsing: one row per response, and the nextLink surfaced for the pager.
            @($res | Where-Object { @($_.Rows).Count -eq 1 }).Count | Should -Be 4
            @($res | Where-Object { $_.NextLink -eq 'http://127.0.0.1/next' }).Count | Should -Be 4
            $res[0].Rows[0].appDisplayName | Should -Be 'App1'
            # Identity is carried through so the caller can attribute and requeue.
            @($res | ForEach-Object { $_.Upn } | Sort-Object) | Should -Be @('u1@x.com', 'u2@x.com', 'u3@x.com', 'u4@x.com')
        } finally {
            $listener.Stop()
        }
    }

    It 'Reports a non-success HTTP status without throwing, and redacts a bearer token from the error body' {
        $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
        $listener.Start()
        try {
            $port = ([System.Net.IPEndPoint]$listener.LocalEndpoint).Port
            $server = Start-ThreadJob -ArgumentList $listener -ScriptBlock {
                param($l)
                $deadline = [datetime]::UtcNow.AddSeconds(20)
                while (-not $l.Pending() -and [datetime]::UtcNow -lt $deadline) { Start-Sleep -Milliseconds 20 }
                if (-not $l.Pending()) { return }
                $c = $l.AcceptTcpClient()
                try {
                    $s = $c.GetStream()
                    $s.ReadTimeout = 5000
                    $buf = New-Object byte[] 8192
                    try { [void]$s.Read($buf, 0, $buf.Length) } catch { }
                    # An error body that echoes the caller's Authorization header -- exactly
                    # the shape that must never reach a log file.
                    $body = 'Request failed with Authorization: Bearer eyJ0eXAiOiJKV1QiLCJhbGciOiJSUzI1NiJ9.payloadpayload.signaturesig'
                    $resp = "HTTP/1.1 429 Too Many Requests`r`nContent-Type: text/plain`r`nContent-Length: $([System.Text.Encoding]::UTF8.GetByteCount($body))`r`nConnection: close`r`n`r`n$body"
                    $bytes = [System.Text.Encoding]::UTF8.GetBytes($resp)
                    $s.Write($bytes, 0, $bytes.Length); $s.Flush()
                } catch { } finally { $c.Close() }
            }
            $res = @(Invoke-SignInBatch -Items @(@{ Upn = 'a@x.com'; Uri = "http://127.0.0.1:$port/signIns"; Page = 1; Attempt = 2 }) -Token 'tok' -TimeoutSec 30)
            Receive-Job $server -Wait | Out-Null
            Remove-Job $server -Force

            $res[0].Success    | Should -BeFalse
            $res[0].StatusCode | Should -Be 429
            $res[0].Attempt    | Should -Be 2
            $res[0].Error      | Should -Match '429'
            $res[0].Error      | Should -Not -Match 'eyJ0eXAiOiJKV1Qi'
            $res[0].Error      | Should -Match 'REDACTED'
        } finally {
            $listener.Stop()
        }
    }
}
