BeforeAll {
    $previousPath=$env:NODE_PATH
    $previousProfile=$env:LOA_OUTPUT_PROFILE
    foreach($part in 'Fixtures','Compare','Isolated','WorkbookFixture','ReportReader') {
        . "$PSScriptRoot/ConsultantReview/$part.ps1"
    }
    Import-Module ImportExcel -RequiredVersion 7.8.10 -ErrorAction Stop
    $env:NODE_PATH=& node -p "require('path').dirname(require('path').dirname(require('path').dirname(require.resolve('docx'))))"
    if ($LASTEXITCODE -or !(Test-Path "$env:NODE_PATH/docx/package.json")) {throw 'Expected docx dependency'}

    function Invoke-MembershipSubmission($Expected,[int]$Revision,[int]$Supersede=-1,[switch]$Preview) {
        if ($profileName -eq 'Secure') {
            $r=Invoke-IsolatedPlanReview $tree {
                param($folder,$dest,$check,$prior)
                if ($check) { Invoke-LoaConsultantReview Validate $folder }
                elseif ($prior -ge 0) { Invoke-LoaConsultantReview Apply $folder -Destination $dest -SupersedeRevision $prior -CorrectionReason 'Partial withdrawal' }
                else { Invoke-LoaConsultantReview Apply $folder -Destination $dest }
            } @{folder=$v.Private;dest=$target;check=[bool]$Preview;prior=$Supersede}
            $r.Outcome | Should -BeExactly $Expected
            $r.Revision | Should -Be $Revision
        } else {
            $extra=@()
            if ($Preview) { $extra+='-ValidateReviewOnly' }
            if ($Supersede -ge 0) { $extra+=@('-SupersedeRevision',"$Supersede",'-CorrectionReason','Partial withdrawal') }
            $log=& "$PSHOME/pwsh.exe" -NoProfile -File "$tree/Invoke-LOAReportRegeneration.ps1" -SourceFolder (Get-Item "$tree/live").FullName -RunStamp $v.Stamp -ConsultantReviewFolder $v.Private -Destination $target @extra 2>&1
            $LASTEXITCODE | Should -Be $(if($Expected -eq 'Reconcile'){2}else{0}) -Because ($log -join ' ')
            ($log -join ' ') | Should -Match "Review $Expected\. Revision $Revision\."
        }
    }

    function Assert-MembershipPublication($Folder,$Confirmed) {
        $secure=$profileName -eq 'Secure'
        $files=@(Get-ChildItem $Folder -File -Recurse -Filter 'M365_*')
        $files.Count | Should -Be $(if($secure){3}else{5})
        $after=Read-ReviewReports $files[0].DirectoryName -Secure:$secure
        $plan=$after.'RemediationPlan.REMPLAN'
        $original=$v.Rendered.'RemediationPlan.REMPLAN'
        @(Compare-LoaReviewEvidence $original.Totals $plan.Totals) | Should -BeNullOrEmpty
        $phrase='not a member of the excluded group'
        foreach($i in 0..7) {
            $id=$rows[$i].'User Principal Name'
            $before=@($v.Rendered.'OptimizationHeatmap.USERS'|Where-Object UPN -CEQ $id)
            $now=@($after.'OptimizationHeatmap.USERS'|Where-Object UPN -CEQ $id)
            $before.Count | Should -Be 1
            $now.Count | Should -Be 1
            $expected=($i -lt $Confirmed)
            foreach($field in 'AssessmentSummary','AssessmentDetails') {
                $now[0][$field].Contains($phrase) | Should -Be $expected
                if (!$expected) { $now[0][$field] | Should -BeExactly $before[0][$field] }
                else { $now[0][$field] | Should -Not -Match 'could not confirm whether a group excludes|policy owner can confirm scope' }
            }
            foreach($field in 'Cost','Savings','CompCost','Conf','Tier','Rec') {
                $now[0][$field] | Should -BeExactly $before[0][$field]
            }
            $report=$after.LicenseAssessment[0].Cells
            $report["A$($i+2)"][0] | Should -BeExactly $id
            $cell=$report["CL$($i+2)"]
            ([string]$cell[0]).Contains($phrase) | Should -Be $expected
            if ($cell[2]) { (([string]$cell[2] -replace '\s+',' ')).Contains($phrase) | Should -Be $expected }
            if($i -lt 3) {
                if ($expected) {
                    $cell[0] | Should -Match 'keeping protection in place'
                    $cell[0] | Should -Not -Match 'could not confirm whether a group excludes|policy owner can confirm scope'
                } else {
                    $cell[0] | Should -BeExactly $v.Rendered.LicenseAssessment[0].Cells["CL$($i+2)"][0]
                }
                $member=@($plan.ComplianceLane.Users | Where-Object UPN -CEQ $id)
                $member.Count | Should -Be 1
                $member[0].AssessmentDetails | Should -BeExactly $now[0].AssessmentDetails
                $member[0].AssessmentSummary | Should -BeExactly $now[0].AssessmentSummary
            }
        }
        if (!$secure) {
            $facts=if ($Confirmed -eq 1) {'1 fact'} else {'2 facts'}
            foreach ($kind in 'AssessmentReport','RemediationProposal') {
                $area=if ($kind -eq 'AssessmentReport') {'across the assessment'} else {'for accounts in the action plan'}
                $notice="The consultant confirmed $facts $area, and 4 review checks remain open."
                @($after[$kind]['word/document.xml'] | Where-Object { $_ -ceq $notice }).Count | Should -Be 1
            }
        }
        $privateCodes=@($m.CaBinding)+@($q.Investigations.Key)+@($q.Investigations.Code)
        $privateCodes.Count | Should -Be 3
        foreach ($privateCode in $privateCodes) {
            $privateCode | Should -Match '^[0-9a-f]{32,64}$'
        }
        $cells=ConvertTo-Json -InputObject $after.LicenseAssessment -Depth 30 -Compress
        $cells | Should -Match $phrase
        foreach ($kind in $after.Keys) {
            $wire=ConvertTo-Json -InputObject $after[$kind] -Depth 85 -Compress
            foreach ($privateCode in $privateCodes) { $wire.Contains($privateCode,[StringComparison]::OrdinalIgnoreCase) | Should -BeFalse }
            $wire | Should -Not -Match 'private-membership-canary|Run period evidence 86|CaMembership'
        }
    }
}
AfterAll { $env:NODE_PATH=$previousPath; $env:LOA_OUTPUT_PROFILE=$previousProfile }

