function New-WorkbookWitness($Root,[switch]$Names,[string]$Label="Sample",[switch]$NoQuestions,[switch]$Premium,[switch]$Direct,[switch]$MissingActivity,[switch]$LongDetail) {
    $Root=(New-Item (Join-Path $Root ([guid]::NewGuid().ToString('N'))) -ItemType Directory).FullName
    $run=@{RunKey=[guid]::NewGuid().ToString('N');Schema=1;Stamp='20261220_100000';Profile='Standard'
        Settings=@{Period='D30';AssessmentTextMode='Reviewed'};Accounts=@();Failed=0;SourceGaps=@()}
    foreach ($row in 1,2) {
        $key="$row"*32
        $a=@{AccountKey=$key;Row=$row;RowHash='B'*64;DisplayReady=$true;Status='Reviewed'
            SummaryHash='C'*64;Findings=@();ScopeGaps=@()}
        # Two Plan 2 occurrences for one fact, and an independent phone question.
        foreach ($i in 1..(3-$row)) {
            $f=@{RunKey=$run.RunKey;AccountKey=$key;OccurrenceKey=("ef$row$i"*8)
                DisplayOrdinal=$i;Position=$i;DetailHash='D'*64;Winner=($i -eq 1)
                Confidence='Review';SourceComplete=$true
                Financial=@{AccountKey=$key;Savings=0;ComplianceCost=0;Tier=2}}
            if ($row -eq 1) {
                $f.Producer='245-SharePointMismatch.ps1'
                $f.Tag=$f.Branch='SPO_PLAN_MISMATCH'
                $f.Dimension='SharePoint'
                $f.Reason='Plan2Need'
                $f.Facts=@{ReportLoaded=$true;HasRow=$true;DesktopMeasured=$true;FileActivity=0}
            } elseif ($Premium) {
                $f.Producer='174-PowerBiPpuAccessReview.ps1'
                $f.Tag=$f.Branch='PBI_PPU_ACCESS_REVIEW'
                $f.Dimension='PowerBI'
                $f.Reason='PremiumAccess'
                $f.Facts=@{Days=27}
            } else {
                $f.Producer='105-TeamsPhone.ps1'
                $f.Tag=$f.Branch='TEAMS_PHONE'
                $f.Dimension='Voice'
                $f.Reason='PhoneRoute'
                $f.Facts=@{Live=$false;Calls=0;Direct=0;Days=30;NumberProtection=$false;ZeroMinute=$false}
            }
            $a.Findings+=$f
        }
        $run.Accounts+=$a
    }

    if ($MissingActivity) {
        $run.SourceGaps=@('PbiActivityData')
        $run.Accounts[0].ScopeGaps=@('EntraCAGeneral')
        foreach ($card in $run.Accounts[0].Findings) {
            $card.SourceComplete=$false
            $card.Facts.ReportLoaded=$false
            $card.Facts.FileActivity=$null
        }
    }
    $run.Settings.IncludeReviewNames=$Names.IsPresent
    $folder=Join-Path $Root $run.RunKey
    $archive=Join-Path $Root 'public'
    $mod=Get-Module ConsultantReview
    & $mod {param($p) New-LoaPrivateDirectory $p} $folder
    $null=New-Item $archive,"$folder/archive" -ItemType Directory
    foreach($pair in (& $mod { $script:required }).GetEnumerator()){
        Set-Content "$archive/M365_$($pair.Key)_$($run.Stamp).$($pair.Value)" 'Synthetic'
    }
    $rows=foreach($account in $run.Accounts){
        $parts=foreach($card in $account.Findings){
            if ($NoQuestions){$card.Reason='Unclassified'}
            $text=if ($MissingActivity -and $card.Reason -eq 'Plan2Need') {
                'The account shows zero SharePoint activity.'
            } elseif ($Direct -and $card.Reason -eq 'PremiumAccess') {
                'The activity log records Power BI use in a workspace that currently requires Premium Per User: private-canary. This account has Power BI Pro and no Premium Per User license. Tail private-canary.'
            } elseif ($card.Reason -eq 'PremiumAccess') {
                'The activity log records a report view whose underlying data model is currently in a Premium Per User workspace: private-canary. This account currently has Power BI Pro.'
            } elseif ($LongDetail) { 'Original detail '+('retained '*4100) }
            else { "Original detail $($card.Position)" }
            $card.DetailHash=Get-FixtureHash $text
            $text
        }
        [pscustomobject]@{'Display Name'=$Label;'User Principal Name'=('private'+[char]64+'invalid');'Assessment Details'=$parts -join ' | '}
    }
    $rows|Export-Csv "$archive/M365_LicenseOptimization_$($run.Stamp).csv"
    Copy-Item "$archive/*" "$folder/archive"
    $run.Files=& $mod {param($p,$s) Get-ReviewArchiveInventory $p $s} $archive $run.Stamp
    $json=$run|ConvertTo-Json -Depth 20
    [IO.File]::WriteAllText("$folder/manifest.json",$json)
    [IO.File]::WriteAllText("$folder/manifest.sha256",(Get-FixtureHash $json))
    @{Folder=$folder;Archive=$archive;RunKey=$run.RunKey}
}

function Get-FixtureHash($Text){
    [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($Text)))
}

function Edit-WitnessBook($Path,$Edit) {
    $book=[OfficeOpenXml.ExcelPackage]::new([IO.FileInfo]::new($Path))
    try {
        $q=$book.Workbook.Worksheets['Review queue']
        $links=$book.Workbook.Worksheets['Affected findings']
        & $Edit $q $links $book
        $book.Save()
    } finally { $book.Dispose() }
}
function Set-WitnessAnswer($Sheet,$Row,$Answer) {
    $values='Confirmed',$Answer,'Service owner','2026-12-20','Verified service requirement','Run period','Record 101'
    $columns=6,5,9,7,11,12,10
    for($i=0;$i -lt $values.Count;$i++){ $Sheet.Cells[$Row,$columns[$i]].Value=$values[$i] }
}
