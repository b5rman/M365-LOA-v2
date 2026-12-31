BeforeAll {
    $driver=Join-Path $PSScriptRoot 'ConsultantReview'
    . "$driver/Compare.ps1"
}

Describe 'R0 exact differences' -Tag Boundary {
    BeforeEach {
        $json='{"Rows":[{"Id":"A","Savings":"1.00","Cost":null},{"Id":"B","Savings":"1.00"}],"Cards":[{"Tag":"X","Occurrence":1},{"Tag":"X","Occurrence":2}],"Total":2,"USERS":[{"AssessmentDetails":"Open"},{"AssessmentDetails":"Open"}]}'
        $a=$json | ConvertFrom-Json -AsHashtable
        $b=$json | ConvertFrom-Json -AsHashtable
        $approval=@{'/USERS/0/AssessmentDetails'=@('Open','Verified')}
    }
    It 'accepts identical evidence' {
        @(Compare-LoaReviewEvidence $a $b).Count | Should -Be 0
    }
    It 'detects wrong account at constant total' {
        $b.Rows[0].Id='C'
        Compare-LoaReviewEvidence $a $b | Should -BeExactly '/Rows/0/Id'
    }
    It 'keeps repeat occurrences distinct' {
        [array]::Reverse($b.Cards)
        @(Compare-LoaReviewEvidence $a $b) -join ',' | Should -BeExactly '/Cards/0/Occurrence,/Cards/1/Occurrence'
    }
    It 'detects a reordered tie' {
        $b.Rows[0].Id='B'
        $b.Rows[1].Id='A'
        @(Compare-LoaReviewEvidence $a $b) -join ',' | Should -BeExactly '/Rows/0/Id,/Rows/1/Id'
    }
    It 'rejects offsetting cents' {
        $b.Rows[0].Savings='1.01'
        $b.Rows[1].Savings='0.99'
        @(Compare-LoaReviewEvidence $a $b) -join ',' | Should -BeExactly '/Rows/0/Savings,/Rows/1/Savings'
    }
    It 'does not equate missing, blank, null, number and numeric text' {
        foreach ($new in '',0,'0') {
            $b.Rows[0].Cost=$new
            Compare-LoaReviewEvidence $a $b | Should -BeExactly '/Rows/0/Cost'
        }
        $b.Rows[0].Remove('Cost')
        Compare-LoaReviewEvidence $a $b | Should -BeExactly '/Rows/0/Cost'
        $b.Total='2'
        @(Compare-LoaReviewEvidence $a $b).Count | Should -Be 2
    }
    It 'permits only the exact old and new text at the approved path' {
        $b.USERS[0].AssessmentDetails='Verified'
        @(Compare-LoaReviewEvidence $a $b $approval).Count | Should -Be 0
        $b.USERS[1].AssessmentDetails='Verified'
        Compare-LoaReviewEvidence $a $b $approval | Should -BeExactly '/USERS/1/AssessmentDetails'
        $b.USERS[1].AssessmentDetails='Open'
        $b.USERS[0].AssessmentDetails='verified'
        Compare-LoaReviewEvidence $a $b $approval | Should -BeExactly '/USERS/0/AssessmentDetails'
        $a.USERS[0].AssessmentDetails='Other'
        $b.USERS[0].AssessmentDetails='Verified'
        Compare-LoaReviewEvidence $a $b $approval | Should -BeExactly '/USERS/0/AssessmentDetails'
    }
    It 'rejects financial exemptions even on CSV strings' {
        $b.Rows[0].Savings='1.01'
        { Compare-LoaReviewEvidence $a $b @{'/Rows/0/Savings'=@('1.00','1.01')} } | Should -Throw '*approval*'
    }
    It 'rejects a no-op presented as an approved wording change' {
        { Compare-LoaReviewEvidence $a $b $approval } | Should -Throw '*unused*'
    }
    It 'compares key spelling, empty arrays and case-sensitive strings' {
        $b.Rows[0].Id='a'
        $b.Cards=@()
        $b['total']=2
        @(Compare-LoaReviewEvidence $a $b) -join ',' | Should -BeExactly '/Cards/0,/Cards/1,/Rows/0/Id,/total'
    }
}

