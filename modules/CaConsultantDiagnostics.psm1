# Read only materialized collection evidence. Directory keys and account lookups
# stay inside this invocation or in an explicitly requested, caller-owned index.
function ConvertTo-CaKey($Value) {
    $id=[guid]::Empty
    if ([guid]::TryParseExact([string]$Value,'D',[ref]$id) -and $id -ne [guid]::Empty) { $id.ToString('D') }
}

function Get-CaGroupObservation($Read) {
    if (!$Read) {
        @{Operation='NotRead';State='Unverified';Evidence=@{}}
        return
    }
    $d=$Read.Diagnostic
    if (!$d) {
        if (!$Read.Complete) { @{Operation='Membership';State='Unverified';Evidence=@{}} }
        return
    }
    if ($d.Visibility.Gap) {
        $op=if ($d.Visibility.Classification -eq 'Hidden') { 'Access' } else { 'Visibility' }
        @{Operation=$op;State='Unverified';Evidence=$d.Visibility}
    }
    if (!$Read.Complete -and $Read.Cause -eq 'MembershipAccess' -and !$d.Visibility.Gap) {
        @{Operation='Access';State='Unverified';Evidence=$d.Visibility}
    } elseif (!$Read.Complete -and $Read.Cause -ne 'MembershipAccess') {
        @{Operation='Membership';State='Unverified';Evidence=$d}
    } elseif ($d.Recovery -eq 'Recovered') {
        @{Operation='Membership';State='Recovered';Evidence=$d}
    }
}

