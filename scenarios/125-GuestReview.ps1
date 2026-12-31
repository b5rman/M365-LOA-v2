# 125-GuestReview.ps1 - Guest user with paid license
# Enhanced: checks CA/MDO coverage, calculates cheaper alternative stack,
# and shows potential savings from downgrading to minimum required licenses.
# Guest users rarely have mailboxes -- the main dependency is CA/MDO policy scope.
# The "round N" references in the comments below are the PR #255 review rounds; the branch was
# squash-merged, so the per-round history is the PR #255 thread and CHANGELOG.md's v0.9.213 entry.
@{
    Tag = 'GUEST_REVIEW'; Category = 'Guest Account Review'; Tier = 1; Confidence = 'High'; Priority = 125
    DependsOn = @()
    ReviewEvidence = $true
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant, [hashtable]$ReviewFacts)
        if (-not $ctx.IsGuest) { return $null }
        if (-not $ctx.IsLicensed) { return $null }
        # Defer to 010 when it claimed this account for license removal (not SHARED_MAILBOX_HOLD).
        if (Test-DisabledForRemoval $priorResults) { return $null }
        # A GUEST-TYPED ROOM (owner ruling, 2026-11-21): a guest directory type beside a room mailbox is a CLASSIFICATION CONFLICT, and guest status alone must not cause a Teams
        # Rooms licence to be reclaimed. A Teams Rooms licence is a DEVICE licence: it licenses a shared meeting-room system, and Teams Rooms Pro can cover the room device
        # (a room or equipment mailbox, ctx.IsRoomOrEquipment). Where this guest's mailbox is one AND the account holds a Teams Rooms licence (Helpers' Test-SkuIsTeamsRoomsLicense,
        # the one set of those part numbers, at any price -- the free Teams Rooms Basic included), this scenario makes NO guest claim at all: it returns ONE Savings-0 card
        # under its own tag that names the conflict and asks the reader to confirm whether a Teams Rooms device signs in with the account. No arm below runs, so no guest figure is
        # booked and no licence is stamped: the Teams Rooms licence is in no FlaggedSkus and its price is in no figure. The card is Tier 2 because OutputWriter re-inflates a
        # Tier-1 card at Savings 0 to the whole AnnualCost. Its tag is GUEST_ROOM_REVIEW, never GUEST_REVIEW: that tag maps to the remediation action "Reclaim guest-account
        # licenses", and RemediationEngine files a zero-saving row under its first mapped tag, so reusing it would list this account under a removal action. The card carries Priority
        # 282 on the rec, the informational band after 281-OverlappingLicense (150-CloudPcUtilization's DATA_GAP card is the precedent): a Savings-0 card must not win the row's primary
        # category over a card that books money. The licences on the account that are not Teams Rooms licences are assessed by the scenario that already owns a room account
        # (160-RoomEquipment puts them forward on its own evidence), and the cards that stand down beside a booked GUEST_REVIEW are released on this seat with it. A guest-typed room
        # that holds no Teams Rooms licence is not read here: it takes the arms below as before. IsRoomOrEquipment comes from the Exchange mailbox sweep, so on a run without Exchange
        # it is false for every account and this gate does not fire.
        if ($ctx.IsRoomOrEquipment) {
            $guestRoomLicences125 = @($ctx.SkuList | Where-Object { Test-SkuIsTeamsRoomsLicense -Sku $_ })
            if ($guestRoomLicences125.Count -gt 0) {
                # Another paid licence is one the paid stack holds that is not a Teams Rooms licence: the last sentence says so only then. Assigned first, then filtered (the stack is a
                # leading-comma array).
                $guestRoomPaidStack125 = Get-PaidSkuStack -Ctx $ctx -Tenant $tenant
                $guestRoomOtherPaid125 = @($guestRoomPaidStack125 | Where-Object { -not (Test-SkuIsTeamsRoomsLicense -Sku $_) })
                $guestRoomMailbox125 = if ($ctx.MailboxType -eq 'EquipmentMailbox') { 'an equipment mailbox' } else { 'a room mailbox' }
                $guestRoomOtherSentence125 = if ($guestRoomOtherPaid125.Count -gt 0) { ' Other paid licenses on the account are assessed on their own evidence in the room assessment.' } else { '' }
                $rec = [Recommendation]::new()
                $rec.Tag = 'GUEST_ROOM_REVIEW'; $rec.Category = 'Guest Room Classification Review'; $rec.Priority = 282
                $rec.Text = "This account is a guest in the directory, but its mailbox is $guestRoomMailbox125 and it holds $(Format-LicenseNameList -Skus $guestRoomLicences125). " +
                    "A Teams Rooms license belongs to a meeting-room device, so guest status alone is not treated as a reason to release it. " +
                    "Teams Rooms licenses on the account are kept out of the guest assessment and no saving is counted for them. " +
                    "Consider confirming whether a Teams Rooms device signs in with this account, and correcting the account type if so.$guestRoomOtherSentence125"
                $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
                return $rec
            }
        }
        # SHARED_MAILBOX (round-7 review): 020-SharedMailbox owns the mailbox seat and runs
        # first, at Priority 20. Where it BOOKS -- its Tier-1 safe-removal arm, or its Tier-2
        # arm that nets a standalone MDO P1 out of the same licence -- the question of what to
        # do with that seat's licence is already priced, and a guest whole-account card beside
        # it is a second figure for one action. Measured on a guest shared mailbox holding
        # Microsoft 365 F1 in Defender scope: 020's netted 12.00 beside a Tier-1 32.76 on a
        # 32.76 stack. 185-BundleConsolidation and 215-WindowsLicenseWaste already stand down on
        # this tag for the same reason; 256-ExoOnlyDowngrade defers on this card's own tag instead.
        #
        # SAVINGS-AWARE (the 190:43 idiom, the class-(a) rule), and the two ways a retained
        # mailbox stays out of this stand-down are worth separating, because only one of them
        # is what the filter does. 020's hold and retain arms emit DIFFERENT TAGS --
        # SHARED_MAILBOX_HOLD and SHARED_MAILBOX_RETAIN, the DR-016 split, deliberately not
        # named here -- so this test never sees them at all and the guest question stays live
        # on those seats by construction. What the `-gt 0` filter is actually for is THIS
        # tag's own zero: the MDO-netted arm books Max(0, AnnualCost - the add-on), which is
        # exactly 0 on a mailbox whose whole cost the replacement add-on consumes, and there
        # the licence stays on the seat and the guest question is still open.
        if ($null -ne $priorResults -and $priorResults.ContainsKey('SHARED_MAILBOX') -and
            (@($priorResults['SHARED_MAILBOX'] | Where-Object { $_.Savings -gt 0 }).Count -gt 0)) { return $null }

        # A GUEST WHOSE MAILBOX TYPE THE AUDIT DID NOT ESTABLISH (owner rulings of 2026-11-22, the sibling of the guest-typed room above). The room gate above reads the mailbox type, and an
        # account the audit never typed has none (ctx.MailboxType is blank), so a guest that holds a Teams Rooms licence passed it unseen and had the licence reclaimed with the rest of its stack
        # on guest status alone. A Teams Rooms licence is a device licence and the type is the fact that says whether a Teams Rooms device is behind the account, so where the type is blank and
        # a Teams Rooms licence is held (Helpers' Test-SkuIsTeamsRoomsLicense, the one set of those part numbers) this scenario asks for a classification review instead of a reclaim: it adds ONE
        # Savings-0 card under GUEST_ROOM_REVIEW, the tag of the room card above, and assesses the account's OTHER licences as it would assess the same account without the Teams Rooms licences.
        # What decides is whether the audit established the type. A completed Exchange sweep does not establish the type of an account it left out, and an Exchange Online mail user establishes
        # only the recipient type visible in the cloud while the type of the on-premises mailbox stays unknown, so every way the type can go unread gets the same card, and its
        # Metadata.MailboxEvidence says which one it was. The first test asks Helpers' Test-ExoDataVerified about the tenant; the rest read ctx.MailboxLocation, which Build-UserContext derives
        # from the mailbox sweep, the recipient sweep and the Graph mailbox reports:
        #   ExchangeNotCollected      the run holds no Exchange mailbox data: -SkipEXO, a failed connection, or a sweep that returned no mailbox at all
        #   OnPremisesMailUser        the recipient sweep lists the account as a mail user: not hosted in Exchange Online (a mailbox owner on-premises, or an external mail user), so its mailbox type is not visible from the cloud
        #   NoMailboxObject           the recipient sweep lists the account as something that holds no user mailbox (a guest mail user, a group mailbox) or does not list it, and no Graph mailbox report shows one
        #   AbsentFromCompletedSweep  the mailbox sweep returned mailboxes but none for the account, and another source indicates a mailbox or the recipient sweep could not be read
        # The mailbox sweep's completion flag stays in the inventory and reaches neither the context nor the tenant (the recipient sweep's reaches the context only as ctx.MailboxLocation's 'Unknown'), so a
        # mailbox sweep that stopped part way and still returned mailboxes reads as complete here.
        # The guest arms below run on a copy of the context that holds the other licences: what they book, stamp and write is what they book, stamp and write for the account without the Teams
        # Rooms licences, so no Teams Rooms licence is in a removal list, a FlaggedSkus stamp, a replacement leg or a figure, and the card is that account's card. A Tier-1 arm keeps its Tier and
        # books the copy's AnnualCost as an explicit figure, which is below the account's wherever a Teams Rooms licence carries a price: OutputWriter honors an explicit positive Tier-1 figure as it stands and lets it replace the Tier-2
        # deltas on the stack, exactly as it does for the account without the Teams Rooms licences (the same card at Tier 2 would ADD to a co-fired Tier-2 card that claims the same licence), and
        # the stamp names the licences the figure covers. Where nothing is left to assess (the copy's AnnualCost is 0) the review card is the whole answer: the free-licence card below books
        # Tier 1 at Savings 0, which OutputWriter re-inflates to the whole AnnualCost (the Teams Rooms licences' price included), and its wording ("free SKU only -- no financial waste", "No Microsoft 365
        # license cost is involved") is false of an account that also holds a priced Teams Rooms licence, so that card cannot be reached on the copy. Every other seat gets the identity finisher and reads exactly as before.
        # Two sentences follow the account's other evidence (text only: no figure, tier, confidence, stamp or priority depends on either). The guest card's lane sentence about the Entra ID P1 says the P1 is named, not
        # priced, where it comes only with a Teams Rooms licence (scenario 110 then withholds the amount), and the review card says which earlier assessment puts a Teams Rooms licence forward where one does.
        # A recorded telephone call shows the account in use, and every route below takes Teams away: no guest card then, whatever license
        # is held, as in 090, 091, 130, 135 and 256 (owner, 2026-12-30). The review card for a Teams Rooms license stays: it proposes no removal.
        $guestPstn125 = Test-HasPstnEvidence -Ctx $ctx -Tenant $tenant
        $guestCallsRecorded125 = [bool]($guestPstn125.Authoritative -and $guestPstn125.HasUsage)
        $guestFinish125 = { param($Card) $Card }
        $guestRoomsOnlyP1125 = $false
        $guestUnreadRooms125 = @()
        if ([string]::IsNullOrWhiteSpace([string]$ctx.MailboxType)) {
            $guestUnreadRooms125 = @($ctx.SkuList | Where-Object { Test-SkuIsTeamsRoomsLicense -Sku $_ })
        }
        if ($guestUnreadRooms125.Count -gt 0) {
            $guestMailboxEvidence125 = if (-not (Test-ExoDataVerified -Tenant $tenant)) { 'ExchangeNotCollected' }
                                       elseif ($ctx.MailboxLocation -eq 'OnPremises') { 'OnPremisesMailUser' }
                                       elseif ($ctx.MailboxLocation -eq 'None') { 'NoMailboxObject' }
                                       else { 'AbsentFromCompletedSweep' }
            $guestMailboxEvidenceSentence125 = switch ($guestMailboxEvidence125) {
                'ExchangeNotCollected' { 'Exchange Online mailbox data was not collected on this run, so the mailbox type of this account was not read.' }
                'OnPremisesMailUser' { 'Exchange Online lists this account as a mail user that is not hosted in Exchange Online, so its mailbox type is not visible from the cloud.' }
                'NoMailboxObject' { 'Exchange Online returned no mailbox for this account, so its mailbox type was not established.' }
                default { 'The Exchange Online mailbox sweep returned mailboxes but none for this account, so its mailbox type was not read.' }
            }
            # The copy of the context. Every field is carried over, then the ones that follow from the licence list are rebuilt the way Build-UserContext builds them for a list without the Teams
            # Rooms licences: the list, its raw and friendly forms, the assessable cost (a Teams Rooms licence leaves it only where Test-SkuIsAssessable says its price is in AnnualCost), the
            # capability profile and the effective plan set (Get-LoaPersonalEffectiveSkuSet: this account's own maps, nothing a Teams Rooms licence supplies; a null set stays null).
            $guestKeptSkus125 = @($ctx.SkuList | Where-Object { -not (Test-SkuIsTeamsRoomsLicense -Sku $_) })
            [decimal]$guestRoomsMonthly125 = 0
            foreach ($guestRoomSku125 in $guestUnreadRooms125) { if (-not (Test-SkuIsAssessable -Sku $guestRoomSku125)) { continue }; $guestRoomsMonthly125 += (Get-SkuMonthlyPrice $guestRoomSku125) }
            $guestWithoutRooms125 = [UserContext]::new()
            foreach ($guestField125 in $guestWithoutRooms125.PSObject.Properties) { $guestField125.Value = $ctx.PSObject.Properties[$guestField125.Name].Value }
            $guestWithoutRooms125.SkuList = [string[]]$guestKeptSkus125
            $guestWithoutRooms125.AssignedSkus = $guestKeptSkus125 -join '; '
            $guestWithoutRooms125.LicenseFriendly = (@($guestKeptSkus125 | ForEach-Object { Resolve-SkuFriendlyName $_ }) | Sort-Object) -join '; '
            $guestWithoutRooms125.MonthlyCost = [math]::Max([decimal]0, [math]::Round($ctx.MonthlyCost - $guestRoomsMonthly125, 2))
            $guestWithoutRooms125.AnnualCost = [math]::Max([decimal]0, [math]::Round($ctx.AnnualCost - [math]::Round($guestRoomsMonthly125 * 12, 2), 2))
            $guestWithoutRooms125.Capabilities = Merge-UserCapabilities -SkuList ([string[]]$guestKeptSkus125)
            if ($null -ne $ctx.EffectiveSkuSet) { $guestWithoutRooms125.EffectiveSkuSet = Get-LoaPersonalEffectiveSkuSet -Ctx $ctx -Tenant $tenant }
            # Does the Entra ID P1 of this account come ONLY with a Teams Rooms licence (the account's set holds it, the person's set the copy carries does not)? Then scenario 110 cannot tell whom that P1
            # covers, names it at Review and prices nothing, and the lane sentence of the guest card below must say so. A Teams Rooms licence that carries no P1 (Standard, Basic) leaves the gap to 110's own
            # card, which prices it, and the sentence stays as it was.
            if ($null -ne $ctx.EffectiveSkuSet -and $null -ne $guestWithoutRooms125.EffectiveSkuSet) {
                $guestRoomsOnlyP1125 = (($ctx.EffectiveSkuSet.Contains('AAD_PREMIUM') -or $ctx.EffectiveSkuSet.Contains('AAD_PREMIUM_P2')) -and
                    -not ($guestWithoutRooms125.EffectiveSkuSet.Contains('AAD_PREMIUM') -or $guestWithoutRooms125.EffectiveSkuSet.Contains('AAD_PREMIUM_P2')))
            }
            # Which earlier cards put a Teams Rooms licence of this account forward (Savings above 0 and the licence in the card's FlaggedSkus)? 030 and 040 stamp the whole paid stack, so a guest that never
            # signed in, or is dormant, has the Rooms licence booked by them on sign-in evidence, and the review card says so instead of saying that no assessment counts a saving for it. Each prior is asked
            # alone through Get-PriorClaimedSkus (savings-aware, the one reader of a stamp); the categories are kept in a sorted set and the names in the account's own order, because the priors'
            # enumeration order is random per process and the seat sweep hashes this text.
            $guestRoomsClaimedBy125 = [System.Collections.Generic.SortedSet[string]]::new([System.StringComparer]::Ordinal)
            $guestRoomsClaimed125 = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            $guestHeldRoomsClean125 = @($guestUnreadRooms125 | ForEach-Object { ($_ -replace '[\u200B\uFEFF]', '').Trim() })
            if ($priorResults) {
                foreach ($guestPriorTag125 in @($priorResults.Keys)) {
                    foreach ($guestPriorRec125 in $priorResults[$guestPriorTag125]) {
                        if ($null -eq $guestPriorRec125) { continue }
                        $guestPriorClaims125 = Get-PriorClaimedSkus -PriorResults @{ $guestPriorTag125 = @($guestPriorRec125) }
                        $guestPriorRooms125 = @($guestPriorClaims125 | ForEach-Object { ($_ -replace '[\u200B\uFEFF]', '').Trim() } | Where-Object { $_ -and ($_ -in $guestHeldRoomsClean125) })
                        if ($guestPriorRooms125.Count -eq 0) { continue }
                        foreach ($guestPriorRoom125 in $guestPriorRooms125) { [void]$guestRoomsClaimed125.Add($guestPriorRoom125) }
                        $guestPriorCategory125 = ([string]$guestPriorRec125.Category).Trim()
                        [void]$guestRoomsClaimedBy125.Add($(if ($guestPriorCategory125) { "$guestPriorCategory125 assessment" } else { 'sign-in based assessment' }))
                    }
                }
            }
            $guestRoomsClaimedNames125 = Format-LicenseNameList -Skus @($guestUnreadRooms125 | Where-Object { $guestRoomsClaimed125.Contains((($_ -replace '[\u200B\uFEFF]', '').Trim())) })
            $guestRoomsLeftOut125 = if ($guestRoomsClaimedBy125.Count -eq 0) { 'Teams Rooms licenses on the account are kept out of the guest assessment and no saving is counted for them. ' }
                                    elseif ($guestRoomsClaimedBy125.Count -eq 1) { "Teams Rooms licenses on the account are kept out of the guest assessment, and the $($guestRoomsClaimedBy125.Min) of this account puts $guestRoomsClaimedNames125 forward on its own evidence. " }
                                    else { "Teams Rooms licenses on the account are kept out of the guest assessment, and separate assessments of this account put $guestRoomsClaimedNames125 forward on their own evidence. " }
            # The review card: Savings 0 and Tier 2 (a Tier-1 card at Savings 0 would be re-inflated to the whole AnnualCost), Priority 282 (the informational band, so it never wins the row's
            # category over a card that books money), no licence stamped. The sentence that asks the reader to confirm is the owner's wording, one instruction for all four reasons; the sentence
            # about the other licences is written only where a guest card for them follows.
            $guestRoomsOtherSentence125 = if ($guestWithoutRooms125.AnnualCost -gt 0 -and -not $guestCallsRecorded125) { ' The other paid licenses on the account are assessed as they would be on any guest account.' } else { '' }
            $guestRoomsReview125 = [Recommendation]::new()
            $guestRoomsReview125.Tag = 'GUEST_ROOM_REVIEW'; $guestRoomsReview125.Category = 'Guest Room Classification Review'; $guestRoomsReview125.Priority = 282
            $guestRoomsReview125.Text = "This account is a guest in the directory and holds $(Format-LicenseNameList -Skus $guestUnreadRooms125). $guestMailboxEvidenceSentence125 " +
                'A Teams Rooms license belongs to a meeting-room device, so guest status alone is not treated as a reason to release it. ' +
                $guestRoomsLeftOut125 +
                "Confirm whether this account serves a Teams Rooms device before reclaiming its Rooms license.$guestRoomsOtherSentence125"
            $guestRoomsReview125.Savings = 0; $guestRoomsReview125.Confidence = 'Review'; $guestRoomsReview125.Tier = 2
            $guestRoomsReview125.Metadata['MailboxEvidence'] = $guestMailboxEvidence125
            if ($guestWithoutRooms125.AnnualCost -le 0 -or $guestCallsRecorded125) { return $guestRoomsReview125 }
            $ctx = $guestWithoutRooms125
            $guestFinish125 = { param($Card) return @($Card, $guestRoomsReview125) }
        }
        if ($guestCallsRecorded125) { return $null }

        $b2bGuestsCovered = if ($tenant -and $tenant.ContainsKey('B2bGuestsCovered')) { $tenant.B2bGuestsCovered } else { $false }

        # The Dynamics 365 sentence (owner decision 2026-10-12, the class rule of 2026-10-12 applied to every card that books).
        # A priced Dynamics app licence the guest holds is counted in spend and never assessed, so it is in none of the figures
        # below (AnnualCost leaves it out). Get-UnassessedLicenceClause is the one sentence that says so. It is built ONCE here, in two
        # forms of the same words: $unassessedClause125 has the LEADING space a sentence needs after a full stop (the free path's cost
        # sentence), and $unassessedSentence125 the TRAILING space instead, because every piece of the cards below ends with the
        # space that separates it from the next. It is spliced into every card of this file that books (Savings above 0) or is Tier 1
        # -- the swap, the increment, the covered-outright removal and the no-dependency removal -- immediately BEFORE the card's
        # "Potential savings:" sentence where it has one, and otherwise after its last descriptive sentence and ahead of the Power
        # Platform note and the data-at-risk callouts. Empty, and the card byte-identical to before, on a guest that holds no such
        # licence. The Savings-0 review cards book nothing. The one whose leg has no price says nothing of the account's stack and stays as
        # it was; the ones that speak of EVERY license on the account ("in total", "the license itself", "already covered by a separate
        # assessment" -- the Savings-0 block of the dependency branch, and the removal already claimed on a guest with no dependency)
        # carry the sentence directly after the sentence that makes the claim, ahead of any mailbox sentence and the unmeasured-axes note.
        # -PriorResults: beside a Tier-1 removal that BOOKS the Dynamics licence (030, 040 or 010 on this same account) the sentence says the
        # licence is already included in that removal, never that it is "not in this figure" (the row would contradict the card).
        $unassessedClause125 = Get-UnassessedLicenceClause -Ctx $ctx -PriorResults $priorResults
        $unassessedSentence125 = if ($unassessedClause125 -ne '') { $unassessedClause125.TrimStart() + ' ' } else { '' }

        # Free SKU path - no financial waste. "Free" is a finding, not the absence of a price
        # (Test-SkuRecognisedFree): a held licence the price list gives no price above zero and that
        # is not recognised free is PAID at an unknown price -- a named Dynamics 365 app, say. That
        # guest used to read "free SKU only -- no financial waste" because AnnualCost was 0; it now
        # gets a card that says a licence is assigned and names what has no price. Savings, tier and
        # confidence are the free path's: nothing is counted for a licence with no price.
        if ($ctx.AnnualCost -le 0) {
            $unpricedPaid125 = @(Get-LoaUnpricedPaidSkus -SkuList $ctx.SkuList -SkuData $tenant.SkuData)
            # A Dynamics 365 app licence that carries a price is not in AnnualCost either (Build-UserContext counts it aside), so a guest
            # who holds only one reads 0 here and "free SKU only -- no financial waste" would be false of them (class rule of 2026-10-12).
            $rec = [Recommendation]::new()
            if ($unpricedPaid125.Count -gt 0 -or $unassessedClause125 -ne '') {
                $costClause125 = if ($unpricedPaid125.Count -gt 0) { Get-UnpricedLicenseClause -Skus $unpricedPaid125 -NothingPriced $true } else { ' No Microsoft 365 license cost is involved.' }
                $heldCount125 = @($ctx.SkuList | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }).Count
                $assignedLead125 = if ($heldCount125 -gt 1) { 'Guest user with licenses assigned.' } else { 'Guest user with a license assigned.' }
                $rec.Text = "$assignedLead125$costClause125$unassessedClause125 Review whether the license assignment is intentional."
            } else {
                $rec.Text = "Guest user with free SKU only -- no financial waste but review whether the license assignment is intentional."
            }
            $rec.Savings = 0; $rec.Confidence = 'High'; $rec.Tier = 1
            return $rec
        }

        # Audit-log PR 2 (spec 6.3): what the Purview audit log says about this guest's Power Apps and Power Automate use, asked ONCE here for the two families
        # such use leaves records in (Helpers' Get-PowerPlatformUseClause, the one reader of the audit log's counts; -Subject guest only changes who its absence
        # sentence names). It serves the four Power Platform notes below, through the one local function that builds them. (The no-dependency card's activity test
        # and confidence ask a different question -- is the guest at work at all? -- and read Test-AuditLogHumanUse, see there.) Four states reach this file:
        #   Unread        the log cannot speak (no loaded collection, a family not confirmed or never observed, an unreadable count): TODAY'S note, byte for byte,
        #                 at all four sites. Since 2026-10-25 a guest's zero is never read (Helpers' guest rule: no probe has shown which key a guest's
        #                 records carry), so for a guest this state answers whenever no launch or flow authoring is shown -- the two zero states below
        #                 are unreachable until that rule is lifted.
        #   ObservedZero  the log shows no launch and no flow authoring by this guest, but its coverage was not established (no coverage statement, or an
        #                 incomplete read): today's note stays whole and the absence follows it as a sentence of its own, with its limit.
        #   MeasuredZero  the same with the coverage established: the absence follows plainly, and the note narrows to what this audit does not read. Flow RUNS are in
        #                 no audit-log record, but model-driven app use IS, as Dataverse activity, wherever that logging is on (Microsoft Learn, "View Power Automate
        #                 activity logs in Microsoft Purview" and "View Microsoft Dataverse and model-driven app activity logs in Microsoft Purview", read
        #                 2026-10-23), so the note may only say that THIS AUDIT does not read them. The verification is narrowed, never dropped.
        #   Positive      the log shows the guest launching an app or authoring a flow. A launch proves the activity, not which assignment authorises it: Microsoft
        #                 licenses a guest's Power Platform use through the host tenant OR the guest's home tenant (Microsoft Learn, the Power Platform licensing FAQ
        #                 and the Power Automate guest-sharing page, read 2026-10-22). So the note names the activity and asks which license supports it; it never says
        #                 that the assignment under review is the use's prerequisite.
        # The "Note:" callout takes exactly ONE sentence in the dashboard, so an absence FOLLOWS the callout as a bullet of its own. A Tier-1 card is never zeroed in
        # place (OutputWriter re-inflates a Tier-1 zero to the full AnnualCost): a Positive changes the no-dependency card's confidence and text, never its figure.
        $ppUse125 = Get-PowerPlatformUseClause -Ctx $ctx -Tenant $tenant -Families @('powerapps', 'flow') -Subject guest
        $guestPpAbsence125 = ''
        if ($ppUse125.State -in @('ObservedZero', 'MeasuredZero')) { $guestPpAbsence125 = $ppUse125.Absence.Substring(0, 1).ToUpperInvariant() + $ppUse125.Absence.Substring(1) }
        # THE ONE BUILDER of the four notes (the swap card, the increment card, the covered-outright card and the no-dependency card), so the sites cannot drift.
        # $Ending is the sentence's own closing words, which differ by site and are kept exactly as they have always been: "may require the current license" on the
        # three dependency cards, "require a license" on the no-dependency card. The unread note is built once and the observed note IS the unread note plus the
        # absence sentence; any state this switch does not name reads the unread note.
        $guestAllowance125 = $false
        $guestPpNote125 = {
            param([string]$Ending)
            $unreadNote = if ($guestAllowance125) {
                "Power Apps and Power Automate use is not visible in usage reports and $Ending."
            } else {
                "Note: verify the guest does not actively use Power Platform services (Power Apps, Power Automate) -- these are not visible in usage reports and $Ending."
            }
            switch ($ppUse125.State) {
                'Positive' { "Note: the audit log shows $($ppUse125.Use) by this guest -- verify which license supports that use before changing the guest's assigned licenses." }
                'MeasuredZero' { "Note: verify the guest does not run flows or model-driven apps -- this audit does not read them, and they $Ending. $guestPpAbsence125." }
                'ObservedZero' { "$unreadNote $guestPpAbsence125, but it may not cover every environment." }
                default { $unreadNote }
            }
        }

        $E = [char]0x20AC
        $hasCA = ($ctx.MatchedScopedCaPolicy -or ($ctx.CaPolicies -and $ctx.CaPolicies -ne ''))
        $hasMDO = $ctx.MdoCoverageNonBuiltIn
        $hasMailbox = ($ctx.MailboxType -and $ctx.MailboxType -ne '' -and $ctx.MailboxType -ne 'None')
        # B2B-INVITED GUEST (2026-09-07, owner question 3 of the Exchange-leg plan, resolved on
        # Learn's "Common considerations for multitenant user management"): an account invited
        # from another organisation (Graph creationType = 'Invitation') can be assigned an
        # Exchange Online licence but cannot be issued a token for Exchange Online, so the
        # GUEST can never open the mailbox that licence provisions.
        #
        # WHAT THAT DOES NOT SAY (review round 1, owner ruling of 2026-09-07): it does not say
        # the mailbox is unused. The Learn fact is about TOKEN ISSUANCE to the guest, and SMTP
        # delivery, server-side forwarding and an internal delegate holding Full Access need no
        # such token -- so dropping the replacement plan for EVERY invited guest booked MORE on
        # a mailbox with 1,200 reads and 300 sends while the same card called that account
        # active. The leg is therefore dropped only where the mailbox is IDLE as well: every
        # measured mail counter at zero AND no forwarding target.
        #
        # IDLENESS IS A THREE-STATE READING, not a boolean. EmailRead / EmailSend /
        # EmailReceive / EmailTotal are [int] and read 0 when the emailActivity report did not
        # download, so the tenant's own ActivityData token has to say the counters were
        # collected at all (030:953's idiom) before a zero means anything; ForwardingTarget is
        # EXO-sourced and answers on its own. Where idleness cannot be established the leg
        # STAYS -- unknown is never what raises a saving on this card.
        #
        # THE RULE, in one place (rounds 1-4 together). The leg is dropped only where EVERY one
        # of these holds: the account was invited; this run measured its mail activity, both at
        # the tenant level and as a row of its own; every mail counter reads zero; no forwarding
        # target is set; this run verified the account's Exchange Online facts; no litigation
        # hold; no archive mailbox; and the mailbox size is a usable measured figure. Anything
        # else keeps the plan priced, and the card names which of them it was. The CA / MDO
        # legs are untouched on both paths (they follow the account's sign-in and mail-flow
        # scope, not the mailbox's usability). An INTERNAL guest --
        # credentials in this tenant, or a member converted to Guest -- keeps the leg and the
        # decision table. The flag fails to INTERNAL when the directory property was not
        # collected (UserContext.psm1): the dearer replacement is the conservative direction.
        $guestB2bInvited125 = [bool]$ctx.IsB2BInvitedGuest
        # MEASURED IS A REPORT FACT **AND** A ROW FACT (review round 2). The tenant token says
        # only that getEmailActivityUserDetail DOWNLOADED; UserContext.psm1:184-187 writes the
        # four counters as "if ($em) {..} else { 0 }" and :294 stamps EmailActivity into
        # MissingDataSources on exactly "-not $em", so an account with NO ROW in that report
        # carries four measured-looking zeros. Reading the token alone made every such account
        # idle for free -- and a shared, room, equipment or scheduling mailbox never appears in
        # that report at all (measured on a real audit run: the tenant token present, yet 255 of
        # 550 rows carrying the per-user marker, including 56 of 69 shared and 23 of 23 room
        # mailboxes), so an invited guest on a 60 GB shared mailbox lost its replacement plan on
        # no evidence at all. The per-user term is the signal Get-MailboxFlowRecencyNote already
        # uses for the same question.
        $guestMailMeasured125 = ($tenant -is [System.Collections.IDictionary] -and
                                 $tenant.Contains('AvailableData') -and
                                 (@($tenant['AvailableData']) -contains 'ActivityData') -and
                                 (@($ctx.MissingDataSources) -notcontains 'EmailActivity'))
        $guestMailCountersZero125 = ([int]$ctx.EmailRead -eq 0 -and [int]$ctx.EmailSend -eq 0 -and
                                     [int]$ctx.EmailReceive -eq 0 -and [int]$ctx.EmailTotal -eq 0)
        $guestMailForwards125 = -not [string]::IsNullOrWhiteSpace([string]$ctx.ForwardingTarget)
        # A HELD OR ARCHIVED MAILBOX IS NEVER IDLE (owner decision 2026-09-07). A mailbox under
        # legal hold is idle BY NATURE -- that is what a hold does -- and
        # Get-MailboxReplacementPlan is the ONLY path by which the hold or archive fact reaches
        # this card (nothing else in this file reads either one), so dropping the leg discarded
        # it: an invited guest under litigation hold got a full-removal card at Tier 1 with the
        # hold named nowhere, while the internal twin on the identical mailbox got Plan 2 and
        # the hold sentence. Nine other scenarios guard a removal claim on hold, so this is what
        # the existing doctrine already requires. The archive read is the two-field one this
        # repo uses everywhere (130:119 / 205:25), plus AutoExpandingArchive, which the
        # catalogue models as an independent flag.
        $guestMailArchived125 = ([bool]$ctx.HasArchiveMailbox -or
                                 "$($ctx.ArchiveStatus)".Trim() -eq 'Active' -or
                                 [bool]$ctx.AutoExpandingArchive)
        $guestArchiveSizeReading125 = Get-ArchiveSizeReading -Ctx $ctx
        # AND AN UNMEASURED SIZE KEEPS THE PLAN TOO (owner: "yes add it", 2026-09-07). The size
        # is not evidence about idleness, but dropping the plan on a mailbox this audit could
        # not size booked 42.00 MORE than the internal twin on identical facts AND lost the
        # data-at-risk warning, which is size-gated -- so the seat both over-booked and went
        # quiet about the content. The determination comes from Get-MailboxSizeReading, the
        # SAME function Get-MailboxReplacementPlan reads for its own row 4, rather than a
        # second copy of the rule here: Unmeasured covers a figure the mailbox-usage report
        # never returned AND one it returned unusably, while a measured zero (an absent figure
        # with no marker, i.e. an empty mailbox) stays idle. Measured as 0 of 550 rows on a
        # real audit run -- every MailboxUsage marker there co-occurs with an EmailActivity one
        # -- so this is latent rather than live, and it is closed in the safe direction.
        $guestMailSizeReading125 = Get-MailboxSizeReading -Ctx $ctx
        $guestMailSizeUnusable125 = [bool]$guestMailSizeReading125.Unmeasured
        # AND AN UNVERIFIED MAILBOX KEEPS THE PLAN AS WELL (round 4). The hold, the archive and
        # the forwarding target are all EXO-sourced, and UserContext writes the CLEAR value for
        # each of them when the sweep never answered for this account -- so on a -SkipEXO or
        # failed-sweep run the three terms below read "nothing holds this mailbox" off data
        # nobody collected, and this predicate turned that silence into a full-cost Tier-1
        # removal, while the internal twin on the identical seat kept its conservative Plan 2
        # figure and the sentence naming the unverified hold. Test-ExoDataVerified is this
        # repo's own answer to whether those facts were read for THIS account, and it is
        # HOISTED here from the SIG-04 axis block below, which reads the same flag (the PR #222
        # idiom: an axis flag belongs above every branch that reads it, not inside one of them).
        # Where it says no, idleness cannot be established, and this file's rule is then to
        # KEEP THE LEG -- the same direction every other unknown takes on this card.
        $guestExoMeasured = Test-ExoDataVerified -Tenant $tenant -Ctx $ctx
        $guestB2bIdleMailbox125 = ($guestMailMeasured125 -and $guestMailCountersZero125 -and
                                   -not $guestMailForwards125 -and $guestExoMeasured -and
                                   -not $ctx.IsLitigationHold -and -not $guestMailArchived125 -and
                                   -not $guestMailSizeUnusable125)
        $guestB2bDropsLeg125 = ($guestB2bInvited125 -and $guestB2bIdleMailbox125)

        # Capability flags for the WORDING of the two policy notes below, and nothing else. The
        # alt-stack math no longer keys on them: since PR #255 a replacement leg is priced where
        # the licences being handed back SUPPLIED the capability (the supplier census further
        # down), and a need the stack never supplied is left to the compliance card. These two
        # flags only decide whether a note says the coverage is held today or must be bought.
        $_hasEntraP1Plus = $ctx.Capabilities -and $ctx.Capabilities.ContainsKey('EntraIdTier') -and ($ctx.Capabilities['EntraIdTier'] -in @('P1','P2'))
        $_hasMdoP1Plus   = $ctx.Capabilities -and (($ctx.Capabilities['MdoP1'] -eq $true) -or ($ctx.Capabilities['MdoP2'] -eq $true))

        # Build context notes
        $notes = [System.Collections.Generic.List[string]]::new()
        $guestView = Get-LoaCaEvidenceView $ctx
        $guestScope = $guestView.General
        # The guest route replaces P1. Keep the separately reviewed role
        # caveat, but a direct risk-only gap is not a guest dependency.
        $guestCaCause125 = Get-LoaCaPrecautionCause -Ctx $ctx -Tenant $tenant
        # Older contexts can carry exact missing-source markers without a mapped note.
        # A known match remains sufficient even when other policies were unreadable.
        $guestGeneralGap125 = $guestScope.Note
        if ($guestScope.State -ne 'Covered') {
            if (!$guestGeneralGap125 -and ($guestCaCause125.ListFailed -or
                ($guestScope.State -eq 'Unknown' -and !$guestCaCause125.GeneralToken -and !$guestCaCause125.RoleUnresolved))) {
                $guestGeneralGap125 = 'The audit could not read the Conditional Access policy list.'
            } elseif ($guestCaCause125.ListFailed -and $guestGeneralGap125 -notmatch 'policy list') {
                $guestGeneralGap125 += ' The Conditional Access policy list was incomplete.'
            }
            if ($guestCaCause125.RoleUnresolved -and $guestGeneralGap125 -notmatch '\broles?\b') {
                $guestGeneralGap125 = "$guestGeneralGap125 The audit could not confirm how the account's role affects Conditional Access.".Trim()
            } elseif (!$guestGeneralGap125 -and $guestCaCause125.GeneralToken) {
                $guestGeneralGap125 = 'The audit could not confirm whether a group includes this account in Conditional Access.'
            }
        }
        $guestGap = $guestGeneralGap125
        if (!$guestGap -and ($guestView.Risk.Causes -match '^Role(Inclusion|Exclusion)$')) {
            $guestGap = $guestView.Risk.Note
        }
        if ($hasCA -and $guestScope.Count -gt 0 -and -not $guestGeneralGap125) {
            $caCount = $guestScope.Count
            if ($b2bGuestsCovered) {
                [void]$notes.Add("targeted by $caCount CA policy/policies (Entra P1 coverage provided by tenant B2B guest entitlement)")
            } elseif ($_hasEntraP1Plus) {
                [void]$notes.Add("targeted by $caCount Conditional Access policy/policies")
            } else {
                [void]$notes.Add("targeted by $caCount Conditional Access policy/policies (requires Entra ID P1)")
            }
        }
        if ($hasMDO) {
            if ($_hasMdoP1Plus) {
                [void]$notes.Add("covered by Defender for Office 365 policies")
            } else {
                [void]$notes.Add("covered by Defender for Office 365 policies (requires MDO P1)")
            }
        }
        if ($hasMailbox) {
            $mbSize = if ($ctx.MailboxSizeMB -gt 0) { " ($($ctx.MailboxSizeMB) MB)" } else { "" }
            [void]$notes.Add("has a $($ctx.MailboxType) mailbox$mbSize")
        }
        # The generic activity note only accompanies the DEPENDENCY branches -- the
        # no-dependency branch renders its own richer clause (held SKU + per-workload
        # counters, ord 44) and must not state the same fact twice (self-review 2026-07-10).
        if ($ctx.HasAnyActivity -and ($hasCA -or $hasMDO -or $hasMailbox)) { [void]$notes.Add("shows recent M365 workload activity") }
        $contextStr = if ($notes.Count -gt 0) { " Note: this guest $($notes -join '; '). " } else { " " }

        # SIG-04 axis measurement -- HOISTED above the dependency split (CodeRabbit PR #222
        # finding 1, verified real: these flags used to be computed inside the
        # no-dependency branch only, so a guest whose MEASURED axis found a dependency
        # -- e.g. a mailbox -- while another axis's collection FAILED landed in the
        # dependency branch below with no caveat at all: the alternative stack priced
        # only what was measured and the card never said the other axis was unmeasured).
        # All three dependency reads above ($hasCA / $hasMDO / $hasMailbox) read FALSE for
        # every user when their collection failed (a failed CA fetch empties
        # ctx.CaPolicies tenant-wide, MDO likewise, MailboxType stays blank on a
        # -SkipEXO/failed-sweep run). Three-state per axis: measured axes behave exactly
        # as before; an unmeasured axis is NAMED on whichever branch renders. The BOOKED
        # FIGURES deliberately do not move (owner escalation ruling 1, 2026-08-29: book
        # at Review, the 275 DR-002 posture) -- every dependency sub-branch below is
        # already Confidence Review, and the no-dependency branch demotes on unmeasured.
        # Gate idioms: CaDataLoaded (200/255/260's), MdoCoverageChecked (020:195's),
        # Test-ExoDataVerified -Ctx (per-user depth, hybrid-aware) -- absent keys read
        # measured, so every pre-existing fixture and run keeps today's behavior.
        $guestCaMeasured = -not $guestCaCause125.ListFailed
        $guestMdoMeasured = if ($tenant -and $tenant.ContainsKey('MdoCoverageChecked')) { [bool]$tenant.MdoCoverageChecked } else { $true }
        # $guestExoMeasured is the third axis flag. It is assigned ABOVE, beside the B2B
        # idleness terms that read it too (round 4) -- one assignment, two readers.
        $guestClearAxes      = [System.Collections.Generic.List[string]]::new()
        $guestUnmeasuredAxes = [System.Collections.Generic.List[string]]::new()
        if ($guestExoMeasured) { [void]$guestClearAxes.Add('mailbox') }                  else { [void]$guestUnmeasuredAxes.Add('mailbox') }
        if (-not $guestGeneralGap125) {
            if ($guestCaMeasured -or $guestScope.Count) { [void]$guestClearAxes.Add('Conditional Access') } else { [void]$guestUnmeasuredAxes.Add('Conditional Access') }
        }
        if ($guestMdoMeasured) { [void]$guestClearAxes.Add('Defender for Office 365') }  else { [void]$guestUnmeasuredAxes.Add('Defender for Office 365') }
        # Rendered on the DEPENDENCY branches: names the axis whose absence-of-a-finding
        # is unmeasured, so the priced replacement stack is never read as complete when a
        # collection failed. Text-only -- the figures stay booked per ruling 1.
        $guestDepUnmeasuredNote = if ($guestUnmeasuredAxes.Count -gt 0) {
            " Note: $($guestUnmeasuredAxes -join ' and ') coverage was not measured on this run -- a dependency there would not appear in this assessment and could require an additional license; verify before acting."
        } else { "" }

        # THE EXCHANGE DLP RIGHT (audit finding 37). Exchange Online Plan 1 and Kiosk carry no Purview DLP right. Every route of this card takes away or replaces
        # each paid licence -- the residual route keeps only what an earlier card already changes -- so where the paid stack carries the right (a suite or
        # Exchange Online Plan 2) that stack is what may not carry it afterwards; the one exception, a route that buys Plan 2 back, is read beside the route
        # below. A guest is never treated as a dead account (owner ruling 2026-12-14); an account SHOWN to have no Exchange Online mailbox is not held. A held card books nothing, claims nothing and is Tier 2
        # (OutputWriter re-inflates a Tier-1 zero). A free Plan 2 is not in the paid stack: no route takes it away.
        $guestDlpStack125 = Get-PaidSkuStack -Ctx $ctx -Tenant $tenant
        $guestDlpGate125 = Get-LoaExchangeDlpMoveGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($guestDlpStack125)

        # THE TELEPHONE SERVICE (audit finding 32). Every route of this card takes away or replaces each license, so the question is the
        # same on every arm. A held card states who holds what and why nothing is proposed, with no route and no figure. A quiet
        # suite without a separate voice license keeps its figure; Invoke-Scenarios adds the request to verify the number.
        $guestPhoneGate125 = Get-LoaTeamsPhoneGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($ctx.SkuList)
        $guestPhoneHold125 = {
            param($Card)
            if (-not $guestPhoneGate125.Blocked) { return }
            Set-LoaRemovalHold -Rec $Card -Gate (Join-LoaRemovalGate -Dlp $guestDlpGate125 -Phone $guestPhoneGate125) -RemovedSkus @($guestDlpStack125) `
                -Lead ("External/guest user holding a paid license ($E$($ctx.AnnualCost.ToString('N2', [cultureinfo]::InvariantCulture))/yr).$contextStr" +
                    "B2B guests can access shared Teams and SharePoint resources via their home tenant license. $unassessedSentence125").TrimEnd() `
                -Keep "$guestDepUnmeasuredNote$guestDataAtRiskNote$guestArchiveAtRiskNote125" -Proposal 'Removing or replacing the license'
        }

        # THE MONEY SENTENCE of the arms that book: as it was, or -- on a held card -- why it is held and the figure for comparison only.
        $guestMoneySentence125 = {
            param([decimal]$Amount)
            if ($guestAllowance125) { return '' } # The annual badge follows the allowance and all caveats.
            $figure = "$E$($Amount.ToString('N2', [cultureinfo]::InvariantCulture))/yr"
            if ($guestDlpGate125.Blocked) { "$($guestDlpGate125.Note.TrimStart()) The proposed change would otherwise save about $figure -- shown for comparison only and not booked here." }
            else { "Potential savings: $figure." }
        }

        # F7 (2026-09-03 same-seat sweep, fix round): the data-at-purge-risk warning for a
        # guest whose licence this card proposes to remove outright.
        #
        # It has to live HERE rather than in 050-NoActivity because that scenario now hands
        # licensed guests to this one, and its COLD_STORAGE sibling -- a Savings-0 card whose
        # whole job is "this account holds data that dies with the licence" -- went with it.
        # Dropping a data-loss warning is not an acceptable side effect of moving a money
        # finding, so the warning follows the seat to its new owner.
        #
        # Byte-for-byte the 040-Dormant $dataBackupNote idiom (040:165-176): the same >100 MB
        # threshold on either store, the same GB rounding, the same shared OneDrive retention
        # fact, and "IMPORTANT:" as the lead-in rather than "Note:" so it can never collide
        # with a hold disclosure's own NOTE/CAUTION keyword. ONE sentence, capitalised and
        # period-terminated, appended after a terminal period so the dashboards' splitter
        # ejects it as its own callout instead of gluing it onto the previous bullet.
        #
        # Appended to the arms that take the whole stack away: the covered-outright arm and the
        # no-dependency arm, both of which propose removing every licence on the seat. The
        # dependency arm that proposes a REPLACEMENT carries its own variant instead (PR #255
        # review, widened twice this PR): none of the three replacement plans licenses OneDrive,
        # so OneDrive content dies with the change whatever the route.
        #
        # THE MAILBOX HALF IS NOT ALWAYS KEPT (review round 1). That note named OneDrive alone
        # on the reasoning that the Exchange leg keeps the mailbox wherever one is owed -- true
        # until this PR, and false now that an idle invited-guest mailbox is priced no
        # replacement plan at all. Where the route the card SHOWS carries no Exchange leg, the
        # mailbox dies with the change exactly as OneDrive does, and the note says so; where a
        # leg is priced it is the plan that keeps the mailbox and the note names OneDrive alone,
        # byte-identically to before.
        $guestHasMbData = ($null -ne $ctx.MailboxSizeMB -and $ctx.MailboxSizeMB -gt 100)
        $guestHasOdData = ($null -ne $ctx.ODStorageMB -and $ctx.ODStorageMB -gt 100)
        $guestDataAtRiskNote = ""
        if ($guestHasMbData -or $guestHasOdData) {
            $guestDataParts = @()
            if ($null -ne $ctx.MailboxSizeMB -and $ctx.MailboxSizeMB -gt 0) { $guestDataParts += "mailbox: $([math]::Round($ctx.MailboxSizeMB / 1024, 1)) GB" }
            if ($null -ne $ctx.ODStorageMB -and $ctx.ODStorageMB -gt 0) { $guestDataParts += "OneDrive: $([math]::Round($ctx.ODStorageMB / 1024, 1)) GB" }
            if ($guestDataParts.Count -gt 0) {
                $guestOdSuffix = if ($guestHasOdData) { "; $(Get-UnlicensedOneDriveRetentionFact)." } else { "." }
                $guestDataAtRiskNote = " IMPORTANT: this account has data ($($guestDataParts -join ', ')) -- back up or migrate this content before removing the license$guestOdSuffix"
            }
        }
        # ArchiveSizeMB is a retained per-mailbox reading. Use it even when the stage-wide
        # collector flag is false: another mailbox may be the one that failed. A null reading
        # remains unmeasured and is never rendered as zero.
        #
        # THE SHAPE IT SERVES (re-justified in round 3): a seat whose whole paid stack is a
        # determined "No" for mailboxes -- Microsoft 365 F1 is the real one, CalendarOnly --
        # held by a guest with an orphan archive and a nearly empty primary. That seat takes a
        # whole-stack arm, prices no replacement plan because nothing on it licenses a mailbox,
        # and carried no data warning at all because the sized note is gated on the primary.
        # The motivating example this comment used to give -- an IDLE INVITED guest with an
        # active archive -- is closed: since round 2 an archive makes such a mailbox non-idle,
        # so it keeps its plan and never reaches these arms.
        #
        # WHOLE-STACK ARMS ONLY, beside the note above. Where a replacement plan IS priced the
        # archive travels with it by construction: an archive forbids the Kiosk row outright
        # (row 5), a bounded one is what Plan 1 natively hosts, and an auto-expanding one takes
        # row 2 to Plan 2 -- so no priced leg ever leaves an archive behind.
        $guestArchiveAtRiskNote125 = if ($guestMailArchived125 -and $guestArchiveSizeReading125.Measured) {
            $guestArchiveGb125 = [math]::Round($guestArchiveSizeReading125.Mb / 1024, 1)
            " IMPORTANT: this account has a measured archive mailbox ($guestArchiveGb125 GB) -- back up or migrate it before removing the license."
        } elseif ($guestMailArchived125) {
            " IMPORTANT: this account has an archive mailbox whose size was not measured on this run -- back up or migrate it before removing the license."
        } else { "" }

        # A REMOVAL ALREADY CLAIMED IS NOT A SECOND FINDING -- the routing fact FOUR arms below read,
        # hoisted above the dependency split so all of them can gate on it: the covered-outright arm,
        # the increment arm, the increment-zero sentence inside the Savings-0 arm, and the
        # no-dependency block's own already-claimed arm.
        #
        # A Tier-1 prior that books euros is a full-cost removal by this repo's own convention, and
        # the action it recommends is the action this card would recommend: its figure IS the whole
        # account, so there is no increment left to book over it. A Tier-2 prior is a swap or a
        # downgrade that leaves a cheaper licence on the seat, and there the whole-account route is
        # still a separate, larger finding -- which is what the increment books.
        #
        # EVERY TIER-1 PRODUCER THAT CAN REACH A GUEST BEFORE THIS CARD IS A WHOLE-STACK REMOVAL,
        # which is what makes reading the flag as "these licences are already being removed"
        # sound: 020-SharedMailbox's safe-removal arm, 030-NeverSignedIn and 040-Dormant's removal
        # arms all stamp Get-PaidSkuStack, and 091's Tier-1 arm fires only when the standalone
        # Teams licence is the sole paid SKU on the seat (it demotes to Tier 2 the moment another
        # paid licence is held). 010 cannot reach here at all -- 125 returns on
        # Test-DisabledForRemoval above -- and 050-NoActivity returns outright on IsGuest
        # (050:38). That last exit also closes the Tier-1 hatch landmine: the only producer of
        # Metadata.NoActRightsizeSave is 050, so no partial-figure Tier-1 carrier can precede this
        # card on a guest and be read here as a full-cost removal.
        $guestRemovalClaimed125 = $false
        if ($priorResults) {
            foreach ($_pTag in @($priorResults.Keys)) {
                foreach ($_pRec in $priorResults[$_pTag]) {
                    if ($null -eq $_pRec) { continue }
                    if ($_pRec.Tier -eq 1 -and $_pRec.Savings -gt 0) { $guestRemovalClaimed125 = $true; break }
                }
                if ($guestRemovalClaimed125) { break }
            }
        }

        $rec = [Recommendation]::new()

        # An unresolved policy can require checking the paid stack even
        # without another dependency. It is not a measured policy match.
        $guestMayNeedP1125 = -not $hasCA -and -not $b2bGuestsCovered -and
            -not $guestRemovalClaimed125 -and $guestCaCause125.Cause -ne 'None'
        $guestReserve125 = $false
        $guestProtected025 = $false
        $guestKeepRoute125 = $false
        if ($hasCA -or $hasMDO -or $hasMailbox -or $guestMayNeedP1125) {
            $guestPaidStack125 = $guestDlpStack125
            $guestPossibleP1Suppliers125 = [System.Collections.Generic.List[string]]::new()
            $guestOff125 = if ($guestMayNeedP1125 -and $tenant) { Get-LoaUserLicenseOffEntry -Ctx $ctx -Tenant $tenant }
            $guestSkuData125 = if ($tenant -is [System.Collections.IDictionary] -and $tenant.Contains('SkuData')) { $tenant['SkuData'] } else { $null }
            # The bundle-row table the supplier census below reads: the HELD spelling's row
            # first, the canonical base's only when the held spelling has no row of its own
            # (the PR #153 rule).
            $guestSiRows125 = if ($null -ne $guestSkuData125 -and $guestSkuData125.ContainsKey('SuiteIncludes')) { $guestSkuData125['SuiteIncludes'] } else { $null }
            # The set the supplier census below filters its tokens through: the DISABLED-PLAN-AWARE
            # bundle view (the 080 RC5 / 050 BF-120 / 190 idiom), so a service plan the tenant
            # has switched off inside a suite is never re-admitted by it, read as the licences that
            # cover THE ACCOUNT hold it (Helpers' Get-LoaPersonalEffectiveSkuSet; review finding B2 on
            # scenario 110's Teams Rooms commit). ctx.EffectiveSkuSet is the union over every held
            # licence, a Teams Rooms licence included, and a Teams Rooms licence is a DEVICE licence
            # (owner rulings 2026-11-21 and 2026-11-22): its plans cover a room device and no one else,
            # and a guest-typed room that holds one has already returned its own card at the top of
            # this scenario, so a Teams Rooms licence met below is on an account the audit does not know
            # to be a room device. Read through the union, the Entra ID P1 of that licence would pass the
            # token filter for a licence whose OWN P1 plan is switched off, and the account would read as
            # supplied with P1 by the very licence it lacks P1 on. An account holding no Teams Rooms
            # licence gets a copy of ctx.EffectiveSkuSet, so every other seat reads exactly as before,
            # and a $null set (a fixture that never built one) stays $null, which filters no token (the
            # census below says why).
            $guestEffSet125 = $null
            if ($null -ne $ctx.EffectiveSkuSet) { $guestEffSet125 = Get-LoaPersonalEffectiveSkuSet -Ctx $ctx -Tenant $tenant }
            # WHAT SUPPLIES EACH CAPABILITY -- ONE CENSUS, TWO VIEWS (round-8 review, the
            # model decision).
            #
            # A replacement leg is priced exactly where the licences being HANDED BACK supplied
            # a capability the account NEEDS, so the card needs one fact per paid licence: does
            # THIS licence carry Entra ID P1, does it carry MDO P1. The census below answers that
            # per SKU over the whole paid stack, and the two views the card needs both read it:
            #   * the WHOLE view -- does anything on the seat supply it -- selects the ARM;
            #   * the RESIDUAL view -- does anything THIS card hands back supply it -- prices the
            #     LEGS.
            # On an unclaimed seat the two sets ARE the same set, so the two views agree by
            # construction and there is only ever one model to reason about.
            #
            # TWO SOURCES PER LICENCE, because one of them is not enough (round-7 review, R7-1).
            # Merge-UserCapabilities returns a FULLY POPULATED hashtable whose defaults are
            # EntraIdTier 'Free' and MdoP1 $false, so a spelling with no planCapabilities entry
            # and no alias reads there exactly like one the catalogue positively says carries
            # neither -- and that read RAISES a figure here, so it cannot stand alone. Measured:
            # a guest on Microsoft 365 F1 plus Microsoft 365 Security and Compliance for
            # Frontline Workers, no mailbox, in Defender for Office 365 scope. That add-on's
            # bundle row carries ATP_ENTERPRISE and it has NO capability profile at all, so the
            # Defender need read as unsupplied and the card told the reader the licences held on
            # the account do not supply Defender coverage. Its sibling Microsoft 365 Defender
            # Suite for Frontline Workers -- same shape, same seat, but WITH a profile whose
            # MdoP1 is true -- was correct throughout. So bundle evidence counts too, through the
            # DISABLED-PLAN-AWARE set built above ($guestEffSet125: ctx.EffectiveSkuSet read as the licences that cover the account hold it; the 080 RC5 /
            # 050 BF-120 / 190 idiom): a service plan the tenant has switched off inside a suite is never re-admitted by it.
            #
            # THE DISABLED-PLAN GUARD COVERS THE TOKEN LEG ONLY, said exactly rather than left to
            # be read off the sentence above. Merge-UserCapabilities answers from the catalogue's
            # per-product profile and never sees UserDisabledPlansMap, so a suite whose AAD_PREMIUM
            # or ATP_ENTERPRISE plan the tenant has switched off still reads as supplying the
            # capability through that leg. The consequence is a leg priced where the account may
            # not in fact have had the coverage, which LOWERS the booked figure -- the same
            # conservatism Get-SkuMailboxGrant documents for its own service-plan blindness, and
            # the same direction as 'Unknown' everywhere in this file.
            #
            # PAID ONLY, the same load-bearing restriction the mailbox axis carries: only the
            # licences this card TAKES AWAY can leave a capability unlicensed, and a free co-held
            # entitlement is never taken away.
            #
            # KNOWN CONSERVATISM, named rather than left for the next reader. The leg asks only
            # whether the licences handed back supplied the capability, not whether something
            # SURVIVING also supplies it. Where a free co-held entitlement independently carries
            # Entra ID P1 the leg is still priced, so the saving is LOWER than it could be --
            # the under-commit direction. A survivor test (the Test-ComplianceTokenSurvives
            # class) is the closing move and is deliberately not made here.
            #
            # THE ARCHIVE, A THIRD QUESTION (2026-10-03, owner decision): does THIS licence carry
            # Exchange Online Archiving -- EXCHANGE_ARCHIVE on the held spelling's own bundle row.
            # Microsoft 365 F5 Compliance, F5 Security + Compliance and Security and Compliance for
            # Firstline Workers carry it with NO mailbox plan, so the mailbox axis above reads them
            # a determined 'No' (an archive plan is not a mailbox -- Test-SkuGrantsMailbox), and
            # handing one back from a mailbox that needs its archive priced nothing. Beside the
            # archiving add-on that 070 puts forward as included in it, the two cards then left a
            # mailbox on hold with no archive licence at all. Only the RESIDUAL Exchange leg reads
            # this answer -- see its gate.
            $guestP1SupplierSkus125 = [System.Collections.Generic.List[string]]::new()
            $guestMdoSupplierSkus125 = [System.Collections.Generic.List[string]]::new()
            $guestArchiveSupplierSkus125 = [System.Collections.Generic.List[string]]::new()
            foreach ($_sSku in $guestPaidStack125) {
                $_sClean = ($_sSku -replace '[\u200B\uFEFF]', '').Trim()
                if (-not $_sClean) { continue }
                $_sP1 = $false
                $_sMdo = $false
                $_sArc = $false
                # Merge-UserCapabilities over ONE spelling is that spelling's own profile, and
                # merging is a union (max EntraIdTier, OR-ed booleans), so the per-licence
                # answers recompose to exactly what a whole-set call would have said.
                $_sCaps = Merge-UserCapabilities -SkuList ([string[]]@($_sClean))
                if ($_sCaps['EntraIdTier'] -in @('P1', 'P2')) { $_sP1 = $true }
                if (($_sCaps['MdoP1'] -eq $true) -or ($_sCaps['MdoP2'] -eq $true)) { $_sMdo = $true }
                $_sTokens = [System.Collections.Generic.List[string]]::new()
                [void]$_sTokens.Add($_sClean)
                if ($null -ne $guestSiRows125) {
                    $_sRow = $null
                    if ($guestSiRows125.ContainsKey($_sClean)) { $_sRow = @($guestSiRows125[$_sClean]) }
                    else {
                        # LANDMINE-ONLY, said plainly (round-8 review): Build-UserContext expands
                        # EffectiveSkuSet from the HELD spelling's row alone, so a rowless alias's
                        # canonical tokens never survive the intersection below; the only rowless
                        # alias whose canonical carries AAD_PREMIUM is the unpriced
                        # M365_E5_SUITE_COMPONENTS, which Merge-UserCapabilities already answers
                        # through its own alias hop. Kept so a future row cannot drift.
                        $_sCanon = Resolve-SkuCanonicalBase -Sku $_sClean -SkuData $guestSkuData125
                        if ($_sCanon -and $_sCanon -ne $_sClean -and $guestSiRows125.ContainsKey($_sCanon)) { $_sRow = @($guestSiRows125[$_sCanon]) }
                    }
                    if ($null -ne $_sRow) { foreach ($_sEntry in $_sRow) { if ($_sEntry) { [void]$_sTokens.Add([string]$_sEntry) } } }
                    # The archive is read from the HELD spelling's own row (never the canonical hop:
                    # the US-government spellings of F5 Compliance are rowless by decision) and
                    # BEFORE the switched-off filter below, by PR #323's rule
                    # (Get-SwitchedOffArchiveLicenses): an archive plan the tenant switched off is
                    # held and paid for, not missing, so a licence carrying it still owes the
                    # replacement when it is handed back from a mailbox that needs an archive.
                    if ($guestSiRows125.ContainsKey($_sClean) -and @($guestSiRows125[$_sClean]) -contains 'EXCHANGE_ARCHIVE') { $_sArc = $true }
                }
                # A $null EffectiveSkuSet -- a fixture that never built one -- filters no token, so
                # an absent set reads as "no objection" rather than as a negative and cannot be
                # what raises a figure either. An EMPTY (non-null) set filters EVERY token, which
                # runs the other way; that case is unreachable in production (Build-UserContext
                # always seeds the held partnumber, and this branch needs AnnualCost > 0) and the
                # fixtures build the set from catalogue rows.
                foreach ($_sTok in $_sTokens) {
                    if (($null -ne $guestEffSet125) -and (-not $guestEffSet125.Contains($_sTok))) { continue }
                    if ($_sTok -ieq 'AAD_PREMIUM' -or $_sTok -ieq 'AAD_PREMIUM_P2') { $_sP1 = $true }
                    if ($_sTok -ieq 'ATP_ENTERPRISE') { $_sMdo = $true }
                }
                # A TEAMS ROOMS LICENCE IS NO SUPPLIER OF THIS ACCOUNT'S ENTRA ID P1 (owner rulings 2026-11-21 and 2026-11-22; review finding B2 on scenario 110's Teams Rooms
                # commit). It is a DEVICE licence: the catalogue rows of Teams Rooms Pro and Premium name Entra ID P1 for the room device, a guest-typed room that holds one has
                # already returned its own card at the top of this scenario, and a Teams Rooms licence met here is therefore on an account the audit does not know to be a room
                # device, where its P1 covers nobody. Handing it back creates no replacement obligation, and counting it as the supplier priced one anyway -- a guest with a mailbox
                # on Plan 1 and Teams Rooms Pro in Conditional Access scope booked 339.48 here, the whole account less an Entra ID P1 and a Plan 1, beside the 76.92 that
                # 110-ComplianceGaps books for the same P1. Both views read this list, so the whole-account route, the residual route and the sentences that say what is supplied
                # stay one story. Only the P1 answer is cleared: the licence is still paid for and still in the stack, and no Teams Rooms row names Defender for Office 365 or an
                # archive plan (tests/RoomsWholeAccountReads.Tests.ps1 reads the catalogue), so the other two answers are what they were.
                if ($_sP1 -and (Test-SkuIsTeamsRoomsLicense -Sku $_sClean)) { $_sP1 = $false }
                if ($_sP1)  { [void]$guestP1SupplierSkus125.Add($_sSku) }
                # A profile can describe a prerequisite. For a possible
                # replacement, require the held product itself to supply the
                # plan. A live token from another license cannot establish that.
                if ($_sP1 -and $guestMayNeedP1125) {
                    $_off = if ($guestOff125) { $guestOff125[$_sClean] }
                    $_ownPlans = if ($null -ne $guestSiRows125) { $guestSiRows125[$_sClean] }
                    $_liveP1 = ($null -eq $guestEffSet125 -or $guestEffSet125.Contains('AAD_PREMIUM')) -and
                        ($_sClean -eq 'AAD_PREMIUM' -or $_ownPlans -contains 'AAD_PREMIUM') -and
                        $_off -notcontains 'AAD_PREMIUM'
                    $_liveP2 = ($null -eq $guestEffSet125 -or $guestEffSet125.Contains('AAD_PREMIUM_P2')) -and
                        ($_sClean -eq 'AAD_PREMIUM_P2' -or $_ownPlans -contains 'AAD_PREMIUM_P2') -and
                        $_off -notcontains 'AAD_PREMIUM_P2'
                    if ($_liveP1 -or $_liveP2) { [void]$guestPossibleP1Suppliers125.Add($_sSku) }
                }
                if ($_sMdo) { [void]$guestMdoSupplierSkus125.Add($_sSku) }
                if ($_sArc) { [void]$guestArchiveSupplierSkus125.Add($_sSku) }
            }
            if ($guestPossibleP1Suppliers125.Count -and -not $guestPhoneGate125.Blocked) {
                # Only a retained, unclaimed personal right can cover the
                # account independently of either hand-back route.
                $guestPriorKeys125 = Get-PriorClaimedSkus -PriorResults $priorResults
                $guestRetained125 = @($ctx.SkuList | Where-Object {
                    $_ -notin $guestPaidStack125 -and $_ -notin $guestPriorKeys125
                })
                $guestDisabled125 = if ($tenant.UserDisabledPlansMap) { $tenant.UserDisabledPlansMap[$ctx.UPN] }
                $guestReserve125 = -not (Test-ComplianceTokenSurvives -SkuList $guestRetained125 -RemovedSku '' -Token 'AAD_PREMIUM' -SkuData $guestSkuData125 -DisabledPlans $guestDisabled125 -LicenseOffTokens $guestOff125)
                $guestSupplierKeys125 = @($guestPossibleP1Suppliers125 | ForEach-Object { ($_ -replace '[\u200B\uFEFF]', '').Trim() })
            }
        }

        $guestDependencies125 = $hasCA -or $hasMDO -or $hasMailbox
        if ($guestDependencies125 -or $guestReserve125) {
            # Guest has dependencies -- calculate cheaper alternative stack.
            # Only include components the guest does NOT already have via current license,
            # otherwise the "swap to" total is fictitious and overstates savings.
            [decimal]$altMonthly = 0
            $altParts = [System.Collections.Generic.List[string]]::new()
            # Price-guard bookkeeping: a dependency leg whose price row is missing (returns 0)
            # would UNDERSTATE the alternative stack and OVERSTATE the booked delta -- track it
            # and demote instead of inventing a figure (never-invent-prices house rule).
            $unpricedLegs = [System.Collections.Generic.List[string]]::new()

            # BF-101 (same-seat class a, SUBTRACTION -- not deference): this branch's figure is
            # the WHOLE account (ctx.AnnualCost) minus the replacement stack, so any earlier
            # scenario that already booked one of the guest's individual licences is inside
            # this number too. Measured: a guest on SPE_E3 + VISIOCLIENT (EUR 632.04/yr) with a
            # mailbox drew EUR 104.40 from 095-Shelfware's Visio claim AND EUR 590.04 here --
            # EUR 694.44 booked against a EUR 632.04 stack, i.e. more than the account costs.
            #
            # DEFERRING WOULD BE WRONG. The guest finding is not an alternative treatment of
            # the Visio licence; it is a real, independent finding about the OTHER licences on
            # the seat, and suppressing it would delete the larger part of the truth to fix
            # the smaller. So the baseline is netted instead: subtract what is already claimed,
            # keep the card, and disclose the netting.
            #
            # Priced at the claimed SKU's OWN full price, deliberately NOT at the prior rec's
            # booked Savings. The prior's figure may be a delta against a different baseline
            # (095 books a downgrade delta, 025 books a whole-account delta), so it is not a
            # per-SKU quantity at all -- whereas a SKU's list price is a fact. This
            # under-commits when the prior only claimed part of a licence, which is the
            # single-claimant convention's intended direction.
            #
            # INTERSECTED WITH ctx.SkuList: a prior claim naming a SKU this guest does not
            # hold says nothing about this guest's cost, and pricing it would shrink the
            # residual by euros the seat never paid.
            #
            # ASSIGN FIRST, THEN FILTER -- do NOT pipe the helper's output directly. It returns
            # with the leading-comma idiom (`return ,[string[]]...`) so a single claimed SKU
            # survives as an array instead of unwrapping to a bare string; piping that return
            # value hands the pipeline ONE object (the inner array), and `$_ -in $ctx.SkuList`
            # then compares an array against the list -- which silently matches for a 1-element
            # claim and silently fails for a 2-element one. Same trap the repo already documents
            # for Get-TargetStackDisplay ("consume BARE, never @()-wrap"). Assignment unwraps the
            # protective wrapper, after which the pipeline sees the individual SKU strings.
            # ZERO-WIDTH-STRIPPED ON BOTH SIDES, like every other SKU comparison in this file (the
            # supplier census below and the prior sum further down both do it). A stamp carrying a
            # zero-width space -- a spelling a producer read from a source that had one -- was
            # recognised as held here (-in is culture-aware and ignores the character) but priced at
            # nothing (the price lookup missed the dirty spelling until 2026-10-01), while the prior
            # sum downstream matched it and netted the prior's booked Savings (it nets a figure, it
            # prices nothing): the seat kept the claimed licence in its baseline AND netted that figure. Pre-existing asymmetry, closed here because the increment reads
            # both terms. The STRIPPED spelling is what gets priced and named.
            $guestSkuListClean125 = @($ctx.SkuList | ForEach-Object { ($_ -replace '[\u200B\uFEFF]', '').Trim() } | Where-Object { $_ })
            $guestAllClaimed = Get-PriorClaimedSkus -PriorResults $priorResults
            $guestClaimedSkus = @($guestAllClaimed | ForEach-Object { ($_ -replace '[\u200B\uFEFF]', '').Trim() } |
                                   Where-Object { $_ -and ($_ -in $guestSkuListClean125) })
            [decimal]$guestClaimedMonthly = 0
            # Test-SkuIsAssessable (the class rule of 2026-10-12): a claimed licence the row's cost does not hold (a tenant-level or
            # Dynamics 365 app licence) takes nothing out of a baseline it was never in.
            foreach ($_gSku in $guestClaimedSkus) { if (-not (Test-SkuIsAssessable -Sku $_gSku)) { continue }; $guestClaimedMonthly += (Get-SkuMonthlyPrice $_gSku) }
            $priorClaimedCost = [math]::Round($guestClaimedMonthly * 12, 2)
            # Max floor: a claimed stack priced at or above the account's recorded AnnualCost
            # (rounding, a stale price row, a SKU priced differently to what this seat pays)
            # reads as "nothing left to claim" rather than as a negative baseline.
            #
            # STILL DEFENSIVE ONLY under the increment model, and provably so (fix round 2 measured
            # it): $guestResidual's one consumer is the residual route below, which floors its own
            # term -- prior + Max(0, residual - altAnnual) -- so a negative residual reaches no
            # figure either way (a 600.00 claim on a 476.04 stack books the same route with and
            # without this Max). Kept so a future consumer cannot inherit a negative baseline
            # unnoticed; it is the posture the savings-aware term further down shares.
            $guestResidual = [math]::Max([decimal]0, $ctx.AnnualCost - $priorClaimedCost)

            # THE REPLACED STACK -- the licences this card actually proposes to take away,
            # and why the mailbox leg below has to know them (review rounds on PR #255).
            #
            # The leg used to be priced on $hasMailbox alone -- the bare fact that a mailbox
            # EXISTS -- without asking whether the licences being removed are the ones
            # supplying it. Where the residual is a Windows OS subscription, which supplies no
            # mailbox at all, the card quoted an Exchange Online Plan 1 replacement (42.00/yr)
            # against an 83.16/yr licence and booked 41.16: a remedy priced for a gap the
            # removal does not open. Same class as 028's issue #44, where a device-only kiosk
            # was credited an MDO P1 remedy for a mailbox it never had.
            #
            # Measured on the round-3 sweep (6,864 seats; the round-8 grid is 16,168): 44 seats, in two shapes. 28 are <suite>+Windows
            # stacks where an earlier scenario has already claimed the suite -- 090 SWAPS it for
            # its no-Teams twin, which still bundles Exchange, so the mailbox never loses its
            # licence -- and 16 are Windows-only stacks where nothing on the seat supplies the
            # mailbox in the first place. Both booked 41.16 against an 83.16 licence.
            #
            # It is not merely a smaller figure. 215-WindowsLicenseWaste stands down on any
            # booked GUEST_REVIEW, so the understated figure SUPPRESSED the correct 83.16
            # Windows reclaim and the row ended at 41.16. That is why the stand-down was
            # blocked in review rather than accepted under 232's smaller-of-two-alternatives
            # convention: the convention covers a genuinely cheaper alternative, never a defect.
            $replacedSkus125 = @($ctx.SkuList | Where-Object { $_ -notin $guestClaimedSkus })
            # Free/authored-zero SKUs survive this cost-removal assessment. They are the only
            # held products this card can prove remain: a paid SKU claimed by an earlier card
            # may be removed or swapped, so a prior claim is never retained-rights evidence.
            $guestRetainedArchiveSkus125 = @($ctx.SkuList | Where-Object { $_ -notin $guestPaidStack125 })
            # WHAT EARLIER CARDS ALREADY BOOK ON THIS STACK -- the increment model's second term
            # (this PR). Where an earlier assessment has already put a figure forward for a licence on
            # this seat, the whole-account route below is not a second, independent saving: it is the
            # same euros plus a bit more, and the bit more is what this card books. The idiom is
            # 130-ExoRightSizing's against 120's figure and 178's against 175's.
            #
            # THE PRIOR'S OWN BOOKED FIGURE, not the claimed SKU's list price, because the two answer
            # different questions. $priorClaimedCost above prices the licences a prior card CLAIMED, to
            # subtract from a baseline that counts them; the term here is what the row already SHOWS for
            # this seat, to subtract from a route that supersedes it. Adding a route's whole total to a
            # figure the row already carries is the double count this term removes.
            #
            # SKU-PRECISE, the class-(b) rule, and that term is LIVE: a stamp naming licences this
            # guest does not hold says nothing about this guest's cost, and counting it would shrink
            # the figure by euros the seat never paid. A $null entry is skipped -- a scenario whose
            # Evaluate returns $null through a scriptblock emits one into the array. Spellings are
            # zero-width-stripped on both sides and compared case-insensitively (`-in`), like every
            # other SKU comparison in this file.
            #
            # THE SAVINGS-AWARE TERM IS DEFENSIVE ONLY here, said plainly rather than left as an
            # unfalsifiable guard (the posture the $guestResidual Max above already takes). It is
            # the class-(a) rule and it belongs in the loop, but a Savings-0 card would add 0 to a
            # SUM, so removing it changes no figure -- mutation-probed, the whole guest suite stays
            # green. Where savings-awareness is genuinely load-bearing is Get-PriorClaimedSkus above,
            # whose own claimed-SKU list decides $priorClaimedCost and the disclosure; that one has
            # a real control (the Savings-0 stamp It in the BF-101 Describe). Kept because a rec
            # carrying a negative figure, or a future reader summing something other than money,
            # would make it decide again.
            $guestPaidStackClean125 = @($guestPaidStack125 | ForEach-Object { ($_ -replace '[\u200B\uFEFF]', '').Trim() } | Where-Object { $_ })
            [decimal]$guestPriorBooked125 = 0
            if ($priorResults) {
                foreach ($_gpTag in @($priorResults.Keys)) {
                    foreach ($_gpRec in $priorResults[$_gpTag]) {
                        if ($null -eq $_gpRec) { continue }
                        if ($_gpRec.Savings -le 0) { continue }
                        if (-not ($_gpRec.Metadata -and $_gpRec.Metadata.ContainsKey('FlaggedSkus'))) { continue }
                        $_gpFlagged = @($_gpRec.Metadata['FlaggedSkus'] | Where-Object { $_ } |
                                        ForEach-Object { ($_ -replace '[\u200B\uFEFF]', '').Trim() })
                        if (@($_gpFlagged | Where-Object { $_ -in $guestPaidStackClean125 }).Count -gt 0) {
                            $guestPriorBooked125 += [decimal]$_gpRec.Savings
                            if ($guestReserve125 -and $_gpTag -eq 'NON_HUMAN_PREMIUM' -and
                                $_gpRec.Metadata.CaReplacement -is [bool] -and $_gpRec.Metadata.CaReplacement -and
                                @($_gpFlagged | Where-Object { $_ -in $guestSupplierKeys125 }).Count -gt 0) {
                                $guestProtected025 = $true
                            }
                        }
                    }
                }
            }

            # THE PAID RESTRICTION IS LOAD-BEARING, not defensive (round-5 review; the first
            # draft read the whole replaced stack and said so in a comment). Only the licences
            # this card TAKES AWAY can leave the mailbox unlicensed, and a free co-held
            # entitlement is never taken away: the naming sentence below and the Tier-1 stamp
            # are both drawn from the paid stack, because a licence that costs nothing is not
            # what a cost assessment proposes to remove. So a free SKU's answer cannot change
            # whether a replacement is needed -- and Windows Store for Business, which has
            # neither a capability profile nor a bundle row, would otherwise read UNDETERMINED
            # and keep a leg the seat provably does not need.
            #
            # THREE-STATE, via Helpers' Get-SkuMailboxGrant, and the fail direction is the whole
            # point: the leg LOWERS the booked figure, so it is dropped ONLY when every paid
            # replaced licence is a DETERMINED 'No' -- a capability profile reading None or
            # CalendarOnly, an enumerated bundle row with no Exchange MAILBOX plan (an archive
            # plan alone is not one; the archive question in the census below covers it), or a
            # standalone Windows licence. Any 'Yes' or any 'Unknown' KEEPS it, because unknown
            # is never what raises a saving (the repo rule).
            #
            # THE UNDETERMINED CLASS IS THE REAL RESIDUAL, named rather than left for the next
            # reader to find. 568 of the 670 spellings the catalogue names or prices read 'Unknown'
            # from Get-SkuMailboxGrant -- no ExchangeTier, no bundle row of their own, no EXCHANGE
            # partnumber prefix, not a standalone Windows spelling (567 of the 669 it names; the one
            # spelling in the wider basis is priced but unnamed) -- and real mailbox-bearing products
            # sit among them:
            # Office 365 E2 (STANDARDWOFFPACK) and E4 (ENTERPRISEWITHSCAL), LITEPACK,
            # LITEPACK_P2 and MIDSIZEPACK, the Microsoft 365 E3 Unattended License (SPE_E3_RPA1,
            # whose row is pinned ABSENT by owner decision FU-24), both standalone Teams SKUs
            # (each bundles an Exchange Online Kiosk mailbox, 091:2-3) and every GOV/GCC/DoD/
            # EDU/HUB suite spelling. All of them KEEP the leg, which is the conservative answer
            # and the pre-round-4 figure. Only the determined negatives lose it. Closing that
            # gap is a catalogue data question of exactly the class PR #181 closed for ten
            # spellings, not a gap in this logic.
            #
            # An EMPTY paid replaced set -- every paid licence on the seat already claimed by
            # another card -- also reads "no leg", for a different reason: this card is taking
            # nothing away, so nothing needs replacing. What that leaves the card saying is
            # decided by the routing below, not here.
            $replacedPaidSkus125 = @($replacedSkus125 | Where-Object { $_ -in $guestPaidStack125 })
            # DROPPED ONLY ON POSITIVE EVIDENCE (round-5 measurement, and this is the term the
            # first draft got wrong). The rule is not "no replaced licence grants a mailbox" but
            # "every licence being removed is a DETERMINED 'No'" -- which requires there to BE
            # one. An EMPTY paid replaced set, every paid licence on the seat already claimed by
            # another card, is not evidence of anything: it means this card removes nothing, so
            # it has nothing to say about the mailbox either, and reading it as "no replacement
            # needed" opened the whole-account arm below on 576 sweep seats where master books
            # nothing at all. Absence of a removal is not determined evidence about a mailbox.
            $replacedAllDeterminedNo125 = $replacedPaidSkus125.Count -gt 0 -and
                @($replacedPaidSkus125 | Where-Object {
                    (Get-SkuMailboxGrant -Sku $_ -SkuData $guestSkuData125) -ne 'No' }).Count -eq 0
            $replacedMayGrantMailbox125 = -not $replacedAllDeterminedNo125

            $guestWholeSuppliesP1125  = $guestP1SupplierSkus125.Count -gt 0
            $guestWholeSuppliesMdo125 = $guestMdoSupplierSkus125.Count -gt 0
            $residualSuppliesP1125  = @($guestP1SupplierSkus125  | Where-Object { $_ -in $replacedPaidSkus125 }).Count -gt 0
            $residualSuppliesMdo125 = @($guestMdoSupplierSkus125 | Where-Object { $_ -in $replacedPaidSkus125 }).Count -gt 0
            $residualSuppliesArchive125 = @($guestArchiveSupplierSkus125 | Where-Object { $_ -in $replacedPaidSkus125 }).Count -gt 0

            # THE SAME QUESTION ASKED OF THE WHOLE ACCOUNT -- and the fact that decides which
            # ARM this card takes (round-6 review, the CRITICAL and its residue).
            #
            # There are two honest views of a seat once an earlier card has claimed part of the
            # stack. The RESIDUAL view asks what the licences THIS card hands back were supplying,
            # and it is the right basis for the PRICES inside a netted figure -- that is BF-101's
            # netting, and everything above computes it. The WHOLE view asks what the account as a
            # whole depends on, and it is the right basis for the ARM: whether this seat is a swap
            # at all, or a licence that can simply go.
            #
            # Round 4 chose the arm from the residual view, and that was the defect. A seat with no
            # residual-view dependency was routed to the netted arm at the RESIDUAL's value: a guest
            # on Microsoft 365 E3 + Windows 10/11 Enterprise E3 (EUR 559.20) in Conditional Access
            # scope, with no mailbox, whose suite 090 had already claimed, booked EUR 122.04 where
            # the account's own whole-account removal is worth EUR 559.20. Booking the whole account
            # there does NOT double-count: OutputWriter's Tier-1 rule REPLACES the row's Tier<=2 sum
            # with the largest Tier-1 figure rather than adding to it, so the prior claim is already
            # absorbed by that replace.
            #
            # So the ARM is selected here, from the whole view. The residual view is still priced,
            # because it is the other of the two ROUTES the card chooses between below -- and a route's
            # own legs are what decide its value, so a residual that supplies nothing forces no purchase
            # and can beat removing the account outright. Where the whole route wins, the residual legs
            # decide nothing at all.
            #
            # The mailbox axis is the three-state catalogue answer again, asked of the whole PAID
            # stack this time, and its fail direction is unchanged: any Yes or any Unknown means a
            # licence on this seat may be what carries the mailbox, so the account has a real
            # Exchange dependency, and only an all-determined-No stack says the mailbox is licensed
            # by something else entirely. The .Count guard is the one the replaced set already
            # carries -- an empty set is not evidence. It is unreachable here (the free-SKU exit
            # above means at least one paid licence is held) and kept so the rule reads the same in
            # both places.
            $wholePaidAllDeterminedNo125 = $guestPaidStack125.Count -gt 0 -and
                @($guestPaidStack125 | Where-Object {
                    (Get-SkuMailboxGrant -Sku $_ -SkuData $guestSkuData125) -ne 'No' }).Count -eq 0
            $wholeStackMayGrantMailbox125 = -not $wholePaidAllDeterminedNo125
            # The CA and MDO axes are the SAME positive supply tests the legs use, read over the
            # WHOLE paid stack: a capability nothing on the seat supplies is not a replacement
            # question at all -- it is the licensing-compliance lane's -- so it raises no leg here
            # and cannot make the seat a swap.
            $wholeViewExchangeLeg125 = $hasMailbox -and $wholeStackMayGrantMailbox125 -and -not $guestB2bDropsLeg125
            # The B2B sentence exists wherever the invitation is a fact about a mailbox this
            # seat may license -- on the DROPPED path it is the reason no plan is priced, and on
            # the KEPT path it is the reason one still is, so the reader never meets a card that
            # calls the account active and the mailbox unused in the same breath. Spliced into
            # every arm the dependency block renders (the swap and increment cards through
            # $guestExoReasonSentence125 below, the covered-outright and Savings-0 arms
            # directly), never onto a seat whose stack is a determined 'No'. Each variant is one
            # self-contained sentence: the splitter renders it as its own bullet.
            # The kept-leg branches name THE FACT THAT DEFEATED IDLENESS, in that order, so the
            # sentence is true of the seat rather than of whichever axis happened to be read
            # last. They are EXHAUSTIVE by construction: not-idle means unverified Exchange
            # Online facts, a hold, an archive, a forward, a non-zero counter, an unusable size
            # or an unmeasured activity reading, and the first six are tested here, so the last
            # two arms are reached only when the counters read zero on activity data this run
            # could not fully measure.
            #
            # THE UNVERIFIED ARM COMES FIRST (round 4), because the hold, the archive and the
            # forward are exactly the facts that could not be read on such a run: naming a hold
            # there would assert what the same card's leg sentence says could not be verified.
            # The leg on that seat prices Plan 2 and gives its own reason, so the two agree.
            #
            # THE ACTIVITY ARM KEYS ON THE COUNTERS, not on the token (round 2, B3): a run
            # where getEmailActivityUserDetail succeeded while another core report failed
            # withholds the tenant token, and saying "not collected" over counters that were
            # collected and are non-zero is a false sentence.
            #
            # AND THE LAST TWO ARMS SPLIT ON THE PER-USER ROW, not on the token either (round
            # 3, B1 -- the one false sentence in the exhaustive 64-state matrix). With this
            # account's email row PRESENT and reading zero while the tenant token is withheld
            # by an unrelated report, "not collected on this run" is false of this mailbox: its
            # row WAS collected, and what is missing is the rest of the run's activity data.
            # The marker is the only signal that separates the two, and the money is identical
            # either way -- the plan is kept on both.
            $guestB2bMailboxSentence125 =
                if (-not ($hasMailbox -and $wholeStackMayGrantMailbox125 -and $guestB2bInvited125)) { "" }
                elseif ($guestB2bIdleMailbox125) {
                    "A guest invited from another organisation cannot sign in to an Exchange Online mailbox in this tenant, so the mailbox this license provisions cannot be used by the guest. "
                } elseif (-not $guestExoMeasured) {
                    "A guest invited from another organisation cannot sign in to an Exchange Online mailbox in this tenant, but this run could not verify the mailbox's hold or archive state, so a replacement plan is priced for it. "
                } elseif ($ctx.IsLitigationHold) {
                    $hold125 = Get-LoaHoldWording -Ctx $ctx
                    if ($hold125.Confirmed) {
                        "A guest invited from another organisation cannot sign in to an Exchange Online mailbox in this tenant, but the mailbox $($hold125.Predicate), so a replacement plan is priced for it. "
                    } else {
                        "A guest invited from another organisation cannot sign in to an Exchange Online mailbox in this tenant. A replacement plan is still priced, because the mailbox $($hold125.Predicate). "
                    }
                } elseif ($guestMailArchived125) {
                    "A guest invited from another organisation cannot sign in to an Exchange Online mailbox in this tenant, but the mailbox has an archive mailbox attached, so a replacement plan is priced for it. "
                } elseif ($guestMailForwards125) {
                    "A guest invited from another organisation cannot sign in to an Exchange Online mailbox in this tenant, but the mailbox still forwards mail to another address, so a replacement plan is priced for it. "
                } elseif (-not $guestMailCountersZero125) {
                    "A guest invited from another organisation cannot sign in to an Exchange Online mailbox in this tenant, but the mailbox still shows mail activity, so a replacement plan is priced for it. "
                } elseif ($guestMailSizeUnusable125) {
                    "A guest invited from another organisation cannot sign in to an Exchange Online mailbox in this tenant, but the size of this mailbox is not established, so a replacement plan is priced for it. "
                } elseif (@($ctx.MissingDataSources) -contains 'EmailActivity') {
                    "A guest invited from another organisation cannot sign in to an Exchange Online mailbox in this tenant, but mail activity for it was not collected on this run, so a replacement plan is priced for it. "
                } else {
                    "A guest invited from another organisation cannot sign in to an Exchange Online mailbox in this tenant, but this run's activity data is incomplete, so a replacement plan is priced for it. "
                }
            $wholeViewCaLeg125       = $hasCA -and -not $b2bGuestsCovered -and $guestWholeSuppliesP1125
            $wholeViewMdoLeg125      = $hasMDO -and $guestWholeSuppliesMdo125
            $wholeViewLegs125 = 0
            if ($wholeViewExchangeLeg125) { $wholeViewLegs125++ }
            if ($wholeViewCaLeg125)       { $wholeViewLegs125++ }
            if ($wholeViewMdoLeg125)      { $wholeViewLegs125++ }
            # THE WHOLE-VIEW LEGS, PRICED. The count above selects the arm; the PRICE is what the
            # whole-account ROUTE is worth once the replacement it forces is paid for, and the route is
            # only put forward where that is worth something. A Microsoft 365 F1 guest in Conditional
            # Access scope is the seat that shows why: the only replacement is an Entra ID P1 at
            # 76.92/yr against a 32.76/yr licence, so removing the licence costs more than keeping it.
            # Price-inverted -> the route is worth nothing (never a negative, and never quoted on a
            # card); an UNPRICED leg cannot be judged and fails the same way, the smaller figure rather
            # than the larger. The RESIDUAL route is untouched by either, which is why this is
            # arithmetic on one route's value rather than a gate on the arm -- gating the arm would
            # withdraw the residual route too, and on such a seat that is the only finding there is.
            [decimal]$guestWholeLegMonthly125 = 0
            $guestWholeLegParts125 = [System.Collections.Generic.List[string]]::new()
            $guestWholeLegNames125 = [System.Collections.Generic.List[string]]::new()
            $guestWholeLegsPriced125 = $true
            if ($wholeViewCaLeg125) {
                $_wlP1 = Get-SkuMonthlyPrice 'AAD_PREMIUM'
                $guestWholeLegMonthly125 += $_wlP1
                [void]$guestWholeLegParts125.Add("Entra ID P1 ($E$($_wlP1.ToString('N2', [cultureinfo]::InvariantCulture))/mo)")
                [void]$guestWholeLegNames125.Add('Entra ID P1')
                if ($_wlP1 -le 0) { $guestWholeLegsPriced125 = $false }
            }
            if ($wholeViewMdoLeg125) {
                $_wlMdo = Get-SkuMonthlyPrice 'ATP_ENTERPRISE'
                $guestWholeLegMonthly125 += $_wlMdo
                [void]$guestWholeLegParts125.Add("MDO P1 ($E$($_wlMdo.ToString('N2', [cultureinfo]::InvariantCulture))/mo)")
                [void]$guestWholeLegNames125.Add('MDO P1')
                if ($_wlMdo -le 0) { $guestWholeLegsPriced125 = $false }
            }
            # THE MAILBOX LEG PRICES THE PLAN THE MAILBOX NEEDS (2026-09-07, Q5 of the
            # Exchange-leg plan). Both sites -- this whole view and the residual view below --
            # go through Helpers' Get-MailboxReplacementPlan: the replaced TIER (Kiosk for a
            # Microsoft 365 F3 / Office 365 F3 / standalone Kiosk mailbox, Plan 1 or Plan 2 for
            # the rest) and the mailbox FACTS (a litigation hold, an auto-expanding archive,
            # 45 GB or more of content, an unmeasured size -> Plan 2; a bounded archive keeps
            # Plan 1 off Kiosk) decide the plan, and the card names the fact that chose it.
            # Until then every mailbox was replaced at Plan 1: a Kiosk-tier mailbox at twice
            # what hosts it, and a hold-bound or 60 GB mailbox at a plan that cannot host it
            # (the whole route overstated by 40.80 on every such seat -- which, beside 025's
            # claim on an oversized guest shared mailbox, was exactly the 40.80 this card
            # booked as its increment). Never a bare 'EXCHANGESTANDARD' here again: a source
            # pin bans the literal from this file's code lines.
            #
            # The tier is read over the handed-back licences Get-SkuMailboxGrant answers 'Yes'
            # for -- an 'Unknown' spelling keeps the leg (the rule above) but is FILTERED OUT
            # right here, so the helper never sees it and the plan follows the REMAINING set:
            # Kiosk where what is left is Kiosk-tier (measured -- a Kiosk-tier suite beside an
            # unplaceable spelling prices Exchange Online Kiosk at 1.73/mo, where passing that
            # spelling through would have blocked the Kiosk answer and priced Plan 1 at 3.50),
            # and the helper's Plan 1 status quo where the filter leaves nothing at all. 567 of
            # the catalogue's 669 partnumbers answer 'Unknown', 151 of them priced. Whether an
            # unplaceable GRANT should block the Kiosk answer the way an unplaceable TIER
            # already does is an open question, filed as its own PR. The hold-unverified
            # switch is the invariant the plan names: MailboxType is EXO-sourced, so a leg on an
            # unverified hold has no demonstrated production path -- the tests reach it by
            # fixture, not from a real run -- and whether it occurs is deliberately not relied
            # on, because the cell it lands in is Plan 2 rather than Plan 1 either way.
            $guestWholeExoLeg125 = $null
            if ($wholeViewExchangeLeg125) {
                $_wlGrant = @($guestPaidStack125 | Where-Object { (Get-SkuMailboxGrant -Sku $_ -SkuData $guestSkuData125) -eq 'Yes' })
                $guestWholeExoLeg125 = Get-MailboxReplacementPlan -Ctx $ctx -Skus $_wlGrant -SkuData $guestSkuData125 -HoldUnverified:(-not $guestExoMeasured) -Tenant $tenant -RetainedSkus $guestRetainedArchiveSkus125
                $_wlExo = [decimal]$guestWholeExoLeg125.MonthlyCost
                if ($guestWholeExoLeg125.CoveredByRetained) {
                    $wholeViewLegs125--
                } elseif (-not $guestWholeExoLeg125.PriceKnown) {
                    $guestWholeLegsPriced125 = $false
                    [void]$guestWholeLegNames125.Add($guestWholeExoLeg125.PurchaseName)
                } else {
                    $guestWholeLegMonthly125 += $_wlExo
                    [void]$guestWholeLegParts125.Add("$($guestWholeExoLeg125.PurchaseName) ($E$($_wlExo.ToString('N2', [cultureinfo]::InvariantCulture))/mo)")
                    [void]$guestWholeLegNames125.Add($guestWholeExoLeg125.PurchaseName)
                }
            }
            $guestWholeLegAnnual125 = [math]::Round($guestWholeLegMonthly125 * 12, 2)
            $guestWholeRouteInverted125 = ($wholeViewLegs125 -gt 0 -and
                                          ((-not $guestWholeLegsPriced125) -or $guestWholeLegAnnual125 -ge $ctx.AnnualCost))

            # THE ONE REPLACEMENT MODEL (round-8 review, the model decision) -- and the two
            # rounds of leg conditions it replaces.
            #
            # A leg is priced exactly where the licences being HANDED BACK supplied a capability
            # the account NEEDS. Nothing else: not "the account lacks it" (master's rule), not
            # "there is no prior claim" (round 6's), not a per-need shortcut over the whole stack
            # (round 7's). One question, asked of the residual, per axis.
            #
            # WHAT IT REPLACES, and why each predecessor was wrong:
            #
            #   * MASTER'S "BUY WHAT IS MISSING" (`-not $_hasEntraP1Plus`). A capability the stack
            #     never supplied is not this removal's doing, so deducting its purchase from the
            #     saving prices a remedy for a gap the removal does not open -- the 028 issue #44
            #     class. It is also charged twice: 110-ComplianceGaps books the same Entra ID P1
            #     on the same row as a ComplianceCost, since its CA gap at 110:129 does not
            #     exclude guests. Measured: an Office 365 E1 guest with a mailbox in Conditional
            #     Access scope booked NOTHING (104.40 - 42.00 - 76.92 goes negative), and 108
            #     sweep seats sat BELOW 215-WindowsLicenseWaste's own reclaim while suppressing it
            #     (a standalone Exchange plan beside Windows: 125.16 - 42.00 - 76.92 = 6.24
            #     against an 83.16 Windows card). The rule is DELETED, not narrowed.
            #
            #     For MDO the lane is stated rather than priced: 110:152 ends `-and -not
            #     $ctx.IsGuest`, because a B2B guest has no home-tenant mailbox for Defender to
            #     protect, so this card names the requirement and leaves it to be accounted for
            #     separately. Both sentences are built once, below.
            #
            #   * THE INVERSE, which master's rule produced on the other side of the same test: a
            #     capability the stack DOES supply had its leg SUPPRESSED even though the stack is
            #     the thing being handed back. Measured: a Microsoft 365 E3 guest with no mailbox
            #     in Conditional Access scope booked the whole 476.04 at Tier 1 while its own card
            #     said a replacement would still have to carry Entra ID P1 -- 396 such cards on
            #     the sweep, 88 of them where the replacement the card names costs MORE than the
            #     licence being removed (Microsoft 365 F1 at 32.76 against Entra ID P1 at 76.92).
            #
            #   * ROUND 6's "no prior claim at all", which is not the question attribution asks.
            #     On a claimed seat the residual sometimes IS the supplier: a guest on Office 365
            #     E3 plus Enterprise Mobility + Security E3 in Conditional Access scope, suite
            #     claimed by 090, hands back EMS -- the only Entra ID P1 source on that seat,
            #     since Office 365 E3 bundles none -- and the card booked the whole 131.04
            #     residual while denying the residual supplied anything.
            #
            #   * ROUND 7's per-need shortcut, which existed only to switch off a "buy" leg on a
            #     stack that supplied nothing. Under this model such a stack raises no leg in the
            #     first place and reaches the same arm through $wholeViewLegs125 -eq 0, so the
            #     shortcut and its classification machinery are gone -- verified byte-identical on
            #     every seat it used to fire on before deletion.
            #
            # A leg is still never priced against a residual that supplies nothing: on the
            # Windows-residual seats (Office 365 E3 + Windows, 090 claiming the suite) the residual
            # carries neither capability, both legs stay off, and the 6.24 those legs once produced
            # against an 83.16 OS subscription cannot come back.
            $guestCaNeedsReplacement125  = $residualSuppliesP1125
            $guestMdoNeedsReplacement125 = $residualSuppliesMdo125

            # THE LANE SPLIT, STATED ON THE CARD (round-8 review). A need the licences being
            # handed back never supplied raises no leg above, so without these sentences the
            # reader sees a replacement stack that silently omits it -- or, on the covered-outright
            # arm, a removal with an unpriced obligation left hanging. Built ONCE here and spliced
            # into both arms so the two cards cannot drift apart.
            #
            # The CA sentence points at 110-ComplianceGaps because 110 really does price that P1
            # on this row (its CA gap does not exclude guests); where the only Entra ID P1 on the
            # account comes with a Teams Rooms licence and the audit cannot tell a room device from
            # this account, 110 names the P1 at Review and quotes its figure in prose instead of
            # pricing it; that case is $guestRoomsOnlyP1125 (set where the classification review fires, above), and the sentence then says the P1 is named, not priced.
            # The MDO sentence deliberately does
            # NOT: 110:152 ends `-and -not $ctx.IsGuest`, so for a guest the requirement is stated
            # here or nowhere.
            $guestLaneSplitParts125 = [System.Collections.Generic.List[string]]::new()
            if ($hasCA -and -not $b2bGuestsCovered -and -not $guestWholeSuppliesP1125) {
                [void]$guestLaneSplitParts125.Add($(if ($guestGeneralGap125) { 'Entra ID P1 may be needed if the policy applies.' } elseif ($guestRoomsOnlyP1125) { "The Entra ID P1 that Conditional Access scope requires is named, not priced, by the licensing-compliance assessment of this account until it is confirmed whether this account serves a Teams Rooms device." } else { "The Entra ID P1 that Conditional Access scope requires is costed by the licensing-compliance assessment of this account." }))
            }
            if ($hasMDO -and -not $guestWholeSuppliesMdo125) {
                [void]$guestLaneSplitParts125.Add("Defender for Office 365 scope requires MDO P1, which the compliance assessment does not price for guest accounts -- account for it separately.")
            }
            $guestLaneSplitSentence125 = if ($guestLaneSplitParts125.Count -gt 0) { ($guestLaneSplitParts125 -join ' ') + ' ' } else { "" }

            $residualCaReplacement125 = $false
            if ($hasCA -and -not $b2bGuestsCovered -and $guestCaNeedsReplacement125) {
                $residualCaReplacement125 = $true
                $p1Price = Get-SkuMonthlyPrice "AAD_PREMIUM"
                $altMonthly += $p1Price
                [void]$altParts.Add("Entra ID P1 ($E$($p1Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo)")
                if ($p1Price -le 0) { [void]$unpricedLegs.Add('Entra ID P1') }
            }
            if ($hasMDO -and $guestMdoNeedsReplacement125) {
                $mdoPrice = Get-SkuMonthlyPrice "ATP_ENTERPRISE"
                $altMonthly += $mdoPrice
                [void]$altParts.Add("MDO P1 ($E$($mdoPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo)")
                if ($mdoPrice -le 0) { [void]$unpricedLegs.Add('MDO P1') }
            }
            # THE GATE, and it carries BOTH views of the same question. $hasMailbox says a mailbox
            # exists; $wholeStackMayGrantMailbox125 says some licence on the seat may be what
            # carries it, and if none does then no removal here can leave it unlicensed, so no
            # replacement is owed at all; $replacedMayGrantMailbox125 says the licences THIS card
            # hands back are among those that may. The whole-view term is what keeps the arm and the
            # alternative stack telling the same story: without it, a seat whose entire paid stack is
            # a determined 'No' could still price a replacement mailbox plan while the arm selection
            # above had already concluded the account has no Exchange dependency to replace.
            # The residual view's own tier: read over the licences THIS card hands back, so a
            # claimed Plan 2 suite beside a residual Kiosk plan prices the Kiosk here while the
            # whole view above priced the suite's tier. Dropped, like the whole view's, for a
            # B2B-invited guest.
            #
            # THE ARCHIVE TERM (2026-10-03, owner decision). The residual leg is ALSO owed where a
            # licence this card hands back carries the archive (the census above) and the mailbox
            # needs one: on litigation hold, an archive provisioned or auto-expanding, a cloud
            # archive for an on-premises mailbox, an archive size this run measured, or Exchange
            # data this run could not verify (unknown never raises a saving). Measured on the seat
            # sweep: an invited guest on Microsoft 365 F3 + F5 Compliance + the archiving add-on,
            # mailbox on hold, booked 131.64 -- 070 put the add-on forward as included in F5
            # Compliance (31.20) and this card handed F5 Compliance back with nothing in its place
            # (88.80). With the term the whole route wins again, at master's 78.96 (60 seats, 52.68
            # less each). The whole-view term still gates it, BY DECISION: on Microsoft 365 F1
            # (calendar-only, owner ruling 2026-08-17) no licence on the seat carries a mailbox, so
            # the archive has none to attach to and the mailbox stays a separate purchase. Known
            # conservatism: the leg is the plan table's whole plan (Plan 1 + archiving on a hold),
            # not the archive alone, so the figure is the lower one -- the under-commit direction.
            $guestNeedsArchive125 = (-not $guestExoMeasured) -or [bool]$ctx.IsLitigationHold -or $guestMailArchived125 -or
                                    [bool]$ctx.HasCrossPremisesArchive -or [bool]$guestArchiveSizeReading125.Measured
            $replacedOwesExchange125 = $replacedMayGrantMailbox125 -or ($residualSuppliesArchive125 -and $guestNeedsArchive125)
            $guestResidualExoLeg125 = $null
            if ($hasMailbox -and $wholeStackMayGrantMailbox125 -and $replacedOwesExchange125 -and -not $guestB2bDropsLeg125) {
                $_rlGrant = @($replacedPaidSkus125 | Where-Object { (Get-SkuMailboxGrant -Sku $_ -SkuData $guestSkuData125) -eq 'Yes' })
                $guestResidualExoLeg125 = Get-MailboxReplacementPlan -Ctx $ctx -Skus $_rlGrant -SkuData $guestSkuData125 -HoldUnverified:(-not $guestExoMeasured) -Tenant $tenant -RetainedSkus $guestRetainedArchiveSkus125
                if (-not $guestResidualExoLeg125.CoveredByRetained) {
                    $exoPrice = [decimal]$guestResidualExoLeg125.MonthlyCost
                    if ($guestResidualExoLeg125.PriceKnown) {
                        $altMonthly += $exoPrice
                        [void]$altParts.Add("$($guestResidualExoLeg125.PurchaseName) ($E$($exoPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo)")
                    } else {
                        [void]$unpricedLegs.Add($guestResidualExoLeg125.PurchaseName)
                    }
                }
            }

            $altAnnual = [math]::Round($altMonthly * 12, 2)
            $currentMonthly = [math]::Round($ctx.AnnualCost / 12, 2)
            $savings = [math]::Round($ctx.AnnualCost - $altAnnual, 2)

            # THE TWO ROUTES, AND THE INCREMENT THIS CARD BOOKS OVER WHAT THE ROW ALREADY CARRIES
            # (this PR -- the model the round-9 review filed as a follow-up).
            #
            # THE WHOLE-ACCOUNT ROUTE: remove every licence on the seat and buy the replacement the
            # account still needs (the whole-view legs, priced above). $guestHonest125 is its value, and
            # until this PR there was no way to book it on a partly-claimed seat -- a Tier-1 card must
            # equal AnnualCost (OutputWriter's D5 rule), so the seat either over-stated the route by the
            # replacement leg (the supersede) or fell back to the residual view, which prices only the
            # licences THIS card hands back and so under-states it by the claimed licence.
            #
            # THE RESIDUAL ROUTE: keep what the earlier assessments put forward and hand back only the
            # licences they did not claim, priced against the RESIDUAL legs -- the figure this file booked
            # before this PR, expressed as a whole-seat total. It is sometimes worth MORE than the
            # whole-account route, because it forces no replacement purchase: a Microsoft 365 F1 + Windows
            # guest with a mailbox in Conditional Access scope whose suite an earlier swap has claimed
            # keeps its Entra ID P1 through that swap and hands the Windows licence back outright, which
            # beats removing both and buying an Entra ID P1 that costs more than the F1 did. So the card
            # books the increment over the BETTER of the two, never over whichever one happens to be named.
            #
            # AN UNAVAILABLE WHOLE ROUTE IS WORTH NOTHING, NOT WORTH A NEGATIVE (round 9's arm, kept as
            # arithmetic rather than as a gate): a replacement that costs as much as the licences or that
            # the price list cannot price leaves the residual route as the only route, so the whole route's
            # VALUE is zeroed here and its sentence is withheld below -- there is no honest figure to
            # quote. Gating the ARM on it instead would have withdrawn the residual route too, which on
            # such a seat is the only finding there is. A seat with nothing left on either route reaches
            # the Savings-0 arm, which names the inversion or the missing price exactly as before.
            #
            # $nettedSavings is therefore never negative, and $guestPriorBooked125 + $nettedSavings is the
            # winning route's own total: no euro is served twice.
            #
            # AND THE OUTER Max IS DEFENSIVE ONLY, which is worth stating rather than leaving as an
            # unfalsifiable guard: $guestResidualRoute125 has $guestPriorBooked125 as an ADDEND and a
            # non-negative second term, so it is never below the prior, and $guestBestRoute125 is never
            # below it -- the difference cannot go negative. Mutation-probed: removing the Max leaves
            # the whole guest suite green. It is kept because the two routes are the kind of expression
            # a later edit re-derives, and a negative booked figure is the one outcome that must never
            # reach a card.
            $guestHonest125 = [math]::Round($ctx.AnnualCost - $guestWholeLegAnnual125, 2)
            $guestWholeRouteValue125 = if ($guestWholeRouteInverted125) { [decimal]0 } else { $guestHonest125 }
            $guestResidualRoute125 = [math]::Round($guestPriorBooked125 + [math]::Max([decimal]0, $guestResidual - $altAnnual), 2)
            # AND THE RESIDUAL ROUTE IS WORTH NOTHING WHEN ITS OWN REPLACEMENT CANNOT BE PRICED, for the
            # same reason the whole route is: an unpriced leg is MISSING from $altAnnual, so the route
            # would read as worth more than it is. The unpriced arm below books 0 and renders first, so
            # nothing depends on this today -- it is here so the arithmetic protects itself rather than
            # relying on an arm seventy lines away staying where it is.
            if ($unpricedLegs.Count -gt 0) { $guestResidualRoute125 = [decimal]0 }
            # Keep the measured calculation above intact. Compare the same two
            # routes with one possible P1 each, before selecting either route.
            # A prior claim removes a product from the residual stack. Only
            # a matching, paid 025 proves the replacement itself survives.
            if ($guestReserve125 -and $guestDlpGate125.Blocked) {
                # A switch of winner cannot release an existing DLP hold.
                $oldExo125 = if ($guestResidualRoute125 -gt $guestWholeRouteValue125) { $guestResidualExoLeg125 } else { $guestWholeExoLeg125 }
                $guestReserve125 = $null -ne $oldExo125 -and -not $oldExo125.CoveredByRetained -and $oldExo125.Sku -eq 'EXCHANGEENTERPRISE'
            }
            if ($guestReserve125) {
                $guestResidualReserve125 = -not $guestProtected025 -and
                    @($guestSupplierKeys125 | Where-Object { $_ -notin $guestClaimedSkus }).Count -gt 0
                $guestP1Price125 = Get-SkuMonthlyPrice 'AAD_PREMIUM'
                $wholeWithP1125 = [math]::Round(($guestWholeLegMonthly125 + $guestP1Price125) * 12, 2)
                $leftWithP1125 = if ($guestResidualReserve125) {
                    [math]::Round(($altMonthly + $guestP1Price125) * 12, 2)
                } else { $altAnnual }
                $newWhole125 = if ($guestWholeLegsPriced125 -and $guestP1Price125 -gt 0) {
                    [math]::Max(0d, [math]::Round($ctx.AnnualCost - $wholeWithP1125, 2))
                } else { 0d }
                $newLeft125 = if ($unpricedLegs.Count -or ($guestResidualReserve125 -and $guestP1Price125 -le 0)) {
                    0d
                } else { [math]::Round($guestPriorBooked125 + [math]::Max(0d, $guestResidual - $leftWithP1125), 2) }

                # Direct inclusion alone cannot erase a viable booking. On
                # a full removal it is the original Tier 1 claim that survives.
                # Never turn the P1 already netted by 025 back into savings.
                $guestKeepRoute125 = $guestCaCause125.Cause -eq 'Inclusion' -and
                    -not $guestProtected025 -and $guestP1Price125 -gt 0 -and
                    $unpricedLegs.Count -eq 0 -and
                    [math]::Max($guestWholeRouteValue125, $guestResidualRoute125) -gt $guestPriorBooked125 -and
                    [math]::Max($newWhole125, $newLeft125) -le $guestPriorBooked125
                if (-not $guestKeepRoute125) {
                    $wholeViewLegs125++
                    $guestWholeLegMonthly125 += $guestP1Price125
                    $guestWholeLegAnnual125 = $wholeWithP1125
                    $guestWholeLegsPriced125 = $guestWholeLegsPriced125 -and $guestP1Price125 -gt 0
                    $guestWholeRouteInverted125 = -not $guestWholeLegsPriced125 -or $guestWholeLegAnnual125 -ge $ctx.AnnualCost
                    $guestHonest125 = [math]::Round($ctx.AnnualCost - $guestWholeLegAnnual125, 2)
                    $guestWholeRouteValue125 = $newWhole125
                    $guestResidualRoute125 = $newLeft125
                    $guestP1Part125 = "possible Entra ID P1 ($E$($guestP1Price125.ToString('N2', [cultureinfo]::InvariantCulture))/mo)"
                    [void]$guestWholeLegNames125.Add('Entra ID P1')
                    [void]$guestWholeLegParts125.Add($guestP1Part125)
                    if ($guestResidualReserve125) {
                        $residualCaReplacement125 = $true
                        $altMonthly += $guestP1Price125
                        $altAnnual = $leftWithP1125
                        $savings = [math]::Round($ctx.AnnualCost - $altAnnual, 2)
                        [void]$altParts.Add($guestP1Part125)
                        if ($guestP1Price125 -le 0) { [void]$unpricedLegs.Add('Entra ID P1') }
                    }
                }
            }
            $guestResidualRouteWins125 = ($guestResidualRoute125 -gt $guestWholeRouteValue125)
            # THE MAILBOX FACT SENTENCE, decided once the winning route is known: the Reason of
            # the leg the card SHOWS (the whole view's when the whole route wins, the residual's
            # otherwise), PLUS the invitation sentence where there is one. The two are
            # independent facts and both render: the invitation says whether a plan is priced
            # at all, the leg reason says why THAT plan. On the dropped-leg path no leg exists,
            # so the second half is empty by construction. Spliced right after the route
            # sentence on the two dependency cards; a Plan 1 leg on a fully understood seat
            # carries no reason (the plan the card always named), and the Savings-0 arms name
            # the plan in their own sentence.
            $_exoLegShown125 = if ($guestResidualRouteWins125) { $guestResidualExoLeg125 } else { $guestWholeExoLeg125 }
            # A route that BUYS Exchange Online Plan 2 for the mailbox keeps the DLP right (see $guestDlpGate125 above). A retained licence that
            # covers the mailbox buys nothing, so it does not count.
            if ($null -ne $_exoLegShown125 -and -not $_exoLegShown125.CoveredByRetained -and $_exoLegShown125.Sku -eq 'EXCHANGEENTERPRISE') {
                $guestDlpGate125 = @{ Blocked = $false; Note = '' }
            }
            $guestExoReasonSentence125 = $guestB2bMailboxSentence125 +
                $(if ($null -ne $_exoLegShown125 -and $_exoLegShown125.Reason) { "$($_exoLegShown125.Reason) " } else { "" })
            $guestBestRoute125 = [math]::Max($guestWholeRouteValue125, $guestResidualRoute125)
            $nettedSavings = [math]::Round([math]::Max([decimal]0, $guestBestRoute125 - $guestPriorBooked125), 2)
            # Disclosure fires on the netting having actually bitten, not on the mere presence of a
            # claim -- and on BOTH terms, because the two can disagree. $priorClaimedCost is the claimed
            # licences' own price (0 when the catalogue prices none of them) while $guestPriorBooked125
            # is what the row already shows, and the increment nets the latter: a prior stamping a
            # paid-but-unpriced spelling moves the figure with no price to show for it. The matrix
            # guard's clause (a) requires this literal on every allow-listed pair, so the sentence
            # follows whichever term actually bit.
            # THE LITERAL "The figure above excludes" IS LOAD-BEARING: the same-seat matrix guard requires
            # it on a Tier-2 guest card in every allow-listed pair, and it is what tells the reader the
            # figure beside it is an increment rather than a whole route's total. The tail follows the
            # route that won, so it never quotes a figure that route does not own.
            $guestNettedNote = if ($guestPriorBooked125 -gt 0 -or $priorClaimedCost -gt 0) {
                $guestClaimedNames = ($guestClaimedSkus | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join '; '
                $guestClaimedPlural = if ($guestClaimedSkus.Count -eq 1) { "a separate assessment of that license" } else { "separate assessments of those licenses" }
                $guestNettedTail125 = if ($guestResidualRouteWins125) {
                    "the two figures together come to $E$($guestBestRoute125.ToString('N2', [cultureinfo]::InvariantCulture))/yr on this account"
                } else {
                    "removing every license on this account outright would free $E$($guestHonest125.ToString('N2', [cultureinfo]::InvariantCulture))/yr in total"
                }
                " The figure above excludes the $E$($guestPriorBooked125.ToString('N2', [cultureinfo]::InvariantCulture))/yr already put forward for $guestClaimedNames by $guestClaimedPlural; $guestNettedTail125."
            } else { "" }

            # ARM SELECTION, FROM THE WHOLE VIEW -- the round-6 contract, stated once, here.
            #
            # COVERED OUTRIGHT (Tier 1, the account's whole cost) when the whole view finds no dependency
            # that a licence on this seat is answering: nothing is being bought in exchange, so the card
            # is a removal rather than a swap and $savings is the account's own AnnualCost. A Tier-1 prior
            # keeps the arm off the seat, because the removal it recommends is the removal this arm would
            # recommend.
            #
            # THE INCREMENT (Tier 2) otherwise, whenever the better of the two routes above still leaves
            # something to book once what the row already carries is taken off it. Its PRICES still come
            # from the residual view wherever the residual route is the one that wins (BF-101).
            #
            # WHAT WENT WITH THE INCREMENT (this PR), since the arm gate is where two of the three things
            # it replaces used to live:
            #
            #   * THE FULLY-CLAIMED SUPERSEDE. A seat whose whole paid stack another assessment had
            #     already claimed took this arm at the account's own cost -- WITHOUT the replacement legs
            #     deducted, because a Tier-1 card must equal AnnualCost -- and so booked ABOVE the honest
            #     whole-account figure by the leg's price (20.76 for a Defender leg on an E3/E5 stack,
            #     76.92 for an Entra ID P1 leg on a Microsoft 365 F3 stack). The increment books that
            #     route exactly, at Tier 2, so the residue the PR #255 release note disclosed is gone.
            #
            #   * THE `$altParts.Count -eq 0` CONJUNCT, round 7's, which existed only to keep the
            #     supersede off a seat that had priced a replacement. With the supersede gone it cannot
            #     discriminate: every leg in $altParts is a leg the whole view raises too (each residual
            #     leg's predicate is its whole-view leg's predicate with a residual term ANDed on), so a
            #     seat with an empty replacement stack and no whole-view leg is exactly a seat with
            #     $wholeViewLegs125 -eq 0.
            #
            # `$savings -gt 0` is master's own -- a card that books nothing belongs on the Savings-0 arm
            # -- and is likewise implied here: with no leg priced $altAnnual is 0 and $savings is the
            # account's own cost, which the free-SKU exit above has already established is positive. It is
            # kept so that the arm's own claim, that it books the whole account, cannot be broken silently
            # by an edit elsewhere.
            $guestArmCoveredOutright125 = ($wholeViewLegs125 -eq 0) -and
                                          $savings -gt 0 -and -not $guestRemovalClaimed125
        }

        # Choose the renderer once. A direct inclusion that retains a
        # no-dependency removal keeps its original activity and claim checks.
        if ($guestDependencies125 -or ($guestReserve125 -and -not $guestKeepRoute125)) {
            # RC1: every branch below is a replace/right-size assessment, which is the repo's
            # Tier-2 definition -- at Tier 1, OutputWriter's D5 rule books full AnnualCost for
            # the Savings=0 branches (0 reads as unset there) and would supersede co-fired
            # Tier-2 deltas for the netted "Potential savings" branch, contradicting the prose
            # (ord 3 CRITICAL; RC5 020-SharedMailbox precedent). Only the covered-outright
            # sub-branch stays Tier 1: its alt stack is free, so savings == AnnualCost and the
            # removal semantics are genuinely Tier 1.
            if ($unpricedLegs.Count -gt 0) {
                $rec.Text = "External/guest user holding a paid license ($E$($ctx.AnnualCost.ToString('N2', [cultureinfo]::InvariantCulture))/yr).$contextStr" +
                    "B2B guests can access shared Teams and SharePoint resources via their home tenant license. " +
                    "A lower-cost alternative stack may provide the required policy coverage, but no pricing data is available for: $($unpricedLegs -join ', ') -- the delta could not be quantified. " +
                    "Review the replacement option once current pricing is confirmed." + $guestDepUnmeasuredNote
                $rec.Savings = 0
                $rec.Confidence = 'Review'
                $rec.Tier = 2
            } elseif ($nettedSavings -gt 0 -and -not $guestArmCoveredOutright125 -and
                      -not $guestRemovalClaimed125) {
                # THE SWAP AND THE INCREMENT -- one arm, two cards, the same arithmetic behind both.
                #
                # On an UNCLAIMED seat nothing else has booked anything on this stack, the two routes are
                # the same route, and $nettedSavings is the whole-account figure this card has always
                # quoted: the swap text below is byte-identical to what shipped before this PR, and that is
                # a test contract rather than a hope.
                #
                # On a CLAIMED seat the card books the INCREMENT over what the row already carries, and
                # says so in figures. Booking the larger route is not a double count: the increment is what
                # is left of that route once the prior's own figure is taken off it, so the row lands on the
                # route's total and neither card's euros are served twice.
                #
                # THE TIER-1 GATE (this PR). A Tier-1 prior is already removing these licences at full cost,
                # so there is no increment to book over it -- its figure IS the whole account, and where it
                # is smaller than the account's cost that is a partial figure rather than room for a second
                # finding. Without the gate the increment would book the account less the replacement on top
                # of it: measured on the R5-10 fixture, 561.92 on a 661.92 stack a dormancy card already
                # removes. The Savings-0 arm below says so instead, in the same words the no-dependency
                # branch has used since round 8.
                #
                # UNSTAMPED, like the swap it replaces: this arm books a PARTIAL figure, so a FlaggedSkus
                # stamp would let a later card defer SKU-precisely to a claim this card has not made.
                # 185/215/256 stand down on the tag instead, which is the right grain.
                #
                # ONEDRIVE DATA, GATED BY THE ROUTE THIS CARD BOOKS. None of the three replacement plans
                # licenses OneDrive -- an Exchange plan hosts the mailbox, the policy add-ons host nothing
                # -- so the question is only ever whether anything that STAYS on the seat hosts the files.
                #
                # On the WHOLE-ACCOUNT route nothing stays: every licence goes, so OneDrive content alone
                # decides. On the RESIDUAL route the claimed licences stay, in the swapped or downgraded
                # form their own card proposes, so a claimed suite that hosts OneDrive keeps the files and
                # the warning would be false -- a Microsoft 365 F1 beside a Windows licence is exactly that
                # seat, and it warned. ASSUMED, not derived, as it was before: a Tier-2 claim can also be a
                # REMOVAL (070's redundant standalone, 095's idle add-on), and a removed file-hosting
                # standalone would then count as staying -- a MISSING warning, never a false one.
                #
                # A standalone SharePoint/OneDrive spelling answers by name, everything else by its own
                # bundle row with the canonical row as the fallback (235's token idiom, the held row first
                # per the PR #153 rule); a SKU with no row answers nothing, so an empty set hosts nothing.
                # The mailbox half stays withheld on both routes: wherever a mailbox is owed, the Exchange
                # leg is the plan that keeps it.
                $guestHostsFiles125 = {
                    param([string[]]$skus)
                    foreach ($_hSku in @($skus)) {
                        $_hClean = ($_hSku -replace '[\u200B\uFEFF]', '').Trim()
                        if ($_hClean -match '(?i)^(SHAREPOINT|ONEDRIVE)') { return $true }
                        if ($null -eq $guestSiRows125) { continue }
                        $_hRow = $null
                        if ($guestSiRows125.ContainsKey($_hClean)) { $_hRow = @($guestSiRows125[$_hClean]) }
                        else {
                            $_hCanon = Resolve-SkuCanonicalBase -Sku $_hClean -SkuData $guestSkuData125
                            if ($_hCanon -and $_hCanon -ne $_hClean -and $guestSiRows125.ContainsKey($_hCanon)) { $_hRow = @($guestSiRows125[$_hCanon]) }
                        }
                        if ($null -eq $_hRow) { continue }
                        if (@($_hRow | Where-Object { $_ -match '(?i)^(SHAREPOINT|ONEDRIVE)' }).Count -gt 0) { return $true }
                    }
                    return $false
                }
                # The licences a prior claim keeps on the seat: the paid stack this card is NOT handing
                # back. On an unclaimed seat it is empty, so the gate is the content alone and the swap
                # card below is byte-identical to what it always was.
                $guestStayingSkus125 = @($guestPaidStack125 | Where-Object { $_ -notin $replacedPaidSkus125 })
                $guestSwapOdShow125 = ($guestHasOdData -and
                                       ((-not $guestResidualRouteWins125) -or -not (& $guestHostsFiles125 $guestStayingSkus125)))
                # The mailbox joins the warning only where the route this card SHOWS hands back a
                # licence that may license the mailbox and yet prices NO Exchange leg for it --
                # today only the idle invited guest. Stated as that fact rather than as its
                # cause, so a future path that drops a leg is covered too. Both route terms are
                # load-bearing: a seat whose whole paid stack is a determined "No" never had a
                # mailbox to lose here (the F1-beside-Windows seat), and neither does a residual
                # route whose claimed licences grant none -- in both cases something else keeps
                # the mailbox and naming it would be a FALSE warning. With a leg priced the plan
                # keeps the mailbox and the sentence below stays the OneDrive-only one.
                $guestSwapRouteGrants125 = if ($guestResidualRouteWins125) { $replacedMayGrantMailbox125 }
                                           else { $wholeStackMayGrantMailbox125 }
                $guestSwapMbShow125 = ($guestHasMbData -and $hasMailbox -and $guestSwapRouteGrants125 -and
                                       $null -eq $_exoLegShown125)
                $guestSwapOdNote125 = if ($guestSwapMbShow125) {
                    $guestSwapDataParts125 = @("mailbox: $([math]::Round($ctx.MailboxSizeMB / 1024, 1)) GB")
                    if ($guestSwapOdShow125) { $guestSwapDataParts125 += "OneDrive: $([math]::Round($ctx.ODStorageMB / 1024, 1)) GB" }
                    $guestSwapOdSuffix125 = if ($guestSwapOdShow125) { "; $(Get-UnlicensedOneDriveRetentionFact)." } else { "." }
                    " IMPORTANT: this account has data ($($guestSwapDataParts125 -join ', ')) that none of the replacement plans would host -- back up or migrate this content before replacing the license$guestSwapOdSuffix125"
                } elseif ($guestSwapOdShow125) {
                    " IMPORTANT: this account holds OneDrive data ($([math]::Round($ctx.ODStorageMB / 1024, 1)) GB) that none of the replacement plans would host -- back up or migrate this content before replacing the license; $(Get-UnlicensedOneDriveRetentionFact)."
                } else { "" }
                # Only the winning, paid route may describe an allowance. Do not
                # present the comparison stack as a second purchase or payment.
                $guestAllowance125 = $guestReserve125 -and -not $guestKeepRoute125 -and
                    (-not $guestResidualRouteWins125 -or $guestResidualReserve125) -and
                    -not $guestDlpGate125.Blocked -and -not $guestPhoneGate125.Blocked
                $guestLead125 = "External/guest user holding a paid license ($E$($currentMonthly.ToString('N2', [cultureinfo]::InvariantCulture))/mo, $E$($ctx.AnnualCost.ToString('N2', [cultureinfo]::InvariantCulture))/yr).$contextStr"
                if ($guestAllowance125) {
                    $guestLead125 = "This guest account costs $E$($ctx.AnnualCost.ToString('N2', [cultureinfo]::InvariantCulture))/yr." +
                        $contextStr.Replace('UserMailbox mailbox','mailbox').Replace('SharedMailbox mailbox','shared mailbox')
                    if (!$guestGap) { $guestGap = 'The audit could not confirm Conditional Access coverage.' }
                    $guestGap += Get-LoaP1AllowanceSentence -MonthlyPrice $guestP1Price125
                    # Keep every other priced leg of the winning route. P1 is already in the scope note.
                    $otherPlans = foreach ($part in $(if ($guestResidualRouteWins125) { $altParts } else { $guestWholeLegParts125 })) {
                        if ($part -ne $guestP1Part125) {
                            $pricedPlan = $part.Replace('MDO P1 (','Defender for Office 365 Plan 1 (')
                            "The estimate includes $pricedPlan. "
                        }
                    }
                    if ($guestNettedNote) {
                        $guestNettedNote = "The guest estimate excludes the $E$($guestPriorBooked125.ToString('N2', [cultureinfo]::InvariantCulture))/yr already identified for $guestClaimedNames. Together, the two estimates total $E$($guestBestRoute125.ToString('N2', [cultureinfo]::InvariantCulture))/yr."
                    }
                }
                if ($guestPriorBooked125 -le 0 -and $altParts.Count -gt 0) {
                    $altStack = $altParts -join ' + '
                    $guestSwap125 = if ($guestAllowance125) {
                        "Consider whether the guest can use a lower-cost license. " + ($otherPlans -join '')
                    } else {
                        "To maintain policy compliance at lower cost, review whether replacing with: $altStack = $E$($altMonthly.ToString('N2', [cultureinfo]::InvariantCulture))/mo ($E$($altAnnual.ToString('N2', [cultureinfo]::InvariantCulture))/yr) is appropriate. "
                    }
                    $rec.Text = $guestLead125 +
                        "B2B guests can access shared Teams and SharePoint resources via their home tenant license. " +
                        $guestSwap125 + $guestExoReasonSentence125 +
                        "$guestLaneSplitSentence125" + $unassessedSentence125 +
                        "$(& $guestMoneySentence125 $nettedSavings)$guestNettedNote " +
                        (& $guestPpNote125 'may require the current license') + $guestDepUnmeasuredNote + $guestSwapOdNote125
                } else {
                    # THE INCREMENT CARD. It names the route it books, what the row already carries and the
                    # remainder -- in figures rather than in a hint, so a reader can see the two cards do not
                    # overlap. This is also what replaced the no-replacement fork: a residual with no
                    # replacement to price is just a claimed seat whose legs come from the whole view, and
                    # telling the reader to "review whether that license can be removed outright" while
                    # booking a whole-account route would name one action and price another.
                    #
                    # WHICH ROUTE IS NAMED FOLLOWS WHICH ROUTE WON, and neither sentence quotes a figure the
                    # other route owns. Where the whole-account route is not available at all -- price-inverted,
                    # or a replacement the price list cannot price -- its value is never quoted, because there
                    # is no honest figure to quote; the clause says which of the two it is.
                    #
                    # On the original measured route keep the disclosure immediately after the amount.
                    # The precaution uses a badge below the body and names the guest estimate explicitly.
                    $guestIncLegs125 = $guestWholeLegParts125 -join ' + '
                    $guestIncResidualNames125 = ($replacedPaidSkus125 | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join '; '
                    if (-not $guestIncResidualNames125) { $guestIncResidualNames125 = 'the licenses left on this account' }
                    $guestIncClaimedNames125 = ($guestClaimedSkus | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join '; '
                    $guestIncClaimedPhrase125 = if (-not $guestIncClaimedNames125) { 'a separate assessment of this account' }
                                                elseif ($guestClaimedSkus.Count -eq 1) { "a separate assessment of $guestIncClaimedNames125" }
                                                else { "separate assessments of $guestIncClaimedNames125" }
                    # A held card ends the clause there: its comparison sentence states the amount after the overlap.
                    $guestIncRemainder125 = if ($guestDlpGate125.Blocked) { '' } else { ", so this assessment books the remaining $E$($nettedSavings.ToString('N2', [cultureinfo]::InvariantCulture))/yr" }
                    $guestIncRouteSentence125 = if ($guestAllowance125) {
                        $action = if ($guestResidualRouteWins125) { "release $guestIncResidualNames125" } else { 'replace all current licenses' }
                        "Consider whether the guest can $action. " + ($otherPlans -join '')
                    } elseif (-not $guestResidualRouteWins125) {
                        "Removing every license on this account outright and replacing it with $guestIncLegs125 would free $E$($guestHonest125.ToString('N2', [cultureinfo]::InvariantCulture))/yr in total. Of that, $E$($guestPriorBooked125.ToString('N2', [cultureinfo]::InvariantCulture))/yr is already put forward by $guestIncClaimedPhrase125$guestIncRemainder125."
                    } elseif ($guestWholeRouteInverted125) {
                        $guestIncWholeClause125 = if (-not $guestWholeLegsPriced125) {
                            " Removing every license on this account outright is not put forward: the replacement it would need could not be priced from the current price list."
                        } else {
                            " Removing every license on this account outright is not put forward: the only replacement this assessment can price -- $($guestWholeLegNames125 -join ' + ') at $E$($guestWholeLegMonthly125.ToString('N2', [cultureinfo]::InvariantCulture))/mo ($E$($guestWholeLegAnnual125.ToString('N2', [cultureinfo]::InvariantCulture))/yr) -- costs at least as much as the licenses themselves."
                        }
                        "Handing back $guestIncResidualNames125 while keeping what $guestIncClaimedPhrase125 already puts forward would free a further $E$($nettedSavings.ToString('N2', [cultureinfo]::InvariantCulture))/yr." + $guestIncWholeClause125
                    } else {
                        "Handing back $guestIncResidualNames125 while keeping what $guestIncClaimedPhrase125 already puts forward would free a further $E$($nettedSavings.ToString('N2', [cultureinfo]::InvariantCulture))/yr, taking this account to $E$($guestResidualRoute125.ToString('N2', [cultureinfo]::InvariantCulture))/yr in total. Removing every license on this account outright and buying $guestIncLegs125 would free $E$($guestHonest125.ToString('N2', [cultureinfo]::InvariantCulture))/yr, less than that."
                    }
                    $rec.Text = $guestLead125 +
                        "B2B guests can access shared Teams and SharePoint resources via their home tenant license. " +
                        "$guestIncRouteSentence125 " + $guestExoReasonSentence125 +
                        "$guestLaneSplitSentence125" + $unassessedSentence125 +
                        "$(& $guestMoneySentence125 $nettedSavings)$guestNettedNote " +
                        (& $guestPpNote125 'may require the current license') + $guestDepUnmeasuredNote + $guestSwapOdNote125
                }
                $rec.Savings = if ($guestDlpGate125.Blocked) { 0 } else { $nettedSavings }
                if (($guestGap -or ($guestReserve125 -and $rec.Savings -gt 0)) -and $tenant['IncludeAssessmentText']) {
                    $rec.Metadata.CaReplacement = if ($guestResidualRouteWins125) {
                        $residualCaReplacement125
                    } else { $guestWholeLegNames125 -contains 'Entra ID P1' }
                }
                $rec.Confidence = 'Review'
                $rec.Tier = 2
            } elseif ($guestArmCoveredOutright125) {
                # All detected dependencies are already covered at no extra per-guest cost, or
                # are not supplied by these licences at all -- either way there is nothing to
                # buy in exchange, so the paid license may be removable outright rather than
                # swapped.
                #
                # THE ROUND-4 GATE IS GONE (round-5 review, a measured CRITICAL). It read
                # `-and $priorClaimedCost -eq 0`, which made this arm unreachable the moment
                # ANY earlier scenario stamped a claim -- swaps included. On the real chain a
                # guest on Microsoft 365 E3 (476.04) with a Conditional Access policy in scope
                # and no mailbox had 090 book a 38.88 no-Teams swap, and the whole-account
                # removal this arm exists for vanished: 476.04 -> 0, and the row became 38.88.
                # Across the sweep 64 seats went to zero and 80 more were reduced, EUR
                # 11,460.84 in total, and the card then said the licences were "already covered
                # by separate assessments of their own" when the only other assessment was a
                # 38.88 swap.
                #
                # The premise behind that gate was wrong, not merely too broad. Tier 1 does not
                # ADD to the row: OutputWriter's Tier-1 rule takes the LARGEST Tier-1 figure
                # and REPLACES the row's Tier<=2 sum with it, so a whole-account removal booked
                # beside a prior partial claim cannot double-count -- 414.12 on a seat where 090
                # claimed 330.96 is the seat's own AnnualCost and its correct ceiling. Netting
                # belongs to the Tier-2 netted arm above (BF-101), which is where a claimed seat
                # with a real replacement stack still goes.
                #
                # WHAT REPLACES THE GATE is narrower and reads the right fact: a prior card
                # already REMOVING these licences at full cost. That is a Tier-1 booking by this
                # repo's own convention (the Tier-1 stamping note at OutputWriter's override),
                # and the removal it recommends is the same action this arm would recommend --
                # so the seat keeps its already-covered arm at 0 rather than reporting the same
                # euros as a second finding and a second Savings Breakdown slice. A Tier-2 prior
                # is a swap or a downgrade, which leaves a cheaper licence on the seat, so the
                # whole-account removal remains a separate and larger finding beside it.
                # WHAT THE ACCOUNT NEEDS AND NOTHING ON THE SEAT SUPPLIES. The mailbox term reads the
                # WHOLE view, not the replaced one: the sentence below says the dependencies are "not
                # supplied by the licenses HELD on it", and a mailbox whose supplier a prior card has
                # claimed is still supplied by a licence the account holds. (At this arm the two views
                # agree in every reachable case but one -- a seat whose entire paid stack is already
                # claimed, where the replaced set is empty and says nothing at all -- so this is the
                # term that makes the claim true rather than merely usually true.)
                $guestUnsuppliedParts125 = [System.Collections.Generic.List[string]]::new()
                if ($hasMailbox -and $wholePaidAllDeterminedNo125) { [void]$guestUnsuppliedParts125.Add("a mailbox") }
                if ($hasCA -and -not $b2bGuestsCovered -and -not $guestWholeSuppliesP1125 -and -not $guestGeneralGap125) { [void]$guestUnsuppliedParts125.Add("Conditional Access policy scope") }
                if ($hasMDO -and -not $guestWholeSuppliesMdo125) { [void]$guestUnsuppliedParts125.Add("Defender for Office 365 policy scope") }
                # THE COVERAGE CLAIM HAS TWO READINGS ON THIS ARM, and the original sentence made only
                # one of them: "covered without this license (B2B coverage or existing
                # entitlements)".
                #
                #  (1) NOT SUPPLIED AT ALL (round-5 review, R5-8's Windows-only seat). The
                #      account has a dependency and nothing PAID on the seat answers it -- a
                #      mailbox no held licence licenses, a Conditional Access policy with no
                #      Entra ID P1 anywhere on the seat. Saying it "appears to be covered" is
                #      simply false there, and under round 8's one model that licensing is not
                #      this removal's to price at all: it is the licensing-compliance lane's,
                #      which the two spliced sentences below name.
                #  (2) GENUINELY COVERED WITHOUT IT -- tenant B2B guest entitlement, or a
                #      co-held entitlement that survives. The original sentence, unchanged.
                #
                # AND THE THIRD READING THE ROUND-8 MODEL USED TO NEED HERE IS GONE WITH THE SUPERSEDE:
                # "the coverage comes from the current license itself, so a replacement would still have
                # to carry it" can only be true where a leg is priced, and a priced leg makes
                # $wholeViewLegs125 non-zero, which is exactly what this arm requires to be zero. The
                # supersede was the one situation that squared the two -- it reached this arm with a
                # priced-leg seat -- and the increment replaced it, so the sentence and the list it was
                # built from are deleted rather than left looking load-bearing.
                #
                # AND THE REFERRAL IS PER NEED, because 110-ComplianceGaps does not price the same
                # things for a guest -- its CA gap reaches guests (110:129) while its Defender gap
                # ends with -not $ctx.IsGuest (110:152).
                $guestCoveredParts125 = [System.Collections.Generic.List[string]]::new()
                if ($guestUnsuppliedParts125.Count -gt 0) {
                    [void]$guestCoveredParts125.Add("The dependencies detected on this account ($($guestUnsuppliedParts125 -join '; ')) are not supplied by the licenses held on it, so review whether the license can be removed.")
                    [void]$guestCoveredParts125.Add("Any licensing those dependencies require is a separate purchase rather than a replacement for this license.")
                    # The two lane sentences are the shared list built above, spliced rather
                    # than restated so this arm and the netted arm cannot drift (round 8).
                    # Order is the list's: Conditional Access, then Defender.
                    foreach ($_lsPart in $guestLaneSplitParts125) { [void]$guestCoveredParts125.Add($_lsPart) }
                }

                $guestCoveredSentence125 = if ($guestCoveredParts125.Count -gt 0) {
                    ($guestCoveredParts125 -join ' ') + ' '
                } elseif ($guestGeneralGap125) {
                    $guestLaneSplitSentence125 + "Consider whether the license is still needed for other services. "
                } elseif ($guestB2bMailboxSentence125 -and -not ($hasCA -or $hasMDO)) {
                    # A B2B-invited guest whose only dependency is the unusable mailbox: there are
                    # no policy dependencies for the generic sentence to call covered, so the B2B
                    # sentence above carries the reason and this carries the action.
                    "Review whether the license can be removed. "
                } else {
                    "The detected policy dependencies appear to be covered without this license (B2B coverage or existing entitlements) -- review whether the license can be removed. "
                }
                $rec.Text = "External/guest user holding a paid license ($E$($ctx.AnnualCost.ToString('N2', [cultureinfo]::InvariantCulture))/yr).$contextStr" +
                    "B2B guests can access shared Teams and SharePoint resources via their home tenant license. " +
                    $guestB2bMailboxSentence125 + $guestCoveredSentence125 + $unassessedSentence125 +
                    "$(& $guestMoneySentence125 $savings) " +
                    (& $guestPpNote125 'may require the current license') + $guestDepUnmeasuredNote + $guestDataAtRiskNote + $guestArchiveAtRiskNote125
                $rec.Savings = if ($guestDlpGate125.Blocked) { 0 } else { $savings }
                $rec.Confidence = 'Review'
                $rec.Tier = if ($guestDlpGate125.Blocked) { 2 } else { 1 }
                # Tier-1 stamping convention (tracker
                # 2026-09-01-tier1-supersede-vs-partial-claim, written down at OutputWriter's
                # Tier-1 override). $altParts is empty on this branch, so $altAnnual is 0 and
                # $savings IS the account's whole AnnualCost -- the claim is the whole PAID
                # stack. Stamped even though the branch deliberately does not NET prior claims:
                # the note above explains why (the D5 replace already absorbs them), and the
                # stamp names what the figure covers, not what is left after a netting. It
                # cannot restate a prior whole-stack removal's claim either, because the arm is
                # unreachable once one has fired.
                if ($rec.Savings -gt 0) { $rec.Metadata['FlaggedSkus'] = [string[]](Get-PaidSkuStack -Ctx $ctx -Tenant $tenant) }
            } else {
                # Alternative stack is not cheaper. NOT a corner case: on the round-8 sweep this is
                # 88 seats, all one shape -- a Microsoft 365 F1 (32.76/yr) whose only priceable
                # replacement is an Entra ID P1 at 76.92/yr -- and the card has to say why it
                # books nothing rather than hint that a cheaper option exists.
                #
                # BF-101: this branch is now reachable for a SECOND, materially different
                # reason -- the alternative stack IS cheaper than the licence, but the part of
                # the licence not already claimed elsewhere no longer covers it. Saying "a
                # lower-cost alternative may exist" there would be misleading in both
                # directions: it understates what was found (the swap is real) and hides why
                # nothing is booked (the euros belong to another card). $savings distinguishes
                # the two cases exactly -- it is the un-netted figure, so it stays positive
                # precisely when the netting, not the pricing, is what closed this branch.
                #
                # The discriminator reads $priorClaimedCost, NOT $altParts (review round on
                # PR #255). It used to require a non-empty replacement stack, which was a
                # correct proxy only while the Exchange leg was priced off the bare existence
                # of a mailbox: a guest whose ENTIRE stack is claimed now has nothing left to
                # replace, so $altParts is empty and the old form fell back to the
                # price-inversion prose -- hiding both what was found and why nothing is
                # booked, which is the exact defect BF-101 added this fork to remove. Reaching
                # this branch with $savings positive and a claim present can only mean the
                # netting closed it, so the claim is the honest discriminator and the stack is
                # merely what the sentence can NAME.
                $guestSwapOutclaimed = ($savings -gt 0 -and $priorClaimedCost -gt 0)
                # THE INVERSION COMES FIRST (review round 9): when the WHOLE-account route is not
                # worth taking -- the replacement it forces costs as much as the licence or more --
                # that is the reason nothing is booked, claimed seat or not, and the sentence names
                # the whole-view legs (on an unclaimed seat they are the residual legs, verbatim).
                $guestNamesInversion125 = ($guestWholeRouteInverted125 -and $guestWholeLegsPriced125 -and $guestWholeLegParts125.Count -gt 0)
                # An UNPRICEABLE replacement is why the whole-account route was not put forward, and the
                # outclaimed sentence alone does not give that reason; the unclaimed twin of the same seat
                # says it, so this card says it too. Its own sentence, after the terminal period.
                $guestUnpricedClause125 = if ($wholeViewLegs125 -gt 0 -and -not $guestWholeLegsPriced125) {
                    " The replacement this account would need could not be priced from the current price list, so no figure is quoted."
                } else { "" }
                # THE INCREMENT THAT COMES TO NOTHING (this PR), and it is a different fact from the two
                # around it: the whole-account route IS available and worth taking, but what earlier
                # assessments already put forward on this stack is worth as much or more, so this card adds
                # nothing to the row. Naming both figures is the honest form -- "a lower-cost alternative may
                # exist" hides both of them and the outclaimed sentence hides their size. A Tier-1 prior is
                # excluded: it is a removal of these same licences at full cost, and the outclaimed sentence
                # below is the one that says so.
                $guestIncZeroNames125 = ($guestClaimedSkus | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join '; '
                $guestIncZeroPhrase125 = if (-not $guestIncZeroNames125) { 'a separate assessment of this account' }
                                         elseif ($guestClaimedSkus.Count -eq 1) { "the separate assessment of $guestIncZeroNames125" }
                                         else { "the separate assessments of $guestIncZeroNames125" }
                $guestIncrementZero125 = ($wholeViewLegs125 -gt 0 -and -not $guestWholeRouteInverted125 -and
                                          -not $guestRemovalClaimed125 -and $guestPriorBooked125 -gt 0)
                # Every sentence of the chain below speaks of the account's licenses as a whole ("every license ... in total", "the license
                # itself", "already covered by separate assessments"), and a Dynamics 365 license the account also holds is in none of those
                # figures. The sentence that says so follows the chain -- every branch of it ends on a period -- ahead of the mailbox
                # sentence and the unmeasured-axes note, the way the booked cards above carry it.
                $rec.Text = "External/guest user holding a paid license ($E$($ctx.AnnualCost.ToString('N2', [cultureinfo]::InvariantCulture))/yr).$contextStr" +
                    "B2B guests can access shared Teams and SharePoint resources via their home tenant license. " +
                    $(if ($guestProtected025 -and $ctx.MailboxType -eq 'SharedMailbox' -and $guestIncrementZero125) {
                        'The guest review adds no further saving to the shared mailbox estimate.'
                    } elseif ($guestNamesInversion125) {
                        if ($tenant -and $tenant['IncludeAssessmentText']) { $rec.Metadata.Presentation = @{ GuestReplacement=$guestWholeLegAnnual125 } }
                        $comparisonNames = ($guestWholeLegNames125 | ForEach-Object {
                            if ($_ -eq 'Entra ID P1' -and $guestGeneralGap125) { 'a possible Entra ID P1 replacement' } else { $_ }
                        }) -join ' and '
                        $samePrice = $guestWholeLegAnnual125 -eq $ctx.AnnualCost
                        if ($samePrice -and $guestReserve125 -and $guestWholeLegNames125.Count -eq 1 -and 'AAD_PREMIUM' -in $ctx.SkuList) {
                            'Keeping Entra ID P1 as a precaution leaves no guest license saving.'
                        } elseif ($samePrice -and $guestReserve125 -and $guestWholeLegNames125.Count -eq 2 -and
                                  $guestWholeExoLeg125 -and -not $guestWholeExoLeg125.CoveredByRetained -and
                                  $guestWholeExoLeg125.Sku -in $ctx.SkuList) {
                            "$($guestWholeExoLeg125.PurchaseName) with a possible Entra ID P1 requirement would cost the same as the current licenses."
                        } elseif ($samePrice) {
                            "$comparisonNames would cost the same as the current license."
                        } elseif ($guestGeneralGap125) {
                            "The alternative with $comparisonNames would cost more. No guest saving is included."
                        } else {
                            "The only replacement this assessment can price -- $($guestWholeLegNames125 -join ' + ') at $E$($guestWholeLegMonthly125.ToString('N2', [cultureinfo]::InvariantCulture))/mo ($E$($guestWholeLegAnnual125.ToString('N2', [cultureinfo]::InvariantCulture))/yr) -- costs more than the license itself, so no saving is put forward."
                        }
                    } elseif ($guestIncrementZero125 -and $guestReserve125 -and $guestWholeLegParts125.Count -eq 1) {
                        "A possible Entra ID P1 replacement would cost $E$($guestP1Price125.ToString('N2', [cultureinfo]::InvariantCulture))/mo. This option would save $E$($guestHonest125.ToString('N2', [cultureinfo]::InvariantCulture))/yr. However, $guestIncZeroPhrase125 already identified $E$($guestPriorBooked125.ToString('N2', [cultureinfo]::InvariantCulture))/yr, so the guest review adds no further saving."
                    } elseif ($guestIncrementZero125) {
                        "Removing every license on this account outright and replacing it with $($guestWholeLegParts125 -join ' + ') would free $E$($guestHonest125.ToString('N2', [cultureinfo]::InvariantCulture))/yr in total, and $guestIncZeroPhrase125 already put forward $E$($guestPriorBooked125.ToString('N2', [cultureinfo]::InvariantCulture))/yr, so nothing further is booked here."
                    } elseif ($guestSwapOutclaimed -and $altParts.Count -gt 0) {
                        "A lower-cost replacement stack ($($altParts -join ' + ') = $E$($altMonthly.ToString('N2', [cultureinfo]::InvariantCulture))/mo) would cover the required policy coverage, but this account's licenses are already covered by separate assessments of their own, so no additional savings are counted here -- review those alongside this one before deciding." + $guestUnpricedClause125
                    } elseif ($guestSwapOutclaimed) {
                        "This account's licenses are already covered by separate assessments of their own, so no additional savings are counted here -- review those alongside this one before deciding." + $guestUnpricedClause125
                    } elseif ($altParts.Count -gt 0) {
                        # DEFENSIVE ONLY -- measured non-discriminating (review round 9): the whole-view
                        # legs are a superset of the residual legs and all three are priced, so an
                        # inverted residual stack is always an inverted whole route and the branch
                        # above takes it first. Kept so an unpriced leg can never fall to the vague hint.
                        if ($tenant -and $tenant['IncludeAssessmentText']) { $rec.Metadata.Presentation = @{ GuestReplacement=$altAnnual } }
                        if ($guestRemovalClaimed125 -and $altAnnual -lt $ctx.AnnualCost) {
                            'A separate assessment already proposes removing the licenses. No additional guest saving is included.'
                        } elseif ($altAnnual -eq $ctx.AnnualCost) {
                            'The replacement would cost the same as the current license. No guest saving is included.'
                        } else {
                            "The only replacement this assessment can price -- $($altParts -join ' + ') at $E$($altMonthly.ToString('N2', [cultureinfo]::InvariantCulture))/mo ($E$($altAnnual.ToString('N2', [cultureinfo]::InvariantCulture))/yr) -- costs more than the license itself, so no saving is put forward."
                        }
                    } else {
                        "A lower-cost alternative may exist for the required policy coverage."
                    }) + $(if ($unassessedSentence125) { ' ' + $unassessedSentence125.TrimEnd() } else { '' }) + $(if ($guestB2bMailboxSentence125) { ' ' + $guestB2bMailboxSentence125.TrimEnd() } else { '' }) + $guestDepUnmeasuredNote
                $rec.Savings = 0
                $rec.Confidence = 'Review'
                $rec.Tier = 2
            }
        } else {
            # A REMOVAL ALREADY CLAIMED IS NOT A SECOND FINDING -- HERE TOO (round-8 review, the
            # adversarial pass's find). The dependency block's covered-outright arm has carried
            # this gate since round 6; this arm had none, and the reason it was never noticed is
            # that every guest fixture in the suite carries a mailbox or a Conditional Access
            # policy and so never reaches it. A guest with no dependency at all beside a Tier-1
            # DORMANT, NEVER_SIGNED_IN or standalone-Teams removal is two identical whole-stack
            # slices on one seat: both cards claim the same licences at the same full cost, and
            # OutputWriter's Tier-1 rule keeps the larger of them rather than noticing they are
            # the same action.
            #
            # TIER 2 WITH SAVINGS 0, NEVER TIER 1 -- a Tier-1 card with Savings 0 reads as unset
            # to OutputWriter's D5 rule and books the whole account anyway, which is the trap this
            # repo documents at the override site. Same figure, tier and voice as the dependency
            # block's own already-claimed arm.
            if ($guestRemovalClaimed125) {
                # "This account's licenses are already covered ..." is a whole-stack claim too: the Dynamics 365 sentence follows it.
                $rec.Text = "External/guest user holding a paid license ($E$($ctx.AnnualCost.ToString('N2', [cultureinfo]::InvariantCulture))/yr).$contextStr" +
                    "B2B guests can access shared Teams and SharePoint resources via their home tenant license. " +
                    "This account's licenses are already covered by a separate assessment that proposes removing them, so no additional savings are counted here -- review that assessment alongside this one before deciding." + $(if ($unassessedSentence125) { ' ' + $unassessedSentence125.TrimEnd() } else { '' }) + $guestDepUnmeasuredNote
                $rec.Savings = 0
                $rec.Confidence = 'Review'
                $rec.Tier = 2
                if ($guestDlpGate125.Blocked) { $rec.Text = $rec.Text.TrimEnd() + $guestDlpGate125.Note; $rec.Metadata['RemediationIneligible'] = $true; $rec.Metadata['ExchangeDlpBlockedSkus'] = [string[]]@($guestDlpStack125) }
                & $guestPhoneHold125 $rec
                return (& $guestFinish125 $rec)
            }
            # No dependencies -- full removal candidate. Ord 44 (RC1 fold-in): when the guest
            # shows measured activity, a High-confidence removal claim is not proportionate to
            # the evidence -- demote to Review and name the held SKU + active workloads so the
            # reader can verify the B2B-guest-access premise covers what the guest actually does.
            $activityParts = [System.Collections.Generic.List[string]]::new()
            if ($ctx.EmailTotal -gt 0) { [void]$activityParts.Add("$(Get-LoaCountPhrase -Count $ctx.EmailTotal -Singular 'email action')") }
            if ($ctx.TeamsTotal -gt 0) { [void]$activityParts.Add("$(Get-LoaCountPhrase -Count $ctx.TeamsTotal -Singular 'Teams action')") }
            if ($ctx.ODTotal -gt 0)    { [void]$activityParts.Add("$(Get-LoaCountPhrase -Count $ctx.ODTotal -Singular 'OneDrive action')") }
            if ($ctx.SPTotal -gt 0)    { [void]$activityParts.Add("$(Get-LoaCountPhrase -Count $ctx.SPTotal -Singular 'SharePoint action')") }
            # cubic PR #157 (P3): TeamsMeetingsOrganized is not a TeamsTotal summand
            # (UserContext.psm1:193), so it appeared in none of the counters above. Without it
            # the evidence list has nothing to name for the very guest whose meetings caused
            # the Confidence demotion below.
            if ($ctx.TeamsMeetingsOrganized -gt 0) { [void]$activityParts.Add("$(Get-LoaCountPhrase -Count $ctx.TeamsMeetingsOrganized -Singular 'Teams meeting organized' -Plural 'Teams meetings organized')") }
            # Batch 3 Item 7: HasAnyActivity also trips on platform-usage booleans -- when the
            # counters are all zero, name the platform signal that fired instead of rendering
            # a bare "shows activity" (cascade precedent: 271-NeverActivated.ps1:88-98).
            if ($activityParts.Count -eq 0) {
                if ($ctx.UsesWeb -and $ctx.WebApps.Count -gt 0)             { [void]$activityParts.Add("Office web apps: $($ctx.WebApps -join ', ')") }
                elseif ($ctx.UsesDesktop -and $ctx.DesktopApps.Count -gt 0) { [void]$activityParts.Add("Office desktop apps: $($ctx.DesktopApps -join ', ')") }
                elseif ($ctx.UsesMobile -and $ctx.MobileApps.Count -gt 0)   { [void]$activityParts.Add("Office mobile apps: $($ctx.MobileApps -join ', ')") }
                elseif (($ctx.TeamsUsesDesktop -or $ctx.TeamsUsesWeb -or $ctx.TeamsUsesMobile) -and $ctx.TeamsPlatStr) { [void]$activityParts.Add("Teams client platforms: $($ctx.TeamsPlatStr)") }
            }
            # cubic PR #157 (P3): computed ONCE and used by BOTH the clause below and the
            # Confidence gate further down. Previously the gate included this signal while the
            # clause did not, so a meetings-only guest read "The license may be a candidate for
            # removal." at Review confidence, still booking full AnnualCost at Tier 1, with no
            # stated reason for the review -- a verdict whose cause the card withheld, which is
            # the same withheld-evidence defect the rest of this batch removes.
            $guestHumanTeams = Test-HasHumanTeamsSignal -TeamsCalls $ctx.TeamsCalls -TeamsPrivateMsg $ctx.TeamsPrivateMsg -TeamsMeetingsOrganized $ctx.TeamsMeetingsOrganized
            # Audit-log PR 2 (spec 6.3; owner decision 2026-10-23): ANY use the CONFIRMED audit log shows is workload activity, as it is for 050's gate, 170's twin, 100's reclaim
            # guard and 265's fallback sentence -- a Power Apps launch, a flow or an agent authored, an agent or Copilot interaction (a confirmed count is activity, never Copilot
            # use) -- and it is activity in the same two places the Teams signal is: the clause below and the confidence gate further down. Read ONCE, so the verdict and the
            # evidence cannot diverge (the cubic PR #157 rule), through Helpers' Test-AuditLogHumanUse, the one decision point. The Power Platform NOTE at the end of the card is a
            # different question (the rights of the Power Platform license, so it stays keyed on $ppUse125's two families): a guest whose confirmed log shows only agent or Copilot
            # use gets this clause and Review with the note unchanged. The reader is false wherever the log cannot speak (an unloaded collection, a family not confirmed, a count that
            # is not positive: strict D1), so every unread card keeps its text and its confidence byte for byte; a Power Apps launch or a flow authoring event implies it. The
            # figure is untouched: this arm is Tier 1 and a Tier-1 card is never zeroed in place.
            $guestAuditHumanUse125 = Test-AuditLogHumanUse -Ctx $ctx -Tenant $tenant
            # Audit finding 31: Copilot use in the usage report is activity in the same two places. The figure is untouched here as well:
            # the removal rests on the guest's status, not on an idle account (owner ruling 1 below).
            $guestCopilotUse125 = Get-LoaCopilotUse -Usage $ctx.CopilotUsage
            if ($guestCopilotUse125.Confirmed) { [void]$activityParts.Add("Copilot: $($guestCopilotUse125.Detail)") }
            # Audit-log PR 2 (Task 9b; the owner's standing rule of 2026-08-28, "maximize usable signals": a card must not ask the reader to establish a fact the audit already
            # collected). The activity sentence below says THAT this guest is at work and asks what the access is used for; when the confirmed audit log is what shows it, the
            # sentence after it says WHAT the log shows, once, in the words every other card uses (Helpers' Get-AuditLogUseItem: "4 agent interactions observed in the last 90
            # days"). THE RULE THAT KEEPS EACH FACT ONCE (PR 3, review finding N2, which gave the phrase a family scope): the Power Platform note at the end of the card names a
            # Power Apps launch or a flow authoring event ($ppUse125.State is 'Positive': "Note: the audit log shows <use> by this guest"), so this sentence is asked for the
            # COPILOT family only (-Families @('copilot'): an agent interaction, an agent authoring event, a Copilot interaction or, since the identity fix, a Microsoft first-party agent interaction -- none of them a launch or a flow event), and
            # the two never repeat a fact. It is written whenever the log shows any use ($guestAuditHumanUse125) and the copilot family has something to name, so a seat holding
            # BOTH a launch (or a flow event) and a copilot-family count renders the note's launch AND this sentence for the rest, each fact once (PR 2 left the copilot count
            # off the card there). With no copilot-family count the item is empty and nothing is written; where the log cannot speak (strict D1) the item is empty too, so every
            # unread card keeps its text byte for byte. No figure, tier, stamp or confidence term reads it.
            $guestAuditSentence125 = ''
            if ($guestAuditHumanUse125) {
                $guestAuditItem125 = Get-AuditLogUseItem -Ctx $ctx -Tenant $tenant -Families @('copilot')
                if (-not [string]::IsNullOrWhiteSpace($guestAuditItem125)) { $guestAuditSentence125 = "The audit log shows $guestAuditItem125 by this guest. " }
            }
            $activityClause = if ($ctx.HasAnyActivity -or $guestHumanTeams -or $guestAuditHumanUse125 -or $guestCopilotUse125.Confirmed) {
                $partsStr = if ($activityParts.Count -gt 0) { " ($($activityParts -join ', '))" } else { "" }
                "This guest holds $($ctx.LicenseFriendly) and shows activity in the period$partsStr -- review what that access is used for before treating the license as removable. $guestAuditSentence125"
            } else { "" }
            if ($guestCopilotUse125.InUse -and -not $guestCopilotUse125.Confirmed) { $activityClause += "$($guestCopilotUse125.Sentence) " }
            # SIG-04 (signal sweep 2026-08-28): this branch used to assert "No ...
            # dependencies detected" as a determined negative on data that was never
            # collected, the owner principle's exact prohibition. The axis flags are now
            # HOISTED above the dependency split (CodeRabbit PR #222 finding 1) -- this
            # branch reads them to scope the sentence and demote; the BOOKED FIGURE
            # deliberately does not move (owner ruling 1: book at Review, the 275 DR-002
            # posture -- the removal premise is directory-sourced and independent of
            # these collections).
            $guestDepSentence = if ($guestGeneralGap125) {
                "Consider whether this guest still needs paid services.$guestDepUnmeasuredNote"
            } elseif ($guestUnmeasuredAxes.Count -eq 0) {
                "No mailbox, Conditional Access, or Defender for Office 365 dependencies detected."
            } elseif ($guestClearAxes.Count -gt 0) {
                "No $($guestClearAxes -join ' or ') dependencies detected; $($guestUnmeasuredAxes -join ' and ') coverage was not measured on this run -- verify that coverage before treating the license as removable."
            } else {
                "Mailbox, Conditional Access, and Defender for Office 365 coverage was not measured on this run -- verify all three before treating the license as removable."
            }
            $rec.Text = "External/guest user holding a paid license ($E$($ctx.AnnualCost.ToString('N2', [cultureinfo]::InvariantCulture))/yr).$contextStr" +
                "B2B guests can access shared Teams and SharePoint resources via their home tenant license. " +
                "$guestDepSentence The license may be a candidate for removal. $activityClause$unassessedSentence125" +
                $(if ($guestDlpGate125.Blocked) { "$(& $guestMoneySentence125 $ctx.AnnualCost) " } else { '' }) +
                (& $guestPpNote125 'require a license') + $guestDataAtRiskNote + $guestArchiveAtRiskNote125
            $rec.Savings = if ($guestDlpGate125.Blocked) { 0 } else { $ctx.AnnualCost }
            # BF-048 (scope extension, disclosed in the PR): this renders no false SENTENCE, so
            # it sits outside the tracker item's "rendered claim" wording -- but it promotes a
            # Tier-1 FULL-COST guest removal to High confidence on the same faulty signal.
            # HasAnyActivity excludes TeamsMeetingsOrganized, so a guest who organized meetings
            # was read as inactive and the removal advice was stated more confidently than the
            # evidence supports. Confidence measures evidence strength in this repo, and here
            # the inactivity evidence is directly contradicted.
            # cubic PR #157: reads the SAME $guestHumanTeams computed above the clause, so the
            # verdict and the rendered evidence cannot diverge again.
            # SIG-04: an unmeasured dependency axis also demotes -- Confidence is evidence
            # strength, and "no dependencies" is only partially evidenced there.
            $rec.Confidence = if ($guestDlpGate125.Blocked -or $guestUnmeasuredAxes.Count -gt 0 -or $ctx.HasAnyActivity -or $guestHumanTeams -or $guestAuditHumanUse125 -or $guestCopilotUse125.InUse) { 'Review' } else { 'High' }
            $rec.Tier = if ($guestDlpGate125.Blocked) { 2 } else { 1 }
            # Tier-1 stamping convention (see the covered-outright arm above): Savings is the
            # account's whole AnnualCost, so this claims the whole PAID stack. The free-SKU
            # early exit at :38 stays unstamped -- it books 0 and claims nothing.
            if ($rec.Savings -gt 0) { $rec.Metadata['FlaggedSkus'] = [string[]](Get-PaidSkuStack -Ctx $ctx -Tenant $tenant) }
        }
        # A held card (see $guestDlpGate125) says why on every arm, the ones that had nothing to book included, and files no removal package.
        if ($guestDlpGate125.Blocked) {
            if (-not $rec.Text.Contains($guestDlpGate125.Note.Trim())) { $rec.Text = $rec.Text.TrimEnd() + $guestDlpGate125.Note }
            $rec.Metadata['RemediationIneligible'] = $true
            # Read by 265: it tells a review held over the DLP right from one that books nothing for another reason.
            $rec.Metadata['ExchangeDlpBlockedSkus'] = [string[]]@($guestDlpStack125)
        } elseif ($guestDlpGate125.Note -and $rec.Savings -gt 0) {
            # A card that books because a free licence stays names the licence that carries the right.
            $rec.Text = $rec.Text.TrimEnd() + $guestDlpGate125.Note
        }
        if ($guestKeepRoute125) {
            $rec.Confidence = 'Review'
            if ($rec.Savings -gt 0 -and -not $guestPhoneGate125.Blocked) {
                $guestGap += ' The estimate includes no replacement cost for Entra ID P1.'
            }
        }
        if ($guestGap) {
            $rec.Confidence = 'Review'
            $rec.Metadata.CaScopeNote = $guestGap
            if ($null -ne $ReviewFacts -and !$guestCaCause125.ListFailed -and !$guestDlpGate125.Blocked -and
                !$guestPhoneGate125.Blocked -and $guestPhoneGate125.State -ne 'Quiet') {
                # An additional unresolved role cannot be settled by a direct group check.
                if ($guestScope.Note -and $guestScope.State -eq 'Unknown' -and
                    (!$guestCaCause125.RoleUnresolved -or $guestScope.Causes -match '^Role(Inclusion|Exclusion)$')) {
                    $ReviewFacts[$rec] = @{ CaEntry=$guestScope; CaDimension='General'; CaReason='GuestAccess' }
                } elseif (!$guestGeneralGap125 -and $guestView.Risk.State -eq 'Unknown' -and
                    $guestView.Risk.Note -and ($guestView.Risk.Causes -match '^Role(Inclusion|Exclusion)$')) {
                    $ReviewFacts[$rec] = @{ CaEntry=$guestView.Risk; CaDimension='Risk'; CaReason='GuestAccess' }
                }
            }
            $rec.Text = $rec.Text.TrimEnd() + ' ' + $guestGap
        }
        & $guestPhoneHold125 $rec
        if ($guestAllowance125 -and $rec.Savings -gt 0) {
            $rec.Text = ($rec.Text.TrimEnd() -replace ' {2,}', ' ') + " Potential annual savings: $E$($rec.Savings.ToString('N2', [cultureinfo]::InvariantCulture))/yr."
        }
        return (& $guestFinish125 $rec)
    }
}
