# A finding is not evidence that a particular failed directory read caused it.
BeforeAll {
    $root=Split-Path $PSScriptRoot
    Import-Module "$root/modules/CaConsultantDiagnostics.psm1" -Force -ErrorAction Stop

    function New-CauseFixture([switch]$Risk,[switch]$Role,[switch]$Include,[switch]$All) {
        $group=[guid]::NewGuid().ToString()
        $roleId=[guid]::NewGuid().ToString()
        $accounts=[string[]]@('first','second','other')
        $policy=@{Name='private-canary';PolicyKey=[guid]::NewGuid().ToString()
            ScopedTarget=!$All;IncludedUpns=@();ExcludedUpns=@()}
        if (!$Include){$policy.IncludedUpns=$accounts}
        $side=if($Include){'Include'}else{'Exclude'}
        $path=if($Role){'Role'}else{'Direct'}
        $dim=if($Risk){'Risk'}else{'General'}
        $bucket=$(if($Risk){'Risk'}else{'Ca'})+'Policies'+$(if($All){'IncludeAll'}else{'Scoped'})
        $data=@{CaDataLoaded=$true;CaPolicyListComplete=$true;CaPoliciesSkipped=0
            AdminRolesLoaded=$true;AdminRolesComplete=$true
            GroupReadEvidence=@{$group=@{Complete=$false}};RoleGroups=@{};RoleReadFailures=@{}
            $bucket=@($policy)}
        if($Role){
            $policy[$side+'Roles']=@($roleId)
            $policy[$side+'RolesIncomplete']=$true
            $data.RoleGroups[$roleId]=@{$group=$true}
            $data.IncompleteRoleTemplates=@($roleId)
        }else{$policy[$side+'Groups']=@($group)}
        $cause=$path+$(if($Include){'Inclusion'}else{'Exclusion'})
        $map=@{Evidence=@{}}
        foreach($account in $accounts) {
            $map.Evidence[$account]=@{Source='Mapped';$dim=@{State='Unknown';Causes=@($cause)}}
            if(!$All){$map.Evidence[$account]['Scoped'+$dim]=@{State='Unknown';Causes=@($cause)}}
        }
        $index=$null
        $issues=@(Get-LoaCaDiagnosticIssue -EntraData $data -ScopeMap $map -GuestUpns @() -LinkIndex ([ref]$index))
        @{Index=$index;Issues=$issues;Map=$map;Data=$data;Policy=$policy;Group=$group;Bucket=$bucket;Role=$roleId}
    }
    function New-ProofInput($Fixture,$Account,[switch]$Unrelated){
        $card=@{Tag='CA_COMPLIANCE';Confidence='Review';Text='private-canary'}
        $trace=@{Producer='110-ComplianceGaps.ps1';Position=1;Card=$card}
        if(!$Unrelated){
            $trace.Facts=@{CaEntry=$Fixture.Map.Evidence[$Account].General;CaDimension='General';CaReason='Coverage'}
        }
        @{Account=$Account;Index=$Fixture.Index;Recommendations=@($card);ReviewTrace=@($trace)}
    }
}

