using module ../modules/Classes.psm1

BeforeAll {
    $root=Split-Path $PSScriptRoot
    foreach ($name in 'Helpers','ScenarioEngine','AuditLogCollection','PbiActivityCollection','ConsultantReview') {
        Import-Module "$root/modules/$name.psm1" -DisableNameChecking -ErrorAction Stop
    }
    $catalog=Initialize-SkuData -ScriptRoot $root
    $defs=@(Import-Scenarios "$root/scenarios" -WarningAction Stop)
    . "$PSScriptRoot/ConsultantReview/FamilyCoverage.ps1"
    $pin=Get-Content "$PSScriptRoot/ConsultantReview/ReasonInventory.json" -Raw | ConvertFrom-Json -AsHashtable
    $advice=Get-Content "$PSScriptRoot/fixtures/AdvisoryDecisions.json" -Raw | ConvertFrom-Json -AsHashtable
    $actions=(Get-Content "$root/remediation/RemediationActions.json" -Raw | ConvertFrom-Json -AsHashtable).Actions
    $decisions=Import-Csv "$PSScriptRoot/ConsultantReview/FamilyDecisions.csv"
    $ledger=@(Get-ReviewFamilyLedger $pin $advice $actions $decisions)

    # These synthetic cases book no savings. The expected annual costs pin the
    # catalogue amounts independently of the card and the private projection.
    function Assert-FamilyWitnessMoney($Witness,[decimal]$Cost,[int]$Tier,[string]$Confidence) {
        $Witness.Cards.Count | Should -Be 1
        $Witness.Run.Accounts[0].Findings.Count | Should -Be 1
        $card=$Witness.Cards[0]
        $finding=$Witness.Run.Accounts[0].Findings[0]
        foreach ($amounts in $card,$finding.Financial) {
            $amounts.Savings | Should -BeOfType ([decimal])
            $amounts.Savings | Should -Be 0d
            $amounts.ComplianceCost | Should -BeOfType ([decimal])
            $amounts.ComplianceCost | Should -Be $Cost
            $amounts.Tier | Should -Be $Tier
        }
        $card.Confidence | Should -BeExactly $Confidence
        $finding.Confidence | Should -BeExactly $Confidence
    }
}

Describe 'R9 independent ledger' {
    It 'rejects <_> without relying on the number of records' -ForEach 'unknown','duplicate','family swap','borrowed answer','missing reason','shared tag swap','unmapped action' {
        $rows=Import-Csv "$PSScriptRoot/ConsultantReview/FamilyDecisions.csv"
        $fault=$_
        $localActions=$actions.Clone()
        switch ($fault) {
            unknown { $rows[0].Tags+=' UNSEEN' }
            duplicate { $rows[1].Tags=$rows[0].Tags }
            'family swap' { $rows[0].Family='Plans' }
            'borrowed answer' { $rows[0].Disposition='PhoneRoute' }
            'missing reason' { $rows[0].Boundary=' ' }
            'shared tag swap' { ($rows | Where-Object Card -eq '255').Card='195' }
            'unmapped action' { $localActions.UNKNOWN_ACTION=@{Action='unclassified'} }
        }
        $message=switch ($fault) {
            unknown { 'Disposition for unknown producer or tag' }
            duplicate { 'Duplicate disposition 010-DisabledAccount.ps1/DISABLED_ACCOUNT' }
            'family swap' { 'Invalid disposition for 010' }
            'borrowed answer' { 'Unapproved answer 010-DisabledAccount.ps1/DISABLED_ACCOUNT' }
            'missing reason' { 'Invalid disposition for 010' }
            'shared tag swap' { 'No disposition 255-E3ToE1Downgrade.ps1/E3_TO_E1' }
            'unmapped action' { 'Unmapped action UNKNOWN_ACTION' }
        }
        $message | Should -Not -BeNullOrEmpty
        { Get-ReviewFamilyLedger $pin $advice $localActions $rows } | Should -Throw $message
    }
}

