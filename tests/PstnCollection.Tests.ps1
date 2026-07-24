# PstnCollection.Tests.ps1 - unit tests for the PSTN call-record collection module (PR5)
# Covers the two pure helpers (window computation, row aggregation) and Get-PstnData's
# paging + 403/failure contract (Invoke-GraphWithRetry mocked).

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\PstnCollection.psm1" -Force
}

Describe 'Get-PstnCallWindow' {
    It 'D90 returns a 90-day window (From is 90 days before To)' {
        $now = [datetime]::new(2026, 7, 6, 12, 0, 0, [System.DateTimeKind]::Utc)
        $w = Get-PstnCallWindow -ReportPeriod 'D90' -Now $now
        $w.Days | Should -Be 90
        # From should parse back to 90 days before To
        $from = [datetime]::Parse($w.From, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
        $to   = [datetime]::Parse($w.To,   [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
        ($to - $from).Days | Should -Be 90
    }

    It 'Caps windows longer than 90 days at 90 (API hard limit)' {
        $now = [datetime]::new(2026, 7, 6, 0, 0, 0, [System.DateTimeKind]::Utc)
        $w = Get-PstnCallWindow -ReportPeriod 'D180' -Now $now
        $w.Days | Should -Be 90
    }

    It 'Honors a shorter window (D30)' {
        $now = [datetime]::new(2026, 7, 6, 0, 0, 0, [System.DateTimeKind]::Utc)
        $w = Get-PstnCallWindow -ReportPeriod 'D30' -Now $now
        $w.Days | Should -Be 30
    }

    It 'Falls back to 90 days on a malformed ReportPeriod' {
        $now = [datetime]::new(2026, 7, 6, 0, 0, 0, [System.DateTimeKind]::Utc)
        (Get-PstnCallWindow -ReportPeriod 'garbage' -Now $now).Days | Should -Be 90
        (Get-PstnCallWindow -ReportPeriod 'D0'      -Now $now).Days | Should -Be 90
    }

    It 'Emits UTC ISO-8601 (Z-suffixed) timestamps' {
        $now = [datetime]::new(2026, 7, 6, 12, 0, 0, [System.DateTimeKind]::Utc)
        $w = Get-PstnCallWindow -ReportPeriod 'D90' -Now $now
        $w.To   | Should -Match 'Z$'
        $w.From | Should -Match 'Z$'
    }
}

Describe 'ConvertTo-PstnUserProfile' {
    It 'Aggregates domestic and international calls per user' {
        $rows = @(
            [PSCustomObject]@{ userPrincipalName = 'a@contoso.com'; destinationContext = 'domestic' }
            [PSCustomObject]@{ userPrincipalName = 'a@contoso.com'; destinationContext = 'domestic' }
            [PSCustomObject]@{ userPrincipalName = 'a@contoso.com'; destinationContext = 'international' }
            [PSCustomObject]@{ userPrincipalName = 'b@contoso.com'; destinationContext = 'domestic' }
        )
        $p = ConvertTo-PstnUserProfile -Rows $rows
        $p.Count | Should -Be 2
        $p['a@contoso.com'].Domestic      | Should -Be 2
        $p['a@contoso.com'].International  | Should -Be 1
        $p['a@contoso.com'].Total         | Should -Be 3
        $p['b@contoso.com'].Domestic      | Should -Be 1
        $p['b@contoso.com'].International  | Should -Be 0
    }

    It 'Merges UPN casing (case-insensitive) into one entry' {
        $rows = @(
            [PSCustomObject]@{ userPrincipalName = 'User@Contoso.com'; destinationContext = 'domestic' }
            [PSCustomObject]@{ userPrincipalName = 'user@contoso.com'; destinationContext = 'international' }
        )
        $p = ConvertTo-PstnUserProfile -Rows $rows
        $p.Count | Should -Be 1
        $p['user@contoso.com'].Total | Should -Be 2
    }

    It 'Skips bot rows with null/blank userPrincipalName (ucap_in/ucap_out)' {
        $rows = @(
            [PSCustomObject]@{ userPrincipalName = $null;             destinationContext = 'domestic' }
            [PSCustomObject]@{ userPrincipalName = '';                destinationContext = 'international' }
            [PSCustomObject]@{ userPrincipalName = 'real@contoso.com'; destinationContext = 'domestic' }
        )
        $p = ConvertTo-PstnUserProfile -Rows $rows
        $p.Count | Should -Be 1
        $p.ContainsKey('real@contoso.com') | Should -BeTrue
    }

    It 'Buckets an unrecognised destinationContext as Unknown but still counts it in Total' {
        $rows = @(
            [PSCustomObject]@{ userPrincipalName = 'a@contoso.com'; destinationContext = 'somethingelse' }
            [PSCustomObject]@{ userPrincipalName = 'a@contoso.com'; destinationContext = $null }
        )
        $p = ConvertTo-PstnUserProfile -Rows $rows
        $p['a@contoso.com'].Unknown      | Should -Be 2
        $p['a@contoso.com'].Domestic     | Should -Be 0
        $p['a@contoso.com'].International | Should -Be 0
        $p['a@contoso.com'].Total        | Should -Be 2
    }

    It 'Returns an empty hashtable for null or empty input' {
        (ConvertTo-PstnUserProfile -Rows $null).Count | Should -Be 0
        (ConvertTo-PstnUserProfile -Rows @()).Count   | Should -Be 0
    }

    It 'Counts conf_in/conf_out rows into a dedicated Conference counter while Total still includes them (run-review item H)' {
        $rows = @(
            [PSCustomObject]@{ userPrincipalName = 'a@x.com'; destinationContext = 'domestic'; callType = 'user_out' },
            [PSCustomObject]@{ userPrincipalName = 'a@x.com'; destinationContext = '';         callType = 'conf_in'  },
            [PSCustomObject]@{ userPrincipalName = 'a@x.com'; destinationContext = '';         callType = 'CONF_OUT' }
        )
        $p = ConvertTo-PstnUserProfile -Rows $rows
        $p['a@x.com'].Conference | Should -Be 2
        $p['a@x.com'].Total      | Should -Be 3
        $p['a@x.com'].Domestic   | Should -Be 1
    }

    It 'A profile with no conf rows carries Conference = 0 (never null)' {
        $rows = @([PSCustomObject]@{ userPrincipalName = 'b@x.com'; destinationContext = 'domestic'; callType = 'user_out' })
        (ConvertTo-PstnUserProfile -Rows $rows)['b@x.com'].Conference | Should -Be 0
    }
}

Describe 'Get-PstnData' {
    It 'Loads a single page and reports PstnDataLoaded=true' {
        Mock Invoke-GraphWithRetry -ModuleName PstnCollection {
            @{ value = @(
                [PSCustomObject]@{ userPrincipalName = 'a@contoso.com'; destinationContext = 'domestic' }
                [PSCustomObject]@{ userPrincipalName = 'a@contoso.com'; destinationContext = 'international' }
            ) }
        }
        Mock Write-Log  -ModuleName PstnCollection {}
        Mock Write-Host -ModuleName PstnCollection {}
        $r = Get-PstnData -ReportPeriod 'D90'
        $r.PstnDataLoaded | Should -BeTrue
        $r.RowCount       | Should -Be 2
        $r.UserPstnProfile['a@contoso.com'].International | Should -Be 1
    }

    It 'RC6 ord 38: PstnWindowDays reflects the REAL clamped window, not the raw ReportPeriod, on a D180 request' {
        $script:capturedUri = $null
        Mock Invoke-GraphWithRetry -ModuleName PstnCollection { param($Method, $Uri) $script:capturedUri = $Uri; @{ value = @() } }
        Mock Write-Log  -ModuleName PstnCollection {}
        Mock Write-Host -ModuleName PstnCollection {}
        $r = Get-PstnData -ReportPeriod 'D180'
        $r.PstnDataLoaded  | Should -BeTrue
        $r.PstnWindowDays  | Should -Be 90 -Because 'getPstnCalls hard-caps any request beyond 90 days'
        # CodeRabbit (pre-merge): also assert the ACTUAL Graph request span matches the
        # reported PstnWindowDays -- a regression could otherwise still query the raw D180
        # window while reporting a "90" day count.
        $script:capturedUri | Should -Match 'fromDateTime=.+,toDateTime=.+\)'
        $script:capturedUri -match 'fromDateTime=([^,]+),toDateTime=([^)]+)\)' | Out-Null
        $from = [datetime]::Parse($Matches[1], [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
        $to   = [datetime]::Parse($Matches[2], [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
        ($to - $from).Days | Should -Be 90
    }

    It 'RC6 ord 38: PstnWindowDays matches a D30 request (below the cap, byte-stable common case)' {
        $script:capturedUri = $null
        Mock Invoke-GraphWithRetry -ModuleName PstnCollection { param($Method, $Uri) $script:capturedUri = $Uri; @{ value = @() } }
        Mock Write-Log  -ModuleName PstnCollection {}
        Mock Write-Host -ModuleName PstnCollection {}
        $r = Get-PstnData -ReportPeriod 'D30'
        $r.PstnWindowDays | Should -Be 30
        $script:capturedUri | Should -Match 'fromDateTime=.+,toDateTime=.+\)'
        $script:capturedUri -match 'fromDateTime=([^,]+),toDateTime=([^)]+)\)' | Out-Null
        $from = [datetime]::Parse($Matches[1], [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
        $to   = [datetime]::Parse($Matches[2], [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
        ($to - $from).Days | Should -Be 30
    }

    It 'RC6 ord 38: PstnWindowDays stays a sane value on a download failure (never $null/absent)' {
        # Window computation happens before the network call, so a mid-download failure
        # still leaves PstnWindowDays populated -- consumers (106) never see a missing key.
        Mock Invoke-GraphWithRetry -ModuleName PstnCollection { throw 'simulated 403' }
        Mock Write-Log  -ModuleName PstnCollection {}
        Mock Write-Host -ModuleName PstnCollection {}
        $r = Get-PstnData -ReportPeriod 'D180'
        $r.PstnDataLoaded | Should -BeFalse
        $r.PstnWindowDays | Should -Be 90
    }

    It 'Follows @odata.nextLink across pages' {
        $script:pstnCall = 0
        Mock Invoke-GraphWithRetry -ModuleName PstnCollection {
            $script:pstnCall++
            if ($script:pstnCall -eq 1) {
                @{ value = @([PSCustomObject]@{ userPrincipalName = 'a@contoso.com'; destinationContext = 'domestic' })
                   '@odata.nextLink' = 'https://graph.microsoft.com/v1.0/next-page' }
            } else {
                @{ value = @([PSCustomObject]@{ userPrincipalName = 'b@contoso.com'; destinationContext = 'domestic' }) }
            }
        }
        Mock Write-Log  -ModuleName PstnCollection {}
        Mock Write-Host -ModuleName PstnCollection {}
        $r = Get-PstnData -ReportPeriod 'D90'
        $r.PstnDataLoaded | Should -BeTrue
        $r.PageCount      | Should -Be 2
        $r.RowCount       | Should -Be 2
        $r.UserPstnProfile.Count | Should -Be 2
    }

    It 'On a 403/permission failure returns PstnDataLoaded=false and an empty profile' {
        Mock Invoke-GraphWithRetry -ModuleName PstnCollection { throw 'Forbidden (403): CallRecords.Read.All not granted' }
        Mock Write-Log  -ModuleName PstnCollection {}
        Mock Write-Host -ModuleName PstnCollection {}
        $warns = [System.Collections.Generic.List[string]]::new()
        $r = Get-PstnData -ReportPeriod 'D90' -SkippedWarnings $warns
        $r.PstnDataLoaded          | Should -BeFalse
        $r.UserPstnProfile.Count   | Should -Be 0
        $warns.Count               | Should -BeGreaterThan 0
    }

    It 'A mid-stream paging failure soft-fails the whole collection (no partial profile leaks out)' {
        # Contract: partial data must never drive a rec. A failure on page 2..N behaves
        # exactly like a full failure -- PstnDataLoaded=false, EMPTY profile, warning
        # recorded -- so the 'PstnData' token is withheld and 106 is DependsOn-gated off
        # instead of under-counting a user's international calls from half a log.
        $script:pstnMidFail = 0
        Mock Invoke-GraphWithRetry -ModuleName PstnCollection {
            $script:pstnMidFail++
            if ($script:pstnMidFail -eq 1) {
                @{ value = @([PSCustomObject]@{ userPrincipalName = 'a@contoso.com'; destinationContext = 'domestic' })
                   '@odata.nextLink' = 'https://graph.microsoft.com/v1.0/next-page' }
            } else {
                throw 'Gateway Timeout (504) after retries'
            }
        }
        Mock Write-Log  -ModuleName PstnCollection {}
        Mock Write-Host -ModuleName PstnCollection {}
        $warns = [System.Collections.Generic.List[string]]::new()
        $r = Get-PstnData -ReportPeriod 'D90' -SkippedWarnings $warns
        $r.PstnDataLoaded        | Should -BeFalse
        $r.UserPstnProfile.Count | Should -Be 0   # page-1 rows must NOT survive as a partial profile
        $warns.Count             | Should -BeGreaterThan 0
    }

    Context 'PstnDataComplete (PR #84 deferred cubic finding -- paging truncation must not read as confirmed-zero)' {
        It 'A normal (non-truncated) single-page load reports PstnDataComplete=true' {
            Mock Invoke-GraphWithRetry -ModuleName PstnCollection {
                @{ value = @([PSCustomObject]@{ userPrincipalName = 'a@contoso.com'; destinationContext = 'domestic' }) }
            }
            Mock Write-Log  -ModuleName PstnCollection {}
            Mock Write-Host -ModuleName PstnCollection {}
            $r = Get-PstnData -ReportPeriod 'D90'
            $r.PstnDataLoaded   | Should -BeTrue
            $r.PstnDataComplete | Should -BeTrue
        }

        It 'A multi-page load that fully drains nextLink (no backstop trip) reports PstnDataComplete=true' {
            $script:pstnCompleteCall = 0
            Mock Invoke-GraphWithRetry -ModuleName PstnCollection {
                $script:pstnCompleteCall++
                if ($script:pstnCompleteCall -eq 1) {
                    @{ value = @([PSCustomObject]@{ userPrincipalName = 'a@contoso.com'; destinationContext = 'domestic' })
                       '@odata.nextLink' = 'https://graph.microsoft.com/v1.0/next-page' }
                } else {
                    @{ value = @([PSCustomObject]@{ userPrincipalName = 'b@contoso.com'; destinationContext = 'domestic' }) }
                }
            }
            Mock Write-Log  -ModuleName PstnCollection {}
            Mock Write-Host -ModuleName PstnCollection {}
            $r = Get-PstnData -ReportPeriod 'D90'
            $r.PstnDataLoaded   | Should -BeTrue
            $r.PstnDataComplete | Should -BeTrue
        }

        It 'Trips the MaxPages backstop with a nextLink still pending -> PstnDataLoaded=true, PstnDataComplete=false, and a skipped-data warning' {
            # Every page returns a nextLink, so the loop only stops because MaxPages was hit --
            # this is the "truncated, more pages pending" case the design principle targets:
            # the rows collected so far genuinely prove PRESENCE for any user in them, but a
            # user with zero rows here is NOT proven absent (their calls may be unread).
            Mock Invoke-GraphWithRetry -ModuleName PstnCollection {
                @{ value = @([PSCustomObject]@{ userPrincipalName = 'a@contoso.com'; destinationContext = 'domestic' })
                   '@odata.nextLink' = 'https://graph.microsoft.com/v1.0/next-page' }
            }
            Mock Write-Log  -ModuleName PstnCollection {}
            Mock Write-Host -ModuleName PstnCollection {}
            $warns = [System.Collections.Generic.List[string]]::new()
            $r = Get-PstnData -ReportPeriod 'D90' -SkippedWarnings $warns -MaxPages 2
            $r.ContainsKey('PstnDataComplete') | Should -BeTrue
            $r.PstnDataLoaded   | Should -BeTrue
            $r.PstnDataComplete | Should -Be $false
            $r.PageCount        | Should -Be 2
            $warns.Count        | Should -BeGreaterThan 0
            $warns -join ';'    | Should -Match 'partial'
        }

        It 'A soft-fail (download failure) leaves PstnDataComplete=true (PstnDataLoaded=false already gates everything)' {
            Mock Invoke-GraphWithRetry -ModuleName PstnCollection { throw 'Forbidden (403): CallRecords.Read.All not granted' }
            Mock Write-Log  -ModuleName PstnCollection {}
            Mock Write-Host -ModuleName PstnCollection {}
            $r = Get-PstnData -ReportPeriod 'D90'
            $r.PstnDataLoaded   | Should -BeFalse
            $r.PstnDataComplete | Should -BeTrue
        }
    }
}

# ============================================================
# T1 (PR8) -- Direct Routing call records folded into the PSTN evidence chain
# ============================================================
Describe 'ConvertTo-DirectRoutingCounts' {
    It 'Counts Direct Routing calls per user (no destinationContext -- count only)' {
        $rows = @(
            [PSCustomObject]@{ userPrincipalName = 'a@contoso.com'; callType = 'ByotIn';  successfulCall = $true }
            [PSCustomObject]@{ userPrincipalName = 'a@contoso.com'; callType = 'ByotOut'; successfulCall = $true }
            [PSCustomObject]@{ userPrincipalName = 'b@contoso.com'; callType = 'ByotIn';  successfulCall = $false }
        )
        $c = ConvertTo-DirectRoutingCounts -Rows $rows
        $c.Count           | Should -Be 2
        $c['a@contoso.com'] | Should -Be 2
        $c['b@contoso.com'] | Should -Be 1   # a failed call is still an attempt on the line (mirrors getPstnCalls counting every row)
    }

    It 'Merges UPN casing (case-insensitive) into one entry' {
        $rows = @(
            [PSCustomObject]@{ userPrincipalName = 'User@Contoso.com'; callType = 'ByotIn' }
            [PSCustomObject]@{ userPrincipalName = 'user@contoso.com'; callType = 'ByotOut' }
        )
        $c = ConvertTo-DirectRoutingCounts -Rows $rows
        $c.Count            | Should -Be 1
        $c['user@contoso.com'] | Should -Be 2
    }

    It 'Skips bot/system rows with null/blank userPrincipalName' {
        $rows = @(
            [PSCustomObject]@{ userPrincipalName = $null;              callType = 'ByotIn' }
            [PSCustomObject]@{ userPrincipalName = '';                 callType = 'ByotOut' }
            [PSCustomObject]@{ userPrincipalName = 'real@contoso.com'; callType = 'ByotIn' }
        )
        $c = ConvertTo-DirectRoutingCounts -Rows $rows
        $c.Count | Should -Be 1
        $c.ContainsKey('real@contoso.com') | Should -BeTrue
    }

    It 'Returns an empty hashtable for null or empty input' {
        (ConvertTo-DirectRoutingCounts -Rows $null).Count | Should -Be 0
        (ConvertTo-DirectRoutingCounts -Rows @()).Count   | Should -Be 0
    }
}

Describe 'Get-PstnData -- Direct Routing enrichment (T1)' {
    It 'Folds Direct Routing counts into the per-user profile and leaves the domestic/international classification untouched' {
        Mock Invoke-GraphWithRetry -ModuleName PstnCollection {
            param($Method, $Uri)
            if ($Uri -match 'getDirectRoutingCalls') {
                @{ value = @(
                    [PSCustomObject]@{ userPrincipalName = 'cp@contoso.com'; callType = 'ByotIn' }
                    [PSCustomObject]@{ userPrincipalName = 'cp@contoso.com'; callType = 'ByotOut' }
                ) }
            } else {
                @{ value = @(
                    [PSCustomObject]@{ userPrincipalName = 'cp@contoso.com'; destinationContext = 'domestic' }
                    [PSCustomObject]@{ userPrincipalName = 'cp@contoso.com'; destinationContext = 'international' }
                ) }
            }
        }
        Mock Write-Log  -ModuleName PstnCollection {}
        Mock Write-Host -ModuleName PstnCollection {}
        $r = Get-PstnData -ReportPeriod 'D90'
        $r.PstnDataLoaded        | Should -BeTrue
        $r.DirectRoutingLoaded   | Should -BeTrue
        $r.DirectRoutingRowCount | Should -Be 2
        $p = $r.UserPstnProfile['cp@contoso.com']
        # classification (getPstnCalls destinationContext) unchanged
        $p.Domestic      | Should -Be 1
        $p.International  | Should -Be 1
        $p.Total         | Should -Be 2
        # new DR count folded in
        $p.DirectRouting | Should -Be 2
    }

    It 'Creates a profile entry for a Direct-Routing-only user with zero getPstnCalls rows (the real DR-tenant shape)' {
        Mock Invoke-GraphWithRetry -ModuleName PstnCollection {
            param($Method, $Uri)
            if ($Uri -match 'getDirectRoutingCalls') {
                @{ value = @(
                    [PSCustomObject]@{ userPrincipalName = 'dr@contoso.com'; callType = 'ByotIn' }
                    [PSCustomObject]@{ userPrincipalName = 'dr@contoso.com'; callType = 'ByotOut' }
                    [PSCustomObject]@{ userPrincipalName = 'dr@contoso.com'; callType = 'ByotIn' }
                ) }
            } else {
                @{ value = @() }   # DR tenant: getPstnCalls returns zero rows for these users
            }
        }
        Mock Write-Log  -ModuleName PstnCollection {}
        Mock Write-Host -ModuleName PstnCollection {}
        $r = Get-PstnData -ReportPeriod 'D90'
        $r.PstnDataLoaded | Should -BeTrue
        $p = $r.UserPstnProfile['dr@contoso.com']
        $p               | Should -Not -BeNullOrEmpty
        $p.Total         | Should -Be 0   # no getPstnCalls activity
        $p.DirectRouting | Should -Be 3
        $p.Conference    | Should -Be 0   # DR rows are never conference rows -- key present, never null (run-review item H)
    }

    It 'Follows @odata.nextLink across pages for the Direct Routing fetch' {
        $script:drPageCall = 0
        Mock Invoke-GraphWithRetry -ModuleName PstnCollection {
            param($Method, $Uri)
            if ($Uri -match 'getDirectRoutingCalls') {
                $script:drPageCall++
                if ($script:drPageCall -eq 1) {
                    @{ value = @([PSCustomObject]@{ userPrincipalName = 'a@contoso.com'; callType = 'ByotIn' })
                       '@odata.nextLink' = 'https://graph.microsoft.com/v1.0/getDirectRoutingCalls?$skip=1000' }
                } else {
                    @{ value = @([PSCustomObject]@{ userPrincipalName = 'b@contoso.com'; callType = 'ByotIn' }) }
                }
            } else {
                @{ value = @() }
            }
        }
        Mock Write-Log  -ModuleName PstnCollection {}
        Mock Write-Host -ModuleName PstnCollection {}
        $r = Get-PstnData -ReportPeriod 'D90'
        $r.DirectRoutingRowCount | Should -Be 2
        $r.UserPstnProfile['a@contoso.com'].DirectRouting | Should -Be 1
        $r.UserPstnProfile['b@contoso.com'].DirectRouting | Should -Be 1
    }

    Context 'Soft-fail isolation between the two fetches' {
        It 'A Direct Routing fetch failure does NOT discard successfully collected getPstnCalls data (CP-only profile + WARN)' {
            Mock Invoke-GraphWithRetry -ModuleName PstnCollection {
                param($Method, $Uri)
                if ($Uri -match 'getDirectRoutingCalls') { throw 'Direct Routing 500 after retries' }
                @{ value = @([PSCustomObject]@{ userPrincipalName = 'cp@contoso.com'; destinationContext = 'domestic' }) }
            }
            Mock Write-Log  -ModuleName PstnCollection {}
            Mock Write-Host -ModuleName PstnCollection {}
            $warns = [System.Collections.Generic.List[string]]::new()
            $r = Get-PstnData -ReportPeriod 'D90' -SkippedWarnings $warns
            $r.PstnDataLoaded      | Should -BeTrue -Because 'getPstnCalls succeeded; a DR failure must not discard it'
            $r.DirectRoutingLoaded | Should -BeFalse
            $r.UserPstnProfile['cp@contoso.com'].Total | Should -Be 1   # getPstnCalls data intact
            ($warns -join ';')     | Should -Match 'Direct Routing'
        }

        It 'A getPstnCalls failure soft-fails the whole collection; Direct Routing is not surfaced (token withheld)' {
            Mock Invoke-GraphWithRetry -ModuleName PstnCollection {
                param($Method, $Uri)
                if ($Uri -match 'getDirectRoutingCalls') { @{ value = @([PSCustomObject]@{ userPrincipalName = 'dr@contoso.com'; callType = 'ByotIn' }) } }
                else { throw 'Forbidden (403): CallRecords.Read.All not granted' }
            }
            Mock Write-Log  -ModuleName PstnCollection {}
            Mock Write-Host -ModuleName PstnCollection {}
            $r = Get-PstnData -ReportPeriod 'D90'
            $r.PstnDataLoaded        | Should -BeFalse
            $r.UserPstnProfile.Count | Should -Be 0   # whole soft-fail; DR not merged into an unadvertised profile
            $r.DirectRoutingLoaded   | Should -BeFalse
        }
    }

    Context 'Direct Routing paging truncation sets its OWN completeness flag (Finding 2, cubic PR #108)' {
        # SPLIT: PstnDataComplete is CP-only (getPstnCalls); a truncated Direct Routing fetch
        # can never affect a calling-plan classification, so it sets the NEW
        # PstnDirectRoutingComplete flag and leaves PstnDataComplete=true. This keeps 106's
        # domestic/international downgrade and 105's authoritative shelfware path alive on
        # perfectly complete calling-plan data even when only the DR half was truncated.
        It 'Trips the MaxPages backstop on the Direct Routing fetch -> PstnDataComplete stays TRUE, PstnDirectRoutingComplete=false, warning recorded' {
            # getPstnCalls returns a single clean page; DR keeps returning nextLink so only
            # MaxPages stops it -- the DR-only truncation the split now isolates.
            Mock Invoke-GraphWithRetry -ModuleName PstnCollection {
                param($Method, $Uri)
                if ($Uri -match 'getDirectRoutingCalls') {
                    @{ value = @([PSCustomObject]@{ userPrincipalName = 'a@contoso.com'; callType = 'ByotIn' })
                       '@odata.nextLink' = 'https://graph.microsoft.com/v1.0/getDirectRoutingCalls?$skip=1000' }
                } else {
                    @{ value = @([PSCustomObject]@{ userPrincipalName = 'cp@contoso.com'; destinationContext = 'domestic' }) }
                }
            }
            Mock Write-Log  -ModuleName PstnCollection {}
            Mock Write-Host -ModuleName PstnCollection {}
            $warns = [System.Collections.Generic.List[string]]::new()
            $r = Get-PstnData -ReportPeriod 'D90' -SkippedWarnings $warns -MaxPages 2
            $r.PstnDataLoaded             | Should -BeTrue
            $r.PstnDataComplete           | Should -Be $true
            $r.PstnDirectRoutingComplete  | Should -Be $false
            ($warns -join ';')            | Should -Match 'Direct Routing'
        }

        It 'A clean single-page DR fetch leaves PstnDirectRoutingComplete=true' {
            Mock Invoke-GraphWithRetry -ModuleName PstnCollection {
                param($Method, $Uri)
                if ($Uri -match 'getDirectRoutingCalls') {
                    @{ value = @([PSCustomObject]@{ userPrincipalName = 'a@contoso.com'; callType = 'ByotIn' }) }
                } else {
                    @{ value = @([PSCustomObject]@{ userPrincipalName = 'cp@contoso.com'; destinationContext = 'domestic' }) }
                }
            }
            Mock Write-Log  -ModuleName PstnCollection {}
            Mock Write-Host -ModuleName PstnCollection {}
            $r = Get-PstnData -ReportPeriod 'D90'
            $r.PstnDataComplete          | Should -Be $true
            $r.PstnDirectRoutingComplete | Should -Be $true
        }

        It 'A getPstnCalls (CP) truncation sets PstnDataComplete=false but leaves PstnDirectRoutingComplete=true' {
            # Only the calling-plan fetch tumbles over the backstop; the DR fetch is clean.
            $cpPage = 0
            Mock Invoke-GraphWithRetry -ModuleName PstnCollection {
                param($Method, $Uri)
                if ($Uri -match 'getDirectRoutingCalls') {
                    @{ value = @([PSCustomObject]@{ userPrincipalName = 'a@contoso.com'; callType = 'ByotIn' }) }
                } else {
                    @{ value = @([PSCustomObject]@{ userPrincipalName = 'cp@contoso.com'; destinationContext = 'domestic' })
                       '@odata.nextLink' = 'https://graph.microsoft.com/v1.0/getPstnCalls?$skip=1000' }
                }
            }
            Mock Write-Log  -ModuleName PstnCollection {}
            Mock Write-Host -ModuleName PstnCollection {}
            $warns = [System.Collections.Generic.List[string]]::new()
            $r = Get-PstnData -ReportPeriod 'D90' -SkippedWarnings $warns -MaxPages 2
            $r.PstnDataComplete          | Should -Be $false
            $r.PstnDirectRoutingComplete | Should -Be $true
        }

        It 'The result contract initializes PstnDirectRoutingComplete=true (default, before any fetch)' {
            # An outright getPstnCalls failure short-circuits before DR ever runs; the flag
            # must still be present and default-true.
            Mock Invoke-GraphWithRetry -ModuleName PstnCollection { throw 'getPstnCalls 403' }
            Mock Write-Log  -ModuleName PstnCollection {}
            Mock Write-Host -ModuleName PstnCollection {}
            $r = Get-PstnData -ReportPeriod 'D90'
            $r.ContainsKey('PstnDirectRoutingComplete') | Should -BeTrue
            $r.PstnDirectRoutingComplete | Should -Be $true
        }
    }
}

Describe 'Get-PstnPagingStatus (pure)' {
    It 'Formats page 1 with zero rows so far (never over-claims the in-flight page)' {
        Get-PstnPagingStatus -Page 1 -RowsSoFar 0 -WindowDays 90 | Should -Be 'page 1 -- 0 row(s) so far (90-day window)'
    }
    It 'Reports the running page and accumulated rows from completed pages' {
        Get-PstnPagingStatus -Page 3 -RowsSoFar 754 -WindowDays 90 | Should -Be 'page 3 -- 754 row(s) so far (90-day window)'
    }
    It 'Reflects the real (clamped) window, not a hardcoded 90' {
        Get-PstnPagingStatus -Page 2 -RowsSoFar 40 -WindowDays 30 | Should -Be 'page 2 -- 40 row(s) so far (30-day window)'
    }
}

Describe 'Get-PstnData -- paging progress (Write-Progress)' {
    It 'Emits a live progress bar for the getPstnCalls fetch and clears it on completion' {
        Mock Invoke-GraphWithRetry -ModuleName PstnCollection { @{ value = @([PSCustomObject]@{ userPrincipalName = 'a@contoso.com'; destinationContext = 'domestic' }) } }
        Mock Write-Log      -ModuleName PstnCollection {}
        Mock Write-Host     -ModuleName PstnCollection {}
        Mock Write-Progress -ModuleName PstnCollection {}
        $null = Get-PstnData -ReportPeriod 'D90'
        # In-loop status update (not the -Completed call)
        Should -Invoke Write-Progress -ModuleName PstnCollection -ParameterFilter { $Activity -eq 'Downloading PSTN call records' -and -not $Completed }
        # Cleanup so the bar never lingers
        Should -Invoke Write-Progress -ModuleName PstnCollection -ParameterFilter { $Activity -eq 'Downloading PSTN call records' -and $Completed }
    }

    It 'Emits a live progress bar for the getDirectRoutingCalls fetch and clears it (the gap Bruno hit)' {
        Mock Invoke-GraphWithRetry -ModuleName PstnCollection {
            param($Method, $Uri)
            if ($Uri -match 'getDirectRoutingCalls') { @{ value = @([PSCustomObject]@{ userPrincipalName = 'dr@contoso.com'; callType = 'ByotIn' }) } }
            else { @{ value = @([PSCustomObject]@{ userPrincipalName = 'dr@contoso.com'; destinationContext = 'domestic' }) } }
        }
        Mock Write-Log      -ModuleName PstnCollection {}
        Mock Write-Host     -ModuleName PstnCollection {}
        Mock Write-Progress -ModuleName PstnCollection {}
        $null = Get-PstnData -ReportPeriod 'D90'
        Should -Invoke Write-Progress -ModuleName PstnCollection -ParameterFilter { $Activity -eq 'Downloading Direct Routing call records' -and -not $Completed }
        Should -Invoke Write-Progress -ModuleName PstnCollection -ParameterFilter { $Activity -eq 'Downloading Direct Routing call records' -and $Completed }
    }

    It 'Updates the status per page across a multi-page getPstnCalls fetch' {
        $script:progCall = 0
        Mock Invoke-GraphWithRetry -ModuleName PstnCollection {
            $script:progCall++
            if ($script:progCall -eq 1) {
                @{ value = @([PSCustomObject]@{ userPrincipalName = 'a@contoso.com'; destinationContext = 'domestic' })
                   '@odata.nextLink' = 'https://graph.microsoft.com/v1.0/next-page' }
            } else {
                @{ value = @([PSCustomObject]@{ userPrincipalName = 'b@contoso.com'; destinationContext = 'domestic' }) }
            }
        }
        Mock Write-Log      -ModuleName PstnCollection {}
        Mock Write-Host     -ModuleName PstnCollection {}
        Mock Write-Progress -ModuleName PstnCollection {}
        $null = Get-PstnData -ReportPeriod 'D90'
        # Scope to the CP activity so a future fixture where DR also pages can't satisfy these.
        Should -Invoke Write-Progress -ModuleName PstnCollection -ParameterFilter { $Activity -eq 'Downloading PSTN call records' -and $Status -match '^page 1 ' }
        Should -Invoke Write-Progress -ModuleName PstnCollection -ParameterFilter { $Activity -eq 'Downloading PSTN call records' -and $Status -match '^page 2 ' }
    }

    It 'Clears the getPstnCalls bar on the MaxPages backstop exit (bar never lingers on truncation)' {
        # nextLink never drains -> the backstop trips; the -Completed sits before the backstop
        # check, so the bar must still clear. Mirrors the existing PstnDataComplete backstop test.
        Mock Invoke-GraphWithRetry -ModuleName PstnCollection {
            @{ value = @([PSCustomObject]@{ userPrincipalName = 'a@contoso.com'; destinationContext = 'domestic' })
               '@odata.nextLink' = 'https://graph.microsoft.com/v1.0/next-page' }
        }
        Mock Write-Log      -ModuleName PstnCollection {}
        Mock Write-Host     -ModuleName PstnCollection {}
        Mock Write-Progress -ModuleName PstnCollection {}
        $warns = [System.Collections.Generic.List[string]]::new()
        $r = Get-PstnData -ReportPeriod 'D90' -SkippedWarnings $warns -MaxPages 2
        $r.PstnDataComplete | Should -BeFalse   # backstop tripped as before
        Should -Invoke Write-Progress -ModuleName PstnCollection -ParameterFilter { $Activity -eq 'Downloading PSTN call records' -and $Completed }
    }

    It 'Clears the Direct Routing bar even when the DR fetch throws (no lingering bar on error)' {
        Mock Invoke-GraphWithRetry -ModuleName PstnCollection {
            param($Method, $Uri)
            if ($Uri -match 'getDirectRoutingCalls') { throw 'getDirectRoutingCalls 500' }
            else { @{ value = @([PSCustomObject]@{ userPrincipalName = 'a@contoso.com'; destinationContext = 'domestic' }) } }
        }
        Mock Write-Log      -ModuleName PstnCollection {}
        Mock Write-Host     -ModuleName PstnCollection {}
        Mock Write-Progress -ModuleName PstnCollection {}
        $r = Get-PstnData -ReportPeriod 'D90'
        $r.DirectRoutingLoaded | Should -BeFalse   # soft-failed as before
        Should -Invoke Write-Progress -ModuleName PstnCollection -ParameterFilter { $Activity -eq 'Downloading Direct Routing call records' -and $Completed }
    }

    It 'Clears the getPstnCalls bar even when that fetch throws' {
        Mock Invoke-GraphWithRetry -ModuleName PstnCollection { throw 'getPstnCalls 403' }
        Mock Write-Log      -ModuleName PstnCollection {}
        Mock Write-Host     -ModuleName PstnCollection {}
        Mock Write-Progress -ModuleName PstnCollection {}
        $r = Get-PstnData -ReportPeriod 'D90'
        $r.PstnDataLoaded | Should -BeFalse
        Should -Invoke Write-Progress -ModuleName PstnCollection -ParameterFilter { $Activity -eq 'Downloading PSTN call records' -and $Completed }
    }
}
