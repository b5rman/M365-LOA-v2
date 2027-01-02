# 095-Shelfware.ps1 - Visio/Project/Power BI/Teams Premium shelfware
# Source: M365-LOA.ps1 lines 4831-4916
@{
    Tag = 'INACTIVE_ADDON'; Category = 'Shelfware'; Tier = 2; Confidence = 'High'; Priority = 95
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        # Defer when 010 has claimed this account for license REMOVAL (DISABLED_ACCOUNT /
        # DISABLED_ACCOUNT_REVIEW / DISABLED_SHARED_MAILBOX / INACTIVE_HOLD) -- a right-
        # sizing rec on top would contradict it and double-claim savings. NOT suppressed
        # for SHARED_MAILBOX_HOLD: a disabled shared mailbox kept licensed for a hold
        # still benefits from add-on reclaims (the base license stays). Replaces the old
        # blanket -not IsAccountEnabled, which over-suppressed the hold case.
        if (Test-DisabledForRemoval $priorResults) { return $null }
        if (-not $tenant -or -not $tenant.SkuData) { return $null }
        # Suppress if already flagged for removal by Tier 1. Task B6 (closes the PR #99
        # final-review asymmetry): the four dormancy-family tags (DORMANT/DORMANT_ADMIN/
        # AUTOMATION_ACCOUNT/NEVER_SIGNED_IN) now go through Test-FullCostRemovalClaimed
        # instead of a blanket ContainsKey check -- several 030/040 emitters produce
        # Savings=0 cards under these same tags (e.g. 040's admin AUTOMATION_ACCOUNT
        # branches), and tag-presence-only matching silently suppressed this scenario's
        # own genuinely savings-bearing finding with nothing replacing it. NO_ACTIVITY/
        # BACKGROUND_SYNC/ONBOARDING_WATCH stay blanket ContainsKey checks -- a separate,
        # deliberate convention (050-NoActivity's own removal claim and the never-signed-in
        # grace-band watch), untouched by this fix.
        #
        # SHARED_MBX_CANDIDATE is covered by Test-FullCostRemovalClaimed since the
        # 2026-09-03 same-seat sweep -- 040/030 emit that tag instead of the four dormancy
        # tags, and the helper now delegates it to Test-SharedMbxConversionClaimed.
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        if ((Test-FullCostRemovalClaimed $priorResults -HoldSafe) -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $priorResults.ContainsKey('ONBOARDING_WATCH')) { return $null }

        # SHARED_MAILBOX (2026-09-03 same-seat sweep, 12 measured seats): 020-SharedMailbox
        # removes the licence outright on its safe-removal arm (Tier 1, whole stack) and on
        # its MDO-netted arm (Tier 2, AnnualCost minus MDO P1). An idle Visio / Project /
        # Power BI / Audio Conferencing add-on on that seat is inside the stack 020 removes,
        # so booking it again is a same-seat double-claim -- and both arms leaving a Tier-2
        # rec means OutputWriter sums them. 026-NonHumanAddon (PR #105) and
        # 070-DuplicateDetection (PR #151) already honour these claims; this file did not.
        #
        # SAVINGS-AWARE, the 070/BF-015 idiom, and the asymmetry is deliberate:
        # SHARED_MAILBOX_HOLD and SHARED_MAILBOX_RETAIN are separate always-Savings-0 keys
        # where the licence STAYS, and 026's own rule is that retaining a mailbox's licence
        # does not require its add-ons -- an idle add-on there is independently reclaimable
        # and this scenario must stay live.
        if ($priorResults.ContainsKey('SHARED_MAILBOX') -and
            (@($priorResults['SHARED_MAILBOX'] | Where-Object { $_.Savings -gt 0 }).Count -gt 0)) { return $null }

        $expensiveStandalone = $tenant.SkuData.ExpensiveStandalone
        $results = [System.Collections.Generic.List[Recommendation]]::new()
        $rpDays = if ($tenant -and $tenant.ContainsKey('ReportPeriod')) { $tenant.ReportPeriod -replace '\D','' } else { '90' }
        # Per-window grace (Lane D, owner policy "per window", 2026-11-02). A licence whose OWN assignment state changed less than the
        # window its arm judges on ago has not had a whole window to show use, so an arm that would BOOK its absence defers instead: a
        # Savings-0 / Review / Tier-2 card in the conditional voice that says how long the licence has been held and when to look again
        # (Helpers' Get-LicenseGraceForSku and Get-LicenseGraceDeferralText). The date is per SKU -- that licence's own state change,
        # never the account-wide LastLicenseChange, which would hold an old add-on young whenever another licence on the account was
        # touched this morning -- and the window is the one the arm's own check reads: $rpDays for the Teams Premium organiser arm and
        # the generic standalone-app arm, the call log window below for Audio Conferencing, the fixed grace below for the Visio/Project
        # activation arm. A licence with no usable date (no row, blank, unparseable, in the future) is never deferred: its card keeps the
        # decision it had before this rule existed (the owner's direction: a deferral that needs evidence, not a withholding that needs
        # none). The Savings-0 hedge arms (unmeasured PSTN, activations unavailable) book nothing and carry no grace check. The deferred
        # card keeps the measurement caveats of the booked card of the same arm (what these reports cannot show about a licence is as true
        # of a new one as of an old one, and the deferral asks the reader to look again later) and drops only the booking sentences.
        # The Audio Conferencing window is the REAL clamped getPstnCalls window (TenantContext.PstnWindowDays, read the way 106 and 250
        # read it); 90 is the tenant contract's default when PSTN data was never collected, so an absent key keeps the 90 the card used.
        $pstnWindowDays095 = if ($tenant.ContainsKey('PstnWindowDays')) { $tenant.PstnWindowDays } else { 90 }
        # The activations report has no window of its own (it lists what an account has activated, not a period), so the Visio/Project
        # activation arm alone takes a FIXED grace: owner decision 2026-11-02, 30 days.
        $activationGraceDays095 = 30
        # The Visio/Project branch decides shelfware purely from the activations lookup. When
        # the activations report failed to download (ActivationsData token withheld), that
        # lookup is empty -- indistinguishable from "no activation" -- so booking full
        # savings would flag EVERY Visio/Project holder. Demote that branch to Review/0 when
        # activations are unverifiable. NOT a whole-scenario DependsOn: the Teams Premium and
        # generic-activity branches do not read activations and must keep firing. (audit #3)
        $activationsVerifiable = ($tenant.ContainsKey('AvailableData') -and @($tenant.AvailableData) -contains 'ActivationsData')

        # Activity context: show what the user IS doing to contextualize the shelfware finding
        $swActParts = [System.Collections.Generic.List[string]]::new()
        if ($ctx.EmailTotal -gt 0) { [void]$swActParts.Add("$(Get-LoaCountPhrase -Count $ctx.EmailTotal -Singular 'email' -Plural 'emails')") }
        if ($ctx.TeamsTotal -gt 0) { [void]$swActParts.Add("$(Get-LoaCountPhrase -Count $ctx.TeamsTotal -Singular 'Teams action')") }
        if ($ctx.SPTotal -gt 0) { [void]$swActParts.Add("$(Get-LoaCountPhrase -Count $ctx.SPTotal -Singular 'SharePoint action')") }
        $swActNote = if ($swActParts.Count -gt 0) { " User is active elsewhere: $($swActParts -join ', ')." } else { "" }
        # Audit-log PR 3 (spec 6.4, ledger: 095 wording polish): what the CONFIRMED audit log shows the account doing is a sentence of its own, right after the activity note at every
        # site that carries it ("The audit log shows <item>."). Words only: no figure, tier or confidence reads it. Helpers' Get-AuditLogUseItem is '' wherever the log cannot
        # speak (an unloaded collection, a family nobody confirmed: strict D1), so an unread card keeps its text byte for byte. The item is the one phrase every other card uses
        # (the same families, the same window wording), so a confirmed count is never worded two ways.
        $swAuditItem095 = Get-AuditLogUseItem -Ctx $ctx -Tenant $tenant
        $swAuditNote095 = if (-not [string]::IsNullOrWhiteSpace($swAuditItem095)) { " The audit log shows $swAuditItem095." } else { "" }

        $shelfwareProductMap = @{
            "VISIOCLIENT" = "Visio"; "PROJECTPROFESSIONAL" = "Project"; "PROJECTPREMIUM" = "Project"
        }
        # The Teams Premium spellings: the SAME set 100-CopilotAdoption reads for its Teams Premium +
        # Copilot overlap (SkuData.TeamsPremiumSkus, the single literal when the key is absent -- 100's
        # idiom), so every spelling 100 would book is claimed HERE first, with a FlaggedSkus stamp 100
        # stands down on. With the single literal a priced M365_TEAMS_PREMIUM or departmental seat
        # would fall through to the generic Office-app activity branch at the foot of the loop (the
        # wrong evidence for a Teams add-on) and 100 would book the same seat a second time.
        $teamsPremiumSkus095 = if ($tenant.SkuData.ContainsKey('TeamsPremiumSkus')) { @($tenant.SkuData.TeamsPremiumSkus) } else { @('Microsoft_Teams_Premium') }

        foreach ($sku in $ctx.SkuList) {
            if (-not $expensiveStandalone.ContainsKey($sku)) { continue }
            # Picks the branch of a departmental license; price, name, stamp and grace clock stay those of $sku, the license held.
            $base095 = Get-LoaCommercialSku -Sku $sku
            # Single-claimant: 070-DuplicateDetection (Priority 70) may already have
            # claimed this SKU's full annual cost as DUPLICATE/DUPLICATE_REVIEW
            # (FlaggedSkus names it, e.g. a suite that already includes Power BI Pro).
            # Firing shelfware on top would double-claim the same euros. 085-SuiteInversion
            # (Priority 85, 2026-07-20 deep review Slice 1 CRITICAL fix) may likewise have
            # already folded this add-on's cost into its E5-inversion delta as SUITE_INVERSION
            # -- E5_CONSOLIDATION is included for future-proofing only; it never carries
            # FlaggedSkus today, so it is a no-op here, not a blanket suppression.
            #
            # BF-134: NON_HUMAN_PREMIUM joins the list. 025-NonHumanPremium (Priority 25)
            # prices a shared mailbox / room holding a premium suite at (whole-account
            # MonthlyCost minus Exchange Online Plan 2) x 12 -- a WHOLE-ACCOUNT aggregate whose
            # own disclosure sentence names the other priced licences it assumes are removed
            # too. So an enabled shared mailbox holding, say, E5 plus an idle Teams Premium had
            # the add-on booked twice: once inside 025's figure and again here. Both are
            # Tier 2, so OutputWriter sums them and then caps at AnnualCost, wiping the
            # Exchange Online Plan 2 remainder 025 promised to leave on the account.
            # The existing NON_HUMAN_ADDON term does not cover this: 026-NonHumanAddon defers
            # to 025 on exactly that whole-account premise, so on this population it emits no
            # claim of its own. Savings-awareness lives on the producer side -- 025 stamps only
            # when it books euros, so its Savings=0 held-room card leaves this reclaim alive.
            # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
            if (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE', 'DUPLICATE_REVIEW', 'NON_HUMAN_ADDON', 'NON_HUMAN_PREMIUM', 'SUITE_INVERSION', 'E5_CONSOLIDATION') -Sku $sku -HoldSafe) { continue }

            # Teams Premium: organizer-driven. TP also carries genuine attendee-level
            # features (AI-generated chapters, personalized timeline markers, live-
            # translated captions, custom backgrounds -- learn.microsoft.com/microsoftteams/
            # teams-add-on-licensing/licensing-enhance-teams) that a non-organizing but
            # actively-attending user could still be using. Demote to Review (keep savings
            # visible) when the user shows meaningful chat/meeting attendance rather than
            # asserting High confidence on organizer-count alone.
            if ($sku -in $teamsPremiumSkus095) {
                if ($ctx.TeamsMeetingsOrganized -lt 3) {
                    $shelfCost = [math]::Round((Get-SkuMonthlyPrice $sku) * 12, 2)
                    if ($shelfCost -le 0) { continue }
                    $mtgNote = if ($ctx.TeamsMeetingsOrganized -eq 0) { "organized 0 meetings" } else { "organized only $(Get-LoaCountPhrase -Count $ctx.TeamsMeetingsOrganized -Singular 'meeting')" }
                    $hasAttendeeActivity = ($ctx.TeamsTotal -gt 0)
                    $rec = [Recommendation]::new()
                    $rec.Tier = 2
                    # Per-window grace: this licence's own state changed less than $rpDays days ago, so "organized N meetings in the window"
                    # says nothing about it yet. BOTH booking sub-arms below (Review beside attendee activity, High without) would book
                    # $shelfCost, so both defer to the one card here: the absence fact, the booked card's own sentences on organiser and
                    # attendee use, the activity notes, then the three deferral sentences. The measurement caveats stay; only the booking
                    # sentences go ("Annual cost:"). FlaggedSkus STAYS on it: 100's Teams Premium overlap, 175's Power BI paths, 220, 240 and
                    # 160 read the stamp through Test-SkuClaimedByPrior, which reads presence and not savings, so they keep standing down
                    # instead of booking this licence themselves. No date, or one at the full window, never reaches this block (Deferred is
                    # false there).
                    $grace095 = Get-LicenseGraceForSku -Ctx $ctx -Sku $sku -WindowDays $rpDays
                    if ($grace095.Deferred) {
                        $deferral095 = Get-LicenseGraceDeferralText -Grace $grace095 -WindowPhrase "the whole $rpDays-day window this check reads" -AnnualCost $shelfCost
                        # The two sentences the booked cards below say, chosen by the same attendee test and spliced into ONE string, so the
                        # activity note and the audit sentence stay a single adjacent pair. The attendee caveat follows them, as it does there.
                        $tpFeatures095 = if ($hasAttendeeActivity) { ' Premium features are largely organizer-driven, though some (live-translated captions, personalized timeline markers) are available to attendees.' } else { ' Premium features are organizer-driven.' }
                        $tpCaveat095 = if ($hasAttendeeActivity) { ' Attendee-level usage cannot be confirmed with the reports this tool collects -- verify before removing.' } else { '' }
                        $rec.Text = "Add-on license assigned but $mtgNote in the last $rpDays days.$tpFeatures095$swActNote$swAuditNote095$tpCaveat095$deferral095"
                        $rec.Savings = 0; $rec.Confidence = 'Review'
                        $rec.Tag = 'INACTIVE_ADDON'
                        $rec.Metadata = @{ FlaggedSkus = [string[]]@($sku); GraceDeferred = $true; GraceWindowDays = $grace095.WindowDays; GraceDaysHeld = $grace095.DaysHeld; GraceDaysRemaining = $grace095.DaysRemaining }
                        $results.Add($rec)
                        continue
                    }
                    if ($hasAttendeeActivity) {
                        $rec.Text = "Add-on license assigned but $mtgNote in the last $rpDays days. Premium features are largely organizer-driven, though some (live-translated captions, personalized timeline markers) are available to attendees.$swActNote$swAuditNote095 Attendee-level usage cannot be confirmed with the reports this tool collects -- verify before removing. Annual cost: $([char]0x20AC)$($shelfCost.ToString('N2', [cultureinfo]::InvariantCulture))."
                        $rec.Savings = $shelfCost; $rec.Confidence = 'Review'
                    } else {
                        $rec.Text = "Add-on license assigned but $mtgNote in the last $rpDays days. Premium features are organizer-driven.$swActNote$swAuditNote095 Annual cost: $([char]0x20AC)$($shelfCost.ToString('N2', [cultureinfo]::InvariantCulture))."
                        $rec.Savings = $shelfCost; $rec.Confidence = 'High'
                    }
                    $rec.Tag = 'INACTIVE_ADDON'
                    # Single-claimant metadata: name the SKU this branch claimed so later
                    # scenarios (100 TP-overlap, 175 PPU paths) can defer SKU-precisely
                    # instead of over-suppressing on the shared INACTIVE_ADDON tag.
                    $rec.Metadata = @{ FlaggedSkus = [string[]]@($sku) }
                    $results.Add($rec)
                }
                continue
            }

            # MCOMEETADV -- standalone Microsoft 365 Audio Conferencing (2.31/mo).
            # Distinct from 250-AudioConfShelfware, which targets Audio Conferencing
            # BUNDLED inside an E5 suite and proposes a suite -> no-Audio-Conferencing
            # SWAP (a price delta). A STANDALONE MCOMEETADV holder holds none of 250's
            # E5 suite spellings, so 250's gate can never fire for them -- the two are
            # mutually exclusive by SKU membership (no explicit 250 defer needed). Here
            # the only action is a full-cost add-on reclaim (095's a-la-carte shape).
            #
            # Run-review item H (2026-07-24): the idle signal for Audio Conferencing is
            # CONFERENCE dial-in, NOT "any PSTN telephony". Test-HasPstnEvidence answers the
            # "any telephony" question (calling plan + Direct Routing) -- correct for 090/180,
            # but WRONG here: a Direct Routing call is a trunk phone call and proves nothing
            # about meeting dial-in, the only thing MCOMEETADV buys. On a Direct-Routing
            # tenant that combined signal masked idle add-ons on every phone-active user.
            # Key on the profile's Conference counter (conf_in/conf_out rows, Task 7) with
            # the same CP completeness gate; calling activity (CP or DR) is DISCLOSED as
            # context, never suppression. Read ad hoc from PstnCallProfile; do NOT add
            # PstnData to this scenario's DependsOn (the other 095 branches must keep firing
            # without it).
            if ($sku -eq 'MCOMEETADV') {
                # Shared mailboxes, rooms and Teams phone devices legitimately use Audio
                # Conferencing (095 has no top-level shared/room guard, so skip here).
                if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment -or $ctx.IsPhoneResource) { continue }
                $shelfCost = [math]::Round((Get-SkuMonthlyPrice $sku) * 12, 2)
                if ($shelfCost -le 0) { continue }
                $acName = Resolve-SkuFriendlyName $sku
                $acPstnAvailable = ($tenant -and $tenant.ContainsKey('AvailableData') -and
                                    @($tenant.AvailableData) -contains 'PstnData' -and
                                    $tenant.ContainsKey('PstnCallProfile'))
                $acProfile = $null
                if ($acPstnAvailable -and $tenant.PstnCallProfile.ContainsKey($ctx.UPN)) { $acProfile = $tenant.PstnCallProfile[$ctx.UPN] }
                $acConf = if ($acProfile -and $acProfile.ContainsKey('Conference')) { [int]$acProfile.Conference } else { 0 }
                # Total includes conf rows; on the fire path Conference==0 so Total is
                # calling-only by arithmetic -- never "fix" this by subtracting (Task 7
                # naming-care note).
                $acCp = if ($acProfile) { [int]$acProfile.Total } else { 0 }
                $acDr = if ($acProfile -and $acProfile.ContainsKey('DirectRouting')) { [int]$acProfile.DirectRouting } else { 0 }
                # Conference evidence lives in the calling-plan log, so CP completeness alone
                # governs authority; Direct Routing completeness is irrelevant to dial-in and
                # deliberately does not gate this branch (contrast 250, which keeps a combined
                # CP+DR gate to preserve its pinned proxy-fallback tests).
                $acCpComplete = Test-PstnDataComplete -Tenant $tenant
                $acDrLoaded   = (-not $tenant.ContainsKey('PstnDirectRoutingLoaded')) -or ($tenant.PstnDirectRoutingLoaded -eq $true)
                $acAuthoritative = $acPstnAvailable -and $acCpComplete
                # D7 (plan review): WITHOUT authoritative PstnData the pre-existing VoIP-proxy
                # behavior is preserved byte-identical -- TeamsCalls > 0 suppresses (a Teams-
                # calling user might genuinely dial in; with no PSTN log at all, conservative
                # silence stands), TeamsCalls == 0 falls to the hedged Review/0 card below.
                # The conference-precise signal governs ONLY when the CP log was collected.
                # RC2: partial data proves PRESENCE, never absence -- recorded dial-in suppresses
                # even on a truncated CP log (mirrors 250's presence-first suppression, cubic PR #113
                # P2). A confirmed dial-in row means the add-on earns its keep regardless of whether
                # the log was complete.
                if ($acConf -gt 0) { continue }               # real dial-in usage -- the add-on earns its keep
                if (-not $acAuthoritative) {
                    if ($ctx.TeamsCalls -gt 0) { continue }   # proxy suppression -- unchanged behavior
                }
                # Disclose any real phone calls as CONTEXT only (phone calls do not use Audio
                # Conferencing, so a calling-active user with zero dial-in still holds an idle
                # add-on).
                $acCallCtx = ""
                if (($acCp + $acDr) -gt 0) {
                    $acParts = @()
                    if ($acCp -gt 0) { $acParts += "$acCp calling-plan/PSTN call$(if ($acCp -ne 1) {'s'})" }
                    if ($acDr -gt 0 -and $acDrLoaded) { $acParts += "$acDr Direct Routing call$(if ($acDr -ne 1) {'s'})" }
                    if ($acParts.Count -gt 0) { $acCallCtx = " The user does place phone calls ($($acParts -join ', ') in the window), but phone calls do not use Audio Conferencing -- only meeting dial-in does, and none was recorded." }
                }
                $rec = [Recommendation]::new()
                $rec.Tag = 'INACTIVE_ADDON'; $rec.Tier = 2
                if ($acAuthoritative) {
                    # Per-window grace, on the arm that would BOOK (the authoritative call log); the Savings-0 hedge below books nothing and
                    # is untouched. The window is the call log window actually queried -- not the report period and not a literal 90 --
                    # because that is the span in which "no dial-in" was read. The measurement caveats stay; only the booking sentences go: the
                    # phone-calls sentence ($acCallCtx, computed above) is kept, the reclaim wording and the cost are not. FlaggedSkus stays on
                    # the deferred card, as on the other arms.
                    $grace095 = Get-LicenseGraceForSku -Ctx $ctx -Sku $sku -WindowDays $pstnWindowDays095
                    if ($grace095.Deferred) {
                        $deferral095 = Get-LicenseGraceDeferralText -Grace $grace095 -WindowPhrase "the whole $pstnWindowDays095-day call log window this check reads" -AnnualCost $shelfCost
                        $rec.Text = "$acName add-on assigned, but the PSTN call log (conference dial-in/out rows included) records no Audio Conferencing dial-in in the last $pstnWindowDays095 days.$acCallCtx$swActNote$swAuditNote095$deferral095"
                        $rec.Savings = 0; $rec.Confidence = 'Review'
                        $rec.Metadata = @{ FlaggedSkus = [string[]]@($sku); GraceDeferred = $true; GraceWindowDays = $grace095.WindowDays; GraceDaysHeld = $grace095.DaysHeld; GraceDaysRemaining = $grace095.DaysRemaining }
                        $results.Add($rec)
                        continue
                    }
                    # Authoritative confirmed-zero conference dial-in. Medium (not High): Audio
                    # Conferencing is sporadic and getPstnCalls is capped at ~90 days -- matching
                    # 250's Medium-on-authoritative stance.
                    $rec.Text = "$acName add-on assigned, but the PSTN call log (conference dial-in/out rows included) records no Audio Conferencing dial-in in the last $pstnWindowDays095 days.$acCallCtx Audio Conferencing lets participants join Teams meetings by phone -- with none recorded, this add-on may be a candidate for reclaim.$swActNote$swAuditNote095 Annual cost: $([char]0x20AC)$($shelfCost.ToString('N2', [cultureinfo]::InvariantCulture))."
                    $rec.Savings = $shelfCost; $rec.Confidence = 'Medium'
                } else {
                    # Proxy fallback or incomplete PSTN data: idle status is unverified, so
                    # book no savings (repo-wide Review => Savings-0 convention). The annual
                    # figure is named in prose only.
                    # SIG-76 (signal sweep 2026-08-28): the old three-way "not granted, the
                    # collection failed, or the log was truncated" disjunction was resolvable
                    # from flags this branch already computed -- $acPstnAvailable separates
                    # "never collected" from the truncated case ($acCpComplete false). The
                    # not-collected arm keeps its own two-way disjunction: PstnDataLoaded
                    # covers both permission and collection failure with no finer signal.
                    $acUnavailCause = if (-not $acPstnAvailable) {
                        "the PSTN call log was not collected this run (CallRecords.Read.All not granted, or the collection failed)"
                    } else {
                        "the PSTN call log was collected but truncated, so this user's rows may sit in the unread pages"
                    }
                    $rec.Text = "$acName add-on assigned. Authoritative PSTN dial-in data was not available -- $acUnavailCause -- so idle status cannot be confirmed; consider verifying Audio Conferencing dial-in usage before reclaiming. If it is unused, reclaim would free about $([char]0x20AC)$($shelfCost.ToString('N2', [cultureinfo]::InvariantCulture))/yr.$swActNote$swAuditNote095"
                    $rec.Savings = 0; $rec.Confidence = 'Review'
                }
                # Single-claimant metadata (095 convention): name the claimed SKU.
                $rec.Metadata = @{ FlaggedSkus = [string[]]@($sku) }
                if ($tenant -and $tenant['IncludeAssessmentText']) { $rec.Metadata.Presentation = @{ Product='Audio Conferencing'; Days=$pstnWindowDays095; Measured=$acAuthoritative } }
                $results.Add($rec)
                continue
            }

            # Visio/Project: check activations. Visio Plan 2 (VISIOCLIENT) and Project
            # Plan 3/5 (PROJECTPROFESSIONAL/PROJECTPREMIUM) also include full-featured WEB
            # apps -- per Microsoft's service description, web editing is a supported,
            # licensed usage mode -- but this codebase does not collect a dedicated Visio/
            # Project activity report that would surface web-only usage. A zero desktop
            # activation is therefore not independently corroborated by any other zero-usage
            # signal, so demote to Review (savings still shown) rather than asserting High.
            if ($shelfwareProductMap.ContainsKey($base095)) {
                $targetProduct = $shelfwareProductMap[$base095]
                $hasProductActivation = $false
                $lookups = $tenant.Lookups
                if ($lookups -and $lookups.Activations -and $lookups.Activations.ContainsKey($ctx.UPN)) {
                    foreach ($ar in $lookups.Activations[$ctx.UPN]) {
                        if ($ar.'Product Type' -match $targetProduct) { $hasProductActivation = $true; break }
                    }
                }
                if (-not $hasProductActivation) {
                    $shelfCost = [math]::Round((Get-SkuMonthlyPrice $sku) * 12, 2)
                    if ($shelfCost -le 0) { continue }

                    # Downgrade option: for VISIOCLIENT (Visio Plan 2) -> VISIOONLINE_PLAN1
                    # (Visio Plan 1), the desktop client is the ONLY licensing delta -- both
                    # plans share the same Visio-for-the-web feature set (verified against
                    # Microsoft Learn's Visio service description, 2026-07-11) -- a holder
                    # with no desktop activation can keep the licensed web app on the cheaper
                    # plan. For PROJECTPROFESSIONAL/PROJECTPREMIUM (Project Plan 3/5) ->
                    # PROJECT_P1 (Planner Plan 1) the delta is NOT desktop-only: Planner Plan
                    # 1's own web app is reduced too (Roadmap/Dependencies view-only, no full
                    # Project Online access beyond team-member level, and -- Plan 5 only --
                    # no resource capacity planning or portfolio analysis/prioritization;
                    # verified against Microsoft Learn's Project-for-the-web and Project
                    # Online service descriptions, 2026-07-11). Both branches still book the
                    # CONSERVATIVE downgrade delta (not full removal): within this branch the
                    # user is by definition otherwise active (the Tier-1 guards above
                    # suppress inactive users, whose full-cost reclaim belongs to 040/050).
                    $downgradeTargetMap = @{
                        'VISIOCLIENT' = 'VISIOONLINE_PLAN1'
                        'PROJECTPROFESSIONAL' = 'PROJECT_P1'
                        'PROJECTPREMIUM' = 'PROJECT_P1'
                    }
                    $dgTarget = $downgradeTargetMap[$base095]
                    # The target in either edition counts as held, and the card names the one the account holds.
                    $heldTarget095 = $ctx.SkuList | Where-Object { (Get-LoaCommercialSku -Sku $_) -eq $dgTarget } | Select-Object -First 1
                    $alreadyHoldsTarget = [bool]$heldTarget095
                    [decimal]$dgPrice = if ($dgTarget) { Get-SkuMonthlyPrice $dgTarget } else { 0 }
                    $dgAnnualSave = [math]::Round(((Get-SkuMonthlyPrice $sku) - $dgPrice) * 12, 2)
                    # Seeded-web-app note (Visio only): E3/E5/Business suites seed the
                    # Visio web app, so full removal may lose nothing for this user --
                    # keep both options honest (220-VisioSeeded owns the Plan-1 case).
                    $seededNote = ""
                    if ($base095 -eq 'VISIOCLIENT' -and $tenant.SkuData.ContainsKey('VisioSeededSuites')) {
                        $seeded = @($ctx.SkuList | Where-Object { $tenant.SkuData.VisioSeededSuites.Contains($_) })
                        if ($seeded.Count -gt 0) { $seededNote = " Note: the assigned suite already seeds the Visio web app, so full removal may lose no web capability -- verify which web app the user relies on." }
                    }
                    # RC7: the Visio Plan2->Plan1 delta really is desktop-only, but the
                    # Project Plan3/5->Planner Plan1 delta also drops web capabilities
                    # (Project Online / Roadmap editing, plus Plan-5-only portfolio and
                    # resource-capacity features) -- wording below must not claim "web app
                    # unaffected" for Project the way it correctly can for Visio.
                    $isVisioDowngrade = ($base095 -eq 'VISIOCLIENT')
                    $projectPlan5ExtraNote = if ($sku -eq 'PROJECTPREMIUM') { ", and (Plan 5 only) resource capacity planning and portfolio analysis/prioritization" } else { "" }

                    $rec = [Recommendation]::new()
                    $rec.Tag = 'INACTIVE_ADDON'; $rec.Tier = 2
                    # Per-window grace, only where this arm would BOOK: the activations report was read ($activationsVerifiable), so a missing
                    # activation is a measured absence -- of a licence that may have been assigned days ago. Both booking sub-arms below (the
                    # downgrade delta and the full cost) defer to the one card here; the unavailable-report hedge books nothing and is
                    # untouched. The activations report has no window, so the window is the fixed grace declared above. The third sentence
                    # quotes $shelfCost, what removing the licence frees: the deferred card does not propose the downgrade, so there is no
                    # delta to quote. The measurement caveats stay; only the booking sentences go: the web-app caveat (a desktop activation
                    # report cannot see web use) is kept, the Option 1 / Option 2 sentences, the already-held remedy and the cost are not.
                    # FlaggedSkus stays on the deferred card, as on the other arms.
                    if ($activationsVerifiable) {
                        $grace095 = Get-LicenseGraceForSku -Ctx $ctx -Sku $sku -WindowDays $activationGraceDays095
                        if ($grace095.Deferred) {
                            $deferral095 = Get-LicenseGraceDeferralText -Grace $grace095 -WindowPhrase "the $activationGraceDays095 days this check allows before it reads a missing activation as unused" -AnnualCost $shelfCost
                            $rec.Text = "Add-on license assigned but no $targetProduct desktop activation detected. Web-app usage cannot be independently verified with the reports this tool collects -- confirm before removing.$swActNote$swAuditNote095$deferral095"
                            $rec.Savings = 0; $rec.Confidence = 'Review'
                            $rec.Metadata = @{ FlaggedSkus = [string[]]@($sku); GraceDeferred = $true; GraceWindowDays = $grace095.WindowDays; GraceDaysHeld = $grace095.DaysHeld; GraceDaysRemaining = $grace095.DaysRemaining }
                            $results.Add($rec)
                            continue
                        }
                    }
                    if ($activationsVerifiable -and $dgPrice -gt 0 -and $dgAnnualSave -gt 0 -and -not $alreadyHoldsTarget) {
                        # Task C2 (item 7): the sentence splitter is (?<=[.!?])\s+(?=[A-Z]) --
                        # a sentence starting "(1)" can never split since "(" is not [A-Z].
                        # Reshaped from "Options: (1) ... or (2) ..." into two Option N:
                        # sentences so each remedy renders as its own bullet.
                        if ($isVisioDowngrade) {
                            $rec.Text = "Add-on license assigned but no $targetProduct desktop activation detected. Option 1: downgrade to $(Resolve-SkuFriendlyName $dgTarget) ($([char]0x20AC)$($dgPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo), which keeps the licensed web app -- saves $([char]0x20AC)$($dgAnnualSave.ToString('N2', [cultureinfo]::InvariantCulture))/yr. Option 2: remove entirely ($([char]0x20AC)$($shelfCost.ToString('N2', [cultureinfo]::InvariantCulture))/yr) if the web app is also unused -- web usage cannot be verified with the reports this tool collects.$seededNote$swActNote$swAuditNote095"
                        } else {
                            $rec.Text = "Add-on license assigned but no $targetProduct desktop activation detected. Option 1: downgrade to $(Resolve-SkuFriendlyName $dgTarget) ($([char]0x20AC)$($dgPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo), which keeps basic web-based task updates but drops full Project Online access and Roadmap editing$projectPlan5ExtraNote -- saves $([char]0x20AC)$($dgAnnualSave.ToString('N2', [cultureinfo]::InvariantCulture))/yr. Option 2: remove entirely ($([char]0x20AC)$($shelfCost.ToString('N2', [cultureinfo]::InvariantCulture))/yr) if Project Online access is also unused -- web usage cannot be verified with the reports this tool collects.$swActNote$swAuditNote095"
                        }
                        $rec.Savings = $dgAnnualSave; $rec.Confidence = 'Review'
                    } elseif ($activationsVerifiable) {
                        # Task S5: the two optional disclosures used to be appended AFTER the
                        # "Annual cost:" sentence, which cost this card its euro chip
                        # (extractAmount only strips a TRAILING money sentence) and, on the
                        # Project shapes, produced a 45/55-word run-on bullet. Both are now
                        # built first and spliced BEFORE the cost sentence, and the
                        # unpriced-alternative disclosure is two sentences instead of one.
                        $holdsNote095 = ""
                        if ($alreadyHoldsTarget) {
                            $holdsNote095 = if ($isVisioDowngrade) {
                                " The user already holds $(Resolve-SkuFriendlyName $heldTarget095), so removing this plan loses only the desktop client."
                            } else {
                                " The user already holds $(Resolve-SkuFriendlyName $heldTarget095), so removing this plan keeps basic web-based task updates but loses full Project Online access and Roadmap editing$projectPlan5ExtraNote."
                            }
                        }
                        $altNote095 = ""
                        if ($dgTarget -and $dgPrice -le 0 -and -not $alreadyHoldsTarget) {
                            $altNote095 = if ($isVisioDowngrade) {
                                " Alternatively, a downgrade to $(Resolve-SkuFriendlyName $dgTarget) keeps web-based use. No price is on file for that plan this run, so no saving is estimated for it."
                            } else {
                                " Alternatively, a downgrade to $(Resolve-SkuFriendlyName $dgTarget) keeps basic web-based task updates, but drops full Project Online access and Roadmap editing$projectPlan5ExtraNote. No price is on file for that plan this run, so no saving is estimated for it."
                            }
                        }
                        $rec.Text = "Add-on license assigned but no $targetProduct desktop activation detected. Web-app usage cannot be independently verified with the reports this tool collects -- confirm before removing.$swActNote$swAuditNote095$holdsNote095$altNote095 Annual cost: $([char]0x20AC)$($shelfCost.ToString('N2', [cultureinfo]::InvariantCulture))."
                        $rec.Savings = $shelfCost; $rec.Confidence = 'Review'
                    } else {
                        $rec.Text = "Add-on license assigned; the activations report was unavailable for this run, so $targetProduct shelfware cannot be confirmed -- verify activation manually before reclaiming.$swActNote$swAuditNote095 Annual cost: $([char]0x20AC)$($shelfCost.ToString('N2', [cultureinfo]::InvariantCulture))."
                        $rec.Savings = 0; $rec.Confidence = 'Review'
                    }
                    # Single-claimant metadata: name the SKU this branch claimed so later
                    # scenarios (100 TP-overlap, 175 PPU paths) can defer SKU-precisely
                    # instead of over-suppressing on the shared INACTIVE_ADDON tag.
                    $rec.Metadata = @{ FlaggedSkus = [string[]]@($sku) }
                    $results.Add($rec)
                }
                continue
            }

            # Task 5 (Power BI activity log): when the Power BI Admin activity events were
            # collected this run, 176-PowerBiActivityRightsize measures Power BI use directly
            # (author/viewer/none over the real window). The Office-app + SharePoint proxy
            # below is then strictly worse evidence for that seat -- skip it here so the same
            # seat is not both "no Office activity" (095) and "viewer on capacity" (176).
            # Without the token the proxy card stays exactly as before.
            #
            # SKU-precise, and the receiver's accept predicate is what sets the width (the
            # PR #152 rule): a stand-down may never be wider than the accept predicate of the
            # scenario it defers to, or the seat gets no assessment at all. That is exactly
            # what happened before B1: 176 returns $null on a Premium Per User co-hold, so
            # standing down for the PPU literals deleted this card for a PPU holder with no
            # Office footprint and put nothing in its place.
            #
            # B1 (2026-09-03) closed that hole: 178-PowerBiPpuActivityReview accepts exactly
            # the PPU shape -- either full spelling, standalone or beside Pro -- and reads the
            # same activity log, so the two PPU literals join POWER_BI_PRO here. Each SKU
            # stands down only for the scenario that actually takes it: POWER_BI_PRO to 176,
            # the PPU spellings to 178. PBI_PREMIUM_PER_USER_ADDON is deliberately NOT listed
            # -- it is absent from SkuData.ExpensiveStandalone, so this loop never reaches it
            # and a line for it would be a guard that can never fire.
            $pbiActivityMeasured095 = $tenant -and $tenant.ContainsKey('AvailableData') -and (@($tenant.AvailableData) -contains 'PbiActivityData')
            $pbiActivityOwned095 = @('POWER_BI_PRO', 'POWER_BI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER')
            if ($pbiActivityMeasured095 -and $base095 -in $pbiActivityOwned095) { continue }

            # Other expensive SKUs (Power BI Pro / Premium Per User, Project Online
            # Essentials): generic Office desktop/web/mobile + SharePoint activity check.
            # This tool collects NO Power BI usage report, so a heavy Power BI Service user
            # with zero Office-app footprint is indistinguishable from genuine shelfware --
            # demote those SKUs specifically to Review rather than High.
            $hasAnyAppActivity = $ctx.UsesDesktop -or $ctx.UsesWeb -or $ctx.UsesMobile -or ($ctx.SPTotal -gt 0)
            if (-not $hasAnyAppActivity) {
                $shelfCost = [math]::Round((Get-SkuMonthlyPrice $sku) * 12, 2)
                if ($shelfCost -le 0) { continue }
                # CodeRabbit (PR #42): UsesDesktop/UsesWeb/UsesMobile are m365AppDetail-report
                # sourced -- the same field this scenario file's OWN comment above (and
                # 280-UsageObservations' NO_APP_CLIENT fix, same RC2 batch) already treats as
                # unreliable when that report failed to download. When unmeasured, $SPTotal is
                # the only real signal behind "no app activity detected", so the claim is
                # reworded to name the gap instead of asserting a confirmed zero.
                $m365AppMeasured095 = $tenant -and ($tenant.AvailableData -contains 'M365AppUsageData')
                $appActivityClaim = if ($m365AppMeasured095) {
                    "no app/SharePoint activity detected"
                } else {
                    "no SharePoint activity detected; M365 desktop/web/mobile app usage could not be measured this run (the M365 Apps usage report was unavailable)"
                }
                $rec = [Recommendation]::new()
                $rec.Tag = 'INACTIVE_ADDON'; $rec.Tier = 2
                # Per-window grace: every booking sub-arm below (Power BI, Visio web, Project web and the general branch) books $shelfCost
                # on "no app or SharePoint activity in the window", which says nothing about a licence younger than that window, so they
                # share the one deferred card here. Its confidence is Review whatever the sub-arm would have said: the general branch's High
                # is never kept on a card that books nothing. The measurement caveats stay; only the booking sentences go: the card keeps the
                # caveat of the sub-arm the SKU would have taken (Power BI, Visio web, Project web; the general branch has none).
                # FlaggedSkus stays on it, as on the other arms.
                $grace095 = Get-LicenseGraceForSku -Ctx $ctx -Sku $sku -WindowDays $rpDays
                if ($grace095.Deferred) {
                    $deferral095 = Get-LicenseGraceDeferralText -Grace $grace095 -WindowPhrase "the whole $rpDays-day window this check reads" -AnnualCost $shelfCost
                    # The sentence the booked sub-arm below says, chosen by the same SKU tests as that chain.
                    $caveat095 = if ($base095 -in @('POWER_BI_PRO', 'POWER_BI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER')) {
                        ' Power BI Service usage is not captured by the reports this tool collects -- verify in the Power BI admin usage metrics before removing.'
                    } elseif ($base095 -eq 'VISIOONLINE_PLAN1') {
                        ' Visio web app usage is not captured by the reports this tool collects -- verify before removing.'
                    } elseif ($sku -eq 'PROJECTESSENTIALS') {
                        ' Project Online web app usage is not captured by the reports this tool collects -- verify before removing.'
                    } elseif ($base095 -eq 'PROJECT_P1') {
                        ' Planner and Project web app usage is not captured by the reports this tool collects -- verify before removing.'
                    } else { '' }
                    $rec.Text = "Add-on license assigned but $appActivityClaim.$caveat095$swActNote$swAuditNote095$deferral095"
                    $rec.Savings = 0; $rec.Confidence = 'Review'
                    $rec.Metadata = @{ FlaggedSkus = [string[]]@($sku); GraceDeferred = $true; GraceWindowDays = $grace095.WindowDays; GraceDaysHeld = $grace095.DaysHeld; GraceDaysRemaining = $grace095.DaysRemaining }
                    $results.Add($rec)
                    continue
                }
                if ($base095 -in @('POWER_BI_PRO', 'POWER_BI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER')) {
                    $rec.Text = "Add-on license assigned but $appActivityClaim. Power BI Service usage is not captured by the reports this tool collects -- verify in the Power BI admin usage metrics before removing.$swActNote$swAuditNote095 Annual cost: $([char]0x20AC)$($shelfCost.ToString('N2', [cultureinfo]::InvariantCulture))."
                    $rec.Savings = $shelfCost; $rec.Confidence = 'Review'
                } elseif ($base095 -eq 'VISIOONLINE_PLAN1') {
                    # RC2 (finding #33): a web-only Visio plan can't show a desktop
                    # activation to begin with, and this tool collects no dedicated Visio
                    # activity report (see the VISIOCLIENT/PROJECTPROFESSIONAL branch's own
                    # comment above) -- the same blind spot the PBI branch already accounts
                    # for. Demote to Review rather than asserting High on unmeasured usage.
                    $rec.Text = "Add-on license assigned but $appActivityClaim. Visio web app usage is not captured by the reports this tool collects -- verify before removing.$swActNote$swAuditNote095 Annual cost: $([char]0x20AC)$($shelfCost.ToString('N2', [cultureinfo]::InvariantCulture))."
                    $rec.Savings = $shelfCost; $rec.Confidence = 'Review'
                } elseif ($sku -eq 'PROJECTESSENTIALS') {
                    # RC2 (finding #33): same blind spot as VISIOONLINE_PLAN1 above, for
                    # Project Online Essentials' web-based task updates.
                    $rec.Text = "Add-on license assigned but $appActivityClaim. Project Online web app usage is not captured by the reports this tool collects -- verify before removing.$swActNote$swAuditNote095 Annual cost: $([char]0x20AC)$($shelfCost.ToString('N2', [cultureinfo]::InvariantCulture))."
                    $rec.Savings = $shelfCost; $rec.Confidence = 'Review'
                } elseif ($base095 -eq 'PROJECT_P1') {
                    # Planner Plan 1 in either edition: a web-only plan, the same blind spot, so Review (owner decision 76).
                    $rec.Text = "Add-on license assigned but $appActivityClaim. Planner and Project web app usage is not captured by the reports this tool collects -- verify before removing.$swActNote$swAuditNote095 Annual cost: $([char]0x20AC)$($shelfCost.ToString('N2', [cultureinfo]::InvariantCulture))."
                    $rec.Savings = $shelfCost; $rec.Confidence = 'Review'
                } else {
                    $rec.Text = "Add-on license assigned but $appActivityClaim.$swActNote$swAuditNote095 Annual cost: $([char]0x20AC)$($shelfCost.ToString('N2', [cultureinfo]::InvariantCulture))."
                    $rec.Savings = $shelfCost
                    $rec.Confidence = if ($m365AppMeasured095) { 'High' } else { 'Review' }
                }
                # Single-claimant metadata: name the SKU this branch claimed so later
                # scenarios (100 TP-overlap, 175 PPU paths) can defer SKU-precisely
                # instead of over-suppressing on the shared INACTIVE_ADDON tag.
                $rec.Metadata = @{ FlaggedSkus = [string[]]@($sku) }
                $results.Add($rec)
            }
        }

        if ($results.Count -eq 0) { return $null }
        return $results.ToArray()
    }
}
