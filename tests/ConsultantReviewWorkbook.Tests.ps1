BeforeAll {
    Import-Module ImportExcel -RequiredVersion 7.8.10 -ErrorAction Stop
    Import-Module "$PSScriptRoot/../modules/ConsultantReview.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot/../modules/ConsultantReviewWorkbook.psm1" -Force -ErrorAction Stop
    . "$PSScriptRoot/ConsultantReview/WorkbookFixture.ps1"
}
Describe 'Private review workbook' {
    It 'keeps oversized evidence in the archive and references it from a readable preview' {
        $run=New-WorkbookWitness $TestDrive -LongDetail
        $file=Export-LoaReviewWorkbook -Run $run -Revision 0
        $book=Open-ExcelPackage $file
        try {
            $book.Workbook.Worksheets['Wording preview'].Cells['C3'].Text|Should -Match 'private CSV record 2, detail 1'
        } finally { $book.Dispose() }
        (Read-LoaReviewDecisions $file $run 0).Decisions.Count|Should -Be 2
    }
    It 'round trips keyed rows after full sorting, filtering and reopening' {
        $run=New-WorkbookWitness $TestDrive
        $file=Export-LoaReviewWorkbook -Run $run -Revision 0
        $file | Should -BeExactly "$($run.Folder)\ConsultantReview.xlsx"
        Edit-WitnessBook $file {
            param($q,$links,$book)
            $book.Workbook.Worksheets.Count | Should -Be 3
            $q.Cells['A3'].Text | Should -Match 'CSV 2'
            $q.Cells['A3'].Text | Should -Not -Match 'Sample|@'
            $q.Cells['D3'].Style.Locked | Should -BeTrue
            $q.Cells['E3'].Style.Locked | Should -BeFalse
            $q.Cells['C3'].Style.Locked | Should -BeTrue
            $q.DataValidations.Count | Should -BeGreaterThan 3
            $q.Protection.IsProtected | Should -BeTrue
            $links.Dimension.Rows | Should -Be 5
            $book.Workbook.Worksheets['Wording preview'].Cells['C3'].Text | Should -Match 'Original detail'
            Set-WitnessAnswer $q 3 Yes
            Set-WitnessAnswer $q 4 No
            $q.Cells['A3:R4'].Sort(0,$false)
            $q.Cells['A3'].Text | Should -Match 'CSV 1'
            $auto=$q.WorksheetXml.SelectSingleNode("//*[local-name()='autoFilter']")
            $col=$auto.AppendChild($q.WorksheetXml.CreateElement('filterColumn',$auto.NamespaceURI))
            $col.SetAttribute('colId','4')
            $filters=$col.AppendChild($q.WorksheetXml.CreateElement('filters',$auto.NamespaceURI))
            $filter=$filters.AppendChild($q.WorksheetXml.CreateElement('filter',$auto.NamespaceURI))
            $filter.SetAttribute('val','No')
            $q.Row(4).Hidden=$true
        }
        $result=Read-LoaReviewDecisions -Workbook $file -Manifest $run -Revision 0
        $result.Answered | Should -Be 2
        $result.Resolved | Should -Be 0
        $result.Decisions.Answer -join ',' | Should -BeExactly 'Yes,No'
        $result.Operator | Should -Not -BeNullOrEmpty
        $result.SubmittedUtc | Should -Match 'Z$'
        $result.Decisions[0].Reference | Should -BeExactly 'Record 101'
        { Export-LoaReviewWorkbook $run 0 } | Should -Throw
        { Read-LoaReviewDecisions $file $run 1 } | Should -Throw
    }
    It 'uses only safe opt-in labels, retaining independent locators for <_>' -ForEach 'Renée','private','',('x'+[char]64+'invalid'),' =2+2','+test','-test','@test' {
        $label=$_
        $run=New-WorkbookWitness $TestDrive -Names -Label $label
        $file=Export-LoaReviewWorkbook $run 0
        Edit-WitnessBook $file {
            param($q)
            $q.Cells['A3'].Text | Should -Match 'CSV 2'
            $q.Cells['A4'].Text | Should -Match 'CSV 1'
            if ($label -eq 'Renée') { $q.Cells['A3'].Text | Should -Match 'Renée' }
            elseif($label){$q.Cells['A3'].Text.Contains($label) | Should -BeFalse}
        }
    }
    It 'does not copy workspace names into the preview for <_>' -ForEach 'direct','model' {
        $run=New-WorkbookWitness $TestDrive -Premium -Direct:($_ -eq 'direct')
        Edit-WitnessBook (Export-LoaReviewWorkbook $run 0) {
            param($q,$links,$book)
            $book.Workbook.Worksheets['Wording preview'].Cells['C3'].Text | Should -Not -Match 'private-canary'
        }
    }
    It 'blocks accidental sorts but keeps filters usable' {
        $run=New-WorkbookWitness $TestDrive
        Edit-WitnessBook (Export-LoaReviewWorkbook $run 0) {
            param($q)
            $q.Protection.AllowSort | Should -BeFalse
            $q.Protection.AllowAutoFilter | Should -BeTrue
        }
    }
    It 'does not issue a workbook without human questions' {
        $run=New-WorkbookWitness $TestDrive -NoQuestions
        Export-LoaReviewWorkbook $run 0 | Should -BeNullOrEmpty
        Test-Path "$($run.Folder)/ConsultantReview.xlsx" | Should -BeFalse
    }
}

