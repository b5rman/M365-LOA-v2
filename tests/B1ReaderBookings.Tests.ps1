# A single short forward group is used by three real readers. Synthetic replies only.
BeforeAll {
    $root = Split-Path $PSScriptRoot
    foreach ($module in 'Helpers','EntraCollection','ExoCollection','ScenarioEngine','UserContext','OutputWriter','TagDisplay') {
        Import-Module "$root/modules/$module.psm1" -Force -DisableNameChecking
    }
    & (Get-Module ExoCollection) {
        function script:Get-ATPBuiltInProtectionRule { [CmdletBinding()] param() }
        function script:Get-ATPProtectionPolicyRule { [CmdletBinding()] param() }
        function script:Get-SafeLinksRule { [CmdletBinding()] param() }
        function script:Get-SafeAttachmentRule { [CmdletBinding()] param() }
        function script:Get-AntiPhishRule { [CmdletBinding()] param() }
        function script:Get-AtpPolicyForO365 { [CmdletBinding()] param() }
        function script:Get-EXORecipient { [CmdletBinding()] param([string]$Identity) }
    }
    . "$PSScriptRoot/B1Parity/Seats.ps1"
    . "$PSScriptRoot/B1Parity/Shortfall.ps1"
    $script:instant = [datetime]::new(2026,11,21,0,0,0,[DateTimeKind]::Utc)
    $script:catalog = Initialize-SkuData -ScriptRoot $root
    $script:rules = @(Import-Scenarios -Path "$root/scenarios")
    function Invoke-ReaderSeat($Seat) {
        Reset-ScenarioErrorTotal
        $cards = @(Invoke-Scenarios -Scenarios $script:rules -Context $Seat.Ctx -TenantContext $Seat.Tenant)
        (Get-ScenarioErrorTotal) | Should -Be 0
        $row = Build-UserRow -Context $Seat.Ctx -Recommendations $cards -PrimaryCategory (Get-PrimaryCategory -Results $cards) -SkuInventoryData $Seat.Inventory
        @{ Cards=$cards; Row=$row }
    }
}
Describe 'C1 membership decisions through Build-UserRow' {
    BeforeEach {
        Reset-LoaGroupMembershipState -Access Granted
        $global:LoaC1Fixture = @{
            Group=[guid]::NewGuid().ToString()
            Owner=[guid]::NewGuid().ToString()
            Subject=[guid]::NewGuid().ToString()
            Calls=0
            Reverse='Unresolved'
            Direction='Include'
        }
        Mock Write-Log -ModuleName Helpers {}
        Mock Invoke-MgGraphRequest -ModuleName Helpers { 2 }
        Mock Invoke-GraphWithRetry -ModuleName Helpers {
            $world=$global:LoaC1Fixture
            if ($Uri -like '*/transitiveMembers/*') {
                $world.Calls++
                return @{value=@(@{userPrincipalName='positive'});'@odata.count'=2}
            }
            if ($Uri -like '*/transitiveMemberOf/*') {
                if ($world.Reverse -eq 'Proven') { return @{value=@(@{id=$world.Group});'@odata.count'=1} }
                if ($world.Reverse -eq 'Settled') { return @{value=@();'@odata.count'=0} }
                return @{value=@(@{id=$world.Group});'@odata.count'=2}
            }
            if ($Uri -match '/groups\?') {
                return @{value=@(@{id=$world.Owner;groupTypes=@();securityEnabled=$true;mailEnabled=$false;onPremisesSyncEnabled=$false})}
            }
            if ($Uri -like '*/privilegedAccess/group/eligibilityScheduleInstances*') {
                return @{value=@(@{principalId=$world.Group;principal=@{'@odata.type'='#microsoft.graph.group'}})}
            }
            if ($Uri -match '/deviceAppManagement/(managedAppPolicies|iosManagedAppProtections)') {
                $assignments = @(@{target=@{'@odata.type'='#microsoft.graph.groupAssignmentTarget';groupId=$world.Group;deviceAndAppManagementAssignmentFilterType='none'}})
                if ($world.Direction -eq 'Exclude') {
                    $assignments[0].target['@odata.type']='#microsoft.graph.exclusionGroupAssignmentTarget'
                    $assignments+=@{target=@{'@odata.type'='#microsoft.graph.allLicensedUsersAssignmentTarget';deviceAndAppManagementAssignmentFilterType='none'}}
                }
                return @{value=@(@{id='Synthetic';'@odata.type'='#microsoft.graph.iosManagedAppProtection';isAssigned=$true;assignments=$assignments})}
            }
            return @{value=@()}
        }
        $script:scopes = @('PrivilegedEligibilitySchedule.Read.AzureADGroup','PrivilegedAssignmentSchedule.Read.AzureADGroup',
            'RoleManagementPolicy.Read.AzureADGroup','AccessReview.Read.All','EntitlementManagement.Read.All','Member.Read.Hidden')
    }
    AfterEach { Remove-Variable LoaC1Fixture -Scope Global -ErrorAction SilentlyContinue }

    It 'hidden membership cannot settle <Direction> or reverse <Reverse> after <First>' -ForEach @(
        @{ First='Intune'; Reverse='Empty'; Direction='Include'; Access='Missing' }
        @{ First='Governance'; Reverse='Other'; Direction='Exclude'; Access='Unverified' }
        @{ First='Intune'; Reverse='Proven'; Direction='Exclude'; Access='Missing' }
        @{ First='Governance'; Reverse='Empty'; Direction='Include'; Access='Unverified' }
    ) {
        $world=$global:LoaC1Fixture
        $world.Direction=$Direction
        $world.Reverse=$Reverse
        Reset-LoaGroupMembershipState -Access $Access
        Set-LoaGroupVisibility @{Id=$world.Group;Visibility='HiddenMembership'}
        Mock Invoke-GraphWithRetry -ModuleName Helpers {
            $global:LoaC1Fixture.Calls++
            @{value=@();'@odata.count'=0}
        } -ParameterFilter { $Uri -like '*/transitiveMembers/*' }
        Mock Invoke-GraphWithRetry -ModuleName Helpers {
            $w=$global:LoaC1Fixture
            $items=@(if ($w.Reverse -eq 'Proven') { @{id=$w.Group} } elseif ($w.Reverse -eq 'Other') { @{id=$w.Owner} })
            @{value=$items;'@odata.count'=$items.Count}
        } -ParameterFilter { $Uri -like '*/transitiveMemberOf/*' }
        $notes=[Collections.Generic.List[string]]::new()
        if ($First -eq 'Intune') { $mam=Get-IntuneAppProtectionEvidence -IdToUpn @{} -SkippedWarnings $notes }
        $gov=Get-EntraGovernanceEvidence -IdToUpn @{$world.Subject='subject'} -SubjectUpns @('subject') -GrantedScopes ($script:scopes -ne 'Member.Read.Hidden') -SkippedWarnings $notes
        if ($First -eq 'Governance') { $mam=Get-IntuneAppProtectionEvidence -IdToUpn @{} -SkippedWarnings $notes }
        $mam.ScopeComplete | Should -BeFalse
        $gov.FeatureReasons.PimGroups | Should -Be 'Partial'
        $world.Calls | Should -Be 1
        $notes.Count | Should -Be 0
        Should -Invoke Invoke-GraphWithRetry -ModuleName Helpers -Times 1 -Exactly -ParameterFilter { $Uri -like '*/transitiveMemberOf/*' }
        $spec=Get-B1ShortfallStack GovEligibility 2 Core
        $seat=New-B1Seat -Upn subject @spec
        $seat.Tenant.EntraGovernance=$gov
        $result=Invoke-ReaderSeat $seat
        $result.Row.'Estimated Annual Savings (EUR)' | Should -Be $(if ($Reverse -eq 'Proven') {58.08d} else {0d})
    }

    It 'applies the <Reverse> governance result after <First> reads the same group' -ForEach @(
        @{ First='Intune'; Reverse='Proven'; Expected=58.08d }
        @{ First='Governance'; Reverse='Proven'; Expected=58.08d }
        @{ First='Governance'; Reverse='Unresolved'; Expected=0d }
        @{ First='Intune'; Reverse='Settled'; Expected=32.76d }
    ) {
        $world=$global:LoaC1Fixture
        $world.Reverse=$Reverse
        if ($First -eq 'Intune') { $mam=Get-IntuneAppProtectionEvidence -IdToUpn @{} }
        $gov=Get-EntraGovernanceEvidence -IdToUpn @{$world.Subject='subject'} -SubjectUpns @('subject') -GrantedScopes $script:scopes
        if ($First -eq 'Governance') { $mam=Get-IntuneAppProtectionEvidence -IdToUpn @{} }
        $mam.ScopeComplete | Should -BeFalse
        $world.Calls | Should -Be 2
        $spec=Get-B1ShortfallStack GovEligibility 2 Core
        $seat=New-B1Seat -Upn subject @spec
        $seat.Tenant.EntraGovernance=$gov
        $result=Invoke-ReaderSeat $seat
        $result.Row.'Estimated Annual Savings (EUR)' | Should -Be $Expected
        $downgrade=$result.Cards | Where-Object Tag -eq 'ENTRA_P2_DOWNGRADE'
        $bundle=$result.Cards | Where-Object Tag -eq 'ENTRA_BUNDLE'
        $downgrade.Priority | Should -Be $(if ($Reverse -eq 'Settled') {200} else {282})
        $bundle.Priority | Should -Be $(if ($Reverse -eq 'Unresolved') {282} else {232})
        $downgrade.Confidence | Should -Be $(if ($Reverse -eq 'Settled') { 'Medium' } else { 'Review' })
        $bundle.Confidence | Should -Be $(if ($Reverse -eq 'Proven') { 'High' } else { 'Review' })
        $bundle.Savings | Should -Be $(if ($Reverse -eq 'Proven') {58.08d} else {0d})
    }

    It 'qualifies both cards and exports for Intune <_>' -ForEach @('Include','Exclude') {
        $global:LoaC1Fixture.Direction=$_
        $mam=Get-IntuneAppProtectionEvidence -IdToUpn @{}
        $mam.ScopeComplete | Should -BeFalse
        $sentence='Intune app protection policies exist in this tenant, but whether one applies to this account could not be established because their assignments or group members were only partly read.'
        foreach ($n in 3,4,5,6) {
            $spec=Get-B1ShortfallStack IntuneMailIn $n Core
            $seat=New-B1Seat -Upn "seat$n" @spec
            $seat.Tenant.IntuneAppProtection=$mam
            $result=Invoke-ReaderSeat $seat
            $priority=if ($n -eq 5) {260} elseif ($n -eq 6) {256} else {255}
            $card=$result.Cards | Where-Object Priority -eq $priority
            $card.Confidence | Should -Be 'Review'
            $card.Savings | Should -Be 0
            $card.Text | Should -Match ([regex]::Escape($sentence))
            $result.Row.Assessment | Should -Match ([regex]::Escape($sentence))
        }
    }

    It 'preserves the independent guest amount and split after <Case>' -ForEach @(
        @{Case='a short Defender target'; Calls=2}
        @{Case='a hidden membership omission'; Calls=1}
    ) {
        if ($Calls -eq 1) {
            Reset-LoaGroupMembershipState -Access Missing
            Set-LoaGroupVisibility @{Id=$global:LoaC1Fixture.Group;Visibility='HiddenMembership'}
            Mock Invoke-GraphWithRetry -ModuleName Helpers {
                $global:LoaC1Fixture.Calls++
                @{value=@();'@odata.count'=0}
            } -ParameterFilter { $Uri -like '*/transitiveMembers/*' }
        }
        Mock Get-AtpPolicyForO365 -ModuleName ExoCollection { [pscustomobject]@{ EnableATPForSPOTeamsODB=$false } }
        Mock Get-ATPBuiltInProtectionRule -ModuleName ExoCollection {}
        Mock Get-ATPProtectionPolicyRule -ModuleName ExoCollection {}
        Mock Get-SafeAttachmentRule -ModuleName ExoCollection {}
        Mock Get-AntiPhishRule -ModuleName ExoCollection {}
        Mock Get-EXORecipient -ModuleName ExoCollection { @{ ExternalDirectoryObjectId=$global:LoaC1Fixture.Group } }
        Mock Get-SafeLinksRule -ModuleName ExoCollection { [pscustomobject]@{Name='Rule';State='Enabled';SentToMemberOf=@('test')} }
        $spec=Get-B1ShortfallStack DefenderCards 4 Core
        $seat=New-B1Seat -Upn 'guest@fixture.invalid' @spec
        $seat.Inventory.IdToUpn=@{}
        $seat.Inventory.LkpMailboxPrimarySmtp=@{ $seat.Ctx.UPN=$seat.Ctx.UPN }
        $seat.Inventory.LkpSmtpToUpn=$seat.Inventory.LkpMailboxPrimarySmtp
        $warnings=[Collections.Generic.List[string]]::new()
        $exo=Get-ExoData -ExoConnected $true -SkipEXO $false -SkuInventoryData $seat.Inventory -WarningAction SilentlyContinue -SkippedWarnings $warnings
        $global:LoaC1Fixture.Calls | Should -Be $Calls
        if ($Calls -eq 1) { ($warnings -join '|') | Should -Not -Match 'MDO coverage INCOMPLETE' }
        $exo.MdoSafeLinksLoaded | Should -BeFalse
        $seat.Tenant.MdoCoverageChecked=$exo.MdoCoverageChecked
        $seat.Ctx.IsGuest=$true
        $seat.Ctx.UserType='Guest'
        $seat.Ctx.IsGuestWithLicense=$true
        $result=Invoke-ReaderSeat $seat
        $result.Row.'Estimated Annual Savings (EUR)' | Should -Be 690.48d
        $result.Row.'Savings Breakdown' | Should -BeExactly 'FRONTLINE=602.64;GUEST_REVIEW=87.84'
    }
}

