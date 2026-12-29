BeforeAll {
    Import-Module ImportExcel -RequiredVersion 7.8.10
    Import-Module "$PSScriptRoot/../modules/ConsultantReview.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot/../modules/ConsultantReviewWorkbook.psm1" -Force
    . "$PSScriptRoot/ConsultantReview/WorkbookFixture.ps1"
    $matrix=Get-Content "$PSScriptRoot/ConsultantReview/OutcomeMatrix.json" -Raw | ConvertFrom-Json -AsHashtable
    function New-SafetyWitness($Root,[switch]$Premium,[string]$Fault,[string]$First='Yes',[string]$Second='Yes') {
        $run=New-WorkbookWitness $Root -Premium:$Premium
        $m=Get-Content "$($run.Folder)/manifest.json" -Raw|ConvertFrom-Json -AsHashtable
        $rows=@()
        $targets=@()
        foreach($a in $m.Accounts) {
            $id="row$($a.Row)"
            foreach ($f in $a.Findings) { $f.CardHash=Get-FixtureHash $f.OccurrenceKey }
            $rows+=@{'User Principal Name'=$id;'Estimated Annual Savings (EUR)'=0;'Estimated Compliance Cost (EUR)'=0}
            $targets+=@{UPN=$id;CurrentBaseSku='E3';TargetBaseSku='E3';CorrectlySized=$true;Population='Assessed'
                SecondaryBaseSku='';TargetStack=@('E3');RetainedAddOns=@();Slices=@()
                CurrentBaseMonthlyEUR=10;TargetBaseMonthlyEUR=10;DeltaBaseAnnualEUR=0;DependencyHeld=$false;Blocked=$false;Divergence=$false;PriceGuarded=$false;IsD2Consolidation=$false}
        }
        $plan=@{TargetLicense=@{Users=$targets};Phases=@(@{Number=1;Packages=@()});ComplianceLane=@();Unplanned=@();Totals=@{SavingsEUR=0}}
        $m.Failed=0
        $m.PopulationComplete=$true
        $m.Attempted=2
        $m.Skipped=0
        if ($Premium -and $Fault -ne 'withheld') {
            $m.Accounts[1].Findings[0].Financial.ComplianceCost=102
            $rows[1].'Estimated Compliance Cost (EUR)'=102
        }
        switch($Fault) {
            'independent' {
                $other=$m.Accounts[1].Findings[0]|ConvertTo-Json -Depth 10|ConvertFrom-Json -AsHashtable
                $other.AccountKey=$other.Financial.AccountKey=$m.Accounts[0].AccountKey
                $other.OccurrenceKey='a'*32
                $other.Position=$other.DisplayOrdinal=2
                $other.DetailHash=$m.Accounts[0].Findings[1].DetailHash
                $other.Winner=$false
                $m.Accounts[0].Findings[1]=$other
            }
            'paid' {
                $m.Accounts[0].Findings[0].Winner=$false
                $rows[0].'Estimated Annual Savings (EUR)'=60
                $targets[0].TargetBaseSku='E1'
                $targets[0].DeltaBaseAnnualEUR=60
                $targets[0].CorrectlySized=$false
                $other=($m.Accounts[0].Findings[0] | ConvertTo-Json -Depth 10 | ConvertFrom-Json -AsHashtable)
                $other.OccurrenceKey='a'*32
                $other.Winner=$true
                $other.Position=$other.DisplayOrdinal=3
                $other.Tag=$other.Branch='E3_TO_E1'
                $other.Producer='200-E3ToE1.ps1'
                $other.Reason='Unclassified'
                $other.Financial.Savings=60
                $m.Accounts[0].Findings+=@($other)
            }
            'skipped' { $m.Skipped=1;$m.Attempted=3 }
            'otherCost' { $rows[0].'Estimated Compliance Cost (EUR)'=100 }
            'sameTag' { $plan.Phases[0].Packages=@(@{Tags=@('SPO_PLAN_MISMATCH');Users=@(@{UPN='row1'});SavingsEUR=60}) }
            'slice' { $targets[0].Slices=@(@{MonthlyEUR=12}) }
            'secondary' { $targets[0].SecondaryBaseSku='E1' }
            'retained' { $targets[0].RetainedAddOns=@('X') }
            'stack' { $targets[0].TargetStack=@('E1') }
            'incomplete' { $targets[0].Remove('Slices') }
            'billing' { $targets[0].TargetBaseMonthlyEUR=11 }
            'alternative' { $targets[0].TargetBaseSku='E1' }
            'package' { $plan.Phases[0].Packages=@(@{Tags=@('MOVE');Users=@(@{UPN='row1'})}) }
            'missing' { $targets[0].Remove('CurrentBaseSku') }
            'hold' { $targets[0].DependencyHeld=$true }
        }
        if ($Premium -and $Fault -ne 'withheld') {
            $plan.ComplianceLane=@(@{Tags=@('PBI_PPU_ACCESS_REVIEW');Users=@(@{UPN='row2'});ComplianceCostEUR=102})
        }
        $snapshot=@{Plan=$plan;Facts=@{Accounts=2;Spend=150;Potential=0;Pool=0;Compliance=0}}
        $name="M365_RemediationPlan_$($m.Stamp).html"
        if ($Fault -eq 'noLane') { $plan.ComplianceLane=@() }
        if ($Fault -eq 'ghostLane') {
            $m.Accounts[1].Findings[0].Financial.ComplianceCost=0
            $rows[1].'Estimated Compliance Cost (EUR)'=0
        }
        $published=ConvertTo-Json $plan -Depth 20 -Compress|ConvertFrom-Json -AsHashtable
        if ($Fault -eq 'disclosures') {
            $snapshot.Public=@{TrialNotice='Trial value.';RightSizingNote='Alternative only.'}
            $published.TrialNotice=$snapshot.Public.TrialNotice
            $published.TargetLicense.ReviewNote=$snapshot.Public.RightSizingNote
        }
        if ($Fault -eq 'renderer') {
            $published.Phases[0].Packages=@(@{Tags=@('MOVE');Users=@(@{UPN='row1'})})
        }
        $wire=ConvertTo-Json $published -Depth 20 -Compress
        Set-Content "$($run.Archive)/$name" "const REMPLAN = $wire;"
        Copy-Item "$($run.Archive)/$name" "$($run.Folder)/archive/$name" -Force
        $m.Files[$name]=(Get-FileHash "$($run.Archive)/$name").Hash
        $m.Safety=& (Get-Module ConsultantReview) {param($s,$a,$r,$p) New-ReviewSafetyLedger $s $a $r $p} $snapshot $m.Accounts $rows $published
        switch($Fault) {
            'changedCard' {$m.Accounts[0].Findings[0].CardHash='0'*64}
            'proofChange' {$m.Safety.Proof[0].Savings=0.01}
            'schema' {$m.Safety.Version='01'}
            'card' {$m.Accounts[0].Findings[0].Remove('CardHash')}
            'digest' {$m.Safety.Digest='0'*64}
            'tagProof' {$m.Safety.Proof[0].Remove('PackageTags')}
        }
        $json=ConvertTo-Json $m -Depth 30
        [IO.File]::WriteAllText("$($run.Folder)/manifest.json",$json)
        [IO.File]::WriteAllText("$($run.Folder)/manifest.sha256",(Get-FixtureHash $json))
        $path=Export-LoaReviewWorkbook $run 0
        Edit-WitnessBook $path {
            param($q)
            if ($First) { Set-WitnessAnswer $q 3 $First }
            if ($Second) { Set-WitnessAnswer $q 4 $Second }
        }
        @{Run=$run;Batch=(Read-LoaReviewDecisions $path $run 0);Path=$path}
    }
}
Describe 'Archived layout required for individual review' {
    It 'preserves unversioned questions but rejects an edit without a display layout' {
        . "$PSScriptRoot/ConsultantReview/DisplayFixture.ps1"
        $case=New-DisplayFixture $TestDrive
        $m=$case.Run
        $m.Contains('QueueVersion') | Should -BeFalse
        $original=Get-LoaReviewQuestions $m
        $original.Questions.Count | Should -Be 2
        $m.Accounts[0].DisplayIssue='NoLayout'
        $projected=Get-LoaReviewQuestions $m
        ($projected | ConvertTo-Json -Depth 20) | Should -BeExactly ($original | ConvertTo-Json -Depth 20)
        $resolution=New-DisplayResolution $case @{Plan2Need='Yes'}
        { Show-DisplayFixture $case $resolution } | Should -Throw '*Archived display layout unavailable*'
        Test-Path "$($case.Binding.Folder)/disputes" | Should -BeFalse
    }
    It 'withholds only unrenderable questions for <Issue>' -ForEach @(
        @{Issue='NoLayout';Premium=$false}
        @{Issue='UnalignedSummary';Premium=$true}
        @{Issue='UnsupportedLayout';Premium=$false}
    ) {
        $w=New-SafetyWitness $TestDrive -Premium:$Premium
        $file="$($w.Run.Folder)/manifest.json"
        $m=Get-Content $file -Raw|ConvertFrom-Json -AsHashtable
        $m.QueueVersion=2
        (Get-LoaReviewQuestions $m).Questions.Count | Should -Be 2
        $m.Accounts[0].DisplayIssue=$Issue
        $q=Get-LoaReviewQuestions $m
        $q.Questions.Count | Should -Be 1
        $q.Questions[0].Row | Should -Be 2
        $q.Links.Count | Should -Be 1
        $q.HeldRows | Should -Be 1
        @($q.Unsupported | Where-Object Reason -CEQ DisplayUnavailable).Count | Should -Be 2
        $q.Counts.Gaps | Should -Be 0
        $json=ConvertTo-Json $m -Depth 30
        [IO.File]::WriteAllText($file,$json)
        [IO.File]::WriteAllText("$($w.Run.Folder)/manifest.sha256",(Get-FixtureHash $json))
        $bytes=Export-LoaReviewWorkbook $w.Run 0 -AsBytes -WarningVariable notices -WarningAction SilentlyContinue
        @($notices).Count | Should -Be 1
        "$notices" | Should -BeExactly 'Some review questions were withheld because the original assessment layout was unavailable. The affected findings remain open.'
        [IO.File]::WriteAllBytes($w.Path,$bytes)
        (Read-LoaReviewDecisions $w.Path $w.Run 0).Decisions.Count | Should -Be 1
        $m.Accounts[1].DisplayIssue='NoLayout'
        $q=Get-LoaReviewQuestions $m
        $q.Questions.Count | Should -Be 0
        $q.HeldRows.Count | Should -Be 2
        $q.Counts.UnsupportedFindings | Should -Be 3
        $json=ConvertTo-Json $m -Depth 30
        [IO.File]::WriteAllText($file,$json)
        [IO.File]::WriteAllText("$($w.Run.Folder)/manifest.sha256",(Get-FixtureHash $json))
        Export-LoaReviewWorkbook $w.Run 0 -AsBytes -WarningVariable notices -WarningAction SilentlyContinue | Should -BeNullOrEmpty
        @($notices).Count | Should -Be 1
    }
}
Describe 'Reconciled population' {
    It 'rechecks the proof at issue and resolution' {
        $w=New-SafetyWitness $TestDrive -Fault skipped
        $p="$($w.Run.Folder)/manifest.json"
        $m=Get-Content $p -Raw|ConvertFrom-Json -AsHashtable
        $m.QueueVersion=2
        $m.Exclusions=@{Directory=2;Deleted=1;ReportOnly=0}
        (Get-LoaReviewQuestions $m).Questions.Count|Should -Be 2
        $json=ConvertTo-Json $m -Depth 30
        [IO.File]::WriteAllText($p,$json)
        [IO.File]::WriteAllText("$($w.Run.Folder)/manifest.sha256",(Get-FixtureHash $json))
        [IO.File]::WriteAllBytes($w.Path,(Export-LoaReviewWorkbook $w.Run 0 -AsBytes))
        Edit-WitnessBook $w.Path {param($sheet) Set-WitnessAnswer $sheet 3 Yes}
        $b=Read-LoaReviewDecisions $w.Path $w.Run 0
        $result=Resolve-LoaReviewDecisions $w.Run $b
        $result.Outcome|Should -BeExactly 'Wording only'
        $result.Changes.Count|Should -Be 1
    }
    It 'holds an unverified population for <_>' -ForEach 'missing','negative','extra','string','directory','attempted','failed','partial','missingZero','missingSkipped','zeroSkipped','badComplete','lostCounts','falseZero' {
        $w=New-SafetyWitness $TestDrive -Fault skipped
        $m=Get-Content "$($w.Run.Folder)/manifest.json" -Raw|ConvertFrom-Json -AsHashtable
        $m.QueueVersion=2
        $m.Exclusions=@{Directory=2;Deleted=0;ReportOnly=1}
        switch($_){
            missing { $m.Remove('Exclusions') }
            negative { $m.Exclusions.Deleted=-1;$m.Exclusions.ReportOnly=2 }
            extra { $m.Exclusions.ReportOnly=2 }
            string { $m.Exclusions.ReportOnly='1' }
            directory { $m.Exclusions.Directory=1 }
            attempted { $m.Attempted++ }
            failed { $m.Failed=1;$m.Attempted++ }
            partial { $m.PopulationComplete=$false }
            missingZero { $m.Exclusions.Remove('Deleted') }
            missingSkipped { $m.Remove('Skipped') }
            zeroSkipped { $m.Skipped=0 }
            badComplete { $m.PopulationComplete='False' }
            lostCounts { $m.Remove('Exclusions');$m.Remove('Skipped') }
            falseZero { $m.Remove('Exclusions');$m.Skipped=0 }
        }
        $queue=Get-LoaReviewQuestions $m
        $queue.Questions.Count|Should -Be 0
        $queue.HeldRows.Count|Should -Be 2
        $queue.Gaps.Source|Should -Contain AccountAnalysis
    }
    It 'retains a paid dependency when all skips are accounted for' {
        $w=New-SafetyWitness $TestDrive -Fault paid
        $m=Get-Content "$($w.Run.Folder)/manifest.json" -Raw|ConvertFrom-Json -AsHashtable
        $m.QueueVersion=2
        $m.Exclusions=@{Directory=2;Deleted=0;ReportOnly=1}
        $m.Skipped=1
        $m.Attempted=3
        $queue=Get-LoaReviewQuestions $m
        $queue.Questions.Rule|Should -BeExactly PhoneRoute
        $queue.HeldRows.Count|Should -Be 1
    }
}
Describe 'R4 batch' {
    It 'blocks a safe phone answer together with a supporting zero finding contradicting a paid move' {
        $w=New-SafetyWitness $TestDrive -Fault paid
        $r=Resolve-LoaReviewDecisions -Run $w.Run -Decisions $w.Batch -Preview
        $r.Outcome|Should -BeExactly Reconcile
        $r.Changes.Count|Should -Be 0
        $r.Conflicts[0].Original.Savings|Should -Be 60
        $r.Conflicts[0].Answer|Should -BeExactly Yes
        Test-Path "$($w.Run.Folder)/disputes"|Should -BeFalse
    }
}
Describe 'Decision authority' {
    It 'rejects one cent of replay drift after validating the archive with both notices' {
        $w=New-SafetyWitness $TestDrive -Fault disclosures
        (Resolve-LoaReviewDecisions $w.Run $w.Batch -Preview).Outcome|Should -BeExactly 'Wording only'
        # Isolate the replay check after all file hashes passed. Never edit or re-sign the receipt.
        $file=Get-ChildItem "$($w.Run.Folder)/archive/M365_RemediationPlan_*.html"
        $replayPlan=& (Get-Module ConsultantReview) {param($inputFile) Read-ReviewPlan $inputFile} $file.FullName
        $replayPlan.TrialNotice|Should -BeExactly 'Trial value.'
        $replayPlan.TargetLicense.ReviewNote|Should -BeExactly 'Alternative only.'
        Mock Read-ReviewPlan -ModuleName ConsultantReview { $replayPlan }
        (Resolve-LoaReviewDecisions $w.Run $w.Batch -Preview).Outcome|Should -BeExactly 'Wording only'
        $replayPlan.Totals.SavingsEUR=0.01d
        (Resolve-LoaReviewDecisions $w.Run $w.Batch -Preview).Outcome|Should -BeExactly Invalid
        Should -Invoke Read-ReviewPlan -ModuleName ConsultantReview -Times 2 -Exactly
        Test-Path "$($w.Run.Folder)/disputes"|Should -BeFalse
    }
    It 'applies only the approved <_> words to every linked occurrence' -ForEach 'Yes','No' {
        $w=New-SafetyWitness $TestDrive -First $_ -Second $_
        $result=Resolve-LoaReviewDecisions $w.Run $w.Batch -Preview
        $result.Outcome|Should -BeExactly 'Wording only'
        $result.Changes.Count|Should -Be 3
        $result.Changes[0].Text|Should -BeExactly $matrix.Outcomes.PhoneRoute[$_]
        $result.Changes[1].Text|Should -BeExactly $matrix.Outcomes.Plan2Need[$_]
        $result.Changes[2].OccurrenceKey|Should -Not -Be $result.Changes[1].OccurrenceKey
        $result.Changes|ConvertTo-Json|Should -Not -Match 'Record 101|Verified service'
    }
    It 'retains the <charge> Premium qualification with <expectedCost> compliance and zero savings' -ForEach @(
        @{charge='charged';expectedCost=102}
        @{charge='withheld';expectedCost=0}
    ) {
        # Confirming continued need cannot change an existing matching charge.
        # A conflicting lane or a negative answer is tested separately below.
        $w=New-SafetyWitness $TestDrive -Premium -Fault $charge -Second ''
        $r=Resolve-LoaReviewDecisions $w.Run $w.Batch -Preview
        $r.Outcome|Should -BeExactly 'Wording only'
        $record=Get-Content "$($w.Run.Folder)/manifest.json" -Raw|ConvertFrom-Json
        $record.Accounts[1].Findings[0].Financial.ComplianceCost|Should -Be $expectedCost
        $r.LedgerHash|Should -BeExactly $record.Safety.Digest
        $r.Changes[0].AccountKey|Should -BeExactly $record.Accounts[1].AccountKey
        $r.Changes[0].Keys|Should -Not -Contain 'ComplianceCost'
        $r.Changes.Count|Should -Be 1
        $r.Changes[0].Text|Should -BeExactly $matrix.Outcomes.PremiumAccess.Yes
        $r.Changes[0].Qualification|Should -Match 'does not prove licence coverage'
    }
    It 'requires reconciliation for Premium No and remembers the unresolved dispute' {
        $w=New-SafetyWitness $TestDrive -Premium -First No
        $r=Resolve-LoaReviewDecisions $w.Run $w.Batch
        $r.Outcome|Should -BeExactly Reconcile
        $r.Conflicts[0].Original.Compliance|Should -Be 102
        $r.ParentRevision|Should -BeOfType ([int])
        $r.ParentRevision|Should -Be 0
        @(Get-ChildItem "$($w.Run.Folder)/disputes" -File).Count|Should -Be 1
        Edit-WitnessBook $w.Path { param($q) Set-WitnessAnswer $q 3 Yes }
        $next=Read-LoaReviewDecisions $w.Path $w.Run 0
        $still=Resolve-LoaReviewDecisions $w.Run $next -Preview
        $still.Outcome|Should -BeExactly Reconcile
        $still.OutstandingDispute|Should -BeTrue
    }
    It 'holds <_> even when the displayed saving is zero' -ForEach 'alternative','hold','missing','package' {
        $w=New-SafetyWitness $TestDrive -Fault $_
        (Resolve-LoaReviewDecisions $w.Run $w.Batch -Preview).Outcome|Should -BeExactly Reconcile
    }
    It 'keeps Pending unchanged' {
        $w=New-SafetyWitness $TestDrive -First '' -Second ''
        (Resolve-LoaReviewDecisions $w.Run $w.Batch -Preview).Outcome|Should -BeExactly Unchanged
    }
    It 'rejects a submitted <_>' -ForEach 'stale','cross-run','duplicate','partial','proof','version','link','reassigned','effect','missing','hash','edited','extra','drift' {
        $w=New-SafetyWitness $TestDrive
        $b=$w.Batch
        switch($_) {
            stale {$b.ParentRevision=1}
            'cross-run' {$b.RunKey='0'*32}
            duplicate {$b.Decisions[1]=$b.Decisions[0]}
            partial {$b.Decisions=@($b.Decisions[0])}
            proof {$b.Decisions[0].Reference=''}
            version {$b.Decisions[0].Version=2}
            link {$b.Decisions[1].OccurrenceKeys=@()}
            reassigned {
                $one,$two=$b.Decisions
                ($one.OccurrenceKeys -join ',')|Should -Not -BeExactly ($two.OccurrenceKeys -join ',')
                $one.OccurrenceKeys,$two.OccurrenceKeys=$two.OccurrenceKeys,$one.OccurrenceKeys
            }
            effect {$b.Decisions[0].Effect='Open'}
            missing {$b.Decisions[0].Remove('Status')}
            hash {$b.ManifestHash='A'*64}
            extra {$b.Decisions+=@($b.Decisions[0])}
            drift {Add-Content "$($w.Run.Folder)/manifest.json" ' '}
            edited {Edit-WitnessBook $w.Path {param($q) Set-WitnessAnswer $q 3 No}}
        }
        (Resolve-LoaReviewDecisions $w.Run $b -Preview).Outcome|Should -BeExactly Invalid
    }
}
Describe 'Protected ledger' {
    It 'detects <_> without netting or rounding' -ForEach 'plus','minus','swap','confidence','blank','precision','phase','rank','pool','owner','effort','target','format','claim','order','currency','sign' {
        $ledger=[ordered]@{Rows=@(@{Amount=1.00;Confidence='Review';Claim='P1'},@{Amount=2.00});Cards=@('A','B')
            Facts=@{Pool=3;Missing=$null;Currency='EUR';Exact=[decimal]'1.012345';Display='1'}
            Plan=@{Phases=@(1,2);Rank=1;Owner='Ops';Effort=1;Target='E3'}}
        $expected=Get-LoaReviewLedgerHash $ledger
        switch($_) {
            plus {$ledger.Rows[0].Amount+=0.01}
            minus {$ledger.Rows[0].Amount-=0.01}
            swap {$ledger.Rows[0].Amount=2.00;$ledger.Rows[1].Amount=1.00}
            confidence {$ledger.Rows[0].Confidence='High'}
            blank {$ledger.Facts.Missing=0}
            precision {$ledger.Facts.Exact=[decimal]'1.012346'}
            phase {$ledger.Plan.Phases=@(2,1)}
            rank {$ledger.Plan.Rank=2}
            pool {$ledger.Facts.Pool=4}
            owner {$ledger.Plan.Owner='Other'}
            effort {$ledger.Plan.Effort=2}
            target {$ledger.Plan.Target='E1'}
            format {$ledger.Facts.Display='2'}
            claim {$ledger.Rows[0].Claim=''}
            order {$ledger.Cards=@('B','A')}
            currency {$ledger.Facts.Currency='USD'}
            sign {$ledger.Rows[0].Amount=-1.00}
        }
        Get-LoaReviewLedgerHash $ledger|Should -Not -BeExactly $expected
    }
    It 'requires every family and its named regression suites' {
        $matrix.Version|Should -Be 1
        foreach($family in 'Guest','Compliance','Premium','Routes','Gates','Inventory') {
            $matrix.Controls[$family].Count|Should -BeGreaterThan 1
            foreach($suite in $matrix.Controls[$family]) { "$PSScriptRoot/$suite.Tests.ps1"|Should -Exist }
        }
    }
}
Describe 'R4 independent proof' {
    It 'matches equivalent ledgers in independent field order and rejects missing sections' {
        $one=[ordered]@{Rows=@([ordered]@{B=1;A='A'});Cards=@();Facts=@{C=2};Plan=@{}}
        $two=[ordered]@{Plan=@{};Cards=@();Facts=@{C=2};Rows=@([ordered]@{A='A';B=1})}
        Get-LoaReviewLedgerHash $one|Should -BeExactly (Get-LoaReviewLedgerHash $two)
        $two.Remove('Plan')
        {Get-LoaReviewLedgerHash $two}|Should -Throw
    }
    It 'blocks hidden dependency <_>' -ForEach 'sameTag','slice','secondary','retained','stack','incomplete','billing','skipped','otherCost' {
        $w=New-SafetyWitness $TestDrive -Fault $_
        (Resolve-LoaReviewDecisions $w.Run $w.Batch -Preview).Outcome|Should -BeExactly Reconcile
    }
    It 'rejects incomplete or unknown proof <_>' -ForEach 'schema','card','digest','tagProof','proofChange','changedCard' {
        $w=New-SafetyWitness $TestDrive -Fault $_
        (Resolve-LoaReviewDecisions $w.Run $w.Batch -Preview).Outcome|Should -BeExactly Invalid
    }
    It 'keeps separate phone and SharePoint facts independent on a stable account' {
        $w=New-SafetyWitness $TestDrive -Fault independent
        Edit-WitnessBook $w.Path {param($q) Set-WitnessAnswer $q 5 No}
        $b=Read-LoaReviewDecisions $w.Path $w.Run 0
        $r=Resolve-LoaReviewDecisions $w.Run $b -Preview
        $r.Outcome|Should -BeExactly 'Wording only'
        $r.Changes.Count|Should -Be 3
        $r.Changes[0].AccountKey|Should -Be $r.Changes[2].AccountKey
        $r.Changes[2].Text|Should -BeExactly $matrix.Outcomes.Plan2Need.No
    }
    It 'holds a snapshot and report conflict <_>' -ForEach 'noLane','ghostLane','renderer' {
        $w=New-SafetyWitness $TestDrive -Premium -Fault $_
        (Resolve-LoaReviewDecisions $w.Run $w.Batch -Preview).Outcome|Should -BeExactly Reconcile
    }
    It 'holds explicit disputes at Pending without publishing accepted state' {
        $w=New-SafetyWitness $TestDrive -First ''
        Edit-WitnessBook $w.Path {param($q) $q.Cells['L3'].Value='Disputes assessment or could affect the action or amount'}
        $b=Read-LoaReviewDecisions $w.Path $w.Run 0
        $result=Resolve-LoaReviewDecisions $w.Run $b -Preview
        $result.Outcome|Should -BeExactly Reconcile
        $result.Changes.Count|Should -Be 0
        Test-Path "$($w.Run.Folder)/disputes"|Should -BeFalse
    }
}

