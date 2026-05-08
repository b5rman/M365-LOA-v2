# 028-DeviceAccount.ps1 - Device-bound kiosk account classification
# Detects shared/kiosk terminals authenticated by their enrolled device rather than
# by an interactive human sign-in. The defining signal is SkuList shape: only
# device-class licenses (per-device Intune + endpoint Defender) and no productivity
# entitlement.
#
# Runs at Priority 28 (between 025-NonHumanPremium and 030-NeverSignedIn) so the
# priorResults['DEVICE_ACCOUNT'] suppression check works in 030/040/050/110/140/142/280.
# Fires regardless of dormancy -- recent-sign-in kiosks are still kiosks, and the
# right remediation for CA/MDO policy scope on a device account is to exclude it
# from the policy, not to purchase Entra ID P1 / MDO P1 add-ons.
#
# The kiosk SKU shape is data-driven via M365SkuData.json deviceClassSkus
# (loaded by Helpers.Initialize-SkuData), with a hardcoded fallback for
# defence-in-depth against partial deploys.
@{
    Tag = 'DEVICE_ACCOUNT'; Category = 'Device Account Review'; Tier = 2; Confidence = 'Review'; Priority = 28
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)

        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if ($ctx.IsAdmin) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null }
        if (-not $ctx.SkuList -or $ctx.SkuList.Count -eq 0) { return $null }

        # Kiosk SKU shape: INTUNE_A_D is the kiosk anchor (per-device Intune licensing
        # is what makes an account device-bound). Other SKUs in deviceClassSkus are
        # allowed to co-exist (e.g. MDATP_XPLAT for endpoint Defender on the same
        # device), but INTUNE_A_D must be present -- otherwise a user-class account
        # with only MDATP_XPLAT (a security analyst, etc.) would be misclassified
        # as a kiosk and have its compliance gaps suppressed.
        if ($ctx.SkuList -notcontains 'INTUNE_A_D') { return $null }
        # Read the allowed-co-SKU list from tenant data with safe fallback. Use explicit
        # null check so an empty list (intent: "this tenant has no kiosks; disable
        # classification") is honoured rather than silently falling through to the
        # hardcoded default. PowerShell @() is falsy in boolean context.
        $deviceClassSkus = if ($tenant -and $tenant.SkuData -and $null -ne $tenant.SkuData.DeviceClassSkus) {
            @($tenant.SkuData.DeviceClassSkus)
        } else {
            @('INTUNE_A_D','MDATP_XPLAT')
        }
        $nonDeviceSkus = @($ctx.SkuList | Where-Object { $_ -and ($_ -notin $deviceClassSkus) })
        if ($nonDeviceSkus.Count -gt 0) { return $null }

        # Build CA/MDO policy-scope note when applicable. Advisory framing -- the LOA
        # presents the trade-off (scope-exclude vs license-up) without prescribing one.
        $caCount  = if ($ctx.CaPolicies) { @($ctx.CaPolicies -split ';' | Where-Object { $_.Trim() }).Count } else { 0 }
        $mdoCount = if ($ctx.MdoCoverageNonBuiltIn -and $ctx.MdoPolicyCoverage) {
            @($ctx.MdoPolicyCoverage -split ';' | Where-Object { $_ -and $_ -ne 'BuiltInProtection' }).Count
        } else { 0 }
        $scopeNote = ""
        if ($caCount -gt 0 -or $mdoCount -gt 0) {
            $parts = @()
            if ($caCount  -gt 0) { $parts += "$caCount CA $(if ($caCount -eq 1) { 'policy' } else { 'policies' })" }
            if ($mdoCount -gt 0) { $parts += "$mdoCount MDO $(if ($mdoCount -eq 1) { 'policy' } else { 'policies' })" }
            $scopeNote = " This account is in scope of $($parts -join ' and '). For non-interactive device accounts, two paths exist: scope-exclude the account from the policies, or extend Entra ID P1 / MDO P1 entitlements to keep enforcement in place. Device accounts are commonly excluded because they do not perform interactive sign-ins for the policies to enforce on."
        }

        $E = [char]0x20AC
        $skuListStr = $ctx.SkuList -join ', '
        $rec = [Recommendation]::new()
        $rec.Tag        = 'DEVICE_ACCOUNT'
        $rec.Category   = 'Device Account Review'
        $rec.Priority   = 28
        $rec.Tier       = 2
        $rec.Confidence = 'Review'
        $rec.Savings    = 0

        # Three text branches:
        #   1. Device-data loaded AND 0 enrolled devices -- the "authenticates via the
        #      enrolled device" framing is not accurate (there is no device); the
        #      productive note is that a device was either never provisioned or
        #      was unenrolled.
        #   2. Dormant kiosk with enrolled device(s) -- existing wording.
        #   3. Active kiosk with enrolled device(s) -- existing wording.
        $managedDevicesLoaded = if ($tenant -and $tenant.ContainsKey('ManagedDevicesLoaded')) { $tenant.ManagedDevicesLoaded } else { $false }
        if ($managedDevicesLoaded -and $ctx.ManagedDeviceCount -eq 0) {
            $rec.Text = "Device-managed account: SkuList contains only device-class licenses ($skuListStr) and no productivity entitlement, but no Intune device is currently enrolled to this account. Review whether a device was ever provisioned for this license.$scopeNote Annual cost: $E$($ctx.AnnualCost.ToString('N2'))"
        } elseif ($ctx.IsDormant) {
            # Dormant kiosk -- advisory framing, no directive language
            $rec.Text = "Device-managed account: SkuList contains only device-class licenses ($skuListStr) and no productivity entitlement. The 'no interactive sign-in' pattern is expected for shared/kiosk terminals authenticated by the device. Whether the enrolled device is still in service is worth confirming before considering any license change.$scopeNote Annual cost: $E$($ctx.AnnualCost.ToString('N2'))"
        } else {
            # Active kiosk: device is currently signing in / syncing -- no dormancy framing
            $rec.Text = "Device-managed account: SkuList contains only device-class licenses ($skuListStr) and no productivity entitlement. The account authenticates via the enrolled device -- productivity workload activity is not expected.$scopeNote Annual cost: $E$($ctx.AnnualCost.ToString('N2'))"
        }

        return $rec
    }
}
