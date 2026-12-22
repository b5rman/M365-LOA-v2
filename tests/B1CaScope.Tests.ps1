BeforeAll {
    Import-Module "$PSScriptRoot/../modules/Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot/../modules/EntraCollection.psm1" -Force -DisableNameChecking
    function New-ScopeSet([string[]]$Values=@()) {
        return ,([Collections.Generic.HashSet[string]]::new($Values,[StringComparer]::OrdinalIgnoreCase))
    }
}
Describe 'Conditional Access account mapping' {
    It 'exports the mapper and preserves legacy guest exclusions, scoped flags and role gaps' {
        $all = New-ScopeSet @('one','two')
        $data = @{
            AdminRolesLoaded=$true; AdminRolesComplete=$true; CaDataLoaded=$true
            CaPoliciesIncludeAll=@(@{Name='General';ExcludedUpns=(New-ScopeSet);ExcludesGuests=$true})
            RiskPoliciesScoped=@(@{Name='Risk';IncludedUpns=(New-ScopeSet);ExcludedUpns=(New-ScopeSet);IncludesGuests=$true;IncludeRolesIncomplete=$true})
        }
        $map = Get-LoaCaScopeEvidence $data $all (New-ScopeSet 'two')
        $map.General.one | Should -BeExactly 'General'
        $map.General.two | Should -BeNullOrEmpty
        $map.Risk.two | Should -BeExactly 'Risk'
        $map.ScopedRisk.two | Should -BeTrue
        $map.UnknownRisk.one | Should -BeTrue
    }
}

