# 170-StorageWarnings.ps1 — Mailbox and OneDrive storage ceiling warnings
# Source: M365-LOA.ps1 lines 5148-5210
@{
    Tag = 'STORAGE_WARNING'; Category = 'Storage Warning'; Tier = 2; Confidence = 'High'; Priority = 170
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        $results = [System.Collections.Generic.List[Recommendation]]::new()

        $mbSizeMB = $ctx.MailboxSizeMB

        # EXO Plan 1 storage ceiling (50 GB)
        $hasExoPlan1Only = ($ctx.HasExchangeEntitlement -and
            $ctx.EffectiveSkuSet.Contains("EXCHANGESTANDARD") -and
            -not $ctx.EffectiveSkuSet.Contains("EXCHANGEENTERPRISE"))
        if ($hasExoPlan1Only -and $null -ne $mbSizeMB -and $mbSizeMB -ge 46080) {
            $pctUsed = [math]::Round($mbSizeMB / 51200 * 100, 0)
            $mbDisplay = if ($mbSizeMB -ge 1024) { "$([math]::Round($mbSizeMB / 1024, 1)) GB" } else { "${mbSizeMB} MB" }
            $rec = [Recommendation]::new()
            $rec.Tag = 'MAILBOX_STORAGE'; $rec.Text = "MAILBOX STORAGE WARNING - mailbox is $mbDisplay (${pctUsed}% of 50 GB Plan 1 limit). Mail flow stops at 50 GB. Consider adding Exchange Online Archiving add-on or upgrading to Plan 2."
            $rec.Savings = 0; $rec.Confidence = 'High'; $rec.Tier = 2
            $results.Add($rec)
        }

        # EXO Plan 2 storage ceiling (100 GB)
        $hasExoPlan2OrHigher = $ctx.EffectiveSkuSet.Contains("EXCHANGEENTERPRISE")
        if ($hasExoPlan2OrHigher -and $null -ne $mbSizeMB -and $mbSizeMB -ge 92160) {
            $pctUsed = [math]::Round($mbSizeMB / 102400 * 100, 0)
            $mbDisplay = if ($mbSizeMB -ge 1024) { "$([math]::Round($mbSizeMB / 1024, 1)) GB" } else { "${mbSizeMB} MB" }
            $rec = [Recommendation]::new()
            $rec.Tag = 'MAILBOX_STORAGE'; $rec.Text = "MAILBOX STORAGE WARNING - primary mailbox is $mbDisplay (${pctUsed}% of 100 GB limit). Auto-expanding archive only covers the archive mailbox. Consider moving data to archive."
            $rec.Savings = 0; $rec.Confidence = 'High'; $rec.Tier = 2
            $results.Add($rec)
        }

        # Kiosk storage ceiling (2 GB)
        $hasKioskExchange = ($ctx.EffectiveSkuSet.Contains("EXCHANGEDESKLESS") -and -not $ctx.EffectiveSkuSet.Contains("EXCHANGESTANDARD") -and -not $ctx.EffectiveSkuSet.Contains("EXCHANGEENTERPRISE"))
        if ($hasKioskExchange -and $null -ne $mbSizeMB -and $mbSizeMB -ge 1843) {
            $pctUsed = [math]::Round($mbSizeMB / 2048 * 100, 0)
            $mbDisplay = if ($mbSizeMB -ge 1024) { "$([math]::Round($mbSizeMB / 1024, 1)) GB" } else { "${mbSizeMB} MB" }
            $rec = [Recommendation]::new()
            $rec.Tag = 'MAILBOX_STORAGE'; $rec.Text = "MAILBOX STORAGE WARNING - Kiosk mailbox is $mbDisplay (${pctUsed}% of 2 GB limit). Consider upgrading to Exchange Plan 1."
            $rec.Savings = 0; $rec.Confidence = 'High'; $rec.Tier = 2
            $results.Add($rec)
        }

        # OneDrive 1 TB ceiling
        $odStorageMB = $ctx.ODStorageMB
        if ($null -ne $odStorageMB -and $odStorageMB -ge 972800) {
            $odGB = [math]::Round($odStorageMB / 1024, 1)
            $pctUsed = [math]::Round($odStorageMB / 1048576 * 100, 0)
            $rec = [Recommendation]::new()
            $rec.Tag = 'ONEDRIVE_STORAGE'; $rec.Text = "ONEDRIVE STORAGE WARNING - OneDrive is ${odGB} GB (${pctUsed}% of 1 TB limit). Sync will break at capacity. Consider OneDrive Plan 2 or E3/E5 suite."
            $rec.Savings = 0; $rec.Confidence = 'High'; $rec.Tier = 2
            $results.Add($rec)
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
