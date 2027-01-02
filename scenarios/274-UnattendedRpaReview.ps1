# 274-UnattendedRpaReview.ps1 - Unattended/RPA license on a human-style user account
# (EX-10, three-state per expert ruling F7; corrected by EX-31/EX-32/EX-33, then
# narrowed by EX-37 and disclosed by EX-36 -- BUGS/expert-answers-2026-08-29.md).
#
# WHAT MICROSOFT ACTUALLY SAYS (EX-31). Ruling A4 -- that assigning an unattended/RPA
# license to a named human is itself an assignment breach -- is WRONG, and Microsoft Learn
# contradicts it verbatim on "Overview of the unattended robotic process automation with
# Microsoft 365 Apps for enterprise": "The account that's running an RPA unattended task
# must have a license for Microsoft 365 Apps for enterprise (unattended). The account can
# be a regular user account, a system/service account, or a robot account." The restriction
# Learn DOES impose is on USE, not on account type: "Each unattended license allows the use
# of the Microsoft 365 suite in only a single unique physical or virtual OSE for robotic
# process automation."
# Consequences, all live in the text below: moving the license to a dedicated bot identity
# is BEST PRACTICE, never a compliance requirement, and no card may imply otherwise; and
# the state-2 finding survives in essence -- a license scoped to one OSE for RPA does not
# cover a person's own use of Microsoft 365 -- but its framing is "this license does not
# cover your own use", never "this license may not sit on you".
# UNAFFECTED (EX-09): the unattended SKU still cannot satisfy a human's entitlement, so it
# is never a survivor in netting logic and its alias/suiteIncludes rows stay pinned absent.
# Everything here stays advisory and attributes the rule to Microsoft's terms
# (verify-with-reseller confidence class).
#
# Three states (F7):
#   State 1 -- the account holds OTHER paid licensing besides the unattended SKU: the
#             person is (or may be) covered by that, and where the unattended license
#             sits is a hygiene question. UNATTENDED_COHOLD, Tier 2 / Review / Savings 0.
#   State 2 -- the unattended SKU is the account's ONLY paid license AND a person's own
#             use of Microsoft 365 is evidenced: that use is not covered by this license.
#             UNATTENDED_HUMAN_USE, Tier 3 / Review / Savings 0 / ComplianceCost 0 --
#             deliberately 0: pricing the "proper USL" would be an invented figure
#             (110's B1 school); the text names what is needed instead.
#   State 3 -- disabled holder: 010-DisabledAccount already books that reclaim; this
#             scenario defers via Test-DisabledForRemoval and ships NO code for it.
# The enabled, unattended-only, NO-person-evidence shape is a bot correctly doing bot work
# under a human-style named account -- assignment hygiene, emitted under UNATTENDED_COHOLD
# in three arms: the audit's own automation verdict, a record that settles nothing either
# way, and a genuinely silent account.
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
        # 2026-10-09 route ruling: advice about using or fitting a licence that a booked whole-account route removes is void (Helpers' Test-WholeAccountRouteBooked: savings-aware, no hold-safe reading).
        if (Test-WholeAccountRouteBooked $priorResults) { return $null }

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
        # belongs there; here no unattended SKU may ever read as human cover -- EX-09's
        # never-a-survivor rule.)
        #
        # EX-32 (2026-08-29) -- WHY THE RESIDUAL IS NOT DISMISSED THROUGH PRICE.
        # The first version ignored a residual SKU whenever SkuData.FreeSkuSet contained it,
        # and SkuInventory.psm1's Get-TenantSkuInventory / Helpers.psm1's Initialize-SkuData build FreeSkuSet from the
        # explicit 0.00 rows of M365SkuPricing.csv ALONE. That is a PRICE set, not a
        # "licenses nobody" set. DEVELOPERPACK -- "Office 365 E3 Developer", a full user
        # subscription -- carries a 0.00 row, so a developer holding the unattended SKU
        # beside it was told at High confidence that the unattended license was their only
        # substantive one, on the very row whose Assigned Licenses column named the
        # Developer subscription. The original CRITICAL had re-opened through price.
        # The dismissal is now FAIL-CLOSED and needs BOTH conditions: the partnumber is on
        # the explicit list below AND it is priced 0.00. Priced, unpriced, unknown, or
        # free-but-unlisted all count as other licensing and route to the gentler card.
        # (The price half is the second lock, not the criterion: if Microsoft ever charges
        # for one of these, the SKU leaves FreeSkuSet and the card softens -- the safe
        # direction. Neither condition alone may dismiss anything.)
        #
        # EVERY ENTRY VERIFIED against the catalogue on 2026-08-29: each has an explicit
        # 0.00 row in M365SkuPricing.csv, none is in premiumSuites, none has a suiteIncludes
        # row or a planCapabilityAliases entry, and each friendly name identifies a free
        # self-service or tenant-service add-on that grants no Exchange mailbox, no Office
        # application, and no Teams/SharePoint/OneDrive user entitlement:
        #   FLOW_FREE                      Microsoft Power Automate Free
        #   FLOW_P2_VIRAL                  Power Automate Trial
        #   POWERAPPS_VIRAL                Microsoft Power Apps Plan 2 Trial
        #   POWERAPPS_DEV                  Microsoft Power Apps for Developer
        #   POWER_BI_STANDARD              Microsoft Fabric (Free)
        #   CCIBOTS_PRIVPREV_VIRAL         Microsoft Copilot Studio Viral Trial
        #   Power_Pages_vTrial_for_Makers  Power Pages vTrial for Makers
        #   RIGHTSMANAGEMENT_ADHOC         Rights Management Adhoc
        #   WINDOWS_STORE                  Windows Store for Business
        #   MCOPSTNC                       Communications Credits (a billing vehicle)
        #   MCOPSTNPP                      PSTN Usage Calling Plan (pay per minute, the same
        #                                  billing vehicle; it reads free only once it carries
        #                                  a 0.00 row, which is the owner's call -- 2026-10-12)
        #   PHONESYSTEM_VIRTUALUSER        Microsoft Teams Phone Resource Account
        # DELIBERATELY ABSENT, each for a stated reason -- an omission only ever softens a
        # card, so "unverified" costs a finding while a wrong dismissal costs a person:
        #   DEVELOPERPACK -- Office 365 E3 Developer IS a user subscription (the EX-32 repro).
        #   TEAMS_EXPLORATORY, Microsoft_Teams_Exploratory_Dept, TEAMS_FREE, STREAM -- these
        #     give a person real collaboration workloads, so whether they cover that person
        #     is exactly the question the gentler card asks instead of assuming an answer.
        #     (The pre-EX-32 header named TEAMS_EXPLORATORY as a co-hold that "licenses
        #     nobody's sign-in". That was the same faith-in-the-price-row mistake.)
        #   Microsoft_Entra_Suite_Step_Up_for_Microsoft_Entra_ID_P2 -- priced 7.80 since
        #     2026-10-11 (its 0.00 row was a placeholder, BF-034), so it is a paid licence and
        #     can never read as a free co-hold; it also carries a suiteIncludes row.
        #   Microsoft_Teams_Rooms_Basic, Dynamics_365_Customer_Insights -- out-of-scope
        #     products whose 0.00 rows this repo has not verified as a real list price
        #     (DYN365_BUSINESS_MARKETING's row was dropped on 2026-10-11, so it is unpriced).
        # Statement-form assignment, never `$x = if (...) { $set }`: an if-EXPRESSION
        # assignment ENUMERATES the HashSet and silently loses its OrdinalIgnoreCase
        # comparer (PR #199 cubic P1).
        $freeSkuSet274 = New-Object -TypeName 'System.Collections.Generic.HashSet[string]' -ArgumentList ([StringComparer]::OrdinalIgnoreCase)
        if ($tenant -and $tenant.SkuData -and $tenant.SkuData.ContainsKey('FreeSkuSet') -and $tenant.SkuData.FreeSkuSet) {
            $freeSkuSet274 = $tenant.SkuData.FreeSkuSet
        }
        $nonHumanFreeAddOns274 = New-Object -TypeName 'System.Collections.Generic.HashSet[string]' -ArgumentList ([StringComparer]::OrdinalIgnoreCase)
        foreach ($allowedFree274 in @('FLOW_FREE', 'FLOW_P2_VIRAL', 'POWERAPPS_VIRAL', 'POWERAPPS_DEV',
                                      'POWER_BI_STANDARD', 'CCIBOTS_PRIVPREV_VIRAL', 'Power_Pages_vTrial_for_Makers',
                                      'RIGHTSMANAGEMENT_ADHOC', 'WINDOWS_STORE', 'MCOPSTNC', 'MCOPSTNPP', 'PHONESYSTEM_VIRTUALUSER')) {
            [void]$nonHumanFreeAddOns274.Add($allowedFree274)
        }
        $otherSkus274 = @($ctx.SkuList | Where-Object { $_ -and -not (& $isUnattendedSku274 $_) })
        $otherPaidSkus274 = @($otherSkus274 | Where-Object {
            -not ($nonHumanFreeAddOns274.Contains($_) -and $freeSkuSet274.Contains($_))
        })
        $unattendedOnly274 = ($otherPaidSkus274.Count -eq 0)

        # WORDING ONLY -- this recognition list decides how confidently state 1 speaks, and
        # NEVER whether the state-2 accusation fires. A recognised human base (premium
        # suites alias-resolved, plus the lighter E1/F-series/Business Basic bases) gets
        # the "alongside a standard user license" card; anything else paid gets the card
        # that NAMES what is held and asks whether it covers the person. Emptying this list
        # may only make cards more tentative, never more accusing.
        $humanBaseLiterals274 = @('STANDARDPACK', 'DESKLESSPACK', 'SPE_F1', 'M365_F1', 'O365_BUSINESS_ESSENTIALS')
        $hasHumanBase274 = $false
        if ($otherPaidSkus274.Count -gt 0) {
            # Built only where it is read. On the state-2 path the residual is empty BY
            # DEFINITION ($unattendedOnly274 is that emptiness), so an unconditional call
            # made every accusation pay for a set build the loop below never touches.
            $premiumSet274 = Get-PremiumSuiteSet -SkuData $tenant.SkuData -IncludeBusinessFamily
            foreach ($sku in $otherPaidSkus274) {
                if (Test-IsPremiumSuite -Sku $sku -Set $premiumSet274 -SkuData $tenant.SkuData) { $hasHumanBase274 = $true; break }
                $canonical274 = Resolve-SkuCanonicalBase -Sku $sku -SkuData $tenant.SkuData
                if ($sku -in $humanBaseLiterals274 -or $canonical274 -in $humanBaseLiterals274) { $hasHumanBase274 = $true; break }
            }
        }

        # -- PERSONHOOD EVIDENCE (EX-33) -------------------------------------------------
        # This is the ONE gate that decides whether a named individual is told their own use
        # of Microsoft 365 is not covered, so every signal it reads has to be one a
        # correctly-working bot does NOT produce. The first version read "LastSignIn
        # non-empty OR ctx.HasAnyActivity" and BOTH halves were the bot's own output:
        # HasAnyActivity (UserContext.psm1:644) is EmailTotal/TeamsTotal/ODTotal/SPTotal
        # plus the desktop/web/mobile client flags, and an unattended Apps bot driving
        # Office inside its single OSE produces exactly those -- UsesDesktop most of all,
        # since that IS the pattern this SKU exists to license. Every active production bot
        # therefore funnelled into the accusing branch, which is this scenario's MAIN
        # population, not an edge case. And LastSignIn is "last sign-in ever on record", so
        # a human who signed in once to set the bot up two years ago kept the card alive
        # forever.
        #
        # (a) RECENCY. DaysSinceSignIn is declared [object] holding [int] or '' (Classes.psm1
        # :59-70) and `0 -ne ''` is $false in PowerShell -- the empty string coerces to the
        # LEFT operand's type -- so the `-ne ''` shape silently drops a SAME-DAY sign-in,
        # which was live money at 050:90. The canonical idiom is IsNullOrWhiteSpace on the
        # stringified value (215:50). The window is the run's own dormancy threshold, so
        # this card and 040 can never disagree about what "recent" means (040:27's idiom).
        $inactiveDays274 = if ($tenant -and $tenant.ContainsKey('InactiveSignInDays')) { $tenant.InactiveSignInDays } else { 30 }
        $hasSignInRecord274 = -not [string]::IsNullOrWhiteSpace([string]$ctx.LastSignIn)
        $signInAgeMeasured274 = -not [string]::IsNullOrWhiteSpace([string]$ctx.DaysSinceSignIn)
        $hasSignInEvidence274 = $hasSignInRecord274 -and $signInAgeMeasured274 -and ([int]$ctx.DaysSinceSignIn -lt $inactiveDays274)

        # (b) HUMAN-DISTINCTIVE ACTIVITY. Test-HasHumanTeamsSignal is this repo's own
        # discriminator (a real call, a private 1:1 chat, an organized meeting -- each needs
        # a live participant, not merely a process), and it is the WHOLE activity leg.
        # ODSynced, the UsesDesktop/UsesWeb/UsesMobile flags, and every mail counter are
        # deliberately NOT read here -- unattended Apps automation is precisely what
        # produces them.
        # EX-37 (2026-08-30) DELETED the former send-AND-read mail leg. Two reasons, both
        # this repo's own. First, 040:102-105 already classifies the field: "preview-pane
        # reads are partly automatic, so EmailRead is MEDIUM-strength evidence -- strong
        # enough to block an unqualified zero-activity claim, and it books no money of its
        # own." Every other consumer (030/040/050/080/081/091/100/135/170) reads it only to
        # SOFTEN or SUPPRESS a finding; this was the single site turning it into a Tier-3
        # accusation against a named person. Second, send-AND-read is not the hard
        # conjunction it looks like: an invoice or inbox-processing bot driving Outlook
        # produces exactly that pattern, and driving Office inside one OSE is the work this
        # license is bought for. Do NOT re-admit it -- pinned in tests/Scenarios.Tests.ps1.
        $hasHumanActivity274 = Test-HasHumanTeamsSignal -TeamsCalls $ctx.TeamsCalls -TeamsPrivateMsg $ctx.TeamsPrivateMsg -TeamsMeetingsOrganized $ctx.TeamsMeetingsOrganized

        # (c) THE AUDIT'S OWN AUTOMATION VERDICT wins outright (EX-29, subsumed here). When
        # the non-interactive sign-in log says this account's traffic is unattended
        # automation, nothing above is strong enough to name a person; the seat routes to
        # its own wording arm rather than to silence, so the card still states what was
        # found. DELIBERATELY NOT 030/040's shape, where a human Teams signal OVERRIDES the
        # Automation verdict: there the human signal protects the user FROM a Tier-1 reclaim,
        # here it would push them INTO a compliance card. The same evidence must break in
        # the direction that does not accuse.
        $niAutomation274 = ($ctx.NiSignatureVerdict -eq 'Automation')
        $hasPersonEvidence274 = (-not $niAutomation274) -and ($hasSignInEvidence274 -or $hasHumanActivity274)

        # House Oxford join, shared by the two places this card lists things.
        $joinNames274 = {
            param([string[]]$Names)
            if ($Names.Count -eq 0) { return '' }
            if ($Names.Count -eq 1) { return $Names[0] }
            if ($Names.Count -eq 2) { return "$($Names[0]) and $($Names[1])" }
            return ($Names[0..($Names.Count - 2)] -join ', ') + ", and $($Names[-1])"
        }

        if ($unattendedOnly274 -and $hasPersonEvidence274) {
            # State 2 -- a person's own use of Microsoft 365 is evidenced on an account whose
            # only license covers Microsoft 365 in ONE OSE for RPA. Compliance lane, no
            # invented euro figure, and no claim that the assignment itself is a breach
            # (EX-31 -- Learn permits a regular user account outright).
            # The conclusion clause must never outrun the evidence clause: on the
            # activity-only path the card previously cited "their sign-ins" right after
            # declining to claim one (the S1-S6 cross-sentence-coherence class), so evidence
            # and claim are chosen together in one branch.
            # Name the signals that actually fired, so the reader can check the claim against
            # their own knowledge of the account rather than take it on trust. Built ABOVE the
            # branch because BOTH legs need it: the sign-in leg drops its disclosure when a
            # Teams signal is present, so that leg has to name the signal it is relying on.
            $humanSignals274 = @()
            if ($ctx.TeamsCalls -gt 0) { $humanSignals274 += (Get-LoaCountPhrase -Count $ctx.TeamsCalls -Singular 'Teams call') }
            if ($ctx.TeamsPrivateMsg -gt 0) { $humanSignals274 += (Get-LoaCountPhrase -Count $ctx.TeamsPrivateMsg -Singular 'private Teams chat message') }
            if ($ctx.TeamsMeetingsOrganized -gt 0) { $humanSignals274 += (Get-LoaCountPhrase -Count $ctx.TeamsMeetingsOrganized -Singular 'organized Teams meeting') }

            if ($hasSignInEvidence274) {
                # The count is full elapsed days: 0 can be yesterday's date, so never 'today'.
                $signInAge274 = if ([int]$ctx.DaysSinceSignIn -le 0) { 'less than a day ago' } else { "$(Get-LoaCountPhrase -Count ([int]$ctx.DaysSinceSignIn) -Singular 'day') ago" }
                # THE EVIDENCE CLAUSE MUST NAME WHATEVER THE DISCLOSURE BELOW LEANS ON. This arm
                # is tested first, so an account with a recent sign-in AND a live Teams signal
                # lands here; the $limitNote274 gate then drops the sign-in hedge BECAUSE of the
                # Teams signal. Citing the sign-in alone would leave the reader an unhedged
                # sign-in-only clause -- the one form lines below say must not stand on its own,
                # since a robot logon is indistinguishable from a person's -- with the fact that
                # actually carries the finding never stated.
                $evidence274 = if ($hasHumanActivity274) {
                    "an interactive sign-in was recorded $signInAge274 (last: $($ctx.LastSignIn)), and this account also shows $(& $joinNames274 $humanSignals274)"
                } else {
                    "an interactive sign-in was recorded $signInAge274 (last: $($ctx.LastSignIn))"
                }
                $claim274 = "It does not cover a person's own use of Microsoft 365, so anyone working from this account would need their own subscription."
                # EX-36 (2026-08-30) -- DISCLOSE WHAT THIS LEG CANNOT SEE. The Automation
                # rescue above is STRUCTURALLY UNREACHABLE here: NiSignatureVerdict is only
                # written for UPNs Get-NiCandidateUpns returns, and that collector skips an
                # account whose interactive sign-in is fresh ("interactive is fresh",
                # SignInLogCollection.psm1) -- the exact complement, on the exact threshold,
                # of $hasSignInEvidence274. So on this leg the verdict is always '' and
                # nothing can route the card away.
                # And the population is real: Learn's "Run unattended desktop flows"
                # documents certificate auth OR "sign-in credentials with Network Level
                # Authentication", requires Entra authentication for RDP, and its error
                # table maps WindowsIdentityIncorrect to a Microsoft Entra account -- while
                # Learn defines an interactive sign-in as one where "a user provides an
                # authentication factor", which that path supplies. Learn does not say which
                # log the logon lands in, and THAT unresolved ambiguity is why this is a
                # disclosure rather than a suppression: the card keeps its value (the reader
                # can check) but must not sound certain. The sentence states a limit of the
                # AUDIT'S EVIDENCE, never a hedge about the customer's estate, and it stays
                # on this leg alone -- the activity leg rests on Teams signals, which are
                # stronger.
                # GATED ON THE ABSENCE OF THE OTHER LEG. Personhood is (sign-in OR Teams) and this
                # arm is tested first, so an account with BOTH a recent sign-in and a live Teams
                # signal would otherwise be told the finding "rests on the sign-in record alone" --
                # false, and false on precisely the population where the finding is STRONGEST. The
                # disclosure exists because a robot logon is indistinguishable from a person's; a
                # human Teams signal is the thing that distinguishes them, so where one exists the
                # limit does not apply and stating it would gut a sound finding.
                # TWO SENTENCES, not one joined by ' -- ': cleanBody rewrites that separator to a
                # comma before the dashboards split on (?<=[.!?])\s+(?=[A-Z0-9]), so the joined
                # form rendered as a comma splice inside one bullet. As two sentences each half
                # lands as its own bullet and the boundary is real. The "rests on the sign-in
                # record alone" half is only TRUE because of the gate above -- with a Teams
                # signal present it would be a false statement about the audit's own evidence.
                $limitNote274 = if ($hasHumanActivity274) { '' } else {
                    " An unattended robot can sign in with this account's own credentials, so a recorded sign-in cannot be told apart from the automation's own logon. This finding rests on the sign-in record alone."
                }
            } else {
                $evidence274 = "this account shows $(& $joinNames274 $humanSignals274)"
                $claim274 = "It does not cover a person's own use of Microsoft 365, so that recorded use would need its own subscription."
                # EX-38 (owner decision 2026-08-30): this leg gets its OWN disclosure, for the
                # same reason EX-36's exists and stated at the same strength. EX-37 deleted the
                # mail leg, so Test-HasHumanTeamsSignal is now the SOLE activity evidence --
                # it went from carrying half this leg to carrying all of it. Its three signals
                # (a call, a private 1:1 chat, an organized meeting) were chosen in 030/040 to
                # STOP a false automation reclaim of a human, where a wrong "human" reading is
                # cheap. Here they TRIGGER a named accusation, where a wrong "human" reading is
                # the expensive direction, and Power Automate's "Post message in a chat" and
                # "Create a Teams meeting" actions post as the connection user -- incrementing
                # TeamsPrivateMsg and TeamsMeetingsOrganized with nobody at the keyboard.
                # Disclosing one leg's limit while staying silent on the other would tell the
                # reader the quieter evidence is the weaker one, which is backwards.
                # Two sentences, no inline ' -- ', for the same cleanBody reason as above.
                $limitNote274 = " A Teams message or meeting can also be raised by an automated flow running as this account. Confirm the activity above was a person before treating it as their own use."
            }
            $rec = [Recommendation]::new()
            $rec.Tag = 'UNATTENDED_HUMAN_USE'
            $rec.Category = 'Unattended License Compliance'
            # The closing pair keeps the two questions apart (EX-31): the SUBSCRIPTION is
            # the finding, and where the unattended license sits is best practice beside it.
            # A Tier-3 card that recommends the move without saying which is which reads as
            # though the assignment were the breach, which is the A4 error this file exists
            # to correct.
            $rec.Text = "This account's only substantive license is $unattendedName274, an unattended/RPA license, yet $evidence274. An unattended license covers Microsoft 365 use in a single device or virtual machine, for robotic process automation only. $claim274$limitNote274 Review whether a standard user subscription should be assigned for that use. Moving the unattended license to a dedicated bot or service identity is good practice, though Microsoft's terms allow an unattended license on a regular user account -- verify the assignment terms with your reseller."
            # Confidence Review, not High (EX-33): the signals above are the best this audit
            # holds, but none of them PROVES a person rather than a well-behaved bot. A card
            # that names an individual states its own evidence strength honestly.
            $rec.Savings = 0; $rec.ComplianceCost = 0; $rec.Confidence = 'Review'; $rec.Tier = 3
            return $rec
        }

        $rec = [Recommendation]::new()
        $rec.Tag = 'UNATTENDED_COHOLD'
        if ($hasHumanBase274) {
            # State 1 -- the person is covered by a standard license, so the only live
            # question is where the unattended license sits. Best practice, NOT a breach
            # (EX-31): Learn permits a regular user account explicitly, and the real
            # constraint is the single-OSE scope of the license itself.
            $rec.Text = "This account holds $unattendedName274 alongside a standard user license. Microsoft's terms allow an unattended license to sit on a regular user account, so this is an assignment-hygiene review rather than a compliance gap. Each unattended license covers Microsoft 365 use in a single device or virtual machine, for robotic process automation only. Consider moving the unattended license to a dedicated bot or service identity, which keeps the automation's single-machine rights separate from the person's own use -- verify the assignment terms with your reseller."
        } elseif (-not $unattendedOnly274) {
            # State 1, unrecognised residual -- other paid licensing IS assigned, but this
            # audit does not classify it as a user base suite. Name it and ask; never
            # accuse. Up to three names, then a count, so a large stack stays readable.
            # Oxford "and" on the last item, the house join (Get-TeamsDependentAddonNote).
            $otherNames274 = @($otherPaidSkus274 | ForEach-Object { Resolve-SkuFriendlyName $_ })
            if ($otherNames274.Count -gt 3) {
                $otherNames274 = @($otherNames274[0..2]) + @("$($otherNames274.Count - 3) more")
            }
            $otherNamesText274 = & $joinNames274 $otherNames274
            $rec.Text = "This account holds $unattendedName274, an unattended/RPA license, alongside $otherNamesText274. Microsoft's terms allow an unattended license to sit on a regular user account, so this is an assignment-hygiene review rather than a compliance gap. Each unattended license covers Microsoft 365 use in a single device or virtual machine, for robotic process automation only. Review whether the rest of this account's licensing covers the person's own use, and consider moving the unattended license to a dedicated bot or service identity -- verify the assignment terms with your reseller."
        } elseif ($niAutomation274) {
            # Unattended-only, and the audit's OWN non-interactive sign-in profiling reads
            # this account as automation (EX-33's route-away arm). The silent-bot text below
            # would be false here -- there IS a record, it just is not a person's.
            # NiEvidence is the collector's pre-built sentence (leading space, scenarios
            # append it verbatim); Get-NiSignatureAssessment always emits it beside an
            # Automation verdict, and the fallback exists so the following clause can never
            # dangle on an empty string.
            $niNote274 = if (-not [string]::IsNullOrWhiteSpace($ctx.NiEvidence)) { $ctx.NiEvidence } else { " This run's non-interactive sign-in profiling read the account's traffic as unattended automation." }
            $rec.Text = "This account's only substantive license is $unattendedName274, an unattended/RPA license.$niNote274 On that evidence the account is doing the work this license was bought for, so this is assignment hygiene rather than a licensing gap. Microsoft's terms allow an unattended license on a regular user account. Consider moving the workload to a dedicated bot or service identity so the machine it runs on is unambiguous -- verify the assignment terms with your reseller."
        } elseif ($hasSignInRecord274 -or $ctx.HasAnyActivity) {
            # Unattended-only, something IS on record, but nothing on it separates a person
            # from the bot: a sign-in older than the run's own dormancy window, or activity
            # of exactly the kind unattended Apps automation produces. Saying "no sign-in or
            # workload activity is on record" here would be false, which is why this arm
            # exists at all rather than folding into the silent one.
            $traceParts274 = @()
            if ($hasSignInRecord274 -and $signInAgeMeasured274) {
                $traceParts274 += " The most recent interactive sign-in was $(Get-LoaCountPhrase -Count ([int]$ctx.DaysSinceSignIn) -Singular 'day') ago (last: $($ctx.LastSignIn)), outside this run's $inactiveDays274-day activity window."
            } elseif ($hasSignInRecord274) {
                $traceParts274 += " An interactive sign-in is on record (last: $($ctx.LastSignIn)), but its age could not be measured on this run."
            } else {
                $traceParts274 += ' No interactive sign-in is on record.'
            }
            if ($ctx.HasAnyActivity) {
                $traceParts274 += ' Workload activity is on record, but it is of the kind unattended automation also produces.'
            }
            $traceNote274 = ($traceParts274 -join '')
            $rec.Text = "This account's only substantive license is $unattendedName274, an unattended/RPA license.$traceNote274 Nothing on record separates a person's own use from the automation this license pays for. Microsoft's terms allow an unattended license on a regular user account, so this is assignment hygiene rather than a licensing gap. Consider moving the workload to a dedicated bot or service identity, and review whether anyone signs in to this account interactively -- verify the assignment terms with your reseller."
        } else {
            # Enabled, unattended-only, genuinely silent: a bot correctly doing unattended
            # work under a human-style named account -- assignment hygiene, not a shortfall.
            $rec.Text = "This account's only substantive license is $unattendedName274, and no interactive sign-in or workload activity is on record -- consistent with a bot correctly doing unattended work under a human-style named account. Microsoft's terms allow an unattended license on a regular user account, so this is assignment hygiene rather than a licensing gap. Consider moving the workload to a dedicated bot or service identity -- verify the assignment terms with your reseller."
        }
        $rec.Savings = 0; $rec.ComplianceCost = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
        return $rec
    }
}
