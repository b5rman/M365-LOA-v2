# 200-EntraP2Downgrade.ps1 - Standalone Entra ID P2 -> P1 downgrade
# Source: M365-LOA.ps1 lines 5537-5550
@{
    Tag = 'ENTRA_P2_DOWNGRADE'; Category = 'Entra P2 Downgrade'; Tier = 2; Confidence = 'Medium'; Priority = 200
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        # Defer when 010 has claimed this account for license REMOVAL (DISABLED_ACCOUNT /
        # DISABLED_ACCOUNT_REVIEW / DISABLED_SHARED_MAILBOX / INACTIVE_HOLD) -- a right-
        # sizing rec on top would contradict it and double-claim savings. NOT suppressed
        # for SHARED_MAILBOX_HOLD: a disabled shared mailbox kept licensed for a hold
        # still benefits from add-on reclaims (the base license stays). Replaces the old
        # blanket -not IsAccountEnabled, which over-suppressed the hold case.
        if (Test-DisabledForRemoval $priorResults) { return $null }

        $hasStandaloneP2 = $ctx.SkuList -contains "AAD_PREMIUM_P2"
        if (-not $hasStandaloneP2) { return $null }
        if ($ctx.IsAdmin) { return $null }
        if ($ctx.PimEligibleRoles -or $ctx.PimActiveRoles) { return $null }
        if ($ctx.RiskPolicies) { return $null }

        # Suppress when a Tier-1 removal/dormancy rec already covers this user -- a P2->P1
        # downgrade on a license being recommended for removal is contradictory noise.
        # Matches the standard suppression set used by peer right-sizers.
        # SUITE_INVERSION / E5_CONSOLIDATION (085, Priority 85): that scenario counts this
        # standalone P2 as an E5-add-on and recommends consolidating UP to E5 -- a P2->P1
        # downgrade contradicts it. Defer to the authoritative E5 path.
        if ($priorResults.ContainsKey('DORMANT') -or
            $priorResults.ContainsKey('DORMANT_ADMIN') -or $priorResults.ContainsKey('AUTOMATION_ACCOUNT') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $priorResults.ContainsKey('NEVER_SIGNED_IN') -or
            $priorResults.ContainsKey('SUITE_INVERSION') -or $priorResults.ContainsKey('E5_CONSOLIDATION')) { return $null }

        $p2Price = Get-SkuMonthlyPrice "AAD_PREMIUM_P2"
        $p1Price = Get-SkuMonthlyPrice "AAD_PREMIUM"
        $savings = [math]::Round($p2Price - $p1Price, 2)
        if ($savings -le 0) { return $null }

        $annSavings = [math]::Round($savings * 12, 2)
        $rec = [Recommendation]::new()
        $rec.Text = "Has standalone Entra ID P2 ($([char]0x20AC)$($p2Price.ToString('N2'))/mo) but is not an admin (no PIM) and not in scope for Risk-Based CA. A downgrade to Entra ID P1 ($([char]0x20AC)$($p1Price.ToString('N2'))/mo) may be worth considering. Savings: $([char]0x20AC)$($savings.ToString('N2'))/mo ($([char]0x20AC)$($annSavings.ToString('N2'))/yr)."
        $rec.Savings = $annSavings; $rec.Confidence = 'Medium'; $rec.Tier = 2
        return $rec
    }
}
