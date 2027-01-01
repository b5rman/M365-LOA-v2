# 050-NoActivity.ps1 - Licensed user with no workload activity
# Source: M365-LOA.ps1 lines 6040-6220
# Detects: users who are not dormant/never-signed-in but have zero activity across all workloads.
# Includes: storage warnings, Power Platform/Copilot caveats, compliance conflict notes,
# Cloud PC/recent sign-in right-sizing, cold storage escalation, passive sync detection.
@{
    Tag        = 'NO_ACTIVITY'
    Category   = 'No Activity'
    Tier       = 1
    Confidence = 'High'
    Priority   = 50
    DependsOn  = @('SignInData', 'ActivityData')
    Evaluate   = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)

        # Skip if already handled by higher-priority scenarios
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if ($ctx.IsSharedMailbox) { return $null }
        if ($ctx.IsRoomOrEquipment) { return $null }
        # 125-GuestReview owns licensed guests (2026-09-03 same-seat sweep, 40 measured
        # seats on the first matrix). This scenario was booking a RIGHT-SIZE on a guest --
        # E3 down to E1, carried through the Metadata.NoActRightsizeSave hatch -- while 125
        # was saying the guest should not hold a paid licence at all. The hatch REPLACES the
        # row total in OutputWriter, so the weaker of the two claims won the row: the real
        # 20260903_135829 run had exactly this 050 + 125 + 150 chain on one licensed guest.
        #
        # The hand-off is never wider than the receiver (the PR #152 rule): 125 accepts on
        # IsGuest AND IsLicensed AND NOT Test-DisabledForRemoval, and this scenario already
        # requires IsLicensed, returns on -not IsAccountEnabled, and returns on 010's
        # disabled-claim keys below -- so every guest dropped here is picked up there.
        #
        # MONEY DIRECTION, disclosed both ways: on a guest where 125 books, the row moves
        # UP from this scenario's right-size delta to 125's whole-stack figure; on a guest
        # where 125 is Review/0 (its free-SKU or unpriced-dependency arms) the row moves
        # DOWN to 0 -- and there the right-size delta was a figure on a seat the report
        # separately says should not be licensed at all.
        if ($ctx.IsGuest) { return $null }
        if ($ctx.IsDormant) { return $null }
        if ($ctx.LastSignIn -eq "" -and $ctx.SignInDataLoaded) { return $null }  # NeverSignedIn handles this
        # Kiosk-shape accounts (covered by 028-DeviceAccount) have no productivity
        # entitlement, so "zero workload activity" is expected, not a license-waste signal.
        if ($priorResults.ContainsKey('DEVICE_ACCOUNT')) { return $null }

        # Skip if already flagged for removal by prior scenarios
        if ($priorResults.ContainsKey('DISABLED_ACCOUNT') -or
            $priorResults.ContainsKey('INACTIVE_HOLD') -or
            $priorResults.ContainsKey('DORMANT') -or
            $priorResults.ContainsKey('STALE_SIGNIN') -or
            $priorResults.ContainsKey('NEVER_SIGNED_IN') -or $priorResults.ContainsKey('ONBOARDING_WATCH') -or
            # Defensive parity with the NEVER_SIGNED_IN entry above, not a live-bug fix: every
            # current AUTOMATION_ACCOUNT emitter is already excluded by this scenario's earlier
            # gates (030 requires LastSignIn == '', caught by the LastSignIn early-return above;
            # 040 requires IsDormant, caught by the IsDormant early-return above). Keeping this
            # entry here keeps the gate correct if a future AUTOMATION_ACCOUNT emitter ever
            # fires from a non-dormant, has-signed-in population.
            $priorResults.ContainsKey('AUTOMATION_ACCOUNT')) { return $null }

        # Identity-only license suppression: a license stack that is entirely identity-class
        # (Entra P1/P2, EMS, ITP) grants NO M365 workloads -- zero workload activity is the
        # expected state, not a waste signal. This applies to every user, not just admin/PIM
        # (the guard was admin-gated until 2026-07-09; a non-admin holding standalone Entra P1
        # -- hybrid/on-prem mailbox users, third-party SSO, MFA/CA-only coverage -- got a
        # meaningless "no workload activity" review with an implicit E1 comparison). A
        # genuinely unused identity license is still caught by the sign-in-based scenarios:
        # 030 (never signed in) and 040 (dormant) stay live for these users.
        # Task C10 (PR C, 2026-07-24, item 29): the identity-class SKU list moved to the
        # single-source-of-truth Helpers.psm1 export Test-IdentityOnlyLicenseStack (also
        # consumed by 030/040 for their own identity-only evidence-sentence wording). This
        # guard keeps its own all-free arm beside it -- the helper deliberately requires at
        # least one PAID identity SKU and returns false on an all-free/empty stack, which must
        # still be suppressed here (no paid workload-bearing license either).
        # TRIAL RULING (owner, 2026-10-09: an unpriced trial counts as $0 / free and cannot
        # justify a paid claim): "free" in BOTH arms is the run's one predicate,
        # Test-SkuRecognisedFree. The helper reads it when it is handed the catalogue
        # (-SkuData), and the all-free arm asks Get-PaidSkuStack -- the SkuList minus the
        # recognised-free licences -- for nothing. So an Entra ID P1 beside a trial is
        # identity-only exactly as it is beside an explicit 0.00 licence, and a stack of
        # nothing but trials and free sign-ups is all free. Get-PaidSkuStack fails OPEN to the
        # whole SkuList when the free set cannot be read: nothing is then free, which is what
        # the raw-set test did with an unread set too. Reach: AnnualCost sums the same price
        # list, so a stack of recognised-free licences books 0 and the AnnualCost gate further
        # down returns null for it as well; the all-free arm states that outright and covers a
        # context whose cost was set from elsewhere.
        # Statement-form on purpose: `$x = if (...) { $hashset }` ENUMERATES the HashSet
        # through the pipeline (Object[], a bare string for one element, $null when empty).
        # HashSet fallback via New-Object, not [Type]::new() -- see 100-CopilotAdoption.ps1's
        # CopilotQualifyingSkus fallback for the PowerShell 7.6.2 quirk this avoids.
        if ($tenant -and $tenant.SkuData) {
            $freeSkuSet = $tenant.SkuData.FreeSkuSet
            $skuData050 = $tenant.SkuData
        } else {
            $freeSkuSet = New-Object -TypeName 'System.Collections.Generic.HashSet[string]' -ArgumentList ([StringComparer]::OrdinalIgnoreCase)
            $skuData050 = $null
        }
        # ASSIGN first: Get-PaidSkuStack returns a leading-comma array, and piping the call nests it.
        $paidStack050 = Get-PaidSkuStack -Ctx $ctx -Tenant $tenant
        if ((Test-IdentityOnlyLicenseStack -SkuList $ctx.SkuList -FreeSkuSet $freeSkuSet -SkuData $skuData050) -or
            @($paidStack050).Count -eq 0) { return $null }

        # BF-048: ctx.HasAnyActivity is an OR over EmailTotal/TeamsTotal/ODTotal/SPTotal plus the
        # device-usage flags, and TeamsMeetingsOrganized is NOT one of TeamsTotal's summands
        # (UserContext.psm1:193). So an account whose only activity is ORGANIZING Teams meetings
        # reads as completely idle here -- and this single gate feeds seven separate rendered
        # assertions below ("No M365 workload activity detected in report period"), on a Tier-1
        # scenario booking full AnnualCost at up to High confidence. 040-Dormant already guards
        # this way; this file had no such check anywhere.
        $hasHumanTeams050 = Test-HasHumanTeamsSignal -TeamsCalls $ctx.TeamsCalls -TeamsPrivateMsg $ctx.TeamsPrivateMsg -TeamsMeetingsOrganized $ctx.TeamsMeetingsOrganized

        # BF-073: EmailRead is a SEPARATE UserContext field (UserContext.psm1:177), not one of
        # EmailTotal's summands (:178 = Send + Receive), so ctx.HasAnyActivity never sees it.
        # This gate decides whether the account shows NO workload activity at all, and every
        # branch on its else-side asserts exactly that in prose while booking Tier-1 money --
        # a mailbox somebody is OPENING falsifies the claim. Same class as the gates 275:39 and
        # 265:31 already carry. Deliberately NOT added to the shared-mailbox-shape gates in
        # 030/040: a delegate-served mailbox is READ by design, so a read there is evidence FOR
        # the conversion, not against it (the split is what BF-073 turns on).
        # KEEP IN LOCKSTEP WITH 170:228 -- that branch's activity conjunct is written as this
        # gate's literal complement and the disjointness is test-pinned in both directions.
        $hasMailReads050 = [int]$ctx.EmailRead -gt 0
        # Audit finding 28: a meeting created or interacted with in the email report is use of the mailbox no counter above holds, so it
        # follows the mail-read exit here, in the gate and in the passive-sync test. Only a positive count counts (Get-LoaCalendarUseReading):
        # a measured zero, a blank or invalid cell and a missing column leave this route as it was. On a blank or invalid cell the scenario
        # engine then holds the booked card at EUR 0 (Set-LoaCalendarUnreadHold); here only the storage card's license advice reads it.
        # KEEP IN LOCKSTEP WITH 170, which carries the same term in its activity conjunct and in its sync-only wording predicate.
        $calendar050 = Get-LoaCalendarUseReading -Ctx $ctx
        $hasCalendarUse050 = $calendar050.Used

        # Audit-log PR 2 (spec 6.2): a person the Purview audit log shows at work -- a Power Apps launch, a flow or an agent authored, an agent
        # or Copilot interaction (agent authoring included: someone who builds agents without conversing with them is at work) -- is not an idle
        # account. ONE decision point, Helpers' Test-AuditLogHumanUse: it counts a positive only on a LOADED collection and only for a CONFIRMED
        # family (strict D1), so on a run where no family is confirmed it answers $false for every account and nothing below moves. Deliberately
        # NOT Get-HumanAppUseEvidence: that builder also carries Office on the web, Cloud PC hours and Power BI views, which this gate does not
        # read (HasAnyActivity covers the apps report), so the two would answer different questions.
        # KEEP IN LOCKSTEP WITH 170's $bf056AuditUse, the same call: that branch's activity conjunct is this gate's literal complement over the
        # audit axis too, and the lockstep Describe (Scenarios.Tests.ps1, BF-073) proves it exclusive and exhaustive.
        $hasAuditHumanUse050 = Test-AuditLogHumanUse -Ctx $ctx -Tenant $tenant

        # BF-133: HOISTED from the "Cloud PC or recent sign-in" right-size block below, which
        # the passive-sync branch inside the gate that follows can never reach -- that branch
        # returns first. Same two expressions, one definition, so
        # the abandoned-device reading and the right-size reading can never disagree about
        # whether this seat has a Cloud PC or a recent sign-in. Both are pure ctx reads, and
        # both guards are ordered so the [int] cast only runs on a present, non-empty value.
        $hasCloudPc = ($ctx.HasCpcEnterprise -or ($ctx.CpcStatus -and $ctx.CpcStatus -ne ''))
        # Run 20260903_135829: set ONLY by the Cloud PC arm's no-cheaper-target else branch and
        # read at the right-size block's Tier line AND by the COLD_STORAGE sibling card at the
        # end of the file (review round on PR #249: that sibling kept the definition's Priority
        # 50 and, on a released seat with a large mailbox, won the primary slot over 150's card
        # and carried the Cloud PC money into the Tier-1 'No Activity' partition). Hoisted here
        # so every path -- flat removal included -- reads an assigned value under StrictMode.
        $cpcSeatReleased050 = $false
        # CLASS FIX (2026-08-28): the former `-ne ''` term was DEAD for a same-day value.
        # DaysSinceSignIn is [object] holding [int] or "" (Classes.psm1:59), and PowerShell
        # coerces the empty string to 0 for that comparison, so `0 -ne ''` is FALSE.
        # Here that meant a user who signed in TODAY failed the recent-sign-in test and took the
        # flat full-cost removal instead of the right-size card -- worse treatment than someone
        # who signed in 29 days ago, on this repo's most expensive card class. Reproduced against
        # the real Evaluate block: DaysSinceSignIn=0 booked the full AnnualCost at High, while
        # DaysSinceSignIn=1 booked the right-size delta at Medium, same fixture otherwise.
        # Canonical idiom, shared with 150:127 and 215-WindowsLicenseWaste.ps1:50.
        $hasRecentSignIn = (-not [string]::IsNullOrWhiteSpace([string]$ctx.DaysSinceSignIn) -and [int]$ctx.DaysSinceSignIn -lt 30)

        # The held Cloud PC partnumbers, resolved ONCE for the two consumers below: the
        # passive-sync hand-off in the gate that follows, and the BF-132 price subtraction in
        # the right-size block. The pattern is 150-CloudPcUtilization.ps1:44's verbatim, zero-
        # width strip included -- 150 owns the Cloud PC's own assessment, so a partnumber the
        # two files disagree about is a money defect either way it drifts (a seat right-sized
        # against a licence 150 still assesses, or a seat handed to a scenario that refuses
        # it). Exactly one copy of the literal lives in this file and a source-scan drift guard
        # pins it equal to 150's.
        #
        # The pattern also matches the Windows 365 shared-pool part numbers (Windows_365_S_*), which the catalogue lists as tenant-level (a
        # pool bought for the tenant, never a per-user cost: Build-UserContext keeps them out of MonthlyCost). They STAY in this list: the
        # hand-off and the Frontline blockers (BF-163, Test-CpcRequiresSuitePrereq) are about what the seat depends on, and a pool member's
        # Cloud PC depends on the suite's prerequisites like any other. What they must not do is be PRICED or NAMED as part of a figure:
        # the right-size block below reads $cpcPriced050, the same list through Test-SkuIsAssessable (the class rule of 2026-10-12).
        $userCpcSkus050 = @($ctx.SkuList | ForEach-Object { $_ -replace '[\u200B\uFEFF]', '' } | Where-Object { $_ -match '^(CPC_|Windows_365_)' })
        $hasCpcSku050 = ($userCpcSkus050.Count -gt 0)

        # BF-169: ctx.HasAnyActivity ORs UsesDesktop / UsesWeb / UsesMobile (UserContext.psm1:646)
        # and $isPassiveSyncOnly below requires all three to be FALSE -- but UserContext leaves
        # all three $false for EVERY user when the m365AppDetail report did not download
        # (UserContext.psm1:126-146 sets them only inside `if ($app)`). So on such a run an
        # Office-web/mobile-only user with zero counters elsewhere falls out of the gate below
        # into the flat-removal branch's TIER-1 full-AnnualCost claim, and the abandoned-device
        # gate becomes strictly EASIER to satisfy -- both booking the whole licence on a premise
        # nothing measured, on the tool's most expensive card class.
        #
        # REPORT-level token, never ctx.M365App or the per-user 'M365AppPlatform' token: a
        # zero-activity user legitimately has no m365AppDetail row on a LOADED report, and that
        # absence is a measured zero (BF-109). Byte-identical read to 255:292 / 256:451 / 280:110.
        #
        # SCOPE: exactly the two arms that book FULL cost. The right-size arms further down
        # leave a cheaper licence on the seat and book only a delta (their NoActRightsizeSave
        # hatch semantics are untouched), and the entry gate at :81 and its literal complement
        # at 170:228 are likewise untouched -- this term is an additional guard on the two
        # full-cost outcomes, never a rewrite of what routes where. Note it needs no
        # "and every other signal is zero" qualifier on the flat branch: reaching the else side
        # of the gate below already means every measured counter is zero by construction.
        $m365AppMeasured050 = $tenant -and $tenant.ContainsKey('AvailableData') -and
                              (@($tenant.AvailableData) -contains 'M365AppUsageData')

        # What removing every license would do to a telephone service, and whether a telephone call was recorded (audit finding 32).
        $phone050 = Get-LoaTeamsPhoneGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($ctx.SkuList)

        # Check for any workload activity
        if ($ctx.HasAnyActivity -or $hasHumanTeams050 -or $hasMailReads050 -or $hasCalendarUse050 -or $hasAuditHumanUse050) {
            # -- Passive OneDrive Sync detection ("Ghost in the Machine") --
            # Sync client on abandoned device syncs in background - user looks "active" but isn't
            # BF-048: the human-Teams exclusion is load-bearing HERE too, not only on the gate
            # above. TeamsTotal excludes organized meetings, so without it a meeting organizer
            # who also has a syncing OneDrive would satisfy every clause and be reported as an
            # abandoned device -- swapping one false claim for another.
            # BF-073: the mail-read exclusion is load-bearing here for the same reason. This
            # branch claims the device is ABANDONED and books full AnnualCost at Tier 1; opening
            # mail is a human action, so a reader with a syncing OneDrive would otherwise satisfy
            # every clause. 170:287's sibling wording predicate already reads EmailRead on
            # exactly this reasoning ("reading mail is measured human activity").
            # Audit-log PR 2 (spec 6.2): the audit exclusion is load-bearing here for the same reason. A person launching
            # Power Apps or authoring a flow or an agent is not an abandoned device, whatever else the OneDrive client syncs; the term sits beside
            # the other two human-evidence exclusions, and it widens the gate above by the very same call.
            # Audit finding 30: SharePoint use is files viewed or edited, internal and external shares and page visits, not files
            # viewed alone. A person visiting pages or sharing a file is not an abandoned device. SPTotal sums those counts and
            # keeps a minus sign, so a malformed negative cell can cancel a positive one: the row's own cells are read beside it.
            $spReading050 = Get-LoaSharePointCountReading -Ctx $ctx
            $isPassiveSyncOnly = ($ctx.ODSynced -gt 0 -and $ctx.ODViewed -eq 0 -and $ctx.ODShared -eq 0 -and
                $ctx.EmailTotal -eq 0 -and $ctx.TeamsTotal -eq 0 -and $ctx.SPTotal -le 0 -and $spReading050 -ne 'Used' -and
                -not $hasHumanTeams050 -and -not $hasMailReads050 -and -not $hasCalendarUse050 -and -not $hasAuditHumanUse050 -and
                -not $ctx.UsesDesktop -and -not $ctx.UsesWeb -and -not $ctx.UsesMobile)
            # Audit finding 32 (owner, 2026-12-15): somebody who calls has not abandoned the device. The recorded call decides, not
            # the gate's state: a standalone voice license with calls reads Held.
            if ($isPassiveSyncOnly -and $phone050.CallsRecorded) { return $null }
            if ($isPassiveSyncOnly -and $ctx.AnnualCost -gt 0 -and $ctx.ActiveUser) {
                # BF-133 (a): a Cloud PC on this seat makes the Cloud PC the story, and
                # 150-CloudPcUtilization is the scenario that assesses it. 150 defers on the
                # PRESENCE of BACKGROUND_SYNC (150:31), so emitting a card here does two
                # damaging things at once: it books the whole licence on an abandoned-device
                # premise a provisioned Cloud PC contradicts, and it silences the only
                # assessment of the Cloud PC itself. Returning null leaves the seat to 150.
                #
                # Gated on the HELD SKU, deliberately NOT on $hasCloudPc: a hand-off predicate
                # must never be wider than the receiving scenario's accept predicate (PR #152),
                # and 150 accepts only on a CPC_/Windows_365_ partnumber in the SkuList
                # (150:44-45). $hasCloudPc's second disjunct, CpcStatus, comes from the Cloud PC
                # USAGE report, which outlives the licence -- a grace-period Cloud PC reports a
                # status with no partnumber left to hold. Handing that seat off meant 150
                # declined it too and NOBODY assessed it. Such seats deliberately fall through
                # to arm (b) or arm (c) below on their own sign-in recency; a genuine Enterprise
                # Cloud PC is unaffected, since UserContext.psm1:489 derives HasCpcEnterprise
                # from the very SkuList this reads.
                if ($hasCpcSku050) { return $null }

                # Audit finding 30: no SharePoint use shows here, which covers a measured zero, an account the SharePoint report
                # holds no row for, and a cell that is blank or unreadable. The card says which it is. No row or no count column
                # keeps the outcome below and discloses the gap; a cell that is present and cannot be read withholds the reclaim
                # for this account (the finding 26 and 27 convention for stored OneDrive data).
                $spNote050 = switch ($spReading050) {
                    'RowAbsent'    { " SharePoint use could not be verified: the SharePoint activity report holds no row for this account." }
                    'ColumnAbsent' { " SharePoint use could not be verified: the SharePoint activity report lacks an activity count column." }
                    'ValueUnread'  { " SharePoint use could not be verified: an activity count in the SharePoint report row for this account could not be read." }
                    default        { "" }
                }
                # "0 interactive" and "no files viewed/shared" are measurement claims. Without a SharePoint row of four zeros the
                # first is only what was recorded, and the second speaks for OneDrive alone.
                $spZeroWord050 = if ($spReading050 -eq 'Measured') { '0 interactive' } else { '0 recorded interactive' }
                $spFiles050 = if ($spReading050 -eq 'Measured') { 'files viewed/shared' } else { 'OneDrive files viewed/shared' }

                # BF-133 (b): a sign-in inside the last 30 days is measured evidence that
                # somebody is still using this account, which is the opposite of what the
                # abandoned-device claim below asserts -- and this branch previously read no
                # sign-in signal at all, so it booked full AnnualCost on a seat the right-size
                # block further down would have treated as active. The sync traffic is still
                # worth surfacing, so the card stays; only the reclaim claim goes.
                # TIER 2, NOT 1 -- OutputWriter's D5 rule reads an exact-zero Savings on a
                # Tier-1 rec as UNSET and falls back to the full AnnualCost, which would
                # re-book the very figure this arm removes.
                # Deliberately no Get-HoldDisclosure call: the helper's suffix qualifies
                # REMOVAL advice, and this arm gives none (BF-006 added it to the arm below
                # for exactly that reason).
                # BF-142: BOTH sync arms carry their own Category. Background sync is a
                # different finding from zero usage -- the account IS transmitting, which is
                # exactly what the heatmap's 'Zero M365 Usage' tile ("No app activity in
                # period") denies. While these recs kept the default 'No Activity' that tile
                # primary-matched them and booked their euros, leaving the Background Sync
                # Only tile listing the same users with no money. KEEP IN LOCKSTEP with
                # M365-Heatmap.ps1's '^background.sync.only$' tile CatKey and with the FIVE
                # SummaryEngine.psm1 sites that name 'Background Sync Only' beside
                # 'No Activity' (the exec Zero-M365-Usage row, the exec Tier-1 inclusion
                # list, the exec Tier-2 -notin EXCLUSION list -- the independent array whose
                # omission double-books across both subtotals -- and the .txt narrative's own
                # $noActivity* counters and $tier1Cats).
                # Every reconciled exec figure there is primary-category-partitioned, so a
                # category named at only some of those sites moves money silently.
                # COLD_STORAGE and NO_ACTIVITY deliberately keep 'No Activity'.
                if ($hasRecentSignIn) {
                    $rec = [Recommendation]::new()
                    $rec.Tag = 'BACKGROUND_SYNC'; $rec.Category = 'Background Sync Only'
                    $rec.Text = "User shows $spZeroWord050 M365 activity (no emails, chats, or $spFiles050), but OneDrive synced $(Get-LoaCountPhrase -Count $ctx.ODSynced -Singular 'file') in the background. The last Entra sign-in was $(Get-LoaCountPhrase -Count $ctx.DaysSinceSignIn -Singular 'day') ago, which contradicts the abandoned-device reading this pattern usually indicates.$spNote050 Review device status and whether the account is actively used -- no saving is claimed on this evidence."
                    $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
                    # Register item 50 (owner, 2026-12-31): no card under this tag that books nothing takes a package, because the only
                    # packaged action reclaims the license. The short summary stays as it was, except beside an unreadable SharePoint count
                    # (audit finding 30), where it asks to check the conditions first.
                    $rec.Metadata['RemediationIneligible'] = $true
                    if ($spReading050 -ne 'ValueUnread' -and $tenant -and $tenant['IncludeAssessmentText']) { $rec.Metadata.Presentation = @{ SummaryStands = $true } }
                    return $rec
                }

                # BF-169 (the BACKGROUND_SYNC half -- DECIDED to gate, not to leave alone).
                # $isPassiveSyncOnly above requires all three Uses* flags false, so an unread
                # apps report makes this gate strictly EASIER to satisfy, while the card it
                # renders claims "0 interactive M365 activity" and "an abandoned, powered-on
                # device" and books full AnnualCost at Tier 1. An Office web or mobile session
                # is precisely what falsifies both sentences -- a person working in Word on the
                # web with OneDrive syncing is the opposite of an abandoned device -- so the
                # premise is unestablished in exactly the way the (b) arm above already treats
                # as disqualifying, at the same severity and in the same money direction.
                #
                # Shape follows (b) verbatim: keep the card (the sync traffic is still worth
                # surfacing), drop only the reclaim claim, and emit at TIER 2 -- OutputWriter's
                # D5 rule reads an exact-zero Savings on a Tier-1 rec as UNSET and falls back
                # to the full AnnualCost, which would re-book the very figure this arm removes.
                #
                # The term is deliberately NOT folded into $isPassiveSyncOnly: that would make
                # the gate FAIL and drop the seat straight through the `return $null` at the
                # end of this block, deleting the finding instead of hedging it.
                #
                # Ordered AFTER the (b) recent-sign-in arm on purpose: a measured recent
                # sign-in is a stronger, fully-measured contradiction of the same claim, so
                # that arm keeps its wording byte-identical on an unread run.
                if (-not $m365AppMeasured050) {
                    $rec = [Recommendation]::new()
                    $rec.Tag = 'BACKGROUND_SYNC'; $rec.Category = 'Background Sync Only'
                    $rec.Text = "User shows 0 recorded interactive M365 activity (no emails, chats, or $spFiles050), but OneDrive synced $(Get-LoaCountPhrase -Count $ctx.ODSynced -Singular 'file') in the background. Microsoft 365 desktop, web and mobile app usage could not be measured this run (the Microsoft 365 Apps usage report was not collected), so an active Office web or mobile session cannot be ruled out -- and one would contradict the abandoned-device reading this pattern usually indicates.$spNote050 Review device status and whether the account is actively used -- no saving is claimed on this evidence."
                    $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
                    # Register item 50: no package here either, and the short summary stays, as on the arm above.
                    $rec.Metadata['RemediationIneligible'] = $true
                    if ($spReading050 -ne 'ValueUnread' -and $tenant -and $tenant['IncludeAssessmentText']) { $rec.Metadata.Presentation = @{ SummaryStands = $true } }
                    return $rec
                }

                # Audit finding 30: a SharePoint count that is in the row and cannot be read is not a zero, so the reclaim is
                # not booked. The card stays at Tier 2 (a Tier-1 zero would be re-booked at the full AnnualCost) and takes no
                # remediation package: the only packaged action under this tag reclaims the licence.
                if ($spReading050 -eq 'ValueUnread') {
                    $rec = [Recommendation]::new()
                    $rec.Tag = 'BACKGROUND_SYNC'; $rec.Category = 'Background Sync Only'
                    $rec.Text = "User shows $spZeroWord050 M365 activity (no emails, chats, or $spFiles050), but OneDrive synced $(Get-LoaCountPhrase -Count $ctx.ODSynced -Singular 'file') in the background.$spNote050 Review device status and whether the account is actively used -- no saving is claimed on this evidence."
                    $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
                    $rec.Metadata['RemediationIneligible'] = $true
                    return $rec
                }

                # BF-006: the flat-removal branch below already calls Get-HoldDisclosure --
                # this branch was the one removal-flavored path in this file that skipped it
                # entirely. Suffix appended, Confidence demoted on Demote=true; Savings stays
                # at full AnnualCost regardless (the helper never touches Savings itself).
                $hold050bg = Get-HoldDisclosure -Ctx $ctx -Tenant $tenant
                $rec = [Recommendation]::new()
                $rec.Tag = 'BACKGROUND_SYNC'; $rec.Category = 'Background Sync Only'
                $rec.Text = "User shows $spZeroWord050 M365 activity (no emails, chats, or $spFiles050), but OneDrive synced $(Get-LoaCountPhrase -Count $ctx.ODSynced -Singular 'file') in the background. This usually indicates an abandoned, powered-on device.$spNote050 Review device status and whether the account is actively used before considering license removal.$($hold050bg.Suffix)"
                $rec.Savings = $ctx.AnnualCost; $rec.Confidence = if ($hold050bg.Demote) { 'Review' } else { 'Medium' }; $rec.Tier = 1
                if ($tenant -and $tenant['IncludeAssessmentText']) { $rec.Metadata.Presentation = @{ VerifyHold=$hold050bg.Demote } }
                # Tier-1 stamping convention (tracker
                # 2026-09-01-tier1-supersede-vs-partial-claim, written down at OutputWriter's
                # Tier-1 override): whole AnnualCost, so the whole PAID stack. The three sibling
                # BACKGROUND_SYNC arms above are Tier 2 / Savings 0 and stay unstamped. NO
                # RIGHT-SIZE ARM IN THIS FILE MAY EVER BE STAMPED: those carry
                # Metadata.NoActRightsizeSave, an exact PARTIAL figure that names a delta and
                # not a licence, and the convention puts them outside itself for that reason.
                if ($rec.Savings -gt 0) { $rec.Metadata['FlaggedSkus'] = [string[]](Get-PaidSkuStack -Ctx $ctx -Tenant $tenant) }
                # Audit finding 37: the license goes, so the mailbox keeps the Exchange DLP right unless it is retired.
                $dlpGateBg050 = Get-LoaRemovalGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($ctx.SkuList)
                if ($dlpGateBg050.Blocked) {
                    Set-LoaRemovalHold -Rec $rec -Gate $dlpGateBg050 -RemovedSkus @($ctx.SkuList) `
                        -Lead "OneDrive synced $(Get-LoaCountPhrase -Count $ctx.ODSynced -Singular 'file') in the background and no other activity was recorded.$spNote050 Review device status and whether the account is actively used." `
                        -Keep "$($hold050bg.Suffix)"
                }
                return $rec
            }
            return $null
        }

        if (-not $ctx.ActiveUser -or $ctx.AnnualCost -le 0) { return $null }

        # Deep-review Task 5 (DR-004b): hoisted here (was branch-local, computed only
        # inside the CPC/non-Enterprise E1 sub-branch below) so BOTH the E1 downgrade
        # branch and the flat-removal branch below can read it -- Test-ExoDataVerified is
        # a cheap, side-effect-free lookup, so a single computation up front avoids
        # evaluating it twice while keeping both consumers in sync.
        $exoDataVerified050 = Test-ExoDataVerified -Tenant $tenant -Ctx $ctx

        # Determined-inapplicable is not the same as unmeasured (PR #125 sweep): an account
        # with no Exchange Online mailbox cannot carry an M365 hold or cloud archive at all,
        # so the hold question below is CLOSED for it rather than genuinely unanswered.
        $holdAnswered050 = Test-HoldQuestionAnswered -Ctx $ctx

        $results = [System.Collections.Generic.List[Recommendation]]::new()

        # BF-165: HOISTED here, above the contextual-note builders, from immediately inside
        # the right-size `if` further down (where BF-151 originally set it). The two notes
        # built below close with advice about REMOVING the licence, and every card the
        # right-size block emits keeps one -- so the notes have to know which form of the
        # card they are about to be spliced into, and that is exactly the question this flag
        # already answers for $coldLicenceAdvice at the end of the file.
        #
        # The value is the right-size block's own condition, evaluated at a point where none
        # of its three inputs has changed since: $hasCloudPc / $hasRecentSignIn are pure ctx
        # reads resolved once near the top of Evaluate (BF-133), and $ctx.AnnualCost is never
        # mutated in this scenario. So "will fire" and "did fire" are the same answer, the
        # flat-removal branch still reads $false, and the COLD_STORAGE block at the end --
        # which reads the flag on EVERY path, and would throw on an unassigned read under
        # Set-StrictMode -- is unaffected.
        $rightSize050Fired = (($hasCloudPc -or $hasRecentSignIn) -and $ctx.AnnualCost -gt 0)

        # -- Build contextual notes --
        # Storage warning
        $storageWarning = ""
        # Task 7 fabricated-measurement guard (mirrors 190's identical fix): the mailbox
        # component is suppressed UNCONDITIONALLY once $holdAnswered050 is true, not only
        # when MailboxSizeMB happens to be null -- nothing in Build-UserContext's real
        # pipeline can produce a non-null MailboxSizeMB alongside a determined no-cloud-
        # mailbox account (MailboxSizeMB > 0 forces Get-LoaMailboxLocation to 'Cloud'
        # before recipient type is ever consulted), but a hand-built context could still
        # carry a leftover value, and rendering "user has data (mailbox: X GB)" beside
        # Get-NoCloudMailboxHoldNote's "no ... cloud archive applies to it" would
        # self-contradict it. The OneDrive component is untouched -- OneDrive storage is
        # independent of the Exchange Online mailbox determination.
        #
        # Final whole-branch review (F1): the OUTER gate below (whether $storageWarning
        # fires at all) keeps the >100 threshold this task's own comment describes, but the
        # INNER component tests -- which figures get LISTED once the note fires -- must stay
        # at the pre-existing >0 threshold. Collapsing both onto the same >100 test was a
        # silent regression on the measured-cloud population this task never intended to
        # touch: it dropped a component whose value sat between 0 and 100 (e.g. a 50 MB
        # mailbox next to a 3 GB OneDrive) even though the note itself still fired on the
        # OTHER component's size.
        $mailboxOverGate050 = (-not $holdAnswered050) -and $null -ne $ctx.MailboxSizeMB -and $ctx.MailboxSizeMB -gt 100
        $odOverGate050 = $null -ne $ctx.ODStorageMB -and $ctx.ODStorageMB -gt 100
        if ($mailboxOverGate050 -or $odOverGate050) {
            $storageParts = @()
            $mailboxHasData050 = (-not $holdAnswered050) -and $null -ne $ctx.MailboxSizeMB -and $ctx.MailboxSizeMB -gt 0
            $odHasData050 = $null -ne $ctx.ODStorageMB -and $ctx.ODStorageMB -gt 0
            if ($mailboxHasData050) { $storageParts += "mailbox: $([math]::Round($ctx.MailboxSizeMB / 1024, 1)) GB" }
            if ($odHasData050) { $storageParts += "OneDrive: $([math]::Round($ctx.ODStorageMB / 1024, 1)) GB" }
            if ($storageParts.Count -gt 0) {
                # BF-165: PARALLEL forms, chosen by $rightSize050Fired -- the $coldLicenceAdvice
                # idiom at the end of this file. Every card the right-size block emits KEEPS a
                # licence on the account (a replacement suite, or the current one on the blocked
                # and no-figure arms), so "before removing the license" was advice about an
                # action that card does not propose -- the class-(c) contradictory-advice
                # defect. The data concern itself is real on both forms and stays: on a
                # right-size the risk is that the cheaper plan's mailbox/OneDrive quotas and
                # retention are smaller than what this account is already storing. The removal
                # form is byte-identical to its pre-BF-165 self (it carries pinned tests).
                $storageWarning = if ($rightSize050Fired) {
                    " Note: user has data ($($storageParts -join ', ')) -- verify the replacement plan's storage and retention limits cover it before changing the license."
                } else {
                    " Note: user has data ($($storageParts -join ', ')) -- verify data retention before removing the license."
                }
            }
        }

        # Power Platform caveat. 2026-10-25: Microsoft's part numbers ("Product names and service plan identifiers for licensing"):
        # Power Apps Premium, the Power Automate per user plan and its departmental spelling, Power Automate Premium, the Power Apps
        # per app plan, and the government edition of each (the departmental plan has none). The two spellings that stood here,
        # POWER_AUTOMATE_PER_USER and POWER_AUTOMATE_PREMIUM, are on no Microsoft list, so a real Power Automate holder never got this note.
        $powerPlatSkus = @("POWERAPPS_PER_USER","POWERAPPS_PER_USER_GCC","FLOW_PER_USER","FLOW_PER_USER_GCC","FLOW_PER_USER_DEPT",
                           "POWERAUTOMATE_ATTENDED_RPA","POWERAUTOMATE_ATTENDED_RPA_GCC","POWERAPPS_PER_APP","POWERAPPS_PER_APP_GCC")
        $userPowerPlatSkus = @($ctx.SkuList | Where-Object { $_ -in $powerPlatSkus })
        $powerPlatNote = ""
        if ($userPowerPlatSkus.Count -gt 0) {
            $ppNames = ($userPowerPlatSkus | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join "; "
            # PR S3 (Task 3, the round-4 D8 residual): PARALLEL forms keyed on
            # $rightSize050Fired, exactly like $storageWarning above and $complianceNote
            # below (BF-165, PR #189). Every card the right-size block emits KEEPS a licence
            # on the account, so "before removing" was advice about an action that card does
            # not propose -- the class-(c) contradictory-advice defect. The fact the note
            # exists to carry (server-side flows are invisible to M365 app activity, so the
            # zero-activity reading may understate real use) is true on both forms and is
            # unchanged; only the action the reader is pointed at follows the card. The
            # removal form is byte-identical to its pre-S3 self (it carries a pinned test).
            #
            # Audit-log PR 2 (spec 6.2): the note is THREE-state, from Helpers' Get-PowerPlatformUseClause over the three families the log speaks for.
            #   Unread        the log cannot speak (no loaded collection, a family not confirmed or never observed, an unreadable count): TODAY'S two
            #                 sentences, byte for byte, in both forms -- pinned per form.
            #   Positive      unreachable in these arms: the activity gate above took every account the log shows at work (Test-AuditLogHumanUse reads
            #                 the same eligible positives), so such an account never gets here. It reads the Unread wording rather than a third text.
            #   ObservedZero  the log shows none of the three kinds of event but its coverage was not established (no coverage statement, or an
            #                 incomplete read): the absence is said with its limit, and the caveat that this collector's blind spots remain is kept.
            #   MeasuredZero  the same, with the coverage established: the absence is said plainly and the verification is narrowed to the blind
            #                 spots (what this collector does not read: flow runs and model-driven app use), never dropped.
            # The Review demotion on the Tier-1 arms (the Confidence lines below) reads $powerPlatNote's presence, and the note is non-empty in every
            # state, so a zero from the log never raises confidence above Review (spec 3.6). The measured note has no removal verb to key, so it is one
            # form on both paths, like the Copilot note's measured state below. The second sentence of both new notes names its subject ("this audit")
            # outright: the renderer sets the note's first sentence (the callout) AFTER the bullets, so a "not in the log either" would be read before the sentence it refers to.
            $ppUse050 = Get-PowerPlatformUseClause -Ctx $ctx -Tenant $tenant -Families @('powerapps', 'flow', 'copilot')
            $ppAction050 = if ($rightSize050Fired) { 'changing the license' } else { 'removing' }
            $powerPlatNote = if ($ppUse050.State -eq 'ObservedZero') {
                " Note: user holds $ppNames -- $($ppUse050.Absence), but it may not cover every environment. Flow runs and model-driven app use are not read by this audit, so review usage in the Power Platform admin center before $ppAction050."
            } elseif ($ppUse050.State -eq 'MeasuredZero') {
                " Note: user holds $ppNames -- $($ppUse050.Absence). Flow runs and model-driven app use are not read by this audit, so verify those in the Power Platform admin center if the account relies on them."
            } elseif ($rightSize050Fired) {
                " Note: user holds $ppNames -- Power Automate flows and Power Apps run server-side without generating M365 app activity. Review usage via Power Platform admin center before changing the license."
            } else {
                " Note: user holds $ppNames -- Power Automate flows and Power Apps run server-side without generating M365 app activity. Review usage via Power Platform admin center before removing."
            }
        }

        # Copilot caveat: what the Copilot usage report says about this same user (T3, reworked by audit finding 31). It covers
        # every Copilot surface of a licensed user, web Copilot Chat included, so a measured zero corroborates the finding.
        # Recent use has no note here: Invoke-Scenarios holds the whole card on it (Helpers' Set-LoaCopilotUseHold).
        #   measured, no use in the period -> corroborates; no demotion. An older date is named.
        #   measured, no row for the user  -> said plainly; the booking is kept (06b is on hold).
        #   not measured (the report failed to download this run) -> honest hedge, Review.
        $copilotNote = ""
        $copilotDemotes = $false
        # Leading comma forces the empty-array else-branch to stay a real array rather than
        # collapse to $null -- the same PowerShell 7.6.2 if/else tail-expression quirk this
        # file's New-Object HashSet fallback avoids above also affects a bare @() tail (see
        # 100-CopilotAdoption.ps1). Currently harmless here since `-in $null` safely returns
        # $false, but kept consistent so it doesn't silently break if this is ever consumed via
        # .Contains()/.Count instead.
        $copilotSkuSets = if ($tenant -and $tenant.SkuData) {
            @($tenant.SkuData.CopilotProductivitySkus) + @($tenant.SkuData.CopilotBusinessSkus)
        } else { , @() }
        $hasCopilot = @($ctx.SkuList | Where-Object { $_ -in $copilotSkuSets }).Count -gt 0
        if ($hasCopilot) {
            $copilotUse050 = Get-LoaCopilotUse -Usage $ctx.CopilotUsage
            # Same CopilotData-token gate 100-CopilotAdoption uses: absent when the volatile
            # Copilot report failed to download (ctx.CopilotUsage is then null and "no
            # activity" is unmeasured, not confirmed).
            $copilotMeasured050 = ($tenant -and $tenant.ContainsKey('AvailableData') -and @($tenant.AvailableData) -contains 'CopilotData')
            # PR S3 (Task 3, the round-4 D8 residual): the unmeasured state closes with an action, so it takes the
            # $rightSize050Fired PARALLEL forms (the $storageWarning / $complianceNote idiom). The measured states name no
            # action, so they stay a single form on both paths.
            if ($copilotMeasured050) {
                $copilotNote = if ($copilotUse050.State -eq 'NoRow') {
                    " Note: the Copilot usage report has no row for this account, so it neither shows nor rules out Copilot use."
                } elseif ($copilotUse050.LastOldDate) {
                    " Note: the Copilot usage report shows no use in its period. $($copilotUse050.Sentence)"
                } else {
                    " Note: Copilot usage was also measured for this account across all Copilot surfaces (including web Copilot Chat) and none was found, consistent with the zero-activity reading."
                }
            } else {
                $copilotNote = if ($rightSize050Fired) {
                    " Note: user holds a Copilot license, but the Copilot usage report was not collected this run, so Copilot activity could not be measured -- verify Copilot usage before changing the license."
                } else {
                    " Note: user holds a Copilot license, but the Copilot usage report was not collected this run, so Copilot activity could not be measured -- verify Copilot usage before removing."
                }
                $copilotDemotes = $true
            }
        }

        # Compliance conflict: warn when removing license would LOSE CA/MDO coverage
        $complianceNote = ""
        # The note below warns that removing the licence would lose Conditional Access coverage the PERSON has, so the Entra ID P1 it names is read from the licences that cover the
        # person: a Teams Rooms licence is a DEVICE licence, and the P1 in its row is not one (owner ruling 2026-11-21, rooms follow-up 2; Helpers' Get-LoaPersonalEffectiveSkuSet,
        # which is the account's own set for a room device and for an account with no Teams Rooms licence). The Defender leg keeps the account's own set: no Teams Rooms row names it.
        $personalSet050 = Get-LoaPersonalEffectiveSkuSet -Ctx $ctx -Tenant $tenant
        $hasEntraP1 = ($personalSet050.Contains("AAD_PREMIUM") -or $personalSet050.Contains("AAD_PREMIUM_P2"))
        $hasDefenderForO365 = ($ctx.EffectiveSkuSet.Contains("ATP_ENTERPRISE") -or $ctx.EffectiveSkuSet.Contains("THREAT_INTELLIGENCE"))
        if (($ctx.CaPolicies -and $hasEntraP1) -or ($ctx.MdoCoverageNonBuiltIn -and $hasDefenderForO365)) {
            $loseParts = @()
            # BF-165: the right-size form needs a DIFFERENT sentence, not a trimmed verb. The
            # removal form's whole content is "removing this license would remove X -- exclude
            # the user first, or retain the license", and on a card that already retains a
            # licence every clause of that is void, not just its verb. What IS still true on a
            # right-size is that the REPLACEMENT plan has to carry the same entitlement, which
            # is 110-ComplianceGaps' own settled posture (it zeroes and discloses rather than
            # restating the buy). So each leg is rendered twice: once naming what the current
            # licence provides (removal), once naming what the replacement must carry.
            $keepParts = @()
            if ($ctx.CaPolicies -and $hasEntraP1) {
                $caLabel = if ($personalSet050.Contains("AAD_PREMIUM_P2")) { "P2" } else { "P1" }
                $loseParts += "Conditional Access (current license provides Entra ID $caLabel)"
                # The REQUIREMENT stays P1 regardless of what the current stack provides
                # (cubic PR #189 P2): this leg gates on general CA policy scope, which Entra
                # ID P1 satisfies -- a stack that happens to bundle P2 does not raise what
                # the replacement must carry. The lose-form above states the stack fact.
                $keepParts += if ((Get-LoaCaEvidenceView $ctx).General.Note) { "possible Conditional Access requirement (Entra ID P1)" } else { "Conditional Access (requires Entra ID P1)" }
            }
            if ($ctx.MdoCoverageNonBuiltIn -and $hasDefenderForO365) {
                $mdoLabel = if ($ctx.EffectiveSkuSet.Contains("THREAT_INTELLIGENCE")) { "MDO P2" } else { "MDO P1" }
                $loseParts += "Defender for Office 365 (current license provides $mdoLabel)"
                # Same rule: MdoCoverageNonBuiltIn evidences P1-level policy scope.
                $keepParts += "Defender for Office 365 (requires MDO P1)"
            }
            $keepWord = if ($keepParts.Count -gt 1) { "those entitlements" } else { "that entitlement" }
            $complianceNote = if ($rightSize050Fired) {
                " Note: this account is in scope for $($keepParts -join ' and ') -- the replacement plan must still carry $keepWord to preserve the coverage, or the account must be excluded from these policies first."
            } else {
                " Note: removing this license would remove $($loseParts -join ' and ') coverage. Exclude the user from these policies first, or retain the license."
            }
        }

        # -- Cloud PC or recent sign-in: right-size instead of remove --
        # BF-133: $hasCloudPc / $hasRecentSignIn are now defined once, near the top of
        # Evaluate, so the passive-sync branch above reads the same two answers this block
        # does. Nothing between the two points mutates the ctx fields they read.
        # BF-151: EVERY card this block can emit leaves a licence on the account -- the E3 and
        # E1 swap arms name a replacement suite, the $e1ReviewOnly "not viable" arm proposes
        # no change at all, and the no-figure arm asks whether the CURRENT suite is justified
        # -- so neither the COLD_STORAGE card at the end of the file nor the contextual notes
        # above may close with removal advice on any of them.
        # BF-165: $rightSize050Fired is now assigned ONCE, above the note builders, from this
        # exact condition (see the comment there); the flat-removal branch below still reads
        # it as $false.
        # HOISTED out of the right-size block (CodeRabbit #241, Major -- CONFIRMED by
        # reproduction). The suite-less determination and the card built from it were both
        # inside `if ($rightSize050Fired)`, so they only ever ran for an account that had
        # signed in within 30 days or held a Cloud PC. The same a user stack at
        # DaysSinceSignIn = 45 -- neither "recent" nor dormant, on a tenant configured with a
        # larger -InactiveSignInDays -- walked past the guard into the flat-removal branch and
        # booked the FULL EUR 351.60/yr. Verified before and after against the real Evaluate.
        #
        # These reads are pure ($tenant / $ctx only, nothing between here and their old site
        # mutates them), so hoisting changes no right-size behaviour; it only makes the answer
        # available to the flat-removal branch as well.
        $noActBaseSku = $null
        $noActSkuData = if ($tenant) { $tenant.SkuData } else { $null }
        if ($noActSkuData) {
            $noActPremiumSet = Get-PremiumSuiteSet -SkuData $noActSkuData -IncludeBusinessFamily
            $noActBaseSku = $ctx.SkuList | Where-Object { Test-IsPremiumSuite -Sku $_ -Set $noActPremiumSet -SkuData $noActSkuData } | Select-Object -First 1
        }
        $noActNoTeams = Test-SkuIsNoTeams -Sku $noActBaseSku -SkuData $noActSkuData

        # Test-IsPremiumSuite is the right question for "which suite do we downgrade", but it
        # is NOT the right question for "is this stack nothing but add-ons". SPE_E3_RPA1 is
        # Microsoft 365 E3 - Unattended License at EUR 84.00/mo -- a full E3 suite by price and
        # by name -- yet it answers False, deliberately: it is off premiumSuites and its
        # catalogue row is pinned ABSENT by FU-24. Calling it "an add-on" would be plainly
        # false to any reader of the card. A catalogue-knownness probe cannot separate the two
        # either (measured: NEITHER Project, Power BI, Visio NOR SPE_E3_RPA1 carries a
        # suiteIncludes row or a capability profile -- add-ons legitimately have none).
        #
        # So the unattended class is excluded by the membership rule 274-UnattendedRpaReview
        # already vetted (274:135-136), rather than a second private spelling of it. Its
        # holders keep the behaviour they have today: this scenario's treatment of unattended
        # RPA licences is its own money question (the repo's position at 255/256/270 is that
        # their usage is deliberately unobservable), and it is not this PR's to answer.
        $noActUnattended050 = @($ctx.SkuList | Where-Object {
            $clean050 = $_ -replace '[\u200B\uFEFF]', ''
            ($clean050 -notmatch '(?i)^POWERAUTOMATE') -and ($clean050 -match '(?i)(unattended|_RPA1(_|$))')
        }).Count -gt 0
        $noActAddonOnly050 = ((-not $noActBaseSku) -and (-not $noActUnattended050))

        # ONE text, TWO emission sites (right-size and flat-removal). Built here rather than
        # duplicated, because a private second copy is exactly the drift that hid BF-008.
        $naStack050 = ($ctx.SkuList | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join '; '
        # B7 (run 20260903_100239): Microsoft 365 F1 is not an add-on -- it is a frontline
        # SUITE, and this arm called it one on a live card. The catalogue answers the
        # question: a held SKU whose capability profile (held spelling first, alias-resolved
        # second -- Get-PlanCapabilities) carries Tier = 'Frontline' (DESKLESSPACK / M365_F1 /
        # SPE_F1 and their EEA/COMM spellings) is a suite, never an add-on. TWO frontline
        # wordings, because the spec's "no cheaper rung" is true of F1 ONLY: Microsoft 365 F1
        # is the floor of the frontline ladder, but F3 (SPE_F1 / DESKLESSPACK) has F1 beneath
        # it -- 265-F3ToF1Downgrade exists for exactly that step -- so a stack holding any F3
        # spelling is told that its frontline suite is not right-sized HERE, and nothing
        # about rungs. The add-on usage-report sentence renders only while the stack holds
        # something that IS an add-on (a frontline-only stack has no Project or Visio for it
        # to be about). Text only.
        $naFrontline050 = @($ctx.SkuList | Where-Object {
            if ([string]::IsNullOrWhiteSpace($_) -or -not $noActSkuData) { return $false }
            $capsNa050 = Get-PlanCapabilities ($_ -replace '[\u200B\uFEFF]', '')
            ($capsNa050 -is [hashtable]) -and $capsNa050.ContainsKey('Tier') -and ("$($capsNa050['Tier'])" -eq 'Frontline')
        })
        $naHasFrontline050 = $naFrontline050.Count -gt 0
        $naF1Only050 = $naHasFrontline050 -and (@($naFrontline050 | Where-Object {
            (Resolve-SkuCanonicalBase -Sku ($_ -replace '[\u200B\uFEFF]', '') -SkuData $noActSkuData) -ne 'M365_F1'
        }).Count -eq 0)
        $naHasAddon050 = @($ctx.SkuList | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }).Count -gt $naFrontline050.Count
        $naAddonReportNote050 = if ($naHasAddon050) { " Some add-ons, Project and Visio among them, publish no per-user usage report, so an absence of workload activity does not establish that they are unused." } else { "" }
        $noActAddonOnlyText050 = if ($noActSkuData -and $naF1Only050) {
            "No M365 workload activity was measured for this account, and it holds no suite that a cheaper plan could replace -- the licenses here ($naStack050) have no cheaper rung.$naAddonReportNote050 Review with the account's owner whether these licenses are still needed."
        } elseif ($noActSkuData -and $naHasFrontline050) {
            "No M365 workload activity was measured for this account, and the licenses here ($naStack050) include a frontline suite that this check does not right-size.$naAddonReportNote050 Review with the account's owner whether these licenses are still needed."
        } elseif ($noActSkuData) {
            "No M365 workload activity was measured for this account, and it holds no suite that a cheaper plan could replace -- the licenses here are add-ons ($naStack050).$naAddonReportNote050 Review with the account's owner whether these licenses are still needed."
        } else {
            "No M365 workload activity was measured for this account. The license catalogue was not available on this run, so whether a cheaper plan could replace what this account holds ($naStack050) could not be established. Review with the account's owner whether these licenses are still needed."
        }

        if ($rightSize050Fired) {
            $activityDetail = @()
            if ($hasCloudPc) {
                $cpcLastNote = if ($ctx.CpcDaysSinceSignIn) { "last Cloud PC connection $(Get-LoaCountPhrase -Count $ctx.CpcDaysSinceSignIn -Singular 'day') ago" } else { "Cloud PC provisioned" }
                $activityDetail += $cpcLastNote
            }
            if ($hasRecentSignIn) { $activityDetail += "last Entra sign-in $(Get-LoaCountPhrase -Count $ctx.DaysSinceSignIn -Singular 'day') ago" }
            $activityStr = $activityDetail -join '; '

            # CRITICAL 1 (PR-A final wave): the gate above is a DISJUNCT --
            # $rightSize050Fired = (($hasCloudPc -or $hasRecentSignIn) -and AnnualCost > 0) --
            # and $activityDetail only receives the "last Entra sign-in ..." element when
            # $hasRecentSignIn is true. So every lead below has to say WHICH of the two inputs
            # actually fired: a Cloud-PC-only seat with DaysSinceSignIn = 400, or with no
            # sign-in ever recorded, was rendering "the account signed in recently (Cloud PC
            # provisioned)" -- a specific, checkable claim its own parenthetical contradicts.
            # ONE clause, selected from the already-computed flag and shared by all nine leads,
            # so the claim cannot drift away from its evidence again. The else arm is safe by
            # construction: -not $hasRecentSignIn inside this block implies $hasCloudPc.
            $noActEvidenceClause050 = if ($hasRecentSignIn) {
                "the account signed in recently ($activityStr)"
            } else {
                "a Cloud PC is assigned to the account ($activityStr)"
            }
            if ($phone050.CallsRecorded) { $noActEvidenceClause050 += " and $(Get-LoaCountPhrase -Count $phone050.CallCount -Singular 'telephone call was' -Plural 'telephone calls were') recorded" }

            # BF-132: $ctx.MonthlyCost is the sum of EVERY held SKU, so a held Cloud PC's own
            # price sat inside both right-size deltas below -- while the same sentence tells the
            # reader the E3 target "meets Cloud PC prerequisites", i.e. the Cloud PC STAYS.
            # Keep-the-add-on language, remove-the-add-on money. Subtract the Cloud PC subtotal
            # from the stack before the target price so each delta measures only the suite swap
            # actually being proposed. Scoped to this right-size block on purpose: the
            # flat-removal branch further down removes the WHOLE stack, Cloud PC included, so
            # its full-AnnualCost figure is correct as it stands.
            # $userCpcSkus050 is resolved once near the top of Evaluate (BF-133), where the
            # passive-sync hand-off reads the same list -- see the comment there for why the
            # pattern literal must stay a single copy kept equal to 150's.
            $cpcMonthly050 = [decimal]0
            $cpcPriced050 = @($userCpcSkus050 | Where-Object { Test-SkuIsAssessable -Sku $_ })
            foreach ($cpcSku050 in $cpcPriced050) { $cpcMonthly050 += Get-SkuMonthlyPrice $cpcSku050 }
            # Disclosure built from the amount ACTUALLY subtracted, never from the presence of a
            # Cloud PC SKU (256's rule): an unpriced Cloud PC row moves no money, and narrating a
            # "EUR 0.00/mo excluded" would be false precision. Rendered only beside the branches
            # that quote a savings figure -- with no figure on the card there is nothing for the
            # exclusion to refer to, which is the dangling-reference class this repo already
            # fixed once in its callout notes.
            $cpcRetainedNote050 = ""
            if ($cpcMonthly050 -gt 0) {
                $cpcNames050 = ($cpcPriced050 | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join '; '
                $cpcCostWord050 = if ($cpcPriced050.Count -gt 1) { 'their combined cost' } else { 'its cost' }
                $cpcRetainedNote050 = " Note: the account also holds $cpcNames050, which this right-size keeps in place -- $cpcCostWord050 ($([char]0x20AC)$($cpcMonthly050.ToString('N2', [cultureinfo]::InvariantCulture))/mo) is excluded from the savings figure."
            }

            $rec = [Recommendation]::new()
            $e1ReviewOnly = $false
            # FU-15: set by either right-size arm when the Microsoft 365 Apps usage report was
            # not collected this run. Initialised here because Set-StrictMode makes an
            # unassigned read throw, and the Confidence ternary at the end of this block reads
            # it on EVERY path (including the arms that never touch it).
            $rsAppsUnmeasured050 = $false
            # BF-091: both right-size targets below (M365 E3 on the Cloud PC leg, Office 365 E1
            # on the other) were hardcoded WITH-Teams literals, so a customer who deliberately
            # unbundled Teams was quoted a delta against a product that re-bundles it -- and,
            # since every no-Teams edition is cheaper, the quoted figure UNDERSTATED the saving.
            #
            # This scenario has no held-base concept of its own: it books a stack-level collapse
            # ($ctx.MonthlyCost, less any retained Cloud PC per BF-132 above, minus the target),
            # never identifying which suite the user holds. So the source's Teams position is
            # derived the same way 080-FrontlinePipeline finds its own subject --
            # Get-PremiumSuiteSet + Test-IsPremiumSuite, first match -- and then
            # read by the shared name-based predicate. NAME-based, not a suiteIncludes TEAMS1
            # read, for exactly the reason 080 documents: this source set is OPEN and admits
            # DEVELOPERPACK_E5, whose catalogue entry is missing TEAMS1 in error.
            #
            # An add-on-only stack finds no base, Test-SkuIsNoTeams answers $false for a null
            # SKU, and the with-Teams (DEARER) target is kept -- unknown must never be the
            # value that lets a larger figure through (the BF-066 rule). Purely additive: a
            # user with no premium suite gets byte-identical output.
            #
            # MONEY NOTE: the Cloud PC leg stamps Metadata['NoActRightsizeSave'], which is
            # OutputWriter's exact-figure hatch and REPLACES the row total -- a target change
            # here moves the whole reported saving for the row, not one card's contribution.
            # Guarded on the catalogue being present: this scenario is reachable with an
            # entirely absent $tenant.SkuData (its own FreeSkuSet fallback above exists for
            # exactly that), and Invoke-Scenarios SWALLOWS an Evaluate that throws -- an
            # unguarded call here would silently delete the whole NO_ACTIVITY finding rather
            # than fail loudly. No catalogue means no base, which means the with-Teams
            # (dearer) target, which is the conservative answer.

            # Sol review (PR #241): the same defect this PR fixes for add-on-ONLY stacks was
            # live one shape wider. Both right-size legs priced the swap as
            # (MonthlyCost - cpcMonthly050) - targetPrice, and MonthlyCost is the WHOLE stack --
            # so an ENTERPRISEPACK + PROJECTPROFESSIONAL holder had Project Plan 3's price booked
            # as savings for a move to Office 365 E1, which contains no Project. The suite is the
            # only licence the target replaces; every other held licence survives the swap and
            # its cost was never this swap's to claim. Exactly the reasoning BF-132 already
            # applied to the Cloud PC subtotal, generalised to the rest of the stack.
            #
            # UNGATED, and the first draft's $noActBaseSku gate was wrong (local review). That
            # gate reasoned "no base suite means nothing to carve the add-ons away FROM", which
            # confused BF-132's Cloud PC carve-out ($cpcMonthly050, a separate variable) with
            # this one. The Cloud-PC-with-no-suite population is precisely the E3 arm below, so
            # gating on a base suite left that arm holding the whole defect: a
            # CPC_E_2C_4GB_128GB + PROJECTPREMIUM account was told to "consider Microsoft 365
            # E3" at EUR 157.56/yr, when E3 does not contain Project and the post-swap stack
            # (E3 39.67 + Project 52.80 = 92.47/mo) costs MORE than the 86.40/mo it replaces --
            # a booked saving on a move that raises spend. Reproduced against the real Evaluate.
            #
            # Still additive where it should be: a plain single-suite holder and a Cloud-PC-only
            # holder both carve out nothing, since the filter drops the base suite and every
            # CPC_/Windows_365_ spelling. With $noActBaseSku null the `-ne` comparison simply
            # keeps every non-Cloud-PC licence, which is the correct answer for that arm.
            #
            # Deliberately carves out an add-on the TARGET may itself subsume (a standalone the
            # target bundles), which under-claims rather than over-claims. That is the repo's
            # standing direction, and the redundant-hold question belongs to 070-DuplicateDetection.
            # A tenant-level or unassessed (Dynamics 365 app) licence is priced but is NOT in $ctx.MonthlyCost (Build-UserContext keeps
            # both out), so it is no add-on to carve out of it: subtracting its price from a cost it was never in took the right-size
            # away from a suite beside a Dynamics licence (371.64 -> 0) and 135 then booked the whole licence. Test-SkuIsAssessable,
            # the class rule of 2026-10-12, filters the list the amount, the names and the plural all read.
            $addonMonthly050 = [decimal]0
            $addonSkus050 = @($ctx.SkuList | Where-Object {
                $_ -ne $noActBaseSku -and
                ($_ -replace '[\u200B\uFEFF]', '') -notmatch '^(CPC_|Windows_365_)' -and
                (Test-SkuIsAssessable -Sku $_)
            })
            foreach ($addonSku050 in $addonSkus050) { $addonMonthly050 += Get-SkuMonthlyPrice $addonSku050 }
            # Disclosure follows the amount ACTUALLY subtracted, never the presence of an add-on
            # (the $cpcRetainedNote050 rule directly above): an unpriced add-on moves no money and
            # narrating "EUR 0.00/mo excluded" would be false precision.
            $addonRetainedNote050 = ""
            if ($addonMonthly050 -gt 0) {
                $addonNames050 = ($addonSkus050 | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join '; '
                $addonCostWord050 = if ($addonSkus050.Count -gt 1) { 'their combined cost' } else { 'its cost' }
                $addonRetainedNote050 = " Note: the account also holds $addonNames050, which a suite swap does not replace -- $addonCostWord050 ($([char]0x20AC)$($addonMonthly050.ToString('N2', [cultureinfo]::InvariantCulture))/mo) is excluded from the savings figure."
            }
            if ($ctx.HasCpcEnterprise) {
                # CPC Enterprise: recommend E3 (minimum suite with all CPC prerequisites).
                # Microsoft_365_E3_(no_Teams) carries INTUNE_A + AAD_PREMIUM + ATP_ENTERPRISE,
                # byte-identical to SPE_E3, so the Cloud PC prerequisite claim survives the swap.
                $e3TargetSku = if ($noActNoTeams) { 'Microsoft_365_E3_(no_Teams)' } else { 'SPE_E3' }
                $e3TargetName = Resolve-SkuFriendlyName $e3TargetSku
                $e3Price = Get-SkuMonthlyPrice $e3TargetSku
                # Price guard (R9): an unpriced target makes $netSave the whole stack cost.
                # Falls to the else arm below, whose wording states no figure at all.
                # BF-132: the Cloud PC subtotal comes off the stack BEFORE the target price --
                # this leg's own sentence says the target meets the Cloud PC prerequisites, so
                # the Cloud PC is retained and its price was never this suite swap's to claim.
                $netSave = if ($e3Price -gt 0) { [math]::Round((($ctx.MonthlyCost - $cpcMonthly050 - $addonMonthly050) - $e3Price) * 12, 2) } else { [decimal]0 }
                if ($netSave -gt 0 -and -not $m365AppMeasured050) {
                    # FU-15: PR #187 closed the two FULL-COST claims in this file on a run where
                    # the m365AppDetail report never downloaded; this delta was left booked. The
                    # right-size premise is not "the seat is idle" (the counters say that much)
                    # but "a cheaper suite covers what this account actually does" -- and desktop,
                    # web and mobile app usage is exactly the axis nothing measured, so an Office
                    # web session that would contradict the downgrade cannot be ruled out.
                    #
                    # Shape follows the $e1Blocked arm below verbatim: keep the card, keep the
                    # figure as CONDITIONAL prose, book nothing, and stamp the exact-zero
                    # NoActRightsizeSave -- OutputWriter's first-priority hatch. A bare Savings 0
                    # on this Tier-1 rec would read as UNSET and fall back to the FULL AnnualCost
                    # (the D5 trap), which is the opposite of what this arm is for.
                    $rec.Text = "No email, Teams, OneDrive or SharePoint activity was recorded, but $noActEvidenceClause050. Microsoft 365 desktop, web and mobile app usage could not be measured this run (the Microsoft 365 Apps usage report was not collected), so whether the current suite is oversized for this account cannot be established -- no saving is claimed on this evidence. If app usage is confirmed absent, $e3TargetName ($([char]0x20AC)$($e3Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo, meets Cloud PC prerequisites) would free approximately $([char]0x20AC)$($netSave.ToString('N2', [cultureinfo]::InvariantCulture))/yr.$cpcRetainedNote050$addonRetainedNote050$storageWarning$powerPlatNote$copilotNote"
                    $rec.Savings = 0
                    $rec.Metadata['NoActRightsizeSave'] = [decimal]0
                    # 2026-10-09 ruling C: the target the right-size proposes, read by
                    # 140-SecurityGap to tell a base the Defender Suite can still sit on (an E3
                    # spelling) from one it cannot (E1).
                    $rec.Metadata['RightSizeTargetSku'] = $e3TargetSku
                    $rsAppsUnmeasured050 = $true
                } elseif ($netSave -gt 0) {
                    $rec.Text = "No M365 workload activity detected, but $noActEvidenceClause050. Current license ($([char]0x20AC)$($ctx.MonthlyCost.ToString('N2', [cultureinfo]::InvariantCulture))/mo) may be oversized -- consider $e3TargetName ($([char]0x20AC)$($e3Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo, meets Cloud PC prerequisites).$cpcRetainedNote050$addonRetainedNote050$storageWarning$powerPlatNote$copilotNote Potential savings: $([char]0x20AC)$($netSave.ToString('N2', [cultureinfo]::InvariantCulture))/yr."
                    $rec.Savings = $netSave
                    $rec.Metadata['NoActRightsizeSave'] = $netSave
                    $rec.Metadata['RightSizeTargetSku'] = $e3TargetSku
                } else {
                    # BF-132 made this arm reachable by a stack whose only paid SKUs are Cloud
                    # PCs: with the Cloud PC subtracted, residual-minus-E3 goes non-positive and
                    # the card falls through here. On that stack the prerequisites claim is
                    # false -- Intune, Entra ID P1 and Windows Enterprise come from a SUITE, and
                    # the account holds none -- so the sentence follows $noActBaseSku (the held
                    # premium suite this block already resolved above) rather than being
                    # asserted unconditionally. No suite means no claim about what it includes.
                    $noSuiteSentence050 = if ($noActBaseSku) {
                        "The current license includes Windows 365 Enterprise prerequisites -- review whether the usage pattern justifies the current suite."
                    } else {
                        "Review whether the usage pattern justifies the current license stack."
                    }
                    # cubic PR #190 P2 (second round): the FU-15 hedge arms above intercept
                    # only the booked path, so this no-figure arm (unpriced target, or a
                    # non-positive delta) still asserted "No M365 workload activity detected"
                    # as measured fact on an unread-apps run. No money rides here (Savings
                    # already 0, hatch already exact-zero) -- the lead hedges and Confidence
                    # follows to Review via $rsAppsUnmeasured050, mirroring the E1 twin's
                    # no-figure arm below.
                    if (-not $m365AppMeasured050) {
                        $rsAppsUnmeasured050 = $true
                        $rec.Text = "No M365 workload activity was recorded, but $noActEvidenceClause050 -- and Microsoft 365 desktop, web and mobile app usage could not be measured this run (the Microsoft 365 Apps usage report was not collected), so an active app session cannot be ruled out. $noSuiteSentence050$storageWarning$powerPlatNote$copilotNote"
                    } else {
                        $rec.Text = "No M365 workload activity detected, but $noActEvidenceClause050. $noSuiteSentence050$storageWarning$powerPlatNote$copilotNote"
                    }
                    $rec.Savings = 0
                    $rec.Metadata['NoActRightsizeSave'] = [decimal]0
                    $rec.Metadata['RightSizeTargetSku'] = $e3TargetSku
                    # Run 20260903_135829: this arm has no cheaper prerequisite-carrying suite
                    # to offer (E3 costs more than the held suite, or the target is unpriced),
                    # so it books nothing -- yet at Tier 1 / Priority 50 it (a) made
                    # OutputWriter replace the row total with the exact-zero hatch and (b) held
                    # the primary slot, while 150-CloudPcUtilization deferred on NO_ACTIVITY
                    # presence. A Cloud PC idle for 399 days on such a seat was claimed by
                    # nobody. Hand the Cloud PC to 150:
                    #  - Tier 2: the hatch is read only when a Tier-1 rec exists
                    #    (OutputWriter.psm1:130), so 150's figure now sums instead of being
                    #    discarded; the hatch itself STAYS as the right-size marker every
                    #    reader of the key expects (Test-AnyFullRemovalClaimed also requires
                    #    Savings > 0, so at Savings 0 this card is a non-claim with or without
                    #    it -- belt and braces, not load-bearing).
                    #  - Priority 151: 150's own card (money or CPC_PREREQUISITE) leads the
                    #    row and this review stays a secondary. 110 (109/110) can now outrank
                    #    it -- accepted: a priced compliance gap is the bigger ask on a seat
                    #    that books nothing.
                    #  - CpcSeatReleased: the explicit hand-off 150 keys on, so 150's presence
                    #    defer still holds for every OTHER NO_ACTIVITY arm (BF-051 stands there).
                    # The Tier is applied through this flag rather than here, because the
                    # shared `$rec.Tier = 1` at the end of this block would overwrite a direct
                    # assignment.
                    $cpcSeatReleased050 = $true
                    $rec.Priority = 151
                    $rec.Metadata['CpcSeatReleased'] = $true
                }
            } else {
                # RC3: Office 365 E1 (STANDARDPACK) is Exchange Online Plan 1 -- a bounded,
                # non-auto-expanding archive at most, and no native Litigation Hold support
                # without a separate Exchange Online Archiving add-on this codebase does not
                # track per-user. A mailbox already on litigation hold, already carrying an
                # active archive, or already over E1's quota structurally cannot move to E1
                # without breaking retention/compliance or losing data. Mirrors
                # 080-FrontlinePipeline's GUARD1/GUARD4 idiom for the identical E1 target.
                # CodeRabbit (PR #41): HasArchiveMailbox (activity-report "Has Archive" column)
                # and ArchiveStatus (EXO-sourced) are independently populated -- checking only
                # HasArchiveMailbox could miss an active archive the EXO-sourced field already
                # confirms. Mirrors the two-field check 130-LegacyServiceAccount's sibling fix
                # already uses in this same PR.
                # BF-091: variant-aware E1 target (see $noActNoTeams above). The quota read
                # follows the RESOLVED target rather than staying pinned to the literal (R3) --
                # numerically identical today, since neither E1 spelling has a
                # mailboxQuotaOverrideGB entry, but a divergence must not be able to appear
                # silently between the quota this branch tests and the plan it names.
                # A SUITE SWAP NEEDS A SUITE TO SWAP. This arm proposes Office 365 E1 as a
                # replacement for the whole stack, and was gated only on :281 (Cloud PC OR
                # recent sign-in) -- never on whether the account holds anything E1 could
                # replace. $noActBaseSku was resolved above but its only reader picked a
                # SENTENCE, so an add-on-only stack still got offered a productivity suite.
                # Live case: POWER_BI_STANDARD + PROJECTPROFESSIONAL, no mailbox, offered
                # E1 at EUR 170.28/yr -- E1 contains no Project, so the swap would have
                # removed the entitlement and substituted an unrelated product, while the
                # same card's next sentence said the account has no mailbox.
                #
                # DELIBERATELY NOT on the CPC arm above: a Cloud PC holder with no suite
                # genuinely needs E3, which carries the Windows/Intune/Entra prerequisites
                # the Cloud PC depends on, so that swap has a real rationale (BF-132).
                if ($noActAddonOnly050) {
                    # Text and the two-state catalogue distinction now live above the
                    # right-size block, shared with the flat-removal arm (CodeRabbit #241).
                    # The old wording asserted "it signed in recently", which was already
                    # wrong on this path when $rightSize050Fired was true via $hasCloudPc
                    # alone -- a Cloud PC holder 400 days idle read as a recent sign-in
                    # (CodeRabbit #241, minor). The shared text makes no recency claim.
                    $rec = [Recommendation]::new()
                    $rec.Tag = 'NO_ACTIVITY'; $rec.Category = 'No Activity'
                    $rec.Text = $noActAddonOnlyText050
                    $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
                    $results.Add($rec)
                    return $results.ToArray()
                }
                $e1TargetSku = if ($noActNoTeams) { 'Office_365_E1_(no_Teams)' } else { 'STANDARDPACK' }
                $e1TargetName = Resolve-SkuFriendlyName $e1TargetSku
                $hasArchive = ($ctx.HasArchiveMailbox -or $ctx.ArchiveStatus -eq 'Active')
                $e1QuotaMB = (Get-MailboxQuotaGB -SkuData $tenant.SkuData -Skus @($e1TargetSku)) * 1024
                $mailboxOverE1Quota = ($null -ne $ctx.MailboxSizeMB -and $ctx.MailboxSizeMB -gt $e1QuotaMB)
                # BF-163: a Cloud PC whose licensing PREREQUISITES come from a suite blocks this
                # downgrade for the same structural reason the three above do -- Office 365 E1
                # bundles no Windows 10/11 Enterprise, no Intune and no Entra ID P1
                # (M365SkuData.json STANDARDPACK.suiteIncludes), so acting on the swap would
                # break the Cloud PC assignment while the card quotes a saving for it.
                #
                # Reaching this arm means ctx.HasCpcEnterprise is FALSE (the Enterprise case
                # takes the E3 arm above, which names a target that keeps the prerequisites), so
                # the population this closes is Windows 365 Frontline / Shared Use --
                # Windows_365_S_*, renamed Windows 365 Flex in May 2026 with licensing
                # unchanged, and carrying the SAME three prerequisites as Enterprise per Learn's
                # Flex licensing page. Windows 365 BUSINESS (CPC_B_* / Windows_365_Business_*)
                # is deliberately NOT matched: Learn states it has no licensing prerequisites at
                # all, so the pre-existing keep-and-E1 behaviour for it is correct and untouched
                # (a pinned test holds that ladder).
                #
                # The shared Helpers predicate, never a local `-match`: this identical blind
                # spot existed in 255/256/265 at the same time precisely because each had its
                # own private Cloud PC read (the BF-008 drift class), and a source-scan lockstep
                # guard bans a re-inlined alternation here.
                #
                # Routed into the EXISTING $e1Blocked machinery rather than a new card shape:
                # that arm already books Savings 0 AND stamps Metadata['NoActRightsizeSave'] at
                # exact zero, which is OutputWriter's first-priority exact-figure hatch -- a
                # bare Savings=0 on this Tier-1 rec would fall back to the full AnnualCost and
                # re-book the entire stack (the D5 trap).
                $cpcPrereqHeld050 = @($userCpcSkus050 | Where-Object { Test-CpcRequiresSuitePrereq -Sku $_ }).Count -gt 0
                # Audit finding 07: a Conditional Access policy names a role whose holders are not all known, and this account is confirmed for no policy.
                # Whether it needs the Entra ID P1 it holds is unknown, so the move to a suite without it is a blocker, not a netting.
                $caScopeOpen050 = ((Test-LoaCaScopeUnresolved -Ctx $ctx) -and [string]::IsNullOrWhiteSpace([string]$ctx.CaPolicies) -and $hasEntraP1)
                $e1Blocked = ($ctx.IsLitigationHold -or $hasArchive -or $mailboxOverE1Quota -or $cpcPrereqHeld050 -or $caScopeOpen050)

                # RC2 (finding #43 twin): only the IsLitigationHold disjunct above is fully
                # EXO-blind (silently reads false on a -SkipEXO run, with no independent
                # fallback signal) -- $hasArchive stays partially protected even then, since
                # HasArchiveMailbox is activity-report-sourced, not EXO-sourced. So this gate
                # deliberately stays asymmetric: only the "not blocked" path below gets an
                # explicit hold-unverified hedge, rather than copying 120/130/190/255's shape
                # wholesale (which would also treat the archive/quota checks as unverifiable,
                # when they are not). $exoDataVerified050 itself is now computed once near
                # the top of Evaluate (deep-review Task 5, DR-004b) -- the flat-removal
                # branch below needs the identical check.
                if ($e1Blocked) {
                    $blockers = [System.Collections.Generic.List[string]]::new()
                    # $null without a marker; otherwise the words follow the evidence (Get-LoaHoldWording).
                    $holdWords050 = Get-LoaHoldWording -Ctx $ctx
                    if ($ctx.IsLitigationHold) {
                        # A marker that establishes nothing states the target's limit conditionally, and without the target's name
                        # again: the longer marker words would otherwise push the bullet past its 40 words on a long product name.
                        $e1HoldLimit050 = if ($holdWords050.Literal) {
                            "$e1TargetName does not support Litigation Hold without a separate Exchange Online Archiving add-on"
                        } elseif ($holdWords050.Confirmed) {
                            "$e1TargetName does not support holds without a separate Exchange Online Archiving add-on"
                        } else {
                            "on that plan a hold needs a separate Exchange Online Archiving add-on"
                        }
                        $blockers.Add("the mailbox $($holdWords050.Predicate) ($e1HoldLimit050)")
                    }
                    if ($hasArchive) { $blockers.Add("an active archive mailbox is provisioned (the archive in $e1TargetName is bounded, not the auto-expanding archive the current suite may provide)") }
                    if ($mailboxOverE1Quota) { $blockers.Add("the primary mailbox ($([math]::Round($ctx.MailboxSizeMB / 1024, 1)) GB) exceeds the $([math]::Round($e1QuotaMB / 1024, 1)) GB quota in $e1TargetName") }
                    if ($cpcPrereqHeld050) {
                        $cpcPrereqNames050 = (@($userCpcSkus050 | Where-Object { Test-CpcRequiresSuitePrereq -Sku $_ }) | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join '; '
                        $blockers.Add("the account holds $cpcPrereqNames050, a Windows 365 Frontline / Shared Use Cloud PC whose licensing prerequisites are Windows 10/11 Enterprise, Microsoft Intune and Entra ID P1 -- $e1TargetName includes none of them, so the swap would break the Cloud PC assignment")
                    }
                    if ($caScopeOpen050) { $blockers.Add("the Conditional Access scope of this account could not be confirmed in this run, so the Microsoft Entra ID P1 it holds may still be required") }
                    # BF-163: the alternative-target clause names the capability the blockers
                    # actually turn on, and ONLY those. The MIXED case names the Cloud PC need too
                    # (cubic PR #189 P2: suggesting only a mailbox-capable target beside a named
                    # Cloud PC blocker offers an alternative that does not resolve it). A confirmed
                    # litigation hold keeps its wording ("hold/archive-capable") byte-identical;
                    # otherwise a hold is named only where one is confirmed, an archive only where
                    # one is provisioned, and a quota-only block asks for room for the mailbox.
                    $e1Needs050 = @(
                        if ($holdWords050 -and $holdWords050.Literal) {
                            'is hold/archive-capable'
                        } else {
                            if ($holdWords050 -and $holdWords050.Confirmed) {
                                if ($hasArchive) { 'is hold/archive-capable' } else { 'is hold-capable' }
                            } else {
                                if ($hasArchive) { 'is archive-capable' }
                                if ($holdWords050) { 'supports any hold that applies' }
                            }
                            if ($mailboxOverE1Quota) { 'has room for the primary mailbox' }
                        }
                        if ($cpcPrereqHeld050) { 'carries the Cloud PC prerequisites' }
                        if ($caScopeOpen050) { 'includes Microsoft Entra ID P1' }
                    )
                    $e1AltTarget050 = if ($e1Needs050.Count -eq 1 -and $e1Needs050[0] -match '^is (\S+-capable)$') {
                        $e1Adjective050 = $Matches[1]
                        "$(if ($e1Adjective050.StartsWith('archive')) { 'an' } else { 'a' }) $e1Adjective050 target"
                    } else {
                        "a target that $($e1Needs050 -join ' and ')"
                    }
                    # The "(e.g. the current-tier suite)" example is dropped whenever the
                    # Cloud PC blocker fired (cubic PR #189 P2): the current suite demonstrably
                    # satisfies a hold it carries, but nothing establishes it supplies Windows
                    # Enterprise + Intune + Entra ID P1 (an Office 365 E3 base supplies none),
                    # so on those cards the example could name a non-resolving target.
                    $e1AltExample050 = if ($cpcPrereqHeld050) { "" } else { " (e.g. the current-tier suite)" }
                    # cubic PR #190 P2 (second round): this blocked arm still asserted the
                    # measured-zero lead on an unread-apps run. Only the LEAD sentence moves --
                    # the blockers themselves (hold/archive/quota/Cloud PC) are independent of
                    # the apps report and stay stated as fact. $rsAppsUnmeasured050 is set for
                    # the demotion-cause trail even though $e1ReviewOnly already forces Review.
                    if (-not $m365AppMeasured050) { $rsAppsUnmeasured050 = $true }
                    $e1BlockedLead050 = if (-not $m365AppMeasured050) {
                        "No M365 workload activity was recorded, but $noActEvidenceClause050 -- and Microsoft 365 desktop, web and mobile app usage could not be measured this run (the Microsoft 365 Apps usage report was not collected), so an active app session cannot be ruled out."
                    } else {
                        "No M365 workload activity detected, but $noActEvidenceClause050."
                    }
                    $rec.Text = "$e1BlockedLead050 A downgrade to $e1TargetName is not viable: $($blockers -join '; '). Review whether resolving the blocker(s) first, or $e1AltTarget050$e1AltExample050, would open a downgrade path.$storageWarning$powerPlatNote$copilotNote"
                    $rec.Savings = 0
                    $rec.Metadata['NoActRightsizeSave'] = [decimal]0
                    # 2026-10-09 ruling C: the target the right-size proposes, read by
                    # 140-SecurityGap to tell a base the Defender Suite can still sit on (an E3
                    # spelling) from one it cannot (E1).
                    $rec.Metadata['RightSizeTargetSku'] = $e1TargetSku
                    $e1ReviewOnly = $true
                } else {
                    # Standard path: suggest E1 with compliance add-on costs
                    $e1Price = Get-SkuMonthlyPrice $e1TargetSku
                    $compAddon = [decimal]0
                    $noActCompNote = ""
                    $mdoPriceStatedInNote = $false
                    $needsP1 = ($ctx.CaPolicies -ne '')
                    # BF-102 (a), MDO half: ctx.MdoCoverageNonBuiltIn is EXO-sourced and reads
                    # false for EVERY user when the MDO POLICY collection failed -- a DIFFERENT
                    # signal from Test-ExoDataVerified, which answers only whether MAILBOX data
                    # loaded. EXO can connect and the mailbox sweep populate (so $exoDataVerified050
                    # is true and this branch books its savings) while the policy fetch failed,
                    # leaving the MDO leg silently un-netted and the figure overstated by the whole
                    # MDO P1 replacement cost. Owner decision (Bruno, 2026-08-17; 256:501-543 is the
                    # reference): net it as a PRECAUTION and state the basis -- do not route the
                    # card to Savings 0. Default $true keeps every existing fixture byte-identical
                    # (020:195's back-compat gate).
                    $mdoChecked050 = if ($tenant -and $tenant.ContainsKey('MdoCoverageChecked')) { [bool]$tenant.MdoCoverageChecked } else { $true }
                    $needsMdoMeasured = [bool]$ctx.MdoCoverageNonBuiltIn
                    # BF-102 (cubic r1, P2): the PRECAUTIONARY leg needs the entitlement gate the
                    # measured leg gets for free. Netting MDO P1 out answers "what does this user
                    # LOSE by moving to E1", so it is only owed by a user who HAS MDO today --
                    # subtracting it from a licence that never bundled ATP_ENTERPRISE understates
                    # the saving on every such user whenever the MDO policy fetch fails, which is
                    # tenant-wide. The sibling this mirrors is 080:529
                    # ($ctx.EffectiveSkuSet.Contains('ATP_ENTERPRISE'), RC5's "TIGHT entitlement
                    # gate"); EffectiveSkuSet is the right source here because this branch
                    # downgrades the whole stack to E1 rather than one named suite, and it is
                    # already how :225 answers the same question a few lines up.
                    # ATP_ENTERPRISE only, matching that sibling exactly -- THREAT_INTELLIGENCE
                    # (MDO P2) is deliberately not added, since the netted price is the MDO P1
                    # replacement and widening the entitlement test without widening the price
                    # is the mismatch this gate exists to prevent.
                    # The MEASURED leg is deliberately left as it was: it is pre-existing
                    # behaviour on live rows, out of scope for a review fix, and unlike the
                    # precautionary leg it at least rests on observed policy coverage.
                    #
                    # BF-120 (cubic r2), fixed LOCALLY on this leg: EffectiveSkuSet is expanded
                    # ONLY where the HELD spelling has its own suiteIncludes row
                    # (UserContext.psm1:588-596 gates on ContainsKey($sku)), so an EEA /
                    # no-Teams / HUB spelling with no row contributes no plan tokens at all and
                    # this gate reads "no MDO" for a suite that genuinely bundles it. The
                    # precaution then never fires and the figure is overstated by the whole MDO
                    # P1 replacement cost -- the same class, and the same direction, as BF-102
                    # itself. PR #153 rule (a): test held-OR-canonical so the check can only
                    # WIDEN. Shape copied from 080:282-290's $rescueSuiteIncludes family
                    # fallback. The canonical row is consulted ONLY when the held spelling has
                    # no row of its own, and that restriction is load-bearing rather than
                    # cosmetic: EffectiveSkuSet subtracts DISABLED service plans, so reading the
                    # canonical row for a spelling that already has one would silently re-admit
                    # an ATP_ENTERPRISE the admin had switched off. BF-120 is module-wide
                    # (UserContext.psm1 builds every EffectiveSkuSet this way) and is tracked as
                    # its own item; this is the one leg where the miss overstates money on a
                    # precautionary netting, so only this leg is fixed here. The MEASURED leg
                    # and 080:529 are deliberately untouched -- live rows, BF-120's scope.
                    # SkuData is guarded because 050 is reachable with it absent (a pre-existing
                    # test proves it) and Invoke-Scenarios swallows an Evaluate throw, which
                    # would delete the whole assessment silently rather than fail loudly.
                    $suiteMap050 = if ($tenant -and $tenant.SkuData -and $tenant.SkuData.SuiteIncludes) { $tenant.SkuData.SuiteIncludes } else { $null }
                    $canonicalMdo050 = $false
                    if ($suiteMap050) {
                        foreach ($heldSku050 in @($ctx.SkuList)) {
                            if (-not $heldSku050 -or $suiteMap050.ContainsKey($heldSku050)) { continue }
                            $canon050 = Resolve-SkuCanonicalBase -Sku $heldSku050 -SkuData $tenant.SkuData
                            if ($canon050 -and $canon050 -ne $heldSku050 -and $suiteMap050.ContainsKey($canon050) -and
                                (@($suiteMap050[$canon050]) -contains 'ATP_ENTERPRISE')) {
                                $canonicalMdo050 = $true
                                break
                            }
                        }
                    }
                    $providesMdo050 = [bool](($ctx.EffectiveSkuSet -and $ctx.EffectiveSkuSet.Contains('ATP_ENTERPRISE')) -or $canonicalMdo050)
                    $needsMdo = $needsMdoMeasured -or ((-not $mdoChecked050) -and $providesMdo050)
                    if ($needsP1) { $compAddon += Get-SkuMonthlyPrice "AAD_PREMIUM" }
                    if ($needsMdo) { $compAddon += Get-SkuMonthlyPrice "ATP_ENTERPRISE" }
                    if ($compAddon -gt 0) {
                        $caCount = (Get-LoaCaEvidenceView $ctx).General.Count
                        # BF-049: same unfiltered count as 020 had -- BuiltInProtection is
                        # Microsoft's free automatic preset and creates no licensing dependency,
                        # so counting it overstated the MDO policy figure on this card. ';\s*' +
                        # Trim because the coverage string is joined with "; ". Gated on
                        # $needsMdoMeasured, NOT on $needsMdo: a precautionary netting has no
                        # measured coverage behind it, and a card that printed "covered by 0 MDO
                        # policies" while asserting a dependency is the exact false-confirmation
                        # class this codebase bans (Get-MdoDependencyFinding's own rule).
                        $mdoCount = if ($needsMdoMeasured) { @($ctx.MdoPolicyCoverage -split ';\s*' | ForEach-Object { $_.Trim() } | Where-Object { $_ -and $_ -ne 'BuiltInProtection' -and $_ -ne 'Built-in Protection' }).Count } else { 0 }
                        $compParts = @()
                        if ($needsP1 -and $caCount) { $compParts += "$caCount Conditional Access $(if ($caCount -eq 1) { 'policy' } else { 'policies' })" }
                        if ($needsMdoMeasured) { $compParts += "$mdoCount MDO $(if ($mdoCount -eq 1) { 'policy' } else { 'policies' })" }
                        $p1PriceNote = if ($needsP1) { "Entra ID P1 ($([char]0x20AC)$((Get-SkuMonthlyPrice 'AAD_PREMIUM').ToString('N2', [cultureinfo]::InvariantCulture))/mo)" } else { "" }
                        $mdoPriceNote = if ($needsMdo) { "MDO P1 ($([char]0x20AC)$((Get-SkuMonthlyPrice 'ATP_ENTERPRISE').ToString('N2', [cultureinfo]::InvariantCulture))/mo)" } else { "" }
                        # "required for compliance" is a claim about MEASURED coverage, so the
                        # price list beside it names only the measured legs (gated like
                        # $compParts, on $needsMdoMeasured -- NOT $needsMdo). A precautionary MDO
                        # leg used to appear here too, so a CA-scoped user on a run where the MDO
                        # policy fetch failed read "MDO P1 ... required for compliance" one
                        # sentence before "could not be evaluated this run" (Optibot, PR #167).
                        # Its price moves into that precaution sentence instead, so the netted
                        # amount is still disclosed exactly once.
                        $measuredPriceNotes = @($(if ($caCount) { $p1PriceNote }), $(if ($needsMdoMeasured) { $mdoPriceNote } else { "" }) | Where-Object { $_ }) -join ' and '
                        # The "covered by" clause states MEASURED coverage, so it is dropped
                        # entirely when the only leg netted is the precautionary one -- otherwise
                        # the sentence would open with an empty list.
                        $noActCompNote = if ($compParts.Count -gt 0) {
                            " Note: user is covered by $($compParts -join ' and ') -- $measuredPriceNotes add-ons are required for compliance."
                        } else {
                            $mdoPriceStatedInNote = $true
                            if ($needsP1 -and -not $caCount) { $mdoPriceNote = (@($p1PriceNote,$mdoPriceNote) | Where-Object { $_ }) -join ' and ' }
                            " Note: $mdoPriceNote add-on cost has been netted out of the savings figure below."
                        }
                    }
                    # Derived from the amount ACTUALLY netted, never from the branch alone (256's
                    # rule): an unpriced ATP_ENTERPRISE row would add nothing, and narrating a
                    # precaution that moved no money is the same class of false statement.
                    if ($needsMdo -and -not $needsMdoMeasured -and (Get-SkuMonthlyPrice 'ATP_ENTERPRISE') -gt 0) {
                        # The precaution-only arm already printed the price in its note; the
                        # mixed arm (measured CA + precautionary MDO) has not, so name it here.
                        $mdoPrecautionLabel = if ($mdoPriceStatedInNote) { "MDO P1" } else { "MDO P1 ($([char]0x20AC)$((Get-SkuMonthlyPrice 'ATP_ENTERPRISE').ToString('N2', [cultureinfo]::InvariantCulture))/mo)" }
                        $noActCompNote += " Defender for Office 365 policy coverage could not be evaluated this run, so the $mdoPrecautionLabel replacement cost has been netted out as a precaution rather than on confirmed coverage."
                    }
                    # BF-102 (a), CA half: a failed Entra CA fetch empties ctx.CaPolicies for
                    # EVERY user, so the CA leg skips silently and the note it would have produced
                    # never renders. ENTRA-FETCH convention, NOT the EXO one: HEDGE IN TEXT, KEEP
                    # THE MONEY (200-EntraP2Downgrade states it; 260's BF-038 is the reference
                    # implementation; 255:345 and 256:509 carry this sentence verbatim). A failed
                    # CA fetch is a one-run hiccup on a signal re-checked every run, so zeroing
                    # here would contradict 255/256/260. Outside the $compAddon guard by design --
                    # the point is that the netting did not happen. Capitalised: both dashboards
                    # split prose into bullets on (?<=[.!?])\s+(?=[A-Z0-9]).
                    $caLoaded050 = if ($tenant -and $tenant.ContainsKey('CaDataLoaded')) { [bool]$tenant.CaDataLoaded } else { $true }
                    # Audit finding 07: a scope that is unknown for this account has its own sentence (Get-LoaCaUncheckedSentence).
                    $unchecked050 = Get-LoaCaUncheckedSentence -Ctx $ctx -CaLoaded $caLoaded050
                    $noActCompNote += $unchecked050
                    # Price guard (R9): an unpriced target computes the delta against 0 and
                    # books the whole stack. Zeroing it routes to the no-figure "may warrant
                    # further review" arm below rather than quoting a fabricated saving.
                    # BF-132: same subtraction as the Cloud PC leg above. A Business/Standard
                    # Cloud PC reaches THIS arm (HasCpcEnterprise is false for it), and E1 is no
                    # more a Cloud PC replacement than E3 is -- the Cloud PC stays either way,
                    # so its price is not part of the suite delta being proposed here.
                    $netSave = if ($e1Price -gt 0) { [math]::Round((($ctx.MonthlyCost - $cpcMonthly050 - $addonMonthly050) - $e1Price - $compAddon) * 12, 2) } else { [decimal]0 }
                    # Task B3 parity review (2026-07-20): NOT consolidated onto the shared
                    # Get-HoldDisclosure helper -- this E1-downgrade sub-path ZEROES Savings
                    # on an unverified EXO connection (RC2/finding #43 twin, below), unlike
                    # the helper's "Savings stays, only Confidence demotes" contract. The
                    # confirmed-hold state is also structurally impossible to reach here
                    # (a true $e1Blocked already routed it to the "not viable" branch above),
                    # so this note only ever carries the unverified-EXO half of the pattern.
                    # Behavioral divergence, not a wording-only difference -- stays local.
                    # Task 7: PR #125's recipient sweep can now answer the question this note
                    # used to ask. An account with no Exchange Online mailbox cannot carry an
                    # M365 hold, so state that instead; only a genuinely unmeasured account
                    # keeps the ask. Checked FIRST (ahead of -not $exoDataVerified050) because
                    # $exoDataVerified050 is false in exactly the cases this refines.
                    $holdUnverifiedNote = if ($holdAnswered050) {
                        Get-NoCloudMailboxHoldNote
                    } elseif (-not $exoDataVerified050) {
                        " Hold status could not be verified this run (Exchange Online mailbox data is not available for this account) -- confirm no hold or retention policy applies before downgrading."
                    } else { "" }
                    if ($netSave -gt 0 -and -not $m365AppMeasured050) {
                        # FU-15, the E1 twin of the Cloud PC arm above -- same reasoning, same
                        # shape, same exact-zero NoActRightsizeSave hatch (stamped explicitly
                        # here: the shared stamp lives inside the priced arm below, which this
                        # branch bypasses, and a bare Savings 0 on this Tier-1 rec would read as
                        # UNSET and fall back to the FULL AnnualCost -- the D5 trap). The premise
                        # this arm cannot establish is specifically "basic web/mobile access
                        # would cover this account", which is the axis the unread report measures.
                        # Checked BEFORE the EXO/hold fork on purpose: that fork chooses between
                        # two ways of stating a downgrade, and this one is about whether the
                        # downgrade can be proposed at all. $holdUnverifiedNote is still rendered
                        # so a determined or unverified hold state is disclosed either way.
                        $rec.Text = "No email, Teams, OneDrive or SharePoint activity was recorded, but $noActEvidenceClause050. Microsoft 365 desktop, web and mobile app usage could not be measured this run (the Microsoft 365 Apps usage report was not collected), so whether basic web/mobile access would cover this account cannot be established -- no saving is claimed on this evidence. If app usage is confirmed absent, replacing the current license ($([char]0x20AC)$($ctx.MonthlyCost.ToString('N2', [cultureinfo]::InvariantCulture))/mo) with $e1TargetName ($([char]0x20AC)$($e1Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo) would free approximately $([char]0x20AC)$($netSave.ToString('N2', [cultureinfo]::InvariantCulture))/yr.$noActCompNote$holdUnverifiedNote$cpcRetainedNote050$addonRetainedNote050$storageWarning$powerPlatNote$copilotNote"
                        $rec.Savings = 0
                        $rec.Metadata['NoActRightsizeSave'] = [decimal]0
                        $rec.Metadata['RightSizeTargetSku'] = $e1TargetSku
                        $rsAppsUnmeasured050 = $true
                    } elseif ($netSave -gt 0) {
                        # Task 7 mandatory check: this sub-branch IS reachable for a
                        # determined no-cloud-mailbox account (unlike 130's EmailTotal-gated
                        # population, 050's HasAnyActivity==false gate says nothing about
                        # MailboxSizeMB, so a no-activity account with an unmeasured/absent
                        # mailbox size can land here). Option A (locked): the determined
                        # state takes the same confident form the verified path already
                        # does -- books $netSave, "Potential savings:" wording. $holdUnverifiedNote
                        # already resolves to Get-NoCloudMailboxHoldNote when $holdAnswered050
                        # is true and to "" when only $exoDataVerified050 is true (its elseif
                        # requires -not $exoDataVerified050), so reusing it here needs no
                        # separate variable and stays byte-identical for the pure-verified case.
                        if ($exoDataVerified050 -or $holdAnswered050) {
                            # BF-132: the inline /mo figure is derived independently of $netSave,
                            # so it carries the same Cloud PC subtraction -- otherwise one
                            # sentence quotes two amounts that do not divide by 12.
                            $rec.Text = "No M365 workload activity detected, but $noActEvidenceClause050. The current license ($([char]0x20AC)$($ctx.MonthlyCost.ToString('N2', [cultureinfo]::InvariantCulture))/mo) may be oversized -- consider replacing with $e1TargetName ($([char]0x20AC)$($e1Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo) for basic web/mobile access.$noActCompNote$holdUnverifiedNote$cpcRetainedNote050$addonRetainedNote050$storageWarning$powerPlatNote$copilotNote Potential savings: $([char]0x20AC)$([math]::Round(($ctx.MonthlyCost - $cpcMonthly050 - $addonMonthly050) - $e1Price - $compAddon, 2).ToString('N2', [cultureinfo]::InvariantCulture))/mo ($([char]0x20AC)$($netSave.ToString('N2', [cultureinfo]::InvariantCulture))/yr)."
                            $rec.Savings = $netSave
                        } else {
                            # RC2 (finding #43 twin): hold status unconfirmed -- keep the euro
                            # figure in prose as a conditional, zero the actual Savings (matches
                            # 120-ExoRightSizing's RC2 fix for the identical EXO-not-connected gap).
                            $e1ReviewOnly = $true
                            $rec.Text = "No M365 workload activity detected, but $noActEvidenceClause050. The current license ($([char]0x20AC)$($ctx.MonthlyCost.ToString('N2', [cultureinfo]::InvariantCulture))/mo) may be oversized -- consider replacing with $e1TargetName ($([char]0x20AC)$($e1Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo) for basic web/mobile access.$noActCompNote$holdUnverifiedNote$cpcRetainedNote050$addonRetainedNote050$storageWarning$powerPlatNote$copilotNote If clear, would free approximately $([char]0x20AC)$([math]::Round(($ctx.MonthlyCost - $cpcMonthly050 - $addonMonthly050) - $e1Price - $compAddon, 2).ToString('N2', [cultureinfo]::InvariantCulture))/mo ($([char]0x20AC)$($netSave.ToString('N2', [cultureinfo]::InvariantCulture))/yr)."
                            $rec.Savings = 0
                        }
                        $rec.Metadata['NoActRightsizeSave'] = $rec.Savings
                        $rec.Metadata['RightSizeTargetSku'] = $e1TargetSku
                    } else {
                        # Task 7: text-only per the brief (Savings stays 0 regardless of hold
                        # state on this branch -- there is no positive netSave to book either
                        # way), but Confidence must not stay demoted once the question is
                        # determined rather than merely unmeasured (mirrors 130's Check 3).
                        if (-not $exoDataVerified050 -and -not $holdAnswered050) { $e1ReviewOnly = $true }
                        # cubic PR #190 P2: the FU-15 hedge arms only intercept the two
                        # savings-bearing paths, so this no-figure arm still asserted "No M365
                        # workload activity detected" as measured fact on an unread-apps run.
                        # No money rides here (Savings already 0, hatch already exact-zero) --
                        # the lead hedges and Confidence follows via $rsAppsUnmeasured050.
                        if (-not $m365AppMeasured050) {
                            $rsAppsUnmeasured050 = $true
                            $rec.Text = "No M365 workload activity was recorded, but $noActEvidenceClause050 -- and Microsoft 365 desktop, web and mobile app usage could not be measured this run (the Microsoft 365 Apps usage report was not collected), so an active app session cannot be ruled out. The current license may warrant further review.$holdUnverifiedNote$storageWarning$powerPlatNote$copilotNote$complianceNote"
                        } else {
                            $rec.Text = "No M365 workload activity detected, but $noActEvidenceClause050. The current license may warrant further review.$holdUnverifiedNote$storageWarning$powerPlatNote$copilotNote$complianceNote"
                        }
                        $rec.Savings = 0
                        $rec.Metadata['NoActRightsizeSave'] = [decimal]0
                        $rec.Metadata['RightSizeTargetSku'] = $e1TargetSku
                    }
                }
            }
            $rec.Tag = 'NO_ACTIVITY'; $rec.Category = 'No Activity'
            $rec.Confidence = if ($e1ReviewOnly -or $rsAppsUnmeasured050 -or $powerPlatNote -or $copilotDemotes) { 'Review' } else { 'Medium' }
            # Run 20260903_135829: Tier 2 for the released-Cloud-PC arm only -- see the block
            # comment at its assignment site. Every other path through this block keeps Tier 1
            # (the arms that book a delta rely on the NoActRightsizeSave hatch, which
            # OutputWriter reads only in the presence of a Tier-1 rec).
            $rec.Tier = if ($cpcSeatReleased050) { 2 } else { 1 }
            # Audit finding 32: a move is judged on what it keeps. Where it would end the telephone service, a recorded call withdraws
            # the whole finding, and otherwise the card is held below. A proven zero keeps the saving and asks to verify the number.
            $phoneMove050 = if ($rec.Metadata['RightSizeTargetSku']) {
                Get-LoaTeamsPhoneGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($noActBaseSku) -TargetSkus @($rec.Metadata['RightSizeTargetSku'])
            } else { @{ State = 'None'; Blocked = $false; CallsRecorded = $false; Note = '' } }
            if ($phoneMove050.Blocked -and $phoneMove050.CallsRecorded) { return $null }
            $heldLead050 = if ($m365AppMeasured050) { "No M365 workload activity detected, but $noActEvidenceClause050." }
                else { "No email, Teams, OneDrive or SharePoint activity was recorded, but $noActEvidenceClause050. Microsoft 365 app usage could not be measured this run." }
            Add-LoaTeamsPhoneVerifyNote -Rec $rec -Gate $phoneMove050
            if ($phoneMove050.Blocked -and $e3TargetSku -and $rec.Metadata['RightSizeTargetSku'] -eq $e3TargetSku) {
                Set-LoaRemovalHold -Rec $rec -Gate (Join-LoaRemovalGate -Dlp @{ Blocked = $false; Note = '' } -Phone $phoneMove050) -RemovedSkus @($noActBaseSku) `
                    -Proposal "A move to $e3TargetName" -Lead $heldLead050 -Keep "$storageWarning$powerPlatNote$copilotNote"
                $rec.Metadata['NoActRightsizeSave'] = [decimal]0
            }
            # Audit finding 37: Office 365 E1 carries no Exchange DLP right. The mailbox keeps operating, so this is a move.
            if ($e1TargetSku -and $rec.Metadata['RightSizeTargetSku'] -eq $e1TargetSku) {
                $dlpGateE1050 = Get-LoaRemovalGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($noActBaseSku) -TargetSkus @($e1TargetSku)
                # Over the telephone service every arm is rewritten: the ones that book nothing still name the replacement and an amount.
                if ($dlpGateE1050.Phone.Blocked -or ($dlpGateE1050.Blocked -and $netSave -gt 0 -and $m365AppMeasured050)) {
                    Set-LoaRemovalHold -Rec $rec -Gate $dlpGateE1050 -RemovedSkus @($noActBaseSku) -Proposal "A move to $e1TargetName" `
                        -Lead $heldLead050 `
                        -Keep "$(if ($e1Blocked -and $dlpGateE1050.Phone.Blocked) { " The move is also not viable as it stands: $($blockers -join '; ')." })$holdUnverifiedNote$storageWarning$powerPlatNote$copilotNote"
                    $rec.Metadata['NoActRightsizeSave'] = [decimal]0
                    $rec.Metadata.Remove('RightSizeTargetSku')
                } elseif ($dlpGateE1050.Blocked) {
                    $rec.Text = $rec.Text.TrimEnd() + $dlpGateE1050.Note
                    $rec.Metadata['RemediationIneligible'] = $true
                }
                # Keep the existing price. Qualify an actual allowance or a
                # lost P1 right, never the choice of E1 by itself.
                $gap050 = (Get-LoaCaEvidenceView $ctx).General.Note
                if ($gap050 -and -not $e1Blocked -and $rec.Metadata.RightSizeTargetSku) {
                    $remaining050 = @($addonSkus050 | Where-Object {
                        -not (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE','DUPLICATE_REVIEW') -Sku $_)
                    })
                    $check050 = @{Token='AAD_PREMIUM'; SkuData=$tenant.SkuData; RemovedSku=''
                        LicenseOffTokens=(Get-LoaUserLicenseOffEntry -Ctx $ctx -Tenant $tenant)
                        DisabledPlans=$(if ($tenant.UserDisabledPlansMap) { $tenant.UserDisabledPlansMap[$ctx.UPN] })}
                    if ($needsP1 -or ((Test-ComplianceTokenSurvives -SkuList @($noActBaseSku) @check050) -and
                        -not (Test-ComplianceTokenSurvives -SkuList $remaining050 @check050))) {
                        $rec.Metadata.CaScopeNote = if ($unchecked050) { $unchecked050.Trim() } else { $gap050 }
                        $rec.Metadata.CaReplacement = $needsP1
                    }
                }
            }
            $results.Add($rec)
        } else {
            # No recent sign-in, no Cloud PC - flat removal recommendation
            # Hold branch keeps Savings=full/Confidence=Review rather than 010/020's Savings=0 --
            # deliberate, not inconsistent: this account is ENABLED, with no reclaim mechanism as
            # concrete as 010's INACTIVE_HOLD path (delete a disabled account -> Inactive Mailbox
            # conversion), only once the hold lifts or the account later becomes a genuine
            # offboarding candidate. See the DESIGN NOTE in 010-DisabledAccount.ps1's
            # litigation-hold block for the full rationale.
            # Deep-review Task 5 (DR-004b), migrated onto the shared Get-HoldDisclosure
            # helper (Task B3, PR #93 tracked follow-up, 2026-07-20): identical
            # money/hold policy to 030/040 -- Savings stays at full AnnualCost,
            # Confidence demotes to Review on a confirmed hold or an unverified EXO
            # connection, and the disclosure text is the same single source of truth
            # (internally gated on Test-HasMailboxEvidence for the unverified state, so
            # a hold question stays meaningless-and-silent for an identity-only holder
            # that fell through to this flat branch).
            # WORDING/PRIORITY NOTE: the pre-consolidation inline code checked
            # IsLitigationHold BEFORE the unverified-EXO note (hold-true always won when
            # both happened to be true). Get-HoldDisclosure's own contract checks the
            # unverified-EXO state FIRST ("wins over whatever IsLitigationHold happens to
            # hold" -- see its docstring), matching 030/040's already-established
            # priority. The two orders only disagree in the synthetic combination
            # IsLitigationHold=true AND Exchange Online not connected in the SAME run --
            # a combination that cannot occur on real data (the litigation-hold field is
            # only ever populated when Exchange Online *was* connected), and Confidence/
            # Savings are identical either way (both demote/keep). Adopting the helper's
            # order here removes a needless inconsistency between this scenario and
            # 030/040 for that unreachable-in-production case.
            if ($phone050.CallsRecorded) { return $null }   # finding 32: a telephone call was recorded, so the account is not idle
            $hold050 = Get-HoldDisclosure -Ctx $ctx -Tenant $tenant
            # The confirmed-hold CAUTION text carries an extra scenario-specific fact the
            # helper's generic wording doesn't: this account stays ENABLED (not deleted),
            # so an Inactive Mailbox conversion is not available the way it would be for
            # 010-DisabledAccount's disabled-account population -- kept as a supplemental
            # clause per the judgment rule to preserve information content on consolidation.
            # The Inactive Mailbox sentence presumes a hold, so only a confirmed one carries it.
            $holdWarning = if ($ctx.IsLitigationHold) {
                $inactiveFact050 = if (Get-LoaHoldKindPhrase -Ctx $ctx) { " Because the account remains enabled, an Inactive Mailbox conversion is not available until it is later disabled or deleted." } else { "" }
                "$($hold050.Suffix) Consider obtaining legal/records-owner approval before proceeding.$inactiveFact050"
            } else {
                $hold050.Suffix
            }
            $rec = [Recommendation]::new()
            $rec.Tag = 'NO_ACTIVITY'; $rec.Category = 'No Activity'
            # BF-169 (the flat-removal half): reaching this branch means every MEASURED signal
            # is zero -- the gate above already establishes that -- so on a run without the
            # m365AppDetail report the only remaining evidence for "no workload activity" is
            # three flags nothing populated. This is the file's single most expensive claim
            # (full AnnualCost at Tier 1, at up to High confidence), so it becomes a card that
            # states what the run could and could not see, with the figure kept in prose as a
            # conditional. TIER 2, NOT 1 -- D5 reads an exact-zero Savings on a Tier-1 rec as
            # UNSET and falls back to the full AnnualCost, re-booking the figure this removes.
            # The card is NOT dropped: the seat still needs an assessment, and every contextual
            # note below (storage, Power Platform, Copilot, compliance, hold) is measured and
            # stays exactly as it is. The sibling COLD_STORAGE card further down is deliberately
            # untouched -- it books nothing, and its evidence (mailbox/OneDrive size) is
            # measured independently of this report.
            if ($noActAddonOnly050) {
                # CodeRabbit #241 (Major), CONFIRMED by reproduction: the suite-less guard used
                # to live only in the right-size block, so this account reached the branch below
                # and booked its FULL stack whenever the sign-in fell outside the 30-day window
                # -- the very defect v0.9.199 exists to fix, reached by a different route.
                # Same three-state shape as the unmeasured-apps arm beside it: keep the card,
                # book nothing, say why. TIER 2 for the D5 reason documented there.
                $rec.Text = "$noActAddonOnlyText050$storageWarning$powerPlatNote$copilotNote$complianceNote$holdWarning"
                $rec.Savings = 0
                $rec.Confidence = 'Review'
                $rec.Tier = 2
            } elseif (-not $m365AppMeasured050) {
                $rec.Text = "Microsoft 365 desktop, web and mobile app usage could not be measured this run (the Microsoft 365 Apps usage report was not collected), and no email, Teams, OneDrive or SharePoint activity was recorded for this account. The zero-usage reading therefore rests in part on data this run did not collect -- verify app usage before treating the license as a candidate for removal or reassignment. If app usage is confirmed absent, the license would free approximately $([char]0x20AC)$($ctx.AnnualCost.ToString('N2', [cultureinfo]::InvariantCulture))/yr.$storageWarning$powerPlatNote$copilotNote$complianceNote$holdWarning"
                $rec.Savings = 0
                $rec.Confidence = 'Review'
                $rec.Tier = 2
            } else {
                $rec.Text = "No M365 workload activity detected in report period. The license may be a candidate for removal or reassignment.$storageWarning$powerPlatNote$copilotNote$complianceNote$holdWarning"
                $rec.Savings = $ctx.AnnualCost
                $rec.Confidence = if ($hold050.Demote) { 'Review' } elseif ($powerPlatNote -or $copilotDemotes) { 'Review' } else { 'High' }
                if ($tenant -and $tenant['IncludeAssessmentText']) { $rec.Metadata.Presentation = @{ VerifyHold=$hold050.Demote } }
                $rec.Tier = 1
                # Tier-1 stamping convention -- this is the FLAT REMOVAL arm: it takes the
                # whole stack away and books the whole AnnualCost, so it claims the whole
                # PAID stack. Its two siblings in this if/elseif book 0 at Tier 2 and stay
                # unstamped, and the right-size arms of the :623 rec are outside the
                # convention entirely (they carry the NoActRightsizeSave delta hatch).
                if ($rec.Savings -gt 0) { $rec.Metadata['FlaggedSkus'] = [string[]](Get-PaidSkuStack -Ctx $ctx -Tenant $tenant) }
            }
            # Audit findings 37 and 32, for the arm above that removes the license; the second also where an arm only talks about removal.
            if ($rec.Savings -gt 0 -or $phone050.Blocked) {
                $dlpGate050 = Get-LoaRemovalGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($ctx.SkuList)
                if ($dlpGate050.Blocked) {
                    Set-LoaRemovalHold -Rec $rec -Gate $dlpGate050 -RemovedSkus @($ctx.SkuList) `
                        -Lead $(if ($m365AppMeasured050) { 'No M365 workload activity detected in report period.' } else { 'No email, Teams, OneDrive or SharePoint activity was recorded for this account, and Microsoft 365 app usage could not be measured this run.' }) -Keep "$storageWarning$powerPlatNote$copilotNote$holdWarning"
                }
            }
            $results.Add($rec)
        }

        # -- Cold Storage escalation: 0 activity + significant data --
        # RC3 self-review correction: an earlier version of this fix SUPPRESSED this branch
        # outright on IsLitigationHold, reasoning the sibling NO_ACTIVITY rec above already
        # carries the hold fact -- but that premise is false for the HasCpcEnterprise/E3
        # right-size branch (it never mentions hold, and E3 keeps full Plan 2/hold support
        # regardless), so suppressing here silently dropped a real, compliance-relevant
        # finding (large cold mailbox) with NO compensating disclosure anywhere in that
        # user's assessment. Firing this branch with its OWN hold-aware text -- regardless
        # of which sibling branch fired -- keeps the finding visible without repeating the
        # unsafe "convert + remove" advice under a confirmed hold.
        # Audit finding 31: not beside recent Copilot use. The account is not idle, so its mailbox is not cold.
        if (-not $phone050.CallsRecorded -and -not (Get-LoaCopilotUse -Usage $ctx.CopilotUsage).InUse -and (($null -ne $ctx.MailboxSizeMB -and $ctx.MailboxSizeMB -gt 10240) -or ($null -ne $ctx.ODStorageMB -and $ctx.ODStorageMB -gt 51200))) {
            $coldDetails = @()
            if ($null -ne $ctx.MailboxSizeMB -and $ctx.MailboxSizeMB -gt 10240) { $coldDetails += "Mailbox: $([math]::Round($ctx.MailboxSizeMB / 1024, 1)) GB" }
            if ($null -ne $ctx.ODStorageMB -and $ctx.ODStorageMB -gt 51200) { $coldDetails += "OneDrive: $([math]::Round($ctx.ODStorageMB / 1024, 1)) GB" }
            $rec2 = [Recommendation]::new()
            $rec2.Tag = 'COLD_STORAGE'; $rec2.Category = 'No Activity'
            # Task B3 parity review (2026-07-20): NOT consolidated onto Get-HoldDisclosure.
            # This is always a zero-savings/informational finding (Savings is set to zero
            # below regardless of hold state), so the helper's "Savings stays vs zeroes"
            # distinction is moot here -- but the two branches below give GENUINELY
            # DIFFERENT ACTION ADVICE (confirmed hold: do not convert/remove, only
            # consider the independent OneDrive migration; no hold: convert the
            # mailbox and remove the license), not a shared
            # base sentence plus an appended caveat. Reusing the helper's Suffix text would
            # either lose that distinction or require re-deriving the advice split locally
            # anyway, so the bespoke two-branch structure stays. Confidence outcome happens
            # to already match Get-HoldDisclosure's Demote logic (both check IsLitigationHold
            # first, then the unverified-EXO/Test-HasMailboxEvidence combination below) --
            # kept as parallel, independently-reasoned logic rather than a shared call, so
            # this branch's hold-true-first priority (matching its own historical behavior)
            # does not have to track the flat-removal branch's now-helper-driven
            # unverified-EXO-first priority for the same synthetic edge case.
            if ($ctx.IsLitigationHold) {
                $coldHold050 = Get-LoaHoldWording -Ctx $ctx
                $rec2.Text = if ($coldHold050.Confirmed) {
                    "0 activity but significant data ($($coldDetails -join '; ')). This mailbox $($coldHold050.Predicate) -- the license cannot be safely removed while the hold is active (removing it does not lift the hold and may leave the account in an inconsistent state); review the hold before any change. Migrating OneDrive content to a SharePoint Archive site may still be worth considering independently of the hold."
                } else {
                    "0 activity but significant data ($($coldDetails -join '; ')). This mailbox $($coldHold050.Predicate). Confirm with the records owner which holds apply before any license change. Migrating OneDrive content to a SharePoint Archive site may still be worth considering independently of that question."
                }
                $rec2.Confidence = 'Review'
            } else {
                # cubic round-1 (P2, item 2): this branch previously rendered High-confidence
                # convert-and-remove advice even when Exchange Online was never connected
                # this run -- the same EXO-unverified hedge the flat-removal branch above
                # carries. Gated on Test-HasMailboxEvidence for consistency with the other
                # two call sites (Get-HoldDisclosure, 050's own flat-removal branch above),
                # though it is structurally a no-op here: firing this branch already requires
                # a >10 GB mailbox or >50 GB OneDrive, so real mailbox/OD evidence always exists.
                $coldNoteEligible = (-not $exoDataVerified050 -and (Test-HasMailboxEvidence -Ctx $ctx))
                # BF-151: the hedge itself is still wanted on a right-size seat -- converting a
                # mailbox that might be on hold is the risky part, and that advice stays -- but
                # its closing clause named the removal, which this form of the card no longer
                # proposes. Left alone it survived the sentence it belonged to, so the rendered
                # card read "keeps a license in place ... confirm no hold applies before
                # removing the license". Only the named action follows the flag; the
                # flat-removal form and the NOTE's opening (which other tests pin) are
                # byte-identical.
                $coldNoteAction = if ($rightSize050Fired) { 'converting the mailbox' } else { 'removing the license' }
                $coldNoteSuffix = if ($coldNoteEligible) {
                    " NOTE: Exchange Online mailbox data is not available for this account, so hold status could not be verified -- confirm no hold or retention policy applies before $coldNoteAction."
                } else { "" }
                # BF-151: this card appends after whichever sibling branch fired, and on a
                # right-size seat that sibling advises KEEPING a licence (E3, Office 365 E1,
                # or the current suite on the blocked/no-figure arms). Closing with "and
                # removing the license" there put two opposite instructions on one seat --
                # the class-(c) contradictory-advice defect, not a double-count: this card
                # books nothing either way. The DATA advice is unchanged in both forms; only
                # the licence clause moves, and on the right-size form it defers rather than
                # restating the sibling's target (which varies by leg, and is stated once on
                # the card that actually owns the figure).
                $coldLicenceAdvice = if ($phone050.Blocked -and -not $rightSize050Fired) {
                    "Migrating OneDrive content to a SharePoint Archive site may be worth considering. Removing the license is not proposed while this is open.$($phone050.Note)"
                } elseif ($calendar050.State -eq 'ValueUnread') {
                    # The open question only: no cause (a quota or a policy may stop the card beside this one) and no pointer to a right-size
                    # assessment, because the scenario engine takes that proposal off the card beside this one.
                    "Migrating OneDrive content to a SharePoint Archive site may be worth considering. The email activity report holds no readable meeting count for this mailbox, so check its calendar before converting the mailbox or changing the license."
                } elseif ($rightSize050Fired) {
                    "Consider converting the mailbox to Shared or Inactive and migrating OneDrive content to a SharePoint Archive site. The license itself is covered by this account's separate right-size assessment, which keeps a license in place."
                } else {
                    "Consider converting the mailbox to Shared or Inactive, migrating OneDrive content to a SharePoint Archive site, and removing the license."
                }
                $rec2.Text = "0 activity but significant data ($($coldDetails -join '; ')). $coldLicenceAdvice$coldNoteSuffix"
                $rec2.Confidence = if ($coldNoteEligible) { 'Review' } else { 'High' }
            }
            # BF-033 (2026-08-14): Tier 2, not Tier 1. This card deliberately books nothing
            # (its money belongs to the sibling NO_ACTIVITY rec), but OutputWriter's D5 rule
            # reads an exact-zero Tier-1 Savings as UNSET and falls back to the full
            # AnnualCost -- then takes the MAX across Tier-1 recs and REPLACES the summed
            # Tier<=2 total with it. So an advisory card could silently claim the whole
            # licence AND wipe out a co-fired right-size figure while doing it. Today a
            # sibling full-removal NO_ACTIVITY usually masks that (same figure either way),
            # but the CPC/E3 right-size and hedged Review branches do not.
            # Same reclassification RC1 ord 8 applied to 010's MDO-swap, RC5/PR #37 to 020's
            # MDO-retain, PR #48 to 030's non-interactive branch and PR #80 to 040's
            # MDO-covered leg. The finding itself is unchanged.
            $rec2.Savings = 0; $rec2.Tier = 2
            # Released Cloud PC seat (review round on PR #249): this sibling must not outrank
            # 150's card either -- same Priority as the released NO_ACTIVITY rec, so the Cloud
            # PC assessment leads the row whatever the mailbox size.
            if ($cpcSeatReleased050) { $rec2.Priority = 151 }
            $results.Add($rec2)
        }

        return $results.ToArray()
    }
}
