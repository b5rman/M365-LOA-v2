# 235-OneDriveKioskWaste.ps1 - Frontline user approaching OneDrive Kiosk ceiling
# Matrix: F1/F3 include OneDrive Kiosk (2 GB)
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
        if ($priorResults.ContainsKey('DORMANT') -or $priorResults.ContainsKey('NEVER_SIGNED_IN') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('DISABLED_ACCOUNT') -or
            $priorResults.ContainsKey('STALE_SIGNIN') -or $priorResults.ContainsKey('DEVICE_ACCOUNT') -or
            $priorResults.ContainsKey('AUTOMATION_ACCOUNT') -or $priorResults.ContainsKey('DORMANT_ADMIN')) { return $null }

        # Only frontline SKUs with OneDrive Kiosk (2 GB)
        $kioskSkus = @('SPE_F1','DESKLESSPACK')
        $hasKioskSku = @($ctx.SkuList | Where-Object { $_ -in $kioskSkus }).Count -gt 0
        if (-not $hasKioskSku) { return $null }

        # Check OneDrive storage
        if ($null -eq $ctx.ODStorageMB -or $ctx.ODStorageMB -lt 1500) { return $null }  # < 1.5 GB = not at risk

        $usagePct = [math]::Round($ctx.ODStorageMB / 2048 * 100, 0)  # 2 GB = 2048 MB
        $rec = [Recommendation]::new()
        $rec.Text = "Frontline user has a 2 GB OneDrive Kiosk limit and is currently using $($ctx.ODStorageMB.ToString('N0')) MB ($usagePct%). If storage needs continue to grow, data loss may occur at the ceiling. Upgrading to a license with OneDrive Plan 1 (1 TB), or migrating files to a shared location, may be worth considering."
        $rec.Savings = 0; $rec.Confidence = 'High'; $rec.Tier = 2
        return $rec
    }
}
