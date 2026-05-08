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
        $pimNote = if ($ctx.PimEligibleRoles -or $ctx.PimActiveRoles) { " Note: PIM role assignments detected -- Entra ID P2 is required for PIM and needs to be retained." } else { "" }
        $adminDisplay = if ($ctx.AdminRolesDisplay) { " ($($ctx.AdminRolesDisplay))" } else { "" }

        $rec = [Recommendation]::new()
        if ($ctx.IsLowPrivAdmin) {
            $rec.Text = "Admin account$adminDisplay holds low-privilege roles. Current paid productivity/mailbox licenses: $appBearingFriendly. The common pattern for low-privilege admins is to fold the role into the user's primary account rather than carry a separate licensed admin identity. Consider whether this account still needs its own paid licenses.$pimNote"
        } else {
            $rec.Text = "Admin account$adminDisplay carries paid productivity/mailbox licenses ($appBearingFriendly). Many tenants reserve admin-only accounts for elevated work and run daily productivity tasks (mail, files, Teams) from a separate user account, which keeps the admin identity minimally licensed and reduces the blast radius of credential compromise. Consider whether this account needs the paid licenses or whether daily-driver work should run from a separate account.$pimNote"
        }
        $rec.Confidence = 'Review'
        $rec.Tier       = 2
        return $rec
    }
}
