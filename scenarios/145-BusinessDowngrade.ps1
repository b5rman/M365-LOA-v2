# 145-BusinessDowngrade.ps1 - Business Standard -> Basic downgrade
# Source: M365-LOA.ps1 lines 5689-5720
@{
    Tag = 'BIZ_DOWNGRADE'; Category = 'Business Downgrade'; Tier = 2; Confidence = 'Medium'; Priority = 145
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        # Defer when 010 has claimed this account for license REMOVAL (DISABLED_ACCOUNT /
        # DISABLED_ACCOUNT_REVIEW / DISABLED_SHARED_MAILBOX / INACTIVE_HOLD) -- a downgrade
        # rec on top would contradict it and double-claim savings. Replaces the narrow
        # literal 'DISABLED_ACCOUNT' check, which missed 010's sub-tag variants.
        if (Test-DisabledForRemoval $priorResults) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null }
        if ($ctx.IsAdmin -and -not $ctx.IsLowPrivAdmin) { return $null }
        # Audit finding 07: a high-privilege role whose holders are not all known could apply to this account (a low-privilege admin included), so
        # nothing shows the account may take this change. An unread low-privilege role alone does not stop it.
        if (Test-LoaAdminStatusUnresolved -Ctx $ctx -HighPrivilegeOnly) { return $null }
        if (-not $tenant -or -not $tenant.SkuData) { return $null }
        # Deep-review DR-020e follow-up: 080-FrontlinePipeline now recognizes Business
        # Premium/Standard as a premium suite via Get-PremiumSuiteSet -IncludeBusinessFamily
        # (it previously never matched here at all -- see 080's own updated comment), so
        # both scenarios can independently propose a downgrade off the SAME
        # O365_BUSINESS_PREMIUM-family license. Joins the established frontline-consumer
        # deference pattern used by 180/245/250/255/256/270/271 so this account is not
        # offered two contradictory downgrade targets for the same seat.
        if ($priorResults.ContainsKey('FRONTLINE') -or $priorResults.ContainsKey('FRONTLINE_RESCUE') -or
            $priorResults.ContainsKey('FRONTLINE_BLOCKED')) { return $null }
        # Suppress if already flagged for removal by Tier 1
        if ($priorResults.ContainsKey('DORMANT') -or
            $priorResults.ContainsKey('DORMANT_ADMIN') -or $priorResults.ContainsKey('AUTOMATION_ACCOUNT') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $priorResults.ContainsKey('NEVER_SIGNED_IN') -or $priorResults.ContainsKey('ONBOARDING_WATCH')) { return $null }

        # GUEST_REVIEW (2026-09-03 same-seat sweep, 2 measured seats): 125-GuestReview books
        # the guest's residual whole stack, and at Priority 125 it runs BEFORE this scenario
        # -- so its Get-PriorClaimedSkus netting cannot see this card's claim and it emits no tag
        # the chain above was keying on. A Business Standard -> Business Basic downgrade of a
        # licence 125 says the guest should not hold at all is void advice, and both cards
        # being Tier 2 means OutputWriter sums them (the matrix measured 110.88 + 76.44 on a
        # 152.88 stack).
        #
        # SAVINGS-AWARE (class-(a) rule): 125's free-SKU and unpriced-dependency arms book 0
        # -- the second because it could not quantify the alternative stack -- and there this
        # scenario's own measured downgrade stands.
        if ($priorResults.ContainsKey('GUEST_REVIEW') -and
            (@($priorResults['GUEST_REVIEW'] | Where-Object { $_.Savings -gt 0 }).Count -gt 0)) { return $null }

        # 2026-07-16: savings-vs-compliance fork labeling. BIZ_DOWNGRADE (this scenario) and
        # SECURITY_GAP (140, runs first at Priority 140) can both fire on the same Business
        # Standard user -- the downgrade is the cost-reduction route, the security upgrade is
        # the compliance-investment route. Neither is wrong; the card must say they are
        # alternatives, not read as if the tool disagrees with itself. Appended only to the
        # REAL (priced) downgrade branch below, not the BIZ_BASIC_REVIEW price-guard/data-
        # missing branches, which carry no savings figure to be an alternative TO.
        #
        # PR S4 (assessment-text plan, Task 4): TWO sentences -> ONE, 36 rendered words.
        # Every fact the pair carried survives -- both route labels (pinned), the fact that
        # the downgrade does not close the protection gap, and that the Business Premium
        # upgrade path supersedes it. Dropped: "they are alternatives", which the two route
        # labels plus "does not close that gap" already say.
        $securityForkNote = if ($priorResults.ContainsKey('SECURITY_GAP')) {
            " This downgrade is the cost-reduction route; a separate protection-gap assessment on this user is the compliance route -- the downgrade does not close that gap, and does not apply if the Business Premium upgrade is chosen instead."
        } else { "" }

        $businessStandardSkus = $tenant.SkuData.BusinessStandardSkus
        $hasBizStandard = @($ctx.SkuList | Where-Object { $_ -in $businessStandardSkus }).Count -gt 0
        if (-not $hasBizStandard) { return $null }

        # FU-14: REPORT-level, not the per-user row. `-not $ctx.M365App` conflated "the
        # m365AppDetail report did not download" with "this user has no row in it" -- and the
        # second is a MEASURED zero (BF-109), not missing data. On a healthy run this card told
        # the reader that data was missing when it was not; the seat now falls through to the
        # ordinary assessment, which needs measured web/mobile use to propose anything and
        # otherwise stays silent. The card itself is unchanged for the state it was written
        # for. Byte-identical token read to 255:292 / 256:451 / 280:110 / 050:123 / 080:122.
        $m365AppMeasured145 = ($tenant.ContainsKey('AvailableData') -and
                               @($tenant.AvailableData) -contains 'M365AppUsageData')
        if (-not $m365AppMeasured145) {
            $rec = [Recommendation]::new()
            $rec.Tag = 'BIZ_BASIC_REVIEW'
            $rec.Text = "Has Business Standard but M365 app platform usage data is missing. Review desktop app dependency before considering a downgrade."
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
            return $rec
        }

        if (-not $ctx.UsesDesktop -and ($ctx.UsesWeb -or $ctx.UsesMobile)) {
            $stdSku   = ($ctx.SkuList | Where-Object { $_ -in $businessStandardSkus } | Select-Object -First 1)
            # cubic r4 P1 (single-claimant, PR #49 convention): when 070 already claimed
            # the Standard seat itself (covered by a bigger co-held suite), its full-cost
            # removal claim owns this seat -- a downgrade delta here would double-book the
            # euros and contradict the duplicate finding's advice.
            if (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE', 'DUPLICATE_REVIEW') -Sku $stdSku) { return $null }
            # RC4: a no-Teams (EEA-unbundled) Business Standard holder must be downgraded to
            # no-Teams Business Basic, not the with-Teams O365_BUSINESS_ESSENTIALS.
            $noTeamsStd = $tenant.SkuData.BusinessStandardNoTeamsSkus
            $isNoTeams = $noTeamsStd -and ($stdSku -in $noTeamsStd)
            $basicSku = if ($isNoTeams) { 'Microsoft_365_Business_Basic_EEA_(no_Teams)' } else { 'O365_BUSINESS_ESSENTIALS' }
            $stdPrice = Get-SkuMonthlyPrice $stdSku
            $basicPrice = Get-SkuMonthlyPrice $basicSku

            # Batch 3 Item 12 + cubic r1 P1 + r2: co-held Basic detection runs BEFORE the
            # price guard so the unpriced (BIZ_BASIC_REVIEW) path carries the note too.
            # Variant rule (r2, asymmetric): a with-Teams Basic is a superset and is a
            # valid retained seat for BOTH Standard variants; a no-Teams Basic is only
            # valid under a no-Teams Standard (naming it under a with-Teams Standard
            # would silently drop the Teams entitlement -- that case gets NO note).
            $bdBizBasicWithTeams = @('O365_BUSINESS_ESSENTIALS', 'SMB_BUSINESS_ESSENTIALS', 'M365_BUSINESS_BASIC')
            $bdBizBasicNoTeams   = @('Microsoft_365_Business_Basic_(no Teams)', 'Microsoft_365_Business_Basic_EEA_(no_Teams)')
            $bdVariantBasics = if ($isNoTeams) { $bdBizBasicNoTeams + $bdBizBasicWithTeams } else { $bdBizBasicWithTeams }
            $bdHeldBasic = @($ctx.SkuList | Where-Object { $_ -in $bdVariantBasics }) | Select-Object -First 1
            # cubic r2 (third-suite case): 070's DUPLICATE claim may attribute the Basic to
            # a bigger co-held suite (e.g. SPB), in which case the Basic seat itself may be
            # the one to remove -- stay neutral about retention and point at the covering
            # finding instead of assuming a Standard/Basic-only overlap.
            # PR S4 (assessment-text plan, Task 4): the CLAIMED variant was two sentences
            # (the first 45 rendered words, the run's longest); it is now ONE sentence that
            # keeps the retention-NEUTRALITY clause the cubic-r2 comment above mandates --
            # the S4 verify round caught its first draft dropping "may need removal rather
            # than retention" as a supposed restatement while the money sentence below
            # argues the retention case, tilting the card. 35 rendered words (38 at the
            # longest no-Teams Basic name). The unclaimed variant is unchanged in substance
            # and keeps its own "not acquiring a new Basic seat" wording, which is also what
            # the unpriced BIZ_BASIC_REVIEW branch renders -- that branch consumes
            # $bdCoHeldCore ALONE, so the practical action has to live here rather than only
            # in the money sentence.
            $bdCoHeldCore = if ($bdHeldBasic) {
                if (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE', 'DUPLICATE_REVIEW') -Sku $bdHeldBasic) {
                    " A $(Resolve-SkuFriendlyName $bdHeldBasic) seat is already assigned but flagged as redundant by the duplicate-license assessment -- review that finding's covering license before choosing this route; the Basic seat may need removal rather than retention."
                } else {
                    " A $(Resolve-SkuFriendlyName $bdHeldBasic) seat is already assigned to this user -- if this downgrade route is chosen, the practical action is removing the Standard seat, not acquiring a new Basic seat."
                }
            } else { "" }

            # RC6 ord 52: ctx.UsesDesktop reflects only the 5 Office desktop apps
            # (Outlook/Word/Excel/PowerPoint/OneNote) -- it says nothing about the Teams
            # desktop client, which is tracked as a separate signal (ctx.TeamsUsesDesktop,
            # from the Teams Device Usage report). "(no desktop)" read as a blanket claim
            # that could falsely imply Teams desktop was unused too.
            $desktopNote = "shows no desktop Office app usage (Outlook, Word, Excel, PowerPoint, OneNote -- web/mobile only)"
            # CodeRabbit (pre-merge): the no-Teams target SKU does NOT bundle Teams, so
            # claiming "Business Basic still includes it" here would be false and could
            # mislead an admin into removing a Teams-desktop user's Teams entitlement
            # without realizing it. Only the with-Teams target gets the unaffected note;
            # the no-Teams target gets an explicit warning instead.
            $teamsDesktopNote = if ($ctx.TeamsUsesDesktop -and $isNoTeams) {
                " Note: the target Business Basic SKU does NOT include Teams -- verify this user's Teams desktop usage is accounted for (e.g. a separate Teams license) before downgrading."
            } elseif ($ctx.TeamsUsesDesktop) {
                # Task C9 fix wave 1 (FIX 2): resolved via Resolve-SkuFriendlyName -- $basicSku
                # is already in scope on this branch and is resolved dynamically two sentences
                # later in this same rec.Text ("A downgrade to $(Resolve-SkuFriendlyName
                # $basicSku)..."); the prior hardcoded literal named the same product two
                # different ways in one card, exactly the naming-drift class this repo's
                # resolver-only rule exists to prevent (WIN_DEF_ATP/MDATP_XPLAT P1/P2 swap
                # precedent). Text is byte-identical today -- Resolve-SkuFriendlyName
                # 'O365_BUSINESS_ESSENTIALS' already returns "Microsoft 365 Business Basic".
                " The Teams desktop client is unaffected by this downgrade -- $(Resolve-SkuFriendlyName $basicSku) still includes it."
            } else { "" }

            # Price-guard (repo convention 106/232/026): surface a Review note naming the real
            # target rather than a garbage delta off a 0 price.
            # CAND-3 comment correction (batch C2): this used to say the EEA no-Teams Standard
            # variants have no price row. Stale -- all three are priced at 10.83, so this
            # branch is no longer reachable for them and the guard is now purely defensive.
            if ($stdPrice -le 0 -or $basicPrice -le 0) {
                $rec = [Recommendation]::new()
                $rec.Tag = 'BIZ_BASIC_REVIEW'
                $rec.Text = "Has $(Resolve-SkuFriendlyName $stdSku) and $desktopNote. A downgrade to $(Resolve-SkuFriendlyName $basicSku) may be worth considering, but this suite is not in the price catalogue -- review the price delta once current pricing is confirmed.$teamsDesktopNote$bdCoHeldCore"
                $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
                return $rec
            }
            $savings = [math]::Round($stdPrice - $basicPrice, 2)
            if ($savings -le 0) { return $null }

            # 090-TeamsUnbundling (Priority 90, runs first) may already have proposed a
            # no-Teams suite swap for the SAME Business Standard seat (090's trigger list
            # includes M365_BUSINESS_STANDARD/O365_BUSINESS_PREMIUM/SMB_BUSINESS_PREMIUM --
            # the same partnumbers this scenario's own BusinessStandardSkus set targets) --
            # both mutually exclusive Tier-2 downgrades, summed by OutputWriter without
            # this guard. SAVINGS-AWARE + SKU-PRECISE (matches 090's own Metadata.FlaggedSkus
            # against $stdSku, not just the tag -- a user could hold a second, different
            # Teams-bundled suite that 090 claimed instead). Placed HERE, not earlier
            # (cubic PR #142 follow-up): the two Review-only branches above (missing
            # M365App data, unpriced target) carry no savings and don't conflict with
            # 090's claim at all -- gating them too silently dropped a legitimate
            # informational card for no reason. Only the real, priced BIZ_DOWNGRADE below
            # can double-book euros with 090, so only it needs to defer.
            $teamsUnbundlingClaimed = $priorResults.ContainsKey('TEAMS_UNBUNDLING') -and
                (@($priorResults['TEAMS_UNBUNDLING'] | Where-Object { $_.Savings -gt 0 } |
                    ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus')) { $_.Metadata.FlaggedSkus } }) -contains $stdSku)
            if ($teamsUnbundlingClaimed) { return $null }
            # LEGACY_SERVICE (2026-10-02, the opposite-Exchange-routes follow-up; found by the round-1
            # review): 130 books this whole stack against one Exchange plan, so the Business Standard ->
            # Business Basic delta beside it books euros that replacement already counts -- a POP3-only
            # Business Standard account with Office-for-the-web use read 110.88 + 76.44 on a 152.88
            # stack. Placed HERE with the 090 defer, for the same reason (cubic, round 2): the two
            # Review-only cards above book nothing, so they double-count nothing, and the missing
            # app-data one bears on 130's own route too -- that route also drops the Office apps.
            # 195 carries the same predicate because this card's booked downgrade is what used to keep
            # 195's figure on its comparison-only fork. Savings-aware.
            if (Test-LegacyServiceReplacementBooked $priorResults) { return $null }
            # FORWARDING_MAILBOX (2026-10-05, the downgrades beside the forward-only reclaim): 135's
            # Mail Contact conversion frees this whole stack, so the Business Standard -> Business
            # Basic delta beside it books euros the conversion already counts. Placed with the term
            # above, for the same reasons. Savings-aware.
            if (Test-ForwardingReclaimBooked $priorResults) { return $null }

            $annSavings = [math]::Round($savings * 12, 2)

            # Whole-branch review fix: Savings books the conservative delta; the full
            # Standard cost is disclosed in prose (both-options pattern, 095/150).
            $bdStdAnnual = [math]::Round($stdPrice * 12, 2)
            # PR S4: "The savings figure above" no longer points anywhere -- the money
            # sentence now trails the disclosures so extractAmount can chip it, which puts
            # this note BEFORE the figure rather than after it. Reworded to name the booked
            # figure instead of its position; both euro facts (the conservative delta and the
            # full Standard cost) survive, in 26 rendered words.
            $coHeldBasicNote = if ($bdCoHeldCore) { "$bdCoHeldCore The booked figure is the conservative Standard-to-Basic delta; removing the Standard seat outright while keeping the assigned Basic seat would free the full Standard cost ($([char]0x20AC)$($bdStdAnnual.ToString('N2', [cultureinfo]::InvariantCulture))/yr)." } else { "" }

            # Activity volume context
            $bdActParts = [System.Collections.Generic.List[string]]::new()
            if ($ctx.EmailTotal -gt 0) { [void]$bdActParts.Add("$(Get-LoaCountPhrase -Count $ctx.EmailTotal -Singular 'email' -Plural 'emails')") }
            if ($ctx.TeamsTotal -gt 0) { [void]$bdActParts.Add("$(Get-LoaCountPhrase -Count $ctx.TeamsTotal -Singular 'Teams action')") }
            if ($ctx.ODTotal -gt 0) { [void]$bdActParts.Add("$(Get-LoaCountPhrase -Count $ctx.ODTotal -Singular 'OneDrive action')") }
            $bdActNote = if ($bdActParts.Count -gt 0) { " Activity: $($bdActParts -join ', ')." } else { "" }

            # Task C8 (2026-07-25) / fix wave 1 (2026-07-25): a co-held Microsoft 365
            # Copilot seat is disclosed on this priced branch. Microsoft 365 Business
            # Basic (either Teams variant) never carries desktop Office apps, so the
            # default (no-desktop) wording applies to both -- and both variants are
            # eligible Copilot bases for EITHER edition (full or Business), so
            # -TargetSku/-SkuData (FIX 2/3) always confirm eligibility for a held
            # Business-edition seat here, unlike 090's Enterprise/F-series targets.
            #
            # Fix wave 2 (CRITICAL, FIX 1): fix wave 1 read -TargetKeepsTeams from
            # ONLY $basicSku's own SkuData.SuiteIncludes membership of TEAMS1, not from
            # $isNoTeams directly -- correct for the with-Teams branch (with-Teams
            # Standard source -> with-Teams Basic target, both TRUE claims regardless
            # of anything else held), but wrong for the no-Teams branch: a no-Teams
            # Standard SOURCE ($stdSku, when $isNoTeams) never had Teams to begin with,
            # so a no-Teams Basic TARGET reading as "Teams surfaces would no longer be
            # available" misattributed a loss to a switch that took nothing away -- the
            # account never had it, and it was also blind to a co-held standalone Teams
            # SKU that would keep the account's Teams entitlement alive regardless of
            # $basicSku's own bundle. Get-TeamsContinuityForSwap -RequireSourceHadTeams
            # closes both: it checks the target's own bundle OR any other held SKU
            # (excluding $stdSku, which will not survive the downgrade) first (still
            # $true whenever it was before), and only when NEITHER survives does it
            # additionally ask whether $stdSku itself ever carried TEAMS1 -- $null (no
            # claim) when it did not, $false (a genuine loss) when it did.
            $bdTargetKeepsTeams = Get-TeamsContinuityForSwap -SkuList $ctx.SkuList -ReplacedSku $stdSku -TargetSku $basicSku -SkuData $tenant.SkuData -RequireSourceHadTeams
            $copilotNote145 = Get-CopilotCoHeldNote -SkuList $ctx.SkuList -TargetSku $basicSku -TargetName (Resolve-SkuFriendlyName $basicSku) -TargetKeepsTeams $bdTargetKeepsTeams -SkuData $tenant.SkuData

            $rec = [Recommendation]::new()
            # PR S4 (assessment-text plan, Task 4) -- MONEY SENTENCE LAST. extractAmount
            # (in M365-Heatmap.ps1) only lifts a TRAILING money sentence into the euro
            # badge, and this card used to emit "Savings: ..." in the MIDDLE with up to three
            # cross-route disclosures stacked after it -- so every disclosure-stacked card
            # rendered its figure as a buried mid-list bullet with no badge (6 such segments
            # on the 20260824 reference run). The three disclosures now precede it. The
            # figure, its label and its shape are untouched: "Savings: EURa/mo (EURb/yr)."
            # is extractAmount pattern 1, which is why this card chipped from the start.
            # (255's "Potential annual savings:" sat outside all five patterns until
            # v0.9.159 taught both renderers a sixth; it chips now too.)
            $rec.Text = "Has $(Resolve-SkuFriendlyName $stdSku) ($([char]0x20AC)$($stdPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) but $desktopNote.$teamsDesktopNote$bdActNote A downgrade to $(Resolve-SkuFriendlyName $basicSku) ($([char]0x20AC)$($basicPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) may be worth considering.$securityForkNote$coHeldBasicNote$copilotNote145 Savings: $([char]0x20AC)$($savings.ToString('N2', [cultureinfo]::InvariantCulture))/mo ($([char]0x20AC)$($annSavings.ToString('N2', [cultureinfo]::InvariantCulture))/yr)."
            $rec.Savings = $annSavings; $rec.Confidence = 'Medium'; $rec.Tier = 2
            # BF-146 producer stamp (batch-B class (b)). This scenario prices the FIRST held
            # Business Standard spelling ($stdSku, :56) and no other, so a later consumer
            # asking "did 145 already claim THIS seat" needs the spelling named -- a tag-wide
            # check would delete an unrelated Standard seat's finding on a two-seat co-hold.
            # BOOKED PATH ONLY: the two BIZ_BASIC_REVIEW arms above (missing app-platform
            # data, unpriced pair) return before this line and stay unstamped, because a
            # hedge claims nothing and must not shrink 125-GuestReview's netting.
            $rec.Metadata.FlaggedSkus = [string[]]@($stdSku)
            return $rec
        }

        return $null
    }
}