Describe 'R8 membership lifecycle in <_>' -ForEach 'Standard','Secure' {
    BeforeAll { $profileName=$_ }
    It 'keeps one investigation, two independent answers and one pending, then restores one account' {
        $work=Join-Path $TestDrive $profileName
        $tree="$work/product"
        $v=Invoke-ReviewCapture -Workspace $work -Selector $profileName -Eligible -OptIn -NoticeCase Neither -Individual Membership
        $folder=$v.Private
        $book="$folder/ConsultantReview.xlsx"
        Test-Path -LiteralPath $book -PathType Leaf | Should -BeTrue
        $target="$work/publication"
        $m=Get-Content "$folder/manifest.json" -Raw | ConvertFrom-Json -AsHashtable -DateKind String -Depth 55
        $q=Invoke-IsolatedPlanReview $tree { param($run) Get-LoaReviewQuestions $run } @{run=$m}
        $q.Investigations.Count | Should -Be 1
        # Reproduce the operator's offline check from the folder and original
        # policy, independently of the diagnostic's internal aliases.
        $group=([guid](New-ReviewFixture).Groups.Missing).ToString('D')
        $runFolder=(Get-Item -LiteralPath $folder).Name
        $bytes=[Text.Encoding]::UTF8.GetBytes("$runFolder/$group")
        $code=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)).Substring(0,32).ToLowerInvariant()
        $q.Investigations[0].Code | Should -BeExactly $code
        # The diagnostics module is pinned even for runs with older queues.
        # Never bypass a changed input to force a pending review through.
        $stale=Get-Content "$folder/manifest.json" -Raw | ConvertFrom-Json -AsHashtable -DateKind String -Depth 55
        $stale.Code['modules/CaConsultantDiagnostics.psm1']='0'*64
        $check=Invoke-IsolatedPlanReview $tree {
            param($good,$bad)
            & $review {param($src,$ok,$changed)
                $null=Get-ReviewEnvironment $src $ok
                try { $null=Get-ReviewEnvironment $src $changed; 'Unexpected acceptance' }
                catch { $_.Exception.Message }
            } $root $good $bad
        } @{good=$m;bad=$stale}
        $check | Should -BeExactly 'Changed report inputs.'
        $q.Questions.Row | Should -Be @(1,2,3)
        $q.Questions.Rule | Should -Be @('CaMembership','CaMembership','CaMembership')
        $q.Unlinked.Row | Should -Be @(4,5)
        $rows=@(Import-Csv "$folder/archive/M365_LicenseOptimization_$($v.Stamp).csv")
        $original=@(Get-ChildItem "$folder/archive",$v.Reports -File -Recurse | Get-FileHash)
        # Offsetting losses and route changes must be visible to the comparison
        # even when the annual totals match to the cent.
        $mutant=ConvertTo-Json -InputObject $v.Ledger -Compress -Depth 80 | ConvertFrom-Json -AsHashtable -DateKind String -Depth 80
        $mutant.Proof[0].Compliance=0
        $mutant.Proof[1].Compliance=153.84
        $mutant.Proof[2].ComplianceTags[0]='RISK_CA_COMPLIANCE'
        @(Compare-LoaReviewEvidence $v.Ledger $mutant | Sort-Object) | Should -BeExactly @(
            '/Proof/0/Compliance','/Proof/1/Compliance','/Proof/2/ComplianceTags/0')
        $v.Ledger.Proof[0..2].Compliance | Should -Be @(76.92,76.92,76.92)
        $v.Rendered.'RemediationPlan.REMPLAN'.Totals.SavingsEUR | Should -Be 330.96
        $v.Rendered.'RemediationPlan.REMPLAN'.Totals.ComplianceCostEUR | Should -Be 563.52
        Edit-WitnessBook $book {
            param($sheet)
            foreach($row in 3,4) {
                Set-WitnessAnswer $sheet $row No
                $sheet.Cells[$row,7].Value='2026-12-23'
                $sheet.Cells[$row,9].Value='Service record'
                $sheet.Cells[$row,10].Value='Run period evidence 86'
                $sheet.Cells[$row,11].Value='private-membership-canary'
            }
        }
        Invoke-MembershipSubmission Validated 0 -Preview
        Test-Path $target | Should -BeFalse
        Invoke-MembershipSubmission Published 1
        Invoke-MembershipSubmission Unchanged 1
        $old=@(Get-ChildItem $target -Directory)
        $old.Count | Should -Be 1
        Assert-MembershipPublication $old[0].FullName 2
        $first=@(Get-ChildItem $old[0].FullName -Recurse -File | Get-FileHash)
        Edit-WitnessBook $book {
            param($sheet)
            foreach($col in 5,7,9,10,11,12) { $sheet.Cells[4,$col].Value='' }
            $sheet.Cells[4,6].Value='Pending'
        }
        Invoke-MembershipSubmission Published 2 -Supersede 1
        $new=@(Get-ChildItem $target -Directory | Where-Object FullName -ne $old[0].FullName)
        $new.Count | Should -Be 1
        Assert-MembershipPublication $new[0].FullName 1
        $second=@(Get-ChildItem $new[0].FullName -Recurse -File | Get-FileHash)
        Edit-WitnessBook $book {
            param($sheet)
            $sheet.Cells[3,5].Value='Yes'
            Set-WitnessAnswer $sheet 4 No
            $sheet.Cells[4,7].Value='2026-12-23'
            $sheet.Cells[4,9].Value='Administrator'
        }
        Invoke-MembershipSubmission Reconcile 2 -Preview
        Test-Path "$folder/disputes" | Should -BeFalse
        Invoke-MembershipSubmission Reconcile 2
        Test-Path "$folder/disputes" | Should -BeTrue
        Edit-WitnessBook $book {param($sheet) $sheet.Cells[3,5].Value='No'}
        Invoke-MembershipSubmission Reconcile 2
        @(Get-ChildItem $target -Directory).Count | Should -Be 2
        foreach($file in $original+$first+$second) { (Get-FileHash -LiteralPath $file.Path).Hash | Should -BeExactly $file.Hash }
    }
}
