BeforeAll {
    . "$PSScriptRoot/CaConsultantParity/Arms.ps1"
    $base=Join-Path $TestDrive 'master'
    Initialize-CaArm $base
    function Read-CaFixture($Root,$Name) {
        $output=Join-Path $TestDrive "$Name.json"
        $log=& "$PSHOME/pwsh.exe" -NoProfile -NonInteractive -File "$PSScriptRoot/CaConsultantCollection.ps1" $Root $output 2>&1
        if ($LASTEXITCODE) { throw "Collection failed $log" }
        Get-Content -Raw $output | ConvertFrom-Json -AsHashtable -DateKind String -Depth 70
    }
    $script:old=Read-CaFixture $base 'reference'
    $cases=Read-CaFixture $caRoot 'candidate'
    $group=([guid]::new(171,0,0,[byte[]]::new(8))).ToString()
    function Get-TestData($Case='Shared') {
        $entry=$cases[$Case]
        $data=$entry.Existing | ConvertTo-Json -Depth 60 | ConvertFrom-Json -AsHashtable
        # Reconstitute the case-insensitive directory caches after the JSON boundary.
        foreach ($name in 'GroupReadEvidence','RoleGroups','RoleReadFailures') {
            $cache=@{}
            foreach ($k in $data[$name].psbase.Keys) { $cache[$k]=$data[$name][$k] }
            $data[$name]=$cache
        }
        $data.GroupReadEvidence[$group].Diagnostic=$entry.Diagnostic | ConvertTo-Json -Depth 10 | ConvertFrom-Json -AsHashtable
        $data
    }
}
Describe 'Same replies through both collectors' {
    It 'keeps the original visibility gap and never retries if the error reader itself fails' {
        Import-Module "$caRoot/modules/Helpers.psm1" -DisableNameChecking -Force
        $result=& (Get-Module Helpers) {
            $calls=[Collections.Generic.List[string]]::new()
            function Invoke-GraphWithRetry { $calls.Add('lookup'); throw 'synthetic read failure' }
            function Get-LoaGraphFailureInfo { $calls.Add('status'); throw 'synthetic status failure' }
            Reset-LoaGroupMembershipState -Access Missing
            try {
                $first=Test-LoaMembershipUnavailable -GroupId 'synthetic'
                $second=Test-LoaMembershipUnavailable -GroupId 'synthetic'
                @{First=$first;Second=$second;Trace=$calls;Observation=$script:VisibilityObservations.synthetic}
            } finally { Reset-LoaGroupMembershipState -Access Unverified }
        }
        $result.First | Should -BeTrue
        $result.Second | Should -BeTrue
        $result.Trace | Should -Be @('lookup','status')
        $result.Observation.State | Should -BeExactly Failed
        ($null -eq $result.Observation.Status) | Should -BeTrue
    }
    It 'preserves every existing collector field, trace and warning' {
        $cases.psbase.Count | Should -Be 14
        foreach ($case in $old.Keys) {
            foreach ($key in 'Existing','Trace','Warnings') {
                $left=ConvertTo-Json -InputObject (ConvertTo-CaOrdered $old[$case][$key]) -Depth 60 -Compress
                $right=ConvertTo-Json -InputObject (ConvertTo-CaOrdered $cases[$case][$key]) -Depth 60 -Compress
                $right | Should -BeExactly $left -Because "$case $key"
            }
        }
    }
    It 'retains a single expansion, original request spelling and membership status' {
        $row=$cases.Shared
        @($row.Trace -like '*/transitiveMembers/$count').Count | Should -Be 1
        @($row.Trace -like '*microsoft.graph.user*').Count | Should -Be 1
        ($row.Trace -like '*microsoft.graph.user*')[0] | Should -MatchExactly $group.ToUpperInvariant()
        $row.Diagnostic.First.Status | Should -Be 404
        $row.Diagnostic.First.FailedPage | Should -Be 1
        $row.Diagnostic.Visibility.State | Should -BeExactly Granted
    }
    It 'keeps repeat failures, incomplete and recovered traversals separate' {
        $d=$cases.Replay.Diagnostic
        $d.First.Reason | Should -BeExactly CountShortfall
        ($null -eq $d.First.Status) | Should -BeTrue
        $d.Last.Status | Should -Be 403
        $d.Last.Reason | Should -BeExactly MissingScope
        $cases.Short.Diagnostic.Last.CountState | Should -BeExactly Short
        $cases.Recovered.Diagnostic.Recovery | Should -BeExactly Recovered
        $cases.Recovered.Diagnostic.Last.Complete | Should -BeTrue
        $cases.Page.Diagnostic.First.FailedPage | Should -Be 2
        $cases.Page.Diagnostic.First.Pages | Should -Be 1
        $cases.Page.Diagnostic.First.Status | Should -Be 404
    }
    It 'keeps counts distinct and never substitutes an exact size for a marker' {
        $cases.Threshold.Diagnostic.Size.State | Should -BeExactly ThresholdOnly
        ($null -eq $cases.Threshold.Diagnostic.Size.Count) | Should -BeTrue
        $cases.MissingCount.Diagnostic.Size.State | Should -BeExactly Unavailable
        $cases.Shared.Diagnostic.Size.Count | Should -Be 2
        $cases.Role.Diagnostic.Size.State | Should -BeExactly NotRequested
    }
    It 'distinguishes lookup failure, missing field, preloaded data and a new run' {
        $cases.Visibility.Diagnostic.Visibility.Status | Should -Be 404
        ($null -eq $cases.Visibility.Diagnostic.First.Status) | Should -BeTrue
        $cases.Visibility.Diagnostic.First.Pages | Should -Be 1
        $cases.Unknown.Diagnostic.Visibility.State | Should -BeExactly Failed
        ($null -eq $cases.Unknown.Diagnostic.Visibility.Status) | Should -BeTrue
        $cases.Omitted.Diagnostic.Visibility.State | Should -BeExactly Omitted
        $cases.Preloaded.Diagnostic.Visibility.State | Should -BeExactly Preloaded
        $cases.Successful.Diagnostic.Visibility.State | Should -BeExactly Read
        @($cases.Visibility.Trace -like '*visibility').Count | Should -Be 1
        @($cases.Preloaded.Trace -like '*visibility').Count | Should -Be 0
        foreach ($result in $cases.Values) {
            ($result.Diagnostic | ConvertTo-Json -Depth 9) | Should -Not -Match 'PRIVATE|https|@fixture|headers|userPrincipalName'
        }
    }
}

