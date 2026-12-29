# Standard and Secure opt-in. Rebuild the sheet model from the trusted private run on every read.
$script:dispute='Disputes assessment or could affect the action or amount'
$script:choices=@{
    6=@('Pending','Needs more evidence','Not applicable','Confirmed')
    5=@('Yes','No')
    9=@('Service owner','Account owner','Administrator','Service record','Other verified source')
    12=@('Run period','Duplicate follow-up','Changed circumstances',$script:dispute)
}

function Get-BookHash([string]$Text) {
    [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($Text)))
}

function Get-ReviewSheetModel($Run,[int]$Revision) {
    $ErrorActionPreference='Stop'
    if ($Revision -lt 0 -or ($env:LOA_RUNTIME_HOST -and $env:LOA_RUNTIME_HOST -cne 'MemoryV1')) { throw 'Unsupported review host or revision.' }
    Assert-LoaReviewArchive -Folder $Run.Folder -Archive $Run.Archive -RunKey $Run.RunKey
    $manifestPath=Join-Path $Run.Folder 'manifest.json'
    $raw=[IO.File]::ReadAllText($manifestPath)
    $m=$raw|ConvertFrom-Json -AsHashtable -DateKind String -Depth 40
    if (($env:LOA_RUNTIME_HOST -or $env:LOA_OUTPUT_PROFILE -eq 'Secure') -and $m.Profile -cne 'Secure') { throw 'Wrong review profile.' }
    $projection=Get-LoaReviewQuestions $m
    $sheets=[ordered]@{}
    $model=@{RunDate=[datetime]::ParseExact($m.Stamp.Substring(0,8),'yyyyMMdd',[cultureinfo]::InvariantCulture);Sheets=$sheets; Projection=$projection; Digest=Get-BookHash $raw}
    if (!$projection.Questions.Count) { return $model }
    $name="M365_LicenseOptimization_$($m.Stamp).csv"
    $csv=Join-Path $Run.Folder "archive/$name"
    $records=@(Import-Csv -LiteralPath $csv)
    if ($records.Count -ne $m.Accounts.Count -or (Get-FileHash -LiteralPath $csv).Hash -cne $m.Files[$name]) { throw 'Original records changed.' }
    $queue=[Collections.Generic.List[object]]::new()
    $links=[Collections.Generic.List[object]]::new()
    $preview=[Collections.Generic.List[object]]::new()
    $recordsByKey=@{}
    foreach ($account in $m.Accounts) { $recordsByKey[$account.AccountKey]=$account }
    foreach ($q in $projection.Questions) {
        $record=$records[$q.Row-1]
        $scope="Acct $($q.Row) / CSV $($q.Row)"
        $label=([string]$record.'Display Name').Trim()
        if ($m.Settings.IncludeReviewNames -is [bool] -and $m.Settings.IncludeReviewNames -and
            $label -ne (([string]$record.'User Principal Name').Split('@')[0]) -and $label -cmatch "^[\p{L}][\p{L}\p{M} .'-]{0,59}$") { $scope="$label / $scope" }
        $why=switch($q.Rule){
            CaMembership {'Use an administrator or service record covering direct and nested membership on the audit date.'}
            Plan2Need {'Activity alone cannot establish business need.'}
            PremiumAccess {'Access history cannot establish continued need.'}
            PhoneRoute {'Call logs cannot confirm the provider arrangement.'}
            default {throw 'Unsupported question.'}
        }
        # Use the verified measurement flag, never the wording of a historical report.
        $unverified=$q.Rule -eq 'Plan2Need' -and !$recordsByKey[$q.AccountKey].Findings[$q.Position-1].SourceComplete
        $known=if ($unverified) { $q.Known.Replace('Individual activity could not be verified','Activity unverified') } else { $q.Known }
        $queue.Add(@($scope,$q.Product,$known,$q.Question,'','Pending','',$q.QuestionKey.Substring(0,12),'','','','',
            [string]$q.LinkCount,$why,$q.Consequence,$q.QuestionKey,[string]$q.Version,[string]$q.Priority))
        $details=([string]$record.'Assessment Details') -split ' \| '
        foreach ($link in $q.Links) {
            $slot=$link.DisplayOrdinal
            if ($slot -lt 1 -or $slot -gt $details.Count -or (Get-BookHash $details[$slot-1]) -cne $link.DetailHash) {
                throw 'Original detail mismatch.'
            }
            $links.Add(@($link.OccurrenceKey,$q.QuestionKey,$scope,$q.Product,[string]$slot,$link.Confidence,
                $(if ($link.Primary){'Primary'}else{'Supporting'})))
            $original=$details[$slot-1]
            if ($unverified) {
                $original="Activity unverified. The original report may describe missing data as zero. Check CSV $($q.Row), detail $slot. Confirm the need for Plan 2 separately."
            }
            # Workspace names are arbitrary tenant text. Never copy them into the preview.
            if ($q.Rule -eq 'PremiumAccess') {
                # Keep only verified fixed boundaries around the full workspace description.
                if ($original -match '(?s)^(.*?The activity log records ).*(\. This account (?:currently )?has Power BI Pro and no Premium Per User license)') {
                    $original=$Matches[1]+'[workspace details omitted]'+$Matches[2]+'. See the private CSV for the full text.'
                } else { $original="See private CSV record $($q.Row), detail $slot. Workspace details omitted." }
            }
            if ($original -match '(?i)@|[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}|https?://|^\s*[=+\-@]|\b(token|password|secret|exception)\b') {
                $original="See private CSV record $($q.Row), detail $slot. Sensitive text omitted."
            }
            if ($original.Length -gt 32767) {
                $original="See private CSV record $($q.Row), detail $slot. Full text exceeds the Excel cell limit."
            }
            $yes=switch($q.Rule){
                CaMembership {'Reconcile the compliance charge. No reports will be published.'}
                Plan2Need {'Plan 2 features are required.'}
                PremiumAccess {'Continued access is required. Coverage remains open.'}
                PhoneRoute {'An external provider handles calls. Keep the line checks open.'}
            }
            $no=switch($q.Rule){
                CaMembership {'Confirm only this group exclusion. The coverage check stays open.'}
                Plan2Need {'Plan 2 features are not required. Check dependencies before any change.'}
                PremiumAccess {'Reconcile continued need and the estimate before publication.'}
                PhoneRoute {'No external provider was confirmed. Check the line configuration.'}
            }
            $preview.Add(@($link.OccurrenceKey,$scope,$original,$yes,$no,$q.QuestionKey))
        }
    }
    $top=[string[]]::new(18)
    $plural=if ($queue.Count -ne 1) { 's' }
    $dateText=$model.RunDate.ToString('yyyy-MM-dd',[cultureinfo]::InvariantCulture)
    $top[0]="CONSULTANT REVIEW`n$($queue.Count) question$plural issued`nAudit date   /   $dateText"
    $top[2]="Use the yellow cells. Filter by Status to check progress. Save and close Excel.`nIf unsure, set Status to Needs more evidence, leave Answer blank and explain why in Private note."
    $top[6]="Example for Confirmed   /   Yes   /   $dateText   /   Service owner   /   Ticket 42`nPrivate note   /   Owner verified the need during the audit period.`nDisposition   /   Run period"
    $top[12]='If the evidence conflicts with the assessment or could change an action or amount, choose the dispute option under Disposition. A confirmation alone never changes a report.'
    $top[15]="R3.1 / Revision $Revision / $($model.Digest)"
    $sheets['Review queue']=@{
        Top=$top; Hidden=8,16,17; Freeze=3
        Headers='Account','Product','Known evidence','Question','Answer','Status','Verified date','Row check','Source category','Source reference','Private note','Disposition','Links','Why ask','Possible consequence','Question key','Version','Priority'
        Width=18,19,36,35,13,22,18,18,24,24,38,34,11,35,42,30,12,12
        Rows=$queue; Key=16
    }
    $sheets['Affected findings']=@{
        Top=@('','','AFFECTED FINDINGS   /   Read only. Match the CSV record and detail number to the original assessment. Answer in Review queue.')
        Hidden=1,2; Freeze=4
        Headers='Occurrence','Question key','Account','Product','Detail number','Audit confidence','Role'
        Width=28,36,26,28,18,22,18
        Rows=$links;Key=1
    }
    $sheets['Wording preview']=@{
        Top=@('','WORDING PREVIEW   /   Examples only. Unverified activity stays unknown. Answers require further checks before any report can change.')
        Hidden=1,6; Freeze=3
        Headers='Occurrence','Account','Original detail or evidence warning','If Yes','If No','Question key'
        Width=26,20,51,32,34,30
        Rows=$preview;Key=1
    }
    # Membership is always split. The investigation has no answer cell,
    # and its immutable key is never accepted as an account decision.
    if ($projection.Investigations.Count) {
        $groups=[Collections.Generic.List[object]]::new()
        foreach ($group in $projection.Investigations) {
            $scope=if ($group.Scope -ceq 'All') {'All users'} else {'Selected users'}
            $groups.Add(@($group.Key,$group.Policy,$group.Group,[string]$group.Rows.Count,$scope,$group.Code,
                'Match the group code offline as described in the review guide. Filter Review queue by the policy and group. Leave unverified accounts pending.'))
            foreach ($n in $group.Held) {
                $groups.Add(@("$($group.Key)/$n",$group.Policy,$group.Group,'Held',$scope,$group.Code,
                    "CSV $n remains open. Its dependencies or original wording prevent confirmation."))
            }
        }
        $sheets['Investigations']=@{
            Top=@('','CONDITIONAL ACCESS   /   Read only. Codes refer to this audit only. Current group membership cannot establish earlier membership.')
            Hidden=1; Freeze=2
            Headers='Investigation key','Policy','Exclusion group','Accounts','Policy scope','Group match code','How to verify'
            Width=28,16,20,14,22,38,61;Rows=$groups;Key=1
        }
    }
    if ($projection.Gaps.Count) {
        $labels=@{
            ActivityData='Microsoft 365 activity'; PbiActivityData='Power BI activity'
            SharePointActivity='SharePoint activity'; ConditionalAccess='Conditional Access'
            PstnData='Teams calling activity'; M365AppUsageData='Microsoft 365 desktop app use'
            AccountAnalysis='Account assessment'
        }
        $gaps=[Collections.Generic.List[object]]::new()
        foreach ($gap in $projection.Gaps) {
            if (!$labels[$gap.Source]) {throw 'Unknown collection source.'}
            $gaps.Add(@($labels[$gap.Source],$gap.Message))
        }
        $sheets['Collection gaps']=@{
            Top=@('COLLECTION GAPS   /   Read only. Missing evidence does not establish zero activity. Follow up separately from the account questions.')
            Headers='Source','Next check';Width=36,84;Rows=$gaps;Key=1;Freeze=2
        }
    }
    foreach ($sheet in $sheets.Values) {
        if ($sheet.Rows.Count -gt 25000) { throw 'Review exceeds the workbook row limit.' }
    }
    $model
}

