# The file-based adapter and MemoryV1 use the same validated, stamped source.
function Read-LoaReproduceArchive {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$SourceFolder,[Parameter(Mandatory)][ValidatePattern('^\d{8}_\d{6}$')][string]$RunStamp)
    $ErrorActionPreference='Stop'
$base=(Get-Item -LiteralPath $SourceFolder).FullName
$stamp=[datetime]::ParseExact($RunStamp,'yyyyMMdd_HHmmss',[cultureinfo]::InvariantCulture)
$hashes=@{}
$paths=@{}
function Get-ArchiveSource([string]$Type,[string]$Ext='csv',[switch]$Optional,[switch]$Presentation) {
    $directory=if ($Presentation) { $null } else { $base }
    $leaf="M365_$($Type)_$RunStamp.$Ext"
    $path=Join-Path $directory $leaf
    if (!(Test-Path -LiteralPath $path -PathType Leaf)) {
        if ($Optional) { return }
        throw "Cannot prepare this report set. Missing matching $leaf."
    }
    $key=if ($Presentation) { "wording/$leaf" } else { $leaf }
    $hashes[$key]=(Get-FileHash -LiteralPath $path).Hash
    $paths[$key]=$path
    $path
}
function Read-ArchivePlan($File) {
    $raw=Read-LoaEmbeddedData ([IO.File]::ReadAllText((Get-Item -LiteralPath $File).FullName)) REMPLAN
    $result=@{TargetLicense=$null}
    foreach ($k in 'Phases','ComplianceLane','Totals','Unplanned','TargetLicense','AssessmentTextMode') {
        if ($raw.PSObject.Properties[$k]) { $result[$k]=$raw.$k }
    }
    if (!$result.Phases -or !$result.Totals) { throw 'Archived plan is incomplete.' }
    $result
}
$accountFile=Get-ArchiveSource LicenseOptimization
$inventoryFile=Get-ArchiveSource SkuInventory
$summaryFile=Get-ArchiveSource ExecutiveSummary
$textFile=Get-ArchiveSource OptimizationSummary txt
$groupFile=Get-ArchiveSource LicenseGroups -Optional
$serviceFile=Get-ArchiveSource ServicePlanDetail -Optional
$trendFile=Get-ArchiveSource CopilotTrend -Optional
$accountRows=@(Import-Csv -LiteralPath $accountFile)
$skuRows=@(Import-Csv -LiteralPath $inventoryFile)
$trialProducts=Get-LoaTrialProductMap $skuRows
$summaryRows=@(Import-Csv -LiteralPath $summaryFile)
$tenant=(@($summaryRows | Where-Object { $_.Tier -eq 'Overview' -and $_.Category -eq 'Tenant' })[0]).Users
if (!$tenant) { throw 'The archived summary has no tenant.' }
if ($accountRows.Count -eq 0 -or $skuRows.Count -eq 0) { throw 'Missing archived account or inventory rows.' }
$text=Get-Content -LiteralPath $textFile -Raw
if ($text -match '(?im)^Tenant:\s*([^\r\n]+)' -and $Matches[1].Trim() -ne $tenant.Trim()) { throw 'Tenant mismatch between archived summaries.' }
if ($text -match '(?m)^(\d{4}-\d\d-\d\d)\s*$' -and $Matches[1] -ne $stamp.ToString('yyyy-MM-dd')) { throw 'Audit date mismatch.' }
$period=if ($text -match '(?im)^\s*Report Period:\s*(D(?:7|30|90|180))\s*$') { $Matches[1] } else { 'Unavailable' }
$byId=@{}
foreach ($r in $accountRows) {
    $id=$r.'User Principal Name'
    if (!$id -or $byId.ContainsKey($id)) { throw 'Missing or repeated account key.' }
    $byId[$id]=$r
    foreach ($key in 'Assessment','Assessment Category','Assessment Confidence','Assessment Tier') {
        $old=$key.Replace('Assessment','Recommendation')
        if (!$r.PSObject.Properties[$key] -and $r.PSObject.Properties[$old]) { $r | Add-Member NoteProperty $key $r.$old }
    }
}
# Establish membership from the archive before reading any replacement wording.
$accountIndex=Get-LoaReportAccountIndex $accountRows
$display=@{}
$originalHeat=Get-ArchiveSource OptimizationHeatmap html -Optional
if ($originalHeat) {
    $profiles=Read-LoaEmbeddedData (Get-Content -LiteralPath $originalHeat -Raw) USERS
    $display=Get-LoaVerifiedHeatmapIndex $profiles $accountIndex -OriginalArchive
    $accountIndex.DisplayIds=$display
}
foreach ($r in $accountRows) {
    $u=$display[$r.'User Principal Name']
    if (!$r.PSObject.Properties['Assessment Summary']) {
        $line=if ($u.AssessmentSummary) { $u.AssessmentSummary } elseif ($r.'Assessment Category' -eq 'No Findings') { 'The available data revealed no license issues for this account.' } else { '' }
        $r | Add-Member NoteProperty 'Assessment Summary' $line
    }
    if (!$r.PSObject.Properties['Assessment Details']) {
        $detail=if ($u.AssessmentDetails) { $u.AssessmentDetails } else { $r.Assessment }
        $r | Add-Member NoteProperty 'Assessment Details' $detail
    }
    Set-LoaReviewedEvidence $r $period $trialProducts
    if (!$r.'Assessment Summary' -and $r.'Assessment Details' -and $r.'All Tags') {
        # Old exports cannot reconstruct context that was never collected.
        # Retain the cards, without guessing a fresh account recommendation.
        $r.'Assessment Summary' = 'The archived findings describe the evidence available at the time of this assessment.'
    }
}
    $plan=Read-ArchivePlan (Get-ArchiveSource RemediationPlan html)
    if (!$plan['AssessmentTextMode']) {
        $plan = ConvertTo-LoaRemediationDisplayPlan -Plan $plan
    }
    @{Rows=$accountRows;Plan=$plan;Stamp=$RunStamp;Date=$stamp;Period=$period;Index=$accountIndex
      SkuRows=$skuRows;SummaryRows=$summaryRows;Hashes=$hashes;Paths=$paths;Tenant=$tenant
      Inventory=$inventoryFile;Text=$textFile;Group=$groupFile;Service=$serviceFile;Trend=$trendFile}
}

