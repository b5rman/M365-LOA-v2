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

        # EXO Plan 1 storage ceiling -- 50 GB by default, but Microsoft's summer 2026
        # packaging update raised the Business-family primary mailbox to 100 GB while
        # standalone EXO Plan 1 and O365 E1 stay at 50 GB. Business suites still expand
        # to the same EXCHANGESTANDARD tier token, so the tier alone can no longer
        # distinguish the two quotas: SkuData.MailboxQuotaOverrideGB (keyed by raw
        # partnumber) carries the per-suite override, tier default when absent.
        $hasExoPlan1Only = ($ctx.HasExchangeEntitlement -and
            $ctx.EffectiveSkuSet.Contains("EXCHANGESTANDARD") -and
            -not $ctx.EffectiveSkuSet.Contains("EXCHANGEENTERPRISE"))
        if ($hasExoPlan1Only -and $null -ne $mbSizeMB) {
            $quotaGB = 50
            $quotaOverrides = if ($tenant -and $tenant.SkuData -and $tenant.SkuData.ContainsKey('MailboxQuotaOverrideGB')) { $tenant.SkuData.MailboxQuotaOverrideGB } else { $null }
            if ($quotaOverrides) {
                foreach ($sku in $ctx.SkuList) {
                    if ($quotaOverrides.ContainsKey($sku) -and [int]$quotaOverrides[$sku] -gt $quotaGB) { $quotaGB = [int]$quotaOverrides[$sku] }
                }
            }
            $quotaMB = $quotaGB * 1024
            $thresholdMB = [int][math]::Floor($quotaMB * 0.9)
            if ($mbSizeMB -ge $thresholdMB) {
                $pctUsed = [math]::Round($mbSizeMB / $quotaMB * 100, 0)
                $mbDisplay = if ($mbSizeMB -ge 1024) { "$([math]::Round($mbSizeMB / 1024, 1)) GB" } else { "${mbSizeMB} MB" }
                $emailCtx = if ($ctx.EmailTotal -gt 0) { ", $($ctx.EmailTotal) emails in the report period ($($ctx.EmailIntensity) intensity)" } else { "" }
                $rec = [Recommendation]::new()
                $rec.Tag = 'MAILBOX_STORAGE'; $rec.Category = 'Mailbox Storage Warning'
                $rec.Text = if ($quotaGB -gt 50) {
                    "Mailbox is $mbDisplay (${pctUsed}% of the ${quotaGB} GB Business mailbox limit, raised from 50 GB by Microsoft's summer 2026 packaging update)$emailCtx. Mail flow stops at ${quotaGB} GB. Adding Exchange Online Archiving or upgrading to an Exchange Plan 2-bearing suite may be worth considering."
                } else {
                    "Mailbox is $mbDisplay (${pctUsed}% of 50 GB Plan 1 limit)$emailCtx. Mail flow stops at 50 GB. Adding Exchange Online Archiving or upgrading to Plan 2 may be worth considering."
                }
                $rec.Savings = 0; $rec.Confidence = 'High'; $rec.Tier = 2
                $results.Add($rec)
            }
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

        # OneDrive storage ceiling -- default tenant quota is 1 TB, but Microsoft allows
        # tenants with >=5 licensed E3/E5-tier users to raise the default up to 5 TB per
        # user (an admin-configured setting, not exposed per-user by the usage report we
        # read here). We cannot know the tenant's actual configured ceiling from
        # ctx.ODStorageMB alone (that field is Storage Used, not Storage Allocated -- the
        # Graph usage report does carry an allocated/quota column but UserContext.psm1
        # does not currently capture it; wiring that through is a collection-layer change,
        # out of scope here), so the warning text is worded to avoid asserting 1 TB as fact.
        $odStorageMB = $ctx.ODStorageMB
        if ($null -ne $odStorageMB -and $odStorageMB -ge 972800) {
            $odGB = [math]::Round($odStorageMB / 1024, 1)
            $pctUsed = [math]::Round($odStorageMB / 1048576 * 100, 0)
            $odCtxParts = [System.Collections.Generic.List[string]]::new()
            if ($ctx.ODFileCount -gt 0) { [void]$odCtxParts.Add("$($ctx.ODFileCount) files stored") }
            if ($ctx.ODTotal -gt 0) { [void]$odCtxParts.Add("$($ctx.ODTotal) OneDrive actions in the report period") }
            $odCtx = if ($odCtxParts.Count -gt 0) { ", $($odCtxParts -join ', ')" } else { "" }

            # Standalone SPO/OneDrive for Business Plan 1/2 are retired products (end of
            # sale 31 May 2026, end of life Jan 2027) -- do not recommend purchasing them.
            # A user already on an E3/E5 suite already has the storage-eligible SKU tier;
            # the real remedy is the tenant admin raising the OneDrive storage limit, not
            # a new license. Users below E3/E5 keep a suite-upgrade recommendation instead
            # of the now-unpurchasable standalone OneDrive Plan 2 SKU.
            $hasE3orE5Suite = @($ctx.SkuList | Where-Object { $_ -match '^(SPE_E[35]|MICROSOFT365_E[35]|ENTERPRISEPACK|ENTERPRISEPREMIUM|Microsoft_365_E[35])' }).Count -gt 0
            $odRemedy = if ($hasE3orE5Suite) {
                "the tenant's OneDrive storage limit (an admin setting, up to 5 TB per user for qualifying tenants) may need to be raised"
            } else {
                "an E3/E5 suite upgrade may be worth considering (the tenant's OneDrive storage limit can then be raised up to 5 TB per user for qualifying tenants)"
            }

            $rec = [Recommendation]::new()
            $rec.Tag = 'ONEDRIVE_STORAGE'; $rec.Category = 'OneDrive Storage Warning'
            $rec.Text = "OneDrive is ${odGB} GB (${pctUsed}% of the tenant's configured OneDrive limit, default 1 TB, may be raised up to 5 TB for qualifying tenants)$odCtx. Sync will stop at capacity. If the tenant's actual configured limit is at or near this default, $odRemedy."
            $rec.Savings = 0; $rec.Confidence = 'High'; $rec.Tier = 2
            $results.Add($rec)
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