Describe 'Consultant view' {
    It 'opens with evidence and the decision together, with protected identifiers hidden' {
        $run=New-WorkbookWitness $TestDrive -Names -Label 'Renée'
        $file=Export-LoaReviewWorkbook $run 0
        Edit-WitnessBook $file {
            param($q,$links,$book)
            (1..6 | ForEach-Object {$q.Cells[2,$_].Text}) -join '|' | Should -BeExactly 'Account|Product|Known evidence|Question|Answer|Status'
            $q.Cells['A3'].Text | Should -Match '^Renée.*CSV 2'
            $q.Cells['A1'].Text | Should -Match '2 questions issued'
            $q.Cells['A3'].Text | Should -Not -Match 'A2 /'
            $q.Cells['E3'].Style.Border.Right.Style | Should -Not -Be 'None'
            $q.Cells['C4'].Text | Should -Not -Match 'unverified'
            $book.Workbook.Worksheets['Wording preview'].Cells['C4'].Text | Should -Match 'Original detail'
            $q.Cells['C1'].Text | Should -Match 'Filter'
            $q.Cells['C1'].Text | Should -Match 'set Status to Needs more evidence'
            $q.Cells['G1'].Text | Should -Match 'Example'
            $q.Cells['P1'].Text | Should -Match '[0-9A-F]{64}'
            foreach ($col in 8,16,17){ $q.Column($col).Hidden | Should -BeTrue }
            $links.Column(1).Hidden | Should -BeTrue
            $links.Column(2).Hidden | Should -BeTrue
            $preview=$book.Workbook.Worksheets['Wording preview']
            $preview.Column(1).Hidden | Should -BeTrue
            $preview.Column(6).Hidden | Should -BeTrue
            foreach($sheet in $book.Workbook.Worksheets) {
                foreach($cell in $sheet.Cells[$sheet.Dimension.Address]){
                    $cell.Formula | Should -BeNullOrEmpty
                    if (!$sheet.Column($cell.Start.Column).Hidden) { $cell.Text | Should -Not -Match '[a-f0-9]{12,}' }
                }
            }
        }
        $r=Read-LoaReviewDecisions $file $run 0
        $r.Progress.Pending | Should -Be 2
        Edit-WitnessBook $file {param($q) Set-WitnessAnswer $q 3 Yes}
        $r=Read-LoaReviewDecisions $file $run 0
        $r.Progress.Confirmed | Should -Be 1
        $r.Progress.Pending | Should -Be 1
        $r.Decisions[0].Answer | Should -BeExactly Yes
    }
    It 'distinguishes unverified activity from observed zero without changing the source' {
        $run=New-WorkbookWitness $TestDrive -MissingActivity
        $hash=(Get-FileHash "$($run.Folder)/manifest.json").Hash
        $file=Export-LoaReviewWorkbook $run 0
        Edit-WitnessBook $file {
            param($q,$links,$book)
            $q.Cells['C4'].Text | Should -Match 'unverified'
            $q.Cells['C4'].Text | Should -Not -Match 'Individual activity could not be verified'
            $p=$book.Workbook.Worksheets['Wording preview']
            $p.Cells['C3'].Text | Should -Not -Match 'Activity unverified'
            $p.Cells['C4'].Text | Should -Match '^Activity unverified'
            $p.Cells['C4'].Text | Should -Not -Match 'shows zero'
            $g=$book.Workbook.Worksheets['Collection gaps']
            $g.Dimension.Rows | Should -Be 5
            $g.Cells['A3:A5'].Value | ForEach-Object { $_ | Should -Not -Match 'PbiActivityData|ConditionalAccess|SharePointActivity' }
            ($g.Cells['A3:A5'] | ForEach-Object Text) -join ',' | Should -Be 'Conditional Access,Power BI activity,SharePoint activity'
        }
        (Get-FileHash "$($run.Folder)/manifest.json").Hash | Should -Be $hash
    }
}