Describe 'R9 occurrence accounting' {
    It 'does not lose or reassign a primary or supporting observation in <_>' -ForEach @(
        'Lifecycle','Voice','Collaboration','Analytics','Scope','Protection','Plans','Adoption','Capacity'
    ) {
        $family=@($ledger | Where-Object Family -CEQ $_)
        $family.Count | Should -BeGreaterThan 0
        # Boundary probes only. Repeated source writes are not a live population.
        $sample=New-FamilyBoundary $family
        $queue=Get-LoaReviewQuestions $sample
        $queue.Counts.Questions | Should -Be 0
        $queue.Counts.Considered | Should -Be ($family.Count * 3)
        $queue.Counts.UnsupportedFindings | Should -Be ($family.Count * 2)
        $queue.Counts.Excluded | Should -Be $family.Count
        Assert-FamilyAccounting $sample $queue
    }
    It 'rejects a silently <_> finding' -ForEach 'lost','duplicated','misattributed','repositioned','reclassified','invented' {
        $sample=New-FamilyBoundary @($ledger[0],$ledger[1])
        $queue=Get-LoaReviewQuestions $sample
        $fault=$_
        $message=if ($fault -eq 'lost') { 'Lost occurrence.' } else { 'Duplicate, invented or reassigned occurrence.' }
        switch ($fault) {
            lost { $queue.Unsupported=@($queue.Unsupported[1..3]) }
            duplicated { $queue.Unsupported[1]=$queue.Unsupported[0] }
            misattributed { $queue.Unsupported[0].AccountKey=$sample.Accounts[1].AccountKey }
            repositioned { $queue.Unsupported[0].Position=2 }
            reclassified { $queue.Unsupported[0].Reason='ObservedRouting' }
            invented { $queue.Excluded+=@($queue.Excluded[0]) }
        }
        { Assert-FamilyAccounting $sample $queue } | Should -Throw $message
    }
}

Describe 'R9 producer witnesses' {
    It '<Family> keeps <Tag> separate from its suppressed twin and checks the actual private disposition' -ForEach @(
        @{Family='Lifecycle';Id=28; Tag='DEVICE_ACCOUNT';Expected='NoApprovedRule';Cost=0d;Tier=2;Confidence='Review'}
        @{Family='Voice';Id=105;Tag='TEAMS_PHONE';Expected='PhoneRoute';Cost=0d;Tier=2;Confidence='Review'}
        @{Family='Collaboration';Id=245;Tag='SPO_PLAN_MISMATCH';Expected='Plan2Need';Cost=0d;Tier=2;Confidence='Review'}
        @{Family='Analytics';Id=175;Tag='PBI_REVIEW';Expected='NoApprovedRule';Cost=0d;Tier=2;Confidence='Review'}
        @{Family='Scope';Id=110;Tag='CA_COMPLIANCE';Expected='NoIndependentQuestion';Cost=76.92d;Tier=3;Confidence='High'}
        @{Family='Protection';Id=60;Tag='ADMIN_REVIEW';Expected='NoApprovedRule';Cost=0d;Tier=2;Confidence='Review'}
        @{Family='Plans';Id=279;Tag='STANDALONE_APPS';Expected='NoIndependentQuestion';Cost=0d;Tier=2;Confidence='Medium'}
        @{Family='Adoption';Id=283;Tag='POWER_APPS_REVIEW';Expected='NoApprovedRule';Cost=0d;Tier=2;Confidence='Review'}
        @{Family='Capacity';Id=235;Tag='OD_KIOSK_WASTE';Expected='NoIndependentQuestion';Cost=0d;Tier=2;Confidence='High'}
    ) {
        $case=Invoke-FamilyWitness $Id $defs $catalog
        Assert-FamilyWitnessMoney $case $Cost $Tier $Confidence
        $case.Cards[0].Tag | Should -BeExactly $Tag
        $finding=$case.Run.Accounts[0].Findings[0]
        $source=@($ledger | Where-Object { $_.Producer -ceq $finding.Producer -and $_.Tag -ceq $Tag })
        $source.Count | Should -BeGreaterThan 0
        $source[0].Family | Should -BeExactly $Family
        $q=Get-LoaReviewQuestions $case.Run
        $q.Counts.Considered | Should -Be 1
        if ($source[0].Rule -in 'PhoneRoute','Plan2Need') {
            # Unversioned projection exercises fact recognition before display screening.
            $q.Questions.Count | Should -Be 1
            $q.Questions[0].Rule | Should -BeExactly $Expected
            $q.Questions[0].Links[0].OccurrenceKey | Should -BeExactly $finding.OccurrenceKey
        } else {
            $q.Questions.Count | Should -Be 0
            $item=@($q.Unsupported)+@($q.Excluded)
            $item.Count | Should -Be 1
            $item[0].Reason | Should -BeExactly $Expected
            $item[0].OccurrenceKey | Should -BeExactly $finding.OccurrenceKey
        }
        $other=Invoke-FamilyWitness $Id $defs $catalog -Twin
        $other.Cards.Count | Should -Be 0
        (Get-LoaReviewQuestions $other.Run).Counts.Considered | Should -Be 0
    }

    It 'withholds a question beside either a hygiene or an ordinary package' {
        $case=Invoke-FamilyWitness 245 $defs $catalog
        $run=$case.Run
        $a=$run.Accounts[0]
        $a.Remove('DisplayIssue')
        $run.QueueVersion=2
        $run.PopulationComplete=$true
        $run.Attempted=1
        $run.Skipped=0
        $proof=@{AccountKey=$a.AccountKey;RowHash=$a.RowHash;PlanMatches=$true;StableTarget=$true
            Savings=0;Compliance=0;PackageTags=@();ComplianceTags=@()}
        $run.Safety=@{Version=1;Digest='B'*64;SourceDigest='C'*64;Proof=@($proof)}
        $module=Get-Module ConsultantReview
        foreach ($tag in @('','DORMANT')+@($actions.Keys | Where-Object { $actions[$_].Hygiene })) {
            $proof.PackageTags=@($tag | Where-Object { $_ })
            $run.Safety.ProofHash=& $module { param($s) Get-ReviewProofHash $s } $run.Safety
            $q=Get-LoaReviewQuestions $run
            if (!$tag) { $q.Questions.Count | Should -Be 1; continue }
            $q.Questions.Count | Should -Be 0 -Because $tag
            $q.Unsupported[0].Reason | Should -BeExactly 'ReviewDependency'
        }
    }
}

