# 177-PowerBiUnlicensedConsumer.ps1 - shared-capacity Power BI use with no Power BI licence
#
# The mirror image of 176: where 176 asks whether a Power BI Pro seat is still needed, this
# file asks whether a seat that was never bought is being used. Microsoft's rule (Learn,
# end-user-license + service-features-license-type, verified 2026-09-02) is that a FREE user
# may view shared content only in a Premium P or Fabric F64+ capacity workspace, and that
# Premium Per User content requires a PPU licence from every consumer. So an account with no
# Power BI licence at all, recorded acting on a shared workspace that is NOT on qualifying
# capacity, is a licensing compliance gap -- the same shape as 082 (F-series desktop
# activations) and 227 (Intune enrollment without entitlement), and it carries 227's money
# contract: Savings 0, ComplianceCost = the annual price of the entitlement owed.
#
# THE WHOLE FILE FAILS CLOSED IN THE ACCUSING DIRECTION, in five separate places, because
# every output of it is an accusation about a customer's licence compliance (the 274 lesson:
# an accusing gate whose unknown state reads as "guilty" convicts on missing data).
#   1. The licence test is Helpers' Test-SkuGrantsPowerBiPro, which is THREE-state. A held
#      PAID SKU with no suiteIncludes row -- ENTERPRISEPREMIUM_GOV, M365_G5_GOV, M365_G5_GCC,
#      ENTERPRISEPREMIUM_FACULTY/STUDENT today, all of which Bruno says DO carry Pro -- reads
#      'Unknown' and this file returns silently. Silence IS the fail-closed state here; there
#      is nothing to log, because an unanswerable bundle is not a finding.
#   2. The workspace rule is the collector's own Get-PbiSharedConsumptionFacts, which counts
#      a workspace only when it is IN the inventory, shared (type Workspace/Group), NOT
#      free-viewable and NOT on an unresolved capacity. An id the inventory could not answer
#      for never counts, so this file never re-derives the rule and never widens it. That
#      helper reads the VIEWER and AUTHOR workspace sets only: a workspace-administration or
#      unrecognised operation is not evidence that shared content was consumed, and the event
#      figure this card prints is the helper's ConsumptionEventCount for the same reason --
#      the profile's whole EventCount would describe activity that was never consumption.
#      Failed attempts are already gone before either count: the collector drops a row whose
#      IsSuccess says the attempt failed, so a refused view can never accuse anyone.
#   3. A disabled account exits. A leaver whose licence was reclaimed can still carry events
#      recorded before the reclaim, and turning that into a named breach would accuse the
#      customer of the very cleanup they already did.
#   4. A guest exits. A guest's Pro can come from their home tenant, which is invisible to
#      this audit (Bruno, docs/License awnsers.md Q2). Guests are surfaced instead as a
#      count-only tenant row in the executive summary, where the caveat can be stated.
#   5. The disabled-service-plan check only VOIDS a suite's 'Yes' when exactly one held
#      suite answered 'Yes'. UserDisabledPlansMap is a flat per-user set with no per-SKU
#      attribution, so with two Pro-bearing suites it cannot say which one has the plan off
#      -- and the other may still license the account. There the card is silent.
#
# WHICH licence is owed depends on the content, not on a default. A Premium Per User
# workspace needs PPU from every consumer, so that shape is worded and COSTED at PPU. And
# free capacity buys free viewing, never free authoring: an unlicensed account publishing
# into an F64+ workspace owes Pro even though every reader there is covered.
#
# The switched-off-plan shape owes nothing FOR POWER BI PRO. Its suite already carries Power BI
# Pro, so on ordinary shared content the gap is real but the fix is an admin toggle: the card
# offers that toggle (or removing the access) and books EUR 0, because quoting the Pro price
# there would tell the customer to buy a second copy of a licence they have already paid for.
# On Premium Per User content the toggle is only half the remedy: the suite's Pro is the base
# the Premium Per User ADD-ON steps up from, so the card says to switch the plan back on AND
# books the add-on (audit finding 34 -- the toggle alone was offered there at EUR 0, which
# named a remedy that leaves the account out of compliance).
#
# An account whose Power BI Pro is LIVE -- the standalone licence, or a suite with the plan on --
# is cleared for ordinary shared content and NOT for Premium Per User content: Pro does not open
# a Premium Per User workspace, so a confirmed event there owes the step-up (follow-up to audit
# finding 34; before it, any live Pro cleared the account and the seat had no card). That arm is
# the narrowest one in the file: it needs a CONFIRMED Premium Per User event, no Premium Per User
# entitlement and no trial licence on the account, and a Pro base the flat disabled-plan set does
# not put in doubt. The base is owned and on, so only the add-on is compared with the full licence.
# The service asks for Premium Per User when the content is opened and offers a trial this audit
# cannot see, so the card says a trial may be covering the access today.
#
# The ACTION and the PRICE are chosen together, once, from the highest confirmed workspace
# requirement, the Pro base the account owns and the prices the catalogue carries (the money
# block below). Never two remedies booked on one seat.
#
# Confidence is High only on a COMPLETE activity log whose licence state did not move inside
# the evidence window. A truncated log still proves PRESENCE (which is what this finding is),
# so the card stays and the money stays, but it says the count may be low. A licence change
# inside the window means the account may well have held Pro when the events happened, so the
# card states the current state and stops asserting the past -- the euros stay, because the
# current state is what the customer pays for from here on.
@{
    # Category is 082's, deliberately: this is a licensing breach, not a right-sizing
    # opportunity, and the exec summary's 'Licensing Compliance Gap (Total)' row and the
    # heatmap's 'Licensing Compliance' tile are both keyed on that family.
    Tag = 'PBI_UNLICENSED_CONSUMER'; Category = 'Licensing Compliance Gap'; Tier = 3; Confidence = 'High'; Priority = 177
    DependsOn = @('PbiActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)

        # -- population gates ------------------------------------------------------------
        # Test-DisabledForRemoval is deliberately NOT used (227's own note): the line below
        # is strictly stronger, since 010 early-returns on IsAccountEnabled, so every tag it
        # could match implies an account this gate has already excluded.
        if (-not $ctx.IsAccountEnabled) { return $null }
        if ($ctx.IsRoomOrEquipment -or $ctx.IsPhoneResource -or $ctx.IsSharedMailbox) { return $null }
        if ($ctx.IsGuest) { return $null }

        # -- the evidence, every tenant read property-guarded ----------------------------
        $pbiProfile = $null
        if ($null -ne $tenant -and $tenant.ContainsKey('PbiActivityProfile') -and $tenant.PbiActivityProfile -and
            $tenant.PbiActivityProfile.ContainsKey($ctx.UPN)) {
            $pbiProfile = $tenant.PbiActivityProfile[$ctx.UPN]
        }
        if ($null -eq $pbiProfile) { return $null }

        # A cheap pre-filter only: EventCount is every SUCCESSFUL row attributed to the
        # account, so zero here means the log recorded nothing this account actually did --
        # including the account whose every attempt failed, which is not consumption and not
        # a finding. The figure the card PRINTS is the consumption count read below, and the
        # accusation itself rests on the workspace rule, not on this number.
        $eventCount = 0
        if ($pbiProfile.ContainsKey('EventCount') -and $null -ne $pbiProfile['EventCount']) {
            $eventCount = [int]$pbiProfile['EventCount']
        }
        if ($eventCount -le 0) { return $null }

        # -- the licence test ------------------------------------------------------------
        # Any 'Unknown' silences the card (see note 1 in the header). A 'Yes' clears the
        # account, EXCEPT where the Yes came from a suite row whose Power BI Pro service plan
        # is switched off for this account -- see the disabled-plan block below. Only an
        # all-'No' stack, no licence at all, or that one voided suite reaches the finding on
        # ORDINARY shared content. A live Power BI Pro goes on to one question only: confirmed
        # Premium Per User content, which Pro does not cover (the gate after the workspace rule).
        $skuData177 = if ($null -ne $tenant -and $tenant.ContainsKey('SkuData')) { $tenant.SkuData } else { $null }
        $held177 = @($ctx.SkuList | Where-Object { -not [string]::IsNullOrWhiteSpace("$_") })
        # The spellings that ARE a Power BI licence in their own right (Helpers'
        # $proLicences plus the PPU step-up add-on). There is no suite service plan to switch
        # off inside one of these, so a Yes from one clears the account outright. The add-on
        # is listed here deliberately: its Yes is borrowed from another held SKU, and reading
        # it as a voidable suite would accuse on an inference rather than on a row.
        $directPbi177 = @('POWER_BI_PRO', 'PBI_PREMIUM_PER_USER', 'POWER_BI_PREMIUM_PER_USER',
                          'POWER_BI_INDIVIDUAL_USER', 'PBI_PREMIUM_PER_USER_ADDON')
        # The one direct spelling that is Power BI Pro and nothing more. It clears the account for
        # ordinary shared content, exactly as before, and is the base the Premium Per User add-on
        # steps up from. The other four direct spellings are a Premium Per User entitlement (either
        # full spelling, or the add-on once the helper has found its Pro base) or the self-service
        # trial, and a free trial must never stand up a paid claim (178's rule): those still clear
        # the account outright.
        $liveDirectPro177 = $false
        $yesSuites177 = [System.Collections.Generic.List[string]]::new()
        foreach ($sku177 in $held177) {
            $verdict177 = Test-SkuGrantsPowerBiPro -Sku $sku177 -SkuData $skuData177 -SkuList $held177
            if ($verdict177 -eq 'Unknown') { return $null }
            if ($verdict177 -ne 'Yes') { continue }
            # Zero-width strip and trim mirror the helper's own, so a polluted spelling
            # cannot slip past the direct list and be treated as a suite.
            $clean177 = ($sku177 -replace "[$([char]0x200B)$([char]0xFEFF)]", '').Trim()
            if ($clean177 -eq 'POWER_BI_PRO') { $liveDirectPro177 = $true; continue }
            if ($clean177 -in $directPbi177) { return $null }
            [void]$yesSuites177.Add($clean177)
        }

        # SIG-03's signal, from 240-PowerBIProWaste's switched-off hedge. tenant.UserDisabledPlansMap
        # is UPN -> a FLAT OrdinalIgnoreCase set of disabled plan names plus suiteIncludes
        # aliases. The Graph plan name for Power BI Pro is BI_AZURE_P2 while the
        # suiteIncludes token is POWER_BI_PRO. Since 2026-10-06 SkuInventory's explicit plan
        # entry bridges the two, but the set carries the plan name whenever the plan is switched
        # off and the token only while no other held licence provides Power BI Pro live, and an
        # inventory built before that entry carries the plan name only -- so both are checked.
        #
        # The set has NO per-SKU attribution, and this file accuses, so it may only be read
        # when the attribution is unambiguous: exactly ONE held suite answered 'Yes'. With
        # two Pro-bearing suites the set cannot say which one is off, and the other may well
        # still license the account -- so the card stays silent (the 274 rule again). An
        # absent map, an absent key and a null value all read as "nothing disabled", which is
        # also the direction that does not accuse.
        #
        # $liveBase177 is the other outcome of the same read: Power BI Pro is held and NOTHING in
        # the set says a Power BI Pro plan is off, so the account is licensed for ordinary shared
        # content and the only question left is Premium Per User content (decided below, on the
        # collector's confirmed flag). It fails closed the same way. With the standalone licence,
        # or with two suites, a token in the set cannot be attributed -- it may be the very copy
        # the add-on would build on -- so the seat stays silent, as it always has.
        $pbiPlanOff177 = $false
        if ($null -ne $tenant -and $tenant.ContainsKey('UserDisabledPlansMap') -and $tenant.UserDisabledPlansMap -and
            $tenant.UserDisabledPlansMap.ContainsKey($ctx.UPN)) {
            $disabled177 = $tenant.UserDisabledPlansMap[$ctx.UPN]
            if ($null -ne $disabled177) {
                $pbiPlanOff177 = $disabled177.Contains('BI_AZURE_P2') -or $disabled177.Contains('POWER_BI_PRO')
            }
        }
        $offSuite177 = ''
        $liveBase177 = $false
        if ($liveDirectPro177 -or $yesSuites177.Count -gt 1) {
            if ($pbiPlanOff177) { return $null }
            $liveBase177 = $true
        } elseif ($yesSuites177.Count -eq 1) {
            if ($pbiPlanOff177) { $offSuite177 = $yesSuites177[0] } else { $liveBase177 = $true }
        }

        # -- the workspace rule ----------------------------------------------------------
        $wsMap177 = @{}
        if ($null -ne $tenant -and $tenant.ContainsKey('PbiWorkspaceMap') -and $tenant.PbiWorkspaceMap) { $wsMap177 = $tenant.PbiWorkspaceMap }
        $facts177 = Get-PbiSharedConsumptionFacts -UserProfile $pbiProfile -WorkspaceMap $wsMap177
        $sharedCount177 = [int]$facts177.SharedWorkspaceCount
        # Zero here also covers the account whose only shared-workspace evidence was a
        # workspace-administration or unrecognised operation: the helper keeps those out of
        # the consumption set entirely, so there is nothing to accuse and the card is silent.
        if ($sharedCount177 -le 0) { return $null }
        # The number the card prints. NEVER $eventCount: that is every row attributed to the
        # account, and an admin or unrecognised operation is not a view of shared content.
        $consumption177 = [int]$facts177.ConsumptionEventCount

        # -- window, completeness, capacity ---------------------------------------------
        # The REAL collected window, never the -ReportPeriod token (176's idiom, from 106's
        # PstnWindowDays): the activity log retains 28 days and the collector stays one day
        # inside that boundary, so a D90 run still saw 27.
        $days177 = 27
        if ($null -ne $tenant -and $tenant.ContainsKey('PbiActivityWindowDays')) {
            $parsed177 = 0
            if ([int]::TryParse("$($tenant.PbiActivityWindowDays)", [ref]$parsed177) -and $parsed177 -ge 1) { $days177 = $parsed177 }
        }
        # Completeness is a POSITIVE test (176's rule): an absent key is unmeasured and must
        # read as the weaker state, so a partial fixture cannot claim a full log.
        $complete177 = $null -ne $tenant -and $tenant.ContainsKey('PbiActivityComplete') -and ($tenant.PbiActivityComplete -eq $true)
        $hasCapacity177 = $null -ne $tenant -and $tenant.ContainsKey('HasQualifyingPbiCapacity') -and ($tenant.HasQualifyingPbiCapacity -eq $true)

        # Read from the helper's SHARED-bucket flag, never from the profile's Role: Role says
        # the account authored SOMEWHERE, and an account that authors in its own personal
        # workspace while merely viewing the shared content must not be told that authoring
        # needs a licence on any capacity.
        $hasAuthored177 = $facts177.HasAuthorConsumption -eq $true

        # The two shapes that change WHICH licence is owed and what the alternatives are.
        # Both come from the collector, never re-derived here (the helper owns the rule).
        #
        # PPU: Premium Per User content requires a PPU licence from every consumer (Learn,
        # service-premium-per-user-faq), so prescribing Pro here names the wrong product AND
        # understates the cost. It wins over every other shape when both are present,
        # because PPU covers plain shared consumption too.
        $hasPpu177 = $facts177.HasPpuConsumption -eq $true
        # A live Power BI Pro covers everything here except CONFIRMED Premium Per User content.
        # Ordinary shared content, authoring on capacity, and Premium Per User content reached
        # only through events whose status is unreadable all leave this account with nothing
        # this file can establish, so it is silent -- never a Review, because on a licensed
        # account an unconfirmed requirement is not a finding.
        if ($liveBase177 -and -not $hasPpu177) { return $null }
        # A Premium Per User workspace reached ONLY through events whose IsSuccess is present
        # but unreadable (null, blank or not a status). The collector still counts those as
        # activity, so the workspace is in the shared count and is named, but it does not
        # raise $hasPpu177: an unreadable status must never by itself stand up the Premium
        # Per User charge. Two shapes follow, and both matter only while no PPU event is
        # confirmed -- a confirmed one decides the remedy whatever else the log holds.
        #   only  every counted workspace is such a PPU workspace. No remedy is established:
        #         Pro does not open PPU content and the PPU requirement is unconfirmed.
        #   part  ordinary shared content is counted beside it. The ordinary remedy stands on
        #         its own evidence and the card says the PPU content is left out of the cost.
        # Read positively, so a facts shape without the key reads as nothing unconfirmed.
        $ppuUnconfirmed177 = 0
        if ($facts177.ContainsKey('UnconfirmedPpuWorkspaceCount') -and $null -ne $facts177['UnconfirmedPpuWorkspaceCount']) {
            $ppuUnconfirmed177 = [int]$facts177['UnconfirmedPpuWorkspaceCount']
        }
        $ppuUnconfirmedOnly177 = (-not $hasPpu177) -and ($ppuUnconfirmed177 -gt 0) -and ($ppuUnconfirmed177 -ge $sharedCount177)
        $ppuUnconfirmedPart177 = (-not $hasPpu177) -and ($ppuUnconfirmed177 -gt 0) -and (-not $ppuUnconfirmedOnly177)
        # Author on qualifying capacity ONLY: every counted workspace was admitted by the
        # author rule alone, so the content already sits on F64+/Premium capacity and a move
        # there is not an option to offer. Compared against the shared count so a MIXED
        # account -- some content on capacity, some not -- keeps the general author wording
        # and keeps the capacity alternative.
        #
        # Gated on a COMPLETE log, because "every workspace this account touched is already
        # on capacity" is an ABSENCE claim: a workspace the collector never read could be an
        # off-capacity one, and the narrower wording would then withhold the very option that
        # answers it. Presence claims ($hasPpu177 below and the finding itself) survive a
        # truncated read; absence claims do not.
        $authorOnCapacityOnly177 = $complete177 -and (-not $hasPpu177) -and
            ([int]$facts177.AuthorOnFreeCapacityCount -gt 0) -and
            ([int]$facts177.AuthorOnFreeCapacityCount -eq $sharedCount177)

        # -- licence-change-in-window ----------------------------------------------------
        # InvariantCulture against UtcNow (271's idiom): a culture-sensitive parse can read
        # an ISO date day-for-month and shift the comparison by months. A blank or
        # unparseable date is the NORMAL path, not a hedge -- UserContext fills this field
        # for every licensed account, so an absent value means there was no assignment state
        # to read rather than a change this file failed to see.
        #
        # AssumeUniversal + AdjustToUniversal, NOT RoundtripKind: ctx.LastLicenseChange is a
        # bare yyyy-MM-dd string (UserContext.psm1:588 formats the UTC instant that way), and
        # RoundtripKind gives a value with no time zone at all -- Kind=Unspecified. Calling
        # .ToUniversalTime() on that treats it as the OPERATOR'S local time and shifts it by
        # the host offset, so near the window boundary the same tenant got a different
        # Confidence in Brussels than in London. These styles read the date as the UTC
        # calendar date it already is, and the comparison below then needs no conversion at
        # all -- never re-add .ToUniversalTime() here.
        $licChanged177 = $false
        if (-not [string]::IsNullOrWhiteSpace([string]$ctx.LastLicenseChange)) {
            $licDate177 = [datetime]::MinValue
            $licStyles177 = [System.Globalization.DateTimeStyles]::AssumeUniversal -bor [System.Globalization.DateTimeStyles]::AdjustToUniversal
            if ([datetime]::TryParse([string]$ctx.LastLicenseChange, [System.Globalization.CultureInfo]::InvariantCulture, $licStyles177, [ref]$licDate177)) {
                if ($licDate177 -ge [datetime]::UtcNow.AddDays(-$days177)) { $licChanged177 = $true }
            }
        }

        # -- money -----------------------------------------------------------------------
        # The entitlement owed decides the price, so Premium Per User content is costed at a
        # Premium Per User remedy. Every leg is price-guarded on its OWN row: an unpriced
        # remedy books nothing and says so, rather than printing a EUR 0.00 that reads as a
        # free licence.
        #
        # The product NAME is this file's own literal, matching the rule sentences below
        # ("a Power BI Pro or Premium Per User license"), which is the wording the card has
        # used since it shipped. The catalogue spells PBI_PREMIUM_PER_USER "Power BI Premium
        # Per User", and using that here would name the same licence two ways on one card.
        $eur177 = [char]0x20AC
        $proMonthly177 = Get-SkuMonthlyPrice 'POWER_BI_PRO'
        $proAnnual177 = [math]::Round($proMonthly177 * 12, 2)
        $ppuAnnual177 = [math]::Round((Get-SkuMonthlyPrice 'PBI_PREMIUM_PER_USER') * 12, 2)
        $addonAnnual177 = [math]::Round((Get-SkuMonthlyPrice 'PBI_PREMIUM_PER_USER_ADDON') * 12, 2)

        # BF-070, computed BEFORE the remedy because it decides what the account will own:
        # see the guard's own note where the cost is zeroed below.
        $removalClaimed177 = $ctx.IsLicensed -and (Test-AnyFullRemovalClaimed $priorResults)

        # The Pro base the remedy may build on: the one suite whose Power BI Pro plan is
        # switched off (bought, and re-enableable by an admin). It stops being a base once
        # another card has claimed the seat for licence removal, because the suite supplying
        # the plan is then on its way out.
        $planOffOwned177 = -not [string]::IsNullOrWhiteSpace($offSuite177)
        # The same rule for the base that is owned AND on: nothing to switch, only the add-on to
        # buy -- unless the seat is on its way out.
        #
        # A booked 050 RIGHT-SIZE is not a removal claim (BF-070 below: the seat keeps a licence, so
        # the cost stays), but the suite it moves the seat to carries no Power BI Pro, so a base that
        # only a suite supplies is not one the remedy may build on: the add-on alone would grant
        # nothing after that move. The remedy is then priced as for an account with no base. A
        # standalone Power BI Pro is not part of a suite move and stays a base. So does a second
        # Pro-bearing suite: 050 replaces one suite and leaves every other held licence in place.
        $suiteMoveBooked177 = $false
        foreach ($moveTag177 in 'NO_ACTIVITY', 'BACKGROUND_SYNC') {
            if ($null -eq $priorResults -or -not $priorResults.ContainsKey($moveTag177)) { continue }
            foreach ($movePrior177 in @($priorResults[$moveTag177] | Where-Object { $_.Savings -gt 0 })) {
                # Read off the card's own stamped target: a move to a suite that still carries
                # Power BI Pro leaves the base where it is.
                $moveTarget177 = if ($movePrior177.Metadata) { [string]$movePrior177.Metadata['RightSizeTargetSku'] } else { '' }
                if ([string]::IsNullOrWhiteSpace($moveTarget177)) { continue }
                if ((Test-SkuGrantsPowerBiPro -Sku $moveTarget177 -SkuData $skuData177 -SkuList @($moveTarget177)) -ne 'Yes') { $suiteMoveBooked177 = $true }
            }
        }
        # One rule for both owned bases, the live one and the switched-off one: a plan cannot be
        # turned back on in a suite the account no longer holds.
        $baseLeaving177 = $suiteMoveBooked177 -and -not $liveDirectPro177 -and ($yesSuites177.Count -eq 1) -and -not $removalClaimed177
        $liveBaseLeaving177 = $liveBase177 -and $baseLeaving177
        $offBaseLeaving177 = $planOffOwned177 -and $baseLeaving177
        $baseOwned177 = $planOffOwned177 -and -not $removalClaimed177 -and -not $offBaseLeaving177
        $liveOwned177 = $liveBase177 -and -not $removalClaimed177 -and -not $liveBaseLeaving177
        # An account that will hold no licence (B1 and BF-070 below) books nothing whatever
        # the remedy, so there is no price to compare and the card keeps naming the single
        # full licence it always named.
        $costable177 = $ctx.IsLicensed -and -not $removalClaimed177

        # The remedy and its price, chosen TOGETHER (audit finding 34). One of:
        #   Pro          buy Power BI Pro                              ordinary content, no base
        #   Enable       switch the suite's plan back on, EUR 0        ordinary content, base owned
        #   Ppu          buy the full Premium Per User licence         PPU content
        #   ProAddon     buy Power BI Pro + the PPU add-on             PPU content, no base
        #   EnableAddon  switch the plan back on + buy the PPU add-on  PPU content, base owned
        #   Addon        buy the PPU add-on                            PPU content, live Pro base
        #   None         PPU content and no remedy the catalogue can price
        #   Confirm      the only counted content is PPU and no event there is confirmed
        # $hasPpu177 is the HIGHEST CONFIRMED requirement: the collector raises it only for a
        # successful view or authoring event in a workspace the inventory resolved as Premium
        # Per User, so a failed attempt or an unanswered workspace never selects a PPU remedy.
        #
        # On PPU content the step-up (the add-on on top of a Pro base) is compared with the
        # full licence and the cheaper one that can be PRICED is booked, once. A leg whose
        # price row is missing is not viable -- it is never read as free -- so an unpriced
        # add-on falls back to the full licence and an unpriced full licence to the step-up.
        # A tie goes to the full licence: one assignment instead of two.
        $remedy177 = 'Pro'
        $remedyAnnual177 = $proAnnual177
        $priced177 = $proMonthly177 -gt 0
        if ($ppuUnconfirmedOnly177) {
            # Nothing to price: the requirement itself is not established. Never the Pro
            # figure (Pro does not open Premium Per User content) and never the suite toggle.
            $remedy177 = 'Confirm'
            $remedyAnnual177 = 0
            $priced177 = $false
        } elseif ($hasPpu177) {
            $fullOk177 = $ppuAnnual177 -gt 0
            $stepRemedy177 = 'ProAddon'
            $stepOk177 = ($proAnnual177 -gt 0) -and ($addonAnnual177 -gt 0)
            $stepAnnual177 = $proAnnual177 + $addonAnnual177
            if ($baseOwned177) {
                # The base is already paid for, so only the increment is compared.
                $stepRemedy177 = 'EnableAddon'
                $stepOk177 = $addonAnnual177 -gt 0
                $stepAnnual177 = $addonAnnual177
            } elseif ($liveOwned177) {
                # Power BI Pro is held and on: the increment is the add-on and nothing else.
                $stepRemedy177 = 'Addon'
                $stepOk177 = $addonAnnual177 -gt 0
                $stepAnnual177 = $addonAnnual177
            }
            if ($costable177 -and $stepOk177 -and (-not $fullOk177 -or $stepAnnual177 -lt $ppuAnnual177)) {
                $remedy177 = $stepRemedy177
                $remedyAnnual177 = $stepAnnual177
            } elseif ($fullOk177 -or -not $costable177) {
                $remedy177 = 'Ppu'
                $remedyAnnual177 = $ppuAnnual177
            } else {
                $remedy177 = 'None'
                $remedyAnnual177 = 0
            }
            $priced177 = $remedyAnnual177 -gt 0
        } elseif ($baseOwned177) {
            # Ordinary shared content and the suite already carries Power BI Pro: the realistic
            # remediation is an admin toggle that costs nothing. Quoting the annual Pro price
            # here would tell the customer to buy a second copy of a licence they already own
            # -- the finding is real, the bill is not. $priced177 keeps reading the Pro row,
            # as it always has: Confidence below is not this change's to move.
            $remedy177 = 'Enable'
            $remedyAnnual177 = 0
        }
        # The licence the card NAMES where one name is needed, and the SKU the presentation
        # layer is told about: the dearest licence the remedy assigns.
        $targetSku177 = switch ($remedy177) {
            'Ppu'         { 'PBI_PREMIUM_PER_USER' }
            'None'        { 'PBI_PREMIUM_PER_USER' }
            'Confirm'     { 'PBI_PREMIUM_PER_USER' }
            'ProAddon'    { 'PBI_PREMIUM_PER_USER_ADDON' }
            'EnableAddon' { 'PBI_PREMIUM_PER_USER_ADDON' }
            'Addon'       { 'PBI_PREMIUM_PER_USER_ADDON' }
            default       { 'POWER_BI_PRO' }
        }
        $targetName177 = if ($hasPpu177 -or $ppuUnconfirmedOnly177) { 'Premium Per User' } else { 'Power BI Pro' }

        # B1, from 110-ComplianceGaps by way of 227: buying a Power BI licence for an account
        # the customer never licensed at all is not a realistic remediation, so no figure is
        # booked for one. The FINDING stays -- the access is real today.
        $compCost177 = if ($ctx.IsLicensed -and $priced177) { $remedyAnnual177 } else { 0 }

        # BF-070, 227's guard verbatim in intent: when another scenario has already claimed
        # this seat for FULL licence removal, the seat will be unlicensed once the reclaim
        # happens, and B1 above is this repo's settled position on pricing an entitlement for
        # a licence-less account. Savings-aware via Test-AnyFullRemovalClaimed, so a 050
        # RIGHT-SIZE NO_ACTIVITY -- which keeps a cheaper licence and keeps the access -- is
        # deliberately NOT a claim. Gated on IsLicensed so it and B1 can never both fire.
        if ($removalClaimed177) { $compCost177 = 0 }

        # -- the card ---------------------------------------------------------------------
        # Bruno's rule (2026-09-02): short sentences, one fact each, and never a phrase like
        # "of the activity log". Both dashboards bullet a body one bullet per sentence, so
        # each sentence below renders on its own line; every one starts with a capital and
        # ends with a period, or the splitter glues it onto the previous bullet (the PR #107
        # class). The money sentence stays LAST (the chip contract).
        $parts177 = [System.Collections.Generic.List[string]]::new()
        $parts177.Add("This account recorded $(Get-LoaCountPhrase -Count $consumption177 -Singular 'Power BI event') in the last $days177 days.")

        # Up to three workspace names, from the collector's own ordinal-sorted list, with the
        # remainder named as a count rather than dropped.
        $names177 = @()
        if ($null -ne $facts177.SharedWorkspaceNames) { $names177 = @($facts177.SharedWorkspaceNames) }
        $items177 = @($names177)
        if ($sharedCount177 -gt $items177.Count) { $items177 = @($items177) + @("$($sharedCount177 - $items177.Count) more") }
        $wsList177 = if ($items177.Count -eq 0) { '' }
            elseif ($items177.Count -eq 1) { "$($items177[0])" }
            elseif ($items177.Count -eq 2) { "$($items177[0]) and $($items177[1])" }
            else { (@($items177[0..($items177.Count - 2)]) -join ', ') + " and $($items177[-1])" }
        $wsPhrase177 = Get-LoaCountPhrase -Count $sharedCount177 -Singular 'workspace'
        # The live arm names the Premium Per User workspaces and nothing else: Power BI Pro covers
        # every other counted workspace, so the general list would name compliant content -- and
        # could leave the one workspace the card is about out of its three names.
        $ppuCount177 = 0
        if ($facts177.ContainsKey('PpuWorkspaceCount') -and $null -ne $facts177['PpuWorkspaceCount']) { $ppuCount177 = [int]$facts177['PpuWorkspaceCount'] }
        if ($liveBase177 -and $ppuCount177 -gt 0) {
            $ppuItems177 = @()
            if ($null -ne $facts177['PpuWorkspaceNames']) { $ppuItems177 = @($facts177['PpuWorkspaceNames']) }
            if ($ppuCount177 -gt $ppuItems177.Count) { $ppuItems177 = @($ppuItems177) + @("$($ppuCount177 - $ppuItems177.Count) more") }
            $ppuList177 = if ($ppuItems177.Count -eq 1) { "$($ppuItems177[0])" }
                elseif ($ppuItems177.Count -eq 2) { "$($ppuItems177[0]) and $($ppuItems177[1])" }
                else { (@($ppuItems177[0..($ppuItems177.Count - 2)]) -join ', ') + " and $($ppuItems177[-1])" }
            $parts177.Add("That includes $(Get-LoaCountPhrase -Count $ppuCount177 -Singular 'Premium Per User workspace'): $ppuList177.")
        } elseif ([string]::IsNullOrWhiteSpace($wsList177)) {
            $parts177.Add("That includes $wsPhrase177 on shared capacity.")
        } else {
            $parts177.Add("That includes $wsPhrase177 on shared capacity: $wsList177.")
        }

        # One rule sentence, five forms, mutually exclusive. A licence change inside the
        # window wins: the card then states the present and stops asserting what the account
        # held when the events happened. Otherwise the sentence names what the ACCUSED
        # activity actually was -- an author publishes, shares or edits, none of which a free
        # licence can do on ANY capacity, so the author forms say so inline and pre-empt the
        # capacity alternative offered further down. That replaces a separate authoring
        # sentence, which restated the licence requirement a second time.
        if ($licChanged177 -and $liveBase177) {
            # The live arm's own form of the next sentence: saying this account holds no Power BI
            # Pro would be false.
            $parts177.Add("This account currently holds Power BI Pro but no Premium Per User license, and its licenses changed during the period.")
        } elseif ($liveBase177) {
            # Reached only with a confirmed Premium Per User event (the gate above).
            $parts177.Add("Consuming content in a Premium Per User workspace requires a Premium Per User license, and this account holds Power BI Pro only.")
        } elseif ($licChanged177) {
            $parts177.Add("This account currently holds no Power BI Pro or Premium Per User license, and its licenses changed during the period.")
        } elseif ($hasPpu177 -or $ppuUnconfirmedOnly177) {
            $parts177.Add("Consuming content in a Premium Per User workspace requires a Premium Per User license, and this account holds none.")
        } elseif ($authorOnCapacityOnly177) {
            $parts177.Add("Publishing or editing content requires a Power BI Pro or Premium Per User license even on F64+ or Premium capacity, and this account holds none.")
        } elseif ($hasAuthored177) {
            $parts177.Add("Working in that content requires a Power BI Pro or Premium Per User license on any capacity, and this account holds none.")
        } else {
            $parts177.Add("Viewing that content requires a Power BI Pro or Premium Per User license, and this account holds none.")
        }

        # The evidence gap, stated as a fact about the log and placed straight after the rule
        # it qualifies. One sentence per shape; neither is reachable once a PPU event is
        # confirmed.
        if ($ppuUnconfirmedOnly177) {
            $parts177.Add("The log does not state whether these events succeeded, so a Premium Per User requirement is not confirmed.")
        } elseif ($ppuUnconfirmedPart177) {
            $parts177.Add("The log does not state whether the events in Premium Per User content succeeded, so that content is not costed here.")
        }

        # The service asks for Premium Per User when the content is opened, and offers an
        # in-product trial that is not a licence assignment and that no data this audit reads
        # carries. A confirmed event on a Pro-only account may therefore be a trial in progress:
        # the licence is still what keeps the access once it ends, so the figure stays, and the
        # card says what it cannot see. Live arm only -- no other card's wording moves.
        if ($liveBase177) {
            $parts177.Add("A Premium Per User trial may be covering this access today, which this assessment cannot see.")
        }
        # Why a card that says the account holds Power BI Pro goes on to cost Power BI Pro.
        if ($liveBaseLeaving177 -or $offBaseLeaving177) {
            $parts177.Add("Another recommendation in this assessment moves this account to a suite without Power BI Pro, so the remedy is costed without it.")
        }

        # The one place a suite's Yes was voided, stated as the fact it is: the bundle carries
        # the plan, the plan is off. It sits between the rule and the remedy because it
        # explains why the remedy is needed at all. The name comes from the catalogue, never
        # the raw partnumber (the SKU-naming source-of-truth rule).
        if (-not [string]::IsNullOrWhiteSpace($offSuite177)) {
            $parts177.Add("Its $(Resolve-SkuFriendlyName $offSuite177) suite includes Power BI Pro, but that service plan is turned off for this account.")
        }

        # The remedy sentence is the one $remedy177 chose above, so the action the card names
        # and the figure it books cannot disagree. Where the suite carries Power BI Pro and
        # only the service plan is off, switching it back on is part of every remedy that
        # builds on it -- and on Premium Per User content the card says outright that the
        # add-on needs that plan on, because the add-on alone grants nothing.
        switch ($remedy177) {
            'Enable' {
                $parts177.Add("Consider turning that service plan back on for this account, or removing its access to that content.")
            }
            'EnableAddon' {
                $parts177.Add("Consider turning that service plan back on for this account and assigning the Premium Per User add-on, or removing its access to that content.")
                $parts177.Add("The add-on builds on Power BI Pro, so that service plan must be on before the add-on takes effect.")
            }
            'Addon' {
                $parts177.Add("Consider assigning the Premium Per User add-on to this account, or removing its access to that content.")
            }
            'ProAddon' {
                $parts177.Add("Consider assigning a Power BI Pro license and the Premium Per User add-on to this account.")
                if ($ppuAnnual177 -gt 0) { $parts177.Add("Together they cost less than a full Premium Per User license.") }
            }
            'Confirm' {
                $parts177.Add("Consider confirming that this account opened that content before assigning a license.")
            }
            'None' {
                if ($baseOwned177) {
                    $parts177.Add("Consider turning that service plan back on for this account and assigning the Premium Per User add-on, or removing its access to that content.")
                } elseif ($liveOwned177) {
                    $parts177.Add("Consider assigning the Premium Per User add-on to this account, or removing its access to that content.")
                } else {
                    $parts177.Add("Consider assigning a Premium Per User license to this account.")
                }
            }
            default {
                $parts177.Add("Consider assigning a $targetName177 license to this account.")
                # The base is owned but the step-up could not be priced, so the full licence
                # is the remedy the card can stand behind -- and it says why. (A PRICED add-on
                # that lost the comparison needs no note: the cheaper licence is the one named.)
                if ($remedy177 -eq 'Ppu' -and ($baseOwned177 -or $liveOwned177) -and $addonAnnual177 -le 0) {
                    $parts177.Add("The Premium Per User add-on is not in the current price list, so the full license is quoted.")
                }
            }
        }
        # Two shapes suppress the capacity alternative. On PPU content it is a different
        # decision altogether -- moving a PPU workspace onto capacity changes who may open it
        # and what it costs the tenant, and it is not this card's call. For an author whose
        # content is already on qualifying capacity there is nothing left to move.
        if ($hasCapacity177 -and -not $hasPpu177 -and -not $ppuUnconfirmedOnly177 -and -not $authorOnCapacityOnly177) {
            $parts177.Add("Alternatively, moving that content to the tenant's F64+ or Premium capacity lets view-only users work on Fabric (Free).")
        }

        if (-not $complete177) {
            $parts177.Add("The activity log was only partly read; the events above are real, the count may be low.")
        }

        if (-not $ctx.IsLicensed) {
            $parts177.Add("This account holds no license at all, so no compliance cost is booked here.")
            $parts177.Add("Removing its access to that content is more realistic than buying a license for an unlicensed account.")
        }
        elseif ($removalClaimed177) {
            $parts177.Add("This account is also flagged for license removal elsewhere in this assessment, so no compliance cost is booked here.")
            $parts177.Add("If the license is reclaimed, removing its access to that content is more realistic than buying $targetName177.")
        }
        elseif ($remedy177 -eq 'Confirm') {
            # Ordered BEFORE the price guard: the price list is not why no figure appears.
            $parts177.Add("No compliance cost is booked until that is confirmed.")
        }
        elseif ($remedy177 -eq 'Enable') {
            # Ordered BEFORE the price guard on purpose: when the licence is already owned
            # there is nothing to price, so the price list is not the reason no figure appears.
            $parts177.Add("The suite already covers this license, so no compliance cost is booked here.")
        }
        elseif (-not $priced177) {
            # Unpriced target convention (106/232/026/176): name the gap, book nothing, and
            # never print a EUR 0.00 that reads as a measured zero-cost licence.
            $parts177.Add("$targetName177 is not in the current price list, so no compliance cost is quoted.")
        }
        elseif ($remedy177 -eq 'EnableAddon') {
            $parts177.Add("The suite already covers Power BI Pro, so only the add-on is costed.")
        }
        elseif ($remedy177 -eq 'Addon') {
            $parts177.Add("This account already holds Power BI Pro, so only the add-on is costed.")
        }

        # The money sentence ends on the AMOUNT, with nothing after it. Both dashboards'
        # extractAmount pattern 4 anchors on `Estimated compliance cost: EUR N/yr` at the END
        # of the body, so a trailing "(Power BI Pro)" -- which this card shipped with -- broke
        # the match and the figure rendered as an ordinary bullet instead of the chip every
        # other money card gets. The licence being bought is already named by the remedy
        # sentence above, so nothing is lost. Verified by running the shipped cleanBody /
        # extractAmount chain over this card in tests/HeatmapHtml.Tests.ps1.
        if ($compCost177 -gt 0) {
            $parts177.Add("Estimated compliance cost: $eur177$($remedyAnnual177.ToString('N2', [cultureinfo]::InvariantCulture))/yr.")
        }

        $rec = [Recommendation]::new()
        $rec.Tag        = 'PBI_UNLICENSED_CONSUMER'
        $rec.Category   = 'Licensing Compliance Gap'
        $rec.Text       = ($parts177 -join ' ')
        $rec.Savings    = 0
        $rec.ComplianceCost = $compCost177
        # Confidence is EVIDENCE STRENGTH (the repo legend), and both weakening states are
        # about the evidence: a truncated log could not finish counting, and a licence change
        # inside the window means the account's state at event time is not established. An
        # unpriced Pro row weakens the FIGURE rather than the finding, and the spec asks for
        # Review there too, so the three share one demotion.
        $rec.Confidence = if ($complete177 -and -not $licChanged177 -and $priced177) { 'High' } else { 'Review' }
        $rec.Tier       = 3
        $rec.Priority   = 177
        if ($tenant -and $tenant['IncludeAssessmentText']) { $rec.Metadata.Presentation = @{ Days=$days177; Complete=$complete177; Target=$targetSku177 } }
        # R1 (audit finding 01): a purchase whose cost the catalogue cannot state is a review,
        # not a costed control, so no remediation package may act on it. OutputWriter lists the
        # tag in 'Remediation Ineligible Tags' only while the card books nothing. The costed
        # purchase and the EUR 0 plan toggle are verified remedies and keep their package; so
        # do the two shapes whose remedy is removing access (no licence at all, and a seat
        # already claimed for removal).
        #
        # 'Confirm' is a review in EVERY population, the unlicensed and removal-claimed ones
        # included: the consumption that would justify removing access is itself unconfirmed.
        if ($remedy177 -eq 'Confirm' -or ($costable177 -and -not $priced177 -and $remedy177 -ne 'Enable')) { $rec.Metadata['RemediationIneligible'] = $true }
        # No FlaggedSkus BY DESIGN (160:209 rule): this card books no savings, so it must
        # never be able to suppress another scenario's claim on a SKU.
        return $rec
    }
}