Describe 'R0 future interfaces (stand-ins only)' -Tag Contract {
    BeforeAll {
        . "$driver/Fixtures.ps1"
    }
    BeforeEach {
        $original=New-ReviewStandIn
        $copy=New-ReviewStandIn
    }
    It 'R1 opt-in before decisions cannot change any assessment or amount' {
        @(Compare-LoaReviewEvidence $original $copy).Count | Should -Be 0
        $copy.USERS[0].AssessmentDetails='Changed'
        $copy.Target.Amount=1
        @(Compare-LoaReviewEvidence $original $copy) -join ',' | Should -BeExactly '/Target/Amount,/USERS/0/AssessmentDetails'
    }
    It 'R6 verifies the exact confirmation while keeping the independent caution' {
        $copy.USERS[0].AssessmentDetails='Need confirmed. Calls unknown.'
        $allowed=@{'/USERS/0/AssessmentDetails'=@('Need unknown. Calls unknown.','Need confirmed. Calls unknown.')}
        @(Compare-LoaReviewEvidence $original $copy $allowed).Count | Should -Be 0
        $copy.USERS[0].AssessmentDetails='Need confirmed.'
        Compare-LoaReviewEvidence $original $copy $allowed | Should -BeExactly '/USERS/0/AssessmentDetails'
    }
    It 'R6 never lets a valid confirmation excuse <Key>' -ForEach @(
        @{Key='/USERS/0/Confidence';Fault='Confidence'}
        @{Key='/Plan/0/SavingsEUR';Fault='Package'}
        @{Key='/USERS/1/Compliance';Fault='Cost'}
        @{Key='/Target/Amount';Fault='Target'}
        @{Key='/USERS/1/AssessmentDetails';Fault='Other'}
        @{Key='/Word/0';Fault='Leak'}
    ) {
        $copy.USERS[0].AssessmentSummary='Verified'
        $allowed=@{'/USERS/0/AssessmentSummary'=@('Uncertain','Verified')}
        switch ($Fault) {
            Confidence { $copy.USERS[0].Confidence='High' }
            Package { $copy.Plan[0].SavingsEUR=152.89 }
            Cost { $copy.USERS[1].Compliance=0 }
            Target { $copy.Target.Amount=10 }
            Other { $copy.USERS[1].AssessmentDetails='Verified' }
            Leak { $copy.Word[0]='Private note' }
        }
        Compare-LoaReviewEvidence $original $copy $allowed | Should -BeExactly $Key
    }
}

Describe 'R0 real live and offline controls' -Tag Archive {
    It 'can prepare an isolated product tree from the pinned commit' {
        . "$driver/Fixtures.ps1"
        Initialize-ReviewTree "$TestDrive/reference" -Frozen
        Test-Path "$TestDrive/reference/Invoke-LOAReportRegeneration.ps1" | Should -BeTrue
    }
}