Describe 'R9 separate evidence and answers' {
    It 'keeps the uncharged room-only assignment separate from the charged general exclusion' {
        $parts=@($ledger | Where-Object Tag -CEQ 'CA_COMPLIANCE')
        $parts.Count | Should -Be 2
        $parts[0].Rule | Should -BeExactly 'CaMembership'
        $parts[1].Rule | Should -BeNullOrEmpty
        $parts[1].Yes | Should -BeExactly 'Prohibited'
        $parts[1].Boundary | Should -Match 'room'
        $combined=@($ledger | Where-Object Tag -CEQ 'CA_MDO_COMBINED')
        $combined.Site | Should -BeExactly @('Write3','Write5')
        $combined.Evidence | Should -BeExactly @('Both controls charged','Only Defender charged')
        $combined.Yes | Should -BeExactly @('Prohibited','Prohibited')
        $combined.No | Should -BeExactly @('Prohibited','Prohibited')
        ($ledger | Where-Object Tag -CEQ 'COMPLIANCE_GAP').Disposition | Should -BeExactly 'Definition'
    }
    It 'does not convert a tenant-wide observation into an account-level answer' {
        $rows=@(Get-ReviewTenantLedger)
        @($rows.Key | Sort-Object -Unique) | Should -BeExactly @(
            'Activation','Capacity','Collection','CountedSpend','Coverage','PaidAssumption',
            'Price','Rooms','Subscription','Trial','Unassigned'
        )
        foreach ($row in $rows) {
            $row.Owner | Should -Not -BeNullOrEmpty
            $row.Boundary | Should -Not -BeNullOrEmpty
            $row.Action | Should -BeExactly 'No individual question'
            Test-Path -LiteralPath "$root/tests/$($row.Control).Tests.ps1" | Should -BeTrue
        }
    }
    It 'requires a single exact public statement or reconciliation for each side of <Rule>' -ForEach @(
        @{Rule='Plan2Need';Yes='CheckDependencies';No='CheckDependencies'}
        @{Rule='PhoneRoute';Yes='CheckDependencies';No='CheckDependencies'}
        @{Rule='PremiumAccess';Yes='CheckDependencies';No='Reconcile'}
        @{Rule='CaMembership';Yes='Reconcile';No='CheckDependencies'}
    ) {
        $rows=@($ledger | Where-Object Rule -CEQ $Rule)
        $rows.Count | Should -Be 1
        $answers=(Get-Content "$PSScriptRoot/ConsultantReview/OutcomeMatrix.json" -Raw | ConvertFrom-Json -AsHashtable).Outcomes
        # The individual matrix predates shared investigations. Never overwrite an answer it specifies.
        $answers.Contains('CaMembership') | Should -BeFalse
        $answers.CaMembership=@{Yes='Reconcile';No='The consultant confirmed that this account was not a member of the excluded group on the audit date.'}
        $module=Get-Module ConsultantReview
        foreach ($side in 'Yes','No') {
            $value=$answers[$Rule][$side]
            $rows[0].$side | Should -BeExactly (Get-Variable -Name $side -ValueOnly)
            if ($value -ceq 'Reconcile') {
                { & $module { param($r,$s) Get-ReviewStatement $r $s } $Rule $side } | Should -Throw '*Unsupported review answer*'
            } else {
                (& $module { param($r,$s) Get-ReviewStatement $r $s } $Rule $side) | Should -BeExactly $value
            }
        }
    }
}