function Get-LoaCaDiagnosticIssue {
    <#
    .SYNOPSIS
        Groups materialized Conditional Access gaps by object and operation.
    .DESCRIPTION
        No directory calls. ObservedAt describes this projection, not the original request.
        For optional account candidates supply the matching ScopeMap, GuestUpns and
        LinkIndex by reference. Clear the private index after this run.
    #>
    param($EntraData,[datetime]$ObservedAt=[datetime]::UtcNow,[ref]$LinkIndex,$ScopeMap,$GuestUpns)
    $causes=@{}
    $policyKeys=@{}
    $complete=$EntraData.CaPolicyListComplete -eq $true -and !$EntraData.CaPoliciesSkipped
    if ($LinkIndex) {
        if ($LinkIndex.Value) { $LinkIndex.Value.Clear() }
        $LinkIndex.Value=@{}
    }
    function Add-Cause($Type,$Key,$Observation,$Use) {
        $causeKey="$Type|$Key|$($Observation.Operation)"
        if (!$causes.ContainsKey($causeKey)) {
            $causes[$causeKey]=@{Type=$Type;Key=$causeKey;Observation=$Observation;Uses=@{};Policies=@{}}
        }
        if ($Use) {
            $cause=$causes[$causeKey]
            $cause.Uses[$Use.Key]=$Use
            $cause.Policies[$Use.PolicyKey]=$true
            $policyKeys[$Use.PolicyKey]=$true
        }
    }

    # A missing input record alone is not proof of an incomplete list.
    if (!$complete -and $null -ne $EntraData.CaPolicyListComplete) {
        Add-Cause -Type Policy -Key List -Observation @{Operation='PolicyList';State='Unverified';Evidence=@{Skipped=$EntraData.CaPoliciesSkipped}} -Use $null
    }
    foreach ($bucket in 'CaPoliciesIncludeAll','CaPoliciesScoped','RiskPoliciesIncludeAll','RiskPoliciesScoped') {
        $dimension=if ($bucket.StartsWith('Risk')) { 'Risk' } else { 'General' }
        foreach ($policy in $EntraData[$bucket]) {
            $policyKey=ConvertTo-CaKey $policy.PolicyKey
            if (!$policyKey) { $complete=$false; continue }
            $scoped=$bucket.EndsWith('Scoped') -or $policy.ScopedTarget
            foreach ($side in 'Include','Exclude') {
                $edges=[Collections.Generic.List[object]]::new()
                foreach ($id in $policy[$side+'Groups']) {
                    $edges.Add(@{Group=$id;Path='Direct';Role=''})
                }
                foreach ($id in $policy[$side+'Roles']) {
                    $role=ConvertTo-CaKey $id
                    if (!$role) { $complete=$false; continue }
                    $groups=$EntraData.RoleGroups[$id]
                    $groupGap=$false
                    foreach ($g in $groups.Keys) {
                        $edges.Add(@{Group=$g;Path='Role';Role=$role})
                        if (!$EntraData.GroupReadEvidence[$g].Complete) { $groupGap=$true }
                    }
                    # A failed role group alone also marks its template incomplete.
                    # Keep an independent list/holder gap without counting that group twice.
                    if ($EntraData.RoleReadFailures[$id] -or !$EntraData.AdminRolesLoaded -or
                        (!$groupGap -and $EntraData.IncompleteRoleTemplates -contains $id)) {
                        $edges.Add(@{Path='Role';Role=$role})
                    }
                }
                foreach ($edge in $edges) {
                    $use=@{
                        Key="$policyKey|$side|$($edge.Path)|$($edge.Role)"
                        PolicyKey=$policyKey; Direction=$side; Path=$edge.Path; Role=$edge.Role
                        Policy=$policy; Kind=$dimension; Scoped=$scoped
                    }
                    if (!$edge.Group) {
                        Add-Cause -Type Role -Key $edge.Role -Observation @{Operation='RoleHolders';State='Unverified';Evidence=@{}} -Use $use
                        continue
                    }
                    $group=ConvertTo-CaKey $edge.Group
                    if (!$group) { $complete=$false; continue }
                    $read=$EntraData.GroupReadEvidence[$group]
                    foreach ($obs in Get-CaGroupObservation $read) {
                        Add-Cause -Type Group -Key $group -Observation $obs -Use $use
                    }
                }
            }
        }
    }

    $policyAlias=@{}
    foreach ($key in $policyKeys.Keys | Sort-Object) { $policyAlias[$key]='P{0:D3}' -f ($policyAlias.Count+1) }
    $eligible=@{}
    $subjectRefs=@{}
    $number=0
    $order=@({$_.Observation.State},{$_.Type},{($_.Uses.Values.Direction | Sort-Object -Unique) -join ','},{$_.Key})
    foreach ($cause in $causes.Values | Sort-Object -Property $order) {
        $number++
        $alias='C{0:D3}' -f $number
        $obs=$cause.Observation
        $uses=@(foreach ($use in $cause.Uses.Values | Sort-Object Direction,Path,Key) {
            if ($LinkIndex -and $complete -and $obs.State -eq 'Unverified') {
                $subject=$cause.Key.Substring(0,$cause.Key.LastIndexOf('|'))
                if (!$subjectRefs.ContainsKey($subject)) { $subjectRefs[$subject]=[guid]::NewGuid().ToString('N') }
                $roleRef='Direct'
                if ($use.Role) {
                    $roleKey="Role|$($use.Role)"
                    if (!$subjectRefs.ContainsKey($roleKey)) { $subjectRefs[$roleKey]=[guid]::NewGuid().ToString('N') }
                    $roleRef=$subjectRefs[$roleKey]
                }
                $reason=$use.Path+$(if ($use.Direction -eq 'Include') {'Inclusion'} else {'Exclusion'})
                $dims=@($use.Kind)
                if ($use.Scoped) { $dims+="Scoped$($use.Kind)" }
                foreach ($dim in $dims) {
                    # Ambiguous buckets stay unavailable. No second policy scan per seat.
                    $slot="$dim|$reason"
                    if ($eligible.ContainsKey($slot) -or $obs.Operation -eq 'NotRead') { $eligible[$slot]=$null }
                    else {
                        $eligible[$slot]=@{Use=$use;Cause=$cause.Key;Alias=$alias;PolicyAlias=$policyAlias[$use.PolicyKey]
                            SubjectRef=$subjectRefs[$subject];SubjectType=$cause.Type;RoleRef=$roleRef
                            Operation=$obs.Operation;EvidenceState=$obs.State}
                    }
                }
            }
            @{Policy=$policyAlias[$use.PolicyKey];Direction=$use.Direction;Path=$use.Path}
        })
        $next=switch ($obs.Operation) {
            PolicyList { 'Review policy list completeness.' }
            RoleHolders { 'Check whether the role holders could be read.' }
            Visibility { 'Check the group visibility lookup.' }
            Access { 'Check whether hidden membership could be read.' }
            default { if ($obs.State -eq 'Recovered') { 'No further check indicated.' } else { 'Verify the current group reference separately.' } }
        }
        [pscustomobject]@{
            Alias=$alias; Source='Collection'; ObservedAt=$ObservedAt; Stage='Evidence projection'
            ObjectType=$cause.Type; Operation=$obs.Operation; State=$obs.State; Evidence=$obs.Evidence
            Uncertainty=$(if ($obs.State -eq 'Recovered') { 'None' } else { $obs.Operation })
            NextCheck=$next; PolicyCount=$cause.Policies.Count; UseCount=$uses.Count
            CoverageComplete=$complete; Uses=$uses
        }
    }
    if ($LinkIndex -and $complete -and $ScopeMap.Evidence -and $null -ne $GuestUpns) {
        $LinkIndex.Value=@{Eligible=$eligible;Refs=@{};Evidence=$ScopeMap.Evidence;Guests=$GuestUpns;Run=[guid]::NewGuid().ToString('N')}
    }
}