Describe 'C3 role exclusions through the scenario and CSV boundary' {
    It 'preserves a missing role exclusion as unknown while pricing one guest replacement' {
        $seat=New-B1Seat -Upn 'sample' -Skus SPE_E3 -MailboxMb 46000
        $c=$seat.Ctx
        $c.IsGuest=$c.IsGuestWithLicense=$true
        $c.UserType='Guest'
        $c.MissingDataSources=@('EntraCARoles')
        $c.MissingDataSourcesStr='EntraCARoles'
        $r=Invoke-ReaderSeat $seat
        $card=$r.Cards | Where-Object Priority -eq 125
        $card.Savings | Should -Be 357.12d
        $card.Confidence | Should -Be Review
        $r.Row.'CA Policy Scope' | Should -BeNullOrEmpty
        $r.Row.'Estimated Compliance Cost (EUR)' | Should -Be 0
        $r.Row.'Estimated Annual Savings (EUR)' | Should -Be 357.12d
    }
    It 'keeps <Cost> compliance and <Saving> guest savings with <Kind> and <Cause>' -ForEach @(
        foreach ($cause in 'CountShortfall','MembershipAccess') {
            @{Kind='General';Cause=$cause;Cost=76.92d;Saving=357.12d}
            @{Kind='Risk';Cause=$cause;Cost=109.68d;Saving=434.04d}
        }
    ) {
        $all=[Collections.Generic.HashSet[string]]::new([string[]]@('guest','charged'))
        $none=[Collections.Generic.HashSet[string]]::new()
        $read=@{Complete=$false;FirstComplete=$true;FirstCount=2;Cause=$Cause;FirstCause=$Cause
            AccessGap=($Cause -eq 'MembershipAccess');Visibility='Hidden';Grant='Missing'}
        $data=@{AdminRolesLoaded=$true;AdminRolesComplete=$false;CaDataLoaded=$true
            IncompleteRoleTemplates=@('role');RoleGroups=@{role=@{group=$true}};RoleReadFailures=@{};GroupReadEvidence=@{group=$read}}
        $key=if ($Kind -eq 'Risk') {'RiskPoliciesScoped'} else {'CaPoliciesIncludeAll'}
        $data[$key]=@(@{PolicyKey='secretkey';Name='Provisional';IncludedUpns=$all;ExcludedUpns=$none;ExcludeRolesIncomplete=$true;ExcludeRoles=@('role')})
        $map=Get-LoaCaScopeEvidence $data $all $none
        foreach ($account in $all) {
            $guest=$account -eq 'guest'
            $spec=Get-B1Stack $(if ($guest) {4} else {5}) Roles
            $seat=New-B1Seat -Upn $account @spec
            $ctx=$seat.Ctx
            $ctx.CaScopeEvidence=$map.Evidence[$account]
            $ctx.CaPolicies=$map.General[$account]
            $ctx.RiskPolicies=$map.Risk[$account]
            $ctx.MatchedScopedRiskPolicy=[bool]$map.ScopedRisk[$account]
            $ctx.MissingDataSources=@('AdminRoles','AdminRolesHighPriv') + @(if ($Kind -eq 'Risk') {'EntraRiskCARoles'} else {'EntraCARoles'}) + $ctx.CaScopeEvidence.Markers
            $ctx.MissingDataSourcesStr=$ctx.MissingDataSources -join '; '
            if ($guest) { $ctx.IsGuest=$true; $ctx.UserType='Guest'; $ctx.IsGuestWithLicense=$true }
            $result=Invoke-ReaderSeat $seat
            $result.Row.'CA Policy Scope' | Should -BeNullOrEmpty
            $result.Row.'Risk-based CA Policies' | Should -BeNullOrEmpty
            $result.Row.'Missing Data Sources' | Should -Match "EntraCA$Kind"
            $result.Row.Assessment | Should -Not -Match 'secretkey|targeted by|0 Conditional Access'
            $card=if ($guest) { $result.Cards | Where-Object Priority -eq 125 } else { $result.Cards | Where-Object Priority -eq 110 }
            $card.Confidence | Should -Be Review
            $card.Text | Should -Match 'The audit could not confirm whether this account is excluded through its role\.'
            if ($guest) { $card.Savings | Should -Be $Saving }
            else {
                $card.ComplianceCost | Should -Be $Cost
                $result.Row.'Estimated Compliance Cost (EUR)' | Should -Be $Cost
                $result.Row.'Assessment Confidence' | Should -Be Review
            }
        }
    }
}