Describe 'Mapped evidence is independent of credit' {
    BeforeEach {
        $all=New-ScopeSet @('known','other')
        $empty=New-ScopeSet
        $read=@{Complete=$false;Members=(New-ScopeSet 'known');FirstCause='CountShortfall';FirstComplete=$true;FirstCount=2;AccessGap=$false;Recovery='StillShort'}
        $data=@{AdminRolesLoaded=$true;AdminRolesComplete=$true;CaDataLoaded=$true;GroupReadEvidence=@{group=$read}
            RoleGroups=@{role=@{group=$true}};RoleReadFailures=@{};IncompleteRoleTemplates=(New-ScopeSet 'role')}
        $policy=@{Name='Measured';PolicyKey='scope';IncludedUpns=$all;ExcludedUpns=$empty;IncludeGroups=@();ExcludeGroups=@()}
    }
    It 'keeps values and markers on legacy records' {
        $view=Get-LoaCaEvidenceView @{CaPolicies='One; Two';MatchedScopedCaPolicy=$true;MissingDataSources=@('EntraRiskCARoles')}
        $view.Source | Should -BeExactly Legacy
        $view.General.Count | Should -Be 2
        $view.ScopedGeneral.State | Should -Be Covered
        $view.Risk.State | Should -Be Unknown
    }
    It 'separates <_> direct exclusion from financial credit, including independent coverage' -ForEach 'Ca','Risk' {
        $policy.ExcludedUpns=$read.Members
        $policy.ExcludeGroups=@('group')
        $dim=if ($_ -eq 'Ca') {'General'} else {'Risk'}
        $data[$_+'PoliciesScoped']=@($policy)
        $map=Get-LoaCaScopeEvidence $data $all $empty
        $map[$dim].other | Should -Be Measured
        $map.Evidence.known[$dim].State | Should -Be NotCovered
        $map.Evidence.other[$dim].State | Should -Be Unknown
        $map.Evidence.other[$dim].Labels | Should -BeNullOrEmpty
        $map.Evidence.other.Markers | Should -Be @("EntraCA$dim","EntraCAScoped$dim")
        $data[$_+'PoliciesIncludeAll']=@(@{PolicyKey='all';Name='Other';ExcludedUpns=$empty})
        $v=(Get-LoaCaScopeEvidence $data $all $empty).Evidence.other
        $v[$dim].Labels | Should -BeExactly Other
        $v[$dim].Causes | Should -Contain DirectExclusion
        $v.Markers | Should -Be @("EntraCAScoped$dim")
    }
    It 'keeps a failed large inclusion blanket only for pricing' {
        $policy.ConfirmedInclude=$read.Members
        $policy.IncludeGroups=@('group')
        $policy.ScopedTarget=$true
        $data.CaPoliciesIncludeAll=@($policy)
        $map=Get-LoaCaScopeEvidence $data $all $empty
        $map.General.other | Should -Be Measured
        $map.ScopedGeneral.Count | Should -Be 0
        $map.Evidence.known.ScopedGeneral.State | Should -Be Covered
        $map.Evidence.other.ScopedGeneral.State | Should -Be Unknown
        $map.Evidence.other.General.Causes | Should -Contain DirectInclusion
    }
    It 'keeps the failed large exclusion price while recognizing verified partial members' {
        $policy.ConfirmedExclude=$read.Members
        $policy.ExcludeGroups=@('group')
        $data.CaPoliciesScoped=@($policy)
        $mapped=Get-LoaCaScopeEvidence $data $all $empty
        $mapped.General.known | Should -Be Measured
        $mapped.Evidence.known.General.State | Should -Be NotCovered
        $mapped.Evidence.known.General.Note | Should -Match 'account is excluded'
        $mapped.Evidence.known.Markers | Should -Be @('EntraCAGeneral')
        $mapped.Evidence.other.General.State | Should -Be Unknown
        $mapped.Evidence.other.Markers | Should -Be @('EntraCAGeneral','EntraCAScopedGeneral')
    }
    It 'keeps O4 on <_> alone and gives an independent error precedence' -ForEach 'CountShortfall','MembershipAccess' {
        if ($_ -eq 'MembershipAccess') { $read.FirstCause=$_; $read.Cause=$_; $read.AccessGap=$true; $read.Visibility='Hidden'; $read.Grant='Missing' }
        $data.AdminRolesComplete=$false
        $policy.ExcludeRoles=@('role')
        $policy.ExcludeRolesIncomplete=$true
        $policy.ExcludedUpns=$read.Members
        $data.CaPoliciesScoped=@($policy)
        $map=Get-LoaCaScopeEvidence $data $all $empty
        $map.General.known | Should -BeNullOrEmpty
        $map.General.other | Should -Be Measured
        $map.ScopedGeneral.other | Should -BeTrue
        $map.UnknownGeneral.other | Should -BeTrue
        $map.Evidence.other.General.Causes | Should -Contain RoleExclusion
        $map.Evidence.other.General.State | Should -Be Unknown
        $data.RoleReadFailures.role=$true
        (Get-LoaCaScopeEvidence $data $all $empty).General.other | Should -BeNullOrEmpty
    }
    It 'retains verified positives and marks the remaining dimensions open on a skipped policy' {
        $data.CaDataLoaded=$false
        $data.CaPoliciesSkipped=1
        $data.CaPoliciesIncludeAll=@($policy)
        $v=(Get-LoaCaScopeEvidence $data $all $empty).Evidence.other
        $v.General.State | Should -Be Covered
        $v.Risk.State | Should -Be Unknown
        $v.ScopedGeneral.State | Should -Be Unknown
        $v.Risk.Causes | Should -Contain MalformedPolicy
    }
}