Describe 'R8 same-run Conditional Access evidence' {
    BeforeEach { $fixture=New-CauseFixture }
    AfterEach { $fixture.Index.Clear() }

    It 'supports offline matching to the original group only within this run' {
        $idx=$fixture.Index
        foreach ($i in 1..2) {
            $idx.Run=[guid]::NewGuid().ToString('N')
            $rows=@(Get-LoaCaDiagnosticCandidate $idx first)
            $data=[Text.Encoding]::UTF8.GetBytes("$($idx.Run)/$($fixture.Group)")
            $expected=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($data)).Substring(0,32).ToLowerInvariant()
            $rows[0].SubjectRef | Should -BeExactly $expected
            $rows[1].SubjectRef | Should -BeExactly $expected
            ($rows|ConvertTo-Json) | Should -Not -Match $fixture.Group
        }
    }

    It 'refuses a scoped exclusion without a matching scoped witness' {
        $inputData=New-ProofInput $fixture first
        $fixture.Map.Evidence.first.ScopedGeneral.Causes=@('RoleExclusion')
        (Get-LoaCaDiagnosticReviewInput @inputData).Proven.Count | Should -Be 0
    }

    It 'attributes only the witnessed occurrence when two identical Review tags have the same diagnostic candidate' {
        $first=New-ProofInput $fixture first
        $other=New-ProofInput $fixture other -Unrelated
        $a=Get-LoaCaDiagnosticReviewInput @first
        $b=Get-LoaCaDiagnosticReviewInput @other
        $a.Candidates.Count | Should -Be 2
        $b.Candidates.Count | Should -Be 2
        $a.Proven.Count | Should -Be 1
        $b.Proven.Count | Should -Be 0
        $a.Proven[0].Occurrence | Should -Be 1
        $a.Proven[0].Producer | Should -BeExactly '110-ComplianceGaps.ps1'
        $a.Proven[0].Dependency | Should -BeExactly 'Coverage'
        $a.Proven[0].Reason | Should -BeExactly 'DirectExclusion'
        $a.Proven[0].Dimension | Should -BeExactly 'General'
        $a.Proven[0].AccountRef | Should -Not -BeExactly $b.Candidates[0].AccountRef
        $a.Proven[0].Run | Should -BeExactly $fixture.Index.Run
        $wire=$a.Proven|ConvertTo-Json -Compress
        foreach($value in 'first','private-canary',$fixture.Group,$fixture.Policy.PolicyKey){
            $wire.Contains($value) | Should -BeFalse
        }
    }

    It 'preserves the original diagnostic-only output without an opted-in trace' {
        $argsForReview=New-ProofInput $fixture first
        $argsForReview.Remove('ReviewTrace')
        $result=Get-LoaCaDiagnosticReviewInput @argsForReview
        @($result.Keys|Sort-Object) | Should -BeExactly @('Candidates','ReviewOccurrences')
        $result.ReviewOccurrences | Should -Be @(1)
    }

    It 'does not borrow a witness from a different <_>' -ForEach 'account','run','occurrence','card','dimension','producer','reason','tag','confidence' {
        $params=New-ProofInput $fixture first
        $source=$params.ReviewTrace[0]
        switch($_) {
            account {$params.Account='other'}
            run {$params.Index=(New-CauseFixture).Index}
            occurrence {$source.Position=2}
            card {$source.Card=$source.Card.Clone()}
            dimension {$source.Facts.CaDimension='ScopedGeneral'}
            producer {$source.Producer='125-GuestReview.ps1'}
            reason {$source.Facts.CaReason='GuestAccess'}
            tag {$source.Card.Tag='MDO_COMPLIANCE'}
            confidence {$source.Card.Confidence='High'}
        }
        $result=Get-LoaCaDiagnosticReviewInput @params
        $result.Proven | Should -BeNullOrEmpty
    }

    It 'keeps one supporting occurrence distinct from a companion and retains both uncertainties' {
        $params=New-ProofInput $fixture first
        $other=New-ProofInput $fixture first -Unrelated
        $params.ReviewTrace[0].Position=2
        $params.ReviewTrace=$other.ReviewTrace+$params.ReviewTrace
        $params.Recommendations=$other.Recommendations+$params.Recommendations
        $copy=Get-LoaCaDiagnosticReviewInput @params
        $copy.ReviewOccurrences | Should -Be @(1,2)
        $copy.Proven.Count | Should -Be 1
        $copy.Proven[0].Occurrence | Should -Be 2
    }

    It 'checks the frozen <_> against the index again before counting' -ForEach 'RoleRef','Tag','Operation','EvidenceState','SubjectType','SubjectRef','Scope','Policy','Direction','Path','Run','AccountRef','Reason','Dimension' {
        $params=New-ProofInput $fixture first
        $proof=(Get-LoaCaDiagnosticReviewInput @params).Proven[0]
        $proof[$_] | Should -Not -BeNullOrEmpty
        $proof[$_]='changed'
        $card=@{Tag='CA_COMPLIANCE';Producer=$proof.Producer;Confidence='Review';CaDependency=$proof}
        (Measure-LoaCaReviewLink $fixture.Index @{first=@($card)}).Count | Should -Be 0
        $fixture.Index.Count | Should -Be 0
    }

    It 'requires an unchanged witnessed dependency before counting, case <_>' -ForEach 'new reason','missing reason','new occurrence','swapped producer','fabricated match','valid proof' {
        $params=New-ProofInput $fixture first
        $result=Get-LoaCaDiagnosticReviewInput @params
        $proof=$result.Proven[0]
        $case=$_
        $producer=$proof.Producer
        $position=1
        switch($_) {
            'new reason'      {$proof.Dependency='GuestAccess'}
            'missing reason'  {$proof.Remove('Dependency')}
            'new occurrence'  {$proof.Occurrence=2;$position=2}
            'swapped producer'{$proof.Producer=$producer='125-GuestReview.ps1'}
            'fabricated match'{
                $proof=$result.Candidates[0].Clone()
                $proof.Producer=$producer
                $proof.Occurrence=1
            }
        }
        $card=@{Tag='CA_COMPLIANCE';Producer=$producer;Confidence='Review';CaDependency=$proof}
        $cards=if($position -eq 1){,@($card)}else{@(@{},$card)}
        $counts=Measure-LoaCaReviewLink $fixture.Index @{first=$cards}
        if ($case -eq 'valid proof') {
            $counts[$proof.Alias].Findings | Should -Be 1
            $counts[$proof.Alias].Accounts | Should -Be 1
        } else { $counts.Count | Should -Be 0 }
    }

    It 'refuses a copied candidate for an unrelated trace even if the caller adds the producer fields' {
        $params=New-ProofInput $fixture first -Unrelated
        $result=Get-LoaCaDiagnosticReviewInput @params
        $proof=$result.Candidates[0].Clone()
        $proof.Producer=$params.ReviewTrace[0].Producer
        $proof.Occurrence=1
        $proof.Tag='CA_COMPLIANCE'
        $proof.Dependency='Coverage'
        $card=@{Tag='CA_COMPLIANCE';Producer=$proof.Producer;Confidence='Review';CaDependency=$proof}
        (Measure-LoaCaReviewLink $fixture.Index @{first=@($card)}).Count | Should -Be 0
    }

    It 'isolates a role via a private key even when the object is a group' {
        $case=New-CauseFixture -Role
        $result=Get-LoaCaDiagnosticCandidate $case.Index first
        $result[0].Path | Should -BeExactly 'Role'
        $result[0].RoleRef | Should -Match '^[0-9a-f]{32}$'
        $result[0].RoleRef | Should -BeExactly $result[1].RoleRef
        $result[0].RoleRef | Should -Not -BeExactly $result[0].SubjectRef
        ($result|ConvertTo-Json -Compress).Contains($case.Role) | Should -BeFalse
    }

    It 'does not promote a candidate for <_> without a trace' -ForEach '110-ComplianceGaps.ps1','other' {
        $candidate=@(Get-LoaCaDiagnosticCandidate $fixture.Index first)[0]
        $candidate.Tag='CA_COMPLIANCE'
        $candidate.Producer=$_
        $candidate.Occurrence=1
        $card=@{Tag='CA_COMPLIANCE';Producer=$candidate.Producer;Confidence='Review';CaDependency=$candidate}
        (Measure-LoaCaReviewLink $fixture.Index @{first=@($card)}).Count | Should -Be 0
    }

    It 'refuses duplicate account captures instead of moving a proof to another occurrence' {
        $params=New-ProofInput $fixture first
        $proof=(Get-LoaCaDiagnosticReviewInput @params).Proven[0]
        $params.Recommendations[0].Confidence='High'
        $null=Get-LoaCaDiagnosticReviewInput @params
        $card=@{Tag='CA_COMPLIANCE';Producer=$proof.Producer;Confidence='Review';CaDependency=$proof}
        (Measure-LoaCaReviewLink $fixture.Index @{first=@($card)}).Count | Should -Be 0
    }

    It 'rechecks scope conservatively for <_>' -ForEach 'partial list','retained exclusion','second cause','duplicate name','verified exclusion','unknown operation','restored' {
        $params=New-ProofInput $fixture first
        $entry=$fixture.Map.Evidence.first.General
        switch ($_) {
            'partial list' {$fixture.Data.CaPoliciesSkipped=1}
            'retained exclusion' {$entry.RetainedExclusion=$true}
            'second cause' {$entry.Causes+='RoleExclusion'}
            'duplicate name' {
                $duplicate=$fixture.Policy.Clone()
                $duplicate.PolicyKey=[guid]::NewGuid().ToString()
                $fixture.Data[$fixture.Bucket]+=@($duplicate)
            }
            'verified exclusion' {$fixture.Policy.ExcludedUpns=@('first')}
            'unknown operation' {$fixture.Data.GroupReadEvidence.Clear()}
            restored {$fixture.Data.GroupReadEvidence[$fixture.Group].Complete=$true}
        }
        $index=$null
        $null=Get-LoaCaDiagnosticIssue -EntraData $fixture.Data -ScopeMap $fixture.Map -GuestUpns @() -LinkIndex ([ref]$index)
        $params.Index=$index
        (Get-LoaCaDiagnosticReviewInput @params).Proven | Should -BeNullOrEmpty
    }

    It 'preserves the <_> path, direction and evidence type without raw directory keys' -ForEach 'direct inclusion','role inclusion','role exclusion','role holders','group missing' {
        $isRole=$_ -like 'role*'
        $isInclude=$_ -like '*inclusion'
        $case=New-CauseFixture -Role:$isRole -Include:$isInclude
        if ($_ -eq 'role holders') {
            $case.Data.RoleGroups.Clear()
            $case.Data.RoleReadFailures[$case.Role]=$true
        }
        if ($_ -eq 'group missing') {
            $case.Data.GroupReadEvidence[$case.Group].Diagnostic=@{Http=404}
        }
        $index=$null
        $null=Get-LoaCaDiagnosticIssue -EntraData $case.Data -ScopeMap $case.Map -GuestUpns @() -LinkIndex ([ref]$index)
        $case.Index=$index
        $params=New-ProofInput $case first
        $result=Get-LoaCaDiagnosticReviewInput @params
        $result.Proven.Count | Should -Be 1
        $p=$result.Proven[0]
        $p.Path | Should -BeExactly $(if($isRole){'Role'}else{'Direct'})
        $p.Direction | Should -BeExactly $(if($isInclude){'Include'}else{'Exclude'})
        $p.Operation | Should -BeExactly $(if($_ -eq 'role holders'){'RoleHolders'}else{'Membership'})
        $p.EvidenceState | Should -BeExactly 'Unverified'
        ($p|ConvertTo-Json -Compress) | Should -Not -Match "$($case.Group)|$($case.Role)|$($case.Policy.PolicyKey)|private-canary"
    }

    It 'distinguishes scope from dimension and returns only anonymous subject keys' {
        $a=Get-LoaCaDiagnosticCandidate $fixture.Index first
        $a.Count | Should -Be 2
        $a[0].Scope | Should -BeExactly 'Scoped'
        $a[0].Operation | Should -BeExactly 'Membership'
        $a[0].SubjectType | Should -BeExactly 'Group'
        $a[0].EvidenceState | Should -BeExactly 'Unverified'
        $a[0].SubjectRef | Should -Match '^[0-9a-f]{32}$'
        $a[0].SubjectRef | Should -BeExactly $a[1].SubjectRef
        $all=New-CauseFixture -All
        $other=Get-LoaCaDiagnosticCandidate $all.Index first
        $other.Scope | Should -BeExactly 'All'
        $other.SubjectRef | Should -Not -BeExactly $a[0].SubjectRef
    }
}