Describe 'C3 qualification at the scenario and CSV boundary' {
    BeforeAll {
        Import-Module "$root/modules/TargetLicense.psm1" -DisableNameChecking
        Import-Module "$root/modules/RemediationEngine.psm1" -DisableNameChecking
        $actions=Import-RemediationActions -Path "$root/remediation/RemediationActions.json"
        function New-QualificationCase($Mode,$Kind,[switch]$Inclusion) {
            $all=[Collections.Generic.HashSet[string]]::new([string[]]@('holder','other'))
            $empty=[Collections.Generic.HashSet[string]]::new()
            $known=[Collections.Generic.HashSet[string]]::new([string[]]@('holder'))
            $data=@{AdminRolesLoaded=$true;AdminRolesComplete=$true;CaDataLoaded=($Mode -eq 'Complete')
                CaPoliciesSkipped=[int]($Mode -eq 'Skipped');GroupReadEvidence=@{group=@{Complete=$false;Large=$true;Members=$known}}}
            if ($Inclusion -and $Mode -ne 'Failed') {
                $data.GroupReadEvidence.group=@{Complete=$false;Members=$empty}
                $data[$Kind+'PoliciesScoped']=@(@{Name='Measured';PolicyKey='scope';IncludedUpns=$empty
                    ExcludedUpns=$empty;IncludeGroups=@('group');ScopedTarget=$true})
            } elseif ($Mode -ne 'Failed') {
                $data[$Kind+'PoliciesScoped']=@(@{Name='Measured';PolicyKey='scope';IncludedUpns=$all
                    ExcludedUpns=$empty;ConfirmedExclude=$known;ExcludeGroups=@('group');ScopedTarget=$true})
            }
            Get-LoaCaScopeEvidence $data $all $empty
        }
        function New-QualificationSeat($Map,$Mode,$Key,$Sku) {
            $seat=New-B1Seat -Upn $Key -Skus @($Sku) -MailboxMb 46000
            $ctx=$seat.Ctx
            $ctx.TelephoneActivityEvidence="No calls recorded $([char]0x2014) complete"
            $ctx.CaScopeEvidence=$Map.Evidence[$Key]
            $ctx.CaPolicies=$Map.General[$Key]
            $ctx.RiskPolicies=$Map.Risk[$Key]
            $ctx.MatchedScopedCaPolicy=[bool]$Map.ScopedGeneral[$Key]
            $ctx.MatchedScopedRiskPolicy=[bool]$Map.ScopedRisk[$Key]
            $seat.Tenant.CaDataLoaded=$Mode -eq 'Complete'
            $ctx.MissingDataSources=@(if (!$seat.Tenant.CaDataLoaded) { 'EntraCA' }) + $ctx.CaScopeEvidence.Markers
            $ctx.MissingDataSourcesStr=$ctx.MissingDataSources -join '; '
            $seat
        }
    }
    It 'leaves unrelated routes alone for <_> evidence' -ForEach 'Failed','Partial','Skipped','Complete' {
        $map=New-QualificationCase $_ Ca
        $seat=New-QualificationSeat $map $_ holder SPE_E3
        # Run the real engine with fixed producer outputs so only its post-processing can change a card.
        $stubs=foreach ($pair in @(@(10,'DISABLED_ACCOUNT'),@(30,'NEVER_SIGNED_IN'),@(40,'DORMANT'),@(275,'EXO_SHELFWARE'),
                @(50,'BACKGROUND_SYNC'),@(50,'COLD_STORAGE'),@(50,'NO_ACTIVITY'),@(80,'FRONTLINE'),@(135,'FORWARDING_MAILBOX'),
                @(205,'EXO_KIOSK'),@(285,'PURVIEW_DLP_SCOPE'),@(28,'DEVICE_ACCOUNT'),@(130,'LEGACY_SERVICE'),
                @(25,'NON_HUMAN_PREMIUM'),@(80,'FRONTLINE_RESCUE'),@(255,'E3_TO_E1'),@(256,'EXO_ONLY_DOWNGRADE'))) {
            @{Priority=$pair[0];Tag=$pair[1];Tier=1;Category='Control';Confidence='High';DependsOn=@()
              Evaluate={param($ctx) $r=$ctx.GetType().Assembly.GetType('Recommendation')::new(); $r.Text='Original.'; $r}}
        }
        Reset-ScenarioErrorTotal
        $cards=@(Invoke-Scenarios $stubs $seat.Ctx $seat.Tenant)
        (Get-ScenarioErrorTotal) | Should -Be 0
        $cards.Count | Should -Be $stubs.Count
        foreach ($card in $cards) {
            $card.Confidence | Should -Be High
            $card.Text | Should -BeExactly 'Original.'
        }
    }
    It 'qualifies the real P1-dependent move for <_> evidence' -ForEach 'Failed','Partial','Skipped','Complete' {
        $map=New-QualificationCase $_ Ca
        $seat=New-QualificationSeat $map $_ holder SPE_E3
        $move=(Invoke-ReaderSeat $seat).Cards | Where-Object Tag -eq E3_TO_E1
        $move.Confidence | Should -Be Review
        $move.Text | Should -Match 'policy list|licensing allowance'
    }
    It 'preserves confidence when the E3 move leaves a separate P1 entitlement in place' {
        $map=New-QualificationCase Failed Ca
        $seat=New-B1Seat -Upn holder -Skus @('SPE_E3','AAD_PREMIUM') -MailboxMb 46000
        $seat.Ctx.CaScopeEvidence=$map.Evidence.holder
        $seat.Ctx.MissingDataSources=@('EntraCA')
        $seat.Ctx.MissingDataSourcesStr='EntraCA'
        $seat.Tenant.CaDataLoaded=$false
        # In isolation P1 survives. In the full run the earlier DUPLICATE finding
        # claimed it as covered by the E3 until register item 36: the move now keeps
        # the P1 and that claim is withdrawn, so the P1 survives there as well.
        $e3=@($script:rules | Where-Object Priority -eq 255)
        $move=Invoke-Scenarios $e3 $seat.Ctx $seat.Tenant
        $move.Confidence | Should -Be Medium
        $move.Text | Should -Not -Match 'policy list|licensing allowance'
        $all=(Invoke-ReaderSeat $seat).Cards
        $all.Tag | Should -Not -Contain DUPLICATE
        $note=@($all | Where-Object Tag -eq DUPLICATE_NOTE)
        $note.Count | Should -Be 1
        ConvertTo-StableDecimal $note[0].Savings | Should -Be 0d
        $kept=@($all | Where-Object Tag -eq E3_TO_E1)
        $kept.Count | Should -Be 1
        $kept[0].Confidence | Should -Be Medium
        ConvertTo-StableDecimal $kept[0].Savings | Should -Be 371.64d
        $kept[0].Text | Should -Not -Match 'policy list|licensing allowance'
    }
    It 'only qualifies a <Priority> trade-off that loses P1 on <Stack>' -ForEach @(
        foreach ($priority in 50,271) {
            foreach ($stack in 'SPE_E3','ENTERPRISEPACK','SPE_E3;AAD_PREMIUM') {
                @{Priority=$priority;Stack=$stack}
            }
        }
    ) {
        $seat=New-B1Seat -Upn other -Skus ($Stack.Split(';'))
        $c=$seat.Ctx
        # A known assignment age prevents the age guard from masking a missing Review.
        if ($Priority -eq 271) { $c.LastLicenseChange='2020-01-01T00:00:00Z' }
        if ($Priority -eq 50) {
            $c.HasAnyActivity=$false
            $c.DaysSinceSignIn=8
            $c.EmailSend=$c.EmailRead=$c.EmailReceive=$c.EmailTotal=0
            $c.TeamsTotal=$c.TeamsPrivateMsg=$c.TeamsMeetingsOrganized=$c.TeamsChatMsg=$c.TeamsCalls=0
            $c.UsesWeb=$false
            $c.Teams=$null
            $c.Email=[pscustomobject]@{'Send Count'=0;'Receive Count'=0;'Read Count'=0;'Meeting Created Count'=0;'Meeting Interacted Count'=0}
        }
        foreach ($mode in 'Failed','Complete') {
            $mapped=New-QualificationCase $mode Ca -Inclusion
            $c.CaScopeEvidence=$mapped.Evidence.other
            $seat.Tenant.CaDataLoaded=$mode -eq 'Complete'
            $c.MissingDataSources=@(if (!$seat.Tenant.CaDataLoaded) { 'EntraCA' }) + $c.CaScopeEvidence.Markers
            $c.MissingDataSourcesStr=$c.MissingDataSources -join '; '
            $single=@($script:rules | Where-Object Priority -eq $Priority)
            $card=Invoke-Scenarios $single $c $seat.Tenant
            $card.Priority | Should -Be $Priority
            if ($Priority -eq 50) {
                $card.Metadata.RightSizeTargetSku | Should -Be STANDARDPACK
                $card.Confidence | Should -Be $(if ($Stack -eq 'SPE_E3') {'Review'} else {'Medium'})
            } else {
                $card.Savings | Should -Be 0
                $card.Text | Should -Match 'Right-size candidates'
                if ($mode -eq 'Failed') {
                    # Existing unchecked-policy disclosure, known assignment age, no new scope note.
                    $card.Confidence | Should -Be Medium
                    $card.Metadata.CaScopeNote | Should -BeNullOrEmpty
                }
                if ($mode -eq 'Complete' -and $Stack -eq 'SPE_E3') {
                    $card.Confidence | Should -Be Review
                }
            }
            if ($mode -eq 'Complete' -and $Stack -eq 'SPE_E3') {
                $card.Text | Should -Match 'could not confirm whether a group includes'
            } else {
                $card.Text | Should -Not -Match 'could not confirm whether a group includes|could not read the Conditional Access policy list'
            }
        }
    }
    It 'qualifies Purview underutilization once for an unresolved risk inclusion' {
        $map=New-QualificationCase Complete Risk -Inclusion
        $seat=New-QualificationSeat $map Complete other SPE_E5
        $seat.Tenant.ComplianceData=@{Loaded=$true;HasAnyPurviewConfig=$false}
        $card=Invoke-Scenarios @($script:rules | Where-Object Priority -eq 285) $seat.Ctx $seat.Tenant
        $card.Tag | Should -Be PURVIEW_UNDERUTILIZED
        $card.Savings | Should -Be 0
        $card.Confidence | Should -Be Review
        $note=$map.Evidence.other.Risk.Note
        $note | Should -Match 'includes this account in risk-based Conditional Access'
        $card.Metadata.CaScopeNote | Should -BeExactly $note
        [regex]::Matches($card.Text,[regex]::Escape($note)).Count | Should -Be 1
    }
    It 'does not declare risk absent on a Purview exclusion when membership is unknown' {
        $map=New-QualificationCase Complete Risk -Inclusion
        $seat=New-QualificationSeat $map Complete other SPE_E5
        $seat.Ctx.TeamsCalls=0
        $seat.Tenant.ComplianceData=@{Loaded=$true;HasAnyPurviewConfig=$true;DlpPolicyCount=2;DlpHasE5Coverage=$false
            DlpHasE3Coverage=$false;DlpHasE5Any=$false;DlpHasE3Any=$false;DlpUserScope=@{};DlpGroupScopeCount=0
            DlpE3Workloads='';DlpE5ScopedWorkloads='';DlpE3ScopedWorkloads=''}
        $card=Invoke-Scenarios @($script:rules | Where-Object Priority -eq 285) $seat.Ctx $seat.Tenant
        $card.Tag | Should -Be PURVIEW_DLP_EXCLUDED
        $card.Text | Should -Not -Match 'no Risk-based CA'
        $card.Text | Should -Match 'could not be confirmed'
        $card.Savings | Should -Be 0
    }
    It 'names the provisional compliance charge on a verified exclusion' {
        $map=New-QualificationCase Complete Ca
        $seat=New-QualificationSeat $map Complete holder ENTERPRISEPACK
        $card=(Invoke-ReaderSeat $seat).Cards | Where-Object Tag -eq CA_COMPLIANCE
        $card.Confidence | Should -Be Review
        $card.Text | Should -Match 'provisional compliance cost'
        $card.Text | Should -Not -Match 'licensing allowance'
        $card.ComplianceCost | Should -Be 76.92d
    }
    It 'carries the large <Kind> exclusion through CSV and remediation with a <Mode> list' -ForEach @(
        foreach ($mode in 'Complete','Partial','Skipped') {
            @{Mode=$mode;Kind='Risk';Sku='SPE_E5'}
            @{Mode=$mode;Kind='Ca';Sku='SPE_E3'}
        }
    ) {
        $map=New-QualificationCase $Mode $Kind
        $dimension=if ($Kind -eq 'Risk') {'Risk'} else {'General'}
        $map.Evidence.other[$dimension].State | Should -Be Unknown
        $map.Evidence.holder[$dimension].State | Should -Be $(if ($Mode -eq 'Complete') {'NotCovered'} else {'Unknown'})
        $rows=foreach ($key in 'holder','other') {
            $seat=New-QualificationSeat $map $Mode $key $Sku
            $result=Invoke-ReaderSeat $seat
            if ($key -eq 'holder') {
                $result.Row.'Missing Data Sources' | Should -Not -Match 'EntraCAScoped'
                if ($Kind -eq 'Risk') { $result.Row.'Missing Data Sources' | Should -Match 'EntraCARisk' }
                if ($Mode -eq 'Complete') { $seat.Ctx.CaScopeEvidence[$dimension].Note | Should -Match 'licensing allowance' }
            }
            $result.Row
        }
        $file=Export-LicenseOptimizationCsv -Rows $rows -OutputFolder $TestDrive -Timestamp "$Kind$Mode"
        $csv=@(Import-Csv -LiteralPath $file)
        $plan=Build-RemediationPlan -UserRows $csv -ActionData $actions -Config @{HourlyRateEUR=125d} -SkuData $script:catalog
        $plan.TargetLicense.Users.Count | Should -Be 2
        foreach ($u in $plan.TargetLicense.Users) {
            if ($Kind -eq 'Risk') {
                @($u.BlockCodes | Where-Object { $_ -eq 'RISK_CA_P2' }).Count | Should -Be 1
                $u.Evidence | Should -Match 'could not be confirmed'
                # A partial list also leaves general scope open. Only P1 can cost money.
                $u.ComplianceAddOnMonthlyEUR | Should -Be $(if ($Mode -eq 'Complete') { 0d } else { 6.41d })
                @($u.ComplianceAddOnParts | Where-Object { $_ -match 'Entra ID P2' }).Count | Should -Be 0
                @($u.ComplianceAddOnParts | Where-Object { $_ -match 'Entra ID P1' }).Count | Should -Be ([int]($Mode -ne 'Complete'))
                $u.Confidence | Should -Be Review
            } else {
                @($u.ComplianceAddOnParts | Where-Object { $_ -match 'Entra ID P1' }).Count | Should -Be 1
                $u.ComplianceAddOnMonthlyEUR | Should -Be 6.41d
                $u.Confidence | Should -Be Review
            }
        }
    }
}
