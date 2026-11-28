# 235-OneDriveKioskWaste.ps1 - Frontline user approaching OneDrive Kiosk ceiling
# Matrix: F1/F3 include OneDrive Kiosk (2 GB) -- gated on the SHAREPOINTDESKLESS
# service-plan token (via ctx.EffectiveSkuSet) rather than a hardcoded SKU partnumber
# list, so every F1/F3 variant (incl. EEA/no-Teams) is covered automatically since
# suiteIncludes already expands each variant to this token.
@{
    Tag = 'OD_KIOSK_WASTE'; Category = 'OneDrive Kiosk Risk'; Tier = 2; Confidence = 'High'; Priority = 235
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }

        # Suppress when a Tier 1 reclaim category has already fired -- the "if storage
        # needs continue to grow" framing assumes ongoing user activity. For dormant /
        # never-signed-in / no-activity / disabled / stale-signin / device-only / automation
        # accounts, storage growth is not happening; the rec becomes upsell noise on top
        # of the headline reclaim. Same suppression pattern as 142 and 280.
        if ($priorResults.ContainsKey('DORMANT') -or $priorResults.ContainsKey('NEVER_SIGNED_IN') -or $priorResults.ContainsKey('ONBOARDING_WATCH') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $priorResults.ContainsKey('DISABLED_ACCOUNT') -or
            $priorResults.ContainsKey('STALE_SIGNIN') -or $priorResults.ContainsKey('DEVICE_ACCOUNT') -or
            $priorResults.ContainsKey('AUTOMATION_ACCOUNT') -or $priorResults.ContainsKey('DORMANT_ADMIN')) { return $null }
        # 2026-10-09 route ruling: advice about using or fitting a licence that a booked whole-account route removes is void (Helpers' Test-WholeAccountRouteBooked: savings-aware, no hold-safe reading).
        if (Test-WholeAccountRouteBooked $priorResults) { return $null }

        # Only frontline SKUs with OneDrive Kiosk (2 GB) -- SHAREPOINTDESKLESS is the
        # service-plan token every F1/F3 SKU (incl. EEA/no-Teams variants) expands to
        # via suiteIncludes; OneDrive Kiosk storage rides along with SharePoint Kiosk.
        if (-not $ctx.EffectiveSkuSet.Contains('SHAREPOINTDESKLESS')) { return $null }
        # RC6 ord 80: EffectiveSkuSet is a pure additive UNION across every held SKU -- an
        # F1/F3 co-held with any suite that also carries a real SharePoint Plan 1/2
        # entitlement (E1/E3/E5/Business/standalone SharePoint) still shows
        # SHAREPOINTDESKLESS from the F-series expansion, but the account's real OneDrive
        # quota is 1 TB+ (rides with SPO Plan 1/2), not the 2 GB Kiosk ceiling this
        # scenario assumes. WACONEDRIVESTANDARD/WACONEDRIVEENTERPRISE are NOT checked here
        # -- verified against M365SkuData.json that no suite's suiteIncludes ever contains
        # either token, so guarding on them would be dead code.
        if ($ctx.EffectiveSkuSet.Contains('SHAREPOINTSTANDARD') -or $ctx.EffectiveSkuSet.Contains('SHAREPOINTENTERPRISE')) { return $null }

        # Check OneDrive storage
        if ($null -eq $ctx.ODStorageMB -or $ctx.ODStorageMB -lt 1500) { return $null }  # < 1.5 GB = not at risk

        $usagePct = [math]::Round($ctx.ODStorageMB / 2048 * 100, 0)  # 2 GB = 2048 MB
        # Display in GB once the raw MB figure passes 1024 -- otherwise a value like
        # "3,842 MB" renders as "3.842 MB" under European locale and reads as ~4 MB.
        $odDisplay = if ($ctx.ODStorageMB -ge 1024) {
            "$([math]::Round([decimal]$ctx.ODStorageMB / 1024, 1)) GB"
        } else {
            "$($ctx.ODStorageMB.ToString('N0', [cultureinfo]::InvariantCulture)) MB"
        }
        $rec = [Recommendation]::new()
        if ($usagePct -ge 100) {
            # Already past the ceiling -- forward-conditional framing ("if it grows...")
            # is wrong here. Sync is already rejecting writes; existing data is preserved
            # by Microsoft and is not lost on a license downgrade.
            $rec.Text = "Frontline user has a 2 GB OneDrive Kiosk limit and is currently using $odDisplay (${usagePct}%). OneDrive is over the licensed quota -- new uploads and local sync changes will be rejected by the server, while existing data remains in place. This typically occurs after a license downgrade from a plan that included OneDrive Plan 1 (E3, Business Standard, Business Premium -- 1 TB). Restoring the user to a license with OneDrive Plan 1, or migrating files to a shared location, may be worth considering."
        } else {
            $rec.Text = "Frontline user has a 2 GB OneDrive Kiosk limit and is currently using $odDisplay (${usagePct}%). If storage needs continue to grow, sync will stop at the ceiling. Upgrading to a license with OneDrive Plan 1 (1 TB), or migrating files to a shared location, may be worth considering."
        }
        $rec.Savings = 0; $rec.Confidence = 'High'; $rec.Tier = 2
        return $rec
    }
}
