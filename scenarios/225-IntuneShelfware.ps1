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
        # 040-Dormant's DEVICE_ACCOUNT sub-tag already speaks to per-device-licensed
        # kiosks with no enrolled device -- no need for a redundant shelfware finding.
        if ($priorResults.ContainsKey('DEVICE_ACCOUNT')) { return $null }

        # Only check STANDALONE Intune/EMS SKUs (keep in sync with 227)
        # INTUNE_A_D is the per-device license -- still shelfware when the device count is 0.
        $intuneStandaloneSkus = @("INTUNE_A","INTUNE_A_D","EMS","EMSPREMIUM","INTUNE_SMB","INTUNE_P1","INTUNE_EDU")
        $matchedIntuneSkus = @($ctx.SkuList | Where-Object { $_ -in $intuneStandaloneSkus })
        if ($matchedIntuneSkus.Count -eq 0) { return $null }
        $hasDeviceLicenseOnly = ($matchedIntuneSkus.Count -eq 1 -and $matchedIntuneSkus[0] -eq 'INTUNE_A_D')

        # Require Intune capability to be present (INTUNE_A_D may not register IntunePlan1, so
        # admit it explicitly so device-license shelfware is still flagged).
        $hasIntuneCap = ($ctx.Capabilities -and $ctx.Capabilities['IntunePlan1'] -eq $true)
        if (-not $hasIntuneCap -and -not $hasDeviceLicenseOnly) { return $null }

        $results = [System.Collections.Generic.List[Recommendation]]::new()
        $managedDevicesLoaded = if ($tenant.ContainsKey('ManagedDevicesLoaded')) { $tenant.ManagedDevicesLoaded } else { $false }
        $userManagedDevices = $ctx.ManagedDeviceCount

        if ($managedDevicesLoaded -and $userManagedDevices -eq 0) {
            # Tier 1: zero enrolled devices - standalone Intune/EMS is pure shelfware
            $rec = [Recommendation]::new()
            if ($hasDeviceLicenseOnly) {
                $rec.Text = "User holds a per-device Intune license but has 0 enrolled devices. The device account or shared/kiosk terminal may have been retired -- review whether the license can be released."
            } else {
                $rec.Text = "User holds a standalone Intune/EMS license but has 0 enrolled devices. The MDM/MAM capability is entirely unused -- removing the standalone license or enrolling devices may be worth considering."
            }
            $rec.Savings = 0; $rec.Confidence = 'Medium'; $rec.Tier = 2
            $results.Add($rec)
        } elseif ($managedDevicesLoaded -and $userManagedDevices -gt 0 -and -not $hasDeviceLicenseOnly -and -not $ctx.UsesDesktop -and -not $ctx.UsesMobile -and -not $ctx.TeamsUsesDesktop -and -not $ctx.TeamsUsesMobile -and ($ctx.UsesWeb -or $ctx.TeamsUsesWeb)) {
            # Tier 2: devices ARE enrolled (verified via ManagedDevicesLoaded), but user never
            # touches desktop/mobile apps -- Intune's device/app management capability is unutilized.
            # Requires managedDevicesLoaded=true so we never assert "unutilized" on unverifiable data
            # (device data failed to load), and requires userManagedDevices>0 so a healthy multi-device
            # user is never told Intune is "unutilized" -- that case is already covered by the
            # zero-enrolled-devices branch above.
            $rec = [Recommendation]::new()
            $rec.Text = "User holds a standalone Intune/EMS license but telemetry shows 100% web-only access (no desktop apps, no mobile apps, no Teams desktop/mobile). Intune device/app management is unutilized. If security is required for web access, Entra ID P1 alone (via Conditional Access) may suffice."
            $rec.Savings = 0; $rec.Confidence = 'Medium'; $rec.Tier = 2
            $results.Add($rec)
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
