# 170-StorageWarnings.ps1 - Mailbox and OneDrive storage ceiling warnings
# Source: M365-LOA.ps1 lines 5148-5210
@{
    Tag = 'STORAGE_WARNING'; Category = 'Storage Warning'; Tier = 2; Confidence = 'High'; Priority = 170
    DependsOn = @('ActivityData')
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
            $emailCtx = if ($ctx.EmailTotal -gt 0) { ", $($ctx.EmailTotal) emails in the report period ($($ctx.EmailIntensity) intensity)" } else { "" }
            $rec = [Recommendation]::new()
            $rec.Tag = 'MAILBOX_STORAGE'; $rec.Category = 'Mailbox Storage Warning'
            $rec.Text = "Mailbox is $mbDisplay (${pctUsed}% of 50 GB Plan 1 limit)$emailCtx. Mail flow stops at 50 GB. Adding Exchange Online Archiving or upgrading to Plan 2 may be worth considering."
            $rec.Savings = 0; $rec.Confidence = 'High'; $rec.Tier = 2
            $results.Add($rec)
        }

        # EXO Plan 2 storage ceiling (100 GB)
        $hasExoPlan2OrHigher = $ctx.EffectiveSkuSet.Contains("EXCHANGEENTERPRISE")
        if ($hasExoPlan2OrHigher -and $null -ne $mbSizeMB -and $mbSizeMB -ge 92160) {
            $pctUsed = [math]::Round($mbSizeMB / 102400 * 100, 0)
            $mbDisplay = if ($mbSizeMB -ge 1024) { "$([math]::Round($mbSizeMB / 1024, 1)) GB" } else { "${mbSizeMB} MB" }
            $emailCtx2 = if ($ctx.EmailTotal -gt 0) { ", $($ctx.EmailTotal) emails in the report period ($($ctx.EmailIntensity) intensity)" } else { "" }
            $rec = [Recommendation]::new()
            $rec.Tag = 'MAILBOX_STORAGE'; $rec.Category = 'Mailbox Storage Warning'
            $rec.Text = "Primary mailbox is $mbDisplay (${pctUsed}% of 100 GB limit)$emailCtx2. Auto-expanding archive only covers the archive mailbox -- consider moving older data to the archive."
            $rec.Savings = 0; $rec.Confidence = 'High'; $rec.Tier = 2
            $results.Add($rec)
        }

        # Kiosk storage ceiling (2 GB)
        $hasKioskExchange = ($ctx.EffectiveSkuSet.Contains("EXCHANGEDESKLESS") -and -not $ctx.EffectiveSkuSet.Contains("EXCHANGESTANDARD") -and -not $ctx.EffectiveSkuSet.Contains("EXCHANGEENTERPRISE"))
        if ($hasKioskExchange -and $null -ne $mbSizeMB -and $mbSizeMB -ge 1843) {
            $pctUsed = [math]::Round($mbSizeMB / 2048 * 100, 0)
            $mbDisplay = if ($mbSizeMB -ge 1024) { "$([math]::Round($mbSizeMB / 1024, 1)) GB" } else { "${mbSizeMB} MB" }
            $rec = [Recommendation]::new()
            $rec.Tag = 'MAILBOX_STORAGE'; $rec.Category = 'Mailbox Storage Warning'
            $rec.Text = "Kiosk mailbox is $mbDisplay (${pctUsed}% of 2 GB limit). Upgrading to Exchange Plan 1 may be appropriate."
            $rec.Savings = 0; $rec.Confidence = 'High'; $rec.Tier = 2
            $results.Add($rec)
        }

        # OneDrive 1 TB ceiling
        $odStorageMB = $ctx.ODStorageMB
        if ($null -ne $odStorageMB -and $odStorageMB -ge 972800) {
            $odGB = [math]::Round($odStorageMB / 1024, 1)
            $pctUsed = [math]::Round($odStorageMB / 1048576 * 100, 0)
            $odCtxParts = [System.Collections.Generic.List[string]]::new()
            if ($ctx.ODFileCount -gt 0) { [void]$odCtxParts.Add("$($ctx.ODFileCount) files stored") }
            if ($ctx.ODTotal -gt 0) { [void]$odCtxParts.Add("$($ctx.ODTotal) OneDrive actions in the report period") }
            $odCtx = if ($odCtxParts.Count -gt 0) { ", $($odCtxParts -join ', ')" } else { "" }
            $rec = [Recommendation]::new()
            $rec.Tag = 'ONEDRIVE_STORAGE'; $rec.Category = 'OneDrive Storage Warning'
            $rec.Text = "OneDrive is ${odGB} GB (${pctUsed}% of 1 TB limit)$odCtx. Sync will stop at capacity. OneDrive Plan 2 or an E3/E5 suite upgrade may be worth considering."
            $rec.Savings = 0; $rec.Confidence = 'High'; $rec.Tier = 2
            $results.Add($rec)
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