# Stream one seat from the same run. The caller owns and clears the optional
# index. Candidates are internal evidence only, never a finding or an amount.
function Get-LoaCaDiagnosticCandidate {
    <#
    .SYNOPSIS
        Streams uniquely attributable account evidence from an optional same-run index.
    .DESCRIPTION
        A candidate does not establish a finding link. Multiple possible causes
        (including two failed operations for one group) leave the slot unavailable.
    #>
    param($Index,[string]$Account)
    if (!$Index.Run -or !$Index.Evidence.ContainsKey($Account)) { return }
    $record=$Index.Evidence[$Account]
    if ($record.Source -ne 'Mapped') { return }
    $guest=$Index.Guests.Contains($Account)
    foreach ($dim in 'General','Risk','ScopedGeneral','ScopedRisk') {
        $entry=$record[$dim]
        if ($entry.State -ne 'Unknown' -or $entry.Causes.Count -ne 1 -or $entry.RetainedExclusion) { continue }
        $reason=$entry.Causes[0]
        $match=$Index.Eligible["$dim|$reason"]
        if (!$match) { continue }
        $use=$match.Use
        $policy=$use.Policy
        $exclude=$policy.ConfirmedExclude ?? $policy.ExcludedUpns
        if ($null -eq $exclude -or $exclude.Contains($Account) -or ($guest -and $policy.ExcludesGuests)) { continue }
        $include=$policy.ConfirmedInclude ?? $policy.IncludedUpns
        $inside=!$use.Scoped -or ($guest -and $policy.IncludesGuests) -or ($null -ne $include -and $include.Contains($Account))
        # An unknown exclusion requires known inclusion. An unknown inclusion
        # requires the opposite, including the absence of a confirmed guest match.
        if (($use.Direction -eq 'Exclude') -ne $inside) { continue }
        # A consultant can compare an archived group locally. Keep the directory
        # key inside this index. The same group has a different code next run.
        if ($match.SubjectType -ceq 'Group' -and $use.Path -ceq 'Direct' -and $match.CodeRun -cne $Index.Run) {
            $bytes=[Text.Encoding]::UTF8.GetBytes("$($Index.Run)/$($match.Cause.Split('|')[1])")
            $match.SubjectRef=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)).Substring(0,32).ToLowerInvariant()
            $match.CodeRun=$Index.Run
        }
        # At most one opaque reference per mapped account with a candidate.
        if (!$Index.Refs.ContainsKey($Account)) { $Index.Refs[$Account]=[guid]::NewGuid().ToString('N') }
        @{
            Run=$Index.Run; AccountRef=$Index.Refs[$Account]; Dimension=$dim; Reason=$reason; Direction=$use.Direction
            Path=$use.Path; Policy=$match.PolicyAlias; Alias=$match.Alias
            RoleRef=$match.RoleRef; SubjectRef=$match.SubjectRef; SubjectType=$match.SubjectType; Operation=$match.Operation
            EvidenceState=$match.EvidenceState; Scope=$(if ($use.Scoped) { 'Scoped' } else { 'All' })
        }
    }
}

