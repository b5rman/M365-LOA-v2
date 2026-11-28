# 106-PstnCallingPlanRightsize.ps1 - International calling plan on a domestic-only caller
#
# A holder of the Domestic AND International Calling Plan (MCOPSTN2, EUR 20.80/mo) who
# placed PSTN calls but ZERO international calls over the report window is a candidate to
# downgrade to the Domestic Calling Plan (MCOPSTN1, EUR 10.40/mo). The domestic vs.
# international split comes from the getPstnCalls call log (destinationContext), collected
# by modules/PstnCollection.psm1 and exposed per-user as $tenant.PstnCallProfile[UPN].
#
# Boundary with 105-TeamsPhone: when PSTN data is available, BOTH scenarios key on the same
# authoritative getPstnCalls log, so the space partitions cleanly -- 105 owns 0 PSTN calls
# (CALLING_PLAN_SHELFWARE, remove), 106 owns "PSTN calls exist and ALL are confirmed
# domestic" (downgrade the international plan), and calls including any international leg
# justify the plan (neither fires). Unknown-context calls (destinationContext outside
# domestic/international, bucketed by ConvertTo-PstnUserProfile) also suppress 106 -- an
# unclassifiable call could be international, so advising a domestic-only downgrade on that
# data is not defensible (review 2026-07 S1); such users get neither 105 nor 106, which is
# the intended conservative outcome. A user absent from the PSTN profile is left to 105.
# 106 also defers to 105's shelfware tag and to any Tier-1 removal that already claims the
# whole license cost, so a plan is never double-claimed.
# Verified SKU/price mapping (Microsoft Learn licensing-service-plan-reference
# + teams-add-on-licensing): MCOPSTN2 = International, MCOPSTN1 = Domestic (3000/1200 min).
# NOT a minute-tier step-down (licence expert, 2026-10-11, reviewed 2026-10-12): MCOPSTN_6 (240
# min) and MCOPSTN5_US (120 min, US) are valid targets from MCOPSTN1 / MCOPSTN2 for a caller
# under 240 or 120 minutes a month, but the profile this scenario reads counts CALLS, not
# minutes (ConvertTo-PstnUserProfile tallies rows; getPstnCalls' duration field is not
# summed), so no per-user minute threshold can be supported today and the map stays as it is.
# MCOPSTNEAU2 (Telstra) is a regional carrier plan, never a minute-tier target; MCOPSTNPP is
# pay-per-minute consumption, never a target.
@{
    # Category is deliberately DISTINCT from 105's 'Teams Phone Review' (review 2026-07 S6):
    # Get-PrimaryCategory rollups (heatmap tile, Excel pivot, SummaryXLS) must not conflate
    # "remove the calling plan entirely" (105) with "downgrade to the domestic plan" (106).
    # Matches this tag's TagDisplay label.
    Tag = 'PSTN_RIGHTSIZE'; Category = 'Calling Plan Right-Sizing'; Tier = 2; Confidence = 'Medium'; Priority = 106
    DependsOn = @('PstnData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if (-not $tenant -or -not $tenant.SkuData) { return $null }

        # International-capable calling plan -> its domestic-only downgrade target.
        $intlToDomestic = @{
            'MCOPSTN2'      = 'MCOPSTN1'       # Domestic AND International -> Domestic
            'MCOPSTN_2_GOV' = 'MCOPSTN_1_GOV'  # GCC variant (target unpriced -> Review branch)
        }

        $userIntlSku = $null
        foreach ($sku in $ctx.SkuList) {
            if ($intlToDomestic.ContainsKey($sku)) { $userIntlSku = $sku; break }
        }
        if (-not $userIntlSku) { return $null }

        # Defer to 105's zero-calls shelfware tag and to any Tier-1 removal already claiming
        # this user's full license cost (mirrors 105-TeamsPhone's suppression set) so the
        # calling-plan euros are never double-claimed.
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        if ((Test-DormancyRemovalPresent $priorResults -HoldSafe) -or $priorResults.ContainsKey('NO_ACTIVITY') -or
            $priorResults.ContainsKey('BACKGROUND_SYNC') -or $priorResults.ContainsKey('ONBOARDING_WATCH') -or
            $priorResults.ContainsKey('CALLING_PLAN_SHELFWARE')) { return $null }

        # BF-079 (same-seat class a, twin of 105's own BF-106 guard): 020-SharedMailbox and
        # 025-NonHumanPremium price the WHOLE account -- 020's netted swap books
        # (AnnualCost - MDO P1), 025's books (MonthlyCost - EXO Plan 2) * 12 and its
        # disclosure note even names the other priced SKUs the figure assumes go with it --
        # so this plan's euros already sit inside their claim. Both are Tier 2, so
        # OutputWriter SUMS a downgrade delta on top of a whole-account figure that already
        # removed the plan. Both legs are genuinely reachable: 020 fires for a shared
        # mailbox, 025 for a room/equipment account holding a premium suite, and either can
        # hold a calling plan. SAVINGS-AWARE -- a retain-only prior (SHARED_MAILBOX_HOLD /
        # SHARED_MAILBOX_RETAIN are separate, always-Savings=0 tag keys) claims no euros and
        # must leave this downgrade live. Tag-keyed rather than SKU-precise by necessity:
        # neither producer stamps Metadata.FlaggedSkus, and a whole-account claim has no
        # single SKU to key on.
        foreach ($claimTag in @('SHARED_MAILBOX', 'NON_HUMAN_PREMIUM')) {
            if ($priorResults.ContainsKey($claimTag) -and
                (@($priorResults[$claimTag] | Where-Object { $_.Savings -gt 0 }).Count -gt 0)) { return $null }
        }

        # Per-user PSTN profile (keyed by UPN). Absent => no PSTN calls at all => that is
        # 105's calling-plan-shelfware territory, not a rightsize; defer.
        $profile = $null
        if ($tenant.ContainsKey('PstnCallProfile') -and $tenant.PstnCallProfile.ContainsKey($ctx.UPN)) {
            $profile = $tenant.PstnCallProfile[$ctx.UPN]
        }
        if (-not $profile -or [int]$profile.Total -le 0) { return $null }

        # Any international call justifies the international plan.
        if ([int]$profile.International -gt 0) { return $null }

        # Paging-truncation guard (PR #84 deferred cubic finding): a truncated call log
        # cannot prove the absence of international calls -- the missing pages may hold
        # them. Presence (the early-return above) is still trustworthy on partial data.
        if (-not (Test-PstnDataComplete -Tenant $tenant)) { return $null }

        # An unknown-context call could be international -- only advise the downgrade when
        # every recorded call is confirmed domestic (Total == Domestic > 0).
        if ([int]$profile.Unknown -gt 0) { return $null }
        if ([int]$profile.Domestic -le 0) { return $null }

        # Zero international but the user IS placing domestic PSTN calls -> downgrade candidate.
        $targetSku = $intlToDomestic[$userIntlSku]
        $srcName   = Resolve-SkuFriendlyName $userIntlSku
        $tgtName   = Resolve-SkuFriendlyName $targetSku
        $srcPrice  = Get-SkuMonthlyPrice $userIntlSku
        $tgtPrice  = Get-SkuMonthlyPrice $targetSku
        # RC6 ord 38: getPstnCalls is hard-capped at 90 days regardless of -ReportPeriod
        # (Get-PstnCallWindow) -- on a D180 run, the raw ReportPeriod token overstated the
        # zero-international observation window by 2x. Use the REAL queried window
        # (threaded through Get-PstnData -> orchestrator -> here), not the request token.
        $pstnWindowDays = if ($tenant.ContainsKey('PstnWindowDays')) { $tenant.PstnWindowDays } else { 90 }
        $domesticCount = [int]$profile.Domestic
        # RC6 ord 39: ConvertTo-PstnUserProfile buckets every non-bot row (placed AND
        # received) into Domestic/International without filtering by callType -- "placed"
        # overclaimed direction the data does not distinguish.
        $callCtx = "$domesticCount domestic PSTN call(s) recorded (placed or received) and 0 international in the last $pstnWindowDays days"
        $eur = [char]0x20AC

        $rec = [Recommendation]::new()
        $rec.Tag = 'PSTN_RIGHTSIZE'; $rec.Tier = 2
        $rec.Metadata['FlaggedSkus'] = [string[]]@($userIntlSku)

        if ($srcPrice -gt 0 -and $tgtPrice -gt 0 -and ($srcPrice - $tgtPrice) -gt 0) {
            $save   = [math]::Round($srcPrice - $tgtPrice, 2)
            $annual = [math]::Round($save * 12, 2)
            $rec.Text = "User holds $srcName ($eur$($srcPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) but has $callCtx. Consider whether downgrading to $tgtName ($eur$($tgtPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) is appropriate -- review whether this user needs to place international calls, even occasionally. Note: Microsoft's PSTN call log does not include Telstra calling plans. Potential savings: $eur$($save.ToString('N2', [cultureinfo]::InvariantCulture))/mo ($eur$($annual.ToString('N2', [cultureinfo]::InvariantCulture))/yr)."
            $rec.Savings = $annual; $rec.Confidence = 'Medium'
        } else {
            # Target plan not in the current price list (e.g. GCC variants): surface the
            # candidate without a euro figure rather than assert an unverifiable number.
            $rec.Text = "User holds $srcName but has $callCtx. Consider whether downgrading to $tgtName (the domestic-only equivalent) is appropriate -- review whether this user needs international calling. A savings figure is unavailable because the domestic plan is not in the current price list. Note: Microsoft's PSTN call log does not include Telstra calling plans."
            $rec.Savings = 0; $rec.Confidence = 'Review'
        }
        return $rec
    }
}