Describe 'R9 final producer binding' {
    It 'recognizes exactly the supported sources through capture, even for repeated and shared tags' {
        $names=@($pin.Producers.Keys)
        $seen=@{}
        foreach ($row in $ledger) {
            $key="$($row.Producer)/$($row.Tag)"
            if ($seen.ContainsKey($key)) { continue }
            $run=@{RunKey='a'*32;Index=@{};Producers=$names}
            $rec=[Recommendation]@{Tag=$row.Tag;Confidence='Review';Tier=2;Priority=1;Text='Sample';Metadata=@{Presentation=@{}}}
            $trace=@(@{Position=1;Card=$rec;Producer=$row.Producer})
            $report=[pscustomobject]@{'User Principal Name'='Seat';'All Tags'=$row.Tag}
            Add-LoaReviewOccurrence $run $report @($rec) $trace Partial ([UserContext]::new()) @() $false
            $f=$run.Index.Seat.Record.Findings[0]
            $seen[$key]=$f.Reason
            $f.Producer | Should -BeExactly $row.Producer
            $f.Tag | Should -BeExactly $row.Tag
        }
        # The fourth rule requires a distinct producer witness and never arises from the tag.
        $seen.Count | Should -Be 150
        @($seen.Keys | Where-Object { $seen[$_] -cne 'Unclassified' } | Sort-Object) | Should -BeExactly @(
            '105-TeamsPhone.ps1/TEAMS_PHONE','174-PowerBiPpuAccessReview.ps1/PBI_PPU_ACCESS_REVIEW',
            '245-SharePointMismatch.ps1/SPO_PLAN_MISMATCH'
        )
        $seen['110-ComplianceGaps.ps1/CA_COMPLIANCE'] | Should -BeExactly 'Unclassified'
    }

    It 'keeps one unsupported <Family> observation visible without clearing or duplicating a separate account decision' -ForEach @(
        @{Family='Lifecycle';Tag='ONBOARDING_WATCH'}
        @{Family='Voice';Tag='PSTN_RIGHTSIZE'}
        @{Family='Collaboration';Tag='SPO_PLAN_MISMATCH'}
        @{Family='Analytics';Tag='PBI_REVIEW'}
        @{Family='Scope';Tag='CA_COMPLIANCE'}
        @{Family='Protection';Tag='ADMIN_REVIEW'}
        @{Family='Plans';Tag='FRONTLINE_BLOCKED'}
        @{Family='Adoption';Tag='DUPLICATE_PERSON'}
        @{Family='Capacity';Tag='STORAGE_WARNING'}
    ) {
        $row=$ledger | Where-Object { $_.Family -ceq $Family -and $_.Tag -ceq $Tag } | Select-Object -First 1
        $row | Should -Not -BeNullOrEmpty
        $run=New-FamilyMixedRun $row
        $q=Get-LoaReviewQuestions $run
        $q.Questions.Count | Should -Be 1
        $q.Questions[0].Rule | Should -BeExactly 'PhoneRoute'
        $q.Questions[0].AccountKey | Should -BeExactly $run.Accounts[1].AccountKey
        $q.Counts.Considered | Should -Be 4
        $q.Counts.Links | Should -Be 2
        $q.Counts.AdditionalLinks | Should -Be 1
        $q.Links.OccurrenceKey | Should -BeExactly $run.Accounts[1].Findings.OccurrenceKey
        $q.Counts.UnsupportedFindings | Should -Be 2
        $q.HeldRows | Should -Be @(1)
        $q.Unsupported.OccurrenceKey | Should -Contain $run.Accounts[0].Findings[1].OccurrenceKey
        $q.Unsupported.Reason | Should -Contain 'ReviewDependency'
        $expected=if ($Tag -ceq 'SPO_PLAN_MISMATCH') { 'IncompleteEvidence' } else { 'NoApprovedRule' }
        $q.Unsupported.Reason | Should -Contain $expected
        $run.Accounts[1].Findings[1].Facts.ZeroMinute=$true
        $conflict=Get-LoaReviewQuestions $run
        $conflict.Counts.Questions | Should -Be 0
        $conflict.Counts.UnsupportedFindings | Should -Be 4
        @($conflict.Unsupported | Where-Object Reason -CEQ 'ConflictingEvidence').Count | Should -Be 2
    }
}

