# Offline tests. The same group is requested by several collectors in one run.
BeforeAll {
    $root=Split-Path $PSScriptRoot
    foreach ($module in 'Helpers','SkuInventory','EntraCollection','ComplianceCollection','OutputWriter') {
        Import-Module "$root/modules/$module.psm1" -Force -DisableNameChecking
    }
}
Describe 'Hidden membership access' {
    BeforeEach {
        Reset-LoaGroupMembershipState -Access Missing
        Mock Write-Log -ModuleName Helpers {}
        Mock Invoke-MgGraphRequest -ModuleName Helpers { 0 }
        Mock Invoke-GraphWithRetry -ModuleName Helpers {
            if ($Uri -like '*visibility*') { throw 'ZZCANARY' }
            @{value=@();'@odata.count'=0}
        }
    }
    It 'does not let a successful empty reply settle <Class> with <Access> consent' -ForEach @(
        @{Class='HiddenMembership';Access='Missing'}
        @{Class='HiddenMembership';Access='Unverified'}
        @{Class='Unresolved';Access='Missing'}
        @{Class='Unresolved';Access='Unverified'}
    ) {
        Reset-LoaGroupMembershipState -Access $Access
        if ($Class -eq 'HiddenMembership') { Set-LoaGroupVisibility -Group @{Id='fixture';Visibility=$Class} }
        foreach ($counted in $true,$false) {
            $failed=$false
            $users=Resolve-GroupMembersWithCache -GroupId fixture -CheckCount:$counted -ResolutionFailed ([ref]$failed)
            $users.Count | Should -Be 0
            $failed | Should -BeTrue
        }
        & (Get-Module Helpers) {
            $script:MembershipSizes['fixture'] | Should -BeNullOrEmpty
            @($script:MembershipReads.Values).Count | Should -Be 1
            @($script:MembershipReads.Values)[0].Complete | Should -BeFalse
            @($script:MembershipReads.Values)[0].FailureReason | Should -Be 'MembershipAccess'
            $script:__groupMemberCache.ContainsKey('fixture') | Should -BeFalse
            $script:StagedGroupMembers.ContainsKey('fixture') | Should -BeFalse
        }
        $failed=$false
        $again=Resolve-GroupMembersWithCache fixture -NoCircuitBreaker -ResolutionFailed ([ref]$failed)
        $again.Count | Should -Be 0
        $failed | Should -BeTrue
        Should -Invoke Invoke-GraphWithRetry -ModuleName Helpers -Times 1 -Exactly -ParameterFilter { $Uri -like 'https://*/transitiveMembers/*' }
        $app=& (Get-Module EntraCollection) { Get-IntuneAppGroupMember -GroupId fixture -CheckCount }
        $app.Failed | Should -BeTrue
        $role=& (Get-Module EntraCollection) { Get-IntuneAppGroupMember -GroupId fixture }
        $role.AccessUncertain | Should -BeTrue
        $role.ReadFailed | Should -BeFalse
        Should -Invoke Invoke-GraphWithRetry -ModuleName Helpers -Times $(if ($Class -eq 'Unresolved') {1} else {0}) -Exactly -ParameterFilter { $Uri -like '*visibility*' -and $RedactRequest }
    }
    It 'allows a genuine empty read of <Class> with <Access> consent' -ForEach @(
        @{Class='HiddenMembership';Access='Granted'}
        @{Class='Private';Access='Missing'}
        @{Class='Public';Access='Unverified'}
        @{Class=$null;Access='Missing'}
    ) {
        Reset-LoaGroupMembershipState -Access $Access
        Set-LoaGroupVisibility -Group ([pscustomobject]@{Id='fixture';Visibility=$Class})
        $failed=$false
        $users=Resolve-GroupMembersWithCache -GroupId fixture -CheckCount -ResolutionFailed ([ref]$failed)
        $users.Count | Should -Be 0
        $failed | Should -BeFalse
        Should -Invoke Invoke-GraphWithRetry -ModuleName Helpers -Times 0 -Exactly -ParameterFilter { $Uri -like '*visibility*' }
    }
    It 'recovers both members on a new verified run and preserves known positives' {
        Set-LoaGroupVisibility -Group @{Id='fixture';Visibility='HiddenMembership'}
        Mock Invoke-GraphWithRetry -ModuleName Helpers { @{value=@(@{userPrincipalName='positive'});'@odata.count'=1} }
        $failed=$false
        (Resolve-GroupMembersWithCache fixture -CheckCount -ResolutionFailed ([ref]$failed)).Contains('positive') | Should -BeTrue
        $failed | Should -BeTrue
        Reset-LoaGroupMembershipState -Access Granted
        Mock Invoke-GraphWithRetry -ModuleName Helpers { @{value=@(@{userPrincipalName='positive'},@{userPrincipalName='other'});'@odata.count'=2} }
        (Resolve-GroupMembersWithCache fixture -CheckCount -ResolutionFailed ([ref]$failed)).Count | Should -Be 2
        $failed | Should -BeFalse
        Get-LoaMembershipWarning | Should -BeNullOrEmpty
    }
    It 'keeps hidden membership unavailable through group inventory and CSV, separate from known counts' {
        & (Get-Module SkuInventory) {
            function script:Get-MgSubscribedSku { param([switch]$All) }
            function script:Get-MgDeviceManagementVirtualEndpointCloudPc { param([switch]$All, $Property) }
            function script:Get-MgOrganization {}
            function script:Get-MgGroup { [CmdletBinding()]param([switch]$All, $Property) }
        }
        Mock Get-MgGroup -ModuleName SkuInventory {
            foreach ($name in 'hidden','zero','two','unknown','unused') {
                [pscustomobject]@{
                    Id=$name;DisplayName=$name
                    Visibility=if ($name -eq 'hidden') {'HiddenMembership'}
                    AssignedLicenses=@(if($name -ne 'unused') { @{SkuId='sku'} })
                }
            }
        }
        Mock Write-Log -ModuleName SkuInventory {}
        Mock Invoke-GraphWithRetry -ModuleName SkuInventory {
            if ($Uri -like '*/members/*') {
                if ($Uri -like '*/two/*') {return 2}
                if ($Uri -like '*/unknown/*') {throw 'unavailable'}
                return 0
            }
            @{value=@()}
        }
        $inventory=Get-TenantSkuInventory -SkuData (Initialize-SkuData -ScriptRoot $root) -ConnectionState @{ExoConnected=$false} -SkipArchiveSize -WarningAction SilentlyContinue
        Should -Invoke Get-MgGroup -ModuleName SkuInventory -Times 1 -Exactly -ParameterFilter { $All -and $Property -contains 'Visibility' }
        Test-LoaMembershipUnavailable unused | Should -BeFalse
        Should -Invoke Invoke-GraphWithRetry -ModuleName Helpers -Times 0 -Exactly -ParameterFilter { $Uri -like '*visibility*' }
        $groups=$inventory.GroupLicenseInventory
        $groups.Count | Should -Be 4
        Export-LicenseGroupsCsv -GroupInventory $groups -OutputFolder $TestDrive -Timestamp 'fixture' | Out-Null
        $rows=Import-Csv "$TestDrive/M365_LicenseGroups_fixture.csv"
        foreach ($g in $rows) {
            $g.'Member Count' | Should -BeExactly (@{hidden='-1';zero='0';two='2';unknown='-1'}[$g.'Group Name'])
        }
    }

    It 'withholds direct-only totals for mixed hidden membership counts, preserving known totals and overlaps' {
        $source=Get-Content "$root/postprocess/M365-Heatmap.ps1" -Raw
        $start=$source.IndexOf('$_skuGroupTotals = @{}')
        $end=$source.IndexOf("`n",$source.IndexOf('} | Sort-Object -Stable',$start))
        $groupRows=foreach ($pair in @(@('A',2),@('A',-1),@('B',0),@('C',2))) {
            [pscustomobject]@{'Group Name'=$pair[0];'Assigned Licenses'=$pair[0];'Member Count'=$pair[1];'Also Direct'=1}
        }
        $skuInvLookup=@{}
        foreach ($key in 'A','B','C') { $skuInvLookup[$key]=@{Consumed=5;Total=8} }
        . ([scriptblock]::Create($source.Substring($start,$end-$start)))
        ($groupJs | Where-Object name -eq 'A').directOnly | Should -Be @(-1,-1)
        ($groupJs | Where-Object name -eq 'B').directOnly | Should -Be 5
        ($groupJs | Where-Object name -eq 'C').directOnly | Should -Be 3
        $groupJs.direct | Should -Be @(1,1,1,1)
    }
    It 'pins the membership inventory, including distinct calls in one function' {
        function Get-MembershipRoutes($file) {
            $pattern='transitiveMembers|/members|transitiveMemberOf|/memberOf|Get-MgGroupMember|Get-MgGroupTransitiveMember|Get-MgUserMemberOf|Get-MgUserTransitiveMemberOf|checkMemberGroups|getMemberGroups|checkMemberObjects|getMemberObjects|administrativeUnits|Get-MgDirectoryRoleMember|Resolve-GroupMembersWithCache|Get-LoaGroupReadEvidence'
            $source=[IO.File]::ReadAllText($file.FullName)
            if ($source -notmatch $pattern) { return }
            $tree=[Management.Automation.Language.Parser]::ParseInput($source,[ref]$null,[ref]$null)
            foreach ($node in $tree.FindAll({param($n)
                ($n -is [Management.Automation.Language.StringConstantExpressionAst] -or
                 $n -is [Management.Automation.Language.ExpandableStringExpressionAst]) -and $n.Value -match $pattern
            },$true)) {
                if ($node.Value -eq 'Resolve-GroupMembersWithCache' -and $node.Parent -is [Management.Automation.Language.CommandAst]) {
                    $node.Parent.Extent.Text | Should -Match '(?:^|\s)-CheckCount(?:\s|$)'
                }
                $caller='setup'
                for ($p=$node.Parent;$p;$p=$p.Parent) {
                    if ($p -is [Management.Automation.Language.FunctionDefinitionAst]) { $caller=$p.Name;break }
                }
                if ($node.Value -match $pattern) { "$($file.Name)|$caller|$($Matches[0])" }
            }
        }
        $files=@(Get-ChildItem $root -File -Filter '*.ps1') + @(Get-ChildItem "$root/modules","$root/scenarios","$root/postprocess","$root/App registration" -Recurse -File -Include '*.ps1','*.psm1')
        $expected=@(
            'LOA-App-Registration-Setup.ps1|setup|Get-MgGroupMember'
            'LOA-App-Registration-Setup.ps1|setup|Get-MgGroupMember'
            'LOA-App-Registration-Setup.ps1|setup|Get-MgDirectoryRoleMember'
            'ComplianceCollection.psm1|Get-LoaDlpSenderMembership|Get-MgGroupMember'
            'ComplianceCollection.psm1|Get-LoaDlpSenderMembership|Get-MgGroupTransitiveMember'
            'ComplianceCollection.psm1|Get-CompliancePosture|Get-MgGroupMember'
            'EntraCollection.psm1|Resolve-PimPrincipal|Get-LoaGroupReadEvidence'
            'EntraCollection.psm1|Get-EntraData|/members'
            'EntraCollection.psm1|Get-EntraData|Get-LoaGroupReadEvidence'
            'EntraCollection.psm1|Get-EntraData|Get-LoaGroupReadEvidence'
            'EntraCollection.psm1|Get-IntuneAppGroupMember|transitiveMembers'
            'EntraCollection.psm1|Get-EntraGovernanceEvidence|transitiveMemberOf'
            'ExoCollection.psm1|Get-GroupMemberUpns|Resolve-GroupMembersWithCache'
            'Helpers.psm1|setup|Resolve-GroupMembersWithCache'
            'Helpers.psm1|setup|Get-LoaGroupReadEvidence'
            'Helpers.psm1|Get-LoaGroupSize|transitiveMembers'
            'Helpers.psm1|Get-LoaGroupReadEvidence|transitiveMembers'
            'Helpers.psm1|Resolve-GroupMembersWithCache|transitiveMembers'
            'Helpers.psm1|Resolve-GroupMembersWithCache|transitiveMembers'
            'Helpers.psm1|Resolve-GroupMembersWithCache|transitiveMembers'
            'SkuInventory.psm1|Get-TenantSkuInventory|/members'
            'SkuInventory.psm1|Get-TenantSkuInventory|/members'
        )
        $found=@(foreach ($file in $files) { Get-MembershipRoutes $file })
        Compare-Object $expected $found | Should -BeNullOrEmpty
        'function New-Route { $path = $base + "/members" }' | Set-Content "$TestDrive/extra.ps1"
        Get-MembershipRoutes (Get-Item "$TestDrive/extra.ps1") | Should -Be 'extra.ps1|New-Route|/members'
    }
    It 'distinguishes an omitted projection from explicitly requested null' {
        Set-LoaGroupVisibility -Group @{Id='fixture'}
        Test-LoaMembershipUnavailable fixture | Should -BeTrue
        Reset-LoaGroupMembershipState -Access Missing
        Mock Invoke-GraphWithRetry -ModuleName Helpers { @{id='fixture';visibility=$null} }
        Test-LoaMembershipUnavailable fixture | Should -BeFalse
        Test-LoaMembershipUnavailable fixture | Should -BeFalse
        Should -Invoke Invoke-GraphWithRetry -ModuleName Helpers -Times 1 -Exactly -ParameterFilter { $Uri -like '*visibility*' }
    }
    It 'emits one sanitized hidden membership warning in the orchestrator after all collection and none after consent' {
        $entry=Get-Content "$root/Invoke-M365LOA.ps1" -Raw
        $ast=[Management.Automation.Language.Parser]::ParseInput($entry,[ref]$null,[ref]$null)
        $commands=$ast.FindAll({param($n) $n -is [Management.Automation.Language.CommandAst]},$true)
        # Reset once after connecting so the new cache and the active session's permission
        # state are bound together. No membership reader may run before this point.
        $steps=@($commands | Where-Object { $_.GetCommandName() -in 'Connect-LOA','Reset-LoaGroupMembershipState','Get-TenantSkuInventory','Get-ExoData','Get-CompliancePosture','Get-EntraData','Get-LoaMembershipWarning' })
        @($steps | ForEach-Object { $_.GetCommandName() }) | Should -Be @('Connect-LOA','Reset-LoaGroupMembershipState','Get-TenantSkuInventory','Get-ExoData','Get-EntraData','Get-CompliancePosture','Get-LoaMembershipWarning','Get-LoaMembershipWarning')
        $reset=[scriptblock]::Create($steps[1].Extent.Text)
        $emit=[scriptblock]::Create((($entry -split "\r?\n" | Where-Object { $_ -match '\$membershipWarning\b' }) -join "`n"))
        foreach ($status in 'Missing','Unverified','Granted') {
            $ConnectionState=@{HiddenMembershipAccess=$status}
            & $reset
            $SkippedWarnings=[Collections.Generic.List[string]]::new()
            $lines=@(& $emit 3>&1; & $emit 3>&1)
            $lines.Count | Should -Be $(if ($status -eq 'Granted') {0} else {1})
            if ($lines.Count) {
                $SkippedWarnings.Count | Should -Be 1
                $SkippedWarnings[0] | Should -BeExactly $lines[0].Message
                $lines[0] | Should -BeOfType ([Management.Automation.WarningRecord])
                $lines[0].Message | Should -Match '^Member\.Read\.Hidden .*new session\.$'
            }
        }
    }

    It 'retains a failed page as an independent failure with <Access> access' -ForEach @(
        @{Access='Missing'}
        @{Access='Granted'}
    ) {
        Reset-LoaGroupMembershipState -Access $Access
        Set-LoaGroupVisibility @{Id='fixture';Visibility='HiddenMembership'}
        Mock Invoke-GraphWithRetry -ModuleName Helpers { throw 'ZZCANARY' }
        $accessOnly=$false
        $failed=$false
        $users=Resolve-GroupMembersWithCache fixture -CheckCount -ResolutionFailed ([ref]$failed) -AccessOnly ([ref]$accessOnly)
        $failed | Should -BeTrue
        $accessOnly | Should -BeFalse
        $users.Count | Should -Be 0
        Should -Invoke Write-Log -ModuleName Helpers -Times 0 -Exactly -ParameterFilter { $Message -like '*ZZCANARY*' }
    }

    It 'retains the financial marker under <Access> <Visibility> with Exchange first <First>' -ForEach @(
        foreach ($a in 'Missing','Unverified') { foreach ($v in 'HiddenMembership','Unresolved') {
            foreach ($f in $true,$false) { @{Access=$a; Visibility=$v; First=$f} }
        }}
    ) {
        Reset-LoaGroupMembershipState -Access $Access
        if ($Visibility -eq 'HiddenMembership') { Set-LoaGroupVisibility @{Id='fixture';Visibility=$Visibility} }
        Mock Invoke-MgGraphRequest -ModuleName Helpers { 10001 }
        Mock Invoke-GraphWithRetry -ModuleName Helpers {
            if ($Uri -like '*visibility*') { throw 'unavailable' }
            if ($Uri -like '*page2*') { throw 'interrupted' }
            @{value=@(@{userPrincipalName='positive'});'@odata.nextLink'='https://graph.microsoft.com/v1.0/page2'}
        }
        $failed=$false
        if ($First) { $null=Resolve-GroupMembersWithCache fixture -CheckCount }
        $policy=Resolve-GroupMembersWithCache fixture -ResolutionFailed ([ref]$failed)
        $policy.Contains('[ALL_TENANT]') | Should -BeTrue
        $failed | Should -BeTrue
        $pim=Resolve-GroupMembersWithCache fixture -NoCircuitBreaker -ResolutionFailed ([ref]$failed)
        $failed | Should -BeTrue
        $pim.Contains('positive') | Should -BeTrue
        $pim.Contains('[ALL_TENANT]') | Should -BeFalse
        $again=Resolve-GroupMembersWithCache fixture
        $again.Contains('[ALL_TENANT]') | Should -BeTrue
        if (-not $First) { $null=Resolve-GroupMembersWithCache fixture -CheckCount }
    }
    It 'keeps the pricing marker if the uncounted principal lookup ran first' {
        Set-LoaGroupVisibility @{Id='fixture';Visibility='HiddenMembership'}
        Mock Invoke-MgGraphRequest -ModuleName Helpers { 10001 }
        Mock Invoke-GraphWithRetry -ModuleName Helpers { @{value=@(@{userPrincipalName='positive'})} }
        (Resolve-GroupMembersWithCache fixture -NoCircuitBreaker).Contains('positive') | Should -BeTrue
        (Resolve-GroupMembersWithCache fixture).Contains('[ALL_TENANT]') | Should -BeTrue
        (Resolve-GroupMembersWithCache fixture -NoCircuitBreaker).Contains('[ALL_TENANT]') | Should -BeFalse
    }
    It 'warns before the <_> abort without hiding the abort reason' -ForEach 'empty','failed' {
        $entry=Get-Content "$root/Invoke-M365LOA.ps1" -Raw
        $start=if ($_ -eq 'empty') { 'if ($allUPNs.Count -eq 0)' } else { '$membershipWarning = Get-LoaMembershipWarning' }
        $end=if ($_ -eq 'empty') { 'ABORT: no users' } else { 'ABORT: all' }
        $entry.IndexOf($start) | Should -BeGreaterThan -1
        $entry.IndexOf($end) | Should -BeGreaterThan $entry.IndexOf($start)
        $lines=$entry.Substring($entry.IndexOf($start),$entry.IndexOf($end)-$entry.IndexOf($start)) -split "\r?\n"
        $emit=[scriptblock]::Create(($lines.Where({$_ -match '\$(emptyInventoryWarning|membershipWarning)\b'}) -join [Environment]::NewLine))
        $EntraData=@{MembershipGaps=@{Pim=1}}
        $_pricedPimAccounts=@()
        $SkippedWarnings=[Collections.Generic.List[string]]::new()
        $SkippedWarnings.Add('Other warning')
        $messages=@(& $emit 3>&1)
        $messages.Count | Should -Be 1
        $messages[0].Message | Should -Match 'Member\.Read\.Hidden.*Directory-role PIM membership was incomplete\.'
        if ($_ -eq 'empty') { $messages[0].Message | Should -Not -Match 'requiring review:' }
        else { $messages[0].Message | Should -Match 'review: 0\.' }
        $SkippedWarnings | Should -Be @('Other warning',$messages[0].Message)
    }
    It 'keeps a positive list incomplete at the large group boundary' {
        Set-LoaGroupVisibility @{Id='fixture';Visibility='HiddenMembership'}
        Mock Invoke-MgGraphRequest -ModuleName Helpers { 10001 }
        Mock Invoke-GraphWithRetry -ModuleName Helpers { @{value=@(@{userPrincipalName='positive'});'@odata.count'=1} }
        foreach ($counted in $false,$true) {
            if (-not $counted) { Mock Invoke-MgGraphRequest -ModuleName Helpers { 10000 } }
            $gap=$false
            $members=Resolve-GroupMembersWithCache fixture -CheckCount:$counted -ResolutionFailed ([ref]$gap)
            $members.Contains('[ALL_TENANT]') | Should -BeFalse
            $members.Contains('positive') | Should -BeTrue
            $gap | Should -BeTrue
        }
        & (Get-Module Helpers) { $script:MembershipSizes.ContainsKey('fixture') | Should -BeFalse }
    }

    It 'consolidates missing or unreadable access without identifiers and resets for the next run' {
        foreach ($access in 'Missing','Unverified') {
            Reset-LoaGroupMembershipState -Access $access
            foreach ($id in 'ZZCANARY1','ZZCANARY2') { Test-LoaMembershipUnavailable $id | Should -BeTrue }
            $warning=Get-LoaMembershipWarning
            $warning | Should -Match 'Member.Read.Hidden'
            $warning | Should -Match 'admin consent.*new session'
            $warning | Should -Not -Match 'ZZCANARY'
            if ($access -eq 'Unverified') { $warning | Should -Match 'could not be confirmed' }
            else { $warning | Should -Match 'is missing' }
            Get-LoaMembershipWarning | Should -BeNullOrEmpty
        }
    }
}
