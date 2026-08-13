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

        # Defer to 230-DefenderOverlap when another held SKU BUNDLES Entra ID P2
        # (M365 E5 family / Defender Suite / EMS E5 / F5 Security): the standalone P2
        # is wholly redundant there, so a P2->P1 downgrade is the wrong advice (the
        # user needs neither tier standalone) and would double-claim the euros 230
        # books as full removal. Classification lives in Helpers'
        # Test-SkuBundlesEntraP2 (shared with 230 -- single source of truth);
        # prerequisite products (Entra Suite, Governance) deliberately do NOT count
        # as bundlers there, see the helper's doc comment.
        foreach ($heldSku in $ctx.SkuList) {
            if (Test-SkuBundlesEntraP2 $heldSku) { return $null }
        }
        # Governance P2 REQUIRES Entra ID P2 (plan-comparison PDF footnote 14). Reaching
        # this point means no other held SKU bundles P2, so this standalone P2 is the
        # prerequisite base -- a P2->P1 downgrade would break the license chain.
        if (@($ctx.SkuList | Where-Object { $_ -in @('ENTRA_ID_GOVERNANCE_P2', 'Microsoft_Entra_ID_Governance_P2') }).Count -gt 0) { return $null }

        if ($ctx.IsAdmin) { return $null }
        if ($ctx.PimEligibleRoles -or $ctx.PimActiveRoles) { return $null }
        if ($ctx.RiskPolicies) { return $null }

        # RC2 (finding #69): IsAdmin/PimEligibleRoles/PimActiveRoles/RiskPolicies all
        # ultimately depend on the PIM, admin-role, and CA/Risk Graph fetches in
        # EntraCollection.psm1 -- each fails closed to an empty lookup (with only a log
        # WARN) on a transient Graph error, so "not an admin, no PIM, not in CA scope" is
        # indistinguishable from "we couldn't check." Per Bruno's call: still surface the
        # downgrade (a real savings opportunity should not disappear over a data hiccup),
        # demoted to Review with a caveat naming which check(s) could not be verified --
        # Savings is NOT zeroed here (unlike the EXO-not-connected class of RC2 fixes),
        # since a failed fetch is a one-run hiccup on a signal that's independently
        # re-checked every audit run, not a structurally-unverifiable premise.
        $pimLoaded200   = if ($tenant -and $tenant.ContainsKey('PimDataLoaded'))    { $tenant.PimDataLoaded }    else { $true }
        $adminLoaded200 = if ($tenant -and $tenant.ContainsKey('AdminRolesLoaded')) { $tenant.AdminRolesLoaded } else { $true }
        $caLoaded200    = if ($tenant -and $tenant.ContainsKey('CaDataLoaded'))     { $tenant.CaDataLoaded }    else { $true }
        $entraFeatureDataAvailable = ($pimLoaded200 -and $adminLoaded200 -and $caLoaded200)

        # Suppress when a Tier-1 removal/dormancy rec already covers this user -- a P2->P1
        # downgrade on a license being recommended for removal is contradictory noise.
        # Matches the standard suppression set used by peer right-sizers.
        # SUITE_INVERSION / E5_CONSOLIDATION (085, Priority 85): that scenario counts this
        # standalone P2 as an E5-add-on and recommends consolidating UP to E5 -- a P2->P1
        # downgrade contradicts it. Defer to the authoritative E5 path.
        if ($priorResults.ContainsKey('DORMANT') -or
            $priorResults.ContainsKey('DORMANT_ADMIN') -or $priorResults.ContainsKey('AUTOMATION_ACCOUNT') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $priorResults.ContainsKey('NEVER_SIGNED_IN') -or $priorResults.ContainsKey('ONBOARDING_WATCH') -or
            $priorResults.ContainsKey('SUITE_INVERSION') -or $priorResults.ContainsKey('E5_CONSOLIDATION')) { return $null }

        $p2Price = Get-SkuMonthlyPrice "AAD_PREMIUM_P2"
        $p1Price = Get-SkuMonthlyPrice "AAD_PREMIUM"
        $savings = [math]::Round($p2Price - $p1Price, 2)
        if ($savings -le 0) { return $null }

        $annSavings = [math]::Round($savings * 12, 2)
        $rec = [Recommendation]::new()
        if ($entraFeatureDataAvailable) {
            $rec.Text = "Has standalone Entra ID P2 ($([char]0x20AC)$($p2Price.ToString('N2'))/mo) but is not an admin (no PIM) and not in scope for Risk-Based CA. A downgrade to Entra ID P1 ($([char]0x20AC)$($p1Price.ToString('N2'))/mo) may be worth considering. Savings: $([char]0x20AC)$($savings.ToString('N2'))/mo ($([char]0x20AC)$($annSavings.ToString('N2'))/yr)."
            $rec.Confidence = 'Medium'
        } else {
            # Self-review fix: only name a check as a confirmed negative when its OWN fetch
            # actually loaded -- the original wording unconditionally claimed "shows no admin
            # role, no PIM eligibility, and no Risk-Based CA scope" for every partial-failure
            # case, then separately said the failed subset "could not be verified," directly
            # contradicting itself on whichever signal actually failed.
            $confirmedParts = [System.Collections.Generic.List[string]]::new()
            if ($pimLoaded200) { [void]$confirmedParts.Add('no PIM eligibility') }
            if ($adminLoaded200) { [void]$confirmedParts.Add('is not an admin') }
            if ($caLoaded200) { [void]$confirmedParts.Add('is not in scope for Risk-Based CA') }
            $confirmedNote = if ($confirmedParts.Count -gt 0) { "This account $($confirmedParts -join ' and '). " } else { "" }
            $failedChecks = [System.Collections.Generic.List[string]]::new()
            if (-not $pimLoaded200) { [void]$failedChecks.Add('PIM role eligibility') }
            if (-not $adminLoaded200) { [void]$failedChecks.Add('admin role assignments') }
            if (-not $caLoaded200) { [void]$failedChecks.Add('Risk-Based Conditional Access scope') }
            $rec.Text = "Has standalone Entra ID P2 ($([char]0x20AC)$($p2Price.ToString('N2'))/mo). $($confirmedNote)$($failedChecks -join ' and ') could not be verified this run (Graph fetch failed) -- confirm before downgrading. If clear, Entra ID P1 ($([char]0x20AC)$($p1Price.ToString('N2'))/mo) may be worth considering. Savings: $([char]0x20AC)$($savings.ToString('N2'))/mo ($([char]0x20AC)$($annSavings.ToString('N2'))/yr)."
            $rec.Confidence = 'Review'
        }
        # BF-016 single-claimant plumbing: name the standalone P2 this rec's euros are
        # booked against, so 232-EntraSuiteOverlap (Priority 232, runs after) can tell that
        # its own Entra Suite consolidation would be an ALTERNATIVE treatment of the very
        # same license rather than an independent saving. Both scenarios are Tier 2, so
        # without this OutputWriter summed the P2->P1 delta and the Suite delta on one row.
        # Reached only past the `if ($savings -le 0) { return $null }` guard above, so the
        # claim always corresponds to real booked savings and can never be vacuous.
        $rec.Savings = $annSavings; $rec.Tier = 2
        $rec.Metadata = @{ FlaggedSkus = [string[]]@('AAD_PREMIUM_P2') }
        return $rec
    }
}