# Assemble sentences from fixed vocabulary. Never print labels, error bodies,
# identifiers or the status of a different operation.
function Get-CaNoticeFact($Issue) {
    $d=$Issue.Evidence
    switch ($Issue.Operation) {
        # NotRead has no observed failure to explain. Keep the existing warning alone.
        NotRead { return }
        RoleHolders { return 'The list of role holders was incomplete.' }
        Access { return 'The audit could not verify access to the full membership list.' }
        Visibility {
            if ($d.State -eq 'Failed' -and ($d.Status -is [int] -or $d.Status -is [long]) -and $d.Status -ge 400 -and $d.Status -le 599) {
                return "The group visibility lookup returned $($d.Status)."
            }
            return 'Group visibility could not be checked.'
        }
        Membership {
            $last=$d.Last
            $status=if ($last.Status -is [int] -or $last.Status -is [long]) { $last.Status }
            $request=if ($d.First.Reason -eq 'CountShortfall') { 'second membership request' } else { 'membership request' }
            $fact=if ($d.Recovery -eq 'StillShort') {
                'The second read still returned fewer distinct members than expected.'
            } elseif ($d.Recovery -eq 'Unverified') {
                'The second read could not verify the membership count.'
            } elseif ($status -ge 400 -and $status -le 599) {
                if ($status -in 429,503) { "The directory could not complete this read (HTTP $status)." }
                else { "The $request returned $status." }
            } elseif ($d.First.Reason -eq 'CountShortfall') {
                'The second membership request could not be completed.'
            } else { 'Group membership could not be verified.' }
            if ($last.FailedPage -gt 1) {
                $fact="The membership list ended before all pages could be verified. $fact"
            } elseif ($status -eq 404) {
                $fact+=' The read-only reference check can show whether the group still resolves.'
            }
            if ($d.Size.State -eq 'ThresholdOnly' -or ($d.Size.State -eq 'Measured' -and $d.Size.Count -gt 10000)) {
                $fact+=' Full membership of the large group could not be verified.'
            }
            return $fact
        }
    }
}

function Format-LoaCaConsultantNotice {
    <#
    .SYNOPSIS
        Returns one bounded, anonymous explanation of unresolved collection checks.
    #>
    param([object[]]$Issues)
    $paths=@{
        'Direct/Include'='direct inclusion'; 'Direct/Exclude'='direct exclusion'
        'Role/Include'='inclusion through a role'; 'Role/Exclude'='exclusion through a role'
    }
    $facts=[ordered]@{}
    $notice=''
    foreach ($issue in $Issues) {
        if ($issue.Source -ne 'Collection' -or $issue.State -ne 'Unverified') { continue }
        if ($issue.Operation -eq 'PolicyList') {
            $notice='The list of Conditional Access policies was incomplete.'
            continue
        }
        $fact=Get-CaNoticeFact $issue
        if (!$fact) { continue }
        foreach ($use in $issue.Uses) {
            $path=$paths["$($use.Path)/$($use.Direction)"]
            if (!$path -or !$use.Policy) { continue }
            if (!$facts.Contains($fact)) { $facts[$fact]=@{Operation=$issue.Operation;Policies=@{};Paths=@{}} }
            $facts[$fact].Policies[$use.Policy]=$true
            $facts[$fact].Paths[$path]=$true
        }
    }
    foreach ($fact in $facts.Keys) {
        $count=$facts[$fact].Policies.Count
        $uses=@($facts[$fact].Paths.Keys | Sort-Object)
        $scope=if ($count -eq 1) { 'one enabled Conditional Access policy' } else { "$count enabled Conditional Access policies" }
        $line=if ($facts[$fact].Operation -eq 'Membership' -and $uses.Count -eq 1 -and $uses[0] -eq 'direct exclusion' -and $count -eq 1) {
            "One enabled Conditional Access policy has an exclusion whose group membership could not be verified. $fact"
        } else {
            "An assignment check was incomplete for $scope ($($uses -join ', ')). $fact"
        }
        if ($notice.Length+$line.Length -gt 560) {
            if (!$notice) { return 'A Conditional Access assignment could not be verified.' }
            return "$notice Additional checks were incomplete."
        }
        if ($notice) { $notice+=' ' }
        $notice+=$line
    }
    if ($notice) { return $notice }
}

# Verify the complete, run-local candidate, not a match on text, a tag or a price.
function Test-CaReviewDependency($Proof,$Match,$Producer,$Position) {
    if ($Proof -isnot [Collections.IDictionary] -or $Producer -isnot [string] -or
        [string]::IsNullOrWhiteSpace($Producer) -or $Proof.Producer -isnot [string] -or
        $Producer -cne $Proof.Producer -or $Proof.Occurrence -isnot [int] -or
        $Proof.Occurrence -ne $Position) { return $false }
    foreach ($key in $Match.Keys) {
        if ($Proof[$key] -isnot [string] -or $Proof[$key] -cne $Match[$key]) { return $false }
    }
    return $true
}

