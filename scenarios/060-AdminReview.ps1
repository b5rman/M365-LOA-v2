# 060-AdminReview.ps1 - Admin account with unnecessary productivity licenses
# Source: M365-LOA.ps1 lines 4458-4484
# Detects: admin accounts holding full productivity suites when they only need security SKUs.

@{
    Tag        = 'ADMIN_REVIEW'
    Category   = 'Admin Review'
    Tier       = 2
    Confidence = 'Review'
    Priority   = 60
    DependsOn  = @()
    Evaluate   = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)

        if (-not $ctx.IsAdmin) { return $null }
        if (-not $ctx.IsLicensed) { return $null }
        # BF-044: 010-DisabledAccount (Priority 10) already claimed this account for license
        # removal. Advising that daily productivity work "should run from a separate non-admin
        # account" for an account that is disabled and being reclaimed is a contradictory card.
        # Savings are 0 on both sides, so this removes noise, not money. SHARED_MAILBOX_HOLD is
        # deliberately NOT matched -- see Test-DisabledForRemoval's docstring: there the license
        # is retained, so the admin-account question is still live.
        if (Test-DisabledForRemoval $priorResults) { return $null }

        # RC7 ordinal 22: the _E3 literal below does not exist anywhere in this repo's SKU
        # data (Learn only documents the _E5 variant) -- a typo that made a pure security
        # add-on fail this safe-list and get flagged as productivity shelfware.
        # RC7 ordinal 23: ENTRA_SUITE/ENTRA_ID_GOVERNANCE(_P2) are identity/security-only
        # SKUs this same file already classifies as PIM licenses worth retaining (see
        # $hasPimLicense below) -- omitting them here made the safe-list filter and the PIM
        # classification contradict each other on the same SKU. WIN_DEF_ATP/MDATP_XPLAT are
        # real standalone Defender for Endpoint SKUs (per 230-DefenderOverlap) with no
        # productivity apps at all.
        $adminSafeSkus = @(
            "AAD_PREMIUM","AAD_PREMIUM_P2","INTUNE_A","INTUNE_A_D","ATA",
            "IDENTITY_THREAT_PROTECTION","IDENTITY_THREAT_PROTECTION_FOR_EMS_E5",
            "RIGHTSMANAGEMENT","RIGHTSMANAGEMENT_ADHOC","ATP_ENTERPRISE",
            "THREAT_INTELLIGENCE","INFORMATION_PROTECTION_COMPLIANCE",
            "EMSPREMIUM","EMS","ADALLOM_STANDALONE",
            "FLOW_FREE","POWER_BI_STANDARD","TEAMS_FREE","TEAMS_EXPLORATORY",
            "POWERAPPS_VIRAL","FLOW_P2_VIRAL","WINDOWS_STORE","STREAM",
            "MCOPSTNC","MCOPSTNPP","POWERAPPS_DEV",
            "PHONESYSTEM_VIRTUALUSER","ENTRA_SUITE","ENTRA_ID_GOVERNANCE",
            "ENTRA_ID_GOVERNANCE_P2","WIN_DEF_ATP","MDATP_XPLAT"
        )
        $appBearingSkus = @($ctx.SkuList | Where-Object { $_ -notin $adminSafeSkus })
        if ($appBearingSkus.Count -eq 0) { return $null }

        # Differentiate active PIM elevation from eligible-only assignment, and gate the
        # retention advisory on whether the user actually HOLDS a PIM-licensed SKU. PIM
        # (eligible + activation flow) requires Entra ID P2, Entra ID Governance, Entra ID
        # Governance P2, or Entra Suite. Eligible-but-no-license is a real anomaly worth
        # surfacing -- the assignment cannot be activated and is likely stale (project
        # handover, ex-employee cleanup gap, license-swap remnant, or emergency-access ghost).
        # RC7 self-review fix: ENTRA_ID_GOVERNANCE_P2 held standalone (not bundled inside
        # ENTRA_SUITE) was previously missing from this check -- it is a real, independent
        # PIM-enabling SKU (see 200-EntraP2Downgrade's own P2-prerequisite handling), so a
        # standalone holder was falsely told they "no longer hold a PIM-licensed SKU" despite
        # holding one. That FIX is correct and must stay; an earlier version of THIS COMMENT
        # justified it by claiming EffectiveSkuSet only ever gains the SKU via ENTRA_SUITE's
        # suiteIncludes expansion, which is false -- UserContext.psm1:589 adds every HELD
        # partnumber to EffectiveSkuSet directly, which is precisely why a standalone holder
        # reaches this test at all.
        $hasPimLicense = ($ctx.EffectiveSkuSet.Contains("AAD_PREMIUM_P2") -or
                          $ctx.EffectiveSkuSet.Contains("ENTRA_ID_GOVERNANCE") -or
                          $ctx.EffectiveSkuSet.Contains("ENTRA_ID_GOVERNANCE_P2") -or
                          $ctx.EffectiveSkuSet.Contains("ENTRA_SUITE"))
        # DELIBERATELY NOT $hasPimLicense, and NOT to be "simplified" into it. The two
        # predicates answer two different questions and only one of them is about this file:
        #   $hasPimLicense        -- does this account HOLD a PIM-enabling SKU?  Drives the
        #                            WORDING ("retain ..." vs "no PIM-licensed SKU is held").
        #   $hasPimEntitlement110 -- does this account satisfy 110's OWN entitlement test?
        #                            One HALF of the pointer gate below (see $assessedBy110).
        # This mirrors 110:81's own token set VERBATIM, which omits ENTRA_ID_GOVERNANCE_P2.
        # The sets diverge on exactly one population: a holder of STANDALONE
        # ENTRA_ID_GOVERNANCE_P2. That SKU has no suiteIncludes row of its own, and the only
        # bundle carrying it (ENTRA_SUITE) also carries ENTRA_ID_GOVERNANCE and
        # AAD_PREMIUM_P2 -- so a bundle-derived holder satisfies 110 too, and only the
        # standalone holder falls in the gap. Such an account genuinely holds a PIM license
        # AND still receives 110's priced card, so it needs the retention wording and the
        # pointer AT THE SAME TIME. Widening 110:81 would change a ComplianceCost-bearing
        # card, so it is tracked separately as FU-A15; until then this file's job is to
        # state 110's CURRENT behaviour, not the behaviour it ought to have.
        $hasPimEntitlement110 = ($ctx.EffectiveSkuSet.Contains("AAD_PREMIUM_P2") -or
                                 $ctx.EffectiveSkuSet.Contains("ENTRA_ID_GOVERNANCE") -or
                                 $ctx.EffectiveSkuSet.Contains("ENTRA_SUITE"))
        # CUBIC round 2: the entitlement test alone does NOT decide whether that card exists.
        # 110 reaches its PIM block (110:88) only past FOUR early returns, every one of which
        # can silence PIM_COMPLIANCE while the entitlement test still says "no entitlement":
        #   110:61  $ctx.IsRoomOrEquipment
        #   110:62  $ctx.IsPhoneResource
        #   110:65  -not $ctx.IsAccountEnabled -and $ctx.IsLicensed
        #   110:70  $priorResults.ContainsKey('DEVICE_ACCOUNT')
        # Two of the four are already PROVABLY excluded by this file's own guards and are
        # deliberately NOT restated -- an unfalsifiable term is this repo's own banned form:
        #   - 110:65's `-and $ctx.IsLicensed` half is guaranteed by 060:16 above, so only the
        #     enabled half is a live residual here.
        #   - DEVICE_ACCOUNT's SOLE emitter (028-DeviceAccount.ps1:24) returns on $ctx.IsAdmin,
        #     which 060:15 REQUIRES, so that key can never be present when this file runs.
        # The enabled residual is genuinely live, not theoretical: for a disabled, licensed
        # shared mailbox on litigation hold, 010 emits SHARED_MAILBOX_HOLD and returns
        # (010:91-100, 010:249), and Test-DisabledForRemoval deliberately EXCLUDES that tag --
        # so a disabled account really does reach this line. Room and phone resources have no
        # guard here at all beyond the $adminSafeSkus filter, which an app-bearing SKU passes.
        # 110:88 also requires PIM roles; every branch below has already established those.
        # tests/Scenarios.Tests.ps1 carries the lockstep drift guard over 110's early returns.
        $assessedBy110 = (-not $ctx.IsRoomOrEquipment -and
                          -not $ctx.IsPhoneResource -and
                          $ctx.IsAccountEnabled)
        $pimPointer = if (-not $hasPimEntitlement110 -and $assessedBy110) { ' PIM licensing is assessed separately.' } else { '' }
        # C1 (PR-A coherence): these four sentences used to close on the LICENSING
        # question ("retain Entra ID P2", "verify the licensing") -- which for an account
        # 110 assesses is exactly the question 110 performs and prices under PIM_COMPLIANCE.
        # Two cards asking the same licensing question is the duplication; this scenario's
        # own question is the ADMIN-REVIEW one (are these role assignments still needed).
        # Each branch is refocused on that question, and the FOUR STATES ARE PRESERVED:
        # activations-vs-eligible-only is a real usage distinction, and licensed-vs-
        # unlicensed is what makes an eligibility unusable (and therefore likely stale).
        # Collapsing them into one sentence would delete both distinctions.
        #
        # The pointer is appended ONCE, below, gated on $pimPointer's predicate -- never woven
        # into the branch sentences. A branch-by-branch pointer is what produced the earlier
        # error in both directions: first claiming a separate assessment on the two LICENSED
        # branches where AAD_PREMIUM_P2/Governance/Suite holders never receive one, then
        # withholding it from the standalone Governance-P2 holder who does. Appending once
        # from the predicate that mirrors 110 makes both states correct by construction, and
        # the no-PIM-roles branch structurally cannot acquire a pointer.
        $pimBody = if ($ctx.PimActiveRoles -and $hasPimLicense) {
            ' PIM activations detected on a PIM-licensed account -- review whether the elevated role assignments are still needed, and retain the PIM-enabling license while they remain in place.'
        } elseif ($ctx.PimActiveRoles -and -not $hasPimLicense) {
            ' PIM activations detected, but no PIM-licensed SKU is held -- review whether the elevated role assignments are still needed.'
        } elseif ($ctx.PimEligibleRoles -and $hasPimLicense) {
            ' PIM-eligible role assignments detected on a PIM-licensed account, with no recent activations on record -- review whether the eligibilities are still needed, and retain the PIM-enabling license while elevation is still expected.'
        } elseif ($ctx.PimEligibleRoles -and -not $hasPimLicense) {
            ' PIM-eligible role assignments detected, but no PIM-licensed SKU is held, so they cannot be activated and may be stale -- review whether the eligibilities are still needed.'
        } else { '' }
        $pimNote = if ($pimBody) { "$pimBody$pimPointer" } else { '' }
        # Show role count rather than the full role list (some admins carry 15+ roles).
        $roleCount = if ($ctx.AdminRolesDisplay) {
            @($ctx.AdminRolesDisplay -split ',\s*' | Where-Object { $_ }).Count
        } else { 0 }
        $rolePart = if ($roleCount -gt 0) {
            $roleWord = if ($roleCount -eq 1) { 'role' } else { 'roles' }
            $privQual = if ($ctx.IsLowPrivAdmin) { 'low-priv ' } else { '' }
            " ($roleCount $privQual$roleWord)"
        } else { '' }
        # Hybrid SKU display: name them inline when there are 1-3 (compact, self-contained);
        # collapse to count when 4+ to avoid a wall-of-text on outliers.
        $skuCount = $appBearingSkus.Count
        if ($skuCount -le 3) {
            $skuPart = ($appBearingSkus | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join ', '
        } else {
            $skuPart = "$skuCount paid productivity licenses"
        }

        # Batch 3 Item 6: show the usage the "separate non-admin account" suggestion is
        # weighed against. RC2: only when ActivityData was loaded. Role names stay
        # count-only by documented design choice -- do not add them here.
        $arActivityClause = if ($tenant -and $tenant.AvailableData -contains 'ActivityData') {
            if ($ctx.EmailTotal -gt 0 -or $ctx.TeamsTotal -gt 0) {
                " Measured workload activity in the period: $(Get-LoaCountPhrase -Count $ctx.EmailTotal -Singular 'email action'), $(Get-LoaCountPhrase -Count $ctx.TeamsTotal -Singular 'Teams action')."
            } else {
                " No measured email or Teams workload activity in the period."
            }
        } else {
            # B4 (PR-A coherence): the measured-zero sentence above is honest -- it renders
            # only inside the ActivityData branch, where the counters really were measured.
            # The unmeasured state was SILENT, so the card weighed "run daily work from a
            # separate non-admin account" against usage evidence it never showed and never
            # admitted it lacked. Say so instead.
            #
            # BF-109: the gate is the REPORT-LEVEL availability token above
            # ($tenant.AvailableData -contains 'ActivityData'), never this user's own absence
            # from a loaded report -- a user with no row in a report that DID download is a
            # measured zero, and hedging there would hedge every quiet account in the tenant.
            " Workload activity could not be measured for this account this run."
        }
        $arPrivClause = if (-not $ctx.IsLowPrivAdmin -and $ctx.AdminPrivilegeLevel) {
            " Admin privilege level: $($ctx.AdminPrivilegeLevel)."
        } else { "" }

        $rec = [Recommendation]::new()
        if ($ctx.IsLowPrivAdmin) {
            $rec.Text = "Admin account$rolePart holds $skuPart. A common pattern is to fold low-priv roles into the user's primary account rather than maintain a separate licensed admin identity.$pimNote$arActivityClause"
        } else {
            $rec.Text = "Admin account$rolePart carries $skuPart. Consider whether daily productivity work should run from a separate non-admin account.$pimNote$arActivityClause$arPrivClause"
        }
        $rec.Confidence = 'Review'
        $rec.Tier       = 2
        return $rec
    }
}
