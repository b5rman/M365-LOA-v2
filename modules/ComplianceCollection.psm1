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
        $dlpPolicies = @(Get-DlpCompliancePolicy -ErrorAction SilentlyContinue |
            Select-Object Name, Mode, Priority, Workload, Enabled,
                ExchangeLocation, SharePointLocation, OneDriveLocation,
                TeamsLocation, EndpointDlpLocation, ThirdPartyAppDlpLocation)
        Write-Log "DLP policies: $($dlpPolicies.Count) found"
    } catch {
        Write-Log "Get-DlpCompliancePolicy failed: $($_.Exception.Message)" -Level WARN
    }

    # Analyze DLP workload coverage tiers
    # "Coverage" = tenant-wide ("All"), "Any" = at least one policy targets the workload (even scoped)
    $dlpHasE3Coverage = $false    # Exchange/SharePoint/OneDrive = "All"
    $dlpHasE5Coverage = $false    # Teams or Endpoint = "All"
    $dlpHasE5Any      = $false    # Teams or Endpoint targeted at all (even scoped)
    $dlpHasE3Any      = $false    # Exchange/SharePoint/OneDrive targeted at all (even scoped)
    $dlpE5Workloads = [System.Collections.Generic.List[string]]::new()
    $dlpE3Workloads = [System.Collections.Generic.List[string]]::new()
    $dlpE5ScopedWorkloads = [System.Collections.Generic.List[string]]::new()
    $dlpE3ScopedWorkloads = [System.Collections.Generic.List[string]]::new()
    foreach ($p in $dlpPolicies) {
        if ($p.Mode -eq 'Disable' -or $p.Mode -eq 'PendingDeletion') { continue }
        # E5-exclusive workloads
        if ($p.TeamsLocation -and $p.TeamsLocation.Count -gt 0) {
            $dlpHasE5Any = $true
            if ('Teams Chat' -notin $dlpE5ScopedWorkloads) { [void]$dlpE5ScopedWorkloads.Add('Teams Chat') }
            if ($p.TeamsLocation -contains 'All') {
                $dlpHasE5Coverage = $true
                if ('Teams Chat' -notin $dlpE5Workloads) { [void]$dlpE5Workloads.Add('Teams Chat') }
            }
        }
        if ($p.EndpointDlpLocation -and $p.EndpointDlpLocation.Count -gt 0) {
            $dlpHasE5Any = $true
            if ('Endpoint DLP' -notin $dlpE5ScopedWorkloads) { [void]$dlpE5ScopedWorkloads.Add('Endpoint DLP') }
            if ($p.EndpointDlpLocation -contains 'All') {
                $dlpHasE5Coverage = $true
                if ('Endpoint DLP' -notin $dlpE5Workloads) { [void]$dlpE5Workloads.Add('Endpoint DLP') }
            }
        }
        # E3-level workloads
        if ($p.ExchangeLocation -and $p.ExchangeLocation.Count -gt 0) {
            $dlpHasE3Any = $true
            if ('Exchange' -notin $dlpE3ScopedWorkloads) { [void]$dlpE3ScopedWorkloads.Add('Exchange') }
            if ($p.ExchangeLocation -contains 'All') {
                $dlpHasE3Coverage = $true
                if ('Exchange' -notin $dlpE3Workloads) { [void]$dlpE3Workloads.Add('Exchange') }
            }
        }
        if ($p.SharePointLocation -and $p.SharePointLocation.Count -gt 0) {
            $dlpHasE3Any = $true
            if ('SharePoint' -notin $dlpE3ScopedWorkloads) { [void]$dlpE3ScopedWorkloads.Add('SharePoint') }
            if ($p.SharePointLocation -contains 'All') {
                $dlpHasE3Coverage = $true
                if ('SharePoint' -notin $dlpE3Workloads) { [void]$dlpE3Workloads.Add('SharePoint') }
            }
        }
        if ($p.OneDriveLocation -and $p.OneDriveLocation.Count -gt 0) {
            $dlpHasE3Any = $true
            if ('OneDrive' -notin $dlpE3ScopedWorkloads) { [void]$dlpE3ScopedWorkloads.Add('OneDrive') }
            if ($p.OneDriveLocation -contains 'All') {
                $dlpHasE3Coverage = $true
                if ('OneDrive' -notin $dlpE3Workloads) { [void]$dlpE3Workloads.Add('OneDrive') }
            }
        }
    }
    Write-Log "DLP coverage: E3-level=$dlpHasE3Coverage ($($dlpE3Workloads -join ', ')), E5-level=$dlpHasE5Coverage ($($dlpE5Workloads -join ', '))"
    Write-Log "DLP scoped:   E3-any=$dlpHasE3Any ($($dlpE3ScopedWorkloads -join ', ')), E5-any=$dlpHasE5Any ($($dlpE5ScopedWorkloads -join ', '))"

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
        DlpHasE3Coverage      = $dlpHasE3Coverage
        DlpHasE5Coverage      = $dlpHasE5Coverage
        DlpE3Workloads        = $dlpE3Workloads -join ', '
        DlpE5Workloads        = $dlpE5Workloads -join ', '
        DlpHasE5Any           = $dlpHasE5Any
        DlpHasE3Any           = $dlpHasE3Any
        DlpE5ScopedWorkloads  = $dlpE5ScopedWorkloads -join ', '
        DlpE3ScopedWorkloads  = $dlpE3ScopedWorkloads -join ', '
        SensitivityLabels     = $labels
        SensitivityLabelCount = $labels.Count
        RetentionPolicies     = $retentionPolicies
        RetentionPolicyCount  = $retentionPolicies.Count
        HasAnyPurviewConfig   = $hasAnyPurview
    }
}

Export-ModuleMember -Function Get-CompliancePosture
