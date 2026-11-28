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

        # 028-DeviceAccount's kiosk classification already speaks to device-managed
        # accounts with no productivity license -- a compliance-gap finding here would
        # contradict its deliberate scope-exclusion posture (kiosks should be excluded
        # from policy/license scope, not have licenses recommended for purchase).
        if ($priorResults.ContainsKey('DEVICE_ACCOUNT')) { return $null }

        # Must have enrolled devices
        if ($ctx.ManagedDeviceCount -le 0) { return $null }

        # Check for Intune entitlement via PlanCapabilities
        $hasIntuneEntitlement = ($ctx.Capabilities -and $ctx.Capabilities['IntunePlan1'] -eq $true)
        if ($hasIntuneEntitlement) { return $null }

        # Also check standalone Intune/EMS SKUs not in PlanCapabilities mapping. Task D3:
        # centralized in Helpers.psm1's Get-IntuneStandaloneSkus (single source of truth
        # shared with 225-IntuneShelfware.ps1 -- was an inline literal with a "keep in
        # sync" comment on each side; the drift previously missed the GOV/VL Intune
        # spellings entirely and booked a false compliance cost against a
        # correctly-licensed INTUNE_A_GOV/INTUNE_A_D_GOV/INTUNE_A_VL holder -- verified
        # finding #17).
        # INTUNE_A_D is the per-device license -- entitles the device's enrolled state, so an enrolled
        # device on a user with only INTUNE_A_D is NOT a compliance gap.
        $intuneStandaloneSkus = Get-IntuneStandaloneSkus
        foreach ($sku in $ctx.SkuList) {
            if ($sku -in $intuneStandaloneSkus) { return $null }
        }

        # Pricing guard -- skip if Intune price unavailable (prevents $0 compliance cost)
        $intuneCost = Get-SkuMonthlyPrice "INTUNE_A"
        if ($intuneCost -eq 0) { return $null }

        # User has enrolled devices but no Intune license
        $E = [char]0x20AC
        $intuneUserAnnual = [math]::Round($intuneCost * 12, 2)
        # BF-036: the old fallback substituted the USER price when the device SKU had no row,
        # then printed the result labelled "(Device)". INTUNE_A_D is roughly a quarter of the
        # per-user price, so that quoted a device cost about 4x too high -- an invented figure
        # presented as a catalogue one. Never invent a price: when the device row is missing,
        # the device option is named without a figure and only the user figure is quoted.
        # Idle on the current CSV (INTUNE_A_D is priced), so this is a landmine fix, not a
        # live-number change.
        $intuneDeviceCost = Get-SkuMonthlyPrice "INTUNE_A_D"
        $intuneDevicePriced = $intuneDeviceCost -gt 0
        $intuneDeviceAnnual = [math]::Round($intuneDeviceCost * 12, 2)
        $intuneCostSentence = if ($intuneDevicePriced) {
            "Estimated cost: $E$($intuneUserAnnual.ToString('N2', [cultureinfo]::InvariantCulture))/yr (User) or $E$($intuneDeviceAnnual.ToString('N2', [cultureinfo]::InvariantCulture))/yr (Device)."
        } else {
            # cubic PR #155: name the SKU so the pricing gap is actionable -- "the device
            # license" alone does not tell the reader which row is missing from the price file.
            "Estimated cost: $E$($intuneUserAnnual.ToString('N2', [cultureinfo]::InvariantCulture))/yr (User). No list price is on file for the device license ($(Resolve-SkuFriendlyName 'INTUNE_A_D'), INTUNE_A_D), so no figure is quoted for that option."
        }
        $deviceWord = if ($ctx.ManagedDeviceCount -eq 1) { "device" } else { "devices" }

        # RC7 ordinal 78: the pooled-device-license escape hatch previously omitted the
        # user-affinity condition. Per Microsoft Learn, a pooled DEVICE license only covers
        # userless/shared devices with no primary-user affinity -- this scenario keys on
        # ctx.ManagedDeviceCount, a PER-USER device lookup, so the flagged device is
        # user-affiliated BY CONSTRUCTION for the common case. A pooled device license does
        # NOT satisfy the requirement for a device affiliated to this user; only a
        # shared/kiosk terminal without that affinity could be covered by the pool. The
        # "tenant's license pool" substring is deliberately preserved (an existing pinned
        # test anchors on it).
        $rec = [Recommendation]::new()
        $rec.Tag        = 'INTUNE_ENROLLMENT_GAP'
        $rec.Category   = 'Compliance Gap'
        $rec.Text       = "$($ctx.ManagedDeviceCount) enrolled $deviceWord but no Intune-bearing license. Assigning an Intune user license, a device license (for shared/kiosk terminals), or removing the enrollment may be appropriate. Note: unassigned Intune device licenses in the tenant's license pool only cover a device with NO primary-user affinity (a shared/kiosk terminal) -- a device affiliated to this specific user's account requires a user license instead, so the pool cannot close this gap unless the device is re-provisioned as userless. $intuneCostSentence"
        $rec.Savings    = 0
        # Mirror B1 from 110-ComplianceGaps: for an unlicensed user the realistic
        # remediation is to unenroll the device (or block enrollment), not to
        # purchase an Intune license for someone the customer didn't license.
        $rec.ComplianceCost = if ($ctx.IsLicensed) { $intuneUserAnnual } else { 0 }
        # BF-070, the same class as 110-ComplianceGaps' own guard and copied from it
        # (110:215-220): when another scenario has already claimed this seat for FULL licence
        # removal, the seat will be unlicensed once that reclaim happens -- and the B1 line
        # directly above is this file's own settled position that buying an Intune licence for
        # a licence-less account is not a realistic remediation. Pricing it here therefore
        # contradicts the same report's reclaim advice on the same row (EUR 82.80/yr of
        # 'assign an Intune user license' beside 030/040/050 saying to reclaim the seat).
        #
        # The FINDING stays: the enrolled devices are a real fact today and the customer may
        # well decide not to reclaim. Only the euro figure goes, and the disclosure is
        # APPENDED rather than a text rewrite -- 110's own rewrite had to be narrowed after it
        # produced a malformed sentence on one of its tags. That constraint is far easier
        # here: this scenario emits exactly one rec, one tag and one category, and the only
        # variable part of its text is whether the device-licence figure is quoted, so a
        # single sentence fits every shape it can produce. It also points at 'removing the
        # enrollment', which the card's own text already offers as an option.
        #
        # Savings-aware via Test-AnyFullRemovalClaimed, so a 050 RIGHT-SIZE NO_ACTIVITY (which
        # stamps Metadata.NoActRightsizeSave) is deliberately NOT a claim: that seat keeps a
        # cheaper licence and its devices stay enrolled, so the entitlement is still owed.
        # Gated on IsLicensed so this and B1 above can never both touch the rec.
        # Test-DisabledForRemoval is deliberately NOT used: :19 already early-returns on a
        # disabled account, which is strictly stronger, so the guard could never fire.
        # Capitalised after the preceding period so both dashboards split it onto its own
        # bullet.
        if ($ctx.IsLicensed -and (Test-AnyFullRemovalClaimed $priorResults)) {
            $rec.ComplianceCost = 0
            $rec.Text += " This account is also flagged for license removal elsewhere in this assessment, so no compliance cost is booked here -- if the license is reclaimed, removing the enrollment is more realistic than purchasing an Intune entitlement for an unlicensed account."
        }
        $rec.Confidence = 'High'
        $rec.Tier       = 3
        $rec.Priority   = 227
        return $rec
    }
}
