# PbiActivityCollection.Tests.ps1 - unit tests for the Power BI activity classification helpers.
# Task 1 covers the PURE layer only (window computation, operation sets, capacity rule, row
# aggregation, viewer eligibility). Get-PbiData (network) arrives in Task 2 and is not tested here.
#
# Every suppression/negative test below is paired with the positive control that proves the
# mechanism can fire -- a guard that cannot fail is not a guard.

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

    It 'Always returns all five contract keys' {
        $r = Resolve-PbiViewerEligibility -UserProfile @{ Role='Unknown' } -WorkspaceMap $script:map
        foreach ($key in @('CanUseFree','Blocker','BlockerCode','QualifyingWorkspaceCount','BlockedWorkspaceCount')) {
            $r.ContainsKey($key) | Should -BeTrue -Because "$key is part of the return contract"
        }
        # The NotViewer state deliberately keeps the internal string: it is unreachable from
        # a customer card, because 176 only enters its blocked branch once the role IS Viewer.
        $r.Blocker | Should -Be 'not a viewer'
        $r.BlockerCode | Should -Be 'NotViewer'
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
                           'WorkspaceMap', 'Capacities', 'HasQualifyingPbiCapacity', 'ActivityRowCount',
                           'DayCount', 'SkipReason')) {
            $script:PbiNoThumbRes.ContainsKey($key) | Should -BeTrue -Because "$key is part of the return contract"
        }
    }

    It 'Does not throw on a soft-fail path when no warnings accumulator is supplied (the guard form)' {
        Mock Write-Log  -ModuleName PbiActivityCollection {}
        Mock Write-Host -ModuleName PbiActivityCollection {}
        Mock Get-PbiAccessToken -ModuleName PbiActivityCollection { throw 'certificate AABBCC not found in CurrentUser\My or LocalMachine\My' }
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