# The producer identifies its dependency at the branch that consumed the
# mapped dimension. Its in-memory entry must be this account's exact entry.
# Never retain that object, the card, or the directory keys in a proof.
function Get-CaOccurrenceProof($Index,$Account,$Recommendations,$ReviewTrace,$Candidates) {
    if ($ReviewTrace.Count -ne $Recommendations.Count) { return }
    for ($i=0; $i -lt $Recommendations.Count; $i++) {
        $card=$Recommendations[$i]
        $source=$ReviewTrace[$i]
        $facts=$source.Facts
        if ($card.Confidence -cne 'Review' -or $card.Metadata.RemediationIneligible -or $source.Position -isnot [int] -or
            $source.Position -ne $i+1 -or ![object]::ReferenceEquals($source.Card,$card) -or
            $facts -isnot [Collections.IDictionary] -or $facts.CaEntry -isnot [Collections.IDictionary] -or
            $facts.CaDimension -isnot [string] -or $facts.CaReason -isnot [string]) { continue }
        $branch="$($source.Producer)/$($card.Tag)/$($facts.CaReason)/$($facts.CaDimension)"
        if ($branch -cnotin @(
            '025-NonHumanPremium.ps1/NON_HUMAN_PREMIUM/Replacement/General'
            '110-ComplianceGaps.ps1/CA_COMPLIANCE/Coverage/General'
            '110-ComplianceGaps.ps1/CA_MDO_COMBINED/Coverage/General'
            '110-ComplianceGaps.ps1/RISK_CA_COMPLIANCE/Coverage/ScopedRisk'
            '125-GuestReview.ps1/GUEST_REVIEW/GuestAccess/General'
            '125-GuestReview.ps1/GUEST_REVIEW/GuestAccess/Risk'
        )) { continue }
        $dim=$facts.CaDimension
        $entry=$Index.Evidence[$Account][$dim]
        if (![object]::ReferenceEquals($facts.CaEntry,$entry)) { continue }
        $matchesForCard=@($Candidates | Where-Object Dimension -CEQ $dim)
        if ($matchesForCard.Count -ne 1) { continue }
        $matched=$matchesForCard[0]
        if ($dim -ceq 'Risk' -and $matched.Path -cne 'Role') { continue }
        if ($dim -ceq 'General' -and $matched.Scope -ceq 'Scoped' -and $matched.Direction -ceq 'Exclude' -and
            $matched.Path -ceq 'Direct' -and $card.Tag -ceq 'CA_COMPLIANCE') {
            $pair=@($Candidates | Where-Object Dimension -CEQ ScopedGeneral)
            if ($pair.Count -ne 1 -or $pair[0].Policy -cne $matched.Policy -or
                $pair[0].SubjectRef -cne $matched.SubjectRef -or $pair[0].Reason -cne $matched.Reason) { continue }
        }
        $proof=$matched.Clone()
        $proof.Producer=$source.Producer
        $proof.Occurrence=$source.Position
        $proof.Dependency=$facts.CaReason
        $proof.Tag=$card.Tag
        $proof
    }
}

function Get-LoaCaDiagnosticReviewInput {
    <#
    .SYNOPSIS
        Keeps candidates separate from Review positions. Only an explicit same-run
        trace can supply a proven dependency. It never proves account membership.
    #>
    param($Index,[string]$Account,$Recommendations,$ReviewTrace)
    $traced=$PSBoundParameters.ContainsKey('ReviewTrace')
    if ($traced) {
        if (!$Index.Run -or !$Index.Evidence.ContainsKey($Account)) { return }
        if (!$Index.ContainsKey('Witnesses')) { $Index.Witnesses=@{} }
        # Repeated capture makes the original ordering ambiguous. Invalidate both.
        if ($Index.Witnesses.ContainsKey($Account)) {
            $Index.Witnesses[$Account]=$null
            return
        }
        $Index.Witnesses[$Account]=@{}
    }
    $positions=@(for ($i=0; $i -lt $Recommendations.Count; $i++) {
        if ($Recommendations[$i].Confidence -eq 'Review') { $i+1 }
    })
    if (!$positions.Count) { return }
    $candidates=@(Get-LoaCaDiagnosticCandidate -Index $Index -Account $Account)
    if (!$candidates.Count) { return }
    $result=@{Candidates=$candidates;ReviewOccurrences=$positions}
    if ($traced) {
        $frozen=$Index.Witnesses[$Account]
        $result.Proven=@(Get-CaOccurrenceProof $Index $Account $Recommendations $ReviewTrace $candidates)
        foreach ($proof in $result.Proven) { $frozen[$proof.Occurrence]=$proof.Clone() }
    }
    $result
}

Export-ModuleMember -Function Get-LoaCaDiagnosticIssue,Get-LoaCaDiagnosticCandidate,Format-LoaCaConsultantNotice,Get-LoaCaDiagnosticReviewInput

