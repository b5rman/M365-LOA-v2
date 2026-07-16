# 091-TeamsStandaloneShelfware.ps1 - Standalone Microsoft Teams SKU with zero Teams activity
# Standalone Teams SKUs (Microsoft_Teams_EEA_New / Microsoft_Teams_Enterprise_New) bundle
# Exchange Online Kiosk and Office for the Web alongside Teams itself (verified against
# Microsoft Learn licensing-service-plan-reference, 2026-07-05) -- so zero Teams activity
# alone does not justify full reclaim if the bundled mailbox/web apps are still in use.
@{
    Tag = 'TEAMS_STANDALONE_SHELFWARE'; Category = 'Teams Standalone Shelfware'; Tier = 1; Confidence = 'Medium'; Priority = 91
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        # Guards against booking savings on a user whose data wasn't actually measured
        # (e.g. a no-SignInData run) -- same position/rationale as 090-TeamsUnbundling's
        # ActiveUser guard.
        if (-not $ctx.ActiveUser) { return $null }
        if (Test-DisabledForRemoval $priorResults) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null }
        # Defer to Tier-1 full-removal scenarios -- reclaim is moot if the whole account
        # is already flagged for removal (same suppression list as 090-TeamsUnbundling;
        # DORMANT_ADMIN and AUTOMATION_ACCOUNT are emitted by 040 INSTEAD OF plain
        # DORMANT for those sub-cases, so checking DORMANT alone misses them).
        if ($priorResults.ContainsKey('DORMANT') -or $priorResults.ContainsKey('NEVER_SIGNED_IN') -or $priorResults.ContainsKey('ONBOARDING_WATCH') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $priorResults.ContainsKey('DISABLED_ACCOUNT') -or
            $priorResults.ContainsKey('DORMANT_ADMIN') -or $priorResults.ContainsKey('AUTOMATION_ACCOUNT') -or
            $priorResults.ContainsKey('STALE_SIGNIN') -or $priorResults.ContainsKey('DEVICE_ACCOUNT')) { return $null }

        $teamsStandaloneSkus = @('Microsoft_Teams_EEA_New', 'Microsoft_Teams_Enterprise_New')
        $tsSku = $ctx.SkuList | Where-Object { $_ -in $teamsStandaloneSkus } | Select-Object -First 1
        if (-not $tsSku) { return $null }
        # Defer when 070-DuplicateDetection already claimed this SKU's cost (a suite
        # co-hold makes the standalone Teams SKU redundant coverage, priced there
        # instead) -- single-claimant rule, same idiom as 095/100/175/240.
        if (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE', 'DUPLICATE_REVIEW') -Sku $tsSku) { return $null }
        if ($ctx.TeamsTotal -gt 0) { return $null }

        $tsCost = Get-SkuMonthlyPrice $tsSku
        $tsAnnual = [math]::Round($tsCost * 12, 2)

        # The SKU bundles an Exchange Online Kiosk mailbox, Office for the Web, and
        # OneDrive for Business (Basic 2) alongside Teams -- zero Teams activity does
        # not by itself mean the license is unused if any of the bundled apps are active.
        $bundledActive = ($ctx.EmailTotal -gt 0) -or $ctx.UsesWeb -or ($ctx.ODTotal -gt 0)

        $rec = [Recommendation]::new()
        $rec.Tag = 'TEAMS_STANDALONE_SHELFWARE'
        if (-not $bundledActive) {
            $rec.Text = "Holds $(Resolve-SkuFriendlyName $tsSku) ($([char]0x20AC)$($tsCost.ToString('N2'))/mo) with 0 Teams activity, and no use of the bundled Exchange Online Kiosk mailbox, Office for the Web, or OneDrive either. Reclaiming this license may be worth considering. Annual savings: $([char]0x20AC)$($tsAnnual.ToString('N2'))"
            $rec.Savings = $tsAnnual; $rec.Confidence = 'Medium'; $rec.Tier = 1
        } else {
            $rec.Text = "Holds $(Resolve-SkuFriendlyName $tsSku) ($([char]0x20AC)$($tsCost.ToString('N2'))/mo) with 0 Teams activity, but the bundled Exchange Online Kiosk mailbox, Office for the Web, or OneDrive shows activity. Full removal would also remove mailbox/web/file access -- review whether Teams is genuinely needed before reclaiming. Annual cost: $([char]0x20AC)$($tsAnnual.ToString('N2'))"
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
        }
        return $rec
    }
}
