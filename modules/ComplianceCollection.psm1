# modules/ComplianceCollection.psm1
# Collects Purview compliance posture data via Security & Compliance PowerShell.
# Self-contained: manages its own S&C connection using the same cert auth as EXO.
# Gracefully returns empty data if S&C connection fails or is skipped.
#
# Exports: Get-CompliancePosture

Set-StrictMode -Version Latest

function Get-CompliancePosture {
<#
.SYNOPSIS
    Connects to Security & Compliance PowerShell, collects DLP policies,
    sensitivity labels, and retention policies, then disconnects.
.DESCRIPTION
    Uses the same certificate auth as EXO (Exchange.ManageAsApp permission).
    The S&C connection is optional -- failure returns a hashtable with Loaded=$false.
    Call with -SkipCompliance to skip entirely (e.g., when running quick audits).
.PARAMETER ConnectionState
    Hashtable from Connect-LOA containing ClientId, TenantId, CertificateThumbprint.
.PARAMETER SkipCompliance
    Skip S&C collection entirely. Returns empty data.
.OUTPUTS
    Hashtable with keys: Loaded, DlpPolicies, DlpPolicyCount, SensitivityLabels,
    SensitivityLabelCount, RetentionPolicies, RetentionPolicyCount, HasAnyPurviewConfig.
#>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][hashtable]$ConnectionState,
        [switch]$SkipCompliance
    )

    $emptyResult = @{
        Loaded                = $false
        DlpPolicies           = @()
        DlpPolicyCount        = 0
        SensitivityLabels     = @()
        SensitivityLabelCount = 0
        RetentionPolicies     = @()
        RetentionPolicyCount  = 0
        HasAnyPurviewConfig   = $false
    }

    if ($SkipCompliance) {
        Write-Log "Compliance collection skipped (-SkipCompliance)" -Level INFO
        return $emptyResult
    }

    # Validate connection state has required keys
    $appId    = $ConnectionState.ClientId
    $tenantId = $ConnectionState.TenantId
    $certThumb = $ConnectionState.CertificateThumbprint
    if (-not $appId -or -not $tenantId -or -not $certThumb) {
        Write-Log "Compliance collection skipped: missing ClientId/TenantId/CertificateThumbprint" -Level WARN
        return $emptyResult
    }

    # Derive org domain from Graph (needed for Connect-IPPSSession -Organization)
    $orgDomain = $null
    try {
        $orgDomain = @((Get-MgOrganization).VerifiedDomains) |
            Where-Object { $_.IsInitial -eq $true } |
            Select-Object -First 1 -ExpandProperty Name
    } catch {
        Write-Log "Compliance collection: could not determine org domain" -Level WARN
    }
    if (-not $orgDomain) {
        Write-Log "Compliance collection skipped: no initial domain found" -Level WARN
        return $emptyResult
    }

    # Connect to Security & Compliance PowerShell
    Write-Host "  Connecting to Security & Compliance ..." -ForegroundColor DarkCyan
    $scConnected = $false
    try {
        Connect-IPPSSession -AppId $appId -CertificateThumbPrint $certThumb `
            -Organization $orgDomain -ShowBanner:$false -WarningAction SilentlyContinue
        $scConnected = $true
        Write-Host "  S&C connected" -ForegroundColor Green
        Write-Log "Security & Compliance connected via cert auth (org: $orgDomain)"
    } catch {
        Write-Log "Security & Compliance connection failed (optional): $($_.Exception.Message)" -Level WARN
        Write-Warning "  S&C connection failed -- compliance posture data unavailable: $($_.Exception.Message)"
        return $emptyResult
    }

    # Collect DLP policies
    $dlpPolicies = @()
    try {
        $dlpPolicies = @(Get-DlpCompliancePolicy -ErrorAction SilentlyContinue | Select-Object Name, Mode, Priority, Workload, Enabled)
        Write-Log "DLP policies: $($dlpPolicies.Count) found"
    } catch {
        Write-Log "Get-DlpCompliancePolicy failed: $($_.Exception.Message)" -Level WARN
    }

    # Collect sensitivity labels
    $labels = @()
    try {
        $labels = @(Get-Label -ErrorAction SilentlyContinue | Select-Object Name, DisplayName, Priority, ParentLabelDisplay, ContentType, Disabled)
        $labels = @($labels | Where-Object { -not $_.Disabled })  # only active labels
        Write-Log "Sensitivity labels: $($labels.Count) active"
    } catch {
        Write-Log "Get-Label failed: $($_.Exception.Message)" -Level WARN
    }

    # Collect retention policies
    $retentionPolicies = @()
    try {
        $retentionPolicies = @(Get-RetentionCompliancePolicy -ErrorAction SilentlyContinue | Select-Object Name, Mode, Enabled, Workload)
        Write-Log "Retention policies: $($retentionPolicies.Count) found"
    } catch {
        Write-Log "Get-RetentionCompliancePolicy failed: $($_.Exception.Message)" -Level WARN
    }

    # Disconnect S&C (shares the EXO module, so use Disconnect-ExchangeOnline carefully)
    # Note: Connect-IPPSSession reuses the ExchangeOnlineManagement module.
    # Disconnecting here would kill the EXO session too. We leave it connected
    # and let the orchestrator handle cleanup at the end.

    $hasAnyPurview = ($dlpPolicies.Count -gt 0 -or $labels.Count -gt 0 -or $retentionPolicies.Count -gt 0)

    Write-Host "  Compliance posture: $($dlpPolicies.Count) DLP policies, $($labels.Count) sensitivity labels, $($retentionPolicies.Count) retention policies" -ForegroundColor $(if ($hasAnyPurview) { 'Green' } else { 'Yellow' })

    return @{
        Loaded                = $true
        DlpPolicies           = $dlpPolicies
        DlpPolicyCount        = $dlpPolicies.Count
        SensitivityLabels     = $labels
        SensitivityLabelCount = $labels.Count
        RetentionPolicies     = $retentionPolicies
        RetentionPolicyCount  = $retentionPolicies.Count
        HasAnyPurviewConfig   = $hasAnyPurview
    }
}

Export-ModuleMember -Function Get-CompliancePosture
