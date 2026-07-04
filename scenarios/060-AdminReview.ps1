# 060-AdminReview.ps1 - Admin account with unnecessary productivity licenses
# Source: M365-LOA.ps1 lines 4458-4484
# Detects: admin accounts holding full productivity suites when they only need security SKUs.

@{
    Tag        = 'ADMIN_REVIEW'
    Category   = 'Admin Review'
    Tier       = 2
    Confidence = 'Review'
    Priority   = 60
    DependsOn  = @()
    Evaluate   = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)

        if (-not $ctx.IsAdmin) { return $null }
        if (-not $ctx.IsLicensed) { return $null }

        $adminSafeSkus = @(
            "AAD_PREMIUM","AAD_PREMIUM_P2","INTUNE_A","INTUNE_A_D","ATA",
            "IDENTITY_THREAT_PROTECTION","IDENTITY_THREAT_PROTECTION_FOR_EMS_E3",
            "RIGHTSMANAGEMENT","RIGHTSMANAGEMENT_ADHOC","ATP_ENTERPRISE",
            "THREAT_INTELLIGENCE","INFORMATION_PROTECTION_COMPLIANCE",
            "EMSPREMIUM","EMS","ADALLOM_STANDALONE",
            "FLOW_FREE","POWER_BI_STANDARD","TEAMS_FREE","TEAMS_EXPLORATORY",
            "POWERAPPS_VIRAL","FLOW_P2_VIRAL","WINDOWS_STORE","STREAM",
            "MCOPSTNC","RIGHTSMANAGEMENT_ADHOC","POWERAPPS_DEV",
            "PHONESYSTEM_VIRTUALUSER"
        )
        $appBearingSkus = @($ctx.SkuList | Where-Object { $_ -notin $adminSafeSkus })
        if ($appBearingSkus.Count -eq 0) { return $null }

        # Differentiate active PIM elevation from eligible-only assignment, and gate the
        # "retain Entra ID P2" advisory on whether the user actually holds a PIM-licensed
        # SKU. PIM (eligible + activation flow) requires Entra ID P2, Entra ID Governance,
        # or Entra Suite. Eligible-but-no-license is a real anomaly worth surfacing --
        # the assignment cannot be activated and is likely stale (project handover,
        # ex-employee cleanup gap, license-swap remnant, or emergency-access ghost).
        $hasPimLicense = ($ctx.EffectiveSkuSet.Contains("AAD_PREMIUM_P2") -or
                          $ctx.EffectiveSkuSet.Contains("ENTRA_ID_GOVERNANCE") -or
                          $ctx.EffectiveSkuSet.Contains("ENTRA_SUITE"))
        $pimNote = if ($ctx.PimActiveRoles -and $hasPimLicense) {
            ' PIM activations detected -- retain Entra ID P2.'
        } elseif ($ctx.PimActiveRoles -and -not $hasPimLicense) {
            ' PIM activations detected but the user no longer holds a PIM-licensed SKU (Entra ID P2, Entra ID Governance, or Entra Suite) -- verify the licensing.'
        } elseif ($ctx.PimEligibleRoles -and $hasPimLicense) {
            ' PIM-eligible (no recent activations on record) -- retain Entra ID P2 if elevation is still expected; verify the eligibility is intentional.'
        } elseif ($ctx.PimEligibleRoles -and -not $hasPimLicense) {
            ' PIM-eligible role assignments detected but the user does not hold a PIM-licensed SKU (Entra ID P2, Entra ID Governance, or Entra Suite) -- the eligible assignments cannot be activated and may be stale.'
        } else { '' }
        # Show role count rather than the full role list (some admins carry 15+ roles).
        $roleCount = if ($ctx.AdminRolesDisplay) {
            @($ctx.AdminRolesDisplay -split ',\s*' | Where-Object { $_ }).Count
        } else { 0 }
        $rolePart = if ($roleCount -gt 0) {
            $roleWord = if ($roleCount -eq 1) { 'role' } else { 'roles' }
            $privQual = if ($ctx.IsLowPrivAdmin) { 'low-priv ' } else { '' }
            " ($roleCount $privQual$roleWord)"
        } else { '' }
        # Hybrid SKU display: name them inline when there are 1-3 (compact, self-contained);
        # collapse to count when 4+ to avoid a wall-of-text on outliers.
        $skuCount = $appBearingSkus.Count
        if ($skuCount -le 3) {
            $skuPart = ($appBearingSkus | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join ', '
        } else {
            $skuPart = "$skuCount paid productivity licenses"
        }

        $rec = [Recommendation]::new()
        if ($ctx.IsLowPrivAdmin) {
            $rec.Text = "Admin account$rolePart holds $skuPart. Common pattern is to fold low-priv roles into the user's primary account rather than maintain a separate licensed admin identity.$pimNote"
        } else {
            $rec.Text = "Admin account$rolePart carries $skuPart. Consider whether daily productivity work should run from a separate non-admin account.$pimNote"
        }
        $rec.Confidence = 'Review'
        $rec.Tier       = 2
        return $rec
    }
}