function Export-LoaReviewWorkbook {
    <# .SYNOPSIS
    Issue a new private workbook only for actionable questions in a verified run.
    #>
    param([Parameter(Mandatory)]$Run,[Parameter(Mandatory)][int]$Revision,[object[]]$Accepted,[switch]$AsBytes)
    $ErrorActionPreference='Stop'
    $model=Get-ReviewSheetModel $Run $Revision
    if ($Revision -eq 0 -and $model.Projection.Unsupported.Reason -ccontains 'DisplayUnavailable') {
        Write-Warning 'Some review questions were withheld because the original assessment layout was unavailable. The affected findings remain open.'
    }
    if (!$model.Sheets.Count) { return }
    $path=Join-Path $Run.Folder 'ConsultantReview.xlsx'
    $book=[OfficeOpenXml.ExcelPackage]::new()
    try {
        foreach ($title in $model.Sheets.Keys) {
            $def=$model.Sheets[$title]
            $ws=$book.Workbook.Worksheets.Add($title)
            $last=$def.Rows.Count+2
            $cols=$def.Headers.Count
            $full=$ws.Cells[1,1,$last,$cols]
            $full.Style.Font.Name='Calibri'
            $full.Style.Font.Size=11
            $full.Style.WrapText=$true
            $full.Style.VerticalAlignment='Center'
            $ws.View.ShowGridLines=$false
            $ws.View.FreezePanes(3,$def.Freeze)
            $ws.View.ZoomScale=90
            if ($title -eq 'Review queue') {
                foreach ($span in 'A1:B1','C1:F1','G1:L1','M1:O1') { $ws.Cells[$span].Merge=$true }
                $ws.Row(1).Height=90
            } else {
                $ws.Cells[1,$def.Top.Count,1,($cols-([int]($title -eq 'Wording preview')))].Merge=$true
                $ws.Row(1).Height=48
            }
            for($c=1;$c -le $def.Top.Count;$c++){
                if ($def.Top[$c-1]) { $ws.Cells[1,$c].Value=$def.Top[$c-1] }
            }
            $ws.Row(2).Height=32
            $ws.Cells[2,1,$last,$cols].AutoFilter=$true
            for($c=1;$c -le $cols;$c++){
                $ws.Column($c).Width=$def.Width[$c-1]
                $ws.Column($c).Hidden=($c -in $def.Hidden)
                $ws.Cells[2,$c].Value=$def.Headers[$c-1]
            }
            $r=2
            foreach($values in $def.Rows) {
                if ($Accepted -and $title -eq 'Review queue') {
                    $decision=$Accepted[$r-2]
                    if ($decision.QuestionKey -cne $values[15]) { throw 'Invalid revision scope.' }
                    $values=$values.Clone()
                    $values[4]=$decision.Answer
                    $values[5]=$decision.Status
                    $values[6]=$decision.Verified
                    $values[8]=$decision.Source
                    $values[9]=$decision.Reference
                    $values[10]=$decision.Note
                    $values[11]=$decision.Disposition
                }
                $r++
                $lines=2
                for($c=1;$c -le $cols;$c++){
                    $text=[string]$values[$c-1]
                    $ws.Cells[$r,$c].Value=$text
                    if ($c -in $def.Hidden) { continue }
                    $lines=[Math]::Max([double]$lines,[Math]::Ceiling($text.Length/($def.Width[$c-1]*0.79)))
                }
                $ws.Row($r).Height=[Math]::Min(405.0,16.0*($lines+1))
                if ($r%2 -eq 0) { Set-ReviewFill $ws.Cells[$r,1,$r,$cols] 'EFF5FA' }
            }
            $header=$ws.Cells[1,1,2,$cols]
            $header.Style.Font.Bold=$true
            $header.Style.Font.Color.SetColor([Drawing.Color]::White)
            Set-ReviewFill $header '173451'
            Set-ReviewFill $ws.Cells[2,1,2,$cols] '176D77'
            if ($title -eq 'Review queue') {
                Set-ReviewFill $ws.Cells['A1:B1'] '12495A'
                Set-ReviewFill $ws.Cells['G1:L1'] '245069'
                $ws.Cells[3,4,$last,4].Style.Font.Bold=$true
                $ws.Cells[3,6,$last,6].Style.Font.Bold=$true
                foreach ($span in @(@(5,7),@(9,12))) {
                    $edit=$ws.Cells[3,$span[0],$last,$span[1]]
                    $edit.Style.Locked=$false
                    $edit.Style.Numberformat.Format='@'
                    Set-ReviewFill $edit 'FFF2CF'
                    foreach ($edge in 'Right','Bottom') {
                        $edit.Style.Border.$edge.Style='Thin'
                        $edit.Style.Border.$edge.Color.SetColor([Drawing.ColorTranslator]::FromHtml('#DFCCA0'))
                    }
                }
                foreach($col in $script:choices.Keys) {
                    $validation=$ws.DataValidations.AddListValidation($ws.Cells[3,$col,$last,$col].Address)
                    foreach($choice in $script:choices[$col]) { $validation.Formula.Values.Add($choice) }
                    $validation.ShowErrorMessage=$true
                    $validation.Error='Select one listed value.'
                }
            }
            $ws.Protection.IsProtected=$true
            $ws.Protection.AllowAutoFilter=$true
            $ws.Protection.AllowSort=$false
        }
        $bytes=$book.GetAsByteArray()
        if ($bytes.Length -gt 16MB) { throw 'Workbook exceeds the file limit.' }
        # Reject a workbook that could not pass the offline reader before publishing it.
        $null=Read-ReviewPackage $bytes $model.Sheets
        if ($AsBytes) { return ,$bytes }
        $temp=Join-Path $Run.Folder ('.workbook-'+[guid]::NewGuid().ToString('N'))
        $stream=[IO.File]::Open($temp,'CreateNew','Write','None')
        try {
            try { $stream.Write($bytes) } finally { $stream.Dispose() }
            [IO.File]::Move($temp,$path)
        } finally { if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) } }
        $path
    } finally { $book.Dispose() }
}

