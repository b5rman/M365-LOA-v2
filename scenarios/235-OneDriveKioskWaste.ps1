# 235-OneDriveKioskWaste.ps1 — Frontline user approaching OneDrive Kiosk ceiling
# Matrix: F1/F3 include OneDrive Kiosk (2 GB)
@{
    Tag = 'OD_KIOSK_WASTE'; Category = 'OneDrive Kiosk Risk'; Tier = 2; Confidence = 'High'; Priority = 235
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }

        # Only frontline SKUs with OneDrive Kiosk (2 GB)
        $kioskSkus = @('SPE_F1','M365_F1','M365_F1_COMM','DESKLESSPACK')
        $hasKioskSku = @($ctx.SkuList | Where-Object { $_ -in $kioskSkus }).Count -gt 0
        if (-not $hasKioskSku) { return $null }

        # Check OneDrive storage
        if ($null -eq $ctx.ODStorageMB -or $ctx.ODStorageMB -lt 1500) { return $null }  # < 1.5 GB = not at risk

        $usagePct = [math]::Round($ctx.ODStorageMB / 2048 * 100, 0)  # 2 GB = 2048 MB
        $rec = [Recommendation]::new()
        $rec.Text = "ONEDRIVE STORAGE RISK - this Frontline user has a 2 GB OneDrive Kiosk limit and is currently using $($ctx.ODStorageMB.ToString('N0')) MB ($usagePct%). If storage needs continue to grow, data loss may occur when the ceiling is reached. Consider whether this user needs a license with OneDrive Plan 1 (1 TB), or whether files should be migrated to a shared location."
        $rec.Savings = 0; $rec.Confidence = 'High'; $rec.Tier = 2
        return $rec
    }
}