# The independent reference scan has its own aliases and clock. It never
# participates in ordinary account evidence, pricing or the same-run index.
function Get-LoaCaReferenceIssue {
    <#
    .SYNOPSIS
        Projects standalone directory observations into anonymous causes and coverage counts.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Scan)
    $bad=@{}
    $alias=@{}
    $missing=@{}
    $enabled=@{}
    $enabledTotal=0
    $rechecked=@{}
    $pending=@{}
    $userGap=$false
    foreach ($id in $Scan.Policies.Keys | Sort-Object) {
        $p=$Scan.Policies[$id]
        $alias[$id]='P{0:D3}' -f ($alias.Count+1)
        if (!$p.Valid) { $bad[$id]=$true }
        if ($p.State -eq 'enabled') { $enabledTotal++ }
    }
    $complete=$Scan.Listing -eq 'OK' -and !$bad.Count
    $totals=@{Policies=$alias.Count;Enabled=$enabledTotal;ExcludedUsers=0;ResolvedExcludedUsers=0;ExcludedGroups=0
        MissingObjects=0;Reference404s=0;Denied=0;Unverified=0;Unattempted=0;Rechecks=0}
    $omitted=@{}
    $issues=[Collections.Generic.List[object]]::new()
    foreach ($obj in $Scan.Objects | Sort-Object Kind,Id) {
        $absent=$obj.Active -eq 'HTTP404'
        $check=$obj.History
        $unverified=$obj.Active -notin 'OK','HTTP404'
        if ($absent) { $totals.MissingObjects++ }
        if ($unverified -and $obj.Active -ne 'NotAttempted') { $totals.Unverified++ }
        if ($obj.Active -in 'HTTP401','HTTP403') { $totals.Denied++ }
        if ($obj.Active -eq 'NotAttempted') {
            $totals.Unattempted++
            $omitted[$obj.Kind]++
        }
        $used=@{}
        $changed=$false
        $counted=$false
        $gap=$unverified
        $group=$absent -and $obj.Kind -eq 'Group'
        $conflict=$check.Conflict -or ($obj.Deleted -eq 'OK' -and $check.Events.Count -and $check.Events[-1].Action -eq 'Hard Delete group')
        if ($group) {
            if ($obj.Deleted -eq 'NotAttempted') { $omitted.Deleted++ }
            if ($check.State -eq 'NotAttempted') { $omitted.History++ }
            if ($obj.Deleted -notin 'OK','HTTP404' -or $check.State -ne 'OK' -or $conflict) { $gap=$true }
        }
        $uses=@(foreach ($use in $obj.Uses.Values | Sort-Object Policy,Direction) {
            $id=$use.Policy
            $used[$id]=$true
            if (!$counted -and $use.Direction -eq 'Exclude') {
                $counted=$true
                if ($obj.Kind -eq 'User') {
                    $totals.ExcludedUsers++
                    if ($unverified) { $userGap=$true }
                    if ($obj.Active -eq 'OK') { $totals.ResolvedExcludedUsers++ }
                } elseif ($obj.Kind -eq 'Group') { $totals.ExcludedGroups++ }
            }
            if ($absent) {
                $totals.Reference404s++
                $missing[$id]=$true
                if ($Scan.Policies[$id].State -eq 'enabled') { $enabled[$id]=$true }
            }
            if ($group) {
                if ($use.Recheck -eq 'NotAttempted') { $pending[$id]=$true }
                else { $rechecked[$id]=$true }
            }
            if ($group -and $use.Recheck -ne 'Confirmed') {
                $gap=$true
                if ($use.Recheck -in 'Changed','Disappeared') { $changed=$true }
            }
            $policyState=switch ($Scan.Policies[$id].State) {
                enabled { 'enabled' }
                disabled { 'disabled' }
                enabledForReportingButNotEnforced { 'report-only' }
                default { 'unverified' }
            }
            @{Policy=$alias[$id];State=$policyState;Direction=$use.Direction;Path='Direct';Recheck=$use.Recheck}
        })
        if ($obj.Active -eq 'OK') { continue }
        if ($gap) { foreach ($id in $used.Keys) { $bad[$id]=$true } }
        $historyOK=$check.State -eq 'OK'
        $state=if ($unverified) { 'Unverified' }
            elseif (!$group) { 'Unresolved' }
            elseif ($changed -or $conflict) { 'Conflict' }
            elseif ($obj.Deleted -eq 'OK') { 'DeletedGroup' }
            elseif ($gap -or !$complete) { 'Unresolved' }
            elseif ($check.Events.Count) { 'HistoricalDeletion' }
            else { 'LikelyOrphan' }
        $evidence=@{Active=$obj.Active;Deleted=$obj.Deleted;History=$check.State
            Deletes=$null;HardDeletes=$null;Restores=$null;ObservedEvents=$(if ($historyOK -or $check.Events.Count) { $check.Events.Count })}
        if ($historyOK) {
            $evidence.Deletes=@($check.Events | Where-Object Action -eq 'Delete group').Count
            $evidence.HardDeletes=@($check.Events | Where-Object Action -eq 'Hard Delete group').Count
            $evidence.Restores=@($check.Events | Where-Object Action -eq 'Restore group').Count
        }
        $issues.Add(@{Alias='C{0:D3}' -f ($issues.Count+1);Source='ReferenceScan';ObservedAt=$Scan.Finished
            Stage='Directory lookup';Operation='Reference';ObjectType=$obj.Kind;State=$state;Evidence=$evidence
            PolicyCount=$used.Count;UseCount=$uses.Count;Uses=$uses;CoverageComplete=(!$gap -and $complete)
            Uncertainty=$(if ($gap) {'Incomplete'} else {'Current reference'})
            NextCheck=$(if ($gap) {'Repeat incomplete checks.'} else {'Confirm the intended assignment with the policy owner.'})})
    }
    $totals.PoliciesWith404=$missing.Count
    $totals.EnabledWith404=$enabled.Count
    $totals.IncompletePolicies=$bad.Count
    $totals.Rechecks=$rechecked.Count
    if ($pending.Count) { $omitted.Recheck=$pending.Count }
    if ($Scan.Listing -ne 'OK' -and !$alias.Count) {
        foreach ($name in @($totals.Keys)) { $totals[$name]=$null }
    } else {
        $fields=@()
        if (!$complete) { $fields+='Enabled','ExcludedUsers','ExcludedGroups','ResolvedExcludedUsers' }
        if ($userGap) { $fields+='ResolvedExcludedUsers' }
        if (!$complete -or $totals.Unverified -or $totals.Unattempted) { $fields+='PoliciesWith404','EnabledWith404','Reference404s','MissingObjects' }
        foreach ($name in $fields) { if (!$totals[$name]) { $totals[$name]=$null } }
    }
    $totals.Omitted=$omitted
    $totals.Result=if ($complete -and !$bad.Count -and !$Scan.Coverage.Stop) {'COMPLETE'} else {'PARTIAL'}
    $totals.InventoryComplete=$complete
    $totals.LowerBounds=(!$complete -or $totals.Unverified -gt 0 -or $totals.Unattempted -gt 0)
    $totals.Listing=$Scan.Listing
    $totals.Issues=$issues.ToArray()
    $totals.Coverage=$Scan.Coverage
    $totals.Started=$Scan.Started
    $totals.Finished=$Scan.Finished
    $totals
}
Export-ModuleMember -Function Get-LoaCaReferenceIssue

