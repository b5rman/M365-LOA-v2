# GraphCollection.Tests.ps1 — Pester tests for Build-UPNLookup, Build-ReportLookups
using module ..\modules\Classes.psm1

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\GraphCollection.psm1" -Force
}

Describe 'Build-UPNLookup' {
    It 'Builds case-insensitive hashtable keyed by UPN' {
        $data = @(
            [PSCustomObject]@{ 'User Principal Name' = 'User@Contoso.com'; 'Send Count' = 5 }
            [PSCustomObject]@{ 'User Principal Name' = 'admin@contoso.com'; 'Send Count' = 10 }
        )
        $result = Build-UPNLookup -Data $data
        $result.Count | Should -Be 2
        $result['user@contoso.com'].'Send Count' | Should -Be 5
        $result['admin@contoso.com'].'Send Count' | Should -Be 10
    }

    It 'Lowercases UPN keys' {
        $data = @([PSCustomObject]@{ 'User Principal Name' = 'MixedCase@Contoso.COM'; Value = 1 })
        $result = Build-UPNLookup -Data $data
        $result.ContainsKey('mixedcase@contoso.com') | Should -BeTrue
    }

    It 'Returns empty hashtable for null data' {
        $result = Build-UPNLookup -Data $null
        $result.Count | Should -Be 0
    }

    It 'Returns empty hashtable for empty array' {
        $result = Build-UPNLookup -Data @()
        $result.Count | Should -Be 0
    }

    It 'Supports custom UPN column name' {
        $data = @([PSCustomObject]@{ 'Owner Principal Name' = 'user@contoso.com'; Storage = 100 })
        $result = Build-UPNLookup -Data $data -UPNColumn 'Owner Principal Name'
        $result['user@contoso.com'].Storage | Should -Be 100
    }

    It 'Warns and returns empty for missing UPN column' {
        $data = @([PSCustomObject]@{ 'Email' = 'user@contoso.com'; Value = 1 })
        $result = Build-UPNLookup -Data $data -UPNColumn 'User Principal Name' -WarningAction SilentlyContinue
        $result.Count | Should -Be 0
    }

    It 'Skips null rows' {
        $data = @(
            [PSCustomObject]@{ 'User Principal Name' = 'user@contoso.com'; V = 1 }
            $null
            [PSCustomObject]@{ 'User Principal Name' = 'admin@contoso.com'; V = 2 }
        )
        $result = Build-UPNLookup -Data $data
        $result.Count | Should -Be 2
    }

    It 'Prefers higher-activity row on duplicate UPNs' {
        $data = @(
            [PSCustomObject]@{ 'User Principal Name' = 'user@contoso.com'; 'Send Count' = 10; 'Receive Count' = 20 }
            [PSCustomObject]@{ 'User Principal Name' = 'user@contoso.com'; 'Send Count' = 1; 'Receive Count' = 2 }
        )
        $result = Build-UPNLookup -Data $data -WarningAction SilentlyContinue
        $result['user@contoso.com'].'Send Count' | Should -Be 10
    }

    It 'Keeps first row when activity scores are tied on duplicate UPNs' {
        $data = @(
            [PSCustomObject]@{ 'User Principal Name' = 'user@contoso.com'; V = 'first'; Count = 5 }
            [PSCustomObject]@{ 'User Principal Name' = 'user@contoso.com'; V = 'second'; Count = 5 }
        )
        $result = Build-UPNLookup -Data $data -WarningAction SilentlyContinue
        $result['user@contoso.com'].V | Should -Be 'first'
    }

    It 'Replaces low-activity row with high-activity row regardless of order' {
        $data = @(
            [PSCustomObject]@{ 'User Principal Name' = 'user@contoso.com'; 'Send Count' = 0; 'Receive Count' = 0 }
            [PSCustomObject]@{ 'User Principal Name' = 'user@contoso.com'; 'Send Count' = 50; 'Receive Count' = 100 }
        )
        $result = Build-UPNLookup -Data $data -WarningAction SilentlyContinue
        $result['user@contoso.com'].'Send Count' | Should -Be 50
    }

    # -- Batch 3: -UseScoredTiebreak switch for non-activity reports (activeUserDetail, m365AppDetail) --
    It 'With -UseScoredTiebreak:$false, keeps the FIRST row even though the second row would score higher (unrelated numeric flags must not decide the winner)' {
        $data = @(
            [PSCustomObject]@{ 'User Principal Name' = 'user@contoso.com'; 'Display Name' = 'first';  'Has Exchange License' = 0; 'Has OneDrive License' = 0; 'Has Teams License' = 0 }
            [PSCustomObject]@{ 'User Principal Name' = 'user@contoso.com'; 'Display Name' = 'second'; 'Has Exchange License' = 1; 'Has OneDrive License' = 1; 'Has Teams License' = 1 }
        )
        $result = Build-UPNLookup -Data $data -UseScoredTiebreak:$false -WarningAction SilentlyContinue
        $result['user@contoso.com'].'Display Name' | Should -Be 'first'
    }

    It 'Default ($UseScoredTiebreak=$true) still picks the higher-scored row on the SAME fixture (documents the behavior difference is parameter-driven, not a Get-RowActivityScore change)' {
        $data = @(
            [PSCustomObject]@{ 'User Principal Name' = 'user@contoso.com'; 'Display Name' = 'first';  'Has Exchange License' = 0; 'Has OneDrive License' = 0; 'Has Teams License' = 0 }
            [PSCustomObject]@{ 'User Principal Name' = 'user@contoso.com'; 'Display Name' = 'second'; 'Has Exchange License' = 1; 'Has OneDrive License' = 1; 'Has Teams License' = 1 }
        )
        $result = Build-UPNLookup -Data $data -WarningAction SilentlyContinue
        $result['user@contoso.com'].'Display Name' | Should -Be 'second'
    }
}

