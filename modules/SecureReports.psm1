# Source-owned customer output policy. The Standard CLI does not invoke these functions.
function New-LoaSecureOutputContext {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$OutputFolder,[Parameter(Mandatory)][string]$ScriptRoot)
    if (-not (Get-Module -ListAvailable -Name ImportExcel)) {
        throw 'ImportExcel is required. Install it with: Install-Module ImportExcel -Scope CurrentUser'
    }
    Import-Module ImportExcel -ErrorAction Stop -DisableNameChecking
    foreach ($reportScript in @('M365-Heatmap.ps1','M365-SummaryXLS.ps1','M365-RemediationPlan.ps1')) {
        $exists = if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
            Test-LoaMemoryFile "postprocess/$reportScript"
        } else {
            Test-Path -LiteralPath (Join-Path $ScriptRoot "postprocess/$reportScript") -PathType Leaf
        }
        if (-not $exists) { throw "The distribution is incomplete: postprocess/$reportScript is missing." }
    }
    $root = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputFolder)
    $runId = '{0}_{1}' -f (Get-Date -Format 'yyyyMMdd_HHmmss'),([guid]::NewGuid().ToString('N').Substring(0,8))
    $runFolder = Join-Path $root $runId
    $working = Join-Path $runFolder 'working'
    $deliverables = Join-Path $runFolder 'deliverables'
    [void][IO.Directory]::CreateDirectory($working)
    [void][IO.Directory]::CreateDirectory($deliverables)
    return @{RunFolder=$runFolder;OutputFolder=$working;DeliverablesFolder=$deliverables;Errors=[Collections.Generic.List[string]]::new()}
}
function Invoke-LoaSecureRenderer {
    [CmdletBinding()]
    param([string]$Name,[string]$ScriptRoot,[hashtable]$Parameters)
    if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
        & (Get-LoaMemoryScript ('postprocess/'+$Name+'.ps1')) @Parameters
    } else {
        & (Join-Path $ScriptRoot ('postprocess/'+$Name+'.ps1')) @Parameters
    }
}
function Invoke-LoaSecureReports {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][hashtable]$Context,
        [Parameter(Mandatory)][string]$ScriptRoot,
        [Parameter(Mandatory)][string]$Timestamp,
        [Parameter(Mandatory)][string]$MainCsvPath,
        [string]$TenantDisplayName,
        [ValidateSet('D7','D30','D90','D180')][string]$ReportPeriod = 'D90',
        [switch]$NoHeatmap,
        [ValidateSet('Legacy','Reviewed')][string]$AssessmentTextMode = 'Legacy'
    )
    $working = $Context.OutputFolder
    $deliverables = $Context.DeliverablesFolder
    $snapshot=$Context['ReportSnapshot']
    $failedReports=[Collections.Generic.List[string]]::new()
    $viewArgs=@{}
    if ($snapshot) { $viewArgs.ReportSnapshot=$snapshot }
    if (-not $NoHeatmap) {
        try {
            Write-Verbose 'Generating heatmap dashboard ...'
            $heatmapPath = Join-Path $working "M365_OptimizationHeatmap_$Timestamp.html"
            $parameters = @{OutputFolder=$working;ReportCsv=$MainCsvPath;SummaryCsv=(Join-Path $working "M365_ExecutiveSummary_$Timestamp.csv");HtmlOutput=$heatmapPath;ReportPeriod=$ReportPeriod;ErrorAction='Stop'}
            $parameters+=$viewArgs
            Invoke-LoaSecureRenderer -Name 'M365-Heatmap' -ScriptRoot $ScriptRoot -Parameters $parameters | Out-Null
            if (-not (Test-Path -LiteralPath $heatmapPath -PathType Leaf) -or (Get-Item -LiteralPath $heatmapPath).Length -eq 0) {
                throw 'The heatmap generator did not produce a completed HTML file.'
            }
            if (!$snapshot) { Move-Item -LiteralPath $heatmapPath -Destination $deliverables -ErrorAction Stop }
            Write-Log 'Heatmap generated successfully'
        } catch {
            $failedReports.Add('OptimizationHeatmap')
        $Context.Errors.Add("Heatmap: $($_.Exception.Message)")
            Write-Log 'Heatmap generation failed' -Level WARN -ErrorRecord $_
            Write-Warning "Heatmap generation failed: $($_.Exception.Message)"
        }
    }
    try {
        Write-Verbose 'Generating customer-facing XLSX ...'
        $sourceWorkbook = Join-Path $working "M365_LicenseOptimization_$Timestamp.xlsx"
        if (-not (Test-Path -LiteralPath $sourceWorkbook -PathType Leaf)) {
            throw 'The detailed workbook was not generated; the customer workbook cannot be built.'
        }
        Invoke-LoaSecureRenderer -Name 'M365-SummaryXLS' -ScriptRoot $ScriptRoot -Parameters (@{OutputFolder=$working;SourceXlsx=$sourceWorkbook;ErrorAction='Stop'}+$viewArgs) | Out-Null
        $workbooks = @(Get-ChildItem -LiteralPath $working -Filter 'M365_LicenseAssessment_*.xlsx' -File)
        if ($workbooks.Count -ne 1 -or $workbooks[0].Length -eq 0) {
            throw 'The customer workbook generator did not produce exactly one completed workbook.'
        }
        if (!$snapshot) { Move-Item -LiteralPath $workbooks[0].FullName -Destination $deliverables -ErrorAction Stop }
        Write-Log 'Customer-facing XLSX generated successfully'
    } catch {
        $failedReports.Add('LicenseAssessment')
        $Context.Errors.Add("Customer Excel: $($_.Exception.Message)")
        Write-Log 'Customer-facing XLSX generation failed' -Level WARN -ErrorRecord $_
        Write-Warning "Customer-facing XLSX failed: $($_.Exception.Message)"
    }
    try {
        $planArgs = @{OutputFolder=$working;ReportCsv=$MainCsvPath;TenantName=$TenantDisplayName;ErrorAction='Stop'}
        if ($AssessmentTextMode -eq 'Reviewed') { $planArgs.AssessmentTextMode = $AssessmentTextMode }
        $planArgs+=$viewArgs
        Invoke-LoaSecureRenderer -Name 'M365-RemediationPlan' -ScriptRoot $ScriptRoot -Parameters $planArgs | Out-Null
        $remediationPath = Join-Path $working "M365_RemediationPlan_$Timestamp.html"
        if (-not (Test-Path -LiteralPath $remediationPath -PathType Leaf) -or (Get-Item -LiteralPath $remediationPath).Length -eq 0) {
            throw 'The remediation generator did not produce a completed HTML file.'
        }
        if (!$snapshot) { Move-Item -LiteralPath $remediationPath -Destination $deliverables -ErrorAction Stop }
        Write-Log 'Remediation dashboard generated successfully'
    } catch {
        $failedReports.Add('RemediationPlan')
        $Context.Errors.Add("Remediation HTML: $($_.Exception.Message)")
        Write-Log 'Remediation dashboard generation failed' -Level WARN -ErrorRecord $_
        Write-Warning "Remediation dashboard failed: $($_.Exception.Message)"
    }
    if ($snapshot) {
        try {
            $ready=Assert-LoaReportSet -Snapshot $snapshot -Folder $working -Secure -NoHeatmap:$NoHeatmap -FailedReports $failedReports.ToArray()
            foreach ($path in $ready.Values) {
                try { Move-Item -LiteralPath $path -Destination $deliverables -ErrorAction Stop }
                catch { $Context.Errors.Add("Could not publish $([IO.Path]::GetFileName($path)): $($_.Exception.Message)") }
            }
        } catch { $Context.Errors.Add("Report validation: $($_.Exception.Message)") }
    }
}
Export-ModuleMember -Function New-LoaSecureOutputContext,Invoke-LoaSecureReports

