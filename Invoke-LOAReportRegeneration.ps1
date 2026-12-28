#Requires -Version 7.7
<#
.SYNOPSIS
  Render a matching archived run without connecting to a tenant.
.DESCRIPTION
  Reproduce preserves the recorded plan. Reassess maps the archived findings
  through today's remediation engine. Neither mode runs license detection.
  PresentationFolder can supply previously reviewed wording for older CSVs.
.EXAMPLE
  ./Invoke-LOAReportRegeneration.ps1 -Mode Reproduce -SourceFolder D:\Audit\Original -RunStamp 20261223_120000 -ConsultantReviewFolder D:\Private\RunKey -Destination D:\Reviewed -ValidateReviewOnly
  Supply the actual Standard archive and private run directory. Close Excel first.
  Remove -ValidateReviewOnly to apply. Keep all revisions at the same destination
  on the private run's volume. Share only the five files in the new Reviewed folder.
.NOTES
  Edit the refreshed workbook for subsequent decisions. To reopen a confirmation,
  clear its answer and evidence, set Pending and pass -SupersedeRevision with the
  current revision and -CorrectionReason with a private explanation. Withdraw
  previously distributed copies manually. A material dispute needs reassessment.
  Restricted means no answers were applied. Clear the restricted answer and its
  evidence, set Pending and validate again. An existing dispute, including one
  recorded by an earlier release, continues to block publication for that run.
  Keep the original and restricted history together under engagement retention
  rules. At disposal include private work folders, receipts, copies and backups.
  Keep the latest output intact with its original permissions. Share copies.
  After interruption, retry unchanged. If a failure record reports a changed
  workbook, preserve edits privately and restore submitted.xlsx from work-<Id>
  matching pending.json. Retry before reapplying edits to the refreshed workbook.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$SourceFolder,
    [Parameter(Mandatory)][ValidatePattern('^\d{8}_\d{6}$')][string]$RunStamp,
    [ValidateSet('Reproduce','Reassess')][string]$Mode='Reproduce',
    [string]$PresentationFolder,
    [string]$ConsultantReviewFolder,
    [switch]$ValidateReviewOnly,
    [int]$SupersedeRevision=-1,
    [string]$CorrectionReason,
    [string]$Destination,
    [ValidateSet('Classic','Current')][string]$WordStyle='Classic',
    [ValidateSet('Standard','Secure')][string]$OutputProfile='Standard'
)
$ErrorActionPreference='Stop'
$applying=$PSBoundParameters.ContainsKey('ConsultantReviewFolder') -or $ValidateReviewOnly -or $PSBoundParameters.ContainsKey('SupersedeRevision') -or $PSBoundParameters.ContainsKey('CorrectionReason')
# Render in an isolated child scope on every pass, including ordinary Reproduce.
$renderArchive={
param($SourceFolder,$Destination,$Context)
$projection=@{}
if ($Context) {
    $WordStyle=$Context.Style
    if ($Context.Resolved) { $projection=@{Run=$Context.Manifest;Resolved=$Context.Resolved} }
}
if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') { $OutputProfile='Secure' }
foreach ($module in 'Helpers','RemediationEngine','TagDisplay','AssessmentText','RemediationText','ExcelWriter','ReportSnapshot') {
    Import-Module "$PSScriptRoot/modules/$module.psm1" -DisableNameChecking
}
$null=Initialize-SkuData -ScriptRoot $PSScriptRoot -WarningAction SilentlyContinue
$shared=$Mode -eq 'Reproduce' -and !$PresentationFolder
if ($shared) {
    Import-Module "$PSScriptRoot/modules/ReportReproduce.psm1" -DisableNameChecking -ErrorAction Stop
    $archive=Read-LoaReproduceArchive -SourceFolder $SourceFolder -RunStamp $RunStamp
    if (!$Destination) { $Destination=Join-Path $SourceFolder "regenerated/$RunStamp" }
    $view=New-LoaReproduceStage -Archive $archive -Projection $projection -WordStyle $WordStyle
    $snapshot=$view.Snapshot
    $accountRows=$view.Rows
    $reviewCounts=$view.Counts
    $plan=$snapshot.Plan
    $f=$snapshot.Facts
    $ic=[cultureinfo]::InvariantCulture
    $period=$archive.Period
    $tenant=$archive.Tenant
    $hashes=$archive.Hashes
    $paths=$archive.Paths
} else {
$base=(Get-Item -LiteralPath $SourceFolder).FullName
if (!$Destination) { $Destination=Join-Path $base "regenerated/$RunStamp" }
$stamp=[datetime]::ParseExact($RunStamp,'yyyyMMdd_HHmmss',[cultureinfo]::InvariantCulture)
$hashes=@{}
$paths=@{}
function Get-ArchiveSource([string]$Type,[string]$Ext='csv',[switch]$Optional,[switch]$Presentation) {
    $directory=if ($Presentation) { $PresentationFolder } else { $base }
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
function ConvertTo-ArchiveNumber($Number) {
    ([decimal]$Number).ToString('0.00####',[cultureinfo]::InvariantCulture)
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
if ($PresentationFolder) {
    $heat=Get-ArchiveSource OptimizationHeatmap html -Presentation
    $profiles=Read-LoaEmbeddedData (Get-Content -LiteralPath $heat -Raw) USERS
    $display=Get-LoaVerifiedHeatmapIndex $profiles $accountIndex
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
$reviewCounts=$null
if ($Mode -eq 'Reproduce') {
    $plan=Read-ArchivePlan (Get-ArchiveSource RemediationPlan html)
    if (!$PresentationFolder -and !$plan['AssessmentTextMode']) {
        $plan = ConvertTo-LoaRemediationDisplayPlan -Plan $plan
    }
    if ($PresentationFolder) {
        $review=Read-ArchivePlan (Get-ArchiveSource RemediationPlan html -Presentation)
        $plan=Get-LoaOrderedReportPlan $plan -ForMatching
        $review=Get-LoaOrderedReportPlan $review -ForMatching
        if ((Get-LoaPlanSignature $plan) -ne (Get-LoaPlanSignature $review)) { throw 'Wording source changes package scope, financial amounts or effort.' }
        # Only the approved text may cross from the presentation source.
        $packages=@(Get-LoaReportPackage $plan)
        $approved=@(Get-LoaReportPackage $review)
        for ($i=0; $i -lt $packages.Count; $i++) {
            $p=$packages[$i]
            $d=$approved[$i].Display
            if (!$d.Title) { throw 'Missing approved package text.' }
            $p | Add-Member NoteProperty Display $d -Force
            $p.Prerequisites=$d.Checks
            $p.VerificationQuestion=$d.Question
        }
        $plan.AssessmentTextMode='Reviewed'
    }
    $view=New-LoaReproductionView -Rows $accountRows -Plan $plan @projection
    $accountRows=$view.Rows
    $plan=$view.Plan
    $reviewCounts=$view.Counts
} else {
    $actions=Import-RemediationActions -Path "$PSScriptRoot/remediation/RemediationActions.json"
    $config=Get-EngagementConfig -ScriptRoot $PSScriptRoot
    # Current catalogue prices cannot reconstruct a historical target comparison.
    $plan=Build-RemediationPlan -UserRows $accountRows -SkuRows $skuRows -ActionData $actions -Config $config -IncludePresentation
    $plan=ConvertTo-LoaRemediationDisplayPlan -Plan $plan
    $plan.TargetLicense=$null
}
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
    if ($Mode -eq 'Reassess') {
        if ($row.Tier -eq 'Pool' -or $row.Tier -eq 'Capacity') { continue }
        if ($row.Tier -eq 'Overview' -and $row.Category -eq 'Total Annual M365 Spend') { $row.'Annual Amount (EUR)'=ConvertTo-ArchiveNumber $f.Spend }
        if ($row.Tier -eq 'Overview' -and $row.Category -eq 'Estimated Optimization Potential') { $row.'Annual Amount (EUR)'=ConvertTo-ArchiveNumber $f.Potential }
        if ($row.'Pct of Spend' -match '^[\d,.]+%$' -and $row.'Annual Amount (EUR)' -and $f.Spend -gt 0) {
            $row.'Pct of Spend'=((ConvertTo-LoaReportMoney $row.'Annual Amount (EUR)')*100/$f.Spend).ToString('0.0',$ic)+'%'
        }
    }
    $row
})
function New-ArchiveSummaryRow($Tier,$Label,$Count,$Amount) {
    [pscustomobject]@{Tier=$Tier;Category=$Label;Users=$Count;'Annual Amount (EUR)'=$Amount;'Pct of Spend'=''}
}
if ($Mode -eq 'Reassess') {
    foreach ($p in $plan.Phases.Packages) {
        if ($p.Tags -notcontains 'UNASSIGNED_POOL') { continue }
        foreach ($u in $p.Users) {
            $inv=$skuRows.Where({$_.SkuPartNumber -eq $u.UPN})[0]
            $seats=Get-LoaPaidPool -InventoryRow $inv
            $suffix=if ($seats.NotCounted) { " paid, $($seats.Available) unassigned in all" } else { '' }
            $reportRows+=New-ArchiveSummaryRow Pool "$($u.Name) ($($seats.PaidAvailable)/$($inv.Total) unassigned$suffix)" $seats.PaidAvailable (ConvertTo-ArchiveNumber $u.SavingsEUR)
        }
    }
    if ($f.PoolProducts) { $reportRows+=New-ArchiveSummaryRow Pool 'POOL WASTE TOTAL' '' (ConvertTo-ArchiveNumber $f.Pool) }
    foreach ($item in $snapshot.Inventory) {
        if ($item.Available -gt $item.Included) { $reportRows+=New-ArchiveSummaryRow Capacity "$($item.License) — $($item.Evidence)" ($item.Available-$item.Included) '' }
    }
}
$reportRows+=New-ArchiveSummaryRow 'Reporting' $snapshot.Public.Label '' ''
foreach ($note in $snapshot.Public.Notes) { $reportRows+=New-ArchiveSummaryRow 'Disclosure' $note.Notice $note.Available '' }
}

if ($Context) {
    $Context.Snapshot=$snapshot
    $Context.Rows=$accountRows
    $Context.Counts=$reviewCounts
    if ($Context.CheckOnly) { return }
}
$attempt=[guid]::NewGuid().ToString('N').Substring(0,10)
$root=(New-Item -ItemType Directory -Force -Path $Destination).FullName
$stage=(New-Item -ItemType Directory -Path (Join-Path $root ".working-$attempt")).FullName
$publish=(New-Item -ItemType Directory -Path (Join-Path $stage 'reports')).FullName
function Get-StageFile($Name,$Extension) { Join-Path $stage "M365_$($Name)_$RunStamp.$Extension" }
$csv=Get-StageFile LicenseOptimization csv
$exec=Get-StageFile ExecutiveSummary csv
$txt=Get-StageFile OptimizationSummary txt
$book=Get-StageFile LicenseOptimization xlsx
$previousProfile=$env:LOA_OUTPUT_PROFILE
$env:LOA_OUTPUT_PROFILE=$OutputProfile
$failed=$false
try {
if ($shared) {
    Write-LoaReproduceFiles -Archive $archive -View $view -Stage $stage
} else {
$accountRows | Export-Csv -LiteralPath $csv -Encoding utf8BOM
$reportRows | Export-Csv -LiteralPath $exec -Encoding utf8BOM
foreach ($src in $inventoryFile,$textFile,$groupFile,$serviceFile,$trendFile) {
    if ($src) { Copy-Item -LiteralPath $src -Destination $stage }
}
}
$common=@{OutputFolder=$stage;ReportSnapshot=$snapshot;ErrorAction='Stop'}
$remArgs=@{ReportCsv=$csv;AssessmentTextMode='Reviewed'}
Write-Verbose 'Rendering the reconciled HTML pair'
& "$PSScriptRoot/postprocess/M365-Heatmap.ps1" @common -ReportCsv $csv -SummaryCsv $exec -ReportPeriod $period
& "$PSScriptRoot/postprocess/M365-RemediationPlan.ps1" @common @remArgs -TenantName $tenant
if ($OutputProfile -eq 'Standard') {
    $summaryInput=Get-Item -LiteralPath $txt -Force -ErrorAction Stop
    if ($summaryInput -isnot [IO.FileInfo] -or $summaryInput.LinkType -or
        ($summaryInput.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'Expected a regular staged summary.'
    }
    & "$PSScriptRoot/postprocess/M365-AssessmentDoc.ps1" @common -SummaryFile $txt -CustomerName $tenant
    & "$PSScriptRoot/postprocess/M365-RemediationDoc.ps1" @common @remArgs -CustomerName $tenant
}
Write-Verbose 'Building account workbooks'
if (!$shared) {
$excel=@{UserRows=$accountRows;SummaryRows=$reportRows;SkuInventoryCsvPath=$inventoryFile;OutputFolder=$stage;Timestamp=$RunStamp}
if ($groupFile) { $excel.GroupLicensingCsvPath=$groupFile }
if ($serviceFile) { $excel.ServicePlanCsvPath=$serviceFile }
Export-LicenseOptimizationXlsx @excel | Out-Null
}
& "$PSScriptRoot/postprocess/M365-SummaryXLS.ps1" @common -SourceXlsx $book
Import-Module ImportExcel -DisableNameChecking
if ($OutputProfile -eq 'Standard') {
    $package=Open-ExcelPackage -Path $book
    try { Add-LoaReportWorkbookView $package $snapshot -Detailed; $package.Save() } finally { $package.Dispose() }
    # The archived TXT is input for narrative sections, never a reassessed financial output.
    $lines=@(
        $snapshot.Public.Label
        "Accounts assessed · $($f.Accounts)"
        "Annual expenditure · $(Format-LoaReportEuro $f.Spend)"
        "Potential annual savings · $(Format-LoaReportEuro $f.Potential) ($($f.Percent.ToString('0.0',$ic))%)"
        "Assigned licenses · $(Format-LoaReportEuro $f.Assigned)"
        "Unassigned licenses · $(Format-LoaReportEuro $f.Pool)"
        if ($null -ne $f.Compliance) { "Separate annual compliance costs · $(Format-LoaReportEuro $f.Compliance)" }
        if ($snapshot.Public.Notes.Count) { ''; $snapshot.Public.Heading; foreach ($note in $snapshot.Public.Notes) { $note.Notice } }
        ''
        'Assessments by category'
        foreach ($t in $snapshot.Tiles) {
            if ($t.users -and $t.kind -ne 'tenant') {
                $m=if (!$t.countOnly) { " · $(Format-LoaReportEuro ($t.savingsExact+$t.complianceSavings))" }
                "$($t.base) · $($t.users) accounts$m"
            }
        }
        ''
        'Unassigned licenses included in the estimate'
        foreach ($product in $snapshot.PoolRows) { "$($product.sku) · $($product.unassigned) · $(Format-LoaReportEuro $product.waste)" }
        ''
        'Remediation by phase'
        foreach ($phase in $plan.Phases) {
            "Phase $($phase.Number)"
            foreach ($packageRow in $phase.Packages) {
                $title=if ($packageRow.Display.Title) { $packageRow.Display.Title } else { $packageRow.Action }
                "$title · $(Format-LoaReportEuro $packageRow.SavingsEUR)"
            }
        }
        'Compliance'
        foreach ($packageRow in $plan.ComplianceLane) {
            $title=if ($packageRow.Display.Title) { $packageRow.Display.Title } else { $packageRow.Action }
            "$title · $(Format-LoaReportEuro $packageRow.ComplianceCostEUR)"
        }
    )
}

$secure=$OutputProfile -eq 'Secure'
$files=Assert-LoaReportSet -Snapshot $snapshot -Folder $stage -Secure:$secure
foreach ($key in $paths.Keys) {
    if ((Get-FileHash -LiteralPath $paths[$key]).Hash -ne $hashes[$key]) { throw 'Input changed during regeneration. No set was published.' }
}
$receipts=@{}
foreach ($key in $files.Keys) {
    $source=$files[$key]
    $target=Join-Path $publish ("M365_$($key)_$RunStamp"+[IO.Path]::GetExtension($source))
    Invoke-LoaFileRetry { param($from,$to) [IO.File]::Move($from,$to) } $source $target
    $receipts[[IO.Path]::GetFileName($target)]=(Get-FileHash -LiteralPath $target).Hash
}
if (!$secure) {
    $support=(New-Item -ItemType Directory -Path (Join-Path $publish 'Supporting')).FullName
    # The copied narrative can inherit the private archive's read-only attribute.
    # Keep it as input only. Write the new summary once in the unpublished set.
    $leaf=[IO.Path]::GetFileName($txt)
    $summaryOutput=Join-Path $support $leaf
    $stream=[IO.File]::Open($summaryOutput,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try {
        $writer=[IO.StreamWriter]::new($stream,[Text.UTF8Encoding]::new($true))
        try { foreach ($line in $lines) { $writer.WriteLine([string]$line) } }
        finally { $writer.Dispose() }
    } finally { $stream.Dispose() }
    $receipts["Supporting/$leaf"]=(Get-FileHash -LiteralPath $summaryOutput).Hash
    foreach ($path in $exec,$book) {
        $leaf=[IO.Path]::GetFileName($path)
        Invoke-LoaFileRetry { param($from,$to) [IO.File]::Move($from,$to) } $path (Join-Path $support $leaf)
        $receipts["Supporting/$leaf"]=(Get-FileHash -LiteralPath (Join-Path $support $leaf)).Hash
    }
    $checks=(New-Item -ItemType Directory -Path (Join-Path $publish 'Validation')).FullName
    $verdict=if ($snapshot.Public.Notes.Count) { 'Passed with advisory' } else { 'Passed' }
    $receipt=[ordered]@{Status=$verdict;Facts=$f;SourceHashes=$hashes;OutputHashes=$receipts;PackageSignature=$snapshot.Signature
        SubscriptionEvidence=$snapshot.Public.Notes;Generated=(Get-Date).ToString('o');Engine=(Get-FileHash -LiteralPath "$PSScriptRoot/modules/RemediationEngine.psm1").Hash}
    $receipt | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $checks Reconciliation.json) -Encoding utf8
    $original=ConvertTo-LoaReportMoney $snapshot.Original['Estimated Optimization Potential'].'Annual Amount (EUR)'
    $comparison=@"
<!doctype html><html lang="en"><meta charset="utf-8"><title>LOA reconciliation</title>
<style>body{margin:5% auto;padding:24px;max-width:820px;background:#1c2342;color:#edf2ff;font:16px/1.6 Segoe UI,sans-serif}h2{color:#74dfcf}td,th{padding:10px 24px;text-align:left;border-bottom:1px solid #495276}table{width:100%}</style>
<h1>Report reconciliation</h1><p>$($snapshot.Public.Label)</p><h2>$verdict</h2>
<table><tr><th>Annual measure</th><th>Original</th><th>Selected set</th></tr>
<tr><td>Unassigned licenses</td><td>$(Format-LoaReportEuro $snapshot.OriginalPool)</td><td>$(Format-LoaReportEuro $f.Pool)</td></tr>
<tr><td>Estimated savings</td><td>$(Format-LoaReportEuro $original)</td><td>$(Format-LoaReportEuro $f.Potential)</td></tr></table>
<p>$($f.Accounts) accounts assessed · $($f.ActionAccounts) with actions · $($f.Packages) packages</p>
$($snapshot.Html)<p>Exact amounts and file checksums are recorded in Reconciliation.json.</p></html>
"@
    $comparison | Set-Content -LiteralPath (Join-Path $checks AssessmentComparison.html) -Encoding utf8
}
$label=if ($Mode -eq 'Reproduce') {'Reproduced'} else {'Reassessed'}
$final=Join-Path $root $label
if (Test-Path -LiteralPath $final) { $final+="-"+$attempt }
Invoke-LoaFileRetry { param($from,$to) [IO.Directory]::Move($from,$to) } $publish $final
if ($Context) { $Context.Output=$final }
else { Write-Host "Validated $Mode reports in $final" }

} catch {
    $failed=$true
    throw
} finally {
    $env:LOA_OUTPUT_PROFILE=$previousProfile
    # Only the private, newly-created workspace of this attempt can be cleared.
    if ([IO.Path]::GetFullPath($stage) -eq [IO.Path]::Combine($root,".working-$attempt") -and
        $null -eq (Get-Item -LiteralPath $stage).LinkType) {
        try {
            Invoke-LoaFileRetry { param($folder) Remove-Item -LiteralPath $folder -Recurse -Force -ErrorAction Stop } $stage
        } catch {
            # The error that stopped the run is the one to report; a second error here would replace it.
            if (!$failed) { throw }
            Write-Warning "Could not delete the working folder '$stage' ($($_.Exception.Message)); delete it by hand."
        }
    }
}
}
if (!$applying) {
    & $renderArchive $SourceFolder $Destination
    return
}
try {
    if (!$ConsultantReviewFolder -or !$Destination -or $Mode -ne 'Reproduce' -or
        $PSBoundParameters.ContainsKey('PresentationFolder') -or $env:LOA_RUNTIME_HOST -or
        $env:LOA_OUTPUT_PROFILE -eq 'Secure' -or $OutputProfile -ne 'Standard') { throw 'Unsupported review mode.' }
    foreach ($module in 'ConsultantReview','ConsultantReviewWorkbook','ReportSnapshot') {
        Import-Module "$PSScriptRoot/modules/$module.psm1" -DisableNameChecking -ErrorAction Stop *> $null
    }
    Import-Module ImportExcel -ErrorAction Stop *> $null
    $binding=@{Folder=$ConsultantReviewFolder;Archive=$SourceFolder;RunKey=[IO.Path]::GetFileName([IO.Path]::TrimEndingDirectorySeparator($ConsultantReviewFolder))}
    $options=@{Preview=$ValidateReviewOnly;Reason=$CorrectionReason;Supersede=$SupersedeRevision}
    if ($PSBoundParameters.ContainsKey('WordStyle')) { $options.Style=$WordStyle }
    $result=Invoke-LoaReviewApply $binding $Destination $RunStamp $renderArchive @options 3>$null 4>$null 5>$null 6>$null
    Write-Output "Review $($result.Outcome). Revision $($result.Revision). Confirmed $($result.Confirmed). Open $($result.Open). Conflicts $($result.Conflicts)."
    if ($result.Target) { Write-Output "Customer reports in $($result.Target)" }
    if ($result.Outcome -eq 'Restricted') {
        Write-Output 'No answers were applied. For a restricted answer, clear the answer and evidence, set Pending and validate again.'
        exit 2
    }
    if ($result.Outcome -eq 'Reconcile') {
        Write-Output 'Resolve the dispute with a new assessment. Withdraw previously distributed reports manually.'
        exit 2
    }
    if ($ValidateReviewOnly) { Write-Output 'Validation only. Rendering and publication have not been tested.' }
    exit 0
} catch {
    Write-Output 'Review failed. Close Excel and check the original archive, current workbook, revision, local folders and rendering prerequisites. Check private failure records. For an interrupted apply, see Get-Help ./Invoke-LOAReportRegeneration.ps1 -Full. Retry with the same destination.'
    exit 1
}