function Set-ReviewFill($Cells,$Hex) {
    $Cells.Style.Fill.PatternType='Solid'
    $Cells.Style.Fill.BackgroundColor.SetColor([Drawing.ColorTranslator]::FromHtml('#'+$Hex))
}
# Read plain OOXML directly. Never evaluate an incoming workbook in Excel or EPPlus.
function Read-ReviewPart($Entry) {
    $stream=$Entry.Open()
    $xml=[xml]::new()
    $xml.XmlResolver=$null
    $settings=[Xml.XmlReaderSettings]::new()
    $settings.DtdProcessing='Prohibit'
    $settings.XmlResolver=$null
    $settings.MaxCharactersInDocument=32MB
    try {
        $reader=[Xml.XmlReader]::Create($stream,$settings)
        try { $xml.Load($reader) } finally { $reader.Dispose() }
    } finally { $stream.Dispose() }
    if ($xml.SelectSingleNode("//*[local-name()='f' or local-name()='formula' or local-name()='formula2' or local-name()='externalReferences' or local-name()='hyperlink' or local-name()='oleObject' or local-name()='control' or local-name()='drawing']")) {
        throw 'Active content is not allowed.'
    }
    foreach($formula in $xml.SelectNodes("//*[local-name()='formula1']")){
        if ($formula.ParentNode.LocalName -cne 'dataValidation' -or
            $formula.InnerText -cnotin @($script:choices.Values | ForEach-Object {'"'+($_ -join ',')+'"' })) { throw 'Unexpected validation formula.' }
    }
    return $xml
}

