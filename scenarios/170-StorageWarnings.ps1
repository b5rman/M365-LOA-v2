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
        # 2026-10-09 route ruling: a storage warning on an account whose whole licence stack a booked route removes
        # (the guest review, the legacy-protocol replacement, the forward-only conversion, the shared-mailbox and
        # non-human removals) is void -- Helpers' Test-WholeAccountRouteBooked, savings-aware, no hold-safe reading.
        # The retained-archive arithmetic below keeps serving the partial claims: DUPLICATE, EXO_RIGHTSIZE and
        # FRONTLINE* still reach it, while its GUEST_REVIEW / NON_HUMAN_PREMIUM / LEGACY_SERVICE terms now see only a
        # route that books nothing, which is no claim there.
        # cubic (PR #151): a booked SHARED_MAILBOX removal is one of those routes, while 020's hold, oversize and archive arms
        # (SHARED_MAILBOX_HOLD / SHARED_MAILBOX_RETAIN) book 0 and keep the licence, so the warning stays live beside them.
        if (Test-WholeAccountRouteBooked $priorResults) { return $null }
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
                $emailCtx = if ($ctx.EmailTotal -gt 0) { ", $(Get-LoaCountPhrase -Count $ctx.EmailTotal -Singular 'email' -Plural 'emails') in the report period ($($ctx.EmailIntensity) intensity)" } else { "" }
                # RC7 ordinal 59: "Adding Exchange Online Archiving" was wrong for two real
                # populations this branch covers: (a) an SPB holder, whose suiteIncludes
                # already bundles EXCHANGE_ARCHIVE (M365SkuData.json) -- they'd be told to buy
                # an add-on they already own; (b) any user who already has an archive
                # provisioned (ctx.HasArchiveMailbox), regardless of source. 3-way phrase:
                # buy (genuinely absent) / enable-already-bundled / move-data-to-existing.
                # 2026-10-01, the same rule for the two shapes the token alone missed: a held
                # license whose archive plan is SWITCHED OFF (Get-SwitchedOffArchiveLicenses) is
                # owned, so the advice is to switch it back on; and the archiving add-on, which
                # has no catalogue row to put the token in EffectiveSkuSet, entitles the archive
                # whenever it is held and not switched off -- "Adding" told its holder to buy it.
                # It gets its own phrase: an add-on is not "bundled with the held license".
                $archiveOff170 = @(Get-SwitchedOffArchiveLicenses -Ctx $ctx -Tenant $tenant -SkuData $tenant.SkuData)
                $heldLiveAddon170 = (@($ctx.SkuList) -contains 'EXCHANGEARCHIVE_ADDON') -and ($archiveOff170 -notcontains 'EXCHANGEARCHIVE_ADDON')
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
                } elseif ($heldLiveAddon170) {
                    "Enabling the archive that the held Exchange Online Archiving add-on provides and moving older data there"
                } elseif ($archiveOff170.Count -gt 0) {
                    $offNames170 = @($archiveOff170 | ForEach-Object { Resolve-SkuFriendlyName $_ })
                    if ($offNames170.Count -eq 1) {
                        "Switching the archive plan of the held $($offNames170[0]) back on (it is switched off for this account) and moving older data there"
                    } else {
                        "Switching the archive plans of the held $(($offNames170[0..($offNames170.Count - 2)] -join ', ') + ' and ' + $offNames170[-1]) back on (they are switched off for this account) and moving older data there"
                    }
                } else {
                    "Adding Exchange Online Archiving"
                }
                # 2026-10-03: a held licence whose own Exchange Online (Plan 2) plan is switched off
                # -- with EffectiveSkuSet built per licence, Office 365 E3 or Microsoft 365 E3/E5
                # with that plan off beside a live Plan 1 lands on this Plan 1 warning. The upgrade
                # it would advise is already held: the licence is named, with the switch.
                $offP2Skus170 = @(Get-LicensesWithPlanSwitchedOff -Ctx $ctx -Tenant $tenant -Token 'EXCHANGEENTERPRISE' -SkuData $tenant.SkuData)
                $upgrade170 = if ($quotaGB -gt 50) { 'upgrading to an Exchange Plan 2-bearing suite' } else { 'upgrading to Plan 2' }
                $p2Clause170 = ''
                if ($offP2Skus170.Count -gt 0) {
                    # Its own sentence, so the advice stays inside the dashboards' bullet budget.
                    $p2Clause170 = " $(Get-SwitchedOffPlanClause -Skus $offP2Skus170 -Token 'EXCHANGEENTERPRISE')."
                    $upgrade170 = if ($offP2Skus170.Count -eq 1) { 'switching that plan back on' } else { 'switching those plans back on' }
                }
                $rec = [Recommendation]::new()
                $rec.Tag = 'MAILBOX_STORAGE'; $rec.Category = 'Mailbox Storage Warning'
                $rec.Text = if ($quotaGB -gt 50) {
                    "Mailbox is $mbDisplay (${pctUsed}% of the ${quotaGB} GB Business mailbox limit, raised from 50 GB by Microsoft's summer 2026 packaging update)$emailCtx. Mail flow stops at ${quotaGB} GB.$p2Clause170 $archivePhrase or $upgrade170 may be worth considering."
                } else {
                    "Mailbox is $mbDisplay (${pctUsed}% of 50 GB Plan 1 limit)$emailCtx. Mail flow stops at 50 GB.$p2Clause170 $archivePhrase or $upgrade170 may be worth considering."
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
            $emailCtx2 = if ($ctx.EmailTotal -gt 0) { ", $(Get-LoaCountPhrase -Count $ctx.EmailTotal -Singular 'email' -Plural 'emails') in the report period ($($ctx.EmailIntensity) intensity)" } else { "" }
            $rec = [Recommendation]::new()
            $rec.Tag = 'MAILBOX_STORAGE'; $rec.Category = 'Mailbox Storage Warning'
            $rec.Text = "Primary mailbox is $mbDisplay (${pctUsed}% of 100 GB limit)$emailCtx2. The auto-expanding archive covers only the archive mailbox -- consider moving older data to the archive."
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
            if ($ctx.ODFileCount -gt 0) { [void]$odCtxParts.Add("$(Get-LoaCountPhrase -Count $ctx.ODFileCount -Singular 'file') stored") }
            if ($ctx.ODTotal -gt 0) { [void]$odCtxParts.Add("$(Get-LoaCountPhrase -Count $ctx.ODTotal -Singular 'OneDrive action') in the report period") }
            $odCtx = if ($odCtxParts.Count -gt 0) { ", $($odCtxParts -join ', ')" } else { "" }

            # Standalone SPO/OneDrive for Business Plan 1/2 are retired products (end of
            # sale 31 May 2026, end of life Jan 2027) -- do not recommend purchasing them.
            # A user already on an E3/E5 suite already has the storage-eligible SKU tier;
            # the real remedy is the tenant admin raising the OneDrive storage limit, not
            # a new license. Users below E3/E5 keep a suite-upgrade recommendation instead
            # of the now-unpurchasable standalone OneDrive Plan 2 SKU.
            # BF-150 -- held-OR-canonical (the PR #146/#153 alias rule). The prefix pattern
            # missed every Office-365-family and HUB / no-Teams spelling of the same suites
            # (Office_365_E3_(no_Teams) -> ENTERPRISEPACK, O365_w/o Teams Bundle_M3 -> SPE_E3,
            # O365_w/o_Teams_Bundle_M5 -> SPE_E5, ...), so a holder of one of them sitting on
            # the OneDrive ceiling was told to consider "an E3/E5 suite upgrade" for a suite
            # already on the account -- an upsell for a licence the customer already pays for.
            # The prefix is kept as the HELD leg so today's matches are untouched, and the
            # canonical hop is added beside it. The one alias key that is not itself a base
            # suite, M365_E5_SUITE_COMPONENTS (Microsoft 365 E5 Extra Features), needs no
            # exclusion here: Learn ships it only alongside an E3/E5 Original subscription, so
            # "already on the E3/E5 tier" is true for its holders, and the only effect of
            # admitting it is to withhold an upgrade suggestion -- the safe direction for a
            # Savings=0 card. (010-DisabledAccount DOES exclude it, because there the same
            # spelling would assert a mailbox entitlement it demonstrably does not carry.)
            $e3e5SuiteBases170 = @('SPE_E3','SPE_E5','ENTERPRISEPACK','ENTERPRISEPREMIUM')
            $hasE3orE5Suite = @($ctx.SkuList | Where-Object {
                ($_ -match '^(SPE_E[35]|MICROSOFT365_E[35]|ENTERPRISEPACK|ENTERPRISEPREMIUM|Microsoft_365_E[35])') -or
                ((Resolve-SkuCanonicalBase -Sku $_ -SkuData $tenant.SkuData) -in $e3e5SuiteBases170)
            }).Count -gt 0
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

        # Archive measurements are independent from the primary mailbox and OneDrive reports.
        # A trusted zero is an empty provisioned archive, while null, malformed, and negative
        # values remain unmeasured and must not be compared with an invented quota.
        $archiveReading170 = Get-ArchiveSizeReading -Ctx $ctx
        if ($archiveReading170.Measured -and $archiveReading170.Mb -gt 0) {
            $resolveArchiveReference170 = {
                param($Entitlement)
                # Aggregate Unknown never erases a separately proven component. Conversely,
                # an enabled Plan 2 primary without its archive component has no native fallback.
                if ($Entitlement.State -eq 'Expanded' -or $Entitlement.HasExpandedArchive) { return [decimal]102400 }
                if ($Entitlement.State -eq 'Native50' -or $Entitlement.HasPlan1) { return [decimal]51200 }
                return $null
            }

            # Start with every held SKU. Only named, savings-bearing removals from producers
            # that actually replace or remove a source are subtracted. Get-PriorClaimedSkus is
            # intentionally broader, so using it alone would let an unrelated booked SKU erase
            # archive proof. Positive 125/025 cards stamp their actual paid sources too, so a
            # free co-held archive provider survives. Legacy-service has no per-SKU survivor
            # list; its positive result leaves the retained entitlement open.
            $currentEntitlement170 = Get-RetainedArchiveEntitlement -Ctx $ctx -Tenant $tenant -RetainedSkus $ctx.SkuList -SkuData $tenant.SkuData
            $currentReference170 = & $resolveArchiveReference170 $currentEntitlement170
            $retainedSkus170 = [System.Collections.Generic.List[string]]::new([string[]]@($ctx.SkuList))
            $providerRemoval170 = $false
            $claimedSkus170 = Get-PriorClaimedSkus -PriorResults $priorResults
            foreach ($sku170 in @($ctx.SkuList)) {
                if ($sku170 -notin $claimedSkus170) { continue }
                foreach ($tag170 in @('DUPLICATE','EXO_RIGHTSIZE','FRONTLINE','FRONTLINE_RESCUE','GUEST_REVIEW','NON_HUMAN_PREMIUM')) {
                    if (-not $priorResults.ContainsKey($tag170)) { continue }
                    $booksThisSku170 = @($priorResults[$tag170] | Where-Object {
                        $_.Savings -gt 0 -and $_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus') -and
                        ([string[]]$_.Metadata['FlaggedSkus']) -contains $sku170
                    }).Count -gt 0
                    if ($booksThisSku170) {
                        [void]$retainedSkus170.Remove($sku170)
                        $providerRemoval170 = $true
                        break
                    }
                }
            }
            $archiveSourceUncertain170 = $false
            foreach ($tag170 in @('LEGACY_SERVICE')) {
                if ($priorResults.ContainsKey($tag170) -and @($priorResults[$tag170] | Where-Object { $_.Savings -gt 0 }).Count -gt 0) {
                    $retainedSkus170.Clear()
                    $providerRemoval170 = $true
                    $archiveSourceUncertain170 = $true
                    break
                }
            }

            $archiveEntitlement170 = Get-RetainedArchiveEntitlement -Ctx $ctx -Tenant $tenant -RetainedSkus $retainedSkus170.ToArray() -SkuData $tenant.SkuData
            $archiveReference170 = & $resolveArchiveReference170 $archiveEntitlement170

            if ($null -ne $archiveReference170) {
                $archiveThreshold170 = [decimal]($archiveReference170 * 0.9d)
                if ($archiveReading170.Mb -ge $archiveThreshold170) {
                    $archiveDisplay170 = if ($archiveReading170.Mb -ge 1024) { "$([math]::Round($archiveReading170.Mb / 1024, 1)) GB" } else { "$($archiveReading170.Mb) MB" }
                    $atReference170 = $archiveReading170.Mb -ge $archiveReference170
                    $rec = [Recommendation]::new()
                    $rec.Tag = 'ARCHIVE_STORAGE'; $rec.Category = 'Archive Storage Warning'
                    # Informational archive capacity remains visible on a co-fired row, but
                    # cannot take the primary slot from a later earned assessment. Priority
                    # 9999 joins the deferred group and still wins when it fires alone.
                    $rec.Priority = 9999
                    if ($archiveReference170 -eq 102400) {
                        $position170 = if ($atReference170) { 'at or above' } else { 'approaching' }
                        $rec.Text = "Archive contains $archiveDisplay170, $position170 the initial 100 GB archive allocation. The currently assigned licenses provide expanded archive capability. Other assessments may change the supporting license. Confirm archive capacity before applying those changes. 100 GB is the initial allocation, not its total entitlement ceiling. The configured archive warning and quota settings were not collected. Reviewing the archive settings and auto-expansion readiness may be worthwhile."
                    } else {
                        $position170 = if ($atReference170) { 'at or above' } else { 'near' }
                        # 2026-10-01: when the 50 GB reference applies because the license that
                        # expands the archive has it switched off, the card says so.
                        $archiveOffNote170 = ''
                        $ownOffSkus170 = @()
                        $archiveOffSkus170 = @(Get-SwitchedOffArchiveLicenses -Ctx $ctx -Tenant $tenant -SkuData $tenant.SkuData)
                        if ($archiveOffSkus170.Count -gt 0) {
                            $archiveOffNote170 = " $(Get-SwitchedOffArchiveClause -Skus $archiveOffSkus170), so the expanded archive does not apply."
                        } else {
                            # 2026-10-03: the per-user set shows the archive on while any held licence
                            # keeps it live, so a KEPT frontline compliance add-on whose OWN archive plan
                            # is off -- beside a live copy an earlier card removes -- is read per licence,
                            # with the same predicate Get-RetainedArchiveEntitlement uses to withhold its
                            # credit (the archiving add-on keeps its per-user reading there). 070 and 205
                            # name it on that seat. Today the live copy still expands the archive, so the
                            # card says only that this licence is not counted, never that the expanded
                            # archive does not apply. Text only: every branch here books 0.
                            $ownOffSkus170 = @($retainedSkus170 | Where-Object {
                                ($_ -ine 'EXCHANGEARCHIVE_ADDON') -and
                                (Test-SkuIsArchiveAddOn -Sku $_ -SkuData $tenant.SkuData) -and
                                (Test-LicenseArchivePlanOff -Ctx $ctx -Tenant $tenant -Sku $_)
                            })
                            if ($ownOffSkus170.Count -gt 0) {
                                $notCounted170 = if ($ownOffSkus170.Count -eq 1) { 'it is' } else { 'they are' }
                                $archiveOffNote170 = " $(Get-SwitchedOffArchiveClause -Skus $ownOffSkus170), so $notCounted170 not counted toward the expanded archive."
                            }
                        }
                        # 2026-10-04: the 50 GB reference is read on the licences kept after other
                        # cards' removals. Where the licences assigned today still give the expanded
                        # archive (an earlier card books the copy that expands it), "for the current
                        # assignment" was false, so the card says when 50 GB applies and what today's
                        # licences give. The full set's reference is never below the kept set's
                        # (Get-RetainedArchiveEntitlement only adds facts per licence), so 102400 here
                        # means a removal is proposed, and the per-user switched-off clause above
                        # cannot be set: with no held licence keeping the archive live, today's
                        # reference is 50 GB as well. Where a kept add-on has its own archive plan off,
                        # 070 and 205 advise switching it back on, which keeps the expanded archive
                        # after the removal, so the 50 GB reference is stated as holding only while
                        # that plan stays off. Text only: every branch here books 0.
                        $stillOff170 = if ($ownOffSkus170.Count -gt 1) {
                            ', as long as the archive plans switched off for this account stay off'
                        } elseif ($ownOffSkus170.Count -eq 1) {
                            ', as long as the archive plan switched off for this account stays off'
                        } else { '' }
                        $rec.Text = if ($currentReference170 -eq 102400) {
                            "Archive contains $archiveDisplay170, $position170 the 50 GB native archive reference that applies once the license changes other assessments propose are made$stillOff170. The licenses assigned today provide the expanded archive (100 GB initial allocation).$archiveOffNote170 Confirm archive capacity before applying those changes. The configured archive warning and quota settings were not collected. Reviewing those settings and archive growth before changing the license may be worthwhile."
                        } else {
                            "Archive contains $archiveDisplay170, $position170 the 50 GB native archive reference for the current assignment.$archiveOffNote170 Other assessments may change the supporting license. Confirm archive capacity before applying those changes. The configured archive warning and quota settings were not collected. Reviewing those settings and archive growth before changing the license may be worthwhile."
                        }
                    }
                    $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
                    $results.Add($rec)
                }
            } elseif ($providerRemoval170 -and $null -ne $currentReference170 -and $archiveReading170.Mb -ge ([decimal]($currentReference170 * 0.9d))) {
                $archiveDisplay170 = if ($archiveReading170.Mb -ge 1024) { "$([math]::Round($archiveReading170.Mb / 1024, 1)) GB" } else { "$($archiveReading170.Mb) MB" }
                $rec = [Recommendation]::new()
                $rec.Tag = 'ARCHIVE_STORAGE'; $rec.Category = 'Archive Storage Warning'
                $rec.Priority = 9999
                $rec.Text = if ($archiveSourceUncertain170) {
                    "Archive contains $archiveDisplay170. Another assessment proposes license changes. Confirm the retained archive entitlement and configured quota before applying those changes."
                } else {
                    "Archive contains $archiveDisplay170. Another assessment proposes changing a license that supplies its archive entitlement. Confirm the retained archive entitlement and configured quota before applying that change."
                }
                $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
                $results.Add($rec)
            }
        }

        # -- BF-056: significant stored data on a LOW-activity (not zero-activity) account --
        # Coverage gap, not a false claim: 050-NoActivity's COLD_STORAGE branch owns "lots of
        # data, ZERO activity" and nothing owned "lots of data, barely touched". A 15 GB mailbox
        # on an account whose only signal is organizing a few meetings is a real data-hygiene
        # observation, and before this branch nobody reported it (BF-056, owner-decided 2026-08-17:
        # here rather than in 050, whose zero-activity top gate would need restructuring and whose
        # Priority 50 would let a savings-0 hygiene card steal the primary slot).
        #
        # PLACED LAST ON PURPOSE. Helpers' Get-WinningRecommendation (used by Build-UserRow) is
        # first-encountered-wins on a Priority tie, so the quota-ceiling branches above keep the
        # primary slot whenever both fire on one user -- a real quota ceiling outranks a hygiene
        # observation.
        #
        # (a) ACTIVITY CONJUNCT -- the literal complement of 050's own COLD_STORAGE gate
        #     (`if ($ctx.HasAnyActivity -or $hasHumanTeams050)`, 050:72): 050 fires that branch
        #     only INSIDE the else, i.e. on `-not (HasAnyActivity -or humanTeams)`. Expressing
        #     this one as the positive form makes the two disjoint BY CONSTRUCTION rather than by
        #     two hand-tuned predicates that could drift into a gap or an overlap; the
        #     disjointness is test-pinned in both directions. It is also the ONLY formulation
        #     that covers BF-056's motivating repro (TeamsMeetingsOrganized=6 as the sole signal):
        #     TeamsMeetingsOrganized is NOT one of TeamsTotal's summands (UserContext.psm1:193),
        #     so all four workload counters read 0 there and any counter-sum predicate would miss
        #     exactly the population this branch exists for.
        #     KEEP IN LOCKSTEP WITH 050:72. BF-073 (folding EmailRead into the activity picture)
        #     must widen BOTH sites or it opens a gap (a user neither reports) or an overlap (both
        #     do, with contradictory openings). BF-073 ANSWERED YES and widened both together:
        #     EmailRead is a separate field from EmailTotal's Send+Receive sum
        #     (UserContext.psm1:177 vs :178), so ctx.HasAnyActivity never sees it, and a mailbox
        #     somebody is opening is not a zero-activity mailbox on either side of this line.
        #     The complement still holds term for term (human Teams, mail reads and the audit term below) -- do not widen one site alone.
        #     AUDIT TERM (audit-log PR 2, spec 6.2): 050's gate also reads $hasAuditHumanUse050 (a person the Purview audit log shows at work: a
        #     Power Apps launch, a flow or an agent authored, an agent or Copilot interaction -- Helpers' Test-AuditLogHumanUse, which counts a
        #     positive only on a loaded collection and only for a confirmed family). $bf056AuditUse below is the same call, joined to the
        #     conjunct, so an account 050 no longer reads as idle is reported here, and no account is reported by neither card or by both. The
        #     lockstep Describe (Scenarios.Tests.ps1, BF-073) proves the partition exclusive and exhaustive over the audit axis.
        # (b) SIZE BARS -- 050:429's verbatim >10 GB mailbox / >50 GB OneDrive, so the two cards
        #     describe the same population of "large" from opposite sides of the activity line.
        #     Deliberately NOT a second near-quota warning: the branches above already own
        #     "approaching the plan ceiling", and these bars sit far below every one of them.
        #     The `$null -ne` guards are copied verbatim from 050 too, but be honest about what
        #     they do: MUTATION-VERIFIED to be BELT-AND-BRACES, not the load-bearing defence.
        #     PowerShell already evaluates `$null -gt 10240` as $false, so removing either guard
        #     changes no observable behaviour today (both removals were tried; every test stayed
        #     green). They stay for shape-parity with 050:429 and because they state the intent
        #     the comparison only implies -- do NOT "simplify" them away on the strength of a
        #     green suite, and do not assume a test would catch it.
        #     No missing-data-token hedge is needed here (contrast the RC2 idiom elsewhere): a
        #     token hedge matters when a null is read as "small enough to proceed", and this
        #     predicate structurally cannot do that -- an unmeasured size fails the gate outright
        #     rather than reading as small. What IS behaviourally load-bearing is the same guard
        #     on the size-part lines below: without it a card fired on the OneDrive bar alone
        #     would print "mailbox 0 GB" for a mailbox nobody measured (pinned by test).
        # (c) LOW BARS -- 040-Dormant's Option-A literals (040:244-248), hardcoded for the same
        #     two reasons 040 states there: $Thresholds lives in the orchestrator and is NOT a
        #     $TenantContext key, and ctx.*Intensity is not populated by the scenario fixtures.
        #     `-lt` mirrors 040's `-ge` boundary exactly, so a workload sitting AT its Low bar is
        #     "not low" in both files. DELIBERATE ASYMMETRY vs 040: 040 folds the human-Teams
        #     signal INTO its clearlyActive test, this file keeps it out of $bf056AllLow and uses
        #     it only in the activity conjunct. The two are asking different questions -- 040 asks
        #     "is this user active enough that the card is noise", this branch asks "is the data
        #     barely touched" and separately "is the account in use at all". Folding human-Teams
        #     into the low test would exclude the exact repro this branch exists for (organized
        #     meetings as the sole signal), so it must stay on the other side.
        #
        # The gate's two size conditions and the two $bf056SizeParts conditions below are
        # intentionally IDENTICAL, which is what guarantees the rendered size list is never empty.
        # Edit them as a pair: relaxing only the gate would print a card whose subject
        # ("Significant stored data ... :") has nothing after the colon.
        #
        # Confidence is 'Review', deliberately diverging from this scenario's High default: every
        # branch above states a measured fact against a published quota, while this one is an
        # advisory read of a usage pattern. Tier 2 is STATED rather than inherited: the scenario
        # default is already 2 (170:4), so this is defensive explicitness, not a correction of it
        # -- it stops a future branch edit drifting to Tier 1, which WOULD trip OutputWriter's
        # full-AnnualCost override and book the whole licence against a Savings=0 hygiene card.
        $bf056HumanTeams = Test-HasHumanTeamsSignal -TeamsCalls $ctx.TeamsCalls -TeamsPrivateMsg $ctx.TeamsPrivateMsg -TeamsMeetingsOrganized $ctx.TeamsMeetingsOrganized
        $bf056BigData    = ($null -ne $mbSizeMB    -and $mbSizeMB    -gt 10240) -or
                           ($null -ne $odStorageMB -and $odStorageMB -gt 51200)
        $bf056AllLow     = ([int]$ctx.EmailSend + [int]$ctx.EmailReceive) -lt 50 -and
                           [int]$ctx.TeamsTotal -lt 20 -and [int]$ctx.ODTotal -lt 10 -and [int]$ctx.SPTotal -lt 10
        $bf056MailReads  = [int]$ctx.EmailRead -gt 0
        # Audit finding 28: meetings created or interacted with in the email report are the same human-use signal as a read, and 050 now
        # reads them (its gate and its passive-sync test). KEEP IN LOCKSTEP WITH 050's $hasCalendarUse050.
        $bf056Calendar   = Get-LoaCalendarUseReading -Ctx $ctx
        $bf056AuditUse   = Test-AuditLogHumanUse -Ctx $ctx -Tenant $tenant
        if ($bf056BigData -and $bf056AllLow -and ($ctx.HasAnyActivity -or $bf056HumanTeams -or $bf056MailReads -or $bf056Calendar.Used -or $bf056AuditUse)) {
            $bf056SizeParts = [System.Collections.Generic.List[string]]::new()
            if ($null -ne $mbSizeMB -and $mbSizeMB -gt 10240) { [void]$bf056SizeParts.Add("mailbox $([math]::Round($mbSizeMB / 1024, 1)) GB") }
            if ($null -ne $odStorageMB -and $odStorageMB -gt 51200) { [void]$bf056SizeParts.Add("OneDrive $([math]::Round($odStorageMB / 1024, 1)) GB") }

            # Evidence is built from the parts that ACTUALLY exist (the $odCtxParts idiom above):
            # name what was measured, never assert a bare zero for a counter (the BF-057 rule).
            $bf056ActParts = [System.Collections.Generic.List[string]]::new()
            # Cites the SAME quantity the gate tested (EmailSend + EmailReceive), not
            # ctx.EmailTotal. The two are equal by construction in production
            # (UserContext.psm1:178 defines EmailTotal as exactly that sum), so this changes
            # no real output -- but citing the other one would let a card print a figure that
            # contradicts the "below 50" claim standing next to it if they ever diverged. A
            # card whose job is to state measured activity should quote the number it gated on.
            $bf056EmailCount = [int]$ctx.EmailSend + [int]$ctx.EmailReceive
            if ($bf056EmailCount -gt 0) { [void]$bf056ActParts.Add("$(Get-LoaCountPhrase -Count $bf056EmailCount -Singular 'email sent or received' -Plural 'emails sent or received')") }
            # BF-073: reads are now one of the signals the activity conjunct accepts, so the
            # card must be able to name them -- a user admitted on reads alone would otherwise
            # render evidence that never mentions why the card fired. Separate part, not folded
            # into $bf056EmailCount: that figure is the one the Low bar tested (below 50 sent or
            # received), and adding reads to it would contradict the claim standing next to it.
            if ($bf056MailReads) { [void]$bf056ActParts.Add("$(Get-LoaCountPhrase -Count ([int]$ctx.EmailRead) -Singular 'message' -Plural 'messages') read") }
            if ($bf056Calendar.Used) { [void]$bf056ActParts.Add((Get-LoaCalendarUsePhrase -Reading $bf056Calendar)) }
            if ($ctx.TeamsTotal -gt 0) { [void]$bf056ActParts.Add("$(Get-LoaCountPhrase -Count $ctx.TeamsTotal -Singular 'Teams chat, call, or meeting action' -Plural 'Teams chat, call, and meeting actions')") }
            if ($ctx.ODTotal -gt 0)    { [void]$bf056ActParts.Add("$(Get-LoaCountPhrase -Count $ctx.ODTotal -Singular 'OneDrive action')") }
            if ($ctx.SPTotal -gt 0)    { [void]$bf056ActParts.Add("$(Get-LoaCountPhrase -Count $ctx.SPTotal -Singular 'SharePoint action')") }
            if ($bf056ActParts.Count -eq 0) {
                # Reachable with all four counters at 0: the activity conjunct also accepts an
                # organized Teams meeting (not a TeamsTotal summand) and the client-platform
                # flags that feed ctx.HasAnyActivity. Cite whichever of those was recorded so the
                # card always names its own evidence rather than leaving the reader to guess.
                if ($ctx.TeamsMeetingsOrganized -gt 0) { [void]$bf056ActParts.Add("$(Get-LoaCountPhrase -Count $ctx.TeamsMeetingsOrganized -Singular 'Teams meeting organized' -Plural 'Teams meetings organized')") }
                if ($ctx.TeamsPlatStr) { [void]$bf056ActParts.Add("Teams client platforms: $($ctx.TeamsPlatStr)") }
                $bf056AppPlat = [System.Collections.Generic.List[string]]::new()
                if ($ctx.UsesDesktop) { [void]$bf056AppPlat.Add('desktop') }
                if ($ctx.UsesWeb)     { [void]$bf056AppPlat.Add('web') }
                if ($ctx.UsesMobile)  { [void]$bf056AppPlat.Add('mobile') }
                if ($bf056AppPlat.Count -gt 0) { [void]$bf056ActParts.Add("Microsoft 365 Apps used on $($bf056AppPlat -join ', ')") }
            }
            # Audit-log PR 2 (R2): an account the Purview audit log shows at work (the conjunct above admitted it on that evidence alone, or beside
            # the counters) names the audit contribution as a part of its own, in the audit window's own words ("3 Power Apps launches observed in
            # the last 90 days"). Helpers' Get-AuditLogUseItem ALONE, never Get-HumanAppUseEvidence: that builder also carries Office on the web,
            # Cloud PC hours and Power BI views, which this branch does not read. Added AFTER the fallback above, so the fallback keeps its meaning
            # (it fires only while the counters and mail reads name nothing) and an account with organized meetings AND audit use names both.
            # Empty for an account the log does not show at work, so every other card keeps its sentence byte for byte.
            $bf056AuditItem = Get-AuditLogUseItem -Ctx $ctx -Tenant $tenant
            if (-not [string]::IsNullOrWhiteSpace($bf056AuditItem)) { [void]$bf056ActParts.Add($bf056AuditItem) }
            $bf056ActNote = if ($bf056ActParts.Count -gt 0) { " Measured activity in the report period: $($bf056ActParts -join '; ')." } else { "" }

            # "The account is in use" is an assertion about a PERSON, and one input to
            # ctx.HasAnyActivity does not support it: ODTotal sums ODViewed + ODSynced +
            # ODShared, and ODSynced is exactly the passive background-sync counter 050's own
            # BACKGROUND_SYNC branch reads as abandoned-device evidence. A powered-on machine
            # produces it with nobody at the keyboard. 050 does not always intercept such a
            # user first -- its BACKGROUND_SYNC branch additionally requires AnnualCost -gt 0
            # AND a non-null ActiveUser row -- so this branch can and does see the shape.
            # When the evidence reduces to sync traffic alone, the card must name the signal
            # instead of asserting a human.
            # STRICTER than 050's own $isPassiveSyncOnly in four deliberate ways, because
            # here the flag decides whether to make a positive claim rather than whether to
            # reclaim: SPTotal (not SPViewed alone -- an SP share or page edit is human
            # evidence too), the TeamsUses* client booleans, TeamsPlatStr (BF-060: a
            # ChromeOS Teams client sets the platform STRING and no boolean, and someone
            # opening Teams anywhere IS the person this sentence is about), and EmailRead --
            # reading mail is measured human activity, and it is a SEPARATE field, not one of
            # EmailTotal's summands (UserContext.psm1:177 vs :178), so $bf056EmailCount alone
            # would miss a reader whose sync client is also running. Any one keeps the
            # standard wording.
            # SCOPE: this flag selects WORDING inside a card that has already decided to fire.
            # It is 170-local and touches neither the activity conjunct nor the Low bars, so
            # reading EmailRead here carries no lockstep obligation of its own. BF-073 has since
            # answered the separate ACTIVITY-GATE question yes and widened 050:72 and the
            # conjunct above together; this predicate stays STRICTER than both by design (see
            # the four deliberate differences above) and must not be collapsed onto either.
            # AUDIT TERM (audit-log PR 2, R2): a Power Apps launch, a flow or an agent authored, an agent or Copilot interaction in the Purview audit
            # log is measured human activity as well, so the sync traffic is not "the only measured activity" and the standard closing applies. The
            # outer gate cannot do this job: HasAnyActivity is already true on the sync-only shape, so the gate is satisfied by the sync traffic
            # itself, and only this wording predicate can tell the card the account has a person behind it.
            $bf056SyncOnly = ([int]$ctx.ODSynced -gt 0 -and [int]$ctx.ODViewed -eq 0 -and [int]$ctx.ODShared -eq 0 -and
                              $bf056EmailCount -eq 0 -and [int]$ctx.EmailRead -eq 0 -and -not $bf056Calendar.Used -and
                              [int]$ctx.TeamsTotal -eq 0 -and [int]$ctx.SPTotal -eq 0 -and
                              -not $bf056HumanTeams -and -not $bf056AuditUse -and
                              -not $ctx.UsesDesktop -and -not $ctx.UsesWeb -and -not $ctx.UsesMobile -and
                              -not $ctx.TeamsUsesDesktop -and -not $ctx.TeamsUsesWeb -and -not $ctx.TeamsUsesMobile -and
                              -not $ctx.TeamsPlatStr)
            # The sync-only wording REPLACES both standard sentences rather than prefixing
            # them: it redirects the reader to establish that a person is there at all
            # "before treating this as a data-hygiene question", so following it with the
            # data-hygiene ask would undercut the very ordering it just set out.
            $bf056Closing = if ($bf056SyncOnly) {
                "The only measured activity is OneDrive sync traffic, which a powered-on device generates without a person -- confirming the account is genuinely in use may be worth doing before treating this as a data-hygiene question."
            } else {
                "The account is in use, so this is a data-hygiene observation rather than a licensing finding. It may be worth confirming that the stored data is still required and that the storage profile is intentional."
            }

            $rec = [Recommendation]::new()
            $rec.Tag = 'STORAGE_WARNING'; $rec.Category = 'Storage Warning'
            $rec.Text = "Significant stored data on an account with low measured activity: $($bf056SizeParts -join ', ').$bf056ActNote All measured workloads sit below this tool's Low-activity thresholds (Exchange 50, Teams 20, OneDrive 10, SharePoint 10). $bf056Closing"
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
            $results.Add($rec)
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
