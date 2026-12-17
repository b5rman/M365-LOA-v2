# End-to-end workbook checks use synthetic amounts and the public export entry points.
Describe 'Customer Office reports' {
    BeforeAll {
        $root = Split-Path $PSScriptRoot
        Import-Module "$root/modules/ExcelWriter.psm1" -Force -DisableNameChecking
        Import-Module "$root/modules/TagDisplay.psm1" -Force -DisableNameChecking
        $summary = [pscustomobject]@{Tier='Overview';Category='Total Annual M365 Spend';Users=2;'Annual Amount (EUR)'=600;'Pct of Spend'=''}
        $stamp='20260721_124546'
    }

    It 'publishes a validated assessment sheet for <category> with <pool> in pool savings and <rooms> in Teams Rooms savings' -ForEach @(
        @{category='No Findings';pool=0d;rooms=0d;tiles=$false}
        @{category='No Findings';pool=41.37d;rooms=0d;tiles=$true}
        @{category='No Findings';pool=17.25d;rooms=32.12d;tiles=$false}
        @{category='Copilot Active';pool=0d;rooms=0d;tiles=$true}
        @{category='Copilot Active';pool=41.37d;rooms=0d;tiles=$true}
        @{category='Copilot Active';pool=17.25d;rooms=0d;tiles=$false}
    ) -Skip:(-not (Get-Module -ListAvailable ImportExcel)) {
        Import-Module "$root/modules/Helpers.psm1" -DisableNameChecking
        Import-Module "$root/modules/ReportSnapshot.psm1" -DisableNameChecking
        $dir=(New-Item -ItemType Directory -Path "$TestDrive/empty-$category-$pool").FullName
        $row=[pscustomobject]@{
            'User Principal Name'='none@example.invalid';'Display Name'='No findings';Department='IT'
            'Annual License Cost (EUR)'=600;'Monthly License Cost (EUR)'=50
            'Assessment Confidence'='';'Uses Desktop Apps'='False';'No Desktop Apps'='True'
            'Assigned Licenses'='SPE_E3';'License Friendly Names'='Microsoft 365 E3'
            'Estimated Annual Savings (EUR)'=0;'Estimated Compliance Cost (EUR)'=0
            'Assessment Category'='No Findings';'Assessment Tier'='';'All Tags'='';'Assessment'=''
            'Exchange Intensity'='Low';'Teams Intensity'='Low';'OneDrive Intensity'='Low';'SharePoint Intensity'='Low'
        }
        if ($category -eq 'Copilot Active') {
            $row.'Assessment Category'=$category
            $row.'All Tags'='COPILOT_ACTIVE'
            $row.'Assessment'='Copilot usage was recorded.'
        }
        $source=Export-LicenseOptimizationXlsx -UserRows @($row) -SummaryRows @($summary) -OutputFolder $dir -Timestamp $stamp 6>$null
        $snapshot=Get-LoaReportAccountIndex @($row)
        $snapshot.Facts=@{Run=$stamp;Accounts=1;Potential=$pool+$rooms;Pool=$pool;Compliance=0}
        $snapshot.Plan=@{Phases=@(@{Packages=@(if ($rooms) { @{Tags=@('TEAMS_ROOMS_BASIC');SavingsEUR=$rooms} })})}
        $snapshot.Public=@{Label='Test audit';Notes=@()}
        $snapshot.Inventory=@()
        $snapshot.Tiles=@(if ($tiles) { @{kind='tenant';base='Unassigned Licenses';savingsExact=$pool;complianceSavings=0} })
        & "$root/postprocess/M365-SummaryXLS.ps1" -OutputFolder $dir -SourceXlsx $source -ReportSnapshot $snapshot *> $null
        $argsForCheck=@{Snapshot=$snapshot;Folder=$dir;NoHeatmap=$true;Secure=$true;FailedReports=@('RemediationPlan')}
        $files=Assert-LoaReportSet @argsForCheck
        $book=Open-ExcelPackage -Path $files.LicenseAssessment
        try {
            $sheet=$book.Workbook.Worksheets['Assessments']
            if ($category -eq 'No Findings') {
                $sheet.Cells[2,1].Text | Should -Be 'No Findings'
                $sheet.Cells[2,2].Value | Should -Be 1
            } else {
                $sheet.Cells[2,1].Text | Should -BeNullOrEmpty
                $book.Workbook.Worksheets['User Report'].Dimension.End.Row | Should -Be 2
            }
            $sheet.Drawings.Count | Should -Be 0
        } finally { $book.Dispose() }
        $snapshot.Facts.Potential+=0.01d
        { Assert-LoaReportSet @argsForCheck } | Should -Throw '*totals disagree*'
        if (!$tiles) {
            { & "$root/postprocess/M365-SummaryXLS.ps1" -OutputFolder $dir -SourceXlsx $source -ReportSnapshot $snapshot *> $null } |
                Should -Throw '*workbook and snapshot disagree*' -Because 'only an actual Teams Rooms package justifies tenant savings'
        }
    }

    It 'shares the heatmap deadline status with Word for every date relative to the audit' {
        $cases = foreach ($date in '20/07/2026','2026-07-21','22/07/2026','unknown','') {
            [pscustomobject]@{DeadlineDate=$date}
        }
        $plan=@{Phases=@(@{Packages=$cases})}
        Set-LoaDeadlineLabels $plan ([datetime]'2026-07-22')
        Set-LoaDeadlineLabels $plan ([datetime]'2026-07-21T12:45:46')
        Set-LoaDeadlineLabels $plan ([datetime]'2026-07-21T12:45:46')
        $cases[0].DeadlineLabel | Should -Be 'Recorded deadline passed · 20 Jul 2026'
        $cases[1].DeadlineLabel | Should -Be 'Deadline on audit date · 21 Jul 2026'
        $cases[2].DeadlineLabel | Should -Be 'Request seat reductions before 22 Jul 2026'
        $cases[3].DeadlineLabel | Should -Be 'Check renewal date with procurement'
        $cases[4].PSObject.Properties['DeadlineLabel'] | Should -BeNullOrEmpty
    }

    It 'exports numeric amounts without using regional string conversion under <culture>' -ForEach @('en-US','nl-BE').ForEach({@{culture=$_}}) {
        $previous=[cultureinfo]::CurrentCulture
        try {
            [cultureinfo]::CurrentCulture=[cultureinfo]$culture
            & (Get-Module ExcelWriter) {
                foreach ($price in '76.32','76,32',76.32d) {
                    $row=[pscustomobject]@{'Estimated Annual Savings (EUR)'=$price;'Monthly Unit Price (EUR)'='0,1234';'Annual License Cost (EUR)'='1.234,56'}
                    ConvertTo-LoaExcelMoney $row
                    $row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
                    $row.'Estimated Annual Savings (EUR)' | Should -Be 76.32d
                    $row.'Monthly Unit Price (EUR)' | Should -Be 0.1234d
                    $row.'Annual License Cost (EUR)' | Should -Be 1234.56d
                }
                { ConvertTo-LoaExcelMoney ([pscustomobject]@{'Annual License Cost (EUR)'='6x.00'}) } | Should -Throw '*Invalid amount*'
            }
        } finally { [cultureinfo]::CurrentCulture=$previous }
    }

    It 'uses the same category amounts as the paired heatmap, preserving cents, secondary findings and full text' -Skip:(-not (Get-Module -ListAvailable ImportExcel)) {
        $rows = foreach ($n in 1,2) {
            [pscustomobject]@{
                'User Principal Name'="row$n@example.invalid";'Display Name'="Account $n";Department='IT'
                'Assigned Licenses'='SPE_E3';'License Friendly Names'='Microsoft 365 E3'
                'Monthly License Cost (EUR)'='19.10';'Annual License Cost (EUR)'='229,20'
                'Estimated Annual Savings (EUR)'=if ($n -eq 1) {'152.88'} else {'76,32'}
                'Estimated Compliance Cost (EUR)'=if ($n -eq 1) {'5,10'} else {'0'}
                'Assessment Category'=if ($n -eq 1) {'Dormant'} else {'Admin Review'}
                'Assessment Confidence'='Review';'Assessment Tier'='2'
                'All Tags'=if ($n -eq 1) {'DORMANT'} else {'ADMIN_REVIEW; DUPLICATE'}
                'Assessment'='Raw evidence.'
                'Assessment Summary'='Review access. Preserve files. The monthly price is €12.74/mo. The €152.88 annual estimate applies to reassignment.'
                'Assessment Details'=if ($n -eq 1) {'Only finding.'} else {('Evidence. '*250)+' | Final condition.'}
                'Exchange Intensity'='Low';'Teams Intensity'='Low';'OneDrive Intensity'='Low';'SharePoint Intensity'='Low'
                'No Desktop Apps'='True';'Uses Desktop Apps'='False'
            }
        }
        $inputFile=Export-LicenseOptimizationXlsx -UserRows $rows -SummaryRows @($summary) -OutputFolder $TestDrive -Timestamp $stamp 6>$null
        $tiles=@(
            @{kind='category';base='Dormant Accounts';users=1;savingsExact=152.88;complianceSavings=0;countOnly=$false}
            @{kind='category';base='Admin Review';users=1;savingsExact=0;complianceSavings=0;countOnly=$true}
            @{kind='category';base='Other review';users=1;savingsExact=0;complianceSavings=0;countOnly=$false}
            @{kind='residual';base='Savings from other findings on review-only accounts';users=1;savingsExact=76.32;complianceSavings=0;countOnly=$false}
            @{kind='tenant';base='Unassigned Licenses';users=2;savingsExact=40.80;complianceSavings=0;countOnly=$false}
        )
        $html=Join-Path $TestDrive "M365_OptimizationHeatmap_$stamp.html"
        Set-Content $html "const TILES = $(ConvertTo-Json $tiles -Compress);"
        & "$root/postprocess/M365-SummaryXLS.ps1" -OutputFolder $TestDrive -SourceXlsx $inputFile *> $null
        $book=Open-ExcelPackage (Get-ChildItem "$TestDrive/M365_LicenseAssessment_*.xlsx").FullName
        try {
            $ws=$book.Workbook.Worksheets['User Report']
            $headers=@{}
            foreach ($c in 1..$ws.Dimension.End.Column) { $headers[$ws.Cells[1,$c].Text]=$c }
            $ws.Cells[2,$headers['Potential Annual Savings (€)']].Value | Should -Be 152.88
            $ws.Row(2).Height | Should -Be 18
            $ws.Row(3).Height | Should -Be $ws.Row(2).Height
            $ws.Column($headers['Assessment']).Width | Should -BeLessOrEqual 48
            $cell=$ws.Cells[2,$headers['Assessment']]
            $cell.Hyperlink.ReferenceAddress | Should -Match "^'Full Findings'!A\d+$"
            $cell.Hyperlink.ToolTip | Should -Match '€153 annual estimate applies to reassignment'
            $cell.Style.WrapText | Should -BeFalse
            $cell.Text | Should -Match '(?s)Review access.*Preserve files.*€12.74/mo.*€153 annual estimate applies to reassignment'
            $ws.Cells[3,$headers['Supporting Findings']].Hyperlink | Should -Not -BeNullOrEmpty
            $full=$book.Workbook.Worksheets['Full Findings']
            $full.Cells[$full.Dimension.End.Row,3].Text | Should -Match 'Final condition'
            $sheet=$book.Workbook.Worksheets['Assessments']
            $figures=@{}
            foreach ($r in 2..$sheet.Dimension.End.Row) { $figures[$sheet.Cells[$r,1].Text]=$sheet.Cells[$r,3].Value }
            $figures['Admin Review'] | Should -BeNullOrEmpty
            $figures['Other review'] | Should -Be 0
            $sheet.Cells[4,1].Text | Should -BeExactly 'Admin Review'
            $sheet.Cells[5,1].Text | Should -BeExactly 'Other review'
            $figures['Savings from other findings on review-only accounts'] | Should -Be 76.32
            $figures['Potential Annual Savings'] | Should -Be 270
            $figures['Potential Compliance Costs'] | Should -Be 5.10
            $rows[0].'Estimated Annual Savings (EUR)' | Should -BeExactly '152.88'
        } finally { $book.Dispose() }
        $tiles[3].savingsExact=0
        Set-Content $html "const TILES = $(ConvertTo-Json $tiles -Compress);"
        { & "$root/postprocess/M365-SummaryXLS.ps1" -OutputFolder $TestDrive -SourceXlsx $inputFile *> $null } | Should -Throw '*do not reconcile*'
    }
}