Describe 'R0 frozen reference and candidate through all five renderers' -Tag FullCapture {
    BeforeAll {
        . "$driver/Fixtures.ps1"
        $pin=Get-Content "$driver/Expected.json" -Raw -ErrorAction Stop | ConvertFrom-Json -AsHashtable
        if ($pin.Base -cne $reviewBase) { throw 'Wrong frozen tree' }
        $work=if ($env:LOA_R0_EVIDENCE) {
            (New-Item $env:LOA_R0_EVIDENCE -ItemType Directory -ErrorAction Stop).FullName
        } else { $TestDrive }
        $reference=Invoke-ReviewCapture "$work/reference" -Frozen
        Assert-ReviewReference $reference $pin
        $repeat=Invoke-ReviewCapture "$work/repeat" -Frozen
        $drift=@(Compare-LoaReviewEvidence $reference $repeat)
        if ($drift.Count) { throw "Non-repeatable frozen control $drift" }
        . "$driver/SharePointDisplay.ps1"
        $prediction=Invoke-ReviewCapture "$work/advice" -Frozen -DisplayPrediction
        Assert-ReviewReference $prediction $pin
        foreach ($field in 'RawRows','Cards','Facts','ArchiveFacts') {
            if (@(Compare-LoaReviewEvidence @{Data=$reference[$field]} @{Data=$prediction[$field]}).Count) { throw "Unexpected prediction change in $field" }
        }
        # Register item 48: the prediction prints the new label on one summary row. The reference itself stays as captured.
        . "$PSScriptRoot/B1Parity/SummaryLabel.ps1"
        $labelled=@{Summary=$reference.Summary} | ConvertTo-Json -Depth 90 -WarningAction Stop -Compress | ConvertFrom-Json -AsHashtable -DateKind String -Depth 95
        Set-FrozenSummaryLabel $labelled
        if (@(Compare-LoaReviewEvidence @{Data=$labelled.Summary} @{Data=$prediction.Summary}).Count) { throw 'Unexpected prediction change in Summary' }
        Assert-ReviewR0Advice $reference $prediction
        $approved=Get-Plan2R0Expectation $prediction
        $candidate=Invoke-ReviewCapture "$work/candidate"
        $enabled=Invoke-ReviewCapture "$work/enabled" -OptIn
    }
    It 'rejects a protected change to the display prediction in <_>' -ForEach 'member','total','target','tile' {
        $copy=$prediction | ConvertTo-Json -Depth 90 -WarningAction Stop -Compress | ConvertFrom-Json -AsHashtable -DateKind String -Depth 95
        switch ($_) {
            member { $copy.Plan.ComplianceLane[0].Users[0].SavingsEUR+=0.01d }
            total  { $copy.Live.'RemediationPlan.REMPLAN'.Totals.SavingsEUR+=0.01d }
            target { $copy.Reproduce.'RemediationPlan.REMPLAN'.TargetLicense.Users[0].TargetBaseSku='Changed' }
            tile   { $copy.Live.'OptimizationHeatmap.TILES'[0].users++ }
        }
        { Assert-ReviewR0Advice $reference $copy } | Should -Throw '*Display prediction changed a protected field*'
    }
    It 'passes the unchanged-tree control and repeat before the candidate' {
        $drift.Count | Should -Be 0
    }
    It 'matches the original cards, rows, audit, reproduction and all ordered report data' {
        @(Compare-LoaReviewEvidence $approved $candidate) | Should -BeNullOrEmpty
    }
    It 'retains the unrelated content after the shorter Plan 2 detail shifts later workbook rows' {
        $copy=Get-Plan2R0Expectation $reference
        $copy.Live.LicenseAssessment[7].Cells.C43[0]|Should -BeExactly $reference.Live.LicenseAssessment[7].Cells.C44[0]
        $copy.Live.LicenseAssessment[7].Cells.C43[0]+=' Changed'
        Compare-LoaReviewEvidence (Get-Plan2R0Expectation $repeat) $copy|Should -BeExactly '/Live/LicenseAssessment/7/Cells/C43/0'
    }
    It 'compares the real opt-in and off audit, collector calls and all renderers' {
        @(Compare-LoaReviewEvidence $candidate $enabled) | Should -BeNullOrEmpty
        Assert-ReviewReference $enabled $pin
    }
    It 'matches the ordered R4 ledger in both audit and offline Reproduce' {
        Import-Module "$PSScriptRoot/../modules/ConsultantReview.psm1" -Force -DisableNameChecking
        $m=Get-Content "$work/enabled/synthetic.json" -Raw|ConvertFrom-Json -AsHashtable -DateKind String
        $m.Safety.Version|Should -Be 1
        $m.Safety.Proof.Count|Should -Be 8
        @($m.Safety.Proof|Where-Object {!$_.PlanMatches}).Count|Should -Be 0
        $m.Safety.Proof[0].Compliance|Should -Be 76.92
        $m.Accounts[4].Findings[2].Financial.ComplianceCost|Should -Be 102
        $m.Safety.Proof[1].StableTarget|Should -BeFalse
        $m.Safety.Proof[4].PackageTags|Should -Contain 'NO_ACTIVITY'
        $m.Safety.Proof[4].ComplianceTags|Should -Contain 'CA_COMPLIANCE'
        foreach ($mode in 'Live','Reproduce') {
            $facts=if ($mode -eq 'Live') { $enabled.Facts } else { $enabled.ArchiveFacts }
            $facts.Mode|Should -BeExactly $mode
            $amounts=[ordered]@{}
            foreach ($key in $facts.Keys) { if ($key -cne 'Mode') { $amounts[$key]=$facts[$key] } }
            $original=@{Rows=@($m.Accounts.RowHash);Cards=@(foreach($a in $m.Accounts){ ,@($a.Findings.CardHash) })
                Plan=$enabled[$mode].'RemediationPlan.REMPLAN';Facts=$amounts}
            Get-LoaReviewLedgerHash $original|Should -BeExactly $m.Safety.Digest
            $original.Cards[0][0]='0'*64
            Get-LoaReviewLedgerHash $original|Should -Not -BeExactly $m.Safety.Digest
        }
        foreach ($mode in 'Live','Reproduce') {
            $expected=$null
            foreach ($record in $approved,(Get-Plan2R0Expectation $prediction),$candidate,$enabled) {
                $reports=$record[$mode]
                $reports.'RemediationPlan.REMPLAN'.TargetLicense.Users.Count|Should -Be 8
                $reports.'RemediationPlan.REMPLAN'.Phases.Count|Should -BeGreaterThan 0
                $protected=@{Rows=$record.Rows;Cards=$record.Cards;Plan=$record.Plan;Facts=$record.Facts
                    Inputs=$record.RawRows;Summary=$record.Summary;ReportPlan=$reports.'RemediationPlan.REMPLAN'
                    Display=$reports.'OptimizationHeatmap.USERS';Totals=$reports.'OptimizationHeatmap.TILES'
                    Reproduction=$record.ArchiveFacts}
                $observed=Get-LoaReviewLedgerHash $protected
                if (!$expected) { $expected=$observed }
                $observed|Should -BeExactly $expected
            }
        }
    }
    It 'binds each private occurrence to the independent R0 observer after the final sort' {
        function Get-SlotDigest([string]$Text) {
            [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($Text)))
        }
        $m=Get-Content "$work/enabled/synthetic.json" -Raw|ConvertFrom-Json -AsHashtable
        $m.Accounts.Count|Should -Be 8
        $m.PopulationComplete|Should -BeTrue
        $m.Settings.AssessmentTextMode|Should -BeExactly Reviewed
        $m.Settings.PowerPlatformAuditCoverageConfirmed|Should -BeExactly 'False'
        $m.Settings.OutputProfile|Should -BeExactly Standard
        $m.Settings.Contains('AuditLogConfirmedFamilies')|Should -BeTrue
        $keys=[Collections.Generic.HashSet[string]]::new()
        foreach($account in $m.Accounts){
            $index=$account.Row-1
            $row=$approved.Rows[$index]
            $source=$reference.Cards[$pin.Rows[$index].Position-1]
            $account.SummaryHash|Should -BeExactly (Get-SlotDigest $row.'Assessment Summary')
            $account.Findings.Count|Should -Be $source.Items.Count
            foreach($f in $account.Findings){
                $j=$f.Position-1
                $keys.Add($f.OccurrenceKey)|Should -BeTrue
                $f.AccountKey|Should -BeExactly $account.AccountKey
                $f.Producer|Should -BeExactly $source.Producers[$j]
                $f.Tag|Should -BeExactly $source.Items[$j].Tag
                $f.Confidence|Should -BeExactly $source.Items[$j].Confidence
                $f.Financial.Savings|Should -Be $source.Items[$j].Savings
                $f.Financial.ComplianceCost|Should -Be $source.Items[$j].ComplianceCost
                $f.DetailHash|Should -BeExactly (Get-SlotDigest ($row.'Assessment Details' -split ' \| ')[$j])
            }
        }
        $keys.Count|Should -Be 18
        foreach($file in Get-ChildItem "$work/enabled/product/live" -File){
            if($file.Extension -in '.log','.csv','.html','.txt'){
                Get-Content $file.FullName -Raw | Should -Not -Match $m.RunKey
            }
        }
    }
    It 'keeps held findings visible without issuing unanswerable questions and retains legacy links' {
        Import-Module "$PSScriptRoot/../modules/ConsultantReview.psm1" -Force -DisableNameChecking
        $record=Get-Content "$work/enabled/synthetic.json" -Raw | ConvertFrom-Json -AsHashtable
        $current=Get-LoaReviewQuestions -Run $record
        $current.Counts.Questions | Should -Be 0
        $current.Counts.Accounts | Should -Be 0
        $current.Links.Count | Should -Be 0
        $current.Counts.Unlinked | Should -Be 5
        $current.Unsupported.Reason | Should -Contain 'EntitlementUnverified'
        $current.Unsupported.Reason | Should -Contain 'NumberProtection'
        $held=@($current.Unsupported|Where-Object Reason -eq ReviewDependency)
        ($held.Row|Sort-Object) -join ',' | Should -BeExactly '2,5'
        $record.Remove('QueueVersion')
        $queue=Get-LoaReviewQuestions -Run $record
        ($held.OccurrenceKey|Sort-Object) | Should -Be ($queue.Links.OccurrenceKey|Sort-Object)
        $queue.Questions.Rule -join ',' | Should -BeExactly 'PremiumAccess,Plan2Need'
        $queue.Questions.Row -join ',' | Should -BeExactly '5,2'
        $queue.Counts.Links | Should -Be 2
        $queue.Counts.Accounts | Should -Be 2
        $queue.Counts.Unlinked | Should -Be 5
        $queue.Links.Primary | Should -Not -Contain $true
        $queue.Unsupported.Reason | Should -Contain 'NumberProtection'
        $queue.Unsupported.Reason | Should -Contain 'EntitlementUnverified'
        $queue.Questions[1].Known | Should -Match 'could not be verified'
    }
    It 'retains only the declared live-to-archive differences' {
        Assert-ReviewReference $candidate $pin
    }
    It 'detects an actual report or capture fault in <_>' -ForEach @(
        'Card','RawRow','Row','Phase','Target','Heatmap','Remediation','Excel','Word','Proposal','Format','Internal'
    ) {
        $fresh=Get-Content "$work/reference/evidence.json" -Raw | ConvertFrom-Json -AsHashtable -DateKind String -Depth 90
        $expected=switch ($_) {
            Card { $fresh.Cards[0].Items[0].Confidence='Other'; '/Cards/0/Items/0/Confidence' }
            RawRow { $fresh.RawRows[0].'Assessment Confidence'='Other'; '/RawRows/0/Assessment Confidence' }
            Row { $fresh.Rows[0].'Estimated Annual Savings (EUR)'='0.01'; '/Rows/0/Estimated Annual Savings (EUR)' }
            Phase { $fresh.Plan.Phases[0].Packages[0].SavingsEUR=999; '/Plan/Phases/0/Packages/0/SavingsEUR' }
            Target { $fresh.Plan.TargetLicense.AssessedCount=999; '/Plan/TargetLicense/AssessedCount' }
            Heatmap { $fresh.Live.'OptimizationHeatmap.USERS'[0].AssessmentDetails='Other'; '/Live/OptimizationHeatmap.USERS/0/AssessmentDetails' }
            Remediation { $fresh.Reproduce.'RemediationPlan.REMPLAN'.Totals.SavingsEUR=0.01; '/Reproduce/RemediationPlan.REMPLAN/Totals/SavingsEUR' }
            Excel { $fresh.Reproduce.LicenseAssessment[0].Cells.A1[0]='Other'; '/Reproduce/LicenseAssessment/0/Cells/A1/0' }
            Format { $fresh.Workbooks.'live.LicenseAssessment'[0].Cells.A1[3]='mutated'; '/Workbooks/live.LicenseAssessment/0/Cells/A1/3' }
            Internal { $fresh.Workbooks.'archive/Reproduced.LicenseOptimization'[0].Cells.A1[3]='mutated'; '/Workbooks/archive~1Reproduced.LicenseOptimization/0/Cells/A1/3' }
            Word { $fresh.Live.AssessmentReport['word/document.xml'][0]='Other'; '/Live/AssessmentReport/word~1document.xml/0' }
            Proposal { $fresh.Reproduce.RemediationProposal['word/document.xml'][0]='Other'; '/Reproduce/RemediationProposal/word~1document.xml/0' }
            default { throw "No mutation defined for $_" }
        }
        $expected | Should -Not -BeNullOrEmpty
        Compare-LoaReviewEvidence $reference $fresh | Should -BeExactly $expected
    }
}

