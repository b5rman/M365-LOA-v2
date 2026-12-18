# PbiActivityCollection.Tests.ps1 - unit tests for the Power BI activity classification helpers.
# Task 1 covers the PURE layer only (window computation, operation sets, capacity rule, row
# aggregation, viewer eligibility). Get-PbiData (network) arrives in Task 2 and is not tested here.
#
# Every suppression/negative test below is paired with the positive control that proves the
# mechanism can fire -- a guard that cannot fail is not a guard.
using module ..\modules\Classes.psm1

BeforeAll {
    # Helpers first: the Task 2 network layer calls Write-Log, which lives there.
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\PbiActivityCollection.psm1" -Force

    # -- Task 2 fixtures ------------------------------------------------------------------
    # They live in this BeforeAll rather than one of their own because Pester 5 keeps only
    # the LAST top-level BeforeAll in a container: a second block silently replaces the
    # module import above and every test in the file then fails on a missing command.

    # An in-memory self-signed certificate: the token path is exercised end to end (real
    # RS256 signing, real verification) without a certificate store and without a network
    # call. Created once -- RSA key generation is the slowest thing in this file.
    $script:PbiTestCertInstance = $null
    function script:Get-PbiTestCert {
        if ($null -eq $script:PbiTestCertInstance) {
            $rsa = [System.Security.Cryptography.RSA]::Create(2048)
            $req = [System.Security.Cryptography.X509Certificates.CertificateRequest]::new(
                'CN=loa-test', $rsa,
                [System.Security.Cryptography.HashAlgorithmName]::SHA256,
                [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
            $script:PbiTestCertInstance = $req.CreateSelfSigned(
                [datetimeoffset]::UtcNow.AddMinutes(-5), [datetimeoffset]::UtcNow.AddHours(1))
        }
        return $script:PbiTestCertInstance
    }

    # A fixed clock, so the day list a two-day window produces is 2026-08-31 and 2026-09-01
    # and the per-day request uris are assertable literals.
    function script:Get-PbiTestNow { [datetime]::new(2026, 9, 1, 12, 0, 0, [System.DateTimeKind]::Utc) }

    function script:Get-PbiTestConnection {
        @{ ClientId = 'client-1'; TenantId = 'tenant-1'; CertificateThumbprint = 'AABBCCDDEE' }
    }

    function script:Convert-PbiTestBase64Url {
        param([string]$Text)
        $b64 = $Text.Replace('-', '+').Replace('_', '/')
        switch ($b64.Length % 4) { 2 { $b64 += '==' } 3 { $b64 += '=' } }
        return [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($b64))
    }

    # Verifies a JWT the way Entra would: RS256 over "<header>.<payload>" with the
    # certificate's PUBLIC key. GetRSAPublicKey is an extension method, so it is reached
    # through RSACertificateExtensions rather than as an instance method.
    function script:Test-PbiTestJwtSignature {
        param([string]$Jwt, [System.Security.Cryptography.X509Certificates.X509Certificate2]$Certificate)
        $parts = $Jwt.Split('.')
        if ($parts.Count -ne 3) { return $false }
        $signed = [System.Text.Encoding]::UTF8.GetBytes("$($parts[0]).$($parts[1])")
        $sigB64 = $parts[2].Replace('-', '+').Replace('_', '/')
        switch ($sigB64.Length % 4) { 2 { $sigB64 += '==' } 3 { $sigB64 += '=' } }
        $sig = [Convert]::FromBase64String($sigB64)
        $pub = [System.Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPublicKey($Certificate)
        return $pub.VerifyData($signed, $sig,
            [System.Security.Cryptography.HashAlgorithmName]::SHA256,
            [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
    }

    # The shape PowerShell 7 actually raises for a failed Invoke-RestMethod, so the status
    # code and Retry-After reads under test are exercised against the real type rather than
    # a stand-in that would let a broken read pass.
    function script:New-PbiTestHttpError {
        param([int]$StatusCode, [string]$RetryAfter)
        $resp = [System.Net.Http.HttpResponseMessage]::new([System.Net.HttpStatusCode]$StatusCode)
        if (-not [string]::IsNullOrEmpty($RetryAfter)) { $resp.Headers.Add('Retry-After', $RetryAfter) }
        return [Microsoft.PowerShell.Commands.HttpResponseException]::new("HTTP $StatusCode", $resp)
    }
}

Describe 'Get-PbiActivityWindow' {
    It 'Caps D90 at 27 days (28 days retained, judged at request time, less a day of head-room)' {
        $now = [datetime]::new(2026, 8, 31, 12, 0, 0, [System.DateTimeKind]::Utc)
        $w = Get-PbiActivityWindow -ReportPeriod 'D90' -Now $now
        $w.Days | Should -Be 27
        $w.FromUtc | Should -Be '2026-08-04T12:00:00Z'
        $w.ToUtc   | Should -Be '2026-08-31T12:00:00Z'
    }

    It 'Caps D180 at 27 days' {
        $now = [datetime]::new(2026, 8, 31, 0, 0, 0, [System.DateTimeKind]::Utc)
        (Get-PbiActivityWindow -ReportPeriod 'D180' -Now $now).Days | Should -Be 27
    }

    It 'Keeps D7 at 7 days (shorter windows are honored)' {
        $now = [datetime]::new(2026, 8, 31, 0, 0, 0, [System.DateTimeKind]::Utc)
        (Get-PbiActivityWindow -ReportPeriod 'D7' -Now $now).Days | Should -Be 7
    }

    It 'Clamps D28 to 27 -- the retained span is not the requestable span' {
        # 28 days is what Microsoft retains, and the boundary is evaluated when the request
        # arrives, so asking for exactly 28 is asking to be refused.
        $now = [datetime]::new(2026, 8, 31, 0, 0, 0, [System.DateTimeKind]::Utc)
        (Get-PbiActivityWindow -ReportPeriod 'D28' -Now $now).Days | Should -Be 27
    }

    It 'Keeps D27 at 27 (exactly at the cap)' {
        $now = [datetime]::new(2026, 8, 31, 0, 0, 0, [System.DateTimeKind]::Utc)
        (Get-PbiActivityWindow -ReportPeriod 'D27' -Now $now).Days | Should -Be 27
    }

    It 'Falls back to the 90-day default on garbage and D0, which then clamps to 27' {
        $now = [datetime]::new(2026, 8, 31, 0, 0, 0, [System.DateTimeKind]::Utc)
        (Get-PbiActivityWindow -ReportPeriod 'garbage' -Now $now).Days | Should -Be 27
        (Get-PbiActivityWindow -ReportPeriod 'D0'      -Now $now).Days | Should -Be 27
    }

    It 'FromUtc parses back to exactly Days days before ToUtc' {
        $now = [datetime]::new(2026, 8, 31, 12, 0, 0, [System.DateTimeKind]::Utc)
        $w = Get-PbiActivityWindow -ReportPeriod 'D7' -Now $now
        $from = [datetime]::Parse($w.FromUtc, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
        $to   = [datetime]::Parse($w.ToUtc,   [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
        ($to - $from).Days | Should -Be $w.Days
    }

    It 'Emits Z-suffixed UTC ISO-8601 strings' {
        $now = [datetime]::new(2026, 8, 31, 12, 0, 0, [System.DateTimeKind]::Utc)
        $w = Get-PbiActivityWindow -ReportPeriod 'D30' -Now $now
        $w.FromUtc | Should -Match '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$'
        $w.ToUtc   | Should -Match '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$'
    }
}

Describe 'Get-PbiAuthorOperations / Get-PbiViewerOperations' {
    It 'Returns the author set as a real array containing EditReport and CreateDataset' {
        $ops = Get-PbiAuthorOperations
        $ops -is [array] | Should -BeTrue
        $ops | Should -Contain 'EditReport'
        $ops | Should -Contain 'CreateDataset'
        $ops.Count | Should -Be 23
    }

    It 'Returns the viewer set as a real array containing ViewReport and PrintDashboard' {
        $ops = Get-PbiViewerOperations
        $ops -is [array] | Should -BeTrue
        $ops | Should -Contain 'ViewReport'
        $ops | Should -Contain 'PrintDashboard'
        $ops.Count | Should -Be 7
    }

    It 'Keeps the two sets disjoint and excludes ExploreDataset from both' {
        $authors = Get-PbiAuthorOperations
        $viewers = Get-PbiViewerOperations
        foreach ($v in $viewers) { $authors | Should -Not -Contain $v }
        $authors | Should -Not -Contain 'ExploreDataset'
        $viewers | Should -Not -Contain 'ExploreDataset'
    }
}

Describe 'Test-PbiCapacityAllowsFreeViewers' {
    It 'Allows P1-P5 and F64 and above' {
        foreach ($sku in @('P1','P2','P3','P4','P5','F64','F128','F256','F512','F1024','F2048','F4096','F8192')) {
            Test-PbiCapacityAllowsFreeViewers -Sku $sku | Should -BeTrue -Because "$sku carries free-viewer rights"
        }
    }

    It 'Normalizes case and surrounding whitespace' {
        Test-PbiCapacityAllowsFreeViewers -Sku 'f64'  | Should -BeTrue
        Test-PbiCapacityAllowsFreeViewers -Sku ' p1 ' | Should -BeTrue
    }

    It 'Rejects EM, A, and small F capacities' {
        foreach ($sku in @('EM1','EM2','EM3','A1','A4','F2','F4','F8','F16','F32')) {
            Test-PbiCapacityAllowsFreeViewers -Sku $sku | Should -BeFalse -Because "$sku does not grant free-viewer rights"
        }
    }

    It 'Rejects PPU and PP3' {
        Test-PbiCapacityAllowsFreeViewers -Sku 'PPU' | Should -BeFalse
        Test-PbiCapacityAllowsFreeViewers -Sku 'PP3' | Should -BeFalse
    }

    It 'Rejects a Fabric trial capacity (FT1/Trial) -- 60 days, never a licence-decision basis' {
        Test-PbiCapacityAllowsFreeViewers -Sku 'FT1'   | Should -BeFalse
        Test-PbiCapacityAllowsFreeViewers -Sku 'Trial' | Should -BeFalse
        Test-PbiCapacityAllowsFreeViewers -Sku 'TRIAL' | Should -BeFalse
    }

    It 'Rejects empty and null SKUs' {
        Test-PbiCapacityAllowsFreeViewers -Sku ''    | Should -BeFalse
        Test-PbiCapacityAllowsFreeViewers -Sku $null | Should -BeFalse
    }
}

Describe 'ConvertTo-PbiUserProfile' {
    It 'Classifies author over viewer when both op classes are present' {
        $rows = @(
            [pscustomobject]@{ UserId='a@t.com'; Activity='ViewReport'; WorkspaceId='ws1'; CapacityId='c1' }
            [pscustomobject]@{ UserId='a@t.com'; Activity='EditReport'; WorkspaceId='ws1'; CapacityId='c1' }
        )
        $p = ConvertTo-PbiUserProfile -Rows $rows
        $p['a@t.com'].Role | Should -Be 'Author'
        $p['a@t.com'].AuthorOps | Should -Contain 'EditReport'
        $p['a@t.com'].ViewerOps | Should -Contain 'ViewReport'
        $p['a@t.com'].EventCount | Should -Be 2
    }

    It 'Classifies a view-only user as Viewer and records both viewed workspace ids' {
        $rows = @(
            [pscustomobject]@{ UserId='v@t.com'; Activity='ViewReport';    WorkspaceId='ws1'; CapacityId='c1' }
            [pscustomobject]@{ UserId='v@t.com'; Activity='ViewDashboard'; WorkspaceId='ws2'; CapacityId='c1' }
        )
        $p = ConvertTo-PbiUserProfile -Rows $rows
        $p['v@t.com'].Role | Should -Be 'Viewer'
        @($p['v@t.com'].ViewedWorkspaceIds).Count | Should -Be 2
    }

    It 'Skips rows with a blank UserId (service and refresh rows)' {
        $rows = @([pscustomobject]@{ UserId=''; Activity='ViewReport'; WorkspaceId='ws1' })
        (ConvertTo-PbiUserProfile -Rows $rows).Count | Should -Be 0
    }

    It 'Treats unrecognised-op-only users as Unknown, not Viewer' {
        $rows = @([pscustomobject]@{ UserId='u@t.com'; Activity='SomeNewOp'; WorkspaceId='ws1' })
        (ConvertTo-PbiUserProfile -Rows $rows)['u@t.com'].Role | Should -Be 'Unknown'
    }

    It 'Treats a viewer WITH an other op as Unknown (the strict rule)' {
        $rows = @(
            [pscustomobject]@{ UserId='m@t.com'; Activity='ViewReport';     WorkspaceId='ws1' }
            [pscustomobject]@{ UserId='m@t.com'; Activity='ExploreDataset'; WorkspaceId='ws1' }
        )
        $p = ConvertTo-PbiUserProfile -Rows $rows
        $p['m@t.com'].Role | Should -Be 'Unknown'
        $p['m@t.com'].OtherOps | Should -Contain 'ExploreDataset'
    }

    It 'Merges UPNs case-insensitively into one profile' {
        $rows = @(
            [pscustomobject]@{ UserId='A@t.com'; Activity='ViewReport'; WorkspaceId='ws1' }
            [pscustomobject]@{ UserId='a@t.com'; Activity='ViewReport'; WorkspaceId='ws1' }
        )
        $p = ConvertTo-PbiUserProfile -Rows $rows
        $p.Count | Should -Be 1
        $p['a@T.COM'].EventCount | Should -Be 2
    }

    It 'Records LastActivityUtc as the maximum parseable CreationTime' {
        $rows = @(
            [pscustomobject]@{ UserId='t@t.com'; Activity='ViewReport'; WorkspaceId='ws1'; CreationTime='2026-08-10T09:00:00Z' }
            [pscustomobject]@{ UserId='t@t.com'; Activity='ViewReport'; WorkspaceId='ws1'; CreationTime='2026-08-20T09:00:00Z' }
            [pscustomobject]@{ UserId='t@t.com'; Activity='ViewReport'; WorkspaceId='ws1'; CreationTime='not-a-date' }
        )
        $p = ConvertTo-PbiUserProfile -Rows $rows
        $p['t@t.com'].LastActivityUtc | Should -Not -BeNullOrEmpty
        $p['t@t.com'].LastActivityUtc.ToString('yyyy-MM-dd') | Should -Be '2026-08-20'
    }

    It 'Handles rows with no WorkspaceId property without throwing and adds nothing to the set' {
        $rows = @([pscustomobject]@{ UserId='n@t.com'; Activity='ViewReport' })
        $p = ConvertTo-PbiUserProfile -Rows $rows
        $p['n@t.com'].Role | Should -Be 'Viewer'
        @($p['n@t.com'].ViewedWorkspaceIds).Count | Should -Be 0
    }

    It 'Falls back to the Operation property when Activity is absent' {
        $rows = @([pscustomobject]@{ UserId='o@t.com'; Operation='EditReport'; WorkspaceId='ws1' })
        $p = ConvertTo-PbiUserProfile -Rows $rows
        $p['o@t.com'].Role | Should -Be 'Author'
        $p['o@t.com'].AuthorOps | Should -Contain 'EditReport'
    }

    It 'Records an op with neither Activity nor Operation as the (unknown) other op' {
        $rows = @([pscustomobject]@{ UserId='x@t.com'; WorkspaceId='ws1' })
        $p = ConvertTo-PbiUserProfile -Rows $rows
        $p['x@t.com'].Role | Should -Be 'Unknown'
        $p['x@t.com'].OtherOps | Should -Contain '(unknown)'
    }

    It 'Returns an empty profile table for a null row set' {
        (ConvertTo-PbiUserProfile -Rows $null).Count | Should -Be 0
    }

    It 'Records workspace ids only for viewer ops, never for author ops' {
        $rows = @(
            [pscustomobject]@{ UserId='w@t.com'; Activity='EditReport'; WorkspaceId='ws-authored' }
            [pscustomobject]@{ UserId='w@t.com'; Activity='ViewReport'; WorkspaceId='ws-viewed' }
        )
        $p = ConvertTo-PbiUserProfile -Rows $rows
        @($p['w@t.com'].ViewedWorkspaceIds).Count | Should -Be 1
        $p['w@t.com'].ViewedWorkspaceIds | Should -Contain 'ws-viewed'
    }

    It 'Collects AllWorkspaceIds from author, viewer AND other ops while ViewedWorkspaceIds stays viewer-only' {
        # The two sets answer opposite questions and must not be collapsed into one another:
        # eligibility asks about workspaces VIEWED (an authored one there would block a free
        # move that is genuinely available), shared consumption asks about workspaces
        # TOUCHED (an author op on unlicensed shared content is the same evidence as a view).
        # Mutation: fill ViewedWorkspaceIds on every op -> the second half of this fails.
        $rows = @(
            [pscustomobject]@{ UserId='all@t.com'; Activity='EditReport';     WorkspaceId='ws-authored' }
            [pscustomobject]@{ UserId='all@t.com'; Activity='ViewReport';     WorkspaceId='ws-viewed' }
            [pscustomobject]@{ UserId='all@t.com'; Activity='ExploreDataset'; WorkspaceId='ws-other' }
        )
        $p = ConvertTo-PbiUserProfile -Rows $rows
        @($p['all@t.com'].AllWorkspaceIds).Count | Should -Be 3
        $p['all@t.com'].AllWorkspaceIds | Should -Contain 'ws-authored'
        $p['all@t.com'].AllWorkspaceIds | Should -Contain 'ws-viewed'
        $p['all@t.com'].AllWorkspaceIds | Should -Contain 'ws-other'

        @($p['all@t.com'].ViewedWorkspaceIds).Count | Should -Be 1
        $p['all@t.com'].ViewedWorkspaceIds | Should -Contain 'ws-viewed'
    }

    It 'Merges AllWorkspaceIds case-insensitively and adds nothing for a row without the property' {
        $rows = @(
            [pscustomobject]@{ UserId='c@t.com'; Activity='ViewReport'; WorkspaceId='WS-1' }
            [pscustomobject]@{ UserId='c@t.com'; Activity='ViewReport'; WorkspaceId='ws-1' }
            [pscustomobject]@{ UserId='c@t.com'; Activity='ViewReport' }
            [pscustomobject]@{ UserId='c@t.com'; Activity='ViewReport'; WorkspaceId='   ' }
        )
        $p = ConvertTo-PbiUserProfile -Rows $rows
        @($p['c@t.com'].AllWorkspaceIds).Count | Should -Be 1
        $p['c@t.com'].EventCount | Should -Be 4
    }

    It 'Collects distinct ConsumptionMethod values case-insensitively, verbatim and unparsed' {
        $rows = @(
            [pscustomobject]@{ UserId='cm@t.com'; Activity='ViewReport'; WorkspaceId='ws1'; ConsumptionMethod='Power BI Web' }
            [pscustomobject]@{ UserId='cm@t.com'; Activity='ViewReport'; WorkspaceId='ws1'; ConsumptionMethod='power bi web' }
            [pscustomobject]@{ UserId='cm@t.com'; Activity='ViewReport'; WorkspaceId='ws1'; ConsumptionMethod='Teams' }
            [pscustomobject]@{ UserId='cm@t.com'; Activity='ViewReport'; WorkspaceId='ws1' }
            [pscustomobject]@{ UserId='cm@t.com'; Activity='ViewReport'; WorkspaceId='ws1'; ConsumptionMethod='  ' }
        )
        $p = ConvertTo-PbiUserProfile -Rows $rows
        @($p['cm@t.com'].ConsumptionMethods).Count | Should -Be 2
        $p['cm@t.com'].ConsumptionMethods | Should -Contain 'Power BI Web'
        $p['cm@t.com'].ConsumptionMethods | Should -Contain 'Teams'
    }

    It 'Starts every profile with empty AllWorkspaceIds and ConsumptionMethods sets rather than absent keys' {
        # A consumer reads these with ContainsKey; an absent key on a user who happened to
        # produce no workspace id would read as "no evidence" rather than "measured none".
        $p = ConvertTo-PbiUserProfile -Rows @([pscustomobject]@{ UserId='e@t.com'; Activity='ViewReport' })
        $p['e@t.com'].ContainsKey('AllWorkspaceIds') | Should -BeTrue
        $p['e@t.com'].ContainsKey('ConsumptionMethods') | Should -BeTrue
        @($p['e@t.com'].AllWorkspaceIds).Count | Should -Be 0
        @($p['e@t.com'].ConsumptionMethods).Count | Should -Be 0
    }

    It 'Skips a service-principal row (UserId with no @) and tallies it into the optional [ref]' {
        # The activity log records an app registration's OBJECT ID in UserId. Profiling one
        # would invent a person nobody can be told to license.
        $rows = @(
            [pscustomobject]@{ UserId='real@t.com'; Activity='ViewReport'; WorkspaceId='ws1' }
            [pscustomobject]@{ UserId='3f2a1b4c-9d8e-4f10-b1a2-0123456789ab'; Activity='ViewReport'; WorkspaceId='ws1' }
            [pscustomobject]@{ UserId='b7c6d5e4-1111-2222-3333-444455556666'; Activity='EditReport'; WorkspaceId='ws1' }
        )
        $skipped = -1
        $p = ConvertTo-PbiUserProfile -Rows $rows -SkippedPrincipalRows ([ref]$skipped)
        $p.Count | Should -Be 1
        $p.ContainsKey('real@t.com') | Should -BeTrue
        $skipped | Should -Be 2
    }

    It 'Reports zero skipped principal rows when every UserId is an account' {
        # The positive control for the tally: a counter that only ever reports a non-zero
        # value could be counting the wrong thing entirely.
        $skipped = -1
        $null = ConvertTo-PbiUserProfile -Rows @([pscustomobject]@{ UserId='real@t.com'; Activity='ViewReport' }) -SkippedPrincipalRows ([ref]$skipped)
        $skipped | Should -Be 0
    }

    It 'Never requires the [ref] tally: the plain call is unchanged' {
        # The PR #191 [ref] contract. The parameter carries NO default expression, because
        # "= $null" cannot transform into a [ref] and would throw for every caller that
        # omits it -- which is every existing caller of this function.
        { ConvertTo-PbiUserProfile -Rows @([pscustomobject]@{ UserId='p@t.com'; Activity='ViewReport' }) } | Should -Not -Throw
        { ConvertTo-PbiUserProfile -Rows $null } | Should -Not -Throw
    }

    It 'Writes the tally on the empty-row-set path too' {
        $skipped = -1
        $null = ConvertTo-PbiUserProfile -Rows $null -SkippedPrincipalRows ([ref]$skipped)
        $skipped | Should -Be 0
    }

    It 'Excludes a FAILED row from EventCount, the ops, the workspace sets and the Role' {
        # Defect (a): IsSuccess was never read, so a denied or failed attempt counted as
        # activity -- which can justify a PPU seat (176) or accuse an unlicensed consumer
        # (177) on a view that never happened.
        # MUTANT m5: drop the IsSuccess gate -> EventCount reads 2, the failed op joins
        # AuthorOps, ws-failed joins both workspace sets and the Role flips to Author.
        $rows = @(
            [pscustomobject]@{ UserId = 'f@t.com'; Activity = 'ViewReport'; WorkspaceId = 'ws-ok';     IsSuccess = $true;  CreationTime = '2026-08-20T09:00:00Z' }
            [pscustomobject]@{ UserId = 'f@t.com'; Activity = 'EditReport'; WorkspaceId = 'ws-failed'; IsSuccess = $false; CreationTime = '2030-01-01T00:00:00Z' }
        )
        $e = (ConvertTo-PbiUserProfile -Rows $rows)['f@t.com']
        $e.EventCount | Should -Be 1
        $e.FailedEventCount | Should -Be 1
        $e.Role | Should -Be 'Viewer' -Because 'a failed author op must not make the account an author'
        @($e.AuthorOps).Count | Should -Be 0
        @($e.AllWorkspaceIds).Count | Should -Be 1
        $e.AllWorkspaceIds | Should -Not -Contain 'ws-failed'
        @($e.AuthorWorkspaceIds).Count | Should -Be 0
        $e.ViewerEventCount | Should -Be 1
        $e.AuthorEventCount | Should -Be 0
        # LastActivityUtc too: the failed row carries a FUTURE timestamp, so if it reached the
        # comparison it would win outright and the card would date activity that failed.
        $e.LastActivityUtc.ToString('yyyy-MM-dd') | Should -Be '2026-08-20'
    }

    It 'Reads every documented IsSuccess spelling of failure, and counts every other value' {
        # Learn documents IsSuccess but not one serialisation: the API has been seen returning
        # a real boolean, 'true'/'false' in either casing, and 0/1. All are recognised. An
        # ABSENT or unrecognised value still COUNTS -- an event with no readable status is
        # still an event, and reading an unfamiliar spelling as failure would silently delete
        # real evidence from every count in the profile.
        $failing = @($false, 'false', 'False', 'FALSE', 0, '0')
        foreach ($v in $failing) {
            $e = (ConvertTo-PbiUserProfile -Rows @([pscustomobject]@{ UserId = 'v@t.com'; Activity = 'ViewReport'; WorkspaceId = 'ws1'; IsSuccess = $v }))['v@t.com']
            $e.EventCount | Should -Be 0 -Because "IsSuccess '$v' says the attempt failed"
            $e.FailedEventCount | Should -Be 1 -Because "IsSuccess '$v' must be tallied, never dropped silently"
            @($e.ViewedWorkspaceIds).Count | Should -Be 0
        }
        $counting = @($true, 'true', 'True', 1, '1', '', '   ', 'Maybe')
        foreach ($v in $counting) {
            $e = (ConvertTo-PbiUserProfile -Rows @([pscustomobject]@{ UserId = 'c@t.com'; Activity = 'ViewReport'; WorkspaceId = 'ws1'; IsSuccess = $v }))['c@t.com']
            $e.EventCount | Should -Be 1 -Because "IsSuccess '$v' is not a readable failure"
            $e.FailedEventCount | Should -Be 0
        }
        # And the row with no IsSuccess property at all, which is the shape most operations
        # return: unchanged from before this gate existed.
        $absent = (ConvertTo-PbiUserProfile -Rows @([pscustomobject]@{ UserId = 'n@t.com'; Activity = 'ViewReport'; WorkspaceId = 'ws1' }))['n@t.com']
        $absent.EventCount | Should -Be 1
        $absent.FailedEventCount | Should -Be 0
    }

    It 'Keeps a failed-only account visible as a profile row with zero events' {
        # The entry is still created, because FailedEventCount has to live somewhere and an
        # account whose every attempt was refused is a real thing to be able to see. Its
        # EventCount is a MEASURED zero, which is what 177's pre-filter reads.
        $e = (ConvertTo-PbiUserProfile -Rows @(
            [pscustomobject]@{ UserId = 'x@t.com'; Activity = 'ViewReport'; WorkspaceId = 'ws1'; IsSuccess = $false }
        ))['x@t.com']
        $e | Should -Not -BeNullOrEmpty
        $e.EventCount | Should -Be 0
        $e.FailedEventCount | Should -Be 1
        $e.Role | Should -Be 'None'
        $e.LastActivityUtc | Should -BeNullOrEmpty
    }

    It 'Splits the workspace sets three ways: viewer, author and everything else' {
        # MUTANT m6: fill AuthorWorkspaceIds on every op -> ws-other joins it and the
        # consumption helper accuses on a workspace-administration event.
        $rows = @(
            [pscustomobject]@{ UserId = 's@t.com'; Activity = 'ViewReport';            WorkspaceId = 'ws-viewed' }
            [pscustomobject]@{ UserId = 's@t.com'; Activity = 'EditReport';            WorkspaceId = 'ws-authored' }
            [pscustomobject]@{ UserId = 's@t.com'; Activity = 'SomeWorkspaceAdminOp';  WorkspaceId = 'ws-other' }
        )
        $e = (ConvertTo-PbiUserProfile -Rows $rows)['s@t.com']
        @($e.AllWorkspaceIds).Count | Should -Be 3
        $e.AllWorkspaceIds | Should -Contain 'ws-other'
        (@($e.ViewerWorkspaceIds) -join ',') | Should -BeExactly 'ws-viewed'
        (@($e.AuthorWorkspaceIds) -join ',') | Should -BeExactly 'ws-authored'
        $e.ViewerEventCount | Should -Be 1
        $e.AuthorEventCount | Should -Be 1
        $e.EventCount | Should -Be 3 -Because 'the other-class row is still an event attributed to the account'
    }

    It 'Carries ViewerWorkspaceIds as the SAME OBJECT as ViewedWorkspaceIds' {
        # Not a copy: the eligibility resolver and 176 read the older name while the
        # consumption helper reads the newer one, and two independently-filled sets would be
        # free to drift apart. Asserted by REFERENCE, then proven live by mutating one and
        # reading the other -- an equal-contents assertion would pass on two copies.
        $e = (ConvertTo-PbiUserProfile -Rows @([pscustomobject]@{ UserId = 'al@t.com'; Activity = 'ViewReport'; WorkspaceId = 'ws1' }))['al@t.com']
        [object]::ReferenceEquals($e.ViewedWorkspaceIds, $e.ViewerWorkspaceIds) | Should -BeTrue
        [void]$e.ViewedWorkspaceIds.Add('ws-added-through-the-old-name')
        $e.ViewerWorkspaceIds | Should -Contain 'ws-added-through-the-old-name'
    }

    It 'Starts every profile with the new sets and counters present rather than absent keys' {
        # Consumers read these with ContainsKey; an absent key on a user who happened to
        # produce none would read as "no evidence" rather than "measured none".
        $e = (ConvertTo-PbiUserProfile -Rows @([pscustomobject]@{ UserId = 'k@t.com'; Activity = 'ViewReport' }))['k@t.com']
        foreach ($k in @('ViewerWorkspaceIds', 'AuthorWorkspaceIds', 'ViewerEventCount', 'AuthorEventCount', 'FailedEventCount')) {
            $e.ContainsKey($k) | Should -BeTrue -Because "$k must be present on every profile"
        }
        @($e.AuthorWorkspaceIds).Count | Should -Be 0
        $e.AuthorEventCount | Should -Be 0
        $e.FailedEventCount | Should -Be 0
    }

    Context 'PR C -- the semantic model behind each successful viewer op' {
        It 'Records the DatasetId of a successful ViewReport in ViewedDatasetIds, case-insensitively and trimmed' {
            $rows = @(
                [pscustomobject]@{ UserId = 'd@t.com'; Activity = 'ViewReport'; WorkspaceId = 'ws-1'; DatasetId = 'ds-1';   IsSuccess = $true }
                [pscustomobject]@{ UserId = 'd@t.com'; Activity = 'ViewReport'; WorkspaceId = 'ws-1'; DatasetId = ' DS-1 '; IsSuccess = $true }
            )
            $e = (ConvertTo-PbiUserProfile -Rows $rows)['d@t.com']
            # -is, not -BeOfType: a HashSet unrolls through the Should pipeline into its members.
            ($e.ViewedDatasetIds -is [System.Collections.Generic.HashSet[string]]) | Should -BeTrue
            @($e.ViewedDatasetIds).Count | Should -Be 1
            $e.ViewedDatasetIds.Contains('ds-1') | Should -BeTrue
            $e.ViewerOpsWithoutDataset | Should -Be 0
        }

        It 'Ignores the DatasetId of a FAILED viewer row, and does not count a failed dashboard view either' {
            # The IsSuccess gate precedes the dataset read exactly as it precedes the
            # workspace read: a refused view proves nothing about which model was consumed.
            $rows = @(
                [pscustomobject]@{ UserId = 'f@t.com'; Activity = 'ViewReport';    WorkspaceId = 'ws-1'; DatasetId = 'ds-ok';     IsSuccess = $true }
                [pscustomobject]@{ UserId = 'f@t.com'; Activity = 'ViewReport';    WorkspaceId = 'ws-1'; DatasetId = 'ds-failed'; IsSuccess = $false }
                [pscustomobject]@{ UserId = 'f@t.com'; Activity = 'ViewDashboard'; WorkspaceId = 'ws-1';                          IsSuccess = $false }
            )
            $e = (ConvertTo-PbiUserProfile -Rows $rows)['f@t.com']
            @($e.ViewedDatasetIds).Count | Should -Be 1
            $e.ViewedDatasetIds.Contains('ds-failed') | Should -BeFalse
            $e.ViewerOpsWithoutDataset | Should -Be 0 -Because 'a failed dashboard view is not a viewer op that happened'
            $e.FailedEventCount | Should -Be 2
        }

        It 'Counts a successful ViewDashboard (no DatasetId property) in ViewerOpsWithoutDataset, and a blank DatasetId the same way' {
            # MUTANT p2: skip a viewer op with no DatasetId instead of counting it -> an
            # all-dashboard viewer reads as "every model confirmed" on zero models.
            $rows = @(
                [pscustomobject]@{ UserId = 'g@t.com'; Activity = 'ViewDashboard'; WorkspaceId = 'ws-1' }
                [pscustomobject]@{ UserId = 'g@t.com'; Activity = 'ViewReport';    WorkspaceId = 'ws-1'; DatasetId = '' }
                [pscustomobject]@{ UserId = 'g@t.com'; Activity = 'ViewReport';    WorkspaceId = 'ws-1'; DatasetId = '   ' }
            )
            $e = (ConvertTo-PbiUserProfile -Rows $rows)['g@t.com']
            $e.ViewerOpsWithoutDataset | Should -Be 3
            @($e.ViewedDatasetIds).Count | Should -Be 0
            $e.Role | Should -Be 'Viewer'
        }

        It 'An author op or an other op carrying a DatasetId touches neither dataset field' {
            # MUTANT p1: drop the $isViewerOp gate on the dataset read -> ds-a and ds-o join
            # the set (and a DatasetId-less author op would inflate the counter).
            $rows = @(
                [pscustomobject]@{ UserId = 'a@t.com'; Activity = 'EditReport';     WorkspaceId = 'ws-1'; DatasetId = 'ds-a' }
                [pscustomobject]@{ UserId = 'a@t.com'; Activity = 'ExploreDataset'; WorkspaceId = 'ws-1'; DatasetId = 'ds-o' }
                [pscustomobject]@{ UserId = 'a@t.com'; Activity = 'CreateDataset';  WorkspaceId = 'ws-1' }
            )
            $e = (ConvertTo-PbiUserProfile -Rows $rows)['a@t.com']
            @($e.ViewedDatasetIds).Count | Should -Be 0
            $e.ViewerOpsWithoutDataset | Should -Be 0
        }

        It 'Starts every profile with exactly the eighteen documented keys (14 until PR C -> 16, finding 34 -> 18)' {
            # An exact sorted-key pin: no exact-count pin existed before PR C, so a dropped or
            # renamed key could only be caught by whichever consumer happened to read it.
            $e = (ConvertTo-PbiUserProfile -Rows @([pscustomobject]@{ UserId = 'k@t.com'; Activity = 'ViewReport' }))['k@t.com']
            $expected = [string[]]@('Role', 'AuthorOps', 'ViewerOps', 'OtherOps', 'ViewedWorkspaceIds', 'ViewerWorkspaceIds',
                                    'AuthorWorkspaceIds', 'AllWorkspaceIds', 'ConsumptionMethods', 'EventCount', 'ViewerEventCount',
                                    'AuthorEventCount', 'FailedEventCount', 'LastActivityUtc', 'ViewedDatasetIds', 'ViewerOpsWithoutDataset',
                                    'ConfirmedWorkspaceIds', 'UncertainEventCount')
            $expected.Count | Should -Be 18
            [Array]::Sort($expected, [StringComparer]::Ordinal)
            $actual = [string[]]@($e.Keys)
            [Array]::Sort($actual, [StringComparer]::Ordinal)
            ($actual -join ',') | Should -BeExactly ($expected -join ',')
            # A ViewReport row with no DatasetId is the dashboard-like shape: counted, not confirmed.
            $e.ViewerOpsWithoutDataset | Should -Be 1
            @($e.ViewedDatasetIds).Count | Should -Be 0
        }
    }
}

Describe 'Resolve-PbiViewerEligibility' {
    BeforeAll {
        $script:map = @{
            'ws-f64'   = @{ Name='Finance';   CapacityId='c1'; Sku='F64'; CapacityState='Active'; AllowsFreeViewers=$true;  IsPpu=$false; IsTrial=$false }
            'ws-f64b'  = @{ Name='Sales';     CapacityId='c1'; Sku='F64'; CapacityState='Active'; AllowsFreeViewers=$true;  IsPpu=$false; IsTrial=$false }
            'ws-pro'   = @{ Name='Shared';    CapacityId='';   Sku='';    CapacityState='';       AllowsFreeViewers=$false; IsPpu=$false; IsTrial=$false }
            'ws-ppu'   = @{ Name='PpuSpace';  CapacityId='c2'; Sku='PPU'; CapacityState='Active'; AllowsFreeViewers=$false; IsPpu=$true;  IsTrial=$false }
            'ws-trial' = @{ Name='TrialSpace';CapacityId='c3'; Sku='FT1'; CapacityState='Active'; AllowsFreeViewers=$false; IsPpu=$false; IsTrial=$true  }
            'ws-noflag'= @{ Name='NoFlag';    CapacityId='c1'; Sku='F64'; AllowsFreeViewers=$true;  IsPpu=$false }
            # An F64 the admin API returned as Suspended: the SKU qualifies, the state does
            # not, and that is a different customer conversation from never having been on
            # capacity -- which is what the InactiveCapacity blocker exists to say.
            'ws-susp'  = @{ Name='Paused';    CapacityId='c4'; Sku='F64'; CapacityState='Suspended'; AllowsFreeViewers=$false; IsPpu=$false; IsTrial=$false }
            # Dedicated, but the capacity was absent from the admin capacity list. v1 read
            # this as PPU; it is genuinely unresolvable and the card must say so.
            'ws-unres' = @{ Name='Unresolved';CapacityId='c9'; Sku='';    CapacityState='';       AllowsFreeViewers=$false; IsPpu=$false; IsTrial=$false; IsUnresolvedCapacity=$true }
        }
    }

    It 'Allows Free when every viewed workspace qualifies, and counts them' {
        $r = Resolve-PbiViewerEligibility -UserProfile @{ Role='Viewer'; ViewedWorkspaceIds=@('ws-f64','ws-f64b') } -WorkspaceMap $script:map
        $r.CanUseFree | Should -BeTrue
        $r.Blocker | Should -BeNullOrEmpty
        $r.BlockerCode | Should -BeNullOrEmpty
        $r.QualifyingWorkspaceCount | Should -Be 2
        $r.BlockedWorkspaceCount | Should -Be 0
    }

    It 'Blocks when any viewed workspace is shared Pro (not on capacity)' {
        $r = Resolve-PbiViewerEligibility -UserProfile @{ Role='Viewer'; ViewedWorkspaceIds=@('ws-f64','ws-pro') } -WorkspaceMap $script:map
        $r.CanUseFree | Should -BeFalse
        $r.BlockerCode | Should -Be 'NotOnCapacity'
        # Blocker is now CUSTOMER PROSE: 176 splices it after "This account still needs
        # Power BI Pro -- ", so it has to read as a clause, not as an internal token.
        $r.Blocker | Should -Be 'workspace Shared is not on F64+/Premium capacity'
        $r.QualifyingWorkspaceCount | Should -Be 1
        $r.BlockedWorkspaceCount | Should -Be 1
    }

    It 'Blocks a PPU workspace and says Premium Per User in customer words' {
        $r = Resolve-PbiViewerEligibility -UserProfile @{ Role='Viewer'; ViewedWorkspaceIds=@('ws-ppu') } -WorkspaceMap $script:map
        $r.CanUseFree | Should -BeFalse
        $r.BlockerCode | Should -Be 'Ppu'
        $r.Blocker | Should -Be 'workspace PpuSpace is a Premium Per User workspace, which requires a PPU license for every viewer'
        $r.BlockedWorkspaceCount | Should -Be 1
    }

    It 'Blocks a trial capacity workspace (60-day trial falls back to Pro)' {
        $r = Resolve-PbiViewerEligibility -UserProfile @{ Role='Viewer'; ViewedWorkspaceIds=@('ws-trial') } -WorkspaceMap $script:map
        $r.CanUseFree | Should -BeFalse
        $r.BlockerCode | Should -Be 'Trial'
        $r.Blocker | Should -Be 'workspace TrialSpace is on trial capacity, which lapses to Pro when the trial ends'
        $r.BlockedWorkspaceCount | Should -Be 1
    }

    It 'Blocks an unknown workspace id, naming the id and not a capacity verdict' {
        $r = Resolve-PbiViewerEligibility -UserProfile @{ Role='Viewer'; ViewedWorkspaceIds=@('ws-missing') } -WorkspaceMap $script:map
        $r.CanUseFree | Should -BeFalse
        $r.BlockerCode | Should -Be 'UnknownWorkspace'
        $r.Blocker | Should -Be "a viewed workspace (id ws-missing) is not in the tenant's workspace inventory, so its capacity could not be confirmed"
        $r.BlockedWorkspaceCount | Should -Be 1
    }

    It 'Blocks a workspace whose capacity the admin API did not return, and does NOT call it PPU' {
        # v1 coerced this shape into "PPU workspace <name>", which states a licensing fact
        # about the workspace that was never measured. It is an evidence gap and says so.
        $r = Resolve-PbiViewerEligibility -UserProfile @{ Role='Viewer'; ViewedWorkspaceIds=@('ws-unres') } -WorkspaceMap $script:map
        $r.CanUseFree | Should -BeFalse
        $r.BlockerCode | Should -Be 'UnresolvedCapacity'
        $r.Blocker | Should -Be 'workspace Unresolved is on a capacity the admin API did not return, so it could not be confirmed as F64+/Premium capacity'
        $r.Blocker | Should -Not -Match 'PPU'
        $r.Blocker | Should -Not -Match 'Premium Per User'
        $r.BlockedWorkspaceCount | Should -Be 1
    }

    It 'Blocks a SKU-qualifying capacity that is not Active with its own cause, not "not on capacity"' {
        $r = Resolve-PbiViewerEligibility -UserProfile @{ Role='Viewer'; ViewedWorkspaceIds=@('ws-susp') } -WorkspaceMap $script:map
        $r.CanUseFree | Should -BeFalse
        $r.BlockerCode | Should -Be 'InactiveCapacity'
        $r.Blocker | Should -Be 'workspace Paused is on a capacity that is not active'
        $r.BlockedWorkspaceCount | Should -Be 1
    }

    It 'Control: a NON-qualifying sku with an inactive state still reads as not on capacity' {
        # The InactiveCapacity cause requires the SKU to qualify. An A1 that is also
        # suspended was never free-viewer capable in the first place, so promoting it to
        # "just needs resuming" would invent an option the tenant does not have.
        $map = @{ 'ws-a1' = @{ Name='Embedded'; Sku='A1'; CapacityState='Suspended'; AllowsFreeViewers=$false } }
        $r = Resolve-PbiViewerEligibility -UserProfile @{ Role='Viewer'; ViewedWorkspaceIds=@('ws-a1') } -WorkspaceMap $map
        $r.BlockerCode | Should -Be 'NotOnCapacity'
        $r.Blocker | Should -Be 'workspace Embedded is not on F64+/Premium capacity'
    }

    It 'Reports the unknown-id blocker ahead of a PPU blocker (rule order 3 before 5)' {
        $r = Resolve-PbiViewerEligibility -UserProfile @{ Role='Viewer'; ViewedWorkspaceIds=@('ws-ppu','ws-missing') } -WorkspaceMap $script:map
        $r.CanUseFree | Should -BeFalse
        $r.BlockerCode | Should -Be 'UnknownWorkspace'
        $r.Blocker | Should -Not -Match 'Premium Per User'
    }

    It 'Reports the unresolved-capacity blocker ahead of a PPU blocker (rule order 4 before 5)' {
        $r = Resolve-PbiViewerEligibility -UserProfile @{ Role='Viewer'; ViewedWorkspaceIds=@('ws-ppu','ws-unres') } -WorkspaceMap $script:map
        $r.BlockerCode | Should -Be 'UnresolvedCapacity'
        $r.Blocker | Should -Not -Match 'Premium Per User'
    }

    It 'Reports the inactive-capacity blocker ahead of a plain not-on-capacity one (rule order 7 before 8)' {
        $r = Resolve-PbiViewerEligibility -UserProfile @{ Role='Viewer'; ViewedWorkspaceIds=@('ws-pro','ws-susp') } -WorkspaceMap $script:map
        $r.BlockerCode | Should -Be 'InactiveCapacity'
        $r.Blocker | Should -Not -Match 'not on F64'
    }

    It 'Blocks a viewer whose view events carry no workspace id' {
        $r = Resolve-PbiViewerEligibility -UserProfile @{ Role='Viewer'; ViewedWorkspaceIds=@() } -WorkspaceMap $script:map
        $r.CanUseFree | Should -BeFalse
        $r.BlockerCode | Should -Be 'NoWorkspaceId'
        $r.Blocker | Should -Be 'the activity log did not record which workspace the viewed content came from, so its capacity could not be checked'
        $r.QualifyingWorkspaceCount | Should -Be 0
        $r.BlockedWorkspaceCount | Should -Be 0
    }

    It 'Blocks a viewer whose workspace set is absent entirely' {
        $r = Resolve-PbiViewerEligibility -UserProfile @{ Role='Viewer' } -WorkspaceMap $script:map
        $r.CanUseFree | Should -BeFalse
        $r.BlockerCode | Should -Be 'NoWorkspaceId'
    }

    It 'Every blocker string is a clause with no trailing period, ready to splice into a card' {
        # 176 renders "This account cannot move to Fabric (Free) -- <blocker>." so a blocker
        # carrying its own period would render a double stop and split the bullet.
        foreach ($ids in @(@('ws-pro'), @('ws-ppu'), @('ws-trial'), @('ws-missing'), @('ws-unres'), @('ws-susp'), @())) {
            $r = Resolve-PbiViewerEligibility -UserProfile @{ Role='Viewer'; ViewedWorkspaceIds=$ids } -WorkspaceMap $script:map
            $r.Blocker | Should -Not -BeNullOrEmpty
            $r.Blocker | Should -Not -Match '\.$'
            $r.Blocker | Should -MatchExactly '^[a-z]' -Because 'the clause continues a sentence the caller opened'
        }
    }

    It 'Reports an Author profile as not a viewer' {
        $r = Resolve-PbiViewerEligibility -UserProfile @{ Role='Author'; ViewedWorkspaceIds=@('ws-f64') } -WorkspaceMap $script:map
        $r.CanUseFree | Should -BeFalse
        $r.Blocker | Should -Be 'not a viewer'
    }

    It 'Treats a map entry without an IsTrial key as not trial (property guard)' {
        $r = Resolve-PbiViewerEligibility -UserProfile @{ Role='Viewer'; ViewedWorkspaceIds=@('ws-noflag') } -WorkspaceMap $script:map
        $r.CanUseFree | Should -BeTrue
        $r.QualifyingWorkspaceCount | Should -Be 1
    }

    It 'Accepts a HashSet workspace collection as well as an array' {
        $set = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        [void]$set.Add('ws-f64')
        $r = Resolve-PbiViewerEligibility -UserProfile @{ Role='Viewer'; ViewedWorkspaceIds=$set } -WorkspaceMap $script:map
        $r.CanUseFree | Should -BeTrue
        $r.QualifyingWorkspaceCount | Should -Be 1
    }

    It 'Always returns all seven contract keys (five until PR C -- the contract CHANGED 5 -> 7)' {
        $r = Resolve-PbiViewerEligibility -UserProfile @{ Role='Unknown' } -WorkspaceMap $script:map
        foreach ($key in @('CanUseFree','Blocker','BlockerCode','QualifyingWorkspaceCount','BlockedWorkspaceCount',
                           'SemanticModelConfirmed','UnresolvedDatasetCount')) {
            $r.ContainsKey($key) | Should -BeTrue -Because "$key is part of the return contract"
        }
        # Exact sorted-key pin (ordinal, not Sort-Object -- a culture sort is not stable across
        # hosts): the ContainsKey loop above only checks presence, so an eighth key or a
        # renamed one would pass it. The docstring says seven; this is what holds it there.
        $keys = [string[]]@($r.Keys)
        [Array]::Sort($keys, [StringComparer]::Ordinal)
        ($keys -join ',') | Should -BeExactly 'BlockedWorkspaceCount,Blocker,BlockerCode,CanUseFree,QualifyingWorkspaceCount,SemanticModelConfirmed,UnresolvedDatasetCount'
        $r.SemanticModelConfirmed | Should -BeFalse
        $r.UnresolvedDatasetCount | Should -Be 0
        # The NotViewer state deliberately keeps the internal string: it is unreachable from
        # a customer card, because 176 only enters its blocked branch once the role IS Viewer.
        $r.Blocker | Should -Be 'not a viewer'
        $r.BlockerCode | Should -Be 'NotViewer'
    }

    Context 'PR C -- the semantic-model pass (rules 9-13)' {
        BeforeAll {
            # datasetId -> workspaceId, the shape the collector's DatasetMap takes. Every
            # workspace named here is in $script:map above.
            $script:dsMap = @{
                'ds-q'     = 'ws-f64'       # model in a qualifying workspace
                'ds-q2'    = 'ws-f64b'
                'ds-ppu'   = 'ws-ppu'
                'ds-pro'   = 'ws-pro'       # shared capacity
                'ds-trial' = 'ws-trial'
                'ds-susp'  = 'ws-susp'      # qualifying SKU, not Active
                'ds-unres' = 'ws-unres'     # dedicated, capacity the admin API did not return
                'ds-nows'  = 'ws-missing'   # workspace absent from the workspace map
                'ds-amb'   = ''             # the collector's AMBIGUOUS marker (id under two workspaces)
            }
            function script:New-PbiViewerProfile {
                param([string[]]$Workspaces = @('ws-f64'), [string[]]$Datasets = @(), [int]$WithoutDataset = 0)
                @{ Role = 'Viewer'; ViewedWorkspaceIds = $Workspaces; ViewedDatasetIds = $Datasets; ViewerOpsWithoutDataset = $WithoutDataset }
            }
        }

        It 'Confirms the model when the report AND its dataset sit in qualifying workspaces' {
            # MUTANT r1: drop the "-eq 0" (SemanticModelConfirmed = UnresolvedDatasetCount -and ...)
            # -> a fully resolved viewer reads unconfirmed, and the High lift never fires.
            $r = Resolve-PbiViewerEligibility -UserProfile (New-PbiViewerProfile -Datasets @('ds-q', 'ds-q2')) -WorkspaceMap $script:map -DatasetMap $script:dsMap
            $r.CanUseFree | Should -BeTrue
            $r.SemanticModelConfirmed | Should -BeTrue
            $r.UnresolvedDatasetCount | Should -Be 0
            $r.BlockerCode | Should -BeNullOrEmpty
            $r.Blocker | Should -BeNullOrEmpty
            $r.QualifyingWorkspaceCount | Should -Be 1
            $r.BlockedWorkspaceCount | Should -Be 0
        }

        It 'A dataset absent from the map is an evidence gap: still free-eligible, not confirmed, counted once' {
            # MUTANT r2: treat an absent dataset as a capacity blocker -> CanUseFree false.
            # MUTANT r3: treat an absent dataset as resolved (continue without counting) ->
            # SemanticModelConfirmed true on a model nobody placed.
            $r = Resolve-PbiViewerEligibility -UserProfile (New-PbiViewerProfile -Datasets @('ds-nowhere')) -WorkspaceMap $script:map -DatasetMap $script:dsMap
            $r.CanUseFree | Should -BeTrue
            $r.SemanticModelConfirmed | Should -BeFalse
            $r.UnresolvedDatasetCount | Should -Be 1
            $r.BlockerCode | Should -BeNullOrEmpty
        }

        It 'A dataset whose workspace is absent from the workspace map is the same evidence gap' {
            $r = Resolve-PbiViewerEligibility -UserProfile (New-PbiViewerProfile -Datasets @('ds-nows')) -WorkspaceMap $script:map -DatasetMap $script:dsMap
            $r.CanUseFree | Should -BeTrue
            $r.SemanticModelConfirmed | Should -BeFalse
            $r.UnresolvedDatasetCount | Should -Be 1
            $r.BlockerCode | Should -BeNullOrEmpty
        }

        It 'A dataset whose workspace has an unresolved capacity is the same evidence gap, never a PPU verdict' {
            $r = Resolve-PbiViewerEligibility -UserProfile (New-PbiViewerProfile -Datasets @('ds-unres')) -WorkspaceMap $script:map -DatasetMap $script:dsMap
            $r.CanUseFree | Should -BeTrue
            $r.SemanticModelConfirmed | Should -BeFalse
            $r.UnresolvedDatasetCount | Should -Be 1
            $r.BlockerCode | Should -BeNullOrEmpty
        }

        It 'The ambiguous marker (map value blank) is an evidence gap, never a blocker and never a confirmation' {
            $r = Resolve-PbiViewerEligibility -UserProfile (New-PbiViewerProfile -Datasets @('ds-amb', 'ds-q')) -WorkspaceMap $script:map -DatasetMap $script:dsMap
            $r.CanUseFree | Should -BeTrue
            $r.SemanticModelConfirmed | Should -BeFalse
            $r.UnresolvedDatasetCount | Should -Be 1
            $r.BlockerCode | Should -BeNullOrEmpty
        }

        It 'Viewer ops without a DatasetId join the unresolved count even when every dataset resolved' {
            # MUTANT r4: drop "+ $withoutDs" -> a viewer with two dashboard views and one
            # confirmed report reads as fully confirmed.
            $r = Resolve-PbiViewerEligibility -UserProfile (New-PbiViewerProfile -Datasets @('ds-q') -WithoutDataset 2) -WorkspaceMap $script:map -DatasetMap $script:dsMap
            $r.CanUseFree | Should -BeTrue
            $r.SemanticModelConfirmed | Should -BeFalse
            $r.UnresolvedDatasetCount | Should -Be 2
        }

        It 'Blocks on a dataset in a PPU workspace, naming the DATASET workspace and not the report workspace' {
            $r = Resolve-PbiViewerEligibility -UserProfile (New-PbiViewerProfile -Datasets @('ds-ppu')) -WorkspaceMap $script:map -DatasetMap $script:dsMap
            $r.CanUseFree | Should -BeFalse
            $r.BlockerCode | Should -Be 'DatasetPpu'
            $r.Blocker | Should -Be 'the data model behind a viewed report sits in workspace PpuSpace, which is a Premium Per User workspace'
            $r.Blocker | Should -Not -Match 'Finance' -Because 'the report workspace qualifies; the model workspace is the cause'
            # The workspace counts still count WORKSPACES the user viewed, never models.
            $r.QualifyingWorkspaceCount | Should -Be 1
            $r.BlockedWorkspaceCount | Should -Be 0
            $r.SemanticModelConfirmed | Should -BeFalse
            $r.UnresolvedDatasetCount | Should -Be 0
        }

        It 'Blocks on a dataset in a shared-capacity workspace with DatasetNotOnCapacity' {
            $r = Resolve-PbiViewerEligibility -UserProfile (New-PbiViewerProfile -Datasets @('ds-pro')) -WorkspaceMap $script:map -DatasetMap $script:dsMap
            $r.CanUseFree | Should -BeFalse
            $r.BlockerCode | Should -Be 'DatasetNotOnCapacity'
            $r.Blocker | Should -Be 'the data model behind a viewed report sits in workspace Shared, which is not on F64+/Premium capacity'
        }

        It 'Blocks on a dataset in a trial-capacity workspace with DatasetTrial, byte-parallel to the workspace-level Trial prose' {
            # CodeRabbit PR #246 round 1: one code for three measured causes let 176 render "on
            # shared capacity" for a model the audit measured on a TRIAL. MUTANT c5-1: fold the
            # trial arm back into the -not AllowsFreeViewers branch -> DatasetNotOnCapacity and
            # the shared-capacity suffix render here.
            $r = Resolve-PbiViewerEligibility -UserProfile (New-PbiViewerProfile -Datasets @('ds-trial')) -WorkspaceMap $script:map -DatasetMap $script:dsMap
            $r.CanUseFree | Should -BeFalse
            $r.BlockerCode | Should -Be 'DatasetTrial'
            $r.Blocker | Should -Be 'the data model behind a viewed report sits in workspace TrialSpace, which is on trial capacity, which lapses to Pro when the trial ends'
            $r.Blocker | Should -Not -Match 'F64\+/Premium' -Because 'a trial is not the shared-capacity cause'
        }

        It 'Blocks on a dataset in a suspended-F64 workspace with DatasetInactiveCapacity (qualifying SKU, state not Active)' {
            # MUTANT c5-2: drop the CapacityState read -> the suspended F64 lands on
            # DatasetNotOnCapacity and the card claims shared capacity for a paused F64.
            $r = Resolve-PbiViewerEligibility -UserProfile (New-PbiViewerProfile -Datasets @('ds-susp')) -WorkspaceMap $script:map -DatasetMap $script:dsMap
            $r.CanUseFree | Should -BeFalse
            $r.BlockerCode | Should -Be 'DatasetInactiveCapacity'
            $r.Blocker | Should -Be 'the data model behind a viewed report sits in workspace Paused, which is on a capacity that is not active'
        }

        It 'CONTROLS: a blank state and a non-qualifying SKU both stay DatasetNotOnCapacity (never Inactive)' {
            # The inactive cause needs BOTH a qualifying SKU and a reported non-Active state,
            # exactly as the workspace-level rule 7: a blank state is read as Active (the
            # collector's own default), and a suspended F2 was never on qualifying capacity.
            $localMap = @{
                'ws-ok'    = @{ Name='Finance';  CapacityId='c1'; Sku='F64'; CapacityState='Active';    AllowsFreeViewers=$true;  IsPpu=$false; IsTrial=$false }
                'ws-blank' = @{ Name='Blank';    CapacityId='c5'; Sku='F64'; CapacityState='';          AllowsFreeViewers=$false; IsPpu=$false; IsTrial=$false }
                'ws-small' = @{ Name='SmallSusp';CapacityId='c6'; Sku='F2';  CapacityState='Suspended'; AllowsFreeViewers=$false; IsPpu=$false; IsTrial=$false }
            }
            $localDs = @{ 'ds-blank' = 'ws-blank'; 'ds-small' = 'ws-small' }
            foreach ($ds in @('ds-blank', 'ds-small')) {
                $r = Resolve-PbiViewerEligibility -UserProfile (New-PbiViewerProfile -Workspaces @('ws-ok') -Datasets @($ds)) -WorkspaceMap $localMap -DatasetMap $localDs
                $r.CanUseFree | Should -BeFalse
                $r.BlockerCode | Should -Be 'DatasetNotOnCapacity' -Because "$ds is not the inactive-capacity cause"
                $r.Blocker | Should -Match ', which is not on F64\+/Premium capacity$'
            }
        }

        It 'PRECEDENCE: DatasetPpu > DatasetTrial > DatasetInactiveCapacity > DatasetNotOnCapacity, dropped one at a time (rules 9-12)' {
            # MUTANT r5 (extended): swap any two entries of the ordered walk -> the step whose
            # expected code sits below the swapped one names the wrong cause. The datasets are
            # listed shared-FIRST, so first-encountered order cannot produce the answer by
            # accident; the fixture starts with all four and drops the winner each step.
            $ladder = @(
                @{ Datasets = @('ds-pro', 'ds-susp', 'ds-trial', 'ds-ppu'); Code = 'DatasetPpu';              Name = 'PpuSpace' }
                @{ Datasets = @('ds-pro', 'ds-susp', 'ds-trial');           Code = 'DatasetTrial';            Name = 'TrialSpace' }
                @{ Datasets = @('ds-pro', 'ds-susp');                       Code = 'DatasetInactiveCapacity'; Name = 'Paused' }
                @{ Datasets = @('ds-pro');                                  Code = 'DatasetNotOnCapacity';    Name = 'Shared' }
            )
            foreach ($step in $ladder) {
                $r = Resolve-PbiViewerEligibility -UserProfile (New-PbiViewerProfile -Datasets $step.Datasets) -WorkspaceMap $script:map -DatasetMap $script:dsMap
                $r.CanUseFree | Should -BeFalse
                $r.BlockerCode | Should -Be $step.Code -Because "with $($step.Datasets -join ',') present the first-of-class winner is $($step.Code)"
                $r.Blocker | Should -Match "workspace $($step.Name)," -Because 'the blocker names the workspace of the winning cause, not the first model listed'
            }
        }

        It 'PRECEDENCE CONTROL: a workspace-level blocker wins and the model pass never runs' {
            # MUTANT r6: run the model pass before the workspace walk -> DatasetPpu is
            # reported for a report the free viewer cannot open in the first place.
            $r = Resolve-PbiViewerEligibility -UserProfile (New-PbiViewerProfile -Workspaces @('ws-pro') -Datasets @('ds-ppu')) -WorkspaceMap $script:map -DatasetMap $script:dsMap
            $r.CanUseFree | Should -BeFalse
            $r.BlockerCode | Should -Be 'NotOnCapacity'
            $r.Blocker | Should -Be 'workspace Shared is not on F64+/Premium capacity'
            $r.SemanticModelConfirmed | Should -BeFalse
            $r.UnresolvedDatasetCount | Should -Be 0 -Because 'nothing was resolved: the pass did not run'
            # And the same for rules 1 and 2.
            (Resolve-PbiViewerEligibility -UserProfile @{ Role = 'Author'; ViewedWorkspaceIds = @('ws-f64'); ViewedDatasetIds = @('ds-ppu') } -WorkspaceMap $script:map -DatasetMap $script:dsMap).BlockerCode | Should -Be 'NotViewer'
            (Resolve-PbiViewerEligibility -UserProfile @{ Role = 'Viewer'; ViewedWorkspaceIds = @(); ViewedDatasetIds = @('ds-ppu') } -WorkspaceMap $script:map -DatasetMap $script:dsMap).BlockerCode | Should -Be 'NoWorkspaceId'
        }

        It 'Without -DatasetMap the five legacy keys are byte-identical to the pre-PR-C values on the existing fixtures, and nothing confirms' {
            # Expected values are the existing Its' own assertions, restated as a table.
            $cases = @(
                @{ Ids = @('ws-f64', 'ws-f64b'); Free = $true;  Code = '';                   Blocker = '';                                                                                                             Q = 2; B = 0 }
                @{ Ids = @('ws-f64', 'ws-pro');  Free = $false; Code = 'NotOnCapacity';      Blocker = 'workspace Shared is not on F64+/Premium capacity';                                                            Q = 1; B = 1 }
                @{ Ids = @('ws-ppu');            Free = $false; Code = 'Ppu';                Blocker = 'workspace PpuSpace is a Premium Per User workspace, which requires a PPU license for every viewer';           Q = 0; B = 1 }
                @{ Ids = @('ws-trial');          Free = $false; Code = 'Trial';              Blocker = 'workspace TrialSpace is on trial capacity, which lapses to Pro when the trial ends';                          Q = 0; B = 1 }
                @{ Ids = @('ws-missing');        Free = $false; Code = 'UnknownWorkspace';   Blocker = "a viewed workspace (id ws-missing) is not in the tenant's workspace inventory, so its capacity could not be confirmed"; Q = 0; B = 1 }
                @{ Ids = @();                    Free = $false; Code = 'NoWorkspaceId';      Blocker = 'the activity log did not record which workspace the viewed content came from, so its capacity could not be checked'; Q = 0; B = 0 }
            )
            foreach ($c in $cases) {
                # Once with the pre-PR-C profile shape, once with dataset fields present: the
                # legacy keys must not move in either.
                foreach ($p in @(@{ Role = 'Viewer'; ViewedWorkspaceIds = $c.Ids },
                                 (New-PbiViewerProfile -Workspaces $c.Ids -Datasets @('ds-q', 'ds-ppu') -WithoutDataset 1))) {
                    $r = Resolve-PbiViewerEligibility -UserProfile $p -WorkspaceMap $script:map
                    $r.CanUseFree | Should -Be $c.Free
                    "$($r.BlockerCode)" | Should -BeExactly $c.Code
                    "$($r.Blocker)" | Should -BeExactly $c.Blocker
                    $r.QualifyingWorkspaceCount | Should -Be $c.Q
                    $r.BlockedWorkspaceCount | Should -Be $c.B
                    $r.SemanticModelConfirmed | Should -BeFalse -Because 'unknown never CONFIRMS'
                }
            }
            # On the qualifying case with dataset fields and NO map, every dataset is an
            # evidence gap: 2 datasets + 1 dashboard view = 3, and nothing blocked.
            $r = Resolve-PbiViewerEligibility -UserProfile (New-PbiViewerProfile -Workspaces @('ws-f64') -Datasets @('ds-q', 'ds-ppu') -WithoutDataset 1) -WorkspaceMap $script:map
            $r.CanUseFree | Should -BeTrue
            $r.UnresolvedDatasetCount | Should -Be 3
        }

        It 'A legacy profile with no dataset fields that reaches CanUseFree is NOT confirmed (the fail-closed default)' {
            # MUTANT r7: drop "-and $datasetIds.Count -gt 0" -> zero datasets and zero gaps
            # read as "every model confirmed" and an older profile shape lifts to High.
            $r = Resolve-PbiViewerEligibility -UserProfile @{ Role = 'Viewer'; ViewedWorkspaceIds = @('ws-f64') } -WorkspaceMap $script:map -DatasetMap $script:dsMap
            $r.CanUseFree | Should -BeTrue
            $r.SemanticModelConfirmed | Should -BeFalse
            $r.UnresolvedDatasetCount | Should -Be 0
        }

        It 'Reads ViewerOpsWithoutDataset through the guarded count (garbage and negatives read as 0)' {
            foreach ($bad in @('abc', -3, $null)) {
                $p = New-PbiViewerProfile -Datasets @('ds-q')
                $p['ViewerOpsWithoutDataset'] = $bad
                $r = Resolve-PbiViewerEligibility -UserProfile $p -WorkspaceMap $script:map -DatasetMap $script:dsMap
                $r.UnresolvedDatasetCount | Should -Be 0
                $r.SemanticModelConfirmed | Should -BeTrue
            }
        }

        It 'Accepts a HashSet dataset collection, trims ids and matches the map case-insensitively' {
            $set = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            [void]$set.Add(' DS-Q ')
            $ciMap = [hashtable]::new([StringComparer]::OrdinalIgnoreCase)
            $ciMap['ds-q'] = 'WS-F64'
            $r = Resolve-PbiViewerEligibility -UserProfile @{ Role = 'Viewer'; ViewedWorkspaceIds = @('ws-f64'); ViewedDatasetIds = $set; ViewerOpsWithoutDataset = 0 } -WorkspaceMap $script:map -DatasetMap $ciMap
            $r.SemanticModelConfirmed | Should -BeTrue
        }

        It 'All four model blocker strings are lower-case clauses with no trailing period (the splice contract)' {
            foreach ($ds in @('ds-ppu', 'ds-trial', 'ds-susp', 'ds-pro')) {
                $r = Resolve-PbiViewerEligibility -UserProfile (New-PbiViewerProfile -Datasets @($ds)) -WorkspaceMap $script:map -DatasetMap $script:dsMap
                $r.Blocker | Should -Not -BeNullOrEmpty
                $r.Blocker | Should -Not -Match '\.$'
                $r.Blocker | Should -MatchExactly '^[a-z]'
            }
        }
    }

    It 'Rejects -Profile, so the parameter can never shadow the automatic $PROFILE again' {
        # A guard that cannot fail is not a guard: if the parameter were renamed back, the
        # call below would bind and this test would stop failing.
        { Resolve-PbiViewerEligibility -Profile @{ Role='Viewer' } -WorkspaceMap $script:map } |
            Should -Throw -ExpectedMessage '*Profile*'
    }
}


# ===========================================================================================
# Task 2 -- the network layer. Nothing below touches the network: the token path signs an
# IN-MEMORY self-signed certificate (no certificate store, no login endpoint), and every
# HTTP call is a mock. Private functions are reached with the per-It InModuleScope idiom
# (a block-level InModuleScope dies at Pester 5.7.1 discovery and silently contributes zero
# tests, which is why it never appears in this repo).
#
# Scope note: an InModuleScope scriptblock is re-bound to the MODULE's session state, so a
# $script: variable from this file is invisible inside it -- fixtures cross that boundary via
# -Parameters. A Mock body keeps this file's session state, so $script: works there.
#
# Each negative below is paired with the positive control that proves the mechanism can
# fire: a signature check that cannot fail, a 401 branch that would also swallow a 200, or a
# retry guard that never retries are all indistinguishable from working code otherwise.
# ===========================================================================================

Describe 'New-PbiClientAssertion' {
    It 'Emits three dot-separated base64url segments' {
        $jwt = InModuleScope PbiActivityCollection -Parameters @{ c = (Get-PbiTestCert); n = (Get-PbiTestNow) } {
            param($c, $n)
            New-PbiClientAssertion -Certificate $c -ClientId 'client-1' -TenantId 'tenant-1' -Now $n
        }
        $parts = $jwt.Split('.')
        $parts.Count | Should -Be 3
        foreach ($p in $parts) {
            $p | Should -Match '^[A-Za-z0-9_-]+$' -Because 'base64url carries no +, / or = padding'
        }
    }

    It 'Sets an RS256/JWT header whose x5t is the base64url of the certificate hash' {
        $jwt = InModuleScope PbiActivityCollection -Parameters @{ c = (Get-PbiTestCert); n = (Get-PbiTestNow) } {
            param($c, $n)
            New-PbiClientAssertion -Certificate $c -ClientId 'client-1' -TenantId 'tenant-1' -Now $n
        }
        $header = ConvertFrom-Json (Convert-PbiTestBase64Url -Text $jwt.Split('.')[0])
        $header.alg | Should -Be 'RS256'
        $header.typ | Should -Be 'JWT'
        $expected = [Convert]::ToBase64String((Get-PbiTestCert).GetCertHash()).TrimEnd('=').Replace('+', '-').Replace('/', '_')
        $header.x5t | Should -Be $expected
    }

    It 'Addresses the token endpoint as aud, the app as iss and sub, and spans 660 seconds' {
        $now = Get-PbiTestNow
        $jwt = InModuleScope PbiActivityCollection -Parameters @{ c = (Get-PbiTestCert); n = $now } {
            param($c, $n)
            New-PbiClientAssertion -Certificate $c -ClientId 'client-1' -TenantId 'tenant-1' -Now $n
        }
        $claims = ConvertFrom-Json (Convert-PbiTestBase64Url -Text $jwt.Split('.')[1])
        $claims.aud | Should -Be 'https://login.microsoftonline.com/tenant-1/oauth2/v2.0/token'
        $claims.iss | Should -Be 'client-1'
        $claims.sub | Should -Be 'client-1'
        $claims.jti | Should -Not -BeNullOrEmpty
        ($claims.exp - $claims.nbf) | Should -Be 660 -Because 'nbf is Now-60s and exp is Now+600s'
        $epoch = [datetime]::new(1970, 1, 1, 0, 0, 0, [System.DateTimeKind]::Utc)
        $claims.nbf | Should -Be ([long][math]::Floor(($now.AddSeconds(-60) - $epoch).TotalSeconds))
    }

    It 'Produces a signature the certificate public key verifies' {
        $jwt = InModuleScope PbiActivityCollection -Parameters @{ c = (Get-PbiTestCert); n = (Get-PbiTestNow) } {
            param($c, $n)
            New-PbiClientAssertion -Certificate $c -ClientId 'client-1' -TenantId 'tenant-1' -Now $n
        }
        Test-PbiTestJwtSignature -Jwt $jwt -Certificate (Get-PbiTestCert) | Should -BeTrue
    }

    It 'Fails verification when one payload character is flipped (control for the check above)' {
        $jwt = InModuleScope PbiActivityCollection -Parameters @{ c = (Get-PbiTestCert); n = (Get-PbiTestNow) } {
            param($c, $n)
            New-PbiClientAssertion -Certificate $c -ClientId 'client-1' -TenantId 'tenant-1' -Now $n
        }
        $parts = $jwt.Split('.')
        $payload = $parts[1]
        $flip = if ($payload[0] -eq 'a') { 'b' } else { 'a' }
        $tampered = "$($parts[0]).$flip$($payload.Substring(1)).$($parts[2])"
        Test-PbiTestJwtSignature -Jwt $tampered -Certificate (Get-PbiTestCert) | Should -BeFalse
    }

    It 'Throws when the certificate carries no private key' {
        $publicOnly = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new(
            (Get-PbiTestCert).Export([System.Security.Cryptography.X509Certificates.X509ContentType]::Cert))
        $publicOnly.HasPrivateKey | Should -BeFalse -Because 'the fixture must actually lack a private key'
        {
            InModuleScope PbiActivityCollection -Parameters @{ c = $publicOnly } {
                param($c)
                New-PbiClientAssertion -Certificate $c -ClientId 'client-1' -TenantId 'tenant-1'
            }
        } | Should -Throw '*no accessible RSA private key*'
    }
}

Describe 'Get-PbiAccessToken' {
    BeforeEach {
        InModuleScope PbiActivityCollection { Clear-PbiTokenCache }
    }

    It 'Posts a client-credentials assertion grant for the Power BI scope and returns the token' {
        $script:PbiTestTokenBody = $null
        $script:PbiTestTokenUri = $null
        Mock Get-PbiSigningCertificate -ModuleName PbiActivityCollection { Get-PbiTestCert }
        Mock Invoke-RestMethod -ModuleName PbiActivityCollection {
            param($Method, $Uri, $Body, $ContentType)
            $script:PbiTestTokenBody = $Body
            $script:PbiTestTokenUri = $Uri
            @{ access_token = 'tok-1'; expires_in = 3600 }
        }
        $token = InModuleScope PbiActivityCollection {
            Get-PbiAccessToken -ClientId 'client-1' -TenantId 'tenant-1' -CertificateThumbprint 'AABBCC'
        }
        $token | Should -Be 'tok-1'
        $script:PbiTestTokenUri | Should -Be 'https://login.microsoftonline.com/tenant-1/oauth2/v2.0/token'
        $script:PbiTestTokenBody.scope | Should -Be 'https://analysis.windows.net/powerbi/api/.default'
        $script:PbiTestTokenBody.grant_type | Should -Be 'client_credentials'
        $script:PbiTestTokenBody.client_assertion_type | Should -Be 'urn:ietf:params:oauth:client-assertion-type:jwt-bearer'
        $script:PbiTestTokenBody.client_id | Should -Be 'client-1'
        $script:PbiTestTokenBody.client_assertion.Split('.').Count | Should -Be 3
    }

    It 'Reuses the cached token inside the cache window instead of re-authenticating' {
        Mock Get-PbiSigningCertificate -ModuleName PbiActivityCollection { Get-PbiTestCert }
        Mock Invoke-RestMethod -ModuleName PbiActivityCollection { @{ access_token = 'tok-1'; expires_in = 3600 } }
        $pair = InModuleScope PbiActivityCollection {
            $a = Get-PbiAccessToken -ClientId 'client-1' -TenantId 'tenant-1' -CertificateThumbprint 'AABBCC'
            $b = Get-PbiAccessToken -ClientId 'client-1' -TenantId 'tenant-1' -CertificateThumbprint 'AABBCC'
            , @($a, $b)
        }
        $pair[0] | Should -Be 'tok-1'
        $pair[1] | Should -Be 'tok-1'
        Should -Invoke Invoke-RestMethod -ModuleName PbiActivityCollection -Times 1 -Exactly
    }

    It 'Re-authenticates after Clear-PbiTokenCache (control for the cache test above)' {
        Mock Get-PbiSigningCertificate -ModuleName PbiActivityCollection { Get-PbiTestCert }
        Mock Invoke-RestMethod -ModuleName PbiActivityCollection { @{ access_token = 'tok-1'; expires_in = 3600 } }
        InModuleScope PbiActivityCollection {
            [void](Get-PbiAccessToken -ClientId 'client-1' -TenantId 'tenant-1' -CertificateThumbprint 'AABBCC')
            Clear-PbiTokenCache
            [void](Get-PbiAccessToken -ClientId 'client-1' -TenantId 'tenant-1' -CertificateThumbprint 'AABBCC')
        }
        Should -Invoke Invoke-RestMethod -ModuleName PbiActivityCollection -Times 2 -Exactly
    }

    It 'Re-authenticates for a different tenant while a token is cached (the cache is keyed)' {
        Mock Get-PbiSigningCertificate -ModuleName PbiActivityCollection { Get-PbiTestCert }
        Mock Invoke-RestMethod -ModuleName PbiActivityCollection { @{ access_token = 'tok-1'; expires_in = 3600 } }
        InModuleScope PbiActivityCollection {
            [void](Get-PbiAccessToken -ClientId 'client-1' -TenantId 'tenant-1' -CertificateThumbprint 'AABBCC')
            [void](Get-PbiAccessToken -ClientId 'client-1' -TenantId 'tenant-2' -CertificateThumbprint 'AABBCC')
        }
        Should -Invoke Invoke-RestMethod -ModuleName PbiActivityCollection -Times 2 -Exactly
    }

    It 'Ignores an expired cache entry and re-authenticates' {
        Mock Get-PbiSigningCertificate -ModuleName PbiActivityCollection { Get-PbiTestCert }
        Mock Invoke-RestMethod -ModuleName PbiActivityCollection { @{ access_token = 'tok-1'; expires_in = 60 } }
        InModuleScope PbiActivityCollection {
            $t0 = [datetime]::new(2026, 9, 1, 12, 0, 0, [System.DateTimeKind]::Utc)
            [void](Get-PbiAccessToken -ClientId 'client-1' -TenantId 'tenant-1' -CertificateThumbprint 'AABBCC' -Now $t0)
            [void](Get-PbiAccessToken -ClientId 'client-1' -TenantId 'tenant-1' -CertificateThumbprint 'AABBCC' -Now $t0.AddMinutes(30))
        }
        Should -Invoke Invoke-RestMethod -ModuleName PbiActivityCollection -Times 2 -Exactly
    }

    It 'Throws when the token endpoint answers without an access_token' {
        Mock Get-PbiSigningCertificate -ModuleName PbiActivityCollection { Get-PbiTestCert }
        Mock Invoke-RestMethod -ModuleName PbiActivityCollection { @{ token_type = 'Bearer' } }
        {
            InModuleScope PbiActivityCollection {
                Get-PbiAccessToken -ClientId 'client-1' -TenantId 'tenant-1' -CertificateThumbprint 'AABBCC'
            }
        } | Should -Throw '*no access_token*'
    }
}

Describe 'Invoke-PbiAdminRest' {
    It 'Sends the bearer token in the Authorization header' {
        $script:PbiTestHeaders = $null
        Mock Invoke-RestMethod -ModuleName PbiActivityCollection {
            param($Method, $Uri, $Headers)
            $script:PbiTestHeaders = $Headers
            [pscustomobject]@{ value = @() }
        }
        InModuleScope PbiActivityCollection {
            [void](Invoke-PbiAdminRest -AccessToken 'tok-1' -Uri 'https://api.powerbi.com/v1.0/myorg/admin/capacities')
        }
        $script:PbiTestHeaders.Authorization | Should -Be 'Bearer tok-1'
    }

    It 'Retries a 429 that carries Retry-After and returns the body on the third attempt' {
        Mock Write-Log   -ModuleName PbiActivityCollection {}
        Mock Start-Sleep -ModuleName PbiActivityCollection {}
        $script:PbiTestAttempts = 0
        Mock Invoke-RestMethod -ModuleName PbiActivityCollection {
            $script:PbiTestAttempts++
            if ($script:PbiTestAttempts -lt 3) { throw (New-PbiTestHttpError -StatusCode 429 -RetryAfter '0') }
            [pscustomobject]@{ value = @('ok') }
        }
        $body = InModuleScope PbiActivityCollection {
            Invoke-PbiAdminRest -AccessToken 'tok-1' -Uri 'https://api.powerbi.com/v1.0/myorg/admin/capacities'
        }
        $body.value | Should -Contain 'ok'
        Should -Invoke Invoke-RestMethod -ModuleName PbiActivityCollection -Times 3 -Exactly
    }

    It 'Retries a 503 as well (5xx is transient)' {
        Mock Write-Log   -ModuleName PbiActivityCollection {}
        Mock Start-Sleep -ModuleName PbiActivityCollection {}
        $script:PbiTestAttempts = 0
        Mock Invoke-RestMethod -ModuleName PbiActivityCollection {
            $script:PbiTestAttempts++
            if ($script:PbiTestAttempts -lt 2) { throw (New-PbiTestHttpError -StatusCode 503) }
            [pscustomobject]@{ value = @() }
        }
        InModuleScope PbiActivityCollection {
            [void](Invoke-PbiAdminRest -AccessToken 'tok-1' -Uri 'https://api.powerbi.com/v1.0/myorg/admin/capacities')
        }
        Should -Invoke Invoke-RestMethod -ModuleName PbiActivityCollection -Times 2 -Exactly
    }

    It 'Rethrows a 401 after a single attempt without retrying (control: not everything retries)' {
        Mock Write-Log   -ModuleName PbiActivityCollection {}
        Mock Start-Sleep -ModuleName PbiActivityCollection {}
        Mock Invoke-RestMethod -ModuleName PbiActivityCollection { throw (New-PbiTestHttpError -StatusCode 401) }
        {
            InModuleScope PbiActivityCollection {
                Invoke-PbiAdminRest -AccessToken 'tok-1' -Uri 'https://api.powerbi.com/v1.0/myorg/admin/capacities'
            }
        } | Should -Throw
        Should -Invoke Invoke-RestMethod -ModuleName PbiActivityCollection -Times 1 -Exactly
        Should -Invoke Start-Sleep -ModuleName PbiActivityCollection -Times 0 -Exactly
    }

    It 'Throws a PBI_RATE_LIMIT_EXHAUSTED message once the retry budget is spent' {
        Mock Write-Log   -ModuleName PbiActivityCollection {}
        Mock Start-Sleep -ModuleName PbiActivityCollection {}
        Mock Invoke-RestMethod -ModuleName PbiActivityCollection { throw (New-PbiTestHttpError -StatusCode 429 -RetryAfter '0') }
        {
            InModuleScope PbiActivityCollection {
                Invoke-PbiAdminRest -AccessToken 'tok-1' -Uri 'https://api.powerbi.com/v1.0/myorg/admin/capacities' -MaxRetries 2
            }
        } | Should -Throw 'PBI_RATE_LIMIT_EXHAUSTED:*'
        Should -Invoke Invoke-RestMethod -ModuleName PbiActivityCollection -Times 3 -Exactly -Because 'the first call plus MaxRetries retries'
    }

    It 'Never writes the access token or a continuation token into a retry log line' {
        $script:PbiTestLogged = [System.Collections.Generic.List[string]]::new()
        Mock Start-Sleep -ModuleName PbiActivityCollection {}
        Mock Write-Log -ModuleName PbiActivityCollection {
            param($Message, $Level, $ErrorRecord)
            [void]$script:PbiTestLogged.Add("$Message")
        }
        $script:PbiTestAttempts = 0
        Mock Invoke-RestMethod -ModuleName PbiActivityCollection {
            $script:PbiTestAttempts++
            if ($script:PbiTestAttempts -lt 2) { throw (New-PbiTestHttpError -StatusCode 429 -RetryAfter '0') }
            [pscustomobject]@{ value = @() }
        }
        InModuleScope PbiActivityCollection {
            [void](Invoke-PbiAdminRest -AccessToken 'super-secret-token' -Uri "https://api.powerbi.com/v1.0/myorg/admin/activityevents?continuationToken='SECRET-CONTINUATION'")
        }
        @($script:PbiTestLogged).Count | Should -BeGreaterThan 0 -Because 'the retry must actually log, or this guard proves nothing'
        foreach ($line in $script:PbiTestLogged) {
            $line | Should -Not -Match 'super-secret-token'
            $line | Should -Not -Match 'SECRET-CONTINUATION'
        }
        ($script:PbiTestLogged -join ' ') | Should -Match 'redacted'
    }
}

Describe 'Get-PbiData -- connection state and the optional warnings accumulator' {
    BeforeAll {
        Mock Write-Log  -ModuleName PbiActivityCollection {}
        Mock Write-Host -ModuleName PbiActivityCollection {}
        Mock Get-PbiAccessToken  -ModuleName PbiActivityCollection { 'tok-1' }
        Mock Invoke-PbiAdminRest -ModuleName PbiActivityCollection { [pscustomobject]@{ value = @() } }
        $script:PbiNoThumbWarn = [System.Collections.Generic.List[string]]::new()
        $script:PbiNoThumbRes = Get-PbiData -ReportPeriod 'D2' `
            -ConnectionState @{ ClientId = 'client-1'; TenantId = 'tenant-1' } `
            -SkippedWarnings $script:PbiNoThumbWarn -Now (Get-PbiTestNow)
    }

    It 'Skips with SkipReason connection when the certificate thumbprint is missing' {
        $script:PbiNoThumbRes.SkipReason | Should -Be 'connection'
        $script:PbiNoThumbRes.PbiActivityLoaded | Should -BeFalse
        $script:PbiNoThumbRes.PbiActivityComplete | Should -BeTrue
    }

    It 'Makes no admin request at all when the connection state is incomplete' {
        Should -Invoke Invoke-PbiAdminRest -ModuleName PbiActivityCollection -Times 0 -Exactly -Scope Describe
        Should -Invoke Get-PbiAccessToken  -ModuleName PbiActivityCollection -Times 0 -Exactly -Scope Describe
    }

    It 'Records exactly one skipped-data warning on the connection path' {
        @($script:PbiNoThumbWarn).Count | Should -Be 1
        $script:PbiNoThumbWarn[0] | Should -BeLike '*Power BI activity events*'
    }

    It 'Returns every contract key even on the connection soft-fail' {
        foreach ($key in @('PbiActivityLoaded', 'PbiActivityComplete', 'PbiActivityWindowDays', 'PbiActivityProfile',
                           'WorkspaceMap', 'WorkspaceMapComplete', 'DatasetMap', 'Capacities', 'HasQualifyingPbiCapacity',
                           'ActivityRowCount', 'DayCount', 'SkipReason')) {
            $script:PbiNoThumbRes.ContainsKey($key) | Should -BeTrue -Because "$key is part of the return contract"
        }
        # DatasetMap (PR C) sits on the ONE result initialiser, so the connection soft-fail
        # carries it as an EMPTY map -- a consumer probing an absent key throws under StrictMode.
        $script:PbiNoThumbRes.DatasetMap | Should -BeOfType [hashtable]
        $script:PbiNoThumbRes.DatasetMap.Count | Should -Be 0
    }
}

# A Describe of its own, like the 403 one: 'Makes no admin request at all' counts at -Scope Describe, and this test's own
# Get-PbiData call asks for a token, so the count read 1 whenever this test ran first (Pester 6's Run.Shuffle, seed 2).
Describe 'Get-PbiData -- a token failure with no warnings accumulator' {
    It 'Does not throw on a soft-fail path when no warnings accumulator is supplied (the guard form)' {
        Mock Write-Log  -ModuleName PbiActivityCollection {}
        Mock Write-Host -ModuleName PbiActivityCollection {}
        Mock Get-PbiAccessToken -ModuleName PbiActivityCollection { throw 'certificate AABBCC not found in CurrentUser\My or LocalMachine\My' }
        # Out of the connection block, this test no longer sits under that block's admin-API mock: its own keeps any
        # request from reaching the real Power BI admin API, should the token failure ever stop short-circuiting it.
        Mock Invoke-PbiAdminRest -ModuleName PbiActivityCollection { throw 'no admin request is expected after a token failure' }
        # The assignment is $script:-scoped on purpose: a Should -Not -Throw scriptblock runs
        # in a child scope, so a plain $res would still be $null at the assertion below.
        $script:PbiNoAccRes = $null
        { $script:PbiNoAccRes = Get-PbiData -ReportPeriod 'D2' -ConnectionState @{ ClientId = 'c'; TenantId = 't'; CertificateThumbprint = 'AABBCC' } -Now (Get-PbiTestNow) } |
            Should -Not -Throw
        $script:PbiNoAccRes.SkipReason | Should -Be 'token'
    }
}

Describe 'Get-PbiData -- the access token cannot be acquired' {
    BeforeAll {
        Mock Write-Log  -ModuleName PbiActivityCollection {}
        Mock Write-Host -ModuleName PbiActivityCollection {}
        Mock Get-PbiAccessToken  -ModuleName PbiActivityCollection { throw 'certificate AABBCC not found in CurrentUser\My or LocalMachine\My' }
        Mock Invoke-PbiAdminRest -ModuleName PbiActivityCollection { [pscustomobject]@{ value = @() } }
        $script:PbiTokenWarn = [System.Collections.Generic.List[string]]::new()
        $script:PbiTokenRes = Get-PbiData -ReportPeriod 'D90' `
            -ConnectionState (Get-PbiTestConnection) -SkippedWarnings $script:PbiTokenWarn -Now (Get-PbiTestNow)
    }

    It 'Reports Loaded false with SkipReason token' {
        $script:PbiTokenRes.PbiActivityLoaded | Should -BeFalse
        $script:PbiTokenRes.SkipReason | Should -Be 'token'
    }

    It 'Leaves the log marked COMPLETE -- nothing was truncated, there was simply no data' {
        $script:PbiTokenRes.PbiActivityComplete | Should -BeTrue
        $script:PbiTokenRes.PbiActivityProfile.Count | Should -Be 0
        $script:PbiTokenRes.ActivityRowCount | Should -Be 0
    }

    It 'Still reports the clamped window days it would have queried' {
        $script:PbiTokenRes.PbiActivityWindowDays | Should -Be 27
    }

    It 'Records exactly one skipped-data warning naming the token failure' {
        @($script:PbiTokenWarn).Count | Should -Be 1
        $script:PbiTokenWarn[0] | Should -BeLike '*access token could not be acquired*'
    }

    It 'Never reaches the admin API without a token' {
        Should -Invoke Invoke-PbiAdminRest -ModuleName PbiActivityCollection -Times 0 -Exactly -Scope Describe
    }

    It 'Carries DatasetMap as an empty hashtable on the token soft-fail (PR C: the key is on the one initialiser)' {
        $script:PbiTokenRes.ContainsKey('DatasetMap') | Should -BeTrue
        $script:PbiTokenRes.DatasetMap | Should -BeOfType [hashtable]
        $script:PbiTokenRes.DatasetMap.Count | Should -Be 0
    }
}

Describe 'Get-PbiData -- the Fabric admin-API tenant setting is off (HTTP 401)' {
    BeforeAll {
        Mock Write-Log  -ModuleName PbiActivityCollection {}
        Mock Write-Host -ModuleName PbiActivityCollection {}
        Mock Get-PbiAccessToken -ModuleName PbiActivityCollection { 'tok-1' }
        Mock Invoke-PbiAdminRest -ModuleName PbiActivityCollection {
            param($AccessToken, $Uri, $MaxRetries)
            if ($Uri -match 'capacities') { throw (New-PbiTestHttpError -StatusCode 401) }
            [pscustomobject]@{ value = @() }
        }
        $script:Pbi401Warn = [System.Collections.Generic.List[string]]::new()
        $script:Pbi401Res = Get-PbiData -ReportPeriod 'D2' `
            -ConnectionState (Get-PbiTestConnection) -SkippedWarnings $script:Pbi401Warn -Now (Get-PbiTestNow)
    }

    It 'Soft-fails with Loaded false and SkipReason carrying the actual status code' {
        $script:Pbi401Res.PbiActivityLoaded | Should -BeFalse
        $script:Pbi401Res.SkipReason | Should -Be '401'
        $script:Pbi401Res.HasQualifyingPbiCapacity | Should -BeFalse
    }

    It 'Names the exact Fabric tenant setting and the security group in the warning' {
        @($script:Pbi401Warn).Count | Should -Be 1
        $script:Pbi401Warn[0] | Should -BeLike "*Service principals can access read-only admin APIs*"
        $script:Pbi401Warn[0] | Should -BeLike "*M365-LOA Fabric Admin API*"
        $script:Pbi401Warn[0] | Should -BeLike '*HTTP 401*'
    }

    It 'Did request the capacity probe itself (control: the invocation counter is live)' {
        Should -Invoke Invoke-PbiAdminRest -ModuleName PbiActivityCollection -Times 1 -Exactly -ParameterFilter { $Uri -match 'capacities' } -Scope Describe
    }

    It 'Never requests activity events after the capacity probe was refused' {
        Should -Invoke Invoke-PbiAdminRest -ModuleName PbiActivityCollection -Times 0 -Exactly -ParameterFilter { $Uri -match 'activityevents' } -Scope Describe
    }

    It 'Never requests the workspace list after the capacity probe was refused' {
        Should -Invoke Invoke-PbiAdminRest -ModuleName PbiActivityCollection -Times 0 -Exactly -ParameterFilter { $Uri -match 'groups' } -Scope Describe
    }

    It 'Carries DatasetMap as an empty hashtable on the 401 soft-fail (PR C: Set-PbiAdminUnavailable mutates the one initialiser)' {
        $script:Pbi401Res.ContainsKey('DatasetMap') | Should -BeTrue
        $script:Pbi401Res.DatasetMap | Should -BeOfType [hashtable]
        $script:Pbi401Res.DatasetMap.Count | Should -Be 0
    }
}

# A Describe of its own: the 401 block's invocation counters read -Scope Describe, so a second Get-PbiData call
# in that block counted its capacity probe twice whenever this test ran first (Pester 6's Run.Shuffle, seed 20261025).
Describe 'Get-PbiData -- the Fabric admin-API tenant setting is off (HTTP 403)' {
    It 'Treats a 403 the same way (the tenant setting can present either code)' {
        Mock Write-Log  -ModuleName PbiActivityCollection {}
        Mock Write-Host -ModuleName PbiActivityCollection {}
        Mock Get-PbiAccessToken -ModuleName PbiActivityCollection { 'tok-1' }
        Mock Invoke-PbiAdminRest -ModuleName PbiActivityCollection { throw (New-PbiTestHttpError -StatusCode 403) }
        $res = Get-PbiData -ReportPeriod 'D2' -ConnectionState (Get-PbiTestConnection) -Now (Get-PbiTestNow)
        $res.SkipReason | Should -Be '403'
        $res.PbiActivityLoaded | Should -BeFalse
    }
}

Describe 'Get-PbiData -- happy path over a two-day window' {
    BeforeAll {
        Mock Write-Log     -ModuleName PbiActivityCollection {}
        Mock Write-Host    -ModuleName PbiActivityCollection {}
        Mock Write-Progress -ModuleName PbiActivityCollection {}
        Mock Get-PbiAccessToken -ModuleName PbiActivityCollection { 'tok-1' }
        Mock Invoke-PbiAdminRest -ModuleName PbiActivityCollection {
            param($AccessToken, $Uri, $MaxRetries)
            if ($Uri -match 'capacities') {
                return [pscustomobject]@{ value = @(
                    [pscustomobject]@{ id = 'cap-f64'; displayName = 'Finance F64'; sku = 'F64'; state = 'Active' }
                ) }
            }
            if ($Uri -match 'groups') {
                return [pscustomobject]@{ value = @(
                    [pscustomobject]@{ id = 'ws-f64';  name = 'Finance';  type = 'Workspace'; state = 'Active'; isOnDedicatedCapacity = $true;  capacityId = 'cap-f64' }
                    [pscustomobject]@{ id = 'ws-ppu';  name = 'PpuSpace'; type = 'Workspace'; state = 'Active'; isOnDedicatedCapacity = $true;  capacityId = 'cap-unknown' }
                    [pscustomobject]@{ id = 'ws-pro';  name = 'Shared';   type = 'Workspace'; state = 'Active'; isOnDedicatedCapacity = $false; capacityId = '' }
                ) }
            }
            if ($Uri -match '2026-08-31') {
                return [pscustomobject]@{
                    activityEventEntities = @(
                        [pscustomobject]@{ UserId = 'author@t.com'; Activity = 'EditReport'; WorkspaceId = 'ws-f64'; CreationTime = '2026-08-31T09:00:00Z' }
                    )
                    continuationToken = $null
                    continuationUri   = $null
                }
            }
            return [pscustomobject]@{
                activityEventEntities = @(
                    [pscustomobject]@{ UserId = 'viewer@t.com'; Activity = 'ViewReport'; WorkspaceId = 'ws-f64'; CreationTime = '2026-09-01T09:00:00Z' }
                )
                continuationToken = $null
                continuationUri   = $null
            }
        }
        $script:PbiHappyWarn = [System.Collections.Generic.List[string]]::new()
        $script:PbiHappy = Get-PbiData -ReportPeriod 'D2' `
            -ConnectionState (Get-PbiTestConnection) -SkippedWarnings $script:PbiHappyWarn -Now (Get-PbiTestNow)
    }

    It 'Loads the activity log and marks it complete' {
        $script:PbiHappy.PbiActivityLoaded | Should -BeTrue
        $script:PbiHappy.PbiActivityComplete | Should -BeTrue
        $script:PbiHappy.SkipReason | Should -Be ''
        @($script:PbiHappyWarn).Count | Should -Be 0
    }

    It 'Flags the tenant as carrying an Active free-viewer capacity' {
        $script:PbiHappy.HasQualifyingPbiCapacity | Should -BeTrue
        @($script:PbiHappy.Capacities).Count | Should -Be 1
        @($script:PbiHappy.Capacities)[0].Sku | Should -Be 'F64'
        @($script:PbiHappy.Capacities)[0].AllowsFreeViewers | Should -BeTrue
        @($script:PbiHappy.Capacities)[0].IsTrial | Should -BeFalse
    }

    It 'Maps the F64 workspace as free-viewer capable, not PPU and not trial' {
        $ws = $script:PbiHappy.WorkspaceMap['ws-f64']
        $ws.Sku | Should -Be 'F64'
        $ws.AllowsFreeViewers | Should -BeTrue
        $ws.IsPpu | Should -BeFalse
        $ws.IsTrial | Should -BeFalse
        $ws.Name | Should -Be 'Finance'
    }

    It 'Maps a dedicated workspace whose capacity is absent from the list as UNRESOLVED, not PPU' {
        # It may be PPU, or it may be a capacity the admin API did not return -- the two are
        # indistinguishable from here, so the entry records the gap instead of asserting PPU.
        # Either way a free viewer is not credited, so the money outcome is unchanged.
        $ws = $script:PbiHappy.WorkspaceMap['ws-ppu']
        $ws.IsUnresolvedCapacity | Should -BeTrue
        $ws.IsPpu | Should -BeFalse
        $ws.AllowsFreeViewers | Should -BeFalse
        $ws.IsTrial | Should -BeFalse
    }

    It 'Maps a shared (non-dedicated) workspace as blocked with no capacity sku' {
        $ws = $script:PbiHappy.WorkspaceMap['ws-pro']
        $ws.AllowsFreeViewers | Should -BeFalse
        $ws.IsPpu | Should -BeFalse
        $ws.IsTrial | Should -BeFalse
        $ws.Sku | Should -Be ''
    }

    It 'Classifies the author and the viewer from the collected events' {
        $script:PbiHappy.PbiActivityProfile.Count | Should -Be 2
        $script:PbiHappy.PbiActivityProfile['author@t.com'].Role | Should -Be 'Author'
        $script:PbiHappy.PbiActivityProfile['viewer@t.com'].Role | Should -Be 'Viewer'
        $script:PbiHappy.PbiActivityProfile['viewer@t.com'].ViewedWorkspaceIds | Should -Contain 'ws-f64'
    }

    It 'Counts the activity rows and the DATES requested (N+1 for a window opening mid-day)' {
        # The fixture clock is 2026-09-01T12:00:00Z, so a 2-day window runs from
        # 2026-08-30T12:00Z and touches THREE UTC dates: 08-30, 08-31 and 09-01. DayCount is
        # date requests made; PbiActivityWindowDays stays the rolling 2 the cards print.
        $script:PbiHappy.ActivityRowCount | Should -Be 3
        $script:PbiHappy.DayCount | Should -Be 3
        $script:PbiHappy.PbiActivityWindowDays | Should -Be 2
    }

    It 'Reports every requested date as fully read on a complete run' {
        $script:PbiHappy.PbiActivityDaysRead | Should -Be 3
        $script:PbiHappy.PbiActivityDaysRead | Should -Be $script:PbiHappy.DayCount
    }

    It 'Reports the workspace list as complete when it drained on a short page' {
        $script:PbiHappy.WorkspaceMapComplete | Should -BeTrue
    }

    It 'Issues exactly one activity request per DATE the window touches' {
        Should -Invoke Invoke-PbiAdminRest -ModuleName PbiActivityCollection -Times 3 -Exactly -ParameterFilter { $Uri -match 'activityevents' } -Scope Describe
    }

    It 'Asks for a single whole UTC calendar day per request' {
        Should -Invoke Invoke-PbiAdminRest -ModuleName PbiActivityCollection -Scope Describe -Times 1 -Exactly -ParameterFilter {
            $Uri -match "startDateTime='2026-09-01T00:00:00\.000Z'" -and $Uri -match "endDateTime='2026-09-01T23:59:59\.999Z'"
        }
    }

    It 'Resolves the eligibility of the collected viewer against the collected workspace map' {
        $r = Resolve-PbiViewerEligibility -UserProfile $script:PbiHappy.PbiActivityProfile['viewer@t.com'] -WorkspaceMap $script:PbiHappy.WorkspaceMap
        $r.CanUseFree | Should -BeTrue
        $r.QualifyingWorkspaceCount | Should -Be 1
    }
}

Describe 'Get-PbiData -- continuation paging within one day' {
    BeforeAll {
        Mock Write-Log      -ModuleName PbiActivityCollection {}
        Mock Write-Host     -ModuleName PbiActivityCollection {}
        Mock Write-Progress -ModuleName PbiActivityCollection {}
        Mock Get-PbiAccessToken -ModuleName PbiActivityCollection { 'tok-1' }
        Mock Invoke-PbiAdminRest -ModuleName PbiActivityCollection {
            param($AccessToken, $Uri, $MaxRetries)
            if ($Uri -match 'capacities') { return [pscustomobject]@{ value = @() } }
            if ($Uri -match 'groups')     { return [pscustomobject]@{ value = @() } }
            if ($Uri -match 'continuationToken') {
                return [pscustomobject]@{
                    activityEventEntities = @([pscustomobject]@{ UserId = 'p2@t.com'; Activity = 'ViewReport'; WorkspaceId = 'ws-f64' })
                    continuationToken = $null
                    continuationUri   = $null
                }
            }
            if ($Uri -match '2026-08-31') {
                return [pscustomobject]@{
                    activityEventEntities = @([pscustomobject]@{ UserId = 'p1@t.com'; Activity = 'ViewReport'; WorkspaceId = 'ws-f64' })
                    continuationToken = 'CTOKEN-1'
                    continuationUri   = 'https://api.powerbi.com/v1.0/myorg/admin/activityevents?continuationToken=%27CTOKEN-1%27'
                }
            }
            return [pscustomobject]@{ activityEventEntities = @(); continuationToken = $null; continuationUri = $null }
        }
        $script:PbiCont = Get-PbiData -ReportPeriod 'D2' -ConnectionState (Get-PbiTestConnection) -Now (Get-PbiTestNow)
    }

    It 'Keeps the rows from both pages of the continued day' {
        # Only 2026-08-31 carries rows in this mock; the other two dates come back empty.
        $script:PbiCont.ActivityRowCount | Should -Be 2
        $script:PbiCont.PbiActivityProfile.ContainsKey('p1@t.com') | Should -BeTrue
        $script:PbiCont.PbiActivityProfile.ContainsKey('p2@t.com') | Should -BeTrue
    }

    It 'Makes four activity requests for a two-day window (three dates) with one continuation' {
        Should -Invoke Invoke-PbiAdminRest -ModuleName PbiActivityCollection -Times 4 -Exactly -ParameterFilter { $Uri -match 'activityevents' } -Scope Describe
    }

    It 'Follows the continuationUri the response supplied' {
        Should -Invoke Invoke-PbiAdminRest -ModuleName PbiActivityCollection -Times 1 -Exactly -ParameterFilter { $Uri -match 'continuationToken' } -Scope Describe
    }

    It 'Still reports the log as complete -- a drained continuation is not a truncation' {
        $script:PbiCont.PbiActivityComplete | Should -BeTrue
        $script:PbiCont.PbiActivityLoaded | Should -BeTrue
    }
}

Describe 'Get-PbiData -- Fabric trial capacity' {
    BeforeAll {
        Mock Write-Log      -ModuleName PbiActivityCollection {}
        Mock Write-Host     -ModuleName PbiActivityCollection {}
        Mock Write-Progress -ModuleName PbiActivityCollection {}
        Mock Get-PbiAccessToken -ModuleName PbiActivityCollection { 'tok-1' }
        Mock Invoke-PbiAdminRest -ModuleName PbiActivityCollection {
            param($AccessToken, $Uri, $MaxRetries)
            if ($Uri -match 'capacities') {
                return [pscustomobject]@{ value = @(
                    [pscustomobject]@{ id = 'cap-trial'; displayName = 'Trial'; sku = 'FT1'; state = 'Active' }
                ) }
            }
            if ($Uri -match 'groups') {
                return [pscustomobject]@{ value = @(
                    [pscustomobject]@{ id = 'ws-trial'; name = 'TrialSpace'; isOnDedicatedCapacity = $true; capacityId = 'cap-trial' }
                ) }
            }
            return [pscustomobject]@{ activityEventEntities = @(); continuationToken = $null }
        }
        $script:PbiTrial = Get-PbiData -ReportPeriod 'D1' -ConnectionState (Get-PbiTestConnection) -Now (Get-PbiTestNow)
    }

    It 'Marks the trial-capacity workspace IsTrial and not free-viewer capable' {
        $ws = $script:PbiTrial.WorkspaceMap['ws-trial']
        $ws.IsTrial | Should -BeTrue
        $ws.AllowsFreeViewers | Should -BeFalse
        $ws.IsPpu | Should -BeFalse
        $ws.Sku | Should -Be 'FT1'
    }

    It 'Reports no qualifying capacity when the trial is the only capacity' {
        $script:PbiTrial.HasQualifyingPbiCapacity | Should -BeFalse
    }

    It 'Reports a qualifying capacity when a P1 sits beside the trial (control)' {
        Mock Write-Log      -ModuleName PbiActivityCollection {}
        Mock Write-Host     -ModuleName PbiActivityCollection {}
        Mock Write-Progress -ModuleName PbiActivityCollection {}
        Mock Get-PbiAccessToken -ModuleName PbiActivityCollection { 'tok-1' }
        Mock Invoke-PbiAdminRest -ModuleName PbiActivityCollection {
            param($AccessToken, $Uri, $MaxRetries)
            if ($Uri -match 'capacities') {
                return [pscustomobject]@{ value = @(
                    [pscustomobject]@{ id = 'cap-trial'; displayName = 'Trial'; sku = 'FT1'; state = 'Active' }
                    [pscustomobject]@{ id = 'cap-p1';    displayName = 'Prem';  sku = 'P1';  state = 'Active' }
                ) }
            }
            if ($Uri -match 'groups') { return [pscustomobject]@{ value = @() } }
            return [pscustomobject]@{ activityEventEntities = @(); continuationToken = $null }
        }
        $res = Get-PbiData -ReportPeriod 'D1' -ConnectionState (Get-PbiTestConnection) -Now (Get-PbiTestNow)
        $res.HasQualifyingPbiCapacity | Should -BeTrue
    }

    It 'Does not credit a suspended F64, on the tenant flag OR on a workspace sitting on it' {
        # The tenant flag always read State; the WORKSPACE map copied the SKU-only flag, so a
        # Suspended F64 said "no qualifying capacity" tenant-wide while every workspace on it
        # still said "free viewers welcome" -- and 176 books money off the workspace answer.
        Mock Write-Log      -ModuleName PbiActivityCollection {}
        Mock Write-Host     -ModuleName PbiActivityCollection {}
        Mock Write-Progress -ModuleName PbiActivityCollection {}
        Mock Get-PbiAccessToken -ModuleName PbiActivityCollection { 'tok-1' }
        Mock Invoke-PbiAdminRest -ModuleName PbiActivityCollection {
            param($AccessToken, $Uri, $MaxRetries)
            if ($Uri -match 'capacities') {
                return [pscustomobject]@{ value = @([pscustomobject]@{ id = 'cap-f64'; sku = 'F64'; state = 'Suspended' }) }
            }
            if ($Uri -match 'groups') {
                return [pscustomobject]@{ value = @([pscustomobject]@{ id = 'ws-susp'; name = 'Paused'; isOnDedicatedCapacity = $true; capacityId = 'cap-f64' }) }
            }
            return [pscustomobject]@{ activityEventEntities = @(); continuationToken = $null }
        }
        $res = Get-PbiData -ReportPeriod 'D1' -ConnectionState (Get-PbiTestConnection) -Now (Get-PbiTestNow)
        $res.HasQualifyingPbiCapacity | Should -BeFalse
        $ws = $res.WorkspaceMap['ws-susp']
        $ws.AllowsFreeViewers | Should -BeFalse
        $ws.CapacityState | Should -Be 'Suspended'
        $ws.Sku | Should -Be 'F64'
        # And the card cause is the inactive capacity, not a bare "not on capacity".
        $e = Resolve-PbiViewerEligibility -UserProfile @{ Role='Viewer'; ViewedWorkspaceIds=@('ws-susp') } -WorkspaceMap $res.WorkspaceMap
        $e.CanUseFree | Should -BeFalse
        $e.BlockerCode | Should -Be 'InactiveCapacity'
        $e.Blocker | Should -Be 'workspace Paused is on a capacity that is not active'
    }

    It 'Control: the SAME F64 in an Active state credits both the tenant flag and its workspace' {
        Mock Write-Log      -ModuleName PbiActivityCollection {}
        Mock Write-Host     -ModuleName PbiActivityCollection {}
        Mock Write-Progress -ModuleName PbiActivityCollection {}
        Mock Get-PbiAccessToken -ModuleName PbiActivityCollection { 'tok-1' }
        Mock Invoke-PbiAdminRest -ModuleName PbiActivityCollection {
            param($AccessToken, $Uri, $MaxRetries)
            if ($Uri -match 'capacities') {
                return [pscustomobject]@{ value = @([pscustomobject]@{ id = 'cap-f64'; sku = 'F64'; state = 'Active' }) }
            }
            if ($Uri -match 'groups') {
                return [pscustomobject]@{ value = @([pscustomobject]@{ id = 'ws-susp'; name = 'Paused'; isOnDedicatedCapacity = $true; capacityId = 'cap-f64' }) }
            }
            return [pscustomobject]@{ activityEventEntities = @(); continuationToken = $null }
        }
        $res = Get-PbiData -ReportPeriod 'D1' -ConnectionState (Get-PbiTestConnection) -Now (Get-PbiTestNow)
        $res.HasQualifyingPbiCapacity | Should -BeTrue
        $res.WorkspaceMap['ws-susp'].AllowsFreeViewers | Should -BeTrue
        $e = Resolve-PbiViewerEligibility -UserProfile @{ Role='Viewer'; ViewedWorkspaceIds=@('ws-susp') } -WorkspaceMap $res.WorkspaceMap
        $e.CanUseFree | Should -BeTrue
    }

    It 'Credits an F64 whose state the API did not report (absent state reads as Active)' {
        Mock Write-Log      -ModuleName PbiActivityCollection {}
        Mock Write-Host     -ModuleName PbiActivityCollection {}
        Mock Write-Progress -ModuleName PbiActivityCollection {}
        Mock Get-PbiAccessToken -ModuleName PbiActivityCollection { 'tok-1' }
        Mock Invoke-PbiAdminRest -ModuleName PbiActivityCollection {
            param($AccessToken, $Uri, $MaxRetries)
            if ($Uri -match 'capacities') {
                return [pscustomobject]@{ value = @([pscustomobject]@{ id = 'cap-f64'; sku = 'F64' }) }
            }
            if ($Uri -match 'groups') {
                return [pscustomobject]@{ value = @([pscustomobject]@{ id = 'ws-nostate'; name = 'Unreported'; isOnDedicatedCapacity = $true; capacityId = 'cap-f64' }) }
            }
            return [pscustomobject]@{ activityEventEntities = @(); continuationToken = $null }
        }
        $res = Get-PbiData -ReportPeriod 'D1' -ConnectionState (Get-PbiTestConnection) -Now (Get-PbiTestNow)
        $res.HasQualifyingPbiCapacity | Should -BeTrue
        # The workspace read has to AGREE with the tenant flag: refusing to credit a capacity
        # the API simply did not describe would silently withdraw a real entitlement.
        $res.WorkspaceMap['ws-nostate'].AllowsFreeViewers | Should -BeTrue
        $e = Resolve-PbiViewerEligibility -UserProfile @{ Role='Viewer'; ViewedWorkspaceIds=@('ws-nostate') } -WorkspaceMap $res.WorkspaceMap
        $e.CanUseFree | Should -BeTrue
    }

    It 'Reads a whole-word "trial" in the capacity displayName as a trial, even on a plain F64' {
        # A Fabric trial can be provisioned as a plain F64 and would then carry no FT* SKU
        # marker at all, reading as permanent qualifying capacity. The LIVE displayName shape
        # is UNVERIFIED (no tenant with an active trial has been run), so this is a
        # conservative second catch, never the primary signal.
        Mock Write-Log      -ModuleName PbiActivityCollection {}
        Mock Write-Host     -ModuleName PbiActivityCollection {}
        Mock Write-Progress -ModuleName PbiActivityCollection {}
        Mock Get-PbiAccessToken -ModuleName PbiActivityCollection { 'tok-1' }
        Mock Invoke-PbiAdminRest -ModuleName PbiActivityCollection {
            param($AccessToken, $Uri, $MaxRetries)
            if ($Uri -match 'capacities') {
                return [pscustomobject]@{ value = @([pscustomobject]@{ id = 'cap-t'; displayName = 'Trial-2026'; sku = 'F64'; state = 'Active' }) }
            }
            if ($Uri -match 'groups') {
                return [pscustomobject]@{ value = @([pscustomobject]@{ id = 'ws-t'; name = 'Pilot Space'; isOnDedicatedCapacity = $true; capacityId = 'cap-t' }) }
            }
            return [pscustomobject]@{ activityEventEntities = @(); continuationToken = $null }
        }
        $res = Get-PbiData -ReportPeriod 'D1' -ConnectionState (Get-PbiTestConnection) -Now (Get-PbiTestNow)
        @($res.Capacities)[0].IsTrial | Should -BeTrue
        $res.WorkspaceMap['ws-t'].IsTrial | Should -BeTrue
        # AllowsFreeViewers SUBTRACTS the trial, on the entry AND on the tenant-wide flag.
        # The SKU here is a plain F64, so an SKU-only read says "free viewers welcome" and
        # HasQualifyingPbiCapacity went true -- which contradicted this same collector's own
        # Trial blocker below, and the tenant flag is the one 175 Path 1 reads.
        # Mutation: drop "-and -not $isTrial" from the capacity entry -> all three fail.
        $res.HasQualifyingPbiCapacity | Should -BeFalse
        @($res.Capacities)[0].AllowsFreeViewers | Should -BeFalse
        $res.WorkspaceMap['ws-t'].AllowsFreeViewers | Should -BeFalse
        $e = Resolve-PbiViewerEligibility -UserProfile @{ Role='Viewer'; ViewedWorkspaceIds=@('ws-t') } -WorkspaceMap $res.WorkspaceMap
        $e.BlockerCode | Should -Be 'Trial'
        $e.Blocker | Should -Be 'workspace Pilot Space is on trial capacity, which lapses to Pro when the trial ends'
    }

    It 'Control: a plain F64 with an ordinary displayName keeps its free-viewer credit (the trial subtraction is targeted)' {
        # The positive half of the pin above: without this control, hardcoding
        # AllowsFreeViewers to $false would pass the trial assertions.
        Mock Write-Log      -ModuleName PbiActivityCollection {}
        Mock Write-Host     -ModuleName PbiActivityCollection {}
        Mock Write-Progress -ModuleName PbiActivityCollection {}
        Mock Get-PbiAccessToken -ModuleName PbiActivityCollection { 'tok-1' }
        Mock Invoke-PbiAdminRest -ModuleName PbiActivityCollection {
            param($AccessToken, $Uri, $MaxRetries)
            if ($Uri -match 'capacities') {
                return [pscustomobject]@{ value = @([pscustomobject]@{ id = 'cap-t'; displayName = 'Finance'; sku = 'F64'; state = 'Active' }) }
            }
            if ($Uri -match 'groups') {
                return [pscustomobject]@{ value = @([pscustomobject]@{ id = 'ws-t'; name = 'Pilot Space'; isOnDedicatedCapacity = $true; capacityId = 'cap-t' }) }
            }
            return [pscustomobject]@{ activityEventEntities = @(); continuationToken = $null }
        }
        $res = Get-PbiData -ReportPeriod 'D1' -ConnectionState (Get-PbiTestConnection) -Now (Get-PbiTestNow)
        @($res.Capacities)[0].IsTrial | Should -BeFalse
        $res.HasQualifyingPbiCapacity | Should -BeTrue
        @($res.Capacities)[0].AllowsFreeViewers | Should -BeTrue
        $res.WorkspaceMap['ws-t'].AllowsFreeViewers | Should -BeTrue
        $e = Resolve-PbiViewerEligibility -UserProfile @{ Role='Viewer'; ViewedWorkspaceIds=@('ws-t') } -WorkspaceMap $res.WorkspaceMap
        $e.CanUseFree | Should -BeTrue
    }

    It 'Control: a displayName that merely CONTAINS the letters of trial is not a trial' {
        # The word boundary is what keeps "Central-Industrial" out of it -- a substring match
        # would read an ordinary capacity as doomed and refuse every reclaim on it.
        Mock Write-Log      -ModuleName PbiActivityCollection {}
        Mock Write-Host     -ModuleName PbiActivityCollection {}
        Mock Write-Progress -ModuleName PbiActivityCollection {}
        Mock Get-PbiAccessToken -ModuleName PbiActivityCollection { 'tok-1' }
        Mock Invoke-PbiAdminRest -ModuleName PbiActivityCollection {
            param($AccessToken, $Uri, $MaxRetries)
            if ($Uri -match 'capacities') {
                return [pscustomobject]@{ value = @(
                    [pscustomobject]@{ id = 'cap-a'; displayName = 'Finance';            sku = 'F64'; state = 'Active' }
                    [pscustomobject]@{ id = 'cap-b'; displayName = 'Central-Industrial'; sku = 'F64'; state = 'Active' }
                ) }
            }
            if ($Uri -match 'groups') { return [pscustomobject]@{ value = @() } }
            return [pscustomobject]@{ activityEventEntities = @(); continuationToken = $null }
        }
        $res = Get-PbiData -ReportPeriod 'D1' -ConnectionState (Get-PbiTestConnection) -Now (Get-PbiTestNow)
        foreach ($c in @($res.Capacities)) { $c.IsTrial | Should -BeFalse -Because "$($c.DisplayName) is not a trial" }
        $res.HasQualifyingPbiCapacity | Should -BeTrue
    }
}

Describe 'Get-PbiData -- a resolvable PPU capacity still maps as PPU' {
    # The positive control for the unresolved-capacity split above. It lives in its OWN
    # Describe because the happy-path block pins request counts with -Scope Describe, and an
    # extra It that calls Get-PbiData would inflate them.
    It 'Control: a capacity that IS in the list with a PPU sku really does map as PPU' {
        Mock Write-Log      -ModuleName PbiActivityCollection {}
        Mock Write-Host     -ModuleName PbiActivityCollection {}
        Mock Write-Progress -ModuleName PbiActivityCollection {}
        Mock Get-PbiAccessToken -ModuleName PbiActivityCollection { 'tok-1' }
        Mock Invoke-PbiAdminRest -ModuleName PbiActivityCollection {
            param($AccessToken, $Uri, $MaxRetries)
            if ($Uri -match 'capacities') {
                return [pscustomobject]@{ value = @([pscustomobject]@{ id = 'cap-ppu'; displayName = 'Exec'; sku = 'PPU'; state = 'Active' }) }
            }
            if ($Uri -match 'groups') {
                return [pscustomobject]@{ value = @([pscustomobject]@{ id = 'ws-ppu'; name = 'PpuSpace'; isOnDedicatedCapacity = $true; capacityId = 'cap-ppu' }) }
            }
            return [pscustomobject]@{ activityEventEntities = @(); continuationToken = $null }
        }
        $res = Get-PbiData -ReportPeriod 'D1' -ConnectionState (Get-PbiTestConnection) -Now (Get-PbiTestNow)
        $ws = $res.WorkspaceMap['ws-ppu']
        $ws.IsPpu | Should -BeTrue
        $ws.IsUnresolvedCapacity | Should -BeFalse
        $ws.Sku | Should -Be 'PPU'
    }
}

Describe 'Get-PbiData -- the day requests cover the rolling window, not N calendar days' {
    # Get-PbiActivityWindow advertises [Now-N, Now]. Requesting the last N calendar DATES
    # instead silently dropped the opening day's remaining hours: on the fixture clock
    # (2026-09-01T12:00:00Z) a 2-day window never read 2026-08-30 12:00-23:59, while the card
    # still said "the last 2 days". Every UTC date the window touches is now requested, which
    # is N+1 dates whenever the window opens part-way through a day -- and it always does,
    # unless the run starts at exactly 00:00:00Z, where the extra date is the run date itself.
    BeforeAll {
        Mock Write-Log      -ModuleName PbiActivityCollection {}
        Mock Write-Host     -ModuleName PbiActivityCollection {}
        Mock Write-Progress -ModuleName PbiActivityCollection {}
        Mock Get-PbiAccessToken -ModuleName PbiActivityCollection { 'tok-1' }
        # A Mock body keeps THIS file's session state, so $script: reaches the recorder.
        $script:PbiWinUris = [System.Collections.Generic.List[string]]::new()
        Mock Invoke-PbiAdminRest -ModuleName PbiActivityCollection {
            param($AccessToken, $Uri, $MaxRetries)
            if ($Uri -match 'capacities') { return [pscustomobject]@{ value = @() } }
            if ($Uri -match 'groups')     { return [pscustomobject]@{ value = @() } }
            $script:PbiWinUris.Add("$Uri")
            return [pscustomobject]@{ activityEventEntities = @(); continuationToken = $null }
        }
        $script:PbiWinRes = Get-PbiData -ReportPeriod 'D2' -ConnectionState (Get-PbiTestConnection) -Now (Get-PbiTestNow)
        $script:PbiWin = Get-PbiActivityWindow -ReportPeriod 'D2' -Now (Get-PbiTestNow)
    }

    It 'Requests one date per UTC day the window touches -- N+1 for a mid-day start' {
        @($script:PbiWinUris).Count | Should -Be 3
        $script:PbiWinRes.DayCount | Should -Be 3
        $script:PbiWinRes.PbiActivityWindowDays | Should -Be 2 -Because 'the cards print the rolling window, not the date count'
    }

    It 'Starts the OLDEST request at the window own FromUtc time-of-day' {
        # Derived from the window, never a hardcoded literal: if Get-PbiActivityWindow ever
        # changes what it advertises, the request has to move with it.
        $expected = "startDateTime='$($script:PbiWin.FromUtc -replace 'Z$', '.000Z')'"
        $script:PbiWinUris[0] | Should -BeLike "*$expected*"
        $script:PbiWinUris[0] | Should -BeLike "*endDateTime='2026-08-30T23:59:59.999Z'*"
    }

    It 'Starts every later request at midnight, the last one on the run date' {
        $script:PbiWinUris[1] | Should -BeLike "*startDateTime='2026-08-31T00:00:00.000Z'*"
        $script:PbiWinUris[2] | Should -BeLike "*startDateTime='2026-09-01T00:00:00.000Z'*"
    }

    It 'Ends every request at the end of its own UTC day (the API requires one day per request)' {
        foreach ($u in @($script:PbiWinUris)) {
            $u | Should -Match "startDateTime='(\d{4}-\d{2}-\d{2})T[\d:.]+Z'&endDateTime='\1T23:59:59\.999Z'"
        }
    }

    It 'Stays one day inside the 28-day retention limit: the oldest start is exactly Now minus 27 days' {
        # Asking for the full retained 28 days is asking to be refused, because the API
        # judges the boundary when the request arrives and not when the window was computed.
        $w = Get-PbiActivityWindow -ReportPeriod 'D90' -Now (Get-PbiTestNow)
        $w.Days | Should -Be 27
        $w.FromUtc | Should -Be '2026-08-05T12:00:00Z'
    }

    It 'Falls back to midnight when a -StartUtc lands on a different UTC day than -Day' {
        # A cross-day pair is rejected by the API outright, and losing the day entirely is
        # worse than reading a few extra hours -- a wider read can only return MORE events.
        InModuleScope PbiActivityCollection {
            $day = [datetime]::new(2026, 9, 1, 0, 0, 0, [System.DateTimeKind]::Utc)
            $wrong = [datetime]::new(2026, 8, 30, 12, 0, 0, [System.DateTimeKind]::Utc)
            (Get-PbiActivityDayUri -Day $day -StartUtc $wrong) | Should -BeLike "*startDateTime='2026-09-01T00:00:00.000Z'*"
            # Control: the SAME day binds the supplied time, so the guard is not a no-op.
            $right = [datetime]::new(2026, 9, 1, 7, 30, 15, [System.DateTimeKind]::Utc)
            (Get-PbiActivityDayUri -Day $day -StartUtc $right) | Should -BeLike "*startDateTime='2026-09-01T07:30:15.000Z'*"
        }
    }
}

Describe 'Get-PbiData -- the clock is re-read immediately before the activity requests' {
    # THE ROOT-CAUSE PIN for the first live failure. The window used to be computed at
    # function entry and then reused verbatim; the token call, the capacity probe and the
    # workspace pages ran in between, so by the time the oldest date's request arrived its
    # start time was older than the window claimed -- and the API judges the retention
    # boundary on arrival, so it answered 400 and the whole collection soft-failed.
    #
    # Get-PbiUtcNow exists so that "time passed in between" can be made to happen in a test:
    # the first call (the advertised window) sees T, every later call (the day list, built
    # immediately before the requests) sees T + 5 minutes. -Now is deliberately NOT bound,
    # because the production path is the one that has to be pinned.
    BeforeAll {
        Mock Write-Log      -ModuleName PbiActivityCollection {}
        Mock Write-Host     -ModuleName PbiActivityCollection {}
        Mock Write-Progress -ModuleName PbiActivityCollection {}
        Mock Get-PbiAccessToken -ModuleName PbiActivityCollection { 'tok-1' }
        # A Mock body keeps THIS file's session state, so $script: reaches the counter.
        # $script:PbiClockEvents records clock reads AND requests in the order they happen,
        # so the tests can pin WHERE the second read sits, not merely that it happened.
        $script:PbiClockCalls = 0
        $script:PbiClockEvents = [System.Collections.Generic.List[string]]::new()
        Mock Get-PbiUtcNow -ModuleName PbiActivityCollection {
            $script:PbiClockCalls++
            $script:PbiClockEvents.Add('clock')
            if ($script:PbiClockCalls -eq 1) { return [datetime]::new(2026, 9, 1, 12, 0, 0, [System.DateTimeKind]::Utc) }
            return [datetime]::new(2026, 9, 1, 12, 5, 0, [System.DateTimeKind]::Utc)
        }
        $script:PbiClockUris = [System.Collections.Generic.List[string]]::new()
        Mock Invoke-PbiAdminRest -ModuleName PbiActivityCollection {
            param($AccessToken, $Uri, $MaxRetries)
            if ($Uri -match 'capacities') { $script:PbiClockEvents.Add('capacities'); return [pscustomobject]@{ value = @() } }
            if ($Uri -match 'groups')     { $script:PbiClockEvents.Add('groups');     return [pscustomobject]@{ value = @() } }
            $script:PbiClockEvents.Add('activity')
            $script:PbiClockUris.Add("$Uri")
            return [pscustomobject]@{ activityEventEntities = @(); continuationToken = $null }
        }
        $script:PbiClockRes = Get-PbiData -ReportPeriod 'D90' -ConnectionState (Get-PbiTestConnection)
    }

    It 'Anchors the oldest request on the LATER clock read, not the one the window was built from' {
        # T + 5 min minus 27 days. The stale shape -- T minus 27 days, which is what shipped
        # before and what failed live -- is pinned as explicitly absent.
        $script:PbiClockUris[0] | Should -BeLike "*startDateTime='2026-08-05T12:05:00.000Z'*"
        $script:PbiClockUris[0] | Should -Not -BeLike "*startDateTime='2026-08-05T12:00:00.000Z'*"
    }

    It 'Read the clock through the seam at least twice (control: the mock is really in play)' {
        $script:PbiClockCalls | Should -BeGreaterOrEqual 2
    }

    It 'Takes the LAST clock read after the workspace pages and before the first activity request' {
        # A second read taken right after the first and then cached through the token,
        # capacity and workspace calls would pass the two tests above and still go stale
        # on a slow tenant. The order of events is what proves the anchor is fresh.
        $ev = @($script:PbiClockEvents)
        $lastClock    = [array]::LastIndexOf($ev, 'clock')
        $lastGroups   = [array]::LastIndexOf($ev, 'groups')
        $firstActivity = [array]::IndexOf($ev, 'activity')
        $lastGroups | Should -BeGreaterOrEqual 0 -Because 'the workspace list must have been requested'
        $firstActivity | Should -BeGreaterThan $lastGroups
        $lastClock | Should -BeGreaterThan $lastGroups -Because 'the anchor must be read AFTER the inventory calls that take the time'
        $lastClock | Should -BeLessThan $firstActivity -Because 'and BEFORE the request that carries it'
    }

    It 'Still advertises the clamped 27-day window and requests every date it spans' {
        $script:PbiClockRes.PbiActivityWindowDays | Should -Be 27
        @($script:PbiClockUris).Count | Should -Be 28
        $script:PbiClockUris[27] | Should -BeLike "*startDateTime='2026-09-01T00:00:00.000Z'*"
    }
}

Describe 'Get-PbiData -- a refused activity request stays a visible failure' {
    It 'Soft-fails on a 400 for the OLDEST date -- there is no boundary salvage to hide it' {
        # Day 1 is the only date built with a custom start time, so a malformed-request bug
        # lands there and nowhere else. Classifying a day-1 400 as "outside retention" would
        # therefore hide exactly that bug, report a complete window over a dropped date, and
        # let 176 book a reclaim for an account whose disqualifying event sat on it. The
        # 27-day clamp keeps the real boundary out of reach; the 400 stays loud.
        Mock Write-Log      -ModuleName PbiActivityCollection {}
        Mock Write-Host     -ModuleName PbiActivityCollection {}
        Mock Write-Progress -ModuleName PbiActivityCollection {}
        Mock Get-PbiAccessToken -ModuleName PbiActivityCollection { 'tok-1' }
        Mock Invoke-PbiAdminRest -ModuleName PbiActivityCollection {
            param($AccessToken, $Uri, $MaxRetries)
            if ($Uri -match 'capacities') { return [pscustomobject]@{ value = @() } }
            if ($Uri -match 'groups')     { return [pscustomobject]@{ value = @() } }
            if ($Uri -match '2026-08-05') { throw (New-PbiTestHttpError -StatusCode 400) }
            return [pscustomobject]@{ activityEventEntities = @(); continuationToken = $null }
        }
        $warn = [System.Collections.Generic.List[string]]::new()
        # D90 on the fixture clock clamps to 27 days, so 2026-08-05 is the oldest date.
        $res = Get-PbiData -ReportPeriod 'D90' -ConnectionState (Get-PbiTestConnection) `
            -SkippedWarnings $warn -Now (Get-PbiTestNow)
        $res.PbiActivityLoaded | Should -BeFalse
        $res.SkipReason | Should -Be 'error'
        $res.PbiActivityWindowDays | Should -Be 27 -Because 'the advertised window is the clamped window on every path'
        @($warn).Count | Should -Be 1
    }
}

Describe 'Get-PbiData -- the workspace-page backstop is reported, not silent' {
    It 'Flags the workspace map incomplete and warns when the page backstop trips' {
        # Exiting the loop on the page counter means a FULL page was still pending, so the map
        # is missing workspaces -- and 176 would then resolve real workspace ids against it and
        # call them evidence gaps. -MaxGroupPages exists so this can be tripped without a
        # 200,000-workspace fixture.
        Mock Write-Log      -ModuleName PbiActivityCollection {}
        Mock Write-Host     -ModuleName PbiActivityCollection {}
        Mock Write-Progress -ModuleName PbiActivityCollection {}
        Mock Get-PbiAccessToken -ModuleName PbiActivityCollection { 'tok-1' }
        Mock Invoke-PbiAdminRest -ModuleName PbiActivityCollection {
            param($AccessToken, $Uri, $MaxRetries)
            if ($Uri -match 'capacities') { return [pscustomobject]@{ value = @() } }
            if ($Uri -match 'groups') {
                # Always a FULL page, so only the backstop can stop the loop.
                $page = New-Object object[] 5000
                for ($i = 0; $i -lt 5000; $i++) { $page[$i] = @{ id = "ws-$i"; name = "W$i"; isOnDedicatedCapacity = $false } }
                return [pscustomobject]@{ value = $page }
            }
            return [pscustomobject]@{ activityEventEntities = @(); continuationToken = $null }
        }
        $warn = [System.Collections.Generic.List[string]]::new()
        $res = Get-PbiData -ReportPeriod 'D1' -ConnectionState (Get-PbiTestConnection) -SkippedWarnings $warn -Now (Get-PbiTestNow) -MaxGroupPages 1
        $res.WorkspaceMapComplete | Should -BeFalse
        $res.PbiActivityLoaded | Should -BeTrue -Because 'a partial workspace map is not a failed collection'
        @($warn).Count | Should -Be 1
        $warn[0] | Should -BeLike '*workspace list truncated*'
        Should -Invoke Write-Log -ModuleName PbiActivityCollection -ParameterFilter { $Level -eq 'WARN' -and $Message -like '*workspace list truncated*' }
        Should -Invoke Invoke-PbiAdminRest -ModuleName PbiActivityCollection -Times 1 -Exactly -ParameterFilter { $Uri -match 'groups' }
    }

    It 'Control: the same page shape drains cleanly and reports the map complete' {
        Mock Write-Log      -ModuleName PbiActivityCollection {}
        Mock Write-Host     -ModuleName PbiActivityCollection {}
        Mock Write-Progress -ModuleName PbiActivityCollection {}
        Mock Get-PbiAccessToken -ModuleName PbiActivityCollection { 'tok-1' }
        Mock Invoke-PbiAdminRest -ModuleName PbiActivityCollection {
            param($AccessToken, $Uri, $MaxRetries)
            if ($Uri -match 'capacities') { return [pscustomobject]@{ value = @() } }
            if ($Uri -match 'groups') {
                if ($Uri -match '\$skip=5000') { return [pscustomobject]@{ value = @(@{ id = 'ws-last'; name = 'Last'; isOnDedicatedCapacity = $false }) } }
                $page = New-Object object[] 5000
                for ($i = 0; $i -lt 5000; $i++) { $page[$i] = @{ id = "ws-$i"; name = "W$i"; isOnDedicatedCapacity = $false } }
                return [pscustomobject]@{ value = $page }
            }
            return [pscustomobject]@{ activityEventEntities = @(); continuationToken = $null }
        }
        $warn = [System.Collections.Generic.List[string]]::new()
        $res = Get-PbiData -ReportPeriod 'D1' -ConnectionState (Get-PbiTestConnection) -SkippedWarnings $warn -Now (Get-PbiTestNow)
        $res.WorkspaceMapComplete | Should -BeTrue
        @($warn).Count | Should -Be 0
    }

    It 'Rejects a MaxGroupPages of 0, which would report every run as truncated' {
        # Parameter METADATA only: calling with 0 would exercise exactly the state the guard
        # prevents, and the assertion has to survive the guard being the thing under test.
        $p = (Get-Command Get-PbiData).Parameters['MaxGroupPages']
        $r = @($p.Attributes | Where-Object { $_ -is [System.Management.Automation.ValidateRangeAttribute] })
        $r.Count | Should -Be 1
        $r[0].MinRange | Should -Be 1
    }
}

Describe 'Get-PbiData -- truncation keeps presence but never proves absence' {
    BeforeAll {
        Mock Write-Log      -ModuleName PbiActivityCollection {}
        Mock Write-Host     -ModuleName PbiActivityCollection {}
        Mock Write-Progress -ModuleName PbiActivityCollection {}
        Mock Get-PbiAccessToken -ModuleName PbiActivityCollection { 'tok-1' }
        Mock Invoke-PbiAdminRest -ModuleName PbiActivityCollection {
            param($AccessToken, $Uri, $MaxRetries)
            if ($Uri -match 'capacities') { return [pscustomobject]@{ value = @() } }
            if ($Uri -match 'groups')     { return [pscustomobject]@{ value = @() } }
            if ($Uri -match '2026-09-01') { throw 'PBI_RATE_LIMIT_EXHAUSTED: Power BI admin API still returning HTTP 429 after 4 retry attempt(s)' }
            return [pscustomobject]@{
                activityEventEntities = @([pscustomobject]@{ UserId = 'day1@t.com'; Activity = 'ViewReport'; WorkspaceId = 'ws-f64' })
                continuationToken = $null
            }
        }
        $script:PbiThrottleWarn = [System.Collections.Generic.List[string]]::new()
        $script:PbiThrottle = Get-PbiData -ReportPeriod 'D2' `
            -ConnectionState (Get-PbiTestConnection) -SkippedWarnings $script:PbiThrottleWarn -Now (Get-PbiTestNow)
    }

    It 'Marks the log incomplete but still loaded when the rate limit is exhausted mid-window' {
        $script:PbiThrottle.PbiActivityLoaded | Should -BeTrue
        $script:PbiThrottle.PbiActivityComplete | Should -BeFalse
    }

    It 'Keeps the rows collected before the throttle' {
        # The window touches three dates (08-30, 08-31, 09-01); the mock throws only on
        # 09-01, so the first two each contribute one row before the pull stops.
        $script:PbiThrottle.ActivityRowCount | Should -Be 2
        $script:PbiThrottle.PbiActivityProfile.ContainsKey('day1@t.com') | Should -BeTrue
    }

    It 'Counts only the dates that drained every page as READ, never the one it stopped inside' {
        # DayCount is requests MADE (3, the throttled one included); DaysRead is what a card
        # may honestly quote (2). Quoting DayCount on a truncated run would claim a whole day
        # of a day that was only partly read.
        $script:PbiThrottle.DayCount | Should -Be 3
        $script:PbiThrottle.PbiActivityDaysRead | Should -Be 2
    }

    It 'Records exactly one skipped-data warning naming the truncation' {
        @($script:PbiThrottleWarn).Count | Should -Be 1
        $script:PbiThrottleWarn[0] | Should -BeLike '*truncated*'
    }

    It 'Marks the log incomplete when the per-day page backstop trips with a token still pending' {
        Mock Write-Log      -ModuleName PbiActivityCollection {}
        Mock Write-Host     -ModuleName PbiActivityCollection {}
        Mock Write-Progress -ModuleName PbiActivityCollection {}
        Mock Get-PbiAccessToken -ModuleName PbiActivityCollection { 'tok-1' }
        Mock Invoke-PbiAdminRest -ModuleName PbiActivityCollection {
            param($AccessToken, $Uri, $MaxRetries)
            if ($Uri -match 'capacities') { return [pscustomobject]@{ value = @() } }
            if ($Uri -match 'groups')     { return [pscustomobject]@{ value = @() } }
            # Every page still advertises more -- the backstop is the only thing that stops it.
            return [pscustomobject]@{
                activityEventEntities = @([pscustomobject]@{ UserId = 'endless@t.com'; Activity = 'ViewReport'; WorkspaceId = 'ws-f64' })
                continuationToken = 'CTOKEN-NEXT'
                continuationUri   = 'https://api.powerbi.com/v1.0/myorg/admin/activityevents?continuationToken=%27CTOKEN-NEXT%27'
            }
        }
        $warn = [System.Collections.Generic.List[string]]::new()
        $res = Get-PbiData -ReportPeriod 'D2' -ConnectionState (Get-PbiTestConnection) -SkippedWarnings $warn -Now (Get-PbiTestNow) -MaxPagesPerDay 1
        $res.PbiActivityComplete | Should -BeFalse
        $res.PbiActivityLoaded | Should -BeTrue -Because 'presence stays usable even when absence cannot be proved'
        $res.ActivityRowCount | Should -Be 1
        @($warn).Count | Should -Be 1
        $warn[0] | Should -BeLike '*backstop*'
    }

    It 'Leaves the log complete when the same shape drains its continuation (control)' {
        Mock Write-Log      -ModuleName PbiActivityCollection {}
        Mock Write-Host     -ModuleName PbiActivityCollection {}
        Mock Write-Progress -ModuleName PbiActivityCollection {}
        Mock Get-PbiAccessToken -ModuleName PbiActivityCollection { 'tok-1' }
        Mock Invoke-PbiAdminRest -ModuleName PbiActivityCollection {
            param($AccessToken, $Uri, $MaxRetries)
            if ($Uri -match 'capacities') { return [pscustomobject]@{ value = @() } }
            if ($Uri -match 'groups')     { return [pscustomobject]@{ value = @() } }
            return [pscustomobject]@{
                activityEventEntities = @([pscustomobject]@{ UserId = 'endless@t.com'; Activity = 'ViewReport'; WorkspaceId = 'ws-f64' })
                continuationToken = $null
            }
        }
        $res = Get-PbiData -ReportPeriod 'D2' -ConnectionState (Get-PbiTestConnection) -Now (Get-PbiTestNow) -MaxPagesPerDay 1
        $res.PbiActivityComplete | Should -BeTrue
    }

    It 'Soft-fails the whole collection when an unexpected error escapes the day loop' {
        Mock Write-Log      -ModuleName PbiActivityCollection {}
        Mock Write-Host     -ModuleName PbiActivityCollection {}
        Mock Write-Progress -ModuleName PbiActivityCollection {}
        Mock Get-PbiAccessToken -ModuleName PbiActivityCollection { 'tok-1' }
        Mock Invoke-PbiAdminRest -ModuleName PbiActivityCollection {
            param($AccessToken, $Uri, $MaxRetries)
            if ($Uri -match 'capacities') { return [pscustomobject]@{ value = @() } }
            if ($Uri -match 'groups')     { return [pscustomobject]@{ value = @() } }
            throw 'the socket closed unexpectedly'
        }
        $warn = [System.Collections.Generic.List[string]]::new()
        # $script:-scoped for the same child-scope reason as the accumulator test above.
        $script:PbiHardErrRes = $null
        { $script:PbiHardErrRes = Get-PbiData -ReportPeriod 'D2' -ConnectionState (Get-PbiTestConnection) -SkippedWarnings $warn -Now (Get-PbiTestNow) } | Should -Not -Throw
        $script:PbiHardErrRes.SkipReason | Should -Be 'error'
        $script:PbiHardErrRes.PbiActivityLoaded | Should -BeFalse
        @($warn).Count | Should -Be 1
    }
}

Describe 'Get-PbiData -- workspace list paging' {
    BeforeAll {
        Mock Write-Log      -ModuleName PbiActivityCollection {}
        Mock Write-Host     -ModuleName PbiActivityCollection {}
        Mock Write-Progress -ModuleName PbiActivityCollection {}
        Mock Get-PbiAccessToken -ModuleName PbiActivityCollection { 'tok-1' }
        Mock Invoke-PbiAdminRest -ModuleName PbiActivityCollection {
            param($AccessToken, $Uri, $MaxRetries)
            if ($Uri -match 'capacities') { return [pscustomobject]@{ value = @() } }
            if ($Uri -match 'groups') {
                if ($Uri -match '\$skip=5000') {
                    return [pscustomobject]@{ value = @(@{ id = 'ws-last'; name = 'Last'; isOnDedicatedCapacity = $false }) }
                }
                $page = New-Object object[] 5000
                for ($i = 0; $i -lt 5000; $i++) { $page[$i] = @{ id = "ws-$i"; name = "W$i"; isOnDedicatedCapacity = $false } }
                return [pscustomobject]@{ value = $page }
            }
            return [pscustomobject]@{ activityEventEntities = @(); continuationToken = $null }
        }
        $script:PbiPaged = Get-PbiData -ReportPeriod 'D1' -ConnectionState (Get-PbiTestConnection) -Now (Get-PbiTestNow)
    }

    It 'Maps every workspace across both pages' {
        $script:PbiPaged.WorkspaceMap.Count | Should -Be 5001
        $script:PbiPaged.WorkspaceMap.ContainsKey('ws-last') | Should -BeTrue
    }

    It 'Makes exactly two workspace requests and stops on the short page' {
        Should -Invoke Invoke-PbiAdminRest -ModuleName PbiActivityCollection -Times 2 -Exactly -ParameterFilter { $Uri -match 'groups' } -Scope Describe
    }

    It 'Sends the mandatory $top and offsets the second page with $skip=5000' {
        Should -Invoke Invoke-PbiAdminRest -ModuleName PbiActivityCollection -Times 1 -Exactly -ParameterFilter { $Uri -match '\$top=5000' -and $Uri -match '\$skip=5000' } -Scope Describe
        Should -Invoke Invoke-PbiAdminRest -ModuleName PbiActivityCollection -Times 1 -Exactly -ParameterFilter { $Uri -match '\$top=5000' -and $Uri -notmatch '\$skip' } -Scope Describe
    }
}

Describe 'Get-PbiData -- $expand=datasets builds the dataset map (PR C)' {
    BeforeAll {
        Mock Write-Log      -ModuleName PbiActivityCollection {}
        Mock Write-Host     -ModuleName PbiActivityCollection {}
        Mock Write-Progress -ModuleName PbiActivityCollection {}
        Mock Get-PbiAccessToken -ModuleName PbiActivityCollection { 'tok-1' }
        # The groups page goes through ConvertFrom-Json so the rows are PSCustomObject, the
        # shape the live API hands the helper -- a fixture built as hashtables would let a
        # bare ".datasets" read pass that fails on the real response.
        $script:PbiDsGroupsJson = @'
{ "value": [
  { "id": "ws-a",   "name": "Alpha",    "type": "Workspace", "isOnDedicatedCapacity": true,  "capacityId": "cap-f64",
    "datasets": [ { "id": "ds-1", "name": "Model 1" }, { "id": "ds-2", "name": "Model 2" }, { "id": "ds-dup", "name": "Twice" }, { "id": "   " } ] },
  { "id": "ws-b",   "name": "Beta",     "type": "Workspace", "isOnDedicatedCapacity": false, "capacityId": "",
    "datasets": [ { "id": "ds-3" }, { "id": "DS-3" } ] },
  { "id": "ws-c",   "name": "NoModels", "type": "Workspace", "isOnDedicatedCapacity": true,  "capacityId": "cap-f64" },
  { "id": "ws-ppu", "name": "PpuSpace", "type": "Workspace", "isOnDedicatedCapacity": true,  "capacityId": "cap-ppu",
    "datasets": [ { "id": "ds-dup" }, { "id": "ds-p" } ] }
] }
'@
        Mock Invoke-PbiAdminRest -ModuleName PbiActivityCollection {
            param($AccessToken, $Uri, $MaxRetries)
            if ($Uri -match 'capacities') {
                return [pscustomobject]@{ value = @(
                    [pscustomobject]@{ id = 'cap-f64'; displayName = 'Finance F64'; sku = 'F64'; state = 'Active' }
                    [pscustomobject]@{ id = 'cap-ppu'; displayName = 'PPU pool';    sku = 'PPU'; state = 'Active' }
                ) }
            }
            if ($Uri -match 'groups') { return ($script:PbiDsGroupsJson | ConvertFrom-Json) }
            # A D1 window from 12:00Z touches two dates; only the second carries rows, so
            # the per-user counts below are one view each, not one per date request.
            if ($Uri -notmatch '2026-09-01') { return [pscustomobject]@{ activityEventEntities = @(); continuationToken = $null; continuationUri = $null } }
            return [pscustomobject]@{
                activityEventEntities = @(
                    [pscustomobject]@{ UserId = 'viewer@t.com'; Activity = 'ViewReport';    WorkspaceId = 'ws-a'; DatasetId = 'ds-1';   CreationTime = '2026-09-01T09:00:00Z' }
                    [pscustomobject]@{ UserId = 'dup@t.com';    Activity = 'ViewReport';    WorkspaceId = 'ws-a'; DatasetId = 'ds-dup'; CreationTime = '2026-09-01T09:01:00Z' }
                    [pscustomobject]@{ UserId = 'dash@t.com';   Activity = 'ViewDashboard'; WorkspaceId = 'ws-a';                       CreationTime = '2026-09-01T09:02:00Z' }
                )
                continuationToken = $null
                continuationUri   = $null
            }
        }
        $script:PbiDs = Get-PbiData -ReportPeriod 'D1' -ConnectionState (Get-PbiTestConnection) -Now (Get-PbiTestNow)
    }

    It 'Sends $expand=datasets on the groups request (and on no other request)' {
        Should -Invoke Invoke-PbiAdminRest -ModuleName PbiActivityCollection -Times 1 -Exactly -ParameterFilter { $Uri -match 'groups' -and $Uri -match '\$top=5000' -and $Uri -match '&\$expand=datasets' } -Scope Describe
        Should -Invoke Invoke-PbiAdminRest -ModuleName PbiActivityCollection -Times 0 -Exactly -ParameterFilter { $Uri -notmatch 'groups' -and $Uri -match 'expand' } -Scope Describe
    }

    It 'Maps each inline dataset id to its hosting workspace, skipping a blank id' {
        $script:PbiDs.PbiActivityLoaded | Should -BeTrue
        $script:PbiDs.DatasetMap | Should -BeOfType [hashtable]
        $script:PbiDs.DatasetMap.Count | Should -Be 5
        $script:PbiDs.DatasetMap['ds-1'] | Should -Be 'ws-a'
        $script:PbiDs.DatasetMap['ds-2'] | Should -Be 'ws-a'
        $script:PbiDs.DatasetMap['ds-3'] | Should -Be 'ws-b'
        $script:PbiDs.DatasetMap['ds-p'] | Should -Be 'ws-ppu'
        $script:PbiDs.DatasetMap.ContainsKey('DS-1') | Should -BeTrue -Because 'the map is OrdinalIgnoreCase'
    }

    It 'A workspace row without a datasets key contributes nothing and does not throw' {
        $script:PbiDs.WorkspaceMap.ContainsKey('ws-c') | Should -BeTrue
        @($script:PbiDs.DatasetMap.Values | Where-Object { $_ -eq 'ws-c' }).Count | Should -Be 0
        $script:PbiDs.SkipReason | Should -Be ''
    }

    It 'The same id twice under the SAME workspace is a no-op' {
        $script:PbiDs.DatasetMap['ds-3'] | Should -Be 'ws-b'
    }

    It 'DUPLICATE GUARD: an id under two DIFFERENT workspaces becomes the blank ambiguous marker' {
        # MUTANT c1: last-writer-wins (drop the ContainsKey guard) -> ds-dup reads ws-ppu and
        # the resolver below reports DatasetPpu for a model nobody could place.
        $script:PbiDs.DatasetMap.ContainsKey('ds-dup') | Should -BeTrue
        $script:PbiDs.DatasetMap['ds-dup'] | Should -BeExactly ''
    }

    It 'End to end: the resolver confirms the traced model, gaps the ambiguous one, and never blocks on either' {
        $ok = Resolve-PbiViewerEligibility -UserProfile $script:PbiDs.PbiActivityProfile['viewer@t.com'] -WorkspaceMap $script:PbiDs.WorkspaceMap -DatasetMap $script:PbiDs.DatasetMap
        $ok.CanUseFree | Should -BeTrue
        $ok.SemanticModelConfirmed | Should -BeTrue
        $ok.UnresolvedDatasetCount | Should -Be 0

        $dup = Resolve-PbiViewerEligibility -UserProfile $script:PbiDs.PbiActivityProfile['dup@t.com'] -WorkspaceMap $script:PbiDs.WorkspaceMap -DatasetMap $script:PbiDs.DatasetMap
        $dup.CanUseFree | Should -BeTrue
        $dup.BlockerCode | Should -Not -Be 'DatasetPpu' -Because 'ambiguity is an evidence gap, not a PPU verdict'
        $dup.SemanticModelConfirmed | Should -BeFalse
        $dup.UnresolvedDatasetCount | Should -Be 1

        $dash = Resolve-PbiViewerEligibility -UserProfile $script:PbiDs.PbiActivityProfile['dash@t.com'] -WorkspaceMap $script:PbiDs.WorkspaceMap -DatasetMap $script:PbiDs.DatasetMap
        $dash.CanUseFree | Should -BeTrue
        $dash.SemanticModelConfirmed | Should -BeFalse -Because 'a dashboard view records no model'
        $dash.UnresolvedDatasetCount | Should -Be 1
    }

    It 'Reports the dataset count on the completion line' {
        Should -Invoke Write-Log -ModuleName PbiActivityCollection -Scope Describe -ParameterFilter { $Message -like 'Power BI activity: *4 workspace(s), 5 dataset(s) via $expand=datasets*' }
    }
}

Describe 'Get-PbiData -- the workspace map records the group TYPE' {
    # Learn, Admin - Groups GetGroupsAsAdmin (GroupType): AdminWorkspace | PersonalGroup
    # ("My workspace") | Personal (SharePoint/OneDrive integration) | Group (v1 shared) |
    # Workspace (shared). Only the last two carry content shared with other people, which is
    # the only kind that can prove an unlicensed-consumption fact.
    BeforeAll {
        Mock Write-Log      -ModuleName PbiActivityCollection {}
        Mock Write-Host     -ModuleName PbiActivityCollection {}
        Mock Write-Progress -ModuleName PbiActivityCollection {}
        Mock Get-PbiAccessToken -ModuleName PbiActivityCollection { 'tok-1' }
        Mock Invoke-PbiAdminRest -ModuleName PbiActivityCollection {
            param($AccessToken, $Uri, $MaxRetries)
            if ($Uri -match 'capacities') { return [pscustomobject]@{ value = @() } }
            if ($Uri -match 'groups') {
                return [pscustomobject]@{ value = @(
                    [pscustomobject]@{ id = 'ws-shared';   name = 'Shared';   type = 'Workspace';      isOnDedicatedCapacity = $false }
                    [pscustomobject]@{ id = 'ws-v1';       name = 'V1Group';  type = 'Group';          isOnDedicatedCapacity = $false }
                    [pscustomobject]@{ id = 'ws-personal'; name = 'Mine';     type = 'PersonalGroup';  isOnDedicatedCapacity = $false }
                    [pscustomobject]@{ id = 'ws-sp';       name = 'SpSite';   type = 'Personal';       isOnDedicatedCapacity = $false }
                    [pscustomobject]@{ id = 'ws-admin';    name = 'AdminWs';  type = 'AdminWorkspace'; isOnDedicatedCapacity = $false }
                    [pscustomobject]@{ id = 'ws-blank';    name = 'Blank';    type = '';               isOnDedicatedCapacity = $false }
                    [pscustomobject]@{ id = 'ws-absent';   name = 'NoType';                            isOnDedicatedCapacity = $false }
                    [pscustomobject]@{ id = 'ws-lower';    name = 'Lower';    type = 'workspace';      isOnDedicatedCapacity = $false }
                ) }
            }
            return [pscustomobject]@{ activityEventEntities = @(); continuationToken = $null }
        }
        $script:PbiTypeMap = (Get-PbiData -ReportPeriod 'D1' -ConnectionState (Get-PbiTestConnection) -Now (Get-PbiTestNow)).WorkspaceMap
    }

    It 'Stores the type verbatim' {
        $script:PbiTypeMap['ws-shared'].Type   | Should -BeExactly 'Workspace'
        $script:PbiTypeMap['ws-personal'].Type | Should -BeExactly 'PersonalGroup'
        $script:PbiTypeMap['ws-blank'].Type    | Should -BeExactly ''
        $script:PbiTypeMap['ws-absent'].Type   | Should -BeExactly ''
    }

    It 'Marks Workspace and Group as shared' {
        $script:PbiTypeMap['ws-shared'].IsShared | Should -BeTrue
        $script:PbiTypeMap['ws-v1'].IsShared     | Should -BeTrue
    }

    It 'Matches the type case-insensitively' {
        $script:PbiTypeMap['ws-lower'].IsShared | Should -BeTrue
    }

    It 'Marks personal, SharePoint-integration and admin workspaces as NOT shared' {
        $script:PbiTypeMap['ws-personal'].IsShared | Should -BeFalse
        $script:PbiTypeMap['ws-sp'].IsShared       | Should -BeFalse
        $script:PbiTypeMap['ws-admin'].IsShared    | Should -BeFalse
    }

    It 'Fails CLOSED on a blank or absent type' {
        # IsShared feeds an ACCUSING consumer, so a workspace the API did not describe must
        # read as not-shared. The opposite default would convict on missing data (274).
        $script:PbiTypeMap['ws-blank'].IsShared  | Should -BeFalse
        $script:PbiTypeMap['ws-absent'].IsShared | Should -BeFalse
    }

    It 'Leaves every pre-existing map key in place' {
        $ws = $script:PbiTypeMap['ws-shared']
        foreach ($k in @('Name','CapacityId','Sku','CapacityState','AllowsFreeViewers','IsPpu','IsTrial','IsUnresolvedCapacity')) {
            $ws.ContainsKey($k) | Should -BeTrue -Because "the map contract is additive, $k must survive"
        }
    }
}

Describe 'Get-PbiSharedConsumptionFacts' {
    BeforeAll {
        # One workspace per outcome the rule has to distinguish.
        $script:PbiFactsMap = @{
            'ws-shared'   = @{ Name = 'Finance';  Type = 'Workspace';     IsShared = $true;  AllowsFreeViewers = $false; IsUnresolvedCapacity = $false; IsPpu = $false }
            'ws-f64'      = @{ Name = 'BigCap';   Type = 'Workspace';     IsShared = $true;  AllowsFreeViewers = $true;  IsUnresolvedCapacity = $false; IsPpu = $false }
            'ws-ppu'      = @{ Name = 'PpuSpace'; Type = 'Workspace';     IsShared = $true;  AllowsFreeViewers = $false; IsUnresolvedCapacity = $false; IsPpu = $true }
            'ws-personal' = @{ Name = 'Mine';     Type = 'PersonalGroup'; IsShared = $false; AllowsFreeViewers = $false; IsUnresolvedCapacity = $false; IsPpu = $false }
            'ws-unres'    = @{ Name = 'Unknown';  Type = 'Workspace';     IsShared = $true;  AllowsFreeViewers = $false; IsUnresolvedCapacity = $true;  IsPpu = $false }
        }
        # -Ids are the VIEWED workspaces, -AuthorIds the authored ones and -OtherIds the ones
        # seen only on a workspace-administration or unrecognised operation. AllWorkspaceIds
        # carries all three, exactly as the collector fills it, so a test that asserts the
        # helper ignores the other-class ids has a set to prove it from.
        function script:New-PbiFactsProfile {
            param(
                [string[]]$Ids,
                [string[]]$AuthorIds = @(),
                [string[]]$OtherIds = @(),
                [int]$ViewerEvents = 0,
                [int]$AuthorEvents = 0,
                # Finding 34: the workspaces carrying a CONFIRMED consumption event. Omitted,
                # every viewed and authored id is confirmed, which is what the reducer writes
                # for a log of ordinary rows. Pass a list (or an empty one) to say otherwise.
                [string[]]$ConfirmedIds
            )
            # Three explicit constructors, never a shared scriptblock: a scriptblock defined
            # in a Pester BeforeAll and invoked inside a script: function resolves variables
            # unreliably (the repo's own note in SummaryEngine.psm1), and here it returned
            # $null for every set.
            $viewed   = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            $authored = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            $all      = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            foreach ($i in $Ids)       { [void]$viewed.Add($i);   [void]$all.Add("$i".Trim()) }
            foreach ($i in $AuthorIds) { [void]$authored.Add($i); [void]$all.Add("$i".Trim()) }
            foreach ($i in $OtherIds)  { [void]$all.Add("$i".Trim()) }
            $confirmedSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            if ($PSBoundParameters.ContainsKey('ConfirmedIds')) { foreach ($i in $ConfirmedIds) { [void]$confirmedSet.Add($i) } }
            else { foreach ($i in @($Ids) + @($AuthorIds)) { if ($null -ne $i) { [void]$confirmedSet.Add($i) } } }
            return @{
                ConfirmedWorkspaceIds = $confirmedSet
                ViewedWorkspaceIds = $viewed
                ViewerWorkspaceIds = $viewed
                AuthorWorkspaceIds = $authored
                AllWorkspaceIds    = $all
                ViewerEventCount   = $ViewerEvents
                AuthorEventCount   = $AuthorEvents
            }
        }
    }

    It 'Partitions every touched workspace into exactly one bucket' {
        $p = New-PbiFactsProfile -Ids @('ws-shared', 'ws-f64', 'ws-ppu', 'ws-personal', 'ws-unres', 'ws-never-seen')
        $f = Get-PbiSharedConsumptionFacts -UserProfile $p -WorkspaceMap $script:PbiFactsMap

        # Shared + non-free + resolved: the only positive licensing fact. PPU counts, because
        # PPU content requires a PPU licence from EVERY consumer -- it is not free-viewable.
        $f.SharedWorkspaceCount | Should -Be 2
        # MUTANT m1: drop the "-not AllowsFreeViewers" term -> ws-f64 joins Shared and this
        # count reads 3 while FreeCapacityWorkspaceCount reads 0.
        $f.FreeCapacityWorkspaceCount | Should -Be 1
        # MUTANT m2: drop the IsShared term -> ws-personal joins Shared and this reads 0.
        $f.PersonalWorkspaceCount | Should -Be 1
        # MUTANT m3: count an unresolved capacity as shared -> this reads 1, Shared reads 3.
        # An id the inventory never listed and a capacity the admin API did not return are
        # the same class of ignorance and must never carry an accusation.
        $f.UnmappedWorkspaceCount | Should -Be 2

        $sum = $f.SharedWorkspaceCount + $f.FreeCapacityWorkspaceCount + $f.PersonalWorkspaceCount + $f.UnmappedWorkspaceCount
        $sum | Should -Be 6 -Because 'the four buckets partition the consumption set exactly'
    }

    It 'Partitions the VIEWER-union-AUTHOR set, counting a both-viewed-and-authored workspace once' {
        # The union is de-duplicated on the trimmed id case-insensitively. Without that, a
        # workspace this account both viewed and authored in would be counted twice and the
        # card's "N workspaces" figure would overstate the breach.
        $p = New-PbiFactsProfile -Ids @('ws-shared', 'ws-f64') -AuthorIds @('WS-SHARED', 'ws-ppu')
        $f = Get-PbiSharedConsumptionFacts -UserProfile $p -WorkspaceMap $script:PbiFactsMap
        $f.SharedWorkspaceCount | Should -Be 2 -Because 'ws-shared and ws-ppu, with ws-shared counted once'
        $f.FreeCapacityWorkspaceCount | Should -Be 1
        ($f.SharedWorkspaceCount + $f.FreeCapacityWorkspaceCount + $f.PersonalWorkspaceCount + $f.UnmappedWorkspaceCount) |
            Should -Be 3 -Because 'three DISTINCT workspaces were consumed'
        $f.HasViewerConsumption | Should -BeTrue
        $f.HasAuthorConsumption | Should -BeTrue
    }

    It 'Never accuses on a workspace seen only through an admin or unrecognised operation' {
        # Defect (b): AllWorkspaceIds carries the workspace of EVERY operation class, so a
        # single workspace-administration event in a shared workspace used to stand up a
        # licensing breach on its own.
        # MUTANT m4: compute over AllWorkspaceIds instead of the viewer/author union -> the
        # shared count reads 1 and the whole finding fires on non-consumption evidence.
        $p = New-PbiFactsProfile -Ids @() -OtherIds @('ws-shared')
        $f = Get-PbiSharedConsumptionFacts -UserProfile $p -WorkspaceMap $script:PbiFactsMap
        @($p.AllWorkspaceIds).Count | Should -Be 1 -Because 'the id IS in the touched-everything set, or this proves nothing'
        $f.SharedWorkspaceCount | Should -Be 0
        @($f.SharedWorkspaceNames).Count | Should -Be 0
        $f.HasViewerConsumption | Should -BeFalse
        $f.HasAuthorConsumption | Should -BeFalse
        # CONTROL: the SAME id reached through a view is the accusation it always was.
        (Get-PbiSharedConsumptionFacts -UserProfile (New-PbiFactsProfile -Ids @('ws-shared')) -WorkspaceMap $script:PbiFactsMap).SharedWorkspaceCount |
            Should -Be 1
    }

    It 'Reports ConsumptionEventCount as viewer plus author events, not every row' {
        $p = New-PbiFactsProfile -Ids @('ws-shared') -ViewerEvents 3 -AuthorEvents 2
        (Get-PbiSharedConsumptionFacts -UserProfile $p -WorkspaceMap $script:PbiFactsMap).ConsumptionEventCount |
            Should -Be 5
        # An absent counter reads 0 rather than throwing: a profile from an older collector,
        # or one a caller hand-shaped, must not take the whole assessment down with it.
        { $script:PbiFactsNoCounters = Get-PbiSharedConsumptionFacts -UserProfile @{ ViewerWorkspaceIds = @('ws-shared') } -WorkspaceMap $script:PbiFactsMap } |
            Should -Not -Throw
        $script:PbiFactsNoCounters.ConsumptionEventCount | Should -Be 0
        $script:PbiFactsNoCounters.SharedWorkspaceCount | Should -Be 1 -Because 'the workspace rule does not depend on the counters'
    }

    It 'Reports the consumption count even when no workspace id was readable' {
        # Set before the id checks, so an account with real viewer events whose rows carried
        # no WorkspaceId reports the count it had rather than a fabricated zero.
        $f = Get-PbiSharedConsumptionFacts -UserProfile (New-PbiFactsProfile -Ids @() -ViewerEvents 4) -WorkspaceMap $script:PbiFactsMap
        $f.ConsumptionEventCount | Should -Be 4
        $f.SharedWorkspaceCount | Should -Be 0
    }

    It 'Applies the AUTHOR rule to authored workspaces and the VIEWER rule to viewed ones' {
        # A8 finding 2. Learn's service-features-license-type table gives Fabric (Free) no
        # create, publish, share or edit right in a shared workspace on ANY capacity: F64+
        # and Premium P buy free CONSUMPTION for the readers, never authoring for the writer.
        # So AllowsFreeViewers is a term of the viewer rule ONLY. Before the split, an
        # unlicensed account publishing into an F64 workspace was silently compliant.
        # MUTANT m5: apply the viewer rule to authors (put AllowsFreeViewers back in front of
        # the author leg) -> the author case reads SharedWorkspaceCount 0,
        # AuthorOnFreeCapacityCount 0 and FreeCapacityWorkspaceCount 1.
        $author = Get-PbiSharedConsumptionFacts -UserProfile (New-PbiFactsProfile -Ids @() -AuthorIds @('ws-f64')) -WorkspaceMap $script:PbiFactsMap
        $author.SharedWorkspaceCount | Should -Be 1
        $author.AuthorOnFreeCapacityCount | Should -Be 1 -Because 'the author rule alone admitted it'
        $author.FreeCapacityWorkspaceCount | Should -Be 0 -Because 'that counter is VIEWER workspaces excluded because Free suffices'
        $author.HasAuthorConsumption | Should -BeTrue
        $author.HasViewerConsumption | Should -BeFalse
        $author.SharedWorkspaceNames | Should -Contain 'BigCap'

        # CONTROL, and the whole reason the two rules are separate: the SAME workspace
        # reached by a VIEW is exactly what a free licence is allowed to do.
        $viewer = Get-PbiSharedConsumptionFacts -UserProfile (New-PbiFactsProfile -Ids @('ws-f64')) -WorkspaceMap $script:PbiFactsMap
        $viewer.SharedWorkspaceCount | Should -Be 0
        $viewer.AuthorOnFreeCapacityCount | Should -Be 0
        $viewer.FreeCapacityWorkspaceCount | Should -Be 1
        @($viewer.SharedWorkspaceNames).Count | Should -Be 0
    }

    It 'Partitions exactly, per set, with the author rule in play' {
        # The four buckets still sum to the distinct workspaces consumed. That only holds
        # because the two rules cannot both claim one id: a free-viewable shared workspace
        # goes to Shared when the account authored in it and to FreeCapacity when it only
        # viewed, never to both.
        $p = New-PbiFactsProfile -Ids @('ws-f64', 'ws-shared', 'ws-personal', 'ws-unres', 'ws-nowhere') -AuthorIds @('ws-ppu', 'ws-f64b')
        $map = @{} + $script:PbiFactsMap
        $map['ws-f64b'] = @{ Name = 'BigCap2'; Type = 'Workspace'; IsShared = $true; AllowsFreeViewers = $true; IsUnresolvedCapacity = $false; IsPpu = $false }
        $f = Get-PbiSharedConsumptionFacts -UserProfile $p -WorkspaceMap $map

        # ws-shared (viewer, not free), ws-ppu (author) and ws-f64b (author on free capacity).
        $f.SharedWorkspaceCount | Should -Be 3
        $f.AuthorOnFreeCapacityCount | Should -Be 1 -Because 'only ws-f64b needed the author rule to get in'
        $f.FreeCapacityWorkspaceCount | Should -Be 1 -Because 'ws-f64 was only viewed'
        $f.PersonalWorkspaceCount | Should -Be 1
        $f.UnmappedWorkspaceCount | Should -Be 2 -Because 'ws-unres and ws-nowhere are the same class of ignorance'
        ($f.SharedWorkspaceCount + $f.FreeCapacityWorkspaceCount + $f.PersonalWorkspaceCount + $f.UnmappedWorkspaceCount) |
            Should -Be 7 -Because 'seven distinct workspaces were consumed and each lands in exactly one bucket'
        # AuthorOnFreeCapacityCount is a QUALIFIER on the Shared bucket, never a fifth
        # bucket -- so it must never be added into the partition sum above.
        $f.AuthorOnFreeCapacityCount | Should -BeLessOrEqual $f.SharedWorkspaceCount
    }

    It 'Raises HasPpuConsumption for a PPU workspace reached as a viewer OR as an author' {
        # A8 finding 1. PPU content requires a PPU licence from EVERY consumer (Learn,
        # service-premium-per-user-faq), so the caller must be able to tell that shape apart
        # and cost it at PPU -- prescribing Pro there names the wrong product and understates
        # the bill. Both roles raise it, because both are consumers.
        # MUTANT m6: read IsPpu from the map only on the viewer leg -> the author case reads
        # HasPpuConsumption false and 177 quotes Pro for PPU content.
        foreach ($case in @(@{ V = @('ws-ppu'); A = @() }, @{ V = @(); A = @('ws-ppu') })) {
            $f = Get-PbiSharedConsumptionFacts -UserProfile (New-PbiFactsProfile -Ids $case.V -AuthorIds $case.A) -WorkspaceMap $script:PbiFactsMap
            $f.SharedWorkspaceCount | Should -Be 1
            $f.HasPpuConsumption | Should -BeTrue -Because 'a PPU workspace is free-viewable by nobody, whichever way it was reached'
        }
        # CONTROLS: every other counted shape leaves the flag alone, so the caller's PPU
        # branch cannot fire on a plain shared or free-capacity-author workspace.
        (Get-PbiSharedConsumptionFacts -UserProfile (New-PbiFactsProfile -Ids @('ws-shared')) -WorkspaceMap $script:PbiFactsMap).HasPpuConsumption |
            Should -BeFalse
        (Get-PbiSharedConsumptionFacts -UserProfile (New-PbiFactsProfile -Ids @() -AuthorIds @('ws-f64')) -WorkspaceMap $script:PbiFactsMap).HasPpuConsumption |
            Should -BeFalse
        # An UNRESOLVED PPU workspace is still an evidence gap first: the flag must not leak
        # out of a bucket the accusation never reached.
        $map = @{ 'ws-x' = @{ Name = 'X'; Type = 'Workspace'; IsShared = $true; AllowsFreeViewers = $false; IsUnresolvedCapacity = $true; IsPpu = $true } }
        $gap = Get-PbiSharedConsumptionFacts -UserProfile (New-PbiFactsProfile -Ids @('ws-x')) -WorkspaceMap $map
        $gap.HasPpuConsumption | Should -BeFalse
        $gap.UnmappedWorkspaceCount | Should -Be 1
    }

    It 'Raises HasViewer / HasAuthor only for a workspace that reached the SHARED bucket' {
        # The flags are about the accusation, not about the sets: an authored personal
        # workspace and a viewed F64 workspace are both fine, and neither may make the card
        # say a licence is owed for that class of use.
        $viewerOnly = Get-PbiSharedConsumptionFacts -UserProfile (New-PbiFactsProfile -Ids @('ws-shared') -AuthorIds @('ws-personal')) -WorkspaceMap $script:PbiFactsMap
        $viewerOnly.SharedWorkspaceCount | Should -Be 1
        $viewerOnly.HasViewerConsumption | Should -BeTrue
        $viewerOnly.HasAuthorConsumption | Should -BeFalse -Because 'the authored workspace is personal, which is no licensing question at all'

        $authorOnly = Get-PbiSharedConsumptionFacts -UserProfile (New-PbiFactsProfile -Ids @('ws-f64') -AuthorIds @('ws-shared')) -WorkspaceMap $script:PbiFactsMap
        $authorOnly.SharedWorkspaceCount | Should -Be 1
        $authorOnly.HasAuthorConsumption | Should -BeTrue
        $authorOnly.HasViewerConsumption | Should -BeFalse -Because 'the viewed workspace is on qualifying capacity, which a free licence may consume'
    }

    It 'Always returns all thirteen contract keys, on every early-exit path too' {
        $expected = @('AuthorOnFreeCapacityCount', 'ConsumptionEventCount', 'FreeCapacityWorkspaceCount',
                      'HasAuthorConsumption', 'HasPpuConsumption', 'HasViewerConsumption',
                      'PersonalWorkspaceCount', 'PpuWorkspaceCount', 'PpuWorkspaceNames', 'SharedWorkspaceCount', 'SharedWorkspaceNames', 'UnconfirmedPpuWorkspaceCount',
                      'UnmappedWorkspaceCount')
        foreach ($f in @(
                (Get-PbiSharedConsumptionFacts -UserProfile $null -WorkspaceMap $script:PbiFactsMap),
                (Get-PbiSharedConsumptionFacts -UserProfile @{} -WorkspaceMap $script:PbiFactsMap),
                (Get-PbiSharedConsumptionFacts -UserProfile (New-PbiFactsProfile -Ids @()) -WorkspaceMap $script:PbiFactsMap),
                (Get-PbiSharedConsumptionFacts -UserProfile (New-PbiFactsProfile -Ids @('ws-shared')) -WorkspaceMap $null),
                (Get-PbiSharedConsumptionFacts -UserProfile (New-PbiFactsProfile -Ids @('ws-shared')) -WorkspaceMap $script:PbiFactsMap))) {
            (@($f.Keys) | Sort-Object) -join ',' | Should -BeExactly ($expected -join ',')
        }
    }

    It 'Counts and names the CONFIRMED Premium Per User workspaces apart from the rest' {
        $f = Get-PbiSharedConsumptionFacts -UserProfile (New-PbiFactsProfile -Ids @('ws-shared', 'ws-ppu', 'ws-f64')) -WorkspaceMap $script:PbiFactsMap
        $f.SharedWorkspaceCount | Should -Be 2
        $f.PpuWorkspaceCount | Should -Be 1
        ($f.PpuWorkspaceNames -join ',') | Should -BeExactly 'PpuSpace'
        ($f.SharedWorkspaceNames -join ',') | Should -BeExactly 'Finance,PpuSpace'
        $unsure = Get-PbiSharedConsumptionFacts -UserProfile (New-PbiFactsProfile -Ids @('ws-shared', 'ws-ppu') -ConfirmedIds @('ws-shared')) -WorkspaceMap $script:PbiFactsMap
        $unsure.PpuWorkspaceCount | Should -Be 0 -Because 'an unconfirmed Premium Per User workspace is counted apart and never named as owed'
        $unsure.PpuWorkspaceNames.Count | Should -Be 0
        $unsure.UnconfirmedPpuWorkspaceCount | Should -Be 1
    }

    It 'Names the shared workspaces it counted, and only those' {
        $p = New-PbiFactsProfile -Ids @('ws-shared', 'ws-f64', 'ws-ppu', 'ws-personal')
        $f = Get-PbiSharedConsumptionFacts -UserProfile $p -WorkspaceMap $script:PbiFactsMap
        @($f.SharedWorkspaceNames).Count | Should -Be 2
        $f.SharedWorkspaceNames | Should -Contain 'Finance'
        $f.SharedWorkspaceNames | Should -Contain 'PpuSpace'
        $f.SharedWorkspaceNames | Should -Not -Contain 'BigCap'
        $f.SharedWorkspaceNames | Should -Not -Contain 'Mine'
    }

    It 'Caps the names at three and sorts them ordinal-ignore-case' {
        # Sorted through StringComparer rather than Sort-Object: a culture-sensitive sort
        # would print a different three names on a different operator's machine.
        $map = @{}
        foreach ($n in @('delta', 'Alpha', 'charlie', 'Bravo', 'echo')) {
            $map["ws-$n"] = @{ Name = $n; Type = 'Workspace'; IsShared = $true; AllowsFreeViewers = $false; IsUnresolvedCapacity = $false }
        }
        $p = New-PbiFactsProfile -Ids @('ws-delta', 'ws-Alpha', 'ws-charlie', 'ws-Bravo', 'ws-echo')
        $f = Get-PbiSharedConsumptionFacts -UserProfile $p -WorkspaceMap $map
        $f.SharedWorkspaceCount | Should -Be 5 -Because 'the cap is on the NAMES shown, never on the count reported'
        @($f.SharedWorkspaceNames).Count | Should -Be 3
        ($f.SharedWorkspaceNames -join ',') | Should -BeExactly 'Alpha,Bravo,charlie'
    }

    It 'Renders a blank workspace name as its id rather than an empty string' {
        $map = @{ 'ws-noname' = @{ Name = '   '; Type = 'Workspace'; IsShared = $true; AllowsFreeViewers = $false; IsUnresolvedCapacity = $false } }
        $f = Get-PbiSharedConsumptionFacts -UserProfile (New-PbiFactsProfile -Ids @('ws-noname')) -WorkspaceMap $map
        $f.SharedWorkspaceNames | Should -Contain 'ws-noname'
    }

    It 'Reads map entries through the property guard, so a partial entry never throws' {
        # An entry built by an older or partial map build carries no IsShared key. Absent
        # reads as $false -- not shared, no accusation.
        $map = @{ 'ws-old' = @{ Name = 'Legacy' } }
        { $script:PbiFactsPartial = Get-PbiSharedConsumptionFacts -UserProfile (New-PbiFactsProfile -Ids @('ws-old')) -WorkspaceMap $map } | Should -Not -Throw
        $f = $script:PbiFactsPartial
        $f.SharedWorkspaceCount | Should -Be 0
        $f.PersonalWorkspaceCount | Should -Be 1
    }

    It 'Returns the all-zero shape for a null profile, a null map and a profile with no ids' {
        # Called per user from a scenario Evaluate block, where a throw is swallowed and the
        # whole assessment silently disappears.
        foreach ($f in @(
                (Get-PbiSharedConsumptionFacts -UserProfile $null -WorkspaceMap $script:PbiFactsMap),
                (Get-PbiSharedConsumptionFacts -UserProfile (New-PbiFactsProfile -Ids @()) -WorkspaceMap $script:PbiFactsMap),
                (Get-PbiSharedConsumptionFacts -UserProfile (New-PbiFactsProfile -Ids @('ws-shared')) -WorkspaceMap $null),
                (Get-PbiSharedConsumptionFacts -UserProfile @{} -WorkspaceMap $script:PbiFactsMap))) {
            $f.SharedWorkspaceCount | Should -Be 0
            $f.PersonalWorkspaceCount | Should -Be 0
            $f.FreeCapacityWorkspaceCount | Should -Be 0
            @($f.SharedWorkspaceNames).Count | Should -Be 0
        }
        # The null-map case is still EVIDENCE-GAP territory, not a clean sheet.
        (Get-PbiSharedConsumptionFacts -UserProfile (New-PbiFactsProfile -Ids @('ws-shared')) -WorkspaceMap $null).UnmappedWorkspaceCount |
            Should -Be 1
    }

    It 'Matches workspace ids case-insensitively and tolerates surrounding whitespace' {
        $f = Get-PbiSharedConsumptionFacts -UserProfile (New-PbiFactsProfile -Ids @('  WS-SHARED  ')) -WorkspaceMap $script:PbiFactsMap
        $f.SharedWorkspaceCount | Should -Be 1
        $f.UnmappedWorkspaceCount | Should -Be 0
    }

    It 'Can never report a shared workspace with a zero consumption count, on a real profile' {
        # 177 prints ConsumptionEventCount in the same breath as "N workspaces on shared
        # capacity", so a positive workspace count beside a zero event count would render a
        # card that contradicts itself ("recorded 0 Power BI events" under a licence
        # accusation). The invariant that prevents it is the collector's: an id only reaches
        # a workspace set from a row that also incremented the matching counter. Pinned over
        # every op class and both statuses, through the REAL producer -- a hand-shaped profile
        # is exactly what could break it, and 177 never sees one.
        $shapes = @(
            @('ViewReport'),
            @('EditReport'),
            @('ViewReport', 'EditReport'),
            @('ViewReport', 'SomeOpThisModuleHasNotLearned'),
            @('EditReport', 'SomeOpThisModuleHasNotLearned'),
            @('SomeOpThisModuleHasNotLearned')
        )
        $map = @{ 'ws-shared' = @{ Name = 'Finance'; Type = 'Workspace'; IsShared = $true; AllowsFreeViewers = $false; IsUnresolvedCapacity = $false } }
        $checked = 0
        foreach ($ops in $shapes) {
            foreach ($status in @($true, $false)) {
                $rows = @($ops | ForEach-Object {
                    [pscustomobject]@{ UserId = 'inv@t.com'; Activity = $_; WorkspaceId = 'ws-shared'; IsSuccess = $status }
                })
                $prof = (ConvertTo-PbiUserProfile -Rows $rows)['inv@t.com']
                $f = Get-PbiSharedConsumptionFacts -UserProfile $prof -WorkspaceMap $map
                if ($f.SharedWorkspaceCount -gt 0) {
                    $f.ConsumptionEventCount | Should -BeGreaterThan 0 -Because "ops=$($ops -join '+') IsSuccess=$status reported a shared workspace"
                }
                $checked++
            }
        }
        $checked | Should -Be 12 -Because 'every op-class / status combination was actually exercised'
        # NON-VACUITY: at least one shape really did report a shared workspace, or the
        # conditional above never ran and this test proves nothing.
        $live = Get-PbiSharedConsumptionFacts -UserProfile (ConvertTo-PbiUserProfile -Rows @(
            [pscustomobject]@{ UserId = 'inv@t.com'; Activity = 'ViewReport'; WorkspaceId = 'ws-shared' }))['inv@t.com'] -WorkspaceMap $map
        $live.SharedWorkspaceCount | Should -Be 1
        $live.ConsumptionEventCount | Should -Be 1
    }

    It 'Runs end to end on a profile and map the collector actually produced' {
        # Real objects, not hand-built shapes: the map's IsShared/AllowsFreeViewers keys and
        # the profile's AllWorkspaceIds set have to line up across both producers.
        $rows = @(
            [pscustomobject]@{ UserId = 'u@t.com'; Activity = 'EditReport'; WorkspaceId = 'ws-a' }
            [pscustomobject]@{ UserId = 'u@t.com'; Activity = 'ViewReport'; WorkspaceId = 'ws-b' }
        )
        $prof = ConvertTo-PbiUserProfile -Rows $rows
        $map = @{
            'ws-a' = @{ Name = 'Alpha'; Type = 'Workspace'; IsShared = $true; AllowsFreeViewers = $false; IsUnresolvedCapacity = $false }
            'ws-b' = @{ Name = 'Beta';  Type = 'Workspace'; IsShared = $true; AllowsFreeViewers = $false; IsUnresolvedCapacity = $false }
        }
        $f = Get-PbiSharedConsumptionFacts -UserProfile $prof['u@t.com'] -WorkspaceMap $map
        $f.SharedWorkspaceCount | Should -Be 2 -Because 'an author op is the same consumption evidence as a view'
        ($f.SharedWorkspaceNames -join ',') | Should -BeExactly 'Alpha,Beta'
    }
}

Describe 'Get-PbiData -- service-principal rows are dropped and reported' {
    BeforeAll {
        function script:Get-PbiPrincipalRunLog {
            param([switch]$WithPrincipal)
            $script:PbiPrincipalLogged = [System.Collections.Generic.List[string]]::new()
            $script:PbiPrincipalDebug = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host     -ModuleName PbiActivityCollection {}
            Mock Write-Progress -ModuleName PbiActivityCollection {}
            Mock Get-PbiAccessToken -ModuleName PbiActivityCollection { 'tok-1' }
            Mock Write-Log -ModuleName PbiActivityCollection {
                param($Message, $Level, $ErrorRecord)
                if ("$Level" -eq 'DEBUG') { [void]$script:PbiPrincipalDebug.Add("$Message") }
                else { [void]$script:PbiPrincipalLogged.Add("$Message") }
            }
            $extra = $WithPrincipal.IsPresent
            Mock Invoke-PbiAdminRest -ModuleName PbiActivityCollection {
                param($AccessToken, $Uri, $MaxRetries)
                if ($Uri -match 'capacities') { return [pscustomobject]@{ value = @() } }
                if ($Uri -match 'groups')     { return [pscustomobject]@{ value = @() } }
                $rows = @([pscustomobject]@{ UserId = 'real@t.com'; Activity = 'ViewReport'; WorkspaceId = 'ws1'; CreationTime = '2026-09-01T09:00:00Z' })
                if ($extra) {
                    $rows += [pscustomobject]@{ UserId = '3f2a1b4c-9d8e-4f10-b1a2-0123456789ab'; Activity = 'ViewReport'; WorkspaceId = 'ws1'; CreationTime = '2026-09-01T09:05:00Z' }
                }
                return [pscustomobject]@{ activityEventEntities = $rows; continuationToken = $null }
            }
            return (Get-PbiData -ReportPeriod 'D1' -ConnectionState (Get-PbiTestConnection) -Now (Get-PbiTestNow))
        }
    }

    It 'Leaves the completion line byte-identical when no principal row was seen' {
        $r = Get-PbiPrincipalRunLog
        $r.PbiActivityProfile.Count | Should -Be 1
        $line = @($script:PbiPrincipalLogged | Where-Object { $_ -like 'Power BI activity: *events over*' })[0]
        $line | Should -BeExactly "Power BI activity: $($r.ActivityRowCount) events over $($r.DayCount) day(s) (2 request(s), $($r.PbiActivityDaysRead) fully read), 1 user(s), 0 workspace(s), 0 dataset(s) via `$expand=datasets, qualifying capacity=False, complete=True, workspace map complete=True"
        @($script:PbiPrincipalDebug).Count | Should -Be 0 -Because 'there is nothing to report when no row was dropped'
    }

    It 'Appends the skipped count to the completion line and logs the detail at DEBUG when one was' {
        $r = Get-PbiPrincipalRunLog -WithPrincipal
        # The row was collected but NOT profiled: rows counted, users unchanged.
        $r.ActivityRowCount | Should -Be 4
        $r.PbiActivityProfile.Count | Should -Be 1
        $r.PbiActivityProfile.ContainsKey('real@t.com') | Should -BeTrue

        $line = @($script:PbiPrincipalLogged | Where-Object { $_ -like 'Power BI activity: *events over*' })[0]
        $line | Should -BeExactly "Power BI activity: $($r.ActivityRowCount) events over $($r.DayCount) day(s) (2 request(s), $($r.PbiActivityDaysRead) fully read), 1 user(s), 0 workspace(s), 0 dataset(s) via `$expand=datasets, qualifying capacity=False, complete=True, workspace map complete=True, 2 service-principal row(s) skipped"
        ($script:PbiPrincipalDebug -join ' ') | Should -Match 'service principal or app object id'
    }

    It 'Never routes a dropped principal row into the SkippedWarnings rollup' {
        # Dropping an app id is the CORRECT behaviour, not a degraded collection: it must not
        # reach the operator's end-of-run warning list. tests/SkippedWarningsGuard.Tests.ps1
        # pins this module at exactly 6 guarded soft-fail exits, and this is not a seventh.
        $warn = [System.Collections.Generic.List[string]]::new()
        $script:PbiPrincipalLogged = [System.Collections.Generic.List[string]]::new()
        Mock Write-Log      -ModuleName PbiActivityCollection {}
        Mock Write-Host     -ModuleName PbiActivityCollection {}
        Mock Write-Progress -ModuleName PbiActivityCollection {}
        Mock Get-PbiAccessToken -ModuleName PbiActivityCollection { 'tok-1' }
        Mock Invoke-PbiAdminRest -ModuleName PbiActivityCollection {
            param($AccessToken, $Uri, $MaxRetries)
            if ($Uri -match 'capacities') { return [pscustomobject]@{ value = @() } }
            if ($Uri -match 'groups')     { return [pscustomobject]@{ value = @() } }
            return [pscustomobject]@{
                activityEventEntities = @([pscustomobject]@{ UserId = '3f2a1b4c-9d8e-4f10-b1a2-0123456789ab'; Activity = 'ViewReport'; WorkspaceId = 'ws1' })
                continuationToken = $null
            }
        }
        $r = Get-PbiData -ReportPeriod 'D1' -ConnectionState (Get-PbiTestConnection) -SkippedWarnings $warn -Now (Get-PbiTestNow)
        @($warn).Count | Should -Be 0
        $r.PbiActivityLoaded | Should -BeTrue
        $r.PbiActivityProfile.Count | Should -Be 0
        $r.ActivityRowCount | Should -Be 2 -Because 'the rows were read; only the profiling drops them'
    }
}

# Audit finding 34 (2026-12-18). 177 reads HasPpuConsumption off Get-PbiSharedConsumptionFacts and prices the remedy from
# it, so the evidence chain is pinned here end to end: raw activity rows -> ConvertTo-PbiUserProfile (the reducer) ->
# Get-PbiSharedConsumptionFacts -> 177's Evaluate block. No profile below is hand-shaped. The account holds Microsoft
# 365 E5 with the Power BI Pro service plan switched off, the shape on which the card used to offer the plan toggle
# alone, at 0.00, whatever the workspace was.
Describe 'Audit finding 34 -- only a successful event in a resolved Premium Per User workspace selects the Premium Per User remedy' {
    BeforeAll {
        $script:f34Root = Join-Path $PSScriptRoot '..'
        $script:f34Sku = Initialize-SkuData -ScriptRoot $script:f34Root
        # The engine loads the scenario the way the audit does (its Evaluate block is typed on [UserContext]).
        Import-Module (Join-Path $script:f34Root 'modules' 'ScenarioEngine.psm1') -Force -DisableNameChecking
        $script:f34Def = @(Import-Scenarios -Path (Join-Path $script:f34Root 'scenarios') | Where-Object { $_.Tag -eq 'PBI_UNLICENSED_CONSUMER' })[0]
        $script:f34Upn = 'viewer@contoso.com'
        $script:f34Addon = [math]::Round([decimal](Get-SkuMonthlyPrice 'PBI_PREMIUM_PER_USER_ADDON') * 12, 2)

        function script:New-F34Row {
            param([string]$WorkspaceId, [string]$Activity = 'ViewReport', [object]$IsSuccess)
            $row = [pscustomobject]@{ UserId = $script:f34Upn; Activity = $Activity; WorkspaceId = $WorkspaceId; CreationTime = '2026-12-01T10:00:00Z' }
            if ($PSBoundParameters.ContainsKey('IsSuccess')) { $row | Add-Member -NotePropertyName 'IsSuccess' -NotePropertyValue $IsSuccess -Force }
            return $row
        }
        # Entries with the keys Get-PbiData writes: Premium Per User is dedicated with the SKU 'PPU'; shared capacity
        # has no capacity, SKU or state.
        function script:New-F34Ws {
            param([string]$Name, [switch]$Ppu, [switch]$Unresolved)
            return @{ Name = $Name; CapacityId = $(if ($Ppu) { 'cap-ppu' } else { '' }); Sku = $(if ($Ppu -and -not $Unresolved) { 'PPU' } else { '' })
                      CapacityState = $(if ($Ppu -and -not $Unresolved) { 'Active' } else { '' }); AllowsFreeViewers = $false
                      IsPpu = [bool]($Ppu -and -not $Unresolved); IsTrial = $false; IsUnresolvedCapacity = [bool]$Unresolved; Type = 'Workspace'; IsShared = $true }
        }
        # The reducer, the facts helper and 177 over the same rows. Returns the profile entry, the facts and the card.
        function script:Invoke-F34Chain {
            param([object[]]$Rows, [hashtable]$Map, [string[]]$Skus = @('SPE_E5'), [switch]$PlanOn)
            $reduced = ConvertTo-PbiUserProfile -Rows $Rows
            $entry = if ($reduced.ContainsKey($script:f34Upn)) { $reduced[$script:f34Upn] } else { $null }
            $ctx = [UserContext]::new()
            $ctx.UPN = $script:f34Upn; $ctx.IsAccountEnabled = $true; $ctx.IsLicensed = $true; $ctx.SkuList = [string[]]$Skus
            $off = [System.Collections.Generic.HashSet[string]]::new([string[]]@('BI_AZURE_P2', 'POWER_BI_PRO'), [StringComparer]::OrdinalIgnoreCase)
            $tenant = @{ SkuData = $script:f34Sku; PbiActivityProfile = $reduced; PbiWorkspaceMap = $Map; PbiActivityWindowDays = 27
                         PbiActivityLoaded = $true; PbiActivityComplete = $true; HasQualifyingPbiCapacity = $false
                         UserDisabledPlansMap = $(if ($PlanOn) { @{} } else { @{ $script:f34Upn = $off } }) }
            $prior = [System.Collections.Generic.Dictionary[string, System.Collections.Generic.List[Recommendation]]]::new([StringComparer]::OrdinalIgnoreCase)
            $card = @(& $script:f34Def.Evaluate $ctx $prior $tenant | Where-Object { $null -ne $_ })
            return @{ Entry = $entry; Facts = (Get-PbiSharedConsumptionFacts -UserProfile $entry -WorkspaceMap $Map); Card = $card }
        }
    }

    It 'premise: the scenario loaded, the add-on is priced and the suite carries Power BI Pro' {
        $script:f34Def.Tag | Should -Be 'PBI_UNLICENSED_CONSUMER'
        $script:f34Addon | Should -Be 102.00d
        (Test-SkuGrantsPowerBiPro -Sku 'SPE_E5' -SkuData $script:f34Sku -SkuList @('SPE_E5')) | Should -Be 'Yes'
        # With the plan ON the account is licensed for ordinary shared content and the card is silent: the switched-off
        # plan is what the cases below read. (Premium Per User content on a live Power BI Pro is the last case here.)
        (Invoke-F34Chain -PlanOn -Rows @((New-F34Row 'ws-1')) -Map @{ 'ws-1' = (New-F34Ws 'Sales') }).Card.Count | Should -Be 0
    }

    It 'LIVE Power BI Pro (<Name>): only a CONFIRMED Premium Per User event owes the add-on, through the real reducer' -ForEach @(
        @{ Name = 'the suite with the plan on'; Skus = @('SPE_E5') }
        @{ Name = 'the standalone licence'; Skus = @('SPE_E3', 'POWER_BI_PRO') }
    ) {
        # Follow-up to audit finding 34. The pair differs by the workspace entry alone.
        # MUTANT: 177 clears any live Pro again -> the first figure reads no card.
        # MUTANT: the live arm reads IsPpu, not the confirmed flag -> the unreadable-status rows are charged.
        $ppuMap = @{ 'ws-1' = (New-F34Ws 'Sales' -Ppu) }
        $ppu = Invoke-F34Chain -PlanOn -Skus $Skus -Rows @((New-F34Row 'ws-1')) -Map $ppuMap
        $shared = Invoke-F34Chain -PlanOn -Skus $Skus -Rows @((New-F34Row 'ws-1')) -Map @{ 'ws-1' = (New-F34Ws 'Sales') }
        $ppu.Facts.HasPpuConsumption | Should -BeTrue
        $ppu.Card.Count | Should -Be 1
        $shared.Card.Count | Should -Be 0
        [decimal]$ppu.Card[0].ComplianceCost | Should -Be $script:f34Addon
        [decimal]$ppu.Card[0].Savings | Should -Be 0
        $ppu.Card[0].Text | Should -Match 'this account holds Power BI Pro only'
        $ppu.Card[0].Text | Should -Not -Match 'turned off|back on'
        # Not affirmative evidence: a refused view, an unreadable status, an unresolved capacity, an unlisted workspace.
        $silent = @(
            (Invoke-F34Chain -PlanOn -Skus $Skus -Rows @((New-F34Row 'ws-1' -IsSuccess $false)) -Map $ppuMap)
            (Invoke-F34Chain -PlanOn -Skus $Skus -Rows @((New-F34Row 'ws-1' -IsSuccess $null)) -Map $ppuMap)
            (Invoke-F34Chain -PlanOn -Skus $Skus -Rows @((New-F34Row 'ws-1' -IsSuccess '')) -Map $ppuMap)
            (Invoke-F34Chain -PlanOn -Skus $Skus -Rows @((New-F34Row 'ws-1' -IsSuccess 'Succeeded')) -Map $ppuMap)
            (Invoke-F34Chain -PlanOn -Skus $Skus -Rows @((New-F34Row 'ws-1')) -Map @{ 'ws-1' = (New-F34Ws 'Sales' -Ppu -Unresolved) })
            (Invoke-F34Chain -PlanOn -Skus $Skus -Rows @((New-F34Row 'ws-1')) -Map @{})
        )
        foreach ($r in $silent) { $r.Facts.HasPpuConsumption | Should -BeFalse; $r.Card.Count | Should -Be 0 }
        [int]$silent[1].Entry.UncertainEventCount | Should -Be 1 -Because 'non-vacuity: the reducer counted the row and did not confirm it'
        # One confirmed event beside an unreadable one decides it.
        $both = Invoke-F34Chain -PlanOn -Skus $Skus -Rows @((New-F34Row 'ws-1' -IsSuccess ''), (New-F34Row 'ws-1' -IsSuccess $true)) -Map $ppuMap
        [decimal]$both.Card[0].ComplianceCost | Should -Be $script:f34Addon
    }

    It 'a successful view of a Premium Per User workspace owes the add-on; the same view of an ordinary shared workspace owes nothing' {
        # The pair differs by the workspace entry alone. MUTANT: zero the purchase whenever the bundled plan is off ->
        # both read 0 and the pair no longer differs.
        $rows = @((New-F34Row 'ws-1'), (New-F34Row 'ws-1' -IsSuccess $true))
        $ppu = Invoke-F34Chain -Rows $rows -Map @{ 'ws-1' = (New-F34Ws 'Sales' -Ppu) }
        $shared = Invoke-F34Chain -Rows $rows -Map @{ 'ws-1' = (New-F34Ws 'Sales') }
        $ppu.Facts.HasPpuConsumption | Should -BeTrue
        $shared.Facts.HasPpuConsumption | Should -BeFalse
        $ppu.Card.Count | Should -Be 1; $shared.Card.Count | Should -Be 1
        [decimal]$ppu.Card[0].ComplianceCost | Should -Be $script:f34Addon
        [decimal]$shared.Card[0].ComplianceCost | Should -Be 0
        [decimal]$ppu.Card[0].Savings | Should -Be 0; [decimal]$shared.Card[0].Savings | Should -Be 0
        $ppu.Card[0].Text | Should -Match 'assigning the Premium Per User add-on'
        $shared.Card[0].Text | Should -Not -Match 'add-on'
    }

    It 'a FAILED view is dropped by the reducer and never becomes Premium Per User evidence (<Name>)' -ForEach @(
        @{ Name = 'boolean false'; Value = $false }
        @{ Name = 'the string false'; Value = 'false' }
        @{ Name = 'the number 0'; Value = 0 }
    ) {
        $map = @{ 'ws-ppu' = (New-F34Ws 'Sales PPU' -Ppu); 'ws-shared' = (New-F34Ws 'Finance') }
        $failed = Invoke-F34Chain -Map $map -Rows @((New-F34Row 'ws-ppu' -IsSuccess $Value), (New-F34Row 'ws-shared'))
        [int]$failed.Entry.FailedEventCount | Should -Be 1
        @($failed.Entry.ViewerWorkspaceIds) | Should -Not -Contain 'ws-ppu'
        $failed.Facts.HasPpuConsumption | Should -BeFalse
        $failed.Facts.SharedWorkspaceCount | Should -Be 1
        $failed.Card.Count | Should -Be 1
        [decimal]$failed.Card[0].ComplianceCost | Should -Be 0 -Because 'the ordinary workspace is all the account consumed, and the suite plan covers it'
        $failed.Card[0].Text | Should -Not -Match 'Sales PPU'
        # CONTROL (the half that fails before the fix): the same row SUCCEEDING is evidence, and it is priced.
        $ok = Invoke-F34Chain -Map $map -Rows @((New-F34Row 'ws-ppu' -IsSuccess $true), (New-F34Row 'ws-shared'))
        $ok.Facts.HasPpuConsumption | Should -BeTrue
        [decimal]$ok.Card[0].ComplianceCost | Should -Be $script:f34Addon
        # And when the refused view is all there is, there is no profile entry and no card.
        $only = Invoke-F34Chain -Map $map -Rows @((New-F34Row 'ws-ppu' -IsSuccess $Value))
        [int]$only.Entry.EventCount | Should -Be 0
        $only.Card.Count | Should -Be 0
    }

    It 'a workspace the inventory could not answer for is never Premium Per User evidence' {
        $rows = @((New-F34Row 'ws-x'), (New-F34Row 'ws-shared'))
        $unresolved = Invoke-F34Chain -Rows $rows -Map @{ 'ws-x' = (New-F34Ws 'Dedicated' -Ppu -Unresolved); 'ws-shared' = (New-F34Ws 'Finance') }
        $unresolved.Facts.HasPpuConsumption | Should -BeFalse
        $unresolved.Facts.UnmappedWorkspaceCount | Should -Be 1
        [decimal]$unresolved.Card[0].ComplianceCost | Should -Be 0
        $unlisted = Invoke-F34Chain -Rows $rows -Map @{ 'ws-shared' = (New-F34Ws 'Finance') }
        $unlisted.Facts.HasPpuConsumption | Should -BeFalse
        [decimal]$unlisted.Card[0].ComplianceCost | Should -Be 0
        # CONTROL: resolved as Premium Per User, the same rows owe the add-on.
        $resolved = Invoke-F34Chain -Rows $rows -Map @{ 'ws-x' = (New-F34Ws 'Dedicated' -Ppu); 'ws-shared' = (New-F34Ws 'Finance') }
        [decimal]$resolved.Card[0].ComplianceCost | Should -Be $script:f34Addon
    }

    It 'mixed ordinary and Premium Per User successes: the higher requirement is priced, once (<Activity>)' -ForEach @(
        @{ Activity = 'ViewReport' }
        @{ Activity = 'EditReport' }
    ) {
        $map = @{ 'ws-ppu' = (New-F34Ws 'Sales PPU' -Ppu); 'ws-shared' = (New-F34Ws 'Finance') }
        $r = Invoke-F34Chain -Map $map -Rows @((New-F34Row 'ws-shared'), (New-F34Row 'ws-ppu' -Activity $Activity), (New-F34Row 'ws-shared'))
        $r.Facts.SharedWorkspaceCount | Should -Be 2
        $r.Facts.HasPpuConsumption | Should -BeTrue
        $r.Card.Count | Should -Be 1
        [decimal]$r.Card[0].ComplianceCost | Should -Be $script:f34Addon
        @([regex]::Matches($r.Card[0].Text, 'Estimated compliance cost')).Count | Should -Be 1
        $r.Card[0].Text | Should -Match '2 workspaces on shared capacity'
    }

    It 'a workspace-administration event in the Premium Per User workspace is not consumption and selects nothing' {
        # The facts helper reads the viewer and author sets only, so an admin operation there cannot raise the flag.
        $map = @{ 'ws-ppu' = (New-F34Ws 'Sales PPU' -Ppu); 'ws-shared' = (New-F34Ws 'Finance') }
        $r = Invoke-F34Chain -Map $map -Rows @((New-F34Row 'ws-ppu' -Activity 'UpdateWorkspaceAccess'), (New-F34Row 'ws-shared'))
        @($r.Entry.AllWorkspaceIds) | Should -Contain 'ws-ppu' -Because 'non-vacuity: the reducer saw the row'
        $r.Facts.HasPpuConsumption | Should -BeFalse
        [decimal]$r.Card[0].ComplianceCost | Should -Be 0
        # CONTROL: a view there is consumption.
        [decimal](Invoke-F34Chain -Map $map -Rows @((New-F34Row 'ws-ppu'), (New-F34Row 'ws-shared'))).Card[0].ComplianceCost | Should -Be $script:f34Addon
    }

    # Owner decision on PR #475 (2026-12-18): activity evidence and affirmative compliance evidence are separate
    # reads of the same row. Learn's Admin - Get Activity Events reference omits IsSuccess from every ViewReport and
    # ViewDashboard sample and carries it as a boolean where it appears, so ABSENT is the documented clean shape and
    # PRESENT-BUT-UNREADABLE is not.
    Context 'IsSuccess: the reducer counts the row, and confirms only what the log gives no reason to doubt' {
        BeforeAll {
            $script:f34UMap = @{ 'ws-ppu' = (New-F34Ws 'Sales PPU' -Ppu); 'ws-shared' = (New-F34Ws 'Finance') }
        }

        It 'the status states: <Name> -> counted <Counted>, confirmed <Confirmed>, uncertain <Uncertain>, failed <Failed>' -ForEach @(
            @{ Name = 'property absent';    Absent = $true;  Value = $null;      Counted = 1; Confirmed = $true;  Uncertain = 0; Failed = 0 }
            @{ Name = 'boolean true';       Absent = $false; Value = $true;      Counted = 1; Confirmed = $true;  Uncertain = 0; Failed = 0 }
            @{ Name = 'string true';        Absent = $false; Value = 'true';     Counted = 1; Confirmed = $true;  Uncertain = 0; Failed = 0 }
            @{ Name = 'string TRUE padded'; Absent = $false; Value = ' TRUE ';   Counted = 1; Confirmed = $true;  Uncertain = 0; Failed = 0 }
            @{ Name = 'number 1';           Absent = $false; Value = 1;          Counted = 1; Confirmed = $true;  Uncertain = 0; Failed = 0 }
            @{ Name = 'string 1';           Absent = $false; Value = '1';        Counted = 1; Confirmed = $true;  Uncertain = 0; Failed = 0 }
            @{ Name = 'boolean false';      Absent = $false; Value = $false;     Counted = 0; Confirmed = $false; Uncertain = 0; Failed = 1 }
            @{ Name = 'string False';       Absent = $false; Value = 'False';    Counted = 0; Confirmed = $false; Uncertain = 0; Failed = 1 }
            @{ Name = 'number 0';           Absent = $false; Value = 0;          Counted = 0; Confirmed = $false; Uncertain = 0; Failed = 1 }
            @{ Name = 'null';               Absent = $false; Value = $null;      Counted = 1; Confirmed = $false; Uncertain = 1; Failed = 0 }
            @{ Name = 'empty string';       Absent = $false; Value = '';         Counted = 1; Confirmed = $false; Uncertain = 1; Failed = 0 }
            @{ Name = 'whitespace';         Absent = $false; Value = '  ';       Counted = 1; Confirmed = $false; Uncertain = 1; Failed = 0 }
            @{ Name = 'word Succeeded';     Absent = $false; Value = 'Succeeded'; Counted = 1; Confirmed = $false; Uncertain = 1; Failed = 0 }
            @{ Name = 'word Failed';        Absent = $false; Value = 'Failed';   Counted = 1; Confirmed = $false; Uncertain = 1; Failed = 0 }
            @{ Name = 'number 2';           Absent = $false; Value = 2;          Counted = 1; Confirmed = $false; Uncertain = 1; Failed = 0 }
            @{ Name = 'number -1';          Absent = $false; Value = -1;         Counted = 1; Confirmed = $false; Uncertain = 1; Failed = 0 }
        ) {
            $row = if ($Absent) { New-F34Row 'ws-ppu' } else { New-F34Row 'ws-ppu' -IsSuccess $Value }
            ($null -eq $row.PSObject.Properties['IsSuccess']) | Should -Be $Absent -Because 'non-vacuity: absent and present-null are different rows'
            $e = (ConvertTo-PbiUserProfile -Rows @($row))[$script:f34Upn]
            [int]$e.EventCount | Should -Be $Counted
            [int]$e.ViewerEventCount | Should -Be $Counted
            [int]$e.FailedEventCount | Should -Be $Failed
            [int]$e.UncertainEventCount | Should -Be $Uncertain
            (@($e.ViewerWorkspaceIds) -contains 'ws-ppu') | Should -Be ($Counted -eq 1) -Because 'a counted view names its workspace whatever its status'
            (@($e.ConfirmedWorkspaceIds) -contains 'ws-ppu') | Should -Be $Confirmed
            $f = Get-PbiSharedConsumptionFacts -UserProfile $e -WorkspaceMap $script:f34UMap
            $f.HasPpuConsumption | Should -Be $Confirmed
            [int]$f.SharedWorkspaceCount | Should -Be $Counted -Because 'the shared count follows the counting rule, not the confirmation'
            [int]$f.UnconfirmedPpuWorkspaceCount | Should -Be $Uncertain
        }

        It 'an uncertain row changes nothing the reducer reported before: same counts, sets, role and last activity as a clean row' {
            $clean = (ConvertTo-PbiUserProfile -Rows @((New-F34Row 'ws-ppu'), (New-F34Row 'ws-shared' -Activity 'EditReport')))[$script:f34Upn]
            $unsure = (ConvertTo-PbiUserProfile -Rows @((New-F34Row 'ws-ppu' -IsSuccess $null), (New-F34Row 'ws-shared' -Activity 'EditReport' -IsSuccess 'n/a')))[$script:f34Upn]
            foreach ($k in @('Role', 'EventCount', 'ViewerEventCount', 'AuthorEventCount', 'FailedEventCount', 'LastActivityUtc', 'ViewerOpsWithoutDataset')) {
                "$($unsure[$k])" | Should -BeExactly "$($clean[$k])" -Because $k
            }
            foreach ($k in @('ViewerWorkspaceIds', 'AuthorWorkspaceIds', 'AllWorkspaceIds', 'ViewerOps', 'AuthorOps', 'OtherOps')) {
                ((@($unsure[$k]) | Sort-Object) -join ',') | Should -BeExactly ((@($clean[$k]) | Sort-Object) -join ',') -Because $k
            }
            @($clean.ConfirmedWorkspaceIds).Count | Should -Be 2
            @($unsure.ConfirmedWorkspaceIds).Count | Should -Be 0
            [int]$unsure.UncertainEventCount | Should -Be 2
        }

        It 'one confirmed consumption row confirms its workspace beside any number of uncertain ones; an administration row confirms nothing' {
            $e = (ConvertTo-PbiUserProfile -Rows @(
                    (New-F34Row 'ws-ppu' -IsSuccess $null), (New-F34Row 'WS-PPU' -Activity 'EditReport' -IsSuccess $true), (New-F34Row 'ws-ppu' -IsSuccess ''),
                    (New-F34Row 'ws-shared' -Activity 'UpdateWorkspaceAccess' -IsSuccess $true), (New-F34Row 'ws-shared' -IsSuccess 'maybe')))[$script:f34Upn]
            (@($e.ConfirmedWorkspaceIds) -join ',') | Should -Match '^ws-ppu$' -Because 'case-insensitive, and the clean administration row in ws-shared is not consumption'
            [int]$e.UncertainEventCount | Should -Be 3
            $f = Get-PbiSharedConsumptionFacts -UserProfile $e -WorkspaceMap $script:f34UMap
            $f.HasPpuConsumption | Should -BeTrue
            [int]$f.UnconfirmedPpuWorkspaceCount | Should -Be 0
        }

        It 'the facts helper is a POSITIVE test: a profile with no, a null or an empty confirmed set raises no Premium Per User requirement' {
            $ids = [System.Collections.Generic.HashSet[string]]::new([string[]]@('ws-ppu', 'ws-shared'), [StringComparer]::OrdinalIgnoreCase)
            foreach ($shape in @(
                    @{ ViewerWorkspaceIds = $ids; ViewerEventCount = 2 },
                    @{ ViewerWorkspaceIds = $ids; ViewerEventCount = 2; ConfirmedWorkspaceIds = $null },
                    @{ ViewerWorkspaceIds = $ids; ViewerEventCount = 2; ConfirmedWorkspaceIds = @() },
                    @{ ViewerWorkspaceIds = $ids; ViewerEventCount = 2; ConfirmedWorkspaceIds = @('ws-shared', ' ') })) {
                $f = Get-PbiSharedConsumptionFacts -UserProfile $shape -WorkspaceMap $script:f34UMap
                $f.HasPpuConsumption | Should -BeFalse
                [int]$f.UnconfirmedPpuWorkspaceCount | Should -Be 1
                [int]$f.SharedWorkspaceCount | Should -Be 2
            }
            # CONTROL: the id in the set, padded and in another casing, confirms.
            $ok = Get-PbiSharedConsumptionFacts -UserProfile @{ ViewerWorkspaceIds = $ids; ViewerEventCount = 2; ConfirmedWorkspaceIds = @(' WS-PPU ') } -WorkspaceMap $script:f34UMap
            $ok.HasPpuConsumption | Should -BeTrue
            [int]$ok.UnconfirmedPpuWorkspaceCount | Should -Be 0
            # An unresolved or free-viewable workspace is never counted as unconfirmed Premium Per User: it is not counted at all.
            $gap = Get-PbiSharedConsumptionFacts -UserProfile @{ ViewerWorkspaceIds = @('ws-x') } -WorkspaceMap @{ 'ws-x' = (New-F34Ws 'Dedicated' -Ppu -Unresolved) }
            [int]$gap.UnconfirmedPpuWorkspaceCount | Should -Be 0
        }

        It 'through 177: only-uncertain Premium Per User content books nothing as a review; beside confirmed ordinary content the suite toggle stands' {
            $only = Invoke-F34Chain -Map $script:f34UMap -Rows @((New-F34Row 'ws-ppu' -IsSuccess $null))
            $only.Card.Count | Should -Be 1
            [decimal]$only.Card[0].ComplianceCost | Should -Be 0
            $only.Card[0].Confidence | Should -Be 'Review'
            $only.Card[0].Metadata['RemediationIneligible'] | Should -BeTrue
            $only.Card[0].Text | Should -Match 'The log does not state whether these events succeeded, so a Premium Per User requirement is not confirmed\.'
            $mixed = Invoke-F34Chain -Map $script:f34UMap -Rows @((New-F34Row 'ws-ppu' -IsSuccess ''), (New-F34Row 'ws-shared' -IsSuccess $true))
            [decimal]$mixed.Card[0].ComplianceCost | Should -Be 0
            $mixed.Card[0].Confidence | Should -Be 'High'
            $mixed.Card[0].Metadata['RemediationIneligible'] | Should -Not -BeTrue
            $mixed.Card[0].Text | Should -Match 'Consider turning that service plan back on for this account, or removing its access to that content\.'
            $mixed.Card[0].Text | Should -Match 'so that content is not costed here\.'
            # CONTROL: the Premium Per User row confirmed, the add-on is owed.
            [decimal](Invoke-F34Chain -Map $script:f34UMap -Rows @((New-F34Row 'ws-ppu' -IsSuccess $true), (New-F34Row 'ws-shared' -IsSuccess $true))).Card[0].ComplianceCost | Should -Be $script:f34Addon
        }
    }
}
