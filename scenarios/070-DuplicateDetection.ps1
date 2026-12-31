# 070-DuplicateDetection.ps1 - Duplicate suite coverage detection
# Source: M365-LOA.ps1 lines 4564-4630
# Detects: standalone SKUs that are already included in an assigned suite.
# Includes: alias resolution, suite-covers-suite, disabled plan awareness.

@{
    Tag        = 'DUPLICATE'
    Category   = 'Duplicate Coverage'
    Tier       = 2
    Confidence = 'High'
    Priority   = 70
    DependsOn  = @()
    Evaluate   = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)

        if (-not $ctx.IsLicensed) { return $null }
        # Defer to 010 when it claimed this account for license removal (not SHARED_MAILBOX_HOLD).
        if (Test-DisabledForRemoval $priorResults) { return $null }
        # Defer to 050-NoActivity (Priority 50) whenever it fired, whatever it booked. This defer is
        # presence-based on purpose (owner decision BF-051, 2026-08-15): 050's Tier-1 right-size
        # branches stamp Metadata.NoActRightsizeSave, and Build-UserRow takes a Tier-1 card's stamp
        # as the row's exact figure in place of the summed Tier-2 savings, so a duplicate card
        # beside one would show euros the row does not book. 050's released Cloud PC arm is Tier 2
        # and carries the stamp as a marker only (Build-UserRow reads it from Tier-1 cards, so that
        # row still sums); the defer stays presence-based there too, under the same decision. Do
        # not make this savings-aware. A card held over recent Copilot use carries no such stamp.
        # Audit finding 31: a card 050 held over recent Copilot use is no reason to stand down; this saving reads licenses, not use.
        if (Test-LoaIdleCardPresent $priorResults) { return $null }
        # A full-cost Tier-1 removal (030/040) already claims the user's entire AnnualCost,
        # so a partial duplicate-removal rec on the same row would be contradictory.
        # STALE_SIGNIN is deliberately excluded from this check -- see
        # Test-FullCostRemovalClaimed's docstring.
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        if (Test-FullCostRemovalClaimed $priorResults -HoldSafe) { return $null }
        # BF-015: 020-SharedMailbox (its Tier-2 netted / oversize / archive branches) and
        # 025-NonHumanPremium (MonthlyCost minus Exchange Online Plan 2) both price the WHOLE
        # account, which already absorbs the cost of any standalone SKU this scenario would
        # flag separately -- 025 even names those other SKUs in its own disclosure sentence.
        # Both are Tier 2, and OutputWriter SUMS every fired Tier<=2 rec, so a DUPLICATE rec on
        # the same row is a same-seat double-claim (capped at AnnualCost, still overstated).
        # SAVINGS-AWARE by design: 020's hold/retain branches and 025's blocked branches book
        # 0, which is a retain rather than a claim -- there the redundant standalone SKU is
        # still independently reclaimable and this scenario must stay live.
        foreach ($claimTag in 'SHARED_MAILBOX', 'SHARED_MAILBOX_HOLD', 'SHARED_MAILBOX_RETAIN', 'NON_HUMAN_PREMIUM') {
            if (-not $priorResults.ContainsKey($claimTag)) { continue }
            if (@($priorResults[$claimTag] | Where-Object { $_.Savings -gt 0 }).Count -gt 0) { return $null }
        }
        if ($ctx.SkuList.Count -lt 2) { return $null }
        if (-not $tenant -or -not $tenant.SkuData) { return $null }

        $suiteIncludes      = $tenant.SkuData.SuiteIncludes
        $skuCoverageAliases = $tenant.SkuData.SkuCoverageAliases
        # The sellable suites whose row cannot describe them (M365SkuData.json partialSuiteRows, read
        # by Initialize-SkuData into SkuData.PartialSuiteRows): the catalogue has no token for any
        # Purview service plan, so the Purview Suite's row, the Purview Suite (FLW)'s, the Purview
        # Suite for Business's and F5 Compliance's name only Defender for Cloud Apps (and, on F5
        # Compliance, the archive). Pass 2 below reads "every plan the child provides is in the
        # parent" off that row, and read Enterprise Mobility + Security E5 as fully covering the
        # 10.40 Purview Suite, and F5 Compliance (7.40) as including it (2026-10-13). For a member
        # of this set only Pass 1 decides: a parent's row that names the licence or its coverage
        # alias (the Microsoft 365 E5 family names the Purview Suite; F5 Security + Compliance
        # names F5 Compliance). Power Apps Premium is a member too (2026-10-25): its row names only its in-app Power
        # Automate plan, Flow_PowerApps_PerUser -- also the plan's Graph name -- so with that plan switched off the
        # all-plans-disabled arm below would call the licence redundant beside any suite. A catalogue without the key
        # gives an EMPTY set, never $null.
        $partialRows070 = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        if ($tenant.SkuData.Contains('PartialSuiteRows') -and $null -ne $tenant.SkuData.PartialSuiteRows) {
            foreach ($partialRow070 in @($tenant.SkuData.PartialSuiteRows)) { if ($partialRow070) { [void]$partialRows070.Add([string]$partialRow070) } }
        }
        # Exchange Online (Plan 2) bought on its own: a MAILBOX licence with a 100 GB primary
        # mailbox and archiving. Its bundle row lists only the archive, so the suite-covers-suite
        # test below needs the rest of the reason spelled out (2026-10-01).
        $exoPlan2Skus070    = @('EXCHANGEENTERPRISE', 'EXCHANGEENTERPRISE_FACULTY', 'EXCHANGEENTERPRISE_GOV')
        $exoPlan2QuotaGB070 = 100
        # Teams Rooms licences (2026-11-21, owner ruling). A Teams Rooms licence is a DEVICE licence: it licenses a shared meeting room system, not a person. Its
        # catalogue row is a handful of plans (Teams Rooms Pro: Teams Phone, Audio Conferencing, Intune and Entra ID P1) that Microsoft 365 E5 carries too, so Pass 2
        # below -- every plan the licence provides is in the other one -- read the Rooms licence as fully covered by Microsoft 365 E5 and put it forward at High, while
        # 160-RoomEquipment put the E5 suite forward on the same room (a user suite is not authorized on a room device): together the two cards booked the room's whole
        # licence cost. Microsoft's Teams Rooms licensing page (learn.microsoft.com/microsoftteams/rooms/rooms-licensing, read 2026-11-21) says a shared meeting device
        # requires a Teams Rooms licence, that enterprise per-user Microsoft 365 suite licences are not authorized for use on shared meeting devices, and that an executive
        # who signs in to a Teams Rooms device with their own user account needs a Teams Rooms Pro licence on that account as well.
        # THE RULES, one guard each in the candidate loop below, every guard above BOTH passes so that Pass 1 (a coverage alias), the held path and the all-plans-disabled
        # arm are covered by position. (1) A Teams Rooms licence is put forward as a duplicate only beside another Teams Rooms licence, never because of a licence that is
        # not one -- whatever that licence costs (a positive price, an explicit 0.00 row or no price row) and whatever the mailbox is (a room, or the executive's own user
        # mailbox). (2) A Teams Rooms licence provides a licence that is not a Teams Rooms licence only on a room device (ctx.IsRoomOrEquipment): a standalone licence its own
        # row carries (Entra ID P1 beside Teams Rooms Pro) is still put forward there. On every other account -- an ordinary user mailbox, a shared mailbox -- a Rooms licence
        # that carries a plan is no evidence that the PERSON keeps it, so a standalone Entra ID P1, Intune, Teams Phone or Audio Conferencing is not put forward on that basis
        # (a user suite on the account still triggers the normal detection, and the card names that suite, never the Rooms licence). (3) The legacy Teams Rooms Premium licence
        # and any other Teams Rooms licence are never put forward as a duplicate of each other, in either direction: Microsoft lets a legacy licence run until its subscription
        # ends, and an overlap is expected while rooms move to the current one. An account that holds the legacy Premium and a current Teams Rooms Pro gets ONE Savings-0 review
        # note at the end of this scriptblock instead. Which part numbers are Teams Rooms licences: Helpers' Test-SkuIsTeamsRoomsLicense, the one set of every catalogue part
        # number whose display name says Teams Rooms (twelve, from M365SkuData.json skuFriendlyNames), which the survivor readers (Test-ComplianceTokenSurvives,
        # Get-CpcPrereqSurvivors) ask too -- they read a Teams Rooms licence as supplying nothing to a person (owner ruling, 2026-11-21). The legacy Premium and the current Pro
        # spellings are two roles inside that set, read through Test-SkuIsTeamsRoomsLegacyPremium and Test-SkuIsTeamsRoomsProCurrent, so this scenario keeps no list of its own.
        # Today only Teams Rooms Pro and Teams Rooms Standard can be put forward at all -- Pass 2 needs a catalogue row and a price, and they are the only two of the twelve with
        # both (Teams Rooms Premium has a row and no price) -- and only beside another Teams Rooms licence that is not the legacy Premium; the other ten are in the set so that a
        # later price or row cannot reopen the class. No catalogue row or coverage alias names a Teams Rooms part number today, so Pass 1 is covered by the guards' position
        # alone. Microsoft Teams Shared Devices (MCOCAP, MCOCAP_FACULTY, MCOCAP_GOV) is NOT a Teams Rooms licence: it is a different product, and 160's room-permitted list
        # treating it as permitted is a different question. Pinned by tests/Scenario070Order.Tests.ps1, tests/RoomsLicencePersonalProvider.Tests.ps1 and
        # tests/RoomsFollowups070.Tests.ps1.
        $disabledPlans      = if ($tenant.UserDisabledPlansMap -and $tenant.UserDisabledPlansMap.ContainsKey($ctx.UPN)) { $tenant.UserDisabledPlansMap[$ctx.UPN] } else { $null }
        # Per licence (2026-10-02): SkuInventory's UserLicenseOffTokensMap says WHICH held licence has
        # what switched off -- its own plans' names and tokens, plus the tokens its row carries only
        # through one of them (Office 365 E3's Exchange Online Plan 1 coverage and archive ride on its
        # Plan 2 mailbox plan). Each licence is filtered by its OWN switched-off plans: a licence whose
        # own plan is off is redundant beside one that provides it live (the flat set hid that), and
        # a suite whose own plan is off covers a live standalone of it only once that plan is back on
        # -- the held path below, at Review (the flat set put that live standalone, the mailbox's
        # only plan, forward at High). A caller without the map gets the flat set for every
        # licence, as before -- and so does a user the map has no entry for: the inventory builds
        # both maps from the same assignments, so that user has nothing switched off in the flat set
        # either, and a caller whose flat set says otherwise is read through it, never as a user
        # with nothing switched off (cubic, PR #326).
        $offByLicense070 = $null
        if ($tenant.ContainsKey('UserLicenseOffTokensMap') -and $null -ne $tenant.UserLicenseOffTokensMap -and
            $tenant.UserLicenseOffTokensMap.ContainsKey($ctx.UPN)) {
            $offByLicense070 = $tenant.UserLicenseOffTokensMap[$ctx.UPN]
        }
        $offOf070 = @{}
        foreach ($held070 in @($ctx.SkuList)) {
            if ($null -eq $offByLicense070) { $offOf070[$held070] = $disabledPlans }
            elseif ($offByLicense070.ContainsKey($held070)) { $offOf070[$held070] = $offByLicense070[$held070] }
            else { $offOf070[$held070] = $null }
        }

        $duplicateHits  = [System.Collections.Generic.List[string]]::new()
        $alreadyFlagged = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        # Disabled service plans that actually contributed to a Pass-2 hit (used to build a
        # caution note below). Named as evidence rather than silently absorbed into the
        # coverage math.
        $disabledPlanEvidence = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        # True when at least one hit came from the "every one of the child suite's service
        # plans is disabled" vacuous-coverage branch below, or from a standalone whose plan is
        # switched off on it and on its provider alike (the held path) -- Confidence is set once
        # for the whole rec (all hit sentences share one card), so a single such hit demotes the
        # entire rec, matching both branches' hedged "likely redundant" wording instead of
        # leaving it at the fully-covered branch's High.
        $hasVacuousChildHit = $false

        # Process the biggest enabled held suite FIRST -- a proxy
        # for "most durable / least likely itself redundant". Without this, a real-tenant
        # audit found a case where a standalone SKU (e.g. Entra ID P1) got attributed to
        # an intermediate suite (e.g. EMS) that is ALSO flagged for removal in the same
        # rec (fully covered by an even bigger suite, e.g. M365 E3) purely because of
        # ctx.SkuList's native ordering -- factually true but confusing, since the rec
        # never states the redundant SKU remains independently covered by the surviving
        # bigger suite. Sorting deterministically lets the bigger suite claim the direct
        # Pass-1 match first; $alreadyFlagged then prevents a removed suite from acting as a
        # later provider. Enabled breadth accounts for the plans switched off on that licence
        # (per licence since 2026-10-02: a suite with its own Exchange plan off no longer
        # outranks the live suite beside it), allowing the broadest durable candidate to run
        # first. In the targeted chain this lets the
        # final survivor justify both removals directly; nested catalogue wrappers can still
        # preserve coverage transitively. Equivalent providers
        # retain the cheaper known-priced SKU. An absent price sorts after every known price
        # (including an explicit zero), so unknown is never treated as free. SKU name is the
        # final tie-break, independent of input order.
        $candidateEnabledCount = @{}
        $candidatePriceKnown = @{}
        $candidatePrice = @{}
        foreach ($_candidateSku in @($ctx.SkuList | Where-Object { $suiteIncludes.ContainsKey($_) })) {
            $candidateOff070 = $offOf070[$_candidateSku]
            $candidateEnabledCount[$_candidateSku] = @($suiteIncludes[$_candidateSku] | Where-Object {
                -not $candidateOff070 -or -not $candidateOff070.Contains($_)
            }).Count
            $candidatePriceKnown[$_candidateSku] = [bool]($tenant.SkuData.MonthlyPrices -and $tenant.SkuData.MonthlyPrices.ContainsKey($_candidateSku))
            $candidatePrice[$_candidateSku] = if ($candidatePriceKnown[$_candidateSku]) { [decimal](Get-SkuMonthlyPrice $_candidateSku) } else { [decimal]0 }
        }
        $suiteCandidates = @($candidateEnabledCount.Keys | Sort-Object -Stable -Property `
                @{ Expression = { $candidateEnabledCount[$_] }; Descending = $true }, `
                @{ Expression = { $candidatePriceKnown[$_] }; Descending = $true }, `
                @{ Expression = { $candidatePrice[$_] }; Ascending = $true }, `
                @{ Expression = { [string]$_ }; Ascending = $true })
        $removalCandidates = @($ctx.SkuList | Sort-Object -Stable)

        # The suite whose own row covered a standalone AAD_PREMIUM_P2 (Pass 1 is the only pass
        # that can flag it -- the P2 has no suiteIncludes row of its own), read by the Governance
        # prerequisite sentence below.
        $p2CoveredBy070 = $null
        # The provider each claimed licence rests on (2026-11-22, the follow-up to PR #419): claimed part number -> the part number of the licence whose row put it
        # forward, written at every claim site below (Pass 1, the held phase and both Pass 2 arms) beside the add to $alreadyFlagged and stamped on the card as
        # Metadata.CoveredBy, with the same keys as FlaggedSkus. 160-RoomEquipment reads it: on a room or equipment account it books the removal of the licences the room
        # should not carry, a provider among them, and asks whether this card's claim still holds when it does. No figure, tier, text or stamp in this scenario moves.
        $coveredBy070 = @{}
        # The hit sentence of each claimed licence, in claim order (register item 36, 2026-12-30), stamped as Metadata.ClaimHits with the same keys as FlaggedSkus. Helpers'
        # Set-LoaDuplicateClaimKept reads it when a later card moves the providing suite to a plan that no longer covers a claimed licence: that licence then stays, and this
        # card's hit list is written again without it. No figure, tier or text in this scenario moves.
        $hitOf070 = [ordered]@{}
        $switchOnPlansBy070 = [ordered]@{}   # claimed part number -> the plan names its switch-on sentence waits for (Metadata.ClaimNotes)
        # The Entra Suite (register item 44, the license expert's ruling of 2026-10-11): Microsoft Entra Suite includes neither Entra ID P1 nor P2 and REQUIRES an Entra ID P1
        # base (Learn, Microsoft Entra licensing: 'a Microsoft Entra ID P1 subscription or a package that includes Microsoft Entra ID P1'). The catalogue row of ENTRA_SUITE
        # lists AAD_PREMIUM and AAD_PREMIUM_P2 all the same, and Pass 1 read a part number in a row as 'included': it put a standalone P1 forward beside the Suite (the Suite's
        # own prerequisite) and the whole P2 on an account with no other P1. THE RULE: (1) the Suite never makes a standalone Entra ID P1 a duplicate; (2) it makes a standalone
        # Entra ID P2 a duplicate only where ANOTHER licence that stays supplies Entra ID P1 -- decided after both passes, below, once this card's own removals are known.
        # Both spellings of the Suite are read. The Frontline suite and the P2 step-up are not: the first is open (register item 24), the second needs the P2 it sits on.
        $entraSuiteSkus070 = @('ENTRA_SUITE', 'Microsoft_Entra_Suite')
        $entraBaseSkus070 = @('AAD_PREMIUM', 'AAD_PREMIUM_P2')
        # The licence named as the Suite's Entra ID P1 base when part (2) puts the P2 forward, stamped as Metadata.EntraBaseSupplier: a later card that moves THAT licence to a
        # plan without Entra ID P1 takes the base away, and Helpers' Get-LoaDuplicateClaimsOnMovedSuite then keeps the P2 (it is the base that is left).
        $p1Supplier070 = $null

        # Held but switched off on the providing licence (per-licence map only; owner decision
        # 2026-10-02): the licence it duplicates is still put forward -- the money is the same once
        # the plan is back on -- but at Review, its hit names the provider's plan, and one sentence
        # says to switch that plan back on first, because until then the licence put forward is the
        # live one. A plan switched off is held, never missing.
        $carried070 = Get-LoaCarriedRowTokens
        $switchOnSkus070 = [System.Collections.Generic.List[string]]::new()
        $switchOnPlans070 = [System.Collections.Generic.List[string]]::new()
        # The plan(s) to switch back on for the held tokens a licence needs, by name: a token the
        # provider's row carries through another plan names that plan (Office 365 E3's Plan 1
        # coverage -> its Exchange Online (Plan 2)); every other token names itself.
        $switchOnPlanNames070 = {
            param([string[]]$Tokens, $Off)
            $names = [System.Collections.Generic.List[string]]::new()
            foreach ($t in $Tokens) {
                $plan = $t
                if ($carried070.ContainsKey($t) -and $Off -and $Off.Contains($carried070[$t])) { $plan = $carried070[$t] }
                $n = Resolve-LoaPlanTokenName $plan
                if (-not $names.Contains($n)) { $names.Add($n) }
            }
            return , $names.ToArray()
        }
        $planPhrase070 = {
            param([string[]]$Names)
            if ($Names.Count -eq 1) { return "$($Names[0]) plan is" }
            return (($Names[0..($Names.Count - 2)] -join ', ') + " and $($Names[-1]) plans are")
        }
        # The plan to switch back on when the P2 above was put forward on the held path, for the
        # Governance sentence below ($null when it was covered live).
        $p2HeldPlans070 = $null

        # Two phases with the per-licence map (review of PR #326): every provider's LIVE coverage
        # first, so a licence that provides the service live claims it -- at High, the removal safe
        # as the plans stand -- before a bigger suite that holds it switched off can; then the HELD
        # path, for what no live provider claimed. A live claim is decided by the same row in both
        # phases, so the held phase finds none the live phase left. Read through the flat set there
        # is one phase, as before. (The provider loop's body keeps its indentation inside the phases.)
        $phases070 = if ($null -ne $offByLicense070) { @('live', 'held') } else { @('live') }
        foreach ($phase070 in $phases070) {
        foreach ($sku in $suiteCandidates) {
            # A SKU already marked redundant cannot justify another removal.
            if ($alreadyFlagged.Contains($sku)) { continue }
            # What this provider is, asked ONCE per provider for the Teams Rooms guards in the candidate loop below.
            $providerIsRooms070 = Test-SkuIsTeamsRoomsLicense -Sku $sku
            $providerIsLegacyPremium070 = Test-SkuIsTeamsRoomsLegacyPremium -Sku $sku
            $parentOff070 = $offOf070[$sku]
            $enabledComponents = @($suiteIncludes[$sku] | Where-Object {
                -not $parentOff070 -or -not $parentOff070.Contains($_)
            })
            # Read through the flat set, a licence with nothing enabled has nothing to compare. With
            # the per-licence map it still holds what it has switched off: it can put a licence
            # forward on the held path (Review, switch it back on first), never live -- Exchange
            # Online (Plan 2) with its own Exchange plan off still holds the archive an archiving
            # add-on beside it duplicates.
            if ($enabledComponents.Count -eq 0 -and $null -eq $offByLicense070) { continue }
            $parentComponents = [System.Collections.Generic.HashSet[string]]::new(
                [string[]]$enabledComponents, [StringComparer]::OrdinalIgnoreCase)
            # What this licence holds with its plan switched off. A coverage that needs it waits for
            # the held phase, which runs with the per-licence map only: the flat set cannot say which
            # licence has it off.
            $parentHeldOff070 = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            if ($parentOff070) {
                foreach ($heldToken070 in @($suiteIncludes[$sku])) { if ($parentOff070.Contains($heldToken070)) { [void]$parentHeldOff070.Add($heldToken070) } }
            }

            foreach ($otherSku in $removalCandidates) {
                if ($otherSku -eq $sku) { continue }
                if ($alreadyFlagged.Contains($otherSku)) { continue }
                if ((Get-SkuMonthlyPrice $otherSku) -le 0) { continue }
                # Defer to 026-NonHumanAddon (Priority 26 < 70): it claims interactive add-ons
                # (Copilot/Visio/Power BI Pro/Project) on non-human accounts first, so e.g. a
                # standalone POWER_BI_PRO next to an E5 shared mailbox isn't also counted here
                # as suite-covered.
                # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
                if (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('NON_HUMAN_ADDON') -Sku $otherSku -HoldSafe) { continue }
                # The Teams Rooms guards (the comment in this scriptblock's set-up above), all above BOTH passes so Pass 1 is covered too: the candidate is asked here, the provider above.
                $candidateIsRooms070 = Test-SkuIsTeamsRoomsLicense -Sku $otherSku
                # (1) A Teams Rooms licence is put forward only beside another one.
                if ($candidateIsRooms070 -and -not $providerIsRooms070) { continue }
                # (2) A Teams Rooms licence provides a licence that is not one only on a room device: on any other account it is no evidence that the person keeps the plan.
                if ($providerIsRooms070 -and -not $candidateIsRooms070 -and -not $ctx.IsRoomOrEquipment) { continue }
                # (3) The legacy Premium and any other Teams Rooms licence are never duplicates of each other, whichever of the two is the provider.
                if ($providerIsRooms070 -and $candidateIsRooms070 -and ($providerIsLegacyPremium070 -or (Test-SkuIsTeamsRoomsLegacyPremium -Sku $otherSku))) { continue }

                # Pass 1: Direct standalone match (with chained alias resolution)
                $canonical = if ($skuCoverageAliases.ContainsKey($otherSku)) { $skuCoverageAliases[$otherSku] } else { $otherSku }
                $canonical2 = if ($canonical -ne $otherSku -and $skuCoverageAliases.ContainsKey($canonical)) { $skuCoverageAliases[$canonical] } else { $null }
                # The Entra Suite rule (set-up above), above Pass 1 and the held path: the Suite's row is no evidence that it includes Entra ID P1 or P2.
                if ($sku -in $entraSuiteSkus070 -and @(@($otherSku, $canonical, $canonical2) | Where-Object { $null -ne $_ -and $_ -in $entraBaseSkus070 }).Count -gt 0) { continue }
                if ($parentComponents.Contains($otherSku) -or $parentComponents.Contains($canonical) -or ($null -ne $canonical2 -and $parentComponents.Contains($canonical2))) {
                    $duplicateHits.Add("$(Resolve-SkuFriendlyName $otherSku) (included in $(Resolve-SkuFriendlyName $sku))")
                    [void]$alreadyFlagged.Add($otherSku); $coveredBy070[$otherSku] = [string]$sku; $hitOf070[$otherSku] = $duplicateHits[$duplicateHits.Count - 1]
                    if ($otherSku -eq 'AAD_PREMIUM_P2') { $p2CoveredBy070 = $sku }
                    continue
                }
                # The suite holds it with its plan switched off -- the held phase only, once no live
                # provider has claimed it. A standalone that provides it live is put forward at
                # Review, the suite's plan to be switched back on first. A standalone with that plan
                # switched off too provides nothing either: it is put forward at Review, hedged
                # "likely redundant", with nothing to switch on first (owner decision 2026-10-03).
                # Read through the flat set, the archiving add-on switched off beside Office 365 E3
                # with E3's Exchange plan off was booked at High as "included in Office 365 E3",
                # which holds only once that plan is back on. Whether the standalone has it off is
                # read in the standalone's own set against the standalone's own names -- part number,
                # alias, alias's alias -- never against the provider's match, which can be the alias:
                # Defender for Business with its plan off read as live through Microsoft 365 E5's
                # Defender for Endpoint (review of PR #326, round 3).
                $standaloneOff070 = $offOf070[$otherSku]
                $standaloneDark070 = $standaloneOff070 -and @(@($otherSku, $canonical, $canonical2) | Where-Object { $null -ne $_ -and $standaloneOff070.Contains($_) }).Count -gt 0
                $heldMatch070 = @(@($otherSku, $canonical, $canonical2) | Where-Object { $null -ne $_ -and $parentHeldOff070.Contains($_) }) | Select-Object -First 1
                if ($phase070 -eq 'held' -and $null -ne $heldMatch070) {
                    $plans070 = & $switchOnPlanNames070 @($heldMatch070) $parentOff070
                    if ($standaloneDark070) {
                        $duplicateHits.Add("$(Resolve-SkuFriendlyName $otherSku) (likely redundant with $(Resolve-SkuFriendlyName $sku) -- the service is switched off on both for this user)")
                        $hasVacuousChildHit = $true
                    } else {
                        $duplicateHits.Add("$(Resolve-SkuFriendlyName $otherSku) (included in $(Resolve-SkuFriendlyName $sku), whose $(& $planPhrase070 $plans070) switched off for this user)")
                        $switchOnSkus070.Add($otherSku); $switchOnPlansBy070[$otherSku] = [string[]]@($plans070)
                        foreach ($n in $plans070) { if (-not $switchOnPlans070.Contains($n)) { $switchOnPlans070.Add($n) } }
                    }
                    [void]$alreadyFlagged.Add($otherSku); $coveredBy070[$otherSku] = [string]$sku; $hitOf070[$otherSku] = $duplicateHits[$duplicateHits.Count - 1]
                    if ($otherSku -eq 'AAD_PREMIUM_P2') { $p2CoveredBy070 = $sku; $p2HeldPlans070 = $plans070 }
                    continue
                }

                # Pass 2: Suite-covers-suite. Never for a licence whose row is partial (above): its
                # row cannot say what it provides, so "all of its plans are in the parent" would be
                # true of the Purview Suite beside any licence that carries Defender for Cloud Apps.
                if ($suiteIncludes.ContainsKey($otherSku) -and -not $partialRows070.Contains($otherSku)) {
                    $childComponents = $suiteIncludes[$otherSku]
                    # Filter the CHILD suite's components by what IT has switched off (symmetric
                    # semantics: "every service the user actually receives from the child is also
                    # in the parent's enabled set"). When two overlapping suites both grant
                    # Exchange/Teams, the duplicate service plan on one side gets disabled so only
                    # one mailbox/Teams identity actually provisions; an unfiltered child list
                    # read that disabled duplicate plan as "the child provides a service the parent
                    # does not cover" and silently suppressed the whole finding -- the strongest
                    # evidence OF redundancy read as evidence against coverage. With the
                    # per-licence map each side is filtered by its own plans, so the plan
                    # switched off on the PARENT stays a service the child provides live -- covered
                    # only once that plan is back on (the held path, as in Pass 1). Without the map
                    # both sides read the flat set, which cannot say which suite had it off --
                    # hence the caution below.
                    $childOff070 = $offOf070[$otherSku]
                    $childEnabledComponents = @($childComponents | Where-Object {
                        -not $childOff070 -or -not $childOff070.Contains($_)
                    })

                    # A suite "covers" Exchange Online (Plan 2) only if it also gives the
                    # account a mailbox at least as large as Plan 2's: archiving alone is not a
                    # mailbox, and a 50 GB mailbox would shrink. Business Premium qualifies
                    # because Business mailboxes are 100 GB since July 2026 (Microsoft's SMB plan
                    # comparison: 50 GB plus a 50 GB addition, Get-MailboxQuotaGB's override); it
                    # does NOT include Plan 2, so the card names that reason instead of "fully
                    # covered". A suite that bundles Plan 2 itself is the "included in" match above.
                    # Decided here, before the branch, because BOTH arms need it: Plan 2's row lists
                    # only the archive, so a disabled archive plan empties it and sends a live
                    # mailbox licence to the all-plans-disabled arm below.
                    $plan2QuotaGB070 = $null
                    $plan2HeldMailbox070 = $null
                    $plan2HeldQuotaGB070 = $null
                    $isPlan2Child070 = $otherSku -in $exoPlan2Skus070
                    if ($isPlan2Child070) {
                        $parentMailbox070 = $parentComponents.Contains('EXCHANGESTANDARD') -or $parentComponents.Contains('EXCHANGEENTERPRISE')
                        $parentQuota070 = if ($parentComponents.Contains('EXCHANGEENTERPRISE')) { $exoPlan2QuotaGB070 } else { Get-MailboxQuotaGB -SkuData $tenant.SkuData -Skus @($sku) }
                        if ($parentMailbox070 -and $parentQuota070 -ge $exoPlan2QuotaGB070) { $plan2QuotaGB070 = $parentQuota070 }
                        # The suite's mailbox plan held but switched off: the mailbox it gives once
                        # that plan is back on (the held path below; per-licence map only).
                        if ($null -eq $plan2QuotaGB070) {
                            $plan2HeldMailbox070 = @(@('EXCHANGEENTERPRISE', 'EXCHANGESTANDARD') | Where-Object { $parentHeldOff070.Contains($_) }) | Select-Object -First 1
                            if ($null -ne $plan2HeldMailbox070) {
                                $heldQuota070 = if ($plan2HeldMailbox070 -eq 'EXCHANGEENTERPRISE') { $exoPlan2QuotaGB070 } else { Get-MailboxQuotaGB -SkuData $tenant.SkuData -Skus @($sku) }
                                if ($heldQuota070 -ge $exoPlan2QuotaGB070) { $plan2HeldQuotaGB070 = $heldQuota070 } else { $plan2HeldMailbox070 = $null }
                            }
                        }
                    }

                    if ($childEnabledComponents.Count -eq 0) {
                        # Every one of the child suite's service plans is disabled for this
                        # user -- there is no live plan left to compare, so a "fully
                        # covered" claim would be vacuous. Still surface the redundancy
                        # (that is the actionable signal), with distinct, hedged wording.
                        if ($isPlan2Child070) {
                            # Plan 2's row lists only the archive, which rides on its own mailbox
                            # plan: with the per-licence map it empties only when the standalone's
                            # OWN Exchange plan is switched off, and then it provides nothing --
                            # redundant beside a live mailbox at least as large whose suite carries
                            # the archive. Through the flat set it is not reached from tenant data:
                            # the archive token enters only while no held licence provides the
                            # archive live, and a held Plan 2 always does. With the suite's own
                            # mailbox plan switched off too -- a held mailbox at least as large -- the
                            # service is off on both: put forward hedged, as Pass 1's both-off hit, in
                            # the held phase only, so a licence that provides the mailbox live claims
                            # it first (owner decision 2026-10-03).
                            if (@($suiteIncludes[$sku]) -notcontains 'EXCHANGE_ARCHIVE') { continue }
                            if ($null -ne $plan2QuotaGB070) {
                                $duplicateHits.Add("$(Resolve-SkuFriendlyName $otherSku) (likely redundant with $(Resolve-SkuFriendlyName $sku), which provides a $plan2QuotaGB070 GB mailbox and includes Exchange Online Archiving)")
                            } elseif ($phase070 -eq 'held' -and $null -ne $plan2HeldQuotaGB070) {
                                $duplicateHits.Add("$(Resolve-SkuFriendlyName $otherSku) (likely redundant with $(Resolve-SkuFriendlyName $sku) -- the service is switched off on both for this user)")
                            } else { continue }
                        } else {
                            $duplicateHits.Add("$(Resolve-SkuFriendlyName $otherSku) (likely redundant with $(Resolve-SkuFriendlyName $sku) -- all of its service plans are disabled for this user)")
                        }
                        [void]$alreadyFlagged.Add($otherSku); $coveredBy070[$otherSku] = [string]$sku; $hitOf070[$otherSku] = $duplicateHits[$duplicateHits.Count - 1]
                        if ($null -eq $offByLicense070) { foreach ($p in $childComponents) { [void]$disabledPlanEvidence.Add($p) } }
                        $hasVacuousChildHit = $true
                    } else {
                        $allCovered = $true
                        # The child's live services the parent holds only with the plan switched off.
                        $heldNeeded070 = [System.Collections.Generic.List[string]]::new()
                        foreach ($comp in $childEnabledComponents) {
                            $compCanonical = if ($skuCoverageAliases.ContainsKey($comp)) { $skuCoverageAliases[$comp] } else { $comp }
                            $compCanonical2 = if ($compCanonical -ne $comp -and $skuCoverageAliases.ContainsKey($compCanonical)) { $skuCoverageAliases[$compCanonical] } else { $null }
                            if ($parentComponents.Contains($comp) -or $parentComponents.Contains($compCanonical) -or ($null -ne $compCanonical2 -and $parentComponents.Contains($compCanonical2))) { continue }
                            $heldComp070 = @(@($comp, $compCanonical, $compCanonical2) | Where-Object { $null -ne $_ -and $parentHeldOff070.Contains($_) }) | Select-Object -First 1
                            if ($null -ne $heldComp070) { $heldNeeded070.Add($heldComp070); continue }
                            $allCovered = $false
                            break
                        }
                        # Plan 2 needs the mailbox decided above. The parent's ENABLED plans decide
                        # it: with the suite's own Exchange plan disabled, the standalone is the
                        # live mailbox (Pass 1's rule) -- put forward only on the held path, once
                        # that plan is back on.
                        if ($allCovered -and $isPlan2Child070 -and $null -eq $plan2QuotaGB070) {
                            if ($null -ne $plan2HeldMailbox070) { $heldNeeded070.Add($plan2HeldMailbox070) } else { $allCovered = $false }
                        }
                        # What needs a plan switched back on waits for the held phase, after every
                        # live provider has had its turn.
                        if ($heldNeeded070.Count -gt 0 -and $phase070 -eq 'live') { $allCovered = $false }
                        if ($allCovered) {
                            if ($heldNeeded070.Count -gt 0) {
                                $plans070 = & $switchOnPlanNames070 $heldNeeded070.ToArray() $parentOff070
                                $planText070 = & $planPhrase070 $plans070
                                if ($isPlan2Child070) {
                                    $quota070 = if ($null -ne $plan2QuotaGB070) { $plan2QuotaGB070 } else { $plan2HeldQuotaGB070 }
                                    $duplicateHits.Add("$(Resolve-SkuFriendlyName $otherSku) (covered by $(Resolve-SkuFriendlyName $sku), which provides a $quota070 GB mailbox and Exchange Online Archiving, but whose $planText070 switched off for this user)")
                                } else {
                                    $duplicateHits.Add("$(Resolve-SkuFriendlyName $otherSku) (fully covered by $(Resolve-SkuFriendlyName $sku), whose $planText070 switched off for this user)")
                                }
                                $switchOnSkus070.Add($otherSku); $switchOnPlansBy070[$otherSku] = [string[]]@($plans070)
                                foreach ($n in $plans070) { if (-not $switchOnPlans070.Contains($n)) { $switchOnPlans070.Add($n) } }
                            } elseif ($null -ne $plan2QuotaGB070) {
                                $duplicateHits.Add("$(Resolve-SkuFriendlyName $otherSku) (covered by $(Resolve-SkuFriendlyName $sku), which already provides a $plan2QuotaGB070 GB mailbox and Exchange Online Archiving)")
                            } else {
                                $duplicateHits.Add("$(Resolve-SkuFriendlyName $otherSku) (fully covered by $(Resolve-SkuFriendlyName $sku))")
                            }
                            [void]$alreadyFlagged.Add($otherSku); $coveredBy070[$otherSku] = [string]$sku; $hitOf070[$otherSku] = $duplicateHits[$duplicateHits.Count - 1]
                            if ($null -eq $offByLicense070 -and $childEnabledComponents.Count -lt $childComponents.Count) {
                                foreach ($p in $childComponents) {
                                    if ($childOff070 -and $childOff070.Contains($p)) { [void]$disabledPlanEvidence.Add($p) }
                                }
                            }
                        }
                    }
                }
            }
        }
        }

        # The Entra Suite rule, part (2): a standalone Entra ID P2 beside the Suite, where another licence that STAYS supplies the Entra ID P1 base. Decided here, after both
        # passes, because 'stays' is read after this card's own removals: on Suite + P1 + P2 the P1 stays and only the P2 is put forward; on Suite + P2 alone nothing is, and
        # 200-EntraP2Downgrade's step down to P1 is the card for that account. A supplier is a held licence that is not the Suite, not the P2 itself, not put forward above, and
        # whose own Entra ID P1 plan is live: a standalone Entra ID P1, or a licence whose row carries it (a row that carries P2 already claimed the P2 in Pass 1). A Teams Rooms
        # licence supplies a person nothing (guard 2 above). The first supplier in part number order is named.
        $entraSuiteHeld070 = @($removalCandidates | Where-Object { $_ -in $entraSuiteSkus070 -and -not $alreadyFlagged.Contains($_) }) | Select-Object -First 1
        if ($null -ne $entraSuiteHeld070 -and ($ctx.SkuList -contains 'AAD_PREMIUM_P2') -and -not $alreadyFlagged.Contains('AAD_PREMIUM_P2') -and (Get-SkuMonthlyPrice 'AAD_PREMIUM_P2') -gt 0 -and
            -not (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('NON_HUMAN_ADDON') -Sku 'AAD_PREMIUM_P2' -HoldSafe)) {
            $p1Supplier070 = @($removalCandidates | Where-Object {
                $supplierOff070 = $offOf070[$_]
                $_ -notin $entraSuiteSkus070 -and $_ -ne 'AAD_PREMIUM_P2' -and -not $alreadyFlagged.Contains($_) -and
                ($ctx.IsRoomOrEquipment -or -not (Test-SkuIsTeamsRoomsLicense -Sku $_)) -and
                (-not $supplierOff070 -or -not $supplierOff070.Contains('AAD_PREMIUM')) -and
                ($_ -eq 'AAD_PREMIUM' -or ($suiteIncludes.ContainsKey($_) -and @($suiteIncludes[$_]) -contains 'AAD_PREMIUM'))
            }) | Select-Object -First 1
            if ($null -ne $p1Supplier070) {
                $duplicateHits.Add("$(Resolve-SkuFriendlyName 'AAD_PREMIUM_P2') (not needed beside $(Resolve-SkuFriendlyName $entraSuiteHeld070), whose Entra ID P1 base $(Resolve-SkuFriendlyName $p1Supplier070) provides)")
                [void]$alreadyFlagged.Add('AAD_PREMIUM_P2'); $coveredBy070['AAD_PREMIUM_P2'] = [string]$entraSuiteHeld070; $hitOf070['AAD_PREMIUM_P2'] = $duplicateHits[$duplicateHits.Count - 1]
            }
        }

        # A possible Teams Rooms transition (owner ruling, 2026-11-21): the account holds the legacy Teams Rooms Premium licence AND a current Teams Rooms Pro licence. Microsoft lets a legacy
        # licence run until its subscription ends and an overlap is expected while rooms move to the current one, so the candidate loop above never puts either forward as a duplicate of the
        # other, and this ONE card says why nothing is counted: whatever the mailbox is, no saving and no FlaggedSkus (it claims no licence, so no later card stands down for it). Tag
        # DUPLICATE_NOTE, 070's Savings-0 note tag. Priority 282, the informational band above 281-OverlappingLicense (the DATA_GAP precedent in 150-CloudPcUtilization): a Savings-0 note must not
        # win the row's primary category over a card that books money. Decided BEFORE the no-hits return below, because the pair never produces a hit of its own and the note must not be
        # swallowed with it; every early return at the top of this scriptblock still comes first. Each licence is named by its HELD spelling's catalogue name; with more than one current Pro
        # spelling held, the first in part number order is named.
        $transitionNote070 = $null
        $legacyRooms070 = @($ctx.SkuList | Where-Object { Test-SkuIsTeamsRoomsLegacyPremium -Sku $_ }) | Select-Object -First 1
        $currentRooms070 = @($ctx.SkuList | Where-Object { Test-SkuIsTeamsRoomsProCurrent -Sku $_ } | Sort-Object) | Select-Object -First 1
        if ($null -ne $legacyRooms070 -and $null -ne $currentRooms070) {
            $transitionNote070 = [Recommendation]::new()
            $transitionNote070.Tag = 'DUPLICATE_NOTE'
            # Its own category, 'Duplicate Review', never this scenario's default 'Duplicate Coverage': where the note is the row's only card the row takes the note's category, and the
            # dashboard's Duplicate Coverage tile reads "Standalone covered by suite" -- the opposite of what the note says. The Duplicate Review tile ("requires manual verification")
            # is the one that already lists this tag.
            $transitionNote070.Category = 'Duplicate Review'
            $transitionNote070.Priority = 282
            $transitionNote070.Text = "Review possible Teams Rooms license transition -- this account holds both $(Resolve-SkuFriendlyName $legacyRooms070), a legacy license, and $(Resolve-SkuFriendlyName $currentRooms070). Microsoft lets a legacy Teams Rooms license run until its subscription ends, and an overlap is expected while rooms move to the current license, so neither license is put forward as redundant here and no saving is counted. Consider confirming when the legacy subscription expires and whether the move to $(Resolve-SkuFriendlyName $currentRooms070) is complete before releasing either license."
            $transitionNote070.Savings = 0; $transitionNote070.Confidence = 'Review'; $transitionNote070.Tier = 2
        }

        if ($duplicateHits.Count -eq 0) { return $transitionNote070 }

        [decimal]$dupCost = 0
        foreach ($dupSku in $alreadyFlagged) { $dupCost += Get-SkuMonthlyPrice $dupSku }
        $dupAnnualWaste = [math]::Round($dupCost * 12, 2)

        # Read through the flat set alone (no per-licence map), when a disabled duplicate plan
        # contributed to a hit above, name it as evidence and add a caution: the flat set cannot
        # say WHICH of the two suites is the live provider -- only that the tenant already
        # disabled a duplicate of one. Reviewer should confirm before acting and re-enable the
        # retained suite's plan(s) if they turn out not to already be active. With the map every
        # licence was filtered by its own plans, so the retained one provides the service live and
        # no caution is collected.
        $disabledCaution = ''
        if ($disabledPlanEvidence.Count -gt 0) {
            $planNames = ($disabledPlanEvidence | Sort-Object | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join ', '
            $dupVerb = if ($disabledPlanEvidence.Count -eq 1) { 'shows' } else { 'show' }
            $disabledCaution = ". Note: $planNames already $dupVerb as disabled for this user -- the expected pattern when two suites grant the same service. Before removing, verify which suite actually provides the mailbox/Teams service and re-enable the retained suite's service plan(s) if needed."
        }
        # $disabledCaution already ends in its own period when present ("...if needed.");
        # only the empty (no-evidence) path is missing a terminator, so append one ONLY
        # then -- otherwise the two periods concatenate into "..".
        $dupTerminator = if ($disabledCaution) { '' } else { '.' }

        # Governance prerequisite (2026-09-07, with the 232 stand-down on this same seat): once
        # 232's Entra Suite consolidation stands down beside this card's claim on a standalone
        # Entra ID P2, this is the only card on the seat that mentions Governance at all, and a
        # reader who knows Governance needs an Entra ID P1/P2 base (Learn:
        # /entra/id-governance/licensing-fundamentals#types-of-licenses) may hesitate to remove
        # the P2. The audit already holds both facts -- the covering suite bundles P2, which is
        # WHY the standalone one is redundant, and a Governance licence is held -- so the card
        # states them. ONE self-contained sentence spliced BEFORE the money sentence so the euro
        # badge keeps trailing; names via Resolve-SkuFriendlyName. Gated on the Governance
        # licence NOT itself being flagged: on a seat where the Entra Suite makes Governance
        # redundant too, "does not affect it" would contradict this card's own hit list.
        $govPrereqNote070 = ''
        $govHeld070 = @($ctx.SkuList | Where-Object { $_ -in @('ENTRA_ID_GOVERNANCE', 'Microsoft_Entra_ID_Governance', 'ENTRA_ID_GOVERNANCE_P2', 'Microsoft_Entra_ID_Governance_P2') }) | Select-Object -First 1
        # Put forward on the held path, the suite's P2 is switched off: until it is back on, the suite
        # does not carry Governance's prerequisite (and a live standalone P2 does), so the sentence
        # says "once" (review of PR #326) -- true too when the standalone's P2 is switched off.
        if ($alreadyFlagged.Contains('AAD_PREMIUM_P2') -and $null -ne $p2CoveredBy070 -and $null -ne $govHeld070 -and -not $alreadyFlagged.Contains($govHeld070)) {
            $govPrereqNote070 = if ($null -ne $p2HeldPlans070) {
                " Once $(Resolve-SkuFriendlyName $p2CoveredBy070)'s $(& $planPhrase070 $p2HeldPlans070) back on, the $(Resolve-SkuFriendlyName $govHeld070) license on this account keeps its Entra ID P1/P2 prerequisite through that plan, so removing the standalone P2 does not affect it."
            } else {
                " The $(Resolve-SkuFriendlyName $govHeld070) license on this account keeps its Entra ID P1/P2 prerequisite through the Entra ID P2 that $(Resolve-SkuFriendlyName $p2CoveredBy070) already bundles, so removing the standalone P2 does not affect it."
            }
        }

        # The held path's one sentence, right after the hits that name the plan: switch it back on
        # before removing the licence put forward, which is the live one until then.
        $switchOnNote070 = ''
        if ($switchOnSkus070.Count -gt 0) {
            $switchNames070 = @($switchOnSkus070 | ForEach-Object { Resolve-SkuFriendlyName $_ })
            $removeList070 = if ($switchNames070.Count -eq 1) { $switchNames070[0] } else { ($switchNames070[0..($switchNames070.Count - 2)] -join ', ') + ' and ' + $switchNames070[-1] }
            $planWord070 = if ($switchOnPlans070.Count -eq 1) { 'that plan' } else { 'those plans' }
            $provides070 = if ($switchNames070.Count -eq 1) { 'provides' } else { 'provide' }
            $service070 = if ($switchOnPlans070.Count -eq 1) { 'the service' } else { 'those services' }
            $switchOnNote070 = " Switch $planWord070 back on before removing $removeList070, which $provides070 $service070 until then."
        }

        $rec = [Recommendation]::new()
        if ($ctx.HasUnknownSku) {
            $rec.Tag  = 'DUPLICATE_REVIEW'
            $rec.Text = "Likely redundant with suite: $($duplicateHits -join '; ').$switchOnNote070 User also has unmapped SKU(s) -- review coverage manually before removing.$govPrereqNote070 Annual overlap cost: $([char]0x20AC)$($dupAnnualWaste.ToString('N2', [cultureinfo]::InvariantCulture))$disabledCaution$dupTerminator"
            $rec.Confidence = 'Review'
        } else {
            $rec.Tag  = 'DUPLICATE'
            $rec.Text = "Redundant with suite: $($duplicateHits -join '; ').$switchOnNote070 The redundant SKU(s) may be candidates for removal.$govPrereqNote070 Annual overlap cost: $([char]0x20AC)$($dupAnnualWaste.ToString('N2', [cultureinfo]::InvariantCulture))$disabledCaution$dupTerminator"
            # A vacuous-coverage hit (above) hedges with "likely redundant" rather than a
            # verified "fully covered" claim -- Confidence must match that hedge rather than
            # stay High. So does a held-path hit: the removal is safe only once the plan is
            # switched back on. A genuinely fully-covered-only rec is unaffected.
            $rec.Confidence = if ($hasVacuousChildHit -or $switchOnSkus070.Count -gt 0) { 'Review' } else { 'High' }
        }
        $rec.Savings = $dupAnnualWaste
        $rec.Tier    = 2
        # ClaimNotes (review of 2026-12-31): the two sentences above that speak of one claimed licence, and the plans each switch-on licence waits for, so that Helpers'
        # Set-LoaDuplicateClaimKept can take a sentence off the card with the claim it belongs to.
        $rec.Metadata = @{ FlaggedSkus = [string[]]@($alreadyFlagged); CoveredBy = $coveredBy070; ClaimHits = $hitOf070
            ClaimNotes = @{ SwitchOn = $switchOnNote070; SwitchOnPlans = $switchOnPlansBy070; Governance = $govPrereqNote070 } }
        if ($null -ne $p1Supplier070 -and $alreadyFlagged.Contains('AAD_PREMIUM_P2')) { $rec.Metadata['EntraBaseSupplier'] = [string]$p1Supplier070 }

        $results = [System.Collections.Generic.List[Recommendation]]::new()
        $results.Add($rec)

        # MDO P1 rollout-timing caveat for E3 users carrying standalone MDO P1.
        # Microsoft's December 2025 packaging update adds MDO P1 to M365 E3 / O365 E3,
        # with the rollout completing August 1, 2026 -- the E3 suiteIncludes now carry
        # ATP_ENTERPRISE, so the duplicate-detection branch above flags the standalone
        # add-on. Individual tenants may not have the service plan provisioned until
        # the rollout completes, so the claim ships with a verify-before-acting note.
        if ($alreadyFlagged.Contains("ATP_ENTERPRISE")) {
            # BF-150 -- held-OR-canonical (the PR #146/#153 alias rule). The prefix pattern is
            # kept as the HELD leg exactly as it was, so today's population is untouched; the
            # canonical hop is added beside it because MICROSOFT365_E3 (Microsoft's modern
            # partnumber for the very product this caveat is about) matched none of the
            # prefixes and so shipped the duplicate claim with no rollout-timing note at all.
            # The hop resolves that family generically -- MICROSOFT365_E3 -> SPE_E3, the HUB /
            # no-Teams M3 spellings likewise. Education A3 cannot reach this block even though
            # it aliases to SPE_E3: its suiteIncludes carries no ATP_ENTERPRISE, so the
            # duplicate pass above never flags the add-on for an A3 holder in the first place.
            $e3CaveatBases070 = @('SPE_E3','ENTERPRISEPACK')
            # cubic PR #184, two findings on this gate:
            # (1) MICROSOFT365_E3 joins the literal prefix so the caveat survives a degraded
            #     alias map (PR #164: a literal guarantee is never traded for a catalogue
            #     dependency; 142's twin already carried it).
            # (2) PR #153 rule (d): the family hop decides MEMBERSHIP, never what the source
            #     BUNDLES. M365EDU_A3_* alias to SPE_E3 while bundling no ATP_ENTERPRISE, so
            #     on an A3 + E5 + standalone-MDO co-hold the E5 fires the duplicate claim and
            #     the A3's hop was attaching an E3-rollout note about a suite that carries no
            #     MDO at all. The caveat's premise is an E3-family suite that ITSELF bundles
            #     rollout-gated MDO P1, so the bundle is read from the held spelling's OWN
            #     row first, canonical only when the held spelling has none; a rowless
            #     E3-family spelling KEEPS the caveat (it only asks the reader to verify --
            #     unknown must not silently drop a verify-first note).
            $si070 = if ($tenant.SkuData -and $tenant.SkuData.SuiteIncludes) { $tenant.SkuData.SuiteIncludes } else { $null }
            $hasE3Suite = @($ctx.SkuList | Where-Object {
                $sku070 = $_
                $isE3Family070 = ($sku070 -match '^(SPE_E3|ENTERPRISEPACK|MICROSOFT365_E3|Microsoft_365_E3|Office_365_E3|O365_w/o)') -or
                    ((Resolve-SkuCanonicalBase -Sku $sku070 -SkuData $tenant.SkuData) -in $e3CaveatBases070)
                if (-not $isE3Family070) { return $false }
                if (-not $si070) { return $true }
                $row070 = if ($si070.ContainsKey($sku070)) { @($si070[$sku070]) } else {
                    $canon070 = Resolve-SkuCanonicalBase -Sku $sku070 -SkuData $tenant.SkuData
                    if ($canon070 -ne $sku070 -and $si070.ContainsKey($canon070)) { @($si070[$canon070]) } else { $null }
                }
                if ($null -eq $row070) { return $true }
                return ($row070 -contains 'ATP_ENTERPRISE')
            }).Count -gt 0
            if ($hasE3Suite) {
                $caveat = [Recommendation]::new()
                $caveat.Tag = 'DUPLICATE_NOTE'
                $caveat.Text = "Microsoft's December 2025 packaging update adds MDO P1 to M365 E3 / O365 E3 (rollout completes August 1, 2026), which makes a standalone MDO P1 add-on redundant. Verify the Defender for Office 365 P1 service plan is already present on this tenant's E3 (Message Center / service plan list) before removing the standalone add-on."
                $caveat.Savings = 0; $caveat.Confidence = 'Review'; $caveat.Tier = 2
                $results.Add($caveat)
            }
        }

        # After the DUPLICATE card and the MDO caveat: the row's tags then list the Duplicate Coverage card first, the order Get-LoaPrimaryTag falls back on.
        if ($null -ne $transitionNote070) { $results.Add($transitionNote070) }

        return $results.ToArray()
    }
}
