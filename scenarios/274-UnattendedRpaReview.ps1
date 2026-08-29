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
#   State 1 -- the account holds OTHER paid licensing besides the unattended SKU: the
#             person is (or may be) covered by that, and the BOT is the trap (its
#             license pinned to a human identity). UNATTENDED_COHOLD, Tier 2 / Review /
#             Savings 0.
#   State 2 -- the unattended SKU is the account's ONLY paid license AND interactive
#             evidence exists: direct licensing shortfall (the unattended grant cannot
#             cover a person's interactive use). UNATTENDED_HUMAN_USE, Tier 3 / High /
#             Savings 0 / ComplianceCost 0 -- deliberately 0: pricing the "proper USL"
#             would be an invented figure (110's B1 school); the text names what is
#             needed instead.
#   State 3 -- disabled holder: 010-DisabledAccount already books that reclaim; this
#             scenario defers via Test-DisabledForRemoval and ships NO code for it.
# A fourth shape (enabled, unattended-only, NO interactive evidence) is likely a bot
# correctly doing bot work under a human-style named account -- still an
# assignment-hygiene review, emitted under UNATTENDED_COHOLD with its own wording.
#
# THE STATE-2 GATE IS A POSITIVE FACT, NOT AN ALLOW-LIST (review fix, 2026-08-29).
# The first draft gated state 2 on "no recognised human base suite", where anything the
# recognition list did not name read as ABSENT -- fail-open in the ACCUSING direction,
# the inverse of this repo's rule that unknown must never be the value that lets a claim
# through. Five real stacks were reproduced emitting a Tier 3 / High "this person is
# effectively unlicensed" accusation that the same CSV row's own Assigned Licenses
# column falsified: SPE_E3_RPA1 beside Microsoft_365_E3 (the "(500 seats min)_HUB"
# spelling -- in neither premiumSuites nor planCapabilityAliases, and 500-seat tenants
# are exactly this tool's population), M365_G3_GOV, M365EDU_A3_STUUSEBNFT,
# EXCHANGEENTERPRISE and OFFICESUBSCRIPTION. The gate is now "the non-unattended PAID
# residual is empty", which is measurable from the row itself; every "unattended +
# something we do not recognise" shape routes to the state-1 card, which NAMES the other
# license and asks whether it covers the person's use. Widening a recognition list
# instead would be whack-a-mole, and adding these spellings to premiumSuites would reach
# into Get-TenantFamilyInfo's Enterprise/Business classification.
# CONSEQUENCE, deliberate: F7's prose puts "unattended + an F3/E1-class base" in state 2.
# Under the paid-residual gate an E1/F1/F3/Business-Basic co-holder lands in state 1 by
# construction -- with the confident wording, since those spellings are on the
# recognition list below. That is the safe direction (a hygiene review instead of a
# compliance accusation) and it keeps the accusation on the one shape the audit can
# actually establish: nothing else paid is assigned.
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
        # Class-(c) contradictory advice -- 273's dormancy deference list verbatim (this
        # scenario copied every other 273 guard; missing this one was a review finding).
        # A dormancy scenario that already claimed the seat is proposing to REMOVE the
        # licence stack, while this card proposes rehoming the unattended licence and, in
        # state 2, buying a standard subscription -- quoting the account's last sign-in as
        # evidence of live interactive use, which a 420-day-old sign-in is not. Reproduced:
        # 040 booked a Tier 1 full reclaim on a 420-days-silent SPE_E3_RPA1 holder while
        # this card asked the customer to buy a subscription for the same seat.
        # Chosen over 110's Test-AnyFullRemovalClaimed + disclosure because there is no
        # figure here to zero (both tags book Savings 0 / ComplianceCost 0): 110 keeps its
        # card because the policy-scope gap is real whether or not the seat is reclaimed,
        # whereas THIS card's entire premise -- a person actively using the account -- is
        # what the dormancy finding denies. DORMANT_ADMIN and AUTOMATION_ACCOUNT are in the
        # list because 040 emits them INSTEAD OF the base DORMANT tag for those sub-cases.
        # WHOLE-SCENARIO, not state-2-only, and that is the deliberate half: the state-1
        # card ends "keeping this account on its standard user license alone", i.e. an
        # instruction to KEEP a licence that 040/050's Tier-1 card is booking for removal
        # on the same seat -- the same contradiction, in the arm a state-2-only guard
        # would leave live. ACCEPTED CONSEQUENCE, recorded rather than discovered later:
        # on a live run this makes the silent-bot arm rare, because an enabled,
        # unattended-only, zero-activity account is exactly what 030/040/050 tag first.
        # That arm survives only where no dormancy scenario claimed the seat.
        if ($priorResults.ContainsKey('NEVER_SIGNED_IN') -or $priorResults.ContainsKey('ONBOARDING_WATCH') -or $priorResults.ContainsKey('DORMANT') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $priorResults.ContainsKey('STALE_SIGNIN') -or $priorResults.ContainsKey('DORMANT_ADMIN') -or
            $priorResults.ContainsKey('AUTOMATION_ACCOUNT')) { return $null }

        # Membership: a held SKU is "unattended" when its zero-width-stripped partnumber
        # matches (?i)(unattended|_RPA1(_|$)). Verified on 2026-08-29 against every SKU key
        # in M365SkuData.json (660 distinct partnumbers across its sections, 656 of them
        # named): that expression matches exactly the six unattended-class entries --
        #   Microsoft_365_E3_EEA_(no_Teams)_Unattended_License
        #   SPE_E3_RPA1                  "Microsoft 365 E3 - Unattended License"
        #   M365_G3_RPA1_GOV             "Microsoft 365 G3 - Unattended License for GCC"
        #   M365EDU_A3_STUUSEBNFT_RPA1   "... A3 - Unattended License for students use benefit"
        #   POWERAUTOMATE_UNATTENDED_RPA(_GCC)   -- excluded again below
        # The `_RPA1` anchor is what keeps POWERAUTOMATE_ATTENDED_RPA out (it is the
        # ATTENDED product) and what keeps DEVELOPERPACK's incidental "RPA" substring out.
        # The two _RPA1 spellings whose partnumber lacks the word "unattended" have NO
        # alias entry, so no canonical hop recovers them: the previous exact-SPE_E3_RPA1
        # test left a lone G3/A3 unattended holder with NO card at all.
        # Deliberately NOT the alias map: SPE_E3_RPA1's alias/suiteIncludes row are PINNED
        # ABSENT (Helpers.Tests.ps1 'PARKED' It + UserContext.Tests.ps1 count-of-1 pin,
        # FU-24/EX-09) and must stay so.
        # Zero-width strip = the repo's canonical idiom (Resolve-SkuFriendlyName:417,
        # Test-CpcEnterpriseSku). Applied to the WHOLE predicate rather than to one leg,
        # which also makes the former `-ieq 'SPE_E3_RPA1'` branch redundant (that
        # partnumber ends in _RPA1) -- shipping it beside the regex would be dead code.
        # POWERAUTOMATE_* EXCLUDED: the Power Automate unattended RPA add-on is a
        # different product -- a per-bot capacity add-on, not an E3-equivalent user
        # subscription. Ruling EX-10 scopes to SPE_E3_RPA1 plus the unattended suite
        # spellings, both card texts are written for a SUITE ("only substantive license",
        # "keeping this account on its standard user license alone"), and the Product
        # Terms claim they make was examined for the E3-Unattended class only. This repo
        # has not verified the add-on's terms, so it makes no claim about it.
        $isUnattendedSku274 = {
            param([string]$Sku)
            if ([string]::IsNullOrWhiteSpace($Sku)) { return $false }
            $cleanSku274 = $Sku -replace '[\u200B\uFEFF]', ''
            if ($cleanSku274 -match '(?i)^POWERAUTOMATE') { return $false }
            return [bool]($cleanSku274 -match '(?i)(unattended|_RPA1(_|$))')
        }
        $unattendedSkus274 = @($ctx.SkuList | Where-Object { & $isUnattendedSku274 $_ })
        if ($unattendedSkus274.Count -eq 0) { return $null }
        # Display uses the HELD spelling's friendly name (single naming source of truth).
        $unattendedName274 = Resolve-SkuFriendlyName $unattendedSkus274[0]

        # -- The state-2 gate: is the unattended SKU the account's ONLY PAID license? --
        # The unattended matches are removed FIRST. That exclusion is load-bearing for the
        # aliased spellings too: the catalogue's *_Unattended_License variants alias to
        # SPE_E3, so leaving them in the residual would make the unattended license count
        # as its own cover and kill state 2 outright. (MIRROR of 025:96-97's relationship,
        # inverted: 025 ADDS SPE_E3_RPA1 to its premium set because a NON-HUMAN holder
        # belongs there; here no unattended SKU may ever read as human cover -- the
        # settled F7/A4 ruling.)
        # PAID, not merely held: SkuInventory.psm1:135-138 builds FreeSkuSet from the
        # explicit 0.00 price rows only, so an UNPRICED partnumber counts as PAID -- the
        # conservative direction, since an unknown paid SKU then softens the card instead
        # of licensing an accusation. A viral/free co-hold (FLOW_FREE, TEAMS_EXPLORATORY)
        # licenses nobody's sign-in and must not defeat the gate, which is what makes the
        # card's "only substantive license" wording true.
        # Statement-form assignment, never `$x = if (...) { $set }`: an if-EXPRESSION
        # assignment ENUMERATES the HashSet and silently loses its OrdinalIgnoreCase
        # comparer (PR #199 cubic P1).
        $freeSkuSet274 = New-Object -TypeName 'System.Collections.Generic.HashSet[string]' -ArgumentList ([StringComparer]::OrdinalIgnoreCase)
        if ($tenant -and $tenant.SkuData -and $tenant.SkuData.ContainsKey('FreeSkuSet') -and $tenant.SkuData.FreeSkuSet) {
            $freeSkuSet274 = $tenant.SkuData.FreeSkuSet
        }
        $otherSkus274 = @($ctx.SkuList | Where-Object { $_ -and -not (& $isUnattendedSku274 $_) })
        $otherPaidSkus274 = @($otherSkus274 | Where-Object { -not $freeSkuSet274.Contains($_) })
        $unattendedOnly274 = ($otherPaidSkus274.Count -eq 0)

        # WORDING ONLY -- this recognition list decides how confidently state 1 speaks, and
        # NEVER whether the state-2 accusation fires. A recognised human base (premium
        # suites alias-resolved, plus the lighter E1/F-series/Business Basic bases) gets
        # the "alongside a standard user license" card; anything else paid gets the card
        # that NAMES what is held and asks whether it covers the person. Emptying this list
        # may only make cards more tentative, never more accusing.
        $premiumSet274 = Get-PremiumSuiteSet -SkuData $tenant.SkuData -IncludeBusinessFamily
        $humanBaseLiterals274 = @('STANDARDPACK', 'DESKLESSPACK', 'SPE_F1', 'M365_F1', 'O365_BUSINESS_ESSENTIALS')
        $hasHumanBase274 = $false
        foreach ($sku in $otherPaidSkus274) {
            if (Test-IsPremiumSuite -Sku $sku -Set $premiumSet274 -SkuData $tenant.SkuData) { $hasHumanBase274 = $true; break }
            $canonical274 = Resolve-SkuCanonicalBase -Sku $sku -SkuData $tenant.SkuData
            if ($sku -in $humanBaseLiterals274 -or $canonical274 -in $humanBaseLiterals274) { $hasHumanBase274 = $true; break }
        }

        # Interactive evidence: a recorded interactive sign-in, or any measured workload
        # activity. The canonical string-or-empty idiom (215:50) -- LastSignIn is a
        # [string] and '' means "no sign-in on record".
        $hasSignInEvidence274 = -not [string]::IsNullOrWhiteSpace([string]$ctx.LastSignIn)
        $hasInteractiveEvidence274 = $hasSignInEvidence274 -or $ctx.HasAnyActivity

        if ($unattendedOnly274 -and $hasInteractiveEvidence274) {
            # State 2 -- the person's use is riding a license that cannot legally cover it.
            # Compliance lane, no invented euro figure.
            # The conclusion clause must never outrun the evidence clause: on the
            # activity-only path the card previously cited "their sign-ins" right after
            # declining to claim one (the S1-S6 cross-sentence-coherence class), so
            # evidence and claim are chosen together in one branch.
            if ($hasSignInEvidence274) {
                $evidence274 = "an interactive sign-in is on record (last: $($ctx.LastSignIn))"
                $claim274 = "Under Microsoft's licensing terms an unattended license cannot cover a person's interactive use, so this person is effectively unlicensed for their sign-ins -- verify the assignment terms with your reseller."
            } else {
                $evidence274 = 'workload activity is on record for this account'
                $claim274 = "Under Microsoft's licensing terms an unattended license cannot cover a person's own use of Microsoft 365, so that recorded workload use appears to be unlicensed -- verify the assignment terms with your reseller."
            }
            $rec = [Recommendation]::new()
            $rec.Tag = 'UNATTENDED_HUMAN_USE'
            $rec.Category = 'Unattended License Compliance'
            $rec.Text = "This account's only substantive license is $unattendedName274, an unattended/RPA license, yet $evidence274. $claim274 Review whether a standard user subscription should be assigned and the unattended license moved to a dedicated bot or service identity."
            $rec.Savings = 0; $rec.ComplianceCost = 0; $rec.Confidence = 'High'; $rec.Tier = 3
            return $rec
        }

        $rec = [Recommendation]::new()
        $rec.Tag = 'UNATTENDED_COHOLD'
        if ($hasHumanBase274) {
            # State 1 -- the human is covered by a standard license; the automation the
            # unattended license was bought for is the exposed party.
            $rec.Text = "This account holds $unattendedName274 alongside a standard user license. Microsoft's licensing terms assign unattended licenses to dedicated bot or service identities, not to named user accounts -- verify the assignment terms with your reseller. While the unattended license sits on this account, the automation it was bought for may be running unlicensed. Consider moving the unattended license to a dedicated bot identity and keeping this account on its standard user license alone."
        } elseif (-not $unattendedOnly274) {
            # State 1, unrecognised residual -- other paid licensing IS assigned, but this
            # audit does not classify it as a user base suite. Name it and ask; never
            # accuse. Up to three names, then a count, so a large stack stays readable.
            # Oxford "and" on the last item, the house join (Get-TeamsDependentAddonNote).
            $otherNames274 = @($otherPaidSkus274 | ForEach-Object { Resolve-SkuFriendlyName $_ })
            if ($otherNames274.Count -gt 3) {
                $otherNames274 = @($otherNames274[0..2]) + @("$($otherNames274.Count - 3) more")
            }
            if ($otherNames274.Count -eq 1) {
                $otherNamesText274 = $otherNames274[0]
            } elseif ($otherNames274.Count -eq 2) {
                $otherNamesText274 = "$($otherNames274[0]) and $($otherNames274[1])"
            } else {
                $otherNamesText274 = ($otherNames274[0..($otherNames274.Count - 2)] -join ', ') + ", and $($otherNames274[-1])"
            }
            $rec.Text = "This account holds $unattendedName274, an unattended/RPA license, alongside $otherNamesText274. Microsoft's licensing terms assign unattended licenses to dedicated bot or service identities, not to named user accounts -- verify the assignment terms with your reseller. Review whether the rest of this account's licensing covers the person's own use, and consider moving the unattended license to a dedicated bot identity."
        } else {
            # Enabled, unattended-only, silent: likely a bot correctly doing unattended
            # work under a human-style named account -- assignment hygiene, not a shortfall.
            $rec.Text = "This account's only substantive license is $unattendedName274, and no interactive sign-in or workload activity is on record -- consistent with a bot correctly doing unattended work under a human-style named account. Microsoft's licensing terms assign unattended licenses to dedicated bot or service identities, so moving this workload to a dedicated bot identity may be worth reviewing as assignment hygiene -- verify the assignment terms with your reseller."
        }
        $rec.Savings = 0; $rec.ComplianceCost = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
        return $rec
    }
}
