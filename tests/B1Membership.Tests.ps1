# All replies are local. Only the production list reader decides whether they are usable.
BeforeDiscovery {
    Import-Module "$PSScriptRoot/../modules/Helpers.psm1" -Force -DisableNameChecking
}
Describe 'Counted group membership' {
    InModuleScope Helpers {
        BeforeEach {
            $script:uri = 'https://directory.invalid/v1.0/groups/fixture/transitiveMembers/microsoft.graph.user?$select=userPrincipalName&$top=999'
            $script:requests = [Collections.Generic.List[string]]::new()
            $script:pages = [Collections.Generic.Queue[object]]::new()
            $script:first = @{userPrincipalName='first'}
            $script:late = @{userPrincipalName='second'}
            Mock Write-Log {}
            Mock Invoke-GraphWithRetry {
                $script:requests.Add("$Uri|$($Headers.ConsistencyLevel)")
                $reply = $script:pages.Dequeue()
                if ($reply -is [string]) { throw $reply }
                $reply
            }
            Reset-LoaGroupMembershipState -Access Granted
        }
        It 'remembers a failed size lookup across Defender stages' {
            $script:sizeCalls = 0
            Mock Invoke-MgGraphRequest {
                if (++$script:sizeCalls -eq 1) { throw 'size unavailable' }
                10001
            }
            $pages.Enqueue(@{value=@($first);'@odata.count'=1})
            foreach ($stage in 1,2) {
                $set = Resolve-GroupMembersWithCache -GroupId fixture -CheckCount
                $set.Contains('first') | Should -BeTrue
                $set.Contains('[ALL_TENANT]') | Should -BeFalse
            }
            $sizeCalls | Should -Be 1
            $requests.Count | Should -Be 1
        }
        It 'stages verified names alongside an omitted name as in the original loop' {
            Mock Invoke-MgGraphRequest { 2 }
            $pages.Enqueue(@{value=@($first,@{});'@odata.count'=2})
            $pages.Enqueue(@{value=@($late)})
            $failed=$false
            [void](Resolve-GroupMembersWithCache -GroupId fixture -CheckCount -ResolutionFailed ([ref]$failed))
            $failed | Should -BeTrue
            (Resolve-GroupMembersWithCache -GroupId fixture).Contains('first') | Should -BeTrue
            $requests.Count | Should -Be 1
        }
        It 'does not warm a staged read that would throw on a non-text name' {
            Mock Invoke-MgGraphRequest { 2 }
            foreach ($attempt in 1,2) { $pages.Enqueue(@{value=@($first,@{userPrincipalName=42});'@odata.count'=2}) }
            foreach ($counted in $true,$false) {
                $failed=$false
                $set=Resolve-GroupMembersWithCache -GroupId fixture -CheckCount:$counted -ResolutionFailed ([ref]$failed)
                $set.Contains('first') | Should -BeTrue
                $failed | Should -BeTrue
            }
            $requests.Count | Should -Be 2
            $script:StagedGroupMembers.Count | Should -Be 0
        }
        It 'reports one sanitized limitation on a cached list with <_> count' -ForEach @('missing','invalid') {
            $page=@{value=@($first)}
            if ($_ -eq 'invalid') { $page['@odata.count']='ZZCANARY' }
            $pages.Enqueue($page)
            foreach ($try in 1,2) {
                $read = Read-GraphListComplete -Uri $uri -MembershipKey userPrincipalName
                $read.Complete | Should -BeTrue
                $read.FirstCount | Should -BeNullOrEmpty
            }
            $requests.Count | Should -Be 1
            Should -Invoke Write-Log -Times 1 -Exactly -ParameterFilter { $Message -eq 'Membership count unavailable. The number of returned members could not be verified.' }
            Should -Invoke Write-Log -Times 1 -Exactly
        }
        It 'clears staged sets, size entries and large markers before the next run' {
            Mock Invoke-MgGraphRequest { 1 }
            Mock Invoke-MgGraphRequest { 10001 } -ParameterFilter { $Uri -like '*/large/*' }
            $script:pages.Enqueue(@{value=@($first);'@odata.count'=1})
            $script:pages.Enqueue(@{value=@($late);'@odata.count'=1})
            [void](Resolve-GroupMembersWithCache -GroupId fixture -CheckCount)
            [void](Resolve-GroupMembersWithCache -GroupId large -CheckCount)
            Reset-LoaGroupMembershipState -Access Granted
            $script:StagedGroupMembers.Count | Should -Be 0
            $script:MembershipSizes.Count | Should -Be 0
            $script:__groupMemberCache.Count | Should -Be 0
            (Resolve-GroupMembersWithCache -GroupId fixture -CheckCount).Contains('second') | Should -BeTrue
            Should -Invoke Invoke-MgGraphRequest -Times 3 -Exactly
        }
        It 'resets membership before inventory and Exchange' {
            $entry=Join-Path (Split-Path (Split-Path (Get-Module Helpers).Path)) 'Invoke-M365LOA.ps1'
            $tree=[Management.Automation.Language.Parser]::ParseFile($entry,[ref]$null,[ref]$null)
            $commands=$tree.FindAll({param($n) $n -is [Management.Automation.Language.CommandAst]},$true)
            $steps=@(foreach($cmd in $commands) {
                if ($cmd.GetCommandName() -in 'Reset-LoaGroupMembershipState','Get-TenantSkuInventory','Get-ExoData') { $cmd.GetCommandName() }
            })
            $steps | Should -Be @('Reset-LoaGroupMembershipState','Get-TenantSkuInventory','Get-ExoData')
        }
        It 'rejects a return to the relative starting request after normalization' {
            function Get-MgContext { @{ Environment='Offline' } }
            function Get-MgEnvironment { param($Name) @{Name=$Name;GraphEndpoint='https://directory.invalid'} }
            $script:pages.Enqueue(@{value=@($first);'@odata.nextLink'=$uri})
            $start=([uri]$uri).PathAndQuery.TrimStart('/')
            $read=Read-GraphListComplete -Uri $start -ValidateOrigin
            $read.Complete | Should -BeFalse
            $read.Items.Count | Should -Be 1
            $requests.Count | Should -Be 1
        }
        It 'accepts a verified surplus on recovery using the new list alone' {
            $script:pages.Enqueue(@{value=@($first);'@odata.count'=3})
            $script:pages.Enqueue(@{value=@($late,@{userPrincipalName='third'});'@odata.count'=1})
            $read=Read-GraphListComplete -Uri $uri -MembershipKey userPrincipalName
            $read.Complete | Should -BeTrue
            $read.Items.userPrincipalName | Should -Be @('second','third')
            $requests.Count | Should -Be 2
        }
        It 'counts distinct names and follows empty pages with the original headers and query' {
            $script:pages.Enqueue(@{value=@();'@odata.count'=2;'@odata.nextLink'='/v1.0/next?$skiptoken=x%2By'})
            $script:pages.Enqueue(@{value=@($first,@{userPrincipalName=' FIRST '});'@odata.count'=1})
            $script:pages.Enqueue(@{value=@($late);'@odata.count'=1})
            $read = Read-GraphListComplete -Uri $uri -MembershipKey userPrincipalName
            $read.Complete | Should -BeTrue
            $read.Items.userPrincipalName | Should -Be 'second'
            $read.Recovery | Should -Be 'Recovered'
            $requests | Should -Be @(
                ($uri + '&$count=true|eventual')
                'https://directory.invalid/v1.0/next?$skiptoken=x%2By|eventual'
                ($uri + '&$count=true|eventual')
            )
        }
        It 'does not promote second-only members after <_> and remembers the gap' -ForEach @('short','unverified','exception','malformed','later page') {
            $script:pages.Enqueue(@{value=@($first);'@odata.count'=2})
            $second = @{value=@($late);'@odata.count'=2}
            $case = $_
            switch ($case) {
                'exception' { $second='failure' }
                'unverified' { $second.Remove('@odata.count') }
                'malformed' { $second=@{} }
                'later page' {
                    $second['@odata.nextLink']='https://directory.invalid/v1.0/extra'
                    $script:pages.Enqueue($second)
                    $second='failure'
                }
            }
            $script:pages.Enqueue($second)
            foreach ($try in 1,2) {
                $read = Read-GraphListComplete -Uri $uri -MembershipKey userPrincipalName
                $read.Complete | Should -BeFalse
                $read.Items.userPrincipalName | Should -Be 'first'
                $read.FailureReason | Should -Be 'CountShortfall'
            }
            $requests.Count | Should -Be $(if ($case -eq 'later page') {3} else {2})
            Reset-LoaGroupMembershipState -Access Granted
            $script:pages.Enqueue(@{value=@();'@odata.count'=0})
            (Read-GraphListComplete -Uri $uri -MembershipKey userPrincipalName).Complete | Should -BeTrue
        }
        It 'does not repeat for an initial <_>' -ForEach @('overrun','missing','invalid','failed','malformed','unknown member','empty') {
            $page = @{value=@($first);'@odata.count'=0}
            $case = $_
            switch ($case) {
                'missing' { $page.Remove('@odata.count') }
                'invalid' { $page['@odata.count']='-7' }
                'failed' { $page='failure' }
                'malformed' { $page=@{} }
                'unknown member' { $page.value=@(@{}); $page['@odata.count']=1 }
                'empty' { $page.value=@() }
            }
            $script:pages.Enqueue($page)
            $read = Read-GraphListComplete -Uri $uri -MembershipKey userPrincipalName
            $requests.Count | Should -Be 1
            $read.Complete | Should -Be ($case -in 'overrun','missing','invalid','empty')
        }
        It 'does not forward a header to <_>' -ForEach @('https://foreign.invalid/next','//foreign.invalid/next','http://directory.invalid/next','https://directory.invalid:8080/next') {
            $script:pages.Enqueue(@{value=@($first);'@odata.nextLink'=$_})
            $read = Read-GraphListComplete -Uri $uri -Headers @{ConsistencyLevel='eventual'}
            $read.Complete | Should -BeFalse
            $read.Items.Count | Should -Be 1
            $requests.Count | Should -Be 1
        }

        It 'rejects a singleton array masquerading as a reverse group id' {
            $script:pages.Enqueue(@{value=@(@{id=@([guid]::Empty.ToString())});'@odata.count'=1})
            $read = Read-GraphListComplete -Uri $uri -MembershipKey id
            $read.Complete | Should -BeFalse
            $read.FailureReason | Should -Be 'InvalidIdentity'
        }
        It 'reports one numeric diagnostic for a surplus, without a second traversal' {
            $script:pages.Enqueue(@{value=@($first,$late);'@odata.count'=1})
            $read = Read-GraphListComplete -Uri $uri -MembershipKey userPrincipalName
            $read.Complete | Should -BeTrue
            $requests.Count | Should -Be 1
            Should -Invoke Write-Log -ParameterFilter { $Message -match 'surplus.*2.*1' } -Times 1 -Exactly
        }
        It 'a corrected Defender expansion does not replace the first read of a staged policy' {
            Mock Invoke-MgGraphRequest { 1 }
            $script:pages.Enqueue(@{value=@($first);'@odata.count'=2})
            $script:pages.Enqueue(@{value=@($late);'@odata.count'=1})
            $script:pages.Enqueue(@{value=@()})
            $defender = Resolve-GroupMembersWithCache -GroupId fixture -CheckCount
            $defender.Contains('second') | Should -BeTrue
            $staged = Resolve-GroupMembersWithCache -GroupId fixture
            $staged.Contains('first') | Should -BeTrue
            $staged.Contains('second') | Should -BeFalse
            $requests.Count | Should -Be 2
            Should -Invoke Invoke-MgGraphRequest -Times 1 -Exactly
        }
        It 'retains the size marker across Defender and direct policy reads' {
            Mock Invoke-MgGraphRequest { 10001 }
            foreach ($flag in $true,$false) {
                (Resolve-GroupMembersWithCache -GroupId fixture -CheckCount:$flag).Contains('[ALL_TENANT]') | Should -BeTrue
            }
            Should -Invoke Invoke-MgGraphRequest -Times 1 -Exactly
            Should -Invoke Write-Log -Times 1 -Exactly -ParameterFilter { $Message -match '10001' -and $Message -notmatch 'fixture' }
        }
        It 'retains the staged prefix when Defender reads through a continued empty page' {
            Mock Invoke-MgGraphRequest { 1 }
            $script:pages.Enqueue(@{value=@();'@odata.nextLink'='https://directory.invalid/v1.0/more'})
            $script:pages.Enqueue(@{value=@($late)})
            function Get-MgContext { @{ Environment='Offline' } }
            function Get-MgEnvironment { param($Name) @{Name=$Name;GraphEndpoint='https://directory.invalid'} }
            (Resolve-GroupMembersWithCache -GroupId fixture -CheckCount).Contains('second') | Should -BeTrue
            (Resolve-GroupMembersWithCache -GroupId fixture -NoCircuitBreaker).Count | Should -Be 0
            $requests.Count | Should -Be 2
        }
        It 'checks a headerless discovery continuation before sending a request' {
            $script:pages.Enqueue(@{value=@($first);'@odata.nextLink'='https://other.invalid/new'})
            $read = Read-GraphListComplete -Uri $uri -ValidateOrigin
            $read.Complete | Should -BeFalse
            $read.Items.Count | Should -Be 1
            $requests.Count | Should -Be 1
        }
    }
}
Describe 'Membership paging through the real retry wrapper' {
    InModuleScope Helpers {
        It 'redacts a headerless discovery address during retry' {
            $script:tries = 0
            $script:messages = [Collections.Generic.List[string]]::new()
            Mock Write-Log { $script:messages.Add($Message) }
            Mock Start-Sleep {}
            Mock Invoke-MgGraphRequest {
                $script:tries++
                if ($script:tries -gt 1) { return @{value=@()} }
                $ex = [Exception]::new('throttle')
                Add-Member -InputObject $ex -NotePropertyName Response -NotePropertyValue @{StatusCode=429}
                throw $ex
            }
            (Read-GraphListComplete -Uri 'v1.0/groups/ZZCANARY' -ValidateOrigin).Complete | Should -BeTrue
            $tries | Should -Be 2
            ($messages -join ' ') | Should -Match '429'
            ($messages -join ' ') | Should -Not -Match 'ZZCANARY|v1.0/groups'
        }
        It 'keeps prior positives on a rejected token after throttling without logging the token' {
            Reset-LoaGroupMembershipState -Access Granted
            $script:tries = 0
            $script:messages = [Collections.Generic.List[string]]::new()
            Mock Write-Log { $script:messages.Add($Message) }
            Mock Start-Sleep {}
            Mock Invoke-MgGraphRequest {
                $script:tries++
                if ($script:tries -eq 1) {
                    return @{value=@(@{userPrincipalName='positive'});'@odata.count'=2;'@odata.nextLink'='https://directory.invalid/next?$skiptoken=ZZCANARY'}
                }
                $ex = [Exception]::new('DirectoryPageTokenNotFoundException')
                Add-Member -InputObject $ex -NotePropertyName Response -NotePropertyValue @{StatusCode=$(if ($script:tries -eq 2) {429} else {400})}
                throw $ex
            }
            $read = Read-GraphListComplete -Uri 'https://directory.invalid/members?$select=userPrincipalName' -MembershipKey userPrincipalName
            $read.Complete | Should -BeFalse
            $read.FailureReason | Should -Be 'PagingFailure'
            $read.Items.userPrincipalName | Should -Be 'positive'
            $tries | Should -Be 3
            ($messages -join ' ') | Should -Not -Match 'ZZCANARY|directory.invalid'
        }
    }
}