Describe 'Ordinary Conditional Access notice' {
    BeforeAll {
        Import-Module "$caRoot/modules/CaConsultantDiagnostics.psm1" -Force -ErrorAction Stop
        function Show-TestNotice($Data) {
            Format-LoaCaConsultantNotice -Issues @(Get-LoaCaDiagnosticIssue $Data)
        }
    }
    It 'describes one shared failure once with both assignment sides and no private data' {
        $notice=Show-TestNotice (Get-TestData)
        @($notice).Count | Should -Be 1
        $notice | Should -Match '2 enabled Conditional Access policies'
        $notice | Should -Match 'direct inclusion'
        $notice | Should -Match 'direct exclusion'
        [regex]::Matches($notice,'membership request returned 404').Count | Should -Be 1
        $notice | Should -Not -Match 'PRIVATE|@|[a-f0-9]{8}-|orphan|deleted|user|consent'
        Show-TestNotice (Get-TestData Role) | Should -Match 'exclusion through a role'
    }
    It 'reports only the proven operation in <Case>' -ForEach @(
        @{Case='Visibility';Fact='visibility lookup returned 404';Reject='membership request'}
        @{Case='Omitted';Fact='visibility could not be checked';Reject='404'}
        @{Case='Unknown';Fact='visibility could not be checked';Reject='404'}
        @{Case='Replay';Fact='second membership request returned 403';Reject='404|still returned fewer'}
        @{Case='Page';Fact='before all pages could be verified';Reject='reference check'}
        @{Case='Short';Fact='second read still returned fewer distinct';Reject='404'}
        @{Case='Threshold';Fact='large group';Reject='10001|exactly'}
    ) {
        $notice=Show-TestNotice (Get-TestData $Case)
        $notice | Should -Match $Fact
        $notice | Should -Not -Match $Reject
    }
    It 'keeps the failed page or replay specific without substituting a status' -ForEach 'Page','Replay' {
        $case=$_
        $data=Get-TestData $case
        $d=$data.GroupReadEvidence[$group].Diagnostic
        $d.Last.Status=$null
        $d.Last.Reason='PRIVATE'
        $text=Show-TestNotice $data
        $text | Should -Not -Match 'PRIVATE|404|403|reference check|still returned fewer'
        if ($case -eq 'Page') { $text | Should -Match 'before all pages could be verified' }
        else { $text | Should -Match 'second membership request' }
    }
    It 'distinguishes a failed large group from a verified group at the same measured size' {
        $bad=Get-TestData Page
        $good=Get-TestData Successful
        foreach ($data in $bad,$good) { $data.GroupReadEvidence[$group].Diagnostic.Size.Count=10001 }
        Show-TestNotice $bad | Should -Match 'large group'
        Show-TestNotice $good | Should -BeNullOrEmpty
        $bad.GroupReadEvidence[$group].Diagnostic.Size.Count=10000
        Show-TestNotice $bad | Should -Not -Match 'large group'
    }
    It 'stays silent on <_>' -ForEach 'Recovered','Successful','Preloaded','MissingCount' {
        Show-TestNotice (Get-TestData $_) | Should -BeNullOrEmpty
    }
    It 'cannot infer group membership or a user lookup from an unmapped user or verified empty list' {
        $data=Get-TestData Empty
        $data.GroupReadEvidence[$group].Complete | Should -BeTrue
        $data.GroupReadEvidence[$group].Members.Count | Should -Be 0
        @($cases.Empty.Trace -match '/users/').Count | Should -Be 0
        Show-TestNotice $data | Should -BeNullOrEmpty
        $data.CaPoliciesIncludeAll[0].ExcludeGroups=@()
        Show-TestNotice $data | Should -BeNullOrEmpty
        $data.CaPolicyListComplete=$false
        Show-TestNotice $data | Should -BeExactly 'The list of Conditional Access policies was incomplete.'
    }
    It 'withholds an unsupported explanation for a missing read or missing collection data' {
        $data=Get-TestData Successful
        $data.GroupReadEvidence.Clear()
        Show-TestNotice $data | Should -BeNullOrEmpty
        Format-LoaCaConsultantNotice -Issues @() | Should -BeNullOrEmpty
        Show-TestNotice @{} | Should -BeNullOrEmpty
    }
    It 'preserves a group failure alongside a separate incomplete list without claiming completeness' {
        $data=Get-TestData
        $data.CaPoliciesSkipped=1
        $text=Show-TestNotice $data
        $text | Should -Match 'policies was incomplete'
        $text | Should -Match 'membership request returned 404'
        $text | Should -Not -Match 'no other|(?<!-)\bonly\b|user|orphan'
    }
    It 'distinguishes hidden access and role gaps from a missing group' {
        $data=Get-TestData Visibility
        $data.GroupReadEvidence[$group].Diagnostic.Visibility.Classification='Hidden'
        $text=Show-TestNotice $data
        $text | Should -Match 'access to the full membership list'
        $text | Should -Not -Match '404|consent'
        $data=Get-TestData Role
        $data.RoleGroups=@{}
        $data.AdminRolesLoaded=$false
        $text=Show-TestNotice $data
        $text | Should -Match 'list of role holders was incomplete'
        $text | Should -Not -Match '404|group'
    }
    It 'uses the actual final status <Status> without leaking raw fields' -ForEach @(
        @{Status=429;Fact='directory could not complete this read.*429'}
        @{Status=503;Fact='directory could not complete this read.*503'}
        @{Status=$null;Fact='membership could not be verified'}
        @{Status='404 PRIVATE';Fact='membership could not be verified'}
    ) {
        $item=Get-LoaCaDiagnosticIssue (Get-TestData Threshold)
        $item.Evidence.Last.Status=$Status
        $item.Evidence.Last.Reason='PRIVATE'
        $item.NextCheck='PRIVATE'
        $text=Format-LoaCaConsultantNotice @($item)
        $text | Should -Match $Fact
        $text | Should -Match 'large group'
        $text | Should -Not -Match 'PRIVATE|404|reference check'
    }
    It 'limits a mixed notice without hiding that other gaps exist or cutting a sentence' {
        $items=@(foreach ($case in 'Page','Short','Replay','Role','Visibility','Threshold','Shared') {
            Get-LoaCaDiagnosticIssue (Get-TestData $case)
        })
        $notice=Format-LoaCaConsultantNotice $items
        $notice.Length | Should -BeLessThan 850
        $notice | Should -Match 'Additional checks were incomplete\.$'
        Format-LoaCaConsultantNotice ($items+$items) | Should -BeExactly $notice
    }
}

