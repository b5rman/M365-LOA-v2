# 028-DeviceAccount.ps1 - Device-bound kiosk account classification
# Detects shared/kiosk terminals authenticated by their enrolled device rather than
# by an interactive human sign-in. The defining signal is SkuList shape: only
# device-class licenses (per-device Intune + endpoint Defender) and no productivity
# entitlement.
#
# Runs at Priority 28 (between 025-NonHumanPremium and 030-NeverSignedIn) so the
# priorResults['DEVICE_ACCOUNT'] suppression check works in 030/040/050/110/140/142/280.
# Fires regardless of dormancy -- recent-sign-in kiosks are still kiosks. The typical
# path for CA/MDO policy scope on a device account is exclusion after an
# administrator's security review; the licence (Entra ID P1, P2 for risk-based
# policies, or MDO P1) is named as the alternative, and neither this card nor
# 110-ComplianceGaps books a compliance cost for it.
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

        # Build the rec text from compact, data-driven fragments. The previous version
        # had ~80 words of mostly boilerplate; this one uses the actual device-sync data
        # we already collect and drops information already in adjacent CSV columns.

        # 1. Device-state phrase (uses real ManagedDeviceCount / ManagedDeviceOldestSync)
        $managedDevicesLoaded = if ($tenant -and $tenant.ContainsKey('ManagedDevicesLoaded')) { $tenant.ManagedDevicesLoaded } else { $false }
        $deviceFragment = ''
        if ($managedDevicesLoaded) {
            if ($ctx.ManagedDeviceCount -eq 0) {
                $deviceFragment = ' -- no Intune device enrolled'
            } else {
                $deviceWord = if ($ctx.ManagedDeviceCount -eq 1) { 'device' } else { 'devices' }
                # RC6 ord 14: OldestSync is the STALEST device in a multi-device fleet (or, per
                # EntraCollection's contract, the ENROLLMENT date when every device is
                # never-synced) -- never "last sync". Mirror 226-IntuneDeviceStale's 3-way split:
                # all-never-synced -> phrase as enrollment; else -> the fleet's most-recent sync
                # (NewestSync); else -> unknown fallback (unchanged).
                $allNeverSynced = ($ctx.ManagedDeviceNeverSyncedCount -ge $ctx.ManagedDeviceCount)
                if ($allNeverSynced -and $ctx.ManagedDeviceOldestSync) {
                    $daysSince = [math]::Round(([datetime]::UtcNow - $ctx.ManagedDeviceOldestSync).TotalDays, 0)
                    $deviceFragment = " -- $($ctx.ManagedDeviceCount) $deviceWord, enrolled ${daysSince}d ago, never connected"
                } elseif ($ctx.ManagedDeviceNewestSync) {
                    $daysSince = [math]::Round(([datetime]::UtcNow - $ctx.ManagedDeviceNewestSync).TotalDays, 0)
                    $syncDate  = $ctx.ManagedDeviceNewestSync.ToString('yyyy-MM-dd')
                    $deviceFragment = " -- $($ctx.ManagedDeviceCount) $deviceWord, most recent sync $syncDate (${daysSince}d ago)"
                } else {
                    $deviceFragment = " -- $($ctx.ManagedDeviceCount) $deviceWord, sync date unknown"
                }
            }
        } else {
            # The card still holds (the license shape is measured), but it says nothing of devices it never read.
            $deviceFragment = ' -- Intune device enrollment could not be checked this run'
        }

        # 2. Policy-scope phrase + advisory path-guidance (only when there's a scope to talk about)
        # Distinct names per source; general policies need Entra ID P1, risk-based ones Entra ID P2 (which includes P1).
        $deviceScope = Get-LoaCaEvidenceView $ctx
        $caCount = $deviceScope.General.Count
        $riskCount = $deviceScope.Risk.Count
        if ($deviceScope.Source -eq 'Legacy') {
            # Older contexts only have delimited names. Mapped counts use policy
            # identity, so a semicolon in a real policy name is not a separator.
            $caCount = @($deviceScope.General.Labels -split ';' | ForEach-Object { $_.Trim() } | Where-Object { $_ } | Sort-Object -Unique).Count
            $riskCount = @($deviceScope.Risk.Labels -split ';' | ForEach-Object { $_.Trim() } | Where-Object { $_ } | Sort-Object -Unique).Count
        }
        # MDO's mailbox-delivery protections (Safe Attachments/Anti-phish) act on mail
        # delivered to a mailbox; Safe Links for Office apps requires a licensed,
        # signed-in Office/Teams client -- neither surface exists on a device-only kiosk
        # account (the SkuList gate above admits no Exchange/Office/Teams entitlement).
        # Gate on ctx.MailboxType so the domain-scope MDO fallback doesn't price MDO P1
        # as a remedy for a protection surface this account structurally can't use
        # (mirrors 010-DisabledAccount.ps1's identical mailbox-presence gate; issue #44).
        $mdoCount = if ($ctx.MdoCoverageNonBuiltIn -and $ctx.MdoPolicyCoverage -and $ctx.MailboxType) {
            @($ctx.MdoPolicyCoverage -split ';\s*' | Where-Object { $_.Trim() -and $_.Trim() -ne 'BuiltInProtection' }).Count
        } else { 0 }
        $scopeFragment = ''
        $pathFragment  = ''
        if ($caCount -gt 0 -or $riskCount -gt 0 -or $mdoCount -gt 0) {
            $parts = @()
            if ($caCount   -gt 0) { $parts += "$caCount CA $(if ($caCount -eq 1) { 'policy' } else { 'policies' })" }
            if ($riskCount -gt 0) { $parts += "$riskCount risk-based CA $(if ($riskCount -eq 1) { 'policy' } else { 'policies' })" }
            if ($mdoCount  -gt 0) { $parts += "$mdoCount MDO $(if ($mdoCount -eq 1) { 'policy' } else { 'policies' })" }
            $scopeFragment = " -- in scope of $($parts -join ' + ')"
            # The alternative-license list follows the scope phrase: naming an add-on the account
            # isn't in scope for would price a remedy for a gap that doesn't exist (ordinal 15,
            # RC7). Entra ID P2 includes P1, so a risk-based policy names P2 alone.
            $altLicenses = @()
            if ($riskCount -gt 0) { $altLicenses += 'Entra ID P2' }
            elseif ($caCount -gt 0) { $altLicenses += 'Entra ID P1' }
            if ($mdoCount -gt 0) { $altLicenses += 'MDO P1' }
            $pathFragment  = " Typical path: exclude the account from CA/MDO policy scope after an administrator has reviewed its security requirements; alternative: license up with $($altLicenses -join ' + ') if scope exclusion isn't feasible (a plan that includes the same entitlement also qualifies)."
        }

        # 3. Action conditional on device state
        $actionFragment = ''
        if ($managedDevicesLoaded) {
            if ($ctx.ManagedDeviceCount -eq 0) {
                $actionFragment = ' Review whether a device was ever provisioned.'
            } elseif ($ctx.IsDormant) {
                # Suppress the "confirm device is still in service" caution when
                # 226-IntuneDeviceStale will fire (all enrolled devices already
                # stale or never-synced) -- it gives a definitive reclaim path
                # and the soft caution would contradict it.
                $stale = [int]$ctx.ManagedDeviceStaleCount
                $never = [int]$ctx.ManagedDeviceNeverSyncedCount
                $count = [int]$ctx.ManagedDeviceCount
                $allStale = ($count -gt 0) -and (($stale -ge $count) -or ($never -ge $count))
                if (-not $allStale) {
                    $actionFragment = ' Confirm device is still in service before any change.'
                }
            }
            # Active device-managed account with a recently-syncing device --
            # no extra action needed.
        } else {
            $actionFragment = ' Verify that a device is enrolled and in service before any change.'
        }

        $rec = [Recommendation]::new()
        $rec.Tag        = 'DEVICE_ACCOUNT'
        $rec.Category   = 'Device Account Review'
        $rec.Priority   = 28
        $rec.Tier       = 2
        $rec.Confidence = 'Review'
        $rec.Savings    = 0
        $rec.Text       = "Device-managed account$deviceFragment$scopeFragment.$pathFragment$actionFragment"

        return $rec
    }
}
