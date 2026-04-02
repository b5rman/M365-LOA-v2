using module .\modules\Classes.psm1

<#
.SYNOPSIS
    M365-LOA v0.8 Orchestrator - modular license optimization audit.

.DESCRIPTION
    Thin orchestrator that imports modules and runs the audit pipeline.
    This replaces the monolithic M365-LOA.ps1 while producing identical output.

    Pipeline stages:
      1. Parameters & Init         (this file)
      2. Helpers & Static Data     (modules/Helpers.psm1)
      3. Connection & Auth         (modules/Connection.psm1) - FROZEN
      4. Graph Report Downloads    (modules/GraphCollection.psm1)
      5. Extended Data Collection  (modules/ExoCollection.psm1,
                                    modules/EntraCollection.psm1,
                                    modules/SkuInventory.psm1)
      6. Per-User Context Build    (modules/UserContext.psm1)
      7. Scenario Evaluation       (modules/ScenarioEngine.psm1)
      8. Output Generation         (modules/OutputWriter.psm1, modules/SummaryEngine.psm1)
      9. Post-processors           (M365-Heatmap.ps1, M365-SummaryXLS.ps1 - optional)

.PARAMETER OutputFolder
    Directory for output files. Defaults to script directory.
.PARAMETER ReportPeriod
    Graph usage report period: D7, D30, D90, D180. Default: D90.
.PARAMETER InactiveSignInDays
    Days without sign-in to flag as dormant. Default: 30.
.PARAMETER SkipEXO
    Skip Exchange Online data collection (no mailbox types, MDO, etc.).
.PARAMETER SkipCompliance
    Skip Security & Compliance posture collection (DLP, sensitivity labels, retention). Defaults to the value of -SkipEXO if not specified.
.PARAMETER VerboseLog
    Enable DEBUG-level logging for per-user/per-scenario tracing.
.PARAMETER NoHeatmap
    Skip automatic heatmap HTML generation after CSV export.
#>

#Requires -Version 5.1

[CmdletBinding()]
param(
    [string]$OutputFolder = (Join-Path $PSScriptRoot 'output'),
    [ValidateSet('D7','D30','D90','D180')]
    [string]$ReportPeriod = 'D90',
    [int]$InactiveSignInDays = 30,
    [switch]$SkipEXO,
    [switch]$SkipCompliance,
    [switch]$VerboseLog,
    [switch]$NoHeatmap,
    [string]$PriorReportPath
)

# ==============================================================================
# MODULE IMPORTS
# ==============================================================================
# using module .\modules\Classes.psm1 - moved to line 1 (PS requires it before all other statements)

Import-Module "$PSScriptRoot\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
Import-Module "$PSScriptRoot\modules\Helpers.psm1" -Force -DisableNameChecking
Import-Module "$PSScriptRoot\modules\Connection.psm1" -Force -DisableNameChecking
Import-Module "$PSScriptRoot\modules\GraphCollection.psm1" -Force -DisableNameChecking
Import-Module "$PSScriptRoot\modules\SkuInventory.psm1" -Force -DisableNameChecking
Import-Module "$PSScriptRoot\modules\ExoCollection.psm1" -Force -DisableNameChecking
Import-Module "$PSScriptRoot\modules\EntraCollection.psm1" -Force -DisableNameChecking
Import-Module "$PSScriptRoot\modules\UserContext.psm1" -Force -DisableNameChecking
Import-Module "$PSScriptRoot\modules\OutputWriter.psm1" -Force -DisableNameChecking
Import-Module "$PSScriptRoot\modules\SummaryEngine.psm1" -Force -DisableNameChecking
Import-Module "$PSScriptRoot\modules\ComplianceCollection.psm1" -Force -DisableNameChecking
Import-Module "$PSScriptRoot\modules\ExcelWriter.psm1"   -Force -DisableNameChecking

# ==============================================================================
# STAGE 1: INITIALIZATION
# ==============================================================================
$ts = Get-Date -Format 'yyyyMMdd_HHmmss'
$logFile = Initialize-LogFile -OutputFolder $OutputFolder -VerboseLog:$VerboseLog
Write-Log "Parameters: ReportPeriod=$ReportPeriod, InactiveSignInDays=$InactiveSignInDays, SkipEXO=$SkipEXO, VerboseLog=$VerboseLog"

