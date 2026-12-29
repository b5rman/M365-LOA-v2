BeforeAll {
    Import-Module ImportExcel -RequiredVersion 7.8.10 -ErrorAction Stop
    Import-Module "$PSScriptRoot/../modules/ConsultantReview.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot/../modules/ConsultantReviewWorkbook.psm1" -Force -ErrorAction Stop
    . "$PSScriptRoot/ConsultantReview/WorkbookFixture.ps1"
}
Describe 'Private submission boundaries' {
    BeforeEach {
        $run=New-WorkbookWitness $TestDrive
        $file=Export-LoaReviewWorkbook $run 0
    }
    It 'rejects <_>' -ForEach 'deleted link','duplicate','swap keys','no reference','fact','unsupported','link owner','formula','partial sort','extra sheet','extra column','future','impossible','leading','oversize','split','no evidence','no period','missing note','pending answer','two dispositions','pre-audit','answer band','digest','row token' {
        $fault=$_
        Edit-WitnessBook $file {
            param($q,$links,$book)
            Set-WitnessAnswer $q 3 Yes
            switch($fault) {
                'deleted link' { $links.DeleteRow(5) }
                duplicate { $q.Cells['P4'].Value=$q.Cells['P3'].Value }
                'swap keys' {
                    $first=$q.Cells['P3'].Value
                    $q.Cells['P3'].Value=$q.Cells['P4'].Value
                    $q.Cells['P4'].Value=$first
                }
                'no reference' { $q.Cells['J3'].Value='' }
                fact { $q.Cells['C3'].Value='Changed' }
                unsupported { $q.Cells['E3'].Value='Maybe' }
                'link owner' { $links.Cells['B3'].Value=$links.Cells['B4'].Value }
                formula { $q.Cells['K3'].Formula='1+1' }
                'partial sort' { $q.Cells['A3:A4'].Sort(0,$false) }
                'extra sheet' { $null=$book.Workbook.Worksheets.Add('Other') }
                'extra column' { $q.Cells['S3'].Value='Extra' }
                future { $q.Cells['G3'].Value='2099-12-01' }
                impossible { $q.Cells['G3'].Value='2025-02-29' }
                leading { $q.Cells['K3'].Value="  =1+1" }
                oversize { $q.Cells['K3'].Value='a'*501 }
                split { $q.Cells['F3'].Value='Split' }
                'no evidence' { $q.Cells['I3'].Value='' }
                'no period' { $q.Cells['L3'].Value='' }
                'missing note' { $q.Cells['K3'].Value='' }
                'pending answer' { $q.Cells['F3'].Value='Pending' }
                'pre-audit' { $q.Cells['G3'].Value='2026-12-19' }
                digest { $q.Cells['P1'].Value='altered' }
                'row token' { $q.Cells['H3'].Value='altered' }
                'answer band' {
                    foreach($c in 5..12){
                        $temp=$q.Cells[3,$c].Value
                        $q.Cells[3,$c].Value=$q.Cells[4,$c].Value
                        $q.Cells[4,$c].Value=$temp
                    }
                }
                'two dispositions' { $q.Cells['L3'].Value='Run period,Duplicate follow-up' }
            }
        }
        { Read-LoaReviewDecisions $file $run 0 } | Should -Throw
    }
    It 'blocks a disputed <_> without resolving a finding' -ForEach 'Pending','Needs more evidence','Not applicable','Confirmed' {
        $state=$_
        Edit-WitnessBook $file {
            param($q)
            if ($state -eq 'Confirmed') { Set-WitnessAnswer $q 3 No }
            $q.Cells['F3'].Value=$state
            $q.Cells['K3'].Value='Evidence contradicts the assessment'
            $q.Cells['L3'].Value='Disputes assessment or could affect the action or amount'
        }
        $result=Read-LoaReviewDecisions $file $run 0
        $result.Reconcile | Should -BeTrue
        $result.Progress.Disputed | Should -Be 1
        $result.Resolved | Should -Be 0
    }
    It 'refuses a workbook still in use' {
        $s=[IO.File]::Open($file,'Open','Read','Read')
        try { { Read-LoaReviewDecisions $file $run 0 } | Should -Throw } finally { $s.Dispose() }
    }
}

