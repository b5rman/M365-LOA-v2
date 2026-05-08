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
    Tag = 'INTUNE_DEVICE_STALE'; Category = 'Intune Shelfware'; Tier = 2; Confidence = 'Medium'; Priority = 226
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
        # If a user has a mix (some stale, some active), do NOT fire -- the active
        # device justifies the license.
        $allNeverSynced = ($ctx.ManagedDeviceNeverSyncedCount -ge $ctx.ManagedDeviceCount)
        $allStale       = ($ctx.ManagedDeviceStaleCount       -ge $ctx.ManagedDeviceCount)

        # Co-license enrichment: when the user also holds endpoint-Defender add-ons that
        # only protect the same stale/never-synced device(s), surface that waste in the
        # rec text. Savings stay at $deviceAnnual to avoid double-counting if 230-DefenderOverlap
        # or other scenarios later fire on the same SKUs -- this is a text-only enrichment.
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
            $verb = if ($ctx.ManagedDeviceCount -eq 1) { 'has' } else { 'have' }
            $daysSinceEnroll = $null
            $enrolledNote = if ($ctx.ManagedDeviceOldestSync) {
                $daysSinceEnroll = [math]::Round(([datetime]::UtcNow - [datetime]$ctx.ManagedDeviceOldestSync).TotalDays, 0)
                " (enrolled $daysSinceEnroll days ago, never connected)"
            } else { ' (no sync record)' }
            $rec = [Recommendation]::new()
            $rec.Tag        = 'INTUNE_DEVICE_NEVER_SYNCED'
            $rec.Category   = 'Intune Shelfware'
            $rec.Text       = "User has $($ctx.ManagedDeviceCount) enrolled Intune $deviceWord that $verb never synced$enrolledNote. Per-device Intune license (INTUNE_A_D) is paid but unused -- typically indicates a failed provisioning or undelivered hardware. Annual cost: $E$($deviceAnnual.ToString('N2'))."
            if ($coAnnual -gt 0) {
                $rec.Text += " The user also holds $E$($coAnnual.ToString('N2'))/yr in $($coNames -join ', ') covering the same never-connected $deviceWord -- consider reclaiming the full license stack."
            }
            $rec.Savings    = $deviceAnnual
            $rec.Confidence = 'High'
            $rec.Tier       = 2
            $rec.Priority   = 226
            return $rec
        } elseif ($allStale) {
            $rec = [Recommendation]::new()
            $rec.Tag        = 'INTUNE_DEVICE_STALE'
            $rec.Category   = 'Intune Shelfware'
            $daysSince = $null
            $oldestNote = if ($ctx.ManagedDeviceOldestSync) {
                $daysSince = [math]::Round(([datetime]::UtcNow - [datetime]$ctx.ManagedDeviceOldestSync).TotalDays, 0)
                $oldestStr = ([datetime]$ctx.ManagedDeviceOldestSync).ToString('yyyy-MM-dd')
                " (last sync: $oldestStr, $daysSince days ago)"
            } else { '' }
            $rec.Text       = "User has $($ctx.ManagedDeviceCount) enrolled Intune $deviceWord but none have synced in the last 90 days$oldestNote. The $deviceWord may be retired or stuck -- consider reclaiming the per-device Intune license (INTUNE_A_D, $E$($deviceAnnual.ToString('N2'))/yr) or investigating the $deviceWord. Annual cost: $E$($deviceAnnual.ToString('N2'))."
            if ($coAnnual -gt 0) {
                $staleClause = if ($daysSince) { "the same $daysSince-day stale $deviceWord" } else { "the same stale $deviceWord" }
                $rec.Text += " The user also holds $E$($coAnnual.ToString('N2'))/yr in $($coNames -join ', ') covering $staleClause -- consider reclaiming the full license stack."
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