Write-Host "`nM365-LOA v0.8 - License Optimization Audit" -ForegroundColor Cyan
Write-Host "===========================================" -ForegroundColor DarkGray

# -- Load SKU reference data --
$SkuData = Initialize-SkuData -ScriptRoot $PSScriptRoot
Write-Log "SKU data loaded: $($SkuData.FriendlyNames.Count) names, $($SkuData.MonthlyPrices.Count) prices, $($SkuData.SuiteIncludes.Count) suites"

# -- Load scenarios --
$LoadedScenarios = Import-Scenarios -Path "$PSScriptRoot\scenarios"
# Count sub-scenarios (unique tags/assessment paths) across all scenario files
$subScenarioCount = 0
foreach ($sf in Get-ChildItem "$PSScriptRoot\scenarios\*.ps1") {
    $subScenarioCount += @(Select-String -Path $sf.FullName -Pattern '\.Tag\s*=' -AllMatches | ForEach-Object { $_.Matches } | ForEach-Object { $_.Value }).Count
}
Write-Host "  Scenarios: $($LoadedScenarios.Count) loaded ($subScenarioCount sub-scenarios)" -ForegroundColor Gray

# ==============================================================================
# STAGE 2: AUTHENTICATION
# ==============================================================================

$ConnectionState = Connect-LOA -Params @{
    SkipEXO               = $SkipEXO
    NoExcel               = $false
    AutoInstallModules    = $false
    KeepHashedUPNs        = $false
    ClientId              = $null
    TenantId              = $null
    CertificateThumbprint = $null
    CertificatePath       = $null
    CertificatePassword   = $null
    ScriptRoot            = $PSScriptRoot
}
$tenantDisplayName = $ConnectionState.TenantDisplayName
Write-Log "Connected to tenant: $tenantDisplayName (EXO=$($ConnectionState.ExoConnected))"

# ==============================================================================
# STAGE 3: DATA COLLECTION
# ==============================================================================
$SkippedWarnings = [System.Collections.Generic.List[string]]::new()

# 3a. Graph reports (parallel download)
$Reports = Get-GraphReports -ReportPeriod $ReportPeriod -SkippedWarnings $SkippedWarnings
$Lookups = Build-ReportLookups -Reports $Reports

# 3b. SKU inventory, license maps, sign-in, Cloud PC
$SkuInventoryData = Get-TenantSkuInventory -SkuData $SkuData -ConnectionState $ConnectionState -SkippedWarnings $SkippedWarnings

# 3c. Exchange Online (mailbox types, MDO, holds, forwarding)
$ExoData = Get-ExoData -ExoConnected $ConnectionState.ExoConnected -SkipEXO:(-not $ConnectionState.ExoConnected) `
    -SkuInventoryData $SkuInventoryData -SkippedWarnings $SkippedWarnings

# 3d. Entra ID (users, admin roles, PIM, CA policies, Intune devices)
$EntraData = Get-EntraData -SkuInventoryData $SkuInventoryData -SkippedWarnings $SkippedWarnings

# 3e. Compliance posture (DLP policies, sensitivity labels, retention policies)
$skipComplianceEffective = if ($PSBoundParameters.ContainsKey('SkipCompliance')) { $SkipCompliance } else { $SkipEXO }
$ComplianceData = Get-CompliancePosture -ConnectionState $ConnectionState -SkipCompliance:$skipComplianceEffective

if ($SkippedWarnings.Count -gt 0) {
    Write-Log "Data collection completed with $($SkippedWarnings.Count) warning(s)" -Level WARN
}

# ==============================================================================
# STAGE 4: PER-USER ANALYSIS (Context Build -> Scenario Evaluation)
# ==============================================================================
# Merge UPNs from directory, active user report, and M365 app report (matches monolith)
$allUPNs = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
foreach ($k in $SkuInventoryData.AllUPNs) { [void]$allUPNs.Add($k) }
if ($Lookups.ActiveUser) { foreach ($k in $Lookups.ActiveUser.Keys) { [void]$allUPNs.Add($k) } }
if ($Lookups.M365App) { foreach ($k in $Lookups.M365App.Keys) { [void]$allUPNs.Add($k) } }
Write-Host "`n[9/12] Analyzing $($allUPNs.Count) users ..." -ForegroundColor Cyan
Write-Log "[9/12] Per-user analysis: $($allUPNs.Count) users, $($LoadedScenarios.Count) scenarios"

