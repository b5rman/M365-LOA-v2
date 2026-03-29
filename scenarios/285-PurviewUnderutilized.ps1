# 285-PurviewUnderutilized.ps1 - E5/E5-equivalent compliance entitlement with no Purview deployment
# Detects: users with E5-level compliance capabilities (DLP, AIP, eDiscovery Premium,
# Insider Risk, Audit Premium) but the tenant has zero DLP policies, zero sensitivity
# labels, and zero retention policies configured. This means the organization is paying
# for advanced compliance features that are not deployed.
# Tenant-level check: fires for ALL E5 users when no Purview config is detected.
# Requires: ComplianceData from ComplianceCollection.psm1 in TenantContext.
@{
    Tag = 'PURVIEW_UNDERUTILIZED'; Category = 'Compliance Posture Review'; Tier = 3; Confidence = 'Review'; Priority = 285
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)

        # Gate: need compliance posture data
        if (-not $tenant.ContainsKey('ComplianceData') -or -not $tenant.ComplianceData.Loaded) { return $null }

        # Only flag licensed, enabled, non-resource users
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment -or $ctx.IsPhoneResource) { return $null }
        if ($ctx.IsGuest) { return $null }

        # Only flag users with E5-level compliance capabilities
        if (-not $ctx.Capabilities) { return $null }
        $hasE5Compliance = ($ctx.Capabilities['eDiscoveryPremium'] -eq $true -and
                           $ctx.Capabilities['AuditPremium'] -eq $true -and
                           $ctx.Capabilities['InsiderRisk'] -eq $true)
        if (-not $hasE5Compliance) { return $null }

        # Check tenant-level Purview deployment
        $compData = $tenant.ComplianceData
        if ($compData.HasAnyPurviewConfig) { return $null }  # tenant HAS Purview configured -- no finding

        # Tenant has zero DLP, zero labels, zero retention -- E5 compliance features unused
        $rec = [Recommendation]::new()
        $rec.Tag        = 'PURVIEW_UNDERUTILIZED'
        $rec.Category   = 'Compliance Posture Review'
        $rec.Text       = "PURVIEW UNDERUTILIZED - user holds an E5-equivalent license with advanced compliance capabilities (DLP, Sensitivity Labels, eDiscovery Premium, Insider Risk Management, Audit Premium) but no Purview compliance features are configured tenant-wide: 0 DLP policies, 0 sensitivity labels, 0 retention policies. Consider whether these advanced compliance features should be deployed to realize value from the E5 investment, or whether an E3 license (without advanced compliance) may be more cost-effective."
        $rec.Savings    = 0
        $rec.Confidence = 'Review'
        $rec.Tier       = 3
        $rec.Priority   = 285
        return $rec
    }
}
