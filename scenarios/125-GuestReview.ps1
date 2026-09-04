# 125-GuestReview.ps1 - Guest user with paid license
# Enhanced: checks CA/MDO coverage, calculates cheaper alternative stack,
# and shows potential savings from downgrading to minimum required licenses.
# Guest users rarely have mailboxes -- the main dependency is CA/MDO policy scope.
@{
    Tag = 'GUEST_REVIEW'; Category = 'Guest Account Review'; Tier = 1; Confidence = 'High'; Priority = 125
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsGuest) { return $null }
        if (-not $ctx.IsLicensed) { return $null }
        # Defer to 010 when it claimed this account for license removal (not SHARED_MAILBOX_HOLD).
        if (Test-DisabledForRemoval $priorResults) { return $null }

        $b2bGuestsCovered = if ($tenant -and $tenant.ContainsKey('B2bGuestsCovered')) { $tenant.B2bGuestsCovered } else { $false }

        # Free SKU path - no financial waste
        if ($ctx.AnnualCost -le 0) {
            $rec = [Recommendation]::new()
            $rec.Text = "Guest user with free SKU only -- no financial waste but review whether the license assignment is intentional."
            $rec.Savings = 0; $rec.Confidence = 'High'; $rec.Tier = 1
            return $rec
        }

        $E = [char]0x20AC
        $hasCA = ($ctx.MatchedScopedCaPolicy -or ($ctx.CaPolicies -and $ctx.CaPolicies -ne ''))
        $hasMDO = $ctx.MdoCoverageNonBuiltIn
        $hasMailbox = ($ctx.MailboxType -and $ctx.MailboxType -ne '' -and $ctx.MailboxType -ne 'None')

        # Capability check: only describe an entitlement as "required" or include it in the
        # alt-stack math when the guest does NOT already have it via current license. A guest
        # holding M365 E5 already has Entra P2 + MDO P2; claiming "Entra P1 / MDO P1 required"
        # and adding both into the cheaper-alternative cost is misleading.
        $_hasEntraP1Plus = $ctx.Capabilities -and $ctx.Capabilities.ContainsKey('EntraIdTier') -and ($ctx.Capabilities['EntraIdTier'] -in @('P1','P2'))
        $_hasMdoP1Plus   = $ctx.Capabilities -and (($ctx.Capabilities['MdoP1'] -eq $true) -or ($ctx.Capabilities['MdoP2'] -eq $true))

        # Build context notes
        $notes = [System.Collections.Generic.List[string]]::new()
        if ($hasCA) {
            $caCount = @($ctx.CaPolicies -split ';' | Where-Object { $_.Trim() }).Count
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
        $guestCaMeasured  = if ($tenant -and $tenant.ContainsKey('CaDataLoaded')) { [bool]$tenant.CaDataLoaded } else { $true }
        $guestMdoMeasured = if ($tenant -and $tenant.ContainsKey('MdoCoverageChecked')) { [bool]$tenant.MdoCoverageChecked } else { $true }
        $guestExoMeasured = Test-ExoDataVerified -Tenant $tenant -Ctx $ctx
        $guestClearAxes      = [System.Collections.Generic.List[string]]::new()
        $guestUnmeasuredAxes = [System.Collections.Generic.List[string]]::new()
        if ($guestExoMeasured) { [void]$guestClearAxes.Add('mailbox') }                  else { [void]$guestUnmeasuredAxes.Add('mailbox') }
        if ($guestCaMeasured)  { [void]$guestClearAxes.Add('Conditional Access') }       else { [void]$guestUnmeasuredAxes.Add('Conditional Access') }
        if ($guestMdoMeasured) { [void]$guestClearAxes.Add('Defender for Office 365') }  else { [void]$guestUnmeasuredAxes.Add('Defender for Office 365') }
        # Rendered on the DEPENDENCY branches: names the axis whose absence-of-a-finding
        # is unmeasured, so the priced replacement stack is never read as complete when a
        # collection failed. Text-only -- the figures stay booked per ruling 1.
        $guestDepUnmeasuredNote = if ($guestUnmeasuredAxes.Count -gt 0) {
            " Note: $($guestUnmeasuredAxes -join ' and ') coverage was not measured on this run -- a dependency there would not appear in this assessment and could require an additional license; verify before acting."
        } else { "" }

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
        # Appended ONLY to the two arms that take the whole stack away. The netted arm keeps a
        # cheaper licence on the seat, so the mailbox and OneDrive are not at purge risk there
        # and the warning would be false.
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

        $rec = [Recommendation]::new()

        if ($hasCA -or $hasMDO -or $hasMailbox) {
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
            $guestAllClaimed = Get-PriorClaimedSkus -PriorResults $priorResults
            $guestClaimedSkus = @($guestAllClaimed | Where-Object { $_ -in $ctx.SkuList })
            [decimal]$guestClaimedMonthly = 0
            foreach ($_gSku in $guestClaimedSkus) { $guestClaimedMonthly += (Get-SkuMonthlyPrice $_gSku) }
            $priorClaimedCost = [math]::Round($guestClaimedMonthly * 12, 2)
            # Max floor: a claimed stack priced at or above the account's recorded AnnualCost
            # (rounding, a stale price row, a SKU priced differently to what this seat pays)
            # reads as "nothing left to claim" rather than as a negative baseline.
            #
            # DEFENSIVE ONLY -- measured non-discriminating, and said plainly rather than left
            # as an unfalsifiable guard. Removing the Max changes no observable behaviour today
            # (mutation-probed: the whole BF-101 Describe stays green), because the only
            # consumer of $guestResidual is $nettedSavings and the branch below gates on
            # `-gt 0`, so a negative residual and a zero one select the same branch and neither
            # figure is ever rendered. It is kept because it makes the intended range explicit
            # for the next person who renders or reuses this value, at which point a negative
            # would become customer-visible. Same posture as this repo's other landmine-only
            # arithmetic pins (232's Step-Up gate).
            $guestResidual = [math]::Max([decimal]0, $ctx.AnnualCost - $priorClaimedCost)

            # THE REPLACED STACK -- the licences this card actually proposes to take away,
            # and why the Exchange leg below has to know them (review round on PR #255).
            #
            # The mailbox leg used to be priced on $hasMailbox alone -- the bare fact that a
            # mailbox EXISTS -- without asking whether the licences being removed are the ones
            # supplying it. Where the residual is a Windows OS subscription, which supplies no
            # mailbox at all, the card quoted an Exchange Online Plan 1 replacement (42.00/yr)
            # against an 83.16/yr licence and booked 41.16: a remedy priced for a gap the
            # removal does not open. Same class as 028's issue #44, where a device-only kiosk
            # was credited an MDO P1 remedy for a mailbox it never had.
            #
            # Measured on the 6,864-seat sweep: 44 seats, in two shapes. 28 are <suite>+Windows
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
            #
            # SCOPE: the mailbox leg only. The Entra ID P1 and MDO P1 legs are deliberately
            # UNTOUCHED. Those are compliance purchases the account needs because a policy
            # targets the ACCOUNT, not because some particular licence supplied a capability,
            # so "did the replaced stack provide it" is not the question for them.
            $guestSkuData125 = if ($tenant -is [System.Collections.IDictionary] -and $tenant.Contains('SkuData')) { $tenant['SkuData'] } else { $null }
            $replacedSkus125 = @($ctx.SkuList | Where-Object { $_ -notin $guestClaimedSkus })
            # Read over the WHOLE replaced stack, free SKUs included: a free co-held SKU that
            # grants a mailbox supplies it just the same, and removing it still costs a
            # replacement. Only the UNKNOWN probe below is paid-only.
            $replacedGrantsMailbox125 = @($replacedSkus125 | Where-Object { Test-SkuGrantsMailbox -Sku $_ -SkuData $guestSkuData125 }).Count -gt 0
            # FAIL DIRECTION, said plainly because it reads backwards: the leg LOWERS the
            # booked figure, so an UNKNOWN replaced SKU must KEEP it. Unknown is never what
            # raises a saving (the repo rule).
            #
            # "Unknown" means a spelling THE CATALOGUE HAS NEVER SEEN -- Test-SkuKnown, the
            # repo's own predicate for exactly that -- restricted to the PAID replaced SKUs,
            # since only those sit inside the AnnualCost this figure is drawn from. A
            # partnumber with no friendly name and no price row could be an Exchange-bearing
            # suite, and dropping the leg for it would raise a saving on a guess.
            #
            # DELIBERATELY NOT 110's knownness probe (110:245-258), and the reason is measured,
            # not stylistic. That probe demands a planCapabilities ExchangeTier or a
            # suiteIncludes row, because 110 makes an ACCUSATION -- "this mailbox is
            # unlicensed" -- and so needs a determined negative from every held licence. 556 of
            # the 658 catalogue partnumbers satisfy neither test, because an add-on or an OS
            # subscription has no M365 service plans to list: Entra ID P1, Defender for
            # Office 365 P1, Visio Plan 2 and Windows 10/11 Enterprise E3 all read "unknown"
            # to it. Transplanted here it would read all 44 defect seats as unknown and keep
            # the leg -- changing nothing whatsoever.
            #
            # No alias hop, and that is measured too: all 47 planCapabilityAliases keys are
            # themselves Test-SkuKnown, so resolving one before the probe cannot change an
            # answer. Should the catalogue ever gain an alias key with no name and no price
            # row, the probe reads it unknown and keeps the leg, which is the safe direction.
            #
            # KNOWN RESIDUAL, named rather than left for the next reader to find: three
            # catalogued, priced SKUs do bundle a mailbox while carrying neither an
            # ExchangeTier nor a suiteIncludes row -- Office 365 E2 (STANDARDWOFFPACK),
            # Office 365 E4 (ENTERPRISEWITHSCAL) and the Microsoft 365 E3 Unattended License
            # (SPE_E3_RPA1, whose row is pinned ABSENT by owner decision FU-24). A guest
            # holding one of those as its entire unclaimed residual, with a mailbox, would
            # lose a leg it deserves. That is a catalogue data gap of exactly the class
            # PR #181 closed for ten spellings, not a gap in this logic.
            # THE PAID RESTRICTION IS DEFENSIVE ONLY, said plainly rather than left as an
            # unfalsifiable guard (this file's own Max-floor precedent a few lines above).
            # Measured non-discriminating, and structurally so: FreeSkuSet is built
            # exclusively from pricing rows that read EXACTLY 0.00 (SkuInventory.psm1:135-138,
            # the PR #207 rule), so every free SKU has a price row, so Test-SkuKnown is true
            # for all 20 of them and a free SKU can never be what sets this flag. Removing the
            # filter fails no test (mutation-probed). It is kept because it states the intended
            # range -- only licences inside the AnnualCost this figure is drawn from -- and
            # because $guestPaidStack125 is separately LIVE below, where the netted arm names
            # the residual licence and a free co-held entitlement must not appear.
            $guestPaidStack125 = Get-PaidSkuStack -Ctx $ctx -Tenant $tenant
            $replacedUnknown125 = $false
            foreach ($_rSku in $replacedSkus125) {
                if ($_rSku -notin $guestPaidStack125) { continue }
                if (-not (Test-SkuKnown $_rSku)) { $replacedUnknown125 = $true; break }
            }

            # THE COMPLIANCE LEGS BELONG TO A WHOLE-ACCOUNT SWAP, NOT TO A RESIDUAL.
            #
            # $priorClaimedCost -le 0 was NOT in the plan for this round -- the plan scoped the
            # Entra ID P1 and MDO P1 legs out as "compliance purchases the account needs
            # regardless". Measured on the sweep, leaving them alone regressed 4 seats of the
            # exact class this round exists to repair, so it is here with its evidence.
            #
            # The seat: a guest on Office 365 E3 + Windows 10/11 Enterprise E3 with a
            # Conditional Access policy in scope and Mac-only activations. 090 claims the suite
            # (330.96), leaving an 83.16 Windows residual. E3 bundles MDO P1 but no Entra P1,
            # so the CA leg fires at 76.92 and the card came out at 83.16 - 76.92 = 6.24 -- and
            # because 215-WindowsLicenseWaste stands down on any booked GUEST_REVIEW, that
            # 6.24 replaced its correct 83.16 reclaim and the row fell from 176.64 to 99.72.
            #
            # The card was also nonsense on its face: it proposed replacing a Windows OS
            # subscription with Entra ID P1, two unrelated products. Two separate reasons the
            # leg does not belong on a residual card:
            #   1. ATTRIBUTION. The netted figure is the part of the stack no other card
            #      claimed. An alternative stack priced for the WHOLE account's dependencies
            #      is not a replacement for that part -- exactly the argument that gates the
            #      mailbox leg above, and the CA/MDO legs are reached only when NO held
            #      licence supplies the capability ($_hasEntraP1Plus / $_hasMdoP1Plus), so
            #      the removal provably cannot be what takes it away.
            #   2. DOUBLE-COUNTING. 110-ComplianceGaps already prices the same P1 on the same
            #      seat as a ComplianceCost (measured: cc=76.92 beside this very card). The
            #      compliance FACT is not lost by dropping the leg; it is stated once instead
            #      of twice.
            #
            # UNCLAIMED SEATS ARE UNTOUCHED, deliberately. There the card is a coherent
            # whole-account proposal -- replace this stack with a cheaper compliant one -- and
            # its figures (an Office 365 E1 + Windows seat books 47.88 against a 139.68 stack)
            # are the controls this round must not move.
            $guestWholeAccountSwap125 = ($priorClaimedCost -le 0)

            if ($hasCA -and -not $b2bGuestsCovered -and -not $_hasEntraP1Plus -and $guestWholeAccountSwap125) {
                $p1Price = Get-SkuMonthlyPrice "AAD_PREMIUM"
                $altMonthly += $p1Price
                [void]$altParts.Add("Entra ID P1 ($E$($p1Price.ToString('N2'))/mo)")
                if ($p1Price -le 0) { [void]$unpricedLegs.Add('Entra ID P1') }
            }
            if ($hasMDO -and -not $_hasMdoP1Plus -and $guestWholeAccountSwap125) {
                $mdoPrice = Get-SkuMonthlyPrice "ATP_ENTERPRISE"
                $altMonthly += $mdoPrice
                [void]$altParts.Add("MDO P1 ($E$($mdoPrice.ToString('N2'))/mo)")
                if ($mdoPrice -le 0) { [void]$unpricedLegs.Add('MDO P1') }
            }
            # THE GATE. $hasMailbox says a mailbox exists; these two say whether THIS removal
            # is what would leave it unlicensed.
            if ($hasMailbox -and ($replacedGrantsMailbox125 -or $replacedUnknown125)) {
                $exoPrice = Get-SkuMonthlyPrice "EXCHANGESTANDARD"
                $altMonthly += $exoPrice
                [void]$altParts.Add("Exchange Online Plan 1 ($E$($exoPrice.ToString('N2'))/mo)")
                if ($exoPrice -le 0) { [void]$unpricedLegs.Add('Exchange Online Plan 1') }
            }

            $altAnnual = [math]::Round($altMonthly * 12, 2)
            $currentMonthly = [math]::Round($ctx.AnnualCost / 12, 2)
            $savings = [math]::Round($ctx.AnnualCost - $altAnnual, 2)

            $nettedSavings = [math]::Round($guestResidual - $altAnnual, 2)
            # Disclosure fires on the netting having actually bitten, not on the mere presence
            # of a claim -- an unpriced claimed SKU changes no figure and warrants no sentence.
            $guestNettedNote = if ($priorClaimedCost -gt 0) {
                $guestClaimedNames = ($guestClaimedSkus | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join '; '
                $guestClaimedPlural = if ($guestClaimedSkus.Count -eq 1) { "a separate assessment of that license" } else { "separate assessments of those licenses" }
                " The figure above excludes $guestClaimedNames, whose cost is already carried by $guestClaimedPlural -- counting it here as well would book the same euros twice."
            } else { "" }

            # RC1: every branch below is a replace/right-size assessment, which is the repo's
            # Tier-2 definition -- at Tier 1, OutputWriter's D5 rule books full AnnualCost for
            # the Savings=0 branches (0 reads as unset there) and would supersede co-fired
            # Tier-2 deltas for the netted "Potential savings" branch, contradicting the prose
            # (ord 3 CRITICAL; RC5 020-SharedMailbox precedent). Only the covered-outright
            # sub-branch stays Tier 1: its alt stack is free, so savings == AnnualCost and the
            # removal semantics are genuinely Tier 1.
            if ($unpricedLegs.Count -gt 0) {
                $rec.Text = "External/guest user holding a paid license ($E$($ctx.AnnualCost.ToString('N2'))/yr).$contextStr" +
                    "B2B guests can access shared Teams and SharePoint resources via their home tenant license. " +
                    "A lower-cost alternative stack may provide the required policy coverage, but no pricing data is available for: $($unpricedLegs -join ', ') -- the delta could not be quantified. " +
                    "Review the replacement option once current pricing is confirmed." + $guestDepUnmeasuredNote
                $rec.Savings = 0
                $rec.Confidence = 'Review'
                $rec.Tier = 2
            } elseif ($nettedSavings -gt 0 -and ($altParts.Count -gt 0 -or $priorClaimedCost -gt 0)) {
                # BF-101: the discriminator and the booked figure both read $nettedSavings.
                # The Tier-1 branch below deliberately keeps the un-netted $savings -- see the
                # note there.
                #
                # ROUTING (review round on PR #255). `$altParts.Count -gt 0` used to be
                # REQUIRED here, and with the Exchange leg now gated a claimed seat can reach
                # this point with an EMPTY replacement stack: nothing left to buy, only a
                # residual licence to remove. Without the `-or $priorClaimedCost -gt 0` such a
                # seat fell through to the covered-outright arm below, which books the
                # UN-NETTED $savings at Tier 1 -- EUR 414.12 on a seat where 090 had already
                # claimed EUR 330.96 of it. Tier 1 REPLACES the row's Tier-2 sum rather than
                # adding to it, so that overstatement would have become the row's whole
                # figure. The covered-outright arm now stays reserved for
                # `$priorClaimedCost -eq 0`, where $savings and the residual are the same
                # number and the Tier-1 semantics are honest.
                #
                # UNSTAMPED, like its swap sibling: a netted arm leaves a licence on the seat,
                # and 185/215/256 already stand down on this tag rather than on a SKU stamp.
                if ($altParts.Count -gt 0) {
                    $altStack = $altParts -join ' + '
                    $rec.Text = "External/guest user holding a paid license ($E$($currentMonthly.ToString('N2'))/mo, $E$($ctx.AnnualCost.ToString('N2'))/yr).$contextStr" +
                        "B2B guests can access shared Teams and SharePoint resources via their home tenant license. " +
                        "To maintain policy compliance at lower cost, review whether replacing with: $altStack = $E$($altMonthly.ToString('N2'))/mo ($E$($altAnnual.ToString('N2'))/yr) is appropriate. " +
                        "Potential savings: $E$($nettedSavings.ToString('N2'))/yr.$guestNettedNote " +
                        "Note: verify the guest does not actively use Power Platform services (Power Apps, Power Automate) -- these are not visible in usage reports and may require the current license." + $guestDepUnmeasuredNote
                } else {
                    # NO REPLACEMENT STACK. Every dependency this guest has is already covered
                    # by something that stays on the seat, so what is left is removable
                    # outright rather than swapped -- and naming it matters, because the reader
                    # is being asked about a DIFFERENT licence from the one the separate
                    # assessment named.
                    #
                    # The PAID residual is what gets named: a free co-held entitlement costs
                    # nothing, so calling it removable would be noise. Falls back to the whole
                    # replaced stack if the free set could not be read (Get-PaidSkuStack fails
                    # OPEN to the full SkuList, so this is landmine-only) and the sentence
                    # never renders an empty list.
                    #
                    # Sentence ORDER mirrors the swap sibling above -- money, then the netting
                    # disclosure, then the Power Platform caveat -- deliberately, and NOT the
                    # money-last chip form. $guestNettedNote says "The figure above excludes
                    # ...", and the dashboards render an extracted amount as a badge BELOW the
                    # whole body (M365-Heatmap.ps1:3260-3272), so a chipping money sentence
                    # would leave that disclosure pointing the wrong way. Neither dependency
                    # arm in this file chips today, for the same reason.
                    $guestResidualSkus125 = @($replacedSkus125 | Where-Object { $_ -in $guestPaidStack125 })
                    if ($guestResidualSkus125.Count -eq 0) { $guestResidualSkus125 = @($replacedSkus125) }
                    $guestResidualNames125 = ($guestResidualSkus125 | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join '; '
                    $guestResidualPlural125 = if ($guestResidualSkus125.Count -eq 1) { "that license" } else { "those licenses" }
                    $rec.Text = "External/guest user holding a paid license ($E$($currentMonthly.ToString('N2'))/mo, $E$($ctx.AnnualCost.ToString('N2'))/yr).$contextStr" +
                        "B2B guests can access shared Teams and SharePoint resources via their home tenant license. " +
                        "None of the dependencies detected on this account are supplied by $guestResidualNames125, so review whether $guestResidualPlural125 can be removed outright rather than replaced. " +
                        "Potential savings: $E$($nettedSavings.ToString('N2'))/yr.$guestNettedNote " +
                        "Note: verify the guest does not actively use Power Platform services (Power Apps, Power Automate) -- these are not visible in usage reports and may require the current license." + $guestDepUnmeasuredNote
                }
                $rec.Savings = $nettedSavings
                $rec.Confidence = 'Review'
                $rec.Tier = 2
            } elseif ($altParts.Count -eq 0 -and $savings -gt 0 -and $priorClaimedCost -eq 0) {
                # All detected dependencies are already covered at no extra per-guest cost
                # (B2B tenant coverage / entitlements already in place, no mailbox) -- the
                # paid license may be removable outright rather than swapped.
                #
                # BF-101 does not net this branch, and since the routing change above it no
                # longer has to: the arm is reachable only when $priorClaimedCost is 0, so
                # $savings and the residual are the same number and there is nothing left to
                # subtract. That gate is also what keeps the Tier-1 semantics honest. Tier 1
                # makes the largest figure REPLACE the row's Tier<=2 sum rather than add to
                # it, so booking the un-netted $savings on a seat where an earlier scenario
                # had already claimed part of the stack would have turned the overstatement
                # into the row's whole figure. A claimed seat with no replacement stack takes
                # the netted arm above instead.
                $rec.Text = "External/guest user holding a paid license ($E$($ctx.AnnualCost.ToString('N2'))/yr).$contextStr" +
                    "B2B guests can access shared Teams and SharePoint resources via their home tenant license. " +
                    "The detected policy dependencies appear to be covered without this license (B2B coverage or existing entitlements) -- review whether the license can be removed. " +
                    "Potential savings: $E$($savings.ToString('N2'))/yr. " +
                    "Note: verify the guest does not actively use Power Platform services (Power Apps, Power Automate) -- these are not visible in usage reports and may require the current license." + $guestDepUnmeasuredNote + $guestDataAtRiskNote
                $rec.Savings = $savings
                $rec.Confidence = 'Review'
                $rec.Tier = 1
                # Tier-1 stamping convention (tracker
                # 2026-09-01-tier1-supersede-vs-partial-claim, written down at OutputWriter's
                # Tier-1 override). $altParts is empty on this branch, so $altAnnual is 0 and
                # $savings IS the account's whole AnnualCost -- the claim is the whole PAID
                # stack. Stamped even though the branch deliberately does not NET prior claims:
                # the note above explains why (the D5 replace already absorbs them), and the
                # stamp names what the figure covers, not what is left after a netting.
                if ($rec.Savings -gt 0) { $rec.Metadata['FlaggedSkus'] = [string[]](Get-PaidSkuStack -Ctx $ctx -Tenant $tenant) }
            } else {
                # Alternative stack is not cheaper (unlikely but handle gracefully).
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
                $rec.Text = "External/guest user holding a paid license ($E$($ctx.AnnualCost.ToString('N2'))/yr).$contextStr" +
                    "B2B guests can access shared Teams and SharePoint resources via their home tenant license. " +
                    $(if ($guestSwapOutclaimed -and $altParts.Count -gt 0) {
                        "A lower-cost replacement stack ($($altParts -join ' + ') = $E$($altMonthly.ToString('N2'))/mo) would cover the required policy coverage, but this account's licenses are already covered by separate assessments of their own, so no additional savings are counted here -- review those alongside this one before deciding."
                    } elseif ($guestSwapOutclaimed) {
                        "This account's licenses are already covered by separate assessments of their own, so no additional savings are counted here -- review those alongside this one before deciding."
                    } else {
                        "A lower-cost alternative may exist for the required policy coverage."
                    }) + $guestDepUnmeasuredNote
                $rec.Savings = 0
                $rec.Confidence = 'Review'
                $rec.Tier = 2
            }
        } else {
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
            $activityClause = if ($ctx.HasAnyActivity -or $guestHumanTeams) {
                $partsStr = if ($activityParts.Count -gt 0) { " ($($activityParts -join ', '))" } else { "" }
                "This guest holds $($ctx.LicenseFriendly) and shows activity in the period$partsStr -- review what that access is used for before treating the license as removable. "
            } else { "" }
            # SIG-04 (signal sweep 2026-08-28): this branch used to assert "No ...
            # dependencies detected" as a determined negative on data that was never
            # collected, the owner principle's exact prohibition. The axis flags are now
            # HOISTED above the dependency split (CodeRabbit PR #222 finding 1) -- this
            # branch reads them to scope the sentence and demote; the BOOKED FIGURE
            # deliberately does not move (owner ruling 1: book at Review, the 275 DR-002
            # posture -- the removal premise is directory-sourced and independent of
            # these collections).
            $guestDepSentence = if ($guestUnmeasuredAxes.Count -eq 0) {
                "No mailbox, Conditional Access, or Defender for Office 365 dependencies detected."
            } elseif ($guestClearAxes.Count -gt 0) {
                "No $($guestClearAxes -join ' or ') dependencies detected; $($guestUnmeasuredAxes -join ' and ') coverage was not measured on this run -- verify that coverage before treating the license as removable."
            } else {
                "Mailbox, Conditional Access, and Defender for Office 365 coverage was not measured on this run -- verify all three before treating the license as removable."
            }
            $rec.Text = "External/guest user holding a paid license ($E$($ctx.AnnualCost.ToString('N2'))/yr).$contextStr" +
                "B2B guests can access shared Teams and SharePoint resources via their home tenant license. " +
                "$guestDepSentence The license may be a candidate for removal. $activityClause" +
                "Note: verify the guest does not actively use Power Platform services (Power Apps, Power Automate) -- these are not visible in usage reports and require a license." + $guestDataAtRiskNote
            $rec.Savings = $ctx.AnnualCost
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
            $rec.Confidence = if ($guestUnmeasuredAxes.Count -gt 0 -or $ctx.HasAnyActivity -or $guestHumanTeams) { 'Review' } else { 'High' }
            $rec.Tier = 1
            # Tier-1 stamping convention (see the covered-outright arm above): Savings is the
            # account's whole AnnualCost, so this claims the whole PAID stack. The free-SKU
            # early exit at :21 stays unstamped -- it books 0 and claims nothing.
            if ($rec.Savings -gt 0) { $rec.Metadata['FlaggedSkus'] = [string[]](Get-PaidSkuStack -Ctx $ctx -Tenant $tenant) }
        }
        return $rec
    }
}