function Measure-LoaCaReviewLink {
    <#
    .SYNOPSIS
        Consumes a single tenant run's optional index and returns only proven cause counts.
    .DESCRIPTION
        Findings are keyed by account, producer and original one-based position.
        An absent count is unavailable. Scenario dependencies require an original trace.
        The caller must also clear the index if it abandons the run before calling.
    #>
    param($Index,$Findings)
    $counts=@{}
    try {
        if (!$Index.Run) { return $counts }
        foreach ($account in $Findings.Keys) {
            if (!$Index.Refs.ContainsKey($account)) { continue }
            $verified=@(Get-LoaCaDiagnosticCandidate $Index $account)
            $seen=@{}
            $cards=$Findings[$account]
            for ($i=0; $i -lt $cards.Count; $i++) {
                $card=$cards[$i]
                $proof=$card.CaDependency
                if ($card.Confidence -cne 'Review' -or $proof -isnot [Collections.IDictionary]) { continue }
                if (!$Index.Witnesses) { continue }
                $saved=$Index.Witnesses[$account]
                if (!$saved -or !$saved.ContainsKey($i+1)) { continue }
                $expected=$saved[$i+1]
                if ($proof.Dependency -isnot [string] -or $proof.Dependency -cne $expected.Dependency -or
                    $proof.Producer -cne $expected.Producer -or $proof.Dimension -cne $expected.Dimension -or
                    $card.Tag -isnot [string] -or $card.Tag -cne $expected.Tag -or
                    $proof.Tag -isnot [string] -or $proof.Tag -cne $expected.Tag) { continue }
                foreach ($match in $verified) {
                    if (!(Test-CaReviewDependency $proof $match $card.Producer ($i+1))) { continue }
                    if (!(Test-CaReviewDependency $expected $match $card.Producer ($i+1))) { continue }
                    $alias=$match.Alias
                    if (!$counts[$alias]) { $counts[$alias]=@{Accounts=0;Findings=0} }
                    $counts[$alias].Findings++
                    if (!$seen[$alias]) { $counts[$alias].Accounts++; $seen[$alias]=$true }
                    break
                }
            }
        }
        $counts
    } finally { if ($null -ne $Index) { $Index.Clear() } }
}
Export-ModuleMember -Function Measure-LoaCaReviewLink