function Read-ReviewPackage($Bytes,$Sheets) {
    $mem=[IO.MemoryStream]::new($Bytes,$false)
    $zip=[IO.Compression.ZipArchive]::new($mem,'Read')
    try {
        if ($zip.Entries.Count -gt 20) { throw 'Too many workbook parts.' }
        $parts=@{}
        $total=0
        foreach($entry in $zip.Entries){
            $name=$entry.FullName
            if ($name -cnotmatch '^(\[Content_Types\]\.xml|_rels/\.rels|docMetadata/LabelInfo\.xml|docProps/(core|app|custom)\.xml|xl/(_rels/workbook\.xml\.rels|(styles|sharedStrings|workbook|theme/theme1|worksheets/sheet[1-5])\.xml))$' -or $parts.ContainsKey($name)){
                throw 'Unexpected or duplicate workbook part.'
            }
            $total+=$entry.Length
            if ($entry.Length -gt 32MB -or $total -gt 64MB -or $entry.Length -le 0) { throw 'Invalid workbook size.' }
            $parts[$name]=$entry
        }
        foreach($part in '[Content_Types].xml','_rels/.rels','xl/_rels/workbook.xml.rels','xl/workbook.xml','xl/styles.xml','xl/sharedStrings.xml'){
            if (!$parts[$part]) { throw 'Incomplete workbook.' }
        }
        if (@($parts.Keys -like 'xl/worksheets/*').Count -ne $Sheets.Count) { throw 'Sheet count mismatch.' }
        $targets=@{}
        foreach($item in $parts.Keys) {
            if ($item -like 'xl/worksheets/*') { continue }
            $xml=Read-ReviewPart $parts[$item]
            if ($item.EndsWith('.rels')) {
                $ids=@{}
                foreach($rel in $xml.DocumentElement.ChildNodes){
                    $target=$rel.GetAttribute('Target')
                    $type=$rel.GetAttribute('Type')
                    $id=$rel.GetAttribute('Id')
                    if ($rel.LocalName -cne 'Relationship' -or !$id -or $ids.ContainsKey($id) -or $rel.HasAttribute('TargetMode')){throw 'Invalid relationship.'}
                    $ids[$id]=$true
                    if ($item -eq '_rels/.rels') {
                        if ($target -ceq 'docMetadata/LabelInfo.xml' -and
                            $type -ceq 'http://schemas.microsoft.com/office/2020/02/relationships/classificationlabels' -and $parts[$target]) { continue }
                        if ($target -cnotmatch '^(xl/workbook|docProps/core|docProps/app|docProps/custom)\.xml$' -or
                            $type -cnotmatch '/(officeDocument|core-properties|extended-properties|custom-properties)$'){throw 'Invalid document relationship.'}
                    } else {
                        if ($target -cnotmatch '^(worksheets/sheet[1-5]|styles|sharedStrings|theme/theme1)\.xml$' -or
                            $type -cnotmatch '/(worksheet|styles|sharedStrings|theme)$'){throw 'Invalid workbook relationship.'}
                        if ($type.EndsWith('/worksheet')) { $targets[$id]="xl/$target" }
                    }
                }
            } elseif ($item -eq '[Content_Types].xml') {
                foreach($decl in $xml.DocumentElement.ChildNodes) {
                    if ($decl.GetAttribute('ContentType') -match 'macro|binary|vba|oleObject|externalLink' -or $decl.GetAttribute('PartName') -match '\.\.|:|\\') { throw 'Invalid content type.' }
                }
            } elseif ($item -eq 'docMetadata/LabelInfo.xml') {
                $root=$xml.DocumentElement
                if ($root.LocalName -cne 'labelList' -or $root.NamespaceURI -cne 'http://schemas.microsoft.com/office/2020/mipLabelMetadata' -or
                    $root.ChildNodes.Count -gt 128 -or $parts[$item].Length -gt 64KB) {throw 'Invalid sensitivity labels.'}
                foreach ($label in $root.ChildNodes) {
                    if ($label.LocalName -cne 'label' -or $label.NamespaceURI -cne $root.NamespaceURI -or $label.HasChildNodes) {throw 'Unsupported label content.'}
                }
            } elseif ($item -eq 'docProps/custom.xml') {
                # Permit only inert sensitivity-label metadata. Never use these values as review evidence.
                $root=$xml.DocumentElement
                if ($root.LocalName -cne 'Properties' -or $root.NamespaceURI -cne 'http://schemas.openxmlformats.org/officeDocument/2006/custom-properties' -or
                    $root.ChildNodes.Count -gt 128) { throw 'Unexpected label metadata.' }
                foreach ($prop in $root.ChildNodes) {
                    if ($prop.LocalName -cne 'property' -or $prop.GetAttribute('name') -cnotmatch '^MSIP_Label_[A-Za-z0-9_-]{1,160}$' -or
                        $prop.HasAttribute('linkTarget') -or $prop.ChildNodes.Count -ne 1 -or $prop.FirstChild.LocalName -cnotin 'lpwstr','bool','i4','filetime' -or
                        $prop.FirstChild.NamespaceURI -cne 'http://schemas.openxmlformats.org/officeDocument/2006/docPropsVTypes' -or
                        $prop.SelectSingleNode('*/*') -or $prop.InnerText.Length -gt 4096) {throw 'Unsupported custom property.'}
                }
            } elseif ($item -eq 'xl/workbook.xml') {
                $wb=$xml
            } elseif ($item -eq 'xl/sharedStrings.xml') {
                $strings=[Collections.Generic.List[string]]::new()
                foreach($si in $xml.DocumentElement.ChildNodes) {
                    if ($si.LocalName -cne 'si' -or $si.InnerText.Length -gt 32767) { throw 'Invalid shared string.' }
                    $strings.Add($si.InnerText)
                }
            }
        }
        $names=@($Sheets.Keys)
        foreach($defined in $wb.SelectNodes("//*[local-name()='definedName']")){
            $index=$defined.GetAttribute('localSheetId')
            if ($defined.GetAttribute('name') -cne '_xlnm._FilterDatabase' -or $index -cnotmatch '^[0-4]$' -or [int]$index -ge $names.Count) { throw 'Unsupported defined name.' }
            $tab=$names[[int]$index]
            $d=$Sheets[$tab]
            $range='!$A$2:$'+[char](64+$d.Headers.Count)+'$'+($d.Rows.Count+2)
            # Desktop Excel drops the quotes around the single-word Investigations tab on save.
            if ($defined.InnerText.Equals("'$tab'"+$range, [StringComparison]::Ordinal)) { continue }
            if ($tab -ceq 'Investigations' -and $defined.InnerText.Equals($tab+$range, [StringComparison]::Ordinal)) { continue }
            throw 'Invalid filter reference.'
        }
        $tabs=$wb.SelectNodes("//*[local-name()='sheet']")
        if ($tabs.Count -ne $names.Count -or $targets.Count -ne $names.Count){ throw 'Invalid sheets.' }
        $queue=@{}
        for($i=0;$i -lt $names.Count;$i++){
            $tab=$tabs[$i]
            $name=$names[$i]
            $rid=$tab.GetAttribute('id','http://schemas.openxmlformats.org/officeDocument/2006/relationships')
            if ($tab.GetAttribute('state') -cnotin '','visible' -or $tab.GetAttribute('name') -cne $name -or $targets[$rid] -cne "xl/worksheets/sheet$($i+1).xml"){ throw 'Sheet binding mismatch.' }
            $xml=Read-ReviewPart $parts[$targets[$rid]]
            Read-ReviewGrid $xml $Sheets[$name] $strings $queue ($i -eq 0)
        }
        $queue
    } finally { $zip.Dispose(); $mem.Dispose() }
}

