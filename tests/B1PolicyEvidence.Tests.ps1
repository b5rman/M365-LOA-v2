BeforeAll {
    foreach ($m in 'Helpers','EntraCollection') { Import-Module "$PSScriptRoot/../modules/$m.psm1" -Force -DisableNameChecking }
    function script:Collect { Get-EntraData -SkuInventoryData @{IdToUpn=@{known='person'}} -SkippedWarnings $global:c2.Warnings -WarningAction SilentlyContinue 6>$null }
}
Describe 'C2 policy and directory evidence' {
    BeforeEach {
        Reset-LoaGroupMembershipState -Access Granted
        $id=[guid]::NewGuid().ToString()
        $global:c2=@{
            Id=$id; Policies=@(); Eligibility=@(); Assignment=@(); Roles=@(); Size=1
            Warnings=[Collections.Generic.List[string]]::new()
            Members=@(@{userPrincipalName='positive'})
        }
        $global:c2.Policies=@(@{id='p';displayName='same';state='enabled';conditions=@{users=@{includeGroups=@($id)}}})
        Mock Get-MgContext -ModuleName Helpers { @{Environment='Global'} }
        Mock Get-MgEnvironment -ModuleName Helpers { @{Name='Global';GraphEndpoint='https://graph.microsoft.com'} }
        Mock Get-MgDirectoryRole -ModuleName EntraCollection { $global:c2.Roles }
        Mock Invoke-GraphWithRetry -ModuleName EntraCollection { @{value=@()} }
        Mock Invoke-MgGraphRequest -ModuleName Helpers { $global:c2.Size }
        Mock Invoke-GraphWithRetry -ModuleName Helpers {
            $d=$global:c2
            if ($Uri -like '*skiptoken=bad') { throw 'ZZCANARY' }
            if ($Uri -like '*conditionalAccess/policies*') {
                if ($d.EmptyFirst -and $Uri -notlike '*skiptoken=more') {return @{value=@();'@odata.nextLink'="$Uri&`$skiptoken=more"}}
                $reply=@{value=$d.Policies}
                if ($d.Broken) { $reply['@odata.nextLink']="$Uri&`$skiptoken=bad" }
                return $reply
            }
            if ($Uri -like '*directory/roleEligibilityScheduleInstances*') { return @{value=$d.Eligibility} }
            if ($Uri -like '*directory/roleAssignmentScheduleInstances*') { if ($d.FailSchedule) { throw 'ZZCANARY' }; return @{value=$d.Assignment} }
            if ($Uri -like '*directoryRoles/*/members') {return @{value=@(@{'@odata.type'='#microsoft.graph.group';id=$d.Id})}}
            if ($Uri -like '*transitiveMembers/*') {
                $reply=@{value=$d.Members;'@odata.count'=$d.Size}
                if ($d.Partial) { $reply['@odata.nextLink']="https://graph.microsoft.com/$Uri&`$skiptoken=bad" }
                return $reply
            }
            @{value=@()}
        }
    }
    AfterEach { Remove-Variable c2 -Scope Global }
    It 'rejects malformed <_> on an otherwise applicable policy and preserves valid policies' -ForEach 'includeGuestsOrExternalUsers','excludeGuestsOrExternalUsers' {
        $key=$_
        $users=@{includeUsers=@('All')}
        $global:c2.Policies+=@{id='guest';state='enabled';conditions=@{users=$users}}
        foreach ($target in @{},'invalid',@{guestOrExternalUserTypes=@('bad')},@{guestOrExternalUserTypes='  '},$null,@{guestOrExternalUserTypes='b2bCollaborationGuest'}) {
            $users[$key]=$target
            $valid=$null -eq $target -or $target.guestOrExternalUserTypes -eq 'b2bCollaborationGuest'
            $r=Collect
            $r.CaDataLoaded | Should -Be $valid
            $r.CaPoliciesSkipped | Should -Be ([int](-not $valid))
            $r.CaPoliciesScoped.PolicyKey | Should -Be @('p')
            $r.CaPoliciesIncludeAll.Count | Should -Be ([int]$valid)
        }
    }
    It 'collects both general group shortfall schedules through the policy reader' {
        . "$PSScriptRoot/B1Parity/Shortfall.ps1"
        $cases=@(Get-B1ShortfallSchedules | Where-Object { $_ -like 'GroupGeneral*' })
        $cases | Should -Be @('GroupGeneralIn','GroupGeneralOut')
        $dir=@{Policies=[Collections.Generic.List[object]]::new();Groups=@{credit=@{Key=$id}}}
        foreach ($name in $cases) {
            Reset-LoaGroupMembershipState -Access Granted
            Set-B1ShortfallDirectory $dir $name
            $global:c2.Policies=@($dir.Policies)
            $global:c2.Size=2
            $r=Collect
            $r.GroupReadEvidence[$id].Complete | Should -BeFalse
            $r.MembershipGaps.Inclusions | Should -Be ([int]($name -eq 'GroupGeneralIn'))
            $r.MembershipGaps.Exclusions | Should -Be ([int]($name -eq 'GroupGeneralOut'))
        }
    }
    It 'handles workload scope <_> without masking invalid policies' -ForEach 'absent','empty','null','explicit','invalid','broken users','broken guests','missing key','no targets','string' {
        $p=@{id='work';state='enabled';conditions=@{clientApplications=@{includeServicePrincipals=@('ServicePrincipalsInMyTenant')}}}
        $valid=$_ -in 'absent','empty','null','explicit'
        switch ($_) {
            'empty' { $p.conditions.users=@{includeUsers=@();includeGroups=@();includeRoles=@()} }
            'null' { $p.conditions.users=$null }
            'explicit' { $p.conditions.clientApplications.includeServicePrincipals=@($id) }
            'no targets' { $p.conditions.clientApplications.includeServicePrincipals=@() }
            'string' { $p.conditions.clientApplications.includeServicePrincipals='bad' }
            'invalid' { $p.conditions.clientApplications.includeServicePrincipals=@('bad') }
            'broken users' { $p.conditions.users=@{includeUsers=''} }
            'broken guests' { $p.conditions.users=@{includeGuestsOrExternalUsers=@{bad=1}} }
            'missing key' { $p.Remove('id') }
        }
        $global:c2.Policies+=$p
        $r=Collect
        $r.CaDataLoaded | Should -Be $valid
        $r.CaPoliciesSkipped | Should -Be ([int](-not $valid))
        $r.CaPoliciesScoped.PolicyKey | Should -Be @('p')
        $r.CaPoliciesIncludeAll.Count | Should -Be 0
    }
    It 'counts priced reviews on a <_> gap even without an unread group' -ForEach 'Eligibility','Assignment','schedule' {
        $d=$global:c2
        if ($_ -eq 'schedule') { $d.FailSchedule=$true } else {
            $d[$_]=@(@{principalId='unknown';principal=@{id='unknown'};roleDefinitionId='role';assignmentType='Activated'})
        }
        $d.Eligibility+=@{principalId='known';roleDefinitionId='role'}
        $r=Collect
        $r.PimDataLoaded | Should -BeFalse
        $r.PimEligibleRoles.ContainsKey('person') | Should -BeTrue
        $r.MembershipGaps.Pim | Should -Be 0
        $r.MembershipGaps.PimSchedule | Should -BeTrue
        ($d.Warnings -join ' ') | Should -Not -Match 'PIM role schedules'
        $warning=Get-LoaMembershipWarning $r.MembershipGaps 3
        $warning | Should -Match 'schedules or principal types.*review: 3\.'
        $warning | Should -Not -Match 'ZZCANARY|unknown|membership was incomplete'
        Get-LoaMembershipWarning $r.MembershipGaps 3 | Should -BeNullOrEmpty
    }
    It 'audit narrative retains an unread exclusion after a <_> first page' -ForEach 'positive','continued empty' {
        Import-Module "$PSScriptRoot/../modules/SummaryEngine.psm1" -DisableNameChecking
        Mock Get-MgContext -ModuleName EntraCollection {
            @{ Scopes=@('PrivilegedEligibilitySchedule.Read.AzureADGroup','PrivilegedAssignmentSchedule.Read.AzureADGroup',
                'RoleManagementPolicy.Read.AzureADGroup','AccessReview.Read.All','EntitlementManagement.Read.All') }
        }
        $d = $global:c2
        $d.Partial = $true
        if ($_ -eq 'continued empty') { $d.Members = @() }
        $d.Policies[0].conditions.users = @{includeUsers=@('All');excludeGroups=@($id,$id)}
        $entry = Get-Content "$PSScriptRoot/../Invoke-M365LOA.ps1" -Raw
        $first = $entry.IndexOf('# 3-0. Purview')
        $submit = [scriptblock]::Create($entry.Substring($first,$entry.IndexOf('# 3a. Graph reports')-$first))
        $first = $entry.IndexOf('# 3h. Purview')
        $drain = [scriptblock]::Create($entry.Substring($first,$entry.IndexOf('# STAGE 4:')-$first))
        $first = $entry.IndexOf('$membershipWarning = Get-LoaMembershipWarning')
        $final = [scriptblock]::Create($entry.Substring($first,$entry.IndexOf('if ($userFailCount -gt 0)', $first)-$first))
        $SkippedWarnings = $d.Warnings
        $SkipAuditLog = $false
        $OutputProfile = 'Standard'
        $_pricedPimAccounts = @()
        $_roleEvidenceOpenCount = 0
        $logs = [Collections.Generic.List[string]]::new()
        function Write-Log { param($Message,$Level) $logs.Add($Message) }
        function Get-AuditLogDefaultResult { @{} }
        function Get-UnifiedAuditLogIngestionState { $true }
        function Start-AuditLogQueries { $SkippedWarnings.Add('temporary delay'); @{ Submitted=$true; SubmitThrottled=$true } }
        function Complete-AuditLogQueries { @{} }
        function Get-LoaAuditCollectionOutcome {
            @{ State='Recovered'; RecoveredSubmission=$true; Planned=39; Drained=39; CompleteFamilies=3 }
        }
        . $submit
        $EntraData = Collect
        Should -Invoke Invoke-GraphWithRetry -ModuleName Helpers -Times 1 -Exactly -ParameterFilter { $Uri -like '*skiptoken=bad' }
        $EntraData.MembershipGaps.Groups | Should -Be 1
        $EntraData.MembershipGaps.Exclusions | Should -Be 1
        . $drain
        . $final 3>$null
        $SkippedWarnings.Count | Should -Be 1 -Because ($SkippedWarnings -join ' | ')
        $logs | Should -Contain 'Data collection completed with 1 warning(s)'
        $path = Export-OptimizationSummaryText -UserRows @([pscustomobject]@{'Assessment Category'='No Findings'}) -SummaryRows @([pscustomobject]@{Tier=2}) `
            -OutputFolder $TestDrive -SkippedWarnings $SkippedWarnings -AuditLogOutcome $AuditLogOutcome
        $text = Get-Content $path -Raw
        $text | Should -Match 'after an initial submission delay'
        $text | Should -Match 'DATA COLLECTION WARNINGS \(1 issue'
        $text | Should -Match 'Membership could not be verified for 1 group\(s\).*Unresolved exclusions: 1\.'
        $text | Should -Not -Match "temporary delay|ZZCANARY|$id"
    }

    It 'retains a failed large exclusion as a pricing marker only, Exchange first <_>' -ForEach $true,$false {
        $d=$global:c2
        $d.Size=10001
        $d.Partial=$true
        $d.Policies[0].conditions.users=@{includeUsers=@('All');excludeGroups=@($id)}
        $d.Assignment=@(@{principalId=$id;principal=@{'@odata.type'='#microsoft.graph.group'};roleDefinitionId='role';assignmentType='Activated'})
        if ($_) { $null=Resolve-GroupMembersWithCache $id -CheckCount }
        $r=Collect
        $r.MembershipGaps.Exclusions | Should -Be 1
        $r.MembershipGaps.Inclusions | Should -Be 0
        $r.CaPoliciesIncludeAll[0].ExcludedUpns | Should -Be @('[ALL_TENANT]')
        $r.PimActiveRoles.ContainsKey('positive') | Should -BeTrue
        $r.PimActiveRoles.ContainsKey('[ALL_TENANT]') | Should -BeFalse
        $r.GroupReadEvidence[$id].Complete | Should -BeFalse
        Should -Invoke Invoke-MgGraphRequest -ModuleName Helpers -Times 1 -Exactly
    }
    It 'uses one snapshot for equal counts and refreshes the names next run' {
        (Collect).GroupReadEvidence[$id].Members.Contains('positive') | Should -BeTrue
        $global:c2.Members=@(@{userPrincipalName='later'})
        (Collect).GroupReadEvidence[$id].Members.Contains('positive') | Should -BeTrue
        Reset-LoaGroupMembershipState -Access Granted
        $r=Collect
        $r.GroupReadEvidence[$id].Members.Contains('later') | Should -BeTrue
        $r.GroupReadEvidence[$id].Members.Contains('positive') | Should -BeFalse
        Should -Invoke Invoke-GraphWithRetry -ModuleName Helpers -Exactly -Times 2 -ParameterFilter { $Uri -like '*transitiveMembers/*' }
    }
    It 'excludes <_> policies before collecting group evidence or offering review candidates' -ForEach 'disabled','enabledForReportingButNotEnforced' {
        $global:c2.Policies[0].state=$_
        $r=Collect
        $r.CaPolicyListComplete | Should -BeTrue
        $r.CaPoliciesSkipped | Should -Be 0
        $r.CaPoliciesScoped | Should -BeNullOrEmpty
        $r.CaPoliciesIncludeAll | Should -BeNullOrEmpty
        $r.GroupReadEvidence.ContainsKey($id) | Should -BeFalse
    }
    It 'keeps valid pages after an empty continuation, deduplicates by key only' {
        $global:c2.EmptyFirst=$true
        $global:c2.Policies+=@($global:c2.Policies[0],@{id='q';state='enabled';displayName='same';conditions=$global:c2.Policies[0].conditions})
        $r=Collect
        $r.CaPolicyListComplete | Should -BeTrue
        $r.CaPoliciesScoped.PolicyKey | Should -Be @('p','q')
    }
    It 'retains valid scope with <_> and marks the list incomplete' -ForEach @('broken','malformed') {
        if ($_ -eq 'broken') { $global:c2.Broken=$true } else {
            $global:c2.Policies+=@(@{},@{state='disabled'},@{state='enabledForReportingButNotEnforced'},@{state='enabled';id='bad';conditions=@{users=@{}}})
        }
        $r=Collect
        $r.CaDataLoaded | Should -BeFalse
        $r.CaPolicyListComplete | Should -BeFalse
        $r.CaPoliciesSkipped | Should -Be $(if ($global:c2.Broken) {0} else {2})
        $r.CaPoliciesScoped[0].IncludedUpns.Contains('positive') | Should -BeTrue
        $global:c2.Warnings -join ' ' | Should -Match 'Conditional Access'
        $global:c2.Warnings -join ' ' | Should -Not -Match 'ZZCANARY'
    }
    It 'shares partial evidence across active roles, both directions and <_>' -ForEach 'Eligibility','Assignment' {
        $d=$global:c2
        $d.Partial=$true
        $d.Roles=@([pscustomobject]@{Id='active';RoleTemplateId='r';DisplayName='Synthetic'})
        $d[$_]=@(@{principalId=$id;principal=@{'@odata.type'='#microsoft.graph.group'};roleDefinitionId='role';assignmentType='Activated'})
        $d.Policies[0].conditions.users.excludeGroups=@($id)
        $r=Collect
        $r.PimDataLoaded | Should -BeFalse
        $r.AdminRolesComplete | Should -BeFalse
        $r.CaDataLoaded | Should -BeTrue
        $r.RoleTemplateMembers.r.Contains('positive') | Should -BeTrue
        $r.PimEligibleRoles.ContainsKey('positive') | Should -Be ($_ -eq 'Eligibility')
        $r.PimActiveRoles.ContainsKey('positive') | Should -Be ($_ -eq 'Assignment')
        $r.GroupReadEvidence[$id].Cause | Should -Be 'PagingFailure'
        $r.MembershipGaps.Groups | Should -Be 1
        $r.MembershipGaps.Inclusions | Should -Be 1
        $r.MembershipGaps.Exclusions | Should -Be 1
        Should -Invoke Invoke-GraphWithRetry -ModuleName Helpers -Exactly -Times 2 -ParameterFilter { $Uri -like '*transitiveMembers/*' }
    }
    It 'does not mistake an unresolved principal for a group or a service principal' {
        $global:c2.Policies=@()
        $global:c2.Eligibility=@(@{principalId='known';roleDefinitionId='a'},@{principalId='app';roleDefinitionId='b';principal=@{'@odata.type'='#microsoft.graph.servicePrincipal'}})
        (Collect).PimDataLoaded | Should -BeTrue
        $global:c2.Eligibility+=@{principalId='unknown';roleDefinitionId='c'}
        $r=Collect
        $r.PimDataLoaded | Should -BeFalse
        $r.PimEligibleRoles.ContainsKey('person') | Should -BeTrue
        Should -Invoke Invoke-GraphWithRetry -ModuleName Helpers -Exactly -Times 0 -ParameterFilter { $Uri -like '*transitiveMembers/*' }
    }
    It 'marks holder evidence incomplete despite a persistent role shortfall and records the cause' {
        $global:c2.Size=2
        $global:c2.Roles=@([pscustomobject]@{Id='active';RoleTemplateId='r';DisplayName='Synthetic'})
        $r=Collect
        $r.GroupReadEvidence[$id].Cause | Should -Be 'CountShortfall'
        $r.GroupReadEvidence[$id].Recovery | Should -Be 'StillShort'
        $r.AdminRolesComplete | Should -BeFalse
        $r.RoleTemplateMembers.r.Contains('positive') | Should -BeTrue
    }
    It 'keeps a failed large inclusion price separate from verified PIM members' {
        $global:c2.Size=10001
        $global:c2.Partial=$true
        $global:c2.Eligibility=@(@{principalId=$id;principal=@{'@odata.type'='#microsoft.graph.group'};roleDefinitionId='role'})
        $r=Collect
        $r.PimDataLoaded | Should -BeFalse
        $r.CaPoliciesIncludeAll.Count | Should -Be 1
        $r.PimEligibleRoles.ContainsKey('positive') | Should -BeTrue
        $r.PimEligibleRoles.ContainsKey('[ALL_TENANT]') | Should -BeFalse
    }
    It 'keeps permission-only gaps in both policy directions, active roles and <_>' -ForEach 'Eligibility','Assignment' {
        Reset-LoaGroupMembershipState -Access Missing
        Set-LoaGroupVisibility @{Id=$id;Visibility='HiddenMembership'}
        $d=$global:c2
        $d.Size=0
        $d.Members=@()
        $d.Roles=@([pscustomobject]@{Id='active';RoleTemplateId='r';DisplayName='Synthetic'})
        $d[$_]=@(@{principalId=$id;principal=@{'@odata.type'='#microsoft.graph.group'};roleDefinitionId='role';assignmentType='Activated'})
        $d.Policies+=@(@{id='q';state='enabled';displayName='same';conditions=@{users=@{includeUsers=@('All');excludeGroups=@($id)}}})
        $r=Collect
        $r.PimDataLoaded | Should -BeFalse
        $r.AdminRolesComplete | Should -BeFalse
        $r.CaDataLoaded | Should -BeTrue
        $r.GroupReadEvidence[$id].Cause | Should -Be 'MembershipAccess'
        $r.MembershipGaps.Groups | Should -Be 1
        $r.MembershipGaps.Inclusions | Should -Be 1
        $r.MembershipGaps.Exclusions | Should -Be 1
        $r.MembershipGaps.Pim | Should -Be 1
        $r.CaPoliciesIncludeAll[0].ExcludedUpns.Count | Should -Be 0
        $r.CaPoliciesScoped[0].IncludedUpns.Count | Should -Be 0
        $message=Get-LoaMembershipWarning $r.MembershipGaps 2
        $message | Should -Match 'Member.Read.Hidden.*1 group.*inclusions: 1.*exclusions: 1.*review: 2'
        $message | Should -Not -Match $id
        Get-LoaMembershipWarning $r.MembershipGaps 2 | Should -BeNullOrEmpty
        Should -Invoke Invoke-GraphWithRetry -ModuleName Helpers -Exactly -Times 1 -ParameterFilter { $Uri -like '*transitiveMembers/*' }
    }
    It 'rejects a null or non-list policy response' -ForEach @(@{Body=$null},@{Body='malformed'}) {
        $global:c2.Policies=$Body
        (Collect).CaPolicyListComplete | Should -BeFalse
    }
    It 'does not carry a failed expansion to the next run or read it again in the same run' {
        $global:c2.Partial=$true
        $first=Collect
        $global:c2.Partial=$false
        (Collect).GroupReadEvidence[$id].Complete | Should -BeFalse
        $first.GroupReadEvidence[$id].Complete | Should -BeFalse
        Reset-LoaGroupMembershipState -Access Granted
        (Collect).GroupReadEvidence[$id].Complete | Should -BeTrue
        Get-LoaMembershipWarning | Should -BeNullOrEmpty
    }
    It 'never presents a failed expansion as a measured large group, Exchange first <_>' -ForEach $true,$false {
        $global:c2.Size=10001
        $global:c2.Partial=$true
        if ($_) { (Resolve-GroupMembersWithCache $id -CheckCount).Contains('[ALL_TENANT]') | Should -BeTrue }
        $r=Collect
        $r.GroupReadEvidence[$id].Large | Should -BeTrue
        $r.GroupReadEvidence[$id].Complete | Should -BeFalse
        $r.GroupReadEvidence[$id].Members.Contains('positive') | Should -BeTrue
        $r.CaPoliciesIncludeAll.Count | Should -Be 1
        Should -Invoke Invoke-MgGraphRequest -ModuleName Helpers -Times 1 -Exactly
    }
    It 'uses the exact list after a cached size approximation when expansion succeeds' {
        $global:c2.Size=10001
        (Resolve-GroupMembersWithCache $id -CheckCount).Contains('[ALL_TENANT]') | Should -BeTrue
        $global:c2.Size=1
        $r=Collect
        $r.GroupReadEvidence[$id].Complete | Should -BeTrue
        $r.CaPoliciesIncludeAll.Count | Should -Be 0 -Because 'a successful expansion replaces the earlier size approximation'
        $r.CaPoliciesScoped.Count | Should -Be 1
        $r.CaPoliciesScoped[0].IncludedUpns.Contains('positive') | Should -BeTrue
        $r.MembershipGaps.Groups | Should -Be 0
        Get-LoaMembershipWarning $r.MembershipGaps | Should -BeNullOrEmpty
        Should -Invoke Invoke-MgGraphRequest -ModuleName Helpers -Times 1 -Exactly
    }
    It 'counts distinct emitted priced Review accounts on <_>' -ForEach 'group','schedule','both' {
        $entry=Get-Content "$PSScriptRoot/../Invoke-M365LOA.ps1" -Raw
        $ast=[Management.Automation.Language.Parser]::ParseInput($entry,[ref]$null,[ref]$null)
        $block=$ast.Find({param($n) $n -is [Management.Automation.Language.IfStatementAst] -and $n.Extent.Text.StartsWith('if ($EntraData.MembershipGaps.Pim')},$true)
        $block | Should -Not -BeNullOrEmpty
        $count=[scriptblock]::Create($block.Extent.Text)
        $emit=[scriptblock]::Create((($entry -split "\r?\n" | Where-Object { $_ -match '\$membershipWarning\b' }) -join "`n"))
        $EntraData=@{MembershipGaps=@{Groups=1;Inclusions=0;Exclusions=0;Pim=[int]($_ -ne 'schedule');PimSchedule=($_ -ne 'group')}}
        $SkippedWarnings=[Collections.Generic.List[string]]::new()
        $_pricedPimAccounts=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($upn in 'one','two','TWO','zero','hidden') {
            $recommendations=@(if ($upn -ne 'hidden') { @{Tag='ENTRA_P2_DOWNGRADE';Confidence='Review';Savings=$(if ($upn -eq 'zero') {0} else {32.76})} })
            & $count
        }
        $lines=@(& $emit 3>&1)
        $lines.Count | Should -Be 1
        $SkippedWarnings.Count | Should -Be 1
        $SkippedWarnings[0] | Should -Match 'review: 2\.'
    }
}
