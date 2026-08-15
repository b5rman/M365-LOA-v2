# 170-StorageWarnings.ps1 - Mailbox and OneDrive storage ceiling warnings
# Source: M365-LOA.ps1 lines 5148-5210
@{
    Tag = 'STORAGE_WARNING'; Category = 'Storage Warning'; Tier = 2; Confidence = 'High'; Priority = 170
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        # BF-042: a storage-ceiling card on an account another scenario has already claimed for
        # full license removal is noise -- "consider archiving to stay under the quota" is
        # advice for a mailbox that is being KEPT. Every branch below books Savings = 0, so
        # this changes what is printed, never a euro figure.
        # A RIGHT-SIZE NO_ACTIVITY deliberately does NOT suppress this: Test-AnyFullRemovalClaimed
        # discriminates on Metadata.NoActRightsizeSave, and on that path the mailbox is being
        # kept on a cheaper plan -- its size is exactly the fact that decides whether the
        # cheaper plan fits (050's own E1 gate blocks the downgrade on the same quota).
        if (Test-DisabledForRemoval $priorResults) { return $null }
        if (Test-AnyFullRemovalClaimed $priorResults) { return $null }
        # cubic (PR #151): 020-SharedMailbox is the remaining full-removal claimant, and it is
        # NOT one of Test-AnyFullRemovalClaimed's dormancy tags. The reachable window is
        # narrow but real: 46080-51199 MB sits above this scenario's 90%-of-50-GB threshold
        # yet below 020's own `-ge 51200` retain gate (020:114), so an enabled shared mailbox
        # there takes 020's Tier-1 safe-removal branch (020:217-221, full AnnualCost) while
        # this scenario prints "upgrading to Plan 2 may be worth considering" (170:66).
        # SAVINGS-AWARE, and that is the whole point here rather than a stylistic choice: 020's
        # hold / oversize / active-archive branches all book 0 and RETAIN the license, and on a
        # retained mailbox the quota warning is genuinely actionable -- Plan 2 is a live option.
        # Only a claim that actually takes the license away may suppress it.
        # Deliberately NOT folded into Test-AnyFullRemovalClaimed: that helper answers "did a
        # dormancy/no-activity scenario claim this seat", and adding the shared-mailbox tags
        # would silently change 210-ArchiveWaste on its core population.
        foreach ($claimTag in 'SHARED_MAILBOX', 'SHARED_MAILBOX_HOLD', 'SHARED_MAILBOX_RETAIN') {
            if (-not $priorResults.ContainsKey($claimTag)) { continue }
            if (@($priorResults[$claimTag] | Where-Object { $_.Savings -gt 0 }).Count -gt 0) { return $null }
        }
        $results = [System.Collections.Generic.List[Recommendation]]::new()

        $mbSizeMB = $ctx.MailboxSizeMB

        # EXO Plan 1 storage ceiling -- 50 GB by default, but Microsoft's summer 2026
        # packaging update raised the Business-family primary mailbox to 100 GB while
        # standalone EXO Plan 1 and O365 E1 stay at 50 GB. Business suites still expand
        # to the same EXCHANGESTANDARD tier token, so the tier alone can no longer
        # distinguish the two quotas: Get-MailboxQuotaGB resolves the per-suite override
        # from SkuData.MailboxQuotaOverrideGB, tier default when absent.
        $hasExoPlan1Only = ($ctx.HasExchangeEntitlement -and
            $ctx.EffectiveSkuSet.Contains("EXCHANGESTANDARD") -and
            -not $ctx.EffectiveSkuSet.Contains("EXCHANGEENTERPRISE"))
        if ($hasExoPlan1Only -and $null -ne $mbSizeMB) {
            $quotaGB = Get-MailboxQuotaGB -SkuData $tenant.SkuData -Skus $ctx.SkuList
            $quotaMB = $quotaGB * 1024
            $thresholdMB = [int][math]::Floor($quotaMB * 0.9)
            if ($mbSizeMB -ge $thresholdMB) {
                $pctUsed = [math]::Round($mbSizeMB / $quotaMB * 100, 0)
                $mbDisplay = if ($mbSizeMB -ge 1024) { "$([math]::Round($mbSizeMB / 1024, 1)) GB" } else { "${mbSizeMB} MB" }
                $emailCtx = if ($ctx.EmailTotal -gt 0) { ", $($ctx.EmailTotal) emails in the report period ($($ctx.EmailIntensity) intensity)" } else { "" }
                # RC7 ordinal 59: "Adding Exchange Online Archiving" was wrong for two real
                # populations this branch covers: (a) an SPB holder, whose suiteIncludes
                # already bundles EXCHANGE_ARCHIVE (M365SkuData.json) -- they'd be told to buy
                # an add-on they already own; (b) any user who already has an archive
                # provisioned (ctx.HasArchiveMailbox), regardless of source. 3-way phrase:
                # buy (genuinely absent) / enable-already-bundled / move-data-to-existing.
                $alreadyHasArchiveEntitlement = $ctx.EffectiveSkuSet.Contains("EXCHANGE_ARCHIVE")
                # RC7 self-review fix: HasArchiveMailbox (mailbox-usage report) and
                # ArchiveStatus (separate EXO-sourced lookup) are independently populated and
                # can disagree -- 050/130/190/205/255 all check both via the same
                # "-or $ctx.ArchiveStatus -eq 'Active'" disjunct; omitting it here let a user
                # with a stale/false HasArchiveMailbox reading but a genuinely active archive
                # fall through to the "add/enable archiving" branches for an archive they
                # already have.
                $archivePhrase = if ($ctx.HasArchiveMailbox -or $ctx.ArchiveStatus -eq 'Active') {
                    "Moving older data to the existing archive"
                } elseif ($alreadyHasArchiveEntitlement) {
                    "Enabling the included archive (already bundled with the held license) and moving older data there"
                } else {
                    "Adding Exchange Online Archiving"
                }
                $rec = [Recommendation]::new()
                $rec.Tag = 'MAILBOX_STORAGE'; $rec.Category = 'Mailbox Storage Warning'
                $rec.Text = if ($quotaGB -gt 50) {
                    "Mailbox is $mbDisplay (${pctUsed}% of the ${quotaGB} GB Business mailbox limit, raised from 50 GB by Microsoft's summer 2026 packaging update)$emailCtx. Mail flow stops at ${quotaGB} GB. $archivePhrase or upgrading to an Exchange Plan 2-bearing suite may be worth considering."
                } else {
                    "Mailbox is $mbDisplay (${pctUsed}% of 50 GB Plan 1 limit)$emailCtx. Mail flow stops at 50 GB. $archivePhrase or upgrading to Plan 2 may be worth considering."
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

            # RC6 ord 60: pctUsed is ALWAYS computed against the hardcoded 1 TB default
            # (1048576 MB above) -- it must be labelled against that default, not against
            # "the tenant's configured limit" (a specific, unverified claim that may be false
            # for any tenant that actually raised it, which the very next clause admits is
            # possible). The 5 TB raise possibility stays as its own hedged clause.
            $rec = [Recommendation]::new()
            $rec.Tag = 'ONEDRIVE_STORAGE'; $rec.Category = 'OneDrive Storage Warning'
            $rec.Text = "OneDrive is ${odGB} GB (${pctUsed}% of the 1 TB default OneDrive limit)$odCtx. Some tenants raise this default up to 5 TB per user -- if this tenant has done so, the percentage above does not reflect the user's real margin to capacity; check the tenant's actual configured limit. Sync will stop once that limit is reached. If the tenant is still on the 1 TB default, $odRemedy."
            $rec.Savings = 0; $rec.Confidence = 'High'; $rec.Tier = 2
            $results.Add($rec)
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
