# 025-NonHumanPremium.ps1 - Shared mailbox with premium user suite
# Source: M365-LOA.ps1 lines 4433-4456
# Detects: shared mailboxes holding E3/E5/Business Premium that could be downgraded to
# Exchange Online Plan 2. Rooms/equipment are 160-RoomEquipment's territory since Lane D
# (EX-11): EXO Plan 2 over-licenses a room -- room mailboxes are free cloud objects up to
# 50 GB, and the compliant paid target when a device signs in is a Teams Rooms license.
@{
    Tag = 'NON_HUMAN_PREMIUM'; Category = 'Non-Human Account Review'; Tier = 2; Confidence = 'High'; Priority = 25
    DependsOn = @()
    ReviewEvidence = $true
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant, [hashtable]$ReviewFacts)

        # Lane D (EX-11, BUGS/expert-answers-2026-08-29.md): SHARED MAILBOXES ONLY. The
        # room/equipment population moved wholesale to 160-RoomEquipment, whose four-state
        # sign-in determination answers the only licensing question a room actually has
        # (does a device sign in -> Teams Rooms Basic/Pro; otherwise no license at all).
        # The BF-097 lesson still binds this gate: a hand-off predicate must never be wider
        # than the receiver's accept predicate -- 160's entry gate is IsRoomOrEquipment and
        # ours is now IsSharedMailbox, so the two populations partition and no account falls
        # into a gap between the scenarios.
        if (-not $ctx.IsSharedMailbox) { return $null }
        # Disabled SHARED mailboxes exit here -- 010 owns those (DISABLED_SHARED_MAILBOX).
        # Lane D simplified the old BF-097 leg-A carve-out (`-and -not IsRoomOrEquipment`):
        # rooms no longer reach this scenario, and for shared mailboxes -- where
        # IsRoomOrEquipment is always false -- the exit semantics are byte-identical.
        if (-not $ctx.IsAccountEnabled) { return $null }
        if ($ctx.AnnualCost -le 0) { return $null }

        # Skip if shared mailbox was already handled by 020-SharedMailbox / 010-DisabledAccount:
        # full removal recommended (SHARED_MAILBOX / DISABLED_SHARED_MAILBOX), or the license
        # must be RETAINED for a litigation hold (SHARED_MAILBOX_HOLD) -- a downgrade rec with
        # savings would contradict any of these.
        #
        # BF-096 (owner decision 2026-08-18) NARROWS the DR-016/D3 ruling recorded here:
        # SHARED_MAILBOX_RETAIN is deliberately NO LONGER in that list. A retained license is
        # not a retained EXPENSIVE license, and 020's two DETERMINATE retain branches both
        # name THIS scenario's target as a license that satisfies what they found -- over
        # 50 GB ("requires Exchange Online Plan 2 (100 GB + auto-expanding archive) or an
        # E3/E5 suite") and active archive ("consider an Exchange Online Plan 2 ... or
        # Exchange Online Plan 1 + Archiving add-on"). Read together, 020 answers "can this
        # license be removed?" (no) and this scenario answers "then can it be made cheaper?"
        # (yes, to the very SKU 020 endorsed), so the downgrade is a live saving rather than
        # contradictory advice. Same shape as 026-NonHumanAddon's savings-aware defer to this
        # scenario (PR #105, decision D3): a Savings=0 prior claims nothing about the seat.
        #
        # NOT written as a savings-aware filter, and that is the point rather than an
        # oversight: all three of 020's SHARED_MAILBOX_RETAIN branches book Savings=0 by
        # construction, so a `Savings -gt 0` term on this tag could never fire -- a guard that
        # cannot fail. It is written as a removal, with the one shape that must STAY suppressed
        # carved out below by its own local predicate. (100-CopilotAdoption records the same
        # reasoning for ONBOARDING_WATCH.)
        #
        # Of the three terms LEFT below, only SHARED_MAILBOX is load-bearing for the shared-
        # mailbox population -- measured by mutation, not assumed. SHARED_MAILBOX_HOLD and
        # DISABLED_SHARED_MAILBOX are belt-and-braces here: both of 020's emitters gate on the
        # same ctx fields this scenario already gates on itself (IsLitigationHold at the hold
        # branch below, IsAccountEnabled above), so removing either term changes nothing today.
        # They stay because they are also the readable statement of intent, and because 020 is
        # free to widen those branches without this file noticing.
        if ($priorResults.ContainsKey('SHARED_MAILBOX') -or
            $priorResults.ContainsKey('SHARED_MAILBOX_HOLD') -or
            $priorResults.ContainsKey('DISABLED_SHARED_MAILBOX')) { return $null }

        # The THIRD SHARED_MAILBOX_RETAIN branch is the UNMEASURED one: 020 fires it when the
        # usage report carried no mailbox size at all, and its own text asks the reader to
        # establish the size and hold state first. Nothing is known there, so the "Plan 2 still
        # satisfies the requirement" reasoning above has no requirement to reason about and the
        # downgrade card stays suppressed. This has to be a LOCAL predicate mirroring 020's own
        # `$null -eq $mbSizeMB` gate -- all three retain branches share ONE tag, so the
        # unmeasured case cannot be separated from the two determinate ones by tag.
        if ($ctx.IsSharedMailbox -and $null -eq $ctx.MailboxSizeMB -and
            $priorResults.ContainsKey('SHARED_MAILBOX_RETAIN')) { return $null }

        # Alias-resolved premium-suite membership (deep-review DR-009, decision D1): the
        # old hardcoded literal list drifted from M365SkuData.json and never resolved a
        # no-Teams/EEA/HUB alias spelling (e.g. Microsoft_365_E3_(no_Teams),
        # O365_w/o_Teams_Bundle_M5) without its own separate literal. Get-PremiumSuiteSet
        # -IncludeBusinessFamily adds SPB/O365_BUSINESS_PREMIUM to the returned set
        # (the JSON premiumSuites list itself stays Enterprise-only -- it also feeds
        # Get-TenantFamilyInfo's classification and must never gain a Business
        # partnumber), and Test-IsPremiumSuite resolves a held SKU through
        # SkuData.PlanCapabilityAliases before testing membership.
        #
        # SPE_E3_RPA1 ("Microsoft 365 E3 -- Unattended License") is a genuine
        # E3-equivalent suite for non-human/RPA accounts -- Exchange Online (Plan 2),
        # SharePoint (Plan 2), Microsoft Teams, Intune, and Microsoft Entra ID P1 are all
        # bundled (Microsoft Learn licensing-service-plan-reference, verified
        # 2026-07-19). It is deliberately absent from the JSON premiumSuites list (out of
        # scope for this fix's JSON edits), so it is added here as an explicit extra --
        # this scenario is exactly where a non-human unattended-license holder belongs.
        #
        # Microsoft_365_E3_Extra_Features was DROPPED from the old list during this fix:
        # Microsoft Learn shows it is an ADD-ON only (Avatars for Teams, Bing Chat
        # Enterprise, Clipchamp, Microsoft Loop, Universal Print, Windows Autopatch --
        # verified 2026-07-19), with no Exchange/mailbox service plan of its own and no
        # price row in M365SkuPricing.csv. It does not entitle anything a non-human
        # account's mailbox could be downgraded FROM, so treating it as a "premium
        # suite" trigger was never correct.
        $premiumSet = Get-PremiumSuiteSet -SkuData $tenant.SkuData -IncludeBusinessFamily
        [void]$premiumSet.Add('SPE_E3_RPA1')
        $matchedPremium = @($ctx.SkuList | Where-Object { Test-IsPremiumSuite -Sku $_ -Set $premiumSet -SkuData $tenant.SkuData })
        if ($matchedPremium.Count -eq 0) { return $null }

        # (Lane D: the BF-097 leg-B Teams-Rooms-SKU hand-off block that lived here is
        # DELETED -- subsumed by the shared-mailbox-only entry gate above, which hands ALL
        # rooms/equipment to 160-RoomEquipment. Its lesson is folded into that gate's
        # comment: a hand-off predicate must never be wider than the receiver's accept
        # predicate.)

        $premiumNames = ($matchedPremium | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join "; "
        # Lane D: only shared mailboxes reach this point, so the type label is a constant.
        $nhType = "Shared Mailbox"
        $exo2Price = Get-SkuMonthlyPrice "EXCHANGEENTERPRISE"

        # A held SHARED mailbox returns $null here: 020 already renders its own
        # SHARED_MAILBOX_HOLD card for this population (via the priorResults defer above),
        # so a second card here would be redundant, not additive. (Lane D: the BF-014
        # room/equipment hold Review card that lived in this block moved to
        # 160-RoomEquipment's :225 branch along with the room population itself -- a room
        # on hold must never get unqualified removal advice, and 160 now owns that
        # obligation.)
        if ($ctx.IsLitigationHold) { return $null }

        # RC6 ord 12: MonthlyCost/AnnualCost are WHOLE-ACCOUNT aggregates (every held SKU),
        # so the savings figure below assumes ALL priced SKUs are replaced by the single EXO
        # P2 license -- not just the matched premium suite named in the sentence. This
        # whole-account semantics is load-bearing (026-NonHumanAddon defers to 025 on this
        # exact premise), so Savings itself must NOT be narrowed to a suite-only delta;
        # disclose the assumption in the text instead when other priced SKUs are present.
        #
        # Test-SkuIsAssessable (the class rule of 2026-10-12): a tenant-level or Dynamics 365 app licence is priced but is NOT in
        # MonthlyCost (Build-UserContext keeps both out), so the figure does not assume its removal and the sentence below must not
        # name it as part of the figure. It is said separately -- held, counted in spend, not assessed, not in this figure.
        $otherPricedSkus = @($ctx.SkuList | Where-Object { $_ -notin $matchedPremium -and (Test-SkuIsAssessable -Sku $_) -and (Get-SkuMonthlyPrice $_) -gt 0 })
        $otherSkuNote = if ($otherPricedSkus.Count -gt 0) {
            $otherNames = ($otherPricedSkus | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join '; '
            # "The savings figure", not "This figure" (S6 verify round): the disclosure now
            # PRECEDES the money sentence (money-last reorder), so a positional referent
            # pointed at the wrong sentence -- name the referent instead.
            " The savings figure assumes the account's other priced license(s) ($otherNames) are also removed, not just the premium suite."
        } else { "" }
        $otherSkuNote += Get-UnassessedLicenceClause -Ctx $ctx -PriorResults $priorResults

        # BF-096: when 020 has already established that this mailbox's license cannot simply be
        # removed, the downgrade is still live but the card must not read as a reclaim -- say
        # plainly that a license stays on the account. Gated on the tag (not on size/archive
        # fields directly) so the sentence can only appear beside a card 020 actually produced.
        #
        # D2 (owner read of a v0.9.207 card, 2026-09-03): the two cards on one row said the
        # same thing three times. 020's retain card ALREADY states the cause (under 50 GB
        # with an active in-place archive, or over 50 GB) and every license that satisfies
        # it, so restating either here was noise -- three statements of the archive fact and
        # two of the Plan 2 option across one row. What survives is ONLY what 020 cannot
        # know: WHICH option this card's figure is priced on, and that a license therefore
        # stays. The cause restatement goes with it -- $nhLicNeedClause025 below is dropped
        # on this shape (see $nhOption025), which is why the sentence here opens by pointing
        # at the retain assessment rather than re-deriving what it found.
        #
        # SIG-66's derivation survives for the ONE thing still keyed on the cause: 020's
        # archive arm names a cheaper second license and its over-50 arm does not. Read in
        # 020's own precedence (over-50 first: 020 returns on -ge 51200 before it ever reads
        # the archive), and the size-unknown retain shape cannot reach here at all -- the
        # $null carve-out above returns $null for it -- so the else arm IS the archive cause,
        # not a guess.
        $isRetain025 = $priorResults.ContainsKey('SHARED_MAILBOX_RETAIN')
        $retainNote025 = ""
        $retainCheaperClause025 = ""
        if ($isRetain025) {
            $retainOverFifty025 = ($ctx.MailboxSizeMB -ge 51200)
            if ($exo2Price -gt 0) {
                $retainNote025 = " The retain assessment on this row keeps a license on the mailbox, so consider Exchange Online Plan 2 ($([char]0x20AC)$($exo2Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo) as a switch rather than a reclaim."
            } else {
                # Structurally unreachable while EXCHANGEENTERPRISE is priced, but the
                # unpriced arm below still renders this note, and a switch sentence naming a
                # license with no price must say so rather than stay silent about it.
                $retainNote025 = " The retain assessment on this row keeps a license on the mailbox, so consider Exchange Online Plan 2 as a switch rather than a reclaim. No pricing data is available for Exchange Online Plan 2, so verify its cost before acting."
            }
            # 020's ARCHIVE arm names a SECOND sufficient license -- Exchange Online Plan 1
            # plus the Archiving add-on -- which prices below Plan 2, so the figure booked
            # here is the conservative one and the card must not read as though Plan 2 were
            # the only or the cheapest option. ONE clause with NO second price: the retain
            # card on the same row already carries both figures, and a second one here is
            # the restatement this fix removes. Its 020 twin worked the arithmetic out in
            # full (020:181-182, RC7 ordinal 10) -- the two together price at ~12% below
            # Plan 2, hence "slightly".
            #
            # PRICE-GUARDED, never asserted: "would save slightly more" is a price claim, so
            # it is made only when the price list actually supports it. 020's OVER-50 arm
            # names Plan 2 or an E3/E5 suite, both at or above Plan 2, so there is nothing
            # cheaper to name and the sentence is deliberately absent on that cause.
            #
            # BOOKING-GATED as well: the clause is held here and spliced only beside a
            # booked figure (see the splice after the Savings decision below).
            # Audit finding 37: Plan 1 carries no Exchange DLP right, so it is not named while the mailbox may need one.
            if (-not $retainOverFifty025 -and -not (Get-LoaExchangeDlpRemovalGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($ctx.SkuList) -StaysInUse).Blocked) {
                $exo1Price025 = Get-SkuMonthlyPrice "EXCHANGESTANDARD"
                $eoaPrice025  = Get-SkuMonthlyPrice "EXCHANGE_ARCHIVE"
                if ($exo1Price025 -gt 0 -and $eoaPrice025 -gt 0 -and ($exo1Price025 + $eoaPrice025) -lt $exo2Price) {
                    $retainCheaperClause025 = " The Plan 1 + Archiving combination that assessment names would save slightly more."
                }
            }
        }

        # SIG-66, main-arm half: "If a license is needed (>50 GB or archive)" is a
        # conditional the run can usually answer -- MailboxSizeMB against 020's own
        # -ge 51200 gate, and the two-field archive check (130's idiom). When neither
        # cause is established (measured clear, or size unmeasured), the conditional
        # stays verbatim: it is then a genuinely open question, not an answered one.
        #
        # D2: this clause is for the STANDALONE card only. On the retain shape it is the
        # restatement of a fact the sibling 020 card on the same row already states, so the
        # whole sentence it leads is dropped there ($nhOption025 below) and $retainNote025
        # carries the single Plan 2 price instead. Still computed unconditionally: it is a
        # cheap ternary chain and keeping one definition beats two branches of the same one.
        $nhSizeCause025    = ($ctx.MailboxSizeMB -ge 51200)
        $nhArchiveCause025 = ($ctx.HasArchiveMailbox -or $ctx.ArchiveStatus -eq 'Active')
        $nhLicNeedClause025 = if ($nhSizeCause025 -and $nhArchiveCause025) {
            "This mailbox is over 50 GB and has an active in-place archive, so a license is needed --"
        } elseif ($nhSizeCause025) {
            "This mailbox is over 50 GB, so a license is needed --"
        } elseif ($nhArchiveCause025) {
            "This mailbox has an active in-place archive, so a license is needed --"
        } else {
            "If a license is needed (>50 GB or archive),"
        }

        # PR S6 (assessment-text plan, Task 7) -- MONEY SENTENCE LAST, the same fix PR S4
        # applied to 145. M365-Heatmap.ps1's extractAmount only lifts a TRAILING
        # money sentence into the euro badge, and this card emitted its figure in the MIDDLE
        # with the whole-account disclosure, the SHARED_MAILBOX_RETAIN pair and the
        # unverified-hold note stacked after it. $moneyLine025 is now appended after every
        # note. (The label itself is untouched, and STILL does not chip: v0.9.159 taught the
        # renderers "Potential annual savings:", the label 16 sites across 15 right-sizing scenario files share -- this
        # card's "Potential savings: EUR<n>/yr" is a different spelling and matches no pattern,
        # since pattern 1 needs the EUR<a>/mo (EUR<b>/yr) pair. Ordering was the half PR S6
        # owned; whether this label should join the sixth pattern is a separate call.)
        $moneyLine025 = ""
        # D2: the lead is shape-independent; the option sentence is not. The LEADING SPACE
        # lives inside each option fragment rather than after the lead, so dropping the
        # sentence on the retain shape cannot leave a double space in front of
        # $otherSkuNote (which carries its own leading space). Both non-retain fragments are
        # byte-identical to the strings that shipped before D2 -- the non-retain card is
        # unchanged, and a test pins it against the pre-D2 text verbatim.
        $nhLead025 = "$nhType is holding a premium user suite ($premiumNames). Non-human accounts typically do not require productivity suites."
        $nhOptionUnpriced025 = if ($isRetain025) { "" } else { " $nhLicNeedClause025 consider switching to Exchange Online Plan 2 instead (no pricing data available for Exchange Online Plan 2 -- verify cost before acting)." }
        $nhOptionPriced025   = if ($isRetain025) { "" } else { " $nhLicNeedClause025 consider switching to Exchange Online Plan 2 ($([char]0x20AC)$($exo2Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo) instead." }
        # ADVERSARIAL PASS 2026-09-06 (the SOURCE side of the same price guard the arm below
        # applies to the TARGET, and the 190/275/250 source-AND-target-priced convention).
        # Get-SkuMonthlyPrice returns 0.00 for a partnumber with no row in M365SkuPricing.csv,
        # several real premium spellings have none -- SPE_E5_CALLINGMINUTES, the EEA no-Teams
        # with-Calling-Minutes E5, the EDU A3/A5 family, M365_E5_SUITE_COMPONENTS, and the HUB /
        # no-Audio-Conferencing / Unattended spellings. Those are EXAMPLES, not the whole set:
        # 13 partnumbers pass Test-IsPremiumSuite without a price row of their own.
        # On such a seat the suite contributes NOTHING to ctx.MonthlyCost, so the figure below
        # ((MonthlyCost - Plan 2) x 12) is the co-held ADD-ONS less Plan 2 -- measured EUR 26.88
        # on a seat whose standalone Entra ID P2 is worth EUR 109.68 to reclaim -- while the
        # stamp still names every priced licence, so the claim suppresses a LARGER honest
        # reclaim in 230/200/232. A missing price read as zero on the CLAIM side is the repo's
        # own unmeasured-is-not-zero rule inverted, so the booked arm requires a priced SOURCE
        # as well as a priced target: no price, no figure, no stamp, and none of
        # 070/125/200/230/232 is suppressed BY 025 there (070 claims the add-on first and 230
        # defers to that stamp, as designed).
        $pricedPremium025 = @($matchedPremium | Where-Object { (Get-SkuMonthlyPrice $_) -gt 0 })
        # THE MIXED CASE (Terra round 2, refuted as a money defect and accepted as a disclosure
        # gap): a priced suite BESIDE an unpriced one books the priced part, which is a lower
        # bound on the real figure, and the card must name the licence the figure leaves out --
        # the same mixed priced/unpriced-holder disclosure 030/040 carry (PR #199 FIX-4). The
        # ANY-priced predicate is deliberate, and the INVARIANT is what carries it rather than
        # any one price: every priced premium spelling this scenario matches costs more than
        # Exchange Online Plan 2's 6.90 (cheapest today 10.83/mo), so ONE priced suite already
        # puts every priced add-on inside the figure, and a stricter all-priced predicate would
        # delete a real saving (measured on the probe: 759.36 booked, the co-held P2's own
        # 109.68 inside it, and 230/200/232 standing down there is correct).
        $unpricedPremium025 = @($matchedPremium | Where-Object { (Get-SkuMonthlyPrice $_) -le 0 })
        $nhMixedExcl025 = ""
        if ($unpricedPremium025.Count -gt 0) {
            $nhExclNames025 = ($unpricedPremium025 | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join '; '
            $nhExclVerb025 = if ($unpricedPremium025.Count -eq 1) { 'has' } else { 'have' }
            $nhMixedExcl025 = " The savings figure also excludes $nhExclNames025, which $nhExclVerb025 no price in the current price list."
        }
        # Self-contained BY CONTRACT and not for style: both dashboards split a card into one
        # bullet per sentence, so a sentence that says "the suite named above" stands alone in
        # its own bullet naming nothing. It renders on the retain shape too -- the D2 carve-out
        # drops the Plan 2 RECOMMENDATION there because $retainNote025 already carries it, and
        # this sentence is a pricing-data fact about the held suite instead, which is the only
        # thing on a Savings-0 card that says why nothing was booked.
        $nhSrcUnpriced025 = " No price is listed for $premiumNames, so the saving from switching to Exchange Online Plan 2 cannot be quantified from the current price list -- verify cost before acting."
        # ---- COMPLIANCE NETTING (the follow-up PR #262 filed on this file) --------------
        # Exchange Online Plan 2's own suiteIncludes row is ['EXCHANGE_ARCHIVE'] and nothing
        # else: it carries NEITHER ATP_ENTERPRISE (Defender for Office 365 P1) NOR
        # AAD_PREMIUM (Microsoft Entra ID P1), while SPE_E3 / SPB and their alias spellings
        # carry both and Office 365 E3 carries the MDO half. So on an account that actually
        # depends on either capability, the switch this card proposes STRIPS it and the figure
        # has to carry what replacing it costs. 020 nets the MDO half for its own population
        # (020:166) and 080/190/255/260 net both for theirs; this file booked the gross delta.
        #
        # THE POPULATION IS PRECISE, and it is the one this scenario does NOT stand down on.
        # The defer above returns $null on SHARED_MAILBOX, the tag 020's own netted MDO branch
        # emits (under 50 GB, no active archive), so that shape never arrives here. What DOES
        # arrive is a mailbox 020 sent to a RETAIN branch -- over 50 GB, or an active in-place
        # archive -- that is ALSO in scope of something: 020 books 0 there, this card books
        # the whole delta, and nothing priced the protection the switch removes. Chained
        # 020 -> 025 tests pin all four shapes, including the two that must NOT net.
        #
        # House three-variable shape, per leg (Round-4 contracts, mirrored from 260:279):
        #   $addX = $inXScope -and $srcBundlesX -and -not $survivesX
        #
        # THE CA LEG EXISTS BECAUSE THIS POPULATION IS SIGN-IN ENABLED BY CONSTRUCTION. The
        # entry gate above returns $null on `-not $ctx.IsAccountEnabled` -- 010 owns disabled
        # shared mailboxes -- so every account that reaches this figure can sign in, and a
        # Conditional Access policy in its scope is enforced against it. (Microsoft creates a
        # shared mailbox's account with a system-generated password and leaves it active until
        # an admin blocks it, so enabled is the default state rather than an edge case.) A
        # premium suite bundles Entra ID P1 and Plan 2 does not, so the CA dependency is
        # exactly symmetric with the MDO one and is priced the same way. Do NOT re-derive this
        # leg away on the theory that a shared mailbox cannot sign in.
        $inMdoScope025 = [bool]($ctx.MdoCoverageNonBuiltIn -and $ctx.MdoSharedDomainOk)
        # IN SCOPE, MDO: 020's shared-mailbox idiom EXACTLY (020:164). MdoSharedDomainOk is
        # part of it -- without that conjunct a domain-scope-only heuristic hit would net a
        # replacement for coverage this mailbox may not have. MdoPolicyCoverage is deliberately
        # NOT parsed: nothing on this card counts policies, so the PR #147 class (the
        # orchestrator joins coverage with "; ", and a bare -split ';' leaves a leading space
        # on every token after the first) is avoided by not reading it at all. The CA read is
        # 260:201's idiom, and the same non-parsing rule applies to its "; "-joined list.
        $inCaScope025 = [bool]($ctx.CaPolicies -and $ctx.CaPolicies -ne '')
        # SOURCE SUPPLIES IT: the disabled-aware ctx.EffectiveSkuSet FIRST -- for the Entra ID P1 read its copy without Teams Rooms licences, see the exception below -- (cubic PR #181 P2 /
        # 050's BF-120 rule -- an admin-disabled service plan grants this user nothing, so the
        # switch takes nothing away and netting a replacement would UNDERSTATE the saving),
        # with the canonical-family row consulted ONLY for a matched suite whose HELD
        # spelling has no suiteIncludes row of its own (the rowless fallback, PR #181 /
        # BF-102: a rowless spelling must not read as "bundles nothing", while a held row that
        # says no still means no). Held before canonical is PR #153 rule (d): spellings
        # sharing a canonical base do not necessarily share its bundle.
        #
        # THE FALLBACK CARRIES THE SAME DISABLED-PLAN FILTER (fix round on this PR). Read
        # unfiltered it was the ONE operand that could re-admit a plan the tenant has
        # switched off -- the very thing the disabled-aware first operand exists to prevent.
        # The filter is FLAT because UserDisabledPlansMap is flat: no per-SKU attribution
        # (070:168), so it mirrors UserContext.psm1:611-618's own expansion filter exactly --
        # the plan is off somewhere on this account, and with nothing to attribute it to,
        # "supplied by nobody" is the reading that cannot invent a saving.
        #
        # REACHABLE, measured rather than assumed: the catalogue holds exactly ONE rowless
        # premium spelling whose canonical has a row of its own (M365_E5_SUITE_COMPONENTS ->
        # SPE_E5, which carries both tokens), and it has NO price row -- so on its own it
        # never reaches a figure at all, since ctx.AnnualCost is 0 and the entry gate returns
        # $null. It decides money on a MIXED stack: that spelling beside a PRICED matched
        # premium suite whose own row lacks the token. The direction was conservative (it
        # over-netted, so the saving was understated), which is why it was a MEDIUM.
        #
        # The fallback itself STAYS: dropping it reintroduces BF-102, where a rowless held
        # spelling reads as bundling nothing and the netting is skipped -- an OVERSTATEMENT,
        # the direction that matters more.
        #
        # ONE scriptblock for the two legs rather than 260's two parallel expressions: the
        # legs ask the identical question about different tokens, and a copy-paste pair is the
        # drift this repo has been consolidating out since BF-008.
        #
        # The held read is ACCOUNT-WIDE across the licences that count, and here that is the right
        # subject rather than a shortcut: this card's figure is (whole-account MonthlyCost - Plan 2)
        # x 12 and its stamp names every priced licence (see the FlaggedSkus block below), so what
        # the switch replaces IS the whole priced stack -- a standalone MDO P1, or the Entra ID P1
        # inside a co-held EMS, is lost to it just as a bundled plan would be. 260 reads its
        # single source suite instead because its claim is that one suite.
        #
        # ONE EXCEPTION, the Entra ID P1 read (2026-11-22, the follow-up to PR #419; owner ruling
        # 2026-11-21): a Teams Rooms licence is a DEVICE licence, and a shared mailbox is no room
        # device, so the P1 in a Rooms row (Pro and Premium name it) is not evidence that the mailbox
        # holds P1 -- the reading conjunct (B) applies below, where Test-ComplianceTokenSurvives skips
        # a Rooms licence. That read takes Helpers' Get-LoaPersonalEffectiveSkuSet, the account's own
        # set for an account holding no Rooms licence. Without it a mailbox whose suite has its OWN
        # Entra ID P1 plan switched off, beside a Rooms licence, read the Rooms licence as the source
        # and a replacement was netted for a P1 the switch does not take away (the unpriced Premium
        # stays on the account, and the P1 of the priced Pro is not the mailbox's), where the same
        # mailbox without the Rooms licence nets none. The Defender read keeps the account's own set:
        # no Teams Rooms row names ATP_ENTERPRISE (tests/RoomsWholeAccountReads.Tests.ps1 reads every
        # Teams Rooms row in the catalogue).
        $suiteMap025 = if ($tenant -and $tenant.SkuData -and $tenant.SkuData.SuiteIncludes) { $tenant.SkuData.SuiteIncludes } else { $null }
        # HOISTED above the scriptblock because it now has TWO consumers: the fallback leg
        # below and the survivor calls further down. One assignment, read twice -- computing
        # the same map lookup in two places is how the two reads drift apart.
        $disabledPlans025 = if ($tenant -and $tenant.ContainsKey('UserDisabledPlansMap') -and $tenant.UserDisabledPlansMap -and
                                $tenant.UserDisabledPlansMap.ContainsKey($ctx.UPN)) { $tenant.UserDisabledPlansMap[$ctx.UPN] } else { $null }
        $srcBundlesToken025 = {
            param([string]$Token, $HeldSet)
            return [bool](
                ($HeldSet -and $HeldSet.Contains($Token)) -or
                (($disabledPlans025 -notcontains $Token) -and
                 @($matchedPremium | Where-Object {
                    $heldRow025 = [bool]($suiteMap025 -and $suiteMap025.ContainsKey($_))
                    $fam025 = if ($suiteMap025) { Resolve-SkuCanonicalBase -Sku $_ -SkuData $tenant.SkuData } else { $_ }
                    (-not $heldRow025) -and $suiteMap025 -and $fam025 -and $fam025 -ne $_ -and
                        $suiteMap025.ContainsKey($fam025) -and (@($suiteMap025[$fam025]) -contains $Token)
                 }).Count -gt 0)
            )
        }
        # Each token names the set it reads: the Defender read is the account's own set, the Entra ID P1 read the set of the licences that cover the mailbox (the exception noted above the scriptblock).
        $personalSet025 = Get-LoaPersonalEffectiveSkuSet -Ctx $ctx -Tenant $tenant
        $srcBundlesMdo025 = & $srcBundlesToken025 'ATP_ENTERPRISE' $ctx.EffectiveSkuSet
        $srcBundlesCa025  = & $srcBundlesToken025 'AAD_PREMIUM' $personalSet025
        # NOTHING ELSE SUPPLIES IT AFTERWARDS. The pool is the licences that STAY: every priced
        # licence sits inside this card's own figure and stamp, so it cannot also be the
        # survivor that releases a netting -- counting one would raise the saving for a licence
        # the same card assumes gone. Every MATCHED premium suite comes out too, priced or not:
        # the card proposes replacing all of them. Prior-claimed SKUs come out as well, since a
        # licence an earlier card already books for removal is no survivor either (the round-4
        # PR 3 verify-agent HIGH). ASSIGN then filter -- piping Get-PriorClaimedSkus nests the
        # leading-comma array (PR #165 contract).
        #
        # -RemovedSku is deliberately EMPTY: the helper drops ONE occurrence of ONE SKU, which
        # cannot express a whole-priced-stack replacement, so the pool is pre-filtered to what
        # survives and there is nothing left for it to drop.
        #
        # WHY THIS IS NOT DEAD CODE, stated as a measurement rather than a hope: all 9
        # non-premium SKUs that supply ATP_ENTERPRISE through this helper today
        # (ATP_ENTERPRISE and THREAT_INTELLIGENCE themselves, DEFENDER_SUITE_FLW,
        # SPE_F5_SEC, SPE_F5_SECCOMP, IDENTITY_THREAT_PROTECTION,
        # IDENTITY_THREAT_PROTECTION_FOR_EMS_E5, M365_DEFENDER_SUITE_BUSINESS,
        # M365_SECURITY_COMPLIANCE_FOR_FLW) carry a price row, as do the Entra-side suppliers,
        # so no seat on the SHIPPED price list releases a netting. The price list is DATA (PR
        # #207: pricing one SKU moved real behaviour and blinded three tests), and an unpriced
        # supplier falls OUTSIDE this card's claim -- neither in MonthlyCost nor in the stamp
        # -- where it genuinely does survive the switch and this term decides the figure.
        # Pinned synthetically for that reason, exactly as 260's own canonical fallback is.
        $claimedSkus025  = Get-PriorClaimedSkus -PriorResults $priorResults
        # A licence the audit counts aside (Test-SkuIsAssessable is false) is outside the claim for the same reason an unpriced one is:
        # neither is in MonthlyCost nor in the stamp below, and either genuinely survives the switch.
        $survivorPool025 = @($ctx.SkuList | Where-Object {
            $_ -notin $claimedSkus025 -and $_ -notin $matchedPremium -and ((Get-SkuMonthlyPrice $_) -le 0 -or -not (Test-SkuIsAssessable -Sku $_))
        })
        # 2026-10-03: per licence where the inventory says which licence has a plan off. The
        # source read above is EffectiveSkuSet, built per licence, so a plan switched off on a
        # replaced licence and live on a survivor leaves the token there; read flat, that survivor
        # would supply nothing and the switch would be charged a replacement it never needs.
        $licenseOff025 = Get-LoaUserLicenseOffEntry -Ctx $ctx -Tenant $tenant
        $survivesMdo025 = Test-ComplianceTokenSurvives -SkuList $survivorPool025 -RemovedSku '' -Token 'ATP_ENTERPRISE' -SkuData $tenant.SkuData -DisabledPlans $disabledPlans025 -LicenseOffTokens $licenseOff025
        $survivesCa025  = Test-ComplianceTokenSurvives -SkuList $survivorPool025 -RemovedSku '' -Token 'AAD_PREMIUM'    -SkuData $tenant.SkuData -DisabledPlans $disabledPlans025 -LicenseOffTokens $licenseOff025
        $addMdo025 = $inMdoScope025 -and $srcBundlesMdo025 -and -not $survivesMdo025
        $addCa025  = $inCaScope025  -and $srcBundlesCa025  -and -not $survivesCa025
        # THE PRECAUTIONS, one per leg, because each rests on a flag that reads FALSE FOR
        # EVERY USER when its stage did not run: ctx.MdoCoverageNonBuiltIn when the MDO
        # policy collection failed, and ctx.CaPolicies when the CA fetch did. An unevaluated
        # check is indistinguishable from a confirmed clear, so net the same add-on as a
        # stated PRECAUTION instead of silently booking the gross delta. An absent key reads
        # TRUE (020:195's back-compat idiom), so every pre-existing run and fixture stays
        # byte-identical.
        #
        # THE MDO PRECAUTION IS 080's SHAPE (owner decision of 2026-08-17 recorded at
        # 260:210). THE CA PRECAUTION IS NEW HERE, and the earlier claim that "255/260/200
        # all hedge on CaDataLoaded for exactly this reason" overstated the precedent --
        # verified against those files in the fix round on this PR. They read that flag to
        # keep their TEXT honest and nothing more: 260:373, 255:646 and 080:531 each build a
        # prose note from it, while the only replacement 260 actually nets on an unevaluated
        # stage is the MDO one (260:286 passes `$addMdo -or $mdoPrecaution260`, and its CA
        # argument stays the measured `$addCa`). So this file introduces the codebase's first
        # CA-precaution NETTING rather than mirroring an existing one.
        #
        # IT STAYS, and the reason is this repo's own unmeasured-input rule rather than any
        # sibling: on a failed CA fetch a premium suite's bundled Entra ID P1 is a dependency
        # this run cannot see, and booking the gross delta there OVERSTATES the saving. Do
        # not "align" this file back to the siblings by deleting the leg. That the siblings
        # hedge only in prose is a filed follow-up on them, NOT a claim that they are broken
        # -- their own populations and figures are a separate call.
        $mdoChecked025 = if ($tenant -and $tenant.ContainsKey('MdoCoverageChecked')) { [bool]$tenant.MdoCoverageChecked } else { $true }
        $caCause025 = Get-LoaCaPrecautionCause -Ctx $ctx -Tenant $tenant
        # Audit finding 07: a role-based policy scope that is unknown for this account is unmeasured too, so the same precaution applies (the measured
        # leg, where the account is confirmed for a policy, still wins: the two never stack).
        $caLoaded025 = -not ($caCause025.ListFailed -or $caCause025.RoleUnresolved)
        $mdoPrecaution025 = ((-not $mdoChecked025) -and $srcBundlesMdo025 -and -not $survivesMdo025)
        $caPrecaution025  = ((-not $caLoaded025)   -and $srcBundlesCa025  -and -not $survivesCa025)
        # TWO helper calls, so the measured and precautionary amounts stay separable and can
        # never STACK: the `-and -not $addX` terms make the second call's legs the complement
        # of the first's, so the two amounts are disjoint and simply add. (260 keeps a
        # measured-and-total pair instead; it has one precaution, this file has one per leg and
        # needs each amount on its own to narrate the right basis.) Priced through the shared
        # helper and never a local Get-SkuMonthlyPrice -- it owns the price AND the dependency
        # label (RC5), which is how 255's historical wrong-product drift was closed.
        $netMeasured025   = Get-ComplianceNettingAddon -AddCaLeg $addCa025 -AddMdoLeg $addMdo025
        $netPrecaution025 = Get-ComplianceNettingAddon -AddCaLeg ($caPrecaution025 -and -not $addCa025) -AddMdoLeg ($mdoPrecaution025 -and -not $addMdo025)
        $compAddon025     = $netMeasured025.MonthlyAddon + $netPrecaution025.MonthlyAddon
        # Narration follows the amount ACTUALLY netted, never the branch alone (050's BF-102 /
        # 080's BF-135 rule): an unpriced replacement row moves no money, and narrating a
        # netting that changed no figure is the same class of false statement the netting
        # exists to avoid. ONE sentence per basis, each capitalised -- both dashboards split
        # prose into bullets on (?<=[.!?])\s+(?=[A-Z0-9]) -- and the only NEW fact either
        # carries is what the switch removes and what replacing it costs. 020's retain card on
        # the same row states the cause and the licences that satisfy it, and restating either
        # was the D2 defect this file already paid for once.
        #
        # The dependency names come from the helper (DepParts, CA-then-MDO order). The
        # precaution sentence names the CHECKS that did not run instead, which is a fact about
        # this run's data rather than about a product -- the same split 260 makes.
        $compNetNote025 = ""
        if ($netMeasured025.MonthlyAddon -gt 0) {
            $compPron025 = if ($netMeasured025.DepParts.Count -gt 1) { 'them' } else { 'it' }
            $compNetNote025 += " Exchange Online Plan 2 does not include $($netMeasured025.DepParts -join ' and '), so replacing $compPron025 costs $([char]0x20AC)$($netMeasured025.MonthlyAddon.ToString('N2', [cultureinfo]::InvariantCulture))/mo, netted out of the figure below."
        }
        if ($netPrecaution025.MonthlyAddon -gt 0) {
            $precChecks025 = [System.Collections.Generic.List[string]]::new()
            if ($caPrecaution025  -and -not $addCa025)  { [void]$precChecks025.Add($(if ($caCause025.RoleUnresolved) { 'The Conditional Access scope of this account' } else { 'Conditional Access policies' })) }
            if ($mdoPrecaution025 -and -not $addMdo025) { [void]$precChecks025.Add('Defender for Office 365 coverage') }
            $compNetNote025 += " $($precChecks025 -join ' and ') could not be evaluated this run, so the replacement cost ($([char]0x20AC)$($netPrecaution025.MonthlyAddon.ToString('N2', [cultureinfo]::InvariantCulture))/mo) is netted out as a precaution rather than on confirmed scope."
        }
        $rec = [Recommendation]::new()
        $reviewScope025 = $null
        # A priced Defender leg alone cannot establish that P1 has a price.
        $p1Price025 = (Get-ComplianceNettingAddon -AddCaLeg $true -AddMdoLeg $false).MonthlyAddon
        if ($ctx.CaScopeEvidence -and $srcBundlesCa025 -and -not $survivesCa025) {
            $general025 = (Get-LoaCaEvidenceView $ctx).General
            $rec.Metadata.CaScopeNote = $general025.Note
            $rec.Metadata.CaReplacement = ($addCa025 -or $caPrecaution025) -and $p1Price025 -gt 0
        }
        if ($exo2Price -le 0) {
            # Get-SkuMonthlyPrice returns 0.00 for a SKU missing from M365SkuPricing.csv --
            # without this guard, the savings calc below would treat the target as free and
            # inflate savings to the full annual cost (matches 160-RoomEquipment's pattern).
            $rec.Text = "$nhLead025$nhOptionUnpriced025"
            $rec.Savings = 0
            $rec.Confidence = 'Review'
        } elseif ($pricedPremium025.Count -eq 0) {
            # The unpriced-SOURCE arm. $moneyLine025 is deliberately left EMPTY -- a
            # "Potential savings" line on a Savings-0 card is the zero-fork voice defect, and
            # the option sentence keeps its own D2 carve-out while the pricing fact always
            # renders. No FlaggedSkus either: the existing `if ($rec.Savings -gt 0)` gate below
            # is what withholds the stamp, so this arm needs no separate suppression.
            $rec.Text = "$nhLead025$nhOptionPriced025$nhSrcUnpriced025"
            $rec.Savings = 0
            $rec.Confidence = 'Review'
        } else {
            # The netted figure. [math]::Max with a typed [decimal] 0 keeps the decimal
            # overload (020:184's note: a bare int 0 lets the .NET binder pick
            # Math.Max(int, int) and truncate to a whole euro) and gives the netting a
            # floor, so a replacement that costs more than the switch saves lands on the
            # zero arm below with its own wording instead of a negative figure.
            $nhSavingsAnnual = [math]::Max([decimal]0, [math]::Round(($ctx.MonthlyCost - $exo2Price - $compAddon025) * 12, 2))
            # An unread inclusion has no legacy credit. An exclusion that
            # still carries a credit, a failed list or an unresolved role
            # has already been priced above. Use the mapped token array.
            $openInclusion025 = $caCause025.Cause -eq 'Inclusion' -and -not $inCaScope025 -and
                $srcBundlesCa025 -and -not $survivesCa025
            if ($openInclusion025 -and $nhSavingsAnnual -gt 0) {
                $remaining025 = [math]::Round(($ctx.MonthlyCost - $exo2Price - $compAddon025 - $p1Price025) * 12, 2)
                # O3 keeps the booked route and its claims if P1 would exhaust it.
                if ($p1Price025 -gt 0 -and $remaining025 -gt 0) {
                    $nhSavingsAnnual = $remaining025
                    $rec.Metadata.CaReplacement = $true
                    $compNetNote025 += Get-LoaP1AllowanceSentence -MonthlyPrice $p1Price025
                }
            }
            if ($nhSavingsAnnual -gt 0) {
                # $nhMixedExcl025 renders HERE and only here: the two zero arms say their own
                # thing ($nhSrcUnpriced025 covers the all-unpriced case), and rendering both
                # would state the exclusion twice on one card.
                $rec.Text = "$nhLead025$nhOptionPriced025$otherSkuNote$nhMixedExcl025"
                $moneyLine025 = " Potential savings: $([char]0x20AC)$($nhSavingsAnnual.ToString('N2', [cultureinfo]::InvariantCulture))/yr."
                $rec.Savings = $nhSavingsAnnual
            } else {
                $rec.Text = "$nhLead025$nhOptionPriced025"
                $rec.Savings = 0
            }
            $rec.Confidence = 'High'
        }
        $rec.Text += $retainNote025
        # "would save slightly more" is booking voice, so it renders ONLY beside a booked
        # figure. On any zero arm above the switch itself saves nothing, and a cheaper second
        # license cannot "save more" than nothing -- the clause stays off those cards
        # (CodeRabbit, PR #252). THREE arms reach it now: an unpriced Plan 2 target, an
        # unpriced premium SOURCE (2026-09-06 -- that one no longer needs MonthlyCost to sit
        # under the Plan 2 price, it fires on the missing source price alone), and a
        # non-positive whole-account delta.
        if ($rec.Savings -gt 0) { $rec.Text += $retainCheaperClause025 }
        # BF-014 (code-review follow-up: the comment previously here overclaimed parity
        # with 081/255/190's hedge, which ZEROES Savings -- that shape fits an F1/F3/E1
        # target with no hold rights at all. This scenario's target, Exchange Online
        # Plan 2, is itself the SKU 010/020 name as hold-preserving -- an unverified hold
        # does not threaten THIS downgrade's premise the way it threatens theirs. Money-
        # preserving demotion-only, matching Get-HoldDisclosure's contract (050/010)
        # instead: on an EXO-unverified run the hold question is genuinely unknown -- the
        # SHARED_MAILBOX_HOLD defer above never fires because 020's hold branch needs the
        # very EXO data that was not collected -- so Confidence demotes to Review, but
        # Savings stays. (Lane D: 160-RoomEquipment carries the same reasoning for the
        # room population's new booking arm.)
        if ($rec.Confidence -eq 'High' -and -not ((Test-ExoDataVerified -Tenant $tenant -Ctx $ctx) -or (Test-HoldQuestionAnswered -Ctx $ctx))) {
            $rec.Text += " Hold status could not be verified this run (Exchange Online mailbox data is not available for this account) -- confirm no hold or retention policy applies before downgrading."
            $rec.Confidence = 'Review'
        }
        # The compliance-netting sentences and their Confidence call live HERE, after the hold
        # block above, for two reasons. (1) A demotion set before that block would fail its
        # `-eq 'High'` test and silently swallow the hold hedge -- the note matters most on
        # exactly the runs where a hold could not be read. (2) They render only beside a
        # BOOKED figure: they say the replacement cost is netted out of the figure below, and
        # on any zero arm there is no figure to net it out of. The zero arms keep their own
        # wording, unchanged (the zero-fork voice rule: a card booking nothing must not carry
        # a sentence that reads as though it booked something).
        #
        # CONFIDENCE IS A SPLIT, not the siblings' blanket demote, and the split follows this
        # repo's own definition of the field. 080/190/255/260 demote when they net; each of
        # those cards starts at Medium on a USAGE inference ("web/mobile-only", "no managed
        # devices"), and 260's BF-140 pin states the principle precisely: a figure resting on
        # an ASSUMED dependency is weaker evidence than one resting on an observed one.
        #   * MEASURED legs -> High STAYS. Confidence is EVIDENCE STRENGTH (PR #129, where the
        #     Copilot mailbox note deliberately did not demote: a note changes what to
        #     conclude, not how well it is known). The evidence here is a licensing fact --
        #     this is a shared mailbox holding a premium suite -- plus OBSERVED policy scope
        #     and a disabled-plan-aware entitlement read. The netting makes the figure more
        #     accurate; it weakens nothing. This file already reserves demotion for the one
        #     genuinely unknown input it has, the unverifiable hold (BF-014 above).
        #   * A PRECAUTIONARY leg -> Review. There the dependency is assumed rather than seen,
        #     which is exactly 260's BF-140 case, and the card says so in its own sentence.
        if ($rec.Savings -gt 0) {
            $rec.Text += $compNetNote025
            # Missing prices or an unresolved hold already require independent review.
            if ($null -ne $ReviewFacts -and $rec.Confidence -eq 'High' -and
                $caLoaded025 -and !$mdoPrecaution025 -and
                $rec.Metadata.CaScopeNote -and $general025.State -eq 'Unknown') {
                $reviewScope025 = $general025
            }
            if (($netPrecaution025.MonthlyAddon -gt 0 -or $openInclusion025) -and $rec.Confidence -eq 'High') { $rec.Confidence = 'Review' }
        }
        # LAST, after every note -- see the $moneyLine025 comment above.
        $rec.Text += $moneyLine025
        $rec.Tier = 2
        # BF-134 producer stamp (batch-B class (b)), with a WIDER subject than its siblings and
        # deliberately so: the figure this scenario books is (whole-account MonthlyCost minus
        # Exchange Online Plan 2) x 12 -- the RC6 ord-12 semantics documented at :148-153 and
        # the very premise 026-NonHumanAddon defers to -- so the claim consumes EVERY priced
        # licence on the account, not just the premium suite named in the sentence. Naming
        # only the suite would let a consumer book a second claim on a co-held add-on whose
        # euros are already inside this figure (and whose removal this card's own disclosure
        # sentence at :155-158 states it assumes).
        #
        # Unpriced SKUs are excluded: they contribute nothing to MonthlyCost, so the figure
        # consumes nothing of theirs and claiming them would suppress a later scenario's
        # finding for free. Same Get-SkuMonthlyPrice filter 160-RoomEquipment:93 uses.
        #
        # Placed AFTER the demotion block above on purpose: that path is money-PRESERVING
        # (Confidence High -> Review, Savings untouched -- see the BF-014 note there), so it is
        # still a claim and must still stamp. The gate is the figure itself, which covers all
        # three zero arms -- the unpriced EXO Plan 2 target, the unpriced premium SOURCE, and a
        # non-positive whole-account delta.
        if ($rec.Savings -gt 0) {
            # Only licences the figure contains: a tenant-level or Dynamics 365 app licence is priced and is not in MonthlyCost, so
            # claiming it would suppress (and, in 125's netting, shrink) a figure on euros this one never held.
            $rec.Metadata.FlaggedSkus = [string[]]@($ctx.SkuList | Where-Object { (Test-SkuIsAssessable -Sku $_) -and (Get-SkuMonthlyPrice $_) -gt 0 })
        }
        # Audit finding 32: Exchange Online Plan 2 alone ends a telephone service on this account. It keeps the Exchange DLP right.
        # The retain note is left out of a held card: it names that plan and its price.
        $phone025 = Get-LoaTeamsPhoneGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($ctx.SkuList)
        if ($phone025.Blocked) {
            Set-LoaRemovalHold -Rec $rec -Gate (Join-LoaRemovalGate -Dlp @{ Blocked = $false; Note = '' } -Phone $phone025) -RemovedSkus @($ctx.SkuList) `
                -Lead $nhLead025.TrimEnd() -Proposal 'A move to Exchange Online Plan 2'
        }
        # A measured exclusion gets its Review from the final CaScopeNote
        # pass in Invoke-Scenarios. Telephone checks take precedence here.
        if ($reviewScope025 -and !$phone025.Blocked -and $phone025.State -ne 'Quiet') {
            $ReviewFacts[$rec] = @{ CaEntry=$reviewScope025; CaDimension='General'; CaReason='Replacement' }
        }
        return $rec
    }
}