$Thresholds = @{
    ExchangeLow  = 50;  ExchangeHigh  = 500
    TeamsLow     = 20;  TeamsHigh     = 200
    OneDriveLow  = 10;  OneDriveHigh  = 100
    SharePointLow = 10; SharePointHigh = 100
    InactiveSignInDays = $InactiveSignInDays
}

# -- Tenant-level pre-computations for scenario context --
# TenantFamily detection (Enterprise/Business/Mixed)
$_hasEnterpriseSku = @($SkuInventoryData.SubscribedSkus | Where-Object { $_.SkuPartNumber -match 'SPE_E[35]|SPE_F|M365_F1|ENTERPRISEPACK|ENTERPRISEPREMIUM|ENTERPRISEWITHSCAL|STANDARDPACK|DESKLESSPACK|OFFICESUBSCRIPTION' -and $_.ConsumedUnits -gt 0 }).Count -gt 0
$_hasBusinessSku   = @($SkuInventoryData.SubscribedSkus | Where-Object { $_.SkuPartNumber -match '^SPB$|^O365_BUSINESS|^SMB_BUSINESS|^MICROSOFT_BUSINESS' -and $_.ConsumedUnits -gt 0 }).Count -gt 0
$_tenantFamily     = if ($_hasEnterpriseSku -and -not $_hasBusinessSku) { 'Enterprise' }
                     elseif ($_hasBusinessSku -and -not $_hasEnterpriseSku) { 'Business' }
                     else { 'Mixed' }

# Business-family seat cap tracking
$_bizFamilyConsumed = 0
foreach ($sku in $SkuInventoryData.SubscribedSkus) {
    if ($sku.SkuPartNumber -match '^SPB$|^O365_BUSINESS|^SMB_BUSINESS|^MICROSOFT_BUSINESS|^M365_BUSINESS' -and $sku.ConsumedUnits -gt 0) {
        $_bizFamilyConsumed += $sku.ConsumedUnits
    }
}
$_stdpackConsumed = @($SkuInventoryData.SubscribedSkus | Where-Object { $_.SkuPartNumber -eq 'STANDARDPACK' -and $_.ConsumedUnits -gt 0 } | ForEach-Object { $_.ConsumedUnits } | Measure-Object -Sum).Sum
$_speE3Consumed = @($SkuInventoryData.SubscribedSkus | Where-Object { $_.SkuPartNumber -eq 'SPE_E3' -and $_.ConsumedUnits -gt 0 } | ForEach-Object { $_.ConsumedUnits } | Measure-Object -Sum).Sum
$_appsEntConsumed = @($SkuInventoryData.SubscribedSkus | Where-Object { $_.SkuPartNumber -eq 'OFFICESUBSCRIPTION' -and $_.ConsumedUnits -gt 0 } | ForEach-Object { $_.ConsumedUnits } | Measure-Object -Sum).Sum

# Power BI Premium Capacity detection
$_hasPbiPremiumCapacity = $false
foreach ($sku in $SkuInventoryData.SubscribedSkus) {
    if ($sku.SkuPartNumber -match '^(PBI_PREMIUM|BI_AZURE_P|POWER_BI_PREMIUM)' -and $sku.CapabilityStatus -eq 'Enabled') {
        $_hasPbiPremiumCapacity = $true; break
    }
}

