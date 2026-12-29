BeforeAll {
    . "$PSScriptRoot/ConsultantReview/Fixtures.ps1"
    . "$PSScriptRoot/ConsultantReview/Compare.ps1"
    . "$PSScriptRoot/ConsultantReview/SharePointDisplay.ps1"
    . "$PSScriptRoot/ConsultantReview/WorkbookFixture.ps1"
    Import-Module ImportExcel -RequiredVersion 7.8.10 -ErrorAction Stop
    . "$PSScriptRoot/ConsultantReview/Isolated.ps1"
    $baseline='de739f3cb7f3c8bdf3fc9c3cce2012cd6b6f96e2'
    $evidence=$env:LOA_AQ_MATRIX
    if ($evidence) {
        $null=New-Item -ItemType Directory -Path $evidence -ErrorAction Stop
    }
}
Describe 'Independent plan comparison at capture' {
    It 'can request a disclosure fixture without editing renderer output' {
        (Get-Command Invoke-ReviewCapture).Parameters.Keys | Should -Contain 'NoticeCase'
    }
}
Describe 'Actual disclosure matrix <_>' -ForEach @('Standard','Secure') {
    BeforeAll { $profileName=$_ }
    AfterEach {
        # A suite shard reuses this process. No disposable product module may reach its next file.
        $prefix=[IO.Path]::GetFullPath($TestDrive).TrimEnd('\','/')+[IO.Path]::DirectorySeparatorChar
        $leaked=@(Get-Module -All | Where-Object { $_.Path -and $_.Path.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase) })
        @($leaked.Name)|Should -BeNullOrEmpty -Because 'later tests must only see their own modules'
    }
    It 'checks <caseName> in the rendered plan and bound safety proof' -ForEach @(
        @{caseName='Neither';trial=$false;sizing=$false}
        @{caseName='Both';trial=$true;sizing=$true}
        @{caseName='Trial';trial=$true;sizing=$false}
        @{caseName='Sizing';trial=$false;sizing=$true}
        @{caseName='Mixed';trial=$true;sizing=$false}
        @{caseName='Unrelated';trial=$false;sizing=$false}
        @{caseName='Held';trial=$false;sizing=$false}
    ) {
        $id="$profileName-$caseName"
        $arms=@('Candidate')
        # These two real historical receipts must also run in normal CI.
        if ($id -in 'Standard-Neither','Secure-Both') { $arms=@('Frozen','Candidate') }
        if ($evidence) { $arms=@('Frozen','Repeat','Advice','Candidate') }
        foreach ($arm in $arms) {
            $work=Join-Path $TestDrive ([guid]::NewGuid().ToString('N').Substring(0,10))
            $options=@{Workspace=$work;OptIn=$true;Eligible=$true;Selector=$profileName;NoticeCase=$caseName}
            if ($arm -ne 'Candidate') { $options.Reference=$baseline }
            if ($caseName -eq 'Neither') { $options.LateRender=$true }
            if ($arm -eq 'Advice') { $options.DisplayPrediction=$true }
            $v=Invoke-ReviewCapture @options
            $plan=$v.Rendered['RemediationPlan.REMPLAN']
            $v.Profile|Should -BeExactly $profileName
            $v.Stamp|Should -BeExactly '20261223_120000'
            $path=if ($profileName -eq 'Secure') {'Start/Secure/Renderer/Capture/Ledger'} else {'Start/Renderer/Capture/Ledger'}
            ($v.Trace.Point -join '/')|Should -BeExactly $path
            $v.Trace.Same|Should -Not -Contain $false
            @($v.Trace.Hash|Sort-Object -Unique).Count|Should -Be 1
            [bool]$v.Public.TrialNotice|Should -Be $trial
            [bool]$v.Public.RightSizingNote|Should -Be $sizing
            $plan.Contains('TrialNotice')|Should -Be $trial
            $plan.TargetLicense.Contains('ReviewNote')|Should -Be $sizing
            if ($trial) {
                $plan.TrialNotice|Should -BeExactly $v.Public.TrialNotice
                $plan.TrialNotice|Should -Match $(if($caseName -eq 'Mixed'){'paid and trial'}else{'list prices'})
            }
            if ($sizing) {
                $plan.TargetLicense.ReviewNote|Should -BeExactly $v.Public.RightSizingNote
                $plan.TargetLicense.ReviewNote|Should -Match 'alternative to license recovery'
            }
            $corrected=$arm -eq 'Candidate' -and ($trial -or $sizing)
            $matchesPlan=$corrected -or !($trial -or $sizing)
            $v.Recheck.Readback.Count|Should -Be 8
            @($plan.TargetLicense.Users|Where-Object {$_.TargetBaseSku -ne $_.CurrentBaseSku}).Count|Should -Be ([int]$sizing)
            $pilot=$v.PilotRow-1
            if ($caseName -ne 'Held') {
                $v.Ledger.Proof[$pilot].StableTarget|Should -BeTrue
                $v.Findings[$pilot] -join ','|Should -BeExactly 'SPO_PLAN_MISMATCH'
                $v.Plan2Projection.OriginalRow|Should -BeExactly '835D7E15E7FDD05BBE10B71A229EAFF55D98334D4E55BF7D0A1A9521FED8EA2F'
            }
            $v.Ledger.Proof.Count|Should -Be 8
            foreach ($set in @($v.Ledger.Proof.PlanMatches)+@($v.Recheck.Readback)) { $set|Should -Be $matchesPlan }
            $v.Recheck.CentFault.Count|Should -Be 8
            $v.Recheck.CentFault|Should -Not -Contain $true
            $expectedQuestions=[int]($matchesPlan -and $caseName -ne 'Held')
            $v.Counts.Questions|Should -Be $expectedQuestions
            $v.Counts.Links|Should -Be $expectedQuestions
            if ($expectedQuestions) {
                $v.Rules|Should -BeExactly 'Plan2Need'
                $v.Held|Should -Not -Contain $v.PilotRow
            }
            $book=Join-Path $v.Private 'ConsultantReview.xlsx'
            (Test-Path $book)|Should -Be ([bool]$expectedQuestions)
            if ($caseName -eq 'Held') {
                $v.Held.Count|Should -BeGreaterThan 0
                $v.Ledger.Proof[$pilot].StableTarget|Should -BeFalse
                $v.Held|Should -Contain $v.PilotRow
                $v.Findings[$pilot]|Should -Contain 'SPO_PLAN_MISMATCH'
            }
            foreach ($key in 'SourceDigest','Digest','ProofHash') { $v.Ledger[$key]|Should -Match '^[A-F0-9]{64}$' }
            if ($arm -eq 'Frozen' -and $profileName -eq 'Standard' -and $caseName -eq 'Neither') {
                $previous=@{Folder=$v.Private;Archive=(Get-Item "$work/product/live").FullName;RunKey=(Split-Path $v.Private -Leaf)}
            }
            if ($arm -eq 'Frozen' -and $profileName -eq 'Secure' -and $caseName -eq 'Both') {
                $oldSecure=$v.Private
                $oldTree="$work/product"
            }
            if($arm -eq 'Candidate'){
                $v.Plan2Projection.RowHash|Should -BeNullOrEmpty
                $v.Rendered.'OptimizationHeatmap.USERS'[7].AssessmentSummary|Should -Match 'SharePoint activity could not be verified for the last 90 days'
            }
            if ($evidence) {
                if ($arm -eq 'Advice') {
                    $projected=$v.Plan2Projection
                    if ($projected) { $projected|ConvertTo-Json|Set-Content "$evidence/$id-prediction.json" }
                }
                $v.Remove('Plan2Projection')
                # Retain exact per-run proof witnesses separately. Random identity keys are checked in the worker.
                $v.Ledger|ConvertTo-Json -Depth 40|Set-Content "$evidence/$id-$arm-proof.json"
                $v.Remove('Reports'); $v.Remove('Private')
                $v.Ledger.Remove('ProofHash')
                foreach ($row in $v.Ledger.Proof) { $row.Remove('AccountKey') }
                $v.Trace=@($v.Trace.Point)
                $v|ConvertTo-Json -Depth 90 -WarningAction Stop -Compress|Set-Content "$evidence/$id-$arm.json"
                if ($arm -eq 'Frozen') { $first=$v }
                elseif ($arm -eq 'Advice') {
                    Assert-ReviewFixtureAdvice $first $v
                    $prediction=$v
                }
                else {
                    # Apply 245 only to a detached copy, with hashes computed on the frozen arm.
                    # The prior independent notice correction still affects only the keys below.
                    $expected=if ($arm -eq 'Candidate') {Get-Plan2Expectation $prediction $projected}else{$first}
                    if ($corrected) {
                        foreach($row in $expected.Ledger.Proof){ $row.PlanMatches=$true }
                        $expected.Recheck.Readback=@($true)*8
                        $expected.Held=@(4)
                        $expected.Rules=@('Plan2Need')
                        foreach ($key in 'Questions','Accounts','Links'){ $expected.Counts[$key]=1 }
                        $expected.Counts.Unsupported--
                        $expected.Counts.UnsupportedFindings--
                    }
                    $diff=@(Compare-LoaReviewEvidence $expected $v)
                    $diff|Set-Content "$evidence/$id-$arm.diff"
                    $diff|Should -BeNullOrEmpty
                }
            }
        }
        if ($caseName -in 'Neither','Both' -or ($profileName -eq 'Secure' -and ($trial -or $sizing))) {
            # Apply an actual answer on the newly generated, unmodified version-two receipt.
            $folder=Split-Path $book
            $target=Join-Path $work 'apply'
            $tree=Join-Path $work 'product'
            @(Get-ChildItem "$folder/archive" -File|Where-Object {!$_.IsReadOnly})|Should -BeNullOrEmpty
            $before=@((Get-FileHash "$folder/archive/*").Hash)
            if ($id -eq 'Secure-Both') {
                Edit-WitnessBook $book {param($sheet) $sheet.Cells['L3'].Value='Disputes assessment or could affect the action or amount'}
                $blocked=Invoke-IsolatedPlanReview $tree {param($path) Invoke-LoaConsultantReview Validate $path} @{path=$folder}
                $blocked.Outcome|Should -BeExactly Reconcile
                $blocked.Confirmed|Should -Be 0
                $blocked.Open|Should -Be 2 # one question plus one held fact
                $blocked.Revision|Should -Be 0
                Test-Path "$folder/disputes"|Should -BeFalse
                Test-Path "$folder/head.json"|Should -BeFalse
            }
            Edit-WitnessBook $book {param($sheet)
                Set-WitnessAnswer $sheet 3 'No'
                $sheet.Cells[3,7].Value='2026-12-23'
            }
            if ($profileName -eq 'Secure') {
                if ($caseName -eq 'Both') {
                    # A different AssessmentText renderer rejects this receipt. The original
                    # package still honours its held proof without regenerating it.
                    $old=Get-Content "$oldSecure/manifest.json" -Raw|ConvertFrom-Json -AsHashtable -Depth 60 -DateKind String
                    $hash=(Get-FileHash "$oldSecure/manifest.json").Hash
                    {
                        Invoke-IsolatedPlanReview $tree {
                            param($receipt)
                            & $review {param($src,$m) Get-ReviewEnvironment $src $m} $root $receipt
                        } @{receipt=$old}
                    }|Should -Throw '*Changed report inputs*'
                    $oldCount=Invoke-IsolatedPlanReview $oldTree {
                        param($receipt)
                        $null=& $review {param($src,$m) Get-ReviewEnvironment $src $m} $root $receipt
                        (Get-LoaReviewQuestions $receipt).Counts.Questions
                    } @{receipt=$old}
                    $old.Safety.Proof.PlanMatches|Should -Not -Contain $true
                    $oldCount|Should -Be 0
                    Test-Path "$oldSecure/ConsultantReview.xlsx"|Should -BeFalse
                    (Get-FileHash "$oldSecure/manifest.json").Hash|Should -BeExactly $hash
                }
                $preview=Invoke-IsolatedPlanReview $tree {param($path) Invoke-LoaConsultantReview Validate $path} @{path=$folder}
                $preview.Outcome|Should -BeExactly Validated
                Test-Path $target|Should -BeFalse
                $published=Invoke-IsolatedPlanReview $tree {
                    param($path,$dest)
                    Invoke-LoaConsultantReview Apply $path -Destination $dest
                } @{path=$folder;dest=$target}
                $published.Outcome|Should -BeExactly Published
                $published.Confirmed|Should -Be 1
                # The business answer cannot fill the missing SharePoint usage report.
                $published.Open|Should -Be 2
                $count=3
            } else {
                $node=& node -p "require('path').dirname(require('path').dirname(require('path').dirname(require.resolve('docx'))))"
                if ($LASTEXITCODE -or !(Test-Path "$node/docx/package.json")) {throw 'Expected docx dependency'}
                $saved=$env:NODE_PATH
                try {
                    $env:NODE_PATH=$node
                    if ($caseName -eq 'Neither') {
                        $filesBefore=@(Get-ChildItem -LiteralPath $previous.Folder -File -Recurse|Get-FileHash)
                        $filesBefore.Count|Should -BeGreaterThan 8
                        {
                            Invoke-IsolatedPlanReview $tree {
                                param($prior,$dest,$stamp)
                                Invoke-LoaReviewApply $prior $dest $stamp {throw 'Unexpected render'} -Preview
                            } @{prior=$previous;dest=$target;stamp=$v.Stamp}
                        }|Should -Throw '*Changed report inputs*'
                        $filesAfter=@(Get-ChildItem -LiteralPath $previous.Folder -File -Recurse|Get-FileHash)
                        $filesAfter.Path|Should -Be $filesBefore.Path
                        $filesAfter.Hash|Should -Be $filesBefore.Hash
                        Test-Path "$($previous.Folder)/disputes"|Should -BeFalse
                        Test-Path $target|Should -BeFalse
                    }
                    foreach ($op in 'Validated','Published','Unchanged') {
                        $extra=@()
                        if ($op -eq 'Validated') { $extra+='-ValidateReviewOnly' }
                        $log=& "$PSHOME/pwsh.exe" -NoProfile -File "$tree/Invoke-LOAReportRegeneration.ps1" -SourceFolder (Get-Item "$tree/live").FullName -RunStamp $v.Stamp -ConsultantReviewFolder $folder -Destination $target @extra 2>&1
                        $LASTEXITCODE|Should -Be 0 -Because ("$op "+($log -join ' '))
                        ($log -join ' ')|Should -Match $op
                        if ($op -eq 'Validated') { Test-Path $target|Should -BeFalse }
                    }
                } finally { $env:NODE_PATH=$saved }
                $count=5
                @(Get-ChildItem $target -Directory).Count|Should -Be 1
                $summaries=@(Get-ChildItem "$folder/work-*/candidate/Supporting/M365_OptimizationSummary_*.txt")
                $summaries.Count|Should -Be 1
                $summaries[0].IsReadOnly|Should -BeFalse
                Get-Content $summaries[0].FullName -Raw|Should -Match 'Annual expenditure'
            }
            $files=@(Get-ChildItem $target -Recurse -File -Filter 'M365_*')
            $files.Count|Should -Be $count
            $html=@($files|Where-Object Name -like '*RemediationPlan*.html')
            $html.Count|Should -Be 1
            $match=[regex]::Matches([IO.File]::ReadAllText($html[0].FullName),'(?m)^[ \t]*const REMPLAN\s*=\s*([^\r\n]+?);[ \t]*\r?$')
            $match.Count|Should -Be 1
            $after=$match[0].Groups[1].Value|ConvertFrom-Json -AsHashtable -DateKind String -Depth 60
            $after.Contains('TrialNotice')|Should -Be $trial
            $after.TargetLicense.Contains('ReviewNote')|Should -Be $sizing
            if ($trial) { $after.TrialNotice|Should -BeExactly $plan.TrialNotice }
            if ($sizing) { $after.TargetLicense.ReviewNote|Should -BeExactly $plan.TargetLicense.ReviewNote }
            @(Compare-LoaReviewEvidence $plan.Totals $after.Totals)|Should -BeNullOrEmpty
            ($files|Where-Object Name -like '*Heatmap*'|Get-Content -Raw)|Should -Match 'SharePoint Plan 2 features are no longer needed'
            @(Get-ChildItem "$folder/archive" -File|Where-Object {!$_.IsReadOnly})|Should -BeNullOrEmpty
            (Get-FileHash "$folder/archive/*").Hash|Should -Be $before
        }
    }
}
