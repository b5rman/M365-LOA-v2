function Read-ReviewExcel($File,[switch]$Display) {
    $book=Open-ExcelPackage -Path $File
    try {
        foreach ($sheet in $book.Workbook.Worksheets) {
            $entries=[ordered]@{}
            foreach ($cell in $sheet.Cells) {
                if ($null -ne $cell.Value -or $cell.Formula -or $cell.Comment) {
                    $entries[$cell.Address]=@($cell.Value,$cell.Formula,$cell.Comment.Text)
                    if ($Display) { $entries[$cell.Address]+= @($cell.Style.Numberformat.Format,$cell.Text) }
                }
            }
            @{Sheet=$sheet.Name;Cells=$entries}
        }
    } finally { $book.Dispose() }
}
function Read-ReviewWord($File) {
    $z=[IO.Compression.ZipFile]::OpenRead($File)
    try {
        $parts=@{}
        foreach ($entry in $z.Entries) {
            if ($entry.FullName -notmatch '^word/.+\.xml$') { continue }
            $reader=[IO.StreamReader]::new($entry.Open())
            try {
                $part=[xml]::new()
                $part.XmlResolver=$null
                $part.LoadXml($reader.ReadToEnd())
                $lines=@($part.SelectNodes("//*[local-name()='p']") | ForEach-Object InnerText)
                if ($lines.Count) { $parts[$entry.FullName]=$lines }
            } finally { $reader.Dispose() }
        }
        if (!$parts['word/document.xml']) { throw 'Empty Word report' }
        $parts
    } finally { $z.Dispose() }
}
function Read-ReviewReports($Folder,[switch]$Secure) {
    $map=@{}
    foreach ($kind in 'OptimizationHeatmap','RemediationPlan') {
        $html=[IO.File]::ReadAllText("$Folder/M365_$($kind)_20261223_120000.html").Replace("`r`n","`n")
        # Save embedded data separately to ignore object property order without hiding changes to the page.
        $map[$kind]=[regex]::Replace($html,'(?m)^[ \t]*const ([A-Z_]+)\s*=\s*([^\r\n]+?);[ \t]*\r?$',{
            param($hit)
            $key=$hit.Groups[1].Value
            $wire=$hit.Groups[2].Value
            if ($wire -notmatch '^[\[{]') { return $hit.Value }
            try { $parsed=ConvertFrom-Json -InputObject $wire -AsHashtable -NoEnumerate -DateKind String -ErrorAction Stop }
            catch { return $hit.Value }
            $map.Add("$kind.$key",$parsed)
            "const $key=<data>;"
        })
    }
    foreach ($kind in 'AssessmentReport','RemediationProposal') {
        if ($Secure) { continue }
        $map[$kind]=Read-ReviewWord "$Folder/M365_$($kind)_20261223_120000.docx"
    }
    $map.LicenseAssessment=@(Read-ReviewExcel "$Folder/M365_LicenseAssessment_20261223_120000.xlsx")
    if (!$map.'OptimizationHeatmap.USERS' -or !$map.'OptimizationHeatmap.TILES' -or !$map.'RemediationPlan.REMPLAN'.Totals -or
        !$map.LicenseAssessment.Count) { throw 'Missing report evidence' }
    $map
}