$TenantContext = @{
    SkuData         = $SkuData
    Lookups         = $Lookups
    ReportPeriod    = $ReportPeriod
    ExoConnected    = $ConnectionState.ExoConnected
    AvailableData   = @('ActivityData') + $(if ($SkuInventoryData.SignInDataLoaded) { @('SignInData') } else { @() })
    InactiveSignInDays = $InactiveSignInDays
    MdoCoverageChecked = ($ExoData.MdoCoverageChecked -eq $true)
    UserDisabledPlansMap = $SkuInventoryData.UserDisabledPlansMap
    # Tenant family & cross-family gates
    TenantFamily    = $_tenantFamily
    E1ToBasicEligible    = ($_stdpackConsumed -gt 0 -and ($_bizFamilyConsumed + $_stdpackConsumed) -le 250)
    E3ToBpEligible       = ($_speE3Consumed -gt 0 -and ($_bizFamilyConsumed + $_speE3Consumed) -le 250)
    AppsEntToBizEligible = ($_appsEntConsumed -gt 0 -and ($_bizFamilyConsumed + $_appsEntConsumed) -le 250)
    BusinessFamilySeatInfo = "$($_bizFamilyConsumed)/300"
    BusinessFamilyConsumed = $_bizFamilyConsumed
    # Power BI Premium Capacity
    HasPbiPremiumCapacity = $_hasPbiPremiumCapacity
    # B2B guest coverage
    B2bGuestsCovered = $SkuInventoryData.B2bGuestsCovered
    # Cloud PC data availability
    CloudPcUsageLoaded = $SkuInventoryData.CloudPcUsageLoaded
    LkpCloudPcUsageHours = $SkuInventoryData.LkpCloudPcUsageHours
    LkpCloudPcDaysSinceSignIn = $SkuInventoryData.LkpCloudPcDaysSinceSignIn
    # Intune device data
    ManagedDevicesLoaded = if ($EntraData.ManagedDevicesLoaded) { $true } else { $false }
    # Cloud Licensing data (trial/capacity/sync errors)
    CloudLicensingData   = $SkuInventoryData.CloudLicensingData
    CloudLicensingLoaded = if ($SkuInventoryData.CloudLicensingLoaded) { $true } else { $false }
    ClAssignmentErrors   = $SkuInventoryData.ClAssignmentErrors
    ClWaitingMembers     = $SkuInventoryData.ClWaitingMembers
    # Compliance posture (S&C collection)
    ComplianceData       = $ComplianceData
}

$userRows = [System.Collections.Generic.List[PSCustomObject]]::new()
$userCount = 0; $recCount = 0
$sw = [System.Diagnostics.Stopwatch]::StartNew()
$now = [datetime]::Now