function Read-ReviewGrid($Xml,$Sheet,$Strings,$Queue,$Editable) {
    $rows=$Sheet.Rows.Count+2
    $cols=$Sheet.Headers.Count
    $range='A1:'+[char](64+$cols)+$rows
    if ($Xml.DocumentElement.LocalName -cne 'worksheet' -or
        $Xml.SelectNodes("//*[local-name()='sheetData']").Count -ne 1 -or
        $Xml.SelectSingleNode("//*[local-name()='c' and not(parent::*[local-name()='row' and parent::*[local-name()='sheetData']])]") -or
        $Xml.SelectSingleNode("//*[local-name()='row' and not(parent::*[local-name()='sheetData'])]")) {throw 'Unexpected worksheet structure.'}
    # This is an accidental-edit guard only. All immutable values and link keys still have to match.
    $guard=$Xml.DocumentElement.SelectNodes("./*[local-name()='sheetProtection']")
    if ($guard.Count -ne 1 -or $guard[0].GetAttribute('sheet') -cnotin '1','true' -or
        $guard[0].GetAttribute('sort') -cnotin '','1','true') { throw 'Workbook protection is missing or weakened.' }
    $dim=$Xml.DocumentElement.dimension
    if ($dim -and $dim.ref -cne $range) {throw 'Invalid sheet dimensions.'}
    $expected=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach($line in $Sheet.Rows){ $expected.Add($line[$Sheet.Key-1],$line) }
    $n=0
    foreach($row in $Xml.DocumentElement.sheetData.ChildNodes){
        $n++
        if ($row.LocalName -cne 'row' -or $row.GetAttribute('r') -cne [string]$n -or $n -gt $rows) {throw 'Invalid row.'}
        $values=[string[]]::new($cols)
        $last=0
        foreach ($cell in $row.ChildNodes) {
            if ($cell.LocalName -cne 'c' -or $cell.GetAttribute('r') -cnotmatch '^([A-R])([1-9][0-9]{0,4})$' -or $Matches[2] -cne [string]$n) { throw 'Invalid cell reference.' }
            $col=[int][char]$Matches[1]-64
            if ($col -le $last -or $col -gt $cols) { throw 'Duplicate or surplus column.' }
            $last=$col
            $text=''
            if ($cell.ChildNodes.Count) {
                if ($cell.ChildNodes.Count -ne 1 -or $cell.FirstChild.LocalName -cne 'v' -or $cell.GetAttribute('t') -cne 's' -or
                    $cell.FirstChild.InnerText -cnotmatch '^[0-9]{1,7}$' -or [int]$cell.FirstChild.InnerText -ge $Strings.Count) {throw 'Use plain text cells only.'}
                $text=$Strings[[int]$cell.FirstChild.InnerText]
            }
            $values[$col-1]=$text
        }
        if ($n -eq 1){ $original=$Sheet.Top }
        elseif ($n -eq 2){ $original=$Sheet.Headers }
        else {
            $key=$values[$Sheet.Key-1]
            if (!$key -or !$expected.ContainsKey($key)) { throw 'Unknown or duplicate row key.' }
            $original=$expected[$key]
            $null=$expected.Remove($key)
            if ($Editable) { $Queue.Add($key,$values) }
        }
        for($j=0;$j -lt $cols;$j++){
            if ($Editable -and $n -gt 2 -and $j -in 4,5,6,8,9,10,11) {continue}
            if (![string]::Equals([string]$values[$j],[string]$original[$j],[StringComparison]::Ordinal)) {throw 'Original workbook fact changed.'}
        }
    }
    if ($n -ne $rows -or $expected.Count) { throw 'Missing workbook rows.' }
}
function ConvertTo-ReviewDecision($Values,$Question,$RunDate) {
    $status,$answer,$source,$date,$note,$kind,$reference=@($Values[5,4,8,6,10,11,9] | ForEach-Object {
        $v=([string]$_).Trim()
        if ($v.Length -gt 500 -or $v -match '(?m)^\s*[=+@\-]|(?![\r\n\u200c])[\p{Cc}\p{Cf}]|_x[0-9a-f]{4}_') {throw 'Invalid input text.'}
        $v
    })
    if ($status -cnotin $script:choices[6] -or ($kind -and $kind -cnotin $script:choices[12]) -or $reference.Length -gt 120) {throw 'Invalid status or disposition.'}
    $blocked=$kind -cin $script:dispute,'Changed circumstances'
    if ($status -ceq 'Confirmed') {
        if ($answer -cnotin $script:choices[5] -or $source -cnotin $script:choices[9] -or !$reference -or $note.Length -lt 3 -or
            (!$blocked -and $kind -cne 'Run period')) { throw 'Confirmation requires an answer and run-period evidence.' }
        if ($Question.Rule -ceq 'CaMembership' -and !$blocked -and $source -cnotin 'Administrator','Service record') {
            throw 'An administrator or service record must verify membership at the audit date.'
        }
        $when=[datetime]::ParseExact($date,'yyyy-MM-dd',[cultureinfo]::InvariantCulture)
        if ($when -lt $RunDate -or $when -gt [datetime]::Today) { throw 'Verification date outside the submission window.' }
    } else {
        if ($answer -or $source -or $date -or $reference) {throw 'Only a confirmation accepts evidence and an answer.'}
        if ($status -ceq 'Needs more evidence' -and !$note) {throw 'Give a reason for missing evidence.'}
        if (!$blocked -and (($status -ceq 'Not applicable' -and $kind -cne 'Duplicate follow-up') -or
            ($status -cne 'Not applicable' -and $kind))) {throw 'Unexpected disposition.'}
    }
    $effect=if ($blocked) {'Reconcile'} elseif ($status -ceq 'Confirmed') {$Question[$answer]}
        elseif ($status -ceq 'Not applicable') {'CloseTask'} else {'Open'}
    [ordered]@{
        QuestionKey=$Question.QuestionKey;Version=$Question.Version;Scope=$Values[0];Question=$Question.Question
        Status=$status;Answer=$answer;Source=$source;Verified=$date;Note=$note;Disposition=$kind;Reference=$reference
        Effect=$effect;OccurrenceKeys=@($Question.Links.OccurrenceKey)
    }
}

