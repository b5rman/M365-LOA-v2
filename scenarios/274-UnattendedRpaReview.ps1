# 274-UnattendedRpaReview.ps1 - Unattended/RPA license on a human-style user account
# (EX-10, three-state per expert ruling F7/A4 -- BUGS/expert-answers-2026-08-29.md).
#
# Contractually settled (2026-08-29, Product Terms territory -- verify-with-reseller
# confidence class, so every claim below stays advisory and attributes the rule to
# Microsoft's terms): an unattended/RPA license is assignable only to bot/non-human
# identities; assigning it to a named human is an assignment breach regardless of use;
# the unattended SKU's plans can NEVER satisfy a human's licensing needs.
#
# Three states (F7):
#   State 1 -- co-holds a qualifying human base suite: the human is covered, the BOT is
#             the trap (its license pinned to a human identity). UNATTENDED_COHOLD,
#             Tier 2 / Review / Savings 0.
#   State 2 -- no human base but interactive evidence: direct licensing shortfall (the
#             unattended grant cannot cover a person's interactive use).
#             UNATTENDED_HUMAN_USE, Tier 3 / High / Savings 0 / ComplianceCost 0 --
#             deliberately 0: pricing the "proper USL" would be an invented figure
#             (110's B1 school); the text names what is needed instead.
#   State 3 -- disabled holder: 010-DisabledAccount already books that reclaim; this
#             scenario defers via Test-DisabledForRemoval and ships NO code for it.
# A fourth shape (enabled, unattended-only, NO interactive evidence) is likely a bot
# correctly doing bot work under a human-style named account -- still an
# assignment-hygiene review, emitted under UNATTENDED_COHOLD with its own wording.
#
# Both tags book Savings 0 and ComplianceCost 0, and deliberately stamp NO
# Metadata.FlaggedSkus: a claim with no money must never suppress another scenario's
# finding (160:209-216's rule).
@{
    Tag = 'UNATTENDED_COHOLD'; Category = 'Unattended License Review'; Tier = 2; Confidence = 'Review'; Priority = 274
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if ($ctx.IsGuest -or $ctx.IsRoomOrEquipment -or $ctx.IsPhoneResource -or $ctx.IsSharedMailbox) { return $null }
        # State 3 belongs to 010: a disabled holder's whole license stack is already
        # claimed for removal there (Test-DisabledForRemoval covers all four of 010's
        # removal tags, not just the raw DISABLED_ACCOUNT key -- 273's shape).
        if (Test-DisabledForRemoval $priorResults) { return $null }

        # Membership: a held SKU is "unattended" when the partnumber matches
        # (?i)unattended (the catalogue's *_Unattended_License spellings -- the same
        # case-insensitive literal idiom 255/256/270/271 use for their exclusions) OR is
        # exactly SPE_E3_RPA1 ("Microsoft 365 E3 - Unattended License", whose partnumber
        # does not contain the word). Deliberately NOT the alias map: SPE_E3_RPA1's
        # alias/suiteIncludes row are PINNED ABSENT (Helpers.Tests.ps1 'PARKED' It +
        # UserContext.Tests.ps1 count-of-1 pin, FU-24/EX-09) and must stay so.
        $unattendedSkus274 = @($ctx.SkuList | Where-Object {
            $_ -and ($_ -match '(?i)unattended' -or $_ -ieq 'SPE_E3_RPA1')
        })
        if ($unattendedSkus274.Count -eq 0) { return $null }
        # Display uses the HELD spelling's friendly name (single naming source of truth).
        $unattendedName274 = Resolve-SkuFriendlyName $unattendedSkus274[0]

        # State discrimination (F7): does any OTHER held SKU license the human's sign-in
        # at some tier? Premium suites (Enterprise + Business family, alias-resolved) OR
        # the lighter human bases (E1/F-series/Business Basic), held-or-canonical.
        #
        # MIRROR of 025:96-97's relationship, inverted: 025 ADDS SPE_E3_RPA1 to its
        # premium set because a NON-HUMAN unattended-license holder belongs there; this
        # scenario must NOT count any unattended SKU as a human base (its plans can never
        # license a human's sign-in -- the settled F7/A4 ruling), so the matched
        # unattended spellings are excluded from the candidate list BEFORE the premium
        # test. That exclusion is load-bearing for the aliased spellings too: the
        # catalogue's *_Unattended_License variants alias to SPE_E3, so an un-excluded
        # Test-IsPremiumSuite call would read the unattended license itself as a human
        # base and silently kill state 2.
        $premiumSet274 = Get-PremiumSuiteSet -SkuData $tenant.SkuData -IncludeBusinessFamily
        $humanBaseLiterals274 = @('STANDARDPACK', 'DESKLESSPACK', 'SPE_F1', 'M365_F1', 'O365_BUSINESS_ESSENTIALS')
        $otherSkus274 = @($ctx.SkuList | Where-Object { $_ -and $unattendedSkus274 -notcontains $_ })
        $hasHumanBase274 = $false
        foreach ($sku in $otherSkus274) {
            if (Test-IsPremiumSuite -Sku $sku -Set $premiumSet274 -SkuData $tenant.SkuData) { $hasHumanBase274 = $true; break }
            $canonical274 = Resolve-SkuCanonicalBase -Sku $sku -SkuData $tenant.SkuData
            if ($sku -in $humanBaseLiterals274 -or $canonical274 -in $humanBaseLiterals274) { $hasHumanBase274 = $true; break }
        }

        # Interactive evidence: a recorded interactive sign-in, or any measured workload
        # activity. The canonical string-or-empty idiom (215:50) -- LastSignIn is a
        # [string] and '' means "no sign-in on record".
        $hasInteractiveEvidence274 = (-not [string]::IsNullOrWhiteSpace([string]$ctx.LastSignIn)) -or $ctx.HasAnyActivity

        if (-not $hasHumanBase274 -and $hasInteractiveEvidence274) {
            # State 2 -- the person's interactive use is riding a license that cannot
            # legally cover it. Compliance lane, no invented euro figure.
            $evidence274 = if (-not [string]::IsNullOrWhiteSpace([string]$ctx.LastSignIn)) {
                "an interactive sign-in is on record (last: $($ctx.LastSignIn))"
            } else {
                "workload activity is on record for this account"
            }
            $rec = [Recommendation]::new()
            $rec.Tag = 'UNATTENDED_HUMAN_USE'
            $rec.Category = 'Unattended License Compliance'
            $rec.Text = "This account's only substantive license is $unattendedName274, an unattended/RPA license, yet $evidence274. Under Microsoft's licensing terms an unattended license cannot cover a person's interactive use, so this person is effectively unlicensed for their sign-ins -- verify the assignment terms with your reseller. Review whether a standard user subscription should be assigned and the unattended license moved to a dedicated bot or service identity."
            $rec.Savings = 0; $rec.ComplianceCost = 0; $rec.Confidence = 'High'; $rec.Tier = 3
            return $rec
        }

        $rec = [Recommendation]::new()
        $rec.Tag = 'UNATTENDED_COHOLD'
        if ($hasHumanBase274) {
            # State 1 -- the human is covered by a standard license; the automation the
            # unattended license was bought for is the exposed party.
            $rec.Text = "This account holds $unattendedName274 alongside a standard user license. Microsoft's licensing terms assign unattended licenses to dedicated bot or service identities, not to named user accounts -- verify the assignment terms with your reseller. While the unattended license sits on this account, the automation it was bought for may be running unlicensed. Consider moving the unattended license to a dedicated bot identity and keeping this account on its standard user license alone."
        } else {
            # Enabled, unattended-only, silent: likely a bot correctly doing unattended
            # work under a human-style named account -- assignment hygiene, not a shortfall.
            $rec.Text = "This account's only substantive license is $unattendedName274, and no interactive sign-in or workload activity is on record -- consistent with a bot correctly doing unattended work under a human-style named account. Microsoft's licensing terms assign unattended licenses to dedicated bot or service identities, so moving this workload to a dedicated bot identity may be worth reviewing as assignment hygiene -- verify the assignment terms with your reseller."
        }
        $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
        return $rec
    }
}