Describe 'R8 producer witnesses' {
    BeforeAll {
        foreach ($module in 'Helpers','EntraCollection','ExoCollection','ScenarioEngine','UserContext','OutputWriter','TagDisplay','SummaryEngine','TargetLicense','RemediationEngine','AssessmentText') {
            Import-Module "$root/modules/$module.psm1" -DisableNameChecking -Force
        }
        . "$PSScriptRoot/B1Parity/B1CardRoutes.ps1"
        $script:instant=[datetime]::new(2026,11,21,0,0,0,[DateTimeKind]::Utc)
        $script:catalog=Initialize-SkuData -ScriptRoot $root
        $script:rules=@(Import-Scenarios "$root/scenarios")
    }

    It 'binds <Case> only at the consuming branch with identical traced and untraced findings' -ForEach @(
        @{Case='SharedListGap';Priority=25;Tag='NON_HUMAN_PREMIUM';Dim='General';Why='Unrelated'}
        @{Case='SharedSecondGap';Priority=25;Tag='NON_HUMAN_PREMIUM';Dim='General';Why='Unrelated'}
        @{Case='SharedMdoUnchecked';Priority=25;Tag='NON_HUMAN_PREMIUM';Dim='General';Why='Unrelated'}
        @{Case='SharedPhone';Priority=25;Tag='NON_HUMAN_PREMIUM';Dim='General';Why='Unrelated'}
        @{Case='SharedQuiet';Priority=25;Tag='NON_HUMAN_PREMIUM';Dim='General';Why='Unrelated'}
        @{Case='GuestPhone';Priority=125;Tag='GUEST_REVIEW';Dim='General';Why='Unrelated'}
        @{Case='HoldUnknown';Priority=25;Tag='NON_HUMAN_PREMIUM';Dim='General';Why='Unrelated'}
        @{Case='UnpricedTarget';Priority=25;Tag='NON_HUMAN_PREMIUM';Dim='General';Why='Unrelated'}
        @{Case='UnpricedSource';Priority=25;Tag='NON_HUMAN_PREMIUM';Dim='General';Why='Unrelated'}
        @{Case='GuestSecondGap';Priority=125;Tag='GUEST_REVIEW';Dim='General';Why='Unrelated'}
        @{Case='Shared';Priority=25;Tag='NON_HUMAN_PREMIUM';Dim='General';Why='Replacement'}
        @{Case='Guest';Priority=125;Tag='GUEST_REVIEW';Dim='General';Why='GuestAccess'}
        @{Case='GuestRole';Priority=125;Tag='GUEST_REVIEW';Dim='Risk';Why='GuestAccess'}
        @{Case='Charge';Priority=110;Tag='CA_COMPLIANCE';Dim='General';Why='Coverage'}
        @{Case='Unlicensed';Priority=110;Tag='CA_COMPLIANCE';Dim='General';Why='Coverage'}
        @{Case='Combined';Priority=110;Tag='CA_MDO_COMBINED';Dim='General';Why='Coverage'}
        @{Case='Risk';Priority=110;Tag='RISK_CA_COMPLIANCE';Dim='ScopedRisk';Why='Coverage'}
    ) {
        $seat=switch ($Case) {
            SharedMdoUnchecked {New-B1CardSeat -Mode Clear -Shared -Skus SPB; break}
            SharedPhone {New-B1CardSeat -Mode Clear -Shared -Skus SPE_E3,MCOEV; break}
            SharedQuiet {New-B1CardSeat -Mode Clear -Shared -Skus SPE_E5; break}
            GuestPhone {New-B1CardSeat -Mode Clear -Guest -Size 53000 -Skus SPE_E5_CALLINGMINUTES,EXCHANGESTANDARD; break}
            { $Priority -eq 25 } {New-B1CardSeat -Mode Clear -Shared}
            GuestSecondGap {New-B1RouteControl '125' Clear}
            Guest {New-B1RouteControl '125' Clear}
            GuestRole {New-B1RouteControl '125' Clear}
            Combined {New-B1CardSeat -Mode Clear -Skus SMB_BUSINESS}
            default {New-B1CardSeat -Mode Clear -Skus ENTERPRISEPACK -Size 46000}
        }
        $c=$seat.Ctx
        if ($Case -eq 'Combined') {
            $c.MailboxType='UserMailbox'
            $c.MdoCoverageNonBuiltIn=$c.MdoSharedDomainOk=$true
            $c.MdoPolicyCoverage='Target'
        }
        if ($Case -eq 'Unlicensed') { $c.IsLicensed=$false }
        $fixture=New-CauseFixture -Risk:($Dim -like '*Risk') -Role:($Case -eq 'GuestRole')
        $all=[Collections.Generic.HashSet[string]]::new([string[]]@('sample'))
        $guests=[Collections.Generic.HashSet[string]]::new()
        if ($c.IsGuest) { [void]$guests.Add('sample') }
        $fixture.Policy.IncludedUpns=$all
        $fixture.Policy.ExcludedUpns=[Collections.Generic.HashSet[string]]::new()
        $map=Get-LoaCaScopeEvidence $fixture.Data $all $guests
        $index=$null
        $null=Get-LoaCaDiagnosticIssue -EntraData $fixture.Data -ScopeMap $map -GuestUpns $guests -LinkIndex ([ref]$index)
        $c.CaPolicies=$map.General.sample
        $c.RiskPolicies=$map.Risk.sample
        $c.MatchedScopedCaPolicy=[bool]$map.ScopedGeneral.sample
        $c.MatchedScopedRiskPolicy=[bool]$map.ScopedRisk.sample
        $c.CaScopeEvidence=$map.Evidence.sample
        $c.MissingDataSources=@($c.MissingDataSources)+$c.CaScopeEvidence.Markers
        if ($Case -like '*SecondGap') { $c.MissingDataSources+='EntraCARoles' }
        $c.MissingDataSourcesStr=$c.MissingDataSources -join '; '
        if ($Case -eq 'SharedListGap') { $seat.Tenant.CaDataLoaded=$false }
        if ($Case -eq 'SharedMdoUnchecked') { $seat.Tenant.MdoCoverageChecked=$false }
        if ($Case -eq 'HoldUnknown') { $seat.Tenant.ExoConnected=$false }
        $seat.Tenant.IncludeAssessmentText=$true
        $argsForScenario=@{Scenarios=@($script:rules|Where-Object Priority -eq $Priority);Context=$c;TenantContext=$seat.Tenant}
        Reset-ScenarioErrorTotal
        if ($Case -eq 'Shared') {
            # The measured exclusion is priced. It is the final note pass in
            # Invoke-Scenarios, not the netting precaution, that marks Review.
            $raw=& $argsForScenario.Scenarios[0].Evaluate $c @{} $seat.Tenant @{}
            $raw.Confidence | Should -BeExactly 'High'
            $raw.Metadata.CaScopeNote | Should -BeExactly $c.CaScopeEvidence.General.Note
        }
        $prices=$script:catalog.MonthlyPrices
        $unpriced=@{UnpricedTarget='EXCHANGEENTERPRISE';UnpricedSource='SPE_E3'}[$Case]
        if ($unpriced) { $old=$prices[$unpriced]; $prices[$unpriced]=0d }
        try {
            $plain=@(Invoke-Scenarios @argsForScenario)
            $trace=[Collections.Generic.List[object]]::new()
            $cards=@(Invoke-Scenarios @argsForScenario -ReviewTrace $trace)
        } finally { if ($unpriced) { $prices[$unpriced]=$old } }
        Get-ScenarioErrorTotal | Should -Be 0
        ($cards|ConvertTo-Json -Depth 20 -Compress) | Should -BeExactly ($plain|ConvertTo-Json -Depth 20 -Compress)
        $target=@($cards|Where-Object Tag -eq $Tag)
        $target.Count | Should -Be 1
        $target[0].Confidence | Should -BeExactly 'Review'
        $inputCopy=Get-LoaCaDiagnosticReviewInput $index sample $cards -ReviewTrace $trace
        $inputCopy.Candidates.Count | Should -BeGreaterThan 0
        if ($Why -eq 'Unrelated') {
            if ($unpriced) { $target[0].Savings | Should -Be 0 }
            elseif ($Case -like '*Phone') { $target[0].Metadata.TeamsPhoneBlockedSkus | Should -Not -BeNullOrEmpty }
            elseif ($Case -eq 'SharedQuiet') { $target[0].Text | Should -Match 'assigned telephone number' }
            elseif ($Case -eq 'HoldUnknown') { $target[0].Text | Should -Match 'Hold status' }
            elseif ($Case -eq 'SharedMdoUnchecked') { $target[0].Text | Should -Match 'Defender for Office 365 coverage' }
            elseif ($Case -eq 'SharedSecondGap') { (Get-LoaCaPrecautionCause $c $seat.Tenant).RoleUnresolved | Should -BeTrue }
            elseif ($Case -eq 'SharedListGap') { (Get-LoaCaPrecautionCause $c $seat.Tenant).ListFailed | Should -BeTrue }
            elseif ($Case -eq 'GuestSecondGap') { $target[0].Metadata.CaScopeNote | Should -Match 'role' }
            $inputCopy.Proven | Should -BeNullOrEmpty
            return
        }
        $inputCopy.Proven.Count | Should -Be 1
        $proof=$inputCopy.Proven[0]
        $proof.Occurrence | Should -Be (1+[array]::IndexOf($cards,$target[0]))
        $proof.Dimension | Should -BeExactly $Dim
        $proof.Dependency | Should -BeExactly $Why
        $proof.Producer | Should -BeExactly $argsForScenario.Scenarios[0]._SourceFile
        $index.Clear()
    }
}