Describe 'Workbook package and evidence controls' {
    BeforeEach {
        $run=New-WorkbookWitness $TestDrive
        $file=Export-LoaReviewWorkbook $run 0
    }
    It 'refuses a modified package with <_>' -ForEach 'macro','object','external','formula','reference','range','row','doctype','duplicate','expansion','name','active type','unexpected XML','extra cells','hidden sheet','encoded input' {
        $fault=$_
        $zip=[IO.Compression.ZipFile]::Open($file,'Update')
        try {
            $part=switch ($fault) {
                macro {'xl/vbaProject.bin'}
                object {'xl/embeddings/item.bin'}
                external {'xl/_rels/workbook.xml.rels'}
                name {'xl/workbook.xml'}
                'hidden sheet' {'xl/workbook.xml'}
                'active type' {'[Content_Types].xml'}
                'encoded input' {'xl/sharedStrings.xml'}
                default {'xl/worksheets/sheet1.xml'}
            }
            $entry=$zip.GetEntry($part)
            $xml=''
            if ($entry -and $fault -ne 'duplicate') {
                $sr=[IO.StreamReader]::new($entry.Open())
                try { $xml=$sr.ReadToEnd() } finally { $sr.Dispose() }
                $entry.Delete()
            }
            $next=switch ($fault) {
                external { $xml.Replace('worksheets/sheet1.xml','https://invalid.invalid/') }
                formula { $xml.Replace('<v>','<f>1</f><v>') }
                reference { $xml.Replace('r="A3"','r="A9999999"') }
                range { $xml.Replace('ref="A1:R4"','ref="A1:XFD1048576"') }
                row { $xml.Replace('<row r="3"','<row r="4"') }
                doctype { $xml.Replace('<worksheet ','<!DOCTYPE worksheet><worksheet ') }
                expansion { 'X'*(32MB+1) }
                name { $xml.Replace('_xlnm._FilterDatabase','Unsafe') }
                'active type' { $xml.Replace('spreadsheetml.sheet.main','macroEnabled.main') }
                'unexpected XML' { $xml.Replace('</worksheet>','<sheetData/></worksheet>') }
                'extra cells' { $xml.Replace('</worksheet>','<c r="A1"/></worksheet>') }
                'hidden sheet' { $xml.Replace('name="Review queue"','name="Review queue" state="veryHidden"') }
                'encoded input' { $xml.Replace('Pending','_x0050_ending') }
                default { 'synthetic' }
            }
            if ($entry -and $next -ceq $xml) {throw "Mutation missed $fault"}
            $w=[IO.StreamWriter]::new($zip.CreateEntry($part).Open())
            try {$w.Write($next)}finally{$w.Dispose()}
        } finally { $zip.Dispose() }
        { Read-LoaReviewDecisions $file $run 0 } | Should -Throw
    }
    It 'distinguishes follow-up, open work and changed circumstances' {
        Edit-WitnessBook $file {
            param($q)
            $q.Cells['F3'].Value='Not applicable'
            $q.Cells['L3'].Value='Duplicate follow-up'
            $q.Cells['F4'].Value='Needs more evidence'
            $q.Cells['K4'].Value='Waiting for owner'
        }
        $r=Read-LoaReviewDecisions $file $run 0
        $r.Answered | Should -Be 0
        $r.Progress.NeedsEvidence | Should -Be 1
        $r.Progress.NotApplicable | Should -Be 1
        $r.Decisions.Effect -join ',' | Should -Be 'CloseTask,Open'
        Edit-WitnessBook $file {param($q) $q.Cells['L4'].Value='Changed circumstances'}
        $changed=Read-LoaReviewDecisions $file $run 0
        $changed.Reconcile | Should -BeTrue
        $changed.Progress.Reconcile | Should -Be 1
    }
    It 'keeps the example date stable between Gregorian and Buddhist calendars' {
        $saved=[CultureInfo]::CurrentCulture
        try {
            [CultureInfo]::CurrentCulture=[cultureinfo]'th-TH'
            (Read-LoaReviewDecisions $file $run 0).Progress.Pending | Should -Be 2
        } finally { [CultureInfo]::CurrentCulture=$saved }
    }
    It 'round trips Unicode and ISO text under a decimal comma locale' {
        $saved=[CultureInfo]::CurrentCulture
        try {
            [CultureInfo]::CurrentCulture=[cultureinfo]'fr-BE'
            Edit-WitnessBook $file {
                param($q)
                Set-WitnessAnswer $q 3 Yes
                $q.Cells['K3'].Value='Vérifié • 12,5 unités'
                $q.Cells['K3'].Style.Font.Bold=$true
            }
            (Read-LoaReviewDecisions $file $run 0).Decisions[0].Note | Should -BeExactly 'Vérifié • 12,5 unités'
        } finally { [CultureInfo]::CurrentCulture=$saved }
    }
    It 'rejects a foreign run and changes to archived source' {
        $other=New-WorkbookWitness $TestDrive
        { Read-LoaReviewDecisions $file $other 0 } | Should -Throw
        Add-Content "$($run.Archive)/M365_LicenseOptimization_20261220_100000.csv" 'drift'
        { Read-LoaReviewDecisions $file $run 0 } | Should -Throw
    }
}

