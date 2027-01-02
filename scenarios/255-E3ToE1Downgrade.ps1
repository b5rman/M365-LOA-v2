# 255-E3ToE1Downgrade.ps1 - E3 user with web/mobile only + small mailbox -> E1 candidate
# Matrix: E3 = M365 Apps Enterprise + EXO Plan 2 (100GB) + SPO Plan 2; E1 = web only + EXO Plan 1 (50GB) + SPO Plan 1
@{
    Tag = 'E3_TO_E1'; Category = 'E3 to E1 Review'; Tier = 2; Confidence = 'Medium'; Priority = 255
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null }
        if ($ctx.IsAdmin -and -not $ctx.IsLowPrivAdmin) { return $null }
        # Audit finding 07: a high-privilege role whose holders are not all known could apply to this account (a low-privilege admin included), so
        # nothing shows the account may take this change. An unread low-privilege role alone does not stop it.
        if (Test-LoaAdminStatusUnresolved -Ctx $ctx -HighPrivilegeOnly) { return $null }

        # Only E3 suites (not E5)
        # BF-024: the 3-literal list missed every modern spelling -- no-Teams M365/O365 E3,
        # the HUB M3 variants, and the EDU A3 SKUs. Driven from SkuData.E3Suites, the
        # catalogue's own list, which is the single source of truth 256 also reads.
        #
        # NO alias hop here, deliberately, and this is a MEASURED decision rather than an
        # omission: every one of the 9 spellings that PlanCapabilityAliases resolves to
        # SPE_E3 or ENTERPRISEPACK is ALREADY a member of E3Suites, so a
        # Resolve-SkuCanonicalBase call could never change the outcome. A first draft of this
        # fix included one; mutating it away broke no test, which is what unfalsifiable code
        # looks like. If a future spelling is ever added to the alias map WITHOUT being added
        # to E3Suites, add it to E3Suites -- that list is what 255 and 256 must agree on.
        # (Contrast 265/270/271 in this same batch, whose lists are hardcoded literals the
        # alias map genuinely extends -- their hops are mutation-verified live.)
        #
        # The Unattended_License variant stays EXCLUDED: unattended Apps automation is
        # invisible to the activity reports this scenario reasons about, so a "web/mobile
        # only" reading of it is unreliable. Same permanent exclusion PR #96 applied to
        # 256-ExoOnlyDowngrade's own e3Suites copy -- keep the two in agreement.
        $e3Suites = @(
            if ($tenant -and $tenant.SkuData -and $tenant.SkuData.E3Suites) { $tenant.SkuData.E3Suites }
            else { @('SPE_E3','MICROSOFT365_E3','ENTERPRISEPACK') }
        ) | Where-Object { $_ -notmatch 'Unattended_License' }
        # Register item 38 (owner decision 2026-12-30): the pick is the first E3 that 070 has NOT put forward, so the card no longer depends on the order of the license list.
        $userE3 = $ctx.SkuList | Where-Object { $_ -in $e3Suites -and -not (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE', 'DUPLICATE_REVIEW') -Sku $_) } | Select-Object -First 1
        if (-not $userE3) { return $null }

        # PR #49 family defer, closing the gap the Round-4 PR 1 review found: 255 was the
        # only E3->E1 owner without it (190:195 and 256's candidate filter both carry it).
        # A prior 070 DUPLICATE/DUPLICATE_REVIEW claim on this exact E3 already books its
        # FULL cost as redundant-SKU savings -- booking a downgrade delta for the same
        # licence beside it over-sums and contradicts (070 says the licence is removable,
        # this card would say downgrade it). Since register item 38 the claim is read in the pick above: with every held E3
        # claimed there is no pick and the card returns there.

        # Must use web/mobile only (no desktop apps)
        if ($ctx.UsesDesktop) { return $null }

        # Mailbox must be under 50 GB (E1 limit)
        if ($null -ne $ctx.MailboxSizeMB -and $ctx.MailboxSizeMB -ge 50000) { return $null }

        # No active archive (E1 has limited archive). Two-field check (self-review, RC2):
        # HasArchiveMailbox (mailbox-usage report) and ArchiveStatus (EXO-sourced) are
        # independently populated -- checking only ArchiveStatus could miss a real archive
        # the non-EXO field already confirms (matches 050-NoActivity/130-LegacyServiceAccount's
        # own two-field check, added in the RC3 batch's CodeRabbit round for this exact file
        # family but missed here and in 190-Arbitrage's twin branch).
        if ($ctx.HasArchiveMailbox -or $ctx.ArchiveStatus -eq 'Active') { return $null }

        # RC3 (twin of 190-Arbitrage's identical E3_TO_E1 guard): E1 (STANDARDPACK) carries
        # no EXCHANGEENTERPRISE/EXCHANGE_ARCHIVE entitlement, which is what authorizes
        # Litigation/In-Place Hold -- downgrading a hold-bound mailbox to E1 would break the
        # hold. This scenario only defers when E3_TO_E1 already fired (see below), so a
        # hold-bound user 190 suppresses would otherwise reach this branch unguarded.
        if ($ctx.IsLitigationHold) { return $null }

        # Suppress if already flagged for Tier 1 removal or arbitrage.
        # E3_TO_BP: 190-Arbitrage's E3->Business Premium path includes TeamsUsesDesktop in
        # its desktop test while this scenario checks only UsesDesktop -- without this
        # suppression a Teams-desktop-only user would get contradictory downgrade targets
        # (BP from 190 AND E1 from here). DORMANT_ADMIN/AUTOMATION_ACCOUNT: 040 emits these
        # sub-tags INSTEAD of DORMANT, so checking DORMANT alone misses them (265 already
        # lists both).
        #
        # These terms stay PRESENCE-based deliberately: a Tier-1 removal claims the whole
        # seat at any savings level, and 190's two legs are contradictory-advice cases whose
        # producers stamp nothing this scenario could match on.
        #
        # SHARED_MBX_CANDIDATE joins the chain via Test-SharedMbxConversionClaimed
        # (2026-09-03 same-seat sweep, the widest pair the matrix found -- 84 synthetic
        # seats): 040/030 emit that tag INSTEAD OF the DORMANT / NEVER_SIGNED_IN parents
        # listed above, so a receive-only E3 mailbox already booked for conversion to an
        # unlicensed shared mailbox was ALSO offered this E1 downgrade. The helper
        # is used with its SAVINGS-AWARE default, not presence-based: a BLOCKED candidate keeps
        # the licence, and a HEDGED one (the PSTN-unmeasured arm) books nothing while this
        # E1 downgrade stays a safe alternative -- it keeps the phone licence the hedge is
        # about. A BOOKED conversion takes the licence this card would downgrade, and one held over recent
        # Copilot use puts the account under review (audit finding 31): both silence this card.
        if ($priorResults.ContainsKey('DORMANT') -or
            $priorResults.ContainsKey('DORMANT_ADMIN') -or $priorResults.ContainsKey('AUTOMATION_ACCOUNT') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $priorResults.ContainsKey('NEVER_SIGNED_IN') -or $priorResults.ContainsKey('ONBOARDING_WATCH') -or
            (Test-SharedMbxConversionClaimed $priorResults) -or
            $priorResults.ContainsKey('E3_TO_BP') -or
            $priorResults.ContainsKey('E3_TO_E1')) { return $null }

        # GUEST_REVIEW (2026-09-03 same-seat sweep, 28 measured seats -- the widest guest
        # pair): 125-GuestReview books the guest's residual whole stack, and at Priority 125
        # it runs BEFORE this scenario, so its Get-PriorClaimedSkus netting cannot see this
        # card's claim and it emits no tag the chain above sees. This pair only became visible in
        # the same sweep, because 050-NoActivity used to fire NO_ACTIVITY on an inactive
        # licensed guest and suppress this file through the chain above; 125 owns those
        # seats now, so the defer has to be explicit.
        #
        # SAVINGS-AWARE (class-(a) rule): 125's free-SKU and unpriced-dependency arms book
        # Savings 0 -- the second because it could not quantify the alternative stack -- and
        # there this measured E1 downgrade is a real, live option.
        if ($priorResults.ContainsKey('GUEST_REVIEW') -and
            (@($priorResults['GUEST_REVIEW'] | Where-Object { $_.Savings -gt 0 }).Count -gt 0)) { return $null }
        # LEGACY_SERVICE (2026-10-02, the opposite-Exchange-routes follow-up; 108 measured seats):
        # 130 books this whole stack against one Exchange plan, so the E3 -> E1 delta beside it
        # books euros that replacement already counts -- an E3 + Entra ID P1 POP3 account read
        # 365.88 + 226.56, capped at its 407.88 cost. Savings-aware.
        if (Test-LegacyServiceReplacementBooked $priorResults) { return $null }
        # FORWARDING_MAILBOX (2026-10-05, the downgrades beside the forward-only reclaim): 135's Mail
        # Contact conversion frees this whole stack, so the E3 -> E1 delta beside it books euros the
        # conversion already counts. Savings-aware.
        if (Test-ForwardingReclaimBooked $priorResults) { return $null }

        # BF-156 -- the frontline defer, lifted out of the presence chain above. It carried
        # both of the defects this batch exists for.
        #
        # FRONTLINE_BLOCKED IS DROPPED OUTRIGHT rather than made savings-aware. All TEN of
        # 080-FrontlinePipeline's emissions of it (080:190, 214, 250, 381, 405, 427, 483,
        # 508, 546, 652) book Savings = 0, sit at Review, and every one KEEPS the source
        # suite -- the tag means "this seat is NOT a viable F-series candidate", which
        # neither claims euros nor makes an E1 downgrade void. A `Savings -gt 0` filter over
        # a tag that is 0 by construction is the guard-that-cannot-fail this repo bans, so
        # removal is the honest form. 190-Arbitrage ships the SAME Office 365 E1 target and
        # made exactly this call in BF-138 (190:209-214); applying a different rule here
        # would leave the two E1 scenarios disagreeing about identical evidence. Of the ten
        # sites only :427 (multiple desktop Office activations) carries a fact an E1 target
        # would care about, and this scenario reads no activations data at all -- as 190
        # does not either. That residue is filed as its own follow-up covering both files
        # together rather than patched into one of them.
        #
        # FRONTLINE / FRONTLINE_RESCUE stay, SAVINGS-AWARE and SKU-PRECISE against $userE3
        # (resolved at :36, above this guard -- no move needed). 080 emits at most one rec
        # about its OWN first premium suite that 070 has not put forward, and both E5 and E3 spellings are
        # premium-suite members, so on an SPE_E5 + SPE_E3 co-hold the two scans land on
        # different seats and a claim on the E5 must not delete this E3's downgrade. That
        # shape matters here specifically: 190's own E1 leg is ENTERPRISEPACK-only, so on
        # the modern M365 E3 spellings this scenario is the sole owner of the finding and
        # its deletion was unrecovered. Idiom copied verbatim from 190:218-225.
        #
        # FRONTLINE_RESCUE is kept for shape-consistency with 090/190/250's frontline
        # guards, not for live cover: 080 emits RESCUE only inside its archive branch and
        # :51 above returns null on the same predicate, so the two cannot co-occur today.
        $frontlineClaimedSkus255 = @()
        foreach ($frontKey255 in @('FRONTLINE', 'FRONTLINE_RESCUE')) {
            if ($priorResults.ContainsKey($frontKey255)) {
                $frontlineClaimedSkus255 += @($priorResults[$frontKey255] | Where-Object { $_.Savings -gt 0 } |
                    ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus')) { $_.Metadata.FlaggedSkus } })
            }
        }
        if ($frontlineClaimedSkus255 -contains $userE3) { return $null }
        # Seat sweep of register item 38 (2027-01-01): where a frontline card prices a suite that 070 removes as a duplicate (Office 365 E3 beside
        # Microsoft 365 E3), the frontline plan is proposed for the person, and a move of the suite that stays to Office 365 E1 beside it proposes a second, different plan for
        # the same person: with 070's card the three amounts passed the account's whole cost, and the row was held at that cost. This card stands down there, as it did before item 38 moved its pick. Savings-aware (the list above
        # holds booked cards only) and limited to a frontline card on a license 070 put forward: a frontline card on another suite leaves this one to its own rules.
        # Since register item 70 080 no longer picks such a suite, so no card of today reaches this line: it stays for a frontline card that would.
        if (@($frontlineClaimedSkus255 | Where-Object { Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE', 'DUPLICATE_REVIEW') -Sku $_ }).Count -gt 0) { return $null }

        # BF-160 -- 085-SuiteInversion (Priority 85, runs first) recommends UPGRADING this E3
        # plus its paid add-ons to E5, which is the opposite advice to a downgrade-to-E1. The
        # deference is right in principle; the two tags it was written over are not the same
        # thing, and lumping them together deleted a great deal of live money.
        #
        # E5_CONSOLIDATION IS DROPPED. 085 emits it on both of its non-booking exits (085:242
        # unpriced, 085:291 "not cheaper"), always at Savings = 0 and NEVER stamped -- so a
        # savings-aware or SKU-precise form of the term could never fire, and the bare form
        # was pure deletion. And the card's own text is the argument: 085 says the E5 move is
        # not cheaper and KEEPS the E3, which makes this downgrade a live ALTERNATIVE rather
        # than void advice -- verbatim the reading 200:91-95 already records for the same tag.
        # Reachability is ordinary rather than exotic: an E3 seat co-holding one priced
        # E5-absorbed add-on (Microsoft 365 E3 at 39.67 plus Power BI Pro at 12.10 against an
        # E5 at 61.04) lands on 085's zero arm and used to delete this whole card. 190's E3
        # branch carries no such defer at all, so the two E1 scenarios disagreed.
        #
        # SUITE_INVERSION STAYS -- it does claim, and since cubic PR #165 (085:289) it stamps
        # its BASE alongside the absorbed add-ons -- but SAVINGS-AWARE and SKU-PRECISE, the
        # same treatment the frontline pair just got and for the same reason: 085 picks its
        # own first E3Suites match and a claim on a co-held second E3 spelling says nothing
        # about the seat this scenario priced. 090:112-115 is the reference idiom.
        $suiteInversionClaimedSkus255 = if ($priorResults.ContainsKey('SUITE_INVERSION')) {
            @($priorResults['SUITE_INVERSION'] | Where-Object { $_.Savings -gt 0 } |
                ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus')) { $_.Metadata.FlaggedSkus } })
        } else { @() }
        if ($suiteInversionClaimedSkus255 -contains $userE3) { return $null }

        # B3 (PR-A coherence): past the SKU-precise defer above, 085 can STILL be on this
        # user's assessment -- E5_CONSOLIDATION is deliberately not deferred (this card's own
        # comment block records why: 085 says the E5 move is not cheaper and KEEPS the E3, so
        # the downgrade is a live ALTERNATIVE), and a SUITE_INVERSION claim on a co-held second
        # E3 spelling leaves this seat's card standing. In both states the reader sees a move UP
        # to an E5 suite beside this move DOWN to E1 with nothing saying they are alternatives
        # rather than a sum. 085 runs at Priority 85, BEFORE this scenario, so $priorResults is
        # well-defined here; the reference is one-sided by construction because 085 cannot see
        # later scenarios and is deliberately left alone.
        #
        # PRESENCE-gated only -- reads no amount, moves no figure. Deliberately family-neutral
        # about the target (085's E5 pick follows the held base's family and Teams variant) and
        # about whose base license it is (a claim on a co-held second E3 is not this seat's).
        # BYTE-IDENTICAL to 190-Arbitrage's copy (the twins rule for this scenario pair).
        # LEADING SPACE OUTSIDE, trailing space INSIDE. A literal period followed
        # immediately by an interpolation ("downgrading.$e5Xref255 If clear") cannot
        # split: both the dashboards' bullet splitter and the ratchet's static
        # tokenizer need (?<=[.!?])\s+ , and there is no whitespace after that
        # period. Written this way the boundary survives in BOTH gate states, and
        # the gate-off string stays byte-identical to what this arm rendered before.
        $e5Xref255 = if ($priorResults.ContainsKey('SUITE_INVERSION') -or $priorResults.ContainsKey('E5_CONSOLIDATION')) {
            "A separate E5 consolidation option appears in this assessment -- that option and this downgrade are alternative directions for this account's suite licensing, not additive actions. "
        } else { "" }

        # STALE_SIGNIN (040, Priority 45) is a Savings=0 hygiene review that asks for sign-in
        # attention "before considering any license changes". 256 presence-defers on that tag;
        # this file deliberately does NOT -- the E1 option stays live (class-(a) / measured
        # right-sizing). Without a soft cross-reference the two Assessment sentences read as a
        # contradiction. TEXT-ONLY, same leading/trailing space contract as $e5Xref255: no
        # figure, Confidence, Tier or FlaggedSkus move.
        $staleXref255 = if ($priorResults.ContainsKey('STALE_SIGNIN')) {
            "A separate Stale Sign-In review also appears in this assessment -- that review is about sign-in hygiene, and this downgrade is a license option beside it, not a contradiction of it. "
        } else { "" }

        # 090-TeamsUnbundling (Priority 90, runs first) may already have proposed a
        # no-Teams swap for the SAME E3 seat (SPE_E3/MICROSOFT365_E3/ENTERPRISEPACK are all
        # in 090's trigger list -- the same three SKUs $e3Suites above matches) -- both
        # mutually exclusive Tier-2 downgrades would otherwise be summed. SAVINGS-AWARE,
        # same idiom as 090/190's own guards for this exact tag. SKU-PRECISE (code-review
        # follow-up, cubic PR #142): a user could hold a SECOND, different suite that 090
        # claimed instead of $userE3 -- match against 090's own Metadata.FlaggedSkus.
        $teamsUnbundlingClaimed = $priorResults.ContainsKey('TEAMS_UNBUNDLING') -and
            ((@($priorResults['TEAMS_UNBUNDLING'] | Where-Object { $_.Savings -gt 0 } |
                ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus')) { $_.Metadata.FlaggedSkus } })) -contains $userE3)
        if ($teamsUnbundlingClaimed) { return $null }

        # BF-104: 185-BundleConsolidation (Priority 185, runs first) proposes folding this
        # user's Office 365 E3 + EMS + Windows stack UP into a unified Microsoft 365 E3
        # bundle. This scenario proposes moving the same E3 seat DOWN to E1 -- opposite
        # directions on one licence, both Tier 2, and OutputWriter SUMS them.
        #
        # This leg is LIVE rather than theoretical: 185's E3 branch triggers on ENTERPRISEPACK
        # (its unified-M365 skip removes the SPE_E3/MICROSOFT365_E3 spellings), which is in
        # this scenario's own E3Suites trigger, and 080-FrontlinePipeline -- whose FRONTLINE
        # tag the block above already defers to -- has a 2 GB mailbox/OneDrive storage guard
        # this scenario does not, so any ENTERPRISEPACK a-la-carte holder with a mailbox
        # between 2 GB and 50 GB reaches both scenarios with nothing in between.
        #
        # SAVINGS-AWARE, the standing idiom (215-WindowsLicenseWaste.ps1:104-108 for this exact
        # tag): 185 emits no Savings=0 card today, but a hedge must never suppress a live
        # alternative and the filter costs nothing. ContainsKey first -- the indexer throws.
        #
        # SKU-PRECISE (cubic PR #165): 185 stamps Metadata.FlaggedSkus naming the three
        # licences its figure consumes -- the Office 365 suite it priced, plus EMS and
        # Windows -- and a seat can carry an E3 licence alongside a SEPARATE complete
        # a-la-carte trio that 185 books instead (its E5 branch, or an E3 trio built from a
        # different E3 spelling than the one picked here). A positive BUNDLE claim about
        # another seat must not delete this downgrade, so match 185's own stamp against the
        # E3 this scenario priced -- byte-identical idiom to the TEAMS_UNBUNDLING guard above.
        $bundleClaimed255 = $priorResults.ContainsKey('BUNDLE') -and
            ((@($priorResults['BUNDLE'] | Where-Object { $_.Savings -gt 0 } |
                ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus')) { $_.Metadata.FlaggedSkus } })) -contains $userE3)
        if ($bundleClaimed255) { return $null }

        # BF-024 (variant-aware target): widening the trigger to the no-Teams E3 spellings is
        # only safe if the TARGET follows the same Teams position. Pointing a no-Teams E3
        # holder at the with-Teams Office 365 E1 would both misstate the delta and silently
        # re-bundle Teams -- the RC4 defect class already fixed in 085/145/180/250.
        # Read from the HELD spelling's own SuiteIncludes rather than a name regex: every E3
        # variant carries its own entry with an accurate TEAMS1 flag (verified against
        # M365SkuData.json), and canonicalising first would defeat the check, since a
        # no-Teams variant's canonical base is the WITH-Teams SKU.
        $e3SuiteIncludes = if ($tenant -and $tenant.SkuData) { $tenant.SkuData.SuiteIncludes } else { $null }
        $e3SourceHasTeams = $e3SuiteIncludes -and $e3SuiteIncludes.ContainsKey($userE3) -and ($e3SuiteIncludes[$userE3] -contains 'TEAMS1')
        $e1Sku = if ($e3SourceHasTeams) { 'STANDARDPACK' } else { 'Office_365_E1_(no_Teams)' }

        $e3Price = Get-SkuMonthlyPrice $userE3
        $e1Price = Get-SkuMonthlyPrice $e1Sku
        # Price guard (repo convention 106/232/026): an unpriced target computes the delta
        # against 0 and would book the entire E3 cost as a saving.
        if ($e3Price -le 0 -or $e1Price -le 0) { return $null }
        $delta = $e3Price - $e1Price
        $annualSave = [math]::Round($delta * 12, 2)
        $e3Name = Resolve-SkuFriendlyName $userE3
        # BF-092: the target's customer-facing NAME follows the resolved $e1Sku, never a
        # hardcoded "Office 365 E1" literal. The arithmetic has been variant-aware since
        # BF-024, but seven prose sites still named the with-Teams product, so a no-Teams E3
        # holder read a figure computed against Office 365 E1 (no Teams) beside advice naming
        # Office 365 E1 -- acting on the printed name both understates the saving and
        # silently re-bundles Teams for a tenant that deliberately unbundled it.
        # Assigned HERE (rather than further down, where it used to sit just above $mbxNote)
        # so the compliance notes and the Cloud PC block can share the one resolution.
        # Resolve-SkuFriendlyName 'STANDARDPACK' returns the exact former literal, so every
        # with-Teams path stays byte-identical.
        $e1Name = Resolve-SkuFriendlyName $e1Sku

        if ($annualSave -le 0) { return $null }

        # Web or mobile use is stated only where the report shows it: the gate above asks for no desktop use and nothing more.
        $usageLead255 = if ($ctx.UsesWeb -or $ctx.UsesMobile) { 'uses only web/mobile apps (no desktop)' } else { 'shows no desktop Office use' }

        # BF-139 (RC2): this scenario's entire premise -- "uses only web/mobile apps" -- rests
        # on ONE input, ctx.UsesDesktop, and nothing else in this file reads UsesWeb, UsesMobile
        # or M365App at all. UserContext leaves UsesDesktop $false for EVERY user when the
        # m365AppDetail report did not download, so a failed download made every E3 holder look
        # desktop-free and this card booked the netted delta at Medium confidence -- unmeasured
        # data rendered as a measured zero, on the one signal the whole finding turns on.
        #
        # The report-level 'M365AppUsageData' token (Helpers Get-AvailableDataTokens) is the
        # only signal that separates the two states. It is deliberately NOT a DependsOn gate
        # (a withheld token must not silently delete every consumer), so the check lives here.
        #
        # BF-109 governs the other direction and is why this reads the REPORT-level token and
        # never ctx.M365App or the per-user 'M365AppPlatform' missing-data token: a user with
        # no desktop app usage legitimately has no m365AppDetail row, so per-user absence on a
        # LOADED report is a measured zero -- precisely this scenario's own target population.
        # Keying on the per-user signal would silence the finding for exactly the people it
        # exists for (the regression BF-109 fixed in 256's sibling guard).
        #
        # A CARD rather than a silent `return $null`, and Review/Savings=0 rather than a booked
        # figure -- 095-Shelfware's activations-unavailable branch is the reference shape. The
        # E3 seat and its potential saving are real facts worth surfacing; only the "no desktop"
        # premise is unestablished, so the figure stays in prose as a conditional.
        #
        # PLACEMENT: below the deference, hold/archive/size, price and annual-delta guards, for
        # the reason the Cloud PC block below states at length -- a seat already claimed by a
        # Tier-1 removal, or one whose mailbox rules the downgrade out anyway, must not collect
        # a noise card about a downgrade nobody is proposing. Above the Cloud PC block because
        # that card's own text makes the same unmeasured "no desktop" claim -- the hedge folds
        # the (measured) Cloud PC dependency into its OWN conditional instead, so the seat
        # never reads desktop-unused as sufficient (review-round MEDIUM).
        # BF-020 determination, HOISTED above the hedge (review-round MEDIUM, PR 4): the two
        # figures below are read by BOTH the hedge card and the Cloud PC block further down --
        # ctx.HasCpcEnterprise and the prerequisite reads are MEASURED licence facts, fully
        # available on a failed-report run, and a hedge that withholds a determination the run
        # possesses lets "desktop apps confirmed unused" read as sufficient on a seat where it
        # is not (acting on it breaks the Cloud PC assignment). One computation, two readers --
        # the full rationale for the gate itself stays with the Cloud PC block below.
        # BF-163: the HELD-Cloud-PC term is WIDER than ctx.HasCpcEnterprise. That flag answers
        # the EDITION question (Test-CpcEnterpriseSku = CPC_E_ / CPC_LVL_), but the question
        # this guard is asking is "does the seat hold a Cloud PC whose licensing prerequisites
        # this downgrade would strip" -- and Windows 365 Frontline / Shared Use
        # (Windows_365_S_*, renamed Windows 365 Flex in May 2026 with licensing unchanged)
        # carries the SAME three prerequisites per Learn's Flex licensing page while answering
        # false to the edition test. Windows 365 BUSINESS stays out: Learn states it has no
        # licensing prerequisites at all, so blocking it would delete a valid finding.
        #
        # ADDITIVE (`-or`), never a replacement: the flag is a MEASURED licence fact derived
        # from the same SkuList in production (UserContext.psm1:489), so on real data the extra
        # disjunct only widens -- but a hand-built context that sets the flag without a Cloud PC
        # partnumber must keep blocking exactly as it does today.
        $cpcPrereqHeld255 = @($ctx.SkuList | Where-Object { Test-CpcRequiresSuitePrereq -Sku $_ }).Count -gt 0
        $cpcSourceSupplies = ($ctx.HasCpcEnterprise -or $cpcPrereqHeld255) -and (Test-SkuBundlesCpcPrereq -Sku $userE3 -SkuData $tenant.SkuData)
        # The card names a PRODUCT, so the product name has to follow the licence actually
        # held -- calling a Frontline/Shared-Use Cloud PC "Windows 365 Enterprise" would be a
        # false statement of fact on the one sentence the reader acts on. Enterprise wording is
        # byte-identical to its pre-BF-163 self.
        $cpcProductName255 = if ($ctx.HasCpcEnterprise) { 'Windows 365 Enterprise (Cloud PC)' } else { 'Windows 365 Frontline / Shared Use (Cloud PC)' }
        # Same fact, the BF-139 hedge card's own phrasing ("a <product> Cloud PC"). Two
        # renderings of one determination, so both follow the one variable pair rather than a
        # second HasCpcEnterprise read.
        $cpcHedgeProductName255 = if ($ctx.HasCpcEnterprise) { 'Windows 365 Enterprise Cloud PC' } else { 'Windows 365 Frontline / Shared Use Cloud PC' }
        $cpcAllPrereqsSurvive = $false
        if ($cpcSourceSupplies) {
            $cpcSurvivors = Get-CpcPrereqSurvivors -SkuList $ctx.SkuList -RemovedSku $userE3 -SkuData $tenant.SkuData
            $cpcAllPrereqsSurvive = $cpcSurvivors.Intune -and $cpcSurvivors.Entra -and $cpcSurvivors.Windows
        }
        $cpcDependencyLive255 = ($cpcSourceSupplies -and -not $cpcAllPrereqsSurvive)
        # Wording source for BOTH the hedge and the BF-020 card (cubic PR #183 P2, hoisted
        # from the card): Test-SkuBundlesCpcPrereq fails CLOSED to $true on unknown bundle
        # detail -- correct for the GATE, but a fail-closed default must never be RENDERED as
        # a determination (the RC2 rule). Known = the held spelling or its canonical has a
        # suiteIncludes row; unknown demotes the verb and appends the assumed-as-precaution
        # sentence. One computation, two readers -- a second copy is the drift class.
        $cpcCapKnown = $false
        if ($e3SuiteIncludes) {
            if ($e3SuiteIncludes.ContainsKey($userE3)) {
                $cpcCapKnown = $true
            } else {
                $cpcCanonical = Resolve-SkuCanonicalBase -Sku $userE3 -SkuData $tenant.SkuData
                $cpcCapKnown = ($cpcCanonical -ne $userE3) -and $e3SuiteIncludes.ContainsKey($cpcCanonical)
            }
        }
        $cpcSupplyVerb = if ($cpcCapKnown) { 'supplies' } else { 'appears to supply' }
        # FU-12 note, built ONCE for every card path that claims web/mobile-only usage
        # (cubic PR #190 P2: the Cloud PC block card below returns before the main path's
        # append, so it was omitting activation evidence even with ActivationsData loaded).
        # Gated on the token, never on the count alone: with the report missing, "0
        # activations" is indistinguishable from a genuine zero (BF-109), so no activation
        # claim is made there and the pre-existing usage-based wording stands. The
        # apps-unmeasured hedge card deliberately does NOT carry it -- that card makes no
        # web/mobile-only claim for the note's "either" to corroborate.
        $actKnown255 = ($tenant -and $tenant.ContainsKey('AvailableData') -and @($tenant.AvailableData) -contains 'ActivationsData')
        $actCount255 = Get-DesktopActivationCount -Lookups $tenant.Lookups -Upn $ctx.UPN
        $actNote255 = if (-not $actKnown255) { "" }
                      elseif ($actCount255 -gt 0) {
                          $actNoun255 = Get-LoaCountPhrase -Count $actCount255 -Singular 'desktop activation'
                          $actVerb255 = if ($actCount255 -eq 1) { 'exists' } else { 'exist' }
                          $actRef255  = if ($actCount255 -eq 1) { 'it is' } else { 'they are' }
                          " Note: $actNoun255 $actVerb255 for this account; verify $actRef255 no longer used before the change."
                      }
                      else { " No desktop Office activations are recorded for this account either." }
        # CAPITALISED and its own sentence: both dashboards split prose into bullets on
        # (?<=[.!?])\s+(?=[A-Z0-9]), so a lowercase-initial sentence is glued onto the
        # previous bullet (the PR #107 class).
        $cpcUnknownNote = if ($cpcCapKnown) { "" } else {
            " The licensing data available to this audit holds no bundle detail for this spelling, so the dependency could not be confirmed and is assumed as a precaution."
        }

        # Audit finding 37: Office 365 E1 carries no Exchange DLP right, so this move removes the one the E3
        # suite supplies unless another licence that stays keeps it. Asked once, before the two early cards.
        $dlpGate255 = Get-LoaExchangeDlpGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($userE3)
        $dlpBlocked255 = [bool]$dlpGate255.Blocked

        $m365AppMeasured255 = $tenant -and $tenant.ContainsKey('AvailableData') -and
                              (@($tenant.AvailableData) -contains 'M365AppUsageData')
        if (-not $m365AppMeasured255) {
            $rec = [Recommendation]::new()
            # Sentences start capitalised and separate with " -- ": both dashboards split
            # assessment prose into bullets on (?<=[.!?])\s+(?=[A-Z0-9]) (the PR #107 class).
            # On a Cloud-PC-bound seat the conditional carries BOTH conditions and the note
            # states the dependency -- desktop-unused alone is not sufficient there (BF-020),
            # and that fact is measured even when the apps report is not.
            #
            # cubic PR #183 P2b: this return runs BEFORE the booked path's RC2 machinery
            # (:479-592), so the conditional must not present desktop usage as the ONLY open
            # question when the same run also left hold state unverified or the mailbox size
            # unmeasured -- the booked path would have zeroed/hedged on those independently.
            # Same three signals the booked path reads, same order of authority
            # (Test-HoldQuestionAnswered first -- a determined no-cloud-mailbox account has no
            # hold question left to verify).
            $hedgeHoldAnswered255 = Test-HoldQuestionAnswered -Ctx $ctx
            $hedgeExoOk255 = (Test-ExoDataVerified -Tenant $tenant -Ctx $ctx) -or $hedgeHoldAnswered255
            $hedgeMbxUnknown255 = ($null -eq $ctx.MailboxSizeMB) -and -not $hedgeHoldAnswered255
            $hedgeConds255 = [System.Collections.Generic.List[string]]::new()
            if (-not $hedgeExoOk255) { [void]$hedgeConds255.Add('no hold or retention policy applies') }
            if ($hedgeMbxUnknown255) { [void]$hedgeConds255.Add("the mailbox fits within $e1Name's quota") }
            if ($cpcDependencyLive255) { [void]$hedgeConds255.Add('the Cloud PC dependency is ruled out') }
            $hedgeCondClause255 = if ($hedgeConds255.Count -gt 0) { " and " + ($hedgeConds255 -join ' and ') } else { "" }
            $hedgeCpcNote255 = if ($cpcDependencyLive255) {
                " Note: this account holds a $cpcHedgeProductName255, and $e3Name $cpcSupplyVerb Cloud PC prerequisites this downgrade would remove -- rule out that dependency before considering the change.$cpcUnknownNote"
            } else { "" }
            $hedgeExoNote255 = if (-not $hedgeExoOk255) {
                " Exchange Online data is not available for this account, so hold status could not be verified -- confirm no hold or retention policy applies before considering the change."
            } else { "" }
            $hedgeMbxNote255 = if ($hedgeMbxUnknown255) {
                " The mailbox size could not be measured this run, so the fit against $e1Name's quota is unverified."
            } else { "" }
            $rec.Text = "Holds $e3Name ($([char]0x20AC)$($e3Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo), but the Microsoft 365 Apps usage report was not collected this run, so desktop app usage could not be measured. A move to $e1Name rests on this account using only web and mobile apps -- verify desktop app usage before considering it. ${staleXref255}${e5Xref255}"
            # No figure beside a held DLP right: desktop usage is not then the only open question.
            if ($dlpBlocked255) { $rec.Text = $rec.Text.TrimEnd() }
            else { $rec.Text += "If desktop apps are confirmed unused$hedgeCondClause255, the change would free up to approximately $([char]0x20AC)$($annualSave.ToString('N2', [cultureinfo]::InvariantCulture))/yr (before any compliance add-on netting)." }
            $rec.Text += "$hedgeExoNote255$hedgeMbxNote255$hedgeCpcNote255$($dlpGate255.Note)"
            if ($dlpBlocked255) { $rec.Metadata['RemediationIneligible'] = $true; $rec.Metadata['ExchangeDlpBlockedSkus'] = [string[]]@($userE3) }
            $rec.Savings = 0
            $rec.Confidence = 'Review'
            $rec.Tier = 2
            return $rec
        }

        # BF-020: Windows 365 Enterprise (Cloud PC) requires Intune + Entra ID P1 + Windows
        # 10/11 Enterprise (150-CloudPcUtilization.ps1:52-71). Microsoft 365 E3 bundles the
        # first two; Office 365 E1 bundles neither -- so for an E3-family Cloud PC holder this
        # downgrade does not merely cost features, it breaks the Cloud PC assignment, and the
        # delta above is not recoverable spend at all (OutputWriter SUMS every fired Tier-2
        # rec's Savings).
        #
        # Deliberately NOT a blanket `if ($ctx.HasCpcEnterprise) { return $null }`: Office 365
        # E3 (ENTERPRISEPACK and its no-Teams twins) bundles neither prerequisite, so a Cloud
        # PC holder on that family necessarily sources them from some other SKU this downgrade
        # never touches -- blocking them would silently delete a valid finding for roughly a
        # third of the trigger set. Test-SkuBundlesCpcPrereq (Helpers, shared with the sibling
        # downgrade scenarios) answers exactly "does the HELD suite supply them itself",
        # held-first with a canonical fallback and failing CLOSED on an unknown spelling.
        #
        # Placed AFTER the deference block above on purpose: a seat already claimed by
        # SUITE_INVERSION / E3_TO_BP / a Tier-1 removal must not collect a noise card about an
        # E1 downgrade nobody proposed. Placed after the price guard for the same reason -- an
        # unpriced pair has no figure worth discussing.
        #
        # A card, never a silent `return $null`: most other scenarios have already returned
        # null for this population, so a silent drop leaves the row with NO assessment (the
        # BF-026 failure class). Shape follows 215-WindowsLicenseWaste.ps1:43-66 -- Review +
        # Savings=0 with the conditional figure retained in prose.
        #
        # ctx.HasCpcEnterprise is a MEASURED licence fact (UserContext.psm1 via
        # Test-CpcEnterpriseSku), so this card STATES the determination rather than hedging it
        # as unverifiable.
        #
        # The engine stamps Tag = E3_TO_E1. 256-ExoOnlyDowngrade is NOT stopped by the tag: its E3_TO_E1 defer is savings-aware
        # ($e3ToE1ClaimedSkus256 reads booked cards only), so this Savings-0 card leaves it
        # live, and 256 blocks the same Cloud PC holder through its own prerequisite guard.
        #
        # PR #158 (cubic finding 4) -- SURVIVORS. "The source suite supplies the prerequisites"
        # is only half the question: if some OTHER held SKU supplies them too, the downgrade
        # strips nothing the Cloud PC needs and blocking deletes a valid finding. The bar here
        # is ALL THREE legs, and that is not over-caution: this block's population is the
        # Microsoft 365 E3 family, whose downgrade to Office 365 E1 removes the Windows 10/11
        # Enterprise entitlement as well as Intune and Entra ID P1. A co-held EMS covers the
        # first two and NOT Windows, so a two-leg bar would unblock a change that still breaks
        # the Cloud PC. (Contrast 265, whose F1 target retains Intune and Entra, so only the
        # Windows leg can break there -- deliberately a one-leg bar, do not unify them.)
        # Fail-open per leg (Helpers): an unknown co-held SKU never counts as a survivor.
        # $cpcSourceSupplies / $cpcAllPrereqsSurvive are computed ONCE above the BF-139 hedge
        # (which also reads them -- review-round MEDIUM); a second computation here would be
        # the private-copy drift class.
        if ($cpcSourceSupplies -and -not $cpcAllPrereqsSurvive) {
            # PR #158 (cubic finding 5) -- say exactly what is known, no more and no less.
            # (a) COMPLETENESS: the card named Intune and Entra ID P1 only, but for this
            #     population the suite typically supplies the Windows entitlement too (its
            #     third prerequisite), so the stated mechanism was incomplete. Conditional on
            #     the shared Helpers predicate rather than assumed -- stated honestly, every
            #     E3Suites spelling that reaches this block does entitle Windows today, so the
            #     two-item form is currently unreachable on real catalogue data; it exists so
            #     the sentence cannot become false if a spelling that does not is ever added.
            # (b) HEDGE: Test-SkuBundlesCpcPrereq FAILS CLOSED to $true when neither the held
            #     spelling nor its canonical has a suiteIncludes entry. Blocking on that is
            #     right, but asserting the bundle as measured fact is not -- a fail-closed
            #     default must never be rendered as a determination (the RC2 rule). Savings
            #     stays 0 and the block still fires either way; only the wording moves.
            # $cpcCapKnown / $cpcSupplyVerb / $cpcUnknownNote are computed ONCE above the
            # BF-139 hedge, which shares this wording source (cubic PR #183 P2).
            $cpcPrereqList = if (Test-SkuEntitlesWindowsEnterprise -Sku $userE3 -SkuData $tenant.SkuData) {
                'Microsoft Intune, Entra ID P1 and Windows 10/11 Enterprise prerequisites'
            } else {
                'Microsoft Intune and Entra ID P1 prerequisites'
            }
            $rec = [Recommendation]::new()
            # cubic PR #190 P2: this card makes the same web/mobile-only claim as the main
            # path, so it carries the same FU-12 activation note (built once above).
            # PR S6 (assessment-text plan, Task 7): the blocker sentence chained the Cloud PC,
            # the source suite's supply of its prerequisites, the target's lack of them, and
            # the consequence into ONE 42-45 word sentence (the length moves with the Cloud PC
            # product name, so it is data-driven). Split at the target boundary: the supply
            # fact and the consequence are separate facts and now read as separate bullets.
            # The hedged $cpcSupplyVerb and the conditional $cpcPrereqList are untouched --
            # both carry the RC2 fail-closed contract this card's comments above record.
            $rec.Text = "Holds $e3Name ($([char]0x20AC)$($e3Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo) but $usageLead255. This account also holds $cpcProductName255, and $e3Name $cpcSupplyVerb its $cpcPrereqList. $e1Name does not include them, so acting on this downgrade would break the Cloud PC assignment.$cpcUnknownNote Review whether the Cloud PC is still required, or whether its prerequisites would be sourced separately. ${staleXref255}${e5Xref255}"
            if ($tenant -and $tenant['IncludeAssessmentText']) { $rec.Metadata.Presentation = @{ CloudPcBlocked=$true } }
            if ($dlpBlocked255) { $rec.Text = $rec.Text.TrimEnd() }
            else { $rec.Text += "If the Cloud PC dependency is ruled out, the downgrade would free up to approximately $([char]0x20AC)$($annualSave.ToString('N2', [cultureinfo]::InvariantCulture))/yr (before any compliance add-on netting)." }
            $rec.Text += "$actNote255$($dlpGate255.Note)"
            if ($dlpBlocked255) { $rec.Metadata['RemediationIneligible'] = $true; $rec.Metadata['ExchangeDlpBlockedSkus'] = [string[]]@($userE3) }
            $rec.Savings = 0
            $rec.Confidence = 'Review'
            $rec.Tier = 2
            return $rec
        }

        # Compliance/management add-on netting. Two suite families need it, for different reasons:
        #  - SPE_E3 / MICROSOFT365_E3 (Microsoft 365 E3) bundle Entra ID P1, Intune, MDO P1
        #    (Defender for Office 365) and AIP P1 -- none of which are in Office 365 E1
        #    (STANDARDPACK). Net the CA (Entra P1) and MDO legs the user demonstrably depends on.
        #  - ENTERPRISEPACK (Office 365 E3) bundles ONLY MDO P1 (ATP_ENTERPRISE) since the
        #    July 2026 packaging change -- not Entra P1 / Intune / AIP -- and E1 lacks it too,
        #    so net just the MDO leg here.
        # The MDO leg is priced as ATP_ENTERPRISE (Defender for OFFICE 365 -- Safe Links/
        # Attachments/Anti-Phish), NOT Defender for Endpoint (MDE_LITE); the shared
        # Get-ComplianceNettingAddon helper is the single source of truth for each leg's price
        # and label (this file previously priced the wrong product).
        # Co-held standalone Entra ID P1 disclosure (real-tenant finding, 2026-07-12):
        # ENTERPRISEPACK never bundles it, so it's always genuinely separate and untouched
        # by this downgrade. Get-ComplianceNettingAddon-style shared helper (Helpers.psm1) --
        # DRY'd per CodeRabbit, was near-identically duplicated in 190-Arbitrage.ps1.
        # cubic PR #153 (P1): the BF-024 trigger widening admits every E3 spelling, but these
        # compliance branches classify the FAMILY, and a raw comparison against canonical
        # literals silently fails for a held variant -- leaving $compAddon at 0 and booking
        # the whole delta. Measured: a Microsoft_365_E3_(no_Teams) holder in CA + MDO scope
        # booked EUR 366.60 instead of the netted figure.
        # $userE3 (the HELD spelling) stays the input for price, friendly name and target
        # selection; only these family tests resolve. Widening a trigger without widening its
        # downstream family checks is the defect this comment exists to prevent recurring.
        $userE3Family = Resolve-SkuCanonicalBase -Sku $userE3 -SkuData $tenant.SkuData
        $entraP1Note = if ($userE3Family -eq 'ENTERPRISEPACK') { Get-StandaloneEntraP1Note -SkuList $ctx.SkuList } else { "" }

        # cubic PR #153 (follow-up P2): the family hop above picks WHICH branch runs, but it
        # must not decide WHAT the source bundles -- spellings that share a canonical base do
        # not all share its capabilities. Verified in M365SkuData.json: M365EDU_A3_FACULTY and
        # M365EDU_A3_STUDENT alias to SPE_E3 and carry AAD_PREMIUM but NOT ATP_ENTERPRISE, so
        # family-based netting would charge an MDO P1 replacement for a suite that never
        # bundled MDO -- understating savings and claiming a bundle the customer has not got.
        # Each leg is therefore gated on the SOURCE suite's own SuiteIncludes, exactly as
        # 080-FrontlinePipeline's RESCUE netting already does (080:153-155).
        #
        # REACHABILITY, stated honestly: neither EDU A3 spelling nor the HUB M3 variant has a
        # price row today, so the price guard above returns null before this code runs. This
        # is not dead code though -- unlike the alias hop deliberately left out of the trigger,
        # it changes the outcome the moment a price row is added, which the CSP price sweep may
        # do at any time. The data fact that makes it necessary is pinned by a drift guard in
        # Scenarios.Tests.ps1 rather than a behavioural test, since an unpriced SKU cannot
        # reach a savings assertion.
        #
        # A spelling with NO SuiteIncludes entry at all (the HUB M3 variant, before BF-135/PR 2
        # gave it a row) falls back to its
        # canonical family's bundle: unknown capabilities must not read as "bundles nothing",
        # which would skip netting entirely and OVERSTATE savings -- the worse direction.
        $e3SrcIncludes = @(
            if ($e3SuiteIncludes -and $e3SuiteIncludes.ContainsKey($userE3))            { $e3SuiteIncludes[$userE3] }
            elseif ($e3SuiteIncludes -and $e3SuiteIncludes.ContainsKey($userE3Family))  { $e3SuiteIncludes[$userE3Family] }
        )
        $srcBundlesEntraP1 = $e3SrcIncludes -contains 'AAD_PREMIUM'
        $srcBundlesMdo     = $e3SrcIncludes -contains 'ATP_ENTERPRISE'

        # FU-13: conjunct (B), the survivor -- the third variable 080's GUARD-1 rescue and 260
        # already read (PR #188) and both branches below were left without. Netting a
        # replacement add-on answers "what does this seat LOSE by moving to E1", and a seat that
        # draws Entra ID P1 from a co-held EMS, or Defender for Office 365 from a co-held Office
        # 365 E3, loses nothing: the replacement was never owed and subtracting it UNDERSTATES
        # the saving by the whole add-on price. Asked PER TOKEN, because the two capabilities
        # come from different licences (EMS carries AAD_PREMIUM and no ATP_ENTERPRISE;
        # ENTERPRISEPACK the reverse). Helpers' Test-ComplianceTokenSurvives fails CLOSED to
        # "no survivor" -- keep netting, understate -- so an unknown co-held SKU can never invent
        # a saving, and an admin-disabled plan counts for nobody.
        #
        # A licence a prior card already books for REMOVAL cannot be a survivor (the PR #188
        # DO-NOT-SHIP class): 070-DuplicateDetection runs first and books a standalone
        # AAD_PREMIUM / ATP_ENTERPRISE at full cost as redundant-with-suite, and releasing this
        # netting on the strength of that same licence would leave the seat on E1 with neither
        # -- while OutputWriter sums both Tier-2 recs on the one row. ASSIGN then filter --
        # piping Get-PriorClaimedSkus nests the leading-comma array (PR #165 contract).
        # PRECISION NOTE: the claimed set is savings-aware but STAMP-wide -- a downgrade
        # producer's stamp (whose target may retain the token) also lands here. That can only
        # flip survives true->false, i.e. keep a netting (understate) -- money-safe.
        $disabledPlans255 = if ($tenant -and $tenant.ContainsKey('UserDisabledPlansMap') -and $tenant.UserDisabledPlansMap -and
                                $tenant.UserDisabledPlansMap.ContainsKey($ctx.UPN)) { $tenant.UserDisabledPlansMap[$ctx.UPN] } else { $null }
        $claimedSkus255 = Get-PriorClaimedSkus -PriorResults $priorResults
        # Register item 36 (owner decision 2026-12-30): a licence 070 put forward only because THIS E3 covers it, and that Office 365 E1 does not cover, is no duplicate once
        # the E3 is moved (Enterprise Mobility + Security E3, a standalone Entra ID P1 or Intune beside Microsoft 365 E3). It stays with the new plan, so it is a survivor here
        # and keeps supplying what it includes; where this card books, 070's claim on it is withdrawn at the stamp below. A second E3 beside this one is not such a licence.
        # A claim that another licence that stays still covers (Entra ID P1 beside Enterprise Mobility + Security E3) is not returned: it stays claimed, under that provider.
        $reattributed255 = @{}
        $keptDuplicates255 = Get-LoaDuplicateClaimsOnMovedSuite -PriorResults $priorResults -MovedSku $userE3 -TargetSku $e1Sku -SkuData $tenant.SkuData -SuiteClass @($e3Suites) -Ctx $ctx -Tenant $tenant -Reattributed $reattributed255
        $survivorPool255 = @($ctx.SkuList | Where-Object { $_ -notin $claimedSkus255 -or $_ -in $keptDuplicates255 })
        # AUDIT FINDING 27 -- STORED ONEDRIVE DATA (owner decisions 2026-12-03; twin of 190's E3_TO_E1 arm). The downgrade is booked only when the account's stored
        # bytes are shown to fit what remains: the licences that stay plus the E1 target (Helpers' Get-LoaOneDriveFitAfterSwap -- raw bytes, largest allowance, never
        # a sum). No measurement (no usage row, no bytes column) keeps the booking with a disclosure; an unreadable value for this account, or bytes that do not fit,
        # give Review / EUR 0 with no saving figure on any arm (booked or hedged; the netting notes then name what would be needed, without an amount), marked so no remediation package acts on the card and 256 does not add a second storage card for the same suite.
        $odFit255 = Get-LoaOneDriveFitAfterSwap -Ctx $ctx -Tenant $tenant -SurvivorPool $survivorPool255 -RemovedSku $userE3 -TargetSku $e1Sku
        $odBlocked255 = ($odFit255.Outcome -eq 'Blocked')
        # One held-back state for the two reasons this downgrade is not booked: no arm quotes a saving then.
        $held255 = $odBlocked255 -or $dlpBlocked255
        $odNote255 = if ($odFit255.Sentence) { " $($odFit255.Sentence)" } else { "" }
        $heldNote255 = "$odNote255$($dlpGate255.Note)"
        $survivesCa255  = Test-ComplianceTokenSurvives -SkuList $survivorPool255 -RemovedSku $userE3 -Token 'AAD_PREMIUM'    -SkuData $tenant.SkuData -DisabledPlans $disabledPlans255
        $survivesMdo255 = Test-ComplianceTokenSurvives -SkuList $survivorPool255 -RemovedSku $userE3 -Token 'ATP_ENTERPRISE' -SkuData $tenant.SkuData -DisabledPlans $disabledPlans255
        # Hoisted out of the M365-E3-family branch so the ENTERPRISEPACK leg and the survivor
        # disclosure below read the same two scope facts. Pure ctx reads, unchanged in value.
        $inCaScope  = [bool]($ctx.CaPolicies -and $ctx.CaPolicies -ne '')
        $inMdoScope = [bool]$ctx.MdoCoverageNonBuiltIn
        # Audit finding 07: a Conditional Access policy names a role whose holders are not all known, and this account is confirmed for no policy. Whether
        # it needs the Entra ID P1 this change takes away is unknown, so the change is not proposed. A confirmed scope is netted as before, and a P1 that
        # another license keeps makes the question moot.
        if ((Test-LoaCaScopeUnresolved -Ctx $ctx) -and -not $inCaScope -and $srcBundlesEntraP1 -and -not $survivesCa255) { return $null }
        # When a co-held licence is what released a netting, SAY SO (260's BF-162 rule): the card
        # states the dependency and then quotes the full delta, which reads as a contradiction to
        # anyone who knows Office 365 E1 carries neither capability. Gated on the survivor being
        # the DECIDING term -- in scope, source grants it, something else supplies it afterwards
        # -- so it can never narrate a release that did not happen. Capitalised: both dashboards
        # split prose into bullets on (?<=[.!?])\s+(?=[A-Z0-9]).
        $survivorNote255 = ""
        $survivorNoteApplied255 = $false
        if ($inCaScope -and $srcBundlesEntraP1 -and $survivesCa255) {
            $survivorNote255 += " Another license on this account already provides Microsoft Entra ID P1, so the Conditional Access dependency adds no replacement cost to this downgrade."
        }
        if ($inMdoScope -and $srcBundlesMdo -and $survivesMdo255) {
            $survivorNote255 += " Another license on this account already provides Defender for Office 365 (MDO P1), so that protection is not lost by this downgrade."
        }

        [decimal]$compAddon = 0; $complianceNote = ""
        $mamLeg255 = $null   # Lane B (B2): set only by the Microsoft 365 E3 branch below; Office 365 E3 has no Intune to lose
        if ($userE3Family -in @('SPE_E3', 'MICROSOFT365_E3')) {
            # cubic PR #153 (round 3): SOURCE CAPABILITY and OBSERVED DEPENDENCY are two
            # different facts and must never share a variable.
            #   $inCaScope / $inMdoScope  -- is this ACCOUNT in policy scope? (the dependency)
            #   $srcBundles*              -- does the SOURCE SUITE provide it? (the capability)
            #   $addCa / $addMdo          -- must a replacement be BOUGHT? (needs both)
            # Folding the capability into the scope flag made the negative finding below
            # assert "No Defender for Office 365 policy scope was found for this account"
            # about an account that IS in MDO scope and merely holds a suite that never
            # bundled MDO -- a flat contradiction of the tenant data on the same card.
            # ($inCaScope / $inMdoScope are resolved once above the branch chain -- FU-13.)
            # FU-13 adds the third conjunct: a replacement is BOUGHT only where nothing else
            # the seat holds still supplies the capability after the downgrade.
            $addCa  = $inCaScope  -and $srcBundlesEntraP1 -and -not $survivesCa255
            $addMdo = $inMdoScope -and $srcBundlesMdo     -and -not $survivesMdo255
            $netInfo = Get-ComplianceNettingAddon -AddCaLeg $addCa -AddMdoLeg $addMdo
            $compAddon = $netInfo.MonthlyAddon; $depParts = $netInfo.DepParts
            # Option 1 (2026-07-26): this branch asked the reader to "Verify no Conditional
            # Access, Intune, MDO, or AIP dependency exists" -- but three of those four are
            # signals the audit holds. CA is $addCa (ctx.CaPolicies), MDO is $addMdo
            # (ctx.MdoCoverageNonBuiltIn) and both were just used to compute the netting;
            # Intune is ctx.ManagedDeviceCount, which this file did not read at all. Only
            # AIP is genuinely unmeasurable -- there is no per-user label-usage signal in any
            # report this tool collects -- so it is the only item left as an ask, and it now
            # says WHY rather than implying the reader should have expected an answer.
            #
            # LANE B (B2) -- THE INTUNE APP-PROTECTION LEG. "No enrolled devices" is a statement about device management only: Intune app protection
            # (MAM) works without enrollment, and Office 365 E1 carries no Intune at all. Once the collector has run (TenantContext.IntuneAppProtection)
            # Helpers' Get-IntuneAppProtectionLeg reads it for THIS account, and the sentence below folds the result in. Computed here, AFTER the Conditional
            # Access / Defender for Office 365 netting above ($compAddon stays exactly what it was, so the CA / MDO prose is untouched) and after every gate
            # and hedge of the file, which is why it can never revive a card another rule withholds. Only this branch: Office 365 E3 carries no Intune, so
            # the ENTERPRISEPACK branch has no leg and its text is unchanged. Survival is the shared test over the prior-claim-filtered pool, read per
            # licence when the inventory says which licence has a plan off (the CA / MDO survivors above keep the flat reading they always had).
            $licenseOff255 = Get-LoaUserLicenseOffEntry -Ctx $ctx -Tenant $tenant
            $mamLeg255 = Get-IntuneAppProtectionLeg -Ctx $ctx -Tenant $tenant -RemovedSku $userE3 -TargetSku $e1Sku -SurvivorPool $survivorPool255 -DisabledPlans $disabledPlans255 -LicenseOffTokens $licenseOff255 -MonthlyBefore ($delta - $compAddon)
            # Finding 27: a storage-blocked card prints no saving figure, so a netted Intune leg reads its figure-free form (what keeping Intune takes, nothing netted).
            $mamLegShown255 = $mamLeg255
            if ($held255 -and $mamLeg255 -is [hashtable] -and $mamLeg255.Kind -eq 'Netted') { $mamLegShown255 = $mamLeg255.Clone(); $mamLegShown255.Kind = 'NeedsPlan1' }
            $intuneFinding = Get-IntuneDependencyFinding -Ctx $ctx -Tenant $tenant -Leg $mamLegShown255 -TargetName $e1Name
            # What the compliance add-on cost was netted out of: "the savings figure below" where the card prints one (an UNKNOWN card prints its comparison figure, as master's own hedged
            # cards do), and the thing itself where the deduction has consumed the figure or Intune Plan 1 has no price, so the card prints none.
            $nettedOutOf255 = if ($mamLeg255.Kind -eq 'Zero' -or $mamLeg255.Kind -eq 'NoPrice') { 'what this downgrade would be worth' } else { 'the savings figure below' }
            # AIP: label USAGE per user is genuinely unmeasurable (audit-log only), but label
            # EXISTENCE is already collected every run and was going unused here. On a tenant
            # with no labels configured the hedge disappears entirely -- nobody can be
            # applying a label that does not exist -- which is the whole free win from
            # consuming data the tool already pays for.
            $aipAsk = Get-AipDependencyFinding -Tenant $tenant -SuiteName $e3Name
            # Build the CA/MDO clause from the FLAGS, never from $compAddon: a priced-at-zero
            # add-on makes MonthlyAddon 0 even when the dependency flag is true, so keying the
            # wording off the money would assert "nothing found" over a real dependency. The
            # CA claim is additionally gated on CaDataLoaded -- a failed CA fetch empties
            # ctx.CaPolicies for EVERY user, indistinguishable from genuinely-unscoped
            # (200-EntraP2Downgrade hedges on the same flag, same reason).
            $caLoaded255 = if ($tenant -and $tenant.ContainsKey('CaDataLoaded')) { [bool]$tenant.CaDataLoaded } else { $true }
            # Audit finding 07: a scope that is unknown for this account is not "no policy scope", and has its own sentence.
            $caUnknownNote = Get-LoaCaUncheckedSentence -Ctx $ctx -CaLoaded $caLoaded255
            $negParts = [System.Collections.Generic.List[string]]::new()
            # Keyed on the SCOPE flags, never the netting flags -- "was this account in policy
            # scope" is a statement about the tenant's policies, not about what the suite
            # bundles. Byte-identical for every priced spelling today (all bundle both), and
            # correct rather than contradictory for one that does not.
            if (-not $inCaScope -and -not $caUnknownNote) {
                if (-not (Get-LoaCaEvidenceView $ctx).General.Note) { [void]$negParts.Add('no Conditional Access policy scope') }
            }
            if (-not $inMdoScope) { [void]$negParts.Add('no Defender for Office 365 policy scope') }
            $negVerb = if ($negParts.Count -gt 1) { 'were' } else { 'was' }
            # Capitalise the leading word. Both dashboards split assessment prose into bullets
            # on (?<=[.!?])\s+(?=[A-Z0-9]) -- a sentence beginning lowercase ("no Conditional
            # Access policy scope ...") does not match, so it would be glued onto the previous
            # bullet instead of rendering as its own (the PR #107 sentence-boundary class).
            $negFinding = if ($negParts.Count -gt 0) {
                $negJoined = ($negParts -join ' and ')
                " $($negJoined.Substring(0,1).ToUpperInvariant())$($negJoined.Substring(1)) $negVerb found for this account."
            } else { "" }
            # The capability sentence is a claim about THIS suite, so it is built from what the
            # source actually bundles rather than a fixed list -- M365EDU_A3_* aliases to
            # SPE_E3 and would otherwise be told it includes MDO P1, which it does not.
            # Entra ID P1 / Intune / MDO P1 are per-variant verifiable from SuiteIncludes.
            # AIP is NOT: planCapabilities carries AIPPlan1 only on SPE_E3, and it is ABSENT
            # (not false) on every variant -- so reading it per-variant would silently drop a
            # true claim for the priced no-Teams spellings. AIP therefore stays family-level,
            # which is the same confidence the sentence has always had for it.
            # Renders byte-identical to the previous fixed list for SPE_E3/MICROSOFT365_E3.
            $srcCapNames = [System.Collections.Generic.List[string]]::new()
            if ($srcBundlesEntraP1)                  { [void]$srcCapNames.Add('Entra ID P1') }
            if ($e3SrcIncludes -contains 'INTUNE_A') { [void]$srcCapNames.Add('Intune') }
            if ($srcBundlesMdo)                      { [void]$srcCapNames.Add('MDO P1') }
            [void]$srcCapNames.Add('AIP P1')
            # Two-item lists take "A and B", not "A, and B" -- same natural-language join
            # 270-StaleActivation already uses for its platform list. Caught by a test: with
            # only Intune and AIP surviving, the naive form rendered "Intune, and AIP P1".
            $srcCapList = switch ($srcCapNames.Count) {
                1       { $srcCapNames[0] }
                2       { "$($srcCapNames[0]) and $($srcCapNames[1])" }
                default { ($srcCapNames[0..($srcCapNames.Count - 2)] -join ', ') + ', and ' + $srcCapNames[-1] }
            }
            if ($compAddon -gt 0) {
                $complianceNote = " Note: $e3Name also includes $srcCapList -- none of which are in $e1Name. This user appears to depend on $($depParts -join ' and ')$(if ($held255) { ', so a replacement add-on would be needed to keep that' } else { "; compliance add-on cost ($([char]0x20AC)$($compAddon.ToString('N2', [cultureinfo]::InvariantCulture))/mo) has been netted out of $nettedOutOf255" }).$intuneFinding$caUnknownNote$aipAsk"
            } else {
                $complianceNote = " Note: $e3Name also includes $srcCapList -- none of which are in $e1Name.$negFinding$intuneFinding$caUnknownNote$aipAsk"
            }
        } elseif ($userE3Family -eq 'ENTERPRISEPACK' -and $inMdoScope -and $srcBundlesMdo -and -not $survivesMdo255) {
            $netInfo = Get-ComplianceNettingAddon -AddCaLeg $false -AddMdoLeg $true
            $compAddon = $netInfo.MonthlyAddon
            # The MDO dependency is a question this audit has already answered from collected
            # EXO policy scope -- Get-MdoDependencyFinding states the determination (or names
            # the reason it could not be made) instead of asking the reader to check. It used
            # to ask on this branch immediately after asserting the user IS in MDO scope,
            # contradicting itself in one sentence.
            $complianceNote = " Note: $e3Name includes Defender for Office 365 (MDO P1), which $e1Name does not$(if ($held255) { ', so a replacement MDO P1 add-on would be needed to keep that protection' } else { ". The replacement MDO P1 add-on cost ($([char]0x20AC)$($compAddon.ToString('N2', [cultureinfo]::InvariantCulture))/mo) has been netted out of the savings figure below" }).$(Get-MdoDependencyFinding -Ctx $ctx -Tenant $tenant)$entraP1Note"
        } elseif ($userE3Family -eq 'ENTERPRISEPACK' -and $inMdoScope -and $srcBundlesMdo -and $survivesMdo255) {
            # cubic PR #190 P2: the survivor release renders its OWN branch so the
            # explanation sits directly beside the loss fact ("which E1 does not... another
            # licence already provides it") instead of trailing the co-held-Entra note --
            # mirrors 190's twin arm ordering. $survivorNote255 is consumed HERE, so the
            # catch-all append below must not double it.
            $complianceNote = " Note: $e3Name includes Defender for Office 365 (MDO P1), which $e1Name does not.$survivorNote255$(Get-MdoDependencyFinding -Ctx $ctx -Tenant $tenant)$entraP1Note"
            $survivorNoteApplied255 = $true
        } elseif ($userE3Family -eq 'ENTERPRISEPACK') {
            $complianceNote = " Note: $e3Name includes Defender for Office 365 (MDO P1), which $e1Name does not.$(Get-MdoDependencyFinding -Ctx $ctx -Tenant $tenant)$entraP1Note"
        }
        # FU-13: appended after the chain so every branch that a survivor released carries the
        # disclosure (the M365-E3-family arms). The ENTERPRISEPACK survivor branch above
        # consumes it inline for sentence ordering and sets the flag so it is never doubled.
        if (-not $survivorNoteApplied255) { $complianceNote += $survivorNote255 }

        # NOTE: the zero MUST be typed [decimal] -- with a bare int 0 the .NET binder can pick
        # the Math.Max(int, int) overload and silently truncate the decimal result to a whole
        # euro (verified live on this expression shape, PS 7.5). See 256-ExoOnlyDowngrade's
        # identical NOTE.
        $netAnnualSave = [math]::Max([decimal]0, [math]::Round(($delta - $compAddon) * 12, 2))

        # LANE B (B2) -- what the Intune leg does to the figure and the card, decided HERE, before any sentence that quotes the figure (the zero-fork
        # rule: the voice and the booking agree). $netBeforeMam255 is the figure as the Conditional Access / Defender for Office 365 netting left it.
        #   NOT RUN, ABSENT, NOT COVERED, POSSIBLE, a licence that keeps Intune: the figure stands (POSSIBLE asks for Review).
        #   Netted:         the loaded Intune Plan 1 price is deducted once from the monthly saving, in addition to the CA / MDO add-back above, and the net is
        #                   booked at Review.
        #   Zero / NoPrice: nothing is booked (the deduction takes the whole saving, or Intune Plan 1 has no price on file); the card is visible at Review
        #                   and quotes no figure at all. On the shipped list Zero is unreachable for Microsoft 365 E3 (the pair saves at least 30.55 a month,
        #                   the CA, MDO and Intune add-backs come to 15.04 at most); a synthetic price list reaches it, and the tests pin it.
        #   UNKNOWN:        Savings 0 at Review, no deduction on a guess, the figure only as a comparison, no claim stamp (the stamp follows Savings > 0).
        $netBeforeMam255 = $netAnnualSave
        $mamKind255 = ''
        $mamWithhold255 = $false
        $mamNoFigure255 = $false
        $mamForcesReview255 = $false
        if ($null -ne $mamLeg255) {
            $mamKind255 = [string]$mamLeg255.Kind
            $mamWithhold255 = [bool]$mamLeg255.Withhold
            $mamForcesReview255 = ([bool]$mamLeg255.Review -or $mamWithhold255)
            if ($mamKind255 -eq 'Netted') { $netAnnualSave = [decimal]$mamLeg255.NetAnnual }
            elseif ($mamKind255 -eq 'Zero' -or $mamKind255 -eq 'NoPrice') { $netAnnualSave = [decimal]0; $mamNoFigure255 = $true }
        }

        # $e1Name (resolved just below $e3Name above -- BF-092 moved it up so the compliance
        # notes share the one resolution) is what the measured-mailbox branch of $mbxNote
        # below uses to introduce the target by full name before the bare "E1" abbreviation.

        # The hold/archive question is CLOSED, not open, when the recipient sweep determined
        # this account has no Exchange Online mailbox (PR #125). Refines the existing
        # $exoDataVerified255 gate rather than replacing it -- a measured account is untouched.
        $holdAnswered255 = Test-HoldQuestionAnswered -Ctx $ctx

        # RC2 (finding #82): a null MailboxSizeMB passes the line-22 gate silently (it only
        # blocks when the value IS known and >= 50000), so the rec previously fired at full
        # confidence/savings while simply omitting the mailbox clause -- an unmeasured size
        # rendered as if E1's 50 GB fit had been confirmed.
        #
        # A null mailbox size is only genuinely UNKNOWN when a mailbox exists to be measured.
        # With no Exchange Online mailbox there is nothing to hold against E1's 50 GB quota,
        # so the size question is inapplicable rather than unanswered.
        $mailboxSizeUnknown = ($null -eq $ctx.MailboxSizeMB) -and -not $holdAnswered255

        # Task reviewer fix (Critical, RC2 class): this MUST be a genuine three-way branch.
        # $holdAnswered255 is checked FIRST and short-circuits to an empty clause -- with only
        # the two branches below, a determined-no-mailbox account (MailboxSizeMB null,
        # $mailboxSizeUnknown forced false by the AND above) fell into the "else" measured
        # branch and rendered "mailbox is 0 MB (under ... 50 GB limit)", a fabricated figure
        # that then sat two sentences before "This account has no Exchange Online mailbox" --
        # self-contradictory customer-facing text. The size question is INAPPLICABLE for a
        # determined account, not answered with a false zero, so the clause is omitted
        # entirely. The other two states (genuinely unknown / genuinely measured) are
        # byte-identical to before.
        $mbxNote = if ($holdAnswered255) {
            ""
        } elseif ($mailboxSizeUnknown) {
            " -- mailbox size could not be measured; verify it is under $e1Name's 50 GB quota before downgrading"
        } else {
            $mbD = if ($ctx.MailboxSizeMB -ge 1024) { "$([math]::Round($ctx.MailboxSizeMB / 1024, 1)) GB" } else { "$([math]::Round($ctx.MailboxSizeMB, 0)) MB" }
            ", mailbox is $mbD (under $e1Name's 50 GB limit)"
        }

        # Activity volume context
        $e1ActParts = [System.Collections.Generic.List[string]]::new()
        if ($ctx.EmailTotal -gt 0) { [void]$e1ActParts.Add("$(Get-LoaCountPhrase -Count $ctx.EmailTotal -Singular 'email' -Plural 'emails')") }
        if ($ctx.TeamsTotal -gt 0) { [void]$e1ActParts.Add("$(Get-LoaCountPhrase -Count $ctx.TeamsTotal -Singular 'Teams action')") }
        if ($ctx.SPTotal -gt 0) { [void]$e1ActParts.Add("$(Get-LoaCountPhrase -Count $ctx.SPTotal -Singular 'SharePoint action')") }
        $e1ActNote = if ($e1ActParts.Count -gt 0) { " Activity: $($e1ActParts -join ', ')." } else { "" }

        # RC2 (finding #43 twin, this file's instance of the same EXO-not-connected blind
        # spot 120-ExoRightSizing was fixed for): ArchiveStatus (line 25 gate) and
        # IsLitigationHold (line 32 gate) are EXO-sourced and silently read "clear" on a
        # -SkipEXO run, so both gates above pass as if the hold/archive risk had been
        # confirmed clear even when it was never checked. "and no archive is in use" is
        # likewise only a confirmed fact when EXO was actually connected.
        $exoDataVerified255 = Test-ExoDataVerified -Tenant $tenant -Ctx $ctx

        # Task C8 (2026-07-25) / fix wave 1 (2026-07-25): a co-held Microsoft 365 Copilot
        # seat is disclosed on the PRICED branch only (the unverified-EXO fallback below
        # never confirms a target). Office 365 E1 (STANDARDPACK) is on the FULL Copilot
        # edition's broad Learn-published eligible-base list, so a held Microsoft_365_
        # Copilot seat's entitlement genuinely survives this downgrade. It is NOT on the
        # narrower Microsoft 365 Copilot Business list (Business Basic/Standard/Premium/
        # Apps for Business only, Learn-verified 2026-07-25) -- -TargetSku/-SkuData
        # (fix wave 1, FIX 2/3) let the helper withhold the reassurance for a held
        # Business-edition seat instead of asserting an entitlement E1 does not carry.
        # -TargetKeepsTeams (FIX 1): STANDARDPACK's own SkuData.SuiteIncludes bundles
        # TEAMS1 (post EC-settlement Office 365 E1 includes Teams).
        #
        # Fix wave 2 (FIX 1): fix wave 1 read this from ONLY STANDARDPACK's own
        # SuiteIncludes membership -- for THIS scenario that happens to always be
        # $true today (every e3Suites entry -- SPE_E3/MICROSOFT365_E3/ENTERPRISEPACK --
        # is independently verified Teams-bundling, so a genuine "loses Teams" claim
        # was never reachable here), but it was still a target-only read, the same
        # class of bug that was flatly wrong on 090/145. Re-derived on the identical
        # basis those two now use (Get-TeamsContinuityForSwap -RequireSourceHadTeams,
        # checking the target's own bundle OR any other held SKU before falling back
        # to whether $userE3 itself carried TEAMS1) so this call site cannot silently
        # go stale if a future SkuData edit ever dropped TEAMS1 from STANDARDPACK, and
        # so all three Get-CopilotCoHeldNote call sites share one derivation instead of
        # three independent (two previously buggy) copies. ($e1Name itself is now resolved
        # earlier, next to $mbxNote -- see the fix wave 1 comment there.)
        $e1KeepsTeams = Get-TeamsContinuityForSwap -SkuList $ctx.SkuList -ReplacedSku $userE3 -TargetSku $e1Sku -SkuData $tenant.SkuData -RequireSourceHadTeams
        $copilotNote255 = Get-CopilotCoHeldNote -SkuList $ctx.SkuList -TargetSku $e1Sku -TargetName $e1Name -TargetKeepsTeams $e1KeepsTeams -SkuData $tenant.SkuData

        # Lane B (B2): the two hedged arms below quote the figure as prose ("freeing approximately ..."), so they follow the Intune leg too: the net
        # after the deduction, and no figure at all where the deduction consumed it (UNKNOWN keeps the pre-leg figure: it is a comparison already).
        # Finding 27: a storage-blocked card quotes no saving figure on ANY arm, the hedged ones included.
        $freeClause255 = if ($mamNoFigure255 -or $held255) { "" } else { ", freeing approximately $([char]0x20AC)$($netAnnualSave.ToString('N2', [cultureinfo]::InvariantCulture))/yr" }

        $rec = [Recommendation]::new()
        # PR S4: the booked branch below interpolates $actNote255 itself, ahead of its
        # trailing money sentence; the two hedged branches have no trailing money sentence
        # and keep the shared append at the bottom of this block. One note, never two.
        $bookedPath255 = $false
        # BF-037: a genuinely unmeasured mailbox size ($mailboxSizeUnknown -- excludes the
        # determined-no-mailbox state by its own definition, see above) must not book the
        # full delta just because EXO itself was verified -- the 50 GB E1 quota question is
        # still open for this specific account. Falls to the else/hedge branch below instead.
        if (($exoDataVerified255 -or $holdAnswered255) -and -not $mailboxSizeUnknown) {
            # BF-046: the former else arm (", and no archive is in use") was dead -- $holdNote255
            # is interpolated ONLY into the $holdAnswered255 shape of $lead below, and the
            # verified path's own else arm at the bottom of this if/else carries that clause
            # inline. One source, not two.
            $holdNote255 = if ($holdAnswered255) { Get-NoCloudMailboxHoldNote } else { '' }
            # Two shapes on purpose: the verified path folds its clause into the opening
            # sentence, the determined path appends a full sentence of its own.
            $lead = if ($holdAnswered255) {
                "Holds $e3Name ($([char]0x20AC)$($e3Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo) but $usageLead255$mbxNote.$($holdNote255)"
            } else {
                "Holds $e3Name ($([char]0x20AC)$($e3Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo) but $usageLead255$mbxNote, and no archive is in use."
            }
            # PR S4 (assessment-text plan, Task 4). Two changes, both text-only:
            #
            # (1) MONEY SENTENCE LAST. The plan's renderer contract is that the money
            #     sentence trails the string; this card used to put it at sentence 9 of 11,
            #     with the Copilot callout and the FU-12 activation note stacked after it.
            #     $copilotNote255 and $actNote255 now precede it. (v0.9.159 CLOSED the other
            #     half the owner had filed here: both renderers now carry a sixth
            #     extractAmount pattern for "Potential annual savings:", so this trailing
            #     sentence renders as the euro BADGE. Keep it LAST -- moving any note after
            #     it silently un-badges the figure again.)
            #
            #     Deliberately NO zeroed-arm guard on the label here, unlike 260's twin:
            #     $netAnnualSave is Max(0, ...) on both cards, but 255's cheapest priced
            #     delta is 13.91/mo (Office 365 E3 (no Teams) 19.79 -> Office 365 E1 (no
            #     Teams) 5.88) against at most 8.14/mo of add-back (Entra ID P1 6.41 + MDO P1
            #     1.73), so the floor is unreachable and a guard would be unfalsifiable code.
            #     (Lane B, B2: the Intune Plan 1 deduction can consume a figure the same way, and
            #     $mamNoFigure255 (set above) handles it -- that arm is reachable on a synthetic
            #     price list, where this floor still is not.)
            #     260's IS reachable (6.36 delta vs the same 8.14) -- and since the
            #     2026-08-28 owner decision, 260 SUPPRESSES that whole card rather than
            #     guarding the label: a fully netted seat is correctly licensed and
            #     reports nothing (see 260's netAnnualSave gate).
            #
            # (2) "Desktop app access and Plan 2 features may not be needed for this user."
            #     DROPPED as a restatement: the headline already says this account uses only
            #     web/mobile apps (no desktop), and the sentence before it already names what
            #     Office 365 E1 gives instead -- Exchange Plan 1 and SharePoint Plan 1 at a
            #     lower cost, which IS the Plan-2 trade. It also never floated to the end of
            #     the bullet list: "Desktop app access and Plan 2 features may" is a near-miss
            #     against the renderers' closed isAdvisory set ("Desktop app access may"),
            #     pinned as such in tests/HeatmapHtml.Tests.ps1.
            #
            # Lane B (B2): the last sentence follows the Intune leg. With no leg (or one that moves nothing) it is the money sentence above, byte for
            # byte. An UNKNOWN read withholds the saving, so the figure is a comparison and carries no label the euro badge matches; a deduction that
            # takes the whole saving (or has no price to deduct) leaves no figure to quote, only the reason in $complianceNote. The splice of the E5
            # cross-reference stays ONE (the braced form the pin on "every arm" counts), whatever the last sentence is.
            $moneyTail255 = "Potential annual savings: $([char]0x20AC)$($netAnnualSave.ToString('N2', [cultureinfo]::InvariantCulture))."
            if ($mamWithhold255) {
                $moneyTail255 = (Get-IntuneAppProtectionSentence -Leg $mamLeg255 -Form Conditional -Annual $netBeforeMam255).TrimStart()
            } elseif ($mamNoFigure255) {
                $moneyTail255 = ""
            }
            # Finding 27: stored OneDrive data not shown to fit prints no figure at all, whatever the Intune leg decided.
            if ($held255) { $moneyTail255 = "" }
            $rec.Text = "$lead$e1ActNote $e1Name provides web/mobile access, Exchange Plan 1 (50 GB), and SharePoint Plan 1 at a lower cost.$complianceNote$copilotNote255$actNote255$heldNote255 ${staleXref255}${e5Xref255}$moneyTail255"
            if ($mamNoFigure255 -or $held255) { $rec.Text = $rec.Text.TrimEnd() }   # no money sentence: nothing trails the last one
            $bookedPath255 = $true
            $rec.Savings = if ($mamWithhold255 -or $held255) { [decimal]0 } else { $netAnnualSave }
        } elseif ($exoDataVerified255 -or $holdAnswered255) {
            # Code-review follow-up (cubic): reached only when EXO IS verified (mailbox
            # data is real, so this branch cannot ALSO be the determined-no-mailbox case --
            # $mailboxSizeUnknown's own -not $holdAnswered255 clause means holdAnswered255
            # must be false to get here, so exoDataVerified255 is what's true) -- hold and
            # archive were already checked against REAL data at the guards above and came
            # back clear; only the mailbox SIZE measurement itself is missing. The old text
            # here asserted "Exchange Online mailbox data is not available", which is false
            # on this specific path and contradicted $mbxNote two clauses earlier naming the
            # real, narrower gap. Deliberately checked AFTER (not merged into) the broader
            # EXO-unverified branch below -- $mailboxSizeUnknown is ALSO true whenever EXO
            # itself is unverified (a null size with no verified data at all), and that
            # broader, genuinely-unmeasured case must keep the original wording.
            $rec.Text = "Holds $e3Name ($([char]0x20AC)$($e3Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo) but $usageLead255$mbxNote.$e1ActNote ${staleXref255}${e5Xref255}If mailbox size is confirmed under 50 GB, $e1Name provides web/mobile access, Exchange Plan 1 (50 GB), and SharePoint Plan 1 at a lower cost$freeClause255.$complianceNote"
            $rec.Savings = 0
        } else {
            $rec.Text = "Holds $e3Name ($([char]0x20AC)$($e3Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo) but $usageLead255$mbxNote.$e1ActNote Hold and archive state could not be verified this run (Exchange Online mailbox data is not available for this account) -- confirm no hold, retention policy or active archive applies first. ${staleXref255}${e5Xref255}If clear, $e1Name provides web/mobile access, Exchange Plan 1 (50 GB), and SharePoint Plan 1 at a lower cost$freeClause255.$complianceNote"
            $rec.Savings = 0
        }
        # FU-12: the twin of 190-Arbitrage's identical addition, byte-identical wording. This
        # card's "(no desktop)" claim in $lead is
        # inferred from the M365 Apps USAGE report (opened in the window); the Activations
        # report -- collected on the same run and never read here -- says whether desktop
        # Office is INSTALLED and activated, which is what a move to Office 365 E1 would
        # deactivate. TEXT-ONLY by decision: the figure is unchanged on every path.
        #
        # $actNote255 itself is built ONCE above the Cloud PC block (cubic PR #190 P2 --
        # that block's card makes the same web/mobile-only claim and returns before this
        # line, so it appends the same note there).
        #
        # PR S4: the booked branch already carries it, positioned BEFORE its trailing money
        # sentence (the renderer chips only a trailing figure). The wording is untouched --
        # it is byte-identical with 190-Arbitrage's twin and drift-guarded as such.
        if (-not $bookedPath255) { $rec.Text += "$actNote255$heldNote255" }
        # Lane B (B2): a deduction, a policy whose reach is open, and an UNKNOWN read are each evidence of less strength than the figure alone.
        $rec.Confidence = if ($compAddon -gt 0 -or $mailboxSizeUnknown -or -not ($exoDataVerified255 -or $holdAnswered255) -or $mamForcesReview255 -or $held255) { 'Review' } else { 'Medium' }
        $rec.Tier = 2
        # BF-146 producer stamp (batch-B class (b)). $userE3 is the FIRST held E3Suites
        # spelling (:36) and everything downstream -- price, target, netting, name -- keys on
        # it, so a consumer deferring to E3_TO_E1 needs that spelling named rather than the
        # tag alone: a seat can hold two E3-family licences and a claim on the other one must
        # not delete this finding. Held spelling, never the canonical family (:269 resolves a
        # family only to choose a netting branch, never to identify the seat).
        #
        # BOOKED PATH ONLY, keyed on the figure rather than on the branch, because more than
        # one thing can zero it: the two hedged arms above (EXO unverified, mailbox size
        # unmeasured), stored OneDrive data not shown to fit (finding 27, $odBlocked255), the
        # Intune app-protection leg (a read that withholds the saving, a deduction that takes
        # the whole figure, or no Intune Plan 1 price to deduct) and a compliance add-on that
        # nets the whole delta away through the Max([decimal]0, ...) clamp where
        # $netAnnualSave is first set. The Cloud PC block card returns earlier with Savings 0
        # and is likewise unstamped.
        if ($rec.Savings -gt 0) { $rec.Metadata.FlaggedSkus = [string[]]@($userE3) }
        # Register item 36: only a BOOKED move withdraws 070's claim on the licences that stay with Office 365 E1. A held or hedged card moves nothing, and 070's claim stands: the engine step reads this card's saving.
        # Invoke-Scenarios settles it after its hold steps (Helpers' Complete-LoaMoveClaim): a hold can still take this card's saving.
        if (@($keptDuplicates255).Count -gt 0 -or $reattributed255.Count -gt 0) { $rec.Metadata['PendingKeptDuplicates'] = @{ Skus = [string[]]@($keptDuplicates255); MovedSku = [string]$userE3; TargetSku = [string]$e1Sku; Reattributed = $reattributed255 } }
        if ($ctx.CaScopeEvidence -and $userE3Family -in 'SPE_E3','MICROSOFT365_E3' -and $srcBundlesEntraP1 -and -not $survivesCa255) {
            $rec.Metadata.CaScopeNote = (Get-LoaCaEvidenceView $ctx).General.Note
            $rec.Metadata.CaReplacement = $addCa
        }
        if ($tenant -and $tenant['IncludeAssessmentText']) { $rec.Metadata.Presentation = @{ Target=$e1Name; Comparison=$(if ($rec.Savings -eq 0 -and -not $mamNoFigure255 -and -not $held255 -and -not $bookedPath255) { $netAnnualSave }) } }
        # Finding 27: a storage-blocked card is an advisory no remediation package acts on (R1), and names the suite it priced so 256 stands down on that suite.
        if ($odBlocked255) { $rec.Metadata['RemediationIneligible'] = $true; $rec.Metadata['OneDriveFitBlockedSku'] = [string]$userE3 }
        # The DLP right: the same advisory shape. 256 stands down on the named suite, and 271 drops its generic closing.
        if ($dlpBlocked255) { $rec.Metadata['RemediationIneligible'] = $true; $rec.Metadata['ExchangeDlpBlockedSkus'] = [string[]]@($userE3) }
        return $rec
    }
}
