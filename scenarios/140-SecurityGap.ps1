# 140-SecurityGap.ps1 - Security & Compliance coverage gaps and upsells
# Source: M365-LOA.ps1 lines 5505-5635
@{
    Tag = 'SECURITY_GAP'; Category = 'Security Gap'; Tier = 3; Confidence = 'Review'; Priority = 140
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if (-not $ctx.Capabilities) { return $null }
        if (-not $tenant -or -not $tenant.SkuData) { return $null }
        # Kiosk-shape accounts (covered by 028-DeviceAccount) are not productivity
        # users; Defender-stack gap analysis does not apply.
        if ($priorResults.ContainsKey('DEVICE_ACCOUNT')) { return $null }

        $results = [System.Collections.Generic.List[Recommendation]]::new()
        $userCaps = $ctx.Capabilities
        $businessNoSecurity = $tenant.SkuData.BusinessNoSecurity
        $businessPremiumSkus = $tenant.SkuData.BusinessPremiumSkus

        $onBusinessNoSec = @($ctx.SkuList | Where-Object { $_ -in $businessNoSecurity }).Count -gt 0
        $onBusinessPrem  = @($ctx.SkuList | Where-Object { $_ -in $businessPremiumSkus }).Count -gt 0

        $hasFullDefenderStack = ($userCaps.MdoP2 -and $userCaps.MdeP2OrBusiness -and $userCaps.Mdi -and $userCaps.MdcApps)
        $hasAnyDefenderCap = ($userCaps.MdoP1 -or $userCaps.MdoP2 -or $userCaps.MdeP1 -or $userCaps.MdeP2OrBusiness)
        $hasFlwDefender = @($ctx.SkuList | Where-Object { $_ -in $tenant.SkuData.FlwDefenderSkus }).Count -gt 0

        # 2026-07-16: fork labeling / broken-premise guard. A security-investment ask on an
        # account already flagged for removal contradicts that removal's own premise -- this
        # is not a savings-vs-compliance route CHOICE (there is no user left to protect if the
        # reclaim goes through), so this prepends a retention condition rather than presenting
        # the upgrade as an unconditional recommendation. The set covers every license-removal
        # or license-conversion route: the dormancy family (DORMANT, DORMANT_ADMIN,
        # AUTOMATION_ACCOUNT, NO_ACTIVITY, BACKGROUND_SYNC, NEVER_SIGNED_IN), the shared-mailbox
        # conversion route (SHARED_MBX_CANDIDATE -- convert to a free shared mailbox), and the
        # mail-contact conversion route (FORWARDING_MAILBOX -- convert to a free Mail Contact).
        # ONBOARDING_WATCH is deliberately excluded -- it flags a newly provisioned account in
        # its onboarding grace period with explicitly NO reclaim assessment, so the security
        # options apply fully, not conditionally. STALE_SIGNIN is deliberately excluded -- it is
        # a hygiene review, not a license-removal route. All eight keys land in priorResults
        # before Priority 140 evaluates (DORMANT family=Priority 40, NEVER_SIGNED_IN=Priority 30,
        # NO_ACTIVITY/BACKGROUND_SYNC=Priority 50, SHARED_MBX_CANDIDATE=Priority 30/40 sub-tag,
        # FORWARDING_MAILBOX=Priority 135).
        $dormancyGapNote = if ($priorResults.ContainsKey('DORMANT') -or $priorResults.ContainsKey('DORMANT_ADMIN') -or
            $priorResults.ContainsKey('AUTOMATION_ACCOUNT') -or $priorResults.ContainsKey('NO_ACTIVITY') -or
            $priorResults.ContainsKey('BACKGROUND_SYNC') -or $priorResults.ContainsKey('NEVER_SIGNED_IN') -or
            $priorResults.ContainsKey('SHARED_MBX_CANDIDATE') -or $priorResults.ContainsKey('FORWARDING_MAILBOX')) {
            "A separate assessment already proposes removing or converting this account's license -- the options below apply only if the account is retained with its own license. "
        } else { "" }

        # SECURITY_GAP ("no protection at all") is only meaningful when the user's stack
        # doesn't already deliver full Defender coverage -- gated on $hasFullDefenderStack.
        # DEFENDER_REVIEW (below) is evaluated independently of this gate -- see its comment
        # block for why a full-stack user is exactly the case that should NOT be excluded.
        if (-not $hasFullDefenderStack) {
            # No protection at all
            if ($onBusinessNoSec -and -not $hasAnyDefenderCap -and -not $onBusinessPrem -and -not $hasFlwDefender) {
                $bizSku = ($ctx.SkuList | Where-Object { $_ -in $businessNoSecurity } | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join "; "
                # Defender Suite for Business is an add-on to Microsoft 365 Business Premium ONLY.
                # Recommending it for Business Basic/Standard users is misleading -- those users
                # must first upgrade to Business Premium. List standalone Defender for Business
                # as the directly-attachable option, and surface the upgrade path explicitly.
                $rec = [Recommendation]::new()
                $rec.Tag = 'SECURITY_GAP'
                # RC7 ordinal 50: option (2) previously named only Defender for Business, which
                # is endpoint-only (Microsoft Learn mdb-overview/mdb-faq) -- a customer choosing
                # it alone would still have the email half of the stated gap (no endpoint OR
                # email threat protection) wide open. Now names the email-side standalone
                # remedy (MDO P1) alongside it so both halves of the gap have a path.
                $rec.Text = "$dormancyGapNote$bizSku includes no endpoint or email threat protection. Options: (1) upgrade to Microsoft 365 Business Premium (adds Defender for Business, MDO P1, Intune, Entra ID P1), or (2) add standalone Defender for Business for the endpoint side plus standalone MDO P1 for the email side (Defender for Business alone covers endpoint only, not email). Note: the Microsoft Defender Suite for Business Premium add-on (Entra P2, Defender for Identity, Endpoint P2, MDO P2, Cloud Apps) requires Business Premium as the base license, so option (1) is the prerequisite for that upgrade path."
                $rec.ComplianceCost = 0; $rec.Confidence = 'Review'; $rec.Tier = 3
                $results.Add($rec)
            }
        }

        # DEFENDER_REVIEW: arbitrage analysis on stacked standalone Defender add-ons.
        #
        # An LOA is about right-sizing and reclaim, not security upsell. The previous
        # logic fired DEFENDER_REVIEW for any user with partial Defender coverage
        # (~658 firings in the Protection Unit tenant) and recommended adding the
        # missing capabilities -- pure upsell framing with no number to act on.
        #
        # New logic: only fire when the user holds >=2 atomic Defender add-ons stacked
        # on a base where Defender Suite consolidation is realistic (M365 E3 / SPB).
        # Compute the actual arbitrage between the stack cost and the equivalent
        # Defender Suite cost, and surface the delta as a real LOA finding.
        #
        # Deliberately evaluated OUTSIDE the $hasFullDefenderStack gate above: a user
        # whose stacked standalone add-ons already deliver full-stack coverage (e.g. E3 +
        # MDATP_XPLAT + THREAT_INTELLIGENCE + ATA + ADALLOM_STANDALONE, all four add-ons
        # present) is exactly the biggest consolidation win in this scenario -- paying for
        # 4 separate add-ons instead of one suite. The prior nesting inside
        # `if (-not $hasFullDefenderStack)` excluded that user from ever being considered,
        # suppressing the single largest arbitrage case this scenario exists to find.
        # $hasFullDefenderStack remains the correct gate for SECURITY_GAP only (the "you're
        # missing coverage" finding legitimately should not fire when coverage is complete).
        #
        # Users on Business Basic / Standard / EXO Plan 1 with stacked add-ons: no
        # consolidation path without a base upgrade, so don't fire here -- that's
        # out of LOA scope. Users on SPB/E3 with 0-1 add-ons: nothing to arbitrage,
        # don't fire (drops the previous upsell-noise firings).
        # SKU partnumbers per Microsoft Learn licensing-service-plan-reference.
        # MDE_LITE is a service-plan name (not a user-purchasable SKU), so it never
        # appears in $ctx.SkuList -- the actual P1 SKU is DEFENDER_ENDPOINT_P1.
        $atomicDefenderAddOns = @(
            'MDATP_XPLAT', 'WIN_DEF_ATP', 'DEFENDER_ENDPOINT_P1', 'DEFENDER_ENDPOINT_P2',
            'ATP_ENTERPRISE', 'THREAT_INTELLIGENCE',
            'ATA',
            'ADALLOM_STANDALONE', 'ADALLOM_O365',
            'AAD_PREMIUM_P2'
        )
        # Single-claimant vs 070-DuplicateDetection (Priority 70, runs first): the
        # E3-family suiteIncludes carry ATP_ENTERPRISE since the July 2026 packaging
        # flip, so 070 routinely flags the standalone MDO P1 next to E3 at full cost
        # (with its own rollout-timing caveat). Counting a 070-claimed add-on into this
        # arbitrage stack booked the same euros twice AND framed a remove-as-redundant
        # SKU as consolidation material. Exclude per SKU -- mirrors 230-DefenderOverlap's
        # identical defer on the same SKU (external-review money batch, 2026-07-12).
        $userAddOns = @($ctx.SkuList | Where-Object {
            $_ -in $atomicDefenderAddOns -and
            -not (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE', 'DUPLICATE_REVIEW') -Sku $_)
        })
        # Already-owns guard: a user who already holds a consolidation-target suite
        # must not be told to buy one, and 230-DefenderOverlap (Priority 230) claims
        # the leftover standalone add-ons its capability map covers as redundant with
        # that suite -- firing the arbitrage here on top would double-claim the same
        # add-on euros (same bug class as PR #5's 085/140 fix). KEEP-IN-SYNC with the
        # consolidation targets this scenario recommends plus their EMS-E5 variant.
        # DEFENDER_SUITE_FLW's component list is identical to SPE_F5_SEC's (M365SkuData.json)
        # so it is listed alongside it. M365_SECURITY_COMPLIANCE_FOR_FLW is deliberately
        # NOT listed here -- it is only a partial cover (MDO+MDE, no Entra P2/MDI/MDCA).
        $coveringSuites = @('IDENTITY_THREAT_PROTECTION', 'IDENTITY_THREAT_PROTECTION_FOR_EMS_E5',
                            'M365_DEFENDER_SUITE_BUSINESS', 'SPE_F5_SEC', 'SPE_F5_SECCOMP', 'DEFENDER_SUITE_FLW')
        $ownsCoveringSuite = @($ctx.SkuList | Where-Object { $_ -in $coveringSuites }).Count -gt 0
        # Single-claimant: when 085-SuiteInversion (Priority 85) already fired a
        # savings-bearing SUITE_INVERSION on this user, the full-E5 upgrade claim
        # subsumes the same stacked add-on euros this arbitrage would claim --
        # firing both double-counts overlapping savings. E5_CONSOLIDATION (085's
        # savings=0 variant) is deliberately NOT deferred to: it is a no-savings
        # consolidation note, and the mini-suite arbitrage remains the actionable
        # savings option alongside it (both-options directive).
        if ($userAddOns.Count -ge 2 -and -not $ownsCoveringSuite -and -not $priorResults.ContainsKey('SUITE_INVERSION')) {
            # Microsoft 365 E3 family only. The E3 "Microsoft Defender Suite" add-on
            # (IDENTITY_THREAT_PROTECTION) requires Microsoft 365 E3 as its base --
            # confirmed via Microsoft Learn (Defender XDR prerequisites; "Microsoft
            # Defender Experts for XDR" eligibility table; Microsoft 365 for enterprise
            # overview), which consistently describe the add-on as "Microsoft 365 E3 +
            # Microsoft Defender Suite" and never mention Office 365 E3 as a qualifying
            # base. ENTERPRISEPACK (Office 365 E3 -- productivity + compliance only, no
            # Windows/EMS/Defender components) is deliberately excluded from this match:
            # it is NOT a valid Defender Suite base, even though it is a legitimate
            # sibling arbitrage SKU elsewhere in this codebase. Prefix pattern also
            # covers the EEA/no-Teams Microsoft 365 E3 variants (Microsoft_365_E3_(no_Teams),
            # Microsoft_365_E3_EEA_(no_Teams)_Unattended_License -- see M365SkuData.json
            # planCapabilityAliases) alongside the modern MICROSOFT365_E3 partnumber.
            $isE3 = @($ctx.SkuList | Where-Object { $_ -match '^(SPE_E3|MICROSOFT365_E3|Microsoft_365_E3)' }).Count -gt 0
            $isSPB = ($ctx.SkuList -contains 'SPB')
            # F-series leg (PR2): the F5 Security Add-on attaches to Microsoft 365 F1
            # and F3 bases -- verified 2026-07-04 against Microsoft's licensing news
            # ("new F5 Security and Compliance offer") and the Teams add-on licensing
            # doc. Repo partnumbers: M365_F1/M365_F1_COMM (M365 F1) and SPE_F1 (the
            # String ID for Microsoft 365 F3). DESKLESSPACK (Office 365 F3) is
            # deliberately excluded -- the eligibility statement names Microsoft 365
            # F1/F3 only. SPE_F5_SECCOMP (adds the Purview side) is a follow-up for
            # users also stacking compliance standalones, not built here.
            $isFSeries = @($ctx.SkuList | Where-Object { $_ -in @('SPE_F1', 'M365_F1', 'M365_F1_COMM') }).Count -gt 0
            $suiteSku = $null
            $suiteName = $null
            if ($isE3) {
                $suiteSku  = 'IDENTITY_THREAT_PROTECTION'
                $suiteName = 'Microsoft Defender Suite (E3 base)'
            } elseif ($isSPB) {
                $suiteSku  = 'M365_DEFENDER_SUITE_BUSINESS'
                $suiteName = 'Defender Suite for Business Premium'
            } elseif ($isFSeries) {
                $suiteSku  = 'SPE_F5_SEC'
                $suiteName = "$(Resolve-SkuFriendlyName 'SPE_F5_SEC') (F1/F3 base)"
            }
            if ($suiteSku) {
                # Suite-vs-stack capability map (internal tracking -- not user-visible text).
                # Friendly product names for $stackNames are resolved via Resolve-SkuFriendlyName
                # (reads M365SkuData.json -- single source of truth, no hardcoded names to drift).
                # MDATP_XPLAT and WIN_DEF_ATP both deliver the WINDEFATP service plan
                # (full MDE feature set), so both cover the Suite's MDE-P2 capability.
                # DEFENDER_ENDPOINT_P1 only delivers MDE_LITE (P1 features) -- does NOT
                # cover MDE-P2, so leaving it out of the cover-map is intentional.
                # ADALLOM_O365 (Office 365 Cloud App Security) is only a SUBSET of full
                # Microsoft Defender for Cloud Apps -- confirmed via Microsoft Learn
                # (power-bi/guidance/powerbi-implementation-planning-defender-for-cloud-apps
                # #licensing-requirements). Mapping it as full MDCA coverage would hide a
                # genuine capability upgrade from the gain-analysis, so it is intentionally
                # left OUT of $atomicCovers (partial/subset coverage, not full) -- it still
                # counts toward $stackAnnual (the user is still paying for it) but never
                # suppresses the "Defender for Cloud Apps" entry in $gainCaps.
                $suiteCapsOrder = @('Defender for Office 365 P2','Defender for Identity','Defender for Cloud Apps','Defender for Endpoint P2','Entra ID P2')
                $atomicCovers = @{
                    'THREAT_INTELLIGENCE' = 'Defender for Office 365 P2'
                    'MDATP_XPLAT'         = 'Defender for Endpoint P2'
                    'WIN_DEF_ATP'         = 'Defender for Endpoint P2'
                    # DEFENDER_ENDPOINT_P2: carried by this repo's own alias table
                    # (M365SkuData.json skuCoverageAliases -> WIN_DEF_ATP) and E5AddOns
                    # list; a matching String ID row was NOT locatable in the Learn
                    # licensing-service-plan-reference on 2026-07-04 -- kept for
                    # internal consistency (inert if the partnumber never occurs).
                    'DEFENDER_ENDPOINT_P2' = 'Defender for Endpoint P2'
                    'ATA'                 = 'Defender for Identity'
                    'ADALLOM_STANDALONE'  = 'Defender for Cloud Apps'
                    # ADALLOM_O365 (O365 Cloud App Security) intentionally NOT mapped here --
                    # it is only a partial/subset of full Defender for Cloud Apps, so it must
                    # not suppress the MDCA capability gain (see comment above).
                    'AAD_PREMIUM_P2'      = 'Entra ID P2'
                }
                [decimal]$stackAnnual = 0
                $stackNames = @()
                $alreadyCovered = [System.Collections.Generic.HashSet[string]]::new()
                foreach ($a in $userAddOns) {
                    $price = [decimal](Get-SkuMonthlyPrice $a)
                    if ($price -gt 0) {
                        $stackAnnual += [math]::Round($price * 12, 2)
                        $stackNames  += Resolve-SkuFriendlyName $a
                    }
                    if ($atomicCovers.ContainsKey($a)) { [void]$alreadyCovered.Add($atomicCovers[$a]) }
                }
                $gainCaps = @($suiteCapsOrder | Where-Object { -not $alreadyCovered.Contains($_) })
                $gainCapsText = if ($gainCaps.Count -gt 0) { $gainCaps -join ', ' } else { 'no additional capabilities beyond what the current stack already provides' }
                [decimal]$suitePrice  = [decimal](Get-SkuMonthlyPrice $suiteSku)
                [decimal]$suiteAnnual = [math]::Round($suitePrice * 12, 2)
                # Only fire on positive arbitrage -- consolidating saves real money.
                # Negative-arbitrage (suite costs more than the stack) is upsell framing
                # with no LOA action attached, so it's intentionally suppressed -- see
                # the comment block above on the original 658-firing noise problem this
                # scenario was rewritten to eliminate.
                if ($stackAnnual -gt 0 -and $suiteAnnual -gt 0 -and $stackNames.Count -ge 2) {
                    $delta = [math]::Round($stackAnnual - $suiteAnnual, 2)
                    if ($delta -gt 0) {
                        $E = [char]0x20AC
                        $gainPhrase = if ($gainCaps.Count -gt 0) { "and adds $gainCapsText" } else { 'with no new capabilities lost' }
                        $rec = [Recommendation]::new()
                        $rec.Tag      = 'DEFENDER_REVIEW'
                        $rec.Category = 'Defender Coverage Review'
                        $rec.Tier     = 2
                        $rec.ComplianceCost = 0
                        $rec.Text       = "Defender add-on stack: $($stackNames -join ' + ') = $E$($stackAnnual.ToString('N2'))/yr. $suiteName ($E$($suiteAnnual.ToString('N2'))/yr) covers the same capabilities $gainPhrase. Consolidating saves $E$($delta.ToString('N2'))/yr."
                        $rec.Savings    = $delta
                        $rec.Confidence = 'High'
                        $results.Add($rec)
                    }
                }
            }
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