Describe 'Ordinary Office edits' {
    It 'accepts plain sensitivity metadata and rejects unrelated objects' {
        $run=New-WorkbookWitness $TestDrive
        $file=Export-LoaReviewWorkbook $run 0
        foreach ($label in 'MSIP_Label_Test_Enabled','Other') {
            $zip=[IO.Compression.ZipFile]::Open($file,'Update')
            try {
                $part='docProps/custom.xml'
                if ($zip.GetEntry($part)) { $zip.GetEntry($part).Delete() }
                $w=[IO.StreamWriter]::new($zip.CreateEntry($part).Open())
                try {
                    $w.Write(('<Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/custom-properties" xmlns:vt="http://schemas.openxmlformats.org/officeDocument/2006/docPropsVTypes"><property name="{0}" pid="2"><vt:lpwstr>true</vt:lpwstr></property></Properties>' -f $label))
                } finally { $w.Dispose() }
            } finally { $zip.Dispose() }
            if ($label -eq 'Other') { { Read-LoaReviewDecisions $file $run 0 } | Should -Throw }
            else { (Read-LoaReviewDecisions $file $run 0).Answered | Should -Be 0 }
        }
    }
    It 'accepts line breaks in supporting notes' {
        $run=New-WorkbookWitness $TestDrive
        $file=Export-LoaReviewWorkbook $run 0
        Edit-WitnessBook $file {
            param($q)
            Set-WitnessAnswer $q 3 Yes
            $q.Cells['K3'].Value="First line`nVerified by owner"
        }
        (Read-LoaReviewDecisions $file $run 0).Decisions[0].Note | Should -Match 'First line\s+Verified'
    }
}

Describe 'Follow-up checks' {
    BeforeEach {
        $run=New-WorkbookWitness $TestDrive
        $file=Export-LoaReviewWorkbook $run 0
    }
    It 'rejects a partial sort when protection is <_>' -ForEach 'removed','weakened' {
        $change=$_
        Edit-WitnessBook $file {
            param($q)
            Set-WitnessAnswer $q 3 Yes
            Set-WitnessAnswer $q 4 No
            if ($change -eq 'removed') { $q.Protection.IsProtected=$false }
            else { $q.Protection.AllowSort=$true }
            $q.Cells['E3:G4'].Sort(0,$false)
        }
        { Read-LoaReviewDecisions $file $run 0 } | Should -Throw '*protection*'
    }
    It 'recognizes label metadata and rejects nested objects' {
        foreach ($child in '<label enabled="1"/>','<label><object/></label>') {
            $zip=[IO.Compression.ZipFile]::Open($file,'Update')
            try {
                $part='docMetadata/LabelInfo.xml'
                if ($zip.GetEntry($part)) { $zip.GetEntry($part).Delete() }
                else {
                    $rel=$zip.GetEntry('_rels/.rels')
                    $s=[IO.StreamReader]::new($rel.Open())
                    try {$xml=$s.ReadToEnd()}finally{$s.Dispose()}
                    $rel.Delete()
                    $w=[IO.StreamWriter]::new($zip.CreateEntry('_rels/.rels').Open())
                    try {$w.Write($xml.Replace('</Relationships>','<Relationship Id="label" Target="docMetadata/LabelInfo.xml" Type="http://schemas.microsoft.com/office/2020/02/relationships/classificationlabels"/></Relationships>'))}finally{$w.Dispose()}
                }
                $w=[IO.StreamWriter]::new($zip.CreateEntry($part).Open())
                try {$w.Write(('<labelList xmlns="http://schemas.microsoft.com/office/2020/mipLabelMetadata">{0}</labelList>' -f $child))}finally{$w.Dispose()}
            } finally { $zip.Dispose() }
            if ($child -match 'object') { { Read-LoaReviewDecisions $file $run 0 } | Should -Throw }
            else { (Read-LoaReviewDecisions $file $run 0).Answered | Should -Be 0 }
        }
    }
}