Describe 'R9 price and coverage guards' {
    It 'separates a price gap from missing activity and a future Power Apps dependency' {
        $parts=@($ledger | Where-Object Tag -CEQ PBI_REVIEW)
        $parts.Disposition | Should -BeExactly @('Definition','Collection','Price','Collection')
        $parts[2].Owner | Should -BeExactly 'Subscription owner'
        $apps=@($ledger | Where-Object Tag -CEQ POWER_APPS_REVIEW)
        $apps[-1].Disposition | Should -BeExactly 'Held'
        $apps[-1].Boundary | Should -Match 'model-driven'
        $apps[-1].Yes | Should -BeExactly 'Prohibited'
    }

    It 'preserves <Mode> coverage without any membership authority' -ForEach @(
        @{Mode='RoomsOnly';Cost=0;Confidence='Review'}
        @{Mode='KnownPerson';Cost=76.92d;Confidence='High'}
        @{Mode='ChargedCombined';Cost=97.68d;Confidence='High'}
        @{Mode='RoomsCombined';Cost=20.76d;Confidence='Review'}
        @{Mode='Unlicensed';Cost=0;Confidence='High'}
    ) {
        $sample=Invoke-FamilyWitness 110 $defs $catalog -Mode $Mode
        Assert-FamilyWitnessMoney $sample $Cost 3 $Confidence
        $finding=$sample.Run.Accounts[0].Findings[0]
        $expectedTag=if ($Mode -like '*Combined') { 'CA_MDO_COMBINED' } else { 'CA_COMPLIANCE' }
        $finding.Tag | Should -BeExactly $expectedTag
        $q=Get-LoaReviewQuestions $sample.Run
        $q.Counts.Questions | Should -Be 0
        $q.Investigations.Count | Should -Be 0
        if ($Mode -eq 'RoomsOnly') { $finding.Financial.Priority | Should -Be 282 }
        if ($Mode -like 'Rooms*') {
            $q.Unsupported.Count | Should -Be 1
            $q.Unsupported[0].Reason | Should -BeExactly 'NoApprovedRule'
            $q.Unsupported[0].OccurrenceKey | Should -BeExactly $finding.OccurrenceKey
        }
    }

    It 'keeps known room equipment out of personal coverage' {
        # A Rooms licence alone could mask a lost resource exit. Pair it with a device without P1.
        foreach ($mode in 'RoomDevice','RoomWithoutP1') {
            $sample=Invoke-FamilyWitness 110 $defs $catalog -Mode $mode
            $sample.Cards.Count | Should -Be 0 -Because $mode
            (Get-LoaReviewQuestions $sample.Run).Counts.Questions | Should -Be 0
        }
    }

    It 'keeps an independent access fact and unresolved entitlement on 174' {
        $case=Invoke-FamilyWitness 174 $defs $catalog
        Assert-FamilyWitnessMoney $case 102.00d 3 'Medium'
        $q=Get-LoaReviewQuestions $case.Run
        $q.Counts.Considered | Should -Be 1
        $q.Questions[0].Rule | Should -BeExactly 'PremiumAccess'
        $q.Questions[0].No | Should -BeExactly 'Reconcile'
        $q.Unsupported[0].Reason | Should -BeExactly 'EntitlementUnverified'
        $q.Unsupported[0].OccurrenceKey | Should -BeExactly $q.Links[0].OccurrenceKey
        (Invoke-FamilyWitness 174 $defs $catalog -Twin).Cards.Count | Should -Be 0
    }

    It 'values only the paid part of unassigned stock' {
        $sku=@{SkuPartNumber='SPE_E3';CapabilityStatus='Enabled';ConsumedUnits=2;PrepaidUnits=@{Enabled=9;Warning=0}}
        $inventory=@{LkpSubscription=@{SPE_E3=@{ListComplete=$true;UnclassifiedSubscriptions=0;PaidLicenses=5;TrialLicenses=4}}}
        $module=Import-Module "$root/modules/SummaryEngine.psm1" -DisableNameChecking -PassThru
        $pool=& $module { param($s,$i) Get-LoaUnassignedPool @($s) $i } $sku $inventory
        $pool.Physical | Should -Be 7
        $pool.Unassigned | Should -Be 3
        $prices=Import-Csv "$root/data/M365SkuPricing.csv"
        $monthly=($prices | Where-Object SkuPartNumber -CEQ 'SPE_E3').MonthlyPriceEUR
        $unit=[decimal]::Parse($monthly,[cultureinfo]::InvariantCulture)
        [decimal]$pool.AnnualWaste | Should -Be (3*12*$unit)
        $inventory.LkpSubscription.SPE_E3.ListComplete=$false
        $partial=& $module { param($s,$i) Get-LoaUnassignedPool @($s) $i } $sku $inventory
        $partial.Physical | Should -Be 7
        $partial.Unassigned | Should -Be 0
        $partial.AnnualWaste | Should -Be 0
        $inventory.LkpSubscription.SPE_E3.ListComplete=$true
        $inventory.LkpSubscription.SPE_E3.PaidLicenses=0
        $inventory.LkpSubscription.SPE_E3.TrialLicenses=9
        $trial=& $module { param($s,$i) Get-LoaUnassignedPool @($s) $i } $sku $inventory
        $trial.Physical | Should -Be 7
        $trial.Unassigned | Should -Be 0
        $trial.AnnualWaste | Should -Be 0
    }
}