function Format-LoaCaReferenceSummary {
    <#
    .SYNOPSIS
        Formats the anonymous scan projection. No directory records or account joins.
    #>
    param($Result)
    function Show-Count($Number) {
        if ($null -eq $Number) { 'unknown' } else { [int]$Number }
    }
    $r=$Result
    $c=$r.Coverage
    "$($r.Result) | Conditional Access direct references | UTC $($r.Started.ToString('u')) to $($r.Finished.ToString('u'))"
    "Policy list $($r.Listing). Policies $(Show-Count $r.Policies), enabled $(Show-Count $r.Enabled), incomplete $(Show-Count $r.IncompletePolicies)."
    if ($r.LowerBounds) { 'Incomplete coverage. Observed counts are lower bounds.' }
    "Excluded users $(Show-Count $r.ExcludedUsers), resolved $(Show-Count $r.ResolvedExcludedUsers), excluded groups $(Show-Count $r.ExcludedGroups)."
    "Policies with a 404 $(Show-Count $r.PoliciesWith404), enabled $(Show-Count $r.EnabledWith404). Missing objects $(Show-Count $r.MissingObjects), references $(Show-Count $r.Reference404s)."
    "Unverified $(Show-Count $r.Unverified), denied $(Show-Count $r.Denied), unchecked $(Show-Count $r.Unattempted). Policy rechecks $(Show-Count $r.Rechecks)."
    "Attempts $($c.Attempts), logical reads $($c.Logical), retries $($c.Retries)."
    if ($c.Stop) { "Scan limit reached ($($c.Stop))." }
    foreach ($key in $r.Omitted.Keys | Sort-Object) { "Unchecked $key operations $($r.Omitted[$key])." }
    if (!$r.InventoryComplete) { 'The policy inventory is incomplete. Consider repeating the policy check.' }
    foreach ($issue in $r.Issues) {
        $e=$issue.Evidence
        $next='Consider confirming the intended assignment with the policy owner.'
        $label=switch ($issue.State) {
            LikelyOrphan { 'Likely orphaned group reference. Historical deletion is unconfirmed.' }
            DeletedGroup { 'Group found in deleted objects.' }
            HistoricalDeletion { 'Historical deletion observed. This alone cannot establish current absence.' }
            Conflict {
                $next='Consider repeating the check after directory changes settle.'
                'Conflicting evidence.'
            }
            Unverified { 'The object lookup could not be verified.' }
            default { 'Unresolved reference.' }
        }
        if (!$issue.CoverageComplete) {
            $label+=' Incomplete evidence.'
            if ($issue.State -ne 'Conflict') { $next='Consider checking access or retrying the incomplete checks.' }
        }
        "$($issue.Alias) $($issue.ObjectType) | $label"
        "  Active $($e.Active)."
        if ($issue.ObjectType -eq 'Group' -and $e.Active -eq 'HTTP404') {
            "  Deleted objects $($e.Deleted), history $($e.History)."
            if ($e.History -eq 'OK') {
                "  Observed deletes $($e.Deletes), hard deletes $($e.HardDeletes), restores $($e.Restores)."
                if (!$e.ObservedEvents) {
                    '  No matching event was found in the records available to this check. Earlier activity may be outside retention.'
                }
            } elseif ($e.ObservedEvents) { "  At least $($e.ObservedEvents) matching events observed." }
        }
        foreach ($use in $issue.Uses) {
            $suffix=if ($use.Recheck -ne 'Unavailable') { ", recheck $($use.Recheck)" }
            "  $($use.Policy) $($use.State) $($use.Direction) direct$suffix."
        }
        "  Next check | $next"
    }
    'Role membership, application targets and effective access are outside this check.'
    'Review links unavailable. This scan checks directory references only.'
}
Export-ModuleMember -Function Format-LoaCaReferenceSummary