Describe 'Anonymous Conditional Access causes' {
    BeforeAll {
        Import-Module "$caRoot/modules/CaConsultantDiagnostics.psm1" -Force -ErrorAction Stop
    }
    It 'shares a cause between general and risk policies with the same label and different ID case' {
        $items=@(Get-LoaCaDiagnosticIssue -EntraData (Get-TestData))
        $items.Count | Should -Be 1
        $items[0].PolicyCount | Should -Be 2
        $items[0].UseCount | Should -Be 2
        $items[0].Evidence.First.Status | Should -Be 404
        $items[0].Uses.Direction | Should -Contain Include
        $items[0].Uses.Direction | Should -Contain Exclude
        ($items | ConvertTo-Json -Depth 12) | Should -Not -Match 'PRIVATE|@fixture|[a-f0-9]{8}-|deleted|orphan'
    }
    It 'collapses only identical uses across artificial buckets and keeps both sides' {
        $data=Get-TestData
        $p=$data.CaPoliciesIncludeAll[0]
        $p.IncludeGroups=@($group)
        $data.RiskPoliciesScoped=@($p)
        $issue=Get-LoaCaDiagnosticIssue $data
        $issue.PolicyCount | Should -Be 1
        $issue.UseCount | Should -Be 2
    }
    It 'retains only the referenced role edge and no unrelated PIM group' {
        $data=Get-TestData Role
        $other=[guid]::NewGuid().ToString()
        $data.GroupReadEvidence[$other]=$data.GroupReadEvidence[$group]
        $data.RoleGroups[[guid]::NewGuid().ToString()]=@{$other=$true}
        $items=@(Get-LoaCaDiagnosticIssue $data)
        $items.Count | Should -Be 1
        $items[0].Uses[0].Path | Should -BeExactly Role
        $data.RoleGroups=@{}
        $items=@(Get-LoaCaDiagnosticIssue $data)
        $items.Count | Should -Be 1
        $items[0].Operation | Should -BeExactly RoleHolders
    }
    It 'keeps separate object keys despite identical policy labels and deterministic aliases' {
        $data=Get-TestData
        $other=[guid]::NewGuid().ToString()
        $data.GroupReadEvidence[$other]=$data.GroupReadEvidence[$group]
        $data.RiskPoliciesScoped[0].IncludeGroups=@($other)
        $items=@(Get-LoaCaDiagnosticIssue $data)
        $items.Count | Should -Be 2
        $items[0].Alias | Should -Not -Be $items[1].Alias
        $items.Alias | Should -Be @(Get-LoaCaDiagnosticIssue $data | ForEach-Object Alias)
    }
    It 'separates visibility 404 from membership and avoids false open findings' {
        $issue=@(Get-LoaCaDiagnosticIssue (Get-TestData Visibility))
        $issue.Count | Should -Be 1
        $issue[0].Operation | Should -BeExactly Visibility
        $issue[0].Evidence.Status | Should -Be 404
        @(Get-LoaCaDiagnosticIssue (Get-TestData Successful)).Count | Should -Be 0
        @(Get-LoaCaDiagnosticIssue (Get-TestData MissingCount)).Count | Should -Be 0
        (Get-LoaCaDiagnosticIssue (Get-TestData Recovered)).State | Should -BeExactly Recovered
        (Get-LoaCaDiagnosticIssue (Get-TestData Replay)).Evidence.Last.Status | Should -Be 403
    }
    It 'retains known uses as lower bounds when the policy list is incomplete' {
        $data=Get-TestData
        $data.CaPolicyListComplete=$false
        $data.CaPoliciesSkipped=2
        $items=@(Get-LoaCaDiagnosticIssue $data)
        $items.Count | Should -Be 2
        $items.Operation | Should -Contain PolicyList
        $items.CoverageComplete | Should -Not -Contain $true
    }
    It 'never silently drops an unverified operation or fabricates a membership read' {
        $data=Get-TestData
        $read=$data.GroupReadEvidence[$group]
        $read.Cause='MembershipAccess'
        (Get-LoaCaDiagnosticIssue $data).Operation | Should -BeExactly Access
        $data.GroupReadEvidence.Clear()
        (Get-LoaCaDiagnosticIssue $data).Operation | Should -BeExactly NotRead
    }
    It 'keeps a role gap when the known role group finished correctly' {
        $data=Get-TestData Role
        $data.GroupReadEvidence[$group]=(Get-TestData Successful).GroupReadEvidence[$group]
        (Get-LoaCaDiagnosticIssue $data).Operation | Should -BeExactly RoleHolders
    }
    It 'uses the unknown inclusion dimension only when no confirmed inclusion applies' {
        $data=Get-TestData
        $policy=$data.RiskPoliciesScoped[0]
        $index=$null
        $map=@{Evidence=@{seat=@{Source='Mapped';Risk=@{State='Unknown';Causes=@('DirectInclusion')}}}}
        $params=@{EntraData=$data;ScopeMap=$map;GuestUpns=@('seat');LinkIndex=[ref]$index}
        $null=Get-LoaCaDiagnosticIssue @params
        (Get-LoaCaDiagnosticCandidate $index 'seat').Direction | Should -BeExactly Include
        $policy.IncludesGuests=$true
        @(Get-LoaCaDiagnosticCandidate $index 'seat').Count | Should -Be 0
        $policy.IncludesGuests=$false
        $policy.ExcludesGuests=$true
        @(Get-LoaCaDiagnosticCandidate $index 'seat').Count | Should -Be 0
        $policy.ExcludesGuests=$false
        $data.GroupReadEvidence[$group].Diagnostic.Visibility.Gap=$true
        $issues=@(Get-LoaCaDiagnosticIssue @params)
        $issues.Count | Should -Be 2
        @(Get-LoaCaDiagnosticCandidate $index 'seat').Count | Should -Be 0
        $data.CaPolicyListComplete=$false
        $null=Get-LoaCaDiagnosticIssue @params
        $index.Count | Should -Be 0
    }
    It 'indexes only unique, applicable mapped causes and disposes references between runs' {
        $data=Get-TestData
        $data.RiskPoliciesScoped=@()
        $index=$null
        $map=@{Evidence=@{}}
        $record=@{Source='Mapped';General=@{State='Unknown';Causes=@('DirectExclusion')}}
        $map.Evidence['seat']=$record
        $params=@{EntraData=$data;ScopeMap=$map;GuestUpns=@();LinkIndex=[ref]$index}
        $null=Get-LoaCaDiagnosticIssue @params
        $first=Get-LoaCaDiagnosticCandidate $index 'seat'
        $cards=@(@{Confidence='High'},@{Confidence='Review';Text='PRIVATE';Savings=10},@{Confidence='Review'})
        $before=$cards | ConvertTo-Json
        $inputCopy=Get-LoaCaDiagnosticReviewInput $index 'seat' $cards
        $inputCopy.ReviewOccurrences | Should -Be @(2,3)
        $inputCopy.Candidates.Count | Should -Be 1
        ($inputCopy | ConvertTo-Json -Depth 6) | Should -Not -Match 'PRIVATE|Savings|seat|Link'
        $inputCopy.Candidates[0].Alias='test'
        (Get-LoaCaDiagnosticCandidate $index 'seat').Alias | Should -BeExactly $first.Alias
        ($cards | ConvertTo-Json) | Should -BeExactly $before
        Get-LoaCaDiagnosticReviewInput $index 'seat' @(@{Confidence='High'}) | Should -BeNullOrEmpty
        Get-LoaCaDiagnosticReviewInput $index 'other' $cards | Should -BeNullOrEmpty
        $first.Direction | Should -BeExactly Exclude
        (Get-LoaCaDiagnosticCandidate $index 'seat').AccountRef | Should -BeExactly $first.AccountRef
        ($first | ConvertTo-Json -Compress) | Should -Not -Match '[0-9a-f]{8}-|PRIVATE|seat'
        $first.Dimension | Should -BeExactly General
        $first.AccountRef | Should -Not -BeNullOrEmpty
        @(Get-LoaCaDiagnosticCandidate $index 'other').Count | Should -Be 0
        $oldIndex=$index
        $null=Get-LoaCaDiagnosticIssue @params
        $oldIndex.Count | Should -Be 0
        (Get-LoaCaDiagnosticCandidate $index 'seat').AccountRef | Should -Not -Be $first.AccountRef
        $record.General.State='Covered'
        @(Get-LoaCaDiagnosticCandidate $index 'seat').Count | Should -Be 0
        $record.General.State='Unknown'
        $record.General.Causes+=@('RoleExclusion')
        @(Get-LoaCaDiagnosticCandidate $index 'seat').Count | Should -Be 0
        $record.General.Causes=@('DirectExclusion')
        $data.CaPoliciesIncludeAll[0].ExcludedUpns=@('seat')
        @(Get-LoaCaDiagnosticCandidate $index 'seat').Count | Should -Be 0
        $data.CaPoliciesIncludeAll[0].ExcludedUpns=@()
        $data.CaPoliciesIncludeAll+=@($data.CaPoliciesIncludeAll[0].Clone())
        $data.CaPoliciesIncludeAll[1].PolicyKey=[guid]::NewGuid().ToString()
        $null=Get-LoaCaDiagnosticIssue @params
        @(Get-LoaCaDiagnosticCandidate $index 'seat').Count | Should -Be 0
        $index.Clear()
        @(Get-LoaCaDiagnosticCandidate $index 'seat').Count | Should -Be 0
    }
}