foreach ($upn in $allUPNs) {
    $userCount++

    # Build context
    $ctx = Build-UserContext -UPN $upn -Lookups $Lookups -SkuInventoryData $SkuInventoryData `
        -EntraData $EntraData -ExoData $ExoData -SkuData $SkuData -Thresholds $Thresholds -Now $now
    if ($null -eq $ctx) { continue }

    # -- Per-user CA policy matching (P1 general + P2 risk-based) --
    $upnLower = $upn
    $caSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $matchedScopedCaPolicy = $false
    if ($EntraData.CaPoliciesIncludeAll) {
        foreach ($cp in @($EntraData.CaPoliciesIncludeAll)) {
            if (-not $cp.ExcludedUpns.Contains($upnLower)) { [void]$caSet.Add($cp.Name) }
        }
    }
    if ($EntraData.CaPoliciesScoped) {
        foreach ($cp in @($EntraData.CaPoliciesScoped)) {
            if ($cp.IncludedUpns.Contains($upnLower) -and -not $cp.ExcludedUpns.Contains($upnLower)) {
                [void]$caSet.Add($cp.Name); $matchedScopedCaPolicy = $true
            }
        }
    }
    $riskSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $matchedScopedRiskPolicy = $false
    if ($EntraData.RiskPoliciesIncludeAll) {
        foreach ($rp in @($EntraData.RiskPoliciesIncludeAll)) {
            if (-not $rp.ExcludedUpns.Contains($upnLower)) { [void]$riskSet.Add($rp.Name) }
        }
    }
    if ($EntraData.RiskPoliciesScoped) {
        foreach ($rp in @($EntraData.RiskPoliciesScoped)) {
            if ($rp.IncludedUpns.Contains($upnLower) -and -not $rp.ExcludedUpns.Contains($upnLower)) {
                [void]$riskSet.Add($rp.Name); $matchedScopedRiskPolicy = $true
            }
        }
    }
    $ctx.CaPolicies = if ($caSet.Count -gt 0) { ($caSet | Sort-Object) -join "; " } else { "" }
    $ctx.RiskPolicies = if ($riskSet.Count -gt 0) { ($riskSet | Sort-Object) -join "; " } else { "" }
    $ctx.MatchedScopedCaPolicy = $matchedScopedCaPolicy
    $ctx.MatchedScopedRiskPolicy = $matchedScopedRiskPolicy

    # -- Per-user MDO policy coverage --
    $mdoSrcsSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    if ($ExoData.MdoCoverageByUpn -and $ExoData.MdoCoverageByUpn.ContainsKey($upn)) {
        foreach ($s in $ExoData.MdoCoverageByUpn[$upn]) { [void]$mdoSrcsSet.Add($s) }
    }
    if ($ExoData.MdoAllTenantSources -and $ExoData.MdoAllTenantSources.Count -gt 0) {
        foreach ($s in $ExoData.MdoAllTenantSources) { [void]$mdoSrcsSet.Add($s) }
    }
    # Domain-based MDO coverage: if user has no per-mailbox MDO coverage,
    # check if their UPN domain falls within MDO policy scope
    if ($mdoSrcsSet.Count -eq 0 -and $ExoData.MdoPolicyDomains -and $ExoData.MdoPolicyDomains.Count -gt 0) {
        $userDomain = ($upn -split '@')[-1]
        if ($ExoData.MdoPolicyDomains.Contains($userDomain)) {
            [void]$mdoSrcsSet.Add("DomainScope:$userDomain")
        }
    }
    if ($mdoSrcsSet.Count -gt 0) {
        $srcs = @($mdoSrcsSet | Sort-Object)
        $ctx.MdoPolicyCoverage = $srcs -join "; "
        $ctx.MdoCoverageNonBuiltIn = (@($srcs | Where-Object { $_ -ne "BuiltInProtection" }).Count -gt 0)
        $mdoPolicyTypes = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($src in $srcs) {
            if ($src -match '^SafeLinks:')       { [void]$mdoPolicyTypes.Add("Safe Links") }
            elseif ($src -match '^SafeAttach:')   { [void]$mdoPolicyTypes.Add("Safe Attachments") }
            elseif ($src -match '^AntiPhish:')    { [void]$mdoPolicyTypes.Add("Anti-Phishing") }
            elseif ($src -eq 'BuiltInProtection') { [void]$mdoPolicyTypes.Add("Built-in Protection") }
            else                                  { [void]$mdoPolicyTypes.Add($src) }
        }
        $ctx.MdoPolicySummary = ($mdoPolicyTypes | Sort-Object) -join ", "
    }
    # Shared mailbox domain validation for MDO
    if ($ctx.IsSharedMailbox -and $ctx.MdoCoverageNonBuiltIn -and $ExoData.MdoPolicyDomains) {
        $userPrimarySmtp = if ($SkuInventoryData.LkpMailboxPrimarySmtp -and $SkuInventoryData.LkpMailboxPrimarySmtp.ContainsKey($upn)) { $SkuInventoryData.LkpMailboxPrimarySmtp[$upn] } else { $upn }
        $userSmtpDomain = ($userPrimarySmtp -split '@')[-1]
        if ($ExoData.MdoPolicyDomains.Count -gt 0) {
            $ctx.MdoSharedDomainOk = $ExoData.MdoPolicyDomains.Contains($userSmtpDomain)
        } else {
            $ctx.MdoSharedDomainOk = -not ($userSmtpDomain -like '*.onmicrosoft.com')
        }
        $upnDomain = ($upn -split '@')[-1]
        if ($upnDomain -ne $userSmtpDomain) {
            $ctx.MdoUpnNote = " Note: This mailbox's sign-in name uses the $upnDomain domain, but its primary email address (@$userSmtpDomain) is covered by MDO policies."
        }
    }

    # Evaluate scenarios
    $recommendations = Invoke-Scenarios -Scenarios $LoadedScenarios -Context $ctx -TenantContext $TenantContext
    $primaryCategory = Get-PrimaryCategory -Results $recommendations

    # Build output row
    $row = Build-UserRow -Context $ctx -Recommendations $recommendations `
        -PrimaryCategory $primaryCategory -SkuInventoryData $SkuInventoryData
    $userRows.Add($row)

    if ($recommendations.Count -gt 0) { $recCount += $recommendations.Count }

    # Progress indicator
    if ($userCount % 100 -eq 0) {
        Write-Host "    $userCount / $($allUPNs.Count) users processed ..." -ForegroundColor DarkGray
    }
}

