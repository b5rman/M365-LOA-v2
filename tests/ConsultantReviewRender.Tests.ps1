BeforeAll {
    Import-Module "$PSScriptRoot/../modules/ReportSnapshot.psm1" -DisableNameChecking -Force
}
Describe 'R5 aggregate notices' {
    It 'keeps action and audit populations distinct' {
        $view=@{}
        Add-LoaReviewNotices $view @{Assessment=@{Confirmed=2;Open=1};Actions=@{Confirmed=1;Open=0}}
        $view.AssessmentReview|Should -Match '2 facts.*1 .*open'
        $view.ActionsReview|Should -Match '1 fact .*action plan'
        $view.ActionsReview|Should -Not -Match 'all accounts|verified all'
    }
    It 'omits empty confirmations for a scope' {
        $view=@{}
        Add-LoaReviewNotices $view @{Assessment=@{Confirmed=0;Open=1};Actions=@{Confirmed=0;Open=0}}
        $view.Count|Should -Be 0
    }
    It 'rejects injected text in a count' {
        {Add-LoaReviewNotices @{} @{Assessment=@{Confirmed='1 private';Open=0};Actions=@{Confirmed=0;Open=0}}}|Should -Throw '*Invalid review counts*'
    }
}

# R5 rendering witness only. The R4 financial decision checks are tested
# independently. Never submit this synthetic display result for publication.
Describe 'R5 offline rendering from a synthetic projection' {
    BeforeAll {
        . "$PSScriptRoot/ConsultantReview/Fixtures.ps1"
        $where=if ($env:LOA_R5_RENDER) {$env:LOA_R5_RENDER} else {"$TestDrive/render"}
        $data=Invoke-ReviewCapture $where -OptIn -Projection
        $reports=$data.Reproduce
        $phrase='The consultant confirmed that SharePoint Plan 2 features are no longer needed.'
        $profiles=$reports.'OptimizationHeatmap.USERS'
        $account=@($profiles|Where-Object {$_.AssessmentSummary -like "*$phrase*"})
    }
    It 'updates only the selected account in USERS, preserving TILES and the original evidence' {
        $account.Count|Should -Be 1
        $account[0].AssessmentDetails.Contains($phrase)|Should -BeTrue
        $account[0].AssessmentSummary|Should -Match 'activity could not be verified'
        $original=$data.Live.'OptimizationHeatmap.USERS'|Where-Object {$_.UPN -eq $account[0].UPN}
        $original.Conf|Should -BeExactly $account[0].Conf
        $original.Rec|Should -BeExactly $account[0].Rec
        . "$PSScriptRoot/ConsultantReview/Compare.ps1"
        @(Compare-LoaReviewEvidence @{Tiles=$data.Live.'OptimizationHeatmap.TILES'} @{Tiles=$reports.'OptimizationHeatmap.TILES'})|Should -BeNullOrEmpty
    }
    It 'shares the summary and detail with a compliance package and preserves the booked cost' {
        $plan=$reports.'RemediationPlan.REMPLAN'
        $members=@($plan.ComplianceLane.Users|Where-Object {$_.UPN -eq $account[0].UPN})
        $members.Count|Should -BeGreaterThan 0
        foreach ($member in $members) {
            $member.AssessmentSummary|Should -BeExactly $account[0].AssessmentSummary
            $member.AssessmentDetails|Should -BeExactly $account[0].AssessmentDetails
        }
        $plan.Totals.ComplianceCostEUR|Should -Be 563.52
    }
    It 'retains both workbook views and full findings' {
        foreach ($kind in 'LicenseAssessment','LicenseOptimization') {
            $sheets=$data.Workbooks["archive/Reproduced.$kind"]
            $sheets.Sheet|Should -Not -Contain 'Review queue'
            $user=$sheets|Where-Object {$_.Sheet -eq 'User Report'}
            ($user.Cells|ConvertTo-Json -Depth 10 -Compress).Contains($phrase)|Should -BeTrue
        }
        $full=$reports.LicenseAssessment|Where-Object {$_.Sheet -eq 'Full Findings'}
        ($full.Cells|ConvertTo-Json -Depth 10 -Compress).Contains($phrase)|Should -BeTrue
    }
    It 'reports only the distinct scoped aggregate in each document' {
        foreach($type in 'AssessmentReport','RemediationProposal'){
            $text=$reports[$type]['word/document.xml'] -join ' '
            $text|Should -Match 'The consultant confirmed 1 fact'
            $text.Contains($phrase)|Should -BeFalse
            $text|Should -Not -Match 'private-canary'
        }
    }
    It 'keeps oversized supporting details readable in desktop Excel and Full Findings' {
        Import-Module ImportExcel -RequiredVersion 7.8.10
        Import-Module "$PSScriptRoot/../modules/ExcelWriter.psm1" -Force
        $folder=(New-Item "$TestDrive/large" -ItemType Directory).FullName
        $rows=@($data.Rows|ForEach-Object {[pscustomobject]$_})
        $rows[1].'Assessment Summary'=$account[0].AssessmentSummary
        $rows[1].'Assessment Details'=$account[0].AssessmentDetails+(' Long retained condition.'*1450)+' Last retained condition.'
        $overview=[pscustomobject]@{Tier='Overview';Category='Total Annual Spend';Users=8;'Annual Amount (EUR)'=1823.28;'Pct of Spend'=''}
        $original=Export-LicenseOptimizationXlsx -UserRows $rows -SummaryRows @($overview) -OutputFolder $folder -Timestamp '20261223_120000' 6>$null
        $pkg=Open-ExcelPackage $original
        try {
            $sheet=$pkg.Workbook.Worksheets['User Report']
            ($sheet.Cells[3,1,3,$sheet.Dimension.End.Column].Value -join ' ')|Should -Match 'Last retained condition'
            foreach ($ws in $pkg.Workbook.Worksheets) {
                foreach ($cell in $ws.Cells) {
                    if ($cell.Text.Length -gt 32767) { throw "Oversized text on $($ws.Name) at $($cell.Address)" }
                }
            }
        } finally { $pkg.Dispose() }
        & "$PSScriptRoot/../postprocess/M365-SummaryXLS.ps1" -OutputFolder $folder -SourceXlsx $original *> $null
        $pkg=Open-ExcelPackage (Get-ChildItem "$folder/M365_LicenseAssessment_*.xlsx").FullName
        try {
            foreach ($ws in $pkg.Workbook.Worksheets) {
                if ($ws.Dimension) {
                    ($ws.Cells[1,1,1,$ws.Dimension.End.Column].Value -join ' ')|Should -Not -Match 'Assessment Details \(part'
                    foreach ($table in $ws.Tables) {
                        $columns=$table.TableXml.table.tableColumns
                        [int]$columns.GetAttribute('count')|Should -Be @($columns.tableColumn).Count
                    }
                }
            }
            $sheet=$pkg.Workbook.Worksheets['Full Findings']
            $text=$sheet.Cells[1,3,$sheet.Dimension.End.Row,3].Value -join ''
            ([regex]::Matches($text,'Long retained condition\.')).Count|Should -Be 1450
            $text.Contains('Last retained condition.')|Should -BeTrue
            $text.Contains($phrase)|Should -BeTrue
        } finally { $pkg.Dispose() }
    }
    It 'keeps technical keys, decision codes and private notes out of the generated set' {
        $m=Get-Content "$where/synthetic.json" -Raw|ConvertFrom-Json -AsHashtable
        $wire=ConvertTo-Json $reports -Depth 90 -Compress
        foreach ($marker in @('private-canary',$m.RunKey)+@($m.Accounts.AccountKey)+@($m.Accounts.Findings.OccurrenceKey)) {
            $wire.Contains($marker)|Should -BeFalse
        }
    }
}
