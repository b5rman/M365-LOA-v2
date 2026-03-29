# 227-IntuneEnrollmentGap.ps1 - Enrolled devices without Intune license entitlement
# Maps to manual audit rule LOA-0601: "Users enrolled devices but lack Intune license"
# Detects: users with Intune-managed devices but no SKU providing IntunePlan1 capability.
# This is a licensing compliance gap -- Microsoft requires an Intune license for each
# user whose devices are enrolled in Intune, even if enrollment was self-service.
# Inverse of 225-IntuneShelfware (has license, no devices).
@{
    Tag = 'INTUNE_ENROLLMENT_GAP'; Category = 'Compliance Gap'; Tier = 3; Confidence = 'High'; Priority = 227
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)

        # Gate: need managed device data loaded
        if (-not $tenant.ContainsKey('ManagedDevicesLoaded') -or -not $tenant.ManagedDevicesLoaded) { return $null }

        # Skip non-user accounts and disabled accounts (stale device records)
        if ($ctx.IsRoomOrEquipment) { return $null }
        if ($ctx.IsPhoneResource) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }

        # Must have enrolled devices
        if ($ctx.ManagedDeviceCount -le 0) { return $null }

        # Check for Intune entitlement via PlanCapabilities
        $hasIntuneEntitlement = ($ctx.Capabilities -and $ctx.Capabilities['IntunePlan1'] -eq $true)
        if ($hasIntuneEntitlement) { return $null }

        # Also check standalone Intune/EMS SKUs not in PlanCapabilities mapping (keep in sync with 225)
        $intuneStandaloneSkus = @("INTUNE_A","EMS","EMSPREMIUM","INTUNE_SMB","INTUNE_P1","INTUNE_EDU")
        foreach ($sku in $ctx.SkuList) {
            if ($sku -in $intuneStandaloneSkus) { return $null }
        }

        # Pricing guard -- skip if Intune price unavailable (prevents $0 compliance cost)
        $intuneCost = Get-SkuMonthlyPrice "INTUNE_A"
        if ($intuneCost -eq 0) { return $null }

        # User has enrolled devices but no Intune license
        $E = [char]0x20AC
        $intuneUserAnnual = [math]::Round($intuneCost * 12, 2)
        $intuneDeviceCost = Get-SkuMonthlyPrice "INTUNE_A_D"
        if ($intuneDeviceCost -eq 0) { $intuneDeviceCost = $intuneCost }  # fallback to user price if device SKU unknown
        $intuneDeviceAnnual = [math]::Round($intuneDeviceCost * 12, 2)
        $deviceWord = if ($ctx.ManagedDeviceCount -eq 1) { "device" } else { "devices" }

        $rec = [Recommendation]::new()
        $rec.Tag        = 'INTUNE_ENROLLMENT_GAP'
        $rec.Category   = 'Compliance Gap'
        $rec.Text       = "INTUNE COMPLIANCE GAP - user has $($ctx.ManagedDeviceCount) enrolled $deviceWord in Intune but no license providing Intune entitlement (EMS E3/E5, M365 E3/E5/F3, Business Premium, or standalone Intune). Microsoft requires an Intune license for each user (or device) managed by the service. Consider whether to assign an Intune-bearing user license, assign an Intune Device license if this is a shared/kiosk terminal, or remove the device enrollment to resolve the compliance gap. Estimated compliance cost: $E$($intuneUserAnnual.ToString('N2'))/yr for Intune Plan 1 (User) or $E$($intuneDeviceAnnual.ToString('N2'))/yr for Intune Plan 1 (Device)."
        $rec.Savings    = 0
        $rec.ComplianceCost = $intuneUserAnnual
        $rec.Confidence = 'High'
        $rec.Tier       = 3
        $rec.Priority   = 227
        return $rec
    }
}
