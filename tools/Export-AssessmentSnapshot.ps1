# Worker invoked by Compare-AssessmentOutputs.ps1 in a fresh pwsh for each capture.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Root,
    [Parameter(Mandatory)][string]$Destination,
    [Parameter(Mandatory)][string]$ReferenceDate,
    [Parameter(Mandatory)][ValidateSet('Legacy','Reviewed')][string]$Mode
)

$ErrorActionPreference = 'Stop'
[cultureinfo]::CurrentCulture = 'en-US'
[cultureinfo]::CurrentUICulture = 'en-US'
Set-Location -LiteralPath $Root
. "$Root/tests/AssessmentCases.ps1"
. "$PSScriptRoot/AssessmentParity.ps1"
foreach ($name in 'Helpers','TargetLicense','RemediationEngine','OutputWriter') {
    Import-Module "$Root/modules/$name.psm1" -DisableNameChecking
}
if ($Mode -eq 'Reviewed') {
    Import-Module "$Root/modules/AssessmentText.psm1" -DisableNameChecking
}
$planOptions = @{}
if ($Mode -eq 'Reviewed' -and (Get-Command Build-RemediationPlan).Parameters.ContainsKey('IncludePresentation')) {
    $planOptions.IncludePresentation = $true
}
$coverage = [System.Collections.Generic.List[object]]::new()
$rows = [System.Collections.Generic.List[object]]::new()
$base = Join-Path (Split-Path $Destination) ([IO.Path]::GetFileNameWithoutExtension($Destination))
$presentationTime = [diagnostics.stopwatch]::new()
$actions = Import-RemediationActions -Path "$Root/remediation/RemediationActions.json"
$skuData = Initialize-SkuData -ScriptRoot $Root
$statuses = @{}
$elapsed = [diagnostics.stopwatch]::StartNew()
$count = 0

# The scenarios read UTC directly. Refuse captures spanning midnight, even for
# the synthetic grid (whose elapsed-day counts are supplied as fixture inputs).
if ([datetime]::UtcNow.ToString('yyyy-MM-dd') -ne $ReferenceDate) { throw 'Reference date changed before capture' }
Invoke-AssessmentGrid -IncludeAssessmentText:($Mode -eq 'Reviewed') | ForEach-Object {
    $case = $_
    $count++
    if ($case.ReportPeriod -ne 'D90') { throw "Unexpected period for $($case.CaseId)" }
    $row = $case.Row
    if ($Mode -eq 'Reviewed') {
        $presentationTime.Start()
        $status = Add-LoaAssessmentPresentation -Context $case.Context -Recommendations $case.Recommendations -Row $row -ReportPeriod $case.ReportPeriod
        if ($status -notin 'Reviewed','Partial','Legacy','NoFinding') { throw "Invalid status for $($case.CaseId)" }
        $statuses[$status]++
        $presentationTime.Stop()
        $findings = for ($i = 0; $i -lt $case.Recommendations.Count; $i++) {
            $rec = $case.Recommendations[$i]
            if (-not $rec.Tag) { continue }
            $item = Get-LoaFindingText -Context $case.Context -Recommendation $rec -Row $row -ReportPeriod $case.ReportPeriod -Ordinal $i
            [ordered]@{ Tag = $rec.Tag; VariantKeys = @($item.Variant.Keys | Sort-Object); Supported = $item.Supported }
        }
        $coverage.Add([ordered]@{ CaseId = $case.CaseId; Status = $status; Findings = @($findings) })
    }
    $rows.Add($row)
    # Each profile is an independent tenant hypothesis. Never group different
    # stacks of the same synthetic identity into one person.
    [pscustomobject]@{
        CaseId = $case.CaseId; Row = $row; Recommendations = $case.Recommendations
        Target = Build-TargetLicenseModel -UserRow $row -SkuData $skuData
        Plan = Build-RemediationPlan -UserRows @($row) -ActionData $actions -SkuData $skuData -WarningAction Stop @planOptions
    }
} | ConvertTo-AssessmentRecord | Set-Content -LiteralPath $Destination -Encoding utf8NoBOM
if ($count -ne 306) { throw "Expected 306 cases, got $count" }
$csv = Export-LicenseOptimizationCsv -Rows $rows.ToArray() -OutputFolder (Split-Path $Destination) -Timestamp (Split-Path $base -Leaf)
Rename-Item -LiteralPath $csv -NewName (Split-Path "$base.csv" -Leaf)
if ($Mode -eq 'Reviewed') {
    ConvertTo-Json -InputObject $coverage.ToArray() -Depth 8 | Set-Content -LiteralPath "$base-coverage.json"
}
[ordered]@{
    Mode = $Mode; Cases = $count; Statuses = $statuses
    PresentationMilliseconds = $presentationTime.ElapsedMilliseconds
    ElapsedMilliseconds = $elapsed.ElapsedMilliseconds
    PeakWorkingSetBytes = [diagnostics.process]::GetCurrentProcess().PeakWorkingSet64
    CsvBytes = (Get-Item -LiteralPath "$base.csv").Length
} | ConvertTo-Json | Set-Content -LiteralPath "$base-stats.json"
if ([datetime]::UtcNow.ToString('yyyy-MM-dd') -ne $ReferenceDate) { throw 'Reference date changed during capture' }
Write-Host "$Mode captured $count cases. Presentation statuses $($statuses | ConvertTo-Json -Compress)"
