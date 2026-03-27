# 225-IntuneShelfware.ps1 — Intune entitlement with zero enrolled devices
# Matrix: M365 E3/E5, Business Premium, F1/F3 include Intune Plan 1
@{
    Tag = 'INTUNE_SHELFWARE'; Category = 'Intune Shelfware'; Tier = 2; Confidence = 'Medium'; Priority = 225
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null }
        if (-not $tenant -or -not $tenant.SkuData) { return $null }

        # Check if user has an Intune-bearing SKU
        $intuneSkus = @('SPE_E3','SPE_E5','MICROSOFT365_E3','MICROSOFT365_E5','SPB',
            'SPE_F1','DESKLESSPACK','M365_F1','ENTERPRISEPACK','ENTERPRISEPREMIUM','ENTERPRISEPREMIUM_NOPSTNCONF')
        $hasIntuneSku = @($ctx.SkuList | Where-Object { $_ -in $intuneSkus }).Count -gt 0
        if (-not $hasIntuneSku) { return $null }

        # Check managed device count
        if ($ctx.ManagedDeviceCount -gt 0) { return $null }

        # Suppress if already flagged for Tier 1 removal
        if ($priorResults.ContainsKey('DISABLED_ACCOUNT') -or $priorResults.ContainsKey('DORMANT') -or
            $priorResults.ContainsKey('NEVER_SIGNED_IN') -or $priorResults.ContainsKey('NO_ACTIVITY')) { return $null }

        $rec = [Recommendation]::new()
        $rec.Text = "INTUNE REVIEW - holds $(Resolve-SkuFriendlyName ($ctx.SkuList | Where-Object { $_ -in $intuneSkus } | Select-Object -First 1)) which includes Intune device management, but no enrolled devices were found for this user. If mobile device management is not planned for this user, this entitlement represents unused value. Consider whether a license without Intune better aligns with this user's needs."
        $rec.Savings = 0; $rec.Confidence = 'Medium'; $rec.Tier = 2
        return $rec
    }
}
