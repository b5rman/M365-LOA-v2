BeforeAll {
    $previousPath=$env:NODE_PATH
    $originalProfile=$env:LOA_OUTPUT_PROFILE
    . "$PSScriptRoot/ConsultantReview/Fixtures.ps1"
    . "$PSScriptRoot/ConsultantReview/Compare.ps1"
    . "$PSScriptRoot/ConsultantReview/SharePointDisplay.ps1"
    . "$PSScriptRoot/ConsultantReview/WorkbookFixture.ps1"
    . "$PSScriptRoot/ConsultantReview/Isolated.ps1"
    . "$PSScriptRoot/ConsultantReview/IndividualChecks.ps1"
    . "$PSScriptRoot/ConsultantReview/ReportReader.ps1"
    . "$PSScriptRoot/ConsultantReview/Publication.ps1"
    Import-Module ImportExcel -RequiredVersion 7.8.10 -ErrorAction Stop
    $outcomes=(Get-Content "$PSScriptRoot/ConsultantReview/OutcomeMatrix.json" -Raw|ConvertFrom-Json -AsHashtable).Outcomes
    $evidence=$env:LOA_INDIVIDUAL_MATRIX
    if ($evidence) { $null=New-Item $evidence -ItemType Directory -ErrorAction Stop }

    $node=& node -p "require('path').dirname(require('path').dirname(require('path').dirname(require.resolve('docx'))))"
    if ($LASTEXITCODE -or !(Test-Path "$node/docx/package.json")) {throw 'Expected docx dependency'}
    $env:NODE_PATH=$node
}
AfterAll { $env:NODE_PATH=$previousPath }
Describe 'Individual review evidence' {
    It 'accounts for all primary and supporting occurrences, changing only one independent question' {
        $root=Split-Path $PSScriptRoot
        $controls=Invoke-IsolatedPlanReview $root {
            . "$root/tests/AdvisoryQuality/Population.ps1"
            New-AdvisoryPopulation Held
            New-AdvisoryPopulation Eligible
        } @{}
        $held=@(Get-IndividualDisposition $controls[0].Run $controls[0].Queue)
        $clear=@(Get-IndividualDisposition $controls[1].Run $controls[1].Queue)
        $held.Count|Should -Be 30
        @($held|Where-Object Primary).Count|Should -Be 19
        @($held|Where-Object Reason -CEQ NoApprovedRule).Count|Should -Be 27
        @($held|Where-Object Reason -CEQ NoIndependentQuestion).Count|Should -Be 2
        $held[29].Reason|Should -BeExactly ReviewDependency
        $clear[29].Reason|Should -BeExactly Plan2Need
        @(Compare-LoaReviewEvidence @{Rows=$held} @{Rows=$clear})|Should -BeExactly @('/Rows/29/Disposition','/Rows/29/Reason')
        if($evidence){
            $held|ConvertTo-Json|Set-Content "$evidence/held.json"
            $clear|ConvertTo-Json|Set-Content "$evidence/eligible.json"
        }
    }
    It 'supports a distinct offline pilot alongside the disclosure harness' {
        (Get-Command Invoke-ReviewCapture).Parameters.Keys|Should -Contain Individual
    }
}
Describe 'Individual review in <_>' -ForEach @('Standard','Secure') {
    BeforeAll { $profileName=$_ }
    AfterEach {
        $env:NODE_PATH|Should -BeExactly $node
        $env:LOA_OUTPUT_PROFILE|Should -BeExactly $originalProfile
        $prefix=[IO.Path]::GetFullPath($TestDrive).TrimEnd('\','/')+[IO.Path]::DirectorySeparatorChar
        @(Get-Module -All|Where-Object {$_.Path -and $_.Path.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)})|Should -BeNullOrEmpty
    }
    It 'limits <sample> to authorized decisions and original finances' -ForEach @(
        @{sample='Pair';answers=@{PhoneRoute='No'};measured=$false;cost=0}
        @{sample='PairPlan';answers=@{Plan2Need='No'};measured=$false;cost=0}
        @{sample='PairHeld';answers=@{};measured=$false;cost=0}
        @{sample='Measured';answers=@{PhoneRoute='Yes';Plan2Need='Yes'};measured=$true;cost=0}
        @{sample='Dependent';answers=@{};measured=$false;cost=102}
        @{sample='Access';answers=@{PremiumAccess='Yes'};measured=$false;cost=102}
        @{sample='Complete';answers=@{PremiumAccess='Yes'};measured=$true;cost=102}
        @{sample='Withheld';answers=@{PremiumAccess='Yes'};measured=$false;cost=0}
    ) {
        $id="$profileName-$sample"
        $arms=if ($evidence) {'Frozen';'Repeat';'Advice';'Candidate'}else{'Candidate'}
        foreach($arm in $arms) {
            $work=Join-Path $TestDrive ([guid]::NewGuid().ToString('N').Substring(0,10))
            $tree="$work/product"
            $options=@{Workspace=$work;OptIn=$true;Eligible=$true;Selector=$profileName;NoticeCase='Neither';Individual=$sample}
            if ($sample -in 'PairPlan','PairHeld') { $options.Individual='Pair' }
            if ($sample -eq 'PairHeld') { $options.NoticeCase='Held' }
            if ($arm -ne 'Candidate') { $options.Reference='5de6954eff4d24d4d34593d2b3fbe0d9021920af' }
            if ($arm -eq 'Advice') { $options.DisplayPrediction=$true }
            $v=Invoke-ReviewCapture @options
            $folder=$v.Private
            $book="$folder/ConsultantReview.xlsx"
            $manifest=Get-Content "$folder/manifest.json" -Raw|ConvertFrom-Json -AsHashtable -Depth 80 -DateKind String
            $queue=Invoke-IsolatedPlanReview $tree {param($m) Get-LoaReviewQuestions $m} @{m=$manifest}
            $dispositions=@(Get-IndividualDisposition $manifest $queue)
            if ($arm -eq 'Candidate' -and $sample -in 'Pair','PairPlan','PairHeld','Measured'){
                $pilotText=$v.Rendered.'OptimizationHeatmap.USERS'[7]
                $expectedText=Get-Plan2Change E1
                $pilotText.AssessmentSummary.Contains($(if($measured){$expectedText.Old}else{$expectedText.New}))|Should -BeTrue
                $pilotText.AssessmentDetails.Contains($(if($measured){$expectedText.Before}else{$expectedText.After}))|Should -BeTrue
            }
            if ($sample -eq 'Pair') {
                $protected=@($dispositions|Where-Object {$_.Row -eq 6 -and $_.Tag -ceq 'TEAMS_PHONE'})
                $protected.Count|Should -Be 1
                $protected[0].Reason|Should -BeExactly 'NumberProtection'
            }
            $pilot=$v.PilotRow-1
            $facts=$manifest.Accounts[$pilot].Findings
            if ($evidence) {
                $v.Ledger|ConvertTo-Json -Depth 60|Set-Content "$evidence/$id-$arm-proof.json"
                $record=Get-Content "$work/evidence.json" -Raw|ConvertFrom-Json -AsHashtable -DateKind String -Depth 95
                if ($arm -eq 'Advice') {
                    $projected=$record.Plan2Projection
                    if ($projected) { $projected|ConvertTo-Json|Set-Content "$evidence/$id-prediction.json" }
                }
                $record.Remove('Plan2Projection')
                $record.Remove('Reports');$record.Remove('Private')
                $record.Ledger.Remove('ProofHash')
                foreach($row in $record.Ledger.Proof) { $row.Remove('AccountKey') }
                $record.Trace=@($record.Trace.Point)
                $record.Dispositions=$dispositions
                $record|ConvertTo-Json -Depth 90 -WarningAction Stop -Compress|Set-Content "$evidence/$id-$arm.json"
                if ($arm -eq 'Frozen') { $first=$record }
                elseif ($arm -eq 'Advice') {
                    Assert-ReviewFixtureAdvice $first $record
                    $prediction=$record
                }
                else {
                    $expected=if ($arm -eq 'Candidate' -and $sample -in 'Pair','PairPlan','PairHeld'){
                        Get-Plan2Expectation $prediction $projected
                    }elseif($arm -eq 'Candidate'){$prediction}else{$first}
                    $diff=@(Compare-LoaReviewEvidence $expected $record)
                    $diff|Set-Content "$evidence/$id-$arm.diff"
                    $diff|Should -BeNullOrEmpty
                }
            }
            $v.Profile|Should -BeExactly $profileName
            $manifest.QueueVersion|Should -Be 2
            $manifest.Accounts.Count|Should -Be 8
            $v.Trace.Same|Should -Not -Contain $false
            @($v.Trace.Hash|Sort-Object -Unique).Count|Should -Be 1
            $v.Ledger.Proof[$pilot].StableTarget|Should -Be ($sample -ne 'PairHeld')
            foreach($amount in 'Savings','Compliance'){
                $v.Ledger.Proof[$pilot][$amount]|Should -BeOfType ([double])
            }
            $v.Ledger.Proof[$pilot].Savings|Should -Be 0
            $v.Ledger.Proof[$pilot].Compliance|Should -Be $cost
            $v.Ledger.Proof.PlanMatches|Should -Not -Contain $false
            $totals=$v.Rendered.'RemediationPlan.REMPLAN'.Totals
            $totals.SavingsEUR|Should -Be (476.16)
            $totals.ComplianceCostEUR|Should -Be $(if($sample -eq 'Withheld'){384.60}elseif($cost){588.60}else{486.60})
            if ($sample -eq 'PairHeld') {
                $facts.Tag|Should -Contain 'PBI_SHELFWARE'
                $facts.Tag|Should -Contain 'TEAMS_PHONE'
                $facts.Tag|Should -Contain 'SPO_PLAN_MISMATCH'
                $queue.Counts.Questions|Should -Be 0
                $v.Ledger.Proof[$pilot].PackageTags|Should -Contain 'PBI_SHELFWARE'
                $reasons=@($queue.Unsupported|Where-Object {$_.Row -eq $v.PilotRow -and $_.Reason -ceq 'ReviewDependency'})
                $reasons.Count|Should -Be 2
                Test-Path $book|Should -BeFalse
                continue
            }
            if ($sample -eq 'Dependent') {
                $facts.Tag -join ','|Should -BeExactly 'PBI_PPU_ACCESS_REVIEW,PURVIEW_UNDERUTILIZED'
                $queue.Counts.Questions|Should -Be 0
                $v.Held|Should -Contain $v.PilotRow
                $reasons=@($queue.Unsupported|Where-Object OccurrenceKey -CEQ $facts[0].OccurrenceKey)
                $reasons.Reason|Should -Contain 'ReviewDependency'
                $reasons.Reason|Should -Contain 'EntitlementUnverified'
                Test-Path $book|Should -BeFalse
                continue
            }
            $rules=if (!$answers.ContainsKey('PremiumAccess')) {'PhoneRoute,Plan2Need'}else{'PremiumAccess'}
            ($v.Rules -join ',')|Should -BeExactly $rules
            $queue.Counts.Accounts|Should -Be 1
            $queue.Counts.Links|Should -Be $facts.Count
            $queue.Counts.Questions|Should -Be $facts.Count
            foreach($q in $queue.Questions) { $q.Row|Should -Be $v.PilotRow }
            foreach($f in $facts) { $f.SourceComplete|Should -Be $measured -Because $f.Reason }
            if ($rules -ne 'PremiumAccess') {
                $queue.Links[0].Primary|Should -BeTrue
                $queue.Links[1].Primary|Should -BeFalse
                $queue.Questions[0].Known|Should -Match $(if($measured){'No calls were recorded'}else{'unmeasured or incomplete'})
                $queue.Questions[1].Known|Should -Match $(if($measured){'No SharePoint file activity'}else{'report was not loaded'})
            }
            if ($rules -eq 'PremiumAccess') {
                $facts[0].Financial.ComplianceCost|Should -Be $cost
                $queue.Questions[0].Consequence|Should -Match $(if($cost){'conditional'}else{'withheld'})
                $facts[0].Confidence|Should -BeExactly $(if($measured){'Medium'}else{'Review'})
                ($queue.Unsupported|Where-Object OccurrenceKey -CEQ $facts[0].OccurrenceKey).Reason|Should -BeExactly 'EntitlementUnverified'
            }
            if ($arm -ne 'Candidate') { continue }
            $target=Join-Path $work 'apply'
            $before=@((Get-FileHash "$folder/archive/*").Hash)
            $before.Count|Should -BeGreaterThan 0
            $live=@(Get-ChildItem $v.Reports -Recurse -File|Get-FileHash)
            $live.Count|Should -BeGreaterThan 0
            if ($rules -eq 'PremiumAccess') {
                Edit-WitnessBook $book {param($sheet)
                    Set-WitnessAnswer $sheet 3 No
                    $sheet.Cells['G3'].Value='2026-12-23'
                }
                Invoke-IndividualSubmission $v $tree $target $answers -Preview -Conflict
                Test-Path "$folder/disputes"|Should -BeFalse
            }
            Edit-WitnessBook $book {param($sheet)
                for($i=0;$i -lt $queue.Questions.Count;$i++){
                    $q=$queue.Questions[$i]
                    $sheet.Cells[(3+$i),16].Text|Should -BeExactly $q.QuestionKey
                    if (!$answers[$q.Rule]) {continue}
                    Set-WitnessAnswer $sheet (3+$i) $answers[$q.Rule]
                    $sheet.Cells[(3+$i),7].Value='2026-12-23'
                }
            }
            Invoke-IndividualSubmission $v $tree $target $answers -Preview
            Test-Path "$folder/head.json"|Should -BeFalse
            $started=[datetime]::Today
            Invoke-IndividualSubmission $v $tree $target $answers
            Assert-IndividualPublication $v $target $answers $outcomes $started
            $retained=@(Get-ChildItem $v.Reports -Recurse -File|Get-FileHash)
            $retained.Path|Should -BeExactly $live.Path
            $retained.Hash|Should -BeExactly $live.Hash
            (Get-FileHash "$folder/archive/*").Hash|Should -Be $before
            if ($evidence) {
                $reports=@(Get-ChildItem $target -Recurse -File -Filter 'M365_*')
                $reports|Get-FileHash|ForEach-Object {"$($_.Hash) $([IO.Path]::GetFileName($_.Path))"}|Set-Content "$evidence/$id-published.txt"
            }
        }
    }
}