$sw.Stop()
$elapsed = $sw.Elapsed.TotalSeconds
Write-Host "  $($userRows.Count) users analyzed ($recCount recommendations) in $([math]::Round($elapsed, 1))s" -ForegroundColor Green
Write-Log "[9/12] Per-user analysis complete: $($userRows.Count) users, $recCount recommendations, $([math]::Round($elapsed, 1))s"

# ==============================================================================
# STAGE 5: OUTPUT GENERATION
# ==============================================================================
Write-Host "`n[10/12] Generating output files ..." -ForegroundColor Cyan

# Sort rows to match monolith output order: findings first (by category then UPN), then No Findings/Unlicensed
$sortedRows = @($userRows | Sort-Object @{Expression={if ($_.'Recommendation Category' -in @('No Findings','Unlicensed')) {1} else {0}}},
                            'Recommendation Category', 'User Principal Name')
$userRows = [System.Collections.Generic.List[PSCustomObject]]::new([PSCustomObject[]]$sortedRows)

# 5a. Per-user CSV
$mainCsvPath = Export-LicenseOptimizationCsv -Rows $userRows -OutputFolder $OutputFolder -Timestamp $ts

# 5b. SKU Inventory CSV
if ($SkuInventoryData.SubscribedSkus) {
    Export-SkuInventoryCsv -SubscribedSkus $SkuInventoryData.SubscribedSkus `
        -SkuInventoryData $SkuInventoryData -OutputFolder $OutputFolder -Timestamp $ts
}

# 5c. License Groups CSV
if ($SkuInventoryData.GroupLicenseInventory -and $SkuInventoryData.GroupLicenseInventory.Count -gt 0) {
    Export-LicenseGroupsCsv -GroupInventory @($SkuInventoryData.GroupLicenseInventory) `
        -OutputFolder $OutputFolder -Timestamp $ts
}

# 5d. Service Plan Detail CSV
Export-ServicePlanDetailCsv -SkuInventoryData $SkuInventoryData -OutputFolder $OutputFolder -Timestamp $ts

# 5e. Executive Summary CSV
Write-Host "`n[11/12] Generating executive summary ..." -ForegroundColor Cyan
$summaryRows = Build-ExecutiveSummary -UserRows $userRows -SkuInventoryData $SkuInventoryData `
    -SubscribedSkus @($SkuInventoryData.SubscribedSkus) -TenantDisplayName $tenantDisplayName `
    -InactiveSignInDays $InactiveSignInDays
Export-ExecutiveSummaryCsv -SummaryRows $summaryRows -OutputFolder $OutputFolder -Timestamp $ts

# 5f. Optimization Summary Text (narrative for Assessment Doc)
Export-OptimizationSummaryText -UserRows $userRows -SummaryRows $summaryRows `
    -OutputFolder $OutputFolder -TenantDisplayName $tenantDisplayName `
    -ReportPeriod $ReportPeriod -InactiveSignInDays $InactiveSignInDays -Timestamp $ts `
    -SkuInventoryData $SkuInventoryData -SubscribedSkus @($SkuInventoryData.SubscribedSkus) `
    -SkippedWarnings $SkippedWarnings

