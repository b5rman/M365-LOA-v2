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

            if ($hasCA -and -not $b2bGuestsCovered -and -not $_hasEntraP1Plus) {
                $p1Price = Get-SkuMonthlyPrice "AAD_PREMIUM"
                $altMonthly += $p1Price
                [void]$altParts.Add("Entra ID P1 ($E$($p1Price.ToString('N2'))/mo)")
                if ($p1Price -le 0) { [void]$unpricedLegs.Add('Entra ID P1') }
            }
            if ($hasMDO -and -not $_hasMdoP1Plus) {
                $mdoPrice = Get-SkuMonthlyPrice "ATP_ENTERPRISE"
                $altMonthly += $mdoPrice
                [void]$altParts.Add("MDO P1 ($E$($mdoPrice.ToString('N2'))/mo)")
                if ($mdoPrice -le 0) { [void]$unpricedLegs.Add('MDO P1') }
            }
            if ($hasMailbox) {
                $exoPrice = Get-SkuMonthlyPrice "EXCHANGESTANDARD"
                $altMonthly += $exoPrice
                [void]$altParts.Add("Exchange Online Plan 1 ($E$($exoPrice.ToString('N2'))/mo)")
                if ($exoPrice -le 0) { [void]$unpricedLegs.Add('Exchange Online Plan 1') }
            }

            $altAnnual = [math]::Round($altMonthly * 12, 2)
            $currentMonthly = [math]::Round($ctx.AnnualCost / 12, 2)
            $savings = [math]::Round($ctx.AnnualCost - $altAnnual, 2)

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
            } elseif ($nettedSavings -gt 0 -and $altParts.Count -gt 0) {
                # BF-101: the discriminator and the booked figure both read $nettedSavings.
                # The Tier-1 branch below deliberately keeps the un-netted $savings -- see the
                # note there.
                $altStack = $altParts -join ' + '
                $rec.Text = "External/guest user holding a paid license ($E$($currentMonthly.ToString('N2'))/mo, $E$($ctx.AnnualCost.ToString('N2'))/yr).$contextStr" +
                    "B2B guests can access shared Teams and SharePoint resources via their home tenant license. " +
                    "To maintain policy compliance at lower cost, review whether replacing with: $altStack = $E$($altMonthly.ToString('N2'))/mo ($E$($altAnnual.ToString('N2'))/yr) is appropriate. " +
                    "Potential savings: $E$($nettedSavings.ToString('N2'))/yr.$guestNettedNote " +
                    "Note: verify the guest does not actively use Power Platform services (Power Apps, Power Automate) -- these are not visible in usage reports and may require the current license." + $guestDepUnmeasuredNote
                $rec.Savings = $nettedSavings
                $rec.Confidence = 'Review'
                $rec.Tier = 2
            } elseif ($altParts.Count -eq 0 -and $savings -gt 0) {
                # All detected dependencies are already covered at no extra per-guest cost
                # (B2B tenant coverage / entitlements already in place, no mailbox) -- the
                # paid license may be removable outright rather than swapped.
                #
                # BF-101 deliberately does NOT net this branch. It is Tier 1, where
                # OutputWriter's D5 rule makes the largest Tier-1 figure REPLACE the row's
                # Tier<=2 sum rather than add to it -- so a prior claim on one of these
                # licences is already absorbed by the replace, and subtracting it here as well
                # would remove the same euros twice. Its reachability is also unaffected by
                # the netting: it requires $altParts.Count -eq 0, which the netted branch
                # above excludes outright, so the two can never contend for the same guest.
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
                $guestSwapOutclaimed = ($savings -gt 0 -and $altParts.Count -gt 0)
                $rec.Text = "External/guest user holding a paid license ($E$($ctx.AnnualCost.ToString('N2'))/yr).$contextStr" +
                    "B2B guests can access shared Teams and SharePoint resources via their home tenant license. " +
                    $(if ($guestSwapOutclaimed) {
                        "A lower-cost replacement stack ($($altParts -join ' + ') = $E$($altMonthly.ToString('N2'))/mo) would cover the required policy coverage, but this account's licenses are already covered by separate assessments of their own, so no additional savings are counted here -- review those alongside this one before deciding."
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