function New-LoaReproduceStage {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Archive,[hashtable]$Projection=@{},[string]$Stage,[string]$WordStyle='Classic')
    $ErrorActionPreference='Stop'
    $Mode='Reproduce'
    $accountRows=$Archive.Rows
    $plan=$Archive.Plan
    $RunStamp=$Archive.Stamp
    $stamp=$Archive.Date
    $period=$Archive.Period
    $accountIndex=$Archive.Index
    $skuRows=$Archive.SkuRows
    $summaryRows=$Archive.SummaryRows
    $hashes=$Archive.Hashes
    $view=New-LoaReproductionView -Rows $accountRows -Plan $plan @projection
    $accountRows=$view.Rows
    $plan=$view.Plan
    $reviewCounts=$view.Counts
Set-LoaDeadlineLabels $plan $stamp
$snapshot=New-LoaReportSnapshot $Mode $RunStamp $period $accountRows $skuRows $summaryRows $plan $hashes -ReviewCounts $reviewCounts
$snapshot.Html=Get-LoaReportNotice $snapshot.Public
$plan=$snapshot.Plan
$snapshot.Public.WordStyle=$WordStyle
$snapshot.DisplayIds=$accountIndex.DisplayIds
$snapshot.Prices=@{}
foreach ($r in $skuRows) {
    if ($r.'Pricing Known' -ne 'False' -and $r.'Monthly Unit Price (EUR)' -match '\d') {
        $snapshot.Prices[$r.SkuPartNumber]=ConvertTo-LoaReportMoney $r.'Monthly Unit Price (EUR)'
    }
}
$f=$snapshot.Facts
$ic=[cultureinfo]::InvariantCulture
$reportRows=@(foreach ($r in $summaryRows) {
    $row=$r.PSObject.Copy()
    $row
})
function New-ArchiveSummaryRow($Tier,$Label,$Count,$Amount) {
    [pscustomobject]@{Tier=$Tier;Category=$Label;Users=$Count;'Annual Amount (EUR)'=$Amount;'Pct of Spend'=''}
}
$reportRows+=New-ArchiveSummaryRow 'Reporting' $snapshot.Public.Label '' ''
foreach ($note in $snapshot.Public.Notes) { $reportRows+=New-ArchiveSummaryRow 'Disclosure' $note.Notice $note.Available '' }
    $result=@{Snapshot=$snapshot;Rows=$accountRows;Counts=$reviewCounts;ReportRows=$reportRows}
    if ($Stage) {
        Write-LoaReproduceFiles -Archive $Archive -View $result -Stage $Stage
    }
    $result
}

function Write-LoaReproduceFiles {
    param($Archive,$View,[string]$Stage)
    $ErrorActionPreference='Stop'
    $RunStamp=$Archive.Stamp
    $accountRows=$View.Rows
    $reportRows=$View.ReportRows
    $inventoryFile=$Archive.Inventory
    $textFile=$Archive.Text
    $groupFile=$Archive.Group
    $serviceFile=$Archive.Service
    $trendFile=$Archive.Trend
function Get-StageFile($Name,$Extension) { Join-Path $stage "M365_$($Name)_$RunStamp.$Extension" }
$csv=Get-StageFile LicenseOptimization csv
$exec=Get-StageFile ExecutiveSummary csv
$accountRows | Export-Csv -LiteralPath $csv -Encoding utf8BOM
$reportRows | Export-Csv -LiteralPath $exec -Encoding utf8BOM
foreach ($src in $inventoryFile,$textFile,$groupFile,$serviceFile,$trendFile) {
    if ($src) { Copy-Item -LiteralPath $src -Destination $stage }
}
$excel=@{UserRows=$accountRows;SummaryRows=$reportRows;SkuInventoryCsvPath=$inventoryFile;OutputFolder=$stage;Timestamp=$RunStamp}
if ($groupFile) { $excel.GroupLicensingCsvPath=$groupFile }
if ($serviceFile) { $excel.ServicePlanCsvPath=$serviceFile }
Export-LicenseOptimizationXlsx @excel | Out-Null
}
Export-ModuleMember -Function Read-LoaReproduceArchive,New-LoaReproduceStage,Write-LoaReproduceFiles