Describe 'Policy dimensions and verified members' {
    It 'separates <Kind>, scoped=<Scoped>, empty=<Empty> from the retained role credit' -ForEach @(
        foreach ($kind in 'General','Risk') {
            foreach ($scoped in $true,$false) {
                foreach ($empty in $true,$false) { @{ Kind=$kind;Scoped=$scoped;Empty=$empty } }
            }
        }
    ) {
        $all=New-ScopeSet @('known','other')
        $excluded=New-ScopeSet
        if (!$Empty) { [void]$excluded.Add('known') }
        $read=@{Complete=$false;Cause='MembershipAccess';FirstComplete=$true;AccessGap=$true;Grant='Missing';Visibility='Hidden'}
        $data=@{AdminRolesLoaded=$true;AdminRolesComplete=$false;CaDataLoaded=$true;GroupReadEvidence=@{group=$read}
            RoleGroups=@{role=@{group=$true}};RoleReadFailures=@{};IncompleteRoleTemplates=(New-ScopeSet 'role')}
        $policy=@{Name='Measured';PolicyKey='scope';IncludedUpns=$all;ExcludedUpns=$excluded;ExcludeRoles=@('role');ExcludeRolesIncomplete=$true}
        $key=if ($Kind -eq 'Risk') {'RiskPolicies'} else {'CaPolicies'}
        $key+=if ($Scoped) {'Scoped'} else {'IncludeAll'}
        $data[$key]=@($policy)
        $mapped=Get-LoaCaScopeEvidence $data $all (New-ScopeSet)
        $mapped[$Kind].other | Should -Be Measured
        [bool]$mapped["Scoped$Kind"].other | Should -Be $Scoped
        $mapped.Evidence.other[$Kind].Note | Should -BeExactly 'The audit could not confirm whether this account is excluded through its role.'
        [bool]$mapped[$Kind].known | Should -Be $Empty
        $mapped.Evidence.known[$Kind].Labels | Should -BeNullOrEmpty
        $read.FirstCause='CountShortfall'
        $read.FirstCount=2
        $read.Recovery='StillShort'
        $read.Cause='CountShortfall'
        (Get-LoaCaScopeEvidence $data $all (New-ScopeSet))[$Kind].other | Should -BeNullOrEmpty
        $read.Recovery='Recovered'
        $read.Cause='MembershipAccess'
        (Get-LoaCaScopeEvidence $data $all (New-ScopeSet))[$Kind].other | Should -Be Measured
    }

    It 'deduplicates repeated keys without merging separate policies by label' {
        $all=New-ScopeSet 'fixture'
        $policy=@{Name='Same';PolicyKey='first';ExcludedUpns=(New-ScopeSet)}
        $other=$policy.Clone()
        $other.PolicyKey='second'
        $data=@{AdminRolesLoaded=$true;AdminRolesComplete=$true;CaDataLoaded=$true;CaPoliciesIncludeAll=@($policy,$policy,$other)}
        $mapped=Get-LoaCaScopeEvidence $data $all (New-ScopeSet)
        $mapped.General.fixture | Should -BeExactly Same
        $mapped.Evidence.fixture.General.Count | Should -Be 2
        $mapped.Evidence.fixture.ScopedGeneral.State | Should -Be NotCovered
    }

    It 'requires all four states even for total collection failure' {
        $data=@{AdminRolesLoaded=$true;AdminRolesComplete=$true;CaDataLoaded=$false}
        $mapped=Get-LoaCaScopeEvidence $data (New-ScopeSet 'fixture') (New-ScopeSet)
        $view=Get-LoaCaEvidenceView @{CaScopeEvidence=$mapped.Evidence.fixture}
        $view.Source | Should -Be Mapped
        foreach ($key in 'General','ScopedGeneral','Risk','ScopedRisk') {
            $view[$key].State | Should -Be Unknown
            $view[$key].Causes | Should -Contain PolicyList
        }
        $view.Markers.Count | Should -Be 0
    }
}

Describe 'Simultaneous role and group gaps' {
    It 'excludes guests first, retains each cause and keeps an independent confirmation' {
        $all=New-ScopeSet @('known','other','guest')
        $data=@{AdminRolesLoaded=$true;AdminRolesComplete=$false;CaDataLoaded=$true
            IncompleteRoleTemplates=(New-ScopeSet 'role');RoleGroups=@{role=@{shared=$true}}
            GroupReadEvidence=@{shared=@{Complete=$false;FirstComplete=$false;Cause='PageFailure'}}
            RoleReadFailures=@{}}
        $data.CaPoliciesScoped=@(@{PolicyKey='shared';Name='Shared';IncludedUpns=$all;ExcludedUpns=(New-ScopeSet)
            ExcludesGuests=$true;ExcludeRolesIncomplete=$true;ExcludeGroups=@('shared');ExcludeRoles=@('role')})
        $data.CaPoliciesIncludeAll=@(@{PolicyKey='clear';Name='Independent';ExcludedUpns=(New-ScopeSet 'other')})
        $mapped=Get-LoaCaScopeEvidence $data $all (New-ScopeSet 'guest')
        $mapped.UnknownGeneral.guest | Should -BeNullOrEmpty
        $mapped.UnknownGeneral.known | Should -BeTrue
        $mapped.General.other | Should -BeNullOrEmpty
        $mapped.Evidence.known.General.Labels | Should -Be Independent
        $mapped.Evidence.known.Markers | Should -Be @('EntraCAScopedGeneral')
        $mapped.Evidence.other.ScopedGeneral.Causes | Should -Contain 'RoleExclusion'
        $mapped.Evidence.other.ScopedGeneral.Causes | Should -Contain 'DirectExclusion'
    }
}
