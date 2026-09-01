# PbiActivityCollection.Tests.ps1 - unit tests for the Power BI activity classification helpers.
# Task 1 covers the PURE layer only (window computation, operation sets, capacity rule, row
# aggregation, viewer eligibility). Get-PbiData (network) arrives in Task 2 and is not tested here.
#
# Every suppression/negative test below is paired with the positive control that proves the
# mechanism can fire -- a guard that cannot fail is not a guard.

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\PbiActivityCollection.psm1" -Force
}

Describe 'Get-PbiActivityWindow' {
    It 'Caps D90 at 28 days (activity log retains 28 days)' {
        $now = [datetime]::new(2026, 8, 31, 12, 0, 0, [System.DateTimeKind]::Utc)
        $w = Get-PbiActivityWindow -ReportPeriod 'D90' -Now $now
        $w.Days | Should -Be 28
        $w.FromUtc | Should -Be '2026-08-03T12:00:00Z'
        $w.ToUtc   | Should -Be '2026-08-31T12:00:00Z'
    }

    It 'Caps D180 at 28 days' {
        $now = [datetime]::new(2026, 8, 31, 0, 0, 0, [System.DateTimeKind]::Utc)
        (Get-PbiActivityWindow -ReportPeriod 'D180' -Now $now).Days | Should -Be 28
    }

    It 'Keeps D7 at 7 days (shorter windows are honored)' {
        $now = [datetime]::new(2026, 8, 31, 0, 0, 0, [System.DateTimeKind]::Utc)
        (Get-PbiActivityWindow -ReportPeriod 'D7' -Now $now).Days | Should -Be 7
    }

    It 'Keeps D28 at 28 days (exactly at the cap)' {
        $now = [datetime]::new(2026, 8, 31, 0, 0, 0, [System.DateTimeKind]::Utc)
        (Get-PbiActivityWindow -ReportPeriod 'D28' -Now $now).Days | Should -Be 28
    }

    It 'Falls back to the 90-day default on garbage and D0, which then clamps to 28' {
        $now = [datetime]::new(2026, 8, 31, 0, 0, 0, [System.DateTimeKind]::Utc)
        (Get-PbiActivityWindow -ReportPeriod 'garbage' -Now $now).Days | Should -Be 28
        (Get-PbiActivityWindow -ReportPeriod 'D0'      -Now $now).Days | Should -Be 28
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
            'ws-f64'   = @{ Name='Finance';   CapacityId='c1'; Sku='F64'; AllowsFreeViewers=$true;  IsPpu=$false; IsTrial=$false }
            'ws-f64b'  = @{ Name='Sales';     CapacityId='c1'; Sku='F64'; AllowsFreeViewers=$true;  IsPpu=$false; IsTrial=$false }
            'ws-pro'   = @{ Name='Shared';    CapacityId='';   Sku='';    AllowsFreeViewers=$false; IsPpu=$false; IsTrial=$false }
            'ws-ppu'   = @{ Name='PpuSpace';  CapacityId='c2'; Sku='PPU'; AllowsFreeViewers=$false; IsPpu=$true;  IsTrial=$false }
            'ws-trial' = @{ Name='TrialSpace';CapacityId='c3'; Sku='FT1'; AllowsFreeViewers=$false; IsPpu=$false; IsTrial=$true  }
            'ws-noflag'= @{ Name='NoFlag';    CapacityId='c1'; Sku='F64'; AllowsFreeViewers=$true;  IsPpu=$false }
        }
    }

    It 'Allows Free when every viewed workspace qualifies, and counts them' {
        $r = Resolve-PbiViewerEligibility -Profile @{ Role='Viewer'; ViewedWorkspaceIds=@('ws-f64','ws-f64b') } -WorkspaceMap $script:map
        $r.CanUseFree | Should -BeTrue
        $r.Blocker | Should -BeNullOrEmpty
        $r.QualifyingWorkspaceCount | Should -Be 2
        $r.BlockedWorkspaceCount | Should -Be 0
    }

    It 'Blocks when any viewed workspace is shared Pro (not on capacity)' {
        $r = Resolve-PbiViewerEligibility -Profile @{ Role='Viewer'; ViewedWorkspaceIds=@('ws-f64','ws-pro') } -WorkspaceMap $script:map
        $r.CanUseFree | Should -BeFalse
        $r.Blocker | Should -Match 'not on F64'
        $r.QualifyingWorkspaceCount | Should -Be 1
        $r.BlockedWorkspaceCount | Should -Be 1
    }

    It 'Blocks a PPU workspace even though it sits on dedicated capacity' {
        $r = Resolve-PbiViewerEligibility -Profile @{ Role='Viewer'; ViewedWorkspaceIds=@('ws-ppu') } -WorkspaceMap $script:map
        $r.CanUseFree | Should -BeFalse
        $r.Blocker | Should -Match 'PPU'
        $r.BlockedWorkspaceCount | Should -Be 1
    }

    It 'Blocks a trial capacity workspace (60-day trial falls back to Pro)' {
        $r = Resolve-PbiViewerEligibility -Profile @{ Role='Viewer'; ViewedWorkspaceIds=@('ws-trial') } -WorkspaceMap $script:map
        $r.CanUseFree | Should -BeFalse
        $r.Blocker | Should -Match 'trial'
        $r.BlockedWorkspaceCount | Should -Be 1
    }

    It 'Blocks an unknown workspace id (capacity cannot be proved)' {
        $r = Resolve-PbiViewerEligibility -Profile @{ Role='Viewer'; ViewedWorkspaceIds=@('ws-missing') } -WorkspaceMap $script:map
        $r.CanUseFree | Should -BeFalse
        $r.Blocker | Should -Match 'unknown workspace'
        $r.BlockedWorkspaceCount | Should -Be 1
    }

    It 'Reports the unknown-id blocker ahead of a PPU blocker (rule order 3 before 4)' {
        $r = Resolve-PbiViewerEligibility -Profile @{ Role='Viewer'; ViewedWorkspaceIds=@('ws-ppu','ws-missing') } -WorkspaceMap $script:map
        $r.CanUseFree | Should -BeFalse
        $r.Blocker | Should -Match 'unknown workspace'
        $r.Blocker | Should -Not -Match 'PPU'
    }

    It 'Blocks a viewer whose view events carry no workspace id' {
        $r = Resolve-PbiViewerEligibility -Profile @{ Role='Viewer'; ViewedWorkspaceIds=@() } -WorkspaceMap $script:map
        $r.CanUseFree | Should -BeFalse
        $r.Blocker | Should -Match 'no workspace id'
        $r.QualifyingWorkspaceCount | Should -Be 0
        $r.BlockedWorkspaceCount | Should -Be 0
    }

    It 'Blocks a viewer whose workspace set is absent entirely' {
        $r = Resolve-PbiViewerEligibility -Profile @{ Role='Viewer' } -WorkspaceMap $script:map
        $r.CanUseFree | Should -BeFalse
        $r.Blocker | Should -Match 'no workspace id'
    }

    It 'Reports an Author profile as not a viewer' {
        $r = Resolve-PbiViewerEligibility -Profile @{ Role='Author'; ViewedWorkspaceIds=@('ws-f64') } -WorkspaceMap $script:map
        $r.CanUseFree | Should -BeFalse
        $r.Blocker | Should -Be 'not a viewer'
    }

    It 'Treats a map entry without an IsTrial key as not trial (property guard)' {
        $r = Resolve-PbiViewerEligibility -Profile @{ Role='Viewer'; ViewedWorkspaceIds=@('ws-noflag') } -WorkspaceMap $script:map
        $r.CanUseFree | Should -BeTrue
        $r.QualifyingWorkspaceCount | Should -Be 1
    }

    It 'Accepts a HashSet workspace collection as well as an array' {
        $set = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        [void]$set.Add('ws-f64')
        $r = Resolve-PbiViewerEligibility -Profile @{ Role='Viewer'; ViewedWorkspaceIds=$set } -WorkspaceMap $script:map
        $r.CanUseFree | Should -BeTrue
        $r.QualifyingWorkspaceCount | Should -Be 1
    }

    It 'Always returns all four contract keys' {
        $r = Resolve-PbiViewerEligibility -Profile @{ Role='Unknown' } -WorkspaceMap $script:map
        foreach ($key in @('CanUseFree','Blocker','QualifyingWorkspaceCount','BlockedWorkspaceCount')) {
            $r.ContainsKey($key) | Should -BeTrue -Because "$key is part of the return contract"
        }
    }
}