Describe 'Build-ReportLookups' {
    It 'Creates all expected lookup keys' {
        $reports = @{
            activeUserDetail   = @([PSCustomObject]@{ 'User Principal Name' = 'u@c.com' })
            m365AppDetail      = @([PSCustomObject]@{ 'User Principal Name' = 'u@c.com' })
            emailActivity      = @([PSCustomObject]@{ 'User Principal Name' = 'u@c.com' })
            teamsActivity      = @([PSCustomObject]@{ 'User Principal Name' = 'u@c.com' })
            oneDriveActivity   = @([PSCustomObject]@{ 'User Principal Name' = 'u@c.com' })
            sharePointActivity = @([PSCustomObject]@{ 'User Principal Name' = 'u@c.com' })
            mailboxUsage       = @([PSCustomObject]@{ 'User Principal Name' = 'u@c.com' })
            emailAppUsage      = @([PSCustomObject]@{ 'User Principal Name' = 'u@c.com' })
            oneDriveUsage      = @([PSCustomObject]@{ 'Owner Principal Name' = 'u@c.com' })
            teamsDeviceUsage   = @([PSCustomObject]@{ 'User Principal Name' = 'u@c.com' })
            copilotUsage       = @([PSCustomObject]@{ 'User Principal Name' = 'u@c.com' })
        }
        $lookups = Build-ReportLookups -Reports $reports
        $lookups.Keys | Should -Contain 'ActiveUser'
        $lookups.Keys | Should -Contain 'Email'
        $lookups.Keys | Should -Contain 'Teams'
        $lookups.Keys | Should -Contain 'OneDrive'
        $lookups.Keys | Should -Contain 'SharePoint'
        $lookups.Keys | Should -Contain 'Mailbox'
        $lookups.Keys | Should -Contain 'EmailApp'
        $lookups.Keys | Should -Contain 'ODUsage'
        $lookups.Keys | Should -Contain 'TeamsDevice'
        $lookups.Keys | Should -Contain 'CopilotUsage'
    }

    It 'Handles null report entries gracefully' {
        $reports = @{
            activeUserDetail = $null; m365AppDetail = $null; emailActivity = $null
            teamsActivity = $null; oneDriveActivity = $null; sharePointActivity = $null
            mailboxUsage = $null; emailAppUsage = $null; oneDriveUsage = $null
            teamsDeviceUsage = $null; copilotUsage = $null
        }
        $lookups = Build-ReportLookups -Reports $reports
        $lookups.ActiveUser.Count | Should -Be 0
    }

    It 'ActiveUser lookup keeps the FIRST row on a duplicate UPN (activeUserDetail is a non-activity report, Batch 3)' {
        $reports = @{
            activeUserDetail = @(
                [PSCustomObject]@{ 'User Principal Name' = 'dup@c.com'; 'Display Name' = 'first';  'Has Exchange License' = 0 }
                [PSCustomObject]@{ 'User Principal Name' = 'dup@c.com'; 'Display Name' = 'second'; 'Has Exchange License' = 1 }
            )
            m365AppDetail = $null; emailActivity = $null; teamsActivity = $null
            oneDriveActivity = $null; sharePointActivity = $null; mailboxUsage = $null
            emailAppUsage = $null; oneDriveUsage = $null; teamsDeviceUsage = $null
            copilotUsage = $null
        }
        $lookups = Build-ReportLookups -Reports $reports -WarningAction SilentlyContinue
        $lookups.ActiveUser['dup@c.com'].'Display Name' | Should -Be 'first'
    }

    It 'Tolerates the ReportLoadStatus key in the Reports hashtable (T1 contract)' {
        # Get-GraphReports now returns a ReportLoadStatus hashtable alongside the
        # report arrays -- Build-ReportLookups must not trip over the non-array value.
        $reports = @{
            activeUserDetail   = @([PSCustomObject]@{ 'User Principal Name' = 'u@c.com' })
            m365AppDetail = $null; emailActivity = $null; teamsActivity = $null
            oneDriveActivity = $null; sharePointActivity = $null; mailboxUsage = $null
            emailAppUsage = $null; oneDriveUsage = $null; teamsDeviceUsage = $null
            copilotUsage = $null
            ReportLoadStatus   = @{ activeUserDetail = $true; emailActivity = $false }
        }
        $lookups = Build-ReportLookups -Reports $reports
        $lookups.ActiveUser.Count | Should -Be 1
        $lookups.Email.Count | Should -Be 0
    }
}

