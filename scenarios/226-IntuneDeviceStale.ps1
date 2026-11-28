# 226-IntuneDeviceStale.ps1 - Per-device Intune license shelfware via device sync state
# Detects: users with INTUNE_A_D (per-device Intune) where every enrolled device is
# either stale (no sync in 90+ days) or never-synced (lastSync == enrolledDateTime,
# i.e. provisioned but never connected -- usually a failed delivery or stuck enrollment).
# Co-fires intentionally with DEVICE_ACCOUNT (028-DeviceAccount): the kiosk classification
# carries Savings=0 and policy-scope guidance, while INTUNE_DEVICE_STALE carries the real
# reclaim signal (Savings>0) for a kiosk whose device has stopped syncing. The customer
# sees both -- the categorization and the actionable license reclaim.
# Distinct from 225-IntuneShelfware (license + 0 enrolled devices) -- 226 covers
# license + N enrolled devices that aren't actually being used.
@{
    Tag = 'INTUNE_DEVICE_STALE'; Category = 'Intune Device Reclaim'; Tier = 2; Confidence = 'Medium'; Priority = 226
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)

        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null }
        # NOTE: We do NOT dedupe against DEVICE_ACCOUNT here. DEVICE_ACCOUNT carries
        # Savings=0 (categorization only, "this is a kiosk"); 226 carries the real
        # reclaim signal (Savings>0, "the kiosk's device is dead"). They are
        # complementary -- a stale-device kiosk should surface both findings so the
        # customer sees both the classification and the reclaim opportunity.

        # BF-035: defer when an earlier scenario has already claimed this seat for a full-cost
        # removal. This is a contradictory-ADVICE fix, not a double-count one -- OutputWriter
        # resets the accumulator and takes the MAX over Tier-1 figures, so this scenario's
        # Tier-2 euros were always discarded on such a row. The money was right; the card told
        # the reader to reclaim a per-device licence on a seat another card proposes to
        # unlicense outright.
        #
        # Savings-aware BY DESIGN, and the distinction is load-bearing: a FLAT removal takes the
        # licence away, so the device-reclaim advice is void; a 050 RIGHT-SIZE leaves a cheaper
        # licence in place, INTUNE_A_D survives it untouched, and the stale device is still a
        # real separately-actionable reclaim. Test-AnyFullRemovalClaimed draws exactly that line
        # via the NoActRightsizeSave stamp. BF-051's presence-based rule governs double-COUNTING,
        # which cannot happen here, so it does not apply.
        #
        # Placed ABOVE the branch selection deliberately: this scenario emits two tags across
        # three branches (:75 never-synced, :96 stale, :116 mixed), so a guard inside any one of
        # them would leave the other two live.
        #
        # NOT added, on purpose: Test-DisabledForRemoval (:18 already returns on
        # -not IsAccountEnabled, which is strictly stronger -- a guard that cannot fire is dead
        # code), and any DEVICE_ACCOUNT check (see the note above: that co-fire is designed).
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        if (Test-AnyFullRemovalClaimed -PriorResults $priorResults -HoldSafe) { return $null }
        # LEGACY_SERVICE (2026-10-02, the opposite-Exchange-routes follow-up; found in round 1):
        # unlike the removals above, 130 is a Tier-2 card, so OutputWriter SUMS it with this one
        # rather than replacing both with the larger figure. It books this whole stack, the
        # device licence included, against one Exchange plan -- a stale device licence beside
        # M365 E3 on a POP3-only account read 455.88 + 21.84, the 21.84 counted twice.
        # Savings-aware.
        if (Test-LegacyServiceReplacementBooked $priorResults) { return $null }
        # FORWARDING_MAILBOX (2026-10-05, the downgrades beside the forward-only reclaim; Fable round 1):
        # 135 is a Tier-2 card too, and its Mail Contact conversion frees this whole stack, the device
        # licence included -- the same seat with a forward in 130's place read 497.88 + 21.84 on a
        # 497.88 stack. Savings-aware.
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        if (Test-ForwardingReclaimBooked $priorResults -HoldSafe) { return $null }

        # Scope: INTUNE_A_D only. User-based Intune (E3/F3/SPB/EMS) bundled licenses
        # are not separately reclaimable, so flagging them is not actionable.
        if ($ctx.SkuList -notcontains 'INTUNE_A_D') { return $null }

        # Need device data loaded
        $managedDevicesLoaded = if ($tenant.ContainsKey('ManagedDevicesLoaded')) { $tenant.ManagedDevicesLoaded } else { $false }
        if (-not $managedDevicesLoaded) { return $null }
        if ($ctx.ManagedDeviceCount -le 0) { return $null }

        # Pricing guard: INTUNE_A_D is a per-device SKU. Falling back to INTUNE_A
        # (per-user, ~4x higher) would inflate savings -- if device pricing isn't
        # known, skip the recommendation entirely.
        $deviceCost = Get-SkuMonthlyPrice 'INTUNE_A_D'
        if ($deviceCost -le 0) { return $null }
        $deviceAnnual = [math]::Round($deviceCost * 12, 2)
        $E = [char]0x20AC
        $deviceWord = if ($ctx.ManagedDeviceCount -eq 1) { 'device' } else { 'devices' }

        # Sub-tag selection (mutually exclusive):
        # 1. NEVER_SYNCED: ALL devices were provisioned but never connected
        # 2. STALE: ALL devices have not synced in 90+ days
        # 3. Mixed unhealthy: every device is EITHER never-synced OR stale (no
        #    overlap with either pure case), i.e. none are actively syncing --
        #    the license is still unjustified even though the failure mode
        #    isn't uniform across devices.
        # If a user has a mix that includes at least one actively-syncing
        # device, do NOT fire -- the active device justifies the license.
        $allNeverSynced = ($ctx.ManagedDeviceNeverSyncedCount -ge $ctx.ManagedDeviceCount)
        $allStale       = ($ctx.ManagedDeviceStaleCount       -ge $ctx.ManagedDeviceCount)
        $allUnhealthy   = (($ctx.ManagedDeviceNeverSyncedCount + $ctx.ManagedDeviceStaleCount) -ge $ctx.ManagedDeviceCount)

        # Co-license enrichment: when the user also holds endpoint-Defender add-ons that
        # only protect the same stale/never-synced device(s), surface that waste in the
        # rec text. Savings stay at $deviceAnnual to avoid double-counting if 230-DefenderOverlap
        # or other scenarios later fire on the same SKUs -- this is a text-only enrichment.
        # MDE_LITE is the real Graph skuPartNumber for Defender for Endpoint P1 --
        # DEFENDER_ENDPOINT_P1 is only a friendly-name/alias-table key, never a value
        # ctx.SkuList actually contains (ctx.SkuList is raw Get-MgSubscribedSku output).
        $endpointDefenderSkus = @('MDATP_XPLAT', 'WIN_DEF_ATP', 'MDE_LITE', 'MDE_SMB')
        $coAnnual = 0
        $coNames  = @()
        foreach ($co in @($ctx.SkuList | Where-Object { $_ -in $endpointDefenderSkus })) {
            $coMonthly = Get-SkuMonthlyPrice $co
            if ($coMonthly -gt 0) {
                $coAnnual += [math]::Round($coMonthly * 12, 2)
                $coNames  += (Resolve-SkuFriendlyName $co)
            }
        }

        if ($allNeverSynced) {
            $daysSinceEnroll = $null
            $enrollNote = if ($ctx.ManagedDeviceOldestSync) {
                # OldestSync is already a Kind=Utc [datetime] from EntraCollection (audit #11);
                # no re-cast needed -- a bare [datetime] cast would re-introduce Kind=Local skew.
                $daysSinceEnroll = [math]::Round(([datetime]::UtcNow - $ctx.ManagedDeviceOldestSync).TotalDays, 0)
                " enrolled ${daysSinceEnroll}d ago, never connected"
            } else { ' no sync record' }
            $rec = [Recommendation]::new()
            $rec.Tag        = 'INTUNE_DEVICE_NEVER_SYNCED'
            $rec.Category   = 'Intune Device Reclaim'
            $rec.Text       = "Never-synced device -- $($ctx.ManagedDeviceCount) enrolled Intune $deviceWord,$enrollNote. Typically indicates failed provisioning or undelivered hardware. Consider reclaiming the per-device Intune license or investigating the $deviceWord."
            if ($coAnnual -gt 0) {
                $fullStack = [math]::Round($deviceAnnual + $coAnnual, 2)
                $rec.Text += " Plus $E$($coAnnual.ToString('N2', [cultureinfo]::InvariantCulture))/yr in $($coNames -join ', ') covering the same never-connected $deviceWord -- full stack reclaim is $E$($fullStack.ToString('N2', [cultureinfo]::InvariantCulture))/yr."
            }
            $rec.Savings    = $deviceAnnual
            $rec.Confidence = 'High'
            $rec.Tier       = 2
            $rec.Priority   = 226
            return $rec
        } elseif ($allStale) {
            $rec = [Recommendation]::new()
            $rec.Tag        = 'INTUNE_DEVICE_STALE'
            $rec.Category   = 'Intune Device Reclaim'
            $daysSince = $null
            $syncNote = if ($ctx.ManagedDeviceOldestSync) {
                $daysSince = [math]::Round(([datetime]::UtcNow - $ctx.ManagedDeviceOldestSync).TotalDays, 0)
                $oldestStr = $ctx.ManagedDeviceOldestSync.ToString('yyyy-MM-dd')
                " last sync $oldestStr (${daysSince}d ago, threshold 90d)"
            } else { ' no sync record (threshold 90d)' }
            $rec.Text       = "Stale device -- $($ctx.ManagedDeviceCount) enrolled Intune $deviceWord,$syncNote. Consider reclaiming the per-device Intune license or investigating the $deviceWord."
            if ($coAnnual -gt 0) {
                $fullStack = [math]::Round($deviceAnnual + $coAnnual, 2)
                $rec.Text += " Plus $E$($coAnnual.ToString('N2', [cultureinfo]::InvariantCulture))/yr in $($coNames -join ', ') covering the same stale $deviceWord -- full stack reclaim is $E$($fullStack.ToString('N2', [cultureinfo]::InvariantCulture))/yr."
            }
            $rec.Savings    = $deviceAnnual
            $rec.Confidence = 'Medium'
            $rec.Tier       = 2
            $rec.Priority   = 226
            return $rec
        } elseif ($allUnhealthy) {
            # Mixed case: no device is uniformly never-synced or uniformly stale
            # across the whole fleet, but every device is one or the other --
            # none are actively syncing, so the license is still unjustified.
            $rec = [Recommendation]::new()
            $rec.Tag        = 'INTUNE_DEVICE_STALE'
            $rec.Category   = 'Intune Device Reclaim'
            $rec.Text       = "Unhealthy devices -- $($ctx.ManagedDeviceCount) enrolled Intune $deviceWord, $($ctx.ManagedDeviceNeverSyncedCount) never connected and $($ctx.ManagedDeviceStaleCount) stale (no sync in 90+ days); none actively syncing. Consider reclaiming the per-device Intune license or investigating the $deviceWord."
            if ($coAnnual -gt 0) {
                $fullStack = [math]::Round($deviceAnnual + $coAnnual, 2)
                $rec.Text += " Plus $E$($coAnnual.ToString('N2', [cultureinfo]::InvariantCulture))/yr in $($coNames -join ', ') covering the same unhealthy $deviceWord -- full stack reclaim is $E$($fullStack.ToString('N2', [cultureinfo]::InvariantCulture))/yr."
            }
            $rec.Savings    = $deviceAnnual
            $rec.Confidence = 'Medium'
            $rec.Tier       = 2
            $rec.Priority   = 226
            return $rec
        }

        return $null
    }
}