# ==============================================================================
# 5g. Delta Report (if prior report specified)
if ($PriorReportPath) {
    Export-DeltaReport -PriorReportPath $PriorReportPath -CurrentRows $userRows `
        -OutputFolder $OutputFolder -Timestamp $ts
}

# STAGE 6: POST-PROCESSORS (optional)
# ==============================================================================
Write-Host "`n[12/12] Post-processing ..." -ForegroundColor Cyan

# XLSX workbook
$_skuCsvPath   = Join-Path $OutputFolder "M365_SkuInventory_$ts.csv"
$_groupCsvPath = Join-Path $OutputFolder "M365_LicenseGroups_$ts.csv"
$_planCsvPath  = Join-Path $OutputFolder "M365_ServicePlanDetail_$ts.csv"
if (-not (Test-Path $_skuCsvPath))   { $_skuCsvPath   = $null }
if (-not (Test-Path $_groupCsvPath)) { $_groupCsvPath = $null }
if (-not (Test-Path $_planCsvPath))  { $_planCsvPath  = $null }
Export-LicenseOptimizationXlsx `
    -UserRows              $userRows `
    -SummaryRows           $summaryRows `
    -SkuInventoryCsvPath   $_skuCsvPath `
    -GroupLicensingCsvPath $_groupCsvPath `
    -ServicePlanCsvPath    $_planCsvPath `
    -OutputFolder          $OutputFolder `
    -Timestamp             $ts | Out-Null

# Heatmap HTML
if (-not $NoHeatmap) {
    $heatmapScript = Join-Path $PSScriptRoot "M365-Heatmap.ps1"
    if (Test-Path $heatmapScript) {
        Write-Host "  Generating heatmap dashboard ..." -ForegroundColor DarkGreen
        try {
            & $heatmapScript -OutputFolder $OutputFolder
            Write-Log "Heatmap generated successfully"
        } catch {
            Write-Log "Heatmap generation failed" -Level WARN -ErrorRecord $_
            Write-Warning "  Heatmap generation failed: $($_.Exception.Message)"
        }
    }
}

# Customer-facing XLSX (post-processed copy)
$summaryXlsScript = Join-Path $PSScriptRoot "M365-SummaryXLS.ps1"
if (Test-Path $summaryXlsScript) {
    Write-Host "  Generating customer-facing XLSX ..." -ForegroundColor DarkGreen
    try {
        & $summaryXlsScript -OutputFolder $OutputFolder
        Write-Log "Customer-facing XLSX generated successfully"
    } catch {
        Write-Log "Customer-facing XLSX generation failed" -Level WARN -ErrorRecord $_
        Write-Warning "  Customer-facing XLSX failed: $($_.Exception.Message)"
    }
}

# Assessment Word document
$assessmentDocScript = Join-Path $PSScriptRoot "M365-AssessmentDoc.ps1"
if (Test-Path $assessmentDocScript) {
    Write-Host "  Generating assessment Word document ..." -ForegroundColor DarkGreen
    try {
        & $assessmentDocScript -OutputFolder $OutputFolder -CustomerName $tenantDisplayName
        Write-Log "Assessment document generated successfully"
    } catch {
        Write-Log "Assessment document generation failed" -Level WARN -ErrorRecord $_
        Write-Warning "  Assessment document failed: $($_.Exception.Message)"
    }
}

# ==============================================================================
# COMPLETION
# ==============================================================================
$totalSavings = ($userRows | Measure-Object -Property 'Estimated Annual Savings (EUR)' -Sum).Sum
$licensedCount = @($userRows | Where-Object { $_.'Assigned Licenses' -ne '[UNLICENSED]' }).Count

Write-Host "`n===========================================" -ForegroundColor DarkGray
Write-Host "  M365-LOA v0.8 Complete" -ForegroundColor Green
Write-Host "  Tenant: $tenantDisplayName" -ForegroundColor White
Write-Host "  Users: $($userRows.Count) analyzed ($licensedCount licensed)" -ForegroundColor White
Write-Host "  Potential savings: $([char]0x20AC)$([math]::Round($totalSavings, 2).ToString('N2'))/yr" -ForegroundColor Yellow
Write-Host "  Output: $OutputFolder" -ForegroundColor Gray
if ($logFile) { Write-Host "  Log: $logFile" -ForegroundColor DarkGray }
Write-Host "===========================================" -ForegroundColor DarkGray

Write-Log "==========================================="
Write-Log "Run complete: $($userRows.Count) users, $licensedCount licensed, savings=$([char]0x20AC)$([math]::Round($totalSavings, 2).ToString('N2'))"
Write-Log "==========================================="