function Invoke-LoaSecureReviewRender {
    <# .SYNOPSIS
    Render a validated report set entirely inside an existing private stage.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Stage,[Parameter(Mandatory)]$Snapshot,
          [Parameter(Mandatory)][ValidatePattern('^\d{8}_\d{6}$')][string]$RunStamp)
    $ErrorActionPreference='Stop'
    $root=if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {$global:LoaMemoryRoot} else {Split-Path $PSScriptRoot -Parent}
    $csv=Join-Path $Stage "M365_LicenseOptimization_$RunStamp.csv"
    $exec=Join-Path $Stage "M365_ExecutiveSummary_$RunStamp.csv"
    $tenant=(@(Import-Csv -LiteralPath $exec|Where-Object {$_.Tier -eq 'Overview' -and $_.Category -eq 'Tenant'})[0]).Users
    $common=@{OutputFolder=$Stage;ReportSnapshot=$Snapshot;ErrorAction='Stop'}
    $null=Invoke-LoaSecureRenderer 'M365-Heatmap' $root ($common+@{ReportCsv=$csv;SummaryCsv=$exec;ReportPeriod=$Snapshot.Facts.Period})
    $null=Invoke-LoaSecureRenderer 'M365-RemediationPlan' $root ($common+@{ReportCsv=$csv;TenantName=$tenant;AssessmentTextMode='Reviewed'})
    $null=Invoke-LoaSecureRenderer 'M365-SummaryXLS' $root ($common+@{SourceXlsx=(Join-Path $Stage "M365_LicenseOptimization_$RunStamp.xlsx")})
    $files=Assert-LoaReportSet -Snapshot $Snapshot -Folder $Stage -Secure
    if ($files.Count -ne 3) { throw 'Incomplete Secure render.' }
    $files
}
Export-ModuleMember -Function Invoke-LoaSecureReviewRender