Describe 'Hide-GraphSecret (log redaction, Sprint 4 T5)' {
    It 'Redacts a bearer token from an error message' {
        InModuleScope GraphCollection {
            $msg = 'Request failed: Authorization: Bearer abcdefghijklmnopqrstuvwxyz0123456789ABCD expired'
            $out = Hide-GraphSecret $msg
            $out | Should -Not -BeLike '*abcdefghijklmnopqrstuvwxyz*'
            $out | Should -BeLike '*Bearer [[]REDACTED]*'
        }
    }
    It 'Redacts a raw JWT' {
        InModuleScope GraphCollection {
            $jwt = 'eyJhbGciOiJSUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.SflKxwRJSMeKKF2QT4'
            $out = Hide-GraphSecret "Token $jwt rejected"
            $out | Should -Not -BeLike "*$jwt*"
            $out | Should -BeLike '*[[]REDACTED-JWT]*'
        }
    }
    It 'Leaves an ordinary error message unchanged' {
        InModuleScope GraphCollection {
            Hide-GraphSecret 'The remote server returned 503' | Should -Be 'The remote server returned 503'
        }
    }
}

Describe 'Get-GraphReports parallel download token' {
    # Every usage report answers 302 with a preauthenticated download URL on another host, and the
    # Graph SDK's redirect handler drops the Authorization header when the origin changes, so the
    # request the SDK hands back on a report response carries no token. The Invoke-MgGraphRequest
    # mock gives every call that shape: a report URI comes back as the redirected request with no
    # Authorization header, any other URI as the request the SDK signed.
    BeforeAll {
        $script:testToken = 'test-token-0001'
        $script:orgTokenUri = 'https://graph.microsoft.com/v1.0/organization?$select=id'
        $script:reportNames = @(
            'getOffice365ActiveUserDetail', 'getM365AppUserDetail', 'getEmailActivityUserDetail',
            'getTeamsUserActivityUserDetail', 'getOneDriveActivityUserDetail', 'getSharePointActivityUserDetail',
            'getMailboxUsageDetail', 'getEmailAppUsageUserDetail', 'getOneDriveUsageAccountDetail',
            'getTeamsDeviceUsageUserDetail', 'getOffice365ActivationsUserDetail')
        $script:reportVars = @(
            'activeUserDetail', 'm365AppDetail', 'emailActivity', 'teamsActivity', 'oneDriveActivity',
            'sharePointActivity', 'mailboxUsage', 'emailAppUsage', 'oneDriveUsage', 'teamsDeviceUsage', 'activations')
        # A display name outside ASCII, built from code points so this file stays ASCII.
        $script:accentedName = 'Ana' + [char]0x00EF + 's Caf' + [char]0x00E9
    }

    BeforeEach {
        $script:tokenMode = 'sdk'   # sdk = the SDK's real shapes; throws; noHeader = a 200 with no Authorization
        $script:responseCalls = [System.Collections.Generic.List[string]]::new()
        $script:logLines = [System.Collections.Generic.List[string]]::new()
        $script:hostLines = [System.Collections.Generic.List[string]]::new()
        Mock Invoke-MgGraphRequest -ModuleName GraphCollection {
            if ("$OutputType" -ne 'HttpResponseMessage') { throw "unexpected Invoke-MgGraphRequest call: $Uri" }
            $script:responseCalls.Add([string]$Uri)
            if ($script:tokenMode -eq 'throws') {
                throw 'Forbidden: the request had Authorization: Bearer eyJ0eXAiOiJKV1QiLCJhbGciOiJSUzI1NiJ9.payloadpayload.signaturesig'
            }
            $resp = [System.Net.Http.HttpResponseMessage]::new([System.Net.HttpStatusCode]::OK)
            if ([string]$Uri -match '/reports/') {
                $resp.RequestMessage = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::Get, 'https://reports.office.com/data/download/test')
            } else {
                $req = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::Get, [string]$Uri)
                if ($script:tokenMode -ne 'noHeader') {
                    $req.Headers.Authorization = [System.Net.Http.Headers.AuthenticationHeaderValue]::new('Bearer', $script:testToken)
                }
                $resp.RequestMessage = $req
            }
            $resp
        }
        # The sequential tests below are about the token. Their reports hold a name column only, which the column check of register
        # item 68 would rightly drop, so those tests replace the check ($script:skipColumnCheck); the pool test runs the real one.
        $script:skipColumnCheck = { Mock Set-LoaReportReadability -ModuleName GraphCollection { @{} } }
        Mock Download-GraphReport -ModuleName GraphCollection { @([pscustomobject]@{ 'User Principal Name' = 'seq@contoso.com' }) }
        Mock Download-GraphReportNoPeriod -ModuleName GraphCollection { @([pscustomobject]@{ 'User Principal Name' = 'seq@contoso.com' }) }
        Mock Invoke-GraphWithRetry -ModuleName GraphCollection { throw 'the Copilot reports are not under test' }
        Mock Write-Log -ModuleName GraphCollection { $script:logLines.Add("$Level|$Message") }
        Mock Write-Host -ModuleName GraphCollection { $script:hostLines.Add([string]$Object) }
    }

    It 'downloads all 11 reports, the first included, through the parallel pool with the token of the signed request (<Name>)' -ForEach @(
        @{ Name = 'every column the audit relies on'; Without = '' }
        @{ Name = 'no Send Count column'; Without = 'Send Count' }
    ) {
        # The real runspace pool runs against a loopback socket that records each request line and
        # Authorization header and answers with a UTF-8 CSV that starts with a byte order mark.
        # One CSV answers all eleven requests, so it holds every column the column rules name for any report (register item 68):
        # the real column check then judges rows the pool parsed, and drops the one report whose required column is left out.
        $ruleColumns = @(foreach ($rule in (Get-LoaReportColumnRule).Values) { @($rule.Key) + @($rule.Required) + @($rule.Watch) }) | Select-Object -Unique
        $columns = @('Report Refresh Date', 'User Principal Name', 'Display Name') + @($ruleColumns | Where-Object { $_ -notin @('User Principal Name', $Without) })
        $values = @('2026-10-30', 'user1@contoso.com', $script:accentedName) + @(4..$columns.Count | ForEach-Object { '7' })
        $columns.Count | Should -BeGreaterThan 60
        $csv = (($columns | ForEach-Object { '"' + $_ + '"' }) -join ',') + "`r`n" + ($values -join ',') + "`r`n"
        $utf8 = [System.Text.UTF8Encoding]::new($true)
        $body = [Convert]::ToBase64String([byte[]]($utf8.GetPreamble() + $utf8.GetBytes($csv)))
        $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
        $listener.Start()
        $original = InModuleScope GraphCollection { $script:GraphReportsBaseUri }
        try {
            $port = ([System.Net.IPEndPoint]$listener.LocalEndpoint).Port
            $server = Start-ThreadJob -ArgumentList $listener, 11, $body -ScriptBlock {
                param($l, $n, $b64)
                $bytes = [Convert]::FromBase64String($b64)
                $seen = [System.Collections.Generic.List[string]]::new()
                $deadline = [datetime]::UtcNow.AddSeconds(30)
                while ($seen.Count -lt $n -and [datetime]::UtcNow -lt $deadline) {
                    # The test stops the listener once Get-GraphReports returns; Pending() then throws.
                    try { $pending = $l.Pending() } catch { break }
                    if (-not $pending) { Start-Sleep -Milliseconds 20; continue }
                    $c = $l.AcceptTcpClient()
                    try {
                        $s = $c.GetStream()
                        $s.ReadTimeout = 5000
                        $buf = New-Object byte[] 8192
                        $req = ''
                        while ($req -notmatch "`r`n`r`n") {
                            $k = $s.Read($buf, 0, $buf.Length)
                            if ($k -le 0) { break }
                            $req += [System.Text.Encoding]::ASCII.GetString($buf, 0, $k)
                        }
                        $lines = $req -split "`r`n"
                        $seen.Add("$($lines[0])|$(@($lines | Where-Object { $_ -like 'Authorization:*' }) -join ';')")
                        $head = [System.Text.Encoding]::ASCII.GetBytes("HTTP/1.1 200 OK`r`nContent-Type: application/octet-stream`r`nContent-Length: $($bytes.Length)`r`nConnection: close`r`n`r`n")
                        $s.Write($head, 0, $head.Length)
                        $s.Write($bytes, 0, $bytes.Length)
                        $s.Flush()
                    } catch { } finally { $c.Close() }
                }
                $seen.ToArray()
            }
            InModuleScope GraphCollection -Parameters @{ BaseUri = "http://127.0.0.1:$port/v1.0/reports" } { param($BaseUri) $script:GraphReportsBaseUri = $BaseUri }
            $result = Get-GraphReports -ReportPeriod 'D90' -MaxParallel 4 -SkippedWarnings ([System.Collections.Generic.List[string]]::new())
        } finally {
            InModuleScope GraphCollection -Parameters @{ BaseUri = $original } { param($BaseUri) $script:GraphReportsBaseUri = $BaseUri }
            $listener.Stop()
        }
        $requests = @(Receive-Job $server -Wait)
        Remove-Job $server -Force

        Should -Invoke Download-GraphReport -ModuleName GraphCollection -Times 0 -Exactly
        Should -Invoke Download-GraphReportNoPeriod -ModuleName GraphCollection -Times 0 -Exactly
        @($script:hostLines | Where-Object { $_ -like '*Falling back*' }) | Should -BeNullOrEmpty
        $requests.Count | Should -Be 11 -Because 'every report goes through the pool, the first one included'
        @($requests | Where-Object { $_ -notlike "*|Authorization: Bearer $script:testToken" }) | Should -BeNullOrEmpty -Because 'each runspace sends the token read off the signed organization request'
        foreach ($name in $script:reportNames) {
            @($requests | Where-Object { $_ -like "GET /v1.0/reports/$name*" }).Count | Should -Be 1 -Because "$name is requested once"
        }
        $requests | Should -Contain "GET /v1.0/reports/getOffice365ActiveUserDetail(period='D90') HTTP/1.1|Authorization: Bearer $script:testToken"
        $requests | Should -Contain "GET /v1.0/reports/getOffice365ActivationsUserDetail HTTP/1.1|Authorization: Bearer $script:testToken"
        # The reports that hold every required column count as downloaded; the one without Send Count is dropped by the real check.
        $dropped = @(if ($Without) { 'emailActivity' })
        foreach ($var in $script:reportVars) {
            if ($var -in $dropped) { $result.ReportLoadStatus[$var] | Should -BeFalse -Because "$var lacks '$Without'" }
            else { $result.ReportLoadStatus[$var] | Should -BeTrue -Because "$var downloaded" }
        }
        @($result.UnreadableReports.Keys) -join '|' | Should -BeExactly ($dropped -join '|')
        if ($Without) { @($result.UnreadableReports['emailActivity']) | Should -Be @($Without); @($result.emailActivity).Count | Should -Be 0 }
        # The pool parses the same rows the sequential path reads from its file: the byte order mark
        # is gone from the first header and a name outside ASCII arrives intact.
        $result.activeUserDetail[0].'Report Refresh Date' | Should -BeExactly '2026-10-30'
        $result.activeUserDetail[0].'Display Name' | Should -BeExactly $script:accentedName
        $result.teamsActivity[0].'Call Count' | Should -BeExactly '7'
    }

    It 'reads the token off a call Graph answers with 200 itself, never off a usage report that redirects' {
        # noHeader keeps this test off the pool: no token, so the sequential path runs on the mocks.
        . $script:skipColumnCheck
        $script:tokenMode = 'noHeader'
        $null = Get-GraphReports -ReportPeriod 'D90' -SkippedWarnings ([System.Collections.Generic.List[string]]::new())
        $script:responseCalls | Should -Be @($script:orgTokenUri)
    }

    It 'says why it falls back to sequential downloads when <Name>' -ForEach @(
        # [[] is a literal bracket under -like: the logged message carries the token redacted.
        @{ Name = 'the token call fails'; Mode = 'throws'; Warn = 'WARN|Could not read the Graph bearer token for the parallel report downloads: Forbidden: the request had Authorization: Bearer [[]REDACTED]' }
        @{ Name = 'the signed request carries no Authorization header'; Mode = 'noHeader'; Warn = 'WARN|No Graph bearer token for the parallel report downloads: the signed request carried no Authorization header' }
    ) {
        . $script:skipColumnCheck
        $script:tokenMode = $Mode
        $result = Get-GraphReports -ReportPeriod 'D90' -SkippedWarnings ([System.Collections.Generic.List[string]]::new())

        @($script:logLines | Where-Object { $_ -like $Warn }).Count | Should -Be 1
        @($script:logLines | Where-Object { $_ -like 'WARN|Falling back to sequential report downloads: no Graph token*' }).Count | Should -Be 1
        @($script:hostLines | Where-Object { $_ -like '*Falling back to sequential downloads: no Graph token*' }).Count | Should -Be 1
        @($script:logLines | Where-Object { $_ -match 'eyJ0eXAiOiJKV1Qi' }) | Should -BeNullOrEmpty -Because 'a token in the error message is redacted before it is logged'
        Should -Invoke Download-GraphReport -ModuleName GraphCollection -Times 10 -Exactly
        Should -Invoke Download-GraphReportNoPeriod -ModuleName GraphCollection -Times 1 -Exactly
        foreach ($var in $script:reportVars) { $result.ReportLoadStatus[$var] | Should -BeTrue -Because "$var downloaded sequentially" }
    }
}