Describe 'Recoverable restrictions and versioned question selection' -Tag QueueSafety {
    It 'rejects a restricted legacy batch without locking out the independent corrected answer' {
        $w=New-SafetyWitness $TestDrive -Fault paid
        $result=Resolve-LoaReviewDecisions $w.Run $w.Batch
        $result.Outcome|Should -BeExactly Reconcile
        $result.Changes.Count|Should -Be 0
        $result.Conflicts[0].Original.Savings|Should -Be 60
        Test-Path "$($w.Run.Folder)/disputes"|Should -BeFalse
        Edit-WitnessBook $w.Path {param($q)
            foreach($col in 5,7,9,10,11,12){$q.Cells[4,$col].Value=''}
            $q.Cells[4,6].Value='Pending'
        }
        $retry=Read-LoaReviewDecisions $w.Path $w.Run 0
        $r=Resolve-LoaReviewDecisions $w.Run $retry
        $r.Outcome|Should -BeExactly 'Wording only'
        $r.Changes.Count|Should -Be 1
        $r.Changes[0].QuestionKey|Should -BeExactly $w.Batch.Decisions[0].QuestionKey
        Test-Path "$($w.Run.Folder)/disputes"|Should -BeFalse
    }
    It 'persists only the explicit <_> in a mixed blocked batch' -ForEach @('Changed circumstances','Disputes assessment or could affect the action or amount') {
        $kind=$_
        $w=New-SafetyWitness $TestDrive -Fault paid -First ''
        Edit-WitnessBook $w.Path {param($q) $q.Cells['L3'].Value=$kind}
        $b=Read-LoaReviewDecisions $w.Path $w.Run 0
        $p=Resolve-LoaReviewDecisions $w.Run $b -Preview
        $p.Conflicts.Count|Should -Be 2
        Test-Path "$($w.Run.Folder)/disputes"|Should -BeFalse
        $r=Resolve-LoaReviewDecisions $w.Run $b
        $r.Changes.Count|Should -Be 0
        $r.Conflicts.Count|Should -Be 2
        $saved=Get-Content "$($w.Run.Folder)/disputes/*.json" -Raw|ConvertFrom-Json
        $saved.Conflicts.Count|Should -Be 1
        $saved.Conflicts[0].QuestionKey|Should -BeExactly $b.Decisions[0].QuestionKey
        $saved.Conflicts[0].Disposition|Should -BeExactly $kind
    }
    It 'avoids questions subject to <_> and accounts for every suppressed occurrence' -ForEach 'paid','billing','package','skipped','renderer','sameTag','slice','hold' {
        $fault=$_
        $w=New-SafetyWitness $TestDrive -Fault $fault
        $m=Get-Content "$($w.Run.Folder)/manifest.json" -Raw|ConvertFrom-Json -AsHashtable
        $legacy=Get-LoaReviewQuestions $m
        $legacy.Questions.Count|Should -Be 2
        $m.QueueVersion=2
        $new=Get-LoaReviewQuestions $m
        $keep=if($fault -in 'skipped','renderer'){0}else{1}
        $new.Questions.Count|Should -Be $keep
        $new.Counts.Accounts|Should -Be $keep
        $new.Counts.Links|Should -Be $keep
        $new.Counts.AdditionalLinks|Should -Be 0
        $held=@($new.Unsupported|Where-Object Reason -eq 'ReviewDependency')
        $held.Count|Should -Be (3-$keep)
        if($keep){
            $new.Questions[0].Rule|Should -BeExactly PhoneRoute
            $new.Questions[0].QuestionKey|Should -BeExactly $legacy.Questions[0].QuestionKey
            $new.Links[0].OccurrenceKey|Should -BeExactly $legacy.Links[0].OccurrenceKey
        }
    }
    It 'retains the charged Premium question, including its material negative answer' {
        $w=New-SafetyWitness $TestDrive -Premium
        $m=Get-Content "$($w.Run.Folder)/manifest.json" -Raw|ConvertFrom-Json -AsHashtable
        $m.QueueVersion=2
        $q=Get-LoaReviewQuestions $m
        $q.Questions.Rule -join ','|Should -BeExactly 'PremiumAccess,Plan2Need'
        $q.Questions[0].No|Should -BeExactly Reconcile
        $q.Counts.Links|Should -Be 3
        $q.Counts.AdditionalLinks|Should -Be 1
    }
    It 'keeps the approved phone and collaboration pair on the same account' {
        $w=New-SafetyWitness $TestDrive -Fault independent
        $m=Get-Content "$($w.Run.Folder)/manifest.json" -Raw|ConvertFrom-Json -AsHashtable
        $m.QueueVersion=2
        $q=Get-LoaReviewQuestions $m
        $q.Questions.Rule -join ','|Should -BeExactly 'PhoneRoute,PhoneRoute,Plan2Need'
        $q.Counts.Accounts|Should -Be 2
        # Issue a versioned workbook and drive all three answers through the real reader.
        $json=ConvertTo-Json $m -Depth 30
        [IO.File]::WriteAllText("$($w.Run.Folder)/manifest.json",$json)
        [IO.File]::WriteAllText("$($w.Run.Folder)/manifest.sha256",(Get-FixtureHash $json))
        [IO.File]::WriteAllBytes($w.Path,(Export-LoaReviewWorkbook $w.Run 0 -AsBytes))
        Edit-WitnessBook $w.Path {param($sheet)
            foreach($row in 3..5){Set-WitnessAnswer $sheet $row Yes}
        }
        $b=Read-LoaReviewDecisions $w.Path $w.Run 0
        $result=Resolve-LoaReviewDecisions $w.Run $b
        $result.Outcome|Should -BeExactly 'Wording only'
        $result.Changes.Count|Should -Be 3
        $result.Changes[0].AccountKey|Should -BeExactly $result.Changes[2].AccountKey
        Test-Path "$($w.Run.Folder)/disputes"|Should -BeFalse
    }
    It 'refuses a malformed new queue rather than issuing legacy questions for <_>' -ForEach 'version','type','missing','proof','position' {
        $w=New-SafetyWitness $TestDrive
        $m=Get-Content "$($w.Run.Folder)/manifest.json" -Raw|ConvertFrom-Json -AsHashtable
        $m.QueueVersion=2
        switch($_){
            version {$m.QueueVersion=3}
            type {$m.QueueVersion='2'}
            missing {$m.Remove('Safety')}
            proof {$m.Safety.Proof[0].Savings=1}
            position {$m.Accounts[0].Row=3}
        }
        {Get-LoaReviewQuestions $m}|Should -Throw
    }
}

Describe 'Unresolved report counts on a screened queue' -Tag QueueSafety {
    It 'counts a held fact once across two occurrences and retains its action scope' {
        $w=New-SafetyWitness $TestDrive -Fault paid -First '' -Second ''
        $m=Get-Content "$($w.Run.Folder)/manifest.json" -Raw|ConvertFrom-Json -AsHashtable
        $m.QueueVersion=2
        $r=@{Outcome='Unchanged';Changes=@();Conflicts=@();LedgerHash=$m.Safety.Digest}
        & (Get-Module ConsultantReview) {param($a,$b) Register-ReviewDisplay $a $b} $m $r
        $rows=@(@{'User Principal Name'='Seat1'},@{'User Principal Name'='Seat2'})
        $package=@{Tags=@('E3_TO_E1');Users=@(@{UPN='Seat1'})}
        $plan=@{AssessmentTextMode='Reviewed';Phases=@(@{Packages=@($package)});ComplianceLane=@()}
        $display=New-LoaReviewedDisplay $m $r $rows $plan
        $display.Counts.Assessment.Open|Should -Be 2
        $display.Counts.Actions.Open|Should -Be 1
        $display.Counts.Assessment.Confirmed|Should -Be 0
    }
}
