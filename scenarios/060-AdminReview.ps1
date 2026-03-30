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
            "AAD_PREMIUM","AAD_PREMIUM_P2","INTUNE_A","ATA",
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

        $appBearingFriendly = ($appBearingSkus | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join "; "
        $pimNote = if ($ctx.PimEligibleRoles -or $ctx.PimActiveRoles) { " NOTE: PIM role assignments detected - Entra ID P2 is required for PIM compliance and needs to be retained." } else { "" }
        $adminDisplay = if ($ctx.AdminRolesDisplay) { " ($($ctx.AdminRolesDisplay))" } else { "" }

        $rec = [Recommendation]::new()
        if ($ctx.IsLowPrivAdmin) {
            $rec.Text = "ADMIN$adminDisplay - this account has low-privilege admin roles that do not require a full productivity suite. Current application-bearing licenses: $appBearingFriendly. Consider whether the admin role can be combined with the user's primary account.$pimNote"
        } else {
            $rec.Text = "ADMIN$adminDisplay - admin accounts typically require only Entra ID P2 and security SKUs, not full productivity suites. Current application-bearing licenses: $appBearingFriendly. Consider using a separate daily-driver account for productivity.$pimNote"
        }
        $rec.Confidence = 'Review'
        $rec.Tier       = 2
        return $rec
    }
}