Describe 'Get-CopilotAdoptionTrend' {
    # 2026-07-13 400-fix: the v1.0 copilot endpoints serve CSV ONLY -- requesting
    # $format=application/json is rejected with 400 "JSON format is not supported"
    # (probe-verified against a live tenant; Learn's JSON example is ahead of the
    # service). The function now mirrors getMicrosoft365CopilotUsageUserDetail's
    # download-to-file + JSON-vs-CSV sniff, so mocks write fixture text to the
    # -OutputFilePath the function passes.

    BeforeEach {
        # Real header row captured from a live tenant download (2026-07-13).
        $script:trendCsvHeader = 'Report Refresh Date,Report Date,Microsoft Teams Enabled Users,Microsoft Teams Active Users,Word Enabled Users,Word Active Users,PowerPoint Enabled Users,PowerPoint Active Users,Outlook Enabled Users,Outlook Active Users,Excel Enabled Users,Excel Active Users,OneNote Enabled Users,OneNote Active Users,Loop Enabled Users,Loop Active Users,Any App Enabled Users,Any App Active Users,Copilot Chat Enabled Users,Copilot Chat Active Users,Report Period'
    }

    It 'Parses the CSV the v1.0 endpoint actually serves, mapping headers to the TrendRows columns' {
        # Rows arrive NEWEST-FIRST from the service (live-verified) -- ascending sort expected.
        $csv = $script:trendCsvHeader + "`n" +
               "2026-07-11,2026-07-11,55,1,55,0,55,0,55,0,55,0,55,0,55,0,55,2,55,1,90`n" +
               "2026-07-11,2026-07-10,55,5,55,1,55,1,55,6,55,2,55,0,55,2,55,16,55,10,90`n"
        Mock Invoke-GraphWithRetry -ModuleName GraphCollection { param($Method, $Uri, $OutputFilePath) Set-Content -Path $OutputFilePath -Value $csv -NoNewline }
        Mock Write-Log  -ModuleName GraphCollection {}
        Mock Write-Host -ModuleName GraphCollection {}

        $r = Get-CopilotAdoptionTrend -ReportPeriod 'D90'
        $r.TrendLoaded | Should -BeTrue
        $r.TrendRows.Count | Should -Be 2
        # Ascending by date after the newest-first service order
        $r.TrendRows[0].'Report Date' | Should -Be '10/07/2026'
        $r.TrendRows[1].'Report Date' | Should -Be '11/07/2026'
        $row = $r.TrendRows[0]
        $row.'Any App Enabled Users'     | Should -Be 55
        $row.'Any App Active Users'      | Should -Be 16
        $row.'Teams Enabled Users'       | Should -Be 55   # mapped from 'Microsoft Teams Enabled Users'
        $row.'Teams Active Users'        | Should -Be 5
        $row.'Outlook Active Users'      | Should -Be 6
        $row.'Copilot Chat Active Users' | Should -Be 10
        # Service-only columns are not part of the TrendRows contract
        $row.PSObject.Properties.Name | Should -Not -Contain 'Report Refresh Date'
        $row.PSObject.Properties.Name | Should -Not -Contain 'Report Period'
    }

    It 'Handles a UTF-8 BOM on the downloaded CSV' {
        $csv = [char]0xFEFF + $script:trendCsvHeader + "`n" +
               "2026-07-11,2026-07-11,55,1,55,0,55,0,55,0,55,0,55,0,55,0,55,2,55,1,90`n"
        Mock Invoke-GraphWithRetry -ModuleName GraphCollection { param($Method, $Uri, $OutputFilePath) Set-Content -Path $OutputFilePath -Value $csv -NoNewline }
        Mock Write-Log  -ModuleName GraphCollection {}
        Mock Write-Host -ModuleName GraphCollection {}
        $r = Get-CopilotAdoptionTrend -ReportPeriod 'D90'
        $r.TrendLoaded | Should -BeTrue
        $r.TrendRows.Count | Should -Be 1
        $r.TrendRows[0].'Any App Enabled Users' | Should -Be 55
    }

    It 'Still parses a JSON body if the service starts honoring JSON (sniff branch, real API field names)' {
        $json = @{ value = @(
            @{
                reportRefreshDate = '2026-07-20'
                reportPeriod      = 7
                adoptionByDate    = @(
                    @{
                        reportDate = '2026-07-20'
                        anyAppEnabledUsers = 500; anyAppActiveUsers = 120
                        microsoftTeamsEnabledUsers = 500; microsoftTeamsActiveUsers = 80
                        wordEnabledUsers = 500; wordActiveUsers = 10
                        powerPointEnabledUsers = 500; powerPointActiveUsers = 5
                        outlookEnabledUsers = 500; outlookActiveUsers = 20
                        excelEnabledUsers = 500; excelActiveUsers = 8
                        oneNoteEnabledUsers = 500; oneNoteActiveUsers = 2
                        loopEnabledUsers = 500; loopActiveUsers = 1
                        copilotChatEnabledUsers = 500; copilotChatActiveUsers = 45
                    }
                )
            }
        ) } | ConvertTo-Json -Depth 6
        Mock Invoke-GraphWithRetry -ModuleName GraphCollection { param($Method, $Uri, $OutputFilePath) Set-Content -Path $OutputFilePath -Value $json -NoNewline }
        Mock Write-Log  -ModuleName GraphCollection {}
        Mock Write-Host -ModuleName GraphCollection {}

        $r = Get-CopilotAdoptionTrend -ReportPeriod 'D7'
        $r.TrendLoaded | Should -BeTrue
        $r.TrendRows.Count | Should -Be 1
        $row = $r.TrendRows[0]
        $row.'Report Date'                | Should -Be '20/07/2026'
        $row.'Any App Enabled Users'      | Should -Be 500
        $row.'Any App Active Users'       | Should -Be 120
        $row.'Teams Active Users'         | Should -Be 80
        $row.'Copilot Chat Active Users'  | Should -Be 45
    }

    It 'Calls the v1.0 copilot/reports endpoint WITHOUT $format (the service rejects JSON with 400)' {
        $script:capturedUri = $null
        Mock Invoke-GraphWithRetry -ModuleName GraphCollection { param($Method, $Uri, $OutputFilePath) $script:capturedUri = $Uri; Set-Content -Path $OutputFilePath -Value $script:trendCsvHeader -NoNewline }
        Mock Write-Log  -ModuleName GraphCollection {}
        Mock Write-Host -ModuleName GraphCollection {}
        Get-CopilotAdoptionTrend -ReportPeriod 'D90' | Out-Null
        $script:capturedUri | Should -BeLike 'https://graph.microsoft.com/v1.0/copilot/reports/getMicrosoft365CopilotUserCountTrend*'
        $script:capturedUri | Should -Not -BeLike '*beta*'
        $script:capturedUri | Should -Not -BeLike '*format*'
    }

    It 'Returns TrendLoaded=true with zero rows when the tenant has no adoption data yet (header-only CSV: empty, not failed)' {
        Mock Invoke-GraphWithRetry -ModuleName GraphCollection { param($Method, $Uri, $OutputFilePath) Set-Content -Path $OutputFilePath -Value $script:trendCsvHeader -NoNewline }
        Mock Write-Log  -ModuleName GraphCollection {}
        Mock Write-Host -ModuleName GraphCollection {}
        $r = Get-CopilotAdoptionTrend -ReportPeriod 'D7'
        $r.TrendLoaded | Should -BeTrue
        $r.TrendRows.Count | Should -Be 0
    }

    It 'Soft-fails on a download error: TrendLoaded=false, empty rows, warning recorded' {
        Mock Invoke-GraphWithRetry -ModuleName GraphCollection { throw 'simulated 403' }
        Mock Write-Log  -ModuleName GraphCollection {}
        Mock Write-Host -ModuleName GraphCollection {}
        $warns = [System.Collections.Generic.List[string]]::new()
        $r = Get-CopilotAdoptionTrend -ReportPeriod 'D30' -SkippedWarnings $warns
        $r.TrendLoaded | Should -BeFalse
        $r.TrendRows.Count | Should -Be 0
        $warns.Count | Should -Be 1
        $warns[0] | Should -BeLike '*Copilot adoption trend*'
    }

    It 'Logs the Graph error response body when the failure carries ErrorDetails (self-diagnosing rejections)' {
        # The original 400 was undiagnosable because only the status code was logged; the
        # cause ("JSON format is not supported") sat unread in ErrorDetails.Message.
        Mock Invoke-GraphWithRetry -ModuleName GraphCollection {
            $ex = [System.Exception]::new('Response status code does not indicate success: BadRequest (Bad Request).')
            $er = [System.Management.Automation.ErrorRecord]::new($ex, 'GraphBadRequest', [System.Management.Automation.ErrorCategory]::InvalidOperation, $null)
            $er.ErrorDetails = [System.Management.Automation.ErrorDetails]::new('{"error":{"code":"UnknownError","message":"JSON format is not supported."}}')
            throw $er
        }
        $script:loggedTrendMsgs = @()
        Mock Write-Log  -ModuleName GraphCollection { param($Message) $script:loggedTrendMsgs += @($Message) }
        Mock Write-Host -ModuleName GraphCollection {}
        $warns = [System.Collections.Generic.List[string]]::new()
        $r = Get-CopilotAdoptionTrend -ReportPeriod 'D90' -SkippedWarnings $warns
        $r.TrendLoaded | Should -BeFalse
        (@($script:loggedTrendMsgs) -join "`n") | Should -BeLike '*JSON format is not supported*'
    }
}

