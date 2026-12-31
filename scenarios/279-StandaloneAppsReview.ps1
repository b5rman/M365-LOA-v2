# 279-StandaloneAppsReview.ps1 - Standalone desktop app SKU on web/mobile-only user
# Source: M365-LOA.ps1 lines 5900-5912
# Detects: OFFICESUBSCRIPTION, O365_BUSINESS, SMB_BUSINESS with no desktop activations
# Renumbered 276 -> 279 (review 2026-07 S3, same idiom as 273's renumbering from 072):
# at 276 this savings-0 informational review ran BEFORE 278-BundleOpportunity and the two
# gave contradictory advice on the same standalone Apps SKU (downgrade the Apps SKU vs.
# keep it and consolidate Exchange+Apps into Business Standard). Running after 278 lets
# this scenario defer to the priced consolidation via priorResults.
@{
    Tag = 'STANDALONE_APPS'; Category = 'Standalone Apps Review'; Tier = 2; Confidence = 'Medium'; Priority = 279
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if (-not $ctx.M365App) { return $null }

        # Single source of truth shared with 080-FrontlinePipeline.ps1/082-
        # FrontlineComplianceBreach.ps1 (CodeRabbit DRY finding on PR #46).
        $standaloneAppSkus = Get-StandaloneAppsSkus
        $appSku = $ctx.SkuList | Where-Object { $_ -in $standaloneAppSkus } | Select-Object -First 1
        if (-not $appSku) { return $null }

        # Defer to 278-BundleOpportunity (runs first since the 276->279 renumbering): when
        # the same standalone Apps SKU is part of a priced Exchange+Apps consolidation into
        # Business Standard, a simultaneous "downgrade the Apps SKU" note would contradict
        # it. When 278 stays silent (Enterprise family, seat cap, no Exchange plan, price
        # guard), this informational review still fires as before.
        if ($priorResults.ContainsKey('BUNDLE_OPPORTUNITY')) { return $null }
        # FORWARDING_MAILBOX (2026-10-05, the downgrades beside the forward-only reclaim; review round 1):
        # 135's booked Mail Contact conversion takes the Apps licence away with the rest of the stack, so
        # this review's downgrade note beside it is moot -- and 278, which the line above defers to, now
        # stands down beside a booked conversion, which released this card on seats where 278 used to
        # book (the PR #255 rule). Savings-aware (Helpers' Test-ForwardingReclaimBooked).
        # 2026-10-09 route ruling: the same stand-down now covers every booked whole-account route through the one
        # predicate (Helpers' Test-WholeAccountRouteBooked: the guest review, the legacy-protocol replacement, the
        # forward-only conversion, the shared-mailbox and non-human removals, the dormancy removals), because a
        # downgrade note on a licence the route removes is void.
        if (Test-WholeAccountRouteBooked $priorResults) { return $null }

        # Single-claimant rule: defer when 070 already flagged this standalone Apps SKU as
        # duplicate-of-suite (FlaggedSkus metadata) -- e.g. a full suite (which already covers
        # the app) plus a standalone Apps SKU would otherwise get 070's "drop the redundant
        # standalone SKU" advice AND this scenario's "downgrade to F3/E1" advice at once.
        # BF-041: consolidated onto Test-SkuClaimedByPrior (this loop was that helper's body,
        # inlined verbatim).
        if (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE','DUPLICATE_REVIEW') -Sku $appSku) { return $null }

        # Must have web/mobile activity but NO desktop
        if ($ctx.UsesDesktop) { return $null }
        if (-not $ctx.UsesWeb -and -not $ctx.UsesMobile) { return $null }

        $appCost = Get-SkuMonthlyPrice $appSku
        $appAnnual = [math]::Round($appCost * 12, 2)
        $appName = Resolve-SkuFriendlyName $appSku
        $tenantFamily = if ($tenant.ContainsKey('TenantFamily')) { $tenant.TenantFamily } else { 'Enterprise' }
        # 250-seat safety buffer (300-seat hard limit minus headroom) -- mirrors
        # 190-Arbitrage's cross-family eligibility gate. A Mixed tenant that genuinely
        # holds a handful of Business-family seats amid thousands of Enterprise seats must
        # not be named Business Basic once that migration would push the combined
        # Business-family footprint past the 300-seat cap; fall back to the
        # always-available Enterprise-family targets instead (seat-cap protection sweep,
        # 2026-07-12). Savings is always 0 on this informational review, so no dollar
        # figure rides on this -- only the wording's factual accuracy.
        $combinedArbitrageSeats = Get-CombinedArbitrageSeats -Tenant $tenant
        $standaloneTarget = if ($tenantFamily -eq 'Enterprise' -or $combinedArbitrageSeats -gt 250) { "F3 or O365 E1" } else { "Business Basic or F3" }
        # Audit finding 31: no Frontline plan for a recent Copilot user, and the web-only plan only where the use fits it.
        $copilotUse279 = Get-LoaCopilotEvidenceSentence -Ctx $ctx -Tenant $tenant
        if ($copilotUse279) {
            $webPlan279 = if ($standaloneTarget -like '*E1*') { 'STANDARDPACK' } else { 'O365_BUSINESS_ESSENTIALS' }
            $copilotBlocked279 = (Get-LoaCopilotPlanGateForUser -Ctx $ctx -Tenant $tenant -TargetSku $webPlan279).Blocked
            $standaloneTarget = if ($copilotBlocked279) { '' } else { Resolve-SkuFriendlyName $webPlan279 }
        }
        $targetText279 = if ($standaloneTarget) { " A downgrade to $standaloneTarget may be worth exploring if no desktop dependency exists." } else { ' No smaller plan is named until that use is reviewed: it would have no desktop apps.' }
        # Register item 40 (owner, 2026-12-30): a smaller plan has no shared computer activation. Asked only of a license that carries the
        # right, and only while no other license on the account keeps it.
        $sharedUse279 = $ctx.SharedComputerActivated -eq $true -and (Test-LoaSkuCarriesSharedActivation -Sku $appSku -SkuData $tenant.SkuData) -and
            -not (Get-LoaSharedActivationSurvivor -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSku $appSku)
        if ($sharedUse279) { $targetText279 = ' The activation report shows shared computer activation for this account, so no smaller plan is named. Confirm how Office is deployed for this user before any change.' }
        if ($copilotUse279) { $targetText279 = " $copilotUse279$targetText279" }

        # RC6 ord 89: identical shape to 190-Arbitrage's ord-66 fix -- the gate is
        # ctx.UsesDesktop (M365 Apps USAGE report, ReportPeriod-scoped), never the
        # Activations report, so "(no desktop activations)" overclaimed. Same final
        # phrasing as 190 for customer-facing consistency across the two files.
        $rpDays279 = if ($tenant -and $tenant.ContainsKey('ReportPeriod')) { $tenant.ReportPeriod -replace '\D','' } else { '90' }
        $rec = [Recommendation]::new()
        $rec.Text = "$appName ($([char]0x20AC)$($appCost.ToString('N2', [cultureinfo]::InvariantCulture))/mo) assigned but user only uses web/mobile versions (no desktop app usage detected in the last $rpDays279 days).$targetText279 Annual cost: $([char]0x20AC)$($appAnnual.ToString('N2', [cultureinfo]::InvariantCulture))."
        $rec.Savings = 0; $rec.Confidence = 'Medium'; $rec.Tier = 2
        if ($sharedUse279) { $rec.Metadata['SharedActivationReview'] = $true }   # for the short summary
        return $rec
    }
}
