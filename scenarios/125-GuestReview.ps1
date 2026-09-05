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
        # SHARED_MAILBOX (round-7 review): 020-SharedMailbox owns the mailbox seat and runs
        # first, at Priority 20. Where it BOOKS -- its Tier-1 safe-removal arm, or its Tier-2
        # arm that nets a standalone MDO P1 out of the same licence -- the question of what to
        # do with that seat's licence is already priced, and a guest whole-account card beside
        # it is a second figure for one action. Measured on a guest shared mailbox holding
        # Microsoft 365 F1 in Defender scope: 020's netted 12.00 beside a Tier-1 32.76 on a
        # 32.76 stack. 185-BundleConsolidation, 215-WindowsLicenseWaste and
        # 256-ExoOnlyDowngrade already stand down on this tag for the same reason.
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
        # Appended to the arms that take the whole stack away, and -- since the round-5 review
        # -- CONDITIONALLY to the netted arm's no-replacement fork, which also leaves nothing
        # on the seat. The SWAP fork stays excluded: it keeps a cheaper licence there, so the
        # warning would be false. The fork's gate lives at the fork (the residual has to HOST
        # the files, and OneDrive has to hold something), because a blanket append would warn
        # about content a Windows OS subscription never held.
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
            $guestSkuData125 = if ($tenant -is [System.Collections.IDictionary] -and $tenant.Contains('SkuData')) { $tenant['SkuData'] } else { $null }
            # HOISTED (round-7 review): the bundle-row table was declared inside the
            # no-replacement fork below, and this round needs it above too -- the residual's
            # own capability question reads it. One copy, read the same way in both places:
            # the HELD spelling's row first, the canonical base's only when the held spelling
            # has no row of its own (the PR #153 rule).
            $guestSiRows125 = if ($null -ne $guestSkuData125 -and $guestSkuData125.ContainsKey('SuiteIncludes')) { $guestSkuData125['SuiteIncludes'] } else { $null }
            # THE SECOND SOURCE FOR A CAPABILITY QUESTION (round-7 review, R7-1 and R7-5).
            #
            # $_hasEntraP1Plus / $_hasMdoP1Plus come from Merge-UserCapabilities, which returns a
            # FULLY POPULATED hashtable whose defaults are EntraIdTier 'Free' and MdoP1 $false --
            # so a spelling with no planCapabilities entry and no alias reads there exactly like
            # one the catalogue positively says carries neither. That two-state read is safe
            # wherever it only SUPPRESSES a leg (master's own leg conditions, whose own
            # correctness is the filed R5-11 item): an absent profile prices the replacement and
            # LOWERS the figure. It is not safe where the answer RAISES one, or becomes a claim
            # printed on the card.
            #
            # MEASURED: a guest on Microsoft 365 F1 plus Microsoft 365 Security and Compliance
            # for Frontline Workers, no mailbox, in Defender for Office 365 scope. That add-on's
            # bundle row carries ATP_ENTERPRISE and it has NO capability profile at all, so the
            # Defender need read as unsupplied, the per-need shortcut fired, and the card booked
            # the whole 212.76 at Tier 1 while telling the reader the licences held on the
            # account do not supply Defender coverage. Its sibling Microsoft 365 Defender Suite
            # for Frontline Workers -- same shape, same seat, but WITH a profile whose MdoP1 is
            # true -- was correct throughout. The missing profile was the whole difference.
            #
            # So both questions below read bundle evidence as well, through the DISABLED-PLAN-
            # AWARE ctx.EffectiveSkuSet (the 080 RC5 / 050 BF-120 / 190 idiom): a service plan
            # the tenant has switched off inside a suite is never re-admitted by it. A null set
            # -- a fixture that never built one -- is treated as "no objection" rather than as a
            # negative, so an absent set cannot be what raises a figure either.
            $guestEffSet125 = $ctx.EffectiveSkuSet
            $guestStackHasEntraP1Token125 = ($null -ne $guestEffSet125) -and
                ($guestEffSet125.Contains('AAD_PREMIUM') -or $guestEffSet125.Contains('AAD_PREMIUM_P2'))
            $guestStackHasMdoToken125 = ($null -ne $guestEffSet125) -and $guestEffSet125.Contains('ATP_ENTERPRISE')
            $replacedSkus125 = @($ctx.SkuList | Where-Object { $_ -notin $guestClaimedSkus })
            $guestPaidStack125 = Get-PaidSkuStack -Ctx $ctx -Tenant $tenant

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
            # CalendarOnly, an enumerated bundle row with no Exchange plan, or a standalone
            # Windows licence. Any 'Yes' or any 'Unknown' KEEPS it, because unknown is never
            # what raises a saving (the repo rule).
            #
            # THE UNDETERMINED CLASS IS THE REAL RESIDUAL, named rather than left for the next
            # reader to find. 558 of the 659 spellings the catalogue names or prices carry neither
            # an ExchangeTier nor a bundle row of their own (557 of the 658 it names -- the one
            # spelling in the wider basis is priced but unnamed), and real mailbox-bearing products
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

            # WHAT THE RESIDUAL ITSELF SUPPLIES (round-7 review, R7-5) -- the Exchange question
            # above, asked of the other two axes.
            #
            # Merge-UserCapabilities over the licences THIS card hands back, not over the whole
            # stack: $_hasEntraP1Plus and $_hasMdoP1Plus are whole-stack reads and cannot answer
            # "does the part being removed carry it". Plus the same bundle evidence the
            # whole-stack question gets from ctx.EffectiveSkuSet, so a residual whose own row
            # carries AAD_PREMIUM / AAD_PREMIUM_P2 / ATP_ENTERPRISE -- or which IS that
            # partnumber -- supplies the capability even where the catalogue has no profile for
            # the spelling, and a plan the tenant disabled inside it still does not.
            $residualCaps125 = if ($replacedPaidSkus125.Count -gt 0) { Merge-UserCapabilities -SkuList ([string[]]$replacedPaidSkus125) } else { $null }
            $residualSuppliesP1125 = $false
            $residualSuppliesMdo125 = $false
            if ($null -ne $residualCaps125) {
                if ($residualCaps125['EntraIdTier'] -in @('P1', 'P2')) { $residualSuppliesP1125 = $true }
                if (($residualCaps125['MdoP1'] -eq $true) -or ($residualCaps125['MdoP2'] -eq $true)) { $residualSuppliesMdo125 = $true }
            }
            foreach ($_rSku in $replacedPaidSkus125) {
                $_rClean = ($_rSku -replace '[\u200B\uFEFF]', '').Trim()
                if (-not $_rClean) { continue }
                $_rTokens = [System.Collections.Generic.List[string]]::new()
                [void]$_rTokens.Add($_rClean)
                if ($null -ne $guestSiRows125) {
                    $_rRow = $null
                    if ($guestSiRows125.ContainsKey($_rClean)) { $_rRow = @($guestSiRows125[$_rClean]) }
                    else {
                        $_rCanon = Resolve-SkuCanonicalBase -Sku $_rClean -SkuData $guestSkuData125
                        if ($_rCanon -and $_rCanon -ne $_rClean -and $guestSiRows125.ContainsKey($_rCanon)) { $_rRow = @($guestSiRows125[$_rCanon]) }
                    }
                    if ($null -ne $_rRow) { foreach ($_rEntry in $_rRow) { if ($_rEntry) { [void]$_rTokens.Add([string]$_rEntry) } } }
                }
                foreach ($_rTok in $_rTokens) {
                    if (($null -ne $guestEffSet125) -and (-not $guestEffSet125.Contains($_rTok))) { continue }
                    if ($_rTok -ieq 'AAD_PREMIUM' -or $_rTok -ieq 'AAD_PREMIUM_P2') { $residualSuppliesP1125 = $true }
                    if ($_rTok -ieq 'ATP_ENTERPRISE') { $residualSuppliesMdo125 = $true }
                }
            }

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
            # So the ARM is selected here, from the whole view; the PRICES inside the netted arm
            # keep coming from the residual view.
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
            # The CA and MDO axes are master's own leg conditions verbatim, read over the whole
            # stack -- the `-not $_hasEntraP1Plus` / `-not $_hasMdoP1Plus` suppression included,
            # whose own correctness is a separate filed question and deliberately not touched here.
            $wholeViewExchangeLeg125 = $hasMailbox -and $wholeStackMayGrantMailbox125
            $wholeViewCaLeg125       = $hasCA -and -not $b2bGuestsCovered -and -not $_hasEntraP1Plus
            $wholeViewMdoLeg125      = $hasMDO -and -not $_hasMdoP1Plus
            $wholeViewLegs125 = 0
            if ($wholeViewExchangeLeg125) { $wholeViewLegs125++ }
            if ($wholeViewCaLeg125)       { $wholeViewLegs125++ }
            if ($wholeViewMdoLeg125)      { $wholeViewLegs125++ }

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
            # leg does not belong on a residual THAT SUPPLIES NOTHING:
            #   1. ATTRIBUTION. The netted figure is the part of the stack no other card
            #      claimed. An alternative stack priced for the WHOLE account's dependencies
            #      is not a replacement for that part -- exactly the argument that gates the
            #      mailbox leg above.
            #   2. DOUBLE-COUNTING, and only for the CA leg (round-5 review; the first draft
            #      claimed both). 110-ComplianceGaps books the same Entra ID P1 on the same
            #      seat as a ComplianceCost -- its CA gap at 110:129 does not exclude guests,
            #      and cc=76.92 was measured beside this very card. Its MDO gap DOES exclude
            #      them: 110:152 ends `-and -not $ctx.IsGuest`, because a B2B guest has no
            #      home-tenant mailbox for Defender to protect. So for MDO the fact is stated
            #      here or nowhere, and this argument does not carry that leg.
            #
            # WHICH LEAVES ATTRIBUTION CARRYING BOTH, on its own. Taken alone, double-counting
            # would argue for dropping the legs from the whole-account arm too, where 110 books
            # the same P1 just as readily; (1) is what separates the arms, and it is a statement
            # about what the removal takes away rather than about who else priced it.
            #
            # ROUND 6 MOVED THAT SEAT AGAIN, so the 176.64 above is history rather than the
            # figure to expect: with the arm now selected from the whole view, an Office 365 E3
            # plus Windows guest in CA scope with no mailbox has no whole-view dependency at all
            # -- nothing on the seat carries Entra ID P1 -- so it takes the covered-outright arm
            # and books the account, 414.12.
            #
            # AND ROUND 7 KEPT THE ARGUMENT WHILE REPLACING THE TEST, because "is there a prior
            # claim at all" is not the question attribution asks. Attribution asks whether the
            # licences THIS card hands back are what supply the capability -- and on a claimed
            # seat they sometimes are, which this gate could not see. The flag below now selects
            # WHICH question the legs ask rather than switching them off (the leg conditions
            # carry the reasoning and the measured seat); on an unclaimed seat this card hands
            # back the whole stack, so the whole-stack question IS the attribution question, and
            # master's conditions are kept verbatim there.
            $guestWholeAccountSwap125 = ($priorClaimedCost -le 0)

            # A REMOVAL ALREADY CLAIMED IS NOT A SECOND FINDING -- the routing fact the
            # covered-outright arm below reads INSTEAD OF $priorClaimedCost. A Tier-1 prior
            # that books euros is a full-cost removal by this repo's own convention, and the
            # action it recommends is the one that arm would recommend; a Tier-2 prior is a
            # swap or downgrade that leaves a cheaper licence on the seat, beside which a
            # whole-account removal is still a separate, larger finding. The reasoning, the
            # measured chain and what the round-4 gate cost are all at that arm.
            #
            # EVERY TIER-1 PRODUCER THAT CAN REACH A GUEST BEFORE THIS CARD IS A WHOLE-STACK
            # REMOVAL, which is what makes reading the flag as "these licences are already being
            # removed" sound: 020-SharedMailbox's safe-removal arm, 030-NeverSignedIn and
            # 040-Dormant's removal arms all stamp Get-PaidSkuStack, and 091's Tier-1 arm fires
            # only when the standalone Teams licence is the sole paid SKU on the seat (it demotes
            # to Tier 2 the moment another paid licence is held). 010 cannot reach here at all --
            # 125 returns on Test-DisabledForRemoval above -- and 050-NoActivity returns outright
            # on IsGuest (050:38). That last exit also closes the Tier-1 hatch landmine: the only
            # producer of Metadata.NoActRightsizeSave is 050, so no partial-figure Tier-1 carrier
            # can precede this card on a guest and be read here as a full-cost removal.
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

            # A SWAP NEEDS SOMETHING TO SWAP, AND THE QUESTION IS PER NEED (round-5 review, the
            # Windows-only CA seat; round-6 review, the per-need correction).
            #
            # Even on an unclaimed seat the proposal could be incoherent. A guest whose entire
            # stack is a Windows OS subscription, holding a mailbox that stack does not license
            # and a Conditional Access policy in scope, was offered "replace this with Entra ID
            # P1": two unrelated products set against each other, 6.24 booked against an 83.16
            # licence, and -- because 215 stands down on any booked GUEST_REVIEW -- 215's correct
            # 83.16 reclaim displaced. The reviewer counted 40 stack/shape combinations where this
            # card booked BELOW the consumer it suppresses.
            #
            # The replacement-stack proposal only makes sense when the licences being replaced
            # SUPPLIED at least one capability the account needs. When they supplied none, the
            # dependencies are not this removal's doing at all: the licence is simply removable
            # (the covered-outright arm below), and the Entra ID P1 or MDO P1 those policies
            # require is a separate purchase rather than a replacement for it.
            #
            # PER NEED, NOT PER STACK -- the round-6 correction. The round-5 form asked one question
            # of the whole stack and then AND-ed a single mailbox-determinacy term onto the answer,
            # so an axis that was not even in play could veto it. Measured: a guest on Microsoft 365
            # E3 EEA (no Teams) + Windows 10/11 Enterprise E3, in Conditional Access scope, with NO
            # MAILBOX. Nothing on that seat supplies Entra ID P1, so the CA need is unsupplied on its
            # own axis -- but the suite is one the catalogue cannot classify for MAILBOXES, an axis
            # this account does not use at all, and that undetermined mailbox answer vetoed the whole
            # shortcut. The card came out proposing to replace a Windows OS subscription with Entra
            # ID P1 at 6.24/yr, and 215's correct 83.16 reclaim stood down behind it.
            #
            # So each need PRESENT on the account is judged on its OWN axis, and the shortcut fires
            # only when every one of them is unsupplied:
            #   * MAILBOX (only when the account has one): every paid licence on the seat is a
            #     DETERMINED 'No'. Unknown keeps the need alive exactly as it keeps the leg --
            #     unknown never raises a figure.
            #   * CONDITIONAL ACCESS (only when a policy is in scope AND the tenant's B2B guest
            #     entitlement does not already answer it): no held licence carries Entra ID P1.
            #   * DEFENDER FOR OFFICE 365 (only when a policy covers the account): no held licence
            #     carries MDO P1.
            #
            # AND THE DETERMINACY TERM STAYS, restricted to the licences that carry the figure.
            #
            # Round 5 kept a single `$replacedAllDeterminedNo125` conjunct on the whole answer, and
            # that is the term that made an irrelevant axis able to veto. It is NOT dropped here,
            # because it is also what keeps a measured, PARKED decision intact: on a guest with no
            # mailbox, in Conditional Access scope, holding a PRICED suite the catalogue cannot
            # classify, "replace this suite with Entra ID P1" is a coherent, larger proposal, and
            # skipping the legs there turned 456 sweep seats into whole-account removals
            # (+EUR 36,717). That is the legs question the round-5 plan PARKED as its R5-3/R5-11
            # items, and it is not settled here by a side effect -- its control It still pins
            # ENTERPRISEWITHSCAL at 199.08.
            #
            # What changes is its SCOPE: the shortcut RAISES a figure, and the figure is built from
            # the licences that cost something. An UNPRICED licence contributes nothing to it, so an
            # unclassifiable spelling with no price row cannot make the raise unsafe -- whereas a
            # PRICED one the catalogue cannot classify is exactly the parked case. That is the whole
            # distance between the two seats: on the R6-3 seat the priced part is a standalone
            # Windows subscription, determined to supply nothing, while the unclassifiable suite the
            # EEA spelling names is unpriced and carries none of the 83.16 the card books.
            #
            # The .Count guard carries the same meaning it does above: a fully-claimed seat has no
            # priced licence left to reason about, so it is not evidence and the shortcut does not
            # fire. That is what sends a fully-claimed stack with a live whole-view leg to the netted
            # arm and its zero, which is master's own figure there.
            #
            # KNOWN RESIDUAL, named rather than left: on such a seat the coverage sentence below
            # still says the dependency is "not supplied by the licenses held on it" while an
            # unclassifiable licence is held. That claim reads $_hasEntraP1Plus, which is the basis
            # every branch of this file (and master) uses for the same statement, and closing it is
            # the same catalogue question as the mailbox axis above.
            $guestPricedReplacedSkus125 = @($replacedPaidSkus125 | Where-Object { (Get-SkuMonthlyPrice $_) -gt 0 })
            $guestPricedReplacedDeterminedNo125 = $guestPricedReplacedSkus125.Count -gt 0 -and
                @($guestPricedReplacedSkus125 | Where-Object {
                    (Get-SkuMailboxGrant -Sku $_ -SkuData $guestSkuData125) -ne 'No' }).Count -eq 0
            # AND THE SAME SET, ASKED ONLY WHETHER THE CATALOGUE ANSWERS AT ALL (round-7 review).
            #
            # The term above is what the determinacy rule needs on an account that HAS a mailbox:
            # every priced licence being handed back must be a determined 'No', because any 'Yes'
            # might be the one licensing it. On an account with NO mailbox the same test still
            # vetoed the shortcut for a determined 'Yes' -- and a determined 'Yes' there is a
            # licence the catalogue positively answers for, about an axis the account does not use.
            # Measured: mailbox-less guests in policy scope holding a standalone Exchange plan
            # beside a Windows licence (Kiosk, Plan 1, Plan 2 and the Archiving add-on) had the
            # shortcut held off and the card proposed replacing an OS subscription plus an unused
            # Exchange plan with Entra ID P1 -- 103.92 booked as 27.00, 165.96 as 89.04 -- while
            # 215-WindowsLicenseWaste stood down behind the smaller figure.
            #
            # UNKNOWN STILL VETOES, in both readings, and that is the whole distance between this
            # and simply dropping the term on a mailbox-less seat: the PRICED-and-unclassifiable
            # suite is the parked R5-3/R5-11 case, whose control It pins ENTERPRISEWITHSCAL at
            # 199.08, and dropping the term outright would reopen it. So the rule is: the priced
            # licences this card hands back must be CLASSIFIED -- the catalogue answers for every
            # one of them -- and, only where the account actually has a mailbox, none of them may
            # be what licenses it.
            $guestPricedReplacedClassified125 = $guestPricedReplacedSkus125.Count -gt 0 -and
                @($guestPricedReplacedSkus125 | Where-Object {
                    (Get-SkuMailboxGrant -Sku $_ -SkuData $guestSkuData125) -eq 'Unknown' }).Count -eq 0
            $guestReplacedClassifiedForNeed125 = if ($hasMailbox) { $guestPricedReplacedDeterminedNo125 } else { $guestPricedReplacedClassified125 }
            $guestNeedUnsupplied125 = [System.Collections.Generic.List[bool]]::new()
            if ($hasMailbox)                        { [void]$guestNeedUnsupplied125.Add([bool]$wholePaidAllDeterminedNo125) }
            if ($hasCA -and -not $b2bGuestsCovered) { [void]$guestNeedUnsupplied125.Add([bool](-not ($_hasEntraP1Plus -or $guestStackHasEntraP1Token125))) }
            if ($hasMDO)                            { [void]$guestNeedUnsupplied125.Add([bool](-not ($_hasMdoP1Plus -or $guestStackHasMdoToken125))) }
            # An EMPTY need list is not a shortcut either. It means the only dependency on the
            # account is one the tenant's B2B guest entitlement already answers, which is the third
            # reading of the coverage sentence below and not this one.
            #
            # MEASURED NON-DISCRIMINATING, said plainly rather than left implying it carries
            # weight (round-7 review, the twin of the note on $wholePaidAllDeterminedNo125's own
            # .Count guard above). Dropping this `.Count -gt 0` changes no outcome anywhere:
            # an empty need list means no mailbox, no Conditional Access policy the tenant's B2B
            # entitlement has not already answered, and no Defender scope -- which is exactly
            # $wholeViewLegs125 -eq 0, the arm selector's other disjunct, so the seat reaches the
            # same arm either way; the legs it would switch off have all already failed their own
            # conditions; and the coverage sentence is selected from $guestUnsuppliedParts125,
            # never from this flag. Kept as the explicit statement of intent, the posture this
            # repo takes with 125's Max floor and 232's Step-Up gate.
            $guestSkipComplianceLegs125 = $guestNeedUnsupplied125.Count -gt 0 -and
                @($guestNeedUnsupplied125 | Where-Object { -not $_ }).Count -eq 0 -and
                $guestReplacedClassifiedForNeed125

            # DOES THE REMOVAL TAKE THE CAPABILITY AWAY? (round-7 review, R7-5 -- and this is
            # the question $guestWholeAccountSwap125 was standing in for.)
            #
            # The gate used to be "no prior claim at all", which is not the same question. On a
            # CLAIMED seat it turned both legs structurally OFF, so a residual that IS the
            # supplier was handed back with no replacement priced, and the fork below then told
            # the reader that none of the account's dependencies came from it. Measured: a guest
            # on Office 365 E3 plus Enterprise Mobility + Security E3 with a Conditional Access
            # policy in scope. 090 claims the suite; the residual is EMS, which is the Entra ID
            # P1 supplier on that seat (Office 365 E3 bundles none -- the premise
            # Get-StandaloneEntraP1Note rests on). The card booked the whole 131.04 residual,
            # dropped the "(requires Entra ID P1)" suffix from its own note because the stack
            # does hold P1, and two sentences later denied that the residual supplied anything.
            # 88 seats across the adversarial sweep, none of them on master.
            #
            # So each leg now asks its own axis positively, and the two arms ask DIFFERENT
            # questions because they are different questions:
            #
            #   * UNCLAIMED ($priorClaimedCost -le 0): this card hands back the whole stack, so
            #     "does the removal take it away" is exactly master's own "does the stack supply
            #     it" -- kept verbatim, the -not $_hasEntraP1Plus / -not $_hasMdoP1Plus
            #     suppression included, whose own correctness is the filed R5-11 item and is not
            #     settled here.
            #   * CLAIMED: the question is about the RESIDUAL, and $_hasEntraP1Plus cannot answer
            #     it -- it is a whole-stack read that INCLUDES the claimed part, which is why the
            #     EMS seat's leg was suppressed by the very licence being removed. A positive
            #     supply test on the residual replaces it.
            #
            # A leg is still never priced against a residual that supplies nothing: on the
            # round-6 Windows-residual seats (Office 365 E3 + Windows, 090 claiming the suite)
            # the residual carries neither capability, both legs stay off, and the 6.24 those
            # legs once produced against an 83.16 OS subscription cannot come back.
            $guestCaNeedsReplacement125  = if ($guestWholeAccountSwap125) { -not $_hasEntraP1Plus } else { $residualSuppliesP1125 }
            $guestMdoNeedsReplacement125 = if ($guestWholeAccountSwap125) { -not $_hasMdoP1Plus }   else { $residualSuppliesMdo125 }

            if ($hasCA -and -not $b2bGuestsCovered -and $guestCaNeedsReplacement125 -and -not $guestSkipComplianceLegs125) {
                $p1Price = Get-SkuMonthlyPrice "AAD_PREMIUM"
                $altMonthly += $p1Price
                [void]$altParts.Add("Entra ID P1 ($E$($p1Price.ToString('N2'))/mo)")
                if ($p1Price -le 0) { [void]$unpricedLegs.Add('Entra ID P1') }
            }
            if ($hasMDO -and $guestMdoNeedsReplacement125 -and -not $guestSkipComplianceLegs125) {
                $mdoPrice = Get-SkuMonthlyPrice "ATP_ENTERPRISE"
                $altMonthly += $mdoPrice
                [void]$altParts.Add("MDO P1 ($E$($mdoPrice.ToString('N2'))/mo)")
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
            if ($hasMailbox -and $wholeStackMayGrantMailbox125 -and $replacedMayGrantMailbox125) {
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

            # ARM SELECTION, FROM THE WHOLE VIEW -- the round-6 contract, stated once, here.
            #
            # COVERED OUTRIGHT (Tier 1, the account's whole cost) when the account has no dependency
            # that a licence on this seat is answering: either every need present is unsupplied by
            # the stack ($guestSkipComplianceLegs125, the shortcut above), or the whole view finds no
            # leg to price at all. In both cases nothing is being bought in exchange, so the card is
            # a removal rather than a swap and $savings is the account's own AnnualCost.
            #
            # NETTED (Tier 2) otherwise, whenever the residual still leaves something to book: the
            # whole view found a real dependency, so this is a swap, and its PRICES come from the
            # residual (BF-101). Its own sub-forks are at that arm.
            #
            # TWO GATES SIT ON THE COVERED-OUTRIGHT ARM, and neither is about the size of a prior
            # claim. `$savings -gt 0` is master's own (a card that books nothing belongs on the
            # Savings-0 arm), and `-not $guestRemovalClaimed125` keeps the arm off a seat whose
            # licences a Tier-1 prior is ALREADY removing at full cost -- the reasoning is at that
            # arm. A seat that fails either falls through to the netted arm or to the Savings-0 arm,
            # exactly as it did before.
            #
            # AND A THIRD, which round 7 made load-bearing: NOTHING WAS PRICED. This arm's whole
            # premise is that there is nothing to buy in exchange -- its Tier-1 stamp and its
            # $savings both assume an empty replacement stack, and OutputWriter's D5 rule assumes
            # a Tier-1 card is the whole account. The two views can now disagree about that: the
            # ARM is chosen from the whole view, where a capability the stack supplies raises no
            # leg, while the PRICES come from the residual view, where the same capability being
            # supplied BY THE PART BEING REMOVED raises one. Measured on the round-7 head before
            # this term: a mailbox-less guest on Office 365 E3 + Enterprise Mobility + Security E3
            # in Conditional Access scope, suite claimed by 090 -- the whole view found no leg (the
            # stack does carry Entra ID P1), the residual view priced the P1 that leaving EMS
            # behind would cost, and the card booked 385.08 at Tier 1 on a 462.00 account. 84 such
            # seats.
            #
            # A seat that priced something is a SWAP, so it belongs on the netted arm, and that is
            # where this term sends it -- at the same figure the claimed EMS seat with a mailbox
            # already reaches. Before round 7 the term was non-discriminating (mutation-probed:
            # both legs were gated on there being no claim at all, and the Exchange leg cannot
            # fire when the whole view found no Exchange dependency), which is why it was not
            # needed until the residual view gained legs of its own.
            $guestArmCoveredOutright125 = ($guestSkipComplianceLegs125 -or $wholeViewLegs125 -eq 0) -and
                                          $altParts.Count -eq 0 -and
                                          $savings -gt 0 -and -not $guestRemovalClaimed125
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
            } elseif ($nettedSavings -gt 0 -and -not $guestArmCoveredOutright125) {
                # BF-101: the discriminator and the booked figure both read $nettedSavings.
                # The Tier-1 branch below deliberately keeps the un-netted $savings -- see the
                # note there.
                #
                # ROUTING (round-6 review). This arm no longer reads $altParts or
                # $priorClaimedCost at all: it is reached whenever the WHOLE view found a real
                # dependency -- so the seat genuinely is a swap -- and the residual still
                # leaves something to book. Both of the round-4 terms are gone with the whole-view
                # rule that replaced them, `$altParts.Count -gt 0` because a claimed seat can
                # reach this point with an EMPTY replacement stack (nothing left to buy, only a
                # residual licence to remove -- the fork below), and `-or $priorClaimedCost -gt 0`
                # because the size of a prior claim never decided which arm was truthful.
                #
                # WHAT THAT SECOND TERM COST, since it is the round-5 defect this replaces: it
                # captured seats with NO whole-view dependency at all and booked them at the
                # residual's value. A guest on Microsoft 365 E3 + Windows 10/11 Enterprise E3 in
                # Conditional Access scope, no mailbox, suite claimed by 090, came out at EUR
                # 122.04 where the whole-account removal the seat actually warrants is EUR 559.20.
                # Booking the larger figure is not a double count: Tier 1 REPLACES the row's
                # Tier<=2 sum rather than adding to it, so 090's claim is already absorbed by the
                # replace, and the account's own AnnualCost is the correct ceiling.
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
                    # nothing, so calling it removable would be noise. THE ROUND-4 FALLBACK IS
                    # GONE (round-5 review): `if the paid list is empty, use the whole replaced
                    # list` fell back to a list that can itself be empty -- reproduced with a
                    # duplicated SkuList entry, which renders "supplied by , so" -- so the
                    # guard now keys on the RESULT and an unnameable residual takes the plain
                    # sentence below instead. The money is unaffected either way; only the
                    # subject of the sentence changes.
                    #
                    # Sentence ORDER mirrors the swap sibling above -- money, then the netting
                    # disclosure, then the Power Platform caveat -- deliberately, and NOT the
                    # money-last chip form. $guestNettedNote says "The figure above excludes
                    # ...", and the dashboards render an extracted amount as a badge BELOW the
                    # whole body (M365-Heatmap.ps1:3260-3272), so a chipping money sentence
                    # would leave that disclosure pointing the wrong way. Neither dependency
                    # arm in this file chips today, for the same reason.
                    $guestResidualSkus125 = @($replacedSkus125 | Where-Object { $_ -in $guestPaidStack125 })
                    $guestResidualNames125 = ($guestResidualSkus125 | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join '; '
                    $guestResidualPlural125 = if ($guestResidualSkus125.Count -eq 1) { "that license" } else { "those licenses" }
                    # WHAT THIS SENTENCE CLAIMS, AND WHY IT IS NOW TRUE BY CONSTRUCTION (round-7
                    # review). Before this round the claim was tested on the mailbox axis alone:
                    # the Conditional Access and Defender legs were gated on there being no prior
                    # claim at all, so on a CLAIMED seat -- the only seat this fork can occur on
                    # with a residual to name -- they were structurally off and neither axis was
                    # ever asked. The card then denied a supply it had not tested.
                    #
                    # Each entry below is the SAME predicate that opens the corresponding leg
                    # above -- character for character, the compliance pair's
                    # `-not $guestSkipComplianceLegs125` conjunct included -- so a need the
                    # residual supplies puts a component in $altParts and the seat takes the SWAP
                    # fork instead of this one. The list is therefore empty on every reachable
                    # path; it is built anyway, and the sentence is selected from it, so that an
                    # edit which breaks that correspondence makes the card state what it can
                    # prove rather than assert the opposite.
                    #
                    # THE CONJUNCT IS NOT DECORATION (local review). Without it these two entries
                    # were a WIDER predicate than the legs they mirror, so a seat that reached
                    # this fork with the per-need shortcut set would have named a dependency as
                    # supplied while the card priced nothing to replace it -- the contradiction
                    # this list exists to prevent, reintroduced by the list itself. That state is
                    # unreachable today (with the shortcut set, $savings is the whole account and
                    # only an already-claimed Tier-1 removal can keep the seat off the
                    # whole-account arm -- and every such producer stamps the whole paid stack,
                    # which empties the residual and routes past this fork), but the mirror must
                    # not depend on that argument holding.
                    $guestResidualSupplies125 = [System.Collections.Generic.List[string]]::new()
                    if ($hasMailbox -and $wholeStackMayGrantMailbox125 -and $replacedMayGrantMailbox125) { [void]$guestResidualSupplies125.Add("a mailbox") }
                    if ($hasCA -and -not $b2bGuestsCovered -and $guestCaNeedsReplacement125 -and -not $guestSkipComplianceLegs125) { [void]$guestResidualSupplies125.Add("Conditional Access policy scope") }
                    if ($hasMDO -and $guestMdoNeedsReplacement125 -and -not $guestSkipComplianceLegs125) { [void]$guestResidualSupplies125.Add("Defender for Office 365 policy scope") }
                    $guestForkClause125 = if ($guestResidualSupplies125.Count -gt 0 -and $guestResidualNames125) {
                        # CAPITALISED LEAD, like every sibling sentence in this file: the
                        # dashboards split a card into bullets on a terminal period followed by
                        # a capital, so a lowercase-initial sentence is glued onto the previous
                        # bullet instead of rendering as its own (the PR #107 class).
                        "The dependencies detected on this account ($($guestResidualSupplies125 -join '; ')) are supplied by $guestResidualNames125, so a replacement would be needed before $guestResidualPlural125 could be removed."
                    } elseif ($guestResidualSupplies125.Count -gt 0) {
                        "Some of the dependencies detected on this account are supplied by the licenses left on it, so a replacement would be needed before they could be removed."
                    } elseif ($guestResidualNames125) {
                        "None of the dependencies detected on this account are supplied by $guestResidualNames125, so review whether $guestResidualPlural125 can be removed outright rather than replaced."
                    } else {
                        "None of the dependencies detected on this account are supplied by the licenses left on it, so review whether they can be removed outright rather than replaced."
                    }

                    # DATA AT PURGE RISK ON THE ARM THAT REMOVES OUTRIGHT (round-5 review).
                    #
                    # F7 withholds the warning from the swap sibling because a swap leaves a
                    # cheaper licence on the seat. This arm leaves NOTHING: it asks whether the
                    # residual can go outright. On the seat the reviewer measured -- a guest
                    # whose suite an earlier card had claimed, holding a residual that licenses
                    # a 5 GB OneDrive -- the residual was booked with no warning at all that
                    # the content dies with the licence.
                    #
                    # GATED, never blanket: a false warning on the dominant Windows-residual
                    # shape (an OS subscription hosts no user content) is the thing to avoid.
                    # So the warning needs the residual to actually HOST the files -- the
                    # partnumber is itself a SharePoint/OneDrive plan, or its bundle row carries
                    # such a plan (235-OneDriveKioskWaste's token idiom, the held row first and
                    # the canonical only when the held spelling has no row of its own) -- AND
                    # OneDrive to actually hold something.
                    #
                    # THE MAILBOX HALF NEEDS NO TERM, and the reason is structural rather than
                    # lucky: a replaced licence that grants or MAY grant a mailbox keeps the
                    # Exchange leg, which sends the seat to the swap sibling above. This arm
                    # therefore only ever sees a residual DETERMINED not to license a mailbox.
                    # $guestSiRows125 is the hoisted copy near the top of this branch (round-7
                    # review) -- one bundle-row table, read the same way here and by the
                    # residual's capability question above.
                    $guestResidualHostsFiles125 = $false
                    foreach ($_hSku in $replacedPaidSkus125) {
                        $_hClean = ($_hSku -replace '[\u200B\uFEFF]', '').Trim()
                        if ($_hClean -match '(?i)^(SHAREPOINT|ONEDRIVE)') { $guestResidualHostsFiles125 = $true; break }
                        if ($null -eq $guestSiRows125) { continue }
                        $_hRow = $null
                        if ($guestSiRows125.ContainsKey($_hClean)) { $_hRow = @($guestSiRows125[$_hClean]) }
                        else {
                            $_hCanon = Resolve-SkuCanonicalBase -Sku $_hClean -SkuData $guestSkuData125
                            if ($_hCanon -and $_hCanon -ne $_hClean -and $guestSiRows125.ContainsKey($_hCanon)) { $_hRow = @($guestSiRows125[$_hCanon]) }
                        }
                        if ($null -eq $_hRow) { continue }
                        if (@($_hRow | Where-Object { $_ -match '(?i)^(SHAREPOINT|ONEDRIVE)' }).Count -gt 0) { $guestResidualHostsFiles125 = $true; break }
                    }
                    $guestForkDataNote125 = if ($guestResidualHostsFiles125 -and $null -ne $ctx.ODStorageMB -and $ctx.ODStorageMB -gt 0) { $guestDataAtRiskNote } else { "" }

                    $rec.Text = "External/guest user holding a paid license ($E$($currentMonthly.ToString('N2'))/mo, $E$($ctx.AnnualCost.ToString('N2'))/yr).$contextStr" +
                        "B2B guests can access shared Teams and SharePoint resources via their home tenant license. " +
                        "$guestForkClause125 " +
                        "Potential savings: $E$($nettedSavings.ToString('N2'))/yr.$guestNettedNote " +
                        "Note: verify the guest does not actively use Power Platform services (Power Apps, Power Automate) -- these are not visible in usage reports and may require the current license." + $guestDepUnmeasuredNote + $guestForkDataNote125
                }
                $rec.Savings = $nettedSavings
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
                if ($hasCA -and -not $b2bGuestsCovered -and -not $_hasEntraP1Plus) { [void]$guestUnsuppliedParts125.Add("Conditional Access policy scope") }
                if ($hasMDO -and -not $_hasMdoP1Plus) { [void]$guestUnsuppliedParts125.Add("Defender for Office 365 policy scope") }
                # WHAT THE LICENCE BEING REMOVED IS ITSELF SUPPLYING.
                $guestFromStackNeeds125 = [System.Collections.Generic.List[string]]::new()
                if ($hasCA -and -not $b2bGuestsCovered -and $_hasEntraP1Plus) { [void]$guestFromStackNeeds125.Add("Entra ID P1") }
                if ($hasMDO -and $_hasMdoP1Plus) { [void]$guestFromStackNeeds125.Add("MDO P1") }
                # THE COVERAGE CLAIM HAS THREE READINGS, and the original sentence made only
                # one of them: "covered without this license (B2B coverage or existing
                # entitlements)".
                #
                #  (1) NOT SUPPLIED AT ALL (round-5 review, R5-8's Windows-only seat). The
                #      account has a dependency and nothing it holds answers it -- a mailbox no
                #      held licence licenses, a Conditional Access policy with no Entra ID P1
                #      anywhere on the seat. Saying it "appears to be covered" is simply false
                #      there, and the licensing those policies need is a separate purchase
                #      rather than a replacement for the licence being removed.
                #  (2) SUPPLIED BY THE LICENCE BEING REMOVED (round-5 review, the filed R5-11
                #      item). $_hasEntraP1Plus / $_hasMdoP1Plus are computed over the WHOLE held
                #      stack, this licence included, so on an E3/E5 guest the suppression that
                #      empties the replacement stack comes from inside the very licence the card
                #      proposes to hand back. Calling that an "existing entitlement" is exactly
                #      backwards. The FIGURE is deliberately untouched (R5-11 is filed with its
                #      three candidate figures, not decided here); only the claim is corrected.
                #  (3) GENUINELY COVERED WITHOUT IT -- tenant B2B guest entitlement, or a
                #      co-held entitlement that survives. The original sentence, unchanged.
                #
                # READINGS (1) AND (2) ARE NOT ALTERNATIVES, which is what the round-5 form got wrong
                # twice over (round-6 review).
                #
                #  * The selector used to require $guestSkipComplianceLegs125 before it would state (1).
                #    That flag needs EVERY need unsupplied, but this arm is also reached by the whole
                #    view finding no leg to price -- so a seat with a genuinely unsupplied need could
                #    fall through and render (3), telling the reader the dependency "appears to be
                #    covered" on a row where the licensing-compliance assessment prices the very gap.
                #    The list itself is now the gate: if there is an unsupplied need, it is named.
                #  * (2) was built from $guestFromStackNeeds125 alone, so on a seat needing both
                #    Conditional Access and Defender where the stack answers only one, the card named
                #    the answered one and silently dropped the other. Both halves render when both
                #    lists are non-empty, each naming its own needs.
                #
                # AND THE REFERRAL IS PER NEED, because 110-ComplianceGaps does not price the same
                # things for a guest. Its CA gap reaches guests (110:129), so pointing at it for
                # Conditional Access is accurate. Its Defender gap ends with -not $ctx.IsGuest
                # (110:152) -- a B2B guest has no home-tenant mailbox for Defender to protect -- so for
                # MDO the requirement is stated here or nowhere, and the sentence says so instead of
                # referring the reader to a figure that will not be there. Reading (2) refers to neither:
                # the account HOLDS the capability, so 110 raises no gap for it at all, and the
                # requirement lands on the replacement, which this card's figure does not price.
                $guestCoveredParts125 = [System.Collections.Generic.List[string]]::new()
                if ($guestUnsuppliedParts125.Count -gt 0) {
                    $guestBothHalves125 = $guestFromStackNeeds125.Count -gt 0
                    $guestUnsuppliedLead125 = if ($guestBothHalves125) {
                        "The dependencies detected on this account ($($guestUnsuppliedParts125 -join '; ')) are not supplied by the licenses held on it."
                    } else {
                        "The dependencies detected on this account ($($guestUnsuppliedParts125 -join '; ')) are not supplied by the licenses held on it, so review whether the license can be removed."
                    }
                    [void]$guestCoveredParts125.Add($guestUnsuppliedLead125)
                    [void]$guestCoveredParts125.Add("Any licensing those dependencies require is a separate purchase rather than a replacement for this license.")
                    if ($guestUnsuppliedParts125 -contains 'Conditional Access policy scope') {
                        [void]$guestCoveredParts125.Add("The Entra ID P1 that Conditional Access scope requires is costed by the licensing-compliance assessment of this account.")
                    }
                    if ($guestUnsuppliedParts125 -contains 'Defender for Office 365 policy scope') {
                        [void]$guestCoveredParts125.Add("Defender for Office 365 scope requires MDO P1, which the compliance assessment does not price for guest accounts -- account for it separately.")
                    }
                }
                if ($guestFromStackNeeds125.Count -gt 0) {
                    $guestFromStackLead125 = if ($guestUnsuppliedParts125.Count -gt 0) {
                        "The rest of the detected coverage comes from the current license itself, not from anything that would survive its removal, so a replacement would still have to carry $($guestFromStackNeeds125 -join ' and ')."
                    } else {
                        "The detected policy dependencies are covered by the current license itself, not by anything that would survive its removal, so a replacement would still have to carry $($guestFromStackNeeds125 -join ' and ')."
                    }
                    [void]$guestCoveredParts125.Add($guestFromStackLead125)
                    [void]$guestCoveredParts125.Add("Review whether the license can be removed once that dependency is retired or the account is taken out of the policies' scope.")
                }
                $guestCoveredSentence125 = if ($guestCoveredParts125.Count -gt 0) {
                    ($guestCoveredParts125 -join ' ') + ' '
                } else {
                    "The detected policy dependencies appear to be covered without this license (B2B coverage or existing entitlements) -- review whether the license can be removed. "
                }
                $rec.Text = "External/guest user holding a paid license ($E$($ctx.AnnualCost.ToString('N2'))/yr).$contextStr" +
                    "B2B guests can access shared Teams and SharePoint resources via their home tenant license. " +
                    $guestCoveredSentence125 +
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
                # stamp names what the figure covers, not what is left after a netting. It
                # cannot restate a prior whole-stack removal's claim either, because the arm is
                # unreachable once one has fired.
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