Describe 'R1 isolated audit faults' -Tag CaptureFault {
    BeforeAll { . "$driver/Fixtures.ps1" }
    It 'preserves original outputs and privacy close-out on <_>' -ForEach @('Account','Scenario','Capture','Fallback') {
        $fault=$_
        $result=Invoke-ReviewCapture "$TestDrive/$fault" -OptIn -Fault $fault
        $result.Cleanup|Should -BeExactly 'restore,disconnect'
        $result.Word|Should -Be 2
        $result.Notices|Should -Be $(if($fault -eq 'Account'){0}else{1})
        $result.Mode|Should -BeExactly $(if($fault -eq 'Fallback'){'Legacy'}else{'Reviewed'})
        if ($fault -eq 'Account') {
            $result.Rows|Should -Be 7
            $result.Bundles|Should -Be 1
            $result.Captured|Should -Be 7
            $result.Gaps|Should -Be 1
            $result.Failed|Should -Be 1
        } else {
            $result.Rows|Should -Be 8
            $result.Bundles|Should -Be 0
            $result.Unavailable|Should -BeTrue
            $result.Failed|Should -Be 0
        }
        if ($fault -eq 'Scenario') { $result.Errors|Should -BeGreaterThan 0 }
        else { $result.Errors|Should -Be 0 }
    }
}