Describe 'T9 same-run attribution' {
    BeforeEach {
        Import-Module "$caRoot/modules/CaConsultantDiagnostics.psm1" -Force -ErrorAction Stop
        $data=Get-TestData
        $data.RiskPoliciesScoped=@()
        $index=$null
        $map=@{Evidence=@{}}
        foreach ($seat in 'first','second','other') {
            $map.Evidence[$seat]=@{Source='Mapped';General=@{State='Unknown';Causes=@('DirectExclusion')}}
        }
        $params=@{EntraData=$data;ScopeMap=$map;GuestUpns=@();LinkIndex=[ref]$index}
        $issues=@(Get-LoaCaDiagnosticIssue @params)
        $issues.Count | Should -Be 1
        $cards=@{}
        foreach ($seat in 'first','second','other') {
            $producer='110-ComplianceGaps.ps1'
            $pair=@(@{Confidence='Review';Tag='CA_COMPLIANCE';Producer=$producer},
                @{Confidence='Review';Tag='CA_COMPLIANCE';Producer=$producer;Text='DirectExclusion';Savings=10})
            $trace=@(for ($i=0; $i -lt 2; $i++) {
                @{Position=$i+1;Producer=$producer;Card=$pair[$i]
                    Facts=@{CaEntry=$map.Evidence[$seat].General;CaDimension='General';CaReason='Coverage'}}
            })
            $bound=Get-LoaCaDiagnosticReviewInput $index $seat $pair -ReviewTrace $trace
            $bound.Proven.Count | Should -Be 2
            $pair[0].CaDependency=$bound.Proven[0]
            $cards[$seat]=$pair
            if ($seat -eq 'first') { $repeatProof=$bound.Proven[1] }
        }
        $cards.other[0].Remove('CaDependency')
    }
    It 'counts only two proven findings and accounts for one cause despite unrelated Reviews' {
        $r=Measure-LoaCaReviewLink $index $cards
        $r.Count | Should -Be 1
        $r[$issues[0].Alias].Findings | Should -Be 2
        $r[$issues[0].Alias].Accounts | Should -Be 2
        ($r | ConvertTo-Json) | Should -Not -Match 'first|second|other|Savings|repeat|CA_COMPLIANCE'
        $index.Count | Should -Be 0
    }
    It 'keeps repeated occurrences distinct on the same account' {
        $cards.Remove('second')
        $cards.first[1].CaDependency=$repeatProof
        $r=Measure-LoaCaReviewLink $index $cards
        $r.C001.Findings | Should -Be 2
        $r.C001.Accounts | Should -Be 1
    }
    It 'rejects a mismatched <_> on an otherwise identical Review' -ForEach 'Producer','Occurrence','Run','AccountRef','Alias','Policy','Dimension','Reason','Path','Direction' {
        $cards.first[0].CaDependency[$_]='wrong'
        $r=Measure-LoaCaReviewLink $index $cards
        $r.C001.Findings | Should -Be 1
        $r.C001.Accounts | Should -Be 1
    }
    It 'does not infer a link from confidence, aliases, a copied proof or unrelated prose' {
        $cards.other[0].CaDependency=$cards.first[0].CaDependency
        $cards.first[0].Confidence='High'
        $cards.second[0].Remove('Producer')
        (Measure-LoaCaReviewLink $index $cards).Count | Should -Be 0
        $issues.Count | Should -Be 1
    }
    It 'revalidates eligibility after <_>' -ForEach 'coverage','exclusion','ambiguity','gap','conflict' {
        $cards.Remove('second')
        switch ($_) {
            coverage { $map.Evidence.first.General.State='Confirmed' }
            exclusion { $data.CaPoliciesIncludeAll[0].ExcludedUpns=@('first') }
            conflict { $map.Evidence.first.General.Causes+='RoleExclusion' }
            default {
                if ($_ -eq 'gap') { $data.CaPolicyListComplete=$false }
                else {
                    $copy=$data.CaPoliciesIncludeAll[0].Clone()
                    $copy.PolicyKey=[guid]::NewGuid().ToString()
                    $data.CaPoliciesIncludeAll+=@($copy)
                }
                $null=Get-LoaCaDiagnosticIssue @params
                $null=Get-LoaCaDiagnosticCandidate $index first
                $cards.first[0].CaDependency.Run=$index.Run
                $cards.first[0].CaDependency.AccountRef=$index.Refs.first
            }
        }
        (Measure-LoaCaReviewLink $index $cards).Count | Should -Be 0
        $index.Count | Should -Be 0
    }
    It 'clears the caller index when a producer interrupts enumeration' {
        Mock Get-LoaCaDiagnosticCandidate -ModuleName CaConsultantDiagnostics { throw [OperationCanceledException]::new('cancelled') }
        { Measure-LoaCaReviewLink $index $cards } | Should -Throw '*cancelled*'
        $index.Count | Should -Be 0
    }
    It 'leaves real scenario Reviews without explicit dependencies unlinked' -Tag Integration {
        $folder=Join-Path $TestDrive 'scenario'
        Initialize-CaArm $folder -Candidate
        $arm=Invoke-CaArm $folder Granted
        $reviews=@(foreach ($row in $arm.Cards) { $row.Recommendations | Where-Object Confidence -eq Review })
        $reviews.Count | Should -BeGreaterThan 0
        (Measure-LoaCaReviewLink $index @{first=$reviews}).Count | Should -Be 0
        $index.Count | Should -Be 0
    }
}
