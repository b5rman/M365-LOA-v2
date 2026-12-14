# 265-F3ToF1Downgrade.ps1 - F3 user with zero email + zero OneDrive -> F1 candidate
# Matrix: F3 = Exchange Kiosk (2GB) + OneDrive Kiosk (2GB); F1 = Calendar-only + OneDrive Kiosk (2GB, same as F3)
@{
    Tag = 'F3_TO_F1'; Category = 'F3 to F1 Review'; Tier = 2; Confidence = 'Medium'; Priority = 265
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null }

        # Only F3 SKUs
        # BF-028: the 2-literal list skipped Microsoft_365_F3_EEA_(no_Teams) and
        # Office_365_F3_EEA_(no_Teams). Resolve through PlanCapabilityAliases for the
        # MEMBERSHIP TEST only -- $userF3 keeps the HELD spelling, which is what
        # Get-SkuMonthlyPrice (:36) and Resolve-SkuFriendlyName (:43) must key on.
        # Held-OR-canonical so the test can only widen.
        $f3Skus = @('DESKLESSPACK','SPE_F1')
        $userF3 = $ctx.SkuList | Where-Object {
            ($_ -in $f3Skus) -or ((Resolve-SkuCanonicalBase -Sku $_ -SkuData $tenant.SkuData) -in $f3Skus)
        } | Select-Object -First 1
        if (-not $userF3) { return $null }

        # Zero email activity.
        # BF-019: EmailTotal is Send + Receive and deliberately EXCLUDES Read Count, so this
        # gate alone let a mailbox that was actively READ during the window through -- and the
        # card below then asserts "shows zero email activity" while proposing Microsoft 365 F1,
        # which is CALENDAR-ONLY. Acting on it would remove the mailbox of someone demonstrably
        # reading mail, justified by a claim that is false for them. Same class as the RC6 fix
        # already applied to 275-StandaloneExoShelfware.
        if ($ctx.EmailTotal -gt 0 -or $ctx.EmailRead -gt 0) { return $null }

        # Zero OneDrive activity
        if ($ctx.ODTotal -gt 0) { return $null }

        # Suppress if already flagged for Tier 1
        if ($priorResults.ContainsKey('DISABLED_ACCOUNT') -or $priorResults.ContainsKey('DORMANT') -or
            $priorResults.ContainsKey('DORMANT_ADMIN') -or $priorResults.ContainsKey('AUTOMATION_ACCOUNT') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $priorResults.ContainsKey('NEVER_SIGNED_IN') -or $priorResults.ContainsKey('ONBOARDING_WATCH')) { return $null }

        # GUEST_REVIEW (2026-09-03 same-seat sweep, 2 measured seats): 125-GuestReview books
        # the guest's residual whole stack and runs at Priority 125, BEFORE this scenario, so
        # its Get-PriorClaimedSkus netting cannot see this card's claim and it emits no tag the
        # chain above sees. The pair only became visible in this sweep, because 050-NoActivity
        # used to fire NO_ACTIVITY on an inactive licensed guest and suppress this file
        # through that chain; 125 owns those seats now.
        #
        # SAVINGS-AWARE (class-(a) rule): 125's free-SKU and unpriced-dependency arms book 0,
        # and there the F3 -> F1 downgrade remains a real option.
        if ($priorResults.ContainsKey('GUEST_REVIEW') -and
            (@($priorResults['GUEST_REVIEW'] | Where-Object { $_.Savings -gt 0 }).Count -gt 0)) { return $null }
        # FORWARDING_MAILBOX (2026-10-05, the downgrades beside the forward-only reclaim): 135's Mail
        # Contact conversion frees the whole F3 licence and runs before this card, so the F3 -> F1 delta
        # beside it books euros the conversion already counts. Savings-aware.
        if (Test-ForwardingReclaimBooked $priorResults) { return $null }

        # Defer to 235-OneDriveKioskWaste (Priority 235, runs before this scenario at
        # Priority 265) -- OD_KIOSK_WASTE means OneDrive storage is >=1.5 GB of the 2 GB
        # Kiosk ceiling (abandoned synced files, not active growth). Recommending F1 here
        # (grow away from OneDrive) directly contradicts 235's "upgrade for more OneDrive
        # storage" framing on the same account.
        if ($priorResults.ContainsKey('OD_KIOSK_WASTE')) { return $null }

        # BF-028 (variant-aware target): widening the trigger to the no-Teams F3 spellings is
        # only safe if the TARGET follows the same Teams position. Pointing a no-Teams F3
        # holder at the with-Teams M365 F1 would both misstate the delta and silently
        # re-bundle Teams -- the RC4 defect class already fixed in 085/145/180/250.
        # Read from the HELD spelling's own SuiteIncludes rather than a name regex: every
        # F-series variant carries its own entry with an accurate TEAMS1 flag (verified
        # against M365SkuData.json), and canonicalising first would defeat the check, since a
        # no-Teams variant's canonical base is the WITH-Teams SKU.
        $f3SuiteIncludes = if ($tenant -and $tenant.SkuData) { $tenant.SkuData.SuiteIncludes } else { $null }
        $f3SourceHasTeams = $f3SuiteIncludes -and $f3SuiteIncludes.ContainsKey($userF3) -and ($f3SuiteIncludes[$userF3] -contains 'TEAMS1')
        $f1Sku = if ($f3SourceHasTeams) { 'M365_F1' } else { 'Microsoft_365_F1_EEA_(no_Teams)' }

        $f3Price = Get-SkuMonthlyPrice $userF3
        $f1Price = Get-SkuMonthlyPrice $f1Sku
        # Price guard (repo convention 106/232/026): an unpriced target would compute the
        # delta against 0 and book the whole F3 cost as a saving.
        if ($f3Price -le 0 -or $f1Price -le 0) { return $null }
        $delta = $f3Price - $f1Price
        $annualSave = [math]::Round($delta * 12, 2)

        if ($annualSave -le 0) { return $null }

        $f3Name = Resolve-SkuFriendlyName $userF3
        # BF-092: the target's customer-facing NAME follows the resolved $f1Sku, never a
        # hardcoded "Microsoft 365 F1" literal. The arithmetic has been variant-aware since
        # BF-028, but the main rec still named the with-Teams product, so a no-Teams F3
        # holder read a figure computed against Microsoft 365 F1 EEA (no Teams) beside advice
        # naming Microsoft 365 F1 -- the printed name understates the saving and silently
        # re-bundles Teams. Resolve-SkuFriendlyName 'M365_F1' returns the exact former
        # literal, so every with-Teams path stays byte-identical.
        $f1Name = Resolve-SkuFriendlyName $f1Sku
        $rpDays = if ($tenant -and $tenant.ContainsKey('ReportPeriod')) { $tenant.ReportPeriod -replace '\D','' } else { '90' }

        # Owner ruling 2026-12-14: a guest whose review is held over the Exchange DLP right keeps a mailbox. F1 has no mailbox
        # entitlement, so the downgrade stands only where another Exchange Online license is shown to keep one and a license
        # carrying the DLP right stays. Both are named in ReliedUponSkus; 275 and 278 do not take a relied mailbox license. A guest review at
        # EUR 0 for any other reason carries no marker and changes nothing here.
        $relied265 = @()
        # The hold note where the downgrade's own disclosure does not fit: it speaks of removing the license.
        $holdWords265 = Get-LoaHoldWording -Ctx $ctx
        $stayHoldNote265 = if ($holdWords265) { " CAUTION: this mailbox $($holdWords265.Predicate) -- confirm with the records owner that a license that stays covers it before changing the plan." } else { '' }
        $dlpHeldGuest265 = $priorResults.ContainsKey('GUEST_REVIEW') -and
            @($priorResults['GUEST_REVIEW'] | Where-Object { $_.Metadata -and $_.Metadata.ContainsKey('ExchangeDlpBlockedSkus') }).Count -gt 0
        if ($dlpHeldGuest265) {
            # Licenses an earlier booked card already takes. LEGACY_SERVICE names none, so a booked one takes any Exchange plan.
            # Assigned before use: the helper returns the set behind a unary comma.
            $claimed265 = Get-PriorClaimedSkus -PriorResults $priorResults
            $legacyBooked265 = $priorResults.ContainsKey('LEGACY_SERVICE') -and
                @($priorResults['LEGACY_SERVICE'] | Where-Object { $_.Savings -gt 0 }).Count -gt 0
            $mailbox265 = $null
            if (-not $legacyBooked265 -and $ctx.MailboxType -eq 'UserMailbox' -and (Test-ExoDataVerified -Tenant $tenant -Ctx $ctx)) {
                # Asked of the one license, so a switched-off mailbox plan on it does not count.
                $mailbox265 = @('EXCHANGESTANDARD', 'EXCHANGEENTERPRISE') | Where-Object {
                    $_ -in $ctx.SkuList -and $_ -notin $claimed265 -and
                    (Get-LoaExchangeMailboxRight -Ctx ([pscustomobject]@{ SkuList = @($_); UPN = $ctx.UPN }) -Tenant $tenant) -eq 'Entitled'
                } | Select-Object -First 1
            }
            # A license that stays is relied on only with all its plans switched on, the rule the DLP gate holds its survivors
            # to; without both switched-off-plan maps none can be shown. A license in no catalogue table is taken to carry the
            # right when it is removed; here it must not be relied on.
            $carriers265 = @()
            if ($tenant['UserDisabledPlansMap'] -is [System.Collections.IDictionary] -and $tenant['UserLicenseOffTokensMap'] -is [System.Collections.IDictionary]) {
                $off265 = Get-LoaUserLicenseOffEntry -Ctx $ctx -Tenant $tenant
                $carriers265 = @($ctx.SkuList | Where-Object {
                    $_ -ne $userF3 -and $_ -notin $claimed265 -and -not ($off265 -and $off265.Contains($_)) -and
                    (Test-SkuInCatalogue -Sku $_ -SkuData $tenant.SkuData) -and (Test-LoaHoldsExchangeDlpRight -Skus @($_) -Tenant $tenant)
                })
            }
            if (-not $mailbox265 -or $carriers265.Count -eq 0) {
                $rec = [Recommendation]::new()
                $rec.Text = "Holds $f3Name ($([char]0x20AC)$($f3Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo) but shows zero email activity and zero OneDrive usage in the last $rpDays days. This account's guest review is held over the Exchange data loss prevention right, and $f1Name provides no mailbox entitlement. Moving to it is not proposed and no saving is booked. Confirm which mailbox license the account keeps before changing the plan.$stayHoldNote265"
                $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
                $rec.Metadata['RemediationIneligible'] = $true
                $rec.Metadata['ExchangeDlpBlockedSkus'] = [string[]]@($userF3)
                return $rec
            }
            # Where the mailbox license carries the right itself, nothing else is relied on.
            $relied265 = @(if ($carriers265 -contains $mailbox265) { $mailbox265 } else { @($mailbox265) + $carriers265 })
        }

        # BF-020: Windows 365 Enterprise (Cloud PC) requires Intune + Entra ID P1 + Windows
        # 10/11 Enterprise (150-CloudPcUtilization.ps1:52-71). This scenario is blocked on a
        # DIFFERENT leg from its 255 sibling, and the distinction is measured, not assumed:
        # verified in M365SkuData.json, SPE_F1.planCapabilities.WindowsEnterprise is TRUE while
        # M365_F1's is FALSE, and BOTH spellings carry INTUNE_A + AAD_PREMIUM in their
        # suiteIncludes. So the Intune and Entra ID P1 prerequisites SURVIVE an F3 -> F1 swap,
        # and only the Windows entitlement is stripped.
        #
        # Do NOT "unify" this with 255's Test-SkuBundlesCpcPrereq call: that helper answers
        # "does the held suite supply Intune/Entra P1", which is TRUE for BOTH sides here and
        # therefore not a discriminator -- it would block a downgrade that strips nothing on
        # the Office 365 F3 side while saying nothing about the leg that actually breaks.
        #
        # Office 365 F3 (DESKLESSPACK, and its no-Teams twin) has no Windows entitlement at
        # all, so a Cloud PC holder there sources Windows elsewhere and this downgrade changes
        # nothing for them -- they must not be blocked. Held-OR-canonical against SPE_F1,
        # matching this file's own trigger idiom at :19-21: the EEA no-Teams F3 spelling has no
        # planCapabilities entry of its own but aliases to SPE_F1, and blocking is the
        # conservative direction (a review card asks a human; a wrong pass quotes a saving that
        # breaks a Cloud PC).
        #
        # A card, never a silent `return $null` (BF-026 class -- a silent drop can leave the
        # row with no assessment at all), shaped like 215-WindowsLicenseWaste.ps1:43-66: Review
        # + Savings=0, conditional figure retained in prose. ctx.HasCpcEnterprise is a MEASURED
        # licence fact (UserContext.psm1 via Test-CpcEnterpriseSku), so the card STATES the
        # determination instead of hedging it as unverifiable.
        $f3IsSpeF1Family = ($userF3 -eq 'SPE_F1') -or
                           ((Resolve-SkuCanonicalBase -Sku $userF3 -SkuData $tenant.SkuData) -eq 'SPE_F1')
        # PR #158 (cubic finding 3) -- SURVIVORS. Blocking is only right while the source is
        # the ONLY thing supplying the leg this swap strips. A co-held standalone Windows
        # 10/11 Enterprise SKU (or a second qualifying suite) keeps the Cloud PC alive after
        # the F3 goes, and blocking there deletes a valid finding for no reason.
        #
        # A ONE-LEG bar, and deliberately not 255/256's three-leg one: per the paragraph above,
        # both F-series spellings carry INTUNE_A + AAD_PREMIUM, so Intune and Entra ID P1
        # SURVIVE an F3 -> F1 swap by construction and only Windows can break. Requiring all
        # three here would re-block every user whose Windows source is elsewhere -- exactly the
        # finding this check exists to release. Do NOT "unify" the two bars.
        # Probed lazily, in the same shape as 255/256's own blocks: the survivor question only
        # arises once the source is established as the thing supplying the leg.
        # BF-163: the HELD-Cloud-PC term is WIDER than ctx.HasCpcEnterprise -- see the twin
        # comment in 255-E3ToE1Downgrade.ps1. Windows 365 Frontline / Shared Use
        # (Windows_365_S_*, renamed Windows 365 Flex in May 2026 with licensing unchanged)
        # needs the same Windows 10/11 Enterprise entitlement this swap strips, but answers
        # the EDITION predicate (Test-CpcEnterpriseSku) false. Windows 365 BUSINESS stays out
        # -- Learn states it has no licensing prerequisites at all. ADDITIVE (`-or`), never a
        # replacement. The one-leg survivor bar below is unchanged and must NOT be unified
        # with 255/256's three-leg bar (F1 retains Intune and Entra ID P1).
        $cpcPrereqHeld265 = @($ctx.SkuList | Where-Object { Test-CpcRequiresSuitePrereq -Sku $_ }).Count -gt 0
        $f3CpcBlocks = ($ctx.HasCpcEnterprise -or $cpcPrereqHeld265) -and $f3IsSpeF1Family
        # The card names a PRODUCT, so it follows the licence actually held (255's rule).
        $cpcProductName265 = if ($ctx.HasCpcEnterprise) { 'Windows 365 Enterprise (Cloud PC)' } else { 'Windows 365 Frontline / Shared Use (Cloud PC)' }
        if ($f3CpcBlocks) {
            $f3CpcBlocks = -not (Get-CpcPrereqSurvivors -SkuList $ctx.SkuList -RemovedSku $userF3 -SkuData $tenant.SkuData).Windows
        }
        if ($f3CpcBlocks) {
            $rec = [Recommendation]::new()
            # PR S6 (assessment-text plan, Task 7): 41-word blocker run-on, split at the same
            # boundary as its 255/256 twins. 265 deliberately bars on the WINDOWS leg only
            # (its F1 target retains Intune and Entra), which is why this sentence names one
            # prerequisite where the twins name up to three -- do not unify them.
            $rec.Text = "Holds $f3Name ($([char]0x20AC)$($f3Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo) but shows zero email activity and zero OneDrive usage in the last $rpDays days. This account also holds $cpcProductName265, and $f3Name includes the Windows 10/11 Enterprise entitlement that is one of its prerequisites. $f1Name does not, so acting on this downgrade would break the Cloud PC assignment. Review whether the Cloud PC is still required, or whether Windows 10/11 Enterprise would be sourced separately. If the Cloud PC dependency is ruled out, the downgrade would free approximately $([char]0x20AC)$($annualSave.ToString('N2', [cultureinfo]::InvariantCulture))/yr."
            $rec.Savings = 0
            $rec.Confidence = 'Review'
            $rec.Tier = 2
            return $rec
        }

        # Activity contrast: show what the user does use (if anything). SPTotal is
        # deliberately NOT listed here -- when >0 it is the BLOCKING evidence for the hedged
        # branch below and must not double-present as benign "Other activity" context
        # (RC1 ord 87); the hedge sentence names it with the correct framing instead.
        $f3ActivityParts = [System.Collections.Generic.List[string]]::new()
        if ($ctx.TeamsChatMsg -gt 0) { [void]$f3ActivityParts.Add("$(Get-LoaCountPhrase -Count $ctx.TeamsChatMsg -Singular 'Teams chat message')") }
        if ($ctx.TeamsMeetings -gt 0) { [void]$f3ActivityParts.Add("$(Get-LoaCountPhrase -Count $ctx.TeamsMeetings -Singular 'Teams meeting')") }
        # BF-048: TeamsMeetingsOrganized is not one of TeamsTotal's summands and was consulted
        # nowhere here, so for a meetings-only user this list stayed empty and control fell to
        # the elseif below, rendering "No activity detected across any workload in the report
        # period" -- the most absolute of the three false claims this batch removes. Adding the
        # part repairs the assertion AND improves the card, since organizing meetings needs no
        # mailbox and so does not block the F1 question.
        if ($ctx.TeamsMeetingsOrganized -gt 0) { [void]$f3ActivityParts.Add("$(Get-LoaCountPhrase -Count $ctx.TeamsMeetingsOrganized -Singular 'Teams meeting organized' -Plural 'Teams meetings organized')") }
        $f3ActivityNote = if ($f3ActivityParts.Count -gt 0) {
            " Other activity: $($f3ActivityParts -join ', ')."
        } elseif (-not $ctx.HasAnyActivity -and $ctx.SPTotal -eq 0) {
            # SPTotal guard: HasAnyActivity derives from the counters in production, but a
            # stale/inconsistent context must never render "No activity detected" next to
            # the SharePoint hedge sentence below (self-review 2026-07-10).
            " No activity detected across any workload in the report period."
        } else { "" }

        # F1 drops more than email/OneDrive: Office web/mobile apps go from full edit to
        # view-only, and Power Apps/Power Automate for M365, Forms, and To Do are not
        # included at all. Real SharePoint/collaboration activity (SPTotal>0) is a signal
        # the user is editing content -- something F1's view-only web apps cannot do --
        # so demote to Review instead of asserting a clean downgrade.
        # RC1 ord 87: the hedged branch also books Savings=0 -- the money column must not
        # carry a delta the prose itself says is unconfirmed; the figure stays visible in
        # the hedge sentence as advisory context (both-options).
        # SIG-11 (signal sweep 2026-08-28): this card proposes a swap to a CALENDAR-ONLY
        # target -- it removes the mailbox entitlement -- yet consulted none of the
        # hold/archive/content signals its sibling 275 guards the identical action with
        # (275:11 hold return, 275:142 Test-ExoDataVerified hedge). Three legs. Escalation
        # ruling 3 (owner, 2026-08-29) settled the escalated zeroing question ONE leg at a
        # time: the CONFIRMED-HOLD leg (leg 1's IsLitigationHold-true state) zeroes -- see
        # $holdBlocks265 below -- while legs 2 and 3 (and leg 3's size-unmeasured RC2
        # sibling, CodeRabbit PR #222 finding 5) stay figure-preserving, byte-identical:
        #   1. Hold / EXO-unverified / cross-premises archive -- Get-HoldDisclosure, the
        #      canonical single source (030/040/050/155/205's): confirmed hold -> CAUTION,
        #      unverified-with-mailbox-evidence -> cause-neutral NOTE (F3 grants a mailbox,
        #      so Test-HasMailboxEvidence's entitlement leg fires even at zero counters),
        #      no-cloud-mailbox -> suppressed (nothing at risk).
        #   2. Active archive (HasArchiveMailbox is usage-report-sourced, reliable on
        #      -SkipEXO too) -- F1 has no mailbox or archive entitlement at all.
        #   3. Measured stored content above the 100 MB content-worth-keeping bar
        #      (040-Dormant's SHARED_MBX_CANDIDATE bar) -- zero ACTIVITY does not mean an
        #      empty mailbox, and the entitlement removal puts stored mail on Microsoft's
        #      unlicensed-mailbox lifecycle. [object] int-or-empty trap: read via the
        #      IsNullOrWhiteSpace idiom (215:50), never `-ne ''`.
        # On legs 2 and 3 the savings stay booked: the zero-activity premise is
        # Graph-measured and independent of EXO (275's DR-002 posture), and an archive or
        # stored content is a retention question that can be settled while the swap stays
        # available. A confirmed hold is not: the hold REQUIRES the mailbox entitlement F1
        # does not carry, so the swap is blocked outright until the hold is released --
        # which is why ruling 3 zeroes that leg alongside $hasCollabActivity's
        # contradicting-evidence zero (RC1 ord 87), each in the zero-fork conditional
        # voice, never the booking voice at 0 (PR #175 contract).
        $f1HoldInfo = Get-HoldDisclosure -Ctx $ctx -Tenant $tenant
        $f1RiskNote = if ($relied265.Count -gt 0) { $stayHoldNote265 } else { "$($f1HoldInfo.Suffix)" }
        $f1RiskDemote = [bool]$f1HoldInfo.Demote
        # BF-086 twin (205-ExchangeKiosk:158-173's idiom): every Get-HoldDisclosure suffix
        # speaks in REMOVAL verbs ("before removing the license" / "before reclaiming")
        # because its callers are removal scenarios -- this card's action is an F3 -> F1
        # SKU SWAP. Mirror 205's corrective sentence, worded for THIS target: the swap is
        # a plan downgrade, but the F1 target carries no Exchange mailbox entitlement
        # (planCapabilities ExchangeTier = 'CalendarOnly' on M365_F1, the spelling both
        # targets resolve to, and zero EXCHANGE* tokens in either target's suiteIncludes
        # row -- BF-047b; verified 2026-08-29), so the hold/mailbox question is exactly as
        # load-bearing as it would be for a removal. Plain capital-initial sentence after
        # the period-terminated callout (the callout-join rule): the suffix ejects into
        # its styled block and this sentence renders as its own bullet. Gated on the
        # suffix actually rendering -- the archive/content NOTEs below are already worded
        # for this card ("before downgrading" / "before the mailbox entitlement is
        # removed") and need no verb correction, so the corrective must never render on
        # their account: it may not follow the FINAL $f1RiskDemote (which those legs set)
        # and may not render unconditionally -- the content-only and clean-control
        # -NotMatch tests pin that direction (mutation-verified: an `if ($true)` gate
        # fails both). At THIS position a pre-leg $f1RiskDemote read would be equivalent
        # (Demote true iff Suffix non-empty in every Get-HoldDisclosure path); the
        # suffix-non-empty form is used because it names the actual reason the sentence
        # exists.
        # Where the mailbox stays on a relied license (above), no note may speak of removing its entitlement or content.
        $mailboxStays265 = $relied265.Count -gt 0
        if (-not $mailboxStays265 -and -not [string]::IsNullOrWhiteSpace($f1HoldInfo.Suffix)) {
            $f1RiskNote += " The action considered here is a plan downgrade rather than a license removal, but $f1Name carries no Exchange mailbox entitlement, so resolve the mailbox and hold question before switching plans."
        }
        if ($ctx.HasArchiveMailbox -or $ctx.ArchiveStatus -eq 'Active') {
            # BF-092 rule: the target's customer-facing name follows the resolved $f1Sku.
            $f1RiskNote += if ($mailboxStays265) {
                " NOTE: an archive mailbox is provisioned for this account -- confirm a license that stays covers it."
            } else {
                " NOTE: an archive mailbox is provisioned for this account, and $f1Name includes no mailbox or archive entitlement -- confirm the archive is no longer required before downgrading."
            }
            $f1RiskDemote = $true
        }
        if (-not $mailboxStays265 -and -not [string]::IsNullOrWhiteSpace([string]$ctx.MailboxSizeMB) -and [decimal]$ctx.MailboxSizeMB -gt 100) {
            $f1RiskNote += " NOTE: the mailbox holds $([int][decimal]$ctx.MailboxSizeMB) MB of stored content despite the inactive window -- confirm it does not need to be retained or migrated before the mailbox entitlement is removed."
            $f1RiskDemote = $true
        }
        elseif (-not $mailboxStays265 -and [string]::IsNullOrWhiteSpace([string]$ctx.MailboxSizeMB) -and (@($ctx.MissingDataSources) -contains 'MailboxUsage')) {
            # CodeRabbit PR #222 finding 5, the verified half: an UNMEASURED size used to
            # bypass the content check silently. RC2 contract (081:187's exact predicate):
            # null size WITH the MailboxUsage token = the report failed for this user, so
            # the content question is open and must be NAMED; null WITHOUT the token =
            # measured-absent (no mailbox row because there is nothing there) and stays
            # silent. Text-only + Review -- the zero-activity premise is Graph-measured
            # and independent of this report, so the figure stays booked (ruling 1).
            $f1RiskNote += " NOTE: the mailbox's stored content size was not collected on this run -- confirm the mailbox holds nothing that needs retention before the mailbox entitlement is removed."
            $f1RiskDemote = $true
        }

        $hasCollabActivity = $ctx.SPTotal -gt 0
        # Escalation ruling 3 (owner, 2026-08-29): a CONFIRMED litigation hold zeroes.
        # Keyed on ctx.IsLitigationHold DIRECTLY, positives-only -- true is only ever set
        # from real EXO sweep data, so a -SkipEXO/unverified run (where Get-HoldDisclosure
        # renders the cause-neutral NOTE instead of the CAUTION) keeps its booked figure,
        # and false keeps every arm byte-identical. Confidence needs no new term: a
        # confirmed hold already sets $f1RiskDemote through the CAUTION suffix.
        $holdBlocks265 = [bool]$ctx.IsLitigationHold
        # Audit-log PR 2 (spec 6.3, owner decision D2, 2026-10-22). F1 carries no Power Apps and no Power Automate for Microsoft 365, and F1 is this
        # scenario's ONLY target, so unlike 080 and 081 (which fall back to F3 for the same evidence) there is nothing to fall back to. The source,
        # Microsoft 365 F3, carries both: Microsoft Learn's licensing service-plan reference (read 2026-10-22) lists POWERAPPS_O365_S1 and FLOW_O365_S1,
        # "Power Apps / Power Automate for Office 365 F3", in Office 365 F3, Office 365 F3 EEA (no Teams), Microsoft 365 F3 and Microsoft 365 F3 EEA
        # (no Teams). The catalogue's suiteIncludes rows hold no such token for any F-series licence, so this reads no row: the fact lives here.
        # A Power Apps launch or a flow authoring event the Purview audit log CONFIRMS is a person using what the target lacks, so the card stays
        # visible at Tier 2, books nothing and drops to Review, and states its figure in the comparison voice (the zero-fork contract of PR #175:
        # the voice follows the booking, so it is decided here, with the savings, before the text is built). The card claims no license -- no
        # FlaggedSkus -- since a zeroed card must claim nothing (PR #182), and the positive card carries no claim either. Of the Power Platform
        # log, only a POSITIVE changes the money: an unread log and an observed or a measured zero keep the booked card of master, and the note below
        # states what the log showed -- but a confirmed agent AUTHORING event zeroes the card too, whatever the Power Platform log says (PR 3, D1, read
        # below). The state is asked ONCE (Helpers' Get-PowerPlatformUseClause, the Power Platform state helper) and serves the savings, the confidence,
        # the note and the closing sentence, which also read the authoring block. The Cloud PC blocker card above is reached before this point and is not
        # touched: it books nothing already and speaks of the Cloud PC, not of the apps.
        $ppUse265 = Get-PowerPlatformUseClause -Ctx $ctx -Tenant $tenant -Families @('powerapps', 'flow')
        $ppPositive265 = ($ppUse265.State -eq 'Positive')
        # Audit-log PR 3 (plan decision D1, owner-approved 2026-10-24): a CONFIRMED agent AUTHORING event keeps the seat off Microsoft 365 F1 while the source's Copilot Studio for Teams plan
        # is live. Copilot Studio for Teams is the service plan Power Virtual Agents for Office 365. What Microsoft Learn publishes (read 2026-10-24): the licensing service plan reference lists
        # POWER_VIRTUAL_AGENTS_O365_F1 on the Office 365 F3, Microsoft 365 F3 and Microsoft 365 F3 EEA (no Teams) rows; the enterprise-to-frontline comparison marks Copilot Studio for Teams Yes on
        # F3 with Teams, No on F3 (no Teams) -- where the reference row and the comparison differ -- and No on both F1 columns. An authoring record cannot show which licence carried the plan, so the
        # saving is WITHHELD, never booked on a guess (an unknown never lets a saving through), and on a no-Teams F3 the block stands by the reader's own rule whichever of the two pages is right:
        # F1 is this scenario's only target, so, as for a confirmed launch above, there is nothing to fall back to and the card books nothing at Review, its figure in the comparison voice
        # (decided here, before the text is built, like the launch's). Helpers' Test-AuditLogAgentAuthoringBlocksF1 decides it in two steps, each with its own direction of doubt: no
        # eligible, confirmed authoring positive means no block at all (strict D1), and with one only an EXPLICIT off entry for THIS licence's own Power Virtual Agents plan releases it -- a
        # statement about today's entitlement, not about the licence a past event used. It is asked ONCE, with the HELD F3 spelling ($userF3). D1b is filed, not decided: whether a co-held
        # Microsoft 365 Copilot or standalone Copilot Studio licence should release the block. Agent and Copilot CHAT never block (owner decision 2026-10-23). The card claims nothing here too.
        $authoringBlocks265 = Test-AuditLogAgentAuthoringBlocksF1 -Ctx $ctx -Tenant $tenant -SourceSku $userF3
        $auditHumanUse265 = Test-AuditLogHumanUse -Ctx $ctx -Tenant $tenant
        # The fallback "No activity detected across any workload in the report period" (built above) claims there is no activity in ANY workload, and
        # any confirmed audit-log use contradicts it: a Power Apps launch or a flow (the positive's own sentence would stand beside it in the same card)
        # as much as an agent or a Copilot interaction (on the member seats 050 claims master never wrote it, 050's card held them, and 050 releases them
        # on this very evidence; on a guest it could stand). So it is dropped on any confirmed use, read through Test-AuditLogHumanUse, the one decision point. The
        # "Other activity" list stays (every item of it is still true). The reader is false wherever the log cannot speak (an unloaded collection, a
        # family not confirmed, a count that is not positive: strict D1), so every unread card keeps master's text byte for byte. Only the note stays keyed
        # on $ppPositive265 (it speaks of Power Apps and flows only); the money, the confidence and the closing voice also read $authoringBlocks265,
        # because D1 (owner, 2026-10-24) decided the question this comment used to file: a confirmed agent AUTHORING event keeps the seat off F1 while
        # the source's Copilot Studio for Teams plan is live, and agent or Copilot CHAT never does (owner decision 2026-10-23).
        if ($auditHumanUse265 -and $f3ActivityParts.Count -eq 0) { $f3ActivityNote = '' }
        # A positive reading demotes to Review whatever the risk legs say: the card books nothing and asks for a decision. So does a confirmed agent authoring event that blocks F1 (D1).
        $confidence = if ($hasCollabActivity -or $f1RiskDemote -or $ppPositive265 -or $authoringBlocks265) { 'Review' } else { 'Medium' }
        # $hasCollabActivity zeroes (RC1 ord 87, contradicting evidence) and so does the
        # confirmed hold (ruling 3); the archive, stored-content and size-unmeasured legs
        # demote and disclose at the SAME booked figure, they never zero. A CONFIRMED Power Apps launch or flow
        # authoring event zeroes too (audit-log PR 2): the target lacks what that use needs. So does a confirmed agent authoring event while the source's Copilot Studio for Teams plan is
        # live (PR 3, D1, above): F1 lacks that plan.
        $bookedSavings = if ($hasCollabActivity -or $holdBlocks265 -or $ppPositive265 -or $authoringBlocks265) { [decimal]0 } else { $annualSave }

        # The note's Power Platform caution is THREE-state (spec 6.3), read from the Power Platform clause asked above ($ppUse265), which decides the savings together with the authoring block:
        #   Unread        the log cannot speak (no loaded collection, a family not confirmed or never observed, an unreadable count): TODAY'S note,
        #                 byte for byte. The Positive state reads this wording too: its two sentences close the card instead (below).
        #   ObservedZero  the log shows no launch and no flow authoring, but its coverage was not established (no coverage statement, or an
        #                 incomplete read): the note is unchanged and the absence follows it as a sentence of its own, with its limit.
        #   MeasuredZero  the same with the coverage established: the absence follows plainly, and only the Power Platform part of the
        #                 confirmation narrows, from "Power Apps/Power Automate" to what this collector does not read (flow runs and model-driven
        #                 app use). The rest of the confirmation stays: this collector does not read the Office web and mobile apps' editing,
        #                 Forms or To Do either, so the reader is still asked about them, never relieved of the whole question.
        # The "Note:" callout takes exactly ONE sentence in the dashboard (the bullet splitter closes a callout at its first full stop), so the
        # absence FOLLOWS the callout and becomes a bullet of its own.
        $ppAbsence265 = ''
        if ($ppUse265.State -in @('ObservedZero', 'MeasuredZero')) { $ppAbsence265 = $ppUse265.Absence.Substring(0, 1).ToUpperInvariant() + $ppUse265.Absence.Substring(1) }
        $ppConfirm265 = 'these'
        $ppFollow265 = ''
        if ($ppUse265.State -eq 'ObservedZero') { $ppFollow265 = " $ppAbsence265, but it may not cover every environment." }
        if ($ppUse265.State -eq 'MeasuredZero') {
            $ppConfirm265 = 'editing in the Office web and mobile apps, on Forms or To Do, or on flow runs or model-driven apps,'
            $ppFollow265 = " $ppAbsence265."
        }
        $downgradeImpactNote = " Note: F1's Office web and mobile apps are view-only (not full edit like F3), and Power Apps/Power Automate for Microsoft 365, Forms, and To Do are not included in F1 -- confirm the user does not rely on $ppConfirm265 before downgrading.$ppFollow265"

        # Zero-fork conditional voice (PR #175 contract): on the hold-zeroed arm the
        # figure is comparison-only prose, never the booking voice, and never a trailing
        # money label the renderers would chip into a euro badge on a EUR-0 card. The
        # SharePoint evidence sentence survives a hold co-fire -- it is the only place
        # SPTotal is named (the RC1 ord-87 framing) and the hold does not un-measure it.
        # The positive arm (audit-log PR 2) speaks in the same comparison voice. Precedence for the money sentence: hold, then authoring (PR 3), then positive, then the
        # SharePoint contradiction, then the default. A confirmed hold blocks the swap whatever the log shows, so the hold voice stays first (and
        # the audit-log sentence stays out of it); the SharePoint evidence sentence survives wherever $hasCollabActivity is true, and the positive's
        # two sentences replace only the closing money sentence, exactly as the hold arm's sentence does. The authoring arm (plan decision D1) takes the place between the hold and the
        # Power Platform positive, and it is the ONE arm that can meet a launch or a flow as well, so it has two forms, each sentence standing alone (the dashboard's splitter turns every
        # sentence into a bullet, and the one-sentence form that named the evidence and both missing rights measured 41 words, over the 40-word bar): authoring alone names the
        # evidence and the one right F1 lacks, then the comparison; a Power Platform positive beside it names the evidence over launches, flows and authoring, then the two rights in a sentence of
        # their own, then the comparison. THE EVIDENCE IS THE F1 RIGHTS' (Helpers' Get-AuditLogF1RightsItem): exactly the activity that rests on what F1 removes -- Power Apps launches, flow
        # authoring events and agent AUTHORING events -- and nothing else. Agent and Copilot CHAT counts never block F1 (owner decision 2026-10-23), so a sentence that says why the card books
        # nothing never names them, whatever else the account has; the metric lists live in that reader because the scenario pin (tests/AuditLogKeepSignals.Tests.ps1) bans a scenario from naming
        # a metric. Authoring alone asks it with -AuthoringOnly (the one metric the block rests on); beside a Power Platform positive it asks for all three.
        $spEvidence265 = "SharePoint activity in the period ($(Get-LoaCountPhrase -Count $ctx.SPTotal -Singular 'action')) suggests the user is working with content -- F1's view-only web apps cannot edit files, so review what that activity is before treating this as a savings candidate."
        $closingSentence = if ($holdBlocks265) {
            # The figure is withheld for ANY marker; only a confirmed hold is said to block the swap until release.
            $hold265 = Get-LoaHoldWording -Ctx $ctx
            $holdReason265 = if ($hold265.Confirmed -and -not $mailboxStays265) { ": the $($hold265.Noun) blocks the swap until it is released." } else { " while the mailbox $($hold265.Predicate)." }
            $holdMoney265 = "The downgrade would otherwise save about $([char]0x20AC)$($annualSave.ToString('N2', [cultureinfo]::InvariantCulture))/yr -- shown for comparison only and not booked here$holdReason265"
            if ($hasCollabActivity) { "$spEvidence265 $holdMoney265" } else { $holdMoney265 }
        } elseif ($authoringBlocks265) {
            $authoringMoney265 = if ($ppPositive265) {
                $auditRights265 = Get-AuditLogF1RightsItem -Ctx $ctx -Tenant $tenant
                "The audit log shows $auditRights265. F1 includes no Power Apps or Power Automate for Microsoft 365 and no Copilot Studio for Teams. The downgrade would otherwise save about $([char]0x20AC)$($annualSave.ToString('N2', [cultureinfo]::InvariantCulture))/yr -- shown for comparison only and not booked here while the account's Power Platform and agent authoring activity stands."
            } else {
                $auditAuthoring265 = Get-AuditLogF1RightsItem -Ctx $ctx -Tenant $tenant -AuthoringOnly
                "The audit log shows $auditAuthoring265, and F1 includes no Copilot Studio for Teams. The downgrade would otherwise save about $([char]0x20AC)$($annualSave.ToString('N2', [cultureinfo]::InvariantCulture))/yr -- shown for comparison only and not booked here while the account's agent authoring stands."
            }
            if ($hasCollabActivity) { "$spEvidence265 $authoringMoney265" } else { $authoringMoney265 }
        } elseif ($ppPositive265) {
            $ppMoney265 = "The audit log shows $($ppUse265.Use), and F1 includes no Power Apps or Power Automate for Microsoft 365. The downgrade would otherwise save about $([char]0x20AC)$($annualSave.ToString('N2', [cultureinfo]::InvariantCulture))/yr -- shown for comparison only and not booked here while the account's Power Platform activity stands."
            if ($hasCollabActivity) { "$spEvidence265 $ppMoney265" } else { $ppMoney265 }
        } elseif ($hasCollabActivity) {
            "$spEvidence265 A confirmed downgrade would reduce spend by $([char]0x20AC)$($annualSave.ToString('N2', [cultureinfo]::InvariantCulture))/yr."
        } else {
            "Potential annual savings: $([char]0x20AC)$($annualSave.ToString('N2', [cultureinfo]::InvariantCulture))"
        }

        $keepNote265 = if ($relied265.Count -eq 1) {
            " The mailbox and the Exchange data loss prevention right stay on $(Resolve-SkuFriendlyName $relied265[0]): keep that license."
        } elseif ($relied265.Count -gt 1) {
            $carrierNames265 = @($relied265 | Select-Object -Skip 1 | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join ' and '
            " The mailbox stays on $(Resolve-SkuFriendlyName $relied265[0]) and the Exchange data loss prevention right on ${carrierNames265}: keep these licenses."
        } else { '' }
        $emailClause265 = if ($mailboxStays265) { '' } else { ' if email is not needed' }

        $rec = [Recommendation]::new()
        if ($relied265.Count -gt 0) { $rec.Metadata['ReliedUponSkus'] = [string[]]$relied265 }
        $rec.Text = "Holds $f3Name ($([char]0x20AC)$($f3Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo) which includes Exchange Kiosk (2 GB email) and OneDrive Kiosk (2 GB), but shows zero email activity and zero OneDrive usage in the last $rpDays days.$f3ActivityNote $f1Name provides calendar-only Exchange access without email (OneDrive stays at the same 2 GB Kiosk allowance as F3) at a lower cost -- a downgrade may be worth considering$emailClause265.$downgradeImpactNote$f1RiskNote$keepNote265 $closingSentence"
        $rec.Savings = $bookedSavings; $rec.Confidence = $confidence; $rec.Tier = 2
        return $rec
    }
}
