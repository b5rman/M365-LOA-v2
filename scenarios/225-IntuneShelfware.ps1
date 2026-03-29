# 225-IntuneShelfware.ps1 - Standalone Intune/EMS with zero enrolled devices
# Source: M365-LOA.ps1 lines 5651-5670
# Only flag STANDALONE Intune SKUs - when Intune is bundled in E3/E5/Business Premium,
# the entitlement is not independently removable and flagging it is not actionable.
@{
    Tag = 'INTUNE_SHELFWARE'; Category = 'Intune Shelfware'; Tier = 2; Confidence = 'Medium'; Priority = 225
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null }

        # Only check STANDALONE Intune/EMS SKUs
        $intuneStandaloneSkus = @("INTUNE_A","EMS","EMSPREMIUM","INTUNE_SMB","INTUNE_P1","INTUNE_EDU")
        $hasStandaloneIntune = $false
        foreach ($iSku in $ctx.SkuList) {
            if ($iSku -in $intuneStandaloneSkus) { $hasStandaloneIntune = $true; break }
        }
        if (-not $hasStandaloneIntune) { return $null }

        # Require Intune capability to be present
        if (-not $ctx.Capabilities -or $ctx.Capabilities['IntunePlan1'] -ne $true) { return $null }

        $results = [System.Collections.Generic.List[Recommendation]]::new()
        $managedDevicesLoaded = if ($tenant.ContainsKey('ManagedDevicesLoaded')) { $tenant.ManagedDevicesLoaded } else { $false }
        $userManagedDevices = $ctx.ManagedDeviceCount

        if ($managedDevicesLoaded -and $userManagedDevices -eq 0) {
            # Tier 1: zero enrolled devices - standalone Intune/EMS is pure shelfware
            $intuneSkuNames = @($ctx.SkuList | Where-Object { $_ -in $intuneStandaloneSkus } | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join ", "
            $rec = [Recommendation]::new()
            $rec.Text = "INTUNE REVIEW - user holds a standalone Intune/EMS license ($intuneSkuNames) but has 0 enrolled devices in Intune. The MDM/MAM capability is entirely unused. Consider removing the standalone Intune/EMS license or enrolling devices."
            $rec.Savings = 0; $rec.Confidence = 'Medium'; $rec.Tier = 2
            $results.Add($rec)
        } elseif (-not $ctx.UsesDesktop -and -not $ctx.UsesMobile -and -not $ctx.TeamsUsesDesktop -and -not $ctx.TeamsUsesMobile -and ($ctx.UsesWeb -or $ctx.TeamsUsesWeb)) {
            # Tier 2: web-only access - devices may be enrolled but user never touches desktop/mobile apps
            $rec = [Recommendation]::new()
            $rec.Text = "INTUNE REVIEW - user holds a standalone Intune/EMS license but telemetry shows 100% web-only access (no desktop apps, no mobile apps, no Teams desktop/mobile). Intune device/app management is unutilized. If security is required for web access, Entra ID P1 alone (via Conditional Access) is sufficient."
            $rec.Savings = 0; $rec.Confidence = 'Medium'; $rec.Tier = 2
            $results.Add($rec)
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
