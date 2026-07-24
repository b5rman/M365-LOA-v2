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

Describe 'Get-SignInLogData' {
    BeforeEach {
        # Pacing (Start-Sleep) and the live status bar (Write-Progress) are new in this
        # module -- mock both everywhere so existing tests don't regress to real
        # multi-second delays, and so the new pacing/progress tests below can assert
        # on call counts without console side effects.
        Mock Start-Sleep    -ModuleName SignInLogCollection {}
        Mock Write-Progress -ModuleName SignInLogCollection {}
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
        Should -Invoke Invoke-GraphWithRetry -ModuleName SignInLogCollection -Times 2 -Exactly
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
        $script:niCall = 0
        Mock Invoke-GraphWithRetry -ModuleName SignInLogCollection {
            $script:niCall++
            if ($script:niCall -eq 1) {
                @{ value = @([PSCustomObject]@{ appDisplayName = 'App1'; deviceDetail = $null; ipAddress = '1.1.1.1'; clientAppUsed = 'Browser' }) }
            } else {
                throw 'Gateway Timeout (504)'
            }
        }
        Mock Write-Log  -ModuleName SignInLogCollection {}
        Mock Write-Host -ModuleName SignInLogCollection {}
        $r = Get-SignInLogData -CandidateUpns @('a@x.com', 'b@x.com')
        $r.SignInLogLoaded                         | Should -BeTrue
        $r.UserNiAssessment.ContainsKey('a@x.com')  | Should -BeTrue
        $r.UserNiAssessment.ContainsKey('b@x.com')  | Should -BeFalse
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

    It 'Paces every request, not just between candidates -- never before the very first request, always before every request after it' {
        # Candidate A returns a nextLink for one extra page (2 requests); candidate B
        # has none (1 request). 3 total requests -> 2 pacing gaps: A-page1 to A-page2,
        # and A-page2 to B-page1. The very first request of the whole run is never paced.
        $script:reqCall = 0
        Mock Invoke-GraphWithRetry -ModuleName SignInLogCollection {
            $script:reqCall++
            if ($script:reqCall -eq 1) {
                @{ value = @([PSCustomObject]@{ appDisplayName = 'App1'; deviceDetail = $null; ipAddress = '1.1.1.1'; clientAppUsed = 'Browser' })
                   '@odata.nextLink' = 'https://graph.microsoft.com/beta/next' }
            } else {
                @{ value = @() }
            }
        }
        Mock Write-Log  -ModuleName SignInLogCollection {}
        Mock Write-Host -ModuleName SignInLogCollection {}
        Get-SignInLogData -CandidateUpns @('a@x.com', 'b@x.com') -MaxPagesPerUser 3 | Out-Null
        Should -Invoke Invoke-GraphWithRetry -ModuleName SignInLogCollection -Times 3 -Exactly
        Should -Invoke Start-Sleep -ModuleName SignInLogCollection -Times 2 -Exactly
    }

    It 'Marks the pacing clock before EVERY attempt, success or failure -- never skipped on a failed request' {
        # Candidate A succeeds, candidate B's first page throws (a transient failure --
        # e.g. a 503/504, or a 429 Invoke-GraphWithRetry's own internal retries eventually
        # give up on), candidate C succeeds. New-PaceStopwatch is the only place the
        # pacing clock is (re)started, so asserting its call count directly proves
        # whether the mark ran ahead of the failed attempt too, without depending on real
        # wall-clock timing (which a Start-Sleep-mocked test can't observe -- no real
        # time passes for either a buggy or a fixed code path, so a timing-based
        # assertion here would pass regardless of a regression).
        # Expected: 3 calls, one per request ATTEMPT (success or failure) -- the mark now
        # fires unconditionally BEFORE the call, so there is no failure path left that
        # could skip it. If a future change moved it back into a success-only branch, it
        # would be invoked only twice -- once per SUCCESSFUL attempt (A and C), silently
        # skipping B.
        $script:reqCall = 0
        Mock Invoke-GraphWithRetry -ModuleName SignInLogCollection {
            $script:reqCall++
            switch ($script:reqCall) {
                1 { @{ value = @() } }                            # candidate A: succeeds
                2 { throw 'Gateway Timeout (504)' }                # candidate B: fails
                default { @{ value = @() } }                       # candidate C: succeeds
            }
        }
        Mock New-PaceStopwatch -ModuleName SignInLogCollection { [System.Diagnostics.Stopwatch]::StartNew() }
        Mock Write-Log  -ModuleName SignInLogCollection {}
        Mock Write-Host -ModuleName SignInLogCollection {}
        $r = Get-SignInLogData -CandidateUpns @('a@x.com', 'b@x.com', 'c@x.com')
        Should -Invoke Invoke-GraphWithRetry -ModuleName SignInLogCollection -Times 3 -Exactly
        Should -Invoke New-PaceStopwatch     -ModuleName SignInLogCollection -Times 3 -Exactly
        # Sanity: the run still completes normally around the mid-run failure (matches
        # the existing "failure on a later candidate" contract).
        $r.SignInLogLoaded                         | Should -BeTrue
        $r.UserNiAssessment.ContainsKey('a@x.com')  | Should -BeTrue
        $r.UserNiAssessment.ContainsKey('b@x.com')  | Should -BeFalse
        $r.UserNiAssessment.ContainsKey('c@x.com')  | Should -BeTrue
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
        $script:callLog = [System.Collections.Generic.List[string]]::new()
        Mock Invoke-GraphWithRetry -ModuleName SignInLogCollection {
            [void]$script:callLog.Add('request')
            @{ value = @() }
        }
        Mock New-PaceStopwatch -ModuleName SignInLogCollection {
            [void]$script:callLog.Add('reset')
            [System.Diagnostics.Stopwatch]::StartNew()
        }
        Mock Write-Log  -ModuleName SignInLogCollection {}
        Mock Write-Host -ModuleName SignInLogCollection {}
        Get-SignInLogData -CandidateUpns @('a@x.com', 'b@x.com') | Out-Null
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
        Mock Invoke-GraphWithRetry -ModuleName SignInLogCollection {
            param($Method, $Uri, $MinRetryDelaySeconds, $LastAttemptStopwatch)
            if ($LastAttemptStopwatch) {
                $LastAttemptStopwatch.Value = [PSCustomObject]@{ ElapsedMilliseconds = 5000 }
            }
            @{ value = @() }
        }
        Mock Write-Log  -ModuleName SignInLogCollection {}
        Mock Write-Host -ModuleName SignInLogCollection {}
        Get-SignInLogData -CandidateUpns @('a@x.com', 'b@x.com') | Out-Null
        # Candidate A is never paced (first request of the whole run); candidate B would
        # need zero additional sleep too IF the sync worked, since the ref-reported
        # "5000ms elapsed" already exceeds the 2200ms default floor.
        Should -Invoke Start-Sleep -ModuleName SignInLogCollection -Times 0 -Exactly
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
