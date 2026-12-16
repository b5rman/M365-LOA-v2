# 225-IntuneShelfware.ps1 - Standalone Intune/EMS with zero enrolled devices
# Source: M365-LOA.ps1 lines 5651-5670
# Only flag STANDALONE Intune SKUs - when Intune is bundled in E3/E5/Business Premium,
# the entitlement is not independently removable and flagging it is not actionable.
@{
    Tag = 'INTUNE_SHELFWARE'; Category = 'Intune Shelfware'; Tier = 2; Confidence = 'Medium'; Priority = 225
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null }
        # 028-DeviceAccount's DEVICE_ACCOUNT card already speaks to per-device-licensed
        # kiosks with no enrolled device -- no need for a redundant shelfware finding.
        if ($priorResults.ContainsKey('DEVICE_ACCOUNT')) { return $null }
        # 2026-10-09 route ruling: advice about using or fitting a licence that a booked whole-account route removes is void (Helpers' Test-WholeAccountRouteBooked: savings-aware, no hold-safe reading).
        if (Test-WholeAccountRouteBooked $priorResults) { return $null }

        # Only check STANDALONE Intune/EMS SKUs. Task D3: centralized in Helpers.psm1's
        # Get-IntuneStandaloneSkus (single source of truth shared with 227-
        # IntuneEnrollmentGap.ps1 -- was an inline literal with a "keep in sync" comment
        # on each side, which is exactly the drift that caused verified finding #17).
        # INTUNE_A_D and INTUNE_A_D_GOV are the per-device licenses -- still shelfware when the device count is 0.
        $intuneStandaloneSkus = Get-IntuneStandaloneSkus
        $matchedIntuneSkus = @($ctx.SkuList | Where-Object { $_ -in $intuneStandaloneSkus })
        if ($matchedIntuneSkus.Count -eq 0) { return $null }
        $hasDeviceLicenseOnly = @($matchedIntuneSkus | Where-Object { $_ -notin @('INTUNE_A_D', 'INTUNE_A_D_GOV') }).Count -eq 0
        # EMS / EMS E5 are SUITES -- Intune is only ONE of several workloads. Distinguish them
        # from the standalone per-user Intune license so the "remove the license" advice does not
        # read as dropping only Intune when it would actually strip the suite's identity and
        # information-protection workloads (Entra ID P1/P2, AIP, and on E5 Defender for Identity
        # and Defender for Cloud Apps).
        $matchedEmsSuite = @($matchedIntuneSkus | Where-Object { $_ -in @('EMS','EMSPREMIUM') })

        # Holding one of these licenses is the whole condition. Capabilities['IntunePlan1'] must not gate the card: of these licenses
        # the catalogue gives it to EMS and EMS E5 only, so beside a suite without Intune no standalone per-user Intune license ever got the card.
        # It decides the priority instead. Where the card is new it takes 282, the informational band after 281-OverlappingLicense
        # (110-ComplianceGaps and 150-CloudPcUtilization do the same): it books nothing, so it must not take the row's category and
        # tier, and with them the line the summary counts the money on, from a later card that books a saving.
        $hasIntuneCap = ($ctx.Capabilities -and $ctx.Capabilities['IntunePlan1'] -eq $true)
        $isPerDeviceAlone = ($matchedIntuneSkus.Count -eq 1 -and $matchedIntuneSkus[0] -eq 'INTUNE_A_D')
        $cardPriority = if ($hasIntuneCap -or $isPerDeviceAlone) { 225 } else { 282 }

        $results = [System.Collections.Generic.List[Recommendation]]::new()
        $managedDevicesLoaded = if ($tenant.ContainsKey('ManagedDevicesLoaded')) { $tenant.ManagedDevicesLoaded } else { $false }
        $userManagedDevices = $ctx.ManagedDeviceCount
        # "100% web-only" below is a zero in two reports. One that did not load reads as a zero too, so both must have loaded.
        $appReportsLoaded = @($tenant.AvailableData) -contains 'M365AppUsageData' -and @($tenant.AvailableData) -contains 'TeamsDeviceData'

        if ($managedDevicesLoaded -and $userManagedDevices -eq 0) {
            # Tier 1: zero enrolled devices - standalone Intune/EMS is pure shelfware
            $rec = [Recommendation]::new()
            # What a zero enrolled-device count measures: the audit reads Intune ENROLLED devices (Graph managedDevices), so 0 proves that no
            # device management (MDM) is in use. Intune app protection without enrollment (MAM-WE) is never collected -- the app has no
            # DeviceManagementApps.Read.All -- so the count says nothing about it, and the card must not call the Intune workload unused on the
            # strength of it. ONE sentence, assigned once and used by BOTH the EMS arm and the standalone arm below (lockstep); the
            # per-device arm keeps its own text. TEXT ONLY: Savings stays 0, the Tier and both Confidence lines below are untouched.
            # Lane B (B2): once the collector has run (TenantContext.IntuneAppProtection) the note says what it found instead -- ONE wording source,
            # Helpers' Get-IntuneAppProtectionSentence -Form Shelfware; with no key it is exactly the sentence above, word for word. The offer in
            # each arm waits for an app-protection review "once app protection use is reviewed" everywhere EXCEPT where app protection was measured
            # absent (a tenant with no app protection or app configuration policy has nothing to review): $mamReview225 is the clause, or nothing.
            $mamState225 = Get-IntuneAppProtectionState -Ctx $ctx -Tenant $tenant
            $mamNote225 = Get-IntuneAppProtectionSentence -Leg $mamState225 -Form Shelfware
            $mamReview225 = if ($mamState225.State -eq 'Absent') { '' } else { ' once app protection use is reviewed' }
            if ($hasDeviceLicenseOnly) {
                $rec.Text = "User holds a per-device Intune license but has 0 enrolled devices. The device account or shared/kiosk terminal may have been retired -- review whether the license can be released."
            } elseif ($matchedEmsSuite.Count -gt 0) {
                $emsName = if ($matchedEmsSuite[0] -eq 'EMSPREMIUM') { 'Enterprise Mobility + Security E5' } else { 'Enterprise Mobility + Security E3' }
                $bundleNote = if ($matchedEmsSuite[0] -eq 'EMSPREMIUM') {
                    'Entra ID P1 and P2 (Conditional Access, Privileged Identity Management, Identity Protection), Azure Information Protection P1, Microsoft Defender for Identity, and Microsoft Defender for Cloud Apps'
                } else {
                    'Entra ID P1 (Conditional Access) and Azure Information Protection P1'
                }
                # Batch 3 Item 11d: EffectiveSkuSet cannot answer "independently supplied" -- it
                # conflates this suite's own contribution. Check the OTHER held SKUs' direct
                # identity / SuiteIncludes for the two workloads the strip-warning cites.
                # A Teams Rooms licence is never one of those suppliers (owner ruling, 2026-11-21). It is a DEVICE licence: the catalogue rows of Teams Rooms Pro and Premium name
                # Entra ID P1 and Intune among their plans, but those plans belong to the meeting-room device, and a Teams Rooms licence on the same account is no evidence that the
                # PERSON keeps them. This scenario returns above for a shared mailbox and for a room or equipment mailbox, so every account that reaches this loop is a person's and the
                # exclusion needs no condition on the account. Which part numbers are Teams Rooms licences is Helpers' Test-SkuIsTeamsRoomsLicense, the one set (scenario 070 and the two
                # survivor readers ask it too). Before it, the note named Teams Rooms Pro among the licences that "would survive removal of the suite"; with no other supplier the
                # card now reads as it does on the suite alone.
                $isOtherSkus = @($ctx.SkuList | Where-Object { $_ -ne $matchedEmsSuite[0] -and -not (Test-SkuIsTeamsRoomsLicense -Sku $_) })
                $isSuiteIncludes = if ($tenant.SkuData -and $tenant.SkuData.ContainsKey('SuiteIncludes')) { $tenant.SkuData.SuiteIncludes } else { @{} }
                # cubic r1 F13: resolve other-held SKUs through PlanCapabilityAliases (same hop
                # idiom as Get-TenantFamilyInfo) and treat AAD_PREMIUM_P2 as satisfying the
                # Entra ID P1 capability (P2 is a superset of P1).
                $isAliases = if ($tenant.SkuData -and $tenant.SkuData.ContainsKey('PlanCapabilityAliases')) { $tenant.SkuData.PlanCapabilityAliases } else { @{} }
                # cubic r4 P2: a provider SKU whose relevant service plan is per-user disabled
                # does not actually supply the coverage -- mirrors 070-DuplicateDetection's own
                # UserDisabledPlansMap idiom exactly (UPN -> flat set of disabled plan ids,
                # not UPN -> SKU -> plans, so there is no reliable per-SKU attribution to gate
                # a direct-identity hit on; only the SuiteIncludes-based hit below is gated).
                $isUserDisabled = if ($tenant.ContainsKey('UserDisabledPlansMap') -and $tenant.UserDisabledPlansMap.ContainsKey($ctx.UPN)) { $tenant.UserDisabledPlansMap[$ctx.UPN] } else { $null }
                $isIndependent = @()
                $isClaimedOut = @()
                # B2 (PR-D): PR-A made this name EVERY held supplier instead of only the
                # first, which fixed the "hides a second supplier" half. The other half was
                # still live: a supplier another card BOOKS FOR REMOVAL on this same seat was
                # still named as the thing that "would survive". On the live 20260825 run the
                # survivor sentence credited "Microsoft Entra ID P1" -- the exact standalone
                # SKU the DUPLICATE segment one card away reclaims. A licence being removed
                # cannot be what keeps the capability alive.
                #
                # ASSIGN-then-filter, never pipe: Get-PriorClaimedSkus returns the
                # leading-comma `,[string[]]` form and piping it nests the array (the
                # documented consumption-contract trap). Savings-aware by the helper's own
                # contract -- a hedged or price-guarded stamp books nothing and is NOT a claim,
                # so a Review-only prior leaves the attribution exactly as it was.
                # REMOVAL claims only, and the distinction is load-bearing (Grok r1 HIGH):
                # Get-PriorClaimedSkus answers "whose euros are booked", which is NOT the same
                # question. Its own docstring names 125-GuestReview's NETTING case, where the
                # licence is subtracted from a baseline but STAYS on the seat -- such a SKU still
                # supplies the capability and must still count as a survivor. Only a card that
                # proposes REMOVING the licence invalidates the survival claim, and on the live
                # 20260825 run that card is 070-DuplicateDetection. Tag-scoped for that reason;
                # Test-SkuClaimedByPrior is the canonical single-SKU form (the idiom 230/240 use).
                # TWO axes, and BOTH are required -- neither helper alone is the predicate:
                #   Test-SkuClaimedByPrior is TAG-scoped but NOT savings-aware (in Helpers.psm1 --
                #     it returns true on any stamp, including a Savings=0 blocked/hedged card,
                #     which by this repo's rule is not a claim at all).
                #   Get-PriorClaimedSkus IS savings-aware but tag-AGNOSTIC, so it also catches
                #     125-GuestReview's netting, where the licence stays on the seat and does
                #     still supply the capability.
                # Intersecting them gives the only set that invalidates a survival claim:
                # booked euros UNDER a tag that proposes removing the licence.
                $isRemovalTags = @('DUPLICATE', 'DUPLICATE_REVIEW')
                # cubic r3 P2: a DOWNGRADE is a third state, neither "removed" nor "untouched".
                # 200-EntraP2Downgrade (Priority 200, runs first) stamps FlaggedSkus with
                # AAD_PREMIUM_P2 (200:143) and proposes swapping that licence for Entra ID P1.
                # So the SKU still supplies the P1 capability afterwards -- it must stay a
                # survivor -- but it can no longer promise P2, and the label is the only place
                # that distinction shows. Excluding it wholesale would invent a coverage gap;
                # ignoring it would promise P2 coverage the report is removing.
                $isDowngradeTags = @('ENTRA_P2_DOWNGRADE')
                $isBookedSkus  = Get-PriorClaimedSkus -PriorResults $priorResults
                foreach ($isCap in @(
                    @{ Ids = @('AAD_PREMIUM_P2', 'AAD_PREMIUM'); Label = 'Entra ID P1' },
                    @{ Ids = @('RIGHTSMANAGEMENT'); Label = 'Azure Information Protection P1' })) {
                    # A1/B2 (PR-A coherence): the attribution used to stop at the FIRST
                    # supplier found ("(via X)") -- which reads as though only that one
                    # license carries the capability, and quietly hides a second supplier
                    # that would still survive if X were itself removed by another card.
                    # Collect EVERY held supplier and name them all. TEXT-ONLY: the outer
                    # loop is per-CAPABILITY. NOTE (PR-D): that PR-A sentence used to end
                    # '...is unchanged' -- no longer true. The removal-claim filter below CAN
                    # drop a capability from $isIndependent, which is exactly its purpose, and
                    # the closing clause, strip clause and pluralisation all move with it.
                    $isProviders = @(); $isMatchedIds = @()
                    foreach ($isSku in $isOtherSkus) {
                        $isResolved = if ($isAliases.ContainsKey($isSku)) { $isAliases[$isSku] } else { $isSku }
                        $isHit = @($isCap.Ids | Where-Object {
                            # cubic r5: a positive survival claim must not stand when the
                            # plan is flagged disabled in the user's assignments -- gate the
                            # direct-identity hit on the flat disabled set too (the same
                            # conservative reading UserContext's EffectiveSkuSet applies).
                            if ($_ -eq $isResolved) { return -not ($isUserDisabled -and $isUserDisabled.Contains($_)) }
                            if ($isSuiteIncludes.ContainsKey($isResolved) -and $isSuiteIncludes[$isResolved] -contains $_) {
                                return -not ($isUserDisabled -and $isUserDisabled.Contains($_))
                            }
                            return $false
                        }) | Select-Object -First 1
                        if ($isHit) { $isProviders += $isSku; $isMatchedIds += $isHit }
                    }
                    # Only a supplier no prior card has claimed can carry a SURVIVAL claim.
                    # When every supplier found is already booked for removal the capability
                    # does NOT survive, so this capability is not added to $isIndependent at
                    # all -- which correctly flips the closing clause and the strip clause
                    # rather than asserting a survival the rest of the report contradicts.
                    $isSurviving = @($isProviders | Where-Object {
                        -not (($isBookedSkus -contains $_) -and
                              (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags $isRemovalTags -Sku $_))
                    })
                    if ($isProviders.Count -gt 0 -and $isSurviving.Count -eq 0) {
                        # Suppliers WERE found and every one is proposed for removal elsewhere.
                        # This is NOT the same state as "none found", and the closings below are
                        # written for "none found" -- saying "no independently-held replacement
                        # detected" or "not supplied by other held licenses" here would be false
                        # (it was detected; it IS held). Tracked separately so the text can say
                        # what is actually true. (Grok r1 HIGH x2.)
                        $isClaimedOut += $isCap.Label
                    }
                    if ($isSurviving.Count -gt 0) {
                        # cubic r3: a P2 match supersedes P1 -- say so, or the card leaves
                        # P2 looking unchecked while crediting only P1. Now that the full
                        # supplier list is collected, ANY P2 supplier earns the P2 label:
                        # keying it on the first hit alone would credit only P1 when the
                        # P1 supplier merely happens to sort ahead of the P2 one.
                        # The P1/P2 label must follow the SURVIVING suppliers only: keying it
                        # on the full match list would promise P2 coverage supplied solely by
                        # a licence another card removes.
                        $isSurvivingIds = @()
                        for ($isIx = 0; $isIx -lt $isProviders.Count; $isIx++) {
                            if ($isSurviving -notcontains $isProviders[$isIx]) { continue }
                            $isIdHere = $isMatchedIds[$isIx]
                            # Downgrade-claimed P2 keeps supplying P1, so the id it contributes to
                            # the label falls back to the replacement rather than dropping out.
                            if ($isIdHere -eq 'AAD_PREMIUM_P2' -and
                                ($isBookedSkus -contains $isProviders[$isIx]) -and
                                (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags $isDowngradeTags -Sku $isProviders[$isIx])) {
                                $isIdHere = 'AAD_PREMIUM'
                            }
                            $isSurvivingIds += $isIdHere
                        }
                        $isLabel = if ($isSurvivingIds -contains 'AAD_PREMIUM_P2') { 'Entra ID P1 and P2' } else { $isCap.Label }
                        $isNames = @($isSurviving | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join ', '
                        $isIndependent += "$isLabel (supplied by: $isNames)"
                    }
                }
                # cubic r1 F15 + r2: the closing must match what was actually checked. EMS E5
                # names workloads beyond the two capabilities verified here, so its remainder is
                # genuinely "not individually checked" -- but EMS E3 names EXACTLY the two
                # checked capabilities, so with both verified nothing named remains unchecked,
                # and with one verified the other is a known (checked) loss, not an unknown.
                $isSurvivesNote = if ($isIndependent.Count -gt 0) {
                    # A claimed-out capability was DETECTED and IS held, so neither closing
                    # below can speak for it: E3's says no replacement was detected, E5's files it
                    # among workloads never individually checked. Both are false in that state
                    # (Grok r1 HIGH). $isClaimedOutNote carries the real explanation, so the
                    # closing stands down rather than asserting something the report contradicts.
                    # cubic r1 P2: the first draft suppressed the closing outright whenever a
                    # capability was claimed out. That is right for EMS E3 -- it bundles EXACTLY
                    # the two capabilities checked here, so with one surviving and one disclosed
                    # nothing named remains unexplained, and its "no replacement detected" wording
                    # would be false about a supplier that WAS detected. It is wrong for EMS E5,
                    # which bundles Defender for Identity and Defender for Cloud Apps BEYOND the
                    # two checked: those really are unverified and dropping that caveat trades a
                    # false claim for a missing one. E5 therefore keeps a closing in every state,
                    # but in the claimed-out state it says "beyond the two checked here" so the
                    # claimed-out capability -- which WAS checked -- is not filed among them.
                    $isClosing = if ($matchedEmsSuite[0] -eq 'EMSPREMIUM') {
                        if ($isClaimedOut.Count -gt 0) {
                            "; the other bundled workloads named above -- beyond the two checked here -- were not individually checked for independent coverage and may still be affected"
                        } else {
                            "; the remaining bundled workloads named above were not individually checked for independent coverage and may still be affected"
                        }
                    } elseif ($isClaimedOut.Count -gt 0) {
                        ''
                    } elseif ($isIndependent.Count -ge 2) {
                        " -- that accounts for both workloads named above"
                    } else {
                        "; the other workload named above has no independently-held replacement detected and would still be affected"
                    }
                    " Note: not all of that coverage would be lost -- $($isIndependent -join ' and ') would survive removal of the suite, as other held licenses supply $(if ($isIndependent.Count -eq 1) { 'that workload' } else { 'those workloads' }) independently$isClosing."
                } else { "" }
                # The state the closings above cannot express: a supplier exists and is held, but
                # another finding proposes removing it, so it cannot be offered as what survives.
                # Says so plainly rather than borrowing a "nothing was found" clause.
                # cubic r2 P2: $isClosing above lives INSIDE the $isSurvivesNote guard
                # ($isIndependent.Count -gt 0), so when EVERY checked supplier is claimed out
                # that note does not render and the E5 caveat went with it -- the same omission
                # cubic caught one round earlier, one level deeper. The caveat is about workloads
                # BEYOND the two checked here, so its truth does not depend on whether either of
                # those two survived; it is carried here, where it renders in exactly the state
                # the survivor note cannot reach.
                $isE5NoSurvivorCaveat = if ($matchedEmsSuite[0] -eq 'EMSPREMIUM' -and $isIndependent.Count -eq 0 -and $isClaimedOut.Count -gt 0) {
                    " The other bundled workloads named above -- beyond the two checked here -- were not individually checked for independent coverage and may still be affected."
                } else { "" }
                $isClaimedOutNote = if ($isClaimedOut.Count -gt 0) {
                    " Note: $($isClaimedOut -join ' and ') is also supplied by another license on this account, but that license is itself flagged as redundant elsewhere in this report -- acting on both findings would leave $(if ($isClaimedOut.Count -eq 1) { 'that workload' } else { 'those workloads' }) uncovered, so treat them as one decision rather than two."
                } else { "" }
                # cubic r1 F14: the lead clause is conditional on whether any coverage survives.
                $isStripClause = if ($isIndependent.Count -gt 0) {
                    'would strip the parts of that coverage not supplied by other held licenses'
                } elseif ($isClaimedOut.Count -gt 0) {
                    # A supplier IS held here -- the old else asserted the coverage is simply lost,
                    # which contradicts the disclosure sentence two clauses later.
                    'would strip that identity and information-protection coverage from this suite'
                } else { 'would strip that identity and information-protection coverage too' }
                # The reclaim offer waits for the app-protection review, like the standalone arm below: $mamNote225 says
                # app protection was not assessed (or could not be checked, or that policies exist), so the bundled-workload
                # review alone cannot clear the suite (cubic, PR #395). Only a tenant measured to have NO app protection or app
                # configuration policy drops the clause ($mamReview225 is then empty): there is nothing left to review.
                $rec.Text = "User holds $emsName but has 0 enrolled devices. $mamNote225 $emsName is a suite -- Intune is only one of its workloads; it also bundles $bundleNote. Reclaiming the unused device-management value by removing the suite $isStripClause, so review whether those workloads are relied on first. If none of them are needed either, the suite may be a candidate for reclaim$mamReview225.$isSurvivesNote$isClaimedOutNote$isE5NoSurvivorCaveat"
            } else {
                $rec.Text = "User holds a standalone Intune license but has 0 enrolled devices. $mamNote225 Removing the standalone license or enrolling devices may be worth considering$mamReview225."
            }
            $rec.Savings = 0; $rec.Confidence = 'Medium'; $rec.Tier = 2
            # EMS/EMS E5 removal is genuinely conditional on the identity/security workloads also
            # being unused -- demote to Review. Set AFTER the Medium assignment above so it is
            # not overwritten.
            if ($matchedEmsSuite.Count -gt 0) { $rec.Confidence = 'Review' }
            $results.Add($rec)
        } elseif ($appReportsLoaded -and $managedDevicesLoaded -and $userManagedDevices -gt 0 -and -not $hasDeviceLicenseOnly -and -not $ctx.UsesDesktop -and -not $ctx.UsesMobile -and -not $ctx.TeamsUsesDesktop -and -not $ctx.TeamsUsesMobile -and ($ctx.UsesWeb -or $ctx.TeamsUsesWeb)) {
            # Tier 2: devices ARE enrolled (verified via ManagedDevicesLoaded), but user never
            # touches desktop/mobile apps -- Intune's device/app management capability is unutilized.
            # Requires managedDevicesLoaded=true so we never assert "unutilized" on unverifiable data
            # (device data failed to load), and requires userManagedDevices>0 so a healthy multi-device
            # user is never told Intune is "unutilized" -- that case is already covered by the
            # zero-enrolled-devices branch above.
            # RC7 ordinal 76: this branch's OWN gate just verified userManagedDevices > 0 --
            # an enrolled Intune device receives compliance policies, configuration profiles,
            # and encryption enforcement regardless of whether the user launches desktop/
            # mobile M365 apps, so "Intune device/app management is unutilized" directly
            # contradicts the enrolled device the branch required to fire. Reworded to what
            # the data actually shows (device management continues; M365 APP usage is
            # web-only), and the Entra-P1-alone alternative now notes the enrolled device(s)
            # would need to be unenrolled first and that compliant-device CA grants require
            # Intune.
            $deviceWord = if ($userManagedDevices -eq 1) { "device is" } else { "devices are" }
            $rec = [Recommendation]::new()
            $rec.Text = "User holds a standalone Intune/EMS license, and $userManagedDevices enrolled $deviceWord actively managed (compliance policies, configuration profiles, and encryption enforcement apply regardless of app usage), but telemetry shows 100% web-only M365 app access (no desktop apps, no mobile apps, no Teams desktop/mobile) -- review whether continued device enrollment is still required for this user's working pattern. If Entra ID P1 alone (via Conditional Access) would suffice instead, note that the enrolled device(s) would first need to be unenrolled, and any compliant-device CA grant would no longer be available without Intune."
            $rec.Savings = 0; $rec.Confidence = 'Medium'; $rec.Tier = 2
            $results.Add($rec)
        }

        if ($results.Count -eq 0) { return $null }
        foreach ($rec in $results) { $rec.Priority = $cardPriority }
        return $results.ToArray()
    }
}