function Read-LoaReviewDecisions {
    <# .SYNOPSIS
    Validate a closed XLSX against the original private run and return a private submission for later decision checks.
    #>
    param([Parameter(Mandatory)][string]$Workbook,[Parameter(Mandatory)]$Manifest,[Parameter(Mandatory)][int]$Revision)
    $ErrorActionPreference='Stop'
    $model=Get-ReviewSheetModel $Manifest $Revision
    if (!$model.Sheets.Count) { throw 'No review questions for this run.' }
    $stream=[IO.File]::Open($Workbook,'Open','Read','None')
    try {
        if ($stream.Length -gt 16MB -or $stream.Length -lt 1) {throw 'Workbook size is invalid.'}
        $bytes=[byte[]]::new($stream.Length)
        $stream.ReadExactly($bytes,0,$bytes.Length)
    } finally { $stream.Dispose() }
    $answers=Read-ReviewPackage $bytes $model.Sheets
    $decisions=@(foreach($q in $model.Projection.Questions) {
        ConvertTo-ReviewDecision $answers[$q.QuestionKey] $q $model.RunDate
    })
    # Disputes can occur at any status. Report them separately from the status totals.
    $progress=[ordered]@{Questions=$decisions.Count;Confirmed=0;Pending=0;NeedsEvidence=0;NotApplicable=0;Disputed=0;Reconcile=0}
    foreach ($decision in $decisions) {
        switch ($decision.Status) {
            'Confirmed' { $progress.Confirmed++ }
            'Pending' { $progress.Pending++ }
            'Needs more evidence' { $progress.NeedsEvidence++ }
            'Not applicable' { $progress.NotApplicable++ }
        }
        if ($decision.Disposition -eq $script:dispute) { $progress.Disputed++ }
        if ($decision.Effect -eq 'Reconcile') { $progress.Reconcile++ }
    }
    [ordered]@{
        Progress=$progress
        RunKey=$Manifest.RunKey;ParentRevision=$Revision;ManifestHash=$model.Digest
        WorkbookHash=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes))
        Operator=[Security.Principal.WindowsIdentity]::GetCurrent().Name;SubmittedUtc=[datetime]::UtcNow.ToString('o')
        Decisions=$decisions;Answered=$progress.Confirmed
        Resolved=0;Reconcile=($decisions.Effect -contains 'Reconcile')
    }
}
Export-ModuleMember -Function Export-LoaReviewWorkbook,Read-LoaReviewDecisions
