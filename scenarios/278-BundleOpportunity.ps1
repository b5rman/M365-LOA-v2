# 278-BundleOpportunity.ps1 - A la carte SKU consolidation into Business Standard
# Source: M365-LOA.ps1 lines 5914-5960
# Two paths: (1) Exchange Kiosk + Apps -> Business Standard
#             (2) Exchange Plan 1 + Apps -> Business Standard
# Both gated by: tenantFamily != Enterprise, businessFamilyConsumed < 250
@{
    Tag = 'BUNDLE_OPPORTUNITY'; Category = 'Bundle Opportunity'; Tier = 2; Confidence = 'High'; Priority = 278
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null }
        # Suppress when a stronger Tier-1 removal recommendation already covers this user.
        # Right-sizing/consolidation is moot if the customer is being told to remove the
        # licenses entirely.
        #
        # SHARED_MBX_CANDIDATE joins the chain via Test-SharedMbxConversionClaimed
        # (2026-09-03 same-seat sweep, 3 measured seats): 040/030 emit it INSTEAD OF the
        # DORMANT / NEVER_SIGNED_IN parents named here. Like the provisioned-seat gate
        # below, this became REACHABLE when a sibling withdrew its card -- 190-Arbitrage now
        # stands down on the candidate, and the APPS_ARBITRAGE defer further down is
        # savings-aware, so the seat fell straight through to a card whose whole content is
        # "buy Business Standard" for a mailbox somebody is about to unlicense. The helper's
        # SAVINGS-AWARE default applies: a hedged candidate books nothing and leaves this
        # card live -- see its docstring.
        #
        # GUEST_REVIEW (1 seat) for the mirror-image reason: 125-GuestReview books the
        # guest's residual whole stack but runs at Priority 125, far ahead of this
        # scenario's 278, so neither its netting nor a tag in this chain can reach here.
        # SAVINGS-AWARE (class-(a) rule): 125's free-SKU and unpriced-dependency arms book 0.
        if ($priorResults.ContainsKey('DISABLED_ACCOUNT') -or $priorResults.ContainsKey('NEVER_SIGNED_IN') -or $priorResults.ContainsKey('ONBOARDING_WATCH') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $priorResults.ContainsKey('DORMANT') -or $priorResults.ContainsKey('DORMANT_ADMIN') -or
            (Test-SharedMbxConversionClaimed $priorResults) -or
            $priorResults.ContainsKey('STALE_SIGNIN') -or $priorResults.ContainsKey('DEVICE_ACCOUNT') -or
            $priorResults.ContainsKey('AUTOMATION_ACCOUNT')) { return $null }
        if ($priorResults.ContainsKey('GUEST_REVIEW') -and
            (@($priorResults['GUEST_REVIEW'] | Where-Object { $_.Savings -gt 0 }).Count -gt 0)) { return $null }
        # FORWARDING_MAILBOX (2026-10-05, the downgrades beside the forward-only reclaim): 135's Mail
        # Contact conversion frees this whole stack and runs far ahead of this card, so a consolidation of
        # it beside the conversion counts the same source licences again. Savings-aware.
        if (Test-ForwardingReclaimBooked $priorResults) { return $null }

        # 130 replaces the user's whole current stack with an Exchange plan. When that
        # recommendation books savings, a second consolidation of the same Exchange +
        # Apps stack would count the same source licenses again. A zero-value legacy
        # review has claimed no money, so the valid bundle opportunity remains available.
        if ($priorResults.ContainsKey('LEGACY_SERVICE') -and
            (@($priorResults['LEGACY_SERVICE'] | Where-Object { $_.Savings -gt 0 }).Count -gt 0)) { return $null }

        $tenantFamily = if ($tenant.ContainsKey('TenantFamily')) { $tenant.TenantFamily } else { 'Enterprise' }
        if ($tenantFamily -eq 'Enterprise') { return $null }

        # 250-seat safety buffer (300-seat hard limit minus headroom)
        $bizFamilyConsumed = if ($tenant.ContainsKey('BusinessFamilyConsumed')) { $tenant.BusinessFamilyConsumed } else {
            # Missing key suppresses every BUNDLE_OPPORTUNITY rec (safe default) -- log it
            # so a misconfigured tenantCtx doesn't silently zero this scenario's findings.
            Write-Log "BusinessFamilyConsumed missing from TenantContext -- BUNDLE_OPPORTUNITY suppressed" -Level WARN
            999
        }
        if ($bizFamilyConsumed -ge 250) { return $null }

        # THE CAP IS ON PROVISIONED SEATS, and the gate above cannot see them. A tenant
        # provisioned at/over 300 with seats still unassigned passes the assigned check
        # while commerce refuses the very Business Standard seat this card tells the
        # customer to buy -- the same correction made in 190-Arbitrage.
        #
        # This became REACHABLE when 190 started withdrawing its cap-blocked cards: the
        # APPS_ARBITRAGE defer below is SAVINGS-AWARE, so zeroing 190's card stops that
        # defer firing and hands the user straight to this scenario. Without this gate the
        # report would carry 190 saying the seats cannot be purchased and 278 booking a
        # saving that requires purchasing them.
        #
        # UNMEASURED SUPPRESSES, exactly like the BusinessFamilyConsumed sentinel above --
        # a draft of this used a -1 that fell through instead, contradicting its own
        # neighbour three lines up. ContainsKey is TRUE for a key set to $null or '', and
        # [int] casts both to 0, which would read as zero seats provisioned: the most
        # permissive answer possible, on a figure nobody measured. TryParse is what
        # separates a measured 0 from no answer at all.
        $bizProvisioned278 = 0
        $bizProvMeasured278 = ($tenant.ContainsKey('BusinessFamilyProvisioned') -and
            [int]::TryParse([string]$tenant.BusinessFamilyProvisioned, [ref]$bizProvisioned278) -and
            $bizProvisioned278 -ge 0)
        if (-not $bizProvMeasured278) {
            Write-Log "BusinessFamilyProvisioned missing or unreadable in TenantContext -- BUNDLE_OPPORTUNITY suppressed (the 300-seat limit counts provisioned seats and cannot be confirmed)" -Level WARN
            return $null
        }
        if ($bizProvisioned278 -ge 300) { return $null }

        # Check for standalone app SKUs
        $standaloneAppSkus = Get-StandaloneAppsSkus
        $appSku = $ctx.SkuList | Where-Object { $_ -in $standaloneAppSkus } | Select-Object -First 1
        if (-not $appSku) { return $null }

        # Single-claimant vs 070-DuplicateDetection (Priority 70, runs first): mirrors
        # 190-Arbitrage's identical SKU-precise defer on this same SKU set (its own
        # dupTags checks) -- a co-held suite may already cover $appSku via SuiteIncludes,
        # in which case 070 claims it at full cost and this consolidation's delta would
        # double-book the same euros.
        $dupTags278 = @('DUPLICATE', 'DUPLICATE_REVIEW')
        if (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags $dupTags278 -Sku $appSku) { return $null }

        # 190-Arbitrage's APPS_ARBITRAGE (Priority 190, runs first) fires on
        # OFFICESUBSCRIPTION alone, with NO Exchange-SKU requirement -- the conflict with
        # both of this file's paths below is about the Apps SKU itself being
        # double-priced, not about which Exchange tier accompanies it, so ONE guard here
        # (computed once, right after $appSku is resolved) protects Path 1 (Kiosk+Apps)
        # AND Path 2 (Exchange Plan 1+Apps) instead of duplicating the check per path.
        # Scoped to OFFICESUBSCRIPTION specifically: APPS_ARBITRAGE never targets
        # O365_BUSINESS/SMB_BUSINESS (already Apps-for-Business), so guarding those too
        # would over-suppress an unrelated finding. SAVINGS-AWARE, mirroring
        # 090/145/190/255/260's own guards. ContainsKey before the indexer.
        $appsArbitrageClaimed = $priorResults.ContainsKey('APPS_ARBITRAGE') -and
            (@($priorResults['APPS_ARBITRAGE'] | Where-Object { $_.Savings -gt 0 }).Count -gt 0)
        if ($appsArbitrageClaimed -and $appSku -eq 'OFFICESUBSCRIPTION') { return $null }

        $results = [System.Collections.Generic.List[Recommendation]]::new()

        # Batch 2 (co-held disclosure): Business Standard's bundled apps are Apps for
        # BUSINESS (O365_BUSINESS in its suiteIncludes) -- consolidating an Apps for
        # Enterprise (OFFICESUBSCRIPTION) holder into it is the same capability downgrade
        # 190-Arbitrage's APPS_ARBITRAGE covers with a Learn-verified SCA caveat; reuse
        # the shared clause. O365_BUSINESS/SMB_BUSINESS holders already have Apps for
        # Business, so no caveat applies to them.
        $appsScaNote = if ($appSku -eq 'OFFICESUBSCRIPTION') {
            " Note: Business Standard provides Apps for Business rather than Apps for Enterprise -- $(Get-AppsForBusinessScaNote)"
        } else { "" }

        # -- Path 1: Exchange Kiosk + Apps -> Business Standard --
        $hasKiosk = @($ctx.SkuList | Where-Object { $_ -eq "EXCHANGEDESKLESS" }).Count -gt 0
        if ($hasKiosk) {
            $kioskPrice = Get-SkuMonthlyPrice "EXCHANGEDESKLESS"
            $appCost = Get-SkuMonthlyPrice $appSku
            $combinedCost = $kioskPrice + $appCost
            # M365_BUSINESS_STANDARD is the current Business Standard partnumber;
            # O365_BUSINESS_PREMIUM is the prepaid-legacy alias kept as fallback.
            $bizStdPrice = Get-SkuMonthlyPrice "M365_BUSINESS_STANDARD"
            if ($bizStdPrice -le 0) { $bizStdPrice = Get-SkuMonthlyPrice "O365_BUSINESS_PREMIUM" }
            if ($combinedCost -gt $bizStdPrice -and $bizStdPrice -gt 0) {
                $savings = [math]::Round($combinedCost - $bizStdPrice, 2)
                $annualSavings = [math]::Round($savings * 12, 2)
                $appName = Resolve-SkuFriendlyName $appSku
                # Quota derived from SkuData.MailboxQuotaOverrideGB (CodeRabbit PR24)
                # rather than a hardcoded "100 GB" literal, matching the sibling scenarios.
                $bizStdQuotaGB = Get-MailboxQuotaGB -SkuData $tenant.SkuData -Skus @('M365_BUSINESS_STANDARD')
                $rec = [Recommendation]::new()
                $rec.Tag = 'BUNDLE_OPPORTUNITY'
                # EX-07(a) (follow-up F5, 2026-08-29): this consolidation is also a cross-family
                # move onto a Business-tier SKU. Placed before the closing "Note: Business SKUs
                # limited..." sentence -- this card's savings figure is stated mid-sentence
                # ("saves .../mo (.../yr) and upgrades...") rather than in a trailing chip-able
                # money sentence, so there is no badge position at the end of the body to
                # protect; the pre-existing closing Note/SCA-caveat order is kept unchanged.
                $rec.Text = "Exchange Kiosk ($([char]0x20AC)$($kioskPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) + $appName ($([char]0x20AC)$($appCost.ToString('N2', [cultureinfo]::InvariantCulture))/mo) = $([char]0x20AC)$($combinedCost.ToString('N2', [cultureinfo]::InvariantCulture))/mo. Consolidating into M365 Business Standard ($([char]0x20AC)$($bizStdPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) saves $([char]0x20AC)$($savings.ToString('N2', [cultureinfo]::InvariantCulture))/mo ($([char]0x20AC)$($annualSavings.ToString('N2', [cultureinfo]::InvariantCulture))/yr) and upgrades the mailbox from 2 GB to $bizStdQuotaGB GB with 1 TB OneDrive included. This cross-family move assumes a CSP or Microsoft Customer Agreement purchasing vehicle. Under an Enterprise Agreement with an Enterprise Commitment, Business-family seats for qualified users can breach the enrollment terms -- confirm the agreement type before proceeding. Note: Business SKUs limited to 300-seat tenants.$appsScaNote"
                $rec.Savings = $annualSavings; $rec.Confidence = 'High'; $rec.Tier = 2
                $results.Add($rec)
            }
        }

        # -- Path 2: Exchange Plan 1 + Apps -> Business Standard --
        $hasExoPlan1 = @($ctx.SkuList | Where-Object { $_ -eq "EXCHANGESTANDARD" }).Count -gt 0

        # BF-100 (same-seat class a): two earlier scenarios already claim the EXCHANGESTANDARD
        # licence this path folds into Business Standard -- 275-StandaloneExoShelfware
        # (EXO_SHELFWARE, removing it outright on zero email activity) and 205-ExchangeKiosk
        # (EXO_KIOSK, downgrading it to Kiosk). All three are Tier 2, so OutputWriter sums
        # them; measured on an EXCHANGESTANDARD + OFFICESUBSCRIPTION seat with zero email:
        # EUR 21.24 (205) + EUR 42.00 (275) + EUR 83.16 (this) = EUR 146.40 booked against an
        # EUR 175.20 stack, describing three incompatible futures for one mailbox.
        #
        # ONE combined check because the remedy is identical either way: whichever of the two
        # took the licence, this consolidation must not re-book it. They are NOT mutually
        # exclusive producers -- that was assumed during planning and measured false: 205 has
        # no email-activity gate, so a zero-email OWA-only Plan 1 holder under 1843 MB fires
        # BOTH. The -or therefore does real work on both operands, not just one.
        #
        # Path 1 (Kiosk + Apps) deliberately gets no such guard: it requires EXCHANGEDESKLESS,
        # which 275 does not recognise as a standalone EXO plan (its list is Plan 1/Plan 2
        # only) and which 205 targets as its downgrade DESTINATION rather than its source.
        #
        # SKU-PRECISE since cubic PR #165, which found the hole the earlier tag-keyed form
        # left: 275 prices the FIRST standalone Exchange plan in SkuList order, so on a seat
        # holding both Plan 1 and Plan 2 its card can be about the Plan 2 while this path
        # consolidates the Plan 1 -- a claim on a different licence, and the tag-wide form
        # deleted this finding for it. Both producers now name their subject licence (275:167,
        # 205:139), so the claim is matched against EXCHANGESTANDARD, which is the only
        # licence this path prices.
        #
        # Savings-aware per cross-cutting rule 1: 205's unmeasured-email-app branch and 275's
        # price-guarded branch both book 0, which claims nothing and leaves this consolidation
        # genuinely available.
        #
        # Written as an explicit foreach, not a nested Where-Object: the outer filter would
        # bind $_ to the tag while the inner one rebinds it to the rec, which is the kind of
        # $_ shadowing that reads as correct and is one edit away from silently inverting.
        $exoPlan1Claimed278 = $false
        foreach ($_exoTag in @('EXO_SHELFWARE', 'EXO_KIOSK')) {
            if (-not $priorResults.ContainsKey($_exoTag)) { continue }
            $_exoClaimedSkus = @($priorResults[$_exoTag] | Where-Object { $_.Savings -gt 0 } |
                ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus')) { $_.Metadata.FlaggedSkus } })
            if ($_exoClaimedSkus -contains 'EXCHANGESTANDARD') { $exoPlan1Claimed278 = $true }
        }
        # 265 may keep the mailbox on the Plan 1 (ReliedUponSkus), or hold the downgrade because the mailbox may still be
        # needed (MailboxHeldSkus), whether or not it books: a swap does not take it.
        if ($priorResults.ContainsKey('F3_TO_F1') -and @($priorResults['F3_TO_F1'] | Where-Object { $_.Metadata -and (
                    @($_.Metadata['ReliedUponSkus']) -contains 'EXCHANGESTANDARD' -or
                    @($_.Metadata['MailboxHeldSkus']) -contains 'EXCHANGESTANDARD') }).Count -gt 0) {
            $exoPlan1Claimed278 = $true
        }
        if ($hasExoPlan1 -and -not $hasKiosk -and -not $exoPlan1Claimed278) {
            $exoP1Price = Get-SkuMonthlyPrice "EXCHANGESTANDARD"
            $appCost = Get-SkuMonthlyPrice $appSku
            $combined = $exoP1Price + $appCost
            # M365_BUSINESS_STANDARD is the current Business Standard partnumber;
            # O365_BUSINESS_PREMIUM is the prepaid-legacy alias kept as fallback.
            $bizStdPrice = Get-SkuMonthlyPrice "M365_BUSINESS_STANDARD"
            if ($bizStdPrice -le 0) { $bizStdPrice = Get-SkuMonthlyPrice "O365_BUSINESS_PREMIUM" }
            if ($combined -gt $bizStdPrice -and $bizStdPrice -gt 0) {
                $savings = [math]::Round($combined - $bizStdPrice, 2)
                $annSavings = [math]::Round($savings * 12, 2)
                $appName = Resolve-SkuFriendlyName $appSku
                $rec = [Recommendation]::new()
                $rec.Tag = 'BUNDLE_OPPORTUNITY'
                # EX-07(a): same disclosure and same rationale as Path 1 above -- placed before
                # the closing "Note:" sentence since this card's savings figure is also stated
                # mid-sentence, not in a trailing chip-able money sentence.
                $rec.Text = "Exchange Plan 1 ($([char]0x20AC)$($exoP1Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo) + $appName ($([char]0x20AC)$($appCost.ToString('N2', [cultureinfo]::InvariantCulture))/mo) = $([char]0x20AC)$($combined.ToString('N2', [cultureinfo]::InvariantCulture))/mo. Consolidating into M365 Business Standard ($([char]0x20AC)$($bizStdPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) saves $([char]0x20AC)$($savings.ToString('N2', [cultureinfo]::InvariantCulture))/mo ($([char]0x20AC)$($annSavings.ToString('N2', [cultureinfo]::InvariantCulture))/yr) and includes Teams + 1 TB OneDrive. This cross-family move assumes a CSP or Microsoft Customer Agreement purchasing vehicle. Under an Enterprise Agreement with an Enterprise Commitment, Business-family seats for qualified users can breach the enrollment terms -- confirm the agreement type before proceeding. Note: Business SKUs limited to 300-seat tenants.$appsScaNote"
                $rec.Savings = $annSavings; $rec.Confidence = 'High'; $rec.Tier = 2
                $results.Add($rec)
            }
        }

        if ($results.Count -eq 0) { return $null }
        # Finding 36: the engine asks whether this account activates Office on a shared computer, which Business Standard does not include.
        foreach ($bundle in $results) { $bundle.Metadata.SharedActivationMove = @{ Source = $appSku; Target = 'O365_BUSINESS_PREMIUM' } }
        # Only a genuinely eligible bundle reaches this point. Like 190, do not
        # price a replacement of enterprise Apps on confirmed or open high privilege.
        $high = $ctx.IsAdmin -and -not $ctx.IsLowPrivAdmin
        if ($appSku -eq 'OFFICESUBSCRIPTION' -and ($high -or (Test-LoaAdminStatusUnresolved -Ctx $ctx -HighPrivilegeOnly))) {
            $reason = if ($high) {
                'This account holds a high-privilege role. Consolidation could be reconsidered if administrative responsibilities move to a separate account.'
            } else {
                'The audit could not rule out a high-privilege role. Consolidation depends on confirming that no such role applies.'
            }
            $mail = if ($hasKiosk) { 'Exchange Online Kiosk' } else { 'Exchange Online Plan 1' }
            foreach ($bundle in $results) {
                $bundle.Savings = 0
                $bundle.Confidence = 'Review'
                $bundle.Text = "$reason Replacing $mail and Microsoft 365 Apps for enterprise with Microsoft 365 Business Standard would also require equivalent application support. No savings are included.$appsScaNote"
            }
        }
        return $results.ToArray()
    }
}
