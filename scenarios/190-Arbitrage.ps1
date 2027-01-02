# 190-Arbitrage.ps1 - License arbitrage opportunities
# Source: M365-LOA.ps1 lines 5735-5982
# E1->Basic, O365 E3->E1, M365 E3->BP, Apps Ent->Biz, plus bundle opportunities
# All cross-family paths gated by TenantFamily != Enterprise and 250-seat safety buffer
@{
    Tag = 'ARBITRAGE'; Category = 'License Arbitrage'; Tier = 2; Confidence = 'Medium'; Priority = 190
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        # Audit finding 07: the three arms that keep a high-privilege admin on the Enterprise suite also stand down where an unread high-privilege role
        # could apply to the account (Helpers' Test-LoaAdminStatusUnresolved).
        $adminOpen190 = Test-LoaAdminStatusUnresolved -Ctx $ctx -HighPrivilegeOnly
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        # Shared mailboxes and room/equipment mailboxes shouldn't carry user licenses
        # at all -- the right finding is shared-mailbox/room cleanup (scenarios 020/160),
        # not arbitrage right-sizing on an identity that should be unlicensed. Mirrors
        # 195-FrankensteinSuite's guard.
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null }
        # Suppress if already flagged for removal by Tier 1
        #
        # SHARED_MBX_CANDIDATE joins the chain via Test-SharedMbxConversionClaimed
        # (2026-09-03 same-seat sweep, 3 + 3 measured seats across the E1->Business Basic
        # and Apps arbitrage legs): 040/030 emit it INSTEAD OF the DORMANT /
        # NEVER_SIGNED_IN parents named here, so a mailbox already booked for conversion to
        # an unlicensed shared mailbox also received a cross-family downgrade of the licence
        # it is about to lose. The helper's SAVINGS-AWARE default applies: a hedged candidate
        # books nothing and leaves these downgrades live, one held over recent Copilot use does not -- see its docstring.
        if ($priorResults.ContainsKey('DISABLED_ACCOUNT') -or $priorResults.ContainsKey('DORMANT') -or
            $priorResults.ContainsKey('DORMANT_ADMIN') -or $priorResults.ContainsKey('AUTOMATION_ACCOUNT') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            (Test-SharedMbxConversionClaimed $priorResults) -or
            $priorResults.ContainsKey('NEVER_SIGNED_IN') -or $priorResults.ContainsKey('ONBOARDING_WATCH')) { return $null }

        # GUEST_REVIEW (2026-09-03 same-seat sweep, 2 + 1 measured seats): 125-GuestReview
        # books the guest's residual whole stack, but at Priority 125 it runs BEFORE this
        # scenario -- so its Get-PriorClaimedSkus netting cannot see these legs' claims and it
        # emits no tag this chain was keying on. An arbitrage downgrade of a licence 125
        # says the guest should not hold at all is void advice, and both cards being Tier 2
        # means OutputWriter sums them.
        #
        # SAVINGS-AWARE (class-(a) rule): 125's unpriced-dependency arm books Savings 0 at
        # Review because it could not quantify the alternative stack, and there this
        # scenario's own finding stands. 080-FrontlinePipeline is deliberately NOT given
        # this term -- it runs BEFORE 125 and PR #165 designed 125 to net it.
        if ($priorResults.ContainsKey('GUEST_REVIEW') -and
            (@($priorResults['GUEST_REVIEW'] | Where-Object { $_.Savings -gt 0 }).Count -gt 0)) { return $null }
        # LEGACY_SERVICE (2026-10-02, the opposite-Exchange-routes follow-up; 90 APPS_ARBITRAGE and
        # 72 E1_TO_BASIC measured seats): 130 books this whole stack against one Exchange plan, so
        # an arbitrage of any licence inside it books euros that replacement already counts, on
        # every leg alike. Savings-aware.
        if (Test-LegacyServiceReplacementBooked $priorResults) { return $null }
        # FORWARDING_MAILBOX (2026-10-05, the downgrades beside the forward-only reclaim): 135's Mail
        # Contact conversion frees this whole stack, so an arbitrage of any licence inside it books
        # euros the conversion already counts, on every leg alike. Savings-aware.
        if (Test-ForwardingReclaimBooked $priorResults) { return $null }
        $results = [System.Collections.Generic.List[Recommendation]]::new()

        $tenantFamily = if ($tenant.ContainsKey('TenantFamily')) { $tenant.TenantFamily } else { 'Enterprise' }
        # D4 (PR-5 Task C2): MDATP_XPLAT added beside WIN_DEF_ATP/DEFENDER_ENDPOINT_P2 in this
        # fallback copy, kept in lockstep with Helpers.psm1's canonical $e5AddOns list (see its
        # comment for the Learn verification) so a fixture omitting the SkuData key still
        # excludes an MDATP_XPLAT co-holder from the E1->Business Basic / E3 downgrade paths.
        $e5AddOns = if ($tenant.SkuData -and $tenant.SkuData.ContainsKey('E5AddOns')) { $tenant.SkuData.E5AddOns } else {
            @("THREAT_INTELLIGENCE","MCOEV","MCOMEETADV","AAD_PREMIUM_P2","INFORMATION_PROTECTION_COMPLIANCE",
              "POWER_BI_PRO","WIN_DEF_ATP","DEFENDER_ENDPOINT_P2","MDATP_XPLAT","ATA","ADALLOM_STANDALONE",
              "IDENTITY_THREAT_PROTECTION","IDENTITY_THREAT_PROTECTION_FOR_EMS_E5")
        }

        # Tenant capacity flags (from orchestrator via TenantContext)
        $e1ToBasicEligible = if ($tenant.ContainsKey('E1ToBasicEligible')) { $tenant.E1ToBasicEligible } else { $false }
        $e3ToBpEligible = if ($tenant.ContainsKey('E3ToBpEligible')) { $tenant.E3ToBpEligible } else { $false }
        $appsEntToBizEligible = if ($tenant.ContainsKey('AppsEntToBizEligible')) { $tenant.AppsEntToBizEligible } else { $false }
        $businessFamilyInfo = if ($tenant.ContainsKey('BusinessFamilySeatInfo')) { $tenant.BusinessFamilySeatInfo } else { "" }
        # An ABSENT seat figure must omit the claim, not print an empty one: the clause used to
        # render "the tenant has  Business-family seats assigned" / "on assigned seats ()" on any
        # TenantContext without the key -- a number-less assertion with nothing behind it.
        $bizSeatClause190 = if ([string]::IsNullOrWhiteSpace([string]$businessFamilyInfo)) { '' }
                            else { " ($businessFamilyInfo assigned; the 300-seat limit counts provisioned seats)" }

        # THE MOVE MUST BE PURCHASABLE, not merely affordable. The eligibility gates above read
        # ASSIGNED seats (CombinedArbitrageSeats, a deliberately-retained basis), but Microsoft's
        # 300 cap is on PROVISIONED seats -- so a tenant with 200 assigned and 300 provisioned
        # passes every gate here while commerce would refuse the very seat this card recommends
        # buying.
        #
        # UNMEASURED BLOCKS TOO, and the parse is what decides that. ContainsKey is TRUE for a
        # key explicitly set to $null or '', and [int] casts BOTH to 0 -- so an empty value
        # would read as ZERO SEATS PROVISIONED, the most permissive answer there is, on data
        # that was never measured. TryParse on a non-negative integer is the only form that
        # separates 'measured 0' from 'no answer'.
        #
        # A draft of this blocked only on a MEASURED figure and let 'unmeasured' through. That
        # is backwards for this repo: the standing rule is that unknown must never be the
        # value that lets a saving through, and 278's own missing-seat idiom (its 999 sentinel,
        # 278:27-33) already suppresses rather than books. Under-commit is the safe direction:
        # a withheld saving is recoverable on the next run, a purchase commerce refuses is not.
        $bizProvisioned190 = -1
        $bizProvMeasured190 = ($tenant.ContainsKey('BusinessFamilyProvisioned') -and
            [int]::TryParse([string]$tenant.BusinessFamilyProvisioned, [ref]$bizProvisioned190) -and
            $bizProvisioned190 -ge 0)
        $bizCapBlocks190   = ((-not $bizProvMeasured190) -or $bizProvisioned190 -ge 300)
        # The two blocking states are DIFFERENT FACTS and must not share a sentence: one says
        # the seats are gone, the other says nobody counted them. Printing the measured wording
        # on unmeasured data would assert a seat count this run never established.
        $bizCapNote190     = if (-not $bizProvMeasured190) {
            " NOTE: the number of Business-family seats already provisioned in this tenant could not be established on this run, so it cannot be confirmed that additional Business seats can be purchased -- the 300-seat limit applies to seats provisioned, not seats assigned. No saving is claimed here until that is checked."
        } elseif ($bizCapBlocks190) {
            " NOTE: the tenant already has $bizProvisioned190 Business-family seats provisioned, which is at or over the 300-seat limit, so additional Business seats cannot be purchased until that is resolved -- see the tenant-level cap check. No saving is claimed here while that stands."
        } else { '' }
        # A blocked card must not open by asserting SPARE capacity and close by saying no
        # seat can be bought -- the same card contradicting itself in two sentences. The
        # seat figure still renders (it is a fact either way); only the CLAIM ABOUT
        # HEADROOM stands down, since headroom is exactly what is in doubt.
        $bizCapacityPhrase190 = if ($bizCapBlocks190) { 'Tenant has Business-tier seats assigned' }
                                else { 'Tenant has spare Business-tier capacity' }

        # Single-claimant vs 070-DuplicateDetection (Priority 70, runs first): each
        # branch's subject SKU may already be claimed as suite-covered by a prior
        # DUPLICATE/DUPLICATE_REVIEW (Metadata.FlaggedSkus) -- e.g. OFFICESUBSCRIPTION
        # sits in the E3/E5 suiteIncludes, so a suite co-holder's standalone Apps SKU is
        # flagged by 070 at full cost; booking an arbitrage delta on the SAME SKU here
        # counted overlapping euros twice with contradictory advice (remove-as-duplicate
        # vs downgrade). SKU-precise defer, mirroring 256/205's use of the same helper
        # (external-review money batch, 2026-07-12).
        $dupTags = @('DUPLICATE', 'DUPLICATE_REVIEW')

        # 081-BusinessToFrontline (Priority 81, runs first) offers a stricter E1->F3/F1 frontline
        # downgrade for the web/mobile-only shape -- its F3/F1 target is the more precise fit for that
        # user, so defer this E1->Basic leg to avoid a double claim on the same seat. SAVINGS-AWARE: a
        # Savings=0 081 block (archive/hold/oversize/price-inversion Review card) must NOT suppress the
        # still-valid E1->Basic downgrade. Dictionary indexer throws on a missing key -> guard first.
        #
        # SKU-PRECISE (BF-071), the same shape as $teamsUnbundlingClaimedSkus below and
        # $bundleClaimedSkus190 further down. 081's source map covers Business Basic spellings that
        # this E1 leg does not, so on a seat holding BOTH an E1 and a Business Basic licence 081 can
        # book its saving against the BASIC seat -- different euros, which must not delete this E1
        # downgrade. Matching spelling-for-spelling is exactly safe here because this leg's predicate
        # is a strict SUBSET of 081's map keys and both scans take the first match over the same
        # $ctx.SkuList, so whenever 081 did claim an E1 seat it claimed the very spelling this leg
        # would pick. 081 stamps Metadata.FlaggedSkus on all four of its exits.
        $frontlineDowngradeClaimedSkus = if ($priorResults.ContainsKey('FRONTLINE_DOWNGRADE')) {
            @($priorResults['FRONTLINE_DOWNGRADE'] | Where-Object { $_.Savings -gt 0 } |
                ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus')) { $_.Metadata.FlaggedSkus } })
        } else { @() }

        # 090-TeamsUnbundling (Priority 90, runs first) may already have proposed a
        # no-Teams swap for the SAME seat -- both mutually exclusive Tier-2 downgrades
        # would otherwise be summed. Computed ONCE here (not per-branch): 090 evaluates
        # only the first matched SKU in ctx.SkuList and returns AT MOST ONE rec per user,
        # so "did 090 already claim this seat" is a single user-level question that every
        # branch below (E1->Basic, O365 E3->E1, E3->BP) can share. SAVINGS-AWARE, same
        # idiom as $frontlineDowngradeClaimedSkus above. SKU-PRECISE (code-review follow-up,
        # cubic PR #142): a user can hold TWO different Teams-bundled suites -- 090 emits
        # at most one rec, about its own first-matched SKU, which may not be the SKU any
        # given branch below targets. Collect 090's claimed SKU(s) via its own
        # Metadata.FlaggedSkus and require each branch to match its OWN target SKU
        # against this list, not just check the tag fired.
        $teamsUnbundlingClaimedSkus = if ($priorResults.ContainsKey('TEAMS_UNBUNDLING')) {
            @($priorResults['TEAMS_UNBUNDLING'] | Where-Object { $_.Savings -gt 0 } |
                ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus')) { $_.Metadata.FlaggedSkus } })
        } else { @() }

        # -- E1 -> Business Basic --
        # BF-071: the trigger was the bare literal "STANDARDPACK", so neither Teams-unbundled
        # Office 365 E1 spelling (Office_365_E1_(no_Teams), Office_365_w/o_Teams_Bundle_E1 -- both
        # 5.88) qualified at all. Held-OR-canonical membership through PlanCapabilityAliases, so the
        # test can only widen and a spelling absent from the alias map still matches its own literal.
        # $e1Sku keeps the HELD spelling, which everything downstream keys on.
        #
        # THE HELD SPELLING IS THE MONEY FIX, not a cosmetic one. The source price was hardcoded to
        # STANDARDPACK's 8.70: widening the trigger without threading $e1Sku into Get-SkuMonthlyPrice
        # would price a 5.88 licence at 8.70 and book EUR 27.96/yr for a user paying 5.88, where the
        # truth is EUR 11.76 -- a 2.4x overstatement on a card also naming the wrong product.
        $e1Skus = @('STANDARDPACK')
        $e1Candidates190 = @($ctx.SkuList | Where-Object {
            ($_ -in $e1Skus) -or ((Resolve-SkuCanonicalBase -Sku $_ -SkuData $tenant.SkuData) -in $e1Skus)
        })
        # cubic (PR #166): a dual with-Teams + no-Teams E1 holder previously got whichever
        # spelling Graph returned first -- a different target, product name, AND figure on
        # SkuList order alone. Ranked by the computed DELTA against each candidate's own
        # variant target with a stable partnumber tie-break (185/195's exact idiom --
        # ascending, so the SMALLEST delta wins: the single-claimant under-commit
        # direction); unpriced candidates keep the sorted-first fallback so the price
        # guard below still names them instead of a silent drop.
        #
        # cubic round 2: the single-claimant filters run per CANDIDATE, before ranking --
        # a prior claim on one E1 seat must hand the pick to the OTHER, unclaimed seat,
        # not suppress the whole branch (claims are per-seat; 185's branch-skip is the
        # same shape). The fallback also draws from unclaimed candidates only, so a
        # claimed seat can never be resurrected by the unpriced path. All-claimed ->
        # $e1Sku stays null and the branch is correctly silent.
        $e1Unclaimed190 = @($e1Candidates190 | Where-Object {
            -not (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags $dupTags -Sku $_) -and
            -not ($frontlineDowngradeClaimedSkus -contains $_) -and
            -not ($teamsUnbundlingClaimedSkus -contains $_)
        })
        $e1TargetOf = { param($s) if (Test-SkuIsNoTeams -Sku $s -SkuData $tenant.SkuData) { 'Microsoft_365_Business_Basic_EEA_(no_Teams)' } else { 'O365_BUSINESS_ESSENTIALS' } }
        # cubic round 3: rank FULLY-priced candidates only (source AND resolved target) --
        # an unpriced target makes the delta expression equal the whole source price, and
        # with adverse future prices that candidate could out-rank a fully-priced sibling
        # and turn its valid saving into a Review/0 card (the C1 priced-preferred idiom in
        # 180/250, applied here). The fallback draws from ALL unclaimed candidates only
        # when no fully-priced one exists, so the price guard below still names the
        # unpriced product instead of a silent drop.
        # cubic round 4: rank POSITIVE-delta candidates only -- an inverted pair (target
        # priced at or above its source) has the SMALLEST delta, so the ascending sort
        # would pick it and the downstream -gt 0 guard would silence the branch while a
        # profitable sibling existed. A sole inverted candidate still falls to the
        # fallback and stays silent (081's inversion convention); it just cannot shadow
        # a sibling's valid saving any more. Rounding matches the booking computation.
        $e1Sku = @($e1Unclaimed190 |
            Where-Object { (Get-SkuMonthlyPrice $_) -gt 0 -and (Get-SkuMonthlyPrice (& $e1TargetOf $_)) -gt 0 -and
                           ([math]::Round((Get-SkuMonthlyPrice $_) - (Get-SkuMonthlyPrice (& $e1TargetOf $_)), 2) -gt 0) } |
            Sort-Object @{ Expression = { [decimal](Get-SkuMonthlyPrice $_) - [decimal](Get-SkuMonthlyPrice (& $e1TargetOf $_)) } }, @{ Expression = { $_ } }) |
            Select-Object -First 1
        if (-not $e1Sku) { $e1Sku = @($e1Unclaimed190 | Sort-Object) | Select-Object -First 1 }
        $hasE1 = $null -ne $e1Sku
        if ($hasE1 -and $e1ToBasicEligible -and (-not $ctx.IsAdmin -or $ctx.IsLowPrivAdmin) -and -not $adminOpen190 -and $tenantFamily -ne 'Enterprise') {
            $enterpriseAddOns = @($ctx.SkuList | Where-Object { $_ -in $e5AddOns })
            if ($enterpriseAddOns.Count -eq 0) {
                # Variant-aware target (BF-071 / the RC4 rule): a Teams-unbundled E1 holder must be
                # pointed at Teams-unbundled Business Basic, never at the with-Teams
                # O365_BUSINESS_ESSENTIALS -- that would misstate the delta AND silently re-bundle
                # Teams for a customer who deliberately removed it. Spelling matches 145's own
                # no-Teams downgrade target.
                #
                # Test-SkuIsNoTeams, NOT the SuiteIncludes TEAMS1 read that 265 uses: neither
                # no-Teams E1 spelling has a SuiteIncludes entry at all, so that idiom is
                # structurally dead for exactly the population this fix targets.
                $e1NoTeams = Test-SkuIsNoTeams -Sku $e1Sku -SkuData $tenant.SkuData
                $bbSku = if ($e1NoTeams) { 'Microsoft_365_Business_Basic_EEA_(no_Teams)' } else { 'O365_BUSINESS_ESSENTIALS' }
                $e1Name = Resolve-SkuFriendlyName $e1Sku
                $bbName = Resolve-SkuFriendlyName $bbSku
                $e1Price = Get-SkuMonthlyPrice $e1Sku
                $bbPrice = Get-SkuMonthlyPrice $bbSku
                if ($e1Price -le 0 -or $bbPrice -le 0) {
                    # Price guard (repo convention 095/106/145/232): an unpriced side is UNKNOWN, not
                    # known-worthless, so the finding stays visible at Review/Savings=0 naming the
                    # product instead of booking a delta measured against a missing price -- an
                    # unpriced TARGET would otherwise book the entire source licence as a saving.
                    $unpricedName = if ($e1Price -le 0) { $e1Name } else { $bbName }
                    $rec = [Recommendation]::new()
                    $rec.Tag = 'E1_TO_BASIC'
                    # EX-07(a) (follow-up F5, 2026-08-29): every cross-family Business-tier
                    # arbitrage move assumes CSP/MCA purchasing; an EA Enterprise Commitment can
                    # bar the carve-out outright. Placed BEFORE the closing price-guard sentence
                    # (this branch has no chipping money sentence -- Savings is 0/unpriced -- so
                    # there is no badge position to protect; the closing sentence is kept last).
                    $rec.Text = "Holds $e1Name and the tenant has Business-family seats assigned$bizSeatClause190, so a move to $bbName may be worth reviewing -- it offers the same web and mobile capabilities. This cross-family move assumes a CSP or Microsoft Customer Agreement purchasing vehicle. Under an Enterprise Agreement with an Enterprise Commitment, Business-family seats for qualified users can breach the enrollment terms -- confirm the agreement type before proceeding. No saving is stated here because $unpricedName is not in the current price list; confirm the current rates before treating this as a cost reduction."
                    $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
                    $results.Add($rec)
                } else {
                    $e1Savings = [math]::Round($e1Price - $bbPrice, 2)
                    $e1AnnSave = [math]::Round($e1Savings * 12, 2)
                    if ($e1Savings -gt 0) {
                        $rec = [Recommendation]::new()
                        $rec.Tag = 'E1_TO_BASIC'
                        # EX-07(a): disclosure inserted BEFORE the trailing money sentence so
                        # "Potential savings: ..." stays last and keeps chipping its euro badge.
                        $rec.Text = "Has $e1Name ($([char]0x20AC)$($e1Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo) and the tenant has Business-family seats assigned$bizSeatClause190. $bbName ($([char]0x20AC)$($bbPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) offers identical web/mobile capabilities at a lower price. This cross-family move assumes a CSP or Microsoft Customer Agreement purchasing vehicle. Under an Enterprise Agreement with an Enterprise Commitment, Business-family seats for qualified users can breach the enrollment terms -- confirm the agreement type before proceeding. Potential savings: $([char]0x20AC)$($e1Savings.ToString('N2', [cultureinfo]::InvariantCulture))/mo ($([char]0x20AC)$($e1AnnSave.ToString('N2', [cultureinfo]::InvariantCulture))/yr)."
                        $rec.Savings = $e1AnnSave; $rec.Confidence = 'Medium'; $rec.Tier = 2
                        # BF-146 producer stamp (batch-B class (b)), inside the positive-delta
                        # guard so only a booked card carries it. $e1Sku is the HELD spelling
                        # the four-term pick at :116-140 landed on, which is what everything
                        # here is priced from -- and this branch's own claim filters are
                        # already per-candidate for the same reason: claims are PER SEAT, so a
                        # dual-E1 holder's second seat must stay assessable. The unpriced-side
                        # Review/0 card just above books nothing and stays unstamped.
                        $rec.Metadata.FlaggedSkus = [string[]]@($e1Sku)
                        $results.Add($rec)
                    }
                }
            }
        }

        # -- O365 E3 -> E1 (web/mobile only, mailbox < 50 GB) --
        $hasO365E3 = @($ctx.SkuList | Where-Object { $_ -eq "ENTERPRISEPACK" }).Count -gt 0 -and
                     -not (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags $dupTags -Sku 'ENTERPRISEPACK')
        # Defer to 080-FrontlinePipeline (Priority 80, runs first): a web/mobile-only
        # ENTERPRISEPACK user is also FRONTLINE/FRONTLINE_RESCUE territory (ENTERPRISEPACK
        # is in its PremiumSuites list) -- without this suppression the same user gets two
        # contradictory downgrade targets (F3/F1 from 080 AND E1 from here) with
        # double-claimed savings.
        #
        # BF-138 -- SAVINGS-AWARE and SKU-PRECISE, the shape $teamsUnbundlingClaimedSkus
        # above and $bundleClaimedSkus190 below already use. The old presence trio carried
        # two separate defects:
        #  - SKU-BLIND. 080 prices exactly ONE licence -- its first premium suite in
        #    SkuList order that 070 has not put forward -- and stamps that spelling. On an SPE_E5 + ENTERPRISEPACK
        #    co-hold it claims the E5, which says nothing about the Office 365 E3 seat this
        #    branch downgrades, and the tag-wide form deleted that finding outright.
        #  - FRONTLINE_BLOCKED was never a claim. All ten of 080's emissions book
        #    Savings = 0 and every one KEEPS the source suite, so it is a hedge; it drops
        #    out of the union for free through the `Savings -gt 0` filter rather than
        #    needing a term of its own (185:182-185 records the same reasoning), which is
        #    why it is no longer named. Naming it savings-aware would have been a guard
        #    that can never fire.
        # FRONTLINE_RESCUE stays in the union for shape-consistency with 090's and 250's
        # frontline guards, not for live cover: this branch requires no active archive and
        # 080 emits RESCUE only when one exists, so the two cannot co-occur today.
        $frontlineClaimedSkus190 = @()
        foreach ($frontKey190 in @('FRONTLINE', 'FRONTLINE_RESCUE')) {
            if ($priorResults.ContainsKey($frontKey190)) {
                $frontlineClaimedSkus190 += @($priorResults[$frontKey190] | Where-Object { $_.Savings -gt 0 } |
                    ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus')) { $_.Metadata.FlaggedSkus } })
            }
        }
        $frontlineClaimed = $frontlineClaimedSkus190 -contains 'ENTERPRISEPACK'
        # BF-104: 185-BundleConsolidation (Priority 185, runs first) proposes folding this
        # user's ENTERPRISEPACK + EMS + Windows E3 stack UP into a unified Microsoft 365 E3
        # bundle; this branch proposes moving the same seat DOWN to Office 365 E1. Opposite
        # directions on one licence, both Tier 2, summed by OutputWriter.
        #
        # SCOPED TO THIS BRANCH DELIBERATELY. The E1->Basic leg above starts from
        # STANDARDPACK and the E3->BP leg below from SPE_E3/MICROSOFT365_E3, and 185 skips
        # any holder of a unified M365 suite outright -- neither can co-occur with a BUNDLE
        # card, so a guard there would be unfalsifiable. The live window here is narrow but
        # real: $frontlineClaimed just above suppresses this branch whenever 080 BOOKED a
        # saving on THIS branch's ENTERPRISEPACK, so what reaches both scenarios is the shape
        # 080 itself rejects -- chiefly a Teams-desktop user (080:113 returns on
        # TeamsUsesDesktop, this branch tests only UsesDesktop) or a mailbox over 080's 2 GB
        # storage guard -- plus, since BF-138 narrowed that guard, a seat whose 080 card
        # priced a DIFFERENT co-held suite.
        #
        # SAVINGS-AWARE, the standing idiom (215:104-108 for this exact tag).
        #
        # SKU-PRECISE (cubic PR #165): 185 stamps Metadata.FlaggedSkus naming the three
        # licences its figure consumes, and a seat holding ENTERPRISEPACK can carry an
        # INDEPENDENT complete trio that 185 books instead -- its E5 branch (Office 365 E5 +
        # EMS E5 + Windows E5), or an E3 trio whose source is one of the no-Teams spellings
        # rather than this branch's ENTERPRISEPACK. A claim on another seat must not delete
        # this downgrade, so match 185's own stamp against this branch's fixed subject SKU --
        # the same shape as $teamsUnbundlingClaimedSkus already used on the gate line below.
        $bundleClaimedSkus190 = if ($priorResults.ContainsKey('BUNDLE')) {
            @($priorResults['BUNDLE'] | Where-Object { $_.Savings -gt 0 } |
                ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus')) { $_.Metadata.FlaggedSkus } })
        } else { @() }
        $bundleClaimed190 = $bundleClaimedSkus190 -contains 'ENTERPRISEPACK'
        # ONE CLAIM PER OFFICE 365 E3 (owner decision 2026-12-19, register item 4): 085-SuiteInversion (Priority 85,
        # runs first) can book folding this ENTERPRISEPACK and its add-ons into one E5 license. That consolidation and
        # this downgrade are two uses of the same license, and OutputWriter sums every Tier 2 card, so the booked
        # consolidation keeps the seat, as it does beside 255 -- also where this downgrade would save more.
        # SAVINGS-AWARE and SKU-PRECISE on ONE card: the Where-Object filters each card on its own figure before its
        # own stamp is read, so a card at EUR 0 that names this license and a booked card that names another one do
        # not add up to a claim. E5_CONSOLIDATION is not read: 085 books 0 and stamps nothing under that tag.
        $suiteInversionClaimedSkus190 = if ($priorResults.ContainsKey('SUITE_INVERSION')) {
            @($priorResults['SUITE_INVERSION'] | Where-Object { $_.Savings -gt 0 } |
                ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus')) { $_.Metadata.FlaggedSkus } })
        } else { @() }
        $suiteInversionClaimed190 = $suiteInversionClaimedSkus190 -contains 'ENTERPRISEPACK'
        # No active archive (E1 has limited archive vs E3/E5 Plan 2's auto-expanding
        # up to 1.5 TB) -- mirrors 255-E3ToE1Downgrade's guard. Priority 190 runs
        # before 255, and 255 defers to an already-fired E3_TO_E1, so this scenario
        # must enforce the same data-loss-risk guard itself. Two-field check (self-review,
        # RC2): HasArchiveMailbox (mailbox-usage report) and ArchiveStatus (EXO-sourced) are
        # independently populated -- checking only ArchiveStatus could miss a real archive
        # the non-EXO field already confirms (matches 050/130's own two-field check; this
        # scenario and its 255 twin were the two files that missed it).
        # RC3: E1 (STANDARDPACK) carries no EXCHANGEENTERPRISE/EXCHANGE_ARCHIVE entitlement,
        # which is what authorizes Litigation/In-Place Hold -- downgrading a hold-bound
        # mailbox to E1 would break the hold. Mirrors the ArchiveStatus guard just above.
        if ($hasO365E3 -and -not $frontlineClaimed -and -not $bundleClaimed190 -and -not $suiteInversionClaimed190 -and -not ($teamsUnbundlingClaimedSkus -contains 'ENTERPRISEPACK') -and -not ($ctx.HasArchiveMailbox -or $ctx.ArchiveStatus -eq 'Active') -and -not $ctx.IsLitigationHold -and -not $ctx.UsesDesktop -and ($ctx.UsesWeb -or $ctx.UsesMobile) -and $ctx.M365App -and (-not $ctx.IsAdmin -or $ctx.IsLowPrivAdmin) -and -not $adminOpen190) {
            if ($null -ne $ctx.MailboxSizeMB -and $ctx.MailboxSizeMB -lt 45000) {
                $o365E3Price = Get-SkuMonthlyPrice "ENTERPRISEPACK"
                $o365E1Price = Get-SkuMonthlyPrice "STANDARDPACK"
                $o365Delta = $o365E3Price - $o365E1Price
                # Office 365 E3 (ENTERPRISEPACK) bundles Defender for Office 365 P1
                # (ATP_ENTERPRISE, July 2026 packaging); Office 365 E1 does not. If this user is
                # in non-built-in MDO policy scope, the downgrade strips that coverage -- net a
                # standalone MDO P1 add-on out of the delta (mirrors 255-E3ToE1Downgrade's
                # ENTERPRISEPACK leg and 080's FRONTLINE_RESCUE). Priced via the shared
                # Get-ComplianceNettingAddon helper (MDO P1 == ATP_ENTERPRISE, single source of
                # truth). ENTERPRISEPACK does NOT bundle Entra P1/Intune/AIP, so only the MDO
                # leg applies here; the ENTERPRISEPACK SKU itself establishes the entitlement,
                # so MdoCoverageNonBuiltIn (in-scope coverage) is the only additional gate.
                #
                # FU-13 twin (Fable residuals review HIGH): 255's ENTERPRISEPACK leg gained the
                # survivor conjunct in this same PR -- the twins rule ("both must net or the
                # finding half-closes; fixed together in the same PR") requires this leg to
                # match, or the same licence shape nets on one side of the 45 GB band and
                # releases on the other with contradictory prose. A prior-claimed licence is
                # never a survivor (Get-PriorClaimedSkus, ASSIGN-then-filter -- PR #165
                # contract; piping nests the leading-comma array).
                $dp190 = if ($tenant -and $tenant.ContainsKey('UserDisabledPlansMap') -and $tenant.UserDisabledPlansMap -and
                             $tenant.UserDisabledPlansMap.ContainsKey($ctx.UPN)) { $tenant.UserDisabledPlansMap[$ctx.UPN] } else { $null }
                $claimed190 = Get-PriorClaimedSkus -PriorResults $priorResults
                $pool190 = @($ctx.SkuList | Where-Object { $_ -notin $claimed190 })
                $survivesMdo190 = Test-ComplianceTokenSurvives -SkuList $pool190 -RemovedSku 'ENTERPRISEPACK' -Token 'ATP_ENTERPRISE' -SkuData $tenant.SkuData -DisabledPlans $dp190
                $o365Net = Get-ComplianceNettingAddon -AddCaLeg $false -AddMdoLeg ([bool]$ctx.MdoCoverageNonBuiltIn -and -not $survivesMdo190)
                $o365MdoAddon = $o365Net.MonthlyAddon
                $o365E3Save = [math]::Max([decimal]0, [math]::Round(($o365Delta - $o365MdoAddon) * 12, 2))
                if ($o365E3Save -gt 0) {
                    # AUDIT FINDING 27 -- STORED ONEDRIVE DATA (owner decisions 2026-12-03; twin of 255's). Booked only when the account's stored bytes are shown to
                    # fit what remains after the swap (Helpers' Get-LoaOneDriveFitAfterSwap). No measurement keeps the booking with a disclosure; an unreadable
                    # value for this account, or bytes that do not fit, give Review / EUR 0 with no saving figure on either arm (booked or hedged). THIS ARM ONLY: the other legs of this scenario are untouched.
                    $odFit190 = Get-LoaOneDriveFitAfterSwap -Ctx $ctx -Tenant $tenant -SurvivorPool $pool190 -RemovedSku 'ENTERPRISEPACK' -TargetSku 'STANDARDPACK'
                    $odBlocked190 = ($odFit190.Outcome -eq 'Blocked')
                    $odNote190 = if ($odFit190.Sentence) { " $($odFit190.Sentence)" } else { "" }
                    # Audit finding 37 (twin of 255's): Office 365 E1 carries no Exchange DLP right. Held back over it or
                    # over the stored OneDrive data, no arm quotes a saving.
                    $dlpGate190 = Get-LoaExchangeDlpGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @('ENTERPRISEPACK')
                    $dlpBlocked190 = [bool]$dlpGate190.Blocked
                    $held190 = $odBlocked190 -or $dlpBlocked190
                    $heldNote190 = "$odNote190$($dlpGate190.Note)"
                    # Co-held standalone Entra ID P1 disclosure (real-tenant finding, 2026-07-12):
                    # mirrors 255-E3ToE1Downgrade's identical addition via the shared Helpers.psm1
                    # helper (DRY'd per CodeRabbit -- was near-identically duplicated here).
                    $entraP1Note190 = Get-StandaloneEntraP1Note -SkuList $ctx.SkuList
                    # TWIN of 255-E3ToE1Downgrade's identical note -- both now state what the
                    # audit determined about MDO scope (Get-MdoDependencyFinding) instead of
                    # asking the reader to check a signal already collected from EXO.
                    $mdoFinding190 = Get-MdoDependencyFinding -Ctx $ctx -Tenant $tenant
                    # 255's byte-identical survivor sentence (the twins rule): rendered only on
                    # a genuine release -- in scope AND a surviving provider killed the netting.
                    $survivorNote190 = if ([bool]$ctx.MdoCoverageNonBuiltIn -and $survivesMdo190) {
                        " Another license on this account already provides Defender for Office 365 (MDO P1), so that protection is not lost by this downgrade."
                    } else { "" }
                    $mdoNote = if ($o365MdoAddon -gt 0 -and $held190) {
                        # Finding 27: a storage-blocked card prints no saving figure, so the netting is named without an amount (255's twin wording).
                        " Note: Office 365 E3 includes Defender for Office 365 (MDO P1), which E1 does not, so a replacement MDO P1 add-on would be needed to keep that protection.$mdoFinding190$entraP1Note190"
                    } elseif ($o365MdoAddon -gt 0) {
                        " Note: Office 365 E3 includes Defender for Office 365 (MDO P1), which E1 does not. The replacement MDO P1 add-on cost ($([char]0x20AC)$($o365MdoAddon.ToString('N2', [cultureinfo]::InvariantCulture))/mo) has been netted out of the savings figure below.$mdoFinding190$entraP1Note190"
                    } else {
                        " Note: Office 365 E3 includes Defender for Office 365 (MDO P1), which E1 does not.$survivorNote190$mdoFinding190$entraP1Note190"
                    }
                    $o365MonthlyShown = [math]::Round($o365Delta - $o365MdoAddon, 2)
                    # RC6 ord 66: ctx.UsesDesktop is populated purely from the M365 Apps USAGE
                    # report (genuinely ReportPeriod-scoped) -- this scenario never reads the
                    # separate Activations report/lookup, so "(no desktop activations)" claimed
                    # a stronger, unverified signal. Reworded to describe usage detection.
                    $rpDays190 = if ($tenant -and $tenant.ContainsKey('ReportPeriod')) { $tenant.ReportPeriod -replace '\D','' } else { '90' }
                    $rec = [Recommendation]::new()
                    $rec.Tag = 'E3_TO_E1'
                    # RC2 (finding #43 twin, this scenario's instance of the same EXO-not-connected
                    # blind spot 120-ExoRightSizing was fixed for): ArchiveStatus/IsLitigationHold
                    # are EXO-sourced and silently read "clear" on a -SkipEXO run, so the outer gate
                    # above passes as if the hold/archive risk had been confirmed clear even when it
                    # was never checked. Hedge instead of asserting the E1 fit as confirmed.
                    $exoDataVerified190 = Test-ExoDataVerified -Tenant $tenant -Ctx $ctx
                    # B3 (PR-A coherence): 085-SuiteInversion runs at Priority 85, BEFORE this
                    # scenario, so $priorResults genuinely can already carry its tags here. When
                    # it does, the same assessment shows a move UP to an E5 suite beside this
                    # move DOWN to E1, and nothing tells the reader they are alternatives rather
                    # than a sum. Since 2026-12-19 this arm stands down beside a booked SUITE_INVERSION
                    # that names this ENTERPRISEPACK (the gate above), so the tag reaches this line only
                    # at EUR 0 or with a claim on another license.
                    #
                    # The reference is one-sided by construction: 085 cannot see later scenarios
                    # and is deliberately left alone. PRESENCE-gated only -- it reads no amount
                    # and moves no figure -- and deliberately family-neutral about the target,
                    # because 085's E5 pick follows the held base's family and Teams variant.
                    # BYTE-IDENTICAL to 255's copy (the twins rule for this scenario pair).
                    # LEADING SPACE OUTSIDE, trailing space INSIDE. A literal period followed
                    # immediately by an interpolation ("downgrading.$e5Xref190 If clear") cannot
                    # split: both the dashboards' bullet splitter and the ratchet's static
                    # tokenizer need (?<=[.!?])\s+ , and there is no whitespace after that
                    # period. Written this way the boundary survives in BOTH gate states, and
                    # the gate-off string stays byte-identical to what this arm rendered before.
                    $e5Xref190 = if ($priorResults.ContainsKey('SUITE_INVERSION') -or $priorResults.ContainsKey('E5_CONSOLIDATION')) {
                        "A separate E5 consolidation option appears in this assessment -- that option and this downgrade are alternative directions for this account's suite licensing, not additive actions. "
                    } else { "" }
                    # Twin of 255-E3ToE1Downgrade: the recipient sweep can now say WHY the
                    # fields are unmeasured, and "no Exchange Online mailbox" closes the
                    # question rather than leaving it open (PR #125). Refines the existing
                    # $exoDataVerified190 gate; a measured account is untouched.
                    $holdAnswered190 = Test-HoldQuestionAnswered -Ctx $ctx
                    # RC2 (twin of 255's identical fix): 190's own outer gate requires a
                    # non-null MailboxSizeMB just to reach this inner block at all (:101), so a
                    # literal null can never land in the interpolation below.
                    #
                    # M2 correction (verified against UserContext.psm1:364): only a genuinely 0
                    # MailboxSizeMB can survive that gate for a DETERMINED account in production
                    # -- $cloudMailboxEvidence = ($ctx.MailboxSizeMB -gt 0) -or ($ctx.EmailTotal
                    # -gt 0) forces Get-LoaMailboxLocation to 'Cloud' the instant MailboxSizeMB is
                    # positive, before recipient type is ever consulted, so no value above 0 can
                    # reach here alongside a determined no-cloud-mailbox account. This test's own
                    # 1024 is a hand-built fixture value for branch-logic coverage (mirroring the
                    # 255/081/120/130 sibling tests in this same chain), not a shape the real
                    # pipeline can produce here -- see the matching correction on 120's identical
                    # test comment. Rendering "Mailbox (1024 MB) is under ..." beside "this
                    # account has no Exchange Online mailbox" would self-contradict, so the
                    # clause is omitted unconditionally once the question is determined, not
                    # merely when the number happens to be null.
                    $o365MbxNote190 = if ($holdAnswered190) { "" } else { " Mailbox ($($ctx.MailboxSizeMB) MB) is under Office 365 E1's 50 GB limit." }
                    # FU-12: the Activations report answers a question this card's own premise
                    # depends on and never asked. "Desktop app access ... may not be needed" is
                    # inferred from the M365 Apps USAGE report (opened in the window), while the
                    # activations report says whether desktop Office is INSTALLED and activated
                    # -- and Office 365 E1 has no desktop apps at all, so any activation is
                    # something the change would deactivate. TEXT-ONLY by decision: the figure is
                    # unchanged on every path and the reader is told what to retire first.
                    #
                    # Gated on the token, never on the count alone: with the report missing,
                    # "0 activations" is indistinguishable from a genuine zero (BF-109), so the
                    # card makes NO activation claim there and its pre-existing usage-based
                    # wording -- which is already truthful -- stands. RC6 ord 66 removed a
                    # "(no desktop activations)" claim from this very sentence precisely because
                    # nothing read the report; reading it makes the claim legitimate again.
                    # Wording is byte-identical to 255-E3ToE1Downgrade's (the twins rule).
                    #
                    # PR-B (B5, item 1): built ONCE here, ABOVE the branch, because the booked
                    # arm now interpolates it AHEAD of its trailing money sentence. Both
                    # dashboards lift a euro badge only from a TRAILING money sentence, so the
                    # old unconditional `$rec.Text +=` left the figure buried in a bullet on
                    # every booked card of a run where the activations report loaded (1 of 1 on
                    # the reference run). 255's twin was reordered the same way in PR S4 -- only
                    # the ASSEMBLY ORDER differs between the two files, never this wording.
                    $actKnown190 = ($tenant -and $tenant.ContainsKey('AvailableData') -and @($tenant.AvailableData) -contains 'ActivationsData')
                    $actCount190 = Get-DesktopActivationCount -Lookups $tenant.Lookups -Upn $ctx.UPN
                    $actNote190 = if (-not $actKnown190) { "" }
                                  elseif ($actCount190 -gt 0) {
                                      $actNoun190 = Get-LoaCountPhrase -Count $actCount190 -Singular 'desktop activation'
                                      $actVerb190 = if ($actCount190 -eq 1) { 'exists' } else { 'exist' }
                                      $actRef190  = if ($actCount190 -eq 1) { 'it is' } else { 'they are' }
                                      " Note: $actNoun190 $actVerb190 for this account; verify $actRef190 no longer used before the change."
                                  }
                                  else { " No desktop Office activations are recorded for this account either." }
                    # PR-B (B5, item 2): the co-held Copilot disclosure 255's booked arm has
                    # carried since task C8 and this twin never called at all -- on the one live
                    # card whose Copilot segment shows measured Word/Excel/PowerPoint use, a
                    # EUR 327/yr add-on sat undisclosed beside a booked downgrade. Office 365 E1
                    # is on the full edition's Learn-published qualifying-base list, so the note
                    # is reassurance the reader would otherwise have to establish themselves.
                    #
                    # 255's call shape exactly: Teams continuity comes from
                    # Get-TeamsContinuityForSwap (a USER-CAPABILITY question -- reading the
                    # target's own bundle alone was fix wave 2's CRITICAL), and the target name
                    # from the catalogue rather than this branch's own display literal. BOOKED
                    # ARM ONLY, exactly as in 255: the hedged arm proposes nothing to reassure
                    # about. Placed BEFORE the money sentence for the same reason as $actNote190.
                    $e1KeepsTeams190 = Get-TeamsContinuityForSwap -SkuList $ctx.SkuList -ReplacedSku 'ENTERPRISEPACK' -TargetSku 'STANDARDPACK' -SkuData $tenant.SkuData -RequireSourceHadTeams
                    $copilotNote190 = Get-CopilotCoHeldNote -SkuList $ctx.SkuList -TargetSku 'STANDARDPACK' -TargetName (Resolve-SkuFriendlyName 'STANDARDPACK') -TargetKeepsTeams $e1KeepsTeams190 -SkuData $tenant.SkuData
                    $bookedPath190 = $false
                    # Finding 27: a storage-blocked card quotes no saving figure on the hedged arm either.
                    $freeTail190 = if ($held190) { 'may be worth considering' } else { "would free approximately $([char]0x20AC)$($o365MonthlyShown.ToString('N2', [cultureinfo]::InvariantCulture))/mo ($([char]0x20AC)$($o365E3Save.ToString('N2', [cultureinfo]::InvariantCulture))/yr)" }
                    if ($exoDataVerified190 -or $holdAnswered190) {
                        $holdNote190 = if ($holdAnswered190) { Get-NoCloudMailboxHoldNote } else { "" }
                        # Finding 27: stored OneDrive data not shown to fit prints no figure at all.
                        $moneyTail190 = if ($held190) { "" } else { "Potential savings: $([char]0x20AC)$($o365MonthlyShown.ToString('N2', [cultureinfo]::InvariantCulture))/mo ($([char]0x20AC)$($o365E3Save.ToString('N2', [cultureinfo]::InvariantCulture))/yr)." }
                        $rec.Text = "Holds Office 365 E3 ($([char]0x20AC)$($o365E3Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo) but uses web/mobile apps only (no desktop app usage detected in the last $rpDays190 days).$o365MbxNote190$holdNote190 A downgrade to Office 365 E1 ($([char]0x20AC)$($o365E1Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo) may be worth considering.$mdoNote$copilotNote190$actNote190$heldNote190 ${e5Xref190}$moneyTail190"
                        if ($held190) { $rec.Text = $rec.Text.TrimEnd() }   # no money sentence: nothing trails the last one
                        $rec.Savings = if ($held190) { [decimal]0 } else { $o365E3Save }
                        $rec.Confidence = if ($o365MdoAddon -gt 0 -or $held190) { 'Review' } else { 'Medium' }
                        $bookedPath190 = $true
                    } else {
                        $rec.Text = "Holds Office 365 E3 ($([char]0x20AC)$($o365E3Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo) but uses web/mobile apps only (no desktop app usage detected in the last $rpDays190 days).$o365MbxNote190 Hold and archive state could not be verified this run (Exchange Online mailbox data is not available for this account) -- confirm no hold, retention policy or active archive applies before downgrading.$mdoNote ${e5Xref190}If clear, Office 365 E1 ($([char]0x20AC)$($o365E1Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo) $freeTail190."
                        $rec.Savings = 0
                        $rec.Confidence = 'Review'
                    }
                    # PR-B (B5, item 1) -- 255's idiom: the hedged arm carries no trailing
                    # money sentence to protect, so it keeps the append; the booked arm above
                    # interpolates the same note ahead of its figure. One note, never two.
                    if (-not $bookedPath190) { $rec.Text += "$actNote190$heldNote190" }
                    $rec.Tier = 2
                    # BF-146 producer stamp (batch-B class (b)). This branch's subject SKU is
                    # the fixed literal ENTERPRISEPACK its own gate at :194 tests for, so a
                    # consumer deferring to E3_TO_E1 can tell an Office 365 E3 claim from the
                    # Microsoft 365 E3 seat the E3_TO_BP branch below prices on the same user.
                    # BOOKED PATH ONLY, keyed on the figure: the EXO-unverified arm directly above
                    # books 0 (it keeps the figure in prose as a conditional unless the stored
                    # OneDrive data blocks the card), and a storage-blocked card (finding 27)
                    # books 0 on either arm, so neither claims anything.
                    if ($rec.Savings -gt 0) { $rec.Metadata.FlaggedSkus = [string[]]@('ENTERPRISEPACK') }
                    # Finding 27: a storage-blocked card is an advisory no remediation package acts on (R1), and names the suite so 256 stands down on it.
                    if ($odBlocked190) { $rec.Metadata['RemediationIneligible'] = $true; $rec.Metadata['OneDriveFitBlockedSku'] = 'ENTERPRISEPACK' }
                    if ($dlpBlocked190) { $rec.Metadata['RemediationIneligible'] = $true; $rec.Metadata['ExchangeDlpBlockedSkus'] = [string[]]@('ENTERPRISEPACK') }
                    $results.Add($rec)
                }
            }
        }

        # -- M365 E3 -> Business Premium (under 300-seat cap) --
        # BF-052: the trigger was a bare `-eq "SPE_E3"`, so every other M365-E3-family
        # spelling (MICROSOFT365_E3 and the EEA / no-Teams / HUB variants) was invisible to
        # this branch. Resolved held-OR-canonical so the test can only ever WIDEN, and
        # deliberately restricted to the SPE_E3 canonical base: the Office 365 E3 family
        # (ENTERPRISEPACK, plus the two spellings that alias to it) is owned by the
        # O365 E3 -> E1 branch above, and admitting it here would create a second,
        # contradictory downgrade target for the same seat.
        # Unattended automation licences are excluded BEFORE the hop -- they alias to
        # SPE_E3, but their usage is intentionally unobservable, so proposing a desktop
        # right-size for one is a guaranteed false positive (the same permanent exclusion
        # 255 / 256 / 270 / 271 carry, PR #153).
        $e3Candidates190 = @($ctx.SkuList | Where-Object {
            $_ -notmatch 'Unattended_License' -and (
                ($_ -eq 'SPE_E3') -or ((Resolve-SkuCanonicalBase -Sku $_ -SkuData $tenant.SkuData) -eq 'SPE_E3')
            )
        })
        # USABLE-PREFERRED pick, not a bare first-match. The pre-widening test was a single
        # `-eq "SPE_E3"` and so was immune to SkuList ORDER; widening the candidate set is what
        # introduced the order dependency, because everything below (target, price, quota, name)
        # hangs off this one pick. A co-held spelling that is unpriced or has no suiteIncludes
        # entry -- e.g. `O365_w/o Teams Bundle_M3_(500_seats_min)_HUB` -- would otherwise silently delete the whole
        # finding purely by sorting earlier than a priced one. Same 'mapped-preferred pick'
        # correction already applied in 250-AudioConfShelfware and 180-E5VoiceShelfware.
        # The fallback keeps the fail-closed behaviour for a genuinely undeterminable spelling:
        # if no candidate is usable, the first one is taken and the null-target guard below
        # still suppresses the rec.
        # Sorted, not first-match. Filtering to USABLE candidates removes the unpriced/entry-less
        # hazard, but three E3-family spellings are priced, so a user holding two of them would
        # still have the target and the euro figure decided by SkuList order.
        #
        # Sort on the DELTA (source minus the Business Premium target that source would map to),
        # NOT the source price. cubic raised this on 185/285 in PR #154 round 2; the two orderings
        # happen to AGREE here with today's prices (no-Teams E3 36.43 -> no-Teams BP 16.28 = 20.15
        # is both the cheapest source and the smallest delta, vs 39.67 -> 19.10 = 20.57), but that
        # is a coincidence of the current CSV, not a property of the code. Keying on the delta
        # makes the under-commit claim true by construction rather than by luck, and keeps all
        # three sites on one idiom.
        $bpTargetOf190 = {
            param($s)
            $inc = if ($tenant.SkuData.SuiteIncludes -and $tenant.SkuData.SuiteIncludes.ContainsKey($s)) { $tenant.SkuData.SuiteIncludes[$s] } else { $null }
            if ($null -eq $inc) { $null } elseif ($inc -contains 'TEAMS1') { 'SPB' } else { 'Microsoft_365_Business_Premium_(no_Teams)' }
        }
        $m365E3Held = @($e3Candidates190 |
            Where-Object { $tenant.SkuData.SuiteIncludes -and $tenant.SkuData.SuiteIncludes.ContainsKey($_) -and (Get-SkuMonthlyPrice $_) -gt 0 } |
            Sort-Object @{ Expression = { [decimal](Get-SkuMonthlyPrice $_) - [decimal](Get-SkuMonthlyPrice (& $bpTargetOf190 $_)) } }, @{ Expression = { $_ } }) |
            Select-Object -First 1
        if (-not $m365E3Held) { $m365E3Held = @($e3Candidates190 | Sort-Object) | Select-Object -First 1 }
        # BF-052: the swap TARGET must preserve the source's Teams position. Read TEAMS1
        # from the HELD spelling's OWN suiteIncludes -- never from the canonical base,
        # whose Teams position is by construction the OPPOSITE of a no-Teams variant's
        # (Microsoft_365_E3_(no_Teams) aliases to the with-Teams SPE_E3).
        $e3SrcIncludes190 = $null
        if ($m365E3Held -and $tenant.SkuData.SuiteIncludes -and $tenant.SkuData.SuiteIncludes.ContainsKey($m365E3Held)) {
            $e3SrcIncludes190 = $tenant.SkuData.SuiteIncludes[$m365E3Held]
        }
        # A held spelling with no suiteIncludes entry leaves the Teams position
        # undeterminable. This deliberately does NOT fall back to the canonical base the
        # way a CAPABILITY read would (255's idiom): for the Teams axis specifically the
        # family answer is wrong in the dangerous direction -- it would aim a no-Teams
        # holder at a Teams-bundling product. No target, no recommendation.
        $bpTargetSku = if ($null -eq $e3SrcIncludes190) { $null }
                       elseif ($e3SrcIncludes190 -contains 'TEAMS1') { 'SPB' }
                       else { 'Microsoft_365_Business_Premium_(no_Teams)' }
        $hasM365E3 = $null -ne $m365E3Held -and $null -ne $bpTargetSku -and
                     -not (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags $dupTags -Sku $m365E3Held)
        # Code-review follow-up: 090-TeamsUnbundling's own trigger list includes bare SPE_E3
        # -- the same SKU this branch targets. 090 requires zero Teams activity; this branch
        # requires desktop-app usage -- independent, commonly co-occurring conditions (a
        # heavy Outlook/Word user who never touches Teams). Reuses $teamsUnbundlingClaimedSkus,
        # already hoisted above for the sibling E1->Basic/O365 E3->E1 branches (SKU-precise).
        # E3 -> Business Premium is an EXCHANGE PLAN 2 -> PLAN 1 downgrade, and this branch had
        # no hold or archive guard at all -- unlike its own sibling at :117, which has carried
        # exactly this gate for the O365 E3 -> E1 path since RC3. Verified against
        # M365SkuData.json: every admitted E3 source carries EXCHANGEENTERPRISE, and NO Business
        # Premium target does. (The three Business Premium (no Teams) rows also lacked
        # EXCHANGE_ARCHIVE until 2026-10-01 -- this branch targets one of them,
        # Microsoft_365_Business_Premium_(no_Teams); they now carry it like SPB, so the guard rests
        # on the Plan 2 -> Plan 1 step itself.) Booking a saving for a downgrade that cannot
        # lawfully execute is the money bug; recommending it on a litigation-hold mailbox is the
        # data-loss one.
        # Pre-existing, but BF-052's widening tripled the priced population reaching it, so it
        # is fixed here rather than left for the wider blast radius to hit. Silent exclusion
        # (not a Review card) mirrors the sibling gate byte-for-byte -- a card whose only content
        # is "the downgrade we did not propose would not have worked" is the noise PR #133
        # removed elsewhere. Two-field archive check because HasArchiveMailbox (mailbox-usage
        # report) and ArchiveStatus (EXO-sourced) populate independently.
        # cubic PR #154 r3 (P1): all three fields are EXO-sourced and stay empty on a -SkipEXO
        # or failed-EXO run, so this guard FAILS OPEN -- it reads "not blocked" for every user
        # precisely when nothing was checked, and the branch then books a full Business Premium
        # delta on a mailbox whose hold and archive state is unknown. That is the RC2 class
        # (unmeasured read as measured-zero), and it is worse here than a wrong figure: the
        # advice can break a litigation hold.
        # Test-HoldQuestionAnswered is the deliberate exception -- an account with no cloud
        # mailbox at all has the question ANSWERED (M365 cannot hold a mailbox it does not
        # host), so it keeps the confident path (PR #131's "book it" decision).
        $bpHoldBlocked = ($ctx.HasArchiveMailbox -or $ctx.ArchiveStatus -eq 'Active' -or $ctx.IsLitigationHold)
        $bpHoldMeasured = (Test-ExoDataVerified -Tenant $tenant -Ctx $ctx) -or (Test-HoldQuestionAnswered -Ctx $ctx)
        if ($hasM365E3 -and -not $bpHoldBlocked -and -not ($teamsUnbundlingClaimedSkus -contains $m365E3Held) -and $e3ToBpEligible -and (-not $ctx.IsAdmin -or $ctx.IsLowPrivAdmin) -and -not $adminOpen190 -and ($ctx.UsesDesktop -or $ctx.TeamsUsesDesktop) -and $tenantFamily -ne 'Enterprise') {
            $enterpriseAddOnsE3 = @($ctx.SkuList | Where-Object { $_ -in $e5AddOns })
            # Threshold derived from Business Premium's real mailbox quota (90% margin,
            # matching 170-StorageWarnings' convention) rather than a hardcoded 45000 MB
            # -- that literal was calibrated to BP's OLD 50 GB cap and wrongly excluded
            # mailboxes that fit comfortably under BP's 100 GB quota since Microsoft's
            # summer 2026 packaging update (CodeRabbit PR23).
            # BF-052: quota now reads the RESOLVED target, not a hardcoded 'SPB'. All three
            # Business Premium spellings carry the same 100 GB override, so this is
            # currently equivalent -- but keying it to the SKU actually being recommended
            # is what stops the two drifting apart if one variant's quota ever differs.
            $bpMailboxThresholdMB = [int][math]::Floor((Get-MailboxQuotaGB -SkuData $tenant.SkuData -Skus @($bpTargetSku)) * 1024 * 0.9)
            if ($enterpriseAddOnsE3.Count -eq 0 -and $null -ne $ctx.MailboxSizeMB -and $ctx.MailboxSizeMB -lt $bpMailboxThresholdMB) {
                $e3Price = Get-SkuMonthlyPrice $m365E3Held
                $bpPrice = Get-SkuMonthlyPrice $bpTargetSku
                $e3Savings = [math]::Round($e3Price - $bpPrice, 2)
                $e3AnnSave = [math]::Round($e3Savings * 12, 2)
                # BF-052 price guard: an unpriced TARGET is the dangerous direction -- it
                # would make the delta the source's FULL price and book a wildly overstated
                # saving. (An unpriced SOURCE is already caught by the `-gt 0` test below,
                # since 0 minus a priced target is negative.) Repo convention 106/232/026.
                $e3SrcName = Resolve-SkuFriendlyName $m365E3Held
                $bpName    = Resolve-SkuFriendlyName $bpTargetSku
                if ($bpPrice -gt 0 -and $e3Savings -gt 0) {
                    $rec = [Recommendation]::new()
                    $rec.Tag = 'E3_TO_BP'
                    # RC7 ordinal 68: this branch previously claimed Business Premium "offers
                    # the same apps ... at a lower price" -- refuted by this same file's own
                    # APPS_ARBITRAGE branch below, which correctly warns (for a STANDALONE
                    # Apps-for-Business swap) about losing Shared Computer Activation and a few
                    # advanced Excel features. CodeRabbit caught that this SUITE-level swap is
                    # different: per Microsoft Learn (overview-shared-computer-activation),
                    # "The Microsoft 365 Business Premium plan is the only business plan that
                    # includes support for shared computer activation" -- SCA is a Business-
                    # Premium-specific entitlement, distinct from the standalone Apps for
                    # Business SKU APPS_ARBITRAGE compares (which genuinely lacks it). So this
                    # branch drops the SCA claim and keeps only the caveats that do apply: the
                    # SharePoint Plan2->Plan1 and Intune P2/Remote Help/Advanced Analytics
                    # components E3 gained in July 2026 packaging that SPB lacks.
                    # BF-052: source and target are named from the HELD/RESOLVED spellings
                    # via Resolve-SkuFriendlyName (M365SkuData.json is the single source of
                    # truth for naming), replacing the hardcoded "M365 E3" / "M365 Business
                    # Premium" literals -- a no-Teams holder must not read a with-Teams name.
                    $bpTeamsNote = if ($bpTargetSku -eq 'SPB') { "" } else { " Neither the current nor the proposed license includes Teams, so this change keeps the account's current Teams position." }
                    # cubic PR #154 r3 (P1): on an unverified-EXO run the hold/archive fields are
                    # empty for EVERYONE, so booking the delta would assert a downgrade is safe on
                    # evidence that was never collected. Keep the card (the arbitrage is real and
                    # the reader can confirm the mailbox themselves), state the unverified
                    # dependency, and book nothing -- the repo's standard unmeasured-data shape
                    # (081:172, 190:190's own sibling, 255:248).
                    $bpUnverifiedNote = if ($bpHoldMeasured) { "" } else { " Hold and archive state could not be verified this run (Exchange Online mailbox data is not available for this account) -- confirm no hold, retention policy or active archive applies before downgrading, since Business Premium provides Exchange Online Plan 1 rather than the Plan 2 included with E3." }
                    # THE MONEY SENTENCE FOLLOWS THE BOOKING, and is decided here rather than
                    # inside the text so the two cannot disagree. $bpHoldMeasured false zeroes
                    # Savings two lines below, and the card still closed with "Potential savings:
                    # EUR X" -- the booking voice on a card that books nothing, which the repo's
                    # own convention forbids and which extractAmount renders as a chipping euro
                    # badge, exactly the "this money is real" misread the rule exists to stop.
                    # The conditional form keeps the figure visible as comparison, names why it
                    # is not booked, and carries no keyword the badge patterns match.
                    $bpMoneySentence190 = if ($bpHoldMeasured) {
                        " Potential savings: $([char]0x20AC)$($e3Savings.ToString('N2', [cultureinfo]::InvariantCulture))/mo ($([char]0x20AC)$($e3AnnSave.ToString('N2', [cultureinfo]::InvariantCulture))/yr)."
                    } else {
                        # "Once ... is confirmed clear" -- NOT "Confirmed clear, ...", which the
                        # first draft used as an ellipsis for "if confirmed clear" and which reads
                        # as an assertion that the check HAS been done, contradicting both the
                        # rest of this sentence and $bpUnverifiedNote right before it. The
                        # condition is stated once, at the front, where it governs the figure.
                        " Once the hold and archive state is confirmed clear, this move would be worth about $([char]0x20AC)$($e3Savings.ToString('N2', [cultureinfo]::InvariantCulture))/mo ($([char]0x20AC)$($e3AnnSave.ToString('N2', [cultureinfo]::InvariantCulture))/yr) -- shown for comparison only, not booked here."
                    }
                    # EX-07(a) + EX-08 (follow-up F5/F6, 2026-08-29): the EA-vehicle disclosure,
                    # followed by the two E3->BP operational gotchas (Defender for Business vs
                    # MDE P1/P2 coexistence; Business-tier's lack of on-prem CAL equivalency),
                    # all spliced BEFORE the money sentence so that on the BOOKED path its euro
                    # badge still chips. The CAL sentence is deliberately CONDITIONALLY worded
                    # ("if the organization still runs...") rather than gated on the recipient
                    # sweep's OnPremises evidence -- TenantContext carries no tenant-level on-prem
                    # flag today, and wiring one is out of scope for this text-only pass; see
                    # BUGS/expert-answers-2026-08-29.md EX-08 for the follow-up.
                    $rec.Text = "Holds $e3SrcName ($([char]0x20AC)$($e3Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo). ${bizCapacityPhrase190}$bizSeatClause190 and mailbox is well within Business Premium's mailbox capacity. $bpName ($([char]0x20AC)$($bpPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) includes the same core desktop applications and adds Defender for Business endpoint protection at a lower price -- Business Premium is the one Business-tier plan that retains Shared Computer Activation support, though it provides Apps for Business rather than Apps for Enterprise (a few advanced Excel features may still differ), drops SharePoint from Plan 2 to Plan 1, and does not include the Intune Plan 2 / Remote Help / Advanced Analytics components bundled with E3 -- review whether any of these are in use before downgrading.$bpTeamsNote$bpUnverifiedNote This cross-family move assumes a CSP or Microsoft Customer Agreement purchasing vehicle. Under an Enterprise Agreement with an Enterprise Commitment, Business-family seats for qualified users can breach the enrollment terms -- confirm the agreement type before proceeding. Defender for Business (included in Business Premium) does not natively coexist with Defender for Endpoint P1/P2 policy structures in a mixed tenant -- review endpoint policy ownership before moving users. Business suites carry no on-premises CAL equivalency rights -- if the organization still runs on-premises Exchange or Windows servers, moved users need separate CALs.$bpMoneySentence190"
                    $rec.Savings = if ($bpHoldMeasured) { $e3AnnSave } else { 0 }
                    $rec.Confidence = if ($bpHoldMeasured) { 'Medium' } else { 'Review' }
                    $rec.Tier = 2
                    # BF-146 producer stamp (batch-B class (b)). $m365E3Held is the HELD
                    # M365-E3-family spelling the usable-preferred pick at :401-405 landed on
                    # and priced -- never its SPE_E3 canonical base, which is a different
                    # string for every EEA/no-Teams variant and would name a licence the user
                    # does not hold. BOOKED PATH ONLY, keyed on the figure: the same line above
                    # zeroes it on an unverified-EXO run, where the card explicitly says the
                    # hold/archive state was never checked.
                    if ($rec.Savings -gt 0) { $rec.Metadata.FlaggedSkus = [string[]]@($m365E3Held) }
                    $results.Add($rec)
                }
            }
        }

        # -- Apps Enterprise -> Apps Business --
        # TenantFamily gate: the orchestrator's AppsEntToBizEligible flag (Invoke-M365LOA.ps1)
        # only encodes the 250-seat combined-arbitrage eligibility buffer -- it does NOT
        # check TenantFamily, unlike the E1/E3 cross-family paths above which both test
        # $tenantFamily -ne 'Enterprise' directly. Without this check a small Enterprise-
        # committed tenant (few seats, but Enterprise-family SKUs) gets Business-family
        # migration advice it has no Business-tier presence to receive.
        $hasAppsEnt = @($ctx.SkuList | Where-Object { $_ -eq "OFFICESUBSCRIPTION" }).Count -gt 0 -and
                      -not (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags $dupTags -Sku 'OFFICESUBSCRIPTION')
        if ($hasAppsEnt -and $appsEntToBizEligible -and $tenantFamily -ne 'Enterprise' -and (-not $ctx.IsAdmin -or $ctx.IsLowPrivAdmin) -and -not $adminOpen190) {
            $entAppPrice = Get-SkuMonthlyPrice "OFFICESUBSCRIPTION"
            $bizAppPrice = Get-SkuMonthlyPrice "O365_BUSINESS"
            $appArbSavings = [math]::Round(($entAppPrice - $bizAppPrice) * 12, 2)
            if ($appArbSavings -gt 0) {
                $rec = [Recommendation]::new()
                $rec.Tag = 'APPS_ARBITRAGE'
                # EX-07(a): disclosure inserted BEFORE the trailing money sentence so
                # "Potential savings: ..." stays last and keeps chipping its euro badge.
                $rec.Text = "Holds Apps for Enterprise ($([char]0x20AC)$($entAppPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo). ${bizCapacityPhrase190}$bizSeatClause190. Apps for Business ($([char]0x20AC)$($bizAppPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) includes the same core desktop applications at a lower price, though $(Get-AppsForBusinessScaNote) This cross-family move assumes a CSP or Microsoft Customer Agreement purchasing vehicle. Under an Enterprise Agreement with an Enterprise Commitment, Business-family seats for qualified users can breach the enrollment terms -- confirm the agreement type before proceeding. Potential savings: $([char]0x20AC)$(([math]::Round($entAppPrice - $bizAppPrice, 2)).ToString('N2', [cultureinfo]::InvariantCulture))/mo ($([char]0x20AC)$($appArbSavings.ToString('N2', [cultureinfo]::InvariantCulture))/yr)."
                $rec.Savings = $appArbSavings; $rec.Confidence = 'Medium'; $rec.Tier = 2
                # BF-146 producer stamp (batch-B class (b)), inside the positive-delta guard.
                # Fixed subject SKU, matching this branch's own gate at :530-531 -- and the same
                # literal 070-DuplicateDetection's claim is already tested against there, so
                # the two now speak the same language in both directions.
                $rec.Metadata.FlaggedSkus = [string[]]@('OFFICESUBSCRIPTION')
                $rec.Metadata.SharedActivationMove = @{ Source = 'OFFICESUBSCRIPTION'; Target = 'O365_BUSINESS' }   # finding 36: the engine asks
                $results.Add($rec)
            }
        }

        if ($results.Count -eq 0) { return $null }

        # A measured at-or-over-cap tenant cannot buy the Business seats these routes require,
        # so the saving is withdrawn and the reason stated. CROSS-FAMILY TAGS ONLY -- E3_TO_E1
        # moves within the Enterprise family and provisions no Business seat, so it is
        # deliberately untouched. Applied at the single exit rather than in four branches so
        # the rewrite itself lives in ONE place -- but note the gate is the explicit tag list
        # below, NOT the single exit: A NEW CROSS-FAMILY ROUTE MUST BE ADDED TO
        # $capBoundTags190 OR IT KEEPS BOOKING A SAVING THE TENANT CANNOT BUY. The list is
        # explicit on purpose (E3_TO_E1 must stay out), so it cannot be derived.
        if ($bizCapBlocks190) {
            $capBoundTags190 = @('E1_TO_BASIC','E3_TO_BP','APPS_ARBITRAGE')
            foreach ($r190 in $results) {
                if ($r190.Tag -in $capBoundTags190) {
                    $r190.Savings    = 0
                    $r190.Confidence = 'Review'
                    if ($r190.Tier -eq 1) { $r190.Tier = 2 }
                    # ZERO FORK: a card booking nothing must not keep the booking voice. Rewrite
                    # the money sentence as an explicit comparison rather than leaving
                    # 'Potential savings:' beside a withdrawn figure (the repo's standing
                    # zero-fork contract; 195/210/232 all render the same way).
                    $r190.Text = [regex]::Replace($r190.Text,
                        # SHAPE-ANCHORED, and both halves of that matter.
                        #
                        # NOT '([^.]+)\.': [^.]+ stops at the first period, which in an N2
                        # amount is the DECIMAL POINT. That rendered "worth EUR 104 -- shown
                        # for comparison only and not booked here.40/yr." -- a wrong figure
                        # and a torn sentence. It was invisible on a comma-decimal host and
                        # broke EVERY card on a period-decimal one.
                        #
                        # NOT '(.+)\.\s*$' either, though that fixes the figure: a bare .+
                        # would SILENTLY swallow any prose appended after the money sentence
                        # into the withheld amount. Matching the amount's SHAPE means a
                        # future money-last violation fails to match at all, leaving the
                        # text unedited with its booking voice intact -- which the zero-fork
                        # test catches loudly. Loud beats silently-mangled prose.
                        #
                        # ANCHORED ON STRUCTURE, NOT ON A CHARACTER CLASS. A draft used
                        # [\d,.]+ for the amount while N2 followed the host culture, whose
                        # grouping is not limited to ',' and '.' (fr-FR U+202F, de-CH U+2019):
                        # an amount it missed left the text unedited, and a card booking EUR 0
                        # KEPT its booking voice -- the very defect this rewrite exists to
                        # prevent. The amount is written with the invariant culture now, and the
                        # pattern does not depend on how the figure is written. The lazy .*? pair
                        # is bounded by the literal '/mo (' and '/yr)' suffixes, so it does
                        # that while still refusing a trailing prose sentence
                        # (which would put text between '/yr)' and the terminal period).
                        'Potential savings: (.*?/mo \(.*?/yr\))\.\s*$',
                        'That move would otherwise be worth $1 -- shown for comparison only and not booked here.')
                    $r190.Text = $r190.Text + $bizCapNote190
                }
            }
        }
        return $results.ToArray()
    }
}