Describe 'R9 source position safeguards' {
    It 'binds each repeated tag exception to the owning branch independently of inventory refresh' {
        . "$PSScriptRoot/ConsultantReview/Inventory.ps1"
        $ca=Read-ReviewAst "$root/scenarios/110-ComplianceGaps.ps1"
        $writes=@(Get-ReviewTagWrite $ca)
        $branches=foreach ($site in 3,4,5,6) {
            $node=$writes[$site-1]
            $expected=if ($site -in 3,5) { 'CA_MDO_COMBINED' } else { 'CA_COMPLIANCE' }
            $node.Right.Extent.Text.Trim("'") | Should -BeExactly $expected
            $amount=@($node.Parent.Statements | Where-Object { $_.Left.Extent.Text -ceq '$rec.ComplianceCost' })
            $amount.Count | Should -Be 1
            $amount[0].Right.Extent.Text
        }
        $branches | Should -BeExactly @('$combinedAnnual','$p1Annual','$mdoP1Annual','0')
        $power=Read-ReviewAst "$root/scenarios/175-PowerBIReview.ps1"
        $price=@(Get-ReviewTagWrite $power)[1]
        $price.Right.Extent.Text.Trim("'") | Should -BeExactly PBI_REVIEW
        $price.Parent.Parent.Clauses[0].Item1.Extent.Text | Should -Match '^-not \$ppuAddonPriced'
    }
}
